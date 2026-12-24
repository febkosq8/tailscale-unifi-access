# Tailscale Names

[Back to the README](../README.md)

Without this, local devices can reach Tailscale devices by IP address but not by name. It is a UniFi DNS policy that sends your tailnet name, such as `example-name.ts.net`, to Tailscale's own DNS server at `100.100.100.100`.

First, make sure **MagicDNS** is on in the [Tailscale admin console](https://login.tailscale.com/admin/dns). Then add the policy in one of these ways.

## With the script

The installer asks about this at the start. To do it later, run `/data/tailscale-unifi-access/tailscale-unifi-access.sh dns`.

1. Open UniFi Network for this gateway, and select the **Integrations** icon near the bottom of the left sidebar. It is the second icon below **Settings**. On other versions it may be under **Settings > Control Plane > Integrations**.
2. Select **Create New API Key**, and copy the key right away, because UniFi shows it only once. A key from the Site Manager's own API page does not work here.
3. Paste the key when the script asks for it. The script finds your tailnet name by itself.
4. Delete the key in UniFi afterwards, unless you use it for something else.

You can also give the key up front, so the script does not ask for it:

```sh
/data/tailscale-unifi-access/tailscale-unifi-access.sh dns --api-key 'paste-your-key-here'
```

The installer takes [the same option](install.md#options). It may leave the key in your shell history, and other programs on the gateway can see the key while the script runs. To avoid that, let the script ask for the key, or delete the key in UniFi afterwards.

> [!NOTE]
> Your API key is only used to talk to the gateway locally, from the gateway itself. The script does not send it anywhere else or store it, and hides it if you paste it when asked. The key can change your UniFi settings, so keep it private.

If your domain already has a forward policy, the script leaves it alone. DNS may pause for a second or two when the policy is added.

To remove the policy again, say yes when [`uninstall`](management.md#uninstall) asks, or delete it in UniFi.

## By hand

1. In UniFi Network, open **Settings > Policy Engine > Policy Table**.
2. Select **Create New Policy**, then **DNS**.
3. Set the type to **Forward Domain**.
4. Enter your tailnet name as the domain, and `100.100.100.100` as the DNS server.
5. Select **Add**.

> [!NOTE]
> These menu names are from UniFi Network 11.1, and other versions may differ. Devices must use the gateway as their DNS server. Blocked networks may still be able to look up the names, but they cannot connect.
