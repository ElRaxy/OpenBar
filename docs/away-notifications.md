# Notifications away from the computer (#214)

Step away and a session that needs you just waits until you come back. This
feature sends it to your phone instead. Telegram gets everything: each request
with the island's buttons, a live card per session, and the chance to write
to a session or start a new one. ntfy can allow and deny. Bark, Slack, Discord
and a webhook of your own only tell you.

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
- **Other channels**: ntfy, Bark, Slack, Discord and a webhook, one of each.

The island's quiet hours and muted folders apply to all of them. A muted or
hidden folder sends nothing. In quiet hours a message arrives without a sound
where the channel allows it (Telegram, ntfy, Bark, Discord). Slack has no
silent message, so it gets nothing then, and the webhook gets `"quiet": true`.
A permission ask still rings when the island lets asks through quiet hours.

Each channel picks what it hears of: **needs permission**, **asks a
question**, **finishes a turn**, **stops on an error**, **hits a plan limit**.
Telegram starts with all five. A channel you add starts with the first two.

**Don't send code** is per channel. With it on, a message holds only the
agent, the project, the session's name and the kind of request ("wants to run
a command"). Allow and Deny still work.

## Telegram

### Setting it up

1. **Open BotFather** in Settings opens `t.me/BotFather`. Send `/newbot`,
   give the bot a name and a username that ends in `bot`.
2. BotFather replies with a token. Paste it into Settings and press
   **Connect**. Openbar checks it with Telegram and keeps it in the macOS
   keychain, Windows Credential Manager or the Linux keyring (GNOME Keyring,
   KWallet). It never goes into a settings file.
3. Openbar shows a QR code and a link, `t.me/<your bot>?start=<code>`. Scan
   it or click it, then press **Start** in Telegram; there's no code to type.
   The bot answers "Connected to <computer>".
4. **Send a test message** puts a test request with Allow and Deny on the
   phone. Its buttons answer nothing; they only show that taps come back.

The code works for ten minutes and stops after five wrong tries. Use one bot
per computer: Telegram lets only one program read a bot's messages at a time.

### What arrives

- A request rings, with the agent, the project, the session's name and
  what it wants: the command (up to about 3,500 characters, then "N more
  characters. The full request is on the computer."), the files a change
  touches with up to 40 diff lines, a question with its options, or the plan.
  The buttons are the island's: Deny, Always where the island offers it
  (Claude Code's rules; for Codex, the rest of the turn) and Allow; Keep
  planning and Approve for a plan; the options, Send and Skip for a question.
  Reply to a question's message to give your own answer.
- A card per session, while you're away. One quiet message a turn, edited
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

Once a request is answered its message ends with how and when ("Allowed from
your phone · 21:37") and loses its buttons. Answered on the computer, it says
so. If the request changed after its message went out, the old buttons don't
answer the new one.

### Writing to sessions

- Reply to any message of a session, or tap **Write to this session**; the
  next messages go there until you pick another.
- A plain message with only one session that can take it goes there. With
  several, the bot asks which and keeps your text until you tap one.
- `/sessions` lists what runs, with Write and Stop.
- `/new` starts a session: pick a folder you started sessions in before, then
  the agent, then send the prompt. On the Mac it starts the way the island's
  New session would in that folder, with its last account, model, effort and
  background choice; on Windows and Linux with the agent's defaults.
- `/help` says all this in the chat.

A typed message goes into the session like one typed in the island. A reply
can't reach a session that is waiting on a request (answer that first) or one
in an app the island can't type into.

## ntfy

ntfy is free and needs no account. **Add a channel › ntfy** suggests a long
random topic (a topic is only as private as its name), and takes a server and
an access token if you run your own. **Connect phone** shows a QR code
(`ntfy://<server>/<topic>`) to scan in the ntfy app, and the topic to type by
hand.

A request arrives with **Allow** and **Deny**. They publish `<id>:allow` or
`<id>:deny` to `<topic>-answers`, which Openbar listens to. An answer is taken
only for a request that is still waiting, by the 128-bit one-time id its own
notification carried, and only while the request says what it said then. An
old, guessed or repeated answer does nothing. Questions arrive without
buttons; answer them on the computer or in Telegram.

## Bark, Slack, Discord, webhook

- **Bark** (iPhone, mirrored to Apple Watch): the device key from the Bark
  app, and a server if you run your own. Requests are time-sensitive, the rest
  active, quiet hours passive.
- **Slack**: an incoming webhook address.
- **Discord**: a channel's webhook address (channel settings › Integrations ›
  Webhooks). Once a request is answered, its post is edited to say how. It
  never pings anyone.
- **Webhook**: any address of yours gets JSON, described in
  [away-webhook.md](away-webhook.md).

These only tell you. Every channel has **Send test**. **Remove** stops it at
once and deletes what was kept for it.

## Safety

- Only the Telegram account that sent the code, in its private chat with the
  bot, is listened to. Anyone else gets no answer at all.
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
- Tokens, keys and webhook addresses live in the system's credential store.
  Settings exports leave the channels out.

## Code

| | Mac | Windows and Linux |
| --- | --- | --- |
| Settings | `UI/Settings/PhoneApprovalsSettings.swift`, `AwayChannelsSettings.swift` | `windows/src/settings/PhoneApprovals.tsx`, `AwayChannels.tsx` |
| Events, gate, Telegram messages, cards | `Services/PhoneApprovals/PhoneApprovalsSupport.swift` | `windows/src-tauri/src/phone/messages.rs` |
| Telegram bridge, commands, cards | `Services/PhoneApprovals/TelegramBridge.swift` | `windows/src-tauri/src/phone/bridge.rs` |
| Other channels | `Services/PhoneApprovals/AwayChannels.swift`, `AwayNotifier.swift` | `windows/src-tauri/src/phone/channels.rs`, `notifier.rs` |

Both platforms check their messages, cards and channel payloads against the
same cases, `windows/src-tauri/src/phone/phone_cases.json`.

## Testing without the real services

`OPENBAR_TELEGRAM_API` points the apps at a stand-in Bot API (for example
`http://127.0.0.1:8793`). Development builds also read a stand-in bot's token
from `OPENBAR_TELEGRAM_TEST_TOKEN`, and the other channels from
`OPENBAR_PHONE_TEST_SECRETS` (JSON keyed by channel, such as
`{"ntfy":{"topic":"…","server":"http://127.0.0.1:8793"}}`), so a test copy
never touches the keychain. ntfy, Bark, Slack, Discord and the webhook take
any server address, so they point at a stand-in the same way. The end-to-end
runs used real Claude Code and Codex against local model stand-ins, never a
real account.
