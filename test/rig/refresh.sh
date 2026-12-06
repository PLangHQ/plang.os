#!/bin/bash
# refresh.sh: put the current crypt/ into the ready guest (ready.raw) without making it from scratch (~5 minutes).
set -uo pipefail
RIG=${RIG:-$HOME/vmrig}; export RIG
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
CON="python3 -I $HERE/con.py"
mkdir -p "$RIG/serve"; cp "$HERE"/../../crypt/* "$HERE/install-module.sh" "$RIG/serve/"
python3 -I -m http.server 8765 --bind 127.0.0.1 --directory "$RIG/serve" >/dev/null 2>&1 &
web=$!
trap 'kill $web 2>/dev/null || true' EXIT
cp --sparse=always "$RIG/ready.raw" "$RIG/work.raw"
: > "$RIG/serial.log"
(NOTPM=1 bash "$HERE/q.sh" "$RIG/work.raw" >/dev/null 2>&1 &)
for i in $(seq 1 60); do [ -S "$RIG/serial.sock" ] && break; sleep 1; done
[ -S "$RIG/serial.sock" ] || { echo "refresh: the guest did not start" >&2; exit 1; }
$CON 600 'login: *$' | tail -n 1
$CON 60 'Password:' root >/dev/null
$CON 120 '# *$' x >/dev/null
out=$($CON 600 'done-[0-9]+' "stty cols 200; resolvectl dns enp0s2 10.255.255.254; curl -fsS http://10.0.2.2:8765/install-module.sh | sh >/tmp/mod.log 2>&1; echo done-\$?; grep -c 'rd.luks' /usr/lib/dracut/modules.d/90plangos/plangos-boot.sh; grep -c 'repair first' /usr/lib/dracut/modules.d/90plangos/plangos-boot.sh")
echo "$out" | tail -n 4
case "$out" in *"timed out"*) echo "refresh: the module was not installed" >&2; exit 1 ;; esac
$CON 200 'Power down' poweroff >/dev/null || true
for i in $(seq 1 60); do pgrep -x qemu-system-x86 >/dev/null || break; sleep 2; done
mv "$RIG/work.raw" "$RIG/ready.raw"
echo "refreshed: $RIG/ready.raw"
