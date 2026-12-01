-- Notes and Party keep PoB's own screen (an editor, and pasting other players' codes), inside
-- the reskin's frame: a header that says what the tab is for, and some room around it.

local theme = require("reskin.theme")
local colors = theme.colors

local framed = { }

local PAD = 24
local HEADER = 96

local HEADERS = {
	NOTES = {
		title = "Notes",
		text = "Anything you want to remember about this build, saved with it. The colour buttons insert PoB's colour codes for the selected text.",
	},
	PARTY = {
		title = "Party",
		text = "Count the auras, warcries, curses and buffs of the people you play with: paste their build code (exported with \"Export Support\" on) and import it. What you import counts towards your numbers.",
	},
}

local TAB_FIELDS = { NOTES = "notesTab", PARTY = "partyTab" }

local function contentArea(viewport)
	return { x = viewport.x + PAD, y = viewport.y + HEADER, width = viewport.width - PAD * 2, height = viewport.height - HEADER - PAD }
end

function framed.setup(build, viewportFunc)
	for _, field in pairs(TAB_FIELDS) do
		local tab = build[field]
		if tab then
			local classDraw = getmetatable(tab).Draw
			tab.Draw = function(self, _, inputEvents)
				return classDraw(self, contentArea(viewportFunc()), inputEvents)
			end
		end
	end
end

function framed.handles(view)
	return HEADERS[view] ~= nil
end

function framed.draw(view, viewport)
	local header = HEADERS[view]
	SetDrawLayer(1, 0)
	theme.rect(viewport.x, viewport.y, viewport.width, HEADER - 12, colors.ground)
	theme.text(viewport.x + PAD, viewport.y + 18, 22, "UI BOLD", colors.text, header.title)
	local lines = theme.wrap(14, "UI", header.text, viewport.width - PAD * 2)
	for index, line in ipairs(lines) do
		if index <= 2 then
			theme.text(viewport.x + PAD, viewport.y + 48 + (index - 1) * 19, 14, "UI", colors.muted, line)
		end
	end
	SetDrawLayer(5, 0)
end

return framed
