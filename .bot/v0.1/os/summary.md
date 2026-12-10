# os — summary (v4)

**Version:** v4 (v3 = terminal edition screens; v2 = earlier work, see v2/v3 folders)

**What this is:** plangOS terminal edition (plang writes on the console, no browser) plus the *admin preset*: a machine nobody
sits at (server, Pi) is installed with its admin's identity and iroh address, calls the admin, and admits that identity with
no question.

**What was done:** terminal screens (QR card left-aligned with blank lines, one-line address, puffin logo, custom console
font) in plangos/terminal; admin preset in plangos/service/Start.goal (PresetAdmin, DialAdmin, TellPreset, AdmitOrAsk,
CheckPreset, ForgetPreset; `every 30 seconds` needs `start scheduler`); Stage-Debian.ps1 `-AdminIdentity/-AdminAddress`
(not run: no PowerShell here); test/render.py VM_ADMIN_IDENTITY/VM_ADMIN_ADDRESS. Admin app built by builder-v1 in
/shared/os-admin (Announce, List, Ping, Sh). VM round with host passed (see v4/result.md). Packages:
/shared/os/terminal-test/next3 (sha 887a5589…).

**Not done / next:** cloud image and user-data admin; person-at-terminal commands; bot app; payload swap only when Ingi says;
identicon idea in /shared/os/todo.md; Stage-Debian.ps1 -Admin* untested on Windows; where the admin app lives (Ingi: dev mode).

**Code example:**
```
DialAdmin
- call goal LoadAdmin
- if %admin% is empty then call goal TellAdmin
```
