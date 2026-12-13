# os summary — v0.1, plangOS on Ingi's PC (v5, continued 2026-12-11 → 12-13)

## What this is
plangOS on Ingi's Windows PC through WSL (`wsl/plangos.ps1`, `wsl/setup.sh`, `wsl/build-package.sh`). One install only (distro
`plang-desktop`). The package is built from the runtime (coder), the bot app (builder's /shared/builder-v1/plang-bot/app) and the apps.
Host (a separate bot) installs every new version with `plangos.ps1 -Update`; I package and test.

## State at the end of 2026-12-13
Live on plang-desktop: package `bd164257` (runtime .265; earlier: 28e72e55, e2b9f313, b3e4c2e7, 69b98ff8 = broken, do not use). Older ones in
/shared/os/wsl/previous/; on this machine roll back with `sh /system/update-rollback` (backup-based), not with an old full package.
- 12-13 evening: builder's phase 1 (no more whole-iframe replacement, smooth) + FPS meter live; cursor DMZ-White size 24 (env reaches
  Chromium through /etc/chromium.d/plangos-cursor, right size confirmed); setup.sh survives an empty backup glob under pipefail and
  has an EXIT trap that starts plangos again if setup fails; update-check fails on rejects newer than /var/lib/plangos/update-started.
- Measured (60 Hz): desktop page 59.9 fps; web view 52.6 fps, worst 217 ms, 21–25 renderers, idle renderer 28–37% of a core: builder maps
  them with DevTools. Windows cannot be resized until builder's phase 2 (grip handler + edges; the live bot's own changes go in with it).
- Cost counter: builder builds it on coder's .267 event `after each llm call` (not --usage); each app its own costs table; package needs .267+.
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
- Sound in videos on WSLg: works (Ingi, 12-13). CJK font (fonts-noto-cjk, hundreds of MB): Ingi said later.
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
