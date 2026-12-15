local Dialog = require(script.Parent.Parent.Components.Dialog)
local Label = require(script.Parent.Parent.Components.Label)
local Menu = require(script.Parent.Parent.Components.Menu)
local PropertyTypes = require(script.Parent.Parent.Stores.PropertyTypes)
local Row = require(script.Row)
local SoundPreview = require(script.SoundPreview)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.Parent.Components.VirtualList)

local ROW_HEIGHT = 27
local TOOLBAR_HEIGHT = 36

local function validateName(name: string): string?
	if name == "" then
		return "Enter a name"
	elseif #name > 100 then
		return "Names can't be longer than 100 characters"
	elseif string.sub(name, 1, 3) == "RBX" then
		return "Names can't begin with RBX"
	elseif string.find(name, "[^%w_%-%./]") then
		return "Names can only contain letters, numbers and _ - . /"
	end
	return nil
end

--- context: Properties, Selection, Settings, Overlay and OpenEditor(type, value, onApply)
return function(scope, content: Frame, context)
	local properties, selection, overlay = context.Properties, context.Selection, context.Overlay

	TextField(scope, {
		Clearable = true,
		Placeholder = "Search properties",
		Text = properties.Query,
		Props = {
			Position = UDim2.fromOffset(8, 4),
			Size = UDim2.new(1, -16, 0, Theme.Control + 2),
			Parent = content,
		},
	})

	local function below(button: GuiObject)
		return {
			Position = button.AbsolutePosition + Vector2.new(0, button.AbsoluteSize.Y),
			FlipHeight = button.AbsoluteSize.Y,
			Width = math.max(160, button.AbsoluteSize.X),
			MaxHeight = 280,
		}
	end

	local function openEnum(row, button)
		local items = {}
		for _, enumItem in (Enum :: any)[row.Type.Name]:GetEnumItems() do
			table.insert(items, {
				Text = enumItem.Name,
				OnActivated = function()
					properties:Write(row, enumItem)
				end,
			})
		end
		table.sort(items, function(a, b)
			return a.Text < b.Text
		end)
		local options = below(button)
		options.Items = items
		options.Searchable = #items > 10
		Menu.open(scope, overlay, options)
	end

	local function pick(row)
		local current = selection.Pick:get()
		if current and current.Row.Key == row.Key then
			selection.Pick:set(nil)
			return
		end
		selection.Pick:set({
			Class = row.Type.Name,
			Row = row,
			OnPicked = function(instance)
				properties:Write(row, instance)
			end,
		})
	end

	local function openAttributeDialog(replaced)
		Dialog(scope, overlay, {
			Title = if replaced then `Edit {replaced.Name}` else "Add attribute",
			Fields = {
				{ Key = "Name", Label = "Name", Default = if replaced then replaced.Name else "" },
				{
					Key = "Type",
					Label = "Type",
					Choices = PropertyTypes.ATTRIBUTE_TYPES,
					Default = if replaced then replaced.Attribute else "string",
				},
			},
			OnSubmit = function(values)
				local problem = validateName(values.Name)
				local renamed = not replaced or values.Name ~= replaced.Name
				if not problem and renamed and properties:HasAttribute(values.Name) then
					problem = "An attribute with this name already exists"
				end
				if not problem then
					properties:AddAttribute(values.Name, values.Type, replaced)
				end
				return problem
			end,
		})
	end

	local rowContext = {
		Properties = properties,
		Selection = selection,
		Settings = context.Settings,
		OnEnum = openEnum,
		OnPick = pick,
		OnClear = function(row)
			selection.Pick:set(nil)
			properties:Write(row, nil)
		end,
		OnEditor = function(row)
			local current = properties:Read(row)
			context.OpenEditor(row.Type.Name, current, function(value)
				properties:Write(row, value)
			end)
		end,
		OnAttributeMenu = function(row, button)
			local options = below(button)
			options.Items = {
				{
					Text = "Edit",
					OnActivated = function()
						openAttributeDialog(row)
					end,
				},
				{
					Text = "Delete",
					OnActivated = function()
						properties:Write(row, nil)
					end,
				},
			}
			if row.Type.Name == "NumberSequence" or row.Type.Name == "ColorSequence" then
				table.insert(options.Items, 1, {
					Text = "Open editor",
					OnActivated = function()
						context.OpenEditor(row.Type.Name, (properties:Read(row)), function(value)
							properties:Write(row, value)
						end)
					end,
				})
			end
			Menu.open(scope, overlay, options)
		end,
		OnRemoveTag = function(row)
			properties:SetTag(row.Text, false)
		end,
		OnAddTag = function()
			Dialog(scope, overlay, {
				Title = "Add tag",
				SubmitText = "Add",
				Fields = { { Key = "Name", Label = "Tag" } },
				OnSubmit = function(values)
					local problem = if values.Name == "" then "Enter a name" else nil
					if not problem then
						properties:SetTag(values.Name, true)
					end
					return problem
				end,
			})
		end,
		OnAddAttribute = function()
			openAttributeDialog()
		end,
		Sound = SoundPreview.new(scope, overlay, properties, selection),
	}

	VirtualList(scope, {
		Items = properties.Rows,
		RowHeight = ROW_HEIGHT,
		Equal = getmetatable(properties).isSameRow,
		CreateRow = function(rowScope, item, container)
			Row(rowScope, item, container, rowContext)
		end,
		Props = {
			Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT),
			Size = UDim2.new(1, 0, 1, -TOOLBAR_HEIGHT),
			Parent = content,
		},
	})

	local count = State.computed(scope, { properties.Rows, selection.Items }, function(rows, items)
		return if #items == 0 then -1 else #rows
	end)
	Label(scope, {
		Position = UDim2.fromOffset(16, TOOLBAR_HEIGHT + 16),
		Size = UDim2.new(1, -32, 0, 40),
		Text = State.computed(scope, { count }, function(rows)
			return if rows < 0 then "Select an instance to see its properties" else "No properties found"
		end),
		TextColor3 = Theme.color("TextMuted"),
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { count }, function(rows)
			return rows <= 0
		end),
		Parent = content,
	})
end
