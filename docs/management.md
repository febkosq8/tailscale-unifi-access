# Management

[Back to the README](../README.md)

Run every command as root on the gateway.

| I want to | Command |
| --- | --- |
| [See if it works](#check) | `check` |
| [See the version and allowed networks](#status) | `status` |
| [Change which networks have access](#install) | `install` |
| [Add Tailscale names later](#dns) | `dns` |
| [Turn it off for a while](#disable) | `disable` |
| [Turn it back on](#enable) | `enable` |
| [Put the rules back right now](#apply) | `apply` |
| [Get the latest version](#upgrading) | The installer |
| [Remove it](#uninstall) | `uninstall` |

Commands that change something end with a table of each task and its status, such as `Done` or `Failed`. If you stop one with Ctrl-C, the table shows how far it got. While they work, a bar on the last line of the terminal shows the current part and the time so far. Its clock moves when something new is printed or you press a key.

Each message starts with the time in UTC, and then what kind it is:

| Kind | Meaning |
| --- | --- |
| `[INFO]` | Good to know |
| `[SUCCESS]` | It worked |
| `[WARN]` | It goes on, but read this |
| `[ERROR]` | Something went wrong |
| `[RUN]` | A change to the gateway, shown before it is made |
| `[DEBUG]` | What the script runs and finds, only with `--verbose` or `-v` |

What you need to do yourself is in a block between two lines of `=`, with any command to copy on its own line. The last line says how long it took.

A terminal shows this in color. To turn off the colors and the bar, set `NO_COLOR=1`:

```sh
NO_COLOR=1 /data/tailscale-unifi-access/tailscale-unifi-access.sh check
```

To see all commands and options, use `--help` or `-h`:

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh --help
```

Every command first says if a newer [release](https://github.com/febkosq8/tailscale-unifi-access/releases) is available. If there is one, the command to get it is at the end. It never updates by itself. "Could not check for a newer version" means that GitHub could not be reached, and the command still runs.

## Check

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh check
```

**Use it** after an install, a UniFi or Tailscale update, or when something does not work. It changes nothing.

It shows the sanity checks, the last run, and then a table with one row per test.

- **All rows say `PASS`:** the setup is in place. To be sure that traffic gets through, [test it from a device](install.md#test-it).
- **A row says `FAIL`:** see [Troubleshooting](troubleshooting.md#a-check-says-fail).
- **The `DNS policy` row says `Not checked`:** UniFi only shows its policies with an API key, and there is no [saved key](dns.md#saving-the-key) that works. Everything else is still checked.
- **It is turned off with `disable`:** several rows say `FAIL`, which is normal.

## Status

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh status
```

**Use it** for a quick look at the record of the last run. It changes nothing, and only the DNS policy is looked up live, so use `check` to see if it really works.

A terminal shows a table. In a pipe or a file, it is one `name=value` line for each, so other programs can read it:

| Name | Meaning |
| --- | --- |
| `version` | The script version that ran last |
| `state` | `active`, `failed` or `disabled` |
| `last_run` | When it last ran, in UTC. While it is on, this is about a minute ago at most |
| `allowed_networks` | The allowed networks, or `all` |
| `dns_policy` | `on`, `missing`, `turned_off` or `other_server`. It is `not_checked` without a [saved key](dns.md#saving-the-key) that works |

## Install

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh install
```

**Use it** to change which networks have access, or to go from everyone to specific networks and back.

It shows the current setup first, then asks which networks may use Tailscale. The networks you have now are ticked already, so press Enter to keep them. Or change the ticks first, as in the [installation guide](install.md#install-with-questions). If you type numbers instead, include the networks that keep their access.

- **To change nothing after all:** press Enter instead of `y` at the end. The old networks stay.
- **To skip the questions:** add the same [options](install.md#options) as for the installer, such as `install --yes --allow Main,Office`.
- **You added a network in UniFi:** if you limited access, it is blocked until you run `install` and allow it. Without a limit, it gets access by itself within about a minute.
- **You changed a network's address range:** if you limited access, run `install` and choose again, because the old range is the one that was saved. `check` fails until you do.
- **You took access away from a network:** connections that are already open [stay open](faq.md#does-a-new-limit-close-open-connections) for now.

## DNS

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh dns
```

**Use it** to add [Tailscale names](dns.md) if you skipped them during the install. It uses the [saved key](dns.md#saving-the-key), takes one with `--api-key`, or asks for one. It does not change who has access.

- **The policy is already there:** it says so and changes nothing.
- **Your domain is forwarded to another server:** it leaves that policy alone and shows the steps to do it by hand.
- **The key does not work:** it asks for another one. If you press Enter, or used `--api-key`, nothing changes and it shows the steps to do it by hand.

## Disable

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh disable
```

**Use it** to turn everything off for a while, for example to see if this script causes a problem. It stops the timer and removes the rules. It stays off after a reboot, and your choices are kept.

> [!WARNING]
> If you limited access, `disable` and `uninstall` remove the block as well as the access. Other networks may then be able to reach Tailscale. Both commands warn about this.

## Enable

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh enable
```

**Use it** to turn it back on after `disable`, with the same networks as before. It is also safe to run when it is already on, and is the first thing to try when a check fails.

It asks nothing. If it says `no networks saved`, run `install` instead.

## Apply

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh apply
```

**Use it** if UniFi cleared the rules and you do not want to wait for the timer. You rarely need it, because the timer does the same every minute.

After `disable`, use `enable` instead. `apply` would only put the rules back until the next reboot or UniFi change.

## Upgrading

```sh
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --yes
```

This downloads the latest [release](https://github.com/febkosq8/tailscale-unifi-access/releases), keeps the networks you chose before, and asks nothing. Your networks keep working during the update.

- **To choose other networks too:** leave out `-s -- --yes`, and the script asks its questions.
- **It stops with `not on this gateway any more`:** a saved address range is gone. Add `--allow` with the networks you want.
- **If you stop before the final `y`:** the new version stays, and your networks are not changed.

> [!IMPORTANT]
> Up to version 0.5.0, the timer started Tailscale again within about two minutes after you stopped it. Update to 0.6.0 or later, and Tailscale stays off when you stop it.

## Uninstall

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh uninstall
```

**Use it** to remove this for good. It stops the timer, and removes the rules and every file listed below. The script itself is one of them, so no command works after this. To use it again, run the [installation command](install.md).

It first asks if you want to remove the UniFi DNS policy for [Tailscale names](dns.md) too. This needs a UniFi API key again, unless you [saved](dns.md#saving-the-key) it.

- **You press Enter:** the DNS policy stays.
- **You type `y`, and the key works:** the policy for your tailnet name is removed, even if you made it by hand. A policy that points to another DNS server is left alone.
- **The key does not work:** it asks for another one. If you press Enter, or used `--api-key`, the DNS policy stays and the uninstall goes on.

Then it asks one last time if you want to remove everything. Only `y` goes on. Enter stops it, and nothing is removed.

To answer in advance:

```sh
# Remove the DNS policy too, and ask nothing
/data/tailscale-unifi-access/tailscale-unifi-access.sh uninstall --yes --api-key 'paste-your-key-here'

# Leave the DNS policy, and ask nothing
/data/tailscale-unifi-access/tailscale-unifi-access.sh uninstall --yes
```

With `--api-key` but without `--yes`, it still asks the last question.

It removes a saved API key from the gateway, but the key keeps working until you delete it in UniFi. It does not remove Tailscale. The warning under [disable](#disable) applies here too.

## Files on the gateway

| File | Purpose |
| --- | --- |
| `/data/tailscale-unifi-access/tailscale-unifi-access.sh` | The script |
| `/data/tailscale-unifi-access/tailscale-unifi-access.conf` | The allowed networks, or `all` |
| `/data/tailscale-unifi-access/tailscale-unifi-access.status` | Version, state, last run (UTC) and allowed networks |
| `/data/tailscale-unifi-access/tailscale-unifi-access.key` | The UniFi API key, only if you [saved](dns.md#saving-the-key) it |
| `/etc/systemd/system/tailscale-unifi-access.service` | Applies the rules |
| `/etc/systemd/system/tailscale-unifi-access.timer` | Reapplies them every minute |

The status file is only a record, so editing it changes nothing. Its state is `active`, `failed` or `disabled`.
