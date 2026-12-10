#!/usr/bin/env bash
# build-payload.sh - build the offline payload consumed by Stage-Debian.ps1
#
# Run as root on Debian/Ubuntu (WSL Debian is fine), with internet:
#   sudo apt install debootstrap xorriso apt-utils curl cpio debian-archive-keyring
#   sudo ./build-payload.sh [outdir]          # default: ./payload
#
# Produces outdir/ with:
#   debian.iso      stock netinst (base system + kernel + grub come from here)
#   vmlinuz initrd.gz   hd-media installer (finds debian.iso on a disk partition)
#   repo/           flat apt repo: chromium, cage, NetworkManager, firmware + closure
#   EFI/ boot/grub/ .disk/   UEFI boot files taken from the ISO
#   packages.txt MANIFEST
set -euo pipefail

OUT=$(realpath -m "${1:-$PWD/payload}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
DL=${DL:-https://deb.debian.org/debian}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
SECURITY=${SECURITY:-http://security.debian.org/debian-security}
CDIMG=${CDIMG:-https://cdimage.debian.org/debian-cd/current/amd64/iso-cd}

# What ends up installed on top of the netinst base. GUI = chromium inside cage (kiosk-style Wayland compositor).
PKGS=${PKGS:-"chromium chromium-sandbox cage wlr-randr network-manager wpasupplicant wireless-regdb iw libpam-systemd dbus-user-session systemd-timesyncd fonts-liberation fonts-dejavu-core libgl1-mesa-dri libegl1 ca-certificates efibootmgr locales libssl3t64 unattended-upgrades libicu76 dracut cryptsetup-bin systemd-cryptsetup tpm2-tools libtss2-tcti-device0t64 systemd-ukify systemd-boot-efi openssl"}
# Firmware (non-free-firmware). Missing names are skipped with a warning.
FW=${FW:-"firmware-iwlwifi firmware-realtek firmware-atheros firmware-brcm80211 firmware-mediatek firmware-misc-nonfree firmware-amd-graphics"}

die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing '$1' (apt install $2)"; }

[ "$(id -u)" = 0 ] || die "run as root (sudo)"

# PLang itself, made by build-plang.sh
PLANG_TAR=${PLANG_TAR:-$HERE/plang-linux-x64.tar.gz}
[ -f "$PLANG_TAR" ] || die "missing $PLANG_TAR (build-plang.sh makes it; or set PLANG_TAR=)"

# Debian's archive keys, from this repo and pinned: the build machine's own may be too old (Ubuntu 22.04's are).
KEYRING="$HERE/keys/debian-archive-keyring.gpg"
echo "506b815cbb32d9b6066b4a2aa524071e071761e7e7f68c3ac74f3061ba852017  $KEYRING" | sha256sum -c --quiet - \
  || die "keyring hash mismatch: $KEYRING"
need debootstrap debootstrap; need xorriso xorriso; need apt-ftparchive apt-utils
need curl curl; need cpio cpio; need sha256sum coreutils

WORK=$(mktemp -d /var/tmp/linstage.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

echo "== netinst ISO"
curl -fsSL "$CDIMG/SHA256SUMS" -o iso.SHA256SUMS
ISO=$(awk '{print $2}' iso.SHA256SUMS | grep -E '^debian-[0-9][0-9.]*-amd64-netinst\.iso$' | head -n1 || true)
[ -n "$ISO" ] || die "no netinst ISO listed in $CDIMG/SHA256SUMS"
curl -fL --progress-bar -o "$ISO" "$CDIMG/$ISO"
grep " $ISO\$" iso.SHA256SUMS | sha256sum -c - || die "ISO checksum mismatch"

xorriso -osirrox on -indev "$ISO" -extract /.disk/info info.txt >/dev/null 2>&1 || die "cannot read /.disk/info from ISO"
SUITE=$(sed -n 's/.*"\([A-Za-z]*\)".*/\1/p' info.txt | head -n1 | tr 'A-Z' 'a-z')
[ -n "$SUITE" ] || die "cannot determine suite from: $(cat info.txt)"
echo "   $ISO  (suite: $SUITE)"

echo "== hd-media kernel + initrd"
BASE="$DL/dists/$SUITE/main/installer-amd64/current/images"
curl -fsSL "$BASE/SHA256SUMS" -o hd.SHA256SUMS
for f in vmlinuz initrd.gz; do
  curl -fL --progress-bar -o "$f" "$BASE/hd-media/$f"
  want=$(awk -v n="./hd-media/$f" '$2==n {print $1}' hd.SHA256SUMS)
  [ -n "$want" ] || die "no checksum for hd-media/$f"
  echo "$want  $f" | sha256sum -c - || die "$f checksum mismatch"
done

# The installer kernel must match the kernel modules (udebs) on the ISO, or the installer fails late
# with "no kernel modules found". Compare ABIs.
ISO_ABI=$(xorriso -indev "$ISO" -find /pool -name 'ext4-modules-*-di_*' 2>/dev/null \
          | grep -oE 'ext4-modules-[^/_]+-di_' | head -n1 || true)
ISO_ABI=${ISO_ABI#ext4-modules-}; ISO_ABI=${ISO_ABI%-di_}   # e.g. 6.12.117+deb13-amd64
INITRD_ABI=$(zcat initrd.gz | cpio -t 2>/dev/null | grep -oE 'lib/modules/[^/]+' | head -n1 | cut -d/ -f3 || true)
if [ -n "$ISO_ABI" ] && [ -n "$INITRD_ABI" ]; then
  [ "$ISO_ABI" = "$INITRD_ABI" ] || die "kernel ABI mismatch: ISO=$ISO_ABI hd-media=$INITRD_ABI (mirror and ISO out of sync; retry later or pin versions)"
  echo "   kernel ABI $ISO_ABI matches"
else
  echo "   WARNING: could not compare kernel ABI (iso='$ISO_ABI' initrd='$INITRD_ABI')"
fi

echo "== UEFI boot files from ISO"
mkdir -p "$OUT"
rm -rf "$OUT/EFI" "$OUT/boot" "$OUT/.disk"
xorriso -osirrox on -indev "$ISO" \
  -extract /EFI "$OUT/EFI" -extract /boot/grub "$OUT/boot/grub" -extract /.disk "$OUT/.disk" >/dev/null 2>&1 \
  || die "xorriso extract failed"
chmod -R u+rwX "$OUT"
rm -f "$OUT/boot/grub/efi.img"
if [ ! -f "$OUT/EFI/boot/bootx64.efi" ]; then
  need mcopy mtools
  xorriso -osirrox on -indev "$ISO" -extract /boot/grub/efi.img efi.img >/dev/null 2>&1 || die "no EFI files in ISO"
  mkdir -p "$OUT/EFI"; mcopy -s -i efi.img ::EFI/* "$OUT/EFI/"
fi
[ -f "$OUT/EFI/boot/bootx64.efi" ] || die "EFI/boot/bootx64.efi missing"

echo "== offline repo (this is the slow part)"
CH="$WORK/chroot"
debootstrap --keyring="$KEYRING" --variant=minbase --arch=amd64 "$SUITE" "$CH" "$MIRROR"
cat > "$CH/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main non-free-firmware
deb $MIRROR $SUITE-updates main non-free-firmware
deb $SECURITY $SUITE-security main non-free-firmware
EOF
rm -f "$CH"/etc/apt/sources.list.d/* 2>/dev/null || true
chroot "$CH" apt-get update

FW_OK=""
for p in $FW; do
  if chroot "$CH" apt-cache show "$p" >/dev/null 2>&1; then FW_OK="$FW_OK $p"; else echo "   skip (not in $SUITE): $p"; fi
done
ALL="$PKGS$FW_OK"

chroot "$CH" apt-get install -y --no-install-recommends --download-only $ALL
# for the VM test: packages put in the repo but not in packages.txt, so no real install gets them
if [ -n "${REPO_EXTRA:-}" ]; then chroot "$CH" apt-get install -y --no-install-recommends --download-only $ALL $REPO_EXTRA; fi
# Also fetch current versions of everything already in the base, so apt can upgrade
# a base library on the target if a newer chromium needs it.
chroot "$CH" sh -c 'dpkg-query -W -f="\${binary:Package}\n" | xargs apt-get install -y --no-install-recommends --reinstall --download-only'

rm -rf "$OUT/repo"; mkdir -p "$OUT/repo"
cp "$CH"/var/cache/apt/archives/*.deb "$OUT/repo/"
# one version of each package: the base's older copy of one that was also upgraded is only weight
declare -A newest
for f in "$OUT"/repo/*.deb; do
  name=$(dpkg-deb -f "$f" Package) version=$(dpkg-deb -f "$f" Version)
  old=${newest[$name]:-}
  if [ -z "$old" ]; then newest[$name]=$f
  elif dpkg --compare-versions "$version" gt "$(dpkg-deb -f "$old" Version)"; then rm "$old"; newest[$name]=$f
  else rm "$f"; fi
done
( cd "$OUT/repo"
  apt-ftparchive packages . > Packages
  gzip -9kf Packages
  apt-ftparchive release . > ../Release.tmp && mv ../Release.tmp Release )
find "$OUT/repo" -type f -size +4000M | grep . && die "file >4GB in repo (FAT32 limit)" || true

rm -rf "$OUT/desktop" "$OUT/crypt" "$OUT/harden"; cp -r "$HERE/desktop" "$OUT/desktop"; cp -r "$HERE/crypt" "$OUT/crypt"
# the hardening lists (harden/README.md): what the installed system must not have, the same for every edition
mkdir -p "$OUT/harden"; cp "$HERE/harden/remove-packages.txt" "$HERE/harden/strip-setuid.txt" "$OUT/harden/"
cp "$PLANG_TAR" "$OUT/plang.tar.gz"
cp "$WORK/$ISO" "$OUT/debian.iso"
cp "$WORK/vmlinuz" "$WORK/initrd.gz" "$OUT/"
echo "$ALL" | xargs > "$OUT/packages.txt"
cat > "$OUT/MANIFEST" <<EOF
suite=$SUITE
iso=$ISO
built=$(date -u +%FT%TZ)
EOF

echo
echo "Payload ready: $OUT  ($(du -sh "$OUT" | cut -f1))"
echo "Copy it to Windows (e.g. cp -r to /mnt/c/...), then run Stage-Debian.ps1 -Payload <that folder>"
