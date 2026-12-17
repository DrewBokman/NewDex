local Button = require(script.Parent.Parent.Button)
local ColorEditor = require(script.Parent.ColorEditor)
local Corner = require(script.Parent.Parent.Corner)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local Label = require(script.Parent.Parent.Label)
local New = require(script.Parent.Parent.Parent.Core.New)
local NumberField = require(script.Parent.Parent.NumberField)
local Popover = require(script.Parent.Parent.Popover)
local Sequence = require(script.Parent.Parent.Parent.Core.Sequence)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)

local WIDTH = 440
local GRAPH_HEIGHT = 170
local BAR_HEIGHT = 60
local DOT = 12 -- How large a NumberSequence keypoint looks
local HANDLE = 28 -- How wide the area that selects and drags a keypoint is
local TOUCH_REACH = 24 -- A tap this close to a keypoint selects it instead of adding one

local function toPoints(sequence, isColor)
	local points = {}
	for _, keypoint in sequence.Keypoints do
		table.insert(points, {
			Time = keypoint.Time,
			Value = keypoint.Value,
			Envelope = if isColor then nil else keypoint.Envelope,
		})
	end
	return Sequence.normalize(points)
end

local function toSequence(points, isColor)
	local keypoints = {}
	for _, point in points do
		table.insert(
			keypoints,
			if isColor
				then ColorSequenceKeypoint.new(point.Time, point.Value)
				else NumberSequenceKeypoint.new(point.Time, point.Value, point.Envelope)
		)
	end
	return if isColor then ColorSequence.new(keypoints) else NumberSequence.new(keypoints)
end

--- Returns the lowest and highest values a NumberSequence graph shows, as { lowest, highest }: whole
--- numbers that include 0 to 1, and every keypoint with its envelope
local function bounds(points): { number }
	local lowest, highest = 0, 1
	for _, point in points do
		local envelope = point.Envelope or 0
		lowest = math.min(lowest, point.Value - envelope)
		highest = math.max(highest, point.Value + envelope)
	end
	return { math.floor(lowest), math.ceil(highest) }
end

--- Opens an editor for a ColorSequence if isColor is true, or else a NumberSequence. onApply gets the new sequence.
return function(parentScope, overlay: ScreenGui, isColor: boolean, value, onApply)
	local default = if isColor then ColorSequence.new(Color3.new(1, 1, 1)) else NumberSequence.new(0)
	local initial = toPoints(value or default, isColor)
	local points, selected = State.value(initial), State.value(1)
	local refusal = State.value("") -- Why the last action did nothing, until something changes
	local height = if isColor then BAR_HEIGHT else GRAPH_HEIGHT

	-- Values can be negative, for properties like ParticleEmitter.Squash, but envelopes can't
	local function update(index, changes)
		if not isColor then
			local point = points:get()[index]
			changes.Envelope = math.max(0, changes.Envelope or point.Envelope)
		end
		points:set(Sequence.update(points:get(), index, changes))
	end

	Popover(parentScope, overlay, {
		Name = "SequenceEditor",
		Title = if isColor then "ColorSequence" else "NumberSequence",
		Size = Vector2.new(WIDTH + 40, height + 78),
		OnReset = function()
			State.batch(function()
				selected:set(1)
				points:set(initial)
			end)
		end,
		OnApply = function()
			onApply(toSequence(points:get(), isColor))
		end,
		Build = function(scope, body)
			local area = New(scope, "TextButton", {
				Name = if isColor then "Gradient" else "Graph",
				BackgroundColor3 = if isColor then Color3.new(1, 1, 1) else Theme.color("Field"),
				BackgroundTransparency = 0,
				Position = UDim2.fromOffset(20, 6),
				Size = UDim2.fromOffset(WIDTH, height),
				Parent = body,
			})
			Corner(scope, area, "Medium", "BorderSubtle")
			local gradient = isColor and New(scope, "UIGradient", { Parent = area })

			local function timeAt(position): number
				return math.clamp((position.X - area.AbsolutePosition.X) / math.max(area.AbsoluteSize.X, 1), 0, 1)
			end
			-- range is { lowest, highest }, from bounds
			local function valueAt(position, range): number
				local y = (position.Y - area.AbsolutePosition.Y) / math.max(area.AbsoluteSize.Y, 1)
				return range[2] - math.clamp(y, 0, 1) * (range[2] - range[1])
			end

			local drawn = scope:Child()
			local function line(from: Vector2, to: Vector2, role: string, thickness: number)
				local offset = to - from
				New(drawn, "Frame", {
					Name = "Line",
					AnchorPoint = Vector2.new(0.5, 0.5),
					BackgroundColor3 = Theme.color(role),
					BackgroundTransparency = 0,
					Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2),
					Rotation = math.deg(math.atan2(offset.Y, offset.X)),
					Size = UDim2.fromOffset(offset.Magnitude + 1, thickness),
					Parent = area,
				})
			end

			-- Only recreate handles if the count changes, or dragging breaks
			local handles, handleScope = {}, scope:Child()
			-- While a keypoint is dragged, the graph keeps its range, so the keypoint stays under the pointer
			local dragRange, dragInput
			local draw

			--- Selects a keypoint and drags it with input until it's released
			local function startDrag(index: number, input: InputObject)
				selected:set(index)
				if dragInput == input then
					return
				end
				dragInput, dragRange = input, if isColor then nil else bounds(points:get())
				Input.drag(handleScope, input, function(position)
					local changes = { Time = timeAt(position) } :: any
					if not isColor then
						changes.Value = valueAt(position, dragRange)
					end
					update(index, changes)
				end, function()
					dragInput, dragRange = nil, nil
					draw()
				end)
			end

			--- Replaces the handles with count new ones, and stops any drag
			local function createHandles(count)
				handleScope:Clear()
				handles = {}
				dragInput, dragRange = nil, nil
				for index = 1, count do
					-- Larger than what it shows, so it's easy to press on a touch screen
					local handle = New(handleScope, "TextButton", {
						Name = `Keypoint{index}`,
						AnchorPoint = Vector2.new(0.5, 0.5),
						Size = if isColor then UDim2.fromOffset(HANDLE, height + 8) else UDim2.fromOffset(HANDLE, HANDLE),
						ZIndex = 4,
						Parent = area,
						On = {
							InputBegan = function(input)
								if Input.isPrimary(input) then
									startDrag(index, input)
								end
							end,
						},
					})
					local dot = New(handleScope, "Frame", {
						Name = "Dot",
						AnchorPoint = Vector2.new(0.5, 0.5),
						BackgroundTransparency = 0,
						Position = UDim2.fromScale(0.5, 0.5),
						Size = if isColor then UDim2.new(0, 10, 1, 0) else UDim2.fromOffset(DOT, DOT),
						Parent = handle,
					})
					Corner(handleScope, dot, if isColor then "Small" else "Full")
					handles[index] = {
						Button = handle,
						Dot = dot,
						Stroke = New(handleScope, "UIStroke", { Thickness = 2, Parent = dot }),
					}
				end
			end

			--- Draws the keypoints and the lines between them, in the range being dragged in or else one that fits
			draw = function()
				local list = points:get()
				if #handles ~= #list then
					createHandles(#list)
				end
				drawn:Clear()
				if gradient then
					gradient.Color = toSequence(list, true)
				end
				-- ColorSequence values are colors, which have no range
				local lowest, span = 0, 1
				if not isColor then
					local range = dragRange or bounds(list)
					lowest, span = range[1], range[2] - range[1]
				end
				local previous
				for index, point in list do
					local x = point.Time * WIDTH
					local y = if isColor then height / 2 else height * (1 - (point.Value - lowest) / span)
					if not isColor then
						local envelope = point.Envelope / span * height
						if envelope > 0 then
							local from, to = math.max(0, y - envelope), math.min(height, y + envelope)
							line(Vector2.new(x, from), Vector2.new(x, to), "TextDisabled", 1)
						end
						if previous then
							line(previous, Vector2.new(x, y), "Accent", 2)
						end
						previous = Vector2.new(x, y)
					end
					local handle = handles[index]
					handle.Button.Position = UDim2.fromOffset(x, y)
					handle.Dot.BackgroundColor3 = if isColor then point.Value else Theme.color("Surface"):get()
					handle.Stroke.Color = Theme.color(if index == selected:get() then "Accent" else "TextDisabled"):get()
				end
			end
			scope:Add(points:onChange(draw))
			scope:Add(selected:onChange(draw))
			scope:Add(Theme.Mode:onChange(draw))
			draw()

			scope:Connect(area.InputBegan, function(input)
				if not Input.isPrimary(input) or dragInput == input then
					return
				end
				-- Fingers are less precise than a mouse, so a tap near a keypoint selects it
				if input.UserInputType == Enum.UserInputType.Touch then
					local nearest, distance = nil, TOUCH_REACH
					for index, handle in handles do
						local center = handle.Button.AbsolutePosition + handle.Button.AbsoluteSize / 2
						local offset = Vector2.new(input.Position.X, input.Position.Y) - center
						local away = if isColor then math.abs(offset.X) else offset.Magnitude
						if away <= distance then
							nearest, distance = index, away
						end
					end
					if nearest then
						startDrag(nearest, input)
						return
					end
				end

				local time = timeAt(input.Position)
				local new
				if isColor then
					local list = points:get()
					local color = list[1].Value
					for index = 1, #list - 1 do
						local a, b = list[index], list[index + 1]
						if time >= a.Time and time <= b.Time then
							local alpha = if b.Time > a.Time then (time - a.Time) / (b.Time - a.Time) else 0
							color = a.Value:Lerp(b.Value, alpha)
						end
					end
					new = { Time = time, Value = color }
				else
					new = { Time = time, Value = valueAt(input.Position, bounds(points:get())), Envelope = 0 }
				end
				local list, index = Sequence.add(points:get(), new)
				if list then
					State.batch(function()
						selected:set(index)
						points:set(list)
					end)
				else
					refusal:set(`A sequence can have at most {Sequence.MAX_POINTS} keypoints`)
				end
			end)

			-- The first and last keypoints stay at the start and end, and can't be deleted
			local isInner = State.computed(scope, { points, selected }, function(list, index)
				return index > 1 and index < #list
			end)
			local function pointState(key)
				return State.computed(scope, { points, selected }, function(list, index)
					local point = list[math.min(index, #list)]
					return point[key] or 0
				end)
			end
			local function field(label, x, key, editable)
				NumberField(scope, {
					Decimals = 3,
					Editable = editable,
					Label = label,
					LabelWidth = 54,
					OnChanged = function(number)
						update(selected:get(), { [key] = number })
					end,
					Props = {
						Name = `{label}Field`,
						Position = UDim2.fromOffset(x, height + 24),
						Size = UDim2.fromOffset(118, Theme.Control),
						Parent = body,
					},
					Value = pointState(key),
				})
			end
			field("Time", 20, "Time", isInner)
			if isColor then
				Button(scope, {
					OnActivated = function()
						local index = selected:get()
						ColorEditor(scope, overlay, points:get()[index].Value, function(color)
							update(index, { Value = color })
						end)
					end,
					Props = {
						Name = "ChangeColorButton",
						Position = UDim2.fromOffset(150, height + 24),
						Size = UDim2.fromOffset(110, Theme.Control),
						Text = "Change color",
						Parent = body,
					},
				})
			else
				field("Value", 146, "Value")
				field("Envelope", 272, "Envelope")
			end
			Button(scope, {
				OnActivated = function()
					if not isInner:get() then
						refusal:set("The first and last keypoints can't be deleted")
						return
					end
					local index = selected:get()
					State.batch(function()
						selected:set(index - 1)
						points:set(Sequence.remove(points:get(), index))
					end)
				end,
				Props = {
					Name = "DeleteButton",
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -20, 0, height + 24),
					Size = UDim2.fromOffset(62, Theme.Control),
					Text = "Delete",
					TextColor3 = State.computed(scope, { isInner, Theme.Mode }, function(canDelete)
						return Theme.color(if canDelete then "Text" else "TextDisabled"):get()
					end),
					Parent = body,
				},
			})

			-- Says how to add keypoints, or why the last action did nothing
			scope:Add(points:onChange(function()
				refusal:set("")
			end))
			scope:Add(selected:onChange(function()
				refusal:set("")
			end))
			Label(scope, {
				Name = "Hint",
				Position = UDim2.fromOffset(20, height + 54),
				Size = UDim2.fromOffset(WIDTH, 18),
				Text = State.computed(scope, { refusal }, function(text)
					local target = if isColor then "gradient" else "graph"
					return if text ~= "" then text else `Click or tap the {target} to add a keypoint`
				end),
				TextColor3 = State.computed(scope, { refusal, Theme.Mode }, function(text)
					return Theme.color(if text ~= "" then "Warning" else "TextMuted"):get()
				end),
				TextSize = Theme.Text.Small,
				Parent = body,
			})
		end,
	})
end
