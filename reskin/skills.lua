-- The Skills tab: skill groups sorted by what they do (damage, buffs, minions...), and an
-- editor for the selected group: gem levels and quality, on/off, and what each gem is worth
-- to your damage and defense. Adding, removing or changing gems opens PoB's own editor.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local sources = require("reskin.sources")
local poe2 = require("reskin.poe2")
local colors = theme.colors

local skills = { }

local PAD = 20
local LIST_WIDTH = 360
local BACK_BAR = 44
local ROW_HEIGHT = 34
local SCROLL_STEP = 60

local ROLES = {
	{ id = "damage", title = "Damage" },
	{ id = "buffs", title = "Buffs and auras" },
	{ id = "curses", title = "Curses and marks" },
	{ id = "minions", title = "Minions" },
	{ id = "movement", title = "Movement" },
	{ id = "other", title = "Other" },
}
-- Gem tags that place a group in a role, checked in this order.
local ROLE_TAGS = {
	{ "curses", { "curse", "mark" } },
	{ "buffs", { "aura", "herald", "banner", "link", "warcry", "persistent", "buff" } },
	{ "minions", { "minion" } },
	{ "movement", { "movement", "travel", "blink" } },
}
local SOCKET_COLORS = { R = "FF6B6B", G = "5FD38A", B = "6FA8FF", W = colors.text, A = colors.faint }

local clicks = ui.clicks()
local state = { }

function skills.setup(build, viewportFunc)
	local skillsTab = build.skillsTab
	local classDraw = getmetatable(skillsTab).Draw
	state = { build = build, classic = false, scroll = 0, worth = { } }
	skillsTab.Draw = function(self, _, inputEvents)
		if state.classic then
			local viewport = viewportFunc()
			local area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
			return classDraw(self, area, inputEvents)
		end
	end
end

function skills.isClassic()
	return state.classic
end

-- Groups ------------------------------------------------------------------------------------

local function effectOf(gem)
	return gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
end

local function isSupport(gem)
	local effect = effectOf(gem)
	return effect and effect.support
end

local function activeNames(group)
	local names = { }
	for _, gem in ipairs(group.gemList) do
		if effectOf(gem) and not isSupport(gem) then
			local effect = effectOf(gem)
			table.insert(names, effect and effect.name or gem.nameSpec)
		end
	end
	return names
end

local function hasTag(group, tags)
	for _, gem in ipairs(group.gemList) do
		local gemTags = gem.gemData and gem.gemData.tags
		if gemTags and not isSupport(gem) then
			for _, tag in ipairs(tags) do
				if gemTags[tag] then
					return true
				end
			end
		end
	end
	return false
end

local function roleOf(build, index, group)
	if index == build.mainSocketGroup then
		return "damage"
	end
	for _, rule in ipairs(ROLE_TAGS) do
		if hasTag(group, rule[2]) then
			return rule[1]
		end
	end
	return group.includeInFullDPS and "damage" or "other"
end

local function groupTitle(group)
	if group.label and group.label ~= "" then
		return group.label
	end
	local names = activeNames(group)
	return #names > 0 and table.concat(names, ", ") or "Empty group"
end

local function sourceText(build, group)
	if group.source then
		return "Granted by " .. sources.describe(build, group.source).label
	end
	if poe2.active() then
		local granted = poe2.supportsGrantedSkill(build, group)
		if granted then
			return "Supports for a skill from " .. sources.describe(build, granted).label
		end
		return poe2.weaponSetLabel(build, group.slot)
	end
	if group.slot then
		local slot = build.itemsTab.slots[group.slot]
		return slot and slot.label or group.slot
	end
end

local function groupMeta(build, group)
	local skillCount, supportCount, unknownCount = 0, 0, 0
	for _, gem in ipairs(group.gemList) do
		if not effectOf(gem) then
			unknownCount = unknownCount + 1
		elseif isSupport(gem) then
			supportCount = supportCount + 1
		else
			skillCount = skillCount + 1
		end
	end
	local parts = { }
	local source = sourceText(build, group)
	if source then
		table.insert(parts, source)
	end
	table.insert(parts, string.format("%d %s, %d %s", skillCount, skillCount == 1 and "skill" or "skills", supportCount, supportCount == 1 and "support" or "supports"))
	if unknownCount > 0 then
		table.insert(parts, unknownCount .. " unknown")
	end
	if not group.enabled then
		table.insert(parts, "off")
	elseif group.slotEnabled == false then
		table.insert(parts, "off with this weapon set")
	end
	return table.concat(parts, " · ")
end

local function groupsByRole(build)
	local byRole = { }
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		local role = roleOf(build, index, group)
		byRole[role] = byRole[role] or { }
		table.insert(byRole[role], { index = index, group = group })
	end
	return byRole
end

local function changed(build, group)
	build.skillsTab:ProcessSocketGroup(group)
	build.skillsTab:AddUndoState()
	build.buildFlag = true
end

-- Worth: what the build loses without each gem ----------------------------------------------
-- One gem per frame: switch it off, run one calculation pass, switch it back on. A full
-- rebuild afterwards puts every shared calculation state back the way PoB keeps it.

local function readTotals(output)
	return { damage = theme.finite(output.CombinedDPS or output.TotalDPS), defense = theme.finite(output.TotalEHP) }
end

local function worthEntry(build, group)
	local entry = state.worth[group]
	if not entry or entry.revision ~= build.outputRevision then
		entry = { revision = build.outputRevision, values = { }, next = 1, base = readTotals(build.calcsTab.mainOutput) }
		state.worth[group] = entry
	end
	return entry
end

local function measureNext(build, group)
	local entry = worthEntry(build, group)
	local gem = group.gemList[entry.next]
	if not gem then
		if not entry.resynced and entry.next > 1 then
			local buildFlag = build.buildFlag
			build.calcsTab:BuildOutput()
			build.buildFlag = buildFlag
			entry.resynced = true
		end
		return
	end
	entry.next = entry.next + 1
	if not gem.enabled or not effectOf(gem) or not isSupport(gem) and #activeNames(group) == 1 then
		return
	end
	gem.enabled = false
	local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
	gem.enabled = true
	if ok and env then
		local totals = readTotals(env.player.output)
		entry.values[gem] = {
			damage = entry.base.damage > 0 and 1 - totals.damage / entry.base.damage or 0,
			defense = entry.base.defense > 0 and 1 - totals.defense / entry.base.defense or 0,
		}
	end
end

local function worthText(entry, gem, group)
	if not effectOf(gem) then
		return "not counted", colors.faint, 0
	end
	if not isSupport(gem) and #activeNames(group) == 1 then
		return "the skill itself", colors.faint, 0
	end
	if not gem.enabled then
		return "off", colors.faint, 0
	end
	local value = entry.values[gem]
	if not value then
		return "measuring...", colors.faint, 0
	end
	local biggest = math.max(value.damage, value.defense)
	if biggest < 0.005 then
		return "no change", colors.faint, 0
	end
	local label = value.damage >= value.defense and "damage" or "defense"
	return string.format("-%d%% %s", math.floor(biggest * 100 + 0.5), label), colors.text, biggest
end

-- Drawing -----------------------------------------------------------------------------------

local function drawGroupCard(build, entry, x, y, width)
	local group = entry.group
	local selected = state.selected == group
	local height = 58
	local fill = selected and colors.tile or clicks:hovered(x, y, width, height) and "1A2443" or colors.panel
	theme.box(x, y, width, height, fill, selected and colors.accent or colors.line, 10)
	local titleColor = group.enabled and colors.text or colors.faint
	local titleWidth = width - 28
	if entry.index == build.mainSocketGroup then
		theme.box(x + width - 62, y + 10, 50, 20, "3A2C0E", colors.accent, 10)
		theme.text(x + width - 37, y + 12, 12, "UI BOLD", colors.accentText, "Main", "CENTER_X")
		titleWidth = titleWidth - 60
	end
	theme.text(x + 14, y + 10, 15, "UI BOLD", titleColor, ui.fit(15, "UI BOLD", groupTitle(group), titleWidth))
	theme.text(x + 14, y + 34, 13, "UI", colors.muted, ui.fit(13, "UI", groupMeta(build, group), width - 28))
	clicks:add({ x = x, y = y, w = width, h = height }, function()
		state.selected = group
	end)
	return height
end

local function drawList(build, x, y, width, height)
	theme.rect(x, y, width, height, "131A33")
	theme.rect(x + width - 1, y, 1, height, colors.line)
	local listRect = { x = x, y = y, w = width, h = height }
	SetViewport(x, y, width, height)
	clicks:at(x, y, listRect)
	local byRole = groupsByRole(build)
	local cy = 16 - state.scroll
	theme.text(PAD, cy, 18, "UI BOLD", colors.text, "Skill groups")
	cy = cy + 36
	for _, role in ipairs(ROLES) do
		local list = byRole[role.id]
		if list then
			theme.text(PAD, cy, 13, "UI BOLD", colors.faint, role.title)
			cy = cy + 22
			for _, entry in ipairs(list) do
				state.selected = state.selected or entry.group
				cy = cy + drawGroupCard(build, entry, PAD, cy, width - PAD * 2) + 8
			end
			cy = cy + 8
		end
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.listRect, state.listContent = listRect, cy + state.scroll
end

local function stepper(x, y, value, onChange)
	ui.button(clicks, x, y, "-", false, function() onChange(-1) end)
	theme.text(x + 52, y + 7, 15, "UI BOLD", colors.text, tostring(value), "CENTER_X")
	ui.button(clicks, x + 72, y, "+", false, function() onChange(1) end)
end

local function gemColor(gem)
	local color = gem.color and tostring(gem.color):match("%^x(%x%x%x%x%x%x)")
	return color or colors.muted
end

local function drawGemRow(build, group, gem, entry, x, y, width)
	theme.rect(x + 2, y + 10, 10, 10, gemColor(gem), 5)
	local effect = effectOf(gem)
	local name = effect and effect.name or gem.nameSpec
	theme.text(x + 22, y + 6, 15, "UI BOLD", gem.enabled and colors.text or colors.faint, ui.fit(15, "UI BOLD", name, width - 470))
	-- Tag: active skills, and gems PoB doesn't know (misspelt, or from the other game).
	local tag = not effect and "Unknown gem" or not isSupport(gem) and "Skill"
	if tag then
		local nameW = theme.width(15, "UI BOLD", ui.fit(15, "UI BOLD", name, width - 470))
		local tagW = theme.width(12, "UI", tag) + 16
		theme.box(x + 30 + nameW, y + 6, tagW, 20, effect and colors.track or "2E1A22", effect and colors.track or "7A2E2A", 6)
		theme.text(x + 30 + nameW + tagW / 2, y + 8, 12, "UI", effect and colors.muted or colors.bad, tag, "CENTER_X")
	end
	local col = x + width - 440
	stepper(col, y - 2, gem.level, function(step)
		gem.level = math.max(1, gem.level + step)
		changed(build, group)
	end)
	stepper(col + 120, y - 2, gem.quality or 0, function(step)
		gem.quality = math.max(0, (gem.quality or 0) + step)
		changed(build, group)
	end)
	local text, color, fraction = worthText(entry, gem, group)
	theme.text(col + 250, y + 6, 14, "UI BOLD", color, text)
	if fraction > 0 then
		theme.rect(col + 250, y + 26, 120, 4, colors.track, 2)
		theme.rect(col + 250, y + 26, math.max(4, 120 * math.min(1, fraction * 2)), 4, colors.accent, 2)
	end
	ui.button(clicks, x + width - 50, y - 2, gem.enabled and "On" or "Off", gem.enabled, function()
		gem.enabled = not gem.enabled
		changed(build, group)
	end)
end

-- PoE2: skills aren't in items, a group belongs to a weapon set or to both.
local function drawWeaponSet(build, group, x, y)
	local current = poe2.weaponSetLabel(build, group.slot)
	theme.text(x, y + 8, 13, "UI", colors.muted, "Weapon set")
	local cx = x + 90
	for _, option in ipairs({ { "Both", nil }, { "Set I", "Weapon 1" }, { "Set II", "Weapon 1 Swap" } }) do
		local active = (option[2] == nil and current == nil) or (option[2] and poe2.weaponSetLabel(build, option[2]) == current and current ~= nil)
		cx = cx + ui.button(clicks, cx, y, option[1], active, function()
			group.slot = option[2]
			changed(build, group)
		end) + 6
	end
	if group.enabled and group.slotEnabled == false then
		theme.text(cx + 10, y + 8, 13, "UI", colors.warn, "Off right now: the other weapon set is active.")
	end
	return y + 46
end

local function drawSockets(build, group, x, y)
	if poe2.active() then
		return drawWeaponSet(build, group, x, y)
	end
	local slot = group.slot and build.itemsTab.slots[group.slot]
	local item = slot and build.itemsTab.items[slot.selItemId]
	if not item or not item.sockets or #item.sockets == 0 then
		return y
	end
	theme.text(x, y + 2, 13, "UI", colors.muted, "Sockets on " .. (item.title or item.name))
	local sx = x + theme.width(13, "UI", "Sockets on " .. (item.title or item.name)) + 14
	local lastGroup
	for _, socket in ipairs(item.sockets) do
		if lastGroup and socket.group == lastGroup then
			theme.rect(sx - 8, y + 9, 8, 3, colors.faint)
		elseif lastGroup then
			sx = sx + 6
		end
		theme.rect(sx, y + 3, 14, 14, SOCKET_COLORS[socket.color] or colors.faint, 7)
		sx = sx + 22
		lastGroup = socket.group
	end
	return y + 32
end

local function groupIndex(build, group)
	for index, other in ipairs(build.skillsTab.socketGroupList) do
		if other == group then
			return index
		end
	end
end

local function drawEditorHeader(build, group, x, y, width)
	theme.text(x, y, 26, "UI DISPLAY", group.enabled and colors.text or colors.faint, ui.fit(26, "UI DISPLAY", groupTitle(group), width))
	local index = groupIndex(build, group)
	local isMain = index == build.mainSocketGroup
	local output = build.calcsTab.mainOutput or { }
	local subtitle = isMain and ((theme.number(output.CombinedDPS or output.TotalDPS or 0)) .. " damage per second. This is your main skill.") or groupMeta(build, group)
	theme.text(x, y + 36, 14, "UI", colors.muted, subtitle)
	local cx = x
	local cy = y + 66
	local buttons = {
		{ isMain and "Main skill" or "Set as main skill", isMain, function()
			build.mainSocketGroup = index
			build.buildFlag = true
		end },
		{ group.enabled and "Enabled" or "Disabled", group.enabled, function()
			group.enabled = not group.enabled
			changed(build, group)
		end },
		{ "Count in full DPS", group.includeInFullDPS, function()
			group.includeInFullDPS = not group.includeInFullDPS
			changed(build, group)
		end },
	}
	for _, button in ipairs(buttons) do
		cx = cx + ui.button(clicks, cx, cy, button[1], button[2], button[3]) + 8
	end
	return cy + 48
end

local function drawEditor(build, x, y, width, height)
	local group = state.selected
	if not group then
		theme.text(x + PAD, y + 20, 16, "UI BOLD", colors.text, "No skill groups yet")
		ui.button(clicks, x + PAD, y + 50, "Add skills in PoB's editor", true, function() state.classic = true end)
		return
	end
	local entry = worthEntry(build, group)
	local cx, inner = x + PAD, width - PAD * 2
	local cy = drawEditorHeader(build, group, cx, y + 20, inner)
	cy = drawSockets(build, group, cx, cy)
	local col = cx + inner - 440
	theme.text(cx, cy, 12, "UI", colors.faint, "Gem")
	theme.text(col + 20, cy, 12, "UI", colors.faint, "Level")
	theme.text(col + 140, cy, 12, "UI", colors.faint, "Quality")
	theme.text(col + 250, cy, 12, "UI", colors.faint, "Without it")
	cy = cy + 22
	for _, gem in ipairs(group.gemList) do
		drawGemRow(build, group, gem, entry, cx, cy, inner)
		theme.rect(cx, cy + ROW_HEIGHT - 4, inner, 1, "222C4D")
		cy = cy + ROW_HEIGHT + 4
	end
	cy = cy + 12
	ui.button(clicks, cx, cy, "Add, remove or change gems", false, function()
		build.skillsTab:SetDisplayGroup(group)
		state.classic = true
	end)
	cy = cy + 52
	for _, line in ipairs(theme.wrap(13, "UI", "Without it = what your main damage or your defense loses when that gem is switched off. The gem with the smallest number is the first one to replace. Levels shown are the gems' own; levels from items are added on top.", inner)) do
		theme.text(cx, cy, 13, "UI", colors.faint, line)
		cy = cy + 18
	end
end

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, "131A33")
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local w = ui.button(clicks, viewport.x + PAD, viewport.y + 6, "< Back to skill groups", false, function() state.classic = false end)
	theme.text(viewport.x + PAD + w + 16, viewport.y + 14, 13, "UI", colors.muted, "PoB's skill editor: add, remove or change gems, sort by DPS, skill sets.")
end

function skills.draw(build, viewport)
	if state.build ~= build then
		return
	end
	clicks:reset()
	SetDrawLayer(1, 0)
	if state.classic then
		drawBackBar(viewport)
		SetDrawLayer(5, 0)
		return
	end
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	-- A group removed in PoB's editor is no longer selectable.
	if state.selected and not groupIndex(build, state.selected) then
		state.selected = nil
	end
	SetDrawLayer(1, 1)
	drawList(build, viewport.x, viewport.y, LIST_WIDTH, viewport.height)
	drawEditor(build, viewport.x + LIST_WIDTH, viewport.y, viewport.width - LIST_WIDTH, viewport.height)
	SetDrawLayer(5, 0)
	if state.selected then
		measureNext(build, state.selected)
	end
end

function skills.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			-- Only clicks on the reskin's own buttons are taken; the rest reach PoB (toasts...).
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif not state.classic and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.listRect and ui.inside(state.listRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.listContent or 0) - state.listRect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
			end
			inputEvents[id] = nil
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks: select a group by its position.
function skills.debugSelect(index, classic)
	state.selected = state.build.skillsTab.socketGroupList[index]
	state.classic = classic or false
end

return skills
