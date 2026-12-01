-- What a tree-changing jewel (timeless, Abyss, Intuitive Leap-like, Impossible Escape) would do
-- in a socket, without touching the build: a copy of the passive tree with that jewel in the
-- socket, rebuilt the way PoB rebuilds it. PoE1's item tooltip does the same for its stat
-- comparison (ItemsTab's buildSpecForJewelComparison, local there); this is that, for both
-- games, plus the list of allocated passives that come out different.

local preview = { }

-- Whether an item changes passives in the tree (PoB's itemChangesPassiveTree).
function preview.changesTree(item)
	local jewelData = item and item.type == "Jewel" and item.jewelData
	return not not (jewelData and (jewelData.conqueredBy
		or (item.jewelRadiusIndex and (jewelData.intuitiveLeapLike or jewelData.impossibleEscapeKeystone))))
end

-- Spec state the copy can share (never mutated by a rebuild); every other table is its own.
local SHARED_KEYS = {
	"build", "treeVersion", "tree", "title", "ignoreAllocatingSubgraph", "clusterHashFormatVersion",
	"curClassId", "curClass", "curClassName", "curAscendClassId", "curAscendClass", "curAscendClassName",
	"curAscendClassBaseName", "curSecondaryAscendClassId", "curSecondaryAscendClass", "curSecondaryAscendClassName",
}
local NODE_REBUILT = { linked = true, depends = true, intuitiveLeapLikesAffecting = true, path = true, power = true }

local function cloneSpec(spec)
	local copy = setmetatable({ }, getmetatable(spec))
	for _, key in ipairs(SHARED_KEYS) do
		copy[key] = spec[key]
	end
	copy.nodes = { }
	for id, node in pairs(spec.nodes) do
		local nodeCopy = setmetatable({ }, getmetatable(node))
		for key, value in pairs(node) do
			if not NODE_REBUILT[key] then
				nodeCopy[key] = value
			end
		end
		nodeCopy.alloc = false
		nodeCopy.linked, nodeCopy.depends, nodeCopy.intuitiveLeapLikesAffecting, nodeCopy.power = { }, { }, { }, { }
		copy.nodes[id] = nodeCopy
	end
	for id, nodeCopy in pairs(copy.nodes) do
		for _, linked in ipairs(spec.nodes[id].linked or { }) do
			if copy.nodes[linked.id] then
				table.insert(nodeCopy.linked, copy.nodes[linked.id])
			end
		end
	end
	copy.allocNodes = { }
	for id in pairs(spec.allocNodes) do
		if copy.nodes[id] then
			copy.nodes[id].alloc = true
			copy.allocNodes[id] = copy.nodes[id]
		end
	end
	copy.jewels = copyTable(spec.jewels, true)
	copy.masterySelections = copyTable(spec.masterySelections or { }, true)
	copy.hashOverrides = copyTable(spec.hashOverrides or { }, true)
	copy.ignoredNodes = copyTable(spec.ignoredNodes or { }, true)
	copy.splitPersonalityPath, copy.allocSubgraphNodes, copy.allocExtendedNodes, copy.subGraphs = { }, { }, { }, { }
	-- Any other field (games differ: PoE2's intuitiveLeapLikeNodes, ...): its own shallow copy,
	-- which the rebuild fills again.
	for key, value in pairs(spec) do
		if copy[key] == nil then
			copy[key] = type(value) == "table" and copyTable(value, true) or value
		end
	end
	return copy
end

-- A copy of the build's tree with `item` in the socket (nil = empty), rebuilt; nil and the
-- error on failure.
function preview.spec(build, socketId, item)
	local itemsTab = build.itemsTab
	local ok, spec = pcall(cloneSpec, build.spec)
	if not ok then
		return nil
	end
	local tempId
	if item then
		if item.id and itemsTab.items[item.id] == item then
			spec.jewels[socketId] = item.id
		else
			tempId = -1
			while itemsTab.items[tempId] do
				tempId = tempId - 1
			end
			itemsTab.items[tempId] = item
			spec.jewels[socketId] = tempId
		end
	else
		spec.jewels[socketId] = nil
	end
	local built, err = pcall(spec.BuildAllDependsAndPaths, spec)
	if tempId then
		itemsTab.items[tempId] = nil
	end
	if not built then
		return nil, err
	end
	return spec
end

-- The calculator override for a slot: PoB's repSlotName/repItem, plus the rebuilt tree when the
-- jewel (or the one it replaces) changes passives.
function preview.override(build, slotName, item)
	local override = { repSlotName = slotName, repItem = item }
	local slot = build.itemsTab.slots[slotName]
	local current = slot and build.itemsTab.items[slot.selItemId]
	if slot and slot.nodeId and (preview.changesTree(item) or preview.changesTree(current)) then
		override.spec = preview.spec(build, slot.nodeId, item)
	end
	return override
end

local function nodeText(node)
	local stats = { }
	for _, line in ipairs(node and node.sd or { }) do
		if line:match("%S") then
			table.insert(stats, line)
		end
	end
	return { name = node and node.dn or "?", stats = stats }
end

local function sameNode(a, b)
	if not a or not b or a.dn ~= b.dn then
		return false
	end
	return table.concat(a.sd or { }, "\n") == table.concat(b.sd or { }, "\n")
end

local KIND_ORDER = { Keystone = 1, Notable = 2 }

-- Allocated passives that come out different with the other tree: { original, kind, now, instead }
-- (now/instead = { name, stats }), keystones and notables first.
function preview.changedPassives(build, otherSpec)
	local list = { }
	if not otherSpec then
		return list
	end
	for id in pairs(build.spec.allocNodes) do
		local now, instead = build.spec.nodes[id], otherSpec.nodes[id]
		local original = build.spec.tree.nodes[id]
		if original and now and not sameNode(now, instead) then
			table.insert(list, { original = original.dn, kind = original.type, now = nodeText(now), instead = nodeText(instead) })
		end
	end
	table.sort(list, function(a, b)
		local ra, rb = KIND_ORDER[a.kind] or 3, KIND_ORDER[b.kind] or 3
		if ra ~= rb then
			return ra < rb
		end
		return a.original < b.original
	end)
	return list
end

return preview
