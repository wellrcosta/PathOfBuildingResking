-- Beside the passive tree: what the build allocated that matters, as poe.ninja lists it:
-- ascendancy notables, keystones and notables, each with what it does. Click one to center
-- the tree on it.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local focus = require("reskin.focus")
local colors = theme.colors
local fontSize = theme.fontSize

local treeinfo = { }

treeinfo.WIDTH = 300
local PAD = 16
local SCROLL_STEP = 60

local state = { scroll = 0 }
local clicks = ui.clicks()

local SECTIONS = {
	{ title = "Ascendancy", test = function(node) return node.ascendancyName and (node.isNotable or node.type == "Notable") end, details = true },
	{ title = "Keystones", test = function(node) return node.type == "Keystone" end, details = true },
	{ title = "Notables", test = function(node) return not node.ascendancyName and node.type == "Notable" end },
}

local function sectionNodes(build, section)
	local list = { }
	for _, node in pairs(build.spec.allocNodes) do
		if section.test(node) then
			table.insert(list, node)
		end
	end
	table.sort(list, function(a, b) return (a.dn or "") < (b.dn or "") end)
	return list
end

-- Centers PoB's tree view on the node and marks it.
local function centerOn(build, node, viewPort)
	local viewer = build.treeTab and build.treeTab.viewer
	if not viewer or not node.x then
		return
	end
	local scale = math.min(viewPort.width, viewPort.height) / build.spec.tree.size * viewer.zoom
	viewer.zoomX = -node.x * scale
	viewer.zoomY = -node.y * scale
	focus.set("node", node)
end

local function statLines(node)
	local lines = { }
	for _, line in ipairs(node.sd or { }) do
		if line:match("%S") then
			table.insert(lines, line)
		end
	end
	return lines
end

-- The column at `rect`; `treeViewPort` is where the tree is drawn (for centering).
function treeinfo.draw(build, rect, treeViewPort)
	clicks:reset()
	theme.rect(rect.x, rect.y, rect.w, rect.h, colors.chrome)
	theme.rect(rect.x + rect.w - 1, rect.y, 1, rect.h, colors.line)
	SetViewport(rect.x, rect.y, rect.w, rect.h)
	clicks:at(rect.x, rect.y, rect)
	local width = rect.w - PAD * 2
	local y = 16 - state.scroll
	state.hover = nil
	for _, section in ipairs(SECTIONS) do
		local nodes = sectionNodes(build, section)
		if #nodes > 0 then
			theme.text(PAD, y, fontSize.small, "UI BOLD", colors.faint, section.title:upper() .. "  (" .. #nodes .. ")")
			y = y + 22
			for _, node in ipairs(nodes) do
				local top = y
				y = y + ui.wrapped(PAD, y, fontSize.body, "UI BOLD", colors.text, node.dn or "?", width, 18)
				local lines = statLines(node)
				if section.details then
					for _, line in ipairs(lines) do
						y = y + ui.wrapped(PAD, y, fontSize.small, "UI", colors.muted, line, width, 16)
					end
				end
				y = y + 8
				local rowH = y - top
				if clicks:hovered(PAD - 6, top - 2, width + 12, rowH) then
					theme.rect(PAD - 6, top - 3, 3, rowH - 4, colors.accent)
					if not section.details then
						state.hover = { node = node, lines = lines, y = rect.y + top }
					end
				end
				clicks:add({ x = PAD - 6, y = top - 2, w = width + 12, h = rowH }, function()
					centerOn(build, node, treeViewPort)
				end)
			end
			y = y + 12
		end
	end
	state.contentH = y + state.scroll
	SetViewport()
	-- A notable's lines on hover, beside the column.
	local hover = state.hover
	if hover and #hover.lines > 0 then
		local tipW = 320
		local tipH = 16
		for _, line in ipairs(hover.lines) do
			tipH = tipH + ui.wrappedHeight(fontSize.body, "UI", line, tipW - 24, 17)
		end
		local tipY = math.min(hover.y, main.screenH - tipH - 30)
		SetDrawLayer(nil, 50)
		theme.box(rect.x + rect.w + 6, tipY, tipW, tipH + 26, colors.panel, colors.accent, theme.radius.tile)
		theme.text(rect.x + rect.w + 18, tipY + 8, fontSize.body, "UI BOLD", colors.text, hover.node.dn or "")
		local ly = tipY + 30
		for _, line in ipairs(hover.lines) do
			ly = ly + ui.wrapped(rect.x + rect.w + 18, ly, fontSize.body, "UI", colors.muted, line, tipW - 24, 17)
		end
		SetDrawLayer(nil, 0)
	end
	state.rect = rect
end

-- Clicks and scrolling inside the column are taken before PoB's tree sees them.
function treeinfo.input(inputEvents)
	local rect = state.rect
	if not rect then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	if not ui.inside(rect, cursorX, cursorY) then
		return
	end
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			clicks:click()
			inputEvents[id] = nil
		elseif event.type == "KeyUp" and event.key == "LEFTBUTTON" then
			inputEvents[id] = nil
		elseif event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			local maxScroll = math.max(0, (state.contentH or 0) - rect.h + 20)
			state.scroll = math.max(0, math.min(maxScroll, state.scroll + (event.key == "WHEELDOWN" and SCROLL_STEP or -SCROLL_STEP)))
			inputEvents[id] = nil
		end
	end
end

return treeinfo
