#!/usr/bin/env bash
# The scripts that run on a Kindle, under busybox sh with only busybox's
# commands, as there (/bin/bash is a link to busybox): every case of
# install_sh_test.sh, on_kindle_test.sh and kpm_package_test.sh.
command -v busybox >/dev/null 2>&1 || { echo 'busybox not installed'; exit 1; }

KUI_BIN=$(mktemp -d "${TMPDIR:-/tmp}/kui_busybox.XXXXXX") || exit 1
trap 'rm -rf "$KUI_BIN"' EXIT
for applet in $(busybox --list); do ln -s "$(command -v busybox)" "$KUI_BIN/$applet"; done
export KUI_BIN KUI_SHELL='busybox sh'

failed=0
for t in install_sh_test.sh on_kindle_test.sh kpm_package_test.sh; do
    bash "$(dirname "$0")/$t" || failed=1
done
exit "$failed"
