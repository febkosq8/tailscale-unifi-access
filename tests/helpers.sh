# shellcheck shell=bash
#
# helpers.sh - a pretend UniFi gateway, and short commands to test with.
#
# Each test file loads this first. It makes a temporary folder with:
#   bin/      fake gateway commands (from tests/fakes), found before the real ones
#   data/     stands in for /data
#   units/    stands in for /etc/systemd/system
#   run/      stands in for /run
#   out       what the last command printed
# The real scripts run in there, so nothing on this computer changes.
#
# The fakes read their settings from small files in the same folder:
#   uid       user number, 0 is root
#   os        UniFi OS version
#   ts        exit code of "tailscale status", 0 is connected
#   ts.json   what "tailscale status --json" prints
#   latest    address of the latest GitHub release, or no file for no answer
#   dns.json  DNS policies in UniFi
#   refuse    if it exists, UniFi refuses changes
#   twosites  if it exists, UniFi has two sites
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd)"
APP="$T/data/app"
CONF="$APP/tailscale-unifi-access.conf"
STATUS="$APP/tailscale-unifi-access.status"
KEYFILE="$APP/tailscale-unifi-access.key"
VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$ROOT/tailscale-unifi-access.sh")"
DNS_TASK="DNS policy for example-name.ts.net"
MAIN=192.168.10.0/24
OFFICE=192.168.20.0/24
KEY=goodkey-123  # the only API key that the fake UniFi accepts
MASKED=goxxxxxxxx23  # how the script shows it

export FAKE="$T" PATH="$T/bin:$PATH"
export TS_ACCESS_DIR="$APP" TS_ACCESS_UNITS="$T/units" TS_ACCESS_RUN="$T/run"
export TS_ACCESS_TTY="$T/answers" TS_ACCESS_URL="file://$ROOT"

# End with an error if any test failed, or if the test file itself broke.
failed=0
finish() {
    code=$?
    rm -rf "$T"
    [ "$failed" = 0 ] || code=1
    exit "$code"
}
trap finish EXIT

# Nothing is typed unless a test says so.
exec < /dev/null

mkdir -p "$T/bin" "$T/real" "$T/data" "$T/units" "$T/run/dnsmasq.dhcp.conf.d"
cp "$ROOT"/tests/fakes/* "$T/bin/"
for name in iptables-restore ip6tables ip6tables-restore; do cp "$T/bin/iptables" "$T/bin/$name"; done
chmod +x "$T"/bin/*
echo 0 > "$T/uid"
echo 6.0.19.31415 > "$T/os"
echo 0 > "$T/ts"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$T/ts.json"

# Network names, written the way UniFi writes them. The sixth network (br60) has
# no name here, as if its DHCP is off.
while IFS=: read -r name bridge number; do
    tag="net_${name}_${bridge}_192-168-$number-0-24"
    {
        echo "dhcp-range=set:$tag,192.168.$number.50,192.168.$number.254,86400"
        echo "dhcp-option=tag:$tag,3,192.168.$number.1"
    } > "$T/run/dnsmasq.dhcp.conf.d/$bridge.conf"
done <<'NETWORKS'
Main:br0:10
Office:br20:20
IoT:br30:30
My Lab_2:br40:40
Service:br50:50
NETWORKS

# ---------------------------------------------------------------------------
# Running the scripts. Both save the output in "out" and the exit code in "code".
# ---------------------------------------------------------------------------

# Run a command of the installed script: run check --verbose
# To type answers: run install < <(printf 'n\ny\n')
run() {
    dash "$APP/tailscale-unifi-access.sh" "$@" > "$T/out" 2>&1
    code=$?
}

# Run install.sh the way the README does, with "curl | sh". It reads the answers
# from the file "answers", or finds no terminal if there is no such file.
installer() {
    # shellcheck disable=SC2002  # a pipe, because that is what is being tested
    cat "$ROOT/install.sh" | dash -s -- "$@" > "$T/out" 2>&1
    code=$?
}

# Install with access for Main and Office only, and remember the result for "same".
install_limited() {
    installer --yes --allow Main,Office
    [ "$code" = 0 ] || { cat "$T/out"; echo "The first install failed, so the rest cannot run."; exit 1; }
    cp "$T/fw4.json" "$T/fw4.before"
    cp "$CONF" "$T/conf.before"
}

# Swap one fake command for a line of shell script, and put it back.
# "$REAL" in that line is the fake that it replaces.
replace() {
    mv "$T/bin/$1" "$T/real/$1"
    printf '#!/bin/sh\nREAL="%s"\n%s\n' "$T/real/$1" "$2" > "$T/bin/$1"
    chmod +x "$T/bin/$1"
}
restore() { mv "$T/real/$1" "$T/bin/$1"; }

# ---------------------------------------------------------------------------
# Checking the result
# ---------------------------------------------------------------------------

# Write down if the line before this one worked: ok "what was tested"
ok() {
    if [ $? = 0 ]; then
        echo "PASS $1"
    else
        failed=1
        echo "FAIL $1"
        echo "     Exit code $code. The last command printed:"
        sed 's/^/     | /' "$T/out"
    fi
}

worked() { [ "$code" = 0 ]; }
stopped() { [ "$code" != 0 ]; }

# The output has this text, or has a line that matches this pattern.
shows() { grep -qF -- "$1" "$T/out"; }
matches() { grep -qE -- "$1" "$T/out"; }

# The output has a table row with exactly these cells: has "Timer started" Done
has() {
    row=""
    for cell in "$@"; do row="$row|$cell"; done
    rows | grep -qxF -- "$row"
}
# Print the table rows of the output, with a | before each cell.
rows() { sed -n 's/^  \([^ ]\)/|\1/p' "$T/out" | sed 's/   */|/g'; }

# The titles of the output are exactly these: sections "Sanity check" Output
sections() { [ "$(sed -n 's/^=== \(Stage [0-9] of [0-9]: \)*\(.*\) ===   Total time: .*/\2/p' "$T/out")" = "$(printf '%s\n' "$@")" ]; }

# Print one section of the output, up to the line that says how long it took.
section() { awk -v title="$1 ===   Total" '/^===.*===   Total/ { on = index($0, title) } on' "$T/out"; }

# The run has this result, and its last line is the run time.
ends_well() { shows "[SUCCESS] $1" && tail -n 1 "$T/out" | grep -qE "\[SUCCESS\] Finished in '[0-9ms ]+'\.$"; }

# The output never has two empty lines in a row.
one_gap() { awk 'NR > 1 && !NF && empty { bad = 1 } { empty = !NF } END { exit bad }' "$T/out"; }

# The run was stopped or refused before anything changed: unchanged "You stopped this"
unchanged() { matches "$1 after '[0-9ms ]*', in '.*'\. Nothing was changed\."; }

# The saved choice is exactly this: allowed 192.168.10.0/24 192.168.20.0/24
allowed() { [ "$(cat "$CONF")" = "$(printf '%s\n' "$@")" ]; }

# This key is saved, in a file that only its owner can read.
key_saved() { [ "$(cat "$KEYFILE")" = "$1" ] && [ "$(find "$KEYFILE" -perm 600)" = "$KEYFILE" ]; }

# The status file has this line.
status() { grep -qxF -- "$1" "$STATUS"; }

# The firewall rules and the saved choice are as they were after install_limited.
same() { cmp -s "$T/fw4.before" "$T/fw4.json" && cmp -s "$T/conf.before" "$CONF"; }

# None of our firewall rules are left, and none of our files.
no_rules() { ! grep -q TS_LAN "$T/fw4.json" "$T/fw6.json" 2>/dev/null; }
no_files() { [ -z "$(find "$T/data" "$T/units" -mindepth 1)" ]; }

# Send pretend packets from each network through the firewall rules, to Tailscale
# and to eth8. Then look at one: packet 192.168.10.0/24 eth8 new=pass nat=no reply=pass
traffic() { python3 "$ROOT/tests/traffic.py" "$T/fw4.json" > "$T/traffic"; }
packet() { grep -qxF -- "$*" "$T/traffic"; }
