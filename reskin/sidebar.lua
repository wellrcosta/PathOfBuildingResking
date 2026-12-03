-- Sidebar stat list: PoB's list is ~40 equal-looking lines in groups separated by blank
-- spacer lines. This adds a title above each group, named after what the group shows, so the
-- list reads as sections. PoB still builds the list; only titles are inserted afterwards.

local theme = require("reskin.theme")

local sidebar = { }

local TITLE_COLOR = theme.esc("accent")

-- First matching rule names the group; checked against the group's labels, in order.
local GROUP_TITLES = {
	{ "Minion", "Minion" },
	{ "DPS", "Offense" },
	{ "Average Hit", "Offense" },
	{ "Average Damage", "Offense" },
	{ "Attack Rate", "Offense" },
	{ "Cast Rate", "Offense" },
	{ "Mana Cost", "Skill cost" },
	{ "Life Cost", "Skill cost" },
	{ "Strength", "Attributes" },
	{ "Effective Hit Pool", "Survivability" },
	{ "Max Hit", "Survivability" },
	{ "Total Life", "Life" },
	{ "Total Mana", "Mana" },
	{ "Spirit", "Spirit" },
	{ "Energy Shield", "Energy shield" },
	{ "Ward", "Ward" },
	{ "Rage", "Rage" },
	{ "Net Regen", "Recovery" },
	{ "Evasion", "Evasion" },
	{ "Armour", "Armour" },
	{ "Block", "Block" },
	{ "Suppression", "Spell suppression" },
	{ "Resistance", "Resistances" },
	{ "Movement Speed", "Movement" },
}

local function isSpacer(line)
	return line[1] == nil
end

local function groupTitle(lines, first, last)
	for _, rule in ipairs(GROUP_TITLES) do
		for index = first, last do
			local label = StripEscapes(tostring(lines[index][1] or ""))
			if label:find(rule[1], 1, true) then
				return rule[2]
			end
		end
	end
end

-- Returns a new list with a title line before each titled group.
function sidebar.addTitles(lines)
	local result = { }
	local index = 1
	while index <= #lines do
		if isSpacer(lines[index]) or lines[index].align then
			table.insert(result, lines[index])
			index = index + 1
		else
			local last = index
			while last + 1 <= #lines and not isSpacer(lines[last + 1]) and not lines[last + 1].align do
				last = last + 1
			end
			local title = groupTitle(lines, index, last)
			if title then
				table.insert(result, { height = 20, align = "LEFT", x = 4, TITLE_COLOR .. title })
			end
			for line = index, last do
				table.insert(result, lines[line])
			end
			index = last + 1
		end
	end
	return result
end

function sidebar.apply(buildMode)
	local originalRefresh = buildMode.RefreshStatList
	function buildMode:RefreshStatList(...)
		local results = { originalRefresh(self, ...) }
		local list = self.controls.statBox.list
		local ok, titled = pcall(sidebar.addTitles, list)
		if ok then
			wipeTable(list)
			for _, line in ipairs(titled) do
				table.insert(list, line)
			end
		end
		return unpack(results)
	end
end

return sidebar
