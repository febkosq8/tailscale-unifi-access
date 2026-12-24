# Tailscale for Local Networks on UniFi OS

UniFi OS has no built-in Tailscale support. [tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi) adds [Tailscale](https://tailscale.com) to the gateway itself. This repo provides the scripts needed to share that connection with the devices behind your [UniFi Cloud Gateway](https://ui.com/cloud-gateways), so they can reach your Tailscale devices without installing the Tailscale app.

You choose which local networks (VLANs) get access. The scripts then:

- **Connect** those networks to Tailscale, by sending their traffic through the gateway's own Tailscale connection.
- **Block** every other local network from it, such as IoT and guest networks.
- **Keep it working**, with a service that puts the setup back after a reboot or a UniFi change.

This guide also covers the UniFi DNS setting that makes Tailscale device names work on your local networks.

## Prerequisites

Tailscale must already be running on the gateway. Follow the [tailscale-unifi installation guide](https://github.com/SierraSoftworks/tailscale-unifi#installation) first, and make sure Tailscale is connected. Then continue below.

## Installation

1. Run the `install.sh` script on the gateway. It stops without changing anything if the prerequisites are not met.

   ```sh
   # Install the latest version of Tailscale UniFi Access
   curl -fsSL https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main/install.sh | sh
   ```

   To set the UniFi API key for step 2 up front, use this instead. Replace `paste-your-key-here` with your key, and keep the quotes:

   ```sh
   export UNIFI_API_KEY='paste-your-key-here'
   curl -fsSL https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main/install.sh | sh
   ```

2. Type `y` if you also want the script to [forward your Tailscale domain](#forward-your-tailscale-domain) in UniFi, so devices can use Tailscale names. This needs a UniFi API key, from the `UNIFI_API_KEY` variable or pasted when asked. It is tested right away. If the key does not work, DNS is skipped and the install carries on.
3. Type the numbers of the networks to allow, check the summary, then type `Y` to confirm.

   ```text
   Not installed yet.

   Tailscale names (like my-device.example-name.ts.net) need a UniFi DNS policy.
   Add it too, using a UniFi API key? (y/N): y
   UNIFI_API_KEY is not set, so paste a key here.
   You can make one in UniFi Network > Integrations. It is only used on this gateway.
   API key (not shown or saved, Enter to skip):
   PASS API key works

   Local networks:
   +---+--------+-----------------+--------+
   | # | Name   | Network         | Bridge |
   +---+--------+-----------------+--------+
   | 1 | Main   | 192.168.10.0/24 | br0    |
   | 2 | Office | 192.168.20.0/24 | br20   |
   | 3 | IoT    | 192.168.30.0/24 | br30   |
   +---+--------+-----------------+--------+
   Numbers to allow, with spaces between (for example 1 2): 1 2

   Your choice:
   +---+--------+-----------------+----------------+
   | # | Name   | Network         | Tailnet access |
   +---+--------+-----------------+----------------+
   | 1 | Main   | 192.168.10.0/24 | Allowed        |
   | 2 | Office | 192.168.20.0/24 | Allowed        |
   | 3 | IoT    | 192.168.30.0/24 | Blocked        |
   +---+--------+-----------------+----------------+
   Type Y to confirm: Y
   ```

4. Confirm that every line of the check at the end says `PASS`.
5. [Test it](#test-it) from an allowed network and from a blocked one.

### Forward your Tailscale domain

Without this, local devices can reach Tailscale devices by IP address but not by name. It is a UniFi DNS policy that sends your tailnet name, such as `example-name.ts.net`, to Tailscale's own DNS server at `100.100.100.100`.

First, make sure **MagicDNS** is on in the [Tailscale admin console](https://login.tailscale.com/admin/dns). Then add the policy in one of these ways.

**With the script.** The installer asks about this at the start. To do it later, run `/data/ts-masq.sh dns`.

1. In UniFi Network, open **Integrations** and create an API key.
2. Paste the key when the script asks for it. The script finds your tailnet name by itself.
3. Delete the key in UniFi afterwards, unless you use it for something else.

If the `UNIFI_API_KEY` variable is set, the script uses that key instead of asking for one. The second command in [Installation](#installation) shows how to set it. It stays set until you log out or run `unset UNIFI_API_KEY`, and the key may stay in your shell history. To avoid that, let the script ask for the key, or delete the key in UniFi afterwards.

> [!NOTE]
> Your API key is only used to talk to the gateway locally, from the gateway itself. The script does not send it anywhere else or store it, and hides it if you paste it when asked. The key can change your UniFi settings, so keep it private.

If your domain already has a forward policy, the script leaves it alone. DNS may pause for a second or two when the policy is added.

**By hand.**

1. In UniFi Network, open **Settings > Policy Engine > Policy Table**.
2. Select **Create New Policy**, then **DNS**.
3. Set the type to **Forward Domain**.
4. Enter your tailnet name as the domain, and `100.100.100.100` as the DNS server.
5. Select **Add**.

> [!NOTE]
> These menu names are from UniFi Network 11.1, and other versions may differ. Devices must use the gateway as their DNS server. Blocked networks may still be able to look up the names, but they cannot connect.

### Test it

From a device on an **allowed** network, without the Tailscale app running:

```sh
nslookup my-device.example-name.ts.net
ping my-device.example-name.ts.net
```

The lookup should return a `100.x.y.z` address, and the ping should get replies. From a device on a **blocked** network, the ping should fail.

## Compatibility

This needs a UniFi gateway where Tailscale runs in TUN mode, which means it has a `tailscale0` interface. UniFi NVR and storage devices only support Tailscale's userspace mode, so it does not work on them. See the [tailscale-unifi compatibility list](https://github.com/SierraSoftworks/tailscale-unifi#compatibility) for supported devices.

## Management

### Changing the allowed networks

```sh
/data/ts-masq.sh install
```

This shows the current setup first, then asks for the full list again:

```text
Already installed:
  Version:   0.1.0 (this script is 0.1.0)
  State:     active
  Last run:  2026-01-31T09:30:00Z
  Allowed:   192.168.10.0/24 192.168.20.0/24
  Block now: on
```

To keep things as they are, press Enter without typing any numbers.

### Checking that it works

```sh
# Test each part, with one PASS or FAIL per line
/data/ts-masq.sh check

# Show the version, state, last run and allowed networks
/data/ts-masq.sh status
```

### Upgrading

Run the installation command again. It downloads the latest version, then asks for your networks.

### Turning it off and on

```sh
# Remove the rules, but keep the files and your saved networks
/data/ts-masq.sh disable

# Put the rules back
/data/ts-masq.sh enable
```

> [!WARNING]
> `disable` and `uninstall` remove the block as well as the access. Other networks may then be able to reach Tailscale.

### Removing it

```sh
/data/ts-masq.sh uninstall
```

This removes the rules and every file listed below. It does not remove Tailscale or the UniFi DNS policy.

### Files on the gateway

| File | Purpose |
| --- | --- |
| `/data/ts-masq.sh` | The script |
| `/data/ts-masq.conf` | The allowed networks |
| `/data/ts-masq.status` | Version, state, last run (UTC) and allowed networks |
| `/etc/systemd/system/ts-masq.service` | Applies the rules |
| `/etc/systemd/system/ts-masq.timer` | Reapplies them every minute |

The status file is only a record, so editing it changes nothing. Its state is `active`, `failed` or `disabled`.

## Troubleshooting

### A check says FAIL

Run `/data/ts-masq.sh enable`, then run `check` again. If it still fails, look at the recent runs:

```sh
journalctl -u ts-masq.service -n 10 --no-pager
```

### It stopped working after a UniFi OS update

An update can remove the service and timer. Run `check`, and run `enable` if anything fails.

### A network shows as `Network #2` instead of its name

The names come from UniFi's DHCP settings, so a network without DHCP gets a number instead. Use its address range to recognize it. Everything else works the same.

### A new network cannot reach Tailscale

New networks are blocked until you allow them. Run `install` again. Do the same if you change the address range of an allowed network.

## Frequently Asked Questions

### Why not use a UniFi firewall policy?

Tailscale's own firewall rules can run before UniFi's, so a UniFi policy may not stop a local network from reaching Tailscale. This script adds its own block.

### What exactly is allowed and blocked?

| From | To | Result |
| --- | --- | --- |
| Allowed network | Tailscale | Allowed, using the gateway's Tailscale address |
| Any other local network | Tailscale | New connections blocked |
| Any local network, over IPv6 | Tailscale | New connections blocked |
| Tailscale | Local networks | Not changed, and replies always pass |

### Does it block devices that run the Tailscale app?

No. They connect to Tailscale by themselves, not through the gateway's connection. Use Tailscale's access controls for those. The gateway itself is not blocked either.

### Is the block always on?

Almost. The rules come back after a reboot, and a timer puts them back every 60 seconds. If UniFi clears them, the block can be missing for up to about a minute.

### Does it share my local networks with Tailscale?

No. To do that, or to reach networks shared by another gateway, see the [tailscale-unifi routing guide](https://github.com/SierraSoftworks/tailscale-unifi#can-i-automatically-route-traffic-from-machines-on-my-local-network-to-tailscale-endpoints).

## Disclaimer

- This is a personal project, shared as is, with no warranty. Use it at your own risk.
- It runs as root and changes firewall rules on your gateway. Read the scripts before you run them, and keep a way to reach the gateway from your local network.
- Do not rely on it as your only protection. Use Tailscale's access controls as well.
- UniFi and Tailscale updates can change how this works. Run `check` after each one.
- This project is not affiliated with or endorsed by Ubiquiti, Tailscale or Sierra Softworks. UniFi and Tailscale are trademarks of their owners.

## Credits

- [SierraSoftworks/tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi) and its contributors. It installs Tailscale on UniFi gateways, and the one-line installer and startup files here follow its approach.
- [Tailscale](https://tailscale.com), which this builds on.

## License

[MIT](LICENSE), the same as [tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi/blob/main/LICENSE).
