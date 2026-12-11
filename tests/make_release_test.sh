#!/usr/bin/env bash
# tools/make_release.sh: the zip a Kindle downloads to install from itself.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# The project's own make_release.sh builds from git (tracked files only).
make_release() {
    OUT=$("$PROJECT/tools/make_release.sh" "$WORK/kindle_ui.zip" 2>&1)
    STATUS=$?
}

zip_has() { unzip -l "$WORK/kindle_ui.zip" | awk '{ print $4 }' | grep -qx -- "$1"; }
assert_in_zip() { zip_has "$1" || fail_test "missing from the zip: $1"; }
assert_not_in_zip() {
    unzip -l "$WORK/kindle_ui.zip" | awk '{ print $4 }' | grep -q -- "$1" && fail_test "should not be in the zip: $1"
    return 0
}

test_zip_has_what_installing_on_the_kindle_needs() {
    make_release
    assert_status 0 &&
    assert_in_zip install.sh &&
    assert_in_zip README.md &&
    assert_in_zip recipes/simpleui.lua &&
    assert_in_zip tools/apply_settings.lua &&
    assert_in_zip tools/on_kindle.sh &&
    assert_in_zip kindle/plugins/simpleui.koplugin/main.lua &&
    assert_in_zip kindle/patches/1-kui-unpack.lua &&
    assert_in_zip kindle/autostart/emergency.sh
}

test_zip_leaves_out_what_the_kindle_does_not_need() {
    make_release
    assert_status 0 &&
    assert_not_in_zip '^tests/' &&
    assert_not_in_zip '^server/' &&
    assert_not_in_zip '^tools/lua/' &&
    assert_not_in_zip '\.ps1$' &&
    assert_not_in_zip '\.local$' &&
    assert_not_in_zip 'fs_me' &&
    assert_not_in_zip '^\.git'
}

test_installer_from_the_zip_installs() {
    make_release
    assert_status 0 || return 1
    if ! { mkdir -p "$WORK/app" && unzip -q "$WORK/kindle_ui.zip" -d "$WORK/app"; }; then
        fail_test 'unzip failed'; return 1
    fi
    OUT=$(cd "$WORK/app" && sh install.sh --drive "$KINDLE" --skip-logins 2>&1 </dev/null)
    STATUS=$?
    assert_status 0 &&
    assert_output "Simple UI hasn't run on this Kindle yet" &&
    assert_file "$KINDLE/koreader/plugins/simpleui.koplugin/main.lua"
}

run_tests
