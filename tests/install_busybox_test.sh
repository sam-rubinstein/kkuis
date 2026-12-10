#!/usr/bin/env bash
# install.sh under busybox sh with only busybox's commands, as on a Kindle
# (there /bin/bash is a link to busybox). Runs every install_sh_test.sh case.
command -v busybox >/dev/null 2>&1 || { echo 'busybox not installed'; exit 1; }

KUI_BIN=$(mktemp -d "${TMPDIR:-/tmp}/kui_busybox.XXXXXX") || exit 1
trap 'rm -rf "$KUI_BIN"' EXIT
for applet in $(busybox --list); do ln -s "$(command -v busybox)" "$KUI_BIN/$applet"; done
export KUI_BIN KUI_SHELL='busybox sh'

bash "$(dirname "$0")/install_sh_test.sh"
