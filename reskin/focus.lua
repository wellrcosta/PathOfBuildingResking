-- After "go to where this number comes from", the item card, gem row or passive is marked
-- with a pulsing outline for a few seconds, so the eye finds it on the screen it lands on.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local focus = { }

local DURATION_MS = 3500
local PULSE_MS = 700

local state = { }

-- kind: "item" (slot name), "gem" ({ group, gem }) or "node" (tree node).
function focus.set(kind, value)
	state = { kind = kind, value = value, start = GetTime(), consumed = { } }
end

-- The focused value of that kind while the mark lasts.
function focus.get(kind)
	if state.kind ~= kind or GetTime() - state.start > DURATION_MS then
		return nil
	end
	return state.value
end

-- Guide differences on the tree, shown until hidden: { missing = nodes, extra = nodes }.
local treeMarks

function focus.setTreeMarks(marks)
	treeMarks = marks
end

function focus.treeMarks()
	return treeMarks
end

-- True once per focus for `what`: for one-off moves like scrolling the target into view.
function focus.first(what)
	if not state.consumed or state.consumed[what] then
		return false
	end
	state.consumed[what] = true
	return true
end

local function pulse()
	local phase = ((GetTime() - (state.start or 0)) % PULSE_MS) / PULSE_MS
	return math.sin(phase * math.pi)
end

-- An outline around a rectangle; `steady` draws it without the pulse.
function focus.outline(x, y, w, h, color, steady)
	local grow = steady and 2 or 2 + pulse() * 4
	local thickness = 3
	x, y, w, h = x - grow, y - grow, w + grow * 2, h + grow * 2
	theme.fill(color or colors.accent, steady and 0.9 or 0.6 + pulse() * 0.4)
	DrawImage(nil, x, y, w, thickness)
	DrawImage(nil, x, y + h - thickness, w, thickness)
	DrawImage(nil, x, y, thickness, h)
	DrawImage(nil, x + w - thickness, y, thickness, h)
end

-- The tree: PoB's PassiveTreeView maps tree coordinates to the screen with its zoom and
-- offset; the same mapping places the mark on the node, following pans and zooms.
function focus.setupTree(build)
	local viewer = build.treeTab and build.treeTab.viewer
	if not viewer or viewer.reskinFocus then
		return
	end
	viewer.reskinFocus = true
	local draw = viewer.Draw
	viewer.Draw = function(self, treeBuild, viewPort, inputEvents)
		draw(self, treeBuild, viewPort, inputEvents)
		local scale = math.min(viewPort.width, viewPort.height) / treeBuild.spec.tree.size * self.zoom
		local function mark(node, minSize, color, steady)
			if node and node.x then
				local x = node.x * scale + self.zoomX + viewPort.x + viewPort.width / 2
				local y = node.y * scale + self.zoomY + viewPort.y + viewPort.height / 2
				local size = math.max(minSize, (node.size or 40) * scale * 1.8)
				focus.outline(x - size / 2, y - size / 2, size, size, color, steady)
			end
		end
		if treeMarks then
			-- Read against the tree as it is now: a point taken since is no longer missing.
			local alloc = treeBuild.spec.allocNodes
			local missing, extra = 0, 0
			for _, node in ipairs(treeMarks.missing) do
				if not alloc[node.id] then
					missing = missing + 1
					mark(node, 16, colors.good, true)
				end
			end
			for _, node in ipairs(treeMarks.extra) do
				if alloc[node.id] then
					extra = extra + 1
					mark(node, 16, colors.badBar, true)
				end
			end
			focus.drawTreeBanner(viewPort, missing, extra)
		end
		mark(focus.get("node"), 48)
	end
end

-- The banner over the tree while guide differences are shown, with its Hide button.
function focus.drawTreeBanner(viewPort, missing, extra)
	local text = string.format("Guide differences:  %s%d to take%s  ·  %s%d the guide doesn't take",
		theme.esc(colors.good), missing, theme.esc(colors.muted), theme.esc(colors.bad), extra)
	local w = theme.width(fontSize.body, "UI", text) + 110
	local x, y = viewPort.x + (viewPort.width - w) / 2, viewPort.y + 10
	theme.box(x, y, w, 36, colors.panel, colors.control, theme.radius.tile)
	theme.text(x + 14, y + 11, fontSize.body, "UI", colors.muted, text)
	local bx, bh = x + w - 70, theme.metrics.buttonCompact
	ui.drawButton(bx, y + 6, 60, bh, "Hide")
	treeMarks.hideRect = { x = bx, y = y + 6, w = 60, h = bh }
end

-- Clicks on the banner's Hide button (the tree takes every other click).
function focus.treeInput(inputEvents)
	local rect = treeMarks and treeMarks.hideRect
	if not rect then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" and cursorX >= rect.x and cursorX < rect.x + rect.w and cursorY >= rect.y and cursorY < rect.y + rect.h then
			treeMarks = nil
			inputEvents[id] = nil
			return
		end
	end
end

return focus
