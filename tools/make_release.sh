#!/bin/sh
# make_release.sh OUT.zip: builds kindle_ui.zip, what a Kindle downloads to
# install from itself: the installer, its settings recipes and helper, and
# everything that goes onto the Kindle. Only files tracked by git are packed,
# so local files (servers.local, Backups/, FS Me fonts) never end up in it.
set -e

[ $# = 1 ] || { echo "usage: $0 OUT.zip" >&2; exit 2; }
case "$1" in /*) out=$1 ;; *) out=$(pwd)/$1 ;; esac
cd "$(dirname "$0")/.."

rm -f "$out"
git ls-files -- install.sh README.md recipes kindle tools/apply_settings.lua tools/on_kindle.sh |
    zip -q -X "$out" -@
echo "Built $out"
