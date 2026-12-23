use global_hotkey::GlobalHotKeyManager;
use global_hotkey::hotkey::HotKey;
use slint::winit_030::winit::event::KeyEvent;
use slint::winit_030::winit::keyboard::{Key, KeyCode, PhysicalKey};
use slint::winit_030::winit::platform::modifier_supplement::KeyEventExtModifierSupplement;

use crate::system;

pub struct Shortcut {
    manager: GlobalHotKeyManager,
    keys: Option<HotKey>,
}

impl Shortcut {
    pub fn new() -> Option<Self> {
        let manager = GlobalHotKeyManager::new().ok()?;
        Some(Self {
            manager,
            keys: None,
        })
    }

    // empty keys turn the shortcut off
    pub fn set(&mut self, keys: &str) -> bool {
        if let Some(keys) = self.keys.take() {
            let _ = self.manager.unregister(keys);
        }
        let Ok(keys) = keys.parse::<HotKey>() else {
            return keys.is_empty();
        };
        self.keys = self.manager.register(keys).is_ok().then_some(keys);
        self.keys.is_some()
    }
}

pub enum Pressed {
    Cancel,
    Keys(String),
}

// the keys as the settings save them, once there is more than ctrl, alt and shift
pub fn pressed(event: &KeyEvent) -> Option<Pressed> {
    let PhysicalKey::Code(code) = event.physical_key else {
        return None;
    };
    use KeyCode::*;
    let held = system::held();
    match code {
        Escape => return Some(Pressed::Cancel),
        ControlLeft | ControlRight | AltLeft | AltRight | ShiftLeft | ShiftRight | SuperLeft
        | SuperRight => return None,
        _ => {}
    }
    let place = format!("{code:?}");
    // a key with no modifier is taken from every app, so only the function keys can be alone
    let function = place
        .strip_prefix('F')
        .is_some_and(|number| number.parse::<u8>().is_ok());
    if held.is_empty() && !function {
        return None;
    }
    // the letter on the key, because its place has another one on some keyboards
    let letter = match event.key_without_modifiers() {
        Key::Character(text) if !place.starts_with("Numpad") => {
            Some(text.to_uppercase()).filter(|text| {
                text.len() == 1 && text.bytes().all(|letter| letter.is_ascii_alphanumeric())
            })
        }
        _ => None,
    };
    let key = letter.unwrap_or_else(|| place.trim_start_matches("Arrow").to_owned());
    Some(Pressed::Keys(
        held.into_iter()
            .chain([key.as_str()])
            .collect::<Vec<_>>()
            .join("+"),
    ))
}
