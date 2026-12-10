#!/usr/bin/env bash
# install.sh against a fake Kindle folder (a Kindle that mounts as a drive).
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

test_first_run_copies_files_and_asks_to_start_koreader() {
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_output 'Model:    KindlePaperWhite4' &&
    assert_output 'Screen:   1072x1448 @ 300 dpi' &&
    assert_output "Simple UI hasn't run on this Kindle yet" &&
    assert_file "$KINDLE/koreader/plugins/simpleui.koplugin/main.lua" &&
    assert_file "$KINDLE/koreader/plugins/manga.koplugin/manga_saver.lua" &&
    assert_file "$KINDLE/koreader/patches/2-sui-frontlight-min.lua" &&
    assert_file "$KINDLE/koreader/fonts/inclusivesans/InclusiveSans-Regular.otf" &&
    assert_file "$KINDLE/koreader/icons/home.svg" &&
    assert_file "$KINDLE/.screensavers/f-01.png" &&
    assert_dir "$KINDLE/.books" &&
    assert_file "$KINDLE/emergency.sh" &&
    assert_missing "$KINDLE/koreader/settings/kindle_ui_installed.txt"
}

test_colours_work_on_a_terminal_in_a_posix_shell() {
    # On a terminal (SSH on a Kindle) the output is coloured; busybox sh, the
    # Kindle's only shell, need not understand bash's $'...' quoting.
    command -v script >/dev/null 2>&1 || { fail_test 'script (util-linux) is needed'; return 1; }
    local shell=${KUI_SHELL:-dash}
    OUT=$(cd "$REPO" && PATH="${KUI_BIN:+$KUI_BIN:}$PATH" \
        script -qc "$shell ./install.sh --drive '$KINDLE' --skip-logins --dry-run" /dev/null </dev/null 2>&1)
    assert_output "$(printf '\033[36m== ')" &&
    assert_no_output '\033'
}

test_reports_warm_light_on_models_that_have_it() {
    make_kindle "$KINDLE" KindlePaperWhite6
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Warm light: yes'
}

test_reports_no_warm_light_on_older_models() {
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Warm light: no'
}

test_dpi_comes_from_the_model_when_the_log_has_none() {
    make_kindle "$KINDLE" KindlePaperWhite6 no-dpi
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Screen:   1072x1448 @ 300 dpi'
}

test_6_inch_screen_gets_home_scale_0_85() {
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Home screen scale: 0.85'
}

test_7_inch_screen_gets_home_scale_0_85() {
    SCREEN_W=1272 SCREEN_H=1696 make_kindle "$KINDLE" KindlePaperWhite6
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Home screen scale: 0.85'
}

test_scale_option_overrides_the_home_scale() {
    SCREEN_W=1272 SCREEN_H=1696 make_kindle "$KINDLE" KindlePaperWhite6
    run_install --drive "$KINDLE" --skip-logins --dry-run --scale 1.0
    assert_status 0 &&
    assert_output 'Home screen scale: 1.00'
}

test_unknown_model_without_dpi_fails() {
    make_kindle "$KINDLE" KindleFuture9 no-dpi
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 1 &&
    assert_output "Couldn't read the screen size"
}

test_second_run_applies_settings() {
    simpleui_started "$KINDLE"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_output 'Settings (first time)' &&
    assert_output 'Eject the Kindle and start KOReader.' &&
    assert_file "$KINDLE/koreader/settings.reader.lua" &&
    assert_file "$KINDLE/koreader/settings/kindle_ui_installed.txt" &&
    assert_grep simpleui_layout "$KINDLE/koreader/settings/simpleui/sui_settings.lua"
}

# What the settings pass writes with LUA set to the given Lua, on a copy of
# the fake Kindle in DIR (numbers of every kind in the existing settings).
settings_with_lua() {
    local lua=$1 dir=$2
    rm -rf "$dir" && cp -R "$KINDLE" "$dir"
    # shellcheck disable=SC2034 # OUT and STATUS are read by the assert_* helpers
    OUT=$(LUA=$lua installer --drive "$dir" --skip-logins)
    STATUS=$?
    rm -f "$dir/koreader/settings/kindle_ui_installed.txt" # has the time of the run
}

test_settings_are_the_same_with_luajit_and_lua_5_1() {
    simpleui_started "$KINDLE"
    cat > "$KINDLE/koreader/settings.reader.lua" <<'EOF'
return { mine = { whole = 3.0, big = 1e15, part = 0.85, below = -2, list = { 1, 2.5 } } }
EOF
    local lua reference
    reference=$(find_lua)
    settings_with_lua "$reference" "$WORK/reference"
    assert_status 0 || return 1
    for lua in luajit lua5.1; do
        command -v "$lua" >/dev/null 2>&1 || { fail_test "$lua is needed for this test"; return 1; }
        settings_with_lua "$lua" "$WORK/$lua"
        assert_status 0 || return 1
        diff -r "$WORK/reference/koreader" "$WORK/$lua/koreader" >&2 ||
            { fail_test "settings written with $lua differ from $reference"; return 1; }
    done
}

test_simple_ui_welcome_screens_are_marked_done() {
    simpleui_started "$KINDLE"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_equal "$(setting "$KINDLE/koreader/settings/simpleui/sui_settings.lua" simpleui_onboarding_done)" true 'welcome screens done'
}

test_settings_are_backed_up_before_changes() {
    simpleui_started "$KINDLE"
    echo 'return { mine = true }' > "$KINDLE/koreader/settings.reader.lua"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_grep 'mine = true' "$REPO"/Backups/KindlePaperWhite4_*/settings.reader.lua
}

test_shelfmark_saves_books_to_the_kindle() {
    simpleui_started "$KINDLE"
    # What earlier installs left: Shelfmark set not to save its own copy.
    cat > "$KINDLE/koreader/settings.reader.lua" <<'EOF'
return { shelfmark = { auto_save = false, download_dir = "/mnt/us/.books" } }
EOF
    run_install --drive "$KINDLE" --skip-logins
    local file="$KINDLE/koreader/settings.reader.lua"
    assert_status 0 &&
    assert_equal "$(setting "$file" shelfmark auto_save)" true 'Shelfmark auto_save' &&
    assert_equal "$(setting "$file" shelfmark download_dir)" /mnt/us/.books 'Shelfmark download_dir'
}

test_grimmory_and_the_catalog_tab_are_removed() {
    simpleui_started "$KINDLE"
    local settings="$KINDLE/koreader/settings"
    # What earlier installs left: Grimmory's catalog and sync, a Catalog tab.
    : > "$settings/kindle_ui_installed.txt"
    cat > "$settings/opds.lua" <<'EOF'
return { servers = {
    { title = "Grimmory", url = "https://grimmory.example.com/api/v1/opds", username = "u", password = "p" },
    { title = "Gutenberg", url = "https://m.gutenberg.org/ebooks.opds/" },
} }
EOF
    cat > "$settings/kosync.lua" <<'EOF'
return { settings = { custom_server = "https://grimmory.example.com/api/koreader",
    username = "u", userkey = "k", sync_forward = 1 } }
EOF
    cat > "$settings/simpleui/sui_settings.lua" <<'EOF'
return { simpleui_layout = "x",
    simpleui_bar_tabs = { "custom_qa_1", "custom_qa_3", "homescreen", "custom_qa_4", "custom_qa_2", "power" },
    simpleui_qa_list = { "custom_qa_1", "custom_qa_2", "custom_qa_3", "custom_qa_4" },
    simpleui_qa_custom_qa_2 = { label = "Catalog", dispatcher_action = "opds_show_catalog" } }
EOF
    run_install --drive "$KINDLE" --skip-logins
    local sui="$settings/simpleui/sui_settings.lua"
    assert_status 0 &&
    assert_no_output 'Grimmory' &&
    assert_equal "$(setting "$settings/opds.lua" servers)" 'https://m.gutenberg.org/ebooks.opds/' 'OPDS catalogs' &&
    assert_equal "$(setting "$settings/kosync.lua" settings custom_server)" nil 'sync server' &&
    assert_equal "$(setting "$settings/kosync.lua" settings userkey)" nil 'sync login' &&
    assert_equal "$(setting "$sui" simpleui_bar_tabs)" 'custom_qa_1,custom_qa_3,homescreen,custom_qa_4,power' 'tabs' &&
    assert_equal "$(setting "$sui" simpleui_qa_list)" 'custom_qa_1,custom_qa_3,custom_qa_4' 'quick actions' &&
    assert_equal "$(setting "$sui" simpleui_qa_custom_qa_2)" nil 'Catalog action'
}

test_someone_elses_sync_server_is_kept() {
    simpleui_started "$KINDLE"
    cat > "$KINDLE/koreader/settings/kosync.lua" <<'EOF'
return { settings = { custom_server = "https://sync.example.org", username = "me", userkey = "k" } }
EOF
    run_install --drive "$KINDLE" --skip-logins
    local file="$KINDLE/koreader/settings/kosync.lua"
    assert_status 0 &&
    assert_equal "$(setting "$file" settings custom_server)" https://sync.example.org 'sync server' &&
    assert_equal "$(setting "$file" settings username)" me 'sync login'
}

test_dry_run_writes_nothing() {
    simpleui_started "$KINDLE"
    run_install --drive "$KINDLE" --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Dry run finished; nothing was written.' &&
    assert_missing "$KINDLE/koreader/plugins/simpleui.koplugin" &&
    assert_missing "$KINDLE/emergency.sh" &&
    assert_missing "$KINDLE/koreader/settings.reader.lua" &&
    assert_missing "$REPO/Backups"
}

test_retired_plugins_are_removed() {
    mkdir -p "$KINDLE/koreader/plugins/rakuyomi.koplugin" "$KINDLE/koreader/rakuyomi"
    mkdir -p "$KINDLE/koreader/patches"
    : > "$KINDLE/koreader/patches/2-ignore-rakuyomi-history.lua"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_missing "$KINDLE/koreader/plugins/rakuyomi.koplugin" &&
    assert_missing "$KINDLE/koreader/rakuyomi" &&
    assert_missing "$KINDLE/koreader/patches/2-ignore-rakuyomi-history.lua"
}

test_someone_elses_emergency_script_is_kept() {
    echo 'echo mine' > "$KINDLE/emergency.sh"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 0 &&
    assert_output "someone else's emergency script" &&
    assert_grep 'echo mine' "$KINDLE/emergency.sh"
}

test_missing_crash_log_fails() {
    rm "$KINDLE/koreader/crash.log"
    run_install --drive "$KINDLE" --skip-logins
    assert_status 1 &&
    assert_output 'Start KOReader on this Kindle once'
}

run_tests
