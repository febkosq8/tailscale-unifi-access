# Frequently Asked Questions

[Back to the README](../README.md)

## Why not use a UniFi firewall policy?

Tailscale's own firewall rules can run before UniFi's, so a UniFi policy may not stop a local network from reaching Tailscale. If you limit access, this script adds its own block.

## What exactly is allowed and blocked?

| From | To | Result |
| --- | --- | --- |
| Allowed network | Tailscale | Allowed, using the gateway's Tailscale address |
| Any other local network | Tailscale | New connections blocked |
| Any local network, over IPv6 | Tailscale | New connections blocked |
| Tailscale | Local networks | Not changed, and replies always pass |

This is with access limited. Without a limit, every local network counts as allowed and nothing is blocked. Only IPv4 is set up for access.

## Does it block devices that run the Tailscale app?

No. They connect to Tailscale by themselves, not through the gateway's connection. Use Tailscale's access controls for those. The gateway itself is not blocked either.

## Is the block always on?

Only if you limit access, and then almost. The rules come back after a reboot, and a timer puts them back every 60 seconds. If UniFi clears them, the block can be missing for up to about a minute.

## Does it share my local networks with Tailscale?

No. To do that, or to reach networks shared by another gateway, see the [tailscale-unifi routing guide](https://github.com/SierraSoftworks/tailscale-unifi#can-i-automatically-route-traffic-from-machines-on-my-local-network-to-tailscale-endpoints).
