//! Opens a page in a small browser window (the system's web engine: WebView2 on Windows,
//! WebKitGTK on Linux) and prints what the page script posts back, for pages the app can't
//! download (Cloudflare's browser check). A separate executable so the app itself never needs
//! WebKitGTK on Linux.
//!
//!   resking-browser <url> <script>
//!
//! `script` runs on every page load and calls `window.ipc.postMessage(text)` once it has what
//! it came for: `text` goes to stdout and the window closes (exit 0). Closing the window first
//! exits with 2; the web engine failing to start, with 1 (reason on stderr).

// Release builds on Windows open no console window.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

use std::io::Write;

use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoop};
use tao::window::WindowBuilder;
use wry::{WebContext, WebViewBuilder};

fn main() {
    let mut args = std::env::args().skip(1);
    let (Some(url), Some(script)) = (args.next(), args.next()) else {
        eprintln!("usage: resking-browser <url> <script>");
        std::process::exit(1);
    };
    if let Err(err) = run(&url, &script) {
        eprintln!("{err}");
        std::process::exit(1);
    }
}

fn run(url: &str, script: &str) -> Result<(), Box<dyn std::error::Error>> {
    let event_loop = EventLoop::new();
    let window = WindowBuilder::new()
        .with_title("Reading the guide... (Path of Building Resking)")
        .with_inner_size(tao::dpi::LogicalSize::new(1100.0, 800.0))
        .build(&event_loop)?;
    // A writable folder of our own: WebView2's default is next to the executable (read-only in
    // Program Files). Cloudflare's clearance cookie also survives there between imports.
    let data_dir = dirs::cache_dir().map(|dir| dir.join("PathOfBuildingResking").join("webview"));
    let mut context = WebContext::new(data_dir);
    let builder = WebViewBuilder::new_with_web_context(&mut context)
        .with_url(url)
        .with_initialization_script(script)
        .with_ipc_handler(|request| {
            let mut stdout = std::io::stdout();
            let _ = stdout.write_all(request.body().as_bytes()).and_then(|()| stdout.flush());
            std::process::exit(0);
        });
    #[cfg(not(target_os = "linux"))]
    let _webview = builder.build(&window)?;
    #[cfg(target_os = "linux")]
    let _webview = {
        use tao::platform::unix::WindowExtUnix;
        use wry::WebViewBuilderExtUnix;
        builder.build_gtk(window.default_vbox().ok_or("no GTK container in the window")?)?
    };
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        if let Event::WindowEvent { event: WindowEvent::CloseRequested, .. } = event {
            std::process::exit(2);
        }
    })
}
