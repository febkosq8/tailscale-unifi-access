# Management

[Back to the README](../README.md)

## Install without questions

Add options after `sh -s --` to answer the questions in advance. This limits access to two networks and asks nothing:

```sh
curl -fsSL https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main/install.sh | sh -s -- --yes --allow Main,Office
```

| Option | What it does |
| --- | --- |
| `--allow all` | No limit. Every local network gets access, including guest and IoT networks |
| `--allow Main,Office` | Limits access to these networks and blocks the others. Use names, address ranges (`192.168.20.0/24`) or bridges (`br20`) |
| `--dns` | Adds the UniFi DNS policy. With `--yes`, use `--api-key` instead, because the key cannot be asked for |
| `--api-key 'paste-your-key-here'` | The [UniFi API key](dns.md#with-the-script) for DNS. Turns `--dns` on by itself |
| `--no-dns` | Leaves DNS out |
| `--yes` or `-y` | Asks nothing. Needs `--allow`, and leaves DNS out unless you add `--api-key` |

Put quotes around names with spaces, such as `--allow "Main,My Lab"`. Without `--yes`, you are only asked the questions that you did not answer. The same options work with `/data/tailscale-unifi-access/tailscale-unifi-access.sh install`.

A network name that does not exist stops the install, and nothing changes. A DNS problem does not stop it: DNS is skipped, and the output says why.

## Changing the allowed networks

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh install
```

This shows the current setup first, then asks everything again:

```text
Up to date: 0.2.0 is the latest release

=== Sanity check ===
+------------------+---------------------+-----+
| Check            | Found               | OK  |
+------------------+---------------------+-----+
| Root user        | Yes                 | Yes |
| UniFi device     | UniFi Cloud Gateway | Yes |
| UniFi OS         | 6.0.19              | Yes |
| Tailscale        | 1.92.3              | Yes |
| Tailscale status | Connected           | Yes |
| TUN mode         | On                  | Yes |
| Tailnet name     | example-name.ts.net | Yes |
+------------------+---------------------+-----+

Already installed:
  Version:   0.2.0 (this script is 0.2.0)
  State:     active
  Last run:  2026-01-31T09:30:00Z
  Allowed:   192.168.10.0/24 192.168.20.0/24
  Block now: on
```

If access is not limited, it shows `Allowed: all` and `Block now: off`. To keep things as they are, press Enter instead of `Y` at the end.

## Checking that it works

```sh
# Show the versions and test each part, with one PASS or FAIL per line
/data/tailscale-unifi-access/tailscale-unifi-access.sh check

# Show the version, state, last run and allowed networks
/data/tailscale-unifi-access/tailscale-unifi-access.sh status
```

Every command you run also says first if a newer [release](https://github.com/febkosq8/tailscale-unifi-access/releases) is available. It never updates by itself, and the timer does not contact GitHub.

## Upgrading

Run the installation command again. It downloads the latest version, then asks its questions again.

## Turning it off and on

```sh
# Remove the rules, but keep the files and your choices
/data/tailscale-unifi-access/tailscale-unifi-access.sh disable

# Put the rules back
/data/tailscale-unifi-access/tailscale-unifi-access.sh enable
```

> [!WARNING]
> If you limited access, `disable` and `uninstall` remove the block as well as the access. Other networks may then be able to reach Tailscale.

## Removing it

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh uninstall
```

This removes the rules and every file listed below. It does not remove Tailscale or the UniFi DNS policy.

## Files on the gateway

| File | Purpose |
| --- | --- |
| `/data/tailscale-unifi-access/tailscale-unifi-access.sh` | The script |
| `/data/tailscale-unifi-access/tailscale-unifi-access.conf` | The allowed networks, or `all` |
| `/data/tailscale-unifi-access/tailscale-unifi-access.status` | Version, state, last run (UTC) and allowed networks |
| `/etc/systemd/system/tailscale-unifi-access.service` | Applies the rules |
| `/etc/systemd/system/tailscale-unifi-access.timer` | Reapplies them every minute |

The status file is only a record, so editing it changes nothing. Its state is `active`, `failed` or `disabled`.
