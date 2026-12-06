#!/bin/bash
# uefi-encrypt-test.sh: the whole disk encryption path with the signed boot image (UKI), as the real system runs it:
# OVMF + swtpm, the firmware starts \EFI\Linux\plangos.efi, GRUB is not used. uefi-prepare.sh first. About 1.5 hours.
#  1 first start (chip alone): recovery key, encryption, enrolment with PCR 12 + signed PCR 11, system up
#  2 next start: the chip unlocks with no question
#  3 plangos-uki again (kernel/initrd "update"), then a changed GRUB_CMDLINE_LINUX: still no question both times
#  4 a command line from the loader: the chip refuses, the recovery key, set up again with no question, next start (good entry) no question
#  5 PIN: choose 2 at the first start; wrong PIN refused, right PIN unlocks, after an updated image still only the PIN
set -uo pipefail
RIG=${RIG:-$HOME/vmrig-uefi}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
con() { python3 -I "$HERE/con.py" "$@"; }
fail=0
check() { if [ "$1" = ok ]; then echo "PASS  $2"; else echo "FAIL  $2"; fail=1; fi; }
# waits <seconds> <regex> [text sent first]: 0 when the regex came
waits() {
    if [ $# -ge 3 ]; then out=$(con "$1" "$2" "$3" 2>&1 | tail -n 3); else out=$(con "$1" "$2" 2>&1 | tail -n 3); fi
    case "$out" in *"[con: timed out]"*) echo "no: $2" >&2; return 1 ;; esac
    return 0
}
stop() { pkill -x qemu-system-x86; for i in $(seq 1 20); do pgrep -x qemu-system-x86 >/dev/null || break; sleep 1; done; pkill -x swtpm; }
step=0
boot() {
    step=$((step+1)); [ -s "$RIG/serial.log" ] && cp "$RIG/serial.log" "$RIG/log-$((step-1)).txt"; : > "$RIG/serial.log"
    (UEFI=1 bash "$HERE/q.sh" "$RIG/debian.raw" >/dev/null 2>&1 &); sleep 8
}
login() { waits 900 'login: *$' || return 1; waits 60 'Password:' root; waits 120 '# *$' x; con 20 'zzz' 'stty cols 200' >/dev/null; }
poweroff_guest() { con 300 'Power down' poweroff >/dev/null; stop; }
# g <command>: run in the guest, print its output lines starting with RES
g() { con "${2:-300}" 'GEND-[0-9]' ": ; $1; echo GEND-\$?" | tr -d '\r' | grep -a '^RES'; }
# a question was asked at this start (the module's text on the console): 0 when there was none
no_question() { ! grep -aqE 'Recovery key \(the 32|PIN \(empty|Set up the security chip again' "$RIG/serial.log"; }
fresh_disk() {
    pkill -x qemu-system-x86; pkill -x swtpm; sleep 1
    cp --sparse=always "$RIG/ready.raw" "$RIG/debian.raw"; rm -rf "$RIG/tpm"; cp -r "$RIG/tpm.ready" "$RIG/tpm"
    cp "$RIG/OVMF_VARS.ready.fd" "$RIG/OVMF_VARS.fd"
}
first_start() {   # first_start <1|2 (the choice)>: up to the login; sets $key
    boot
    waits 900 'to show you have it: ' || check no "recovery key screen shown from the UKI"
    key=$(tr -d '\r' < "$RIG/serial.log" | grep -aoE '([0-9]{4} ){7}[0-9]{4}' | tail -n 1)
    [ -n "$key" ] && check ok "recovery key shown: ${key:0:4} ****" || check no "recovery key shown"
    waits 60 '1 or 2: ' "${key##* }"
    if [ "$1" = 1 ]; then
        waits 60 'encrypting the disk' 1
    else
        waits 60 'New PIN' 2
        waits 60 'again: ' 123456
        waits 60 'encrypting the disk' 123456
    fi
    waits 900 'Progress: +[1-9][0-9]\.' && check ok "progress is shown during the encryption" || check no "progress is shown during the encryption"
}
status() {   # status <label>: root on LUKS, token as enrolled
    r=$(g 'echo "RES root $(findmnt -no SOURCE /) reenc=$(cryptsetup luksDump /dev/vda1 | grep -c online-reencrypt) key=$(ls /run/plangos-key 2>&1 | grep -c "No such")"; echo "RES token $(cryptsetup token export --token-id 0 /dev/vda1 | tr -d " \n" | grep -oE "\"tpm2[-_a-z]*\":(\[[0-9,]*\]|true|false)" | tr "\n" " ")"; echo "RES cmdline $(cat /proc/cmdline)"; echo "RES pem $(ls /run/systemd/tpm2-pcr-public-key.pem 2>&1)"; echo "RES efi $(efibootmgr | grep "^BootOrder")"')
    echo "$r" | cut -c1-400
}

want() { [ -z "${ONLY:-}" ] || case " $ONLY " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }   # ONLY="1 4": just those scenarios (4 needs 1 before it)
want 1 && fresh_disk
want 1 && {
echo "== 1 first start from the UKI, chip alone"
first_start 1
waits 900 'starting|login: *$' && check ok "the module goes on to start the system after the enrolment"
login && check ok "the system comes up after the first start" || check no "the system comes up after the first start"
st=$(status)
echo "$st" | grep -q 'RES root /dev/mapper/cryptroot reenc=0 key=1' && check ok "root is on LUKS (cryptroot), no unfinished encryption, no key file left" || check no "root is on LUKS, no unfinished encryption, no key file left"
echo "$st" | grep -q 'RES pem /run/systemd/tpm2-pcr-public-key.pem' && check ok "booted from the signed UKI (tpm2-pcr-public-key.pem present)" || check no "booted from the signed UKI"
echo "$st" | grep 'RES token' | tr -d '\\' | grep -qE '"tpm2-pcrs":\[12\]' && check ok "token: tpm2-pcrs [12] (no PCR 7)" || check no "token: tpm2-pcrs [12]"
echo "$st" | grep 'RES token' | tr -d '\\' | grep -qE '"tpm2_pubkey_pcrs":\[11\]|"tpm2-pubkey-pcrs":\[11\]' && check ok "token: public key bound to PCR 11 (signed)" || check no "token: public key bound to PCR 11"
echo "$st" | grep 'RES token' | grep -q 'tpm2_pubkey"' && check ok "token holds the public key" || echo "note: no tpm2_pubkey field by that name"
echo "$st" | grep 'RES token' | grep -q 'tpm2-pin' && echo "note: token mentions tpm2-pin: $(echo "$st" | grep -o '"tpm2_pin":[a-z]*')"
poweroff_guest

}
want 2 && {
echo "== 2 next start: the chip unlocks with no question"
boot
login && check ok "chip unlocks, system up" || check no "chip unlocks, system up"
no_question && check ok "no question was asked" || check no "no question was asked"
poweroff_guest

}
want 3 && {
echo "== 3 image updated: plangos-uki again, then a changed own command line"
boot; login
g 'echo "RES uki $(/usr/local/sbin/plangos-uki 2>&1 | tail -n 2 | tr "\n" " ")"; echo "RES esp $(ls /boot/efi/EFI/Linux | tr "\n" " ")"' 1200 | cut -c1-300
poweroff_guest
boot
login && no_question && check ok "after plangos-uki (same command line): chip unlocks, no question" || check no "after plangos-uki (same command line): no question"
poweroff_guest
boot; login
g 'sed -i "s/^\(GRUB_CMDLINE_LINUX=\"[^\"]*\)\"/\1 consoleblank=1\"/" /etc/default/grub; echo "RES grub $(grep ^GRUB_CMDLINE_LINUX= /etc/default/grub)"; echo "RES uki $(/usr/local/sbin/plangos-uki 2>&1 | tail -n 1)"' 1200 | cut -c1-300
poweroff_guest
boot
login && no_question && check ok "after a changed own command line: chip unlocks, no question" || check no "after a changed own command line: no question"
g 'echo "RES blank $(grep -o consoleblank=[0-9] /proc/cmdline)"'
poweroff_guest

}
want R && {
echo "== R refresh: put the current crypt/ into the running guest and rebuild the image (ONLY=\"1 R 4\")"
mkdir -p "$RIG/serve"; cp "$HERE"/../../crypt/* "$RIG/serve/"
pkill -f 'http.server 876[5]'
python3 -I -m http.server 8765 --bind 127.0.0.1 --directory "$RIG/serve" >/dev/null 2>&1 &
web=$!
boot; login
g 'resolvectl dns enp0s2 10.255.255.254; M=/usr/lib/dracut/modules.d/90plangos; H=http://10.0.2.2:8765; for f in module-setup.sh plangos-boot.sh plangos-boot.service; do curl -fsS -o $M/$f $H/$f; done; curl -fsS -o /usr/local/sbin/plangos-uki $H/plangos-uki; chmod 755 $M/*.sh /usr/local/sbin/plangos-uki; echo "RES guard $(grep -c pcr-sha256/12 $M/plangos-boot.sh)"; echo "RES uki $(/usr/local/sbin/plangos-uki 2>&1 | tail -n 1)"' 1500 | cut -c1-300
poweroff_guest
kill $web 2>/dev/null
}
want 4 && {
echo "== 4 a command line from the loader"
boot; login
g 'ids() { efibootmgr | sed -n "s/^Boot\([0-9A-F]\{4\}\)\* $1\b.*/\1/p"; }
   good=$(ids PlangOS | head -n 1)
   for n in $(ids PlangOSOpts); do efibootmgr -q -B -b $n; done
   efibootmgr -q -c -d /dev/vda -p 16 -L PlangOSOpts -l "\\EFI\\Linux\\plangos.efi" -u "$(cat /proc/cmdline) loaderarg=1"
   new=$(ids PlangOSOpts | head -n 1)
   efibootmgr -q -o "$new,$good"; echo "RES order $(efibootmgr | grep ^BootOrder) good=$good opts=$new"' | cut -c1-300
poweroff_guest
boot
waits 900 'Recovery key \(the 32 digits; spaces do not matter\): ' && check ok "loader-supplied command line: the chip refuses, the recovery key is asked" || check no "loader-supplied command line: the chip refuses, the recovery key is asked"
grep -aq 'The security chip did not unlock the disk' "$RIG/serial.log" && echo "console: The security chip did not unlock the disk."
waits 300 'starting|login: *$|Set up the security chip again' "$(printf '%s' "$key" | tr -d ' ')"
grep -aq 'Set up the security chip again' "$RIG/serial.log" && check no "the chip is set up again with no question (a question was asked)" || check ok "the chip is set up again with no question"
login
grep -aq 'not the system image' "$RIG/serial.log" && check ok "the guard message appears: the chip is left as it was" || check no "the guard message appears: the chip is left as it was"
g 'echo "RES loaderarg $(grep -o loaderarg=1 /proc/cmdline) token $(cryptsetup token export --token-id 0 /dev/vda1 | tr -d " \n" | cut -c1-200)"' | cut -c1-300
g 'ids() { efibootmgr | sed -n "s/^Boot\([0-9A-F]\{4\}\)\* $1\b.*/\1/p"; }
   good=$(ids PlangOS | head -n 1); opts=$(ids PlangOSOpts | head -n 1)
   efibootmgr -q -o "$good,$opts"; echo "RES order $(efibootmgr | grep ^BootOrder)"'
poweroff_guest
boot
login && no_question && check ok "next start (good entry): chip unlocks, no question" || check no "next start (good entry): chip unlocks, no question"
g 'echo "RES loaderarg-now [$(grep -o loaderarg=1 /proc/cmdline)]"'
poweroff_guest

}
want 5 && {
echo "== 5 PIN"
fresh_disk
first_start 2
waits 900 'starting|login: *$'
login && check ok "PIN: the first start comes up" || check no "PIN: the first start comes up"
g 'echo "RES token $(cryptsetup token export --token-id 0 /dev/vda1 | tr -d " \n" | grep -o "tpm2.pin.:[a-z]*")"'
poweroff_guest
boot
waits 900 'PIN \(empty' && check ok "PIN is asked at the next start" || check no "PIN is asked at the next start"
waits 120 'Not unlocked' 000000 && check ok "a wrong PIN is refused" || check no "a wrong PIN is refused"
waits 120 'PIN \(empty'
waits 300 'starting|login: *$' 123456
login && check ok "the right PIN unlocks" || check no "the right PIN unlocks"
g 'echo "RES uki $(/usr/local/sbin/plangos-uki 2>&1 | tail -n 1)"' 1200 | cut -c1-300
poweroff_guest
boot
waits 900 'PIN \(empty' && check ok "after an updated image the PIN is asked" || check no "after an updated image the PIN is asked"
waits 300 'starting|login: *$' 123456
login && check ok "after an updated image the right PIN unlocks" || check no "after an updated image the right PIN unlocks"
grep -aq 'Recovery key (the 32' "$RIG/serial.log" && check no "after an updated image: only the PIN (the recovery key was asked)" || check ok "after an updated image: only the PIN (no recovery key asked)"
poweroff_guest
}
[ "$fail" = 0 ] && echo "ALL PASSED" || echo "SOME FAILED"
exit $fail
