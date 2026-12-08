-- The Assumptions tab (PoB's Configuration): PoB's own settings screen (bandit, pantheon,
-- skill options, combat, enemy, map mods, config sets, custom modifiers), drawn in the
-- shell's tab area, plus a "changed only" filter and a jump to each section.

local theme = require("reskin.theme")

local tab = { }

local PAD = 16
local JUMP_PROMPT = "Jump to a section"

-- An option set to something other than PoB's default: the same test PoB uses to outline it.
local function isChanged(configTab, var)
	local current = configTab.configSets[configTab.activeConfigSetId].input[var]
	return current ~= nil and current ~= configTab:GetDefaultState(var, type(current))
end

local function changedCount(configTab)
	local count = 0
	for var in pairs(configTab.varControls) do
		if isChanged(configTab, var) then
			count = count + 1
		end
	end
	return count
end

local function hideUnless(configTab, control, keep)
	local shown = control.shown
	control.shown = function(self)
		if configTab.reskinChangedOnly and not keep() then
			return false
		end
		if type(shown) == "function" then
			return shown(self)
		end
		return shown ~= false
	end
end

-- With "changed only" on, every option still at its default is hidden (its label follows it),
-- and so are the heading-only rows ("Twister:") that introduce a skill's options.
local function filterChanged(configTab)
	local optionControls = { }
	for var, control in pairs(configTab.varControls) do
		optionControls[control] = true
		hideUnless(configTab, control, function() return isChanged(configTab, var) end)
	end
	for _, section in ipairs(configTab.sectionList) do
		for _, control in ipairs(section.varControlList) do
			if not optionControls[control] then
				hideUnless(configTab, control, function() return false end)
			end
		end
	end
end

-- PoB lays the visible sections out in columns on each Draw; the list offers those.
local function visibleSections(configTab)
	local sections = { }
	for _, section in ipairs(configTab.sectionList) do
		if section.shown then
			table.insert(sections, section)
		end
	end
	return sections
end

local function addControls(configTab)
	local controls = configTab.controls
	controls.reskinChangedOnly = theme.newControl("ButtonControl", { "LEFT", controls.toggleConfigs, "RIGHT" }, { 10, 0, 160, 20 }, function()
		return configTab.reskinChangedOnly and "Show every option" or string.format("Changed only (%d)", changedCount(configTab))
	end, function()
		configTab.reskinChangedOnly = not configTab.reskinChangedOnly
		controls.scrollBar:SetOffset(0)
	end)
	controls.reskinJump = theme.newControl("DropDownControl", { "LEFT", controls.reskinChangedOnly, "RIGHT" }, { 10, 0, 200, 20 }, { JUMP_PROMPT }, function(index, value)
		for _, section in ipairs(visibleSections(configTab)) do
			if section.label == value then
				-- Sections sit 18 px below their column's previous one; land on the title.
				controls.scrollBar:SetOffset(section.y - 18)
			end
		end
		controls.reskinJump.selIndex = 1
	end)
end

-- Replaced only when the visible sections change, so an open list isn't rebuilt under the cursor.
local function updateJumpList(configTab)
	local names = { JUMP_PROMPT }
	for _, section in ipairs(visibleSections(configTab)) do
		table.insert(names, section.label)
	end
	local key = table.concat(names, "\n")
	if configTab.reskinJumpKey ~= key then
		configTab.reskinJumpKey = key
		configTab.controls.reskinJump:SetList(names)
	end
end

function tab.setup(build, viewportFunc)
	local configTab = build.configTab
	filterChanged(configTab)
	addControls(configTab)
	local classDraw = getmetatable(configTab).Draw
	configTab.Draw = function(self, _, inputEvents)
		local viewport = viewportFunc()
		local area = { x = viewport.x + PAD, y = viewport.y + PAD / 2, width = viewport.width - PAD, height = viewport.height - PAD / 2 }
		updateJumpList(self)
		return classDraw(self, area, inputEvents)
	end
end

return tab
