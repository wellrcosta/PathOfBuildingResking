//! Translates miniquad events into SimpleGraphic key events (see sys_video.cpp).

use std::time::{Duration, Instant};

use macroquad::miniquad::{EventHandler, KeyCode, KeyMods, MouseButton};

const DOUBLE_CLICK_DELAY: Duration = Duration::from_millis(500);
const DOUBLE_CLICK_RANGE: f32 = 5.0;

pub enum InputEvent {
    KeyDown { key: String, double_click: bool },
    KeyUp(String),
    Char(String),
    /// The window lost focus: keys held then are released without a key up event (Alt+Tab
    /// left ALT held, and PoE2's tree then turned the wheel into weapon set switching).
    FocusLost,
}

#[derive(Default)]
pub struct InputCollector {
    pub events: Vec<InputEvent>,
    pub cursor: (f32, f32),
    last_click: Option<(Instant, (f32, f32), &'static str)>,
}

impl InputCollector {
    fn is_double_click(&mut self, button: &'static str) -> bool {
        let now = Instant::now();
        let is_double = self.last_click.is_some_and(|(time, pos, last_button)| {
            last_button == button
                && now - time <= DOUBLE_CLICK_DELAY
                && (pos.0 - self.cursor.0).abs() <= DOUBLE_CLICK_RANGE
                && (pos.1 - self.cursor.1).abs() <= DOUBLE_CLICK_RANGE
        });
        self.last_click = if is_double { None } else { Some((now, self.cursor, button)) };
        is_double
    }
}

impl EventHandler for InputCollector {
    fn update(&mut self) {}
    fn draw(&mut self) {}

    fn mouse_motion_event(&mut self, x: f32, y: f32) {
        self.cursor = (x, y);
    }

    fn mouse_wheel_event(&mut self, _x: f32, y: f32) {
        let key = if y > 0.0 { "WHEELUP" } else if y < 0.0 { "WHEELDOWN" } else { return };
        self.events.push(InputEvent::KeyDown { key: key.into(), double_click: false });
        self.events.push(InputEvent::KeyUp(key.into()));
    }

    fn mouse_button_down_event(&mut self, button: MouseButton, x: f32, y: f32) {
        self.cursor = (x, y);
        let Some(key) = mouse_name(button) else { return };
        let double_click = self.is_double_click(key);
        self.events.push(InputEvent::KeyDown { key: key.into(), double_click });
    }

    fn mouse_button_up_event(&mut self, button: MouseButton, x: f32, y: f32) {
        self.cursor = (x, y);
        if let Some(key) = mouse_name(button) {
            self.events.push(InputEvent::KeyUp(key.into()));
        }
    }

    fn char_event(&mut self, character: char, mods: KeyMods, _repeat: bool) {
        // Control characters are sent from key_down_event, like SimpleGraphic's GlfwKeyExtraChar.
        // Ctrl/Cmd combinations are shortcuts (Ctrl+V must paste, not also type "v"); GLFW sends
        // no character for them either. Ctrl+Alt is AltGr on Windows and still types.
        let shortcut = (mods.ctrl && !mods.alt) || mods.logo;
        if !character.is_control() && !shortcut {
            self.events.push(InputEvent::Char(character.to_string()));
        }
    }

    fn key_down_event(&mut self, keycode: KeyCode, _mods: KeyMods, _repeat: bool) {
        if let Some(key) = key_name(keycode) {
            self.events.push(InputEvent::KeyDown { key, double_click: false });
        }
        if let Some(ch) = extra_char(keycode) {
            self.events.push(InputEvent::Char(ch.into()));
        }
    }

    fn key_up_event(&mut self, keycode: KeyCode, _mods: KeyMods) {
        if let Some(key) = key_name(keycode) {
            self.events.push(InputEvent::KeyUp(key));
        }
    }

    // miniquad sends this when the window loses focus (Windows, X11, macOS).
    fn window_minimized_event(&mut self) {
        self.events.push(InputEvent::FocusLost);
    }
}

fn mouse_name(button: MouseButton) -> Option<&'static str> {
    match button {
        MouseButton::Left => Some("LEFTBUTTON"),
        MouseButton::Middle => Some("MIDDLEBUTTON"),
        MouseButton::Right => Some("RIGHTBUTTON"),
        MouseButton::Unknown => None,
    }
}

fn extra_char(keycode: KeyCode) -> Option<&'static str> {
    match keycode {
        KeyCode::Backspace => Some("\u{8}"),
        KeyCode::Tab => Some("\t"),
        KeyCode::Enter | KeyCode::KpEnter => Some("\r"),
        KeyCode::Escape => Some("\u{1b}"),
        _ => None,
    }
}

/// Key names as SimpleGraphic reports them: printable keys as their lowercase
/// character, everything else by name.
pub fn key_name(keycode: KeyCode) -> Option<String> {
    let code = keycode as u32;
    if (KeyCode::A as u32..=KeyCode::Z as u32).contains(&code) {
        return Some(char::from(b'a' + (code - KeyCode::A as u32) as u8).to_string());
    }
    if (KeyCode::Key0 as u32..=KeyCode::Key9 as u32).contains(&code) {
        return Some(char::from(b'0' + (code - KeyCode::Key0 as u32) as u8).to_string());
    }
    if (KeyCode::F1 as u32..=KeyCode::F15 as u32).contains(&code) {
        return Some(format!("F{}", code - KeyCode::F1 as u32 + 1));
    }
    let name = match keycode {
        KeyCode::Backspace => "BACK",
        KeyCode::Tab => "TAB",
        KeyCode::Enter | KeyCode::KpEnter => "RETURN",
        KeyCode::Escape => "ESCAPE",
        KeyCode::LeftShift | KeyCode::RightShift => "SHIFT",
        KeyCode::LeftControl | KeyCode::RightControl => "CTRL",
        KeyCode::LeftAlt | KeyCode::RightAlt => "ALT",
        KeyCode::Pause => "PAUSE",
        KeyCode::PageUp => "PAGEUP",
        KeyCode::PageDown => "PAGEDOWN",
        KeyCode::End => "END",
        KeyCode::Home => "HOME",
        KeyCode::PrintScreen => "PRINTSCREEN",
        KeyCode::Insert => "INSERT",
        KeyCode::Delete => "DELETE",
        KeyCode::Up => "UP",
        KeyCode::Down => "DOWN",
        KeyCode::Left => "LEFT",
        KeyCode::Right => "RIGHT",
        KeyCode::NumLock => "NUMLOCK",
        KeyCode::ScrollLock => "SCROLLLOCK",
        KeyCode::Space => " ",
        KeyCode::Semicolon => ";",
        KeyCode::Equal | KeyCode::KpAdd => "+",
        KeyCode::Comma => ",",
        KeyCode::Minus | KeyCode::KpSubtract => "-",
        KeyCode::Period => ".",
        KeyCode::Slash => "/",
        KeyCode::GraveAccent => "`",
        KeyCode::LeftBracket => "[",
        KeyCode::Backslash => "\\",
        KeyCode::RightBracket => "]",
        KeyCode::Apostrophe => "'",
        KeyCode::Kp0 => "0",
        _ => return None,
    };
    Some(name.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shortcuts_do_not_type_characters() {
        let mods = |ctrl, alt, logo| KeyMods { shift: false, ctrl, alt, logo };
        let mut input = InputCollector::default();
        input.char_event('v', mods(true, false, false), false); // Ctrl+V
        input.char_event('v', mods(false, false, true), false); // Cmd+V
        input.char_event('@', mods(true, true, false), false); // AltGr+2 on ABNT
        input.char_event('a', mods(false, false, false), false);
        let typed: Vec<_> = input.events.iter().filter_map(|e| match e {
            InputEvent::Char(c) => Some(c.as_str()),
            _ => None,
        }).collect();
        assert_eq!(typed, ["@", "a"]);
    }

    #[test]
    fn key_names_match_simplegraphic() {
        assert_eq!(key_name(KeyCode::U).as_deref(), Some("u"));
        assert_eq!(key_name(KeyCode::Key7).as_deref(), Some("7"));
        assert_eq!(key_name(KeyCode::F12).as_deref(), Some("F12"));
        assert_eq!(key_name(KeyCode::LeftControl).as_deref(), Some("CTRL"));
        assert_eq!(key_name(KeyCode::Equal).as_deref(), Some("+"));
        assert_eq!(key_name(KeyCode::F20), None);
    }
}
