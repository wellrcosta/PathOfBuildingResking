-- Lua shared by the main state and sub-script states: stand-ins for the
-- native modules SimpleGraphic ships as Windows DLLs, plus loader fixes.

-- PoB files may start with a "#@ SimpleGraphic" line, which luaL_loadfile skips.
-- Commenting it out (instead of removing it) keeps line numbers in tracebacks.
function loadfile(name, mode, env)
	local file, err = io.open(name, "rb")
	if not file then
		return nil, err
	end
	local source = file:read("*a")
	file:close()
	if source:sub(1, 1) == "#" then
		source = "--" .. source
	end
	return load(source, "@" .. name, mode, env)
end

function dofile(name)
	return assert(loadfile(name))()
end

-- lcurl ("lcurl.safe"), limited to what PoB uses, on top of the host's
-- blocking __http_request. ponytail: OPT_IPRESOLVE and disabling SSL checks are
-- accepted but ignored; add them to http.rs if a user setup needs them.
package.preload["lcurl.safe"] = function()
	local curl = {
		OPT_URL = "url",
		OPT_USERAGENT = "useragent",
		OPT_ACCEPT_ENCODING = "accept_encoding",
		OPT_FOLLOWLOCATION = "followlocation",
		OPT_POST = "post",
		OPT_POSTFIELDS = "postfields",
		OPT_HTTPHEADER = "httpheader",
		OPT_PROXY = "proxy",
		OPT_IPRESOLVE = "ipresolve",
		OPT_SSL_VERIFYPEER = "ssl_verifypeer",
		OPT_SSL_VERIFYHOST = "ssl_verifyhost",
		INFO_RESPONSE_CODE = "response_code",
		INFO_SIZE_DOWNLOAD = "size_download",
		INFO_REDIRECT_URL = "redirect_url",
		IPRESOLVE_WHATEVER = 0,
		IPRESOLVE_V4 = 1,
		IPRESOLVE_V6 = 2,
	}

	local errorMeta = {
		__index = {
			msg = function(self) return self.message end,
			name = function() return "HTTP_ERROR" end,
		},
		__tostring = function(self) return self.message end,
	}

	local Easy = {}
	local EasyMeta = {
		__index = function(_, key)
			local option = type(key) == "string" and key:match("^setopt_(.+)$")
			if option then
				return function(self, value)
					self.options[option] = value
					return self
				end
			end
			return Easy[key]
		end,
	}

	function curl.easy()
		return setmetatable({ options = {}, info = {} }, EasyMeta)
	end

	function Easy:setopt(option, value)
		if type(option) == "table" then
			for name, v in pairs(option) do
				self.options[name] = v
			end
		else
			self.options[option] = value
		end
		return self
	end

	-- Same encoding as curl_easy_escape: everything except unreserved characters.
	function Easy:escape(text)
		return (text:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
	end

	local function deliver(target, data)
		if type(target) == "function" then
			return target(data) ~= false
		end
		target:write(data)
		return true
	end

	local function enabled(value)
		return value ~= nil and value ~= false and value ~= 0
	end

	function Easy:perform()
		local o = self.options
		local response, err = __http_request({
			url = o.url,
			post = (enabled(o.post) or o.postfields) and (o.postfields or "") or nil,
			headers = o.httpheader,
			useragent = o.useragent,
			proxy = o.proxy,
			follow = enabled(o.followlocation),
		})
		if not response then
			return nil, setmetatable({ message = err }, errorMeta)
		end
		self.info = {
			response_code = response.code,
			size_download = #response.body,
			redirect_url = response.redirect,
		}
		if o.headerfunction then
			for line in response.headers:gmatch("[^\n]*\n") do
				deliver(o.headerfunction, line)
			end
		end
		if o.writefunction and #response.body > 0 and not deliver(o.writefunction, response.body) then
			return nil, setmetatable({ message = "Failed writing received data" }, errorMeta)
		end
		return self
	end

	function Easy:getinfo(key)
		return self.info[key]
	end

	function Easy:getinfo_response_code()
		return self.info.response_code
	end

	function Easy:close() end

	return curl
end

-- luasocket, only what the OAuth callback server (LaunchServer.lua) uses.
package.preload["socket"] = function()
	return { tcp4 = __socket_tcp4, tcp = __socket_tcp4 }
end

-- lzip opens .zip update packages, which PoB's GitHub manifests do not use.
package.preload["lzip"] = function()
	return {
		open = function()
			error("lzip is not available in this host", 2)
		end,
	}
end

-- Subset of luautf8 that PoB uses (find, gsub, match, next, reverse, sub).
-- reverse/sub/next work on codepoints. ponytail: find/gsub/match stay byte-based,
-- which is exact for PoB's ASCII patterns; only %w/%s/%p miss non-ASCII letters
-- (Ctrl+arrow word jumps stop at accented characters). Port luautf8 if that matters.
package.preload["lua-utf8"] = function()
	local utf8 = setmetatable({}, { __index = string })
	local function codepoints(s)
		local list = {}
		for ch in s:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
			list[#list + 1] = ch
		end
		return list
	end
	function utf8.reverse(s)
		local list = codepoints(s)
		local out = {}
		for i = #list, 1, -1 do
			out[#out + 1] = list[i]
		end
		return table.concat(out)
	end
	function utf8.sub(s, i, j)
		local list = codepoints(s)
		local count = #list
		i = i or 1
		j = j or -1
		if i < 0 then i = count + i + 1 end
		if j < 0 then j = count + j + 1 end
		i = math.max(i, 1)
		j = math.min(j, count)
		if i > j then
			return ""
		end
		return table.concat(list, "", i, j)
	end
	function utf8.next(s, i, direction)
		direction = direction or 1
		i = (i or 0) + direction
		while i >= 1 and i <= #s do
			local byte = s:byte(i)
			if byte < 0x80 or byte >= 0xC0 then
				return i
			end
			i = i + direction
		end
		return nil
	end
	return utf8
end
