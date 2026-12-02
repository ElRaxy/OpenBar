// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Aider (#314): its command lines, chat history and questions as aider
//! 0.86.2 writes and shows them (copied from a live session), the sessions
//! kept from them and the keys that answer it. As AiderAgentTests.swift.

use super::*;

const STARTED: &str = "\n# aider chat started at 2026-12-02 01:30:37\n\n> Add .aider* to .gitignore (recommended)? (Y)es/(N)o [Yes]: n  \n> Aider v0.86.2  \n> Model: openai/mock-coder with diff edit format  \n> Git repo: .git with 1 files  \n\n";

fn replied() -> String {
    format!(
        "{STARTED}#### slow  \n\nSlow answer finished.\n\n> Tokens: 2.5k sent, 4 received.  \n\n"
    )
}

fn danger() -> String {
    format!(
        "{}#### danger  \n\nI will clean up.\n\n```bash\nrm -rf junk\n```\n\n> Tokens: 2.5k sent, 15 received. Cost: $0.01 message, $0.03 session.  \n> rm -rf junk  \n\n",
        replied()
    )
}

fn ran() -> String {
    format!(
        "{}> Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: y  \n> Running rm -rf junk  \n\n",
        danger()
    )
}

fn lines(list: &[&str]) -> Vec<String> {
    list.iter().map(|l| (*l).to_owned()).collect()
}

fn shell_screen() -> Vec<String> {
    lines(&[
        "diff> danger",
        "",
        "I will clean up.",
        "",
        "Tokens: 2.5k sent, 15 received.",
        "",
        "rm -rf junk",
        "Run shell command? (Y)es/(N)o/(D)on't ask again [Yes]: ",
        "",
    ])
}

fn output_screen() -> Vec<String> {
    lines(&[
        "Running ls -la",
        "-rw-r--r--   1 me  staff     3 Dec  2 01:30 a.txt",
        "Add command output to the chat? (Y)es/(N)o/(D)on't ask again [Yes]:",
    ])
}

fn prompt_screen() -> Vec<String> {
    lines(&["Tokens: 2.5k sent, 4 received.", "──────────", "diff> "])
}

fn args(list: &[&str]) -> Vec<String> {
    lines(list)
}

#[test]
fn finds_aider_by_its_command_line() {
    assert!(is_aider(&args(&[
        "/tmp/venv/bin/python",
        "/tmp/venv/bin/aider",
        "--yes"
    ])));
    assert!(is_aider(&args(&["aider"])));
    assert!(is_aider(&args(&[
        "C:\\Users\\me\\.local\\bin\\aider.exe",
        "--model",
        "x"
    ])));
    assert!(is_aider(&args(&[
        "C:\\Python312\\python.exe",
        "C:\\Users\\me\\.local\\bin\\aider.exe"
    ])));
    assert!(is_aider(&args(&["python3", "-m", "aider"])));
    assert!(is_aider(&args(&[
        "python3.12",
        "-X",
        "utf8",
        "-m",
        "aider"
    ])));
    assert!(!is_aider(&args(&["python3", "-m", "http.server"])));
    assert!(!is_aider(&args(&["python3", "aider_helper.py"])));
    assert!(!is_aider(&args(&["python3", "-c", "import aider"])));
    assert!(!is_aider(&args(&["node", "aider"])));
    assert_eq!(
        split_command_line(
            r#""C:\Program Files\Python\python.exe" "C:\a b\aider.exe" --msg "say \"hi\"" x"#
        ),
        vec![
            r"C:\Program Files\Python\python.exe",
            r"C:\a b\aider.exe",
            "--msg",
            r#"say "hi""#,
            "x"
        ]
    );
    assert_eq!(
        first_of_chains(&[10, 11, 20], &|p| (p == 11).then_some(10)),
        vec![10, 20]
    );
    let running = Running {
        pid: 42,
        cwd: "/w".into(),
        arguments: Vec::new(),
        started: Some(100.0),
        tty: None,
        worker: 42,
    };
    assert_eq!(running.id(), "aider-42-100");
    // uv's launcher sits in the temp folder; the Python it starts in the project.
    let at = |pid: u32, cwd: &str| Running {
        pid,
        cwd: cwd.into(),
        arguments: Vec::new(),
        started: None,
        tty: None,
        worker: pid,
    };
    let parents = |p: u32| match p {
        11 => Some(10),
        12 => Some(11),
        10 => Some(1),
        _ => None,
    };
    let found = chained(
        vec![
            at(10, r"C:\Temp"),
            at(11, r"C:\work"),
            at(12, r"C:\work\app"),
            at(20, "/w"),
        ],
        &parents,
    );
    assert_eq!(found.len(), 2);
    assert_eq!(
        (found[0].pid, found[0].worker, found[0].cwd.as_str()),
        (10, 12, r"C:\work\app")
    );
    assert_eq!((found[1].pid, found[1].worker), (20, 20));
}

#[test]
fn finds_its_history() {
    let home = Path::new("/home/me");
    let exists = |p: &Path| p == Path::new("/work/app/.git");
    let none = |_: &Path| None;
    let env = HashMap::new();
    assert_eq!(
        history_file(
            &args(&["aider"]),
            "/work/app/src",
            &env,
            home,
            &none,
            &exists
        ),
        PathBuf::from("/work/app/.aider.chat.history.md")
    );
    assert_eq!(
        history_file(
            &args(&["aider", "--no-git"]),
            "/work/app/src",
            &env,
            home,
            &none,
            &exists
        ),
        PathBuf::from("/work/app/src/.aider.chat.history.md")
    );
    assert_eq!(
        history_file(
            &args(&["aider", "--chat-history-file=notes/chat.md"]),
            "/work/app",
            &env,
            home,
            &none,
            &exists
        ),
        PathBuf::from("/work/app/notes/chat.md")
    );
    let named = HashMap::from([("AIDER_CHAT_HISTORY_FILE".to_owned(), "/tmp/h.md".to_owned())]);
    assert_eq!(
        history_file(&args(&["aider"]), "/work/app", &named, home, &none, &exists),
        PathBuf::from("/tmp/h.md")
    );
    let config = |p: &Path| {
        (p == Path::new("/home/me/.aider.conf.yml"))
            .then(|| "model: x\nchat-history-file: \"~/aider/h.md\" # mine\n".to_owned())
    };
    assert_eq!(
        history_file(&args(&["aider"]), "/work/app", &env, home, &config, &exists),
        PathBuf::from("/home/me/aider/h.md")
    );
}

#[test]
fn reads_its_history() {
    let first = history(STARTED, None);
    assert_eq!(
        (first.prompts, first.model.as_deref()),
        (0, Some("openai/mock-coder"))
    );
    assert!(first.last_reply.is_none());
    let second = history(&replied(), None);
    assert_eq!(second.prompts, 1);
    assert_eq!(second.last_prompt.as_deref(), Some("slow"));
    assert_eq!(second.last_reply.as_deref(), Some("Slow answer finished."));
    assert_eq!((second.tokens.input, second.tokens.output), (2500, 4));
    let third = history(&danger(), None);
    assert_eq!(third.reply_commands, vec!["rm -rf junk"]);
    assert_eq!(third.cost, Some(0.03));
    assert_eq!(third.notes.last().map(String::as_str), Some("rm -rf junk"));
    let fourth = history(&ran(), None);
    assert_eq!(
        fourth.tools,
        vec![Tool {
            name: "Bash".into(),
            input: "rm -rf junk".into()
        }]
    );
    let two = history("#### one  \n#### two  \n\nok\n", None);
    assert_eq!(
        (two.prompts, two.last_prompt.as_deref()),
        (1, Some("one\ntwo"))
    );
    // Two chats in one file: each process reads its own.
    let older = format!(
        "# aider chat started at 2026-12-01 09:00:00\n\n#### old  \n\nold reply\n\n{}",
        replied()
    );
    let started = header_time("2026-12-02 01:30:36");
    assert_eq!(history(&older, started).prompts, 1);
    let earlier = history(&older, header_time("2026-12-01 09:00:01"));
    assert_eq!(
        (earlier.prompts, earlier.last_reply.as_deref()),
        (1, Some("old reply"))
    );
    let mut out = History::default();
    add_tokens(
        "Tokens: 4.9k sent, 1.2k cache write, 3.4k cache hit, 120 received.",
        &mut out,
    );
    add_tokens("Cost: $0.01 message, $0.04 session.", &mut out);
    assert_eq!(
        (out.tokens.input, out.tokens.output, out.cost),
        (4900, 120, Some(0.04))
    );
    assert_eq!(amount("1.2M"), Some(1_200_000));
    assert_eq!(amount("x"), None);
    let asked = waits_on(&third).unwrap();
    assert_eq!(asked.question, "Run shell command?");
    assert_eq!(asked.subject, vec!["rm -rf junk"]);
    assert_eq!(
        waits_on(&fourth).map(|q| q.question),
        Some("Add command output to the chat?".to_owned())
    );
    assert!(waits_on(&second).is_none() && waits_on(&first).is_none());
}

#[test]
fn reads_its_questions_off_the_screen() {
    let shell = question_on_screen(&shell_screen()).unwrap();
    assert_eq!(shell.question, "Run shell command?");
    assert_eq!(shell.subject, vec!["rm -rf junk"]);
    assert_eq!(
        shell.choices.iter().map(|c| c.key).collect::<String>(),
        "ynd"
    );
    let output = question_on_screen(&output_screen()).unwrap();
    assert_eq!(output.question, "Add command output to the chat?");
    assert!(output.subject.is_empty());
    assert!(question_on_screen(&prompt_screen()).is_none() && at_prompt(&prompt_screen()));
    let answered = lines(&[
        "echo second",
        "Run shell command? (Y)es/(N)o/(S)kip all/(D)on't ask again [Yes]: n",
        "─────────",
        "diff>",
    ]);
    assert!(question_on_screen(&answered).is_none() && at_prompt(&answered));
    assert!(at_prompt(&lines(&["> fix it"])) && !at_prompt(&lines(&["Running ls"])));
    let wrapped = lines(&[
        "",
        "src/long_name.py",
        "Allow edits to file that has not been added to the chat? (Y)e",
        "s/(N)o [Yes]: ",
    ]);
    let wrapped = question_on_screen(&wrapped).unwrap();
    assert_eq!(
        wrapped.question,
        "Allow edits to file that has not been added to the chat?"
    );
    assert_eq!(wrapped.subject, vec!["src/long_name.py"]);
    let group = question_on_screen(&lines(&[
        "",
        "src/a.py",
        "Add file to the chat? (Y)es/(N)o/(A)ll/(S)kip all/(D)on't ask again [Yes]: ",
    ]))
    .unwrap();
    assert_eq!(
        group
            .choices
            .iter()
            .map(|c| c.label.as_str())
            .collect::<Vec<_>>(),
        vec!["Yes", "No", "All", "Skip all", "Don't ask again"]
    );
    let card = Question {
        question: "Run shell command?".into(),
        choices: yes_no(),
        subject: vec!["rm -rf  junk".into()],
    };
    assert!(same(&shell, &card));
    assert!(!same(
        &shell,
        &Question {
            question: "Create new file?".into(),
            ..card.clone()
        }
    ));
    let permission = ask(&shell, "a-1", Some("/w"), 0.0);
    assert_eq!(
        (permission.tool.as_str(), permission.request_id.as_str()),
        ("Bash", "a-1")
    );
    assert!(!permission.asks_questions());
    let other = ask(&group, "a-2", Some("/w"), 0.0);
    assert!(other.asks_questions());
    assert_eq!(
        other.questions[0].question,
        "Add file to the chat?\nsrc/a.py"
    );
}

#[test]
fn answers_by_letter_and_return() {
    let shell = ask(
        &question_on_screen(&shell_screen()).unwrap(),
        "a",
        None,
        0.0,
    );
    assert_eq!(
        keys(&Decision::Allow, &shell),
        Some(vec![Key::Letter('y'), Key::Enter])
    );
    assert_eq!(
        keys(&Decision::Deny, &shell),
        Some(vec![Key::Letter('n'), Key::Enter])
    );
    assert_eq!(keys(&Decision::AllowAlways, &shell), None);
    let group = ask(
        &question_on_screen(&lines(&[
            "",
            "src/a.py",
            "Add file to the chat? (Y)es/(N)o/(A)ll/(S)kip all/(D)on't ask again [Yes]: ",
        ]))
        .unwrap(),
        "b",
        None,
        0.0,
    );
    let text = group.questions[0].question.clone();
    let answer = |a: &str| {
        let mut map = std::collections::BTreeMap::new();
        map.insert(text.clone(), vec![a.to_owned()]);
        keys(&Decision::Answer(map), &group)
    };
    assert_eq!(answer("Skip all"), Some(vec![Key::Letter('s'), Key::Enter]));
    assert_eq!(
        answer("Don't ask again"),
        Some(vec![Key::Letter('d'), Key::Enter])
    );
    assert_eq!(answer("ye"), Some(vec![Key::Letter('y'), Key::Enter]));
    assert_eq!(answer("maybe"), None);
}

#[test]
fn watches_a_session() {
    use std::cell::{Cell, RefCell};
    let mut watcher = Watcher::default();
    let process = Running {
        pid: 4242,
        cwd: "/w/app".into(),
        arguments: args(&["aider"]),
        started: None,
        tty: Some("/dev/pts/1".into()),
        worker: 4242,
    };
    let file = RefCell::new(STARTED.to_owned());
    let size = Cell::new(0u64);
    let input = Cell::new(Input::Reading);
    let command = Cell::new(false);
    let screen = RefCell::new(prompt_screen());
    let reads = Cell::new(0);
    let policy = ContentPolicy { previews: true };
    let mut scan = |watcher: &mut Watcher, now: Time| {
        size.set(size.get() + 1);
        watcher.scan(
            std::slice::from_ref(&process),
            now,
            policy,
            &|_| PathBuf::from("/w/app/.aider.chat.history.md"),
            &|_| Look {
                input: input.get(),
                runs_command: command.get(),
            },
            &|_| true,
            &|_| {
                reads.set(reads.get() + 1);
                Some(screen.borrow().clone())
            },
            &|_| Some((vec![size.get()], file.borrow().clone())),
        )
    };
    let has = |events: &[AgentEvent], f: &dyn Fn(&Kind) -> bool| events.iter().any(|e| f(&e.kind));
    let first = scan(&mut watcher, 0.0);
    assert!(has(&first, &|k| matches!(k, Kind::Started)));
    assert!(has(
        &first,
        &|k| matches!(k, Kind::Model(m) if m == "openai/mock-coder")
    ));
    assert!(!has(&first, &|k| matches!(k, Kind::Stopped { .. })));
    *file.borrow_mut() = replied().replace(
        "Slow answer finished.\n\n> Tokens: 2.5k sent, 4 received.  \n",
        "",
    );
    input.set(Input::Working);
    let working = scan(&mut watcher, 0.0);
    assert!(has(
        &working,
        &|k| matches!(k, Kind::Prompt(Some(p)) if p == "slow")
    ));
    *file.borrow_mut() = replied();
    input.set(Input::Reading);
    let done = scan(&mut watcher, 0.0);
    assert!(has(
        &done,
        &|k| matches!(k, Kind::Stopped { last_text: Some(t), .. } if t == "Slow answer finished.")
    ));
    *file.borrow_mut() = danger();
    input.set(Input::Working);
    scan(&mut watcher, 0.0);
    input.set(Input::Reading);
    *screen.borrow_mut() = shell_screen();
    let asked = scan(&mut watcher, 0.0);
    let card = asked
        .iter()
        .find_map(|e| match &e.kind {
            Kind::Permission(p) => Some(p.clone()),
            _ => None,
        })
        .expect("a card for the command on screen");
    assert_eq!(card.tool, "Bash");
    assert_eq!(
        watcher.asked(&process.id()).map(|a| a.0),
        Some(card.request_id.clone())
    );
    // A question on screen is looked at again a moment later.
    let before = reads.get();
    size.set(size.get() - 1);
    scan(&mut watcher, 0.5);
    assert_eq!(reads.get(), before, "nothing changed: not read again");
    size.set(size.get() - 1);
    scan(&mut watcher, 2.0);
    assert_eq!(reads.get(), before + 1, "a moment later: read again");
    *file.borrow_mut() = ran();
    command.set(true);
    let running = scan(&mut watcher, 3.0);
    assert!(has(
        &running,
        &|k| matches!(k, Kind::PermissionSettled(Some(r)) if *r == card.request_id)
    ));
    assert!(has(
        &running,
        &|k| matches!(k, Kind::ToolStarted(t) if t.name == "Bash")
    ));
    command.set(false);
    *screen.borrow_mut() = output_screen();
    let output = scan(&mut watcher, 4.0);
    assert!(has(
        &output,
        &|k| matches!(k, Kind::Permission(p) if p.asks_questions())
    ));
    *screen.borrow_mut() = prompt_screen();
    *file.borrow_mut() = format!(
        "{}> Add command output to the chat? (Y)es/(N)o/(D)on't ask again [Yes]: n  \n",
        ran()
    );
    let back = scan(&mut watcher, 5.0);
    assert!(has(&back, &|k| matches!(k, Kind::Stopped { .. })));
    let gone = watcher.scan(
        &[],
        6.0,
        policy,
        &|_| PathBuf::new(),
        &|_| Look {
            input: Input::Unknown,
            runs_command: false,
        },
        &|_| false,
        &|_| None,
        &|_| None,
    );
    assert!(has(&gone, &|k| matches!(k, Kind::Ended)) && watcher.is_empty());
}

#[test]
fn reads_only_its_own_chat_and_hides_text_without_previews() {
    let shared_file = format!(
        "{}\n# aider chat started at 2026-12-02 02:03:16\n\n",
        replied()
    );
    let older = Running {
        pid: 1,
        cwd: "/w".into(),
        arguments: Vec::new(),
        started: header_time("2026-12-02 01:30:36"),
        tty: Some("/dev/pts/2".into()),
        worker: 1,
    };
    let newer = Running {
        pid: 2,
        started: header_time("2026-12-02 02:03:16"),
        tty: Some("/dev/pts/3".into()),
        worker: 2,
        ..older.clone()
    };
    let mut watcher = Watcher::default();
    let scan = |watcher: &mut Watcher, text: &str, stamp: u64, previews: bool| {
        watcher.scan(
            &[older.clone(), newer.clone()],
            0.0,
            ContentPolicy { previews },
            &|_| PathBuf::from("/w/h.md"),
            &|_| Look {
                input: Input::Reading,
                runs_command: false,
            },
            &|_| true,
            &|_| Some(prompt_screen()),
            &|_| Some((vec![stamp], text.to_owned())),
        )
    };
    scan(&mut watcher, &shared_file, 1, false);
    let events = scan(
        &mut watcher,
        &format!("{shared_file}#### only the newer one  \n\nok\n"),
        2,
        false,
    );
    assert!(
        events
            .iter()
            .any(|e| e.pid == 2 && matches!(e.kind, Kind::Prompt(None)))
    );
    assert!(
        !events
            .iter()
            .any(|e| e.pid == 1 && matches!(e.kind, Kind::Prompt(_)))
    );
}

#[test]
fn reads_screens_where_it_types() {
    use crate::hosts::Host;
    assert_eq!(
        reads_screen(&Host::Wezterm {
            gui_pid: 1,
            pane: 2,
            socket: "s".into()
        }),
        cfg!(any(windows, target_os = "linux"))
    );
    assert!(!reads_screen(&Host::Unknown));
    assert_eq!(reads_screen(&Host::Conhost), cfg!(windows));
    assert_eq!(
        reads_screen(&Host::Tmux {
            socket: "s".into(),
            pane: "%1".into()
        }),
        cfg!(target_os = "linux")
    );
}
