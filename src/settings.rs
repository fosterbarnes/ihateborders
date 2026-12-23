use std::rc::Rc;
use std::time::Duration;

use slint::winit_030::winit::event::{ElementState, WindowEvent};
use slint::winit_030::{EventResult, WinitWindowAccessor};
use slint::{CloseRequestResponse, ComponentHandle, ModelRc, Timer, VecModel};

use crate::app::{self, App};
use crate::config::Match;
use crate::shortcut::{self, Pressed};
use crate::state::yes;
use crate::system;
use crate::ui::{Rule, SettingsWindow};

const VERSION: &str = concat!(env!("CARGO_PKG_VERSION"), " (", env!("COMMIT"), ")");
const COPIED: Duration = Duration::from_millis(1500);
// as the window lists them
const MATCHES: [Match; 3] = [Match::Name, Match::Path, Match::Title];

pub struct Settings {
    pub window: SettingsWindow,
    pub recording: bool,
    rules: Rc<VecModel<Rule>>,
}

impl Settings {
    pub fn new(app: &App) -> Option<Self> {
        let window = SettingsWindow::new().ok()?;
        let rules = Rc::default();
        window.set_rules(ModelRc::from(Rc::clone(&rules)));
        window.set_picture(app.icon.clone());
        window.set_version(VERSION.into());
        window.on_set_startup(|| on(|app| app.state.start(!app.state.startup)));
        window.on_set_keep_in_tray(|| {
            on(|app| {
                app.state.config.tray = !app.state.config.tray;
                app.state.save();
            });
        });
        window.on_set_start_to_tray(|| {
            on(|app| {
                app.state.config.start_to_tray = !app.state.config.start_to_tray;
                app.state.save();
            });
        });
        window.on_record(|| on(record));
        window.on_clear_shortcut(|| on(|app| keep(app, String::new())));
        window.on_set_match(|index, by| {
            on(move |app| {
                let rule = app.state.config.apps.get_mut(index as usize);
                if let (Some(rule), Some(by)) = (rule, MATCHES.get(by as usize)) {
                    rule.by = *by;
                    app.state.save();
                }
            });
        });
        window.on_remove(|index| {
            on(move |app| {
                if (index as usize) < app.state.config.apps.len() {
                    app.state.config.apps.remove(index as usize);
                    app.state.save();
                }
            });
        });
        window.on_copy(|| on(copy));
        window.window().on_close_requested(|| {
            app::later(|app| {
                app.close_settings();
                app.show();
            });
            CloseRequestResponse::KeepWindowShown
        });
        window.window().on_winit_window_event(|_, event| {
            let WindowEvent::KeyboardInput { event, .. } = event else {
                return EventResult::Propagate;
            };
            let recording =
                |app: &mut App| app.settings.as_ref().is_some_and(|open| open.recording);
            if !app::with(recording).unwrap_or_default() {
                return EventResult::Propagate;
            }
            if event.state == ElementState::Pressed {
                match shortcut::pressed(event) {
                    Some(Pressed::Keys(keys)) => on(|app| keep(app, keys)),
                    Some(Pressed::Cancel) => on(stop),
                    None => {}
                }
            }
            EventResult::PreventDefault
        });
        window.show().ok()?;
        Some(Self {
            window,
            recording: false,
            rules,
        })
    }

    pub fn show(app: &mut App) {
        let Some(open) = &app.settings else {
            return;
        };
        let (window, rules) = (open.window.clone_strong(), Rc::clone(&open.rules));
        let recording = open.recording;
        let config = &app.state.config;
        window.set_startup(app.state.startup);
        window.set_keep_in_tray(config.tray);
        window.set_start_to_tray(config.start_to_tray);
        let keys = match (recording, config.shortcut.as_str()) {
            (true, _) => "Press keys…",
            (false, "") => "None",
            (false, keys) => keys,
        };
        window.set_shortcut(keys.into());
        window.set_removable(!recording && !config.shortcut.is_empty());
        window.set_refused(!app.bound);
        window.set_error(app.state.error.unwrap_or_default().into());
        let paths = config.apps.iter().map(|rule| rule.path.clone());
        let paths: Vec<_> = paths.collect();
        let icons: Vec<_> = paths.iter().map(|path| app.picture(path)).collect();
        let shown = app.state.config.apps.iter().zip(icons).map(|(rule, icon)| {
            let detail = match rule.by {
                _ if !rule.path.exists() => "Not found".into(),
                Match::Title => rule.title.clone(),
                _ => rule.path.with_file_name("").to_string_lossy().into_owned(),
            };
            let by = MATCHES.iter().position(|by| *by == rule.by);
            Rule {
                icon,
                app: rule.app().into(),
                font: app::font(&detail).into(),
                detail: detail.into(),
                by: by.unwrap_or_default() as i32,
            }
        });
        app::fill(&rules, shown.collect());
    }
}

fn on(act: impl FnOnce(&mut App)) {
    app::with(|app| {
        act(app);
        app.show();
    });
}

fn record(app: &mut App) {
    let Some(open) = &mut app.settings else {
        return;
    };
    open.recording = !open.recording;
    if !open.recording {
        return app.bind();
    }
    // the old keys have to reach the window to be pressed again
    if let Some(shortcut) = &mut app.shortcut {
        shortcut.set("");
    }
}

fn stop(app: &mut App) {
    if let Some(open) = &mut app.settings {
        open.recording = false;
    }
    app.bind();
}

fn keep(app: &mut App, keys: String) {
    app.state.config.shortcut = keys;
    app.state.save();
    stop(app);
}

fn copy(app: &mut App) {
    let Some(open) = &app.settings else {
        return;
    };
    let text = details(app, open.window.window().scale_factor());
    let copied = arboard::Clipboard::new().and_then(|mut clipboard| clipboard.set_text(text));
    if copied.is_ok() {
        open.window.set_version("Copied".into());
        let window = open.window.as_weak();
        Timer::single_shot(COPIED, move || {
            if let Some(window) = window.upgrade() {
                window.set_version(VERSION.into());
            }
        });
    }
}

// no path or window title: they can name a person or a file
fn details(app: &App, scale: f32) -> String {
    let state = &app.state;
    let displays = state.displays.iter().map(|display| {
        let rect = &display.rect;
        let (width, height) = (rect.width, rect.height);
        let (name, dpi) = (&display.name, display.dpi);
        format!("{name} {width}x{height} at {},{} dpi {dpi}", rect.x, rect.y)
    });
    let config = &state.config;
    let rules = |by: Match| config.apps.iter().filter(|rule| rule.by == by).count();
    let selected = app.view.as_ref();
    let selected = selected.and_then(|view| state.window(view.selected));
    let window = selected.map_or("none".into(), |window| {
        let before = state.before.get(&window.id);
        let before = before.map(|before| format!("\nwindow before: {}", before.inspect()));
        format!(
            "{} on {}, borderless {}, always borderless {}\nwindow now: {}{}",
            window.app(),
            window.display,
            yes(window.borderless),
            yes(state.rule(&window).is_some()),
            system::inspect(window.id),
            before.unwrap_or_default()
        )
    });
    let notes: Vec<&str> = state.notes.values().copied().chain(state.error).collect();
    [
        format!("ihateborders: {VERSION}"),
        format!("windows: {}", system::version()),
        format!(
            "administrator: {}",
            system::administrator(std::process::id())
        ),
        format!("displays: {}", displays.collect::<Vec<_>>().join(", ")),
        format!("scale: {}", scale),
        format!("resize to screen: {}", yes(config.fit.resize)),
        format!(
            "display: {}",
            config.fit.display.as_deref().unwrap_or("current")
        ),
        format!("start with windows: {}", yes(state.startup)),
        format!("tray: {}", yes(config.tray)),
        format!("start to tray: {}", yes(config.start_to_tray)),
        format!("shortcut: {}", config.shortcut),
        format!("shortcut registered: {}", yes(app.bound)),
        format!(
            "always borderless: {} by name, {} by path, {} by title",
            rules(Match::Name),
            rules(Match::Path),
            rules(Match::Title)
        ),
        format!("messages: {}", notes.join(", ")),
        format!("window: {window}"),
    ]
    .join("\n")
}
