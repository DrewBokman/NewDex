local UserInputService = game:GetService("UserInputService")

local ContextMenu = require(script.ContextMenu)
local Input = require(script.Parent.Parent.Core.Input)
local InstanceTree = require(script.Parent.Parent.Stores.InstanceTree)
local Label = require(script.Parent.Parent.Components.Label)
local New = require(script.Parent.Parent.Core.New)
local Row = require(script.Row)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.Parent.Components.VirtualList)

local ROW_HEIGHT = 24
local TOOLBAR_HEIGHT = 36
local INDENT = 16
local DRAG_DISTANCE = 6

--- context: Tree, Selection, Actions, API, Overlay and ViewModel(instance)
return function(scope, content: Frame, context)
	local tree, selection, actions = context.Tree, context.Selection, context.Actions
	local renaming = State.value(nil)
	local list

	local menuContext = setmetatable({
		StartRename = function(instance)
			-- The row might not exist until it's revealed
			renaming:set(nil)
			renaming:set(instance)
			tree:Reveal(instance)
		end,
	}, { __index = context })

	TextField(scope, {
		Clearable = true,
		Placeholder = "Search instances",
		Text = tree.Query,
		Props = {
			Position = UDim2.fromOffset(8, 4),
			Size = UDim2.new(1, -16, 0, Theme.Control + 2),
			Parent = content,
		},
	})

	local function order()
		local instances = {}
		for index, row in tree.Rows:get() do
			instances[index] = row.Instance
		end
		return instances
	end

	local function select(instance)
		local pick = selection.Pick:get()
		if pick then
			if instance:IsA(pick.Class) then
				selection.Pick:set(nil)
				pick.OnPicked(instance)
			end
		elseif Input.isShiftDown() then
			selection:SetRange(order(), instance)
		elseif Input.isCtrlDown() then
			selection:Toggle(instance)
		else
			selection:Set({ instance })
		end
	end

	local function openMenu(instance, position)
		if not selection:Has(instance) then
			selection:Set({ instance })
		end
		ContextMenu.open(scope, menuContext, position)
	end

	local ghost = Label(scope, {
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0.1,
		Size = UDim2.fromOffset(0, ROW_HEIGHT),
		Visible = false,
		Parent = context.Overlay,
	})
	local function press(instance, input)
		if selection.Pick:get() then
			return
		end
		local dragged
		Input.drag(scope, input, function(position, delta)
			if not dragged and delta.Magnitude >= DRAG_DISTANCE then
				dragged = if selection:Has(instance) then selection.Items:get() else { instance }
				ghost.Text = if #dragged == 1 then `  {instance.Name}  ` else `  {#dragged} instances  `
			end
			if dragged then
				ghost.Visible = true
				ghost.Position = UDim2.fromOffset(position.X + 12, position.Y + 4)
			end
		end, function(position)
			ghost.Visible = false
			local index = dragged and Input.isTopmost(list.Frame, position) and list:IndexAt(position)
			local target = index and tree.Rows:get()[index]
			if target and target.Instance ~= instance and not table.find(dragged, target.Instance) then
				task.spawn(actions.Move, actions, dragged, target.Instance)
			end
		end)
	end

	list = VirtualList(scope, {
		Items = tree.Rows,
		RowHeight = ROW_HEIGHT,
		Equal = InstanceTree.isSameRow,
		MinWidth = State.computed(scope, { tree.MaxDepth }, function(depth)
			return if depth > 8 then depth * INDENT + 180 else 0
		end),
		CreateRow = function(rowScope, item, container)
			Row(rowScope, item, container, {
				Tree = tree,
				Selection = selection,
				Renaming = renaming,
				OnPressed = press,
				OnSelected = select,
				OnMenu = openMenu,
				OnRenamed = function(instance, text)
					task.spawn(actions.SetProperty, actions, instance, "Name", text)
				end,
			})
		end,
		Props = {
			Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT),
			Size = UDim2.new(1, 0, 1, -TOOLBAR_HEIGHT),
			Parent = content,
		},
	})
	scope:Add(tree.Revealed:Connect(function(index)
		list:ScrollTo(index)
	end))

	Label(scope, {
		Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT + 20),
		Size = UDim2.new(1, 0, 0, 20),
		Text = State.computed(scope, { tree.Searching }, function(searching)
			return if searching then "Searching..." else "No instances found"
		end),
		TextColor3 = Theme.color("TextMuted"),
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { tree.Rows }, function(rows)
			return #rows == 0
		end),
		Parent = content,
	})

	Label(scope, {
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 0, 1, -22),
		Size = UDim2.new(1, 0, 0, 22),
		Text = tree.Notice,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { tree.Notice }, function(text)
			return text ~= ""
		end),
		Parent = content,
	})

	-- Only while hovering the list, so Delete doesn't hit something by accident
	scope:Connect(UserInputService.InputBegan, function(input)
		if
			input.UserInputType ~= Enum.UserInputType.Keyboard
			or UserInputService:GetFocusedTextBox()
			or not Input.isTopmost(list.Frame, Input.pointer())
		then
			return
		end
		local selected, key = selection.Items:get(), input.KeyCode
		if #selected == 0 then
			return
		end
		local method
		if key == Enum.KeyCode.F2 and #selected == 1 and not selected[1]:IsA("Player") then
			menuContext.StartRename(selected[1])
		elseif key == Enum.KeyCode.Delete then
			method = "Delete"
		elseif Input.isCtrlDown() then
			method = (key == Enum.KeyCode.X and "Cut")
				or (key == Enum.KeyCode.C and "Copy")
				or (key == Enum.KeyCode.D and "Duplicate")
				or (key == Enum.KeyCode.G and "Group")
				or (key == Enum.KeyCode.U and "Ungroup")
				or (key == Enum.KeyCode.V and Input.isShiftDown() and "Paste")
				or nil
		end
		if method then
			task.spawn(actions[method], actions, selected)
		end
	end)
end
