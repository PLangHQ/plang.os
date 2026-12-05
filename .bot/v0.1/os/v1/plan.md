# v0.1 — PlangOS directly on the machine

Source scripts: /shared/me/install-os/ (USB-less unattended Debian install from Windows; never run end to end).

## Ingi's answers (2026-12-04)
1. v0.1 is the new PlangOS, on the machine itself.
2. PLang comes with the Debian install. PLang is the operating system: it starts the GUI, or a terminal if it carries one.
3. Open for now; plan for PIN / WebAuthn.
5. Windows stays. Later it may be removed and all space given to Linux — design for that.
6. Test machine: "Heilsumynd" or another one (specs not known yet).
7. The `host` session (Windows, may install packages) helps with testing.
(4, scripts in as they are or rewritten: unanswered. Default: bring them in unchanged as a baseline, then fix.)

## v0.1 is pure Linux (Ingi, correcting an earlier plan)
Not the PlangOS-on-Windows design: no frames to a host, nothing of plang's own screen. A small kiosk compositor
(cage) opens Chromium directly on the display.
- Chromium full screen, cannot be closed (relaunched), no tabs, no address bar.
- It shows only a desktop: the plang logo (puffin) bottom right.
- At startup the person can choose Windows (GRUB menu).

## Steps
1. Baseline: the scripts in unchanged. DONE
2. Kiosk desktop + startup menu. DONE, untested (syntax only)
3. PLang in the payload; plang starts the GUI (and the terminal, if kept).
4. Payload pinned to a Debian snapshot, signatures verified, reproducible.
5. The whole install in a VM (host helps), partitioning first.
6. Real machine only after 5 passes.

## Disk layout (for "Windows removed later")
ESP (shared, kept) | MSR | C: | LINSTAGE | LVM physical volume: root, home.
LVM: the space Windows frees is added as a second physical volume and the volumes grow; nothing is moved.
Open: disk encryption (LUKS under LVM). A PIN protects data only with it; deciding at install time is far safer
than converting later.

## Security notes on the current scripts
- ISO and installer files are checked by checksum only, not signature; packages are whatever is newest.
- The offline repo is installed with [trusted=yes].
- preseed.cfg (password hash, WiFi PSK) stays on the FAT32 partition until -Cleanup.

## Windows from Linux
- "Windows" in the startup menu restarts through the firmware (efibootmgr BootNext), so BitLocker sees its usual
  boot. Implemented, untested.
- A "Restart into Windows" button on the desktop: needs plang (a page can't run it); it calls the same script.
- Reading the Windows disk from Linux (cryptsetup, type bitlk, with the recovery key): not decided. The key may
  only be kept on an encrypted Linux disk.

## Disk encryption (decided 2026-12-04)
Ingi: "linux má geyma hann og diskur má endilega vera dulkóðaður".
- LUKS in the free space, LVM inside it (root, home); /boot unencrypted. Passphrase at boot; PIN/WebAuthn later.
- The passphrase is typed into the installer once: never preseeded, so never on the FAT32 staging partition.
- The BitLocker recovery key is kept on the encrypted Linux disk (root only), entered from Linux after install:
  Stage-Debian.ps1 must not copy it to the staging partition.
- Not written yet: the partman recipe (encrypted LVM in free space beside Windows); write it with the VM test.
- Windows switch moved into the initramfs, so it asks for nothing before restarting.

## Unlocking (decided 2026-12-04)
Ingi: the user chooses: TPM alone, or PIN + TPM. Simple; no security key (FIDO2) for now.
- The passphrase typed into the installer stays as the recovery key (firmware changes can make the TPM refuse).
- After first boot the user chooses; systemd-cryptenroll (--tpm2-device, --tpm2-with-pin).
- Debian's initramfs-tools cannot unlock from systemd's TPM2 enrolment: switch to dracut, and port the Windows
  switch to a dracut module. Check on trixie before building on it.
- TPM alone must not be fooled by changed boot files: /boot is unencrypted. Bind to what is actually booted
  (signed UKI, or measured PCRs) and try the attack in the VM (QEMU + swtpm).
- Test machine needs a TPM 2.0; without one, passphrase only.

## Testing (Ingi OK'd the order, 2026-12-04)
1. host builds the payload (WSL Ubuntu).  2. test/vm-test.sh: the install in QEMU inside WSL on a made-up Windows
disk (not tested there: the firmware booting LINSTAGE, the PowerShell side).  3. Hyper-V with a real Windows
(needs ~70 GB free and elevation).
First payload run: Ubuntu 22.04's Debian keys too old (now keys/, pinned); ABI check missed "+deb13".

## 2026-12-05: the installer ERASED THE WHOLE DISK in the VM (run 5)
Cause (read in partman-auto 177, display.d/10initial_auto): partman-auto/method set + one disk (or
partman-auto/disk set, which early.sh did) -> autopartition on the whole disk -> new partition table;
init_automatically_partition=biggest_free is ignored. The free-space guard failed open ("parted not available").
Fix: neither method nor disk preseeded (only the biggest_free path keeps existing partitions); no answer for
"write a new label"; early.sh computes the free space from /sys and stops on anything unexpected or a second disk.
Installing stays DISABLED in Stage-Debian.ps1 until the VM shows every partition in place and unchanged.

## Run 6 (315dc61): the Linux side of the install works in the VM
No question asked; ESP, MSR, C:, LINSTAGE in place (MSR and C: byte-identical), Windows boot manager unchanged;
the installed system boots to the desktop with the puffin bottom right.
Seen: a SECOND ESP (513 MiB) was made for Linux instead of reusing Windows' (the recipe's $reusemethod did not
reuse). Windows' ESP is untouched. Decide: keep it (safer with a 100 MB Windows ESP) or reuse.
Not yet tested: the GRUB menu and its Windows entry; the firmware booting LINSTAGE; all of the PowerShell side;
the default (pausing) partitioning mode; encryption; real hardware. Installing stays disabled in the .ps1.

## PLang in (2026-12-05)
build-plang.sh: self-contained linux-x64 plang (runtime2) + plangos/Desktop.goal under os/system/plangos (trusted:
the step names cage itself). Login runs `plang system/plangos/Desktop` from ~/plangos; plang starts cage +
Chromium (Interactive) and owns the process. 46 MB compressed. Checked here with a stand-in cage; not yet in a VM.
Not yet: talking to the page (DevTools pipe) — needed for the "Restart into Windows" button.

## Run 10: plang starts the desktop (seen)
Process tree login -> plang -> cage -> chromium, puffin on screen (checked by eye; an earlier "confirmed" was a
white page counted as a puffin). EGL falls back to software rendering in the VM.
Open in the test: the Windows choice (now forced once with grub-reboot) and WiFi (hwsim not loaded at boot).

## Runs 12-13
WiFi passes (NetworkManager joins the pretend "Heima" with the installer's own connection file).
Windows switch: a failed switch now says why and goes on into Linux. In the VM the firmware had no "Windows Boot
Manager" entry: the test's efibootmgr ran in-target without efivarfs (fixed in test/render.py).

## Security review (host, /shared/os/security-review.md) and Ingi's decisions, 2026-12-05
- Ingi: the disk should be encrypted (unlock by TPM; his earlier choice stands: TPM alone or PIN+TPM).
- Ingi: "can't bash be taken out; if a terminal is needed it goes through plang" (relayed by host). Reading to be
  confirmed with him: no interactive shell anywhere (nologin user, plang from a systemd unit, no gettys, no VT
  switch, GRUB locked); bash/dash stay as files because Debian's packaging needs them.
- Confirmed: ~/plangos/system/plangos/Desktop.goal shadows the system goal. Fix with the above (app root the
  user cannot add goals to).

## Run 15: every Linux-side criterion passes (b149a93)
Install without questions; every Windows partition and its boot manager unchanged; desktop with puffin started by
plang; WiFi joins by itself; "Windows" in the menu reaches the firmware's Windows Boot Manager (seen: the UEFI
shell that stands in for it). Next: run 16, the no-shell build (a01b48d).

## Run 16 (a01b48d, no shell): passes
All run-15 criteria hold; plang runs as plangos.service (plang -> cage -> chromium, user with nologin), gettys
masked, startup menu locked for editing, /var/lib/plangos root's. Not tried in the VM: that no key combination or
failure actually yields a prompt (VT switch, GRUB 'e', a failed boot).
