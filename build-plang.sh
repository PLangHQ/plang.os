#!/usr/bin/env bash
# build-plang.sh <plang source> [out.tar.gz] — PLang as the payload carries it: self-contained linux-x64 with its os/
# folder, and PlangOS's goals under os/system/plangos (built here; formal steps, so no LLM). Needs dotnet 10.
set -euo pipefail

SRC=$(realpath "${1:?plang source dir}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
OUT=$(realpath -m "${2:-$HERE/plang-linux-x64.tar.gz}")
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

dotnet publish "$SRC/PlangConsole/PLangConsole.csproj" -c Release -r linux-x64 --self-contained true \
  -p:InvariantGlobalization=true -p:Deterministic=true -p:ContinuousIntegrationBuild=true -o "$W/plang" >"$W/publish.log" \
  || { grep -E 'error' "$W/publish.log" >&2; exit 1; }
cp -r "$SRC/os" "$W/plang/os"

# the goals are built in a throwaway app, with no environment of this machine
mkdir -p "$W/app" "$W/home"
cp "$HERE"/plangos/*.goal "$W/app/"
( cd "$W/app" && for g in *.goal; do
    env -i PATH=/usr/bin:/bin HOME="$W/home" "$W/plang/plang" build "$g" --app.setting.create=true </dev/null >"$W/build.log" 2>&1 \
      || { cat "$W/build.log" >&2; exit 1; }
  done )
mkdir -p "$W/plang/os/system/plangos/.build"
cp "$W"/app/*.goal "$W/plang/os/system/plangos/"
cp "$W"/app/.build/*.pr "$W/plang/os/system/plangos/.build/"

find "$W/plang" \( -name .db -o -name .data -o -name traces \) -type d -prune -exec rm -rf {} +
git -C "$SRC" rev-parse HEAD >"$W/plang/plang.commit"
tar -C "$W/plang" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - . | gzip -9n >"$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1)), plang $(cut -c1-9 "$W/plang/plang.commit")"
