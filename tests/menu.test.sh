#!/usr/bin/env bash
# The menu, and the page to review the choice before an install.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

SCRIPT="$APP/tailscale-unifi-access.sh"
KEYS="[Q] Quit"
BACK="go back to the menu:"
LEFT='\x1b[D'
RIGHT='\x1b[C'
DOWN='\x1b[B'

# Open the menu in a pretend terminal, and type: menu "text" "answer" ...
menu() { WINDOW=24x80 NO_COLOR=1 terminal "$SCRIPT" -- "$@"; }

# --- Before anything is installed ------------------------------------------

test_case "before the first install, the menu has only Set up and Quit"
mkdir -p "$APP"
cp "$ROOT/tailscale-unifi-access.sh" "$SCRIPT"
menu "$KEYS" "hidden:q"
check "Q leaves the menu, and the terminal is as it was" worked
check "row: State, Not set up yet" has State "Not set up yet"
check "1 is Set up" shows "> 1  Set up"
check "2 is Quit" shows "2  Quit"
check "there is no Uninstall" not shows Uninstall

test_case "at a terminal, install.sh ends with the command that opens the menu"
WINDOW=24x80 NO_COLOR=1 terminal "$ROOT/install.sh" --yes --allow Main,Office
check "it works" worked
check "a block says what it is for" shows "=== Run this on the gateway to open the menu ==="
check "the command is on a line of its own" matches "^tailscale-unifi-access$"
cp "$test_folder/fw4.json" "$test_folder/fw4.before"
cp "$CONF" "$test_folder/conf.before"

# --- The menu --------------------------------------------------------------

test_case "a command runs from the menu, and then the menu has the new state"
menu "$KEYS" "hidden:4\n" "$BACK" "\n" "Turn on" "hidden:\n" "$BACK" "\n" "$KEYS" "hidden:q"
check "it works, and the terminal is as it was" worked
check "row: Allowed networks, Main and Office" has "Allowed networks" "'Main', 'Office'"
check "row: State, Off" has State Off
check "Turn off and Turn on both ran" matches "Turned on\. To test it"
check "the rules and the choice are the same" same

test_case "after a failed command, the menu comes back, also through the short command"
rm "$test_folder/timer"
WINDOW=24x80 NO_COLOR=1 terminal "$test_folder/links/tailscale-unifi-access" -- "$KEYS" "hidden:$DOWN\n" "$BACK" "\n" "$KEYS" "hidden:q"
touch "$test_folder/timer"
check "the menu itself ends well" worked
check "the check failed" shows "[ERROR] some checks failed"

test_case "Ctrl-C in the menu puts the terminal back"
menu "$KEYS" "hidden:\x03"
check "exit code 130, and the terminal is as it was" test "$code" = 130
check "the cursor is turned on" shows "$(printf '\033[?25h')"

test_case "in a window that is too low for the menu, a number is typed"
WINDOW=12x80 NO_COLOR=1 terminal "$SCRIPT" -- "or q to quit:" "9\n" "or q to quit:" "2\n" "$BACK" "\n" "or q to quit:" "q\n"
check "it works" worked
check "it refuses 9" shows "Type a number from 1 to 6, or q, not '9'."
check "2 is the check" shows "[SUCCESS] All checks passed."

# --- The review page -------------------------------------------------------

test_case "the review page shows the whole choice, and Cancel changes nothing"
echo $KEY > "$KEYFILE"
menu "$KEYS" "hidden:1\n" "Clear all selection" "hidden:\n" "like this?" "hidden:$RIGHT\n" "$BACK" "\n" "$KEYS" "hidden:q"
check "the menu comes back after it" worked
check "row: Allowed, Main" has Allowed Main $MAIN
check "row: Blocked, IoT" has Blocked IoT 192.168.30.0/24
check "row: DNS policy, will be added" has "DNS policy" "Will be added for 'example-name.ts.net'"
check "row: API key, saved" has "API key" "Saved on this gateway"
check "the key itself is not shown" not shows $KEY
check "it says that nothing was changed" shows "Nothing was changed."
check "there is no DNS policy" no_file "$test_folder/dns.json"
check "the rules and the choice are the same" same
rm "$KEYFILE"

# --- Update and uninstall --------------------------------------------------

test_case "Update runs the installer of the new release, and ends the menu"
echo "https://github.com/febkosq8/tailscale-unifi-access/releases/tag/v99.0.0" > "$test_folder/latest"
export ROOT
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace curl 'case "$*" in *download/install.sh) exec cat "$ROOT/install.sh" ;; esac; exec "$REAL" "$@"'
menu "$KEYS" "hidden:4\n"
restore curl
check "it works" worked
check "row: New version, 99.0.0" has "New version" 99.0.0
check "it keeps the networks" shows "Keeping the networks you chose before: 'Main', 'Office'."
check "the rules and the choice are the same" same

test_case "after a failed download of the update, the menu comes back and nothing is changed"
menu "$KEYS" "hidden:4\n" "$BACK" "\n" "$KEYS" "hidden:q"
check "the menu itself ends well" worked
check "it says so" shows "[ERROR] download failed, nothing changed"
check "the rules and the choice are the same" same

# The new version is in place, but Tailscale is not connected, so its install stops.
test_case "after an update that stops halfway, the menu of the new version comes back"
mkdir "$test_folder/release"
sed 's/^VERSION=.*/VERSION="99.0.0"/' "$ROOT/tailscale-unifi-access.sh" > "$test_folder/release/tailscale-unifi-access.sh"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace curl 'case "$*" in *download/install.sh) exec cat "$ROOT/install.sh" ;; esac; exec "$REAL" "$@"'
echo 1 > "$test_folder/ts"
TS_ACCESS_URL="file://$test_folder/release" menu "$KEYS" "hidden:4\n" "$BACK" "\n" "6  Quit" "hidden:q"
echo 0 > "$test_folder/ts"
restore curl
rm "$test_folder/latest"
cp "$ROOT/tailscale-unifi-access.sh" "$SCRIPT"
check "the menu itself ends well" worked
check "it says why the update stopped" shows "this gateway is not ready, nothing changed"
check "the header has the new version" test "$(grep -c "tailscale-unifi-access 99\.0\.0$" "$test_folder/out")" -ge 2
check "the rules and the choice are the same" same

test_case "Uninstall has Cancel as its default, and ends the menu once it is done"
menu "$KEYS" "hidden:5\n" "UniFi API key?" "n\n" "from this gateway?" "hidden:\n" "$BACK" "\n" \
    "$KEYS" "hidden:5\n" "UniFi API key?" "n\n" "from this gateway?" "hidden:$LEFT\n"
check "it works" worked
check "Enter alone changed nothing" shows "Nothing was changed."
check "our files are gone" no_files
check "our rules are gone" no_rules
