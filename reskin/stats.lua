-- The Stats tab (PoB's Calcs): every section and row PoB calculates, one section at a time,
-- and for the number you click, PoB's full breakdown (formula lines and every table of
-- modifiers and sources). Everything shown comes from PoB's own calcs data: CalcSections
-- rows, their visibility flags and formats, and a private CalcBreakdownControl.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local sources = require("reskin.sources")
local popover = require("reskin.popover")
local colors = theme.colors
local fontSize = theme.fontSize

local stats = { }

local NAV_WIDTH = 240
local PANEL_WIDTH = 440
local PAD = 20
local ROW_HEIGHT = 26
local LABEL_WIDTH = 210
local NAV_ROW = 26
local HEADER_ROW = 30
local BLOCK_HEADER = 36
local SCROLL_STEP = 60
local SKILL_SECTION = "SkillSelect"
local GROUP_TITLES = { "Offense", "Character", "Defense" }
-- The skill picker and calculation mode sit in the header; only these rows of PoB's
-- "View Skill Details" section stay as rows (lists of buffs, combat buffs and curses).
local HEADER_CONTROL_WIDTH = { mainSocketGroup = 220, mainSkill = 200, mainSkillPart = 180, mode = 150, mainSkillMinion = 160, mainSkillMinionSkill = 180 }

local state = { }
-- Clickable areas, in screen coordinates; each scrolled region clips its own.
local clicks = ui.clicks()

local function actorOf(calcsTab)
	local env = calcsTab.calcsEnv
	return calcsTab.input.showMinion and env.minion or env.player
end

local function findSection(calcsTab, id)
	for _, section in ipairs(calcsTab.sectionList) do
		if section.id == id then
			return section
		end
	end
end

local function headerControls(section)
	local list = { }
	for _, rowData in ipairs(section.subSection[1].data) do
		for _, colData in ipairs(rowData) do
			if colData.control then
				table.insert(list, { label = rowData.label, name = colData.controlName, control = colData.control })
			end
		end
	end
	return list
end

function stats.setup(build)
	local calcsTab = build.calcsTab
	-- The reskin draws this tab; PoB's own layout is not drawn at all.
	calcsTab.Draw = function() end
	state = { build = build, scroll = 0, panelScroll = 0, query = "" }
	state.breakdown = theme.newControl("CalcBreakdownControl", calcsTab)
	state.breakdown.clearDisplayFunc = function() end
	state.host = theme.newControl("ControlHost")
	state.search = theme.newControl("EditControl", nil, { 0, 0, NAV_WIDTH - PAD * 2, 22 }, "", "Find a stat", "%c", 100, function(buf)
		state.query = buf
		state.scroll = 0
	end)
	state.host.controls.search = state.search
	state.skillSection = findSection(calcsTab, SKILL_SECTION)
	state.headerControls = state.skillSection and headerControls(state.skillSection) or { }
	for _, item in ipairs(state.headerControls) do
		state.host.controls[item.name] = item.control
	end
end

-- Rows PoB would show for a section right now, grouped by sub-section.
local function visibleRows(calcsTab, section)
	local blocks = { }
	for _, subSec in ipairs(section.subSection) do
		local rows = { }
		for _, rowData in ipairs(subSec.data) do
			if calcsTab:CheckFlag(rowData) then
				local cols = { }
				for _, colData in ipairs(rowData) do
					if colData.format and not colData.control and calcsTab:CheckFlag(colData) then
						table.insert(cols, colData)
					end
				end
				if #cols > 0 then
					table.insert(rows, { data = rowData, cols = cols })
				end
			end
		end
		if #rows > 0 then
			table.insert(blocks, { subSec = subSec, rows = rows })
		end
	end
	return blocks
end

local function sectionTitle(section)
	return section.subSection[1].label
end

-- Sections that apply to the build, by group, plus how many don't.
local function sectionsByGroup(calcsTab)
	local groups, skipped = { { }, { }, { } }, 0
	for _, section in ipairs(calcsTab.sectionList) do
		local applies = calcsTab:CheckFlag(section) and #visibleRows(calcsTab, section) > 0
		if section.id == SKILL_SECTION then
			table.insert(groups[1], 1, section)
		elseif applies then
			table.insert(groups[section.group] or groups[1], section)
		else
			skipped = skipped + 1
		end
	end
	return groups, skipped
end

local function matches(text, query)
	return text and StripEscapes(text):lower():find(query, 1, true)
end

-- With a search, rows from every section whose label (or section) matches.
local function searchBlocks(calcsTab, query)
	local blocks = { }
	for _, section in ipairs(calcsTab.sectionList) do
		if calcsTab:CheckFlag(section) then
			for _, block in ipairs(visibleRows(calcsTab, section)) do
				local rows = { }
				local sectionHit = matches(block.subSec.label, query)
				for _, row in ipairs(block.rows) do
					if sectionHit or matches(row.data.label, query) then
						table.insert(rows, row)
					end
				end
				if #rows > 0 then
					table.insert(blocks, { subSec = block.subSec, rows = rows })
				end
			end
		end
	end
	return blocks
end

-- Navigation -----------------------------------------------------------------------------

local function drawNav(calcsTab, viewport)
	local x, y = viewport.x, viewport.y
	theme.rect(x, y, NAV_WIDTH, viewport.height, colors.chrome)
	theme.rect(x + NAV_WIDTH - 1, y, 1, viewport.height, colors.line)
	state.search:SetAnchor("TOPLEFT", nil, "TOPLEFT", x + PAD, y + 16)
	local cy = y + 58
	local groups, skipped = sectionsByGroup(calcsTab)
	for index, list in ipairs(groups) do
		if #list > 0 then
			ui.sectionLabel(x + PAD, cy + 7, GROUP_TITLES[index], colors.faint)
			cy = cy + NAV_ROW
			for _, section in ipairs(list) do
				local rect = { x = x + 10, y = cy, w = NAV_WIDTH - 20, h = NAV_ROW }
				local active = state.query == "" and section.id == state.sectionId
				if active then
					theme.rect(rect.x, rect.y, rect.w, rect.h, colors.tile, 6)
					theme.rect(rect.x, rect.y + 5, 2, rect.h - 10, colors.accent, 1)
				elseif clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
					theme.rect(rect.x, rect.y, rect.w, rect.h, colors.raised, 6)
				end
				local title = section.id == SKILL_SECTION and "Skill details" or sectionTitle(section)
				theme.text(rect.x + 10, rect.y + 6, fontSize.body, active and "UI BOLD" or "UI", active and colors.text or colors.muted, title)
				clicks:add(rect, function()
					state.sectionId, state.scroll = section.id, 0
					state.search:SetText("")
					state.query = ""
				end)
				cy = cy + NAV_ROW
			end
			cy = cy + 6
		end
	end
	if skipped > 0 then
		theme.text(x + PAD, cy + 8, fontSize.small, "UI", colors.faint, skipped .. " sections don't apply to this skill")
	end
end

-- Header: PoB's own skill picker and calculation mode, laid out in a wrapping row ----------

local function drawHeader(x, y, width)
	local cx, cy = x, y
	for _, item in ipairs(state.headerControls) do
		local control = item.control
		local controlWidth = HEADER_CONTROL_WIDTH[item.name]
		if controlWidth and control:IsShown() then
			local labelW = theme.width(fontSize.body, "UI", item.label) + 8
			if cx + labelW + controlWidth > x + width then
				cx, cy = x, cy + HEADER_ROW
			end
			theme.text(cx, cy + 5, fontSize.body, "UI", colors.muted, item.label)
			control:SetAnchor("TOPLEFT", nil, "TOPLEFT", cx + labelW, cy)
			control.width, control.height = controlWidth, 20
			cx = cx + labelW + controlWidth + 18
		elseif controlWidth then
			control:SetAnchor("TOPLEFT", nil, "TOPLEFT", -4000, -4000)
		end
	end
	return cy + HEADER_ROW + 4
end

-- Rows -----------------------------------------------------------------------------------

local function selectCell(col, row, block)
	state.cell, state.cellLabel = col, row.data.label
	state.cellGroup = block and block.subSec.label
	state.panelScroll = 0
end

local function cellText(actor, col)
	local ok, text = pcall(formatCalcStr, col.format, actor, col)
	return ok and text or "?"
end

-- Column layout for a block: each column as wide as its widest value. Wide blocks (one
-- column per damage type) get a narrower label column and smaller text.
local function blockLayout(actor, block, width)
	local natural = { }
	for _, row in ipairs(block.rows) do
		for index, col in ipairs(row.cols) do
			natural[index] = math.max(natural[index] or 0, theme.width(fontSize.body, "UI BOLD", cellText(actor, col)) + 18)
		end
	end
	local total = 0
	for _, w in ipairs(natural) do
		total = total + w
	end
	local labelW = #natural > 2 and 150 or LABEL_WIDTH
	local size = fontSize.body
	if total > width - labelW then
		size = fontSize.small
	end
	-- Single values share the row evenly; several columns keep their natural widths, scaled
	-- down together when they still don't fit.
	local free = width - labelW
	local scale = total > free and free / total or 1
	local widths = { }
	for index, w in ipairs(natural) do
		widths[index] = #natural == 1 and free or w * scale
	end
	return { labelW = labelW, widths = widths, size = size }
end

local function drawRow(actor, block, row, layout, x, y, offsetX, offsetY)
	theme.text(x, y + 6, fontSize.body, "UI", colors.muted, row.data.label or "")
	local cx = x + layout.labelW
	for index, col in ipairs(row.cols) do
		local colW = layout.widths[index] or 80
		local rect = { x = cx - 6 + offsetX, y = y + offsetY, w = colW - 4, h = ROW_HEIGHT - 2 }
		local clickable = #col > 0
		local selected = state.cell == col
		if selected then
			theme.box(cx - 6, y, colW - 4, ROW_HEIGHT - 2, colors.tile, colors.accent, 5)
		elseif clickable and clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(cx - 6, y, colW - 4, ROW_HEIGHT - 2, colors.tile, 5)
		end
		theme.text(cx, y + 5 + (fontSize.body - layout.size) / 2, layout.size, "UI BOLD", colors.text, cellText(actor, col))
		if clickable then
			clicks:add(rect, function() selectCell(col, row, block) end)
		end
		cx = cx + colW
	end
end

local function drawBlocks(calcsTab, blocks, x, top, width, offsetX, offsetY)
	local actor = actorOf(calcsTab)
	local y = top
	for _, block in ipairs(blocks) do
		local title = block.subSec.label or ""
		if block.subSec.data.extra then
			local ok, extra = pcall(formatCalcStr, block.subSec.data.extra, actor)
			title = ok and (title .. "   " .. theme.esc(colors.muted) .. StripEscapes(extra)) or title
		end
		-- Each block is a card: a header band with its title, then rows split by thin lines.
		local cardH = BLOCK_HEADER + #block.rows * ROW_HEIGHT + 10
		ui.card(x - 14, y, width + 28, cardH)
		theme.rect(x - 13, y + 1, width + 26, BLOCK_HEADER - 1, colors.tile, 9)
		theme.rect(x - 13, y + BLOCK_HEADER - 8, width + 26, 8, colors.tile)
		theme.rect(x - 13, y + BLOCK_HEADER, width + 26, 1, colors.line)
		theme.text(x, y + 10, fontSize.body, "UI BOLD", colors.text, title)
		y = y + BLOCK_HEADER + 4
		local layout = blockLayout(actor, block, width)
		for index, row in ipairs(block.rows) do
			if index > 1 then
				theme.rect(x, y - 1, width, 1, colors.line)
			end
			drawRow(actor, block, row, layout, x, y, offsetX, offsetY)
			y = y + ROW_HEIGHT
		end
		y = y + 26
	end
	return y
end

local function currentBlocks(calcsTab)
	if state.query ~= "" then
		return searchBlocks(calcsTab, state.query:lower()), "Results for \"" .. state.query .. "\""
	end
	local section = findSection(calcsTab, state.sectionId)
	if not section then
		return { }, ""
	end
	local blocks = visibleRows(calcsTab, section)
	if section.id == SKILL_SECTION then
		return blocks, "Skill details"
	end
	return blocks, sectionTitle(section)
end

local function drawMain(calcsTab, x, y, width, height)
	local blocks, title = currentBlocks(calcsTab)
	theme.text(x + PAD, y + 16, fontSize.title, "UI BOLD", colors.text, title)
	local headerBottom = drawHeader(x + PAD, y + 52, width - PAD * 2)
	local listTop = headerBottom + 4
	local listHeight = y + height - listTop
	state.mainRect = { x = x, y = listTop, w = width, h = listHeight }
	SetViewport(x, listTop, width, listHeight)
	-- Rows scrolled out of the list can't be hovered or clicked.
	clicks:at(0, 0, state.mainRect)
	local bottom = drawBlocks(calcsTab, blocks, PAD + 14, 8 - state.scroll, width - PAD * 2 - 28, x, listTop)
	clicks:at(0, 0, nil)
	SetViewport()
	state.mainContent = bottom + state.scroll
end

-- Breakdown panel --------------------------------------------------------------------------

local function refreshBreakdown(build)
	local revision = build.outputRevision
	if state.breakdownFor == state.cell and state.breakdownRevision == revision then
		return
	end
	state.breakdownFor, state.breakdownRevision = state.cell, revision
	state.breakdown:SetBreakdownData()
	if state.cell then
		local ok, err = pcall(state.breakdown.SetBreakdownData, state.breakdown, state.cell)
		if not ok then
			ConPrintf("Stats breakdown failed: %s", tostring(err))
			state.breakdown.sectionList = { }
		end
	end
end

local function drawTextSection(section, x, y, width)
	for _, line in ipairs(section.lines) do
		for _, wrapped in ipairs(theme.wrap(fontSize.body, "UI", line, width)) do
			theme.text(x, y, fontSize.body, "UI", colors.text, wrapped)
			y = y + 20
		end
	end
	return y + 6
end

local function modLine(row)
	local parts = { }
	for _, value in ipairs({ row.name, row.flags, row.tags, row.source }) do
		if value and value ~= "" then
			table.insert(parts, StripEscapes(tostring(value)))
		end
	end
	return table.concat(parts, " · ")
end

-- PoB's tables (modifiers, gear slots, damage types, reservations...) as one entry per row:
-- the first column in bold, the rest underneath, so any number of columns fits.
local function rowTexts(section, row)
	local first, rest = nil, { }
	for _, col in ipairs(section.colList) do
		local value = row[col.key]
		if value ~= nil and value ~= "" and value ~= false then
			value = StripEscapes(tostring(value))
			if not first then
				first = value
			else
				table.insert(rest, col.label .. " " .. value)
			end
		end
	end
	return first or "", table.concat(rest, " · ")
end

local function drawTableSection(build, section, x, y, width, offsetX, offsetY)
	if section.label then
		theme.text(x, y, fontSize.body, "UI BOLD", colors.text, section.label)
		y = y + 24
	end
	for _, row in ipairs(section.rowList) do
		local headline, detail
		if row.mod then
			headline = (row.displayValue or "") .. "   " .. (row.sourceName or row.source or "")
			detail = modLine(row)
		else
			headline, detail = rowTexts(section, row)
		end
		local detailLines = detail ~= "" and theme.wrap(fontSize.small, "UI", detail, width) or { }
		local height = 22 + #detailLines * 16 + 6
		local target = row.mod and row.mod.source and sources.describe(build, row.mod.source).target
		local rect = { x = x - 8 + offsetX, y = y - 4 + offsetY, w = width + 16, h = height }
		if target and clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(x - 8, y - 4, width + 16, height, colors.tile, 6)
		end
		theme.text(x, y, fontSize.body, "UI BOLD", colors.text, headline)
		local dy = y + 20
		for _, line in ipairs(detailLines) do
			theme.text(x, dy, fontSize.small, "UI", colors.faint, line)
			dy = dy + 16
		end
		if target then
			clicks:add(rect, function() popover.go(build, target) end)
		end
		y = y + height
	end
	if section.footer then
		for _, line in ipairs(theme.wrap(fontSize.small, "UI", StripEscapes(section.footer), width)) do
			theme.text(x, y, fontSize.small, "UI", colors.faint, line)
			y = y + 16
		end
	end
	return y + 12
end

local function drawPanel(build, x, y, width, height)
	theme.rect(x, y, width, height, colors.chrome)
	theme.rect(x, y, 1, height, colors.line)
	local inner = width - PAD * 2
	if not state.cell then
		theme.text(x + PAD, y + 20, fontSize.heading, "UI BOLD", colors.text, "How a number is built")
		for index, line in ipairs(theme.wrap(fontSize.body, "UI", "Click any number to see the calculation behind it and every modifier that feeds it, with where each one comes from.", inner)) do
			theme.text(x + PAD, y + 50 + (index - 1) * 20, fontSize.body, "UI", colors.muted, line)
		end
		return
	end
	state.panelRect = { x = x, y = y, w = width, h = height }
	SetViewport(x, y, width, height)
	clicks:at(0, 0, state.panelRect)
	local cy = 18 - state.panelScroll
	theme.text(PAD, cy, fontSize.body, "UI", colors.faint, state.cellGroup and (state.cellGroup .. ": how it is built") or "How it is built")
	theme.text(PAD, cy + 18, fontSize.title, "UI BOLD", colors.text, state.cellLabel or "")
	cy = cy + 52
	for _, section in ipairs(state.breakdown.sectionList or { }) do
		if section.type == "TEXT" then
			cy = drawTextSection(section, PAD, cy, inner)
		elseif section.type == "TABLE" then
			cy = drawTableSection(build, section, PAD, cy, inner, x, y)
		end
	end
	clicks:at(0, 0, nil)
	SetViewport()
	state.panelContent = cy + state.panelScroll
end

-- Frame ------------------------------------------------------------------------------------

local function defaultSection(calcsTab)
	local groups = sectionsByGroup(calcsTab)
	local first = groups[1][2] or groups[1][1] or groups[2][1]
	return first and first.id
end

function stats.draw(build, viewport)
	local calcsTab = build.calcsTab
	if not calcsTab.calcsEnv or state.build ~= build then
		return
	end
	if state.skillSection then
		state.skillSection:UpdateSize()
	end
	state.sectionId = state.sectionId or defaultSection(calcsTab)
	refreshBreakdown(build)
	clicks:reset()
	SetDrawLayer(1, 0)
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	drawNav(calcsTab, viewport)
	local mainX = viewport.x + NAV_WIDTH
	local mainW = viewport.width - NAV_WIDTH - PANEL_WIDTH
	drawMain(calcsTab, mainX, viewport.y, mainW, viewport.height)
	drawPanel(build, mainX + mainW, viewport.y, PANEL_WIDTH, viewport.height)
	SetDrawLayer(2, 0)
	state.host:DrawControls(main.viewPort)
	SetDrawLayer(5, 0)
end

local function scrollBy(field, contentField, rect, step)
	if not rect then
		return
	end
	local maxScroll = math.max(0, (state[contentField] or 0) - rect.h + 20)
	state[field] = math.max(0, math.min(state[field] + step, maxScroll))
end

local SHORTCUTS = {
	z = function(build)
		build.calcsTab:Undo()
		build.buildFlag = true
	end,
	y = function(build)
		build.calcsTab:Redo()
		build.buildFlag = true
	end,
	f = function()
		state.host:SelectControl(state.search)
	end,
}

function stats.input(build, inputEvents, viewport)
	if state.build ~= build then
		return
	end
	-- PoB's Calcs shortcuts: undo/redo its settings (skill part, stages...), find a stat.
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and IsKeyDown("CTRL") and SHORTCUTS[event.key] then
			SHORTCUTS[event.key](build)
			inputEvents[id] = nil
		end
	end
	state.host:ProcessControlsInput(inputEvents, viewport)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			local step = event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP
			if state.panelRect and ui.inside(state.panelRect, cursorX, cursorY) then
				scrollBy("panelScroll", "panelContent", state.panelRect, step)
			elseif state.mainRect and ui.inside(state.mainRect, cursorX, cursorY) then
				scrollBy("scroll", "mainContent", state.mainRect, step)
			end
			inputEvents[id] = nil
		elseif event.type == "KeyDown" and event.key == "LEFTBUTTON" and clicks:click() then
			inputEvents[id] = nil
		end
	end
end

-- For the global finder (reskin/finder.lua): rows whose label matches, with their value.
function stats.findRows(build, query, limit)
	local calcsTab = build.calcsTab
	local actor = actorOf(calcsTab)
	local found = { }
	for _, section in ipairs(calcsTab.sectionList) do
		if calcsTab:CheckFlag(section) then
			for _, block in ipairs(visibleRows(calcsTab, section)) do
				for _, row in ipairs(block.rows) do
					if #found >= limit then
						return found
					end
					if matches(row.data.label, query) or matches(block.subSec.label, query) then
						table.insert(found, {
							label = StripEscapes(row.data.label),
							group = StripEscapes(block.subSec.label or ""),
							value = StripEscapes(cellText(actor, row.cols[1])),
							sectionId = section.id,
							rowLabel = row.data.label,
						})
					end
				end
			end
		end
	end
	return found
end

-- Opens a section and the breakdown of one of its rows, as clicking the number does.
function stats.open(sectionId, rowLabel)
	state.sectionId, state.scroll = sectionId, 0
	state.query = ""
	state.search:SetText("")
	local section = findSection(state.build.calcsTab, sectionId)
	for _, block in ipairs(section and visibleRows(state.build.calcsTab, section) or { }) do
		for _, row in ipairs(block.rows) do
			if row.data.label == rowLabel then
				selectCell(row.cols[1], row, block)
			end
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks.
stats.debugSelect = stats.open

return stats
