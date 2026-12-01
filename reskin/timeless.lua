-- Finding a timeless jewel on trade by the stats you want, like vilsol's timeless-jewels finder.
-- A seed decides what the jewel does to each passive it reaches, and that depends on the
-- socket: so everything here is for this socket and the passives you have allocated there
-- (in its radius; for Abyss jewels, the ones a seed picks anywhere in your tree).
-- 1. Your socket: those passives, what your seed turns them into and what that is worth.
-- 2. Stats to look for: every stat some seed can put on those passives, with the best total a
--    seed reaches. You pick the ones you want (the ones your seed gives where it matters
--    start picked).
-- 3. Every seed is read from PoB's own timeless jewel data and ranked by the picked stats;
--    the best ones go to the trade site.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local trial = require("reskin.trial")
local colors = theme.colors

local timeless = { }

local SEEDS_PER_FRAME = 1000
-- The trade site takes about 34 seed filters per search without logging in ("Query is too
-- complex" past that): one search holds the best 34 seeds, split between the conquerors.
local MAX_SEED_FILTERS = 34
local RESULT_ROWS = 10
local JEWEL_TYPE_BY_CONQUEROR = {
	vaal = 1, karui = 2, maraketh = 3, templar = 4, eternal = 5, kalguur = 6,
	abyss_murderous = 7, abyss_searching = 8, abyss_hypnotic = 9, abyss_ghastly = 10, abyss_special = 11,
}
-- Abyss jewels (Tecrod ... Zorath) change passives chosen by the seed, not every one in a radius.
local FIRST_ABYSS_TYPE = 7
local ZORATH = 11
-- Unique names to search for: an imported item can carry another title ("Elegant Hubris 40320").
local UNIQUE_NAMES = {
	"Glorious Vanity", "Lethal Pride", "Brutal Restraint", "Militant Faith", "Elegant Hubris", "Heroic Tragedy",
	"Festering Vengeance", "Extinguishing Grasp", "Baleful Dominion", "Destructive Aspiration", "Reclaimed Malevolence",
}
-- Rows of the "your socket" list: keystone first, then notables, then small passives.
local KIND_ORDER = { Keystone = 1, Notable = 2 }

local states = setmetatable({ }, { __mode = "k" })

local function legion()
	return main.modes.BUILD.spec.tree.legion
end

-- What a seed puts on one passive -----------------------------------------------------------
-- A list of entries { node = legion node or addition, rolls = { ... } | component = ... }.

-- Classic jewels, from PoB's LUT: a replacement node or addition, with Glorious Vanity's rolls
-- (after the node for a replacement, in the second half for additions).
local function classicEntries(seed, nodeId, jewelType)
	local ok, tbl = pcall(data.readLUT, seed, nodeId, jewelType)
	if not ok or not tbl or not tbl[1] then
		return nil
	end
	local additions = data.timelessJewelAdditions
	if jewelType == 1 and (#tbl == 6 or #tbl == 8) then
		local half, entries = #tbl / 2, { }
		for index = 1, half do
			table.insert(entries, { node = legion().additions[tbl[index] + 1], rolls = { tbl[half + index] } })
		end
		return entries
	end
	local rolls = { unpack(tbl, 2) }
	if tbl[1] >= additions then
		return { { node = legion().nodes[tbl[1] + 1 - additions], rolls = rolls } }
	end
	return { { node = legion().additions[tbl[1] + 1], rolls = rolls } }
end

local function abyssEntries(modification)
	local entries = { }
	for _, component in ipairs(modification) do
		local node = data.resolveAbyssJewelComponent(component, legion())
		if node then
			table.insert(entries, { node = node, component = component })
		end
	end
	return entries
end

-- Every passive one Abyss seed changes, for this socket (and Zorath's path to the class start).
local function abyssChanges(info, seed)
	local ok, changes = pcall(data.readAbyssJewelLUT, seed, info.socketId, info.jewelType, info.path, info.ascendancy)
	return ok and changes or { }
end

-- A stat's value on an entry: the seed's roll, or the stat's own value when it doesn't roll.
local function statValue(entry, stat)
	if entry.component then
		local _, _, roll = data.getAbyssJewelComponentRoll(entry.component, entry.node, stat.index)
		return roll or stat.min
	end
	return entry.rolls and entry.rolls[stat.index] or stat.min
end

-- Stat text with its numbers as "#", from the legion node's own lines. A node with more stats
-- than lines ("Adds # to # Cold Damage": a minimum and a maximum) gives the last line to the rest.
local function statLabel(node, key)
	local lines = node.sd or { }
	for index, statKey in ipairs(node.sortedStats or { }) do
		local line = lines[index] or lines[#lines]
		if statKey == key and line then
			return (line:gsub("%(%-?[%d%.]+%-%-?[%d%.]+%)", "#"):gsub("%-?%d+%.?%d*", "#"))
		end
	end
	return key
end

-- Adds an entry list's stats to `totals`. With a catalog, also records each stat's label and
-- groups the stats sharing one ("# to # Added Cold Damage" is a minimum and a maximum stat),
-- in the node's own order: catalog = { labels = { key = label }, groups = { label = { keys } } }.
local function addStats(totals, entries, catalog)
	for _, entry in ipairs(entries or { }) do
		local node = entry.node
		for key, stat in pairs(node and node.stats or { }) do
			totals[key] = (totals[key] or 0) + statValue(entry, stat)
		end
		for _, key in ipairs(catalog and node and node.sortedStats or { }) do
			if not catalog.labels[key] then
				local label = statLabel(node, key)
				catalog.labels[key] = label
				catalog.groups[label] = catalog.groups[label] or { }
				table.insert(catalog.groups[label], key)
			end
		end
	end
end

-- What a seed puts on one passive (entries), for either kind of jewel.
local function entriesFor(info, seed, nodeId)
	if info.jewelType >= FIRST_ABYSS_TYPE then
		local modification = abyssChanges(info, seed)[nodeId]
		return modification and abyssEntries(modification) or { }
	end
	return classicEntries(seed, nodeId, info.jewelType) or { }
end

-- Every stat a seed gives on the passives that count, summed: { statKey = total }.
local function seedTotals(info, seed, catalog)
	local totals = { }
	if info.jewelType >= FIRST_ABYSS_TYPE then
		for nodeId, modification in pairs(abyssChanges(info, seed)) do
			if info.allocated[nodeId] then
				addStats(totals, abyssEntries(modification), catalog)
			end
		end
	else
		for _, nodeId in ipairs(info.nodeIds) do
			addStats(totals, classicEntries(seed, nodeId, info.jewelType), catalog)
		end
	end
	return totals
end

-- Stats stored per mille or per myriad read as their percentage.
local function shownValue(key, value)
	if key:find("permyriad") then
		value = value / 100
	elseif key:find("permille") then
		value = value / 10
	end
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return (string.format("%.2f", value):gsub("0+$", ""))
end

-- The jewel ------------------------------------------------------------------------------------

-- The conqueror named in the seed line of the variant the item uses (a unique lists one line
-- per conqueror, for its variants).
local function conquerorName(item, seed)
	for _, modLine in ipairs(item.explicitModLines or { }) do
		local inVariant = not item.CheckModLineVariant or item:CheckModLineVariant(modLine)
		local line = StripEscapes(modLine.line)
		if inVariant and line:find(tostring(seed), 1, true) then
			return line:match("(%a+)%s*$")
		end
	end
end

-- Trade stat ids for the conqueror(s) to search: yours, or all of them.
local function conquerorTradeIds(jewelType, name, any)
	local ids = data.timelessJewelTradeIDs[jewelType] and data.timelessJewelTradeIDs[jewelType].keystone or { }
	if not any and name then
		for _, id in ipairs(ids) do
			if id:sub(-#name - 1) == "_" .. name:lower() then
				return { id }
			end
		end
	end
	return ids
end

local function worthOf(build, node)
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, { removeNodes = { [node] = true } })
	if not ok or not output then
		return false
	end
	local function loss(key, fallback)
		return theme.loss(base[key] or (fallback and base[fallback]), output[key] or (fallback and output[fallback]))
	end
	return { damage = loss("CombinedDPS", "TotalDPS"), defense = loss("TotalEHP") }
end

local function nodeText(node)
	local stats = { }
	for _, line in ipairs(node.sd or { }) do
		if line:match("%S") then
			table.insert(stats, line)
		end
	end
	return node.dn .. (#stats > 0 and (": " .. table.concat(stats, " / ")) or "")
end

-- The socket, the passives that count there and what your seed does to them.
local function analyse(build, entry)
	local item = entry.item
	local conqueredBy = item.jewelData and item.jewelData.conqueredBy
	local jewelType = conqueredBy and JEWEL_TYPE_BY_CONQUEROR[conqueredBy.conqueror.type]
	if not jewelType then
		return { unsupported = true }
	end
	local spec = build.spec
	local info = {
		item = item, jewelType = jewelType, seed = conqueredBy.id, socketId = entry.nodeId,
		conqueror = conquerorName(item, conqueredBy.id), passives = { }, nodeIds = { }, allocated = spec.allocNodes,
	}
	local function addPassive(nodeId)
		local original = spec.tree.nodes[nodeId]
		table.insert(info.passives, {
			id = nodeId, original = original.dn, kind = original.type, node = spec.nodes[nodeId],
			becomes = nodeText(spec.nodes[nodeId]),
		})
	end
	if jewelType >= FIRST_ABYSS_TYPE then
		info.path = jewelType == ZORATH and spec:GetShortestPathToClassStart(entry.nodeId) or nil
		info.ascendancy = jewelType == ZORATH and spec.curAscendClassName or nil
		for nodeId in pairs(abyssChanges(info, info.seed)) do
			if spec.allocNodes[nodeId] and spec.tree.nodes[nodeId] and spec.nodes[nodeId] then
				addPassive(nodeId)
			end
		end
	else
		local socket = spec.nodes[entry.nodeId]
		local inRadius = socket and socket.nodesInRadius and item.jewelRadiusIndex and socket.nodesInRadius[item.jewelRadiusIndex] or { }
		-- Small passives change with the seed only under Glorious Vanity; the other jewels give
		-- them the same thing (or nothing) whatever the seed.
		local withSmall = jewelType == 1
		for nodeId in pairs(inRadius) do
			local original = spec.tree.nodes[nodeId]
			local kind = original and original.type
			local counts = kind == "Notable" or kind == "Keystone" or (withSmall and kind == "Normal")
			if spec.allocNodes[nodeId] and counts then
				addPassive(nodeId)
				-- The keystone follows the conqueror, not the seed.
				if kind ~= "Keystone" then
					table.insert(info.nodeIds, nodeId)
				end
			end
		end
	end
	table.sort(info.passives, function(a, b)
		local rankA, rankB = KIND_ORDER[a.kind] or 3, KIND_ORDER[b.kind] or 3
		if rankA ~= rankB then
			return rankA < rankB
		end
		return a.original < b.original
	end)
	return info
end

local function stateFor(build, entry)
	local state = states[entry.item]
	if not state or state.revision ~= build.outputRevision then
		local previous = state
		state = {
			revision = build.outputRevision, info = analyse(build, entry), batch = 1,
			picked = previous and previous.picked, anyConqueror = previous and previous.anyConqueror or false,
		}
		-- Trying another seed changes only the seed: the same socket and passives keep the scan.
		local old = previous and previous.info
		if old and old.socketId == state.info.socketId and old.jewelType == state.info.jewelType
			and table.concat(old.nodeIds or { }, ",") == table.concat(state.info.nodeIds or { }, ",") then
			state.seeds = previous.seeds
		end
		states[entry.item] = state
	end
	return state
end

-- Seeds -----------------------------------------------------------------------------------------

-- First seed, last seed and the step between them. Elegant Hubris seeds are multiples of 20
-- (PoB's tables store them divided); Abyss tables give their own step.
local function seedRange(info)
	local jewelType = info.jewelType
	local seedMin, seedMax = data.timelessJewelSeedMin[jewelType], data.timelessJewelSeedMax[jewelType]
	if jewelType == 5 then
		return seedMin * 20, seedMax * 20, 20
	elseif jewelType >= FIRST_ABYSS_TYPE then
		abyssChanges(info, seedMin)
		local lut = data.timelessJewelLUTs[jewelType]
		return seedMin, seedMax, lut and lut.seedIncrement or 1
	end
	return seedMin, seedMax, 1
end

-- Reads every seed once, a slice per frame: its stat totals, and for each stat the best total
-- any seed reaches.
local function scan(state)
	local info = state.info
	if not state.seeds then
		local first, last, step = seedRange(info)
		state.seeds = { first = first, last = last, step = step, cursor = first, list = { }, best = { }, labels = { }, groups = { } }
	end
	local seeds = state.seeds
	if seeds.done then
		return
	end
	local sliceEnd = math.min(seeds.last, seeds.cursor + (SEEDS_PER_FRAME - 1) * seeds.step)
	for seed = seeds.cursor, sliceEnd, seeds.step do
		local totals = seedTotals(info, seed, seeds)
		table.insert(seeds.list, { seed = seed, totals = totals })
		for key, value in pairs(totals) do
			if math.abs(value) > math.abs(seeds.best[key] or 0) then
				seeds.best[key] = value
			end
		end
	end
	seeds.cursor = sliceEnd + seeds.step
	seeds.progress = (seeds.cursor - seeds.first) / (seeds.last - seeds.first + seeds.step)
	seeds.done = seeds.cursor > seeds.last
end

-- The stats your seed gives on passives that matter to your build start picked.
local function defaultPicks(state)
	local info, picked = state.info, { }
	for _, passive in ipairs(info.passives) do
		local worth = passive.worth
		if worth and math.max(worth.damage, worth.defense) >= 0.005 and passive.kind ~= "Keystone" then
			for _, entry in ipairs(entriesFor(info, info.seed, passive.id)) do
				for key in pairs(entry.node and entry.node.stats or { }) do
					local label = state.seeds.labels[key]
					if label and state.seeds.best[key] then
						picked[label] = true
					end
				end
			end
		end
	end
	return picked
end

-- Picks are stat labels (a label covers a minimum and a maximum stat).
local function pickedSignature(picked)
	local keys = { }
	for key in pairs(picked) do
		table.insert(keys, key)
	end
	table.sort(keys)
	return table.concat(keys, ";")
end

-- Seeds ranked by the picked stats: first by how many of them they give, then by the sum of
-- each one's share of its best total.
local function ranked(state)
	local signature = pickedSignature(state.picked)
	if state.rankedFor == signature then
		return state.ranking
	end
	local best, groups, list = state.seeds.best, state.seeds.groups, { }
	for _, seed in ipairs(state.seeds.list) do
		local count, score = 0, 0
		for label in pairs(state.picked) do
			local keys = groups[label] or { }
			local share = 0
			for _, key in ipairs(keys) do
				local value = seed.totals[key]
				if value and value ~= 0 and best[key] and best[key] ~= 0 then
					share = share + value / best[key]
				end
			end
			if share ~= 0 then
				count = count + 1
				score = score + share / #keys
			end
		end
		if count > 0 then
			table.insert(list, { seed = seed.seed, totals = seed.totals, count = count, score = score })
		end
	end
	table.sort(list, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		elseif a.score ~= b.score then
			return a.score > b.score
		end
		return a.seed < b.seed
	end)
	state.rankedFor, state.ranking, state.batch = signature, list, 1
	return list
end

local function query(state, ranking)
	local info = state.info
	local ids = conquerorTradeIds(info.jewelType, info.conqueror, state.anyConqueror)
	local batchSize = math.max(1, math.floor(MAX_SEED_FILTERS / math.max(#ids, 1)))
	local first = (state.batch - 1) * batchSize + 1
	local filters = { }
	for index = first, math.min(#ranking, first + batchSize - 1) do
		for _, id in ipairs(ids) do
			table.insert(filters, { id = id, value = { min = ranking[index].seed, max = ranking[index].seed } })
		end
	end
	local search = {
		status = { option = require("reskin.trade").LISTING_STATUS },
		name = UNIQUE_NAMES[info.jewelType],
		type = info.item.baseName,
		stats = { { type = "count", value = { min = 1 }, filters = filters } },
	}
	return { query = search, sort = { price = "asc" } }, batchSize, #ids
end

-- Drawing ---------------------------------------------------------------------------------------

local function worthText(worth)
	if worth == nil then
		return "measuring...", colors.faint
	elseif not worth then
		return "", colors.faint
	end
	local biggest = math.max(worth.damage, worth.defense)
	if biggest < 0.005 then
		return "no change", colors.faint
	end
	local label = worth.damage >= worth.defense and "damage" or "defense"
	return string.format("-%d%% %s", math.floor(biggest * 100 + 0.5), label), colors.good
end

-- A card's title and wrapped subtitle; returns where its content starts.
local function cardHeader(x, y, title, subtitle, width)
	theme.text(x + 20, y + 16, 16, "UI BOLD", colors.text, title)
	return y + 44 + ui.wrapped(x + 20, y + 42, 12, "UI", colors.faint, subtitle, width - 40, 16)
end

local function cardHeaderHeight(subtitle, width)
	return 44 + ui.wrappedHeight(12, "UI", subtitle, width - 40, 16)
end

-- 1. The passives that count in this socket and what your seed made of them.
local function drawSocket(build, state, x, y, width)
	local info = state.info
	local cx, inner = x + 20, width - 40
	local worthX = cx + inner - 130
	local textW = worthX - cx - 12
	local function rowHeight(passive)
		return ui.wrappedHeight(13, "UI", passive.original, textW, 17) + ui.wrappedHeight(14, "UI BOLD", passive.becomes, textW, 18) + 14
	end
	local rowsH = 0
	for _, passive in ipairs(info.passives) do
		rowsH = rowsH + rowHeight(passive)
	end
	rowsH = math.max(rowsH, 24)
	local subtitle = info.jewelType >= FIRST_ABYSS_TYPE
		and "The passives you allocated that your seed changes. Another seed changes other passives."
		or "The passives you allocated in this socket's radius. What a seed does depends on the socket: other sockets reach other passives."
	local headerH = cardHeaderHeight(subtitle, width)
	theme.box(x, y, width, headerH + rowsH + 8, colors.panel, colors.line, 12)
	local cy = cardHeader(x, y, "Your socket, with your seed " .. info.seed, subtitle, width)
	local measured = false
	for _, passive in ipairs(info.passives) do
		if passive.worth == nil and not measured then
			passive.worth = worthOf(build, passive.node)
			measured = true
		end
		local title = (passive.kind == "Keystone" and "Keystone: " or "") .. passive.original
		local titleH = ui.wrapped(cx, cy, 13, "UI", colors.muted, title, textW, 17)
		ui.wrapped(cx, cy + titleH, 14, "UI BOLD", colors.text, passive.becomes, textW, 18)
		local text, color = worthText(passive.worth)
		theme.text(worthX, cy + 8, 14, "UI BOLD", color, text)
		cy = cy + rowHeight(passive)
	end
	if #info.passives == 0 then
		theme.text(cx, cy, 14, "UI", colors.muted, "No allocated passives here for the jewel to change.")
	end
	return y + headerH + rowsH + 8 + 16
end

local function measuredAll(info)
	for _, passive in ipairs(info.passives) do
		if passive.worth == nil then
			return false
		end
	end
	return true
end

-- One stat's values, in its group's order: "12-31" for a minimum and a maximum.
local function groupValues(keys, totals)
	local parts = { }
	for _, key in ipairs(keys) do
		local value = totals[key]
		if not value or value == 0 then
			return nil
		end
		table.insert(parts, shownValue(key, value))
	end
	return table.concat(parts, "-")
end

-- Stats (by label) sorted: picked first, then by name.
local function statList(state)
	local list = { }
	for label, keys in pairs(state.seeds.groups) do
		local best = groupValues(keys, state.seeds.best)
		if best then
			table.insert(list, { label = label, keys = keys, best = best })
		end
	end
	table.sort(list, function(a, b)
		local pickedA, pickedB = state.picked[a.label] and 1 or 0, state.picked[b.label] and 1 or 0
		if pickedA ~= pickedB then
			return pickedA > pickedB
		end
		return a.label < b.label
	end)
	return list
end

-- 2. Every stat a seed can give here; click a row to pick it.
local function drawStats(clicks, state, yours, x, y, width)
	local list = statList(state)
	local cx, inner = x + 20, width - 40
	local valuesX = cx + inner - 170
	local labelW = valuesX - cx - 40
	local function rowHeight(stat)
		return math.max(28, ui.wrappedHeight(14, "UI", stat.label, labelW, 18) + 10)
	end
	local rowsH = 0
	for _, stat in ipairs(list) do
		rowsH = rowsH + rowHeight(stat)
	end
	local subtitle = "Every stat a seed can put on those passives, summed over them. Pick the ones you want: seeds are ranked by them."
	local headerH = cardHeaderHeight(subtitle, width) + 22
	theme.box(x, y, width, headerH + rowsH + 12, colors.panel, colors.line, 12)
	local cy = cardHeader(x, y, "Stats to look for", subtitle, width)
	theme.text(valuesX, cy, 12, "UI", colors.faint, "Best seed")
	theme.text(valuesX + 90, cy, 12, "UI", colors.faint, "Yours")
	cy = cy + 22
	for _, stat in ipairs(list) do
		local rowH = rowHeight(stat)
		local picked = state.picked[stat.label]
		if clicks:hovered(cx - 6, cy - 4, inner + 12, rowH) then
			theme.rect(cx - 6, cy - 4, inner + 12, rowH, colors.tile, 6)
		end
		theme.box(cx, cy, 18, 18, picked and "3A2C0E" or colors.tile, picked and colors.accent or "3D4B7A", 4)
		if picked then
			theme.text(cx + 9, cy + 1, 13, "UI BOLD", colors.accentText, "x", "CENTER_X")
		end
		ui.wrapped(cx + 30, cy, 14, picked and "UI BOLD" or "UI", picked and colors.text or colors.muted, stat.label, labelW, 18)
		theme.text(valuesX, cy, 14, "UI BOLD", colors.text, stat.best)
		local mine = groupValues(stat.keys, yours)
		theme.text(valuesX + 90, cy, 14, "UI", mine and colors.text or colors.faint, mine or "-")
		clicks:add({ x = cx - 6, y = cy - 4, w = inner + 12, h = rowH }, function()
			state.picked[stat.label] = not picked or nil
		end)
		cy = cy + rowH
	end
	return y + headerH + rowsH + 12 + 16
end

local function pickedLabels(state)
	local labels = { }
	for label in pairs(state.picked) do
		table.insert(labels, label)
	end
	table.sort(labels)
	return labels
end

-- A label with its "#"s filled with a seed's values, in order.
local function filled(label, keys, totals)
	local index = 0
	return (label:gsub("#", function()
		index = index + 1
		local key = keys[index]
		return key and shownValue(key, totals[key] or 0) or "#"
	end))
end

-- "20% increased Damage per Power Charge · +12 to Strength": the picked stats a seed gives.
local function seedLine(state, labels, entry)
	local parts = { }
	for _, label in ipairs(labels) do
		local keys = state.seeds.groups[label] or { }
		if groupValues(keys, entry.totals) then
			table.insert(parts, filled(label, keys, entry.totals))
		end
	end
	return table.concat(parts, " · ")
end

-- 3. The best seeds and what each gives.
local function drawResults(build, clicks, state, ranking, x, y, width, batchSize)
	local keys = pickedLabels(state)
	local cx, inner = x + 20, width - 40
	local shown = math.min(#ranking, RESULT_ROWS)
	local lines, rowsH = { }, 0
	for index = 1, shown do
		lines[index] = seedLine(state, keys, ranking[index])
		rowsH = rowsH + math.max(ui.wrappedHeight(13, "UI", lines[index], inner - 240, 17), 28) + 12
	end
	local title
	if #keys == 0 then
		title = "Pick at least one stat to rank the seeds."
	elseif #ranking == 0 then
		title = "No seed gives any of the picked stats here."
	else
		title = string.format("%d seeds give some of them; the best give %d of %d.", #ranking, ranking[1].count, #keys)
	end
	theme.box(x, y, width, 60 + rowsH, colors.panel, colors.line, 12)
	theme.text(cx, y + 18, 15, "UI BOLD", colors.text, title)
	if #ranking > batchSize * state.batch then
		local label = string.format("Next %d seeds", batchSize)
		ui.button(clicks, x + width - ui.buttonWidth(label) - 12, y + 12, label, false, function() state.batch = state.batch + 1 end)
	end
	local cy = y + 56
	for index = 1, shown do
		local entry = ranking[index]
		theme.text(cx, cy, 14, "UI BOLD", entry.seed == state.info.seed and colors.accentText or colors.text, "Seed " .. entry.seed)
		theme.text(cx + 100, cy, 13, "UI", colors.faint, string.format("%d of %d", entry.count, #keys))
		local lineH = ui.wrapped(cx + 150, cy, 13, "UI", colors.muted, lines[index], inner - 240, 17)
		-- Try the seed in the build (Keep or Undo on the bar above the tabs).
		if entry.seed ~= state.info.seed then
			local w = theme.width(13, "UI", "Try") + 20
			local bx = cx + inner - w
			theme.box(bx, cy - 4, w, 26, clicks:hovered(bx, cy - 4, w, 26) and colors.track or colors.tile, "3D4B7A", 6)
			theme.text(bx + 10, cy + 1, 13, "UI", colors.text, "Try")
			clicks:add({ x = bx, y = cy - 4, w = w, h = 26 }, function() trial.timelessSeed(build, state.info.item, entry.seed) end)
		end
		cy = cy + math.max(lineH, 28) + 12
	end
	return y + 60 + rowsH + 16
end

-- Your conqueror only (same keystone) or any: the seed's other changes don't depend on it.
local function drawConquerorChoice(clicks, state, x, y)
	local info = state.info
	local ids = data.timelessJewelTradeIDs[info.jewelType] and data.timelessJewelTradeIDs[info.jewelType].keystone or { }
	if #ids < 2 or not info.conqueror then
		return y
	end
	theme.text(x, y + 7, 13, "UI", colors.muted, "Search for:")
	local cx = x + theme.width(13, "UI", "Search for:") + 12
	for _, choice in ipairs({ { false, info.conqueror .. " only (same keystone)" }, { true, "any conqueror" } }) do
		local active = state.anyConqueror == choice[1]
		local w = theme.width(13, "UI BOLD", choice[2]) + 20
		theme.box(cx, y, w, 28, active and "3A2C0E" or colors.tile, active and colors.accent or "3D4B7A", 6)
		theme.text(cx + 10, y + 6, 13, active and "UI BOLD" or "UI", active and colors.accentText or colors.text, choice[2])
		clicks:add({ x = cx, y = y, w = w, h = 28 }, function() state.anyConqueror = choice[1] end)
		cx = cx + w + 6
	end
	return y + 44
end

-- Draws the screen for one timeless jewel; returns what the search panel needs.
function timeless.draw(build, entry, clicks, x, y, width)
	local state = stateFor(build, entry)
	local info = state.info
	theme.text(x, y, 13, "UI", colors.faint, "Find a timeless jewel on trade")
	theme.text(x, y + 18, 26, "UI DISPLAY", "F0A868", UNIQUE_NAMES[info.jewelType] or entry.item.title or entry.item.name)
	if info.unsupported then
		theme.text(x, y + 60, 14, "UI", colors.muted, "This jewel type isn't supported here yet; use PoB's own timeless finder on the tree.")
		return nil
	end
	theme.text(x, y + 52, 14, "UI", colors.muted, string.format("Yours: seed %d%s.", info.seed, info.conqueror and (", " .. info.conqueror) or ""))
	local cy = drawSocket(build, state, x, y + 84, width)
	scan(state)
	local seeds = state.seeds
	if not seeds.done then
		theme.text(x, cy, 15, "UI BOLD", colors.text, string.format("Reading every seed... %d%%", math.floor((seeds.progress or 0) * 100)))
		return { summary = "Waiting for the seed check to finish.", bottom = cy + 30 }
	end
	if not state.picked and measuredAll(info) then
		state.picked = defaultPicks(state)
	end
	if not state.picked then
		theme.text(x, cy, 15, "UI BOLD", colors.text, "Measuring what each passive is worth...")
		return { summary = "Waiting for the measures to finish.", bottom = cy + 30 }
	end
	local yours = seedTotals(info, info.seed)
	cy = drawConquerorChoice(clicks, state, x, cy)
	cy = drawStats(clicks, state, yours, x, cy, width)
	local ranking = ranked(state)
	local search, batchSize, conquerors = query(state, ranking)
	cy = drawResults(build, clicks, state, ranking, x, cy, width, batchSize)
	local first = (state.batch - 1) * batchSize + 1
	local last = math.min(#ranking, first + batchSize - 1)
	local summary = "No seeds to search."
	if #ranking > 0 then
		summary = string.format("%s, %s, seeds %d to %d of %d (best first).", UNIQUE_NAMES[info.jewelType],
			conquerors > 1 and "any conqueror" or (info.conqueror or "your conqueror"), first, last, #ranking)
	end
	-- A listing's seed (from its conqueror line) and what that seed gives here.
	local bySeed = { }
	for _, rankedSeed in ipairs(ranking) do
		bySeed[rankedSeed.seed] = rankedSeed
	end
	local labels = pickedLabels(state)
	local function describe(item)
		for _, mod in ipairs(item and item.explicitMods or { }) do
			local line = type(mod) == "table" and mod.description or mod
			local seed = type(line) == "string" and tonumber(line:match("(%d%d%d+)"))
			if seed then
				local found = bySeed[seed]
				return "Seed " .. seed .. (found and (": " .. seedLine(state, labels, found)) or "")
			end
		end
	end
	-- Try a listing's seed in the build.
	local function try(item)
		for _, mod in ipairs(item and item.explicitMods or { }) do
			local line = type(mod) == "table" and mod.description or mod
			local seed = type(line) == "string" and tonumber(line:match("(%d%d%d+)"))
			if seed then
				return function() trial.timelessSeed(build, info.item, seed) end
			end
		end
	end
	return { query = #ranking > 0 and search or nil, summary = summary, bottom = cy, describe = describe, try = try }
end

-- Exposed for tests and dev scripts.
timeless.analyse = analyse
timeless.seedTotals = seedTotals
function timeless.state(item)
	return states[item]
end

return timeless
