-- The build list (PoB's first screen): PoB's own controls (folders, copy, rename, drag and
-- drop, search, sort) laid out as one column with a title, bigger buttons and rows, and an
-- "Import a build" shortcut that opens a new build on the Import / Export tab.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local poe2 = require("reskin.poe2")
local colors = theme.colors
local fontSize = theme.fontSize

local buildlist = { }

local COLUMN_WIDTH = 900
local HALF = COLUMN_WIDTH / 2
local TOP = 28
local ROW_HEIGHT = 24

local clicks = ui.clicks()

local function place(control, point, x, y, width, height)
	if control then
		control:SetAnchor(point, buildlist.anchor, "TOP", x, y)
		control.width = width or control.width
		control.height = height or control.height
	end
end

local function layout(listMode)
	local c = listMode.controls
	buildlist.anchor = listMode.anchor
	place(c.new, "TOPRIGHT", HALF, TOP + 4, 120, 32)
	c.new.label = "New build"
	place(c.searchText, "TOPLEFT", -HALF, TOP + 76, COLUMN_WIDTH - 160 - 8, 24)
	place(c.sort, "TOPRIGHT", HALF, TOP + 76, 160, 24)
	place(c.newFolder, "TOPLEFT", -HALF, TOP + 116, 110, 26)
	for _, name in ipairs({ "open", "copy", "rename", "delete" }) do
		c[name].height = 26
		c[name].width = 76
	end
	local list = c.buildList
	list.y = TOP + 184
	list.height = function()
		return main.screenH - list.y - 16
	end
	list.rowHeight = ROW_HEIGHT
	list.showRowSeparators = true
	listMode.reskinLaidOut = true
end

local function openImport()
	main.reskinNextView = "IMPORT"
	main:SetMode("BUILD", false, "Unnamed build")
end

local function drawHeader(listMode)
	clicks:reset()
	local left = main.screenW / 2 - HALF
	theme.text(left, TOP + 4, fontSize.title, "UI BOLD", colors.text, "Your builds")
	local game = poe2.active() and "Path of Exile 2" or "Path of Exile"
	theme.text(left, TOP + 38, fontSize.body, "UI", colors.muted, game .. " builds, shared with the official Path of Building. Double-click one to open it.")
	local label = "Import a build"
	local x = main.screenW / 2 + HALF - 120 - 8 - ui.buttonWidth(label)
	ui.button(clicks, x, TOP + 8, label, true, openImport)
	local count = #listMode.list
	theme.text(left + COLUMN_WIDTH, TOP + 122, fontSize.body, "UI", colors.faint, count == 1 and "1 entry" or (count .. " entries"), "RIGHT_X")
end

function buildlist.apply()
	local listMode = main.modes.LIST
	local onFrame = listMode.OnFrame
	function listMode:OnFrame(inputEvents)
		if not self.reskinLaidOut and self.controls.buildList then
			layout(self)
		end
		for id, event in ipairs(inputEvents) do
			if event.type == "KeyDown" and event.key == "LEFTBUTTON" and clicks:click() then
				inputEvents[id] = nil
			end
		end
		onFrame(self, inputEvents)
		drawHeader(self)
	end
end

return buildlist
