-- Imports a Maxroll build from its link. PoE1 guides (maxroll.gg/poe/build-guides/...) link a
-- Path of Building code, downloaded as is, with the guide's text added to its notes. PoE2: a
-- build guide (maxroll.gg/poe2/build-guides/...) or a planner (maxroll.gg/poe2/planner/...). Many guides have no PoB export; their planner
-- page carries the whole build as JSON (window.__remixContext), which is turned into a PoB
-- build: one tree, item set and skill set per stage of the guide ("Campaign", "Early
-- Mapping"...: PoB shows them as loadouts), and the guide's notes as the build's notes.
-- Game ids map to PoB names through PoB's own data (gems, mods, uniques, tree) and
-- reskin/maxroll_poe2.lua (bases, runes, uniques; generated from RePoE).

local dkjson = require("dkjson")
local theme = require("reskin.theme")

local maxroll = { }

local names = GetGame and GetGame() == "poe2" and require("reskin.maxroll_poe2") or nil

-- Maxroll's equipment slots -> PoB's.
local SLOTS = {
	Weapon = "Weapon 1", Offhand = "Weapon 2", Weapon2 = "Weapon 1 Swap", Offhand2 = "Weapon 2 Swap",
	Helm = "Helmet", BodyArmour = "Body Armour", Gloves = "Gloves", Boots = "Boots", Belt = "Belt",
	Amulet = "Amulet", Ring = "Ring 1", Ring2 = "Ring 2", Ring3 = "Ring 3",
	Flask1 = "Flask 1", Flask2 = "Flask 2", Charm1 = "Charm 1", Charm2 = "Charm 2", Charm3 = "Charm 3",
}
-- Attribute passives: Maxroll's choice -> PoB's override list.
local ATTRIBUTE_LISTS = { [0] = "strNodes", [1] = "dexNodes", [2] = "intNodes" }

-- The kind of link: "planner", "guide" or "poe1guide" with its id / slug, or nil when it isn't
-- Maxroll's (or is a PoE1 guide in the PoE2 app).
function maxroll.parse(text)
	text = tostring(text or ""):match("^%s*(.-)%s*$")
	local poe1Guide = not names and text:match("^https?://maxroll%.gg/poe/build%-guides/([%w_%-]+)")
	if poe1Guide then
		return "poe1guide", poe1Guide
	end
	local planner = text:match("^https?://maxroll%.gg/poe2/planner/([%w_%-]+)")
	if planner then
		return "planner", planner
	end
	local guide = text:match("^https?://maxroll%.gg/poe2/build%-guides/([%w_%-]+)")
	if guide then
		return "guide", guide
	end
end

-- XML ----------------------------------------------------------------------------------------

local function escape(text)
	return (tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function attributes(list)
	local parts = { }
	for _, pair in ipairs(list) do
		if pair[2] ~= nil then
			table.insert(parts, pair[1] .. '="' .. escape(pair[2]) .. '"')
		end
	end
	return table.concat(parts, " ")
end

-- Notes: Maxroll's rich text (Lexical) as PoB notes ---------------------------------------

local NOTE_COLORS = { heading = theme.esc("accentText"), name = theme.esc("accentText"), text = "^7" }
local TITLE_LENGTH = 60
local BOLD = 1

-- A short paragraph all in bold is a sub-title ("Loot Filter"); a bold regex ("rint|mov") isn't.
local function isBoldTitle(node)
	local text = ""
	for _, child in ipairs(node.children or { }) do
		if child.type ~= "text" or (child.format or 0) % 2 ~= BOLD then
			return false
		end
		text = text .. (child.text or "")
	end
	return #text <= TITLE_LENGTH and text:find("%a%s+%a") ~= nil and not text:find("|", 1, true)
end

local noteText

-- A link's text, and its address when the text doesn't show it.
local function linkText(node, out)
	local first = #out + 1
	for _, child in ipairs(node.children or { }) do
		noteText(child, out)
	end
	if node.url and not table.concat(out, "", first):find(node.url, 1, true) then
		table.insert(out, " (" .. node.url .. ")")
	end
end

function noteText(node, out)
	if type(node) ~= "table" then
		return
	end
	local kind = node.type
	if kind == "text" then
		-- Mobalytics marks its sub-titles with a triangle the notes font doesn't have.
		table.insert(out, (tostring(node.text or ""):gsub("▸%s*", "")))
	elseif kind == "link" then
		return linkText(node, out)
	elseif kind == "embed" or kind == "static-data-widget" then
		-- A named gem, item or passive (Maxroll "embed", Mobalytics "static-data-widget").
		table.insert(out, NOTE_COLORS.name .. (node.text or node.label or "") .. NOTE_COLORS.text)
	elseif kind == "linebreak" then
		table.insert(out, "\n")
	elseif kind == "listitem" then
		table.insert(out, "- ")
		for _, child in ipairs(node.children or { }) do
			noteText(child, out)
		end
		table.insert(out, "\n")
		return
	elseif kind == "collapsible-title" or kind == "heading" or (kind == "paragraph" and isBoldTitle(node)) then
		table.insert(out, "\n" .. NOTE_COLORS.heading)
		for _, child in ipairs(node.children or { }) do
			noteText(child, out)
		end
		table.insert(out, NOTE_COLORS.text .. "\n")
		return
	end
	for _, child in ipairs(node.children or { }) do
		noteText(child, out)
	end
	-- A blank line after a paragraph: the notes reader keeps paragraphs apart by it.
	if kind == "paragraph" then
		table.insert(out, "\n\n")
	end
end

local function notesSection(title, richText)
	if type(richText) ~= "table" or not richText.root then
		return nil
	end
	local out = { }
	noteText(richText.root, out)
	local text = table.concat(out):gsub("\n\n\n+", "\n\n"):match("^%s*(.-)%s*$")
	if text == "" then
		return nil
	end
	return NOTE_COLORS.heading .. title .. NOTE_COLORS.text .. "\n" .. text
end

local NOTE_SECTIONS = {
	{ "intro", "Introduction" }, { "summary", "Summary" }, { "faqs", "FAQ" },
}
local PROFILE_NOTE_SECTIONS = {
	{ "skills", "Skills" }, { "skillPriority", "Skill priority" }, { "skillRotations", "Rotation" },
	{ "passives", "Passives" }, { "ascendancy", "Ascendancy" }, { "equipment", "Equipment" },
}

local function buildNotes(planner, plannerData, url)
	local sections = { NOTE_COLORS.heading .. (planner.name or "Maxroll build") .. NOTE_COLORS.text .. "\nImported from " .. url }
	for _, entry in ipairs(NOTE_SECTIONS) do
		table.insert(sections, notesSection(entry[2], plannerData.globalNotes and plannerData.globalNotes[entry[1]]))
	end
	for _, profile in ipairs(plannerData.profiles or { }) do
		if not profile.hidden then
			for _, entry in ipairs(PROFILE_NOTE_SECTIONS) do
				local section = notesSection(profile.name .. ": " .. entry[2], profile.widgetNotes and profile.widgetNotes[entry[1]])
				table.insert(sections, section)
			end
		end
	end
	local present = { }
	for index = 1, #sections do
		if sections[index] then
			table.insert(present, sections[index])
		end
	end
	return table.concat(present, "\n\n")
end

-- Items ------------------------------------------------------------------------------------

-- Every mod PoB knows, by id (items, jewels, flasks, charms...).
local modIndex

local function findMod(modId)
	if not modIndex then
		modIndex = { }
		for _, list in pairs(data.itemMods or { }) do
			for id, mod in pairs(list) do
				modIndex[id] = modIndex[id] or mod
			end
		end
	end
	return modIndex[modId]
end

-- "+(85-99) to maximum Life" with the item's rolls {92} -> "+92 to maximum Life": each range
-- takes the roll that fits it.
local function fillRanges(line, rolls, used)
	return (line:gsub("%((%-?[%d%.]+)%-(%-?[%d%.]+)%)", function(a, b)
		local low, high = math.min(tonumber(a), tonumber(b)), math.max(tonumber(a), tonumber(b))
		for index, roll in ipairs(rolls) do
			if not used[index] and roll >= low and roll <= high then
				used[index] = true
				return tostring(roll)
			end
		end
		local middle = (low + high) / 2
		return tostring(middle == math.floor(middle) and math.floor(middle) or middle)
	end))
end

local function modLines(mods)
	local lines = { }
	for modId, stats in pairs(mods or { }) do
		local mod = findMod(modId)
		if mod then
			local rolls = { }
			for _, value in pairs(stats) do
				if type(value) == "number" then
					table.insert(rolls, value)
				end
			end
			local used = { }
			for _, line in ipairs(mod) do
				table.insert(lines, fillRanges(line, rolls, used))
			end
		end
	end
	table.sort(lines)
	return lines
end

-- Enchants (an amulet's anointed notable: "Allocates <name>"), marked as PoB writes them; they
-- count with the implicits.
local function enchantLines(mods)
	local lines = { }
	for modId, stats in pairs(mods or { }) do
		if modId == "GrantedPassive" then
			local tree = main.tree[latestTreeVersion]
			local node = tree and tree.nodes[tonumber(stats.mod_granted_passive_hash)]
			if node then
				table.insert(lines, "{enchant}Allocates " .. node.dn)
			end
		else
			for _, line in ipairs(modLines({ [modId] = stats })) do
				table.insert(lines, "{enchant}" .. line)
			end
		end
	end
	return lines
end

local function uniqueText(name)
	for _, item in pairs(main.uniqueDB and main.uniqueDB.list or { }) do
		if item.title == name then
			return item:BuildRaw()
		end
	end
end

-- The item as PoB item text, or nil when its base is unknown.
local function itemText(entry)
	local baseName = names.bases[entry.base]
	if not baseName then
		return nil
	end
	local rarity = (entry.rarity or "normal"):upper()
	local lines
	local uniqueName = rarity == "UNIQUE" and entry.unique and names.uniques[entry.unique]
	local unique = uniqueName and uniqueText(uniqueName)
	if unique then
		lines = { }
		for line in unique:gmatch("[^\n]+") do
			table.insert(lines, line)
		end
	else
		local mods = entry.mods or { }
		local implicits, explicits = enchantLines(mods.enchant), modLines(mods.explicit)
		for _, line in ipairs(modLines(mods.implicit)) do
			table.insert(implicits, line)
		end
		lines = { "Rarity: " .. (rarity == "UNIQUE" and "RARE" or rarity), rarity == "NORMAL" and baseName or "Guide " .. baseName, baseName }
		if rarity == "NORMAL" or rarity == "MAGIC" then
			table.remove(lines, 2)
		end
		table.insert(lines, "Item Level: " .. (entry.ilvl or 1))
		table.insert(lines, "Implicits: " .. #implicits)
		for _, line in ipairs(implicits) do
			table.insert(lines, line)
		end
		for _, line in ipairs(explicits) do
			table.insert(lines, line)
		end
	end
	-- Quality and the runes in its sockets go after the name lines; PoB fills the rune lines.
	local extra = { }
	if (entry.quality or 0) > 0 then
		table.insert(extra, "Quality: " .. entry.quality)
	end
	if entry.sockets and #entry.sockets > 0 then
		table.insert(extra, "Sockets: " .. string.rep("S ", #entry.sockets):sub(1, -2))
		for _, socketed in ipairs(entry.sockets) do
			table.insert(extra, "Rune: " .. (names.bases[socketed] or "None"))
		end
	end
	local insertAt = 4
	for index, line in ipairs(lines) do
		if line:match("^Implicits:") then
			insertAt = index
			break
		end
	end
	for offset, line in ipairs(extra) do
		table.insert(lines, insertAt + offset - 1, line)
	end
	-- Read back by PoB, which writes the lines the runes give ({rune} lines): the item text is
	-- then complete wherever the build is opened.
	local raw = table.concat(lines, "\n")
	local ok, item = pcall(theme.newControl, "Item", raw)
	if ok and item and item.runes and #item.runes > 0 then
		item:UpdateRunes()
		item:BuildAndParseRaw()
		return item:BuildRaw()
	end
	return raw
end

-- Profiles (guide stages) ------------------------------------------------------------------

local function activeVariant(section)
	local variants = section and section.variants or { }
	return variants[(tonumber(section and section.active) or 0) + 1] or variants[1]
end

-- The planner's passive history is a log: node ids allocated in order, and respec steps
-- ({ add = { ... }, remove = { ... } }) that refund some nodes and take others.
local function allocatedNodes(history)
	local allocated, order = { }, { }
	local function add(nodeId)
		local key = tostring(nodeId)
		if allocated[key] == nil then
			table.insert(order, key)
		end
		allocated[key] = true
	end
	for _, entry in ipairs(history or { }) do
		if type(entry) == "table" then
			for _, nodeId in ipairs(entry.remove or { }) do
				allocated[tostring(nodeId)] = false
			end
			for _, nodeId in ipairs(entry.add or { }) do
				add(nodeId)
			end
		else
			add(entry)
		end
	end
	local nodes = { }
	for _, key in ipairs(order) do
		if allocated[key] then
			table.insert(nodes, key)
		end
	end
	return nodes
end

local function specXml(profile, classInfo, treeVersion)
	local passives = activeVariant(profile.passives) or { }
	local nodes, lists = allocatedNodes(passives.history), { strNodes = { }, dexNodes = { }, intNodes = { } }
	for nodeId, choice in pairs(passives.attributes or { }) do
		local list = ATTRIBUTE_LISTS[tonumber(choice)]
		if list then
			table.insert(lists[list], tostring(nodeId))
		end
	end
	local sockets = { }
	for nodeId, itemId in pairs(passives.jewels or { }) do
		table.insert(sockets, "<Socket " .. attributes({ { "nodeId", nodeId }, { "itemId", itemId } }) .. "/>")
	end
	return "<Spec " .. attributes({
		{ "title", profile.name }, { "treeVersion", treeVersion },
		{ "classInternalId", classInfo.class.integerId }, { "ascendancyInternalId", profile.ascendancy },
		{ "nodes", table.concat(nodes, ",") },
	}) .. ">"
		.. "<Sockets>" .. table.concat(sockets) .. "</Sockets>"
		.. "<Overrides><AttributeOverride " .. attributes({
			{ "strNodes", table.concat(lists.strNodes, ",") }, { "dexNodes", table.concat(lists.dexNodes, ",") },
			{ "intNodes", table.concat(lists.intNodes, ",") },
		}) .. "/></Overrides></Spec>"
end

local function itemSetXml(index, profile, usedItems)
	local equipment = activeVariant(profile.equipment) or { }
	local slots = { }
	for maxrollSlot, itemId in pairs(equipment.items or { }) do
		local slotName = SLOTS[maxrollSlot]
		if slotName and usedItems[tostring(itemId)] then
			table.insert(slots, "<Slot " .. attributes({ { "name", slotName }, { "itemId", itemId } }) .. "/>")
		end
	end
	return "<ItemSet " .. attributes({ { "id", index }, { "title", profile.name } }) .. ">"
		.. table.concat(slots) .. "</ItemSet>"
end

-- The monster id PoB knows by Maxroll's name for it.
-- ponytail: a name shared by several monsters (two "Powered Zealot") takes the first id in
-- sorted order; Maxroll's planner gives only the name.
local function minionIdByName(name)
	local ids = { }
	for id, minion in pairs(data.minions or { }) do
		if minion.name == name then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids[1]
end

-- The skill step that goes with the passive variant shown (Late, Min-Max...), else the last one.
local function skillStep(profile)
	local steps = profile.skills and profile.skills.steps or { }
	local variant = activeVariant(profile.passives)
	for _, step in ipairs(steps) do
		if variant and step.name == variant.name then
			return step
		end
	end
	return steps[#steps] or { }
end

-- A Spectre or Companion gem's chosen monster id, added to the build's list
-- (`minions.Spectre` / `minions.BeastCompanion`) that PoB picks it from; nil for other gems.
local MINION_LISTS = { SummonSpectrePlayer = "Spectre", SummonBeastPlayer = "BeastCompanion" }
local MINION_PREFIXES = { Spectre = "Spectre: ", BeastCompanion = "Companion: " }

local function chosenMinion(gem, gemData, minions)
	local kind = gemData and gem.minion and MINION_LISTS[gemData.grantedEffectId]
	local minionId = kind and minionIdByName(gem.minion)
	if minionId and not minions.seen[minionId] then
		minions.seen[minionId] = true
		table.insert(minions[kind], minionId)
	end
	return minionId, kind
end

local function skillSetXml(index, profile, minions)
	local step = skillStep(profile)
	local groups = { }
	for _, group in ipairs(step.skills or { }) do
		local gems = { }
		for _, gem in ipairs(group.gems or { }) do
			local known = data.gemsByGameId and data.gemsByGameId[gem.id]
			local gemData = known and select(2, next(known))
			local minionId, kind = chosenMinion(gem, gemData, minions)
			-- Named after the chosen monster, as PoB's own minion dropdown does.
			local nameSpec = minionId and MINION_PREFIXES[kind] .. gem.minion or gemData and gemData.name or ""
			table.insert(gems, "<Gem " .. attributes({
				{ "gemId", gem.id }, { "nameSpec", nameSpec },
				{ "level", gem.level or 1 }, { "quality", gem.quality or 0 }, { "enabled", "true" },
				{ "skillMinion", minionId }, { "skillMinionCalcs", minionId },
			}) .. "/>")
		end
		if #gems > 0 then
			table.insert(groups, '<Skill enabled="true" label="">' .. table.concat(gems) .. "</Skill>")
		end
	end
	return "<SkillSet " .. attributes({ { "id", index }, { "title", profile.name } }) .. ">" .. table.concat(groups) .. "</SkillSet>"
end

-- The PoB build XML for a planner, or nil and why not.
function maxroll.buildXml(planner, plannerData, url)
	local profiles = { }
	for _, profile in ipairs(plannerData.profiles or { }) do
		if not profile.hidden then
			table.insert(profiles, profile)
		end
	end
	if #profiles == 0 then
		return nil, "the planner has no build in it"
	end
	local treeVersion = latestTreeVersion
	local tree = main:LoadTree(treeVersion)
	local last = profiles[#profiles]
	local classInfo = tree.internalAscendNameMap[last.ascendancy or ""]
	if not classInfo then
		return nil, "unknown ascendancy " .. tostring(last.ascendancy)
	end
	-- Items used by any stage (gear and tree jewels).
	local usedItems, itemXml, skipped = { }, { }, 0
	local function useItem(itemId)
		local key = tostring(itemId)
		if usedItems[key] ~= nil then
			return
		end
		local entry = plannerData.items and plannerData.items[key]
		local text = entry and itemText(entry)
		usedItems[key] = text and true or false
		if text then
			table.insert(itemXml, "<Item " .. attributes({ { "id", key } }) .. ">" .. escape(text) .. "</Item>")
		else
			skipped = skipped + 1
		end
	end
	for _, profile in ipairs(profiles) do
		for _, itemId in pairs((activeVariant(profile.equipment) or { }).items or { }) do
			useItem(itemId)
		end
		for _, itemId in pairs((activeVariant(profile.passives) or { }).jewels or { }) do
			useItem(itemId)
		end
	end
	local specs, itemSets, skillSets = { }, { }, { }
	local minions = { Spectre = { }, BeastCompanion = { }, seen = { } }
	for index, profile in ipairs(profiles) do
		table.insert(specs, specXml(profile, classInfo, treeVersion))
		table.insert(itemSets, itemSetXml(index, profile, usedItems))
		table.insert(skillSets, skillSetXml(index, profile, minions))
	end
	local minionXml = { }
	for _, kind in ipairs({ "Spectre", "BeastCompanion" }) do
		for _, minionId in ipairs(minions[kind]) do
			table.insert(minionXml, "<" .. kind .. " " .. attributes({ { "id", minionId } }) .. "/>")
		end
	end
	local xml = '<?xml version="1.0" encoding="UTF-8"?><PathOfBuilding2>'
		.. "<Build " .. attributes({
			{ "level", last.level or 100 }, { "className", classInfo.class.name },
			{ "ascendClassName", classInfo.ascendClass.name }, { "targetVersion", "0_1" },
			{ "mainSocketGroup", 1 }, { "viewMode", "TREE" },
		}) .. ">" .. table.concat(minionXml) .. "</Build>"
		.. '<Tree activeSpec="' .. #specs .. '">' .. table.concat(specs) .. "</Tree>"
		.. '<Items activeItemSet="' .. #itemSets .. '">' .. table.concat(itemXml) .. table.concat(itemSets) .. "</Items>"
		.. '<Skills activeSkillSet="' .. #skillSets .. '">' .. table.concat(skillSets) .. "</Skills>"
		.. "<Notes>" .. escape(buildNotes(planner, plannerData, url)) .. "</Notes>"
		.. "</PathOfBuilding2>"
	return xml, nil, skipped
end

-- Fetching ---------------------------------------------------------------------------------

local function remixContext(html)
	local json = html and html:match("window%.__remixContext%s*=%s*(%b{})")
	return json and dkjson.decode(json)
end

local function fetchPlanner(id, callback)
	local url = "https://maxroll.gg/poe2/planner/" .. id
	launch:DownloadPage(url, function(response, errMsg)
		local context = not errMsg and response and remixContext(response.body)
		local loader = context and context.state and context.state.loaderData or { }
		local planner = loader["poe2-planner-by-id"] and loader["poe2-planner-by-id"].profile
		local plannerData = planner and type(planner.data) == "string" and dkjson.decode(planner.data)
		if not plannerData then
			return callback(nil, "Could not read the planner (" .. tostring(errMsg or "no build data on the page") .. ").")
		end
		callback(planner, plannerData, url)
	end)
end

-- A Path of Building code (as PoB exports it) as the build's XML, or nil.
function maxroll.decodeCode(code)
	local packed = tostring(code or ""):gsub("%s", ""):gsub("-", "+"):gsub("_", "/")
	local ok, xml = pcall(Inflate, common.base64.decode(packed))
	return ok and type(xml) == "string" and xml:find("<PathOfBuilding") and xml or nil
end

-- The build's notes: the guide's text first, then what the author wrote in the build's PoB.
function maxroll.withGuideNotes(xml, guideNotes)
	local first, last, authorNotes = xml:find("<Notes>(.-)</Notes>")
	local notes = escape(guideNotes)
	if authorNotes and authorNotes:match("%S") then
		notes = notes .. "\n\n" .. escape(NOTE_COLORS.heading .. "From the guide's Path of Building" .. NOTE_COLORS.text) .. "\n" .. authorNotes
	end
	if not first then
		first = xml:find("</PathOfBuilding%d?>%s*$")
		if not first then
			return xml
		end
		last = first - 1
	end
	return xml:sub(1, first - 1) .. "<Notes>" .. notes .. "</Notes>" .. xml:sub(last + 1)
end

-- The guide's planner (its stages and notes), embedded in a guide page.
local function guideProfile(html)
	local context = remixContext(html)
	local branch = context and context.state and context.state.loaderData and context.state.loaderData["branch-posts"]
	for _, block in ipairs(branch and branch.post and branch.post.gutenbergBlock or { }) do
		if block.plannerProfile then
			local data = block.plannerProfile.data
			return block.plannerProfile, type(data) == "string" and dkjson.decode(data) or data
		end
	end
end

-- A PoE1 guide: the PoB its planner links (or its "Open In PoB" button), as is, with the
-- guide's intro, summary, FAQ and stage notes in front of the build's own notes.
local function fetchPoe1Guide(id, callback)
	local guideUrl = "https://maxroll.gg/poe/build-guides/" .. id
	launch:DownloadPage(guideUrl, function(response, errMsg)
		local html = not errMsg and response and response.body
		local profile, data = guideProfile(html)
		local link = type(data) == "table" and data.pobLinks and data.pobLinks[1]
		local pobId = link and link.link or html and html:match('href="/poe/pob/([%w_%-]+)"')
		if not pobId then
			return callback(nil, "This guide has no Path of Building link (" .. tostring(errMsg or "none on the page") .. ").")
		end
		launch:DownloadPage("https://maxroll.gg/poe/api/pob/" .. pobId, function(pobResponse, pobErr)
			local xml = not pobErr and pobResponse and maxroll.decodeCode(pobResponse.body)
			if not xml then
				return callback(nil, "Could not download the guide's Path of Building (" .. tostring(pobErr or "unreadable code") .. ").")
			end
			if type(data) == "table" then
				xml = maxroll.withGuideNotes(xml, buildNotes(profile, data, guideUrl))
			end
			callback(xml, profile and profile.name or "Maxroll build")
		end)
	end)
end

-- Downloads the build behind a Maxroll link; callback(xml, name) or callback(nil, error).
function maxroll.fetch(text, callback)
	local kind, id = maxroll.parse(text)
	if kind == "poe1guide" then
		return fetchPoe1Guide(id, callback)
	end
	if not names then
		return callback(nil, "Maxroll import is for Path of Exile 2 builds.")
	end
	local function fromPlanner(plannerId, guideUrl)
		fetchPlanner(plannerId, function(planner, plannerData, url)
			if not planner then
				return callback(nil, plannerData)
			end
			local ok, xml, err, skipped = pcall(maxroll.buildXml, planner, plannerData, guideUrl or url)
			if not ok or not xml then
				return callback(nil, "Could not convert the build: " .. tostring(ok and err or xml))
			end
			callback(xml, planner.name or "Maxroll build", skipped)
		end)
	end
	if kind == "planner" then
		return fromPlanner(id)
	elseif kind == "guide" then
		local guideUrl = "https://maxroll.gg/poe2/build-guides/" .. id
		launch:DownloadPage(guideUrl, function(response, errMsg)
			local plannerId = not errMsg and response and response.body and response.body:match("maxroll%.gg/poe2/planner/([%w_%-]+)")
			if not plannerId then
				return callback(nil, "This guide has no build planner to import (" .. tostring(errMsg or "no planner link") .. ").")
			end
			fromPlanner(plannerId, guideUrl)
		end)
	else
		callback(nil, "Not a Maxroll build or planner link.")
	end
end

-- Shared with reskin/mobalytics.lua, which builds PoB builds the same way.
maxroll.escape, maxroll.attributes, maxroll.notesSection = escape, attributes, notesSection
maxroll.findMod, maxroll.fillRanges, maxroll.uniqueText = findMod, fillRanges, uniqueText
maxroll.NOTE_COLORS = NOTE_COLORS

-- Item text as PoB writes it, with the lines the runes in its sockets give.
function maxroll.finishItem(raw)
	local ok, item = pcall(theme.newControl, "Item", raw)
	if ok and item and item.runes and #item.runes > 0 then
		item:UpdateRunes()
		item:BuildAndParseRaw()
		return item:BuildRaw()
	end
	return raw
end

-- Opens a fetched build as a new, unsaved build.
function maxroll.open(xml, name)
	main:SetMode("BUILD", false, name, xml)
	maxroll.pendingMainSkill = true
end

-- The main skill: the group with the most damage (the player's or its minions'), measured
-- once with PoB's calculation for every group that deals damage or makes minions. The guide
-- doesn't say which one is the main skill; buffs (Pain Offering...) would show no damage.
local function groupDamage(build, index)
	build.mainSocketGroup = index
	local ok, env = pcall(build.calcsTab.calcs.buildOutput, build, "MAIN")
	local output = ok and env and env.player and env.player.output or { }
	local own = output.CombinedDPS or output.TotalDPS or 0
	local minion = type(output.Minion) == "table" and (output.Minion.CombinedDPS or output.Minion.TotalDPS) or 0
	return math.max(own, minion)
end

local function pickMainSkill(build)
	local original = build.mainSocketGroup
	local best, bestDamage = original, -1
	for index, group in ipairs(build.skillsTab.socketGroupList) do
		local skill = group.displaySkillList and group.displaySkillList[1]
		local types = skill and skill.activeEffect and skill.activeEffect.grantedEffect and skill.activeEffect.grantedEffect.skillTypes or { }
		local deals = types[SkillType.Damage] or types[SkillType.Attack] or types[SkillType.Spell] or types[SkillType.Minion] or types[SkillType.CreatesMinion]
		if deals and group.enabled ~= false then
			local damage = groupDamage(build, index)
			if damage == damage and damage < math.huge and damage > bestDamage then
				best, bestDamage = index, damage
			end
		end
	end
	build.mainSocketGroup = best
	build.buildFlag = true
end

-- Called every frame by the reskin while a build is open: once the imported build has
-- calculated (its groups know their skills), its main skill is picked.
function maxroll.afterOpen(build)
	local first = build.skillsTab and build.skillsTab.socketGroupList[1]
	if maxroll.pendingMainSkill and first and first.displaySkillList then
		maxroll.pendingMainSkill = nil
		pickMainSkill(build)
	end
end

return maxroll
