//! `ReadWebPage(url, script)`: runs the resking-browser helper next to the executable and waits
//! for it (call it from a sub-script). Returns the text the page script posted, or nil and a
//! message for the user ("cancelled" when the window was closed).

use std::process::{Command, Stdio};

use mlua::Lua;

pub fn register(lua: &Lua) -> mlua::Result<()> {
    let read = lua.create_function(|_, (url, script): (String, String)| Ok(read(&url, &script)))?;
    lua.globals().set("ReadWebPage", read)
}

fn read(url: &str, script: &str) -> (Option<String>, Option<String>) {
    match run(url, script) {
        Ok(text) => (Some(text), None),
        Err(message) => (None, Some(message)),
    }
}

fn run(url: &str, script: &str) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|err| err.to_string())?;
    let helper = exe.with_file_name(format!("resking-browser{}", std::env::consts::EXE_SUFFIX));
    let output = Command::new(&helper)
        .args([url, script])
        .stdin(Stdio::null())
        .output()
        .map_err(|err| format!("Could not open the browser window ({}): {err}", helper.display()))?;
    match output.status.code() {
        Some(0) => Ok(String::from_utf8_lossy(&output.stdout).into_owned()),
        Some(2) => Err("cancelled".into()),
        _ => Err(failure_message(&String::from_utf8_lossy(&output.stderr))),
    }
}

fn failure_message(stderr: &str) -> String {
    let stderr = stderr.trim();
    if cfg!(target_os = "linux") && stderr.contains("error while loading shared libraries") {
        return "The browser window needs WebKitGTK 4.1. Install it, then try again: \
                Ubuntu/Debian: sudo apt install libwebkit2gtk-4.1-0; Fedora: sudo dnf install webkit2gtk4.1; \
                Arch: sudo pacman -S webkit2gtk-4.1."
            .into();
    }
    if cfg!(windows) && stderr.to_lowercase().contains("webview2") {
        return format!("The browser window needs Microsoft Edge WebView2 (install it from Microsoft's site): {stderr}");
    }
    format!("The browser window failed: {stderr}")
}
