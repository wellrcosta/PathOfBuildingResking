-- Entry point of the reskin layer: runs after PoB's Main has initialised, and extends PoB's
-- build screen without editing upstream files. Everything here hooks the shared structure of
-- PoE1's and PoE2's Modules/Build.lua; when upstream renames something, fix it here.

local theme = require("reskin.theme")
local fontSize = theme.fontSize
local maxroll = require("reskin.maxroll")
local treeinfo = require("reskin.treeinfo")
require("reskin.style").apply()
require("reskin.controls").apply()

-- The build list and other full screens paint a dimmed passive tree texture as background;
-- use the reskin's flat ground color instead, like the rest of the app.
function main:DrawBackground(viewPort)
	SetDrawLayer(nil, -100)
	theme.rect(viewPort.x, viewPort.y, viewPort.width, viewPort.height, theme.colors.ground)
	SetDrawLayer(nil, 0)
end
local release = require("reskin.release")
release.install()
release.check(GetHostVersion and GetHostVersion())
local trial = require("reskin.trial")
local originalMainFrame = main.OnFrame
function main:OnFrame(...)
	local shell = require("reskin.shell")
	shell.beginFrame()
	release.frame()
	-- A trial's Keep/Undo bar sits over the top of the tab area, on every tab.
	trial.input(self.inputEvents)
	originalMainFrame(self, ...)
	if self.mode == "BUILD" then
		local area = shell.viewport()
		trial.draw(area.x + 16, area.y + 8, area.width - 32)
	end
end

local overview = require("reskin.overview")
local trade = require("reskin.trade")
local guide = require("reskin.guide")
local tradeHelpers = require("Classes.TradeHelpers")

local buildMode = main.modes.BUILD
local assumptions = require("reskin.assumptions")
require("reskin.sidebar").apply(buildMode)
require("reskin.poe2").patchWarnings(buildMode)
require("reskin.buildlist").apply()

local shell = require("reskin.shell")
local popover = require("reskin.popover")
local stats = require("reskin.stats")
local finder = require("reskin.finder")
local itemsView = require("reskin.items")
local skillsView = require("reskin.skills")
local assumptionsView = require("reskin.assumptions_tab")
local framed = require("reskin.framed")
local mainskill = require("reskin.mainskill")
local minions = require("reskin.minions")
local loadouts = require("reskin.loadouts")
require("reskin.spectre_library").apply(buildMode)
local sharing = require("reskin.sharing")
local focus = require("reskin.focus")
local notes = require("reskin.notes")
shell.installChromeFilter()
shell.attachAppControls()
local SCROLL_STEP = 60

-- What the build loses without each equipped item. Recalculated after each build change, a
-- few slots per frame so the first look at the overview doesn't stall on one long frame.
-- Gear worth is measured while a frame has time left: several slots per frame on light
-- builds, one on heavy ones (a single PoB calculation can take 40+ ms).
local GEAR_MEASURE_BUDGET_MS = 12
local gearImpactCache = { }
local function gearImpact(build, slotNames)
	local cache = gearImpactCache
	-- The calculator is fetched every frame: any CalcsTab:BuildOutput (the overview's own
	-- "without buffs" measure included) replaces it and invalidates the previous one.
	local calcFunc, baseOutput = build.calcsTab:GetMiscCalculator()
	if cache.build ~= build or cache.revision ~= build.outputRevision then
		cache = {
			build = build,
			revision = build.outputRevision,
			value = { },
			tried = { },
		}
		gearImpactCache = cache
	end
	-- Slots are measured on demand (the overview and the items tab ask for different lists).
	local started = GetTime()
	for _, slotName in ipairs(slotNames) do
		if GetTime() - started >= GEAR_MEASURE_BUDGET_MS then
			break
		end
		if not cache.tried[slotName] then
			cache.tried[slotName] = true
			local ok, output = pcall(calcFunc, { repSlotName = slotName })
			if ok and output then
				-- Compared with the base of this same calculator: one kept from an earlier frame can
				-- belong to another calculation (the overview's "without buffs" pass).
				cache.value[slotName] = {
					damage = theme.loss(minions.totalDamage(baseOutput), minions.totalDamage(output)),
					defense = theme.loss(baseOutput.TotalEHP, output.TotalEHP),
				}
			end
		end
	end
	return cache.value
end

local function gear(build)
	local list = { }
	local itemsTab = build.itemsTab
	for _, slot in ipairs(itemsTab and itemsTab.orderedSlots or { }) do
		local item = slot.selItemId and itemsTab.items[slot.selItemId]
		-- Tree jewel sockets and weapon swap are left out: this is what the character wears.
		if item and not slot.nodeId and not slot.slotName:find("Swap") then
			table.insert(list, {
				slotName = slot.slotName,
				label = slot.label or slot.slotName,
				name = item.title or item.name or "",
				color = tradeHelpers.getRarityColor(item),
			})
		end
	end
	local slotNames = { }
	for _, piece in ipairs(list) do
		table.insert(slotNames, piece.slotName)
	end
	local impact = gearImpact(build, slotNames)
	local weakest = itemsView.weakestSlot(impact, slotNames)
	for _, piece in ipairs(list) do
		piece.impact = impact[piece.slotName]
		piece.weakest = piece.slotName == weakest
	end
	return list
end

-- Damage with every buff and condition checkbox unticked, recalculated once per build change.
local withoutBuffsCache = { }
local function damageWithoutBuffs(build)
	if withoutBuffsCache.build == build and withoutBuffsCache.revision == build.outputRevision then
		return withoutBuffsCache.value
	end
	local changes = assumptions.allOff(build)
	local value
	if next(changes) then
		value = assumptions.withInputs(build, changes, function(output)
			-- As the overview's headline: the minion's damage for minion skills, every counted
			-- skill together when the main skill deals none.
			local main = minions.mainSkillDamage(output)
			return main > 0 and main or output.FullDPS
		end)
	end
	withoutBuffsCache = { build = build, revision = build.outputRevision, value = value }
	return value
end

-- Armour and jewellery slots with nothing equipped (weapons and flasks are often empty on purpose).
local GEAR_SLOTS = { "Helmet", "Body Armour", "Gloves", "Boots", "Amulet", "Ring 1", "Ring 2", "Belt" }
local function emptySlots(build)
	local empty = { }
	for _, slotName in ipairs(GEAR_SLOTS) do
		local slot = build.itemsTab.slots[slotName]
		if slot and not (slot.selItemId and build.itemsTab.items[slot.selItemId]) then
			table.insert(empty, slot.label or slotName)
		end
	end
	return empty
end

-- PoE2 keeps skill flags per stat set, PoE1 on the skill.
-- The overview's Minions card: one row per minion group, then notes on limits.
local function minionValue(build, entry)
	if not entry.measured then
		return nil
	end
	if entry.counted or entry.index == build.mainSocketGroup then
		return theme.number(entry.dps * entry.count) .. " DPS", theme.colors.text
	end
	if not entry.worth then
		return nil
	end
	local damage, defense = entry.worth.damage, entry.worth.defense
	if math.max(damage, defense) < 0.005 then
		return "support: no effect PoB knows", theme.colors.faint
	end
	local isDamage = damage >= defense
	return string.format("support: -%d%% %s without it", math.floor((isDamage and damage or defense) * 100 + 0.5), isDamage and "dmg" or "def"), theme.colors.muted
end

local function limitNotes(build)
	local notes = { }
	for _, kind in ipairs(minions.limits(build)) do
		if kind.used > kind.limit then
			table.insert(notes, { color = theme.colors.warn, text = string.format(
				"%d %s counted, but you can have %d (gear, passives and ascendancy included). PoB adds all %d, so the totals are too high.",
				kind.used, kind.name, kind.limit, kind.used) })
		elseif kind.used < kind.limit then
			table.insert(notes, { text = string.format("Counting %d of the %d %s you can have. Set each group's count to how many you raise.", kind.used, kind.limit, kind.name) })
		end
	end
	return notes
end

-- "Wretched Defiler x2, Perfect Forest Tiger": a group's minions, repeats counted.
local function groupMinionNames(group)
	local names, counts = { }, { }
	for _, entry in ipairs(group) do
		local name = entry.minionName or (entry.library and "no " .. entry.library .. " chosen") or entry.skillName
		if not counts[name] then
			table.insert(names, name)
		end
		counts[name] = (counts[name] or 0) + entry.spectres
	end
	for index, name in ipairs(names) do
		names[index] = counts[name] > 1 and string.format("%s x%d", name, counts[name]) or name
	end
	return table.concat(names, ", ")
end

-- One row per group: a support group with six spectre gems is one thing to the build.
local function minionRow(build, group)
	local first = group[1]
	local row = { skill = first.skillName, index = first.index, count = first.count }
	for _, entry in ipairs(group) do
		row.warn = row.warn or (entry.limit and entry.used > entry.limit) or not entry.minionName
	end
	if #group == 1 then
		row.name = first.minionName or (first.library and "No " .. first.library .. " chosen") or first.skillName
		row.countText = first.hits > 1 and string.format("x%d, %d hits each", first.spectres, first.hits) or (first.count > 1 and "x" .. first.count) or nil
		row.value, row.valueColor = minionValue(build, first)
		return row
	end
	row.name = groupMinionNames(group)
	if minions.isCounted(build, first) then
		local total = minions.groupDamage(group)
		row.value, row.valueColor = total and theme.number(total) .. " DPS", theme.colors.text
	else
		row.value, row.valueColor = minionValue(build, first)
	end
	return row
end

-- Support groups whose minions attack too: PoB leaves their damage out of the total.
local function uncountedDamageNotes(build)
	local notes = { }
	local base = minions.baseDamage(build)
	for _, group in ipairs(minions.groups(build)) do
		local damage = not minions.isCounted(build, group[1]) and minions.groupDamage(group)
		if damage and base > 0 and damage >= base * 0.01 then
			table.insert(notes, { text = string.format(
				"%s also deal %s DPS together (+%d%%), not counted in your total. Count it in the group's Minion card on the Skills tab.",
				groupMinionNames(group), theme.number(damage), math.floor(damage / base * 100 + 0.5)) })
		end
	end
	return notes
end

local function minionCard(build)
	local groups = minions.groups(build)
	if #groups == 0 then
		return { rows = { } }
	end
	local rows = { }
	for _, group in ipairs(groups) do
		table.insert(rows, minionRow(build, group))
	end
	local notes = limitNotes(build)
	for _, note in ipairs(uncountedDamageNotes(build)) do
		table.insert(notes, note)
	end
	if not require("reskin.poe2").active() then
		table.insert(notes, { text = "Mercenaries: PoB doesn't calculate them, so their damage is in none of these numbers." })
	end
	return { rows = rows, notes = notes }
end

-- Which loadout the numbers come from, or the sets of each part when they are mixed. Nil
-- for builds with one set of everything.
local function loadoutInfo(build)
	local parts, step = loadouts.activeParts(build)
	local choices = 0
	for _, part in ipairs(parts) do
		choices = choices + (part.choice and 1 or 0)
	end
	if choices == 0 then
		return nil
	end
	return { name = step and step.name, parts = parts, mixed = step == nil }
end

local function isAttack(skill)
	local statSet = skill.activeEffect and skill.activeEffect.statSet
	local flags = statSet and statSet.skillFlags or skill.skillFlags or { }
	return flags.attack or false
end

local function buildInfo(build, output)
	local info = {
		assumptions = assumptions.labels(build),
		gear = gear(build),
		withoutBuffs = damageWithoutBuffs(build),
		warnings = build.controls.warnings and build.controls.warnings.lines or { },
		emptySlots = emptySlots(build),
	}
	local env = build.calcsTab.mainEnv
	local skill = env and env.player and env.player.mainSkill
	if skill then
		info.skillName = skill.activeEffect and skill.activeEffect.grantedEffect and skill.activeEffect.grantedEffect.name
		info.isAttack = isAttack(skill)
	end
	-- A minion skill's damage is the minion's own skill: attacks or spells.
	local minionSkill = env and env.minion and env.minion.mainSkill
	info.minionIsAttack = minionSkill and isAttack(minionSkill) or false
	local mainMinion = minions.mainEntry(build)
	if mainMinion then
		info.minionCount, info.minionName = mainMinion.count, mainMinion.minionName
		info.minionSpectres, info.minionHits = mainMinion.spectres, mainMinion.hits
	end
	info.minions = minionCard(build)
	info.loadout = loadoutInfo(build)
	info.damageHints = { }
	local unchosen = minions.unchosen(build)
	if unchosen then
		table.insert(info.damageHints, {
			text = string.format("%s has no %s chosen, so its damage shows as 0. Character imports don't say which ones you raise: add yours to the build's list.",
				unchosen.skillName, unchosen.library),
			label = "Choose " .. unchosen.library,
			onClick = function() minions.openLibrary(build, unchosen) end,
		})
	end
	local supportMain, better = minions.betterMain(build, minions.mainSkillDamage(output))
	if better then
		local reason = supportMain
			and string.format("Your main skill is %s, a support group that isn't counted in your damage: the number above is only its own.", supportMain.minionName or supportMain.skillName)
			or string.format("Your main skill, %s, deals no damage, so the numbers above are every counted skill together.", info.skillName or "the selected one")
		table.insert(info.damageHints, {
			text = string.format("%s Your damage comes from %s.", reason, better.minionName or better.skillName),
			label = "Use " .. (better.minionName or better.skillName),
			onClick = function()
				build.mainSocketGroup = better.index
				build.modFlag = true
				build.buildFlag = true
			end,
		})
	end
	local ok, flag = pcall(function() return env.modDB:Flag(nil, "ChaosInoculation") end)
	info.chaosInoculation = (ok and flag) or ((output.Life or 0) <= 1 and output.ChaosMaximumHitTaken == math.huge)
	-- Who reserves each pool (named in the "you reserve more than you have" warning).
	info.reservers = { }
	-- Reservation breakdowns are built by the Calcs pass (calcsEnv), not the main one.
	local calcsEnv = build.calcsTab.calcsEnv
	for _, pool in ipairs({ "Life", "Mana", "Spirit" }) do
		local breakdown = calcsEnv and calcsEnv.player.breakdown and calcsEnv.player.breakdown[pool .. "Reserved"]
		local names = { }
		for _, reservation in ipairs(breakdown and breakdown.reservations or { }) do
			local total = tonumber(reservation.total)
			table.insert(names, reservation.skillName .. (total and (" " .. theme.number(total)) or ""))
		end
		info.reservers[pool] = names
	end
	return info
end

local function tabViewport()
	return shell.viewport()
end

local function hit(button, x, y)
	return x >= button.x and x < button.x + button.w and y >= button.y and y < button.y + button.h
end

local buttons = { }
local dialog, dialogButtons = nil, { }
local lastError
local scroll, contentHeight = 0, 0

local function reportError(context, err)
	if err ~= lastError then
		ConPrintf("%s failed: %s", context, tostring(err))
		lastError = err
	end
end

-- The trade search for a slot: for its equipped item, or for another one (a guide's).
local function openTrade(build, slotName, otherItem)
	local slot = build.itemsTab.slots[slotName]
	local item = otherItem or (slot and build.itemsTab.items[slot.selItemId])
	if not item then
		return
	end
	local ok, state = pcall(trade.open, build, slotName, item)
	if ok then
		dialog = state
	else
		reportError("Trade search", state)
	end
end

-- While the trade dialog is open it takes every input event (it is modal).
local function handleDialogInput(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "ESCAPE" then
			dialog = nil
		elseif event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			for _, button in ipairs(dialogButtons) do
				if hit(button, cursorX, cursorY) then
					button.onClick()
					break
				end
			end
		end
	end
	for id in pairs(inputEvents) do
		inputEvents[id] = nil
	end
	if dialog and dialog.closed then
		dialog = nil
	end
end

local function handleInput(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	local viewport = tabViewport()
	local overTab = cursorX >= viewport.x and cursorY >= viewport.y
	for id, event in ipairs(inputEvents) do
		if overTab and event.type == "KeyDown" and (event.key == "WHEELUP" or event.key == "WHEELDOWN") then
			local step = event.key == "WHEELUP" and -SCROLL_STEP or SCROLL_STEP
			scroll = math.max(0, math.min(scroll + step, contentHeight - viewport.height))
			inputEvents[id] = nil
		elseif event.type == "KeyDown" and (event.key == "LEFTBUTTON" or event.key == "RIGHTBUTTON") then
			local field = event.key == "LEFTBUTTON" and "onClick" or "onRightClick"
			for _, button in ipairs(buttons) do
				if button[field] and hit(button, cursorX, cursorY) then
					button[field]()
					inputEvents[id] = nil
					break
				end
			end
		end
	end
end

-- Guide comparison state for the open build.
local guideState

local function newGuideState(build)
	local state = { }
	local function setEntry(entry, label)
		state.entry, state.label, state.analysis = entry, label, nil
		state.message, state.messageIsError = nil, nil
	end
	state.onPaste = function()
		state.message, state.messageIsError = "Loading the guide...", false
		guide.fetch(Paste(), function(xmlText, err)
			if not xmlText then
				state.message, state.messageIsError = err, true
				return
			end
			local ok, entry = pcall(guide.load, xmlText, "Guide")
			if ok and entry then
				setEntry(entry, entry.buildName ~= "" and entry.buildName or nil)
			else
				state.message, state.messageIsError = "The guide build could not be loaded.", true
				reportError("Guide", entry)
			end
		end)
	end
	local compareTab = build.compareTab
	if compareTab and compareTab.compareEntries and #compareTab.compareEntries > 0 then
		state.onUseCompareTab = function()
			local entry = compareTab.compareEntries[compareTab.activeCompareIndex] or compareTab.compareEntries[1]
			setEntry(entry, entry.label)
		end
	end
	state.recent = guide.recentBuilds(6, build.dbFileName)
	state.onPickRecent = function(saved)
		local xmlText = guide.loadFile(saved.path)
		local ok, entry = pcall(guide.load, xmlText, saved.name)
		if xmlText and ok and entry then
			setEntry(entry, saved.name)
		else
			state.message, state.messageIsError = "Could not open " .. saved.name .. ".", true
			reportError("Guide", entry)
		end
	end
	state.onAction = function(row)
		if row.action == "copyAssumptions" then
			guide.copyAssumptions(build, row)
			state.analysis = nil
		elseif row.action == "applySkillChange" then
			require("reskin.guide_compare").applyForGood(build, row.change)
			state.analysis = nil
		elseif row.action == "tradeGuideItem" then
			openTrade(build, row.slotName, row.item)
		elseif row.action == "equipGuideItem" then
			guide.equipItem(build, row.slotName, row.item)
			state.analysis = nil
		elseif row.action == "showNodes" then
			focus.setTreeMarks({ missing = row.nodes or { }, extra = row.extraNodes or { } })
			-- Centred on the missing notable worth the most (or any missing point).
			local first = row.missing and row.missing[1] and row.missing[1].node or (row.nodes or { })[1]
			if first and first.x then
				build.treeTab.jumpToNode = true
				build.treeTab.jumpToX, build.treeTab.jumpToY = first.x, first.y
			end
			build.viewMode = "TREE"
		elseif row.action == "useMainSkill" then
			build.mainSocketGroup = row.socketGroup
			build.modFlag = true
			build.buildFlag = true
			state.analysis = nil
		else
			build.viewMode = row.action
		end
	end
	return state
end

-- Analysis runs after PoB's frame (fresh output), again whenever the build is recalculated.
local function refreshGuide(build)
	if not guideState.entry then
		return
	end
	if guideState.analysis and guideState.revision == build.outputRevision then
		return
	end
	local ok, analysis = pcall(guide.analyze, build, guideState.entry)
	if ok then
		guideState.analysis, guideState.revision = analysis, build.outputRevision
	else
		guideState.entry = nil
		guideState.message, guideState.messageIsError = "Could not compare with this guide.", true
		reportError("Guide", analysis)
	end
end

local VIEWS = { OVERVIEW = true, GUIDE = true }

-- PoB reuses one build object for every build it opens and restarts outputRevision at 1, so
-- caches keyed by the revision could serve the previous build's values. Each open starts
-- from its own base instead; PoB only compares revisions for equality.
-- PoB sizes the tree's search field (300 px) for a full-width tree; beside the highlights
-- panel and the sidebar it can push "Find Timeless Jewel" off the tree. Narrow it instead.
local function fitTreeSearch(treeTab)
	local search = treeTab and treeTab.controls.treeSearch
	if not search then
		return
	end
	local timeless = treeTab.controls.findTimelessJewel
	local room = shell.treeViewport().width - 10 - (timeless and timeless.width + 8 or 0)
	search.width = math.max(160, math.min(300, room))
end

local REVISION_STEP = 1000000
local revisionBase = 0

local originalInit = buildMode.Init
function buildMode:Init(...)
	originalInit(self, ...)
	shell.rememberOpened(self.calcsTab.mainOutput)
	revisionBase = revisionBase + REVISION_STEP
	self.outputRevision = self.outputRevision + revisionBase
	self.viewMode = "OVERVIEW"
	-- Main switches an imported build to the tree after Init; the first frame undoes that.
	self.reskinOpenOverview = true
	dialog = nil
	scroll = 0
	shell.setup(self)
	stats.setup(self)
	focus.setupTree(self)
	itemsView.setup(self, { findOnTrade = function(slotName) openTrade(self, slotName) end }, shell.viewport)
	skillsView.setup(self, shell.viewport)
	assumptionsView.setup(self, shell.viewport)
	framed.setup(self, shell.viewport)
	sharing.setup(self, shell.viewport)
	require("reskin.poe2").apply(self)
	guideState = newGuideState(self)
end

local summaryCopiedAt
local SUMMARY_FEEDBACK_MS = 2000

local function drawOverview(build, output)
	-- One minion measurement per frame; none while a rebuild is pending.
	if not build.buildFlag then
		minions.measureNext(build)
	end
	local info = buildInfo(build, output)
	local spec = build.spec or { }
	info.className = spec.curAscendClassName ~= "None" and spec.curAscendClassName or spec.curClassName
	info.level = build.characterLevel
	local model = overview.model(output, info)
	if not model.damage.finite then
		mainskill.measureNext(build)
		model.damage.alternatives, model.damage.alternativesDone = mainskill.alternatives(build)
	end
	local actions = {
		setMainSkill = function(index)
			build.mainSocketGroup = index
			build.modFlag = true
			build.buildFlag = true
		end,
		openAssumptions = function() build.viewMode = "CONFIG" end,
		openLoadouts = function() loadouts.open() end,
		openSkillGroup = function(index)
			build.viewMode = "SKILLS"
			skillsView.open(build, build.skillsTab.socketGroupList[index])
		end,
		findOnTrade = function(slotName) openTrade(build, slotName) end,
		copySummary = function()
			Copy(overview.summaryText(model, info))
			summaryCopiedAt = GetTime()
		end,
		summaryCopied = summaryCopiedAt and GetTime() - summaryCopiedAt < SUMMARY_FEEDBACK_MS,
	}
	return overview.draw(model, tabViewport(), scroll, actions)
end

local function drawGuide(build)
	refreshGuide(build)
	-- Skill changes are measured only while their section is open: one calculation per frame.
	if guideState.analysis and guideState.section == "skills" then
		local ok, err = pcall(require("reskin.guide_compare").measureNext, build, guideState.analysis.skillGroups, guideState.analysis.gainOver)
		if not ok then
			reportError("Guide", err)
		end
	end
	if build.compareTab and #(build.compareTab.compareEntries or { }) > 0 and not guideState.onUseCompareTab then
		guideState = newGuideState(build)
	end
	return guide.draw(guideState, tabViewport(), scroll)
end

-- Items tab: a "find on trade" button right of each equipped slot.
local itemButtons = { }

local function drawSearchIcon(x, y, size, hover)
	theme.box(x, y, size, size, hover and theme.colors.raised or theme.colors.tile, hover and theme.colors.controlHover or theme.colors.control, 4)
	local cx, cy, r = x + size * 0.44, y + size * 0.44, size * 0.22
	theme.fill(hover and theme.colors.strong or theme.colors.muted)
	for step = 0, 11 do
		local a1, a2 = step / 12 * math.pi * 2, (step + 1) / 12 * math.pi * 2
		local ix1, iy1 = cx + math.cos(a1) * (r - 1.2), cy + math.sin(a1) * (r - 1.2)
		local ox1, oy1 = cx + math.cos(a1) * (r + 0.6), cy + math.sin(a1) * (r + 0.6)
		local ix2, iy2 = cx + math.cos(a2) * (r - 1.2), cy + math.sin(a2) * (r - 1.2)
		local ox2, oy2 = cx + math.cos(a2) * (r + 0.6), cy + math.sin(a2) * (r + 0.6)
		DrawImageQuad(nil, ix1, iy1, ox1, oy1, ox2, oy2, ix2, iy2)
	end
	local hx, hy = cx + r * 0.7, cy + r * 0.7
	DrawImageQuad(nil, hx - 0.9, hy + 0.9, hx + 0.9, hy - 0.9, x + size * 0.8 + 0.9, y + size * 0.8 - 0.9, x + size * 0.8 - 0.9, y + size * 0.8 + 0.9)
end

local function drawItemsTabButtons(build)
	itemButtons = { }
	local cursorX, cursorY = GetCursorPos()
	SetDrawLayer(1, 0)
	for _, slot in ipairs(build.itemsTab.orderedSlots or { }) do
		local item = slot.selItemId and build.itemsTab.items[slot.selItemId]
		if item and slot:IsShown() then
			local x, y = slot:GetPos()
			local w, h = slot:GetSize()
			-- Fits the gap PoB leaves between the slot column and the item lists.
			local size = math.min(h, 16)
			local button = { x = x + w + 2, y = y + (h - size) / 2, w = size, h = size, onClick = function() openTrade(build, slot.slotName) end }
			local hover = hit(button, cursorX, cursorY)
			drawSearchIcon(button.x, button.y, size, hover)
			if hover then
				SetDrawLayer(1, 5)
				local tip = "Find a similar item on trade"
				local tipW = theme.width(fontSize.body, "UI", tip) + 20
				theme.box(button.x + size + 6, button.y - 4, tipW, 26, theme.colors.chrome, theme.colors.controlHover, 6)
				theme.text(button.x + size + 16, button.y + 1, fontSize.body, "UI", theme.colors.text, tip)
				SetDrawLayer(1, 0)
			end
			table.insert(itemButtons, button)
		end
	end
	SetDrawLayer(0, 0)
end

local function handleItemsInput(inputEvents)
	local cursorX, cursorY = GetCursorPos()
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			for _, button in ipairs(itemButtons) do
				if hit(button, cursorX, cursorY) then
					button.onClick()
					inputEvents[id] = nil
					break
				end
			end
		end
	end
end

-- Numbers on the view that explain where they come from on hover (reskin.popover); only the
-- ones scrolled into sight.
local function registerSourceAreas(list)
	local viewport = tabViewport()
	for _, button in ipairs(list) do
		if button.sourceKey and button.y >= viewport.y and button.y + button.h <= viewport.y + viewport.height then
			popover.area(button.sourceKey, button.x, button.y, button.w, button.h)
		end
	end
end

local function drawView(build, view)
	local output = build.calcsTab.mainOutput
	if not output then
		return
	end
	local ok, result = pcall(function()
		if view == "GUIDE" then
			return { drawGuide(build) }
		end
		return { drawOverview(build, output) }
	end)
	if ok then
		buttons, contentHeight = result[1], result[2]
		lastError = nil
		registerSourceAreas(buttons)
	else
		buttons = { }
		SetViewport()
		reportError(view == "GUIDE" and "Guide" or "Overview", result)
	end
end

-- PoB's own item tooltip (mods, comparison with what you wear) for the item row under the
-- cursor: an overview gear row (your item) or a guide item row (the guide's item).
local gearTooltip
local function drawGearTooltip(build)
	local cursorX, cursorY = GetCursorPos()
	for _, button in ipairs(buttons) do
		if button.slotName and hit(button, cursorX, cursorY) then
			local slot = build.itemsTab.slots[button.slotName]
			local item = button.tooltipItem or (slot and build.itemsTab.items[slot.selItemId])
			if item then
				gearTooltip = gearTooltip or theme.newControl("Tooltip")
				if gearTooltip:CheckForUpdate(item, build.outputRevision, IsKeyDown("SHIFT")) then
					build.itemsTab:AddItemTooltip(gearTooltip, item, slot)
				end
				-- Above PoB's top bar, which a tall tooltip can reach.
				SetDrawLayer(5, 100)
				-- Guide rows span the whole tab: anchor at their right edge so PoB opens the
				-- (often two-column) tooltip to the left, where there is room for it.
				local anchorX = button.tooltipItem and button.x + button.w - 1 or button.x
				local anchorW = button.tooltipItem and 1 or button.w
				gearTooltip:Draw(anchorX, button.y, anchorW, button.h, main.viewPort)
				SetDrawLayer(0, 0)
			end
			return
		end
	end
end

-- Ctrl+F opens the global finder on every screen (it takes over PoB's per-tab Ctrl+F; their
-- search fields stay).
local function ctrlF(inputEvents)
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "f" and IsKeyDown("CTRL") then
			inputEvents[id] = nil
			return true
		end
	end
	return false
end

local lastView
local originalOnFrame = buildMode.OnFrame
function buildMode:OnFrame(inputEvents)
	if self.reskinOpenOverview then
		self.reskinOpenOverview = nil
		-- The build list's "Import a build" opens a new build on Import / Export.
		self.viewMode = main.reskinNextView or "OVERVIEW"
		main.reskinNextView = nil
	end
	popover.beginFrame()
	if not dialog and not finder.isOpen() and ctrlF(inputEvents) then
		finder.open(self)
	end
	if dialog then
		handleDialogInput(inputEvents)
	elseif finder.isOpen() then
		finder.input(inputEvents)
	else
		popover.input(self, inputEvents)
		shell.input(inputEvents)
		if VIEWS[self.viewMode] then
			handleInput(inputEvents)
		elseif self.viewMode == "CALCS" then
			stats.input(self, inputEvents, tabViewport())
		elseif self.viewMode == "SKILLS" then
			skillsView.input(self, inputEvents)
		elseif self.viewMode == "IMPORT" then
			sharing.input(self, inputEvents)
		elseif self.viewMode == "NOTES" then
			notes.input(inputEvents)
		elseif self.viewMode == "ITEMS" then
			itemsView.input(self, inputEvents)
			if itemsView.isClassic() then
				handleItemsInput(inputEvents)
			end
		end
	end
	if self.viewMode == "TREE" then
		treeinfo.input(inputEvents)
		focus.treeInput(inputEvents)
		fitTreeSearch(self.treeTab)
	end
	originalOnFrame(self, inputEvents)
	maxroll.afterOpen(self)
	shell.draw(self)
	if self.viewMode == "TREE" then
		local viewport = tabViewport()
		SetDrawLayer(1, 0)
		local ok, err = pcall(treeinfo.draw, self, { x = viewport.x, y = viewport.y, w = shell.TREE_INFO_WIDTH, h = viewport.height }, shell.treeViewport())
		if not ok then
			SetViewport()
			reportError("Tree highlights", err)
		end
		SetDrawLayer(0, 0)
	end
	local view = self.viewMode
	if view ~= lastView then
		scroll, lastView = 0, view
	end
	if framed.handles(view) then
		framed.draw(view, tabViewport())
		if view == "NOTES" then
			local ok, err = pcall(notes.draw, self, framed.contentArea(tabViewport()))
			if not ok then
				SetViewport()
				reportError("Notes", err)
			end
		end
	elseif view == "IMPORT" then
		local ok, err = pcall(sharing.draw, self, tabViewport())
		if not ok then
			SetViewport()
			reportError("Import / Export", err)
		end
	end
	if view == "SKILLS" then
		local ok, err = pcall(skillsView.draw, self, tabViewport())
		if not ok then
			SetViewport()
			reportError("Skills", err)
		end
	end
	if view == "CALCS" then
		local ok, err = pcall(stats.draw, self, tabViewport())
		if not ok then
			SetViewport()
			reportError("Stats", err)
		end
	end
	if VIEWS[view] then
		drawView(self, view)
		if not dialog then
			local ok, err = pcall(drawGearTooltip, self)
			if not ok then
				reportError("Gear tooltip", err)
			end
		end
	elseif view == "ITEMS" then
		local drawn, drawErr = pcall(itemsView.draw, self, tabViewport(), gearImpact)
		if not drawn then
			SetViewport()
			reportError("Items", drawErr)
		end
		if itemsView.isClassic() then
			local ok, err = pcall(drawItemsTabButtons, self)
			if not ok then
				itemButtons = { }
				reportError("Items tab buttons", err)
			end
		else
			itemButtons = { }
		end
	end
	if not dialog then
		local ok, err = pcall(popover.frame, self)
		if not ok then
			reportError("Sources popover", err)
		end
	end
	local found, findErr = pcall(finder.draw)
	if not found then
		finder.close()
		SetViewport()
		reportError("Find", findErr)
	end
	if dialog then
		local drawn, dialogResult = pcall(trade.draw, dialog, main.screenW, main.screenH)
		if drawn then
			dialogButtons = dialogResult
		else
			dialog = nil
			SetViewport()
			reportError("Trade search", dialogResult)
		end
	end
	-- Main draws its app controls and toasts next, on top of the shell's panel.
	SetDrawLayer(5, 0)
end

-- Builds are shared with the official app, which has no reskin tabs.
local originalSave = buildMode.Save
function buildMode:Save(xml)
	local mode = self.viewMode
	if VIEWS[mode] then
		self.viewMode = "TREE"
	end
	originalSave(self, xml)
	self.viewMode = mode
end

-- Dev aid for POB_DEV_SCRIPT checks: the same as clicking an item in the Gear card.
reskin = {
	openTrade = function(slotName) openTrade(buildMode, slotName) end,
	tradeState = function() return dialog end,
	guideState = function() return guideState end,
}
