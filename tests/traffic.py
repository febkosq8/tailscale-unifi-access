# Send a pretend packet from each local network through the saved firewall rules,
# and print what happens to it:
#   192.168.10.0/24 new=pass nat=yes reply=pass
#     new    a new connection to a Tailscale device: pass or block
#     nat    whether it gets the gateway's own Tailscale address
#     reply  a reply to a connection that a Tailscale device opened: pass or block
import ipaddress
import json
import sys

with open(sys.argv[1]) as file:
    tables = json.load(file)


def walk(table, chain, source, new):
    """Follow the rules of a chain, and return what decides about this packet."""
    for rule in tables[table][chain]:
        words = rule.split()
        target = words[words.index("-j") + 1]
        if "-s" in words and source not in ipaddress.ip_network(words[words.index("-s") + 1]):
            continue
        if "--ctstate" in words and new:
            continue
        if target == "RETURN":
            return None
        if target in ("DROP", "MASQUERADE"):
            return target
        result = walk(table, target, source, new)
        if result:
            return result
    return None


for number in (10, 20, 30, 40, 50, 60):
    source = ipaddress.ip_address(f"192.168.{number}.77")
    new = "block" if walk("mangle", "FORWARD", source, True) == "DROP" else "pass"
    nat = "yes" if walk("nat", "POSTROUTING", source, True) == "MASQUERADE" else "no"
    reply = "block" if walk("mangle", "FORWARD", source, False) == "DROP" else "pass"
    print(f"192.168.{number}.0/24 new={new} nat={nat} reply={reply}")
