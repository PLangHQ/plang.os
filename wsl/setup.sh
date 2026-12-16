#!/bin/bash
# setup.sh <unpacked package> [vault endpoint] - run once, as system, inside the fresh Debian distro. Lays plangOS out as on a real
# machine: the bot app at /, running as system (it may do everything), the daemon in /system/service.
set -euo pipefail
# a step that fails says which one (an update stopped without a word on 12-16: `getent group claude` is 2 when the group is gone)
trap 'echo "setup.sh stopped at line $LINENO: $BASH_COMMAND (exit $?)" >&2' ERR
# the time of each part, in ms since the start: an update that is slow shows where
T0=$(date +%s%N)
step() { echo "setup +$(( ($(date +%s%N) - T0) / 1000000 )) ms: $1"; }
P=${1:?the unpacked package}
# when this update began: update-check only counts what was written after it (an old rejects file is not this update's)
mkdir -p /var/lib/plangos && : > /var/lib/plangos/update-started
VAULT=${2:-}   # a machine whose keys come from a vault: its public iroh address. Nothing of a vault is in the package
[ -z "$VAULT" ] || [[ $VAULT =~ ^[0-9a-f]{64}$ ]] || { echo "not a vault address: $VAULT" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
# the packages are fetched only when the list is not the one installed last time (an update with the same list takes no network)
DEBS="chromium chromium-sandbox ca-certificates libicu76 libssl3t64 iproute2 acl patch fonts-dejavu-core fonts-liberation fonts-noto-color-emoji dmz-cursor-theme breeze-cursor-theme fonts-cascadia-code fonts-crosextra-carlito fonts-crosextra-caladea unzip curl procps wl-clipboard"
if [ "$(cat /var/lib/plangos/debs 2>/dev/null)" != "$DEBS" ]; then
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends $DEBS >/dev/null
    mkdir -p /var/lib/plangos && printf '%s' "$DEBS" > /var/lib/plangos/debs
fi

# Claude Code (the person's subscription): the program plangOS talks to through the terminal. A pinned version, checked against the
# sha256 in Anthropic's release manifest, fetched only when the pin is not the one installed (305 MB, not in the package), and a
# failure here is a warning: the bot and the desktop do not depend on it. It runs as its own user `claude`, never as system: it has no
# tools of its own (the caller passes --tools ''), the person logs in himself (plangos.ps1 -ClaudeLogin); the login stays in its home
# Which AI the bot thinks with (plangos.ps1 -Llm / asked at the first install): claude or openai. Kept in /var/lib/plangos/llm; an update
# without it keeps the stored one; a machine with nothing stored is openai. Claude Code is fetched only for claude (or if already there)
LLM=${LLM:-$(cat /var/lib/plangos/llm 2>/dev/null || true)}
LLM=${LLM:-openai}
case $LLM in claude|openai) ;; *) echo "not a known AI: $LLM" >&2; exit 1 ;; esac
mkdir -p /var/lib/plangos && printf '%s' "$LLM" > /var/lib/plangos/llm
# Remote Control of the bot's Claude (on = the bot's Claude Code also answers to the person's other devices, signed in to his account; the url
# shows in the chat): plangos.ps1 -Remote on|off, kept in /var/lib/plangos/remote, off when nothing is stored
REMOTE=${REMOTE:-$(cat /var/lib/plangos/remote 2>/dev/null || true)}
REMOTE=${REMOTE:-off}
case $REMOTE in on|off) ;; *) echo "-Remote is on or off: $REMOTE" >&2; exit 1 ;; esac
printf '%s' "$REMOTE" > /var/lib/plangos/remote
# the arguments the desktop's Chromium starts with (one per line; Desktop.goal reads this file). Kept by an update; only made when missing.
# CPU only: the person does not want the GPU (the computer heats up)
[ -f /var/lib/plangos/browser-args ] || printf '%s\n' '--disable-gpu' > /var/lib/plangos/browser-args
chmod 644 /var/lib/plangos/browser-args
REMOTE_VALUE=0; [ "$REMOTE" = on ] && REMOTE_VALUE=1
CLAUDE_VERSION=2.1.346
CLAUDE_SHA=b76dfbed1b73751a5485bb8d44ea15325854909ac82010a77143b6210c220d06
# The users (2026-12-16): root = the service only; plang = the desktop, the bot, the data; bot = Claude Code (was `claude`: renamed, same uid, so
# no file changes owner by the rename; its home /var/lib/claude moves to /var/lib/bot with the login); web = the browser. plang and bot share
# files through the group plangos (their primary group): setgid folders, group-writable (plangos-owners, default ACLs). Only system.sqlite is plang's alone
getent group plangos >/dev/null || groupadd --system plangos
# every step can be met half done (an update that stopped in the middle): name, group name, and home are each done on their own
if id claude >/dev/null 2>&1 && ! id bot >/dev/null 2>&1; then
    # usermod refuses a user that has a process: nothing of Claude runs while an update runs
    pkill -KILL -u claude 2>/dev/null || true
    usermod -l bot claude
fi
if getent group claude >/dev/null && ! getent group bot >/dev/null; then groupmod -n bot claude; fi
id bot >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/bot --shell /usr/sbin/nologin bot
# the home moves to /var/lib/bot with the login in it. A /var/lib/bot that is already there (an earlier try, not this user's home) is not
# deleted: it is moved aside as /var/lib/bot.before-<time>
# (the passwd entry may already say /var/lib/bot while the login is still in /var/lib/claude: an update stopped between the two on 12-16,
# and the Claude sessions started meanwhile made a new, empty /var/lib/bot). So: where the login is decides, not the passwd entry
if [ -d /var/lib/claude ] && [ ! -L /var/lib/claude ]; then
    pkill -KILL -u bot 2>/dev/null || true
    [ ! -e /var/lib/bot ] || mv /var/lib/bot "/var/lib/bot.before-$(date +%Y%m%d-%H%M%S)"
    mv /var/lib/claude /var/lib/bot
fi
usermod -d /var/lib/bot bot
[ -d /var/lib/bot ] || install -d -o bot -g plangos -m 700 /var/lib/bot
chown bot:plangos /var/lib/bot
usermod -g plangos bot
chmod 700 /var/lib/bot
if [ "$LLM" = claude ] && [ "$(cat /var/lib/plangos/claude 2>/dev/null)" != "$CLAUDE_VERSION $CLAUDE_SHA" ]; then
    mkdir -p "/opt/claude/$CLAUDE_VERSION"
    if curl -fsSL --retry 2 -m 600 -o "/opt/claude/$CLAUDE_VERSION/claude.part" "https://downloads.claude.ai/claude-code-releases/$CLAUDE_VERSION/linux-x64/claude" &&
       [ "$(sha256sum "/opt/claude/$CLAUDE_VERSION/claude.part" | cut -d' ' -f1)" = "$CLAUDE_SHA" ]; then
        chmod 755 "/opt/claude/$CLAUDE_VERSION/claude.part"
        mv "/opt/claude/$CLAUDE_VERSION/claude.part" "/opt/claude/$CLAUDE_VERSION/claude"
        ln -sfn "/opt/claude/$CLAUDE_VERSION/claude" /usr/local/bin/claude-code
        find /opt/claude -mindepth 1 -maxdepth 1 -not -name "$CLAUDE_VERSION" -exec rm -rf {} +
        printf '%s' "$CLAUDE_VERSION $CLAUDE_SHA" > /var/lib/plangos/claude
    else
        rm -f "/opt/claude/$CLAUDE_VERSION/claude.part"
        echo "WARNING: Claude Code $CLAUDE_VERSION could not be fetched or its checksum is wrong: not installed" >&2
    fi
fi
# the one way plang starts it (start terminal '/usr/local/bin/plangos-claude', parameters [...]): as the user claude, with the updater
# off (the version is the pinned one) and its own home
# cd first: runuser keeps the caller's directory (/root), which the user claude cannot read (Claude Code then read /root/.claude as project
# settings and its tools failed). BROWSER=false: no Chromium opens inside the distro for the login (a Google login did not work
# there); Claude Code then prints the link and the person opens it in Windows' browser and pastes the code.
# What Claude may do is NOT set here: the caller (the Claude window's StartClaude) passes the permission mode and the tool list, as the
# earlier plang bot did (--permission-mode dontAsk, file tools, Bash only for ./ra, no reads of .db). Ingi (12-14): its tools are
# RunActions / the plang runtime, goals under his auth event. Linux still decides what the user claude can touch; it is never root.
# --strict-mcp-config: no MCP server from the user's settings
# Claude's working directory is /opt/plangos-claude: root-owned, read-only for it, holding its CLAUDE.md (what it is told) from the
# package's bot/claude-main/. Claude Code loads the project's CLAUDE.md from where it starts; the user claude can read it, never change
# it. Its own home (/var/lib/claude: the login and its sessions) is a different place. Refreshed at every update
mkdir -p /opt/plangos-claude
if [ -d "$P/bot/claude-main" ]; then
    rm -rf /opt/plangos-claude.new && cp -r "$P/bot/claude-main" /opt/plangos-claude.new
    chown -R root:root /opt/plangos-claude.new && chmod -R a+rX,go-w /opt/plangos-claude.new
    rm -rf /opt/plangos-claude.prev && mv /opt/plangos-claude /opt/plangos-claude.prev && mv /opt/plangos-claude.new /opt/plangos-claude
    rm -rf /opt/plangos-claude.prev
fi
chmod 755 /opt/plangos-claude
# ra (the one thing Claude's Bash may run: it talks to the bot over its named pipe): root's, executable, not writable by Claude
[ ! -f /opt/plangos-claude/ra ] || chmod 755 /opt/plangos-claude/ra
# the pipe is shared with the group plangos (screen.json BOTAPP_PIPE_GROUP): both plang and bot are in it
getent group plangos >/dev/null
# setpriv (not runuser/su): it replaces itself with the program (exec chain: wrapper -> setpriv -> env -> claude, ONE pid), so a stop or
# kill from the bot reaches Claude Code itself. runuser/su stay as a parent and fork the program: a SIGKILL to the wrapper's pid then
# left the program running (the 4 idle claude processes seen on 12-14). no-new-privs: nothing it runs can gain rights by setuid
# The wrapper: the environment of Claude is built here, not inherited (the bot's own environment holds its keys: none of it passes). Only
# what the bot hands over for the engine passes: the pipe, the bash timeouts, the auto-memory switch
cat > /usr/local/bin/plangos-claude <<'EOF'
#!/bin/sh
[ -x /usr/local/bin/claude-code ] || { echo "Claude Code is not installed on this machine (plangos.ps1 -Update -Llm claude)" >&2; exit 127; }
cd /opt/plangos-claude || exit 1
umask 007
exec setpriv --reuid=bot --regid=plangos --init-groups --no-new-privs -- env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/var/lib/bot LANG=C.UTF-8 \
    DISABLE_AUTOUPDATER=1 BROWSER=false \
    ${BOTAPP_PIPE:+BOTAPP_PIPE="$BOTAPP_PIPE"} \
    ${BASH_DEFAULT_TIMEOUT_MS:+BASH_DEFAULT_TIMEOUT_MS="$BASH_DEFAULT_TIMEOUT_MS"} \
    ${BASH_MAX_TIMEOUT_MS:+BASH_MAX_TIMEOUT_MS="$BASH_MAX_TIMEOUT_MS"} \
    ${CLAUDE_CODE_DISABLE_AUTO_MEMORY:+CLAUDE_CODE_DISABLE_AUTO_MEMORY="$CLAUDE_CODE_DISABLE_AUTO_MEMORY"} \
    ${CLAUDE_CODE_DISABLE_BACKGROUND_TASKS:+CLAUDE_CODE_DISABLE_BACKGROUND_TASKS="$CLAUDE_CODE_DISABLE_BACKGROUND_TASKS"} \
    /usr/local/bin/claude-code --strict-mcp-config "$@"
EOF
chmod 755 /usr/local/bin/plangos-claude

# the plang bot is the system administrator: it runs as system. Web pages do not: chromium renders them as the user
# web, with its own sandbox (it has none as system). uid 1000: WSLg's display belongs to it
id web >/dev/null 2>&1 || useradd --uid 1000 --create-home --shell /usr/sbin/nologin web
# plang: the user the desktop and the bot are to run as (users change, 2026-12-16; root stays the service's alone). Step A: the user exists, owns
# the data and the bot's files (plangos-owners), is in the group claude (the pipes); the desktop still runs as system until step B
id plang >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/plang --shell /usr/sbin/nologin plang
usermod -g plangos plang
chmod 700 /var/lib/plang
cp "$P/plangos-owners.sh" /usr/local/sbin/plangos-owners && chmod 755 /usr/local/sbin/plangos-owners
# the repos both plang and bot run git in (exact paths, one per line): safe.directory for exactly these, in the SYSTEM config (see plangos-owners)
mkdir -p /etc/plangos
[ -f /etc/plangos/shared-repos.txt ] || printf '%s\n' /app/hopkaup/tol.hopkaup.is > /etc/plangos/shared-repos.txt
[ "$(id -u web)" = 1000 ] || { echo "the user web is not uid 1000: WSLg's display would not open to it" >&2; exit 1; }
# the runtime starts chromium as web by itself (web view: the desktop page and the sites in its views); an earlier
# install had a wrapper that did it
rm -f /usr/local/bin/plangos-chromium
# the fonts: the person comes from Windows. Windows' own fonts are not read (the drive is not mounted, on purpose: the bot must not
# see the person's files); Selawik (open, Segoe UI's look) is the interface font, Cascadia Mono the monospace, Carlito/Caladea stand
# for Calibri/Cambria and Liberation for Arial/Times/Courier on web pages
mkdir -p /usr/local/share/fonts/plangos
cp "$P"/fonts/*.ttf "$P"/fonts/Selawik-LICENSE.txt /usr/local/share/fonts/plangos/
mkdir -p /etc/fonts/conf.d
cat > /etc/fonts/conf.d/10-plangos-fonts.conf <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <alias binding="same"><family>sans-serif</family><prefer><family>Selawik</family></prefer></alias>
  <match target="pattern"><test name="family" qual="any"><string>system-ui</string></test><edit name="family" mode="prepend" binding="strong"><string>Selawik</string></edit></match>
  <alias binding="same"><family>Segoe UI</family><prefer><family>Selawik</family></prefer></alias>
  <alias binding="same"><family>DejaVu Sans</family><prefer><family>Selawik</family></prefer></alias>
  <alias binding="same"><family>DejaVu Sans Mono</family><prefer><family>Cascadia Mono</family></prefer></alias>
  <alias binding="same"><family>monospace</family><prefer><family>Cascadia Mono</family></prefer></alias>
  <alias binding="same"><family>Consolas</family><prefer><family>Cascadia Mono</family></prefer></alias>
  <alias binding="same"><family>Calibri</family><prefer><family>Carlito</family></prefer></alias>
  <alias binding="same"><family>Cambria</family><prefer><family>Caladea</family></prefer></alias>
</fontconfig>
EOF
fc-cache -f >/dev/null 2>&1 || true
# the mouse cursor: WSLg sends the cursor as a bitmap from the X cursor theme in this distro, and any client that does not name a
# theme gets "default": it inherits a clean, Windows-like one (DMZ-White; Breeze is installed as the other choice)
mkdir -p /usr/share/icons/default
printf '[Icon Theme]\nName=Default\nInherits=DMZ-White\n' > /usr/share/icons/default/index.theme
# the theme and size must reach Chromium itself: the unit's environment does not (plang starts it as another user with its own
# environment). Debian's /usr/bin/chromium sources every file in /etc/chromium.d/ first
mkdir -p /etc/chromium.d
printf '# plangOS: the mouse cursor\nexport XCURSOR_THEME=DMZ-White\nexport XCURSOR_SIZE=24\n' > /etc/chromium.d/plangos-cursor
# `sleep` under a name of its own: the program the Windows side keeps running so the distro stays up (plangos.ps1's open step)
ln -sf /usr/bin/sleep /usr/local/bin/plang-keepalive
# the taskbar shows the icon of the .desktop file of the window's class. The only chromium window is the desktop, so
# chromium's own entry gets the plang icon, and neither is in the Start menu: plangos.ps1 makes the shortcuts
mkdir -p /usr/share/pixmaps /usr/share/applications
cp "$P/bot/screen/plang.png" /usr/share/pixmaps/plangos.png
printf '[Desktop Entry]\nType=Application\nName=plangOS\nIcon=/usr/share/pixmaps/plangos.png\nExec=/bin/true\nStartupWMClass=plangos\nNoDisplay=true\n' > /usr/share/applications/plangos.desktop
[ ! -f /usr/share/applications/chromium.desktop ] || grep -q '^NoDisplay=true' /usr/share/applications/chromium.desktop ||
    sed -i '/^\[Desktop Entry\]/a NoDisplay=true' /usr/share/applications/chromium.desktop
[ ! -f /usr/share/applications/chromium.desktop ] || sed -i 's#^Icon=.*#Icon=/usr/share/pixmaps/plangos.png#' /usr/share/applications/chromium.desktop

# over an earlier install this is an update: stop, replace plang, keep every .db
systemctl stop plangos plangos-desktop 2>/dev/null || true
step "units stopped"
# a setup that fails after this point must not leave plangOS down: the units start again (on whatever files are there)
trap 'rc=$?; [ $rc -eq 0 ] || { echo "setup failed ($rc): starting plangos again" >&2; systemctl start plangos 2>/dev/null || true; }' EXIT
# the data first, with nothing running: every .db folder (the bot's, the apps', the machine's settings), kept three times
if [ -e /Start.goal ]; then
    mkdir -p /system/backup
    ts=$(date +%Y%m%d-%H%M%S)
    (find / -xdev -type d -name .db -not -path '/system/backup/*' -not -path '/proc/*' -not -path '/var/tmp/*' -prune -print 2>/dev/null) |
        tar -cf "/system/backup/db-$ts.tar" -T - 2>/dev/null || true
    { ls -1t /system/backup/db-*.tar 2>/dev/null || true; } | tail -n +4 | xargs -r rm -f
    step "data backed up"
fi
# the runtime and .NET are replaced only when the package carries them (the small package does not: they are the same). The
# ones that were there stay as .prev, one generation, for update-rollback
mkdir -p /opt/plang
if [ -d "$P/runtime" ]; then
    rm -rf /opt/plang/runtime.prev /opt/plang/dotnet.prev
    [ ! -d /opt/plang/runtime ] || mv /opt/plang/runtime /opt/plang/runtime.prev
    [ ! -d /opt/plang/dotnet ] || mv /opt/plang/dotnet /opt/plang/dotnet.prev
    cp -r "$P/runtime" "$P/dotnet" /opt/plang/
fi
# the coder's release carries only the files that changed (delta.zip, ~2 MB): the host copies it from the release folder and
# plangos.ps1 -RuntimeDelta hands it over (RUNTIME_DELTA = the zip, RUNTIME_ID = the release's name). It goes over the runtime that
# is there; the one that was there stays as runtime.prev for update-rollback
if [ -n "${RUNTIME_DELTA:-}" ]; then
    [ -f "$RUNTIME_DELTA" ] && [ -x /opt/plang/runtime/plang ] || { echo "no runtime-delta or no runtime to put it on" >&2; exit 1; }
    rm -rf /opt/plang/runtime.prev
    cp -a /opt/plang/runtime /opt/plang/runtime.prev
    unzip -qo "$RUNTIME_DELTA" -d /opt/plang/runtime
    printf '%s' "${RUNTIME_ID:?the release name}" > /opt/plang/RUNTIME.sha
    rm -f "$RUNTIME_DELTA"
    step "runtime delta applied"
fi
[ -x /opt/plang/runtime/plang ] || { echo "no runtime in /opt/plang and none in the package" >&2; exit 1; }
[ -n "${RUNTIME_DELTA:-}" ] || [ ! -f "$P/RUNTIME.sha" ] || cp "$P/RUNTIME.sha" /opt/plang/RUNTIME.sha
chmod 755 /opt/plang /opt/plang/runtime/plang
# the cost counter's event files are copied into the runtime by the bot at every start: remove the old copies at each update, so
# a bot version without the counter leaves none behind and one with it copies the current set again
rm -f /opt/plang/runtime/system/events/PlangosCosts* 2>/dev/null || true
cp "$P/update-check.sh" /system/update-check 2>/dev/null || { mkdir -p /system && cp "$P/update-check.sh" /system/update-check; }
cp "$P/update-rollback.sh" /system/update-rollback

# the daemon: system's folder
mkdir -p /system/service
cp -r "$P/service"/. /system/service/
# C.UTF-8: Icelandic file names and typing (dead keys). The distro name: apps need to know they run under WSL
VAULT_ENV=
[ -z "$VAULT" ] || VAULT_ENV="\"--setenv=SECRETS_ENDPOINT=$VAULT\", "
cat > /system/service/screen.json <<EOF
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-desktop",
    "--property=WorkingDirectory=/", "--property=UMask=0007","--property=StandardError=journal", "--setenv=HOME=/root",
    "--setenv=DISPLAY=:0", "--setenv=WAYLAND_DISPLAY=wayland-0", "--setenv=XDG_RUNTIME_DIR=/mnt/wslg/runtime-dir",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "--setenv=XCURSOR_THEME=DMZ-White", "--setenv=XCURSOR_SIZE=24",
    "--setenv=LANG=C.UTF-8","--setenv=WSL_DISTRO_NAME=${WSL_DISTRO_NAME:-plangOS}", "--setenv=BOTAPP_PLANG=/opt/plang/runtime/plang",
    "--setenv=BOTAPP_MODEL=gpt-6.1-terra", "--setenv=BOTAPP_REASONING=low",
    "--setenv=BOTAPP_WINDOW=1", "--setenv=BOTAPP_ENGINE=${LLM}", "--setenv=BOTAPP_REMOTE=${REMOTE_VALUE}",
    "--setenv=BOTAPP_PIPE_GROUP=plangos",
    $VAULT_ENV
    "/opt/plang/runtime/plang", "--llmservice=openai"],
  "folder": "//system/service",
  "systemRequests": true
}
EOF
chmod 700 /system /system/service

# the bot's app at /. On an update the files it had are saved first (it may have changed itself), and those the new
# version no longer has are removed: a leftover stops its self-change check
new=$(cd "$P/bot" && find . -type f | sort)
if [ -e /Start.goal ]; then
    had=$(cat /system/bot.files 2>/dev/null || printf '%s\n' ./KeepHistory.goal ./TrimHistory.cs ./TrimHistory.dll ./StripImages.cs ./StripImages.dll ./prompt.md)
    mkdir -p /system/backup
    # what the bot changed in itself, before this version replaces it
    carry=
    if [ -d /system/shipped ]; then
        carry="/system/backup/self-$(date +%Y%m%d-%H%M%S).diff"
        sh /system/self-diff > "$carry"
    fi
    step "self-diff"
    # not compressed: the bot's files are 38 MB and gzip of them was seconds of the update; three kept
    printf '%s\n' "$had" "$new" | sort -u | (cd / && while read -r f; do [ -f "$f" ] && echo "$f"; done; true) |
        tar -C / -cf "/system/backup/bot-$(date +%Y%m%d-%H%M%S).tar" -T -
    { ls -1t /system/backup/bot-*.tar /system/backup/bot-*.tar.gz 2>/dev/null || true; } | tail -n +4 | xargs -r rm -f
    step "bot files backed up"
    comm -23 <(printf '%s\n' "$had" | sort) <(printf '%s\n' "$new") | (cd / && xargs -r -d '\n' rm -f)
    rm -rf /.build/KeepHistory
fi
printf '%s\n' "$new" > /system/bot.files
# the bot's swap candidate (/.next, made by copy_self, installed by swap_self): one that was made BEFORE this update holds the old version of
# the bot, and a swap_self at any later time would put it over the new install (12-14: a 17:14 candidate overwrote the 17:20 and 18:35
# installs, safety guards included). A candidate with a file changed after this update started is the bot's new work and stays. The old
# one is moved to the backup, never deleted
if [ -d /.next ] && [ -z "$(find /.next -newer /var/lib/plangos/update-started -print -quit 2>/dev/null)" ]; then
    mkdir -p /system/backup && mv /.next "/system/backup/next-before-update-$(date +%Y%m%d-%H%M%S)"
fi
cp -r "$P/bot"/. /
step "bot files copied"
# a copy of what was installed: /system/self-diff compares the bot with it
rm -rf /system/shipped
cp -r "$P/bot" /system/shipped
cp "$P/self-diff.sh" /system/self-diff
step "shipped copy"
# what the bot changed in itself (pages, texts, json) goes on the new files; goals and code are left to the source
[ -z "${carry:-}" ] || sh "$P/self-carry.sh" "$carry" /
step "self-carry"
mkdir -p /app /.db /.build
# the apps of the package go over /app, but not over a file that was changed in place (the bot changed the browser's tabs: an update
# overwrote it). Conflicts and what was there before are saved in /system/backup/apps-<time>
if [ -d "$P/apps" ]; then
    mkdir -p /system/backup
    sh "$P/apps-carry.sh" "$P/apps" /app /system/shipped-apps "/system/backup/apps-$(date +%Y%m%d-%H%M%S)"
fi
# the web view: web writes the desktop's and the sites' data in /.screen and the browser app's downloads. Nobody
# else's files are open to web: the folders on the way are only searched, and every database is system's alone
chmod 755 /
mkdir -p /app/browser/download /home/web
rm -rf /app/browser/extension
# the old browser kept the person's logins in a chromium profile: those are never deleted, they are moved to the backup
mkdir -p /system/backup/browser-profiles
[ ! -d /.db/desktop ] || mv /.db/desktop "/system/backup/browser-profiles/desktop-$(date +%Y%m%d-%H%M%S)"
# an update from the browser with a window/ child: its downloads move to download/, the child and its data go
if [ -d /app/browser/window ]; then
    [ ! -L /app/browser/download ] || rm -f /app/browser/download
    mkdir -p /app/browser/download
    [ ! -d /app/browser/window/download ] || cp -a /app/browser/window/download/. /app/browser/download/
    [ ! -d /app/browser/window/.profile ] || mv /app/browser/window/.profile "/system/backup/browser-profiles/window-$(date +%Y%m%d-%H%M%S)"
    rm -rf /app/browser/window
fi
# an app that reaches a folder outside itself (its Start has `give access to`, and folder.txt names the folder) gets that folder
# in the "access" list of its app.json: the bot's own process only lets an app into folders listed there. Once: it stays as it is
for a in /app/*/; do
    [ -f "$a/app.json" ] && [ -f "$a/folder.txt" ] && [ -f "$a/Start.goal" ] || continue
    grep -q 'give access to' "$a/Start.goal" || continue
    grep -q '"access"' "$a/app.json" && continue
    dir=$(head -n 1 "$a/folder.txt" | tr -d '\r')
    case $dir in ''|*\"*|*\\*|*..*|*'&'*|*'#'*) continue ;; esac
    sed -i "s#}[[:space:]]*\$#,\"access\":[\"$dir\"]}#" "$a/app.json"
done
chown -R web:web /app/browser/download /home/web
chmod 700 /.db
# /.screen is where the runtime keeps the browser it runs as web: the service starts with UMask 0077, so it would make the folder
# system's alone and web could not reach its own data in it. Made here, searchable by web, its data web's alone
mkdir -p /.screen/browser /.screen/downloads
chmod 711 /.screen
chown -R web:web /.screen/browser /.screen/downloads
chmod 700 /.screen/browser /.screen/downloads
find /app -maxdepth 2 -name .db -type d -exec chmod 700 {} +
# the data and the bot's files belong to plang (owners only; the list of the owners as they were is saved the first time)
/usr/local/sbin/plangos-owners
step "owners"

cat > /etc/systemd/system/plangos.service <<'EOF'
[Unit]
Description=plangOS: the daemon and the desktop
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/system/service
Environment=DOTNET_ROOT=/opt/plang/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1
ExecStart=/opt/plang/runtime/plang
# the desktop is a unit of its own and outlives the daemon: while it is there, a new daemon cannot start one
ExecStartPre=/bin/sh -c 'systemctl stop plangos-desktop.service 2>/dev/null || true'
# what the desktop made while it ran as system belongs to plang again before the next start (a failure here does not stop the start)
ExecStartPre=-/usr/local/sbin/plangos-owners
ExecStopPost=/bin/sh -c 'systemctl stop plangos-desktop.service 2>/dev/null || true'
# a failure is started again; closing the desktop's window ends plangOS and it stays ended (the shortcut starts it)
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
systemctl enable plangos.service >/dev/null 2>&1 || ln -sf /etc/systemd/system/plangos.service /etc/systemd/system/multi-user.target.wants/plangos.service

systemctl daemon-reload
# wsl.conf counts from the next start of the distro: only a change in it needs that restart (plangos.ps1 reads the marker);
# an update that does not change it leaves the distro running and only the service starts again
cat > /tmp/wsl.conf.new <<'EOF'
[boot]
systemd=true
[automount]
enabled=false
[interop]
enabled=false
appendWindowsPath=false
EOF
if ! cmp -s /tmp/wsl.conf.new /etc/wsl.conf; then
    cp /tmp/wsl.conf.new /etc/wsl.conf
    mkdir -p /var/lib/plangos && touch /var/lib/plangos/restart-wsl
fi
rm -f /tmp/wsl.conf.new
rm -rf "$P"
# how long this update took, for the next one's estimate and for the desktop to say "updated in n s" when it is up again (the
# desktop window is closed while setup runs, so it cannot count down: plangos.ps1 reads `estimated` before it starts)
secs=$(( ($(date +%s%N) - T0) / 1000000000 ))
prev=$(grep -o '"setupSeconds": *[0-9]*' /var/lib/plangos/last-update.json 2>/dev/null | grep -o '[0-9]*$' || true)
printf '{"at": %s, "setupSeconds": %s, "estimated": %s}\n' "$(date +%s)" "$secs" "$(( ${prev:-$secs} + 8 ))" > /var/lib/plangos/last-update.json
chmod 644 /var/lib/plangos/last-update.json
step "done"
echo "plangOS is set up."
