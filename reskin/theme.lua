-- Drawing helpers on top of the host's DrawRoundedRect and the "UI" / "UI BOLD" /
-- "UI DISPLAY" TrueType fonts. Colors live in palette.lua, sizes in metrics.lua.

local theme = { }

theme.colors = require("reskin.palette")

local metrics = require("reskin.metrics")
theme.fontSize = metrics.fontSize
theme.radius = metrics.radius
theme.metrics = metrics

local function channels(hex)
	return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

-- Text color escape for a palette entry or hex string.
function theme.esc(hex)
	return "^x" .. (theme.colors[hex] or hex)
end

function theme.fill(hex, alpha)
	local r, g, b = channels(theme.colors[hex] or hex)
	SetDrawColor(r, g, b, alpha or 1)
end

function theme.rect(x, y, w, h, hex, radius)
	theme.fill(hex)
	DrawRoundedRect(x, y, w, h, radius or 0)
end

-- A rounded box with a 1 px border.
function theme.box(x, y, w, h, fillHex, borderHex, radius)
	theme.rect(x, y, w, h, borderHex, radius)
	theme.rect(x + 1, y + 1, w - 2, h - 2, fillHex, math.max(0, (radius or 0) - 1))
end

function theme.text(x, y, size, font, hex, text, align)
	theme.fill(hex)
	DrawString(x, y, align or "LEFT", size, font, text)
end

function theme.width(size, font, text)
	return DrawStringWidth(size, font, text)
end

-- Compact numbers: 38.8M, 147k, 10,056.
-- The value when it is a usable number, else 0. Some skill setups come out of PoB's
-- calculation as infinite (or NaN) damage, which can't be compared or divided.
function theme.finite(value)
	return (type(value) == "number" and value == value and value > -math.huge and value < math.huge) and value or 0
end

-- Share of `before` lost when it becomes `after` (negative for a gain). PoB returns infinite
-- values for some setups (EHP, damage): becoming infinite loses nothing, losing an infinite
-- value loses all of it.
function theme.loss(before, after)
	if type(before) ~= "number" or type(after) ~= "number" or before ~= before or after ~= after then
		return 0
	elseif after == math.huge then
		return 0
	elseif before == math.huge then
		return 1
	end
	return before > 0 and 1 - after / before or 0
end

function theme.number(value)
	if value == nil then
		return "-"
	end
	if value ~= value then
		return "-"
	end
	-- Infinity only means "immune" for hit pools; those callers say so themselves.
	if value == math.huge or value == -math.huge then
		return "infinite"
	end
	local magnitude = math.abs(value)
	if magnitude >= 1e9 then
		return string.format("%.2fB", value / 1e9)
	elseif magnitude >= 1e6 then
		return string.format("%.1fM", value / 1e6)
	elseif magnitude >= 1e5 then
		return string.format("%.0fk", value / 1e3)
	end
	if magnitude < 10 and value ~= math.floor(value) then
		return string.format("%.1f", value)
	end
	return theme.thousands(value)
end

-- Whole number with thousands separators: 306,215.
function theme.thousands(value)
	local whole = string.format("%d", math.floor(value + 0.5))
	local formatted = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^(-?),", "%1")
	return formatted
end

function theme.percent(value)
	if value == nil then
		return "-"
	end
	return string.format("%d%%", math.floor(value + 0.5))
end

-- Creates a PoB control in either game's style: PoE2's new(class, ...) constructs directly,
-- PoE1's new(class) refuses arguments and needs an explicit constructor call.
function theme.newControl(className, ...)
	local ok, object = pcall(new, className, ...)
	-- Only the old class system (PoB-PoE2 up to 0.23) constructs in new() and keeps the
	-- constructor in class._constructor. The new one (PoE1, PoE2 0.24+) rejects a non-nil
	-- first argument and, with a nil one (no anchor), returns an unconstructed object.
	if ok and rawget(getmetatable(object), "_constructor") then
		return object
	end
	object = new(className)
	object[className](object, ...)
	return object
end

-- Word-wraps text to a pixel width; returns the lines.
function theme.wrap(size, font, text, maxWidth)
	local lines, current = { }, ""
	for word in text:gmatch("%S+") do
		local candidate = current == "" and word or current .. " " .. word
		if current ~= "" and theme.width(size, font, candidate) > maxWidth then
			table.insert(lines, current)
			current = word
		else
			current = candidate
		end
	end
	if current ~= "" then
		table.insert(lines, current)
	end
	return lines
end

return theme
