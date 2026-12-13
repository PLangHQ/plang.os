# os summary — v0.1, plangOS on Ingi's PC (v5, continued 2026-12-11 → 12-13)

## What this is
plangOS on Ingi's Windows PC through WSL (`wsl/plangos.ps1`, `wsl/setup.sh`, `wsl/build-package.sh`). One install only (distro
`plang-desktop`). The package is built from the runtime (coder), the bot app (builder's /shared/builder-v1/plang-bot/app) and the apps.
Host (a separate bot) installs every new version with `plangos.ps1 -Update`; I package and test.

## State at the end of 2026-12-13
Live on plang-desktop: package `28e72e55` (runtime .265). Older ones in /shared/os/wsl/previous/ for rollback.
- Desktop = a Windows window; Vafri (browser) inside it as a web view (Chromium only renders, `--disable-gpu`); windows, tabs and
  positions are plang state in data.sqlite (windows table, tabs table); frame = one plang template (ui/window.html), flat felt look.
- Apps open in 20–140 ms (last page shown at the click); Writer reaches its folder through the app.json "access" list.
- The bot has a control socket (`//run/plangos/bot.sock`, signed calls, only host's identity, `/screen.json` {"control": true, "host"}):
  Ingi switched it on himself. It gives host RunGoal/RunActions, window actions, picture of an app (whole page, no dock, ids drawn),
  click/type by id, SendAsPerson. Howto: /shared/builder-v1/plang-bot/CONTROL-HOWTO.md.
- Docs for the bot are in docs/bot/ (index, modules, patterns, examples); keys only from stored machine settings (no env route).
- FAST UPDATE: two packages (full + patch without plang/.NET, chosen by RUNTIME.sha), data backup of every .db with the bot stopped,
  distro restart only when wsl.conf changes, one named keep-alive (`plang-keepalive`), `/system/update-check`, `/system/update-rollback`.
  Measured on his PC: 14.7 s (-Update 8.3 + check 6.4). Further ideas are in /shared/os/todo.md (backlog).

## Open
- Vísindavikan (weekly science picture app, Ingi asked the plang BOT to build it, not builder): not built after 8 runs; builder improves
  the bot's guidance (continue without asking, picture_app instead of installing a browser, readable errors with location).
- Sound in videos on WSLg: untested (Ingi to listen). CJK font (fonts-noto-cjk, hundreds of MB) not decided.
- Backlog: faster runtime start (coder), run app into a running app, bot-docs generated from code, capability patterns.
- Decided by Ingi: no login-cookie move, Gjaldeyrir icon unchanged, bot may read the mail app (no private-apps guard).

## Lessons
- Never update over a non-empty self-diff; never delete a person's data in setup.sh; measure when CONTENT arrives, not the placeholder.
- A native stderr redirect under ErrorActionPreference Stop ends Windows PowerShell 5.1 scripts; a person-made file (screen.json) must not
  be patched onto itself by self-carry; pgrep -f finds the shell's own text, use a process name (pgrep -x).

## Code example (open.ps1: one keep-alive)
```powershell
$inside = "systemctl start plangos || { sleep 3; systemctl start plangos; }; pgrep -x plang-keepalive >/dev/null && exit 0; exec /usr/local/bin/plang-keepalive infinity"
```
