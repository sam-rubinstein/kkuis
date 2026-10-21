#!/usr/bin/env bash
# install.sh with a Kindle that connects over MTP (Linux, through gio).
# tests/fakes/gio stands in for GVfs: the device is a folder, reached through
# the real gio, so URIs, listings and copies go through gio itself. Over MTP
# the installer sends one archive that KOReader unpacks when it next starts;
# start_koreader runs the Kindle's own unpack patch for that.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

REAL_GIO=$(command -v gio) || { echo 'gio not installed (libglib2.0-bin)'; exit 1; }
export REAL_GIO
PATH="$PROJECT/tests/fakes:$PATH"

# mtp_setup: the fake Kindle lives in "Internal Storage" of the MTP device.
mtp_setup() {
    export FAKE_MTP_DIR="$WORK/mtp"
    DEVICE="$FAKE_MTP_DIR/Internal Storage"
    mkdir -p "$FAKE_MTP_DIR"
    mv "$KINDLE" "$DEVICE"
}

# snapshot DIR: every file with its checksum, to compare before and after.
snapshot() { (cd "$1" && find . -type f -exec cksum {} + | LC_ALL=C sort -k3); }

test_sends_one_archive_and_the_patch_that_unpacks_it() {
    mtp_setup
    run_install --skip-logins
    assert_status 0 &&
    assert_output 'over MTP' &&
    assert_output 'Model:    KindlePaperWhite4' &&
    assert_output 'packed into one archive' &&
    assert_output 'KOReader unpacks the update the next time it starts.' &&
    assert_output "Simple UI hasn't run on this Kindle yet" &&
    assert_file "$DEVICE/koreader/kindle_ui_update.archive" &&
    assert_same_file "$REPO/kindle/patches/1-kui-unpack.lua" "$DEVICE/koreader/patches/1-kui-unpack.lua" &&
    assert_missing "$DEVICE/koreader/plugins/simpleui.koplugin"
}

test_starting_koreader_puts_everything_in_place() {
    mtp_setup
    run_install --skip-logins
    assert_status 0 &&
    start_koreader "$DEVICE" &&
    assert_missing "$DEVICE/koreader/kindle_ui_update.archive" &&
    assert_file "$DEVICE/koreader/plugins/simpleui.koplugin/main.lua" &&
    assert_same_file "$REPO/kindle/patches/2-sui-frontlight-min.lua" "$DEVICE/koreader/patches/2-sui-frontlight-min.lua" &&
    assert_file "$DEVICE/koreader/icons/home.svg" &&
    assert_file "$DEVICE/.screensavers/f-01.png" &&
    assert_dir "$DEVICE/.books" &&
    assert_file "$DEVICE/emergency.sh"
}

test_second_run_applies_settings_on_the_kindle() {
    mtp_setup
    simpleui_started "$DEVICE"
    echo 'return { mine = true }' > "$DEVICE/koreader/settings.reader.lua"
    run_install --skip-logins
    assert_status 0 &&
    assert_output 'Eject the Kindle and start KOReader.' &&
    assert_grep 'mine = true' "$REPO"/Backups/KindlePaperWhite4_*/settings.reader.lua &&
    start_koreader "$DEVICE" &&
    assert_grep simpleui_layout "$DEVICE/koreader/settings/simpleui/sui_settings.lua" &&
    assert_grep '\["mine"\] = true' "$DEVICE/koreader/settings.reader.lua" &&
    assert_file "$DEVICE/koreader/settings/kindle_ui_installed.txt"
}

test_an_update_koreader_never_unpacked_is_replaced() {
    mtp_setup
    run_install --skip-logins
    assert_status 0 &&
    run_install --skip-logins
    assert_status 0 &&
    assert_output "hasn't unpacked that update yet" &&
    start_koreader "$DEVICE" &&
    assert_file "$DEVICE/koreader/plugins/simpleui.koplugin/main.lua"
}

test_drive_option_takes_an_mtp_location() {
    mtp_setup
    export FAKE_MTP_HIDDEN=1
    run_install --drive 'mtp://Fake_Kindle/Internal%20Storage' --skip-logins
    assert_status 0 &&
    assert_file "$DEVICE/koreader/kindle_ui_update.archive"
}

test_dry_run_changes_nothing_on_the_kindle() {
    mtp_setup
    simpleui_started "$DEVICE"
    local before
    before=$(snapshot "$DEVICE")
    run_install --skip-logins --dry-run
    assert_status 0 &&
    assert_output 'Dry run finished; nothing was written.' &&
    assert_equal "$(snapshot "$DEVICE")" "$before" 'the Kindle changed during a dry run'
}

test_files_the_installer_leaves_alone_stay_as_they_are() {
    mtp_setup
    simpleui_started "$DEVICE"
    mkdir -p "$DEVICE/koreader/plugins/other.koplugin" "$DEVICE/koreader/patches"
    echo mine > "$DEVICE/koreader/patches/2-my-own.lua"
    echo other > "$DEVICE/koreader/plugins/other.koplugin/main.lua"
    echo book > "$DEVICE/documents/book.epub"
    echo covers > "$DEVICE/koreader/settings/bookinfo_cache.sqlite3"
    echo history > "$DEVICE/koreader/settings/history.lua"
    echo notes > "$DEVICE/koreader/settings/Lëcture #1.lua"
    run_install --skip-logins
    assert_status 0 &&
    assert_grep notes "$REPO"/Backups/KindlePaperWhite4_*/settings/'Lëcture #1.lua' &&
    start_koreader "$DEVICE" &&
    assert_grep notes "$DEVICE/koreader/settings/Lëcture #1.lua" &&
    assert_grep mine "$DEVICE/koreader/patches/2-my-own.lua" &&
    assert_grep other "$DEVICE/koreader/plugins/other.koplugin/main.lua" &&
    assert_grep book "$DEVICE/documents/book.epub" &&
    assert_grep covers "$DEVICE/koreader/settings/bookinfo_cache.sqlite3" &&
    assert_grep history "$DEVICE/koreader/settings/history.lua"
}

test_screensavers_already_on_the_kindle_are_skipped() {
    mtp_setup
    mkdir -p "$DEVICE/.screensavers"
    echo 'on the kindle' > "$DEVICE/.screensavers/f-01.png"
    # The project's image is older than the Kindle's copy.
    touch -t 202001010000 "$REPO/kindle/screensavers/f-01.png"
    run_install --skip-logins
    assert_status 0 &&
    assert_output '0 copied' &&
    start_koreader "$DEVICE" &&
    assert_grep 'on the kindle' "$DEVICE/.screensavers/f-01.png"
}

test_files_dated_in_the_future_are_not_emptied() {
    mtp_setup
    simpleui_started "$DEVICE"
    mkdir -p "$DEVICE/.screensavers" "$DEVICE/koreader/icons" "$DEVICE/koreader/cache"
    echo 'on the kindle' > "$DEVICE/.screensavers/f-01.png"
    echo '<svg/>' > "$DEVICE/koreader/icons/simpleui_settings.svg"
    echo 'return {}' > "$DEVICE/koreader/defaults.custom.lua"
    echo 'cached' > "$DEVICE/koreader/cache/0123abcd"
    echo 'marker' > "$DEVICE/privesc_marker.txt"
    # The Kindle stamps files in UTC and the PC reads them as local time, so
    # files changed on it in the last hours look like they're from the future.
    local future
    future=$(date -d '+4 hours' +%Y%m%d%H%M.%S 2>/dev/null || date -v+4H +%Y%m%d%H%M.%S)
    touch -t "$future" "$DEVICE/.screensavers/f-01.png" "$DEVICE/koreader/icons/simpleui_settings.svg" \
        "$DEVICE/koreader/defaults.custom.lua" "$DEVICE/koreader/cache/0123abcd" "$DEVICE/privesc_marker.txt"
    # The project's image is older than the Kindle's copy: skipped.
    touch -t 202001010000 "$REPO/kindle/screensavers/f-01.png"
    run_install --skip-logins
    assert_status 0 &&
    start_koreader "$DEVICE" &&
    assert_grep 'on the kindle' "$DEVICE/.screensavers/f-01.png" &&
    assert_grep '<svg/>' "$DEVICE/koreader/icons/simpleui_settings.svg" &&
    assert_grep 'return {}' "$DEVICE/koreader/defaults.custom.lua" &&
    assert_grep 'cached' "$DEVICE/koreader/cache/0123abcd" &&
    assert_grep 'marker' "$DEVICE/privesc_marker.txt"
}

test_retired_files_are_deleted_when_koreader_starts() {
    mtp_setup
    mkdir -p "$DEVICE/koreader/plugins/rakuyomi.koplugin/sub" "$DEVICE/koreader/patches" \
             "$DEVICE/koreader/cache/fontlist"
    echo x > "$DEVICE/koreader/plugins/rakuyomi.koplugin/sub/main.lua"
    : > "$DEVICE/koreader/patches/2-ignore-rakuyomi-history.lua"
    echo x > "$DEVICE/koreader/cache/fontlist/fonts.dat"
    run_install --skip-logins
    assert_status 0 &&
    start_koreader "$DEVICE" &&
    assert_missing "$DEVICE/koreader/plugins/rakuyomi.koplugin" &&
    assert_missing "$DEVICE/koreader/patches/2-ignore-rakuyomi-history.lua" &&
    assert_missing "$DEVICE/koreader/cache/fontlist"
}

test_an_archive_that_never_arrived_fails_the_install() {
    mtp_setup
    export FAKE_GIO_DROP=/koreader/
    run_install --skip-logins
    assert_status 1 &&
    assert_output 'not copied: koreader/kindle_ui_update.archive'
}

test_no_kindle_over_mtp_fails() {
    mtp_setup
    rm -rf "$DEVICE/koreader"
    run_install --skip-logins
    assert_status 1 &&
    assert_output 'No Kindle with KOReader found'
}

run_tests
