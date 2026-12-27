#!/usr/bin/env bash
# Our firewall rules next to the rules of someone else, and traffic that does not
# go to Tailscale.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

OTHER_FORWARD="-m comment --comment other -j ACCEPT"
OTHER_NAT="-o eth9 -j MASQUERADE"
OUR_BLOCK="-o tailscale0 -j TS_LAN_GUARD"
OUR_NAT="-o tailscale0 -j TS_LAN_NAT"

# Start with one rule of someone else in each built-in chain.
jq -n --arg forward "$OTHER_FORWARD" --arg nat "$OTHER_NAT" \
    '{mangle: {FORWARD: [$forward]}, nat: {POSTROUTING: [$nat]}}' > "$test_folder/fw4.json"
cp "$test_folder/fw4.json" "$test_folder/fw6.json"

# The chain has exactly these rules, in this order: rules fw4 mangle FORWARD "rule" ...
rules() {
    found="$(jq -r --arg table "$2" --arg chain "$3" '.[$table][$chain][]' "$test_folder/$1.json")"
    [ "$found" = "$(printf '%s\n' "${@:4}")" ]
}

install_limited

test_case "the block is the first rule, before the rule of someone else"
check "IPv4: our block, then the other rule" rules fw4 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD"
check "IPv6: our block, then the other rule" rules fw6 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD"

test_case "the NAT rule of someone else stays"
check "the other NAT rule, then ours" rules fw4 nat POSTROUTING "$OTHER_NAT" "$OUR_NAT"

test_case "a second apply keeps the same rules in the same order"
run apply
check "it works" worked
check "IPv4: our block, then the other rule" rules fw4 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD"
check "IPv6: our block, then the other rule" rules fw6 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD"
check "the other NAT rule, then ours" rules fw4 nat POSTROUTING "$OTHER_NAT" "$OUR_NAT"

test_case "a blocked network cannot reach Tailscale, also with a rule of someone else"
traffic
check "new connections are blocked, without NAT, and replies pass" \
    packet 192.168.30.0/24 new=block nat=no reply=pass

test_case "traffic of an allowed network to another interface is not changed"
traffic
check "all of it passes, without NAT" packet $MAIN eth8 new=pass nat=no reply=pass

test_case "traffic of a blocked network to another interface is not changed"
traffic
check "all of it passes, without NAT" packet 192.168.30.0/24 eth8 new=pass nat=no reply=pass

test_case "uninstall removes only our rules"
run uninstall --yes
check "it works" worked
check "none of our rules are left" no_rules
check "IPv4: only the other rule is left" rules fw4 mangle FORWARD "$OTHER_FORWARD"
check "IPv6: only the other rule is left" rules fw6 mangle FORWARD "$OTHER_FORWARD"
check "only the other NAT rule is left" rules fw4 nat POSTROUTING "$OTHER_NAT"
