# Cloud image: hardened (2026-12-10, after harden/)

Built with `cloud/build-image.sh` and harden/ (os 3992261 + the self-update change). The numbers come from the boot test in
qemu: a TEST-ONLY probe unit (`--test-serial`) writes them to the serial line 60 s after boot.

| | Before harden (Debian cloud − ssh/cloud-init) | After harden |
|---|---|---|
| packages (dpkg, `ii`) | 292 | **211** |
| root used (build, du -sxm) | 981 MB | **832 MB** |
| `du -sx /` on the running machine | — | **843 MB** |
| image on disk (sparse raw, 3.0 GB) | 1.1 GB | **917 MB** |
| setuid/setgid files | 14 | **0** (`find / -xdev ( -perm -4000 -o -perm -2000 ) -type f` is empty) |
| build time (base downloaded) | 64 s | 93 s |
| qemu start → "Listening on iroh" | 24 s | 26 s |

**Purged** (on remove-packages.txt and installed): apt-listchanges bind9-host curl file groff-base iptables less libc-l10n
libmagic1t64 locales man-db manpages nano netplan.io polkitd reportbug screen socat sudo tcpdump traceroute vim vim-common
vim-runtime vim-tiny wget, plus `autoremove --purge`. sudo needs `SUDO_FORCE_REMOVE=yes`. Without it, its pre-removal
script refuses to go when root has no password: it guards a person who could lose admin rights, and nobody logs in here.

**Kept for self-updates** (Ingi: the machine updates itself): apt, dpkg (mode 755), unattended-upgrades, python3. The
apt-daily, apt-daily-upgrade and dpkg-db-backup timers and 20auto-upgrades stay on. apt-listchanges.timer and man-db.timer
are masked.

**`ss -tulpn` on the running machine:**

| Proto | Address:port | Process | Note |
|---|---|---|---|
| udp | 0.0.0.0:38896, [::]:49776 | plang | iroh: the only service port |
| udp/tcp | 127.0.0.53:53 and 127.0.0.54:53 | systemd-resolved | DNS stub, loopback only |
| udp | 10.0.2.15:68 | systemd-networkd | DHCP client |

There's nothing on 5353 (mDNS) or 5355 (LLMNR), and no other TCP listener.

**sysctl on the running machine:** kptr_restrict 2, dmesg_restrict 1, unprivileged_bpf_disabled 1, yama.ptrace_scope 2,
kexec_load_disabled 1, sysrq 0, bpf_jit_harden 2.

**The test:** user data fetched (GET /userdata.txt 200 at 02:04:26). The screen shows the welcome screen with admin
q2ph2+… (`terminal-test/cloud/cloud-01-1min.png`), clean. Admin Ping/Sh: os checks.

---

# Before hardening: what could still go (measured 2026-12-10)

**Source of the numbers:**

- **Built with:** `cloud/build-image.sh` exactly as committed (Hetzner default `userdata-url`, no `--test-serial`).
- **Inputs:** next4 package and Debian `debian-13-genericcloud-amd64.raw`.
- **How:** the image was mounted read-only and read from outside, then deleted.
- **Raw output:** `measure-raw.txt` next to this file.
- **Nothing was changed** in `build-image.sh`.

## Size

- **Root:** 982 MB used, 292 packages (322 before the build).
- **Image:** 3.0 GB raw, 1.1 GB on disk (sparse).

| Where | MB |
|---|---|
| /usr | 532 |
| /opt/plang | 381 (runtime 271, dotnet 106, app 5) |
| /boot | 42 |
| /var | 24 |
| kernel modules (6.12.121+deb13-cloud-amd64) | 25 |

plang itself is 39 % of the root. Most of what Debian adds is tools for a person at a shell, which this machine doesn't have.

## Biggest packages that plangOS does not use (installed KB)

| Package(s) | KB | Why it could go |
|---|---|---|
| vim, vim-runtime, vim-common, vim-tiny, nano | ~43,000 | editors: no shell |
| python3.13 + libpython3.13-stdlib/-minimal + python3-* (apt, cryptography, requests, yaml, netplan, debian, reportbug, dbus, ...) | ~30,000 | only used by reportbug, apt-listchanges, unattended-upgrades and netplan (see below) |
| locales, libc-l10n | ~20,500 | the console shows plang's own text; C.UTF-8 needs neither |
| grub-pc-bin | 3,171 | BIOS boot parts; the image boots UEFI (keep only if a provider boots BIOS) |
| grub-efi-amd64-unsigned | 9,495 | the signed one boots (Secure Boot); measure before removing |
| libmagic-mgc, file | ~10,200 | the `file` command |
| man-db, manpages, groff-base | ~7,500 | manual pages |
| sudo | 6,709 | nobody to give root to (setuid, see below) |
| tcpdump, traceroute, socat, bind9-host + bind9-libs, wget, curl, ethtool, iputils-ping, screen, bash-completion, less | ~13,000 | network and shell tools for a person |
| reportbug, python3-reportbug, python3-debianbts, apt-listchanges | ~2,500 | bug reports and changelog mail |
| netplan.io, netplan-generator, python3-netplan, libnetplan1 | ~1,500 | cloud-init wrote netplan; networkd now has its own file |
| polkitd + libpolkit-* | ~1,000 | no desktop or user session asking for rights (setuid helper) |
| iptables + libip4tc2/libip6tc2/libxtables12/libnftnl11 | ~2,000 | nothing configures a firewall (keep if plangOS will) |

**Keep:**

- **Kernel, systemd, udev, dbus:** the system needs them.
- **console-setup, kbd, xkb-data:** the font and the UTF-8 console.
- **libicu76, libssl3t64:** plang needs them.
- **ca-certificates:** for https.
- **apt, unattended-upgrades:** security updates.
- **systemd-resolved, systemd-timesyncd:** DNS and the clock.

unattended-upgrades runs on python3. So removing python3 means giving up unattended-upgrades, or keeping a minimal python3 for it.

**Rough total if all of the above go:** about 110–130 MB of the 532 MB in /usr. These are installed sizes; I haven't measured the actual result.

## Network listeners

- **Enabled sockets:**
  - `systemd-networkd.socket`: netlink only, not on the network.
  - `uuidd.socket`: a unix socket, `/run/uuidd/request`.
- **Daemons in the image that open ports:**
  - systemd-resolved: DNS stub on 127.0.0.53/54 only; LLMNR off via `90-plangos.conf`; mDNS left at Debian's default (`#MulticastDNS=yes` in resolved.conf). Your check found nothing on 5355; I haven't checked 5353 (mDNS).
  - systemd-networkd: DHCP client.
  - systemd-timesyncd: NTP client, outgoing only.
- **Not present:** sshd, avahi, dnsmasq, cups, rpcbind, exim and postfix.
- **plang:** opens the only service port, iroh (UDP).

A run-time check with `ss -tulpn` over Sh would confirm this. I only read the image at rest.

## setuid / setgid files

| File | Mode | Package | Needed? |
|---|---|---|---|
| /usr/bin/sudo | 4755 | sudo | no (no sudoers user) |
| /usr/bin/su | 4755 | util-linux | no shell to use it from |
| /usr/bin/passwd, chfn, chsh, gpasswd | 4755 | passwd | no person changing a password |
| /usr/bin/chage, expiry | 2755 shadow | passwd | same |
| /usr/bin/newgrp | 4755 | login | no |
| /usr/bin/mount, umount | 4755 | mount | only a user would need setuid mount; root and systemd don't |
| /usr/lib/polkit-1/polkit-agent-helper-1 | 4755 | polkitd | no polkit agent |
| /usr/lib/dbus-1.0/dbus-daemon-launch-helper | 4754 root:996 | dbus | dbus system bus activation (keep dbus; the bit could be checked) |
| /usr/sbin/unix_chkpwd | 2755 shadow | libpam-modules-bin | PAM password check (the systemd-run screen uses PAM? no PAMName in the terminal screen.json) |

You can't remove passwd, mount, util-linux or login, because they're essential packages. Instead the bits can be taken off with `dpkg-statoverride --update --add root root 0755 <file>`, which survives upgrades. sudo and polkitd can be purged.

No file capabilities were found (`getcap -r /usr` came back empty).

## Enabled units worth a look

- **Timers for a person at a shell:** apt-listchanges.timer, man-db.timer, dpkg-db-backup.timer, e2scrub_all.timer.
- **grub-common.service:** a boot-success flag; harmless.
- **keyboard-setup.service:** console keymap; harmless.
- **systemd-network-generator.service:** reads network settings from the kernel command line; unused.
- **remote-fs.target:** no remote file systems.
