#!/bin/sh
#
# install.sh - download ts-masq.sh to a UniFi gateway and start its setup.
#
# What it does:
#   1. Checks that this is a UniFi gateway with Tailscale installed and connected.
#   2. Downloads ts-masq.sh and checks that the download is not broken.
#   3. Runs "ts-masq.sh install", which shows the current setup, then asks about
#      the UniFi DNS policy and which networks to allow.
#
# Usage, as root on the gateway:
#   curl -fsSL <url>/install.sh | sh
#
# Running it again updates the script and lets you change the networks.

# Stop on any error (-e) and on any variable that was never set (-u).
set -eu

# Where to download from, where to save, and where to read answers from.
# The TS_MASQ_* variables are only for testing.
URL="${TS_MASQ_URL:-https://raw.githubusercontent.com/febkosq8/tailscale-unifi-access/main}"
DIR="${TS_MASQ_DIR:-/data}"
TTY="${TS_MASQ_TTY:-/dev/tty}"

# Print an error and stop.
die() { echo "install: $*" >&2; exit 1; }

# Everything is in one function that is called on the last line. If the download
# of this file is cut off, that line is missing and nothing runs.
main() {
    # Changing firewall rules and systemd files needs root.
    [ "$(id -u)" = "0" ] || die "run this as root on the gateway"

    # ubnt-device-info comes with UniFi OS, so other machines are refused.
    command -v ubnt-device-info >/dev/null 2>&1 || die "this is not a UniFi gateway"

    # The parent project must be set up first. Check each part on its own, so the
    # message says exactly what is missing.
    command -v tailscale >/dev/null 2>&1 ||
        die "Tailscale is not installed, install it first: https://github.com/SierraSoftworks/tailscale-unifi"
    tailscale status >/dev/null 2>&1 || die "Tailscale is not connected, run: tailscale up"
    # In userspace mode there is no tailscale0, and firewall rules cannot work.
    ip link show tailscale0 >/dev/null 2>&1 ||
        die "no tailscale0 interface, switch Tailscale to TUN mode first: https://github.com/SierraSoftworks/tailscale-unifi#switch-to-tun-mode"

    # Download to a temporary name, so a failed download never damages a script
    # that is already installed. The trap removes the temporary file on exit.
    new="$DIR/ts-masq.sh.new"
    trap 'rm -f "$new"' EXIT
    curl -fsSL "$URL/ts-masq.sh" -o "$new" || die "download failed, nothing changed"
    # "sh -n" reads the script without running it, to catch a broken file.
    sh -n "$new" || die "bad download, nothing changed"
    chmod 755 "$new"
    mv "$new" "$DIR/ts-masq.sh"

    # With "curl | sh", normal input is this script, not the keyboard. Read the
    # answers straight from the terminal instead.
    "$DIR/ts-masq.sh" install < "$TTY"
}

main
