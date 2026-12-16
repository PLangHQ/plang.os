#!/bin/sh
# /usr/local/sbin/plangos-owners: plang and bot share the data and the bot's files (users change, 2026-12-16). Root runs it at the end of every
# update and before every start of the service. It changes OWNER (root-owned things become plang's) and GROUP/MODE (group plangos, group
# read+write, setgid folders, default ACL so what is made later in a folder is group-writable too); nothing is deleted, no content changes.
# Not shared: system.sqlite (and its -wal/-shm): plang 600, plang's alone; /.db/claude: plang's alone until Ingi has seen what it holds.
# Shared git repos (/etc/plangos/shared-repos.txt, exact paths): safe.directory for those in /etc/gitconfig, and in each of them
# .git/config, .git/hooks and .git/info are plang's and not group-writable: bot cannot plant a hook that plang's git would run.
# The web user's folders (the browser's downloads, /.screen/browser, /.screen/downloads) are left alone. The first time, the owners as they
# were are written to /system/backup/owners-<time>.list (u:g TAB path, NUL separated): `sh /system/update-rollback owners` puts them back.
# Tests: PLANGOS_OWNERS_ROOT=<dir> works on that tree, PLANGOS_OWNERS_CHOWN / _CHGRP / _CHMOD / _SETFACL replace the commands
set -eu
R=${PLANGOS_OWNERS_ROOT:-}
CH=${PLANGOS_OWNERS_CHOWN:-chown}
CG=${PLANGOS_OWNERS_CHGRP:-chgrp}
CM=${PLANGOS_OWNERS_CHMOD:-chmod}
FA=${PLANGOS_OWNERS_SETFACL:-setfacl}
STATE=${PLANGOS_OWNERS_STATE:-/var/lib/plangos}
BACKUP=${PLANGOS_OWNERS_BACKUP:-/system/backup}
REPOS=${PLANGOS_OWNERS_REPOS:-/etc/plangos/shared-repos.txt}
GITCONFIG=${PLANGOS_OWNERS_GITCONFIG:-/etc/gitconfig}
if [ -z "${PLANGOS_OWNERS_ROOT:-}" ]; then
    [ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }
    id plang >/dev/null 2>&1 && getent group plangos >/dev/null || { echo "no user plang / group plangos" >&2; exit 1; }
fi
O=plang
G=plangos
# switched off by `update-rollback owners`
[ ! -f "$STATE/owners-off" ] || exit 0

# the owners as they were, once: before the first change
if [ ! -f "$STATE/owners-saved" ]; then
    mkdir -p "$BACKUP" "$STATE"
    L=$BACKUP/owners-$(date +%Y%m%d-%H%M%S).list
    {
        for d in /.db /.build /.next /app /.screen; do
            [ -e "$R$d" ] && find "$R$d" -xdev -printf '%u:%g\t%p\0' 2>/dev/null || true
        done
    } > "$L"
    : > "$STATE/owners-saved"
fi

# one shared tree: what root owns becomes plang's; group plangos; group read+write; folders setgid and with a default ACL.
# The web user's folders are pruned (left as they are)
share_tree() { # <path>
    t=$1
    [ -e "$t" ] || return 0
    P="\( -path $R/app/browser/download -o -path $R/.screen/browser -o -path $R/.screen/downloads \) -prune -o"
    eval "find \"\$t\" $P -user root -exec \$CH -h \"\$O\" {} +"
    eval "find \"\$t\" $P ! -type l -exec \$CG \"\$G\" {} +"
    eval "find \"\$t\" $P ! -type l -exec \$CM g+rwX {} +"
    eval "find \"\$t\" $P -type d -exec \$CM g+s {} + -exec \$FA -d -m \"g:\$G:rwX\" {} +"
}
for d in /.db /.build /.next /app /.screen; do share_tree "$R$d"; done

# the bot's own files at / and the folders above them (never "/" itself)
if [ -f "$R/system/bot.files" ]; then
    while IFS= read -r f; do
        f=${f#./}; [ -n "$f" ] || continue
        [ -e "$R/$f" ] && [ ! -L "$R/$f" ] || continue
        [ "$(stat -c %U "$R/$f")" != root ] || $CH -h "$O" "$R/$f"
        $CG "$G" "$R/$f"; $CM g+rwX "$R/$f"
        d=$(dirname "$f")
        while [ "$d" != / ] && [ "$d" != . ] && [ -n "$d" ]; do
            [ -d "$R/$d" ] || break
            [ "$(stat -c %U "$R/$d")" != root ] || $CH "$O" "$R/$d"
            $CG "$G" "$R/$d"; $CM g+rwxs "$R/$d"; $FA -d -m "g:$G:rwX" "$R/$d"
            d=$(dirname "$d")
        done
    done < "$R/system/bot.files"
fi

# NOT shared: the keys' database (its journals too) and the claude folder's own db, until Ingi has seen what it holds
for f in "$R"/.db/system.sqlite*; do
    [ -e "$f" ] || continue
    $FA -b "$f" 2>/dev/null || true
    $CH "$O:$O" "$f"; $CM 600 "$f"
done
if [ -d "$R/.db/claude" ]; then
    $FA -R -b "$R/.db/claude" 2>/dev/null || true
    $CH -R "$O:$O" "$R/.db/claude"; $CM -R u=rwX,g=,o= "$R/.db/claude"
fi

# the repos both users run git in: safe.directory for exactly these paths, and the files git would execute are plang's alone
if [ -f "$REPOS" ]; then
    {
        echo "# written by plangos-owners from $REPOS: exact paths, never *"
        echo "[safe]"
        while IFS= read -r r; do
            case $r in ''|'#'*) continue ;; /*) ;; *) continue ;; esac
            case $r in *'*'*|*..*) continue ;; esac
            printf '\tdirectory = %s\n' "$r"
        done < "$REPOS"
    } > "$GITCONFIG.new" && mv "$GITCONFIG.new" "$GITCONFIG" && $CM 644 "$GITCONFIG"
    while IFS= read -r r; do
        case $r in ''|'#'*) continue ;; /*) ;; *) continue ;; esac
        case $r in *'*'*|*..*) continue ;; esac
        [ -d "$R$r/.git" ] || continue
        $CH "$O" "$R$r"
        git config -f "$R$r/.git/config" core.sharedRepository group 2>/dev/null || true
        for p in config hooks info; do
            [ -e "$R$r/.git/$p" ] || continue
            $CH -R -h "$O:$O" "$R$r/.git/$p"
            $CM -R go-w "$R$r/.git/$p"
            $FA -R -b "$R$r/.git/$p" 2>/dev/null || true
        done
    done < "$REPOS"
fi
exit 0
