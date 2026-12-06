-- "Compare with a guide": loads a guide build next to yours and explains where the gap in
-- damage and defense comes from. Each difference is measured with PoB's calculator on YOUR
-- build by changing only that one thing (the guide's assumptions, one item slot, the tree).

local theme = require("reskin.theme")
local minions = require("reskin.minions")
local maxroll = require("reskin.maxroll")
local mobalytics = require("reskin.mobalytics")
local assumptions = require("reskin.assumptions")
local compare = require("reskin.guide_compare")
local ui = require("reskin.ui")
local colors = theme.colors
local fontSize = theme.fontSize

local guide = { }

local PAD = 24
local MAX_NOTABLES_MEASURED = 30
local MIN_GAIN = 0.01

local function chaosText(value)
	return value == math.huge and "immune" or theme.percent(value)
end

local function metrics(output)
	return {
		damage = minions.totalDamage(output),
		defense = output.TotalEHP or 0,
	}
end

-- The guide's numbers, set while analyzing: a build with no damage at all (nothing to grow by
-- a percentage) measures gains as a share of the guide's instead.
local guideBase

local function gainOver(base, output)
	local now = metrics(output)
	local gain = { ofGuide = { } }
	for _, key in ipairs({ "damage", "defense" }) do
		if base[key] > 0 then
			gain[key] = now[key] / base[key] - 1
		elseif guideBase and guideBase[key] > 0 then
			gain[key] = now[key] / guideBase[key]
			gain.ofGuide[key] = true
		else
			gain[key] = 0
		end
	end
	return gain
end

local function decodeCode(code)
	code = code:gsub("%s", "")
	local xmlText = Inflate(common.base64.decode(code:gsub("-", "+"):gsub("_", "/")))
	return xmlText
end

-- Loads a guide from a build code or a build site link (pobb.in, poe.ninja...).
-- onDone(xmlText) or onDone(nil, message).
function guide.fetch(text, onDone)
	text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then
		return onDone(nil, "The clipboard is empty. Copy the guide's build code or link first.")
	end
	-- Maxroll guides and planners, Mobalytics guides (read in a browser window): converted by the
	-- reskin (most have no PoB export).
	local function converted(xmlText, nameOrError)
		onDone(xmlText, not xmlText and nameOrError or nil)
	end
	if maxroll.parse(text) then
		return maxroll.fetch(text, converted)
	elseif mobalytics.isLink(text) then
		return mobalytics.fetch(text, converted)
	end
	for _, site in ipairs(buildSites.websiteList) do
		if text:match(site.matchURL) then
			buildSites.DownloadBuild(text, site, function(ok, body)
				if not ok then
					return onDone(nil, "Could not download the build: " .. tostring(body))
				end
				local xmlText = decodeCode(body)
				onDone(xmlText, xmlText and nil or "The downloaded build could not be read.")
			end)
			return
		end
	end
	local xmlText = decodeCode(text)
	if not xmlText then
		return onDone(nil, "The clipboard does not hold a build code or a supported build link.")
	end
	onDone(xmlText)
end

-- The most recently saved builds in PoB's build folder (top level), newest first.
function guide.recentBuilds(limit, excludePath)
	local builds = { }
	local handle = main.buildPath and NewFileSearch(main.buildPath .. "*.xml")
	while handle do
		local fileName = handle:GetFileName()
		local path = main.buildPath .. fileName
		if path ~= excludePath then
			table.insert(builds, { name = fileName:gsub("%.xml$", ""), path = path, modified = handle:GetFileModifiedTime() or 0 })
		end
		if not handle:NextFile() then
			break
		end
	end
	table.sort(builds, function(a, b) return a.modified > b.modified end)
	return { unpack(builds, 1, limit) }
end

function guide.loadFile(path)
	local file = io.open(path, "r")
	if not file then
		return nil
	end
	local xmlText = file:read("*a")
	file:close()
	return xmlText
end

function guide.load(xmlText, label)
	return theme.newControl("CompareEntry", xmlText, label or "Guide")
end

-- Measures the build with the guide's assumption options switched on, then restores them.
local function measureAssumptions(build, entry, base)
	local mine, theirs = build.configTab.input, entry.configTab.input
	local changes = { }
	for _, varData in ipairs(assumptions.options()) do
		local guideValue = theirs[varData.var]
		if assumptions.isAssumed(varData, guideValue) and mine[varData.var] ~= guideValue then
			table.insert(changes, { var = varData.var, value = guideValue, label = assumptions.label(varData, guideValue) })
		end
	end
	if #changes == 0 then
		return nil
	end
	local overrides = { }
	for _, change in ipairs(changes) do
		overrides[change.var] = change.value
	end
	local gain, err = assumptions.withInputs(build, overrides, function(output)
		return gainOver(base, output)
	end)
	if not gain then
		ConPrintf("Guide: measuring assumptions failed: %s", tostring(err))
		return nil
	end
	local labels = { }
	for index = 1, math.min(4, #changes) do
		table.insert(labels, changes[index].label)
	end
	local more = #changes > 4 and (" and " .. (#changes - 4) .. " more") or ""
	return {
		category = "Assumptions",
		title = #changes == 1 and "The guide counts a buff you have turned off" or ("The guide counts " .. #changes .. " buffs or conditions you have turned off"),
		detail = table.concat(labels, ", ") .. more .. ". Use them only if you really keep them up in the game.",
		gain = gain,
		action = "copyAssumptions",
		actionLabel = "Copy guide settings",
		changes = changes,
	}
end

local function itemKey(item)
	return item and ((item.title or item.name or "") .. "|" .. (item.baseName or "")) or nil
end

local function measureItems(build, entry, calcFunc, base)
	local rows, gains = { }, { }
	for _, slot in ipairs(build.itemsTab.orderedSlots or { }) do
		local slotName = slot.slotName
		local guideSlot = entry.itemsTab.slots[slotName]
		local guideItem = guideSlot and guideSlot.selItemId and entry.itemsTab.items[guideSlot.selItemId]
		local myItem = slot.selItemId and build.itemsTab.items[slot.selItemId]
		if guideItem and not slot.nodeId and not slotName:find("Swap") and itemKey(guideItem) ~= itemKey(myItem) then
			local ok, output = pcall(calcFunc, { repSlotName = slotName, repItem = guideItem })
			if ok and output then
				local gain = gainOver(base, output)
				gains[slotName] = gain
				if gain.damage >= MIN_GAIN or gain.defense >= MIN_GAIN then
					local mine = myItem and (myItem.title or myItem.name) or "nothing"
					table.insert(rows, {
						category = "Items",
						title = slot.label .. ": the guide uses " .. (guideItem.title or guideItem.name),
						detail = "You have " .. mine .. " there.",
						gain = gain,
						action = "ITEMS",
						actionLabel = "Open items",
						item = guideItem,
						slotName = slotName,
					})
				end
			end
		end
	end
	return rows, gains
end

local function measureTree(build, entry, calcFunc, base)
	local mySpec, guideSpec = build.spec, entry.spec
	if not (mySpec and guideSpec) then
		return nil
	end
	if mySpec.treeVersion ~= guideSpec.treeVersion then
		return {
			category = "Passive tree",
			title = "The guide uses another passive tree version",
			detail = string.format("Yours is %s, the guide's is %s, so the trees can't be compared node by node. Switch the version on the tree tab to match.",
				(tostring(mySpec.treeVersion):gsub("_", ".")), (tostring(guideSpec.treeVersion):gsub("_", "."))),
			action = "TREE",
			actionLabel = "Show the tree",
		}
	end
	local addNodes, removeNodes, notables, extraNotables = { }, { }, { }, { }
	local added, removed = 0, 0
	for id in pairs(guideSpec.allocNodes) do
		local node = mySpec.nodes[id]
		if node and not mySpec.allocNodes[id] then
			addNodes[node] = true
			added = added + 1
			if node.type == "Notable" or node.type == "Keystone" then
				table.insert(notables, node)
			end
		end
	end
	for id, node in pairs(mySpec.allocNodes) do
		if not guideSpec.allocNodes[id] then
			removeNodes[node] = true
			removed = removed + 1
			if node.type == "Notable" or node.type == "Keystone" then
				table.insert(extraNotables, node)
			end
		end
	end
	if added == 0 and removed == 0 then
		return nil
	end
	local ok, output = pcall(calcFunc, { addNodes = addNodes, removeNodes = removeNodes })
	if not ok or not output then
		return nil
	end
	-- Rank the missing notables by what each one adds on its own.
	local ranked = { }
	for index = 1, math.min(MAX_NOTABLES_MEASURED, #notables) do
		local node = notables[index]
		local single, nodeOutput = pcall(calcFunc, { addNodes = { [node] = true } })
		if single and nodeOutput then
			local gain = gainOver(base, nodeOutput)
			table.insert(ranked, { name = node.dn or node.name or "?", node = node, gain = gain, score = math.max(gain.damage, gain.defense) })
		end
	end
	-- Notables past the measured ones are still listed, unmeasured.
	for index = MAX_NOTABLES_MEASURED + 1, #notables do
		table.insert(ranked, { name = notables[index].dn or "?", node = notables[index], score = -1 })
	end
	table.sort(ranked, function(a, b) return a.score > b.score end)
	local names = { }
	for index = 1, math.min(3, #ranked) do
		table.insert(names, ranked[index].name)
	end
	local detail = added .. " points the guide has that you don't, " .. removed .. " you have that it doesn't."
	if #names > 0 then
		detail = detail .. " Biggest missing: " .. table.concat(names, ", ") .. "."
	end
	local missingNodes, extraNodes = { }, { }
	for node in pairs(addNodes) do
		table.insert(missingNodes, node)
	end
	for node in pairs(removeNodes) do
		table.insert(extraNodes, node)
	end
	return {
		category = "Passive tree",
		title = #notables .. " notables and keystones you don't have",
		detail = detail,
		gain = gainOver(base, output),
		action = "showNodes",
		actionLabel = "Show the differences on the tree",
		nodes = missingNodes,
		extraNodes = extraNodes,
		missing = ranked,
		extra = extraNotables,
		added = added,
		removed = removed,
	}
end

local function mainSkillInfo(env)
	local skill = env and env.player and env.player.mainSkill
	local effect = skill and skill.activeEffect
	if not effect or not effect.grantedEffect then
		return nil
	end
	return { name = effect.grantedEffect.name, level = effect.level or 0, quality = effect.quality or 0 }
end

local function gemRow(build, entry)
	local mine, theirs = mainSkillInfo(build.calcsTab.mainEnv), mainSkillInfo(entry.calcsTab.mainEnv)
	if not (mine and theirs) then
		return nil
	end
	if mine.name ~= theirs.name then
		-- If one of your socket groups already has the guide's skill, offer to make it the main one.
		for index, group in ipairs(build.skillsTab.socketGroupList or { }) do
			for _, gem in ipairs(group.gemList or { }) do
				local gemName = gem.grantedEffect and gem.grantedEffect.name or gem.nameSpec
				if gemName == theirs.name and group.enabled ~= false then
					return {
						category = "Skills",
						title = "Your main skill is " .. mine.name .. ", the guide's is " .. theirs.name,
						detail = "You already have " .. theirs.name .. " in your skills. Make it your main skill to compare like for like.",
						action = "useMainSkill",
						socketGroup = index,
						actionLabel = "Use it as main skill",
					}
				end
			end
		end
		return {
			category = "Skills",
			title = "Your main skill is " .. mine.name .. ", the guide's is " .. theirs.name,
			detail = "Add " .. theirs.name .. " to your skills to compare like for like.",
			action = "SKILLS",
			actionLabel = "Open skills",
		}
	end
	if mine.level ~= theirs.level or mine.quality ~= theirs.quality then
		return {
			category = "Skills",
			title = string.format("%s is level %d, the guide's is %d", mine.name, mine.level, theirs.level),
			detail = string.format("Quality %d%% vs %d%%. Gem levels from items count here too.", mine.quality, theirs.quality),
			action = "SKILLS",
			actionLabel = "Open skills",
		}
	end
end

-- Everything the screen shows; recomputed when a guide is loaded or the build changes.
function guide.analyze(build, entry)
	local mineOutput, guideOutput = build.calcsTab.mainOutput, entry:GetOutput()
	local base = metrics(mineOutput)
	guideBase = metrics(guideOutput)
	local rows = { }
	local assumptionRow = measureAssumptions(build, entry, base)
	if assumptionRow then
		table.insert(rows, assumptionRow)
	end
	local calcFunc = build.calcsTab:GetMiscCalculator()
	local itemRows, itemGains = measureItems(build, entry, calcFunc, base)
	for _, row in ipairs(itemRows) do
		table.insert(rows, row)
	end
	local treeRow = measureTree(build, entry, calcFunc, base)
	if treeRow then
		table.insert(rows, treeRow)
	end
	local gems = gemRow(build, entry)
	local skillGroups, skillExtra = compare.skills(build, entry)
	return {
		-- What an output gains over your build now, for measures made later (skill changes).
		gainOver = function(output) return gainOver(base, output) end,
		itemRows = compare.items(build, entry, itemGains),
		skillGroups = skillGroups,
		skillExtra = skillExtra,
		settings = compare.settings(build, entry),
		mine = base,
		theirs = metrics(guideOutput),
		resists = {
			mine = (mineOutput.FireResist or 0) >= 75 and (mineOutput.ColdResist or 0) >= 75 and (mineOutput.LightningResist or 0) >= 75,
			theirs = (guideOutput.FireResist or 0) >= 75 and (guideOutput.ColdResist or 0) >= 75 and (guideOutput.LightningResist or 0) >= 75,
			-- Chaos isn't part of "capped" (most builds leave it below the cap) but matters a lot.
			-- Chaos Inoculation (immune) counts as above any resistance.
			myChaos = mineOutput.ChaosMaximumHitTaken == math.huge and math.huge or mineOutput.ChaosResist or 0,
			theirChaos = guideOutput.ChaosMaximumHitTaken == math.huge and math.huge or guideOutput.ChaosResist or 0,
		},
		rows = rows,
		gems = gems,
		itemGains = itemGains,
		tree = treeRow,
		assumptionRow = assumptionRow,
		myLevel = build.characterLevel,
		guideLevel = entry.characterLevel,
	}
end

-- Puts a copy of the guide's item in your build and equips it (Ctrl+Z undoes it).
function guide.equipItem(build, slotName, guideItem)
	local itemsTab = build.itemsTab
	local item = theme.newControl("Item", guideItem:BuildRaw())
	itemsTab:AddItem(item, true)
	local slot = itemsTab.slots[slotName]
	if slot then
		slot:SetSelItemId(item.id)
	end
	itemsTab:PopulateSlots()
	itemsTab:AddUndoState()
	build.buildFlag = true
end

-- Applies the guide's assumption options to the build for good.
function guide.copyAssumptions(build, row)
	for _, change in ipairs(row.changes or { }) do
		build.configTab.input[change.var] = change.value
	end
	build.configTab:UpdateControls()
	build.configTab:BuildModList()
	build.configTab.modFlag = true
	build.buildFlag = true
end

-- Rows ordered by the gain in the chosen focus ("damage" or "defense"), biggest first.
-- Unmeasured rows (no gain) come last, in their original order.
function guide.sortedRows(analysis, focus)
	local measured, unmeasured = { }, { }
	for _, row in ipairs(analysis.rows) do
		table.insert(row.gain and measured or unmeasured, row)
	end
	table.sort(measured, function(a, b) return a.gain[focus] > b.gain[focus] end)
	for _, row in ipairs(unmeasured) do
		table.insert(measured, row)
	end
	if analysis.gems then
		table.insert(measured, analysis.gems)
	end
	return measured
end

-- Drawing -----------------------------------------------------------------------------------

local CATEGORY_STYLE = {
	Assumptions = { fill = colors.accentFill, text = colors.accentText },
	Items = { fill = colors.purpleFill, text = colors.purple },
	["Passive tree"] = { fill = colors.goodFill, text = colors.good },
	Skills = { fill = colors.infoFill, text = colors.link },
}

local function button(buttons, x, y, label, primary, onClick)
	local w, h = ui.buttonWidth(label), theme.metrics.button
	ui.drawButton(x, y, w, h, label, { primary = primary })
	table.insert(buttons, { x = x, y = y, w = w, h = h, onClick = onClick })
	return w
end

local function percentText(fraction)
	if fraction >= 10 then
		return string.format("x%.0f", fraction + 1)
	elseif fraction >= 1 then
		return string.format("x%.1f", fraction + 1)
	end
	return string.format("+%d%%", math.floor(fraction * 100 + 0.5))
end

local function summaryCard(x, y, w, label, mine, theirs, formatter)
	theme.box(x, y, w, 128, colors.panel, colors.line, theme.radius.card)
	theme.text(x + 20, y + 18, fontSize.body, "UI", colors.muted, label)
	theme.text(x + 20, y + 42, fontSize.stat, "UI BOLD", colors.text, formatter(mine))
	local mineW = theme.width(fontSize.stat, "UI BOLD", formatter(mine))
	theme.text(x + 32 + mineW, y + 56, fontSize.body, "UI", colors.muted, "vs " .. formatter(theirs))
	if mine <= 0 and theirs <= 0 then
		-- Minion, mercenary or support builds: PoB only calculates the main skill selected.
		theme.text(x + 20, y + 90, fontSize.body, "UI", colors.muted, "Both main skills deal no damage.")
		theme.text(x + 20, y + 106, fontSize.body, "UI", colors.faint, "Pick the skill that does (e.g. a minion) in Your build.")
		return
	end
	local fraction = theirs > 0 and math.min(1, mine / theirs) or 1
	local barColor = fraction >= 0.9 and colors.goodBar or fraction >= 0.5 and colors.warn or colors.badBar
	theme.rect(x + 20, y + 90, w - 40, 8, colors.track, 4)
	theme.rect(x + 20, y + 90, math.max(8, (w - 40) * fraction), 8, barColor, 4)
	local noteColor = fraction >= 0.9 and colors.good or fraction >= 0.5 and colors.warn or colors.bad
	local percent = theirs > 0 and mine / theirs * 100
	local note = ""
	if percent and percent >= 100000 then
		-- Infinite (some setups come out of PoB that way) or too large to read as a percentage.
		note = "far above the guide"
	elseif percent then
		note = string.format("%d%% of the guide", math.floor(percent + 0.5))
	end
	theme.text(x + 20, y + 104, fontSize.body, "UI BOLD", noteColor, note)
end

-- The viewport being drawn into, for hover checks in viewport coordinates.
local currentViewport = { x = 0, y = 0 }

local function drawRecent(state, x, y, w, buttons)
	local recent = state.recent or { }
	if #recent == 0 then
		return y
	end
	theme.text(x, y, fontSize.heading, "UI BOLD", colors.text, "Or compare with one of your saved builds")
	y = y + 30
	for _, build in ipairs(recent) do
		local cursorX, cursorY = GetCursorPos()
		cursorX, cursorY = cursorX - currentViewport.x, cursorY - currentViewport.y
		local row = { x = x, y = y, w = w, h = 36 }
		local hover = cursorX >= row.x and cursorX < row.x + row.w and cursorY >= row.y and cursorY < row.y + row.h
		theme.box(x, y, w, 36, hover and colors.raised or colors.panel, hover and colors.controlHover or colors.line, theme.radius.tile)
		theme.text(x + 16, y + 10, fontSize.body, "UI", colors.text, build.name)
		theme.text(x + w - 16, y + 11, fontSize.body, "UI", colors.muted, "Use as guide", "RIGHT_X")
		row.onClick = function() state.onPickRecent(build) end
		table.insert(buttons, row)
		y = y + 42
	end
	return y
end

local function drawEmpty(state, width, buttons)
	local x, y, w = PAD, PAD, math.min(760, width - PAD * 2)
	SetDrawLayer(nil, 1)
	theme.box(x, y, w, 250, colors.panel, colors.line, theme.radius.card)
	SetDrawLayer(nil, 2)
	theme.text(x + 28, y + 26, fontSize.title, "UI BOLD", colors.text, "Compare with a guide")
	local lines = theme.wrap(fontSize.body, "UI", "Copy a guide's build code or its pobb.in / poe.ninja link, then paste it here. You will see where the guide's damage and defense come from and what your build is missing, measured on your own build.", w - 56)
	local cy = y + 68
	for _, line in ipairs(lines) do
		theme.text(x + 28, cy, fontSize.body, "UI", colors.muted, line)
		cy = cy + 22
	end
	cy = cy + 18
	local bx = x + 28
	bx = bx + button(buttons, bx, cy, "Paste guide build", true, state.onPaste) + 10
	if state.onUseCompareTab then
		button(buttons, bx, cy, "Use the build from the Compare tab", false, state.onUseCompareTab)
	end
	if state.message then
		theme.text(x + 28, cy + 52, fontSize.body, "UI", state.messageIsError and colors.bad or colors.muted, state.message)
	end
	return drawRecent(state, x, y + 280, w, buttons)
end

-- The sections of the comparison, as a row of tabs; returns the y below it.
local function drawSectionTabs(state, buttons, x, y, maxWidth)
	local current = state.section or "gaps"
	local cx = x
	for _, section in ipairs(compare.SECTIONS) do
		local w = theme.width(fontSize.heading, "UI BOLD", section.label) + 28
		local active = section.id == current
		if active then
			theme.rect(cx, y, w, 38, colors.raised, 8)
			theme.rect(cx + 10, y + 34, w - 20, 3, colors.accent, 1)
		end
		theme.text(cx + 14, y + 10, fontSize.body, active and "UI BOLD" or "UI", active and colors.text or colors.muted, section.label)
		table.insert(buttons, { x = cx, y = y, w = w, h = 38, onClick = function() state.section = section.id end })
		cx = cx + w + 4
	end
	return y
end

-- Draws the guide screen; returns buttons and content height.
function guide.draw(state, viewport, scroll)
	local buttons = { }
	currentViewport = viewport
	SetViewport(viewport.x, viewport.y, viewport.width, viewport.height)
	SetDrawLayer(1, 0)
	theme.rect(0, 0, viewport.width, viewport.height, colors.ground)
	local width = viewport.width
	local bottom
	if not state.analysis then
		bottom = drawEmpty(state, width, buttons)
	else
		local analysis = state.analysis
		local top = PAD - (scroll or 0)
		local inner = width - PAD * 2
		SetDrawLayer(nil, 2)
		theme.text(PAD, top, fontSize.title, "UI BOLD", colors.text, "You compared with the guide")
		theme.text(PAD, top + 34, fontSize.body, "UI", colors.muted, (state.label or "Guide build") .. string.format(", level %d (you: %d)", analysis.guideLevel or 0, analysis.myLevel or 0))
		local bw = theme.width(fontSize.body, "UI", "Paste another guide") + 28
		button(buttons, PAD + inner - bw, top + 4, "Paste another guide", false, state.onPaste)
		if state.message then
			theme.text(PAD + inner - bw - 16, top + 14, fontSize.body, "UI", state.messageIsError and colors.bad or colors.muted, state.message, "RIGHT_X")
		end
		local cy = top + 74
		local cardW = (inner - 32) / 3
		SetDrawLayer(nil, 1)
		summaryCard(PAD, cy, cardW, "Damage per second", analysis.mine.damage, analysis.theirs.damage, theme.number)
		summaryCard(PAD + cardW + 16, cy, cardW, "Damage you can absorb", analysis.mine.defense, analysis.theirs.defense, theme.number)
		theme.box(PAD + (cardW + 16) * 2, cy, cardW, 128, colors.panel, colors.line, theme.radius.card)
		SetDrawLayer(nil, 2)
		local rx = PAD + (cardW + 16) * 2
		theme.text(rx + 20, cy + 18, fontSize.body, "UI", colors.muted, "Resistances")
		theme.text(rx + 20, cy + 42, fontSize.stat, "UI BOLD", colors.text, analysis.resists.mine and "Capped" or "Not capped")
		local resists = analysis.resists
		theme.text(rx + 20, cy + 82, fontSize.body, "UI", resists.myChaos < resists.theirChaos and colors.bad or colors.muted,
			string.format("Chaos: yours %s, the guide's %s", chaosText(resists.myChaos), chaosText(resists.theirChaos)))
		local same = analysis.resists.mine == analysis.resists.theirs
		theme.text(rx + 20, cy + 104, fontSize.body, "UI BOLD", analysis.resists.mine and colors.good or colors.bad, analysis.resists.mine and (same and "same as the guide" or "better than the guide") or "fix these first")
		cy = cy + 152

		local noDamage = analysis.mine.damage <= 0 and analysis.theirs.damage <= 0
		local focus = state.focus or (noDamage and "defense" or "damage")
		cy = drawSectionTabs(state, buttons, PAD, cy, inner - 216)
		local tx = PAD + inner - 200
		theme.box(tx, cy, 200, 38, colors.panel, colors.line, theme.radius.card)
		for index, option in ipairs({ { "damage", "Damage" }, { "defense", "Defense" } }) do
			local ox = tx + 4 + (index - 1) * 96
			if focus == option[1] then
				theme.rect(ox, cy + 4, 96, 30, colors.raised, 7)
			end
			theme.text(ox + 48, cy + 11, fontSize.body, focus == option[1] and "UI BOLD" or "UI", focus == option[1] and colors.text or colors.muted, option[2], "CENTER_X")
			table.insert(buttons, { x = ox, y = cy + 4, w = 96, h = 30, onClick = function() state.focus = option[1] end })
		end
		cy = cy + 48
		local section = state.section or "gaps"
		local ctx = {
			buttons = buttons, focus = focus, fit = ui.fit, onAction = state.onAction,
			buttonWidth = function(label) return theme.width(fontSize.body, "UI BOLD", label) + 28 end,
			button = function(x, y, label, primary, onClick) return button(buttons, x, y, label, primary, onClick) end,
		}
		SetDrawLayer(nil, 2)
		if section == "items" then
			cy = compare.drawItems(ctx, analysis.itemRows, PAD, cy, inner)
		elseif section == "tree" then
			cy = compare.drawTree(ctx, analysis.tree, PAD, cy, inner)
		elseif section == "skills" then
			cy = compare.drawSkills(ctx, analysis.skillGroups, analysis.skillExtra, PAD, cy, inner)
		elseif section == "settings" then
			cy = compare.drawSettings(ctx, analysis.settings, analysis.assumptionRow, PAD, cy, inner)
		else
			theme.text(PAD, cy, fontSize.body, "UI", colors.muted, "Each line was measured by changing only that one thing on your build. Biggest first.")
			cy = cy + 30

			local rows = guide.sortedRows(analysis, focus)
			if #rows == 0 then
				theme.text(PAD, cy, fontSize.body, "UI", colors.muted, "No measurable differences: your build matches the guide.")
				cy = cy + 30
			end
			local tagW, impactW, actionW = 120, 190, 180
			local textW = inner - tagW - impactW - actionW - 80
			local largest = 0.0001
			for _, row in ipairs(rows) do
				if row.gain then
					largest = math.max(largest, row.gain[focus])
				end
			end
			for _, row in ipairs(rows) do
				local detail = theme.wrap(fontSize.body, "UI", row.detail or "", textW)
				local rowH = math.max(70, 40 + #detail * 20)
				SetDrawLayer(nil, 1)
				theme.box(PAD, cy, inner, rowH, colors.panel, colors.line, theme.radius.card)
				SetDrawLayer(nil, 2)
				local style = CATEGORY_STYLE[row.category] or CATEGORY_STYLE.Skills
				local tagLabelW = theme.width(fontSize.body, "UI BOLD", row.category) + 20
				theme.rect(PAD + 18, cy + 18, tagLabelW, 26, style.fill, 6)
				theme.text(PAD + 28, cy + 23, fontSize.body, "UI BOLD", style.text, row.category)
				local textX = PAD + 18 + tagW + 16
				theme.text(textX, cy + 14, fontSize.heading, "UI BOLD", colors.text, row.title)
				local dy = cy + 38
				for _, line in ipairs(detail) do
					theme.text(textX, dy, fontSize.body, "UI", colors.muted, line)
					dy = dy + 20
				end
				local impactX = textX + textW + 20
				if row.gain then
					local value = row.gain[focus]
					local label
					if value < 0.005 then
						label = "no " .. focus .. " change"
					elseif row.gain.ofGuide and row.gain.ofGuide[focus] then
						label = string.format("adds %d%% of the guide's %s", math.floor(value * 100 + 0.5), focus)
					else
						label = percentText(value) .. " " .. focus
					end
					theme.text(impactX, cy + 16, fontSize.heading, "UI BOLD", value >= 0.005 and colors.text or colors.faint, label)
					theme.rect(impactX, cy + 42, impactW, 6, colors.track, 3)
					if value > 0 then
						theme.rect(impactX, cy + 42, math.max(6, impactW * math.min(1, value / largest)), 6, colors.accent, 3)
					end
				else
					theme.text(impactX, cy + 16, fontSize.body, "UI", colors.faint, "not measured")
				end
				if row.actionLabel then
					local aw, ah = ui.buttonWidth(row.actionLabel), theme.metrics.button
					local ax, ay = PAD + inner - aw - 18, cy + (rowH - ah) / 2
					ui.drawButton(ax, ay, aw, ah, row.actionLabel, { primary = row.action == "copyAssumptions" })
					table.insert(buttons, { x = ax, y = ay, w = aw, h = ah, onClick = function() state.onAction(row) end })
				end
				if row.item then
					-- Hover only: shows PoB's tooltip of the guide's item, compared with yours.
					table.insert(buttons, { x = PAD, y = cy, w = inner, h = rowH, tooltipItem = row.item, slotName = row.slotName })
				end
				cy = cy + rowH + 10
			end
		end
		bottom = cy + (scroll or 0)
	end
	SetDrawLayer(nil, 0)
	SetViewport()
	for _, b in ipairs(buttons) do
		b.x, b.y = b.x + viewport.x, b.y + viewport.y
	end
	return buttons, bottom + PAD
end

return guide
