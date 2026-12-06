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
# UEFI=1: OVMF firmware (variables kept in $RIG/OVMF_VARS.fd between boots; SECBOOT=1: the Secure Boot build, keys unenrolled)
uefi=()
if [ -n "${UEFI:-}" ]; then
    code=$RIG/root/usr/share/OVMF/OVMF_CODE_4M.fd; [ -n "${SECBOOT:-}" ] && code=$RIG/root/usr/share/OVMF/OVMF_CODE_4M.secboot.fd
    [ -f "$RIG/OVMF_VARS.fd" ] || cp "$RIG/root/usr/share/OVMF/OVMF_VARS_4M.fd" "$RIG/OVMF_VARS.fd" 2>/dev/null || cp "$RIG/root/usr/share/OVMF/OVMF_VARS.fd" "$RIG/OVMF_VARS.fd"
    uefi=(-drive if=pflash,format=raw,unit=0,readonly=on,file="$code" -drive if=pflash,format=raw,unit=1,file="$RIG/OVMF_VARS.fd")
fi
exec "$RIG/root/usr/bin/qemu-system-x86_64" "${uefi[@]}" -L "$RIG/root/usr/share/seabios" -L "$RIG/root/usr/share/qemu" -L "$RIG/root/usr/lib/ipxe/qemu" \
  -machine q35 -accel tcg,thread=multi -cpu max -smp 4 -m 2048 -display none \
  -drive file="$disk",if=virtio,cache=${CACHE:-unsafe},format=$([ "${disk##*.}" = raw ] && echo raw || echo qcow2) -nic user,model=virtio-net-pci \
  "${tpm[@]}" \
  -chardev socket,id=s0,path="$RIG/serial.sock",server=on,wait=off,logfile="$RIG/serial.log" -serial chardev:s0 "$@"
