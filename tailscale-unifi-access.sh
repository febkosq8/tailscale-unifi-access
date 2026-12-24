#!/bin/sh
#
# tailscale-unifi-access.sh - let local networks use Tailscale on a UniFi gateway.
#
# What it does:
#   1. Local networks can open connections to Tailscale devices.
#   2. If you limit it to specific networks, all others are blocked from that.
#   3. Replies always pass, so Tailscale devices can still reach local ones.
#
# How it does it:
#   - A NAT chain (TS_LAN_NAT) makes allowed traffic use the gateway's own
#     Tailscale address, so Tailscale devices know where to send replies.
#   - A firewall chain (TS_LAN_GUARD) blocks every network that is not allowed.
#     It is there only if you limit access.
#   - A systemd timer runs "apply" every minute, because UniFi can clear custom
#     firewall rules when its settings change.
#   - A UniFi DNS policy, if you want it, makes Tailscale names work.
#
# Usage: tailscale-unifi-access.sh <command>
#   install    check the versions, ask about DNS and networks, turn it on
#   apply      put the firewall rules in place (the timer runs this)
#   check      check the versions and test each part, one PASS or FAIL per row
#   dns        add the UniFi DNS policy for Tailscale names
#   status     show the version, state, last run and allowed networks
#   disable    remove the rules and stop the timer, but keep the files
#   enable     turn it back on with the saved networks
#   uninstall  remove the rules and every file this script made
#
# Option for every command:
#   --verbose, -v          also show [DEBUG] lines: what it runs and finds. They
#                          never show the API key.
#
# Options for "uninstall":
#   --api-key KEY          remove the UniFi DNS policy too, without asking
#   --yes, -y              ask nothing, and leave the DNS policy unless there is
#                          an --api-key
#
# Options for "install". Each one answers a question, so it is not asked:
#   --allow all            no limit, every local network gets access
#   --allow Core,Office    limit access to these networks: use names, address
#                          ranges (192.168.20.0/24) or bridges (br20)
#   --dns, --no-dns        add the UniFi DNS policy, or leave it out
#   --api-key KEY          the UniFi API key for DNS. This turns --dns on, unless
#                          --no-dns is there too. "dns" takes this option as well.
#   --save-key             save the API key on this gateway once it works, so later
#                          runs do not ask for it. "dns" takes this option as well.
#   --yes, -y              ask nothing at all. This needs --allow, and leaves DNS
#                          out unless there is an --api-key or a saved key.

# Stop on any error (-e) and on any variable that was never set (-u).
set -eu

# Raise this with each release. It is saved in the status file.
VERSION="0.5.0"
REPO="https://github.com/febkosq8/tailscale-unifi-access"

# /data survives reboots and firmware updates on UniFi gateways.
# The TS_ACCESS_* variables are only for testing in another folder.
DIR="${TS_ACCESS_DIR:-/data/tailscale-unifi-access}"
UNITS="${TS_ACCESS_UNITS:-/etc/systemd/system}"
RUN="${TS_ACCESS_RUN:-/run}"  # where UniFi keeps its live DHCP settings

SCRIPT="$DIR/tailscale-unifi-access.sh"         # this script
CONF="$DIR/tailscale-unifi-access.conf"         # "all", or allowed networks, one per line
STATUS="$DIR/tailscale-unifi-access.status"     # record of the last run
KEYFILE="$DIR/tailscale-unifi-access.key"       # the UniFi API key, only if you chose to save it

IFACE=tailscale0    # Tailscale's network interface
NAT=TS_LAN_NAT      # our chain in the "nat" table
GUARD=TS_LAN_GUARD  # our chain in the "mangle" table

TS_DNS=100.100.100.100  # Tailscale's DNS server, the same for everyone
API=https://127.0.0.1/proxy/network/integration/v1  # UniFi's API, on this gateway

key=""     # the UniFi API key, from --api-key, the saved file or typed in
domain=""  # the tailnet name, filled in by find_domain
old_key=no # yes if the saved key turned out not to work

# Print a message. Tables, questions and saved values have no prefix.
info() { echo "[INFO] $*"; }
success() { echo "[SUCCESS] $*"; }
error() { echo "[ERROR] $*" >&2; }

# Print an error and stop.
die() { error "$*"; exit 1; }

# Extra lines for --verbose. They go to the error output, because some functions
# hand their normal output to other code. Never pass the API key to these.
#   debug "text"        print a message
#   debug_run command   run a command that only reads, and print what it says
#   debug_copy          pass lines on to the next command, and print them too
debug() { [ "$VERBOSE" = no ] || echo "[DEBUG] $*" >&2; }
debug_run() {
    [ "$VERBOSE" = yes ] || return 0
    debug "$*"
    "$@" 2>&1 | sed 's/^/[DEBUG]   /' >&2 || true
}
debug_copy() {
    if [ "$VERBOSE" = no ]; then cat; return; fi
    while IFS= read -r line; do debug "  $line"; printf '%s\n' "$line"; done
}

# Start a new part of the output.
section() { echo; echo "=== $1 ==="; }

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

# Read the saved choice into LIMIT and NETS.
#   "all"            no limit: NETS becomes every local network there is now, so
#                    a new network gets access the next time the timer runs.
#   a list of them   limit: NETS is that list, and all others are blocked.
# Each network is checked before it is used in a firewall rule, in case the file
# was edited by hand.
load() {
    [ -s "$CONF" ] || die "no networks saved, run: $SCRIPT install"
    if [ "$(cat "$CONF")" = all ]; then
        LIMIT=no
        NETS="$(local_nets | cut -d ' ' -f 1)"
    else
        LIMIT=yes
        NETS="$(cat "$CONF")"
    fi
    for net in $NETS; do valid_cidr "$net" || die "bad network in $CONF: $net"; done
    debug "Read $CONF: limit=$LIMIT, networks:" $NETS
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

# Every change is a task, and the tasks are shown in one table at the end:
#   begin "Rules applied"   this task starts now
#   finish [status]         it is over, "Done" if no status is given
#   show_tasks              print the table
# If the script stops halfway, "stopped" prints the table with that task Failed.
task=""
tasks=""
begin() { task="$1"; trap stopped EXIT; }
finish() {
    tasks="$tasks$(printf '%s\t%s' "$task" "${1:-Done}")
"
    task=""
}
show_tasks() {
    trap - EXIT
    printf 'Task\tStatus\n%s' "$tasks" | table
    tasks=""
}
stopped() {
    [ -z "$task" ] || finish Failed
    [ -z "$tasks" ] || show_tasks
}

# Ask a yes or no question: yes_no "question". Enter means no.
# Anything unclear stops the script, so a typing mistake never picks an answer.
yes_no() {
    printf '%s (y/N): ' "$1"
    read -r answer || die "no answer, nothing changed"
    case "$answer" in
        [Yy] | [Yy][Ee][Ss]) return 0 ;;
        "" | [Nn] | [Nn][Oo]) return 1 ;;
        *) die "answer y or n, nothing changed" ;;
    esac
}

# Turn the --allow list into NETS, for example "Core, 192.168.20.0/24".
# Each item must match exactly one network. Capital letters do not matter.
pick_allowed() {
    rest="$ALLOW,"
    while [ -n "$rest" ]; do
        # Take the part before the first comma, without spaces around it.
        want="$(echo "${rest%%,*}" | sed 's/^ *//; s/ *$//')"
        rest="${rest#*,}"
        [ -n "$want" ] || continue
        net="$(echo "$list" | awk -v want="$want" '
            { name = $0; sub(/^[^ ]+ [^ ]+ /, "", name)
              if ($1 == want || $2 == want || tolower(name) == tolower(want)) print $1 }')"
        [ -n "$net" ] || die "no network called \"$want\", nothing changed"
        [ "$(echo "$net" | wc -l)" -eq 1 ] ||
            die "more than one network is called \"$want\", use its address range, nothing changed"
        NETS="$NETS $net"
    done
}

# Show the local networks, ask whether to limit access and to which networks,
# and ask for a final yes. The answers end up in LIMIT (yes or no) and NETS (the
# allowed networks). Nothing is saved or changed in here.
ask() {
    debug_run ip -4 route show scope link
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

    LIMIT=no
    NETS=""
    if [ "$ALLOW" = all ]; then
        : # no limit, as asked for with --allow
    elif [ -n "$ALLOW" ]; then
        LIMIT=yes
        pick_allowed
        [ -n "$NETS" ] || die "--allow has no networks, nothing changed"
    elif info "All of them can use Tailscale, guest and IoT networks too, unless you limit it."
        yes_no "Limit Tailscale to specific UniFi networks?"; then
        LIMIT=yes
        # The list comes in through number 3, because the answers use the
        # normal input.
        while read -r net bridge name <&3; do
            if yes_no "  Allow $name ($net)?"; then NETS="$NETS $net"; fi
        done 3<<LIST
$list
LIST
        [ -n "$NETS" ] || die "no network allowed, nothing changed"
    fi

    # Show what will happen to every network, not only the allowed ones.
    echo
    echo "Your choice:"
    {
        printf '#\tName\tNetwork\tTailnet access\n'
        number=0
        echo "$list" | while read -r net bridge name; do
            number=$((number + 1))
            access=Blocked
            [ "$LIMIT" = yes ] || access=Allowed
            case " $NETS " in *" $net "*) access=Allowed ;; esac
            printf '%s\t%s\t%s\t%s\n' "$number" "$name" "$net" "$access"
        done
    } | table
    if [ "$LIMIT" = yes ]; then
        info "Networks you add later are blocked until you allow them."
    else
        info "Networks you add later get access too."
    fi

    if [ "$YES" = yes ]; then
        info "Confirmed with --yes"
        return 0
    fi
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
        # The saved choice, with all networks on one line.
        echo "allowed_networks=$([ ! -f "$CONF" ] || tr '\n' ' ' < "$CONF" | sed 's/ $//')"
    } > "$STATUS.new"
    mv "$STATUS.new" "$STATUS"
}

# Print one value from the status file, for example: saved version
saved() { sed -n "s/^$1=//p" "$STATUS"; }

# Say if GitHub has a newer release than this script. It only tells, and never
# updates anything or fails the command.
# GitHub sends ".../releases/latest" on to ".../releases/tag/v1.2.3", so the
# version is read from that address, with nothing to download.
show_update() {
    latest="$(curl -fsS --max-time 5 -o /dev/null -w '%{redirect_url}' "$REPO/releases/latest" 2>/dev/null)" || latest=""
    debug "Latest release, from $REPO/releases/latest: ${latest:-no answer}"
    latest="${latest##*/tag/v}"
    case "$latest" in
        "$VERSION") info "Up to date: $VERSION is the latest release" ;;
        "" | *[!0-9.]*) info "Could not check for a newer version" ;;
        *)
            # "sort -V" sorts by version number, so 0.10.0 comes after 0.9.0.
            newest="$(printf '%s\n' "$VERSION" "$latest" | sort -V | tail -n 1)"
            if [ "$newest" = "$VERSION" ]; then
                info "Up to date: $VERSION is newer than the latest release, $latest"
            else
                info "Update available: $latest (this is $VERSION). See $REPO/blob/main/docs/management.md#upgrading"
            fi ;;
    esac
}

# Check that this gateway can work with this script, one row per check.
# Returns an error if any row says No, except the tailnet name, which is only
# needed for the DNS policy.
#   UniFi OS    version 2 or later, the same as tailscale-unifi needs.
#   TUN mode    the mode with a tailscale0 interface, which the rules need.
sanity() {
    section "Sanity check"
    debug_run ubnt-device-info firmware_detail
    debug_run tailscale version
    debug_run ip link show $IFACE
    sane=0
    fix=""   # how to solve the first problem
    rows=""  # the table, one line per check
    # add "check" "found" "OK?": adds a row. A fourth value is a fix, and means
    # that this problem stops the install.
    add() {
        rows="$rows$(printf '%s\t%s\t%s' "$1" "$2" "$3")
"
        [ -n "${4:-}" ] || return 0
        sane=1
        [ -n "$fix" ] || fix="$4"
    }

    if [ "$(id -u)" = 0 ]; then
        add "Root user" Yes Yes
    else
        add "Root user" No No "Run this as root on the gateway."
    fi

    if command -v ubnt-device-info >/dev/null 2>&1; then
        model="$(ubnt-device-info model 2>/dev/null | head -n 1)" || model=""
        add "UniFi device" "${model:-Unknown model}" Yes
    else
        add "UniFi device" "Not found" No "Run this on a UniFi gateway."
    fi

    os="$(ubnt-device-info firmware_detail 2>/dev/null |
        sed -n 's/^v\{0,1\}\([0-9][0-9]*\(\.[0-9][0-9]*\)\{0,2\}\).*/\1/p' | head -n 1)" || os=""
    if [ -z "$os" ]; then
        add "UniFi OS" "Not found" Unknown
    elif [ "${os%%.*}" -lt 2 ]; then
        add "UniFi OS" "$os" "No, needs 2 or later" "Update UniFi OS to version 2 or later first."
    else
        add "UniFi OS" "$os" Yes
    fi

    ts="$(tailscale version 2>/dev/null | head -n 1)" || ts=""
    if [ -n "$ts" ]; then
        add "Tailscale" "$ts" Yes
    else
        add "Tailscale" "Not installed" No "Install Tailscale first: https://github.com/SierraSoftworks/tailscale-unifi"
    fi
    if tailscale status >/dev/null 2>&1; then
        add "Tailscale status" Connected Yes
    else
        add "Tailscale status" "Not connected" No "Connect Tailscale first, run: tailscale up"
    fi
    if ip link show $IFACE >/dev/null 2>&1; then
        add "TUN mode" On Yes
    else
        add "TUN mode" Off No "Switch to TUN mode first: https://github.com/SierraSoftworks/tailscale-unifi#switch-to-tun-mode"
    fi

    if find_domain; then
        add "Tailnet name" "$domain" Yes
    else
        add "Tailnet name" "Not found" "No, DNS is skipped"
    fi

    printf 'Check\tFound\tOK\n%s' "$rows" | table
    [ -z "$fix" ] || info "$fix"
    return $sane
}

# Before asking anything, say what is already on this gateway.
# The status file says what the last run did. The rules are checked live as
# well, because UniFi may have cleared them since then.
show_current() {
    echo
    if [ -f "$STATUS" ]; then
        info "Already installed:"
        echo "  Version:   $(saved version) (this script is $VERSION)"
        echo "  State:     $(saved state)"
        echo "  Last run:  $(saved last_run)"
        echo "  Allowed:   $(saved allowed_networks)"
        if iptables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null; then
            echo "  Block now: on"
        else
            echo "  Block now: off"
        fi
    else
        info "Not installed yet."
    fi
}

# Run "apply" and record how it went. If any step fails, the script exits early
# and the trap records "failed". If it works, the trap is removed first.
run_apply() {
    trap 'write_status failed; stopped' EXIT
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

    # Build our chains and load them with iptables-restore:
    #   ":CHAIN" creates the chain, or empties it if it is already there.
    #   "--noflush" leaves every other firewall rule alone.
    #   Each table changes in one step, so a chain is never half built.
    #
    # NAT chain: "MASQUERADE" gives allowed traffic the gateway's own Tailscale
    # address on its way out.
    #
    # Guard chain, only when access is limited, read from top to bottom:
    #   1. Replies to connections that are already open: let through.
    #   2. New connections from an allowed network: let through.
    #   3. Everything else: drop.
    # "RETURN" means "no objection here, carry on with the other rules".
    #
    # The guard is in the "mangle" table because that runs before the normal
    # firewall ("filter") table, where Tailscale accepts this traffic itself.
    debug "Loading with iptables-restore --noflush:"
    {
        if [ "$LIMIT" = yes ]; then
            echo "*mangle"
            echo ":$GUARD - [0:0]"
            echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
            for net in $NETS; do echo "-A $GUARD -s $net -j RETURN"; done
            echo "-A $GUARD -j DROP"
            echo "COMMIT"
        fi
        echo "*nat"
        echo ":$NAT - [0:0]"
        for net in $NETS; do echo "-A $NAT -s $net -j MASQUERADE"; done
        echo "COMMIT"
    } | debug_copy | iptables-restore --noflush

    # A chain does nothing until a built-in chain jumps to it. "-C" checks for
    # the jump, and it is added only if missing, so there are no duplicates.
    # "-o tailscale0" means only traffic going out to Tailscale is affected.
    iptables -t nat -C POSTROUTING -o $IFACE -j $NAT 2>/dev/null ||
        iptables -t nat -A POSTROUTING -o $IFACE -j $NAT

    # With no limit, take away the block that an earlier choice may have left.
    if [ "$LIMIT" = no ]; then
        drop_guard
        return 0
    fi

    # FORWARD is traffic passing through the gateway, not from the gateway.
    iptables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null ||
        iptables -t mangle -I FORWARD 1 -o $IFACE -j $GUARD

    # The allowed list is IPv4 only, so new IPv6 connections are all blocked.
    # Without this, a blocked network could get through over IPv6.
    if command -v ip6tables-restore >/dev/null 2>&1; then
        debug "Loading with ip6tables-restore --noflush:"
        {
            echo "*mangle"
            echo ":$GUARD - [0:0]"
            echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
            echo "-A $GUARD -j DROP"
            echo "COMMIT"
        } | debug_copy | ip6tables-restore --noflush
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
    debug "Removing $4 from the $2 table with $1"
    while "$1" -t "$2" -D "$3" -o $IFACE -j "$4" 2>/dev/null; do :; done
    "$1" -t "$2" -F "$4" 2>/dev/null || true
    "$1" -t "$2" -X "$4" 2>/dev/null || true
}

# Remove the block, for IPv4 and IPv6.
drop_guard() {
    drop_chain iptables mangle FORWARD $GUARD
    ! command -v ip6tables >/dev/null 2>&1 || drop_chain ip6tables mangle FORWARD $GUARD
}

# Remove every rule this script made.
remove_rules() {
    drop_guard
    drop_chain iptables nat POSTROUTING $NAT
}

# ---------------------------------------------------------------------------
# Running at startup and every minute
# ---------------------------------------------------------------------------

# Write the two systemd files:
#   .service  runs "apply" once, at startup and when the timer asks. "auto" says
#             that no person ran it, so it does not look for updates.
#             RequiresMountsFor makes it wait until /data is ready.
#   .timer    starts the service 30 seconds after boot, then every 60 seconds.
#
# They are real files, not links into /data, because systemd reads them at boot
# before /data is ready.
write_units() {
    cat > "$UNITS/tailscale-unifi-access.service" <<UNIT
[Unit]
Description=Tailscale access for local networks
Documentation=$REPO
Wants=tailscaled.service
After=tailscaled.service
RequiresMountsFor=$DIR

[Service]
Type=oneshot
ExecStart=$SCRIPT apply auto

[Install]
WantedBy=multi-user.target
UNIT
    cat > "$UNITS/tailscale-unifi-access.timer" <<UNIT
[Unit]
Description=Put the Tailscale access rules back if they go missing
Documentation=$REPO

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
Unit=tailscale-unifi-access.service

[Install]
WantedBy=timers.target
UNIT
}

# ---------------------------------------------------------------------------
# Forwarding Tailscale names in UniFi DNS
# ---------------------------------------------------------------------------

# Say why the DNS policy was not added ($1), and how to add it by hand.
dns_by_hand() {
    error "$1"
    info "To add it by hand: UniFi Network > Settings > Policy Engine > Policy Table"
    info "  Create New Policy > DNS > Forward Domain"
    info "  Domain:     ${domain:-your tailnet name, such as example-name.ts.net}"
    info "  DNS server: $TS_DNS"
}

# Call the UniFi Network API on this gateway: unifi_api METHOD PATH [JSON]
# The key goes to curl through a pipe, because other programs can see command
# lines. "-k" accepts UniFi's self-signed certificate, which is fine here: the
# address is this gateway itself, so the call never leaves it.
unifi_api() {
    debug "UniFi API: $1 $API$2 ${3:-}"
    printf 'header = "X-API-KEY: %s"\n' "$key" |
        curl -sSfk --max-time 20 -K - -X "$1" -H 'Content-Type: application/json' \
            ${3:+-d "$3"} "$API$2"
}

# Print the server that our domain is forwarded to, or nothing if there is no
# such policy. "find_forward id" prints the ID of the policy instead. UniFi
# returns the policies in pages, so go through all of them.
find_forward() {
    offset=0
    while :; do
        page="$(unifi_api GET "/sites/$site/dns/policies?offset=$offset&limit=200")" || return 1
        echo "$page" | jq -r --arg d "$domain" --arg want "${1:-server}" '
            .data[] | select(.type == "FORWARD_DOMAIN" and .domain == $d)
            | if $want == "id" then .id else .ipAddress + (if .enabled == false then " (turned off)" else "" end) end' || return 1
        offset=$((offset + 200))
        [ "$offset" -lt "$(echo "$page" | jq -r '.totalCount // 0')" ] || break
    done
}

# Ask Tailscale for the tailnet name, so there is nothing to type.
# On a problem, "reason" says what went wrong.
find_domain() {
    command -v jq >/dev/null 2>&1 || { reason="jq is missing on this gateway."; return 1; }
    domain="$(tailscale status --json 2>/dev/null | jq -r '.MagicDNSSuffix // empty')" || domain=""
    case "$domain" in
        "" | *[!A-Za-z0-9.-]*) domain=""; reason="Could not read your tailnet name."; return 1 ;;
    esac
}

# Show enough of a key to recognize it: avxxxxxxxxda. A short one is hidden whole.
mask() {
    if [ ${#1} -lt 8 ]; then echo xxxxxxxx; return; fi
    echo "$1" | sed 's/^\(..\).*\(..\)$/\1xxxxxxxx\2/'
}

# Read a key into "key", showing an x for each character. The terminal normally
# gives a whole line at a time, so it is switched to one character at a time. The
# trap switches it back if the user presses Ctrl+C.
read_key() {
    key=""
    if [ ! -t 0 ]; then
        read -r key || key=""
        echo
        return 0
    fi
    terminal="$(stty -g)"
    trap 'stty "$terminal"; echo; exit 1' INT TERM
    stty -echo -icanon min 1 time 0
    backspace="$(printf '\b')"
    delete="$(printf '\177')"
    while :; do
        char="$(dd bs=1 count=1 2>/dev/null)"
        case "$char" in
            "") break ;;  # Enter
            "$backspace" | "$delete")
                [ -z "$key" ] || { key="${key%?}"; printf '\b \b'; } ;;
            *) key="$key$char"; printf x ;;
        esac
    done
    stty "$terminal"
    trap - INT TERM
    echo
}

# Test the key by reading from UniFi, which changes nothing. This also fills in
# "site", and "current": where our domain is forwarded to now. On a problem,
# "reason" says what went wrong.
test_key() {
    # Refuse anything that could break out of the header line.
    case "$key" in *[!A-Za-z0-9._~+/=-]*) reason="That does not look like an API key."; return 1 ;; esac

    # Policies belong to a site, and a gateway normally has exactly one. Two would
    # give two lines, which the pattern refuses.
    site="$(unifi_api GET "/sites?offset=0&limit=200" | jq -r '.data[].id')" || site=""
    case "$site" in
        "" | *[!A-Za-z0-9-]*) reason="The API key $(mask "$key") did not work, or there is not exactly one UniFi site."; return 1 ;;
    esac
    current="$(find_forward)" || { reason="The API key $(mask "$key") could not read the DNS policies."; return 1; }
    debug "UniFi site $site forwards $domain to: ${current:-nothing yet}"
}

# Get a UniFi API key that works. Run find_domain first. Nothing is changed.
# It takes the key from --api-key, then the saved file, and then asks for one.
# On a problem, "reason" says what went wrong.
prepare_dns() {
    if [ -n "$key" ]; then
        info "Using the API key you gave."
        test_key || return 1
        success "The API key works."
        return 0
    fi

    if [ -s "$KEYFILE" ]; then
        key="$(cat "$KEYFILE")"
        info "Using the saved API key, $(mask "$key")."
        if test_key; then success "The API key works."; return 0; fi
        old_key=yes
        key=""
        # Without questions, this is as far as it goes.
        [ "$YES" = no ] || return 1
        error "$reason"
    fi

    [ "$YES" = no ] || { reason="No API key, use --api-key."; return 1; }
    info "Paste a UniFi API key here."
    info "To make one: UniFi Network > Integrations (icon at the bottom left)"
    info "  > Create New API Key. It is only used on this gateway."
    printf 'API key (shown as x, Enter to skip): '
    read_key
    [ -n "$key" ] || { reason="No API key given."; return 1; }
    test_key || return 1
    success "The API key works."

    # An uninstall removes the saved key, so there is nothing to ask.
    [ "$command" != uninstall ] || return 0
    if [ "$SAVE_KEY" = no ] &&
        yes_no "Save this key on the gateway, so you do not have to paste it again?"; then
        SAVE_KEY=yes
    fi
}

# Save the key if the user chose to, or remove a saved key that stopped working.
# Only root can read the file: umask 077 makes it private from the start.
save_key() {
    if [ "$SAVE_KEY" = yes ]; then
        begin "API key saved"
        (umask 077; printf '%s\n' "$key" > "$KEYFILE.new")
        mv "$KEYFILE.new" "$KEYFILE"
        finish
    elif [ "$old_key" = yes ]; then
        begin "Old API key removed"
        rm -f "$KEYFILE"
        finish
    fi
}

# Look up the DNS policy with the saved key. The answer ends up in "policy": On,
# or what is wrong with it, or "Not checked" and a "reason".
look_up_dns() {
    policy="Not checked"
    find_domain || return 0
    [ -s "$KEYFILE" ] || { reason="No API key is saved, so the DNS policy was not checked."; return 0; }
    key="$(cat "$KEYFILE")"
    test_key || return 0
    case "$current" in
        "$TS_DNS") policy=On ;;
        "") policy=Missing ;;
        "$TS_DNS (turned off)") policy="Turned off" ;;
        *) policy="Other server" ;;
    esac
}

# Add the DNS policy that sends Tailscale names to Tailscale's DNS server.
# Run prepare_dns first. It never adds a second policy, and never changes one
# that is already there.
add_dns() {
    begin "DNS policy for $domain"
    if [ "$current" = "$TS_DNS" ]; then finish "Already there"; return 0; fi
    if [ -n "$current" ]; then
        reason="UniFi already forwards $domain to $current. Left as it is."
        finish "Not added"
        return 1
    fi

    # Adding it can pause DNS on the gateway for a second or two.
    unifi_api POST "/sites/$site/dns/policies" \
        "{\"type\":\"FORWARD_DOMAIN\",\"enabled\":true,\"domain\":\"$domain\",\"ipAddress\":\"$TS_DNS\"}" >/dev/null ||
        { reason="UniFi refused the DNS policy."; finish Failed; return 1; }
    # Read it back, so Added means that UniFi really saved it.
    current="$(find_forward)" || current=""
    [ "$current" = "$TS_DNS" ] || { reason="Could not confirm that UniFi saved the DNS policy."; finish Failed; return 1; }
    finish Added
}

# Remove the DNS policy again. Run prepare_dns first. It only removes a policy
# that sends our tailnet name to Tailscale's DNS server, and nothing else.
remove_dns() {
    begin "DNS policy for $domain"
    case "$current" in
        "") finish "Not there"; return 0 ;;
        "$TS_DNS" | "$TS_DNS (turned off)") ;;
        *) reason="UniFi forwards $domain to another server."; finish "Not removed"; return 1 ;;
    esac
    id="$(find_forward id)" || id=""
    case "$id" in
        "" | *[!A-Za-z0-9-]*) reason="Could not find the DNS policy."; finish Failed; return 1 ;;
    esac
    unifi_api DELETE "/sites/$site/dns/policies/$id" >/dev/null ||
        { reason="UniFi refused to remove the DNS policy."; finish Failed; return 1; }
    # Look again, so Removed means that it is really gone.
    current="$(find_forward)" || current=unknown
    [ -z "$current" ] || { reason="Could not confirm that the DNS policy is gone."; finish Failed; return 1; }
    finish Removed
}

# Ask before the uninstall whether to remove the DNS policy too. This needs an API
# key again, unless it was saved. The answer ends up in "dns": yes or no.
ask_remove_dns() {
    dns=no
    if [ "$YES" = yes ] && [ -z "$KEY_DNS" ]; then return 0; fi
    if ! find_domain; then
        error "$reason The DNS policy is not removed."
    elif [ "$KEY_DNS" = yes ] ||
        yes_no "Remove the UniFi DNS policy for $domain too, using a UniFi API key?"; then
        if prepare_dns; then dns=yes; else error "$reason The DNS policy is not removed."; fi
    fi
}

# Ask at the start of the install whether to set up DNS too, and test the key
# right away. The answer ends up in "dns": yes, no or failed.
ask_dns() {
    dns=no
    [ "$WANT_DNS" != no ] || return 0
    if ! find_domain; then
        dns=failed
        error "$reason Skipping DNS."
    else
        info "For names like my-device.$domain to work, UniFi needs a DNS policy."
        if [ "$WANT_DNS" = yes ] || yes_no "Add it too, using a UniFi API key?"; then
            if prepare_dns; then dns=yes; else dns=failed; error "$reason Skipping DNS."; fi
        fi
    fi
    echo
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

# Turn everything on with the saved networks.
# "enable" makes systemd start it at boot. "restart" runs it right now.
enable() {
    load
    begin "Startup files written"
    debug "Writing tailscale-unifi-access.service and .timer to $UNITS"
    write_units
    systemctl daemon-reload
    systemctl --quiet enable tailscale-unifi-access.service
    systemctl --quiet enable tailscale-unifi-access.timer
    finish
    begin "Rules applied"
    debug "systemctl restart tailscale-unifi-access.service"
    systemctl restart tailscale-unifi-access.service
    debug_run iptables -t nat -S $NAT
    [ "$LIMIT" = no ] || debug_run iptables -t mangle -S $GUARD
    finish
    begin "Timer started"
    debug "systemctl restart tailscale-unifi-access.timer"
    systemctl restart tailscale-unifi-access.timer
    finish
}

# Turn everything off, but keep the files. The timer is stopped first, or it
# would put the rules straight back. This removes the block too.
disable() {
    begin "Timer stopped"
    debug "systemctl disable --now tailscale-unifi-access.timer, then .service"
    systemctl disable --now tailscale-unifi-access.timer 2>/dev/null || true
    systemctl disable --now tailscale-unifi-access.service 2>/dev/null || true
    # Look again after each task, so Done means that it really worked.
    ! systemctl is-active tailscale-unifi-access.timer >/dev/null 2>&1 || die "could not stop the timer"
    finish
    begin "Access and block removed"
    remove_rules
    ! iptables -t nat -C POSTROUTING -o $IFACE -j $NAT 2>/dev/null || die "could not remove the access rules"
    ! iptables -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null || die "could not remove the block"
    write_status disabled
    finish
}

# Show the status file, then test each part. Returns an error if any test fails.
check() {
    load
    bad=0
    results=""
    # row "name" "command": adds PASS if the command works, FAIL if not.
    row() {
        result=PASS
        eval "$2" >/dev/null 2>&1 || { result=FAIL; bad=1; }
        debug "$1: $2 -> $result"
        results="$results$(printf '%s\t%s' "$1" "$result")
"
    }
    [ ! -f "$STATUS" ] || { cat "$STATUS"; echo; }
    row "Last run worked" "grep -qx state=active $STATUS"
    row "Status file matches this version" "grep -qx version=$VERSION $STATUS"
    row "Tailscale is up" "ip link show $IFACE"
    row "Timer is running" "systemctl is-active tailscale-unifi-access.timer"
    row "NAT is on" "iptables -t nat -C POSTROUTING -o $IFACE -j $NAT"
    if [ "$LIMIT" = yes ]; then
        row "Block is on" "iptables -t mangle -C FORWARD -o $IFACE -j $GUARD && iptables -t mangle -C $GUARD -j DROP"
        row "IPv6 block is on" "ip6tables -t mangle -C FORWARD -o $IFACE -j $GUARD && ip6tables -t mangle -C $GUARD -j DROP"
        for net in $NETS; do
            row "$net is allowed" "iptables -t mangle -C $GUARD -s $net -j RETURN && iptables -t nat -C $NAT -s $net -j MASQUERADE"
        done
    else
        row "No network is blocked" "! iptables -t mangle -C FORWARD -o $IFACE -j $GUARD"
        for net in $NETS; do
            row "$net is allowed" "iptables -t nat -C $NAT -s $net -j MASQUERADE"
        done
    fi
    # During an install that leaves DNS out, there is nothing to say about it.
    if [ "$command" = check ] || [ "$dns" = yes ]; then
        # An install has just read the policy back from UniFi, with the key it has.
        if [ "$command" = install ]; then policy=On; else look_up_dns; fi
        case "$policy" in
            On) result=PASS ;;
            "Not checked") result="$policy" ;;
            *) result=FAIL; bad=1; reason="The DNS policy in UniFi is not right: $policy." ;;
        esac
        results="$results$(printf 'DNS policy\t%s' "$result")
"
    fi
    printf 'Check\tStatus\n%s' "$results" | table
    return $bad
}

# Read the command line: first the command, then its options.
command="${1:-}"
[ $# -eq 0 ] || shift
ALLOW=""     # --allow, or empty to ask
WANT_DNS=""  # yes, no, or empty to ask
SAVE_KEY=no  # yes means save the API key once it works
KEY_DNS=""   # yes if --api-key was used, because that asks for DNS too
YES=no       # yes means ask nothing
VERBOSE=no   # yes means show the [DEBUG] lines
AUTO=no      # yes means the service runs this, not a person
while [ $# -gt 0 ]; do
    case "$command $1" in
        "apply auto") AUTO=yes ;;
        *" --verbose" | *" -v") VERBOSE=yes ;;
        "install --yes" | "install -y" | "uninstall --yes" | "uninstall -y") YES=yes ;;
        "install --dns") WANT_DNS=yes ;;
        "install --no-dns") WANT_DNS=no ;;
        "install --save-key" | "dns --save-key") SAVE_KEY=yes ;;
        "install --allow")
            [ -n "${2:-}" ] || die "--allow needs a value: all, or networks such as Core,Office"
            ALLOW="$2"
            shift ;;
        "install --api-key" | "dns --api-key" | "uninstall --api-key")
            # Another option here means that the key was forgotten.
            case "${2:-}" in "" | --*) die "--api-key needs a value: your UniFi API key" ;; esac
            key="$2"
            KEY_DNS=yes
            shift ;;
        *) die "unknown option for $command: $1" ;;
    esac
    shift
done
[ -n "$WANT_DNS" ] || WANT_DNS="$KEY_DNS"
# A saved key means that DNS was wanted before, so there is no need to ask again.
if [ -z "$WANT_DNS" ] && [ -s "$KEYFILE" ]; then WANT_DNS=yes; fi
if [ "$command $YES" = "install yes" ]; then
    # No silent default here, because it would open Tailscale to every network.
    [ -n "$ALLOW" ] || die "--yes needs --allow all, or --allow with networks such as Core,Office"
    [ -n "$WANT_DNS" ] || WANT_DNS=no
fi

# Every command run by hand looks for a newer version first. The service does
# not, or it would ask GitHub every minute.
debug "Version $VERSION, command: $command, folder: $DIR"
[ "$AUTO" = yes ] || show_update

# Run the command.
case "$command" in
    install)
        # systemd runs the copy in our folder, so it has to be there.
        [ -f "$SCRIPT" ] || die "copy this script to $SCRIPT first"
        sanity || die "this gateway is not ready, nothing changed"
        show_current

        # All questions come first. Nothing changes until the final Y.
        section "Options"
        ask_dns
        ask

        section "Apply"
        begin "Choice saved"
        # Save the confirmed choice: "all", or the allowed networks.
        if [ "$LIMIT" = no ]; then echo all; else printf '%s\n' $NETS | sort -u; fi > "$CONF.new"
        mv "$CONF.new" "$CONF"
        chmod 755 "$SCRIPT"
        finish
        enable
        # DNS is optional, so a problem here does not fail the install.
        if [ "$dns" = yes ]; then
            save_key
            add_dns || dns=failed
        fi
        show_tasks

        section "Output"
        failed=0
        check || failed=1
        echo
        case "$dns" in
            failed) dns_by_hand "DNS was not set up. $reason"; echo ;;
            no)     info "DNS was skipped. To add it later, run: $SCRIPT dns" ;;
        esac
        [ "$failed" -eq 0 ] || die "some checks failed, see $REPO/blob/main/docs/troubleshooting.md"
        success "Done. All checks passed."
        ;;
    apply)
        # Quiet for the timer, or it would fill the log every minute.
        if [ "$AUTO" = yes ]; then run_apply; exit; fi
        section "Apply"
        load
        begin "Rules applied"
        run_apply
        finish
        show_tasks
        success "The rules are in place."
        ;;
    status)
        [ -f "$STATUS" ] || die "no status yet, run: $SCRIPT install"
        cat "$STATUS"
        # Not in the file, because the timer writes that every minute and should
        # not have to ask UniFi each time.
        look_up_dns
        echo "dns_policy=$(echo "$policy" | tr 'A-Z ' 'a-z_')"
        ;;
    check)
        # Test the rest too if this fails, but still end with an error.
        sanity || true
        section "Output"
        failed=0
        check || failed=1
        # No saved key is fine. Anything else that is not On needs a look.
        if [ "$policy" != On ]; then
            if [ -s "$KEYFILE" ]; then error "$reason"; else info "$reason"; fi
            info "To set up DNS or save a key, run: $SCRIPT dns"
        fi
        [ "$sane" -eq 0 ] || die "this gateway is not ready, see the sanity checks above"
        [ "$failed" -eq 0 ] || die "some checks failed, see $REPO/blob/main/docs/troubleshooting.md"
        success "All checks passed."
        ;;
    dns)
        section "DNS"
        { find_domain && prepare_dns; } || { dns_by_hand "$reason"; exit 1; }
        failed=0
        save_key
        add_dns || failed=1
        show_tasks
        [ "$failed" -eq 0 ] || { dns_by_hand "$reason"; exit 1; }
        success "Names like my-device.$domain are set up."
        ;;
    enable)
        section "Enable"
        enable
        show_tasks
        success "Turned on. To test it, run: $SCRIPT check"
        ;;
    disable)
        section "Disable"
        disable
        show_tasks
        success "Turned off. Your choices are kept. To turn it back on, run: $SCRIPT enable"
        ;;
    uninstall)
        # Ask first. Nothing is removed until the questions are answered.
        section "Options"
        ask_remove_dns
        [ "$dns" = yes ] || info "The DNS policy stays, if there is one."

        section "Uninstall"
        disable
        had_key=no
        [ ! -s "$KEYFILE" ] || had_key=yes
        # A problem with DNS does not stop the rest.
        problem=""
        [ "$dns" != yes ] || remove_dns || problem="$reason"
        begin "Files removed"
        debug "Removing both startup files from $UNITS, and our files from $DIR"
        rm -f "$UNITS/tailscale-unifi-access.timer" "$UNITS/tailscale-unifi-access.service"
        rm -f "$CONF" "$STATUS" "$KEYFILE" "$SCRIPT"
        # Remove our folder too, unless someone put other files in it.
        rmdir "$DIR" 2>/dev/null || true
        # Tell systemd that its two files are gone.
        systemctl daemon-reload
        finish
        show_tasks
        [ -z "$problem" ] || error "$problem The DNS policy stays."
        success "Removed. Tailscale itself is not changed."
        [ "$had_key" = no ] || info "The saved API key file is gone, but UniFi still accepts the key. Delete it there if nothing else uses it."
        if [ "$dns" = no ] || [ -n "$problem" ]; then
            info "To remove a DNS policy by hand: UniFi Network > Settings > Policy Engine > Policy Table"
        fi
        ;;
    *) die "use: install | apply | check | dns | status | disable | enable | uninstall" ;;
esac
