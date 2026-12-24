#!/usr/bin/env bash
# Installing by answering the questions.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# Answers: limit access, then y or n for each of the six networks.
BOTH='y\ny\ny\nn\nn\nn\nn\n'    # Main and Office
OFFICE_ONLY='y\nn\ny\nn\nn\nn\nn\n'

# --- A first install -------------------------------------------------------

printf "n\n${BOTH}y\n" > "$T/answers"
installer
worked && ! shows FAIL && shows "Not installed yet." && [ "$(tail -n 1 "$T/out")" = "[SUCCESS] Done. All checks passed." ]
ok "a piped install works"
sections "Sanity check" Options Apply Output
ok "the sections come in order"
section Options | grep -q '^Type Y' && section Apply | grep -q 'Rules applied  *| Done' &&
    section Apply | grep -q 'Timer started  *| Done' && section Apply | grep -q 'Choice saved  *| Done' &&
    section Output | grep -q 'NAT is on  *| PASS'
ok "each part is in its own section"
has 1 Main $MAIN br0 && has 2 Office $OFFICE br20 && has 4 "My Lab_2" 192.168.40.0/24 br40
ok "networks are listed by name, also with a space or _"
has 6 "Network #6" 192.168.60.0/24 br60 && ! shows 203.0.113
ok "a network without a name gets a number, and the internet side is left out"
has 1 Main $MAIN Allowed && has 2 Office $OFFICE Allowed && has 3 IoT 192.168.30.0/24 Blocked &&
    [ "$(grep -c '| Blocked  *|$' "$T/out")" = 4 ]
ok "the choice is shown for every network"
awk '/^[+]/ { w = length($0) } /^[|]/ && length($0) != w { bad = 1 } END { exit bad }' "$T/out"
ok "table lines are as wide as their borders"
[ "$(grep -n 'my-device.example-name.ts.net to work' "$T/out" | cut -d: -f1)" -lt "$(grep -n '^Add it too' "$T/out" | cut -d: -f1)" ] &&
    shows "To add it later" && [ ! -e "$T/dns.json" ]
ok "the tailnet name comes before the DNS question, and n skips DNS"

allowed $MAIN $OFFICE
ok "the choice is saved"
[ "$(cat "$T"/units/* | grep -cx 'Documentation=https://github.com/febkosq8/tailscale-unifi-access')" = 2 ] &&
    grep -qx "RequiresMountsFor=$APP" "$T/units/tailscale-unifi-access.service" &&
    grep -qx OnUnitActiveSec=60s "$T/units/tailscale-unifi-access.timer" &&
    [ ! -L "$T/units/tailscale-unifi-access.service" ] && [ ! -L "$T/units/tailscale-unifi-access.timer" ]
ok "the startup files are real files, and link to the repo"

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
shows "Already installed:" && shows "Version:   $VERSION (this script is $VERSION)" && shows "State:     active" &&
    shows "Allowed:   $MAIN $OFFICE" && shows "Block now: on"
ok "it first says what is there"
sed -i.bak 's/^version=.*/version=0.0.1/' "$STATUS"
rm "$STATUS.bak"
mv "$T/fw4.json" "$T/keep"
run install
mv "$T/keep" "$T/fw4.json"
shows "0.0.1 (this script is $VERSION)" && shows "Block now: off"
ok "an old version and missing rules are shown"
mv "$T/run" "$T/no-run"
run install < <(printf 'n\n')
mv "$T/no-run" "$T/run"
[ "$(grep -c '| Network #[1-6] ' "$T/out")" = 6 ]
ok "it works when UniFi has no names at all"
run apply

# --- Answers that must change nothing --------------------------------------

no() {
    run install < <(printf "n\n$2")
    stopped && shows "nothing changed" && same
    ok "nothing changes with $1"
}
no "a final n" "${OFFICE_ONLY}n\n"
no "only Enter at the end" "${OFFICE_ONLY}\n"
no "no final answer" "$OFFICE_ONLY"
no "an unclear final answer" "${OFFICE_ONLY}yep\n"
no "an unclear answer about the limit" 'yep\ny\n'
no "an unclear answer about a network" 'y\ny\n1\n'
no "too few answers" 'y\ny\n'
no "no network allowed" 'y\nn\nn\nn\nn\nn\nn\ny\n'

for answer in Y yes; do
    run install < <(printf "n\n${OFFICE_ONLY}$answer\n")
    worked && allowed $OFFICE
    ok "$answer confirms"
done

# --- No limit --------------------------------------------------------------

run install < <(printf 'n\n\ny\n')
worked && ! shows FAIL && allowed all && status allowed_networks=all && [ "$(grep -c '| Allowed  *|$' "$T/out")" = 6 ]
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
worked && ! shows "Add it too" && shows "Could not read your tailnet name. Skipping DNS" && shows "To add it by hand" && same
ok "without a tailnet name, only DNS is skipped"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$T/ts.json"
run install < <(printf "y\nbadkey\n${BOTH}y\n")
worked && shows "Skipping DNS" && shows "To add it by hand" && ! shows FAIL && [ ! -e "$T/dns.json" ] && same
ok "with a wrong API key, only DNS is skipped"
run install < <(printf "y\n$KEY\ny\n${BOTH}n\n")
stopped && shows "The API key works" && [ ! -e "$T/dns.json" ] && [ ! -e "$KEYFILE" ] && same
ok "without a final Y, there is no DNS change and no saved key either"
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
worked && shows "Using the saved API key, $MASKED." && ! shows "Add it too" && ! shows "Paste a" && has "$DNS_TASK" Added && ! shows $KEY && same
ok "the next install uses the saved key, and asks nothing about DNS"
echo oldkey-9876 > "$KEYFILE"
run install < <(printf "\n${BOTH}y\n")
worked && shows "[ERROR] The API key olxxxxxxxx76 did not work" && shows "Skipping DNS" && ! shows oldkey && grep -qx oldkey-9876 "$KEYFILE"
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
