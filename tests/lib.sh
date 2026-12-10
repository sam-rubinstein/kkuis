#!/usr/bin/env bash
# Shared helpers for the shell tests. Each test runs the installer from a copy
# of the project in a temp folder, against a fake Kindle folder, so nothing
# here touches the real Backups/ or servers.local.

PROJECT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# setup: fresh temp folder with a project copy in $REPO and a fake Kindle in $KINDLE.
setup() {
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/kui_test.XXXXXX")
    REPO="$WORK/repo"
    KINDLE="$WORK/kindle"
    mkdir -p "$REPO"
    # Only what the installers use; the screensavers are left out to keep tests fast.
    cp -R "$PROJECT/install.sh" "$PROJECT/install-mac-mtp.sh" "$PROJECT/recipes" "$PROJECT/tools" "$REPO/"
    rm -f "$REPO"/tools/*.local
    mkdir -p "$REPO/kindle"
    for d in "$PROJECT"/kindle/*; do
        if [ "$(basename "$d")" = screensavers ]; then
            mkdir -p "$REPO/kindle/screensavers"
            cp "$PROJECT/kindle/screensavers/f-01.png" "$REPO/kindle/screensavers/"
        else
            cp -R "$d" "$REPO/kindle/"
        fi
    done
    # A locally supplied commercial font must never reach a test Kindle by accident.
    rm -rf "$REPO/kindle/fonts/fs_me"
    make_kindle "$KINDLE" KindlePaperWhite4
}

teardown() { rm -rf "$WORK"; }

# make_kindle DIR MODEL [no-dpi]: a Kindle where KOReader has started once.
# no-dpi: the log has no "Screen density" line, as on a Paperwhite 6.
# SCREEN_W and SCREEN_H set the logged screen size (default 1072x1448).
make_kindle() {
    local dir=$1 model=$2 dpi_line='10/20/26-10:00:02 INFO  Screen density set to 300 dpi'
    local w=${SCREEN_W:-1072} h=${SCREEN_H:-1448}
    [ "$3" != no-dpi ] || dpi_line=''
    mkdir -p "$dir/documents" "$dir/koreader/plugins" "$dir/koreader/settings"
    : > "$dir/koreader/reader.lua"
    printf 'ELF\0ld-linux-armhf.so.3\0' > "$dir/koreader/luajit"
    echo v2026.07.2 > "$dir/koreader/git-rev"
    cat > "$dir/koreader/crash.log" <<EOF
10/20/26-10:00:00 INFO  initializing for device $model
10/20/26-10:00:01 INFO  framebuffer resolution: {
    h = $h,
    w = $w
}
$dpi_line
EOF
}

# simpleui_started DIR: what Simple UI leaves after its first start.
simpleui_started() {
    mkdir -p "$1/koreader/settings/simpleui"
    echo 'return {}' > "$1/koreader/settings/simpleui/sui_settings.lua"
}

# installer ARGS...: runs install.sh from the project copy. KUI_SHELL picks the
# shell (default: its #! line), e.g. "busybox sh"; KUI_BIN is a folder put
# first on PATH, e.g. one with only busybox's commands, as on a Kindle.
installer() {
    # shellcheck disable=SC2086 # KUI_SHELL is a command with arguments
    (cd "$REPO" && PATH="${KUI_BIN:+$KUI_BIN:}$PATH" $KUI_SHELL ./install.sh "$@" 2>&1 </dev/null)
}

# run_install ARGS...: runs install.sh, output in $OUT, exit code in $STATUS.
run_install() {
    OUT=$(installer "$@")
    STATUS=$?
}

# find_lua: prints the first Lua 5.3+ found.
find_lua() {
    local lua
    for lua in ${LUA:-} lua5.5 lua55 lua5.4 lua54 lua5.3 lua53 lua; do
        command -v "$lua" >/dev/null 2>&1 && { echo "$lua"; return; }
    done
}

# start_koreader TOP: what starting KOReader does with an installer update:
# runs the Kindle's own kindle/patches/1-kui-unpack.lua (tests/fakes).
start_koreader() {
    "$(find_lua)" "$PROJECT/tests/fakes/start_koreader.lua" "$1" > /dev/null
}

# setting FILE KEY...: prints the value at KEY.KEY... in a KOReader settings
# file (a Lua file that returns a table), or "nil" when it isn't there. A
# list prints as its items joined by commas (tables in it by their "url").
setting() {
    "$(find_lua)" - "$@" <<'EOF'
local file = arg[1]
local value = dofile(file)
for i = 2, #arg do
    if type(value) ~= "table" then value = nil break end
    value = value[arg[i]]
end
if type(value) == "table" and #value > 0 then
    local items = {}
    for i, v in ipairs(value) do items[i] = type(v) == "table" and tostring(v.url) or tostring(v) end
    value = table.concat(items, ",")
end
print(tostring(value))
EOF
}

fail_test() { printf '    %s\n' "$@" >&2; return 1; }

assert_status() { [ "$STATUS" = "$1" ] || fail_test "exit code $STATUS, expected $1" "$OUT"; }
assert_file() { [ -f "$1" ] || fail_test "missing file: $1"; }
assert_dir() { [ -d "$1" ] || fail_test "missing folder: $1"; }
assert_missing() { [ ! -e "$1" ] || fail_test "should not exist: $1"; }
# assert_grep PATTERN FILE...: some FILE contains PATTERN.
assert_grep() {
    local pattern=$1; shift
    grep -q -- "$pattern" "$@" 2>/dev/null || fail_test "no '$pattern' in: $*"
}
assert_same_file() { cmp -s "$1" "$2" || fail_test "files differ: $1 $2"; }
assert_equal() { [ "$1" = "$2" ] || fail_test "$3" "expected: $2" "got:      $1"; }
assert_output() {
    case "$OUT" in *"$1"*) ;; *) fail_test "output lacks: $1" "$OUT" ;; esac
}
assert_no_output() {
    case "$OUT" in *"$1"*) fail_test "output should not contain: $1" "$OUT" ;; esac
}

# run_tests: runs every test_* function in the calling file, each in a subshell.
run_tests() {
    local t passed=0 failed=0
    for t in $(declare -F | awk '{ print $3 }' | grep '^test_'); do
        if ( setup && "$t"; rc=$?; teardown; exit $rc ); then
            passed=$((passed + 1)); printf 'ok   %s\n' "$t"
        else
            failed=$((failed + 1)); printf 'FAIL %s\n' "$t"
        fi
    done
    printf '%s: %d passed, %d failed\n' "$(basename "$0")" "$passed" "$failed"
    [ "$failed" = 0 ]
}
