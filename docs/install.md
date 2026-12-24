# Installation

[Back to the README](../README.md)

Run these commands as root on the gateway, for example over SSH. Tailscale must [already be running](../README.md#prerequisites) there.

## Install with questions

```sh
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh
```

1. Look at the **Sanity check** section. If a row says `No`, the install stops, says how to fix it, and changes nothing. Only the tailnet name is optional, because it is just for DNS.
2. Type `y` if you also want [Tailscale names](dns.md), such as `my-device.example-name.ts.net`. This needs a [UniFi API key](dns.md#with-the-script), which is tested right away and only [saved](dns.md#saving-the-key) if you say yes. If the key does not work, DNS is skipped and the install carries on.
3. Choose who gets access, check the summary, then type `Y` to confirm.
   - **Everyone:** press Enter. Every local network can reach Tailscale, including guest and IoT networks.
   - **Specific networks:** type `y`, then answer `y` or `n` for each network. The others are blocked.
4. Confirm that the **Output** section ends with `Done. All checks passed.`
5. [Test it](#test-it) from an allowed network, and from a blocked one if you limited access.

If you stop a first install before the final `Y`, the downloaded script is removed again.

## Install with options

Add options after `sh -s --` to answer the questions in advance:

```sh
# Give every local network access, and ask nothing
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --yes --allow all

# Give only two networks access, block the others, and ask nothing
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --yes --allow Main,Office

# The same, and add Tailscale names too
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --yes --allow Main,Office --api-key 'paste-your-key-here'

# Add Tailscale names, but still ask about the networks
curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --api-key 'paste-your-key-here'
```

### Options

| Option | What it does |
| --- | --- |
| `--allow all` | No limit. Every local network gets access, including guest and IoT networks |
| `--allow Main,Office` | Limits access to these networks and blocks the others. Use names, address ranges (`192.168.20.0/24`) or bridges (`br20`) |
| `--dns` | Adds the UniFi DNS policy. With `--yes`, this needs `--api-key` or a saved key, because the key cannot be asked for |
| `--api-key 'paste-your-key-here'` | The [UniFi API key](dns.md#with-the-script) for DNS. Turns `--dns` on by itself |
| `--save-key` | [Saves the API key](dns.md#saving-the-key) on the gateway once it works, so later runs do not ask for it |
| `--no-dns` | Leaves DNS out |
| `--yes` or `-y` | Asks nothing. Needs `--allow`, and leaves DNS out unless there is an `--api-key` or a saved key |
| `--verbose` or `-v` | Also shows `[DEBUG]` lines with what the script runs and finds. Works with every [command](management.md) too |

Put quotes around names with spaces, such as `--allow "Main,My Lab"`. Without `--yes`, you are only asked the questions that you did not answer. The same options work with `/data/tailscale-unifi-access/tailscale-unifi-access.sh install`.

A network name that does not exist stops the install, and nothing changes. A DNS problem does not stop it: DNS is skipped, and the output says why.

> [!NOTE]
> Your API key is only used to talk to the gateway locally, from the gateway itself. The script does not send it anywhere else, and only stores it if you choose to. With `--api-key`, it may stay in your shell history, and other programs on the gateway can see it while the script runs. If you did not save the key, delete it in UniFi afterwards, unless you use it for something else.

## Test it

From a device on an **allowed** network, without the Tailscale app running:

```sh
nslookup my-device.example-name.ts.net
ping my-device.example-name.ts.net
```

The lookup should return a `100.x.y.z` address, and the ping should get replies. If you limited access, the ping should fail from a device on a **blocked** network.
