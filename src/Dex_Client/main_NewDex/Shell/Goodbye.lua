local Debris = game:GetService("Debris")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Motion = require(script.Parent.Parent.Theme.Motion)
local Sounds = require(script.Parent.Parent.Theme.Sounds)
local Theme = require(script.Parent.Parent.Theme)

local MESSAGE = "Thanks for using NewDex!"
-- The wink, its own label after the message that pops in after a beat. Move, size and tilt it here.
local WINK = ";)"
local WINK_SIZE = 18 -- Its text size
local WINK_GAP = 5 -- Space between the message and the wink
local WINK_OFFSET = Vector2.new(0, -1) -- Moves it from where it sits after the message
local WINK_ROTATION = -12 -- Its tilt once it lands, in degrees; it pops in from WINK_FROM
local WINK_FROM = -60
local BEAT = 0.35 -- The pause before the wink
local TEXT_SIZE = 16
local MARGIN = 20 -- From the bottom left corner of the screen
local PADDING = Vector2.new(14, 10) -- Around the text in the bubble
local TAIL = 10
local RISE = 14 -- How far below its place it rises in from
local TYPE_FROM = 0.3 -- When the thanks starts to type itself in
local TYPE_STEP = 0.055 -- Seconds a letter
local SHOWN_FOR = 1.3 -- Seconds it stays once typed
local CARET_WIDTH = 2 -- As the script editor's caret
local BLINK = 0.53

-- Plays a tween after delay. It starts only then, not as a tween with a delay: a playing tween, even
-- one waiting out its delay, cancels earlier tweens of the same properties, so the fade out would stop
-- the fade in. Dex's script stays until the goodbye ends, so these threads run.
local function tween(object: Instance, delay: number, time: number, properties, style: Enum.EasingStyle?, direction: Enum.EasingDirection?)
	local info = TweenInfo.new(time, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
	local function play()
		if object.Parent then
			TweenService:Create(object, info, properties):Play()
		end
	end
	if delay > 0 then
		task.delay(delay, play)
	else
		play()
	end
end

--[[
	A text bubble in the bottom left corner as Dex unloads: "Thanks for using NewDex!" types itself in
	with a caret like the script editor's and a soft tick a letter, the bubble growing with it, then it
	goes. Everything is set up at once and runs by itself, and the gui is removed once it's gone.
	Returns how long it plays, for Dex to wait before its script goes, or 0 with animations off, when
	nothing shows.
]]
return function(parent: Instance): number
	if not Motion.isActive() then
		return 0
	end
	local surface = Theme.color("Surface"):get()
	local text = Theme.color("Text"):get()
	local border = Theme.color("Border"):get()

	local count = utf8.len(MESSAGE) or #MESSAGE
	local typed = TYPE_FROM + count * TYPE_STEP + BEAT
	local close = typed + SHOWN_FOR
	local length = close + 0.4

	local function widthOf(content: string): number
		return TextService:GetTextSize(content, TEXT_SIZE, Theme.FontBold, Vector2.new(1000, 100)).X
	end
	local height = TEXT_SIZE + PADDING.Y * 2

	local gui = Instance.new("ScreenGui")
	gui.Name = "Dex_Goodbye"
	gui.DisplayOrder = 101000
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- The bubble grows from its bottom left, where its tail is
	local bubble = Instance.new("Frame")
	bubble.Name = "Goodbye"
	bubble.AnchorPoint = Vector2.new(0, 1)
	bubble.BackgroundColor3 = surface
	bubble.BackgroundTransparency = 1
	bubble.BorderSizePixel = 0
	local shown = UDim2.new(0, MARGIN, 1, -MARGIN - TAIL + 8)
	bubble.Position = shown + UDim2.fromOffset(0, RISE)
	bubble.Size = UDim2.fromOffset(PADDING.X * 2 + CARET_WIDTH, height)
	bubble.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, height / 2)
	corner.Parent = bubble
	local stroke = Instance.new("UIStroke")
	stroke.Color = border
	stroke.Transparency = 1
	stroke.Parent = bubble
	local scale = Instance.new("UIScale")
	scale.Scale = 0.6
	scale.Parent = bubble

	-- The tail, a turned square under its bottom left, half hidden by the bubble
	local tail = Instance.new("Frame")
	tail.Name = "Tail"
	tail.AnchorPoint = Vector2.new(0.5, 0.5)
	tail.BackgroundColor3 = surface
	tail.BackgroundTransparency = 1
	tail.BorderSizePixel = 0
	tail.Position = UDim2.new(0, PADDING.X + 4, 1, -2)
	tail.Rotation = 45
	tail.Size = UDim2.fromOffset(TAIL, TAIL)
	tail.ZIndex = 0
	tail.Parent = bubble

	local label = Instance.new("TextLabel")
	label.Name = "Thanks"
	label.BackgroundTransparency = 1
	label.Font = Theme.FontBold
	label.MaxVisibleGraphemes = 0
	label.Position = UDim2.fromOffset(PADDING.X, PADDING.Y)
	label.Size = UDim2.fromOffset(widthOf(MESSAGE) + 2, TEXT_SIZE)
	label.Text = MESSAGE
	label.TextColor3 = text
	label.TextSize = TEXT_SIZE
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.ZIndex = 2
	label.Parent = bubble

	local caret = Instance.new("Frame")
	caret.Name = "Caret"
	caret.AnchorPoint = Vector2.new(0, 0.5)
	caret.BackgroundColor3 = text
	caret.BorderSizePixel = 0
	caret.Position = UDim2.new(0, 0, 0.5, 0)
	caret.Size = UDim2.fromOffset(CARET_WIDTH, TEXT_SIZE + 2)
	caret.Visible = false
	caret.ZIndex = 3
	caret.Parent = label

	local winkSize = TextService:GetTextSize(WINK, WINK_SIZE, Theme.FontBold, Vector2.new(1000, 100))
	local winkX = PADDING.X + widthOf(MESSAGE) + WINK_GAP
	local wink = Instance.new("TextLabel")
	wink.Name = "Wink"
	wink.AnchorPoint = Vector2.new(0, 0.5)
	wink.BackgroundTransparency = 1
	wink.Font = Theme.FontBold
	wink.Position = UDim2.new(0, winkX + WINK_OFFSET.X, 0.5, WINK_OFFSET.Y)
	wink.Rotation = WINK_FROM
	wink.Size = UDim2.fromOffset(winkSize.X + 2, winkSize.Y)
	wink.Text = WINK
	wink.TextColor3 = text
	wink.TextSize = WINK_SIZE
	wink.ZIndex = 2
	wink.Parent = bubble
	local winkScale = Instance.new("UIScale")
	winkScale.Scale = 0
	winkScale.Parent = wink

	gui.Parent = parent

	-- It rises and pops in
	tween(bubble, 0, 0.4, { Position = shown }, Enum.EasingStyle.Back)
	tween(bubble, 0, 0.2, { BackgroundTransparency = 0 })
	tween(tail, 0, 0.2, { BackgroundTransparency = 0 })
	tween(stroke, 0, 0.2, { Transparency = 0 })
	tween(scale, 0, 0.4, { Scale = 1 }, Enum.EasingStyle.Back)
	Sounds.play("GoodbyeOpen")

	-- The thanks types itself in, a tick a letter, the bubble growing with it. Then the caret blinks.
	task.delay(TYPE_FROM, function()
		caret.Visible = true
		for index = 1, count do
			if not label.Parent then
				return
			end
			label.MaxVisibleGraphemes = index
			local sofar = string.sub(MESSAGE, 1, (utf8.offset(MESSAGE, index + 1) or #MESSAGE + 1) - 1)
			local width = widthOf(sofar)
			caret.Position = UDim2.new(0, width + 1, 0.5, 0)
			-- Grows to fit, smoothly
			local size = UDim2.fromOffset(PADDING.X * 2 + width + CARET_WIDTH + 2, height)
			TweenService:Create(bubble, TweenInfo.new(TYPE_STEP * 2, Enum.EasingStyle.Quad), { Size = size }):Play()
			if string.sub(sofar, -1) ~= " " then
				Sounds.play("GoodbyeType")
			end
			task.wait(TYPE_STEP)
		end
		label.MaxVisibleGraphemes = -1
		-- After a beat, the wink pops in, tilting into place, the bubble growing for it and bouncing
		task.wait(BEAT)
		if not label.Parent then
			return
		end
		caret.Position = UDim2.new(0, winkX - PADDING.X + winkSize.X + 3, 0.5, 0)
		local size = UDim2.fromOffset(winkX + winkSize.X + CARET_WIDTH + 3 + PADDING.X, height)
		TweenService:Create(bubble, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Size = size }):Play()
		tween(winkScale, 0, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
		tween(wink, 0, 0.45, { Rotation = WINK_ROTATION }, Enum.EasingStyle.Back)
		scale.Scale = 1.06
		tween(scale, 0, 0.3, { Scale = 1 }, Enum.EasingStyle.Back)
		Sounds.play("GoodbyeBye")
		local since = os.clock()
		while label.Parent and os.clock() - since < close - typed do
			caret.Visible = (os.clock() - since) % (BLINK * 2) < BLINK
			task.wait(0.05)
		end
		caret.Visible = false
	end)

	-- Then it goes
	tween(bubble, close, 0.3, { BackgroundTransparency = 1 })
	tween(tail, close, 0.3, { BackgroundTransparency = 1 })
	tween(stroke, close, 0.3, { Transparency = 1 })
	tween(label, close, 0.3, { TextTransparency = 1 })
	tween(wink, close, 0.3, { TextTransparency = 1 })
	tween(scale, close, 0.3, { Scale = 0.8 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	tween(bubble, close, 0.3, { Position = shown + UDim2.fromOffset(0, RISE / 2) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	Sounds.play("GoodbyeClose", close)

	Debris:AddItem(gui, length)
	return length
end
