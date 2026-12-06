-- Restyled drawing for PoB's shared controls. Each override keeps the control's behavior
-- (state, tooltips, hover callbacks) and only changes how it looks. The class tables are
-- reached through a live instance, as PoB keeps them private.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors

local controls = { }

local BUTTON_MAX_TEXT = theme.fontSize.body
-- PoB sizes a control's text from its height (height - 4): 18 px text in a 22 px dropdown.
-- Body text in fields, dropdowns, labels and checkboxes is capped at this size, centred where
-- PoB would put it. Taller text (up to CAPPED_UP_TO) is body text too; above it, headings.
local FIELD_MAX_TEXT = theme.fontSize.body
local CAPPED_UP_TO = 20

local function cappedHeight(height)
	if height > FIELD_MAX_TEXT and height <= CAPPED_UP_TO then
		return FIELD_MAX_TEXT
	end
	return height
end

-- The reskin's button look (ui.lua), so PoB's buttons and the reskin's match.
local BUTTON_STYLES = {
	disabled = ui.BUTTON_STYLES.disabled,
	normal = ui.BUTTON_STYLES.normal,
	hover = ui.BUTTON_STYLES.hover,
	pressed = ui.BUTTON_STYLES.pressed,
	locked = ui.BUTTON_STYLES.primary,
}
local RADIUS = theme.radius.control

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
	theme.box(x, y, width, height, style.fill, style.border, math.min(RADIUS, height / 4))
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
		local font = "UI"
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
	theme.box(x, y, width, height, style.fill, style.border, math.min(RADIUS, height / 4))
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

-- Runs `draw` with body text taller than FIELD_MAX_TEXT drawn, measured and hit-tested at
-- that size. Measuring and hit-testing happen in the same Draw, so the caret stays on the text.
local function withCappedText(draw, ...)
	local drawString, stringWidth, cursorIndex = DrawString, DrawStringWidth, DrawStringCursorIndex
	DrawString = function(left, top, align, height, font, text)
		local capped = cappedHeight(height)
		return drawString(left, top + math.floor((height - capped) / 2), align, capped, font, text)
	end
	DrawStringWidth = function(height, font, text)
		return stringWidth(cappedHeight(height), font, text)
	end
	DrawStringCursorIndex = function(height, font, text, x, y)
		return cursorIndex(cappedHeight(height), font, text, x, y)
	end
	local ok, result = pcall(draw, ...)
	DrawString, DrawStringWidth, DrawStringCursorIndex = drawString, stringWidth, cursorIndex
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
		return withCappedText(drawWithRoundedBody, self, originalDraw, dropDownStyle(self), function(left, _, w, h)
			if left == self:GetPos() and w == self.droppedWidth and h == self.dropHeight + 4 then
				theme.fill(BUTTON_STYLES.hover.border)
			end
		end, viewPort, noTooltip)
	end
end

-- Text fields and lists: a dark well with the button border; lighter on hover, amber while
-- typing. A field's own border color (PoB's borderFunc: a validation hint) is kept.
local FIELD_STYLES = {
	disabled = { fill = colors.well, border = colors.line },
	normal = { fill = colors.well, border = colors.control },
	hover = { fill = colors.well, border = colors.controlHover },
	focus = { fill = colors.well, border = colors.accent },
}

local function fieldStyle(control)
	if not control:IsEnabled() then
		return FIELD_STYLES.disabled
	end
	local style = control.hasFocus and FIELD_STYLES.focus or control:IsMouseOver() and FIELD_STYLES.hover or FIELD_STYLES.normal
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

-- Single-line text fields get capped text; multi-line ones (notes) keep PoB's line height,
-- which their scrolling and caret movement outside Draw rely on.
local function wrapEditDraw(originalDraw)
	local drawField = wrapFieldDraw(originalDraw)
	return function(self, ...)
		if self.lineHeight then
			return drawField(self, ...)
		end
		return withCappedText(drawField, self, ...)
	end
end

local function wrapCappedDraw(originalDraw)
	return function(...)
		return withCappedText(originalDraw, ...)
	end
end

-- Lists (builds, items, gems...): rows without PoB's white outlines. The selected row is
-- amber, the hovered one lighter, alternate rows faintly striped; column headers are tiles.
-- PoB draws each row as an outline (its color says selected / hovered) then a fill.
local function isGray(r, g, b, level)
	return r == g and g == b and math.abs(r - level) < 0.01
end

local function rowFill(outline, r, g, b)
	if r == 0 and g > 0.1 and b == 0 then
		return colors.goodFill -- a drop target while dragging
	elseif isGray(r, g, b, 0.33) or isGray(r, g, b, 0.15) then
		return outline and isGray(outline[1], outline[2], outline[3], 0.8) and colors.raised or colors.accentFill
	elseif isGray(r, g, b, 0.05) then
		return colors.panel
	end
end

local function wrapListDraw(originalDraw)
	local drawField = wrapFieldDraw(originalDraw)
	return function(self, ...)
		local rowHeight = self.rowHeight
		local setDrawColor, drawImage = SetDrawColor, DrawImage
		local color, outline = { 1, 1, 1, 1 }, nil
		SetDrawColor = function(r, g, b, a)
			if type(r) == "number" then
				color = { r, g, b, a or 1 }
			end
			return setDrawColor(r, g, b, a)
		end
		DrawImage = function(handle, left, top, w, h, ...)
			if handle ~= nil or not rowHeight then
				return drawImage(handle, left, top, w, h, ...)
			end
			-- Column headers (outline 18 px at top 1, fill 16 px at top 2) only exist with colLabels:
			-- with 20 px rows, the first row's fill is also 18 px at top 1.
			local header = self.colLabels
			if h == rowHeight or (header and h == 18 and top == 1) then
				outline = color -- a row's (or column header's) outline: dropped
				return
			end
			local fill
			if h == rowHeight - 2 then
				fill = rowFill(outline, color[1], color[2], color[3])
				top, h = top - 1, rowHeight
			elseif header and h == 16 and top == 2 then
				fill, top, h = colors.tile, 1, 18
			else
				return drawImage(handle, left, top, w, h, ...)
			end
			if fill then
				theme.rect(left, top, w, h, fill, 4)
				setDrawColor(color[1], color[2], color[3], color[4])
			end
		end
		local ok, result = pcall(withCappedText, drawField, self, ...)
		SetDrawColor, DrawImage = setDrawColor, drawImage
		if not ok then
			error(result, 0)
		end
		return result
	end
end

-- PoB's checkboxes: the shared check look (amber when on). PoB still draws the label and
-- the tooltip; only its box and check mark are swapped (image checkboxes stay PoB's).
local function drawCheckBox(self, x, y, size)
	local enabled = self:IsEnabled()
	local hovered = enabled and self:IsMouseOver()
	local border = (enabled and self.state) and colors.accent or hovered and colors.controlHover or colors.control
	local fill = not enabled and colors.chrome or self.state and colors.accentFill or colors.well
	theme.box(x, y, size, size, fill, border, 4)
	if self.state then
		local textSize = math.min(theme.fontSize.body, size - 4)
		theme.text(x + size / 2, y + (size - textSize) / 2, textSize, "UI BOLD", enabled and colors.accentText or colors.disabled, "\226\156\147", "CENTER_X")
	end
end

local function wrapCheckDraw(originalDraw)
	return function(self, ...)
		if self.checkImage then
			return originalDraw(self, ...)
		end
		local x, y = self:GetPos()
		local size = self.width
		drawCheckBox(self, x, y, size)
		local drawImage, drawCheckMark = DrawImage, main.DrawCheckMark
		DrawImage = function(handle, left, top, w, h, ...)
			local isBox = handle == nil and ((left == x and top == y and w == size) or (left == x + 1 and top == y + 1 and w == size - 2))
			if not isBox then
				return drawImage(handle, left, top, w, h, ...)
			end
		end
		main.DrawCheckMark = function() end
		local ok, result = pcall(originalDraw, self, ...)
		DrawImage, main.DrawCheckMark = drawImage, drawCheckMark
		if not ok then
			error(result, 0)
		end
		return result
	end
end

-- PoB's dialogs (save, options, about, confirmations...): a card with its title in a band at
-- the top edge, like the reskin's cards. PoB places the title box over the top edge.
local function drawPopup(self, viewPort)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	theme.box(x, y, width, height, colors.panel, colors.control, theme.radius.dialog)
	local title = StripEscapes(self:GetProperty("title") or ""):upper()
	if title ~= "" then
		local size = theme.fontSize.cardTitle
		local titleW = DrawStringWidth(size, "UI BOLD", title) + 24
		local titleX = x + math.floor((width - titleW) / 2)
		theme.box(titleX, y - 12, titleW, 24, colors.tile, colors.control, theme.radius.control)
		theme.text(titleX + 12, y - 7, size, "UI BOLD", colors.text, title)
	end
	if self.scrollBarFunc then
		self.scrollBarFunc()
	end
	if self.resizeFunc then
		self.resizeFunc()
	end
	self:DrawControls(viewPort)
end

-- The Options dialog's section bands ("Application options"...): a divider under the title.
-- The title is a separate label that may draw first, so the band must not cover it.
local function drawSectionBand(self)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	theme.rect(x, y + height - 1, width, 1, colors.divider)
end

-- PoB's settings groups (Assumptions): a card with its title on the top edge.
local function drawSection(self)
	local x, y = self:GetPos()
	local width, height = self:GetSize()
	local label = self:GetProperty("label")
	SetDrawLayer(nil, -10)
	theme.box(x, y, width, height, colors.panel, colors.line, theme.radius.card)
	SetDrawLayer(nil, 0)
	-- Titled like the reskin's cards: uppercase, on the top edge.
	label = StripEscapes(label):upper()
	local size = theme.fontSize.small
	local labelWidth = DrawStringWidth(size, "UI BOLD", label)
	theme.box(x + 10, y - 9, labelWidth + 16, 18, colors.tile, colors.line, theme.radius.control)
	theme.text(x + 18, y - 6, size, "UI BOLD", colors.text, label)
end

function controls.apply()
	local button = theme.newControl("ButtonControl", nil, { 0, 0, 10, 10 }, "", function() end)
	local buttonClass = getmetatable(button)
	buttonClass.Draw = drawButton
	local dropDownClass = getmetatable(theme.newControl("DropDownControl", nil, { 0, 0, 10, 10 }, { }, function() end))
	dropDownClass.Draw = wrapDropDownDraw(dropDownClass.Draw)
	local editClass = getmetatable(theme.newControl("EditControl", nil, { 0, 0, 10, 10 }))
	editClass.Draw = wrapEditDraw(editClass.Draw)
	local listClass = getmetatable(theme.newControl("ListControl", nil, { 0, 0, 10, 10 }, 16, "VERTICAL", false, { }))
	listClass.Draw = wrapListDraw(listClass.Draw)
	local checkClass = getmetatable(theme.newControl("CheckBoxControl", nil, { 0, 0, 18 }, "", function() end))
	checkClass.Draw = wrapCappedDraw(wrapCheckDraw(checkClass.Draw))
	-- A label's width (for what is anchored after it) stays PoB's: right-aligned labels keep
	-- their place, left-aligned ones leave a little more room after them.
	local labelClass = getmetatable(theme.newControl("LabelControl", nil, { 0, 0, 0, 16 }, ""))
	labelClass.Draw = wrapCappedDraw(labelClass.Draw)
	getmetatable(theme.newControl("SectionControl", nil, { 0, 0, 10, 10 }, "")).Draw = drawSection
	getmetatable(theme.newControl("PopupDialog", 10, 10, "", { })).Draw = drawPopup
	getmetatable(theme.newControl("RectangleOutlineControl", nil, { 0, 0, 10, 10 }, { 1, 1, 1 }, 1)).Draw = drawSectionBand
	-- The folder path over the builds list: a field, its folders PoB's (restyled) buttons.
	local pathClass = getmetatable(theme.newControl("PathControl", nil, { 0, 0, 10, 10 }, "", "", function() end))
	pathClass.Draw = wrapFieldDraw(pathClass.Draw)
end

return controls
