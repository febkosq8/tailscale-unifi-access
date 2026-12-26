#!/usr/bin/env bash
# What install.sh does before the main script runs: its help, and a download
# that was cut off.
# shellcheck source=tests/helpers.sh
. "$(dirname "$0")/helpers.sh"

# A main script without its last line. It still has no grammar mistakes.
mkdir "$T/cut"
sed '$d' "$ROOT/tailscale-unifi-access.sh" > "$T/cut/tailscale-unifi-access.sh"
sh -n "$T/cut/tailscale-unifi-access.sh"
CUT="file://$T/cut"
NOWHERE="file://$T/nowhere"

# --- No earlier install ----------------------------------------------------

for option in --help -h; do
    echo 1000 > "$T/uid"
    TS_ACCESS_URL="$NOWHERE" installer --yes "$option"
    echo 0 > "$T/uid"
    worked &&
        shows "/docs/install.md" &&
        ! shows "Downloading" &&
        no_files
    ok "$option explains the installer without root or a download"
done

TS_ACCESS_URL="$CUT" installer --yes --allow Main,Office
stopped &&
    shows "[INFO] Downloading the latest version." &&
    shows "[ERROR] the download is not complete, nothing changed" &&
    no_files &&
    no_rules
ok "a cut download on a first install leaves nothing behind"

# --- Over a working install ------------------------------------------------

install_limited
cp "$APP/tailscale-unifi-access.sh" "$T/script.before"
TS_ACCESS_URL="$CUT" installer --yes --allow all
stopped &&
    shows "[ERROR] the download is not complete, nothing changed" &&
    cmp -s "$T/script.before" "$APP/tailscale-unifi-access.sh" &&
    [ ! -e "$APP/tailscale-unifi-access.sh.new" ] &&
    same
ok "a cut download over a working install keeps the script, the rules and the choice"
