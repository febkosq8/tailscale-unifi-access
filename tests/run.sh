#!/usr/bin/env bash
#
# run.sh - run every test, on any Mac or Linux computer. No gateway is needed.
#
# Usage: bash tests/run.sh
#
# It needs bash, dash, jq, python3 and curl. Each *.test.sh file gets its own
# pretend gateway (see helpers.sh), so they all run at the same time.
# It ends with an error if any test fails.
set -u
cd "$(dirname "$0")" || exit 1

for tool in dash jq python3 curl; do
    command -v "$tool" >/dev/null || { echo "Install $tool first."; exit 1; }
done

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT

files=(*.test.sh)
pids=()
for file in "${files[@]}"; do
    bash "$file" > "$logs/$file" 2>&1 &
    pids+=("$!")
done

result=0
for i in "${!files[@]}"; do
    wait "${pids[$i]}" || { result=1; echo "${files[$i]}" >> "$logs/failed"; }
    echo "=== ${files[$i]} ==="
    cat "$logs/${files[$i]}"
    echo
done

echo "$(cat "$logs"/*.test.sh | grep -c '^PASS') passed, $(cat "$logs"/*.test.sh | grep -c '^FAIL') failed"
[ "$result" = 0 ] || echo "Files with a problem: $(tr '\n' ' ' < "$logs/failed")"
exit "$result"
