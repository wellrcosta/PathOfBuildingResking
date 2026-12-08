-- The app frame around every build tab: a taller top bar (PoB's own controls, rearranged),
-- a row of tabs, and the "Your build" panel on the right that can be hidden. PoB's tabs are
-- drawn into the space left over instead of the fixed 312 px sidebar layout.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local popover = require("reskin.popover")
local loadouts = require("reskin.loadouts")
local overview = require("reskin.overview")
local colors = theme.colors
local fontSize = theme.fontSize

local shell = { }

local HEADER_HEIGHT = 128
local NAV_Y = 88
local PANEL_WIDTH = 290
local RAIL_WIDTH = 44
local PANEL_PAD = 20
-- PoB's main skill label sits 80 px below the sidebar anchor.
local MAIN_SKILL_LABEL_OFFSET = 80
local PANEL_CONTROL_WIDTH = PANEL_WIDTH - PANEL_PAD * 2

local NAV_ITEMS = {
	{ "OVERVIEW", "Overview" },
	{ "TREE", "Passive tree" },
	{ "SKILLS", "Skills" },
	{ "ITEMS", "Items" },
	{ "CALCS", "Stats" },
	{ "CONFIG", "Assumptions" },
	{ "NOTES", "Notes" },
	false, -- the rest goes to the right
	{ "PARTY", "Party" },
	{ "COMPARE", "Side by side" },
	{ "IMPORT", "Import / Export" },
	{ "GUIDE", "Compare with a guide", accent = true },
}

local TAB_FIELDS = { "importTab", "notesTab", "partyTab", "configTab", "treeTab", "skillsTab", "itemsTab", "calcsTab", "compareTab" }
local SIDEBAR_BUTTONS = { "modeImport", "modeNotes", "modeConfig", "modeTree", "modeSkills", "modeItems", "modeCalcs", "modeParty", "modeCompare" }

local state = { panelHidden = false, widePanelOpen = false, buttons = { }, afterBuild = false, toastPending = false, toastSeen = false }
local OFFSCREEN = -4000

-- The panel starts collapsed on screens that need the width (Stats, and PoB's own Items
-- screen, whose item editor overlaps its lists when narrower); elsewhere it follows the
-- user's choice.
local function needsWidth()
	local build = main.modes and main.modes.BUILD
	if main.mode ~= "BUILD" or not build then
		return false
	end
	-- Required here: the Items view pulls in trade and JSON, which the shell otherwise doesn't need.
	return build.viewMode == "CALCS" or (build.viewMode == "ITEMS" and require("reskin.items").isClassic())
end

local function panelHidden()
	if needsWidth() then
		return not state.widePanelOpen
	end
	return state.panelHidden
end

-- The panel's hidden state is kept between sessions in a small file next to PoB's
-- Settings.xml (PoB's own settings file only keeps what PoB knows).
local SETTINGS_FILE = "Resking.cfg"

local function settingsPath()
	return main and main.userPath and (main.userPath .. SETTINGS_FILE)
end

local function loadPanelHidden()
	local path = settingsPath()
	local file = path and io.open(path, "r")
	if not file then
		return
	end
	for line in file:lines() do
		local value = line:match("^panelHidden=(%a+)$")
		if value then
			state.panelHidden = value == "true"
		end
	end
	file:close()
end

local function savePanelHidden()
	local path = settingsPath()
	local file = path and io.open(path, "w")
	if file then
		file:write("panelHidden=", tostring(state.panelHidden), "\n")
		file:close()
	end
end

local function setPanelHidden(hidden)
	if needsWidth() then
		state.widePanelOpen = not hidden
	else
		state.panelHidden = hidden
		savePanelHidden()
	end
end

function shell.panelWidth()
	return panelHidden() and RAIL_WIDTH or PANEL_WIDTH
end

-- Where tab content goes: everything below the header and left of the panel.
function shell.viewport()
	return {
		x = 0,
		y = HEADER_HEIGHT,
		width = main.screenW - shell.panelWidth(),
		height = main.screenH - HEADER_HEIGHT,
	}
end

-- The passive tree leaves room on its left for its highlights column (reskin/treeinfo.lua).
shell.TREE_INFO_WIDTH = 300

function shell.treeViewport()
	local viewport = shell.viewport()
	viewport.x, viewport.width = viewport.x + shell.TREE_INFO_WIDTH, viewport.width - shell.TREE_INFO_WIDTH
	return viewport
end

local function hit(button, x, y)
	return x >= button.x and y >= button.y and x < button.x + button.w and y < button.y + button.h
end

-- In a build PoB paints its 32 px top bar, its sidebar background, and a box behind the app
-- controls in the bottom-left corner. Those exact rectangles are skipped; the shell paints
-- its own frame instead.
local function isPobChrome(x, y, w, h)
	local screenW, screenH = main.screenW, main.screenH
	return (x == 0 and y == 0 and w == screenW and h == 28)
		or (x == 0 and y == 28 and w == screenW and h == 4)
		or (x == screenW / 2 - 2 and y == 0 and w == 4 and h == 28)
		or (x == 0 and y == 32 and w == 308 and h == screenH - 32)
		or (x == 308 and y == 32 and w == 4 and h == screenH - 32)
		or (x == 0 and (w == 312 or w == 308) and (h == 58 or h == 54) and y + h == screenH)
end

-- Toasts ("No update available"...) are drawn by Main after the build's frame, as a box at
-- x = 0 and text at x = 4. In a build they move to the bottom of the panel, next to their
-- Dismiss button; while the panel is hidden they wait off screen.
local function panelLeft()
	return panelHidden() and OFFSCREEN or main.screenW - PANEL_WIDTH
end

local function isToastBox(x, w)
	return state.afterBuild and x == 0 and (w == 312 or w == 308)
end

function shell.installChromeFilter()
	local rawDrawImage, rawDrawString = DrawImage, DrawString
	function DrawImage(handle, x, y, w, h, ...)
		if handle == nil and main.mode == "BUILD" then
			if isToastBox(x, w) and not isPobChrome(x, y, w, h) then
				state.toastSeen = true
				return rawDrawImage(handle, panelLeft(), y, PANEL_WIDTH, h, ...)
			elseif isPobChrome(x, y, w, h) then
				return
			end
		end
		-- Builds list: the app controls' box becomes a reskin card (the inner fill is skipped).
		if handle == nil and main.mode == "LIST" and x == 0 and (h == 58 or h == 54) and y + h == main.screenH then
			if w == 312 then
				theme.box(-8, y - 4, w + 8, h + 12, colors.panel, colors.line, theme.radius.card)
			end
			return
		end
		return rawDrawImage(handle, x, y, w, h, ...)
	end
	function DrawString(left, top, align, height, font, text)
		if state.afterBuild and left == 4 and main.mode == "BUILD" then
			left = panelLeft() + PANEL_PAD
		end
		return rawDrawString(left, top, align, height, font, text)
	end
end

-- Called at the start of Main's frame, before the build's frame runs.
function shell.beginFrame()
	state.afterBuild = false
	state.toastPending = state.toastSeen
	state.toastSeen = false
end

-- Point counters ("120 / 123   8 / 8" in PoE1, four pairs in PoE2) become labelled chips.
local POINT_LABELS = {
	[2] = { "passives", "ascendancy" },
	[4] = { "passives", "weapon set I", "weapon set II", "ascendancy" },
}

local function pointChips(str)
	local chips = { }
	for used, max in StripEscapes(str or ""):gmatch("(%d+)%s*/%s*(%d+)") do
		table.insert(chips, { used = tonumber(used), max = tonumber(max) })
	end
	local labels = POINT_LABELS[#chips] or { }
	for index, chip in ipairs(chips) do
		chip.title = string.format("%d / %d %s", chip.used, chip.max, labels[index] or "points")
		local left = chip.max - chip.used
		chip.note = left > 0 and (left .. (left == 1 and " point left" or " points left")) or left == 0 and "all spent" or (-left .. " too many")
		chip.width = math.max(theme.width(fontSize.body, "UI BOLD", chip.title), theme.width(fontSize.small, "UI", chip.note)) + 24
		chip.style = left > 0 and "open" or left == 0 and "done" or "over"
	end
	return chips
end

local CHIP_STYLES = {
	open = { fill = colors.warnFill, border = colors.warnBorder, title = colors.warnText, note = colors.warn },
	done = { fill = colors.tile, border = colors.line, title = colors.text, note = colors.good },
	over = { fill = colors.badFill, border = colors.badBorder, title = colors.bad, note = colors.bad },
}
local CHIP_GAP = 8

local function pointsWidth(control)
	local width = 0
	for _, chip in ipairs(pointChips(control.str)) do
		width = width + chip.width + CHIP_GAP
	end
	return math.max(0, width - CHIP_GAP)
end

local pointsTooltip
local function drawPoints(control)
	local x, y = control:GetPos()
	for _, chip in ipairs(pointChips(control.str)) do
		local style = CHIP_STYLES[chip.style]
		theme.box(x, y, chip.width, control.height, style.fill, style.border, 8)
		theme.text(x + 12, y + 3, fontSize.body, "UI BOLD", style.title, chip.title)
		theme.text(x + 12, y + 21, fontSize.small, "UI", style.note, chip.note)
		x = x + chip.width + CHIP_GAP
	end
	if control:IsMouseInBounds() and control.req then
		pointsTooltip = pointsTooltip or theme.newControl("Tooltip")
		if pointsTooltip:CheckForUpdate(control.req) then
			pointsTooltip:AddLine(16, control.req)
		end
		SetDrawLayer(nil, 100)
		local cx, cy = control:GetPos()
		local w, h = control:GetSize()
		pointsTooltip:Draw(cx, cy, w, h, main.viewPort)
		SetDrawLayer(nil, 0)
	end
end

local function place(control, x, y, width, height)
	if not control then
		return
	end
	control:SetAnchor("TOPLEFT", nil, "TOPLEFT", x, y)
	control.width = width or control.width
	control.height = height or control.height
end

local function rightEdge()
	return main.screenW - 16
end

local function layoutTopBar(build)
	local c = build.controls
	place(c.back, 16, 14, 84, 30)
	c.back.label = "< Builds"
	c.buildName.shown = false
	place(c.saveAs, function() return rightEdge() - 96 end, 14, 96, 30)
	c.saveAs.label = "Save as..."
	place(c.save, function() return rightEdge() - 96 - 8 - 64 end, 14, 64, 30)
	place(c.pointDisplay, function() return rightEdge() - 96 - 8 - 64 - 16 - pointsWidth(c.pointDisplay) end, 10, nil, 38)
	c.pointDisplay.width = pointsWidth
	c.pointDisplay.Draw = drawPoints
	-- Second row: who the character is, then the level.
	local rowY, rowH = 54, 22
	place(c.classDrop, 116, rowY, 110, rowH)
	for _, name in ipairs({ "ascendDrop", "secondaryAscendDrop", "buildLoadouts", "levelScalingButton", "characterLevel" }) do
		if c[name] then
			c[name].height = rowH
		end
	end
	-- Wide enough for the longest name in the list ("Gemling Legionnaire" was cut).
	for _, name in ipairs({ "classDrop", "ascendDrop", "secondaryAscendDrop" }) do
		local drop = c[name]
		if drop then
			-- PoB reads `width` as a number; the list changes with the class, so it is sized
			-- again before each draw.
			local minWidth, classDraw = drop.width, drop.Draw
			drop.Draw = function(self, ...)
				local widest = minWidth
				for _, entry in ipairs(self.list or { }) do
					local label = type(entry) == "table" and entry.label or entry
					widest = math.max(widest, DrawStringWidth(rowH - 4, "VAR", tostring(label or "")) + 30)
				end
				self.width = widest
				return classDraw(self, ...)
			end
		end
	end
	-- PoB's loadout dropdown only lists fully matching loadouts: the reskin's picker takes
	-- its place (and its anchor, which the level controls follow).
	c.buildLoadouts.width = 220
	c.buildLoadouts.Draw = function(control)
		local x, y = control:GetPos()
		local w, h = control:GetSize()
		loadouts.drawButton(build, x, y, w, h)
	end
	c.buildLoadouts.IsMouseOver = function() return false end
	c.levelScalingButton:SetAnchor("LEFT", c.buildLoadouts, "RIGHT", 16, 0)
	c.characterLevel.width = 124
end

local function layoutPanel(build)
	local c = build.controls
	build.anchorSideBar.x = function()
		return panelLeft() + PANEL_PAD
	end
	build.anchorSideBar.y = HEADER_HEIGHT + 52 - MAIN_SKILL_LABEL_OFFSET
	for _, name in ipairs(SIDEBAR_BUTTONS) do
		if c[name] then
			c[name].shown = false
		end
	end
	for _, control in pairs(c) do
		if control.width == 300 then
			control.width = PANEL_CONTROL_WIDTH
		end
	end
	if c.mainSkillMinion then
		c.mainSkillMinion.width = PANEL_CONTROL_WIDTH - 122
	end
	-- The main skill's dropdowns, labelled: "Twister / Twister / Twister" alone didn't say
	-- which is the group, the skill and its part.
	-- The whole chain under them moves right with the first; every row is narrowed to fit.
	local labelW = 58
	c.mainSocketGroup.x = labelW
	local LABELS = {
		{ "mainSocketGroup", "Group" }, { "mainSkill", "Skill" }, { "statSet", "Stat set" }, { "mainSkillPart", "Part" },
		{ "mainSkillMinion", "Minion" }, { "mainSkillMinionSkill", "Its skill" }, { "mainSkillMinionSkillStatSet", "Stat set" },
	}
	for _, entry in ipairs(LABELS) do
		local drop = c[entry[1]]
		if drop then
			drop.width = PANEL_CONTROL_WIDTH - labelW
			local classDraw = drop.Draw
			drop.Draw = function(self, ...)
				if entry[1] == "mainSkillMinion" then
					-- Room for "Manage Spectres..." / "Manage Beasts..." only when one is shown.
					local library = (c.mainSkillMinionLibrary and c.mainSkillMinionLibrary:IsShown())
						or (c.mainSkillBeastLibrary and c.mainSkillBeastLibrary:IsShown())
					self.width = PANEL_CONTROL_WIDTH - labelW - (library and 122 or 0)
				end
				local x, y = self:GetPos()
				theme.text(x - labelW, y + 3, fontSize.body, "UI", colors.muted, entry[2])
				return classDraw(self, ...)
			end
		end
	end
	if c.mainSkillLabel then
		c.mainSkillLabel.label = theme.esc("muted") .. "MAIN SKILL"
		c.mainSkillLabel.height = 12
	end
	c.statBox.shown = false
	-- PoB shows its warnings again after every calculation (at the old stat list's bottom):
	-- the panel has its own line for them instead.
	c.warnings.Draw = function() end
end

-- Tabs draw into the shell's viewport, whatever buildMode:OnFrame passes them.
local function redirectTabs(build)
	for _, field in ipairs(TAB_FIELDS) do
		local tab = build[field]
		if tab then
			local classDraw = tab.Draw
			local viewportFor = field == "treeTab" and shell.treeViewport or shell.viewport
			tab.Draw = function(self, _, inputEvents)
				return classDraw(self, viewportFor(), inputEvents)
			end
		end
	end
end

-- PoB's app controls (Options, About, update check, version) sit at the bottom of the old
-- sidebar. In a build they move to the bottom of the panel; elsewhere they stay put.
function shell.attachAppControls()
	local anchor = main.anchorMain
	anchor.x = function()
		if main.mode ~= "BUILD" then
			return 4
		end
		return panelLeft() + PANEL_PAD
	end
	-- PoB's 16 px labels next to the buttons ran past the panel's edge.
	for _, name in ipairs({ "forkLabel", "versionLabel" }) do
		if main.controls[name] then
			main.controls[name].height = 13
		end
	end
end

function shell.setup(build)
	layoutTopBar(build)
	layoutPanel(build)
	redirectTabs(build)
end

-- Clicks on the shell's own buttons (tabs, hide/show) are handled and consumed here.
function shell.input(inputEvents)
	loadouts.input(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			for _, button in ipairs(state.buttons) do
				if hit(button, cursorX, cursorY) then
					button.onClick()
					inputEvents[id] = nil
					return
				end
			end
		end
	end
end

local function addButton(x, y, w, h, onClick)
	table.insert(state.buttons, { x = x, y = y, w = w, h = h, onClick = onClick })
end

local function drawNav(build)
	local x = 16
	local rightItems = { }
	local left = true
	for _, item in ipairs(NAV_ITEMS) do
		if not item then
			left = false
		elseif left then
			x = x + shell.drawTab(build, item, x) + 4
		else
			table.insert(rightItems, item)
		end
	end
	local rx = main.screenW - 16
	for index = #rightItems, 1, -1 do
		local item = rightItems[index]
		rx = rx - shell.tabWidth(item)
		shell.drawTab(build, item, rx)
		rx = rx - 4
	end
end

function shell.tabWidth(item)
	return theme.width(fontSize.body, "UI BOLD", item[2]) + 28
end

function shell.drawTab(build, item, x)
	local width = shell.tabWidth(item)
	local active = build.viewMode == item[1]
	local hover = hit({ x = x, y = NAV_Y, w = width, h = HEADER_HEIGHT - NAV_Y }, GetCursorPos())
	local color = (item.accent or active) and colors.accentText or hover and colors.strong or colors.muted
	theme.text(x + 14, NAV_Y + 12, fontSize.body, active and "UI BOLD" or "UI", color, item[2])
	if active then
		theme.rect(x + 8, HEADER_HEIGHT - 2, width - 16, 2, colors.accent)
	end
	addButton(x, NAV_Y, width, HEADER_HEIGHT - NAV_Y, function()
		build.viewMode = item[1]
	end)
	return width
end

local function drawHeader(build)
	local screenW = main.screenW
	SetDrawLayer(5, -10)
	theme.rect(0, 0, screenW, HEADER_HEIGHT, colors.chrome)
	theme.rect(0, HEADER_HEIGHT - 1, screenW, 1, colors.line)
	SetDrawLayer(5, 1)
	local name = (build.buildName or ""):upper()
	theme.text(116, 14, fontSize.title, "UI BOLD", colors.text, name)
	if build.unsaved then
		local x = 116 + theme.width(fontSize.title, "UI BOLD", name) + 14
		theme.rect(x, 24, 8, 8, colors.warn, 4)
		theme.text(x + 14, 19, fontSize.body, "UI", colors.warn, "Unsaved changes")
	end
	drawNav(build)
end

-- Rows of the "Your build" panel, read from PoB's main output. Missing stats are skipped,
-- so the same list works for PoE1 and PoE2. Each row is a list of segments; a segment with
-- a key explains itself on hover (reskin.popover).
local SEPARATOR = { text = " / ", color = colors.muted }

local function segment(text, key, color)
	return { text = text, key = key, color = color or colors.text }
end

local function joined(parts)
	local segments = { }
	for index, part in ipairs(parts) do
		if index > 1 then
			table.insert(segments, SEPARATOR)
		end
		table.insert(segments, part)
	end
	return segments
end

local function resistSegments(output)
	if not output.FireResist then
		return nil
	end
	return joined({
		segment(string.format("%d", output.FireResist), "FireResist", colors.fire),
		segment(string.format("%d", output.ColdResist or 0), "ColdResist", colors.cold),
		segment(string.format("%d", output.LightningResist or 0), "LightningResist", colors.lightning),
		-- Chaos Inoculation: the resistance number is meaningless, the build takes no chaos damage.
		segment(output.ChaosMaximumHitTaken == math.huge and "immune" or string.format("%d", output.ChaosResist or 0), "ChaosResist", colors.chaos),
	})
end

local function poolText(output, pool)
	local free, total = output[pool .. "Unreserved"], output[pool]
	return free and total and string.format("%s of %s", theme.number(free), theme.number(total))
end

-- The build's headline damage: the minions' on minion builds, as on the Overview.
local function headlineDamage(output)
	local damage = output.CombinedDPS or output.TotalDPS
	local minion = type(output.Minion) == "table" and (output.Minion.CombinedDPS or output.Minion.TotalDPS)
	if minion and minion > (damage or 0) then
		return minion, true
	end
	return damage, false
end

-- The numbers the build had when it was opened; the panel shows how far each one has moved.
local function trackedValues(output)
	return {
		damage = headlineDamage(output),
		ehp = output.TotalEHP,
		life = output.Life,
		energyShield = output.EnergyShield,
	}
end

function shell.rememberOpened(output)
	state.opened = trackedValues(output or { })
end

-- Under half a percent is PoB's averaging moving, not an edit.
local MIN_CHANGE = 0.005

-- "+12%" / "-3.4%" since the build was opened, or nil when it hasn't moved.
local function changeText(name, now)
	if not state.opened then
		return nil
	end
	local change = -theme.loss(state.opened[name], now[name])
	if math.abs(change) < MIN_CHANGE then
		return nil
	end
	local percent = change * 100
	-- One decimal under 10% (decided after rounding, so -9.99 reads "-10%").
	local text = string.format("%+.1f%%", percent)
	if math.abs(percent) >= 9.95 then
		text = string.format("%+.0f%%", percent)
	end
	return text, change > 0 and colors.good or colors.bad
end

local function panelRows(output)
	local rows = { }
	local now = trackedValues(output)
	local function add(label, value, key, tracked)
		if type(value) == "table" then
			table.insert(rows, { label, segments = value })
		elseif value then
			local change, changeColor
			if tracked then
				change, changeColor = changeText(tracked, now)
			end
			table.insert(rows, { label, segments = { segment(value, key) }, change = change, changeColor = changeColor })
		end
	end
	local damage, fromMinions = headlineDamage(output)
	if fromMinions then
		add("Minion damage per second", theme.number(damage), "MinionDamage", "damage")
	else
		add("Damage per second", damage and theme.number(damage), "Damage", "damage")
	end
	add("Crit chance", output.CritChance and theme.percent(output.CritChance), "CritChance")
	add("Effective hit pool", output.TotalEHP and theme.number(output.TotalEHP), "EHP", "ehp")
	add("Life", output.Life and theme.number(output.Life), "Life", "life")
	add("Energy shield", output.EnergyShield and output.EnergyShield > 0 and theme.number(output.EnergyShield), "EnergyShield", "energyShield")
	-- Fire / cold / lightning / chaos: chaos sits with the others, it matters as much.
	add("Resistances", resistSegments(output))
	add("Block", output.BlockChance and joined({
		segment(theme.percent(output.BlockChance), "Block"),
		segment(theme.percent(output.SpellBlockChance or 0), "SpellBlock"),
	}))
	add("Mana free", poolText(output, "Mana"), "Mana")
	add("Spirit free", poolText(output, "Spirit"), "Spirit")
	add("Attributes", output.Str and joined({
		segment(string.format("%d", output.Str), "Str"),
		segment(string.format("%d", output.Dex or 0), "Dex"),
		segment(string.format("%d", output.Int or 0), "Int"),
	}))
	return rows
end

local ROW_STEP = 24
local VALUE_SIZE = fontSize.body

-- Draws segments right-aligned at `right`; keyed ones become hover areas. Returns the left edge.
local function drawSegments(segments, right, y)
	local width = 0
	for _, part in ipairs(segments) do
		part.width = theme.width(VALUE_SIZE, "UI BOLD", part.text)
		width = width + part.width
	end
	local left = right - width
	local x = left
	for _, part in ipairs(segments) do
		theme.text(x, y, VALUE_SIZE, "UI BOLD", part.color, part.text)
		if part.key then
			popover.area(part.key, x - 2, y - 4, part.width + 4, 22)
		end
		x = x + part.width
	end
	return left
end

local function sectionTitle(x, y, text)
	theme.text(x, y, fontSize.small, "UI BOLD", colors.muted, text)
	return y + 22
end

local function drawRail(x, y)
	ui.drawButton(x + 8, y + 12, 28, 28, "<")
	if state.toastPending then
		theme.rect(x + 30, y + 8, 10, 10, colors.accent, 5)
	end
	addButton(x + 8, y + 12, 28, 28, function() setPanelHidden(false) end)
end

local function warningCount(build)
	local count = 0
	for _ in pairs(build.controls.warnings.lines or { }) do
		count = count + 1
	end
	return count
end

-- PoB's warnings (too many points, missing anoints...), explained on the Overview.
-- Returns the y below it.
local function drawWarnings(build, x, y, width)
	local count = warningCount(build)
	if count == 0 or not main.showWarnings then
		return y
	end
	local label = count == 1 and "1 warning" or (count .. " warnings")
	local link = build.viewMode == "OVERVIEW" and "explained on the left" or "see Overview >"
	theme.box(x, y, width, 32, colors.warnFill, colors.warnBorder, 6)
	theme.text(x + 12, y + 8, fontSize.body, "UI BOLD", colors.warn, "\226\154\160  " .. label)
	theme.text(x + width - 12, y + 9, fontSize.small, "UI", colors.muted, link, "RIGHT_X")
	addButton(x, y, width, 32, function() build.viewMode = "OVERVIEW" end)
	return y + 32
end

-- Resources (mana, spirit, movement...): a value per row; attributes explain each number.
local function drawResources(rows, x, y, width)
	y = sectionTitle(x, y, "RESOURCES")
	for _, row in ipairs(rows) do
		theme.text(x, y, VALUE_SIZE, "UI", colors.muted, row[1])
		local segments = { }
		for index, part in ipairs(row.parts or { { text = row[2], key = row.key } }) do
			if index > 1 then
				table.insert(segments, { text = ", ", color = colors.muted })
			end
			table.insert(segments, segment(part.text, part.key))
		end
		drawSegments(segments, x + width, y)
		y = y + ROW_STEP - 2
	end
	return y
end

local AILMENT_STEP = 18
local AILMENT_COLORS = { immune = colors.good, avoid = colors.text, none = colors.faint }

-- Two columns: each ailment and whether you are immune, avoid it sometimes, or not at all.
local function drawAilments(rows, x, y, width)
	y = sectionTitle(x, y, "AILMENTS")
	local perColumn = math.ceil(#rows / 2)
	local columnW = (width - 16) / 2
	for index, row in ipairs(rows) do
		local column = index > perColumn and 1 or 0
		local cx = x + column * (columnW + 16)
		local ry = y + ((index - 1) % perColumn) * AILMENT_STEP
		theme.text(cx, ry, fontSize.small, "UI", colors.muted, row.label)
		if row.kind ~= "none" then
			theme.text(cx + columnW, ry, fontSize.small, "UI BOLD", AILMENT_COLORS[row.kind], row.text, "RIGHT_X")
		end
	end
	return y + perColumn * AILMENT_STEP
end

-- Height a section takes: its title and its rows.
local function sectionHeight(rowCount, step)
	return 22 + rowCount * step + 16
end

local function drawPanel(build)
	local width = shell.panelWidth()
	local x, y = main.screenW - width, HEADER_HEIGHT
	SetDrawLayer(5, -10)
	theme.rect(x, y, width, main.screenH - y, colors.chrome)
	theme.rect(x, y, 1, main.screenH - y, colors.line)
	SetDrawLayer(5, 1)
	if panelHidden() then
		return drawRail(x, y)
	end
	local left, inner = x + PANEL_PAD, width - PANEL_PAD * 2
	theme.text(left, y + 18, fontSize.body, "UI BOLD", colors.text, "YOUR BUILD")
	local hideW = theme.width(fontSize.small, "UI", "Hide >") + 16
	theme.text(x + width - PANEL_PAD - hideW + 8, y + 19, fontSize.small, "UI", colors.muted, "Hide >")
	addButton(x + width - PANEL_PAD - hideW, y + 12, hideW, 26, function() setPanelHidden(true) end)
	local _, rowY = build.controls.statBoxAnchor:GetPos()
	rowY = rowY + 14
	local output = build.calcsTab.mainOutput or { }
	local changed = false
	for _, row in ipairs(panelRows(output)) do
		theme.text(left, rowY, VALUE_SIZE, "UI", colors.muted, row[1])
		local valueLeft = drawSegments(row.segments, left + inner, rowY)
		if row.change then
			theme.text(valueLeft - 8, rowY + 2, fontSize.small, "UI BOLD", row.changeColor, row.change, "RIGHT_X")
			changed = true
		end
		rowY = rowY + ROW_STEP
	end
	if changed then
		theme.text(left, rowY, fontSize.small, "UI", colors.faint, "Coloured %: change since you opened the build")
		rowY = rowY + ROW_STEP - 4
	end
	rowY = drawWarnings(build, left, rowY + 4, inner) + 18
	-- The app controls (Options, About...) take the panel's bottom; sections that don't fit
	-- above them are left out, ailments first.
	local bottom = main.screenH - 64
	local resources = { }
	-- Mana, spirit and attributes are already in the rows above.
	for _, row in ipairs(overview.resources(output)) do
		if row[1] ~= "Mana" and row[1] ~= "Spirit" and row[1] ~= "Attributes" then
			table.insert(resources, row)
		end
	end
	if #resources > 0 and rowY + sectionHeight(#resources, ROW_STEP - 2) <= bottom then
		rowY = drawResources(resources, left, rowY, inner) + 10
	end
	local ailments = overview.ailments(output)
	if #ailments > 0 and rowY + sectionHeight(math.ceil(#ailments / 2), AILMENT_STEP) <= bottom then
		drawAilments(ailments, left, rowY, inner)
	end
end

function shell.draw(build)
	state.buttons = { }
	drawHeader(build)
	drawPanel(build)
	loadouts.drawMenu(build)
	SetDrawLayer(5, 0)
	state.afterBuild = true
end

-- Exposed for tests.
shell.pointChips = pointChips
shell.panelRows = panelRows

loadPanelHidden()

return shell
