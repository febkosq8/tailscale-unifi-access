#!/usr/bin/env bash
# The "dns" command. The names and policies are made up, and nothing is sent.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

SCRIPT="$ROOT/tailscale-unifi-access.sh"
mkdir -p "$APP"
cp "$SCRIPT" "$APP/"

# Start with more policies than fit on one page of UniFi's answer.
jq -n '[range(230) | {type: "A_RECORD", domain: "host\(.).lan", ipAddress: "192.168.10.5"}]' > "$T/dns.json"
count() { [ "$(jq length "$T/dns.json")" = "$1" ]; }
type_key() { run dns < <(printf '%s\n' "$1" "${2:-n}"); }  # key, and whether to save it

type_key ""
stopped && matches 'example-name.ts.net$' && shows "To add it by hand" && [ ! -e "$T/argv" ]
ok "Enter skips it, and shows how to do it by hand"
type_key badkey
stopped &&
    shows "key xxxxxxxx did not work" &&
    [ "$(grep -c '==> API key' "$T/out")" -gt 1 ]
ok "a wrong key is reported, and asked again"
type_key 'a"b'
stopped && shows "does not look like"
ok "a key with odd characters is refused"
run dns --api-key badkey
stopped && shows "key xxxxxxxx did not work"
ok "a wrong --api-key is reported"
touch "$T/twosites"
type_key $KEY
rm "$T/twosites"
stopped && shows "one UniFi site" && count 230
ok "two UniFi sites are refused"
touch "$T/refuse"
type_key $KEY
rm "$T/refuse"
stopped && has "$DNS_TASK" Failed && shows "UniFi refused" && count 230
ok "a refused policy is reported"
echo '{}' > "$T/ts.json"
type_key $KEY
stopped && shows "Could not read your tailnet" && count 230
ok "without a tailnet name, it shows how to do it by hand"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$T/ts.json"

run dns --api-key $KEY
worked && has "$DNS_TASK" Added && ! shows "Paste a" && count 231
ok "--api-key adds the policy without asking"
jq -e '.[230] | del(.id) == {type: "FORWARD_DOMAIN", enabled: true, domain: "example-name.ts.net", ipAddress: "100.100.100.100"}' "$T/dns.json" > /dev/null
ok "the policy has the right values"
type_key $KEY
worked && has "$DNS_TASK" "Already there" && count 231
ok "a second time adds nothing, even with the policy on page 2"
[ -s "$T/argv" ] && ! shows $KEY && ! grep -rq $KEY "$T/argv" "$T/data" "$T/units"
ok "the key is not shown, saved or in a command line"
# Type the key in a terminal, with one typing mistake: an extra ? and a backspace.
NO_COLOR=1 python3 "$ROOT/tests/terminal.py" "$SCRIPT" dns -- \
    "to skip): " "hidden:?\x7f$KEY\n" \
    "paste it again? (y/N)" "y\n" > "$T/out" 2>&1
code=$?
worked &&
    shows "$DNS_TASK" &&
    shows "to skip): $(printf 'x\b \b')${KEY//?/x}" &&
    ! shows $KEY &&
    key_saved $KEY
ok "a real terminal shows an x for each character of the key"
rm "$KEYFILE"
python3 "$ROOT/tests/terminal.py" "$SCRIPT" dns -- "to skip):" "hidden:abc\x03" > "$T/out" 2>&1
code=$?
[ "$code" = 130 ] && shows "You stopped this with Ctrl-C. Nothing was changed."
ok "Ctrl-C at the key question makes typing visible again"
echo $KEY > "$KEYFILE"
run dns
worked && shows "Using the saved API key, $MASKED." && ! shows "Paste a" && ! shows $KEY
ok "the saved key is used the next time"
rm "$KEYFILE"
type_key $KEY yep
stopped &&
    shows "not 'yep'" &&
    shows "nothing changed" &&
    [ ! -e "$KEYFILE" ]
ok "an unclear answer about saving the key is asked again, and never saves it"
run dns --api-key $KEY --save-key
worked && key_saved $KEY && has "API key saved" Done
ok "--save-key saves the key without asking"
rm "$KEYFILE"

forward() { echo "[{\"type\":\"FORWARD_DOMAIN\",\"enabled\":$2,\"domain\":\"example-name.ts.net\",\"ipAddress\":\"$1\"}]" > "$T/dns.json"; }
forward 9.9.9.9 true
type_key $KEY
stopped && shows "to 9.9.9.9. Left as it is" && count 1
ok "a policy for another DNS server is left alone"
forward 100.100.100.100 false
type_key $KEY
stopped && shows "turned off" && count 1
ok "a policy that is turned off is reported"
