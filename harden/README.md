# Hardening for every plangOS edition (kiosk, terminal, cloud image)

Ingi 2026-12-10: remove everything that is not needed; security first. Three lists/rules, applied last in the build:

1. `remove-packages.txt` — apt purge, then `apt-get autoremove --purge`. NOT removed: coreutils, util-linux, dash/bash
   (the admin's `Sh` runs `sh -c`), systemd, iproute2, procps, cryptsetup (PC), network-manager (PC Wi-Fi), kbd and
   console-setup (the terminal screen), ca-certificates, libssl, libicu (plang).
2. `strip-setuid.txt` — take the setuid/setgid bits off with dpkg-statoverride (`find / -perm -4000 -o -perm -2000` must
   list nothing but what is argued for).
3. Settings (no packages): resolved `LLMNR=no` and `MulticastDNS=no`; a sysctl file with `kernel.kptr_restrict=2`,
   `kernel.dmesg_restrict=1`, `kernel.unprivileged_bpf_disabled=1`, `net.core.bpf_jit_harden=2`, `kernel.yama.ptrace_scope=2`,
   `fs.protected_hardlinks=1`, `fs.protected_symlinks=1`, `kernel.kexec_load_disabled=1`, `kernel.sysrq=0`;
   modules blacklisted that nothing needs (usb-storage on cloud, firewire, bluetooth on servers). apt, dpkg,
   unattended-upgrades and the python3 it runs on STAY (the machine updates itself; its timers and 20auto-upgrades stay on).
   Only `apt-listchanges.timer` and `man-db.timer` are masked. Self-updating through a signed image is a later step
   (see todo.md), it does not replace apt for now.

Proof for each edition: boot in qemu, plang listening, admin `Sh` answers, screen right, then
`find / -xdev \( -perm -4000 -o -perm -2000 \) -type f`, `ss -tulpn`, `dpkg -l | wc -l`, `du -sx /` — numbers before and after
in `measure.md`.
