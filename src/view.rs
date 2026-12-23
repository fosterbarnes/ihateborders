use std::rc::Rc;

use slint::winit_030::WinitWindowAccessor;
use slint::{
    CloseRequestResponse, ComponentHandle, LogicalSize, ModelRc, PhysicalPosition, SharedString,
    VecModel,
};

use crate::app::{self, App};
use crate::system::{Display, Rect, Window};
use crate::ui::{MainWindow, Row};

pub struct View {
    pub window: MainWindow,
    pub selected: isize,
    rows: Rc<VecModel<Row>>,
    displays: Rc<VecModel<SharedString>>,
}

fn label(display: &Display) -> String {
    let (width, height) = (display.rect.width, display.rect.height);
    format!("Display {} ({width} × {height})", display.number())
}

// a display can be gone since the window closed
fn visible(displays: &[Display], place: PhysicalPosition) -> bool {
    displays.iter().any(|display| {
        let Rect {
            x,
            y,
            width,
            height,
        } = display.rect;
        (x - 100..x + width - 100).contains(&place.x) && (y..y + height - 50).contains(&place.y)
    })
}

impl View {
    pub fn new(app: &App) -> Option<Self> {
        let window = MainWindow::new().ok()?;
        let (rows, displays) = (Rc::default(), Rc::default());
        window.set_rows(ModelRc::from(Rc::clone(&rows)));
        window.set_displays(ModelRc::from(Rc::clone(&displays)));
        window.set_picture(app.icon.clone());
        window.on_searched(|| on(|app| app.show()));
        window.on_select(|id| {
            on(move |app| {
                app.view
                    .iter_mut()
                    .for_each(|view| view.selected = id as isize);
                app.show();
            });
        });
        window.on_toggle(|id| {
            on(move |app| {
                if let Some(window) = app.state.window(id as isize) {
                    app.state.toggle(&window);
                }
                app.show();
            });
        });
        window.on_set_resize(|| {
            selected(|app, window| {
                let fit = app.state.fit(window);
                fit.resize = !fit.resize;
                app.state.refit(window);
            });
        });
        window.on_set_display(|index| {
            selected(move |app, window| {
                let chosen = usize::try_from(index - 1).ok();
                let chosen = chosen.and_then(|index| app.state.displays.get(index));
                let chosen = chosen.map(|display| display.name.clone());
                app.state.fit(window).display = chosen;
                app.state.refit(window);
            });
        });
        window.on_set_always(|| {
            selected(|app, window| {
                let always = app.state.rule(window).is_none();
                app.state.always(window, always);
            });
        });
        window.on_open_settings(|| app::later(App::open_settings));
        window.window().on_close_requested(|| {
            app::later(App::close);
            CloseRequestResponse::KeepWindowShown
        });
        if let Some((place, size)) = app.place
            && visible(&app.state.displays, place)
        {
            window.window().set_position(place);
            window.window().set_size(size);
        }
        window.show().ok()?;
        Some(Self {
            window,
            selected: 0,
            rows,
            displays,
        })
    }

    pub fn show(app: &mut App) {
        let Some(view) = &app.view else {
            return;
        };
        let (window, id) = (view.window.clone_strong(), view.selected);
        let (rows, displays) = (Rc::clone(&view.rows), Rc::clone(&view.displays));
        let search = window.get_search().to_lowercase();
        let windows = app.state.windows.clone();
        let found = windows.iter().filter(|window| {
            let text = format!("{} {}", window.title, window.app()).to_lowercase();
            text.contains(&search)
        });
        let found = found.map(|window| Row {
            id: window.id as i32,
            icon: app.picture(&window.path),
            title: window.title.as_str().into(),
            font: app::font(&window.title).into(),
            app: window.app().into(),
            always: app.state.rule(window).is_some(),
            borderless: window.borderless,
        });
        app::fill(&rows, found.collect());
        let state = &mut app.state;
        let labels = state.displays.iter().map(|display| label(display).into());
        let labels = ["Current display".into()].into_iter().chain(labels);
        app::fill(&displays, labels.collect());
        window.set_error(state.error.unwrap_or_default().into());
        window.set_selected(id as i32);
        let selected = state.window(id);
        window.set_found(selected.is_some());
        let Some(selected) = selected else {
            return;
        };
        let fit = state.fit(&selected).clone();
        let named = |display: &Display| Some(&display.name) == fit.display.as_ref();
        let display = state.displays.iter().position(named);
        window.set_display(display.map_or(0, |index| index as i32 + 1));
        window.set_resize(fit.resize);
        window.set_always(state.rule(&selected).is_some());
        window.set_borderless(selected.borderless);
        let note = state.notes.get(&id).copied();
        window.set_note(note.unwrap_or_default().into());
    }

    pub fn place(&self) -> Option<(PhysicalPosition, LogicalSize)> {
        let window = self.window.window();
        let kept = !window.is_minimized() && !window.is_maximized() && window.has_winit_window();
        kept.then(|| {
            let size = window.size().to_logical(window.scale_factor());
            (window.position(), size)
        })
    }
}

fn on(act: impl FnOnce(&mut App)) {
    app::with(act);
}

fn selected(act: impl FnOnce(&mut App, &Window)) {
    on(|app| {
        let id = app.view.as_ref().map(|view| view.selected);
        if let Some(window) = id.and_then(|id| app.state.window(id)) {
            act(app, &window);
        }
        app.show();
    });
}
