-- Minion skill groups: which minion each group raises, how many, what one of them deals, and
-- what support groups (aura spectres, a guardian's gear) are worth to the rest of the build.
-- PoB calculates all of it, but only shows the main skill; this measures every minion group,
-- one PoB calculation per call, and keeps the results until the build changes.

local theme = require("reskin.theme")

local minions = { }

local cache = setmetatable({ }, { __mode = "k" })

-- Data -------------------------------------------------------------------------------------

-- The count PoB's Full DPS multiplies the group's damage by.
local function countOf(group, gem)
	return group.groupCount or gem.count or 1
end

-- Spectres (and PoE2 companions) are picked from a library the user fills; other minion
-- skills have a fixed list.
local function libraryOf(grantedEffect)
	if not grantedEffect.minionList or grantedEffect.minionList[1] then
		return nil
	end
	return grantedEffect.name:match("^Companion") and "beast" or "spectre"
end

-- PoE1 keeps a skill's flags on the skill, PoE2 on its active stat set.
local function flagsOf(activeSkill)
	local statSet = activeSkill.activeEffect and activeSkill.activeEffect.statSet
	return activeSkill.skillFlags or (statSet and statSet.skillFlags) or { }
end

local function hasStat(effect, pattern)
	for _, stat in ipairs(effect.stats or { }) do
		if stat:match(pattern) then
			return true
		end
	end
	for _, stat in ipairs(effect.constantStats or { }) do
		if stat[1]:match(pattern) then
			return true
		end
	end
	return false
end

-- Projectiles the minion's skill fires, and whether all of them can hit one target:
-- a mortar's fall spread around the target and each explodes in an area; a spiral nova's
-- (the Wretched Defiler's) are all fired at the target. PoB's damage is one projectile's
-- (except skills that multiply it themselves, like the Hydra's Barrage); builds count the
-- rest in the gem's count.
local function projectilesOf(minion)
	local skill = minion and minion.mainSkill
	if not skill or not skill.skillModList then
		return 1, false
	end
	local flags = flagsOf(skill)
	local effect = skill.activeEffect.grantedEffect
	local projectiles = 1 + skill.skillModList:Sum("BASE", skill.skillCfg, "ProjectileCount")
	local mortar = flags.projectile == true and flags.area == true and not effect.preDamageFunc
		and hasStat(effect, "^projectile_spread_radius$")
	local spiral = hasStat(effect, "^base_number_of_projectiles_in_spiral_nova$")
	return math.max(1, projectiles), mortar or spiral
end

-- Returning Projectiles on the minion's skill: each projectile hits again on its way back,
-- and PoB never counts that hit (its damage needs Condition:ReturningProjectile).
local function returnsOf(minion)
	local skill = minion and minion.mainSkill
	for _, effect in ipairs(skill and skill.effectList or { }) do
		if hasStat(effect.grantedEffect, "^projectiles_return$") then
			return true
		end
	end
	return false
end

-- A skill that deals damage: an attack, or base damage in its stats.
local function dealsDamage(effect)
	local flags = effect.baseFlags or { }
	return flags.attack or flags.hit or hasStat(effect, "_damage$")
end

-- ponytail: monster AI actions (dodges, idling, corpse eating) by name; extend when one
-- shows up as a "not calculated" buff.
local UTILITY_NAMES = { "Dodge", "Idle", "Wait", "Warp", "Consume" }

local function isUtility(name)
	for _, word in ipairs(UTILITY_NAMES) do
		if name:find(word, 1, true) then
			return true
		end
	end
	return false
end

-- What the minion's skills give the build, as PoB sees it: buffs and auras it applies, and
-- buff-like skills (no damage, no movement) PoB applies nothing from: Mass Frenzy, Damage
-- Immunity Buff. Names, in skill order.
local function buffsOf(minion)
	local given, ignored = { }, { }
	for _, skill in ipairs(minion and minion.activeSkillList or { }) do
		local effect = skill.activeEffect.grantedEffect
		local flags = effect.baseFlags or { }
		if skill.buffList and skill.buffList[1] then
			for _, buff in ipairs(skill.buffList) do
				table.insert(given, buff.name or effect.name)
			end
		elseif not dealsDamage(effect) and not flags.movement and not (effect.skillTypes or { })[SkillType.Damage]
			and not isUtility(effect.name) then
			table.insert(ignored, effect.name)
		end
	end
	return given, ignored
end

local function newEntry(index, group, position, activeSkill)
	local effect = activeSkill.activeEffect
	local gem = effect.srcInstance
	local minion = activeSkill.minion
	local minionData = minion and minion.minionData
	local projectiles, overlaps = projectilesOf(minion)
	overlaps = overlaps and projectiles > 1
	local returns = returnsOf(minion)
	local buffs, ignoredBuffs = buffsOf(minion)
	local skillNames = { }
	for _, minionSkill in ipairs(minion and minion.activeSkillList or { }) do
		table.insert(skillNames, minionSkill.activeEffect.grantedEffect.name)
	end
	return {
		index = index,
		group = group,
		position = position,
		gem = gem,
		skillName = effect.grantedEffect.name,
		minionName = minionData and minionData.name,
		minionId = minion and minion.type,
		minionIds = activeSkill.minionList or { },
		library = libraryOf(effect.grantedEffect),
		hasItemSet = effect.grantedEffect.minionHasItemSet == true,
		skillNames = skillNames,
		skillIndex = math.max(1, math.min(gem.skillMinionSkill or 1, #skillNames)),
		count = countOf(group, gem),
		counted = group.includeInFullDPS == true,
		limitKey = minionData and minionData.limit,
		projectiles = projectiles,
		overlaps = overlaps,
		returns = returns,
		-- Hits per minion on one target that builds count: every projectile, twice if they return.
		maxHits = (overlaps and projectiles or 1) * (returns and 2 or 1),
		hits = 1,
		buffs = buffs,
		ignoredBuffs = ignoredBuffs,
		spectres = countOf(group, gem),
	}
end


-- One entry per minion skill in an enabled group, from PoB's last main calculation.
local function collect(build)
	local entries = { }
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		if group.enabled and group.slotEnabled ~= false then
			for position, activeSkill in ipairs(group.displaySkillList or { }) do
				local effect = activeSkill.activeEffect
				local makesMinions = activeSkill.minion or (effect and effect.grantedEffect.minionList)
				if makesMinions and effect.srcInstance and not flagsOf(activeSkill).disable then
					table.insert(entries, newEntry(index, group, position, activeSkill))
				end
			end
		end
	end
	return entries
end

-- The count is PoB's damage multiplier. Builds set it to minions x hits each (16 mortars
-- x 5 projectiles = 80; 8 Defilers x 9 projectiles x 2 returning = 144): a count over the
-- limit that divides into minions within the limit reads that way.
-- ponytail: a count under the limit always reads as minions hitting once (PoB keeps no
-- other field to tell them apart); the "count every hit" action is offered only when the
-- result can't be read back wrong.
local function splitCount(entry, limit)
	local count = entry.count
	if not limit or count <= limit then
		return
	end
	local candidates = { entry.maxHits, entry.overlaps and entry.projectiles, entry.returns and 2 }
	for _, hits in ipairs(candidates) do
		if hits and hits > 1 and count % hits == 0 and count / hits <= limit then
			entry.hits, entry.spectres = hits, count / hits
			return
		end
	end
end

-- Minions of one kind share a limit (two spectre groups count against the same spectre
-- limit). PoB works the limit out from every modifier (gear, tree, ascendancy).
local function applyLimits(entries, output)
	local used = { }
	for _, entry in ipairs(entries) do
		if entry.limitKey then
			splitCount(entry, output[entry.limitKey])
			used[entry.limitKey] = (used[entry.limitKey] or 0) + entry.spectres
		end
	end
	for _, entry in ipairs(entries) do
		local limit = entry.limitKey and output[entry.limitKey]
		-- PoE2 reports 0 for some persistent minions (Skeletal Warrior): no real limit to show.
		if limit and limit > 0 then
			entry.limit, entry.used = limit, used[entry.limitKey]
		end
	end
end

-- The build's damage: every included skill together when PoB has that number, otherwise the
-- main skill's (the player's or its minion's).
function minions.totalDamage(output)
	local minion = type(output.Minion) == "table" and (output.Minion.CombinedDPS or output.Minion.TotalDPS) or 0
	return math.max(output.FullDPS or 0, output.CombinedDPS or 0, output.TotalDPS or 0, minion)
end

-- What the main skill alone deals: its own damage, or one of its minions'.
function minions.mainSkillDamage(output)
	local minion = type(output.Minion) == "table" and (output.Minion.CombinedDPS or output.Minion.TotalDPS) or 0
	return math.max(output.CombinedDPS or 0, output.TotalDPS or 0, minion)
end

-- PoB reuses one build object for every build it opens (the revision starts over), but
-- makes a new Skills tab for each.
local function entryFor(build)
	local state = cache[build]
	if not state or state.revision ~= build.outputRevision or state.skillsTab ~= build.skillsTab then
		local output = build.calcsTab.mainOutput or { }
		state = {
			revision = build.outputRevision,
			skillsTab = build.skillsTab,
			entries = collect(build),
			base = { damage = minions.totalDamage(output), defense = output.TotalEHP },
		}
		applyLimits(state.entries, output)
		cache[build] = state
	end
	return state
end

function minions.list(build)
	return entryFor(build).entries
end

-- The entries of one group (usually one: the group's minion skill).
function minions.ofGroup(build, group)
	local result = { }
	for _, entry in ipairs(minions.list(build)) do
		if entry.group == group then
			table.insert(result, entry)
		end
	end
	return result
end

-- The entries grouped by skill group, in the list's order.
function minions.groups(build)
	local groups, byIndex = { }, { }
	for _, entry in ipairs(minions.list(build)) do
		if not byIndex[entry.index] then
			byIndex[entry.index] = { }
			table.insert(groups, byIndex[entry.index])
		end
		table.insert(byIndex[entry.index], entry)
	end
	return groups
end

-- A group's damage when counted: each entry's minion times its count. Nil until measured.
function minions.groupDamage(group)
	local total = 0
	for _, entry in ipairs(group) do
		if not entry.measured then
			return nil
		end
		total = total + entry.dps * entry.count
	end
	return total
end

-- Counted in the total: Include in Full DPS, or the main skill.
function minions.isCounted(build, entry)
	return entry.counted or entry.index == build.mainSocketGroup
end

function minions.baseDamage(build)
	return entryFor(build).base.damage or 0
end

-- The entry PoB calculates when the group is the main skill.
function minions.mainEntry(build)
	local group = build.skillsTab.socketGroupList[build.mainSocketGroup]
	for _, entry in ipairs(group and minions.ofGroup(build, group) or { }) do
		if entry.position == (group.mainActiveSkill or 1) then
			return entry
		end
	end
end

-- When the main skill's damage isn't the build's (a support group, or a skill that deals
-- none, like Desecrate), the counted entry that deals the most: the one the main skill
-- should be. mainDamage: what the main skill deals. Returns main (nil when it raises no
-- minions), better.
function minions.betterMain(build, mainDamage)
	local main = minions.mainEntry(build)
	if main and main.counted or not main and (mainDamage or 0) > 0 then
		return nil
	end
	local best
	for _, entry in ipairs(minions.list(build)) do
		if entry.counted and entry.measured and (not best or entry.dps * entry.count > best.dps * best.count) then
			best = entry
		end
	end
	if best and best.dps > 0 then
		return main, best
	end
end

-- The first group that raises from the user's library (spectres) but has none chosen:
-- PoB picks the first one in the list, so this means the list is empty.
function minions.unchosen(build)
	for _, entry in ipairs(minions.list(build)) do
		if entry.library and not entry.minionName then
			return entry
		end
	end
end

-- "ActiveRagingSpiritLimit" -> "raging spirits".
function minions.limitName(key)
	local words = key:gsub("^Active", ""):gsub("Limit$", ""):gsub("(%l)(%u)", "%1 %2"):lower()
	return words:match("s$") and words or words .. "s"
end

-- One line per kind of minion with a limit: how many the groups count, how many are allowed.
function minions.limits(build)
	local seen, list = { }, { }
	for _, entry in ipairs(minions.list(build)) do
		if entry.limit and not seen[entry.limitKey] then
			seen[entry.limitKey] = true
			table.insert(list, { name = minions.limitName(entry.limitKey), used = entry.used, limit = entry.limit })
		end
	end
	return list
end

-- The minions that bring the entry's kind to its limit, the other groups' kept.
function minions.fittingSpectres(entry)
	return math.max(1, entry.limit - (entry.used - entry.spectres))
end

-- Whether counting every hit reads back as minions x hits (see splitCount).
function minions.canCountAllHits(entry)
	return entry.maxHits > 1 and entry.hits ~= entry.maxHits and entry.limit ~= nil
		and entry.spectres * entry.maxHits > entry.limit
end

-- Measuring --------------------------------------------------------------------------------
-- Every measurement changes something, calculates, and puts it back. PoB's calculation cache
-- is keyed by gem position, not by these choices, so it is wiped after each change, as PoB
-- does itself after every edit.

local function minionOutput(env)
	local output = env.player.output.Minion
	if type(output) ~= "table" then
		return nil
	end
	return { dps = output.CombinedDPS or output.TotalDPS or 0, life = output.Life }
end

-- The entry's minion as if its group were the main skill.
local function calcAsMain(build, entry)
	local group = entry.group
	local savedMain, savedActive = build.mainSocketGroup, group.mainActiveSkill
	build.mainSocketGroup, group.mainActiveSkill = entry.index, entry.position
	local ok, env = pcall(function()
		local calcs = build.calcsTab.calcs
		local env = calcs.initEnv(build, "CALCULATOR")
		calcs.perform(env)
		return env
	end)
	build.mainSocketGroup, group.mainActiveSkill = savedMain, savedActive
	return ok and env and minionOutput(env) or nil
end

local function measureOwn(build, entry)
	local result = calcAsMain(build, entry)
	entry.dps = result and result.dps or 0
	entry.life = result and result.life
	entry.measured = true
end

local function measureSkill(build, entry, index)
	local gem = entry.gem
	local saved = gem.skillMinionSkill
	gem.skillMinionSkill = index
	local result = calcAsMain(build, entry)
	gem.skillMinionSkill = saved
	wipeGlobalCache()
	entry.skillDps[index] = result and result.dps or 0
end

-- What the build loses when the group is off: a support group's whole worth.
local function measureWorth(build, entry, base)
	local group = entry.group
	wipeGlobalCache()
	group.enabled = false
	local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
	group.enabled = true
	wipeGlobalCache()
	if ok and env then
		local output = env.player.output
		entry.worth = {
			damage = theme.loss(base.damage, minions.totalDamage(output)),
			defense = theme.loss(base.defense, output.TotalEHP),
		}
	else
		entry.worth = { damage = 0, defense = 0 }
	end
end

-- A support group: raises minions for what they give, not for their damage.
local function isSupport(build, entry)
	return not entry.counted and entry.index ~= build.mainSocketGroup
end

local function nextOwn(state)
	for _, entry in ipairs(state.entries) do
		if not entry.measured then
			return entry
		end
	end
end

local function nextSkill(focused)
	if not focused or #focused.skillNames < 2 then
		return nil
	end
	focused.skillDps = focused.skillDps or { }
	for index = 1, #focused.skillNames do
		if focused.skillDps[index] == nil then
			return index
		end
	end
end

local function nextWorth(build, state)
	for _, entry in ipairs(state.entries) do
		if isSupport(build, entry) and not entry.worth then
			return entry
		end
	end
end

-- Runs one calculation: each group's own minion first, then the skill options of
-- `focused` (the entry on screen), then what each support group is worth. Returns true
-- while there is more to measure.
function minions.measureNext(build, focused)
	local state = entryFor(build)
	local entry = nextOwn(state)
	if entry then
		measureOwn(build, entry)
		return true
	end
	local skillIndex = nextSkill(focused)
	if skillIndex then
		measureSkill(build, focused, skillIndex)
		return true
	end
	entry = nextWorth(build, state)
	if entry then
		measureWorth(build, entry, state.base)
		state.resync = true
		return true
	end
	-- buildOutput("MAIN") leaves PoB's per-group display state from the last pass: one
	-- normal rebuild puts it back.
	if state.resync then
		state.resync = false
		local buildFlag = build.buildFlag
		build.calcsTab:BuildOutput()
		build.buildFlag = buildFlag
	end
	return false
end

-- Changes ----------------------------------------------------------------------------------

local function changed(build, entry)
	build.skillsTab:AddUndoState()
	build.modFlag = true
	build.buildFlag = true
	-- PoB's group editor shows the gem's values from when the group was selected.
	if build.skillsTab.displayGroup == entry.group then
		build.skillsTab:SetDisplayGroup(entry.group)
	end
end

function minions.setMinion(build, entry, minionId)
	entry.gem.skillMinion = minionId
	changed(build, entry)
end

function minions.setSkill(build, entry, index)
	entry.gem.skillMinionSkill = index
	changed(build, entry)
end

function minions.setItemSet(build, entry, itemSetId)
	entry.gem.skillMinionItemSet = itemSetId
	changed(build, entry)
end

function minions.setCount(build, entry, count)
	entry.gem.count = math.max(1, count)
	changed(build, entry)
end

-- Keeps the projectiles that hit, changes the number of minions.
function minions.setSpectres(build, entry, spectres)
	minions.setCount(build, entry, spectres * entry.hits)
end

function minions.setHits(build, entry, hits)
	minions.setCount(build, entry, entry.spectres * hits)
end

-- The other gems of the entry's group that are on and grant the same skill (eight Raise
-- Spectre gems in one group, each raising one), and how many minions they count.
function minions.mergeable(entry)
	local gems, spectres = { }, 0
	local effect = entry.gem.gemData and entry.gem.gemData.grantedEffect
	for _, gem in ipairs(entry.group.gemList) do
		local same = gem ~= entry.gem and gem.enabled ~= false and effect and gem.gemData and gem.gemData.grantedEffect == effect
		if same then
			table.insert(gems, gem)
			spectres = spectres + (gem.count or 1)
		end
	end
	return gems, spectres
end

-- Keeps only the entry's gem, counting the others' minions as its own (same minion, same
-- hits each). The others are switched off, not removed: one click on them brings them back.
function minions.mergeInto(build, entry)
	local gems, spectres = minions.mergeable(entry)
	for _, gem in ipairs(gems) do
		gem.enabled = false
	end
	minions.setSpectres(build, entry, entry.spectres + spectres)
end

function minions.setCounted(build, entry, counted)
	entry.group.includeInFullDPS = counted
	changed(build, entry)
end

function minions.openLibrary(build, entry)
	build:OpenSpectreLibrary(entry.library)
end

return minions
