//! Updates of the app itself (PoB's files update through PoB's own updater).
//!
//! `reskin/release.lua` finds a newer GitHub release and asks which asset fits this install.
//! The asset downloads in the background and is applied when the app closes. Update assets
//! carry only the executable (and Linux's install scripts): PoB's files, hundreds of MB, update
//! through PoB's own updater.
//! - installer (Windows, installed by the setup): the update setup runs silently over it.
//! - archive (Linux, writable folder): the update archive replaces the files next to the
//!   executable. A PoB bundle in it is used only when newer than what PoB already updated
//!   itself to.
//!
//! Other installs (Windows zip, AppImage, read-only folders) keep the notice linking the release.

use std::io::{self, Read, Write};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};

use crate::install::{is_newer, is_writable, version_from_manifest};

/// Assets are only downloaded from this repository's releases.
const DOWNLOAD_PREFIX: &str = "https://github.com/wellrcosta/PathOfBuildingResking/releases/download/";
const MAX_DOWNLOAD_BYTES: u64 = 1 << 30;

#[derive(Clone, Copy)]
enum Method {
    Installer,
    Archive,
}

struct AppInfo {
    name: &'static str,
    game: &'static str,
}

#[derive(Default)]
struct State {
    started: bool,
    downloaded: u64,
    total: u64,
    /// The setup (installer) or the unpacked release folder (archive), once ready.
    staged: Option<PathBuf>,
    error: Option<String>,
}

static APP: OnceLock<AppInfo> = OnceLock::new();
static STATE: Mutex<State> = Mutex::new(State { started: false, downloaded: 0, total: 0, staged: None, error: None });
static RELAUNCH: AtomicBool = AtomicBool::new(false);

fn state() -> std::sync::MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub fn init(name: &'static str, game: &'static str) {
    let _ = APP.set(AppInfo { name, game });
}

fn exe_dir() -> Option<PathBuf> {
    Some(std::env::current_exe().ok()?.parent()?.to_path_buf())
}

fn method() -> Option<Method> {
    let dir = exe_dir()?;
    if cfg!(windows) {
        return dir.join("unins000.exe").is_file().then_some(Method::Installer);
    }
    let in_appimage = std::env::var_os("APPIMAGE").is_some();
    (cfg!(unix) && !in_appimage && is_writable(&dir)).then_some(Method::Archive)
}

fn platform() -> Option<&'static str> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("linux", "x86_64") => Some("linux-x64"),
        ("windows", "x86_64") => Some("windows-x64"),
        _ => None,
    }
}

/// Name of the release update asset for this install (named as CI publishes them), or
/// `None` when it can only show the notice.
pub fn asset_name(tag: &str) -> Option<String> {
    let app = APP.get()?;
    let platform = platform()?;
    Some(match method()? {
        Method::Installer => format!("{}-{tag}-{platform}-update.exe", app.name),
        Method::Archive => format!("{}-{tag}-{platform}-update.tar.gz", app.name),
    })
}

/// Starts downloading `url` in the background. Does nothing while a download runs or after it
/// succeeded; retries after a failure. `digest` ("sha256:<hex>", as GitHub lists it per asset)
/// must match the download when given.
pub fn start(url: &str, digest: Option<String>) -> Result<(), String> {
    if !url.starts_with(DOWNLOAD_PREFIX) {
        return Err(format!("not a release download: {url}"));
    }
    let method = method().ok_or("this install cannot update itself")?;
    let app = APP.get().ok_or("app not initialised")?;
    let staging = match method {
        Method::Installer => std::env::temp_dir().join(format!("{}-update", app.name)),
        Method::Archive => exe_dir().ok_or("no executable folder")?.join(".update"),
    };
    {
        let mut state = state();
        if state.started && state.error.is_none() {
            return Ok(());
        }
        *state = State { started: true, ..State::default() };
    }
    let url = url.to_string();
    std::thread::spawn(move || {
        let result = stage(&url, digest.as_deref(), method, &staging).map_err(|e| e.to_string());
        let mut state = state();
        match result {
            Ok(path) => state.staged = Some(path),
            Err(err) => state.error = Some(err),
        }
    });
    Ok(())
}

fn stage(url: &str, digest: Option<&str>, method: Method, staging: &Path) -> io::Result<PathBuf> {
    let _ = std::fs::remove_dir_all(staging);
    std::fs::create_dir_all(staging)?;
    let file_name = url.rsplit('/').next().unwrap_or("update");
    let file = staging.join(file_name);
    let sha256 = download(url, &file)?;
    let expected = digest.and_then(|d| d.strip_prefix("sha256:"));
    if expected.is_some_and(|expected| !expected.eq_ignore_ascii_case(&sha256)) {
        let _ = std::fs::remove_dir_all(staging);
        return Err(io::Error::other("download is corrupted (checksum mismatch)"));
    }
    match method {
        Method::Installer => Ok(file),
        Method::Archive => {
            let unpacked = staging.join("new");
            let archive = flate2::read::GzDecoder::new(std::fs::File::open(&file)?);
            // `unpack` refuses entries that would land outside `unpacked`.
            tar::Archive::new(archive).unpack(&unpacked)?;
            Ok(unpacked)
        }
    }
}

/// Saves `url` to `to`; returns the file's SHA-256 as lowercase hex.
fn download(url: &str, to: &Path) -> io::Result<String> {
    let mut response = ureq::get(url).call().map_err(io::Error::other)?;
    state().total = response.body().content_length().unwrap_or(0);
    let mut reader = response.body_mut().with_config().limit(MAX_DOWNLOAD_BYTES).reader();
    let mut file = std::fs::File::create(to)?;
    let mut hasher = Sha256::new();
    let mut buffer = vec![0u8; 64 * 1024];
    loop {
        let read = reader.read(&mut buffer)?;
        if read == 0 {
            file.flush()?;
            return Ok(hasher.finalize().iter().map(|byte| format!("{byte:02x}")).collect());
        }
        file.write_all(&buffer[..read])?;
        hasher.update(&buffer[..read]);
        state().downloaded += read as u64;
    }
}

/// (progress 0..=1, ready to apply, error).
pub fn status() -> (f64, bool, Option<String>) {
    let state = state();
    let progress = if state.total > 0 { (state.downloaded as f64 / state.total as f64).min(1.0) } else { 0.0 };
    (progress, state.staged.is_some(), state.error.clone())
}

/// Start the app again after the update is applied on exit.
pub fn request_relaunch() {
    RELAUNCH.store(true, Ordering::Relaxed);
}

/// A downloaded update waits and the app was asked to start again after installing it.
pub fn relaunch_requested() -> bool {
    RELAUNCH.load(Ordering::Relaxed) && state().staged.is_some()
}

/// Called when the app closes: applies a downloaded update, if any.
pub fn apply_on_exit() {
    let Some(staged) = state().staged.take() else { return };
    let (Some(method), Some(app), Ok(exe)) = (method(), APP.get(), std::env::current_exe()) else { return };
    let relaunch = RELAUNCH.load(Ordering::Relaxed);
    let result = match method {
        Method::Installer => run_setup(&staged, relaunch),
        Method::Archive => {
            let dir = exe.parent().unwrap_or(Path::new("."));
            apply_archive(&staged, dir, app.game)
                .and_then(|()| refresh_menu_entry(dir, app.name))
                .and_then(|()| if relaunch { std::process::Command::new(&exe).spawn().map(drop) } else { Ok(()) })
        }
    };
    if let Err(err) = result {
        eprintln!("app update failed: {err}");
    }
}

/// An install made by install.sh (in ~/.local/opt/<app>) gets its menu entry written again, as
/// an update can change it (the icon came in 0.1.7). Elsewhere install.sh would copy the folder
/// over that install, so it is left alone.
fn refresh_menu_entry(dir: &Path, name: &str) -> io::Result<()> {
    let Some(home) = dirs::home_dir() else { return Ok(()) };
    let installed = home.join(".local/opt").join(name);
    let same_dir = dir.canonicalize().ok().is_some_and(|d| installed.canonicalize().ok() == Some(d));
    let script = dir.join("install.sh");
    if !same_dir || !script.is_file() {
        return Ok(());
    }
    std::process::Command::new("sh").arg(script).stdout(std::process::Stdio::null()).status().map(drop)
}

/// The setup closes nothing it needs (the app has exited) and starts the app when asked to
/// (`/relaunch=1`, read by installer/windows.iss).
fn run_setup(setup: &Path, relaunch: bool) -> io::Result<()> {
    let mut command = std::process::Command::new(setup);
    command.args(["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART"]);
    if relaunch {
        command.arg("/relaunch=1");
    }
    command.spawn().map(drop)
}

/// Moves every entry of the unpacked release into `target`, keeping replaced files in a
/// sibling `old` folder until the end. The `game` bundle is skipped unless it is newer.
fn apply_archive(unpacked: &Path, target: &Path, game: &str) -> io::Result<()> {
    let staging = unpacked.parent().unwrap_or(unpacked);
    let old = staging.join("old");
    std::fs::create_dir_all(&old)?;
    for entry in std::fs::read_dir(unpacked)? {
        let entry = entry?;
        let name = entry.file_name();
        if name == game && !bundle_is_newer(&entry.path(), &target.join(game)) {
            continue;
        }
        let destination = target.join(&name);
        if destination.symlink_metadata().is_ok() {
            std::fs::rename(&destination, old.join(&name))?;
        }
        std::fs::rename(entry.path(), destination)?;
    }
    let _ = std::fs::remove_dir_all(staging);
    Ok(())
}

fn bundle_is_newer(candidate: &Path, current: &Path) -> bool {
    let read = |dir: &Path| std::fs::read_to_string(dir.join("manifest.xml")).ok().and_then(|m| version_from_manifest(&m));
    match (read(candidate), read(current)) {
        (Some(candidate), Some(current)) => is_newer(&candidate, &current),
        (Some(_), None) => true,
        (None, _) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write_release(dir: &Path, exe: &str, bundle_version: &str) {
        std::fs::create_dir_all(dir.join("poe1")).unwrap();
        std::fs::write(dir.join("PathOfBuildingResking"), exe).unwrap();
        std::fs::write(dir.join("poe1/manifest.xml"), format!(r#"<Version number="{bundle_version}" />"#)).unwrap();
    }

    #[test]
    fn archive_replaces_executable_and_only_a_newer_bundle() {
        let root = std::env::temp_dir().join(format!("resking-selfupdate-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let (install, unpacked) = (root.join("install"), root.join("install/.update/new"));
        let read = |path: &str| std::fs::read_to_string(install.join(path)).unwrap();

        // PoB updated itself past the release's bundle: keep it.
        write_release(&install, "old exe", "2.0.0");
        write_release(&unpacked, "new exe", "1.9.0");
        apply_archive(&unpacked, &install, "poe1").unwrap();
        assert_eq!(read("PathOfBuildingResking"), "new exe");
        assert!(read("poe1/manifest.xml").contains("2.0.0"));
        assert!(!install.join(".update").exists());

        // The release ships a newer bundle: replace it.
        write_release(&unpacked, "newer exe", "2.1.0");
        apply_archive(&unpacked, &install, "poe1").unwrap();
        assert_eq!(read("PathOfBuildingResking"), "newer exe");
        assert!(read("poe1/manifest.xml").contains("2.1.0"));
        std::fs::remove_dir_all(root).unwrap();
    }
}
