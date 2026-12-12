# What a session left running

A session's page lists under **Running** the commands its agent started that are still alive (#440): a dev server, a test watcher, `python -m http.server`. Each one shows the program, the ports it listens on as links that open `http://localhost:<port>`, how long it has run, and **Stop**, held like stopping a turn. Stop ends the command and everything it started. This is on Mac, Windows and Linux, by the same rules (`Sources/Openbar/Services/ClaudeSessions/SessionRunning.swift` on the Mac, `windows/src-tauri/src/sessions/running.rs` on Windows and Linux).

The session's row in the list carries a small mark while anything runs: the port when one command serves one (`:3000`, which opens the page from the row), else how many run (`2 running`). It takes the place of the older "2 left running" words, which counted only Claude Code's background commands.

## How they are found

Every few seconds (two while a session's page is open, six otherwise) Openbar reads the agent's process tree:

- An agent runs each command in a shell of its own (`zsh -c`, `bash -c`, `sh -c`, `powershell -Command`, `cmd /c`), a child of the agent or of its sandbox (`sandbox-exec`, `bwrap`, `codex-linux-sandbox`). Each such shell still alive is one item.
- A shell that hands itself over to its program (`bash -lc "npm run dev"` becomes `npm`) leaves the program as the agent's child. It counts once it started ten seconds or more after the agent; the agent's helpers start with it.
- The agent's other children are its helpers and are left out: MCP servers, language servers, Codex's app-server, and the `caffeinate` Claude Code keeps a Mac awake with. So is anything younger than three seconds (hooks, status lines) and the island's own hook.
- A Codex thread runs in Codex's app-server, which runs every thread. Its commands go to the thread whose folder holds theirs (the deepest one, so `cd web && npm run dev` stays with its thread), and to none when two threads share that folder.
- Ports come from the system: each process's open sockets on the Mac (`proc_pidfdinfo`, only for the items' processes), `/proc/net/tcp` and the processes' sockets on Linux, the TCP table on Windows, for the item's shell and everything under it.

While the agent works, only items that listen on a port show, so the commands of the turn under way don't flicker in and out. Once the turn ends, everything still running shows.

Stop checks that the shell is still the one that was listed (same pid, same start), then ends its tree: on the Mac and Linux with `SIGTERM`, and `SIGKILL` three seconds later for what is left; on Windows by ending each process.

## Not covered

Sessions over SSH, in containers or in the Claude app show no list: their processes aren't on this machine's process table.
