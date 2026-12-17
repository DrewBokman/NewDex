local TweenService = game:GetService("TweenService")

local Corner = require(script.Parent.Parent.Components.Corner)
local Label = require(script.Parent.Parent.Components.Label)
local Motion = require(script.Parent.Parent.Theme.Motion)
local New = require(script.Parent.Parent.Core.New)
local State = require(script.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Theme)

local BACKDROP = 0.55 -- How much of the game shows through the backdrop
local INTRO = 0.45 -- Seconds before the first step is shown, while the panel comes in
local STEP = 0.3 -- Each step stays at least this long, so it can be read
local STATUS_Y = 104

--[[
	Returns setProgress(text, progress), close(), and fail(text), which shows why Dex couldn't start.
	With animations on, the panel comes in piece by piece, each step stays up long enough to read, and
	close() waits for the last one before fading out. With animations off, nothing waits.
]]
return function(scope, parent: Instance, version: string)
	local animated = Motion.isActive()
	local nextAt = os.clock() + if animated then INTRO else 0

	local gui = New(scope, "ScreenGui", {
		Name = "Dex_Loading",
		DisplayOrder = 101000,
		IgnoreGuiInset = true,
		Parent = parent,
	})
	local backdrop = New(scope, "Frame", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})
	local panel = New(scope, "Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 0.5, 18),
		Size = UDim2.fromOffset(320, 158),
		Parent = gui,
	})
	Corner(scope, panel, "Large")
	local stroke = New(scope, "UIStroke", { Color = Theme.color("Border"), Transparency = 1, Parent = panel })
	local scale = New(scope, "UIScale", { Scale = 0.88, Parent = panel })

	local title = Label(scope, {
		Name = "Title",
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(20, 26),
		Size = UDim2.new(1, -40, 0, 30),
		Text = "Dex",
		TextSize = Theme.Text.Display,
		TextTransparency = 1,
		Parent = panel,
	})
	local underline = New(scope, "Frame", {
		Name = "Underline",
		BackgroundColor3 = Theme.color("Accent"),
		BackgroundTransparency = 0,
		Position = UDim2.fromOffset(21, 50),
		Size = UDim2.fromOffset(0, 3),
		Parent = panel,
	})
	Corner(scope, underline, "Full")
	-- Who remade Dex, then the original's author and the version
	local subtitle = Label(scope, {
		Name = "Subtitle",
		Font = Theme.FontBold,
		Position = UDim2.fromOffset(28, 58),
		Size = UDim2.new(1, -40, 0, 18),
		Text = "Remade by DrewBokman",
		TextTransparency = 1,
		Parent = panel,
	})
	local origin = Label(scope, {
		Name = "Credit",
		Position = UDim2.fromOffset(28, 76),
		Size = UDim2.new(1, -40, 0, 16),
		Text = `Original Dex by Moon · {version}`,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextTransparency = 1,
		Parent = panel,
	})
	local failed = State.value(false)
	local status = Label(scope, {
		Name = "Status",
		Position = UDim2.fromOffset(20, STATUS_Y + 6),
		Size = UDim2.new(1, -40, 0, 18),
		-- Follows the theme like Theme.color, and turns Danger if Dex couldn't start
		TextColor3 = State.computed(scope, { failed, Theme.Mode }, function(isFailed)
			return Theme.color(if isFailed then "Danger" else "Text"):get()
		end),
		TextTransparency = 1,
		Parent = panel,
	})
	local track = New(scope, "Frame", {
		Name = "ProgressTrack",
		BackgroundColor3 = Theme.color("Hover"),
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 134),
		Size = UDim2.new(1, -40, 0, 4),
		Parent = panel,
	})
	Corner(scope, track, "Full")
	local bar = New(scope, "Frame", {
		Name = "ProgressBar",
		BackgroundColor3 = Color3.new(1, 1, 1), -- The gradient gives it the accent color
		BackgroundTransparency = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = track,
	})
	Corner(scope, bar, "Full")
	-- A lighter band that sweeps along the bar while Dex loads
	local shine = New(scope, "UIGradient", {
		Name = "Shine",
		Color = State.computed(scope, { Theme.Mode }, function()
			local accent = Theme.color("Accent"):get()
			local light = accent:Lerp(Color3.new(1, 1, 1), 0.45)
			return ColorSequence.new({
				ColorSequenceKeypoint.new(0, accent),
				ColorSequenceKeypoint.new(0.35, accent),
				ColorSequenceKeypoint.new(0.5, light),
				ColorSequenceKeypoint.new(0.65, accent),
				ColorSequenceKeypoint.new(1, accent),
			})
		end),
		Offset = Vector2.new(-1, 0),
		Parent = bar,
	})

	-- Everything that fades in, and out again when the loading screen closes
	local fades = {
		{ panel, "BackgroundTransparency" },
		{ stroke, "Transparency" },
		{ title, "TextTransparency" },
		{ underline, "BackgroundTransparency" },
		{ subtitle, "TextTransparency" },
		{ origin, "TextTransparency" },
		{ status, "TextTransparency" },
		{ track, "BackgroundTransparency" },
		{ bar, "BackgroundTransparency" },
	}
	-- Where everything ends up, so a failure can show it all at once
	local shown = {}
	local function reveal(object: Instance, info: TweenInfo, properties)
		shown[object] = shown[object] or {}
		for property, value in properties do
			shown[object][property] = value
		end
		Motion.to(object, info, properties)
	end
	local function after(delay: number): TweenInfo
		return Motion.delayed(Motion.Enter, delay)
	end

	-- The intro: the backdrop dims the game, the panel settles in, then its parts follow one by one
	Motion.to(backdrop, Motion.Slow, { BackgroundTransparency = BACKDROP })
	reveal(scale, Motion.Settle, { Scale = 1 })
	reveal(panel, Motion.Enter, { BackgroundTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) })
	reveal(stroke, Motion.Enter, { Transparency = 0 })
	reveal(title, after(0.08), { TextTransparency = 0, Position = UDim2.fromOffset(20, 16) })
	reveal(underline, after(0.18), { Size = UDim2.fromOffset(28, 3) })
	reveal(subtitle, after(0.22), { TextTransparency = 0, Position = UDim2.fromOffset(20, 58) })
	reveal(origin, after(0.28), { TextTransparency = 0, Position = UDim2.fromOffset(20, 76) })
	reveal(track, after(0.32), { BackgroundTransparency = 0 })
	if animated then
		local sweep = TweenService:Create(
			shine,
			TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, false, 0.2),
			{ Offset = Vector2.new(1, 0) }
		)
		scope:Add(sweep)
		sweep:Play()
	end

	-- Waits until the step on screen has been up for long enough
	local function hold()
		local remaining = nextAt - os.clock()
		if animated and remaining > 0 then
			task.wait(remaining)
		end
	end

	local function setProgress(text: string, progress: number)
		hold()
		nextAt = os.clock() + STEP
		if animated and status.Text ~= "" then
			-- The old step slides up and out, and the new one comes up from below
			Motion.to(status, Motion.Fast, {
				TextTransparency = 1,
				Position = UDim2.fromOffset(20, STATUS_Y - 6),
			}, function()
				status.Text = text
				Motion.set(status, { Position = UDim2.fromOffset(20, STATUS_Y + 6) })
				Motion.to(status, Motion.Normal, { TextTransparency = 0, Position = UDim2.fromOffset(20, STATUS_Y) })
			end)
		else
			status.Text = text
			Motion.to(status, Motion.Normal, { TextTransparency = 0, Position = UDim2.fromOffset(20, STATUS_Y) })
		end
		Motion.to(bar, Motion.Enter, { Size = UDim2.fromScale(progress, 1) }, nil, "Progress")
		task.wait() -- Let it draw
	end

	local function close()
		hold()
		if not animated then
			scope:Destroy()
			return
		end
		Motion.to(backdrop, Motion.Slow, { BackgroundTransparency = 1 })
		Motion.to(scale, Motion.Slow, { Scale = 1.04 })
		for _, fade in fades do
			Motion.to(fade[1], Motion.Normal, { [fade[2]] = 1 }, nil, "Fade")
		end
		task.delay(Motion.Slow.Time, function()
			scope:Destroy()
		end)
	end

	local function fail(text: string)
		failed:set(true)
		track.Visible = false
		-- Whatever was still coming in is shown now
		for object, properties in shown do
			Motion.set(object, properties)
		end
		Motion.set(backdrop, { BackgroundTransparency = BACKDROP })
		Motion.set(status, { TextTransparency = 0 })
		-- Two lines, where the progress bar was
		status.Position = UDim2.fromOffset(20, STATUS_Y)
		status.Size = UDim2.new(1, -40, 0, 36)
		status.TextTruncate = Enum.TextTruncate.None
		status.TextWrapped = true
		status.TextYAlignment = Enum.TextYAlignment.Top
		status.Text = text
	end
	return setProgress, close, fail
end
