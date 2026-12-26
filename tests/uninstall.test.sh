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
    ]' > "$T/dns.json"
}
policies() { [ "$(jq -r '[.[].id] | join(" ")' "$T/dns.json")" = "$*" ]; }
removed() { worked && no_files && no_rules; }
BLOCK_GOES="[WARN] The block goes too"
LAST_QUESTION="==> Remove the rules and this script from this gateway? (y/N):"

# --- The last question -----------------------------------------------------

start 100.100.100.100 true
run uninstall
stopped &&
    shows "nothing changed" &&
    same &&
    run check &&
    worked
ok "without a terminal and without --yes, nothing is removed"

run uninstall --api-key $KEY
stopped &&
    shows "$LAST_QUESTION" &&
    policies keep ours &&
    same
ok "--api-key without --yes still asks the last question"

run uninstall < <(printf 'n\n\n')
stopped &&
    shows "not confirmed, nothing changed" &&
    policies keep ours &&
    same
ok "Enter at the last question removes nothing"

run uninstall < <(printf 'n\ny\n')
removed &&
    shows "$BLOCK_GOES" &&
    policies keep ours &&
    shows "remove a DNS policy by hand"
ok "n and then y keep the DNS policy, and remove the rest"

start 100.100.100.100 true
run uninstall --yes
removed &&
    policies keep ours &&
    ! shows "==>" &&
    shows "$BLOCK_GOES" &&
    sections Options Uninstall &&
    has "Timer stopped" Done &&
    has "Access and block removed" Done &&
    has "Files removed" Done &&
    shows "[SUCCESS] "
ok "--yes asks nothing, warns about the block, and says what it did"

installer --yes --allow all
run uninstall --yes
removed && ! shows "$BLOCK_GOES"
ok "without a limit there is no warning about the block"

# --- The DNS policy --------------------------------------------------------

start 100.100.100.100 true
run uninstall < <(printf 'y\n%s\ny\n' $KEY)
removed &&
    policies keep &&
    ! shows "paste it again" &&
    has "$DNS_TASK" Removed &&
    ! shows $KEY
ok "y and a key remove only our DNS policy"

start 100.100.100.100 false
run uninstall --yes --api-key $KEY
removed &&
    policies keep &&
    ! shows "==>" &&
    has "$DNS_TASK" Removed
ok "--api-key with --yes also removes a policy that is turned off"

start 9.9.9.9 true
run uninstall --yes --api-key $KEY
removed &&
    policies keep ours &&
    has "$DNS_TASK" "Not removed" &&
    shows "[ERROR] UniFi forwards"
ok "a policy for another DNS server is left alone"

start 100.100.100.100 true
touch "$T/refuse"
run uninstall --yes --api-key $KEY
rm "$T/refuse"
removed &&
    policies keep ours &&
    has "$DNS_TASK" Failed &&
    has "Files removed" Done &&
    shows "[ERROR] UniFi refused"
ok "if UniFi refuses, the rest is still removed"

start 100.100.100.100 true
run uninstall --yes --api-key badkey
removed &&
    policies keep ours &&
    shows "[WARN] The API key xxxxxxxx did not work"
ok "with a wrong key, the rest is still removed"

install_limited
rm "$T/dns.json"
run uninstall --yes --api-key $KEY
removed && has "$DNS_TASK" "Not there"
ok "no DNS policy is fine too"

start 100.100.100.100 true
echo $KEY > "$KEYFILE"
run uninstall < <(printf 'y\ny\n')
removed &&
    policies keep &&
    has "$DNS_TASK" Removed &&
    shows "$MASKED" &&
    shows "UniFi still accepts the key" &&
    ! shows $KEY
ok "a saved key is used without asking for one, and then removed"

start 100.100.100.100 true
echo $KEY > "$KEYFILE"
run uninstall --yes
removed && policies keep ours
ok "--yes also removes a saved key, but keeps the DNS policy"

# --- Other files -----------------------------------------------------------

rm "$T/dns.json"
install_limited
touch "$APP/mine"
run uninstall --yes
worked &&
    no_rules &&
    [ "$(ls "$APP")" = mine ]
ok "other files in the folder are kept"
