# What a session left running

A session's page lists under **Running** the commands its agent started that are still alive (#440): a dev server, a test watcher, `python -m http.server`. Each one shows the program, the ports it listens on as links that open `http://localhost:<port>`, how long it has run, and **Stop**, held like stopping a turn. Stop ends the command and everything it started. This is on Mac, Windows and Linux, by the same rules (`Sources/Openbar/Services/ClaudeSessions/SessionRunning.swift` on the Mac, `windows/src-tauri/src/sessions/running.rs` on Windows and Linux).

The session's row in the list carries a small mark while anything runs: the port when one command serves one (`:3000`, which opens the page from the row), else how many run (`2 running`). It takes the place of the older "2 left running" words, which counted only Claude Code's background commands.

## How they are found

Every few seconds (two while a session's page is open, six otherwise) Openbar reads the agent's process tree:

- An agent runs each command in a shell of its own (`zsh -c`, `bash -c`, `sh -c`, `powershell -Command`, `cmd /c`), a child of the agent or of its sandbox (`sandbox-exec`, `bwrap`, `codex-linux-sandbox`). Each such shell still alive is one item.
- A shell that hands itself over to its program (`bash -lc "npm run dev"` becomes `npm`) leaves the program as the agent's child. It counts once it started ten seconds or more after the agent; the agent's helpers start with it.
- The agent's other children are its helpers and are left out: MCP servers, language servers, Codex's app-server, and the `caffeinate` Claude Code keeps a Mac awake with. So is anything younger than three seconds (hooks, status lines) and the island's own hook.
- A Codex thread runs in Codex's app-server, which runs every thread. Its commands go to the thread whose folder holds theirs (the deepest one, so `cd web && npm run dev` stays with its thread). When two threads share that folder (an older thread is often still loaded there), a command goes to the one alone whose tool call started up to five seconds before its shell (or two after, for clocks that differ); else to none.
- Git for Windows' bash (MSYS) runs a program by forking: it starts a new process and ends the one in between, so what `npm run dev` runs lands under a parent that is gone. A bash of Git's own runtime (`usr\bin`) whose parent is gone (or whose parent's pid now names a younger process) is put back under the shell it forked from: an MSYS bash of a session's command in the same folder, started at most two seconds before it and still waiting on its forks (only console hosts and shells under it), the last such to start, one not given a fork yet first (`a & b` gives one shell two). The server then stays with its command, its port and its Stop. A fork of the person's own Git Bash in the same folder within those two seconds could be taken for one, and two commands an agent starts in one folder within a few hundredths of a second can swap their servers; both are rare enough to accept. A fork that goes back under no shell is read whole, so it can still show as a guess.
- Ports come from the system: each process's open sockets on the Mac (`proc_pidfdinfo`, only for the items' processes), `/proc/net/tcp` and the processes' sockets on Linux, the TCP table on Windows, for the item's shell and everything under it.

- A command seen under its agent stays its session's while it runs, also once it leaves the tree: when the agent exits, or when the shell between them ends.
- A server started with `nohup … &` or `disown` leaves the tree before it is seen. One whose folder is the session's, that started after the agent and listens on a port, is shown as a guess, marked **?**, with no Stop: it could be one the person started there. On the Mac that means a process launchd took in; on Linux, one init or the user's service manager (`systemd --user`) took in; on Windows, one whose parent is gone. When two sessions share the folder, it goes to the one that started last. A session in the home folder gets no guesses, since that is where the desktop starts its apps, and neither does a terminal multiplexer's server (`tmux`, `screen`, `zellij`), which detaches by itself.

While the agent works, only items that listen on a port show, so the commands of the turn under way don't flicker in and out. Once the turn ends, everything still running shows.

Stop checks that the shell is still the one that was listed (same pid, same start), then ends its tree: on the Mac and Linux with `SIGTERM`, and `SIGKILL` three seconds later for what is left; on Windows by ending each process.

## Port Manager

On the Mac, Port Manager (its Settings page and its menu panel card) names the session behind a port it lists: "from Claude Code · my-app", the agent and the project, for a process that is one of a session's commands or runs under one. A guess is not named, as it may be the person's own. Its filter finds those ports by agent or project too. Windows and Linux have no Port Manager.

## When the agent exits

A session whose agent exited while something it started still runs stays listed as **Ended**, with its Running list and Stop, so nothing is left running unnoticed. It leaves the list once the last of them ends, by Stop or by itself. A guess stays beside them but never keeps the session listed by itself, since it may be the person's own server. A session that comes back under a new id with the same agent (`/clear`) hands its commands to the new one. An ended session takes no replies, from the island or the phone, and on the phone it closes as before.

## Not covered

Sessions over SSH, in containers or in the Claude app show no list: their processes aren't on this machine's process table.
