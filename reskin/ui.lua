-- Small drawing helpers shared by the reskin's own screens (Items, Skills): clickable areas
-- that know the offset and clip of the scrolled viewport they were drawn in, and buttons.

local theme = require("reskin.theme")
local colors = theme.colors
local fontSize = theme.fontSize

local ui = { }

function ui.inside(rect, x, y)
	return x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
end

-- The viewport drawing currently goes to (SetViewport is wrapped once to track it), so a
-- rectangle in drawing coordinates can be hit-tested against the cursor on any screen.
local viewport
local rawSetViewport = SetViewport
function SetViewport(x, y, w, h)
	if not w then
		viewport = nil
		return rawSetViewport()
	end
	viewport = { x = x, y = y, w = w, h = h }
	return rawSetViewport(x, y, w, h)
end

-- Whether the cursor is over a rectangle given in the current drawing coordinates (and
-- inside the visible viewport).
function ui.hovered(x, y, w, h)
	local cursorX, cursorY = GetCursorPos()
	if not viewport then
		return ui.inside({ x = x, y = y, w = w, h = h }, cursorX, cursorY)
	end
	return ui.inside(viewport, cursorX, cursorY)
		and ui.inside({ x = x + viewport.x, y = y + viewport.y, w = w, h = h }, cursorX, cursorY)
end

local Clicks = { }
Clicks.__index = Clicks

-- A list of clickable areas, rebuilt every frame.
function ui.clicks()
	return setmetatable({ list = { }, dx = 0, dy = 0 }, Clicks)
end

function Clicks:reset()
	self.list, self.dx, self.dy, self.clip = { }, 0, 0, nil
end

-- Following areas are drawn in a viewport at (dx, dy) and only visible inside `clip`.
function Clicks:at(dx, dy, clip)
	self.dx, self.dy, self.clip = dx, dy, clip
end

-- `rect` is in drawing coordinates.
function Clicks:add(rect, onClick)
	table.insert(self.list, {
		x = rect.x + self.dx, y = rect.y + self.dy, w = rect.w, h = rect.h,
		clip = self.clip, onClick = onClick,
	})
end

function Clicks:hovered(x, y, w, h)
	local cursorX, cursorY = GetCursorPos()
	local rect = { x = x + self.dx, y = y + self.dy, w = w, h = h }
	return ui.inside(rect, cursorX, cursorY) and (not self.clip or ui.inside(self.clip, cursorX, cursorY))
end

-- Runs the area under the cursor; true when one was clicked. Later areas (drawn on top) win.
function Clicks:click()
	local cursorX, cursorY = GetCursorPos()
	for index = #self.list, 1, -1 do
		local area = self.list[index]
		if ui.inside(area, cursorX, cursorY) and (not area.clip or ui.inside(area.clip, cursorX, cursorY)) then
			area.onClick()
			return true
		end
	end
	return false
end

-- Shared card look: a panel surface with a 1 px border.
function ui.card(x, y, w, h)
	theme.box(x, y, w, h, colors.panel, colors.line, theme.radius.card)
end

-- A card's header: uppercase title, and a divider under it at `y + height`. Returns the y
-- where the card's content starts.
ui.CARD_HEADER = 52

function ui.cardHeader(x, y, w, title)
	theme.text(x + 20, y + 19, fontSize.body, "UI BOLD", colors.text, title:upper())
	theme.rect(x + 1, y + ui.CARD_HEADER, w - 2, 1, colors.line)
	return y + ui.CARD_HEADER + 18
end

-- Small uppercase label over a group of rows ("THIS NUMBER ASSUMES", "RESOURCES").
function ui.sectionLabel(x, y, text, color)
	theme.text(x, y, fontSize.small, "UI BOLD", color or colors.muted, text:upper())
end

-- A compact chip (a condition, a requirement); returns its width.
ui.CHIP_HEIGHT = 26

function ui.chipWidth(label)
	return theme.width(fontSize.body, "UI", label) + 22
end

function ui.chip(x, y, label, textColor)
	local w = ui.chipWidth(label)
	theme.box(x, y, w, ui.CHIP_HEIGHT, colors.well, colors.control, theme.radius.control)
	theme.text(x + 11, y + 6, fontSize.body, "UI", textColor or colors.body, label)
	return w
end

-- Chips that wrap within `w`; returns the y below them.
function ui.chips(x, y, w, labels)
	local cx, cy = x, y
	for _, label in ipairs(labels) do
		local chipW = ui.chipWidth(label)
		if cx > x and cx + chipW > x + w then
			cx, cy = x, cy + ui.CHIP_HEIGHT + 8
		end
		cx = cx + ui.chip(cx, cy, label) + 8
	end
	return cy + ui.CHIP_HEIGHT
end

-- A 16 px state icon: a warning triangle, or a ringed "i" for information. `background` is
-- the fill behind it (the ring's inside).
function ui.icon(kind, x, y, color, background)
	if kind == "info" then
		theme.rect(x, y, 16, 16, color, 8)
		theme.rect(x + 1.5, y + 1.5, 13, 13, background or colors.panel, 6.5)
		theme.text(x + 8, y + 1, fontSize.small, "UI BOLD", color, "i", "CENTER_X")
		return
	end
	theme.text(x, y - 1, fontSize.heading, "UI BOLD", color, "\226\154\160")
end

-- Buttons ---------------------------------------------------------------------------------
-- One look for every button in the app, PoB's own included (controls.lua): neutral, amber
-- when it is the main action or the selected choice, dimmed when disabled.
local metrics = theme.metrics
local radius = theme.radius

ui.BUTTON_STYLES = {
	normal = { fill = colors.tile, border = colors.control, text = colors.text },
	hover = { fill = colors.raised, border = colors.controlHover, text = colors.strong },
	pressed = { fill = colors.panel, border = colors.controlHover, text = colors.text },
	primary = { fill = colors.accentFill, border = colors.accent, text = colors.accentText },
	primaryHover = { fill = colors.accentFill, border = colors.accentText, text = colors.strong },
	disabled = { fill = colors.panel, border = colors.line, text = colors.disabled },
}

-- opts: { primary, active (a selected choice: looks primary), hovered, pressed, disabled }
function ui.buttonStyle(opts)
	opts = opts or { }
	local styles = ui.BUTTON_STYLES
	if opts.disabled then
		return styles.disabled
	elseif opts.pressed then
		return styles.pressed
	elseif opts.primary or opts.active then
		return opts.hovered and styles.primaryHover or styles.primary
	end
	return opts.hovered and styles.hover or styles.normal
end

function ui.buttonWidth(label)
	return theme.width(fontSize.body, "UI", label) + 24
end

-- Draws a button of any size with its label centred; returns its width. Without
-- opts.hovered, hover comes from the cursor.
function ui.drawButton(x, y, w, h, label, opts)
	opts = opts or { }
	if opts.hovered == nil then
		opts.hovered = ui.hovered(x, y, w, h)
	end
	local style = ui.buttonStyle(opts)
	theme.box(x, y, w, h, style.fill, style.border, radius.control)
	theme.text(x + w / 2, y + math.floor((h - fontSize.body) / 2), fontSize.body, "UI", style.text, label, "CENTER_X")
	return w
end

-- A standard button sized to its label, registered in `clicks`; returns its width.
function ui.button(clicks, x, y, label, primary, onClick)
	local w, h = ui.buttonWidth(label), metrics.button
	ui.drawButton(x, y, w, h, label, { primary = primary })
	clicks:add({ x = x, y = y, w = w, h = h }, onClick)
	return w
end

-- A compact button (actions repeated on every row), registered in `clicks`; returns its width.
function ui.compactButton(clicks, x, y, label, opts, onClick)
	local w, h = ui.buttonWidth(label), metrics.buttonCompact
	ui.drawButton(x, y, w, h, label, opts)
	clicks:add({ x = x, y = y, w = w, h = h }, onClick)
	return w
end

-- A check box; `checked` shows a tick on amber.
function ui.drawCheck(x, y, checked, hovered)
	local size = metrics.check
	if hovered == nil then
		hovered = ui.hovered(x, y, size, size)
	end
	local border = checked and colors.accent or hovered and colors.controlHover or colors.control
	theme.box(x, y, size, size, checked and colors.accentFill or colors.well, border, 4)
	if checked then
		theme.text(x + size / 2, y + 2, fontSize.body, "UI BOLD", colors.accentText, "\226\156\147", "CENTER_X")
	end
end

-- A small down chevron (dropdowns), centred on (x, y).
function ui.chevron(x, y, color)
	theme.fill(color or colors.muted)
	DrawImageQuad(nil, x - 5, y - 2, x + 5, y - 2, x, y + 3, x, y + 3)
end

-- A dropdown: a button showing `selected`; clicked, the options open under it. The open list
-- is drawn by ui.drawOverlay(clicks), which the screen calls last so it sits (and takes
-- clicks) above everything else. `id` keeps it open across frames. Returns its width.
local openDropdown

function ui.dropdown(clicks, id, x, y, label, selected, options, onSelect)
	local text = label .. selected
	local w, h = ui.buttonWidth(text) + 20, metrics.button
	local open = openDropdown == id
	local style = ui.buttonStyle({ hovered = open or ui.hovered(x, y, w, h) })
	theme.box(x, y, w, h, style.fill, open and colors.accent or style.border, radius.control)
	theme.text(x + 12, y + math.floor((h - fontSize.body) / 2), fontSize.body, "UI", colors.text, text)
	ui.chevron(x + w - 16, y + h / 2)
	clicks:add({ x = x, y = y, w = w, h = h }, function()
		openDropdown = not open and id or nil
	end)
	if open then
		clicks.overlay = { x = x, y = y + h + 4, w = math.max(w, 200), options = options, selected = selected, onSelect = onSelect }
	end
	return w
end

-- Dev aid (automated checks): open a dropdown by id.
function ui.debugOpen(id)
	openDropdown = id
end

function ui.drawOverlay(clicks)
	local overlay = clicks.overlay
	clicks.overlay = nil
	if not overlay then
		return
	end
	local rowH = 28
	local h = #overlay.options * rowH + 8
	-- Any click elsewhere closes it (this area is under the options, which come later).
	clicks:add({ x = -10000, y = -10000, w = 20000, h = 20000 }, function() openDropdown = nil end)
	SetDrawLayer(nil, 90)
	theme.box(overlay.x, overlay.y, overlay.w, h, colors.panel, colors.control, radius.tile)
	for index, option in ipairs(overlay.options) do
		local ry = overlay.y + 4 + (index - 1) * rowH
		local isSelected = option == overlay.selected
		if isSelected or ui.hovered(overlay.x + 4, ry, overlay.w - 8, rowH) then
			theme.rect(overlay.x + 4, ry, overlay.w - 8, rowH, isSelected and colors.accentFill or colors.raised, radius.control)
		end
		theme.text(overlay.x + 12, ry + 7, fontSize.body, "UI", isSelected and colors.accentText or colors.text, option)
		clicks:add({ x = overlay.x + 4, y = ry, w = overlay.w - 8, h = rowH }, function()
			openDropdown = nil
			overlay.onSelect(option)
		end)
	end
	SetDrawLayer(nil, 0)
end

-- Whether a PoB control hangs (through its anchor chain) off `target`: used to keep one of
-- PoB's editors on screen while the rest of its screen is hidden.
function ui.anchoredTo(control, target)
	local other = control.anchor and control.anchor.other
	for _ = 1, 30 do
		if not other then
			return false
		elseif other == target then
			return true
		end
		other = other.anchor and other.anchor.other
	end
	return false
end

-- Text wrapped to `width`, drawn from (x, y); returns the height it takes. Prefer it to
-- ui.fit wherever the whole line matters (mods, passives, settings).
-- `align` "CENTER_X" centres each line on x.
-- A word wider than `width` can't wrap: the text shrinks until its longest word fits.
local function longestWordSize(size, font, text, width)
	for word in text:gmatch("%S+") do
		size = ui.shrink(size, font, word, width, 9)
	end
	return size
end

function ui.wrapped(x, y, size, font, color, text, width, lineHeight, align)
	lineHeight = lineHeight or size + 4
	text = tostring(text or "")
	size = longestWordSize(size, font, text, width)
	local lines = theme.wrap(size, font, text, width)
	for index, line in ipairs(lines) do
		theme.text(x, y + (index - 1) * lineHeight, size, font, color, line, align)
	end
	return math.max(1, #lines) * lineHeight
end

-- The height ui.wrapped would take, to size a row before drawing it.
function ui.wrappedHeight(size, font, text, width, lineHeight)
	lineHeight = lineHeight or size + 4
	text = tostring(text or "")
	return math.max(1, #theme.wrap(longestWordSize(size, font, text, width), font, text, width)) * lineHeight
end

-- The largest size up to `size` (and down to `minSize`) at which `text` fits `width`: for names
-- in fixed-size boxes, which then shrink instead of being cut.
function ui.shrink(size, font, text, width, minSize)
	minSize = minSize or 10
	while size > minSize and theme.width(size, font, tostring(text or "")) > width do
		size = size - 1
	end
	return size
end

-- Draws `text` in a fixed-size spot without cutting it: shrunk to fit `width` on one line;
-- with `twoLines` (the spot has room for two), wrapped onto two lines at the largest size
-- that fits rather than shrunk below 13 px. When one line can't hold it even at 11 px, it
-- goes on two lines (or more) instead of being cut.
local function twoLineFit(x, y, size, font, color, text, width, align)
	for lineSize = math.min(size, 13), 11, -1 do
		local lines = theme.wrap(lineSize, font, text, width)
		if #lines <= 2 then
			theme.text(x, y + size / 2 - lineSize - 1, lineSize, font, color, lines[1], align)
			theme.text(x, y + size / 2 + 1, lineSize, font, color, lines[2] or "", align)
			return true
		end
	end
	return false
end

function ui.fitted(x, y, size, font, color, text, width, align, twoLines)
	text = tostring(text or "")
	local fittedSize = ui.shrink(size, font, text, width, twoLines and math.min(size, 13) or 11)
	if theme.width(fittedSize, font, text) <= width then
		theme.text(x, y + (size - fittedSize) / 2, fittedSize, font, color, text, align)
		return
	end
	-- Never cut: two lines, and when even that is not enough, every line it takes.
	if twoLineFit(x, y, size, font, color, text, width, align) then
		return
	end
	local lines = theme.wrap(11, font, text, width)
	for index, line in ipairs(lines) do
		theme.text(x, y + (index - 1) * 13, 11, font, color, line, align)
	end
end

-- Text cut to fit a width, ending in "..." when it had to be cut.
function ui.fit(size, font, text, maxWidth)
	if theme.width(size, font, text) <= maxWidth then
		return text
	end
	while #text > 1 and theme.width(size, font, text .. "...") > maxWidth do
		text = text:sub(1, -2)
	end
	return text .. "..."
end

return ui
