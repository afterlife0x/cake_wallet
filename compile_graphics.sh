#!/usr/bin/env bash

# .svg -> .svg.vec
# to add images to the app, put .svgs in res/pictures then run this.
# compiled .svg.vec will be added to assets/new-ui
# CakeImageWidget automatically takes care of loading the compiled .vec file
# if for whatever reason you don't wanna use it, do SvgPicture(AssetBytesLoader("assets/new-ui/something.svg.vec"))

set -euo pipefail

src="res/pictures"
dst="assets/new-ui"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pids=()

while IFS= read -r dir; do
    rel="${dir#"$src"}"
    outdir="$dst$rel"
    indir="$(mktemp -d "$tmp/XXXXXX")"

    mkdir -p "$outdir"
    find "$dir" -maxdepth 1 -type f -name '*.svg' -exec cp {} "$indir" ';'
    (
        dart run vector_graphics_compiler --input-dir "$indir" --out-dir "$outdir" >/dev/null || {
            printf 'Could not compile vector assets in %s\n' "$dir" >&2
            exit 1
        }
    ) &
    pids+=("$!")
done < <(find "$src" -type d)

failed=0
for pid in "${pids[@]}"; do
    wait "$pid" || failed=1
done
(( failed == 0 )) || exit 1

for icon in send receive exchange scan; do
    if [[ ! -s "$dst/$icon.svg.vec" ]]; then
        printf 'Missing wallet icon: %s/%s.svg.vec\n' "$dst" "$icon" >&2
        exit 1
    fi
done
