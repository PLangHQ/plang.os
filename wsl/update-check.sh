#!/bin/sh
# /system/update-check: run after an update, as system (wsl -d <name> -u root -- sh /system/update-check). One line per check,
# the exit code is 1 when one failed. With the control socket on it also asks the bot itself (the control client in
# /root/control-client, see CONTROL-HOWTO.md)
fail=0
# wsl -- sh has no environment: the control client is plang, and plang needs these
export HOME=/root DOTNET_ROOT=/opt/plang/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

# the units come up a few seconds after the start
i=0
while [ $i -lt 30 ]; do
    systemctl is-active --quiet plangos && systemctl is-active --quiet plangos-desktop && break
    i=$((i + 1)); sleep 1
done
for u in plangos plangos-desktop; do
    systemctl is-active --quiet "$u" && ok "$u is active" || bad "$u is not active"
done

[ -x /opt/plang/runtime/plang ] && ok "runtime $(cat /opt/plang/RUNTIME.sha 2>/dev/null)" || bad "no runtime"
[ -f /docs/bot/index.md ] && ok "docs/bot/index.md" || bad "docs/bot/index.md is missing"
# an old patterns/ with files in it is left behind by an update that did not remove them
[ -z "$(find /patterns -type f 2>/dev/null | head -1)" ] && ok "no old patterns/ files" || bad "old files in /patterns"

# errors the two units logged in the last two minutes
n=$(journalctl -u plangos -u plangos-desktop --since "-2min" -p err --no-pager -q 2>/dev/null | grep -v 'not loaded' | grep -c .)
[ "${n:-0}" -eq 0 ] && ok "no errors in the journal" || bad "$n error lines in the journal (journalctl -u plangos -u plangos-desktop -p err --since -2min)"

# what the bot had changed in itself and the update could not put on the new files (self-carry): a loss the person asked for,
# so a failure. Goal and code changes are never carried (the source takes them in): a warning that names the file
since=/var/lib/plangos/update-started
[ -f $since ] || since=/opt/plang/RUNTIME.sha
rej=$(find /system/backup -name 'self-*.diff.rejects' -newer $since -size +0 2>/dev/null | head -n 3)
if [ -z "$rej" ]; then ok "no change of the bot was lost"; else bad "changes of the bot did not fit the new version: $rej (the diff is next to it; builder merges it)"; fi
skp=$(find /system/backup -name 'self-*.diff.skipped' -newer $since -size +0 2>/dev/null | head -n 3)
[ -z "$skp" ] || echo "warn goal/code changes of the bot are not carried: $skp"

# the users change (step A): the user plang owns the data (only owners; the desktop still runs as system until step B)
if id plang >/dev/null 2>&1; then
    if [ -f /var/lib/plangos/owners-off ]; then echo "warn plangos-owners is switched off (update-rollback owners)"
    elif [ "$(stat -c %G /.db 2>/dev/null)" = plangos ] && [ "$(stat -c %U /Start.goal 2>/dev/null)" != root ]; then ok "the data is shared through the group plangos; /.db is $(stat -c %U:%G:%a /.db)"
    else bad "the data is not shared (plangos-owners did not run?): /.db is $(stat -c %U:%G:%a /.db 2>/dev/null)"; fi
    # only system.sqlite is plang's alone (its journals too)
    sq=$(find /.db -maxdepth 1 -name 'system.sqlite*' ! -perm 600 2>/dev/null | head -n 3)
    [ -z "$sq" ] || bad "not 600: $sq"
    [ "$(stat -c %U /.db/system.sqlite 2>/dev/null)" = plang ] && ok "system.sqlite is plang's alone (600)" || bad "system.sqlite is not plang's"
    # the user bot can write where the plang runtime wrote (a folder or file it cannot is listed)
    nw=$(find /app /.build -maxdepth 3 ! -type l ! -path /app/browser/download ! -perm -g+w 2>/dev/null | head -n 3 | tr '\n' ' ')
    [ -z "$nw" ] && ok "shared folders and files are group-writable" || echo "warn not group-writable: $nw"
    # the repos both run git in: safe.directory only for the listed ones, config/hooks/info plang's and not group-writable
    if [ -f /etc/plangos/shared-repos.txt ]; then
        listed=$(grep -c '^[[:space:]]*directory' /etc/gitconfig 2>/dev/null || true)
        want=$(grep -c '^/' /etc/plangos/shared-repos.txt)
        [ "${listed:-0}" = "$want" ] && ok "git: safe.directory for exactly the $want listed repos" || bad "git: /etc/gitconfig has ${listed:-0} safe.directory, the list has $want"
        grep -v '^[[:space:]]*#' /etc/gitconfig 2>/dev/null | grep -q '\*' && bad "git: a * in /etc/gitconfig"
        while IFS= read -r r; do
            case $r in /*) ;; *) continue ;; esac
            [ -d "$r/.git" ] || continue
            g=$(find "$r/.git/config" "$r/.git/hooks" "$r/.git/info" -perm -g+w -o -perm -o+w -o ! -user plang 2>/dev/null | head -n 2 | tr '\n' ' ')
            [ -z "$g" ] && ok "git: $r config/hooks/info are plang's, not group-writable" || bad "git: $r: $g"
        done < /etc/plangos/shared-repos.txt
    fi
    id bot >/dev/null 2>&1 && [ "$(id -gn bot)" = plangos ] && [ "$(id -gn plang)" = plangos ] && ok "plang and bot are both in the group plangos" || bad "plang/bot are not both in the group plangos"
    ! id claude >/dev/null 2>&1 && ok "no user claude (it is bot)" || bad "the user claude still exists"
    [ "$(stat -c %U /app/browser/download 2>/dev/null)" = web ] && ok "the browser's downloads are web's" || bad "/app/browser/download is not web's"
else
    bad "no user plang"
fi
# an app file changed in place on both sides: the running one was kept, the package's saved for a merge
for c in /system/backup/apps-*/conflicts.txt; do
    [ -f "$c" ] && [ "$c" -nt /var/lib/plangos/update-started ] && echo "warn app files changed on both sides (the running ones kept): $(tr '\n' ' ' < "$c")"
done
# Claude Code (the person's subscription): installed at the pinned version, run by its own user, and whether the person has logged
# in (only that the login file exists: nothing of it is read or printed). A warning, not a failure: the desktop does not need it
echo "ok   the bot thinks with: $(cat /var/lib/plangos/llm 2>/dev/null || echo openai)"
if [ -x /usr/local/bin/claude-code ]; then
    cv=$(timeout 20 /usr/local/bin/plangos-claude --version 2>/dev/null | head -n 1)
    ok "claude code ${cv:-installed}"
    [ "$(stat -c %a /var/lib/bot 2>/dev/null)" = 700 ] && ok "bot's home is private" || bad "bot's home is not 700"
    if [ -f /var/lib/bot/.claude/.credentials.json ]; then ok "claude: logged in"; else echo "warn claude: not logged in yet (plangos.ps1 -ClaudeLogin)"; fi
elif [ "$(cat /var/lib/plangos/llm 2>/dev/null)" = claude ]; then
    echo "warn claude code is not installed (no network at the last update, or the checksum was wrong): see the update output"
fi

# the bot itself, over the control socket, when that is on
if grep -q '"control": *true' /screen.json 2>/dev/null; then
    # the named pipe is a FIFO (ls: prw-------), not a socket file: -p. It appears a few seconds after the desktop unit
    i=0
    while [ $i -lt 30 ] && [ ! -p /run/plangos/bot.sock ] && [ ! -S /run/plangos/bot.sock ]; do i=$((i + 1)); sleep 1; done
    if [ -p /run/plangos/bot.sock ] || [ -S /run/plangos/bot.sock ]; then ok "control pipe"; else bad "control is on but /run/plangos/bot.sock is missing"; fi
    if [ -d /root/control-client ] && { [ -p /run/plangos/bot.sock ] || [ -S /run/plangos/bot.sock ]; }; then
        cd /root/control-client || exit 1
        P=/opt/plang/runtime/plang
        # a call is signed with the caller's identity: if it gets an answer, the identity check passed (no separate Check: each
        # plang start costs seconds)
        r=$(timeout 30 "$P" Call action=RunGoal 'args={"goal":"Health"}' </dev/null 2>&1 | tail -n 3)
        case $r in *ok*|*Ok*|*OK*) ok "bot Health" ;; *) bad "bot Health: $r" ;; esac
        r=$(timeout 30 "$P" Call action=FindWindow 'args={"title":"plang bot"}' </dev/null 2>&1)
        case $r in *'"bot"'*) ok "the plang bot window is there" ;; *) bad "no plang bot window: $r" ;; esac
    fi
fi
[ $fail -eq 0 ] && echo "update ok" || echo "UPDATE FAILED: sh /system/update-rollback"
exit $fail
