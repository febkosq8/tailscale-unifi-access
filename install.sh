#!/bin/sh
#
# install.sh - download the main script to a UniFi gateway and start its setup.
#
# What it does:
#   1. Checks that this is a UniFi gateway, and that you are root.
#   2. Downloads tailscale-unifi-access.sh and checks that it is complete.
#   3. Runs its "install" command, which checks UniFi OS and Tailscale, then asks
#      about the UniFi DNS policy and which networks to allow.
#   4. Says how to open the menu, which does the rest from then on.
# If a first install stops before the final y, the download is removed again.
#
# Usage, as root on the gateway:
#   curl -fsSL <url>/install.sh | sh
#
# To answer the questions in advance, add options after "sh -s --":
#   curl -fsSL <url>/install.sh | sh -s -- --yes --allow Main,Office
# The options are listed at the top of tailscale-unifi-access.sh. Only --help is
# answered here, before anything is downloaded.
#
# Running it again updates the script and lets you change the networks.

# Stop on any error (-e) and on any variable that was never set (-u).
set -eu

# Where to download from (the latest release), where to save, and where to read answers from.
# The TS_ACCESS_* variables are only for testing.
URL="${TS_ACCESS_URL:-https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download}"
DIR="${TS_ACCESS_DIR:-/data/tailscale-unifi-access}"
TTY="${TS_ACCESS_TTY:-/dev/tty}"

# Colors, only for a person at a terminal, the same as in the main script.
off="" bold="" dim="" red="" yellow="" blue="" cyan=""
if [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    esc="$(printf '\033')"
    off="${esc}[0m" bold="${esc}[1m" dim="${esc}[2m" red="${esc}[31m"
    yellow="${esc}[33m" blue="${esc}[34m" cyan="${esc}[36m"
fi

# Print one line the way the main script does: say "$blue" INFO "text"
say() { echo "${dim}[$(LC_ALL=C date -u '+%d-%b-%Y %H:%M:%S UTC')]$off $1[$2]$off $3"; }

# Print an error and stop.
die() { say "$red" ERROR "$*" >&2; exit 1; }

# Extra lines for --verbose, the same as in the main script.
debug() { [ "$VERBOSE" = no ] || say "$dim" DEBUG "$*" >&2; }

# Say what this does. It needs no root and changes nothing.
show_help() {
    cat <<'HELP'
install.sh - set up Tailscale for the local networks of a UniFi gateway.

It downloads tailscale-unifi-access.sh to /data/tailscale-unifi-access and runs
its "install" command. Run it as root on the gateway. Running it again updates
the script.

  curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh

After that, this opens a menu to change, check, update or remove it:

  tailscale-unifi-access

Options go after "sh -s --" and are passed on to the main script:

  curl -fsSL https://github.com/febkosq8/tailscale-unifi-access/releases/latest/download/install.sh | sh -s -- --yes --allow Main,Office

All options: https://github.com/febkosq8/tailscale-unifi-access/blob/main/docs/install.md
HELP
}

# Remove what is not needed. Saved networks mean that the script is in use.
cleanup() {
    rm -f "$new"
    [ -f "$DIR/tailscale-unifi-access.conf" ] || rm -f "$DIR/tailscale-unifi-access.sh"
    rmdir "$DIR" 2>/dev/null || true
}

# Say how to open the menu, in a block like those of the main script. Only a person
# at a terminal can use it.
show_menu_command() {
    [ -t 1 ] || return 0
    title="=== Run this on the gateway to open the menu ==="
    # The short command, if it is there and starts our script.
    menu="$DIR/tailscale-unifi-access.sh"
    link="$(command -v tailscale-unifi-access)" || link=""
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$menu" ]; then menu=tailscale-unifi-access; fi
    printf '\n%s\n' "$bold$yellow$title$off"
    printf '\n%s\n\n' "$bold$cyan$menu$off"
    echo "It changes the networks, checks everything, turns it off, or removes it."
    echo "$bold$yellow$(echo "$title" | sed 's/./=/g')$off"
}

# Everything is in one function that is called on the last line. If the download
# of this file is cut off, that line is missing and nothing runs.
main() {
    # All other options are for the main script, but --verbose is used here too.
    VERBOSE=no
    for option in "$@"; do
        case "$option" in
            --help | -h) show_help; exit 0 ;;
            --verbose | -v) VERBOSE=yes ;;
        esac
    done

    # Changing firewall rules and systemd files needs root.
    [ "$(id -u)" = "0" ] || die "run this as root on the gateway"

    # ubnt-device-info comes with UniFi OS, so other machines are refused.
    command -v ubnt-device-info >/dev/null 2>&1 || die "this is not a UniFi gateway"

    # Download to a temporary name, so a failed download never damages a script
    # that is already installed. The trap cleans up on exit: the temporary file,
    # the script too if no choice was ever saved, and the folder if it is empty.
    mkdir -p "$DIR"
    new="$DIR/tailscale-unifi-access.sh.new"
    trap cleanup EXIT
    trap 'exit 1' INT TERM
    debug "Downloading '$URL/tailscale-unifi-access.sh' to '$DIR'"
    say "$blue" INFO "Downloading the latest version."
    curl -fsSL --connect-timeout 10 --retry 2 "$URL/tailscale-unifi-access.sh" -o "$new" ||
        die "download failed, nothing changed"
    # "sh -n" reads the script without running it, to catch a broken file. It
    # accepts a file that was cut off between two functions, so check the last
    # line too.
    sh -n "$new" || die "bad download, nothing changed"
    [ "$(tail -n 1 "$new")" = "# <--tailscale-unifi-access.sh - end-->" ] ||
        die "the download is not complete, nothing changed"
    chmod 755 "$new"
    mv "$new" "$DIR/tailscale-unifi-access.sh"

    # With "curl | sh", normal input is this script, not the keyboard. Read the
    # answers straight from the terminal instead. Without a terminal, such as in
    # another script, there are no answers, so any question stops the install.
    (: < "$TTY") 2>/dev/null || TTY=/dev/null
    echo  # the main script starts a new part
    "$DIR/tailscale-unifi-access.sh" install "$@" < "$TTY"
    show_menu_command
}

main "$@"
