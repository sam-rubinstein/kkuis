#!/usr/bin/env bash
# install-mac-mtp.sh with a Kindle that connects over MTP, through libmtp's
# command line tools. tests/fakes/mtp-* stand in for them (the device is a
# folder) and log anything a real device would get wrong.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

FAKES="$PROJECT/tests/fakes"

# mac_setup: the fake Kindle is the device's storage.
mac_setup() {
    export FAKE_LIBMTP_DIR="$KINDLE" FAKE_LIBMTP_LOG="$WORK/anomalies"
    : > "$FAKE_LIBMTP_LOG"
}

run_mac_install() {
    OUT=$(cd "$REPO" && PATH="$FAKES:$PATH" ./install-mac-mtp.sh "$@" 2>&1 </dev/null)
    STATUS=$?
}

assert_no_anomalies() {
    [ ! -s "$FAKE_LIBMTP_LOG" ] || fail_test 'the device was used wrongly:' "$(cat "$FAKE_LIBMTP_LOG")"
}

snapshot() { (cd "$1" && find . -type f -exec cksum {} + | LC_ALL=C sort -k3); }

test_installs_over_mtp_with_libmtp() {
    mac_setup
    run_mac_install --skip-logins
    assert_status 0 &&
    assert_output 'over MTP' &&
    assert_output 'Model:    KindlePaperWhite4' &&
    assert_output './install-mac-mtp.sh' &&
    assert_file "$KINDLE/koreader/kindle_ui_update.archive" &&
    assert_file "$KINDLE/koreader/patches/1-kui-unpack.lua" &&
    assert_missing "$KINDLE/koreader/plugins/simpleui.koplugin" &&
    assert_no_anomalies &&
    start_koreader "$KINDLE" &&
    assert_file "$KINDLE/koreader/plugins/simpleui.koplugin/main.lua" &&
    assert_file "$KINDLE/koreader/patches/2-sui-frontlight-min.lua" &&
    assert_file "$KINDLE/.screensavers/f-01.png" &&
    assert_dir "$KINDLE/.books" &&
    assert_file "$KINDLE/emergency.sh" &&
    assert_no_anomalies
}

test_second_run_applies_settings_and_replaces_files() {
    mac_setup
    simpleui_started "$KINDLE"
    mkdir -p "$KINDLE/koreader/patches"
    echo old > "$KINDLE/koreader/patches/2-sui-frontlight-min.lua"
    run_mac_install --skip-logins
    assert_status 0 &&
    assert_output 'Eject the Kindle and start KOReader.' &&
    start_koreader "$KINDLE" &&
    assert_grep simpleui_layout "$KINDLE/koreader/settings/simpleui/sui_settings.lua" &&
    assert_file "$KINDLE/koreader/settings/kindle_ui_installed.txt" &&
    assert_same_file "$REPO/kindle/patches/2-sui-frontlight-min.lua" "$KINDLE/koreader/patches/2-sui-frontlight-min.lua" &&
    assert_no_anomalies
}

test_running_twice_replaces_the_archive() {
    mac_setup
    simpleui_started "$KINDLE"
    run_mac_install --skip-logins
    assert_status 0 &&
    start_koreader "$KINDLE" &&
    run_mac_install --skip-logins
    assert_status 0 &&
    assert_output 'Settings (update)' &&
    run_mac_install --skip-logins
    assert_status 0 &&
    assert_output "hasn't unpacked that update yet" &&
    assert_no_anomalies
}

test_dry_run_changes_nothing_on_the_kindle() {
    mac_setup
    simpleui_started "$KINDLE"
    local before
    before=$(snapshot "$KINDLE")
    run_mac_install --skip-logins --dry-run
    assert_status 0 &&
    assert_equal "$(snapshot "$KINDLE")" "$before" 'the Kindle changed during a dry run'
}

test_retired_folders_are_deleted_when_koreader_starts() {
    mac_setup
    mkdir -p "$KINDLE/koreader/plugins/rakuyomi.koplugin/sub"
    echo x > "$KINDLE/koreader/plugins/rakuyomi.koplugin/sub/main.lua"
    echo x > "$KINDLE/koreader/plugins/rakuyomi.koplugin/_meta.lua"
    run_mac_install --skip-logins
    assert_status 0 &&
    assert_no_anomalies &&
    start_koreader "$KINDLE" &&
    assert_missing "$KINDLE/koreader/plugins/rakuyomi.koplugin"
}

test_files_the_installer_leaves_alone_stay_as_they_are() {
    mac_setup
    simpleui_started "$KINDLE"
    mkdir -p "$KINDLE/koreader/patches"
    echo mine > "$KINDLE/koreader/patches/2-my-own.lua"
    echo book > "$KINDLE/documents/book.epub"
    echo covers > "$KINDLE/koreader/settings/bookinfo_cache.sqlite3"
    run_mac_install --skip-logins
    assert_status 0 &&
    start_koreader "$KINDLE" &&
    assert_grep mine "$KINDLE/koreader/patches/2-my-own.lua" &&
    assert_grep book "$KINDLE/documents/book.epub" &&
    assert_grep covers "$KINDLE/koreader/settings/bookinfo_cache.sqlite3"
}

test_an_archive_that_never_arrived_fails_the_install() {
    mac_setup
    export FAKE_MTP_DROP=/koreader
    run_mac_install --skip-logins
    assert_status 1 &&
    assert_output 'not copied: koreader/kindle_ui_update.archive'
}

test_no_kindle_connected_fails() {
    mac_setup
    export FAKE_LIBMTP_DIR="$WORK/nothing"
    run_mac_install --skip-logins
    assert_status 1 &&
    assert_output 'No Kindle with KOReader found over MTP'
}

test_missing_libmtp_says_how_to_install_it() {
    OUT=$(cd "$REPO" && PATH=/usr/bin:/bin ./install-mac-mtp.sh 2>&1 </dev/null)
    STATUS=$?
    assert_status 1 &&
    assert_output 'brew install libmtp'
}

run_tests
