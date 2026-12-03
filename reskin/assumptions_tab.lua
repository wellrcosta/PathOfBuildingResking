-- The Assumptions tab (PoB's Configuration): PoB's own settings screen (bandit, pantheon,
-- skill options, combat, enemy, map mods, config sets, custom modifiers), drawn in the
-- shell's tab area.

local tab = { }

local PAD = 16

function tab.setup(build, viewportFunc)
	local configTab = build.configTab
	local classDraw = getmetatable(configTab).Draw
	configTab.Draw = function(self, _, inputEvents)
		local viewport = viewportFunc()
		local area = { x = viewport.x + PAD, y = viewport.y + PAD / 2, width = viewport.width - PAD, height = viewport.height - PAD / 2 }
		return classDraw(self, area, inputEvents)
	end
end

return tab
