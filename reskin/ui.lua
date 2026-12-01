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
