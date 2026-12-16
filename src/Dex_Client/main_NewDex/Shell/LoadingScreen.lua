local Corner = require(script.Parent.Parent.Components.Corner)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

--- Returns setProgress(text, progress), close(), and fail(text), which shows why Dex couldn't start
return function(scope, parent: Instance, version: string)
	local gui = New(scope, "ScreenGui", { Name = "Dex_Loading", DisplayOrder = 101000, Parent = parent })
	local panel = New(scope, "Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(320, 128),
		Parent = gui,
	})
	Corner(scope, panel, "Large", "Border")
	local scale = New(scope, "UIScale", { Parent = panel })
	Motion.popIn(scale)
	Label(scope, {
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(20, 18),
		Size = UDim2.new(1, -40, 0, 30),
		Text = "Dex",
		TextSize = Theme.Text.Display,
		Parent = panel,
	})
	Label(scope, {
		Position = UDim2.fromOffset(20, 50),
		Size = UDim2.new(1, -40, 0, 18),
		Text = `Developed by Moon - {version}`,
		TextColor3 = Theme.color("TextMuted"),
		Parent = panel,
	})
	local failed = State.value(false)
	local status = Label(scope, {
		Position = UDim2.fromOffset(20, 78),
		Size = UDim2.new(1, -40, 0, 18),
		-- Follows the theme like Theme.color, and turns Danger if Dex couldn't start
		TextColor3 = State.computed(scope, { failed, Theme.Mode }, function(isFailed)
			return Theme.color(if isFailed then "Danger" else "Text"):get()
		end),
		Parent = panel,
	})
	local track = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Hover"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(20, 104),
		Size = UDim2.new(1, -40, 0, 4),
		Parent = panel,
	})
	Corner(scope, track, "Full")
	local bar = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = track,
	})
	Corner(scope, bar, "Full")

	local function setProgress(text: string, progress: number)
		status.Text = text
		Motion.to(bar, Motion.Normal, { Size = UDim2.fromScale(progress, 1) })
		task.wait() -- Let it draw
	end
	local function close()
		Motion.to(scale, Motion.Normal, { Scale = 0.9 })
		Motion.to(panel, Motion.Normal, { Position = UDim2.new(0.5, 0, 0.5, -16) }, function()
			scope:Destroy()
		end)
	end
	local function fail(text: string)
		failed:set(true)
		track.Visible = false
		-- Two lines, where the progress bar was
		status.Size = UDim2.new(1, -40, 0, 36)
		status.TextTruncate = Enum.TextTruncate.None
		status.TextWrapped = true
		status.TextYAlignment = Enum.TextYAlignment.Top
		status.Text = text
	end
	return setProgress, close, fail
end
