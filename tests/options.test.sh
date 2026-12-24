#!/usr/bin/env bash
# Installing with command line options instead of questions.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"
install_limited

# good "what" "networks" options...: this works, asks nothing, and saves these.
good() {
    what="$1"
    networks="$2"
    shift 2
    installer "$@"
    # shellcheck disable=SC2086  # one word for each network
    worked && ! matches 'FAIL|y/N|Type Y' && allowed $networks
    ok "$what"
}
# bad "what" "message" options...: this stops with this message, and changes nothing.
bad() {
    what="$1"
    message="$2"
    shift 2
    installer "$@"
    stopped && shows "$message" && same
    ok "$what"
}

good "one network" $OFFICE --yes --allow Office
good "all networks" all -y --allow all
good "a range, a bridge, spaces and repeats" "$MAIN 192.168.40.0/24" --yes --allow " br0, $MAIN ,my lab_2,"
good "capital letters and order do not matter" "$MAIN $OFFICE" --allow office,MAIN --yes --no-dns
same
ok "the rules are the same as before"

bad "a wrong name stops" 'no network called "Mai"' --yes --allow Main,Mai
bad "--yes alone stops" "--yes needs --allow" --yes
bad "--allow without a value stops" "--allow needs a value" --yes --allow
bad "--allow with only commas stops" "--allow has no networks" --yes --allow ,
bad "an unknown option stops" "unknown option for install: --fast" --yes --allow all --fast
bad "no options and no terminal stops" "no answer, nothing changed"
bad "--api-key without a value stops" "--api-key needs a value" --yes --allow all --api-key
bad "--api-key followed by an option stops" "--api-key needs a value" --api-key --yes --allow all

run check --yes
stopped && shows "unknown option for check: --yes"
ok "install options do not work with check"
run check --api-key $KEY
stopped && shows "unknown option for check" && ! shows $KEY
ok "the API key is not shown when it is not accepted"
run install --allow Main,Office < <(printf 'n\ny\n')
worked && shows "UniFi API key? (y/N)" && ! shows "Limit Tailscale" && same
ok "with only --allow, the rest is still asked"

good "--dns without a key still installs" "$MAIN $OFFICE" --yes --allow Main,Office --dns
shows "No API key, use --api-key. Skipping DNS" && [ ! -e "$T/dns.json" ]
ok "and says why DNS is skipped"
good "--api-key with --no-dns installs" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY --no-dns
[ ! -e "$T/dns.json" ]
ok "and adds no DNS policy"
good "a wrong --api-key still installs" "$MAIN $OFFICE" --yes --allow Main,Office --api-key badkey
matches "key xxxxxxxx did not work.*Skipping DNS" && [ ! -e "$T/dns.json" ]
ok "and says that the key is wrong"
good "--api-key turns DNS on" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY
has "$DNS_TASK" Added && ! shows $KEY && ! grep -rq $KEY "$T/data" "$T/units" "$T/argv"
ok "and the key is not shown, saved or in a command line"
good "--save-key works with --yes" "$MAIN $OFFICE" --yes --allow Main,Office --api-key $KEY --save-key
key_saved $KEY && ! shows $KEY
ok "and saves the key"
rm "$T/dns.json"
good "a saved key adds DNS without any DNS option" "$MAIN $OFFICE" --yes --allow Main,Office
has "$DNS_TASK" Added && shows "Using the saved API key, $MASKED."
ok "and says which key it uses"
rm "$T/dns.json"
good "--no-dns leaves DNS out, also with a saved key" "$MAIN $OFFICE" --yes --allow Main,Office --no-dns
[ ! -e "$T/dns.json" ] && ! matches '^\| DNS policy'
ok "and does not check it"
echo oldkey-9876 > "$KEYFILE"
good "a saved key that stopped working still installs" "$MAIN $OFFICE" --yes --allow Main,Office
shows "The API key olxxxxxxxx76 did not work" && shows "Skipping DNS" && ! shows "Paste a"
ok "and says which key is wrong, without asking for one"
