# os summary — v0.1, session of 2026-12-11 (version v5, continued)

## What this is
plangOS on Ingi's Windows PC through WSL (`wsl/plangos.ps1`, `wsl/setup.sh`, `wsl/build-package.sh`). The package is a tar
with the plang runtime, the bot app (builder's source, /shared/builder-v1/plang-bot/app) and the apps; Ingi has one install only
(`plang-desktop`, decided 12-11: no test distros). Host (a separate bot) updates it with `plangos.ps1 -Update`.

## State at the end of this session
Live on plang-desktop: package `8ee89967…` (runtime 0.1.19.250). Previous packages for rollback: `/shared/os/wsl/previous/`.
- The desktop is a Windows window (puffin icon in the taskbar); the browser Vafri is a view INSIDE it (plang web view, Chromium as
  user `web`, `/.screen` made by setup.sh). Closing the window ends plangOS; the Start-menu shortcut (open.ps1: `systemctl start plangos`) starts it.
- Apps open in the bot's process (`run app`): window at the click, content 0.06–0.4 s (Writer measured by the bot's own `/.timing/open.log`).
  An app reaching a folder outside itself needs it in its app.json `"access"` list; setup.sh adds it from folder.txt once.
- Bot runs `gpt-6.1-terra`, reasoning low (screen.json). Felt (puffin-style) icons, fog-over-water background, plang skill in docs/plang.
- Updates keep every database; the bot's own changes to pages/texts/json are carried onto the new files (`wsl/self-diff.sh`, `self-carry.sh`);
  changes to .goal/.cs are NOT carried, so before every update: `sh /system/self-diff` must be empty or already in the source.
- Old browser profiles are moved to `/system/backup/browser-profiles` (never deleted). Ingi decided: do NOT move the login cookies; do NOT change the Gjaldeyrir icon.

## Open
- Sound in videos on WSLg is untested (nobody could listen): Ingi to try. Mail with a real account, Wi-Fi/admin windows untested.
- Decided by Ingi: the bot MAY read the mail app (no private-apps guard); it runs from / and reads everything under it.
- Runtime regression .236–.242 (child process of an app hanging) never reproduced by coder; irrelevant while Vafri has no child.

## Lessons (also in memory)
- Never update over a non-empty self-diff (lost the hamburger and tool details once); never delete a person's data in setup.sh (almost lost browser logins).
- Test every app with its real folder/settings, and measure when CONTENT arrives, not the placeholder (apps were broken 2.5 h).
- `UMask=0077` of the service made `/.screen` unreachable for `web`: setup.sh pre-creates it.

## Code example (setup.sh: the folder an app reaches outside itself goes into its app.json)
```sh
for a in /app/*/; do
    [ -f "$a/app.json" ] && [ -f "$a/folder.txt" ] && [ -f "$a/Start.goal" ] || continue
    grep -q 'give access to' "$a/Start.goal" || continue
    grep -q '"access"' "$a/app.json" && continue
    dir=$(head -n 1 "$a/folder.txt" | tr -d '\r')
    case $dir in ''|*\"*|*\\*|*..*|*'&'*|*'#'*) continue ;; esac
    sed -i "s#}[[:space:]]*\$#,\"access\":[\"$dir\"]}#" "$a/app.json"
done
```
