#!/usr/bin/env bash
# vm-test.sh <payload> <workdir> — the install in a QEMU/UEFI virtual machine, on a made-up "Windows" disk.
# Touches only <workdir>. Needs /dev/kvm and (Ubuntu/Debian):
#   apt install qemu-system-x86 ovmf mtools dosfstools ntfs-3g gdisk python3 openssl
#
# The disk, as Stage-Debian.ps1 would leave it: ESP (with a stand-in Windows boot manager) | MSR | "C:" (NTFS) |
# LINSTAGE (FAT32: payload + generated files) | free space for Linux. No network.
#
# The installer is started with the same kernel, initrd and arguments as LINSTAGE's grub.cfg, given to QEMU
# directly: the firmware booting LINSTAGE itself is NOT tested here.
#
# Results in <workdir>: install.log (serial console), boot-*.ppm (screenshots of the installed system),
# result.txt (partitions, and whether the Windows ones are unchanged).
set -euo pipefail

PAYLOAD=$(realpath "${1:?payload dir}")
W=$(realpath -m "${2:?work dir}")
HERE=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
CODE=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
VARS=${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
LINUX_GB=${LINUX_GB:-10}

for c in qemu-system-x86_64 mcopy mkfs.vfat mkfs.ntfs sgdisk python3 openssl; do
  command -v "$c" >/dev/null || { echo "missing: $c" >&2; exit 1; }
done
[ -r "$CODE" ] && [ -r "$VARS" ] || { echo "OVMF not found: set OVMF_CODE and OVMF_VARS" >&2; exit 1; }
[ -w /dev/kvm ] || { echo "/dev/kvm not writable (run as root or join group kvm)" >&2; exit 1; }

mkdir -p "$W"
cd "$W"
# Switches, to go faster (a whole run is ~16 min):
#   SKIP_WINDOWS=1  no "boot 1" (the switch to Windows): when nothing about GRUB, dracut or efibootmgr changed
#   QUICK=1         boot 2 takes one screenshot, sooner
#   BOOT_ONLY=1     no install: boots the disk of the last run again (keeps it: use KEEP_DISK=1 on that run).
#                   Does not help the disk encryption: that happens at the first start after an install.
#   ENCRYPT=1       a software TPM in the VM and the serial line typed into: the first start shows the recovery key, the
#                   test answers (chip alone), the disk is encrypted, and boot 3 checks the chip unlocks it by itself.
#                   Needs swtpm; implies SKIP_WINDOWS (boot 1 would meet the encryption without anyone to answer).
BOOT_ONLY=${BOOT_ONLY:-} SKIP_WINDOWS=${SKIP_WINDOWS:-} QUICK=${QUICK:-} ENCRYPT=${ENCRYPT:-}
if [ -n "$ENCRYPT" ]; then SKIP_WINDOWS=1; command -v swtpm >/dev/null || { echo "ENCRYPT: missing swtpm (apt install swtpm)" >&2; exit 1; }; fi
export SKIP_WINDOWS
if [ -n "$BOOT_ONLY" ]; then
  KEEP_DISK=1
  [ -s disk.img ] && [ -s vars.fd ] || { echo "BOOT_ONLY: no disk.img/vars.fd of an earlier run (KEEP_DISK=1) in $W" >&2; exit 1; }
  rm -rf result.txt monitor.sock boot*.log ./*.ppm ./*.png
else
  rm -rf gen disk.img ./*.part boot-*.ppm install.log result.txt monitor.sock
  cp "$VARS" vars.fd
fi

# The test disk grows WSL's own disk, which lives on Windows' C: and does not shrink by itself: a full C: stops WSL
# and everything in it (it happened). Not enough room: not started. The disk is removed at the end (KEEP_DISK=1 keeps it).
MIN_FREE_GB=${MIN_FREE_GB:-15}
for where in "$W" /mnt/c; do
  [ -d "$where" ] || continue
  free=$(df -BG --output=avail "$where" | tail -n 1 | tr -dc '0-9')
  [ "$free" -ge "$MIN_FREE_GB" ] || { echo "only $free GB free on $where (need $MIN_FREE_GB): not starting" >&2; exit 1; }
done
trap 'kill $(jobs -p) 2>/dev/null || true; [ -n "${KEEP_DISK:-}" ] || rm -f "$W"/disk.img "$W"/*.part' EXIT

start() { sgdisk -i "$1" disk.img | grep '^First sector' | grep -oE '[0-9]+' | head -n 1; }
sectors() { sgdisk -i "$1" disk.img | grep '^Partition size' | grep -oE '[0-9]+' | head -n 1; }
bytes_at() { dd if=disk.img bs=512 skip="$1" count="$2" status=none | sha256sum | cut -d' ' -f1; }
verdict() { if "$@"; then echo yes; else echo NO; fi; }
vm() {   # always run with &: exec makes that child QEMU itself, so killing it stops QEMU (and frees the disk)
  # 4 cores; the disk is thrown away anyway, so nothing needs to be flushed out to Windows' disk byte by byte
  exec qemu-system-x86_64 -accel kvm -cpu host -machine q35 -m 3072 -smp 4 -nic none \
    -drive if=pflash,format=raw,readonly=on,file="$CODE" -drive if=pflash,format=raw,file=vars.fd \
    -drive if=virtio,format=raw,file=disk.img,cache=unsafe,aio=threads -vga virtio -display none "$@"
}
declare -A AT LEN SUM
same_place() { [ "$(start "$1" 2>/dev/null)" = "${AT[$1]}" ] && [ "$(sectors "$1" 2>/dev/null)" = "${LEN[$1]}" ]; }

if [ -z "$BOOT_ONLY" ]; then
echo "== generated files (test values)"
python3 "$HERE/render.py" "$HERE/../Stage-Debian.ps1" "$PAYLOAD" gen "$(openssl passwd -6 plangtest)"

for f in gen/early.sh gen/late.sh; do sh -n "$f" || { echo "$f does not parse" >&2; exit 1; }; done
echo "== disk"
STAGE_MB=$(( $(du -sm "$PAYLOAD" | cut -f1) * 11 / 10 + 300 ))
ESP_MB=260 MSR_MB=16 C_MB=2048
TOTAL_MB=$(( ESP_MB + MSR_MB + C_MB + STAGE_MB + LINUX_GB * 1024 + 8 ))
truncate -s "${TOTAL_MB}M" disk.img
sgdisk -n1:1M:+${ESP_MB}M -t1:EF00 -c1:ESP \
       -n2:0:+${MSR_MB}M -t2:0C01 -c2:MSR \
       -n3:0:+${C_MB}M -t3:0700 -c3:Windows \
       -n4:0:+${STAGE_MB}M -t4:0700 -c4:LINSTAGE disk.img >/dev/null

start() { sgdisk -i "$1" disk.img | grep '^First sector' | grep -oE '[0-9]+' | head -n 1; }
sectors() { sgdisk -i "$1" disk.img | grep '^Partition size' | grep -oE '[0-9]+' | head -n 1; }
put() { dd if="$2" of=disk.img bs=512 seek="$(start "$1")" conv=notrunc,sparse status=none; }
sum() { dd if=disk.img bs=512 skip="$(start "$1")" count="$(sectors "$1")" status=none | sha256sum | cut -d' ' -f1; }

truncate -s ${ESP_MB}M esp.part && mkfs.vfat -F32 -n ESP esp.part >/dev/null
# the "Windows boot manager" is the UEFI shell: when the firmware starts it, the screen shows it
SHELL_EFI=${SHELL_EFI:-/usr/share/efi-shell-x64/shellx64.efi}
if [ -r "$SHELL_EFI" ]; then cp "$SHELL_EFI" bootmgfw.efi
else echo "no $SHELL_EFI (apt install efi-shell-x64): the Windows choice can't be seen" >&2; echo stand-in > bootmgfw.efi; fi
mmd -i esp.part ::EFI ::EFI/Microsoft ::EFI/Microsoft/Boot
mcopy -i esp.part bootmgfw.efi ::EFI/Microsoft/Boot/
put 1 esp.part

truncate -s ${C_MB}M c.part && mkfs.ntfs -F -Q -L Windows c.part >/dev/null
put 3 c.part

truncate -s ${STAGE_MB}M stage.part && mkfs.vfat -F32 -n LINSTAGE stage.part >/dev/null
mcopy -s -i stage.part "$PAYLOAD"/* "$PAYLOAD"/.disk ::
mcopy -s -o -i stage.part gen/* ::
put 4 stage.part
rm -f ./*.part

# every partition there before the install: its place in the table and (ESP aside, GRUB is added there) its bytes
declare -A AT LEN SUM
for n in 1 2 3 4; do AT[$n]=$(start $n) LEN[$n]=$(sectors $n); done
bytes_at() { dd if=disk.img bs=512 skip="$1" count="$2" status=none | sha256sum | cut -d' ' -f1; }
for n in 2 3; do SUM[$n]=$(bytes_at "${AT[$n]}" "${LEN[$n]}"); done
same_place() { [ "$(start "$1" 2>/dev/null)" = "${AT[$1]}" ] && [ "$(sectors "$1" 2>/dev/null)" = "${LEN[$1]}" ]; }
verdict() { if "$@"; then echo yes; else echo NO; fi; }

echo "== install (no questions expected; up to 40 min; watch with: tail -f $W/install.log)"
# the very arguments LINSTAGE's grub.cfg gives the kernel, plus the serial console
ARGS=$(grep -E '^[[:space:]]*linux /vmlinuz ' gen/boot/grub/grub.cfg | head -n 1)
ARGS=${ARGS#*linux /vmlinuz }
ARGS="${ARGS%% ---*} console=ttyS0 --- console=ttyS0"
echo "   $ARGS"
set +e
vm -no-reboot -serial file:install.log -kernel "$PAYLOAD/vmlinuz" -initrd "$PAYLOAD/initrd.gz" -append "$ARGS" &
pid=$!
# the screen's clock redraws once a minute even while a question waits: stalled = hardly anything new for 8 min
size=0 quiet=0 INSTALL=""
for _ in $(seq 1 240); do
  kill -0 $pid 2>/dev/null || break
  sleep 10
  now=$(stat -c %s install.log 2>/dev/null || echo 0)
  if [ $(( now - size )) -gt 4000 ]; then quiet=0 size=$now; else quiet=$(( quiet + 1 )); fi
  if [ $quiet -ge 48 ]; then INSTALL="STALLED (see the end of install.log: a question?)"; break; fi
done
if kill -0 $pid 2>/dev/null; then kill $pid; INSTALL=${INSTALL:-TIMED OUT after 40 min}
else wait $pid; INSTALL="qemu ended with $?"; fi
else
  set +e
  INSTALL="not run (BOOT_ONLY): the disk of the last run; the comparison with the disk before the install is skipped"
  for n in 1 2 3 4; do AT[$n]=$(start $n) LEN[$n]=$(sectors $n); done
  for n in 2 3; do SUM[$n]=$(bytes_at "${AT[$n]}" "${LEN[$n]}"); done
fi

monitor() {   # a command to QEMU's monitor
  python3 - "$W/monitor.sock" "$1" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); time.sleep(0.5)
s.sendall(f"{sys.argv[2]}\n".encode()); time.sleep(2)
PY
}
shot() { monitor "screendump $W/$1"; }
boot() {
  rm -f monitor.sock serial.sock
  if [ -n "$ENCRYPT" ]; then
    # a software TPM (its state stays between boots), and the serial line as a socket the test can type into
    mkdir -p tpm; rm -f tpm/sock
    swtpm socket --tpm2 --tpmstate dir="$W/tpm" --ctrl type=unixio,path="$W/tpm/sock" --daemon --terminate
    vm -chardev socket,id=s0,path="$W/serial.sock",server=on,wait=off,logfile="$1" -serial chardev:s0 \
       -chardev socket,id=chrtpm,path="$W/tpm/sock" -tpmdev emulator,id=tpm0,chardev=chrtpm -device tpm-tis,tpmdev=tpm0 \
       -monitor unix:monitor.sock,server,nowait & pid=$!
  else
    vm -serial file:"$1" -monitor unix:monitor.sock,server,nowait & pid=$!
  fi
}
halt() { kill $pid 2>/dev/null; wait $pid 2>/dev/null; }

if [ -z "$SKIP_WINDOWS" ] && [ -z "$BOOT_ONLY" ]; then
echo "== boot 1: the menu's Windows entry (chosen for this one boot): Linux restarts, the firmware starts 'Windows'"
boot boot-windows.log
sleep 40   # the menu waits 40 s; after it, what the switch says is on screen only briefly: a picture every 5 s
for i in $(seq 1 14); do sleep 3; shot "$(printf 'switch-%02d.ppm' "$i")"; done
sleep 40; shot windows.ppm
halt
else
echo "== boot 1 (the switch to Windows) skipped"
fi

echo "== boot 2: nothing pressed: the desktop (GRUB waits 40 s here, 3 s without boot 1)"
boot boot.log
if [ -n "$ENCRYPT" ]; then
  echo "   encryption: waiting for the recovery key screen, answering as a person would"
  # waitfor <seconds> <regex> [text to type first]: true when the console showed the regex in time
  waitfor() { out=$(RIG="$W" python3 -I "$HERE/rig/con.py" "$@"); case "$out" in *"[con: timed out]"*) return 1 ;; esac; }
  for _ in $(seq 1 60); do [ -S serial.sock ] && break; sleep 1; done
  if waitfor 600 'to show you have it: '; then
    key=$(tr -d '\r' < boot.log | grep -aoE '([0-9]{4} ){7}[0-9]{4}' | tail -n 1)
    waitfor 60 '1 or 2: ' "${key##* }" || echo "   no choice screen"     # the last group of the key, as a person would type it
    waitfor 60 'encrypting the disk' 1 || echo "   encryption did not start"     # 1: the chip alone
    # "plangOS - starting" can be garbled by the pretend wifi's own text on the same serial line: either is the end
    waitfor 1200 'plangOS - starting|VMWIFI state=|is now [0-9]+ \(4k\) blocks' && ENCRYPT_SAW_KEY=yes || ENCRYPT_SAW_KEY="the key screen came, the encryption did not finish"
  fi
fi
if [ -n "$QUICK" ]; then sleep 120; shot desktop.ppm
else sleep 150; shot desktop.ppm; sleep 60; shot desktop-later.ppm; fi
# someone at the keyboard tries to open the developer tools: the screen must stay the desktop
monitor "sendkey f12"; sleep 3; monitor "sendkey ctrl-shift-i"; sleep 3; monitor "sendkey ctrl-shift-j"; sleep 8
shot desktop-keys.ppm
halt
if [ -n "$ENCRYPT" ]; then
  echo "== boot 3: the encrypted disk, started again: the chip must unlock it without a question"
  boot boot3.log
  if [ -n "$QUICK" ]; then sleep 120; else sleep 150; fi
  shot desktop-encrypted.ppm
  halt
fi
ls -l desktop.ppm || echo "no desktop screenshot: see boot.log"
set -e

{
  echo "install: $INSTALL"
  echo "ESP still in its place: $(verdict same_place 1)"
  echo "MSR in its place, same bytes: $(verdict same_place 2) $([ "$(bytes_at "${AT[2]}" "${LEN[2]}")" = "${SUM[2]}" ] && echo yes || echo NO)"
  echo "Windows (C:) in its place, same bytes: $(verdict same_place 3) $([ "$(bytes_at "${AT[3]}" "${LEN[3]}")" = "${SUM[3]}" ] && echo yes || echo NO)"
  echo "LINSTAGE still in its place: $(verdict same_place 4)"
  dd if=disk.img of=esp.check bs=512 skip="${AT[1]}" count="${LEN[1]}" status=none
  echo "Windows boot manager on the ESP, unchanged: $(mcopy -n -i esp.check ::EFI/Microsoft/Boot/bootmgfw.efi - 2>/dev/null | cmp -s - bootmgfw.efi && echo yes || echo NO)"
  rm -f esp.check
  # the pretend access point "Heima" inside the guest; the system says on the serial console what it connected to
  echo "wifi (NetworkManager joined 'Heima' by itself): $(grep -aq 'VMWIFI state=100' boot.log && grep -aq 'VMWIFI.*SSID: Heima' boot.log && echo yes || echo NO)"
  if [ -n "$ENCRYPT" ]; then
    echo "encryption: recovery key screen came and was answered: ${ENCRYPT_SAW_KEY:-NO}"
    echo "encryption: the root is LUKS after boot 2: $(grep -aq 'crypto_LUKS' boot.log && echo yes || echo NO)"
    echo "encryption: boot 3 had no question to answer: $(grep -aqiE 'recovery key|PIN \(' boot3.log && echo NO || echo yes)"
    echo "encryption: boot 3 root is LUKS and the system is up: $(grep -aq 'crypto_LUKS' boot3.log && grep -aq 'VMWIFI state=100' boot3.log && echo yes || echo NO)"
  fi
  grep -a 'VMWIFI' boot.log | tr -d '\r' | head -n 12
  echo "(what happened inside the installed system: the VMDIAG lines in boot.log)"
  echo
  sgdisk -p disk.img
  echo
  echo "ESP files after:"
  dd if=disk.img of=esp.after bs=512 skip="${AT[1]}" count="${LEN[1]}" status=none
  mdir -/ -b -i esp.after ::
  rm -f esp.after
} | tee result.txt

# screenshots as PNG: a raw one is 3 MB
python3 - "$W" <<'PY'
import pathlib, struct, sys, zlib
for ppm in pathlib.Path(sys.argv[1]).glob("*.ppm"):
    data = ppm.read_bytes()
    _, w, h, _, pixels = data.split(maxsplit=4) if data[:2] == b"P6" else (None,) * 5
    if not pixels:
        continue
    w, h = int(w), int(h)
    pixels = data[len(data) - w * h * 3:]
    raw = b"".join(b"\0" + pixels[y * w * 3:(y + 1) * w * 3] for y in range(h))
    chunk = lambda kind, body: struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    ppm.with_suffix(".png").write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                                        + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    ppm.unlink()
PY
