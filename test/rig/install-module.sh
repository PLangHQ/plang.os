# runs IN the test guest (served over http from the box): install the PlangOS dracut module as late.sh will, name the
# root as a Debian installation does (by the file system's UUID), rebuild the initramfs and the menu.
#   guest:  curl -fsS http://10.0.2.2:8765/install-module.sh | sh      (host side: python3 -m http.server 8765 -d <dir>)
set -e
H=http://10.0.2.2:8765
M=/usr/lib/dracut/modules.d/90plangos
mkdir -p $M /etc/dracut.conf.d
for f in module-setup.sh plangos-boot.sh plangos-boot.service; do curl -fsS -o $M/$f $H/$f; done
curl -fsS -o /etc/dracut.conf.d/plangos.conf $H/plangos-dracut.conf
chmod 755 $M/*.sh
fsuuid=$(blkid -s UUID -o value "$(findmnt -no SOURCE /)")
sed -i "s|^PARTUUID=[^ \t]*\([ \t]*/[ \t]\)|UUID=$fsuuid\1|" /etc/fstab
printf 'GRUB_DISABLE_LINUX_UUID=false\nGRUB_DISABLE_LINUX_PARTUUID=true\n' > /etc/default/grub.d/99-test.cfg
puid=$(blkid -s PARTUUID -o value "$(findmnt -no SOURCE /)")
sed -i '/^GRUB_CMDLINE_LINUX=/d' /etc/default/grub
echo "GRUB_CMDLINE_LINUX=\"console=ttyS0 panic=10 rd.shell=0 rd.emergency=reboot rd.luks=0 plangos.crypt=$puid rootflags=x-systemd.device-timeout=0\"" >> /etc/default/grub
# /boot on a partition of its own that stays unencrypted, as on PlangOS (the cloud image keeps /boot in the root, which
# GRUB could not read once the root is encrypted). Here it takes the place of the image's ESP (vfat, 124 MB).
if ! findmnt -n /boot >/dev/null; then
    esp=$(findmnt -no SOURCE /boot/efi)
    rm -rf /root/bootcopy; mkdir -p /root/bootcopy /mnt/espnew
    cp -rL /boot/. /root/bootcopy/ 2>/dev/null || true
    umount /boot/efi
    mount "$esp" /mnt/espnew
    cp -rL --no-preserve=all /root/bootcopy/. /mnt/espnew/ 2>/dev/null || true
    umount /mnt/espnew
    espuuid=$(blkid -s UUID -o value "$esp")
    sed -i '\|/boot/efi|d' /etc/fstab
    echo "UUID=$espuuid /boot vfat defaults 0 2" >> /etc/fstab
    mount "$esp" /boot
    systemctl daemon-reload
    grub-install --target=i386-pc --boot-directory=/boot "$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" | head -n 1 | sed 's|^|/dev/|')"
fi
dracut --force --kver "$(uname -r)"
update-grub
grep -m1 -o 'root=[^ ]* ' /boot/grub/grub.cfg
ls -lh /boot/initrd.img-*
