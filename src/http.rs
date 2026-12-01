//! Blocking HTTP used by the lcurl shim (see shared.lua). Runs inside sub-script threads.

use mlua::{Lua, Result, Table};

const MAX_BODY_BYTES: u64 = 1 << 30;
const MAX_REDIRECTS: u32 = 10;

struct Request {
    url: String,
    post_body: Option<Vec<u8>>,
    headers: Vec<String>,
    user_agent: Option<String>,
    proxy: Option<String>,
    follow_redirects: bool,
}

struct Response {
    code: u16,
    header_text: String,
    body: Vec<u8>,
    redirect_url: Option<String>,
}

fn perform(request: Request) -> std::result::Result<Response, String> {
    let proxy = match request.proxy.as_deref().filter(|p| !p.is_empty()) {
        Some(url) => Some(ureq::Proxy::new(url).map_err(|e| e.to_string())?),
        None => None,
    };
    let agent: ureq::Agent = ureq::Agent::config_builder()
        .http_status_as_error(false)
        .max_redirects(if request.follow_redirects { MAX_REDIRECTS } else { 0 })
        .max_redirects_will_error(false)
        .proxy(proxy)
        .build()
        .into();

    let headers = request.headers.iter().filter_map(|line| line.split_once(':'));
    let result = match request.post_body {
        Some(body) => {
            let mut builder = agent.post(&request.url);
            for (name, value) in headers {
                builder = builder.header(name.trim(), value.trim());
            }
            if let Some(agent_name) = &request.user_agent {
                builder = builder.header("User-Agent", agent_name);
            }
            builder.send(&body[..])
        }
        None => {
            let mut builder = agent.get(&request.url);
            for (name, value) in headers {
                builder = builder.header(name.trim(), value.trim());
            }
            if let Some(agent_name) = &request.user_agent {
                builder = builder.header("User-Agent", agent_name);
            }
            builder.call()
        }
    };
    let mut response = result.map_err(|e| e.to_string())?;

    let status = response.status();
    let mut header_text = format!("HTTP/1.1 {} {}\r\n", status.as_u16(), status.canonical_reason().unwrap_or(""));
    for (name, value) in response.headers() {
        header_text.push_str(&format!("{}: {}\r\n", name, value.to_str().unwrap_or("")));
    }
    header_text.push_str("\r\n");
    let redirect_url = status
        .is_redirection()
        .then(|| response.headers().get("location").and_then(|v| v.to_str().ok()).map(str::to_string))
        .flatten();
    let body = response
        .body_mut()
        .with_config()
        .limit(MAX_BODY_BYTES)
        .read_to_vec()
        .map_err(|e| e.to_string())?;
    Ok(Response { code: status.as_u16(), header_text, body, redirect_url })
}

/// Registers `__http_request(request)`, returning a response table or `nil, message`.
pub fn register(lua: &Lua) -> Result<()> {
    let request = lua.create_function(|lua, options: Table| {
        let headers: Option<Vec<String>> = options.get("headers")?;
        let post_body: Option<mlua::LuaString> = options.get("post")?;
        let request = Request {
            url: options.get("url")?,
            post_body: post_body.map(|b| b.as_bytes().to_vec()),
            headers: headers.unwrap_or_default(),
            user_agent: options.get("useragent")?,
            proxy: options.get("proxy")?,
            follow_redirects: options.get::<Option<bool>>("follow")?.unwrap_or(false),
        };
        match perform(request) {
            Ok(response) => {
                let table = lua.create_table()?;
                table.set("code", response.code)?;
                table.set("headers", response.header_text)?;
                table.set("body", lua.create_string(&response.body)?)?;
                table.set("redirect", response.redirect_url)?;
                Ok((Some(table), None))
            }
            Err(message) => Ok((None, Some(message))),
        }
    })?;
    lua.globals().set("__http_request", request)
}
