# Tailscale Names

[Back to the README](../README.md)

Without this, local devices can reach Tailscale devices by IP address but not by name. It is a UniFi DNS policy that sends your tailnet name, such as `example-name.ts.net`, to Tailscale's own DNS server at `100.100.100.100`.

First, make sure **MagicDNS** is on in the [Tailscale admin console](https://login.tailscale.com/admin/dns). Then add the policy in one of these ways.

## With the script

The installer asks about this at the start. To do it later, choose `Set up Tailscale names` in the [menu](management.md#menu), or run `tailscale-unifi-access dns`.

1. Open UniFi Network for this gateway, and select the **Integrations** icon near the bottom of the left sidebar. It is the second icon below **Settings**. On other versions it may be under **Settings > Control Plane > Integrations**.
2. Select **Create New API Key**, and copy the key right away, because UniFi shows it only once. A key from the Site Manager's own API page does not work here.
3. Paste the key when the script asks for it. Each character shows as an `x`. The script finds your tailnet name by itself.
4. Type `y` if you want to [save the key](#saving-the-key) on the gateway, or press Enter to use it only this once.
5. If you did not save the key, delete it in UniFi, unless you use it for something else.

You can also give the key up front, so the script does not ask for it:

```sh
tailscale-unifi-access dns --api-key 'paste-your-key-here'
```

Add `--save-key` to save it too.

The installer takes [the same option](install.md#options). It may leave the key in your shell history, and other programs on the gateway can see the key while the script runs. To avoid that, let the script ask for the key.

> [!NOTE]
> Your API key is only used to talk to the gateway locally, from the gateway itself. The script does not send it anywhere else, and only stores it if you choose to. The key can change your UniFi settings, so keep it private.

If your domain already has a forward policy, the script leaves it alone. DNS may pause for a second or two when the policy is added.

To remove the policy again, say yes when [`uninstall`](management.md#uninstall) asks, or delete it in UniFi.

### Saving the key

The key is not saved unless you say yes. With a saved key:

- `install`, `dns` and `uninstall` do not ask for a key again.
- `install` sets up DNS without asking, unless you add `--no-dns`.
- [`check`](management.md#check) and [`status`](management.md#status) can show if the DNS policy is still in place.

If the saved key stops working, the script shows its first and last two characters, such as `avxxxxxxxxda`, and asks for a new one.

The key is in `/data/tailscale-unifi-access/tailscale-unifi-access.key`. To forget it, delete that file:

```sh
rm /data/tailscale-unifi-access/tailscale-unifi-access.key
```

> [!WARNING]
> The key is saved as plain text. Only root can read the file, but anyone who gets root on the gateway, or a copy of the file, can use the key to change your UniFi settings.

## By hand

1. In UniFi Network, open **Settings > Policy Engine > Policy Table**.
2. Select **Create New Policy**, then **DNS**.
3. Set the type to **Forward Domain**.
4. Enter your tailnet name as the domain, and `100.100.100.100` as the DNS server.
5. Select **Add**.

> [!NOTE]
> These menu names are from UniFi Network 11.1, and other versions may differ. Devices must use the gateway as their DNS server. Blocked networks may still be able to look up the names, but they cannot connect.
