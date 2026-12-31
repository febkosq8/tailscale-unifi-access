#!/bin/sh
#
# tailscale-unifi-access.sh - let local networks use Tailscale on a UniFi gateway.
#
# What it does:
#   1. Local networks can open connections to Tailscale devices.
#   2. If you limit it to specific networks, all others are blocked from that.
#   3. Replies always pass, so Tailscale devices can still reach local ones.
#
# How it does it:
#   - A NAT chain (TS_LAN_NAT) makes allowed traffic use the gateway's own
#     Tailscale address, so Tailscale devices know where to send replies.
#   - A firewall chain (TS_LAN_GUARD) blocks every network that is not allowed.
#     It is there only if you limit access.
#   - A systemd timer runs "apply" every minute, because UniFi can clear custom
#     firewall rules when its settings change.
#   - A UniFi DNS policy, if you want it, makes Tailscale names work.
#
# Usage: tailscale-unifi-access <command>
#   install    check the versions, ask about DNS and networks, turn it on
#   apply      put the firewall rules in place (the timer runs this)
#   check      check the versions and test each part, one PASS or FAIL per row
#   dns        add the UniFi DNS policy for Tailscale names
#   status     show the version, state, last run and allowed networks
#   disable    remove the rules and stop the timer, but keep the files
#   enable     turn it back on with the saved networks
#   uninstall  remove the rules and every file this script made
#
# The easy way is the menu: run tailscale-unifi-access without a command, at a
# terminal. The install makes this short command, as a link to this script.
#
# Options for every command:
#   --help, -h             show this help and do nothing else
#   --verbose, -v          also show [DEBUG] lines: what it runs and finds. They
#                          never show the API key.
#
# Options for "uninstall":
#   --api-key KEY          remove the UniFi DNS policy too, without asking for it.
#                          The last question is still there, unless you add --yes.
#   --yes, -y              ask nothing, and leave the DNS policy unless there is
#                          an --api-key
#
# Options for "install". Each one answers a question, so it is not asked:
#   --allow all            no limit, every local network gets access
#   --allow Main,Office    limit access to these networks: use names, address
#                          ranges (192.168.20.0/24) or bridges (br20)
#   --dns, --no-dns        add the UniFi DNS policy, or leave it out
#   --api-key KEY          the UniFi API key for DNS and the network names. This turns
#                          --dns on, unless --no-dns is there too. "dns" takes this
#                          option as well.
#   --save-key             save the API key on this gateway once it works, so later
#                          runs do not ask for it. "dns" takes this option as well.
#   --yes, -y              ask nothing at all. Without --allow it keeps the networks
#                          you chose before, so a first install needs --allow. DNS
#                          is left out unless there is an --api-key or a saved key.
#
# Set NO_COLOR=1 to turn the colors off.

# Stop on any error (-e) and on any variable that was never set (-u).
set -eu

# Raise this with each release. It is saved in the status file.
VERSION="0.9.1"
REPO="https://github.com/febkosq8/tailscale-unifi-access"

# /data survives reboots and firmware updates on UniFi gateways.
# The TS_ACCESS_* variables are only for testing in another folder.
DIR="${TS_ACCESS_DIR:-/data/tailscale-unifi-access}"
UNITS="${TS_ACCESS_UNITS:-/etc/systemd/system}"
RUN="${TS_ACCESS_RUN:-/run}"  # where UniFi keeps its live DHCP settings
LINKS="${TS_ACCESS_LINKS:-/usr/local/bin}"  # where the short command goes

SCRIPT="$DIR/tailscale-unifi-access.sh"         # this script
CONF="$DIR/tailscale-unifi-access.conf"         # "all", or allowed networks, one per line
STATUS="$DIR/tailscale-unifi-access.status"     # record of the last run
KEYFILE="$DIR/tailscale-unifi-access.key"       # the UniFi API key, only if you chose to save it
LINK="$LINKS/tailscale-unifi-access"            # the short command, a link to this script

IFACE=tailscale0    # Tailscale's network interface
NAT=TS_LAN_NAT      # our chain in the "nat" table
GUARD=TS_LAN_GUARD  # our chain in the "mangle" table

TS_DNS=100.100.100.100  # Tailscale's DNS server, the same for everyone
API=https://127.0.0.1/proxy/network/integration/v1  # UniFi's API, on this gateway

key=""     # the UniFi API key, from --api-key, the saved file or typed in
site=""    # the UniFi site, filled in by find_site: "none" if that did not work
names=""   # the network names from UniFi's API, filled in by read_names
domain=""  # the tailnet name, filled in by find_domain
old_key=no # yes if the saved key turned out not to work
VERBOSE=no # yes means show the [DEBUG] lines
AUTO=no    # yes means the service runs this, not a person
PLAIN=no   # yes means only the bare lines, for the system log or another program
said_no=no # yes if the person said no at the last question
newer=""   # a newer release, if there is one
in_menu=no # yes means this run shows the menu, and other runs do the work
api_wait=20 # how many seconds UniFi's API may take for one answer

# Colors, only for a person at a terminal. All of them are empty otherwise.
off="" bold="" dim="" red="" green="" yellow="" blue="" magenta="" cyan=""
esc="$(printf '\033')"
if [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    off="${esc}[0m" bold="${esc}[1m" dim="${esc}[2m" red="${esc}[31m" green="${esc}[32m"
    yellow="${esc}[33m" blue="${esc}[34m" magenta="${esc}[35m" cyan="${esc}[36m"
fi

# ---------------------------------------------------------------------------
# What a run looks like. The form is the same as in febkosq8/utils-scripts.
# ---------------------------------------------------------------------------

# Look at the clock, once for each line: "now" is in seconds, and "stamp" is
# such as 25-Dec-2026 17:05:04 UTC.
look_at_clock() {
    stamp="$(LC_ALL=C date -u '+%s %d-%b-%Y %H:%M:%S UTC')"
    now="${stamp%% *}"
    stamp="${stamp#* }"
}
look_at_clock
start="$now"

# Print one line, with the full time in UTC: say "$blue" INFO "text"
# The timer, and "status" in a pipe, get no time.
say() {
    level="$1[$2]$off"
    shift 2
    look_at_clock
    [ "$PLAIN" = yes ] || level="${dim}[$stamp]$off $level"
    printf '%s\n' "$level $*"
    last=line
    draw_bar
}
info() { say "$blue" INFO "$*"; }
success() { say "$green" SUCCESS "$*"; }
warn() { say "$yellow" WARN "$*"; }
error() { say "$red" ERROR "$*" >&2; }

# Print an error and stop.
die() { error "$*"; exit 1; }

# Stop because the person said no. That is not an error, but nothing was done, so
# the exit code is still 1.
say_no() { said_no=yes; exit 1; }

# Show each change before it happens. Never pass the API key to these. The timer
# shows nothing, or it would fill the log every minute.
#   will "text"   say what comes next
#   run command   show a command, and then run it
will() { [ "$AUTO" = yes ] || say "$cyan" RUN "$*"; }
run() { will "$*"; "$@"; }

# Extra lines for --verbose. They go to the error output, because some functions
# hand their normal output to other code. Never pass the API key to these.
#   debug "text"        print a message
#   debug_run command   run a command that only reads, and print what it says
debug() { [ "$VERBOSE" = no ] || say "$dim" DEBUG "$*" >&2; }
debug_run() {
    [ "$VERBOSE" = yes ] || return 0
    debug "$*"
    "$@" 2>&1 | while IFS= read -r text; do debug "  $text"; done || true
}

# Print an empty line, but never two in a row. "last" is what was printed last:
# line, empty, or open for a question that still waits for its answer.
last=empty
gap() {
    [ "$last" != open ] || echo
    [ "$last" = empty ] || echo
    last=empty
}

# Read the version of UniFi OS into "os", such as 6.0.19. Empty if it is not known.
find_os() {
    os="$(ubnt-device-info firmware_detail 2>/dev/null |
        sed -n 's/^v\{0,1\}\([0-9][0-9]*\(\.[0-9][0-9]*\)\{0,2\}\).*/\1/p' | head -n 1)" || os=""
}

# Print the header for a terminal: this script, the gateway and a thin line. Run
# find_os first.
header() {
    window_size || width=0
    line_size=80
    [ "$width" = 0 ] || [ "$width" -ge 80 ] || line_size="$width"
    echo "${bold}tailscale-unifi-access $VERSION$off"
    printf "$dim%.${line_size}s$off\n" "Gateway '$(uname -n)' / UniFi OS ${os:-not found}"
    echo "$dim$(printf "%${line_size}s" "" | sed 's/ /─/g')$off"
}

# Print what this script is, before anything else.
show_start() {
    if [ -t 1 ]; then
        find_os
        header
        last=line
        gap
        return 0
    fi
    printf '%-10s : %s\n' Script tailscale-unifi-access.sh \
        Title "Tailscale access for UniFi networks" \
        Desc "Lets local networks use Tailscale on a UniFi gateway" \
        Version "$VERSION" Repo "$REPO"
    last=line
    gap
}

# Print the time from $1 to "now", such as 1m 12s.
took() {
    seconds=$((now - $1))
    if [ $seconds -ge 60 ]; then echo "$((seconds / 60))m $((seconds % 60))s"; else echo "${seconds}s"; fi
}

# Start a new stage of the run: section "Options". Only a command with more than
# one stage counts them.
stage=""      # its name, with a number in front if they are counted
stage_nr=0
stages=1      # how many this command has
section() {
    end_section
    stage_nr=$((stage_nr + 1))
    stage="$1"
    [ "$stages" = 1 ] || stage="Stage $stage_nr of $stages: $1"
    look_at_clock
    stage_start="$now"
    gap
    echo "$bold=== $stage ===$off   Total time: $(took "$start")"
    last=line
    draw_bar
}

# Say how long the last stage took.
end_section() {
    [ -n "$stage" ] && [ "$stages" != 1 ] || return 0
    look_at_clock
    gap
    success "$stage ($(took "$stage_start")) finished. Total time: $(took "$start")."
}

# A block stands out, for what you must do yourself. It has nothing at the sides,
# so a command in it can be copied.
#   block_start "title"   block_command "command"   block_end
block_start() {
    title="=== $1 ==="
    gap
    echo "$bold$yellow$title$off"
}
block_command() { printf '\n%s\n\n' "$bold$cyan$1$off"; }
block_end() {
    echo "$bold$yellow$(echo "$title" | sed 's/./=/g')$off"
    last=line
    gap
}

# Print the help, which is the "Usage" part at the top of this file, and stop.
show_help() {
    sed -n '/^# Usage/,/^$/s/^# \{0,1\}//p' "$0"
    PLAIN=yes  # so nothing comes after it
    exit 0
}

# While a command changes things, a bar on the last line of the terminal shows the
# stage and the time. The rest scrolls above it. It is drawn again after each line
# and each key, so its clock stands still while a command runs. That way there is
# no second process that could stay behind.
bar=off      # on if this command has a bar
bar_size=""  # the window it was drawn for, or empty if it is not there
draw_bar() {
    # Inside $() the normal output is not the terminal.
    [ "$bar" = on ] && [ -t 1 ] || return 0
    if ! window_size || [ "$height" -lt 10 ] || [ "$width" -lt 40 ]; then
        clear_bar
        return 0
    fi
    if [ "$size" != "$bar_size" ]; then
        clear_bar
        # Make room below the cursor, and let only the lines above the last one
        # scroll. "Esc 7" and "Esc 8" remember and restore where the cursor is.
        printf '\033D\0337\033[1;%sr\0338\033[A' $((height - 1))
        bar_size="$size"
    fi
    text=" ${stage:-Start} ($(took "${stage_start:-$start}")) | Total $(took "$start")"
    printf "\0337\033[%s;1H\033[1;97;44m%-$((width - 1)).$((width - 1))s\033[0m\033[K\0338" "$height" "$text"
}

# Take the bar away, and let the whole window scroll again.
clear_bar() {
    [ -z "$bar_size" ] || printf '\0337\033[r\0338\033[J'
    bar_size=""
}

# Read the size of the window into "size", "height" and "width".
window_size() {
    size="$({ stty size < /dev/tty; } 2>/dev/null)" || return 1
    height="${size% *}"
    width="${size#* }"
}

# ---------------------------------------------------------------------------
# The short command
# ---------------------------------------------------------------------------

# Succeeds only if the short command is there, and is our own link.
our_link() { [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$SCRIPT" ]; }

# Put what a person can type to run this script into "me": the short command, or the
# full path if the short one is not there or means something else.
find_me() {
    me="$SCRIPT"
    if our_link && [ "$(command -v tailscale-unifi-access)" = "$LINK" ]; then me=tailscale-unifi-access; fi
}
find_me

# Make the short command if it is missing. It never replaces anything, and a problem
# here never stops a command. Then "link_problem" says what is wrong.
make_link() {
    link_problem=""
    if our_link; then
        return 0
    elif [ ! -d "$LINKS" ]; then
        link_problem="There is no folder '$LINKS'."
    elif [ -e "$LINK" ] || [ -L "$LINK" ]; then
        link_problem="'$LINK' is there already, and is not ours."
    elif other="$(command -v tailscale-unifi-access)"; then
        link_problem="There is another command with that name: '$other'."
    elif ! run ln -s "$SCRIPT" "$LINK" 2>/dev/null; then
        link_problem="Could not make the link '$LINK'."
    fi
    find_me
}

# ---------------------------------------------------------------------------
# Choosing and loading networks
# ---------------------------------------------------------------------------

# Succeeds only for an IPv4 range such as 192.168.20.0/24.
# Each part must be 0-255 and the prefix 8-32, so 0.0.0.0/0 is refused.
valid_cidr() {
    echo "$1" | awk -F'[./]' '
        !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/ { exit 1 }
        { for (i = 1; i <= 4; i++) if ($i > 255) exit 1
          if ($5 < 8 || $5 > 32) exit 1 }'
}

# Read the saved choice into LIMIT and NETS.
#   "all"            no limit: NETS becomes every local network there is now, so
#                    a new network gets access the next time the timer runs.
#   a list of them   limit: NETS is that list, and all others are blocked.
# Each network is checked before it is used in a firewall rule, in case the file
# was edited by hand. NETS is empty if there is no limit and no network was found.
load() {
    [ -s "$CONF" ] || die "no networks saved, run: $me install"
    if [ "$(cat "$CONF")" = all ]; then
        LIMIT=no
        NETS="$(local_nets | cut -d ' ' -f 1)"
    else
        LIMIT=yes
        NETS="$(cat "$CONF")"
    fi
    for net in $NETS; do valid_cidr "$net" || die "bad network in '$CONF': '$net'"; done
    debug "Read '$CONF': limit=$LIMIT, networks:" $NETS
}

# Find the UniFi name of a bridge, for example: net_name br20 -> Personal
# Linux knows only the bridge. The name comes from UniFi's API if find_names could
# read it. If not, UniFi also puts it in its DHCP settings, as
# "net_Personal_br20_192-168-20-0-24". Prints nothing if there is no name there,
# for example when DHCP is off for that network.
net_name() {
    api_name="$(printf '%s\n' "$names" | sed -n "s/^$1 //p" | head -n 1)"
    if [ -n "$api_name" ]; then printf '%s\n' "$api_name"; return 0; fi
    grep -rhoE "net_[^,:=]+_$1_[0-9-]+" "$RUN"/dnsmasq* 2>/dev/null |
        sed "s/^net_//; s/_$1_[0-9-]*\$//" | sort -u | head -n 1
}

# List the gateway's local networks, one per line, name last because it can have
# spaces: "192.168.20.0/24 br20 Personal". A network with no name is called
# "Network #2", using its number in the list.
# UniFi puts local networks on bridges (br0, br20, ...), so keeping only "br"
# interfaces leaves out the internet side and Tailscale itself.
local_nets() {
    ip -4 route show scope link | awk '
        $1 ~ /\// { for (i = 2; i < NF; i++) if ($i == "dev" && $(i+1) ~ /^br/) print $1, $(i+1) }' | sort -u | {
        number=0
        while read -r net bridge; do
            number=$((number + 1))
            name="$(net_name "$bridge")"
            echo "$net $bridge ${name:-Network #$number}"
        done
    }
}

# Draw a table from tab-separated lines: table "$lines". The first line is the
# header. An empty value shows as <none>.
# All lines are read first, so each column can be as wide as its longest value.
# Color goes around a cell that is already filled up, so the columns stay lined up.
table() {
    printf '%s\n' "$1" | awk -F'\t' -v head="$bold$magenta" -v bad="$red" -v off="$off" '
        NR == 1 { cols = NF }
        { for (i = 1; i <= cols; i++) { cell[NR, i] = $i == "" ? "<none>" : $i
          if (length(cell[NR, i]) > width[i]) width[i] = length(cell[NR, i]) } }
        END {
            for (r = 1; r <= NR; r++) {
                row = ""
                for (i = 1; i <= cols; i++) {
                    text = i < cols ? sprintf("%-" (width[i] + 2) "s", cell[r, i]) : cell[r, i]
                    if (r > 1 && cell[r, i] ~ /^(FAIL|Failed|Stopped|Blocked)$/) text = bad text off
                    row = row text
                }
                print "  " (r == 1 ? head row off : row)
            }
        }'
    last=line
}

# Every change is a task, and the tasks are shown in one table at the end:
#   begin "Rules applied"   this task starts now
#   finish [status]         it is over, "Done" if no status is given
#   show_tasks              print the table
# If the script stops halfway, "at_exit" prints the table and shows which task
# did not finish.
task=""
tasks=""
changed=no   # yes once the first change starts
halfway=no   # yes while the rules are being changed
terminal=""  # the terminal settings to put back, while single keys are read
cursor=""    # what to print to show the cursor again, while it is hidden
begin() { task="$1"; changed=yes; }
finish() {
    tasks="$tasks$(printf '%s\t%s' "$task" "${1:-Done}")
"
    task=""
}
show_tasks() {
    gap
    table "$(printf 'Task\tStatus\n%s' "$tasks")"
    gap
    tasks=""
}

# After reading single keys, make the terminal work as it did before.
put_terminal_back() {
    [ -z "$terminal" ] || stty "$terminal"
    printf '%s' "$cursor"
    terminal=""
    cursor=""
}

# This runs at every end of the script, good or bad. The status is saved first,
# because a closed terminal cannot show anything any more.
at_exit() {
    code=$?
    set +e
    trap '' HUP INT QUIT TERM
    put_terminal_back
    clear_bar
    bar=off
    [ "$halfway" = no ] || write_status failed
    # The timer, and "status" in a pipe, have no one to tell. In the menu, each
    # command has told its own result already.
    [ "$PLAIN" = no ] || exit "$code"
    if [ "$in_menu" = yes ]; then
        [ "$last" != open ] || echo
        exit "$code"
    fi
    why=""
    case "$code" in
        129) why="A closed terminal stopped this" ;;
        130) why="You stopped this with Ctrl-C" ;;
        131) why="You stopped this with Ctrl-\\" ;;
        143) why="A TERM signal stopped this" ;;
        *) [ "$said_no" = no ] || why="You stopped this" ;;
    esac
    if [ -n "$task" ]; then
        if [ -n "$why" ]; then finish Stopped; else finish Failed; fi
    fi
    [ -z "$tasks" ] || show_tasks
    [ "$code" -ne 0 ] || end_section
    [ -n "$why" ] || show_newer
    gap
    look_at_clock
    after="after '$(took "$start")'${stage:+, in '$stage'}"
    if [ "$code" -eq 0 ]; then
        success "Finished in '$(took "$start")'."
    elif [ -z "$why" ]; then
        error "Failed $after, with exit code '$code'."
    elif [ "$changed" = no ]; then
        warn "$why $after. Nothing was changed."
    else
        warn "$why $after. What is Done in the table stays. Run it again for the rest."
    fi
    exit "$code"
}
trap at_exit EXIT
# Without these, a stop from outside would skip "at_exit".
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 131' QUIT
trap 'exit 143' TERM

# Show a question. The answer is typed right behind it.
question() {
    printf '%s ' "$bold$cyan==>$off $bold$1$off"
    last=open
}

# Read what was typed into "answer". Stop if there is no more input.
read_answer() {
    read -r answer || { echo; last=line; die "no answer, nothing changed"; }
    # Only a terminal shows the Enter that was typed.
    [ -t 0 ] || echo
    last=line
}

# Ask a yes or no question: yes_no "question". Enter means no.
# With yes_no "question" yes, Enter means yes.
# After anything unclear it asks again, so a typing mistake never picks an answer.
yes_no() {
    default="${2:-no}"
    choices="y/N"
    [ "$default" = no ] || choices="Y/n"
    gap
    while :; do
        question "$1 ($choices):"
        read_answer
        case "${answer:-$default}" in
            [Yy] | [Yy][Ee][Ss]) return 0 ;;
            [Nn] | [Nn][Oo]) return 1 ;;
            *) error "Answer y for yes or n for no, not '$answer'." ;;
        esac
    done
}

# Ask the last question with two buttons side by side, yes and no:
#   confirm "question" "label of yes" default
# The other button is Cancel. If this terminal cannot do it, the answer is typed.
confirm() {
    if pick_button "$@"; then [ "$picked" = yes ]; else yes_no "$1" "$3"; fi
}

# Put the picked button into "picked": yes or no. y and n only move to a button, so
# a typed "y" or "yes" with Enter works too, and leaves no key behind.
# Returns an error if this terminal cannot do it.
pick_button() {
    can_point && window_fits 6 && single_keys || return 1
    gap
    picked="$3"
    while :; do
        look_at_clock
        draw_bar
        window_fits 6 || { put_terminal_back; return 1; }
        draw_over "$(buttons "$1" "$2")"
        read_press
        case "$press" in
            "${esc}[D" | "${esc}OD" | [Yy]) picked=yes ;;
            "${esc}[C" | "${esc}OC" | [Nn]) picked=no ;;
            "$enter" | "$new_line") break ;;
            "$ctrl_d") die "no answer, nothing changed" ;;
        esac
    done
    put_terminal_back
    # Only the question and the answer stay.
    erase_screen
    question "$1"
    if [ "$picked" = yes ]; then echo "$2"; else echo Cancel; fi
    last=line
}

# Print the question, its buttons and the keys: buttons "question" "label of yes"
buttons() {
    lit=""
    [ -z "$off" ] || lit="${esc}[1;97;44m"
    echo "$bold$cyan==>$off $bold$1$off"
    if [ "$picked" = yes ]; then
        echo "  $lit> [$2] $off     [Cancel]"
    else
        echo "    [$2]   $lit> [Cancel] $off"
    fi
    printf "$dim%.${width}s$off\n" "[Left/Right] Move   [Enter] Select"
}

# Turn the --allow list into NETS, for example "Main, 192.168.20.0/24".
# Each item must match exactly one network. Capital letters do not matter.
pick_allowed() {
    rest="$ALLOW,"
    while [ -n "$rest" ]; do
        # Take the part before the first comma, without spaces around it.
        want="$(echo "${rest%%,*}" | sed 's/^ *//; s/ *$//')"
        rest="${rest#*,}"
        [ -n "$want" ] || continue
        net="$(echo "$list" | awk -v want="$want" '
            { name = $0; sub(/^[^ ]+ [^ ]+ /, "", name)
              if ($1 == want || $2 == want || tolower(name) == tolower(want)) print $1 }')"
        [ -n "$net" ] || die "no network called '$want', nothing changed"
        [ "$(echo "$net" | wc -l)" -eq 1 ] ||
            die "more than one network is called '$want', use its address range, nothing changed"
        NETS="$NETS $net"
    done
}

# Turn an answer such as "1,3" or "all" into LIMIT and NETS. The numbers are the
# ones in the table. After a wrong answer it says why, and returns an error.
pick_numbers() {
    LIMIT=no
    NETS=""
    case "$1" in
        [Aa][Ll][Ll]) return 0 ;;
        *[!0-9,\ ]*) error "Type numbers such as 1,3, or all, not '$1'."; return 1 ;;
    esac
    LIMIT=yes
    for number in $(echo "$1" | tr ',' ' '); do
        net="$(echo "$list" | awk -v number="$number" 'NR == number + 0 { print $1 }')"
        [ -n "$net" ] || { error "There is no network with number '$number'."; return 1; }
        NETS="$NETS $net"
    done
    [ -n "$NETS" ] || { error "Type at least one number such as 1,3, or all."; return 1; }
}

# Look up the choice of an earlier install.
#   before       that choice as an answer, such as "1,2" or "all". Empty if there
#                is none, or if one of its networks is gone.
#   before_text  the same, with the names of the networks
#   gone         the saved ranges that are not on this gateway any more
find_before() {
    before=""
    before_text=""
    gone=""
    [ -s "$CONF" ] || return 0
    if [ "$(cat "$CONF")" = all ]; then
        before=all
        before_text="all networks"
        return 0
    fi
    for net in $(cat "$CONF"); do
        # The number and the name of this range in the list.
        found="$(echo "$list" | awk -v net="$net" '
            $1 == net { number = NR; sub(/^[^ ]+ [^ ]+ /, ""); print number, $0; exit }')"
        if [ -z "$found" ]; then gone="${gone:+$gone, }'$net'"; continue; fi
        before="${before:+$before,}${found%% *}"
        before_text="${before_text:+$before_text, }'${found#* }'"
    done
    [ -z "$gone" ] || before=""
}

# Say how to choose again, after a saved range is gone.
choose_again() {
    block_start "Run this to choose the networks again"
    block_command "$me install"
    echo "It will:"
    echo "  1. Show the networks that are on this gateway now."
    echo "  2. Ask which of them may use Tailscale."
    block_end
}

# Say which saved ranges are gone, if any.
warn_gone() {
    [ -z "$gone" ] || warn "Allowed before, but not on this gateway any more: $gone. Choose again."
}

# Ask which networks may use Tailscale, with a table where arrow keys move and
# Space ticks. It looks and works like the lists in febkosq8/utils-scripts. Enter
# puts the choice into LIMIT and NETS. The saved choice is ticked at the start, so
# Enter alone never gives access to more networks than before.
# Returns an error if this terminal cannot do it. Then ask_networks takes over.
#   ticked  the numbers of the ticked networks, such as " 1 3 ", or " all "
#   at      the row with the pointer. The row after the networks is "all".
tick_networks() {
    count="$(echo "$list" | wc -l | tr -d ' ')"
    # The networks and 8 more lines. One of those is for the bar.
    can_point && window_fits $((count + 8)) || return 1

    info "Tick 'All' only if every network may use Tailscale, even guest networks and ones you add later."
    warn_gone
    gap
    question "Networks that may use Tailscale"
    echo
    last=line
    single_keys || return 1

    ticked=" $(echo "$before" | tr ',' '\n' | grep . | sort -nu | tr '\n' ' ')"
    at=1
    note=""
    while :; do
        look_at_clock
        draw_bar
        window_fits $((count + 8)) || { put_terminal_back; return 1; }
        draw_over "$(tick_table)"
        note=""
        read_press
        case "$press" in
            "${esc}[A" | "${esc}OA") at=$((at > 1 ? at - 1 : count + 1)) ;;
            "${esc}[B" | "${esc}OB") at=$((at <= count ? at + 1 : 1)) ;;
            " ") tick_row ;;
            # Every network that is there now. This is still a limit.
            [Aa]) ticked=" $(echo "$list" | awk '{ printf "%s ", NR }')" ;;
            [Cc]) ticked=" " ;;
            "$enter" | "$new_line")
                [ "$ticked" = " " ] || break
                note="Nothing is ticked. Tick at least one row first." ;;
            "$ctrl_d") die "no answer, nothing changed" ;;
        esac
    done
    put_terminal_back
    # Without the spaces around it.
    pick_numbers "$(echo $ticked)"
}

# What some keys send.
enter="$(printf '\r')"
ctrl_d="$(printf '\004')"
new_line="
"

# See if a person can move in a list here, with keys that this terminal knows.
can_point() {
    [ -t 0 ] && [ -t 1 ] || return 1
    case "${TERM:-dumb}" in dumb | unknown) return 1 ;; esac
}

# See if this many lines fit in the window: window_fits 12. A terminal that does not
# know its size says 0, so nothing fits.
window_fits() {
    window_size && [ "$width" -ge 40 ] && [ "$height" -ge "$1" ]
}

# Read single keys from now on, with the cursor hidden. put_terminal_back ends it.
# A read ends after a second without a key, so a stop never waits for one.
# Ctrl-Z is off, because it would leave the terminal like this.
single_keys() {
    terminal="$(stty -g)" || return 1
    cursor="${esc}[?25h"
    printf '%s' "${esc}[?25l"
    screen=""
    stty -echo -icanon min 0 time 10 susp undef || { put_terminal_back; return 1; }
}

# Read one key press into "press". Arrow and other special keys send several
# characters, such as Esc [ A. They are read to the end, so that the last one never
# counts as a letter.
read_press() {
    press=""
    while :; do
        # The x keeps a new line, which $() would drop.
        char="$(dd bs=1 count=1 2>/dev/null; echo x)"
        char="${char%x}"
        if [ -z "$char" ]; then
            [ -t 0 ] || die "no answer, nothing changed"
            press=""  # a second without a key, so a lone Esc is over
            continue
        fi
        press="$press$char"
        case "$press" in
            "$esc$esc") press="$esc" ;;
            "$esc" | "${esc}O" | "${esc}[" | "${esc}["*[0-9\;\[]) ;;
            *) return 0 ;;
        esac
    done
}

# Tick the row with the pointer, or untick it. "All" and single networks never go
# together, so ticking one takes the other away.
tick_row() {
    row="$at"
    [ "$at" -le "$count" ] || row=all
    case "$ticked" in
        *" $row "*) ticked="${ticked%%" $row "*} ${ticked#*" $row "}" ;;
        " all ") ticked=" $row " ;;
        *) if [ "$row" = all ]; then ticked=" all "; else ticked="$ticked$row "; fi ;;
    esac
}

# Draw this text over the one before it: draw_over "$text"
draw_over() {
    erase_screen
    screen="$1"
    printf '%s\n' "$screen"
}

# Take away what draw_over drew.
erase_screen() {
    [ -n "$screen" ] || return 0
    # In a window that got narrower, the old lines take more room. Some versions of
    # awk count bytes, so the thin line becomes plain characters first.
    # shortcut: this expects a terminal that wraps old lines again. Most do.
    old_lines="$(printf '%s' "$screen" | sed "s/$esc\[[0-9;]*m//g; s/─/-/g" |
        awk -v width="$width" '{ n += length($0) > width ? int((length($0) - 1) / width) + 1 : 1 } END { print n + 0 }')"
    # Go up and take these lines out. What is below them stays, such as the bar.
    printf '%s' "${esc}[${old_lines}A${esc}[${old_lines}M"
    screen=""
}

# Print the table with the boxes, and the keys below it. No line is wider than the
# window. A long network name ends in "...".
tick_table() {
    echo "$list" | awk -v at="$at" -v ticked="$ticked" -v width="$width" -v note="$note" \
        -v head="$bold$magenta" -v dim="$dim" -v cyan="$cyan" -v red="$red" -v off="$off" '
        function max(a, b) { return a > b ? a : b }
        function cells(number, name, net, bridge) {
            if (length(name) > names) name = substr(name, 1, names - 3) "..."
            return substr(sprintf("%-" numbers "s  %-" names "s  %-" nets "s  %s", number, name, net, bridge), 1, width - 8)
        }
        function row(value, text) {
            print (++r == at ? cyan "  >" off : "   ") " [" (index(ticked, " " value " ") ? cyan "x" off : " ") "] " text
        }
        BEGIN { names = 4; nets = 7; bridges = 6 }
        { net[NR] = $1; bridge[NR] = $2; sub(/^[^ ]+ [^ ]+ /, ""); name[NR] = $0
          names = max(names, length($0)); nets = max(nets, length(net[NR])); bridges = max(bridges, length(bridge[NR])) }
        END {
            numbers = length(NR)
            room = width - 8 - numbers - nets - bridges - 6
            # In a narrow window the names need the room more than the bridges do.
            if (room < 10 && names > room) {
                room += bridges + 2
                for (i = 1; i <= NR; i++) bridge[i] = ""
                narrow = 1
            }
            names = max(4, names > room ? room : names)
            print "        " head cells("#", "Name", "Network", narrow ? "" : "Bridge") off
            for (i = 1; i <= NR; i++) row(i, cells(i, name[i], net[i], bridge[i]))
            row("all", "All, also networks you add later")
            print dim substr("[Up/Down] Move   [Space] Select   [Enter] Accept", 1, width) off
            print dim substr("[A] Select all listed   [C] Clear all selection", 1, width) off
            if (note != "") print red "[ERROR]" off " " substr(note, 1, width - 8)
        }'
}

# Ask the same with typed numbers from the table of show_networks. A saved choice
# is the default. A first install has no default.
ask_networks() {
    info "'all' means guest and IoT networks too, and networks you add later."
    warn_gone
    [ -z "$before" ] || info "Allowed now: $before_text. Press Enter to keep that."
    gap
    while :; do
        question "Networks that may use Tailscale, such as 1,3, or all${before:+ [$before]}:"
        read_answer
        ! pick_numbers "${answer:-$before}" || return 0
    done
}

# Show the local networks, with the numbers for ask_networks.
show_networks() {
    gap
    echo "Local networks:"
    table "$(
        printf '#\tName\tNetwork\tBridge\n'
        number=0
        echo "$list" | while read -r net bridge name; do
            number=$((number + 1))
            printf '%s\t%s\t%s\t%s\n' "$number" "$name" "$net" "$bridge"
        done
    )"
    gap
}

# Print a line for each network with its number, name, range and if it is allowed.
access_rows() {
    number=0
    echo "$list" | while read -r net bridge name; do
        number=$((number + 1))
        access=Blocked
        [ "$LIMIT" = yes ] || access=Allowed
        case " $NETS " in (*" $net "*) access=Allowed ;; esac
        printf '%s\t%s\t%s\t%s\n' "$number" "$name" "$net" "$access"
    done
}

# Show everything that was chosen on one page, before the last question. What needs
# a second look is in yellow. The API key itself is never shown.
show_review() {
    later=Blocked
    warnings=""
    if [ "$LIMIT" = no ]; then
        later=Allowed
        warnings="Every network gets access, even guest networks and ones you add later.
"
    fi

    policy="Left as it is"
    if [ "$dns" = failed ]; then
        policy=Skipped
        warnings="${warnings}DNS is skipped. $reason
"
    elif [ "$dns" = yes ]; then
        case "$current" in
            "") policy="Will be added for '$domain'" ;;
            "$TS_DNS") policy="Already there for '$domain'" ;;
            *) warnings="${warnings}UniFi forwards '$domain' to '$current', so no DNS policy is added.
" ;;
        esac
    fi

    # The same choices as in save_key, which only runs for DNS.
    saved_key="Not saved"
    if [ "$dns $SAVE_KEY" = "yes yes" ]; then
        saved_key="Will be saved on this gateway"
    elif [ "$dns $old_key" = "yes yes" ]; then
        saved_key="Not saved, and the old one is removed"
    elif [ -s "$KEYFILE" ]; then
        saved_key="Saved on this gateway"
        [ "$old_key" = no ] || saved_key="Saved, but it does not work"
    fi

    gap
    echo "Review your choice:"
    table "$(
        printf 'Tailscale\tName\tNetwork\n'
        # The allowed ones first.
        access_rows | awk -F'\t' '{ print $4 "\t" $2 "\t" $3 }' | sort -s -k 1,1
    )"
    gap
    table "$(printf 'Setting\tChoice\n%s\t%s\n%s\t%s\n%s\t%s' "Networks added later" "$later" \
        "DNS policy" "$policy" "API key" "$saved_key")"
    gap
    [ -z "$warnings" ] || { printf '%s' "$warnings" | sed "s/^/  $yellow! /; s/\$/$off/"; last=line; }
}

# Ask which local networks may use Tailscale, and ask for a final yes. The answers
# end up in LIMIT (yes or no) and NETS (the allowed networks). Nothing is saved or
# changed in here.
ask() {
    debug_run ip -4 route show scope link
    list="$(local_nets)"
    [ -n "$list" ] || die "no local networks found"

    LIMIT=no
    NETS=""
    if [ "$ALLOW" = all ]; then
        show_networks # no limit, as asked for with --allow
    elif [ -n "$ALLOW" ]; then
        show_networks
        LIMIT=yes
        pick_allowed
        [ -n "$NETS" ] || die "--allow has no networks, nothing changed"
    else
        find_before
        if [ "$YES" = no ]; then
            if ! tick_networks; then
                show_networks
                ask_networks
            fi
        elif show_networks && [ -n "$gone" ]; then
            choose_again
            die "allowed before, but not on this gateway any more: $gone. Use --allow to choose again, nothing changed"
        else
            info "Keeping the networks you chose before: $before_text."
            pick_numbers "$before"
        fi
    fi

    # Show what will happen to every network, not only the allowed ones.
    if [ "$YES" = no ] && [ -t 0 ] && [ -t 1 ]; then
        show_review
        confirm "Set it up like this?" Install yes || say_no
        return 0
    fi
    gap
    echo "Your choice:"
    table "$(printf '#\tName\tNetwork\tTailnet access\n'; access_rows)"
    gap
    if [ "$LIMIT" = yes ]; then
        info "Networks you add later are blocked until you allow them."
    else
        info "Networks you add later get access too."
    fi

    if [ "$YES" = yes ]; then
        info "Confirmed with --yes."
        return 0
    fi
    # Enter or y goes on. Only n stops here.
    yes_no "Set it up like this?" yes || say_no
}

# ---------------------------------------------------------------------------
# Status file
# ---------------------------------------------------------------------------

# Save a record of this run. $1 is the state: active, failed or disabled.
# It is written to a temporary file and then moved into place, so nothing ever
# reads a half-written file.
write_status() {
    will "Writing the file '$STATUS'."
    {
        echo "version=$VERSION"
        echo "state=$1"
        echo "last_run=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        # The saved choice, with all networks on one line.
        echo "allowed_networks=$([ ! -f "$CONF" ] || tr '\n' ' ' < "$CONF" | sed 's/ $//')"
    } > "$STATUS.new"
    mv "$STATUS.new" "$STATUS"
}

# Print one value from the status file, for example: saved version
saved() { sed -n "s/^$1=//p" "$STATUS"; }

# Show the status file as a table. Two arguments make one more row: name and value.
# The file has the time as 2026-12-25T17:05:04Z, which is shown as
# 25-Dec-2026 17:05:04 UTC.
show_status() {
    last_run="$(saved last_run | awk -F'[-T:Z]' '
        NF < 6 { print; next }
        { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", month, " ")
          print $3 "-" month[$2 + 0] "-" $1 " " $4 ":" $5 ":" $6 " UTC" }')"
    table "$(
        printf 'Setting\tNow\n'
        printf '%s\t%s\n' Version "$(saved version)" State "$(saved state)" "Last run" "$last_run" \
            "Allowed networks" "$(saved allowed_networks | sed 's/ /, /g')" ${1:+"$1" "$2"}
    )"
    gap
}

# Ask GitHub for the latest release. "latest" is its version, or empty if that did
# not work. "newer" is the same, but only if it is newer than this script.
# GitHub sends ".../releases/latest" on to ".../releases/tag/v1.2.3", so the
# version is read from that address, with nothing to download.
find_latest() {
    newer=""
    latest="$(curl -fsS --max-time 5 -o /dev/null -w '%{redirect_url}' "$REPO/releases/latest" 2>/dev/null)" || latest=""
    debug "Latest release, from $REPO/releases/latest: ${latest:-no answer}"
    latest="${latest##*/tag/v}"
    case "$latest" in "" | *[!0-9.]*) latest=""; return 0 ;; esac
    # "sort -V" sorts by version number, so 0.10.0 comes after 0.9.0.
    newest="$(printf '%s\n' "$VERSION" "$latest" | sort -V | tail -n 1)"
    [ "$newest" = "$VERSION" ] || newer="$latest"
}

# Say if there is a newer release than this script. It only tells, and never
# updates anything or fails the command.
show_update() {
    find_latest
    if [ -z "$latest" ]; then
        warn "Could not check for a newer version."
    elif [ -n "$newer" ] && [ "$PLAIN" = yes ]; then
        info "Update available: '$latest', and this is '$VERSION'. See $REPO/blob/main/docs/management.md#upgrading"
    elif [ -n "$newer" ]; then
        info "Update available: '$latest', and this is '$VERSION'. The end of this run says how to get it."
    elif [ "$latest" != "$VERSION" ]; then
        info "Up to date: '$VERSION' is newer than the latest release, '$latest'."
    # An install may still have to replace an older version.
    elif [ "$command" = install ]; then
        info "Installing version '$VERSION', the latest release."
    else
        info "Up to date: '$VERSION' is the latest release."
    fi
}

# At the end of a run, say how to get the newer release. Without a saved choice,
# the installer has to ask, so "--yes" would not work.
show_newer() {
    [ -n "$newer" ] && [ "$command" != uninstall ] || return 0
    options=" -s -- --yes"
    choice="Keep the networks you chose before, and ask nothing."
    [ -s "$CONF" ] || { options=""; choice="Ask which networks may use Tailscale."; }
    block_start "Run this on the gateway to update to version '$newer'"
    block_command "curl -fsSL $REPO/releases/latest/download/install.sh | sh$options"
    echo "It will:"
    echo "  1. Download the new version, and check that it is complete."
    echo "  2. $choice"
    echo "  3. Turn everything on with the new version, and test each part."
    block_end
}

# Check that this gateway can work with this script, one row per check.
# Returns an error if any row says No, except the tailnet name, which is only
# needed for the DNS policy.
#   UniFi OS    version 2 or later, the same as tailscale-unifi needs.
#   TUN mode    the mode with a tailscale0 interface, which the rules need.
sanity() {
    section "Sanity check"
    debug_run ubnt-device-info firmware_detail
    debug_run tailscale version
    debug_run ip link show $IFACE
    sane=0
    fix=""   # how to solve the first problem
    rows=""  # the table, one line per check
    # add "check" "found" "OK?": adds a row. A fourth value is a fix, and means
    # that this problem stops the install.
    add() {
        rows="$rows$(printf '%s\t%s\t%s' "$1" "$2" "$3")
"
        [ -n "${4:-}" ] || return 0
        sane=1
        [ -n "$fix" ] || fix="$4"
    }

    if [ "$(id -u)" = 0 ]; then
        add "Root user" Yes Yes
    else
        add "Root user" No No "Run this as root on the gateway."
    fi

    if command -v ubnt-device-info >/dev/null 2>&1; then
        model="$(ubnt-device-info model 2>/dev/null | head -n 1)" || model=""
        add "UniFi device" "${model:-Unknown model}" Yes
    else
        add "UniFi device" "Not found" No "Run this on a UniFi gateway."
    fi

    find_os
    if [ -z "$os" ]; then
        add "UniFi OS" "Not found" Unknown
    elif [ "${os%%.*}" -lt 2 ]; then
        add "UniFi OS" "$os" "No, needs 2 or later" "Update UniFi OS to version 2 or later first."
    else
        add "UniFi OS" "$os" Yes
    fi

    ts="$(tailscale version 2>/dev/null | head -n 1)" || ts=""
    if [ -n "$ts" ]; then
        add "Tailscale" "$ts" Yes
    else
        add "Tailscale" "Not installed" No "Install Tailscale first: https://github.com/SierraSoftworks/tailscale-unifi"
    fi
    if tailscale status >/dev/null 2>&1; then
        add "Tailscale status" Connected Yes
    else
        add "Tailscale status" "Not connected" No "Connect Tailscale first, run: tailscale up"
    fi
    if ip link show $IFACE >/dev/null 2>&1; then
        add "TUN mode" On Yes
    else
        add "TUN mode" Off No "Switch to TUN mode first: https://github.com/SierraSoftworks/tailscale-unifi#switch-to-tun-mode"
    fi

    if find_domain; then
        add "Tailnet name" "$domain" Yes
    else
        add "Tailnet name" "Not found" "No, DNS is skipped"
    fi

    gap
    table "$(printf 'Check\tFound\tOK\n%s' "$rows")"
    gap
    [ -z "$fix" ] || info "$fix"
    return $sane
}

# Before asking anything, say what is already on this gateway.
# The status file says what the last run did. The rules are checked live as
# well, because UniFi may have cleared them since then.
show_current() {
    if [ -f "$STATUS" ]; then
        if iptables -w 5 -t mangle -C FORWARD -o $IFACE -j $GUARD 2>/dev/null; then
            block=on
        elif no_chain iptables mangle $GUARD; then
            block=off
        else
            block=unknown
        fi
        before_version="$(saved version)"
        if [ "$before_version" = "$VERSION" ]; then
            info "Version '$VERSION' is already installed. This is how it is set up now:"
        else
            info "Updating from version '$before_version' to '$VERSION'. This is how it is set up now:"
        fi
        gap
        show_status "Block now" "$block"
    else
        info "Not installed yet."
    fi
}

# Run "apply" and record how it went. If any step fails, the script exits early
# and "at_exit" records "failed".
run_apply() {
    halfway=yes
    apply
    # In this order, a stop while the status is written still saves "failed".
    write_status active
    halfway=no
}

# ---------------------------------------------------------------------------
# Firewall rules
# ---------------------------------------------------------------------------

# "-w 5" in each firewall command waits up to 5 seconds when another program, such
# as UniFi, is changing the firewall. Without it the command fails at once.

# Print our chains, in the form that iptables-restore reads:
#   ":CHAIN" creates the chain, or empties it if it is already there.
#
# NAT chain: "MASQUERADE" gives allowed traffic the gateway's own Tailscale
# address on its way out.
#
# Guard chain, only when access is limited, read from top to bottom:
#   1. Replies to connections that are already open: let through.
#   2. New connections from an allowed network: let through.
#   3. Everything else: drop.
# "RETURN" means "no objection here, carry on with the other rules".
#
# The guard is in the "mangle" table because that runs before the normal
# firewall ("filter") table, where Tailscale accepts this traffic itself.
rules_ipv4() {
    if [ "$LIMIT" = yes ]; then
        echo "*mangle"
        echo ":$GUARD - [0:0]"
        echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
        for net in $NETS; do echo "-A $GUARD -s $net -j RETURN"; done
        echo "-A $GUARD -j DROP"
        echo "COMMIT"
    fi
    echo "*nat"
    echo ":$NAT - [0:0]"
    for net in $NETS; do echo "-A $NAT -s $net -j MASQUERADE"; done
    echo "COMMIT"
}

# The allowed list is IPv4 only, so new IPv6 connections are all blocked.
# Without this, a blocked network could get through over IPv6.
rules_ipv6() {
    echo "*mangle"
    echo ":$GUARD - [0:0]"
    echo "-A $GUARD -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN"
    echo "-A $GUARD -j DROP"
    echo "COMMIT"
}

# Show the rules that come next, under a [RUN] line: rules_ipv4 | show_rules
show_rules() { if [ "$AUTO" = yes ]; then cat >/dev/null; else sed 's/^/        /'; fi; }

# A chain does nothing until a built-in chain jumps to it. Add that jump if it is
# missing, so there are no duplicates.
#   $1 command (iptables or ip6tables)   $2 table   $3 our chain
#   $4 where to add it: "-A POSTROUTING" at the end, "-I FORWARD 1" as the first
# "-o tailscale0" means only traffic going out to Tailscale is affected.
# Exit code 1 means that the jump is missing. Any other one is a real problem.
add_jump() {
    chain="${4#* }"
    result=0
    "$1" -w 5 -t "$2" -C "${chain%% *}" -o $IFACE -j "$3" 2>/dev/null || result=$?
    case "$result" in
        0) ;;
        1) run "$1" -w 5 -t "$2" $4 -o $IFACE -j "$3" ;;
        *) die "could not read the rules with '$1'" ;;
    esac
}

# Put all the rules in place. It is safe to run again and again.
apply() {
    load
    # Without this, a moment without networks would take everyone's access away.
    [ -n "$NETS" ] || die "no local networks found, the rules stay as they are"

    # "--noflush" leaves every other firewall rule alone. Each table changes in
    # one step, so a chain is never half built.
    will "iptables-restore -w 5 --noflush, with these rules:"
    rules_ipv4 | show_rules
    rules_ipv4 | iptables-restore -w 5 --noflush
    add_jump iptables nat $NAT "-A POSTROUTING"

    # With no limit, take away the block that an earlier choice may have left.
    if [ "$LIMIT" = no ]; then
        drop_guard
        no_guard || die "the old block is still there, or could not be checked"
        return 0
    fi

    # FORWARD is traffic passing through the gateway, not from the gateway.
    add_jump iptables mangle $GUARD "-I FORWARD 1"
    if command -v ip6tables-restore >/dev/null 2>&1; then
        will "ip6tables-restore -w 5 --noflush, with these rules:"
        rules_ipv6 | show_rules
        rules_ipv6 | ip6tables-restore -w 5 --noflush
        add_jump ip6tables mangle $GUARD "-I FORWARD 1"
    fi
}

# Succeeds only if our chain, and every jump to it, is really gone. If the rules
# cannot be read, nobody knows, so that is an error too.
#   $1 command (iptables or ip6tables)   $2 table   $3 our chain
no_chain() {
    rules="$("$1" -w 5 -t "$2" -S 2>/dev/null)" || return 1
    case "$rules" in *"$3"*) return 1 ;; esac
}

# Succeeds only if the block is gone, for IPv4 and IPv6.
no_guard() {
    no_chain iptables mangle $GUARD || return 1
    ! command -v ip6tables >/dev/null 2>&1 || no_chain ip6tables mangle $GUARD
}

# Remove one of our chains.
#   $1 command (iptables or ip6tables)   $2 table
#   $3 built-in chain that jumps to it   $4 our chain
# The order matters: a chain can be deleted only when nothing jumps to it and it
# is empty. Errors are ignored here. Use no_chain to see if it worked.
drop_chain() {
    ! no_chain "$1" "$2" "$4" || return 0
    while "$1" -w 5 -t "$2" -C "$3" -o $IFACE -j "$4" 2>/dev/null; do
        run "$1" -w 5 -t "$2" -D "$3" -o $IFACE -j "$4" 2>/dev/null || break
    done
    run "$1" -w 5 -t "$2" -F "$4" 2>/dev/null || true
    run "$1" -w 5 -t "$2" -X "$4" 2>/dev/null || true
}

# Remove the block, for IPv4 and IPv6.
drop_guard() {
    drop_chain iptables mangle FORWARD $GUARD
    ! command -v ip6tables >/dev/null 2>&1 || drop_chain ip6tables mangle FORWARD $GUARD
}

# Remove every rule this script made.
remove_rules() {
    drop_guard
    drop_chain iptables nat POSTROUTING $NAT
}

# ---------------------------------------------------------------------------
# Running at startup and every minute
# ---------------------------------------------------------------------------

# Write the two systemd files:
#   .service  runs "apply" once, at startup and when the timer asks. "auto" says
#             that no person ran it, so it does not look for updates.
#             RequiresMountsFor makes it wait until /data is ready. "After" only
#             sets the order at boot. "Wants" would start Tailscale again every
#             minute after someone stopped it.
#   .timer    starts the service 30 seconds after boot, then every 60 seconds.
#             Without AccuracySec, systemd may be up to a minute late.
#
# They are real files, not links into /data, because systemd reads them at boot
# before /data is ready.
write_units() {
    will "Writing the file '$UNITS/tailscale-unifi-access.service'."
    cat > "$UNITS/tailscale-unifi-access.service" <<UNIT
[Unit]
Description=Tailscale access for local networks
Documentation=$REPO
After=tailscaled.service
RequiresMountsFor=$DIR

[Service]
Type=oneshot
ExecStart=$SCRIPT apply auto

[Install]
WantedBy=multi-user.target
UNIT
    will "Writing the file '$UNITS/tailscale-unifi-access.timer'."
    cat > "$UNITS/tailscale-unifi-access.timer" <<UNIT
[Unit]
Description=Put the Tailscale access rules back if they go missing
Documentation=$REPO

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
AccuracySec=5s
Unit=tailscale-unifi-access.service

[Install]
WantedBy=timers.target
UNIT
}

# ---------------------------------------------------------------------------
# Forwarding Tailscale names in UniFi DNS
# ---------------------------------------------------------------------------

# Say how to add the DNS policy by hand.
dns_by_hand() {
    block_start "Add the DNS policy by hand in UniFi, if you want Tailscale names"
    echo "  1. Open UniFi Network > Settings > Policy Engine > Policy Table."
    echo "  2. Choose Create New Policy > DNS > Forward Domain."
    if [ -n "$domain" ]; then echo "  3. Fill in this domain:"; else echo "  3. Fill in your tailnet name as the domain, such as:"; fi
    block_command "${domain:-example-name.ts.net}"
    echo "  4. Fill in this DNS server:"
    block_command "$TS_DNS"
    echo "  5. Select Add."
    block_end
}

# Call the UniFi Network API on this gateway: unifi_api METHOD PATH [JSON]
# The key goes to curl through a pipe, because other programs can see command
# lines. "-k" accepts UniFi's self-signed certificate, which is fine here: the
# address is this gateway itself, so the call never leaves it.
unifi_api() {
    debug "UniFi API: $1 $API$2 ${3:-}"
    printf 'header = "X-API-KEY: %s"\n' "$key" |
        curl -sSfk --max-time "$api_wait" -K - -X "$1" -H 'Content-Type: application/json' \
            ${3:+-d "$3"} "$API$2"
}

# Succeeds if the key has only normal characters. Anything else could break out of
# the header line.
valid_key() {
    case "$key" in "" | *[!A-Za-z0-9._~+/=-]*) return 1 ;; esac
}

# Read the ID of the UniFi site into "site". A gateway normally has exactly one. Two
# would give two lines, which the pattern refuses.
find_site() {
    site="$(unifi_api GET "/sites?offset=0&limit=200" | jq -r '.data[].id')" || site=""
    case "$site" in "" | *[!A-Za-z0-9-]*) site=none; return 1 ;; esac
}

# Read the network names from UniFi into "names", one per line: "br20 Personal".
# UniFi names a bridge after the VLAN, and the default network (VLAN 1) is br0.
# Control characters and backslashes would break the tables, so they become spaces.
read_names() {
    command -v jq >/dev/null 2>&1 || return 1
    valid_key || return 1
    # The DNS step may have looked for the site already.
    [ -n "$site" ] || find_site || return 1
    [ "$site" != none ] || return 1
    found=""
    offset=0
    while :; do
        page="$(unifi_api GET "/sites/$site/networks?offset=$offset&limit=200")" || return 1
        found="$found$(printf '%s\n' "$page" | jq -r '
            .data[] | select(.vlanId != null and .name != null)
            | (if .vlanId <= 1 then "br0 " else "br\(.vlanId) " end)
              + (.name | gsub("[[:cntrl:]\\\\]+"; " ") | gsub("^ +| +$"; ""))')
" || return 1
        offset=$((offset + 200))
        [ "$offset" -lt "$(printf '%s\n' "$page" | jq -r '.totalCount // 0')" ] || break
    done
    [ -n "$(printf '%s' "$found" | tr -d '[:space:]')" ] || return 1
    names="$found"
}

# Use UniFi's own network names if there is an API key: the one from the DNS step or
# --api-key, or the saved one. Without a key, or if this does not work, the names
# come from the DHCP settings, so a problem here never stops the install.
find_names() {
    if [ -z "$key" ] && [ -s "$KEYFILE" ] && [ "$old_key" = no ]; then key="$(cat "$KEYFILE")"; fi
    if [ -z "$key" ]; then
        debug "No API key, so the network names come from the DHCP settings."
    elif read_names; then
        success "Read the network names from UniFi."
        debug "Network names: $(printf '%s' "$names" | tr '\n' ',')"
    else
        warn "Could not read the network names with the API key. Using the names from the DHCP settings."
    fi
}

# Print the server that our domain is forwarded to, or nothing if there is no
# such policy. "find_forward id" prints the ID of the policy instead. UniFi
# returns the policies in pages, so go through all of them.
find_forward() {
    offset=0
    while :; do
        page="$(unifi_api GET "/sites/$site/dns/policies?offset=$offset&limit=200")" || return 1
        echo "$page" | jq -r --arg d "$domain" --arg want "${1:-server}" '
            .data[] | select(.type == "FORWARD_DOMAIN" and .domain == $d)
            | if $want == "id" then .id else .ipAddress + (if .enabled == false then " (turned off)" else "" end) end' || return 1
        offset=$((offset + 200))
        [ "$offset" -lt "$(echo "$page" | jq -r '.totalCount // 0')" ] || break
    done
}

# Ask Tailscale for the tailnet name, so there is nothing to type.
# On a problem, "reason" says what went wrong.
find_domain() {
    command -v jq >/dev/null 2>&1 || { reason="jq is missing on this gateway."; return 1; }
    domain="$(tailscale status --json 2>/dev/null | jq -r '.MagicDNSSuffix // empty')" || domain=""
    case "$domain" in
        "" | *[!A-Za-z0-9.-]*) domain=""; reason="Could not read your tailnet name."; return 1 ;;
    esac
}

# Show enough of a key to recognize it: avxxxxxxxxda. A short one is hidden whole.
mask() {
    if [ ${#1} -lt 8 ]; then echo xxxxxxxx; return; fi
    echo "$1" | sed 's/^\(..\).*\(..\)$/\1xxxxxxxx\2/'
}

# Read a key into "key", showing an x for each character. The terminal normally
# gives a whole line at a time, so it is switched to one character at a time. If
# the user presses Ctrl+C, "at_exit" switches it back.
read_key() {
    key=""
    if [ ! -t 0 ]; then
        read -r key || key=""
        echo
        return 0
    fi
    terminal="$(stty -g)"
    stty -echo -icanon min 1 time 0
    backspace="$(printf '\b')"
    delete="$(printf '\177')"
    while :; do
        char="$(dd bs=1 count=1 2>/dev/null)"
        case "$char" in
            "") break ;;  # Enter
            "$backspace" | "$delete")
                [ -z "$key" ] || { key="${key%?}"; printf '\b \b'; } ;;
            *) key="$key$char"; printf x ;;
        esac
    done
    stty "$terminal"
    terminal=""
    echo
}

# Test the key by reading from UniFi, which changes nothing. This also fills in
# "site", and "current": where our domain is forwarded to now. On a problem,
# "reason" says what went wrong.
test_key() {
    valid_key || { reason="That does not look like an API key."; return 1; }
    find_site || { reason="The API key '$(mask "$key")' did not work, or there is not exactly one UniFi site."; return 1; }
    current="$(find_forward)" || { reason="The API key '$(mask "$key")' could not read the DNS policies."; return 1; }
    debug "UniFi site '$site' forwards '$domain' to: ${current:-<none>}"
}

# Get a UniFi API key that works. Run find_domain first. Nothing is changed.
# It takes the key from --api-key, then the saved file, and then asks for one.
# On a problem, "reason" says what went wrong.
prepare_dns() {
    if [ -n "$key" ]; then
        info "Using the API key you gave."
        test_key || return 1
        success "The API key works."
        return 0
    fi

    if [ -s "$KEYFILE" ]; then
        key="$(cat "$KEYFILE")"
        info "Using the saved API key, '$(mask "$key")'."
        if test_key; then success "The API key works."; return 0; fi
        old_key=yes
        key=""
        # Without questions, this is as far as it goes.
        [ "$YES" = no ] || return 1
        error "$reason"
    fi

    [ "$YES" = no ] || { reason="No API key, use --api-key."; return 1; }
    info "Paste a UniFi API key here."
    info "To make one: UniFi Network > Integrations (icon at the bottom left) > Create New API Key."
    info "It is only used on this gateway."
    gap
    # Ask again after a key that does not work.
    while :; do
        question "API key (shown as x, Enter to skip):"
        read_key
        last=line
        [ -n "$key" ] || { reason="No API key given."; return 1; }
        ! test_key || break
        error "$reason"
    done
    success "The API key works."

    # An uninstall removes the saved key, so there is nothing to ask.
    [ "$command" != uninstall ] || return 0
    if [ "$SAVE_KEY" = no ] &&
        yes_no "Save the API key on this gateway, so you do not have to paste it again?"; then
        SAVE_KEY=yes
    fi
}

# Save the key if the user chose to, or remove a saved key that stopped working.
# Only root can read the file: umask 077 makes it private from the start.
save_key() {
    if [ "$SAVE_KEY" = yes ]; then
        begin "API key saved"
        will "Writing the API key to the file '$KEYFILE'."
        (umask 077; printf '%s\n' "$key" > "$KEYFILE.new")
        mv "$KEYFILE.new" "$KEYFILE"
        finish
    elif [ "$old_key" = yes ]; then
        begin "Old API key removed"
        run rm -f "$KEYFILE"
        finish
    fi
}

# Look up the DNS policy with the saved key. The answer ends up in "policy": On,
# or what is wrong with it, or "Not checked" and a "reason".
look_up_dns() {
    policy="Not checked"
    find_domain || return 0
    [ -s "$KEYFILE" ] || { reason="No API key is saved, so the DNS policy was not checked."; return 0; }
    key="$(cat "$KEYFILE")"
    test_key || return 0
    case "$current" in
        "$TS_DNS") policy=On ;;
        "") policy=Missing ;;
        "$TS_DNS (turned off)") policy="Turned off" ;;
        *) policy="Other server" ;;
    esac
}

# Add the DNS policy that sends Tailscale names to Tailscale's DNS server.
# Run prepare_dns first. It never adds a second policy, and never changes one
# that is already there.
add_dns() {
    begin "DNS policy for $domain"
    if [ "$current" = "$TS_DNS" ]; then finish "Already there"; return 0; fi
    if [ -n "$current" ]; then
        reason="UniFi already forwards '$domain' to '$current'. Left as it is."
        finish "Not added"
        return 1
    fi

    # Adding it can pause DNS on the gateway for a second or two.
    will "Adding a DNS policy in UniFi: '$domain' goes to '$TS_DNS'."
    unifi_api POST "/sites/$site/dns/policies" \
        "{\"type\":\"FORWARD_DOMAIN\",\"enabled\":true,\"domain\":\"$domain\",\"ipAddress\":\"$TS_DNS\"}" >/dev/null ||
        { reason="UniFi refused the DNS policy."; finish Failed; return 1; }
    # Read it back, so Added means that UniFi really saved it.
    current="$(find_forward)" || current=""
    [ "$current" = "$TS_DNS" ] || { reason="Could not confirm that UniFi saved the DNS policy."; finish Failed; return 1; }
    finish Added
}

# Remove the DNS policy again. Run prepare_dns first. It only removes a policy
# that sends our tailnet name to Tailscale's DNS server, and nothing else.
remove_dns() {
    begin "DNS policy for $domain"
    case "$current" in
        "") finish "Not there"; return 0 ;;
        "$TS_DNS" | "$TS_DNS (turned off)") ;;
        *) reason="UniFi forwards '$domain' to another server."; finish "Not removed"; return 1 ;;
    esac
    id="$(find_forward id)" || id=""
    case "$id" in
        "" | *[!A-Za-z0-9-]*) reason="Could not find the DNS policy."; finish Failed; return 1 ;;
    esac
    will "Removing the DNS policy for '$domain' in UniFi."
    unifi_api DELETE "/sites/$site/dns/policies/$id" >/dev/null ||
        { reason="UniFi refused to remove the DNS policy."; finish Failed; return 1; }
    # Look again, so Removed means that it is really gone.
    current="$(find_forward)" || current=unknown
    [ -z "$current" ] || { reason="Could not confirm that the DNS policy is gone."; finish Failed; return 1; }
    finish Removed
}

# Ask before the uninstall whether to remove the DNS policy too. This needs an API
# key again, unless it was saved. The answer ends up in "dns": yes or no.
ask_remove_dns() {
    dns=no
    if [ "$YES" = yes ] && [ -z "$KEY_DNS" ]; then return 0; fi
    if ! find_domain; then
        warn "$reason The DNS policy is not removed."
    elif [ "$KEY_DNS" = yes ] ||
        yes_no "Remove the UniFi DNS policy for '$domain' too, using a UniFi API key?"; then
        if prepare_dns; then dns=yes; else warn "$reason The DNS policy is not removed."; fi
    fi
}

# Turning off also takes the block away, so say so if there is one.
warn_block() {
    if [ ! -s "$CONF" ] || [ "$(cat "$CONF")" = all ]; then return 0; fi
    if [ -f "$STATUS" ] && [ "$(saved state)" = disabled ]; then return 0; fi
    warn "The block goes too, so networks that are blocked now may be able to reach Tailscale."
}

# Ask at the start of the install whether to set up DNS too, and test the key
# right away. The answer ends up in "dns": yes, no or failed.
ask_dns() {
    dns=no
    [ "$WANT_DNS" != no ] || return 0
    if ! find_domain; then
        dns=failed
        warn "$reason Skipping DNS."
    else
        info "For names like 'my-device.$domain' to work, UniFi needs a DNS policy."
        if [ "$WANT_DNS" = yes ] ||
            yes_no "Add the UniFi DNS policy for '$domain', using a UniFi API key?"; then
            if prepare_dns; then dns=yes; else dns=failed; warn "$reason Skipping DNS."; fi
        fi
    fi
    gap
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

# Turn everything on with the saved networks.
# "enable" makes systemd start it at boot. "restart" runs it right now.
enable() {
    load
    begin "Startup files written"
    write_units
    run systemctl daemon-reload
    run systemctl --quiet enable tailscale-unifi-access.service
    run systemctl --quiet enable tailscale-unifi-access.timer
    finish
    begin "Short command"
    make_link
    if [ -z "$link_problem" ]; then
        finish
    else
        warn "The short command 'tailscale-unifi-access' was not made. $link_problem Use '$SCRIPT' instead."
        finish "Not made"
    fi
    begin "Rules applied"
    # The service shows nothing itself, so show here what it will do.
    if [ "$LIMIT" = yes ]; then
        will "The service puts these rules in place, and blocks all new IPv6 connections:"
    else
        will "The service puts these rules in place, and removes an older block:"
    fi
    rules_ipv4 | show_rules
    run systemctl restart tailscale-unifi-access.service
    debug_run iptables -w 5 -t nat -S $NAT
    [ "$LIMIT" = no ] || debug_run iptables -w 5 -t mangle -S $GUARD
    finish
    begin "Timer started"
    run systemctl restart tailscale-unifi-access.timer
    finish
}

# Turn everything off, but keep the files. The timer is stopped first, or it
# would put the rules straight back. This removes the block too.
disable() {
    begin "Timer stopped"
    run systemctl disable --now tailscale-unifi-access.timer 2>/dev/null || true
    run systemctl disable --now tailscale-unifi-access.service 2>/dev/null || true
    # Look again after each task, so Done means that it really worked.
    ! systemctl is-active tailscale-unifi-access.timer >/dev/null 2>&1 || die "could not stop the timer"
    finish
    begin "Access and block removed"
    halfway=yes
    remove_rules
    no_chain iptables nat $NAT || die "the access rules are still there, or could not be checked"
    no_guard || die "the block is still there, or could not be checked"
    write_status disabled
    halfway=no
    finish
}

# Show the status file, then test each part. Returns an error if any test fails.
check() {
    load
    bad=0
    results=""
    # row "name" "command": adds PASS if the command works, FAIL if not.
    row() {
        result=PASS
        eval "$2" >/dev/null 2>&1 || { result=FAIL; bad=1; }
        debug "$1: $2 -> $result"
        results="$results$(printf '%s\t%s' "$1" "$result")
"
    }
    [ ! -f "$STATUS" ] || show_status
    row "Last run worked" "grep -qx state=active $STATUS"
    row "Status file matches this version" "grep -qx version=$VERSION $STATUS"
    row "Tailscale is up" "ip link show $IFACE"
    row "Timer is running" "systemctl is-active tailscale-unifi-access.timer"
    here="$(local_nets)"
    row "Local networks found" '[ -n "$here" ]'
    row "NAT is on" "iptables -w 5 -t nat -C POSTROUTING -o $IFACE -j $NAT"
    gone=""
    if [ "$LIMIT" = yes ]; then
        row "Block is on" "iptables -w 5 -t mangle -C FORWARD -o $IFACE -j $GUARD && iptables -w 5 -t mangle -C $GUARD -j DROP"
        row "IPv6 block is on" "ip6tables -w 5 -t mangle -C FORWARD -o $IFACE -j $GUARD && ip6tables -w 5 -t mangle -C $GUARD -j DROP"
        for net in $NETS; do
            row "$net is allowed" "iptables -w 5 -t mangle -C $GUARD -s $net -j RETURN && iptables -w 5 -t nat -C $NAT -s $net -j MASQUERADE"
            # UniFi may have given the network another range since the install.
            row "$net is a network here" "echo \"\$here\" | grep -q '^$net '"
            [ "$result" = PASS ] || gone="${gone:+$gone, }'$net'"
        done
    else
        row "No network is blocked" no_guard
        for net in $NETS; do
            row "$net is allowed" "iptables -w 5 -t nat -C $NAT -s $net -j MASQUERADE"
        done
    fi
    # During an install that leaves DNS out, there is nothing to say about it.
    if [ "$command" = check ] || [ "$dns" = yes ]; then
        # An install has just read the policy back from UniFi, with the key it has.
        if [ "$command" = install ]; then policy=On; else look_up_dns; fi
        case "$policy" in
            On) result=PASS ;;
            "Not checked") result="$policy" ;;
            *) result=FAIL; bad=1; reason="The DNS policy in UniFi is not right: $policy." ;;
        esac
        results="$results$(printf 'DNS policy\t%s' "$result")
"
    fi
    gap
    table "$(printf 'Check\tStatus\n%s' "$results")"
    gap
    if [ -n "$here" ] && [ -n "$gone" ]; then
        error "Allowed, but not a network on this gateway now: $gone."
        choose_again
    fi
    return $bad
}

# ---------------------------------------------------------------------------
# The menu
# ---------------------------------------------------------------------------

# Show the menu until the person leaves it. Each command is a run of its own, so it
# works as if it was typed. The state is read again after each one.
menu() {
    in_menu=yes
    # The menu should not wait long for UniFi.
    api_wait=2
    screen=""
    at=1
    find_os
    ! can_point || ! window_fits 1 || draw_over "${dim}Looking at this gateway.$off"
    find_latest
    while :; do
        read_menu
        [ "$at" -le "$count" ] || at=1
        erase_screen
        point_at_item || type_item
        choice="$(printf '%s\n' "$items" | awk -F'\t' -v at="$at" 'NR == at { print $2 }')"
        [ "$choice" != quit ] || exit 0
        result=0
        # Ctrl-C stops the command, but not the menu.
        trap : INT QUIT
        if [ "$choice" = update ]; then update || result=$?; else sh "$0" "$choice" || result=$?; fi
        trap 'exit 130' INT
        trap 'exit 131' QUIT
        # After an update this menu is too old, and after an uninstall there is
        # nothing left to manage.
        case "$choice $result" in "update 0" | "uninstall 0") exit 0 ;; esac
        [ -f "$0" ] || exit "$result"
        last=line
        gap
        question "Press Enter to go back to the menu:"
        read -r answer || exit 0
        last=line
        gap
        # A failed update may have put the new version in place already. Then go on
        # with the menu of that one.
        grep -qxF "VERSION=\"$VERSION\"" "$0" || exec sh "$0"
    done
}

# Read how it is now, and what can be done with it. Both have a line for each row,
# with tabs in between.
#   facts   name, value
#   items   group, command, name, help
#   count   how many items there are
read_menu() {
    facts=""
    items=""
    if [ ! -s "$CONF" ]; then
        add_fact State "Not set up yet"
        add_item Manage install "Set up" "Check this gateway, and choose the networks."
    else
        state="$(saved state 2>/dev/null)" || state=""
        case "$state" in
            active) add_fact State On ;;
            disabled) add_fact State Off ;;
            *) add_fact State Failed ;;
        esac
        list="$(local_nets)"
        find_before
        [ "$before" != all ] || before_text="All, also networks you add later"
        [ -z "$gone" ] || before_text="${before_text:+$before_text, }not here any more: $gone"
        add_fact "Allowed networks" "$before_text"
        # UniFi tells this only with a saved key.
        policy="Not checked"
        [ ! -s "$KEYFILE" ] || look_up_dns 2>/dev/null || true
        [ "$policy" = "Not checked" ] || add_fact "DNS policy" "$policy"

        add_item Manage install "Change networks" "Choose which networks may use Tailscale."
        add_item Manage check "Check everything" "Test each part. This changes nothing."
        add_item Manage dns "Set up Tailscale names" "Add the UniFi DNS policy for Tailscale names."
        [ -z "$newer" ] ||
            add_item Manage update Update "Get version '$newer'. Your networks are kept."
        # After a failure, turning it on again is the first thing to try.
        if [ "$state" = active ]; then
            add_item Remove disable "Turn off" "Remove the rules for now. Your choices are kept."
        else
            add_item Remove enable "Turn on" "Put the rules back for the networks you chose."
        fi
        add_item Remove uninstall Uninstall "Remove the rules and this script. It asks first."
    fi
    [ -z "$newer" ] || add_fact "New version" "$newer"
    add_item "" quit Quit "Leave this menu."
    # Without the empty line at the end.
    facts="${facts%?}"
    items="${items%?}"
    count="$(printf '%s\n' "$items" | wc -l | tr -d ' ')"
}
add_fact() {
    facts="$facts$(printf '%s\t%s' "$1" "$2")
"
}
add_item() {
    items="$items$(printf '%s\t%s\t%s\t%s' "$1" "$2" "$3" "$4")
"
}

# Print the state, one row for each fact. A long value ends in "...".
show_facts() {
    printf '%s\n' "$facts" | awk -F'\t' -v width="$width" -v red="$red" -v green="$green" -v yellow="$yellow" -v off="$off" '
        { value = $2 == "" ? "<none>" : $2
          if (width >= 40 && length(value) > width - 20) value = substr(value, 1, width - 23) "..."
          color = ""
          if (value == "On") color = green
          if (value == "Failed") color = red
          if (value ~ /^(Off|Missing|Turned off|Other server)$/ || $1 == "New version") color = yellow
          printf "  %-18s%s\n", $1, color value (color == "" ? "" : off) }'
}

# Choose an item with the arrow keys. Its number ends up in "at".
# Returns an error if this terminal cannot do it. Then type_item takes over.
point_at_item() {
    can_point && make_page && single_keys || return 1
    while :; do
        make_page || { put_terminal_back; return 1; }
        draw_over "$page"
        read_press
        case "$press" in
            "${esc}[A" | "${esc}OA") at=$((at > 1 ? at - 1 : count)) ;;
            "${esc}[B" | "${esc}OB") at=$((at < count ? at + 1 : 1)) ;;
            [1-9]) [ "$press" -gt "$count" ] || at="$press" ;;
            "$enter" | "$new_line") break ;;
            [Qq] | "$ctrl_d") at="$count"; break ;;
        esac
    done
    put_terminal_back
    erase_screen
}

# Put the whole menu into "page". The empty lines between the groups are left out if
# the window is too low for them. Returns an error if it still does not fit.
make_page() {
    for gaps in yes no; do
        window_fits 1 || return 1
        page="$(menu_page)"
        # One more line, for the cursor.
        ! window_fits $(($(printf '%s\n' "$page" | wc -l) + 1)) || return 0
    done
    return 1
}
menu_page() {
    header
    echo
    show_facts
    echo
    echo "$bold$cyan==>$off ${bold}What do you want to do?$off"
    printf '%s\n' "$items" | awk -F'\t' -v at="$at" -v gaps="$gaps" -v width="$width" \
        -v head="$bold$magenta" -v bold="$bold" -v dim="$dim" -v cyan="$cyan" -v off="$off" '
        NR > 1 && $1 != group && gaps == "yes" { print "" }
        $1 != group && $1 != "" { print "  " head $1 off }
        { group = $1
          if (NR == at) { help = $4; print cyan "  >" off " " bold NR "  " $3 off } else print "    " NR "  " $3 }
        END {
            print ""
            print dim substr(help, 1, width) off
            jump = width < 60 ? "" : "[1-" NR "] Jump   "
            print dim substr("[Up/Down] Move   " jump "[Enter] Select   [Q] Quit", 1, width) off
        }'
}

# Choose an item by typing its number, into "at".
type_item() {
    header
    echo
    show_facts
    last=line
    gap
    table "$(printf '#\tAction\tWhat it does\n'
        printf '%s\n' "$items" | awk -F'\t' '{ print NR "\t" $3 "\t" $4 }')"
    gap
    while :; do
        question "What do you want to do, 1-$count, or q to quit:"
        read -r answer || exit 0
        last=line
        case "$answer" in
            [Qq]) at="$count"; break ;;
            [1-9]) [ "$answer" -gt "$count" ] || { at="$answer"; break; } ;;
        esac
        error "Type a number from 1 to $count, or q, not '$answer'."
    done
    gap
}

# Do what the block of show_newer says. Returns an error if that did not work.
update() {
    will "curl -fsSL $REPO/releases/latest/download/install.sh | sh -s -- --yes"
    # First the whole file, because a pipe would hide a failed download.
    installer="$(curl -fsSL "$REPO/releases/latest/download/install.sh")" ||
        { error "download failed, nothing changed"; return 1; }
    printf '%s\n' "$installer" | sh -s -- --yes
}

# Without a command, a person at a terminal gets the menu.
if [ $# -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then menu; fi

# Read the command line: first the command, then its options.
[ "$*" != "apply auto" ] || PLAIN=yes
# Other programs may read what "status" prints.
[ "${1:-}" != status ] || [ -t 1 ] || PLAIN=yes
[ "$PLAIN" = yes ] || show_start
command="${1:-}"
[ $# -eq 0 ] || shift
commands="install | apply | check | dns | status | disable | enable | uninstall"
case "$command" in
    --help | -h) show_help ;;
    install | apply | check | dns | status | disable | enable | uninstall) ;;
    "") die "no command given, use: $commands. For help: --help" ;;
    *) die "unknown command '$command', use: $commands. For help: --help" ;;
esac
ALLOW=""     # --allow, or empty to ask
WANT_DNS=""  # yes, no, or empty to ask
SAVE_KEY=no  # yes means save the API key once it works
KEY_DNS=""   # yes if --api-key was used, because that asks for DNS too
YES=no       # yes means ask nothing
while [ $# -gt 0 ]; do
    case "$command $1" in
        *" --help" | *" -h") show_help ;;
        "apply auto") AUTO=yes ;;
        *" --verbose" | *" -v") VERBOSE=yes ;;
        "install --yes" | "install -y" | "uninstall --yes" | "uninstall -y") YES=yes ;;
        "install --dns") WANT_DNS=yes ;;
        "install --no-dns") WANT_DNS=no ;;
        "install --save-key" | "dns --save-key") SAVE_KEY=yes ;;
        "install --allow")
            [ -n "${2:-}" ] || die "--allow needs a value: all, or networks such as Main,Office"
            ALLOW="$2"
            shift ;;
        "install --api-key" | "dns --api-key" | "uninstall --api-key")
            # Another option here means that the key was forgotten.
            case "${2:-}" in "" | --*) die "--api-key needs a value: your UniFi API key" ;; esac
            key="$2"
            KEY_DNS=yes
            shift ;;
        *) die "unknown option for '$command': '$1'" ;;
    esac
    shift
done
[ -n "$WANT_DNS" ] || WANT_DNS="$KEY_DNS"
# A saved key means that DNS was wanted before, so there is no need to ask again.
if [ -z "$WANT_DNS" ] && [ -s "$KEYFILE" ]; then WANT_DNS=yes; fi
if [ "$command $YES" = "install yes" ]; then
    # Without --allow the saved choice stays. A first install has none, and a silent
    # default would open Tailscale to every network.
    [ -n "$ALLOW" ] || [ -s "$CONF" ] ||
        die "--yes needs --allow all, or --allow with networks such as Main,Office"
    [ -n "$WANT_DNS" ] || WANT_DNS=no
fi

# How many stages this command has, and if it has the bar at the bottom.
case "$command" in
    install) stages=4 ;;
    check | uninstall) stages=2 ;;
esac
case "$command" in
    check | status) ;;
    # Without color there is no bar either.
    *) [ "$PLAIN" = yes ] || [ -z "$off" ] || bar=on ;;
esac

# Every command run by hand looks for a newer version first. The service does
# not, or it would ask GitHub every minute.
debug "Version '$VERSION', command: $command, folder: $DIR"
[ "$AUTO" = yes ] || show_update

# Run the command.
case "$command" in
    install)
        # systemd runs the copy in our folder, so it has to be there.
        [ -f "$SCRIPT" ] || die "copy this script to '$SCRIPT' first"
        sanity || die "this gateway is not ready, nothing changed"
        show_current

        # All questions come first. Nothing changes until the final yes.
        section "Options"
        ask_dns
        find_names
        ask

        section "Apply"
        begin "Choice saved"
        # Save the confirmed choice: "all", or the allowed networks.
        will "Writing the file '$CONF'."
        if [ "$LIMIT" = no ]; then echo all; else printf '%s\n' $NETS | sort -u; fi > "$CONF.new"
        mv "$CONF.new" "$CONF"
        run chmod 755 "$SCRIPT"
        finish
        enable
        # DNS is optional, so a problem here does not fail the install.
        if [ "$dns" = yes ]; then
            save_key
            add_dns || dns=failed
        fi
        show_tasks

        section "Output"
        failed=0
        check || failed=1
        case "$dns" in
            failed) warn "DNS was not set up. $reason"; dns_by_hand ;;
            no)     info "DNS was skipped. To add it later, run: $me dns" ;;
        esac
        [ "$LIMIT" = no ] ||
            info "Connections that are already open stay open until they end or the gateway restarts."
        [ "$failed" -eq 0 ] || die "some checks failed, see $REPO/blob/main/docs/troubleshooting.md"
        success "Done. All checks passed."
        ;;
    apply)
        # Quiet for the timer, or it would fill the log every minute.
        # A firmware update can remove the short command, so it comes back here too.
        if [ "$AUTO" = yes ]; then make_link; run_apply; exit; fi
        section "Apply"
        load
        begin "Rules applied"
        run_apply
        finish
        show_tasks
        success "The rules are in place."
        ;;
    status)
        [ -f "$STATUS" ] || die "no status yet, run: $me install"
        # The DNS policy is not in the file, because the timer writes that every
        # minute and should not have to ask UniFi each time.
        if [ "$PLAIN" = no ]; then
            section "Status"
            look_up_dns
            show_status "DNS policy" "$policy"
        else
            cat "$STATUS"
            look_up_dns
            echo "dns_policy=$(echo "$policy" | tr 'A-Z ' 'a-z_')"
        fi
        ;;
    check)
        # Test the rest too if this fails, but still end with an error.
        sanity || true
        section "Output"
        failed=0
        check || failed=1
        # No saved key is fine. Anything else that is not On needs a look.
        if [ "$policy" != On ]; then
            if [ ! -s "$KEYFILE" ]; then info "$reason"
            elif [ "$policy" = "Not checked" ]; then warn "$reason"
            else error "$reason"; fi
            info "To set up DNS or save a key, run: $me dns"
        fi
        [ "$sane" -eq 0 ] || die "this gateway is not ready, see the sanity checks above"
        [ "$failed" -eq 0 ] || die "some checks failed, see $REPO/blob/main/docs/troubleshooting.md"
        success "All checks passed."
        ;;
    dns)
        section "DNS"
        { find_domain && prepare_dns; } || { error "$reason"; dns_by_hand; exit 1; }
        failed=0
        save_key
        add_dns || failed=1
        show_tasks
        [ "$failed" -eq 0 ] || { error "$reason"; dns_by_hand; exit 1; }
        success "Names like 'my-device.$domain' are set up."
        ;;
    enable)
        section "Enable"
        enable
        show_tasks
        success "Turned on. To test it, run: $me check"
        ;;
    disable)
        section "Disable"
        warn_block
        disable
        show_tasks
        success "Turned off. Your choices are kept. To turn it back on, run: $me enable"
        ;;
    uninstall)
        # Ask first. Nothing is removed until the questions are answered.
        section "Options"
        ask_remove_dns
        [ "$dns" = yes ] || info "The DNS policy stays, if there is one."
        warn_block
        [ "$YES" = yes ] || confirm "Remove the rules and this script from this gateway?" Uninstall no || say_no

        section "Uninstall"
        disable
        had_key=no
        [ ! -s "$KEYFILE" ] || had_key=yes
        # A problem with DNS does not stop the rest.
        problem=""
        [ "$dns" != yes ] || remove_dns || problem="$reason"
        begin "Files removed"
        run rm -f "$UNITS/tailscale-unifi-access.timer" "$UNITS/tailscale-unifi-access.service"
        ! our_link || run rm -f "$LINK" || warn "Could not remove the link '$LINK'."
        run rm -f "$CONF" "$STATUS" "$KEYFILE" "$SCRIPT"
        # Remove our folder too, unless someone put other files in it.
        run rmdir "$DIR" 2>/dev/null || true
        # Tell systemd that its two files are gone.
        run systemctl daemon-reload
        finish
        show_tasks
        [ -z "$problem" ] || error "$problem The DNS policy stays."
        success "Removed. Tailscale itself is not changed."
        [ "$had_key" = no ] || info "The saved API key file is gone, but UniFi still accepts the key. Delete it there if nothing else uses it."
        if [ "$dns" = no ] || [ -n "$problem" ]; then
            info "To remove a DNS policy by hand: UniFi Network > Settings > Policy Engine > Policy Table"
        fi
        ;;
esac
# <--tailscale-unifi-access.sh - end-->
