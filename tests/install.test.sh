#!/usr/bin/env bash
# Installing by answering the questions.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# Answers to the question about the networks, as numbers from the table.
BOTH='1,2\n'  # Main and Office
OFFICE_ONLY='2\n'
QUESTION="==> Networks that may use Tailscale, such as 1,3, or all"

# --- A first install -------------------------------------------------------

# Enter at the question about the networks, and then the numbers.
printf "n\n\n${BOTH}y\n" > "$T/answers"
installer
worked &&
    shows "$QUESTION: " &&
    shows "Type at least one number" &&
    allowed $MAIN $OFFICE
ok "a first install has no default, so Enter asks again"
worked && ! shows FAIL && shows "Not installed yet." && ends_well "Done. All checks passed."
ok "a piped install works"
sections "Sanity check" Options Apply Output
ok "the sections come in order"
section Options | grep -q '^==> Set it up like this' && section Apply | grep -q 'Rules applied  *Done' &&
    section Apply | grep -q 'Timer started  *Done' && section Apply | grep -q 'Choice saved  *Done' &&
    section Output | grep -q 'NAT is on  *PASS'
ok "each part is in its own section"
TIME='\[[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9:]{8} UTC\]'
matches "^$TIME \[INFO\] Not installed yet\.$" && ! matches '^\[(INFO|WARN|ERROR|SUCCESS|RUN)\]'
ok "each line has the full time in UTC and one tag"
matches '^=== Stage 3 of 4: Apply ===   Total time: [0-9ms ]+$' &&
    matches "\[SUCCESS\] Stage 3 of 4: Apply \([0-9ms ]+\) finished\. Total time: [0-9ms ]+\.$"
ok "each section says which one of how many it is, and how long it took"
one_gap
ok "there are never two empty lines in a row"
has 1 Main $MAIN br0 && has 2 Office $OFFICE br20 && has 4 "My Lab_2" 192.168.40.0/24 br40
ok "networks are listed by name, also with a space or _"
has 6 "Network #6" 192.168.60.0/24 br60 && ! shows 203.0.113
ok "a network without a name gets a number, and the internet side is left out"
has 1 Main $MAIN Allowed && has 2 Office $OFFICE Allowed && has 3 IoT 192.168.30.0/24 Blocked &&
    [ "$(rows | grep -c '|Blocked$')" = 4 ]
ok "the choice is shown for every network"
shows "==> Add the UniFi DNS policy for 'example-name.ts.net'" &&
    shows "To add it later" &&
    [ ! -e "$T/dns.json" ]
ok "the DNS question has the tailnet name, and n skips DNS"
shows "[INFO] Connections that are already open stay open"
ok "a limit says that open connections stay open"

allowed $MAIN $OFFICE
ok "the choice is saved"
[ "$(cat "$T"/units/* | grep -cx 'Documentation=https://github.com/febkosq8/tailscale-unifi-access')" = 2 ] &&
    grep -qx "RequiresMountsFor=$APP" "$T/units/tailscale-unifi-access.service" &&
    grep -qx OnUnitActiveSec=60s "$T/units/tailscale-unifi-access.timer" &&
    [ ! -L "$T/units/tailscale-unifi-access.service" ] && [ ! -L "$T/units/tailscale-unifi-access.timer" ]
ok "the startup files are real files, and link to the repo"
! grep -q '^Wants=' "$T/units/tailscale-unifi-access.service" &&
    grep -qx After=tailscaled.service "$T/units/tailscale-unifi-access.service"
ok "the timer does not start Tailscale again after someone stopped it"
grep -qx AccuracySec=5s "$T/units/tailscale-unifi-access.timer"
ok "the timer is at most 5 seconds late"

traffic
packet $MAIN new=pass nat=yes reply=pass && packet $OFFICE new=pass nat=yes reply=pass
ok "allowed networks get through"
[ "$(grep -c 'new=block nat=no reply=pass' "$T/traffic")" = 4 ]
ok "other networks are blocked, but can still reply"
grep -q 'TS_LAN_GUARD.*-j DROP' "$T/fw6.json"
ok "IPv6 is blocked too"

cp "$T/fw4.json" "$T/fw4.before"
cp "$CONF" "$T/conf.before"

# --- Installing again ------------------------------------------------------

installer
worked && same
ok "a second install with the same answers changes nothing"
shows "Already installed. This script is version '$VERSION'." && has Version "$VERSION" && has State active &&
    has "Allowed networks" "$MAIN, $OFFICE" && has "Block now" on &&
    matches '^  Last run  +[0-9]{2}-[A-Z][a-z]{2}-[0-9]{4} [0-9:]{8} UTC$'
ok "it first says what is there"
sed -i.bak 's/^version=.*/version=0.0.1/' "$STATUS"
rm "$STATUS.bak"
mv "$T/fw4.json" "$T/keep"
run install
mv "$T/keep" "$T/fw4.json"
has Version 0.0.1 && has "Block now" off
ok "an old version and missing rules are shown"
mv "$T/run" "$T/no-run"
run install < <(printf 'n\n')
mv "$T/no-run" "$T/run"
[ "$(rows | grep -c '|Network #[1-6]|')" = 6 ]
ok "it works when UniFi has no names at all"
run apply

# --- The saved choice as the default ---------------------------------------

run install < <(printf 'n\n\ny\n')
worked &&
    shows "Allowed now: 'Main', 'Office'. Press Enter to keep that." &&
    shows "$QUESTION [1,2]:" &&
    same
ok "Enter keeps the limit that is there"
echo 192.168.99.0/24 >> "$CONF"
run install < <(printf 'n\n\n2\ny\n')
worked &&
    shows "not on this gateway any more: '192.168.99.0/24'. Choose again." &&
    shows "$QUESTION: " &&
    shows "Type at least one number" &&
    allowed $OFFICE
ok "if a saved network is gone, it is named and there is no default"
run install --yes --allow Main,Office

# --- Wrong answers ---------------------------------------------------------

run install < <(printf 'x\nn\n1-3\n0\n7\nall,1\n 2 , 2 \nyep\ny\n')
worked &&
    shows "Answer y for yes or n for no, not 'x'." &&
    shows "Type numbers such as 1,3, or all, not '1-3'." &&
    shows "There is no network with number '0'." &&
    shows "There is no network with number '7'." &&
    shows "not 'all,1'." &&
    shows "not 'yep'." &&
    allowed $OFFICE
ok "every question is asked again after a wrong answer"
run install --yes --allow Main,Office

# --- Answers that must change nothing --------------------------------------

no() {
    run install < <(printf "n\n$2")
    stopped && shows "$3" && same
    ok "nothing changes with $1"
}
no "a final n" "${OFFICE_ONLY}n\n" "Nothing was changed."
no "only Enter at the end" "${OFFICE_ONLY}\n" "Nothing was changed."
no "no final answer" "$OFFICE_ONLY" "nothing changed"
no "an unclear final answer" "${OFFICE_ONLY}yep\n" "nothing changed"
no "no answer about the networks" '' "nothing changed"
no "only a wrong answer about the networks" '9\n' "nothing changed"

python3 "$ROOT/tests/terminal.py" "$APP/tailscale-unifi-access.sh" install --no-dns -- \
    "or all" "2\n" \
    "like this?" "\x03" > "$T/out" 2>&1
code=$?
[ "$code" = 130 ] &&
    unchanged "You stopped this with Ctrl-C" &&
    same
ok "Ctrl-C at a question says that nothing was changed"

# --- The table with boxes to tick ------------------------------------------

# Type keys in the table, in a pretend terminal: tick "keys" [window] [final answer]
DOWN='\x1b[B'
UP='\x1b[A'
tick() {
    WINDOW="${2:-24x80}" NO_COLOR=1 python3 "$ROOT/tests/terminal.py" \
        "$APP/tailscale-unifi-access.sh" install --no-dns -- \
        "Clear all selection" "hidden:$1" \
        "like this?" "${3:-y\n}" > "$T/out" 2>&1
    code=$?
}

run install --yes --allow Main,Office
tick '\n'
worked && same && shows "[x] 1  Main " && shows "[x] 2  Office " && shows "[ ] 3  IoT "
ok "in the table, the saved networks are ticked and Enter keeps them"
! shows "Local networks:" && shows "$(printf '\033[?25h')"
ok "the table replaces the older one, and the cursor is visible again"
tick "$DOWN $DOWN \n"
worked && allowed $MAIN 192.168.30.0/24
ok "in the table, arrow keys move, and Space ticks and unticks"
tick "c$UP \n"
worked && allowed all
ok "in the table, the last row means no limit"
tick '\n'
worked && allowed all && shows "[x] All, also networks you add later"
ok "in the table, Enter keeps the saved choice without a limit"
tick ' \n'
worked && allowed $MAIN
ok "in the table, ticking one network takes the row for all away"
tick "$UP \n"
tick 'a\n'
worked && [ "$(grep -c '^192' "$CONF")" = 6 ]
ok "in the table, A ticks the networks that are there now, which is still a limit"
run install --yes --allow Main,Office
tick 'c\n \n'
worked && shows "Nothing is ticked. Tick at least one row first." && allowed $MAIN
ok "in the table, Enter with nothing ticked says so and stays"
# Ctrl-Up, Ctrl-Right, Alt-A, Delete, F1 on a Linux console, and plain letters.
run install --yes --allow Main,Office
tick '\x1b[1;5A\x1b[1;5C\x1ba\x1b[3~\x1b[[A3zx\n'
worked && same
ok "in the table, a key that means nothing changes nothing"
echo 192.168.99.0/24 >> "$CONF"
tick "\n$DOWN \n"
worked && allowed $OFFICE && shows "any more: '192.168.99.0/24'. Choose again." && shows "Nothing is ticked."
ok "in the table, nothing is ticked if a saved network is gone"
run install --yes --allow Main,Office

WINDOW=24x80 python3 "$ROOT/tests/terminal.py" "$APP/tailscale-unifi-access.sh" install --no-dns -- \
    "Clear all selection" "hidden:a\x03" > "$T/out" 2>&1
code=$?
[ "$code" = 130 ] && same && shows "$(printf '\033[?25h')" &&
    unchanged "You stopped this with Ctrl-C"
ok "Ctrl-C in the table puts the terminal back and changes nothing"

WINDOW=12x80 python3 "$ROOT/tests/terminal.py" "$APP/tailscale-unifi-access.sh" install --no-dns -- \
    "or all" "2\n" "like this?" "y\n" > "$T/out" 2>&1
code=$?
worked && allowed $OFFICE && shows "Local networks:" && ! shows "Clear all selection"
ok "in a window that is too low for the table, numbers are typed"

for answer in Y yes; do
    run install < <(printf "n\n${OFFICE_ONLY}$answer\n")
    worked && allowed $OFFICE
    ok "$answer confirms"
done

# --- No limit --------------------------------------------------------------

run install < <(printf 'n\nALL\ny\n')
worked && ! shows FAIL && ! shows "already open" && allowed all && status allowed_networks=all && [ "$(rows | grep -c '|Allowed$')" = 6 ]
ok "without a limit, all networks are allowed"
traffic
[ "$(grep -c 'new=pass nat=yes reply=pass' "$T/traffic")" = 6 ]
ok "without a limit, all networks get through"
! grep -q TS_LAN_GUARD "$T/fw4.json" "$T/fw6.json"
ok "without a limit, the old block is gone"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '"$REAL" "$@"; case "$*" in *route*) echo "192.168.70.0/24 dev br70 proto kernel src 192.168.70.1" ;; esac'
run apply
run check
restore ip
worked && has "192.168.70.0/24 is allowed" PASS
ok "without a limit, a new network gets access by itself"
run disable
no_rules && run enable && run check && worked && status allowed_networks=all
ok "without a limit, disable and enable work"
run install < <(printf "n\n${BOTH}y\n")
worked && same
ok "going back to a limit gives the first setup again"

# --- DNS as part of the install --------------------------------------------

echo '{}' > "$T/ts.json"
run install < <(printf "${BOTH}y\n")
worked && ! shows "Add the UniFi DNS policy" && shows "[WARN] Could not read your tailnet name. Skipping DNS" && shows "Add the DNS policy by hand" && same
ok "without a tailnet name, only DNS is skipped"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$T/ts.json"
run install < <(printf "y\nbadkey\n\n${BOTH}y\n")
worked && shows "Skipping DNS" && shows "Add the DNS policy by hand" && ! shows FAIL && [ ! -e "$T/dns.json" ] && same
ok "after a wrong API key, Enter skips only DNS"
run install < <(printf "y\n$KEY\ny\n${BOTH}n\n")
stopped && shows "The API key works" && [ ! -e "$T/dns.json" ] && [ ! -e "$KEYFILE" ] && same
ok "without a final y, there is no DNS change and no saved key either"
run install < <(printf "y\n$KEY\n\n${BOTH}y\n")
worked && has "$DNS_TASK" Added && has "DNS policy" PASS && ! shows $KEY && [ ! -e "$KEYFILE" ]
ok "a typed API key adds the DNS policy, and Enter does not save the key"
run install < <(printf "y\n$KEY\nn\n${BOTH}y\n")
worked && has "$DNS_TASK" "Already there" && [ "$(jq length "$T/dns.json")" = 1 ]
ok "a second time adds no second policy"
rm "$T/dns.json"
printf "${BOTH}y\n" > "$T/answers"
installer --api-key $KEY
worked && has "$DNS_TASK" Added && ! shows "UniFi API key? (y/N)" && ! shows $KEY && same
ok "--api-key skips only the DNS questions"

# --- A saved API key -------------------------------------------------------

run install < <(printf "y\n$KEY\ny\n${BOTH}y\n")
worked && has "API key saved" Done && key_saved $KEY && ! shows $KEY
ok "y saves the key, for root only"
rm "$T/dns.json"
run install < <(printf "${BOTH}y\n")
worked && shows "Using the saved API key, '$MASKED'." && ! shows "Add the UniFi DNS policy" && ! shows "Paste a" && has "$DNS_TASK" Added && ! shows $KEY && same
ok "the next install uses the saved key, and asks nothing about DNS"
echo oldkey-9876 > "$KEYFILE"
run install < <(printf "\n${BOTH}y\n")
worked && shows "[ERROR] The API key 'olxxxxxxxx76' did not work" && shows "Skipping DNS" && ! shows oldkey && grep -qx oldkey-9876 "$KEYFILE"
ok "a saved key that stopped working is reported, and Enter skips DNS"
run install < <(printf "$KEY\ny\n${BOTH}y\n")
worked && has "API key saved" Done && key_saved $KEY
ok "a new key can take its place"
echo oldkey-9876 > "$KEYFILE"
run install < <(printf "$KEY\nn\n${BOTH}y\n")
worked && has "Old API key removed" Done && [ ! -e "$KEYFILE" ] && same
ok "without saving the new key, the old one is removed"

# --- A download that goes wrong --------------------------------------------

TS_ACCESS_URL=file:///nope installer
stopped && shows "download failed, nothing changed" && same && [ -x "$APP/tailscale-unifi-access.sh" ] && [ ! -e "$APP/tailscale-unifi-access.sh.new" ]
ok "a failed download leaves the installed script alone"
mkdir "$T/broken"
echo 'if then' > "$T/broken/tailscale-unifi-access.sh"
TS_ACCESS_URL="file://$T/broken" installer
stopped && shows "bad download, nothing changed" && same && cmp -s "$ROOT/tailscale-unifi-access.sh" "$APP/tailscale-unifi-access.sh"
ok "a broken download leaves the installed script alone"
