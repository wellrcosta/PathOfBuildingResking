-- The Items tab: equipped gear laid out like the game's inventory (what each item is worth to the
-- build), the selected item's details with what you lose without it, and quick swaps with your other items.
-- PoB's full item tools (paste, craft, unique and rare lists, the item editor) are one click
-- away: they open PoB's own Items screen, with a bar to come back.

local theme = require("reskin.theme")
local minions = require("reskin.minions")
local ui = require("reskin.ui")
local trial = require("reskin.trial")
local jewelPreview = require("reskin.jewel_preview")
local jewels = require("reskin.jewels")
local focus = require("reskin.focus")
local art = require("reskin.art")
local runes = require("reskin.runes")
local poe2 = require("reskin.poe2")
local colors = theme.colors
local fontSize = theme.fontSize

local items = { }

local PAD = 20
local DETAIL_WIDTH = 400
local CARD_HEIGHT = 68
local SMALL_CARD_HEIGHT = 56
local ICON_SIZE = 40
local GAP = 10
local BACK_BAR = 44
local SCROLL_STEP = 60
local OTHER_SLOTS = { Head = true, Body = true, Arm = true, Leg = true }

local RARITY_COLORS = {
	RARE = colors.rarityRare,
	UNIQUE = colors.rarityUnique,
	RELIC = colors.rarityRelic,
	MAGIC = colors.rarityMagic,
	NORMAL = colors.text,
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

-- PoB's item editor --------------------------------------------------------------------------
-- In editor mode PoB's whole Items screen runs, but only its item editor shows (everything
-- anchored to anchorDisplayItem: Add/Save, Edit... for the item text, variants, affixes,
-- influences, and the tooltip), moved below the reskin's bar; the rest is hidden.

local function editing()
	return state.editor and state.build and state.build.itemsTab.displayItem ~= nil
end

local function hideNonEditorControls(itemsTab)
	for _, control in pairs(itemsTab.controls) do
		if not control.reskinEditorWrapped and control ~= itemsTab.anchorDisplayItem then
			control.reskinEditorWrapped = true
			if not ui.anchoredTo(control, itemsTab.anchorDisplayItem) then
				local shown = control.shown
				control.shown = function(self)
					if editing() then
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

-- The editor's anchor hangs off PoB's item list, hidden here: in editor mode it stands on its
-- own (position and visibility), so the whole editor shows below the reskin's bar.
local function placeEditor(itemsTab)
	local anchor = itemsTab.anchorDisplayItem
	local class = getmetatable(anchor)
	anchor.GetPos = function(self)
		if editing() and state.editorPos then
			return state.editorPos.x, state.editorPos.y
		end
		return class.GetPos(self)
	end
	anchor.IsShown = function(self)
		if editing() then
			return true
		end
		return class.IsShown(self)
	end
end

function items.setup(build, actions, viewportFunc)
	local itemsTab = build.itemsTab
	local classDraw = getmetatable(itemsTab).Draw
	state = { build = build, actions = actions, classic = false, scroll = 0, detailScroll = 0 }
	placeEditor(itemsTab)
	-- PoB's own screen draws in classic mode (all of it) and editor mode (its item editor only),
	-- below the bar that leads back.
	itemsTab.Draw = function(self, _, inputEvents)
		-- Added or saved (the item it edited is gone): back to the equipped items. Before an item
		-- exists (Create a rare's base picker) the editor waits.
		if state.editor and self.displayItem then
			state.editorHadItem = true
		elseif state.editor and state.editorHadItem then
			state.editor, state.editorHadItem = false, false
		end
		if state.classic or state.editor then
			hideNonEditorControls(self)
			-- PoB passes its fixed sidebar layout; the reskin's frame decides the space.
			local viewport = viewportFunc()
			local area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
			state.editorPos = { x = area.x + PAD, y = area.y + 16 }
			return classDraw(self, area, inputEvents)
		end
	end
end

-- Opens PoB's item editor (in the reskin's frame) on the display item already set.
local function openEditor()
	state.editor, state.classic, state.pasted, state.editorHadItem = true, false, nil, false
	jewels.close()
end

-- PoB's editor on one of your items (Save keeps the change).
local function editItem(itemsTab, item)
	itemsTab.controls.itemList:OnSelClick(0, item.id, true)
	openEditor()
end

function items.isClassic()
	return state.classic
end

local function openClassic()
	state.classic = true
end

-- Slots -------------------------------------------------------------------------------------

local function groupOf(name)
	if name:find("^Flask") then
		return "flasks"
	elseif name:find("^Charm") then
		return "charms"
	elseif OTHER_SLOTS[(name:gsub(" %d+$", ""))] then
		return "other"
	end
	return "gear"
end

-- The worn piece the build would miss least: the first one to replace. Only main gear counts
-- (flasks, charms, limbs and jewels are small by design), and nothing under 1% (often "PoB
-- can't measure it"). Nil until every piece is measured, so the mark doesn't jump around
-- while measuring runs, and when there is nothing to compare it with.
function items.weakestSlot(impacts, slotNames)
	local weakest, smallest, candidates = nil, nil, 0
	for _, slotName in ipairs(slotNames) do
		if groupOf(slotName) == "gear" and not slotName:find("Abyssal") then
			local impact = impacts[slotName]
			if not impact then
				return nil
			end
			local worth = math.max(impact.damage, impact.defense)
			if worth >= 0.01 then
				candidates = candidates + 1
				if not smallest or worth < smallest then
					weakest, smallest = slotName, worth
				end
			end
		end
	end
	return candidates >= 2 and weakest or nil
end

local function isVisible(itemsTab, slot)
	if slot.nodeId or slot.inactive or slot.slotName:find("Abyssal") then
		return false
	end
	if slot.weaponSet then
		return slot.weaponSet == poe2.activeWeaponSet(itemsTab.activeItemSet)
	end
	return slot:IsShown()
end

local function slotGroups(itemsTab)
	local groups = { gear = { }, flasks = { }, charms = { }, other = { } }
	for _, slot in ipairs(itemsTab.orderedSlots) do
		if isVisible(itemsTab, slot) then
			table.insert(groups[groupOf(slot.slotName)], slot)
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
	-- Under 1%: no tag. A small number here often means "not measured" (an item whose value
	-- PoB can't calculate), not "unimportant", so it is left out.
	if biggest < 0.01 then
		return nil, colors.faint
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
	if not file and slot then
		local name = slot.slotName:gsub(" Swap$", "")
		file = SLOT_ICONS[name] or SLOT_ICONS[(name:gsub(" %d+$", ""))]
	end
	return file and loadIcon(file)
end

local function drawIcon(slot, item, x, y, size)
	theme.rect(x, y, size, size, colors.well, 8)
	local image = art.image(item)
	local icon = not image and iconFor(slot, item)
	if image then
		art.draw(image, x + 2, y + 2, size - 4, size - 4)
	elseif icon then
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
	local fill = selected and colors.tile or isHovered and colors.raised or colors.panel
	theme.box(x, y, w, h, fill, selected and colors.accent or colors.line, 10)
	local iconSize = math.min(ICON_SIZE, h - 16)
	drawIcon(slot, item, x + 10, y + (h - iconSize) / 2, iconSize)
	local tx = x + 18 + iconSize
	local textW = w - (tx - x) - 12
	if not item then
		local reason = twoHandedReason(itemsTab, slot)
		local label = reason and ("Empty: " .. reason) or ("Empty " .. (slot.label or slot.slotName))
		ui.fitted(tx, y + h / 2 - 9, fontSize.body, "UI", colors.faint, label, textW)
	else
		local loss, lossColor = lossText(impacts[slot.slotName])
		local lossW = loss and theme.width(fontSize.body, "UI BOLD", loss) + 10 or 0
		local twoLines = h > SMALL_CARD_HEIGHT
		local nameY = twoLines and y + 13 or y + h / 2 - 9
		ui.fitted(tx, nameY, fontSize.heading, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, itemName(item), textW - (twoLines and 0 or lossW), nil, twoLines)
		local secondY = twoLines and y + h - 28 or nameY + 1
		if twoLines then
			local base = subtitle or item.baseName or ""
			local abyss = abyssalJewels(itemsTab, slot)
			if #abyss > 0 then
				base = base .. " · abyss: " .. table.concat(abyss, ", ")
			end
			ui.fitted(tx, secondY, fontSize.body, "UI", colors.muted, base, textW - lossW)
		end
		if loss then
			theme.text(x + w - 12, secondY, fontSize.body, "UI BOLD", lossColor, loss, "RIGHT_X")
		end
		if isHovered then
			state.hover = { slot = slot, item = item, x = x + clicks.dx, y = y + clicks.dy, w = w, h = h }
		end
	end
	if isHovered then
		state.underCursor = slot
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
	theme.text(x, y, fontSize.value, "UI BOLD", colors.text, title)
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

-- Paper doll ----------------------------------------------------------------------------------
-- Gear laid out like the game's inventory, on an 8 x 6 grid of cells: { column, row, width,
-- height }. Flasks and charms go on a row below it.
local DOLL_AREAS = {
	["Weapon 1"] = { 0, 0, 2, 4 },
	Helmet = { 3, 0, 2, 2 },
	["Weapon 2"] = { 6, 0, 2, 4 },
	["Ring 3"] = { 2, 2, 1, 1 },
	["Body Armour"] = { 3, 2, 2, 3 },
	Amulet = { 5, 2, 1, 1 },
	["Ring 1"] = { 2, 3, 1, 1 },
	["Ring 2"] = { 5, 3, 1, 1 },
	Gloves = { 1, 4, 2, 2 },
	Belt = { 3, 5, 2, 1 },
	Boots = { 5, 4, 2, 2 },
}
local DOLL_COLUMNS, DOLL_ROWS = 8, 6
local DOLL_GAP = 8
local DOLL_MAX_CELL = 68

local function dollArea(slot)
	return DOLL_AREAS[(slot.slotName:gsub(" Swap$", ""))]
end

-- PoE2: the runes and soul cores in the item, down its right edge (as the game shows sockets).
local function drawSlotRunes(item, x, y, w, h)
	local count = item.itemSocketCount or 0
	if count == 0 or not item.runes then
		return
	end
	local size = math.min(22, (h - 28) / count - 2)
	local rx, ry = x + w - size - 4, y + 24
	for index = 1, count do
		local name = item.runes[index]
		local filled = name and name ~= "None"
		local isHovered = hovered(rx, ry, size, size)
		theme.box(rx, ry, size, size, colors.well, isHovered and colors.accent or colors.line, size / 2)
		local image = filled and art.rune(name)
		if image then
			art.draw(image, rx + 1, ry + 1, size - 2, size - 2)
		end
		if isHovered then
			state.runeHover = { name = filled and name or nil, item = item, x = rx + clicks.dx, y = ry + clicks.dy, size = size }
		end
		ry = ry + size + 2
	end
end

-- One inventory slot: PoB's slot icon, and on the bigger slots the item's name (in its
-- rarity color) and what it is worth to the build. Hover shows the full item.
local function drawDollSlot(itemsTab, slot, x, y, w, h, impacts, cell)
	local item = itemsTab.items[slot.selItemId]
	local selected = state.selected == slot.slotName
	local isHovered = hovered(x, y, w, h)
	local rarity = item and (RARITY_COLORS[item.rarity] or colors.text)
	local border = selected and colors.accent or isHovered and colors.controlHover or colors.line
	if selected then
		theme.rect(x - 2, y - 2, w + 4, h + 4, colors.accent, 8)
	end
	theme.box(x, y, w, h, isHovered and colors.raised or (item and colors.tile or colors.well), border, 6)
	-- Two cells wide or more: room for the name. Narrow slots (rings, flasks) show the item on hover.
	local big = w > cell * 1.5
	local iconSize = math.min(w, h) * (big and 0.5 or 0.72)
	local image = art.image(item)
	local icon = not image and iconFor(slot, item)
	if image then
		art.draw(image, x + 4, y + 4, w - 8, h - 8)
	elseif icon then
		local iconY = big and item and y + h * 0.42 - iconSize / 2 or y + (h - iconSize) / 2
		SetDrawColor(1, 1, 1, item and 0.9 or 0.25)
		DrawImage(icon, x + (w - iconSize) / 2, iconY, iconSize, iconSize)
	elseif item then
		theme.rect(x + w / 2 - 6, y + h / 2 - 6, 12, 12, rarity, 6)
	end
	if item and big then
		local loss, lossColor = lossText(impacts[slot.slotName])
		if loss and slot.slotName == state.weakest then
			local marked = loss .. ", weakest"
			loss = theme.width(fontSize.small, "UI BOLD", marked) <= w - 8 and marked or loss
			lossColor = colors.warn
		end
		if loss then
			theme.fill(colors.well, 0.8)
			DrawRoundedRect(x + 1, y + 1, w - 2, 20, 5)
			theme.text(x + w / 2, y + 4, fontSize.small, "UI BOLD", lossColor, loss, "CENTER_X")
		end
		-- One cell high (belt): the name would cover the art; it is on hover.
		if h > cell * 1.5 then
			local nameH = ui.wrappedHeight(fontSize.body, "UI BOLD", itemName(item), w - 10, 15)
			theme.fill(colors.well, 0.8)
			DrawRoundedRect(x + 1, y + h - nameH - 9, w - 2, nameH + 8, 5)
			ui.wrapped(x + w / 2, y + h - nameH - 5, fontSize.body, "UI BOLD", rarity, itemName(item), w - 10, 15, "CENTER_X")
		end
	elseif item and h > w then
		-- A flask: only the percentage it is worth.
		local impact = impacts[slot.slotName]
		local loss, lossColor = lossText(impact)
		if loss and impact and math.max(impact.damage, impact.defense) >= 0.01 then
			theme.fill(colors.well, 0.8)
			DrawRoundedRect(x + 1, y + 1, w - 2, 20, 5)
			theme.text(x + w / 2, y + 4, fontSize.small, "UI BOLD", lossColor, loss:match("^%S+"), "CENTER_X")
		end
	elseif not item and big and h > cell * 1.5 then
		local reason = twoHandedReason(itemsTab, slot)
		ui.wrapped(x + w / 2, y + h - 40, fontSize.small, "UI", colors.faint, reason or ("Empty " .. (slot.label or slot.slotName)), w - 10, 15, "CENTER_X")
	end
	if item then
		drawSlotRunes(item, x, y, w, h)
	end
	if item and isHovered and not (state.runeHover and state.runeHover.item == item) then
		state.hover = { slot = slot, item = item, x = x + clicks.dx, y = y + clicks.dy, w = w, h = h }
	end
	if isHovered then
		state.underCursor = slot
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

-- The bottom row: PoE1's five flasks; PoE2's life flask, charms, mana flask.
local function dollBottomRow(flasks, charms)
	if #charms == 0 then
		return flasks
	end
	local row = { flasks[1] }
	for _, charm in ipairs(charms) do
		table.insert(row, charm)
	end
	for index = 2, #flasks do
		table.insert(row, flasks[index])
	end
	return row
end

-- Draws the doll; returns the y below it and the gear slots it has no place for.
local function drawDoll(itemsTab, groups, x, y, width, impacts)
	theme.text(x, y, fontSize.value, "UI BOLD", colors.text, "Equipped")
	y = y + 30
	local cell = math.min(DOLL_MAX_CELL, math.floor((width - DOLL_GAP * (DOLL_COLUMNS - 1)) / DOLL_COLUMNS))
	local step = cell + DOLL_GAP
	local left = x + math.floor((width - (DOLL_COLUMNS * step - DOLL_GAP)) / 2)
	-- Weapon sets, as in the game: I / II above each weapon column.
	local activeSet = poe2.activeWeaponSet(itemsTab.activeItemSet)
	local labels = { "I", "II" }
	local third = itemsTab.controls.weaponSwap3
	if third and third:IsShown() then
		table.insert(labels, "III")
	end
	for _, column in ipairs({ 0, 6 }) do
		local px = left + column * step + (2 * step - DOLL_GAP) / 2 - 20 * #labels + 2
		for index, label in ipairs(labels) do
			local active = index == activeSet
			local bx = px + (index - 1) * 40
			ui.drawButton(bx, y, 36, 26, label, { active = active, hovered = hovered(bx, y, 36, 26) })
			addButton({ x = bx, y = y, w = 36, h = 26 }, function()
				local button = itemsTab.controls["weaponSwap" .. index]
				if button and button.onClick and not active then
					button.onClick()
				end
			end)
		end
	end
	y = y + 34
	local leftover = { }
	for _, slot in ipairs(groups.gear) do
		local area = dollArea(slot)
		if area then
			drawDollSlot(itemsTab, slot, left + area[1] * step, y + area[2] * step, area[3] * step - DOLL_GAP, area[4] * step - DOLL_GAP, impacts, cell)
		else
			table.insert(leftover, slot)
		end
	end
	y = y + DOLL_ROWS * step + 8
	local row = dollBottomRow(groups.flasks, groups.charms)
	if #row > 0 then
		local rowW = #row * step - DOLL_GAP
		local rx = x + math.floor((width - rowW) / 2)
		for _, slot in ipairs(row) do
			local tall = not slot.slotName:find("^Charm")
			local h = tall and step * 2 - DOLL_GAP or cell
			drawDollSlot(itemsTab, slot, rx, y + (tall and 0 or cell / 2 + DOLL_GAP / 2), cell, h, impacts, cell)
			rx = rx + step
		end
		y = y + step * 2
	end
	return y + 12, leftover
end

-- Jewels socketed in the passive tree (same order as the jewel finder).
local function jewelSlots(build)
	local slots = { }
	for _, entry in ipairs(jewels.collect(build)) do
		table.insert(slots, build.itemsTab.sockets[entry.nodeId])
	end
	return slots
end

local JEWEL_GROUPS = {
	{ kind = "cluster", title = "Cluster jewels" },
	{ kind = "timeless", title = "Timeless jewels" },
	{ kind = "other", title = "Base jewels" },
}
local JEWEL_SQUARE, JEWEL_COLUMN = 64, 84

-- Jewels in the tree as in poe.ninja: grouped by kind, a square with the jewel's art and its
-- name under it; hover for the jewel, click for its details.
local function drawJewels(build, x, y, width, impacts)
	local list = jewels.collect(build)
	if #list == 0 then
		return y
	end
	theme.text(x, y, fontSize.value, "UI BOLD", colors.text, "Jewels in your tree")
	local label = "Find jewels on trade"
	ui.button(clicks, x + width - ui.buttonWidth(label), y - 6, label, false, function()
		jewels.open(state.build, nil, state.actions.findOnTrade)
	end)
	y = y + 36
	local gx, rowTop, rowBottom = x, y, y
	for _, group in ipairs(JEWEL_GROUPS) do
		local entries = { }
		for _, entry in ipairs(list) do
			if entry.kind == group.kind then
				table.insert(entries, entry)
			end
		end
		if #entries > 0 then
			local groupW = math.max(#entries * JEWEL_COLUMN, theme.width(fontSize.small, "UI BOLD", group.title:upper()) + 12)
			if gx > x and gx + groupW > x + width then
				gx, rowTop = x, rowBottom + 12
			end
			theme.text(gx, rowTop, fontSize.small, "UI BOLD", colors.faint, group.title:upper())
			local columnBottom = rowTop
			for index, entry in ipairs(entries) do
				local slot = build.itemsTab.sockets[entry.nodeId]
				local sx, sy = gx + (index - 1) * JEWEL_COLUMN, rowTop + 22
				drawDollSlot(build.itemsTab, slot, sx, sy, JEWEL_SQUARE, JEWEL_SQUARE, impacts, JEWEL_SQUARE)
				-- A rare still called PoB's default "New Item" says more by its base.
				local name = itemName(entry.item) == "New Item" and entry.item.baseName or itemName(entry.item)
				local nameH = ui.wrapped(sx + JEWEL_SQUARE / 2, sy + JEWEL_SQUARE + 4, fontSize.small, "UI", colors.muted, name, JEWEL_COLUMN - 8, 13, "CENTER_X")
				columnBottom = math.max(columnBottom, sy + JEWEL_SQUARE + 4 + nameH)
			end
			rowBottom = math.max(rowBottom, columnBottom)
			gx = gx + groupW + 24
		end
	end
	return rowBottom + 24
end

-- False when the build ignores attribute requirements, or replaces them (Omniscience).
local function requirementsApply(build)
	local env = build.calcsTab.mainEnv
	local output = build.calcsTab.mainOutput or { }
	return not (env and env.modDB:Flag(nil, "IgnoreAttributeRequirements")) and not output.ReqOmni
end

-- Your attributes against the highest requirement of your gear and gems, as PoB's sidebar has it.
local function attributeEntries(output)
	local entries = { }
	for _, attribute in ipairs(ATTRIBUTES) do
		local have = math.floor(theme.finite(output[attribute.key]))
		local need = math.floor(theme.finite(output["Req" .. attribute.key]))
		table.insert(entries, {
			full = string.format("%s %d", attribute.label, have) .. (need > 0 and string.format(" / %d needed", need) or ""),
			short = string.format("%s %d", attribute.short, have) .. (need > 0 and string.format(" / %d", need) or ""),
			color = need > have and colors.bad or colors.muted,
		})
	end
	return entries
end

local function entriesWidth(entries, field)
	local total = 0
	for _, entry in ipairs(entries) do
		total = total + theme.width(fontSize.body, "UI", entry[field]) + 24
	end
	return total
end

-- Full names ("Strength 171 / 109 needed") beside the title when they fit, else short ones
-- ("Str 171 / 109"); when even those don't, they go on a second line of the box.
local function drawAttributes(build, x, y, width)
	local output = build.calcsTab.mainOutput or { }
	local entries = attributeEntries(output)
	local note = not requirementsApply(build) and "Your build ignores attribute requirements"
	local room = width - 134 - (note and theme.width(fontSize.body, "UI", note) + 20 or 0)
	local field = entriesWidth(entries, "full") <= room and "full" or "short"
	local cx, cy, height = x + 120, y + 11, 40
	if entriesWidth(entries, field) > room then
		cx, cy, height = x + 14, y + 36, 62
	end
	theme.box(x, y, width, height, colors.panel, colors.line, theme.radius.card)
	theme.text(x + 14, y + 11, fontSize.heading, "UI BOLD", colors.text, "Attributes")
	if note then
		theme.text(x + width - 14, y + 11, fontSize.body, "UI", colors.faint, ui.fit(fontSize.body, "UI", note, width - 134), "RIGHT_X")
	end
	for _, entry in ipairs(entries) do
		theme.text(cx, cy, fontSize.body, "UI", entry.color, entry[field])
		cx = cx + theme.width(fontSize.body, "UI", entry[field]) + 24
	end
	return y + height + 18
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
	theme.box(x, y, 220, #list * 28 + 8, colors.panel, colors.control, theme.radius.tile)
	for index, setId in ipairs(list) do
		local set = itemsTab.itemSets[setId]
		local rect = { x = x + 4, y = y + 4 + (index - 1) * 28, w = 212, h = 28 }
		if hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(rect.x, rect.y, rect.w, rect.h, colors.tile, 6)
		end
		theme.text(rect.x + 10, rect.y + 6, fontSize.body, "UI", colors.text, set and set.title or "Default")
		addButton(rect, function()
			itemsTab:SetActiveItemSet(setId)
			itemsTab:AddUndoState()
			state.setMenuOpen = false
		end)
	end
	SetDrawLayer(nil, 2)
end

local function drawToolbar(itemsTab, x, y, width)
	local multipleSets = #itemsTab.itemSetOrderList > 1
	-- Spaces leave room for the dropdown triangle, drawn as on the other dropdowns.
	local setLabel = "Item set: " .. itemSetTitle(itemsTab) .. (multipleSets and "      " or "")
	local setW = toolbarButton(x, y, setLabel, false, function()
		state.setMenuOpen = multipleSets and not state.setMenuOpen
	end)
	if multipleSets then
		local ax, ay = x + setW - 22, y + 13
		theme.fill(colors.muted)
		DrawImageQuad(nil, ax, ay, ax + 10, ay, ax + 5, ay + 6, ax + 5, ay + 6)
	end
	local tools = {
		{ "All your items (" .. state.itemCount .. ")", function() state.allItems, state.pickedItem, state.scroll = true, nil, 0 end },
		{ "Create a rare", function() itemsTab:CraftItem(); openEditor() end },
		{ "Browse uniques", openClassic },
		{ "Paste an item  Ctrl+V", function() items.paste(itemsTab) end, primary = true },
	}
	-- Tools sit right-aligned beside the set button; those that don't fit wrap onto rows below.
	local rowY, rowLeft, rx = y, x + setW + 16, x + width
	for _, tool in ipairs(tools) do
		local w = ui.buttonWidth(tool[1])
		if rx - w < rowLeft and rx < x + width then
			rowY, rowLeft, rx = rowY + 40, x, x + width
		elseif rx - w < rowLeft then
			rowY, rowLeft = rowY + 40, x
		end
		rx = rx - w
		toolbarButton(rx, rowY, tool[1], tool.primary, tool[2])
		rx = rx - 8
	end
	return rowY + 48
end

-- Detail panel -----------------------------------------------------------------------------

-- Mod groups with the game's colors: base and explicit mods blue, the rest their own.
local MOD_GROUPS = {
	{ "runeModLines", "Runes", colors.noteRune },
	{ "enchantModLines", "Enchant", colors.modCrafted },
	{ "scourgeModLines", "Scourge", colors.modScourge },
	{ "implicitModLines", "Base", colors.rarityMagic },
	{ "explicitModLines", "Mods", colors.rarityMagic },
	{ "crucibleModLines", "Crucible", colors.modCrucible },
}

-- Mods that stand out in the game: their color, a bar beside the line and a tag.
local MOD_KINDS = {
	{ "crafted", colors.modCrafted },
	{ "fractured", colors.modFractured },
	{ "mutated", colors.modMutated },
	{ "custom", colors.modCustom },
}

local function modKind(modLine)
	for _, kind in ipairs(MOD_KINDS) do
		if modLine[kind[1]] then
			return kind
		end
	end
end

-- A mod line as the item has it: nil when it belongs to another variant of a unique (or PoB
-- hides it, like zero values), else the rolled value as PoB shows it.
local function modLineText(item, modLine)
	if item.CheckModLineVariant and not item:CheckModLineVariant(modLine) then
		return nil
	end
	local text = itemLib and itemLib.formatModLine and itemLib.formatModLine(modLine) or modLine.line
	return text and StripEscapes(text)
end

local MOD_LINE = 20

-- PoB flags enchants as crafted too: no tag there, the group already says what they are.
local function drawModLine(modLine, text, color, x, y, width, isEnchant)
	local kind = modKind(modLine)
	if isEnchant and kind and kind[1] == "crafted" then
		kind = nil
	end
	local tag = kind and kind[1]:upper()
	local tagW = tag and theme.width(fontSize.small, "UI BOLD", tag) + 14 or 0
	if modLine.extra then
		color, text = colors.faint, text .. "  (not used by PoB)"
	elseif kind then
		color = kind[2]
	end
	local lines = theme.wrap(fontSize.body, "UI", text, width - 12 - tagW)
	if kind then
		theme.rect(x, y + 1, 3, #lines * MOD_LINE - 4, kind[2], 1)
		local px = x + width - tagW + 6
		theme.box(px, y + 1, tagW - 6, 17, colors.well, kind[2], 4)
		theme.text(px + (tagW - 6) / 2, y + 3, fontSize.small, "UI BOLD", kind[2], tag, "CENTER_X")
	end
	for _, line in ipairs(lines) do
		theme.text(x + 12, y, fontSize.body, "UI", color, line)
		y = y + MOD_LINE
	end
	return y
end

local function drawMods(item, x, y, width)
	for _, group in ipairs(MOD_GROUPS) do
		local lines = { }
		for _, modLine in ipairs(item[group[1]] or { }) do
			local text = modLineText(item, modLine)
			if text then
				table.insert(lines, { modLine = modLine, text = text })
			end
		end
		if #lines > 0 then
			ui.sectionLabel(x, y, group[2], group[3])
			y = y + 20
			for _, entry in ipairs(lines) do
				y = drawModLine(entry.modLine, entry.text, group[3], x, y, width, group[1] == "enchantModLines")
			end
			y = y + 8
		end
	end
	if item.corrupted then
		theme.text(x, y, fontSize.body, "UI BOLD", colors.bad, "Corrupted")
		y = y + 24
	end
	return y
end

local HEADER_ART = 64

-- The item's art framed in its rarity color, its name and base; a rule in the rarity color
-- under them. Returns the y below.
local function drawItemHeader(item, x, y, width)
	local rarity = RARITY_COLORS[item.rarity] or colors.text
	theme.rect(x, y, HEADER_ART, HEADER_ART, rarity, 9)
	drawIcon(nil, item, x + 2, y + 2, HEADER_ART - 4)
	local tx, textW = x + HEADER_ART + 14, width - HEADER_ART - 14
	local ty = y + 2 + ui.wrapped(tx, y + 2, fontSize.title, "UI BOLD", rarity, itemName(item):upper(), textW, 24)
	local info = (item.baseName or "") .. (item.itemLevel and ("  ·  item level " .. item.itemLevel) or "") .. ((item.quality or 0) > 0 and ("  ·  quality " .. item.quality .. "%") or "")
	ty = ty + 4 + ui.wrapped(tx, ty + 4, fontSize.body, "UI", colors.muted, info, textW, 18)
	local bottom = math.max(ty, y + HEADER_ART) + 12
	theme.rect(x, bottom, width, 2, rarity)
	return bottom + 16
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
		theme.text(x, y, fontSize.body, "UI", colors.muted, row[1])
		theme.text(x + width, y, fontSize.body, "UI BOLD", colors.text, row[2], "RIGHT_X")
		y = y + 21
	end
	local requires = requirementText(build, item)
	if requires then
		for _, line in ipairs(theme.wrap(fontSize.body, "UI", requires, width)) do
			theme.text(x, y, fontSize.body, "UI", colors.muted, line)
			y = y + 21
		end
	end
	return y + 10
end

local function drawSockets(item, x, y)
	if not item.sockets or #item.sockets == 0 then
		return y
	end
	local SOCKET_COLORS = { R = colors.socketR, G = colors.socketG, B = colors.socketB, W = colors.text, A = colors.faint }
	theme.text(x, y + 2, fontSize.body, "UI", colors.muted, "Sockets")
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

-- Cluster jewels add passives to allocate: the numbers come from trying them. Timeless and
-- other tree-changing jewels are measured on a rebuilt copy of the tree (jewel_preview.lua).
local function changesTree(item)
	return item.clusterJewel ~= nil
end

-- Your other items that fit a slot, each measured in it (one per frame): what it changes on the
-- build, and a score (damage and EHP ratios) to put the best first.
local function swapImpact(build, slot, item)
	-- One cache per slot: the details and the right-click menu can measure two slots at once.
	state.swaps = state.swaps or { }
	local cache = state.swaps[slot.slotName]
	if not cache or cache.revision ~= build.outputRevision then
		cache = { revision = build.outputRevision, values = { } }
		state.swaps[slot.slotName] = cache
	end
	if cache.values[item.id] ~= nil then
		return cache.values[item.id]
	end
	if state.swapMeasuredFrame == GetTime() then
		return nil
	end
	state.swapMeasuredFrame = GetTime()
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, jewelPreview.override(build, slot.slotName, item))
	if not ok or not output then
		cache.values[item.id] = false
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
	cache.values[item.id] = {
		parts = trial.compare(base, output),
		score = ratio(minions.totalDamage) + ratio("TotalEHP") - 2,
	}
	return cache.values[item.id]
end

-- Where else an item is equipped, to say "now in Ring 2".
local function equippedIn(itemsTab, itemId)
	for _, other in ipairs(itemsTab.orderedSlots or { }) do
		if other.selItemId == itemId and not other.slotName:find("Swap") then
			return other.nodeId and "a jewel socket" or other.label or other.slotName
		end
	end
end

local SWAP_ICON = 40

local function drawSwapRow(build, slot, item, x, y, width)
	local itemsTab = build.itemsTab
	drawIcon(slot, item, x, y, SWAP_ICON)
	x, width = x + SWAP_ICON + 10, width - SWAP_ICON - 10
	local equipW = ui.buttonWidth("Equip")
	local textW = width - equipW - 12
	local cy = y + ui.wrapped(x, y, fontSize.body, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, itemName(item), textW, 18)
	local where = equippedIn(itemsTab, item.id)
	cy = cy + ui.wrapped(x, cy, fontSize.small, "UI", colors.faint, (item.baseName or "") .. (where and ("  ·  now in " .. where) or ""), textW, 16)
	local impact = not changesTree(item) and swapImpact(build, slot, item)
	if changesTree(item) then
		cy = cy + ui.wrapped(x, cy, fontSize.body, "UI", colors.muted, "Changes passives in the tree: Equip to compare them.", textW, 17)
	elseif impact == nil then
		theme.text(x, cy, fontSize.body, "UI", colors.faint, "measuring...")
		cy = cy + 18
	elseif not impact or #impact.parts == 0 then
		theme.text(x, cy, fontSize.body, "UI", colors.faint, impact and "no change to your numbers" or "can't be measured here")
		cy = cy + 18
	else
		local cx = x
		for _, part in ipairs(impact.parts) do
			local w = theme.width(fontSize.body, "UI BOLD", part.label) + 12
			if cx + w > x + textW then
				cx, cy = x, cy + 18
			end
			theme.text(cx, cy, fontSize.body, "UI BOLD", part.good and colors.good or colors.bad, part.label)
			cx = cx + w
		end
		cy = cy + 18
	end
	-- Equip opens the side-by-side compare, which equips from there.
	local bx = x + width - equipW
	ui.drawButton(bx, y, equipW, 24, "Equip", { hovered = hovered(bx, y, equipW, 24) })
	addButton({ x = bx, y = y, w = equipW, h = 24 }, function() state.compare = { slotName = slot.slotName, item = item } end)
	return math.max(cy, y + SWAP_ICON) + 10
end

-- A jewel's kind: timeless and cluster jewels (by size) only swap with their own kind.
local function jewelKind(item)
	if not item or item.type ~= "Jewel" then
		return nil
	elseif item.jewelData and item.jewelData.conqueredBy then
		return "timeless"
	elseif item.clusterJewel then
		return "cluster " .. tostring(item.clusterJewel.size)
	end
	return "jewel"
end

-- Every item of yours that can go in the slot, best for the build first once measured. A
-- socket holding a jewel lists only jewels of that kind.
local function swapOptions(itemsTab, slot)
	local current = itemsTab.items[slot.selItemId]
	local kind = slot.nodeId and jewelKind(current)
	local options = { }
	for _, itemId in ipairs(slot.items) do
		local item = itemId ~= 0 and itemId ~= slot.selItemId and itemsTab.items[itemId]
		if item and (not kind or jewelKind(item) == kind) then
			table.insert(options, item)
		end
	end
	local cache = state.swaps and state.swaps[slot.slotName]
	local values = cache and cache.values or { }
	table.sort(options, function(a, b)
		local sa, sb = values[a.id] and values[a.id].score, values[b.id] and values[b.id].score
		if sa and sb and sa ~= sb then
			return sa > sb
		elseif (sa ~= nil) ~= (sb ~= nil) then
			return sa ~= nil
		end
		return itemName(a) < itemName(b)
	end)
	return options
end

local function drawSwaps(itemsTab, slot, x, y, width)
	local build = itemsTab.build
	local options = swapOptions(itemsTab, slot)
	if #options == 0 then
		local text = slot.selItemId == 0 and "None of your items fits here. Paste one with Ctrl+V, or create one." or "None of your other items fits here."
		return y + ui.wrapped(x, y, fontSize.body, "UI", colors.muted, text, width, 20) + 10
	end
	theme.text(x, y, fontSize.heading, "UI BOLD", colors.text, string.format("Your items that fit here (%d)", #options))
	y = y + 22
	y = y + ui.wrapped(x, y, fontSize.small, "UI", colors.faint, "What each one changes in this slot, best first.", width, 16) + 8
	for _, item in ipairs(options) do
		y = drawSwapRow(build, slot, item, x, y, width)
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
		{ "Edit", function() editItem(itemsTab, item) end },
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

-- A pasted item ------------------------------------------------------------------------------

-- The slots an item fits: gear slots, and jewel sockets you have allocated.
local function fittingSlots(build, item)
	local list = { }
	for _, slot in ipairs(build.itemsTab.orderedSlots or { }) do
		-- Gear slots the build shows (no hidden third ring), and allocated jewel sockets.
		local reachable = slot.nodeId and build.spec.allocNodes[slot.nodeId] or not slot.nodeId and isVisible(build.itemsTab, slot)
		if reachable and not slot.slotName:find("Swap") and build.itemsTab:IsItemValidForSlot(item, slot.slotName) then
			table.insert(list, slot)
		end
	end
	-- Sockets already holding the same kind of jewel come first: that's where it would go.
	local function sameKind(slot)
		local current = build.itemsTab.items[slot.selItemId]
		if not current then
			return false
		end
		return current.baseName == item.baseName or (current.title and current.title == item.title)
	end
	table.sort(list, function(a, b)
		local sa, sb = sameKind(a) and 1 or 0, sameKind(b) and 1 or 0
		if sa ~= sb then
			return sa > sb
		end
		return false
	end)
	return list
end

-- What the compared item changes in a slot, measured one slot per frame: { parts } or false.
local function slotImpact(build, cmp, slotName)
	if cmp.impactRevision ~= build.outputRevision then
		cmp.impacts, cmp.impactRevision = { }, build.outputRevision
	end
	if cmp.impacts[slotName] ~= nil then
		return cmp.impacts[slotName]
	end
	if cmp.measuredFrame == GetTime() then
		return nil
	end
	cmp.measuredFrame = GetTime()
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, jewelPreview.override(build, slotName, cmp.item))
	cmp.impacts[slotName] = ok and output and trial.compare(base, output) or false
	return cmp.impacts[slotName]
end

-- Ctrl+V: the item (from the game or the trade site) is read the way PoB reads a paste, then
-- compared side by side in the first slot it fits (the others one click away). An item no slot
-- takes is shown in the details instead, to add or edit.
function items.paste(itemsTab)
	local raw = Paste()
	if not raw then
		return
	end
	itemsTab:CreateDisplayItemFromRaw(raw, true)
	local item = itemsTab.displayItem
	itemsTab:SetDisplayItem(nil)
	-- Text that isn't an item is ignored, as PoB does.
	if not item then
		return
	end
	jewels.close()
	state.menu = nil
	local slots = fittingSlots(itemsTab.build, item)
	if #slots > 0 then
		state.pasted = nil
		state.compare = { slotName = slots[1].slotName, item = item, pasted = true }
	else
		state.pasted = { item = item }
		state.detailScroll = 0
	end
end

-- A fresh copy for each Try or Add: the pasted item stays as it was.
local function pastedCopy()
	return theme.newControl("Item", state.pasted.item:BuildRaw())
end

local function slotIn(list, slot)
	for _, other in ipairs(list) do
		if other == slot then
			return true
		end
	end
	return false
end

-- A tree socket is named after the closest notable (an allocated one when there is one).
local function socketName(build, nodeId)
	local socket = build.spec.nodes[nodeId]
	for radius = 1, 3 do
		local fallback
		for id in pairs(socket and socket.nodesInRadius and socket.nodesInRadius[radius] or { }) do
			-- The tree's own name: a jewel there may have conquered (renamed) the node.
			local node = build.spec.tree.nodes[id] or build.spec.nodes[id]
			if node and node.type == "Notable" then
				if build.spec.allocNodes[id] then
					return node.dn
				end
				fallback = fallback or node.dn
			end
		end
		if fallback then
			return fallback
		end
	end
end

local function slotLabel(build, slot)
	if slot.nodeId then
		local near = socketName(build, slot.nodeId)
		return near and ("Jewel socket near " .. near) or "Jewel socket"
	end
	return slot.label or slot.slotName
end

-- A pasted item no slot of the build takes (a jewel without an allocated socket, gear for
-- another class): keep it in your items or edit it.
local function drawPasted(build, width)
	local item, itemsTab = state.pasted.item, build.itemsTab
	local inner = width - PAD * 2
	local cx, cy = PAD, 20 - state.detailScroll
	theme.text(cx, cy, fontSize.body, "UI", colors.faint, "Pasted item (Ctrl+V)")
	cy = drawItemHeader(item, cx, cy + 24, inner)
	cy = cy + ui.wrapped(cx, cy, fontSize.body, "UI", colors.muted, "No slot of your build takes this item (a jewel needs an allocated socket).", inner, 18) + 12
	local bx = cx
	bx = bx + ui.button(clicks, bx, cy, "Close", false, function() state.pasted = nil end) + 8
	bx = bx + ui.button(clicks, bx, cy, "Add to your items", false, function()
		itemsTab:AddItem(pastedCopy(), true)
		itemsTab:PopulateSlots()
		state.pasted = nil
	end) + 8
	ui.button(clicks, bx, cy, "Edit / craft", false, function()
		itemsTab:SetDisplayItem(item)
		openEditor()
	end)
	cy = drawProperties(build, item, cx, cy + 56, inner) + 6
	return drawMods(item, cx, cy, inner)
end

-- All your items ------------------------------------------------------------------------------
-- Every item in the build as cards grouped by where it goes; click one for its details.

local CATEGORY_ORDER = { "Weapons", "Off-hands", "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring", "Belt", "Flask", "Charm", "Tincture", "Jewel" }
local OFF_HANDS = { Shield = true, Quiver = true, Focus = true }

local function itemCategory(item)
	if item.base and item.base.weapon then
		return "Weapons"
	elseif OFF_HANDS[item.type] then
		return "Off-hands"
	elseif item.type and item.type:find("Flask") then
		return "Flask"
	end
	return item.type or "Other"
end

local CATEGORY_RANK = { }
for index, name in ipairs(CATEGORY_ORDER) do
	CATEGORY_RANK[name] = index
end

local function itemCategories(itemsTab)
	local byName, list = { }, { }
	for _, itemId in ipairs(itemsTab.itemOrderList) do
		local item = itemsTab.items[itemId]
		if item then
			local name = itemCategory(item)
			if not byName[name] then
				byName[name] = { name = name, items = { } }
				table.insert(list, byName[name])
			end
			table.insert(byName[name].items, item)
		end
	end
	table.sort(list, function(a, b)
		local ra, rb = CATEGORY_RANK[a.name] or 99, CATEGORY_RANK[b.name] or 99
		if ra ~= rb then
			return ra < rb
		end
		return a.name < b.name
	end)
	return list
end

local function drawItemCard(itemsTab, item, x, y, w, h)
	local selected = state.pickedItem == item.id
	local isHovered = hovered(x, y, w, h)
	theme.box(x, y, w, h, selected and colors.tile or isHovered and colors.raised or colors.panel, selected and colors.accent or colors.line, 10)
	drawIcon(nil, item, x + 10, y + (h - ICON_SIZE) / 2, ICON_SIZE)
	local tx = x + 18 + ICON_SIZE
	local textW = w - (tx - x) - 12
	ui.fitted(tx, y + 13, fontSize.heading, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, itemName(item), textW, nil, true)
	local where = equippedIn(itemsTab, item.id)
	ui.fitted(tx, y + h - 28, fontSize.body, "UI", where and colors.good or colors.muted, where and ("Equipped: " .. where) or (item.baseName or ""), textW)
	if isHovered then
		state.hover = { item = item, x = x + clicks.dx, y = y + clicks.dy, w = w, h = h }
	end
	addButton({ x = x, y = y, w = w, h = h }, function()
		state.pickedItem, state.detailScroll = item.id, 0
	end)
end

local function drawAllItems(itemsTab, x, y, width, columns)
	local cardW = (width - GAP * (columns - 1)) / columns
	for _, category in ipairs(itemCategories(itemsTab)) do
		theme.text(x, y, fontSize.value, "UI BOLD", colors.text, string.format("%s (%d)", category.name, #category.items))
		y = y + 30
		for index, item in ipairs(category.items) do
			local column, row = (index - 1) % columns, math.floor((index - 1) / columns)
			drawItemCard(itemsTab, item, x + column * (cardW + GAP), y + row * (CARD_HEIGHT + GAP), cardW, CARD_HEIGHT)
		end
		y = y + math.ceil(#category.items / columns) * (CARD_HEIGHT + GAP) + 16
	end
	return y
end

local function drawAllItemsToolbar(x, y, width)
	local w = ui.button(clicks, x, y, "< Equipped items", false, function() state.allItems, state.scroll = false, 0 end)
	theme.text(x + w + 16, y + 8, fontSize.heading, "UI BOLD", colors.text, string.format("All your items (%d)", state.itemCount))
	local label = "PoB's item list"
	ui.button(clicks, x + width - ui.buttonWidth(label), y, label, false, openClassic)
	return y + 48
end

-- The first slot to compare an item in: one it fits that doesn't hold it already.
local function firstFreeSlot(build, item)
	local slots = fittingSlots(build, item)
	for _, slot in ipairs(slots) do
		if slot.selItemId ~= item.id then
			return slot
		end
	end
	return slots[1]
end

local function drawPickedItem(build, width)
	local itemsTab = build.itemsTab
	local item = itemsTab.items[state.pickedItem or -1]
	local inner = width - PAD * 2
	local cx, cy = PAD, 20 - state.detailScroll
	if not item then
		theme.text(cx, cy, fontSize.heading, "UI BOLD", colors.text, "Pick an item")
		theme.text(cx, cy + 28, fontSize.body, "UI", colors.muted, "Click a card to see the item and where it fits.")
		return cy + 60
	end
	local where = equippedIn(itemsTab, item.id)
	theme.text(cx, cy, fontSize.body, "UI", where and colors.good or colors.faint, where and ("Equipped: " .. where) or "Not equipped")
	cy = drawItemHeader(item, cx, cy + 24, inner)
	cy = drawProperties(build, item, cx, cy, inner) + 6
	cy = drawMods(item, cx, cy, inner)
	cy = drawSockets(item, cx, cy)
	local slot = firstFreeSlot(build, item)
	local bx = cx
	if slot then
		bx = bx + ui.button(clicks, bx, cy + 6, "Equip / compare", true, function()
			state.compare = { slotName = slot.slotName, item = item }
		end) + 8
	end
	bx = bx + ui.button(clicks, bx, cy + 6, "Edit", false, function() editItem(itemsTab, item) end) + 8
	ui.button(clicks, bx, cy + 6, "Copy", false, function() Copy(item:BuildRaw():gsub("\n", "\r\n")) end)
	cy = cy + 50
	if not slot then
		cy = cy + ui.wrapped(cx, cy, fontSize.body, "UI", colors.muted, "No slot of your build takes it (a jewel needs an allocated socket).", inner, 18)
	end
	return cy + 10
end

local function drawDetailContent(build, width)
	if state.pasted then
		return drawPasted(build, width)
	elseif state.allItems then
		return drawPickedItem(build, width)
	end
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[state.selected or ""]
	local inner = width - PAD * 2
	local cx, cy = PAD, 20 - state.detailScroll
	if not slot then
		theme.text(cx, cy, fontSize.heading, "UI BOLD", colors.text, "Pick a slot")
		theme.text(cx, cy + 28, fontSize.body, "UI", colors.muted, "Click a card to see the item and what it gives you.")
		return cy + 60
	end
	local item = itemsTab.items[slot.selItemId]
	theme.text(cx, cy, fontSize.body, "UI", colors.faint, slot.nodeId and "Jewel in your tree" or slot.label or slot.slotName)
	if not item then
		theme.text(cx, cy + 20, fontSize.title, "UI BOLD", colors.faint, "Empty")
		local reason = twoHandedReason(itemsTab, slot)
		if reason then
			theme.text(cx, cy + 50, fontSize.body, "UI", colors.muted, reason .. ", so nothing goes here.")
			cy = cy + 24
		end
		return drawSwaps(itemsTab, slot, cx, cy + 64, inner)
	end
	cy = drawItemHeader(item, cx, cy + 24, inner)
	cy = drawProperties(build, item, cx, cy, inner) + 6
	cy = drawMods(item, cx, cy, inner)
	if runes.applies(item) then
		cy = runes.draw(build, clicks, slot.slotName, item, cx, cy, inner)
	else
		cy = drawSockets(item, cx, cy)
	end
	cy = drawActions(build, slot, item, cx, cy + 6)
	return drawSwaps(itemsTab, slot, cx, cy + 8, inner)
end

local function drawDetail(build, x, y, width, height)
	theme.rect(x, y, width, height, colors.chrome)
	theme.rect(x, y, 1, height, colors.line)
	SetViewport(x, y, width, height)
	drawingIn(x, y, { x = x, y = y, w = width, h = height })
	local bottom = drawDetailContent(build, width)
	ui.drawOverlay(clicks)
	drawingIn(0, 0, nil)
	SetViewport()
	state.detailRect = { x = x, y = y, w = width, h = height }
	state.detailContent = bottom + state.detailScroll
end

-- Frame ------------------------------------------------------------------------------------

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, colors.chrome)
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local x = viewport.x + PAD
	toolbarButton(x, viewport.y + 6, "< Back to equipped items", false, function() state.classic = false end)
	theme.text(x + 220, viewport.y + 14, fontSize.body, "UI", colors.muted, "PoB's full item tools: paste or edit an item, browse uniques and rares, craft.")
end

local function drawEditorBar(build, viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, colors.chrome)
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local x = viewport.x + PAD
	local w = toolbarButton(x, viewport.y + 6, "< Back to equipped items", false, function()
		build.itemsTab:SetDisplayItem(nil)
		state.editor = false
	end)
	theme.text(x + w + 16, viewport.y + 14, fontSize.body, "UI", colors.muted, "Ctrl+V pastes over it, Edit... changes its text. Add to build (or Save) keeps it; then equip it from its slot.")
end

local function countItems(itemsTab)
	local count = 0
	for _ in pairs(itemsTab.items) do
		count = count + 1
	end
	return count
end

-- Side by side ---------------------------------------------------------------------------------
-- The slot's item and another one in full (PoB's own tooltips: properties, mods, and what
-- removing or equipping each changes, stat by stat), with the mods lost and gained between.

local compareClicks = ui.clicks()
local MOD_FIELDS = { "enchantModLines", "scourgeModLines", "implicitModLines", "explicitModLines", "crucibleModLines" }

-- Mod lines as text, only those of the item's chosen variant.
local function modTexts(item)
	local list = { }
	for _, field in ipairs(MOD_FIELDS) do
		for _, modLine in ipairs(item and item[field] or { }) do
			local text = modLineText(item, modLine)
			if text then
				table.insert(list, text)
			end
		end
	end
	return list
end

-- Lines in `from` that `to` doesn't have (each line counted as many times as it appears).
local function missing(from, to)
	local left = { }
	for _, line in ipairs(to) do
		left[line] = (left[line] or 0) + 1
	end
	local list = { }
	for _, line in ipairs(from) do
		if (left[line] or 0) > 0 then
			left[line] = left[line] - 1
		else
			table.insert(list, line)
		end
	end
	return list
end

local function compareItems(build, cmp)
	if cmp.revision == build.outputRevision then
		return
	end
	cmp.revision = build.outputRevision
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local override = jewelPreview.override(build, cmp.slotName, cmp.item)
	local ok, output = pcall(calcFunc, override)
	cmp.parts = ok and output and trial.compare(base, output) or { }
	-- A tree-changing jewel: what each allocated passive becomes, instead of its seed line.
	cmp.passives = override.spec and jewelPreview.changedPassives(build, override.spec) or nil
	cmp.tipWidth = nil
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[cmp.slotName]
	local current = slot and itemsTab.items[slot.selItemId]
	local mine, theirs = modTexts(current), modTexts(cmp.item)
	cmp.lost, cmp.gained = missing(mine, theirs), missing(theirs, mine)
end

-- Puts the compared item in the slot for good (a pasted one is added to your items first).
local function equipCompared(build, cmp)
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[cmp.slotName]
	local item = cmp.item
	if cmp.pasted then
		item = theme.newControl("Item", item:BuildRaw())
		itemsTab:AddItem(item, true)
		state.pasted = nil
	end
	equip(itemsTab, slot, item.id)
	if slot.nodeId then
		build.spec:BuildAllDependsAndPaths()
	end
	state.compare = nil
end

-- PoB's tooltips for both items, laid out to `width` (their lines wrap to the column), made
-- again when the column changes (the window was resized) or the build was recalculated.
local function compareTooltips(build, cmp, width)
	if cmp.tipWidth == width then
		return
	end
	cmp.tipWidth = width
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[cmp.slotName]
	local current = slot and itemsTab.items[slot.selItemId]
	cmp.currentTip = theme.newControl("Tooltip")
	cmp.otherTip = theme.newControl("Tooltip")
	if current then
		itemsTab:AddItemTooltip(cmp.currentTip, current, slot, nil, width)
	end
	itemsTab:AddItemTooltip(cmp.otherTip, cmp.item, slot, nil, width)
end

-- Middle column content, centred on cx.
local function drawLineList(title, lines, color, cx, y, width)
	theme.text(cx, y, fontSize.heading, "UI BOLD", colors.text, title, "CENTER_X")
	y = y + 24
	if #lines == 0 then
		theme.text(cx, y, fontSize.body, "UI", colors.faint, "nothing", "CENTER_X")
		return y + 26
	end
	for _, line in ipairs(lines) do
		y = y + ui.wrapped(cx, y, fontSize.body, "UI", color, line, width, 17, "CENTER_X") + 4
	end
	return y + 14
end

-- Each allocated passive the swap changes: its tree name, what it is now, what it becomes;
-- centred on cx.
local function drawPassiveChanges(passives, cx, y, width)
	theme.text(cx, y, fontSize.heading, "UI BOLD", colors.text, string.format("Your passives that change (%d)", #passives), "CENTER_X")
	y = y + 26
	if #passives == 0 then
		return y + ui.wrapped(cx, y, fontSize.body, "UI", colors.faint, "None of your allocated passives changes.", width, 17, "CENTER_X")
	end
	local function block(label, node, color, by)
		local text = label .. ": " .. node.name .. (#node.stats > 0 and (": " .. table.concat(node.stats, " / ")) or "")
		return by + ui.wrapped(cx, by, fontSize.body, "UI", color, text, width, 17, "CENTER_X")
	end
	for _, passive in ipairs(passives) do
		theme.text(cx, y, fontSize.body, "UI BOLD", colors.text, (passive.kind == "Keystone" and "Keystone: " or "") .. passive.original, "CENTER_X")
		y = y + 20
		y = block("Now", passive.now, colors.bad, y)
		y = block("Instead", passive.instead, colors.good, y) + 14
	end
	return y
end

-- Slots the compared item can go in: where it fits, less those already holding it.
local function compareSlots(build, cmp)
	local itemsTab = build.itemsTab
	local list = { }
	for _, slot in ipairs(fittingSlots(build, cmp.item)) do
		if slot.slotName == cmp.slotName or slot.selItemId ~= cmp.item.id then
			table.insert(list, slot)
		end
	end
	local current = itemsTab.slots[cmp.slotName]
	if current and not slotIn(list, current) then
		table.insert(list, 1, current)
	end
	return list
end

local function impactSummary(build, cmp, slotName)
	if changesTree(cmp.item) then
		return nil
	end
	local impact = slotImpact(build, cmp, slotName)
	if impact == nil then
		return "measuring...", colors.faint
	elseif not impact then
		return "can't be measured", colors.faint
	elseif #impact == 0 then
		return "no change", colors.faint
	end
	return impact[1].label, impact[1].good and colors.good or colors.bad
end

-- One tab per slot the item fits, with the first thing it changes there; click to compare in it.
local function drawSlotTabs(build, cmp, x, y, width)
	cmp.slots = cmp.slots or compareSlots(build, cmp)
	if #cmp.slots < 2 then
		return y
	end
	local label = "Put it in"
	theme.text(x, y + 14, fontSize.body, "UI", colors.muted, label)
	local left = x + theme.width(fontSize.body, "UI", label) + 14
	local tx, ty = left, y
	local h = changesTree(cmp.item) and 32 or 48
	for _, slot in ipairs(cmp.slots) do
		local name = slotLabel(build, slot)
		local summary, summaryColor = impactSummary(build, cmp, slot.slotName)
		local w = math.max(theme.width(fontSize.body, "UI BOLD", name), summary and theme.width(fontSize.small, "UI BOLD", summary) or 0) + 24
		if tx > left and tx + w > x + width then
			tx, ty = left, ty + h + 8
		end
		local selected = slot.slotName == cmp.slotName
		local isHovered = compareClicks:hovered(tx, ty, w, h)
		theme.box(tx, ty, w, h, selected and colors.accentFill or isHovered and colors.raised or colors.tile, selected and colors.accent or colors.control, theme.radius.control)
		theme.text(tx + 12, ty + 7, fontSize.body, "UI BOLD", selected and colors.accentText or colors.text, name)
		if summary then
			theme.text(tx + 12, ty + 27, fontSize.small, "UI BOLD", summaryColor, summary)
		end
		compareClicks:add({ x = tx, y = ty, w = w, h = h }, function()
			if not selected then
				cmp.slotName, cmp.revision, cmp.tipWidth, cmp.scroll = slot.slotName, nil, nil, 0
			end
		end)
		tx = tx + w + 8
	end
	return ty + h + 14
end

local function drawCompare(build, screenW, screenH)
	local cmp = state.compare
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[cmp.slotName]
	if not slot then
		state.compare = nil
		return
	end
	compareItems(build, cmp)
	compareClicks:reset()
	SetViewport()
	SetDrawLayer(60, 0)
	theme.fill(colors.scrim, 0.85)
	DrawImage(nil, 0, 0, screenW, screenH)
	local x, y, w, h = 24, 24, screenW - 48, screenH - 48
	SetDrawLayer(60, 1)
	theme.box(x, y, w, h, colors.panel, colors.control, theme.radius.dialog)
	SetDrawLayer(60, 2)
	local current = itemsTab.items[slot.selItemId]
	theme.text(x + 24, y + 16, fontSize.title, "UI BOLD", colors.text, "Compare in " .. slotLabel(build, slot))
	-- Buttons, right to left.
	local bx = x + w - 24
	for _, button in ipairs({
		{ "Close", false, function() state.compare = nil end },
		{ "Try", false, function()
			local item = cmp.pasted and theme.newControl("Item", cmp.item:BuildRaw()) or cmp.item
			if cmp.pasted then
				trial.equip(build, cmp.slotName, item, itemName(item) .. " in " .. slotLabel(build, slot))
			else
				trial.equipExisting(build, cmp.slotName, item.id, itemName(item) .. " in " .. slotLabel(build, slot))
			end
			state.compare = nil
		end },
		{ cmp.pasted and "Add and equip" or "Equip", true, function() equipCompared(build, cmp) end },
	}) do
		bx = bx - ui.buttonWidth(button[1])
		ui.button(compareClicks, bx, y + 12, button[1], button[2], button[3])
		bx = bx - 8
	end
	local cx, cy = x + 24, drawSlotTabs(build, cmp, x + 24, y + 58, w - 48)
	-- What the swap does to the build.
	if #cmp.parts == 0 then
		theme.text(cx, cy, fontSize.body, "UI", colors.muted, "No change to your main numbers.")
	end
	for _, part in ipairs(cmp.parts) do
		local partW = theme.width(fontSize.body, "UI BOLD", part.label) + 16
		if cx + partW > x + w - 24 then
			cx, cy = x + 24, cy + 20
		end
		theme.text(cx, cy, fontSize.body, "UI BOLD", part.good and colors.good or colors.bad, part.label)
		cx = cx + partW
	end
	local top = cy + 34
	-- Tooltips wrap to a third of the window; both sides take the wider one's width, and the
	-- three columns sit centred in the window. Taller content scrolls (mouse wheel) inside it.
	local gap = 24
	local colW = math.floor((w - 48 - gap * 2) / 3)
	compareTooltips(build, cmp, colW)
	local rightW, rightH = cmp.otherTip:GetSize()
	local leftW, leftH = 0, 0
	if current then
		leftW, leftH = cmp.currentTip:GetSize()
	end
	local tipW = math.min(colW, math.max(leftW, rightW))
	local leftX = x + math.floor((w - tipW * 2 - colW - gap * 2) / 2)
	local midX = leftX + tipW + gap
	local rightX = midX + colW + gap
	theme.text(leftX + tipW / 2, top, fontSize.body, "UI", colors.faint, "Now in the slot", "CENTER_X")
	theme.text(midX + colW / 2, top, fontSize.body, "UI", colors.faint, "Between the two", "CENTER_X")
	theme.text(rightX + tipW / 2, top, fontSize.body, "UI", colors.faint, "Instead", "CENTER_X")
	top = top + 22
	local area = { x = x + 1, y = top, w = w - 2, h = y + h - 16 - top }
	cmp.area = area
	local scroll = cmp.scroll or 0
	SetViewport(area.x, area.y, area.w, area.h)
	local ox, oy = -area.x, -scroll
	local midBottom
	if cmp.passives then
		midBottom = drawPassiveChanges(cmp.passives, midX + colW / 2 + ox, oy, colW)
	else
		local my = drawLineList("You lose", cmp.lost, colors.bad, midX + colW / 2 + ox, oy, colW)
		midBottom = drawLineList("You gain", cmp.gained, colors.good, midX + colW / 2 + ox, my, colW)
	end
	SetDrawLayer(60, 3)
	-- A very tall viewport keeps PoB from splitting a tooltip into side columns.
	local tall = { x = 0, y = oy, width = area.w, height = 100000 }
	-- Each tooltip centred in its column (a short item's tooltip is narrower than the other).
	if current then
		cmp.currentTip:Draw(leftX + ox + math.max(0, (tipW - leftW) / 2), oy, nil, nil, tall)
	else
		theme.text(leftX + ox + tipW / 2, oy, fontSize.body, "UI", colors.muted, "The slot is empty.", "CENTER_X")
	end
	cmp.otherTip:Draw(rightX + ox + math.max(0, (tipW - rightW) / 2), oy, nil, nil, tall)
	SetViewport()
	cmp.contentH = math.max(leftH, rightH, midBottom - oy) + 16
	SetDrawLayer(0, 0)
end

-- PoB's full item tooltip (properties, requirements, mods, what equipping it changes) on hover.
-- A rune or soul core in a slot of the doll: its name, art and what it gives on that item.
local function drawRuneTooltip(build)
	local hover = state.runeHover
	local width = 320
	local lines = hover.name and runes.lines(build, hover.item, hover.name) or { "An empty socket: pick a rune in the item's details." }
	local height = 52
	for _, line in ipairs(lines) do
		height = height + ui.wrappedHeight(fontSize.body, "UI", line, width - 24, 17)
	end
	local x = math.min(hover.x + hover.size + 8, main.screenW - width - 8)
	local y = math.min(hover.y, main.screenH - height - 8)
	SetDrawLayer(5, 100)
	theme.box(x, y, width, height, colors.panel, colors.accent, theme.radius.tile)
	local image = hover.name and art.rune(hover.name)
	if image then
		art.draw(image, x + 10, y + 10, 28, 28)
	end
	theme.text(x + 46, y + 16, fontSize.heading, "UI BOLD", colors.text, hover.name or "Empty socket")
	local ly = y + 46
	for _, line in ipairs(lines) do
		ly = ly + ui.wrapped(x + 12, ly, fontSize.body, "UI", colors.muted, line, width - 24, 17)
	end
	SetDrawLayer(1, 1)
end

local function drawHoverTooltip(build)
	if state.runeHover and not state.setMenuOpen and not state.menu then
		return drawRuneTooltip(build)
	end
	local hover = state.hover
	if not hover or state.setMenuOpen or state.menu then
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

-- Right-click on a slot ------------------------------------------------------------------------
-- Trade, edit, and your other items that fit (best first): one opens the side-by-side compare,
-- where it can be equipped or tried.

local MENU_WIDTH = 340
local MENU_ROW = 30
local MENU_ITEM_ROW = 46
local MENU_MAX_ITEMS = 8

local function menuActions(build, slot, item)
	local actions = {
		{ "Find on trade", function()
			if item then
				findBetter(build, slot, item)
			else
				state.actions.findOnTrade(slot.slotName)
			end
		end },
	}
	if item then
		table.insert(actions, { "Edit", function() editItem(build.itemsTab, item) end })
	end
	return actions
end

-- A highlighted row that closes the menu and runs onClick.
local function menuRow(x, y, h, onClick)
	if hovered(x, y, MENU_WIDTH - 8, h) then
		theme.rect(x, y, MENU_WIDTH - 8, h, colors.raised, 6)
	end
	addButton({ x = x, y = y, w = MENU_WIDTH - 8, h = h }, function()
		state.menu = nil
		onClick()
	end)
end

local function menuOptionRow(build, slot, item, x, y)
	menuRow(x, y, MENU_ITEM_ROW - 4, function() state.compare = { slotName = slot.slotName, item = item } end)
	drawIcon(slot, item, x + 6, y + 4, 34)
	local tx, textW = x + 48, MENU_WIDTH - 68
	ui.fitted(tx, y + 5, fontSize.body, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, itemName(item), textW)
	local impact = not changesTree(item) and swapImpact(build, slot, item)
	local text, color = item.baseName or "", colors.faint
	if impact and #impact.parts > 0 then
		text, color = impact.parts[1].label, impact.parts[1].good and colors.good or colors.bad
	elseif impact == nil and not changesTree(item) then
		text = "measuring..."
	end
	ui.fitted(tx, y + 23, fontSize.small, "UI BOLD", color, text, textW)
end

local function menuHeight(actionCount, shown, more)
	return 40 + actionCount * MENU_ROW + 40 + math.max(shown * MENU_ITEM_ROW, 24) + (more > 0 and MENU_ROW or 0) + 8
end

local function drawSlotMenu(build)
	local itemsTab = build.itemsTab
	local slot = state.menu and itemsTab.slots[state.menu.slotName]
	if not slot then
		state.menu = nil
		return
	end
	local item = itemsTab.items[slot.selItemId]
	local actions = menuActions(build, slot, item)
	local options = swapOptions(itemsTab, slot)
	local shown = math.min(#options, MENU_MAX_ITEMS)
	local more = #options - shown
	local height = menuHeight(#actions, shown, more)
	local x = math.min(state.menu.x, main.screenW - MENU_WIDTH - 8)
	local y = math.max(8, math.min(state.menu.y, main.screenH - height - 8))
	SetDrawLayer(5, 50)
	-- A click anywhere else only closes the menu.
	addButton({ x = 0, y = 0, w = main.screenW, h = main.screenH }, function() state.menu = nil end)
	theme.box(x, y, MENU_WIDTH, height, colors.panel, colors.control, theme.radius.tile)
	addButton({ x = x, y = y, w = MENU_WIDTH, h = height }, function() end)
	local name = item and itemName(item) or ("Empty " .. slotLabel(build, slot))
	ui.fitted(x + 14, y + 12, fontSize.body, "UI BOLD", item and (RARITY_COLORS[item.rarity] or colors.text) or colors.faint, name, MENU_WIDTH - 28)
	local ry = y + 40
	for _, action in ipairs(actions) do
		menuRow(x + 4, ry, MENU_ROW, action[2])
		theme.text(x + 14, ry + 6, fontSize.body, "UI", colors.text, action[1])
		ry = ry + MENU_ROW
	end
	theme.rect(x + 1, ry + 8, MENU_WIDTH - 2, 1, colors.divider)
	ui.sectionLabel(x + 14, ry + 18, "Swap or compare with")
	ry = ry + 40
	if shown == 0 then
		theme.text(x + 14, ry + 2, fontSize.body, "UI", colors.faint, "None of your other items fits here.")
	end
	for index = 1, shown do
		menuOptionRow(build, slot, options[index], x + 4, ry)
		ry = ry + MENU_ITEM_ROW
	end
	if more > 0 then
		menuRow(x + 4, ry, MENU_ROW, function()
			state.selected, state.detailScroll = slot.slotName, 0
		end)
		theme.text(x + 14, ry + 6, fontSize.body, "UI", colors.link, string.format("%d more in the details", more))
	end
	SetDrawLayer(1, 1)
end

function items.draw(build, viewport, gearImpact)
	if state.build ~= build then
		return
	end
	-- Arriving from "where this number comes from": show that slot's card and details.
	local focused = focus.get("item")
	if focused and focus.first("item-select") then
		state.selected, state.detailScroll, state.classic, state.allItems = focused, 0, false, false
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
	if editing() then
		-- The reskin's ground under PoB's editor, then the bar that leads back.
		SetDrawLayer(0, -50)
		theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
		SetDrawLayer(1, 0)
		drawEditorBar(build, viewport)
		SetDrawLayer(5, 0)
		return
	end
	local itemsTab = build.itemsTab
	state.itemCount = countItems(itemsTab)
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	local mainW = viewport.width - DETAIL_WIDTH
	local groups = slotGroups(itemsTab)
	local jewelList = jewelSlots(build)
	state.selected = state.selected or (groups.gear[1] and groups.gear[1].slotName)
	-- Measured a few per frame, gear first.
	local names = { }
	for _, list in ipairs({ groups.gear, groups.flasks, groups.charms, groups.other, jewelList }) do
		for _, slot in ipairs(list) do
			table.insert(names, slot.slotName)
		end
	end
	local impacts = gearImpact(build, names)
	local gearNames = { }
	for _, slot in ipairs(groups.gear) do
		table.insert(gearNames, slot.slotName)
	end
	state.weakest = items.weakestSlot(impacts, gearNames)
	local x = viewport.x + PAD
	local width = mainW - PAD * 2
	SetDrawLayer(1, 1)
	local y
	if state.allItems then
		y = drawAllItemsToolbar(x, viewport.y + 16, width)
	else
		y = drawToolbar(itemsTab, x, viewport.y + 16, width)
	end
	local listTop = y
	local listRect = { x = viewport.x, y = listTop, w = mainW, h = viewport.y + viewport.height - listTop }
	SetViewport(listRect.x, listRect.y, listRect.w, listRect.h)
	drawingIn(listRect.x, listRect.y, listRect)
	state.hover, state.runeHover, state.underCursor = nil, nil, nil
	local columns = width >= 1000 and 4 or width >= 700 and 3 or 2
	local ly = 4 - state.scroll
	if state.allItems then
		ly = drawAllItems(itemsTab, PAD, ly, width, columns)
	else
		ly = drawAttributes(build, PAD, ly, width)
		local leftover
		ly, leftover = drawDoll(itemsTab, groups, PAD, ly, width, impacts)
		ly = drawCardGrid(itemsTab, "More gear", leftover, PAD, ly, width, columns, CARD_HEIGHT, impacts)
		ly = drawCardGrid(itemsTab, "Other slots", groups.other, PAD, ly, width, columns, SMALL_CARD_HEIGHT, impacts)
		ly = drawJewels(build, PAD, ly, width, impacts)
	end
	drawingIn(0, 0, nil)
	SetViewport()
	state.listRect = listRect
	state.listContent = ly + state.scroll
	drawDetail(build, viewport.x + mainW, viewport.y, DETAIL_WIDTH, viewport.height)
	drawItemSetMenu(itemsTab, x, viewport.y + 52)
	drawHoverTooltip(build)
	if state.menu then
		drawSlotMenu(build)
	end
	if state.compare then
		drawCompare(build, main.screenW, main.screenH)
	end
	SetDrawLayer(5, 0)
end

function items.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	-- The side-by-side view is modal: its buttons, Escape, and nothing else.
	if state.compare then
		for id, event in ipairs(inputEvents) do
			if event.type == "KeyDown" then
				if event.key == "LEFTBUTTON" then
					compareClicks:click()
				elseif event.key == "ESCAPE" then
					state.compare = nil
				elseif (event.key == "WHEELUP" or event.key == "WHEELDOWN") and state.compare.area then
					local cmp = state.compare
					local maxScroll = math.max(0, (cmp.contentH or 0) - cmp.area.h)
					cmp.scroll = math.max(0, math.min((cmp.scroll or 0) + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
				end
				inputEvents[id] = nil
			end
		end
		return
	end
	-- PoB's editor takes its own input (Ctrl+V included); only the reskin's bar is checked here.
	if editing() then
		for id, event in ipairs(inputEvents) do
			if event.type == "KeyDown" and event.key == "LEFTBUTTON" and clicks:click() then
				inputEvents[id] = nil
			end
		end
		return
	end
	-- Ctrl+V works on the jewel screen too: a pasted jewel is shown like any pasted item.
	for id, event in ipairs(inputEvents) do
		if not state.classic and event.type == "KeyDown" and event.key == "v" and IsKeyDown("CTRL") then
			items.paste(build.itemsTab)
			inputEvents[id] = nil
		end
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
		elseif event.type == "KeyDown" and event.key == "RIGHTBUTTON" and not state.classic then
			local slot = state.underCursor
			state.menu = slot and { slotName = slot.slotName, x = cursorX, y = cursorY } or nil
			inputEvents[id] = nil
		elseif event.type == "KeyDown" and event.key == "ESCAPE" and state.menu then
			state.menu = nil
			inputEvents[id] = nil
		elseif state.menu and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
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
function items.debugCompare(slotName, item)
	state.compare = { slotName = slotName, item = item }
end

function items.debugMenu(slotName, x, y)
	state.menu = { slotName = slotName, x = x, y = y }
end

function items.debugAllItems(pickFirst)
	state.allItems = true
	state.pickedItem = pickFirst and state.build.itemsTab.itemOrderList[1] or nil
end

function items.debugEdit()
	openEditor()
end

function items.debugDetailScroll(scroll)
	state.detailScroll = scroll
end

function items.debugSelect(slotName, classic, scroll)
	state.selected = slotName
	state.classic = classic or false
	state.scroll = scroll or 0
end

return items
