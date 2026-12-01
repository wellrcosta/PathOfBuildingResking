-- The Items tab: equipped gear as cards (what each item is worth to the build), the selected
-- item's details with what you lose without it, and quick swaps with your other items.
-- PoB's full item tools (paste, craft, unique and rare lists, the item editor) are one click
-- away: they open PoB's own Items screen, with a bar to come back.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local jewels = require("reskin.jewels")
local colors = theme.colors

local items = { }

local PAD = 20
local DETAIL_WIDTH = 400
local CARD_HEIGHT = 96
local SMALL_CARD_HEIGHT = 64
local GAP = 12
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

local state = { }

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

local function drawCard(itemsTab, slot, x, y, w, h, impacts)
	local item = itemsTab.items[slot.selItemId]
	local selected = state.selected == slot.slotName
	local fill = selected and colors.tile or hovered(x, y, w, h) and "1A2443" or colors.panel
	theme.box(x, y, w, h, fill, selected and colors.accent or colors.line, 10)
	theme.text(x + 14, y + 10, 12, "UI", colors.faint, slot.label or slot.slotName)
	if not item then
		theme.text(x + 14, y + 30, 14, "UI", colors.faint, "Empty")
	else
		theme.text(x + 14, y + 28, 15, "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, fit(15, "UI BOLD", itemName(item), w - 28))
		local base = item.baseName or ""
		local abyss = abyssalJewels(itemsTab, slot)
		if #abyss > 0 then
			base = base .. " · abyss: " .. table.concat(abyss, ", ")
		end
		if h > SMALL_CARD_HEIGHT then
			theme.text(x + 14, y + 48, 13, "UI", colors.muted, fit(13, "UI", base, w - 28))
		end
		local loss, lossColor = lossText(impacts[slot.slotName])
		if loss and h > SMALL_CARD_HEIGHT then
			theme.text(x + 14, y + h - 26, 14, "UI BOLD", lossColor, loss)
		end
	end
	addButton({ x = x, y = y, w = w, h = h }, function()
		state.selected = slot.slotName
		state.detailScroll = 0
	end)
end

local function drawCardGrid(itemsTab, title, slots, x, y, width, columns, height, impacts)
	if #slots == 0 then
		return y
	end
	theme.text(x, y, 16, "UI BOLD", colors.text, title)
	y = y + 30
	local cardW = (width - GAP * (columns - 1)) / columns
	for index, slot in ipairs(slots) do
		local column = (index - 1) % columns
		local row = math.floor((index - 1) / columns)
		drawCard(itemsTab, slot, x + column * (cardW + GAP), y + row * (height + GAP), cardW, height, impacts)
	end
	local rows = math.ceil(#slots / columns)
	return y + rows * (height + GAP) + 16
end

-- Tree jewels: a summary; their own search comes with the jewel finders.
local function drawJewels(itemsTab, x, y, width)
	local names = { }
	for _, slot in pairs(itemsTab.sockets) do
		local jewel = not slot.inactive and itemsTab.items[slot.selItemId]
		if jewel then
			table.insert(names, itemName(jewel))
		end
	end
	if #names == 0 then
		return y
	end
	table.sort(names)
	theme.box(x, y, width, 56, colors.panel, colors.line, 10)
	theme.text(x + 16, y + 10, 15, "UI BOLD", colors.text, "Jewels in your tree")
	local list = #names .. " jewels: " .. table.concat(names, ", ", 1, math.min(5, #names)) .. (#names > 5 and (" and " .. (#names - 5) .. " more") or "")
	local buttonW = ui.buttonWidth("Find jewels on trade")
	theme.text(x + 16, y + 32, 13, "UI", colors.muted, ui.fit(13, "UI", list, width - buttonW - 48))
	ui.button(clicks, x + width - buttonW - 12, y + 12, "Find jewels on trade", true, function()
		jewels.open(state.build)
	end)
	return y + 56 + 16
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

local function impactOf(build, slotName)
	local cached = state.impacts[slotName]
	if cached and cached.revision == build.outputRevision then
		return cached.lines
	end
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, { repSlotName = slotName })
	local lines = { }
	for _, stat in ipairs(ok and output and IMPACT_STATS or { }) do
		local key = stat[1]
		local before = theme.finite(base[key] or (stat.fallback and base[stat.fallback]))
		local after = theme.finite(output[key] or (stat.fallback and output[stat.fallback]))
		local change = after - before
		if math.abs(change) >= 0.5 then
			local text
			if stat[3] == "relative" then
				text = before > 0 and string.format("%+d%%", math.floor(change / before * 100 + (change > 0 and 0.5 or -0.5))) or theme.number(change)
			elseif stat[3] == "points" then
				text = string.format("%+d%%", math.floor(change + 0.5))
			else
				text = string.format("%+d", math.floor(change + 0.5))
			end
			table.insert(lines, { label = stat[2], text = text, bad = change < 0 })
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

local function drawActions(build, slot, item, x, y)
	local cx = x
	local itemsTab = build.itemsTab
	local actions = {
		{ "Find a better one on trade", function() state.actions.findOnTrade(slot.slotName) end, primary = true },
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
	theme.text(cx, cy, 13, "UI", colors.faint, slot.label or slot.slotName)
	if not item then
		theme.text(cx, cy + 20, 22, "UI BOLD", colors.faint, "Empty")
		return drawSwaps(itemsTab, slot, cx, cy + 64, inner)
	end
	theme.text(cx, cy + 18, 24, "UI DISPLAY", RARITY_COLORS[item.rarity] or colors.text, itemName(item))
	local info = (item.baseName or "") .. (item.itemLevel and ("  ·  item level " .. item.itemLevel) or "") .. ((item.quality or 0) > 0 and ("  ·  quality " .. item.quality .. "%") or "")
	theme.text(cx, cy + 50, 13, "UI", colors.muted, info)
	cy = cy + 80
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

function items.draw(build, viewport, gearImpact)
	if state.build ~= build then
		return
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
	state.selected = state.selected or (groups.gear[1] and groups.gear[1].slotName)
	local names = { }
	for _, slot in ipairs(groups.gear) do
		table.insert(names, slot.slotName)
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
	local columns = width >= 820 and 4 or 3
	local ly = 4 - state.scroll
	ly = drawCardGrid(itemsTab, "Equipped", groups.gear, PAD, ly, width, columns, CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Flasks", groups.flasks, PAD, ly, width, 5, SMALL_CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Charms", groups.charms, PAD, ly, width, 5, SMALL_CARD_HEIGHT, impacts)
	ly = drawCardGrid(itemsTab, "Other slots", groups.other, PAD, ly, width, 4, SMALL_CARD_HEIGHT, impacts)
	ly = drawJewels(itemsTab, PAD, ly, width)
	drawingIn(0, 0, nil)
	SetViewport()
	state.listRect = listRect
	state.listContent = ly + state.scroll
	drawDetail(build, viewport.x + mainW, viewport.y, DETAIL_WIDTH, viewport.height)
	drawItemSetMenu(itemsTab, x, viewport.y + 52)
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
function items.debugSelect(slotName, classic)
	state.selected = slotName
	state.classic = classic or false
end

return items
