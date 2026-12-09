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
