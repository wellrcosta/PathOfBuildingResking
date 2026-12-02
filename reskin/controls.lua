-- Restyled drawing for PoB's shared controls. Each override keeps the control's behavior
-- (state, tooltips, hover callbacks) and only changes how it looks. The class tables are
-- reached through a live instance, as PoB keeps them private.

local theme = require("reskin.theme")
local colors = theme.colors

local controls = { }

local BUTTON_MAX_TEXT = 16

local BUTTON_STYLES = {
	disabled = { fill = "131A33", border = "2B3760", text = "56638C" },
	normal = { fill = "1E2947", border = "3D4B7A", text = colors.text },
	hover = { fill = "2B3760", border = "7C8CFF", text = "FFFFFF" },
	pressed = { fill = "131A33", border = "7C8CFF", text = colors.text },
	locked = { fill = "3A2C0E", border = colors.accent, text = colors.accentText },
}

local function buttonStyle(button, enabled, mouseOver, locked)
	if not enabled then
		return BUTTON_STYLES.disabled
	elseif button.clicked and mouseOver then
		return BUTTON_STYLES.pressed
	elseif locked then
		return BUTTON_STYLES.locked
	elseif mouseOver then
		return BUTTON_STYLES.hover
	end
	return BUTTON_STYLES.normal
end

local function drawButton(self, viewPort, noTooltip)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	local enabled = self:IsEnabled()
	local mouseOver = self:IsMouseOver()
	local locked = self:GetProperty("locked")
	local style = buttonStyle(self, enabled, mouseOver, locked)
	theme.box(x, y, width, height, style.fill, style.border, math.min(5, height / 4))
	if self.image then
		SetDrawColor(enabled and 1 or 0.33, enabled and 1 or 0.33, enabled and 1 or 0.33)
		DrawImage(self.image, x + 2, y + 2, width - 4, height - 4)
	end
	theme.fill(style.text)
	local label = self:GetProperty("label")
	if label == "+" then
		DrawRoundedRect(x + width * 0.25, y + height * 0.45, width * 0.5, height * 0.1, 1)
		DrawRoundedRect(x + width * 0.45, y + height * 0.25, width * 0.1, height * 0.5, 1)
	elseif label == "-" then
		DrawRoundedRect(x + width * 0.25, y + height * 0.45, width * 0.5, height * 0.1, 1)
	elseif label == "x" then
		DrawImageQuad(nil, x + width * 0.25, y + height * 0.32, x + width * 0.32, y + height * 0.25, x + width * 0.75, y + height * 0.68, x + width * 0.68, y + height * 0.75)
		DrawImageQuad(nil, x + width * 0.68, y + height * 0.25, x + width * 0.75, y + height * 0.32, x + width * 0.32, y + height * 0.75, x + width * 0.25, y + height * 0.68)
	elseif label and label ~= "" then
		local overSize = self.overSizeText or 0
		local font = locked and "UI BOLD" or "UI"
		-- Taller buttons (the reskin's top bar) keep body-sized text, centred.
		local size = math.min(height - 4 + overSize * 2, BUTTON_MAX_TEXT)
		DrawString(x + width / 2, y + (height - size) / 2, "CENTER_X", size, font, label)
	end
	if mouseOver then
		if not noTooltip or self.forceTooltip then
			SetDrawLayer(nil, 100)
			self:DrawTooltip(x, y, width, height, viewPort)
			SetDrawLayer(nil, 0)
		end
		if self.onHover ~= nil then
			return self.onHover()
		end
	end
end

local function dropDownStyle(dropDown)
	if not dropDown:IsEnabled() then
		return BUTTON_STYLES.disabled
	elseif dropDown.dropped or dropDown:IsMouseOver() then
		return BUTTON_STYLES.hover
	end
	return BUTTON_STYLES.normal
end

-- Runs PoB's Draw for a control whose body is two rectangles (border, then fill inset by 1):
-- those two are skipped and a rounded box in `style` is drawn instead. `onRect` sees every
-- other untextured rectangle first (true = handled).
local function drawWithRoundedBody(self, originalDraw, style, onRect, ...)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	theme.box(x, y, width, height, style.fill, style.border, math.min(5, height / 4))
	local drawImage = DrawImage
	DrawImage = function(handle, left, top, w, h, ...)
		if handle == nil then
			local isBorder = left == x and top == y and w == width and h == height
			local isFill = left == x + 1 and top == y + 1 and w == width - 2 and h == height - 2
			if isBorder or isFill or (onRect and onRect(left, top, w, h)) then
				return
			end
		end
		return drawImage(handle, left, top, w, h, ...)
	end
	local ok, result = pcall(originalDraw, self, ...)
	DrawImage = drawImage
	if not ok then
		error(result, 0)
	end
	return result
end

-- PoB's DropDownControl:Draw (different in PoE1 and PoE2) runs as is in a rounded box in the
-- button style; the open list's white border takes the hover border color. The list, arrow
-- and text keep PoB's drawing, recolored by style.lua.
local function wrapDropDownDraw(originalDraw)
	return function(self, viewPort, noTooltip)
		if self.otherDragSource then
			return originalDraw(self, viewPort, noTooltip)
		end
		return drawWithRoundedBody(self, originalDraw, dropDownStyle(self), function(left, _, w, h)
			if left == self:GetPos() and w == self.droppedWidth and h == self.dropHeight + 4 then
				theme.fill(BUTTON_STYLES.hover.border)
			end
		end, viewPort, noTooltip)
	end
end

-- Text fields and lists: a dark well with the button border; brighter on hover or focus.
-- A field's own border color (PoB's borderFunc: a validation hint) is kept.
local FIELD_STYLES = {
	disabled = { fill = "0F1530", border = "2B3760" },
	normal = { fill = "0F1530", border = "3D4B7A" },
	active = { fill = "141C3C", border = "7C8CFF" },
}

local function fieldStyle(control)
	if not control:IsEnabled() then
		return FIELD_STYLES.disabled
	end
	local style = (control.hasFocus or control:IsMouseOver()) and FIELD_STYLES.active or FIELD_STYLES.normal
	if control.borderFunc and not control.hasFocus then
		local r, g, b = control.borderFunc()
		style = { fill = style.fill, border = string.format("%02X%02X%02X", r * 255, g * 255, b * 255) }
	end
	return style
end

local function wrapFieldDraw(originalDraw)
	return function(self, viewPort, ...)
		return drawWithRoundedBody(self, originalDraw, fieldStyle(self), nil, viewPort, ...)
	end
end

-- PoB's settings groups (Assumptions): a card with its title on the top edge.
local function drawSection(self)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	local label = self:GetProperty("label")
	SetDrawLayer(nil, -10)
	theme.box(x, y, width, height, colors.panel, colors.line, 8)
	SetDrawLayer(nil, 0)
	local labelWidth = DrawStringWidth(14, "UI BOLD", label)
	theme.box(x + 8, y - 9, labelWidth + 14, 18, colors.tile, colors.line, 6)
	theme.text(x + 15, y - 7, 14, "UI BOLD", colors.text, label)
end

function controls.apply()
	local button = theme.newControl("ButtonControl", nil, { 0, 0, 10, 10 }, "", function() end)
	local buttonClass = getmetatable(button)
	buttonClass.Draw = drawButton
	local dropDownClass = getmetatable(theme.newControl("DropDownControl", nil, { 0, 0, 10, 10 }, { }, function() end))
	dropDownClass.Draw = wrapDropDownDraw(dropDownClass.Draw)
	local editClass = getmetatable(theme.newControl("EditControl", nil, { 0, 0, 10, 10 }))
	editClass.Draw = wrapFieldDraw(editClass.Draw)
	local listClass = getmetatable(theme.newControl("ListControl", nil, { 0, 0, 10, 10 }, 16, "VERTICAL", false, { }))
	listClass.Draw = wrapFieldDraw(listClass.Draw)
	local checkClass = getmetatable(theme.newControl("CheckBoxControl", nil, { 0, 0, 18 }, "", function() end))
	checkClass.Draw = wrapFieldDraw(checkClass.Draw)
	getmetatable(theme.newControl("SectionControl", nil, { 0, 0, 10, 10 }, "")).Draw = drawSection
end

return controls
