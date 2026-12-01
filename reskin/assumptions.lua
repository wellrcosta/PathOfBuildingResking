-- Configuration options a build's numbers silently depend on: buffs, charges and enemy
-- conditions turned on in PoB's Configuration tab. Shared by the overview ("This number
-- assumes") and the guide comparison ("The guide counts buffs you have turned off").

local assumptions = { }

local configOptions = LoadModule("Modules/ConfigOptions")
local MAX_LABELS = 12

-- Config sections holding buffs, charges and enemy conditions: the things a damage number
-- silently depends on. Other sections are build settings (bandit, pantheon, calc modes).
local ASSUMPTION_SECTIONS = { ["When In Combat"] = true, ["For Effective DPS"] = true }

local QUESTION_PREFIXES = {
	{ "^Do you use ", "" },
	{ "^Do you have ", "" },
	{ "^Are you ", "" },
	{ "^Is the enemy ", "Enemy " },
	{ "^Is your ", "Your " },
	{ "^Is ", "" },
}

-- "Do you use Power Charges?" -> "Power Charges"; non-checkbox options show their value.
function assumptions.label(varData, value)
	local label = StripEscapes(varData.label):gsub("[%?:]%s*$", "")
	for _, prefix in ipairs(QUESTION_PREFIXES) do
		label = label:gsub(prefix[1], prefix[2])
	end
	if varData.type == "check" then
		return label
	end
	if varData.type == "list" then
		local list = varData.list or { }
		for _, item in ipairs(list) do
			if item.val == value then
				return label .. ": " .. StripEscapes(tostring(item.label))
			end
		end
		-- A value PoB no longer lists (from an older version): PoB shows its default.
		local default = list[varData.defaultIndex or 1]
		if default then
			return label .. ": " .. StripEscapes(tostring(default.label))
		end
	end
	return label .. ": " .. tostring(value)
end

function assumptions.isAssumed(varData, value)
	if value == nil or value == false or value == 0 or value == "" or varData.type == "text" then
		return false
	end
	-- Calculation modes ("Repeat Mode: Average") are settings, not things you keep up in game.
	if StripEscapes(varData.label):match("[Mm]ode%s*[%?:]?%s*$") then
		return false
	end
	if value == varData.defaultState then
		return false
	end
	if varData.type == "list" and varData.list then
		local default = varData.list[varData.defaultIndex or 1]
		if default and default.val == value then
			return false
		end
	end
	return true
end

-- Labels of the options turned on in a build, checkboxes first, capped for display.
function assumptions.labels(build)
	local input = build.configTab and build.configTab.input or { }
	local labels = { }
	local section
	for _, varData in ipairs(configOptions) do
		section = varData.section or section
		if ASSUMPTION_SECTIONS[section] and varData.var and varData.label and assumptions.isAssumed(varData, input[varData.var]) then
			table.insert(labels, assumptions.label(varData, input[varData.var]))
		end
	end
	-- Buffs and conditions (checkboxes) read first; counts and choices after.
	local checks, others = { }, { }
	for _, label in ipairs(labels) do
		table.insert(label:find(": ", 1, true) and others or checks, label)
	end
	labels = checks
	for _, label in ipairs(others) do
		table.insert(labels, label)
	end
	if #labels > MAX_LABELS then
		local extra = #labels - MAX_LABELS
		labels = { unpack(labels, 1, MAX_LABELS) }
		table.insert(labels, "and " .. extra .. " more")
	end
	return labels
end

-- Every assumption option with its section, for comparing two builds' inputs.
function assumptions.options()
	local list = { }
	local section
	for _, varData in ipairs(configOptions) do
		section = varData.section or section
		if ASSUMPTION_SECTIONS[section] and varData.var and varData.label then
			table.insert(list, varData)
		end
	end
	return list
end

-- Recalculates the build with some config inputs changed ({ [var] = value }, false/nil to turn
-- off), passes the output to read(), then restores the inputs. Returns read()'s result, or
-- nil and the error. The build is always restored, even when the calculation fails.
function assumptions.withInputs(build, changes, read)
	local input = build.configTab.input
	-- Rebuilding the config mod list flags the build for a full recalculation. The build ends
	-- up exactly as it was, so keep the flag as it was too: otherwise the overview, which
	-- measures again after every recalculation, would trigger one on every frame.
	local buildFlag = build.buildFlag
	local saved = { }
	for var, value in pairs(changes) do
		saved[var] = { value = input[var] }
		input[var] = value
	end
	-- Full rebuilds on both sides: a lone calcs.buildOutput pass is cheaper but leaves shared
	-- state (node mod lists, active skills) out of sync with PoB's misc calculator, which
	-- item tooltips and the overview's gear values rely on.
	local ok, result = pcall(function()
		build.configTab:BuildModList()
		build.calcsTab:BuildOutput()
		return read(build.calcsTab.mainOutput)
	end)
	for var, entry in pairs(saved) do
		input[var] = entry.value
	end
	build.configTab:BuildModList()
	build.calcsTab:BuildOutput()
	build.buildFlag = buildFlag
	if ok then
		return result
	end
	return nil, result
end

-- Changes that untick every buff and condition checkbox currently on in the build. Counts and
-- choices are kept: PoB's option code expects numbers there.
function assumptions.allOff(build)
	local input = build.configTab.input
	local changes = { }
	for _, varData in ipairs(assumptions.options()) do
		if varData.type == "check" and assumptions.isAssumed(varData, input[varData.var]) then
			changes[varData.var] = false
		end
	end
	return changes
end

return assumptions
