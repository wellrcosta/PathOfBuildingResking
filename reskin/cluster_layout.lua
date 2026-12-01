-- Where a cluster jewel's passives land, the way PoB builds them (PassiveSpec:BuildSubgraph):
-- sockets, then notables (ordered by PoB's notable sort order) at fixed ring positions, then
-- small passives filling the rest, linked in a ring from the entrance. From that, the fewest
-- points to reach the notables you want (and the sockets you use) without taking the others,
-- for every passive count and every other notable the jewel could have. Same question as
-- PoEClusterJewelCalculator answers: which jewels let you skip the notable you don't want.

local layout = { }

-- Ring positions of the sockets (PoB: a Large jewel with one socket has it at 6).
local function socketIndices(cluster, socketCount)
	if cluster.size == "Large" and socketCount == 1 then
		return { 6 }
	end
	local list = { }
	for index = 1, socketCount do
		table.insert(list, cluster.socketIndicies[index])
	end
	return list
end

-- Ring positions of the notables, ascending (itemLib.getClusterJewelNotableIndices).
local function notableIndices(cluster, nodeCount, socketCount, notableCount)
	local sockets = { }
	for _, index in ipairs(socketIndices(cluster, socketCount)) do
		sockets[index] = true
	end
	local list = { }
	for _, index in ipairs(cluster.notableIndicies) do
		if #list == notableCount then
			break
		end
		if cluster.size == "Medium" then
			if socketCount == 0 and notableCount == 2 then
				index = (index == 6 and 4) or (index == 10 and 8) or index
			elseif nodeCount == 4 then
				index = (index == 10 and 9) or (index == 2 and 3) or index
			end
		end
		if not sockets[index] then
			table.insert(list, index)
		end
	end
	table.sort(list)
	return list
end

-- Small passives fill the first free positions of the jewel's order (PoB's Medium remaps).
local function smallIndices(cluster, nodeCount, smallCount, taken)
	local list = { }
	for _, index in ipairs(cluster.smallIndicies) do
		if #list == smallCount then
			break
		end
		if cluster.size == "Medium" then
			if nodeCount == 5 and index == 4 then
				index = 3
			elseif nodeCount == 4 then
				index = (index == 8 and 9) or (index == 4 and 3) or index
			end
		end
		if not taken[index] then
			table.insert(list, index)
		end
	end
	return list
end

-- The ring, in link order from the entrance (position 0): { { kind, name } }, or nil when the
-- jewel can't be built that way. `notables` are names; PoB sorts them by its sort order.
function layout.ring(cluster, nodeCount, socketCount, notables, sortOrder)
	local sorted = { }
	for _, name in ipairs(notables) do
		if not sortOrder[name] then
			return nil
		end
		table.insert(sorted, name)
	end
	table.sort(sorted, function(a, b) return sortOrder[a] < sortOrder[b] end)
	local nodes = { }
	for _, index in ipairs(socketIndices(cluster, socketCount)) do
		nodes[index] = { kind = "Socket" }
	end
	local positions = notableIndices(cluster, nodeCount, socketCount, #sorted)
	if #positions < #sorted then
		return nil
	end
	for order, name in ipairs(sorted) do
		nodes[positions[order]] = { kind = "Notable", name = name }
	end
	local smallCount = nodeCount - socketCount - #sorted
	for _, index in ipairs(smallIndices(cluster, nodeCount, smallCount, nodes)) do
		nodes[index] = { kind = "Small" }
	end
	if not nodes[0] then
		return nil
	end
	local ring = { }
	for index = 0, cluster.totalIndicies - 1 do
		if nodes[index] then
			table.insert(ring, nodes[index])
		end
	end
	return ring
end

-- Fewest ring nodes to allocate (entrance included) reaching every position in `needed`
-- (a set of ring positions, 1 = entrance) and none in `avoid`; nil when impossible. Paths
-- go both ways round the ring from the entrance: one arc clockwise, one counter-clockwise.
function layout.cost(ringSize, needed, avoid)
	local best
	for clockwise = 0, ringSize - 1 do
		for counter = 0, ringSize - 1 - clockwise do
			local fine = true
			for position = 1, ringSize do
				local offset = position - 1
				local covered = offset <= clockwise or offset >= ringSize - counter
				if (covered and avoid[position]) or (not covered and needed[position]) then
					fine = false
					break
				end
			end
			if fine then
				local cost = clockwise + counter + 1
				best = best and math.min(best, cost) or cost
			end
		end
	end
	return best
end

-- Every way to pick `count` of the ring's sockets (the ones you socket jewels in).
local function socketChoices(socketPositions, count)
	if count <= 0 then
		return { { } }
	end
	local choices = { }
	local function pick(start, chosen)
		if #chosen == count then
			table.insert(choices, { unpack(chosen) })
			return
		end
		for index = start, #socketPositions do
			table.insert(chosen, socketPositions[index])
			pick(index + 1, chosen)
			table.remove(chosen)
		end
	end
	pick(1, { })
	return choices
end

-- Points to reach the wanted notables and `usedSockets` sockets on a ring without taking any
-- other notable; nil when every path goes through one.
function layout.ringCost(ring, wanted, usedSockets)
	local needed, avoid, sockets = { }, { }, { }
	for position, node in ipairs(ring) do
		if node.kind == "Notable" then
			if wanted[node.name] then
				needed[position] = true
			else
				avoid[position] = true
			end
		elseif node.kind == "Socket" then
			table.insert(sockets, position)
		end
	end
	local best
	for _, chosen in ipairs(socketChoices(sockets, usedSockets)) do
		local need = { }
		for position in pairs(needed) do
			need[position] = true
		end
		for _, position in ipairs(chosen) do
			need[position] = true
		end
		local cost = layout.cost(#ring, need, avoid)
		if cost then
			best = best and math.min(best, cost) or cost
		end
	end
	return best
end

-- Notables that roll on this jewel size and type (PoB's clusterJewelInfoForNotable).
function layout.pool(baseName, skillTag)
	local list = { }
	for name, info in pairs(data.clusterJewelInfoForNotable or { }) do
		local rolls = info.size and info.size[baseName]
		for _, jewelType in ipairs(rolls and info.jewelTypes or { }) do
			if jewelType == skillTag then
				table.insert(list, name)
				break
			end
		end
	end
	table.sort(list)
	return list
end

-- For each passive count and point cost: (when the jewel has one notable you don't want) which
-- notables can be that one while staying off your path.
-- Returns { { nodeCount, cost, others = { names } | nil } }, fewest points first.
function layout.options(cluster, baseName, skillTag, wantedNames, notableCount, socketCount, usedSockets)
	local sortOrder = data.clusterJewels.notableSortOrder
	local wanted = { }
	for _, name in ipairs(wantedNames) do
		wanted[name] = true
	end
	local free = notableCount - #wantedNames
	if free < 0 or free > 1 then
		return { }
	end
	local candidates = { false }
	if free == 1 then
		candidates = { }
		for _, name in ipairs(layout.pool(baseName, skillTag)) do
			if not wanted[name] then
				table.insert(candidates, name)
			end
		end
	end
	local options = { }
	for nodeCount = cluster.minNodes, cluster.maxNodes do
		-- Group the other notables by the point cost they allow.
		local byCost = { }
		for _, other in ipairs(candidates) do
			local names = { unpack(wantedNames) }
			if other then
				table.insert(names, other)
			end
			local ring = layout.ring(cluster, nodeCount, socketCount, names, sortOrder)
			local cost = ring and layout.ringCost(ring, wanted, usedSockets)
			if cost then
				byCost[cost] = byCost[cost] or { }
				if other then
					table.insert(byCost[cost], other)
				end
			end
		end
		-- Every cost is an option: more accepted notables means more listings, so cheaper jewels
		-- for a point or two more.
		for cost, others in pairs(byCost) do
			table.insert(options, { nodeCount = nodeCount, cost = cost, others = free == 1 and others or nil })
		end
	end
	table.sort(options, function(a, b)
		if a.cost ~= b.cost then
			return a.cost < b.cost
		end
		return a.nodeCount < b.nodeCount
	end)
	return options
end

return layout
