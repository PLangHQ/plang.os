# Report: USB-less unattended Debian install from Windows

Handoff for a bot with a real dev environment (WSL/Linux, QEMU, ideally Windows or Hyper-V). Goal: **test, fix and harden** two scripts that were written but never run end to end.

## TL;DR

- Goal: from a running Windows PC, with no USB stick, install a minimal Debian that boots into **Chromium only** (no desktop environment), asking nothing during the install.
- Method: a PowerShell script (`Stage-Debian.ps1`) shrinks C:, makes a small FAT32 partition, copies Debian's hd-media installer + netinst ISO + offline apt repo + generated preseed onto it, and adds a **one-time** firmware boot entry. Debian installs into the free space only, reusing the Windows ESP.
- A Bash script (`build-payload.sh`, run in Debian/WSL) builds the payload (ISO, installer kernel/initrd, offline repo).
- **Status: untested end to end.** Only algorithms and syntax were checked (see section 5). First test must be in a VM.
- Priority for the tester: the partitioning step. A mistake there can destroy Windows.

## 1. Requirements (from the user, Ingi)

- Windows machine + Linux ISO; wants: download, unpack to a partition, reboot, boot into Linux, no USB.
- Distro: **Debian**, smallest possible. GUI = **Chromium, nothing else**.
- Locale, keyboard, timezone: take from Windows. Ask in Windows for what Windows doesn't know.
- WiFi: asked in the PowerShell script. Passphrase must be stored as the Linux-side hash (WPA PSK = PBKDF2-HMAC-SHA1, 4096 rounds, 32 bytes, hex), not plaintext. Same for the user password (SHA-512 crypt, `$6$`).
- Disk: only work out how much space is left, ask how much to use. **Be careful** with Windows.
- Installer ISO must work **without WiFi/network**, but stay minimal.
- Test on a spare machine.

Preferences from the user: terse and technically precise answers; honest critique over validation; SQLite if a DB were needed; C#/TypeScript otherwise (not relevant here).

## 2. Architecture

```
WSL/Debian:  build-payload.sh  ->  payload/
                                     debian.iso          stock netinst (base, kernel, grub, shim, os-prober)
                                     vmlinuz, initrd.gz  hd-media installer (iso-scan finds debian.iso)
                                     repo/               flat apt repo: chromium, cage, NM, firmware + closure
                                     EFI/ boot/grub/ .disk/   UEFI boot files from the ISO
                                     packages.txt, MANIFEST

Windows:     Stage-Debian.ps1  -Payload payload
               asks questions, hashes secrets, shrinks C:, creates FAT32 "LINSTAGE",
               copies payload + generated files, bcdedit one-time boot entry

Reboot ->  firmware -> \EFI\boot\bootx64.efi (Debian signed shim/grub) on LINSTAGE
        -> grub.cfg: linux /vmlinuz auto=true preseed/file=/hd-media/preseed.cfg iso-scan/filename=/debian.iso
        -> d-i (hd-media) mounts LINSTAGE at /hd-media, loop-mounts debian.iso at /cdrom
        -> partman/early_command: sh /hd-media/early.sh   (find Windows disk, check free space, else reboot)
        -> partman: biggest_free + expert recipe (reuse ESP, one ext4 /), base install from ISO
        -> preseed/late_command: sh /hd-media/late.sh     (install chromium+cage from /hd-media/repo, wifi, autologin, grub)
        -> reboot -> GRUB (Debian first, Windows via os-prober) -> tty1 autologin -> cage -> chromium
Windows later: Stage-Debian.ps1 -Cleanup  (removes LINSTAGE + BCD entry, extends C: into the hole)
```

Disk layout after: `[ESP][MSR][C:][LINSTAGE (FAT32)][Debian / (ext4)][Recovery...]`. LINSTAGE sits directly after C:, Debian root in the free region after it.

## 3. Files

| File | Where it runs | Notes |
|---|---|---|
| `build-payload.sh` | root on Debian/Ubuntu/WSL, needs internet | `apt install debootstrap xorriso apt-utils curl cpio debian-archive-keyring`. Detects suite from the ISO's `/.disk/info`. |
| `Stage-Debian.ps1` | elevated PowerShell on Windows, UEFI + GPT | Params: `-Payload -SourceDrive -KeepFreeGB(15) -DryRun -NoConfirm -SuspendBitLocker -Reboot -Cleanup`. Templates for preseed/early.sh/late.sh/grub are single-quoted here-strings in the script (`$TplPreseed`, `$TplEarly`, `$TplLate`, `$TplWifi`, `$TplGrub`, `$TplGrubStub`) with `@@TOKEN@@` placeholders. |

Generated on LINSTAGE: `preseed.cfg`, `early.sh`, `late.sh`, `boot/grub/grub.cfg`, `EFI/boot/grub.cfg`, `EFI/debian/grub.cfg`, `linstage.id` (marker used by grub `search` and by `-Cleanup`). All written LF, UTF-8 no BOM.

## 4. Key design decisions (and why)

1. **hd-media + iso-scan, not extracted ISO.** `cdrom-detect` only scans optical/USB devices; an internal-disk partition with extracted files is not detected. hd-media's `iso-scan` finds `debian.iso` on any partition. Preseed is read from `/hd-media/preseed.cfg`.
2. **Stock netinst + local flat repo, installed in `late_command`.** Base system comes from the ISO (no network). Chromium/cage and their dependency closure come from `repo/`, installed via `in-target apt-get -o Dir::Etc::sourcelist=/etc/apt/linstage.list -o Dir::Etc::sourceparts=- ... install`. Repo is `[trusted=yes]` (unsigned flat repo with Packages.gz + Release).
3. **Repo closure** is computed in a `debootstrap --variant=minbase` chroot with `apt-get install --download-only --no-install-recommends`, plus `--reinstall --download-only` of everything in the base so apt can upgrade a base lib if a newer chromium needs it (version skew between ISO point release and current security updates).
4. **Kernel ABI check** in `build-payload.sh`: hd-media initrd modules dir vs the `kernel-image-*-di` udeb on the ISO. Mismatch -> "no kernel modules found" late in d-i, so the build aborts.
5. **GUI** = `cage -s -- chromium --ozone-platform=wayland`, started from `~/.bash_profile` on tty1 after getty autologin (`/etc/systemd/system/getty@tty1.service.d/autologin.conf`). Keyboard layout passed to cage via `XKB_DEFAULT_*` from `/etc/default/keyboard`. Closing Chromium ends cage, getty relaunches it.
6. **WiFi**: NetworkManager keyfile `linstage-wifi.nmconnection` with `ssid=` as decimal byte list and `psk=` as 64-hex (no plaintext). `cfg80211 ieee80211_regdom=<country>` set. WPA3-SAE is not supported (needs a passphrase, not a PSK).
7. **Password**: `d-i passwd/user-password-crypted` with `$6$` hash from an embedded C# SHA-512-crypt implementation. Root login disabled.
8. **Partitioning safety**:
   - Windows side: refuses if disk already has >1 GB unallocated (so `biggest_free` can't pick another hole), keeps `KeepFreeGB` free, requires GPT/UEFI, refuses with BitLocker on unless `-SuspendBitLocker`.
   - Installer side: `early.sh` derives the disk from the mount source of `/hd-media`, sets `partman-auto/disk`, and **reboots without writing** if the largest free region < 90% of requested.
   - Default pauses at partman's "write changes?" screen. `-NoConfirm` adds the confirm answers.
9. **One-time boot**: `bcdedit /copy {bootmgr}` entry pointing at `\EFI\boot\bootx64.efi` on LINSTAGE, activated with `{fwbootmgr} bootsequence`. Windows stays default.
10. **Clock**: `clock-setup/utc false` (local RTC) so Windows/Linux agree.
11. **Fast Startup off** (`powercfg /h off`) so NTFS isn't left hibernated.
12. Timezone: `TryConvertWindowsIdToIanaId` (PS7) else CLDR `windowsZones.xml` from GitHub, else `UTC`; always confirmed at the prompt. Keyboard: Windows KLID -> xkb table (about 35 layouts). Locale from `Get-Culture`.

## 5. What has and has not been verified

**Verified (in a Linux sandbox, Python + shell only):**
- SHA-512 crypt reference implementation == `openssl passwd -6` for ASCII, UTF-8, 70-char and 129-char passwords, short salt; also matches the glibc spec vector `"Hello world!"` / `saltstring`.
- WPA PSK: hashlib PBKDF2 == hand-rolled HMAC loop; matches the IEEE vector (`password`/`IEEE` -> `f42c6fc5...a12e`); works for SSIDs shorter than 8 bytes (why `Rfc2898DeriveBytes` was not used).
- The C# `Order` table in the script equals the verified Python table (63 entries).
- Rendered preseed (both confirm variants) passes `debconf-set-selections -c`.
- `early.sh`, `late.sh` (with/without WiFi) pass `dash -n`; `build-payload.sh` passes `bash -n`.
- `early.sh` disk-name regex and parted/awk free-space parsing tested on samples (`nvme0n1p5`, `sda12`, `mmcblk0p3`, ...).
- All template tokens are filled (no leftover `@@X@@`).

**NOT verified (everything else):**
- The PowerShell script has never been parsed or run (no pwsh in the sandbox; executing a downloaded pwsh was blocked).
- The C# port has never been compiled (the script self-tests it at startup and aborts on mismatch, but that has not run).
- `build-payload.sh` never ran (Debian mirrors unreachable from the sandbox; `raw.githubusercontent.com` was reachable).
- No installer run at all: preseed loading, partman behaviour, `late.sh`, GRUB, cage/chromium start, WiFi.
- No Windows-side disk operations (`Resize-Partition`, `New-Partition -Offset`, `bcdedit`).

## 6. Highest-risk assumptions (check these first)

| # | Assumption | If wrong | How to check |
|---|---|---|---|
| 1 | `preseed/file=/hd-media/preseed.cfg` is readable (hd-media mounted early enough) | installer asks questions interactively (safe) | boot in VM, watch whether language/keyboard questions appear |
| 2 | `partman-auto/init_automatically_partition select biggest_free` is a valid choice ID | partman asks which method | d-i alt-consoles / syslog, `debconf-get` |
| 3 | Expert recipe with `$reusemethod{ } method{ efi }` reuses the existing ESP and creates only `/` | second ESP created, or no `/boot/efi` -> grub-install fails | pause screen (default) shows the table before writing |
| 4 | Largest free region is the one after LINSTAGE | Linux lands elsewhere | disk layout before/after |
| 5 | `parted`, `awk`, `sed` BRE `\{0,1\}`, `debconf-set`, `reboot -f` exist in the d-i busybox environment | free-space check skipped (parted) or script bails | run lines of `early.sh` in d-i shell |
| 6 | `/hd-media` stays mounted during `late_command` | repo copy fails | `/target/var/log/linstage.log` |
| 7 | `apt-get -o Dir::Etc::sourceparts=-` with a `[trusted=yes]` flat repo works (needs `Release` + `Packages.gz`) | chromium not installed | `linstage.log`; `late.sh` warns if `/usr/bin/cage` or `chromium` missing |
| 8 | Dependency closure from a fresh minbase chroot is enough for the ISO's d-i base | unmet dependencies | `linstage.log` |
| 9 | `EFI/boot/bootx64.efi` exists in the ISO tree and signed grub reads `EFI/boot/grub.cfg` (stub does `search --file /linstage.id`) | firmware boots nothing / grub prompt | VM with OVMF |
| 10 | hd-media kernel is acceptable under Secure Boot | "bad shim signature" | test with SB on and off |
| 11 | grub 2.12 default `GRUB_DISABLE_OS_PROBER`; late.sh appends `=false` | Windows missing in menu | `/boot/grub/grub.cfg` after install; firmware still has Windows Boot Manager entry |
| 12 | cage runs as an autologin tty1 user (logind seat via `libpam-systemd`, `dbus-user-session`) | black screen / cage exits | `journalctl`, run `cage -- chromium` manually |
| 13 | NM accepts `psk=<64 hex>` and `ssid=<byte list>` keyfile | no WiFi | `nmcli connection show linstage-wifi` |
| 14 | `bcdedit /copy {bootmgr}` + `device partition=X:` + `path` boots a non-Windows EFI app; `bootsequence` is one-shot | entry ignored | firmware boot menu fallback; `bcdedit /enum firmware` |
| 15 | `New-Partition -Offset ... -Size ... -AssignDriveLetter`, `Get-Disk.LargestFreeExtent`, `Format-Volume FAT32` behave as used | script throws after the shrink | Hyper-V Windows VM |
| 16 | Windows PS 5.1 compatibility (C# 5, no `??`, `[xml]` cast of CLDR file with DOCTYPE) | script fails at start | run under both 5.1 and 7 |

## 7. Suggested test plan

**Stage A, static (no VM).**
- `pwsh`: parse (`[System.Management.Automation.Language.Parser]::ParseFile`) and PSScriptAnalyzer; load only the `Add-Type` block and the `Fill`/`Write-Lf` helpers; assert the two self-test vectors; run the hash functions against `openssl passwd -6` and `hashlib.pbkdf2_hmac` for random inputs (including non-ASCII, 8-63 char WiFi passphrases, SSIDs of 1-32 bytes).
- Run `-DryRun` on a Linux pwsh with Windows cmdlets mocked, or extract the template block and render with sample values (see the checks done in section 5). Run `shellcheck` on the rendered `early.sh`/`late.sh` and on `build-payload.sh`.

**Stage B, payload build.** Run `build-payload.sh` in a Debian container/WSL. Check: ISO checksum verified, ABI message, `repo/` has `Packages`, `Packages.gz`, `Release`, size sane (hundreds of MB), no file >= 4 GB. Offline test: debootstrap a base, mount/copy `repo/`, `apt-get install chromium cage` using only that repo with the network off. Record which packages the closure is missing (compare against the real netinst base, not only minbase).

**Stage C, installer in QEMU/OVMF (most valuable).**
- Build a GPT disk image: ESP (FAT32, with a fake `\EFI\Microsoft\Boot\bootmgfw.efi`), MSR, NTFS "C:" with known files + checksum, FAT32 `LINSTAGE` populated like the script does (use `Write-Generated` output or render the templates), and a trailing free region of N GB. Boot with OVMF (test Secure Boot variants), emulating the post-bcdedit state by booting `\EFI\boot\bootx64.efi` on LINSTAGE directly.
- Run with `-NoConfirm`-style preseed and the default pause variant. Pass criteria: installer never asks anything except (optionally) the final write confirmation; only the free region changes (ESP and NTFS partitions byte-identical apart from new ESP files); Debian boots; GRUB lists Debian + Windows; autologin starts cage + chromium; `/var/log/linstage.log` is clean; hostname, user, locale, keyboard, timezone as configured; NM keyfile mode 600 and loads.
- Negative tests: free region too small (expect reboot, no writes); two disks (installer picks the one holding LINSTAGE); NVMe vs SATA vs virtio naming; ISO and hd-media kernel ABI mismatch.

**Stage D, Windows side (Hyper-V Gen2 VM with Windows 11, TPM/Secure Boot on).** Run `-DryRun`, then a real run with `-SuspendBitLocker` when BitLocker is on; verify partition table, `bcdedit /enum firmware`, boot into the installer once, then Windows by default; run `-Cleanup` after the install and confirm C: regains the space and Debian is untouched. Test on PS 5.1 and PS 7, English and Icelandic Windows.

**Stage E, real hardware**, only after A-D pass, on a spare machine.

## 8. Acceptance criteria

1. No question is asked during the install in `-NoConfirm` mode; exactly one (the partman write confirmation) in default mode.
2. Windows partitions are untouched by the Linux install; Windows still boots after Debian is installed and after `-Cleanup`.
3. Boot lands in Chromium (full UI, not kiosk mode) with no other GUI application installed.
4. WiFi connects at first boot using only the stored hex PSK.
5. No plaintext password or WiFi passphrase appears on LINSTAGE or in `/var/log/installer`.
6. `-Cleanup` leaves no LINSTAGE volume, no BCD entry, no state file.

## 9. Debugging cheat sheet

- d-i consoles: Alt+F2 (shell), Alt+F4 (syslog). `/var/log/syslog`, `debconf-get <question>`, `cat /proc/mounts`.
- After install: `/var/log/linstage.log` (late.sh trace), `/var/log/installer/`.
- `early.sh` logs to `/dev/console` and syslog with the prefix `LINSTAGE:`.
- If the installer asks something unexpected, note the question ID (`debconf-get` / syslog) and add a preseed line for it.
- Preseed template is in `$TplPreseed`; remember `@@PARTMAN_CONFIRM@@` is the only interactive-vs-unattended switch for partitioning.

## 10. Known limitations and open questions

- UEFI + GPT only; x86-64 only; BIOS/legacy not handled.
- ESP size is whatever Windows created (often 100 MB): GRUB + shim fits, but check free space on small ESPs.
- Keyboard variants are mostly dropped; only `us-intl` and Swiss French are mapped.
- Locale must exist in d-i's supported list; exotic Windows cultures may trigger a locale question.
- No swap, no encryption, no LVM by design.
- Chromium is the Debian package (snap-free); no audio stack, no GPU firmware beyond AMD + the listed WiFi firmware. Add packages via `PKGS`/`FW` env vars in `build-payload.sh`.
- Debian 13 "trixie" is assumed current stable (suite is auto-detected from the ISO); behaviour on a newer stable is untested.
- Open: should the staging partition self-delete from Linux (`late.sh`) instead of requiring `-Cleanup` in Windows? Currently not, because Windows must extend C: anyway.

## 11. What to report back

For each stage: pass/fail, the exact error text, the d-i question ID if one appeared, and a patch (unified diff) against `Stage-Debian.ps1` / `build-payload.sh`. Highlight anything that touched a partition other than the free region.
