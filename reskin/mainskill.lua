-- When PoB can't calculate the main skill's damage (it comes out infinite: a triggered skill
-- with no trigger rate, like Doedre's Undoing's Dark Consequences in PoE2), find the skill
-- groups it can calculate, so the overview can offer them as the main skill.

local theme = require("reskin.theme")

local mainskill = { }

local MAX_SHOWN = 3

local cache = setmetatable({ }, { __mode = "k" })

local function hasActiveSkill(group)
	for _, gem in ipairs(group.gemList) do
		local effect = gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
		if gem.enabled and effect and not effect.support then
			return true
		end
	end
	return false
end

local function entryFor(build)
	local entry = cache[build]
	if not entry or entry.revision ~= build.outputRevision then
		entry = { revision = build.outputRevision, next = 1, results = { } }
		cache[build] = entry
	end
	return entry
end

-- Measures one group per call: one calculation pass with that group as the main skill, then
-- a full rebuild once every group is done (as the other measurements do).
function mainskill.measureNext(build)
	local entry = entryFor(build)
	local groups = build.skillsTab.socketGroupList
	while entry.next <= #groups do
		local index = entry.next
		entry.next = index + 1
		local group = groups[index]
		if index ~= build.mainSocketGroup and group.enabled and hasActiveSkill(group) then
			local saved, buildFlag = build.mainSocketGroup, build.buildFlag
			build.mainSocketGroup = index
			local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
			build.mainSocketGroup = saved
			build.buildFlag = buildFlag
			local output = ok and env and env.player.output
			local damage = output and theme.finite(output.CombinedDPS or output.TotalDPS) or 0
			if damage > 0 then
				table.insert(entry.results, { index = index, damage = damage, label = group.displayLabel or group.label or "" })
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
	entry.done = true
end

-- The best calculable groups so far ({ index, damage, label }), and whether all were checked.
function mainskill.alternatives(build)
	local entry = entryFor(build)
	local list = { }
	for _, result in ipairs(entry.results) do
		table.insert(list, result)
	end
	table.sort(list, function(a, b) return a.damage > b.damage end)
	while #list > MAX_SHOWN do
		table.remove(list)
	end
	return list, entry.done
end

return mainskill
