#!/usr/bin/env bash
#
# run.sh - run the tests, on any Mac or Linux computer. No gateway is needed.
#
#   bash tests/run.sh                  every test file
#   bash tests/run.sh install dns      only tests/install.test.sh and tests/dns.test.sh
#   bash tests/run.sh --step network   the files of one area, which is a job of its own on GitHub:
#                                      install, commands, network or uninstall
#   bash tests/run.sh --checks         ShellCheck, and whether every test file is in one area.
#                                      This needs shellcheck
#   bash tests/run.sh --summary        only for GitHub: one page from the results of all jobs,
#                                      given in NEEDS
#
# Each *.test.sh file gets its own pretend gateway (see helpers.sh), so they all run
# at the same time. For every case it shows what it tests, what it expects and the
# result, with the output of a failed one. At the end comes a table. It ends with an
# error if any case failed, or if a file stopped early.
#
# run.py runs the files, and pages.py writes the summary pages on GitHub.
# It needs bash, dash, jq, python3 and curl.
set -u

for tool in dash jq python3 curl; do
    command -v "$tool" >/dev/null || { echo "Install $tool first."; exit 1; }
done

exec python3 "$(dirname "$0")/run.py" "$@"
