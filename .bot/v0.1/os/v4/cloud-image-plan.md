# Cloud image — plan (2026-12-10)

No debootstrap, root, KVM or qemu in my box: the image is built where there is a VM (host's Windows box / WSL with sudo).

**Cheapest route:** start from Debian's own *genericcloud* raw image (debian-13-genericcloud-amd64, made for Hetzner/AWS/DO;
Azure needs the VHD conversion) instead of building a disk from nothing. Customise it once:
1. Boot it in QEMU (or loop-mount the root partition) and run the same `late.sh` part Stage-Debian.ps1 uses for the terminal
   edition: plang runtime + service + terminal screen, plangos.service, console font, no ssh, no cloud-init after first boot.
2. Write `/var/lib/plangos/service/userdata-url.txt` (provider's user-data address; Hetzner first).
3. Remove what plangOS does not use: openssh-server, cloud-init (but it reads nothing we need: plang fetches user data itself),
   apt/dpkg tooling later (measure first).
4. Shut down, `qemu-img convert` to raw/qcow2/VHD per provider.

**Differences from the PC install (decide/measure):** no LUKS+TPM on Hetzner/DO (no vTPM): disk unencrypted or key by the admin;
no GRUB menu with Windows; no UKI signing unless the provider boots UEFI+SecureBoot; BIOS vs UEFI per provider.

**First test:** QEMU on host with a fake metadata server (the machine reads userdata-url.txt): same announce/admit round as v4.
Then Hetzner for real (rescue + dd + snapshot).

**Needs from Ingi:** a Hetzner account/token for the real test (not now: dev mode).
