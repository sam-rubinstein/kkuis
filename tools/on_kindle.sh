#!/bin/sh
# on_kindle.sh: installs kindle_ui on the Kindle this runs on, with no
# questions. The kindle_ui scriptlet (kpm/kindle_ui/launch.sh) starts it from
# the downloaded release; it can also be run over SSH:
#   sh /mnt/us/kindle_ui/app/tools/on_kindle.sh
#
# What the two installer runs on a computer need someone for, this does
# itself: it closes KOReader, copies the files, starts KOReader once so
# Simple UI sets itself up, closes it, applies the settings and starts
# KOReader again. Logins and server addresses already on the Kindle are kept.
# Progress is shown on the screen; everything is logged to
# /mnt/us/kindle_ui/install.log.
#
# Settings (tests use them): KUI_TOP (/mnt/us), KUI_KPM (KPM's path),
# KUI_WAIT (seconds to wait for KOReader to start, 180), KUI_STOP_WAIT
# (seconds to wait for it to close, 30), KUI_SETTLE (pause after closing, 5).

APP=$(cd "$(dirname "$0")/.." && pwd)
TOP=${KUI_TOP:-/mnt/us}
KPM=${KUI_KPM:-/var/local/kmc/bin/kpm}
WAIT=${KUI_WAIT:-180}
STOP_WAIT=${KUI_STOP_WAIT:-30}
SETTLE=${KUI_SETTLE:-5}
KO="$TOP/koreader"
SUI="$KO/settings/simpleui/sui_settings.lua"
MARKER="$KO/settings/kindle_ui_installed.txt"
LOG="$TOP/kindle_ui/install.log"
LOCK="${TMPDIR:-/tmp}/kindle_ui.lock"   # /tmp is in RAM: gone after a reboot
READER='luajit ./reader.lua'             # KOReader's process, as in emergency.sh

EIPS=$(command -v eips 2>/dev/null || { [ -x /usr/sbin/eips ] && echo /usr/sbin/eips; })
ROW=3

# say TEXT: on the screen (one line each, top down) and in the log.
say() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"
    echo "$1"
    [ -n "$EIPS" ] && "$EIPS" 1 "$ROW" "$1" >/dev/null 2>&1
    ROW=$((ROW + 1))
}

fail() {
    say "kindle_ui install failed: $1"
    say "Details: kindle_ui/install.log"
    exit 1
}

koreader_running() { pgrep -f "$READER" >/dev/null 2>&1; }

# signal_koreader SIGNAL: pkill where busybox has it, else kill with pgrep.
signal_koreader() {
    if command -v pkill >/dev/null 2>&1; then
        pkill "-$1" -f "$READER"
    else
        # shellcheck disable=SC2046 # one argument per process id
        kill "-$1" $(pgrep -f "$READER") 2>/dev/null
    fi
}

start_koreader() {
    # KPM's launch returns only when KOReader exits, so it runs on its own.
    if [ -x "$KPM" ]; then
        sh -l -c "$KPM launch koreader --asap" </dev/null >/dev/null 2>&1 &
    else
        sh -l -c "cd '$TOP' && UNPACK_DIR='$TOP' sh koreader/koreader.sh --asap" </dev/null >/dev/null 2>&1 &
    fi
}

# stop_koreader: asks KOReader to close, forces it after STOP_WAIT seconds.
stop_koreader() {
    koreader_running || return 0
    signal_koreader TERM
    n=0
    while koreader_running && [ "$n" -lt "$STOP_WAIT" ]; do sleep 1; n=$((n + 1)); done
    if koreader_running; then
        echo "KOReader didn't close, stopping it" >> "$LOG"
        signal_koreader KILL
        sleep 1
    fi
    koreader_running && fail "KOReader can't be closed."
    sleep "$SETTLE"   # let the Kindle's own screen come back first
}

# first_start FILE WHAT: starts KOReader until it has written FILE, then
# closes it again.
first_start() {
    say "Starting KOReader once ($2)..."
    start_koreader
    n=0
    while [ ! -f "$1" ] && [ "$n" -lt "$WAIT" ]; do sleep 1; n=$((n + 1)); done
    [ -f "$1" ] || fail "$2 didn't start within $WAIT seconds."
    sleep "$SETTLE"   # let it finish writing
    stop_koreader
}

run_installer() {
    # The Kindle's own Lua (5.1) or else KOReader's LuaJIT runs the settings.
    if ! command -v lua >/dev/null 2>&1 && ! command -v luajit >/dev/null 2>&1; then
        export LUA="$KO/luajit"
    fi
    sh "$APP/install.sh" --drive "$TOP" --skip-logins >> "$LOG" 2>&1 </dev/null ||
        fail "the installer stopped with an error."
}

mkdir -p "$TOP/kindle_ui"
if ! mkdir "$LOCK" 2>/dev/null; then
    say "kindle_ui is already running."
    exit 1
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

say "Installing kindle_ui..."
stop_koreader   # it rewrites its settings when it exits
[ -f "$KO/crash.log" ] || first_start "$KO/crash.log" KOReader
say "Copying files..."
run_installer
if [ ! -f "$SUI" ]; then
    first_start "$SUI" "Simple UI"
    say "Applying settings..."
    run_installer
fi
[ -f "$MARKER" ] || fail "the settings were not applied."
say "kindle_ui installed. Starting KOReader..."
start_koreader
