#!/bin/sh
# /system/update-rollback [data]: puts back what the last update replaced: the runtime and .NET (from .prev), the bot's files
# (from the newest /system/backup/bot-*.tar.gz). The data (every .db) is put back only with "data", from the newest
# /system/backup/db-*.tar: what was written since the update is lost then. Run as system. Afterwards run -Update with the
# package that was there before, so /system/shipped matches the bot again
set -eu
[ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }
# `users`: the user bot is called claude again (uid and files unchanged, so nothing is chowned) and its home is /var/lib/claude. The group
# plangos stays (plang and the data's group). Do it before `owners`. Afterwards update with the package from before the rename
if [ "${1:-}" = users ]; then
    id bot >/dev/null 2>&1 || { echo "no user bot" >&2; exit 1; }
    systemctl stop plangos plangos-desktop 2>/dev/null || true
    pkill -KILL -u bot 2>/dev/null || true
    usermod -l claude -d /var/lib/claude -m bot
    getent group bot >/dev/null && groupmod -n claude bot
    echo "bot is claude again; run -Update with the package from before the rename"
    exit 0
fi
# `owners`: puts every owner back as it was before the users change (plang owns the data since 2026-12-16), from the newest
# /system/backup/owners-*.list (u:g TAB path, NUL separated). Only owners: nothing else is touched
if [ "${1:-}" = owners ]; then
    l=$(ls -1t /system/backup/owners-*.list 2>/dev/null | head -n 1 || true)
    [ -n "$l" ] || { echo "no owners list found" >&2; exit 1; }
    systemctl stop plangos plangos-desktop 2>/dev/null || true
    # bash (read -d): the list is NUL separated. plangos-owners stays off (owners-off) until someone removes that file
    : > /var/lib/plangos/owners-off
    bash -c 'n=0; while IFS=$'"'"'\t'"'"' read -r -d "" ug p; do [ -e "$p" ] && chown -h "$ug" "$p" && n=$((n + 1)); done < "$1"; echo "$n paths"' _ "$l"
    echo "owners put back from $l; plangos-owners is switched off (rm /var/lib/plangos/owners-off to turn it on again)"
    systemctl start plangos
    exit 0
fi
systemctl stop plangos plangos-desktop 2>/dev/null || true
if [ -d /opt/plang/runtime.prev ]; then
    rm -rf /opt/plang/runtime.bad /opt/plang/dotnet.bad
    mv /opt/plang/runtime /opt/plang/runtime.bad
    mv /opt/plang/runtime.prev /opt/plang/runtime
    # .NET is put back only when the update replaced it too (a runtime-delta update changes only plang's own files)
    if [ -d /opt/plang/dotnet.prev ]; then
        mv /opt/plang/dotnet /opt/plang/dotnet.bad
        mv /opt/plang/dotnet.prev /opt/plang/dotnet
    fi
    # the hash of what was there is not known here: the next update carries the runtime again
    rm -f /opt/plang/RUNTIME.sha
    echo "runtime and .NET put back"
else
    echo "no earlier runtime kept (the last update did not replace it)"
fi
bot=$(ls -1t /system/backup/bot-*.tar /system/backup/bot-*.tar.gz 2>/dev/null | head -n 1 || true)
if [ -n "$bot" ]; then tar -xaf "$bot" -C / && echo "bot files from $bot"; else echo "no bot backup found"; fi
if [ "${1:-}" = data ]; then
    db=$(ls -1t /system/backup/db-*.tar 2>/dev/null | head -n 1 || true)
    if [ -n "$db" ]; then tar -xf "$db" -C / && echo "data from $db"; else echo "no data backup found"; fi
fi
systemctl start plangos
echo "started: check with sh /system/update-check"
