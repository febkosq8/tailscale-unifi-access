#!/usr/bin/env bash
# The commands after the install: apply, check, status, disable and enable, the
# search for updates, and what --verbose shows.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"
install_limited

# --- Status and check ------------------------------------------------------

[ "$(grep -c = "$STATUS")" = 4 ] && status "version=$VERSION" && status state=active && status "allowed_networks=$MAIN $OFFICE" &&
    grep -q "^last_run=$(date -u +%Y-%m-%d)T[0-9:]*Z$" "$STATUS"
ok "the status file has the version, state, time and networks"
run status
sed '1d;$d' "$T/out" | cmp -s - "$STATUS" && [ "$(tail -n 1 "$T/out")" = dns_policy=not_checked ] &&
    [ "$(head -n 1 "$T/out")" = "[WARN] Could not check for a newer version." ]
ok "status in a pipe prints that file and the DNS policy, for other programs"
terminal() { python3 "$ROOT/tests/terminal.py" "$APP/tailscale-unifi-access.sh" "$@" > "$T/out" 2>&1; }
NO_COLOR=1 terminal status
has State active && has "DNS policy" "Not checked" && ! shows state=
ok "status at a terminal shows a table"
run check
worked && has "DNS policy" "Not checked" && shows "[INFO] No API key is saved" && sections "Sanity check" Output && ends_well "All checks passed."
ok "check says that all is well"
rm "$T/timer"
run check
touch "$T/timer"
stopped && has "Timer is running" FAIL && shows "[ERROR] some checks failed" && ! shows "checks passed" &&
    tail -n 1 "$T/out" | grep -qE "\[ERROR\] Failed after '[0-9]+s', in 'Stage 2 of 2: Output', with exit code '1'\.$"
ok "check finds a stopped timer"
mv "$T/fw4.json" "$T/keep"
run check
mv "$T/keep" "$T/fw4.json"
stopped && has "NAT is on" FAIL && has "Block is on" FAIL && has "$MAIN is allowed" FAIL
ok "check finds missing rules"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace systemctl '[ "$1" != is-active ] || exit 1; exec "$REAL" "$@"'
run install --yes --allow Main,Office
restore systemctl
stopped && has "Timer is running" FAIL && ! shows "checks passed"
ok "an install with a failed check ends with an error"

# --- A network that is gone, or no networks at all -------------------------

echo 192.168.99.0/24 >> "$CONF"
run apply
run check
stopped &&
    has "192.168.99.0/24 is allowed" PASS &&
    has "192.168.99.0/24 is a network here" FAIL &&
    has "$MAIN is a network here" PASS &&
    shows "not a network on this gateway now: '192.168.99.0/24'." &&
    shows "=== Run this to choose the networks again ===" &&
    matches "^$APP/tailscale-unifi-access.sh install$"
ok "check finds a saved network that is gone"

run install --yes --allow all
cp "$T/fw4.json" "$T/fw4.all"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '[ "$1" = link ] || exit 1; exec "$REAL" "$@"'
run apply
stopped &&
    has "Rules applied" Failed &&
    status state=failed &&
    cmp -s "$T/fw4.all" "$T/fw4.json"
ok "without a limit, apply fails and keeps the rules if no networks are found"
run check
restore ip
stopped &&
    has "Local networks found" FAIL &&
    has "NAT is on" PASS &&
    has "DNS policy" "Not checked"
ok "check shows that no networks are found, and still tests the rest"

# --- An IPv6 block that stays ----------------------------------------------

echo '{"mangle": {"FORWARD": ["-o tailscale0 -j TS_LAN_GUARD"], "TS_LAN_GUARD": ["-j DROP"]}, "nat": {}}' > "$T/fw6.json"
run check
stopped && has "No network is blocked" FAIL
ok "check finds an IPv6 block that should be gone"
run install --yes --allow Main,Office
same
ok "a new limit gives the first setup again"

# --- The help, and wrong commands ------------------------------------------

# shellcheck disable=SC2016
replace curl 'touch "$FAKE/used"'
for try in --help -h "check --help" "install --yes -h"; do
    # shellcheck disable=SC2086  # a command and its options
    run $try
    worked &&
        [ "$(sed -n 7p "$T/out")" = "Usage: tailscale-unifi-access.sh <command>" ] &&
        shows "  --allow Main,Office " &&
        [ ! -e "$T/used" ]
    ok "'$try' shows only the help, without asking GitHub"
done
[ "$(head -n 6 "$T/out")" = "Script     : tailscale-unifi-access.sh
Title      : Tailscale access for UniFi networks
Desc       : Lets local networks use Tailscale on a UniFi gateway
Version    : $VERSION
Repo       : https://github.com/febkosq8/tailscale-unifi-access" ]
ok "the first lines say what the script is, also for the help"
run nope
stopped && shows "[ERROR] unknown command 'nope', use: install" && [ ! -e "$T/used" ]
ok "an unknown command is refused, without asking GitHub"
run
stopped && shows "[ERROR] no command given, use: install" && [ ! -e "$T/used" ]
ok "no command is refused, without asking GitHub"
restore curl

# --- The DNS policy, with a saved key --------------------------------------

echo $KEY > "$KEYFILE"
# policy "row" "status line" 'policies in UniFi': what check and status must say.
policy() {
    echo "$3" > "$T/dns.json"
    run status
    shows "dns_policy=$2" || return 1
    run check
    has "DNS policy" "$1" && ! shows $KEY
}
forward() { echo "[{\"type\":\"FORWARD_DOMAIN\",\"enabled\":$2,\"domain\":\"example-name.ts.net\",\"ipAddress\":\"$1\"}]"; }
policy PASS on "$(forward 100.100.100.100 true)" && worked
ok "DNS: a good policy passes"
policy FAIL missing '[]' && stopped && shows "is not right: Missing"
ok "DNS: a missing policy fails"
policy FAIL turned_off "$(forward 100.100.100.100 false)" && stopped
ok "DNS: a policy that is turned off fails"
policy FAIL other_server "$(forward 9.9.9.9 true)" && stopped
ok "DNS: a policy for another server fails"
echo oldkey-9876 > "$KEYFILE"
policy "Not checked" not_checked '[]' && worked && shows "[WARN] The API key 'olxxxxxxxx76' did not work" && ! shows oldkey
ok "DNS: a saved key that stopped working is a warning, not a failure"
rm "$T/argv"
systemctl restart tailscale-unifi-access.service
[ ! -e "$T/argv" ]
ok "DNS: the timer never uses the key"
rm "$KEYFILE" "$T/dns.json"

# --- Apply -----------------------------------------------------------------

sed -i.bak 's/^last_run=.*/last_run=old/' "$STATUS"
rm "$STATUS.bak"
run apply
worked && sections Apply && has "Rules applied" Done && ! status last_run=old && same
ok "apply updates the time and changes no rules"
rm "$T/fw4.json" "$T/fw6.json"
systemctl restart tailscale-unifi-access.service
same && run check && worked
ok "the timer puts missing rules back"
run apply auto
worked && [ ! -s "$T/out" ]
ok "apply is silent for the timer"
mv "$CONF" "$T/keep"
run apply auto
mv "$T/keep" "$CONF"
stopped && [ "$(cat "$T/out")" = "[ERROR] no networks saved, run: $APP/tailscale-unifi-access.sh install" ]
ok "for the timer, an error is one line without a time"
run apply

replace iptables-restore 'exit 1'
run apply
stopped && has "Rules applied" Failed && status state=failed
ok "a failed apply is shown and recorded"
run enable
stopped && has "Startup files written" Done && has "Rules applied" Failed && ! shows "Timer started"
ok "a failed enable shows where it stopped"
restore iptables-restore
run apply
worked && status state=active && run check && worked
ok "the next good apply recovers"

# Only looking for a rule fails, as if another program holds the firewall for long.
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -C "*) exit 4 ;; esac; exec "$REAL" "$@"'
run apply
restore iptables
stopped &&
    shows "could not read the rules with 'iptables'" &&
    has "Rules applied" Failed &&
    same
ok "a busy firewall gives no double rules"
run apply

# --- Stopped from outside --------------------------------------------------

# The fake stops the script while the rules are put in place.
# shellcheck disable=SC2016
replace systemctl 'case "$*" in restart*service) kill -TERM $PPID ;; esac; exec "$REAL" "$@"'
run enable
restore systemctl
[ "$code" = 143 ] &&
    has "Startup files written" Done &&
    has "Rules applied" Stopped &&
    matches "\[WARN\] A TERM signal stopped this after '[0-9]+s', in 'Enable'\. What is Done in the table stays\. Run it again for the rest\.$" &&
    ! shows "Timer started"
ok "a TERM signal shows where it stopped"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -X "*) kill -HUP $PPID ;; esac; exec "$REAL" "$@"'
run disable
restore iptables
[ "$code" = 129 ] &&
    has "Timer stopped" Done &&
    has "Access and block removed" Stopped &&
    status state=failed
ok "a closed terminal is recorded too"
run enable
same
ok "running it again repairs it"
# Only the status file has a date with a T in it, so stop the script there.
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$*" in *%%dT*) kill -TERM $PPID ;; esac\nexec /bin/date "$@"\n' > "$T/bin/date"
chmod +x "$T/bin/date"
run disable
rm "$T/bin/date"
[ "$code" = 143 ] &&
    has "Access and block removed" Stopped &&
    no_rules &&
    status state=failed
ok "disable that is stopped while it writes the status is recorded as failed"
run enable

# --- From a limit to all, while the old block stays ------------------------

echo all > "$CONF"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -D "* | *" -F "* | *" -X "*) exit 1 ;; esac; exec "$REAL" "$@"'
run apply
restore iptables
stopped &&
    has "Rules applied" Failed &&
    shows "the old block is still there, or could not be checked" &&
    ! shows "[SUCCESS]" &&
    status state=failed &&
    grep -q "192.168.30.0/24 -j MASQUERADE" "$T/fw4.json"
ok "from a limit to all, a block that stays is a failure, and the new access rules stay"
systemctl restart tailscale-unifi-access.service
status state=active && ! grep -q TS_LAN_GUARD "$T/fw4.json" "$T/fw6.json"
ok "the next timer run removes that block"
cp "$T/conf.before" "$CONF"
run apply

# --- Disable and enable ----------------------------------------------------

run disable
worked && sections Disable && has Task Status && shows "[WARN] The block goes too" && has "Timer stopped" Done && has "Access and block removed" Done &&
    no_rules && [ ! -e "$T/timer" ] && status state=disabled && status "allowed_networks=$MAIN $OFFICE"
ok "disable removes the rules, and keeps the choice"
run enable
worked && sections Enable && has "Startup files written" Done && has "Rules applied" Done && has "Timer started" Done && same
ok "enable puts everything back"
for command in iptables ip6tables; do
    # shellcheck disable=SC2016
    replace $command 'case " $* " in *" -D "*) exit 1 ;; esac; exec "$REAL" "$@"'
    run disable
    restore $command
    stopped &&
        has "Timer stopped" Done &&
        has "Access and block removed" Failed &&
        shows "still there"
    ok "rules that $command cannot remove are not called removed"
    run enable
done
replace iptables 'exit 4'
run disable
restore iptables
stopped &&
    has "Access and block removed" Failed &&
    shows "or could not be checked"
ok "rules that cannot be read are not called removed"
touch "$T/timer"
# shellcheck disable=SC2016
replace systemctl '[ "$1" != disable ] || exit 1; exec "$REAL" "$@"'
run disable
restore systemctl
stopped && has "Timer stopped" Failed && ! shows "Access and block"
ok "a timer that stays is not called stopped"
run enable

# --- Looking for a newer version -------------------------------------------

RELEASES=https://github.com/febkosq8/tailscale-unifi-access/releases
update() {
    echo "$2" > "$T/latest"
    run check
    rm "$T/latest"
    worked && first_line | grep -qF "$3"
    ok "update: $1"
}
# The first line with a tag.
first_line() { grep -m 1 -E '\[(INFO|WARN|ERROR|RUN)\]' "$T/out"; }
# A version with a bigger middle number, such as 0.14.0 for 0.4.0.
IFS=. read -r major minor _ <<< "$VERSION"
newer="$major.$((minor + 10)).0"
update "the same version" "$RELEASES/tag/v$VERSION" "Up to date: '$VERSION' is the latest"
! shows "to update"
ok "update: up to date is only one line"
update "a newer release" "$RELEASES/tag/v$newer" "Update available: '$newer', and this is '$VERSION'."
shows "=== Run this on the gateway to update to version '$newer' ===" &&
    matches "^curl -fsSL $RELEASES/latest/download/install.sh \| sh -s -- --yes$" && one_gap
ok "update: the end of the run has the command for it"
update "an older release" "$RELEASES/tag/v0.0.1" "Up to date: '$VERSION' is newer"
update "no release yet" "$RELEASES" "Could not check"
update "an odd answer" "$RELEASES/tag/v1;id" "Could not check"
run check
worked && first_line | grep -qF "[WARN] Could not check"
ok "update: no internet does not fail the check"

echo "$RELEASES/tag/v$newer" > "$T/latest"
missing=""
for command in install apply check dns status disable enable; do
    run $command
    first_line | grep -qF "[INFO] Update available: '$newer'" || missing="$missing $command"
done
rm "$T/latest"
[ -z "$missing" ]
ok "update: every command looks first$missing"
# shellcheck disable=SC2016
replace curl 'touch "$FAKE/used"'
systemctl restart tailscale-unifi-access.service
restore curl
[ ! -e "$T/used" ]
ok "update: the timer never looks"

# --- Changes and colors ----------------------------------------------------

run apply
worked &&
    shows "[RUN] iptables-restore -w 5 --noflush, with these rules:" &&
    shows "        -A TS_LAN_GUARD -j DROP" &&
    shows "        -A TS_LAN_NAT -s $OFFICE -j MASQUERADE"
ok "apply shows the rules before it loads them"
run enable
worked &&
    shows "[RUN] Writing the file '$T/units/tailscale-unifi-access.timer'." &&
    shows "[RUN] systemctl restart tailscale-unifi-access.service"
ok "enable shows each change"

ESC="$(printf '\033')"
rm "$T/timer"
terminal check
shows "${ESC}[31mFAIL" && shows "${ESC}[33m[WARN]${ESC}[0m"
ok "a terminal gets colors"
[ "$(sed "s/$ESC\[[0-9]*m//g" "$T/out" | awk '/^  .*(PASS|FAIL)$/ { print index($0, substr($0, length($0) - 3)) }' | sort -u | wc -l)" -eq 1 ]
ok "table columns stay lined up with colors"
NO_COLOR=1 terminal check
has "Timer is running" FAIL && ! shows "$ESC"
ok "NO_COLOR=1 turns colors off"
run check
has "Timer is running" FAIL && ! shows "$ESC"
ok "without a terminal there are no colors"
touch "$T/timer"

# --- The bar on the last line ----------------------------------------------

BAR="${ESC}[24;1H${ESC}[1;97;44m"
# The last code for the scrolling part of the window makes it the whole window.
bar_gone() { [ "$(grep -oE "$ESC\[[0-9;]*r" "$T/out" | tail -n 1)" = "${ESC}[r" ]; }

WINDOW=24x80 terminal enable
shows "$BAR Enable (0s) | Total" && shows "${ESC}[1;23r"
ok "the bar shows the stage and the time while a command works"
bar_gone && ! sed "1,/$ESC\[r/d" "$T/out" | grep -qF "$BAR"
ok "after the work the bar is gone, and the whole window scrolls"
WINDOW=24x80 terminal uninstall -- "UniFi API key?" "n\n" "from this gateway?" "\x03"
shows "$BAR Stage 1 of 2: Options" && bar_gone && unchanged "You stopped this with Ctrl-C"
ok "after Ctrl-C the bar is gone too"
WINDOW=24x80 NO_COLOR=1 terminal enable
! shows "$ESC"
ok "without colors there is no bar"
WINDOW=9x80 terminal enable
! matches "$ESC\[[0-9;]*r"
ok "in a very low window there is no bar"
WINDOW=24x80 terminal check
! matches "$ESC\[[0-9;]*r"
ok "a command that only looks has no bar"
run enable
same && ! shows "$ESC"
ok "in a pipe there is no bar"

# --- Verbose ---------------------------------------------------------------

run check
! shows "[DEBUG]"
ok "no debug lines without --verbose"
installer --verbose --yes --allow Main,Office --api-key $KEY
worked && same && has "$DNS_TASK" Added && shows "[DEBUG] Downloading" && shows "limit=yes, networks: $MAIN $OFFICE" &&
    shows "UniFi API: POST" && matches "DEBUG.*NAT is on: iptables .* -> PASS"
ok "--verbose shows the download, networks, API calls and tests"
! shows $KEY
ok "--verbose never shows the API key"
run enable -v
worked && same && matches "DEBUG.*-A TS_LAN_GUARD -j DROP" && matches "DEBUG.*-A TS_LAN_NAT -s $OFFICE -j MASQUERADE"
ok "-v shows the firewall rules that are there afterwards"
missing=""
for command in check status dns disable enable; do
    run $command --verbose
    shows "[DEBUG] Version '$VERSION', command: $command" || missing="$missing $command"
done
[ -z "$missing" ] && same
ok "--verbose works with every command$missing"
