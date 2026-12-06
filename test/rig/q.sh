#!/bin/bash
# q.sh <disk> [extra qemu args]: a Debian guest without KVM, a software TPM, the serial console on $RIG/serial.sock.
# NOTPM=1: the same machine without a security chip.  CACHE=writeback: for pulling the plug (kill qemu) mid-write.
RIG=${RIG:-$HOME/vmrig}; cd "$RIG"
export QEMU_MODULE_DIR=$RIG/root/usr/lib/x86_64-linux-gnu/qemu
export LD_LIBRARY_PATH=$RIG/root/usr/lib/x86_64-linux-gnu:$RIG/root/lib/x86_64-linux-gnu:$RIG/root/usr/lib/x86_64-linux-gnu/swtpm
pkill -f "swtpm socket --tpmstate dir=$RIG/tpm"; rm -f tpm/sock serial.sock
"$RIG/root/usr/bin/swtpm" socket --tpmstate dir="$RIG/tpm" --ctrl type=unixio,path="$RIG/tpm/sock" --tpm2 --terminate &
sleep 2
disk=$1; shift
tpm=(-chardev socket,id=chrtpm,path="$RIG/tpm/sock" -tpmdev emulator,id=tpm0,chardev=chrtpm -device tpm-tis,tpmdev=tpm0)
[ -n "$NOTPM" ] && tpm=()
exec "$RIG/root/usr/bin/qemu-system-x86_64" -L "$RIG/root/usr/share/seabios" -L "$RIG/root/usr/share/qemu" -L "$RIG/root/usr/lib/ipxe/qemu" \
  -machine q35 -accel tcg,thread=multi -cpu max -smp 4 -m 2048 -display none \
  -drive file="$disk",if=virtio,cache=${CACHE:-unsafe},format=$([ "${disk##*.}" = raw ] && echo raw || echo qcow2) -nic user,model=virtio-net-pci \
  "${tpm[@]}" \
  -chardev socket,id=s0,path="$RIG/serial.sock",server=on,wait=off,logfile="$RIG/serial.log" -serial chardev:s0 "$@"
