# shellcheck shell=bash
#
# helpers.sh - a pretend UniFi gateway, and short commands to test with.
#
# Each test file loads this first. It makes a temporary folder with:
#   bin/      fake gateway commands (from tests/fakes), found before the real ones
#   data/     stands in for /data
#   units/    stands in for /etc/systemd/system
#   run/      stands in for /run
#   links/    stands in for /usr/local/bin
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
#   networks.json  networks in UniFi, or no file if UniFi refuses to list them
#   refuse    if it exists, UniFi refuses changes
#   twosites  if it exists, UniFi has two sites
#
# A case looks like this. It passes when all its checks do. The log shows its name as
# what it tests, and the text of each check as what it expects.
#   test_case "a wrong name stops"
#   installer --yes --allow Main,Mai
#   check "it stops" stopped
#   check "the message names the wrong network" shows "no network called 'Mai'"
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_folder="$(cd "$(mktemp -d)" && pwd)"
APP="$test_folder/data/app"
CONF="$APP/tailscale-unifi-access.conf"
STATUS="$APP/tailscale-unifi-access.status"
KEYFILE="$APP/tailscale-unifi-access.key"
VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$ROOT/tailscale-unifi-access.sh")"
DNS_TASK="DNS policy for example-name.ts.net"
MAIN=192.168.10.0/24
OFFICE=192.168.20.0/24
KEY=goodkey-123  # the only API key that the fake UniFi accepts
MASKED=goxxxxxxxx23  # how the script shows it

export FAKE="$test_folder" PATH="$test_folder/bin:$test_folder/links:$PATH"
export TS_ACCESS_DIR="$APP" TS_ACCESS_UNITS="$test_folder/units" TS_ACCESS_RUN="$test_folder/run"
export TS_ACCESS_LINKS="$test_folder/links"
export TS_ACCESS_TTY="$test_folder/answers" TS_ACCESS_URL="file://$ROOT"

# ---------------------------------------------------------------------------
# Cases and their checks. run.py reads what these print.
# ---------------------------------------------------------------------------

case_name=""
failed=0

# Start a case: test_case "what is tested". It ends where the next one starts.
test_case() {
    finish_case
    case_name="$1"
    case_texts=""
    case_result=passed
    rm -f "$test_folder/shown"
    echo "Testing at line ${BASH_LINENO[0]}: $case_name"
}

# check "what must be true" command...: this command must work. A failed check
# shows what the last command printed, once for all checks that look at it.
check() {
    [ -n "$case_name" ] || { echo "The check '$1' comes before the first test_case."; exit 1; }
    case_texts="$case_texts${case_texts:+; }$1"
    "${@:2}" || not_met "$@"
}

not_met() {
    failed=1
    case_result=failed
    echo "Not met: $1 (checked: $(printf '%s' "${*:2}" | tr '\n' ' '))"
    [ -f "$test_folder/out" ] || return 0
    ! cmp -s "$test_folder/out" "$test_folder/shown" || return 0
    cp "$test_folder/out" "$test_folder/shown"
    echo "    | --- Exit code $code. The last command printed: ---"
    sed 's/^/    | /' "$test_folder/out"
    # The output can end in the middle of a line.
    [ -z "$(tail -c 1 "$test_folder/out")" ] || echo
}

finish_case() {
    [ -n "$case_name" ] || return 0
    [ -n "$case_texts" ] || not_met "the case has a check"
    echo "Expected: $case_texts"
    echo "Result: $case_result"
    case_name=""
}

# End with an error if any case failed, or if the test file itself broke.
finish() {
    end_code=$?
    if [ "$end_code" = 0 ]; then
        finish_case
        echo "All cases ran."
        end_code="$failed"
    fi
    rm -rf "$test_folder"
    exit "$end_code"
}
trap finish EXIT

# ---------------------------------------------------------------------------
# The pretend gateway
# ---------------------------------------------------------------------------

# Nothing is typed unless a test says so.
exec < /dev/null

code=none
mkdir -p "$test_folder/bin" "$test_folder/real" "$test_folder/data" "$test_folder/units" "$test_folder/links"
mkdir -p "$test_folder/run/dnsmasq.dhcp.conf.d"
cp "$ROOT"/tests/fakes/* "$test_folder/bin/"
for name in iptables-restore ip6tables ip6tables-restore; do
    cp "$test_folder/bin/iptables" "$test_folder/bin/$name"
done
chmod +x "$test_folder"/bin/*
echo 0 > "$test_folder/uid"
echo 6.0.19.31415 > "$test_folder/os"
echo 0 > "$test_folder/ts"
echo '{"MagicDNSSuffix":"example-name.ts.net"}' > "$test_folder/ts.json"

# Network names, written the way UniFi writes them. The sixth network (br60) has
# no name here, as if its DHCP is off.
while IFS=: read -r name bridge number; do
    tag="net_${name}_${bridge}_192-168-$number-0-24"
    {
        echo "dhcp-range=set:$tag,192.168.$number.50,192.168.$number.254,86400"
        echo "dhcp-option=tag:$tag,3,192.168.$number.1"
    } > "$test_folder/run/dnsmasq.dhcp.conf.d/$bridge.conf"
done <<'NETWORKS'
Main:br0:10
Office:br20:20
IoT:br30:30
My Lab_2:br40:40
Service:br50:50
NETWORKS

# ---------------------------------------------------------------------------
# Running the scripts. All save the output in "out" and the exit code in "code".
# ---------------------------------------------------------------------------

# Run a command of the installed script: run check --verbose
# To type answers: run install < <(printf 'n\ny\n')
run() {
    dash "$APP/tailscale-unifi-access.sh" "$@" > "$test_folder/out" 2>&1
    code=$?
}

# Run install.sh the way the README does, with "curl | sh". It reads the answers
# from the file "answers", or finds no terminal if there is no such file.
installer() {
    # shellcheck disable=SC2002  # a pipe, because that is what is being tested
    cat "$ROOT/install.sh" | dash -s -- "$@" > "$test_folder/out" 2>&1
    code=$?
}

# Run a script in a pretend terminal, see terminal.py: terminal script check
terminal() {
    python3 "$ROOT/tests/terminal.py" "$@" > "$test_folder/out" 2>&1
    code=$?
}

# Install with access for Main and Office only, and remember the result for "same".
install_limited() {
    installer --yes --allow Main,Office
    [ "$code" = 0 ] || { cat "$test_folder/out"; echo "The first install failed, so the rest cannot run."; exit 1; }
    cp "$test_folder/fw4.json" "$test_folder/fw4.before"
    cp "$CONF" "$test_folder/conf.before"
}

# Swap one fake command for a line of shell script, and put it back.
# "$REAL" in that line is the fake that it replaces.
replace() {
    mv "$test_folder/bin/$1" "$test_folder/real/$1"
    printf '#!/bin/sh\nREAL="%s"\n%s\n' "$test_folder/real/$1" "$2" > "$test_folder/bin/$1"
    chmod +x "$test_folder/bin/$1"
}
restore() { mv "$test_folder/real/$1" "$test_folder/bin/$1"; }

# ---------------------------------------------------------------------------
# What a check can look at
# ---------------------------------------------------------------------------

# not command...: only exit code 1 is a no. A higher one means that the command
# could not look, as with a file that is not there.
not() {
    "$@"
    [ $? = 1 ]
}

worked() { [ "$code" = 0 ]; }
stopped() { [ "$code" != 0 ]; }

# The output has this text, or has a line that matches this pattern.
shows() { grep -qF -- "$1" "$test_folder/out"; }
matches() { grep -qE -- "$1" "$test_folder/out"; }
last_line_matches() { tail -n 1 "$test_folder/out" | grep -qE -- "$1"; }

# The output has a table row with exactly these cells: has "Timer started" Done
has() {
    row=""
    for cell in "$@"; do row="$row|$cell"; done
    rows | grep -qxF -- "$row"
}
# Print the table rows of the output, with a | before each cell.
rows() { sed -n 's/^  \([^ ]\)/|\1/p' "$test_folder/out" | sed 's/   */|/g'; }
# How many rows match this pattern.
count_rows() { rows | grep -c -- "$1"; }

# The titles of the output are exactly these: sections "Sanity check" Output
sections() {
    titles="$(sed -n 's/^=== \(Stage [0-9] of [0-9]: \)*\(.*\) ===   Total time: .*/\2/p' "$test_folder/out")"
    [ "$titles" = "$(printf '%s\n' "$@")" ]
}

# Print one section of the output, up to the line that says how long it took.
section() {
    awk -v title="$1 ===   Total" '/^===.*===   Total/ { on = index($0, title) } on' "$test_folder/out"
}
# This section has a line that matches this pattern: section_has Output 'NAT is on  *PASS'
section_has() { section "$1" | grep -q -- "$2"; }

# The run has this result, and its last line is the run time.
ends_well() {
    shows "[SUCCESS] $1" &&
        last_line_matches "\[SUCCESS\] Finished in '[0-9ms ]+'\.$"
}

# The output never has two empty lines in a row.
one_gap() { awk 'NR > 1 && !NF && empty { bad = 1 } { empty = !NF } END { exit bad }' "$test_folder/out"; }

# The run was stopped or refused before anything changed: unchanged "You stopped this"
unchanged() { matches "$1 after '[0-9ms ]*', in '.*'\. Nothing was changed\."; }

# The saved choice is exactly this: allowed 192.168.10.0/24 192.168.20.0/24
allowed() { [ "$(cat "$CONF")" = "$(printf '%s\n' "$@")" ]; }

# This key is saved, in a file that only its owner can read.
key_saved() {
    [ "$(cat "$KEYFILE")" = "$1" ] &&
        [ "$(find "$KEYFILE" -perm 600)" = "$KEYFILE" ]
}

# The API key is not in these files or folders: key_is_nowhere_in "$test_folder/argv"
key_is_nowhere_in() { not grep -rqF -- "$KEY" "$@"; }

# The status file has this line.
status() { grep -qxF -- "$1" "$STATUS"; }

# The firewall rules and the saved choice are as they were after install_limited.
same() { same_rules && cmp -s "$test_folder/conf.before" "$CONF"; }
same_rules() { cmp -s "$test_folder/fw4.before" "$test_folder/fw4.json"; }

# There is no such file.
no_file() { [ ! -e "$1" ]; }

# None of our firewall rules are left, and none of our files.
no_rules() { ! grep -q TS_LAN "$test_folder/fw4.json" "$test_folder/fw6.json" 2>/dev/null; }
no_files() { [ -z "$(find "$test_folder/data" "$test_folder/units" "$test_folder/links" -mindepth 1)" ]; }

# Send pretend packets from each network through the firewall rules, to Tailscale
# and to eth8. Then look at one: packet 192.168.10.0/24 eth8 new=pass nat=no reply=pass
traffic() { python3 "$ROOT/tests/traffic.py" "$test_folder/fw4.json" > "$test_folder/traffic"; }
packet() { grep -qxF -- "$*" "$test_folder/traffic"; }
