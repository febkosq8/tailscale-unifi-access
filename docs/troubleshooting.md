# Troubleshooting

[Back to the README](../README.md)

## A check says FAIL

Run `/data/tailscale-unifi-access/tailscale-unifi-access.sh enable`, then run `check` again. If it still fails, look at the recent runs:

```sh
journalctl -u tailscale-unifi-access.service -n 10 --no-pager
```

To see the exact test behind each row, run `check --verbose`. The `[DEBUG]` lines never show your API key, but they do show your network ranges and tailnet name, so check them before you share them.

## It stopped working after a UniFi OS update

An update can remove the service and timer. Run `check`, and run `enable` if anything fails.

## A network shows as `Network #2` instead of its name

The names come from UniFi's DHCP settings, so a network without DHCP gets a number instead. Use its address range to recognize it. Everything else works the same.

## A new network cannot reach Tailscale

If you limited access, new networks are blocked until you allow them. Run `install` again. Do the same if you change the address range of an allowed network.

If you did not limit access, a new network gets access within about a minute.
