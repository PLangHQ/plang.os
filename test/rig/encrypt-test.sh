#!/bin/bash
# encrypt-test.sh: the disk encryption from the first start to the unlock, in the rig (prepare.sh first). ~40 minutes.
#  1 first start, security chip alone, the power is cut in the middle of the encryption
#  2 next start: the recovery key resumes it, then the chip is set up again
#  3 next start: the chip unlocks by itself
#  4 a different chip (new TPM state): the recovery key is asked, the chip is set up again with a PIN
#  5 next start: wrong PIN, then the right one
#  6 the recovery key typed with spaces unlocks too (empty PIN)
set -uo pipefail
RIG=${RIG:-$HOME/vmrig}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
con() { python3 -I "$HERE/con.py" "$@"; }
fail=0
check() { if [ "$1" = ok ]; then echo "PASS  $2"; else echo "FAIL  $2"; fail=1; fi; }
waits() { out=$(con "$1" "$2" "${3-}" 2>&1 | tail -n 3); case "$out" in *"[con: timed out]"*) echo "no: $2" >&2; return 1 ;; esac; return 0; }
stop() { pkill -f 'qemu-syste[m]'; for i in $(seq 1 20); do pgrep -f 'qemu-syste[m]' >/dev/null || break; sleep 1; done; }
step=0
boot() { step=$((step+1)); [ -s "$RIG/serial.log" ] && cp "$RIG/serial.log" "$RIG/log-$((step-1)).txt"; : > "$RIG/serial.log"; (CACHE=writeback bash "$HERE/q.sh" "$RIG/debian.raw" >/dev/null 2>&1 &); sleep 8; }
login() { waits 600 'login: *$' || return 1; waits 60 'Password:' root; waits 120 '# *$' x; con 20 'zzz' 'stty cols 200' >/dev/null; }
poweroff_guest() { con 200 'Power down' poweroff >/dev/null; stop; }

cp --sparse=always "$RIG/ready.raw" "$RIG/debian.raw"; rm -rf "$RIG/tpm"; cp -r "$RIG/tpm.ready" "$RIG/tpm"

echo "== 1 first start, chip alone, power cut"
boot
waits 600 'to show you have it: ' || check no "recovery key screen shown"
key=$(tr -d '\r' < "$RIG/serial.log" | grep -aoE '([0-9]{4} ){7}[0-9]{4}' | tail -n 1)
[ -n "$key" ] && check ok "recovery key shown: ${key:0:4} ****" || check no "recovery key shown"
last=${key##* }
waits 60 '1 or 2: ' "$last"
waits 60 'encrypting the disk' 1
waits 600 'Progress: +[1-9][0-9]\.' && check ok "progress is shown during the encryption" || check no "progress is shown during the encryption"
sleep 3; stop
echo "== 2 start after the power cut"
boot
waits 600 'Recovery key \(the 32 digits\): ' && check ok "asks for the recovery key after a cut" || check no "asks for the recovery key after a cut"
waits 600 '1 or 2: ' "$(printf '%s' "$key" | tr -d ' ')"
waits 60 'starting|login: *$' 1
login && check ok "boots after the resumed encryption"
con 60 'END' 'echo "$(findmnt -no SOURCE /) $(cryptsetup luksDump /dev/vda1 | grep -c online-reencrypt) $(ls /run/plangos-key 2>&1 | grep -c "No such")"; echo END' | grep -a '^/dev/mapper' | grep -q 'cryptroot 0 1' && check ok "root is on LUKS, no unfinished encryption, no key file left" || check no "root is on LUKS, no unfinished encryption, no key file left"
poweroff_guest
echo "== 3 chip unlocks by itself"
boot
login && check ok "chip alone unlocks without a question" || check no "chip alone unlocks without a question"
poweroff_guest
echo "== 4 a different chip: recovery key, then a PIN"
rm -rf "$RIG/tpm"; mkdir -p "$RIG/tpm"
boot
waits 600 'Recovery key \(the 32 digits; spaces do not matter\): ' && check ok "a different chip: the recovery key is asked" || check no "a different chip: the recovery key is asked"
waits 120 'Set up the security chip again' "$key"
waits 60 '1 or 2: ' y
waits 60 'New PIN' 2
waits 60 'again: ' 123456
waits 120 'starting|login: *$' 123456
login && check ok "boots after the chip was set up again" || check no "boots after the chip was set up again"
poweroff_guest
echo "== 5 PIN: wrong, then right"
boot
waits 600 'PIN \(empty' && check ok "PIN is asked" || check no "PIN is asked"
waits 120 'Not unlocked' 000000 && check ok "a wrong PIN is refused" || check no "a wrong PIN is refused"
waits 120 'PIN \(empty' ""
waits 300 'starting|login: *$' 123456
login && check ok "the right PIN unlocks" || check no "the right PIN unlocks"
poweroff_guest
echo "== 6 recovery key typed with spaces"
boot
waits 600 'PIN \(empty'
waits 120 'Recovery key \(the 32 digits; spaces do not matter\): ' ""
waits 120 'Set up the security chip again' "$key"
waits 60 'login: *$' n
login && check ok "the recovery key with spaces unlocks" || check no "the recovery key with spaces unlocks"
poweroff_guest
[ "$fail" = 0 ] && echo "ALL PASSED" || echo "SOME FAILED"
exit $fail
