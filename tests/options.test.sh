#!/usr/bin/env bash
# Installing with command line options instead of questions.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

test_case "--yes alone stops a first install"
installer --yes
check "it stops" stopped
check "it says that --yes needs --allow" shows "--yes needs --allow"
check "there are no files" no_files
check "there are no rules" no_rules

install_limited

# good "what" "networks" options...: this works, asks nothing, and saves these.
good() {
    test_case "$1"
    installer "${@:3}"
    check "it works" worked
    check "it asks nothing, and no check fails" not matches 'FAIL|==>'
    # shellcheck disable=SC2086  # one word for each network
    check "saved: $2" allowed $2
}
# bad "what" "message" options...: this stops with this message, and changes nothing.
bad() {
    test_case "$1"
    installer "${@:3}"
    check "it stops" stopped
    check "it says: $2" shows "$2"
    check "the rules and the choice are the same" same
}

good "one network" $OFFICE --yes --allow Office
good "all networks" all -y --allow all
good "--yes alone keeps a saved choice without a limit" all --yes
good "a range, a bridge, spaces and repeats" "$MAIN 192.168.40.0/24" --yes --allow " br0, $MAIN ,my lab_2,"
good "capital letters and order do not matter" "$MAIN $OFFICE" --allow office,MAIN --yes --no-dns

test_case "the rules are the same as before"
check "the rules and the choice are the same" same

good "--yes alone keeps the saved networks" "$MAIN $OFFICE" --yes

test_case "--yes alone says which networks it keeps, and changes no rules"
check "the rules and the choice are the same" same
check "it names Main and Office" shows "Keeping the networks you chose before: 'Main', 'Office'."

# UniFi gave a saved network another range.
test_case "--yes alone stops if a saved network is gone, and changes nothing"
echo 192.168.99.0/24 >> "$CONF"
installer --yes
check "it stops" stopped
check "it names the network, and says to use --allow" \
    shows "not on this gateway any more: '192.168.99.0/24'. Use --allow"
check "the choice is the same" allowed $MAIN $OFFICE 192.168.99.0/24
check "the rules are the same" same_rules
cp "$test_folder/conf.before" "$CONF"

bad "a wrong name stops" "no network called 'Mai'" --yes --allow Main,Mai
bad "--allow without a value stops" "--allow needs a value" --yes --allow
bad "--allow with only commas stops" "--allow has no networks" --yes --allow ,
bad "an unknown option stops" "unknown option for 'install': '--fast'" --yes --allow all --fast
bad "no options and no terminal stops" "no answer, nothing changed"
bad "--api-key without a value stops" "--api-key needs a value" --yes --allow all --api-key
bad "--api-key followed by an option stops" "--api-key needs a value" --api-key --yes --allow all

test_case "install options do not work with check"
run check --yes
check "it stops" stopped
check "it names the option" shows "unknown option for 'check': '--yes'"

test_case "the API key is not shown when it is not accepted"
run check --api-key $KEY
check "it stops" stopped
check "it says that the option is unknown" shows "unknown option for 'check'"
check "the key is not shown" not shows $KEY

test_case "with only --allow, the rest is still asked"
run install --allow Main,Office < <(printf 'n\ny\n')
check "it works" worked
check "it asks about the API key" shows "UniFi API key? (y/N)"
check "it does not ask about the networks" not shows "Networks that may use"
check "the rules and the choice are the same" same

# --- DNS -------------------------------------------------------------------

good "--dns without a key still installs" "$MAIN $OFFICE" --yes --allow Main,Office --dns

test_case "--dns without a key says why DNS is skipped"
check "it says to use --api-key" shows "No API key, use --api-key. Skipping DNS"
check "there is no DNS policy" no_file "$test_folder/dns.json"

good "--api-key with --no-dns installs" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY --no-dns

test_case "--api-key with --no-dns adds no DNS policy"
check "there is no DNS policy" no_file "$test_folder/dns.json"

good "a wrong --api-key still installs" "$MAIN $OFFICE" --yes --allow Main,Office --api-key badkey

test_case "a wrong --api-key is reported"
check "it says that the key did not work, and skips DNS" matches "key 'xxxxxxxx' did not work.*Skipping DNS"
check "there is no DNS policy" no_file "$test_folder/dns.json"

good "--api-key turns DNS on" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY

test_case "with --api-key, the key is not shown, saved or in a command line"
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "the key is not in the output" not shows $KEY
check "the key is in no command line and no file" \
    key_is_nowhere_in "$test_folder/data" "$test_folder/units" "$test_folder/argv"

good "--save-key works with --yes" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY --save-key

test_case "--save-key saves the key"
check "the key is saved, for its owner only" key_saved $KEY
check "the key is not shown" not shows $KEY
rm "$test_folder/dns.json"

good "a saved key adds DNS without any DNS option" "$MAIN $OFFICE" --yes --allow Main,Office

test_case "with a saved key, it says which key it uses"
check "row: DNS policy, Added" has "$DNS_TASK" Added
check "it shows the masked key" shows "Using the saved API key, '$MASKED'."
rm "$test_folder/dns.json"

good "--no-dns leaves DNS out, also with a saved key" "$MAIN $OFFICE" --yes --allow Main,Office --no-dns

test_case "--no-dns does not check DNS either"
check "there is no DNS policy" no_file "$test_folder/dns.json"
check "there is no row about DNS" not matches '^  DNS policy'

echo oldkey-9876 > "$KEYFILE"
good "a saved key that stopped working still installs" "$MAIN $OFFICE" --yes --allow Main,Office

test_case "a saved key that stopped working is named, without asking for one"
check "it says which key did not work" shows "The API key 'olxxxxxxxx76' did not work"
check "it skips DNS" shows "Skipping DNS"
check "it does not ask for a key" not shows "Paste a"
