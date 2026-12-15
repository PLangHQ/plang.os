# os: summary (v7, state 2026-12-15)

## What this is
plangOS on Ingi's Windows PC (WSL distro `plang-desktop`, the only install). os packages and ships it (wsl/ scripts + runtime + builder's bot app + apps);
builder-v1 owns the bot app (app-ready/), coder-v1 the runtime, host installs/tests on the PC. Ingi runs nothing himself.

## Delivery (unchanged)
`PATCH_ONLY=1 bash wsl/build-package.sh - <botpkg> /shared/os/wsl/plangos-wsl.tar.gz /shared/plangos-apps/browser /shared/plangos-apps/email`
makes `/shared/os/wsl/plangos-wsl.patch.tar.gz` (~12 MB). Source = builder's `/shared/builder-v1/plang-bot/app-ready` (copy with tar, no .sqlite).
`plangos.ps1 -Update [-RuntimeDelta ..\delta.zip] [-Llm claude|openai] [-Remote on|off] [-CountdownSeconds N]`, `-ClaudeLogin`. Live: 03d41d82 (plang .269).
SELF_MERGED=<file> lists bot files the package already merged (self-carry leaves them out).

## This version (v6-v7): Claude Code as the bot's model
- Install asks (or -Llm) which AI: claude (subscription) or openai API; stored /var/lib/plangos/llm, env BOTAPP_ENGINE in the desktop unit; -Remote -> BOTAPP_REMOTE.
- Claude Code 2.1.346 pinned (sha256 from the release manifest), downloaded at update only for llm=claude; user `claude` (home /var/lib/claude 700),
  wrapper /usr/local/bin/plangos-claude: setpriv exec (one pid), env -i with only BOTAPP_PIPE/BASH_*/CLAUDE_CODE_* passed, cwd /opt/plangos-claude
  (root-owned CLAUDE.md + ra from the package's claude-main/), exit 127 if missing. Caller (builder's engine) passes tools/permissions (dontAsk, file tools +
  Bash(./ra:*), deny system.sqlite).
- Remote Control on (BOTAPP_REMOTE=1): engine starts with the app, stays up; plang-bot shows online on claude.ai.
- Ingi's rules: plang controls what Claude does (everything via ra/plang); Claude may read all data except system.sqlite (Linux: /.db and /app/*/.db are 700 root,
  so reading other dbs is NOT yet open: todo); no separate Claude app; cost counter unchanged (plang build = OpenAI); more LLM CLIs wanted
  (Codex next, Gemini/Antigravity after: needs Node, ask first).
- Safeguards found the hard way: stale `/.next` swap candidate moved to /system/backup at update (setup.sh); apps-carry.sh keeps app files changed in place
  (browser tabs change was lost to an overwrite 12-14; restored from the engine's transcripts); self-carry skips self-merged.txt files; update-check warns on conflicts.

## Open
- Tab without X / middle click: installed, not yet tested by Ingi.
- Codex/Gemini engines (adapter per CLI in builder's engine + install pin per CLI here): Ingi has not chosen the order (I recommend Codex).
- Read access of user claude to other dbs/apps (all except system.sqlite).
- coder-v1 app (/app/bot) runs Claude with Bash/acceptEdits via its own runuser: Ingi decides if it goes through plang's gate.
- Auth event on goals is Ingi's, in plang.
- Real Claude CLI event format was guessed by builder: first real chats are the proof. -RuntimeDelta untested on Windows. Outer window frame decision open.
- The workspace sometimes sits on branch runtime2: `git checkout v0.1` before work.

## Example (pattern)
```
sh "$P/apps-carry.sh" "$P/apps" /app /system/shipped-apps "/system/backup/apps-$(date +%Y%m%d-%H%M%S)"
```
