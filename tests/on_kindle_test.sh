#!/usr/bin/env bash
# tools/on_kindle.sh: the install the kindle_ui scriptlet runs on the Kindle,
# with fake KPM, KOReader and screen (tests/fakes/kindle_bin).
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

FAKES="$PROJECT/tests/fakes/kindle_bin"

# fake_kindle: the fake Kindle as the fakes see it; a crash.log for the fake
# KOReader to write when it starts for the first time.
fake_kindle() {
    export FAKE_STATE="$WORK/state"
    mkdir -p "$FAKE_STATE"
    [ -f "$FAKE_STATE/crash.log" ] || cp "$KINDLE/koreader/crash.log" "$FAKE_STATE/crash.log"
}

# run_on_kindle: runs on_kindle.sh from the project copy, output in $OUT.
run_on_kindle() {
    fake_kindle
    # shellcheck disable=SC2086 # KUI_SHELL is a command with arguments
    OUT=$(PATH="$FAKES:${KUI_BIN:+$KUI_BIN:}$PATH" KUI_TOP="$KINDLE" KUI_KPM="$FAKES/kpm" TMPDIR="$WORK" \
        KUI_WAIT=${KUI_WAIT:-5} KUI_STOP_WAIT=${KUI_STOP_WAIT:-2} KUI_SETTLE=0 \
        ${KUI_SHELL:-sh} "$REPO/tools/on_kindle.sh" 2>&1 </dev/null)
    STATUS=$?
}

# starts: how often KOReader was started. The last start runs in the
# background, so it waits (up to 5 s) for KOReader to be running first.
starts() {
    local n=0
    while [ ! -f "$FAKE_STATE/koreader_running" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
    grep -c '^kpm launch koreader' "$FAKE_STATE/events" 2>/dev/null
}
assert_installed() {
    [ -f "$KINDLE/koreader/settings/kindle_ui_installed.txt" ] || fail_test 'settings were not applied' "$OUT"
}

test_fresh_kindle_is_set_up_in_one_go() {
    run_on_kindle
    assert_status 0 &&
    assert_installed &&
    assert_grep simpleui_layout "$KINDLE/koreader/settings/simpleui/sui_settings.lua" &&
    assert_equal "$(starts)" 2 'KOReader starts (Simple UI first start, then the final one)' &&
    assert_grep 'pkill -TERM' "$FAKE_STATE/events" &&
    assert_file "$FAKE_STATE/koreader_running" &&
    assert_grep 'installed' "$FAKE_STATE/screen" &&
    assert_grep 'Settings (first time)' "$KINDLE/kindle_ui/install.log"
}

test_kindle_already_set_up_needs_one_pass() {
    simpleui_started "$KINDLE"
    run_on_kindle
    assert_status 0 &&
    assert_installed &&
    assert_equal "$(starts)" 1 'KOReader starts (only the final one)'
}

test_koreader_that_never_ran_is_started_first() {
    fake_kindle
    rm "$KINDLE/koreader/crash.log"
    run_on_kindle
    assert_status 0 &&
    assert_installed
}

test_running_koreader_is_closed_before_anything_changes() {
    fake_kindle
    : > "$FAKE_STATE/koreader_running"
    simpleui_started "$KINDLE"
    run_on_kindle
    assert_status 0 &&
    assert_equal "$(head -n 1 "$FAKE_STATE/events")" 'pkill -TERM' 'first thing done'
}

test_koreader_that_ignores_term_is_killed() {
    FAKE_IGNORE_TERM=1 KUI_STOP_WAIT=1 run_on_kindle
    assert_status 0 &&
    assert_installed &&
    assert_grep 'pkill -KILL' "$FAKE_STATE/events"
}

test_simple_ui_that_never_starts_fails_without_applying_settings() {
    FAKE_SUI=none KUI_WAIT=1 run_on_kindle
    assert_status 1 &&
    assert_missing "$KINDLE/koreader/settings/kindle_ui_installed.txt" &&
    assert_grep 'failed' "$FAKE_STATE/screen" &&
    assert_grep "Simple UI didn't start" "$KINDLE/kindle_ui/install.log"
}

test_second_tap_while_installing_does_nothing() {
    mkdir "$WORK/kindle_ui.lock"
    run_on_kindle
    assert_status 1 &&
    assert_grep 'already running' "$FAKE_STATE/screen" &&
    assert_missing "$KINDLE/koreader/plugins/simpleui.koplugin"
}

run_tests
