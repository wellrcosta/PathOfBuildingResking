//! Where PoB's scripts run from, and keeping them updatable.
//!
//! PoB's own updater rewrites its files in place, so PoB must run from a writable copy laid out
//! like an official install: upstream `src/` flattened together with `manifest.xml` and the
//! root text files, plus `runtime/`. The manifest is marked branch="master" platform="win32":
//! without them PoB runs in dev mode (warning banner, no updates, builds saved next to the
//! scripts), and win32 is the only platform PoB's manifest has runtime download sources for.
//!
//! Sources of PoB's files:
//! - packaged app: a flat bundle next to the executable (scripts/bundle.sh). Writable bundles
//!   (zip, per-user install) run in place.
//! - read-only bundle (AppImage, .app, Program Files) and the repository checkout (cargo run):
//!   installed into the user data dir with a progress screen, and re-installed only when the
//!   source is newer than what PoB already updated itself to.

use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread::JoinHandle;

pub struct App {
    /// Executable / data folder name.
    pub name: &'static str,
    pub title: &'static str,
    /// Folder of the bundle next to the executable, and of `upstream/` in the repository.
    pub game: &'static str,
    /// Window icon (PNG); the Windows executable icon is embedded by build.rs.
    pub icon: &'static [u8],
}

pub const POE1: App = App {
    name: "PathOfBuildingResking",
    title: "Path of Building Resking",
    game: "poe1",
    icon: include_bytes!("../assets/icon/poe1.png"),
};
pub const POE2: App = App {
    name: "PathOfBuildingResking2",
    title: "Path of Building Resking (PoE2)",
    game: "poe2",
    icon: include_bytes!("../assets/icon/poe2.png"),
};

const ROOT_TEXT_FILES: [&str; 3] = ["changelog.txt", "help.txt", "LICENSE.md"];

pub struct Layout {
    pub script_dir: PathBuf,
    pub runtime_dir: PathBuf,
}

pub enum Prepared {
    Ready(Layout),
    /// Files must be copied to the user data dir first (shown with a progress screen).
    NeedsInstall(Install),
}

pub fn prepare(app: &App) -> io::Result<Prepared> {
    let source = match packaged_bundle(app) {
        Some(bundle) if is_writable(&bundle) => return Ok(Prepared::Ready(flat_layout(bundle))),
        Some(bundle) => Source::bundle(bundle),
        None => Source::repository(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("upstream").join(app.game)),
    };
    let data = dirs::data_dir()
        .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "no user data directory"))?
        .join(app.name);
    if needs_install(&source.manifest, &data) {
        return Ok(Prepared::NeedsInstall(Install { source, data }));
    }
    Ok(Prepared::Ready(flat_layout(data)))
}

fn flat_layout(dir: PathBuf) -> Layout {
    Layout { runtime_dir: dir.join("runtime"), script_dir: dir }
}

fn packaged_bundle(app: &App) -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let bundle = exe.parent()?.join(app.game);
    bundle.join("Launch.lua").is_file().then_some(bundle)
}

pub(crate) fn is_writable(dir: &Path) -> bool {
    let probe = dir.join(".write-test");
    let writable = std::fs::write(&probe, b"").is_ok();
    let _ = std::fs::remove_file(probe);
    writable
}

/// What to copy into the install dir: (source, destination relative to it), and the manifest,
/// which is written last.
struct Source {
    entries: Vec<(PathBuf, PathBuf)>,
    manifest: PathBuf,
}

impl Source {
    /// A flat bundle is already in install layout.
    fn bundle(bundle: PathBuf) -> Source {
        Source { manifest: bundle.join("manifest.xml"), entries: vec![(bundle, PathBuf::new())] }
    }

    /// An upstream checkout: `src/` becomes the install root.
    fn repository(upstream: PathBuf) -> Source {
        let mut entries = vec![(upstream.join("src"), PathBuf::new()), (upstream.join("runtime"), PathBuf::from("runtime"))];
        entries.extend(ROOT_TEXT_FILES.iter().map(|name| (upstream.join(name), PathBuf::from(name))));
        Source { manifest: upstream.join("manifest.xml"), entries }
    }
}

fn needs_install(source_manifest: &Path, data: &Path) -> bool {
    let read = |path: &Path| std::fs::read_to_string(path).ok().and_then(|m| version_from_manifest(&m));
    match (read(&data.join("manifest.xml")), read(source_manifest)) {
        // No manifest: never installed, or an install that was interrupted.
        (None, _) => true,
        (Some(installed), Some(source)) => is_newer(&source, &installed),
        (Some(_), None) => false,
    }
}

pub struct Install {
    source: Source,
    data: PathBuf,
}

impl Install {
    pub fn start(self) -> InstallTask {
        let copied = Arc::new(AtomicU64::new(0));
        let total = Arc::new(AtomicU64::new(0));
        let (thread_copied, thread_total) = (copied.clone(), total.clone());
        let (source, data) = (self.source, self.data.clone());
        let thread = std::thread::spawn(move || {
            let mut size = 0;
            for (from, _) in &source.entries {
                size += path_size(from)?;
            }
            thread_total.store(size, Ordering::Relaxed);
            install(&source, &data, &thread_copied)
        });
        InstallTask { copied, total, thread: Some(thread), data: self.data }
    }
}

pub struct InstallTask {
    copied: Arc<AtomicU64>,
    total: Arc<AtomicU64>,
    thread: Option<JoinHandle<io::Result<()>>>,
    pub data: PathBuf,
}

impl InstallTask {
    /// 0.0..=1.0; stays at 0 while the source size is being measured.
    pub fn progress(&self) -> f32 {
        let total = self.total.load(Ordering::Relaxed);
        if total == 0 {
            return 0.0;
        }
        (self.copied.load(Ordering::Relaxed) as f64 / total as f64).min(1.0) as f32
    }

    /// `Some` once the copy ended, with the layout to run from or the error.
    pub fn poll(&mut self) -> Option<io::Result<Layout>> {
        if !self.thread.as_ref()?.is_finished() {
            return None;
        }
        let result = match self.thread.take()?.join() {
            Ok(result) => result,
            Err(_) => Err(io::Error::other("install thread panicked")),
        };
        Some(result.map(|()| flat_layout(self.data.clone())))
    }
}

/// Copies every entry, then writes the marked manifest last: it flags the install as complete,
/// so an interrupted copy is redone on the next start.
fn install(source: &Source, data: &Path, copied: &AtomicU64) -> io::Result<()> {
    for (from, to) in &source.entries {
        let target = data.join(to);
        if from.is_dir() {
            copy_dir(from, &target, copied)?;
        } else if from.is_file() {
            copied.fetch_add(std::fs::copy(from, target)?, Ordering::Relaxed);
        }
    }
    let manifest = mark_for_updates(&std::fs::read_to_string(&source.manifest)?);
    std::fs::write(data.join("manifest.xml"), &manifest)?;
    copied.fetch_add(manifest.len() as u64, Ordering::Relaxed);
    Ok(())
}

fn copy_dir(from: &Path, to: &Path, copied: &AtomicU64) -> io::Result<()> {
    std::fs::create_dir_all(to)?;
    for entry in std::fs::read_dir(from)? {
        let entry = entry?;
        // A bundle's own manifest is written last by `install`.
        if entry.file_name() == "manifest.xml" && from.join("Launch.lua").is_file() {
            continue;
        }
        let target = to.join(entry.file_name());
        if entry.file_type()?.is_dir() {
            copy_dir(&entry.path(), &target, copied)?;
        } else {
            copied.fetch_add(std::fs::copy(entry.path(), target)?, Ordering::Relaxed);
        }
    }
    Ok(())
}

fn path_size(path: &Path) -> io::Result<u64> {
    if !path.is_dir() {
        return Ok(std::fs::metadata(path).map(|m| m.len()).unwrap_or(0));
    }
    let mut size = 0;
    for entry in std::fs::read_dir(path)? {
        size += path_size(&entry?.path())?;
    }
    Ok(size)
}

/// Adds branch="master" platform="win32" to the `<Version>` tag unless already present.
fn mark_for_updates(manifest: &str) -> String {
    let Some(start) = manifest.find("<Version ") else { return manifest.to_string() };
    let Some(end) = manifest[start..].find('>').map(|e| start + e) else { return manifest.to_string() };
    if manifest[start..end].contains("branch=") {
        return manifest.to_string();
    }
    let insert_at = start + "<Version".len();
    format!("{} branch=\"master\" platform=\"win32\"{}", &manifest[..insert_at], &manifest[insert_at..])
}

/// `number` of the `<Version>` tag; PoB rewrites the manifest with attributes in any order.
pub(crate) fn version_from_manifest(manifest: &str) -> Option<String> {
    let tag_start = manifest.find("<Version ")?;
    let tag = &manifest[tag_start..tag_start + manifest[tag_start..].find('>')?];
    let value_start = tag.find("number=\"")? + "number=\"".len();
    let value_end = tag[value_start..].find('"')? + value_start;
    Some(tag[value_start..value_end].to_string())
}

/// Compares dotted versions numerically ("2.10.0" > "2.9.3").
pub(crate) fn is_newer(candidate: &str, current: &str) -> bool {
    let parse = |v: &str| v.split('.').map(|part| part.parse::<u64>().unwrap_or(0)).collect::<Vec<_>>();
    parse(candidate) > parse(current)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_root(name: &str) -> PathBuf {
        let root = std::env::temp_dir().join(format!("resking-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        root
    }

    fn write_upstream(upstream: &Path, version: &str, marker: &str) {
        std::fs::create_dir_all(upstream.join("src/Modules")).unwrap();
        std::fs::create_dir_all(upstream.join("runtime/lua")).unwrap();
        std::fs::write(upstream.join("manifest.xml"), format!("<PoBVersion>\n\t<Version number=\"{version}\" />\n</PoBVersion>")).unwrap();
        std::fs::write(upstream.join("src/Launch.lua"), "-- launch").unwrap();
        std::fs::write(upstream.join("src/Modules/Main.lua"), marker).unwrap();
        std::fs::write(upstream.join("runtime/lua/dkjson.lua"), "-- json").unwrap();
        std::fs::write(upstream.join("help.txt"), "help").unwrap();
    }

    fn run_install(source: Source, data: &Path) -> InstallTask {
        let mut task = Install { source, data: data.to_path_buf() }.start();
        while task.poll().is_none() {
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
        task
    }

    #[test]
    fn version_comparison_is_numeric() {
        assert!(is_newer("2.10.0", "2.9.3"));
        assert!(is_newer("0.23.1", "0.23.0"));
        assert!(!is_newer("2.69.0", "2.69.0"));
        assert!(!is_newer("2.68.9", "2.69.0"));
    }

    #[test]
    fn reads_version_regardless_of_attribute_order() {
        let bundled = r#"<PoBVersion><Version number="2.69.0" branch="master" platform="win32" />"#;
        let rewritten = r#"<PoBVersion>\n\t<Version branch="master" number="2.70.1" platform="win32"/>"#;
        assert_eq!(version_from_manifest(bundled).as_deref(), Some("2.69.0"));
        assert_eq!(version_from_manifest(rewritten).as_deref(), Some("2.70.1"));
        assert_eq!(version_from_manifest("<PoBVersion/>"), None);
    }

    #[test]
    fn marks_manifest_once() {
        let marked = mark_for_updates(r#"<PoBVersion><Version number="2.69.0" /><File name="a" /></PoBVersion>"#);
        assert_eq!(marked, r#"<PoBVersion><Version branch="master" platform="win32" number="2.69.0" /><File name="a" /></PoBVersion>"#);
        assert_eq!(mark_for_updates(&marked), marked);
    }

    #[test]
    fn installs_repository_checkout_in_pob_layout() {
        let root = temp_root("repo");
        let (upstream, data) = (root.join("upstream"), root.join("data"));
        write_upstream(&upstream, "2.69.0", "main");

        let task = run_install(Source::repository(upstream), &data);
        assert_eq!(task.progress(), 1.0);
        assert!(data.join("Launch.lua").is_file() && data.join("Modules/Main.lua").is_file());
        assert!(data.join("runtime/lua/dkjson.lua").is_file() && data.join("help.txt").is_file());
        let manifest = std::fs::read_to_string(data.join("manifest.xml")).unwrap();
        assert!(manifest.contains(r#"branch="master" platform="win32""#), "{manifest}");
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn reinstalls_only_when_source_is_newer() {
        let root = temp_root("seed");
        let (upstream, data) = (root.join("upstream"), root.join("data"));
        let marker = || std::fs::read_to_string(data.join("Modules/Main.lua")).unwrap();
        let install_if_needed = |upstream: &Path| {
            if needs_install(&upstream.join("manifest.xml"), &data) {
                run_install(Source::repository(upstream.to_path_buf()), &data);
            }
        };

        write_upstream(&upstream, "1.0.0", "first");
        install_if_needed(&upstream);
        assert_eq!(marker(), "first");

        // PoB updated itself past the source: keep its files.
        std::fs::write(data.join("manifest.xml"), r#"<Version branch="master" number="1.1.0" platform="win32"/>"#).unwrap();
        std::fs::write(data.join("Modules/Main.lua"), "self-updated").unwrap();
        install_if_needed(&upstream);
        assert_eq!(marker(), "self-updated");

        // The source moves past it (new app release / submodule bump): reinstall.
        write_upstream(&upstream, "1.2.0", "newer");
        install_if_needed(&upstream);
        assert_eq!(marker(), "newer");

        // An interrupted copy leaves no manifest, so it is redone.
        std::fs::remove_file(data.join("manifest.xml")).unwrap();
        assert!(needs_install(&upstream.join("manifest.xml"), &data));
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn installs_bundle_without_copying_its_manifest_early() {
        let root = temp_root("bundle");
        let (bundle, data) = (root.join("bundle"), root.join("data"));
        std::fs::create_dir_all(bundle.join("runtime")).unwrap();
        std::fs::write(bundle.join("Launch.lua"), "-- launch").unwrap();
        std::fs::write(bundle.join("manifest.xml"), r#"<Version number="1.0.0" branch="master" platform="win32" />"#).unwrap();
        std::fs::write(bundle.join("runtime/big.bin"), vec![0u8; 100_000]).unwrap();

        let task = run_install(Source::bundle(bundle), &data);
        assert_eq!(task.progress(), 1.0);
        assert!(data.join("manifest.xml").is_file() && data.join("runtime/big.bin").is_file());
        std::fs::remove_dir_all(root).unwrap();
    }
}
