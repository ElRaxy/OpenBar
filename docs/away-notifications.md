# Notifications away from the computer (#214)

Step away and a session that needs you just waits until you come back. This
feature sends it to your phone instead. Telegram gets everything: each request
with the island's buttons, a thread per session that reads like a chat with
the agent (without threads, a live card per session), and the chance to write
to a session or start a new one. Discord only tells you, and edits its post
once a request ends.

Everything here is off until you set it up, and Settings says what is sent and
to whom before you start. It works the same on Mac, Windows and Linux. The
step-by-step guide with pictures is at [openbar.run/phone](https://openbar.run/phone).

## Where it lives

Settings › Sessions › **Notifications away from the computer**. The section
has three parts:

- **When to send**, shared by every channel: after a few minutes without
  keyboard or mouse input (five by default), or as soon as the screen locks.
  **Send even while I'm at the computer** skips the wait.
- **Telegram**, set up with a bot you make yourself.
- **Other channels**: Discord.

The island's quiet hours and muted folders apply to both channels. A muted
or hidden folder sends nothing. In quiet hours Telegram and Discord messages
arrive without a sound. A permission ask still rings when the island lets
asks through quiet hours.

Each channel picks what it hears of: **needs permission**, **asks a
question**, **finishes a turn**, **stops on an error**, **hits a plan limit**,
**continued after the limit** (Openbar sent `continue` once the limit reset;
see Settings › Sessions › Continue after the limit resets). Telegram starts
with all six. Discord starts with the first two.

**Don't send code** is per channel. With it on, a message holds only the
agent, the project, the session's name and the kind of request ("wants to run
a command", or in a thread "Can I run this?" and that it's hidden). Allow and
Deny still work.

## Telegram

### Setting it up

1. **Open BotFather** in Settings opens `t.me/BotFather`. Send `/newbot`,
   give the bot a name and a username that ends in `bot`.
2. BotFather replies with a token. Paste it into Settings and press
   **Connect**. Openbar checks it with Telegram and keeps it in the macOS
   keychain, Windows Credential Manager or the Linux keyring (GNOME Keyring,
   KWallet). It never goes into a settings file.
3. Openbar shows a QR code and a link, `t.me/<your bot>?start=<code>`. Scan
   it, or press **Open in Telegram**, then press **Start** in Telegram; there's
   no code to type. Sending the bot the code works too (**Copy code** copies
   it). The bot answers "Connected to <computer>".
4. **Send a test message** puts a test request with Allow and Deny on the
   phone. Its buttons answer nothing; they only show that taps come back.

The code works for ten minutes and stops after five wrong tries; **Link a
phone** makes a new one. Use one bot per computer: Telegram lets only one
program read a bot's messages at a time.

### What arrives

- A request rings. Without threads it starts with the agent, the project and
  the session's name; in a session's thread it asks in one line ("Can I run
  this?"). Then comes what it wants: the command (up to about 3,500 characters, then "N more
  characters. The full request is on the computer."), the files a change
  touches with up to 40 diff lines, a question with its options, or the plan.
  The buttons are the island's: Deny, Always where the island offers it
  (Claude Code's rules; for Codex, the rest of the turn) and Allow; Keep
  planning and Approve for a plan; the options, Send and Skip for a question.
  Reply to a question's message to give your own answer.
- Without threads, a card per session while you're away. One quiet message a turn, edited
  at most every four seconds with what the island's row says: the phase
  (Working, Running, Needs permission, Needs you, Done…), since when, what it
  runs, its tasks and the last thing it said. **Write to this session** and,
  while a Claude Code turn runs where the island can stop it, **Stop**. When
  you come back to the computer the card says "Paused while you're at the
  computer". When the turn ends, the card makes way for the message about the
  end.
- The end of a turn rings: finished (with the session's last reply),
  stopped on an error, or stopped at a plan's limit. Reply to it to send the
  next prompt.

Once a request is answered its message ends with a short mark ("✓ Allowed",
"✕ Denied", "✓ Ada") and loses its buttons. Answered on the computer, it says
so. If the request changed after its message went out, the old buttons don't
answer the new one.

### Writing to sessions

- Write in a session's thread, reply to any message of a session, or tap
  **Write to this session**; without threads the next messages go there
  until you pick another.
- A plain message with only one session that can take it goes there. With
  several, the bot asks which and keeps your text until you tap one.
- `/sessions` lists what runs, with Write and Stop.
- `/new` starts a session: pick a folder you started sessions in before, then
  the agent, then send the prompt. On the Mac it starts the way the island's
  New session would in that folder, with its last account, model, effort and
  background choice; on Windows and Linux with the agent's defaults.
- `/stop`, written in a session's thread, stops that session's turn, as Escape
  would: Claude Code in a terminal the island can stop. Other agents answer
  that Openbar can't stop them from here.
- `/help` says all this in the chat.

A typed message goes into the session like one typed in the island. A reply
can't reach a session that is waiting on a request (answer that first) or one
in an app the island can't type into.

### A thread per session

Turn on Threaded Mode for your bot in BotFather (open BotFather's app, pick
the bot, Bot Settings), and each session gets its own thread in the chat,
named after its project and session. The thread starts with the session's
figure, in the costume it wears on the island, and then reads like a chat
with the agent:

- What the agent writes comes as its own messages, rendered from Markdown:
  what it says on the way quietly, the reply its turn ends on with a sound.
  Nothing about the tools it runs.
- While it works, the thread shows "typing…".
- A request is one line in the agent's voice ("Can I run this?", "Can I
  make this change?", "Here's my plan.", or the question itself) with what
  it's about and the buttons. Answering a question by writing in the thread
  works too.
- Anything you write in the thread goes to that session, and a 👍 on your
  message says it arrived. A photo, and words sent right after it (within
  four seconds), go together as one message.
- No headers, no card and no hints: the thread's name and figure say whose
  it is.

A command answers in the thread you send it in, and the test message goes to
the main chat. Settings says whether threads are on; turning Threaded Mode on
while Openbar runs takes effect within a minute. With **Show previews** off
or **Don't send code** on, the agent's words don't come, and the end of a
turn just says "Done.". The switch that keeps a card per session up to date
also governs the words during a turn and "typing…": turned off, only the
reply a turn ends on comes.

Without threads everything goes to the one chat, and each session's figure
comes once, before its first message. If you delete or close a session's
thread, the next message about that session starts a new one.

### Pictures

- The pictures the agent names go to the phone: image files any of its
  replies in a turn names, as a path, a `file://` link, a Markdown image
  (`![…](…)`) or a path in angle brackets, and image files a shell command of
  that turn made (Bash, Codex's commands, PowerShell). In a session's thread,
  the pictures a reply names come right after it while the session works.
  The others follow the message about the turn's end, or, when the end of a
  turn isn't one of the events sent, the turn's last words in its thread.
  PNG, JPEG, GIF and WebP, up to four a turn and 10 MB each, none of them
  twice; several come as an album. They need **Show previews** on, as the
  agent's words do. With **Don't send code** on, or from a session on
  another host, no pictures go.
- Claude Code and Codex are told, out of sight, that a message came from the
  phone: the person reads the replies there and can't open links or files on
  the computer, so a picture is best saved as a PNG or JPEG file and named by
  its full path. Claude Code hears it from its prompt hook, Codex (through
  its server) as an extra part of the prompt. The prompt itself shows as you
  wrote it, in the terminal and in the island. Other agents aren't told.
- Send the bot a photo in a session's thread, or as a reply to one of its
  messages, and it goes to that session as an attached picture, with the
  photo's caption as the message. Several photos sent together (up to five)
  go as one message. Agents that read only text (Gemini CLI, Copilot CLI, OpenCode and
  others heard through hooks) get the picture's file path instead. A session
  on another host can't take pictures. Files that aren't photos stay in
  Telegram, and the bot says so.
- `/screen` sends a screenshot of the computer's screen: the main display on
  the Mac, the one under the pointer on Windows and Linux. The Mac leaves
  Openbar's own windows out and Windows the island; on Linux the island can
  show in it. Turn off **Screenshots on request** in Settings to stop it; with
  **Don't send code** on it sends nothing and says why. On the Mac, Openbar
  needs the Screen Recording permission for it; on Wayland, `grim` or
  Spectacle.

An agent's Markdown shows as Telegram formatting: bold, italics, inline
code, code blocks, lists and links.

## Discord

Copy a channel's webhook address in Discord (channel settings › Integrations ›
Webhooks › **Copy Webhook URL**). In Settings, under **Other channels**, press
**Discord** beside **Add a channel**, paste it into **Webhook address** and
press **Save**. Requests and the ends of turns are posted there. Once a
request is answered, its post is edited to say how. It never pings anyone.

Discord only tells you; answer on the computer or in Telegram. **Send a test
message** posts a test message. **Remove** stops it at once and deletes what was kept
for it.

## Safety

- Only the Telegram account that sent the code, in its private chat with the
  bot, is listened to. Anyone else gets no answer, except "That code doesn't
  match" when they send something shaped like a code while a code waits.
- Every button carries a number for this run of Openbar. A tap on a message
  from before a restart does nothing, and taps sent while nothing listened
  (Openbar closed, Telegram switched off) are dropped when listening starts
  again, so they never act later.
- A phone answer goes the island's own way, marked as coming from the phone:
  the session's page lists it under **From your phone**, and Claude Code's
  transcript says "Denied from the phone, through Openbar." for a denial.
- On the island, a command too long to show whole, or holding hidden
  characters, can be allowed only after opening its full view. From the phone
  it can be allowed from the preview the message showed. A command Openbar
  couldn't read in full is never allowed from either.
- Bot tokens and Discord's webhook address live in the system's credential
  store. Settings exports leave the channels out.

## Code

| | Mac | Windows and Linux |
| --- | --- | --- |
| Settings | `UI/Settings/PhoneApprovalsSettings.swift`, `AwayChannelsSettings.swift` | `windows/src/settings/PhoneApprovals.tsx`, `AwayChannels.tsx` |
| Events, gate, Telegram messages, cards | `Services/PhoneApprovals/PhoneApprovalsSupport.swift` | `windows/src-tauri/src/phone/messages.rs` |
| Telegram bridge, commands, cards | `Services/PhoneApprovals/TelegramBridge.swift` | `windows/src-tauri/src/phone/bridge.rs` |
| Discord | `Services/PhoneApprovals/AwayChannels.swift`, `AwayNotifier.swift` | `windows/src-tauri/src/phone/channels.rs`, `notifier.rs` |
| Bot API calls, uploads, downloads | `Services/PhoneApprovals/TelegramAPI.swift` | `windows/src-tauri/src/phone/telegram.rs`, `http.rs` |
| A session's figure for its thread | `NotchClawdSprite` (in `TelegramBridge.swift`) | `windows/src/sessions/phoneFigure.ts` |

Both platforms check their messages, cards and channel payloads against the
same cases, `windows/src-tauri/src/phone/phone_cases.json`.

## Testing without the real services

`OPENBAR_TELEGRAM_API` points the apps at a stand-in Bot API (for example
`http://127.0.0.1:8793`). Development builds also read a stand-in bot's token
from `OPENBAR_TELEGRAM_TEST_TOKEN`, and Discord's webhook address from
`OPENBAR_PHONE_TEST_SECRETS` (JSON keyed by channel, such as
`{"discord":{"url":"http://127.0.0.1:8793/discord"}}`), so a test copy never
touches the keychain. The end-to-end runs used real Claude Code and Codex
against local model stand-ins, never a real account.
