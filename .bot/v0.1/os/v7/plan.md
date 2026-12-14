# v7: Claude Code as the MAIN in plangOS (like host's me.cmd)

Source: /shared/os/terminal-test/me-cmd/README.md (host, Ingi OK'd). 12-14.

## What me.cmd does (relevant)
- plang goal `Me` starts `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --resume <id> --permission-mode bypassPermissions`, working dir = a project folder with CLAUDE.md (that is the prompt), sends initialize (+ remote control) control_requests, then loops: read a line, send a stream-json user line; Show prints streamed text_delta and one grey line per tool call; 'result' ends a turn.
- No --model, no --append-system-prompt, no --allowedTools. Continuity = `--resume` of one fixed session id.

## What plangOS copies / does differently
| me.cmd | plangOS |
|---|---|
| working dir C:/dev/claude with its CLAUDE.md | /opt/plangos-claude (root-owned, read-only for user claude), CLAUDE.md shipped in the package (bot/claude-main/), refreshed at every update; the prompt is a file the person can read, Claude cannot change |
| bypassPermissions + all tools | NOT copied. `--tools ''` + `--strict-mcp-config` stay (in the wrapper). Claude acts only through plang goals, under Ingi's auth event (not built yet) |
| crossSessionInbound=accept | NOT copied (user claude has no settings for it) |
| resume host's history | NOT copied: own session, id stored as DATA (own db, not in a goal) |
| remote control | not copied |
| --include-partial-messages | copy: streamed text in the Claude window (builder) |

## Steps
1. (os) setup.sh: ship bot/claude-main/ -> /opt/plangos-claude; wrapper cds there. CLAUDE.md content: who it is (plangOS main), what it can do TODAY (answer; no tools), that goals come later via auth. Written with builder (he knows the goals/docs).
2. (builder) Claude window: streamed text (`--include-partial-messages`), session id kept in its db, `--resume <id>` after a restart (his earlier question: yes, resume, now that it is the main), a per-turn "result" ends the turn.
3. (builder) make the Claude window the DEFAULT chat on the desktop; the bot's chat stays as "Bot (API)" fallback until Ingi says remove.
4. (Ingi/coder) auth event on goals -> then the tool path: Claude writes ```plang {goal, parameters}``` or MCP; each call passes the auth event. Until then Claude is text only: it can talk, not do. That is the honest limit of "main" today.

## Needs from Ingi
- OK that main = text-only until the auth event exists (otherwise bypass = Claude as root: not offered).
- Who writes /opt/plangos-claude/CLAUDE.md (his voice/rules): Ingi, or builder drafts and Ingi approves.
