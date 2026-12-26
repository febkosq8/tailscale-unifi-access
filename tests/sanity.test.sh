#!/usr/bin/env bash
# The sanity checks: a gateway that is not ready is refused, and nothing changes.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# --- Before anything is installed ------------------------------------------

# A first install that stops must leave nothing behind.
leaves_nothing() {
    installer "$@"
    stopped && shows "nothing changed" && no_files && no_rules
}
echo 1 > "$T/ts"
leaves_nothing --yes --allow all
ok "a stopped first install leaves nothing: Tailscale is not connected"
echo 0 > "$T/ts"
echo 1.12.33 > "$T/os"
leaves_nothing --yes --allow all
ok "a stopped first install leaves nothing: UniFi OS is too old"
echo 6.0.19.31415 > "$T/os"
leaves_nothing
ok "a stopped first install leaves nothing: no answers"
TS_ACCESS_URL=file:///nope leaves_nothing --yes --allow all
ok "a stopped first install leaves nothing: failed download"

# --- With a working install ------------------------------------------------

install_limited
section "Sanity check" > "$T/sanity"
cp "$T/sanity" "$T/out"
has "Root user" Yes Yes && has "UniFi device" "Fake Gateway" Yes && has "UniFi OS" 6.0.19 Yes && has Tailscale 1.92.3 Yes &&
    has "Tailscale status" Connected Yes && has "TUN mode" On Yes && has "Tailnet name" example-name.ts.net Yes
ok "every check has its own row"

# Try install.sh, install and check. All three must agree, and show this row.
#   refused "Row" "Found" "OK"    accepted "Row" "Found" "OK"
three() {
    want="$1"
    shift
    for try in "installer --yes --allow Main,Office" "run install --yes --allow Main,Office" "run check"; do
        $try
        "$want" && has "$@" || return 1
    done
    same
}
refused() { three stopped "$@"; }
accepted() { three worked "$@"; }

echo 1.12.33 > "$T/os"
refused "UniFi OS" 1.12.33 "No, needs 2 or later"
ok "UniFi OS 1 is refused"
echo v10.1.2 > "$T/os"
accepted "UniFi OS" 10.1.2 Yes
ok "UniFi OS 10 is accepted"
echo odd > "$T/os"
accepted "UniFi OS" "Not found" Unknown
ok "an unknown UniFi OS is accepted"
echo 6.0.19.31415 > "$T/os"

echo 1 > "$T/ts"
refused "Tailscale status" "Not connected" No && run check && shows "run: tailscale up"
ok "Tailscale that is not connected is refused"
echo 0 > "$T/ts"

# Exit code 127 means "command not found". Without a fake, a real Tailscale on this
# computer would run instead.
replace tailscale 'exit 127'
refused Tailscale "Not installed" No && run check && shows "Install Tailscale first" && ! shows "run: tailscale up"
ok "a missing Tailscale is refused, with only the first fix"
restore tailscale

# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '[ "$1" != link ] || exit 1; exec "$REAL" "$@"'
refused "TUN mode" Off No && run install --yes --allow all && shows "Switch to TUN mode first"
ok "another mode than TUN is refused"
restore ip

echo '{}' > "$T/ts.json"
accepted "Tailnet name" "Not found" "No, DNS is skipped"
ok "a missing tailnet name does not stop it"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$T/ts.json"

echo 501 > "$T/uid"
run install --yes --allow all
stopped && has "Root user" No No && shows "Run this as root" && same && installer --yes --allow all && stopped && shows "[ERROR] run this as root" && same
ok "a normal user is refused"
echo 0 > "$T/uid"

mv "$T/bin/ubnt-device-info" "$T/real/"
run install --yes --allow all
stopped && has "UniFi device" "Not found" No && same && installer --yes --allow all && stopped && shows "[ERROR] this is not a UniFi gateway" && same
ok "another machine is refused"
restore ubnt-device-info
