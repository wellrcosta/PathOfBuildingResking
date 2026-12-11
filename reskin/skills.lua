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
local minions = require("reskin.minions")
local gemPicker = require("reskin.gem_picker")
local colors = theme.colors
local fontSize = theme.fontSize

local skills = { }

local PAD = 20
local LIST_WIDTH = 360
-- PoE2's list is one game-like row per skill: name, level, weapon set and damage on one line.
local LIST_WIDTH_POE2 = 400
local ROW_HEIGHT = 92
local ROW_ICON = 40
local SOCKET = 26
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

-- Hides, outside PoB's full screen, every control that isn't part of the group editor (in
-- PoE2 the editor too: the reskin's detail panel replaces it). Gem rows are created as groups
-- grow, so new controls are wrapped as they appear.
local function hideListControls(skillsTab)
	for _, control in pairs(skillsTab.controls) do
		if not control.reskinWrapped and control ~= skillsTab.controls.groupList and control ~= skillsTab.controls.scrollBarH then
			control.reskinWrapped = true
			local inEditor = ui.anchoredTo(control, skillsTab.anchorGroupDetail)
			local shown = control.shown
			control.shown = function(self)
				if not state.classic and (not inEditor or poe2.active()) then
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

local function listWidth()
	return poe2.active() and LIST_WIDTH_POE2 or LIST_WIDTH
end

function skills.setup(build, viewportFunc)
	local skillsTab = build.skillsTab
	local classDraw = getmetatable(skillsTab).Draw
	state = { build = build, classic = false, scroll = 0, worth = { }, damage = { } }
	wrapGroupList(skillsTab)
	skillsTab.Draw = function(self, _, inputEvents)
		local viewport = viewportFunc()
		hideListControls(self)
		state.placeGroupList()
		local area
		if state.classic then
			area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
		else
			area = { x = viewport.x + listWidth(), y = viewport.y + HEADER_HEIGHT, width = viewport.width - listWidth(), height = viewport.height - HEADER_HEIGHT }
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

-- A gem Path of Building doesn't have yet (a new game gem from a guide): PoB keeps it by
-- name but never calculates it.
local function isUnknown(gem)
	return not effectOf(gem) and (gem.nameSpec or "") ~= ""
end

local function unknownNames(group)
	local names = { }
	for _, gem in ipairs(group.gemList) do
		if isUnknown(gem) then
			table.insert(names, gem.nameSpec)
		end
	end
	return names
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

local function minionNames(build, group)
	local names = { }
	for _, entry in ipairs(minions.ofGroup(build, group)) do
		if entry.minionName then
			table.insert(names, entry.minionName)
		end
	end
	return names
end

-- Minion groups are named after their minions too: two "Raise Spectre" groups differ by
-- the spectre each one raises.
local function groupTitle(build, group)
	if group.label and group.label ~= "" then
		return group.label
	end
	local names = activeNames(group)
	if #names == 0 then
		local unknown = unknownNames(group)
		return #unknown > 0 and table.concat(unknown, ", ") or "Empty group"
	end
	local title = table.concat(names, ", ")
	-- Spectres and companions already carry the monster's name ("Spectre: Powered Zealot").
	local raised = { }
	for _, name in ipairs(minionNames(build, group)) do
		if not title:find(name, 1, true) then
			table.insert(raised, name)
		end
	end
	return #raised > 0 and title .. ": " .. table.concat(raised, ", ") or title
end

-- "x12 · 2,569 DPS", or what a support group is worth.
local function minionSummary(build, group)
	local entry = minions.ofGroup(build, group)[1]
	if not entry then
		return nil
	end
	local parts = { }
	if entry.hits > 1 then
		table.insert(parts, string.format("x%d, %d hits each", entry.spectres, entry.hits))
	elseif entry.count > 1 then
		table.insert(parts, "x" .. entry.count)
	end
	if entry.measured and (entry.counted or entry.index == build.mainSocketGroup) then
		table.insert(parts, theme.number(entry.dps * entry.count) .. " DPS")
	elseif entry.worth and math.max(entry.worth.damage, entry.worth.defense) >= 0.005 then
		local isDamage = entry.worth.damage >= entry.worth.defense
		table.insert(parts, string.format("support, -%d%% %s without", math.floor((isDamage and entry.worth.damage or entry.worth.defense) * 100 + 0.5), isDamage and "dmg" or "def"))
	elseif not entry.counted then
		table.insert(parts, "support")
	end
	return #parts > 0 and table.concat(parts, " · ") or nil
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
	local summary = minionSummary(build, group)
	if summary then
		table.insert(parts, summary)
	end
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
	local activeSet = poe2.activeWeaponSet(itemsTab.activeItemSet)
	local sections, swapSections = { }, { }
	for _, slot in ipairs(itemsTab.orderedSlots) do
		if bySlot[slot.slotName] then
			local section = { title = slot.label or slot.slotName, slot = slot, entries = bySlot[slot.slotName] }
			table.insert(slot.weaponSet and slot.weaponSet ~= activeSet and swapSections or sections, section)
		end
	end
	if bySlot.granted then
		table.insert(sections, { title = "Granted by items and passives", entries = bySlot.granted })
	end
	if bySlot.none then
		table.insert(sections, { title = "Not socketed in an item", entries = bySlot.none })
	end
	-- Spare gems in the weapons not in use: PoB ignores them, so they stay out of the way.
	if #swapSections > 0 then
		table.insert(sections, { title = "Weapon swap (not in use)", toggle = "swapOpen", entries = { } })
		if state.swapOpen then
			for _, section in ipairs(swapSections) do
				table.insert(sections, section)
			end
		end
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

-- From the gem picker: a skill gem starts a new group, a support joins the selected one.
local function addGem(build, gemId, gemData)
	local skillsTab = build.skillsTab
	local group = skillsTab.displayGroup
	if not gemData.grantedEffect.support or not group then
		group = { label = "", enabled = true, gemList = { } }
		table.insert(skillsTab.socketGroupList, group)
	end
	local gem = {
		nameSpec = gemData.name, gemId = gemId, level = 1, quality = skillsTab.defaultGemQuality or 0,
		enabled = true, enableGlobal1 = true, enableGlobal2 = true, count = 1, corrupted = false, corruptLevel = 0,
	}
	table.insert(group.gemList, gem)
	skillsTab:ProcessSocketGroup(group)
	gem.level = skillsTab:ProcessGemLevel(gem.gemData)
	gem.naturalMaxLevel = gem.level
	selectGroup(build, group)
	skillsTab:AddUndoState()
	build.buildFlag = true
end

local function deleteGroup(build, group)
	local groupList = build.skillsTab.controls.groupList
	local index = groupIndex(build, group)
	if index and not group.source then
		groupList:OnSelDelete(index, group)
	end
end

-- Each skill's own numbers, as if it were the main skill (measured below, one group a frame).
local function damageEntry(build, group)
	local entry = state.damage[group]
	return entry and entry.revision == build.outputRevision and entry or nil
end

-- Worth: what the build loses without each gem ----------------------------------------------
-- One gem per frame: switch it off, run one calculation pass, switch it back on. A full
-- rebuild afterwards puts every shared calculation state back the way PoB keeps it.

local function readTotals(output)
	return { damage = minions.totalDamage(output), defense = output.TotalEHP }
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

-- A section that opens and closes the ones after it: "Weapon swap (not in use)".
local function drawToggleTitle(section, x, y, width)
	local open = state[section.toggle]
	theme.text(x, y, fontSize.body, "UI BOLD", colors.faint, section.title)
	theme.text(x + width, y, fontSize.body, "UI", colors.accentText, open and "Hide" or "Show", "RIGHT_X")
	clicks:add({ x = x, y = y - 4, w = width, h = 26 }, function()
		state[section.toggle] = not open
	end)
	return y + 26
end

-- Gems switched on: spare gems kept off (situational ones) don't take a socket.
local function gemCount(section)
	local count = 0
	for _, entry in ipairs(section.entries) do
		if entry.group.enabled then
			for _, gem in ipairs(entry.group.gemList) do
				count = count + (gem.enabled ~= false and 1 or 0)
			end
		end
	end
	return count
end

-- More gems than the item has sockets: guides do it on purpose (one group for every spectre
-- under The Dark Monarch, so PoB counts them), but they can't all be socketed there in game.
local function drawOverflow(item, section, x, y, width)
	local gems, sockets = gemCount(section), #(item.sockets or { })
	if sockets == 0 or gems <= sockets then
		return y
	end
	local text = string.format("%d gems on, %d sockets: not all fit in this item in game. PoB still counts every one; guides do this so PoB counts minions it can't place.", gems, sockets)
	return y + ui.wrapped(x, y, fontSize.small, "UI", colors.warn, text, width) + 8
end

local function drawSectionTitle(build, section, x, y, width)
	if section.toggle then
		return drawToggleTitle(section, x, y, width)
	end
	theme.text(x, y, fontSize.body, "UI BOLD", colors.faint, section.title)
	local item = section.slot and build.itemsTab.items[section.slot.selItemId]
	if not item then
		return y + 24
	end
	local titleW = theme.width(fontSize.body, "UI BOLD", section.title)
	local socketsW = item.sockets and #item.sockets * 20 or 0
	ui.fitted(x + titleW + 8, y, fontSize.body, "UI", RARITY_COLORS[item.rarity] or colors.text, item.title or item.name, width - titleW - socketsW - 20)
	drawSocketDots(item, x + width - socketsW, y + 2)
	return drawOverflow(item, section, x, y + 26, width)
end

local function gemColor(gem)
	local color = gem.color and tostring(gem.color):match("%^x(%x%x%x%x%x%x)")
	return color or colors.muted
end

local function drawGroupCard(build, entry, x, y, width)
	local group = entry.group
	local selected = build.skillsTab.displayGroup == group
	local isMain = entry.index == build.mainSocketGroup
	-- Heights come from the text: a long title or summary wraps and the card grows, so
	-- nothing is drawn over the next line.
	local titleWidth = width - 28 - (isMain and 60 or 0)
	local title = groupTitle(build, group)
	local titleH = ui.wrappedHeight(fontSize.heading, "UI BOLD", title, titleWidth, 20)
	local iconsW = math.floor(width * 0.45)
	local meta = groupMeta(build, group)
	-- The summary goes beside the gem icons when it fits there, else on its own lines below.
	local metaBeside = theme.width(fontSize.body, "UI", meta) <= width - 14 - iconsW - 26
	local iconsY = y + 10 + titleH + 2
	local metaY = metaBeside and iconsY or iconsY + 24
	local metaH = ui.wrappedHeight(fontSize.body, "UI", meta, width - 28, 18)
	local height = math.max(iconsY + 22, metaY + metaH) - y + 8
	local fill = selected and colors.tile or clicks:hovered(x, y, width, height) and colors.raised or colors.panel
	theme.box(x, y, width, height, fill, selected and colors.accent or colors.line, theme.radius.tile)
	if isMain then
		theme.box(x + width - 62, y + 10, 50, 20, colors.accentFill, colors.accent, theme.radius.control)
		theme.text(x + width - 37, y + 12, fontSize.small, "UI BOLD", colors.accentText, "Main", "CENTER_X")
	end
	ui.wrapped(x + 14, y + 10, fontSize.heading, "UI BOLD", group.enabled and colors.text or colors.faint, title, titleWidth, 20)
	-- One icon per gem (its art; a dot in its color until the art is there): supports smaller.
	-- At most about half the card when the summary sits beside them.
	local dx = x + 14
	local iconsEnd = x + 14 + (metaBeside and iconsW or width - 28)
	for index, gem in ipairs(group.gemList) do
		if dx + 20 > iconsEnd and index < #group.gemList then
			local more = "+" .. (#group.gemList - index + 1)
			theme.text(dx, iconsY + 3, fontSize.small, "UI", colors.faint, more)
			dx = dx + theme.width(fontSize.small, "UI", more)
			break
		end
		local support = isSupport(gem)
		local image = art.gem(gem.gemData and gem.gemData.name or gem.nameSpec)
		local size = image and (support and 16 or 20) or (support and 8 or 12)
		if image then
			art.draw(image, dx, iconsY + 10 - size / 2, size, size)
		else
			theme.rect(dx, iconsY + 10 - size / 2, size, size, gemColor(gem), size / 2)
		end
		dx = dx + size + 5
	end
	if metaBeside then
		theme.text(dx + 6, metaY + 1, fontSize.body, "UI", colors.muted, meta)
	else
		ui.wrapped(x + 14, metaY, fontSize.body, "UI", colors.muted, meta, width - 28, 18)
	end
	clicks:add({ x = x, y = y, w = width, h = height }, function()
		selectGroup(build, group)
	end)
	return height
end

-- PoE2 rows, like the game's skill screen ---------------------------------------------------

-- The gem a row is shown with: its first active gem, else the first gem PoB doesn't have.
local function firstSkillGem(group)
	local unknown
	for _, gem in ipairs(group.gemList) do
		if effectOf(gem) and not isSupport(gem) then
			return gem
		end
		unknown = unknown or isUnknown(gem) and gem
	end
	return unknown or nil
end

-- Socket ring colour: the attribute the gem needs most (str red, dex green, int blue).
local function attributeColor(gem)
	local data = gem.gemData
	local str, dex, int = data and data.reqStr or 0, data and data.reqDex or 0, data and data.reqInt or 0
	if str == 0 and dex == 0 and int == 0 then
		return colors.control
	end
	if str >= dex and str >= int then
		return colors.socketR
	end
	return dex >= int and colors.socketG or colors.socketB
end

local function gemImage(gem)
	return art.gem(gem.gemData and gem.gemData.name or gem.nameSpec)
end

-- "DPS 175,921", or the hit ("DMG") for skills without a damage per second (heralds).
local function damageText(build, group)
	if not group.enabled then
		return "off", colors.faint
	end
	if #activeNames(group) == 0 then
		return nil
	end
	local entry = damageEntry(build, group)
	if not entry then
		return "...", colors.faint
	end
	local numbers = entry.numbers
	if numbers and numbers.dps >= 1 then
		return "DPS " .. theme.number(numbers.dps), colors.text
	elseif numbers and numbers.hit >= 1 then
		return "DMG " .. theme.number(numbers.hit), colors.text
	end
	return "-", colors.faint
end

-- Weapon set chip: "I", "II", or both when the group isn't tied to one.
local function weaponSetChip(build, group)
	local label = poe2.weaponSetLabel(build, group.slot)
	if not label then
		return "I + II"
	end
	return label:match("II$") and "II" or "I"
end

local function drawChip(right, y, text)
	local w = theme.width(fontSize.small, "UI BOLD", text) + 14
	theme.box(right - w, y, w, 20, colors.well, colors.control, theme.radius.control)
	theme.text(right - w / 2, y + 3, fontSize.small, "UI BOLD", colors.muted, text, "CENTER_X")
	return w
end

-- The gem under the cursor gets PoB's gem tooltip, drawn after everything else.
local function noteGemHover(gem, x, y, w, h)
	if gem.gemData and clicks:hovered(x, y, w, h) then
		state.gemHover = { gem = gem, x = x, y = y, w = w, h = h }
	end
end

local gemTooltip
local function drawGemTooltip(build)
	local hover = state.gemHover
	if not hover or gemPicker.isOpen() then
		return
	end
	state.tooltip = state.tooltip or theme.newControl("Tooltip")
	if state.tooltip:CheckForUpdate(hover.gem, build.outputRevision) then
		gemTooltip = gemTooltip or LoadModule("Classes/GemTooltip")
		local ok, err = pcall(gemTooltip.AddGemTooltip, state.tooltip, build, hover.gem)
		if not ok then
			ConPrintf("Skills gem tooltip: %s", tostring(err))
			state.tooltip:Clear()
		end
	end
	SetDrawLayer(5, 100)
	state.tooltip:Draw(hover.x, hover.y, hover.w, hover.h, main.viewPort)
	SetDrawLayer(1, 1)
end

local function drawGemCircle(gem, x, y, size)
	noteGemHover(gem, x, y, size, size)
	local enabled = gem.enabled ~= false
	theme.box(x, y, size, size, colors.well, enabled and attributeColor(gem) or colors.line, size / 2)
	local image = gemImage(gem)
	if image and enabled then
		art.draw(image, x + 4, y + 4, size - 8, size - 8)
	elseif image then
		theme.rect(x + size / 2 - 3, y + size / 2 - 3, 6, 6, colors.faint, 3)
	end
end

-- The supports as round sockets, "+n" when they don't all fit.
local function drawSupports(group, x, y, right, shownGem)
	local supports = { }
	for _, gem in ipairs(group.gemList) do
		if gem ~= shownGem and (isSupport(gem) or not effectOf(gem)) then
			table.insert(supports, gem)
		end
	end
	if #supports == 0 then
		theme.text(x, y + 6, fontSize.small, "UI", colors.faint, "no supports")
		return
	end
	for index, gem in ipairs(supports) do
		if x + SOCKET > right - 24 and index < #supports then
			theme.text(x + 2, y + 6, fontSize.small, "UI BOLD", colors.faint, "+" .. (#supports - index + 1))
			return
		end
		drawGemCircle(gem, x, y, SOCKET)
		x = x + SOCKET + 6
	end
end

local function drawSkillRow(build, entry, x, y, width)
	local group = entry.group
	local selected = build.skillsTab.displayGroup == group
	local fill = selected and colors.tile or clicks:hovered(x, y, width, ROW_HEIGHT) and colors.raised or colors.panel
	theme.box(x, y, width, ROW_HEIGHT, fill, selected and colors.accent or colors.line, theme.radius.tile)
	if entry.index == build.mainSocketGroup then
		theme.rect(x + 1, y + 10, 3, ROW_HEIGHT - 20, colors.accent, 1)
	end
	local gem = firstSkillGem(group)
	local iconX, iconY = x + 12, y + 10
	if gem then
		drawGemCircle(gem, iconX, iconY, ROW_ICON)
	else
		theme.box(iconX, iconY, ROW_ICON, ROW_ICON, colors.well, colors.line, ROW_ICON / 2)
	end
	local right = x + width - 12
	local damage, damageColor = damageText(build, group)
	if damage then
		theme.text(right, y + 12, fontSize.body, "UI BOLD", damageColor, damage, "RIGHT_X")
		right = right - theme.width(fontSize.body, "UI BOLD", damage) - 10
	end
	right = right - drawChip(right, y + 10, weaponSetChip(build, group)) - 10
	local nameX = iconX + ROW_ICON + 12
	local nameColor = group.enabled and colors.text or colors.faint
	theme.text(nameX, y + 10, fontSize.heading, "UI BOLD", nameColor, ui.fit(fontSize.heading, "UI BOLD", groupTitle(build, group), right - nameX))
	local level = gem and string.format("Level %d", gem.level or 0) or "no skill gem"
	if gem and isUnknown(gem) then
		level = "not in Path of Building yet"
	end
	if entry.index == build.mainSocketGroup then
		level = level .. "  ·  main skill"
	end
	theme.text(nameX, y + 30, fontSize.small, "UI", colors.muted, level)
	drawSupports(group, nameX, y + 54, x + width - 12, gem)
	clicks:add({ x = x, y = y, w = width, h = ROW_HEIGHT }, function()
		selectGroup(build, group)
	end)
	return ROW_HEIGHT
end

local function drawList(build, x, y, width, height)
	theme.rect(x, y, width, height, colors.chrome)
	theme.rect(x + width - 1, y, 1, height, colors.line)
	local listRect = { x = x, y = y, w = width, h = height }
	SetViewport(x, y, width, height)
	clicks:at(x, y, listRect)
	local cy = 16 - state.scroll
	theme.text(PAD, cy + 6, fontSize.title, "UI BOLD", colors.text, "Skill groups")
	local newX = width - PAD - ui.buttonWidth("New group")
	ui.button(clicks, newX, cy, "New group", false, function() newGroup(build) end)
	if poe2.active() then
		ui.button(clicks, newX - 8 - ui.buttonWidth("Add a gem"), cy, "Add a gem", true, function()
			gemPicker.open(build, function(gemId, gemData) addGem(build, gemId, gemData) end)
		end)
	end
	cy = cy + 48
	local sections = poe2.active() and sectionsByRole(build) or sectionsBySlot(build)
	for _, section in ipairs(sections) do
		cy = drawSectionTitle(build, section, PAD, cy, width - PAD * 2)
		for _, entry in ipairs(section.entries) do
			local drawEntry = poe2.active() and drawSkillRow or drawGroupCard
			cy = cy + drawEntry(build, entry, PAD, cy, width - PAD * 2) + 8
		end
		cy = cy + 10
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.listRect, state.listContent = listRect, cy + state.scroll
end

-- Editor ------------------------------------------------------------------------------------

-- The main skill's damage; a minion skill's is its minion's, times how many the gem raises.
local function mainSkillDamage(build)
	local output = build.calcsTab.mainOutput or { }
	local own = output.CombinedDPS or output.TotalDPS or 0
	local minion = type(output.Minion) == "table" and (output.Minion.CombinedDPS or output.Minion.TotalDPS) or 0
	local entry = minions.mainEntry(build)
	return math.max(own, minion * (entry and entry.count or 1))
end

local function skillNumbers(output)
	local minion = type(output.Minion) == "table" and output.Minion or nil
	local own = math.max(output.CombinedDPS or 0, output.TotalDPS or 0)
	local minionDps = minion and (minion.CombinedDPS or minion.TotalDPS) or 0
	local source = minionDps > own and minion or output
	return {
		output = source,
		dps = math.max(own, minionDps),
		hit = source.AverageDamage or source.AverageHit or 0,
		speed = source.Speed or 0,
		crit = source.CritChance or 0,
	}
end

-- The group's numbers as if it were the main skill (minions.lua does the same per minion).
local function calcAsMain(build, index)
	local savedMain = build.mainSocketGroup
	build.mainSocketGroup = index
	local ok, env = pcall(function()
		local calcs = build.calcsTab.calcs
		local env = calcs.initEnv(build, "CALCULATOR")
		calcs.perform(env)
		return env
	end)
	build.mainSocketGroup = savedMain
	wipeGlobalCache()
	return ok and env and skillNumbers(env.player.output) or nil
end

-- One group a frame; returns true when it measured one.
local function measureDamageNext(build)
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		if group.enabled and #activeNames(group) > 0 and not damageEntry(build, group) then
			local numbers
			if index == build.mainSocketGroup then
				numbers = skillNumbers(build.calcsTab.mainOutput or { })
				numbers.dps = mainSkillDamage(build)
			else
				numbers = calcAsMain(build, index)
			end
			state.damage[group] = { revision = build.outputRevision, numbers = numbers }
			return true
		end
	end
	return false
end

-- "175,921 DPS · 21,536 per use · 10.5 uses a second · 34% crit"
local function numbersText(numbers)
	local parts = { }
	if numbers.dps >= 1 then
		table.insert(parts, theme.number(numbers.dps) .. " DPS")
	end
	if numbers.hit >= 1 then
		table.insert(parts, theme.number(numbers.hit) .. " per use")
	end
	if numbers.speed > 0 then
		table.insert(parts, string.format("%.2f uses a second", numbers.speed))
	end
	if numbers.crit > 0 then
		table.insert(parts, string.format("%.0f%% crit", numbers.crit))
	end
	return #parts > 0 and table.concat(parts, " · ") or nil
end

local function headerSubtitle(build, group, isMain)
	local entry = poe2.active() and damageEntry(build, group)
	local numbers = entry and entry.numbers and numbersText(entry.numbers)
	if isMain then
		return numbers and numbers .. ". Your main skill." or theme.number(mainSkillDamage(build)) .. " damage per second. This is your main skill."
	end
	return numbers and "As main skill: " .. numbers or groupMeta(build, group)
end

local function drawHeader(build, group, x, y, width)
	theme.rect(x, y, width, HEADER_HEIGHT, colors.ground)
	local cx, inner = x + PAD, width - PAD * 2
	if not group then
		theme.text(cx, y + 20, fontSize.title, "UI BOLD", colors.text, "No skill group selected")
		theme.text(cx, y + 54, fontSize.body, "UI", colors.muted, "Pick one on the left, or start a new one.")
		return
	end
	ui.fitted(cx, y + 18, fontSize.title, "UI BOLD", group.enabled and colors.accentText or colors.faint, groupTitle(build, group):upper(), inner - 140)
	local index = groupIndex(build, group)
	local isMain = index == build.mainSocketGroup
	local subtitle = headerSubtitle(build, group, isMain)
	ui.fitted(cx, y + 48, fontSize.body, "UI", colors.muted, subtitle, inner)
	local bx = cx
	bx = bx + ui.button(clicks, bx, y + 72, isMain and "Main skill" or "Set as main skill", isMain, function()
		build.mainSocketGroup = index
		build.modFlag = true
		build.buildFlag = true
	end) + 8
	if not group.source then
		bx = bx + ui.button(clicks, bx, y + 72, "Delete group", false, function() deleteGroup(build, group) end) + 8
	end
	-- A quiet text link at the top right: PoB's own screen is rarely needed.
	local label = "Advanced (PoB) >"
	local lw = theme.width(fontSize.small, "UI", label)
	local lx, ly = cx + inner - lw, y + 22
	local hovered = clicks:hovered(lx, ly - 2, lw, fontSize.small + 6)
	theme.text(lx, ly, fontSize.small, "UI", hovered and colors.text or colors.faint, label)
	clicks:add({ x = lx, y = ly - 2, w = lw, h = fontSize.small + 6 }, function()
		state.classic = true
		selectGroup(build, group)
	end)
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

-- Minions ------------------------------------------------------------------------------------
-- Under PoB's editor, for a group that raises minions: which minion and which of its skills,
-- how many, what they deal, and what is off (more than the limit, no spectre chosen, a
-- better skill, a support group PoB sees no effect from), each with the fix one click away.

local MINION_TILE_H = 64
local MINION_MAX_WIDTH = 980

local CALLOUT_STYLES = {
	warn = { fill = colors.warnFill, border = colors.warnBorder, text = colors.warnText },
	info = { fill = colors.infoFill, border = colors.infoBorder, text = colors.info },
}

local function indexOf(list, value)
	for index, item in ipairs(list) do
		if item == value then
			return index
		end
	end
end

-- Dropdown options are matched by text: repeated names get a number.
local function uniqueLabels(names)
	local seen, labels = { }, { }
	for index, name in ipairs(names) do
		seen[name] = (seen[name] or 0) + 1
		labels[index] = seen[name] > 1 and string.format("%s (%d)", name, seen[name]) or name
	end
	return labels
end

local function isCounted(build, entry)
	return entry.counted or entry.index == build.mainSocketGroup
end

-- The skill with the most damage, once every option is measured.
local function bestSkill(entry)
	if not entry.skillDps then
		return nil
	end
	local best
	for index = 1, #entry.skillNames do
		local dps = entry.skillDps[index]
		if dps == nil then
			return nil
		end
		if not best or dps > entry.skillDps[best] then
			best = index
		end
	end
	return best
end

local function gearChoice(build, entry, x, y, id)
	local itemsTab = build.itemsTab
	local names, ids = { }, { }
	for _, setId in ipairs(itemsTab.itemSetOrderList) do
		table.insert(names, itemsTab.itemSets[setId].title or "Default Item Set")
		table.insert(ids, setId)
	end
	local labels = uniqueLabels(names)
	local current = labels[indexOf(ids, entry.gem.skillMinionItemSet) or 1]
	return ui.dropdown(clicks, id .. "-gear", x, y, "Gear: ", current, labels, function(label)
		minions.setItemSet(build, entry, ids[indexOf(labels, label)])
	end)
end

local function minionChoice(build, entry, x, y, id)
	if entry.hasItemSet then
		return gearChoice(build, entry, x, y, id)
	end
	if #entry.minionIds < 2 then
		local text = theme.esc("muted") .. "Minion: " .. theme.esc("text") .. (entry.minionName or "none chosen")
		theme.text(x, y + 8, fontSize.body, "UI", colors.text, text)
		return theme.width(fontSize.body, "UI", text)
	end
	local names = { }
	for index, minionId in ipairs(entry.minionIds) do
		local data = build.data.minions[minionId]
		names[index] = data and data.name or minionId
	end
	local labels = uniqueLabels(names)
	local current = labels[indexOf(entry.minionIds, entry.minionId) or 1]
	return ui.dropdown(clicks, id .. "-minion", x, y, "Minion: ", current, labels, function(label)
		minions.setMinion(build, entry, entry.minionIds[indexOf(labels, label)])
	end)
end

local function skillChoice(build, entry, x, y, id)
	local names = { }
	for index, name in ipairs(entry.skillNames) do
		local dps = entry.skillDps and entry.skillDps[index]
		names[index] = dps and dps > 0 and string.format("%s · %s DPS", name, theme.number(dps)) or name
	end
	local labels = uniqueLabels(names)
	return ui.dropdown(clicks, id .. "-skill", x, y, "Its skill: ", labels[entry.skillIndex] or labels[1], labels, function(label)
		minions.setSkill(build, entry, indexOf(labels, label))
	end)
end

local function drawMinionControls(build, entry, x, y)
	local id = "minion-" .. entry.index .. "-" .. entry.position
	local dx = x + minionChoice(build, entry, x, y, id) + 8
	if entry.library then
		dx = dx + ui.button(clicks, dx, y, "Manage " .. entry.library .. "s", false, function() minions.openLibrary(build, entry) end) + 8
	end
	if #entry.skillNames > 1 then
		skillChoice(build, entry, dx + 8, y, id)
	end
	return y + theme.metrics.button
end

local function worthLabel(entry)
	if not entry.worth then
		return "..."
	end
	local damage, defense = entry.worth.damage, entry.worth.defense
	if math.max(damage, defense) < 0.005 then
		return "no change"
	end
	local isDamage = damage >= defense
	return string.format("-%d%% %s", math.floor((isDamage and damage or defense) * 100 + 0.5), isDamage and "damage" or "defense")
end

local function minionTiles(build, entry)
	local counted = isCounted(build, entry)
	local measuring = not entry.measured
	local each = entry.hits > 1 and "damage per second, one hit" or "damage per second, each"
	local tiles = {
		{ value = measuring and "..." or theme.number(entry.dps), label = counted and each or "one deals (not in your total)" },
		{ value = "x" .. entry.spectres, label = counted and "counted in your total" or "raised" },
	}
	if entry.hits > 1 then
		table.insert(tiles, { value = "x" .. entry.hits, label = "hits on the target, each" })
	end
	if counted then
		table.insert(tiles, { value = measuring and "..." or theme.number(entry.dps * entry.count), label = "damage per second, all of them" })
	else
		table.insert(tiles, { value = worthLabel(entry), label = "the build without this group" })
	end
	if entry.limit then
		local over = entry.used > entry.limit
		table.insert(tiles, { value = entry.used .. " / " .. entry.limit, label = minions.limitName(entry.limitKey) .. " counted / allowed", color = over and colors.warn })
	elseif entry.life then
		table.insert(tiles, { value = theme.number(entry.life), label = "life, each" })
	end
	return tiles
end

local function drawMinionTiles(tiles, x, y, w)
	local gap = 10
	local tileW = (w - gap * (#tiles - 1)) / #tiles
	for index, tile in ipairs(tiles) do
		local tx = x + (index - 1) * (tileW + gap)
		theme.box(tx, y, tileW, MINION_TILE_H, colors.well, colors.line, theme.radius.tile)
		theme.text(tx + 14, y + 12, fontSize.title, "UI BOLD", tile.color or colors.text, tile.value)
		ui.fitted(tx + 14, y + 40, fontSize.small, "UI", colors.muted, tile.label, tileW - 28)
	end
	return y + MINION_TILE_H
end

local function countAction(build, entry)
	local fitting = minions.fittingSpectres(entry)
	if fitting == entry.spectres then
		return nil
	end
	return { label = "Set to " .. fitting, onClick = function() minions.setSpectres(build, entry, fitting) end }
end

-- Why one minion hits one target more than once: every projectile of a mortar or a spiral
-- nova, and Returning Projectiles hitting again on the way back.
local function hitsReason(entry)
	local skill = entry.skillNames[entry.skillIndex] or "Its skill"
	local back = "Returning Projectiles hits again on the way back (the return deals less damage, so this is the most it can be)"
	if entry.overlaps and entry.returns then
		return string.format("%s fires %d projectiles that can all hit one target, and %s", skill, entry.projectiles, (back:gsub("^R", "r")))
	elseif entry.overlaps then
		return string.format("%s fires %d projectiles that can all hit one target", skill, entry.projectiles)
	end
	return string.format("%s: %s", skill, back)
end

-- PoB's damage is one hit; builds count the others in the gem's count.
local function hitsCallout(build, entry)
	if entry.maxHits < 2 or not isCounted(build, entry) then
		return nil
	end
	local reason = hitsReason(entry)
	if entry.hits > 1 then
		return { kind = "info", text = string.format(
			"%s. PoB calculates one hit, so the count is %d minions x %d hits = %d. Against small or moving targets fewer land.",
			reason, entry.spectres, entry.hits, entry.count),
			action = { label = "Count one hit", onClick = function() minions.setHits(build, entry, 1) end } }
	end
	local action = minions.canCountAllHits(entry)
		and { label = "Count all " .. entry.maxHits .. " hits", onClick = function() minions.setHits(build, entry, entry.maxHits) end }
	return { kind = "info", action = action or nil, text = string.format(
		"%s. PoB calculates one hit; builds count the rest by setting the count to minions x %d hits.",
		reason, entry.maxHits) }
end

local function limitCallout(build, entry)
	if not entry.limit then
		return nil
	end
	local name = minions.limitName(entry.limitKey)
	if entry.used > entry.limit then
		return { kind = "warn", action = countAction(build, entry), text = string.format(
			"%d %s counted, but you can have %d (gear, passives and ascendancy included). PoB counts all %d, so the total is too high.",
			entry.used, name, entry.limit, entry.used) }
	end
	if entry.used < entry.limit and isCounted(build, entry) then
		return { kind = "info", action = countAction(build, entry), text = string.format(
			"You can have %d %s and the build counts %d. If you raise more, set how many so the total includes them.",
			entry.limit, name, entry.used) }
	end
end

local function skillCallout(build, entry)
	local best = isCounted(build, entry) and bestSkill(entry)
	local current = entry.skillDps and entry.skillDps[entry.skillIndex]
	if not best or best == entry.skillIndex or not current or entry.skillDps[best] <= current * 1.05 then
		return nil
	end
	return { kind = "info", text = string.format("%s deals more than %s: %s against %s damage per second each.",
			entry.skillNames[best], entry.skillNames[entry.skillIndex], theme.number(entry.skillDps[best]), theme.number(current)),
		action = { label = "Use " .. entry.skillNames[best], onClick = function() minions.setSkill(build, entry, best) end } }
end

-- Buffs PoB applies from the minion, and buff-like skills it ignores (the real build is
-- stronger than the numbers by those).
local function buffsCallout(entry)
	if #entry.ignoredBuffs == 0 then
		return nil
	end
	local given = #entry.buffs > 0 and "PoB applies " .. table.concat(entry.buffs, ", ") .. ". " or ""
	return { kind = "info", text = string.format("%sNot calculated by PoB: %s. What it gives isn't in your numbers.",
		given, table.concat(entry.ignoredBuffs, ", ")) }
end

-- A support group whose minions attack too: their damage is real but left out of the total.
-- Once per group, on its first minion's card.
local function uncountedCallout(build, entry)
	local group = minions.ofGroup(build, entry.group)
	local damage = group[1] == entry and not isCounted(build, entry) and minions.groupDamage(group)
	local base = minions.baseDamage(build)
	if not damage or base <= 0 or damage < base * 0.01 then
		return nil
	end
	return { kind = "info", text = string.format(
		"This group's minions attack too: %s DPS together (+%d%%), not in your total because Include in Full DPS is off. In game they deal it.",
		theme.number(damage), math.floor(damage / base * 100 + 0.5)),
		action = { label = "Count their damage", onClick = function() minions.setCounted(build, entry, true) end } }
end

-- Guides put one Raise Spectre gem per spectre in a group, each counting one; usually only
-- one has the right spectre chosen. One gem counting them all is what PoB needs.
local function mergeCallout(build, entry)
	local gems, spectres = minions.mergeable(entry)
	if #gems == 0 then
		return nil
	end
	local total = entry.spectres + spectres
	return { kind = "info", text = string.format(
		"%d more %s gems are on in this group, %d minions together. If they all raise %s in game, count them here: this gem x%d, the others off.",
		#gems, entry.skillName, spectres, entry.minionName or "this minion", total),
		action = { label = "Use only this one (x" .. total .. ")", onClick = function() minions.mergeInto(build, entry) end } }
end

local function minionCallouts(build, entry)
	local list = { }
	local merge = mergeCallout(build, entry)
	if merge then
		table.insert(list, merge)
	end
	local uncounted = uncountedCallout(build, entry)
	if uncounted then
		table.insert(list, uncounted)
	end
	if entry.library and not entry.minionName then
		table.insert(list, { kind = "warn", text = string.format("No %s chosen. Add the ones you use to the build's list, then pick one here.", entry.library),
			action = { label = "Manage " .. entry.library .. "s", onClick = function() minions.openLibrary(build, entry) end } })
	end
	local limit = limitCallout(build, entry)
	if limit then
		table.insert(list, limit)
	end
	local hits = hitsCallout(build, entry)
	if hits then
		table.insert(list, hits)
	end
	local skill = skillCallout(build, entry)
	if skill then
		table.insert(list, skill)
	end
	local buffs = buffsCallout(entry)
	if buffs then
		table.insert(list, buffs)
	elseif not uncounted and not isCounted(build, entry) and entry.worth and math.max(entry.worth.damage, entry.worth.defense) < 0.005 then
		table.insert(list, { kind = "info", text = "PoB finds no effect of this group on the rest of the build. If these minions give an aura or a buff, PoB doesn't model it, so it isn't in your numbers." })
	end
	return list
end

-- A boxed message with an optional action button on its right; returns its height.
local function drawCallout(x, y, w, callout)
	local style = CALLOUT_STYLES[callout.kind]
	local action = callout.action
	local buttonW = action and ui.buttonWidth(action.label) + 16 or 0
	local textW = w - 52 - buttonW
	local h = math.max(ui.wrappedHeight(fontSize.body, "UI", callout.text, textW) + 20, action and theme.metrics.button + 16 or 0)
	theme.box(x, y, w, h, style.fill, style.border, theme.radius.tile)
	ui.icon(callout.kind, x + 14, y + 11, style.text, style.fill)
	ui.wrapped(x + 40, y + 10, fontSize.body, "UI", colors.body, callout.text, textW)
	if action then
		ui.button(clicks, x + w - buttonW, y + (h - theme.metrics.button) / 2, action.label, false, action.onClick)
	end
	return h
end

local function roleText(build, entry)
	if isCounted(build, entry) then
		return "Counted in your total damage (Include in Full DPS is on, or it is the main skill)."
	end
	return "Not counted in your damage: this group is for what its minions give. Turn on Include in Full DPS above if they attack."
end

local function drawMinionCard(build, entry, x, y, w)
	local top = y
	SetDrawLayer(1, 3)
	local cy = ui.cardHeader(x, y, w, "Minion")
	local role = isCounted(build, entry) and "counted in your damage" or "support"
	theme.text(x + w - 20, y + 19, fontSize.body, "UI", colors.muted, role, "RIGHT_X")
	local inner = w - 40
	cy = drawMinionControls(build, entry, x + 20, cy) + 16
	cy = drawMinionTiles(minionTiles(build, entry), x + 20, cy, inner) + 12
	for _, callout in ipairs(minionCallouts(build, entry)) do
		cy = cy + drawCallout(x + 20, cy, inner, callout) + 8
	end
	cy = cy + ui.wrapped(x + 20, cy + 4, fontSize.small, "UI", colors.faint, roleText(build, entry), inner) + 4
	local bottom = cy + 16
	SetDrawLayer(1, 2)
	ui.card(x, top, w, bottom - top)
	SetDrawLayer(1, 1)
	return bottom
end

-- The bottom of PoB's gem rows (the empty row for a new gem included).
local function editorBottom(build, group)
	local slots = build.skillsTab.gemSlots
	local bottom
	for index = 1, #group.gemList + 1 do
		local nameSpec = slots[index] and slots[index].nameSpec
		if nameSpec and nameSpec:IsShown() then
			local _, y = nameSpec:GetPos()
			bottom = math.max(bottom or 0, y + (nameSpec.height or 20))
		end
	end
	return bottom
end

-- Under PoB's editor (PoE1), or at `top` with cards above `visibleTop` skipped (PoE2's
-- scrolled panel; their height is the one from when they were last drawn).
local function drawMinions(build, group, viewport, top, visibleTop)
	local entries = minions.ofGroup(build, group)
	top = #entries > 0 and (top or editorBottom(build, group) and editorBottom(build, group) + 28)
	if not top then
		return top
	end
	local x = viewport.x + listWidth() + PAD
	local w = math.min(viewport.width - listWidth() - PAD * 2, MINION_MAX_WIDTH)
	local y = top
	state.minionHeights = state.minionHeights or { }
	for _, entry in ipairs(entries) do
		local key = entry.index .. "-" .. entry.position
		local known = state.minionHeights[key]
		if visibleTop and known and y < visibleTop then
			y = y + known + 12
		else
			local bottom = drawMinionCard(build, entry, x, y, w)
			state.minionHeights[key] = bottom - y
			y = bottom + 12
		end
	end
	return y
end

-- PoE2 detail panel --------------------------------------------------------------------------
-- Replaces PoB's group editor (its full screen keeps the rest: label, count, corruption): the
-- group's weapon set and switches, its gems with level, quality, on/off and what each is
-- worth, and the skill's numbers listed as the game lists them. Scrolled content above the
-- panel's top is not drawn.

local GEM_ROW = 52
local NUMBERS_WIDTH = 320
local NUMBER_ROW = 24
local STEP = 20
local DAMAGE_TYPES = { "Physical", "Fire", "Cold", "Lightning", "Chaos" }
local WEAPON_SETS = { { label = "I", slot = "Weapon 1" }, { label = "II", slot = "Weapon 1 Swap" }, { label = "Both" } }

local function changeGroup(build, group, apply)
	apply()
	build.skillsTab:ProcessSocketGroup(group)
	build.skillsTab:AddUndoState()
	build.buildFlag = true
end

local function smallButton(x, y, label, onClick)
	local hovered = clicks:hovered(x, y, STEP, STEP)
	theme.box(x, y, STEP, STEP, hovered and colors.raised or colors.well, colors.control, 4)
	theme.text(x + STEP / 2, y + 2, fontSize.body, "UI BOLD", colors.text, label, "CENTER_X")
	clicks:add({ x = x, y = y, w = STEP, h = STEP }, onClick)
end

-- "Level  [-] 20 [+]"; returns its width.
local function stepper(x, y, label, value, onStep)
	theme.text(x, y + 3, fontSize.small, "UI", colors.muted, label)
	local bx = x + theme.width(fontSize.small, "UI", label) + 6
	smallButton(bx, y, "-", function() onStep(-1) end)
	theme.text(bx + STEP + 16, y + 2, fontSize.body, "UI BOLD", colors.text, tostring(value), "CENTER_X")
	smallButton(bx + STEP + 32, y, "+", function() onStep(1) end)
	return bx + STEP * 2 + 32 - x
end

local function chipWidth(label)
	return theme.width(fontSize.body, "UI", label) + 22
end

local function toggleChip(x, y, label, active, onClick)
	local w = chipWidth(label)
	local hovered = clicks:hovered(x, y, w, 26)
	theme.box(x, y, w, 26, active and colors.accentFill or hovered and colors.raised or colors.well, active and colors.accent or colors.control, theme.radius.control)
	theme.text(x + w / 2, y + 6, fontSize.body, "UI", active and colors.accentText or colors.muted, label, "CENTER_X")
	clicks:add({ x = x, y = y, w = w, h = 26 }, onClick)
	return w
end

local function drawGroupSwitches(build, group, x, y)
	theme.text(x, y + 6, fontSize.body, "UI", colors.muted, "Weapon set")
	local cx = x + theme.width(fontSize.body, "UI", "Weapon set") + 10
	local tied = poe2.weaponSetLabel(build, group.slot)
	for _, set in ipairs(WEAPON_SETS) do
		local active = set.slot and group.slot == set.slot or not set.slot and not tied
		cx = cx + toggleChip(cx, y, set.label, active, function()
			if not group.source then
				changeGroup(build, group, function() group.slot = set.slot end)
			end
		end) + 6
	end
	cx = cx + 18
	cx = cx + toggleChip(cx, y, group.enabled and "Enabled" or "Disabled", group.enabled, function()
		changeGroup(build, group, function() group.enabled = not group.enabled end)
	end) + 6
	toggleChip(cx, y, "Include in Full DPS", group.includeInFullDPS, function()
		changeGroup(build, group, function() group.includeInFullDPS = not group.includeInFullDPS end)
	end)
end

local function gemNameColor(gem)
	if gem.enabled == false then
		return colors.faint
	end
	if not effectOf(gem) then
		return colors.warn
	end
	local color = attributeColor(gem)
	return color == colors.control and colors.text or color
end

local function drawGemRow(build, group, index, x, y, w, worth)
	local gem = group.gemList[index]
	local enabled = gem.enabled ~= false
	drawGemCircle(gem, x, y + 4, 34)
	local right = x + w - STEP
	smallButton(right, y + 4, "x", function()
		changeGroup(build, group, function() table.remove(group.gemList, index) end)
	end)
	local toggleLabel = enabled and "On" or "Off"
	right = right - 8 - chipWidth(toggleLabel)
	toggleChip(right, y + 1, toggleLabel, enabled, function()
		changeGroup(build, group, function() gem.enabled = not enabled end)
	end)
	local name = gem.gemData and gem.gemData.name or gem.nameSpec or "?"
	local fitted = ui.fit(fontSize.body, "UI BOLD", name, right - x - 56)
	theme.text(x + 46, y + 4, fontSize.body, "UI BOLD", gemNameColor(gem), fitted)
	noteGemHover(gem, x + 46, y + 4, theme.width(fontSize.body, "UI BOLD", fitted), fontSize.body + 4)
	local sx = x + 46
	-- PoE2 supports have neither level nor quality.
	if not isSupport(gem) then
		sx = sx + stepper(sx, y + 26, "Level", gem.level or 1, function(step)
			changeGroup(build, group, function() gem.level = math.max(1, math.min((gem.level or 1) + step, 40)) end)
		end) + 18
		sx = sx + stepper(sx, y + 26, "Quality", gem.quality or 0, function(step)
			changeGroup(build, group, function() gem.quality = math.max(0, math.min((gem.quality or 0) + step, 23)) end)
		end) + 18
	end
	local text, color = worthText(worth, gem, group)
	theme.text(sx, y + 28, fontSize.small, "UI", colors.faint, "without it ")
	theme.text(sx + theme.width(fontSize.small, "UI", "without it "), y + 28, fontSize.small, "UI BOLD", color, text)
	local focused = focus.get("gem")
	if focused and focused.gem == gem then
		focus.outline(x - 6, y - 2, w + 12, GEM_ROW - 4)
	end
end

local function drawGems(build, group, x, y, w, visibleTop)
	local worth = worthEntry(build, group)
	for index = 1, #group.gemList do
		if y >= visibleTop then
			drawGemRow(build, group, index, x, y, w, worth)
		end
		y = y + GEM_ROW
	end
	if y >= visibleTop then
		ui.button(clicks, x, y + 4, "Add a support", false, function()
			gemPicker.open(build, function(gemId, gemData) addGem(build, gemId, gemData) end, "Supports")
		end)
	end
	return y + theme.metrics.button + 8
end

local function percent(value)
	return value and value > 0 and string.format("%.0f%%", value) or nil
end

local function whole(value)
	return value and value >= 1 and theme.number(value) or nil
end

local function seconds(value)
	return value and value > 0 and string.format("%.2fs", value) or nil
end

local function critDamage(hand)
	if (hand.CritChance or 0) > 0 and hand.CritMultiplier then
		return string.format("x%.2f", hand.CritMultiplier)
	end
end

-- The skill's numbers, in the game's order; rows without a value are left out.
local function numberRows(numbers)
	local output = numbers.output or { }
	local hand = output.MainHand or output
	local speed = output.Speed or 0
	local rows = {
		{ "Damage per second", whole(numbers.dps) },
		{ "Average damage per use", whole(output.AverageDamage) },
	}
	for _, kind in ipairs(DAMAGE_TYPES) do
		-- PoB keeps per-type ranges only for its Calcs screen; the average hit is always there.
		table.insert(rows, { kind .. " hit, average", whole(hand[kind .. "HitAverage"]) })
	end
	local rest = {
		{ "Uses per second", speed > 0 and string.format("%.2f", speed) or nil },
		{ "Time per use", speed > 0 and seconds(1 / speed) or nil },
		{ "Crit chance", percent(hand.CritChance) },
		{ "Crit damage", critDamage(hand) },
		{ "Accuracy", whole(hand.Accuracy) },
		{ "Chance to hit", percent(hand.AccuracyHitChance) },
		{ "Ignite DPS", whole(output.IgniteDPS) },
		{ "Bleed DPS", whole(output.BleedDPS) },
		{ "Poison DPS", whole(output.PoisonDPS) },
		{ "Damage over time", whole(output.TotalDot) },
		{ "Duration", seconds(output.Duration) },
		{ "Mana cost", whole(output.ManaCost) },
	}
	for _, row in ipairs(rest) do
		table.insert(rows, row)
	end
	local shown = { }
	for _, row in ipairs(rows) do
		if row[2] then
			table.insert(shown, row)
		end
	end
	return shown
end

local function numbersMessage(group, entry, rows)
	if #activeNames(group) == 0 and #unknownNames(group) > 0 then
		return "Path of Building doesn't have " .. table.concat(unknownNames(group), ", ") .. " yet, so it can't calculate it."
	elseif #activeNames(group) == 0 then
		return "No skill gem in this group."
	elseif not entry then
		return "Measuring..."
	elseif #rows == 0 then
		return "No damage numbers for this skill."
	end
end

local function drawNumbers(build, group, x, y, w, visibleTop)
	local entry = damageEntry(build, group)
	local isMain = groupIndex(build, group) == build.mainSocketGroup
	local rows = entry and entry.numbers and numberRows(entry.numbers) or { }
	local message = numbersMessage(group, entry, rows)
	local messageHeight = message and ui.wrappedHeight(fontSize.body, "UI", message, w - 40) or 0
	local h = ui.CARD_HEADER + 22 + math.max(NUMBER_ROW, #rows * NUMBER_ROW, messageHeight)
	if y < visibleTop then
		return y + h
	end
	ui.card(x, y, w, h)
	ui.cardHeader(x, y, w, isMain and "Skill numbers" or "As main skill")
	local cy = y + ui.CARD_HEADER + 12
	if message then
		ui.wrapped(x + 20, cy, fontSize.body, "UI", colors.faint, message, w - 40)
	end
	for _, row in ipairs(rows) do
		theme.text(x + 20, cy, fontSize.body, "UI", colors.muted, row[1])
		theme.text(x + w - 20, cy, fontSize.body, "UI BOLD", colors.text, row[2], "RIGHT_X")
		cy = cy + NUMBER_ROW
	end
	return y + h
end

local function drawDetail(build, group, viewport)
	local x = viewport.x + listWidth() + PAD
	local w = viewport.width - listWidth() - PAD * 2
	local visibleTop = viewport.y + HEADER_HEIGHT
	local top = visibleTop + 8 - (state.detailScroll or 0)
	local side = w >= 760
	local gemsW = side and w - NUMBERS_WIDTH - 24 or w
	if top >= visibleTop then
		drawGroupSwitches(build, group, x, top)
	end
	local y = drawGems(build, group, x, top + 44, gemsW, visibleTop)
	local numbersBottom = 0
	if side then
		numbersBottom = drawNumbers(build, group, x + gemsW + 24, top, NUMBERS_WIDTH, visibleTop)
	else
		y = drawNumbers(build, group, x, y + 8, w, visibleTop) + 12
	end
	y = drawMinions(build, group, viewport, y + 8, visibleTop) or y
	state.detailRect = { x = x - PAD, y = visibleTop, w = w + PAD * 2, h = viewport.y + viewport.height - visibleTop }
	state.detailContent = math.max(y, numbersBottom) - top + 20
end

-- Opens the Skills tab on `group` (the overview's Minions card).
function skills.open(build, group)
	if state.build ~= build or not group then
		return
	end
	state.pickedDefault, state.classic = true, false
	selectGroup(build, group)
end

function skills.draw(build, viewport)
	if state.build ~= build then
		return
	end
	clicks:reset()
	state.gemHover = nil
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
	drawList(build, viewport.x, viewport.y, listWidth(), viewport.height)
	drawHeader(build, skillsTab.displayGroup, viewport.x + listWidth(), viewport.y, viewport.width - listWidth())
	if skillsTab.displayGroup then
		if poe2.active() then
			drawDetail(build, skillsTab.displayGroup, viewport)
		else
			drawWorth(build, skillsTab.displayGroup)
			drawMinions(build, skillsTab.displayGroup, viewport)
		end
		-- One calculation a frame: the list's damage first, then the selected group's worth.
		if not poe2.active() or not measureDamageNext(build) then
			measureNext(build, skillsTab.displayGroup)
		end
		if not build.buildFlag then
			minions.measureNext(build, minions.ofGroup(build, skillsTab.displayGroup)[1])
		end
	end
	ui.drawOverlay(clicks)
	drawGemTooltip(build)
	gemPicker.draw(viewport)
	SetDrawLayer(5, 0)
end

function skills.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	if gemPicker.isOpen() then
		gemPicker.input(inputEvents)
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
			local step = event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP
			if state.listRect and ui.inside(state.listRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.listContent or 0) - state.listRect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + step, maxScroll))
				inputEvents[id] = nil
			elseif poe2.active() and state.detailRect and ui.inside(state.detailRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.detailContent or 0) - state.detailRect.h)
				state.detailScroll = math.max(0, math.min((state.detailScroll or 0) + step, maxScroll))
				inputEvents[id] = nil
			end
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks: open the gem picker on a category.
function skills.debugPicker(category)
	local build = state.build
	gemPicker.open(build, function(gemId, gemData) addGem(build, gemId, gemData) end, category)
end

-- Dev aid for POB_DEV_SCRIPT checks: select a group by its position.
function skills.debugSelect(index, classic)
	selectGroup(state.build, state.build.skillsTab.socketGroupList[index])
	state.classic = classic or false
end

return skills
