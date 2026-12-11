-- The Notes tab opens as a reader: the build's notes wrapped to the width, with PoB's colour
-- codes applied, headings (short lines ending in ":" or all in one colour), bullets where the
-- text has them, names of gems, uniques, item bases, runes and passives with PoB's tooltip on
-- hover (the build's own gem or item when it has one) and a click that goes to them in the
-- build, links that open in the browser, a Copy button on codes (vendor regexes, build codes,
-- trade strings) and a search that keeps the matching paragraphs. "Edit notes" switches to
-- PoB's own editor.

local focus = require("reskin.focus")
local popover = require("reskin.popover")
local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local notes = { }

local SIZE = fontSize.body
local LINE_HEIGHT = 20
local PARAGRAPH_GAP = 14
local SCROLL_STEP = 72
local COPIED_MS = 1500
local CODE_LENGTH = 200

local SEARCH_WIDTH = 260

local clicks = ui.clicks()
local state = { editing = false, scroll = 0, query = "" }

-- The search field (PoB's EditControl), created on first draw.
local function searchField()
	if not state.host then
		state.host = theme.newControl("ControlHost")
		state.search = theme.newControl("EditControl", nil, { 0, 0, SEARCH_WIDTH, 22 }, "", "Search the notes", "%c", 100, function(buf)
			state.query = buf:lower()
			state.scroll = 0
		end)
		state.host.controls.search = state.search
	end
	return state.search
end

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

local GEM_COLOUR = colors.noteGem
local UNIQUE_COLOUR = colors.noteUnique
local PASSIVE_COLOUR = colors.notePassive
local BASE_COLOUR = colors.noteBase
local RUNE_COLOUR = colors.noteRune
local MIN_NAME_LENGTH = 4
local PASSIVE_TYPES = { Keystone = true, Notable = true }

-- Gem, unique item and passive (keystone, notable) names, longest first, to colour them in the
-- notes and show their tooltip on hover. Passives come from the build's tree.
local knownNames, knownKey

-- What the names depend on: the tree, and whether PoB has finished loading its uniques.
local function namesKey(tree)
	return tostring(tree) .. tostring(main.uniqueDB and main.uniqueDB.loading)
end

local function names(tree)
	if knownNames and knownKey == namesKey(tree) then
		return knownNames
	end
	knownNames, knownKey = { }, namesKey(tree)
	local seen = { }
	local function add(name, colour, kind, ref)
		local key = name:lower()
		if #name >= MIN_NAME_LENGTH and not seen[key] then
			seen[key] = true
			table.insert(knownNames, { key = key, colour = colour, kind = kind, ref = ref })
		end
	end
	for _, gem in pairs(data.gems or { }) do
		if gem.name then
			add(gem.name, GEM_COLOUR, "gem", gem)
			-- PoE1 guides write supports as the game shows them: "Bonechill Support".
			if gem.grantedEffect and gem.grantedEffect.support and not gem.name:find(" Support$") then
				add(gem.name .. " Support", GEM_COLOUR, "gem", gem)
			end
		end
	end
	-- Item bases (how guides name the rares to look for: "Obliterator Bow"). One-word bases are
	-- too often plain words ("Dagger"), except jewels ("Emerald").
	for key, base in pairs(data.itemBases or { }) do
		-- PoB-PoE2 0.25+ keys bases by the game's id; the display name is base.name.
		local name = base.name or key
		if name:find(" ", 1, true) or base.type == "Jewel" then
			add(name, BASE_COLOUR, "base", name)
		end
	end
	for name in pairs(data.itemMods and data.itemMods.Runes or { }) do
		add(name, RUNE_COLOUR, "rune", name)
	end
	for _, item in pairs(main.uniqueDB and main.uniqueDB.list or { }) do
		if item.title then
			add(item.title, UNIQUE_COLOUR, "unique", item)
		end
	end
	for _, node in pairs(tree and tree.nodes or { }) do
		if node.dn and PASSIVE_TYPES[node.type] then
			add(node.dn, PASSIVE_COLOUR, "passive", node)
		end
	end
	table.sort(knownNames, function(a, b) return #a.key > #b.key end)
	return knownNames
end

local function isWordEdge(text, index)
	local char = text:sub(index, index)
	return char == "" or not char:match("[%w']")
end

local function overlaps(marks, first, last)
	for _, mark in ipairs(marks) do
		if first <= mark.last and last >= mark.first then
			return true
		end
	end
	return false
end

-- Where the known names are in a lower-case text: whole words, longest name first.
local function findMarks(lower, tree)
	local marks = { }
	for _, name in ipairs(names(tree)) do
		local from = 1
		while true do
			local first, last = lower:find(name.key, from, true)
			if not first then
				break
			end
			if isWordEdge(lower, first - 1) and isWordEdge(lower, last + 1) and not overlaps(marks, first, last) then
				table.insert(marks, { first = first, last = last, name = name })
			end
			from = last + 1
		end
	end
	return marks
end

-- Colours the gem, unique and passive names in a line, and returns the names found (for their
-- tooltips). A line with its own colour codes (a guide's own highlights) keeps its colours.
local function highlightNames(line, tree)
	local coloured = line:find("^", 1, true) ~= nil
	local marks = findMarks((coloured and StripEscapes(line) or line):lower(), tree)
	table.sort(marks, function(a, b) return a.first > b.first end)
	local found = { }
	for _, mark in ipairs(marks) do
		found[mark.name] = true
		if not coloured then
			line = line:sub(1, mark.first - 1) .. "^x" .. mark.name.colour .. line:sub(mark.first, mark.last) .. "^x" .. colors.text .. line:sub(mark.last + 1)
		end
	end
	return line, found
end

local URL = "https?://[%w%-%._~:/%?#%[%]@!%$&'%(%)%*%+,;=%%]+"

local HEADING_LENGTH = 80
local MAX_CODE_SPACES = 3

-- A short line ending in ":", or one all in one colour (guides colour their section titles).
local function isHeading(line, plain)
	if #plain > HEADING_LENGTH then
		return false
	end
	return plain:match(":$") ~= nil or line:match("^%s*" .. ESCAPE .. "[^%^]+%^?%d?%s*$") ~= nil
end

-- Something to paste elsewhere: a long unbroken string (build code, trade list), a quoted
-- string or a regex ("rint|mov") with few spaces.
local function isCode(plain)
	local spaces = select(2, plain:gsub("%s", ""))
	if #plain > CODE_LENGTH and spaces == 0 then
		return true
	end
	return spaces <= MAX_CODE_SPACES and (plain:match('^".*"$') ~= nil or plain:find("|", 1, true) ~= nil)
end

-- Paragraphs (consecutive non-empty lines); headings and codes are blocks of their own.
local function parseBlocks(text, tree)
	local blocks, current = { }, nil
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("\r", "")
		local plain = StripEscapes(line):match("^%s*(.-)%s*$")
		if plain == "" or plain:match("^%*+$") then
			current = nil
		elseif isHeading(line, plain) then
			table.insert(blocks, { heading = true, plain = { (plain:gsub(":$", "")) } })
			current = nil
		elseif isCode(plain) then
			table.insert(blocks, { code = true, copy = plain, plain = { plain } })
			current = nil
		else
			if not current then
				current = { lines = { }, plain = { } }
				table.insert(blocks, current)
			end
			local item, bullets = line:gsub("^%s*[%-%*•]+%s+", "")
			local highlighted, found = highlightNames(item, tree)
			table.insert(current.lines, { text = highlighted, found = found, bullet = bullets > 0 })
			table.insert(current.plain, plain)
		end
	end
	for _, block in ipairs(blocks) do
		block.search = table.concat(block.plain, "\n"):lower()
	end
	return blocks
end

-- With a search, the blocks containing it, each under its section's heading.
local function visibleBlocks(blocks, query)
	if query == "" then
		return blocks
	end
	local shown, heading = { }, nil
	for _, block in ipairs(blocks) do
		if block.heading then
			heading = block
		elseif block.search:find(query, 1, true) then
			if heading then
				table.insert(shown, heading)
				heading = nil
			end
			table.insert(shown, block)
		end
	end
	return shown
end

-- Screen rows of a block, with the links on each row (positions in plain text).
local BULLET_INDENT = 20

-- Where the line's names sit in one of its rows (a name cut by the wrap has no tooltip).
local function rowNames(plain, found)
	local spans, lower = { }, plain:lower()
	for name in pairs(found) do
		local from = 1
		while true do
			local first, last = lower:find(name.key, from, true)
			if not first then
				break
			end
			table.insert(spans, { first = first, last = last, name = name })
			from = last + 1
		end
	end
	return spans
end

-- Lines written as list items get a bullet and a hanging indent.
local function blockRows(block, width)
	local rows = { }
	for _, line in ipairs(block.lines) do
		local listed = line.bullet
		local wrapped = wrapParagraph(line.text, width - (listed and BULLET_INDENT or 0))
		for index, row in ipairs(wrapped) do
			local links = { }
			local plain = StripEscapes(row)
			for start, url in plain:gmatch("()(" .. URL .. ")") do
				table.insert(links, { start = start, url = url })
			end
			table.insert(rows, {
				text = row, plain = plain, links = links, names = rowNames(plain, line.found),
				bullet = listed and index == 1, indent = listed and BULLET_INDENT or 0,
			})
		end
	end
	return rows
end

local goTo

-- A known name under the cursor: underlined, its tooltip drawn after the text; a click goes to it.
local function drawNameHover(row, x, y)
	for _, span in ipairs(row.names) do
		local nx = x + theme.width(SIZE, "UI", row.plain:sub(1, span.first - 1))
		local nw = theme.width(SIZE, "UI", row.plain:sub(span.first, span.last))
		if clicks:hovered(nx, y - 2, nw, LINE_HEIGHT) then
			theme.rect(nx, y + SIZE + 2, nw, 1, span.name.colour)
			state.hoverName = { name = span.name, x = state.origin.x + nx, y = state.origin.y + y - 2, w = nw, h = LINE_HEIGHT }
		end
		clicks:add({ x = nx, y = y - 2, w = nw, h = LINE_HEIGHT }, function() goTo(state.build, span.name) end)
	end
end

local function drawLinks(row, x, y)
	for _, link in ipairs(row.links) do
		local lx = x + theme.width(SIZE, "UI", row.plain:sub(1, link.start - 1))
		local lw = theme.width(SIZE, "UI", link.url)
		local hovered = clicks:hovered(lx, y - 2, lw, LINE_HEIGHT)
		theme.text(lx, y, SIZE, "UI", hovered and colors.accentText or colors.link, link.url)
		theme.rect(lx, y + SIZE + 2, lw, 1, hovered and colors.accentText or colors.link)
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
	local textX = x
	if not state.editing then
		searchField():SetAnchor("TOPLEFT", nil, "TOPLEFT", x, y + 5)
		textX = x + SEARCH_WIDTH + 14
	end
	local label = state.editing and "Done" or "Edit notes"
	local editW = ui.buttonWidth(label)
	ui.button(clicks, x + width - editW, y, label, state.editing, function()
		state.editing = not state.editing
	end)
	if state.editing then
		return
	end
	local pasteLabel = "Paste a guide"
	local pasteX = x + width - editW - 8 - ui.buttonWidth(pasteLabel)
	ui.button(clicks, pasteX, y, pasteLabel, false, function() pasteGuide(build) end)
	-- The hint shrinks (or takes two lines) to stay left of the buttons.
	local textW = pasteX - 16 - textX
	if state.pasteStatus then
		ui.fitted(textX, y + 8, fontSize.body, "UI", colors.accentText, state.pasteStatus, textW, nil, true)
	else
		ui.fitted(textX, y + 8, fontSize.body, "UI", colors.muted, "Codes (regexes, build codes) have a Copy button. Links open in your browser.", textW, nil, true)
	end
end

local function copyButton(block, x, y)
	local copied = state.copiedBlock == block.copy and state.copiedAt and GetTime() - state.copiedAt < COPIED_MS
	local label = copied and "Copied" or "Copy"
	local bw, bh = ui.buttonWidth(label), theme.metrics.buttonCompact
	ui.drawButton(x - bw, y, bw, bh, label, { primary = not copied })
	clicks:add({ x = x - bw, y = y, w = bw, h = bh }, function()
		Copy(block.copy)
		state.copiedAt, state.copiedBlock = GetTime(), block.copy
	end)
end

-- A long code, shown on one line (cut) with its length and Copy always visible.
local function drawCode(block, x, y, width)
	theme.box(x - 12, y - 6, width + 24, 38, colors.well, colors.line, 6)
	local note = string.format("  (%d characters)", #block.copy)
	local text = ui.fit(fontSize.body, "UI", block.copy, width - 120 - theme.width(fontSize.body, "UI", note))
	theme.text(x, y + 3, fontSize.body, "UI", colors.muted, text)
	theme.text(x + theme.width(fontSize.body, "UI", text), y + 4, fontSize.body, "UI", colors.faint, note)
	copyButton(block, x + width, y)
	return y + 38 + PARAGRAPH_GAP
end

local function drawBlock(block, x, y, width, viewHeight)
	if block.code then
		return drawCode(block, x, y, width)
	end
	if block.heading then
		y = y + 8
		theme.text(x, y, fontSize.title, "UI BOLD", colors.text, block.plain[1])
		return y + 34
	end
	if block.rowsWidth ~= width then
		block.rows, block.rowsWidth = blockRows(block, width), width
	end
	local rows = block.rows
	local height = #rows * LINE_HEIGHT
	if y + height > 0 and y < viewHeight then
		for index, row in ipairs(rows) do
			local ry = y + (index - 1) * LINE_HEIGHT
			if row.bullet then
				theme.rect(x + 5, ry + 8, 6, 6, colors.muted, 3)
			end
			theme.text(x + row.indent, ry, SIZE, "UI", colors.text, row.text)
			drawLinks(row, x + row.indent, ry)
			drawNameHover(row, x + row.indent, ry)
		end
	end
	return y + height + PARAGRAPH_GAP
end

-- The build's own gem when it has it (its level and quality), else the gem at its usual top level.
local function gemInstance(build, gemData)
	for _, group in ipairs(build.skillsTab and build.skillsTab.socketGroupList or { }) do
		for _, gem in ipairs(group.gemList or { }) do
			if gem.gemData == gemData then
				return gem
			end
		end
	end
	return { gemData = gemData, level = gemData.naturalMaxLevel or 20, quality = 0, enabled = true }
end

-- The build's own copy of a unique (its rolls, and no "replacing it" comparison), else PoB's.
local function uniqueItem(build, unique)
	for _, item in pairs(build.itemsTab and build.itemsTab.items or { }) do
		if item.rarity == "UNIQUE" and item.title == unique.title then
			return item
		end
	end
	return unique
end

local gemTooltip

-- A rune or soul core: what it gives in each kind of item.
local function addRuneTooltip(tooltip, runeName)
	tooltip:AddLine(20, colorCodes.CURRENCY .. runeName)
	tooltip:AddSeparator(10)
	local kinds = { }
	for kind in pairs(data.itemMods.Runes[runeName]) do
		table.insert(kinds, kind)
	end
	table.sort(kinds)
	for _, kind in ipairs(kinds) do
		tooltip:AddLine(16, "^7In " .. kind:gsub("^%l", string.upper) .. ":")
		for _, line in ipairs(data.itemMods.Runes[runeName][kind]) do
			tooltip:AddLine(16, colorCodes.MAGIC .. line)
		end
	end
end

-- PoB's own tooltip for the name: the gem's, the item's, the rune's or the passive's.
local function fillTooltip(build, tooltip, name)
	if name.kind == "gem" then
		gemTooltip = gemTooltip or LoadModule("Classes/GemTooltip")
		gemTooltip.AddGemTooltip(tooltip, build, gemInstance(build, name.ref))
	elseif name.kind == "unique" then
		build.itemsTab:AddItemTooltip(tooltip, uniqueItem(build, name.ref))
	elseif name.kind == "base" then
		name.item = name.item or theme.newControl("Item", "Rarity: NORMAL\n" .. name.ref)
		build.itemsTab:AddItemTooltip(tooltip, name.item)
	elseif name.kind == "rune" then
		addRuneTooltip(tooltip, name.ref)
	else
		build.treeTab.viewer:AddNodeTooltip(tooltip, name.ref, build)
	end
end

-- The equipped slot whose item passes `matches`.
local function equippedSlot(build, matches)
	for slotName, slot in pairs(build.itemsTab.slots or { }) do
		local item = build.itemsTab.items[slot.selItemId]
		if item and matches(item) then
			return slotName
		end
	end
end

local function gemGroup(build, gemData)
	for _, group in ipairs(build.skillsTab.socketGroupList or { }) do
		for _, gem in ipairs(group.gemList or { }) do
			if gem.gemData == gemData then
				return { group = group, gem = gem }
			end
		end
	end
end

-- Goes to the name in the build, marked as the "where it comes from" links do: the gem on the
-- Skills tab, the item on the Items tab, the passive centred on the tree. Nothing when the
-- build doesn't have it (the tooltip already says what it is).
function goTo(build, name)
	if name.kind == "passive" then
		return popover.go(build, { view = "TREE", node = build.spec.nodes[name.ref.id] or name.ref })
	elseif name.kind == "gem" then
		local found = gemGroup(build, name.ref)
		if found then
			build.viewMode = "SKILLS"
			focus.set("gem", found)
		end
		return
	end
	local slotName = equippedSlot(build, function(item)
		return (name.kind == "unique" and item.rarity == "UNIQUE" and item.title == name.ref.title)
			or (name.kind == "base" and item.baseName == name.ref)
	end)
	if slotName then
		popover.go(build, { view = "ITEMS", slotName = slotName })
	end
end

local function drawNameTooltip(build)
	local hover = state.hoverName
	if not hover then
		return
	end
	state.tooltip = state.tooltip or theme.newControl("Tooltip")
	if state.tooltip:CheckForUpdate(hover.name, build.outputRevision) then
		local ok, err = pcall(fillTooltip, build, state.tooltip, hover.name)
		if not ok then
			ConPrintf("Notes tooltip for %s: %s", hover.name.key, tostring(err))
			state.tooltip:Clear()
		end
	end
	SetDrawLayer(5, 100)
	state.tooltip:Draw(hover.x, hover.y, hover.w, hover.h, main.viewPort)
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
	theme.box(rect.x, rect.y, rect.w, rect.h, colors.panel, colors.line, theme.radius.card)
	local text = notesText(build)
	if text:match("^%s*$") then
		theme.text(rect.x + 24, rect.y + 24, SIZE, "UI", colors.faint, "No notes yet. Use Edit notes to write some.")
		SetDrawLayer(5, 0)
		return
	end
	SetViewport(rect.x, rect.y + 2, rect.w, rect.h - 4)
	clicks:at(rect.x, rect.y + 2, { x = rect.x, y = rect.y + 2, w = rect.w, h = rect.h - 4 })
	local tree = build.spec and build.spec.tree
	local key = namesKey(tree)
	if state.parsedText ~= text or state.parsedNames ~= key then
		state.parsedText, state.parsedNames, state.blocks = text, key, parseBlocks(text, tree)
	end
	state.origin, state.hoverName, state.build = { x = rect.x, y = rect.y + 2 }, nil, build
	local y = 20 - state.scroll
	local shown = visibleBlocks(state.blocks, state.query)
	if #shown == 0 then
		theme.text(28, y, SIZE, "UI", colors.faint, "Nothing in the notes matches \"" .. state.query .. "\".")
	end
	for _, block in ipairs(shown) do
		y = drawBlock(block, 28, y, rect.w - 56, rect.h)
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.rect, state.content = rect, y + state.scroll + 20
	state.host:DrawControls(main.viewPort)
	drawNameTooltip(build)
	SetDrawLayer(5, 0)
end

function notes.input(inputEvents)
	if state.host and not state.editing then
		state.host:ProcessControlsInput(inputEvents, main.viewPort)
	end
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
