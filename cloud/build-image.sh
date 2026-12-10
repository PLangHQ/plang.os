#!/bin/bash
# plangOS cloud image: Debian 13 genericcloud (amd64, raw) + what Stage-Debian.ps1's late.sh puts in for EDITION=terminal.
# Run as root on Linux (needs losetup with partition scan, chroot, network for apt). See README.md.
#
#   build-image.sh --package plang-linux-x64.tar.gz --sources <v0.1 checkout> [--out plangos-cloud.raw]
#                  [--base debian-13-genericcloud-amd64.raw] [--userdata-url URL] [--user plangos] [--qcow2] [--test-serial]
#                  [--harden <dir with harden/ files, default <sources>/harden>] [--keep-tools]
#
# Hardening (harden/README.md, applied last): purge harden/remove-packages.txt + autoremove, setuid/setgid bits off per
# harden/strip-setuid.txt, sysctl + module blacklist, resolved without LLMNR/mDNS. The machine updates itself (Ingi
# 2026-12-10): apt, dpkg, unattended-upgrades and python3 stay even if the list names them. --keep-tools (debugging only)
# skips the package purge.
#
# Not in the cloud image (the PC install has them): Windows/GRUB-menu entries, LUKS + TPM unlock, signed UKI (no TPM at
# Hetzner/DigitalOcean), Wi-Fi, cage/Chromium. ssh, cloud-init and every login path are removed: plang fetches the user
# data itself (userdata-url.txt) and the admin comes in over iroh.
set -euo pipefail

PKG=; SRC=; OUT=plangos-cloud.raw; BASE=; USERDATA_URL=http://169.254.169.254/hetzner/v1/userdata; PUSER=plangos
QCOW=; TESTSERIAL=; HARDEN=; KEEPTOOLS=
BASE_URL=https://cloud.debian.org/images/cloud/trixie/latest
while [ $# -gt 0 ]; do
    case $1 in
        --package) PKG=$2; shift ;;
        --sources) SRC=$2; shift ;;
        --out) OUT=$2; shift ;;
        --base) BASE=$2; shift ;;
        --userdata-url) USERDATA_URL=$2; shift ;;
        --user) PUSER=$2; shift ;;
        --qcow2) QCOW=1 ;;
        --test-serial) TESTSERIAL=1 ;;
        --harden) HARDEN=$2; shift ;;
        --keep-tools) KEEPTOOLS=1 ;;
        *) echo "unknown parameter $1"; exit 2 ;;
    esac; shift
done
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
[ -f "$PKG" ] || { echo "--package: no file '$PKG'"; exit 1; }
[ -f "$SRC/crypt/plangos-console.psf.gz" ] || { echo "--sources: no crypt/plangos-console.psf.gz in '$SRC'"; exit 1; }
HARDEN=${HARDEN:-$SRC/harden}
[ -f "$HARDEN/remove-packages.txt" ] && [ -f "$HARDEN/strip-setuid.txt" ] || { echo "--harden: no remove-packages.txt/strip-setuid.txt in '$HARDEN'"; exit 1; }
say() { echo "== $(date -u +%T) $*"; }

# 1. the base image: Debian's own, checked against its SHA512SUMS
if [ -z "$BASE" ]; then
    BASE=$(dirname "$(realpath -m "$OUT")")/debian-13-genericcloud-amd64.raw
    if [ ! -f "$BASE" ]; then
        say "downloading $BASE_URL/debian-13-genericcloud-amd64.raw"
        curl -fL --retry 3 -o "$BASE.part" "$BASE_URL/debian-13-genericcloud-amd64.raw"
        curl -fsSL "$BASE_URL/SHA512SUMS" | grep ' debian-13-genericcloud-amd64.raw$' | sed "s|debian-13-genericcloud-amd64.raw\$|$BASE.part|" | sha512sum -c -
        mv "$BASE.part" "$BASE"
    fi
fi
say "base $BASE ($(du -h --apparent-size "$BASE" | cut -f1))"
cp --sparse=always "$BASE" "$OUT"

# 2. open it: root = the largest ext4 partition, ESP = the vfat one
LOOP=$(losetup -fP --show "$OUT"); M=$(mktemp -d)
cleanup() {
    set +e
    for d in dev/pts dev proc sys run boot/efi; do mountpoint -q "$M/$d" && umount -l "$M/$d"; done
    mountpoint -q "$M" && umount "$M"
    losetup -d "$LOOP"; rmdir "$M"
}
trap cleanup EXIT
sleep 1
ROOT=$(lsblk -lnbo NAME,FSTYPE,SIZE "$LOOP" | awk '$2=="ext4"{print $3, $1}' | sort -n | tail -1 | cut -d' ' -f2)
ESP=$(lsblk -lno NAME,FSTYPE "$LOOP" | awk '$2=="vfat"{print $1}' | head -1)
say "root /dev/$ROOT, ESP /dev/${ESP:-none}"
mount /dev/$ROOT "$M"
[ -n "$ESP" ] && mount /dev/$ESP "$M/boot/efi"
for d in proc sys dev dev/pts run; do mkdir -p "$M/$d"; done
mount -t proc proc "$M/proc"; mount -t sysfs sys "$M/sys"; mount --bind /dev "$M/dev"; mount --bind /dev/pts "$M/dev/pts"
mount -t tmpfs tmpfs "$M/run"
# DNS for apt inside: the image's resolv.conf may be a link to systemd-resolved; put it back afterwards
RESOLV_SAVED=; if [ -e "$M/etc/resolv.conf" ] || [ -L "$M/etc/resolv.conf" ]; then mv "$M/etc/resolv.conf" "$M/etc/resolv.conf.plangos-build"; RESOLV_SAVED=1; fi
cp /etc/resolv.conf "$M/etc/resolv.conf"
IN() { chroot "$M" env DEBIAN_FRONTEND=noninteractive LC_ALL=C "$@"; }
say "packages before: $(IN dpkg-query -W -f '.\n' | wc -l)"

# 3. packages: what the terminal edition needs (console-setup for the font with half blocks, plang's libraries),
#    then out with ssh and cloud-init
IN apt-get update -qq
IN apt-get install -y -qq --no-install-recommends console-setup kbd libicu76 libssl3t64 ca-certificates \
    unattended-upgrades systemd-timesyncd libpam-systemd
REMOVE="openssh-server openssh-client openssh-sftp-server cloud-init cloud-guest-utils cloud-image-utils cloud-initramfs-growroot"
PRESENT=$(for p in $REMOVE; do IN dpkg-query -W -f '${Status} ${Package}\n' "$p" 2>/dev/null | awk '/ installed /{print $4}'; done | xargs || true)
say "removing: ${PRESENT:-nothing}"
[ -n "$PRESENT" ] && IN apt-get purge -y -qq $PRESENT
IN apt-get autoremove --purge -y -qq
IN apt-get clean; rm -rf "$M/var/lib/apt/lists/"*
rm -rf "$M/etc/cloud" "$M/var/lib/cloud" "$M/etc/ssh" "$M/root/.ssh"

# network without cloud-init: DHCP on every wired interface with systemd-networkd (what the cloud image runs)
mkdir -p "$M/etc/systemd/network"
cat > "$M/etc/systemd/network/80-plangos-dhcp.network" <<'EOF'
[Match]
Type=ether
Name=en* eth*

[Network]
DHCP=yes
EOF
rm -f "$M"/etc/netplan/*cloud-init* 2>/dev/null || true
IN systemctl enable systemd-networkd.service
[ -f "$M/lib/systemd/system/systemd-resolved.service" ] && IN systemctl enable systemd-resolved.service
# no name lookups answered on the local network (LLMNR, port 5355): not needed
mkdir -p "$M/etc/systemd/resolved.conf.d"
printf '[Resolve]\nLLMNR=no\n' > "$M/etc/systemd/resolved.conf.d/90-plangos.conf"

# 4. the person's account: no shell, no sudo (as late.sh)
IN id "$PUSER" >/dev/null 2>&1 || IN useradd -m -s /usr/sbin/nologin "$PUSER"
IN usermod -s /usr/sbin/nologin "$PUSER"
IN gpasswd -d "$PUSER" sudo 2>/dev/null || true
rm -f "$M/home/$PUSER/.profile" "$M/home/$PUSER/.bashrc" "$M/home/$PUSER/.bash_logout"
IN passwd -l root >/dev/null

# 5. PLang in /opt/plang, plangOS's apps in /var/lib/plangos (as late.sh)
mkdir -p "$M/opt/plang"
tar -xzf "$PKG" -C "$M/opt/plang" --no-same-owner
chmod 755 "$M/opt/plang" "$M/opt/plang/runtime/plang"
mkdir -p "$M/var/lib/plangos"
cp -r "$M/opt/plang/app/." "$M/var/lib/plangos/"
mkdir -p "$M/var/lib/plangos/screen/.db" "$M/var/lib/plangos/terminal/.db"
IN chown "$PUSER:" /var/lib/plangos/screen/.db /var/lib/plangos/terminal/.db
chmod 700 "$M/var/lib/plangos/service"
cat > "$M/var/lib/plangos/service/screen.json" <<EOF
{
  "command": "/usr/bin/systemd-run",
  "parameters": ["--quiet", "--pipe", "--wait", "--collect", "--unit=plangos-screen", "--uid=$PUSER",
    "--property=TTYPath=/dev/tty1", "--property=TTYReset=yes", "--property=TTYVHangup=yes",
    "--property=ExecStartPre=+/usr/bin/chown $PUSER /dev/tty1", "--property=ExecStopPost=+/usr/bin/chown root /dev/tty1",
    "--property=WorkingDirectory=/var/lib/plangos/terminal", "--property=StandardError=journal",
    "--setenv=DOTNET_ROOT=/opt/plang/dotnet", "--setenv=DOTNET_CLI_TELEMETRY_OPTOUT=1",
    "/opt/plang/runtime/plang"],
  "folder": "//var/lib/plangos/service"
}
EOF
# the provider's user-data address: the service fetches the admin-preset.json text from it
printf '%s\n' "$USERDATA_URL" > "$M/var/lib/plangos/service/userdata-url.txt"
chmod 600 "$M/var/lib/plangos/service/userdata-url.txt"

# 6. no shell: no login terminals, no debug shell, no SysRq (as late.sh)
for unit in getty@.service autovt@.service serial-getty@.service console-getty.service debug-shell.service ctrl-alt-del.target; do
    ln -sf /dev/null "$M/etc/systemd/system/$unit"
done
mkdir -p "$M/etc/systemd/logind.conf.d"
printf '[Login]\nNAutoVTs=0\nReserveVT=0\n' > "$M/etc/systemd/logind.conf.d/plangos.conf"
echo 'kernel.sysrq = 0' > "$M/etc/sysctl.d/90-plangos.conf"
printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > "$M/etc/apt/apt.conf.d/20auto-upgrades"

# 7. plangos.service (as late.sh)
cat > "$M/etc/systemd/system/plangos.service" <<'EOF'
[Unit]
Description=plangOS: the service and its screen
After=systemd-user-sessions.service plymouth-quit-wait.service console-setup.service network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
WorkingDirectory=/var/lib/plangos/service
Environment=HOME=/root DOTNET_ROOT=/opt/plang/dotnet DOTNET_CLI_TELEMETRY_OPTOUT=1
ExecStartPre=-/usr/bin/systemctl reset-failed plangos-screen.service
ExecStart=/opt/plang/runtime/plang
ExecStopPost=-/usr/bin/systemctl stop plangos-screen.service
Restart=always
RestartSec=2
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
IN systemctl enable plangos.service

# 8. the console font with the half blocks (as late.sh)
cp "$SRC/crypt/plangos-console.psf.gz" "$M/usr/share/consolefonts/plangos-console.psf.gz"
chmod 644 "$M/usr/share/consolefonts/plangos-console.psf.gz"
# the cloud image's console-setup is 8-bit (CHARMAP="ISO-8859-15", CODESET="guess": tty1 in xlate mode): the screens are
# UTF-8, so the console must be too
sed -i -e 's/^CHARMAP=.*/CHARMAP="UTF-8"/' -e 's/^CODESET=.*/CODESET="Lat15"/' "$M/etc/default/console-setup"
grep -q '^CHARMAP=' "$M/etc/default/console-setup" || echo 'CHARMAP="UTF-8"' >> "$M/etc/default/console-setup"
grep -q '^CODESET=' "$M/etc/default/console-setup" || echo 'CODESET="Lat15"' >> "$M/etc/default/console-setup"
printf '\n# plangOS: a console font with the half blocks\nFONT="/usr/share/consolefonts/plangos-console.psf.gz"\n' >> "$M/etc/default/console-setup"

# test only: the journal also on the serial line, so a test can read the boot from outside (no shell to ask with)
if [ -n "$TESTSERIAL" ]; then
    mkdir -p "$M/etc/systemd/journald.conf.d"
    printf '[Journal]\nForwardToConsole=yes\nTTYPath=/dev/ttyS0\nMaxLevelConsole=info\n' > "$M/etc/systemd/journald.conf.d/90-plangos-test.conf"
fi

# test only: what a test needs to see without a shell, on the serial line 60 s after boot (listeners, setuid, size)
if [ -n "$TESTSERIAL" ]; then
    cat > "$M/usr/local/sbin/plangos-test-probe" <<'EOF'
#!/bin/sh
sleep 60
{
echo "== ss -tulpn"; ss -tulpn
echo "== setuid/setgid"; find / -xdev \( -perm -4000 -o -perm -2000 \) -type f
echo "== packages $(dpkg-query -l | grep -c '^ii')"
echo "== du -sx / $(du -sxm / | cut -f1) MB"
echo "== apt/dpkg modes"; ls -l /usr/bin/apt /usr/bin/apt-get /usr/bin/dpkg
echo "== sysctl"; sysctl kernel.kptr_restrict kernel.dmesg_restrict kernel.unprivileged_bpf_disabled kernel.yama.ptrace_scope kernel.kexec_load_disabled kernel.sysrq net.core.bpf_jit_harden
echo "== end"
} 2>&1 | sed 's/^/PROBE /' > /dev/ttyS0
EOF
    chmod 755 "$M/usr/local/sbin/plangos-test-probe"
    cat > "$M/etc/systemd/system/plangos-test-probe.service" <<'EOF'
[Unit]
Description=plangOS TEST ONLY: listeners, setuid files, packages and size on ttyS0
After=plangos.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/plangos-test-probe

[Install]
WantedBy=multi-user.target
EOF
    IN systemctl enable plangos-test-probe.service
fi

# 9. hardening, last (harden/README.md)
say "before hardening: packages $(IN dpkg-query -W -f '.\n' | wc -l), root $(du -sxm "$M" | cut -f1) MB"
# settings: resolved without LLMNR/mDNS, kernel knobs, modules nothing on a server needs
printf '[Resolve]\nLLMNR=no\nMulticastDNS=no\n' > "$M/etc/systemd/resolved.conf.d/90-plangos.conf"
cat > "$M/etc/sysctl.d/90-plangos.conf" <<'EOF'
kernel.sysrq = 0
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
kernel.unprivileged_bpf_disabled = 1
net.core.bpf_jit_harden = 2
kernel.yama.ptrace_scope = 2
fs.protected_hardlinks = 1
fs.protected_symlinks = 1
kernel.kexec_load_disabled = 1
EOF
cat > "$M/etc/modprobe.d/90-plangos-blacklist.conf" <<'EOF'
# plangOS cloud: nothing here uses these
install usb-storage /bin/false
install firewire-core /bin/false
install firewire-ohci /bin/false
install firewire-sbp2 /bin/false
install bluetooth /bin/false
install btusb /bin/false
EOF
# the machine updates itself (Ingi 2026-12-10): apt, dpkg and unattended-upgrades stay, with python3 that it runs on.
# Timers for a person at a shell go.
for t in apt-listchanges.timer man-db.timer; do
    ln -sf /dev/null "$M/etc/systemd/system/$t"
done
if [ -z "$KEEPTOOLS" ]; then
    # packages: only those installed; first a simulation, and nothing we must keep may go with them
    UPDATES="apt dpkg unattended-upgrades python3 python3-minimal python3.13 python3.13-minimal"
    KEEP="dash bash coreutils util-linux systemd systemd-sysv udev dbus iproute2 procps kbd console-setup console-setup-linux
          ca-certificates libssl3t64 libicu76 systemd-resolved systemd-timesyncd libpam-systemd perl-base login passwd
          mount linux-image-cloud-amd64 grub-efi-amd64-signed shim-signed initramfs-tools $UPDATES"
    WANT=$(sed 's/#.*//' "$HARDEN/remove-packages.txt" | xargs -n1 | sort -u)
    SKIPPED=$(for p in $WANT; do echo " $UPDATES " | grep -q " $p " && echo "$p"; done | xargs || true)
    [ -n "$SKIPPED" ] && say "on remove-packages.txt but kept for self-updates: $SKIPPED"
    PURGE=$(for p in $WANT; do
                echo " $UPDATES " | grep -q " $p " && continue
                IN dpkg-query -W -f '${Status}\n' "$p" 2>/dev/null | grep -q ' installed$' && echo "$p"
            done | xargs || true)
    say "purging (on the list and installed): $PURGE"
    IN apt-mark manual $KEEP >/dev/null 2>&1 || true
    WOULD=$(IN apt-get -s purge $PURGE | awk '/^Purg /{print $2}')
    for k in $KEEP; do
        if echo "$WOULD" | grep -qx "$k"; then echo "STOP: purging the list would also remove '$k' (kept): take its cause off remove-packages.txt"; exit 1; fi
    done
    # sudo refuses to go when root has no password (it guards a person who could lose admin rights); here nobody logs in
    IN env SUDO_FORCE_REMOVE=yes apt-get purge -y -qq $PURGE
    WOULD=$(IN apt-get -s autoremove --purge | awk '/^Purg /{print $2}')
    for k in $KEEP; do
        if echo "$WOULD" | grep -qx "$k"; then echo "STOP: autoremove would remove '$k' (kept)"; exit 1; fi
    done
    IN apt-get autoremove --purge -y -qq
    IN apt-get clean; rm -rf "$M/var/lib/apt/lists/"*
fi
# setuid/setgid bits off (the packages are essential: dpkg-statoverride, so an update could not put them back)
sed 's/#.*//' "$HARDEN/strip-setuid.txt" | xargs -n1 | while read -r f; do
    [ -e "$M$f" ] || { echo "   (not present: $f)"; continue; }
    if IN dpkg-statoverride --list "$f" >/dev/null 2>&1; then IN dpkg-statoverride --remove "$f" >/dev/null; fi
    IN dpkg-statoverride --update --add root root 0755 "$f"
done
LEFT=$(find "$M" -xdev -type f \( -perm -4000 -o -perm -2000 \) -printf '/%P\n' 2>/dev/null | xargs)
say "setuid/setgid left: ${LEFT:-none}"
say "after hardening: packages $(IN dpkg-query -W -f '.\n' | wc -l), root $(du -sxm "$M" | cut -f1) MB"

# 10. first boot makes its own identity: machine-id, no build leftovers
: > "$M/etc/machine-id"; rm -f "$M/var/lib/dbus/machine-id"
rm -f "$M/etc/resolv.conf"; [ -n "$RESOLV_SAVED" ] && mv "$M/etc/resolv.conf.plangos-build" "$M/etc/resolv.conf"
rm -rf "$M/tmp/"* "$M/var/tmp/"* "$M/var/log/"*.log
say "packages after: $(IN dpkg-query -W -f '.\n' | wc -l)"
say "used on root: $(df -h --output=used "$M" | tail -1 | xargs)"
fstrim "$M" 2>/dev/null || true
cleanup; trap - EXIT

if [ -n "$QCOW" ]; then qemu-img convert -f raw -O qcow2 -c "$OUT" "${OUT%.raw}.qcow2"; say "qcow2 ${OUT%.raw}.qcow2 ($(du -h "${OUT%.raw}.qcow2" | cut -f1))"; fi
say "done: $OUT ($(du -h --apparent-size "$OUT" | cut -f1) raw, $(du -h "$OUT" | cut -f1) on disk)"
