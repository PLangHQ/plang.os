#!/bin/bash
# dracut module "plangos": installed as /usr/lib/dracut/modules.d/90plangos

check() { return 0; }

depends() { echo "systemd tpm2-tss dm"; }

installkernel() {
    instmods dm_crypt efivarfs
    instmods '=crypto'
}

install() {
    inst_multiple sh cryptsetup efibootmgr e2fsck resize2fs blockdev dmesg tr head sed seq grep cat sleep stty \
        mount mountpoint modprobe reboot rm
    inst_multiple /usr/lib/systemd/systemd-cryptsetup /usr/bin/systemd-cryptenroll
    inst_libdir_file "cryptsetup/libcryptsetup-token-systemd-tpm2.so"
    inst_script "$moddir/plangos-boot.sh" /usr/bin/plangos-boot
    inst_simple "$moddir/plangos-boot.service" "$systemdsystemunitdir/plangos-boot.service"
    $SYSTEMCTL -q --root "$initdir" add-wants initrd.target plangos-boot.service
}
