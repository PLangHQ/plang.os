# os bot — branch `v0.1`

## Version
v1 (2026-12-04). **Nothing has been booted or run yet.**

## What this is
PlangOS installed on the machine itself (pure Linux, Debian), staged from a running Windows without a USB stick.
Not related to the PlangOS-in-WSL design on `os/plangos`.

## What was done
- Install scripts from /shared/me/install-os brought in unchanged (build-payload.sh, Stage-Debian.ps1, report).
- Kiosk desktop: cage + Chromium --kiosk, one local page (desktop/: puffin bottom right), relaunched if closed,
  policy blocks all other addresses.
- Startup menu (GRUB, 5 s): Debian, or "Windows" — restarted through the firmware from the initramfs, so
  BitLocker sees its usual boot and no disk is unlocked first.
- Checked: shell syntax, and the firmware boot-entry parse on sample output. Nothing else.

## Decided (see v1/plan.md)
PLang is the OS (comes with the install, starts the GUI); Windows stays, removable later (LVM); Linux disk
encrypted; BitLocker recovery key kept on Linux; user chooses TPM or PIN+TPM.

## To do
1. PLang in the payload; plang starts the GUI. Then the "Restart into Windows" desktop button.
2. Encrypted LVM partman recipe beside Windows.
3. dracut for TPM unlock; port the Windows switch; guard against changed boot files.
4. Pinned Debian snapshot, verified signatures, reproducible payload.
5. Whole install in a VM (host session asked what the Windows machine can run; no answer yet).

## Code example
```
menuentry 'Windows' { linux <kernel> quiet plangos.windows ... }
# initramfs: efibootmgr -n <Windows Boot Manager> && reboot -f
```
