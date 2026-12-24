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
sed 1d "$T/out" | cmp -s - "$STATUS"
ok "status prints that file"
run check
worked && sections "Sanity check" Output && [ "$(tail -n 1 "$T/out")" = "[SUCCESS] All checks passed." ]
ok "check says that all is well"
rm "$T/timer"
run check
touch "$T/timer"
stopped && has "Timer is running" FAIL && shows "[ERROR] some checks failed" && ! shows "[SUCCESS]"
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
stopped && has "Timer is running" FAIL && ! shows "[SUCCESS]"
ok "an install with a failed check ends with an error"
run nope
stopped && shows "[ERROR] use: "
ok "an unknown command is an error"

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

# --- Disable and enable ----------------------------------------------------

run disable
worked && sections Disable && has Task Status && has "Timer stopped" Done && has "Access and block removed" Done &&
    no_rules && [ ! -e "$T/timer" ] && status state=disabled && status "allowed_networks=$MAIN $OFFICE"
ok "disable removes the rules, and keeps the choice"
run enable
worked && sections Enable && has "Startup files written" Done && has "Rules applied" Done && has "Timer started" Done && same
ok "enable puts everything back"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -D "*) exit 1 ;; esac; exec "$REAL" "$@"'
run disable
restore iptables
stopped && has "Timer stopped" Done && has "Access and block removed" Failed && shows "could not remove"
ok "rules that stay are not called removed"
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
    worked && head -n 1 "$T/out" | grep -qF "[INFO] $3"
    ok "update: $1"
}
# A version with a bigger middle number, such as 0.14.0 for 0.4.0.
IFS=. read -r major minor _ <<< "$VERSION"
newer="$major.$((minor + 10)).0"
update "the same version" "$RELEASES/tag/v$VERSION" "Up to date: $VERSION is the latest"
update "a newer release" "$RELEASES/tag/v$newer" "Update available: $newer (this is $VERSION)"
update "an older release" "$RELEASES/tag/v0.0.1" "Up to date: $VERSION is newer"
update "no release yet" "$RELEASES" "Could not check"
update "an odd answer" "$RELEASES/tag/v1;id" "Could not check"
run check
worked && head -n 1 "$T/out" | grep -qF "[INFO] Could not check"
ok "update: no internet does not fail the check"

echo "$RELEASES/tag/v$newer" > "$T/latest"
missing=""
for command in install apply check dns status disable enable; do
    run $command
    head -n 1 "$T/out" | grep -qF "[INFO] Update available: $newer" || missing="$missing $command"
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
run apply -v
worked && same && matches "DEBUG.*-A TS_LAN_GUARD -j DROP" && matches "DEBUG.*-A TS_LAN_NAT -s $OFFICE -j MASQUERADE"
ok "-v shows the firewall rules"
missing=""
for command in check status dns disable enable; do
    run $command --verbose
    shows "[DEBUG] Version $VERSION, command: $command" || missing="$missing $command"
done
[ -z "$missing" ] && same
ok "--verbose works with every command$missing"
