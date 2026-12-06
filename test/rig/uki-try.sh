# runs IN the UEFI test guest: make a signing key, build and sign a UKI (kernel + initrd + command line), put it on the ESP
# and make it the first firmware boot entry.   guest:  curl -fsS http://10.0.2.2:8765/uki-try.sh | sh
set -e
K=/etc/plangos/keys; mkdir -p $K; chmod 700 /etc/plangos $K
[ -f $K/pcr.key ] || { openssl genrsa -out $K/pcr.key 2048 2>/dev/null; openssl rsa -in $K/pcr.key -pubout -out $K/pcr.pub 2>/dev/null; chmod 600 $K/pcr.key; }
ver=$(uname -r)
cmdline=$(sed 's/^BOOT_IMAGE=[^ ]* //' /proc/cmdline)
[ -f /etc/kernel/cmdline ] && cmdline=$(cat /etc/kernel/cmdline)
dracut --force --no-hostonly /tmp/initrd.img "$ver"
mkdir -p /boot/efi/EFI/Linux
ukify build --linux /boot/vmlinuz-$ver --initrd /tmp/initrd.img --cmdline "$cmdline" \
    --pcr-private-key $K/pcr.key --pcr-public-key $K/pcr.pub --phases 'enter-initrd' \
    --output /boot/efi/EFI/Linux/plangos.efi
ls -l /boot/efi/EFI/Linux/plangos.efi
disk=$(lsblk -no PKNAME "$(findmnt -no SOURCE /boot/efi)" | head -n 1)
part=$(cat /sys/class/block/$(basename "$(findmnt -no SOURCE /boot/efi)")/partition)
for n in $(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\* PlangOS UKI.*/\1/p'); do efibootmgr -q -B -b $n; done
efibootmgr -q -c -d /dev/$disk -p $part -L 'PlangOS UKI' -l '\EFI\Linux\plangos.efi'
efibootmgr
