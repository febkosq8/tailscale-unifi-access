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
    '{mangle: {FORWARD: [$forward]}, nat: {POSTROUTING: [$nat]}}' > "$T/fw4.json"
cp "$T/fw4.json" "$T/fw6.json"

# The chain has exactly these rules, in this order: rules fw4 mangle FORWARD "rule" ...
rules() {
    file="$T/$1.json"
    table="$2"
    chain="$3"
    shift 3
    [ "$(jq -r --arg t "$table" --arg c "$chain" '.[$t][$c][]' "$file")" = "$(printf '%s\n' "$@")" ]
}
block_is_first() {
    rules fw4 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD" &&
        rules fw6 mangle FORWARD "$OUR_BLOCK" "$OTHER_FORWARD"
}
nat_is_added() { rules fw4 nat POSTROUTING "$OTHER_NAT" "$OUR_NAT"; }

install_limited
block_is_first
ok "the block is the first rule, before the rule of someone else"
nat_is_added
ok "the NAT rule of someone else stays"

run apply
worked && block_is_first && nat_is_added
ok "a second apply keeps the same rules in the same order"

traffic
packet 192.168.30.0/24 new=block nat=no reply=pass
ok "a blocked network cannot reach Tailscale, also with a rule of someone else"
packet $MAIN eth8 new=pass nat=no reply=pass
ok "traffic of an allowed network to another interface is not changed"
packet 192.168.30.0/24 eth8 new=pass nat=no reply=pass
ok "traffic of a blocked network to another interface is not changed"

run uninstall --yes
worked &&
    no_rules &&
    rules fw4 mangle FORWARD "$OTHER_FORWARD" &&
    rules fw6 mangle FORWARD "$OTHER_FORWARD" &&
    rules fw4 nat POSTROUTING "$OTHER_NAT"
ok "uninstall removes only our rules"
