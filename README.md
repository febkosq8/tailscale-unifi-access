# Tailscale for Local Networks on UniFi OS

UniFi OS has no built-in Tailscale support. [tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi) adds [Tailscale](https://tailscale.com) to the gateway itself. This repo provides the scripts needed to share that connection with the devices behind your [UniFi Cloud Gateway](https://ui.com/cloud-gateways), so they can reach your Tailscale devices without installing the Tailscale app.

The scripts:

- **Connect** your local networks (VLANs) to Tailscale, by sending their traffic through the gateway's own Tailscale connection.
- **Limit** it to the networks you choose, if you want. All others are then blocked, such as IoT and guest networks.
- **Keep it working**, with a service that puts the setup back after a reboot or a UniFi change.

It can also add the UniFi DNS policy that makes [Tailscale names](docs/dns.md) work on your local networks.

## Prerequisites

Tailscale must already be running on the gateway. Follow the [tailscale-unifi installation guide](https://github.com/SierraSoftworks/tailscale-unifi#installation) first, and make sure Tailscale is connected. Then continue below.

## Installation

1. Run the `install.sh` script on the gateway. It stops if this is not a UniFi gateway or you are not root.

   ```sh
   # Install the latest version of Tailscale UniFi Access
   curl -fsSL https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main/install.sh | sh
   ```

   To add [Tailscale names](docs/dns.md) too, without being asked about it in step 3, use this instead. Replace `paste-your-key-here` with your key, and keep the quotes:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main/install.sh | sh -s -- --api-key 'paste-your-key-here'
   ```

2. Look at the **Sanity check** section. If a row says `No`, the install stops, says how to fix it, and changes nothing. Only the tailnet name is optional, because it is just for DNS.
3. Type `y` if you also want the script to [forward your Tailscale domain](docs/dns.md) in UniFi, so devices can use Tailscale names. This needs a UniFi API key, from the [`--api-key` option](docs/management.md#install-without-questions) or pasted when asked. It is tested right away. If the key does not work, DNS is skipped and the install carries on.
4. Choose who gets access, check the summary, then type `Y` to confirm.
   - **Everyone:** press Enter. Every local network can reach Tailscale, including guest and IoT networks.
   - **Specific networks:** type `y`, then answer `y` or `n` for each network. The others are blocked.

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

   Not installed yet.

   === Options ===
   For names like my-device.example-name.ts.net to work, UniFi needs a DNS policy.
   Add it too, using a UniFi API key? (y/N): y
   No API key was given, so paste a key here.
   To make one: UniFi Network > Integrations (icon at the bottom left)
     > Create New API Key. It is only used on this gateway.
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
   All of them can use Tailscale, guest and IoT networks too, unless you limit it.
   Limit Tailscale to specific UniFi networks? (y/N): y
     Allow Main (192.168.10.0/24)? (y/N): y
     Allow Office (192.168.20.0/24)? (y/N): y
     Allow IoT (192.168.30.0/24)? (y/N): n

   Your choice:
   +---+--------+-----------------+----------------+
   | # | Name   | Network         | Tailnet access |
   +---+--------+-----------------+----------------+
   | 1 | Main   | 192.168.10.0/24 | Allowed        |
   | 2 | Office | 192.168.20.0/24 | Allowed        |
   | 3 | IoT    | 192.168.30.0/24 | Blocked        |
   +---+--------+-----------------+----------------+
   Networks you add later are blocked until you allow them.
   Type Y to confirm: Y

   === Apply ===
   PASS choice saved
   PASS rules and timer turned on
   PASS DNS policy added: example-name.ts.net -> 100.100.100.100

   === Output ===
   version=0.2.0
   state=active
   last_run=2026-01-31T09:30:00Z
   allowed_networks=192.168.10.0/24 192.168.20.0/24
   PASS last run worked
   PASS status file matches this version
   PASS Tailscale is up
   PASS timer is running
   PASS NAT is on
   PASS block is on
   PASS IPv6 block is on
   PASS 192.168.10.0/24 is allowed
   PASS 192.168.20.0/24 is allowed

   Done. All checks passed.
   ```

5. Confirm that the **Output** section ends with `Done. All checks passed.`
6. [Test it](#test-it) from an allowed network, and from a blocked one if you limited access.

> [!NOTE]
> Your API key is only used to talk to the gateway locally, from the gateway itself. The script does not send it anywhere else or store it. See [how to make a key](docs/dns.md#with-the-script).

### Test it

From a device on an **allowed** network, without the Tailscale app running:

```sh
nslookup my-device.example-name.ts.net
ping my-device.example-name.ts.net
```

The lookup should return a `100.x.y.z` address, and the ping should get replies. If you limited access, the ping should fail from a device on a **blocked** network.

## Compatibility

This needs UniFi OS 2 or later, and a UniFi gateway where Tailscale runs in TUN mode, which means it has a `tailscale0` interface. UniFi NVR and storage devices only support Tailscale's userspace mode, so it does not work on them. See the [tailscale-unifi compatibility list](https://github.com/SierraSoftworks/tailscale-unifi#compatibility) for supported devices.

## Documentation

| Guide | What is in it |
| --- | --- |
| [Tailscale names](docs/dns.md) | Making the UniFi API key, and adding the DNS policy with the script or by hand |
| [Management](docs/management.md) | Installing without questions, changing networks, checking, upgrading, turning it off and removing it |
| [Troubleshooting](docs/troubleshooting.md) | Fixes for common problems |
| [FAQ](docs/faq.md) | What exactly is allowed and blocked, and why it works this way |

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
