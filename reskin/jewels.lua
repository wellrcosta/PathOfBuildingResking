-- Finding jewels on trade, starting from what the build actually uses. For a cluster jewel:
-- the enchant, the notables you allocated (often 2 of 3: the third can be anything), the
-- sockets you fill and the number of passives. Timeless jewels are in reskin/timeless.lua.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local trade = require("reskin.trade")
local timeless = require("reskin.timeless")
local clusterLayout = require("reskin.cluster_layout")
local trial = require("reskin.trial")
local colors = theme.colors

local jewels = { }

local PAD = 20
local LIST_WIDTH = 300
local SEARCH_WIDTH = 340
local SCROLL_STEP = 60
local ROW_HEIGHT = 52
local NOTABLE_PREFIX = "^1 Added Passive Skill is (.+)$"
local SOCKETS_LINE = "^(%d+) Added Passive Skills? %a+ a? ?Jewel Sockets?$"
local ALSO_GRANT = "^Added Small Passive Skills also grant: "

local clicks = ui.clicks()
local state = { choices = { }, trades = { } }

local RARITY_COLORS = { RARE = "FFE04D", UNIQUE = "F0A868", MAGIC = "9DAEFF", RELIC = "7FE0A8" }

-- Jewels in the tree ----------------------------------------------------------------------

local function kindOf(item)
	if item.clusterJewel then
		return "cluster"
	-- Classic timeless jewels and the Abyss ones (on eye jewel bases) all conquer passives.
	elseif item.baseName == "Timeless Jewel" or (item.jewelData and item.jewelData.conqueredBy) then
		return "timeless"
	end
	return "other"
end

function jewels.collect(build)
	local list = { }
	for nodeId, slot in pairs(build.itemsTab.sockets) do
		local item = not slot.inactive and build.itemsTab.items[slot.selItemId]
		if item then
			table.insert(list, { nodeId = nodeId, item = item, kind = kindOf(item) })
		end
	end
	local order = { timeless = 1, cluster = 2, other = 3 }
	table.sort(list, function(a, b)
		if a.kind ~= b.kind then
			return order[a.kind] < order[b.kind]
		end
		local sizeA = a.item.clusterJewel and a.item.clusterJewel.sizeIndex or 0
		local sizeB = b.item.clusterJewel and b.item.clusterJewel.sizeIndex or 0
		if sizeA ~= sizeB then
			return sizeA > sizeB
		end
		return (a.item.title or a.item.name) < (b.item.title or b.item.name)
	end)
	return list
end

-- Cluster jewels --------------------------------------------------------------------------

-- The jewel's mod lines with their trade type: cluster sockets and passive counts are
-- enchants, notables and bonus lines are explicit.
local function modLines(item)
	local lines = { }
	for _, group in ipairs({ { item.enchantModLines, "enchant" }, { item.explicitModLines, "explicit" } }) do
		for _, modLine in ipairs(group[1] or { }) do
			table.insert(lines, { text = StripEscapes(modLine.line), type = group[2] })
		end
	end
	return lines
end

-- The cluster's own passives in the tree: notable name -> node, and sockets with a jewel.
local function clusterNodes(build, nodeId)
	local notables, usedSockets = { }, 0
	for _, subGraph in pairs(build.spec.subGraphs or { }) do
		if subGraph.parentSocket and subGraph.parentSocket.id == nodeId then
			for _, node in ipairs(subGraph.nodes) do
				if node.type == "Notable" then
					notables[node.dn] = node
				elseif node.type == "Socket" and build.spec.allocNodes[node.id] and (build.spec.jewels[node.id] or 0) > 0 then
					usedSockets = usedSockets + 1
				end
			end
		end
	end
	return notables, usedSockets
end

local function worthOf(build, node)
	local calcFunc, base = build.calcsTab:GetMiscCalculator()
	local ok, output = pcall(calcFunc, { removeNodes = { [node] = true } })
	if not ok or not output then
		return nil
	end
	local function loss(key, fallback)
		return theme.loss(base[key] or (fallback and base[fallback]), output[key] or (fallback and output[fallback]))
	end
	return { damage = loss("CombinedDPS", "TotalDPS"), defense = loss("TotalEHP") }
end

local function analyseCluster(build, entry)
	local item = entry.item
	local cluster = item.clusterJewel
	local skill = item.clusterJewelSkill and cluster.skills[item.clusterJewelSkill]
	local nodes, usedSockets = clusterNodes(build, entry.nodeId)
	local info = {
		size = cluster.size, baseName = item.baseName, skill = skill,
		nodeCount = item.clusterJewelNodeCount, sockets = 0, usedSockets = usedSockets,
		notables = { }, extras = { },
	}
	for _, modLine in ipairs(modLines(item)) do
		local line = modLine.text
		local notable = line:match(NOTABLE_PREFIX)
		local sockets = line:match(SOCKETS_LINE)
		if notable then
			local node = nodes[notable]
			local allocated = node and build.spec.allocNodes[node.id] and true or false
			table.insert(info.notables, { name = notable, allocated = allocated, node = node })
		elseif sockets then
			info.sockets, info.socketsType = tonumber(sockets), modLine.type
		elseif line:find(ALSO_GRANT) then
			table.insert(info.extras, line)
		end
	end
	return info
end

-- Analysis per item, redone after each build change.
local clusterCache = setmetatable({ }, { __mode = "k" })

local function clusterInfo(build, entry)
	local cache = clusterCache[entry.item]
	if not cache or cache.revision ~= build.outputRevision then
		cache = { revision = build.outputRevision, info = analyseCluster(build, entry) }
		clusterCache[entry.item] = cache
	end
	return cache.info
end

-- What the search asks for; starts from what the build uses and can be changed.
local function choicesFor(entry, info)
	local key = entry.item
	local choices = state.choices[key]
	if not choices then
		-- layout: index into the layout options, or false for "any layout" (no position check).
		choices = { notables = { }, extras = { }, sockets = info.usedSockets > 0, layout = 1 }
		for _, notable in ipairs(info.notables) do
			choices.notables[notable.name] = notable.allocated
		end
		state.choices[key] = choices
	end
	return choices
end

-- The notables the search asks for, in the jewel's order.
local function wantedNotables(info, choices)
	local names = { }
	for _, notable in ipairs(info.notables) do
		if choices.notables[notable.name] then
			table.insert(names, notable.name)
		end
	end
	return names
end

-- Passive counts and other notables that keep the wanted notables (and used sockets) reachable
-- without taking the unwanted one (cluster_layout.lua); recomputed when the choices change.
local function layoutOptions(info, choices)
	local wanted = wantedNotables(info, choices)
	local usedSockets = choices.sockets and info.usedSockets or 0
	local signature = table.concat(wanted, ";") .. "|" .. usedSockets
	if choices.layoutFor ~= signature then
		local cluster = data and data.clusterJewels and data.clusterJewels.jewels[info.baseName]
		local tag = info.skill and info.skill.tag
		choices.layoutFor = signature
		choices.options = (cluster and tag and #wanted > 0)
			and clusterLayout.options(cluster, info.baseName, tag, wanted, #info.notables, info.sockets, usedSockets)
			or { }
		choices.layout = #choices.options > 0 and 1 or false
	end
	return choices.options
end

-- Lines whose "#" is replaced by a number become "#"; their value is kept for the minimum.
local function generic(line)
	local value = line:match("([%d%.]+)")
	return (line:gsub("[%d%.]+", "#", 1)), tonumber(value)
end

-- The trade query, and the stats it could not find on the trade site.
function jewels.clusterQuery(info, choices)
	local filters, missing = { }, { }
	local function add(statType, text, value)
		local stat = trade.stat(statType, text)
		if not stat then
			table.insert(missing, text)
			return
		end
		local id, option = stat.id:match("^([^|]+)|(.+)$")
		if option then
			table.insert(filters, { id = id, value = { option = tonumber(option) or option } })
		else
			table.insert(filters, { id = stat.id, value = value })
		end
	end
	if info.skill and info.skill.enchant then
		add("enchant", table.concat(info.skill.enchant, "\n"))
	end
	local option = choices.layout and layoutOptions(info, choices)[choices.layout]
	if option then
		add("enchant", "Adds # Passive Skills", { min = option.nodeCount, max = option.nodeCount })
	end
	if choices.sockets and info.sockets > 0 then
		add(info.socketsType or "explicit", "# Added Passive Skills are Jewel Sockets", { min = info.sockets })
	end
	for _, notable in ipairs(info.notables) do
		if choices.notables[notable.name] then
			add("explicit", "1 Added Passive Skill is " .. notable.name)
		end
	end
	for _, line in ipairs(info.extras) do
		if choices.extras[line] then
			local text, value = generic(line)
			add("explicit", text, value and { min = value } or nil)
		end
	end
	local groups = { { type = "and", filters = filters } }
	-- The unwanted notable must be one of those that stay off the path.
	if option and option.others and #option.others > 0 then
		local others = { }
		for _, name in ipairs(option.others) do
			local stat = trade.stat("explicit", "1 Added Passive Skill is " .. name)
			if stat then
				table.insert(others, { id = stat.id })
			end
		end
		table.insert(groups, { type = "count", value = { min = 1 }, filters = others })
	end
	local query = {
		status = { option = trade.LISTING_STATUS },
		type = info.baseName,
		stats = groups,
	}
	return { query = query, sort = { price = "asc" } }, missing
end

function jewels.clusterSummary(info, choices)
	local parts = { info.baseName }
	if info.skill then
		table.insert(parts, info.skill.name:lower())
	end
	local option = choices.layout and layoutOptions(info, choices)[choices.layout]
	if option then
		table.insert(parts, option.nodeCount .. " passives")
	end
	if choices.sockets and info.sockets > 0 then
		table.insert(parts, info.sockets .. (info.sockets == 1 and " jewel socket" or " jewel sockets"))
	end
	local wanted, others = { }, 0
	for _, notable in ipairs(info.notables) do
		if choices.notables[notable.name] then
			table.insert(wanted, notable.name)
		else
			others = others + 1
		end
	end
	if #wanted > 0 then
		table.insert(parts, "with " .. table.concat(wanted, " and "))
	end
	local text = table.concat(parts, ", ") .. "."
	if option and option.others then
		text = text .. " Other notable: one of " .. #option.others .. " that stay off your path."
	elseif others > 0 and #wanted > 0 then
		text = text .. (others == 1 and " Any third notable." or " Any other notables.")
	end
	return text
end

-- Drawing ---------------------------------------------------------------------------------

local function checkbox(x, y, checked)
	theme.box(x, y, 20, 20, checked and "3A2C0E" or colors.tile, checked and colors.accent or "3D4B7A", 5)
	if checked then
		theme.text(x + 10, y + 1, 14, "UI BOLD", colors.accentText, "x", "CENTER_X")
	end
end

local function worthText(worth, allocated)
	if worth == nil and allocated then
		return "measuring...", colors.faint
	elseif not worth then
		return nil
	end
	local biggest = math.max(worth.damage, worth.defense)
	if biggest < 0.005 then
		return "no change", colors.faint
	end
	local label = worth.damage >= worth.defense and "damage" or "defense"
	return string.format("-%d%% %s without it", math.floor(biggest * 100 + 0.5), label), colors.good
end

local function optionRow(x, y, width, checked, title, note, right, rightColor, onToggle)
	checkbox(x, y + 2, checked)
	ui.fitted(x + 34, y, 15, "UI BOLD", colors.text, title, width - 230)
	if note then
		theme.text(x + 34, y + 22, 13, "UI", colors.faint, note)
	end
	if right then
		theme.text(x + width, y + 2, 14, "UI BOLD", rightColor or colors.muted, right, "RIGHT_X")
	end
	if onToggle then
		clicks:add({ x = x - 6, y = y - 6, w = width + 12, h = ROW_HEIGHT - 4 }, onToggle)
	end
	return y + ROW_HEIGHT
end

-- What each allocated notable is worth, measured one per frame for the jewel on screen.
local function measureNext(build, info)
	for _, notable in ipairs(info.notables) do
		if notable.allocated and notable.worth == nil then
			notable.worth = worthOf(build, notable.node) or false
			return
		end
	end
end

local function layoutText(info, option)
	local passives = string.format("%d passives, %d %s", option.nodeCount, option.cost, option.cost == 1 and "point" or "points")
	if not option.others then
		return passives, nil
	end
	return passives, "The other notable can be: " .. table.concat(option.others, ", ")
end

-- Where the notables land decides the path: each option is a passive count (and, when you
-- leave a notable out, the notables it can be) with the points it takes to reach yours.
-- The jewel as an option would have it: its passive count, and the notable you don't use
-- replaced by the first one that stays off the path.
local function optionRaw(entry, info, choices, option)
	local raw = entry.item:BuildRaw():gsub("Adds %d+ Passive Skills", "Adds " .. option.nodeCount .. " Passive Skills", 1)
	if option.others and option.others[1] then
		for _, notable in ipairs(info.notables) do
			if not choices.notables[notable.name] then
				raw = raw:gsub("1 Added Passive Skill is " .. notable.name:gsub("%p", "%%%0"), "1 Added Passive Skill is " .. option.others[1], 1)
				break
			end
		end
	end
	return raw
end

local function drawLayouts(build, entry, info, choices, x, y, width)
	local options = layoutOptions(info, choices)
	local cx, inner = x + 20, width - 40
	local textW = inner - 40
	local subtitle = #options > 0
		and "Where a notable lands depends on the passive count and on the other notables. Fewer points is better; more accepted notables means more listings, so cheaper."
		or "No layout check here (pick the notables you want first, at most one left out)."
	local subtitleH = ui.wrappedHeight(12, "UI", subtitle, inner, 16)
	local rowsH = 0
	for _, option in ipairs(options) do
		local _, others = layoutText(info, option)
		rowsH = rowsH + 24 + (others and ui.wrappedHeight(13, "UI", others, textW, 17) or 0) + 12
	end
	rowsH = rowsH + 36
	theme.box(x, y, width, 52 + subtitleH + rowsH, colors.panel, colors.line, 12)
	theme.text(cx, y + 16, 16, "UI BOLD", colors.text, "Passive count and the other notable")
	local cy = y + 42 + ui.wrapped(cx, y + 42, 12, "UI", colors.faint, subtitle, inner, 16) + 10
	for index, option in ipairs(options) do
		local passives, others = layoutText(info, option)
		local rowH = 24 + (others and ui.wrappedHeight(13, "UI", others, textW, 17) or 0)
		checkbox(cx, cy, choices.layout == index)
		local mine = option.nodeCount == info.nodeCount and "  (yours has " .. info.nodeCount .. ")" or ""
		theme.text(cx + 34, cy + 1, 15, "UI BOLD", colors.text, passives .. mine)
		if others then
			ui.wrapped(cx + 34, cy + 24, 13, "UI", colors.muted, others, textW, 17)
		end
		clicks:add({ x = cx - 6, y = cy - 6, w = inner + 12, h = rowH + 10 }, function() choices.layout = index end)
		-- Try the layout in the build: the jewel rewritten, your notables allocated again.
		local tryW = theme.width(13, "UI", "Try") + 20
		local bx = cx + inner - tryW
		theme.box(bx, cy - 2, tryW, 24, clicks:hovered(bx, cy - 2, tryW, 24) and colors.track or colors.tile, "3D4B7A", 6)
		theme.text(bx + 10, cy + 2, 13, "UI", colors.text, "Try")
		clicks:add({ x = bx, y = cy - 2, w = tryW, h = 24 }, function()
			local label = option.nodeCount .. " passives" .. (option.others and (", " .. option.others[1]) or "")
			trial.clusterJewel(build, entry.item, entry.nodeId, optionRaw(entry, info, choices, option), wantedNotables(info, choices), label)
		end)
		cy = cy + rowH + 12
	end
	checkbox(cx, cy, choices.layout == false)
	theme.text(cx + 34, cy + 1, 15, "UI BOLD", colors.text, "Any passive count, any other notable (no position check)")
	clicks:add({ x = cx - 6, y = cy - 6, w = inner + 12, h = 34 }, function() choices.layout = false end)
	return y + 52 + subtitleH + rowsH
end

local function drawCluster(build, entry, x, y, width)
	local info = clusterInfo(build, entry)
	measureNext(build, info)
	local choices = choicesFor(entry, info)
	theme.text(x, y, 13, "UI", colors.faint, "Find a cluster jewel on trade")
	theme.text(x, y + 18, 26, "UI DISPLAY", RARITY_COLORS[entry.item.rarity] or colors.text, entry.item.title or entry.item.name)
	theme.text(x, y + 52, 14, "UI", colors.muted, info.baseName .. (info.nodeCount and (" · " .. info.nodeCount .. " passives") or "") .. (info.skill and (" · " .. info.skill.name) or ""))
	y = y + 84
	local allocated, total = 0, #info.notables
	for _, notable in ipairs(info.notables) do
		allocated = allocated + (notable.allocated and 1 or 0)
	end
	if total > 0 and allocated < total then
		local text = string.format("You use %d of its %d notables. Searching only for the ones you use finds more jewels, and cheaper.", allocated, total)
		local lines = theme.wrap(14, "UI", text, width - 36)
		theme.box(x, y, width, 20 + #lines * 20, "33260C", "7A5A1A", 10)
		for index, line in ipairs(lines) do
			theme.text(x + 18, y + 10 + (index - 1) * 20, 14, "UI", "DCD6CC", line)
		end
		y = y + 20 + #lines * 20 + 16
	end
	local cardTop = y
	local rows = 1 + #info.notables + #info.extras + (info.sockets > 0 and 1 or 0)
	theme.box(x, y, width, 56 + rows * ROW_HEIGHT, colors.panel, colors.line, 12)
	theme.text(x + 20, y + 16, 16, "UI BOLD", colors.text, "What the jewel must have")
	local cx, cy, inner = x + 20, y + 52, width - 40
	cy = optionRow(cx, cy, inner, true, info.baseName .. (info.skill and (": " .. info.skill.name) or ""), "The jewel type. Its notables only roll on this one.", "required")
	for _, notable in ipairs(info.notables) do
		local right, color = worthText(notable.worth, notable.allocated)
		cy = optionRow(cx, cy, inner, choices.notables[notable.name], notable.name, notable.allocated and "Allocated" or "Not allocated: any notable works here", right or (not notable.allocated and "not used" or nil), color, function()
			choices.notables[notable.name] = not choices.notables[notable.name]
		end)
	end
	if info.sockets > 0 then
		local note = info.usedSockets > 0 and string.format("You socket %d %s in it", info.usedSockets, info.usedSockets == 1 and "jewel" or "jewels") or "Not used: leave it out"
		cy = optionRow(cx, cy, inner, choices.sockets, info.sockets .. (info.sockets == 1 and " jewel socket" or " jewel sockets"), note, nil, nil, function()
			choices.sockets = not choices.sockets
		end)
	end
	for _, line in ipairs(info.extras) do
		cy = optionRow(cx, cy, inner, choices.extras[line], (line:gsub(ALSO_GRANT, "Also: ")), "A small bonus line; yours has it", nil, nil, function()
			choices.extras[line] = not choices.extras[line]
		end)
	end
	return drawLayouts(build, entry, info, choices, x, cardTop + 56 + rows * ROW_HEIGHT + 16, width)
end

local function tradeStateFor(entry)
	local tradeState = state.trades[entry.item]
	if not tradeState then
		tradeState = { leagueIndex = 1 }
		state.trades[entry.item] = tradeState
	end
	return tradeState
end

-- What tells listings apart where the price alone doesn't: a timeless jewel's seed line
-- ("Commissioned 5980 coins to commemorate Cadiro"), the explicit with a 3+ digit number.
local function listingNote(item)
	for _, mod in ipairs(item and item.explicitMods or { }) do
		-- Plain text, or { description = "..." } with "[id|Name]" links in it.
		local line = type(mod) == "table" and mod.description or mod
		line = type(line) == "string" and line:gsub("%[[^%]|]*|([^%]]*)%]", "%1"):gsub("%[([^%]]*)%]", "%1")
		if line and line:find("%d%d%d") then
			return line
		end
	end
end

-- describe(item): the finder's own line for a listing (a timeless seed and what it gives).
local function drawPrices(tradeState, x, y, width, describe, try)
	local prices = tradeState.prices
	if not prices then
		return y
	end
	if prices.loading then
		theme.text(x, y, 14, "UI", colors.muted, "Checking prices...")
		return y + 24
	elseif prices.error then
		for index, line in ipairs(theme.wrap(13, "UI", prices.error, width)) do
			theme.text(x, y + (index - 1) * 18, 13, "UI", colors.bad, line)
		end
		return y + 40
	end
	theme.text(x, y, 14, "UI BOLD", colors.text, string.format("%d listed. Cheapest:", prices.total or 0))
	y = y + 24
	for index, price in ipairs(prices.list or { }) do
		theme.text(x, y, 14, "UI BOLD", colors.accentText, price)
		local item = prices.items and prices.items[index]
		local note = describe and describe(item) or listingNote(item)
		local action = try and try(item)
		local tryW = action and theme.width(13, "UI", "Try") + 20 or 0
		if action then
			local bx = x + width - tryW
			theme.box(bx, y - 3, tryW, 24, clicks:hovered(bx, y - 3, tryW, 24) and colors.track or colors.tile, "3D4B7A", 6)
			theme.text(bx + 10, y + 1, 13, "UI", colors.text, "Try")
			clicks:add({ x = bx, y = y - 3, w = tryW, h = 24 }, action)
		end
		if note then
			y = y + math.max(ui.wrapped(x + 90, y, 13, "UI", colors.muted, note, width - 90 - tryW - 8, 17), 24) + 4
		else
			y = y + 24
		end
	end
	return y
end

local function drawSearchPanel(build, entry, query, missing, summary, x, y, width, height, needsStats, describe, try)
	theme.rect(x, y, width, height, "131A33")
	theme.rect(x, y, 1, height, colors.line)
	local cx, inner = x + PAD, width - PAD * 2
	local cy = y + 20
	theme.text(cx, cy, 18, "UI BOLD", colors.text, "The search")
	cy = cy + 30
	for _, line in ipairs(theme.wrap(14, "UI", summary, inner)) do
		theme.text(cx, cy, 14, "UI", colors.muted, line)
		cy = cy + 20
	end
	cy = cy + 12
	local ready, statsError = trade.statsReady()
	if needsStats and not ready then
		theme.text(cx, cy, 13, "UI", statsError and colors.bad or colors.faint, statsError and ("Could not load the trade site's stats: " .. statsError) or "Loading the trade site's stats...")
		return
	end
	if #missing > 0 then
		for _, line in ipairs(theme.wrap(13, "UI", "Not on the trade site, left out: " .. table.concat(missing, "; "), inner)) do
			theme.text(cx, cy, 13, "UI", colors.warn, line)
			cy = cy + 18
		end
		cy = cy + 8
	end
	local tradeState = tradeStateFor(entry)
	tradeState.customQuery = query
	local leagues = trade.leagueList()
	local league = leagues[math.min(tradeState.leagueIndex, #leagues)]
	ui.button(clicks, cx, cy, "League: " .. league, false, function()
		tradeState.leagueIndex = tradeState.leagueIndex % #leagues + 1
	end)
	cy = cy + 44
	ui.button(clicks, cx, cy, "Check prices here", true, function() trade.checkPrices(tradeState) end)
	cy = cy + 44
	ui.button(clicks, cx, cy, "Open on the trade site", false, function()
		trade.search(tradeState, function(url) if url then OpenURL(url) end end)
	end)
	cy = cy + 44
	ui.button(clicks, cx, cy, "Copy link", false, function()
		trade.search(tradeState, function(url) if url then Copy(url) end end)
	end)
	cy = cy + 56
	drawPrices(tradeState, cx, cy, inner, describe, try)
end

local function listLabel(build, entry)
	local item = entry.item
	if entry.kind ~= "cluster" then
		return item.baseName
	end
	local info = clusterInfo(build, entry)
	local used = 0
	for _, notable in ipairs(info.notables) do
		used = used + (notable.allocated and 1 or 0)
	end
	return string.format("%s · uses %d of %d notables", info.skill and info.skill.name or item.baseName, used, #info.notables)
end

local GROUP_TITLES = { timeless = "Timeless", cluster = "Cluster jewels", other = "Other jewels" }

local function drawList(build, list, x, y, width, height)
	theme.rect(x, y, width, height, "131A33")
	theme.rect(x + width - 1, y, 1, height, colors.line)
	local cx, cy = x + 16, y + 16
	ui.button(clicks, cx, cy, "< Equipped items", false, function() state.open = false end)
	cy = cy + 48
	theme.text(cx, cy, 18, "UI BOLD", colors.text, "Jewels in your tree")
	cy = cy + 32
	local lastKind
	for index, entry in ipairs(list) do
		if entry.kind ~= lastKind then
			theme.text(cx, cy, 13, "UI BOLD", colors.faint, GROUP_TITLES[entry.kind])
			cy = cy + 22
			lastKind = entry.kind
		end
		local selected = state.selected == index
		local rect = { x = x + 8, y = cy - 4, w = width - 16, h = 44 }
		if selected then
			theme.box(rect.x, rect.y, rect.w, rect.h, colors.tile, colors.accent, 8)
		elseif clicks:hovered(rect.x, rect.y, rect.w, rect.h) then
			theme.rect(rect.x, rect.y, rect.w, rect.h, colors.tile, 8)
		end
		ui.fitted(cx, cy, 14, "UI BOLD", RARITY_COLORS[entry.item.rarity] or colors.text, entry.item.title or entry.item.name, width - 40)
		ui.fitted(cx, cy + 20, 12, "UI", colors.faint, listLabel(build, entry), width - 40)
		clicks:add(rect, function() state.selected = index end)
		cy = cy + 48
		if cy > y + height - 40 then
			break
		end
	end
end

-- Frame ------------------------------------------------------------------------------------

function jewels.isOpen()
	return state.open
end

function jewels.close()
	state.open = false
end

-- findOnTrade(slotName) opens the regular trade search, for jewels without a finder of their own.
function jewels.open(build, nodeId, findOnTrade)
	state.open, state.build, state.findOnTrade = true, build, findOnTrade
	state.selected = nil
	for index, entry in ipairs(jewels.collect(build)) do
		if entry.nodeId == nodeId or (not nodeId and not state.selected and entry.kind ~= "other") then
			state.selected = index
		end
	end
	trade.fetchLeagues()
	trade.fetchStats()
end

-- A cluster or timeless finder: its column scrolls (long passive lists), the search panel
-- on the right stays put.
local function drawFinder(build, entry, viewport, mainX, mainW)
	if state.scrollFor ~= entry.item then
		state.scrollFor, state.scroll = entry.item, 0
	end
	local column = { x = mainX, y = viewport.y, w = mainW, h = viewport.height }
	SetViewport(column.x, column.y, column.w, column.h)
	clicks:at(column.x, column.y, column)
	local top = 20 - state.scroll
	local query, missing, summary, bottom, describe, try
	if entry.kind == "cluster" then
		local info = clusterInfo(build, entry)
		local choices = choicesFor(entry, info)
		bottom = drawCluster(build, entry, PAD, top, mainW - PAD * 2)
		query, missing = jewels.clusterQuery(info, choices)
		summary = jewels.clusterSummary(info, choices)
	else
		local result = timeless.draw(build, entry, clicks, PAD, top, mainW - PAD * 2)
		if result then
			query, missing, summary, bottom, describe, try = result.query, result.missing or { }, result.summary, result.bottom, result.describe, result.try
		end
	end
	SetViewport()
	clicks:at(0, 0, nil)
	state.column, state.content = column, (bottom or top) - top + 40
	if query then
		drawSearchPanel(build, entry, query, missing, summary, mainX + mainW, viewport.y, SEARCH_WIDTH, viewport.height, entry.kind == "cluster", describe, try)
	end
end

function jewels.draw(build, viewport)
	clicks:reset()
	local list = jewels.collect(build)
	state.selected = state.selected and math.min(state.selected, #list) or 1
	local entry = list[state.selected]
	SetDrawLayer(1, 0)
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	SetDrawLayer(1, 1)
	drawList(build, list, viewport.x, viewport.y, LIST_WIDTH, viewport.height)
	local mainX = viewport.x + LIST_WIDTH
	local mainW = viewport.width - LIST_WIDTH - SEARCH_WIDTH
	if not entry then
		theme.text(mainX + PAD, viewport.y + 24, 16, "UI BOLD", colors.text, "No jewels in your tree")
	elseif entry.kind == "cluster" or entry.kind == "timeless" then
		drawFinder(build, entry, viewport, mainX, mainW)
	else
		theme.text(mainX + PAD, viewport.y + 24, 16, "UI BOLD", colors.text, entry.item.title or entry.item.name)
		theme.text(mainX + PAD, viewport.y + 52, 14, "UI", colors.muted, "Searched like gear: its mods, ranked by what your build loses without them.")
		ui.button(clicks, mainX + PAD, viewport.y + 84, "Find a better one on trade", true, function()
			if state.findOnTrade then
				state.findOnTrade("Jewel " .. entry.nodeId)
			end
		end)
	end
	SetDrawLayer(5, 0)
end

function jewels.input(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			if state.column and ui.inside(state.column, cursorX, cursorY) then
				local maxScroll = math.max(0, (state.content or 0) - state.column.h)
				state.scroll = math.max(0, math.min(state.scroll + (event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP), maxScroll))
				inputEvents[id] = nil
			end
		end
	end
end

-- Exposed for tests and dev scripts.
jewels.analyseCluster = analyseCluster
jewels.tradeStates = state.trades
function jewels.debugSelect(index)
	state.selected = index
end

return jewels
