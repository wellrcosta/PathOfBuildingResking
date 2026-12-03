-- The "where does this come from" popover. Screens register hover areas each frame with a
-- stat key; hovering one opens the explanation from reskin.sources. The popover stays open
-- while the cursor is on it, and clicking a line goes to that item, passive or gem.

local theme = require("reskin.theme")
local focus = require("reskin.focus")
local sources = require("reskin.sources")
local colors = theme.colors
local fontSize = theme.fontSize

local popover = { }

local WIDTH = 380
local PAD = 16
local LINE_HEIGHT = 26
local HEADER_HEIGHT = 62
local GAP = 8

local areas = { }
local open -- { key, anchor, explanation, rect, lines = { {x, y, w, h, target} } }
local cache = { }

local function inside(rect, x, y)
	return rect and x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
end

function popover.beginFrame()
	areas = { }
end

-- A hover area in screen coordinates for the stat `key`.
function popover.area(key, x, y, w, h)
	table.insert(areas, { key = key, x = x, y = y, w = w, h = h })
end

local function explanation(build, key)
	local entry = cache[key]
	if not entry or entry.build ~= build or entry.revision ~= build.outputRevision then
		entry = { build = build, revision = build.outputRevision, value = sources.explain(build, key) }
		cache[key] = entry
	end
	return entry.value
end

-- The socket group and gem that grant a skill id (supports included), active groups first.
local function gemWithSkill(build, skillId)
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		for _, gem in ipairs(group.gemList) do
			local effect = gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
			if gem.enabled and effect and effect.id == skillId then
				return { group = group, gem = gem }
			end
		end
	end
end

-- Goes to where a number comes from, and marks it there (reskin/focus.lua).
function popover.go(build, target)
	if not target then
		return
	end
	build.viewMode = target.view
	local node = target.node
	if node and node.x and build.treeTab then
		build.treeTab.jumpToNode = true
		build.treeTab.jumpToX, build.treeTab.jumpToY = node.x, node.y
		focus.set("node", node)
	elseif target.slotName then
		focus.set("item", target.slotName)
	elseif target.skillId then
		local found = gemWithSkill(build, target.skillId)
		if found then
			focus.set("gem", found)
		end
	end
end

function popover.input(build, inputEvents)
	if not open then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" and inside(open.rect, cursorX, cursorY) then
			for _, line in ipairs(open.lines) do
				if inside(line, cursorX, cursorY) then
					popover.go(build, line.target)
					open = nil
					break
				end
			end
			inputEvents[id] = nil
			return
		end
	end
end

-- Beside the anchor: to its left when there is no room on the right, kept on screen.
local function placement(anchor, height)
	local x = anchor.x + anchor.w + GAP
	if x + WIDTH > main.screenW then
		x = anchor.x - WIDTH - GAP
	end
	local y = math.max(8, math.min(anchor.y - 12, main.screenH - height - 8))
	return { x = math.max(8, x), y = y, w = WIDTH, h = height }
end

local function hoveredArea(cursorX, cursorY)
	for index = #areas, 1, -1 do
		if inside(areas[index], cursorX, cursorY) then
			return areas[index]
		end
	end
end

local function update(build)
	local cursorX, cursorY = GetCursorPos()
	if open and inside(open.rect, cursorX, cursorY) then
		open.explanation = explanation(build, open.key) or open.explanation
		return
	end
	local area = hoveredArea(cursorX, cursorY)
	if not area then
		open = nil
		return
	end
	if open and open.key == area.key then
		open.anchor = area
		open.explanation = explanation(build, area.key) or open.explanation
		return
	end
	local info = explanation(build, area.key)
	open = info and { key = area.key, anchor = area, explanation = info } or nil
end

local function drawLine(line, x, y, width, hovered)
	if hovered then
		theme.rect(x - 6, y - 3, width + 12, LINE_HEIGHT - 2, colors.tile, 4)
	end
	local labelColor = line.more and colors.muted or line.target and colors.text or colors.muted
	theme.text(x, y, fontSize.body, "UI", labelColor, line.label)
	if line.detail then
		local labelW = theme.width(fontSize.body, "UI", line.label)
		theme.text(x + labelW + 6, y + 2, fontSize.small, "UI", colors.faint, line.detail)
	end
	local valueColor = line.bad and colors.bad or line.amount and line.amount > 0 and colors.good or colors.text
	theme.text(x + width, y, fontSize.body, "UI BOLD", valueColor, line.value, "RIGHT_X")
end

local function draw()
	local info = open.explanation
	local height = HEADER_HEIGHT + #info.lines * LINE_HEIGHT + PAD
	local rect = placement(open.anchor, height)
	open.rect, open.lines = rect, { }
	local cursorX, cursorY = GetCursorPos()
	SetDrawLayer(6, 0)
	theme.box(rect.x, rect.y, rect.w, rect.h, colors.panel, colors.control, theme.radius.dialog)
	local x, inner = rect.x + PAD, rect.w - PAD * 2
	theme.text(x, rect.y + 12, fontSize.heading, "UI BOLD", colors.text, info.title .. "  " .. theme.esc(colors.accent) .. info.value)
	theme.text(x, rect.y + 34, fontSize.body, "UI", colors.muted, info.subtitle or "")
	local y = rect.y + HEADER_HEIGHT
	for _, line in ipairs(info.lines) do
		local lineRect = { x = rect.x, y = y - 3, w = rect.w, h = LINE_HEIGHT, target = line.target }
		drawLine(line, x, y, inner, line.target and inside(lineRect, cursorX, cursorY))
		table.insert(open.lines, lineRect)
		y = y + LINE_HEIGHT
	end
	SetDrawLayer(5, 0)
end

function popover.frame(build)
	update(build)
	if open then
		draw()
	end
end

return popover
