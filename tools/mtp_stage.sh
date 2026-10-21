# mtp_stage.sh - sourced by install.sh; bash 3.2 compatible (macOS).
#
# Kindles that connect over MTP (the 2024 models, the Scribe) don't show up
# as a drive, so the installer can't change their files in place. Instead:
#   1. stage_pull copies what the installer reads from the Kindle into a local
#      folder (the stage), with empty stand-ins for files it only looks for,
#      skips or deletes,
#   2. the installer runs on the stage as if it were the Kindle,
#   3. stage_push packs what the installer changed (new and changed files, new
#      folders, a list of what to delete) into one archive and sends it, with
#      the patch that unpacks it (kindle/patches/1-kui-unpack.lua) the next
#      time KOReader starts. Copying ~1,300 files one by one over MTP isn't
#      reliable; two files are. It checks both arrived whole.
#
# A transport (tools/mtp_gio.sh, tools/mtp_libmtp.sh) does the MTP part. Paths
# are relative to the Kindle's top folder (/mnt/us), "" being the top itself.
#   mtp_list REL   print folder REL's entries as type<TAB>size<TAB>mtime<TAB>name
#                  (type d or f, mtime in seconds or empty); fail if unreadable
#   mtp_get REL LOCAL   copy a file to LOCAL (may wait for mtp_get_done)
#   mtp_get_done   finish the copies mtp_get queued
#   mtp_apply PLAN run a push plan, whose lines are
#                    mkdir<TAB>REL       create a folder (parents come first)
#                    put<TAB>REL         replace or create REL from $STAGE/REL
#   mtp_refresh    forget anything cached about the Kindle's files
# The caller sets STAGE (the stage folder) and MTP_WORK (a scratch folder).

TAB=$(printf '\t')

# The update archive and its delete list (names kindle/patches/1-kui-unpack.lua
# looks for), and the patch itself, which must already be there to unpack it.
STAGE_ARCHIVE='koreader/kindle_ui_update.archive'
STAGE_DELETE_LIST='kindle_ui_delete.txt'
STAGE_UNPACKER='koreader/patches/1-kui-unpack.lua'

# Folders whose entries become empty stand-ins: the installer only checks
# them for names, dates (screensavers) or deletes retired ones.
STAGE_LIST_DIRS='koreader koreader/plugins koreader/patches koreader/cache koreader/fonts
koreader/icons .screensavers .books'
# Files the installer reads.
STAGE_FILES='koreader/crash.log koreader/luajit koreader/git-rev koreader/settings.reader.lua
emergency.sh'
# Folders copied in full: settings are read, merged and backed up. The
# cover cache is left out, as in the backup: it is large and never changed.
STAGE_TREES='koreader/settings'

# stage_touch FILE EPOCH: set a stand-in's modification time (GNU or BSD
# touch). Never later than a moment ago: the Kindle stamps files in UTC and
# the PC can read that as local time, hours ahead, and a stand-in that looks
# newer than the pull is sent back to the Kindle (empty).
stage_touch() {
    case "$2" in ''|-) return 0 ;; esac
    local when=$2 latest=$(($(date +%s) - 2))
    [ "$when" -gt "$latest" ] && when=$latest
    touch -d "@$when" "$1" 2>/dev/null ||
        touch -t "$(date -r "$when" +%Y%m%d%H%M.%S)" "$1" 2>/dev/null || true
}

# stage_size FILE: size in bytes.
stage_size() { wc -c < "$1" | tr -d ' '; }

# _stage_list REL OUT: write REL's entries on the Kindle to OUT as
# type<TAB>size<TAB>mtime<TAB>path, and remember them in $MTP_WORK/seen.
_stage_list() {
    local rel=$1 out=$2
    mtp_list "$rel" > "$out.raw" || return 1
    # No empty fields: read with IFS=<TAB> would merge them. "-" = no date.
    awk -F'\t' -v rel="$rel" 'NF >= 4 && $4 != "" {
        print $1 "\t" $2 "\t" ($3 == "" ? "-" : $3) "\t" (rel == "" ? "" : rel "/") $4 }' "$out.raw" > "$out"
    cat "$out" >> "$MTP_WORK/seen"
}

# _stage_seen PATH: the latest remembered entry for PATH, if any.
_stage_seen() {
    awk -F'\t' -v p="$1" '$4 == p { line = $0 } END { if (line != "") print line }' "$MTP_WORK/seen"
}

# _stage_standins REL: empty stand-ins for REL's entries.
_stage_standins() {
    local type size mtime path
    _stage_list "$1" "$MTP_WORK/entries" || return 1
    while IFS=$TAB read -r type size mtime path; do
        if [ "$type" = d ]; then
            mkdir -p "$STAGE/$path" || return 1
        else
            : > "$STAGE/$path" || return 1
            stage_touch "$STAGE/$path" "$mtime"
        fi
    done < "$MTP_WORK/entries"
}

# _stage_get PATH SIZE: queue a real copy of PATH, expecting SIZE bytes.
_stage_get() {
    printf '%s\t%s\n' "$2" "$1" >> "$MTP_WORK/expected"
    mtp_get "$1" "$STAGE/$1" < /dev/null
}

# _stage_tree REL DEPTH: copy folder REL and everything in it.
_stage_tree() {
    local list="$MTP_WORK/tree.$2" type size mtime path
    mkdir -p "$STAGE/$1" || return 1
    _stage_list "$1" "$list" || return 1
    while IFS=$TAB read -r type size mtime path; do
        case "$type:${path##*/}" in
            d:*) _stage_tree "$path" $(($2 + 1)) || return 1 ;;
            f:bookinfo_cache.sqlite3*) ;;
            f:*) _stage_get "$path" "$size" || return 1 ;;
        esac
    done < "$list"
}

# _stage_snapshot: every entry in the stage as type<TAB>checksum<TAB>path.
_stage_snapshot() {
    (cd "$STAGE" && find . -mindepth 1 \( -type d -o -type f \) -print) | sed 's|^\./||' | LC_ALL=C sort |
    while IFS= read -r path; do
        if [ -d "$STAGE/$path" ]; then
            printf 'd\t-\t%s\n' "$path"
        else
            printf 'f\t%s\t%s\n' "$(cksum < "$STAGE/$path" | awk '{ print $1 "-" $2 }')" "$path"
        fi
    done
}

# stage_pull: fill $STAGE from the Kindle. Fails unless every copy is whole.
stage_pull() {
    local d f entry size got bad=0
    mkdir -p "$STAGE" || return 1
    : > "$MTP_WORK/seen"; : > "$MTP_WORK/expected"
    _stage_standins "" || return 1
    for d in $STAGE_LIST_DIRS; do
        case "$(_stage_seen "$d")" in d*) _stage_standins "$d" || return 1 ;; esac
    done
    for d in $STAGE_TREES; do
        case "$(_stage_seen "$d")" in d*) _stage_tree "$d" 0 || return 1 ;; esac
    done
    for f in $STAGE_FILES; do
        entry=$(_stage_seen "$f")
        case "$entry" in f*) _stage_get "$f" "$(printf '%s' "$entry" | cut -f2)" || return 1 ;; esac
    done
    mtp_get_done || return 1
    while IFS=$TAB read -r size f; do
        got=$([ -f "$STAGE/$f" ] && stage_size "$STAGE/$f")
        if [ "$got" != "$size" ]; then
            printf '   ! %s: got %s of %s bytes\n' "$f" "${got:-0}" "$size" >&2
            bad=1
        fi
    done < "$MTP_WORK/expected"
    [ "$bad" = 0 ] || return 1
    # An archive from an earlier run that KOReader hasn't unpacked yet.
    # shellcheck disable=SC2034  # read by install.sh
    case "$(_stage_seen "$STAGE_ARCHIVE")" in f*) STAGE_PENDING=1 ;; *) STAGE_PENDING=0 ;; esac
    _stage_snapshot > "$MTP_WORK/manifest"
    # Files written after this, or changed in content, go back to the Kindle.
    touch "$MTP_WORK/pulled"
}

# stage_plan: print the push plan for what changed in $STAGE since stage_pull.
stage_plan() {
    _stage_snapshot > "$MTP_WORK/now"
    (cd "$STAGE" && find . -type f -newer "$MTP_WORK/pulled" -print) | sed 's|^\./||' > "$MTP_WORK/newer"
    awk -F'\t' '
        FILENAME == ARGV[1] { was[$3] = $1 FS $2; type[$3] = $1; order[++n] = $3; next }
        FILENAME == ARGV[2] { newer[$0] = 1; next }
        {
            now[$3] = 1
            if (!($3 in was)) { if ($1 == "d") mk[++nm] = $3; else put[++np] = $3 }
            else if ($1 == "f" && (was[$3] != $1 FS $2 || ($3 in newer))) put[++np] = $3
        }
        END {
            gone = ""
            for (i = 1; i <= n; i++) {
                p = order[i]
                if (p in now) continue
                # Inside a folder that is deleted anyway.
                if (gone != "" && index(p, gone "/") == 1) continue
                print "rm\t" type[p] "\t" p
                if (type[p] == "d") gone = p
            }
            for (i = 1; i <= nm; i++) print "mkdir\t" mk[i]
            for (i = 1; i <= np; i++) print "put\t" put[i]
        }' "$MTP_WORK/manifest" "$MTP_WORK/newer" "$MTP_WORK/now"
}

# _stage_pack PLAN: pack PLAN's changes into $STAGE/$STAGE_ARCHIVE, the delete
# list first, and print what goes over MTP: the unpack patch (with any new
# folders it needs) when it changed, then the archive when there is one.
_stage_pack() {
    local plan=$1 list="$MTP_WORK/archive.list"
    : > "$list"
    if grep -q '^rm' "$plan"; then
        grep '^rm' "$plan" | cut -f3 > "$STAGE/$STAGE_DELETE_LIST" || return 1
        echo "$STAGE_DELETE_LIST" >> "$list"
    fi
    grep -E '^(mkdir|put)' "$plan" | cut -f2 | grep -vxF "$STAGE_UNPACKER" >> "$list"
    awk -F'\t' -v u="$STAGE_UNPACKER" '($1 == "mkdir" && index(u, $2 "/") == 1) || ($1 == "put" && $2 == u)' "$plan"
    [ -s "$list" ] || return 0
    # Names are listed one by one (folders without their contents).
    (cd "$STAGE" && tar -cf "$STAGE_ARCHIVE" --no-recursion -T "$list") || return 1
    rm -f "$STAGE/$STAGE_DELETE_LIST"
    printf 'put\t%s\n' "$STAGE_ARCHIVE"
}

# stage_push: send the changes to the Kindle and check they all arrived.
stage_push() {
    local plan="$MTP_WORK/plan" send="$MTP_WORK/send" op a parent bad=0
    stage_plan > "$plan" || return 1
    printf '   %s files and %s folders to add or update, %s to delete: packed into one archive\n' \
        "$(grep -c '^put' "$plan")" "$(grep -c '^mkdir' "$plan")" "$(grep -c '^rm' "$plan")"
    _stage_pack "$plan" > "$send" || return 1
    [ -s "$send" ] || return 0
    mtp_apply "$send" || return 1
    mtp_refresh
    # Fresh listings of every folder the sending touched.
    : > "$MTP_WORK/seen"
    awk -F'\t' '{ p = $NF; if (index(p, "/")) sub(/\/[^\/]*$/, "", p); else p = ""; print p }' "$send" |
    LC_ALL=C sort -u > "$MTP_WORK/parents"
    while IFS= read -r parent; do
        _stage_list "$parent" "$MTP_WORK/check" < /dev/null || true
    done < "$MTP_WORK/parents"
    while IFS=$TAB read -r op a; do
        case "$op" in
            put)   [ "$(_stage_seen "$a" | cut -f1,2)" = "f$TAB$(stage_size "$STAGE/$a")" ] ||
                       { printf '   ! not copied: %s\n' "$a" >&2; bad=1; } ;;
            mkdir) [ "$(_stage_seen "$a" | cut -f1)" = d ] ||
                       { printf '   ! folder not created: %s\n' "$a" >&2; bad=1; } ;;
        esac
    done < "$send"
    [ "$bad" = 0 ]
}
