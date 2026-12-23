use std::cell::RefCell;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::mpsc::channel;
use std::time::Duration;

use global_hotkey::{GlobalHotKeyEvent, HotKeyState};
use slint::winit_030::WinitWindowAccessor;
use slint::winit_030::winit::window::Theme;
use slint::{
    ComponentHandle, Image, LogicalSize, Model, PhysicalPosition, Rgba8Pixel, SharedPixelBuffer,
    Timer, TimerMode, VecModel,
};

use crate::cli::{self, Act, Reply};
use crate::settings::Settings;
use crate::shortcut::Shortcut;
use crate::state::State;
use crate::system::{self, Watch};
use crate::ui::Tray;
use crate::view::View;

pub struct App {
    pub state: State,
    pub shortcut: Option<Shortcut>,
    pub bound: bool,
    pub icon: Image,
    pub view: Option<View>,
    pub settings: Option<Settings>,
    pub place: Option<(PhysicalPosition, LogicalSize)>,
    tray: Option<Tray>,
    icons: HashMap<PathBuf, Image>,
    watch: Option<Watch>,
    regular: Timer,
    soon: Timer,
}

// every window, timer and event is on the one thread
thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

pub fn with<R>(act: impl FnOnce(&mut App) -> R) -> Option<R> {
    APP.with(|app| app.try_borrow_mut().ok()?.as_mut().map(act))
}

// a window can't close in its own event, so this waits for the end of it
pub fn later(act: impl FnOnce(&mut App) + 'static) {
    Timer::single_shot(Duration::ZERO, move || {
        with(act);
    });
}

impl App {
    pub fn poll(&mut self) {
        self.state.poll();
        self.show();
    }

    // brings the windows and the timers up to date with the state
    pub fn show(&mut self) {
        View::show(self);
        Settings::show(self);
        let open = self.view.is_some();
        let ruled = !self.state.config.apps.is_empty();
        // with nothing to show and nothing to do, the app sleeps
        if !(open || ruled || !self.state.before.is_empty()) {
            self.watch = None;
        } else if self.watch.is_none() {
            self.watch = Some(system::watch(changed));
        }
        // a game can put its frame back and windows sends no event for that
        let wait = match (open, ruled) {
            (true, _) => Duration::from_secs(1),
            (false, true) => Duration::from_secs(3),
            (false, false) => return self.regular.stop(),
        };
        if !self.regular.running() || self.regular.interval() != wait {
            self.regular.start(TimerMode::Repeated, wait, || {
                with(App::poll);
            });
        }
    }

    pub fn open(&mut self) {
        self.state.poll();
        if self.view.is_none() {
            self.view = View::new(self);
        }
        self.show();
        if let Some(view) = &self.view {
            front(&view.window);
        }
    }

    pub fn close(&mut self) {
        self.close_settings();
        if let Some(view) = self.view.take() {
            self.place = view.place().or(self.place);
            // slint keeps a window until it hides
            let _ = view.window.hide();
        }
        self.icons.clear();
        if self.state.config.tray && self.tray.is_some() {
            self.show();
        } else {
            let _ = slint::quit_event_loop();
        }
    }

    pub fn open_settings(&mut self) {
        if self.settings.is_none() {
            self.settings = Settings::new(self);
        }
        self.show();
        if let Some(settings) = &self.settings {
            front(&settings.window);
        }
    }

    pub fn close_settings(&mut self) {
        let Some(open) = self.settings.take() else {
            return;
        };
        let _ = open.window.hide();
        if open.recording {
            self.bind();
        }
    }

    pub fn bind(&mut self) {
        let keys = self.state.config.shortcut.trim();
        let shortcut = self.shortcut.as_mut();
        self.bound = shortcut.is_some_and(|shortcut| shortcut.set(keys));
    }

    pub fn picture(&mut self, path: &Path) -> Image {
        if let Some(icon) = self.icons.get(path) {
            return icon.clone();
        }
        let icon = system::icon(path);
        let icon = icon.map(|icon| picture(&icon.rgba, icon.width, icon.height));
        let icon = icon.unwrap_or_default();
        self.icons.insert(path.to_owned(), icon.clone());
        icon
    }
}

fn picture(rgba: &[u8], width: u32, height: u32) -> Image {
    Image::from_rgba8(SharedPixelBuffer::<Rgba8Pixel>::clone_from_slice(
        rgba, width, height,
    ))
}

// changes only the rows that differ, so the window draws only those
pub fn fill<T: Clone + PartialEq + 'static>(model: &VecModel<T>, rows: Vec<T>) {
    while model.row_count() > rows.len() {
        model.remove(model.row_count() - 1);
    }
    for (index, row) in rows.into_iter().enumerate() {
        match model.row_data(index) {
            Some(old) if old == row => {}
            Some(_) => model.set_row_data(index, row),
            None => model.push(row),
        }
    }
}

// the window exists once the event loop made it
fn front<T: ComponentHandle + 'static>(component: &T) {
    component.window().set_minimized(false);
    let component = component.as_weak();
    let _ = slint::spawn_local(async move {
        if let Some(component) = component.upgrade()
            && let Ok(window) = component.window().winit_window().await
        {
            window.focus_window();
        }
    });
}

// han letters differ per language, so each script names its own font
pub fn font(text: &str) -> &'static str {
    let has = |script: fn(char) -> bool| text.chars().any(script);
    if has(|letter| matches!(letter, '\u{3040}'..='\u{30ff}')) {
        "Yu Gothic UI"
    } else if has(|letter| matches!(letter, '\u{1100}'..='\u{11ff}' | '\u{ac00}'..='\u{d7af}')) {
        "Malgun Gothic"
    } else if has(|letter| matches!(letter, '\u{3400}'..='\u{9fff}')) {
        "Microsoft YaHei UI"
    } else {
        "Segoe UI"
    }
}

// events come in bursts, one look after the first is enough
fn changed() {
    with(|app| {
        if !app.soon.running() {
            let wait = Duration::from_millis(100);
            app.soon.start(TimerMode::SingleShot, wait, || {
                with(App::poll);
            });
        }
    });
}

// a command from another process, on the thread of the pipe
fn answer(message: String) -> String {
    let (sender, reply) = channel();
    let _ = slint::invoke_from_event_loop(move || {
        let command = match cli::receive(&message) {
            Ok(command) => command,
            Err(wrong) => return drop(sender.send(wrong)),
        };
        let reply = with(|app| {
            if matches!(command, cli::Command::Open) {
                app.open();
            }
            let reply = app.state.answer(&command, true);
            app.show();
            reply
        });
        let _ = sender.send(reply.unwrap_or_else(|| Reply::failed("ihateborders is busy")));
    });
    let reply = reply.recv_timeout(Duration::from_secs(10));
    let reply = reply.unwrap_or_else(|_| Reply::failed("ihateborders didn't answer"));
    serde_json::to_string(&reply).unwrap_or_default()
}

pub fn run(hidden: bool) -> ExitCode {
    match start(hidden) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => Reply::failed(format!("Couldn't start: {error}")).print(),
    }
}

fn start(hidden: bool) -> anyhow::Result<()> {
    slint::BackendSelector::new()
        .backend_name("winit".into())
        // a window that is already there keeps a white title bar on windows 10
        .with_winit_window_attributes_hook(|window| window.with_theme(Some(Theme::Dark)))
        .select()?;
    let icon = image::load_from_memory(include_bytes!("../assets/icon.ico"))?.into_rgba8();
    let icon = picture(&icon, icon.width(), icon.height());
    let tray = Tray::new()?;
    tray.set_picture(icon.clone());
    tray.on_open(|| later(App::open));
    tray.on_quit(|| drop(slint::quit_event_loop()));
    let tray = tray.show().map(|()| tray).ok();

    let state = State::new();
    let hidden = (hidden || state.config.start_to_tray) && tray.is_some();
    let mut app = App {
        state,
        shortcut: Shortcut::new(),
        bound: true,
        icon,
        view: None,
        settings: None,
        place: None,
        tray,
        icons: HashMap::new(),
        watch: None,
        regular: Timer::default(),
        soon: Timer::default(),
    };
    app.bind();
    APP.with(|slot| *slot.borrow_mut() = Some(app));
    GlobalHotKeyEvent::set_event_handler(Some(|event: GlobalHotKeyEvent| {
        if event.state == HotKeyState::Pressed {
            let _ = slint::invoke_from_event_loop(|| {
                with(|app| {
                    app.state.act(&Act::toggle());
                    app.show();
                });
            });
        }
    }));
    system::listen(answer);
    with(if hidden { App::poll } else { App::open });
    slint::run_event_loop_until_quit()?;
    // the windows have to go before the event loop does
    APP.with(|app| app.take());
    Ok(())
}
