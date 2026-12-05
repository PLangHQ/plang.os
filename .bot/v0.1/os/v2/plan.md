# v0.1 v2 — disk encryption

## What the installer can't do (read in partman-auto-crypto 38 / partman-auto 177)
Guided encrypted partitioning (`method=crypto`, "some_device_crypto") works on a whole disk: auto_init_disks, the
path that erased everything. There is no safe preseeded way to make a LUKS root in free space beside Windows.

## Design
1. Installer: ESP, /boot (ext4, unencrypted, 1 GB), / (ext4) in the free space.            <- this step
2. First boot, in the initramfs, before / is mounted: encrypt / in place (shrink fs, `cryptsetup reencrypt
   --encrypt --reduce-device-size`, LUKS2; resumable if power is lost).
3. At that same first boot the person sees a generated recovery key (written down, never stored) and chooses:
   TPM alone, or PIN + TPM (systemd-cryptenroll).
4. systemd-cryptsetup in the initramfs needs dracut (initramfs-tools can't unlock TPM2 enrolments); port the
   Windows switch to a dracut module.
5. TPM binding must not be fooled by changed files in /boot (signed UKI or measured PCRs): try the attack in the VM.

Change from what was said before: there is no password typed into the installer; the recovery key is made and shown
at the first boot.

## VM test
swtpm on host (installed); QEMU -tpmdev emulator.

## Run 17: /boot split works; desktop painted only partly
Lower quarter white, no puffin, identical at 150 s and 210 s. Cause unknown (VM software rendering vs. this
change). Asked host to repeat boots of the same disk before changing anything.
Also noted: the person's account is in netdev (may change network connections) and plugdev.

## Remote admin (Ingi, 2026-12-05): plang-os-desktop-base
The base has nothing on it; its admin can do anything with it. No admin yet: the screen shows a QR code and the
iroh address to copy. An incoming connection asks at the machine "is this the admin?"; on yes the admin gets one
thing: a terminal — Ingi chose A, a full root shell over iroh (over B, plang goals under permissions).
To keep with it: the same short code on both screens before "yes"; only the first admin is accepted at the screen;
a visible sign while connected; every session logged; Wi-Fi choosable on screen.
Blocked on: iroh's documentation (asked the builder; I found no iroh in runtime2 4fb4d50).
