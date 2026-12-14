# v6 — plangOS talks to Claude Code through the terminal (2026-12-14)

## Ask (Ingi, via host, approved by Ingi)
"ég held að við séum að gera plangos vitlaust, plang os á að tala við þig í gegnum terminal, núna er ég að nota api sem kostar, og er að búa til allskonar. þú átt bara að sjá um þetta, en á plang leveli."
1. `plang build` keeps the API key (fine). 2. `[llm]` steps keep it (fine). 3. Claude works at PLANG level: reads/writes .goal, builds, calls any defined goal unless the plang level says otherwise. Approval: "hann þarf samþykki mitt".
Host's reading (Ingi agreed): rules live where Claude cannot change them and apply to what a goal DOES (terminal, deleting data, sending out → asks Ingi, whoever wrote the goal); changing the rules needs Ingi too.
First step: Claude Code in plang-desktop, Ingi logs in himself, ONE chat window beside the existing bot (the bot stays, to compare).

## Facts checked
- Claude Code native binary: `https://downloads.claude.ai/claude-code-releases/<version>/manifest.json` carries sha256 per platform; latest 2.1.346, linux-x64 checksum b76dfbed…0d06, **305 MB**. So: pin version + checksum in setup.sh, download on the machine (network), verify, never in the package.
- Working reference (host, .269): `start terminal 'claude', parameters ['-p','--input-format','stream-json','--output-format','stream-json','--verbose','--tools',''], on output line call OnClaude … write to %claude%`; send with `write out %message% to %claude%` (plain `write {…} to` builds a second start terminal). Answer where %line.type% is 'result'.

## What is mine (packaging / the machine)
1. setup.sh: install Claude Code pinned: gate file /var/lib/plangos/claude (version+sha); download to /opt/claude/<ver>/claude, sha256 check, symlink /usr/local/bin/claude; needs network only when the gate differs (like debs). Updated when we say (Ingi: when needed or every 10 versions).
2. A dedicated Linux user `claude` (no shell login, home /var/lib/claude, 0700). Claude's login (the subscription) lives in ITS home, not root's: the bot runs as system and must not read it. The terminal start runs claude as that user (coder to confirm "start terminal … as user").
3. `plangos.ps1 -ClaudeLogin`: opens a console in the distro as user claude and runs `claude` login so Ingi logs in himself (paste-code flow works without a browser callback); nothing secret passes through me, the bot or /shared.
4. update-check: claude present, version = pinned, login state ("logged in: yes/no", via `claude auth status` if it exists), the claude user's home mode.
5. Disk: 305 MB in the distro (not in packages).

## What is NOT mine (asked)
- builder: the chat window "Claude" beside the bot (an app; goals StartClaude/OnClaude/SendToClaude from host's reference), history in its own db, costs: subscription use is not API cost (counter shows "áskrift").
- coder (confirm, nothing to build until answered): (a) start terminal as another user; (b) a goal called on Claude's request runs under an IDENTITY that is not system, so plang's permission system asks Ingi for terminal / delete / send-out; (c) the rules file is outside Claude's reach (root-owned, read by plang, changed only with Ingi's ask); (d) Claude's tool = ```plang {goal, parameters}``` blocks (old ☰ agent design) or a plang-level tool call: which one fits runtime2.
- host: tests on plang-desktop; Ingi logs in.

## Coder's answers (main .269, 12-14) and what they change
(a) no user parameter on `start terminal`, but `start terminal 'sudo', parameters ['-u','claude','-H','claude','-p',…]` works with a NOPASSWD rule for that program only (the bot is root here: `runuser -u claude --` needs no sudo rule at all). The bot is root (Ingi's rule: the bot is sysadmin), so it CAN read the claude user's home: the separate user protects the bot and the machine FROM Claude (Claude cannot read keys/dbs), not the login from the bot. Claude is the untrusted one.
(b) NO per-goal / per-module permissions, no identity to run a goal under, no signed asks on main. The only real boundary today is the Linux user. The `on incoming call` gate goal is plang that whoever owns the app can change.
(c) a root-owned rules file plang reads; changing it with Ingi's approval needs a small root helper that verifies Ingi's signature: none exists. Cleanest: rules + execution in a separate plang app under its own Linux user that the bot and Claude call into.
(d) `--tools ''` turns off the built-in tools; own tools would be MCP (plang is no MCP server; untested). Today: the ```plang {goal, parameters}``` block, and the gate checks the goal name against an allow-list.
Missing (a runtime feature, if Ingi wants it): permissions per goal/module with "ask", running under a limited identity, an MCP server. No version has it.
=> First step stays text-only Claude (own user, no tools). Claude-requested goals: STRICT MODE, every call asks Ingi in a dialog first (no allow-list yet), the gate and the WriteFile goal deny writes to the gate/rules (root-owned). Relax per goal name only when Ingi says.

## Order
v6.1 install + user + -ClaudeLogin + update-check (this plan). v6.2 builder's chat window and a first "hello". v6.3 goals Claude may call + approval path (after coder's answers). The bot stays untouched.

## Risks
Claude Code as system user could read keys/dbs if it had tools: it runs with `--tools ""` (no tools) and its own Linux user, so it can only emit text; everything it does goes through plang goals under the approval rules. Login token theft by the bot: avoided by the separate user. 305 MB download at update time needs the network and Anthropic's CDN: gate it, fail soft (the bot is unaffected).
