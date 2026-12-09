# The away-notifications webhook (#214)

Settings › Sessions › Notifications away from the computer › Other channels ›
**Webhook** posts a JSON body to an address of yours whenever a session needs
you or ends a turn while you're away. Use it for Home Assistant, n8n, Node-RED,
Pushover through a small relay, or anything else that takes an HTTP POST. See
[away-notifications.md](away-notifications.md) for when messages go out.

## The request

- `POST` to the address as written, `Content-Type: application/json`,
  `User-Agent: Openbar/<version>`.
- Redirects aren't followed, no cookies are kept, and the request gives up
  after 20 seconds. Any 2xx counts as delivered.
- `http://` works, for a server on your own network; anywhere else use
  `https://`.

## The body

```json
{
  "version": 1,
  "type": "request",
  "event": "permission",
  "id": "0123456789abcdef0123456789abcdef",
  "agent": "Claude Code",
  "agentId": "claude",
  "project": "web",
  "session": "fix login",
  "summary": "Wants to run a command.",
  "detail": "rm -rf build && echo done",
  "quiet": false,
  "at": "2027-01-15T14:05:00Z"
}
```

| Field | Always | Meaning |
| --- | --- | --- |
| `version` | yes | `1`. A change that breaks a field gets a new number. |
| `type` | yes | `request` (a session waits on you), `settled` (a request you were told of ended), `ended` (a turn ended) or `test` (Send test in Settings). |
| `event` | not on `test` | `permission`, `question`, `finished`, `error` or `limit`: what the channel was told of. |
| `id` | yes | 32 hex characters. A request's `settled` body carries the same id as its `request`. |
| `agent`, `agentId` | yes | The agent's name and a stable id (`claude`, `codex`, `gemini`, …). |
| `project` | yes | The project folder's name, not its path. |
| `session` | yes | The session's name as the island shows it. |
| `summary` | yes | One line: "Wants to run a command.", "Asks you a question.", "Finished.", "Stopped on an error.", … |
| `detail` | no | The command, the files a change touches, the question with its options, the plan, or the last reply of a finished turn, cut to 500 characters with a note when longer. Left out with **Don't send code** on, and on `settled`. |
| `outcome` | on `settled` | "Allowed from your phone", "Denied from your phone", "Answered on the computer", "No longer waiting", … |
| `quiet` | yes | `true` in the island's quiet hours, so your automation can stay quiet too. |
| `at` | yes | When it happened, ISO 8601 in UTC. |

The webhook can't answer a request; answer it on the computer, in Telegram or
with ntfy's buttons.
