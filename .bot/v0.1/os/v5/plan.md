# v5 — desktop with the plang bot (Ingi 2026-12-10)

Ingi: desktop; a plang bot app. "Build me a Writer app" (reads Word documents, writes a text file, saves) → the bot asks
what it must, the person answers, a new plang app appears on the desktop and opens in the same Chromium renderer, very fast,
everything ready. The bot's first message: "Eigum við að búa til?" (what shall we build?).

## Parts
1. **Desktop** (os): the Chromium page of the kiosk edition becomes a desktop: app icons, windows, the bot window open at
   first start. One Chromium; a window is a frame in that page, not a new browser.
2. **App contract** (os + builder): an app is a folder in the person's apps folder (name, icon, built goals). The desktop
   starts it as a child `plang` over stdio (same pattern as the screen under the service): `Open` returns the window's
   HTML; a click/input in the window calls a named goal of the app; the app may call back to update its window.
3. **Bot** (builder): chat in a window; Claude asks questions, writes goal files, runs `plang build`, reads errors and
   fixes, then tells the desktop to add and open the app. Word reading = unzip + XML (Compression, Xml modules).
4. **Who is who** (Ingi 2026-12-10): root is called **system**. `/Start.goal` on the Linux box starts the plang bot.
   "console => system = user": the person at the console is system. The bot and its apps run as system; the boundary
   is plang's own permission question (answered at the console), not a Linux user. Consequence to keep in mind: code
   Claude writes can reach the whole machine if a permission is granted.

## Where apps live (Ingi 2026-12-10)
A bot-made app is created under `/app/<name>` on the box (`/app/writer`), under the root app whose `/Start.goal` is the bot.

## The root app changes itself (Ingi 2026-12-10: "start like this")
Because the bot app runs at `/`, it can change itself (its own goals, the desktop) as well as make apps under `/app/`.
Proposed safety net (not yet confirmed by Ingi): before a change to itself, keep the working version; the new one must
build and start, else go back to the old; the admin's way in (the iroh service) stays able to repair the machine.

**Confirmed** (Ingi 2026-12-10): the safety net above. F4/terminal on the desktop: dropped (Ingi: "sleppum F4").

## How it starts (Ingi 2026-12-10, his sketch)
A daemon starts at boot, and its Start goal starts plang at the machine's root, without waiting:

    Start
    - run terminal plang, working dir:/, write to %plang%, don't wait

So the daemon stands outside the bot app (`/Start.goal`): it can restart it, and roll a bad self-change back. Proposed:
the daemon is today's root service (the admin's way in); in its source the machine's root is written `//` (one `/` is
the service's own app folder).

**Ingi's answers to builder's proposal (2026-12-10):** the app is at `/` ("þá á appið /"), and making an app is just
`create app /app/writer` (so no `/system` folder). The daemon is the same one as today and has root ("sudo (root,
system)"). Open: does the bot itself run as root (inherited from the daemon) or as a normal user that asks the daemon?
To test before building: `plang build` at the machine root must not collect other .goal files on the disk
(/var/lib/plangos, /opt/plang).

**More answers (Ingi 2026-12-10):** the bot runs as a normal Linux user (daemon root). So that user owns only the root
app's own files (/Start.goal, /app, /.build, /.db), not the rest of the disk. A missing key is a setting error, and an
event should catch it (one place, which gets the key from the admin), not handling in every goal.

**Root work (Ingi 2026-12-10):** the daemon starts the bot with `terminal ..., on output call ParseGoal`, so the bot can
send an ask to root to run a shell command. (os suggestion: plang's `call goal X in parent` + `on incoming call` is that
same road, typed and signed; the daemon asks the person before running anything.)
Runtime fix for starting at `/` (PLangFileSystem.cs:309): Ingi said yes to asking coder.

**Rule (Ingi 2026-12-10):** "the bot must be able to change everything; system folders need permission". The bot (normal
user) changes itself, the desktop and apps freely; system folders go through the daemon, which asks the person. The
permission window is a plain window in the GUI. Ingi 2026-12-10: "I trust the bot, no worry about that now": no test or
extra surface to keep the bot from clicking it.

**/ itself is the bot's (Ingi 2026-12-10, very important: no /bot/ folder).** os proposal: `/` stays owned by root, group =
the bot's user, mode 1775 (sticky). The bot can add, change and rename its own files directly in `/` (Start.goal, events,
ui, app, .build, .db) and cannot rename or delete root's entries (/etc, /usr, ...). To test: plang in such a `/`, and
that nothing in boot resets the mode of `/`.

**Daemon goals (Ingi 2026-12-10, idea):** the bot app sends messages to the daemon app, which has goals such as
`CreateFile`. os view: typed goals (CreateFile, later InstallPackage, RestartService) over `call goal ... in parent`, so
the person is asked about a clear thing ("create /etc/x?") instead of a shell line; the daemon decides by path whether to
ask. The bot still writes its own files itself; RunAsRoot stays for what no goal covers.

**/system/ (Ingi 2026-12-10, being settled):** the system goals (daemon, CreateFile, events) in `/system/`, root-owned.
Ingi: the built-in (runtime) version should win when it is loaded: `/system/` adds goals, it does not replace built-in
ones. To check with builder: which wins in plang today, and that the bot's build leaves `/system/` alone.

**builder's test (section 5f of the proposal), corrects the above:** today the APP's goal wins over the runtime's, even
when a runtime event binding calls it; the root build takes goals in `/system/` into `/.build`. Proposed, not yet agreed:
daemon app in `/.system/` (hidden folders are not built); an empty root-owned `/system/` so the bot cannot shadow the
runtime's goals (no runtime change needed; to test); the Keys event stays in the installation's `system/`. `CreateFile`
asks every time (a path inside the bot's folder can be a link to /etc, which root would follow).

**Tested by builder:** an empty root-owned `/system/` protects nothing (the shadow path is `/events/...` or
`/.build/events/...`, which the bot owns). os agrees with builder: the key handler runs with the bot's rights anyway, so
it is not a security boundary; the boundary is the daemon (checks identity and key name, asks the person). Handlers get a
distinct path, `/events/plangos/...`, against accidents. No reserved `/system/`.

**Decided (Ingi 2026-12-10):** the daemon app is in `/system/service`, not hidden. Consequence to solve: the root
build takes goals under `/system/` into `/.build` today (coder item with "a build at / collects other folders").

**Runtime 0.1.19.220 (builder, section 5g, real builds):** the app at `/` builds and runs; the bot creates/builds/runs
`app/writer`, builds a candidate in `/.next` and swaps; one goal opens any app (`write to %!app.%name%%`);
`/system` (or `/system/service`) as root:root 0700 is skipped by the bot's build, daemon runs fine there. The bot builds
with `--goal=` (a plain build at `/` takes every other readable .goal).

**Ingi 2026-12-10:** don't write a new bot: "90% of a plang bot already exists, the builder-app bot; use it". It runs
Claude Code (`claude -p`, stream-json) rather than the Messages API over http, so the machine needs the claude binary
and its login/key.

**The key requirement (Ingi 2026-12-10):** the bot can change itself: it has write access to all its own files in `/`.
Nothing of the bot's own is root-owned or read-only to it (that includes the desktop page).

**Existing bot app (builder):** /shared/builder-v1/botapp-frumgerd/v6-ra/bot; needs the `claude` binary (~300 MB),
bash, api.anthropic.com; login by ANTHROPIC_API_KEY or a `claude setup-token` token (asked Ingi). Removed from it:
vault, bot-to-bot, git tools, Robbi, our paths and identities. Runtime .221: the root build leaves out /system/service
(delete /.build/system/service if it was built once).
**Daemon (os, done, tested with a pretend desktop):** CreateFile and RunAsRoot after the person's yes (`Confirm` on the
desktop), only for a screen with "rootRequests": true. Left: watchdog restoring /.previous, installer ownership of /.

**Confirm (Ingi 2026-12-10, "já" in builder's window):** a plain GUI window in the bot's desktop; yes only on a click.
Known: the bot could answer it, and pairing, itself; accepted for now (later option: the admin's phone).

**On Windows (Ingi 2026-12-10: "wsl; the user gets a ps1 to run"):** wsl/plangos.ps1 + setup.sh make a WSL distro
"plangOS" (no C:, no Windows programs): bot app at /, daemon in /system/service, desktop window through WSLg. A stand-in
desktop (wsl/placeholder) until builder's bot is built. Package: wsl/build-package.sh. Under test by host; not yet run.

**Desktop as built (Ingi's feedback 2026-12-10):** kiosk (no browser, whole screen), taskbar, sharp corners, copy
button, address http://127.0.0.1:7526/Start.goal. Served by a small app in /ui: plang's web server hands out every file
under its app's folder, so the app at / must never serve. A missing key opens a keys window (OpenAI, TypeSafe), saves
machine settings and retries; the bot never stays silent. Tested headless here; Windows test with host.

**Claude login (Ingi 2026-12-10: "the user chooses when installing"):** plangos.ps1 (and the other installers) ask: API
key or subscription. The installer records only the choice; the secret is typed into the desktop's keys window, never into
PowerShell. API key → ANTHROPIC_API_KEY, subscription (`claude setup-token`) → CLAUDE_CODE_OAUTH_TOKEN. To do once host's
test is done: the question in plangos.ps1, the claude binary in the package, the third field in the keys window.

**Keys from the vault (Ingi 2026-12-10: "flott gerum þetta"):** only on Ingi's own machine. plangos.ps1 -Vault <endpoint>
→ env SECRETS_ENDPOINT; the bot (builder) fetches missing keys with its OWN identity (secrets-bots Connect/Fetch/Request),
Ingi says yes in Robbi, else the keys window. No vault address in the app or the package. A reinstall is a new identity.

**No claude (Ingi 2026-12-10: "no Anthropic key, let's try to drop claude"):** builder tries the bot on plang's own
`[llm] run agent` (OpenAI). Supersedes the claude binary, the Anthropic key and the login choice above. Test: the Writer
app, asked for in the chat, built and opened. If it does not hold, the claude version still exists.

**Browser and email apps (via host 2026-12-10, Ingi approved):** builder builds them; built copies in
/shared/plangos-apps/<name>/. Browser = its own Chromium process and profile, sandbox on, never inside the desktop page.
Email = an ordinary app window; mail content is hostile input.

**Mail rule (Ingi 2026-12-10: "the bot should be able to read the mail, but the mail not /"):** the email app runs as
its own Linux user, started by the daemon, no write access to /; calls go bot → daemon → mail. The bot may read mail
(marked untrusted; sending needs the person's yes). Risk told to Ingi: mail text can steer the agent.

**The bot is the sysadmin (Ingi 2026-12-11, replaces everything above about users, permissions and Confirm):** it runs
as system; no questions, permissions or restrictions; no separate mail user. Only chromium (web pages) runs as the plain
user "web", for its sandbox. Packaged: builder's bot (run agent) + browser app; mail app not packaged yet.

## Needs
- Keys on the machine: Claude (the bot) and the builder's LLM (`plang build`). Proposed: asked from the admin through the
  MissingSetting-over-iroh flow (works since .201), kept as a sensitive setting of the person's apps.
- Network for those two services.

## Order
1. App contract + desktop with one hand-written app (fast open measured).
2. Bot that builds a trivial app, then the Writer.
3. VM round with screenshots.
