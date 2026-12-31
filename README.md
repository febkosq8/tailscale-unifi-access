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

Run this as root on the gateway. It checks the gateway first, then asks what to set up. Nothing changes until you confirm.

```sh
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh
```

After that, this opens a [menu](docs/management.md#menu) to change the networks, check everything, update, turn it off or remove it:

```sh
tailscale-unifi-access
```

See the [installation guide](docs/install.md) for each step, the options to install without questions, and how to test it.

## Compatibility

This needs UniFi OS 2 or later, and a UniFi gateway where Tailscale runs in TUN mode, which means it has a `tailscale0` interface. UniFi NVR and storage devices only support Tailscale's userspace mode, so it does not work on them. See the [tailscale-unifi compatibility list](https://github.com/SierraSoftworks/tailscale-unifi#compatibility) for supported devices.

## Documentation

| Guide | What is in it |
| --- | --- |
| [Installation](docs/install.md) | Each step, all command line options, and testing |
| [Tailscale names](docs/dns.md) | Making the UniFi API key, and adding the DNS policy with the script or by hand |
| [Management](docs/management.md) | The menu, every command and when to use it, upgrading, and the files on the gateway |
| [Troubleshooting](docs/troubleshooting.md) | Fixes for common problems |
| [FAQ](docs/faq.md) | What exactly is allowed and blocked, and why it works this way |

## Disclaimer

> [!WARNING]
> This runs as root and changes the firewall of your gateway. Read the scripts before you run them, and keep a way to reach the gateway from your local network.

- This is a personal project, shared as is, with no warranty. Use it at your own risk.
- Do not rely on it as your only protection. Use Tailscale's access controls as well.
- UniFi and Tailscale updates can change how this works. Run `tailscale-unifi-access check` after each one.
- This project is not affiliated with or endorsed by Ubiquiti, Tailscale or Sierra Softworks. UniFi and Tailscale are trademarks of their owners.

## Credits

- [SierraSoftworks/tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi) and its contributors. It installs Tailscale on UniFi gateways, and the one-line installer and startup files here follow its approach.
- [Tailscale](https://tailscale.com), which this builds on.

## License

[MIT](LICENSE), the same as [tailscale-unifi](https://github.com/SierraSoftworks/tailscale-unifi/blob/main/LICENSE).
