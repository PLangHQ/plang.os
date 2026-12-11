#!/bin/bash
# setup.sh <unpacked package> [vault endpoint] - run once, as system, inside the fresh Debian distro. Lays plangOS out as on a real
# machine: the bot app at /, running as system (it may do everything), the daemon in /system/service.
set -euo pipefail
P=${1:?the unpacked package}
VAULT=${2:-}   # a machine whose keys come from a vault: its public iroh address. Nothing of a vault is in the package
[ -z "$VAULT" ] || [[ $VAULT =~ ^[0-9a-f]{64}$ ]] || { echo "not a vault address: $VAULT" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends chromium chromium-sandbox ca-certificates libicu76 libssl3t64 iproute2 patch fonts-dejavu-core fonts-liberation fonts-noto-color-emoji >/dev/null

# the plang bot is the system administrator: it runs as system. Web pages do not: chromium renders them as the user
# web, with its own sandbox (it has none as system). uid 1000: WSLg's display belongs to it
id web >/dev/null 2>&1 || useradd --uid 1000 --create-home --shell /usr/sbin/nologin web
[ "$(id -u web)" = 1000 ] || { echo "the user web is not uid 1000: WSLg's display would not open to it" >&2; exit 1; }
cat > /usr/local/bin/plangos-chromium <<'WRAP'
#!/bin/sh
export HOME=/home/web
# plang starts it as system: the folders it made for the browser go to web, and --no-sandbox (playwright's own) is
# dropped, so pages are rendered inside chromium's sandbox
n=$#
desktop=
while [ $n -gt 0 ]; do
    a=$1; shift; n=$((n-1))
    case $a in
        --no-sandbox) continue ;;
        --user-data-dir=/.db/desktop) desktop=--class=plangos ;;
        --user-data-dir=*) d=${a#*=}; mkdir -p "$d"; [ "$(stat -c %U "$d")" = web ] || chown -R web:web "$d" ;;
    esac
    set -- "$@" "$a"
done
for d in /tmp/playwright-artifacts-*; do [ -d "$d" ] && chown web "$d"; done
[ -n "$desktop" ] && set -- "$desktop" "$@"
exec setpriv --reuid=web --regid=web --init-groups /usr/bin/chromium "$@"
WRAP
chmod 755 /usr/local/bin/plangos-chromium
# the taskbar shows the icon of the .desktop file named as the window's class (--class=plangos above). Neither it
# nor chromium's own gets a Start menu entry of its own: plangos.ps1 makes the shortcuts
mkdir -p /usr/share/pixmaps /usr/share/applications
cp "$P/bot/ui/plang.png" /usr/share/pixmaps/plangos.png
printf '[Desktop Entry]\nType=Application\nName=plangOS\nIcon=/usr/share/pixmaps/plangos.png\nExec=/bin/true\nStartupWMClass=plangos\nNoDisplay=true\n' > /usr/share/applications/plangos.desktop
[ ! -f /usr/share/applications/chromium.desktop ] || grep -q '^NoDisplay=true' /usr/share/applications/chromium.desktop ||
    sed -i '/^\[Desktop Entry\]/a NoDisplay=true' /usr/share/applications/chromium.desktop

# over an earlier install this is an update: stop, replace plang, keep every .db
systemctl stop plangos plangos-desktop 2>/dev/null || true
rm -rf /opt/plang/runtime /opt/plang/dotnet
mkdir -p /opt/plang
cp -r "$P/runtime" "$P/dotnet" /opt/plang/
chmod 755 /opt/plang /opt/plang/runtime/plang

# the daemon: system's folder
mkdir -p /system/service
cp -r "$P/service"/. /system/service/
# the plang that starts the apps which run programs of their own (Vafri): from 0.1.19.236 to .242 their child hangs, so
# on a machine that has a .235 next to the runtime (/opt/plang/runtime235) they use it. Remove it when the runtime is fixed
APPPLANG=/opt/plang/runtime/plang
[ ! -x /opt/plang/runtime235/plang ] || APPPLANG=/opt/plang/runtime235/plang
# C.UTF-8: Icelandic file names and typing (dead keys). The distro name: apps need to know they run under WSL
VAULT_ENV=
[ -z "$VAULT" ] || VAULT_ENV="\"--setenv=SECRETS_ENDPOINT=$VAULT\", "
cat > /system/service/screen.json <<EOF
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-desktop",
    "--property=WorkingDirectory=/", "--property=UMask=0077","--property=StandardError=journal", "--setenv=HOME=/root",
    "--setenv=DISPLAY=:0", "--setenv=WAYLAND_DISPLAY=wayland-0", "--setenv=XDG_RUNTIME_DIR=/mnt/wslg/runtime-dir",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "--setenv=LANG=C.UTF-8", "--setenv=WSL_DISTRO_NAME=${WSL_DISTRO_NAME:-plangOS}", "--setenv=BOTAPP_PLANG=$APPPLANG",
    "--setenv=BOTAPP_MODEL=gpt-6.1-terra", "--setenv=BOTAPP_REASONING=low",
    "--setenv=BOTAPP_WINDOW=1","--setenv=BOTAPP_BROWSER=//usr/local/bin/plangos-chromium","--setenv=PLANGOS_BROWSER=/usr/local/bin/plangos-chromium",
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
    printf '%s\n' "$had" "$new" | sort -u | (cd / && while read -r f; do [ -f "$f" ] && echo "$f"; done; true) |
        tar -C / -czf "/system/backup/bot-$(date +%Y%m%d-%H%M%S).tar.gz" -T -
    comm -23 <(printf '%s\n' "$had" | sort) <(printf '%s\n' "$new") | (cd / && xargs -r -d '\n' rm -f)
    rm -rf /.build/KeepHistory
fi
printf '%s\n' "$new" > /system/bot.files
cp -r "$P/bot"/. /
# a copy of what was installed: /system/self-diff compares the bot with it
rm -rf /system/shipped
cp -r "$P/bot" /system/shipped
cp "$P/self-diff.sh" /system/self-diff
# what the bot changed in itself (pages, texts, json) goes on the new files; goals and code are left to the source
[ -z "${carry:-}" ] || sh "$P/self-carry.sh" "$carry" /
mkdir -p /app /.db /.build
[ -d "$P/apps" ] && cp -r "$P/apps"/. /app/
# the desktop's chromium profile is written by web (the browser app makes and gives away its own folders)
mkdir -p /.db/desktop /home/web/Downloads
chmod 711 /.db
chown -R web:web /.db/desktop /home/web
# an update from the browser before this one: downloads move to window/download, which download then links to
if [ -d /app/browser/download ] && [ ! -L /app/browser/download ]; then
    mkdir -p /app/browser/window/download
    cp -a /app/browser/download/. /app/browser/window/download/
    rm -rf /app/browser/download
    ln -s window/download /app/browser/download
fi
rm -rf /app/browser/extension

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
ExecStartPre=-/usr/bin/systemctl stop plangos-desktop.service
ExecStopPost=-/usr/bin/systemctl stop plangos-desktop.service
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
systemctl enable plangos.service >/dev/null 2>&1 || ln -sf /etc/systemd/system/plangos.service /etc/systemd/system/multi-user.target.wants/plangos.service

cat > /etc/wsl.conf <<'EOF'
[boot]
systemd=true
[automount]
enabled=false
[interop]
enabled=false
appendWindowsPath=false
EOF
rm -rf "$P"
echo "plangOS is set up."
