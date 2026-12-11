#!/usr/bin/env bash
# kpm/kindle_ui: the KPM package that puts the kindle_ui scriptlet in the
# Kindle's library and, when tapped, downloads and installs the newest release.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

FAKES="$PROJECT/tests/fakes/kindle_bin"
PKG="$PROJECT/kpm/kindle_ui"

# in_package SCRIPT ARGS...: runs a package hook the way KPM does: with sh,
# from the package folder, against the fake Kindle.
in_package() {
    export FAKE_STATE="$WORK/state"
    mkdir -p "$FAKE_STATE"
    # shellcheck disable=SC2086 # KUI_SHELL is a command with arguments
    OUT=$(cd "$PKG" && PATH="$FAKES:${KUI_BIN:+$KUI_BIN:}$PATH" KUI_TOP="$KINDLE" KUI_KPM="$FAKES/kpm" \
        ${KUI_SHELL:-sh} "$@" 2>&1 </dev/null)
    STATUS=$?
}

# A release zip with a marker file, as tools/make_release.sh would build.
release_zip() {
    mkdir -p "$WORK/release/tools"
    echo 'echo installer' > "$WORK/release/install.sh"
    echo 'echo on kindle' > "$WORK/release/tools/on_kindle.sh"
    echo "$1" > "$WORK/release/version.txt"
    rm -f "$WORK/kindle_ui.zip"
    (cd "$WORK/release" && zip -q -r "$WORK/kindle_ui.zip" .)
    export FAKE_ZIP="$WORK/kindle_ui.zip"
}

APP() { echo "$KINDLE/kindle_ui/app"; }

# started N: launch.sh starts the install in the background; waits (up to
# 5 s) until it has been started N times in all.
started() {
    local n=0
    while [ "$(grep -c '^setsid' "$FAKE_STATE/events" 2>/dev/null)" != "$1" ] && [ "$n" -lt 50 ]; do
        sleep 0.1; n=$((n + 1))
    done
    assert_equal "$(grep -c '^setsid' "$FAKE_STATE/events" 2>/dev/null)" "$1" 'installs started'
}

test_installing_the_package_puts_the_scriptlet_in_the_library() {
    in_package "$PKG/install.sh"   # by full path, as KPM runs it
    assert_status 0 &&
    assert_file "$KINDLE/documents/kindle_ui.sh" &&
    assert_grep '^# Name: kindle_ui' "$KINDLE/documents/kindle_ui.sh"
}

test_uninstalling_removes_the_scriptlet_but_an_upgrade_keeps_it() {
    in_package install.sh
    in_package uninstall.sh upgrade
    assert_file "$KINDLE/documents/kindle_ui.sh" || return 1
    in_package uninstall.sh
    assert_status 0 &&
    assert_missing "$KINDLE/documents/kindle_ui.sh"
}

test_tapping_the_scriptlet_launches_the_package() {
    in_package kindle_ui.sh
    assert_status 0 &&
    assert_grep '^kpm launch kindle_ui' "$FAKE_STATE/events"
}

test_launch_downloads_the_release_and_starts_the_install() {
    release_zip 1
    in_package launch.sh
    assert_status 0 &&
    assert_grep 'https://github.com/sam-rubinstein/kkuis/releases/latest/download/kindle_ui.zip' "$FAKE_STATE/events" &&
    assert_equal "$(cat "$(APP)/version.txt")" 1 'unpacked release' &&
    started 1 &&
    assert_grep "^setsid sh $(APP)/tools/on_kindle.sh" "$FAKE_STATE/events"
}

test_update_keeps_backups_and_server_addresses() {
    release_zip 1
    in_package launch.sh
    mkdir -p "$(APP)/Backups/old" && echo kept > "$(APP)/Backups/old/settings.reader.lua"
    echo 'SHELFMARK_URL=https://books.example.com' > "$(APP)/servers.local"
    echo gone > "$(APP)/retired.txt"
    release_zip 2
    in_package launch.sh
    assert_status 0 &&
    assert_equal "$(cat "$(APP)/version.txt")" 2 'unpacked release' &&
    assert_file "$(APP)/Backups/old/settings.reader.lua" &&
    assert_file "$(APP)/servers.local" &&
    assert_missing "$(APP)/retired.txt"
}

test_failed_download_keeps_the_installed_release() {
    release_zip 1
    in_package launch.sh
    started 1 || return 1
    FAKE_CURL_FAIL=1 in_package launch.sh
    assert_status 1 &&
    assert_equal "$(cat "$(APP)/version.txt")" 1 'kept release' &&
    assert_grep 'download failed' "$FAKE_STATE/screen" &&
    started 1
}

test_broken_download_keeps_the_installed_release() {
    release_zip 1
    in_package launch.sh
    echo 'not a zip' > "$WORK/kindle_ui.zip"
    in_package launch.sh
    assert_status 1 &&
    assert_equal "$(cat "$(APP)/version.txt")" 1 'kept release' &&
    assert_grep 'download failed' "$FAKE_STATE/screen"
}

test_manifest_describes_the_package() {
    command -v jq >/dev/null 2>&1 || { fail_test 'jq is needed'; return 1; }
    assert_equal "$(jq -r '.id' "$PKG/manifest.json")" kindle_ui 'id' &&
    assert_equal "$(jq -r '.manifest_version' "$PKG/manifest.json")" 2 'manifest_version' &&
    assert_equal "$(jq -r '.version | length' "$PKG/manifest.json")" 3 'version parts'
}

run_tests
