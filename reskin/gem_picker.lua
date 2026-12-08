-- PoE2 gem picker, laid out like the game's: categories on the left, the gems of one category
-- in rows by tier (I, III, V...) on the right. A skill gem starts a new group; a support goes
-- into the selected group.
-- ponytail: categories come from 0.5 data (weapon requirement, then minion, then spell element);
-- redo them with the game's 1.0 categories (Occult, Elemental, Primal...) when PoB ships 1.0 data.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local art = require("reskin.art")
local colors = theme.colors
local fontSize = theme.fontSize

local picker = { }

local NAV_WIDTH = 190
local PAD = 20
local TILE_W = 150
local TILE_H = 86
local GAP = 8
local ROW_LABEL = 44
local SCROLL_STEP = 60
local SUPPORTS = "Supports"
local ALL = "All skill gems"

-- First word of the weapon requirement -> category.
local WEAPONS = {
	{ "Bow", "Bow" }, { "Crossbow", "Crossbow" }, { "Spear", "Spear" }, { "Quarterstaff", "Quarterstaff" },
	{ "Mace", "Mace" }, { "Talisman", "Talisman" }, { "Shield", "Shield" }, { "Unarmed", "Unarmed" },
	{ "Any", "Any weapon" },
}
local ELEMENTS = { { "fire", "Fire spells" }, { "cold", "Cold spells" }, { "lightning", "Lightning spells" }, { "chaos", "Chaos spells" }, { "physical", "Physical spells" } }
local ORDER = { "Bow", "Crossbow", "Spear", "Quarterstaff", "Mace", "Talisman", "Shield", "Unarmed", "Any weapon",
	"Minions", "Fire spells", "Cold spells", "Lightning spells", "Chaos spells", "Physical spells", "Other", SUPPORTS, ALL }
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII", "XIII", "XIV", "XV" }

local open -- { build, onPick, category, scroll, content, rect }
local clicks = ui.clicks()
local catalog -- category -> tier -> { gem }, built once per game data

-- "Spear, Bow" is a spear skill: the weapon named first wins; any shield skill is a shield's.
local function weaponCategory(weapons)
	if weapons:find("Shield", 1, true) then
		return "Shield"
	end
	local best, bestAt
	for _, rule in ipairs(WEAPONS) do
		local at = weapons:find(rule[1], 1, true)
		if at and (not bestAt or at < bestAt) then
			best, bestAt = rule[2], at
		end
	end
	return best
end

local function categoryOf(gem)
	local weapon = gem.weaponRequirements and weaponCategory(gem.weaponRequirements)
	if weapon then
		return weapon
	end
	local tags = gem.tags or { }
	if tags.minion then
		return "Minions"
	end
	if tags.spell then
		for _, rule in ipairs(ELEMENTS) do
			if tags[rule[1]] then
				return rule[2]
			end
		end
	end
	return "Other"
end

local function add(byCategory, category, tier, gem)
	byCategory[category] = byCategory[category] or { }
	byCategory[category][tier] = byCategory[category][tier] or { }
	table.insert(byCategory[category][tier], gem)
end

-- Gems you can pick: skill gems with a tier (tier 0 ones come from items), supports by tier
-- (tier 0: lineage supports). Hidden gems and Vaal variants are left out.
local function buildCatalog(data)
	local byCategory = { }
	for gemId, gem in pairs(data.gems) do
		local effect = gem.grantedEffect
		local tier = gem.Tier or 0
		local usable = effect and not effect.hidden and not gemId:find("Vaal")
		if usable and effect.support and (tier > 0 or effect.isLineage) then
			add(byCategory, SUPPORTS, tier, { id = gemId, data = gem })
		elseif usable and not effect.support and tier > 0 then
			add(byCategory, categoryOf(gem), tier, { id = gemId, data = gem })
			add(byCategory, ALL, tier, { id = gemId, data = gem })
		end
	end
	for _, tiers in pairs(byCategory) do
		for _, list in pairs(tiers) do
			table.sort(list, function(a, b) return a.data.name < b.data.name end)
		end
	end
	return byCategory
end

function picker.isOpen()
	return open ~= nil
end

-- `onPick(gemId, gemData)` runs when a gem is clicked; the picker then closes.
function picker.open(build, onPick, category)
	catalog = catalog or buildCatalog(build.data)
	open = { build = build, onPick = onPick, category = category or "Bow", scroll = 0, content = 0 }
	if not catalog[open.category] then
		open.category = ALL
	end
end

function picker.close()
	open = nil
end

-- Drawing ------------------------------------------------------------------------------------

local function attributeColor(gem)
	local str, dex, int = gem.reqStr or 0, gem.reqDex or 0, gem.reqInt or 0
	if str == 0 and dex == 0 and int == 0 then
		return colors.control
	end
	if str >= dex and str >= int then
		return colors.socketR
	end
	return dex >= int and colors.socketG or colors.socketB
end

local function drawNav(x, y, h)
	theme.rect(x, y, NAV_WIDTH, h, colors.chrome)
	local cy = y + 16
	for _, category in ipairs(ORDER) do
		if catalog[category] then
			local active = open.category == category
			local rect = { x = x + 8, y = cy, w = NAV_WIDTH - 16, h = 30 }
			if active or clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
				theme.rect(rect.x, rect.y, rect.w, rect.h, active and colors.tile or colors.raised, theme.radius.control)
			end
			if active then
				theme.rect(rect.x, rect.y + 6, 3, rect.h - 12, colors.accent, 1)
			end
			theme.text(rect.x + 14, cy + 7, fontSize.body, active and "UI BOLD" or "UI", active and colors.text or colors.muted, category)
			clicks:add(rect, function()
				open.category, open.scroll = category, 0
			end)
			cy = cy + 32
		end
	end
end

local function drawTile(entry, x, y)
	local gem = entry.data
	local hovered = clicks:hovered(x, y, TILE_W, TILE_H)
	theme.box(x, y, TILE_W, TILE_H, hovered and colors.raised or colors.tile, hovered and colors.accent or colors.line, theme.radius.tile)
	local icon = 38
	local ix = x + (TILE_W - icon) / 2
	theme.box(ix, y + 8, icon, icon, colors.well, attributeColor(gem), icon / 2)
	local image = art.gem(gem.name)
	if image then
		art.draw(image, ix + 4, y + 12, icon - 8, icon - 8)
	end
	theme.text(x + TILE_W / 2, y + 52, fontSize.small, "UI BOLD", colors.text, ui.fit(fontSize.small, "UI BOLD", gem.name, TILE_W - 12), "CENTER_X")
	local tags = gem.tagString or ""
	theme.text(x + TILE_W / 2, y + 68, fontSize.small, "UI", colors.faint, ui.fit(fontSize.small, "UI", tags, TILE_W - 12), "CENTER_X")
	clicks:add({ x = x, y = y, w = TILE_W, h = TILE_H }, function()
		local onPick = open.onPick
		picker.close()
		onPick(entry.id, gem)
	end)
end

local function sortedTiers(tiers)
	local list = { }
	for tier in pairs(tiers) do
		table.insert(list, tier)
	end
	table.sort(list)
	return list
end

local function drawGems(x, y, w, h)
	local area = { x = x, y = y, w = w, h = h }
	SetViewport(x, y, w, h)
	clicks:at(x, y, area)
	local cy = PAD - open.scroll
	local perRow = math.max(1, math.floor((w - PAD * 2 - ROW_LABEL + GAP) / (TILE_W + GAP)))
	local tiers = catalog[open.category]
	for _, tier in ipairs(sortedTiers(tiers)) do
		local label = tier == 0 and "L" or ROMAN[tier] or tostring(tier)
		theme.box(PAD, cy, 34, 22, colors.accentFill, colors.accentBorder, theme.radius.control)
		theme.text(PAD + 17, cy + 4, fontSize.small, "UI BOLD", colors.accentText, label, "CENTER_X")
		local gems = tiers[tier]
		for index, entry in ipairs(gems) do
			local column = (index - 1) % perRow
			local row = math.floor((index - 1) / perRow)
			drawTile(entry, PAD + ROW_LABEL + column * (TILE_W + GAP), cy + row * (TILE_H + GAP))
		end
		cy = cy + math.ceil(#gems / perRow) * (TILE_H + GAP) + 12
		theme.rect(PAD, cy - 7, w - PAD * 2, 1, colors.line)
	end
	clicks:at(0, 0, nil)
	SetViewport()
	open.content, open.gemsRect = cy + open.scroll, area
end

function picker.draw(viewport)
	if not open then
		return
	end
	clicks:reset()
	SetDrawLayer(40, 0)
	local x, y, w, h = viewport.x, viewport.y, viewport.width, viewport.height
	theme.rect(x, y, w, h, colors.ground)
	theme.rect(x, y, w, 52, colors.chrome)
	theme.rect(x, y + 51, w, 1, colors.line)
	theme.text(x + PAD, y + 15, fontSize.title, "UI BOLD", colors.text, "Pick a gem")
	local hint = open.hint or "Skill gems start a new group. Supports go into the selected group."
	theme.text(x + PAD + 130, y + 19, fontSize.body, "UI", colors.muted, hint)
	ui.button(clicks, x + w - PAD - ui.buttonWidth("Close"), y + 11, "Close", false, picker.close)
	drawNav(x, y + 52, h - 52)
	drawGems(x + NAV_WIDTH, y + 52, w - NAV_WIDTH, h - 52)
	SetDrawLayer(0, 0)
end

-- Takes every input event while open (it covers the Skills tab).
function picker.input(inputEvents)
	if not open then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "ESCAPE" then
			picker.close()
		elseif event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			clicks:click()
		elseif open and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") and open.gemsRect and ui.inside(open.gemsRect, cursorX, cursorY) then
			local maxScroll = math.max(0, open.content - open.gemsRect.h + 20)
			open.scroll = math.max(0, math.min(open.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
		end
		inputEvents[id] = nil
		if not open then
			break
		end
	end
	for id in pairs(inputEvents) do
		inputEvents[id] = nil
	end
end

-- For tests: the category a gem lands in.
picker.categoryOf = categoryOf

return picker
