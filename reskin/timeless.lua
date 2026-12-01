-- Finding a timeless jewel on trade by what matters to the build. For each passive you have
-- allocated that the jewel changes (in its radius; for Abyss jewels, the ones the seed picks)
-- it shows what your seed turns it into and what that is worth; you mark each one Must, Nice
-- or Any. Every seed is checked with PoB's own timeless
-- jewel data (data.readLUT), and the best ones go to the trade site.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors

local timeless = { }

local ROW_HEIGHT = 56
local SEEDS_PER_FRAME = 1500
local BATCH_ONE_CONQUEROR = 30
local BATCH_ANY_CONQUEROR = 10
local JEWEL_TYPE_BY_CONQUEROR = {
	vaal = 1, karui = 2, maraketh = 3, templar = 4, eternal = 5, kalguur = 6,
	abyss_murderous = 7, abyss_searching = 8, abyss_hypnotic = 9, abyss_ghastly = 10, abyss_special = 11,
}
-- Abyss jewels (Tecrod ... Zorath) change passives chosen by the seed, not every one in a radius.
local FIRST_ABYSS_TYPE = 7
local ZORATH = 11
local NEEDS = { "must", "nice", "any" }
-- Rows: keystone first, then notables, then small passives.
local KIND_ORDER = { Keystone = 1, Notable = 2 }
local NEED_LABELS = { must = "Must", nice = "Nice", any = "Any" }

local states = setmetatable({ }, { __mode = "k" })

-- An outcome is what a seed does to one passive: a comparable key (which legion node or
-- additions) and the rolled values, in order.
local UNCHANGED = { key = "none", rolls = { } }

-- Classic timeless jewels: one passive at a time from PoB's LUT. Glorious Vanity rows also
-- carry the rolls: after the node for a replacement, in the second half for additions.
local function classicOutcome(seed, nodeId, jewelType)
	local ok, tbl = pcall(data.readLUT, seed, nodeId, jewelType)
	if not ok or not tbl or not tbl[1] then
		return nil
	end
	local legion = main.modes.BUILD.spec.tree.legion
	local additions = data.timelessJewelAdditions
	if jewelType == 1 and (#tbl == 6 or #tbl == 8) then
		local half = #tbl / 2
		local ids = { }
		for index = 1, half do
			local addition = legion.additions[tbl[index] + 1]
			table.insert(ids, addition and addition.id or tostring(tbl[index]))
		end
		return { key = "A:" .. table.concat(ids, ","), rolls = { unpack(tbl, half + 1) } }
	end
	local rolls = { unpack(tbl, 2) }
	if tbl[1] >= additions then
		local node = legion.nodes[tbl[1] + 1 - additions]
		return node and { key = "R:" .. node.id, rolls = rolls }
	end
	local addition = legion.additions[tbl[1] + 1]
	return addition and { key = "A:" .. addition.id, rolls = rolls }
end

local function abyssOutcome(modification)
	local parts, rolls = { }, { }
	for _, component in ipairs(modification) do
		table.insert(parts, component.type .. ":" .. component.id)
		for _, roll in ipairs(component.rolls) do
			table.insert(rolls, roll)
		end
	end
	return { key = table.concat(parts, ","), rolls = rolls }
end

-- Every passive one Abyss seed changes, for this jewel's socket (and Zorath's path). The last
-- seed is kept, as a scan asks for several passives of the same seed in a row.
local function abyssChanges(info, seed)
	if info.cachedSeed ~= seed then
		local ok, changes = pcall(data.readAbyssJewelLUT, seed, info.socketId, info.jewelType, info.path, info.ascendancy)
		info.cachedSeed, info.cachedChanges = seed, ok and changes or { }
	end
	return info.cachedChanges
end

local function outcomeOf(info, seed, nodeId)
	if info.jewelType >= FIRST_ABYSS_TYPE then
		local modification = abyssChanges(info, seed)[nodeId]
		return modification and abyssOutcome(modification) or UNCHANGED
	end
	return classicOutcome(seed, nodeId, info.jewelType)
end

-- The same change with every roll at least as big. Sizes are compared because "reduced"
-- rolls are stored negative. Bigger is better for every stat that rolls: in PoB's legion data
-- the only variable "reduced" stats are upsides (enemies' crit chance, curses on you).
local function sameOrBetter(outcome, wanted)
	if not outcome or outcome.key ~= wanted.key then
		return false
	end
	for index, roll in ipairs(wanted.rolls) do
		if math.abs(outcome.rolls[index] or 0) < math.abs(roll) then
			return false
		end
	end
	return true
end

local function conquerorName(item, seed)
	for _, modLine in ipairs(item.explicitModLines or { }) do
		local line = StripEscapes(modLine.line)
		if line:find(tostring(seed), 1, true) then
			return line:match("(%a+)%s*$")
		end
	end
end

-- Trade stat ids for the conqueror(s) to search: yours, or all three.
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

-- Starting point: what clearly matters is a Must, what helps a bit is Nice. The keystone
-- comes from the conqueror; PoB doesn't count attribute requirements, so it starts as Must.
local function defaultNeed(passive)
	if passive.keystone then
		return "must"
	end
	local worth = passive.worth
	if not worth then
		return "any"
	end
	local biggest = math.max(worth.damage, worth.defense)
	return biggest >= 0.10 and "must" or biggest >= 0.005 and "nice" or "any"
end

-- The jewel, its passives in radius and what your seed made of them.
local function analyse(build, entry)
	local item = entry.item
	local conqueredBy = item.jewelData and item.jewelData.conqueredBy
	local jewelType = conqueredBy and JEWEL_TYPE_BY_CONQUEROR[conqueredBy.conqueror.type]
	if not jewelType then
		return { unsupported = true }
	end
	local info = {
		item = item, jewelType = jewelType, seed = conqueredBy.id,
		conqueror = conquerorName(item, conqueredBy.id), passives = { },
	}
	local function addPassive(nodeId, outcome)
		local original = build.spec.tree.nodes[nodeId]
		local current = build.spec.nodes[nodeId]
		local stats = { }
		for _, line in ipairs(current.sd or { }) do
			if line:match("%S") then
				table.insert(stats, line)
			end
		end
		table.insert(info.passives, {
			id = nodeId, original = original.dn, keystone = original.type == "Keystone", kind = original.type, node = current,
			becomes = current.dn .. (#stats > 0 and (": " .. table.concat(stats, " / ")) or ""),
			outcome = outcome,
		})
	end
	if jewelType >= FIRST_ABYSS_TYPE then
		-- The allocated passives your seed changes; Zorath also follows your path to the class start.
		info.socketId = entry.nodeId
		info.path = jewelType == ZORATH and build.spec:GetShortestPathToClassStart(entry.nodeId) or nil
		info.ascendancy = jewelType == ZORATH and build.spec.curAscendClassName or nil
		for nodeId, modification in pairs(abyssChanges(info, conqueredBy.id)) do
			if build.spec.allocNodes[nodeId] and build.spec.tree.nodes[nodeId] and build.spec.nodes[nodeId] then
				addPassive(nodeId, abyssOutcome(modification))
			end
		end
	else
		local socket = build.spec.nodes[entry.nodeId]
		local inRadius = socket and socket.nodesInRadius and item.jewelRadiusIndex and socket.nodesInRadius[item.jewelRadiusIndex] or { }
		-- Glorious Vanity also gives every small passive a seed-dependent stat; the others
		-- change small passives the same way for every seed.
		local withSmall = jewelType == 1
		for nodeId in pairs(inRadius) do
			local original = build.spec.tree.nodes[nodeId]
			local kind = original and original.type
			local listed = kind == "Notable" or kind == "Keystone" or (withSmall and kind == "Normal")
			if build.spec.allocNodes[nodeId] and listed then
				addPassive(nodeId, kind ~= "Keystone" and classicOutcome(conqueredBy.id, nodeId, jewelType) or nil)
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
		state = { revision = build.outputRevision, info = analyse(build, entry), needs = previous and previous.needs or { }, batch = 1 }
		states[entry.item] = state
	end
	return state
end

-- Seeds -------------------------------------------------------------------------------------

local function signature(info, needs)
	local parts = { }
	for _, passive in ipairs(info.passives) do
		table.insert(parts, passive.id .. "=" .. (needs[passive.id] or "?"))
	end
	return table.concat(parts, ";")
end

-- First seed, last seed and the step between them. Elegant Hubris seeds are multiples of 20
-- (PoB's tables store them divided); Abyss tables give their own step.
local function seedRange(info)
	local jewelType = info.jewelType
	local seedMin, seedMax = data.timelessJewelSeedMin[jewelType], data.timelessJewelSeedMax[jewelType]
	if jewelType == 5 then
		return seedMin * 20, seedMax * 20, 20
	elseif jewelType >= FIRST_ABYSS_TYPE then
		local lut = data.timelessJewelLUTs[jewelType]
		return seedMin, seedMax, lut and lut.seedIncrement or 1
	end
	return seedMin, seedMax, 1
end

-- Checks a slice of seeds per frame: a seed fits when every Must passive gets the same change
-- as yours with rolls at least as big; its score is how many Nice ones also do.
local function scan(state)
	local info = state.info
	local first, last, step = seedRange(info)
	local wanted = signature(info, state.needs)
	if state.scanFor ~= wanted then
		state.scanFor, state.cursor, state.results, state.done, state.batch = wanted, first, { }, false, 1
	end
	if state.done then
		return
	end
	local must, nice = { }, { }
	for _, passive in ipairs(info.passives) do
		local need = state.needs[passive.id]
		if passive.outcome and need == "must" then
			table.insert(must, passive)
		elseif passive.outcome and need == "nice" then
			table.insert(nice, passive)
		end
	end
	local sliceEnd = math.min(last, state.cursor + (SEEDS_PER_FRAME - 1) * step)
	for seed = state.cursor, sliceEnd, step do
		local fits = true
		for _, passive in ipairs(must) do
			if not sameOrBetter(outcomeOf(info, seed, passive.id), passive.outcome) then
				fits = false
				break
			end
		end
		if fits then
			local score = 0
			for _, passive in ipairs(nice) do
				if sameOrBetter(outcomeOf(info, seed, passive.id), passive.outcome) then
					score = score + 1
				end
			end
			table.insert(state.results, { seed = seed, score = score })
		end
	end
	state.cursor = sliceEnd + step
	state.progress = (state.cursor - first) / (last - first + step)
	if state.cursor > last then
		state.done = true
		table.sort(state.results, function(a, b)
			if a.score ~= b.score then
				return a.score > b.score
			end
			return a.seed < b.seed
		end)
	end
end

local function keystonePassive(info)
	for _, passive in ipairs(info.passives) do
		if passive.keystone then
			return passive
		end
	end
end

local function query(state)
	local info = state.info
	local keystone = keystonePassive(info)
	local anyConqueror = keystone and state.needs[keystone.id] == "any" or not keystone and false
	local ids = conquerorTradeIds(info.jewelType, info.conqueror, anyConqueror)
	local batchSize = #ids > 1 and BATCH_ANY_CONQUEROR or BATCH_ONE_CONQUEROR
	local first = (state.batch - 1) * batchSize + 1
	local filters = { }
	local results = state.results or { }
	for index = first, math.min(#results, first + batchSize - 1) do
		local seed = results[index].seed
		for _, id in ipairs(ids) do
			table.insert(filters, { id = id, value = { min = seed, max = seed } })
		end
	end
	local search = {
		status = { option = "available" },
		name = info.item.title or info.item.name,
		type = info.item.baseName,
		stats = { { type = "count", value = { min = 1 }, filters = filters } },
	}
	return { query = search, sort = { price = "asc" } }, batchSize, #ids
end

-- Drawing -------------------------------------------------------------------------------------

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

local function needButtons(clicks, state, passive, x, y)
	local current = state.needs[passive.id]
	local cx = x
	for _, need in ipairs(NEEDS) do
		local label = NEED_LABELS[need]
		local w = theme.width(13, "UI", label) + 18
		local active = current == need
		local hovered = clicks:hovered(cx, y, w, 26)
		theme.box(cx, y, w, 26, active and "3A2C0E" or (hovered and colors.track or colors.tile), active and colors.accent or "3D4B7A", 6)
		theme.text(cx + w / 2, y + 5, 13, active and "UI BOLD" or "UI", active and colors.accentText or colors.text, label, "CENTER_X")
		clicks:add({ x = cx, y = y, w = w, h = 26 }, function() state.needs[passive.id] = need end)
		cx = cx + w + 4
	end
end

local function drawPassives(build, clicks, state, x, y, width)
	local info = state.info
	local rows = #info.passives
	theme.box(x, y, width, 70 + rows * ROW_HEIGHT, colors.panel, colors.line, 12)
	theme.text(x + 20, y + 16, 16, "UI BOLD", colors.text, "What it changes in your tree, and what you need from it")
	local cx, inner = x + 20, width - 40
	local worthX, needX = cx + inner - 290, cx + inner - 150
	theme.text(cx, y + 46, 12, "UI", colors.faint, "Your passive, and what your seed turns it into")
	theme.text(worthX, y + 46, 12, "UI", colors.faint, "Worth")
	theme.text(needX, y + 46, 12, "UI", colors.faint, "Need")
	local cy = y + 70
	local measured = false
	for _, passive in ipairs(info.passives) do
		if passive.worth == nil and not measured then
			passive.worth = worthOf(build, passive.node)
			measured = true
		end
		if passive.worth ~= nil and not state.needs[passive.id] then
			state.needs[passive.id] = defaultNeed(passive)
		end
		theme.text(cx, cy, 13, "UI", colors.muted, ui.fit(13, "UI", (passive.keystone and "Keystone: " or "") .. passive.original, worthX - cx - 12))
		theme.text(cx, cy + 18, 14, "UI BOLD", colors.text, ui.fit(14, "UI BOLD", passive.becomes, worthX - cx - 12))
		local text, color = worthText(passive.worth)
		theme.text(worthX, cy + 9, 14, "UI BOLD", color, text)
		if state.needs[passive.id] then
			needButtons(clicks, state, passive, needX, cy + 4)
		end
		theme.rect(cx, cy + ROW_HEIGHT - 14, inner, 1, "222C4D")
		cy = cy + ROW_HEIGHT
	end
	return y + 70 + rows * ROW_HEIGHT
end

local function ready(state)
	for _, passive in ipairs(state.info.passives) do
		if not state.needs[passive.id] then
			return false
		end
	end
	return true
end

local function drawStatus(clicks, state, x, y, width, batchSize)
	theme.box(x, y, width, 56, colors.panel, colors.line, 12)
	local text
	if not ready(state) then
		text = "Measuring what each passive is worth..."
	elseif not state.done then
		text = string.format("Checking every seed... %d%%", math.floor((state.progress or 0) * 100))
	elseif #state.results == 0 then
		text = "No seed keeps every Must. Change one to Nice or Any."
	else
		local best = state.results[1].score
		text = string.format("%d %s every Must", #state.results, #state.results == 1 and "seed keeps" or "seeds keep") .. (best > 0 and string.format("; the best also give %d Nice", best) or "") .. "."
	end
	theme.text(x + 20, y + 18, 15, "UI BOLD", colors.text, text)
	if state.done and #state.results > batchSize * state.batch then
		local label = string.format("Next %d seeds", batchSize)
		local w = ui.buttonWidth(label)
		ui.button(clicks, x + width - w - 12, y + 12, label, false, function() state.batch = state.batch + 1 end)
	end
	return y + 56 + 16
end

-- Draws the screen for one timeless jewel; returns what the search panel needs.
function timeless.draw(build, entry, clicks, x, y, width)
	local state = stateFor(build, entry)
	local info = state.info
	theme.text(x, y, 13, "UI", colors.faint, "Find a timeless jewel on trade")
	theme.text(x, y + 18, 26, "UI DISPLAY", "F0A868", entry.item.title or entry.item.name)
	if info.unsupported then
		theme.text(x, y + 60, 14, "UI", colors.muted, "This jewel type isn't supported here yet; use PoB's own timeless finder on the tree.")
		return nil
	end
	theme.text(x, y + 52, 14, "UI", colors.muted, string.format("Yours: seed %d%s. Same socket, same allocated passives.", info.seed, info.conqueror and (", " .. info.conqueror) or ""))
	local cy = drawPassives(build, clicks, state, x, y + 84, width) + 16
	if ready(state) then
		scan(state)
	end
	local search, batchSize, conquerors = query(state)
	cy = drawStatus(clicks, state, x, cy, width, batchSize)
	for _, line in ipairs(theme.wrap(13, "UI", "Seeds are checked with PoB's timeless jewel data. Worth is measured on your build: a passive that changes nothing doesn't need to narrow the search.", width)) do
		theme.text(x, cy, 13, "UI", colors.faint, line)
		cy = cy + 18
	end
	local first = (state.batch - 1) * batchSize + 1
	local last = math.min(#(state.results or { }), first + batchSize - 1)
	local summary
	if not state.done then
		summary = "Waiting for the seed check to finish."
	elseif #state.results == 0 then
		summary = "No seeds to search."
	else
		summary = string.format("%s, %s, seeds %d to %d of %d (best first).", entry.item.title or entry.item.name,
			conquerors > 1 and "any conqueror" or (info.conqueror or "your conqueror"), first, last, #state.results)
	end
	return { query = search, summary = summary, bottom = cy }
end

-- Exposed for tests and dev scripts.
timeless.outcomeOf = outcomeOf
timeless.sameOrBetter = sameOrBetter
timeless.analyse = analyse
function timeless.state(item)
	return states[item]
end

return timeless
