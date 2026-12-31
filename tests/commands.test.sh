#!/usr/bin/env bash
# The commands after the install: apply, check, status, disable and enable, the
# search for updates, and what --verbose shows.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

SCRIPT="$APP/tailscale-unifi-access.sh"
install_limited

# --- Status and check ------------------------------------------------------

test_case "the status file has the version, state, time and networks"
check "it has 4 lines with a value" test "$(grep -c = "$STATUS")" = 4
check "line: version=$VERSION" status "version=$VERSION"
check "line: state=active" status state=active
check "line: allowed_networks with Main and Office" status "allowed_networks=$MAIN $OFFICE"
check "last_run has the date of today in UTC" grep -q "^last_run=$(date -u +%Y-%m-%d)T[0-9:]*Z$" "$STATUS"

test_case "status in a pipe prints that file and the DNS policy, for other programs"
run status
sed '1d;$d' "$test_folder/out" > "$test_folder/status-lines"
check "the first line says that it could not look for a newer version" \
    test "$(head -n 1 "$test_folder/out")" = "[WARN] Could not check for a newer version."
check "then comes the status file" cmp -s "$test_folder/status-lines" "$STATUS"
check "the last line is dns_policy=not_checked" last_line_matches '^dns_policy=not_checked$'

test_case "status at a terminal shows a table"
NO_COLOR=1 terminal "$SCRIPT" status
check "row: State, active" has State active
check "row: DNS policy, Not checked" has "DNS policy" "Not checked"
check "the lines for programs are not there" not shows state=

test_case "check says that all is well"
run check
check "it works" worked
check "row: DNS policy, Not checked" has "DNS policy" "Not checked"
check "it says that no API key is saved" shows "[INFO] No API key is saved"
check "the sections are Sanity check and Output" sections "Sanity check" Output
check "it ends with: All checks passed." ends_well "All checks passed."

test_case "check finds a stopped timer"
rm "$test_folder/timer"
run check
touch "$test_folder/timer"
check "it stops" stopped
check "row: Timer is running, FAIL" has "Timer is running" FAIL
check "an error says that some checks failed" shows "[ERROR] some checks failed"
check "it does not say that checks passed" not shows "checks passed"
check "the last line has the time, the stage and exit code 1" \
    last_line_matches "\[ERROR\] Failed after '[0-9]+s', in 'Stage 2 of 2: Output', with exit code '1'\.$"

test_case "check finds missing rules"
mv "$test_folder/fw4.json" "$test_folder/keep"
run check
mv "$test_folder/keep" "$test_folder/fw4.json"
check "it stops" stopped
check "row: NAT is on, FAIL" has "NAT is on" FAIL
check "row: Block is on, FAIL" has "Block is on" FAIL
check "row: $MAIN is allowed, FAIL" has "$MAIN is allowed" FAIL

test_case "an install with a failed check ends with an error"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace systemctl '[ "$1" != is-active ] || exit 1; exec "$REAL" "$@"'
run install --yes --allow Main,Office
restore systemctl
check "it stops" stopped
check "row: Timer is running, FAIL" has "Timer is running" FAIL
check "it does not say that checks passed" not shows "checks passed"

# --- A network that is gone, or no networks at all -------------------------

test_case "check finds a saved network that is gone"
echo 192.168.99.0/24 >> "$CONF"
run apply
run check
check "it stops" stopped
check "row: 192.168.99.0/24 is allowed, PASS" has "192.168.99.0/24 is allowed" PASS
check "row: 192.168.99.0/24 is a network here, FAIL" has "192.168.99.0/24 is a network here" FAIL
check "row: $MAIN is a network here, PASS" has "$MAIN is a network here" PASS
check "it names the network that is gone" shows "not a network on this gateway now: '192.168.99.0/24'."
check "it says what to run" shows "=== Run this to choose the networks again ==="
check "the install command is on a line of its own" matches "^tailscale-unifi-access install$"

test_case "without a limit, apply fails and keeps the rules if no networks are found"
run install --yes --allow all
cp "$test_folder/fw4.json" "$test_folder/fw4.all"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '[ "$1" = link ] || exit 1; exec "$REAL" "$@"'
run apply
check "it stops" stopped
check "row: Rules applied, Failed" has "Rules applied" Failed
check "the status file says failed" status state=failed
check "the rules are the same" cmp -s "$test_folder/fw4.all" "$test_folder/fw4.json"

test_case "check shows that no networks are found, and still tests the rest"
run check
restore ip
check "it stops" stopped
check "row: Local networks found, FAIL" has "Local networks found" FAIL
check "row: NAT is on, PASS" has "NAT is on" PASS
check "row: DNS policy, Not checked" has "DNS policy" "Not checked"

# --- An IPv6 block that stays ----------------------------------------------

test_case "check finds an IPv6 block that should be gone"
echo '{"mangle": {"FORWARD": ["-o tailscale0 -j TS_LAN_GUARD"], "TS_LAN_GUARD": ["-j DROP"]}, "nat": {}}' \
    > "$test_folder/fw6.json"
run check
check "it stops" stopped
check "row: No network is blocked, FAIL" has "No network is blocked" FAIL

test_case "a new limit gives the first setup again"
run install --yes --allow Main,Office
check "the rules and the choice are as after the first install" same

# --- The help, and wrong commands ------------------------------------------

# shellcheck disable=SC2016
replace curl 'touch "$FAKE/used"'
for options in --help -h "check --help" "install --yes -h"; do
    test_case "'$options' shows only the help, without asking GitHub"
    # shellcheck disable=SC2086  # a command and its options
    run $options
    check "it works" worked
    check "line 7 is the usage" \
        test "$(sed -n 7p "$test_folder/out")" = "Usage: tailscale-unifi-access <command>"
    check "it has the option --allow" shows "  --allow Main,Office "
    check "it asks GitHub nothing" no_file "$test_folder/used"
done

test_case "the first lines say what the script is, also for the help"
check "script, title, description, version and repo" test "$(head -n 6 "$test_folder/out")" = \
"Script     : tailscale-unifi-access.sh
Title      : Tailscale access for UniFi networks
Desc       : Lets local networks use Tailscale on a UniFi gateway
Version    : $VERSION
Repo       : https://github.com/febkosq8/tailscale-unifi-access"

test_case "an unknown command is refused, without asking GitHub"
run nope
check "it stops" stopped
check "an error names the command" shows "[ERROR] unknown command 'nope', use: install"
check "it asks GitHub nothing" no_file "$test_folder/used"

test_case "no command is refused, without asking GitHub"
run
check "it stops" stopped
check "an error says that there is no command" shows "[ERROR] no command given, use: install"
check "it asks GitHub nothing" no_file "$test_folder/used"
restore curl

# --- The DNS policy, with a saved key --------------------------------------

# Put these policies in UniFi, and look at what status and check say about them:
#   look_at_policies "row" "status line" 'policies in UniFi'
look_at_policies() {
    echo "$3" > "$test_folder/dns.json"
    run status
    check "status says dns_policy=$2" shows "dns_policy=$2"
    run check
    check "check has the row: DNS policy, $1" has "DNS policy" "$1"
    check "the key is not shown" not shows $KEY
}
forward() {
    echo "[{\"type\":\"FORWARD_DOMAIN\",\"enabled\":$2,\"domain\":\"example-name.ts.net\",\"ipAddress\":\"$1\"}]"
}
echo $KEY > "$KEYFILE"

test_case "DNS: a good policy passes"
look_at_policies PASS on "$(forward 100.100.100.100 true)"
check "check works" worked

test_case "DNS: a missing policy fails"
look_at_policies FAIL missing '[]'
check "check stops" stopped
check "it says that the policy is missing" shows "is not right: Missing"

test_case "DNS: a policy that is turned off fails"
look_at_policies FAIL turned_off "$(forward 100.100.100.100 false)"
check "check stops" stopped

test_case "DNS: a policy for another server fails"
look_at_policies FAIL other_server "$(forward 9.9.9.9 true)"
check "check stops" stopped

test_case "DNS: a saved key that stopped working is a warning, not a failure"
echo oldkey-9876 > "$KEYFILE"
look_at_policies "Not checked" not_checked '[]'
check "check works" worked
check "a warning says which key did not work" shows "[WARN] The API key 'olxxxxxxxx76' did not work"
check "the old key is not shown" not shows oldkey

test_case "DNS: the timer never uses the key"
rm "$test_folder/argv"
systemctl restart tailscale-unifi-access.service
check "UniFi is not called" no_file "$test_folder/argv"
rm "$KEYFILE" "$test_folder/dns.json"

# --- Apply -----------------------------------------------------------------

test_case "apply updates the time and changes no rules"
sed -i.bak 's/^last_run=.*/last_run=old/' "$STATUS"
rm "$STATUS.bak"
run apply
check "it works" worked
check "the only section is Apply" sections Apply
check "row: Rules applied, Done" has "Rules applied" Done
check "last_run is new" not status last_run=old
check "the rules and the choice are the same" same

test_case "the timer puts missing rules back"
rm "$test_folder/fw4.json" "$test_folder/fw6.json"
systemctl restart tailscale-unifi-access.service
check "the rules and the choice are the same" same
run check
check "the check command passes" worked

test_case "apply is silent for the timer"
run apply auto
check "it works" worked
check "it prints nothing" test ! -s "$test_folder/out"

test_case "for the timer, an error is one line without a time"
mv "$CONF" "$test_folder/keep"
run apply auto
mv "$test_folder/keep" "$CONF"
check "it stops" stopped
check "the only line says that no networks are saved" \
    test "$(cat "$test_folder/out")" = "[ERROR] no networks saved, run: tailscale-unifi-access install"
run apply

test_case "a failed apply is shown and recorded"
replace iptables-restore 'exit 1'
run apply
check "it stops" stopped
check "row: Rules applied, Failed" has "Rules applied" Failed
check "the status file says failed" status state=failed

test_case "a failed enable shows where it stopped"
run enable
restore iptables-restore
check "it stops" stopped
check "row: Startup files written, Done" has "Startup files written" Done
check "row: Rules applied, Failed" has "Rules applied" Failed
check "it does not start the timer" not shows "Timer started"

test_case "the next good apply recovers"
run apply
check "it works" worked
check "the status file says active" status state=active
run check
check "the check command passes" worked

# Only looking for a rule fails, as if another program holds the firewall for long.
test_case "a busy firewall gives no double rules"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -C "*) exit 4 ;; esac; exec "$REAL" "$@"'
run apply
restore iptables
check "it stops" stopped
check "it says that it could not read the rules" shows "could not read the rules with 'iptables'"
check "row: Rules applied, Failed" has "Rules applied" Failed
check "the rules and the choice are the same" same
run apply

# --- Stopped from outside --------------------------------------------------

# The fake stops the script while the rules are put in place.
test_case "a TERM signal shows where it stopped"
# shellcheck disable=SC2016
replace systemctl 'case "$*" in restart*service) kill -TERM $PPID ;; esac; exec "$REAL" "$@"'
run enable
restore systemctl
check "exit code 143" test "$code" = 143
check "row: Startup files written, Done" has "Startup files written" Done
check "row: Rules applied, Stopped" has "Rules applied" Stopped
stopped_line="\[WARN\] A TERM signal stopped this after '[0-9]+s', in 'Enable'\."
stopped_line="$stopped_line What is Done in the table stays\. Run it again for the rest\.$"
check "a warning has the signal, the time and the stage" matches "$stopped_line"
check "it does not start the timer" not shows "Timer started"

test_case "a closed terminal is recorded too"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -X "*) kill -HUP $PPID ;; esac; exec "$REAL" "$@"'
run disable
restore iptables
check "exit code 129" test "$code" = 129
check "row: Timer stopped, Done" has "Timer stopped" Done
check "row: Access and block removed, Stopped" has "Access and block removed" Stopped
check "the status file says failed" status state=failed

test_case "running it again repairs it"
run enable
check "the rules and the choice are the same" same

# Only the status file has a date with a T in it, so stop the script there.
test_case "disable that is stopped while it writes the status is recorded as failed"
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$*" in *%%dT*) kill -TERM $PPID ;; esac\nexec /bin/date "$@"\n' > "$test_folder/bin/date"
chmod +x "$test_folder/bin/date"
run disable
rm "$test_folder/bin/date"
check "exit code 143" test "$code" = 143
check "row: Access and block removed, Stopped" has "Access and block removed" Stopped
check "the rules are gone" no_rules
check "the status file says failed" status state=failed
run enable

# --- From a limit to all, while the old block stays ------------------------

test_case "from a limit to all, a block that stays is a failure, and the new access rules stay"
echo all > "$CONF"
# shellcheck disable=SC2016
replace iptables 'case " $* " in *" -D "* | *" -F "* | *" -X "*) exit 1 ;; esac; exec "$REAL" "$@"'
run apply
restore iptables
check "it stops" stopped
check "row: Rules applied, Failed" has "Rules applied" Failed
check "it says that the old block is still there" shows "the old block is still there, or could not be checked"
check "there is no success line" not shows "[SUCCESS]"
check "the status file says failed" status state=failed
check "192.168.30.0/24 has its access rule" grep -q "192.168.30.0/24 -j MASQUERADE" "$test_folder/fw4.json"

test_case "the next timer run removes that block"
systemctl restart tailscale-unifi-access.service
check "the status file says active" status state=active
check "the block is gone, for IPv4 and IPv6" \
    not grep -q TS_LAN_GUARD "$test_folder/fw4.json" "$test_folder/fw6.json"
cp "$test_folder/conf.before" "$CONF"
run apply

# --- Disable and enable ----------------------------------------------------

test_case "disable removes the rules, and keeps the choice"
run disable
check "it works" worked
check "the only section is Disable" sections Disable
check "the table has the heads Task and Status" has Task Status
check "it warns that the block goes too" shows "[WARN] The block goes too"
check "row: Timer stopped, Done" has "Timer stopped" Done
check "row: Access and block removed, Done" has "Access and block removed" Done
check "the rules are gone" no_rules
check "the timer is stopped" no_file "$test_folder/timer"
check "the status file says disabled" status state=disabled
check "the status file still has Main and Office" status "allowed_networks=$MAIN $OFFICE"

test_case "enable puts everything back"
run enable
check "it works" worked
check "the only section is Enable" sections Enable
check "row: Startup files written, Done" has "Startup files written" Done
check "row: Rules applied, Done" has "Rules applied" Done
check "row: Timer started, Done" has "Timer started" Done
check "the rules and the choice are the same" same

for command in iptables ip6tables; do
    test_case "rules that $command cannot remove are not called removed"
    # shellcheck disable=SC2016
    replace $command 'case " $* " in *" -D "*) exit 1 ;; esac; exec "$REAL" "$@"'
    run disable
    restore $command
    check "it stops" stopped
    check "row: Timer stopped, Done" has "Timer stopped" Done
    check "row: Access and block removed, Failed" has "Access and block removed" Failed
    check "it says that they are still there" shows "still there"
    run enable
done

test_case "rules that cannot be read are not called removed"
replace iptables 'exit 4'
run disable
restore iptables
check "it stops" stopped
check "row: Access and block removed, Failed" has "Access and block removed" Failed
check "it says that they could not be checked" shows "or could not be checked"

test_case "a timer that stays is not called stopped"
touch "$test_folder/timer"
# shellcheck disable=SC2016
replace systemctl '[ "$1" != disable ] || exit 1; exec "$REAL" "$@"'
run disable
restore systemctl
check "it stops" stopped
check "row: Timer stopped, Failed" has "Timer stopped" Failed
check "it does not go on with the rules" not shows "Access and block"
run enable

# --- The short command -----------------------------------------------------

LINK="$test_folder/links/tailscale-unifi-access"
is_our_link() { [ "$(readlink "$LINK")" = "$SCRIPT" ]; }

test_case "the install made the short command, and it works with the same files"
check "it is a link to the script" is_our_link
"$LINK" check > "$test_folder/out" 2>&1
code=$?
check "the check command works through it" worked

test_case "the timer puts a missing short command back, and stays quiet"
rm "$LINK"
run apply auto
check "it works" worked
check "it prints nothing" test ! -s "$test_folder/out"
check "the link is there again" is_our_link

test_case "the short command stays after disable"
run disable
check "the link is there" is_our_link
check "it says how to turn it back on" shows "run: tailscale-unifi-access enable"

test_case "a file of someone else is never replaced, and does not stop anything"
rm "$LINK"
echo "echo mine" > "$LINK"
chmod +x "$LINK"
run install --yes --allow Main,Office
check "the install works" worked
check "it says so once" test "$(grep -c "is not ours\. Use '$SCRIPT' instead" "$test_folder/out")" = 1
check "a hint has the full path" shows "run: $SCRIPT dns"
run apply auto
check "the timer works, and prints nothing" test "$code$(cat "$test_folder/out")" = 0
check "the file is the same" test "$(cat "$LINK")" = "echo mine"

test_case "without the folder, or with that command elsewhere, there is no link"
mv "$LINK" "$test_folder/bin/"
run enable
check "enable works" worked
check "it names the other command" shows "another command with that name: '$test_folder/bin/tailscale-unifi-access'"
check "there is no link" no_file "$LINK"
rm "$test_folder/bin/tailscale-unifi-access"
rmdir "$test_folder/links"
run enable
check "enable works without the folder" worked
check "the folder is not made" no_file "$test_folder/links"
mkdir "$test_folder/links"
run enable
check "the link is there again" is_our_link

# --- Looking for a newer version -------------------------------------------

RELEASES=https://github.com/febkosq8/tailscale-unifi-access/releases
# The first line with a tag has this text.
first_line_has() {
    grep -m 1 -E '\[(INFO|WARN|ERROR|RUN)\]' "$test_folder/out" | grep -qF -- "$1"
}
# update "what" "address of the latest release" "text in the first line"
update() {
    test_case "update: $1"
    echo "$2" > "$test_folder/latest"
    run check
    rm "$test_folder/latest"
    check "it works" worked
    check "the first line says: $3" first_line_has "$3"
}
# A version with a bigger middle number, such as 0.14.0 for 0.4.0.
IFS=. read -r major minor _ <<< "$VERSION"
newer="$major.$((minor + 10)).0"

update "the same version" "$RELEASES/tag/v$VERSION" "Up to date: '$VERSION' is the latest"

test_case "update: up to date is only one line"
check "there is no block about an update" not shows "to update"

update "a newer release" "$RELEASES/tag/v$newer" "Update available: '$newer', and this is '$VERSION'."

test_case "update: the end of the run has the command for it"
check "a block says what to run, with the new version" \
    shows "=== Run this on the gateway to update to version '$newer' ==="
check "the command is on a line of its own" \
    matches "^curl -fsSL $RELEASES/latest/download/install.sh \| sh -s -- --yes$"
check "there are never two empty lines in a row" one_gap

update "an older release" "$RELEASES/tag/v0.0.1" "Up to date: '$VERSION' is newer"
update "no release yet" "$RELEASES" "Could not check"
update "an odd answer" "$RELEASES/tag/v1;id" "Could not check"

test_case "update: no internet does not fail the check"
run check
check "it works" worked
check "the first line warns that it could not check" first_line_has "[WARN] Could not check"

test_case "update: every command looks first"
echo "$RELEASES/tag/v$newer" > "$test_folder/latest"
for command in install apply check dns status disable enable; do
    run $command
    check "$command: the first line has the new version" first_line_has "[INFO] Update available: '$newer'"
done
rm "$test_folder/latest"

test_case "update: the timer never looks"
# shellcheck disable=SC2016
replace curl 'touch "$FAKE/used"'
systemctl restart tailscale-unifi-access.service
restore curl
check "it asks GitHub nothing" no_file "$test_folder/used"

# --- Changes and colors ----------------------------------------------------

test_case "apply shows the rules before it loads them"
run apply
check "it works" worked
check "it shows the command that loads them" shows "[RUN] iptables-restore -w 5 --noflush, with these rules:"
check "it shows the rule that blocks" shows "        -A TS_LAN_GUARD -j DROP"
check "it shows the NAT rule of Office" shows "        -A TS_LAN_NAT -s $OFFICE -j MASQUERADE"

test_case "enable shows each change"
run enable
check "it works" worked
check "it shows the timer file that it writes" \
    shows "[RUN] Writing the file '$test_folder/units/tailscale-unifi-access.timer'."
check "it shows the restart of the service" shows "[RUN] systemctl restart tailscale-unifi-access.service"

ESC="$(printf '\033')"
# In which columns PASS and FAIL start, without the colors.
result_columns() {
    sed "s/$ESC\[[0-9]*m//g" "$test_folder/out" |
        awk '/^  .*(PASS|FAIL)$/ { print length($0) - 3 }' |
        sort -u
}
rm "$test_folder/timer"

test_case "a terminal gets colors"
terminal "$SCRIPT" check
check "FAIL is red" shows "${ESC}[31mFAIL"
check "[WARN] is yellow" shows "${ESC}[33m[WARN]${ESC}[0m"

test_case "table columns stay lined up with colors"
check "all results start in one column" test "$(result_columns | wc -l)" -eq 1

test_case "NO_COLOR=1 turns colors off"
NO_COLOR=1 terminal "$SCRIPT" check
check "row: Timer is running, FAIL" has "Timer is running" FAIL
check "there are no color codes" not shows "$ESC"

test_case "without a terminal there are no colors"
run check
check "row: Timer is running, FAIL" has "Timer is running" FAIL
check "there are no color codes" not shows "$ESC"
touch "$test_folder/timer"

# --- The bar on the last line ----------------------------------------------

BAR="${ESC}[24;1H${ESC}[1;97;44m"
SCROLL_CODE="$ESC\[[0-9;]*r"
# The last code for the scrolling part of the window makes it the whole window.
bar_gone() {
    [ "$(grep -oE "$SCROLL_CODE" "$test_folder/out" | tail -n 1)" = "${ESC}[r" ]
}
# What comes after the first code that makes the whole window scroll has a bar.
bar_after_the_work() { sed "1,/$ESC\[r/d" "$test_folder/out" | grep -qF "$BAR"; }

test_case "the bar shows the stage and the time while a command works"
WINDOW=24x80 terminal "$SCRIPT" enable
check "the bar on line 24 has the stage and its time" shows "$BAR Enable (0s) | Total"
check "only lines 1 to 23 scroll" shows "${ESC}[1;23r"

test_case "after the work the bar is gone, and the whole window scrolls"
check "the whole window scrolls at the end" bar_gone
check "the bar is not drawn again" not bar_after_the_work

test_case "after Ctrl-C the bar is gone too"
WINDOW=24x80 terminal "$SCRIPT" uninstall -- "UniFi API key?" "n\n" "from this gateway?" "hidden:\x03"
check "the bar was there, with the first stage" shows "$BAR Stage 1 of 2: Options"
check "the whole window scrolls at the end" bar_gone
check "it says that nothing was changed" unchanged "You stopped this with Ctrl-C"

test_case "without colors there is no bar"
WINDOW=24x80 NO_COLOR=1 terminal "$SCRIPT" enable
check "there are no codes at all" not shows "$ESC"

test_case "in a very low window there is no bar"
WINDOW=9x80 terminal "$SCRIPT" enable
check "no part of the window is set to scroll" not matches "$SCROLL_CODE"

test_case "a command that only looks has no bar"
WINDOW=24x80 terminal "$SCRIPT" check
check "no part of the window is set to scroll" not matches "$SCROLL_CODE"

test_case "in a pipe there is no bar"
run enable
check "the rules and the choice are the same" same
check "there are no codes at all" not shows "$ESC"

# --- Verbose ---------------------------------------------------------------

test_case "no debug lines without --verbose"
run check
check "there is no [DEBUG]" not shows "[DEBUG]"

test_case "--verbose shows the download, networks, API calls and tests"
installer --verbose --yes --allow Main,Office --api-key $KEY
check "it works" worked
check "the rules and the choice are the same" same
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "it shows the download" shows "[DEBUG] Downloading"
check "it shows the networks" shows "limit=yes, networks: $MAIN $OFFICE"
check "it shows the API call that adds the policy" shows "UniFi API: POST"
check "it shows the test of the NAT rule" matches "DEBUG.*NAT is on: iptables .* -> PASS"

test_case "--verbose never shows the API key"
check "the key is not in that output" not shows $KEY

test_case "-v shows the firewall rules that are there afterwards"
run enable -v
check "it works" worked
check "the rules and the choice are the same" same
check "it shows the rule that blocks" matches "DEBUG.*-A TS_LAN_GUARD -j DROP"
check "it shows the NAT rule of Office" matches "DEBUG.*-A TS_LAN_NAT -s $OFFICE -j MASQUERADE"

test_case "--verbose works with every command"
for command in check status dns disable enable; do
    run $command --verbose
    check "$command: a debug line has the version and the command" \
        shows "[DEBUG] Version '$VERSION', command: $command"
done
check "the rules and the choice are the same" same
