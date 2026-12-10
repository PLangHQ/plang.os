#!/usr/bin/env bash
# build-package.sh <plang release> <bot app folder, built> [out.tar.gz] - what plangos.ps1 installs: setup.sh, the plang
# runtime and .NET, the daemon (plangos/service) and the bot app that goes to /.
set -euo pipefail
RELEASE=$(realpath "${1:?assembled plang release folder}")
BOT=$(realpath "${2:?the built bot app folder}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
OUT=$(realpath -m "${3:-$HERE/plangos-wsl.tar.gz}")
[ -f "$RELEASE/plang" ] || { echo "$RELEASE is not an assembled plang" >&2; exit 1; }
[ -d "$BOT/.build" ] && [ -f "$BOT/Start.goal" ] || { echo "$BOT is not a built app" >&2; exit 1; }
[ -d "$HERE/../plangos/service/.build" ] || { echo "plangos/service is not built" >&2; exit 1; }
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# the runtime and .NET exactly as the PC payload carries them
bash "$HERE/../build-plang.sh" "$RELEASE" "$W/plang.tar.gz" >/dev/null
mkdir -p "$W/out"
tar -xzf "$W/plang.tar.gz" -C "$W/out" ./runtime ./dotnet
cp -r "$HERE/../plangos/service" "$W/out/service"
cp -r "$BOT" "$W/out/bot"
cp "$HERE/../desktop/home.html" "$HERE/../desktop/plang.png" "$HERE/../desktop/wallpaper.jpg" "$HERE"/../desktop/raleway* "$W/out/bot/ui/"   # the desktop's page
cp "$HERE/setup.sh" "$W/out/"
find "$W/out/service" "$W/out/bot" \( -name .db -o -name .data \) -type d -prune -exec rm -rf {} +
tar -C "$W/out" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - . | gzip -9n > "$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1))"
