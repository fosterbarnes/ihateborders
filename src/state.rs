use std::collections::HashMap;

use serde::Serialize;

use crate::cli::{Act, Command, Reply, Verb};
use crate::config::{self, Config, Fit, Match, Rule};
use crate::system::{self, Before, Display, Window};

const REFUSED: &str = "Couldn't change this window. Try as administrator";

pub struct State {
    pub config: Config,
    pub windows: Vec<Window>,
    pub displays: Vec<Display>,
    pub startup: bool,
    pub error: Option<&'static str>,
    pub notes: HashMap<isize, &'static str>,
    pub before: HashMap<isize, Before>,
}

#[derive(Serialize)]
struct Listed<'a> {
    app: String,
    title: &'a str,
    path: &'a str,
    display: &'a str,
    borderless: bool,
    always: bool,
}

pub fn yes(on: bool) -> &'static str {
    if on { "yes" } else { "no" }
}

impl State {
    pub fn new() -> Self {
        let config = config::load();
        Self {
            error: config.is_err().then_some("Couldn't read the settings"),
            config: config.unwrap_or_default(),
            windows: Vec::new(),
            displays: Vec::new(),
            startup: system::startup(),
            notes: HashMap::new(),
            before: HashMap::new(),
        }
    }

    // finds the open windows and applies the rules to the new ones
    pub fn poll(&mut self) {
        self.refresh();
        let ruled = |window: &&Window| {
            let tried = self.notes.contains_key(&window.id);
            !window.borderless && !tried && self.rule(window).is_some()
        };
        let found: Vec<Window> = self.windows.iter().filter(ruled).cloned().collect();
        for window in &found {
            self.follow(window);
            self.strip(window);
        }
    }

    // an app that moved keeps its rule, and the rule gets the new place
    fn follow(&mut self, window: &Window) {
        let rule = self.rule(window).map(|index| &mut self.config.apps[index]);
        if let Some(rule) = rule.filter(|rule| rule.path != window.path) {
            rule.path.clone_from(&window.path);
            self.save();
        }
    }

    fn refresh(&mut self) {
        self.windows = system::windows();
        self.displays = system::displays();
        let open = |id: &isize| self.windows.iter().any(|window| window.id == *id);
        self.before.retain(|id, _| open(id));
        self.notes.retain(|id, _| open(id));
    }

    pub fn rule(&self, window: &Window) -> Option<usize> {
        let rules = self.config.apps.iter().enumerate();
        let fits = rules.filter(|(_, rule)| rule.fits(window));
        fits.min_by_key(|(_, rule)| rule.by).map(|(index, _)| index)
    }

    pub fn fit(&mut self, window: &Window) -> &mut Fit {
        match self.rule(window) {
            Some(index) => &mut self.config.apps[index].fit,
            None => &mut self.config.fit,
        }
    }

    // saves the changed fit, and a window that already uses it follows
    pub fn refit(&mut self, window: &Window) {
        self.save();
        if window.borderless {
            self.strip(window);
        }
    }

    pub fn window(&self, id: isize) -> Option<Window> {
        self.windows.iter().find(|window| window.id == id).cloned()
    }

    pub fn strip(&mut self, window: &Window) {
        let fit = self.fit(window).clone();
        self.strip_to(window, &fit);
    }

    fn strip_to(&mut self, window: &Window, fit: &Fit) {
        let named = |name: &String| self.displays.iter().find(|display| display.name == *name);
        let display = fit.display.as_ref().and_then(named);
        let Some(display) = display.or_else(|| named(&window.display)) else {
            return;
        };
        match system::strip(window.id, display.rect, fit.resize) {
            Ok((before, fits)) => {
                self.before.entry(window.id).or_insert(before);
                self.note(
                    window.id,
                    (!fits).then_some("This app limits its window size"),
                );
            }
            Err(_) => self.note(window.id, Some(REFUSED)),
        }
        self.refresh();
    }

    pub fn restore(&mut self, window: &Window) {
        let restored = system::restore(window.id, self.before.remove(&window.id));
        self.note(window.id, restored.is_err().then_some(REFUSED));
        self.refresh();
    }

    fn note(&mut self, window: isize, note: Option<&'static str>) {
        match note {
            Some(note) => self.notes.insert(window, note),
            None => self.notes.remove(&window),
        };
    }

    pub fn toggle(&mut self, window: &Window) {
        match window.borderless {
            true if self.rule(window).is_some() => {}
            true => self.restore(window),
            false => self.strip(window),
        }
    }

    pub fn answer(&mut self, command: &Command, running: bool) -> Reply {
        match command {
            Command::Act(act) => self.act(act),
            Command::List { json } => self.list(*json),
            Command::Status => self.status(running),
            Command::Open | Command::Hidden => Reply::done(""),
        }
    }

    pub fn act(&mut self, act: &Act) -> Reply {
        self.refresh();
        let numbered = |number: &String| self.displays.iter().find(|at| at.number() == *number);
        let display = act.display.as_ref().map(|number| {
            let found = numbered(number).map(|display| display.name.clone());
            found.ok_or(number)
        });
        let display = match display.transpose() {
            Ok(display) => display,
            Err(number) => {
                let all: Vec<&str> = self.displays.iter().map(Display::number).collect();
                let all = all.join(", ");
                return Reply::failed(format!("No display {number}. The displays are: {all}"));
            }
        };
        let windows = self.aimed(act);
        if windows.is_empty() {
            return Reply::missing(match (&act.app, &act.title) {
                (None, None) => "The active window can't be changed".into(),
                (Some(app), None) => format!("No window of {app}"),
                (None, Some(title)) => format!("No window with the title {title}"),
                (Some(app), Some(title)) => format!("No window of {app} with the title {title}"),
            });
        }
        let mut failed = false;
        let mut lines = Vec::new();
        for window in &windows {
            let done = self.change(window, act, display.as_ref());
            failed |= done.is_err();
            let done = done.unwrap_or_else(|error| error);
            lines.push(format!("{}: {done}", window.app()));
        }
        let text = lines.join("\n");
        match failed {
            true => Reply::failed(text),
            false => Reply::done(text),
        }
    }

    // with no app and no title it is the active window
    fn aimed(&self, act: &Act) -> Vec<Window> {
        let active = system::active();
        let title = act.title.as_ref().map(|title| title.to_lowercase());
        let aimed = |window: &&Window| {
            let named = |app: &String| window.app().eq_ignore_ascii_case(app);
            let titled = |title: &String| window.title.to_lowercase().contains(title);
            match (&act.app, &title) {
                (None, None) => Some(window.id) == active,
                (app, title) => app.as_ref().is_none_or(named) && title.as_ref().is_none_or(titled),
            }
        };
        self.windows.iter().filter(aimed).cloned().collect()
    }

    fn change(
        &mut self,
        window: &Window,
        act: &Act,
        display: Option<&String>,
    ) -> Result<&'static str, &'static str> {
        let remove = match act.verb {
            Verb::Toggle => !window.borderless,
            Verb::Borderless => true,
            Verb::Restore => false,
        };
        let custom = display.is_some() || !act.resize;
        if remove == window.borderless && !(remove && custom) {
            return Ok(match remove {
                true => "already borderless",
                false => "already has borders",
            });
        }
        if !remove && self.rule(window).is_some() {
            return Err("set to Always borderless, turn that off first");
        }
        if remove {
            let mut fit = self.fit(window).clone();
            fit.resize &= act.resize;
            fit.display = display.cloned().or(fit.display);
            self.strip_to(window, &fit);
        } else {
            self.restore(window);
        }
        match (self.notes.get(&window.id), remove) {
            (Some(&REFUSED), _) => Err(REFUSED),
            (Some(note), _) => Ok(note),
            (None, true) => Ok("borderless"),
            (None, false) => Ok("restored"),
        }
    }

    fn list(&mut self, json: bool) -> Reply {
        self.refresh();
        let number = |name: &String| {
            let display = self.displays.iter().find(|display| display.name == *name);
            display.map_or("", Display::number)
        };
        let listed = self.windows.iter().map(|window| Listed {
            app: window.app(),
            title: &window.title,
            path: window.path.to_str().unwrap_or_default(),
            display: number(&window.display),
            borderless: window.borderless,
            always: self.rule(window).is_some(),
        });
        let listed: Vec<Listed> = listed.collect();
        if json {
            let text = serde_json::to_string_pretty(&listed);
            return text.map_or_else(|error| Reply::failed(error.to_string()), Reply::done);
        }
        let wide = listed.iter().map(|window| window.app.chars().count());
        let wide = wide.max().unwrap_or_default().max(3);
        let line = |borderless: &str, always: &str, display: &str, app: &str, title: &str| {
            format!("{borderless:<10}  {always:<6}  {display:<7}  {app:<wide$}  {title}")
        };
        let mut lines = vec![line("BORDERLESS", "ALWAYS", "DISPLAY", "APP", "TITLE")];
        lines.extend(listed.iter().map(|window| {
            let (borderless, always) = (yes(window.borderless), yes(window.always));
            line(
                borderless,
                always,
                window.display,
                &window.app,
                window.title,
            )
        }));
        Reply::done(lines.join("\n"))
    }

    fn status(&self, running: bool) -> Reply {
        let config = &self.config;
        let or = |text: &str, other: &str| if text.is_empty() { other } else { text }.to_owned();
        let display = config.fit.display.as_deref().unwrap_or_default();
        let display = display.trim_start_matches(r"\\.\DISPLAY");
        let mut lines = vec![
            format!("version:             {}", env!("CARGO_PKG_VERSION")),
            format!("running:             {}", yes(running)),
            format!("start with windows:  {}", yes(self.startup)),
            format!("keep in the tray:    {}", yes(config.tray)),
            format!("start to tray:       {}", yes(config.start_to_tray)),
            format!("shortcut:            {}", or(&config.shortcut, "none")),
            format!("resize to screen:    {}", yes(config.fit.resize)),
            format!("display:             {}", or(display, "current")),
            format!("always borderless:   {}", config.apps.len()),
        ];
        lines.extend(config.apps.iter().map(|rule| format!("  {}", rule.app())));
        lines.extend(self.error.map(|error| format!("error: {error}")));
        Reply::done(lines.join("\n"))
    }

    pub fn always(&mut self, window: &Window, always: bool) {
        match self.rule(window) {
            Some(index) if !always => drop(self.config.apps.remove(index)),
            None if always => self.config.apps.push(Rule {
                path: window.path.clone(),
                title: window.title.clone(),
                by: Match::Name,
                fit: self.config.fit.clone(),
            }),
            _ => {}
        }
        self.save();
        if always && !window.borderless {
            self.strip(window);
        }
    }

    pub fn save(&mut self) {
        let saved = config::save(&self.config);
        self.error = saved.is_err().then_some("Couldn't save the settings");
    }

    pub fn start(&mut self, startup: bool) {
        match system::set_startup(startup) {
            Ok(()) => self.startup = startup,
            Err(_) => self.error = Some("Couldn't change the startup setting"),
        }
    }
}
