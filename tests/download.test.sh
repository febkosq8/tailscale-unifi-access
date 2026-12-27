#!/usr/bin/env bash
# What install.sh does before the main script runs: its help, and a download
# that was cut off.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# A main script without its last line. It still has no grammar mistakes.
mkdir "$test_folder/cut"
sed '$d' "$ROOT/tailscale-unifi-access.sh" > "$test_folder/cut/tailscale-unifi-access.sh"
sh -n "$test_folder/cut/tailscale-unifi-access.sh"
CUT="file://$test_folder/cut"
NOWHERE="file://$test_folder/nowhere"

# --- No earlier install ----------------------------------------------------

for option in --help -h; do
    test_case "$option explains the installer without root or a download"
    echo 1000 > "$test_folder/uid"
    TS_ACCESS_URL="$NOWHERE" installer --yes "$option"
    echo 0 > "$test_folder/uid"
    check "it works" worked
    check "it links to the install page" shows "/docs/install.md"
    check "it downloads nothing" not shows "Downloading"
    check "there are no files" no_files
done

test_case "a cut download on a first install leaves nothing behind"
TS_ACCESS_URL="$CUT" installer --yes --allow Main,Office
check "it stops" stopped
check "it says that it downloads" shows "[INFO] Downloading the latest version."
check "an error says that the download is not complete" \
    shows "[ERROR] the download is not complete, nothing changed"
check "there are no files" no_files
check "there are no rules" no_rules

# --- Over a working install ------------------------------------------------

install_limited

test_case "a cut download over a working install keeps the script, the rules and the choice"
cp "$APP/tailscale-unifi-access.sh" "$test_folder/script.before"
TS_ACCESS_URL="$CUT" installer --yes --allow all
check "it stops" stopped
check "an error says that the download is not complete" \
    shows "[ERROR] the download is not complete, nothing changed"
check "the installed script is the same" cmp -s "$test_folder/script.before" "$APP/tailscale-unifi-access.sh"
check "the cut download is gone" no_file "$APP/tailscale-unifi-access.sh.new"
check "the rules and the choice are the same" same
