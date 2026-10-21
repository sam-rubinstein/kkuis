# mtp_libmtp.sh - MTP transport for tools/mtp_stage.sh through libmtp's
# command line tools (macOS: brew install libmtp). Sourced by install.sh when
# install-mac-mtp.sh runs it.
#
# Every libmtp command opens the device anew and reads its whole file list,
# so the tree is read once (mtp-folders, mtp-files) and kept in
# $MTP_WORK/libmtp.tree, and copies are batched into single mtp-connect runs.
# mtp-connect's exit code only reflects its last operation and it skips paths
# it can't find without saying so: stage_push checks the result instead.
# Only the device's first storage is used (Kindles have one).

LIBMTP_TREE="libmtp.tree"

# _libmtp_tree: read the device's tree into $MTP_WORK/$LIBMTP_TREE as
# type<TAB>size<TAB>path lines, unless already read.
_libmtp_tree() {
    [ -f "$MTP_WORK/$LIBMTP_TREE" ] && return 0
    mtp-folders > "$MTP_WORK/libmtp.folders" 2>/dev/null < /dev/null || return 1
    mtp-files > "$MTP_WORK/libmtp.files" 2>/dev/null < /dev/null || return 1
    awk -F'\t' '
        FILENAME == ARGV[1] {
            if (/^Storage: /) { storage++; next }
            if (storage != 1 || NF < 2 || $1 !~ /^[0-9]+$/) next
            # Two spaces per level in front of the name.
            name = $2; depth = 0
            while (substr(name, 1, 2) == "  ") { name = substr(name, 3); depth++ }
            path = (depth == 0 ? "" : at[depth - 1] "/") name
            at[depth] = path; folder[$1] = path
            print "d\t0\t" path
            next
        }
        /^File ID: /       { name = ""; size = ""; next }
        /^   Filename: /   { name = substr($0, 14); next }
        /^   File size /   { split($0, w, " "); size = w[3]; next }
        /^   Parent ID: /  {
            parent = substr($0, 15)
            # Files in the top folder have parent 0 (or one no folder has).
            if (name != "" && size != "")
                print "f\t" size "\t" ((parent in folder) ? folder[parent] "/" : "") name
        }' "$MTP_WORK/libmtp.folders" "$MTP_WORK/libmtp.files" > "$MTP_WORK/$LIBMTP_TREE.new" || return 1
    mv "$MTP_WORK/$LIBMTP_TREE.new" "$MTP_WORK/$LIBMTP_TREE"
}

# _libmtp_has TYPE PATH: PATH is on the device as a TYPE (d or f).
_libmtp_has() { awk -F'\t' -v t="$1" -v p="$2" '$1 == t && $3 == p { found = 1 } END { exit !found }' "$MTP_WORK/$LIBMTP_TREE"; }

# _libmtp_run ARGS...: one mtp-connect connection; its output goes to the
# scratch log (its exit code is unreliable, so it is not checked here).
_libmtp_run() {
    [ $# -gt 0 ] || return 0
    mtp-connect "$@" >> "$MTP_WORK/libmtp.log" 2>&1 < /dev/null
    return 0
}

# _libmtp_safe PATH: mtp-connect splits "from,to" at the first comma.
_libmtp_safe() {
    case "$1" in *,*) printf '   ! a name with a comma can'\''t be copied with libmtp: %s\n' "$1" >&2; return 1 ;; esac
}

# mtp_find: print the device's name if it has KOReader.
mtp_find() {
    _libmtp_tree || return 1
    _libmtp_has f koreader/reader.lua && _libmtp_has d documents || return 1
    sed -n 's/^Friendly name: //p' "$MTP_WORK/libmtp.folders" | head -n 1
}

mtp_list() {
    _libmtp_tree || return 1
    awk -F'\t' -v rel="$1" '{
        parent = $3; name = $3
        if (index(parent, "/")) { sub(/\/[^\/]*$/, "", parent); sub(/.*\//, "", name) } else parent = ""
        if (parent == rel) print $1 "\t" $2 "\t-\t" name }' "$MTP_WORK/$LIBMTP_TREE"
}

mtp_get() {
    _libmtp_safe "$1" && _libmtp_safe "$2" || return 1
    printf '/%s,%s\n' "$1" "$2" >> "$MTP_WORK/libmtp.gets"
}

mtp_get_done() {
    local line
    local -a args=()
    [ -f "$MTP_WORK/libmtp.gets" ] || return 0
    while IFS= read -r line; do args+=(--getfile "$line"); done < "$MTP_WORK/libmtp.gets"
    rm -f "$MTP_WORK/libmtp.gets"
    _libmtp_run "${args[@]}"
}

mtp_refresh() { rm -f "$MTP_WORK/$LIBMTP_TREE"; }

# mtp_apply PLAN, in connections the device can follow:
#   1. deletions: what was retired (folders emptied first, deepest first) and
#      the old copy of every file to be sent, as sending never replaces;
#   2. new folders, one depth per connection, as mtp-connect looks parents up
#      in the folder list it read when connecting;
#   3. the files.
mtp_apply() {
    local op a b path depth max
    local -a args=()
    _libmtp_tree || return 1
    while IFS=$TAB read -r op a b; do
        case "$op" in
            rm)  if [ "$a" = d ]; then
                     awk -F'\t' -v p="$b" 'index($3, p "/") == 1 || $3 == p { print $1 "\t" $3 }' "$MTP_WORK/$LIBMTP_TREE" |
                         LC_ALL=C sort -t "$TAB" -k1,1r -k2,2r | cut -f2 > "$MTP_WORK/libmtp.rm"
                     while IFS= read -r path; do args+=(--delete "/$path"); done < "$MTP_WORK/libmtp.rm"
                 else
                     args+=(--delete "/$b")
                 fi ;;
            put) _libmtp_has f "$a" && args+=(--delete "/$a") ;;
        esac
    done < "$1"
    _libmtp_run "${args[@]}"

    # Folders that aren't there yet, by depth.
    while IFS=$TAB read -r op a b; do
        [ "$op" = mkdir ] || continue
        _libmtp_has d "$a" && continue
        depth=$(printf '%s' "$a" | tr -cd / | wc -c | tr -d ' ')
        printf '%s\t%s\n' "$depth" "$a"
    done < "$1" > "$MTP_WORK/libmtp.mkdir"
    max=$(cut -f1 "$MTP_WORK/libmtp.mkdir" | LC_ALL=C sort -n | tail -n 1)
    for ((depth = 0; depth <= ${max:--1}; depth++)); do
        args=()
        while IFS=$TAB read -r b a; do
            [ "$b" = "$depth" ] && args+=(--newfolder "/$a")
        done < "$MTP_WORK/libmtp.mkdir"
        _libmtp_run "${args[@]}"
    done

    args=()
    while IFS=$TAB read -r op a b; do
        [ "$op" = put ] || continue
        _libmtp_safe "$a" || return 1
        b=/$a; b=${b%/*}
        args+=(--sendfile "$STAGE/$a,${b:-/}")
    done < "$1"
    _libmtp_safe "$STAGE" || return 1
    _libmtp_run "${args[@]}"
}
