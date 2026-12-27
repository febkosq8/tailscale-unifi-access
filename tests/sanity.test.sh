#!/usr/bin/env bash
# The sanity checks: a gateway that is not ready is refused, and nothing changes.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# --- Before anything is installed ------------------------------------------

# A first install that stops must leave nothing behind.
check_nothing_left() {
    check "it stops" stopped
    check "it says that nothing changed" shows "nothing changed"
    check "there are no files" no_files
    check "there are no rules" no_rules
}

test_case "a stopped first install leaves nothing: Tailscale is not connected"
echo 1 > "$test_folder/ts"
installer --yes --allow all
echo 0 > "$test_folder/ts"
check_nothing_left

test_case "a stopped first install leaves nothing: UniFi OS is too old"
echo 1.12.33 > "$test_folder/os"
installer --yes --allow all
echo 6.0.19.31415 > "$test_folder/os"
check_nothing_left

test_case "a stopped first install leaves nothing: no answers"
installer
check_nothing_left

test_case "a stopped first install leaves nothing: failed download"
TS_ACCESS_URL=file:///nope installer --yes --allow all
check_nothing_left

# --- With a working install ------------------------------------------------

install_limited

test_case "every check has its own row"
section "Sanity check" > "$test_folder/sanity"
cp "$test_folder/sanity" "$test_folder/out"
check "row: Root user, Yes, Yes" has "Root user" Yes Yes
check "row: UniFi device, Fake Gateway, Yes" has "UniFi device" "Fake Gateway" Yes
check "row: UniFi OS, 6.0.19, Yes" has "UniFi OS" 6.0.19 Yes
check "row: Tailscale, 1.92.3, Yes" has Tailscale 1.92.3 Yes
check "row: Tailscale status, Connected, Yes" has "Tailscale status" Connected Yes
check "row: TUN mode, On, Yes" has "TUN mode" On Yes
check "row: Tailnet name, example-name.ts.net, Yes" has "Tailnet name" example-name.ts.net Yes

# Try install.sh, install and check. All three must agree, and show this row.
#   check_refused "Row" "Found" "OK"    check_accepted "Row" "Found" "OK"
check_refused() { check_all_three stops stopped "$@"; }
check_accepted() { check_all_three works worked "$@"; }
check_all_three() {
    installer --yes --allow Main,Office
    check "install.sh $1" "$2"
    check "install.sh shows the row: $3, $4, $5" has "${@:3}"
    run install --yes --allow Main,Office
    check "the install command $1" "$2"
    check "the install command shows that row too" has "${@:3}"
    run check
    check "the check command $1" "$2"
    check "the check command shows that row too" has "${@:3}"
    check "the rules and the choice are the same" same
}

test_case "UniFi OS 1 is refused"
echo 1.12.33 > "$test_folder/os"
check_refused "UniFi OS" 1.12.33 "No, needs 2 or later"

test_case "UniFi OS 10 is accepted"
echo v10.1.2 > "$test_folder/os"
check_accepted "UniFi OS" 10.1.2 Yes

test_case "an unknown UniFi OS is accepted"
echo odd > "$test_folder/os"
check_accepted "UniFi OS" "Not found" Unknown
echo 6.0.19.31415 > "$test_folder/os"

test_case "Tailscale that is not connected is refused"
echo 1 > "$test_folder/ts"
check_refused "Tailscale status" "Not connected" No
check "the check command says how to connect" shows "run: tailscale up"
echo 0 > "$test_folder/ts"

# Exit code 127 means "command not found". Without a fake, a real Tailscale on this
# computer would run instead.
test_case "a missing Tailscale is refused, with only the first fix"
replace tailscale 'exit 127'
check_refused Tailscale "Not installed" No
restore tailscale
check "the check command says to install Tailscale" shows "Install Tailscale first"
check "it does not say to connect it" not shows "run: tailscale up"

test_case "another mode than TUN is refused"
# shellcheck disable=SC2016  # $REAL and $@ are for the fake
replace ip '[ "$1" != link ] || exit 1; exec "$REAL" "$@"'
check_refused "TUN mode" Off No
run install --yes --allow all
restore ip
check "it says to switch to TUN mode" shows "Switch to TUN mode first"

test_case "a missing tailnet name does not stop it"
echo '{}' > "$test_folder/ts.json"
check_accepted "Tailnet name" "Not found" "No, DNS is skipped"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$test_folder/ts.json"

test_case "a normal user is refused"
echo 501 > "$test_folder/uid"
run install --yes --allow all
check "the install command stops" stopped
check "row: Root user, No, No" has "Root user" No No
check "it says to run it as root" shows "Run this as root"
check "the rules and the choice are the same" same
installer --yes --allow all
check "install.sh stops" stopped
check "an error of install.sh says to run it as root" shows "[ERROR] run this as root"
check "the rules and the choice are still the same" same
echo 0 > "$test_folder/uid"

test_case "another machine is refused"
mv "$test_folder/bin/ubnt-device-info" "$test_folder/real/"
run install --yes --allow all
check "the install command stops" stopped
check "row: UniFi device, Not found, No" has "UniFi device" "Not found" No
check "the rules and the choice are the same" same
installer --yes --allow all
check "install.sh stops" stopped
check "an error of install.sh says that this is no UniFi gateway" shows "[ERROR] this is not a UniFi gateway"
check "the rules and the choice are still the same" same
restore ubnt-device-info
