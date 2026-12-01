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

function controls.apply()
	local button = theme.newControl("ButtonControl", nil, { 0, 0, 10, 10 }, "", function() end)
	local buttonClass = getmetatable(button)
	buttonClass.Draw = drawButton
end

return controls
