use serde::{Deserialize, Serialize};

use crate::system;

const HELP: &str = "\
Usage: ihateborders [command] [options]

  ihateborders                    open the window
  ihateborders --hidden           start in the tray

  toggle [app.exe]                switch borderless on or off
  borderless [app.exe]            remove the borders
  restore [app.exe]               put the borders back
      --title \"text\"              only windows with this text in the title
      --display 2                 the display to fill
      --no-resize                 keep the size of the window

  list [--json]                   the open windows
  status                          the settings, and if the app runs

  -h, --help
  -V, --version

With no app and no title, a command changes the active window.
Exit codes: 0 done, 1 failed, 2 wrong command, 3 no such window";

#[derive(Clone, Copy, PartialEq)]
pub enum Verb {
    Toggle,
    Borderless,
    Restore,
}

pub struct Act {
    pub verb: Verb,
    pub app: Option<String>,
    pub title: Option<String>,
    pub display: Option<String>,
    pub resize: bool,
}

impl Act {
    pub fn toggle() -> Self {
        Self::new(Verb::Toggle)
    }

    fn new(verb: Verb) -> Self {
        Self {
            verb,
            app: None,
            title: None,
            display: None,
            resize: true,
        }
    }
}

pub enum Command {
    Open,
    Hidden,
    Act(Act),
    List { json: bool },
    Status,
}

#[derive(Serialize, Deserialize)]
pub struct Reply {
    pub code: u8,
    pub text: String,
}

impl Reply {
    pub fn done(text: impl Into<String>) -> Self {
        Self::new(0, text)
    }

    pub fn failed(text: impl Into<String>) -> Self {
        Self::new(1, text)
    }

    pub fn wrong(text: impl AsRef<str>) -> Self {
        let text = text.as_ref();
        Self::new(2, format!("{text}. See ihateborders --help"))
    }

    pub fn missing(text: impl Into<String>) -> Self {
        Self::new(3, text)
    }

    fn new(code: u8, text: impl Into<String>) -> Self {
        let text = text.into();
        Self { code, text }
    }
}

// a reply instead of a command needs no app: the help, or what is wrong
pub fn parse(args: &[String]) -> Result<Command, Reply> {
    let mut args = args.iter().map(String::as_str);
    let command = match args.next() {
        None => Command::Open,
        Some("--hidden") => Command::Hidden,
        Some("-h" | "--help" | "help") => return Err(Reply::done(HELP)),
        Some("-V" | "--version") => {
            let version = env!("CARGO_PKG_VERSION");
            return Err(Reply::done(format!("ihateborders {version}")));
        }
        Some("toggle") => return act(Verb::Toggle, args),
        Some("borderless") => return act(Verb::Borderless, args),
        Some("restore") => return act(Verb::Restore, args),
        Some("status") => Command::Status,
        Some("list") => match args.next() {
            None => Command::List { json: false },
            Some("--json") => Command::List { json: true },
            Some(other) => return Err(unknown(other)),
        },
        Some(other) => return Err(unknown(other)),
    };
    args.next().map_or(Ok(command), |other| Err(unknown(other)))
}

fn unknown(arg: &str) -> Reply {
    let kind = if arg.starts_with('-') {
        "option"
    } else {
        "command"
    };
    Reply::wrong(format!("Unknown {kind}: {arg}"))
}

fn act<'a>(verb: Verb, mut args: impl Iterator<Item = &'a str>) -> Result<Command, Reply> {
    let mut act = Act::new(verb);
    while let Some(arg) = args.next() {
        let mut value = |what: &str| {
            let value = args.next().filter(|value| !value.is_empty());
            value
                .map(str::to_owned)
                .ok_or_else(|| Reply::wrong(format!("{arg} needs {what}")))
        };
        match arg {
            "--title" => act.title = Some(value("a text")?),
            "--display" | "--no-resize" if verb == Verb::Restore => {
                return Err(Reply::wrong(format!("restore doesn't take {arg}")));
            }
            "--display" => act.display = Some(value("a number")?),
            "--no-resize" => act.resize = false,
            _ if arg.starts_with('-') || arg.is_empty() => return Err(unknown(arg)),
            _ if act.app.is_some() => {
                return Err(Reply::wrong(format!("One app at a time, not also {arg}")));
            }
            _ => act.app = Some(arg.to_owned()),
        }
    }
    Ok(Command::Act(act))
}

// gives the arguments to the app that runs
pub fn send(args: &[String]) -> Option<Reply> {
    let message = serde_json::to_string(args).ok()?;
    let answer = system::send(&message)?;
    let reply = serde_json::from_str(&answer);
    Some(reply.unwrap_or_else(|_| Reply::failed("ihateborders didn't answer")))
}

pub fn receive(message: &str) -> Result<Command, Reply> {
    let args: Vec<String> =
        serde_json::from_str(message).map_err(|_| Reply::wrong("Unknown message"))?;
    parse(&args)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(line: &str) -> Result<Command, Reply> {
        parse(
            &line
                .split_whitespace()
                .map(str::to_owned)
                .collect::<Vec<_>>(),
        )
    }

    fn code(line: &str) -> u8 {
        read(line).err().map_or(100, |reply| reply.code)
    }

    #[test]
    fn reads_a_command() {
        let Ok(Command::Act(act)) = read("borderless hl2.exe --title Half --display 2 --no-resize")
        else {
            panic!("not an act");
        };
        assert!(act.verb == Verb::Borderless && !act.resize);
        assert_eq!(act.app.as_deref(), Some("hl2.exe"));
        assert_eq!(act.title.as_deref(), Some("Half"));
        assert_eq!(act.display.as_deref(), Some("2"));
        assert!(matches!(read(""), Ok(Command::Open)));
        assert!(matches!(read("--hidden"), Ok(Command::Hidden)));
        assert!(matches!(
            read("list --json"),
            Ok(Command::List { json: true })
        ));
    }

    #[test]
    fn tells_what_is_wrong() {
        for line in [
            "togle",
            "toggle --foo",
            "toggle a.exe b.exe",
            "toggle --title",
            "toggle --display",
            "restore --display 1",
            "list x",
            "status x",
            "--hidden x",
        ] {
            assert_eq!(code(line), 2, "{line}");
        }
        assert_eq!(code("--help"), 0);
        assert_eq!(code("--version"), 0);
    }
}
