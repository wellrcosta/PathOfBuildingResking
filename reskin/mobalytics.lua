-- Imports a Mobalytics build guide (PoE1 or PoE2, the app's game). Its pages sit behind
-- Cloudflare's browser check, so the app can't download them: a pasted link opens in a small
-- browser window (the resking-browser helper, through ReadWebPage), where
-- mobalytics.pageScript reads the guide's data. The guide's own Path of Building code is
-- imported when it has one; PoE2 guides without one are converted into a PoB build like a
-- Maxroll one (a loadout per build variant, names mapped through PoB's data). Either way the
-- guide's text (overview, each widget's description, strengths...) goes in the notes.

local dkjson = require("dkjson")
local maxroll = require("reskin.maxroll")
local art = require("reskin.art")

local mobalytics = { }

local names = GetGame and GetGame() == "poe2" and require("reskin.maxroll_poe2") or nil
local escape, attributes = maxroll.escape, maxroll.attributes

-- Mobalytics equipment slots -> PoB's; weapons hold { set1, set2 }.
local SLOTS = {
	amulet = "Amulet", belt = "Belt", body = "Body Armour", boots = "Boots", gloves = "Gloves", helmet = "Helmet",
	leftRing = "Ring 1", rightRing = "Ring 2", extraRing = "Ring 3",
	flask1 = "Flask 1", flask2 = "Flask 2", charm1 = "Charm 1", charm2 = "Charm 2", charm3 = "Charm 3",
}
local WEAPON_SLOTS = {
	mainHand = { set1 = "Weapon 1", set2 = "Weapon 1 Swap" },
	offHand = { set1 = "Weapon 2", set2 = "Weapon 2 Swap" },
}
local ATTRIBUTE_LISTS = { str = "strNodes", dex = "dexNodes", int = "intNodes" }

-- Runs in the browser window on every page load (Cloudflare's check comes first) and posts the
-- guide's build data once the page has it ({ pobReskin = "mobalytics", url, doc }).
mobalytics.pageScript = [[(()=>{const find=(o,d)=>{if(!o||typeof o!=='object'||d>16)return null;if(o.data&&o.data.buildVariants)return o;for(const k in o){const r=find(o[k],d+1);if(r)return r}return null};const tick=()=>{try{const slug=location.pathname.split('/').filter(Boolean).pop();let root=window.__PRELOADED_STATE__;const game=root&&(root.poe2State||root.poeState);const qs=game&&game.apollo&&game.apollo.graphqlV2&&game.apollo.graphqlV2.queries;if(qs)root=qs.find(q=>JSON.stringify(q.queryKey||'').includes(slug));const doc=find(root,0);if(doc){window.ipc.postMessage(JSON.stringify({pobReskin:'mobalytics',url:location.href,doc:doc}));return}}catch(e){}setTimeout(tick,500)};if(document.readyState==='loading')addEventListener('DOMContentLoaded',tick);else tick()})();]]

-- Whether text is a Mobalytics build guide link of this app's game.
local LINK = names and "^%s*https?://mobalytics%.gg/poe%-2/builds/[%w%-]+" or "^%s*https?://mobalytics%.gg/poe/builds/[%w%-]+"

function mobalytics.isLink(text)
	return type(text) == "string" and text:match(LINK) ~= nil
end

-- Names, by Mobalytics slug ("multishot-ii", "quipolatls-soul-core-of-flow") ----------------

local function slugify(text)
	return (tostring(text):lower():gsub("['’,]", ""):gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
end

local slugIndex

-- PoB-PoE2 0.25+ keys data.itemBases by the game's base id and looks names up with
-- data.getItemBase; older versions key it by name.
local function baseByName(name)
	if data.getItemBase then
		return data.getItemBase(name)
	end
	return data.itemBases and data.itemBases[name]
end

local function indexes()
	if slugIndex then
		return slugIndex
	end
	slugIndex = { gems = { }, bases = { }, runes = { } }
	for gemId, gem in pairs(data.gems or { }) do
		if gem.name then
			local slug = slugify(gem.name)
			slugIndex.gems[slug] = slugIndex.gems[slug] or { id = gem.gameId or gemId, name = gem.name, support = gem.grantedEffect and gem.grantedEffect.support }
		end
	end
	for key, base in pairs(data.itemBases or { }) do
		local name = base.name or key
		slugIndex.bases[slugify(name)] = name
	end
	for _, name in pairs(names and names.bases or { }) do
		slugIndex.runes[slugify(name)] = name
	end
	return slugIndex
end

local function nodeId(slug)
	return tonumber(tostring(slug or ""):match("^node%-(%d+)$"))
end

-- Items -------------------------------------------------------------------------------------

local function stat(item, name)
	for _, entry in ipairs(item.stats or { }) do
		if entry.name == name then
			return tonumber((tostring(entry.value):gsub("[^%d%.]", "")))
		end
	end
end

-- The rolls of a jewel's mods, read from the trade search Mobalytics attaches to it (each stat's
-- minimum, by its trade hash).
local function tradeMinimums(entry)
	local minimums = { }
	local request = entry.poe2TradeRequest and entry.poe2TradeRequest.query
	local query = request and dkjson.decode(request)
	for _, group in ipairs(query and query.query and query.query.stats or { }) do
		for _, filter in ipairs(group.filters or { }) do
			local hash = tostring(filter.id or ""):match("stat_(%d+)")
			if hash and filter.value and filter.value.min then
				minimums[tonumber(hash)] = filter.value.min
			end
		end
	end
	return minimums
end

local function modIdLines(modIds, minimums)
	local lines = { }
	for _, modId in ipairs(modIds or { }) do
		local mod = modId ~= "" and maxroll.findMod(modId)
		if mod then
			local rolls = { }
			for hash in pairs(mod.tradeHashes or { }) do
				if minimums[hash] then
					table.insert(rolls, minimums[hash])
				end
			end
			local used = { }
			for _, line in ipairs(mod) do
				table.insert(lines, maxroll.fillRanges(line, rolls, used))
			end
		end
	end
	return lines
end

local function runeLines(runes)
	local lines = { }
	if runes and #runes > 0 then
		table.insert(lines, "Sockets: " .. string.rep("S ", #runes):sub(1, -2))
		for _, rune in ipairs(runes) do
			table.insert(lines, "Rune: " .. (indexes().runes[rune.slug or ""] or "None"))
		end
	end
	return lines
end

-- PoB item text for an equipment entry ({ commonItem, runes }), or nil when PoB lacks its base.
local function itemText(entry)
	local item = entry and entry.commonItem
	if not item or not item.name then
		return nil
	end
	local lines = { }
	local unique = item.isUnique and maxroll.uniqueText(item.name)
	local extra = { }
	local quality = stat(item, "Quality")
	if quality and quality > 0 then
		table.insert(extra, "Quality: " .. quality)
	end
	for _, line in ipairs(runeLines(entry.runes)) do
		table.insert(extra, line)
	end
	if unique then
		for line in unique:gmatch("[^\n]+") do
			table.insert(lines, line)
		end
	else
		local base = baseByName(item.name)
		if not base then
			return nil
		end
		local baseName = item.name
		-- Mobalytics lists explicit mods only: the base's implicit comes from PoB's base data, at
		-- the middle of its range.
		local implicits = { }
		for line in tostring(base.implicit or ""):gmatch("[^\n]+") do
			table.insert(implicits, maxroll.fillRanges(line, { }, { }))
		end
		lines = { "Rarity: RARE", "Guide " .. baseName, baseName, "Item Level: " .. (stat(item, "Item Level") or 100), "Implicits: " .. #implicits }
		for _, line in ipairs(implicits) do
			table.insert(lines, line)
		end
		for _, description in ipairs(item.explicitDescriptions or { }) do
			if description.description and description.description ~= "" then
				table.insert(lines, description.description)
			end
		end
	end
	local insertAt = #lines + 1
	for index, line in ipairs(lines) do
		if line:match("^Implicits:") then
			insertAt = index
			break
		end
	end
	for offset, line in ipairs(extra) do
		table.insert(lines, insertAt + offset - 1, line)
	end
	return maxroll.finishItem(table.concat(lines, "\n"))
end

-- A unique's text by its Mobalytics slug ("heart-of-the-well").
local function uniqueBySlug(slug)
	for _, item in pairs(main.uniqueDB and main.uniqueDB.list or { }) do
		if item.title and slugify(item.title) == slug then
			return item:BuildRaw()
		end
	end
end

local function jewelText(entry)
	if entry.isUnique then
		return uniqueBySlug(entry.jewelSlug or "")
	end
	local baseName = indexes().bases[entry.jewelSlug or ""]
	if not baseName then
		return nil
	end
	local minimums = tradeMinimums(entry)
	local lines = { "Rarity: " .. (entry.isUnique and "UNIQUE" or "RARE"), "Guide " .. baseName, baseName, "Implicits: 0" }
	for _, line in ipairs(modIdLines(entry.prefixSlugs, minimums)) do
		table.insert(lines, line)
	end
	for _, line in ipairs(modIdLines(entry.suffixSlugs, minimums)) do
		table.insert(lines, line)
	end
	return table.concat(lines, "\n")
end

-- The build ---------------------------------------------------------------------------------

local function variantTitles(doc)
	local titles, descriptions = { }, { }
	for _, block in ipairs(doc.content or { }) do
		for _, variant in ipairs(block.data and block.data.childrenVariants or { }) do
			titles[variant.id] = variant.title
			descriptions[variant.id] = variant.description and variant.description.value
		end
	end
	return titles, descriptions
end

-- The class and ascendancy, from the ascendancy passives one of the variants allocates.
local function classOf(tree, variants)
	for index = #variants, 1, -1 do
		local passives = variants[index].passiveTree or { }
		for _, slug in ipairs(passives.ascendancyTree and passives.ascendancyTree.selectedSlugs or { }) do
			local node = tree.nodes[nodeId(slug)]
			local ascendancy = node and node.ascendancyName
			if ascendancy then
				-- The map is keyed by the ascendancy's id where it has one, else its name.
				if tree.ascendNameMap[ascendancy] then
					return tree.ascendNameMap[ascendancy]
				end
				for _, info in pairs(tree.ascendNameMap) do
					if info.ascendClass.name == ascendancy or info.ascendClass.id == ascendancy then
						return info
					end
				end
			end
		end
	end
end

local function specXml(variant, title, classInfo, treeVersion, jewelItems)
	local passives = variant.passiveTree or { }
	local nodes, ascendancy, added = { }, false, { }
	local weaponSets = { { }, { } }
	-- Mobalytics can list a node in the main tree and in a weapon set's: it is a main node (as a
	-- weapon set node it would cut the path, PoB keeps the two sets' nodes apart).
	local function addAll(section, list)
		for _, slug in ipairs(section and section.selectedSlugs or { }) do
			local id = nodeId(slug)
			if id and not added[id] then
				added[id] = true
				table.insert(nodes, tostring(id))
				if list then
					table.insert(list, tostring(id))
				end
			end
		end
	end
	addAll(passives.mainTree)
	addAll(passives.set1Tree, weaponSets[1])
	addAll(passives.set2Tree, weaponSets[2])
	if passives.ascendancyTree and passives.ascendancyTree.selectedSlugs and #passives.ascendancyTree.selectedSlugs > 0 then
		ascendancy = true
		addAll(passives.ascendancyTree)
	end
	local lists = { strNodes = { }, dexNodes = { }, intNodes = { } }
	for _, choice in ipairs(passives.attributeNodes or { }) do
		local list, id = ATTRIBUTE_LISTS[choice.attribute], nodeId(choice.nodeSlug)
		if list and id then
			table.insert(lists[list], tostring(id))
		end
	end
	local sockets = { }
	for _, jewel in ipairs(passives.jewels or { }) do
		local id, itemId = nodeId(jewel.nodeSlug), jewelItems[jewel]
		if id and itemId then
			table.insert(sockets, "<Socket " .. attributes({ { "nodeId", id }, { "itemId", itemId } }) .. "/>")
		end
	end
	local sets = ""
	for index, list in ipairs(weaponSets) do
		if #list > 0 then
			sets = sets .. "<WeaponSet" .. index .. ' nodes="' .. table.concat(list, ",") .. '"/>'
		end
	end
	return "<Spec " .. attributes({
		{ "title", title }, { "treeVersion", treeVersion }, { "classInternalId", classInfo.class.integerId },
		{ "ascendClassId", ascendancy and classInfo.ascendClassId or 0 }, { "nodes", table.concat(nodes, ",") },
	}) .. ">" .. sets .. "<Sockets>" .. table.concat(sockets) .. "</Sockets>"
		.. "<Overrides><AttributeOverride " .. attributes({
			{ "strNodes", table.concat(lists.strNodes, ",") }, { "dexNodes", table.concat(lists.dexNodes, ",") },
			{ "intNodes", table.concat(lists.intNodes, ",") },
		}) .. "/></Overrides></Spec>"
end

-- "shrapnel-trap" -> "Shrapnel Trap", to name a gem PoB doesn't know.
local SMALL_WORDS = { ["of"] = true, ["the"] = true, ["and"] = true }
local function slugTitle(slug)
	return (tostring(slug):gsub("%-", " "):gsub("(%a)(%w*)", function(first, rest)
		local word = first .. rest
		if word:match("^[ivx]+$") then
			return word:upper()
		end
		return SMALL_WORDS[word] and word or first:upper() .. rest
	end):gsub("^%l", string.upper))
end

-- The art path in a Mobalytics icon link (".../Art/2DItems/Gems/New/XSkillGem.webp"), the
-- same path the app downloads art by.
local function artPath(url)
	return type(url) == "string" and url:match("/Art/2DItems/(.-)%.webp$") or nil
end

-- A gem PoB doesn't have yet (new in the game) is kept by name so the Skills tab can show it,
-- uncalculated, with the art Mobalytics gives it. PoB doesn't look gems up by name later:
-- re-import once PoB adds it. `entry` is Mobalytics' activeSkill or subSkill.
local function gemXml(entry)
	local slug = entry and entry.gemSlug
	local gem = indexes().gems[slug or ""]
	local level = entry and entry.level
	if not gem then
		if not slug then
			return nil
		end
		local name = entry.name or slugTitle(slug)
		art.learnGem(name, artPath(entry.gemIconURL or entry.iconURL))
		return "<Gem " .. attributes({
			{ "nameSpec", name }, { "level", level or 20 }, { "quality", 0 }, { "enabled", "true" },
		}) .. "/>"
	end
	return "<Gem " .. attributes({
		{ "gemId", gem.id }, { "nameSpec", gem.name }, { "level", level or (gem.support and 1 or 20) },
		{ "quality", 0 }, { "enabled", "true" },
	}) .. "/>"
end

local function skillSetXml(index, variant, title)
	local groups = { }
	for _, group in ipairs(variant.skillGems and variant.skillGems.gems or { }) do
		local gems = { }
		local active = group.activeSkill
		table.insert(gems, active and gemXml(active) or nil)
		for _, support in ipairs(group.subSkills or { }) do
			table.insert(gems, gemXml(support) or nil)
		end
		if #gems > 0 then
			table.insert(groups, '<Skill enabled="true" label="">' .. table.concat(gems) .. "</Skill>")
		end
	end
	return "<SkillSet " .. attributes({ { "id", index }, { "title", title } }) .. ">" .. table.concat(groups) .. "</SkillSet>"
end

local TEXT_TITLES = { strengths = "Strengths", weaknesses = "Weaknesses" }

-- The rich texts of a guide block: its text, or a widget's description (equipment, skills,
-- passive tree: where guides explain bandits, charges, curses...). Subtitles are boilerplate.
local function blockTexts(block)
	local blockData, keys = block.data or { }, { }
	for key, value in pairs(blockData) do
		if type(value) == "table" and type(value.value) == "table" and value.value.root and not key:match("^subTitle") then
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	local texts = { }
	for _, key in ipairs(keys) do
		table.insert(texts, { title = TEXT_TITLES[key] or blockData.title or "Notes", richText = blockData[key].value })
	end
	return texts
end

local function buildNotes(doc, url, titles, descriptions, variants)
	local colors = maxroll.NOTE_COLORS
	local sections = { colors.heading .. (doc.data.name or "Mobalytics build") .. colors.text .. "\nImported from " .. url }
	local seen = { }
	local function add(title, richText)
		local section = maxroll.notesSection(title, richText)
		if section and not seen[section] then
			seen[section] = true
			table.insert(sections, section)
		end
	end
	for _, block in ipairs(doc.content or { }) do
		for _, text in ipairs(blockTexts(block)) do
			add(text.title, text.richText)
		end
	end
	for _, variant in ipairs(variants) do
		add(titles[variant.id] or variant.id, descriptions[variant.id])
	end
	return table.concat(sections, "\n\n")
end

-- The PoB build XML for a pasted guide; nil and why not.
-- Quest rewards ----------------------------------------------------------------------------

-- A reward's lines without case, leading "+" or order: Mobalytics writes "+30% increased Global
-- Armour..." where PoB has "30% increased Global Armour...".
local function rewardKey(lines)
	local keys = { }
	for _, line in ipairs(lines) do
		table.insert(keys, (line:lower():gsub("^[%s%+]+", ""):gsub("%s+$", "")))
	end
	table.sort(keys)
	return table.concat(keys, "|")
end

-- The PoB quest (one not taken yet) offering a reward with these lines, and that option.
local function questOption(key, taken)
	for _, quest in ipairs(data.questRewards or { }) do
		if quest.Options and quest.useConfig ~= false and not taken[quest] then
			for _, option in ipairs(quest.Options) do
				local lines = { }
				for line in option:gmatch("[^\n]+") do
					table.insert(lines, line)
				end
				if rewardKey(lines) == key then
					return quest, option
				end
			end
		end
	end
end

-- The rewards the guide picks, as PoB's quest options (Assumptions > Quest Rewards). Only
-- quests with a choice: PoB counts the ones without a choice by default.
local function questConfigXml(doc)
	local picked = doc.data and doc.data.questRewards and doc.data.questRewards.quests or { }
	local inputs, taken = { }, { }
	for _, entry in ipairs(picked) do
		local modifiers = entry.reward and entry.reward.modifiers
		local quest, option = questOption(rewardKey(modifiers or { }), taken)
		if modifiers and quest then
			taken[quest] = true
			table.insert(inputs, "<Input " .. attributes({ { "name", "quest" .. quest.Description .. quest.Area .. quest.Info }, { "string", option } }) .. "/>")
		end
	end
	return "<Config>" .. table.concat(inputs) .. "</Config>"
end

function mobalytics.buildXml(payload)
	local doc = payload.doc or { }
	local variants = doc.data and doc.data.buildVariants and doc.data.buildVariants.values or { }
	if #variants == 0 then
		return nil, "the guide has no build in it"
	end
	local treeVersion = latestTreeVersion
	local tree = main:LoadTree(treeVersion)
	local classInfo = classOf(tree, variants)
	if not classInfo then
		return nil, "its ascendancy isn't known"
	end
	local titles, descriptions = variantTitles(doc)
	local itemXml, nextId, skipped, skippedNames = { }, 1, { }, { }
	local function skip(name)
		if not skippedNames[name] then
			skippedNames[name] = true
			table.insert(skipped, name)
		end
	end
	-- An item PoB can't read (its base unknown) is left out and counted; an empty slot isn't.
	local function addItem(entry, toText)
		-- Mobalytics keeps empty slots as entries without an item.
		if not entry or (not entry.commonItem and not entry.jewelSlug) then
			return nil
		end
		local text = toText(entry)
		if not text then
			skip(entry.commonItem and entry.commonItem.name or entry.jewelSlug or "?")
			return nil
		end
		local id = nextId
		nextId = nextId + 1
		table.insert(itemXml, "<Item " .. attributes({ { "id", id } }) .. ">" .. escape(text) .. "</Item>")
		return id
	end
	local specs, itemSets, skillSets = { }, { }, { }
	for index, variant in ipairs(variants) do
		local title = titles[variant.id] or ("Variant " .. index)
		local slots = { }
		for key, slotName in pairs(SLOTS) do
			local id = addItem(variant.equipment and variant.equipment[key], itemText)
			if id then
				table.insert(slots, "<Slot " .. attributes({ { "name", slotName }, { "itemId", id } }) .. "/>")
			end
		end
		for key, sets in pairs(WEAPON_SLOTS) do
			local weapon = variant.equipment and variant.equipment[key] or { }
			for set, slotName in pairs(sets) do
				local id = addItem(weapon[set], itemText)
				if id then
					table.insert(slots, "<Slot " .. attributes({ { "name", slotName }, { "itemId", id } }) .. "/>")
				end
			end
		end
		local jewelItems = { }
		for _, jewel in ipairs(variant.passiveTree and variant.passiveTree.jewels or { }) do
			jewelItems[jewel] = addItem(jewel, jewelText)
		end
		-- Each stage keeps its own ascendancy (a guide can end with another one, its author's
		-- live character).
		table.insert(specs, specXml(variant, title, classOf(tree, { variant }) or classInfo, treeVersion, jewelItems))
		table.insert(itemSets, "<ItemSet " .. attributes({ { "id", index }, { "title", title } }) .. ">" .. table.concat(slots) .. "</ItemSet>")
		table.insert(skillSets, skillSetXml(index, variant, title))
	end
	local xml = '<?xml version="1.0" encoding="UTF-8"?><PathOfBuilding2>'
		.. "<Build " .. attributes({
			{ "level", 100 }, { "className", classInfo.class.name }, { "ascendClassName", classInfo.ascendClass.name },
			{ "targetVersion", "0_1" }, { "mainSocketGroup", 1 }, { "viewMode", "TREE" },
		}) .. "/>"
		.. '<Tree activeSpec="' .. #specs .. '">' .. table.concat(specs) .. "</Tree>"
		.. '<Items activeItemSet="' .. #itemSets .. '">' .. table.concat(itemXml) .. table.concat(itemSets) .. "</Items>"
		.. '<Skills activeSkillSet="' .. #skillSets .. '">' .. table.concat(skillSets) .. "</Skills>"
		.. questConfigXml(doc)
		.. "<Notes>" .. escape(buildNotes(doc, payload.url or "mobalytics.gg", titles, descriptions, variants)) .. "</Notes>"
		.. "</PathOfBuilding2>"
	return xml, nil, skipped
end

-- callback(xml, name, skipped) or callback(nil, error), like maxroll.fetch.
-- The guide's own Path of Building code, with the guide's text in front of its notes.
local function fromPobCode(payload)
	local doc = payload.doc
	local code = doc.data and doc.data.pobCode
	local xml = type(code) == "string" and code ~= "" and maxroll.decodeCode(code)
	if not xml then
		return nil
	end
	local variants = doc.data.buildVariants and doc.data.buildVariants.values or { }
	local titles, descriptions = variantTitles(doc)
	return maxroll.withGuideNotes(xml, buildNotes(doc, payload.url or "mobalytics.gg", titles, descriptions, variants))
end

function mobalytics.convert(text, callback)
	local payload = dkjson.decode(text)
	if type(payload) ~= "table" or not payload.doc then
		return callback(nil, "The Mobalytics guide could not be read: no build data on the page.")
	end
	local name = payload.doc.data and payload.doc.data.name or "Mobalytics build"
	-- The author's own PoB, when the guide has one; PoE2 guides without one are converted.
	local ok, xml = pcall(fromPobCode, payload)
	if ok and xml then
		return callback(xml, name)
	end
	if not names then
		return callback(nil, "This Mobalytics guide has no Path of Building code to import.")
	end
	local converted, result, err, skipped = pcall(mobalytics.buildXml, payload)
	if not converted or not result then
		return callback(nil, "Could not convert the build: " .. tostring(converted and err or result))
	end
	callback(result, name, skipped)
end

-- Opens the guide link in the browser window, then converts it; callback like convert's.
function mobalytics.fetch(link, callback)
	local id = LaunchSubScript("return ReadWebPage(...)", "", "", link:match("^%s*(.-)%s*$"), mobalytics.pageScript)
	if not id then
		return callback(nil, "Could not open the browser window.")
	end
	launch:RegisterSubScript(id, function(text, errMsg)
		if not text then
			return callback(nil, errMsg == "cancelled" and "Closed before the guide loaded." or tostring(errMsg))
		end
		mobalytics.convert(text, callback)
	end)
end

return mobalytics
