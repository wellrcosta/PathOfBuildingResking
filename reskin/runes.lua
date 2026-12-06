-- PoE2 sockets in the Items tab's details: what each rune or soul core gives on this item,
-- swapping it for another one (each measured on the build, best first), and its trade search.
-- The list of runes that fit, with their lines for this kind of item, is PoB's
-- (ItemsTab:GetValidRunesForItem).

local theme = require("reskin.theme")
local minions = require("reskin.minions")
local ui = require("reskin.ui")
local art = require("reskin.art")
local trade = require("reskin.trade")
local trial = require("reskin.trial")
local colors = theme.colors
local fontSize = theme.fontSize

local runes = { }

local ICON = 28

-- { slotName, item, open = socket index being changed, impacts = { [key] = result } }
local state = { }

local function isEmpty(name)
	return not name or name == "None"
end

local function validRunes(build, item)
	if state.validFor ~= item or state.validRevision ~= build.outputRevision then
		state.valid = build.itemsTab:GetValidRunesForItem(item)
		state.validFor, state.validRevision = item, build.outputRevision
	end
	return state.valid
end

local function linesOf(build, item, name)
	for _, rune in ipairs(validRunes(build, item)) do
		if rune.name == name then
			return rune.lines or { }
		end
	end
	return { }
end

-- What `name` gives on this item (its lines for the item's kind), for tooltips elsewhere.
function runes.lines(build, item, name)
	return linesOf(build, item, name)
end

-- The item with another rune in socket `index`, as a copy.
local function withRune(item, index, name)
	local copy = theme.newControl("Item", item:BuildRaw())
	copy.runes[index] = name
	copy:UpdateRunes()
	copy:BuildAndParseRaw()
	return copy
end

-- What the other rune does to the build: { parts, score }, false when it can't be measured,
-- nil until measured (one calculation per frame).
local function impactOf(build, slotName, item, index, name)
	local key = slotName .. "|" .. index .. "|" .. name
	if state.revision ~= build.outputRevision then
		state.impacts, state.revision = { }, build.outputRevision
	end
	if state.impacts[key] ~= nil then
		return state.impacts[key]
	end
	if state.measuredFrame == GetTime() then
		return nil
	end
	state.measuredFrame = GetTime()
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(function()
		return calcFunc({ repSlotName = slotName, repItem = withRune(item, index, name) })
	end)
	if not ok or not output then
		state.impacts[key] = false
		return false
	end
	-- read: an output key, or a function of the output.
	local function ratio(read)
		local function value(o)
			return theme.finite(type(read) == "function" and read(o) or o[read])
		end
		local before, after = value(base), value(output)
		return before > 0 and after / before or 1
	end
	state.impacts[key] = {
		parts = trial.compare(base, output),
		score = ratio(minions.totalDamage) + ratio("TotalEHP") - 2,
	}
	return state.impacts[key]
end

-- After any change to the item's sockets: PoB re-reads the item, the build recalculates, and
-- Ctrl+Z can undo it.
local function itemChanged(build, item)
	item:UpdateRunes()
	item:BuildAndParseRaw()
	build.itemsTab:PopulateSlots()
	build.itemsTab:AddUndoState()
	build.buildFlag = true
	state.open = nil
end

local function socketRune(build, item, index, name)
	item.runes[index] = name
	itemChanged(build, item)
end

-- Sockets the item's base allows, one more when corrupted (as the game's corruption can add).
local function socketLimit(item)
	local limit = item.base and item.base.socketLimit or 0
	return math.min(6, limit + (item.corrupted and 1 or 0))
end

local function addSocket(build, item)
	item.itemSocketCount = item.itemSocketCount + 1
	item.runes[item.itemSocketCount] = "None"
	itemChanged(build, item)
end

local function removeSocket(build, item, index)
	table.remove(item.runes, index)
	item.itemSocketCount = item.itemSocketCount - 1
	itemChanged(build, item)
end

-- Whether the details show the sockets section: PoE2 items that have or can have sockets.
function runes.applies(item)
	return item.runes ~= nil and ((item.itemSocketCount or 0) > 0 or socketLimit(item) > 0)
end

local function drawIcon(name, x, y, size)
	theme.rect(x, y, size, size, colors.well, size / 2)
	local image = not isEmpty(name) and art.rune(name)
	if image then
		art.draw(image, x + 1, y + 1, size - 2, size - 2)
	end
end

local function drawLines(lines, x, y, width, color)
	for _, line in ipairs(lines) do
		y = y + ui.wrapped(x, y, fontSize.body, "UI", color, line, width, 17)
	end
	return y
end

-- The runes that fit, each with what it does to the build, best first once measured.
local function drawPicker(build, clicks, slotName, item, index, x, y, width)
	local current = item.runes[index]
	local options = { }
	for _, rune in ipairs(validRunes(build, item)) do
		if rune.name ~= current then
			table.insert(options, { rune = rune, impact = not isEmpty(rune.name) and impactOf(build, slotName, item, index, rune.name) })
		end
	end
	table.sort(options, function(a, b)
		local sa = a.impact and a.impact.score or -math.huge
		local sb = b.impact and b.impact.score or -math.huge
		if sa ~= sb then
			return sa > sb
		end
		return a.rune.name < b.rune.name
	end)
	theme.text(x, y, fontSize.body, "UI BOLD", colors.muted, "Runes that fit, best for your build first")
	y = y + 22
	for _, option in ipairs(options) do
		local name = option.rune.name
		local buttonW = ui.buttonWidth("Socket")
		drawIcon(name, x, y, 24)
		local textX, textW = x + 32, width - 32 - buttonW - 8
		local rowTop = y
		y = y + ui.wrapped(textX, y + 3, fontSize.body, "UI BOLD", colors.text, isEmpty(name) and "Empty socket" or name, textW, 18)
		y = drawLines(option.rune.lines or { }, textX, y + 2, textW, colors.muted)
		local impact = option.impact
		if impact == nil and not isEmpty(name) then
			theme.text(textX, y, fontSize.body, "UI", colors.faint, "measuring...")
			y = y + 18
		elseif impact and #impact.parts > 0 then
			local px = textX
			for _, part in ipairs(impact.parts) do
				local partW = theme.width(fontSize.body, "UI BOLD", part.label) + 12
				if px + partW > textX + textW then
					px, y = textX, y + 18
				end
				theme.text(px, y, fontSize.body, "UI BOLD", part.good and colors.good or colors.bad, part.label)
				px = px + partW
			end
			y = y + 18
		end
		ui.button(clicks, x + width - buttonW, rowTop, "Socket", false, function() socketRune(build, item, index, name) end)
		y = math.max(y, rowTop + 30) + 8
	end
	return y
end

-- Buttons in a row that wraps; returns the y below them.
local function buttonRow(clicks, buttons, x, y, width)
	local bx = x
	for _, button in ipairs(buttons) do
		local w = ui.buttonWidth(button[1])
		if bx > x and bx + w > x + width then
			bx, y = x, y + 38
		end
		ui.button(clicks, bx, y, button[1], button.primary, button[2])
		bx = bx + w + 8
	end
	return y + 40
end

-- The item's sockets: each rune's lines on this item and what can be done with it, adding a
-- socket. Returns the y below.
function runes.draw(build, clicks, slotName, item, x, y, width)
	trade.fetchLeagues()
	if state.slotName ~= slotName or state.item ~= item then
		state.slotName, state.item, state.open = slotName, item, nil
	end
	local count, limit = item.itemSocketCount, socketLimit(item)
	theme.text(x, y + 9, fontSize.small, "UI BOLD", colors.faint, string.format("Sockets (%d of %d)", count, math.max(limit, count)))
	local league = trade.league()
	local leagueW = ui.buttonWidth("League: " .. league) + 18
	ui.dropdown(clicks, "rune-league", x + width - leagueW, y, "League: ", league, trade.leagueList(), trade.setLeague)
	y = y + 42
	for index = 1, count do
		local name = item.runes[index]
		local empty = isEmpty(name)
		local open = state.open == index
		drawIcon(name, x, y, ICON)
		local textX, textW = x + ICON + 10, width - ICON - 10
		y = y + ui.wrapped(textX, y + 5, fontSize.heading, "UI BOLD", empty and colors.faint or colors.text, empty and "Empty socket" or name, textW, 19)
		if not empty then
			y = drawLines(linesOf(build, item, name), textX, y + 4, textW, colors.muted)
		end
		local buttons = { { open and "Close" or (empty and "Add a rune" or "Change"), function() state.open = not open and index or nil end, primary = open } }
		if not empty then
			table.insert(buttons, { "Trade", function() trade.openExchange(name) end })
			table.insert(buttons, { "Empty", function() socketRune(build, item, index, "None") end })
		end
		table.insert(buttons, { "Remove socket", function() removeSocket(build, item, index) end })
		y = buttonRow(clicks, buttons, textX, y + 8, textW) + 4
		if open then
			theme.rect(x, y, width, 1, colors.line)
			y = drawPicker(build, clicks, slotName, item, index, x + 8, y + 10, width - 8) + 6
			theme.rect(x, y, width, 1, colors.line)
			y = y + 10
		end
	end
	if count < limit then
		ui.button(clicks, x, y, "Add a socket", false, function() addSocket(build, item) end)
		y = y + 42
	elseif count == 0 then
		theme.text(x, y, fontSize.body, "UI", colors.faint, "This item can't have sockets.")
		y = y + 22
	end
	return y + 6
end

-- Dev aids (automated checks): open socket `index`'s picker; socket a rune.
function runes.debugOpen(index)
	state.open = index
end

function runes.debugAddSocket(build)
	addSocket(build, state.item)
end

function runes.debugRemoveSocket(build, index)
	removeSocket(build, state.item, index)
end

function runes.debugSocket(build, index, name)
	socketRune(build, state.item, index, name)
end


return runes
