# v4 result — admin preset (machines nobody sits at)

**What:** a machine can be installed with its admin: `Stage-Debian.ps1 -AdminIdentity <base64 identity> -AdminAddress <64 hex iroh address>`
writes `/var/lib/plangos/service/admin-preset.json` (public values, mode 600, root's). Cloud: the same file from the
provider's user data (not built).

**Service (plangos/service/Start.goal):**
- With a preset and no admin: every 30 s the machine connects to the admin's address and calls the admin's goal `Announce`
  with its own iroh address (`address`). The admin app then connects to that address.
- When the preset identity connects, `Allow` admits it without a screen question (`AdmitOrAsk` → `CheckPreset` → `Pairing`).
  Any other identity is asked about on the screen, as before.
- `Revoke` (remove admin) also deletes admin-preset.json: the admin does not come back by itself.

**The admin app must have a goal `Announce` (parameter `address`), and its listener must let the machine call it.**
Today no admin app exists besides test clients (heilsumynd's, the VM harness's). Contract only; who builds it is open.

**Tested** (pretend console, real service and iroh, a pretend listening admin): machine called Announce, admin admitted with
no question (0 question screens), welcome screen shown, Ping + Sh root worked, `remove` deleted admin.txt and the preset,
and the machine did not announce again for 70 s. Not tested: the Stage-Debian.ps1 -Admin* parameters (PowerShell is not
available here; the template block was checked by reading), a VM install with a preset (render.py: VM_ADMIN_IDENTITY /
VM_ADMIN_ADDRESS), cloud user data.

**Found:** `every N seconds` needs `start scheduler` after it in the same goal (RootAndUserApp.md shows it); without it the
job never ran and nothing said so.

## VM round (2026-12-10, host, next3 = f3a41cf, EDITION=terminal, VM_ADMIN_IDENTITY/ADDRESS from a test copy of builder's admin app, real iroh)
Passed: the machine announced (00:22), the admin app listed it and it was admitted with no question; the console shows the
welcome screen with the admin's key, never "Accept as admin?"; Sh as root worked (journal and `ls` in
/shared/os/terminal-test/preset/sh-output.txt); after `systemctl reboot` through Sh the admin was still admin, no second
announce; LUKS unlocked by the chip. Admin app: builder's, /shared/os-admin (not mine). Ctrl-Alt-Del did nothing on the console.

## Cloud user data (2026-12-10)
A machine with `userdata-url.txt` (cloud image only; the file holds the provider's user-data address, e.g. Hetzner
`http://169.254.169.254/hetzner/v1/userdata`) and no admin-preset.json fetches it every 30 s (5 s timeout) until it has an
admin; text that reads as admin-preset.json (with `address`) is kept as that file, anything else is dropped. `remove` forgets
both files. Tested: real service, real iroh, a local http server as the provider (text/plain): fetched, announced, admitted
without a question, remove not re-admitted (1 announce over 70 s). Not tested: a real provider; junk user data (a failed
parse also deletes userdata-url.txt: no retry); AWS (needs a token first) and Azure (base64, header) variants; a provider
that serves the text as octet-stream (arrives as base64: not decoded).

## Hardening (2026-12-10; Ingi: remove what is not needed in every edition; apt, dpkg, unattended-upgrades and its runtime stay: the machine updates itself)
Lists in harden/ (remove-packages.txt, strip-setuid.txt, README). Cloud image (cloud/build-image.sh, host): packages 292 -> 211,
root 981 -> 832 MB, setuid/setgid 14 -> 0, only plang's iroh UDP listening. PC install (Stage-Debian.ps1 end of late.sh): 452 -> 444
packages (base already small), setuid left chrome-sandbox + crontab. Two bugs of mine found by VM rounds, both silent in the
installer's busybox: `xargs` missing, and `in-target` sends its output to the installer log (use `chroot $T` to capture). Both now
warn when the list ends up empty. Left: terminal edition still installs chromium+cage (drop them: removes the last setuid);
dnsmasq listening on wlan0:67 after Wi-Fi joined; self-update by signed image (todo.md); real provider test.
