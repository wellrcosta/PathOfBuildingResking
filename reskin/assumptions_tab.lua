-- The Assumptions tab (PoB's Configuration): what the build's numbers assume is happening
-- (buffs, charges, enemy conditions), how much each one changes them, and quick on/off.
-- Every other setting, search, config sets and custom modifiers stay in PoB's own screen,
-- one click away.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local assumptions = require("reskin.assumptions")
local colors = theme.colors

local tab = { }

local PAD = 24
local BACK_BAR = 44
local GAP = 20
local ROW_HEIGHT = 50
local SCROLL_STEP = 60

local configOptions = LoadModule("Modules/ConfigOptions")

-- Groups for the options a build assumes, by what the option is about.
local GROUPS = {
	{ id = "charges", title = "Charges", match = function(label) return label:find("Charge") end },
	{ id = "minions", title = "Minions", match = function(label) return label:find("[Mm]inion") end },
	{ id = "enemy", title = "The enemy", match = function(label, section) return section == "For Effective DPS" or label:find("[Ee]nemy") end },
	{ id = "recent", title = "You, recently", match = function(label) return label:find("[Rr]ecently") end },
	{ id = "other", title = "Buffs and conditions", match = function() return true end },
}

local clicks = ui.clicks()
local state = { }

function tab.setup(build, viewportFunc, actions)
	local configTab = build.configTab
	local classDraw = getmetatable(configTab).Draw
	-- Options switched off here stay listed (with "Off") so they can be switched back on.
	state = { build = build, actions = actions, classic = false, scroll = 0, switchedOff = { } }
	configTab.Draw = function(self, _, inputEvents)
		if state.classic then
			local viewport = viewportFunc()
			local area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
			return classDraw(self, area, inputEvents)
		end
	end
end

function tab.isClassic()
	return state.classic
end

-- Opens PoB's settings screen, filtered to one option when given.
local function openClassic(build, search)
	local searchControl = build.configTab.controls.search
	if searchControl then
		searchControl:SetText(search or "")
	end
	state.classic = true
end

-- Options ------------------------------------------------------------------------------------

local function groupOf(label, section)
	for _, group in ipairs(GROUPS) do
		if group.match(label, section) then
			return group.id
		end
	end
end

local function isRelevant(configTab, varData)
	local control = configTab.varControls[varData.var]
	return not control or control:IsShown()
end

-- Options the numbers assume (turned on, relevant to this build), and other changed settings.
local function collect(build)
	local configTab = build.configTab
	local input = configTab.input
	local assumed, changed = { }, { }
	local section
	for _, varData in ipairs(configOptions) do
		section = varData.section or section
		local value = varData.var and input[varData.var]
		if varData.var and varData.label and isRelevant(configTab, varData) then
			if assumptions.isAssumed(varData, value) then
				local isAssumption = section == "When In Combat" or section == "For Effective DPS"
				local entry = { varData = varData, value = value, section = section, label = assumptions.label(varData, value) }
				if isAssumption then
					entry.group = groupOf(StripEscapes(varData.label), section)
					table.insert(assumed, entry)
					state.switchedOff[varData.var] = nil
				else
					table.insert(changed, entry)
				end
			elseif state.switchedOff[varData.var] then
				table.insert(assumed, {
					varData = varData, value = value, section = section, off = true,
					label = assumptions.label(varData, state.switchedOff[varData.var]),
					group = groupOf(StripEscapes(varData.label), section),
				})
			end
		end
	end
	return assumed, changed
end

local function setInput(build, varData, value)
	local configTab = build.configTab
	configTab.input[varData.var] = value
	local control = configTab.varControls[varData.var]
	if control then
		if varData.type == "check" then
			control.state = value
		elseif control.SetText then
			control:SetText(tostring(value or ""))
		end
	end
	configTab:AddUndoState()
	configTab:BuildModList()
	build.buildFlag = true
end

local function defaultOf(build, varData)
	return build.configTab:GetDefaultState(varData.var, type(build.configTab.input[varData.var]))
end

-- Impact: what turning an option back to its default changes. One option per frame, one
-- calculation pass each, then a full rebuild so PoB's shared calculation state is intact.

local function totals(output)
	return { damage = theme.finite(output.CombinedDPS or output.TotalDPS), defense = theme.finite(output.TotalEHP) }
end

local function impactEntry(build)
	local entry = state.impact
	if not entry or entry.build ~= build or entry.revision ~= build.outputRevision then
		entry = { build = build, revision = build.outputRevision, values = { }, base = totals(build.calcsTab.mainOutput) }
		state.impact = entry
	end
	return entry
end

local function measureNext(build, assumed)
	local entry = impactEntry(build)
	for _, option in ipairs(assumed) do
		local var = option.varData.var
		if entry.values[var] == nil and not option.off then
			local input = build.configTab.input
			local saved, buildFlag = input[var], build.buildFlag
			input[var] = defaultOf(build, option.varData)
			build.configTab:BuildModList()
			local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
			input[var] = saved
			build.configTab:BuildModList()
			build.buildFlag = buildFlag
			entry.values[var] = false
			if ok and env then
				local after = totals(env.player.output)
				entry.values[var] = {
					damage = entry.base.damage > 0 and entry.base.damage / math.max(after.damage, 1) - 1 or 0,
					defense = entry.base.defense > 0 and entry.base.defense / math.max(after.defense, 1) - 1 or 0,
				}
			end
			entry.pending = true
			return
		end
	end
	if entry.pending then
		local buildFlag = build.buildFlag
		build.calcsTab:BuildOutput()
		build.buildFlag = buildFlag
		entry.pending = false
	end
end

local function impactText(value)
	if value == nil then
		return "measuring...", colors.faint
	elseif value == false then
		return "", colors.faint
	end
	local damage, defense = value.damage, value.defense
	if math.abs(damage) < 0.005 and math.abs(defense) < 0.005 then
		return "no change", colors.faint
	end
	if math.abs(damage) >= math.abs(defense) then
		return string.format("%+d%% damage", math.floor(damage * 100 + 0.5)), damage > 0 and colors.good or colors.bad
	end
	return string.format("%+d%% defense", math.floor(defense * 100 + 0.5)), defense > 0 and "7FB8FF" or colors.bad
end

-- Drawing ------------------------------------------------------------------------------------

local function helpText(varData)
	local tooltip = varData.tooltip and StripEscapes(varData.tooltip) or ""
	return (tooltip:match("^[^\n]+") or "")
end

local function drawControl(build, option, x, y)
	local varData = option.varData
	if option.off then
		return ui.button(clicks, x, y, "Off", false, function() setInput(build, varData, state.switchedOff[varData.var]) end)
	elseif varData.type == "check" then
		return ui.button(clicks, x, y, "On", true, function()
			state.switchedOff[varData.var] = option.value
			setInput(build, varData, false)
		end)
	elseif varData.type == "count" or varData.type == "integer" or varData.type == "countAllowZero" or varData.type == "float" then
		local value = tonumber(option.value) or 0
		ui.button(clicks, x, y, "-", false, function() setInput(build, varData, math.max(0, value - 1)) end)
		theme.text(x + 54, y + 7, 15, "UI BOLD", colors.text, tostring(value), "CENTER_X")
		ui.button(clicks, x + 74, y, "+", false, function() setInput(build, varData, value + 1) end)
		return 110
	end
	return ui.button(clicks, x, y, "Change", false, function() openClassic(build, StripEscapes(varData.label)) end)
end

local function drawOption(build, option, entry, x, y, width)
	local controlW = 116
	local text, color = impactText(entry.values[option.varData.var])
	if option.off then
		text, color = "off", colors.faint
	end
	local impactW = 130
	local labelW = width - controlW - impactW - 24
	theme.text(x + controlW, y + 2, 15, "UI BOLD", colors.text, ui.fit(15, "UI BOLD", option.label, labelW))
	local help = helpText(option.varData)
	if help ~= "" then
		theme.text(x + controlW, y + 24, 12, "UI", colors.faint, ui.fit(12, "UI", help, labelW))
	end
	theme.text(x + width, y + 4, 14, "UI BOLD", color, text, "RIGHT_X")
	drawControl(build, option, x, y)
end

local function drawGroupCard(build, title, options, entry, x, y, width)
	local height = 52 + #options * ROW_HEIGHT
	theme.box(x, y, width, height, colors.panel, colors.line, 12)
	theme.text(x + 20, y + 16, 16, "UI BOLD", colors.text, title)
	local cy = y + 50
	for index, option in ipairs(options) do
		drawOption(build, option, entry, x + 20, cy, width - 40)
		if index < #options then
			theme.rect(x + 20, cy + ROW_HEIGHT - 8, width - 40, 1, "222C4D")
		end
		cy = cy + ROW_HEIGHT
	end
	return height
end

local function drawSummary(build, assumed, x, y, width)
	local output = build.calcsTab.mainOutput or { }
	local total = output.CombinedDPS or output.TotalDPS or 0
	local without = state.actions.withoutBuffs(build)
	theme.box(x, y, width, 96, colors.panel, colors.line, 12)
	local onCount = 0
	for _, option in ipairs(assumed) do
		onCount = onCount + (option.off and 0 or 1)
	end
	local title = onCount == 0 and "Your numbers don't assume any buffs or conditions" or string.format("Your numbers assume %d %s happening", onCount, onCount == 1 and "thing is" or "things are")
	theme.text(x + 22, y + 18, 20, "UI BOLD", colors.text, title)
	local line = "With all of them: " .. theme.esc(colors.text) .. theme.number(total) .. theme.esc(colors.muted) .. " damage per second."
	if without and total > 0 then
		line = line .. " Without them: " .. theme.esc(colors.text) .. theme.number(without) .. theme.esc(colors.muted) .. string.format(" (%d%%).", math.floor(without / total * 100 + 0.5))
	end
	theme.text(x + 22, y + 50, 15, "UI", colors.muted, line)
	theme.text(x + 22, y + 72, 13, "UI", colors.faint, "Keep on only what you really keep up while mapping or bossing. Click On to turn one off.")
	local bw = ui.buttonWidth("All settings")
	ui.button(clicks, x + width - bw - 22, y + 18, "All settings", false, function() openClassic(build) end)
	return y + 96 + GAP
end

local function drawChanged(build, changed, x, y, width)
	if #changed == 0 then
		return y
	end
	local height = 52 + #changed * 28
	theme.box(x, y, width, height, colors.panel, colors.line, 12)
	theme.text(x + 20, y + 16, 16, "UI BOLD", colors.text, "Other settings you changed")
	local cy = y + 50
	for _, option in ipairs(changed) do
		local label = option.label
		theme.text(x + 20, cy, 14, "UI", clicks:hovered(x + 10, cy - 4, width - 20, 26) and colors.accentText or colors.text, ui.fit(14, "UI", label, width - 40))
		clicks:add({ x = x + 10, y = cy - 4, w = width - 20, h = 26 }, function() openClassic(build, StripEscapes(option.varData.label)) end)
		cy = cy + 28
	end
	return y + height + GAP
end

-- Cards in two columns, each card going to the shorter column.
local function drawGroups(build, assumed, entry, x, y, width)
	local byGroup = { }
	for _, option in ipairs(assumed) do
		byGroup[option.group] = byGroup[option.group] or { }
		table.insert(byGroup[option.group], option)
	end
	local columns = width >= 900 and 2 or 1
	local colW = (width - GAP * (columns - 1)) / columns
	local heights = { }
	for column = 1, columns do
		heights[column] = y
	end
	for _, group in ipairs(GROUPS) do
		local options = byGroup[group.id]
		if options then
			local column = (columns == 2 and heights[2] < heights[1]) and 2 or 1
			local cardX = x + (column - 1) * (colW + GAP)
			heights[column] = heights[column] + drawGroupCard(build, group.title, options, entry, cardX, heights[column], colW) + GAP
		end
	end
	return math.max(unpack(heights))
end

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, "131A33")
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local w = ui.button(clicks, viewport.x + 20, viewport.y + 6, "< Back to assumptions", false, function() state.classic = false end)
	theme.text(viewport.x + 36 + w, viewport.y + 14, 13, "UI", colors.muted, "PoB's settings: every option, search, config sets and custom modifiers.")
end

function tab.draw(build, viewport)
	if state.build ~= build then
		return
	end
	clicks:reset()
	SetDrawLayer(1, 0)
	if state.classic then
		drawBackBar(viewport)
		SetDrawLayer(5, 0)
		return
	end
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	local assumed, changed = collect(build)
	local entry = impactEntry(build)
	local rect = { x = viewport.x, y = viewport.y, w = viewport.width, h = viewport.height }
	SetDrawLayer(1, 1)
	SetViewport(rect.x, rect.y, rect.w, rect.h)
	clicks:at(rect.x, rect.y, rect)
	local width = viewport.width - PAD * 2
	local y = drawSummary(build, assumed, PAD, PAD - state.scroll, width)
	y = drawGroups(build, assumed, entry, PAD, y, width)
	y = drawChanged(build, changed, PAD, y, width)
	clicks:at(0, 0, nil)
	SetViewport()
	state.rect, state.content = rect, y + state.scroll
	SetDrawLayer(5, 0)
	measureNext(build, assumed)
end

function tab.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			-- Only clicks on the reskin's own buttons are taken; the rest reach PoB (toasts...).
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif not state.classic and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.rect and ui.inside(state.rect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.content or 0) - state.rect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
			end
			inputEvents[id] = nil
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks.
function tab.debugClassic(classic, search)
	if classic then
		openClassic(state.build, search)
	else
		state.classic = false
	end
end

return tab
