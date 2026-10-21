# mtp_gio.sh - MTP transport for tools/mtp_stage.sh through gio (GVfs), the
# way Linux file managers reach MTP devices. Sourced by install.sh.
# MTP_ROOT is the Kindle's storage as a gio location, for example
# mtp://Amazon_Kindle_G000XXXXXXXXXXXX/Internal%20storage

# mtp_find: print the storage location of the one MTP Kindle with KOReader.
mtp_find() {
    local uri storage found='' count=0
    command -v gio >/dev/null 2>&1 || return 1
    for uri in $(gio mount -li 2>/dev/null | grep -o 'mtp://[^ ]*' | sed 's|/*$||' | LC_ALL=C sort -u); do
        # Mounts the device when no file manager has yet; harmless otherwise.
        gio mount "$uri" >/dev/null 2>&1 < /dev/null
        for storage in $(gio list -u "$uri" 2>/dev/null); do
            storage=${storage%/}
            if gio info "$storage/koreader/reader.lua" >/dev/null 2>&1 &&
               gio info "$storage/documents" >/dev/null 2>&1; then
                found="$found$storage
"
                count=$((count + 1))
            fi
        done
    done
    [ "$count" = 1 ] || { [ "$count" = 0 ] || printf 'Several MTP Kindles:\n%s' "$found" >&2; return 1; }
    printf '%s' "${found%?}"
}

# _gio_uri REL: MTP_ROOT plus REL, percent-encoded.
_gio_uri() {
    local rel=$1 out='' c i
    for ((i = 0; i < ${#rel}; i++)); do
        c=${rel:i:1}
        case "$c" in
            [A-Za-z0-9._~/-]) out="$out$c" ;;
            *) out="$out$(printf '%%%02X' "'$c")" ;;
        esac
    done
    printf '%s%s' "${MTP_ROOT%/}" "${out:+/$out}"
}

# Names come from the entries' URIs: plain names are printed in the locale's
# charset, and install.sh runs in the C locale, which turns accents into "?".
mtp_list() {
    local out
    out=$(gio list -h -u -a standard::type,standard::size,time::modified "$(_gio_uri "$1")" < /dev/null) || return 1
    printf '%s\n' "$out" | LC_ALL=C awk -F'\t' '
        function unescape(s,   out, i) {
            out = ""
            for (i = 1; i <= length(s); i++) {
                if (substr(s, i, 1) == "%") { out = out sprintf("%c", hex(substr(s, i + 1, 2))); i += 2 }
                else out = out substr(s, i, 1)
            }
            return out
        }
        function hex(h,   v, i) {
            v = 0
            for (i = 1; i <= 2; i++) v = v * 16 + index("0123456789ABCDEF", toupper(substr(h, i, 1))) - 1
            return v
        }
        $3 == "(directory)" || $3 == "(regular)" {
            name = $1; sub(/\/$/, "", name); sub(/.*\//, "", name)
            m = $4; sub(/^time::modified=/, "", m)
            print ($3 == "(directory)" ? "d" : "f") "\t" $2 "\t" m "\t" unescape(name) }'
}

mtp_get() { gio copy "$(_gio_uri "$1")" "$2" < /dev/null; }
mtp_get_done() { :; }
mtp_refresh() { :; }

# _gio_rm REL TYPE: delete REL; gio can't delete a folder that isn't empty.
_gio_rm() {
    local entries type name
    if [ "$2" = d ]; then
        entries=$(mtp_list "$1") || return 1
        while IFS=$TAB read -r type _ _ name; do
            [ -n "$name" ] || continue
            _gio_rm "$1/$name" "$type" < /dev/null || return 1
        done <<EOF
$entries
EOF
    fi
    gio remove -f "$(_gio_uri "$1")" < /dev/null
}

# mtp_apply PLAN: deletions, then folders, then files a folder at a time
# (old copies removed first: overwriting isn't reliable over MTP).
mtp_apply() {
    local op a b dir last='' n=0 total
    total=$(grep -c '^put' "$1")
    while IFS=$TAB read -r op a b; do
        case "$op" in
            rm)    _gio_rm "$b" "$a" || { printf '   ! could not delete %s\n' "$b" >&2; return 1; } ;;
            mkdir) gio mkdir -p "$(_gio_uri "$a")" < /dev/null ||
                       { printf '   ! could not create %s\n' "$a" >&2; return 1; } ;;
        esac
    done < "$1"
    # One remove and one copy per folder: far fewer round trips. The top
    # folder is "." here, as read with IFS=<TAB> drops an empty first field.
    grep '^put' "$1" | cut -f2 | awk '{ d = $0; if (index(d, "/")) sub(/\/[^\/]*$/, "", d); else d = "."; print d "\t" $0 }' |
        LC_ALL=C sort > "$MTP_WORK/puts"
    set --
    while IFS=$TAB read -r dir a; do
        [ "$dir" != . ] || dir=''
        if [ "$dir" != "$last" ] && [ $# -gt 0 ]; then
            _gio_put_batch "$last" "$@" || return 1
            n=$((n + $#)); printf '   %s/%s sent\r' "$n" "$total"
            set --
        fi
        last=$dir
        set -- "$@" "$a"
    done < "$MTP_WORK/puts"
    if [ $# -gt 0 ]; then
        _gio_put_batch "$last" "$@" || return 1
        n=$((n + $#))
    fi
    [ "$total" = 0 ] || printf '   %s/%s sent\n' "$n" "$total"
}

# _gio_put_batch DIR PATH...: copy the stage's PATHs (all in DIR) to the Kindle.
_gio_put_batch() {
    local dir=$1 p
    local -a uris=() sources=()
    shift
    for p in "$@"; do
        uris+=("$(_gio_uri "$p")")
        sources+=("$STAGE/$p")
    done
    gio remove -f "${uris[@]}" < /dev/null 2>/dev/null
    gio copy "${sources[@]}" "$(_gio_uri "$dir")/" < /dev/null ||
        { printf '   ! could not copy into %s\n' "${dir:-the top folder}" >&2; return 1; }
}
