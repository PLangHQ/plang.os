# os bot — branch `v0.1`

## Version
v2 (2026-12-08).

## What this is
plangOS installed on the machine itself (Debian 13), staged from a running Windows without a USB stick. plang is the OS:
a root service (remote admin over iroh) starts the screen (cage + Chromium). Disk encrypted, unlocked by the TPM
through a self-signed boot image. Windows stays.

## State of the editions
- **Kiosk**: works; installed on heilsumynd's test panel (older build; Ingi: nothing new goes onto it).
- **Terminal** (plang talks to the terminal, bot optional, admin required): design only. Splash and screen prototypes.
- **Desktop/tablet** (plang bot app, Claude only to start): design only; the bot app has no chat screen yet.

## Done after the panel install, NOT yet in a payload or a full install run
Wi-Fi profile holds the passphrase; Wi-Fi screen uses the typed password and shows the real error; touch matrix and
boot-text rotation corrected; no mouse back, swipe back or pinch zoom; Wi-Fi country from Windows; 512 px logo; signed
boot image rebuilt after updates (rig-tested, not through late.sh/GRUB). Goals built with plang 0.1.19.201/.204.

## Next
1. New payload (runtime .204) and a full VM install run.
2. Splash into the install (splash/; it hides the recovery-key screen unless plangos-boot.sh runs `plymouth quit`).
3. Terminal edition.

## Open
TPM policy with Secure Boot off (own keys + PCR 7 proposed; later). Design notes and the full list: /shared/os/todo.md,
/shared/os/design-trusted-input.md, /shared/os/design-network-per-program.md.

## Code example
```
- start terminal %screen.command%, ..., on incoming call AllowScreen, write to %!app.screen%
- [terminal] call goal Pair in %!app.screen%, address: "%key.EndpointId%"
```
