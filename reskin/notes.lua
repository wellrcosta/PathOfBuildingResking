-- The Notes tab opens as a reader: the build's notes wrapped to the width, with PoB's colour
-- codes applied, short lines ending in ":" as headings, links that open in the browser, and
-- a Copy button on each block (lines not separated by a blank line), since guides keep vendor
-- regexes, buy lists and trade strings there. "Edit notes" switches to PoB's own editor.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors

local notes = { }

local SIZE = 16
local LINE_HEIGHT = 24
local PARAGRAPH_GAP = 14
local SCROLL_STEP = 72
local COPIED_MS = 1500
local CODE_LENGTH = 200

local clicks = ui.clicks()
local state = { editing = false, scroll = 0 }

local ESCAPE = "%^x%x%x%x%x%x%x"

function notes.editing()
	return state.editing
end

-- The notes text with real colour codes (PoB's "Show Color Codes" stores them escaped).
local function notesText(build)
	local edit = build.notesTab and build.notesTab.controls.edit
	local text = edit and edit.buf or ""
	return (text:gsub("%^_x(%x%x%x%x%x%x)", "^x%1"):gsub("%^_(%d)", "^%1"))
end

local function lastColour(text)
	local colour
	for code in text:gmatch("%^x%x%x%x%x%x%x") do
		colour = code
	end
	for code in text:gmatch("%^%d") do
		colour = code
	end
	return colour
end

-- A word wider than the line is cut into pieces that fit.
local function splitLongWord(word, maxWidth)
	local pieces, current = { }, ""
	for char in word:gmatch(".") do
		if current ~= "" and theme.width(SIZE, "UI", current .. char) > maxWidth then
			table.insert(pieces, current)
			current = char
		else
			current = current .. char
		end
	end
	table.insert(pieces, current)
	return pieces
end

-- One paragraph (a line of the notes) as screen lines; each keeps the colour the previous
-- one ended with, as PoB's editor shows it.
local function wrapParagraph(paragraph, maxWidth)
	local lines, current = { }, ""
	for word in paragraph:gmatch("%S+") do
		local parts = theme.width(SIZE, "UI", StripEscapes(word)) > maxWidth and splitLongWord(word, maxWidth) or { word }
		for _, part in ipairs(parts) do
			local candidate = current == "" and part or current .. " " .. part
			if current ~= "" and theme.width(SIZE, "UI", candidate) > maxWidth then
				table.insert(lines, current)
				current = (lastColour(current) or "") .. part
			else
				current = candidate
			end
		end
	end
	table.insert(lines, current)
	return lines
end

local GEM_COLOUR = "3CC8B4"
local UNIQUE_COLOUR = "E0904A"
local MIN_NAME_LENGTH = 4

-- Gem and unique item names from PoB's data, longest first, to colour them in the notes.
local knownNames

local function names()
	if knownNames then
		return knownNames
	end
	knownNames = { }
	local seen = { }
	local function add(name, colour)
		local key = name:lower()
		if #name >= MIN_NAME_LENGTH and not seen[key] then
			seen[key] = true
			table.insert(knownNames, { key = key, colour = colour })
		end
	end
	for _, gem in pairs(data.gems or { }) do
		if gem.name then
			add(gem.name, GEM_COLOUR)
		end
	end
	for _, list in pairs(data.uniques or { }) do
		for _, raw in ipairs(list) do
			local name = raw:match("^%s*([^\r\n]+)")
			if name then
				add(name, UNIQUE_COLOUR)
			end
		end
	end
	table.sort(knownNames, function(a, b) return #a.key > #b.key end)
	return knownNames
end

local function isWordEdge(text, index)
	local char = text:sub(index, index)
	return char == "" or not char:match("[%w']")
end

-- Colours the gem and unique names in a line (lines with their own colour codes are kept).
local function highlightNames(line)
	if line:find("^", 1, true) then
		return line
	end
	local lower, marks = line:lower(), { }
	for _, name in ipairs(names()) do
		local from = 1
		while true do
			local first, last = lower:find(name.key, from, true)
			if not first then
				break
			end
			local free = isWordEdge(lower, first - 1) and isWordEdge(lower, last + 1)
			for _, mark in ipairs(marks) do
				if first <= mark.last and last >= mark.first then
					free = false
				end
			end
			if free then
				table.insert(marks, { first = first, last = last, colour = name.colour })
			end
			from = last + 1
		end
	end
	table.sort(marks, function(a, b) return a.first > b.first end)
	for _, mark in ipairs(marks) do
		line = line:sub(1, mark.first - 1) .. "^x" .. mark.colour .. line:sub(mark.first, mark.last) .. "^x" .. colors.text .. line:sub(mark.last + 1)
	end
	return line
end

local URL = "https?://[%w%-%._~:/%?#%[%]@!%$&'%(%)%*%+,;=%%]+"

local function isHeading(plain)
	return #plain <= 80 and plain:match(":$") ~= nil
end

-- Blocks of consecutive non-empty lines; a single short line ending in ":" is a heading.
local function parseBlocks(text)
	local blocks, current = { }, nil
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("\r", "")
		local plain = StripEscapes(line):match("^%s*(.-)%s*$")
		if plain == "" or plain:match("^%*+$") then
			current = nil
		else
			if not current then
				current = { lines = { }, plain = { } }
				table.insert(blocks, current)
			end
			local item = line:gsub("^%s*[%-%*•]+%s+", "")
			table.insert(current.lines, highlightNames(item))
			table.insert(current.plain, plain)
		end
	end
	for _, block in ipairs(blocks) do
		block.heading = #block.lines == 1 and isHeading(block.plain[1])
		block.copy = table.concat(block.plain, "\n")
		-- A code to paste somewhere (trade lists, build codes): one long unbroken string.
		block.code = #block.lines == 1 and #block.plain[1] > CODE_LENGTH and not block.plain[1]:find("%s")
	end
	return blocks
end

-- Screen rows of a block, with the links on each row (positions in plain text).
local BULLET_INDENT = 20

-- Lines of a block of several are list items (a bullet and a hanging indent), as guides
-- write them; a single line is a paragraph.
local function blockRows(block, width)
	local rows = { }
	local listed = #block.lines > 1
	for _, line in ipairs(block.lines) do
		local wrapped = wrapParagraph(line, width - (listed and BULLET_INDENT or 0))
		for index, row in ipairs(wrapped) do
			local links = { }
			local plain = StripEscapes(row)
			for start, url in plain:gmatch("()(" .. URL .. ")") do
				table.insert(links, { start = start, url = url })
			end
			table.insert(rows, { text = row, plain = plain, links = links, bullet = listed and index == 1, indent = listed and BULLET_INDENT or 0 })
		end
	end
	return rows
end

local function drawLinks(row, x, y)
	for _, link in ipairs(row.links) do
		local lx = x + theme.width(SIZE, "UI", row.plain:sub(1, link.start - 1))
		local lw = theme.width(SIZE, "UI", link.url)
		local hovered = clicks:hovered(lx, y - 2, lw, LINE_HEIGHT)
		theme.text(lx, y, SIZE, "UI", hovered and colors.accentText or "7CC8FF", link.url)
		theme.rect(lx, y + SIZE + 2, lw, 1, hovered and colors.accentText or "7CC8FF")
		clicks:add({ x = lx, y = y - 2, w = lw, h = LINE_HEIGHT }, function() OpenURL(link.url) end)
	end
end

-- A guide copied from a web page (Mobalytics, a forum post...): added to the end of the notes,
-- where headings and gem / unique names are picked out like the rest.
local function pasteGuide(build)
	local text = Paste()
	local edit = build.notesTab and build.notesTab.controls.edit
	if not edit or not text or not text:match("%S") then
		state.pasteStatus = "The clipboard is empty: select the guide's text in your browser and copy it first."
		return
	end
	text = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("•%s*", "- "):gsub("\n[ \t]+\n", "\n\n"):gsub("\n\n\n+", "\n\n")
	local current = edit.buf or ""
	edit:SetText(current:match("%S") and (current .. "\n\n" .. text) or text)
	state.pasteStatus = "Guide added to the notes."
end

local function drawToolbar(build, x, y, width)
	local label = state.editing and "Done" or "Edit notes"
	local editW = ui.buttonWidth(label)
	ui.button(clicks, x + width - editW, y, label, state.editing, function()
		state.editing = not state.editing
	end)
	if not state.editing then
		local pasteLabel = "Paste a guide"
		ui.button(clicks, x + width - editW - 8 - ui.buttonWidth(pasteLabel), y, pasteLabel, false, function() pasteGuide(build) end)
		if state.pasteStatus then
			theme.text(x, y + 8, 14, "UI", colors.accentText, state.pasteStatus)
			return
		end
	end
	if not state.editing then
		theme.text(x, y + 8, 14, "UI", colors.muted, "Hover a block of text to copy it. Links open in your browser.")
	end
end

-- One block: a heading, or text with a Copy button while hovered; returns the y below it.
local function copyButton(block, x, y)
	local copied = state.copiedBlock == block.copy and state.copiedAt and GetTime() - state.copiedAt < COPIED_MS
	local label = copied and "Copied" or "Copy"
	local bw = theme.width(13, "UI", label) + 20
	theme.box(x - bw, y, bw, 26, copied and "123326" or "3A2C0E", copied and "2F6F66" or colors.accent, 6)
	theme.text(x - bw + 10, y + 5, 13, "UI", copied and colors.good or colors.accentText, label)
	clicks:add({ x = x - bw, y = y, w = bw, h = 26 }, function()
		Copy(block.copy)
		state.copiedAt, state.copiedBlock = GetTime(), block.copy
	end)
end

-- A long code, shown on one line (cut) with its length and Copy always visible.
local function drawCode(block, x, y, width)
	theme.box(x - 12, y - 6, width + 24, 38, "0E1428", colors.line, 6)
	local note = string.format("  (%d characters)", #block.copy)
	local text = ui.fit(14, "UI", block.copy, width - 120 - theme.width(13, "UI", note))
	theme.text(x, y + 3, 14, "UI", colors.muted, text)
	theme.text(x + theme.width(14, "UI", text), y + 4, 13, "UI", colors.faint, note)
	copyButton(block, x + width, y)
	return y + 38 + PARAGRAPH_GAP
end

local function drawBlock(block, x, y, width, viewHeight)
	if block.code then
		return drawCode(block, x, y, width)
	end
	if block.heading then
		y = y + 8
		theme.text(x, y, 19, "UI BOLD", colors.text, block.plain[1])
		return y + 34
	end
	if block.rowsWidth ~= width then
		block.rows, block.rowsWidth = blockRows(block, width - 90), width
	end
	local rows = block.rows
	local height = #rows * LINE_HEIGHT + 12
	if y + height > 0 and y < viewHeight then
		local hovered = clicks:hovered(x - 12, y - 6, width + 24, height)
		if hovered then
			theme.rect(x - 12, y - 6, width + 24, height, colors.tile, 6)
		end
		for index, row in ipairs(rows) do
			local ry = y + (index - 1) * LINE_HEIGHT
			if row.bullet then
				theme.rect(x + 5, ry + 8, 6, 6, colors.muted, 3)
			end
			theme.text(x + row.indent, ry, SIZE, "UI", colors.text, row.text)
			drawLinks(row, x + row.indent, ry)
		end
		if hovered then
			copyButton(block, x + width, y - 2)
		end
	end
	return y + height + PARAGRAPH_GAP
end

function notes.draw(build, area)
	clicks:reset()
	SetDrawLayer(1, 1)
	drawToolbar(build, area.x, area.y, area.width)
	if state.editing then
		SetDrawLayer(5, 0)
		return
	end
	local top = area.y + 44
	local rect = { x = area.x, y = top, w = area.width, h = area.y + area.height - top }
	theme.box(rect.x, rect.y, rect.w, rect.h, colors.panel, colors.line, 10)
	local text = notesText(build)
	if text:match("^%s*$") then
		theme.text(rect.x + 24, rect.y + 24, SIZE, "UI", colors.faint, "No notes yet. Use Edit notes to write some.")
		SetDrawLayer(5, 0)
		return
	end
	SetViewport(rect.x, rect.y + 2, rect.w, rect.h - 4)
	clicks:at(rect.x, rect.y + 2, { x = rect.x, y = rect.y + 2, w = rect.w, h = rect.h - 4 })
	if state.parsedText ~= text then
		state.parsedText, state.blocks = text, parseBlocks(text)
	end
	local y = 20 - state.scroll
	for _, block in ipairs(state.blocks) do
		y = drawBlock(block, 28, y, rect.w - 56, rect.h)
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.rect, state.content = rect, y + state.scroll + 20
	SetDrawLayer(5, 0)
end

function notes.input(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif not state.editing and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.rect and ui.inside(state.rect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.content or 0) - state.rect.h)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
				inputEvents[id] = nil
			end
		end
	end
end

return notes
