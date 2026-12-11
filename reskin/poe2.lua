-- PoE2 differences PoB doesn't reflect in its UI. In PoE2 skill gems aren't socketed in
-- items: a skill group only belongs to a weapon set (or to both). PoB's skill editor still
-- offers every item slot ("Socketed in: Helmet"...), carried over from PoE1; here it offers
-- only the weapon sets, which is what the slot means for PoE2 calculations.

local poe2 = { }

function poe2.active()
	return GetGame ~= nil and GetGame() == "poe2"
end

-- slotName nil means the group is used with either weapon set.
poe2.WEAPON_SETS = {
	{ label = "Both weapon sets" },
	{ label = "Weapon set I", slotName = "Weapon 1" },
	{ label = "Weapon set I (off hand)", slotName = "Weapon 2" },
	{ label = "Weapon set II", slotName = "Weapon 1 Swap" },
	{ label = "Weapon set II (off hand)", slotName = "Weapon 2 Swap" },
}

-- The active weapon set (1-3). PoB-PoE2 0.25+ stores it as a number; PoE1 and older PoE2
-- only have the useSecondWeaponSet flag.
function poe2.activeWeaponSet(itemSet)
	return itemSet.weaponSet or (itemSet.useSecondWeaponSet and 2 or 1)
end

local SET_NUMERALS = { "I", "II", "III" }

-- "Weapon set I", "Weapon set II"... or nil (both) for a group's slot. Other slots (from PoE1
-- habits or old builds) don't tie a PoE2 skill to a weapon set.
function poe2.weaponSetLabel(build, slotName)
	local slot = slotName and build.itemsTab.slots[slotName]
	if slot and slot.weaponSet then
		return "Weapon set " .. (SET_NUMERALS[slot.weaponSet] or "I")
	end
end

local function weaponSetTooltip(tooltip)
	tooltip:Clear()
	tooltip:AddLine(16, "Which weapon set this skill is used with.")
	tooltip:AddLine(16, "In Path of Exile 2 skills aren't socketed in items; a skill tied to")
	tooltip:AddLine(16, "a weapon set only counts while that set is active.")
end

-- Skills granted by items or passives (Svalinn's Cast on Block, a passive's Virtuous Barrier)
-- can have supports added in the game's skill panel. PoB keeps those supports in a second,
-- ordinary-looking group and counts it against the skill gem limit, which the game doesn't.
local function effectOf(gem)
	return gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
end

local function grantedSkills(build)
	local granted = { }
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		if group.source then
			for _, gem in ipairs(group.gemList) do
				local effect = effectOf(gem)
				if effect and not effect.support then
					granted[effect.name] = granted[effect.name] or group.source
				end
			end
		end
	end
	return granted
end

local function firstActive(group)
	for _, gem in ipairs(group.gemList) do
		if gem.enabled then
			return gem
		end
	end
end

-- The source ("Item:8:Svalinn...") of the granted skill a support group belongs to, or nil.
function poe2.supportsGrantedSkill(build, group)
	if group.source then
		return nil
	end
	local gem = firstActive(group)
	local effect = gem and effectOf(gem)
	return effect and not effect.support and grantedSkills(build)[effect.name] or nil
end

-- PoB's skill gem group count (SkillsTab:UpdateGlobalGemCountAssignments), not counting
-- supports added to granted skills.
function poe2.skillGemGroups(build)
	local count = 0
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		-- Groups with a source (granted by an item or passive, monster explosions) never count.
		local gem = group.enabled and not group.source and firstActive(group)
		local effect = gem and effectOf(gem)
		local provided = gem and (gem.fromItem or gem.fromTree or effect and (effect.fromItem or effect.fromTree))
		if gem and not provided and not poe2.supportsGrantedSkill(build, group) then
			count = count + 1
		end
	end
	return count
end

local GEM_GROUPS_WARNING = "^You have too many gem groups allocated%. Max allowed is (%d+)%. You have (%d+)"

local function fixGemGroupWarning(build)
	local lines = build.controls.warnings and build.controls.warnings.lines
	for index = #(lines or { }), 1, -1 do
		local allowed = lines[index]:match(GEM_GROUPS_WARNING)
		if allowed then
			local count = poe2.skillGemGroups(build)
			if count <= tonumber(allowed) then
				table.remove(lines, index)
			else
				lines[index] = string.format("You have too many gem groups allocated. Max allowed is %s. You have %d non-item/non-granted gem groups allocated.", allowed, count)
			end
		end
	end
end

-- Once, on the shared build mode: the warning list is rebuilt with the side bar stats.
function poe2.patchWarnings(buildMode)
	if not poe2.active() then
		return
	end
	local originalRefresh = buildMode.RefreshStatList
	function buildMode:RefreshStatList(...)
		local results = { originalRefresh(self, ...) }
		pcall(fixGemGroupWarning, self)
		return unpack(results)
	end
end

function poe2.apply(build)
	if not poe2.active() then
		return
	end
	local controls = build.skillsTab.controls
	local slotControl = controls.groupSlot
	if slotControl then
		slotControl.list = poe2.WEAPON_SETS
		slotControl.tooltipFunc = weaponSetTooltip
		slotControl.width = 190
	end
	if controls.groupSlotLabel then
		controls.groupSlotLabel.label = "^7Weapon set:"
	end
end

return poe2
