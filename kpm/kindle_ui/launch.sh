#!/bin/sh
# KPM launch hook, run when the kindle_ui scriptlet is tapped: downloads the
# newest kindle_ui release into /mnt/us/kindle_ui/app and starts installing
# it (tools/on_kindle.sh, which shows its progress on the screen). A failed
# download leaves the release already there as it was.
URL=${KUI_URL:-https://github.com/sam-rubinstein/kindle-koreader-ui-setup/releases/latest/download/kindle_ui.zip}
DIR=${KUI_TOP:-/mnt/us}/kindle_ui
APP=$DIR/app
NEW=$DIR/app.new
ZIP=$DIR/download.zip
LOG=$DIR/install.log

EIPS=$(command -v eips 2>/dev/null || { [ -x /usr/sbin/eips ] && echo /usr/sbin/eips; })
ROW=1
say() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"
    echo "$1"
    [ -n "$EIPS" ] && "$EIPS" 1 "$ROW" "$1" >/dev/null 2>&1
    ROW=$((ROW + 1))
}

mkdir -p "$DIR"
say "kindle_ui: downloading the newest release..."
rm -rf "$NEW" "$ZIP"
if ! curl -fsSL --retry 2 -o "$ZIP" "$URL" >> "$LOG" 2>&1 ||
   ! unzip -q "$ZIP" -d "$NEW" >> "$LOG" 2>&1 ||
   [ ! -f "$NEW/tools/on_kindle.sh" ]; then
    rm -rf "$NEW" "$ZIP"
    say "kindle_ui: download failed. Is Wi-Fi on?"
    say "Details: kindle_ui/install.log"
    exit 1
fi

# Keep what earlier installs saved next to the installer.
for keep in Backups servers.local; do
    if [ -e "$APP/$keep" ]; then mv "$APP/$keep" "$NEW/"; fi
done
rm -rf "$APP" && mv "$NEW" "$APP" && rm -f "$ZIP"

# In its own session: it closes and starts KOReader, and must outlive KPM.
setsid sh "$APP/tools/on_kindle.sh" </dev/null >/dev/null 2>&1 &
