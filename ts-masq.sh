#!/bin/sh
#
# ts-masq.sh - choose which local networks may use Tailscale on a UniFi gateway.
#
# What it does:
#   1. Allowed networks can open connections to Tailscale devices.
#   2. All other local networks are blocked from opening them.
#   3. Replies always pass, so Tailscale devices can still reach local ones.
#
# How it does it:
#   - A firewall chain (TS_LAN_GUARD) blocks every network that is not allowed.
#   - A NAT chain (TS_LAN_NAT) makes allowed traffic use the gateway's own
#     Tailscale address, so Tailscale devices know where to send replies.
#   - A systemd timer runs "apply" every minute, because UniFi can clear custom
#     firewall rules when its settings change.
#   - A UniFi DNS policy, if you want it, makes Tailscale names work.
#
# Usage: ts-masq.sh <command>
#   install    show the current setup, ask about DNS and networks, turn it on
#   apply      put the firewall rules in place (the timer runs this)
#   check      test that everything works, one PASS or FAIL per line
#   dns        add the UniFi DNS policy for Tailscale names
#   status     show the version, state, last run and allowed networks
#   disable    remove the rules and stop the timer, but keep the files
#   enable     turn it back on with the saved networks
#   uninstall  remove the rules and every file this script made
#
# "install" and "dns" use the UniFi API key in UNIFI_API_KEY, if it is set.

# Stop on any error (-e) and on any variable that was never set (-u).
set -eu

# Raise this with each release. It is saved in the status file.
VERSION="0.1.0"

# /data survives reboots and firmware updates on UniFi gateways.
# The TS_MASQ_* variables are only for testing in another folder.
DIR="${TS_MASQ_DIR:-/data}"
UNITS="${TS_MASQ_UNITS:-/etc/systemd/system}"
RUN="${TS_MASQ_RUN:-/run}"  # where UniFi keeps its live DHCP settings

SCRIPT="$DIR/ts-masq.sh"      # this script
CONF="$DIR/ts-masq.conf"      # allowed networks, one per line
STATUS="$DIR/ts-masq.status"  # record of the last run

IFACE=tailscale0    # Tailscale's network interface
NAT=TS_LAN_NAT      # our chain in the "nat" table
GUARD=TS_LAN_GUARD  # our chain in the "mangle" table

TS_DNS=100.100.100.100  # Tailscale's DNS server, the same for everyone
API=https://127.0.0.1/proxy/network/integration/v1  # UniFi's API, on this gateway

# Print an error and stop.
die() { echo "ts-masq: $*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# Choosing and loading networks
# ---------------------------------------------------------------------------

# Succeeds only for an IPv4 range such as 192.168.20.0/24.
# Each part must be 0-255 and the prefix 8-32, so 0.0.0.0/0 is refused.
valid_cidr() {
    echo "$1" | awk -F'[./]' '
        !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/ { exit 1 }
        { for (i = 1; i <= 4; i++) if ($i > 255) exit 1
          if ($5 < 8 || $5 > 32) exit 1 }'
}

# Read the saved networks into NETS. Each one is checked before it is used in a
# firewall rule, in case the file was edited by hand.
load() {
    [ -s "$CONF" ] || die "no networks saved, run: $SCRIPT install"
    NETS="$(cat "$CONF")"
    for net in $NETS; do valid_cidr "$net" || die "bad network in $CONF: $net"; done
}

# Find the UniFi name of a bridge, for example: net_name br20 -> Personal
# Linux knows only the bridge, but UniFi puts the name in its DHCP settings, as
# "net_Personal_br20_192-168-20-0-24". Prints nothing if there is no name there,
# for example when DHCP is off for that network.
net_name() {
    grep -rhoE "net_[^,:=]+_$1_[0-9-]+" "$RUN"/dnsmasq* 2>/dev/null |
        sed "s/^net_//; s/_$1_[0-9-]*\$//" | sort -u | head -n 1
}

# List the gateway's local networks, one per line, name last because it can have
# spaces: "192.168.20.0/24 br20 Personal". A network with no name is called
# "Network #2", using its number in the list.
# UniFi puts local networks on bridges (br0, br20, ...), so keeping only "br"
# interfaces leaves out the internet side and Tailscale itself.
local_nets() {
    ip -4 route show scope link | awk '
        $1 ~ /\// { for (i = 2; i < NF; i++) if ($i == "dev" && $(i+1) ~ /^br/) print $1, $(i+1) }' | sort -u | {
        number=0
        while read -r net bridge; do
            number=$((number + 1))
            name="$(net_name "$bridge")"
            echo "$net $bridge ${name:-Network #$number}"
        done
    }
}

# Draw a table from tab-separated lines. The first line is the header.
# All lines are read first, so each column can be as wide as its longest value.
table() {
    awk -F'\t' '
        { for (i = 1; i <= NF; i++) { cell[NR, i] = $i; if (length($i) > width[i]) width[i] = length($i) }
          if (NF > cols) cols = NF }
        END {
            line = "+"
            for (i = 1; i <= cols; i++) { for (j = 0; j < width[i] + 2; j++) line = line "-"; line = line "+" }
            print line
            for (r = 1; r <= NR; r++) {
                row = "|"
                for (i = 1; i <= cols; i++) row = row sprintf(" %-" width[i] "s |", cell[r, i])
                print row
                if (r == 1) print line
            }
            print line
        }'
}

# Show the local networks, ask which to allow, and ask for a final yes.
# The choice ends up in NETS. Nothing is saved or changed in here.
ask() {
    list="$(local_nets)"
    [ -n "$list" ] || die "no local networks found"
    echo "Local networks:"
    {
        printf '#\tName\tNetwork\tBridge\n'
        number=0
        echo "$list" | while read -r net bridge name; do
            number=$((number + 1))
            printf '%s\t%s\t%s\t%s\n' "$number" "$name" "$net" "$bridge"
        done
    } | table

    printf 'Numbers to allow, with spaces between (for example 1 2): '
    read -r picks || die "no answer, nothing changed"
    # Accept only digits, spaces and commas.
    case "$picks" in *[!0-9\ ,]*) die "use numbers only, nothing changed" ;; esac

    # Turn each number into the network on that line of the list.
    NETS=""
    for pick in $(echo "$picks" | tr ',' ' '); do
        net="$(echo "$list" | awk -v n="$pick" 'NR == n + 0 { print $1 }')"
        [ -n "$net" ] || die "no network number $pick, nothing changed"
        NETS="$NETS $net"
    done
    [ -n "$NETS" ] || die "nothing picked, nothing changed"

    # Show what will happen to every network, not only the picked ones.
    echo
    echo "Your choice:"
    {
        printf '#\tName\tNetwork\tTailnet access\n'
        number=0
        echo "$list" | while read -r net bridge name; do
            number=$((number + 1))
            case " $NETS " in
                *" $net "*) access=Allowed ;;
                *)          access=Blocked ;;
            esac
            printf '%s\t%s\t%s\t%s\n' "$number" "$name" "$net" "$access"
        done
    } | table

    # Only a clear yes goes on. Enter on its own, or anything else, stops here.
    printf 'Type Y to confirm: '
    read -r answer || die "no answer, nothing changed"
    case "$answer" in
        [Yy] | [Yy][Ee][Ss]) ;;
        *) die "not confirmed, nothing changed" ;;
    esac
}

# ---------------------------------------------------------------------------
# Status file
# ---------------------------------------------------------------------------

# Save a record of this run. $1 is the state: active, failed or disabled.
# It is written to a temporary file and then moved into place, so nothing ever
# reads a half-written file.
write_status() {
    {
        echo "version=$VERSION"
        echo "state=$1"
        echo "last_run=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        # NETS is unquoted on purpose: that puts all networks on one line.
        echo "allowed_networks=$(echo ${NETS:-})"
    } > "$STATUS.new"
    mv "$STATUS.new" "$STATUS"
}

# Print one value from the status file, for example: saved version
saved() { sed -n "s/^$1=//p" "$STATUS"; }

# Before asking anything, say what is already on this gateway.
# The status file says what the last run did. The rules are checked live as
# well, because UniFi may have cleared them since then.
show_current() {
    if [ -f "$STATUS" ]; then
        echo "Already installed:"
        echo "  Version:   $(saved version) (this script is $VERSION)"
        echo "  State:     $(saved state)"
        echo "  Last run:  $(saved last_run)"
        echo "  Allowed:   $(saved allowed_networks)"
        if iptables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null; then
            echo "  Block now: on"
        else
            echo "  Block now: off"
        fi
    elif [ -e "$UNITS/ts-masq.timer" ] || [ -L "$UNITS/ts-masq.timer" ]; then
        # Setups from before the status file existed. A broken link counts too.
        echo "An older setup without a status file is here. It will be replaced."
    else
        echo "Not installed yet."
    fi
    echo
}

# Run "apply" and record how it went. If any step fails, the script exits early
# and the trap records "failed". If it works, the trap is removed first.
run_apply() {
    trap 'write_status failed' EXIT
    apply
    trap - EXIT
    write_status active
}

# ---------------------------------------------------------------------------
# Firewall rules
# ---------------------------------------------------------------------------

# Put all the rules in place. It is safe to run again and again.
apply() {
    load

    # Build both chains and load them with iptables-restore:
    #   ":CHAIN" creates the chain, or empties it if it is already there.
    #   "--noflush" leaves every other firewall rule alone.
    #   Each table changes in one step, so a chain is never half built.
    #
    # Guard chain, read from top to bottom:
    #   1. Replies to connections that are already open: let through.
    #   2. New connections from an allowed network: let through.
    #   3. Everything else: drop.
    # "RETURN" means "no objection here, carry on with the other rules".
    #
    # The guard is in the "mangle" table because that runs before the normal
    # firewall ("filter") table, where Tailscale accepts this traffic itself.
    #
    # NAT chain: "MASQUERADE" gives allowed traffic the gateway's own Tailscale
    # address on its way out.
    {
        echo "*mangle"
        echo ":$GUARD - [0:0]"
        echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
        for net in $NETS; do echo "-A $GUARD -s $net -j RETURN"; done
        echo "-A $GUARD -j DROP"
        echo "COMMIT"
        echo "*nat"
        echo ":$NAT - [0:0]"
        for net in $NETS; do echo "-A $NAT -s $net -j MASQUERADE"; done
        echo "COMMIT"
    } | iptables-restore --noflush

    # A chain does nothing until a built-in chain jumps to it. "-C" checks for
    # the jump, and it is added only if missing, so there are no duplicates.
    # "-o tailscale0" means only traffic going out to Tailscale is affected.
    # FORWARD is traffic passing through the gateway, not from the gateway.
    iptables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null ||
        iptables -t mangle -I FORWARD 1 -o $IFACE -j $GUARD
    iptables -t nat -C POSTROUTING -o $IFACE -j $NAT 2>/dev/null ||
        iptables -t nat -A POSTROUTING -o $IFACE -j $NAT

    # The allowed list is IPv4 only, so new IPv6 connections are all blocked.
    # Without this, a blocked network could get through over IPv6.
    if command -v ip6tables-restore >/dev/null 2>&1; then
        {
            echo "*mangle"
            echo ":$GUARD - [0:0]"
            echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
            echo "-A $GUARD -j DROP"
            echo "COMMIT"
        } | ip6tables-restore --noflush
        ip6tables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null ||
            ip6tables -t mangle -I FORWARD 1 -o $IFACE -j $GUARD
    fi
}

# Remove one of our chains.
#   $1 command (iptables or ip6tables)   $2 table
#   $3 built-in chain that jumps to it   $4 our chain
# The order matters: a chain can be deleted only when nothing jumps to it and it
# is empty. Errors are ignored because the chain may already be gone.
drop_chain() {
    while "$1" -t "$2" -D "$3" -o $IFACE -j "$4" 2>/dev/null; do :; done
    "$1" -t "$2" -F "$4" 2>/dev/null || true
    "$1" -t "$2" -X "$4" 2>/dev/null || true
}

# Remove rules from an older setup, which put one NAT rule per network straight
# into POSTROUTING. Only rules with exactly that shape are matched:
#   -A POSTROUTING -s <network> -o tailscale0 -j MASQUERADE
drop_old_rules() {
    iptables -t nat -S POSTROUTING |
        awk -v i=$IFACE '$1 == "-A" && $3 == "-s" && $5 == "-o" && $6 == i && $8 == "MASQUERADE" && NF == 8 { print $4 }' |
        while read -r net; do
            iptables -t nat -D POSTROUTING -s "$net" -o $IFACE -j MASQUERADE
        done
}

# Remove every rule this script made, old and new.
remove_rules() {
    drop_chain iptables mangle FORWARD $GUARD
    drop_chain iptables nat POSTROUTING $NAT
    ! command -v ip6tables >/dev/null 2>&1 || drop_chain ip6tables mangle FORWARD $GUARD
    drop_old_rules
}

# ---------------------------------------------------------------------------
# Running at startup and every minute
# ---------------------------------------------------------------------------

# Write the two systemd files:
#   ts-masq.service  runs "apply" once, at startup and when the timer asks.
#                    RequiresMountsFor makes it wait until /data is ready.
#   ts-masq.timer    starts the service 30 seconds after boot, then every
#                    60 seconds.
#
# They are real files, not links into /data, because systemd reads them at boot
# before /data is ready. Old files or links are removed first, so that writing
# here can never write through an old link.
write_units() {
    rm -f "$UNITS/ts-masq.service" "$UNITS/ts-masq.timer"
    rm -f "$DIR/ts-masq.service" "$DIR/ts-masq.timer"
    cat > "$UNITS/ts-masq.service" <<UNIT
[Unit]
Description=Tailscale access for chosen local networks
Wants=tailscaled.service
After=tailscaled.service
RequiresMountsFor=$DIR

[Service]
Type=oneshot
ExecStart=$SCRIPT apply

[Install]
WantedBy=multi-user.target
UNIT
    cat > "$UNITS/ts-masq.timer" <<UNIT
[Unit]
Description=Put the Tailscale access rules back if they go missing

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
Unit=ts-masq.service

[Install]
WantedBy=timers.target
UNIT
}

# ---------------------------------------------------------------------------
# Forwarding Tailscale names in UniFi DNS
# ---------------------------------------------------------------------------

# Say why the DNS policy was not added ($1), and how to add it by hand.
dns_by_hand() {
    echo "$1"
    echo "To add it by hand: UniFi Network > Settings > Policy Engine > Policy Table"
    echo "  Create New Policy > DNS > Forward Domain"
    echo "  Domain:     ${domain:-your tailnet name, such as example-name.ts.net}"
    echo "  DNS server: $TS_DNS"
}

# Call the UniFi Network API on this gateway: unifi_api METHOD PATH [JSON]
# The key goes to curl through a pipe, because other programs can see command
# lines. "-k" accepts UniFi's self-signed certificate, which is fine here: the
# address is this gateway itself, so the call never leaves it.
unifi_api() {
    printf 'header = "X-API-KEY: %s"\n' "$key" |
        curl -sSfk --max-time 20 -K - -X "$1" -H 'Content-Type: application/json' \
            ${3:+-d "$3"} "$API$2"
}

# Print the server that our domain is forwarded to, or nothing if there is no
# such policy. UniFi returns the policies in pages, so go through all of them.
find_forward() {
    offset=0
    while :; do
        page="$(unifi_api GET "/sites/$site/dns/policies?offset=$offset&limit=200")" || return 1
        echo "$page" | jq -r --arg d "$domain" '
            .data[] | select(.type == "FORWARD_DOMAIN" and .domain == $d)
            | .ipAddress + (if .enabled == false then " (turned off)" else "" end)' || return 1
        offset=$((offset + 200))
        [ "$offset" -lt "$(echo "$page" | jq -r '.totalCount // 0')" ] || break
    done
}

# Get a UniFi API key and test it. Nothing is changed in here.
# The key comes from the UNIFI_API_KEY variable, or is asked for if that is not
# set. It is only kept in memory. On a problem, "reason" says what went wrong.
prepare_dns() {
    # Move the key out of the environment, so no other program we start gets it.
    key="${UNIFI_API_KEY:-}"
    unset UNIFI_API_KEY
    domain=""
    command -v jq >/dev/null 2>&1 || { reason="jq is missing on this gateway."; return 1; }

    # Tailscale knows its own domain, so there is nothing to type.
    domain="$(tailscale status --json 2>/dev/null | jq -r '.MagicDNSSuffix // empty')" || domain=""
    case "$domain" in
        "" | *[!A-Za-z0-9.-]*) domain=""; reason="Could not read your tailnet name."; return 1 ;;
    esac

    if [ -n "$key" ]; then
        echo "Using the API key from UNIFI_API_KEY."
    else
        echo "UNIFI_API_KEY is not set, so paste a key here."
        echo "You can make one in UniFi Network > Integrations. It is only used on this gateway."
        printf 'API key (not shown or saved, Enter to skip): '
        # Hide the key while it is typed. The trap turns the display back on if
        # the user presses Ctrl+C.
        if [ -t 0 ]; then trap 'stty echo; echo; exit 1' INT TERM; stty -echo; fi
        read -r key || key=""
        if [ -t 0 ]; then stty echo; trap - INT TERM; fi
        echo
    fi
    [ -n "$key" ] || { reason="No API key given."; return 1; }
    # Refuse anything that could break out of the header line.
    case "$key" in *[!A-Za-z0-9._~+/=-]*) reason="That does not look like an API key."; return 1 ;; esac

    # Test the key by reading. Policies belong to a site, and a gateway normally
    # has exactly one. Two would give two lines, which the pattern refuses.
    site="$(unifi_api GET "/sites?offset=0&limit=200" | jq -r '.data[].id')" || site=""
    case "$site" in
        "" | *[!A-Za-z0-9-]*) reason="The API key did not work, or there is not exactly one UniFi site."; return 1 ;;
    esac
    current="$(find_forward)" || { reason="The API key could not read the DNS policies."; return 1; }
    echo "PASS API key works"
}

# Add the DNS policy that sends Tailscale names to Tailscale's DNS server.
# Run prepare_dns first. It never adds a second policy, and never changes one
# that is already there.
add_dns() {
    if [ "$current" = "$TS_DNS" ]; then echo "PASS DNS policy is already there"; return 0; fi
    if [ -n "$current" ]; then
        dns_by_hand "UniFi already forwards $domain to $current. Left as it is."
        return 1
    fi

    # Adding it can pause DNS on the gateway for a second or two.
    unifi_api POST "/sites/$site/dns/policies" \
        "{\"type\":\"FORWARD_DOMAIN\",\"enabled\":true,\"domain\":\"$domain\",\"ipAddress\":\"$TS_DNS\"}" >/dev/null ||
        { dns_by_hand "UniFi refused the DNS policy."; return 1; }
    # Read it back, so PASS means that UniFi really saved it.
    current="$(find_forward)" || current=""
    [ "$current" = "$TS_DNS" ] || { dns_by_hand "Could not confirm that UniFi saved the DNS policy."; return 1; }
    echo "PASS DNS policy added: $domain -> $TS_DNS"
}

# Ask at the start of the install whether to set up DNS too, and test the key
# right away. The answer ends up in "dns": yes, no or failed.
ask_dns() {
    dns=no
    echo "Tailscale names (like my-device.example-name.ts.net) need a UniFi DNS policy."
    printf 'Add it too, using a UniFi API key? (y/N): '
    read -r answer || answer=""
    case "$answer" in
        [Yy] | [Yy][Ee][Ss])
            if prepare_dns; then dns=yes; else dns=failed; echo "$reason Skipping DNS."; fi ;;
    esac
    echo
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

# Turn everything on with the saved networks.
# "enable" makes systemd start it at boot. "restart" runs it right now.
enable() {
    load
    write_units
    systemctl daemon-reload
    systemctl enable ts-masq.service
    systemctl restart ts-masq.service
    systemctl enable ts-masq.timer
    systemctl restart ts-masq.timer
}

# Turn everything off, but keep the files. The timer is stopped first, or it
# would put the rules straight back. This removes the block too.
disable() {
    systemctl disable --now ts-masq.timer 2>/dev/null || true
    systemctl disable --now ts-masq.service 2>/dev/null || true
    remove_rules
    # Keep the saved networks in the status file, ready for "enable".
    [ ! -s "$CONF" ] || NETS="$(cat "$CONF")"
    write_status disabled
}

# Show the status file, then test each part. Returns an error if any test fails.
check() {
    load
    bad=0
    # row "name" "command": prints PASS if the command works, FAIL if not.
    row() { if eval "$2" >/dev/null 2>&1; then echo "PASS $1"; else echo "FAIL $1"; bad=1; fi; }
    [ ! -f "$STATUS" ] || cat "$STATUS"
    row "last run worked" "grep -qx state=active $STATUS"
    row "status file matches this version" "grep -qx version=$VERSION $STATUS"
    row "Tailscale is up" "ip link show $IFACE"
    row "timer is running" "systemctl is-active ts-masq.timer"
    row "block is on" "iptables -t mangle -C FORWARD -o $IFACE -j $GUARD && iptables -t mangle -C $GUARD -j DROP"
    row "NAT is on" "iptables -t nat -C POSTROUTING -o $IFACE -j $NAT"
    for net in $NETS; do
        row "$net is allowed" "iptables -t mangle -C $GUARD -s $net -j RETURN && iptables -t nat -C $NAT -s $net -j MASQUERADE"
    done
    row "IPv6 block is on" "ip6tables -t mangle -C FORWARD -o $IFACE -j $GUARD && ip6tables -t mangle -C $GUARD -j DROP"
    return $bad
}

# Run the command given on the command line.
case "${1:-}" in
    install)
        # systemd runs the copy in /data, so it has to be there.
        [ -f "$SCRIPT" ] || die "copy this script to $SCRIPT first"
        show_current
        # All questions come first. Nothing changes until the final Y.
        ask_dns
        ask
        # Save the confirmed networks, sorted and without repeats.
        for net in $NETS; do echo "$net"; done | sort -u > "$CONF.new"
        mv "$CONF.new" "$CONF"
        chmod 755 "$SCRIPT"
        enable
        # The new rules are in place by now, so the old ones can go.
        drop_old_rules
        check
        # DNS is optional, so a problem here does not fail the install.
        echo
        case "$dns" in
            yes)    add_dns || true ;;
            failed) dns_by_hand "DNS was skipped. $reason" ;;
            no)     echo "DNS was skipped. To add it later, run: $SCRIPT dns" ;;
        esac
        ;;
    apply) run_apply ;;
    status) [ -f "$STATUS" ] || die "no status yet, run: $SCRIPT install"; cat "$STATUS" ;;
    check) check ;;
    dns)
        prepare_dns || { dns_by_hand "$reason"; exit 1; }
        add_dns
        ;;
    enable) enable ;;
    disable) disable ;;
    uninstall)
        disable
        rm -f "$UNITS/ts-masq.timer" "$UNITS/ts-masq.service"
        rm -f "$CONF" "$STATUS" "$SCRIPT"
        # Tell systemd that its two files are gone.
        systemctl daemon-reload
        ;;
    *) die "use: install | apply | check | dns | status | disable | enable | uninstall" ;;
esac
