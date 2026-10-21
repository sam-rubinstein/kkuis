#!/usr/bin/env bash
# Installs the kindle_ui KOReader setup from a Mac on a Kindle that connects
# over MTP (the 2024 Paperwhite, Colorsoft and basic Kindle; the Scribe).
# macOS can't open MTP devices by itself, so this uses libmtp:
#
#     brew install libmtp
#
# Quit anything else that talks to the Kindle first (Android File Transfer,
# OpenMTP, Calibre, Amazon's Send to Kindle): only one app can use it at a time.
# Close KOReader on the Kindle too: it saves its settings when it closes.
#
# Takes the same options as install.sh (--dry-run, --scale, --fs-me,
# --no-autostart, --skip-logins) and runs it, so the steps are the same: run
# it twice, starting KOReader once in between. The Kindle is read once, the
# install runs on a local copy, and only what changed is sent back.

ROOT=$(cd "$(dirname "$0")" && pwd)

for tool in mtp-folders mtp-files mtp-connect; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "libmtp's $tool is needed. Install it with: brew install libmtp" >&2
        exit 1
    fi
done

KUI_MTP=libmtp exec "$ROOT/install.sh" "$@"
