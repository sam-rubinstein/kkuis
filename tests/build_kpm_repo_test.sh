#!/usr/bin/env bash
# tools/build_kpm_repo.sh: the KPM repository GitHub Pages serves, read the
# way KPM reads it (repository manifest, then the package it points to).
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

build_repo() {
    OUT=$("$PROJECT/tools/build_kpm_repo.sh" "$WORK/site" 2>&1)
    STATUS=$?
    REPO_MANIFEST="$WORK/site/kpm/manifest.json"
}

# artifact: the package file the repository manifest points to; KPM takes
# the URL relative to the manifest's folder.
artifact() { echo "$WORK/site/kpm/$(jq -r '.packages.kindle_ui.artifacts[0].url' "$REPO_MANIFEST")"; }

test_repository_manifest_lists_the_kindle_ui_package() {
    command -v jq >/dev/null 2>&1 || { fail_test 'jq is needed'; return 1; }
    build_repo
    assert_status 0 &&
    assert_equal "$(jq -r '.manifest_version' "$REPO_MANIFEST")" 2 'manifest_version' &&
    assert_equal "$(jq -r '.id | test("^[a-z0-9]+$")' "$REPO_MANIFEST")" true 'repository id is alphanumeric' &&
    assert_equal "$(jq -r '[.name, .description] | map(length > 0) | all' "$REPO_MANIFEST")" true 'name and description' &&
    assert_equal "$(jq -c '.packages.kindle_ui.artifacts[0].version' "$REPO_MANIFEST")" \
        "$(jq -c '.version' "$PROJECT/kpm/kindle_ui/manifest.json")" 'artifact version' &&
    assert_equal "$(jq -r '.packages.kindle_ui | [.name, .author, .description] | map(length > 0) | all' "$REPO_MANIFEST")" \
        true 'package name, author and description' &&
    assert_file "$(artifact)"
}

test_package_installs_like_kpm_installs_it() {
    command -v jq >/dev/null 2>&1 || { fail_test 'jq is needed'; return 1; }
    build_repo
    assert_status 0 || return 1
    # KPM unpacks the gzip tar into the package folder and runs install.sh.
    if ! { mkdir -p "$WORK/pkg" && tar -xzf "$(artifact)" -C "$WORK/pkg"; }; then
        fail_test 'not a gzip tar'; return 1
    fi
    assert_same_file "$WORK/pkg/manifest.json" "$PROJECT/kpm/kindle_ui/manifest.json" &&
    assert_file "$WORK/pkg/launch.sh" &&
    assert_file "$WORK/pkg/uninstall.sh" || return 1
    OUT=$(KUI_TOP="$KINDLE" sh "$WORK/pkg/install.sh" 2>&1)
    STATUS=$?
    assert_status 0 &&
    assert_file "$KINDLE/documents/kindle_ui.sh"
}

test_package_files_are_at_the_top_of_the_archive() {
    build_repo
    assert_status 0 || return 1
    local names
    names=$(tar -tzf "$(artifact)" | sort | tr '\n' ' ')
    assert_equal "$names" 'install.sh kindle_ui.sh launch.sh manifest.json uninstall.sh ' 'archive entries'
}

run_tests
