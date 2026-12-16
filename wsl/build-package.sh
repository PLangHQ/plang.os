#!/usr/bin/env bash
# build-package.sh <plang release> <bot app folder, built> [out.tar.gz [app folder...]] - what plangos.ps1 installs: setup.sh, the plang
# runtime and .NET, the daemon (plangos/service) and the bot app that goes to /.
set -euo pipefail
# PATCH_ONLY=1 makes only the small package (the bot, apps, fonts, scripts; ~9 MB, seconds): plang's own changed files then come
# from the coder's release folder through `plangos.ps1 -Update -RuntimeDelta`. <plang release> is then ignored (give "-").
# Without it the full package is made too (a fresh install needs plang and .NET in it)
PATCH_ONLY=${PATCH_ONLY:-0}
BOT=$(realpath "${2:?the built bot app folder}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
OUT=$(realpath -m "${3:-$HERE/plangos-wsl.tar.gz}")
if [ "$PATCH_ONLY" != 1 ]; then
    RELEASE=$(realpath "${1:?assembled plang release folder}")
    [ -f "$RELEASE/plang" ] || { echo "$RELEASE is not an assembled plang" >&2; exit 1; }
fi
[ -d "$BOT/.build" ] && [ -f "$BOT/Start.goal" ] || { echo "$BOT is not a built app" >&2; exit 1; }
[ -d "$HERE/../plangos/service/.build" ] || { echo "plangos/service is not built" >&2; exit 1; }
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# the runtime and .NET exactly as the PC payload carries them
mkdir -p "$W/out"
if [ "$PATCH_ONLY" != 1 ]; then
    bash "$HERE/../build-plang.sh" "$RELEASE" "$W/plang.tar.gz" >/dev/null
    tar -xzf "$W/plang.tar.gz" -C "$W/out" ./runtime ./dotnet
fi
cp -r "$HERE/../plangos/service" "$W/out/service"
cp -r "$BOT" "$W/out/bot"
[ -f "$W/out/bot/screen/home.html" ] || [ -f "$W/out/bot/ui/home.html" ] || { echo "$BOT has no desktop page (screen/home.html or ui/home.html)" >&2; exit 1; }
# apps that come with the desktop, built, from the folders named after the output: <name> -> app/<name>
for a in "${@:4}"; do
    [ -d "$a/.build" ] && [ -f "$a/app.json" ] || { echo "$a is not a built app" >&2; exit 1; }
    mkdir -p "$W/out/apps" && cp -r "$a" "$W/out/apps/$(basename "$a")"
done
cp "$HERE/setup.sh" "$HERE/plangos.ico" "$HERE/self-diff.sh" "$HERE/self-carry.sh" "$HERE/apps-carry.sh" "$HERE/plangos-owners.sh" "$W/out/"
find "$W/out" \( -name .db -o -name .data \) -type d -prune -exec rm -rf {} +
cp "$HERE/update-check.sh" "$HERE/update-rollback.sh" "$W/out/"
# SELF_MERGED=<file>: paths (one a line) whose bot changes this package already holds, merged by hand: self-carry leaves them out
[ -z "${SELF_MERGED:-}" ] || cp "$SELF_MERGED" "$W/out/self-merged.txt"
# Selawik (SIL OFL, Microsoft's Segoe UI look-alike): the interface font, with its license
cp -r "$HERE/fonts" "$W/out/fonts"
# the runtime and .NET are 377 MB of 425 and change seldom: a hash of them goes in the package, and a second, small package
# (the same without them) is made for an update where the hash is the one already on the machine
TAR="tar -C $W/out --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner"
PATCH="${OUT%.tar.gz}.patch.tar.gz"
if [ "$PATCH_ONLY" = 1 ]; then
    $TAR --exclude=./runtime --exclude=./dotnet -cf - . | gzip -${GZIP_LEVEL:-1}n > "$PATCH"
    echo "$PATCH ($(du -h "$PATCH" | cut -f1)), the small package only: plang comes from the release's delta.zip (-RuntimeDelta)"
    exit 0
fi
RT=$(cd "$W/out" && find runtime dotnet -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
echo "$RT" > "$W/out/RUNTIME.sha"
$TAR -cf - . | gzip -${GZIP_LEVEL:-1}n > "$OUT"   # dev: fast (-1); GZIP_LEVEL=9 for a package that is kept
$TAR --exclude=./runtime --exclude=./dotnet -cf - . | gzip -${GZIP_LEVEL:-1}n > "$PATCH"
echo "$OUT ($(du -h "$OUT" | cut -f1)), $PATCH ($(du -h "$PATCH" | cut -f1)), runtime $RT"
