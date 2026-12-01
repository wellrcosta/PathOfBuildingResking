-- The Items tab: equipped gear as cards (what each item is worth to the build), the selected
-- item's details with what you lose without it, and quick swaps with your other items.
-- PoB's full item tools (paste, craft, unique and rare lists, the item editor) are one click
-- away: they open PoB's own Items screen, with a bar to come back.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local jewels = require("reskin.jewels")
local focus = require("reskin.focus")
local colors = theme.colors

local items = { }

local PAD = 20
local DETAIL_WIDTH = 400
local CARD_HEIGHT = 68
local SMALL_CARD_HEIGHT = 56
local ICON_SIZE = 40
local GAP = 10
local BACK_BAR = 44
local SCROLL_STEP = 60
local MAX_SWAPS = 6
local OTHER_SLOTS = { Head = true, Body = true, Arm = true, Leg = true }

local RARITY_COLORS = {
	RARE = "FFE04D",
	UNIQUE = "F0A868",
	RELIC = "7FE0A8",
	MAGIC = "9DAEFF",
	NORMAL = colors.text,
}

-- Stats compared when an item is removed: key, label, how the change is shown.
local IMPACT_STATS = {
	{ "CombinedDPS", "Damage", "relative", fallback = "TotalDPS" },
	{ "TotalEHP", "Effective hit pool", "relative" },
	{ "Life", "Life", "relative" },
	{ "EnergyShield", "Energy shield", "relative" },
	{ "Mana", "Mana", "relative" },
	{ "FireResist", "Fire resistance", "points" },
	{ "ColdResist", "Cold resistance", "points" },
	{ "LightningResist", "Lightning resistance", "points" },
	{ "ChaosResist", "Chaos resistance", "points" },
	{ "BlockChance", "Attack block", "points" },
	{ "SpellBlockChance", "Spell block", "points" },
	{ "Str", "Strength", "flat" },
	{ "Dex", "Dexterity", "flat" },
	{ "Int", "Intelligence", "flat" },
}

-- PoB's own slot icons (Assets/icon_*.png). PoE2 ships fewer of them: a missing one is skipped.
local TYPE_ICONS = {
	Bow = "icon_bow",
	Quiver = "icon_quiver",
	Shield = "icon_shield",
	Flask = "icon_flask",
	Tincture = "icon_flask",
	Jewel = "icon_jewel",
}
local SLOT_ICONS = {
	["Weapon 1"] = "icon_weapon",
	["Weapon 2"] = "icon_weapon_2",
	Helmet = "icon_helmet",
	["Body Armour"] = "icon_body_armour",
	Gloves = "icon_gloves",
	Boots = "icon_boots",
	Amulet = "icon_amulet",
	Belt = "icon_belt",
	["Ring 1"] = "icon_ring_left",
	["Ring 2"] = "icon_ring_right",
	["Ring 3"] = "icon_ring",
	Flask = "icon_flask",
	Jewel = "icon_jewel",
}

local ATTRIBUTES = {
	{ key = "Str", req = "strMod", label = "Strength", short = "Str" },
	{ key = "Dex", req = "dexMod", label = "Dexterity", short = "Dex" },
	{ key = "Int", req = "intMod", label = "Intelligence", short = "Int" },
}

local state = { }
local iconCache = { }

local inside = ui.inside
local clicks = ui.clicks()

local function addButton(rect, onClick)
	clicks:add(rect, onClick)
end

local function hovered(x, y, w, h)
	return clicks:hovered(x, y, w, h)
end

local function drawingIn(x, y, clip)
	clicks:at(x, y, clip)
end

function items.setup(build, actions, viewportFunc)
	local itemsTab = build.itemsTab
	local classDraw = getmetatable(itemsTab).Draw
	state = { build = build, actions = actions, classic = false, scroll = 0, detailScroll = 0, impacts = { } }
	-- PoB's own screen draws only in classic mode, below the bar that leads back.
	itemsTab.Draw = function(self, _, inputEvents)
		if state.classic then
			-- PoB passes its fixed sidebar layout; the reskin's frame decides the space.
			local viewport = viewportFunc()
			local area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
			return classDraw(self, area, inputEvents)
		end
	end
end

function items.isClassic()
	return state.classic
end

local function openClassic()
	state.classic = true
end

-- Slots -------------------------------------------------------------------------------------

local function groupOf(slot)
	local name = slot.slotName
	if name:find("^Flask") then
		return "flasks"
	elseif name:find("^Charm") then
		return "charms"
	elseif OTHER_SLOTS[(name:gsub(" %d+$", ""))] then
		return "other"
	end
	return "gear"
end

local function isVisible(itemsTab, slot)
	if slot.nodeId or slot.inactive or slot.slotName:find("Abyssal") then
		return false
	end
	if slot.weaponSet then
		local second = itemsTab.activeItemSet.useSecondWeaponSet
		return slot.weaponSet == (second and 2 or 1)
	end
	return slot:IsShown()
end

local function slotGroups(itemsTab)
	local groups = { gear = { }, flasks = { }, charms = { }, other = { } }
	for _, slot in ipairs(itemsTab.orderedSlots) do
		if isVisible(itemsTab, slot) then
			table.insert(groups[groupOf(slot)], slot)
		end
	end
	return groups
end

local function abyssalJewels(itemsTab, slot)
	local names = { }
	for _, other in ipairs(itemsTab.orderedSlots) do
		if other.slotName:find("^" .. slot.slotName:gsub("%p", "%%%0") .. " Abyssal") and not other.inactive then
			local jewel = itemsTab.items[other.selItemId]
			if jewel then
				table.insert(names, jewel.title or jewel.name)
			end
		end
	end
	return names
end

local function itemName(item)
	return item.title or item.name
end

local fit = ui.fit

local function equip(itemsTab, slot, itemId)
	if itemId ~= slot.selItemId then
		slot:SetSelItemId(itemId)
		itemsTab:PopulateSlots()
		itemsTab:AddUndoState()
		itemsTab.build.buildFlag = true
	end
end

-- Cards ------------------------------------------------------------------------------------

local function lossText(impact)
	if not impact then
		return nil, colors.faint
	end
	local biggest = math.max(impact.damage, impact.defense)
	if biggest < 0.01 then
		return "barely matters", colors.faint
	end
	local label = impact.damage >= impact.defense and "damage" or "defense"
	return string.format("-%d%% %s", math.floor(biggest * 100 + 0.5), label), colors.bad
end

local function loadIcon(file)
	if iconCache[file] == nil then
		-- The working directory is PoB's script folder, where its Assets live.
		local path = "Assets/" .. file .. ".png"
		local probe = io.open(path, "rb")
		iconCache[file] = false
		if probe then
			probe:close()
			local handle = NewImageHandle()
			handle:Load(path)
			iconCache[file] = handle
		end
	end
	return iconCache[file] or nil
end

local function iconFor(slot, item)
	local file = item and TYPE_ICONS[item.type]
	if not file then
		local name = slot.slotName:gsub(" Swap$", "")
		file = SLOT_ICONS[name] or SLOT_ICONS[(name:gsub(" %d+$", ""))]
	end
	return file and loadIcon(file)
end

local function drawIcon(slot, item, x, y, size)
	theme.rect(x, y, size, size, "0E1428", 8)
	local icon = iconFor(slot, item)
	if icon then
		SetDrawColor(1, 1, 1, item and 1 or 0.35)
		DrawImage(icon, x + 2, y + 2, size - 4, size - 4)
	elseif item then
		-- No PoB icon for this slot (some PoE2 slots): a dot in the item's rarity color.
		theme.rect(x + size / 2 - 6, y + size / 2 - 6, 12, 12, RARITY_COLORS[item.rarity] or colors.text, 6)
	end
end

-- Why an off-hand slot is empty when the main-hand weapon takes both hands. Bows are left
-- out: their off-hand holds a quiver.
local function twoHandedReason(itemsTab, slot)
	local suffix = slot.slotName:match("^Weapon 2(.*)$")
	local mainHand = suffix and itemsTab.slots["Weapon 1" .. suffix]
	local weapon = mainHand and itemsTab.items[mainHand.selItemId]
	local tags = weapon and weapon.base and weapon.base.tags
	if tags and tags.twohand and not tags.bow then
		return itemName(weapon) .. " uses both hands"
	end
end

local function drawCard(itemsTab, slot, x, y, w, h, impacts, subtitle)
	local item = itemsTab.items[slot.selItemId]
	local selected = state.selected == slot.slotName
	local isHovered = hovered(x, y, w, h)
	local fill = selected and colors.tile or isHovered and "1A2443" or colors.panel
	theme.box(x, y, w, h, fill, selected and colors.accent or colors.line, 10)
	local iconSize = math.min(ICON_SIZE, h - 16)
	drawIcon(slot, item, x + 10, y + (h - iconSize) / 2, iconSize)
	local tx = x + 18 + iconSize
	local textW = w - (tx - x) - 12
	if not item then
		local reason = twoHandedReason(itemsTab, slot)
		local label = reason and ("Empty: " .. reason) or ("Empty " .. (slot.label or slot.slotName))
		theme.text(tx, y + h / 2 - 9, 16, "UI", colors.faint, fit(16, "UI", label, textW))
	else
		local loss, lossColor = lossText(impacts[slot.slotName])
		local lossW = loss and theme.width(14, "UI BOLD", loss) + 10 or 0
		local twoLines = h > SMALL_CARD_HEIGHT
		local nameY = twoLines and y + 13 or y + h / 2 - 9
		theme.text(tx, nameY, 16, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, fit(16, "UI BOLD", itemName(item), textW - (twoLines and 0 or lossW)))
		local secondY = twoLines and y + h - 28 or nameY + 1
		if twoLines then
			local base = subtitle or item.baseName or ""
			local abyss = abyssalJewels(itemsTab, slot)
			if #abyss > 0 then
				base = base .. " · abyss: " .. table.concat(abyss, ", ")
			end
			theme.text(tx, secondY, 14, "UI", colors.muted, fit(14, "UI", base, textW - lossW))
		end
		if loss then
			theme.text(x + w - 12, secondY, 14, "UI BOLD", lossColor, loss, "RIGHT_X")
		end
		if isHovered then
			state.hover = { slot = slot, item = item, x = x + clicks.dx, y = y + clicks.dy, w = w, h = h }
		end
	end
	if focus.get("item") == slot.slotName then
		if focus.first("item-scroll") then
			state.scroll = math.max(0, state.scroll + y - 60)
		end
		focus.outline(x, y, w, h)
	end
	addButton({ x = x, y = y, w = w, h = h }, function()
		state.selected = slot.slotName
		state.detailScroll = 0
	end)
end

local function drawCardGrid(itemsTab, title, slots, x, y, width, columns, height, impacts, subtitles)
	if #slots == 0 then
		return y
	end
	theme.text(x, y, 17, "UI BOLD", colors.text, title)
	y = y + 30
	local cardW = (width - GAP * (columns - 1)) / columns
	for index, slot in ipairs(slots) do
		local column = (index - 1) % columns
		local row = math.floor((index - 1) / columns)
		drawCard(itemsTab, slot, x + column * (cardW + GAP), y + row * (height + GAP), cardW, height, impacts, subtitles and subtitles[index])
	end
	local rows = math.ceil(#slots / columns)
	return y + rows * (height + GAP) + 16
end

local JEWEL_KINDS = { cluster = "Cluster jewel", timeless = "Timeless jewel" }

-- Jewels socketed in the passive tree, as cards like the gear (same order as the jewel finder).
local function jewelSlots(build)
	local slots, subtitles = { }, { }
	for _, entry in ipairs(jewels.collect(build)) do
		local slot = build.itemsTab.sockets[entry.nodeId]
		table.insert(slots, slot)
		table.insert(subtitles, JEWEL_KINDS[entry.kind] or entry.item.baseName)
	end
	return slots, subtitles
end

local function drawJewels(build, slots, subtitles, x, y, width, columns, impacts)
	if #slots == 0 then
		return y
	end
	local label = "Find jewels on trade"
	ui.button(clicks, x + width - ui.buttonWidth(label), y - 6, label, false, function()
		jewels.open(state.build, nil, state.actions.findOnTrade)
	end)
	return drawCardGrid(build.itemsTab, "Jewels in your tree", slots, x, y, width, columns, CARD_HEIGHT, impacts, subtitles)
end

-- False when the build ignores attribute requirements, or replaces them (Omniscience).
local function requirementsApply(build)
	local env = build.calcsTab.mainEnv
	local output = build.calcsTab.mainOutput or { }
	return not (env and env.modDB:Flag(nil, "IgnoreAttributeRequirements")) and not output.ReqOmni
end

-- Your attributes against the highest requirement of your gear and gems, as PoB's sidebar has it.
local function drawAttributes(build, x, y, width)
	local output = build.calcsTab.mainOutput or { }
	theme.box(x, y, width, 40, colors.panel, colors.line, 10)
	theme.text(x + 14, y + 11, 15, "UI BOLD", colors.text, "Attributes")
	if not requirementsApply(build) then
		theme.text(x + width - 14, y + 11, 14, "UI", colors.faint, "Your build ignores attribute requirements", "RIGHT_X")
	end
	local cx = x + 120
	for _, attribute in ipairs(ATTRIBUTES) do
		local have = math.floor(theme.finite(output[attribute.key]))
		local need = math.floor(theme.finite(output["Req" .. attribute.key]))
		local short = need > have
		local text = string.format("%s %d", attribute.label, have) .. (need > 0 and string.format(" / %d needed", need) or "")
		theme.text(cx, y + 11, 15, "UI", short and colors.bad or colors.muted, text)
		cx = cx + theme.width(15, "UI", text) + 28
	end
	return y + 40 + 18
end

-- Toolbar ----------------------------------------------------------------------------------

local function toolbarButton(x, y, label, primary, onClick)
	return ui.button(clicks, x, y, label, primary, onClick)
end

local function itemSetTitle(itemsTab)
	local set = itemsTab.activeItemSet
	return set and set.title or "Default"
end

local function drawItemSetMenu(itemsTab, x, y)
	if not state.setMenuOpen then
		return
	end
	SetDrawLayer(nil, 20)
	local list = itemsTab.itemSetOrderList
	theme.box(x, y, 220, #list * 28 + 8, colors.panel, "3D4B7A", 8)
	for index, setId in ipairs(list) do
		local set = itemsTab.itemSets[setId]
		local rect = { x = x + 4, y = y + 4 + (index - 1) * 28, w = 212, h = 28 }
		if hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(rect.x, rect.y, rect.w, rect.h, colors.tile, 6)
		end
		theme.text(rect.x + 10, rect.y + 6, 14, "UI", colors.text, set and set.title or "Default")
		addButton(rect, function()
			itemsTab:SetActiveItemSet(setId)
			itemsTab:AddUndoState()
			state.setMenuOpen = false
		end)
	end
	SetDrawLayer(nil, 2)
end

local function drawToolbar(itemsTab, x, y, width)
	local cx = x
	local multipleSets = #itemsTab.itemSetOrderList > 1
	cx = cx + toolbarButton(cx, y, "Item set: " .. itemSetTitle(itemsTab) .. (multipleSets and "  v" or ""), false, function()
		state.setMenuOpen = multipleSets and not state.setMenuOpen
	end) + 8
	local second = itemsTab.activeItemSet.useSecondWeaponSet
	for index, label in ipairs({ "Weapons I", "Weapons II" }) do
		local active = (index == 2) == (second == true)
		cx = cx + toolbarButton(cx, y, label, active, function()
			local button = itemsTab.controls["weaponSwap" .. index]
			if button and button.onClick and not active then
				button.onClick()
			end
		end) + 4
	end
	local rx = x + width
	local tools = {
		{ "All your items (" .. state.itemCount .. ")", openClassic },
		{ "Create a rare", function() itemsTab:CraftItem(); openClassic() end },
		{ "Browse uniques", openClassic },
		{ "Paste an item  Ctrl+V", function() items.paste(itemsTab) end, primary = true },
	}
	for _, tool in ipairs(tools) do
		local w = ui.buttonWidth(tool[1])
		rx = rx - w
		toolbarButton(rx, y, tool[1], tool.primary, tool[2])
		rx = rx - 8
	end
	return y + 48
end

function items.paste(itemsTab)
	local raw = Paste()
	if raw then
		itemsTab:CreateDisplayItemFromRaw(raw, true)
		openClassic()
	end
end

-- Detail panel -----------------------------------------------------------------------------

-- Rounds half away from zero, so -100% stays -100%.
local function round(value)
	return value >= 0 and math.floor(value + 0.5) or -math.floor(-value + 0.5)
end

local function changeText(stat, before, change)
	if stat[3] == "relative" then
		return before > 0 and string.format("%+d%%", round(change / before * 100)) or theme.number(change)
	elseif stat[3] == "points" then
		return string.format("%+d%%", round(change))
	end
	return string.format("%+d", round(change))
end

-- One "without it" line, or nil when the stat doesn't move. PoB returns infinite values on
-- some setups (EHP, damage): those are named rather than turned into a percentage.
local function impactLine(stat, base, output)
	local key = stat[1]
	local rawBefore = base[key] or (stat.fallback and base[stat.fallback])
	local rawAfter = output[key] or (stat.fallback and output[stat.fallback])
	local beforeInfinite, afterInfinite = rawBefore == math.huge, rawAfter == math.huge
	if beforeInfinite ~= afterInfinite then
		return { label = stat[2], text = afterInfinite and "becomes infinite" or "no longer infinite", bad = beforeInfinite }
	end
	local before, after = theme.finite(rawBefore), theme.finite(rawAfter)
	local change = after - before
	if math.abs(change) < 0.5 then
		return nil
	end
	return { label = stat[2], text = changeText(stat, before, change), bad = change < 0 }
end

local function impactOf(build, slotName)
	local cached = state.impacts[slotName]
	if cached and cached.revision == build.outputRevision then
		return cached.lines
	end
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, { repSlotName = slotName })
	local lines = { }
	for _, stat in ipairs(ok and output and IMPACT_STATS or { }) do
		local line = impactLine(stat, base, output)
		if line then
			table.insert(lines, line)
		end
	end
	state.impacts[slotName] = { revision = build.outputRevision, lines = lines }
	return lines
end

local MOD_GROUPS = {
	{ "enchantModLines", "Enchant" },
	{ "scourgeModLines", "Scourge" },
	{ "implicitModLines", "Base" },
	{ "explicitModLines", "Mods" },
	{ "crucibleModLines", "Crucible" },
}

local function modTags(modLine)
	local tags = { }
	for _, tag in ipairs({ "crafted", "fractured", "custom", "mutated" }) do
		if modLine[tag] then
			table.insert(tags, tag)
		end
	end
	if modLine.extra then
		table.insert(tags, "not used by PoB")
	end
	return tags
end

local function drawMods(item, x, y, width)
	for _, group in ipairs(MOD_GROUPS) do
		local lines = item[group[1]]
		if lines and #lines > 0 then
			theme.text(x, y, 12, "UI BOLD", colors.faint, group[2])
			y = y + 20
			for _, modLine in ipairs(lines) do
				local tags = modTags(modLine)
				local text = StripEscapes(modLine.line) .. (#tags > 0 and (theme.esc(colors.faint) .. "  " .. table.concat(tags, ", ")) or "")
				for _, wrapped in ipairs(theme.wrap(14, "UI", text, width)) do
					theme.text(x, y, 14, "UI", modLine.extra and colors.faint or colors.text, wrapped)
					y = y + 20
				end
			end
			y = y + 8
		end
	end
	if item.corrupted then
		theme.text(x, y, 14, "UI BOLD", colors.bad, "Corrupted")
		y = y + 24
	end
	return y
end

local DEFENCE_PROPERTIES = {
	{ "Armour", "Armour" },
	{ "Evasion", "Evasion" },
	{ "EnergyShield", "Energy shield" },
	{ "Ward", "Ward" },
	{ "BlockChance", "Block chance", "%d%%" },
}
local WEAPON_PROPERTIES = {
	{ "PhysicalDPS", "Physical DPS", "%.1f" },
	{ "ElementalDPS", "Elemental DPS", "%.1f" },
	{ "ChaosDPS", "Chaos DPS", "%.1f" },
	{ "TotalDPS", "Total DPS", "%.1f" },
	{ "AttackRate", "Attacks per second", "%.2f" },
	{ "CritChance", "Critical strike chance", "%.2f%%" },
}

local function propertyRows(item)
	local rows = { }
	local function add(data, list)
		for _, property in ipairs(data and list or { }) do
			local value = data[property[1]]
			if type(value) == "number" and value > 0 then
				table.insert(rows, { property[2], string.format(property[3] or "%d", value) })
			end
		end
	end
	add(item.armourData, DEFENCE_PROPERTIES)
	add(item.weaponData and item.weaponData[1], WEAPON_PROPERTIES)
	return rows
end

-- "Requires level 68, 155 Str": a requirement your build does not meet is red.
local function requirementText(build, item)
	local requirements = item.requirements or { }
	local output = build.calcsTab.mainOutput or { }
	local checkAttributes = requirementsApply(build)
	local parts = { }
	if (requirements.level or 0) > 1 then
		local short = requirements.level > (build.characterLevel or 100)
		table.insert(parts, theme.esc(short and colors.bad or colors.text) .. "level " .. requirements.level)
	end
	for _, attribute in ipairs(ATTRIBUTES) do
		local need = requirements[attribute.req] or 0
		if need > 0 then
			local short = checkAttributes and need > theme.finite(output[attribute.key])
			table.insert(parts, theme.esc(short and colors.bad or colors.text) .. need .. " " .. attribute.short)
		end
	end
	if #parts == 0 then
		return nil
	end
	return theme.esc(colors.muted) .. "Requires " .. table.concat(parts, theme.esc(colors.muted) .. ", ")
end

local function drawProperties(build, item, x, y, width)
	for _, row in ipairs(propertyRows(item)) do
		theme.text(x, y, 14, "UI", colors.muted, row[1])
		theme.text(x + width, y, 14, "UI BOLD", colors.text, row[2], "RIGHT_X")
		y = y + 21
	end
	local requires = requirementText(build, item)
	if requires then
		for _, line in ipairs(theme.wrap(14, "UI", requires, width)) do
			theme.text(x, y, 14, "UI", colors.muted, line)
			y = y + 21
		end
	end
	return y + 10
end

local function drawSockets(item, x, y)
	if not item.sockets or #item.sockets == 0 then
		return y
	end
	local SOCKET_COLORS = { R = "FF6B6B", G = "5FD38A", B = "6FA8FF", W = colors.text, A = colors.faint }
	theme.text(x, y + 2, 13, "UI", colors.muted, "Sockets")
	local sx = x + 64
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
	return y + 30
end

local function drawSwaps(itemsTab, slot, x, y, width)
	local options = { }
	for _, itemId in ipairs(slot.items) do
		if itemId ~= 0 and itemId ~= slot.selItemId then
			table.insert(options, itemId)
		end
	end
	if #options == 0 then
		if slot.selItemId == 0 then
			for index, line in ipairs(theme.wrap(14, "UI", "None of your items fits here. Paste one with Ctrl+V, or browse uniques.", width)) do
				theme.text(x, y + (index - 1) * 20, 14, "UI", colors.muted, line)
			end
			return y + 50
		end
		return y
	end
	theme.text(x, y, 14, "UI BOLD", colors.text, "Swap with one of your items")
	y = y + 26
	for index = 1, math.min(MAX_SWAPS, #options) do
		local item = itemsTab.items[options[index]]
		local rect = { x = x - 6, y = y - 3, w = width + 12, h = 24 }
		if hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(rect.x, rect.y, rect.w, rect.h, colors.tile, 6)
		end
		theme.text(x, y, 14, "UI", RARITY_COLORS[item.rarity] or colors.text, itemName(item))
		addButton(rect, function() equip(itemsTab, slot, item.id) end)
		y = y + 24
	end
	if #options > MAX_SWAPS then
		theme.text(x, y, 13, "UI", colors.faint, (#options - MAX_SWAPS) .. " more in All your items")
		y = y + 22
	end
	return y + 10
end

-- Cluster and timeless jewels have their own finder; everything else uses the trade search.
local function findBetter(build, slot, item)
	if slot.nodeId and (item.clusterJewel or item.baseName == "Timeless Jewel") then
		jewels.open(build, slot.nodeId, state.actions.findOnTrade)
	else
		state.actions.findOnTrade(slot.slotName)
	end
end

local function drawActions(build, slot, item, x, y)
	local cx = x
	local itemsTab = build.itemsTab
	local actions = {
		{ "Find a better one on trade", function() findBetter(build, slot, item) end, primary = true },
		{ "Edit", function() itemsTab.controls.itemList:OnSelClick(0, item.id, true); openClassic() end },
		{ "Copy", function() Copy(item:BuildRaw():gsub("\n", "\r\n")) end },
		{ "Unequip", function() equip(itemsTab, slot, 0) end },
	}
	for _, action in ipairs(actions) do
		local w = ui.buttonWidth(action[1])
		if cx + w > x + DETAIL_WIDTH - PAD * 2 + 1 then
			cx, y = x, y + 40
		end
		toolbarButton(cx, y, action[1], action.primary, action[2])
		cx = cx + w + 8
	end
	return y + 44
end

local function drawDetailContent(build, width)
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[state.selected or ""]
	local inner = width - PAD * 2
	local cx, cy = PAD, 20 - state.detailScroll
	if not slot then
		theme.text(cx, cy, 16, "UI BOLD", colors.text, "Pick a slot")
		theme.text(cx, cy + 28, 14, "UI", colors.muted, "Click a card to see the item and what it gives you.")
		return cy + 60
	end
	local item = itemsTab.items[slot.selItemId]
	theme.text(cx, cy, 13, "UI", colors.faint, slot.nodeId and "Jewel in your tree" or slot.label or slot.slotName)
	if not item then
		theme.text(cx, cy + 20, 22, "UI BOLD", colors.faint, "Empty")
		local reason = twoHandedReason(itemsTab, slot)
		if reason then
			theme.text(cx, cy + 50, 14, "UI", colors.muted, reason .. ", so nothing goes here.")
			cy = cy + 24
		end
		return drawSwaps(itemsTab, slot, cx, cy + 64, inner)
	end
	theme.text(cx, cy + 18, 24, "UI DISPLAY", RARITY_COLORS[item.rarity] or colors.text, itemName(item))
	local info = (item.baseName or "") .. (item.itemLevel and ("  ·  item level " .. item.itemLevel) or "") .. ((item.quality or 0) > 0 and ("  ·  quality " .. item.quality .. "%") or "")
	theme.text(cx, cy + 50, 13, "UI", colors.muted, info)
	cy = drawProperties(build, item, cx, cy + 78, inner) + 6
	local lines = impactOf(build, slot.slotName)
	if #lines > 0 then
		theme.box(cx - 4, cy - 6, inner + 8, 34 + #lines * 22, colors.panel, colors.line, 10)
		theme.text(cx + 8, cy + 2, 14, "UI BOLD", colors.text, "Without it")
		cy = cy + 28
		for _, line in ipairs(lines) do
			theme.text(cx + 8, cy, 14, "UI", colors.muted, line.label)
			theme.text(cx + inner - 8, cy, 14, "UI BOLD", line.bad and colors.bad or colors.good, line.text, "RIGHT_X")
			cy = cy + 22
		end
		cy = cy + 20
	end
	cy = drawMods(item, cx, cy, inner)
	cy = drawSockets(item, cx, cy)
	cy = drawActions(build, slot, item, cx, cy + 6)
	return drawSwaps(itemsTab, slot, cx, cy + 8, inner)
end

local function drawDetail(build, x, y, width, height)
	theme.rect(x, y, width, height, "131A33")
	theme.rect(x, y, 1, height, colors.line)
	SetViewport(x, y, width, height)
	drawingIn(x, y, { x = x, y = y, w = width, h = height })
	local bottom = drawDetailContent(build, width)
	drawingIn(0, 0, nil)
	SetViewport()
	state.detailRect = { x = x, y = y, w = width, h = height }
	state.detailContent = bottom + state.detailScroll
end

-- Frame ------------------------------------------------------------------------------------

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, "131A33")
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local x = viewport.x + PAD
	toolbarButton(x, viewport.y + 6, "< Back to equipped items", false, function() state.classic = false end)
	theme.text(x + 220, viewport.y + 14, 13, "UI", colors.muted, "PoB's full item tools: paste or edit an item, browse uniques and rares, craft.")
end

local function countItems(itemsTab)
	local count = 0
	for _ in pairs(itemsTab.items) do
		count = count + 1
	end
	return count
end

-- PoB's full item tooltip (properties, requirements, mods, what equipping it changes) on hover.
local function drawHoverTooltip(build)
	local hover = state.hover
	if not hover or state.setMenuOpen then
		return
	end
	state.tooltip = state.tooltip or theme.newControl("Tooltip")
	if state.tooltip:CheckForUpdate(hover.item, build.outputRevision, IsKeyDown("SHIFT")) then
		build.itemsTab:AddItemTooltip(state.tooltip, hover.item, hover.slot)
	end
	SetDrawLayer(5, 100)
	state.tooltip:Draw(hover.x, hover.y, hover.w, hover.h, main.viewPort)
	SetDrawLayer(1, 1)
end

function items.draw(build, viewport, gearImpact)
	if state.build ~= build then
		return
	end
	-- Arriving from "where this number comes from": show that slot's card and details.
	local focused = focus.get("item")
	if focused and focus.first("item-select") then
		state.selected, state.detailScroll, state.classic = focused, 0, false
		jewels.close()
	end
	if jewels.isOpen() then
		jewels.draw(build, viewport)
		return
	end
	clicks:reset()
	SetDrawLayer(1, 0)
	if state.classic then
		drawBackBar(viewport)
		SetDrawLayer(5, 0)
		return
	end
	local itemsTab = build.itemsTab
	state.itemCount = countItems(itemsTab)
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	local mainW = viewport.width - DETAIL_WIDTH
	local groups = slotGroups(itemsTab)
	local jewelList, jewelSubtitles = jewelSlots(build)
	state.selected = state.selected or (groups.gear[1] and groups.gear[1].slotName)
	-- Measured a few per frame, gear first.
	local names = { }
	for _, list in ipairs({ groups.gear, groups.flasks, groups.charms, groups.other, jewelList }) do
		for _, slot in ipairs(list) do
			table.insert(names, slot.slotName)
		end
	end
	local impacts = gearImpact(build, names)
	local x = viewport.x + PAD
	local width = mainW - PAD * 2
	SetDrawLayer(1, 1)
	local y = drawToolbar(itemsTab, x, viewport.y + 16, width)
	local listTop = y
	local listRect = { x = viewport.x, y = listTop, w = mainW, h = viewport.y + viewport.height - listTop }
	SetViewport(listRect.x, listRect.y, listRect.w, listRect.h)
	drawingIn(listRect.x, listRect.y, listRect)
	state.hover = nil
	local columns = width >= 1000 and 4 or width >= 700 and 3 or 2
	local ly = 4 - state.scroll
	ly = drawAttributes(build, PAD, ly, width)
	ly = drawCardGrid(itemsTab, "Equipped", groups.gear, PAD, ly, width, columns, CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Flasks", groups.flasks, PAD, ly, width, columns, CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Charms", groups.charms, PAD, ly, width, columns, CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Other slots", groups.other, PAD, ly, width, columns, SMALL_CARD_HEIGHT, impacts)
	ly = drawJewels(build, jewelList, jewelSubtitles, PAD, ly, width, columns, impacts)
	drawingIn(0, 0, nil)
	SetViewport()
	state.listRect = listRect
	state.listContent = ly + state.scroll
	drawDetail(build, viewport.x + mainW, viewport.y, DETAIL_WIDTH, viewport.height)
	drawItemSetMenu(itemsTab, x, viewport.y + 52)
	drawHoverTooltip(build)
	SetDrawLayer(5, 0)
end

function items.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	if jewels.isOpen() then
		return jewels.input(inputEvents)
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			local clicked = clicks:click()
			if not clicked then
				state.setMenuOpen = false
			end
			if clicked then
				inputEvents[id] = nil
			end
		elseif not state.classic and event.type == "KeyDown" and event.key == "v" and IsKeyDown("CTRL") then
			items.paste(build.itemsTab)
			inputEvents[id] = nil
		elseif not state.classic and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			local step = event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP
			if state.listRect and inside(state.listRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.listContent or 0) - state.listRect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + step, maxScroll))
			elseif state.detailRect and inside(state.detailRect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.detailContent or 0) - state.detailRect.h + 20)
				state.detailScroll = math.max(0, math.min(state.detailScroll + step, maxScroll))
			end
			inputEvents[id] = nil
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks.
function items.debugSelect(slotName, classic, scroll)
	state.selected = slotName
	state.classic = classic or false
	state.scroll = scroll or 0
end

return items
