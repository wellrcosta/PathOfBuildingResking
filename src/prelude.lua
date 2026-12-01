-- Lua side of the SimpleGraphic API. Loaded before Launch.lua.
-- Mirrors the behaviour of ui_api.cpp for the parts that are easier in Lua.

local callbacks = {}
local mainObject = nil

function SetCallback(name, func)
	callbacks[name] = func
end

function GetCallback(name)
	return callbacks[name]
end

function SetMainObject(object)
	mainObject = object
end

-- Called by the host for OnInit/OnFrame/OnKeyDown/... (see ui_main.cpp PushCallback).
function __sg_dispatch(name, ...)
	local func = callbacks[name]
	if func then
		return func(...)
	end
	if mainObject and mainObject[name] then
		return mainObject[name](mainObject, ...)
	end
end

local function packResults(ok, ...)
	return ok, select("#", ...), { ... }
end

-- Returns nil followed by the results on success, or the error message with traceback.
function PCall(func, ...)
	local ok, count, results = packResults(xpcall(func, debug.traceback, ...))
	if ok then
		return nil, unpack(results, 1, count)
	end
	return results[1]
end

local function moduleFile(name)
	if not name:match("%.lua$") then
		name = name .. ".lua"
	end
	return name
end

function LoadModule(name, ...)
	local func, err = loadfile(moduleFile(name))
	if not func then
		error("LoadModule() error loading '" .. name .. "': " .. err, 2)
	end
	return func(...)
end

function PLoadModule(name, ...)
	local func, err = loadfile(moduleFile(name))
	if not func then
		return "PLoadModule() error loading '" .. name .. "': " .. err
	end
	return PCall(func, ...)
end

function ConPrintf(fmt, ...)
	print(string.format(fmt, ...))
end

function ConPrintTable(tbl, noRecurse)
	local function dump(t, indent, seen)
		for k, v in pairs(t) do
			print(indent .. tostring(k) .. " = " .. tostring(v))
			if type(v) == "table" and not noRecurse and not seen[v] then
				seen[v] = true
				dump(v, indent .. "  ", seen)
			end
		end
	end
	dump(tbl, "", { [tbl] = true })
end

function ConExecute(cmd) end
function ConClear() end

function StripEscapes(text)
	return (text:gsub("%^%d", ""):gsub("%^[xX]%x%x%x%x%x%x", ""))
end
