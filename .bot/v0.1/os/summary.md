# os — summary (v5)

**Version:** v5 (v4 = terminal edition + admin preset; see the version folders)

**What this is:** plangOS desktop with the plang bot: the person says "make a Writer app", the bot asks, builds a plang
app and opens it. Runs on Windows through WSL (`wsl/plangos.ps1`).

**What was done:** desktop design (desktop/), WSL installer (wsl/plangos.ps1, setup.sh, build-package.sh). Ingi's ruling:
the bot is the sysadmin: runs as system, no permission questions or restrictions; the daemon (plangos/service) runs
RunAsSystem/CreateFile without asking. Only chromium runs as user `web`, through /usr/local/bin/plangos-chromium (gives
web the folders plang made, drops --no-sandbox). Bot app, browser and email apps are builder-v1's
(/shared/builder-v1/plang-bot/app, /shared/plangos-apps/); this repo only packages them.

**State:** host-tested on Windows: desktop opens, browser works, keys from the vault, "Writer" built and opened (8-11 min).
Latest package /shared/os/wsl/plangos-wsl.tar.gz (eab4d122…, runtime 0.1.19.223) is not yet host-tested.

**Next:** package builder's bot with Ask/Wifi (admin pairing from the desktop) when delivered; builder is told about:
bot said it asked permission and acted anyway, English reply, duplicate vault message, build time. Vault requests from a
bot outside our containers post no Robbi question by themselves (plang-me posted them; he noted it for Ingi). Daemon
watchdog/rollback not built.

**Code example** (wrapper in wsl/setup.sh):
```
--no-sandbox) continue ;;
--user-data-dir=*) d=${a#*=}; mkdir -p "$d"; [ "$(stat -c %U "$d")" = web ] || chown -R web:web "$d" ;;
```
