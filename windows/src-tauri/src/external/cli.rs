// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! `openbar notify`, `openbar ask`, `openbar mcp` (#410): the app's own
//! executable as a command line tool, the same as the Mac's `openbar`.

use std::io::Write;
use std::path::{Path, PathBuf};

use serde_json::{Value, json};

use super::client::{self, Outcome};
use super::protocol::{self, Hook};

pub const USAGE: &str = "\
Usage:
  openbar notify TEXT [--title TITLE] [--source NAME] [--project DIR] [--level info|success|error] [--json]
  openbar ask TEXT [--options A,B,…] [--timeout SECONDS] [--default OPTION]
                   [--title TITLE] [--source NAME] [--project DIR] [--json]
  openbar mcp

Puts a notice or a question in the Openbar island. ask prints the answer.
Exit codes: 0 done or yes, 1 no or dismissed, 2 no island, 3 timed out,
4 hidden folder, 5 refused, 64 wrong arguments.
More: https://github.com/wrr-studio/OpenBar/blob/main/docs/island-protocol.md
";

pub const EXIT_OK: i32 = 0;
pub const EXIT_NO: i32 = 1;
pub const EXIT_NO_ISLAND: i32 = 2;
pub const EXIT_TIMEOUT: i32 = 3;
pub const EXIT_HIDDEN: i32 = 4;
pub const EXIT_REFUSED: i32 = 5;
pub const EXIT_USAGE: i32 = 64;

/// Whether the arguments ask for the command line tool, not the app.
pub fn is_cli(first: Option<&str>) -> bool {
    matches!(
        first,
        Some(
            "notify"
                | "ask"
                | "mcp"
                | "help"
                | "--help"
                | "-h"
                | "--version"
                | "-V"
                | "version"
                | "--cli"
        )
    )
}

/// Whether this executable is the Windows installer's `bin\openbar.exe`: a
/// copy of Openbar.exe marked as a console program, so a terminal waits for
/// it and nothing goes through cmd.exe's parsing of a batch file's
/// arguments. That copy is only ever the command line tool, whatever its
/// arguments; the app itself is `Openbar.exe`.
pub fn named_as_command(executable: &Path) -> bool {
    // Split by hand, so a Windows path reads the same in tests on any system.
    let text = executable.to_string_lossy();
    let mut parts = text.rsplit(['/', '\\']);
    let name = parts.next().unwrap_or("");
    let folder = parts.next().unwrap_or("");
    name.eq_ignore_ascii_case("openbar.exe") && folder.eq_ignore_ascii_case("bin")
}

/// `named_as_command` for the running executable.
pub fn invoked_as_command() -> bool {
    cfg!(windows)
        && std::env::current_exe()
            .map(|p| named_as_command(&p))
            .unwrap_or(false)
}

#[derive(Clone, Debug, PartialEq)]
pub struct Options {
    pub text: String,
    pub title: Option<String>,
    pub source: Option<String>,
    pub project: Option<String>,
    pub level: Option<String>,
    /// None: a yes/no question.
    pub options: Option<Vec<String>>,
    pub timeout: u64,
    pub default: Option<String>,
    pub json: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    Help,
    Version,
    Mcp,
    Notify(Options),
    Ask(Options),
}

/// `~`, `~/…` and relative paths made absolute.
pub fn resolve_project(path: &str, cwd: &Path, home: Option<&Path>) -> String {
    let expanded: PathBuf = if path == "~" {
        home.map(Path::to_path_buf)
            .unwrap_or_else(|| PathBuf::from(path))
    } else if let Some(rest) = path.strip_prefix("~/").or_else(|| path.strip_prefix("~\\")) {
        home.map(|h| h.join(rest))
            .unwrap_or_else(|| PathBuf::from(path))
    } else {
        let p = PathBuf::from(path);
        if p.is_absolute() || protocol::is_absolute(path) {
            p
        } else {
            cwd.join(p)
        }
    };
    let full = std::fs::canonicalize(&expanded).unwrap_or(expanded);
    let text = full.to_string_lossy().into_owned();
    // Windows' long-path prefix from canonicalize.
    text.strip_prefix(r"\\?\UNC\")
        .map(|rest| format!(r"\\{rest}"))
        .or_else(|| text.strip_prefix(r"\\?\").map(str::to_owned))
        .unwrap_or(text)
}

/// Reads the arguments after the program's name.
pub fn parse(args: &[String], cwd: &Path, home: Option<&Path>) -> Result<Command, String> {
    let Some(first) = args.first() else {
        return Ok(Command::Help);
    };
    let hook = match first.as_str() {
        "help" | "--help" | "-h" => return Ok(Command::Help),
        "--version" | "-V" | "version" => return Ok(Command::Version),
        "mcp" => {
            return match args.get(1) {
                None => Ok(Command::Mcp),
                Some(extra) => Err(format!("mcp takes no arguments (got {extra})")),
            };
        }
        "notify" => Hook::Notify,
        "ask" => Hook::Ask,
        other => return Err(format!("unknown command: {other}")),
    };
    let mut words: Vec<String> = Vec::new();
    let mut o = Options {
        text: String::new(),
        title: None,
        source: None,
        project: None,
        level: None,
        options: None,
        timeout: protocol::DEFAULT_TIMEOUT,
        default: None,
        json: false,
    };
    let mut rest = args[1..].iter();
    let mut ended = false;
    while let Some(arg) = rest.next() {
        if ended || !arg.starts_with("--") || arg == "--" {
            if arg == "--" && !ended {
                ended = true;
            } else {
                words.push(arg.clone());
            }
            continue;
        }
        let (name, inline) = match arg.split_once('=') {
            Some((name, value)) => (name, Some(value.to_owned())),
            None => (arg.as_str(), None),
        };
        if name == "--help" {
            return Ok(Command::Help);
        }
        if name == "--json" {
            if inline.is_some() {
                return Err("--json takes no value".into());
            }
            o.json = true;
            continue;
        }
        let allowed = match hook {
            Hook::Notify => ["--title", "--source", "--project", "--level"].contains(&name),
            Hook::Ask => [
                "--title",
                "--source",
                "--project",
                "--options",
                "--timeout",
                "--default",
            ]
            .contains(&name),
        };
        if !allowed {
            return Err(format!("unknown option for {first}: {name}"));
        }
        let value = match inline {
            Some(value) => value,
            None => rest
                .next()
                .cloned()
                .ok_or_else(|| format!("{name} needs a value"))?,
        };
        match name {
            "--title" => o.title = Some(value),
            "--source" => o.source = Some(value),
            "--project" => {
                if value.trim().is_empty() {
                    return Err("--project needs a folder".into());
                }
                o.project = Some(resolve_project(value.trim(), cwd, home))
            }
            "--level" => {
                if protocol::Level::parse(&value).is_none() {
                    return Err("--level must be info, success or error".into());
                }
                o.level = Some(value)
            }
            "--options" => {
                let list: Vec<String> = value.split(',').map(|s| s.trim().to_owned()).collect();
                if list.iter().any(String::is_empty)
                    || list.is_empty()
                    || list.len() > protocol::MAX_OPTIONS
                {
                    return Err(format!(
                        "--options takes 1 to {} choices, separated by commas",
                        protocol::MAX_OPTIONS
                    ));
                }
                for (i, a) in list.iter().enumerate() {
                    if list[..i]
                        .iter()
                        .any(|b| b.to_lowercase() == a.to_lowercase())
                    {
                        return Err(format!("--options names {a} twice"));
                    }
                }
                o.options = Some(list)
            }
            "--timeout" => {
                o.timeout = value
                    .trim()
                    .parse::<u64>()
                    .ok()
                    .filter(|t| (1..=protocol::MAX_TIMEOUT).contains(t))
                    .ok_or_else(|| {
                        format!("--timeout takes 1 to {} seconds", protocol::MAX_TIMEOUT)
                    })?;
            }
            "--default" => o.default = Some(value),
            _ => unreachable!(),
        }
    }
    o.text = words.join(" ");
    if o.text.trim().is_empty() {
        return Err(format!("{first} needs a TEXT"));
    }
    if let Some(default) = &o.default {
        let choices = o
            .options
            .clone()
            .unwrap_or_else(|| vec!["yes".into(), "no".into()]);
        match choices
            .iter()
            .find(|c| c.eq_ignore_ascii_case(default.trim()))
        {
            Some(choice) => o.default = Some(choice.clone()),
            None => return Err(format!("--default must be one of: {}", choices.join(", "))),
        }
    }
    Ok(match hook {
        Hook::Notify => Command::Notify(o),
        Hook::Ask => Command::Ask(o),
    })
}

/// The event a command sends.
pub fn event(hook: Hook, o: &Options, source: &str) -> Value {
    let mut event = json!({ "source": source, "text": o.text });
    if let Some(title) = &o.title {
        event["title"] = json!(title);
    }
    if let Some(project) = &o.project {
        event["project"] = json!(project);
    }
    match hook {
        Hook::Notify => {
            if let Some(level) = &o.level {
                event["level"] = json!(level);
            }
        }
        Hook::Ask => {
            if let Some(options) = &o.options {
                event["options"] = json!(options);
            }
            event["timeout"] = json!(o.timeout);
        }
    }
    event
}

/// What a command prints and its exit code.
#[derive(Clone, Debug, PartialEq)]
pub struct Output {
    pub stdout: Option<String>,
    pub stderr: Option<String>,
    pub code: i32,
}

fn refused(value: &Value) -> String {
    let reason = value
        .get("reason")
        .and_then(Value::as_str)
        .unwrap_or("refused");
    match reason {
        "rate-limited" => {
            return "openbar: too many requests in the last minute".into();
        }
        "busy" => return "openbar: too many questions are already waiting".into(),
        _ => {}
    }
    match value.get("detail").and_then(Value::as_str) {
        Some(detail) => format!("openbar: the island refused it ({reason}: {detail})"),
        None => format!("openbar: the island refused it ({reason})"),
    }
}

const NO_ISLAND: &str = "openbar: no island is running (open Openbar with Sessions on)";

/// The notify's outcome as output and an exit code.
pub fn notify_result(outcome: &Outcome, json_mode: bool) -> Output {
    let print = |v: &Value| json_mode.then(|| v.to_string());
    match outcome {
        Outcome::Reply(v) if v.get("ok").and_then(Value::as_bool) == Some(true) => Output {
            stdout: print(v),
            stderr: None,
            code: EXIT_OK,
        },
        Outcome::Reply(v) => Output {
            stdout: print(v),
            stderr: Some(refused(v)),
            code: EXIT_REFUSED,
        },
        Outcome::NoIsland | Outcome::TimedOut => Output {
            stdout: print(&json!({"ok": false, "reason": "no-island"})),
            stderr: Some(NO_ISLAND.into()),
            code: EXIT_NO_ISLAND,
        },
    }
}

/// Whether the choices are Yes and No, in any case and order: then "no"
/// exits 1, so `if openbar ask …` never goes ahead on a No (#410).
pub fn is_yes_no(options: Option<&[String]>) -> bool {
    options.is_none_or(|o| {
        o.len() == 2
            && o.iter().any(|c| c.eq_ignore_ascii_case("yes"))
            && o.iter().any(|c| c.eq_ignore_ascii_case("no"))
    })
}

/// The ask's outcome as output and an exit code. `yes_no`: see `is_yes_no`.
pub fn ask_result(
    outcome: &Outcome,
    yes_no: bool,
    default: Option<&str>,
    json_mode: bool,
) -> Output {
    let chosen = |answer: &str, value: Value| Output {
        stdout: Some(if json_mode {
            value.to_string()
        } else {
            answer.to_owned()
        }),
        stderr: None,
        code: if yes_no && answer.eq_ignore_ascii_case("no") {
            EXIT_NO
        } else {
            EXIT_OK
        },
    };
    let timed_out = || match default {
        Some(d) => chosen(
            d,
            json!({"answer": d, "reason": "timeout", "default": true}),
        ),
        None => Output {
            stdout: json_mode.then(|| json!({"answer": null, "reason": "timeout"}).to_string()),
            stderr: Some("openbar: no answer in time".into()),
            code: EXIT_TIMEOUT,
        },
    };
    match outcome {
        Outcome::Reply(v) => {
            if let Some(answer) = v.get("answer").and_then(Value::as_str) {
                return chosen(answer, v.clone());
            }
            let print = json_mode.then(|| v.to_string());
            match v.get("reason").and_then(Value::as_str) {
                Some("timeout") => timed_out(),
                Some("dismissed") => Output {
                    stdout: print,
                    stderr: None,
                    code: EXIT_NO,
                },
                Some("hidden") => Output {
                    stdout: print,
                    stderr: Some(
                        "openbar: the island hides this project's folder, so it won't ask".into(),
                    ),
                    code: EXIT_HIDDEN,
                },
                _ => Output {
                    stdout: print,
                    stderr: Some(refused(v)),
                    code: EXIT_REFUSED,
                },
            }
        }
        Outcome::TimedOut => timed_out(),
        Outcome::NoIsland => Output {
            stdout: json_mode.then(|| json!({"answer": null, "reason": "no-island"}).to_string()),
            stderr: Some(NO_ISLAND.into()),
            code: EXIT_NO_ISLAND,
        },
    }
}

/// `--source`, else `--title`, as the island would read them; None when both
/// are missing or blank, so the script's name stands in rather than the
/// island refusing an empty source.
pub fn named_source(o: &Options) -> Option<String> {
    [o.source.as_deref(), o.title.as_deref()]
        .into_iter()
        .flatten()
        .map(|s| protocol::clean(s, protocol::SOURCE_LIMIT, false))
        .find(|s| !s.is_empty())
}

/// Who is talking, when `--source` and `--title` don't say: the script or
/// program that ran `openbar`, walking past the shim and wrappers. `chain`
/// is the parents, nearest first, as (name, command line).
pub fn source_from(chain: &[(String, String)]) -> String {
    const SHELLS: &[&str] = &[
        "sh",
        "bash",
        "zsh",
        "fish",
        "dash",
        "ksh",
        "tcsh",
        "csh",
        "nu",
        "cmd",
        "powershell",
        "pwsh",
    ];
    const INTERPRETERS: &[&str] = &[
        "python", "python3", "node", "ruby", "perl", "php", "deno", "bun", "lua",
    ];
    const PASS: &[&str] = &[
        "env", "nohup", "timeout", "time", "xargs", "sudo", "doas", "stdbuf", "nice",
    ];
    for (name, command_line) in chain {
        let base = name
            .rsplit(['/', '\\'])
            .next()
            .unwrap_or(name)
            .to_lowercase();
        let base = base.strip_suffix(".exe").unwrap_or(&base).to_owned();
        let words = split_words(command_line);
        // Wrappers pass the call on.
        if PASS.contains(&base.as_str()) {
            continue;
        }
        let shell = SHELLS.contains(&base.as_str());
        if shell || INTERPRETERS.contains(&base.as_str()) {
            // Code given on the command line (`bash -c "…"`, `python -c`, `pwsh -Command`) names no script.
            let inline = words.iter().skip(1).any(|w| {
                let w = w.to_lowercase();
                w == "-c"
                    // `bash -lc`, `sh -ec`: flags run together, -c among them.
                    || (shell
                        && w.len() <= 6
                        && w.starts_with('-')
                        && !w.starts_with("--")
                        && w[1..].chars().all(|c| c.is_ascii_alphabetic())
                        && w.contains('c'))
                    || w == "-command"
                    || w == "-e"
                    || w == "--eval"
                    || (base != "cmd" && w == "/c")
            });
            if inline {
                return if shell { "Terminal".into() } else { base };
            }
            let mut after_module = false;
            let script = words.iter().skip(1).find(|w| {
                // `python -m module`: the module is no script.
                if std::mem::replace(&mut after_module, *w == "-m") {
                    return false;
                }
                !w.starts_with('-')
                    && !(base == "cmd" && w.starts_with('/'))
                    && (w.contains('.') || w.contains('/') || w.contains('\\'))
            });
            if let Some(script) = script {
                let file = script.rsplit(['/', '\\']).next().unwrap_or(script);
                if !file.is_empty() {
                    return file.to_owned();
                }
            }
            return if shell { "Terminal".into() } else { base };
        }
        if !base.is_empty() {
            return base;
        }
    }
    "Terminal".into()
}

/// A command line in words, quotes taken off.
fn split_words(line: &str) -> Vec<String> {
    let mut words = Vec::new();
    let mut word = String::new();
    let mut quote: Option<char> = None;
    let mut any = false;
    for c in line.chars() {
        match quote {
            Some(q) if c == q => quote = None,
            Some(_) => word.push(c),
            None if c == '"' || c == '\'' => {
                quote = Some(c);
                any = true;
            }
            None if c.is_whitespace() || c == '\0' => {
                if !word.is_empty() || any {
                    words.push(std::mem::take(&mut word));
                }
                any = false;
            }
            None => word.push(c),
        }
    }
    if !word.is_empty() || any {
        words.push(word);
    }
    words
}

fn parents() -> Vec<(String, String)> {
    let me = std::process::id();
    let Some(chain) = crate::hosts::process::ancestors(me) else {
        return Vec::new();
    };
    chain
        .into_iter()
        .filter(|e| e.pid != me)
        .take(6)
        .map(|e| {
            let line = crate::hosts::process::metadata(e.pid)
                .map(|m| m.command_line)
                .unwrap_or_default();
            (e.name, line)
        })
        .collect()
}

pub(crate) fn home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
}

fn emit(result: &Output) -> ! {
    if let Some(out) = &result.stdout {
        let mut stdout = std::io::stdout().lock();
        let _ = writeln!(stdout, "{out}");
        let _ = stdout.flush();
    }
    if let Some(err) = &result.stderr {
        let mut stderr = std::io::stderr().lock();
        let _ = writeln!(stderr, "{err}");
        let _ = stderr.flush();
    }
    std::process::exit(result.code)
}

/// Runs the command in `args` (after the program's name) and exits.
pub fn main(mut args: Vec<String>) -> ! {
    #[cfg(windows)]
    console::attach();
    // `/usr/bin/openbar` runs `Openbar --cli …`, so a typo or no arguments
    // gets the usage, never the app.
    if args.first().map(String::as_str) == Some("--cli") {
        args.remove(0);
    }
    let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let command = match parse(&args, &cwd, home().as_deref()) {
        Ok(command) => command,
        Err(message) => emit(&Output {
            stdout: None,
            stderr: Some(format!("openbar: {message}\n\n{}", USAGE.trim_end())),
            code: EXIT_USAGE,
        }),
    };
    match command {
        Command::Help => emit(&Output {
            stdout: Some(USAGE.trim_end().into()),
            stderr: None,
            code: EXIT_OK,
        }),
        Command::Version => emit(&Output {
            stdout: Some(format!("openbar {}", protocol::app_version())),
            stderr: None,
            code: EXIT_OK,
        }),
        Command::Mcp => {
            let cwd = std::env::current_dir()
                .ok()
                .map(|p| p.to_string_lossy().into_owned());
            super::mcp::serve_stdio(cwd);
            std::process::exit(0)
        }
        Command::Notify(o) => {
            let source = named_source(&o).unwrap_or_else(|| source_from(&parents()));
            let request = client::message(Hook::Notify, event(Hook::Notify, &o, &source));
            let outcome = client::exchange(&client::endpoint(), &request, client::NOTIFY_WAIT);
            emit(&notify_result(&outcome, o.json))
        }
        Command::Ask(o) => {
            let source = named_source(&o).unwrap_or_else(|| source_from(&parents()));
            let request = client::message(Hook::Ask, event(Hook::Ask, &o, &source));
            let outcome =
                client::exchange(&client::endpoint(), &request, client::ask_wait(o.timeout));
            emit(&ask_result(
                &outcome,
                is_yes_no(o.options.as_deref()),
                o.default.as_deref(),
                o.json,
            ))
        }
    }
}

/// The app is a windowed program, so a terminal running it gets no output
/// unless it joins that terminal's console; output sent to a pipe or a file
/// (an MCP client, `> out.txt`) already has its handles and keeps them.
#[cfg(windows)]
mod console {
    use windows::Win32::Foundation::{GENERIC_READ, GENERIC_WRITE, HANDLE};
    use windows::Win32::Storage::FileSystem::{
        CreateFileW, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
    };
    use windows::Win32::System::Console::{
        ATTACH_PARENT_PROCESS, AttachConsole, GetStdHandle, STD_ERROR_HANDLE, STD_HANDLE,
        STD_OUTPUT_HANDLE, SetStdHandle,
    };
    use windows::core::w;

    fn missing(which: STD_HANDLE) -> bool {
        unsafe {
            GetStdHandle(which)
                .map(|h| h.is_invalid() || h.0.is_null())
                .unwrap_or(true)
        }
    }

    pub fn attach() {
        let out = missing(STD_OUTPUT_HANDLE);
        let err = missing(STD_ERROR_HANDLE);
        if !out && !err {
            return;
        }
        unsafe {
            if AttachConsole(ATTACH_PARENT_PROCESS).is_err() {
                return;
            }
            let Ok(console): windows::core::Result<HANDLE> = CreateFileW(
                w!("CONOUT$"),
                (GENERIC_READ | GENERIC_WRITE).0,
                FILE_SHARE_READ | FILE_SHARE_WRITE,
                None,
                OPEN_EXISTING,
                FILE_ATTRIBUTE_NORMAL,
                None,
            ) else {
                return;
            };
            if out {
                let _ = SetStdHandle(STD_OUTPUT_HANDLE, console);
            }
            if err {
                let _ = SetStdHandle(STD_ERROR_HANDLE, console);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    fn run(list: &[&str]) -> Result<Command, String> {
        parse(
            &args(list),
            Path::new("/work/here"),
            Some(Path::new("/home/me")),
        )
    }

    #[test]
    fn a_blank_source_or_title_leaves_the_name_to_the_script() {
        let cwd = Path::new("/w");
        let Ok(Command::Notify(o)) = parse(
            &[
                "notify".into(),
                "hi".into(),
                "--title".into(),
                "   ".into(),
                "--source".into(),
                "".into(),
            ],
            cwd,
            None,
        ) else {
            panic!("parses");
        };
        assert_eq!(named_source(&o), None);
        let Ok(Command::Notify(o)) = parse(
            &[
                "notify".into(),
                "hi".into(),
                "--title".into(),
                " CI ".into(),
            ],
            cwd,
            None,
        ) else {
            panic!("parses");
        };
        assert_eq!(named_source(&o).as_deref(), Some("CI"));
    }

    #[test]
    fn flags_run_together_still_mean_a_line_of_code() {
        let chain = |line: &str| vec![("bash".to_owned(), line.to_owned())];
        assert_eq!(
            source_from(&chain("bash -lc 'openbar notify x; true'")),
            "Terminal"
        );
        assert_eq!(source_from(&chain("sh -ec 'openbar notify x'")), "Terminal");
        assert_eq!(source_from(&chain("bash ./deploy.sh")), "deploy.sh");
        assert_eq!(source_from(&chain("bash -l ./deploy.sh")), "deploy.sh");
    }

    #[test]
    fn a_no_exits_one_whenever_the_choices_are_yes_and_no() {
        let v = |o: &[&str]| o.iter().map(|s| (*s).to_owned()).collect::<Vec<_>>();
        assert!(is_yes_no(None));
        assert!(is_yes_no(Some(&v(&["yes", "no"]))));
        assert!(is_yes_no(Some(&v(&["No", "Yes"]))));
        assert!(!is_yes_no(Some(&v(&["yes", "no", "later"]))));
        assert!(!is_yes_no(Some(&v(&["a", "no"]))));
        let no = Outcome::Reply(json!({"answer": "No"}));
        assert_eq!(ask_result(&no, true, None, false).code, EXIT_NO);
        assert_eq!(ask_result(&no, false, None, false).code, EXIT_OK);
    }

    #[test]
    fn only_the_console_copy_counts_as_the_command() {
        assert!(named_as_command(Path::new(
            r"C:\Users\me\AppData\Local\Openbar\bin\openbar.exe"
        )));
        assert!(!named_as_command(Path::new(
            r"C:\Users\me\AppData\Local\Openbar\Openbar.exe"
        )));
        assert!(!named_as_command(Path::new("/usr/bin/Openbar")));
        assert!(!named_as_command(Path::new("/usr/bin/openbar")));
        assert!(named_as_command(Path::new(r"C:\Openbar\BIN\OPENBAR.EXE")));
        assert!(!named_as_command(Path::new(r"C:\Openbar\openbar.exe")));
    }

    #[test]
    fn notify_and_ask_read_their_options_anywhere() {
        let Ok(Command::Notify(o)) = run(&[
            "notify",
            "--title",
            "CI",
            "Deploy",
            "done",
            "--level=success",
            "--json",
        ]) else {
            panic!()
        };
        assert_eq!(o.text, "Deploy done");
        assert_eq!(o.title.as_deref(), Some("CI"));
        assert_eq!(o.level.as_deref(), Some("success"));
        assert!(o.json);
        let Ok(Command::Ask(o)) = run(&[
            "ask",
            "Where?",
            "--options",
            "staging, production",
            "--timeout=9",
            "--default",
            "STAGING",
        ]) else {
            panic!()
        };
        assert_eq!(o.options, Some(vec!["staging".into(), "production".into()]));
        assert_eq!(o.timeout, 9);
        assert_eq!(
            o.default.as_deref(),
            Some("staging"),
            "the default takes the option's spelling"
        );
        let Ok(Command::Ask(o)) = run(&["ask", "--", "--not-an-option"]) else {
            panic!()
        };
        assert_eq!(o.text, "--not-an-option");
        assert_eq!(o.timeout, protocol::DEFAULT_TIMEOUT);
        assert_eq!(run(&[]), Ok(Command::Help));
        assert_eq!(run(&["--version"]), Ok(Command::Version));
        assert_eq!(run(&["mcp"]), Ok(Command::Mcp));
        assert_eq!(run(&["ask", "x", "--help"]), Ok(Command::Help));
    }

    #[test]
    fn wrong_arguments_are_usage_errors() {
        for bad in [
            &["notify"][..],
            &["notify", "  "],
            &["notify", "t", "--options", "a,b"],
            &["notify", "t", "--level", "loud"],
            &["notify", "t", "--title"],
            &["notify", "t", "--json=1"],
            &["ask", "t", "--timeout", "0"],
            &["ask", "t", "--timeout", "86401"],
            &["ask", "t", "--timeout", "soon"],
            &["ask", "t", "--options", "a,,b"],
            &["ask", "t", "--options", "a,A"],
            &["ask", "t", "--options", "a,b,c,d,e,f,g"],
            &["ask", "t", "--default", "maybe"],
            &["ask", "t", "--options", "a,b", "--default", "yes"],
            &["ask", "t", "--level", "info"],
            &["shout", "t"],
            &["mcp", "extra"],
            &["notify", "t", "--project", ""],
        ] {
            assert!(run(bad).is_err(), "{bad:?}");
        }
        assert!(run(&["ask", "t", "--timeout", "86400", "--options", "a,b,c,d,e,f"]).is_ok());
    }

    #[cfg(unix)]
    #[test]
    fn projects_resolve_against_home_and_the_folder() {
        let cwd = Path::new("/nowhere-410/here");
        let home = Path::new("/nowhere-410/home");
        assert_eq!(
            resolve_project("~/shop", cwd, Some(home)),
            "/nowhere-410/home/shop"
        );
        assert_eq!(resolve_project("~", cwd, Some(home)), "/nowhere-410/home");
        assert_eq!(
            resolve_project("shop", cwd, Some(home)),
            "/nowhere-410/here/shop"
        );
        assert_eq!(resolve_project("/abs/shop", cwd, Some(home)), "/abs/shop");
    }

    #[test]
    fn exit_codes_follow_the_answer() {
        let reply = |v: Value| Outcome::Reply(v);
        let yes = ask_result(&reply(json!({"answer": "yes"})), true, None, false);
        assert_eq!((yes.stdout.as_deref(), yes.code), (Some("yes"), 0));
        assert_eq!(
            ask_result(&reply(json!({"answer": "no"})), true, None, false).code,
            1
        );
        assert_eq!(
            ask_result(&reply(json!({"answer": "no"})), false, None, false).code,
            0,
            "a chosen option named no"
        );
        let dismissed = ask_result(
            &reply(json!({"answer": null, "reason": "dismissed"})),
            true,
            None,
            false,
        );
        assert_eq!((dismissed.stdout, dismissed.code), (None, 1));
        assert_eq!(
            ask_result(
                &reply(json!({"answer": null, "reason": "timeout"})),
                true,
                None,
                false
            )
            .code,
            3
        );
        assert_eq!(ask_result(&Outcome::TimedOut, true, None, false).code, 3);
        let late = ask_result(
            &reply(json!({"answer": null, "reason": "timeout"})),
            true,
            Some("no"),
            false,
        );
        assert_eq!(
            (late.stdout.as_deref(), late.code),
            (Some("no"), 1),
            "the default stands in for the answer"
        );
        let late = ask_result(&Outcome::TimedOut, false, Some("staging"), true);
        assert_eq!(late.code, 0);
        assert_eq!(
            serde_json::from_str::<Value>(late.stdout.as_deref().unwrap()).unwrap(),
            json!({"answer": "staging", "reason": "timeout", "default": true})
        );
        assert_eq!(
            ask_result(
                &reply(json!({"answer": null, "reason": "hidden"})),
                true,
                None,
                false
            )
            .code,
            4
        );
        for reason in ["rate-limited", "busy", "invalid", "unsupported"] {
            assert_eq!(
                ask_result(
                    &reply(json!({"answer": null, "reason": reason})),
                    true,
                    None,
                    false
                )
                .code,
                5
            );
        }
        let none = ask_result(&Outcome::NoIsland, true, Some("yes"), true);
        assert_eq!(
            (none.stdout.as_deref(), none.code),
            (Some(r#"{"answer":null,"reason":"no-island"}"#), 2)
        );
        assert_eq!(
            notify_result(&reply(json!({"ok": true})), false),
            Output {
                stdout: None,
                stderr: None,
                code: 0
            }
        );
        assert_eq!(
            notify_result(&reply(json!({"ok": true})), true)
                .stdout
                .as_deref(),
            Some(r#"{"ok":true}"#)
        );
        assert_eq!(
            notify_result(
                &reply(json!({"ok": false, "reason": "rate-limited"})),
                false
            )
            .code,
            5
        );
        let none = notify_result(&Outcome::NoIsland, true);
        assert_eq!(
            (none.stdout.as_deref(), none.code),
            (Some(r#"{"ok":false,"reason":"no-island"}"#), 2)
        );
    }

    #[test]
    fn the_source_is_the_script_that_ran_it() {
        let chain = |list: &[(&str, &str)]| {
            list.iter()
                .map(|(a, b)| (a.to_string(), b.to_string()))
                .collect::<Vec<_>>()
        };
        assert_eq!(
            source_from(&chain(&[("bash", "/bin/bash ./deploy.sh --prod")])),
            "deploy.sh"
        );
        assert_eq!(source_from(&chain(&[("zsh", "-zsh")])), "Terminal");
        assert_eq!(
            source_from(&chain(&[("python3", "python3 -u /srv/nightly.py")])),
            "nightly.py"
        );
        assert_eq!(source_from(&chain(&[("make", "make release")])), "make");
        assert_eq!(
            source_from(&chain(&[(
                "bash",
                "bash -c source /tmp/x.sh; openbar ask hi"
            )])),
            "Terminal"
        );
        assert_eq!(
            source_from(&chain(&[("python3", "python3 -c import os")])),
            "python3"
        );
        assert_eq!(
            source_from(&chain(&[("python3", "python3 -m http.server")])),
            "python3"
        );
        assert_eq!(
            source_from(&chain(&[("cmd.exe", "cmd /c C:\\ci\\build.bat")])),
            "build.bat"
        );
        assert_eq!(
            source_from(&chain(&[(
                "pwsh.exe",
                r#""C:\Program Files\PowerShell\7\pwsh.exe" -File C:\ci\build.ps1"#
            )])),
            "build.ps1"
        );
        assert_eq!(
            source_from(&chain(&[("powershell.exe", "powershell.exe")])),
            "Terminal"
        );
        assert_eq!(
            source_from(&chain(&[
                ("env", "env FOO=1 openbar"),
                ("node", "node /x/run.mjs")
            ])),
            "run.mjs"
        );
        assert_eq!(source_from(&[]), "Terminal");
    }

    #[test]
    fn the_event_carries_what_was_given() {
        let Ok(Command::Ask(o)) =
            run(&["ask", "Ship?", "--project", "/w/shop", "--title", "Release"])
        else {
            panic!()
        };
        let e = event(Hook::Ask, &o, "deploy.sh");
        assert_eq!(
            e,
            json!({"source": "deploy.sh", "text": "Ship?", "title": "Release", "project": "/w/shop", "timeout": 300})
        );
        let Ok(Command::Notify(o)) = run(&["notify", "hi", "--level", "error"]) else {
            panic!()
        };
        assert_eq!(
            event(Hook::Notify, &o, "CI"),
            json!({"source": "CI", "text": "hi", "level": "error"})
        );
    }
}
