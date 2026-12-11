#!/bin/sh
# build_kpm_repo.sh OUTDIR: builds the KPM repository that GitHub Pages
# serves, so a Kindle can add it with
#   ;kpm add-repo https://sam-rubinstein.github.io/kindle-koreader-ui-setup/kpm/manifest.json
# OUTDIR/kpm/manifest.json is the repository manifest (manifest_version 2);
# OUTDIR/kpm/packages/kindle_ui/ holds the kindle_ui package (kpm/kindle_ui)
# as a .kpkg: a gzip tar with the package's files at its top. Only files
# tracked by git are packed. Needs jq.
set -e

[ $# = 1 ] || { echo "usage: $0 OUTDIR" >&2; exit 2; }
case "$1" in /*) out=$1 ;; *) out=$(pwd)/$1 ;; esac
cd "$(dirname "$0")/.."

pkg=kpm/kindle_ui
id=$(jq -r '.id' "$pkg/manifest.json")
version=$(jq -r '.version | map(tostring) | join(".")' "$pkg/manifest.json")
artifact="packages/$id/${id}_${version}_kindleany.kpkg"

mkdir -p "$out/kpm/packages/$id"
# shellcheck disable=SC2046 # one argument per file (no spaces in the names)
tar -czf "$out/kpm/$artifact" -C "$pkg" $(cd "$pkg" && git ls-files .)

jq --arg url "$artifact" '{
    manifest_version: 2,
    id: "kindleui",
    name: "kindle_ui",
    description: "KOReader setup for jailbroken Kindles: home screen, fonts, plugins and settings.",
    packages: { (.id): {
        name, author, description,
        artifacts: [ { url: $url, version, dependencies, supported_platforms } ]
    } }
}' "$pkg/manifest.json" > "$out/kpm/manifest.json"
echo "Built $out/kpm (kindle_ui $version)"
