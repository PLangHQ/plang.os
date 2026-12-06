# runs IN the UEFI test guest (after uki-try.sh): does the chip unlock a volume only for the UKI signed with our key?
#   guest:  curl -fsS http://10.0.2.2:8765/uki-tamper.sh | sh -s <step>
#   1: build a good image (its signature also covers the running system, so the test can unseal without an initrd), enrol a
#      test volume against our key, make a tampered copy; the good image boots first      -> reboot
#   2: booted from the good image: the unlock must work; the tampered image goes first   -> reboot
#   3: booted from the tampered image: the unlock must be refused; the good image goes first
set -u
K=/etc/plangos/keys
V=/root/vol.img
ESPL=/boot/efi/EFI/Linux
ids() { efibootmgr | sed -n "s/^Boot\([0-9A-F]\{4\}\)\* $1\b.*/\1/p"; }
first() {   # first <label>: make that firmware entry the first one
    n=$(ids "$1" | head -n 1)
    rest=$(efibootmgr | sed -n 's/^BootOrder: //p' | tr ',' '\n' | grep -v "^$n$" | paste -sd,)
    efibootmgr -q -o "$n,$rest"
}
newentry() {  # newentry <label> <file>
    for n in $(ids "$1"); do efibootmgr -q -B -b $n; done
    disk=$(lsblk -no PKNAME "$(findmnt -no SOURCE /boot/efi)" | head -n 1)
    part=$(cat /sys/class/block/$(basename "$(findmnt -no SOURCE /boot/efi)")/partition)
    efibootmgr -q -c -d /dev/$disk -p $part -L "$1" -l "\\EFI\\Linux\\$2"
}
case "${1:-}" in
1)
    export DEBIAN_FRONTEND=noninteractive; apt-get install -y -qq --no-install-recommends binutils >/dev/null 2>&1
    ver=$(uname -r)
    rm -f $ESPL/tampered.efi $ESPL/plangos-prev.efi $ESPL/plangos.efi.new /boot/efi/EFI/Linux/st*   # the ESP is 124 MB
    dracut --force --hostonly /tmp/initrd.img "$ver"
    ukify build --linux /boot/vmlinuz-$ver --initrd /tmp/initrd.img --cmdline "$(cat /proc/cmdline)" \
        --pcr-private-key $K/pcr.key --pcr-public-key $K/pcr.pub \
        --phases enter-initrd:leave-initrd:sysinit:ready --output $ESPL/plangos.efi
    install -m 600 /dev/null /tmp/key; echo secret > /tmp/key
    rm -f $V; truncate -s 64M $V
    cryptsetup luksFormat -q --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file /tmp/key $V
    systemd-cryptenroll --unlock-key-file=/tmp/key --tpm2-device=auto --tpm2-pcrs=7 --tpm2-public-key=$K/pcr.pub --tpm2-public-key-pcrs=11 $V
    # the tampered copy: the same image with one byte of the initrd changed
    cp $ESPL/plangos.efi $ESPL/tampered.efi
    objcopy --dump-section .initrd=/tmp/initrd.sec $ESPL/tampered.efi
    printf 'X' | dd of=/tmp/initrd.sec bs=1 seek=100 conv=notrunc 2>/dev/null
    objcopy --update-section .initrd=/tmp/initrd.sec $ESPL/tampered.efi
    cmp -s $ESPL/plangos.efi $ESPL/tampered.efi && echo "RESULT tampered copy is identical (BAD)"
    newentry PlangOSGood plangos.efi; newentry PlangOSTampered tampered.efi
    first PlangOSGood
    echo "RESULT step1 done"
    ;;
2)
    systemd-cryptsetup attach vol1 $V - tpm2-device=auto,headless=1 </dev/null && echo "RESULT good-unlock: yes" || echo "RESULT good-unlock: NO"
    systemd-cryptsetup detach vol1 || true
    first PlangOSTampered
    echo "RESULT step2 done"
    ;;
4)
    # the tampered copy by the command line (a harmless change of the same length, so the machine still starts): another
    # image that the signature does not cover. (A changed byte in the initrd only made the kernel panic: nothing was asked.)
    export DEBIAN_FRONTEND=noninteractive; command -v objcopy >/dev/null || apt-get install -y -qq --no-install-recommends binutils >/dev/null 2>&1
    rm -f $ESPL/tampered.efi; cp $ESPL/plangos.efi $ESPL/tampered.efi
    objcopy --dump-section .cmdline=/tmp/cmd.sec $ESPL/tampered.efi
    sed -i 's/consoleblank=0/consoleblank=1/' /tmp/cmd.sec
    objcopy --update-section .cmdline=/tmp/cmd.sec $ESPL/tampered.efi
    cmp -s $ESPL/plangos.efi $ESPL/tampered.efi && echo "RESULT tampered copy is identical (BAD)"
    newentry PlangOSGood plangos.efi; newentry PlangOSTampered tampered.efi
    first PlangOSTampered
    echo "RESULT step4 done"
    ;;
7)
    # enrol again, now also bound to PCR 12 (the command line that was really used, measured by the stub whether it is the
    # image's own or one from the loader)
    install -m 600 /dev/null /tmp/key; echo secret > /tmp/key
    systemd-cryptenroll --unlock-key-file=/tmp/key --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7+12 \
        --tpm2-public-key=$K/pcr.pub --tpm2-public-key-pcrs=11 $V
    systemd-cryptsetup attach vol7 $V - tpm2-device=auto,headless=1 </dev/null && echo "RESULT pcr12-good-unlock: yes" || echo "RESULT pcr12-good-unlock: NO"
    systemd-cryptsetup detach vol7 || true
    first PlangOSOpts
    echo "RESULT step7 done"
    ;;
5)
    # the GOOD image started with extra arguments from the loader (what GRUB's chainloader line can pass): does the stub
    # let them replace the command line, and does the chip still unlock?
    for n in $(ids PlangOSOpts); do efibootmgr -q -B -b $n; done
    disk=$(lsblk -no PKNAME "$(findmnt -no SOURCE /boot/efi)" | head -n 1)
    part=$(cat /sys/class/block/$(basename "$(findmnt -no SOURCE /boot/efi)")/partition)
    efibootmgr -q -c -d /dev/$disk -p $part -L PlangOSOpts -l '\EFI\Linux\plangos.efi' -u "$(cat /proc/cmdline | sed 's/consoleblank=[0-9]/consoleblank=7/') loaderarg=1"
    first PlangOSOpts
    echo "RESULT step5 done"
    ;;
6)
    echo "RESULT cmdline now: $(grep -o 'consoleblank=[0-9]' /proc/cmdline) $(grep -o 'loaderarg=1' /proc/cmdline)"
    systemd-cryptsetup attach vol3 $V - tpm2-device=auto,headless=1 </dev/null && echo "RESULT opts-unlock: YES" || echo "RESULT opts-unlock: refused"
    systemd-cryptsetup detach vol3 || true
    first PlangOSGood
    echo "RESULT step6 done"
    ;;
3)
    systemd-cryptsetup attach vol2 $V - tpm2-device=auto,headless=1 </dev/null && echo "RESULT tampered-unlock: YES (BAD)" || echo "RESULT tampered-unlock: refused"
    systemd-cryptsetup detach vol2 || true
    first PlangOSGood
    echo "RESULT step3 done"
    ;;
esac
