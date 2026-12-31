# Troubleshooting

[Back to the README](../README.md)

## The download failed

- **`download failed`:** the gateway could not get the file from GitHub. Check that the gateway has internet and can look up `github.com`, then run the command again.
- **`the download is not complete` or `bad download`:** the file was damaged on the way. Run the command again.

If it was installed before, the old version and your networks are not changed.

## This gateway is not ready

The **Sanity check** table has a row that says `No`. The `[INFO]` line below the table says how to fix the first problem. Fix it, then run the same command again.

## A check says FAIL

- **`Local networks found`:** wait a minute, then run `tailscale-unifi-access check` again. After a restart, the networks may not be up yet.
- **Only `is a network here`:** the address range of that network changed, or the network is gone. Run `tailscale-unifi-access install` and choose the networks again.

For any other row, run `tailscale-unifi-access enable`, then run `tailscale-unifi-access check` again. The [menu](management.md#menu) has both too, as `Turn on` when it is not on, and `Check everything`. If it still fails, look at the recent runs:

```sh
journalctl -u tailscale-unifi-access.service -n 10 --no-pager
```

To see the exact test behind each row, run `tailscale-unifi-access check --verbose`. The `[DEBUG]` lines never show your API key, but they do show your network ranges and tailnet name, so check them before you share them.

## It stopped working after a UniFi OS update

An update can remove the service, the timer and the short command. Run `tailscale-unifi-access check`, and run `tailscale-unifi-access enable` if anything fails.

If `tailscale-unifi-access` is not found, run `enable` once with the [full path](management.md#management). That makes the short command again.

## A network shows as `Network #2` instead of its name

Without a UniFi API key, the names come from UniFi's DHCP settings, so a network without DHCP gets a number instead. Use its address range to recognize it. Everything else works the same.

To see every name, run the install with an [API key](dns.md#with-the-script), or [save](dns.md#saving-the-key) one. If the key does not work, or UniFi does not list its networks, the install says so and uses the DHCP names.

## A new network cannot reach Tailscale

If you limited access, new networks are blocked until you allow them. Run `tailscale-unifi-access install`, or choose `Change networks` in the [menu](management.md#menu). Do the same if you change the address range of an allowed network.

If you did not limit access, a new network gets access within about a minute.
