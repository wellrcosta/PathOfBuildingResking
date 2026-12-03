-- Loadouts: guides keep each step of a build (levelling trees, "Animate Guardian" gear, a
-- mercenary setup...) as a passive tree, an item set, a skill set and a config set that share
-- a name. PoB lists a loadout only when all four exist under that exact name, so steps with
-- only some of them can't be picked there. Here every name is a step: picking it switches
-- each part that has a set by that name and leaves the others as they are.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local loadouts = { }

local MENU_WIDTH = 520
local ROW_HEIGHT = 48
local MAX_ROWS = 18

local PARTS = {
	{ key = "tree", label = "Tree" },
	{ key = "items", label = "Items" },
	{ key = "skills", label = "Skills" },
	{ key = "config", label = "Config" },
}

local clicks = ui.clicks()
local state = { open = false, scroll = 0 }

-- Steps --------------------------------------------------------------------------------------

local function setTitle(set)
	return set and set.title or "Default"
end

-- Every set name in order: trees first (guides order them by progression), then names that
-- only exist as item, skill or config sets.
function loadouts.steps(build)
	local steps, byName = { }, { }
	local function stepFor(name)
		if not byName[name] then
			byName[name] = { name = name }
			table.insert(steps, byName[name])
		end
		return byName[name]
	end
	for specId, spec in ipairs(build.treeTab.specList) do
		local step = stepFor(setTitle(spec))
		step.tree = step.tree or specId
	end
	local function addSets(key, orderList, sets)
		for _, setId in ipairs(orderList) do
			local step = stepFor(setTitle(sets[setId]))
			step[key] = step[key] or setId
		end
	end
	addSets("items", build.itemsTab.itemSetOrderList, build.itemsTab.itemSets)
	addSets("skills", build.skillsTab.skillSetOrderList, build.skillsTab.skillSets)
	addSets("config", build.configTab.configSetOrderList, build.configTab.configSets)
	return steps
end

-- The step whose parts are all active; else the active tree's name.
function loadouts.current(build)
	local active = {
		tree = build.treeTab.activeSpec,
		items = build.itemsTab.activeItemSetId,
		skills = build.skillsTab.activeSkillSetId,
		config = build.configTab.activeConfigSetId,
	}
	for _, step in ipairs(loadouts.steps(build)) do
		local matches = step.tree == active.tree
		for _, part in ipairs(PARTS) do
			if step[part.key] and step[part.key] ~= active[part.key] then
				matches = false
			end
		end
		if matches then
			return step.name, true
		end
	end
	return setTitle(build.treeTab.specList[build.treeTab.activeSpec]), false
end

function loadouts.apply(build, step)
	if step.tree and step.tree ~= build.treeTab.activeSpec then
		build.treeTab:SetActiveSpec(step.tree, true)
	end
	if step.items and step.items ~= build.itemsTab.activeItemSetId then
		build.itemsTab:SetActiveItemSet(step.items, true)
	end
	if step.skills and step.skills ~= build.skillsTab.activeSkillSetId then
		build.skillsTab:SetActiveSkillSet(step.skills, true)
	end
	if step.config and step.config ~= build.configTab.activeConfigSetId then
		build.configTab:SetActiveConfigSet(step.config, false, true)
	end
	build:SyncLoadouts()
	build.buildFlag = true
end

-- Drawing --------------------------------------------------------------------------------------

function loadouts.isOpen()
	return state.open
end

-- The top bar button, in place of PoB's loadout dropdown.
-- Drawn first every frame (by PoB, as its dropdown control): it starts the frame's clicks.
function loadouts.drawButton(build, x, y, w, h)
	clicks:reset()
	state.buttonRect = { x = x, y = y, w = w, h = h }
	local name, exact = loadouts.current(build)
	local hovered = clicks:hovered(x, y, w, h)
	local style = ui.buttonStyle({ hovered = hovered or state.open })
	theme.box(x, y, w, h, style.fill, state.open and colors.accent or style.border, theme.radius.control)
	local label = (exact and "" or "Tree: ") .. name
	-- The text of PoB's dropdowns beside it (capped by controls.lua).
	ui.fitted(x + 6, y + (h - fontSize.body) / 2, fontSize.body, "UI", colors.text, label, w - 30)
	ui.chevron(x + w - 14, y + h / 2)
	clicks:add({ x = x, y = y, w = w, h = h }, function()
		state.open = not state.open
		state.scroll = 0
	end)
end

-- What a step holds, for reading a guide's progression: "92 passives · 14 items · Raging
-- Spirits, Volcano, Skeletal Snipers".
local function stepSummary(build, step)
	local parts = { }
	local spec = step.tree and build.treeTab.specList[step.tree]
	if spec then
		local count = 0
		for _, node in pairs(spec.allocNodes or { }) do
			if node.type ~= "ClassStart" and node.type ~= "AscendClassStart" then
				count = count + 1
			end
		end
		table.insert(parts, count .. " passives")
	end
	local itemSet = step.items and build.itemsTab.itemSets[step.items]
	if itemSet then
		local count = 0
		for slotName, slot in pairs(itemSet) do
			if type(slot) == "table" and (slot.selItemId or 0) > 0 and not tostring(slotName):find("Swap") then
				count = count + 1
			end
		end
		table.insert(parts, count .. " items")
	end
	local skillSet = step.skills and build.skillsTab.skillSets[step.skills]
	if skillSet then
		local skills = { }
		for _, group in ipairs(skillSet.socketGroupList or { }) do
			local first = group.gemList and group.gemList[1]
			local name = first and (first.gemData and first.gemData.name or first.nameSpec)
			if name and name ~= "" and #skills < 4 then
				table.insert(skills, name)
			end
		end
		if #skills > 0 then
			table.insert(parts, table.concat(skills, ", "))
		end
	end
	return table.concat(parts, "  ·  ")
end

local function drawPartTags(step, x, y)
	for _, part in ipairs(PARTS) do
		local has = step[part.key] ~= nil
		local w = theme.width(fontSize.small, "UI", part.label) + 10
		theme.box(x, y, w, 18, has and colors.goodFill or colors.ground, has and colors.goodBorder or colors.line, theme.radius.control)
		theme.text(x + 5, y + 2, fontSize.small, "UI", has and colors.good or colors.faint, part.label)
		x = x + w + 4
	end
end

function loadouts.drawMenu(build)
	if not state.open or not state.buttonRect then
		return
	end
	local x, y = state.buttonRect.x, state.buttonRect.y + state.buttonRect.h + 4
	local steps = loadouts.steps(build)
	local current = loadouts.current(build)
	local rows = math.min(#steps, MAX_ROWS)
	state.scroll = math.max(0, math.min(state.scroll, #steps - rows))
	local height = 64 + rows * ROW_HEIGHT
	SetDrawLayer(10, 0)
	theme.box(x, y, MENU_WIDTH, height, colors.panel, colors.control, theme.radius.tile)
	theme.text(x + 14, y + 10, fontSize.heading, "UI BOLD", colors.text, "Loadouts")
	theme.text(x + 14, y + 32, fontSize.small, "UI", colors.faint, "Switches every part that has a set by that name; the rest stays.")
	local ry = y + 54
	for index = state.scroll + 1, state.scroll + rows do
		local step = steps[index]
		local rect = { x = x + 6, y = ry, w = MENU_WIDTH - 12, h = ROW_HEIGHT }
		local active = step.name == current
		if active or clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(rect.x, rect.y, rect.w, rect.h, active and colors.accentFill or colors.raised, theme.radius.control)
		end
		local tagsW = 196
		ui.fitted(rect.x + 8, ry + 6, fontSize.body, active and "UI BOLD" or "UI", active and colors.accentText or colors.text, step.name, rect.w - tagsW - 20)
		drawPartTags(step, rect.x + rect.w - tagsW, ry + 5)
		ui.fitted(rect.x + 8, ry + 26, fontSize.small, "UI", colors.muted, stepSummary(build, step), rect.w - 20)
		clicks:add(rect, function()
			loadouts.apply(build, step)
			state.open = false
		end)
		ry = ry + ROW_HEIGHT
	end
	if #steps > rows then
		theme.text(x + MENU_WIDTH - 14, y + 10, fontSize.small, "UI", colors.faint, string.format("%d-%d of %d, scroll", state.scroll + 1, state.scroll + rows, #steps), "RIGHT_X")
	end
	state.menuRect = { x = x, y = y, w = MENU_WIDTH, h = height }
	SetDrawLayer(5, 0)
end

-- Clicks and wheel for the button and the open menu (modal: a click outside closes it).
function loadouts.input(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			if clicks:click() then
				inputEvents[id] = nil
			elseif state.open then
				state.open = false
				inputEvents[id] = nil
			end
		elseif state.open and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.menuRect and ui.inside(state.menuRect, cursorX, cursorY) then
				state.scroll = state.scroll + (event.key == "WHEELUP" and -1 or 1)
				inputEvents[id] = nil
			end
		elseif state.open and event.type == "KeyDown" and event.key == "ESCAPE" then
			state.open = false
			inputEvents[id] = nil
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks.
function loadouts.debugOpen(open)
	state.open = open
end

return loadouts
