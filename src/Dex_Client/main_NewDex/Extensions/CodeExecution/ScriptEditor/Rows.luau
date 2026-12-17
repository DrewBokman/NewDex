local Dex = script:FindFirstAncestor("main_NewDex")

local Colors = require(script.Parent.Parent.Colors)
local Corner = require(Dex.Components.Corner)
local IconButton = require(Dex.Components.IconButton)
local Interaction = require(Dex.Components.Interaction)
local Label = require(Dex.Components.Label)
local New = require(Dex.Core.New)
local Theme = require(Dex.Theme)

local SEVERITY_SYMBOLS = { Error = "●", Warning = "▲", Info = "ℹ" }

local Rows = {}

--- A saved script. Context: Current (a state of { Name }), OnOpened(entry) and OnRun(entry).
function Rows.Script(scope, item, container, context)
	local button = New(scope, "TextButton", {
		Name = "ScriptRow",
		Size = UDim2.new(1, 0, 1, -2),
		Parent = container,
		On = {
			Activated = function()
				context.OnOpened(item:get())
			end,
		},
	})
	Corner(scope, button, "Small")
	Interaction(scope, button)
	-- The script being edited
	local highlight = New(scope, "Frame", {
		Name = "Highlight",
		BackgroundColor3 = Theme.color("Selected"),
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 0,
		Parent = button,
	})
	Corner(scope, highlight, "Small")
	local name = Label(scope, {
		Name = "ScriptName",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -40, 1, 0),
		Parent = button,
	})
	IconButton(scope, {
		OnActivated = function()
			context.OnRun(item:get())
		end,
		Props = {
			Name = "RunButton",
			Position = UDim2.new(1, -26, 0, 1),
			Size = UDim2.fromOffset(22, 22),
			Text = "▶",
			Parent = button,
		},
	})

	local function paint()
		local entry = item:get()
		if entry then
			name.Text = entry.Name
			highlight.Visible = context.Current:get().Name == entry.Name
		end
	end
	scope:Add(item:onChange(paint))
	scope:Add(context.Current:onChange(paint))
end

--- A problem with the code. Context: OnSelected(problem).
function Rows.Problem(scope, item, container, context)
	local button = New(scope, "TextButton", {
		Name = "ProblemRow",
		Size = UDim2.fromScale(1, 1),
		Parent = container,
		On = {
			Activated = function()
				context.OnSelected(item:get())
			end,
		},
	})
	Interaction(scope, button)
	local symbol = Label(scope, {
		Name = "Severity",
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(0, 14, 1, 0),
		TextSize = Theme.Text.Small,
		Parent = button,
	})
	local place = Label(scope, {
		Name = "Location",
		Font = Enum.Font.Code,
		Position = UDim2.fromOffset(24, 0),
		Size = UDim2.new(0, 70, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		Parent = button,
	})
	local message = Label(scope, {
		Name = "Message",
		Position = UDim2.fromOffset(96, 0),
		Size = UDim2.new(1, -104, 1, 0),
		TextSize = Theme.Text.Small,
		Parent = button,
	})

	local function paint()
		local problem = item:get()
		if problem then
			symbol.Text = SEVERITY_SYMBOLS[problem.Severity] or "•"
			symbol.TextColor3 = Theme.color(Colors.Severity[problem.Severity] or "Info"):get()
			place.Text = `{problem.Line}:{problem.Column}`
			message.Text = if problem.FromCompiler then `{problem.Message} (compiler)` else problem.Message
		end
	end
	scope:Add(item:onChange(paint))
	scope:Add(Theme.Mode:onChange(paint))
end

return Rows
