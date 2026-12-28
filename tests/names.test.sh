#!/usr/bin/env bash
# Network names: from UniFi's API with a key, and from the DHCP settings without one.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

networks="$test_folder/networks.json"
DHCP_NAMES="Using the names from the DHCP settings"

# The API has other names than the DHCP settings, so a test can see which were used.
# br60 has a name only here, and br30 only in the DHCP settings.
api_networks() {
    cat > "$networks" <<'JSON'
[{"id": "n1", "name": "Home", "enabled": true, "vlanId": 1, "default": true},
 {"id": "n2", "name": "Work Room", "enabled": true, "vlanId": 20},
 {"id": "n4", "name": "Lab\tone\\two\n", "enabled": true, "vlanId": 40},
 {"id": "n6", "name": "Cameras", "enabled": true, "vlanId": 60}]
JSON
}
# The table shows this name for this network: named Main 192.168.10.0/24 Allowed
named() { rows | grep -qE -- "^\|[0-9]+\|$1\|$2\|$3$"; }
dhcp_names() { named Main $MAIN Allowed && named "Network #6" 192.168.60.0/24 Blocked; }

api_networks

test_case "without a key, the names come from the DHCP settings"
installer --yes --allow Main
check "it works" worked
check "the DHCP names are used" dhcp_names
check "UniFi is not called" no_file "$test_folder/argv"

test_case "with --api-key, the names come from UniFi"
installer --yes --allow "home,Cameras" --api-key $KEY
check "it works" worked
check "it says so" shows "Read the network names from UniFi."
check "--allow takes the UniFi names" allowed $MAIN 192.168.60.0/24
check "the default network is br0" named Home $MAIN Allowed
check "a name can have a space" named "Work Room" $OFFICE Blocked
check "tabs, backslashes and new lines become spaces" named "Lab one two" 192.168.40.0/24 Blocked
check "a network that UniFi does not list keeps its DHCP name" named IoT 192.168.30.0/24 Blocked
check "the DNS policy is added too" has "$DNS_TASK" Added

test_case "--api-key with --no-dns is only for the names"
rm "$test_folder/dns.json"
installer --yes --allow Home --no-dns --verbose --api-key $KEY
check "it works" worked
check "the UniFi names are used" named Home $MAIN Allowed
check "there is no DNS policy" no_file "$test_folder/dns.json"
check "the key is not in the output" not shows $KEY
check "the key is in no UniFi command line and no file" \
    key_is_nowhere_in "$test_folder/argv" "$test_folder/data" "$test_folder/units"

test_case "a name on page 2 is found"
jq '[range(200) | {id: "x\(.)", name: "Extra \(.)", vlanId: (. + 1000)}] + .' "$networks" > "$networks.new"
mv "$networks.new" "$networks"
installer --yes --allow Cameras --no-dns --api-key $KEY
check "it works" worked
check "Cameras is allowed" allowed 192.168.60.0/24
api_networks

test_case "the saved key is used, also with --no-dns"
installer --yes --allow Home --save-key --api-key $KEY
installer --yes --allow Cameras --no-dns
check "it works" worked
check "the UniFi names are used" named Cameras 192.168.60.0/24 Allowed
rm "$KEYFILE"

# falls_back "what" options...: the install works, with the DHCP names and a warning.
falls_back() {
    test_case "$1"
    installer --yes --allow Main "${@:2}"
    check "it works" worked
    check "it says that it uses the DHCP names" shows "$DHCP_NAMES"
    check "the DHCP names are used" dhcp_names
}

falls_back "a wrong key gives the DHCP names" --api-key wrongkey-456
check "it still says why DNS was not set up" shows "DNS was not set up. The API key 'wrxxxxxxxx56' did not work"

echo '<html>' > "$networks"
falls_back "an answer that is not JSON gives the DHCP names" --no-dns --api-key $KEY
rm "$networks"
falls_back "a UniFi version that cannot list networks gives the DHCP names" --api-key $KEY
check "DNS is still set up" has "$DNS_TASK" "Already there"
