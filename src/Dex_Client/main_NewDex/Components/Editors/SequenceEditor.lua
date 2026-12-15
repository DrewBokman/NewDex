local Button = require(script.Parent.Parent.Button)
local ColorEditor = require(script.Parent.ColorEditor)
local Corner = require(script.Parent.Parent.Corner)
local Input = require(script.Parent.Parent.Parent.Core.Input)
local New = require(script.Parent.Parent.Parent.Core.New)
local NumberField = require(script.Parent.Parent.NumberField)
local Popover = require(script.Parent.Parent.Popover)
local Sequence = require(script.Parent.Parent.Parent.Core.Sequence)
local State = require(script.Parent.Parent.Parent.Core.State)
local Theme = require(script.Parent.Parent.Parent.Theme)

local WIDTH = 440
local GRAPH_HEIGHT = 170
local BAR_HEIGHT = 60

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

return function(parentScope, overlay: ScreenGui, isColor: boolean, value, onApply)
	local default = if isColor then ColorSequence.new(Color3.new(1, 1, 1)) else NumberSequence.new(0)
	local initial = toPoints(value or default, isColor)
	local points, selected = State.value(initial), State.value(1)
	local height = if isColor then BAR_HEIGHT else GRAPH_HEIGHT

	local function update(index, changes)
		if changes.Value and not isColor then
			changes.Value = math.max(0, changes.Value)
		end
		if not isColor then
			-- Envelope can't go below zero
			local point = points:get()[index]
			changes.Envelope = math.clamp(changes.Envelope or point.Envelope, 0, changes.Value or point.Value)
		end
		points:set(Sequence.update(points:get(), index, changes))
	end

	Popover(parentScope, overlay, {
		Title = if isColor then "ColorSequence" else "NumberSequence",
		Size = Vector2.new(WIDTH + 40, height + 66),
		OnReset = function()
			selected:set(1)
			points:set(initial)
		end,
		OnApply = function()
			onApply(toSequence(points:get(), isColor))
		end,
		Build = function(scope, body)
			local area = New(scope, "TextButton", {
				BackgroundColor3 = if isColor then Color3.new(1, 1, 1) else Theme.color("Field"),
				BackgroundTransparency = 0,
				Position = UDim2.fromOffset(20, 6),
				Size = UDim2.fromOffset(WIDTH, height),
				Parent = body,
			})
			Corner(scope, area, "Medium", "BorderSubtle")
			local gradient = isColor and New(scope, "UIGradient", { Parent = area })

			local top = State.computed(scope, { points }, function(list)
				local highest = 1
				for _, point in list do
					highest = math.max(highest, if isColor then 1 else point.Value + (point.Envelope or 0))
				end
				return math.ceil(highest)
			end)

			local function timeAt(position): number
				return math.clamp((position.X - area.AbsolutePosition.X) / math.max(area.AbsoluteSize.X, 1), 0, 1)
			end
			local function valueAt(position, scaleTop): number
				local y = (position.Y - area.AbsolutePosition.Y) / math.max(area.AbsoluteSize.Y, 1)
				return (1 - math.clamp(y, 0, 1)) * scaleTop
			end

			local drawn = scope:Child()
			local function line(from: Vector2, to: Vector2, role: string, thickness: number)
				local offset = to - from
				New(drawn, "Frame", {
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
			local function createHandles(count)
				handleScope:Clear()
				handles = {}
				for index = 1, count do
					local handle = New(handleScope, "TextButton", {
						AnchorPoint = Vector2.new(0.5, 0.5),
						BackgroundTransparency = 0,
						Size = if isColor then UDim2.fromOffset(10, height + 8) else UDim2.fromOffset(12, 12),
						ZIndex = 4,
						Parent = area,
						On = {
							InputBegan = function(input)
								if not Input.isPrimary(input) then
									return
								end
								selected:set(index)
								local scaleTop = top:get()
								Input.drag(handleScope, input, function(position)
									local changes = { Time = timeAt(position) } :: any
									if not isColor then
										changes.Value = valueAt(position, scaleTop)
									end
									update(index, changes)
								end)
							end,
						},
					})
					Corner(handleScope, handle, if isColor then "Small" else "Full")
					handles[index] = {
						Button = handle,
						Stroke = New(handleScope, "UIStroke", { Thickness = 2, Parent = handle }),
					}
				end
			end

			local function draw()
				local list = points:get()
				if #handles ~= #list then
					createHandles(#list)
				end
				drawn:Clear()
				if gradient then
					gradient.Color = toSequence(list, true)
				end
				local previous
				for index, point in list do
					local x = point.Time * WIDTH
					local y = if isColor then height / 2 else height * (1 - point.Value / top:get())
					if not isColor then
						local envelope = point.Envelope / top:get() * height
						if envelope > 0 then
							line(Vector2.new(x, y - envelope), Vector2.new(x, y + envelope), "TextDisabled", 1)
						end
						if previous then
							line(previous, Vector2.new(x, y), "Accent", 2)
						end
						previous = Vector2.new(x, y)
					end
					local handle = handles[index]
					handle.Button.Position = UDim2.fromOffset(x, y)
					handle.Button.BackgroundColor3 = if isColor then point.Value else Theme.color("Surface"):get()
					handle.Stroke.Color = Theme.color(if index == selected:get() then "Accent" else "TextDisabled"):get()
				end
			end
			scope:Add(points:onChange(draw))
			scope:Add(selected:onChange(draw))
			scope:Add(Theme.Mode:onChange(draw))
			draw()

			scope:Connect(area.InputBegan, function(input)
				if not Input.isPrimary(input) then
					return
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
					new = { Time = time, Value = valueAt(input.Position, top:get()), Envelope = 0 }
				end
				local list, index = Sequence.add(points:get(), new)
				if list then
					selected:set(index)
					points:set(list)
				end
			end)

			local function pointState(key)
				return State.computed(scope, { points, selected }, function(list, index)
					local point = list[math.min(index, #list)]
					return point[key] or 0
				end)
			end
			local function field(label, x, key, onChanged)
				NumberField(scope, {
					Decimals = 3,
					Label = label,
					LabelWidth = 54,
					OnChanged = onChanged or function(number)
						update(selected:get(), { [key] = number })
					end,
					Props = {
						Position = UDim2.fromOffset(x, height + 24),
						Size = UDim2.fromOffset(118, Theme.Control),
						Parent = body,
					},
					Value = pointState(key),
				})
			end
			field("Time", 20, "Time")
			if isColor then
				Button(scope, {
					OnActivated = function()
						local index = selected:get()
						ColorEditor(scope, overlay, points:get()[index].Value, function(color)
							update(index, { Value = color })
						end)
					end,
					Props = {
						Position = UDim2.fromOffset(150, height + 24),
						Size = UDim2.fromOffset(110, Theme.Control),
						Text = "Change color",
						Parent = body,
					},
				})
			else
				field("Value", 146, "Value")
				field("Envelope", 272, "Envelope", function(number)
					local point = points:get()[selected:get()]
					update(selected:get(), { Envelope = math.clamp(number, 0, point.Value) })
				end)
			end
			Button(scope, {
				OnActivated = function()
					local index = selected:get()
					local list = Sequence.remove(points:get(), index)
					if list ~= points:get() then
						selected:set(index - 1)
						points:set(list)
					end
				end,
				Props = {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -20, 0, height + 24),
					Size = UDim2.fromOffset(62, Theme.Control),
					Text = "Delete",
					Parent = body,
				},
			})
		end,
	})
end
