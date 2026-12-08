-- "Find a similar item on trade": builds a pathofexile.com trade search from an equipped item.
-- Mod-to-trade-stat matching is PoB's own (CompareBuySimilar.addModEntries); what this adds is
-- ranking each mod by what the build loses without it, measured with PoB's calculator.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local dkjson = require("dkjson")
local tradeHelpers = require("Classes.TradeHelpers")
local buySimilar = require("Classes.CompareBuySimilar")
local trial = require("reskin.trial")
local minions = require("reskin.minions")
local jewelPreview = require("reskin.jewel_preview")
local colors = theme.colors
local fontSize = theme.fontSize

local trade = { }

-- PoE1's helpers can gzip a query into the URL path; PoE2's trade site takes ?q=<json>.
local IS_POE2 = tradeHelpers.B64GzipEncode == nil
local REALM = IS_POE2 and "poe2" or "pc"
-- Instant Buyout only: "in person" trades are rarely used now (the site can still switch).
local LISTING_STATUS = "securable"
trade.LISTING_STATUS = LISTING_STATUS
local MATTERS = 0.02 -- a mod "matters" when losing it costs at least 2% damage or defense
local MAX_LEAGUES = 4

local leagues = { list = nil, loading = false }
local statIndex = { loading = false }

local function urlEncode(text)
	return (text:gsub("[^%w%-%.%_%~]", function(c) return string.format("%%%02X", c:byte()) end))
end

function trade.fetchLeagues()
	if leagues.list or leagues.loading then
		return
	end
	leagues.loading = true
	local api = "https://www.pathofexile.com/api/" .. (IS_POE2 and "trade2" or "trade") .. "/data/leagues"
	launch:DownloadPage(api, function(response, errMsg)
		leagues.loading = false
		local data = not errMsg and dkjson.decode(response.body)
		local list = { }
		for _, league in ipairs(data and data.result or { }) do
			if league.realm == REALM then
				table.insert(list, league.id)
			end
		end
		leagues.list = #list > 0 and list or { "Standard" }
		leagues.error = errMsg
	end)
end

local MOD_SOURCES = {
	{ field = "enchantModLines", type = "enchant" },
	{ field = "implicitModLines", type = "implicit" },
	{ field = "explicitModLines", type = "explicit" },
	{ field = "scourgeModLines", type = "scourge" },
}

local function modSources(item)
	local sources = { }
	for _, source in ipairs(MOD_SOURCES) do
		table.insert(sources, { list = item[source.field], type = source.type })
	end
	return sources
end

local function outputScore(output)
	return minions.totalDamage(output), output.TotalEHP or 0
end

local function cappedElements(output)
	local capped = { }
	for _, element in ipairs({ "Fire", "Cold", "Lightning" }) do
		capped[element] = (output[element .. "ResistOverCap"] or 0) > 0 or (output[element .. "Resist"] or 0) >= 75
	end
	return capped
end

-- The item without the lines of one trade entry.
local function withoutEntry(item, entry)
	local copy = theme.newControl("Item", item:BuildRaw())
	local remove = { }
	for _, line in ipairs(entry.formattedLines) do
		remove[line] = true
	end
	for _, source in ipairs(MOD_SOURCES) do
		local list = copy[source.field]
		if source.type == entry.type and list then
			for index = #list, 1, -1 do
				if remove[itemLib.formatModLine(list[index]) or ""] then
					table.remove(list, index)
				end
			end
		end
	end
	copy:BuildAndParseRaw()
	return copy
end

-- What the search weighs: damage, survival (effective hit pool), or whichever the build
-- loses more of.
local FOCUSES = { { id = "damage", label = "Damage" }, { id = "balanced", label = "Balanced" }, { id = "survival", label = "Survival" } }

local function lossLabel(loss, what)
	return string.format("-%d%% %s", math.floor(loss * 100 + 0.5), what)
end

-- Weight and label of a measured entry for a focus. A resistance falling off its cap always
-- comes first: it is a hard requirement, whatever the search weighs.
local function weighEntry(entry, focus)
	local losses = entry.losses
	local damage = focus == "survival" and 0 or losses.damage
	local defense = focus == "damage" and 0 or losses.defense
	if losses.uncapped then
		entry.impact, entry.weight = losses.uncapped:lower() .. " resistance drops below cap", 1
	elseif damage >= defense and damage >= 0.005 then
		entry.impact, entry.weight = lossLabel(damage, "damage"), damage
	elseif defense >= 0.005 then
		entry.impact, entry.weight = lossLabel(defense, "defense"), defense
	else
		entry.impact, entry.weight = "no effect on your build", 0
	end
	entry.matters = entry.weight >= MATTERS
	entry.checked = entry.matters
end

-- Re-weighs the measured entries for a focus and orders them; the ones PoB can't calculate
-- stay first (the player's call).
local function applyFocus(entries, focus)
	for _, entry in ipairs(entries) do
		if entry.losses then
			weighEntry(entry, focus)
		end
	end
	table.sort(entries, function(a, b)
		if (a.unmeasured or false) ~= (b.unmeasured or false) then
			return a.unmeasured == true
		end
		return a.weight > b.weight
	end)
end

-- Fills entry.losses by recalculating the build without each entry's mods.
local function measure(build, slotName, item, entries)
	local calcFunc, baseOutput = build.calcsTab:GetMiscCalculator()
	local baseDamage, baseDefense = outputScore(baseOutput)
	local baseCapped = cappedElements(baseOutput)
	for _, entry in ipairs(entries) do
		local ok, output = pcall(function()
			return calcFunc({ repSlotName = slotName, repItem = withoutEntry(item, entry) })
		end)
		if ok and output then
			local damage, defense = outputScore(output)
			local uncapped
			for element, capped in pairs(cappedElements(output)) do
				if baseCapped[element] and not capped then
					uncapped = element
				end
			end
			entry.losses = {
				damage = baseDamage > 0 and 1 - damage / baseDamage or 0,
				defense = baseDefense > 0 and 1 - defense / baseDefense or 0,
				uncapped = uncapped,
			}
		else
			entry.impact, entry.weight, entry.matters, entry.checked = "could not measure", 0, false, false
		end
	end
end

local function largestLinkGroup(item)
	local groups, largest = { }, 0
	for _, socket in ipairs(item.sockets or { }) do
		groups[socket.group] = (groups[socket.group] or 0) + 1
		largest = math.max(largest, groups[socket.group])
	end
	return largest
end

-- Lines PoB has no trade id for (charm mods PoB doesn't support...): found by their text in
-- the trade site's own stat list, once it has loaded. Numbers become "#".
local function resolveByText(entry)
	if #entry.tradeIds > 0 or not statIndex.byText then
		return
	end
	local values = { }
	local function addValue(number)
		table.insert(values, tonumber(number))
		return "#"
	end
	-- A roll range ("(10-20)", a unique line not rolled yet) is one "#": any roll will do, so its
	-- low end is the value.
	local text = StripEscapes(entry.formattedLines[1]):gsub("%((%d+%.?%d*)%-%d+%.?%d*%)", addValue):gsub("%d+%.?%d*", addValue)
	local stat, invert = trade.stat(entry.type, text), false
	if not stat then
		-- The site only has the "increased" / "more" side: "30% reduced" is "-30% increased".
		local opposite = text:gsub("reduced", "increased"):gsub("less", "more")
		stat, invert = opposite ~= text and trade.stat(entry.type, opposite), true
	end
	if stat then
		entry.tradeIds, entry.invert = { stat.id }, invert
		entry.value = #values > 0 and (values[1] + values[#values]) / 2 or nil
	end
end

-- An entry the trade site has no stat for: shown, but it can't be searched for.
local function unsearchable(entry)
	return #entry.tradeIds == 0 and statIndex.byText ~= nil
end

-- The text PoB's trade entries carry for each line PoB can't read ("Not supported in PoB yet").
local function unsupportedTexts(item)
	local texts = { }
	for _, source in ipairs(MOD_SOURCES) do
		for _, modLine in ipairs(item[source.field] or { }) do
			if modLine.extra then
				local copy = copyTable(modLine)
				copy.extra = nil
				texts[itemLib.formatModLine(copy) or ""] = true
			end
		end
	end
	return texts
end

function trade.open(build, slotName, item)
	trade.fetchLeagues()
	trade.fetchStats()
	local isUnique = item.rarity == "UNIQUE" or item.rarity == "RELIC"
	local unsupported = unsupportedTexts(item)
	local entries, unmeasured = { }, { }
	for _, entry in ipairs(buySimilar.addModEntries(item, modSources(item))) do
		resolveByText(entry)
		if unsupported[entry.formattedLines[1]] or #entry.tradeIds == 0 then
			-- PoB can't weigh it (some charm lines...), so it is the player's call: listed first
			-- and searched for.
			entry.impact, entry.weight, entry.matters, entry.checked, entry.unmeasured = "PoB doesn't calculate it", 0, true, true, true
			table.insert(unmeasured, entry)
		else
			table.insert(entries, entry)
		end
	end
	measure(build, slotName, item, entries)
	for _, entry in ipairs(unmeasured) do
		table.insert(entries, entry)
	end
	applyFocus(entries, "balanced")
	local category, categoryLabel = tradeHelpers.getTradeCategory(slotName, item)
	local bases = { { label = item.baseName, exact = true } }
	if isUnique then
		bases = { { label = item.title or item.name, unique = true } }
	elseif category then
		table.insert(bases, { label = "Any " .. (categoryLabel or category):lower(), category = category })
	end
	local links = (not IS_POE2) and largestLinkGroup(item) or 0
	return {
		build = build,
		slotName = slotName,
		item = item,
		entries = entries,
		bases = bases,
		baseIndex = 1,
		category = category,
		links = links >= 5 and links or nil,
		requireLinks = links >= 5,
		strictness = 80,
		focus = "balanced",
	}
end

function trade.setFocus(state, focus)
	state.focus = focus
	applyFocus(state.entries, focus)
end

-- Item text for each listing of a fetch response ({ id = text }), written by PoB's own trade
-- code (TradeQueryRequests:FetchResultBlock), for both games: the response we already have
-- goes straight to the callback PoB's fetch queue would call.
function trade.itemTexts(body)
	local texts = { }
	local ok, requests = pcall(theme.newControl, "TradeQueryRequests")
	if not ok or not requests then
		return texts
	end
	requests:FetchResultBlock("", function(items)
		for _, entry in ipairs(items or { }) do
			if entry.id and entry.item_string then
				texts[entry.id] = entry.item_string
			end
		end
	end)
	local queued = table.remove(requests.requestQueue.fetch)
	if queued then
		pcall(queued.callback, body)
	end
	return texts
end

-- What a listing changes on the build, measured one listing per frame: { item, parts } or false.
local function listingImpact(state, index)
	local prices = state.prices
	if prices.impacts[index] ~= nil then
		return prices.impacts[index]
	end
	if prices.measuredFrame == GetTime() then
		return nil
	end
	prices.measuredFrame = GetTime()
	local raw = prices.raws and prices.raws[index]
	local ok, item = pcall(theme.newControl, "Item", raw)
	if not raw or not ok or not item or not item.base then
		prices.impacts[index] = false
		return false
	end
	local calcFunc, base = state.build.calcsTab:GetMiscCalculator()
	local measured, output = pcall(calcFunc, jewelPreview.override(state.build, state.slotName, item))
	prices.impacts[index] = measured and output and { item = item, parts = trial.compare(base, output) } or false
	return prices.impacts[index]
end

-- The value a mod must at least have: set by hand, or the strictness share of this item's roll.
function trade.minimum(entry, strictness)
	if entry.minOverride then
		return entry.minOverride
	end
	-- Rounded, not truncated: 80% of a +2 gem level mod must stay 2, not become 1. Values with
	-- decimals ("0.2 Charges per Second") keep one, or the minimum would be 0.
	local min = entry.value * strictness / 100
	local scale = entry.value % 1 ~= 0 and 10 or 1
	min = min * scale
	return (min >= 0 and math.floor(min + 0.5) or math.ceil(min - 0.5)) / scale
end

local function filterFor(entry, strictness)
	local filter = { id = entry.tradeIds[1] }
	if entry.isOption then
		filter.value = { option = entry.value }
	elseif entry.value then
		local min = trade.minimum(entry, strictness)
		filter.value = entry.invert and { max = -min } or { min = min }
	end
	return filter
end

function trade.query(state)
	-- Searches built elsewhere (cluster and timeless jewels) bring their own query.
	if state.customQuery then
		return state.customQuery
	end
	local query = { status = { option = LISTING_STATUS }, stats = { { type = "and", filters = { } } } }
	local filters = { }
	local base = state.bases[state.baseIndex]
	if base.unique then
		query.name = (state.item.title or state.item.name):gsub("^Foulborn%s+", "")
		query.type = state.item.baseName
	elseif base.exact then
		query.type = state.item.baseName
	elseif base.category then
		filters.type_filters = { filters = { category = { option = base.category } } }
	end
	if state.links and state.requireLinks then
		filters.socket_filters = { filters = { links = { min = state.links } } }
	end
	for _, entry in ipairs(state.entries) do
		resolveByText(entry)
		if entry.checked and #entry.tradeIds > 0 then
			if #entry.tradeIds == 1 then
				table.insert(query.stats[1].filters, filterFor(entry, state.strictness))
			else
				local count = { type = "count", value = { min = 1 }, filters = { } }
				for _, id in ipairs(entry.tradeIds) do
					table.insert(count.filters, filterFor({ tradeIds = { id }, value = entry.value, invert = entry.invert, isOption = entry.isOption, minOverride = entry.minOverride }, state.strictness))
				end
				table.insert(query.stats, count)
			end
		end
	end
	if next(filters) then
		query.filters = filters
	end
	return { query = query, sort = { price = "asc" } }
end

function trade.leagueList()
	return leagues.list or { "Standard" }
end

-- The trade site's stat list, indexed by text ("Adds # Passive Skills"), fetched once.

function trade.fetchStats()
	if statIndex.byText or statIndex.loading then
		return
	end
	statIndex.loading = true
	local api = "https://www.pathofexile.com/api/" .. (IS_POE2 and "trade2" or "trade") .. "/data/stats"
	launch:DownloadPage(api, function(response, errMsg)
		statIndex.loading = false
		local data = not errMsg and response and dkjson.decode(response.body)
		local byText = { }
		for _, group in ipairs(data and data.result or { }) do
			for _, entry in ipairs(group.entries or { }) do
				local key = (entry.type or "") .. "|" .. (entry.text or "")
				byText[key] = byText[key] or entry
			end
		end
		statIndex.byText = next(byText) and byText or nil
		statIndex.error = errMsg or (not statIndex.byText and "no stats returned")
	end)
end

-- A trade stat by type ("explicit", "enchant"...) and text, or nil (also while loading).
function trade.stat(statType, text)
	return statIndex.byText and statIndex.byText[statType .. "|" .. text]
end

function trade.statsReady()
	return statIndex.byText ~= nil, statIndex.error
end

-- One league for every search in the app; the trade site's first (the current league) until
-- one is picked.
local pickedLeague

function trade.league()
	local list = leagues.list or { "Standard" }
	for _, name in ipairs(list) do
		if name == pickedLeague then
			return name
		end
	end
	return list[1]
end

function trade.setLeague(name)
	pickedLeague = name
end

-- Registers the search with the trade API and calls back with the result page URL. Search
-- state embedded in the URL path is rejected by the site ("search is no longer valid").
function trade.search(state, callback)
	local game = IS_POE2 and "trade2" or "trade"
	local realmPath = IS_POE2 and "/poe2" or ""
	local league = urlEncode(trade.league(state)):gsub("%%20", "+")
	local api = "https://www.pathofexile.com/api/" .. game .. "/search" .. realmPath .. "/" .. league
	launch:DownloadPage(api, function(response, errMsg)
		local data = response and response.body and dkjson.decode(response.body)
		if data and data.id then
			callback("https://www.pathofexile.com/" .. game .. "/search" .. realmPath .. "/" .. league .. "/" .. data.id, nil, data)
		else
			local apiError = data and data.error and data.error.message
			callback(nil, apiError or errMsg or "no search id returned")
		end
	end, { header = "Content-Type: application/json", body = dkjson.encode(trade.query(state)) })
end

local PRICES_SHOWN = 10

local function formatPrice(price)
	if type(price) ~= "table" or not price.amount then
		return "no price"
	end
	local amount = price.amount == math.floor(price.amount) and string.format("%d", price.amount) or string.format("%.1f", price.amount)
	return amount .. " " .. tostring(price.currency)
end

-- Searches, then fetches the cheapest listings. Sets state.prices = { total, list, url } or
-- state.prices = { error }.
function trade.checkPrices(state)
	local queryJson = dkjson.encode(trade.query(state))
	state.prices = { loading = true, queryJson = queryJson }
	trade.search(state, function(url, err, data)
		if not url then
			state.prices = { error = "Search failed: " .. tostring(err) }
			return
		end
		local hashes = { }
		for index = 1, math.min(PRICES_SHOWN, #(data.result or { })) do
			table.insert(hashes, data.result[index])
		end
		if #hashes == 0 then
			state.prices = { total = 0, list = { }, url = url, queryJson = queryJson }
			return
		end
		local game = IS_POE2 and "trade2" or "trade"
		local fetchUrl = "https://www.pathofexile.com/api/" .. game .. "/fetch/" .. table.concat(hashes, ",") .. "?query=" .. data.id
		launch:DownloadPage(fetchUrl, function(response, fetchErr)
			local listings = response and response.body and dkjson.decode(response.body)
			if not (listings and listings.result) then
				state.prices = { error = "Could not load prices: " .. tostring(fetchErr), url = url }
				return
			end
			-- Prices as text, each listing's item (trade JSON) and its item text as PoB writes it.
			local texts = trade.itemTexts(response.body)
			local list, items, raws = { }, { }, { }
			for index, listing in ipairs(listings.result) do
				table.insert(list, formatPrice(listing.listing and listing.listing.price))
				items[index] = listing.item or { }
				raws[index] = texts[listing.id]
			end
			state.prices = { total = data.total or #list, list = list, items = items, raws = raws, impacts = { }, url = url, queryJson = queryJson }
		end)
	end)
end

-- Currency-like items (PoE2 runes, soul cores...) are sold on the bulk exchange, not as items:
-- their exchange ids come from the trade site's static data, fetched once.
local exchangeIds = { }

local function withExchangeId(name, callback)
	if exchangeIds.byName then
		return callback(exchangeIds.byName[name])
	end
	local game = IS_POE2 and "trade2" or "trade"
	launch:DownloadPage("https://www.pathofexile.com/api/" .. game .. "/data/static", function(response, errMsg)
		local data = not errMsg and response and dkjson.decode(response.body)
		if data and data.result then
			exchangeIds.byName = { }
			for _, category in ipairs(data.result) do
				for _, entry in ipairs(category.entries or { }) do
					if entry.text and entry.id then
						exchangeIds.byName[entry.text] = entry.id
					end
				end
			end
		end
		callback(exchangeIds.byName and exchangeIds.byName[name])
	end)
end

local EXCHANGE_PAY_WITH = { "exalted", "divine", "chaos" }


local function exchangeSearch(state, id, status, callback)
	local game = IS_POE2 and "trade2" or "trade"
	local realmPath = IS_POE2 and "/poe2" or ""
	local league = urlEncode(trade.league(state)):gsub("%%20", "+")
	local api = "https://www.pathofexile.com/api/" .. game .. "/exchange" .. realmPath .. "/" .. league
	local query = { query = { status = { option = status }, have = EXCHANGE_PAY_WITH, want = { id } }, sort = { have = "asc" }, engine = "new" }
	launch:DownloadPage(api, function(response, errMsg)
		local data = response and response.body and dkjson.decode(response.body)
		local url = "https://www.pathofexile.com/" .. game .. "/exchange" .. realmPath .. "/" .. league .. (data and data.id and ("/" .. data.id) or "")
		callback(data, errMsg, url)
	end, { header = "Content-Type: application/json", body = dkjson.encode(query) })
end

-- Opens the bulk exchange's search for an item name (PoE2 runes, soul cores). The exchange
-- search needs the API; when it fails, the item search with the name in the link (?q=).
function trade.openExchange(name)
	local state = { }
	local function fallback()
		state.customQuery = { query = { status = { option = "any" }, type = name }, sort = { price = "asc" } }
		OpenURL(trade.url(state))
	end
	withExchangeId(name, function(id)
		if not id then
			return fallback()
		end
		exchangeSearch(state, id, "online", function(data, _, url)
			if data and data.id then
				OpenURL(url)
			else
				fallback()
			end
		end)
	end)
end

-- A link that carries the query itself (?q=), so the site opens it without the search API.
-- Not PoB's gzipped-path link: the site rejects those (see trade.search).
function trade.url(state)
	local json = dkjson.encode(trade.query(state))
	local league = urlEncode(trade.league(state)):gsub("%%20", "+")
	local path = IS_POE2 and "trade2/search/poe2/" or "trade/search/"
	return "https://www.pathofexile.com/" .. path .. league .. "?q=" .. urlEncode(json)
end

-- The search's link for Open / Copy, right away: the one Check prices got (same query), else
-- the ?q= link. No API call, so a slow or rate-limited API never leaves you without a link.
function trade.link(state, callback)
	local prices = state.prices
	if prices and prices.url and prices.queryJson == dkjson.encode(trade.query(state)) then
		return callback(prices.url)
	end
	callback(trade.url(state))
end

-- Drawing ------------------------------------------------------------------------------------

local function chip(buttons, x, y, label, selected, onClick)
	local w, h = ui.buttonWidth(label), theme.metrics.button
	ui.drawButton(x, y, w, h, label, { active = selected })
	table.insert(buttons, { x = x, y = y, w = w, h = h, onClick = onClick })
	return x + w + 8
end

local checkbox = ui.drawCheck

local function itemLines(item)
	local groups = { }
	for _, source in ipairs(MOD_SOURCES) do
		local lines = { }
		for _, modLine in ipairs(item[source.field] or { }) do
			if item:CheckModLineVariant(modLine) then
				local formatted = itemLib.formatModLine(modLine)
				if formatted then
					table.insert(lines, formatted)
				end
			end
		end
		if #lines > 0 then
			table.insert(groups, lines)
		end
	end
	return groups
end

-- Every mod line of an item as this dialog shows them (the global finder searches them).
function trade.modLines(item)
	local lines = { }
	for _, group in ipairs(itemLines(item)) do
		for _, line in ipairs(group) do
			table.insert(lines, line)
		end
	end
	return lines
end

local function drawItemCard(item, x, y, w)
	local nameColor = tradeHelpers.getRarityColor(item)
	local groups = itemLines(item)
	local wrapped = { }
	for _, lines in ipairs(groups) do
		local group = { }
		for _, line in ipairs(lines) do
			for _, part in ipairs(theme.wrap(fontSize.body, "UI", line, w - 32)) do
				table.insert(group, part)
			end
		end
		table.insert(wrapped, group)
	end
	local height = 76
	for _, group in ipairs(wrapped) do
		height = height + #group * 20 + 17
	end
	SetDrawLayer(nil, 1)
	theme.box(x, y, w, height, colors.panel, colors.accentBorder, 10)
	theme.rect(x + 1, y + 1, w - 2, 62, colors.accentFill, 9)
	SetDrawLayer(nil, 2)
	theme.text(x + w / 2, y + 14, fontSize.title, "UI BOLD", colors.text, nameColor .. (item.title or item.name or ""):upper(), "CENTER_X")
	theme.text(x + w / 2, y + 38, fontSize.body, "UI", colors.muted, item.baseName or "", "CENTER_X")
	local cy = y + 76
	for _, group in ipairs(wrapped) do
		for _, line in ipairs(group) do
			theme.text(x + w / 2, cy, fontSize.body, "UI", colors.link, line, "CENTER_X")
			cy = cy + 20
		end
		cy = cy + 8
		theme.rect(x + 24, cy, w - 48, 1, colors.divider)
		cy = cy + 9
	end
	return y + height
end

-- One listing: its price, what it changes on your build, and Try (equip it for real).
local function drawListing(state, buttons, index, price, x, y, width)
	theme.text(x, y, fontSize.body, "UI BOLD", colors.accentText, price)
	local impact = listingImpact(state, index)
	local tryW = ui.buttonWidth("Try")
	local textX, textW = x + 100, width - 100 - tryW - 10
	local height = 22
	if impact == nil then
		theme.text(textX, y + 1, fontSize.body, "UI", colors.faint, "measuring...")
	elseif not impact then
		theme.text(textX, y + 1, fontSize.body, "UI", colors.faint, "can't be read")
	elseif #impact.parts == 0 then
		theme.text(textX, y + 1, fontSize.body, "UI", colors.faint, "no change to your numbers")
	else
		local cx, cy = textX, y + 1
		for _, part in ipairs(impact.parts) do
			local w = theme.width(fontSize.body, "UI BOLD", part.label) + 12
			if cx + w > textX + textW then
				cx, cy = textX, cy + 18
			end
			theme.text(cx, cy, fontSize.body, "UI BOLD", part.good and colors.good or colors.bad, part.label)
			cx = cx + w
		end
		height = cy - y + 22
	end
	if impact then
		local bx = x + width - tryW
		ui.drawButton(bx, y - 3, tryW, theme.metrics.buttonCompact, "Try")
		table.insert(buttons, { x = bx, y = y - 3, w = tryW, h = 24, onClick = function()
			trial.equip(state.build, state.slotName, impact.item, price .. " " .. (impact.item.title or impact.item.name or "item"))
			state.closed = true
		end })
	end
	return y + height + 6
end

-- Draws the dialog over the whole screen; returns buttons (screen space, onClick handlers).
function trade.draw(state, screenW, screenH)
	local buttons = { }
	SetViewport()
	SetDrawLayer(50, 0)
	theme.fill(colors.scrim, 0.78)
	DrawImage(nil, 0, 0, screenW, screenH)
	table.insert(buttons, { x = 0, y = 0, w = screenW, h = screenH, onClick = function() end, backdrop = true })

	local w = math.min(1120, screenW - 64)
	local x = math.floor((screenW - w) / 2)
	local y = 32
	local h = screenH - 64
	local dialogBottom = y + h - 16
	SetDrawLayer(50, 1)
	theme.box(x, y, w, h, colors.panel, colors.control, theme.radius.dialog)
	theme.rect(x + 1, y + 1, w - 2, 68, colors.chrome, theme.radius.dialog - 1)
	theme.rect(x + 1, y + 60, w - 2, 9, colors.chrome)
	theme.rect(x + 1, y + 69, w - 2, 1, colors.line)
	SetDrawLayer(50, 2)
	theme.text(x + 24, y + 14, fontSize.title, "UI BOLD", colors.text, "Find a similar item on trade")
	theme.text(x + 24, y + 42, fontSize.body, "UI", colors.muted, state.slotName .. ", " .. (state.item.title or state.item.name or ""))
	local closeLabel = "Close"
	local closeW = ui.buttonWidth(closeLabel)
	local closeX = x + w - 24 - closeW
	ui.drawButton(closeX, y + 19, closeW, theme.metrics.button, closeLabel)
	table.insert(buttons, { x = closeX, y = y + 19, w = closeW, h = theme.metrics.button, onClick = function() state.closed = true end })

	local cardW = math.min(380, math.floor(w * 0.36))
	local leftX, leftW = x + 24, w - cardW - 72
	local cy = y + 92

	theme.text(leftX, cy, fontSize.heading, "UI BOLD", colors.text, "Item base")
	cy = cy + 28
	local cx = leftX
	for index, base in ipairs(state.bases) do
		cx = chip(buttons, cx, cy, base.label, state.baseIndex == index, function() state.baseIndex = index end)
	end
	if state.links then
		cx = chip(buttons, cx + 12, cy, "Any links", not state.requireLinks, function() state.requireLinks = false end)
		chip(buttons, cx, cy, state.links .. " linked", state.requireLinks, function() state.requireLinks = true end)
	end
	cy = cy + 52

	theme.text(leftX, cy, fontSize.heading, "UI BOLD", colors.text, "What your build needs from it")
	local focusW = 0
	for _, focus in ipairs(FOCUSES) do
		focusW = focusW + ui.buttonWidth(focus.label) + 8
	end
	cx = leftX + leftW - focusW + 8
	for _, focus in ipairs(FOCUSES) do
		cx = chip(buttons, cx, cy - 6, focus.label, state.focus == focus.id, function() trade.setFocus(state, focus.id) end)
	end
	cy = cy + 24
	theme.text(leftX, cy, fontSize.body, "UI", colors.muted, "Ordered by what your build loses without each one. Click to include or leave out.")
	cy = cy + 30
	local shownSecondary = false
	for _, entry in ipairs(state.entries) do
		if not entry.matters and not shownSecondary then
			shownSecondary = true
			cy = cy + 6
			theme.text(leftX, cy, fontSize.body, "UI", colors.muted, "Barely matters for your build. Leave these out to find it cheaper.")
			cy = cy + 26
		end
		local rowH = 38
		SetDrawLayer(50, 1)
		if entry.matters then
			theme.box(leftX, cy, leftW, rowH, colors.tile, colors.control, theme.radius.tile)
		else
			theme.box(leftX, cy, leftW, rowH, colors.panel, colors.line, theme.radius.tile)
		end
		SetDrawLayer(50, 2)
		checkbox(leftX + 12, cy + 10, entry.checked)
		local impactW, minW = 200, 112
		local textW = leftW - 44 - impactW - minW
		local label = entry.formattedLines[1]
		while theme.width(fontSize.body, "UI", label) > textW and #label > 4 do
			label = label:sub(1, -6) .. "..."
		end
		resolveByText(entry)
		if unsearchable(entry) then
			entry.checked, entry.impact = false, "not searchable on the trade site"
		end
		theme.text(leftX + 42, cy + 10, fontSize.body, "UI", entry.checked and colors.link or colors.faint, label)
		local impactColor = entry.matters and ((entry.unmeasured or entry.impact:find("resistance")) and colors.warn or colors.bad) or colors.faint
		theme.text(leftX + leftW - 14, cy + 10, fontSize.body, entry.matters and "UI BOLD" or "UI", impactColor, entry.impact, "RIGHT_X")
		table.insert(buttons, { x = leftX, y = cy, w = leftW, h = rowH, onClick = function() entry.checked = not entry.checked and not unsearchable(entry) end })
		-- Minimum value with its own -/+ (added after the row so they are hit first).
		if entry.value and not entry.isOption and entry.checked then
			local mx = leftX + leftW - 14 - impactW - minW
			local step = entry.value % 1 ~= 0 and 0.1 or math.max(1, math.floor(math.abs(entry.value) * 0.05 + 0.5))
			local minimum = trade.minimum(entry, state.strictness)
			local function adjust(delta)
				return function() entry.minOverride = math.floor((trade.minimum(entry, state.strictness) + delta) * 10 + 0.5) / 10 end
			end
			for _, control in ipairs({ { mx, "-", adjust(-step) }, { mx + minW - 26, "+", adjust(step) } }) do
				ui.drawButton(control[1], cy + 9, 22, 20, control[2])
				table.insert(buttons, { x = control[1], y = cy + 9, w = 22, h = 20, onClick = control[3] })
			end
			theme.text(mx + minW / 2 - 2, cy + 10, fontSize.body, entry.minOverride and "UI BOLD" or "UI", entry.minOverride and colors.accentText or colors.text, "min " .. minimum, "CENTER_X")
		end
		cy = cy + rowH + 6
	end
	if #state.entries == 0 then
		theme.text(leftX, cy, fontSize.body, "UI", colors.muted, "None of this item's mods can be searched for on the trade site.")
		cy = cy + 24
	end

	-- Right column: the item, then how strict the search is, the league, and the actions.
	local rightX = x + w - cardW - 24
	cy = drawItemCard(state.item, rightX, y + 92, cardW) + 22
	theme.text(rightX, cy, fontSize.heading, "UI BOLD", colors.text, "Ask for at least")
	theme.text(rightX + cardW, cy, fontSize.heading, "UI BOLD", colors.accentText, state.strictness .. "% of each value", "RIGHT_X")
	cy = cy + 28
	cx = rightX
	for _, percent in ipairs({ 60, 70, 80, 90, 100 }) do
		cx = chip(buttons, cx, cy, percent .. "%", state.strictness == percent, function() state.strictness = percent end)
	end
	cy = cy + 38
	theme.text(rightX, cy, fontSize.body, "UI", colors.faint, "Lower finds more and cheaper items.")
	cy = cy + 30

	theme.text(rightX, cy, fontSize.heading, "UI BOLD", colors.text, "League")
	cy = cy + 28
	if leagues.list then
		cx = rightX
		for index = 1, math.min(MAX_LEAGUES, #leagues.list) do
			local label = leagues.list[index]
			if cx > rightX and cx + theme.width(fontSize.body, "UI", label) + 28 > rightX + cardW then
				cx, cy = rightX, cy + 40
			end
			cx = chip(buttons, cx, cy, label, trade.league() == label, function() trade.setLeague(label) end)
		end
	else
		theme.text(rightX, cy + 8, fontSize.body, "UI", colors.muted, "Loading leagues...")
	end
	cy = cy + 54

	local checkLabel = state.prices and state.prices.loading and "Checking prices..." or "Check prices here"
	ui.drawButton(rightX, cy, cardW, 40, checkLabel, { primary = true })
	table.insert(buttons, { x = rightX, y = cy, w = cardW, h = 40, onClick = function()
		if not (state.prices and state.prices.loading) then
			trade.checkPrices(state)
		end
	end })
	cy = cy + 52
	local halfW = (cardW - 10) / 2
	local function openSite()
		state.message = "Opening..."
		trade.link(state, function(url)
			local openErr = OpenURL(url)
			state.message = openErr and ("Could not open the browser: " .. openErr) or "Opened in your browser."
		end)
	end
	local function copyLink()
		state.message = "Copying..."
		trade.link(state, function(url)
			Copy(url)
			state.message = "Search link copied."
		end)
	end
	for index, action in ipairs({ { "Open on the trade site", openSite }, { "Copy link", copyLink } }) do
		local bx = rightX + (index - 1) * (halfW + 10)
		ui.drawButton(bx, cy, halfW, theme.metrics.button + 4, action[1])
		table.insert(buttons, { x = bx, y = cy, w = halfW, h = theme.metrics.button + 4, onClick = action[2] })
	end
	cy = cy + 46
	if state.message then
		theme.text(rightX + cardW / 2, cy, fontSize.body, "UI", colors.muted, state.message, "CENTER_X")
		cy = cy + 20
	end
	local prices = state.prices
	if prices and not prices.loading then
		cy = cy + 4
		if prices.error then
			theme.text(rightX, cy, fontSize.body, "UI", colors.bad, prices.error)
		elseif prices.total == 0 then
			theme.text(rightX, cy, fontSize.body, "UI", colors.warn, "Nothing listed. Lower the values or leave some mods out.")
		else
			theme.text(rightX, cy, fontSize.body, "UI BOLD", colors.text, string.format("%s listed. Cheapest first, and what each does to your build:", theme.number(prices.total)))
			cy = cy + 24
			for index, price in ipairs(prices.list) do
				-- Listings that don't fit are named, not cut: the rest are on the trade site.
				if cy + 40 > dialogBottom then
					theme.text(rightX, cy, fontSize.body, "UI", colors.muted, string.format("%d more cheap ones on the trade site.", #prices.list - index + 1))
					break
				end
				cy = drawListing(state, buttons, index, price, rightX, cy, cardW)
			end
		end
	end

	SetDrawLayer(0, 0)
	-- Later buttons are on top: check them first.
	local ordered = { }
	for index = #buttons, 1, -1 do
		table.insert(ordered, buttons[index])
	end
	return ordered
end

return trade
