#!/usr/bin/env bash
# Installs the kindle_ui KOReader setup on a Kindle connected over USB.
# Shell version of install.ps1, for macOS, Linux and Git Bash on Windows.
#
# The Kindle must be jailbroken with KOReader installed and started at least
# once. Close KOReader before connecting the Kindle.
#
# Run the installer twice:
#   1. First run copies the plugins, patches, fonts and icons.
#      Then eject the Kindle, start KOReader once and let it finish starting
#      (Simple UI sets itself up), close KOReader and connect the Kindle again.
#   2. Second run applies the settings, sized for this Kindle's screen.
#
# Running it again later is safe: files are updated and the settings are
# merged in again. Settings files are backed up to Backups/ before changes.
#
# The model, screen size and dpi come from KOReader's own log (crash.log).
#
# The settings step asks for the server addresses (Shelfmark, Suwayomi,
# Grimmory; remembered in servers.local) and for this Kindle's logins:
# Shelfmark, Suwayomi, Grimmory's OPDS catalog and Grimmory's progress sync.
# Logins go straight onto the Kindle and are not stored on this computer.
# Leave a username empty to keep the login the Kindle already has.
#
# Needs Lua 5.3 or newer (lua5.4 from your package manager, or Homebrew's lua).
# On Windows the bundled tools/lua/lua55.exe is used. Set LUA=/path/to/lua to pick one.
#
# Usage: ./install.sh [--drive PATH] [--dry-run] [--scale N] [--fs-me]
#   -d, --drive PATH  Kindle mount point, e.g. /Volumes/Kindle or /media/$USER/Kindle,
#                     or the storage of an MTP Kindle as a gio location, e.g.
#                     'mtp://Amazon_Kindle_.../Internal%20Storage' (Linux)
#                     (found automatically when only one Kindle is connected)
#   -n, --dry-run     show what would be changed without writing anything
#   -s, --scale N     home screen scale between 0.5 and 1.0, instead of the one
#                     worked out from the screen size (0.85, or less on a screen
#                     smaller than 6" 1072x1448)
#   --fs-me           install locally supplied FS Me fonts from kindle/fonts/fs_me
#                     and use them for the UI, Bookshelf, and Reading Insights
#   --no-autostart    don't install the KOReader autostart (emergency.sh); without
#                     this, KOReader starts by itself after the Kindle reboots
#   --skip-logins     don't ask anything: keep the Kindle's logins and use the
#                     server addresses saved in servers.local by an earlier run

ROOT=$(cd "$(dirname "$0")" && pwd)
KINDLE="$ROOT/kindle"   # everything that goes onto the Kindle
APPLY="$ROOT/tools/apply_settings.lua"
FS_ME_DIR="$KINDLE/fonts/fs_me"

# KOReader version this setup was built and tested on.
TESTED_KOREADER=v2026.07.2

# macOS: don't write ._* metadata files onto the Kindle (KOReader would try
# to load ._*.lua files in patches/ as patches).
export COPYFILE_DISABLE=1
export LC_ALL=C

DRIVE=
DRY_RUN=0
SCALE=
NO_AUTOSTART=0
SKIP_LOGINS=0
USE_FS_ME=0

usage() { sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
    case "$1" in
        -d|--drive)   DRIVE=$2; shift 2 ;;
        --drive=*)    DRIVE=${1#*=}; shift ;;
        -n|--dry-run) DRY_RUN=1; shift ;;
        -s|--scale)   SCALE=$2; shift 2 ;;
        --scale=*)    SCALE=${1#*=}; shift ;;
        --fs-me)      USE_FS_ME=1; shift ;;
        --no-autostart) NO_AUTOSTART=1; shift ;;
        --skip-logins) SKIP_LOGINS=1; shift ;;
        -h|--help)    usage 0 ;;
        *) echo "Unknown option: $1" >&2; usage 2 ;;
    esac
done

if [ -t 1 ]; then
    C_STEP=$'\033[36m'; C_WARN=$'\033[33m'; C_FAIL=$'\033[31m'; C_OK=$'\033[32m'; C_DRY=$'\033[35m'; C_END=$'\033[0m'
else
    C_STEP=; C_WARN=; C_FAIL=; C_OK=; C_DRY=; C_END=
fi
WARNINGS=

step() { printf '\n%s== %s%s\n' "$C_STEP" "$1" "$C_END"; }
info() { printf '   %s\n' "$1"; }
warn() { printf '   %s! %s%s\n' "$C_WARN" "$1" "$C_END"; WARNINGS="$WARNINGS    - $1
"; }
fail() { printf '\n%s%s%s\n' "$C_FAIL" "$1" "$C_END" >&2; exit 1; }

if [ "$USE_FS_ME" = 1 ]; then
    for name in 'FS Me-Regular.otf' 'FS Me-Bold.otf' 'FS Me-Heavy.otf' \
                'FS Me-Light.otf' 'FS Me-Italic.otf' 'FS Me-Bold Italic.otf' \
                'FS Me-Heavy Italic.otf' 'FS Me-Light Italic.otf'; do
        [ -f "$FS_ME_DIR/$name" ] || fail "FS Me font missing: $FS_ME_DIR/$name. Place your licensed OTF files there, or omit --fs-me."
    done
fi

# ── Lua ─────────────────────────────────────────────────────────────────────

find_lua() {
    if [ -n "$LUA" ]; then echo "$LUA"; return; fi
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*)
            if [ -x "$ROOT/tools/lua/lua55.exe" ]; then echo "$ROOT/tools/lua/lua55.exe"; return; fi ;;
    esac
    for l in lua5.5 lua55 lua5.4 lua54 lua5.3 lua53 lua; do
        if command -v "$l" >/dev/null 2>&1; then echo "$l"; return; fi
    done
}

LUA_BIN=$(find_lua)
[ -n "$LUA_BIN" ] || fail "Lua 5.3 or newer is needed (e.g. 'brew install lua' or 'sudo apt install lua5.4')."
"$LUA_BIN" -e 'assert(math.type, "Lua 5.3+ needed")' >/dev/null 2>&1 ||
    fail "$LUA_BIN is too old: Lua 5.3 or newer is needed. Set LUA=/path/to/lua."
[ -f "$APPLY" ] || fail "Missing $APPLY"

# Windows-native Lua wants Windows paths.
lua_path() {
    if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi
}

# ── Find the Kindle ─────────────────────────────────────────────────────────

is_kindle() { [ -f "$1/koreader/reader.lua" ] && [ -d "$1/documents" ]; }

find_kindle() {
    if [ -n "$DRIVE" ]; then
        local d=${DRIVE%/}
        # Git Bash: accept G: or G:\ too.
        case "$d" in [A-Za-z]:|[A-Za-z]:\\) d=/$(echo "${d%%:*}" | tr 'A-Z' 'a-z') ;; esac
        [ -f "$d/koreader/reader.lua" ] || fail "No KOReader found on $d (expected $d/koreader/reader.lua)."
        echo "$d"
        return
    fi
    local found= count=0 d candidates prefix
    candidates=$(printf '%s\n' /Volumes/* /media/* /media/*/* /run/media/*/* /mnt/*)
    # Windows drive letters aren't listed in /, so no glob.
    case "$(uname -s)" in
        MINGW*|MSYS*) prefix=/ ;;
        CYGWIN*)      prefix=/cygdrive/ ;;
        *)            prefix= ;;
    esac
    if [ -n "$prefix" ]; then
        for d in a b c d e f g h i j k l m n o p q r s t u v w x y z; do
            candidates="$candidates
$prefix$d"
        done
    fi
    while IFS= read -r d; do
        [ -d "$d" ] || continue
        if is_kindle "$d"; then found="$found$d
"; count=$((count + 1)); fi
    done <<EOF
$candidates
EOF
    # None mounted: the caller looks for a Kindle over MTP.
    [ "$count" -gt 0 ] || return 2
    [ "$count" -eq 1 ] || fail "Several Kindles connected:
${found}Pick one with --drive."
    printf '%s' "$found" | head -n 1
}

TMP='' MTP_ROOT='' MTP_WORK='' LOOK_MTP=0
cleanup() {
    [ -z "$TMP" ] || rm -rf "$TMP"
    [ -z "$MTP_WORK" ] || rm -rf "$MTP_WORK"
}
trap cleanup EXIT

# Kindles that connect over MTP (the 2024 models, the Scribe) don't mount as
# a drive. The installer then works on a local copy of what it needs from the
# Kindle and sends the changes back at the end (tools/mtp_stage.sh).
# install-mac-mtp.sh sets KUI_MTP=libmtp; Linux uses gio.
case "$DRIVE" in *://*) MTP_ROOT=$DRIVE ;; esac
if [ "${KUI_MTP:-}" = libmtp ] && [ -z "$DRIVE" ]; then
    LOOK_MTP=1
elif [ -z "$MTP_ROOT" ]; then
    K=$(find_kindle)
    case $? in 0) ;; 2) LOOK_MTP=1 ;; *) exit 1 ;; esac
fi
if [ -n "$MTP_ROOT" ] || [ "$LOOK_MTP" = 1 ]; then
    # shellcheck source=tools/mtp_stage.sh
    . "$ROOT/tools/mtp_stage.sh"
    if [ "${KUI_MTP:-}" = libmtp ]; then
        # shellcheck source=tools/mtp_libmtp.sh
        . "$ROOT/tools/mtp_libmtp.sh"
        not_found="No Kindle with KOReader found over MTP. Connect it over USB, quit other apps that use it (Android File Transfer, OpenMTP), and try again."
    else
        # shellcheck source=tools/mtp_gio.sh
        . "$ROOT/tools/mtp_gio.sh"
        not_found="No Kindle with KOReader found. Connect it over USB (close KOReader first) or pass --drive /path/to/Kindle"
        [ "$(uname -s)" != Darwin ] || not_found="$not_found
A Kindle that connects over MTP (2024 models, Scribe)? Run ./install-mac-mtp.sh instead."
    fi
    MTP_WORK=$(mktemp -d "${TMPDIR:-/tmp}/kindle_ui_mtp.XXXXXX") || fail "Couldn't create a temp folder."
    [ -n "$MTP_ROOT" ] || MTP_ROOT=$(mtp_find) || fail "$not_found"
    step "Kindle on $MTP_ROOT (over MTP)"
    info 'Close KOReader on the Kindle first: it saves its settings when it closes.'
    STAGE="$MTP_WORK/kindle"
    info 'Reading the Kindle...'
    stage_pull || fail "Couldn't read the Kindle over MTP. Nothing was changed on it."
    [ "$STAGE_PENDING" = 0 ] ||
        warn "KOReader hasn't started since the last install, so it hasn't unpacked that update yet. This run replaces it."
    K=$STAGE
fi
KO="$K/koreader"

# send_to_kindle: over MTP, send what changed in the local copy to the Kindle.
send_to_kindle() {
    [ -n "$MTP_ROOT" ] && [ "$DRY_RUN" = 0 ] || return 0
    step 'Copying to the Kindle over MTP'
    stage_push || fail "Not everything reached the Kindle. Run the installer again."
    info 'KOReader unpacks the update the next time it starts.'
}

# ── Identify the device ─────────────────────────────────────────────────────

[ -n "$MTP_ROOT" ] || step "Kindle on $K"
LOG="$KO/crash.log"
[ -f "$LOG" ] || fail "No $LOG yet. Start KOReader on this Kindle once, close it, then run this again."

# Last values in the log; the resolution is printed over several lines.
DEVICE_INFO=$(tr -d '\000' < "$LOG" | awk '
    /initializing for device / {
        s = $0; sub(/.*initializing for device /, "", s); sub(/[ \t\r].*/, "", s); model = s
    }
    /framebuffer resolution:/ { n = 4; h = ""; w = "" }
    n > 0 {
        n--
        if (match($0, /h = [0-9]+/)) h = substr($0, RSTART + 4, RLENGTH - 4)
        if (match($0, /w = [0-9]+/)) w = substr($0, RSTART + 4, RLENGTH - 4)
        if (h != "" && w != "") { H = h; W = w; n = 0 }
    }
    /Screen density set to [0-9]+/ {
        match($0, /set to [0-9]+/); dpi = substr($0, RSTART + 7, RLENGTH - 7)
    }
    END { print model; print H; print W; print dpi }')
MODEL=$(echo "$DEVICE_INFO" | sed -n 1p)
HEIGHT=$(echo "$DEVICE_INFO" | sed -n 2p)
WIDTH=$(echo "$DEVICE_INFO" | sed -n 3p)
DPI=$(echo "$DEVICE_INFO" | sed -n 4p)
# KOReader logs the density only in some cases (not on a Paperwhite 6), so
# otherwise take the model's display_dpi from KOReader's Kindle device list.
if [ -z "$DPI" ]; then
    case "$MODEL" in
        KindlePaperWhite|KindlePaperWhite2) DPI=212 ;;
        KindleVoyage|KindlePaperWhite3|KindleOasis|KindleOasis2|KindleOasis3|KindlePaperWhite4|\
        KindlePaperWhite5|KindlePaperWhite5SE|KindlePaperWhite6|KindleBasic4|KindleBasic5|\
        KindleScribe|KindleScribe3|KindleColorSoft|KindleScribeColorSoft) DPI=300 ;;
    esac
fi
if [ -z "$HEIGHT" ] || [ -z "$WIDTH" ] || [ -z "$DPI" ]; then
    fail "Couldn't read the screen size from $LOG. Start KOReader once, close it, then run this again."
fi
[ -n "$MODEL" ] || MODEL=Kindle
# Portrait sizes
if [ "$WIDTH" -gt "$HEIGHT" ]; then t=$WIDTH; WIDTH=$HEIGHT; HEIGHT=$t; fi

# Hard-float KOReader (kindlehf, firmware 5.16.3+) links against ld-linux-armhf.
if head -c 8192 "$KO/luajit" 2>/dev/null | tr -d '\000' | grep -q 'ld-linux-armhf'; then
    HARD_FLOAT=1; FLOAT_NAME=kindlehf
else
    HARD_FLOAT=0; FLOAT_NAME='kindle, soft-float'
fi

if [ -f "$KO/git-rev" ]; then KO_VERSION=$(tr -d ' \r\n' < "$KO/git-rev"); else KO_VERSION=unknown; fi

info "Model:    $MODEL"
info "Screen:   ${WIDTH}x${HEIGHT} @ $DPI dpi"
info "KOReader: $KO_VERSION ($FLOAT_NAME)"
# Models KOReader drives a warm light on (hasNaturalLight in its Kindle device
# list); Simple UI's quick settings then show a Warmth row under Frontlight.
case "$MODEL" in
    KindleOasis3|KindlePaperWhite5|KindlePaperWhite5SE|KindlePaperWhite6|KindleScribe|\
    KindleScribe3|KindleColorSoft|KindleScribeColorSoft) info 'Warm light: yes' ;;
    *) info 'Warm light: no' ;;
esac
if [ "$KO_VERSION" != "$TESTED_KOREADER" ]; then
    warn "This setup was tested on KOReader $TESTED_KOREADER. Update KOReader if plugins misbehave."
fi

# Home screen scale: the screen's size in inches against the original design
# screen (1264x1680 @ 300 dpi). Smaller screens shrink to fit, but the scale is
# never above 0.85, which suits both a 6" 1072x1448 and a 7" 1272x1696 Kindle.
# Rounded to 0.05. Same as tools/HomeScale.ps1 for install.ps1.
if [ -z "$SCALE" ]; then
    SCALE=$(awk -v h="$HEIGHT" -v w="$WIDTH" -v dpi="$DPI" 'BEGIN {
        r = (h / dpi) / (1680 / 300); rw = (w / dpi) / (1264 / 300)
        if (rw < r) r = rw
        if (r > 0.85) r = 0.85; if (r < 0.5) r = 0.5
        printf "%.2f", int(r * 20 + 0.5) / 20 }')
else
    awk -v s="$SCALE" 'BEGIN { exit !(s + 0 >= 0.5 && s + 0 <= 1.0) }' || fail "--scale must be between 0.5 and 1.0."
    SCALE=$(awk -v s="$SCALE" 'BEGIN { printf "%.2f", s }')
fi
info "Home screen scale: $SCALE"

[ "$DRY_RUN" = 1 ] && printf '\n   %sDRY RUN: nothing will be written.%s\n' "$C_DRY" "$C_END"

# ── Back up settings ────────────────────────────────────────────────────────

STAMP=$(date +%Y-%m-%d_%H%M%S)
BACKUP="$ROOT/Backups/${MODEL}_$STAMP"
if [ "$DRY_RUN" = 0 ]; then
    step "Backing up settings to $BACKUP"
    mkdir -p "$BACKUP" || fail "Couldn't create $BACKUP"
    [ -f "$KO/settings.reader.lua" ] && cp "$KO/settings.reader.lua" "$BACKUP/"
    if [ -d "$KO/settings" ]; then
        # bookinfo_cache is only a cover cache and can be large.
        (cd "$KO/settings" && find . -type f ! -name 'bookinfo_cache.sqlite3*' ! -name '._*') |
        while IFS= read -r f; do
            mkdir -p "$BACKUP/settings/$(dirname "$f")" && cp "$KO/settings/$f" "$BACKUP/settings/$f" || exit 1
        done || fail "Backup failed."
    fi
    ls -1 "$KO/plugins" > "$BACKUP/plugins_before.txt"
fi

# ── Copy files ──────────────────────────────────────────────────────────────

# Copies a folder's contents into another, skipping git files.
copy_dir() {
    local from=$1 to=$2
    if [ ! -d "$from" ]; then warn "Missing: $from"; return; fi
    [ "$DRY_RUN" = 1 ] && return
    mkdir -p "$to" || fail "Copy failed: $from -> $to"
    if command -v rsync >/dev/null 2>&1; then
        rsync -rt --exclude=.git --exclude=.github --exclude=.gitignore --exclude='._*' "$from/" "$to/" ||
            fail "Copy failed: $from -> $to"
    else
        (cd "$from" && find . \( -name .git -o -name .github \) -prune -o \
            \( -type d -o -type f ! -name .gitignore ! -name '._*' \) -print) |
        while IFS= read -r f; do
            if [ -d "$from/$f" ]; then mkdir -p "$to/$f" || exit 1
            else cp "$from/$f" "$to/$f" || exit 1; fi
        done || fail "Copy failed: $from -> $to"
    fi
}

# copy_files FROM_DIR PATTERN TO_DIR [PREFIX] [SUFFIX_TO_DROP]
# Sets COPIED to the number of files matched.
copy_files() {
    local from=$1 pattern=$2 to=$3 prefix=$4 drop=$5 f name
    COPIED=0
    for f in "$from"/$pattern; do
        [ -f "$f" ] || continue
        COPIED=$((COPIED + 1))
        [ "$DRY_RUN" = 1 ] && continue
        name=$(basename "$f")
        [ -n "$drop" ] && name=${name%"$drop"}
        mkdir -p "$to" && cp "$f" "$to/$prefix$name" || fail "Copy failed: $f"
    done
    [ "$COPIED" -gt 0 ] || warn "Nothing matches $from/$pattern"
}

step Plugins
# Every plugin in kindle/plugins, under the same folder name.
for src in "$KINDLE"/plugins/*.koplugin; do
    [ -d "$src" ] || continue
    name=$(basename "$src")
    copy_dir "$src" "$KO/plugins/$name"
    info "${name%.koplugin}"
done
# Replaced by manga.koplugin (manga is downloaded by the home server now).
for old in "$KO/plugins/rakuyomi.koplugin" "$KO/rakuyomi" "$KO/settings/suwayomi_thumbnails" \
           "$KO/plugins/suwayomi.koplugin" \
           "$KO/patches/2-ignore-rakuyomi-history.lua" "$KO/settings/suwayomi.lua"; do
    if [ -e "$old" ]; then
        [ "$DRY_RUN" = 0 ] && rm -rf "$old"
        info "removed $(basename "$old")"
    fi
done

step Patches
copy_files "$KINDLE/patches" '*.lua' "$KO/patches"
info "$COPIED patches"

step Fonts
# Each folder in kindle/fonts becomes koreader/fonts/<folder>.
families=
for family in "$KINDLE"/fonts/*/; do
    [ -d "$family" ] || continue
    name=$(basename "$family")
    [ "$name" = fs_me ] && [ "$USE_FS_ME" = 0 ] && continue
    found=0
    for f in "$family"*.ttf "$family"*.otf; do
        [ -f "$f" ] || continue
        found=1
        [ "$DRY_RUN" = 1 ] && continue
        mkdir -p "$KO/fonts/$name" && cp "$f" "$KO/fonts/$name/" || fail "Copy failed: $f"
    done
    [ "$found" = 1 ] || warn "No fonts in $family"
    families="${families:+$families, }$name"
done
# KOReader caches its font list; drop it so the new fonts are picked up.
[ "$DRY_RUN" = 0 ] && rm -rf "$KO/cache/fontlist"
info "$families"

step Icons
I="$KINDLE/icons"
copy_files "$I/stroke10" '*.svg' "$KO/settings/simpleui/sui_icons" hg-
copy_files "$I/stroke15" '*.svg' "$KO/icons/hugeicons15"
copy_files "$I/white15"  '*.svg' "$KO/icons/hugeicons15w"
# KOReader's own toolbar/menu icons replaced by Hugeicons.
while read -r target icon; do
    src="$I/stroke10/$icon.svg"
    if [ ! -f "$src" ]; then warn "Missing icon $src"; continue; fi
    [ "$DRY_RUN" = 0 ] && cp "$src" "$KO/icons/$target.svg"
done <<'EOF'
appbar.filebrowser bookshelf-02
appbar.menu        menu-07
appbar.navigation  book-bookmark-02
appbar.search      search-02
appbar.settings    settings-02
appbar.tools       tools
appbar.typeset     edge-style
back.top.rtl       arrow-up-01
back.top           arrow-up-from-dot
book.opened        book-open-02
bookmark           bookmark-02
cancel             cancel-01
close              cancel-01
exit               cancel-01
chevron.first      arrow-left-double
chevron.last       arrow-right-double
chevron.left       arrow-left-01
chevron.right      arrow-right-01
chevron.up         arrow-up-01
home               home-12
EOF
info 'Simple UI, toolbar, power menu and system icons'

step Folders
for d in "$K/.books" "$K/.screensavers"; do
    [ "$DRY_RUN" = 0 ] && mkdir -p "$d"
    info "$d"
done

# Sleep screen images, resized to this screen: KOReader stretches them to the
# screen anyway, and decoding a huge image at sleep is slow and can run the
# Kindle out of memory. Images already on the Kindle are skipped unless the
# source is newer.
step Screensavers
if command -v magick >/dev/null 2>&1; then RESIZER=magick
elif command -v convert >/dev/null 2>&1 && convert -version 2>/dev/null | grep -q ImageMagick; then RESIZER=convert
elif command -v sips >/dev/null 2>&1; then RESIZER=sips
else RESIZER=; fi

# resize_image SRC DST: stretch to the screen size, landscape kept landscape.
resize_image() {
    local w=$WIDTH h=$HEIGHT dims
    case "$RESIZER" in
        magick|convert)
            dims=$("$RESIZER" identify -format '%w %h' "$1[0]" 2>/dev/null ||
                   identify -format '%w %h' "$1[0]" 2>/dev/null)
            set -- "$1" "$2" $dims
            [ -n "$4" ] && [ "$3" -gt "$4" ] && { w=$HEIGHT; h=$WIDTH; }
            if [ "$RESIZER" = magick ]; then magick "$1[0]" -resize "${w}x${h}!" "PNG:$2"
            else convert "$1[0]" -resize "${w}x${h}!" "PNG:$2"; fi ;;
        sips)
            dims=$(sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk '/pixel/ { printf "%s ", $2 }')
            set -- "$1" "$2" $dims
            [ -n "$4" ] && [ "$3" -gt "$4" ] && { w=$HEIGHT; h=$WIDTH; }
            sips -s format png -z "$h" "$w" "$1" --out "$2" >/dev/null ;;
        *)
            cp "$1" "$2" ;;
    esac
}

copied=0 skipped=0 found=0
for f in "$KINDLE"/screensavers/*.png "$KINDLE"/screensavers/*.jpg "$KINDLE"/screensavers/*.jpeg; do
    [ -f "$f" ] || continue
    found=$((found + 1))
    name=$(basename "$f"); name=${name%.*}
    if [ -n "$RESIZER" ]; then dst="$K/.screensavers/$name.png"; else dst="$K/.screensavers/$(basename "$f")"; fi
    # -nt: source newer than the copy on the Kindle (or no copy yet)
    if [ -f "$dst" ] && [ ! "$f" -nt "$dst" ]; then skipped=$((skipped + 1)); continue; fi
    copied=$((copied + 1))
    [ "$DRY_RUN" = 1 ] && continue
    resize_image "$f" "$dst" || fail "Couldn't copy screensaver $f"
done
if [ "$found" = 0 ]; then
    info 'None in kindle/screensavers'
elif [ -n "$RESIZER" ]; then
    info "$copied copied at ${WIDTH}x${HEIGHT}, $skipped already there"
else
    info "$copied copied, $skipped already there"
    [ "$copied" -gt 0 ] && warn "Screensavers copied full size: install ImageMagick (or use install.ps1) so they're resized to the screen. Very large images can make sleep slow."
fi

# KOReader autostart: the jailbreak runs /mnt/us/emergency.sh on every boot.
step Autostart
AUTOSTART_DST="$K/emergency.sh"
if [ "$NO_AUTOSTART" = 1 ]; then
    info 'Skipped (--no-autostart)'
elif [ -f "$AUTOSTART_DST" ] && ! grep -q 'KOReader autostart' "$AUTOSTART_DST"; then
    warn "Autostart skipped: $AUTOSTART_DST is someone else's emergency script. Leaving it alone."
else
    if [ "$DRY_RUN" = 0 ]; then
        cp "$KINDLE/autostart/emergency.sh" "$AUTOSTART_DST" || fail "Couldn't copy the autostart script."
    fi
    info 'KOReader starts after a reboot (delete emergency.sh on the Kindle to turn off)'
fi

# ── Settings ────────────────────────────────────────────────────────────────

SUI="$KO/settings/simpleui/sui_settings.lua"
MARKER="$KO/settings/kindle_ui_installed.txt"

if [ ! -f "$SUI" ]; then
    send_to_kindle
    step 'Next step'
    printf '%s' "$C_OK"
    if [ "${KUI_MTP:-}" = libmtp ]; then rerun=./install-mac-mtp.sh; else rerun=./install.sh; fi
    cat <<EOF
   Files are in place. Simple UI hasn't run on this Kindle yet, so its
   settings can't be applied safely yet.

     1. Eject the Kindle and start KOReader.
     2. Wait for the Simple UI home screen (finish or skip its welcome screens).
     3. Close KOReader (Exit), connect the Kindle again and run:
          $rerun
EOF
    printf '%s' "$C_END"
    exit 0
fi

# apply_recipe SETTINGS_FILE RECIPE [--merge]
apply_recipe() {
    local file=$1 recipe=$2 out
    set -- "$(lua_path "$APPLY")" "$(lua_path "$file")" "$(lua_path "$recipe")" ${3:+"$3"}
    [ "$DRY_RUN" = 1 ] && set -- "$@" --dry-run
    out=$("$LUA_BIN" "$@" 2>&1) || fail "Applying $recipe failed:
$out"
    printf '   %-28s %s\n' "$(basename "$recipe")" "$(echo "$out" | tail -n 1 | tr -d '\r' | sed 's/^.*: //')"
}

# ── Logins ──────────────────────────────────────────────────────────────────
# Passed to the recipes as KUI_* environment variables of this script only,
# so they end up in the Kindle's settings and nowhere on this computer.

# read_login NAME LABEL: sets KUI_<NAME>_USER and LOGIN_PASS, or returns 1
# when the username or password is left empty.
read_login() {
    local user
    LOGIN_PASS=
    printf '   %s username: ' "$2"
    IFS= read -r user </dev/tty || return 1
    if [ -z "$user" ]; then info "(keeping the Kindle's $2 login)"; return 1; fi
    printf '   %s password: ' "$2"
    stty -echo </dev/tty 2>/dev/null
    IFS= read -r LOGIN_PASS </dev/tty
    stty echo </dev/tty 2>/dev/null
    printf '\n'
    if [ -z "$LOGIN_PASS" ]; then info "(no password: keeping the Kindle's $2 login)"; return 1; fi
    export "KUI_$1_USER=$user"
}

md5hex() {
    if command -v md5sum >/dev/null 2>&1; then printf '%s' "$1" | md5sum | cut -c1-32
    else md5 -q -s "$1"; fi
}

if [ "$SKIP_LOGINS" = 1 ] || [ "$DRY_RUN" = 1 ] || ! [ -r /dev/tty ]; then INTERACTIVE=0
else INTERACTIVE=1; fi

# ── Server addresses ────────────────────────────────────────────────────────
# Shelfmark, Suwayomi and Grimmory are asked for here so they never live in
# the repo. They're remembered (addresses only, no logins) in servers.local
# next to this script, which git ignores, so later runs just confirm them.
SERVERS_FILE="$ROOT/servers.local"
SHELFMARK_URL= SUWAYOMI_URL= GRIMMORY_URL=
if [ -f "$SERVERS_FILE" ]; then
    while IFS='=' read -r key value; do
        value=$(printf '%s' "$value" | tr -d ' \r')
        case "$key" in
            SHELFMARK_URL) SHELFMARK_URL=$value ;;
            SUWAYOMI_URL)  SUWAYOMI_URL=$value ;;
            GRIMMORY_URL)  GRIMMORY_URL=$value ;;
        esac
    done < "$SERVERS_FILE"
fi
if [ "$INTERACTIVE" = 1 ]; then
    step 'Server addresses (Enter keeps the one in brackets)'
    for name in Shelfmark Suwayomi Grimmory; do
        var=$(printf '%s' "$name" | tr 'a-z' 'A-Z')_URL
        eval "current=\$$var"
        printf '   %s address, e.g. https://%s.example.com [%s]: ' "$name" \
            "$(printf '%s' "$name" | tr 'A-Z' 'a-z')" "$current"
        IFS= read -r answer </dev/tty
        answer=$(printf '%s' "$answer" | tr -d ' ')
        if [ -n "$answer" ]; then
            case "$answer" in http://*|https://*) ;; *) answer="https://$answer" ;; esac
            eval "$var=\${answer%/}"
        fi
    done
    printf 'SHELFMARK_URL=%s\nSUWAYOMI_URL=%s\nGRIMMORY_URL=%s\n' \
        "$SHELFMARK_URL" "$SUWAYOMI_URL" "$GRIMMORY_URL" > "$SERVERS_FILE"
fi
for name in Shelfmark Suwayomi Grimmory; do
    var=$(printf '%s' "$name" | tr 'a-z' 'A-Z')_URL
    eval "value=\$$var"
    if [ -n "$value" ]; then export "KUI_$var=$value"
    else info "No $name address: keeping the Kindle's"; fi
done

if [ "$INTERACTIVE" = 0 ]; then
    step 'Logins: skipped, keeping the ones on the Kindle'
else
    step 'Logins (Enter on a username keeps what the Kindle has)'
    read_login SHELFMARK 'Shelfmark' && export "KUI_SHELFMARK_PASS=$LOGIN_PASS"
    read_login SUWAYOMI 'Suwayomi' && export "KUI_SUWAYOMI_PASS=$LOGIN_PASS"
    read_login OPDS 'Grimmory OPDS' && export "KUI_OPDS_PASS=$LOGIN_PASS"
    # KOReader stores the MD5 of the sync password, not the password.
    read_login SYNC 'Grimmory progress sync' && export "KUI_SYNC_KEY=$(md5hex "$LOGIN_PASS")"
    LOGIN_PASS=
fi

# First settings pass starts Simple UI from a clean slate (keeping only its
# bookkeeping flags); later runs merge, keeping what the plugins added.
if [ -f "$MARKER" ]; then FIRST_PASS=0; step 'Settings (update)'
else FIRST_PASS=1; step 'Settings (first time)'; fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/kindle_ui.XXXXXX") || fail "Couldn't create a temp folder."

# Screen profile: the 1072x1448 profile with this Kindle's scale.
sed -E "s/local S = [0-9.]+/local S = $SCALE/" "$ROOT/recipes/profile_1072x1448.lua" > "$TMP/profile.lua"

R="$ROOT/recipes"
if [ "$USE_FS_ME" = 1 ]; then export KUI_UI_FONT=fsme
else export KUI_UI_FONT=inclusivesans; fi
apply_recipe "$KO/settings.reader.lua" "$R/koreader.lua" --merge
apply_recipe "$KO/settings.reader.lua" "$R/reader_plugins.lua" --merge
if [ "$FIRST_PASS" = 1 ]; then apply_recipe "$SUI" "$R/simpleui.lua"
else apply_recipe "$SUI" "$R/simpleui.lua" --merge; fi
apply_recipe "$SUI" "$TMP/profile.lua" --merge

apply_recipe "$KO/settings/opds.lua" "$R/opds.lua" --merge
apply_recipe "$KO/settings/kosync.lua" "$R/kosync.lua" --merge

[ "$DRY_RUN" = 0 ] && mkdir -p "$KO/settings/bookshelf"
apply_recipe "$KO/settings/bookshelf/settings.lua" "$R/bookshelf.lua" --merge
apply_recipe "$KO/settings/bookends.lua" "$R/bookends.lua" --merge

if [ "$DRY_RUN" = 0 ]; then
    echo "kindle_ui installed $STAMP on $MODEL (${WIDTH}x${HEIGHT} @ $DPI dpi, scale $SCALE)" > "$MARKER"
fi

send_to_kindle

# ── Done ────────────────────────────────────────────────────────────────────

step Done
if [ -n "$WARNINGS" ]; then
    printf '   %sWarnings:\n%s%s' "$C_WARN" "$WARNINGS" "$C_END"
fi
if [ "$DRY_RUN" = 1 ]; then
    printf '   %sDry run finished; nothing was written.%s\n' "$C_DRY" "$C_END"
else
    printf '%s   Eject the Kindle and start KOReader.\n' "$C_OK"
    printf '   Nav bar: Shelfmark saves books to the Kindle, ready to open.\n'
    printf '   Suwayomi sends manga to Grimmory; Catalog (Grimmory) downloads it.\n'
    printf '   Settings backup: %s%s\n' "$BACKUP" "$C_END"
    # Flush writes before the Kindle is unplugged.
    sync 2>/dev/null
fi
