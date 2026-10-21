#!/usr/bin/env bash
# Runs every test file in tests/ and checks that each one ran.
#   *_test.sh    shell tests (install.sh and the MTP scripts)
#   *_test.lua   Lua tests (KOReader patches), with the first Lua 5.3+ found
#   *.Tests.ps1  Pester tests (install.ps1 helpers), when pwsh is installed
cd "$(dirname "$0")" || exit 1

LUA_BIN=${LUA:-}
if [ -z "$LUA_BIN" ]; then
    for l in lua5.5 lua55 lua5.4 lua54 lua5.3 lua53 lua; do
        if command -v "$l" >/dev/null 2>&1; then LUA_BIN=$l; break; fi
    done
fi

found=0 ran=0 failed=
for f in *_test.sh *_test.lua *.Tests.ps1; do
    [ -f "$f" ] || continue
    found=$((found + 1))
    printf '\n== %s\n' "$f"
    case "$f" in
        *.sh)  bash "$f" ;;
        *.lua) [ -n "$LUA_BIN" ] || { echo 'no Lua found'; failed="$failed $f"; continue; }
               "$LUA_BIN" "$f" ;;
        *.ps1) command -v pwsh >/dev/null 2>&1 || { echo 'pwsh not installed'; failed="$failed $f"; continue; }
               pwsh -NoProfile -Command "\$c = New-PesterConfiguration; \$c.Run.Path = './$f'; \$c.Run.Exit = \$true; \$c.Output.Verbosity = 'Detailed'; Invoke-Pester -Configuration \$c" ;;
    esac || { failed="$failed $f"; continue; }
    ran=$((ran + 1))
done

printf '\n%d of %d test files passed\n' "$ran" "$found"
if [ -n "$failed" ]; then printf 'Failed:%s\n' "$failed"; exit 1; fi
