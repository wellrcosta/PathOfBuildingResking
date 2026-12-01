//! Sub-scripts: Lua chunks run on background threads in their own Lua state
//! (mirrors ui_subscript.cpp). PoB uses them for HTTP and update checks.
//!
//! - names in `funcList` become blocking calls into the main script (`OnSubCall`, with results)
//! - names in `subList` become fire-and-forget calls into the main script
//! - the chunk's results go to `OnSubFinished(id, ...)`, errors to `OnSubError(id, msg)`
//!
//! Only nil, booleans, numbers and strings cross between threads.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};

use mlua::{HookTriggers, Lua, LuaOptions, MultiValue, StdLib, Value, VmState};

const ABORT_CHECK_INSTRUCTIONS: u32 = 10_000;

#[derive(Clone, Debug, PartialEq)]
pub enum Val {
    Nil,
    Bool(bool),
    Num(f64),
    Str(Vec<u8>),
}

pub fn to_vals(values: MultiValue) -> Vec<Val> {
    values
        .into_iter()
        .map(|value| match value {
            Value::Boolean(b) => Val::Bool(b),
            Value::Integer(i) => Val::Num(i as f64),
            Value::Number(n) => Val::Num(n),
            Value::String(s) => Val::Str(s.as_bytes().to_vec()),
            // SimpleGraphic silently drops other types; nil keeps argument positions.
            _ => Val::Nil,
        })
        .collect()
}

pub fn to_lua(lua: &Lua, values: Vec<Val>) -> mlua::Result<MultiValue> {
    values
        .into_iter()
        .map(|value| {
            Ok(match value {
                Val::Nil => Value::Nil,
                Val::Bool(b) => Value::Boolean(b),
                Val::Num(n) => Value::Number(n),
                Val::Str(s) => Value::String(lua.create_string(&s)?),
            })
        })
        .collect()
}

pub enum Event {
    Call { name: String, args: Vec<Val>, reply: Option<Sender<Vec<Val>>> },
    Finished(Vec<Val>),
    Failed(String),
}

struct Running {
    events: Receiver<Event>,
    abort: Arc<AtomicBool>,
}

/// Everything a sub-script state needs to mirror the main state's environment.
#[derive(Clone)]
pub struct SubEnv {
    pub lua_lib_dir: PathBuf,
    pub setup: fn(&Lua, &std::path::Path) -> mlua::Result<()>,
}

#[derive(Default)]
pub struct SubScripts {
    next_id: i64,
    running: HashMap<i64, Running>,
}

impl SubScripts {
    pub fn launch(&mut self, env: SubEnv, script: String, funcs: String, subs: String, args: Vec<Val>) -> i64 {
        self.next_id += 1;
        let id = self.next_id;
        let (sender, events) = channel();
        let abort = Arc::new(AtomicBool::new(false));
        let thread_abort = abort.clone();
        std::thread::spawn(move || {
            let result = run(&env, &script, &funcs, &subs, args, &sender, thread_abort);
            let _ = sender.send(match result {
                Ok(values) => Event::Finished(values),
                Err(err) => Event::Failed(err.to_string()),
            });
        });
        self.running.insert(id, Running { events, abort });
        id
    }

    pub fn abort(&mut self, id: i64) {
        if let Some(running) = self.running.remove(&id) {
            running.abort.store(true, Ordering::Relaxed);
        }
    }

    pub fn is_running(&self, id: i64) -> bool {
        self.running.contains_key(&id)
    }

    /// Collects pending events; finished scripts are removed after their last event.
    pub fn drain(&mut self) -> Vec<(i64, Event)> {
        let mut drained = Vec::new();
        let mut done = Vec::new();
        for (&id, running) in &self.running {
            while let Ok(event) = running.events.try_recv() {
                let finished = matches!(event, Event::Finished(_) | Event::Failed(_));
                drained.push((id, event));
                if finished {
                    done.push(id);
                    break;
                }
            }
        }
        for id in done {
            self.running.remove(&id);
        }
        drained
    }
}

fn run(env: &SubEnv, script: &str, funcs: &str, subs: &str, args: Vec<Val>, sender: &Sender<Event>, abort: Arc<AtomicBool>) -> mlua::Result<Vec<Val>> {
    // SAFETY: same full standard library as the main state (luaL_openlibs in SimpleGraphic).
    let lua = unsafe { Lua::unsafe_new_with(StdLib::ALL, LuaOptions::default()) };
    (env.setup)(&lua, &env.lua_lib_dir)?;
    let os: mlua::Table = lua.globals().get("os")?;
    os.set("exit", lua.create_function(|_, _: MultiValue| Ok(()))?)?;

    lua.set_hook(HookTriggers::new().every_nth_instruction(ABORT_CHECK_INSTRUCTIONS), move |_, _| {
        if abort.load(Ordering::Relaxed) {
            Err(mlua::Error::runtime("sub-script aborted"))
        } else {
            Ok(VmState::Continue)
        }
    })?;

    for name in funcs.split(',').map(str::trim).filter(|n| !n.is_empty()) {
        let (sender, name_owned) = (sender.clone(), name.to_string());
        let func = lua.create_function(move |lua, args: MultiValue| {
            let (reply, response) = channel();
            let call = Event::Call { name: name_owned.clone(), args: to_vals(args), reply: Some(reply) };
            sender.send(call).map_err(|_| mlua::Error::runtime("main script is gone"))?;
            let values = response.recv().map_err(|_| mlua::Error::runtime("main script did not answer"))?;
            to_lua(lua, values)
        })?;
        lua.globals().set(name, func)?;
    }
    for name in subs.split(',').map(str::trim).filter(|n| !n.is_empty()) {
        let (sender, name_owned) = (sender.clone(), name.to_string());
        let func = lua.create_function(move |_, args: MultiValue| {
            let call = Event::Call { name: name_owned.clone(), args: to_vals(args), reply: None };
            let _ = sender.send(call);
            Ok(())
        })?;
        lua.globals().set(name, func)?;
    }

    let chunk = lua.load(script).set_name("=subscript").into_function()?;
    let args = to_lua(&lua, args)?;
    let traceback: mlua::Function = lua.globals().get::<mlua::Table>("debug")?.get("traceback")?;
    let xpcall: mlua::Function = lua.globals().get("xpcall")?;
    let mut call_args = MultiValue::new();
    call_args.push_back(Value::Function(chunk));
    call_args.push_back(Value::Function(traceback));
    call_args.extend(args);
    let mut results = xpcall.call::<MultiValue>(call_args)?;
    match results.pop_front() {
        Some(Value::Boolean(true)) => Ok(to_vals(results)),
        _ => {
            let message = results.pop_front().map(|v| v.to_string().unwrap_or_default()).unwrap_or_default();
            Err(mlua::Error::runtime(message))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    fn plain_env() -> SubEnv {
        SubEnv { lua_lib_dir: PathBuf::new(), setup: |_, _| Ok(()) }
    }

    fn wait_for(subs: &mut SubScripts, id: i64, mut on_call: impl FnMut(&str, Vec<Val>) -> Vec<Val>) -> Result<Vec<Val>, String> {
        let deadline = Instant::now() + Duration::from_secs(5);
        while Instant::now() < deadline {
            for (event_id, event) in subs.drain() {
                assert_eq!(event_id, id);
                match event {
                    Event::Call { name, args, reply } => {
                        let values = on_call(&name, args);
                        if let Some(reply) = reply {
                            reply.send(values).unwrap();
                        }
                    }
                    Event::Finished(values) => return Ok(values),
                    Event::Failed(message) => return Err(message),
                }
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        panic!("sub-script timed out");
    }

    #[test]
    fn passes_args_calls_main_and_returns_results() {
        let mut subs = SubScripts::default();
        let script = "local a, b = ... Log('hi') local twice = Double(a) return twice, b, nil, true".to_string();
        let id = subs.launch(plain_env(), script, "Double".into(), "Log".into(), vec![Val::Num(21.0), Val::Str(b"x".to_vec())]);
        let mut logged = Vec::new();
        let result = wait_for(&mut subs, id, |name, args| match name {
            "Double" => match args[0] {
                Val::Num(n) => vec![Val::Num(n * 2.0)],
                _ => vec![Val::Nil],
            },
            other => {
                logged.push(other.to_string());
                vec![]
            }
        });
        assert_eq!(result.unwrap(), vec![Val::Num(42.0), Val::Str(b"x".to_vec()), Val::Nil, Val::Bool(true)]);
        assert_eq!(logged, ["Log"]);
        assert!(!subs.is_running(id));
    }

    #[test]
    fn errors_include_traceback() {
        let mut subs = SubScripts::default();
        let id = subs.launch(plain_env(), "error('boom')".into(), String::new(), String::new(), vec![]);
        let message = wait_for(&mut subs, id, |_, _| vec![]).unwrap_err();
        assert!(message.contains("boom") && message.contains("traceback"), "{message}");
    }

    #[test]
    fn abort_stops_busy_loop() {
        let mut subs = SubScripts::default();
        let id = subs.launch(plain_env(), "while true do end".into(), String::new(), String::new(), vec![]);
        subs.abort(id);
        assert!(!subs.is_running(id));
    }
}
