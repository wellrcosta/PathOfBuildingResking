-- The Assumptions tab (PoB's Configuration): PoB's own settings screen (bandit, pantheon,
-- skill options, combat, enemy, map mods, config sets, custom modifiers) on the left, and on
-- the right what the build's numbers assume (buffs, charges, enemy conditions), how much
-- each one changes them, quick on/off, and the other settings that differ from default.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local assumptions = require("reskin.assumptions")
local colors = theme.colors

local tab = { }

local PAD = 18
local SIDE_WIDTH = 380
local GAP = 14
local ROW_HEIGHT = 46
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
	state = { build = build, actions = actions, scroll = 0, switchedOff = { } }
	configTab.Draw = function(self, _, inputEvents)
		local viewport = viewportFunc()
		local area = { x = viewport.x, y = viewport.y, width = viewport.width - SIDE_WIDTH, height = viewport.height }
		return classDraw(self, area, inputEvents)
	end
end

-- Filters PoB's settings screen to one option (an empty search shows them all).
local function showInPoB(build, search)
	local searchControl = build.configTab.controls.search
	if searchControl then
		searchControl:SetText(search or "")
		build.configTab:SelectControl(searchControl)
	end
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
	return { damage = output.CombinedDPS or output.TotalDPS, defense = output.TotalEHP }
end

-- How much an option adds: `with` over `without`, minus one. Infinite values (PoB returns them
-- for some setups): an option that makes a value infinite gives math.huge (shown as such), one
-- whose removal makes it infinite adds nothing.
local function gain(with, without)
	if type(with) ~= "number" or type(without) ~= "number" or with ~= with or without ~= without then
		return 0
	elseif without == math.huge then
		return 0
	elseif with == math.huge then
		return math.huge
	end
	return with > 0 and with / math.max(without, 1) - 1 or 0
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
					damage = gain(entry.base.damage, after.damage),
					defense = gain(entry.base.defense, after.defense),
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
	if damage == math.huge then
		return "makes damage infinite", colors.good
	elseif defense == math.huge then
		return "makes defense infinite", "7FB8FF"
	elseif math.abs(damage) >= math.abs(defense) then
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
	return ui.button(clicks, x, y, "Change", false, function() showInPoB(build, StripEscapes(varData.label)) end)
end

local function drawOption(build, option, entry, x, y, width)
	local controlW = option.varData.type == "check" and 56 or 116
	local text, color = impactText(entry.values[option.varData.var])
	if option.off then
		text, color = "off", colors.faint
	end
	local labelX = x + controlW + 4
	local labelW = x + width - labelX
	local labelH = ui.wrappedHeight(14, "UI BOLD", option.label, labelW, 18)
	local labelRect = { x = labelX, y = y, w = labelW, h = labelH + 21 }
	local hovered = clicks:hovered(labelRect.x, labelRect.y, labelRect.w, labelRect.h)
	ui.wrapped(labelX, y + 1, 14, "UI BOLD", hovered and colors.accentText or colors.text, option.label, labelW, 18)
	theme.text(labelX, y + labelH + 2, 13, "UI", color, text)
	clicks:add(labelRect, function() showInPoB(build, StripEscapes(option.varData.label)) end)
	drawControl(build, option, x, y)
	-- Long labels wrap, so the row grows past its usual height.
	return math.max(ROW_HEIGHT, labelH + 28)
end

local function drawGroup(build, title, options, entry, x, y, width)
	theme.text(x, y, 13, "UI BOLD", colors.faint, title)
	local cy = y + 24
	for _, option in ipairs(options) do
		cy = cy + drawOption(build, option, entry, x, cy, width)
	end
	return cy + 6
end

local function drawSummary(build, assumed, x, y, width)
	local output = build.calcsTab.mainOutput or { }
	local total = output.CombinedDPS or output.TotalDPS or 0
	local without = state.actions.withoutBuffs(build)
	local onCount = 0
	for _, option in ipairs(assumed) do
		onCount = onCount + (option.off and 0 or 1)
	end
	local title = onCount == 0 and "No buffs or conditions assumed" or string.format("Your numbers assume %d %s", onCount, onCount == 1 and "thing" or "things")
	theme.text(x, y, 18, "UI BOLD", colors.text, title)
	y = y + 28
	local line = "With them: " .. theme.esc(colors.text) .. theme.number(total) .. theme.esc(colors.muted) .. " DPS"
	if without and total > 0 then
		line = line .. ". Without: " .. theme.esc(colors.text) .. theme.number(without) .. theme.esc(colors.muted) .. string.format(" (%d%%)", math.floor(without / total * 100 + 0.5))
	end
	y = y + ui.wrapped(x, y, 14, "UI", colors.muted, line, width, 18) + 4
	for _, wrapped in ipairs(theme.wrap(12, "UI", "Keep on only what you keep up while mapping or bossing. Click a name to find it on the left.", width)) do
		theme.text(x, y, 12, "UI", colors.faint, wrapped)
		y = y + 16
	end
	return y + GAP
end

local function drawChanged(build, changed, x, y, width)
	if #changed == 0 then
		return y
	end
	theme.text(x, y, 13, "UI BOLD", colors.faint, "Other settings you changed")
	local cy = y + 24
	for _, option in ipairs(changed) do
		local labelH = ui.wrappedHeight(14, "UI", option.label, width, 18)
		local rect = { x = x - 6, y = cy - 4, w = width + 12, h = labelH + 6 }
		local hovered = clicks:hovered(rect.x, rect.y, rect.w, rect.h)
		ui.wrapped(x, cy, 14, "UI", hovered and colors.accentText or colors.text, option.label, width, 18)
		clicks:add(rect, function() showInPoB(build, StripEscapes(option.varData.label)) end)
		cy = cy + labelH + 6
	end
	return cy + GAP
end

local function drawSide(build, x, y, width, height)
	theme.rect(x, y, width, height, "131A33")
	theme.rect(x, y, 1, height, colors.line)
	local rect = { x = x, y = y, w = width, h = height }
	SetViewport(rect.x, rect.y, rect.w, rect.h)
	clicks:at(rect.x, rect.y, rect)
	local assumed, changed = collect(build)
	local entry = impactEntry(build)
	local inner = width - PAD * 2
	local cy = drawSummary(build, assumed, PAD, 16 - state.scroll, inner)
	local byGroup = { }
	for _, option in ipairs(assumed) do
		byGroup[option.group] = byGroup[option.group] or { }
		table.insert(byGroup[option.group], option)
	end
	for _, group in ipairs(GROUPS) do
		if byGroup[group.id] then
			cy = drawGroup(build, group.title, byGroup[group.id], entry, PAD, cy, inner)
		end
	end
	cy = drawChanged(build, changed, PAD, cy + 4, inner)
	clicks:at(0, 0, nil)
	SetViewport()
	state.rect, state.content = rect, cy + state.scroll
	return assumed
end

function tab.draw(build, viewport)
	if state.build ~= build then
		return
	end
	clicks:reset()
	SetDrawLayer(1, 1)
	local assumed = drawSide(build, viewport.x + viewport.width - SIDE_WIDTH, viewport.y, SIDE_WIDTH, viewport.height)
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
			-- Only clicks on the reskin's own column are taken; the rest reach PoB's screen.
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.rect and ui.inside(state.rect, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.content or 0) - state.rect.h + 20)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
				inputEvents[id] = nil
			end
		end
	end
end

-- Dev aid for POB_DEV_SCRIPT checks: filter PoB's screen like clicking an option's name.
function tab.debugSearch(search)
	showInPoB(state.build, search)
end

return tab
