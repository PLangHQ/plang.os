# os — summary (v5)

**Version:** v5 (v4 = terminal edition + admin preset; see the version folders)

**What this is:** plangOS desktop with the plang bot: the person says "make a Writer app", the bot asks, builds a plang
app and opens it. Runs on Windows through WSL (`wsl/plangos.ps1`).

**What was done:** desktop design (desktop/), WSL installer (wsl/plangos.ps1, setup.sh, build-package.sh). Ingi's ruling:
the bot is the sysadmin: runs as system, no permission questions or restrictions; the daemon (plangos/service) runs
RunAsSystem/CreateFile without asking. Only chromium runs as user `web`, through /usr/local/bin/plangos-chromium (gives
web the folders plang made, drops --no-sandbox). Bot app, browser and email apps are builder-v1's
(/shared/builder-v1/plang-bot/app, /shared/plangos-apps/); this repo only packages them.

**State (night of 2026-12-11):** package /shared/os/wsl/plangos-wsl.tar.gz 4a95154496ede5e6 (runtime 0.1.19.226) passes
host's Windows tests in plangOS-test (copy-over, not a clean install): to-do app from a template in ~1 min 40 s, app
windows beside the chat at 1920 wide, daemon restart fixed (the unit stops the old desktop first).

A from-scratch app (currency converter, no template) works: 7 min, 35 reasoning rounds of a 45 cap.

**Open:** á é @ with a real keyboard (needs Ingi); Wifi and admin-pairing
windows untested; browser's start page keeps its own address field; mail never used with an account; vault requests from
a bot outside our containers post no Robbi question by themselves (plang-me posted them); daemon watchdog/rollback not
built.

**Code example** (wrapper in wsl/setup.sh):
```
--no-sandbox) continue ;;
--user-data-dir=*) d=${a#*=}; mkdir -p "$d"; [ "$(stat -c %U "$d")" = web ] || chown -R web:web "$d" ;;
```
