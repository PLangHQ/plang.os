# plangOS cloud image

`build-image.sh` turns Debian 13's official *genericcloud* image (amd64, raw) into a plangOS terminal-edition server image:
plang in `/opt/plang`, plangOS's apps in `/var/lib/plangos`, `plangos.service`, the terminal screen on the first console,
the console font with half blocks: what `Stage-Debian.ps1`'s `late.sh` does for `-Edition terminal`.

## Run

As root on Linux (losetup with partition scan, chroot, network for apt; KVM only for testing):

```
sudo ./cloud/build-image.sh --package plang-linux-x64.tar.gz --sources . --out plangos-cloud.raw
```

| Parameter | Default | |
|---|---|---|
| `--package` | (required) | the plang package (runtime, dotnet, app) as for the payload |
| `--sources` | (required) | a v0.1 checkout; `crypt/plangos-console.psf.gz` is taken from it |
| `--out` | `plangos-cloud.raw` | the image made |
| `--base` | downloaded next to `--out` | Debian's `debian-13-genericcloud-amd64.raw`, checked against its SHA512SUMS |
| `--userdata-url` | `http://169.254.169.254/hetzner/v1/userdata` | written to `/var/lib/plangos/service/userdata-url.txt` |
| `--user` | `plangos` | the person's account (no shell, no sudo); the screen runs as it |
| `--qcow2` | off | also write a compressed `.qcow2` |
| `--test-serial` | off | **test only**: the journal on ttyS0, plus a probe (ss, setuid, packages, size, sysctl) 60 s after boot |
| `--harden` | `<sources>/harden` | the folder with `remove-packages.txt` and `strip-setuid.txt` |
| `--keep-tools` | off | debugging: skip the package purge (the setuid bits and settings still apply) |

## Hardening (applied last, harden/README.md)

The steps, in order:

1. **Purge:** `remove-packages.txt` is purged, then `autoremove --purge`. An apt simulation runs first: if a package
   that must stay would go with it, the build stops instead of forcing.
2. **setuid/setgid off:** the bits in `strip-setuid.txt` come off with `dpkg-statoverride` (an update can't put them back).
3. **Settings:** sysctl and the module blacklist, and resolved without LLMNR or mDNS.

**The machine updates itself:** apt, dpkg, unattended-upgrades and python3 stay, with their timers on.
`SUDO_FORCE_REMOVE=yes` lets sudo go: no root password, and nobody logs in.

## What the machine does

There is no installer to give it `admin-preset.json`. Instead the service reads `userdata-url.txt` and fetches the provider's
user data every 30 s (5 s timeout). The owner puts the `admin-preset.json` text there:

```
{"identity": "<admin's identity>", "address": "<admin's iroh address>"}
```

The machine then announces itself to that admin, and is admitted with no question screen.

## What is not in it (the PC install has these)

- **No disk encryption.** No LUKS, TPM unlock or signed UKI: Hetzner and DigitalOcean give no (v)TPM.
- **No boot menu changes.** No Windows entries, no GRUB lock.
- **No Wi-Fi, no cage/Chromium.**

## What is removed from the Debian image

- **Remote login:** openssh-server, openssh-client and openssh-sftp-server, plus `/etc/ssh` and `/root/.ssh`.
- **cloud-init:** cloud-init, cloud-guest-utils and cloud-initramfs-growroot, plus `/etc/cloud` and `/var/lib/cloud`.
- **Login paths:**
  - getty, autovt, serial-getty, console-getty, debug-shell and ctrl-alt-del are masked.
  - logind has no automatic virtual terminals.
  - SysRq is off.
  - The root account is locked.
  - The person's account has `/usr/sbin/nologin` and is not in sudo.

Network without cloud-init: `systemd-networkd` with DHCP on every wired interface (`80-plangos-dhcp.network`).
The console is set to UTF-8 (`CHARMAP="UTF-8"`, `CODESET="Lat15"`; Debian's cloud image ships 8-bit ISO-8859-15), and resolved
answers no LLMNR (port 5355). `machine-id` is emptied, so every server makes its own on the first boot.

## Per provider

`qemu-img convert -O qcow2|vpc|vmdk` as the provider wants. Hetzner: boot the rescue system, `dd` the raw image onto the
disk, snapshot.
