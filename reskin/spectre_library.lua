-- PoB's Spectre Library (and PoE2's beast library), laid out again in the reskin's style.
-- PoB keeps building the popup and owns its behavior (lists, search, filters, gem level,
-- save); this only resizes it, moves its controls, draws the selected spectre's stats and
-- skills as one panel and gives the lists a readable tooltip.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local library = { }

local W = 980
-- Height follows the window (see fitHeight): 600 when there is room.
local H
local PAD = 24
local GAP = 16
local ROW_H = 20
local LIST_Y = 72
local LIST_W, SOURCE_W = 240, 260
local LIST_H
local PANEL_X = PAD + LIST_W + GAP + SOURCE_W + GAP
local PANEL_W = W - PANEL_X - PAD
local HEADER_Y, HEADER_H = 40, 56
local TILES_Y, TILE_H, TILE_GAP = 108, 52, 8
local SKILLS_Y = 236
local SKILL_ROW_H = 22
local SPAWNS_Y, SPAWNS_H

-- Short windows get shorter lists and a smaller spawn list, so Save stays on screen.
local function fitHeight(screenH)
	H = math.max(480, math.min(600, screenH - 40))
	LIST_H = H - 220
	SPAWNS_H = H >= 560 and 88 or 48
	SPAWNS_Y = H - 90 - SPAWNS_H
end

-- PoB's stat labels: the field each keeps its value in, drawn now by the panel.
local STAT_LABELS = {
	"lifeLabel", "energyshieldLabel", "armourLabel", "evasionLabel",
	"blockLabel", "resistsLabel", "movementSpeedLabel",
}

-- Tiles: { title, label control, value field, title color, columns }.
local TILE_ROWS = {
	{
		{ "Life", "lifeLabel", "lifeValue", colors.bad, 1 },
		{ "Energy shield", "energyshieldLabel", "energyShieldValue", colors.info, 1 },
		{ "Armour", "armourLabel", "armourValue", colors.muted, 1 },
		{ "Evasion", "evasionLabel", "evasionValue", colors.good, 1 },
	},
	{
		{ "Block", "blockLabel", "blockValue", colors.muted, 1 },
		{ "Resistances", "resistsLabel", "resistsValue", colors.muted, 2 },
		{ "Movement", "movementSpeedLabel", "movementSpeedValue", colors.muted, 1 },
	},
}

-- PoB anchors controls without an anchor to the popup's top centre.
local function centred(left, width)
	return left + width / 2 - W / 2
end

local function formatValue(field, value)
	if type(value) ~= "number" then
		return value ~= nil and tostring(value) or "-"
	end
	return field == "blockValue" and value .. "%" or theme.number(value)
end

local function selectedMinion(build, controls)
	return controls.minionNameLabel.labelText and build.data.minions[build.lastSelectedMinion]
end

local function minionSummary(minion)
	local parts = { }
	if minion.monsterCategory then
		table.insert(parts, minion.monsterCategory)
	end
	table.insert(parts, string.format("x%.2f damage", minion.damage or 1))
	if minion.attackTime then
		table.insert(parts, string.format("%.2f attacks/s", 1 / minion.attackTime))
	end
	if minion.spectreReservation then
		table.insert(parts, string.format("%s spirit", tostring(minion.spectreReservation)))
	end
	return table.concat(parts, "  ·  ")
end

local function skillNames(build, minion)
	local names = { }
	for _, skillId in ipairs(minion.skillList or { }) do
		local skill = build.data.skills[skillId]
		if skill then
			table.insert(names, { name = skill.name, color = data.skillColorMap[skill.color] })
		end
	end
	return names
end

local function drawHeader(x, y, minion)
	theme.box(x, y, PANEL_W, HEADER_H, colors.well, colors.control, theme.radius.tile)
	if not minion then
		theme.text(x + 14, y + 18, fontSize.heading, "UI", colors.faint, "Pick a spectre to see its stats")
		return
	end
	theme.text(x + 14, y + 8, fontSize.title, "UI BOLD", colors.text, minion.name)
	theme.text(x + 14, y + 32, fontSize.small, "UI", colors.muted, minionSummary(minion))
end

local function drawTile(x, y, w, spec, controls)
	local title, labelName, field, titleColor = spec[1], spec[2], spec[3], spec[4]
	local label = controls[labelName]
	theme.box(x, y, w, TILE_H, colors.tile, colors.line, theme.radius.tile)
	theme.text(x + 10, y + 7, fontSize.small, "UI", titleColor, title)
	theme.text(x + 10, y + 25, fontSize.value, "UI BOLD", colors.text, formatValue(field, label and label[field]))
end

local function drawTiles(x, y, controls)
	local cell = (PANEL_W - 3 * TILE_GAP) / 4
	for rowIndex, row in ipairs(TILE_ROWS) do
		local tx = x
		local ty = y + (rowIndex - 1) * (TILE_H + TILE_GAP)
		for _, spec in ipairs(row) do
			local columns = spec[5]
			local w = cell * columns + TILE_GAP * (columns - 1)
			drawTile(tx, ty, w, spec, controls)
			tx = tx + w + TILE_GAP
		end
	end
end

-- Two columns of skill chips between the tiles and the spawn list; "+N more" when they don't fit.

local function drawSkill(x, y, w, text, color)
	theme.box(x, y, w, SKILL_ROW_H - 4, colors.tile, colors.line, theme.radius.control)
	theme.text(x + 10, y + 2, fontSize.body, "UI", color, ui.fit(fontSize.body, "UI", text, w - 20))
end

local function drawSkills(x, y, build, minion)
	local skills = skillNames(build, minion)
	theme.text(x, y, fontSize.small, "UI BOLD", colors.muted, string.format("SKILLS (%d)", #skills))
	if #skills == 0 then
		theme.text(x, y + 22, fontSize.body, "UI", colors.faint, "No skills")
		return
	end
	local room = math.max(1, math.floor((SPAWNS_Y - 30 - SKILLS_Y - 20) / SKILL_ROW_H)) * 2
	local colW = (PANEL_W - TILE_GAP) / 2
	for index, skill in ipairs(skills) do
		local column, row = (index - 1) % 2, math.floor((index - 1) / 2)
		local sx, sy = x + column * (colW + TILE_GAP), y + 20 + row * SKILL_ROW_H
		if index == room and #skills > room then
			drawSkill(sx, sy, colW, string.format("+%d more (see tooltip)", #skills - room + 1), colors.faint)
			return
		end
		drawSkill(sx, sy, colW, (skill.color or "") .. skill.name, colors.text)
	end
end

local function drawPanel(build, popup)
	local px, py = popup:GetPos()
	local x = px + PANEL_X
	local minion = selectedMinion(build, popup.controls)
	drawHeader(x, py + HEADER_Y, minion)
	drawTiles(x, py + TILES_Y, popup.controls)
	if minion then
		drawSkills(x, py + SKILLS_Y, build, minion)
	end
end

local function tooltipRow(label, value)
	return theme.esc("muted") .. label .. "  " .. theme.esc("text") .. value
end

local function resistLine(minion, companion)
	local function resist(name)
		local value = companion and minion["companion" .. name .. "Resist"] or minion[name:lower() .. "Resist"]
		return tostring(value or 0)
	end
	return theme.esc("fire") .. resist("Fire") .. theme.esc("muted") .. " / " .. theme.esc("cold") .. resist("Cold")
		.. theme.esc("muted") .. " / " .. theme.esc("lightning") .. resist("Lightning")
		.. theme.esc("muted") .. " / " .. theme.esc("chaos") .. resist("Chaos")
end

local function addStatLines(tooltip, minion, companion)
	tooltip:AddLine(16, tooltipRow("Life", string.format("x%.2f", minion.life)), "UI")
	if minion.energyShield then
		tooltip:AddLine(16, tooltipRow("Energy shield", string.format("%d%% of life", minion.energyShield * 100)), "UI")
	end
	if minion.armour then
		tooltip:AddLine(16, tooltipRow("Armour", string.format("x%.2f", 1 + minion.armour)), "UI")
	end
	if minion.evasion then
		tooltip:AddLine(16, tooltipRow("Evasion", string.format("x%.2f", 1 + minion.evasion)), "UI")
	end
	tooltip:AddLine(16, tooltipRow("Resistances", resistLine(minion, companion)), "UI")
	tooltip:AddLine(16, tooltipRow("Damage", string.format("x%.2f", minion.damage)), "UI")
	tooltip:AddLine(16, tooltipRow("Attack speed", string.format("%.2f /s", 1 / minion.attackTime)), "UI")
	tooltip:AddLine(16, tooltipRow("Movement", string.format("%.1f m/s", minion.baseMovementSpeed / 10)), "UI")
end

-- Shorter and larger than PoB's: name, kind, stats, skills, where it spawns.
local function minionTooltip(build)
	return function(list, tooltip, index, minionId)
		if not tooltip:CheckForUpdate(minionId) then
			return
		end
		local minion = build.data.minions[minionId]
		tooltip.color = { 0.42, 0.33, 0.15 }
		tooltip:AddLine(20, theme.esc("text") .. minion.name, "UI BOLD")
		tooltip:AddLine(14, theme.esc("muted") .. minionSummary(minion), "UI")
		tooltip:AddSeparator(8)
		addStatLines(tooltip, minion, list.showCompanionStats)
		local skills = skillNames(build, minion)
		if #skills > 0 then
			tooltip:AddSeparator(8)
			for _, skill in ipairs(skills) do
				tooltip:AddLine(16, (skill.color or theme.esc("text")) .. skill.name, "UI")
			end
		end
		if #(minion.spawnLocation or { }) > 0 then
			tooltip:AddSeparator(8)
			tooltip:AddLine(14, theme.esc("muted") .. "Spawns in " .. table.concat(minion.spawnLocation, ", "), "UI")
		end
	end
end

local function resizePopup(popup)
	popup.width, popup.height = W, H
	popup.x = function()
		return math.floor((main.screenW - W) / 2)
	end
	popup.y = function()
		return math.floor((main.screenH - H) / 2)
	end
end

local function placeLists(controls, tooltip)
	local list, source = controls.list, controls.source
	list.x, list.y, list.width, list.height = centred(PAD, LIST_W), LIST_Y, LIST_W, LIST_H
	source.x, source.y = centred(PAD + LIST_W + GAP, SOURCE_W), LIST_Y + 40
	source.width, source.height = SOURCE_W, LIST_H - 40
	source.controls.sortModeDropDown.width = SOURCE_W
	source.controls.searchText.width = SOURCE_W - source.controls.searchModeDropDown.width - 2
	for _, control in ipairs({ list, source }) do
		control.rowHeight = ROW_H
		control.AddValueTooltip = tooltip
	end
end

local function placePanel(popup, controls)
	for _, name in ipairs(STAT_LABELS) do
		if controls[name] then
			controls[name].Draw = function() end
		end
	end
	local gemLevel, gemLabel = controls.minionGemLevel, controls.minionGemLevelLabel
	gemLevel:SetAnchor("TOPLEFT", popup, "TOPLEFT", PANEL_X + PANEL_W - gemLevel.width - 14, HEADER_Y + (HEADER_H - 20) / 2)
	gemLabel:SetAnchor("RIGHT", gemLevel, "LEFT", -6, 0)
	local spawns = controls.spawnLocations
	spawns:SetAnchor("TOPLEFT", popup, "TOPLEFT", PANEL_X, SPAWNS_Y)
	spawns.width, spawns.height, spawns.rowHeight = PANEL_W, SPAWNS_H, ROW_H
end

local function restyle(build, popup)
	local controls = popup and popup.controls
	if not (controls and controls.list and controls.source and controls.minionNameLabel) then
		return
	end
	fitHeight(main.screenH)
	resizePopup(popup)
	placeLists(controls, minionTooltip(build))
	placePanel(popup, controls)
	controls.minionNameLabel.labelText = nil
	controls.minionNameLabel.Draw = function() end
	-- Controls draw in no fixed order; the panel goes first so the gem level field stays on top.
	local drawControls = popup.DrawControls
	function popup:DrawControls(...)
		drawPanel(build, self)
		return drawControls(self, ...)
	end
	controls.save.y, controls.cancel.y = H - 40, H - 40
end

function library.apply(buildMode)
	local open = buildMode.OpenSpectreLibrary
	function buildMode:OpenSpectreLibrary(...)
		open(self, ...)
		restyle(self, main.popups[1])
	end
end

return library
