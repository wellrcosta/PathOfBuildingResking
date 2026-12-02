-- Build overview: what a build deals, what it survives, and what to know about it.
-- `model` turns PoB's calculation output (same keys in PoE1 and PoE2) into display data;
-- `draw` renders it. Cards and warnings only appear when the build has the stat.

local theme = require("reskin.theme")
local colors = theme.colors

local overview = { }

local PAD = 24
local GAP = 20
local CARD_PAD = 22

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
		{ "Physical", "Physical", colors.physical },
		{ "Fire", "Fire", colors.fire },
		{ "Cold", "Cold", colors.cold },
		{ "Lightning", "Lightning", colors.lightning },
		{ "Chaos", "Chaos", colors.chaos },
	}) do
		local value = output[row[2] .. "MaximumHitTaken"]
		if value then
			table.insert(rows, { label = row[1], value = value, color = row[3], immune = value == math.huge })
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

local KIND_ORDER = { bad = 1, warn = 2, info = 3 }

function overview.model(output, info)
	-- Minion skills keep their damage under output.Minion; the player's own is then ~0.
	local source, subject = output, nil
	if type(output.Minion) == "table" and totalDamage(output.Minion) > totalDamage(output) then
		source, subject = output.Minion, "minion"
	end
	local total, parts = totalDamage(source)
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
			label = subject and "total minion damage per second" or "total damage per second",
			fullDPS = positive(output.FullDPS) and output.FullDPS > total * 1.01 and output.FullDPS or nil,
			parts = parts,
			tiles = {
				{ label = "average hit", key = key("Damage"), value = theme.number(positive(source.AverageHit) or source.AverageDamage) },
				{ label = (subject and info.minionIsAttack or not subject and info.isAttack) and "attacks per second" or "casts per second", key = key("Damage"), value = source.Speed and string.format("%.2f", source.Speed) or "-" },
				{ label = "crit chance", key = key("CritChance"), value = theme.percent(source.CritChance) },
				{ label = "crit multiplier", key = key("CritMultiplier"), value = positive(source.CritMultiplier) and string.format("x%.2f", source.CritMultiplier) or "can't crit" },
			},
			assumptions = info.assumptions or { },
			withoutBuffs = info.withoutBuffs,
		},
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
	bad = { fill = "2E1A22", border = "7A2E2A", title = colors.bad },
	warn = { fill = "33260C", border = "7A5A1A", title = colors.warn },
	info = { fill = "122437", border = "235A7A", title = "6FD0FF" },
}

local function card(x, y, w, h)
	theme.box(x, y, w, h, colors.panel, colors.line, 12)
end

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

-- detailed: small label on top, value, note below (defense); otherwise big value, label below.
local function tileRow(x, y, w, tiles, height, detailed, buttons)
	local count = #tiles
	if count == 0 then
		return y
	end
	local gap = 12
	local tileW = (w - gap * (count - 1)) / count
	for i, tile in ipairs(tiles) do
		local tx = x + (i - 1) * (tileW + gap)
		theme.rect(tx, y, tileW, height, colors.tile, 10)
		if buttons then
			tileSources(buttons, tile, tx, y, tileW, height, detailed and y + 28 or y + 10, detailed and 17 or 20)
		end
		if detailed then
			theme.text(tx + 14, y + 10, 13, "UI", colors.muted, tile.label)
			theme.text(tx + 14, y + 28, 17, "UI BOLD", colors.text, tile.value)
			if tile.note then
				theme.text(tx + 14, y + 50, 13, "UI", tile.noteColor or colors.muted, tile.note)
			end
		else
			theme.text(tx + 14, y + 10, 20, "UI BOLD", colors.text, tile.value)
			theme.text(tx + 14, y + 36, 13, "UI", colors.muted, tile.label)
		end
	end
	return y + height
end

-- Pills that wrap; returns the y below them.
local function chips(x, y, w, labels)
	local cx, cy = x, y
	for _, label in ipairs(labels) do
		local chipW = theme.width(14, "UI", label) + 24
		if cx > x and cx + chipW > x + w then
			cx, cy = x, cy + 36
		end
		theme.rect(cx, cy, chipW, 28, colors.track, 14)
		theme.text(cx + 12, cy + 6, 14, "UI", colors.text, label)
		cx = cx + chipW + 8
	end
	return cy + 28
end

-- Skills PoB can calculate, offered as the main skill when the current one comes out infinite.
local function drawAlternatives(damage, x, y, width, buttons, actions)
	local list = damage.alternatives or { }
	if #list == 0 then
		theme.text(x, y, 14, "UI", colors.muted, damage.alternativesDone and "No other skill group has damage PoB can calculate." or "Looking for skills PoB can calculate...")
		return y + 30
	end
	theme.text(x, y, 14, "UI BOLD", colors.text, "Skills PoB can calculate in this build")
	y = y + 26
	for _, alternative in ipairs(list) do
		theme.text(x, y + 6, 15, "UI", colors.text, alternative.label)
		theme.text(x + width - 190, y + 6, 15, "UI BOLD", colors.text, theme.number(alternative.damage), "RIGHT_X")
		local label = "Use as main skill"
		local bw = theme.width(13, "UI", label) + 24
		local button = { x = x + width - bw, y = y, w = bw, h = 30, onClick = function() actions.setMainSkill(alternative.index) end }
		theme.box(button.x, button.y, bw, 30, colors.panel, "3D4B7A", 8)
		theme.text(button.x + 12, button.y + 7, 13, "UI", colors.text, label)
		table.insert(buttons, button)
		y = y + 38
	end
	return y + 4
end

local function drawDamage(model, x, y, w, buttons, actions)
	local inner = w - CARD_PAD * 2
	local ix = x + CARD_PAD
	local damage = model.damage
	local top = y
	-- Height is only known after layout: draw contents first on a higher sublayer.
	SetDrawLayer(nil, 2)
	local cy = y + 20
	theme.text(ix, cy, 18, "UI BOLD", colors.text, "Damage")
	if model.skillName then
		theme.text(ix + inner, cy + 2, 15, "UI", colors.muted, model.skillName, "RIGHT_X")
	end
	cy = cy + 40
	theme.text(ix, cy, 56, "UI BOLD", colors.text, theme.number(damage.total))
	if damage.key then
		table.insert(buttons, { x = ix, y = cy, w = theme.width(56, "UI BOLD", theme.number(damage.total)), h = 60, sourceKey = damage.key })
	end
	cy = cy + 60
	local label = damage.finite and damage.label or "PoB's calculation came out infinite for this skill: check how it is triggered or set up, or pick another main skill."
	theme.text(ix, cy, 15, "UI", damage.finite and colors.muted or colors.warn, label)
	if not damage.finite then
		cy = drawAlternatives(damage, ix, cy + 28, inner, buttons, actions) - 32
	end
	if damage.fullDPS then
		local full = theme.esc("muted") .. "All included skills together: " .. theme.esc("text") .. theme.number(damage.fullDPS)
		theme.text(ix + inner, cy, 15, "UI", colors.text, full, "RIGHT_X")
	end
	cy = cy + 32
	if #damage.parts > 0 and damage.total > 0 and damage.finite then
		theme.rect(ix, cy, inner, 10, colors.track, 5)
		local bx = ix
		for _, part in ipairs(damage.parts) do
			local partW = inner * part.value / damage.total
			if partW >= 1 then
				theme.rect(bx, cy, partW, 10, part.color, 5)
			end
			bx = bx + partW
		end
		cy = cy + 20
		local lx = ix
		for _, part in ipairs(damage.parts) do
			local label = theme.esc("text") .. theme.number(part.value) .. " " .. theme.esc("muted") .. part.label
			theme.text(lx, cy, 14, "UI", colors.text, label)
			lx = lx + theme.width(14, "UI", label) + 22
		end
		cy = cy + 32
	end
	cy = tileRow(ix, cy, inner, damage.tiles, 62, false, buttons) + 22
	theme.rect(ix, cy, inner, 1, colors.line)
	cy = cy + 16
	theme.text(ix, cy, 15, "UI BOLD", colors.text, "This number assumes")
	local buttonLabel = "Edit assumptions"
	local buttonW = theme.width(14, "UI", buttonLabel) + 28
	local button = { x = ix + inner - buttonW, y = cy - 6, w = buttonW, h = 32, onClick = actions.openAssumptions }
	theme.box(button.x, button.y, button.w, button.h, colors.panel, "3D4B7A", 8)
	theme.text(button.x + 14, button.y + 8, 14, "UI", colors.text, buttonLabel)
	table.insert(buttons, button)
	cy = cy + 36
	if #damage.assumptions > 0 then
		cy = chips(ix, cy, inner, damage.assumptions) + 14
		if damage.withoutBuffs and damage.total > 0 and damage.finite then
			local share = math.floor(damage.withoutBuffs / damage.total * 100 + 0.5)
			local line = theme.esc("muted") .. "Without these buffs and conditions: " .. theme.esc("text") .. theme.number(damage.withoutBuffs)
				.. theme.esc("muted") .. string.format(" damage per second (%d%% of the total).", share)
			theme.text(ix, cy, 15, "UI", colors.text, line)
			cy = cy + 22
			theme.text(ix, cy, 14, "UI", colors.muted, "If you don't keep them up in the game, expect something closer to this.")
			cy = cy + 20
		else
			theme.text(ix, cy, 14, "UI", colors.muted, "If you don't keep these up in the game, your real damage is lower.")
			cy = cy + 20
		end
	else
		theme.text(ix, cy, 14, "UI", colors.muted, "No buffs or enemy conditions are turned on.")
		cy = cy + 20
	end
	local bottom = cy + CARD_PAD
	SetDrawLayer(nil, 1)
	card(x, top, w, bottom - top)
	return bottom
end

local function drawDefense(model, x, y, w, buttons)
	local inner = w - CARD_PAD * 2
	local ix = x + CARD_PAD
	local defense = model.defense
	local top = y
	SetDrawLayer(nil, 2)
	local cy = y + 20
	theme.text(ix, cy, 18, "UI BOLD", colors.text, "Defense")
	if defense.ehp then
		local label = theme.esc("text") .. theme.number(defense.ehp) .. theme.esc("muted") .. "  total damage you can absorb"
		theme.text(ix + inner, cy + 2, 15, "UI", colors.text, label, "RIGHT_X")
		local labelW = theme.width(15, "UI", label)
		table.insert(buttons, { x = ix + inner - labelW, y = cy, w = labelW, h = 22, sourceKey = "EHP" })
	end
	cy = cy + 40
	if #defense.hits > 0 then
		theme.text(ix, cy, 14, "UI", colors.muted, "Biggest single hit you survive")
		cy = cy + 26
		local largest = 1
		for _, row in ipairs(defense.hits) do
			if not row.immune then
				largest = math.max(largest, row.value)
			end
		end
		local labelW, valueW = 100, 90
		local barX, barW = ix + labelW, inner - labelW - valueW - 14
		for _, row in ipairs(defense.hits) do
			theme.text(ix, cy, 15, "UI", row.color, row.label)
			theme.rect(barX, cy + 4, barW, 12, colors.track, 6)
			local weak = row.weak
			local barColor = row.immune and colors.goodBar or weak and colors.badBar or colors.neutralBar
			local fraction = row.immune and 1 or math.min(1, row.value / largest)
			theme.rect(barX, cy + 4, math.max(12, barW * fraction), 12, barColor, 6)
			local valueColor = row.immune and colors.good or weak and colors.bad or colors.text
			theme.text(ix + inner, cy, 15, "UI BOLD", valueColor, row.immune and "immune" or theme.number(row.value), "RIGHT_X")
			table.insert(buttons, { x = ix, y = cy - 3, w = inner, h = 24, sourceKey = "EHP" })
			cy = cy + 26
		end
		cy = cy + 10
	end
	cy = tileRow(ix, cy, inner, { unpack(defense.tiles, 1, 4) }, 74, true, buttons)
	local bottom = cy + CARD_PAD
	SetDrawLayer(nil, 1)
	card(x, top, w, bottom - top)
	return bottom
end

local function drawGear(model, x, y, w, buttons, actions)
	if #model.gear == 0 then
		return y
	end
	local rowH = 30
	local h = 20 + 26 + 22 + #model.gear * rowH + 12
	SetDrawLayer(nil, 1)
	card(x, y, w, h)
	SetDrawLayer(nil, 2)
	theme.text(x + 18, y + 16, 15, "UI BOLD", colors.text, "Gear")
	theme.text(x + 18, y + 42, 13, "UI", colors.muted, "What you lose without each item. Click one to find it on trade.")
	local ry = y + 68
	local labelW = 96
	for _, piece in ipairs(model.gear) do
		theme.text(x + 18, ry + 6, 14, "UI", colors.muted, piece.label)
		local name = piece.name
		local impactW = 0
		local impact = piece.impact
		if impact and math.max(impact.damage, impact.defense) >= 0.01 then
			local isDamage = impact.damage >= impact.defense
			local share = math.floor((isDamage and impact.damage or impact.defense) * 100 + 0.5)
			local label = string.format("-%d%% %s", share, isDamage and "dmg" or "def")
			theme.text(x + w - 18, ry + 6, 13, "UI BOLD", share >= 20 and colors.bad or colors.muted, label, "RIGHT_X")
			impactW = theme.width(13, "UI BOLD", label) + 10
		end
		local maxW = w - 36 - labelW - impactW
		while theme.width(14, "UI", name) > maxW and #name > 4 do
			name = name:sub(1, -5) .. "..."
		end
		theme.text(x + 18 + labelW, ry + 6, 14, "UI", colors.text, piece.color .. name)
		table.insert(buttons, { x = x + 8, y = ry, w = w - 16, h = rowH, slotName = piece.slotName, onClick = function() actions.findOnTrade(piece.slotName) end })
		ry = ry + rowH
	end
	return y + h
end

-- A Resources value, right-aligned at `right`. Rows with parts (attributes) get one hover
-- area per part, so each number explains itself.
local function drawResourceValue(row, right, y, buttons)
	if not row.parts then
		theme.text(right, y, 14, "UI", colors.text, row[2], "RIGHT_X")
		return
	end
	local px = right - theme.width(14, "UI", row[2])
	for index, part in ipairs(row.parts) do
		local partW = theme.width(14, "UI", part.text)
		theme.text(px, y, 14, "UI", colors.text, part.text)
		table.insert(buttons, { x = px - 2, y = y - 3, w = partW + 4, h = 22, sourceKey = part.key })
		px = px + partW
		if index < #row.parts then
			theme.text(px, y, 14, "UI", colors.text, ", ")
			px = px + theme.width(14, "UI", ", ")
		end
	end
end

local AILMENT_COLORS = { immune = colors.good, avoid = colors.text, none = colors.faint }

-- Two columns: each ailment and whether you are immune, avoid it sometimes, or not at all.
local function drawAilments(model, x, y, w)
	local rows = model.ailments or { }
	if #rows == 0 then
		return y
	end
	local perColumn = math.ceil(#rows / 2)
	local h = 20 + 26 + 22 + perColumn * 22 + 10
	SetDrawLayer(nil, 1)
	card(x, y, w, h)
	SetDrawLayer(nil, 2)
	theme.text(x + 18, y + 16, 15, "UI BOLD", colors.text, "Ailments")
	theme.text(x + 18, y + 40, 12, "UI", colors.faint, "Immune, or your chance to avoid each one.")
	local colW = (w - 36 - 24) / 2
	for index, row in ipairs(rows) do
		local column = index > perColumn and 1 or 0
		local cx = x + 18 + column * (colW + 24)
		local ry = y + 66 + ((index - 1) % perColumn) * 22
		theme.text(cx, ry, 14, "UI", colors.muted, row.label)
		theme.text(cx + colW, ry, 14, "UI BOLD", AILMENT_COLORS[row.kind], row.text, "RIGHT_X")
	end
	return y + h + 14
end

local function drawSide(model, x, y, w, buttons, actions)
	SetDrawLayer(nil, 2)
	local cy = y
	theme.text(x, cy, 18, "UI BOLD", colors.text, #model.insights > 0 and "Worth knowing" or "Summary")
	local copyLabel = actions.summaryCopied and "Copied" or "Copy summary"
	local copyW = theme.width(13, "UI", copyLabel) + 24
	local copyButton = { x = x + w - copyW, y = cy - 4, w = copyW, h = 28, onClick = actions.copySummary }
	theme.box(copyButton.x, copyButton.y, copyW, 28, colors.panel, actions.summaryCopied and colors.goodBar or "3D4B7A", 7)
	theme.text(copyButton.x + 12, copyButton.y + 7, 13, "UI", actions.summaryCopied and colors.good or colors.text, copyLabel)
	table.insert(buttons, copyButton)
	cy = cy + 34
	for _, item in ipairs(model.insights) do
		local style = KIND_STYLE[item.kind]
		local lines = theme.wrap(14, "UI", item.text, w - 36)
		local h = 18 + 22 + #lines * 20 + 16
		SetDrawLayer(nil, 1)
		theme.box(x, cy, w, h, style.fill, style.border, 12)
		SetDrawLayer(nil, 2)
		theme.text(x + 18, cy + 16, 15, "UI BOLD", style.title, item.title)
		local ly = cy + 40
		for _, line in ipairs(lines) do
			theme.text(x + 18, ly, 14, "UI", "DCD6CC", line)
			ly = ly + 20
		end
		cy = cy + h + 14
	end
	if #model.resources > 0 then
		local h = 20 + 26 + #model.resources * 24 + 12
		SetDrawLayer(nil, 1)
		card(x, cy, w, h)
		SetDrawLayer(nil, 2)
		theme.text(x + 18, cy + 16, 15, "UI BOLD", colors.text, "Resources")
		local ry = cy + 46
		for _, row in ipairs(model.resources) do
			theme.text(x + 18, ry, 14, "UI", colors.muted, row[1])
			drawResourceValue(row, x + w - 18, ry, buttons)
			if row.key then
				table.insert(buttons, { x = x + 18, y = ry - 3, w = w - 36, h = 22, sourceKey = row.key })
			end
			ry = ry + 24
		end
		cy = cy + h + 14
	end
	cy = drawAilments(model, x, cy, w)
	return drawGear(model, x, cy, w, buttons, actions)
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
	local twoColumns = viewport.width >= 1100
	local mainW = twoColumns and math.floor((width - GAP) * 0.64) or width
	local top = PAD - (scroll or 0)
	local y = drawDamage(model, PAD, top, mainW, buttons, actions) + GAP
	y = drawDefense(model, PAD, y, mainW, buttons)
	local bottom
	if twoColumns then
		bottom = math.max(y, drawSide(model, PAD + mainW + GAP, top, width - mainW - GAP, buttons, actions))
	else
		bottom = drawSide(model, PAD, y + GAP, width, buttons, actions)
	end
	SetDrawLayer(nil, 0)
	SetViewport()
	for _, button in ipairs(buttons) do
		button.x, button.y = button.x + viewport.x, button.y + viewport.y
	end
	return buttons, bottom - top + PAD * 2
end

return overview
