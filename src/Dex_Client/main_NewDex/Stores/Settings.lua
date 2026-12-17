--!strict
-- Dex's settings. Read when needed, as they can change at any time.

local Settings = {
	Explorer = {
		Sorting = true,
		TeleportToOffset = Vector3.zero,
		ClickToSelect = false,
		AutoUpdateSearch = true,
		PartSelectionBox = true,
		GuiSelectionBox = true,
		CopyPathUseGetChildren = true,
	},
	Properties = {
		MaxConflictCheck = 50,
		ShowDeprecated = false,
		ShowHidden = false,
		NumberRounding = 3,
		ShowAttributes = true,
		MaxAttributes = 50,
	},
	ScriptEditor = {
		SuggestWhileTyping = true,
		InlineSuggestions = true, -- The suggestion shown faded after the caret, which Tab fills in
		AutoEnd = true,
		AutoCloseBrackets = true,
		AutoCloseQuotes = true,
		IndentGuides = true,
	},
}

export type Settings = typeof(Settings)

return Settings
