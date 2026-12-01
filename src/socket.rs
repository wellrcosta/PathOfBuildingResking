//! Minimal luasocket stand-in for PoB's OAuth callback server (LaunchServer.lua):
//! a TCP listener on localhost that accepts one browser redirect at a time.

use std::io::{BufRead, BufReader, Write};
use std::net::{TcpListener, TcpStream};
use std::time::{Duration, Instant};

use mlua::{Lua, MultiValue, Result, UserData, UserDataMethods};

const ACCEPT_POLL: Duration = Duration::from_millis(50);

#[derive(Default)]
struct Server {
    listener: Option<TcpListener>,
    timeout: Option<Duration>,
}

impl UserData for Server {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method_mut("bind", |_, this, (host, port): (String, u16)| {
            match TcpListener::bind((host.as_str(), port)) {
                Ok(listener) => {
                    this.listener = Some(listener);
                    Ok((Some(1), None))
                }
                Err(err) => Ok((None, Some(err.to_string()))),
            }
        });
        // std binds and listens in one step.
        methods.add_method("listen", |_, _, _: MultiValue| Ok(1));
        methods.add_method("setoption", |_, _, _: MultiValue| Ok(1));
        methods.add_method_mut("settimeout", |_, this, seconds: Option<f64>| {
            this.timeout = seconds.filter(|s| *s >= 0.0).map(Duration::from_secs_f64);
            Ok(1)
        });
        methods.add_method("getsockname", |_, this, ()| {
            let address = this.listener.as_ref().and_then(|l| l.local_addr().ok());
            Ok((address.map(|a| a.ip().to_string()), address.map(|a| a.port())))
        });
        methods.add_method("accept", |_, this, ()| {
            let Some(listener) = &this.listener else { return Ok((None, Some("closed".to_string()))) };
            match accept_with_timeout(listener, this.timeout) {
                Ok(Some(stream)) => Ok((Some(Client { stream: BufReader::new(stream) }), None)),
                Ok(None) => Ok((None, Some("timeout".to_string()))),
                Err(err) => Ok((None, Some(err.to_string()))),
            }
        });
        methods.add_method_mut("close", |_, this, ()| {
            this.listener = None;
            Ok(1)
        });
    }
}

fn accept_with_timeout(listener: &TcpListener, timeout: Option<Duration>) -> std::io::Result<Option<TcpStream>> {
    let Some(timeout) = timeout else {
        listener.set_nonblocking(false)?;
        return listener.accept().map(|(stream, _)| Some(stream));
    };
    listener.set_nonblocking(true)?;
    let deadline = Instant::now() + timeout;
    loop {
        match listener.accept() {
            Ok((stream, _)) => {
                stream.set_nonblocking(false)?;
                return Ok(Some(stream));
            }
            Err(err) if err.kind() == std::io::ErrorKind::WouldBlock => {
                if Instant::now() >= deadline {
                    return Ok(None);
                }
                std::thread::sleep(ACCEPT_POLL);
            }
            Err(err) => return Err(err),
        }
    }
}

struct Client {
    stream: BufReader<TcpStream>,
}

impl UserData for Client {
    fn add_methods<M: UserDataMethods<Self>>(methods: &mut M) {
        methods.add_method("settimeout", |_, this, seconds: Option<f64>| {
            let timeout = seconds.filter(|s| *s > 0.0).map(Duration::from_secs_f64);
            this.stream.get_ref().set_read_timeout(timeout)?;
            this.stream.get_ref().set_write_timeout(timeout)?;
            Ok(1)
        });
        // Only the "*l" (line) pattern is used by PoB.
        methods.add_method_mut("receive", |_, this, _pattern: Option<String>| {
            let mut line = String::new();
            match this.stream.read_line(&mut line) {
                Ok(0) => Ok((None, Some("closed".to_string()))),
                Ok(_) => Ok((Some(line.trim_end_matches(['\r', '\n']).to_string()), None)),
                Err(err) => Ok((None, Some(err.to_string()))),
            }
        });
        methods.add_method_mut("send", |_, this, data: mlua::LuaString| {
            let bytes = data.as_bytes();
            match this.stream.get_mut().write_all(&bytes) {
                Ok(()) => Ok((Some(bytes.len()), None)),
                Err(err) => Ok((None, Some(err.to_string()))),
            }
        });
        methods.add_method("close", |_, this, ()| {
            let _ = this.stream.get_ref().shutdown(std::net::Shutdown::Both);
            Ok(1)
        });
    }
}

/// Registers `__socket_tcp4()`; shared.lua exposes it as `require("socket").tcp4`.
pub fn register(lua: &Lua) -> Result<()> {
    lua.globals().set("__socket_tcp4", lua.create_function(|_, ()| Ok(Server::default()))?)
}
