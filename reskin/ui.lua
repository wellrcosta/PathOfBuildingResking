-- Small drawing helpers shared by the reskin's own screens (Items, Skills): clickable areas
-- that know the offset and clip of the scrolled viewport they were drawn in, and buttons.

local theme = require("reskin.theme")
local colors = theme.colors

local ui = { }

function ui.inside(rect, x, y)
	return x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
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

function ui.buttonWidth(label)
	return theme.width(14, "UI", label) + 28
end

-- A 32 px button; returns its width.
function ui.button(clicks, x, y, label, primary, onClick)
	local w = ui.buttonWidth(label)
	local fill = primary and "3A2C0E" or (clicks:hovered(x, y, w, 32) and colors.track or colors.tile)
	theme.box(x, y, w, 32, fill, primary and colors.accent or "3D4B7A", 8)
	theme.text(x + 14, y + 8, 14, "UI", primary and colors.accentText or colors.text, label)
	clicks:add({ x = x, y = y, w = w, h = 32 }, onClick)
	return w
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
function ui.wrapped(x, y, size, font, color, text, width, lineHeight, align)
	lineHeight = lineHeight or size + 4
	local lines = theme.wrap(size, font, tostring(text or ""), width)
	for index, line in ipairs(lines) do
		theme.text(x, y + (index - 1) * lineHeight, size, font, color, line, align)
	end
	return math.max(1, #lines) * lineHeight
end

-- The height ui.wrapped would take, to size a row before drawing it.
function ui.wrappedHeight(size, font, text, width, lineHeight)
	return math.max(1, #theme.wrap(size, font, tostring(text or ""), width)) * (lineHeight or size + 4)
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
-- that fits rather than shrunk below 13 px. Cut only as a last resort, at 11 px.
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
	if twoLines and twoLineFit(x, y, size, font, color, text, width, align) then
		return
	end
	fittedSize = ui.shrink(size, font, text, width, 11)
	theme.text(x, y + (size - fittedSize) / 2, fittedSize, font, color, ui.fit(fittedSize, font, text, width), align)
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
