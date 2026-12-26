# Frequently Asked Questions

[Back to the README](../README.md)

## Do I need this?

Maybe not. Tailscale has its own way to connect local networks, called subnet routes. The [tailscale-unifi routing guide](https://github.com/SierraSoftworks/tailscale-unifi#can-i-automatically-route-traffic-from-machines-on-my-local-network-to-tailscale-endpoints) shows how to turn it on.

| | Subnet routes | This script |
| --- | --- | --- |
| Local devices can reach Tailscale devices | Yes | Yes |
| Tailscale devices can reach local devices | Yes, if your Tailscale access controls allow it | Not added |
| Address that the Tailscale device sees | The local device's own | The gateway's |
| Setup in the Tailscale admin console | Routes must be approved | None |
| Setup on the other Tailscale devices | They must accept routes, which is off by default on Linux | None |
| Blocks the networks you do not choose | No | Yes, if you limit access |
| Can set up Tailscale names in UniFi | No | Yes |

Use subnet routes if you want connections in both directions, or need to see which local device is connecting. Use this script if local devices only need to reach Tailscale, or if you want to block some networks.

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

## Does a new limit close open connections?

No. Connections that are already open stay open until they end, or until you restart the gateway. New connections from a blocked network are stopped right away.

## Does it start Tailscale again after I stop it?

No. If you stop Tailscale on the gateway, it stays off. Version 0.5.0 and older did start it again, so [update](management.md#upgrading) if you have one of those.

## Does it share my local networks with Tailscale?

No. To do that, or to reach networks shared by another gateway, see the [tailscale-unifi routing guide](https://github.com/SierraSoftworks/tailscale-unifi#can-i-automatically-route-traffic-from-machines-on-my-local-network-to-tailscale-endpoints).
