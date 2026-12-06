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

## PLang for v0.1: the coder's current release, not built from source (Ingi, 2026-12-05)
/shared/coder-v1/releases (main, v1): current = 0.1.19.179-cb66b74; assemble base-N + delta.zip. Assembled in
scratch, checksums match RELEASE.md, `plang --version` runs here. It is framework-dependent: the machine needs
.NET 10 + ASP.NET Core runtime (add to the payload, checksum-pinned). 271 MB, of which .playwright 158 MB (not
needed for the desktop). iroh native library included. build-plang.sh (runtime2 from source) is to be replaced.
The desktop goal must be rewritten as a v1 goal and built with the v1 builder (needs an LLM key).

## Kiosk notes from Heilsumynd (Windows tablet, Chrome for Testing), 2026-12-05
- Translate bar: they fixed it with profile preferences (their Chrome read no managed policy); Debian Chromium
  should obey TranslateEnabled=false (unverified). Page also marked translate="no"/notranslate. Consider --lang.
- Network gone: Chromium's error page has no way back -> an own offline page with Wi-Fi choice (needed for iroh too).
- Local Network Access prompt: a public https page calling http://127.0.0.1.
- Touch: ignore taps ~450 ms after buttons change (ghost clicks); no OS keyboard (own on-screen keyboard);
  pinch/swipe unverified.
- Sleep/screen off, crash restart (ours: Restart=always), unattended reboot times, persistent browser profile
  (plang identity may live in it), self-hosted assets only, a kiosk log.

## PlangOS is an OS, not a kiosk machine (Ingi, 2026-12-05)
Screen sleep and the like stay at their defaults. Chromium still starts in kiosk mode. Heilsumynd's kiosk-machine
notes (sleep, reboot times, ghost taps, own keyboard) are not requirements here.

## Run 18 (aa2e301, CPU drawing): desktop painted whole in 6/6 reboots
(before: 2 of 3, one broken.) The mouse pointer is gone from the screenshots with pixman; added
WLR_NO_HARDWARE_CURSORS=1, not yet run. Encryption's first step (/boot split) held in runs 17-18.

## PLang main in the install (2026-12-05)
build-plang.sh packs the coder's release (0.1.19.179), Microsoft's ASP.NET Core 10.0.15 (sha512 pinned) and
plangos/app (built with the v1 builder; LLM key fetched once from the vault with Ingi's yes, kept only in a
throwaway .db, deleted; the committed .pr hold no key). Runs here with a stand-in cage from a root-owned app dir
where only .db is writable. The v1 builder asks for a Typesafe key first: never pipe another key into its prompt.

## Run 19: PLang main starts the desktop (seen: puffin and pointer)
plang (0.1.19.179, .NET 10.0.15) -> cage -> chromium; every other criterion holds; payload 1.3 GB.
Next: plang .180 can drive the system Chromium itself (`use browser "//usr/bin/chromium"`, coder). Chromium still
needs cage: Desktop starts cage with a second plang in it that opens the page. Build needs the OpenAI key
(`--decider=off` skips Typesafe, per me/builder; to verify with a fake first).

## PLang .180 drives the system Chromium (2026-12-05)
Desktop: cage -> a second plang; Browser: plang opens the page itself with `use browser "//usr/bin/chromium"`
(Playwright), then sleeps. Built in os's private workspace (~/plang-build, dot-free path: plang skips dot folders);
the key was fetched once, stored in the app's settings only for the build, then deleted and vacuumed.
First build of the navigate step came out without a url and with "--ozone-platform=wayland" as a switch name:
check the .pr after every build.
Vault event (events/BuilderEvents -> KeyFromVault): fires and reaches the fetch step; the fetch itself is unproven
(no approval left to try it).
Risks to see in the VM: DeveloperToolsAvailability=2 and URLBlocklist "*" against Playwright; an automation infobar.

## Run 20 and the full C: drive (2026-12-05)
Run 20 (plang .180 drives Chromium): process tree plang -> cage -> plang -> node (Playwright) -> chromium, but the
screen is all white. The inner plang's output is captured by the outer `run terminal`, so its errors aren't in the
journal. Cause unknown; next run reports Chromium's command line and what plang kept.
The VM runs filled Windows' C: through WSL's disk and stopped WSL and every session. vm-test now needs 15 GB free
and removes its disk. The private build workspace (~/plang-build) did not survive the restart: the vault event
and its identity setup must be redone at the next goal build.

## The white screen: found and fixed (2026-12-05)
DeveloperToolsAvailability=2 in the Chromium policy: plang drives the browser through the developer-tools protocol;
with it, Chromium starts and launch never returns. Reproduced locally (plang + Playwright's Chromium under Xvfb in a
user namespace) and bisected: that rule alone. Replaced by blocking devtools:// and chrome:// by address; VM test now
presses F12 / Ctrl+Shift+I / J and screenshots. plang .184 (coder) keeps Chromium's sandbox on for non-root:
verified locally, no --no-sandbox. Payload plang tar sha256 2957d8ad...
Run 23: puffin desktop on PlangOS itself. F12 / Ctrl+Shift+I/J: no developer tools, but Chromium shows a "DevTools not
allowed" box with OK. The --no-sandbox count ran before the browser was up (empty input): measurement fixed, run 24.
Run 24: 10 chromium processes, 0 with --no-sandbox: the sandbox is on in PlangOS. Open: Chromium's "DevTools not
allowed" box on F12; take plang .185 (launch timeout, BrowserStartTimeout) at the next packaging.

## Disk encryption: the module (2026-12-06), tested in a throwaway VM here
crypt/ = a dracut module "plangos" (replaces the initramfs-tools Windows hooks): plangos-boot.sh runs before the root is
touched. plangos.windows -> BootNext Windows. plangos.crypt=<PARTUUID>: first start: make a 32-digit recovery key,
show it, make the person type its last group, choose TPM alone or PIN+TPM, then e2fsck, resize2fs -32M,
`cryptsetup reencrypt --encrypt` (the recovery key IS the disk's first key: no temporary key on disk, a power cut
resumes with the key on paper), open, systemd-cryptenroll tpm2 (PCR 7). Later starts: systemd-cryptsetup with the chip
(PIN asked by the script, headless=1), else the recovery key. No TPM: the disk stays unencrypted with a warning.
Tested in a Debian 13 guest (QEMU without KVM + swtpm, in the box): no chip -> warning and normal start; chip + PIN ->
root on LUKS2, token systemd-tpm2 with PIN, key file gone. Not yet tested after the fixes: unlock at startup (PIN, wrong
PIN, chip changed -> recovery key), power cut in the middle, chip alone. Lost once to a restart: commit as you go.
Known: PCR 7 alone with an unencrypted /boot: a changed initrd is not detected (signed UKI is the next step);
reencrypt prints no progress with --batch-mode (removed).

## Run 29 (2026-12-06): disk encryption works on the real install path
ENCRYPT=1 QUICK=1 (swtpm, serial typed into): first start shows the recovery key, the test answers, root partition
(vda7, 8.6 GB) becomes crypto_LUKS with ext4 inside, desktop comes up; boot 3: the chip unlocks without a question.
Windows partitions and bootmgfw.efi unchanged. Fixes on the way: root device found in the installer (in-target gave no
output), no 60 s wait for a TPM that is not there (ACPI table TPM2), console=ttyS0 on the kernel line in the VM test.
Own rig (test/rig, QEMU without KVM + swtpm, in the box) for PIN / wrong PIN / new chip / power cut: the rig image kept
/boot in the root and qcow2 lost data when QEMU was killed: both were test faults (separate /boot, raw disk now).
Open: unencrypted /boot + PCR 7 only: a changed initrd is not detected (signed UKI / measured initrd is the next step);
TPM-less machines stay unencrypted with a notice; the recovery key is not offered again later; BitLocker key.

## Rig results (2026-12-06, test/rig/encrypt-test.sh): ALL PASSED (13 checks)
Power cut in the middle of the encryption -> recovery key asked -> repair + resume -> boots, root on LUKS, no key file;
chip alone unlocks; a different chip -> recovery key -> chip set up again with a PIN; wrong PIN refused, right PIN
unlocks; recovery key typed with spaces unlocks. Bugs found by the rig: "Device requires reencryption recovery. Run
repair first." (repair when the resume asks), no 60 s wait for an absent TPM. Test-rig faults (not the module): /boot in
the root of the cloud image, qcow2 losing data when QEMU is killed, two runs at once, refresh that failed silently.
Next: signed UKI / measured initrd (unencrypted /boot), then the remote admin over iroh.

## Next: the chip trusts what the machine itself signs (Ingi, 2026-12-06: updates stay automatic, the OS signs)
Problem: /boot is unencrypted and the chip is bound to PCR 7 only: a swapped initrd (which asks for the PIN/key) is not
noticed. Hash-only binding breaks at every kernel/initrd update (unattended-upgrades is on). Design:
- first start after the encryption, in the running (unlocked) system: make a signing key pair; the private key lives on the
  encrypted root (root-only), the public key goes into the chip's policy.
- kernel + initrd + cmdline = one UKI (dracut --uefi / ukify), its PCR 11 value predicted and signed (.pcrsig/.pcrpkey);
  the chip is enrolled with `--tpm2-public-key-pcrs=11` (+ PCR 7): it unseals only for a UKI signed by our key.
- a kernel-postinst hook (and dracut hook) rebuilds + signs the UKI after every update: nothing to re-enroll.
- boot: firmware/GRUB starts the UKI from the ESP/boot partition; the Windows choice (GRUB entry -> BootNext) must survive.
- test: rig on UEFI (OVMF) + swtpm: swap the initrd in /boot -> the chip must refuse and the recovery key be asked.
Open questions: GRUB chainloading a UKI keeps PCR 11 measurements? (systemd-stub measures, yes); how the module's
chip_unlock passes tpm2-signature; Debian trixie ukify/systemd-ukify + systemd-stub packages in the offline repo.
Checked (2026-12-06): Debian trixie has systemd 257.13: systemd-ukify (needs python3-pefile, python3-zstandard), systemd-boot-efi
(the stub linuxx64.efi.stub), sbsigntool. All four go into the payload PKGS. systemd 257 can sign the PCR 11 prediction
(ukify --pcr-private-key/--pcr-public-key) and systemd-cryptenroll takes --tpm2-public-key=<pem> --tpm2-public-key-pcrs=11.
Steps: 1 rig on UEFI+OVMF+swtpm (today BIOS GRUB); 2 build UKI + sign in the running system; 3 enroll against the key; 4 module
unlock passes the signature from the UKI (systemd-cryptsetup does it: tpm2-signature= from /.extra or the stub's .pcrsig);
5 tamper test: change the initrd in /boot -> chip refuses -> recovery key.

## Updates and the root program (Ingi 2026-12-06; builder/coder answers)
- Updates: no unattended-upgrades/apt timers. `plangos.service` becomes a ROOT plang app: `- every day at 3am, call goal Update`
  + `- start scheduler` (ScheduleModule, cron in UTC = Reykjavik time). Goal Update: apt update/upgrade, rebuild + sign the UKI
  (key on the encrypted root, root-only), check, keep the old UKI until the new one has booted, tell Desktop "restart waiting".
- Desktop (plang Desktop, Chromium, cage) runs as the user, started by the root app: `start terminal "setpriv" --reuid .. plang Desktop`
  (or runuser; no `as user` in TerminalModule; coder will build it only if setpriv proves brittle).
- Root <-> Desktop: named pipe (NamedPipe.md): Desktop listens, root `tell named pipe` (pipe is mode 600, owner only; root can always
  write); Desktop's requests are fetched by root through a goal that returns a queue. UNTESTED across users: builder tests and writes a pattern.
- No "idle" trigger in the scheduler: only intervals, cron, nextRun.
Builder tested (0.1.19.196, pattern /shared/builder-v1/repros/root-user-pipe/ + Documentation/patterns/RootAndUserApp.md): root app starts
Desktop via runuser (write to %!app.desk%, NOT %desk%: a plain variable stops the process silently), scheduler works, Desktop listens on a
named pipe and root reaches it, BUT the reply pipe is created by root (mode 600) so Desktop cannot answer: PipeTimeout 504 across users.
=> the stdio transport (coder: GoalCallHandler core + `start listening on stdio` / `call goal X in %terminal%` / `in parent`) is needed.
Coder 0.1.19.197-64c4682: stdio plang<->plang (GoalCalls.cs core, TerminalModule/ProcessChannel.cs, 0x1E lines, no signature): parent
`start terminal plang ..., on incoming call AllowChild, write to %!app.desk%`, `call goal X in %!app.desk%`; child `start listening on stdio, on incoming
call Allow`, `call goal Y in parent`. The child must be held in %!app.<name>%. Not tested: runuser child (builder retests). Take in the next runtime package.
Rig UEFI (OVMF 4M + swtpm) works: q.sh UEFI=1 (SECBOOT=1); fresh image boots with /sys/firmware/efi and /dev/tpmrm0; trixie packages install in it.
Builder 0.1.19.197 retest (runuser child as user pt): stdio both ways WORKS; named pipe across users works now too. Trap: `call goal X in %!app.desk%` does not build
(CallGoalModule): `- set %terminal% = %!app.desk%` then `in %terminal%`. Pattern: Documentation/patterns/RootAndUserApp.md, repro /shared/builder-v1/repros/root-user-pipe/. Use stdio for plangos.
UKI step 2 works in the rig (UEFI+swtpm, test/rig/uki-try.sh): key pair in /etc/plangos/keys (root 600), `ukify build --linux --initrd (dracut --no-hostonly)
--cmdline --pcr-private-key/--pcr-public-key --phases enter-initrd` -> /boot/efi/EFI/Linux/plangos.efi (55 MB), firmware entry "PlangOS UKI" first in BootOrder; booted:
cmdline from the UKI, /run/systemd/tpm2-pcr-signature.json + tpm2-pcr-public-key.pem present, PCR 11 set.
Next: (3) enrolment against the public key must happen where the policy for the INITRD phase holds: the signature covers phase enter-initrd, so unsealing works only inside
the initrd (module), not in the running system. Open: PIN case (re-enrol needs the PIN again: ask once in the initrd after the first start, or enrol with the public key
already at first start by building the UKI + key in the INSTALLER late.sh before the first boot).
Coder 0.1.19.198-7c3f304: the stdio call is now SIGNED with the caller's identity (Ingi chose b): gate and goal get %Identity% (parent sees the child's, child the parent's);
unsigned/wrong signature -> 401. Update parent and child together. `call goal X in %!app.x%` now builds as the terminal module.
Services plan (Ingi asked): plang takes over updates (apt-daily*, unattended-upgrades) + fstrim; switch off man-db, dpkg-db-backup, apt-listchanges, e2scrub; keep timesyncd,
dbus, journald, logind, udevd, resolved, NetworkManager, wpa_supplicant.

## Windows + iroh firewall (coder, asked by Ingi to be written down)
On a network Windows calls Public the firewall drops unsolicited UDP to plang.exe, so iroh goes through the relay (152 MB in 16+ min, ~145 KB/s). With an inbound rule
(Inbound, UDP, Program=plang.exe, RemoteAddress=LocalSubnet, Profile Any incl. Public) it went direct: 14 s, ~10 MB/s.
Admin PowerShell: New-NetFirewallRule -DisplayName "plang iroh" -Direction Inbound -Protocol UDP -Program "C:\path\to\plang.exe" -RemoteAddress LocalSubnet -Profile Any -Action Allow
(Documentation/Iroh.md, Limits). Applies to every Windows device that receives plang/iroh, e.g. the staging step of PlangOS installs: Stage-Debian.ps1 should add the rule when it runs plang.exe.

## Run (rig, UEFI + swtpm, 2026-12-06): the chip trusts only the image we signed
Test volume enrolled with --tpm2-pcrs=7 --tpm2-public-key=<our key> --tpm2-public-key-pcrs=11 (test/rig/uki-tamper.sh).
- good UKI booted: unlock by the chip: YES. - the same UKI with one harmless command-line change (consoleblank=0 -> 1, confirmed in /proc/cmdline of the booted
  image): unlock REFUSED ("No TPM2 metadata matching the current system state"), falls back to the recovery key. (A changed initrd byte only gave a kernel panic: no test.)
Open: (a) GRUB chainloading with extra arguments (PCR 12, not covered) — to test; (b) the tamper of the initrd content that still boots; (c) the full module path
(encrypt in the initrd, enrol against the UKI key, unlock at the next start, PIN) on UEFI in the rig; (d) ESP size (124 MB in the rig: two 55 MB images do not fit; PlangOS ESP is 513 MB).
Rig result (sub-agent, UEFI+swtpm): loader-passed arguments REPLACE the UKI's command line and, with PCR 7 + signed PCR 11 only, the chip still unlocked (consoleblank=7 loaderarg=1 -> unlock yes: a hole).
Enrolled with --tpm2-pcrs=7+12 + the signing key: good image unlock yes (also after a reboot: PCR 12 is stable), loader-argument boot REFUSED ("Operation not permitted").
The module now enrols with 7+12 when booted from a signed UKI. Note: a changed command line (rare; kernel updates do not change it) needs the chip set up again (recovery key once).
CORRECTION (Ingi worried: people must not meet a disk password at work): PCR 12 is ALL ZEROS when the image uses its OWN embedded command line (read in the rig, good boot:
12 kernel-config 000…0); only a command line from the loader changes it. So a legitimate change of the image's command line (signed, PCR 11) needs NO re-enrolment; the chip refuses
only a loader-supplied command line. The earlier note "a changed command line needs the chip set up again" was wrong. What can still ask for the recovery key on a healthy machine:
PCR 7 (Secure Boot state: a firmware/dbx/db update that changes it) — to watch; consider dropping PCR 7 when booted from the signed UKI (the signature already pins the image).
Decision (Ingi: no disk password for people at work): booted from the signed UKI the chip is enrolled with PCR 12 (zero while the image uses its own command line) + the signed PCR 11 only;
PCR 7 is dropped (firmware / Secure Boot changes would refuse a healthy machine). Without a signed UKI (fallback) it stays PCR 7. To verify in run 31: unlock at the start after the first start, no question.
Still to do for this: after a refusal (recovery key typed) the module offers to set the chip up again; consider doing it without asking when the image is signed.

## Run 33 (host, 2026-12-06 20:46): the whole path with the signed boot image on the real install path — PASS
Windows ESP/MSR/C: same bytes, bootmgfw.efi unchanged, wifi yes; recovery key screen answered, root LUKS after boot 2, boot 3: no question, system up (kernel line from the UKI itself:
console=ttyS0 panic=10 rd.shell=0 ... plangos.crypt=...). Disk use of the installed system: / 2.1 GB used of 8.4 (/usr 1.7 GB, /opt 376 MB, /var 61 MB), /boot 69 MB, ESP 111 MB of 512.
(The test's "encryption did not finish" text was the test's own wait on a garbled serial line: fixed bd71420.) Clean payload (no REPO_EXTRA) -> /shared/os/payload for heilsumynd (panel).

## Panel (heilsumynd test machine) — install findings 2026-12-06
- early.sh bugs found on real hardware: eMMC boot0/boot1/rpmb counted as disks; background loop held log-output's pipe (partitioner waited 15 min; fixed by redirecting the loop's stdin/stdout/stderr); fb/syslog copy loops wrote to LINSTAGE (removed).
- eMMC write errors ("mmc0: running CQE recovery", I/O errors in mkfs) were caused by the BIOS setting "eMMC 5.1 HS400 Mode = Enabled" (Chipset > PCH-IO > SCS Configuration, GOLE2_JSL_D80R2_800P_C3). With HS400 Disabled: mkfs.ext4 passes. No kernel change needed.
- quirks.json entry (to build): PCI 8086:4dc4 + eMMC MID 0x13 OID 0x004E PID S0J39D + that BIOS => needs HS400 off in BIOS.
- early.sh has a 256 MB write test before any disk change (6ab7624); -HardwareReport prints the machine as JSON (dc0f94c).
