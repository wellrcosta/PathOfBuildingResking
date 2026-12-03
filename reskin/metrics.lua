-- The reskin's sizes, in one place next to palette.lua: a small type scale, corner radii and
-- control heights. Screens use these names, never raw numbers, so every screen reads alike.

return {
	-- Text sizes (px line height). "UI" is regular, "UI BOLD" semibold.
	fontSize = {
		display = 44, -- the one headline number of a screen (Overview DPS)
		stat = 22, -- values in stat tiles
		title = 20, -- screen and column titles, item and skill names
		value = 17, -- values in detail tiles
		heading = 15, -- headings inside a screen or card (bold)
		cardTitle = 14, -- uppercase card titles (bold)
		body = 13, -- text, labels and values
		small = 12, -- notes, hints, uppercase section labels
	},
	radius = {
		control = 6, -- buttons, fields, chips
		tile = 8, -- tiles and boxes inside cards
		card = 10, -- cards
		dialog = 12, -- popovers and dialogs
	},
	-- Control heights.
	button = 30,
	buttonCompact = 24,
	check = 18,
}
