-- The reskin's color tokens, in one place: neutral graphite surfaces, a restrained amber
-- accent and semantic colors that read on dark backgrounds. Screens use these names, never
-- raw hex, so changing the theme means changing this file.

return {
	-- Surfaces, darkest to lightest.
	ground = "0D0F12", -- app background
	chrome = "111317", -- header, side panels
	well = "0F1115", -- inset areas: text fields, image slots
	panel = "16191F", -- cards
	tile = "1C2028", -- tiles and rows inside a card
	raised = "232831", -- hovered rows and buttons
	track = "262B33", -- empty part of bars
	line = "262B33", -- card borders
	divider = "2C313A", -- separators between sections
	control = "343A46", -- control borders
	controlHover = "4A5160",
	scrim = "05070A", -- behind dialogs

	-- Text.
	strong = "F5F6F7", -- hovered labels
	text = "E6E8EB", -- titles and values
	body = "D1D5DB", -- paragraphs
	muted = "A1A8B3", -- labels, descriptions
	faint = "8B929C", -- hints, secondary notes
	disabled = "5B616B",

	-- Highlight: active tab, selection, primary action.
	accent = "D4A853",
	accentText = "E9C46A",
	accentFill = "2A2314",
	accentBorder = "6B5526",
	onAccent = "1A1408", -- text on an accent fill

	-- States.
	good = "4ADE80",
	goodBar = "34D399",
	goodFill = "12261C",
	goodBorder = "1F5A3E",
	warn = "FBBF24",
	warnText = "FCD34D",
	warnFill = "241D0E",
	warnBorder = "5C4716",
	bad = "F87171",
	badText = "FCA5A5",
	badBar = "EF6B6B",
	badFill = "2A1518",
	badBorder = "5C242A",
	info = "7DD3FC",
	infoFill = "0F2230",
	infoBorder = "1E4A63",
	link = "7DD3FC",

	-- Damage types, as text.
	physical = "D6D3D1",
	fire = "FB923C",
	cold = "7DD3FC",
	lightning = "FACC15",
	chaos = "C084FC",
	ignite = "FB923C",
	bleed = "F87171",
	poison = "86EFAC",
	dot = "C4B5FD",

	-- Damage types, as bars (defense and mitigation).
	barPhysical = "A8A29E",
	barFire = "FB7A5A",
	barCold = "60C5FA",
	barLightning = "6D7CFF",
	barChaos = "A78BFA",
	neutralBar = "6D7CFF",

	-- Game conventions: item rarity and gem sockets.
	rarityNormal = "E6E8EB",
	rarityMagic = "8EA2FF",
	rarityRare = "FDE047",
	rarityUnique = "E0A66C",
	rarityRelic = "7FE0A8",
	-- Item mod kinds, as PoB and the game color them.
	modCrafted = "B8DAF1",
	modFractured = "A29160",
	modCustom = "5CF0BB",
	modMutated = "CD2285",
	modScourge = "FF6E25",
	modCrucible = "FFA500",
	socketR = "F87171",
	socketG = "4ADE80",
	socketB = "60A5FA",

	-- Highlighted names in notes and guides.
	noteGem = "3CC8B4",
	noteUnique = "E0904A",
	notePassive = "B4A0FF",
	noteBase = "D8D8B0",
	noteRune = "9CC8E6",
	purple = "D8B4FE",
	purpleFill = "24182E",
}
