-- PoE2 sockets in the Items tab's details: what each rune or soul core gives on this item,
-- swapping it for another one (each measured on the build, best first), and its price on trade.
-- The list of runes that fit, with their lines for this kind of item, is PoB's
-- (ItemsTab:GetValidRunesForItem).

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local art = require("reskin.art")
local trade = require("reskin.trade")
local trial = require("reskin.trial")
local colors = theme.colors

local runes = { }

local ICON = 28
local PRICES_LISTED = 4

-- { slotName, open = socket index being changed, impacts = { [key] = result }, prices = { [name] = trade state } }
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
	local function ratio(stat, fallback)
		local before = theme.finite(base[stat] or (fallback and base[fallback]))
		local after = theme.finite(output[stat] or (fallback and output[fallback]))
		return before > 0 and after / before or 1
	end
	state.impacts[key] = {
		parts = trial.compare(base, output),
		score = ratio("CombinedDPS", "TotalDPS") + ratio("TotalEHP") - 2,
	}
	return state.impacts[key]
end

local function socketRune(build, item, index, name)
	item.runes[index] = name
	item:UpdateRunes()
	item:BuildAndParseRaw()
	build.itemsTab:PopulateSlots()
	build.itemsTab:AddUndoState()
	build.buildFlag = true
	state.open = nil
end

-- Runes and soul cores sell on the bulk exchange (as currency), in the league picked here.
local function checkPrice(name)
	local search = { leagueIndex = state.leagueIndex or 1, want = name }
	state.prices[name] = search
	trade.exchangePrices(search)
end

local function drawIcon(name, x, y, size)
	theme.rect(x, y, size, size, "0E1428", size / 2)
	local image = not isEmpty(name) and art.rune(name)
	if image then
		art.draw(image, x + 1, y + 1, size - 2, size - 2)
	end
end

local function drawLines(lines, x, y, width, color)
	for _, line in ipairs(lines) do
		y = y + ui.wrapped(x, y, 13, "UI", color, line, width, 17)
	end
	return y
end

-- "Cheapest: 2 exalted, 3 exalted ... (40 listed)" and a link to the full search.
local function drawPrice(clicks, search, x, y, width)
	local prices = search.prices
	if not prices or prices.loading then
		theme.text(x, y, 13, "UI", colors.faint, "Checking prices...")
		return y + 20
	end
	if prices.error then
		return y + ui.wrapped(x, y, 13, "UI", colors.bad, prices.error, width, 17)
	end
	if #prices.list == 0 then
		theme.text(x, y, 13, "UI", colors.muted, "No one is selling it on the exchange in " .. trade.league(search) .. ".")
		return y + 20
	end
	local shown = { }
	for index = 1, math.min(PRICES_LISTED, #prices.list) do
		table.insert(shown, prices.list[index])
	end
	local text = "Each: " .. table.concat(shown, ", ") .. "  (" .. prices.total .. " sellers"
		.. (prices.offline and ", none online now" or " online") .. ", " .. trade.league(search) .. ")"
	y = y + ui.wrapped(x, y, 13, "UI", prices.offline and colors.muted or colors.text, text, width, 17)
	ui.button(clicks, x, y + 2, "Open the exchange", false, function() OpenURL(prices.url) end)
	return y + 34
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
	theme.text(x, y, 13, "UI BOLD", colors.muted, "Runes that fit, best for your build first")
	y = y + 22
	for _, option in ipairs(options) do
		local name = option.rune.name
		local buttonW = ui.buttonWidth("Socket")
		drawIcon(name, x, y, 24)
		local textX, textW = x + 32, width - 32 - buttonW - 8
		local rowTop = y
		y = y + ui.wrapped(textX, y + 3, 14, "UI BOLD", colors.text, isEmpty(name) and "Empty socket" or name, textW, 18)
		y = drawLines(option.rune.lines or { }, textX, y + 2, textW, colors.muted)
		local impact = option.impact
		if impact == nil and not isEmpty(name) then
			theme.text(textX, y, 13, "UI", colors.faint, "measuring...")
			y = y + 18
		elseif impact and #impact.parts > 0 then
			local px = textX
			for _, part in ipairs(impact.parts) do
				local partW = theme.width(13, "UI BOLD", part.label) + 12
				if px + partW > textX + textW then
					px, y = textX, y + 18
				end
				theme.text(px, y, 13, "UI BOLD", part.good and colors.good or colors.bad, part.label)
				px = px + partW
			end
			y = y + 18
		end
		ui.button(clicks, x + width - buttonW, rowTop, "Socket", false, function() socketRune(build, item, index, name) end)
		y = math.max(y, rowTop + 30) + 8
	end
	return y
end

-- The item's sockets: each rune's lines on this item, Change and Price. Returns the y below.
function runes.draw(build, clicks, slotName, item, x, y, width)
	trade.fetchLeagues()
	if state.slotName ~= slotName or state.item ~= item then
		state.slotName, state.item, state.open, state.prices = slotName, item, nil, { }
	end
	theme.text(x, y, 12, "UI BOLD", colors.faint, "Sockets")
	local leagues = trade.leagueList()
	state.leagueIndex = math.min(state.leagueIndex or 1, #leagues)
	local leagueLabel = "Prices in: " .. leagues[state.leagueIndex]
	ui.button(clicks, x + width - ui.buttonWidth(leagueLabel), y - 8, leagueLabel, false, function()
		state.leagueIndex = state.leagueIndex % #leagues + 1
		state.prices = { }
	end)
	y = y + 30
	for index = 1, item.itemSocketCount do
		local name = item.runes[index]
		local empty = isEmpty(name)
		local open = state.open == index
		drawIcon(name, x, y, ICON)
		local changeLabel = open and "Close" or (empty and "Add a rune" or "Change")
		local buttonsW = ui.buttonWidth(changeLabel) + (empty and 0 or ui.buttonWidth("Price") + 8)
		local textX, textW = x + ICON + 10, width - ICON - 10 - buttonsW - 8
		local rowTop = y
		y = y + ui.wrapped(textX, y + 5, 15, "UI BOLD", empty and colors.faint or colors.text, empty and "Empty socket" or name, textW, 19)
		if not empty then
			y = drawLines(linesOf(build, item, name), textX, y + 4, textW, colors.muted)
		end
		local bx = x + width - buttonsW
		if not empty then
			bx = bx + ui.button(clicks, bx, rowTop, "Price", false, function() checkPrice(name) end) + 8
		end
		ui.button(clicks, bx, rowTop, changeLabel, open, function() state.open = not open and index or nil end)
		y = math.max(y, rowTop + ICON) + 8
		local search = not empty and state.prices[name]
		if search then
			y = drawPrice(clicks, search, textX, y, width - ICON - 10) + 4
		end
		if open then
			theme.rect(x, y, width, 1, colors.line)
			y = drawPicker(build, clicks, slotName, item, index, x + 8, y + 10, width - 8) + 6
			theme.rect(x, y, width, 1, colors.line)
			y = y + 10
		end
	end
	return y + 6
end

-- Dev aids (automated checks): open socket `index`'s picker; check a rune's price.
function runes.debugOpen(index)
	state.open = index
end

function runes.debugSocket(build, index, name)
	socketRune(build, state.item, index, name)
end

function runes.debugPrice(name)
	checkPrice(name)
end

return runes
