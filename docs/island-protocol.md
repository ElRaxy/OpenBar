# Talking to the island: `openbar notify`, `openbar ask` and the protocol under them

Openbar has a way in for anything on your computer that isn't one of the agents it already knows: a build script, a cron job, a CI run on your laptop, or an agent nobody wrote an integration for. It can do two things:

- Notify: put a short notice in the island, such as "Deploy done".
- Ask: put a question there, wait for your answer and hand it back, such as "Migrate the production database?" with Yes and No, or with choices of your own.

There are three ways in:

1. The `openbar` command (below).
2. The MCP server, `openbar mcp`, for agents that speak MCP.
3. The protocol itself: one JSON object over a local socket or pipe. The [examples](#examples) at the end use nothing from Openbar.

The island has to be running with **Sessions** on. With Sessions off, nothing listens, and every caller hears "no island".

## The `openbar` command

```sh
openbar notify "Deploy done" --title CI --project ~/code/shop --level success
openbar ask "Ship it?" --timeout 300 --default no
openbar ask "Which environment?" --options staging,production,cancel
```

### Getting it

- Mac: it's inside the app, at `Openbar.app/Contents/Helpers/openbar`. **Settings › Sessions › Command line tool › Install** links it into `/usr/local/bin` (or `/opt/homebrew/bin` when that's the one you can write to; otherwise the Mac asks for your password). **Uninstall** takes the link away again. If you installed Openbar with Homebrew, the cask has linked it already.
- Windows: the installer adds `%LOCALAPPDATA%\Openbar\bin` to your user `PATH`. The `openbar.exe` in there is a copy of the app made into a console program, so terminals wait for it and pass its exit code on. Open a new terminal after installing so it picks up the new `PATH`.
- Linux: the `.deb` and `.rpm` packages add `/usr/bin/openbar`, a short script that runs the app as the command line tool. With the AppImage, run `Openbar.AppImage notify …` directly, or link it into your `PATH` yourself.

### `openbar notify TEXT`

Puts a notice in the island and returns at once.

| Option | Meaning |
|---|---|
| `--title TITLE` | A heading above the text. |
| `--source NAME` | Who is talking, as the island names it ("Notice from CI"). Defaults to the title, then to the script or program that ran `openbar`. |
| `--project PATH` | Files the notice under that project's folder in the island, beside its sessions. Relative paths and `~` are resolved here. |
| `--level info\|success\|error` | The notice's mark and color. `info` is the default. |
| `--json` | Print the result as JSON instead of nothing. |

### `openbar ask TEXT`

Puts a question in the island and waits for the answer. It prints the answer on standard output.

| Option | Meaning |
|---|---|
| `--options A,B,C` | The choices, one button each (1 to 6). Without it, the question is Yes or No. |
| `--timeout SECONDS` | How long the question stays up. 300 by default; from 1 second to a day (86400). |
| `--default OPTION` | What counts as the answer when time runs out. Must be one of the options. |
| `--title`, `--source`, `--project`, `--json` | As for `notify`. |

### Exit codes

| Code | `notify` | `ask` |
|---|---|---|
| 0 | the island took it | answered: the choice is printed (for a yes/no question, "yes") |
| 1 | | answered "no" in a yes/no question (no `--options`, or `--options` of just Yes and No in any order and case), or the question was dismissed |
| 2 | no island running | no island running, or it quit before answering |
| 3 | | the time ran out (with `--default`, the default is printed and counts as the answer instead) |
| 4 | | the island won't show the question: its project folder is hidden |
| 5 | the island refused it: too many at once, or it didn't make sense | the same |
| 64 | wrong arguments | wrong arguments |

So a yes/no question works straight in an `if`:

```sh
if openbar ask "Migrate the production database?" --project ~/code/shop; then
  ./migrate.sh
fi
```

With `--default`, the default stands in for an answer: `--default no` on a yes/no question prints "no" and exits 1, as if you'd pressed No.

With `--json`, `notify` prints `{"ok":true}` and `ask` prints the island's answer as it came (see [answers](#the-answer)). When no island is running you get `{"ok":false,"reason":"no-island"}` or `{"answer":null,"reason":"no-island"}`, and when a `--default` stood in, `{"answer":"no","reason":"timeout","default":true}`. The exit codes stay the same.

## The MCP server: `openbar mcp`

`openbar mcp` is an MCP server that talks over standard input and output. Your agent starts it as a child process, so it opens no port. Each tool call goes over the same socket or pipe as the command.

```sh
claude mcp add openbar -- openbar mcp
```

The same works on Windows. Other MCP clients take the same command in their config:

```json
{ "mcpServers": { "openbar": { "command": "openbar", "args": ["mcp"] } } }
```

It offers two tools:

- **`notify`**: `text` (required), `title`, `level` (`info`, `success`, `error`), `project`.
- **`ask`**: `text` (required), `options` (a list; Yes and No when left out), `timeout` (seconds), `default`, `title`, `project`.

The source is the client's own name, as it gave it when it connected ("claude-code", say). The project is the folder the agent started the server in, unless the call names one. `ask` returns the choice as its text, and as `{"answer": "…"}` in its structured result. When nobody answered, the result says why (`{"answer": null, "reason": "timeout"}`). It's marked as an error when there's no island, when the arguments are wrong, or when the island refused the request (too many, say). The server closes when the client closes its input, and a question it still had up leaves the island.

## The protocol

### Where the island listens

Only your own user can reach any of these.

| System | Endpoint |
|---|---|
| Mac | the Unix socket `~/Library/Application Support/com.openbar.app/claude-hooks.sock`. When that path is too long for a socket (over 103 bytes), `~/.openbar/com.openbar.app.sock`. The Developer build uses `com.openbar.app.dev` in both places. |
| Linux | the Unix socket `~/.openbar/com.openbar.island.sock`. When `~/.openbar` would be longer than 72 bytes, `/tmp/openbar-$USER/com.openbar.island.sock`. |
| Windows | the named pipe `\\.\pipe\openbar-claude-hooks-com.openbar.island-<you>`, where `<you>` is `%USERNAME%` with everything but ASCII letters and digits left out. |

The `openbar` command reads the environment variable `OPENBAR_SOCKET` first, if it's set. That's handy for tests.

### One request, one answer

1. Connect.
2. Write one JSON object in UTF-8. The island starts reading it once the object is complete, so you don't need to close your side. A newline after it does no harm.
3. Read until the island closes the connection. What you read is the answer, one JSON object.

A request looks like this:

```json
{
  "openbar": "external",
  "v": 1,
  "hook": "ask",
  "pid": 4242,
  "event": {
    "source": "deploy.sh",
    "title": "Release 2.4",
    "text": "Ship it?",
    "project": "/Users/me/code/shop",
    "options": ["yes", "no"],
    "timeout": 300
  }
}
```

| Field | | Meaning |
|---|---|---|
| `openbar` | required | Always `"external"`. |
| `v` | required | Always `1`. Any other version is refused with `unsupported`. |
| `hook` | required | `"notify"` or `"ask"`. |
| `pid` | optional | Your process id. With it, or with the process at the other end of the connection, the island tells when an asker has gone away and drops its question. |
| `event.source` | required | Who is talking: a script, a tool, an agent. Up to 40 characters. |
| `event.text` | required | What to say. Up to 1000 characters; line breaks are kept. |
| `event.title` | optional | A heading. Up to 80 characters. |
| `event.project` | optional | An absolute folder path. The notice or question goes under that project in the island, and follows its mute and hide rules. |
| `event.level` | `notify` only | `"info"` (default), `"success"` or `"error"`. |
| `event.options` | `ask` only | 1 to 6 distinct choices of up to 40 characters each. Defaults to `["yes", "no"]`. |
| `event.timeout` | `ask` only | Seconds the question stays up, from 1 to 86400. Defaults to 300. |

Longer text is cut to fit and ends in "…". The island shows everything as plain text and never renders it as markup or runs it. Control characters and the characters that reverse the direction of text are taken out, and line breaks in a title, a source or an option become spaces.

Requests bigger than 4 MB are dropped unread.

### The answer

To `notify`:

```json
{"ok": true}
{"ok": false, "reason": "rate-limited"}
```

To `ask`, once you've answered in the island, or once it gives up:

```json
{"answer": "yes"}
{"answer": null, "reason": "timeout"}
```

| `reason` | When |
|---|---|
| `timeout` | Time ran out with no answer. |
| `dismissed` | You closed the question without picking a choice. |
| `hidden` | The question's project folder is hidden in the island, so it went straight back, like a hidden session's permission. |
| `rate-limited` | This source sent more than 10 requests in the last minute, or all sources together more than 30. |
| `busy` | 8 questions are already waiting. |
| `invalid` | A required field is missing or doesn't fit the table above. `detail` says which. |
| `unsupported` | `v` or `hook` isn't one the island knows. |

If the connection closes with nothing to read, the island went away (it quit, or Sessions was turned off) before it answered.

### Limits

- 10 requests per source in any minute, the source compared without regard to case, and 30 from all sources together.
- 8 open questions at a time, and the 20 newest notices.
- A notice goes away after 10 minutes, or when you click it.

## In the island

- A notice is a row of its own, with its level's mark, the title (or the source), the text and how long ago it came. A question has its choices as buttons, a countdown, and a close button that answers `dismissed`.
- With a project, the row sits in that project's group when the list is grouped by project, and carries the project's name otherwise.
- The **muted and hidden folders** in **Settings › Sessions** apply: a muted folder's notices and questions show without sound or opening the island. A hidden folder's notices are dropped, and its questions are answered `hidden` at once.
- **Quiet hours** apply too: rows still appear, without sound, and the island doesn't open by itself. A question counts as a question here, not as a permission ask.
- With **Show previews** off, a row says only "Notice from CI" or "Question from CI". The text is left out.
- A notice plays the sound for a finished turn, and a question the sound for a question, as chosen in **Settings › Sessions › Sounds**.

## Security

- The socket or pipe is the one Claude Code's hooks already use. On a Mac and on Linux, the socket is readable by its owner only (0600, in a 0700 folder), and the island checks the user id of every process that connects (`getpeereid` on the Mac, `SO_PEERCRED` on Linux). On Windows, the pipe's security descriptor lets in only your user and SYSTEM.
- Nothing listens on the network. `openbar mcp` talks over its own standard input and output only.
- Hooks from remote hosts and containers reach the same socket through their relays, but a notice or question coming that way is ignored. Only processes on this computer can post one.
- Requests are limited in size, in number per source and in what they can show, so a runaway loop can't flood the island.

## Examples

These follow only this page. Neither needs Openbar's code or its command.

### Shell (Mac and Linux)

```sh
#!/bin/sh
# Mac: the socket below. Linux: SOCK="$HOME/.openbar/com.openbar.island.sock"
SOCK="$HOME/Library/Application Support/com.openbar.app/claude-hooks.sock"
send() { printf '%s' "$1" | nc -U "$SOCK"; }

send '{"openbar":"external","v":1,"hook":"notify","event":{"source":"backup","text":"Backup finished","level":"success"}}' >/dev/null

answer=$(send '{"openbar":"external","v":1,"hook":"ask","event":{"source":"backup","text":"Delete last month'"'"'s snapshots?"}}')
case "$answer" in
  *'"answer":"yes"'*) echo "deleting…" ;;
  *) echo "keeping them ($answer)" ;;
esac
```

`nc` is built into the Mac. On Linux it's in the `netcat-openbsd` package (Debian, Ubuntu) or `nmap-ncat` (Fedora).

### PowerShell (Windows)

```powershell
$name = "openbar-claude-hooks-com.openbar.island-" + ($env:USERNAME -replace '[^A-Za-z0-9]', '')
function Send-Island($json) {
  $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $name, 'InOut')
  $pipe.Connect(2000)
  $bytes = [Text.Encoding]::UTF8.GetBytes($json); $pipe.Write($bytes, 0, $bytes.Length); $pipe.Flush()
  $answer = (New-Object IO.StreamReader($pipe)).ReadToEnd(); $pipe.Dispose(); $answer
}
$null = Send-Island '{"openbar":"external","v":1,"hook":"notify","event":{"source":"backup","text":"Backup finished","level":"success"}}'
$answer = Send-Island '{"openbar":"external","v":1,"hook":"ask","event":{"source":"backup","text":"Delete old snapshots?"}}' | ConvertFrom-Json
if ($answer.answer -eq 'yes') { 'deleting…' } else { "keeping them ($($answer.reason))" }
```

### Python (Mac, Linux and Windows)

```python
import json, os, socket, sys

def island(hook, **event):
    message = json.dumps({"openbar": "external", "v": 1, "hook": hook, "pid": os.getpid(), "event": event}).encode()
    if sys.platform == "win32":
        user = "".join(c for c in os.environ["USERNAME"] if c.isascii() and c.isalnum())
        with open(rf"\\.\pipe\openbar-claude-hooks-com.openbar.island-{user}", "r+b", buffering=0) as pipe:
            pipe.write(message)
            return json.loads(pipe.read(1 << 20) or b"null")
    path = ("~/Library/Application Support/com.openbar.app/claude-hooks.sock" if sys.platform == "darwin"
            else "~/.openbar/com.openbar.island.sock")
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(os.path.expanduser(path))
        s.sendall(message)
        return json.loads(b"".join(iter(lambda: s.recv(65536), b"")) or b"null")

island("notify", source="nightly", text="Tests passed", level="success")
reply = island("ask", source="nightly", text="Publish the build?", options=["publish", "skip"], timeout=120)
print(reply["answer"] or reply["reason"])
```

`ConnectionRefusedError` or `FileNotFoundError` (on Windows, `FileNotFoundError` for the pipe) means no island is running.
