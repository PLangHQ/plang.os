#!/bin/sh
# /usr/local/sbin/plangos-owners: the data and the bot's files belong to the user plang (step A of the users change, 2026-12-16).
# Root runs it (at the end of every update and before every start of the service). It only changes OWNERS: no mode, no content, nothing
# deleted. The first time, the owners as they were are written to /system/backup/owners-<time>.list (u:g TAB path, NUL separated) so that
# `sh /system/update-rollback owners` puts them back. The system's own folders (/system, /opt, /var/lib/plangos) stay root's;
# what the web user owns (the browser's downloads, /.screen/browser, /.screen/downloads, /home/web) stays the web user's.
# PLANGOS_OWNERS_ROOT=<dir> (a test) works on that tree instead of /, and PLANGOS_OWNERS_CHOWN=<command> replaces chown
set -eu
R=${PLANGOS_OWNERS_ROOT:-}
CH=${PLANGOS_OWNERS_CHOWN:-chown}
if [ -z "${PLANGOS_OWNERS_ROOT:-}" ]; then
    [ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }
    id plang >/dev/null 2>&1 || { echo "no user plang" >&2; exit 1; }
fi
O=plang:plang
STATE=${PLANGOS_OWNERS_STATE:-/var/lib/plangos}
# switched off by `update-rollback owners`
[ ! -f "$STATE/owners-off" ] || exit 0
BACKUP=${PLANGOS_OWNERS_BACKUP:-/system/backup}

# every folder above a path of the bot, up to (not including) the root: the bot writes in them when it changes itself
own_path() { # <path under $R, no leading ./>
    p=$1
    [ -e "$R/$p" ] && $CH -h "$O" "$R/$p" || true
    d=$(dirname "$p")
    while [ "$d" != / ] && [ "$d" != . ] && [ -n "$d" ]; do
        [ -d "$R/$d" ] && $CH "$O" "$R/$d" || true
        d=$(dirname "$d")
    done
}

# the owners as they were, once: before the first change
if [ ! -f "$STATE/owners-saved" ]; then
    mkdir -p "$BACKUP" "$STATE"
    L=$BACKUP/owners-$(date +%Y%m%d-%H%M%S).list
    {
        for d in /.db /.build /.next /app /.screen; do
            [ -e "$R$d" ] && find "$R$d" -xdev -printf '%u:%g\t%p\0' 2>/dev/null || true
        done
        if [ -f "$R/system/bot.files" ]; then
            while IFS= read -r f; do
                f=${f#./}; [ -n "$f" ] || continue
                p=$f
                [ -e "$R/$p" ] && printf '%s\t%s\0' "$(stat -c %U:%G "$R/$p")" "$R/$p"
                d=$(dirname "$p")
                while [ "$d" != / ] && [ "$d" != . ] && [ -n "$d" ]; do
                    [ -d "$R/$d" ] && printf '%s\t%s\0' "$(stat -c %U:%G "$R/$d")" "$R/$d"
                    d=$(dirname "$d")
                done
            done < "$R/system/bot.files"
        fi
    } > "$L"
    : > "$STATE/owners-saved"
fi

# the data and the apps
for d in /.db /.build /.next; do [ ! -e "$R$d" ] || $CH -R -h "$O" "$R$d"; done
# /app: everything but the browser's downloads (web's)
if [ -d "$R/app" ]; then
    find "$R/app" -path "$R/app/browser/download" -prune -o -exec $CH -h "$O" {} +
fi
# /.screen: its own files; the web user's two folders are left alone
if [ -d "$R/.screen" ]; then
    $CH "$O" "$R/.screen"
    find "$R/.screen" -mindepth 1 -maxdepth 1 ! -name browser ! -name downloads -exec $CH -R -h "$O" {} +
fi
# the bot's own files at / and the folders above them; never "/" itself
if [ -f "$R/system/bot.files" ]; then
    while IFS= read -r f; do
        f=${f#./}; [ -n "$f" ] || continue
        own_path "$f"
    done < "$R/system/bot.files"
fi
exit 0
