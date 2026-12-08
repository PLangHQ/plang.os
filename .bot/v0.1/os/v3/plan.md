# v3 — terminal edition, first stage (Ingi 2026-12-08: "getum við byrjað á terminal plangos?")

plangos/terminal: a plang app with the same goals the service already calls on the screen (Pair, Ask, Paired, Wifi),
drawing on the first console. No change to the service; screen.json picks the screen. Stage-Debian.ps1 gets -Edition.
Stage 1: logo, QR, accept admin, remove admin, Wi-Fi. Later: plang taking commands at the terminal, the bot, login.

The service holds the screen's stdin/stdout (its calls), so the app writes and reads the console device with plain
programs (tee, head, stty). Typed-ahead input is thrown away before a question, so it cannot answer it.
