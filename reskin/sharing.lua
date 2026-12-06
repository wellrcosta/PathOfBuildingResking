-- The Import / Export tab: share this build (code or link), bring a build in (code or link,
-- as a new build, over this one, or as a comparison), and PoB's own character import from
-- your account, one click away. Importing goes through PoB's import controls, so codes and
-- links are checked and confirmed exactly as PoB does it.

local theme = require("reskin.theme")
local ui = require("reskin.ui")
local maxroll = require("reskin.maxroll")
local mobalytics = require("reskin.mobalytics")
local colors = theme.colors
local fontSize = theme.fontSize

local sharing = { }

local PAD = 24
local GAP = 20
local BACK_BAR = 44

local clicks = ui.clicks()
local state = { }

function sharing.setup(build, viewportFunc)
	local importTab = build.importTab
	local classDraw = getmetatable(importTab).Draw
	state = { build = build, classic = false }
	importTab.Draw = function(self, _, inputEvents)
		if state.classic then
			local viewport = viewportFunc()
			local area = { x = viewport.x, y = viewport.y + BACK_BAR, width = viewport.width, height = viewport.height - BACK_BAR }
			return classDraw(self, area, inputEvents)
		end
	end
end

function sharing.isClassic()
	return state.classic
end

-- Sharing ------------------------------------------------------------------------------------

local function buildCode(build)
	return (common.base64.encode(Deflate(build:SaveDB("code"))):gsub("+", "-"):gsub("/", "_"))
end

local function exportSites()
	local list = { }
	for _, site in ipairs(buildSites.websiteList) do
		if site.postUrl and site.codeOut then
			table.insert(list, site)
		end
	end
	return list
end

local function shareOn(build, site)
	state.share = { text = "Creating a " .. site.label .. " link...", busy = true }
	local subScriptId = buildSites.UploadBuild(buildCode(build), site)
	if not subScriptId then
		state.share = { text = "Could not reach " .. site.label .. ".", bad = true }
		return
	end
	launch:RegisterSubScript(subScriptId, function(pasteLink, errMsg)
		if errMsg or not pasteLink then
			state.share = { text = site.label .. ": " .. tostring(errMsg), bad = true }
			return
		end
		local link = site.codeOut .. pasteLink
		Copy(link)
		state.share = { text = "Copied: " .. link, good = true }
	end)
end

-- Importing ----------------------------------------------------------------------------------

local IMPORT_MODES = { replace = 1, new = 2, compare = 3 }

local function pasteInto(build)
	local text = Paste()
	if not text or text == "" then
		state.pasted = nil
		state.share = nil
		return
	end
	state.pasted = text:gsub("%s+", " "):sub(1, 60)
	-- Maxroll guides and planners (many have no PoB export) and Mobalytics guides are converted
	-- by the reskin.
	if maxroll.parse(text) then
		state.maxroll = { link = text, status = { text = "Maxroll build guide or planner: import it as a new build." } }
		return
	elseif mobalytics.isLink(text) then
		state.maxroll = { mobalytics = text, status = { text = "Mobalytics build guide: import it as a new build. It opens in a small browser window that closes once the guide is read." } }
		return
	end
	state.maxroll = nil
	build.importTab.controls.importCodeIn:SetText(text, true)
end

-- "Imported." or "Imported (left out, PoB doesn't know them: ...)". `skipped`: a count or names.
local function importedText(skipped)
	if type(skipped) == "table" and #skipped > 0 then
		return "Imported. Left out (PoB doesn't know them): " .. table.concat(skipped, ", ") .. "."
	elseif type(skipped) == "number" and skipped > 0 then
		return "Imported (" .. skipped .. " items PoB doesn't know were left out)."
	end
	return "Imported."
end

-- A Maxroll link (downloaded) or a Mobalytics link (read in a browser window), as a new build.
local function importGuide()
	local entry = state.maxroll
	entry.loading = true
	entry.status = { text = entry.link and "Downloading the guide's planner from Maxroll..." or "Reading the guide in the browser window..." }
	local function done(xml, nameOrError, skipped)
		entry.loading = false
		if not xml then
			entry.status = { text = nameOrError, bad = true }
			return
		end
		entry.status = { text = importedText(skipped), good = true }
		maxroll.open(xml, nameOrError)
	end
	if entry.link then
		maxroll.fetch(entry.link, done)
	else
		mobalytics.fetch(entry.mobalytics, done)
	end
end

local function importAs(build, mode)
	local controls = build.importTab.controls
	controls.importCodeMode.selIndex = IMPORT_MODES[mode]
	controls.importCodeGo.onClick()
end

-- Drawing ------------------------------------------------------------------------------------

-- `height` counts one line of description; a narrow card grows for each extra line.
-- Returns where the content starts and the card's real height.
local function card(x, y, width, height, title, text)
	local lines = theme.wrap(fontSize.body, "UI", text, width - 44)
	height = height + math.max(0, #lines - 1) * 20
	theme.box(x, y, width, height, colors.panel, colors.line, theme.radius.card)
	theme.text(x + 22, y + 18, fontSize.value, "UI BOLD", colors.text, title)
	local cy = y + 48
	for _, line in ipairs(lines) do
		theme.text(x + 22, cy, fontSize.body, "UI", colors.muted, line)
		cy = cy + 20
	end
	return cy + 10, height
end

local function statusLine(info, x, y, width)
	if not info then
		return y
	end
	local color = info.bad and colors.bad or info.good and colors.good or colors.muted
	ui.fitted(x, y, fontSize.body, "UI", color, info.text, width)
	return y + 26
end

-- Share buttons in rows that fit `width`: { label, x offset, row } each, and the row count.
local function shareLayout(labels, width)
	local placed, cx, row = { }, 0, 0
	for _, label in ipairs(labels) do
		local w = ui.buttonWidth(label)
		if cx > 0 and cx + w > width then
			cx, row = 0, row + 1
		end
		table.insert(placed, { label = label, x = cx, row = row })
		cx = cx + w + 8
	end
	return placed, row + 1
end

local SHARE_ROW_H = 38

local function drawShare(build, x, y, width)
	local sites = exportSites()
	local labels = { "Copy build code" }
	for _, site in ipairs(sites) do
		table.insert(labels, "Link on " .. site.label)
	end
	local placed, rows = shareLayout(labels, width - 44)
	local height = (state.share and 170 or 144) + (rows - 1) * SHARE_ROW_H
	local cy
	cy, height = card(x, y, width, height, "Share this build", "A build code holds the whole build: tree, items, skills and settings. Paste it in PoB, or share a link that opens it in PoB or in the browser.")
	for index, button in ipairs(placed) do
		local site = sites[index - 1]
		local onClick = site and function() shareOn(build, site) end or function()
			Copy(buildCode(build))
			state.share = { text = "Build code copied.", good = true }
		end
		ui.button(clicks, x + 22 + button.x, cy + button.row * SHARE_ROW_H, button.label, not site, onClick)
	end
	statusLine(state.share, x + 22, cy + (rows - 1) * SHARE_ROW_H + 46, width - 44)
	return y + height + GAP
end

local function drawImport(build, x, y, width)
	local importTab = build.importTab
	local ready = importTab.importCodeValid or importTab.importCodeSite
	local hasDetail = importTab.importCodeDetail and importTab.importCodeDetail ~= ""
	local height = state.maxroll and (144 + 76) or (144 + (hasDetail and 30 or 0) + (ready and 46 or 0))
	local cy
	cy, height = card(x, y, width, height, "Bring a build in", "Copy a build code or a link (pobb.in, poe.ninja, a Maxroll or Mobalytics guide...), then paste it here and choose where it goes.")
	local cx = x + 22
	ui.button(clicks, cx, cy, "Paste from clipboard", true, function() pasteInto(build) end)
	if state.pasted then
		ui.fitted(cx + ui.buttonWidth("Paste from clipboard") + 14, cy + 8, fontSize.body, "UI", colors.faint, state.pasted, width - 260)
	end
	cy = cy + 46
	if state.maxroll then
		statusLine(state.maxroll.status, cx, cy, width - 44)
		if not state.maxroll.loading then
			ui.button(clicks, cx, cy + 30, state.maxroll.link and "Import from Maxroll" or "Import from Mobalytics", true, importGuide)
		end
		return y + height + GAP
	end
	if hasDetail then
		ui.fitted(cx, cy, fontSize.body, "UI", colors.text, importTab.importCodeDetail, width - 44)
		cy = cy + 30
	end
	if ready then
		cx = cx + ui.button(clicks, cx, cy, "Open as a new build", false, function() importAs(build, "new") end) + 8
		if build.dbFileName then
			cx = cx + ui.button(clicks, cx, cy, "Replace this build", false, function() importAs(build, "replace") end) + 8
		end
		ui.button(clicks, cx, cy, "Compare with this one", false, function() importAs(build, "compare") end)
	end
	return y + height + GAP
end

local function drawCharacter(build, x, y, width)
	local height = 140
	local cy
	cy, height = card(x, y, width, height, "Import a character from your account", "Brings in the passive tree, items and skills of one of your characters. Uses PoB's own import, with your account and league.")
	ui.button(clicks, x + 22, cy, "Open character import", false, function() state.classic = true end)
	return y + height + GAP
end

local function drawBackBar(viewport)
	theme.rect(viewport.x, viewport.y, viewport.width, BACK_BAR, colors.chrome)
	theme.rect(viewport.x, viewport.y + BACK_BAR - 1, viewport.width, 1, colors.line)
	local w = ui.button(clicks, viewport.x + 20, viewport.y + 6, "< Back to import / export", false, function() state.classic = false end)
	theme.text(viewport.x + 36 + w, viewport.y + 14, fontSize.body, "UI", colors.muted, "PoB's import screen: character import from your account, and the original code tools.")
end

function sharing.draw(build, viewport)
	if state.build ~= build then
		return
	end
	clicks:reset()
	SetDrawLayer(1, 0)
	if state.classic then
		drawBackBar(viewport)
		SetDrawLayer(5, 0)
		return
	end
	theme.rect(viewport.x, viewport.y, viewport.width, viewport.height, colors.ground)
	SetDrawLayer(1, 1)
	local width = math.min(viewport.width - PAD * 2, 900)
	local x, y = viewport.x + PAD, viewport.y + PAD
	theme.text(x, y, fontSize.title, "UI BOLD", colors.text, "Import / Export")
	y = y + 44
	y = drawShare(build, x, y, width)
	y = drawImport(build, x, y, width)
	drawCharacter(build, x, y, width)
	SetDrawLayer(5, 0)
end

function sharing.input(build, inputEvents)
	if state.build ~= build then
		return
	end
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			-- Only clicks on the reskin's own buttons are taken; the rest reach PoB (toasts...).
			if clicks:click() then
				inputEvents[id] = nil
			end
		elseif not state.classic and event.type == "KeyDown" and event.key == "v" and IsKeyDown("CTRL") then
			pasteInto(build)
			inputEvents[id] = nil
		end
	end
end

return sharing
