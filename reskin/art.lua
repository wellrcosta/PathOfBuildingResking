-- Item art, as in the game's inventory: downloaded once per image and kept in the system's
-- cache folder (PathOfBuildingResking/ItemArt). PoE1's art comes from GGG's CDN; PoE2's from
-- poe2db's (GGG serves PoE2 art only through signed links). Which image an item uses comes from
-- RePoE (art_poe1/2.lua). Until an image is there, or without internet, callers draw PoB's slot
-- icon instead.

local art = { }

local SOURCES = {
	poe1 = { url = "https://web.poecdn.com/image/Art/2DItems/%s.png", ext = ".png" },
	poe2 = { url = "https://cdn.poe2db.tw/image/Art/2DItems/%s.webp", ext = ".webp" },
}
local MAX_DOWNLOADS = 4

local game = GetGame and GetGame() or "poe1"
local source = SOURCES[game] or SOURCES.poe1
local paths = require(game == "poe2" and "reskin.art_poe2" or "reskin.art_poe1")

-- path -> image handle, LOADING, or false (failed); absent = not tried yet.
local LOADING = "loading"
local images = { }
local queue, downloading = { }, 0

-- The system's cache folder (not PoB's user folder, shared with the official PoB).
local function cacheDir()
	local home = os.getenv("HOME")
	local base = os.getenv("LOCALAPPDATA") or os.getenv("XDG_CACHE_HOME") or (home and home .. "/.cache")
	return base and (base .. "/PathOfBuildingResking/ItemArt/" .. game .. "/") or (main.userPath .. "ItemArt/")
end

local function cacheFile(path)
	return cacheDir() .. path:gsub("[/\\]", "_") .. source.ext
end

local function loadImage(path, file)
	local handle = NewImageHandle()
	handle:Load(file)
	images[path] = handle:IsValid() and handle or false
end

local function startDownloads()
	while downloading < MAX_DOWNLOADS and #queue > 0 do
		local path = table.remove(queue, 1)
		downloading = downloading + 1
		-- Some art paths have spaces ("Malachai's BrillianceAmulet").
		launch:DownloadPage(source.url:format((path:gsub(" ", "%%20"))), function(response, errMsg)
			downloading = downloading - 1
			local body = not errMsg and response and response.body
			-- An image, not an error page: PNG or RIFF (WebP) signature.
			if body and (body:sub(2, 4) == "PNG" or body:sub(1, 4) == "RIFF") then
				local file = cacheFile(path)
				local out = io.open(file, "wb")
				if out then
					out:write(body)
					out:close()
					loadImage(path, file)
				else
					images[path] = false
				end
			else
				images[path] = false
			end
			startDownloads()
		end)
	end
end

-- The art path for an item: its unique's own art, else its base's. Foulborn uniques use the
-- unique's art.
local function pathFor(item)
	if item.rarity == "UNIQUE" or item.rarity == "RELIC" then
		-- Imported timeless jewels carry their seed in the title ("Elegant Hubris 40320; 4; ...").
		local name = (item.title or item.name or ""):gsub("^Foulborn ", ""):gsub("%s+%d+;.*$", "")
		if paths.uniques[name] then
			return paths.uniques[name]
		end
	end
	local base = item.baseName
	-- PoB names talisman variants ("Avian Twins Talisman (Cold-To-Fire)"); they share the art.
	return base and (paths.bases[base] or paths.bases[base:gsub("%s*%b()$", "")])
end

local function imageFor(path)
	if images[path] == nil then
		local file = cacheFile(path)
		local cached = io.open(file, "rb")
		if cached then
			cached:close()
			loadImage(path, file)
		else
			MakeDir(cacheDir())
			images[path] = LOADING
			table.insert(queue, path)
			startDownloads()
		end
	end
	local image = images[path]
	return image ~= LOADING and image or nil
end

-- The item's art (an image handle), or nil while it downloads or when there is none.
function art.image(item)
	local path = item and pathFor(item)
	return path and imageFor(path)
end

-- Gems newer than the art table (a new league's), learned from imported guides: name -> art
-- path, kept next to the cached images so the guide site isn't asked again.
local learned

local function learnedFile()
	return cacheDir() .. "learned_gems.txt"
end

local function learnedGems()
	if not learned then
		learned = { }
		local file = io.open(learnedFile(), "r")
		if file then
			for line in file:lines() do
				local name, path = line:match("^(.-)\t(.+)$")
				if name then
					learned[name] = path
				end
			end
			file:close()
		end
	end
	return learned
end

-- Remembers the art of a gem the art table doesn't have; the image itself is downloaded from
-- the usual source the first time the gem is drawn.
function art.learnGem(name, path)
	local known = name and learnedGems()[name]
	if not name or not path or paths.bases[name] or known == path then
		return
	end
	-- Sites show a blank gem until they have the art; it never replaces the real one.
	if known and path:find("BlankGem", 1, true) then
		return
	end
	learned[name] = path
	MakeDir(cacheDir())
	local file = io.open(learnedFile(), "a")
	if file then
		file:write(name, "\t", path, "\n")
		file:close()
	end
end

-- A gem's art, by name (PoE1 names its supports' items "... Support").
-- PoB renames these gems at load (Data/Uniques/Special/Generated.lua); the art keeps the base type.
local GEM_RENAMES = { ["Summon Spectre"] = "Spectre: {0}", ["Tamed Companion"] = "Companion: {0}" }

function art.gem(name)
	name = GEM_RENAMES[name] or name
	local path = name and (paths.bases[name] or paths.bases[name .. " Support"] or learnedGems()[name])
	return path and imageFor(path)
end

-- A rune's or soul core's art, by name (PoE2 sockets).
function art.rune(name)
	local path = name and paths.bases[name]
	return path and imageFor(path)
end

-- The item's art, as big as fits the slot, keeping its proportions.
function art.draw(image, x, y, w, h)
	local imageW, imageH = image:ImageSize()
	if imageW == 0 or imageH == 0 then
		return
	end
	-- PoE1 flask and skill gem art are strips of three layers (glass or setting, outline,
	-- liquid or gem): the game draws the third with the first over it. Flask strips are 1.5:1
	-- (three 1x2 frames, in a tall slot), gem strips 3:1; a 2:1 belt is a plain image.
	local ratio = imageW / imageH
	local isStrip = math.abs(ratio - 3) < 0.2 or (h > w and math.abs(ratio - 1.5) < 0.2)
	if isStrip then
		imageW = imageW / 3
	end
	local scale = math.min(w / imageW, h / imageH)
	local drawW, drawH = imageW * scale, imageH * scale
	local left, top = x + (w - drawW) / 2, y + (h - drawH) / 2
	SetDrawColor(1, 1, 1, 1)
	if isStrip then
		DrawImage(image, left, top, drawW, drawH, 2 / 3, 0, 1, 1)
		DrawImage(image, left, top, drawW, drawH, 0, 0, 1 / 3, 1)
	else
		DrawImage(image, left, top, drawW, drawH)
	end
end

return art
