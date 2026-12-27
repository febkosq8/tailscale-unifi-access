#!/usr/bin/env bash
# The "dns" command. The names and policies are made up, and nothing is sent.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

SCRIPT="$ROOT/tailscale-unifi-access.sh"
mkdir -p "$APP"
cp "$SCRIPT" "$APP/"

# Start with more policies than fit on one page of UniFi's answer.
jq -n '[range(230) | {type: "A_RECORD", domain: "host\(.).lan", ipAddress: "192.168.10.5"}]' > "$test_folder/dns.json"
count() { [ "$(jq length "$test_folder/dns.json")" = "$1" ]; }
type_key() { run dns < <(printf '%s\n' "$1" "${2:-n}"); }  # key, and whether to save it

test_case "Enter skips it, and shows how to do it by hand"
type_key ""
check "it stops" stopped
check "the tailnet name is on a line of its own" matches '^example-name.ts.net$'
check "it shows how to do it by hand" shows "Add the DNS policy by hand"
check "UniFi is not called" no_file "$test_folder/argv"

test_case "a wrong key is reported, and asked again"
type_key badkey
check "it stops" stopped
check "it says that the key did not work" shows "key 'xxxxxxxx' did not work"
check "it asks for the key more than once" test "$(grep -c '==> API key' "$test_folder/out")" -gt 1

test_case "a key with odd characters is refused"
type_key 'a"b'
check "it stops" stopped
check "it says that this does not look like a key" shows "does not look like"

test_case "a wrong --api-key is reported"
run dns --api-key badkey
check "it stops" stopped
check "it says that the key did not work" shows "key 'xxxxxxxx' did not work"

test_case "two UniFi sites are refused"
touch "$test_folder/twosites"
type_key $KEY
rm "$test_folder/twosites"
check "it stops" stopped
check "it says that it needs one site" shows "one UniFi site"
check "there are still 230 policies" count 230

test_case "a refused policy is reported"
touch "$test_folder/refuse"
type_key $KEY
rm "$test_folder/refuse"
check "it stops" stopped
check "row: DNS policy, Failed" has "$DNS_TASK" Failed
check "it says that UniFi refused" shows "UniFi refused"
check "there are still 230 policies" count 230

test_case "without a tailnet name, it shows how to do it by hand"
echo '{}' > "$test_folder/ts.json"
type_key $KEY
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$test_folder/ts.json"
check "it stops" stopped
check "it says that it could not read the name" shows "Could not read your tailnet"
check "there are still 230 policies" count 230

test_case "--api-key adds the policy without asking"
run dns --api-key $KEY
check "it works" worked
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "it does not ask for a key" not shows "Paste a"
check "there is one policy more, 231" count 231

test_case "the policy has the right values"
jq -c '.[230] | del(.id)' "$test_folder/dns.json" > "$test_folder/policy.json"
check "it forwards the tailnet name to 100.100.100.100, and is on" \
    jq -e '. == {type: "FORWARD_DOMAIN", enabled: true, domain: "example-name.ts.net", ipAddress: "100.100.100.100"}' \
    "$test_folder/policy.json"

test_case "a second time adds nothing, even with the policy on page 2"
type_key $KEY
check "it works" worked
check "row: DNS policy, Already there" has "$DNS_TASK" "Already there"
check "there are still 231 policies" count 231

test_case "the key is not shown, saved or in a command line"
check "UniFi was called" test -s "$test_folder/argv"
check "the key is not in the output" not shows $KEY
check "the key is in no command line and no file" \
    key_is_nowhere_in "$test_folder/argv" "$test_folder/data" "$test_folder/units"

# Type the key in a terminal, with one typing mistake: an extra ? and a backspace.
test_case "a real terminal shows an x for each character of the key"
NO_COLOR=1 terminal "$SCRIPT" dns -- \
    "to skip): " "hidden:?\x7f$KEY\n" \
    "paste it again? (y/N)" "y\n"
check "it works" worked
check "it has the row of the DNS policy" shows "$DNS_TASK"
check "there is one x for each character, and the mistake is gone" \
    shows "to skip): $(printf 'x\b \b')${KEY//?/x}"
check "the key is not shown" not shows $KEY
check "the key is saved, for its owner only" key_saved $KEY
rm "$KEYFILE"

test_case "Ctrl-C at the key question makes typing visible again"
terminal "$SCRIPT" dns -- "to skip):" "hidden:abc\x03"
check "exit code 130, and the terminal is as it was" test "$code" = 130
check "it says that nothing was changed" unchanged "You stopped this with Ctrl-C"

test_case "the saved key is used the next time"
echo $KEY > "$KEYFILE"
run dns
check "it works" worked
check "it says which key it uses" shows "Using the saved API key, '$MASKED'."
check "it does not ask for a key" not shows "Paste a"
check "the key itself is not shown" not shows $KEY
rm "$KEYFILE"

test_case "an unclear answer about saving the key is asked again, and never saves it"
type_key $KEY yep
check "it stops" stopped
check "it names the unclear answer" shows "not 'yep'"
check "it says that nothing changed" shows "nothing changed"
check "the key is not saved" no_file "$KEYFILE"

test_case "--save-key saves the key without asking"
run dns --api-key $KEY --save-key
check "it works" worked
check "the key is saved, for its owner only" key_saved $KEY
check "row: API key saved, Done" has "API key saved" Done
rm "$KEYFILE"

# Our policy is the only one, for this server, and is turned on or not.
forward() {
    jq -n --arg server "$1" --argjson on "$2" \
        '[{type: "FORWARD_DOMAIN", enabled: $on, domain: "example-name.ts.net", ipAddress: $server}]' \
        > "$test_folder/dns.json"
}

test_case "a policy for another DNS server is left alone"
forward 9.9.9.9 true
type_key $KEY
check "it stops" stopped
check "it names the other server" shows "to '9.9.9.9'. Left as it is"
check "there is still one policy" count 1

test_case "a policy that is turned off is reported"
forward 100.100.100.100 false
type_key $KEY
check "it stops" stopped
check "it says that the policy is turned off" shows "turned off"
check "there is still one policy" count 1
