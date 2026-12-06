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
dracut --force --kver "$(uname -r)"
update-grub
grep -m1 -o 'root=[^ ]* ' /boot/grub/grub.cfg
ls -lh /boot/initrd.img-*
