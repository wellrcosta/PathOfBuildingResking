//! SimpleGraphic runtime API exposed to Lua (mirrors ui_api.cpp).
//! Pure-Lua parts (callbacks, PCall, module loading, stubs) live in prelude.lua.

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::rc::Rc;

use flate2::Compression;
use macroquad::miniquad::window;
use mlua::{Lua, MultiValue, Result, UserData, UserDataMethods, Value, Variadic};

use crate::font::{Align, color_escape_len, read_color_escape};
use crate::host::{Host, ImageSlot, Rect, TexFlags};
use crate::subscript::{SubEnv, to_vals};

fn host(lua: &Lua) -> mlua::AppDataRefMut<'_, Host> {
    lua.app_data_mut::<Host>().expect("host state is installed before the API")
}

fn num(args: &[Value], i: usize, func: &str) -> Result<f32> {
    match args.get(i) {
        Some(Value::Integer(v)) => Ok(*v as f32),
        Some(Value::Number(v)) => Ok(*v as f32),
        Some(Value::String(s)) => s
            .to_str()?
            .trim()
            .parse()
            .map_err(|_| mlua::Error::runtime(format!("{func}() argument {}: expected number", i + 1))),
        _ => Err(mlua::Error::runtime(format!("{func}() argument {}: expected number", i + 1))),
    }
}

/// SimpleGraphic rounds text heights up to an even number of pixels.
fn text_height(height: f64) -> i32 {
    let h = height.round() as i32;
    if h <= 1 { 1 } else { (h + 1) & !1 }
}

fn resolve(base: &Path, file: &str) -> PathBuf {
    let path = Path::new(file);
    if path.is_absolute() { path.to_path_buf() } else { base.join(path) }
}

fn path_string(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

pub struct ImageHandle(Option<Rc<ImageSlot>>);

impl UserData for ImageHandle {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method_mut("Load", |lua, this, (file, flags): (String, Variadic<Value>)| {
            let has_flag = |name: &str| flags.iter().any(|f| matches!(f, Value::String(s) if s.to_str().is_ok_and(|s| s == name)));
            let flags = TexFlags { clamp: has_flag("CLAMP"), mipmap: has_flag("MIPMAP") };
            let mut host = host(lua);
            let path = resolve(&host.script_dir, &file);
            this.0 = Some(host.load_image(path, flags));
            Ok(())
        });
        methods.add_method_mut("Unload", |_, this, ()| {
            this.0 = None;
            Ok(())
        });
        methods.add_method("IsValid", |_, this, ()| Ok(this.0.is_some()));
        methods.add_method("IsLoading", |_, _, ()| Ok(false));
        methods.add_method("SetLoadingPriority", |_, _, _: MultiValue| Ok(()));
        methods.add_method("ImageSize", |_, this, ()| Ok(this.0.as_ref().map_or((0, 0), |slot| slot.size)));
    }
}

struct FileEntry {
    name: String,
    size: u64,
    modified: f64,
}

struct FileSearch {
    entries: Vec<FileEntry>,
    index: usize,
}

impl UserData for FileSearch {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method_mut("NextFile", |_, this, ()| {
            this.index += 1;
            Ok(this.index < this.entries.len())
        });
        methods.add_method("GetFileName", |_, this, ()| Ok(this.current().map(|e| e.name.clone())));
        methods.add_method("GetFileSize", |_, this, ()| Ok(this.current().map(|e| e.size)));
        methods.add_method("GetFileModifiedTime", |_, this, ()| Ok(this.current().map(|e| e.modified)));
    }
}

impl FileSearch {
    fn current(&self) -> Option<&FileEntry> {
        self.entries.get(self.index)
    }
}

/// Case-insensitive `*` / `?` wildcard match, as SimpleGraphic's GlobMatch.
fn glob_match(pattern: &[char], name: &[char]) -> bool {
    match pattern.split_first() {
        None => name.is_empty(),
        Some(('*', rest)) => (0..=name.len()).any(|skip| glob_match(rest, &name[skip..])),
        Some((&p, rest)) => name.split_first().is_some_and(|(&n, name_rest)| {
            (p == '?' || p.to_lowercase().eq(n.to_lowercase())) && glob_match(rest, name_rest)
        }),
    }
}

fn find_files(spec: &str, dirs_only: bool) -> Vec<FileEntry> {
    let spec = Path::new(spec);
    let parent = spec.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or(Path::new("."));
    let pattern: Vec<char> = spec.file_name().map(|f| f.to_string_lossy().chars().collect()).unwrap_or_default();
    let match_all = pattern.is_empty() || pattern == ['*'] || pattern == ['*', '.', '*'];
    let Ok(dir) = std::fs::read_dir(parent) else { return Vec::new() };
    let mut entries: Vec<FileEntry> = dir
        .filter_map(|entry| entry.ok())
        .filter_map(|entry| {
            let meta = entry.metadata().ok()?;
            let name = entry.file_name().to_string_lossy().into_owned();
            let chars: Vec<char> = name.chars().collect();
            let matches = match_all || glob_match(&pattern, &chars);
            if meta.is_dir() != dirs_only || !matches {
                return None;
            }
            let modified = meta
                .modified()
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map_or(0.0, |d| d.as_secs_f64());
            Some(FileEntry { name, size: meta.len(), modified })
        })
        .collect();
    entries.sort_by(|a, b| a.name.cmp(&b.name));
    entries
}

fn open_with_system(target: &str) -> std::io::Result<std::process::Child> {
    #[cfg(target_os = "windows")]
    return std::process::Command::new("cmd").args(["/C", "start", "", target]).spawn();
    #[cfg(target_os = "macos")]
    return std::process::Command::new("open").arg(target).spawn();
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    return std::process::Command::new("xdg-open").arg(target).spawn();
}

/// PoB's Windows runtime programs, which this host replaces.
enum RuntimeProgram {
    /// `runtime/Update(.exe)`: applies runtime file updates, then relaunches the app.
    Updater,
    /// `runtime/Path of Building(.exe)`: the original app, relaunched by the updater.
    App,
}

fn windows_runtime_program(runtime_dir: &Path, cmd: &str) -> Option<RuntimeProgram> {
    let path = Path::new(cmd);
    let same_dir = path.parent().is_some_and(|parent| parent.canonicalize().ok() == runtime_dir.canonicalize().ok());
    if !same_dir {
        return None;
    }
    let stem = path.file_stem()?.to_string_lossy().replace("{space}", " ");
    match stem.as_str() {
        "Update" => Some(RuntimeProgram::Updater),
        "Path of Building" => Some(RuntimeProgram::App),
        _ => None,
    }
}

/// PoB's "basic" update mode runs `Update UpdateApply.lua <opFile>` and exits. Apply the same
/// operations in-process with PoB's own UpdateApply.lua, then restart instead of exiting.
fn apply_runtime_update(lua: &Lua, args: &str) -> Result<Option<String>> {
    let Some(op_file) = args.strip_prefix("UpdateApply.lua").map(str::trim).filter(|f| !f.is_empty()) else {
        return Ok(Some(format!("unexpected updater arguments: {args}")));
    };
    // Works for both shapes of UpdateApply.lua: PoE1's module (applies when given a file)
    // and PoE2's plain script (reads the file from `...`).
    let load_module: mlua::Function = lua.globals().get("LoadModule")?;
    load_module.call::<()>(("UpdateApply", op_file))?;
    host(lua).restart_after_exit = true;
    Ok(None)
}

fn deflate(data: &[u8], gzip: bool) -> std::io::Result<Vec<u8>> {
    if gzip {
        let mut encoder = flate2::write::GzEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(data)?;
        encoder.finish()
    } else {
        let mut encoder = flate2::write::ZlibEncoder::new(Vec::new(), Compression::default());
        encoder.write_all(data)?;
        encoder.finish()
    }
}

fn inflate(data: &[u8]) -> std::io::Result<Vec<u8>> {
    let mut out = Vec::new();
    if data.starts_with(&[0x1f, 0x8b]) {
        flate2::read::GzDecoder::new(data).read_to_end(&mut out)?;
    } else {
        flate2::read::ZlibDecoder::new(data).read_to_end(&mut out)?;
    }
    Ok(out)
}

/// 0-based layer from an optional 1-based stack index argument.
fn stack_layer(args: &[Value], index: Option<usize>) -> Result<usize> {
    match index.and_then(|i| args.get(i)) {
        None | Some(Value::Nil) => Ok(0),
        Some(_) => Ok((num(args, index.unwrap_or(0), "DrawImage")?.max(1.0) as usize) - 1),
    }
}

fn draw_image(lua: &Lua, args: MultiValue) -> Result<()> {
    let args: Vec<Value> = args.into_iter().collect();
    // Trailing arguments: optional stackIdx and an ignored mask (as in SimpleGraphic).
    let (has_uv, stack_index) = match args.len() {
        5 => (false, None),
        6 | 7 => (false, Some(5)),
        9 => (true, None),
        10 | 11 => (true, Some(9)),
        _ => return Err(mlua::Error::runtime("Usage: DrawImage({imgHandle|nil}, left, top, width, height[, tcLeft, tcTop, tcRight, tcBottom][, stackIdx])")),
    };
    let Some(tex) = image_texture(&args[0], stack_layer(&args, stack_index)?)? else { return Ok(()) };
    let n = |i| num(&args, i, "DrawImage");
    let (u1, v1, u2, v2) = if has_uv { (n(5)?, n(6)?, n(7)?, n(8)?) } else { (0.0, 0.0, 1.0, 1.0) };
    let mut host = host(lua);
    let s = host.scale;
    let (x, y, w, h) = (n(1)? * s, n(2)? * s, n(3)? * s, n(4)? * s);
    let color = host.draw_color;
    host.sink.push_quad(
        tex.as_ref(),
        [(x, y), (x + w, y), (x + w, y + h), (x, y + h)],
        [(u1, v1), (u2, v1), (u2, v2), (u1, v2)],
        color,
    );
    Ok(())
}

fn draw_image_quad(lua: &Lua, args: MultiValue) -> Result<()> {
    let args: Vec<Value> = args.into_iter().collect();
    let (has_uv, stack_index) = match args.len() {
        9 => (false, None),
        10 | 11 => (false, Some(9)),
        17 => (true, None),
        18 | 19 => (true, Some(17)),
        _ => return Err(mlua::Error::runtime("Usage: DrawImageQuad({imgHandle|nil}, x1, y1, x2, y2, x3, y3, x4, y4[, s1, t1, s2, t2, s3, t3, s4, t4][, stackIdx])")),
    };
    let Some(tex) = image_texture(&args[0], stack_layer(&args, stack_index)?)? else { return Ok(()) };
    let n = |i| num(&args, i, "DrawImageQuad");
    let mut pos = [(0.0, 0.0); 4];
    let mut uv = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)];
    let s = host(lua).scale;
    for corner in 0..4 {
        pos[corner] = (n(1 + corner * 2)? * s, n(2 + corner * 2)? * s);
        if has_uv {
            uv[corner] = (n(9 + corner * 2)?, n(10 + corner * 2)?);
        }
    }
    let mut host = host(lua);
    let color = host.draw_color;
    host.sink.push_quad(tex.as_ref(), pos, uv, color);
    Ok(())
}

/// `Ok(None)` means "skip drawing" (handle with no usable texture);
/// `Ok(Some(None))` means a solid quad (nil handle).
fn image_texture(value: &Value, layer: usize) -> Result<Option<Option<macroquad::texture::Texture2D>>> {
    match value {
        Value::Nil => Ok(Some(None)),
        Value::UserData(ud) => {
            let handle = ud.borrow::<ImageHandle>()?;
            Ok(handle.0.as_ref().and_then(|slot| slot.texture(layer)).map(Some))
        }
        _ => Err(mlua::Error::runtime("expected image handle or nil")),
    }
}

fn set_draw_layer(lua: &Lua, (layer, sub_layer): (Option<i32>, Option<i32>)) -> Result<()> {
    let mut host = host(lua);
    let current = host.sink.layer;
    host.sink.layer = match (layer, sub_layer) {
        (None, Some(sub)) => (current.0, sub),
        (None, None) => return Err(mlua::Error::runtime("SetDrawLayer(): must provide subLayer if layer is nil")),
        (Some(layer), sub) => (layer, sub.unwrap_or(0)),
    };
    Ok(())
}

fn set_viewport(lua: &Lua, args: Variadic<f64>) -> Result<()> {
    let mut host = host(lua);
    let s = f64::from(host.scale);
    host.sink.viewport = if args.len() >= 4 {
        Rect { x: (args[0] * s).round() as i32, y: (args[1] * s).round() as i32, w: (args[2] * s).ceil() as i32, h: (args[3] * s).ceil() as i32 }
    } else {
        host.sink.full_screen()
    };
    Ok(())
}

fn set_draw_color(lua: &Lua, args: MultiValue) -> Result<()> {
    let args: Vec<Value> = args.into_iter().collect();
    let color = if let Some(Value::String(s)) = args.first() {
        let chars: Vec<char> = s.to_str()?.chars().collect();
        let len = color_escape_len(&chars);
        if len == 0 {
            return Err(mlua::Error::runtime("SetDrawColor() argument 1: invalid color escape sequence"));
        }
        let rgb = read_color_escape(&chars, len);
        [rgb[0], rgb[1], rgb[2], 1.0]
    } else {
        let alpha = if matches!(args.get(3), None | Some(Value::Nil)) { 1.0 } else { num(&args, 3, "SetDrawColor")? };
        [num(&args, 0, "SetDrawColor")?, num(&args, 1, "SetDrawColor")?, num(&args, 2, "SetDrawColor")?, alpha]
    };
    host(lua).draw_color = color;
    Ok(())
}

fn draw_string(lua: &Lua, (left, top, align, height, font, text): (f32, f32, Option<String>, f64, String, mlua::LuaString)) -> Result<()> {
    let text = text.to_string_lossy();
    let mut guard = host(lua);
    let host = &mut *guard;
    let font_index = crate::host::FONT_NAMES.iter().position(|&n| n == font).unwrap_or(0);
    let mut color = host.draw_color;
    let s = host.scale;
    let height = text_height(height * f64::from(s));
    host.fonts[font_index].draw(&mut host.sink, (left * s, top * s), Align::parse(align.as_deref()), height, &mut color, &text);
    host.draw_color = color;
    Ok(())
}

pub fn register(lua: &Lua) -> Result<()> {
    let g = lua.globals();

    g.set("GetHostVersion", lua.create_function(|_, ()| Ok(env!("CARGO_PKG_VERSION")))?)?;
    g.set("GetAppUpdateAsset", lua.create_function(|_, tag: String| Ok(crate::selfupdate::asset_name(&tag)))?)?;
    g.set(
        "StartAppUpdate",
        lua.create_function(|_, (url, digest): (String, Option<String>)| Ok(crate::selfupdate::start(&url, digest).err()))?,
    )?;
    g.set("GetAppUpdateStatus", lua.create_function(|_, ()| Ok(crate::selfupdate::status()))?)?;
    g.set(
        "RequestAppUpdateRelaunch",
        lua.create_function(|_, ()| {
            crate::selfupdate::request_relaunch();
            Ok(())
        })?,
    )?;
    g.set("NewImageHandle", lua.create_function(|_, ()| Ok(ImageHandle(None)))?)?;
    g.set("RenderInit", lua.create_function(|_, _: MultiValue| Ok(()))?)?;
    g.set(
        "GetScreenSize",
        lua.create_function(|_, ()| {
            let (w, h) = window::screen_size();
            Ok((w as i64, h as i64))
        })?,
    )?;
    // ponytail: no HiDPI yet (window runs at scale 1, OS scales it); add when testing on HiDPI screens.
    g.set("GetScreenScale", lua.create_function(|lua, ()| Ok(host(lua).scale))?)?;
    g.set(
        "SetDPIScaleOverridePercent",
        lua.create_function(|lua, percent: Option<i32>| {
            host(lua).dpi_override_percent = percent.unwrap_or(0).max(0);
            Ok(())
        })?,
    )?;
    g.set("GetDPIScaleOverridePercent", lua.create_function(|lua, ()| Ok(host(lua).dpi_override_percent))?)?;
    g.set(
        "SetClearColor",
        lua.create_function(|lua, (r, g, b, a): (f32, f32, f32, Option<f32>)| {
            host(lua).clear_color = [r, g, b, a.unwrap_or(1.0)];
            Ok(())
        })?,
    )?;
    g.set("SetDrawLayer", lua.create_function(set_draw_layer)?)?;
    // Sub-layer first (what PoB reads), then the main layer (the reskin lifts tooltips with it).
    g.set("GetDrawLayer", lua.create_function(|lua, ()| {
        let (layer, sub_layer) = host(lua).sink.layer;
        Ok((sub_layer, layer))
    })?)?;
    g.set("SetViewport", lua.create_function(set_viewport)?)?;
    g.set("SetBlendMode", lua.create_function(|_, _: Value| Ok(()))?)?;
    g.set("SetDrawColor", lua.create_function(set_draw_color)?)?;
    g.set(
        "GetDrawColor",
        lua.create_function(|lua, ()| {
            // Four return values, not a table: PoB does `local r, g, b, a = GetDrawColor()`.
            let [r, g, b, a] = host(lua).draw_color;
            Ok((r, g, b, a))
        })?,
    )?;
    g.set("DrawImage", lua.create_function(draw_image)?)?;
    // Reskin addition (not in SimpleGraphic): filled rectangle with rounded corners.
    g.set(
        "DrawRoundedRect",
        lua.create_function(|lua, (x, y, w, h, radius): (f32, f32, f32, f32, Option<f32>)| {
            let mut host = host(lua);
            let s = host.scale;
            host.rounded_rect(x * s, y * s, w * s, h * s, radius.unwrap_or(0.0) * s);
            Ok(())
        })?,
    )?;
    g.set("DrawImageQuad", lua.create_function(draw_image_quad)?)?;
    g.set("DrawString", lua.create_function(draw_string)?)?;
    g.set(
        "DrawStringWidth",
        lua.create_function(|lua, (height, font, text): (f64, String, mlua::LuaString)| {
            let host = host(lua);
            let s = f64::from(host.scale);
            let physical = host.font(&font).string_width(text_height(height * s), &text.to_string_lossy());
            Ok(f64::from(physical) / s)
        })?,
    )?;
    g.set(
        "DrawStringCursorIndex",
        lua.create_function(|lua, (height, font, text, x, y): (f64, String, mlua::LuaString, f64, f64)| {
            let text = text.to_string_lossy();
            let host = host(lua);
            let s = f64::from(host.scale);
            let (x, y) = ((x * s).round() as i32, (y * s).round() as i32);
            Ok(host.font(&font).cursor_index(text_height(height * s), &text, x, y) + 1)
        })?,
    )?;
    g.set("GetAsyncCount", lua.create_function(|_, ()| Ok(0))?)?;

    g.set(
        "NewFileSearch",
        lua.create_function(|_, (spec, dirs_only): (String, Option<bool>)| {
            let entries = find_files(&spec, dirs_only.unwrap_or(false));
            Ok((!entries.is_empty()).then_some(FileSearch { entries, index: 0 }))
        })?,
    )?;
    g.set("GetCloudProvider", lua.create_function(|_, _: Value| Ok(()))?)?;
    // ponytail: miniquad has no runtime title API; the title is set at window creation.
    g.set("SetWindowTitle", lua.create_function(|_, _: Value| Ok(()))?)?;
    g.set(
        "GetCursorPos",
        lua.create_function(|lua, ()| {
            let host = host(lua);
            let (x, y) = (host.cursor.0 / host.scale, host.cursor.1 / host.scale);
            Ok((x.round() as i64, y.round() as i64))
        })?,
    )?;
    g.set("SetCursorPos", lua.create_function(|_, _: MultiValue| Ok(()))?)?;
    g.set(
        "ShowCursor",
        lua.create_function(|_, show: bool| {
            window::show_mouse(show);
            Ok(())
        })?,
    )?;
    g.set("IsKeyDown", lua.create_function(|lua, name: String| Ok(host(lua).held_keys.contains(&name)))?)?;
    g.set(
        "Copy",
        lua.create_function(|_, text: String| {
            copy_to_clipboard(&text);
            Ok(())
        })?,
    )?;
    g.set("Paste", lua.create_function(|_, ()| Ok(window::clipboard_get()))?)?;
    g.set(
        "Deflate",
        lua.create_function(|lua, (data, gzip): (mlua::LuaString, Option<bool>)| match deflate(&data.as_bytes(), gzip.unwrap_or(false)) {
            Ok(out) => Ok((Some(lua.create_string(&out)?), None)),
            Err(err) => Ok((None, Some(err.to_string()))),
        })?,
    )?;
    g.set(
        "Inflate",
        lua.create_function(|lua, data: mlua::LuaString| match inflate(&data.as_bytes()) {
            Ok(out) => Ok((Some(lua.create_string(&out)?), None)),
            Err(err) => Ok((None, Some(err.to_string()))),
        })?,
    )?;
    g.set("GetTime", lua.create_function(|lua, ()| Ok(host(lua).start.elapsed().as_millis() as i64))?)?;
    g.set("GetScriptPath", lua.create_function(|lua, ()| Ok(path_string(&host(lua).script_dir)))?)?;
    g.set("GetRuntimePath", lua.create_function(|lua, ()| Ok(path_string(&host(lua).runtime_dir)))?)?;
    g.set(
        "GetUserPath",
        lua.create_function(|lua, ()| match &host(lua).user_dir {
            Some(dir) => Ok((Some(path_string(dir)), None)),
            None => Ok((None, Some("no user directory found".to_string()))),
        })?,
    )?;
    g.set(
        "MakeDir",
        lua.create_function(|_, path: String| match std::fs::create_dir_all(&path) {
            Ok(()) => Ok((Some(true), None)),
            Err(err) => Ok((None, Some(err.to_string()))),
        })?,
    )?;
    g.set(
        "RemoveDir",
        lua.create_function(|_, (path, recurse): (String, Option<bool>)| {
            let result = if recurse.unwrap_or(false) { std::fs::remove_dir_all(&path) } else { std::fs::remove_dir(&path) };
            match result {
                Ok(()) => Ok((Some(true), None)),
                Err(err) => Ok((None, Some(err.to_string()))),
            }
        })?,
    )?;
    g.set("SetWorkDir", lua.create_function(|_, path: String| Ok(std::env::set_current_dir(path).is_ok()))?)?;
    g.set(
        "GetWorkDir",
        lua.create_function(|_, ()| Ok(std::env::current_dir().map(|p| path_string(&p)).unwrap_or_default()))?,
    )?;
    g.set(
        "SpawnProcess",
        lua.create_function(|lua, (cmd, args): (String, Option<String>)| {
            let args = args.unwrap_or_default();
            let runtime_dir = host(lua).runtime_dir.clone();
            match windows_runtime_program(&runtime_dir, &cmd) {
                Some(RuntimeProgram::Updater) => apply_runtime_update(lua, &args),
                Some(RuntimeProgram::App) => Ok(None),
                None => {
                    let mut command = std::process::Command::new(cmd);
                    command.args(args.split_whitespace());
                    Ok(command.spawn().err().map(|e| e.to_string()))
                }
            }
        })?,
    )?;
    g.set("OpenURL", lua.create_function(|_, url: String| Ok(open_with_system(&url).err().map(|e| e.to_string())))?)?;
    g.set(
        "LaunchSubScript",
        lua.create_function(|lua, (script, funcs, subs, args): (String, Option<String>, Option<String>, MultiValue)| {
            // PoB passes whole files (UpdateCheck.lua) whose "#@" first line the C loader skipped.
            // Commenting it out keeps line numbers.
            let script = if script.starts_with('#') { format!("--{script}") } else { script };
            // Compile on the caller's side first so syntax errors raise here, as in SimpleGraphic.
            lua.load(&script).set_name("=subscript").into_function()?;
            let mut host = host(lua);
            let env = SubEnv { lua_lib_dir: host.runtime_dir.join("lua"), setup: crate::setup_shared };
            Ok(host.subscripts.launch(env, script, funcs.unwrap_or_default(), subs.unwrap_or_default(), to_vals(args)))
        })?,
    )?;
    g.set(
        "AbortSubScript",
        lua.create_function(|lua, id: i64| {
            host(lua).subscripts.abort(id);
            Ok(())
        })?,
    )?;
    g.set("IsSubScriptRunning", lua.create_function(|lua, id: i64| Ok(host(lua).subscripts.is_running(id)))?)?;
    g.set("SetProfiling", lua.create_function(|_, _: Value| Ok(()))?)?;
    g.set("TakeScreenshot", lua.create_function(|_, ()| Ok(()))?)?;
    g.set("SetForeground", lua.create_function(|_, ()| Ok(()))?)?;
    g.set(
        "Restart",
        lua.create_function(|lua, ()| {
            host(lua).restart_requested = true;
            Ok(())
        })?,
    )?;
    g.set(
        "Exit",
        lua.create_function(|lua, msg: Option<String>| {
            if let Some(msg) = msg {
                eprintln!("{msg}");
            }
            host(lua).exit_requested = true;
            Ok(())
        })?,
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chars(s: &str) -> Vec<char> {
        s.chars().collect()
    }

    #[test]
    fn glob() {
        assert!(glob_match(&chars("*.xml"), &chars("Build.XML")));
        assert!(glob_match(&chars("a?c"), &chars("abc")));
        assert!(!glob_match(&chars("*.xml"), &chars("build.xm")));
    }

    #[test]
    fn deflate_roundtrip_both_headers() {
        let data = b"path of building".repeat(10);
        assert_eq!(inflate(&deflate(&data, false).unwrap()).unwrap(), data);
        assert_eq!(inflate(&deflate(&data, true).unwrap()).unwrap(), data);
    }

    #[test]
    fn text_height_rounds_up_to_even() {
        assert_eq!(text_height(0.4), 1);
        assert_eq!(text_height(13.0), 14);
        assert_eq!(text_height(14.0), 14);
    }

    /// Host without fonts on disk, so no GL context is needed.
    fn test_host() -> Host {
        Host::new(PathBuf::new(), PathBuf::from("/nonexistent"))
    }

    #[test]
    fn get_draw_color_returns_four_values() {
        let lua = Lua::new();
        lua.set_app_data(test_host());
        register(&lua).unwrap();
        lua.load("SetDrawColor(0.25, 0.5, 0.75, 0.5) local r, g, b, a = GetDrawColor() assert(r == 0.25 and g == 0.5 and b == 0.75 and a == 0.5)")
            .exec()
            .unwrap();
    }
}

thread_local! {
    // Kept alive: on X11 the owner of the copied text serves it to other apps until replaced.
    static CLIPBOARD: std::cell::RefCell<Option<arboard::Clipboard>> = const { std::cell::RefCell::new(None) };
}

/// Puts text on the OS clipboard (see Cargo.toml for why not miniquad's). Falls back to
/// miniquad's when the system clipboard can't be opened.
fn copy_to_clipboard(text: &str) {
    let copied = CLIPBOARD.with(|cell| {
        let mut slot = cell.borrow_mut();
        if slot.is_none() {
            *slot = arboard::Clipboard::new().ok();
        }
        slot.as_mut().is_some_and(|clipboard| clipboard.set_text(text).is_ok())
    });
    if !copied {
        window::clipboard_set(text);
    }
}
