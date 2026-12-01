-- Where a number comes from: the modifiers PoB summed for a stat, named after the item,
-- passive or gem that gave them, each with the place to go and see it. Read from PoB's own
-- calculation (modDB tabulation and the calcs breakdown), so it matches the numbers shown.

local theme = require("reskin.theme")

local sources = { }

local MAX_LINES = 9

local function slotOf(build, itemId)
	for name, slot in pairs(build.itemsTab.slots) do
		if slot.selItemId == itemId and not slot.inactive then
			return name, slot
		end
	end
end

local function itemSlotLabel(build, itemId)
	local name, slot = slotOf(build, itemId)
	if not name then
		return "item"
	end
	local label = slot.label or name
	return label:find("^Socket") and "jewel" or label:lower()
end

local function nodeKind(id, node)
	if id >= 65536 then
		return "cluster jewel passive"
	end
	return node.type == "Keystone" and "keystone" or node.type == "Notable" and "notable" or "passive"
end

local function describeTree(build, rest)
	local id = tonumber(rest)
	local node = id and build.spec.nodes[id]
	if not node then
		-- Tattoos and other named sources are keyed by text, like PoB's breakdown does.
		local tattoos = build.spec.tree and build.spec.tree.tattoo
		local name = tattoos and tattoos.idMap and tattoos.idMap[rest]
		return { label = name or (rest:gsub("%d+$", "")), detail = "passive tree", target = { view = "TREE" } }
	end
	return { label = node.dn, detail = nodeKind(id, node), target = { view = "TREE", node = node } }
end

local function describeItem(build, rest)
	local id, name = rest:match("^(%d+):(.*)$")
	id = tonumber(id)
	local item = id and build.itemsTab.items[id]
	local label = item and (item.title or item.name) or (name or rest):gsub(",.*", "")
	return { label = label, detail = id and itemSlotLabel(build, id) or "item", target = { view = "ITEMS", slotName = id and slotOf(build, id) } }
end

local function describeSkill(build, rest)
	local skill = build.data.skills[rest]
	local label = skill and skill.name or rest:gsub("^Support", "")
	return { label = label, detail = "skill gem", target = { view = "SKILLS", skillId = rest } }
end

-- A PoB mod source ("Item:27:Name, Base", "Tree:123", "Skill:Id", "Base"...) in words.
function sources.describe(build, source)
	local kind, rest = tostring(source):match("^(%a+):?(.*)$")
	if kind == "Tree" then
		return describeTree(build, rest)
	elseif kind == "Item" then
		return describeItem(build, rest)
	elseif kind == "Skill" then
		return describeSkill(build, rest)
	elseif kind == "Config" then
		return { label = "Assumptions", detail = "a setting", target = { view = "CONFIG" } }
	elseif kind == "Base" then
		return { label = "Base", detail = "charges, buffs, built-in" }
	elseif kind and rest ~= "" then
		return { label = rest, detail = kind:lower() }
	end
	return { label = tostring(source) }
end

-- Sums a stat's modifiers by where they come from, biggest first.
local function grouped(build, rows, format)
	local byLabel, list = { }, { }
	for _, row in ipairs(rows) do
		local value = type(row.value) == "number" and row.value or nil
		if value and value ~= 0 then
			local info = sources.describe(build, row.mod.source)
			local key = info.label .. "|" .. (info.detail or "")
			if not byLabel[key] then
				byLabel[key] = { label = info.label, detail = info.detail, target = info.target, amount = 0, format = format }
				table.insert(list, byLabel[key])
			end
			byLabel[key].amount = byLabel[key].amount + value
		end
	end
	table.sort(list, function(a, b) return math.abs(a.amount) > math.abs(b.amount) end)
	return list
end

-- `actorName`: "player" (default) or "minion" (the main skill's minion).
local function tabulate(build, modType, names, onSkill, actorName)
	local actor = build.calcsTab.mainEnv[actorName or "player"]
	if onSkill and actor.mainSkill then
		return actor.mainSkill.skillModList:Tabulate(modType, actor.mainSkill.skillCfg, unpack(names))
	end
	return actor.modDB:Tabulate(modType, nil, unpack(names))
end

local function signed(amount, suffix)
	local text = amount == math.floor(amount) and string.format("%d", amount) or string.format("%.1f", amount)
	return (amount > 0 and "+" or "") .. text .. (suffix or "")
end

-- Each line's text value, from its amount and format.
local function finish(lines)
	for _, line in ipairs(lines) do
		line.value = line.value or signed(line.amount, line.format)
		line.bad = line.amount and line.amount < 0
	end
	if #lines > MAX_LINES then
		local rest = #lines - MAX_LINES + 1
		for index = #lines, MAX_LINES, -1 do
			table.remove(lines, index)
		end
		table.insert(lines, { label = rest .. " more", value = "", more = true, target = { view = "CALCS" } })
	end
	return lines
end

local function append(target, list)
	for _, line in ipairs(list) do
		table.insert(target, line)
	end
	return target
end

local ELEMENT_NAMES = { Fire = "Fire", Cold = "Cold", Lightning = "Lightning", Chaos = "Chaos" }

local function resistance(build, element)
	local output = build.calcsTab.mainOutput
	local names = element == "Chaos" and { "ChaosResist" } or { element .. "Resist", "ElementalResist" }
	local lines = grouped(build, tabulate(build, "BASE", names), "%")
	for _, line in ipairs(lines) do
		if line.label == "Base" and line.amount < 0 then
			line.label, line.detail = "Act penalty", nil
		end
	end
	local value, total = output[element .. "Resist"] or 0, output[element .. "ResistTotal"] or 0
	local subtitle
	if total > value then
		subtitle = string.format("%d%% before the cap: %d%% to spare.", total, total - value)
	else
		subtitle = string.format("%d%% from all sources.", total)
	end
	return { title = ELEMENT_NAMES[element] .. " resistance", value = theme.percent(value), subtitle = subtitle, lines = finish(lines) }
end

local function increasedAndBase(build, names, title, valueText, onSkill, actorName)
	local base = grouped(build, tabulate(build, "BASE", names, onSkill, actorName), "")
	local inc = grouped(build, tabulate(build, "INC", names, onSkill, actorName), "% increased")
	return { title = title, value = valueText, subtitle = "Click a line to go to it.", lines = finish(append(base, inc)) }
end

-- Outputs of the player, or of the main skill's minion.
local function outputOf(build, actorName)
	local output = build.calcsTab.mainOutput
	return actorName == "minion" and output.Minion or output
end

local function critChance(build, actorName)
	local output = outputOf(build, actorName)
	local lines = grouped(build, tabulate(build, "INC", { "CritChance" }, true, actorName), "%")
	local total = 0
	for _, line in ipairs(lines) do
		total = total + line.amount
	end
	return {
		title = actorName == "minion" and "Minion crit chance" or "Crit chance",
		value = theme.percent(output.CritChance or 0),
		subtitle = string.format("%d%% increased crit chance, from:", total),
		lines = finish(lines),
	}
end

local function slotLines(build, key)
	local breakdown = build.calcsTab.calcsEnv and build.calcsTab.calcsEnv.player.breakdown[key]
	local lines = { }
	for _, slot in ipairs(breakdown and breakdown.slots or { }) do
		local amount = tonumber(slot.total) or 0
		if amount > 0 then
			local item = slot.item
			table.insert(lines, {
				label = item and (item.title or item.name) or "Other sources",
				detail = item and slot.source:lower() or "flat bonuses, increased",
				amount = amount,
				value = theme.number(amount),
				target = { view = item and "ITEMS" or "CALCS" },
			})
		end
	end
	table.sort(lines, function(a, b) return a.amount > b.amount end)
	return lines
end

local function defencePool(build, key, title)
	local output = build.calcsTab.mainOutput
	local lines = slotLines(build, key)
	if #lines == 0 then
		return increasedAndBase(build, { key }, title, theme.number(output[key] or 0))
	end
	return { title = title, value = theme.number(output[key] or 0), subtitle = "After all increases, by where it comes from:", lines = finish(lines) }
end

local DAMAGE_PARTS = {
	{ "TotalDPS", "Hits" },
	{ "IgniteDPS", "Ignite" },
	{ "BleedDPS", "Bleed" },
	{ "TotalPoisonDPS", "Poison" },
	{ "TotalDot", "Damage over time" },
	{ "ImpaleDPS", "Impale" },
	{ "DecayDPS", "Decay" },
}

local function damage(build, actorName)
	local output = outputOf(build, actorName)
	local lines = { }
	for _, part in ipairs(DAMAGE_PARTS) do
		local amount = output[part[1]]
		if amount and amount > 0 then
			table.insert(lines, { label = part[2], amount = amount, value = theme.number(amount), target = { view = "CALCS" } })
		end
	end
	if output.AverageHit and output.Speed then
		table.insert(lines, { label = "Average hit", detail = "after crits", value = theme.number(output.AverageHit), target = { view = "CALCS" } })
		table.insert(lines, { label = "Uses per second", value = string.format("%.2f", output.Speed), target = { view = "CALCS" } })
	end
	local total = output.CombinedDPS or output.TotalDPS or 0
	local title = actorName == "minion" and "Minion damage per second" or "Damage per second"
	return { title = title, value = theme.number(total), subtitle = "The full calculation is in Stats.", lines = lines }
end

local HIT_TYPES = { "Physical", "Fire", "Cold", "Lightning", "Chaos" }

local function hitPool(build)
	local output = build.calcsTab.mainOutput
	local lines = { }
	for _, kind in ipairs(HIT_TYPES) do
		local amount = output[kind .. "MaximumHitTaken"]
		if amount then
			local value = amount == math.huge and "immune" or theme.number(amount)
			table.insert(lines, { label = kind, detail = "biggest hit", value = value, target = { view = "CALCS" } })
		end
	end
	return {
		title = "Effective hit pool",
		value = theme.number(output.TotalEHP or 0),
		subtitle = "Damage you can take before dying, by type of hit:",
		lines = lines,
	}
end

-- One line per skill reserving `pool`, from PoB's reservation breakdown (built in Calcs mode).
local function reservationLines(build, pool)
	local breakdown = build.calcsTab.calcsEnv and build.calcsTab.calcsEnv.player.breakdown[pool .. "Reserved"]
	local lines = { }
	for _, reservation in ipairs(breakdown and breakdown.reservations or { }) do
		local total = reservation.total
		table.insert(lines, {
			label = reservation.skillName,
			detail = "reserves",
			value = type(total) == "number" and theme.number(total) or tostring(total),
			target = { view = "SKILLS" },
		})
	end
	return lines
end

local function reserved(build, pool)
	local output = build.calcsTab.mainOutput
	local lines = {
		{ label = "Total", value = theme.number(output[pool] or 0) },
		{ label = "Reserved by skills", value = theme.number(output[pool .. "Reserved"] or 0), target = { view = "SKILLS" } },
	}
	append(lines, reservationLines(build, pool))
	table.insert(lines, { label = "Free", value = theme.number(output[pool .. "Unreserved"] or 0) })
	local regen = output[pool .. "Regen"] or output[pool .. "RegenRecovery"]
	if regen then
		table.insert(lines, { label = "Regenerated per second", value = theme.number(regen) })
	end
	return { title = pool .. " free", value = theme.number(output[pool .. "Unreserved"] or 0), subtitle = "Reservations are on the Skills tab.", lines = lines }
end

local function block(build, kind)
	local output = build.calcsTab.mainOutput
	local name = kind == "spell" and "SpellBlockChance" or "BlockChance"
	local lines = grouped(build, tabulate(build, "BASE", { name }), "%")
	return {
		title = kind == "spell" and "Spell block" or "Attack block",
		value = theme.percent(output[name] or 0),
		subtitle = "Capped at " .. theme.percent(output[name .. "Max"] or output.BlockChanceMax or 75) .. ".",
		lines = finish(lines),
	}
end

local ATTRIBUTE_NAMES = { Str = "Strength", Dex = "Dexterity", Int = "Intelligence" }
local ATTRIBUTE_MODS = {
	Str = { "Str", "StrDex", "StrInt", "StrDexInt" },
	Dex = { "Dex", "StrDex", "DexInt", "StrDexInt" },
	Int = { "Int", "StrInt", "DexInt", "StrDexInt" },
}

local BUILDERS = {
	Damage = damage,
	EHP = hitPool,
	CritChance = critChance,
	CritMultiplier = function(build)
		local output = build.calcsTab.mainOutput
		local value = (output.CritMultiplier or 0) > 0 and string.format("x%.2f", output.CritMultiplier) or "can't crit"
		return increasedAndBase(build, { "CritMultiplier" }, "Crit multiplier", value, true)
	end,
	MinionDamage = function(build) return damage(build, "minion") end,
	MinionCritChance = function(build) return critChance(build, "minion") end,
	MinionCritMultiplier = function(build)
		local output = outputOf(build, "minion")
		local value = (output.CritMultiplier or 0) > 0 and string.format("x%.2f", output.CritMultiplier) or "can't crit"
		return increasedAndBase(build, { "CritMultiplier" }, "Minion crit multiplier", value, true, "minion")
	end,
	FireResist = function(build) return resistance(build, "Fire") end,
	ColdResist = function(build) return resistance(build, "Cold") end,
	LightningResist = function(build) return resistance(build, "Lightning") end,
	ChaosResist = function(build) return resistance(build, "Chaos") end,
	Life = function(build) return defencePool(build, "Life", "Life") end,
	EnergyShield = function(build) return defencePool(build, "EnergyShield", "Energy shield") end,
	Armour = function(build) return defencePool(build, "Armour", "Armour") end,
	Evasion = function(build) return defencePool(build, "Evasion", "Evasion") end,
	Mana = function(build) return reserved(build, "Mana") end,
	Spirit = function(build) return reserved(build, "Spirit") end,
	MovementSpeed = function(build)
		local speed = build.calcsTab.mainOutput.EffectiveMovementSpeedMod or 1
		local percent = (speed - 1) * 100
		local lines = grouped(build, tabulate(build, "INC", { "MovementSpeed" }), "% increased")
		return {
			title = "Movement speed",
			value = (percent >= 0 and "+" or "") .. theme.percent(percent),
			subtitle = "Increases, and where they come from:",
			lines = finish(lines),
		}
	end,
	Block = function(build) return block(build, "attack") end,
	SpellBlock = function(build) return block(build, "spell") end,
}
for attribute, mods in pairs(ATTRIBUTE_MODS) do
	BUILDERS[attribute] = function(build)
		local value = build.calcsTab.mainOutput[attribute] or 0
		return increasedAndBase(build, mods, ATTRIBUTE_NAMES[attribute], string.format("%d", value))
	end
end

-- The explanation for one stat key, or nil when PoB has nothing to show for it.
function sources.explain(build, key)
	local builder = BUILDERS[key]
	if not builder or not build.calcsTab.mainEnv then
		return nil
	end
	local ok, result = pcall(builder, build)
	if ok then
		return result
	end
	ConPrintf("Sources for %s failed: %s", key, tostring(result))
	return nil
end

return sources
