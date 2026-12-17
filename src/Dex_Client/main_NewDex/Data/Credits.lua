--[[
	The people shown in the About window. Edit this to change the credits: no other code needs to change.

	Each section is a card with a Title and its People. A person is { Name, Role }, and Role can be left out.
	Highlight = true puts a section in the accent color, with bigger names, for the main credit.
]]
return {
	{
		Title = "Remade by",
		Highlight = true,
		People = {
			{
				"DrewBokman",
				"Rebuilt Dex from the ground up: the interface, themes, server view, Remote Spy, script editor, "
					.. "standalone release and Adonis plugin",
			},
			{ "Lumen", "The Luau compiler behind code execution, also made by DrewBokman" },
		},
	},
	{
		Title = "Original Dex",
		People = {
			{ "Moon", "Also known as LorekeeperZinnia. The original was never finished." },
		},
	},
	{
		Title = "Earlier work in Adonis",
		People = {
			{ "SnowyShiro", "Modified GuiToLuaAE" },
			{ "GuestDaProtogen", "Additional features, Adonis plugin" },
			{ "karl-police" },
			{ "EasternBloxxer" },
			{ "xs4u" },
			{ "Adonis contributors", "The Adonis admin system, where this Dex was first developed" },
		},
	},
}
