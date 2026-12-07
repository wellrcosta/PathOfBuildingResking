-- App-wide restyle of PoB's own UI, without touching its layout code:
-- - solid fills drawn in PoB's UI grays (backgrounds, borders, hover) map onto the reskin's
--   graphite palette (palette.lua). Image tints and text colors are left alone, so tree art,
--   item art and PoB's color-coded text look exactly as before.
-- - PoB's "VAR" / "VAR BOLD" text uses the reskin's TrueType UI font. It is about 12%
--   narrower at the same line height, so nothing that PoB sized for "VAR" overflows.

local style = { }

local palette = require("reskin.palette")

-- Red, green, blue (0..255) of a palette color.
local function rgb(hex)
	return tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
end

-- Gray level (0..1) -> palette color, linearly interpolated. Grays above the last stop
-- (light text-like fills, white) are not remapped.
local GRAY_STOPS = {
	{ 0.00, rgb(palette.ground) },
	{ 0.05, rgb(palette.chrome) },
	{ 0.10, rgb(palette.panel) },
	{ 0.20, rgb(palette.tile) },
	{ 0.33, rgb(palette.divider) },
	{ 0.50, rgb(palette.controlHover) },
	{ 0.66, rgb(palette.faint) },
	{ 0.75, rgb(palette.muted) },
}
local MAX_GRAY = GRAY_STOPS[#GRAY_STOPS][1] + 0.001

local FONT_MAP = { ["VAR"] = "UI", ["VAR BOLD"] = "UI BOLD" }

local function paletteFor(gray)
	for i = 2, #GRAY_STOPS do
		local low, high = GRAY_STOPS[i - 1], GRAY_STOPS[i]
		if gray <= high[1] + 0.0005 then
			local t = math.max(0, math.min(1, (gray - low[1]) / (high[1] - low[1])))
			return (low[2] + (high[2] - low[2]) * t) / 255, (low[3] + (high[3] - low[3]) * t) / 255, (low[4] + (high[4] - low[4]) * t) / 255
		end
	end
end

-- Exposed for tests: the fill color a PoB gray turns into, or nil when it stays as is.
-- PoB draws its layout dividers (top bar edge, sidebar edge, tree bottom bar) in 0.85 gray.
local DIVIDER_GRAY = 0.85
local DIVIDER = { rgb(palette.divider) }
for index = 1, 3 do
	DIVIDER[index] = DIVIDER[index] / 255
end

function style.mapGray(r, g, b)
	if type(r) ~= "number" or r ~= g or r ~= b then
		return nil
	end
	if math.abs(r - DIVIDER_GRAY) < 0.001 then
		return DIVIDER[1], DIVIDER[2], DIVIDER[3]
	end
	if r < 0 or r > MAX_GRAY then
		return nil
	end
	return paletteFor(r)
end

function style.apply()
	local rawSetDrawColor, rawDrawImage, rawDrawImageQuad = SetDrawColor, DrawImage, DrawImageQuad
	local rawDrawString, rawDrawStringWidth, rawDrawStringCursorIndex = DrawString, DrawStringWidth, DrawStringCursorIndex

	-- The color PoB asked for, kept so fills can be remapped at draw time.
	local current = { 1, 1, 1, 1 }
	-- Set while a tooltip draws: its fills are drawn opaque.
	local opaqueFills = false

	function SetDrawColor(r, g, b, a)
		if type(r) == "number" then
			current[1], current[2], current[3], current[4] = r, g, b, a or 1
		else
			current[1] = nil -- escape-string colors are never UI grays
		end
		return rawSetDrawColor(r, g, b, a)
	end

	local function withFillColor(draw, handle, ...)
		local mr, mg, mb
		if handle == nil and current[1] then
			mr, mg, mb = style.mapGray(current[1], current[2], current[3])
		end
		if not mr then
			return draw(handle, ...)
		end
		rawSetDrawColor(mr, mg, mb, opaqueFills and 1 or current[4])
		draw(handle, ...)
		rawSetDrawColor(current[1], current[2], current[3], current[4])
	end

	function DrawImage(handle, ...)
		return withFillColor(rawDrawImage, handle, ...)
	end

	function DrawImageQuad(handle, ...)
		return withFillColor(rawDrawImageQuad, handle, ...)
	end

	function DrawString(left, top, align, height, font, text)
		return rawDrawString(left, top, align, height, FONT_MAP[font] or font, text)
	end

	function DrawStringWidth(height, font, text)
		return rawDrawStringWidth(height, FONT_MAP[font] or font, text)
	end

	function DrawStringCursorIndex(height, font, text, x, y)
		return rawDrawStringCursorIndex(height, FONT_MAP[font] or font, text, x, y)
	end

	-- PoB shades its tooltips (items, passives, gems...) at 85% opacity, which lets the screen
	-- behind show through. What appears on hover must read clearly, so it is drawn opaque.
	-- PoB draws them on its own layer (0), under the reskin's cards (layer 1 and up): they are
	-- lifted to TOOLTIP_LAYER, still under the reskin's dialogs (which draw their tooltips
	-- on their own, higher layer).
	local TOOLTIP_LAYER = 9
	local tooltipClass = common.classes.Tooltip
	local rawTooltipDraw = tooltipClass and tooltipClass.Draw
	if rawTooltipDraw then
		tooltipClass.Draw = function(...)
			local subLayer, layer = GetDrawLayer()
			layer = layer or 0
			if layer < TOOLTIP_LAYER then
				SetDrawLayer(TOOLTIP_LAYER, subLayer)
			end
			opaqueFills = true
			local results = { pcall(rawTooltipDraw, ...) }
			opaqueFills = false
			SetDrawLayer(layer, subLayer)
			if not results[1] then
				error(results[2], 0)
			end
			return unpack(results, 2)
		end
	end

	local r, g, b = rgb(palette.ground)
	SetClearColor(r / 255, g / 255, b / 255)
end

return style
