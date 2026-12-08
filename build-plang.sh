#!/usr/bin/env bash
# build-plang.sh <plang release> [out.tar.gz] — PLang as the payload carries it:
#   runtime/  plang, the release the coder made (a folder assembled as /shared/coder-v1/releases/README.md says)
#   dotnet/   the .NET runtime it runs on (it is not self-contained), Microsoft's, pinned by checksum
#   app/      plangOS's goals with their builds (plangos/service: the root service; plangos/screen: what it shows; built
#             by the plang builder, committed)
set -euo pipefail

RELEASE=$(realpath "${1:?assembled plang release folder}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
OUT=$(realpath -m "${2:-$HERE/plang-linux-x64.tar.gz}")
DOTNET_URL=https://builds.dotnet.microsoft.com/dotnet/aspnetcore/Runtime/10.0.15/aspnetcore-runtime-10.0.15-linux-x64.tar.gz
DOTNET_SHA512=704751c6d671b720935a18849e8f10cdb6938549e9cf25493050ebc838a95eb5cb1caa9936d2edae3b85c5975778ed926e9b736e3a2582d861411babba3229c3
[ -f "$RELEASE/plang" ] && [ -f "$RELEASE/PLangLibrary.dll" ] || { echo "$RELEASE is not an assembled plang" >&2; exit 1; }
for app in service screen terminal; do [ -d "$HERE/plangos/$app/.build" ] || { echo "plangos/$app is not built" >&2; exit 1; }; done
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

curl -fsSL -o "$W/dotnet.tar.gz" "$DOTNET_URL"
echo "$DOTNET_SHA512  $W/dotnet.tar.gz" | sha512sum -c --quiet - || { echo ".NET checksum mismatch" >&2; exit 1; }
mkdir -p "$W/out/runtime" "$W/out/dotnet" "$W/out/app"
tar -xzf "$W/dotnet.tar.gz" -C "$W/out/dotnet"
cp -r "$RELEASE"/. "$W/out/runtime/"
cp -r "$HERE/plangos/service" "$HERE/plangos/screen" "$HERE/plangos/terminal" "$W/out/app/"
find "$W/out/runtime" "$W/out/app" \( -name .db -o -name .data \) -type d -prune -exec rm -rf {} +
chmod +x "$W/out/runtime/plang"
sha256sum "$RELEASE/PLangLibrary.dll" | cut -d' ' -f1 >"$W/out/plang.sha256"

tar -C "$W/out" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - . | gzip -9n >"$OUT"
echo "$OUT ($(du -h "$OUT" | cut -f1)), PLangLibrary $(cut -c1-12 "$W/out/plang.sha256")"
