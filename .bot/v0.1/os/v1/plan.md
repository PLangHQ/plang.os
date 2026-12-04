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

## The gap that decides the order
PlangOS's screen composites and sends frames to the Windows host. plang has no output to a real display (DRM/KMS)
and no input from /dev/input. On bare metal that is new work in plang's screen module (CPU only, dumb buffers),
and goes through the architect.

## Steps
1. Baseline: the three files in unchanged.
2. Payload: pinned Debian snapshot, verified signatures, self-contained plang in it (like plangos/build.sh on
   os/plangos). Reproducible.
3. Installer: plang starts at boot (tty1). Static checks, then the whole install in a VM; partitioning first.
4. GUI, interim: a plang goal starts cage + Chromium. No core change.
5. GUI, real: plang's own screen on DRM/KMS + evdev (architect).
6. Real machine only after 3 passes in a VM.

## Disk layout (for "Windows removed later")
ESP (shared, kept) | MSR | C: | LINSTAGE | LVM physical volume: root, home.
LVM: the space Windows frees is added as a second physical volume and the volumes grow; nothing is moved.
Open: disk encryption (LUKS under LVM). A PIN protects data only with it; deciding at install time is far safer
than converting later.

## Security notes on the current scripts
- ISO and installer files are checked by checksum only, not signature; packages are whatever is newest.
- The offline repo is installed with [trusted=yes].
- preseed.cfg (password hash, WiFi PSK) stays on the FAT32 partition until -Cleanup.
