#!/bin/bash
# setup.sh <unpacked package> [vault endpoint] - run once, as system, inside the fresh Debian distro. Lays plangOS out as on a real
# machine: the bot app at / (owned by the user "bot", who may change all of it), the daemon in /system/service.
set -euo pipefail
P=${1:?the unpacked package}
VAULT=${2:-}   # a machine whose keys come from a vault: its public iroh address. Nothing of a vault is in the package
[ -z "$VAULT" ] || [[ $VAULT =~ ^[0-9a-f]{64}$ ]] || { echo "not a vault address: $VAULT" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as system" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends chromium chromium-sandbox ca-certificates libicu76 libssl3t64 iproute2 fonts-dejavu-core fonts-liberation fonts-noto-color-emoji >/dev/null

# uid 1000: WSLg's display belongs to it
id bot >/dev/null 2>&1 || useradd --uid 1000 --create-home --shell /usr/sbin/nologin bot
[ "$(id -u bot)" = 1000 ] || { echo "the user bot is not uid 1000: WSLg's display would not open to it" >&2; exit 1; }

mkdir -p /opt/plang
cp -r "$P/runtime" "$P/dotnet" /opt/plang/
chmod 755 /opt/plang /opt/plang/runtime/plang

# the daemon: system's folder, which bot cannot read
mkdir -p /system/service
cp -r "$P/service"/. /system/service/
# C.UTF-8: Icelandic file names and typing (dead keys). The distro name: apps need to know they run under WSL
VAULT_ENV=
[ -z "$VAULT" ] || VAULT_ENV="\"--setenv=SECRETS_ENDPOINT=$VAULT\", "
cat > /system/service/screen.json <<EOF
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-desktop", "--uid=bot",
    "--property=WorkingDirectory=/", "--property=StandardError=journal", "--setenv=HOME=/home/bot",
    "--setenv=DISPLAY=:0", "--setenv=WAYLAND_DISPLAY=wayland-0", "--setenv=XDG_RUNTIME_DIR=/mnt/wslg/runtime-dir",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "--setenv=LANG=C.UTF-8", "--setenv=WSL_DISTRO_NAME=${WSL_DISTRO_NAME:-plangOS}", "--setenv=BOTAPP_PLANG=/opt/plang/runtime/plang",
    $VAULT_ENV
    "/opt/plang/runtime/plang", "--llmservice=openai"],
  "folder": "//system/service",
  "systemRequests": true
}
EOF
chmod 700 /system /system/service

# the bot's app at /: its own files are its own. The sticky bit keeps it from renaming or removing system's folders
cp -r "$P/bot"/. /
mkdir -p /app /.db /.build /home/bot/Downloads
[ -d "$P/apps" ] && cp -r "$P/apps"/. /app/
chown -R bot:bot /home/bot
for f in $(ls -A "$P/bot") app .db .build; do chown -R bot:bot "/$f"; done
chgrp bot /
chmod 1775 /

cat > /etc/systemd/system/plangos.service <<'EOF'
[Unit]
Description=plangOS: the daemon and the desktop
After=network-online.target
Wants=network-online.target

[Service]
WorkingDirectory=/system/service
Environment=DOTNET_ROOT=/opt/plang/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1
ExecStart=/opt/plang/runtime/plang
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
