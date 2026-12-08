-- Ctrl+F anywhere in a build: one field over the build's stats, equipped items and their mods,
-- gems, passives and assumptions (config options), each result with its value. Enter or a
-- click goes there: the stat's breakdown, the item, the gem, the passive centred on the tree,
-- or the option on the Assumptions tab.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local popover = require("reskin.popover")
local stats = require("reskin.stats")
local trade = require("reskin.trade")
local colors = theme.colors
local fontSize = theme.fontSize

local finder = { }

local WIDTH = 680
local TOP = 72
local PAD = 16
local FIELD_HEIGHT = 24
local ROW_HEIGHT = 38
local HEADING_HEIGHT = 26
local PER_KIND = 4

local state -- { build, host, field, query, results, selected, rows }

local function matches(text, query)
	return text and StripEscapes(tostring(text)):lower():find(query, 1, true) ~= nil
end

-- Sources ------------------------------------------------------------------------------------

local function statResults(build, query)
	local results = { }
	for _, row in ipairs(stats.findRows(build, query, PER_KIND)) do
		table.insert(results, {
			label = row.label,
			detail = row.group,
			value = row.value,
			go = function()
				build.viewMode = "CALCS"
				stats.open(row.sectionId, row.rowLabel)
			end,
		})
	end
	return results
end

local function equipped(build)
	local list = { }
	local itemsTab = build.itemsTab
	for _, slot in ipairs(itemsTab and itemsTab.orderedSlots or { }) do
		local item = slot.selItemId and itemsTab.items[slot.selItemId]
		if item and not slot.nodeId and not slot.slotName:find("Swap") then
			table.insert(list, { slot = slot, item = item })
		end
	end
	return list
end

local function itemName(item)
	return item.title or item.name or ""
end

local function goToItem(build, slotName)
	return function()
		popover.go(build, { view = "ITEMS", slotName = slotName })
	end
end

local function itemResults(build, query)
	local items, mods = { }, { }
	for _, piece in ipairs(equipped(build)) do
		local slotLabel = piece.slot.label or piece.slot.slotName
		if #items < PER_KIND and (matches(itemName(piece.item), query) or matches(piece.item.baseName, query)) then
			table.insert(items, {
				label = itemName(piece.item),
				detail = piece.item.baseName,
				value = slotLabel,
				go = goToItem(build, piece.slot.slotName),
			})
		end
		for _, line in ipairs(trade.modLines(piece.item)) do
			if #mods < PER_KIND and matches(line, query) then
				table.insert(mods, {
					label = StripEscapes(line),
					detail = itemName(piece.item),
					value = slotLabel,
					go = goToItem(build, piece.slot.slotName),
				})
			end
		end
	end
	return items, mods
end

local function gemResults(build, query)
	local results = { }
	for _, group in ipairs(build.skillsTab.socketGroupList) do
		for _, gem in ipairs(group.gemList) do
			local name = gem.gemData and gem.gemData.name or gem.nameSpec
			local effect = gem.grantedEffect or (gem.gemData and gem.gemData.grantedEffect)
			if #results < PER_KIND and effect and matches(name, query) then
				table.insert(results, {
					label = name,
					detail = group.displayLabel or group.label,
					value = string.format("level %d", gem.level or 0),
					go = function()
						popover.go(build, { view = "SKILLS", skillId = effect.id })
					end,
				})
			end
		end
	end
	return results
end

local function nodeText(node)
	return table.concat(node.sd or { }, "; ")
end

-- Allocated passives first, then notables and keystones you could take. Small passives that
-- share a name ("Intelligence") are one result.
local function passiveResults(build, query)
	local spec = build.spec
	local class = spec.curAscendClassName
	local allocated, available, seen = { }, { }, { }
	for id, node in pairs(spec.tree.nodes) do
		local isAllocated = spec.allocNodes[id] ~= nil
		local otherAscendancy = node.ascendancyName and node.ascendancyName ~= class
		local big = node.type == "Notable" or node.type == "Keystone"
		local wanted = isAllocated or (big and not otherAscendancy)
		if wanted and node.dn and not seen[node.dn] and (matches(node.dn, query) or matches(nodeText(node), query)) then
			seen[node.dn] = true
			table.insert(isAllocated and allocated or available, {
				label = node.dn,
				detail = StripEscapes(nodeText(node)),
				value = isAllocated and "allocated" or (node.type or ""):lower(),
				valueColor = isAllocated and colors.good or colors.faint,
				go = function()
					popover.go(build, { view = "TREE", node = node })
				end,
			})
		end
	end
	local byName = function(a, b) return a.label < b.label end
	table.sort(allocated, byName)
	table.sort(available, byName)
	local results = { }
	for _, list in ipairs({ allocated, available }) do
		for _, result in ipairs(list) do
			if #results < PER_KIND then
				table.insert(results, result)
			end
		end
	end
	return results
end

local configOptions
local function optionList()
	if configOptions == nil then
		local ok, list = pcall(LoadModule, "Modules/ConfigOptions")
		configOptions = ok and list or false
	end
	return configOptions or { }
end

local function optionValue(configTab, varData)
	local value = configTab.configSets[configTab.activeConfigSetId].input[varData.var]
	if varData.type == "check" then
		return value and "on" or "off"
	elseif varData.type == "list" then
		for _, entry in ipairs(varData.list or { }) do
			if entry.val == value then
				return StripEscapes(entry.label)
			end
		end
	end
	return value ~= nil and tostring(value) or ""
end

-- Options PoB shows for this build right now, ignoring the Assumptions tab's own search and
-- "changed only" filter.
local function optionShown(configTab, control)
	local search = configTab.controls.search
	local savedSearch, savedChanged = search.buf, configTab.reskinChangedOnly
	search.buf, configTab.reskinChangedOnly = "", false
	local ok, shown = pcall(control.GetProperty, control, "shown")
	search.buf, configTab.reskinChangedOnly = savedSearch, savedChanged
	return ok and shown
end

local function optionResults(build, query)
	local configTab = build.configTab
	local results = { }
	for _, varData in ipairs(optionList()) do
		local control = varData.var and configTab.varControls[varData.var]
		if #results < PER_KIND and control and varData.label and matches(varData.label, query) and optionShown(configTab, control) then
			local label = StripEscapes(varData.label):gsub(":$", "")
			table.insert(results, {
				label = label,
				value = optionValue(configTab, varData),
				go = function()
					build.viewMode = "CONFIG"
					configTab.reskinChangedOnly = false
					configTab.controls.search:SetText(label)
					configTab.controls.scrollBar:SetOffset(0)
				end,
			})
		end
	end
	return results
end

-- Results by kind, in this order; a kind with nothing found is left out.
local function search(build, query)
	query = query:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if #query < 2 then
		return { }
	end
	local items, mods = itemResults(build, query)
	local groups = {
		{ title = "Stats", results = statResults(build, query) },
		{ title = "Items", results = items },
		{ title = "Mods on your gear", results = mods },
		{ title = "Gems", results = gemResults(build, query) },
		{ title = "Passives", results = passiveResults(build, query) },
		{ title = "Assumptions", results = optionResults(build, query) },
	}
	local found = { }
	for _, group in ipairs(groups) do
		if #group.results > 0 then
			table.insert(found, group)
		end
	end
	return found
end

-- Every result in display order, for the arrow keys.
local function flatten(groups)
	local list = { }
	for _, group in ipairs(groups) do
		for _, result in ipairs(group.results) do
			table.insert(list, result)
		end
	end
	return list
end

-- Open / input -------------------------------------------------------------------------------

function finder.isOpen()
	return state ~= nil
end

function finder.open(build)
	local host = theme.newControl("ControlHost")
	local field = theme.newControl("EditControl", nil, { 0, 0, WIDTH - PAD * 2, FIELD_HEIGHT }, "", nil, "%c", 100, function(buf)
		state.query = buf
		local ok, groups = pcall(search, build, buf)
		state.groups = ok and groups or { }
		state.flat = flatten(state.groups)
		state.selected = 1
	end)
	field:SetPlaceholder("Find a stat, item, mod, gem, passive or assumption")
	host.controls.field = field
	host:SelectControl(field)
	state = { build = build, host = host, field = field, query = "", groups = { }, flat = { }, selected = 1, rows = { } }
end

function finder.close()
	state = nil
end

local function choose(result)
	finder.close()
	if result then
		result.go()
	end
end

local function click()
	local cursorX, cursorY = GetCursorPos()
	for _, row in ipairs(state.rows) do
		if ui.inside(row, cursorX, cursorY) then
			choose(row.result)
			return
		end
	end
	if not (state.box and ui.inside(state.box, cursorX, cursorY)) then
		finder.close()
	end
end

local KEYS = {
	ESCAPE = function() finder.close() end,
	RETURN = function() choose(state.flat[state.selected]) end,
	DOWN = function() state.selected = math.min(state.shown or #state.flat, state.selected + 1) end,
	UP = function() state.selected = math.max(1, state.selected - 1) end,
	LEFTBUTTON = click,
}

-- Takes every input event while open (it is modal).
function finder.input(inputEvents)
	if not state then
		return
	end
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and KEYS[event.key] then
			KEYS[event.key]()
			inputEvents[id] = nil
			if not state then
				break
			end
		end
	end
	-- Typing goes to the field; nothing reaches the screen below.
	if state then
		state.host:ProcessControlsInput(inputEvents, main.viewPort)
	end
	for id in pairs(inputEvents) do
		inputEvents[id] = nil
	end
end

-- Drawing ------------------------------------------------------------------------------------

local function drawRow(result, x, y, w, selected)
	if selected then
		theme.rect(x, y, w, ROW_HEIGHT - 2, colors.raised, theme.radius.control)
	end
	local valueW = 0
	if result.value and result.value ~= "" then
		valueW = math.min(200, theme.width(fontSize.body, "UI BOLD", result.value)) + 12
		ui.fitted(x + w - 10, y + 6, fontSize.body, "UI BOLD", result.valueColor or colors.text, result.value, valueW - 12, "RIGHT_X")
	end
	local textW = w - 20 - valueW
	ui.fitted(x + 10, y + 5, fontSize.body, "UI", colors.text, result.label, textW)
	if result.detail and result.detail ~= "" then
		theme.text(x + 10, y + 22, fontSize.small, "UI", colors.faint, ui.fit(fontSize.small, "UI", result.detail, textW))
	end
end

function finder.draw()
	if not state then
		return
	end
	local screenW, screenH = main.screenW, main.screenH
	SetViewport()
	SetDrawLayer(60, 0)
	theme.fill(colors.scrim, 0.6)
	DrawImage(nil, 0, 0, screenW, screenH)
	local x = math.floor((screenW - WIDTH) / 2)
	local listTop = TOP + PAD + FIELD_HEIGHT + 12
	local maxBottom = screenH - 48
	local rowsHeight = 0
	for _, group in ipairs(state.groups) do
		rowsHeight = rowsHeight + HEADING_HEIGHT + #group.results * ROW_HEIGHT
	end
	local hint = #state.query >= 2 and #state.flat == 0 and "Nothing found." or (#state.query < 2 and "Type at least two letters. Enter goes to the result, Esc closes." or nil)
	local height = math.min(maxBottom - TOP, listTop - TOP + rowsHeight + (hint and 30 or 0) + PAD)
	state.box = { x = x, y = TOP, w = WIDTH, h = height }
	SetDrawLayer(60, 1)
	theme.box(x, TOP, WIDTH, height, colors.panel, colors.control, theme.radius.dialog)
	SetDrawLayer(60, 2)
	state.field:SetAnchor("TOPLEFT", nil, "TOPLEFT", x + PAD, TOP + PAD)
	state.host:DrawControls(main.viewPort)
	state.rows, state.shown = { }, 0
	local y = listTop
	if hint then
		theme.text(x + PAD, y + 4, fontSize.body, "UI", colors.muted, hint)
	end
	local index = 0
	for _, group in ipairs(state.groups) do
		if y + HEADING_HEIGHT + ROW_HEIGHT > TOP + height then
			break
		end
		theme.text(x + PAD, y + 6, fontSize.small, "UI BOLD", colors.muted, group.title:upper())
		y = y + HEADING_HEIGHT
		for _, result in ipairs(group.results) do
			index = index + 1
			if y + ROW_HEIGHT > TOP + height then
				break
			end
			local row = { x = x + 8, y = y, w = WIDTH - 16, h = ROW_HEIGHT, result = result }
			local hovered = ui.inside(row, GetCursorPos())
			drawRow(result, row.x, row.y, row.w, index == state.selected or hovered)
			table.insert(state.rows, row)
			state.shown = index
			y = y + ROW_HEIGHT
		end
	end
	state.selected = math.min(state.selected, math.max(1, state.shown or 1))
	SetDrawLayer(0, 0)
end

-- Dev aid for POB_DEV_SCRIPT checks.
function finder.debugType(text)
	state.field:SetText(text, true)
end

return finder
