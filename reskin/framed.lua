-- Notes, Party and Side by side keep PoB's own screen (an editor, pasting other players' codes,
-- another build next to yours), inside the reskin's frame: a header that says what the tab is
-- for, and some room around it. Party's controls also sit on a card.

local theme = require("reskin.theme")
local notes = require("reskin.notes")
local colors = theme.colors
local fontSize = theme.fontSize

local framed = { }

local PAD = 24
local HEADER = 96

local HEADERS = {
	NOTES = {
		title = "Notes",
		text = "What the build's author (or you) wrote about it: levelling steps, regexes, buy lists. Saved with the build.",
	},
	PARTY = {
		title = "Party",
		text = "Count the auras, warcries, curses and buffs of the people you play with: paste their build code (exported with \"Export Support\" on) and import it. What you import counts towards your numbers.",
		card = true,
	},
	COMPARE = {
		title = "Side by side",
		text = "Another build next to yours, line by line: import it (a build code or link, or one of your saved builds), then look through its tree, skills, items and numbers.",
	},
}

local TAB_FIELDS = { NOTES = "notesTab", PARTY = "partyTab", COMPARE = "compareTab" }

local NOTES_TOOLBAR = 44

function framed.contentArea(viewport)
	return { x = viewport.x + PAD, y = viewport.y + HEADER, width = viewport.width - PAD * 2, height = viewport.height - HEADER - PAD }
end

function framed.setup(build, viewportFunc)
	for view, field in pairs(TAB_FIELDS) do
		local tab = build[field]
		if tab then
			local classDraw = getmetatable(tab).Draw
			tab.Draw = function(self, _, inputEvents)
				local area = framed.contentArea(viewportFunc())
				if view == "NOTES" then
					-- Notes open in the reskin's reader (reskin/notes.lua); PoB's editor on request.
					if not notes.editing() then
						return
					end
					area.y, area.height = area.y + NOTES_TOOLBAR, area.height - NOTES_TOOLBAR
				end
				return classDraw(self, area, inputEvents)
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
	theme.text(viewport.x + PAD, viewport.y + 18, fontSize.title, "UI BOLD", colors.text, header.title)
	local lines = theme.wrap(fontSize.body, "UI", header.text, viewport.width - PAD * 2)
	for index, line in ipairs(lines) do
		if index <= 2 then
			theme.text(viewport.x + PAD, viewport.y + 48 + (index - 1) * 19, fontSize.body, "UI", colors.muted, line)
		end
	end
	if header.card then
		-- Under PoB's controls (drawn on layer 0, sublayer 0).
		SetDrawLayer(0, -1)
		local area = framed.contentArea(viewport)
		theme.box(area.x - 12, area.y - 12, area.width + 24, area.height + 24, colors.panel, colors.line, theme.radius.card)
	end
	SetDrawLayer(5, 0)
end

return framed
