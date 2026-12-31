#!/usr/bin/env bash
# Uninstalling, with and without the DNS policy.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# Install again, with two DNS policies in UniFi: one of someone else ("keep"), and
# ours, which sends the tailnet name to server $1 and is turned on or not ($2).
start() {
    install_limited
    jq -n --arg server "$1" --argjson on "$2" '[
        {type: "A_RECORD", domain: "nas.lan", ipAddress: "192.168.10.5", id: "keep"},
        {type: "FORWARD_DOMAIN", enabled: $on, domain: "example-name.ts.net", ipAddress: $server, id: "ours"}
    ]' > "$test_folder/dns.json"
}
policies() { [ "$(jq -r '[.[].id] | join(" ")' "$test_folder/dns.json")" = "$*" ]; }
check_removed() {
    check "it works" worked
    check "our files are gone" no_files
    check "our rules are gone" no_rules
}
BLOCK_GOES="[WARN] The block goes too"
LAST_QUESTION="==> Remove the rules and this script from this gateway? (y/N):"

# --- The last question -----------------------------------------------------

start 100.100.100.100 true

test_case "without a terminal and without --yes, nothing is removed"
run uninstall
check "it stops" stopped
check "it says that nothing changed" shows "nothing changed"
check "the rules and the choice are the same" same
run check
check "the check command still passes" worked

test_case "--api-key without --yes still asks the last question"
run uninstall --api-key $KEY
check "it stops" stopped
check "it asks the last question" shows "$LAST_QUESTION"
check "both DNS policies stay" policies keep ours
check "the rules and the choice are the same" same

test_case "Enter at the last question removes nothing"
run uninstall < <(printf 'n\n\n')
check "it stops" stopped
check "it says that nothing was changed" unchanged "You stopped this"
check "both DNS policies stay" policies keep ours
check "the rules and the choice are the same" same

test_case "n and then y keep the DNS policy, and remove the rest"
run uninstall < <(printf 'n\ny\n')
check_removed
check "it warns that the block goes too" shows "$BLOCK_GOES"
check "both DNS policies stay" policies keep ours
check "it says how to remove the policy by hand" shows "remove a DNS policy by hand"

test_case "--yes asks nothing, warns about the block, and says what it did"
start 100.100.100.100 true
run uninstall --yes
check_removed
check "both DNS policies stay" policies keep ours
check "it asks nothing" not shows "==>"
check "it warns that the block goes too" shows "$BLOCK_GOES"
check "the sections are Options and Uninstall" sections Options Uninstall
check "row: Timer stopped, Done" has "Timer stopped" Done
check "row: Access and block removed, Done" has "Access and block removed" Done
check "row: Files removed, Done" has "Files removed" Done
check "it ends with a success line" shows "[SUCCESS] "

test_case "without a limit there is no warning about the block"
installer --yes --allow all
run uninstall --yes
check_removed
check "there is no warning about the block" not shows "$BLOCK_GOES"

# --- The DNS policy --------------------------------------------------------

test_case "y and a key remove only our DNS policy"
start 100.100.100.100 true
run uninstall < <(printf 'y\n%s\ny\n' $KEY)
check_removed
check "only the policy of someone else stays" policies keep
check "it does not ask for the key again" not shows "paste it again"
check "row: DNS policy, Removed" has "$DNS_TASK" Removed
check "the key is not shown" not shows $KEY

test_case "--api-key with --yes also removes a policy that is turned off"
start 100.100.100.100 false
run uninstall --yes --api-key $KEY
check_removed
check "only the policy of someone else stays" policies keep
check "it asks nothing" not shows "==>"
check "row: DNS policy, Removed" has "$DNS_TASK" Removed

test_case "a policy for another DNS server is left alone"
start 9.9.9.9 true
run uninstall --yes --api-key $KEY
check_removed
check "both DNS policies stay" policies keep ours
check "row: DNS policy, Not removed" has "$DNS_TASK" "Not removed"
check "an error says where UniFi forwards the name" shows "[ERROR] UniFi forwards"

test_case "if UniFi refuses, the rest is still removed"
start 100.100.100.100 true
touch "$test_folder/refuse"
run uninstall --yes --api-key $KEY
rm "$test_folder/refuse"
check_removed
check "both DNS policies stay" policies keep ours
check "row: DNS policy, Failed" has "$DNS_TASK" Failed
check "row: Files removed, Done" has "Files removed" Done
check "an error says that UniFi refused" shows "[ERROR] UniFi refused"

test_case "with a wrong key, the rest is still removed"
start 100.100.100.100 true
run uninstall --yes --api-key badkey
check_removed
check "both DNS policies stay" policies keep ours
check "a warning says that the key did not work" shows "[WARN] The API key 'xxxxxxxx' did not work"

test_case "no DNS policy is fine too"
install_limited
rm "$test_folder/dns.json"
run uninstall --yes --api-key $KEY
check_removed
check "row: DNS policy, Not there" has "$DNS_TASK" "Not there"

test_case "a saved key is used without asking for one, and then removed"
start 100.100.100.100 true
echo $KEY > "$KEYFILE"
run uninstall < <(printf 'y\ny\n')
check_removed
check "only the policy of someone else stays" policies keep
check "row: DNS policy, Removed" has "$DNS_TASK" Removed
check "it shows the masked key" shows "$MASKED"
check "it says that UniFi still accepts the key" shows "UniFi still accepts the key"
check "the key itself is not shown" not shows $KEY

test_case "--yes also removes a saved key, but keeps the DNS policy"
start 100.100.100.100 true
echo $KEY > "$KEYFILE"
run uninstall --yes
check_removed
check "both DNS policies stay" policies keep ours

# --- Other files -----------------------------------------------------------

test_case "other files in the folder are kept"
rm "$test_folder/dns.json"
install_limited
touch "$APP/mine"
ln -sf /somewhere/else "$test_folder/links/tailscale-unifi-access"
run uninstall --yes
check "it works" worked
check "our rules are gone" no_rules
check "only the other file is left" test "$(ls "$APP")" = mine
check "a short command that is not ours stays" \
    test "$(readlink "$test_folder/links/tailscale-unifi-access")" = /somewhere/else
