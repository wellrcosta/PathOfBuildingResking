-- Update notice for the Resking host itself (PoB's own content updates are handled by PoB's
-- updater). Checks GitHub's latest release once per launch and, when it is newer than this
-- build, shows a small clickable notice in the bottom-left corner that opens the release page.

local dkjson = require("dkjson")
local theme = require("reskin.theme")
local colors = theme.colors

local release = { }

local LATEST_URL = "https://api.github.com/repos/wellrcosta/PathOfBuildingResking/releases/latest"
local NOTICE_HEIGHT = 26
local MARGIN = 8

local state = { }

local function versionParts(text)
	local parts = { }
	for number in tostring(text):gmatch("%d+") do
		table.insert(parts, tonumber(number))
	end
	return parts
end

-- True when `latest` (a tag such as "v0.2.0") is a higher version than `current`.
function release.isNewer(latest, current)
	local a, b = versionParts(latest), versionParts(current)
	for index = 1, math.max(#a, #b) do
		local left, right = a[index] or 0, b[index] or 0
		if left ~= right then
			return left > right
		end
	end
	return false
end

function release.check(currentVersion)
	if state.checked or not currentVersion then
		return
	end
	state.checked = true
	launch:DownloadPage(LATEST_URL, function(response, errMsg)
		-- No release yet (404), offline or rate limited: stay quiet, PoB still works.
		local data = not errMsg and response and dkjson.decode(response.body)
		if type(data) == "table" and data.tag_name and data.html_url and release.isNewer(data.tag_name, currentVersion) then
			state.version = data.tag_name
			state.url = data.html_url
		end
	end)
end

local function noticeRect(screenHeight)
	local label = "Resking " .. state.version .. " is available. Click to download"
	local width = theme.width(13, "UI", label) + 24
	return { x = MARGIN, y = screenHeight - NOTICE_HEIGHT - MARGIN, w = width, h = NOTICE_HEIGHT }, label
end

local function isHovered(rect)
	local cursorX, cursorY = GetCursorPos()
	return cursorX >= rect.x and cursorX < rect.x + rect.w and cursorY >= rect.y and cursorY < rect.y + rect.h
end

local function isShown()
	return state.version and not state.dismissed
end

-- Before PoB handles input: a click on the notice opens the release page and is consumed.
function release.input(inputEvents, screenHeight)
	if not isShown() or not isHovered(noticeRect(screenHeight)) then
		return
	end
	for id, event in ipairs(inputEvents) do
		if event.type == "KeyDown" and event.key == "LEFTBUTTON" then
			OpenURL(state.url)
			state.dismissed = true
			inputEvents[id] = nil
			return
		end
	end
end

-- After PoB has drawn the frame, so the notice is on top.
function release.draw(screenHeight)
	if not isShown() then
		return
	end
	local rect, label = noticeRect(screenHeight)
	local hover = isHovered(rect)
	SetViewport()
	SetDrawLayer(100, 0)
	theme.box(rect.x, rect.y, rect.w, rect.h, hover and "3A2C0E" or colors.panel, colors.accent, 7)
	theme.text(rect.x + 12, rect.y + 6, 13, "UI", colors.accentText, label)
	SetDrawLayer(0, 0)
end

-- Exposed for tests.
release.state = state

return release
