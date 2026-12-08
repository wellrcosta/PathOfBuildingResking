-- Beside the passive tree, two views. Highlights: what the build allocated that matters, as
-- poe.ninja lists it (ascendancy notables, keystones and notables, each with what it does);
-- click one to center the tree on it. Stats total: every allocated passive's lines summed
-- ("+5 to maximum Life" x 4 is "+20 to maximum Life"), by category, with a filter.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local focus = require("reskin.focus")
local colors = theme.colors
local fontSize = theme.fontSize

local treeinfo = { }

treeinfo.WIDTH = 300
local PAD = 16
local SCROLL_STEP = 60

local TOGGLE_HEIGHT = 44
local FILTER_HEIGHT = 34

local state = { scroll = 0, view = "highlights", query = "" }
local clicks = ui.clicks()

-- Stats total ---------------------------------------------------------------------------------

-- First match wins: "minion damage" is a minion line, "ignite damage" an ailment one,
-- "damage leeched as life" a recovery one.
local CATEGORIES = {
	{ "Minions", { "minion" } },
	{ "Resistances", { "resist" } },
	{ "Attributes", { "strength", "dexterity", "intelligence", "attributes" } },
	{ "Critical", { "critical" } },
	{ "Speed", { "speed" } },
	{ "Ailments", { "ignite", "shock", "freeze", "chill", "poison", "bleed", "stun", "ailment", "electrocute" } },
	{ "Recovery", { "leech", "regenerat", "recover", "recoup" } },
	-- Defence lines that mention damage ("block attack damage", "damage taken").
	{ "Defence", { "block", "suppress", "taken" } },
	{ "Damage", { "damage", "penetrat" } },
	{ "Defence", { "life", "energy shield", "armour", "evasion", "block", "ward", "deflect" } },
	{ "Mana and spirit", { "mana", "spirit" } },
	{ "Charges and flasks", { "charge", "flask" } },
}
local OTHER = "Other"

local function categoryOf(text)
	local lower = text:lower()
	for _, rule in ipairs(CATEGORIES) do
		for _, word in ipairs(rule[2]) do
			if lower:find(word, 1, true) then
				return rule[1]
			end
		end
	end
	return OTHER
end

local NUMBER = "%d+%.?%d*"

local function formatValue(value)
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	return string.format("%.1f", value)
end

-- Lines that read the same apart from their numbers are one line with the numbers summed;
-- `count` is how many lines went into it. Returns them in first-seen order.
function treeinfo.sumLines(lines)
	local byTemplate, order = { }, { }
	for _, line in ipairs(lines) do
		local template = line:gsub(NUMBER, "#")
		local entry = byTemplate[template]
		if not entry then
			entry = { template = template, values = { }, count = 0 }
			byTemplate[template] = entry
			table.insert(order, entry)
		end
		entry.count = entry.count + 1
		local index = 0
		for number in line:gmatch(NUMBER) do
			index = index + 1
			entry.values[index] = (entry.values[index] or 0) + tonumber(number)
		end
	end
	for _, entry in ipairs(order) do
		local index = 0
		entry.text = entry.template:gsub("#", function()
			index = index + 1
			return formatValue(entry.values[index] or 0)
		end)
		entry.category = categoryOf(entry.text)
		entry.sortKey = entry.template:gsub("[#%%%+%-%.]", ""):gsub("^%s+", ""):lower()
	end
	return order
end

local function allocatedLines(build)
	local lines = { }
	for _, node in pairs(build.spec.allocNodes) do
		for _, line in ipairs(node.sd or { }) do
			for part in line:gmatch("[^\n]+") do
				if part:match("%S") then
					table.insert(lines, part)
				end
			end
		end
	end
	return lines
end

-- Summed once per tree change.
local function totals(build)
	local key = build.spec
	local revision = build.outputRevision
	if state.totals and state.totalsKey == key and state.totalsRevision == revision then
		return state.totals
	end
	local byCategory = { }
	for _, entry in ipairs(treeinfo.sumLines(allocatedLines(build))) do
		byCategory[entry.category] = byCategory[entry.category] or { }
		table.insert(byCategory[entry.category], entry)
	end
	for _, list in pairs(byCategory) do
		-- By what the line is about, not its numbers: "+150 to Dexterity" next to "8% increased Dexterity".
		table.sort(list, function(a, b) return a.sortKey < b.sortKey end)
	end
	state.totals, state.totalsKey, state.totalsRevision = byCategory, key, revision
	return byCategory
end

local function categoryOrder()
	local order, seen = { }, { }
	for _, rule in ipairs(CATEGORIES) do
		if not seen[rule[1]] then
			seen[rule[1]] = true
			table.insert(order, rule[1])
		end
	end
	table.insert(order, OTHER)
	return order
end

local function drawTotals(build, width, y)
	local byCategory = totals(build)
	local query = state.query:lower()
	local shown = 0
	for _, category in ipairs(categoryOrder()) do
		local rows = { }
		for _, entry in ipairs(byCategory[category] or { }) do
			if query == "" or entry.text:lower():find(query, 1, true) then
				table.insert(rows, entry)
			end
		end
		if #rows > 0 then
			theme.text(PAD, y, fontSize.small, "UI BOLD", colors.faint, category:upper())
			y = y + 20
			for _, entry in ipairs(rows) do
				local countW = 0
				if entry.count > 1 then
					local count = "x" .. entry.count
					countW = theme.width(fontSize.small, "UI", count) + 8
					theme.text(PAD + width, y + 1, fontSize.small, "UI", colors.faint, count, "RIGHT_X")
				end
				y = y + ui.wrapped(PAD, y, fontSize.body, "UI", colors.text, entry.text, width - countW, 17) + 4
				shown = shown + 1
			end
			y = y + 10
		end
	end
	if shown == 0 then
		theme.text(PAD, y, fontSize.body, "UI", colors.faint, query == "" and "No passives allocated." or "Nothing matches.")
		y = y + 24
	end
	return y
end

local function drawToggle(rect)
	local x, y = rect.x + PAD, rect.y + 10
	local w = (rect.w - PAD * 2) / 2
	for index, view in ipairs({ { id = "highlights", label = "Highlights" }, { id = "totals", label = "Stats total" } }) do
		local bx = x + (index - 1) * w
		local active = state.view == view.id
		theme.box(bx, y, w - 4, 26, active and colors.accentFill or colors.well, active and colors.accent or colors.control, theme.radius.control)
		theme.text(bx + (w - 4) / 2, y + 6, fontSize.body, "UI", active and colors.accentText or colors.muted, view.label, "CENTER_X")
		state.toggleRects = state.toggleRects or { }
		state.toggleRects[index] = { x = bx, y = y, w = w - 4, h = 26, view = view.id }
	end
end

local function filterField()
	if not state.filter then
		state.host = theme.newControl("ControlHost")
		state.filter = theme.newControl("EditControl", nil, { 0, 0, treeinfo.WIDTH - PAD * 2, 24 }, "", nil, "%c", 100, function(buf)
			state.query = buf
			state.scroll = 0
		end)
		state.filter:SetPlaceholder("Filter, e.g. life, fire, speed")
		state.host.controls.filter = state.filter
	end
	return state.filter
end

local SECTIONS = {
	{ title = "Ascendancy", test = function(node) return node.ascendancyName and (node.isNotable or node.type == "Notable") end, details = true },
	{ title = "Keystones", test = function(node) return node.type == "Keystone" end, details = true },
	{ title = "Notables", test = function(node) return not node.ascendancyName and node.type == "Notable" end },
}

local function sectionNodes(build, section)
	local list = { }
	for _, node in pairs(build.spec.allocNodes) do
		if section.test(node) then
			table.insert(list, node)
		end
	end
	table.sort(list, function(a, b) return (a.dn or "") < (b.dn or "") end)
	return list
end

-- Centers PoB's tree view on the node and marks it.
local function centerOn(build, node, viewPort)
	local viewer = build.treeTab and build.treeTab.viewer
	if not viewer or not node.x then
		return
	end
	local scale = math.min(viewPort.width, viewPort.height) / build.spec.tree.size * viewer.zoom
	viewer.zoomX = -node.x * scale
	viewer.zoomY = -node.y * scale
	focus.set("node", node)
end

local function statLines(node)
	local lines = { }
	for _, line in ipairs(node.sd or { }) do
		if line:match("%S") then
			table.insert(lines, line)
		end
	end
	return lines
end

-- The column at `rect`; `treeViewPort` is where the tree is drawn (for centering).
local function drawHighlights(build, width, y, treeViewPort)
	for _, section in ipairs(SECTIONS) do
		local nodes = sectionNodes(build, section)
		if #nodes > 0 then
			theme.text(PAD, y, fontSize.small, "UI BOLD", colors.faint, section.title:upper() .. "  (" .. #nodes .. ")")
			y = y + 22
			for _, node in ipairs(nodes) do
				local top = y
				y = y + ui.wrapped(PAD, y, fontSize.body, "UI BOLD", colors.text, node.dn or "?", width, 18)
				local lines = statLines(node)
				if section.details then
					for _, line in ipairs(lines) do
						y = y + ui.wrapped(PAD, y, fontSize.small, "UI", colors.muted, line, width, 16)
					end
				end
				y = y + 8
				local rowH = y - top
				if clicks:hovered(PAD - 6, top - 2, width + 12, rowH) then
					theme.rect(PAD - 6, top - 3, 3, rowH - 4, colors.accent)
					if not section.details then
						state.hover = { node = node, lines = lines, y = clicks.dy + top }
					end
				end
				clicks:add({ x = PAD - 6, y = top - 2, w = width + 12, h = rowH }, function()
					centerOn(build, node, treeViewPort)
				end)
			end
			y = y + 12
		end
	end
	return y
end

function treeinfo.draw(build, rect, treeViewPort)
	clicks:reset()
	theme.rect(rect.x, rect.y, rect.w, rect.h, colors.chrome)
	theme.rect(rect.x + rect.w - 1, rect.y, 1, rect.h, colors.line)
	drawToggle(rect)
	local totalsView = state.view == "totals"
	local top = TOGGLE_HEIGHT + (totalsView and FILTER_HEIGHT or 0)
	local list = { x = rect.x, y = rect.y + top, w = rect.w, h = rect.h - top }
	SetViewport(list.x, list.y, list.w, list.h)
	clicks:at(list.x, list.y, list)
	local width = rect.w - PAD * 2
	local y = 6 - state.scroll
	state.hover = nil
	if totalsView then
		y = drawTotals(build, width, y)
	else
		y = drawHighlights(build, width, y, treeViewPort)
	end
	state.contentH = y + state.scroll
	SetViewport()
	if totalsView then
		local field = filterField()
		field:SetAnchor("TOPLEFT", nil, "TOPLEFT", rect.x + PAD, rect.y + TOGGLE_HEIGHT)
		state.host:DrawControls(main.viewPort)
	end
	-- A notable's lines on hover, beside the column.
	local hover = state.hover
	if hover and #hover.lines > 0 then
		local tipW = 320
		local tipH = 16
		for _, line in ipairs(hover.lines) do
			tipH = tipH + ui.wrappedHeight(fontSize.body, "UI", line, tipW - 24, 17)
		end
		local tipY = math.min(hover.y, main.screenH - tipH - 30)
		SetDrawLayer(nil, 50)
		theme.box(rect.x + rect.w + 6, tipY, tipW, tipH + 26, colors.panel, colors.accent, theme.radius.tile)
		theme.text(rect.x + rect.w + 18, tipY + 8, fontSize.body, "UI BOLD", colors.text, hover.node.dn or "")
		local ly = tipY + 30
		for _, line in ipairs(hover.lines) do
			ly = ly + ui.wrapped(rect.x + rect.w + 18, ly, fontSize.body, "UI", colors.muted, line, tipW - 24, 17)
		end
		SetDrawLayer(nil, 0)
	end
	state.rect, state.listRect = rect, list
end

-- Clicks and scrolling inside the column are taken before PoB's tree sees them.
local function toggleClicked(cursorX, cursorY)
	for _, toggle in ipairs(state.toggleRects or { }) do
		if ui.inside(toggle, cursorX, cursorY) then
			state.view, state.scroll = toggle.view, 0
			return true
		end
	end
	return false
end

function treeinfo.input(inputEvents)
	local rect = state.rect
	if not rect then
		return
	end
	-- Typing in the filter goes to it wherever the cursor is.
	if state.view == "totals" and state.host then
		local focused = state.host.selControl
		state.host:ProcessControlsInput(inputEvents, main.viewPort)
		if focused then
			return
		end
	end
	local cursorX, cursorY = GetCursorPos()
	if not ui.inside(rect, cursorX, cursorY) then
		return
	end
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			if not toggleClicked(cursorX, cursorY) then
				clicks:click()
			end
			inputEvents[id] = nil
		elseif event.type == "KeyUp" and event.key == "LEFTBUTTON" then
			inputEvents[id] = nil
		elseif event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			local maxScroll = math.max(0, (state.contentH or 0) - rect.h + 20)
			state.scroll = math.max(0, math.min(maxScroll, state.scroll + (event.key == "WHEELDOWN" and SCROLL_STEP or -SCROLL_STEP)))
			inputEvents[id] = nil
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks: pick a view and type a filter.
function treeinfo.debugView(view, query)
	state.view = view
	if query then
		filterField():SetText(query, true)
	end
end

return treeinfo
