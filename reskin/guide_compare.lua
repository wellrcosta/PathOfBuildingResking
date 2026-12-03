-- The guide comparison side by side: every item slot (yours and the guide's), the passives
-- one has and the other doesn't, the guide's skill groups gem by gem, and every setting that
-- differs. Drawn in reskin/guide.lua's screen, below the summary, one section at a time.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local compare = { }

local configOptions

local RARITY_COLORS = { RARE = colors.rarityRare, UNIQUE = colors.rarityUnique, RELIC = colors.rarityRelic, MAGIC = colors.rarityMagic, NORMAL = colors.text }
local STATUS = {
	same = { label = "Same", fill = colors.goodFill, text = colors.good },
	different = { label = "Different", fill = colors.accentFill, text = colors.accentText },
	missing = { label = "You have none", fill = colors.badFill, text = colors.bad },
	extra = { label = "Guide has none", fill = colors.tile, text = colors.faint },
}

compare.SECTIONS = {
	{ id = "gaps", label = "Biggest gaps" },
	{ id = "items", label = "Items" },
	{ id = "tree", label = "Passive tree" },
	{ id = "skills", label = "Skills" },
	{ id = "settings", label = "Settings" },
}

-- Data ---------------------------------------------------------------------------------------

local function itemName(item)
	return item and (item.title or item.name) or nil
end

local function sameItem(a, b)
	return a and b and itemName(a) == itemName(b) and a.baseName == b.baseName
end

local function slotItem(itemsTab, slotName)
	local slot = itemsTab.slots[slotName]
	return slot and slot.selItemId and itemsTab.items[slot.selItemId]
end

-- Every gear and flask slot either build fills, in PoB's order.
function compare.items(build, entry, gains)
	local rows = { }
	for _, slot in ipairs(build.itemsTab.orderedSlots) do
		local name = slot.slotName
		if not slot.nodeId and not name:find("Swap") and not name:find("Abyssal") then
			local mine, theirs = slotItem(build.itemsTab, name), slotItem(entry.itemsTab, name)
			if mine or theirs then
				local status = sameItem(mine, theirs) and "same" or not mine and "missing" or not theirs and "extra" or "different"
				table.insert(rows, { slotName = name, label = slot.label or name, mine = mine, theirs = theirs, status = status, gain = gains and gains[name] })
			end
		end
	end
	return rows
end

local function gemInfo(gem)
	local effect = gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
	return effect and effect.name or gem.nameSpec or "?", effect and effect.support
end

local function activeNames(group)
	local names, seen = { }, { }
	for _, gem in ipairs(group.gemList or { }) do
		local name, support = gemInfo(gem)
		if not support and not seen[name] then
			seen[name] = true
			table.insert(names, name)
		end
	end
	return names
end

-- Your group sharing an active skill with the guide's group.
local function matchingGroup(myGroups, guideGroup)
	local wanted = { }
	for _, name in ipairs(activeNames(guideGroup)) do
		wanted[name] = true
	end
	for _, group in ipairs(myGroups) do
		for _, name in ipairs(activeNames(group)) do
			if wanted[name] then
				return group
			end
		end
	end
end

local GEM_FIELDS = { "nameSpec", "gemId", "skillId", "level", "quality", "qualityId", "enableGlobal1", "enableGlobal2", "count" }

-- A gem for your build with the guide's gem's settings.
local function copyGem(gem)
	local copy = { enabled = true }
	for _, field in ipairs(GEM_FIELDS) do
		copy[field] = gem[field]
	end
	return copy
end

-- The guide's groups gem by gem (do you have each gem in the matching group?), what would
-- bring yours closer (a missing gem, a gem level, a whole group), then your groups that match
-- none of the guide's. The changes are measured later, one per frame (compare.measureNext).
function compare.skills(build, entry)
	local myGroups = build.skillsTab.socketGroupList or { }
	local guideGroups, used = { }, { }
	for _, group in ipairs(entry.skillsTab.socketGroupList or { }) do
		if #(group.gemList or { }) > 0 and group.enabled ~= false and not group.source then
			local mine = matchingGroup(myGroups, group)
			local have = { }
			if mine then
				used[mine] = true
				for _, gem in ipairs(mine.gemList) do
					have[(gemInfo(gem))] = gem
				end
			end
			local gems, changes, offered = { }, { }, { }
			for _, gem in ipairs(group.gemList) do
				local name, support = gemInfo(gem)
				local myGem = have[name]
				table.insert(gems, { name = name, support = support, level = gem.level, quality = gem.quality, have = myGem ~= nil, myLevel = myGem and myGem.level })
				if mine and not myGem and not offered[name] then
					offered[name] = true
					table.insert(changes, { kind = "add", label = "Add " .. name, group = mine, gem = copyGem(gem) })
				elseif myGem and (myGem.level or 0) < (gem.level or 0) then
					table.insert(changes, { kind = "level", label = string.format("%s level %d to %d", name, myGem.level, gem.level), myGem = myGem, group = mine, level = gem.level })
				end
			end
			if not mine then
				local copies = { }
				for _, gem in ipairs(group.gemList) do
					table.insert(copies, copyGem(gem))
				end
				table.insert(changes, { kind = "group", label = "Add this group", slot = group.slot, gems = copies })
			end
			table.insert(guideGroups, { title = table.concat(activeNames(group), ", "), slot = group.slot, gems = gems, matched = mine ~= nil, changes = changes })
		end
	end
	local extra = { }
	for _, group in ipairs(myGroups) do
		if not used[group] and #(group.gemList or { }) > 0 and not group.source then
			local names = activeNames(group)
			if #names > 0 then
				table.insert(extra, table.concat(names, ", "))
			end
		end
	end
	return guideGroups, extra
end

-- Makes a change to your build; returns how to undo it.
local function applyChange(build, change)
	local skillsTab = build.skillsTab
	if change.kind == "add" then
		table.insert(change.group.gemList, change.gem)
		skillsTab:ProcessSocketGroup(change.group)
		return function()
			for index, gem in ipairs(change.group.gemList) do
				if gem == change.gem then
					table.remove(change.group.gemList, index)
					break
				end
			end
			skillsTab:ProcessSocketGroup(change.group)
		end
	elseif change.kind == "level" then
		local saved = change.myGem.level
		change.myGem.level = change.level
		skillsTab:ProcessSocketGroup(change.group)
		return function()
			change.myGem.level = saved
			skillsTab:ProcessSocketGroup(change.group)
		end
	end
	local group = { label = "", enabled = true, slot = change.slot, gemList = change.gems }
	table.insert(skillsTab.socketGroupList, group)
	skillsTab:ProcessSocketGroup(group)
	return function()
		for index, other in ipairs(skillsTab.socketGroupList) do
			if other == group then
				table.remove(skillsTab.socketGroupList, index)
				break
			end
		end
	end
end

-- Measures the next unmeasured change (one calculation pass), then rebuilds PoB's output
-- once all are done. gainOver(output) turns an output into { damage, defense } fractions.
function compare.measureNext(build, groups, gainOver)
	for _, group in ipairs(groups) do
		for _, change in ipairs(group.changes) do
			if change.gain == nil then
				-- Marked first: a change that fails to measure is not tried again every frame.
				change.gain = false
				local undo = applyChange(build, change)
				local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
				undo()
				if ok and env then
					change.gain = gainOver(env.player.output)
				end
				groups.pendingRebuild = true
				return
			end
		end
	end
	if groups.pendingRebuild then
		groups.pendingRebuild = false
		local buildFlag = build.buildFlag
		build.calcsTab:BuildOutput()
		build.buildFlag = buildFlag
	end
end

-- Keeps a change for good (the Skills tab's undo reverts it).
function compare.applyForGood(build, change)
	applyChange(build, change)
	build.skillsTab:AddUndoState()
	build.buildFlag = true
end

local function valueText(varData, value)
	if value == nil or value == false or value == "" then
		return varData.type == "check" and "off" or "-"
	elseif value == true then
		return "on"
	end
	if varData.type == "list" then
		local list = varData.list or { }
		for _, item in ipairs(list) do
			if item.val == value then
				return StripEscapes(tostring(item.label))
			end
		end
		-- A value PoB no longer lists (from an older version): PoB shows its default.
		local default = list[varData.defaultIndex or 1]
		return default and StripEscapes(tostring(default.label)) or tostring(value)
	end
	return tostring(value)
end

local function isUnset(value)
	return value == nil or value == false or value == "" or value == 0
end

-- Every configuration option set differently in the two builds.
function compare.settings(build, entry)
	configOptions = configOptions or LoadModule("Modules/ConfigOptions")
	local mine, theirs = build.configTab.input, entry.configTab.input
	local rows = { }
	for _, varData in ipairs(configOptions) do
		local var = varData.var
		if var and varData.label and varData.type ~= "text" then
			local a, b = mine[var], theirs[var]
			local mineText, theirText = valueText(varData, a), valueText(varData, b)
			if a ~= b and not (isUnset(a) and isUnset(b)) and mineText ~= theirText then
				table.insert(rows, {
					label = StripEscapes(varData.label):gsub("[%?:]%s*$", ""),
					mine = mineText,
					theirs = theirText,
				})
			end
		end
	end
	return rows
end

-- Drawing ------------------------------------------------------------------------------------

local function gainText(gain, focus)
	if not gain then
		return nil, colors.faint
	end
	local value = gain[focus]
	if value < 0.005 and value > -0.005 then
		return "no " .. focus .. " change", colors.faint
	end
	return string.format("%+d%% %s", math.floor(value * 100 + 0.5), focus), value > 0 and colors.good or colors.bad
end

local function badge(x, y, status)
	local style = STATUS[status]
	local w = theme.width(fontSize.small, "UI BOLD", style.label) + 16
	theme.rect(x, y, w, 22, style.fill, 6)
	theme.text(x + 8, y + 4, fontSize.small, "UI BOLD", style.text, style.label)
	return w
end

local function itemBox(ctx, x, y, w, h, item, emptyText, slotName, onRightClick)
	theme.box(x, y, w, h, colors.panel, colors.line, theme.radius.card)
	if not item then
		theme.text(x + 12, y + h / 2 - 8, fontSize.body, "UI", colors.faint, emptyText)
		return
	end
	local name, base = itemName(item), item.baseName or ""
	theme.text(x + 12, y + 9, ui.shrink(fontSize.body, "UI BOLD", name, w - 24), "UI BOLD", RARITY_COLORS[item.rarity] or colors.text, name)
	theme.text(x + 12, y + 30, ui.shrink(fontSize.small, "UI", base, w - 24, 9), "UI", colors.muted, base)
	table.insert(ctx.buttons, { x = x, y = y, w = w, h = h, tooltipItem = item, slotName = slotName, onRightClick = onRightClick })
end

-- A small button, for actions repeated on every row.
local function smallButton(ctx, x, y, label, primary, onClick)
	local w, h = ui.buttonWidth(label), theme.metrics.buttonCompact
	ui.drawButton(x, y, w, h, label, { primary = primary })
	table.insert(ctx.buttons, { x = x, y = y, w = w, h = h, onClick = onClick })
	return w
end

function compare.drawItems(ctx, rows, x, y, width)
	theme.text(x, y, fontSize.body, "UI", colors.muted, "Hover an item for PoB's tooltip; right-click the guide's to find it on trade. The change is measured with the guide's item in your build.")
	y = y + 28
	local labelW, actionW = 120, 250
	local boxW = (width - labelW - actionW - 40) / 2
	theme.text(x + labelW, y, fontSize.body, "UI BOLD", colors.faint, "Yours")
	theme.text(x + labelW + boxW + 20, y, fontSize.body, "UI BOLD", colors.faint, "The guide's")
	y = y + 22
	for _, row in ipairs(rows) do
		local h = 52
		local trade = row.theirs and function() ctx.onAction({ action = "tradeGuideItem", slotName = row.slotName, item = row.theirs }) end
		theme.text(x, y + 6, fontSize.body, "UI BOLD", colors.text, row.label)
		badge(x, y + 26, row.status)
		itemBox(ctx, x + labelW, y, boxW, h, row.mine, "Nothing equipped", row.slotName)
		itemBox(ctx, x + labelW + boxW + 20, y, boxW, h, row.theirs, "Nothing", row.slotName, trade)
		local ax = x + width - actionW + 16
		local text, color = gainText(row.gain, ctx.focus)
		if text then
			theme.text(ax, y + 2, fontSize.body, "UI BOLD", color, text)
		end
		if row.theirs and row.status ~= "same" then
			ax = ax + smallButton(ctx, ax, y + 22, "Find on trade", true, trade) + 6
			smallButton(ctx, ax, y + 22, "Equip it", false, function()
				ctx.onAction({ action = "equipGuideItem", slotName = row.slotName, item = row.theirs })
			end)
		end
		y = y + h + 8
	end
	return y
end

local function nodeList(ctx, x, y, width, title, entries, color)
	theme.text(x, y, fontSize.heading, "UI BOLD", colors.text, title)
	y = y + 26
	if #entries == 0 then
		theme.text(x, y, fontSize.body, "UI", colors.faint, "None")
		return y + 24
	end
	for _, entry in ipairs(entries) do
		theme.rect(x, y + 5, 8, 8, color, 4)
		local nameH = ui.wrapped(x + 16, y, fontSize.body, "UI", colors.text, entry.name, width - 190, 20)
		if entry.text then
			theme.text(x + width, y, fontSize.body, "UI BOLD", entry.textColor, entry.text, "RIGHT_X")
		end
		y = y + nameH + 4
	end
	return y
end

function compare.drawTree(ctx, tree, x, y, width)
	if not tree then
		theme.text(x, y, fontSize.body, "UI", colors.muted, "Your passive tree matches the guide's.")
		return y + 30
	end
	if not tree.missing then
		theme.text(x, y, fontSize.heading, "UI BOLD", colors.text, tree.title)
		theme.text(x, y + 26, fontSize.body, "UI", colors.muted, tree.detail)
		return y + 60
	end
	theme.text(x, y, fontSize.body, "UI", colors.muted, string.format("The guide has %d points you don't, you have %d it doesn't.", tree.added, tree.removed))
	local label = "Show the differences on the tree"
	ctx.button(x + width - ctx.buttonWidth(label), y - 8, label, true, function() ctx.onAction(tree) end)
	y = y + 40
	local colW = (width - 40) / 2
	local missing = { }
	for _, entry in ipairs(tree.missing) do
		local text, color = gainText(entry.gain, ctx.focus)
		table.insert(missing, { name = entry.name, text = text or "not measured", textColor = text and color or colors.faint })
	end
	local extra = { }
	for _, node in ipairs(tree.extra) do
		table.insert(extra, { name = node.dn or "?" })
	end
	local leftEnd = nodeList(ctx, x, y, colW, "Notables and keystones the guide has, you don't", missing, colors.good)
	local rightEnd = nodeList(ctx, x + colW + 40, y, colW, "Yours the guide doesn't take", extra, colors.bad)
	return math.max(leftEnd, rightEnd)
end

local function gemChip(ctx, x, y, gem)
	local text = gem.name .. (gem.level and ("  " .. gem.level .. "/" .. (gem.quality or 0)) or "")
	local w = theme.width(fontSize.body, "UI", text) + 20
	local border = gem.have and colors.goodBorder or colors.badBorder
	theme.box(x, y, w, 26, gem.have and colors.goodFill or colors.badFill, border, 6)
	theme.text(x + 10, y + 5, fontSize.body, gem.support and "UI" or "UI BOLD", gem.have and colors.text or colors.badText, text)
	return w
end

local function drawChange(ctx, change, x, y, width)
	theme.rect(x, y + 6, 6, 6, colors.accent, 3)
	theme.text(x + 14, y, fontSize.body, "UI", colors.text, change.label)
	local text, color
	if change.gain == nil then
		text, color = "measuring...", colors.faint
	elseif change.gain == false then
		text, color = "could not measure", colors.faint
	else
		text, color = gainText(change.gain, ctx.focus)
	end
	theme.text(x + 14 + theme.width(fontSize.body, "UI", change.label) + 16, y, fontSize.body, "UI BOLD", color, text)
	local label = change.kind == "level" and "Set level" or "Add"
	smallButton(ctx, x + width - theme.width(fontSize.body, "UI", label) - 20, y - 4, label, true, function() ctx.onAction({ action = "applySkillChange", change = change }) end)
	return y + 28
end

function compare.drawSkills(ctx, groups, extra, x, y, width)
	theme.text(x, y, fontSize.body, "UI", colors.muted, "The guide's skill groups gem by gem: green you have, red you don't (level/quality). Below each, what bringing yours closer changes, measured on your build.")
	y = y + 30
	for _, group in ipairs(groups) do
		local titleH = ui.wrapped(x, y, fontSize.heading, "UI BOLD", group.matched and colors.text or colors.badText, group.title ~= "" and group.title or "Supports only", width - 260, 20)
		local where = group.slot and (" · " .. group.slot) or ""
		theme.text(x + width, y + 1, fontSize.body, "UI", colors.faint, (group.matched and "you have this skill" or "you don't use this skill") .. where, "RIGHT_X")
		y = y + titleH + 4
		local cx = x
		for _, gem in ipairs(group.gems) do
			local w = theme.width(fontSize.body, "UI", gem.name .. "  00/00") + 20
			if cx + w > x + width then
				cx, y = x, y + 32
			end
			cx = cx + gemChip(ctx, cx, y, gem) + 6
		end
		y = y + 34
		for _, change in ipairs(group.changes) do
			y = drawChange(ctx, change, x + 12, y, width - 12)
		end
		y = y + 12
	end
	if #extra > 0 then
		theme.text(x, y, fontSize.heading, "UI BOLD", colors.text, "Your skills the guide doesn't use")
		y = y + 24
		for _, title in ipairs(extra) do
			theme.text(x, y, fontSize.body, "UI", colors.muted, title)
			y = y + 22
		end
	end
	return y
end

function compare.drawSettings(ctx, rows, assumptionRow, x, y, width)
	if assumptionRow then
		-- Its own line above the table: the buffs and conditions the guide counts.
		local label = assumptionRow.actionLabel
		local titleH = ui.wrapped(x, y + 9, fontSize.body, "UI", colors.muted, assumptionRow.title, width - ctx.buttonWidth(label) - 20, 18)
		ctx.button(x + width - ctx.buttonWidth(label), y, label, true, function() ctx.onAction(assumptionRow) end)
		y = y + math.max(52, titleH + 30)
	end
	if #rows == 0 then
		theme.text(x, y, fontSize.body, "UI", colors.muted, "Your settings match the guide's.")
		return y + 30
	end
	local colW = 200
	local labelW = width - colW * 2
	theme.text(x, y, fontSize.body, "UI BOLD", colors.faint, "Setting")
	theme.text(x + labelW, y, fontSize.body, "UI BOLD", colors.faint, "Yours")
	theme.text(x + labelW + colW, y, fontSize.body, "UI BOLD", colors.faint, "The guide's")
	y = y + 26
	for index, row in ipairs(rows) do
		-- Rows grow with the longest of their three cells; nothing is cut.
		local rowH = math.max(ui.wrappedHeight(fontSize.body, "UI", row.label, labelW - 16, 18),
			ui.wrappedHeight(fontSize.body, "UI", row.mine, colW - 16, 18),
			ui.wrappedHeight(fontSize.body, "UI BOLD", row.theirs, colW - 16, 18)) + 8
		if index % 2 == 0 then
			theme.rect(x - 8, y - 4, width + 16, rowH, colors.panel, 4)
		end
		ui.wrapped(x, y, fontSize.body, "UI", colors.text, row.label, labelW - 16, 18)
		ui.wrapped(x + labelW, y, fontSize.body, "UI", colors.muted, row.mine, colW - 16, 18)
		ui.wrapped(x + labelW + colW, y, fontSize.body, "UI BOLD", colors.accentText, row.theirs, colW - 16, 18)
		y = y + rowH
	end
	return y
end

return compare
