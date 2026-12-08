mod browser;
mod api;
mod dds;
mod font;
mod host;
mod http;
mod input;
mod install;
mod selfupdate;
mod socket;
mod subscript;
mod ttf;

use std::path::Path;

use macroquad::color::Color;
use macroquad::input::utils::{register_input_subscriber, repeat_all_miniquad_input};
use macroquad::input::{is_quit_requested, prevent_quit};
use macroquad::miniquad::window;
use macroquad::window::{Conf, clear_background, next_frame};
use mlua::{IntoLuaMulti, Lua, LuaOptions, MultiValue, StdLib, Value};

use host::Host;
use input::{InputCollector, InputEvent};
use subscript::Event;

pub use install::{App, POE1, POE2};
use install::{InstallTask, Prepared};

const PRELUDE: &str = include_str!("prelude.lua");
const SHARED: &str = include_str!("shared.lua");

pub fn window_conf(app: &App) -> Conf {
    // Dev aid: POB_WINDOW=1280x720 opens the window at that size, to check small screens.
    let (window_width, window_height) = std::env::var("POB_WINDOW")
        .ok()
        .and_then(|size| {
            let (w, h) = size.split_once('x')?;
            Some((w.trim().parse().ok()?, h.trim().parse().ok()?))
        })
        .unwrap_or((1600, 900));
    Conf {
        window_title: app.title.to_string(),
        window_width,
        window_height,
        window_resizable: true,
        high_dpi: true,
        icon: window_icon(app.icon),
        ..Default::default()
    }
}

fn window_icon(png: &[u8]) -> Option<macroquad::miniquad::conf::Icon> {
    use image::imageops::{FilterType, resize};
    let image = image::load_from_memory(png).ok()?.to_rgba8();
    let pixels = |size: u32| resize(&image, size, size, FilterType::Lanczos3).into_raw();
    Some(macroquad::miniquad::conf::Icon {
        small: pixels(16).try_into().ok()?,
        medium: pixels(32).try_into().ok()?,
        big: pixels(64).try_into().ok()?,
    })
}

/// Calls a SimpleGraphic callback (OnInit, OnFrame, ...). Errors are reported, not fatal,
/// matching PoB's own expectation that it wraps its work in PCall.
fn dispatch(lua: &Lua, name: &str, args: impl IntoLuaMulti) -> Option<MultiValue> {
    let call = || -> mlua::Result<MultiValue> {
        let dispatcher: mlua::Function = lua.globals().get("__sg_dispatch")?;
        let mut args = args.into_lua_multi(lua)?;
        args.push_front(Value::String(lua.create_string(name)?));
        dispatcher.call(args)
    };
    match call() {
        Ok(value) => Some(value),
        Err(err) => {
            eprintln!("--- SCRIPT ERROR in {name} ---\n{err}");
            None
        }
    }
}

/// Environment shared by the main state and sub-script states: HTTP, module stand-ins,
/// and PoB's pure-Lua libraries (dkjson, xml, sha1...) on the module path.
pub fn setup_shared(lua: &Lua, lua_lib_dir: &Path) -> mlua::Result<()> {
    http::register(lua)?;
    browser::register(lua)?;
    socket::register(lua)?;
    lua.load(SHARED).set_name("@shared.lua").exec()?;
    let package: mlua::Table = lua.globals().get("package")?;
    let path: String = package.get("path")?;
    let lib = lua_lib_dir.to_string_lossy().replace('\\', "/");
    package.set("path", format!("{path};{lib}/?.lua;{lib}/?/init.lua"))
}

/// The reskin layer (reskin/*.lua), embedded in the binary.
const RESKIN_MODULES: [(&str, &str); 45] = [
    ("reskin.palette", include_str!("../reskin/palette.lua")),
    ("reskin.metrics", include_str!("../reskin/metrics.lua")),
    ("reskin.theme", include_str!("../reskin/theme.lua")),
    ("reskin.guide", include_str!("../reskin/guide.lua")),
    ("reskin.assumptions", include_str!("../reskin/assumptions.lua")),
    ("reskin.sidebar", include_str!("../reskin/sidebar.lua")),
    ("reskin.style", include_str!("../reskin/style.lua")),
    ("reskin.controls", include_str!("../reskin/controls.lua")),
    ("reskin.overview", include_str!("../reskin/overview.lua")),
    ("reskin.trade", include_str!("../reskin/trade.lua")),
    ("reskin.release", include_str!("../reskin/release.lua")),
    ("reskin.shell", include_str!("../reskin/shell.lua")),
    ("reskin.sources", include_str!("../reskin/sources.lua")),
    ("reskin.popover", include_str!("../reskin/popover.lua")),
    ("reskin.stats", include_str!("../reskin/stats.lua")),
    ("reskin.items", include_str!("../reskin/items.lua")),
    ("reskin.ui", include_str!("../reskin/ui.lua")),
    ("reskin.skills", include_str!("../reskin/skills.lua")),
    ("reskin.assumptions_tab", include_str!("../reskin/assumptions_tab.lua")),
    ("reskin.jewels", include_str!("../reskin/jewels.lua")),
    ("reskin.timeless", include_str!("../reskin/timeless.lua")),
    ("reskin.cluster_layout", include_str!("../reskin/cluster_layout.lua")),
    ("reskin.trial", include_str!("../reskin/trial.lua")),
    ("reskin.jewel_preview", include_str!("../reskin/jewel_preview.lua")),
    ("reskin.framed", include_str!("../reskin/framed.lua")),
    ("reskin.sharing", include_str!("../reskin/sharing.lua")),
    ("reskin.poe2", include_str!("../reskin/poe2.lua")),
    ("reskin.mainskill", include_str!("../reskin/mainskill.lua")),
    ("reskin.minions", include_str!("../reskin/minions.lua")),
    ("reskin.spectre_library", include_str!("../reskin/spectre_library.lua")),
    ("reskin.loadouts", include_str!("../reskin/loadouts.lua")),
    ("reskin.buildlist", include_str!("../reskin/buildlist.lua")),
    ("reskin.focus", include_str!("../reskin/focus.lua")),
    ("reskin.guide_compare", include_str!("../reskin/guide_compare.lua")),
    ("reskin.notes", include_str!("../reskin/notes.lua")),
    ("reskin.art", include_str!("../reskin/art.lua")),
    ("reskin.runes", include_str!("../reskin/runes.lua")),
    ("reskin.maxroll", include_str!("../reskin/maxroll.lua")),
    ("reskin.treeinfo", include_str!("../reskin/treeinfo.lua")),
    ("reskin.mobalytics", include_str!("../reskin/mobalytics.lua")),
    ("reskin.maxroll_poe2", include_str!("../reskin/maxroll_poe2.lua")),
    ("reskin.art_poe1", include_str!("../reskin/art_poe1.lua")),
    ("reskin.art_poe2", include_str!("../reskin/art_poe2.lua")),
    ("reskin.finder", include_str!("../reskin/finder.lua")),
    ("reskin.gem_picker", include_str!("../reskin/gem_picker.lua")),
];
const RESKIN_INIT: &str = include_str!("../reskin/init.lua");

/// Loads the reskin on top of PoB. A failure leaves plain PoB running. `POB_RESKIN=0` skips it.
fn load_reskin(lua: &Lua) {
    if std::env::var("POB_RESKIN").is_ok_and(|v| v == "0") {
        return;
    }
    let load = || -> mlua::Result<()> {
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package")?.get("preload")?;
        for (name, source) in RESKIN_MODULES {
            let path = format!("@reskin/{}.lua", name.trim_start_matches("reskin."));
            preload.set(name, lua.load(source).set_name(path).into_function()?)?;
        }
        lua.load(RESKIN_INIT).set_name("@reskin/init.lua").exec()
    };
    if let Err(err) = load() {
        eprintln!("--- reskin failed to load, running plain PoB ---\n{err}");
    }
}

fn boot(script_dir: &Path, runtime_dir: &Path, game: &'static str) -> mlua::Result<Lua> {
    // SAFETY: PoB expects the full standard library, including the `jit` and `ffi` modules,
    // exactly like SimpleGraphic's luaL_openlibs.
    let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
    lua.set_app_data(Host::new(script_dir.to_path_buf(), runtime_dir.to_path_buf()));
    api::register(&lua)?;
    // Which game this app runs ("poe1" or "poe2"), for the reskin's per-game behaviour.
    lua.globals().set("GetGame", lua.create_function(move |_, ()| Ok(game))?)?;
    setup_shared(&lua, &runtime_dir.join("lua"))?;
    lua.load(PRELUDE).set_name("@prelude.lua").exec()?;

    // As SimpleGraphic: arg[0] is the script, arg[1..] the command line. PoB reads arg[1] as a
    // build link to import (pob:// handler), so the script path must not land there.
    let arg = lua.create_sequence_from(std::env::args().skip(1))?;
    arg.raw_set(0, script_dir.join("Launch.lua").to_string_lossy().into_owned())?;
    lua.globals().set("arg", arg)?;
    // loadfile skips Launch.lua's leading "#@ SimpleGraphic" line, as luaL_loadfile does.
    lua.load(r#"assert(loadfile("Launch.lua"))()"#).set_name("@boot").exec()?;
    dispatch(&lua, "OnInit", ());
    load_reskin(&lua);
    // Dev aid: POB_DEV_SCRIPT=file.lua runs a script after startup (automated checks).
    if let Ok(path) = std::env::var("POB_DEV_SCRIPT") {
        lua.load(std::fs::read_to_string(&path)?).set_name(format!("@{path}")).exec()?;
    }
    Ok(lua)
}

/// Delivers sub-script calls and results to the main script (ui_subscript.cpp SubScriptFrame).
fn pump_subscripts(lua: &Lua) {
    let events = lua.app_data_mut::<Host>().expect("host").subscripts.drain();
    for (id, event) in events {
        match event {
            Event::Call { name, args, reply } => {
                let args = subscript::to_lua(lua, args).unwrap_or_default();
                let results = dispatch(lua, "OnSubCall", (name, args));
                if let Some(reply) = reply {
                    let _ = reply.send(results.map(subscript::to_vals).unwrap_or_default());
                }
            }
            Event::Finished(values) => {
                let values = subscript::to_lua(lua, values).unwrap_or_default();
                dispatch(lua, "OnSubFinished", (id, values));
            }
            Event::Failed(message) => {
                dispatch(lua, "OnSubError", (id, message));
            }
        }
    }
}

fn handle_input(lua: &Lua, collector: &mut InputCollector) {
    {
        let mut host = lua.app_data_mut::<Host>().expect("host");
        // Dev aid: POB_CURSOR=x,y pins the cursor (in window pixels) to check hover states.
        host.cursor = std::env::var("POB_CURSOR")
            .ok()
            .and_then(|pos| {
                let (x, y) = pos.split_once(',')?;
                Some((x.trim().parse().ok()?, y.trim().parse().ok()?))
            })
            .unwrap_or(collector.cursor);
    }
    for event in collector.events.drain(..) {
        match event {
            InputEvent::KeyDown { key, double_click } => {
                lua.app_data_mut::<Host>().expect("host").held_keys.insert(key.clone());
                dispatch(lua, "OnKeyDown", (key, double_click));
            }
            InputEvent::KeyUp(key) => {
                lua.app_data_mut::<Host>().expect("host").held_keys.remove(&key);
                dispatch(lua, "OnKeyUp", key);
            }
            InputEvent::FocusLost => {
                let held = std::mem::take(&mut lua.app_data_mut::<Host>().expect("host").held_keys);
                for key in held {
                    dispatch(lua, "OnKeyUp", key);
                }
            }
            InputEvent::Char(ch) => {
                dispatch(lua, "OnChar", ch);
            }
        }
    }
}

fn render_frame(lua: &Lua) {
    {
        let mut host = lua.app_data_mut::<Host>().expect("host");
        host.scale = match host.dpi_override_percent {
            0 => window::dpi_scale(),
            percent => percent as f32 / 100.0,
        };
        host.sink.begin_frame(window::screen_size());
    }
    dispatch(lua, "OnFrame", ());
    let mut host = lua.app_data_mut::<Host>().expect("host");
    let background = host.clear_color;
    clear_background(Color::new(background[0], background[1], background[2], background[3]));
    host.sink.flush(background);
}

/// Dev aid for checking rendering without a person at the screen:
/// `POB_SCREENSHOT=out.png` saves frame `POB_SCREENSHOT_FRAME` (default 120) and exits.
fn screenshot_due(frame: u32) -> Option<String> {
    let path = std::env::var("POB_SCREENSHOT").ok()?;
    let target = std::env::var("POB_SCREENSHOT_FRAME").ok().and_then(|f| f.parse().ok()).unwrap_or(120);
    (frame == target).then_some(path)
}

fn save_screenshot(path: &str) {
    let shot = macroquad::texture::get_screen_data();
    let (w, h) = (shot.width as usize, shot.height as usize);
    // GL rows are bottom-up.
    let rows: Vec<u8> = shot.bytes.chunks(w * 4).rev().flatten().copied().collect();
    let result = image::RgbaImage::from_raw(w as u32, h as u32, rows).map(|img| img.save(path));
    match result {
        Some(Ok(())) => eprintln!("screenshot saved to {path}"),
        Some(Err(err)) => eprintln!("screenshot failed: {err}"),
        None => eprintln!("screenshot failed: unexpected buffer size"),
    }
}

/// Asks the script whether it may close (unsaved builds prompt), like ui_main_c::CanExit.
fn can_exit(lua: &Lua) -> bool {
    let answer = dispatch(lua, "CanExit", ());
    !matches!(answer.as_ref().and_then(|values| values.front()), Some(Value::Boolean(false)))
}

fn draw_install_screen(app: &App, task: &InstallTask, error: Option<&str>) {
    use macroquad::color::{GRAY, LIGHTGRAY, RED, WHITE};
    use macroquad::shapes::{draw_rectangle, draw_rectangle_lines};
    use macroquad::text::draw_text;
    use macroquad::window::{screen_height, screen_width};

    clear_background(Color::new(0.05, 0.05, 0.06, 1.0));
    let bar_width = (screen_width() * 0.6).min(640.0);
    let (x, y) = ((screen_width() - bar_width) / 2.0, screen_height() / 2.0);
    draw_text(format!("Installing {}", app.title), x, y - 40.0, 30.0, WHITE);
    if let Some(error) = error {
        draw_text("Installation failed:", x, y, 24.0, RED);
        draw_text(error, x, y + 30.0, 20.0, LIGHTGRAY);
        draw_text("Close this window and try again.", x, y + 60.0, 20.0, GRAY);
        return;
    }
    let progress = task.progress();
    draw_rectangle_lines(x, y, bar_width, 24.0, 2.0, GRAY);
    draw_rectangle(x + 3.0, y + 3.0, (bar_width - 6.0) * progress, 18.0, Color::new(0.78, 0.6, 0.25, 1.0));
    draw_text(format!("{:.0}%", progress * 100.0), x, y + 54.0, 22.0, LIGHTGRAY);
    draw_text(format!("Copying files to {}", task.data.display()), x, y + 82.0, 18.0, GRAY);
}

/// What the loading screen draws: the app icon and the reskin's fonts.
struct LoadingScreen {
    icon: macroquad::texture::Texture2D,
    title_font: Option<macroquad::text::Font>,
    text_font: Option<macroquad::text::Font>,
}

impl LoadingScreen {
    fn new(app: &App) -> Self {
        use macroquad::text::load_ttf_font_from_bytes;
        Self {
            icon: macroquad::texture::Texture2D::from_file_with_format(app.icon, None),
            title_font: load_ttf_font_from_bytes(host::TTF_FONTS[2]).ok(),
            text_font: load_ttf_font_from_bytes(host::TTF_FONTS[0]).ok(),
        }
    }

    fn draw(&self, app: &App) {
        use macroquad::text::{TextParams, draw_text_ex, measure_text};
        use macroquad::texture::{DrawTextureParams, draw_texture_ex};
        use macroquad::window::{screen_height, screen_width};

        // The reskin's palette (palette.lua: ground, text, faint).
        clear_background(Color::from_rgba(0x0D, 0x0F, 0x12, 255));
        let (cx, cy) = (screen_width() / 2.0, screen_height() / 2.0);
        let size = 96.0;
        let params = DrawTextureParams { dest_size: Some(macroquad::math::vec2(size, size)), ..Default::default() };
        draw_texture_ex(&self.icon, cx - size / 2.0, cy - size - 30.0, macroquad::color::WHITE, params);
        let centered = |text: &str, y: f32, font: Option<&macroquad::text::Font>, font_size: u16, color: Color| {
            let width = measure_text(text, font, font_size, 1.0).width;
            draw_text_ex(text, cx - width / 2.0, y, TextParams { font, font_size, color, ..Default::default() });
        };
        centered(app.title, cy + 14.0, self.title_font.as_ref(), 34, Color::from_rgba(0xE6, 0xE8, 0xEB, 255));
        centered("Loading...", cy + 50.0, self.text_font.as_ref(), 20, Color::from_rgba(0x8B, 0x92, 0x9C, 255));
    }

    /// Boot runs on this thread and takes seconds, during which the window would otherwise stay
    /// black. Drawn twice so both swap buffers hold it.
    async fn show(&self, app: &App) {
        for _ in 0..2 {
            self.draw(app);
            next_frame().await;
        }
    }
}

/// First run of a read-only install (or a newer bundle): copy PoB's files with a progress
/// screen. On failure the error stays on screen until the window is closed.
async fn install_with_progress(app: &App, install: install::Install) -> Option<install::Layout> {
    let mut task = install.start();
    let mut error = None;
    let mut frame: u32 = 0;
    loop {
        if error.is_none() {
            match task.poll() {
                Some(Ok(layout)) => return Some(layout),
                Some(Err(err)) => error = Some(err.to_string()),
                None => {}
            }
        }
        draw_install_screen(app, &task, error.as_deref());
        frame += 1;
        if let Some(path) = screenshot_due(frame) {
            save_screenshot(&path);
            return None;
        }
        next_frame().await;
    }
}

/// Runs one app; called from each binary's macroquad main.
pub async fn run(app: &App) {
    selfupdate::init(app.name, app.game);
    let layout = match install::prepare(app) {
        Ok(Prepared::Ready(layout)) => layout,
        Ok(Prepared::NeedsInstall(install)) => match install_with_progress(app, install).await {
            Some(layout) => layout,
            None => return,
        },
        Err(err) => {
            eprintln!("cannot prepare PoB files: {err}");
            return;
        }
    };
    let (script_dir, runtime_dir) = (layout.script_dir, layout.runtime_dir);
    if let Err(err) = std::env::set_current_dir(&script_dir) {
        eprintln!("cannot open {}: {err}", script_dir.display());
        return;
    }

    prevent_quit();
    let subscriber = register_input_subscriber();
    let mut collector = InputCollector::default();
    let loading = LoadingScreen::new(app);

    'restart: loop {
        loading.show(app).await;
        let lua = match boot(&script_dir, &runtime_dir, app.game) {
            Ok(lua) => lua,
            Err(err) => {
                eprintln!("--- SCRIPT ERROR during startup ---\n{err}");
                return;
            }
        };
        let mut frame: u32 = 0;
        loop {
            pump_subscripts(&lua);
            repeat_all_miniquad_input(&mut collector, subscriber);
            handle_input(&lua, &mut collector);
            render_frame(&lua);
            frame += 1;
            if let Some(path) = screenshot_due(frame) {
                save_screenshot(&path);
                return;
            }

            let (restart, exit) = {
                let host = lua.app_data_ref::<Host>().expect("host");
                // A runtime update applied in-process exits the script; come back up instead.
                let updated = host.exit_requested && host.restart_after_exit;
                (host.restart_requested || updated, host.exit_requested && !updated)
            };
            // With the app's own update ready, a restart (PoB's update) becomes: install it and
            // start the new executable, which loads PoB's updated files.
            let app_update = restart && selfupdate::relaunch_requested();
            if exit || app_update || (is_quit_requested() && can_exit(&lua)) {
                dispatch(&lua, "OnExit", ());
                selfupdate::apply_on_exit();
                return;
            }
            next_frame().await;
            if restart {
                dispatch(&lua, "OnExit", ());
                continue 'restart;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prelude_helpers_behave_like_simplegraphic() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        setup_shared(&lua, Path::new(".")).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        lua.load(
            r#"
            local utf8 = require("lua-utf8")
            assert(utf8.reverse("a·b") == "b·a")
            assert(utf8.sub("·12", 2) == "12")
            assert(utf8.sub("héllo", 2, 3) == "él")
            assert(utf8.next("aé", 2, 1) == nil)
            assert(utf8.next("aéb", 2, 1) == 4)
            assert(utf8.next("aéb", 4, -1) == 2)

            local err, a, b, c = PCall(function(x) return x, nil, 3 end, 1)
            assert(err == nil and a == 1 and b == nil and c == 3)
            local failure = PCall(function() error("boom") end)
            assert(failure:match("boom") and failure:match("traceback"))

            assert(StripEscapes("^1red ^xFF00FFpink ^plain") == "red pink ^plain")
            "#,
        )
        .exec()
        .unwrap();
    }

    /// Serves one canned HTTP response on a local port and returns the URL.
    fn serve_once(response: &'static str) -> String {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/path", listener.local_addr().unwrap());
        std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = [0u8; 4096];
            let _ = stream.read(&mut request);
            stream.write_all(response.as_bytes()).unwrap();
        });
        url
    }

    #[test]
    fn lcurl_shim_downloads_like_pob() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        setup_shared(&lua, Path::new(".")).unwrap();
        let url = serve_once("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-Test: yes\r\n\r\nhello");
        lua.globals().set("url", url).unwrap();
        lua.load(
            r#"
            local curl = require("lcurl.safe")
            local easy = curl.easy()
            local header, body = "", ""
            easy:setopt_url(url)
            easy:setopt(curl.OPT_ACCEPT_ENCODING, "")
            easy:setopt_headerfunction(function(data) header = header .. data return true end)
            easy:setopt_writefunction(function(data) body = body .. data return true end)
            local _, err = easy:perform()
            assert(err == nil, tostring(err))
            assert(easy:getinfo(curl.INFO_RESPONSE_CODE) == 200)
            assert(body == "hello", body)
            assert(header:match("x%-test: yes"), header)
            assert(easy:escape("a b/c") == "a%20b%2Fc")

            local failing = curl.easy()
            failing:setopt_url("http://127.0.0.1:1/unreachable")
            local ok, failure = failing:perform()
            assert(ok == nil and failure:msg() ~= "")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn socket_shim_serves_oauth_style_callback() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        setup_shared(&lua, Path::new(".")).unwrap();
        let port: u16 = lua
            .load(r#"server = require("socket").tcp4() assert(server:bind("127.0.0.1", 0)) server:listen(1) local _, port = server:getsockname() return port"#)
            .eval()
            .unwrap();
        let browser = std::thread::spawn(move || {
            use std::io::{Read, Write};
            let mut stream = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
            stream.write_all(b"GET /?code=abc HTTP/1.1\r\nHost: x\r\n\r\n").unwrap();
            let mut reply = String::new();
            stream.read_to_string(&mut reply).unwrap();
            reply
        });
        lua.load(
            r#"
            server:settimeout(5)
            local client = assert(server:accept())
            client:settimeout(5)
            local line = client:receive("*l")
            assert(line == "GET /?code=abc HTTP/1.1", line)
            client:send("HTTP/1.1 200 OK\r\n\r\ndone")
            client:close()
            server:settimeout(0.1)
            local none, err = server:accept()
            assert(none == nil and err == "timeout")
            server:close()
            "#,
        )
        .exec()
        .unwrap();
        assert!(browser.join().unwrap().ends_with("done"));
    }

    #[test]
    fn overview_model_reads_both_games_outputs() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        setup_shared(&lua, Path::new(".")).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local overview = require("reskin.overview")
            -- PoE1-style CI caster (values from a real build)
            local poe1 = overview.model({
                TotalDPS = 38734524.9, IgniteDPS = 88954, CombinedDPS = 38823478.9, AverageHit = 4526912.3,
                Speed = 8.56, CritChance = 81.17, CritMultiplier = 4.76, TotalEHP = 147012,
                PhysicalMaximumHitTaken = 10056, FireMaximumHitTaken = 42706, ColdMaximumHitTaken = 49943,
                LightningMaximumHitTaken = 43981, ChaosMaximumHitTaken = math.huge,
                FireResist = 75, ColdResist = 80, LightningResist = 76, FireResistOverCap = 37,
                ColdResistOverCap = 91, LightningResistOverCap = 54, EnergyShield = 7242, Life = 1,
                ManaPerSecondCost = 111.23, ManaRegenRecovery = 89, ManaUnreserved = 111, Mana = 895,
            }, { skillName = "Ethereal Knives", isAttack = false, chaosInoculation = true, assumptions = { "Power Charges" } })
            assert(#poe1.damage.parts == 2 and poe1.damage.parts[2].label == "from ignite")
            assert(poe1.damage.tiles[2].label == "casts per second")
            local kinds = {}
            for _, item in ipairs(poe1.insights) do kinds[#kinds + 1] = item.kind .. ":" .. item.title end
            local joined = table.concat(kinds, "|")
            assert(joined:find("Physical hits are your weak spot", 1, true), joined)
            assert(joined:find("drains mana", 1, true), joined)
            assert(joined:find("Life is 1", 1, true), joined)
            assert(not joined:find("resistance is", 1, true), joined)
            assert(poe1.defense.hits[1].weak and not poe1.defense.hits[2].weak)
            assert(poe1.defense.tiles[2].label == "Energy shield")
            assert(poe1.insights[1].kind == "bad" and poe1.insights[#poe1.insights].kind == "info")

            -- Minion build: the player's own damage is ~0, the minions' is what matters.
            local minion = overview.model({ TotalDPS = 0.2, Minion = { TotalDPS = 250000, Speed = 2.5, AverageHit = 100000 }, FullDPS = 900000 },
                { isAttack = true, assumptions = {} })
            assert(minion.damage.total == 250000 and minion.damage.label:find("minion"), minion.damage.label)
            assert(minion.damage.fullDPS == 900000)

            local summary = overview.summaryText(poe1, { className = "Elementalist", level = 100 })
            assert(summary:find("Ethereal Knives (Elementalist, level 100)", 1, true), summary)
            assert(summary:find("Damage: 38.8M per second", 1, true), summary)
            assert(summary:find("Resistances: 75 / 80 / 76 / immune (elements capped, chaos immune)", 1, true), summary)

            -- PoE2-style fresh character: uncapped resists, Spirit, attack skill
            local poe2 = overview.model({
                TotalDPS = 0.4, Speed = 1.65, FireResist = -50, ColdResist = -50, LightningResist = -50,
                Life = 65, Spirit = 100, SpiritUnreserved = 100, Mana = 50, ManaUnreserved = 50,
                HitChance = 80, ManaCost = 60, SpiritUnreserved = -15, ChaosResist = -30, EffectiveSpellSuppressionChance = 72,
            }, { skillName = "Punch", isAttack = true, assumptions = {}, warnings = { "You have too many passive points allocated" }, emptySlots = { "Gloves", "Boots" } })
            assert(poe2.damage.tiles[2].label == "attacks per second")
            local titles = {}
            for _, item in ipairs(poe2.insights) do titles[#titles + 1] = item.kind .. ":" .. item.title end
            local all = table.concat(titles, "|")
            assert(all:find("bad:You miss 20% of your attacks", 1, true), all)
            assert(all:find("bad:You can't afford your skill", 1, true), all)
            assert(all:find("bad:Too many passive points", 1, true), all)
            assert(all:find("warn:2 gear slots are empty", 1, true), all)
            assert(all:find("bad:You reserve more spirit than you have", 1, true), all)
            assert(all:find("info:Chaos resistance is -30%", 1, true), all)
            assert(all:find("warn:Spell suppression is 72%", 1, true), all)
            local resistWarnings = 0
            for _, item in ipairs(poe2.insights) do
                if item.title:find("^Fire resistance is") or item.title:find("^Cold resistance is") or item.title:find("^Lightning resistance is") then resistWarnings = resistWarnings + 1 end
            end
            assert(resistWarnings == 3)
            local hasSpirit = false
            for _, row in ipairs(poe2.resources) do hasSpirit = hasSpirit or row[1] == "Spirit" end
            assert(hasSpirit)

            local theme = require("reskin.theme")
            assert(theme.number(38823478.9) == "38.8M" and theme.number(147012) == "147k")
            assert(theme.number(10056) == "10,056" and theme.number(0.4) == "0.4" and theme.number(math.huge) == "infinite" and theme.number(0/0) == "-" and theme.finite(math.huge) == 0)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn trade_query_follows_choices() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let lua_libs = Path::new(env!("CARGO_MANIFEST_DIR")).join("upstream/poe1/runtime/lua");
        setup_shared(&lua, &lua_libs).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            package.loaded["Classes.TradeHelpers"] = { B64GzipEncode = function(json) return "GZ" .. #json end }
            package.loaded["Classes.CompareBuySimilar"] = {}
            local trade = require("reskin.trade")
            local item = { baseName = "Imperial Staff", name = "Empyrean Weaver" }
            local state = {
                item = item, strictness = 80, leagueIndex = 1, baseIndex = 1, links = 6, requireLinks = true,
                bases = { { label = "Imperial Staff", exact = true }, { label = "Any staff", category = "weapon.staff" } },
                entries = {
                    { checked = true, tradeIds = { "explicit.stat_1" }, value = 136 },
                    { checked = true, tradeIds = { "explicit.stat_2" }, value = 10, invert = true },
                    { checked = true, tradeIds = { "implicit.a", "implicit.b" }, value = 25 },
                    { checked = false, tradeIds = { "explicit.stat_3" }, value = 39 },
                },
            }
            local q = trade.query(state).query
            assert(q.type == "Imperial Staff" and q.filters.socket_filters.filters.links.min == 6)
            local filters = q.stats[1].filters
            assert(#filters == 2, #filters)
            assert(filters[1].value.min == 109, filters[1].value.min) -- round(136 * 0.8)
            assert(filters[2].value.max == -8 and filters[2].value.min == nil) -- inverted stat
            assert(q.stats[2].type == "count" and #q.stats[2].filters == 2) -- ambiguous ids
            state.baseIndex, state.requireLinks = 2, false
            q = trade.query(state).query
            assert(q.type == nil and q.filters.type_filters.filters.category.option == "weapon.staff")
            assert(q.filters.socket_filters == nil)
            state.entries[1].minOverride = 120
            q = trade.query(state).query
            assert(q.stats[1].filters[1].value.min == 120)
            assert(trade.minimum(state.entries[1], 80) == 120 and trade.minimum(state.entries[4], 50) == 20)
            assert(trade.minimum({ value = 2 }, 80) == 2 and trade.minimum({ value = -10 }, 80) == -8)
            assert(trade.url(state):match("^https://www%.pathofexile%.com/trade/search/Standard%?q=%%7B%%22query%%22"), trade.url(state))
            -- Focus: what the search weighs. A resistance falling off its cap always leads.
            local hit = { losses = { damage = 0.10, defense = 0.01 } }
            local armour = { losses = { damage = 0, defense = 0.06 } }
            local resist = { losses = { damage = 0, defense = 0.005, uncapped = "Fire" } }
            local charm = { unmeasured = true, weight = 0, matters = true, checked = true }
            local focused = { item = item, entries = { hit, armour, resist, charm } }
            trade.setFocus(focused, "balanced")
            assert(focused.entries[1] == charm and focused.entries[2] == resist and focused.entries[3] == hit)
            assert(hit.impact == "-10% damage" and armour.checked)
            trade.setFocus(focused, "survival")
            assert(focused.entries[3] == armour and hit.impact == "-1% defense" and not hit.checked)
            trade.setFocus(focused, "damage")
            assert(armour.impact == "no effect on your build" and not armour.checked and resist.weight == 1)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn maxroll_links_and_mod_rolls() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            package.loaded["dkjson"] = {}
            local maxroll = require("reskin.maxroll")
            assert(select(2, maxroll.parse("https://maxroll.gg/poe2/planner/lo2p80kj")) == "lo2p80kj")
            assert(maxroll.parse(" https://maxroll.gg/poe2/build-guides/some-guide ") == "guide")
            assert(maxroll.parse("https://pobb.in/abc") == nil)
            local function fill(line, rolls) return maxroll.fillRanges(line, rolls, {}) end
            assert(fill("+(85-99) to maximum Life", { 92 }) == "+92 to maximum Life")
            -- Each range takes the roll inside it, whatever their order.
            assert(fill("Adds (10-15) to (30-40) Fire Damage", { 35, 12 }) == "Adds 12 to 35 Fire Damage")
            -- No roll fits: the middle of the range.
            assert(fill("(20-30)% increased Spell Damage", {}) == "25% increased Spell Damage")
            -- Without GetGame the modules act as in the PoE1 app: PoE1 guide links only.
            assert(select(2, maxroll.parse("https://maxroll.gg/poe/build-guides/carrion-golems")) == "carrion-golems")
            assert(maxroll.parse("https://maxroll.gg/poe/pob/lz4pi0lj") == nil)
            local mobalytics = require("reskin.mobalytics")
            assert(mobalytics.isLink(" https://mobalytics.gg/poe/builds/winter-orb-occultist-witch "))
            assert(not mobalytics.isLink("https://mobalytics.gg/poe-2/builds/deadrabbit-grenades-gemling-league-starter"))
            assert(not mobalytics.isLink("eNrtPWlz2ziyn0e"))
            -- The guide's text goes before the author's notes, or in a new Notes element.
            local withNotes = maxroll.withGuideNotes("<PathOfBuilding><Notes>mine</Notes></PathOfBuilding>", "guide & more")
            assert(withNotes:find("<Notes>guide &amp; more\n\n", 1, true) and withNotes:find("\nmine</Notes>", 1, true), withNotes)
            assert(maxroll.withGuideNotes("<PathOfBuilding2></PathOfBuilding2>", "g") == "<PathOfBuilding2><Notes>g</Notes></PathOfBuilding2>")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn sidebar_titles_and_guide_ordering() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        setup_shared(&lua, Path::new(".")).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local sidebar = require("reskin.sidebar")
            local lines = {
                { height = 16, "^7Average Hit:", "^71000" },
                { height = 16, "^7Hit DPS:", "^72000" },
                { height = 10 },
                { height = 16, "^xE05030Strength:", "^775" },
                { height = 10 },
                { height = 14, align = "CENTER_X", x = 140, "^xFF0000Some warning" },
                { height = 16, "^7Fire Resistance:", "^775%" },
            }
            local titled = sidebar.addTitles(lines)
            local titles = {}
            for _, line in ipairs(titled) do
                if line.x == 4 then titles[#titles + 1] = StripEscapes(line[1]) end
            end
            assert(table.concat(titles, ",") == "Offense,Attributes,Resistances", table.concat(titles, ","))
            assert(#titled == #lines + 3)

            package.loaded["reskin.assumptions"] = {}
            package.loaded["reskin.maxroll"] = {}
            package.loaded["reskin.mobalytics"] = {}
            local guide = require("reskin.guide")
            local analysis = {
                rows = {
                    { title = "tree", gain = { damage = 0.3, defense = 0.1 } },
                    { title = "item", gain = { damage = 1.9, defense = 0.0 } },
                    { title = "config", gain = { damage = 0.4, defense = 0.5 } },
                    { title = "version" },
                },
                gems = { title = "gems" },
            }
            local function order(focus)
                local names = {}
                for _, row in ipairs(guide.sortedRows(analysis, focus)) do names[#names + 1] = row.title end
                return table.concat(names, ",")
            end
            assert(order("damage") == "item,config,tree,version,gems", order("damage"))
            assert(order("defense") == "config,tree,item,version,gems", order("defense"))
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn style_maps_only_ui_grays() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local style = require("reskin.style")
            local r, g, b = style.mapGray(0, 0, 0)
            assert(r and b > r, "black becomes graphite")
            local r5, g5, b5 = style.mapGray(0.5, 0.5, 0.5)
            assert(r5 > r and b5 > b, "lighter grays stay lighter")
            local dr, dg, db = style.mapGray(0.85, 0.85, 0.85)
            assert(dr and math.abs(db - 0x3A / 255) < 1e-6, "dividers get the divider color")
            assert(style.mapGray(1, 1, 1) == nil, "white is untouched")
            assert(style.mapGray(0.8, 0.8, 0.8) == nil, "light grays above the ramp are untouched")
            assert(style.mapGray(1, 0, 0) == nil, "colors are untouched")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn items_weakest_slot() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let lua_libs = Path::new(env!("CARGO_MANIFEST_DIR")).join("upstream/poe1/runtime/lua");
        setup_shared(&lua, &lua_libs).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            package.loaded["Classes.TradeHelpers"] = { }
            package.loaded["Classes.CompareBuySimilar"] = { }
            local items = require("reskin.items")
            local names = { "Helmet", "Gloves", "Ring 1", "Flask 1", "Belt Abyssal Socket 1" }
            local impacts = {
                Helmet = { damage = 0, defense = 0.40 },
                Gloves = { damage = 0.28, defense = 0.05 },
                ["Ring 1"] = { damage = 0.004, defense = 0.002 },
                ["Flask 1"] = { damage = 0.02, defense = 0 },
                ["Belt Abyssal Socket 1"] = { damage = 0.01, defense = 0 },
            }
            -- Flasks, abyss sockets and pieces under 1% don't count.
            assert(items.weakestSlot(impacts, names) == "Gloves", tostring(items.weakestSlot(impacts, names)))
            impacts.Gloves = nil
            assert(items.weakestSlot(impacts, names) == nil, "not every piece measured yet")
            assert(items.weakestSlot({ Helmet = { damage = 0, defense = 0.4 } }, { "Helmet" }) == nil, "nothing to compare with")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn gem_picker_categories() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let lua_libs = Path::new(env!("CARGO_MANIFEST_DIR")).join("upstream/poe1/runtime/lua");
        setup_shared(&lua, &lua_libs).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local categoryOf = require("reskin.gem_picker").categoryOf
            local function check(gem, want)
                local got = categoryOf(gem)
                assert(got == want, (gem.weaponRequirements or "spell") .. ": " .. tostring(got))
            end
            check({ weaponRequirements = "One Hand Mace, Two Hand Mace" }, "Mace")
            check({ weaponRequirements = "Spear, Bow, Crossbow" }, "Spear")
            check({ weaponRequirements = "Crossbow" }, "Crossbow")
            check({ weaponRequirements = "Any Shield" }, "Shield")
            check({ weaponRequirements = "Any Martial Weapon, Unarmed" }, "Any weapon")
            check({ tags = { spell = true, minion = true, chaos = true } }, "Minions")
            check({ tags = { spell = true, cold = true } }, "Cold spells")
            check({ tags = { buff = true } }, "Other")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn tree_stats_total_sums_lines() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let lua_libs = Path::new(env!("CARGO_MANIFEST_DIR")).join("upstream/poe1/runtime/lua");
        setup_shared(&lua, &lua_libs).unwrap();
        lua.load(PRELUDE).exec().unwrap();
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local sum = require("reskin.treeinfo").sumLines({
                "+5 to maximum Life", "10% increased maximum Life", "+5 to maximum Life",
                "Adds 1 to 3 Fire Damage", "Adds 2 to 4 Fire Damage", "1.5% of Damage Leeched as Life",
                "Minions deal 10% increased Damage", "Iron Grip", "+3% Chance to Block Attack Damage",
            })
            local byText = { }
            for _, entry in ipairs(sum) do byText[entry.text] = entry end
            assert(byText["+10 to maximum Life"].count == 2)
            assert(byText["+10 to maximum Life"].category == "Defence")
            assert(byText["Adds 3 to 7 Fire Damage"].category == "Damage")
            assert(byText["1.5% of Damage Leeched as Life"].category == "Recovery")
            assert(byText["Minions deal 10% increased Damage"].category == "Minions")
            assert(byText["Iron Grip"].category == "Other")
            assert(byText["+3% Chance to Block Attack Damage"].category == "Defence")
            assert(#sum == 7, #sum)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn shell_reads_points_and_panel_rows() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            function StripEscapes(text) return (text:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", "")) end
            function DrawStringWidth(size, font, text) return #text * size / 2 end
            local shell = require("reskin.shell")
            local poe1 = shell.pointChips("^7120 / 123   ^78 / 8")
            assert(#poe1 == 2)
            assert(poe1[1].title == "120 / 123 passives" and poe1[1].note == "3 points left" and poe1[1].style == "open")
            assert(poe1[2].title == "8 / 8 ascendancy" and poe1[2].style == "done")
            local poe2 = shell.pointChips("^7 90 / 123 ^x000000 26 / 24 ^x000000  0 / 24   ^7 8 / 8")
            assert(#poe2 == 4 and poe2[2].title == "26 / 24 weapon set I" and poe2[2].note == "2 too many" and poe2[2].style == "over")
            local rows = shell.panelRows({ CombinedDPS = 38800000, TotalEHP = 147000, FireResist = 75, ColdResist = 80, LightningResist = 76, Spirit = 100, SpiritUnreserved = 40 })
            local labels = { }
            for _, row in ipairs(rows) do table.insert(labels, row[1]) end
            assert(table.concat(labels, ",") == "Damage per second,Effective hit pool,Resistances,Spirit free", table.concat(labels, ","))
            assert(rows[1].change == nil, "no change before a build is opened")
            shell.rememberOpened({ CombinedDPS = 1000, TotalEHP = 2000, Life = 500 })
            local changed = shell.panelRows({ CombinedDPS = 1250, TotalEHP = 1995, Life = 450 })
            assert(changed[1].change == "+25%", tostring(changed[1].change))
            assert(changed[2].change == nil, "under half a percent is not shown")
            assert(changed[3].change == "-10%", tostring(changed[3].change))
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn sources_name_where_a_modifier_comes_from() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local sources = require("reskin.sources")
            local item = { title = "Entropy Star", name = "Entropy Star, Sunfire Circlet" }
            local jewel = { title = "Apex Mode" }
            local build = {
                spec = { nodes = { [46842] = { dn = "Arcane Potency", type = "Notable" }, [65698] = { dn = "Prismatic Heart", type = "Notable" } } },
                itemsTab = { items = { [27] = item, [7] = jewel }, slots = { Helmet = { selItemId = 27, label = "Helmet" }, ["Jewel 1"] = { selItemId = 7, label = "Socket #1" } } },
                data = { skills = { SupportInspiration = { name = "Inspiration" } } },
            }
            local function check(source, label, detail, view)
                local info = sources.describe(build, source)
                assert(info.label == label, source .. ": " .. tostring(info.label))
                assert(info.detail == detail, source .. ": " .. tostring(info.detail))
                assert((info.target and info.target.view) == view, source .. ": " .. tostring(info.target and info.target.view))
            end
            check("Item:27:Entropy Star, Sunfire Circlet", "Entropy Star", "helmet", "ITEMS")
            check("Item:7:Apex Mode, Cobalt Jewel", "Apex Mode", "jewel", "ITEMS")
            check("Tree:46842", "Arcane Potency", "notable", "TREE")
            check("Tree:65698", "Prismatic Heart", "cluster jewel passive", "TREE")
            check("Tree:Ngamahu1", "Ngamahu", "passive tree", "TREE")
            check("Skill:SupportInspiration", "Inspiration", "skill gem", "SKILLS")
            check("Config", "Assumptions", "a setting", "CONFIG")
            assert(sources.describe(build, "Tree:46842").target.node == build.spec.nodes[46842])
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn cluster_search_asks_for_what_the_build_uses() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local stats = {
                ["enchant|Added Small Passive Skills grant: 10% increased Spell Damage"] = { id = "enchant.stat_3948993189|10" },
                ["enchant|Adds # Passive Skills"] = { id = "enchant.stat_3086156145" },
                ["enchant|# Added Passive Skills are Jewel Sockets"] = { id = "enchant.stat_4079888060" },
                ["explicit|1 Added Passive Skill is Conjured Wall"] = { id = "explicit.stat_4105031548" },
                ["explicit|1 Added Passive Skill is Mage Hunter"] = { id = "explicit.stat_2118664144" },
                ["explicit|1 Added Passive Skill is Essence Rush"] = { id = "explicit.stat_3693130674" },
            }
            package.loaded["reskin.trade"] = { stat = function(statType, text) return stats[statType .. "|" .. text] end }
            package.loaded["reskin.timeless"] = { }
            local jewels = require("reskin.jewels")
            local info = {
                baseName = "Large Cluster Jewel", nodeCount = 8, sockets = 2, socketsType = "enchant", usedSockets = 2,
                skill = { name = "Spell Damage", enchant = { "Added Small Passive Skills grant: 10% increased Spell Damage" } },
                notables = { { name = "Conjured Wall", allocated = true }, { name = "Essence Rush", allocated = false }, { name = "Mage Hunter", allocated = true } },
                extras = { "Added Small Passive Skills also grant: +2% to Fire Resistance" },
            }
            -- No layout check: the type, sockets and the two notables.
            local choices = { notables = { ["Conjured Wall"] = true, ["Mage Hunter"] = true }, extras = { }, sockets = true, layout = false,
                layoutFor = "Conjured Wall;Mage Hunter|2", options = { } }
            local query, missing = jewels.clusterQuery(info, choices)
            local filters = query.query.stats[1].filters
            assert(query.query.type == "Large Cluster Jewel")
            assert(#missing == 0, table.concat(missing, ";"))
            assert(#filters == 4, #filters)
            assert(filters[1].id == "enchant.stat_3948993189" and filters[1].value.option == 10)
            assert(filters[2].id == "enchant.stat_4079888060" and filters[2].value.min == 2)
            assert(filters[3].id == "explicit.stat_4105031548" and filters[4].id == "explicit.stat_2118664144")
            local summary = jewels.clusterSummary(info, choices)
            assert(summary:find("with Conjured Wall and Mage Hunter", 1, true) and summary:find("Any third notable", 1, true), summary)
            -- A layout option: exact passive count, and the third notable one of those off the path.
            choices.options = { { nodeCount = 8, cost = 5, others = { "Essence Rush" } } }
            choices.layout = 1
            query = jewels.clusterQuery(info, choices)
            filters = query.query.stats[1].filters
            assert(#filters == 5 and filters[2].value.min == 8 and filters[2].value.max == 8)
            local others = query.query.stats[2]
            assert(others.type == "count" and others.value.min == 1 and others.filters[1].id == "explicit.stat_3693130674")
            summary = jewels.clusterSummary(info, choices)
            assert(summary:find("8 passives", 1, true) and summary:find("one of 1 that stay off your path", 1, true), summary)
            -- A bonus line asked for but unknown to the trade site is reported, not sent.
            choices.extras[info.extras[1]] = true
            local _, missingNow = jewels.clusterQuery(info, choices)
            assert(#missingNow == 1)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn overview_explains_pob_warnings() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local overview = require("reskin.overview")
            local info = overview.explainWarning("You have 3 Weapon set 2 passives available")
            assert(info.kind == "info" and info.text:find("3 more passive points", 1, true), info.text)
            assert(overview.explainWarning("You have allocated 2 too many weapon set 1 passives").kind == "bad")
            local groups = overview.explainWarning("You have too many gem groups allocated. Max allowed is 9. You have 11 non-item/non-granted gem groups allocated.")
            assert(groups.title == "More skills than you can equip" and groups.text:find("11 skill gem groups and the game allows 9", 1, true), groups.text)
            assert(overview.explainWarning("You have too many gems in your Ice Nova socket group").title == "Too many supports on Ice Nova")
            local unknown = overview.explainWarning("Something new")
            assert(unknown.kind == "warn" and unknown.text == "Something new")
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn app_icons_decode() {
        assert!(window_icon(POE1.icon).is_some() && window_icon(POE2.icon).is_some());
    }

    #[test]
    fn cluster_layout_matches_pob_placement() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            local layout = require("reskin.cluster_layout")
            -- PoB's Large cluster template (Data/ClusterJewels.lua).
            local large = { size = "Large", minNodes = 8, maxNodes = 12, totalIndicies = 12,
                smallIndicies = { 0, 4, 6, 8, 10, 2, 7, 5, 9, 3, 11, 1 },
                notableIndicies = { 6, 4, 8, 10, 2 }, socketIndicies = { 4, 8, 6 } }
            local order = { ["Prismatic Heart"] = 1, ["Widespread Destruction"] = 2, ["Blast-Freeze"] = 3 }
            -- A real 8-passive, 2-socket jewel: PoB puts entrance, Prismatic Heart, socket, small,
            -- Widespread Destruction, small, socket, Blast-Freeze round the ring.
            local ring = layout.ring(large, 8, 2, { "Blast-Freeze", "Widespread Destruction", "Prismatic Heart" }, order)
            local kinds = { }
            for _, node in ipairs(ring) do table.insert(kinds, node.name or node.kind) end
            assert(table.concat(kinds, ",") == "Small,Prismatic Heart,Socket,Small,Widespread Destruction,Small,Socket,Blast-Freeze", table.concat(kinds, ","))
            local wanted = { ["Prismatic Heart"] = true, ["Blast-Freeze"] = true }
            assert(layout.ringCost(ring, wanted, 0) == 3, "both notables, one each way")
            assert(layout.ringCost(ring, wanted, 2) == 5, "plus both sockets, still skipping the third")
            -- Wanting the middle notable only, with nothing else allowed on the way: impossible
            -- to skip both others, as each side passes one.
            assert(layout.ringCost(ring, { ["Widespread Destruction"] = true }, 0) == nil)
            "#,
        )
        .exec()
        .unwrap();
    }

    #[test]
    fn release_compares_versions() {
        let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
        let preload: mlua::Table = lua.globals().get::<mlua::Table>("package").unwrap().get("preload").unwrap();
        for (name, source) in RESKIN_MODULES {
            preload.set(name, lua.load(source).into_function().unwrap()).unwrap();
        }
        lua.load(
            r#"
            package.loaded.dkjson = {}
            local release = require("reskin.release")
            assert(release.isNewer("v0.2.0", "0.1.0"))
            assert(release.isNewer("v0.10.0", "0.9.3"), "numeric, not text order")
            assert(release.isNewer("0.1.1", "0.1"))
            assert(not release.isNewer("v0.1.0", "0.1.0"))
            assert(not release.isNewer("v0.0.9", "0.1.0"))
            local assets = { { name = "a.zip", browser_download_url = "u1" }, { name = "a.tar.gz", browser_download_url = "u2", digest = "sha256:ab" } }
            local url, digest = release.findAsset(assets, "a.tar.gz")
            assert(url == "u2" and digest == "sha256:ab")
            assert(release.findAsset(assets, "b.tar.gz") == nil)
            assert(release.findAsset(assets, nil) == nil and release.findAsset(nil, "a.zip") == nil)
            "#,
        )
        .exec()
        .unwrap();
    }
}
