#!/bin/bash
# uefi-prepare.sh: a clean UEFI guest (OVMF + swtpm) that starts the signed image (UKI) as PlangOS does, snapshot in
# $RIG/ready.raw (+ tpm.ready/, OVMF_VARS.ready.fd). Needs the main rig (setup.sh) in $BASE (default ~/vmrig); $RIG is a
# separate folder (default ~/vmrig-uefi) so nothing of the BIOS rig is overwritten. About 15 minutes without KVM.
set -euo pipefail
BASE=${BASE:-$HOME/vmrig}
RIG=${RIG:-$HOME/vmrig-uefi}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
CON="python3 -I $HERE/con.py"
mkdir -p "$RIG/serve" "$RIG/tpm"
ln -sfn "$BASE/root" "$RIG/root"; ln -sf "$BASE/base.qcow2" "$RIG/base.qcow2"
cp "$HERE"/../../crypt/* "$HERE/uefi-install.sh" "$RIG/serve/"
pkill -x qemu-system-x86 || true; pkill -x swtpm || true
pkill -f 'http.server 876[5]' || true
python3 -I -m http.server 8765 --bind 127.0.0.1 --directory "$RIG/serve" >/dev/null 2>&1 &
web=$!
trap 'kill $web 2>/dev/null || true' EXIT
rm -rf "$RIG/tpm" "$RIG/OVMF_VARS.fd"; mkdir -p "$RIG/tpm"; : > "$RIG/serial.log"
UEFI=1 bash "$HERE/fresh.sh" >/dev/null 2>&1 &
sleep 8
$CON 600 'login: *$' | tail -n 1
$CON 60 'Password:' root >/dev/null
$CON 120 '# *$' x >/dev/null
$CON 1500 'done-[0-9]+' "stty cols 200; resolvectl dns enp0s2 10.255.255.254; export DEBIAN_FRONTEND=noninteractive; apt-get update -qq; apt-get install -y -qq --no-install-recommends curl >/dev/null 2>&1; curl -fsS http://10.0.2.2:8765/uefi-install.sh | sh >/tmp/inst.log 2>&1; echo done-\$?; grep STEP /tmp/inst.log; tail -n 4 /tmp/inst.log" | tail -n 12
$CON 200 'Power down' poweroff >/dev/null || true
for i in $(seq 1 60); do pgrep -x qemu-system-x86 >/dev/null || break; sleep 2; done
LD_LIBRARY_PATH=$RIG/root/usr/lib/x86_64-linux-gnu:$RIG/root/lib/x86_64-linux-gnu "$RIG/root/usr/bin/qemu-img" convert -O raw "$RIG/debian.qcow2" "$RIG/ready.raw"
rm -rf "$RIG/tpm.ready"; cp -r "$RIG/tpm" "$RIG/tpm.ready"; cp "$RIG/OVMF_VARS.fd" "$RIG/OVMF_VARS.ready.fd"
echo "ready: $RIG/ready.raw"
