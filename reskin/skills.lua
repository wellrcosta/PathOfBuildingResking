-- The Skills tab: the skill groups on the left (PoE1: under the item they are socketed in;
-- PoE2: by what they do), and PoB's own group editor on the right (gem names, levels, quality,
-- on/off, count, slot), with what each gem is worth to your damage and defense next to it.
-- PoB's full screen (skill sets, gem options) is one click away.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local art = require("reskin.art")
local sources = require("reskin.sources")
local poe2 = require("reskin.poe2")
local focus = require("reskin.focus")
local colors = theme.colors
local fontSize = theme.fontSize

local skills = { }

local PAD = 20
local LIST_WIDTH = 360
local BACK_BAR = 44
local HEADER_HEIGHT = 112
local SCROLL_STEP = 60

-- PoE2 list sections.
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
local SOCKET_COLORS = { R = colors.socketR, G = colors.socketG, B = colors.socketB, W = colors.text, A = colors.faint }
local RARITY_COLORS = { RARE = colors.rarityRare, UNIQUE = colors.rarityUnique, RELIC = colors.rarityRelic, MAGIC = colors.rarityMagic }

local clicks = ui.clicks()
local state = { }

-- PoB's editor ----------------------------------------------------------------------------
-- PoB draws its whole Skills screen: its group list, gem options and skill set picker on the
-- left, the selected group's editor to the right of them. In the compact layout the reskin's
-- list replaces PoB's: those controls are hidden and the editor moves to the top left.

-- Hides, outside PoB's full screen, every control that isn't part of the group editor. Gem
-- rows are created as groups grow, so new controls are wrapped as they appear.
local function hideListControls(skillsTab)
	for _, control in pairs(skillsTab.controls) do
		if not control.reskinWrapped and control ~= skillsTab.controls.groupList and control ~= skillsTab.controls.scrollBarH then
			control.reskinWrapped = true
			if not ui.anchoredTo(control, skillsTab.anchorGroupDetail) then
				local shown = control.shown
				control.shown = function(self)
					if not state.classic then
						return false
					end
					if type(shown) == "function" then
						return shown(self)
					end
					return shown ~= false
				end
			end
		end
	end
end

-- PoB's group list stays (the editor is anchored to it) but, in the compact layout, takes no
-- space, draws nothing and takes no clicks. Its class methods are shadowed on the instance
-- only in that layout: PoB's own Draw calls its parent's through the instance, so wrapping
-- it would recurse.
local function noDraw() end
local function noMouse() return false end

local function wrapGroupList(skillsTab)
	local groupList = skillsTab.controls.groupList
	local x, y, width = groupList.x, groupList.y, groupList.width
	state.placeGroupList = function()
		if state.classic then
			groupList.x, groupList.y, groupList.width = x, y, width
			groupList.Draw, groupList.IsMouseOver = nil, nil
		else
			groupList.x, groupList.y, groupList.width = 0, 0, 0
			groupList.Draw, groupList.IsMouseOver = noDraw, noMouse
		end
	end
end

function skills.setup(build, viewportFunc)
	local skillsTab = build.skillsTab
	local classDraw = getmetatable(skillsTab).Draw
	state = { build = build, classic = false, scroll = 0, worth = { } }
	wrapGroupList(skillsTab)
	skillsTab.Draw = function(self, _, inputEvents)
		local viewport = viewportFunc()
		hideListControls(self)
		state.placeGroupList()
		local area
		if state.classic then
			area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
		else
			area = { x = viewport.x + LIST_WIDTH, y = viewport.y + HEADER_HEIGHT, width = viewport.width - LIST_WIDTH, height = viewport.height - HEADER_HEIGHT }
		end
		return classDraw(self, area, inputEvents)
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
			table.insert(names, effectOf(gem).name or gem.nameSpec)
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

local function groupIndex(build, group)
	for index, other in ipairs(build.skillsTab.socketGroupList) do
		if other == group then
			return index
		end
	end
end

-- PoE2: sections by what the groups do.
local function sectionsByRole(build)
	local byRole = { }
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		local role = roleOf(build, index, group)
		byRole[role] = byRole[role] or { }
		table.insert(byRole[role], { index = index, group = group })
	end
	local sections = { }
	for _, role in ipairs(ROLES) do
		if byRole[role.id] then
			table.insert(sections, { title = role.title, entries = byRole[role.id] })
		end
	end
	return sections
end

-- PoE1: sections by the item the gems are socketed in, in PoB's slot order, then groups
-- granted by items or passives, then groups not in any item.
local function sectionsBySlot(build)
	local itemsTab = build.itemsTab
	local bySlot = { }
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		local key = group.source and "granted" or group.slot or "none"
		bySlot[key] = bySlot[key] or { }
		table.insert(bySlot[key], { index = index, group = group })
	end
	local sections = { }
	for _, slot in ipairs(itemsTab.orderedSlots) do
		if bySlot[slot.slotName] then
			table.insert(sections, { title = slot.label or slot.slotName, slot = slot, entries = bySlot[slot.slotName] })
		end
	end
	if bySlot.granted then
		table.insert(sections, { title = "Granted by items and passives", entries = bySlot.granted })
	end
	if bySlot.none then
		table.insert(sections, { title = "Not socketed in an item", entries = bySlot.none })
	end
	return sections
end

local function selectGroup(build, group)
	local skillsTab = build.skillsTab
	skillsTab:SetDisplayGroup(group)
	skillsTab.controls.groupList.selValue = group
	skillsTab.controls.groupList.selIndex = group and groupIndex(build, group)
end

local function newGroup(build)
	local group = { label = "", enabled = true, gemList = { } }
	table.insert(build.skillsTab.socketGroupList, group)
	selectGroup(build, group)
	build.skillsTab:AddUndoState()
	build.buildFlag = true
end

local function deleteGroup(build, group)
	local groupList = build.skillsTab.controls.groupList
	local index = groupIndex(build, group)
	if index and not group.source then
		groupList:OnSelDelete(index, group)
	end
end

-- Worth: what the build loses without each gem ----------------------------------------------
-- One gem per frame: switch it off, run one calculation pass, switch it back on. A full
-- rebuild afterwards puts every shared calculation state back the way PoB keeps it.

local function readTotals(output)
	return { damage = output.CombinedDPS or output.TotalDPS, defense = output.TotalEHP }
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
			damage = theme.loss(entry.base.damage, totals.damage),
			defense = theme.loss(entry.base.defense, totals.defense),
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

-- List --------------------------------------------------------------------------------------

local function drawSocketDots(item, x, y)
	local lastGroup
	for _, socket in ipairs(item.sockets or { }) do
		if lastGroup and socket.group == lastGroup then
			theme.rect(x - 6, y + 5, 6, 2, colors.faint)
		elseif lastGroup then
			x = x + 5
		end
		theme.rect(x, y, 12, 12, SOCKET_COLORS[socket.color] or colors.faint, 6)
		x = x + 18
		lastGroup = socket.group
	end
end

local function drawSectionTitle(build, section, x, y, width)
	theme.text(x, y, fontSize.body, "UI BOLD", colors.faint, section.title)
	local item = section.slot and build.itemsTab.items[section.slot.selItemId]
	if not item then
		return y + 24
	end
	local titleW = theme.width(fontSize.body, "UI BOLD", section.title)
	local socketsW = item.sockets and #item.sockets * 20 or 0
	ui.fitted(x + titleW + 8, y, fontSize.body, "UI", RARITY_COLORS[item.rarity] or colors.text, item.title or item.name, width - titleW - socketsW - 20)
	drawSocketDots(item, x + width - socketsW, y + 2)
	return y + 26
end

local function gemColor(gem)
	local color = gem.color and tostring(gem.color):match("%^x(%x%x%x%x%x%x)")
	return color or colors.muted
end

local function drawGroupCard(build, entry, x, y, width)
	local group = entry.group
	local selected = build.skillsTab.displayGroup == group
	local height = 58
	local fill = selected and colors.tile or clicks:hovered(x, y, width, height) and colors.raised or colors.panel
	theme.box(x, y, width, height, fill, selected and colors.accent or colors.line, theme.radius.tile)
	local titleWidth = width - 28
	if entry.index == build.mainSocketGroup then
		theme.box(x + width - 62, y + 10, 50, 20, colors.accentFill, colors.accent, theme.radius.control)
		theme.text(x + width - 37, y + 12, fontSize.small, "UI BOLD", colors.accentText, "Main", "CENTER_X")
		titleWidth = titleWidth - 60
	end
	ui.fitted(x + 14, y + 10, fontSize.heading, "UI BOLD", group.enabled and colors.text or colors.faint, groupTitle(group), titleWidth)
	-- One icon per gem (its art; a dot in its color until the art is there): supports smaller.
	local dx = x + 14
	for _, gem in ipairs(group.gemList) do
		local support = isSupport(gem)
		local image = art.gem(gem.gemData and gem.gemData.name or gem.nameSpec)
		local size = image and (support and 16 or 20) or (support and 8 or 12)
		if image then
			art.draw(image, dx, y + 40 - size / 2, size, size)
		else
			theme.rect(dx, y + 40 - size / 2, size, size, gemColor(gem), size / 2)
		end
		dx = dx + size + 5
	end
	ui.fitted(dx + 6, y + 33, fontSize.body, "UI", colors.muted, groupMeta(build, group), x + width - dx - 20)
	clicks:add({ x = x, y = y, w = width, h = height }, function()
		selectGroup(build, group)
	end)
	return height
end

local function drawList(build, x, y, width, height)
	theme.rect(x, y, width, height, colors.chrome)
	theme.rect(x + width - 1, y, 1, height, colors.line)
	local listRect = { x = x, y = y, w = width, h = height }
	SetViewport(x, y, width, height)
	clicks:at(x, y, listRect)
	local cy = 16 - state.scroll
	theme.text(PAD, cy + 6, fontSize.title, "UI BOLD", colors.text, "Skill groups")
	ui.button(clicks, width - PAD - ui.buttonWidth("New group"), cy, "New group", false, function() newGroup(build) end)
	cy = cy + 48
	local sections = poe2.active() and sectionsByRole(build) or sectionsBySlot(build)
	for _, section in ipairs(sections) do
		cy = drawSectionTitle(build, section, PAD, cy, width - PAD * 2)
		for _, entry in ipairs(section.entries) do
			cy = cy + drawGroupCard(build, entry, PAD, cy, width - PAD * 2) + 8
		end
		cy = cy + 10
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.listRect, state.listContent = listRect, cy + state.scroll
end

-- Editor ------------------------------------------------------------------------------------

local function drawHeader(build, group, x, y, width)
	theme.rect(x, y, width, HEADER_HEIGHT, colors.ground)
	local cx, inner = x + PAD, width - PAD * 2
	if not group then
		theme.text(cx, y + 20, fontSize.title, "UI BOLD", colors.text, "No skill group selected")
		theme.text(cx, y + 54, fontSize.body, "UI", colors.muted, "Pick one on the left, or start a new one.")
		return
	end
	ui.fitted(cx, y + 18, fontSize.title, "UI BOLD", group.enabled and colors.accentText or colors.faint, groupTitle(group):upper(), inner)
	local index = groupIndex(build, group)
	local isMain = index == build.mainSocketGroup
	local output = build.calcsTab.mainOutput or { }
	local subtitle = isMain and (theme.number(output.CombinedDPS or output.TotalDPS or 0) .. " damage per second. This is your main skill.") or groupMeta(build, group)
	ui.fitted(cx, y + 48, fontSize.body, "UI", colors.muted, subtitle, inner)
	local bx = cx
	bx = bx + ui.button(clicks, bx, y + 72, isMain and "Main skill" or "Set as main skill", isMain, function()
		build.mainSocketGroup = index
		build.buildFlag = true
	end) + 8
	if not group.source then
		bx = bx + ui.button(clicks, bx, y + 72, "Delete group", false, function() deleteGroup(build, group) end) + 8
	end
	local full = "PoB's full screen (skill sets, gem options)"
	ui.button(clicks, cx + inner - ui.buttonWidth(full), y + 72, full, false, function() state.classic = true end)
end

-- The worth column sits right of the widest gem row: rows differ (only skill gems have a
-- count, PoE2 rows have a corruption picker), so all shown controls of all rows count.
local ROW_CONTROLS = { "enabled", "count", "corruptLevel", "enableGlobal1", "enableGlobal2" }

local function worthColumnX(slots, rowCount)
	local right
	for index = 1, rowCount do
		for _, name in ipairs(ROW_CONTROLS) do
			local control = slots[index] and slots[index][name]
			if control and control:IsShown() then
				local x = control:GetPos()
				local w = control:GetSize()
				right = math.max(right or 0, x + w)
			end
		end
	end
	return right and right + 24
end

local function drawWorth(build, group)
	local entry = worthEntry(build, group)
	local slots = build.skillsTab.gemSlots
	local x = worthColumnX(slots, #group.gemList)
	if not x then
		return
	end
	local focused = focus.get("gem")
	for index, gem in ipairs(group.gemList) do
		local nameSpec = slots[index] and slots[index].nameSpec
		if nameSpec and nameSpec:IsShown() then
			local nameX, y = nameSpec:GetPos()
			if focused and focused.gem == gem then
				focus.outline(nameX, y, x - nameX - 12, nameSpec.height or 20)
			end
			if index == 1 then
				theme.text(x, y - 20, fontSize.body, "UI", colors.faint, "Without it")
			end
			local text, color, fraction = worthText(entry, gem, group)
			theme.text(x, y + 2, fontSize.body, "UI BOLD", color, text)
			if fraction > 0 then
				local barX = x + theme.width(fontSize.body, "UI BOLD", text) + 10
				theme.rect(barX, y + 8, 80, 4, colors.track, 2)
				theme.rect(barX, y + 8, math.max(4, 80 * math.min(1, fraction * 2)), 4, colors.accent, 2)
			end
		end
	end
end

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, colors.chrome)
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local w = ui.button(clicks, viewport.x + PAD, viewport.y + 6, "< Back to skill groups", false, function() state.classic = false end)
	theme.text(viewport.x + PAD + w + 16, viewport.y + 14, fontSize.body, "UI", colors.muted, "PoB's full skills screen: skill sets, gem options, sort by DPS.")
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
	local skillsTab = build.skillsTab
	-- Arriving from "where this number comes from": show the group with that gem.
	local focused = focus.get("gem")
	if focused and focus.first("gem-select") then
		state.pickedDefault, state.classic = true, false
		selectGroup(build, focused.group)
	end
	-- Start on the main skill; a group removed elsewhere is no longer shown.
	if skillsTab.displayGroup and not groupIndex(build, skillsTab.displayGroup) then
		selectGroup(build, nil)
	end
	if not state.pickedDefault then
		state.pickedDefault = true
		selectGroup(build, skillsTab.socketGroupList[build.mainSocketGroup] or skillsTab.socketGroupList[1])
	end
	SetDrawLayer(1, 1)
	drawList(build, viewport.x, viewport.y, LIST_WIDTH, viewport.height)
	drawHeader(build, skillsTab.displayGroup, viewport.x + LIST_WIDTH, viewport.y, viewport.width - LIST_WIDTH)
	if skillsTab.displayGroup then
		drawWorth(build, skillsTab.displayGroup)
		measureNext(build, skillsTab.displayGroup)
	end
	SetDrawLayer(5, 0)
end

function skills.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			-- Only clicks on the reskin's own buttons are taken; the rest reach PoB's editor.
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif not state.classic and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.listRect and ui.inside(state.listRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.listContent or 0) - state.listRect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
				inputEvents[id] = nil
			end
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks: select a group by its position.
function skills.debugSelect(index, classic)
	selectGroup(state.build, state.build.skillsTab.socketGroupList[index])
	state.classic = classic or false
end

return skills
