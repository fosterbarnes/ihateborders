#![windows_subsystem = "windows"]

mod app;
mod cli;
mod config;
mod settings;
mod shortcut;
mod state;
mod system;
mod view;

use std::process::ExitCode;

use cli::{Command, Reply};
use state::State;

mod ui {
    slint::include_modules!();
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args_os()
        .skip(1)
        .map(|arg| arg.to_string_lossy().into_owned())
        .collect();
    let command = match cli::parse(&args) {
        Ok(command) => command,
        Err(reply) => return reply.print(),
    };
    let sent = cli::send(&args);
    match command {
        Command::Open | Command::Hidden if sent.is_some() => ExitCode::SUCCESS,
        Command::Open => app::run(false),
        Command::Hidden => app::run(true),
        // a command with no app to take it runs once, with no window
        _ => sent
            .unwrap_or_else(|| State::new().answer(&command, false))
            .print(),
    }
}

impl Reply {
    fn print(self) -> ExitCode {
        use std::io::Write;
        system::console();
        // nobody may be there to read it
        let _ = match self.code {
            0 => writeln!(std::io::stdout(), "{}", self.text),
            _ => writeln!(std::io::stderr(), "{}", self.text),
        };
        ExitCode::from(self.code)
    }
}
