# runs IN the UEFI test guest (served over http from the box by uefi-prepare.sh): make the guest start the way PlangOS does:
# a bigger ESP (the image's own is 124 MB, two 55 MB images need more), the PlangOS dracut module, plangos-uki, the signed
# image as the first firmware boot entry. GRUB is not used.
#   guest:  curl -fsS http://10.0.2.2:8765/uefi-install.sh | sh
set -e
H=http://10.0.2.2:8765
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends systemd-ukify systemd-boot-efi dracut cryptsetup-bin systemd-cryptsetup \
    tpm2-tools libtss2-tcti-device0t64 efibootmgr openssl binutils curl dosfstools gdisk
echo "STEP packages done"

# a 512 MB ESP from the free space after the last partition (the disk was grown by the rig)
disk=/dev/$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" | head -n 1)
oldesp=$(findmnt -no SOURCE /boot/efi)
sgdisk -e "$disk" >/dev/null
sgdisk -n 16:0:+512M -t 16:EF00 -c 16:ESP "$disk" >/dev/null
partx -a "$disk" 2>/dev/null || true   # (the kernel may have added it already)
udevadm settle
newesp=${disk}16
mkfs.vfat -F 32 -n PLANGESP "$newesp" >/dev/null
umount /boot/efi
mount "$newesp" /boot/efi
espuuid=$(blkid -s UUID -o value "$newesp")
sed -i '\|/boot/efi|d' /etc/fstab
echo "UUID=$espuuid /boot/efi vfat umask=0077 0 2" >> /etc/fstab
# the root by the file system's own id (its PARTUUID is gone once the partition is encrypted)
fsuuid=$(blkid -s UUID -o value "$(findmnt -no SOURCE /)")
sed -i "s|^PARTUUID=[^ \t]*\([ \t]*/[ \t]\)|UUID=$fsuuid\1|" /etc/fstab
systemctl daemon-reload
echo "STEP esp done: $newesp ($oldesp left alone)"

# the module, as the installer's late.sh puts it
M=/usr/lib/dracut/modules.d/90plangos
mkdir -p $M /etc/dracut.conf.d
for f in module-setup.sh plangos-boot.sh plangos-boot.service; do curl -fsS -o $M/$f $H/$f; done
curl -fsS -o /etc/dracut.conf.d/plangos.conf $H/plangos-dracut.conf
chmod 755 $M/*.sh
curl -fsS -o /usr/local/sbin/plangos-uki $H/plangos-uki; chmod 755 /usr/local/sbin/plangos-uki

# the root's own kernel arguments: what plangos-uki reads from GRUB_CMDLINE_LINUX
puid=$(blkid -s PARTUUID -o value "$(findmnt -no SOURCE /)")
sed -i '/^GRUB_CMDLINE_LINUX=/d' /etc/default/grub
echo "GRUB_CMDLINE_LINUX=\"console=ttyS0 panic=10 rd.shell=0 rd.emergency=reboot rd.luks=0 plangos.crypt=$puid rootflags=x-systemd.device-timeout=0\"" >> /etc/default/grub

/usr/local/sbin/plangos-uki
ls -l /boot/efi/EFI/Linux
echo "STEP uki done"

# the firmware starts the signed image first
for n in $(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\* PlangOS.*/\1/p'); do efibootmgr -q -B -b $n; done
part=$(cat /sys/class/block/$(basename "$newesp")/partition)
efibootmgr -q -c -d "$disk" -p "$part" -L PlangOS -l '\EFI\Linux\plangos.efi'
efibootmgr
echo "STEP boot entry done"
