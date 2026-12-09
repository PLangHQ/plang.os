# v4 — finishing the terminal edition (Ingi 2026-12-09: "Ok, klárum það")

Missing after v3 (screens, pairing, Wi-Fi, console font: done and run in a VM):
1. **Admin preset** for machines nobody sits at (servers, Pi): the image/install carries the admin's identity and iroh
   address (public values, no secret). The machine dials the admin and says its own address; when that identity
   connects, it is made admin with no question (nobody to ask). Stage-Debian.ps1 `-Admin`, later cloud user data.
2. **A person at the terminal**: what can they do? (Ingi to decide; proposal: only what plang's screens offer, nothing
   like a shell; a "login" that asks the admin to sign.)
3. Cloud image (raw disk, BIOS/UEFI, drivers), bot app: later, separate.

Order: 1 now (service goals + Stage-Debian.ps1 + test with a pretend admin), then ask about 2.
Tested before it goes anywhere: pretend console + real iroh (as in v3), then a VM round through host.
