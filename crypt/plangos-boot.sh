#!/bin/sh
# plangOS, early in the startup, before the root file system is touched (inside the initramfs).
#   plangos.windows              restart into Windows
#   plangos.crypt=<PARTUUID>     that partition is the root: encrypt it at the first start, unlock it at every start
# The recovery key is made and shown BEFORE anything is encrypted and is the disk's first key: no temporary key is ever
# stored, and an encryption cut off by a power failure goes on with the key on the person's paper.

NAME=cryptroot
KEY=/run/plangos-key
umask 077

arg() {
    for a in $(cat /proc/cmdline); do
        case "$a" in "$1="*) echo "${a#*=}"; return ;; esac
    done
}
say() { printf '%s\n' "$*"; }
title() { printf '\033[2J\033[H\n  plangOS - %s\n\n' "$*"; }
die() { say; say "  $*"; say '  The machine restarts in 60 seconds.'; rm -f $KEY; sleep 60; reboot -f; exit 1; }
# keys pressed while something was running must not answer the next question
flush() { stty -icanon min 0 time 1; cat >/dev/null; stty icanon min 1 time 0; }
ask() { flush; printf '%s' "$1"; IFS= read -r answer; }
ask_hidden() { flush; stty -echo; printf '%s' "$1"; IFS= read -r answer; stty echo; say; }
digits() { printf '%s' "$1" | tr -cd 0-9; }

to_windows() {
    modprobe efivarfs 2>/dev/null
    mountpoint -q /sys/firmware/efi/efivars || mount -t efivarfs efivarfs /sys/firmware/efi/efivars \
        || say "plangOS: cannot reach the firmware's variables"
    list=$(efibootmgr 2>&1)
    n=$(echo "$list" | while read -r entry name; do
        case "$name" in "Windows Boot Manager"*) entry=${entry#Boot}; echo "${entry%\*}"; break ;; esac
    done)
    if [ -z "$n" ]; then
        say 'plangOS: the firmware lists no Windows Boot Manager:'
        say "$list"
    elif efibootmgr -q -n "$n"; then
        reboot -f
    else
        say "plangOS: the firmware did not take Windows (entry $n) as its next boot"
    fi
    say 'plangOS: could not start Windows; starting Linux in 15 s'
    sleep 15
}

# the recovery key: 32 digits in 8 groups; digits are in the same place on every keyboard
new_recovery_key() {
    key=$(tr -cd 0-9 </dev/urandom 2>/dev/null | head -c 32)
    [ "${#key}" = 32 ] || die 'Could not make a recovery key.'
    printf '%s' "$key" >$KEY
    shown=$(printf '%s' "$key" | sed 's/..../& /g; s/ $//')
    last=${shown##* }
    while :; do
        title 'your recovery key'
        say '  The disk is about to be encrypted. Write this key down and keep it somewhere safe,'
        say '  away from this machine. Without it the data cannot be recovered if the security chip'
        say '  stops unlocking the disk. It is not stored anywhere and is not shown again.'
        say
        say "        $shown"
        say
        ask '  Type the LAST group of four digits to show you have it: '
        [ "$(digits "$answer")" = "$last" ] && return
        say '  Not the same. Here is the key again.'; sleep 3
    done
}

# CHOICE_PIN: empty = the security chip alone. CHOSEN: asked already (before a long encryption, so nothing is left
# to answer afterwards)
CHOSEN=
choose_unlock() {
    [ -z "$CHOSEN" ] || return 0
    CHOICE_PIN=
    while :; do
        title 'how should the disk be unlocked at startup?'
        say '    1  By itself. The security chip unlocks the disk: nothing to type.'
        say '    2  With a PIN. The security chip unlocks the disk only after you type your PIN.'
        say
        ask '  1 or 2: '
        case "$answer" in
            1) CHOSEN=1; return ;;
            2) ;;
            *) continue ;;
        esac
        ask_hidden '  New PIN (6 to 20 digits): '; first=$answer
        case "$first" in *[!0-9]*) say '  Digits only.'; sleep 3; continue ;; esac
        if [ "${#first}" -lt 6 ] || [ "${#first}" -gt 20 ]; then say '  6 to 20 digits.'; sleep 3; continue; fi
        ask_hidden '  The same PIN again: '
        [ "$answer" = "$first" ] || { say '  Not the same.'; sleep 3; continue; }
        CHOICE_PIN=$first
        CHOSEN=1
        return
    done
}

# lets the security chip unlock the disk from now on; $KEY holds the recovery key
enroll() {
    choose_unlock
    # booted from a UKI the machine signed itself (a public key in /run/systemd): the chip also demands that signature
    # (PCR 11), so a changed kernel, initrd or command line gets no unlock. Otherwise only the Secure Boot state (PCR 7).
    # PCR 12 too: the command line really used. A loader (GRUB) can pass arguments that REPLACE the image's own command line
    # (rig test: consoleblank=7 loaderarg=1 got an unlock); with PCR 12 bound that boot is refused.
    # PCR 7 (the Secure Boot state) is NOT used then: the signature already pins the image, and a firmware update or a changed
    # Secure Boot setting would make the chip refuse on a healthy machine (a disk password at the start of the working day).
    # PCR 12 is all zeros while the image uses its own command line, so a legitimate change of it needs no new set-up.
    signed=; pcrs=7
    if [ -s /run/systemd/tpm2-pcr-public-key.pem ]; then
        # only when PCR 12 is all zeros, i.e. the image used its own command line. Started with one from the loader (rig
        # test), PCR 12 is not zero: binding to it would lock out the normal start. Leave the set-up as it is then.
        pcr12=$(cat /sys/class/tpm/tpm0/pcr-sha256/12 2>/dev/null)
        if [ -z "$pcr12" ] || [ -n "$(echo "$pcr12" | tr -d 0)" ]; then
            say; say '  This start used a command line that is not the system image'"'"'s own: the security chip is left as it was.'; sleep 5
            return 0
        fi
        signed="--tpm2-public-key=/run/systemd/tpm2-pcr-public-key.pem --tpm2-public-key-pcrs=11"; pcrs=12
    fi
    if [ -n "$CHOICE_PIN" ]; then
        NEWPIN=$CHOICE_PIN systemd-cryptenroll --unlock-key-file=$KEY --wipe-slot=tpm2 \
            --tpm2-device=auto --tpm2-pcrs=$pcrs $signed --tpm2-with-pin=yes "$dev"
    else
        systemd-cryptenroll --unlock-key-file=$KEY --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=$pcrs $signed "$dev"
    fi || { say; say '  The security chip could not be set up: the recovery key will be asked at each start.'; sleep 20; }
}

encrypt() {
    if [ ! -e /dev/tpmrm0 ]; then
        title 'this machine has no security chip (TPM)'
        say '  The disk is NOT encrypted. Starting plangOS.'
        sleep 5   # not waiting for a key: this is shown at every start of such a machine
        return
    fi
    new_recovery_key
    choose_unlock
    enroll_later=1
    title 'encrypting the disk'
    say '  This can take a while. If the machine loses power, start it again and type the recovery key.'
    say
    e2fsck -f -p "$dev"; [ $? -le 1 ] || die 'The file system has errors: not encrypting it.'
    # room for the encryption header at the end of the partition
    size_k=$(( $(blockdev --getsize64 "$dev") / 1024 - 32768 ))
    resize2fs "$dev" "${size_k}K" || die 'The file system could not be made smaller.'
    # no --batch-mode (it silences the progress); no terminal input, so it does not ask "are you sure"
    cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32M --key-file $KEY \
        --progress-frequency 5 "$dev" </dev/null || die 'Encrypting failed.'
}

recovery_key_unlock() {
    while :; do
        say
        ask '  Recovery key (the 32 digits; spaces do not matter): '
        printf '%s' "$(digits "$answer")" >$KEY
        cryptsetup open --key-file $KEY "$dev" $NAME && return
        say '  That is not the key.'
    done
}

# with the security chip, if it is set up for it; 0 when the disk is open
chip_unlock() {
    token=$(cryptsetup token export --token-id 0 "$dev" 2>/dev/null) || return 1
    case "$token" in *'"systemd-tpm2"'*) ;; *) return 1 ;; esac
    case "$token" in
        *'"tpm2-pin":true'*)
            for try in 1 2 3; do
                title 'unlock the disk'
                ask_hidden '  PIN (empty: use the recovery key instead): '
                [ -n "$answer" ] || return 1
                PIN=$answer /usr/lib/systemd/systemd-cryptsetup attach $NAME "$dev" - tpm2-device=auto,headless=1 && return 0
                say '  Not unlocked.'; sleep 3
            done
            return 1 ;;
        *) /usr/lib/systemd/systemd-cryptsetup attach $NAME "$dev" - tpm2-device=auto,headless=1 ;;
    esac
}

if grep -qw plangos.windows /proc/cmdline; then to_windows; fi

uuid=$(arg plangos.crypt | tr 'A-F' 'a-f')
[ -n "$uuid" ] || exit 0
[ -e /dev/mapper/$NAME ] && exit 0
dev=/dev/disk/by-partuuid/$uuid
for i in $(seq 1 120); do [ -e "$dev" ] && break; sleep 0.5; done
[ -e "$dev" ] || die "The system's partition was not found."
# a machine with a TPM says so in its ACPI tables: its device is waited for (30 s at most). One without is not waited
# for: this runs at every start of it.
if [ -e /sys/firmware/acpi/tables/TPM2 ]; then
    for i in $(seq 1 60); do [ -e /dev/tpmrm0 ] && break; sleep 0.5; done
fi
dmesg -n 1
enroll_later=

if ! cryptsetup isLuks "$dev"; then
    encrypt
    cryptsetup isLuks "$dev" || exit 0   # left unencrypted (no security chip)
fi

if cryptsetup luksDump "$dev" | grep -q 'online-reencrypt'; then
    title 'finishing the encryption of the disk'
    [ -s $KEY ] || say '  It was cut off. The recovery key is needed to go on.'
    # after a power cut the last step may be half written: "Device requires reencryption recovery. Run repair first."
    # (repair needs the key too, so a wrong key is found out here)
    key_ok() {
        out=$(cryptsetup open --test-passphrase --key-file $KEY "$dev" 2>&1 </dev/null) && return 0
        case "$out" in *"repair first"*) cryptsetup repair --key-file $KEY "$dev" </dev/null && return 0 ;; esac
        return 1
    }
    until [ -s $KEY ] && key_ok; do
        ask '  Recovery key (the 32 digits): '
        printf '%s' "$(digits "$answer")" >$KEY
    done
    # (the test of the key can pass while the recovery is still needed: so the repair is also done when the resume asks)
    cryptsetup reencrypt --resume-only --key-file $KEY --progress-frequency 5 "$dev" </dev/null || {
        cryptsetup repair --key-file $KEY "$dev" </dev/null
        cryptsetup reencrypt --resume-only --key-file $KEY --progress-frequency 5 "$dev" </dev/null
    } || die 'Encrypting failed.'
    enroll_later=1
fi

if [ -n "$enroll_later" ]; then
    cryptsetup open --key-file $KEY "$dev" $NAME || die 'The encrypted disk could not be opened.'
    e2fsck -f -p /dev/mapper/$NAME; resize2fs /dev/mapper/$NAME
    enroll
elif ! chip_unlock; then
    title 'unlock the disk'
    say '  The security chip did not unlock the disk. (This happens after changes to the machine or its startup.)'
    previous=$(cryptsetup token export --token-id 0 "$dev" 2>/dev/null)
    recovery_key_unlock
    if [ -s /run/systemd/tpm2-pcr-public-key.pem ]; then
        # the signed image started and the key was typed: set the chip up again at once, with no question, so this is not
        # asked next time. (A chip that was set up with a PIN needs a PIN again: it is kept nowhere.)
        case "$previous" in *'"tpm2-pin":true'*) ;; *) CHOSEN=1; CHOICE_PIN= ;; esac
        enroll
    else
        ask '  Set up the security chip again, so this is not asked next time? (y/N): '
        case "$answer" in y|Y) enroll ;; esac
    fi
fi
rm -f $KEY
title 'starting'
exit 0
