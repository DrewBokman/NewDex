local Corner = require(script.Parent.Parent.Corner)
local Label = require(script.Parent.Parent.Label)
local New = require(script.Parent.Parent.Parent.Core.New)
local Popover = require(script.Parent.Parent.Popover)
local State = require(script.Parent.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.TextField)
local Theme = require(script.Parent.Parent.Parent.Theme)
local VirtualList = require(script.Parent.Parent.VirtualList)

local COLUMNS = 10
local CELL = 28
local LAST_NUMBER = 1032

local all
local function getAll()
	if not all then
		all = {}
		for number = 1, LAST_NUMBER do
			local color = BrickColor.new(number)
			if color.Number == number then -- Invalid numbers give the default color
				table.insert(all, color)
			end
		end
	end
	return all
end

return function(parentScope, overlay: ScreenGui, current: BrickColor?, onApply: (BrickColor) -> ())
	local chosen = State.value(current or BrickColor.new("Medium stone grey"))
	local query, items = State.value(""), State.value({})

	-- Shows the colors whose name contains the search, or whose number starts with it
	local function filter()
		local rows, row = {}, nil
		local needle = string.lower(query:get())
		for _, color in getAll() do
			local number = tostring(color.Number)
			if
				needle == ""
				or string.find(string.lower(color.Name), needle, 1, true)
				or string.sub(number, 1, #needle) == needle
			then
				if not row or #row == COLUMNS then
					row = {}
					table.insert(rows, row)
				end
				table.insert(row, color)
			end
		end
		items:set(rows)
	end
	filter()

	Popover(parentScope, overlay, {
		Name = "BrickColorEditor",
		Title = "BrickColor",
		Size = Vector2.new(COLUMNS * CELL + 34, 270),
		OnApply = function()
			onApply(chosen:get())
		end,
		Build = function(scope, body)
			scope:Add(query:onChange(filter))
			TextField(scope, {
				Clearable = true,
				Placeholder = "Search by name or number",
				Text = query,
				Props = {
					Name = "SearchField",
					Position = UDim2.fromOffset(14, 0),
					Size = UDim2.new(1, -28, 0, Theme.Control),
					Parent = body,
				},
			})
			local list = VirtualList(scope, {
				Items = items,
				RowHeight = CELL,
				CreateRow = function(rowScope, item, container)
					for column = 1, COLUMNS do
						local cell = New(rowScope, "TextButton", {
							Name = `Cell{column}`,
							BackgroundTransparency = 0,
							Position = UDim2.fromOffset((column - 1) * CELL + 3, 3),
							Size = UDim2.fromOffset(CELL - 6, CELL - 6),
							Parent = container,
							On = {
								Activated = function()
									chosen:set(item:get()[column])
								end,
							},
						})
						Corner(rowScope, cell, "Small")
						-- Every cell has a border, so white and black ones show on any theme
						local stroke = New(rowScope, "UIStroke", { Parent = cell })
						local function update()
							local color = item:get() and item:get()[column]
							local isChosen = color ~= nil and color == chosen:get()
							cell.Visible = color ~= nil
							cell.BackgroundColor3 = if color then color.Color else Color3.new()
							stroke.Color = Theme.color(if isChosen then "Accent" else "Border"):get()
							stroke.Thickness = if isChosen then 2 else 1
						end
						rowScope:Add(item:observe(update))
						rowScope:Add(chosen:onChange(update))
						rowScope:Add(Theme.Mode:onChange(update))
					end
				end,
				Props = {
					Name = "Colors",
					Position = UDim2.fromOffset(14, 32),
					Size = UDim2.new(1, -22, 1, -60),
					Parent = body,
				},
			})
			-- Starts with the chosen color in the middle of the list, once the list has a size
			local function reveal(): boolean
				if list.Frame.AbsoluteWindowSize.Y <= 0 then
					return false
				end
				for index, row in items:get() do
					for _, color in row do
						if color == chosen:get() then
							list:ScrollTo(index, true)
							return true
						end
					end
				end
				return true
			end
			if not reveal() then
				local connection
				connection = scope:Connect(list.Frame:GetPropertyChangedSignal("AbsoluteWindowSize"), function()
					if reveal() then
						connection:Disconnect()
					end
				end)
			end
			Label(scope, {
				Name = "ChosenName",
				Position = UDim2.new(0, 14, 1, -22),
				Size = UDim2.new(1, -28, 0, 20),
				Text = State.computed(scope, { chosen }, function(color)
					return color.Name
				end),
				TextColor3 = Theme.color("TextMuted"),
				Parent = body,
			})
		end,
	})
end
