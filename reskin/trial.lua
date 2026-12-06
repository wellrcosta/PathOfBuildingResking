-- Trying something in the build before buying it: a timeless seed, a trade listing, a cluster
-- jewel. The change is made for real (PoB recalculates everything), a bar on top of the tabs
-- says what it does to the build, and Keep or Undo ends it. Undo restores what was there and
-- whether the build had unsaved changes.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local minions = require("reskin.minions")
local colors = theme.colors
local fontSize = theme.fontSize

local trial = { }

local BAR_HEIGHT = 44

-- The numbers compared, and how each change reads.
local COMPARED = {
	{ "Damage", function(o) return minions.totalDamage(o) end, "relative" },
	{ "EHP", function(o) return o.TotalEHP end, "relative" },
	{ "Life", function(o) return o.Life end, "relative" },
	{ "Energy shield", function(o) return o.EnergyShield end, "relative" },
	{ "Fire res", function(o) return o.FireResist end, "points" },
	{ "Cold res", function(o) return o.ColdResist end, "points" },
	{ "Lightning res", function(o) return o.LightningResist end, "points" },
	{ "Chaos res", function(o) return o.ChaosResist end, "points" },
	-- What a build with infinite EHP or 1 life (Chaos Inoculation) still sees change.
	{ "Armour", function(o) return o.Armour end, "relative" },
	{ "Evasion", function(o) return o.Evasion end, "relative" },
	{ "Str", function(o) return o.Str end, "points" },
	{ "Dex", function(o) return o.Dex end, "points" },
	{ "Int", function(o) return o.Int end, "points" },
}

local current
local clicks = ui.clicks()

local function snapshot(output)
	local values = { }
	for index, entry in ipairs(COMPARED) do
		values[index] = entry[2](output)
	end
	return values
end

-- "Damage +4% · EHP -1% · Chaos res +12": what changed, biggest first is not needed; in order.
local function changes(before, after)
	local parts = { }
	for index, entry in ipairs(COMPARED) do
		local was, now = before[index], after[index]
		if type(was) == "number" and type(now) == "number" and was ~= now then
			local text
			if was == math.huge or now == math.huge then
				text = now == math.huge and "infinite" or "no longer infinite"
			elseif entry[3] == "relative" and was > 0 then
				local change = (now / was - 1) * 100
				if math.abs(change) >= 0.5 then
					text = string.format("%+d%%", change >= 0 and math.floor(change + 0.5) or -math.floor(-change + 0.5))
				end
			elseif entry[3] == "points" and math.abs(now - was) >= 1 then
				text = string.format("%+d", now - was)
			end
			if text then
				table.insert(parts, { label = entry[1] .. " " .. text, good = (now > was) })
			end
		end
	end
	return parts
end

-- What `output` changes against `base` (two PoB outputs), as "Damage +4%"-style parts with
-- good = whether it went up.
function trial.compare(base, output)
	return changes(snapshot(base or { }), snapshot(output or { }))
end

-- apply() makes the change, revert() puts things back; both are followed by a recalculation.
function trial.start(build, label, apply, revert)
	if current then
		trial.undo()
	end
	current = {
		build = build, label = label, revert = revert, unsaved = build.unsaved,
		before = snapshot(build.calcsTab.mainOutput or { }),
	}
	apply()
	build.buildFlag = true
end

function trial.active()
	return current ~= nil
end

function trial.undo()
	if not current then
		return
	end
	local build = current.build
	current.revert()
	build.buildFlag = true
	build.unsaved = current.unsaved
	current = nil
end

function trial.keep()
	current = nil
end

-- The bar over the top of the tab area, while a trial runs.
function trial.draw(x, y, width)
	clicks:reset()
	if not current then
		return
	end
	SetDrawLayer(90, 0)
	theme.box(x, y, width, BAR_HEIGHT, colors.accentFill, colors.accent, 8)
	theme.text(x + 14, y + 13, fontSize.heading, "UI BOLD", colors.accentText, "Trying: " .. current.label)
	local labelW = theme.width(fontSize.heading, "UI BOLD", "Trying: " .. current.label) + 24
	local after = snapshot(current.build.calcsTab.mainOutput or { })
	local cx = x + 14 + labelW
	local list = changes(current.before, after)
	if #list == 0 then
		theme.text(cx, y + 14, fontSize.body, "UI", colors.muted, "no change to your numbers")
	end
	local buttonsW = ui.buttonWidth("Keep") + ui.buttonWidth("Undo") + 24
	for _, part in ipairs(list) do
		local w = theme.width(fontSize.body, "UI BOLD", part.label) + 18
		if cx + w > x + width - buttonsW then
			break
		end
		theme.text(cx, y + 14, fontSize.body, "UI BOLD", part.good and colors.good or colors.bad, part.label)
		cx = cx + w
	end
	local bx = x + width - buttonsW + 8
	bx = bx + ui.button(clicks, bx, y + 6, "Keep", false, trial.keep) + 8
	ui.button(clicks, bx, y + 6, "Undo", true, trial.undo)
	SetDrawLayer(0, 0)
end

-- Before PoB handles input: clicks on the bar's buttons are taken.
function trial.input(inputEvents)
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" and clicks:click() then
			inputEvents[id] = nil
		end
	end
end

-- A timeless jewel with another seed: its conqueror line re-parsed in place, so the finder keeps
-- its place. Returns the trial label.
function trial.timelessSeed(build, item, seed)
	local original = item:BuildRaw()
	local oldSeed = item.jewelData and item.jewelData.conqueredBy and item.jewelData.conqueredBy.id
	if not oldSeed then
		return
	end
	-- The seed in its mod lines ("Commissioned 40320 coins ...") and in an imported title
	-- ("Elegant Hubris 40320; 4; ..."), so the jewel's name follows a kept seed.
	local changed = original:gsub("%f[%d]" .. oldSeed .. "%f[%D]", tostring(seed))
	-- The tree takes a jewel's conquests when its paths are rebuilt.
	local function useRaw(raw)
		item:ParseRaw(raw)
		build.itemsTab:PopulateSlots()
		build.spec:BuildAllDependsAndPaths()
	end
	trial.start(build, "seed " .. seed, function() useRaw(changed) end, function() useRaw(original) end)
end

-- The cluster jewel in `socketId` rewritten (newRaw: another passive count, another notable).
-- Its passives move, so the tree is rebuilt and the wanted notables (and the sockets holding
-- jewels) are allocated again by PoB's own pathing; Undo restores the item and the tree.
function trial.clusterJewel(build, item, socketId, newRaw, wantedNames, label)
	local spec = build.spec
	local original = item:BuildRaw()
	local treeState = spec:CreateUndoState()
	local function subGraphNodes()
		for _, subGraph in pairs(spec.subGraphs or { }) do
			if subGraph.parentSocket and subGraph.parentSocket.id == socketId then
				return subGraph.nodes
			end
		end
		return { }
	end
	trial.start(build, label, function()
		item:ParseRaw(newRaw)
		build.itemsTab:PopulateSlots()
		spec:BuildClusterJewelGraphs()
		spec:BuildAllDependsAndPaths()
		local wanted = { }
		for _, name in ipairs(wantedNames) do
			wanted[name] = true
		end
		for _, node in ipairs(subGraphNodes()) do
			local holdsJewel = node.type == "Socket" and (spec.jewels[node.id] or 0) > 0
			if (wanted[node.dn] or holdsJewel) and not spec.allocNodes[node.id] then
				spec:AllocNode(node)
			end
		end
		spec:BuildAllDependsAndPaths()
	end, function()
		item:ParseRaw(original)
		build.itemsTab:PopulateSlots()
		spec:RestoreUndoState(treeState)
		spec:BuildClusterJewelGraphs()
		spec:BuildAllDependsAndPaths()
	end)
end

-- An item (a trade listing) equipped in a slot; Undo puts the previous one back and removes it.
function trial.equip(build, slotName, item, label)
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[slotName]
	if not slot then
		return
	end
	local previous = slot.selItemId
	-- A jewel socket rebuilds cluster graphs and conquests: the tree goes back as it was too.
	local treeState = slot.nodeId and build.spec:CreateUndoState()
	trial.start(build, label, function()
		itemsTab:AddItem(item, true)
		slot:SetSelItemId(item.id)
		itemsTab:PopulateSlots()
		build.spec:BuildAllDependsAndPaths()
	end, function()
		slot:SetSelItemId(previous)
		if itemsTab.items[item.id] then
			itemsTab:DeleteItem(item, true)
		end
		itemsTab:PopulateSlots()
		if treeState then
			build.spec:RestoreUndoState(treeState)
			build.spec:BuildClusterJewelGraphs()
		end
		build.spec:BuildAllDependsAndPaths()
	end)
end

-- One of your own items put in a slot; Undo puts the previous one back.
function trial.equipExisting(build, slotName, itemId, label)
	local itemsTab = build.itemsTab
	local slot = itemsTab.slots[slotName]
	if not slot then
		return
	end
	local previous = slot.selItemId
	local treeState = slot.nodeId and build.spec:CreateUndoState()
	local function use(id)
		slot:SetSelItemId(id)
		itemsTab:PopulateSlots()
		build.spec:BuildAllDependsAndPaths()
	end
	trial.start(build, label, function() use(itemId) end, function()
		use(previous)
		if treeState then
			build.spec:RestoreUndoState(treeState)
			build.spec:BuildClusterJewelGraphs()
			build.spec:BuildAllDependsAndPaths()
		end
	end)
end

return trial
