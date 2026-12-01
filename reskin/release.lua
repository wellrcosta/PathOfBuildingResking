-- Updates of the app itself, through PoB's own update button and popup, so there is one update
-- for the user: PoB's files (PoB's updater) and the app's executable (src/selfupdate.rs).
-- The app checks GitHub's latest release on start and whenever "Check for Update" is clicked.
-- A newer release is downloaded in the background (a few MB); PoB's "Update Ready" button then
-- shows, its popup lists the app version above PoB's changes, and its Update button applies
-- both: PoB's files first, then the app's executable when the app restarts.
-- Installs that can't update themselves (Windows zip, AppImage) get the release page instead.

local dkjson = require("dkjson")

local release = { }

local LATEST_URL = "https://api.github.com/repos/wellrcosta/PathOfBuildingResking/releases/latest"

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

-- Download URL and digest ("sha256:...") of the asset named `name` in a GitHub release's
-- asset list.
function release.findAsset(assets, name)
	if not name or type(assets) ~= "table" then
		return nil
	end
	for _, asset in ipairs(assets) do
		if asset.name == name then
			return asset.browser_download_url, asset.digest
		end
	end
end

-- Starts the download as soon as a newer release is known; a failed start leaves the release
-- page as the way to update.
local function startDownload()
	if not state.assetUrl or not StartAppUpdate then
		return
	end
	local errMsg = StartAppUpdate(state.assetUrl, state.assetDigest)
	if errMsg then
		state.assetUrl = nil
	end
end

function release.check(currentVersion)
	if state.checking or not currentVersion then
		return
	end
	state.checking = true
	launch:DownloadPage(LATEST_URL, function(response, errMsg)
		state.checking = false
		-- No release yet (404), offline or rate limited: stay quiet, PoB still works.
		local data = not errMsg and response and dkjson.decode(response.body)
		if type(data) == "table" and data.tag_name and data.html_url and release.isNewer(data.tag_name, currentVersion) then
			state.version = data.tag_name
			state.url = data.html_url
			state.assetUrl, state.assetDigest = release.findAsset(data.assets, GetAppUpdateAsset and GetAppUpdateAsset(data.tag_name))
			startDownload()
		end
	end)
end

-- nil (no newer app), "downloading", "ready" (applied on restart) or "manual" (release page).
function release.appState()
	if not state.version then
		return nil
	elseif not state.assetUrl then
		return "manual"
	end
	local _, ready, errMsg = GetAppUpdateStatus()
	if errMsg then
		return "manual"
	end
	return ready and "ready" or "downloading"
end

local function pobUpdate()
	return launch.updateAvailable and launch.updateAvailable ~= "none" and launch.updateAvailable or nil
end

local function appOffered()
	local appState = release.appState()
	return appState == "ready" or appState == "manual"
end

-- The app's lines at the top of PoB's update popup (PoB's own changes, if any, follow).
local function appLines()
	local note = release.appState() == "ready"
		and "^7Downloaded. It is installed when the app restarts."
		or "^7Update opens the release page to download it."
	local lines = {
		{ height = 20, "^7Path of Building Resking " .. state.version .. " (the app)" },
		{ height = 14, note },
	}
	if pobUpdate() then
		table.insert(lines, { height = 12 })
		table.insert(lines, { height = 20, "^7Path of Building (builds, items and game data):" })
	end
	return lines
end

local function hookButtons()
	local controls = main.controls
	local applyShown, checkShown, checkClick = controls.applyUpdate.shown, controls.checkUpdate.shown, controls.checkUpdate.onClick
	controls.applyUpdate.shown = function()
		return applyShown() or appOffered()
	end
	controls.checkUpdate.shown = function()
		return checkShown() and not appOffered()
	end
	controls.checkUpdate.onClick = function()
		release.check(GetHostVersion())
		return checkClick()
	end
end

local function hookPopup()
	local openPopup = main.OpenUpdatePopup
	function main:OpenUpdatePopup()
		openPopup(self)
		local popup = self.popups[1]
		local changeLog = appOffered() and popup and popup.controls.changeLog
		if changeLog then
			for index, line in ipairs(appLines()) do
				table.insert(changeLog.list, index, line)
			end
		end
	end
end

-- PoB's Update button (and its "save first?" prompt) ends in launch:ApplyUpdate(mode), with
-- mode nil when only the app has an update.
local function hookApply()
	local applyUpdate = launch.ApplyUpdate
	function launch:ApplyUpdate(mode)
		local appState = release.appState()
		local pob = mode and mode ~= "none"
		if appState == "ready" then
			-- PoB's restart (or exit) then becomes: install the app, start it again.
			RequestAppUpdateRelaunch()
		elseif appState == "manual" and not pob then
			OpenURL(state.url)
			return
		end
		if pob then
			return applyUpdate(self, mode)
		elseif appState == "ready" then
			Exit()
		end
	end
end

local function announce()
	if state.announced or not appOffered() then
		return
	end
	state.announced = true
	local message = "Update Available\nPath of Building Resking " .. state.version .. " is ready\nto be installed."
	-- PoE1 has a toast module; PoE2 keeps a list of toast messages on main.
	if ToastNotification then
		ToastNotification:Add(message)
	elseif main.toastMessages then
		table.insert(main.toastMessages, message)
	end
end

function release.install()
	hookButtons()
	hookPopup()
	hookApply()
end

-- Every frame: tell the user once the app's update is ready.
function release.frame()
	announce()
end

-- Exposed for tests.
release.state = state

return release
