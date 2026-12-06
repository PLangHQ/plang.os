#!/bin/bash
# prepare.sh: a clean guest with dracut + the PlangOS module installed, snapshot in $RIG/ready.qcow2 (+ tpm.ready/).
# About 15 minutes without KVM. Needs setup.sh done.
set -euo pipefail
RIG=${RIG:-$HOME/vmrig}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
CON="python3 -I $HERE/con.py"
mkdir -p "$RIG/serve"; cp "$HERE"/../../crypt/* "$HERE/install-module.sh" "$RIG/serve/"
pkill -f 'http.server 876[5]' || true
python3 -I -m http.server 8765 --bind 127.0.0.1 --directory "$RIG/serve" >/dev/null 2>&1 &
web=$!
trap 'kill $web 2>/dev/null || true' EXIT
rm -rf "$RIG/tpm"; mkdir -p "$RIG/tpm"; : > "$RIG/serial.log"
bash "$HERE/fresh.sh" >/dev/null 2>&1 &
sleep 8
$CON 400 'login: *$' | tail -n 1
$CON 60 'Password:' root >/dev/null
$CON 120 '# *$' x >/dev/null
# done-N on its own line: the marker is split so the typed command does not match it
$CON 900 'done-[0-9]+' "stty cols 200; resolvectl dns enp0s2 10.255.255.254; export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq --no-install-recommends dracut cryptsetup-bin systemd-cryptsetup tpm2-tools libtss2-tcti-device0t64 efibootmgr curl >/tmp/apt.log 2>&1 && curl -fsS http://10.0.2.2:8765/install-module.sh | sh >/tmp/mod.log 2>&1; echo done-\$?; tail -n 3 /tmp/mod.log" | tail -n 6
$CON 200 'reboot: Power' poweroff >/dev/null || true
for i in $(seq 1 60); do pgrep -f 'qemu-syste[m]' >/dev/null || break; sleep 2; done
cp "$RIG/debian.qcow2" "$RIG/ready.qcow2"
# a raw copy for the scenarios: killing QEMU on a qcow2 loses the metadata it still held, which looks like a
# power cut that undid the encryption (it is the test, not the disk)
LD_LIBRARY_PATH=$RIG/root/usr/lib/x86_64-linux-gnu:$RIG/root/lib/x86_64-linux-gnu "$RIG/root/usr/bin/qemu-img" convert -O raw "$RIG/ready.qcow2" "$RIG/ready.raw"
rm -rf "$RIG/tpm.ready"; cp -r "$RIG/tpm" "$RIG/tpm.ready"
echo "ready: $RIG/ready.qcow2"
