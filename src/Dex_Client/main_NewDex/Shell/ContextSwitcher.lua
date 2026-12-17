local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local SegmentedControl = require(script.Parent.Parent.Components.SegmentedControl)
local Theme = require(script.Parent.Parent.Theme)

local HEIGHT = 28 -- The strip the switcher sits in
local SWITCHER_WIDTH = 128
local SWITCHER_HEIGHT = 20
local BADGE_HEIGHT = 20

--- Build(scope, content, name) runs again when the view changes. Without OnSelected there is no switcher.
--- Solid puts a backing behind the switcher, for a see-through window.
return function(scope, content: Frame, options)
	local top = 0
	if options.OnSelected then
		top = HEIGHT
		if options.Solid then
			local backing = New(scope, "Frame", {
				Name = "SwitcherBacking",
				BackgroundColor3 = Theme.color("Surface"),
				Size = UDim2.new(1, 0, 0, HEIGHT),
				ZIndex = 0,
				Parent = content,
			})
			Theme.glass(scope, backing, "Surface")
		end
		local switcher = SegmentedControl(scope, {
			Choices = { "Client", "Server" },
			Value = options.Context,
			OnSelected = options.OnSelected,
			-- Small, at the top left, and narrower if the window is
			Props = {
				Name = "ContextSwitcher",
				Position = UDim2.fromOffset(8, (HEIGHT - SWITCHER_HEIGHT) / 2 - 1),
				Size = UDim2.new(1, -16, 0, SWITCHER_HEIGHT),
				Parent = content,
			},
		})
		New(scope, "UISizeConstraint", {
			MaxSize = Vector2.new(SWITCHER_WIDTH, SWITCHER_HEIGHT),
			Parent = switcher,
		})
	end

	local body = New(scope, "Frame", {
		Name = "Body",
		ClipsDescendants = true,
		Position = UDim2.fromOffset(0, top),
		Size = UDim2.new(1, 0, 1, -top),
		Parent = content,
	})
	local current
	local hasShown = false
	scope:Add(options.Context:observe(function(name)
		if current then
			current:Destroy()
		end
		current = scope:Child()
		-- Own frame so it all gets removed together
		local frame = New(current, "Frame", { Name = "View", Size = UDim2.fromScale(1, 1), Parent = body })
		local view = frame
		if not options.OnSelected and name == "Server" then
			-- Without a switcher, a strip below the view says that it shows the server
			view = New(current, "Frame", { Name = "Content", Size = UDim2.new(1, 0, 1, -BADGE_HEIGHT), Parent = frame })
			local strip = New(current, "Frame", {
				Name = "ServerBadge",
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale(0, 1),
				Size = UDim2.new(1, 0, 0, BADGE_HEIGHT),
				Parent = frame,
			})
			New(current, "Frame", {
				Name = "Divider",
				BackgroundColor3 = Theme.color("BorderSubtle"),
				BackgroundTransparency = 0,
				Size = UDim2.new(1, 0, 0, 1),
				Parent = strip,
			})
			Label(current, {
				Name = "ServerLabel",
				Position = UDim2.fromOffset(8, 0),
				Size = UDim2.new(1, -16, 1, 0),
				Text = "Server",
				TextColor3 = Theme.color("Accent"),
				TextSize = Theme.Text.Small,
				Parent = strip,
			})
		end
		options.Build(current, view, name)
		if hasShown then
			-- Comes from the side of the choice that was selected
			Motion.set(frame, { Position = UDim2.fromOffset(if name == "Server" then 24 else -24, 0) })
			Motion.to(frame, Motion.Normal, { Position = UDim2.new() })
		end
		hasShown = true
	end))
end
