-- Build overview: what a build deals, what it survives, and what to know about it.
-- `model` turns PoB's calculation output (same keys in PoE1 and PoE2) into display data;
-- `draw` renders it. Cards and warnings only appear when the build has the stat.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local overview = { }

local PAD = 20
local GAP = 16
local CARD_PAD = 20

local function positive(value)
	return type(value) == "number" and value > 0 and value or nil
end

local function damageParts(output)
	local parts = { }
	local function add(label, value, color)
		if positive(value) then
			table.insert(parts, { label = label, value = value, color = color })
		end
	end
	add("from hits", output.TotalDPS, colors.accent)
	add("from ignite", output.IgniteDPS, colors.ignite)
	add("from bleeding", output.BleedDPS, colors.bleed)
	add("from poison", output.PoisonDPS, colors.poison)
	add("over time", output.TotalDot, colors.dot)
	add("from impale", output.ImpaleDPS, colors.physical)
	add("from decay", output.DecayDPS, colors.chaos)
	return parts
end

local function isCapped(output, element)
	local final = output[element .. "Resist"] or 0
	return (output[element .. "ResistOverCap"] or 0) > 0 or final >= 75
end

local elementalAverage

local function hitRows(output)
	local rows = { }
	for _, row in ipairs({
		{ "Physical", "Physical", colors.physical, colors.barPhysical },
		{ "Fire", "Fire", colors.fire, colors.barFire },
		{ "Cold", "Cold", colors.cold, colors.barCold },
		{ "Lightning", "Lightning", colors.lightning, colors.barLightning },
		{ "Chaos", "Chaos", colors.chaos, colors.barChaos },
	}) do
		local value = output[row[2] .. "MaximumHitTaken"]
		if value then
			table.insert(rows, { label = row[1], value = value, color = row[3], barColor = row[4], immune = value == math.huge })
		end
	end
	local elemental = elementalAverage(output)
	for _, row in ipairs(rows) do
		row.weak = row.label == "Physical" and not row.immune and elemental ~= nil and row.value < elemental * 0.5
	end
	return rows
end

function elementalAverage(output)
	local sum, count = 0, 0
	for _, element in ipairs({ "Fire", "Cold", "Lightning" }) do
		local value = output[element .. "MaximumHitTaken"]
		if value and value ~= math.huge then
			sum, count = sum + value, count + 1
		end
	end
	return count > 0 and sum / count or nil
end

local function defenseTiles(output)
	local tiles = { }
	local fire, cold, lightning = output.FireResist, output.ColdResist, output.LightningResist
	if fire and cold and lightning then
		local allCapped = isCapped(output, "Fire") and isCapped(output, "Cold") and isCapped(output, "Lightning")
		-- Chaos is shown with the elements: it lowers a lot of damage (poison, chaos hits, DoTs).
		local chaosImmune = output.ChaosMaximumHitTaken == math.huge
		local chaos = chaosImmune and "immune" or tostring(output.ChaosResist or 0)
		local chaosNote = chaosImmune and "chaos immune" or ("chaos " .. theme.percent(output.ChaosResist or 0))
		table.insert(tiles, {
			label = "Resistances",
			weight = 1.6,
			value = theme.esc("fire") .. fire .. theme.esc("muted") .. " / " .. theme.esc("cold") .. cold .. theme.esc("muted") .. " / " .. theme.esc("lightning") .. lightning
				.. theme.esc("muted") .. " / " .. theme.esc("chaos") .. chaos,
			note = (allCapped and "elements capped" or "elements not capped") .. ", " .. chaosNote,
			noteColor = allCapped and colors.good or colors.bad,
			keys = { "FireResist", "ColdResist", "LightningResist", "ChaosResist" },
		})
	end
	local es, life = output.EnergyShield or 0, output.Life or 0
	if es > life then
		table.insert(tiles, { label = "Energy shield", key = "EnergyShield", value = theme.number(es), note = positive(output.EnergyShieldRecharge) and ("recharges " .. theme.number(output.EnergyShieldRecharge) .. "/s") or nil })
	elseif life > 0 then
		table.insert(tiles, { label = "Life", key = "Life", value = theme.number(life), note = positive(output.LifeRegenRecovery) and ("regenerates " .. theme.number(output.LifeRegenRecovery) .. "/s") or nil })
	end
	local block, spellBlock = output.EffectiveBlockChance or 0, output.EffectiveSpellBlockChance or 0
	if block > 0 or spellBlock > 0 then
		table.insert(tiles, { label = "Block", keys = { "Block", "SpellBlock" }, value = theme.percent(block) .. " / " .. theme.percent(spellBlock), note = "attacks / spells" })
	end
	local armour, evasion = output.Armour or 0, output.Evasion or 0
	if armour >= evasion and armour > 0 then
		table.insert(tiles, { label = "Armour", key = "Armour", value = theme.number(armour), note = theme.percent(output.PhysicalDamageReduction or 0) .. " less physical" })
	elseif evasion > 0 then
		local evade = output.EvadeChance or output.MeleeEvadeChance
		table.insert(tiles, { label = "Evasion", key = "Evasion", value = theme.number(evasion), note = evade and (theme.percent(evade) .. " chance to evade") or nil })
	end
	if positive(output.DeflectChance) then
		table.insert(tiles, { label = "Deflection", value = theme.percent(output.DeflectChance), note = "chance to deflect hits" })
	end
	if positive(output.EffectiveSpellSuppressionChance) then
		table.insert(tiles, { label = "Spell suppression", value = theme.percent(output.EffectiveSpellSuppressionChance), note = "of spell damage halved" })
	end
	return tiles
end

local function insights(output, info)
	local list = { }
	for _, element in ipairs({ "Fire", "Cold", "Lightning" }) do
		local value = output[element .. "Resist"]
		if value and not isCapped(output, element) then
			table.insert(list, {
				kind = "bad",
				title = element .. " resistance is " .. theme.percent(value),
				text = "It should be 75%. Below the cap, " .. element:lower() .. " hits hurt noticeably more.",
			})
		end
	end
	local physical, elemental = output.PhysicalMaximumHitTaken, elementalAverage(output)
	if physical and elemental and physical ~= math.huge and physical < elemental * 0.5 then
		table.insert(list, {
			kind = "bad",
			title = "Physical hits are your weak spot",
			text = "You survive " .. theme.number(physical) .. " physical but around " .. theme.number(elemental) .. " from elements. A big slam can one-shot you.",
		})
	end
	local chaos = output.ChaosResist
	if chaos and chaos < 0 and output.ChaosMaximumHitTaken ~= math.huge then
		table.insert(list, {
			kind = "info",
			title = "Chaos resistance is " .. theme.percent(chaos),
			text = "Chaos damage hits you harder than any element. Raising it toward 0% or more pays off against poison and chaos hits.",
		})
	end
	local suppression = output.EffectiveSpellSuppressionChance
	if suppression and suppression >= 40 and suppression < 100 then
		table.insert(list, {
			kind = "warn",
			title = "Spell suppression is " .. theme.percent(suppression),
			text = "Suppression only feels reliable at 100%. You are close: the last few points stop the spell hits that slip through.",
		})
	end
	for _, pool in ipairs({ "Life", "Mana", "Spirit" }) do
		local free = output[pool .. "Unreserved"]
		if free and free < 0 then
			table.insert(list, {
				kind = "bad",
				title = "You reserve more " .. pool:lower() .. " than you have",
				text = string.format("Reservations exceed your %s by %s. In game some of your auras or buffs won't turn on.", pool:lower(), theme.number(-free))
					.. (#(info.reservers and info.reservers[pool] or { }) > 0 and (" Reserving: " .. table.concat(info.reservers[pool], ", ") .. ".") or ""),
			})
		end
	end
	local hitChance = output.HitChance
	if info.isAttack and hitChance and hitChance < 95 then
		table.insert(list, {
			kind = hitChance < 85 and "bad" or "warn",
			title = string.format("You miss %d%% of your attacks", math.floor(100 - hitChance + 0.5)),
			text = string.format("Your hit chance is %d%%. More accuracy turns those misses into damage.", math.floor(hitChance + 0.5)),
		})
	end
	local manaCost, freeMana = output.ManaCost or 0, output.ManaUnreserved or output.Mana or 0
	if manaCost > 0 and manaCost > freeMana then
		table.insert(list, {
			kind = "bad",
			title = "You can't afford your skill",
			text = string.format("It costs %s mana per use, but only %s mana is free after reservations.", theme.number(manaCost), theme.number(freeMana)),
		})
	end
	local empty = info.emptySlots or { }
	if #empty > 0 then
		table.insert(list, {
			kind = "warn",
			title = #empty == 1 and "One gear slot is empty" or (#empty .. " gear slots are empty"),
			text = "Nothing equipped in: " .. table.concat(empty, ", ") .. ". Even a basic item adds life, resistances or damage.",
		})
	end
	for _, warning in ipairs(info.warnings or { }) do
		table.insert(list, overview.explainWarning(StripEscapes(warning)))
	end
	local cost, regen = output.ManaPerSecondCost or 0, output.ManaRegenRecovery or 0
	if cost > regen and cost > 0 then
		local pool = output.ManaUnreserved or 0
		local seconds = math.floor(pool / (cost - regen) + 0.5)
		local duration = seconds < 1 and "less than a second" or seconds == 1 and "about 1 second" or ("about " .. seconds .. " seconds")
		table.insert(list, {
			kind = "warn",
			title = "Using your skill drains mana",
			text = string.format("You spend %s mana per second and regenerate %s. With %s free mana you can keep going for %s.",
				theme.number(cost), theme.number(regen), theme.number(pool), duration),
		})
	end
	if info.chaosInoculation then
		table.insert(list, {
			kind = "info",
			title = "Life is 1 on purpose",
			text = "Chaos Inoculation sets life to 1 and makes you immune to chaos damage. Energy shield is your health bar.",
		})
	end
	return list
end

local function resources(output)
	local rows = { }
	if positive(output.Mana) then
		table.insert(rows, { "Mana", theme.number(output.ManaUnreserved or output.Mana) .. " free of " .. theme.number(output.Mana), key = "Mana" })
	end
	if positive(output.ManaCost) then
		table.insert(rows, { "Mana cost", theme.number(output.ManaCost) .. " per use" })
	end
	if positive(output.Spirit) then
		table.insert(rows, { "Spirit", theme.number(output.SpiritUnreserved or output.Spirit) .. " free of " .. theme.number(output.Spirit), key = "Spirit" })
	end
	if output.EffectiveMovementSpeedMod then
		local percent = (output.EffectiveMovementSpeedMod - 1) * 100
		table.insert(rows, { "Movement speed", (percent >= 0 and "+" or "") .. theme.percent(percent), key = "MovementSpeed" })
	end
	if output.Str and output.Dex and output.Int then
		local parts = {
			{ text = string.format("%d str", output.Str), key = "Str" },
			{ text = string.format("%d dex", output.Dex), key = "Dex" },
			{ text = string.format("%d int", output.Int), key = "Int" },
		}
		table.insert(rows, { "Attributes", string.format("%d str, %d dex, %d int", output.Str, output.Dex, output.Int), parts = parts })
	end
	return rows
end

-- Ailments and other effects, with the output that says whether you avoid them: an avoid chance
-- (100 means immune) or an immunity flag (nil when not immune; both games calculate them).
-- Avoid chances a game doesn't calculate are left out (Scorch, Brittle and Sap are PoE1 only).
local AILMENTS = {
	{ "Bleeding", avoid = "BleedAvoidChance" },
	{ "Corrupted Blood", immune = "CorruptedBloodImmunity" },
	{ "Poison", avoid = "PoisonAvoidChance" },
	{ "Ignite", avoid = "IgniteAvoidChance" },
	{ "Chill", avoid = "ChillAvoidChance" },
	{ "Freeze", avoid = "FreezeAvoidChance" },
	{ "Shock", avoid = "ShockAvoidChance" },
	{ "Scorch", avoid = "ScorchAvoidChance" },
	{ "Brittle", avoid = "BrittleAvoidChance" },
	{ "Sap", avoid = "SapAvoidChance" },
	{ "Stun", avoid = "StunAvoidChance" },
	{ "Blind", avoid = "BlindAvoidChance" },
	{ "Curses", avoid = "CurseAvoidChance" },
	{ "Impale", avoid = "ImpaleAvoidChance" },
	{ "Silence", avoid = "SilenceAvoidChance" },
	{ "Maim", immune = "MaimImmunity" },
	{ "Hinder", immune = "HinderImmunity" },
	{ "Knockback", immune = "KnockbackImmunity" },
}

-- { label, text, kind = "immune" | "avoid" | "none" } per ailment the game calculates.
local function ailments(output)
	local rows = { }
	for _, entry in ipairs(AILMENTS) do
		local value = output[entry.avoid or entry.immune]
		if value ~= nil or entry.immune then
			local chance = entry.avoid and (tonumber(value) or 0) or (value and 100 or 0)
			if chance >= 100 then
				table.insert(rows, { label = entry[1], text = "immune", kind = "immune" })
			elseif chance > 0 then
				table.insert(rows, { label = entry[1], text = theme.percent(chance) .. " avoid", kind = "avoid" })
			else
				table.insert(rows, { label = entry[1], text = "-", kind = "none" })
			end
		end
	end
	return rows
end

-- info: { skillName, isAttack, minionIsAttack, chaosInoculation, assumptions = { "3 power charges", ... } }
local function totalDamage(output)
	local parts = damageParts(output)
	local partsTotal = 0
	for _, part in ipairs(parts) do
		partsTotal = partsTotal + part.value
	end
	return math.max(output.CombinedDPS or 0, output.TotalDPS or 0, partsTotal), parts
end

-- PoB's Full DPS adds culling: enemies die at 10% life (or more), so it counts the last
-- part of their life as dealt, +11% or so.
local function cullingDamage(output)
	for _, part in ipairs(output.SkillDPS or { }) do
		if part.name == "Full Culling DPS" and positive(part.dps) then
			return part.dps
		end
	end
end

local KIND_ORDER = { bad = 1, warn = 2, info = 3 }

function overview.model(output, info)
	-- Minion skills keep their damage under output.Minion; the player's own is then ~0.
	local source, subject = output, nil
	if type(output.Minion) == "table" and totalDamage(output.Minion) > totalDamage(output) then
		source, subject = output.Minion, "minion"
	end
	local total, parts = totalDamage(source)
	-- PoB's minion numbers are one minion's; the main group raises `minionCount` of them.
	local count = subject and info.minionCount or 1
	local each = total
	if count > 1 then
		total = total * count
		for _, part in ipairs(parts) do
			part.value = part.value * count
		end
	end
	local label = subject and "total minion damage per second" or "total damage per second"
	if count > 1 then
		local hits = info.minionHits or 1
		if hits > 1 then
			label = string.format("total damage per second of %dx %s, %d hits each (%s per hit)",
				info.minionSpectres, info.minionName or "minion", hits, theme.number(each))
		else
			label = string.format("total damage per second of %dx %s (%s each)", count, info.minionName or "minion", theme.number(each))
		end
	end
	-- A main skill that deals nothing (Desecrate, an aura): the build's damage is its counted
	-- skills together, not 0.
	local culling = cullingDamage(output)
	if total == 0 and positive(output.FullDPS) then
		total, parts = output.FullDPS, { }
		label = "total damage per second, every counted skill together"
			.. (culling and " (" .. theme.number(culling) .. " of it from culling)" or "")
	end
	-- Minion damage is explained from the minion's own stats (sources.lua "Minion*" keys).
	local function key(name)
		return subject and ("Minion" .. name) or name
	end
	local insightList = insights(output, info)
	table.sort(insightList, function(a, b) return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end)
	return {
		skillName = info.skillName,
		damage = {
			total = total,
			-- Some skill setups come out of PoB's calculation as infinite damage.
			finite = total == total and total < math.huge,
			key = key("Damage"),
			label = label,
			fullDPS = positive(output.FullDPS) and output.FullDPS > total * 1.01 and output.FullDPS or nil,
			culling = culling,
			parts = parts,
			tiles = {
				{ label = "average hit", key = key("Damage"), value = theme.number(positive(source.AverageHit) or source.AverageDamage) },
				{ label = (subject and info.minionIsAttack or not subject and info.isAttack) and "attacks per second" or "casts per second", key = key("Damage"), value = source.Speed and string.format("%.2f", source.Speed) or "-" },
				{ label = "crit chance", key = key("CritChance"), value = theme.percent(source.CritChance) },
				{ label = "crit multiplier", key = key("CritMultiplier"), value = positive(source.CritMultiplier) and string.format("x%.2f", source.CritMultiplier) or "can't crit" },
			},
			assumptions = info.assumptions or { },
			withoutBuffs = info.withoutBuffs and info.withoutBuffs * count,
			hints = info.damageHints or { },
		},
		minions = info.minions or { },
		loadout = info.loadout,
		defense = {
			ehp = output.TotalEHP,
			hits = hitRows(output),
			tiles = defenseTiles(output),
		},
		insights = insightList,
		resources = resources(output),
		ailments = ailments(output),
		gear = info.gear or { },
	}
end

-- Plain-text summary to paste in chat or a forum post.
function overview.summaryText(model, info)
	local lines = { }
	local who = { }
	if info.className then
		table.insert(who, info.className)
	end
	if info.level then
		table.insert(who, "level " .. info.level)
	end
	table.insert(lines, (model.skillName or "Build") .. (#who > 0 and (" (" .. table.concat(who, ", ") .. ")") or ""))
	local damage = model.damage
	local damageLine = "Damage: " .. theme.number(damage.total) .. " per second"
	if damage.withoutBuffs then
		damageLine = damageLine .. " (" .. theme.number(damage.withoutBuffs) .. " without buffs)"
	end
	table.insert(lines, damageLine)
	local defense = model.defense
	if defense.ehp then
		local hits = { }
		for _, row in ipairs(defense.hits) do
			table.insert(hits, row.label:lower() .. " " .. (row.immune and "immune" or theme.number(row.value)))
		end
		table.insert(lines, "Defense: " .. theme.number(defense.ehp) .. " effective hit pool; biggest hit taken: " .. table.concat(hits, ", "))
	end
	for _, tile in ipairs(defense.tiles) do
		table.insert(lines, tile.label .. ": " .. StripEscapes(tile.value) .. (tile.note and (" (" .. tile.note .. ")") or ""))
	end
	return table.concat(lines, "\n")
end

-- PoB's warnings in plain words, with how serious each one is. Unknown ones are shown as is.
local WARNINGS = {
	{
		pattern = "^You have (%d+) Weapon set 2 passives available$",
		explain = function(count)
			return "info", "Your weapon sets have different passives", string.format(
				"One weapon set has %s more passive %s allocated than the other. Each set gets the same points, so the other can still take %s. Ignore this if you only use one set.",
				count, count == "1" and "point" or "points", count)
		end,
	},
	{
		pattern = "^You have allocated (%d+) too many weapon set (%d) passives$",
		explain = function(count, set)
			return "bad", "Too many weapon set " .. (set == "2" and "II" or "I") .. " passives", string.format(
				"Weapon set %s has %s more %s than you can allocate. The numbers count them anyway.", set == "2" and "II" or "I", count, count == "1" and "point" or "points")
		end,
	},
	{
		pattern = "^You have too many gems in your (.+) socket group$",
		explain = function(group)
			return "warn", "Too many supports on " .. group, "A skill can hold at most 5 support gems. The extra ones still count in these numbers."
		end,
	},
	{
		pattern = "^You have too many gem groups allocated%. Max allowed is (%d+)%. You have (%d+)",
		explain = function(allowed, count)
			return "warn", "More skills than you can equip", string.format(
				"You have %s skill gem groups and the game allows %s (skills granted by items don't count). Disable the ones you don't use on the Skills tab.", count, allowed)
		end,
	},
	{
		pattern = "^You have too many passive points allocated$",
		explain = function()
			return "bad", "Too many passive points", "The tree uses more points than your level gives. The numbers count every allocated passive anyway."
		end,
	},
}

function overview.explainWarning(text)
	for _, rule in ipairs(WARNINGS) do
		local captures = { text:match(rule.pattern) }
		if #captures > 0 then
			local kind, title, body = rule.explain(unpack(captures))
			return { kind = kind, title = title, text = body }
		end
	end
	return { kind = "warn", title = "Path of Building warns", text = text }
end

local KIND_STYLE = {
	bad = { fill = colors.badFill, border = colors.badBorder, title = colors.bad, icon = "warn" },
	warn = { fill = colors.warnFill, border = colors.warnBorder, title = colors.warn, icon = "warn" },
	info = { fill = colors.infoFill, border = colors.infoBorder, title = colors.info, icon = "info" },
}

-- Hover areas for a tile: the whole tile for one key, or each " / " part of its value.
local function tileSources(buttons, tile, tx, ty, tileW, height, valueY, size)
	if tile.key then
		table.insert(buttons, { x = tx, y = ty, w = tileW, h = height, sourceKey = tile.key })
		return
	end
	if not tile.keys then
		return
	end
	local px = tx + 14
	local index = 1
	for part in (StripEscapes(tile.value) .. " / "):gmatch("(.-) / ") do
		local partW = theme.width(size, "UI BOLD", part)
		if tile.keys[index] then
			table.insert(buttons, { x = px - 2, y = valueY - 2, w = partW + 4, h = size + 6, sourceKey = tile.keys[index] })
		end
		px = px + partW + theme.width(size, "UI BOLD", " / ")
		index = index + 1
	end
end

-- detailed: small label on top, value, note below (defense); otherwise value, label below.
local function tileRow(x, y, w, tiles, height, detailed, buttons)
	local count = #tiles
	if count == 0 then
		return y
	end
	local gap = 10
	-- A tile's `weight` (default 1) is its share of the row: resistances need more room.
	local totalWeight = 0
	for _, tile in ipairs(tiles) do
		totalWeight = totalWeight + (tile.weight or 1)
	end
	local unitW = (w - gap * (count - 1)) / totalWeight
	local tx = x
	for _, tile in ipairs(tiles) do
		local tileW = unitW * (tile.weight or 1)
		theme.box(tx, y, tileW, height, colors.well, colors.line, theme.radius.tile)
		-- Long values (four resistances, "immune") shrink to stay inside the tile.
		local textW = tileW - 28
		local valueSize = detailed and ui.shrink(fontSize.value, "UI BOLD", StripEscapes(tile.value), textW, 11) or 22
		local valueY = detailed and y + 30 + (fontSize.value - valueSize) / 2 or y + 12
		if buttons then
			tileSources(buttons, tile, tx, y, tileW, height, valueY, valueSize)
		end
		if detailed then
			theme.text(tx + 14, y + 11, fontSize.small, "UI", colors.muted, tile.label)
			theme.text(tx + 14, valueY, valueSize, "UI BOLD", colors.text, tile.value)
			if tile.note then
				local noteSize = ui.shrink(fontSize.small, "UI", tile.note, textW, 10)
				theme.text(tx + 14, y + 52, noteSize, "UI", tile.noteColor or colors.faint, ui.fit(noteSize, "UI", tile.note, textW))
			end
		else
			theme.text(tx + 14, y + 12, fontSize.title, "UI BOLD", colors.text, tile.value)
			theme.text(tx + 14, y + 40, fontSize.small, "UI", colors.muted, tile.label)
		end
		tx = tx + tileW + gap
	end
	return y + height
end

-- A button in a card; returns it for the click list.
local function cardButton(x, y, label, onClick)
	local w, h = ui.buttonWidth(label), theme.metrics.buttonCompact + 4
	ui.drawButton(x, y, w, h, label)
	return { x = x, y = y, w = w, h = h, onClick = onClick }
end

local buttonWidth = ui.buttonWidth

-- Skills PoB can calculate, offered as the main skill when the current one comes out infinite.
local function drawAlternatives(damage, x, y, width, buttons, actions)
	local list = damage.alternatives or { }
	if #list == 0 then
		theme.text(x, y, fontSize.body, "UI", colors.muted, damage.alternativesDone and "No other skill group has damage PoB can calculate." or "Looking for skills PoB can calculate...")
		return y + 30
	end
	ui.sectionLabel(x, y, "Skills PoB can calculate in this build")
	y = y + 24
	for _, alternative in ipairs(list) do
		theme.text(x, y + 6, fontSize.body, "UI", colors.text, alternative.label)
		theme.text(x + width - 190, y + 6, fontSize.body, "UI BOLD", colors.text, theme.number(alternative.damage), "RIGHT_X")
		local label = "Use as main skill"
		table.insert(buttons, cardButton(x + width - buttonWidth(label), y, label, function() actions.setMainSkill(alternative.index) end))
		y = y + 36
	end
	return y + 4
end

-- "306,215 DPS": the full number while it fits, compact (38.8M) beyond.
local function bigNumber(value, finite)
	if finite and value < 1e9 then
		return theme.thousands(value)
	end
	return theme.number(value)
end

local function drawDamageParts(damage, x, y, w)
	theme.rect(x, y, w, 8, colors.track, 4)
	local bx = x
	for _, part in ipairs(damage.parts) do
		local partW = w * part.value / damage.total
		if partW >= 1 then
			theme.rect(bx, y, partW, 8, part.color, 4)
		end
		bx = bx + partW
	end
	local lx = x
	for index, part in ipairs(damage.parts) do
		local label = (index > 1 and theme.esc("faint") .. "\226\128\162  " or "") .. theme.esc("text") .. theme.number(part.value) .. " " .. theme.esc("muted") .. part.label
		theme.text(lx, y + 18, fontSize.body, "UI", colors.text, label)
		lx = lx + theme.width(fontSize.body, "UI", label) + 12
	end
	return y + 44
end

local function drawAssumes(damage, x, y, w, buttons, actions)
	theme.rect(x, y, w, 1, colors.line)
	y = y + 20
	ui.sectionLabel(x, y + 2, "This number assumes", colors.text)
	local label = "Edit assumptions"
	table.insert(buttons, cardButton(x + w - buttonWidth(label), y - 5, label, actions.openAssumptions))
	y = y + 34
	if #damage.assumptions == 0 then
		theme.text(x, y, fontSize.body, "UI", colors.muted, "No buffs or enemy conditions are turned on.")
		return y + 20
	end
	y = ui.chips(x, y, w, damage.assumptions) + 14
	if damage.withoutBuffs and damage.total > 0 and damage.finite then
		local share = math.floor(damage.withoutBuffs / damage.total * 100 + 0.5)
		local line = theme.esc("muted") .. "Without these buffs and conditions: " .. theme.esc("text") .. theme.number(damage.withoutBuffs)
			.. theme.esc("muted") .. string.format(" damage per second (%d%% of the total).", share)
		theme.text(x, y, fontSize.body, "UI", colors.text, line)
		theme.text(x, y + 20, fontSize.small, "UI", colors.faint, "If you don't keep them up in the game, expect something closer to this.")
		return y + 40
	end
	theme.text(x, y, fontSize.small, "UI", colors.faint, "If you don't keep these up in the game, your real damage is lower.")
	return y + 20
end

-- Something that makes the headline wrong (a support spectre as the main skill, a spectre
-- gem with no spectre chosen), with its fix. hint: { text, label, onClick }
local function drawHint(hint, x, y, w, buttons)
	local buttonW = buttonWidth(hint.label)
	local textW = w - 72 - buttonW
	local h = math.max(ui.wrappedHeight(fontSize.body, "UI", hint.text, textW) + 20, theme.metrics.buttonCompact + 24)
	theme.box(x, y, w, h, colors.warnFill, colors.warnBorder, theme.radius.tile)
	ui.icon("warn", x + 14, y + 11, colors.warnText, colors.warnFill)
	ui.wrapped(x + 40, y + 10, fontSize.body, "UI", colors.body, hint.text, textW)
	table.insert(buttons, cardButton(x + w - buttonW - 12, y + (h - theme.metrics.buttonCompact - 4) / 2, hint.label, hint.onClick))
	return y + h
end

local function drawDamage(model, x, y, w, buttons, actions)
	local inner = w - CARD_PAD * 2
	local ix = x + CARD_PAD
	local damage = model.damage
	local top = y
	-- Height is only known after layout: draw contents first on a higher sublayer.
	SetDrawLayer(nil, 2)
	local cy = ui.cardHeader(x, y, w, "Damage")
	if model.skillName then
		local skill = theme.esc("muted") .. "Main skill: " .. theme.esc("text") .. model.skillName
		theme.text(ix + inner, y + 19, fontSize.body, "UI", colors.text, skill, "RIGHT_X")
	end
	local value = bigNumber(damage.total, damage.finite)
	theme.text(ix, cy, fontSize.display, "UI BOLD", colors.text, value)
	local valueW = theme.width(fontSize.display, "UI BOLD", value)
	theme.text(ix + valueW + 8, cy + 18, fontSize.title, "UI BOLD", colors.accent, "DPS")
	if damage.key then
		table.insert(buttons, { x = ix, y = cy, w = valueW, h = 50, sourceKey = damage.key })
	end
	cy = cy + 54
	local label = damage.finite and damage.label:gsub("^%l", string.upper) or "PoB's calculation came out infinite for this skill: check how it is triggered or set up, or pick another main skill."
	local labelColor = damage.finite and colors.muted or colors.warn
	if damage.finite then
		ui.fitted(ix, cy, fontSize.body, "UI", labelColor, label, inner)
	else
		theme.text(ix, cy, fontSize.body, "UI", labelColor, label)
	end
	if not damage.finite then
		cy = drawAlternatives(damage, ix, cy + 28, inner, buttons, actions) - 32
	end
	-- Own line: the headline's label can take the whole width (minion counts, names).
	if damage.fullDPS then
		local full = theme.esc("muted") .. "All included skills together: " .. theme.esc("text") .. theme.number(damage.fullDPS)
			.. (damage.culling and theme.esc("muted") .. " (" .. theme.number(damage.culling) .. " from culling)" or "")
		cy = cy + 22
		ui.fitted(ix, cy, fontSize.body, "UI", colors.text, full, inner)
	end
	cy = cy + 32
	for _, hint in ipairs(damage.hints) do
		cy = drawHint(hint, ix, cy, inner, buttons) + 16
	end
	if #damage.parts > 0 and damage.total > 0 and damage.finite then
		cy = drawDamageParts(damage, ix, cy, inner)
	end
	cy = tileRow(ix, cy, inner, damage.tiles, 64, false, buttons) + 22
	cy = drawAssumes(damage, ix, cy, inner, buttons, actions)
	local bottom = cy + CARD_PAD
	SetDrawLayer(nil, 1)
	ui.card(x, top, w, bottom - top)
	return bottom
end

-- Bars drawn as segments, so lengths compare at a glance.
local SEGMENT_W, SEGMENT_GAP = 4, 2

local function segmentedBar(x, y, w, h, fraction, color)
	theme.rect(x, y + h / 2 - 2, w, 4, colors.track, 2)
	local filled = math.max(SEGMENT_W, w * fraction)
	for sx = x, x + filled - SEGMENT_W, SEGMENT_W + SEGMENT_GAP do
		theme.rect(sx, y, SEGMENT_W, h, color, 1)
	end
end

-- "⚠ Critical weakness" on a bar that is far below the others.
local function weaknessBadge(right, y)
	local label = "\226\154\160 Critical weakness"
	local w = theme.width(fontSize.small, "UI BOLD", label) + 16
	theme.box(right - w, y - 3, w, 22, colors.badFill, colors.badBorder, theme.radius.control)
	theme.text(right - w + 8, y + 1, fontSize.small, "UI BOLD", colors.badText, label)
end

local function drawHits(defense, x, y, w, buttons)
	theme.text(x, y, fontSize.body, "UI", colors.muted, "Biggest single hit you survive")
	y = y + 28
	local largest = 1
	for _, row in ipairs(defense.hits) do
		if not row.immune then
			largest = math.max(largest, row.value)
		end
	end
	local labelW, valueW = 96, 96
	local barX, barW = x + labelW, w - labelW - valueW - 12
	for _, row in ipairs(defense.hits) do
		theme.text(x, y, fontSize.body, "UI", colors.text, row.label)
		local fraction = row.immune and 1 or math.min(1, row.value / largest)
		local barColor = row.immune and colors.goodBar or row.weak and colors.badBar or row.barColor
		segmentedBar(barX, y + 1, barW, 14, fraction, barColor)
		if row.weak then
			weaknessBadge(barX + barW, y)
		end
		local valueColor = row.immune and colors.good or row.weak and colors.bad or colors.text
		local valueText = row.immune and "immune" or (row.weak and "\226\154\160 " or "") .. theme.number(row.value)
		theme.text(x + w, y, fontSize.body, "UI BOLD", valueColor, valueText, "RIGHT_X")
		table.insert(buttons, { x = x, y = y - 4, w = w, h = 26, sourceKey = "EHP" })
		y = y + 30
	end
	return y + 10
end

local function drawDefense(model, x, y, w, buttons)
	local inner = w - CARD_PAD * 2
	local ix = x + CARD_PAD
	local defense = model.defense
	local top = y
	SetDrawLayer(nil, 2)
	local cy = ui.cardHeader(x, y, w, "Defense")
	if defense.ehp then
		local label = "Total damage you can absorb"
		local labelW = theme.width(fontSize.body, "UI", label)
		theme.text(ix + inner, y + 20, fontSize.body, "UI", colors.muted, label, "RIGHT_X")
		local value = theme.number(defense.ehp)
		local valueW = theme.width(fontSize.title, "UI BOLD", value)
		theme.text(ix + inner - labelW - 10, y + 15, fontSize.title, "UI BOLD", colors.goodBar, value, "RIGHT_X")
		table.insert(buttons, { x = ix + inner - labelW - 10 - valueW, y = y + 12, w = labelW + valueW + 10, h = 28, sourceKey = "EHP" })
	end
	if #defense.hits > 0 then
		cy = drawHits(defense, ix, cy, inner, buttons)
	end
	cy = tileRow(ix, cy, inner, { unpack(defense.tiles, 1, 4) }, 74, true, buttons)
	local bottom = cy + CARD_PAD
	SetDrawLayer(nil, 1)
	ui.card(x, top, w, bottom - top)
	return bottom
end

local function insightHeight(item, w)
	return 20 + 20 + #theme.wrap(fontSize.body, "UI", item.text, w - 64) * 19 + 14
end

-- One "worth knowing" entry: a tinted box with a colored edge, icon, title and text.
local function drawInsight(item, x, y, w)
	local style = KIND_STYLE[item.kind]
	local h = insightHeight(item, w)
	theme.box(x, y, w, h, style.fill, style.border, theme.radius.tile)
	theme.rect(x, y, 3, h, style.title, 1)
	ui.icon(style.icon, x + 18, y + 16, style.title, style.fill)
	theme.text(x + 46, y + 16, fontSize.body, "UI BOLD", style.title, item.title:upper())
	local ly = y + 38
	for _, line in ipairs(theme.wrap(fontSize.body, "UI", item.text, w - 64)) do
		theme.text(x + 46, ly, fontSize.body, "UI", colors.body, line)
		ly = ly + 19
	end
	return y + h
end

local function drawInsights(model, x, y, w, buttons, actions)
	local top = y
	SetDrawLayer(nil, 2)
	local cy = ui.cardHeader(x, y, w, #model.insights > 0 and "Worth knowing" or "Summary")
	local copyLabel = actions.summaryCopied and "Copied" or "Copy summary"
	table.insert(buttons, cardButton(x + w - CARD_PAD - buttonWidth(copyLabel), y + 12, copyLabel, actions.copySummary))
	if #model.insights == 0 then
		theme.text(x + CARD_PAD, cy, fontSize.body, "UI", colors.muted, "Nothing stands out: no uncapped resistances, missing gear or warnings.")
		cy = cy + 20
	end
	for _, item in ipairs(model.insights) do
		cy = drawInsight(item, x + CARD_PAD, cy, w - CARD_PAD * 2) + 10
	end
	local bottom = cy + CARD_PAD - 10
	SetDrawLayer(nil, 1)
	ui.card(x, top, w, bottom - top)
	return bottom
end

local function drawGear(model, x, y, w, buttons, actions)
	if #model.gear == 0 then
		return y
	end
	local top = y
	SetDrawLayer(nil, 2)
	local cy = ui.cardHeader(x, y, w, "Gear")
	local ix, inner = x + CARD_PAD, w - CARD_PAD * 2
	theme.text(ix, cy, fontSize.body, "UI", colors.muted, "What you lose without each item. Click one to find it on trade.")
	cy = cy + 28
	local rowH, labelW = 30, 96
	for _, piece in ipairs(model.gear) do
		if ui.hovered(x + 8, cy, w - 16, rowH) then
			theme.rect(x + 8, cy, w - 16, rowH, colors.raised, theme.radius.control)
		end
		theme.text(ix, cy + 7, fontSize.body, "UI", colors.muted, piece.label)
		local impactW = 0
		local impact = piece.impact
		if impact and math.max(impact.damage, impact.defense) >= 0.01 then
			local isDamage = impact.damage >= impact.defense
			local share = math.floor((isDamage and impact.damage or impact.defense) * 100 + 0.5)
			local label = string.format("-%d%% %s", share, isDamage and "dmg" or "def")
			local labelColor = share >= 20 and colors.bad or colors.muted
			if piece.weakest then
				label, labelColor = "weakest  " .. label, colors.warn
			end
			theme.text(ix + inner, cy + 7, fontSize.body, "UI BOLD", labelColor, label, "RIGHT_X")
			impactW = theme.width(fontSize.body, "UI BOLD", label) + 10
		end
		local name = ui.fit(fontSize.body, "UI", piece.name, inner - labelW - impactW)
		theme.text(ix + labelW, cy + 7, fontSize.body, "UI", colors.text, piece.color .. name)
		table.insert(buttons, { x = x + 8, y = cy, w = w - 16, h = rowH, slotName = piece.slotName, onClick = function() actions.findOnTrade(piece.slotName) end })
		cy = cy + rowH
	end
	local bottom = cy + CARD_PAD - 8
	SetDrawLayer(nil, 1)
	ui.card(x, top, w, bottom - top)
	return bottom
end

-- Minion groups: what each one raises, how many, and what it is worth. A row opens the group
-- on the Skills tab, where it is set up.
-- model.minions: { rows = { { name, skill, count, value, valueColor, warn, index } }, notes = { { text, color } } }
local function drawMinions(model, x, y, w, buttons, actions)
	local rows = model.minions.rows or { }
	if #rows == 0 then
		return y
	end
	local top = y
	SetDrawLayer(nil, 2)
	local cy = ui.cardHeader(x, y, w, "Minions")
	local ix, inner = x + CARD_PAD, w - CARD_PAD * 2
	theme.text(ix, cy, fontSize.body, "UI", colors.muted, "Each minion group: how many PoB counts and what they deal. Click one to set it up.")
	cy = cy + 28
	local rowH = 30
	for _, row in ipairs(rows) do
		if ui.hovered(x + 8, cy, w - 16, rowH) then
			theme.rect(x + 8, cy, w - 16, rowH, colors.raised, theme.radius.control)
		end
		local value = row.value or "measuring..."
		theme.text(ix + inner, cy + 7, fontSize.body, "UI BOLD", row.valueColor or colors.text, value, "RIGHT_X")
		local valueW = theme.width(fontSize.body, "UI BOLD", value) + 16
		local left = (row.warn and theme.esc("warn") .. "\226\154\160 " or "") .. theme.esc("text") .. row.name
			.. (row.countText and theme.esc("accentText") .. "  " .. row.countText or "")
			.. theme.esc("faint") .. "  " .. row.skill
		-- One line per row: long group names (six spectres) end in "...".
		theme.text(ix, cy + 7, fontSize.body, "UI", colors.text, ui.fit(fontSize.body, "UI", left, inner - valueW))
		table.insert(buttons, { x = x + 8, y = cy, w = w - 16, h = rowH, onClick = function() actions.openSkillGroup(row.index) end })
		cy = cy + rowH
	end
	for _, note in ipairs(model.minions.notes or { }) do
		cy = cy + 6 + ui.wrapped(ix, cy + 6, fontSize.small, "UI", note.color or colors.faint, note.text, inner)
	end
	local bottom = cy + CARD_PAD - 8
	SetDrawLayer(nil, 1)
	ui.card(x, top, w, bottom - top)
	return bottom
end

-- Which loadout the numbers come from. Picking a tree from one loadout and items from
-- another is allowed; the numbers are then that mix, so it is said up front.
-- model.loadout: { name, parts = { { label, title } }, mixed }
local function drawLoadout(model, x, y, w, buttons, actions)
	local loadout = model.loadout
	if not loadout then
		return y
	end
	if not loadout.mixed then
		local text = theme.esc("muted") .. "Loadout: " .. theme.esc("text") .. loadout.name
		ui.fitted(x, y, fontSize.body, "UI", colors.text, text, w)
		return y + 22 + GAP / 2
	end
	local names = { }
	for _, part in ipairs(loadout.parts) do
		table.insert(names, part.label .. " \"" .. part.title .. "\"")
	end
	local hint = {
		text = "Sets from different loadouts: " .. table.concat(names, ", ") .. ". The numbers are this mix, not one loadout.",
		label = "Pick a loadout",
		onClick = actions.openLoadouts,
	}
	return drawHint(hint, x, y, w, buttons) + GAP
end

-- Draws into the tab area, scrolled up by `scroll` px. Returns the clickable buttons
-- { x, y, w, h, onClick } in screen space and the content's full height.
-- actions: { openAssumptions = fn(), findOnTrade = fn(slotName) }
function overview.draw(model, viewport, scroll, actions)
	local buttons = { }
	SetViewport(viewport.x, viewport.y, viewport.width, viewport.height)
	-- Above PoB's tab content (layer 0), below its top bar and sidebar (layer 5) and tooltips.
	SetDrawLayer(1, 0)
	theme.rect(0, 0, viewport.width, viewport.height, colors.ground)
	local width = viewport.width - PAD * 2
	local top = PAD - (scroll or 0)
	top = drawLoadout(model, PAD, top, width, buttons, actions)
	local bottom
	if viewport.width >= 1100 then
		local leftW = math.floor((width - GAP) * 0.46)
		local rightX, rightW = PAD + leftW + GAP, width - leftW - GAP
		local left = drawDamage(model, PAD, top, leftW, buttons, actions) + GAP
		left = drawMinions(model, PAD, left, leftW, buttons, actions)
		left = left + (#(model.minions.rows or { }) > 0 and GAP or 0)
		left = drawGear(model, PAD, left, leftW, buttons, actions)
		local right = drawDefense(model, rightX, top, rightW, buttons) + GAP
		right = drawInsights(model, rightX, right, rightW, buttons, actions)
		bottom = math.max(left, right)
	else
		local y = drawDamage(model, PAD, top, width, buttons, actions) + GAP
		y = drawMinions(model, PAD, y, width, buttons, actions)
		y = y + (#(model.minions.rows or { }) > 0 and GAP or 0)
		y = drawDefense(model, PAD, y, width, buttons) + GAP
		y = drawInsights(model, PAD, y, width, buttons, actions) + GAP
		bottom = drawGear(model, PAD, y, width, buttons, actions)
	end
	SetDrawLayer(nil, 0)
	SetViewport()
	for _, button in ipairs(buttons) do
		button.x, button.y = button.x + viewport.x, button.y + viewport.y
	end
	return buttons, bottom - top + PAD * 2
end

-- The "Your build" panel shows these next to the key stats.
overview.resources = resources
overview.ailments = ailments

return overview
