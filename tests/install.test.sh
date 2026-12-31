#!/usr/bin/env bash
# Installing by answering the questions.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

SCRIPT="$APP/tailscale-unifi-access.sh"
# Answers to the question about the networks, as numbers from the table.
BOTH='1,2\n'  # Main and Office
OFFICE_ONLY='2\n'
QUESTION="==> Networks that may use Tailscale, such as 1,3, or all"

# --- A first install -------------------------------------------------------

# Enter at the question about the networks, then the numbers, and Enter to confirm.
printf "n\n\n${BOTH}\n" > "$test_folder/answers"

test_case "a first install has no default, so Enter asks again"
installer
check "it works" worked
check "the question has no default" shows "$QUESTION: "
check "Enter gives: Type at least one number" shows "Type at least one number"
check "the last question has yes as its default" shows "==> Set it up like this? (Y/n):"
check "Enter there installs: Main and Office are saved" allowed $MAIN $OFFICE

test_case "a piped install works"
check "it works" worked
check "no check fails" not shows FAIL
check "it says that nothing is installed yet" shows "Not installed yet."
check "it ends with: Done. All checks passed." ends_well "Done. All checks passed."

test_case "the sections come in order"
check "Sanity check, Options, Apply, Output" sections "Sanity check" Options Apply Output

test_case "each part is in its own section"
check "Options has the last question" section_has Options '^==> Set it up like this'
check "Apply has: Rules applied, Done" section_has Apply 'Rules applied  *Done'
check "Apply has: Timer started, Done" section_has Apply 'Timer started  *Done'
check "Apply has: Choice saved, Done" section_has Apply 'Choice saved  *Done'
check "Output has: NAT is on, PASS" section_has Output 'NAT is on  *PASS'

test_case "each line has the full time in UTC and one tag"
TIME='\[[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9:]{8} UTC\]'
check "a line has the time, then the tag" matches "^$TIME \[INFO\] Not installed yet\.$"
check "no line starts with a tag" not matches '^\[(INFO|WARN|ERROR|SUCCESS|RUN)\]'

test_case "each section says which one of how many it is, and how long it took"
check "the title of Apply says 3 of 4, and the total time" \
    matches '^=== Stage 3 of 4: Apply ===   Total time: [0-9ms ]+$'
check "the end of Apply has its own time and the total time" \
    matches "\[SUCCESS\] Stage 3 of 4: Apply \([0-9ms ]+\) finished\. Total time: [0-9ms ]+\.$"

test_case "there are never two empty lines in a row"
check "each gap is one line" one_gap

test_case "networks are listed by name, also with a space or _"
check "row: 1, Main" has 1 Main $MAIN br0
check "row: 2, Office" has 2 Office $OFFICE br20
check "row: 4, My Lab_2" has 4 "My Lab_2" 192.168.40.0/24 br40

test_case "a network without a name gets a number, and the internet side is left out"
check "row: 6, Network #6" has 6 "Network #6" 192.168.60.0/24 br60
check "the address on the internet side is not there" not shows 203.0.113

test_case "the choice is shown for every network"
check "row: Main, Allowed" has 1 Main $MAIN Allowed
check "row: Office, Allowed" has 2 Office $OFFICE Allowed
check "row: IoT, Blocked" has 3 IoT 192.168.30.0/24 Blocked
check "4 networks are blocked" test "$(count_rows '|Blocked$')" = 4

test_case "the DNS question has the tailnet name, and n skips DNS"
check "the question has the tailnet name" shows "==> Add the UniFi DNS policy for 'example-name.ts.net'"
check "it says how to add it later" shows "To add it later"
check "there is no DNS policy" no_file "$test_folder/dns.json"

test_case "a limit says that open connections stay open"
check "a line says so" shows "[INFO] Connections that are already open stay open"

test_case "the choice is saved"
check "Main and Office are saved" allowed $MAIN $OFFICE

SERVICE="$test_folder/units/tailscale-unifi-access.service"
TIMER="$test_folder/units/tailscale-unifi-access.timer"

test_case "the startup files are real files, and link to the repo"
check "both link to the repo" test \
    "$(cat "$test_folder"/units/* | grep -cx 'Documentation=https://github.com/febkosq8/tailscale-unifi-access')" = 2
check "the service needs the folder of the script" grep -qx "RequiresMountsFor=$APP" "$SERVICE"
check "the timer runs every 60 seconds" grep -qx OnUnitActiveSec=60s "$TIMER"
check "the service is no link" test ! -L "$SERVICE"
check "the timer is no link" test ! -L "$TIMER"

test_case "the timer does not start Tailscale again after someone stopped it"
check "the service does not want another one" not grep -q '^Wants=' "$SERVICE"
check "it only waits for Tailscale" grep -qx After=tailscaled.service "$SERVICE"

test_case "the timer is at most 5 seconds late"
check "AccuracySec is 5s" grep -qx AccuracySec=5s "$TIMER"

test_case "allowed networks get through"
traffic
check "Main gets through, with NAT" packet $MAIN new=pass nat=yes reply=pass
check "Office gets through, with NAT" packet $OFFICE new=pass nat=yes reply=pass

test_case "other networks are blocked, but can still reply"
traffic
check "that is so for 4 networks" test "$(grep -c 'new=block nat=no reply=pass' "$test_folder/traffic")" = 4

test_case "IPv6 is blocked too"
check "the IPv6 rules have the block" grep -q 'TS_LAN_GUARD.*-j DROP' "$test_folder/fw6.json"

cp "$test_folder/fw4.json" "$test_folder/fw4.before"
cp "$CONF" "$test_folder/conf.before"

# --- Installing again ------------------------------------------------------

test_case "a second install with the same answers changes nothing"
installer
check "it works" worked
check "the rules and the choice are the same" same

test_case "a second install first says what is there"
check "it says that it is installed, and the version" \
    shows "Version '$VERSION' is already installed."
check "row: Version, $VERSION" has Version "$VERSION"
check "row: State, active" has State active
check "row: Allowed networks, Main and Office" has "Allowed networks" "$MAIN, $OFFICE"
check "row: Block now, on" has "Block now" on
check "the last run has a full time in UTC" \
    matches '^  Last run  +[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9:]{8} UTC$'

test_case "an old version and missing rules are shown"
sed -i.bak 's/^version=.*/version=0.0.1/' "$STATUS"
rm "$STATUS.bak"
mv "$test_folder/fw4.json" "$test_folder/keep"
echo "https://github.com/febkosq8/tailscale-unifi-access/releases/tag/v$VERSION" > "$test_folder/latest"
run install
rm "$test_folder/latest"
mv "$test_folder/keep" "$test_folder/fw4.json"
check "it says which version it installs" shows "Installing version '$VERSION', the latest release."
check "it does not say that it is up to date" not shows "Up to date"
check "it says that it updates" shows "Updating from version '0.0.1' to '$VERSION'."
check "row: Version, 0.0.1" has Version 0.0.1
check "row: Block now, off" has "Block now" off

test_case "it works when UniFi has no names at all"
mv "$test_folder/run" "$test_folder/no-run"
run install < <(printf 'n\n')
mv "$test_folder/no-run" "$test_folder/run"
check "6 networks have a number as their name" test "$(count_rows '|Network #[1-6]|')" = 6
run apply

# --- The saved choice as the default ---------------------------------------

test_case "Enter keeps the limit that is there"
run install < <(printf 'n\n\ny\n')
check "it works" worked
check "it says what Enter keeps" shows "Allowed now: 'Main', 'Office'. Press Enter to keep that."
check "the default is 1,2" shows "$QUESTION [1,2]:"
check "the rules and the choice are the same" same

test_case "if a saved network is gone, it is named and there is no default"
echo 192.168.99.0/24 >> "$CONF"
run install < <(printf 'n\n\n2\ny\n')
check "it works" worked
check "it names the network" shows "not on this gateway any more: '192.168.99.0/24'. Choose again."
check "the question has no default" shows "$QUESTION: "
check "Enter gives: Type at least one number" shows "Type at least one number"
check "only Office is saved" allowed $OFFICE
run install --yes --allow Main,Office

# --- Wrong answers ---------------------------------------------------------

test_case "every question is asked again after a wrong answer"
run install < <(printf 'x\nn\n1-3\n0\n7\nall,1\n 2 , 2 \nyep\ny\n')
check "it works" worked
check "it refuses x" shows "Answer y for yes or n for no, not 'x'."
check "it refuses 1-3" shows "Type numbers such as 1,3, or all, not '1-3'."
check "it refuses 0" shows "There is no network with number '0'."
check "it refuses 7" shows "There is no network with number '7'."
check "it refuses all,1" shows "not 'all,1'."
check "it refuses yep" shows "not 'yep'."
check "only Office is saved" allowed $OFFICE
run install --yes --allow Main,Office

# --- Answers that must change nothing --------------------------------------

# no "what" "answers after the first n" "message"
no() {
    test_case "nothing changes with $1"
    run install < <(printf "n\n$2")
    check "it stops" stopped
    check "it says: $3" shows "$3"
    check "the rules and the choice are the same" same
}
no "a final n" "${OFFICE_ONLY}n\n" "Nothing was changed."
no "no final answer" "$OFFICE_ONLY" "nothing changed"
no "an unclear final answer" "${OFFICE_ONLY}yep\n" "nothing changed"
no "no answer about the networks" '' "nothing changed"
no "only a wrong answer about the networks" '9\n' "nothing changed"

test_case "Ctrl-C at a question says that nothing was changed"
terminal "$SCRIPT" install --no-dns -- \
    "or all" "2\n" \
    "like this?" "\x03"
check "exit code 130" test "$code" = 130
check "it says that nothing was changed" unchanged "You stopped this with Ctrl-C"
check "the rules and the choice are the same" same

# --- The table with boxes to tick ------------------------------------------

# Type keys in the table, in a pretend terminal: tick "keys"
DOWN='\x1b[B'
UP='\x1b[A'
CURSOR_ON="$(printf '\033[?25h')"
tick() {
    WINDOW=24x80 NO_COLOR=1 terminal "$SCRIPT" install --no-dns -- \
        "Clear all selection" "hidden:$1" \
        "like this?" "hidden:y\n"
}
run install --yes --allow Main,Office

test_case "in the table, the saved networks are ticked and Enter keeps them"
tick '\n'
check "it works" worked
check "the rules and the choice are the same" same
check "Main is ticked" shows "[x] 1  Main "
check "Office is ticked" shows "[x] 2  Office "
check "IoT is not ticked" shows "[ ] 3  IoT "

test_case "the table replaces the older one, and the cursor is visible again"
check "the older table is not there" not shows "Local networks:"
check "the cursor is turned on" shows "$CURSOR_ON"

test_case "in the table, arrow keys move, and Space ticks and unticks"
tick "$DOWN $DOWN \n"
check "it works" worked
check "Office is out and IoT is in" allowed $MAIN 192.168.30.0/24

test_case "in the table, the last row means no limit"
tick "c$UP \n"
check "it works" worked
check "all is saved" allowed all

test_case "in the table, Enter keeps the saved choice without a limit"
tick '\n'
check "it works" worked
check "all is saved" allowed all
check "the row for all is ticked" shows "[x] All, also networks you add later"

test_case "in the table, ticking one network takes the row for all away"
tick ' \n'
check "it works" worked
check "only Main is saved" allowed $MAIN

test_case "in the table, A ticks the networks that are there now, which is still a limit"
tick "$UP \n"
tick 'a\n'
check "it works" worked
check "6 networks are saved" test "$(grep -c '^192' "$CONF")" = 6
run install --yes --allow Main,Office

test_case "in the table, Enter with nothing ticked says so and stays"
tick 'c\n \n'
check "it works" worked
check "it says to tick a row" shows "Nothing is ticked. Tick at least one row first."
check "the row ticked after that is saved, Main" allowed $MAIN
run install --yes --allow Main,Office

# Ctrl-Up, Ctrl-Right, Alt-A, Delete, F1 on a Linux console, and plain letters.
test_case "in the table, a key that means nothing changes nothing"
tick '\x1b[1;5A\x1b[1;5C\x1ba\x1b[3~\x1b[[A3zx\n'
check "it works" worked
check "the rules and the choice are the same" same

test_case "in the table, nothing is ticked if a saved network is gone"
echo 192.168.99.0/24 >> "$CONF"
tick "\n$DOWN \n"
check "it works" worked
check "only Office is saved" allowed $OFFICE
check "it names the network" shows "any more: '192.168.99.0/24'. Choose again."
check "Enter gives: Nothing is ticked" shows "Nothing is ticked."
run install --yes --allow Main,Office

test_case "Ctrl-C in the table puts the terminal back and changes nothing"
WINDOW=24x80 terminal "$SCRIPT" install --no-dns -- \
    "Clear all selection" "hidden:a\x03"
check "exit code 130, and the terminal is as it was" test "$code" = 130
check "the rules and the choice are the same" same
check "the cursor is turned on" shows "$CURSOR_ON"
check "it says that nothing was changed" unchanged "You stopped this with Ctrl-C"

test_case "in a window that is too low for the table, numbers are typed"
WINDOW=12x80 terminal "$SCRIPT" install --no-dns -- \
    "or all" "2\n" \
    "like this?" "hidden:y\n"
check "it works" worked
check "only Office is saved" allowed $OFFICE
check "the older table is there" shows "Local networks:"
check "the table with boxes is not there" not shows "Clear all selection"

for answer in Y yes; do
    test_case "$answer confirms"
    run install < <(printf "n\n${OFFICE_ONLY}$answer\n")
    check "it works" worked
    check "only Office is saved" allowed $OFFICE
done

# --- No limit --------------------------------------------------------------

test_case "without a limit, all networks are allowed"
run install < <(printf 'n\nALL\ny\n')
check "it works" worked
check "no check fails" not shows FAIL
check "it says nothing about open connections" not shows "already open"
check "all is saved" allowed all
check "the status file says all" status allowed_networks=all
check "6 networks are allowed" test "$(count_rows '|Allowed$')" = 6

test_case "without a limit, all networks get through"
traffic
check "that is so for 6 networks" test "$(grep -c 'new=pass nat=yes reply=pass' "$test_folder/traffic")" = 6

test_case "without a limit, the old block is gone"
check "no rule has it, for IPv4 and IPv6" \
    not grep -q TS_LAN_GUARD "$test_folder/fw4.json" "$test_folder/fw6.json"

test_case "without a limit, a new network gets access by itself"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '"$REAL" "$@"
case "$*" in *route*) echo "192.168.70.0/24 dev br70 proto kernel src 192.168.70.1" ;; esac'
run apply
run check
restore ip
check "the check command passes" worked
check "row: 192.168.70.0/24 is allowed, PASS" has "192.168.70.0/24 is allowed" PASS

test_case "without a limit, disable and enable work"
run disable
check "disable removes the rules" no_rules
run enable
run check
check "after enable, the check command passes" worked
check "the status file says all" status allowed_networks=all

test_case "going back to a limit gives the first setup again"
run install < <(printf "n\n${BOTH}y\n")
check "it works" worked
check "the rules and the choice are as after the first install" same

# --- DNS as part of the install --------------------------------------------

test_case "without a tailnet name, only DNS is skipped"
echo '{}' > "$test_folder/ts.json"
run install < <(printf "${BOTH}y\n")
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$test_folder/ts.json"
check "it works" worked
check "it does not ask about DNS" not shows "Add the UniFi DNS policy"
check "a warning says why DNS is skipped" shows "[WARN] Could not read your tailnet name. Skipping DNS"
check "it says how to do it by hand" shows "Add the DNS policy by hand"
check "the rules and the choice are the same" same

test_case "after a wrong API key, Enter skips only DNS"
run install < <(printf "y\nbadkey\n\n${BOTH}y\n")
check "it works" worked
check "it says that DNS is skipped" shows "Skipping DNS"
check "it says how to do it by hand" shows "Add the DNS policy by hand"
check "no check fails" not shows FAIL
check "there is no DNS policy" no_file "$test_folder/dns.json"
check "the rules and the choice are the same" same

test_case "without a final y, there is no DNS change and no saved key either"
run install < <(printf "y\n$KEY\ny\n${BOTH}n\n")
check "it stops" stopped
check "it says that the key works" shows "The API key works"
check "there is no DNS policy" no_file "$test_folder/dns.json"
check "the key is not saved" no_file "$KEYFILE"
check "the rules and the choice are the same" same

test_case "a typed API key adds the DNS policy, and Enter does not save the key"
run install < <(printf "y\n$KEY\n\n${BOTH}y\n")
check "it works" worked
check "row: DNS policy for the tailnet, Added" has "$DNS_TASK" Added
check "row: DNS policy, PASS" has "DNS policy" PASS
check "the key is not shown" not shows $KEY
check "the key is not saved" no_file "$KEYFILE"

test_case "a second time adds no second policy"
run install < <(printf "y\n$KEY\nn\n${BOTH}y\n")
check "it works" worked
check "row: DNS policy, Already there" has "$DNS_TASK" "Already there"
check "there is one policy" test "$(jq length "$test_folder/dns.json")" = 1
rm "$test_folder/dns.json"

test_case "--api-key skips only the DNS questions"
printf "${BOTH}y\n" > "$test_folder/answers"
installer --api-key $KEY
check "it works" worked
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "it does not ask about the API key" not shows "UniFi API key? (y/N)"
check "the key is not shown" not shows $KEY
check "the rules and the choice are the same" same

# --- A saved API key -------------------------------------------------------

test_case "y saves the key, for root only"
run install < <(printf "y\n$KEY\ny\n${BOTH}y\n")
check "it works" worked
check "row: API key saved, Done" has "API key saved" Done
check "the key is saved, for its owner only" key_saved $KEY
check "the key is not shown" not shows $KEY
rm "$test_folder/dns.json"

test_case "the next install uses the saved key, and asks nothing about DNS"
run install < <(printf "${BOTH}y\n")
check "it works" worked
check "it says which key it uses" shows "Using the saved API key, '$MASKED'."
check "it does not ask about DNS" not shows "Add the UniFi DNS policy"
check "it does not ask for a key" not shows "Paste a"
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "the key itself is not shown" not shows $KEY
check "the rules and the choice are the same" same

test_case "a saved key that stopped working is reported, and Enter skips DNS"
echo oldkey-9876 > "$KEYFILE"
run install < <(printf "\n${BOTH}y\n")
check "it works" worked
check "an error says which key did not work" shows "[ERROR] The API key 'olxxxxxxxx76' did not work"
check "it says that DNS is skipped" shows "Skipping DNS"
check "the old key is not shown" not shows oldkey
check "the old key stays saved" grep -qx oldkey-9876 "$KEYFILE"

test_case "a new key can take its place"
run install < <(printf "$KEY\ny\n${BOTH}y\n")
check "it works" worked
check "row: API key saved, Done" has "API key saved" Done
check "the new key is saved, for its owner only" key_saved $KEY

test_case "without saving the new key, the old one is removed"
echo oldkey-9876 > "$KEYFILE"
run install < <(printf "$KEY\nn\n${BOTH}y\n")
check "it works" worked
check "row: Old API key removed, Done" has "Old API key removed" Done
check "no key is saved" no_file "$KEYFILE"
check "the rules and the choice are the same" same

# --- A download that goes wrong --------------------------------------------

test_case "a failed download leaves the installed script alone"
TS_ACCESS_URL=file:///nope installer
check "it stops" stopped
check "it says that the download failed" shows "download failed, nothing changed"
check "the rules and the choice are the same" same
check "the script is there, and can run" test -x "$SCRIPT"
check "no new file is left" no_file "$SCRIPT.new"

test_case "a broken download leaves the installed script alone"
mkdir "$test_folder/broken"
echo 'if then' > "$test_folder/broken/tailscale-unifi-access.sh"
TS_ACCESS_URL="file://$test_folder/broken" installer
check "it stops" stopped
check "it says that the download is bad" shows "bad download, nothing changed"
check "the rules and the choice are the same" same
check "the script is the same" cmp -s "$ROOT/tailscale-unifi-access.sh" "$SCRIPT"
