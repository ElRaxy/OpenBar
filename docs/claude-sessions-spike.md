# Claude sessions spike

Findings from a throwaway interactive Claude Code 2.1.306 session, driven through a pseudo-terminal with hooks installed only in that folder's `.claude/settings.local.json`. They ground the Sessions section of the island. The formats are internal to Claude Code and can change between versions.

## Session registry

`~/.claude/sessions/<pid>.json` appears once the session is ready and is removed when it exits normally. `status` moved through `idle`, `busy` and `waiting` as expected. A pending tool permission writes `"status":"waiting","waitingFor":"permission prompt"`, and answering it returns the file to `busy`, then `idle`.

A session started from inside another Claude Code session inherits `CLAUDE_CODE_CHILD_SESSION` and writes neither a registry file nor a transcript. Such sessions cannot be listed.

## Hooks

Every hook ran with the Claude Code process as its parent (`getppid()` is the session pid), and received `CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_CODE_SSE_PORT` (when an IDE is attached) and `TERM_PROGRAM`.

For one Bash call the events arrived in this order: `PreToolUse` (with `tool_use_id`), `PermissionRequest` (no `tool_use_id`, with `permission_suggestions`), `Notification` (`permission_prompt`), `PostToolUse` (same `tool_use_id`), `Stop` (with `last_assistant_message`).

`PermissionRequest` races the terminal dialog:

- `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}` ran the command. The transcript recorded `permissionDecision: {"decision":"accept","source":"hook"}` and the terminal showed "Allowed by PermissionRequest hook".
- `behavior: "deny"` with a `message` blocked it (`"decision":"reject","source":"hook"`).
- Answering in the terminal first ran the command (`"source":"user_temporary"`), but the hook process kept waiting. The app must release a pending request itself once the registry leaves `waiting` or a later event arrives for that session.

Editing the hook settings while the session was running took effect on the next prompt, without a restart.

## Typing into the session

Text written to the session's terminal input arrives as a typed prompt (`origin: {"kind":"human"}`, `promptSource: "typed"`):

- Wrapped in bracketed paste (`ESC[200~ … ESC[201~`) and followed by a return, multi-line text became one prompt with its line breaks intact.
- Typed while the session was busy, it was queued (`queue-operation` `enqueue`), then folded into the running turn as a `queued_command` attachment and answered after it.

Text must never be typed while the registry says `waiting`: keys would go to the dialog.

## Confirmed end to end in the app

With the Developer build running against real sessions on macOS 26 and Claude Code 2.1.306:

- Installing the hooks from Settings added them to `~/.claude/settings.json` with a backup and left every other setting as it was. Sessions already running picked them up without a restart.
- A reply typed in the island reached a session in Terminal (through `do script` with a bracketed paste) and one in Antigravity's integrated terminal (through the bundled extension's `sendText`) as a typed prompt, `origin: {"kind":"human"}`.
- Allow and Deny from the island were recorded as `"source":"hook"`. Answering in the terminal first was recorded as `"user_temporary"`, and the island let go of its waiting hook at once.
- Quitting the app while a permission waited ended the hook quietly; the terminal kept asking and the answer given there went through.
- With the island closed, a session asking for permission opened it on that session's page; a finished turn showed a notice instead.
- Open selected the session's Terminal tab.

The extension's `net` server must allow half-open connections: `nc` and other clients end their side once the request is sent and still wait for the answer.

Not run end to end: the Always answer, which hands back `permission_suggestions` as `updatedPermissions` and is covered by unit tests only.

## Later findings (2.1.307)

- The registry says `"shell"` for a session at rest while a command it started in the background still runs (`status === "idle" && <background shell> ? "shell"`). The island shows it as working in the background, not done.
- While a subagent sent to the background works, the registry stays `"busy"` (`isLoading || delegatedActive`) though the turn that sent it ended with `end_turn` and the Stop hook (2.1.308). Its `Agent` result carries `toolUseResult` `isAsync: true`, `status: "async_launched"`, `agentId` and `description`, and its end comes as a `<task-notification>` naming that `agentId`. The island shows the session in the background until then; the registry going idle releases it if the end was missed.
- The registry rests (`"idle"`, or `"shell"` with only a command of its own running) only once no subagent works, so the island ends every subagent last seen working before that change, even one whose end it never read (verified 2.1.312).
- Claude Code's own forks (`runForkedAgent`: `extract_memories` every few turns, `prompt_suggestion`, `hook_prompt` and others) get a fresh `agentId`, so their tool hooks carry `agent_id`, but they fire no `SubagentStart` or `SubagentStop` (only `runAgent` does) and keep no transcript (`skipTranscript`). A hook from inside an agent the island has not seen start lists nothing (2.1.312).
- `"dialog open"` covers every dialog in the terminal, including ones the person opens, like `/usage`. Only dialogs Claude Code raises itself send a Notification hook.
- Claude Code attaches an image when a paste is nothing but the path of a PNG, JPEG, GIF or WebP file, and reads the file a moment later. A return sent at once goes out without it. Terminal adds a return after every `do script`, so the image paths go first with a paste left open, which that return joins as a line break; after a pause the text closes the paste and its return sends the reply. Confirmed in a throwaway session: the transcript held the image block and the model described the picture.

## Questions (2.1.308)

- AskUserQuestion runs the PermissionRequest hook like any tool, with `tool_input.questions` as Claude wrote them. Answering `{"behavior":"allow","updatedInput":{<the same input>,"answers":{"<question text>":"<label>"}}}` answers it: the terminal shows "User answered Claude's questions … Allowed by PermissionRequest hook". A multiSelect question takes a list of labels, and any text not among the labels stands as the person's own answer.
- Claude Code checks the answer: every other key must equal the input it sent, keys of `answers` must be its question texts, a list is taken only for multiSelect, and all answers together must stay within 32,768 UTF-16 units.
- While the dialog is open the registry says `waitingFor: "input needed"`, not `"permission prompt"`.
- Confirmed in throwaway sessions: a single choice clicked on the island, two questions with a multiSelect answered together, and Skip, which Claude reads as "The user skipped the question from the Dynamic Island without answering."

## Clawds (2.1.308)

- Claude Code's theme names Clawd's body `clawd_body: rgb(215,119,87)`, and a subagent's color one of `red`, `blue`, `green`, `yellow`, `purple`, `orange`, `pink` or `cyan` (`*_FOR_SUBAGENTS_ONLY`). An agent definition picks it with a `color:` line in its frontmatter. Claude Code strips a byte order mark, accepts any line ending (`/^---\s*\n([\s\S]*?)---\s*\n?/`) and reads the frontmatter as YAML, so a comment after the value is not part of it.
- A subagent's `agent-<id>.meta.json` names its `agentType` but not its color. A plugin's agent is typed `<plugin>:<agent>`. Installed plugins are listed in `~/.claude/plugins/installed_plugins.json` (`{"version":2,"plugins":{"<plugin>@<marketplace>":[{"installPath":…}]}}`); plugins synced from the account sit in `~/.claude/plugins/synced/<account>/<folder>/`, naming themselves in `plugin.json` or `.claude-plugin/plugin.json`. The account's `manifest.json` lists the folder in use for each plugin, `<name>` or `<name>~g<generation>` when it gives a `generation`, and names older copies still on disk in `staleDirs`.
- `claude --resume <id>` keeps the session's id under a new process, so its Clawd stays the same. Confirmed in a throwaway session.

## Agent teams (2.1.318)

A real `claude` 2.1.318 with `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` led a team of three (researcher, tester, writer) in a throwaway home, against a scripted stand-in for the API. The team ran once with `teammateMode: "in-process"` and once with `"tmux"`, inside a tmux server of its own.

### Files

- Every session with teams on has one team from its first moment: `<config>/teams/session-<first 8 characters of the session id>/config.json`, where `<config>` follows `CLAUDE_CONFIG_DIR`. At first the only member is the lead (`"agentType": "team-lead"`, `"tmuxPaneId": "leader"`). There is no tool for making or deleting a team any more.
- A teammate's entry: `agentId` (`<name>@<team>`), `name`, `agentType` (the agent it was spawned as, such as `general-purpose`), `color`, `model`, `joinedAt`, `cwd`, `backendType` (`in-process` or `tmux`) and `tmuxPaneId` (`in-process`, or the pane's `%N`). Pane teammates also get `isActive`, which turns false when one rests or fails.
- A teammate that agrees to shut down is taken out of `members`. When the lead exits, Claude Code closes the teammates' panes and removes the team's folder. Old `tasks/session-*` folders stay behind, most of them empty.
- The team's task list is `<config>/tasks/<team>/<id>.json` (`id`, `subject`, `description`, `activeForm`, `owner`, `status`, `blocks`, `blockedBy`), beside `.lock` and `.highwatermark`. With teams on, the lead's own tasks are kept there too, never in `tasks/<session id>/`.
- The task tools exist only for older models: `TaskCreate` and the others are offered when the model is one of `claude-3-*` … `claude-opus-4-7`, `claude-sonnet-4-*` or `claude-haiku-4-5`, when `CLAUDE_CODE_ENABLE_TODO_TOOLS` is set, or without a terminal. On the current models a team has no task list at all.

### In-process teammates

- Each one runs as a subagent of the lead with a steady `agent_id` of `a<name>-<16 hex digits>`. `SubagentStart` fires every time it takes up a message, and its hooks carry the lead's `session_id`, that `agent_id`, and `agent_type` set to the teammate's **name**. Its transcript is `subagents/agent-a<name>-<hex>.jsonl`; the `.meta.json` beside it says `"taskKind": "in_process_teammate"`, with `name`, `teamName`, `color` and `spawnedAgentType`.
- After a turn: `SubagentStop`, then `TeammateIdle` (`teammate_name`, `team_name`). `TaskCompleted` (`task_id`, `task_subject`, `teammate_name`, `team_name`) fires when a teammate marks its task done with `TaskUpdate`. `TaskCreated` fires for each `TaskCreate`, from the lead too.
- A teammate's permission ask is an ordinary `PermissionRequest` from the lead's session with the teammate's `agent_id` and `agent_type`. The lead's registry says `waiting` and `"permission prompt"`, and the terminal titles the dialog "Bash command · from the researcher agent". An answer from the hook lets the teammate carry on.
- A teammate whose request fails (a 400 here) fires no hook at all. Its transcript ends on an assistant record with `isApiErrorMessage: true`, and the lead prints "Teammate @tester failed: API Error: …".
- A teammate that shuts down ends with `SubagentStop` and no `TeammateIdle`, and is gone from `members`.
- The lead's registry stays `busy` while teammates work. Each teammate going idle wakes the lead for a turn of its own: `Stop` again, with no `UserPromptSubmit` before it.

### Teammates in tmux panes

- Each one is its own `claude --agent-id <name>@<team> --agent-name <name> --team-name <team> --agent-color <color> --parent-session-id <lead session id> --agent-type <type> --permission-mode … --model …` in a pane split from the lead's. It has its own `session_id`, fires `SessionStart` and the rest from its own process (`TMUX_PANE` is its pane), with `agent_type` set to the agent type and no `agent_id`. It writes **no** `sessions/<pid>.json`.
- Its permission asks never reach a hook. The teammate shows "Waiting for team lead approval", the dialog opens in the **lead's** terminal, the lead's registry says `waiting` and `"permission prompt"`, and the lead's hooks get only a `Notification` with `notification_type: "worker_permission_prompt"` and `message: "researcher needs permission for Bash"`. Only the lead's terminal can answer it.
- A failed request leaves `isActive: false` and an API error record in the teammate's own transcript. Shutting down ends its process (`SessionEnd`) and closes its pane.

### What Openbar showed before teams were supported (Mac, 3.10.0)

- In-process: one row for the lead, "In background · writer teammate". The teammates were listed on its page as ordinary running subagents, and the one that failed later read "Done". There was no task count, because the team's task list sits under the team's name. The teammate's permission ask came to the island like any other, with nothing saying who asked.
- tmux panes: the teammates were not listed at all, and the lead's row read "Done" while they still worked. A teammate's permission ask turned the lead's row into "Needs permission" with "Answer this one in the terminal", again without a name.
- Neither mode left duplicate or stale rows. Once the lead exited, the list was empty.

### What Openbar does with a team (#311)

- `TeammateIdle`, `TaskCreated` and `TaskCompleted` join the Claude Code hooks. Openbar only listens to them: the hook always exits 0 and never answers, so it cannot block a teammate or a task. A team event makes Openbar read the team's task list again at once.
- Openbar reads the team's config next to the lead's registry record, and the task list under the team's name. A team shows only once it has a teammate, and it goes when its folder goes, so no teammate outlives its lead.
- In-process teammates are matched to the lead's subagents by name (`agent_type`, or the `a<name>-` id), and they are left out of the Subagents list. A teammate's held `PermissionRequest` carries its `agent_id`, so the card says who asks, and an answer from the island goes back through the hook (`"source":"hook"`).
- A pane teammate's hooks come from its own process. Openbar reads that process's arguments (`--parent-session-id`, `--agent-name`) from the hook's parent processes while the hook still waits. The hooks then feed the lead's team, never a row of their own. The hook process and the shell running it end once they are let go, so this has to happen before then. A pane teammate's ask is named from the lead's `worker_permission_prompt` notice. Only the lead's terminal can answer it, so the card says so and Open goes there. The notice can come before the registry says the lead waits, so the name is kept for a few seconds.
- A failed request leaves no hook behind. A teammate whose transcript ends on an API error shows as failed until a later hook or line says it went on.
- While a pane teammate works, the lead's row reads "in the background", not "done". Open selects the teammate's own pane, and Reply types into it.

Confirmed on macOS 26 with a real `claude` 2.1.318 and a scripted API, in-process and in tmux panes: teammates under the lead with their tasks, "Team · n of 7 tasks", a teammate's ask answered from the island with the teammate carrying on, a failed teammate, a teammate shut down, Open selecting the pane, Reply reaching the pane, and an empty list once the lead exits.
