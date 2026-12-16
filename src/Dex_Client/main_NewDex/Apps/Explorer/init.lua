local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local ContextMenu = require(script.ContextMenu)
local IconButton = require(script.Parent.Parent.Components.IconButton)
local Input = require(script.Parent.Parent.Core.Input)
local InstanceTree = require(script.Parent.Parent.Stores.InstanceTree)
local Label = require(script.Parent.Parent.Components.Label)
local Navigation = require(script.Navigation)
local Row = require(script.Row)
local State = require(script.Parent.Parent.Core.State)
local TextField = require(script.Parent.Parent.Components.TextField)
local Theme = require(script.Parent.Parent.Theme)
local VirtualList = require(script.Parent.Parent.Components.VirtualList)

local ROW_HEIGHT = 24
local TOOLBAR_HEIGHT = 36
local NOTICE_HEIGHT = 22
local INDENT = 16
local DRAG_DISTANCE = 6
local SCROLL_EDGE = 24 -- Dragging this close to the top or bottom of the list scrolls it
local SCROLL_SPEED = 600 -- Pixels per second, at the very edge
local RENAME_WAIT = 3 -- Seconds a rename waits for its row to appear
local NOTICE_TIME = 4 -- Seconds a short message stays below the tree

local NAVIGATION_KEYS = {
	[Enum.KeyCode.Up] = "Up",
	[Enum.KeyCode.Down] = "Down",
	[Enum.KeyCode.Left] = "Left",
	[Enum.KeyCode.Right] = "Right",
	[Enum.KeyCode.Return] = "Enter",
	[Enum.KeyCode.KeypadEnter] = "Enter",
}
-- Actions which services can't take part in, and how to say so
local NOT_FOR_SERVICES =
	{ Cut = "cut", Copy = "copied", Duplicate = "duplicated", Group = "grouped", Delete = "deleted" }

--- context: Tree, Selection, Actions, API, Overlay, IsServer and ViewModel(instance)
return function(scope, content: Frame, context)
	local tree, selection, actions = context.Tree, context.Selection, context.Actions
	local renaming = State.value(nil)
	-- What was typed for the instance being renamed, kept while rows are redrawn. Seen: its row was shown.
	-- Editor: the TextBox of the row editing it.
	local draft = { Instance = nil, Text = "", Seen = false, Started = 0, Focused = false, Editor = nil }
	local flash = State.value("") -- A short message shown below the tree
	local flashes = 0
	local dropTarget = State.value(nil) -- { Instance, Valid } while something is dragged over a row
	local cursor = nil -- The instance last clicked or moved to with the keyboard
	local list

	-- Shows a short message below the tree for a few seconds
	local function notify(text: string)
		flashes += 1
		local shown = flashes
		flash:set(text)
		task.delay(NOTICE_TIME, function()
			if flashes == shown then
				flash:set("")
			end
		end)
	end

	local menuContext = setmetatable({
		StartRename = function(instance)
			renaming:set(nil)
			draft.Instance, draft.Text, draft.Seen, draft.Started, draft.Focused =
				instance, instance.Name, false, os.clock(), false
			renaming:set(instance)
			-- The row might not exist until it's revealed
			tree:Reveal(instance)
		end,
		Notify = notify,
	}, { __index = context })

	-- Actions can report what went wrong with a Problem signal
	local problems = (actions :: any).Problem
	if type(problems) == "table" and type(problems.Connect) == "function" then
		scope:Add(problems:Connect(function(message)
			notify(tostring(message))
		end))
	end

	TextField(scope, {
		Clearable = true,
		Placeholder = "Search instances",
		Text = tree.Query,
		Props = {
			Position = UDim2.fromOffset(8, 4),
			Size = UDim2.new(1, -44, 0, Theme.Control + 2),
			Parent = content,
		},
	})
	-- The same menu as a right click or long press, for the selection
	local moreButton
	moreButton = IconButton(scope, {
		OnActivated = function()
			if #selection.Items:get() == 0 then
				notify("Select an instance first")
				return
			end
			local position = moreButton.AbsolutePosition + Vector2.new(0, moreButton.AbsoluteSize.Y)
			ContextMenu.open(scope, menuContext, position)
		end,
		Props = { Position = UDim2.new(1, -32, 0, 5), Text = "…", Parent = content },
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
		cursor = instance
		if pick then
			if instance:IsA(pick.Class) then
				selection.Pick:set(nil)
				pick.OnPicked(instance)
			elseif pick.OnRejected then
				pick.OnRejected(instance)
			end
		elseif Input.isShiftDown() then
			selection:SetRange(order(), instance)
		elseif Input.isCtrlDown() then
			selection:Toggle(instance)
		else
			selection:Set({ instance })
		end
	end

	local function openMenu(instance, position, isTouch: boolean?)
		local before = selection.Items:get()
		if not selection:Has(instance) then
			selection:Set({ instance })
		end
		cursor = instance
		ContextMenu.open(scope, menuContext, position, instance, if isTouch then before else nil)
	end

	-- Players and services stay where they are
	local function movable(instances)
		local result = {}
		for _, instance in instances do
			if not instance:IsA("Player") and not ContextMenu.isService(context.API, instance) then
				table.insert(result, instance)
			end
		end
		return result
	end

	local ghostText = State.value("")
	local ghost = Label(scope, {
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0.1,
		Size = UDim2.fromOffset(0, ROW_HEIGHT),
		Text = State.computed(scope, { ghostText, dropTarget }, function(text, target)
			return if target and not target.Valid then "  Can't move here  " else text
		end),
		TextColor3 = State.computed(scope, { dropTarget, Theme.Mode }, function(target)
			return Theme.color(if target and not target.Valid then "TextMuted" else "Text"):get()
		end),
		Visible = false,
		Parent = context.Overlay,
	})
	local function press(instance, input)
		if selection.Pick:get() then
			return
		end
		local dragged, pointer
		local dragScope = scope:Child()

		-- The row under the pointer, if the dragged instances could be dropped on it
		local function rowAt(position)
			local index = Input.isTopmost(list.Frame, position) and list:IndexAt(position)
			return index and tree.Rows:get()[index]
		end
		-- Whether the dragged instances can be moved into target
		local function canDrop(target): boolean
			return target ~= instance and Navigation.canDrop(dragged, target)
		end
		-- Outlines the row the dragged instances would go into
		local function aim(position)
			local row = rowAt(position)
			local current = dropTarget:get()
			if not row then
				dropTarget:set(nil)
			elseif not current or current.Instance ~= row.Instance then
				dropTarget:set({ Instance = row.Instance, Valid = canDrop(row.Instance) })
			end
		end
		-- Scrolls while the pointer is near the top or bottom of the list
		local function scroll(deltaTime: number)
			local frame = list.Frame
			local origin, size = frame.AbsolutePosition, frame.AbsoluteWindowSize
			if not pointer or pointer.X < origin.X or pointer.X > origin.X + size.X then
				return
			end
			local up = math.clamp((origin.Y + SCROLL_EDGE - pointer.Y) / SCROLL_EDGE, 0, 1)
			local down = math.clamp((pointer.Y - (origin.Y + size.Y - SCROLL_EDGE)) / SCROLL_EDGE, 0, 1)
			local canvas = frame.CanvasPosition
			local bottom = math.max(0, frame.AbsoluteCanvasSize.Y - size.Y)
			local y = math.clamp(canvas.Y + (down - up) * SCROLL_SPEED * deltaTime, 0, bottom)
			if y ~= canvas.Y then
				frame.CanvasPosition = Vector2.new(canvas.X, y)
				aim(pointer)
			end
		end

		Input.drag(scope, input, function(position, delta)
			if not dragged and delta.Magnitude >= DRAG_DISTANCE then
				dragged = movable(if selection:Has(instance) then selection.Items:get() else { instance })
				if #dragged > 0 then
					ghostText:set(if #dragged == 1 then `  {dragged[1].Name}  ` else `  {#dragged} instances  `)
					ghost.Visible = true
					dragScope:Connect(RunService.RenderStepped, scroll)
				end
			end
			if dragged and #dragged > 0 then
				pointer = position
				ghost.Position = UDim2.fromOffset(position.X + 12, position.Y + 4)
				aim(position)
			end
		end, function(position)
			dragScope:Destroy()
			ghost.Visible = false
			dropTarget:set(nil)
			local target = dragged and #dragged > 0 and rowAt(position)
			if target and canDrop(target.Instance) then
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
				Draft = draft,
				DropTarget = dropTarget,
				OnPressed = press,
				OnSelected = select,
				OnMenu = openMenu,
				OnRenamed = function(instance, text)
					task.spawn(function()
						actions:SetProperty(instance, "Name", text)
						if context.IsServer then
							tree:Relocate(instance) -- Shows the new name, the server view doesn't change it locally
						end
					end)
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
	-- A rename ends when its instance leaves the tree, or doesn't show up in it soon enough
	scope:Add(tree.Rows:onChange(function(rows)
		local instance = renaming:get()
		if not instance then
			return
		end
		local late = not draft.Seen and os.clock() - draft.Started > RENAME_WAIT
		for _, row in rows do
			if row.Instance == instance then
				if late then
					renaming:set(nil) -- Starting it now would take the focus from whatever the user went on to
				else
					draft.Seen = true
				end
				return
			end
		end
		if draft.Seen or late then
			renaming:set(nil)
		end
	end))

	Label(scope, {
		Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT + 20),
		Size = UDim2.new(1, 0, 0, 20),
		Text = State.computed(
			scope,
			{ tree.Searching, tree.Loading, tree.Problem },
			function(searching, loading, problem)
				if loading then
					return "Loading the server's view..."
				elseif problem then
					return problem
				end
				return if searching then "Searching..." else "No instances found"
			end
		),
		TextColor3 = Theme.color("TextMuted"),
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { tree.Rows }, function(rows)
			return #rows == 0
		end),
		Parent = content,
	})

	local notice = State.computed(
		scope,
		{ tree.Notice, tree.Searching, tree.Rows, tree.Problem, flash },
		function(text, searching, rows, problem, flashed)
			if flashed ~= "" then
				return flashed
			elseif searching and #rows > 0 then
				return "Searching..." -- The rows are from before
			elseif #rows == 0 and problem ~= nil and text == problem then
				return "" -- Shown in the middle instead
			end
			return text
		end
	)
	Label(scope, {
		BackgroundColor3 = Theme.color("SurfaceRaised"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 0, 1, -NOTICE_HEIGHT),
		Size = UDim2.new(1, 0, 0, NOTICE_HEIGHT),
		Text = notice,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Center,
		Visible = State.computed(scope, { notice }, function(text)
			return text ~= ""
		end),
		Parent = content,
	})
	-- The list ends above the notice, so its last row can still be seen and clicked
	scope:Add(notice:observe(function(text)
		list.Frame.Size = UDim2.new(1, 0, 1, -TOOLBAR_HEIGHT - (if text ~= "" then NOTICE_HEIGHT else 0))
	end))

	-- The index of the instance's row, or nil if it isn't shown
	local function indexOf(rows, instance): number?
		for index, row in rows do
			if row.Instance == instance then
				return index
			end
		end
		return nil
	end

	-- Moves through the tree with the arrow keys and Enter, from the row last clicked or moved to
	local function navigate(key: string)
		local rows, selected = tree.Rows:get(), selection.Items:get()
		local index = nil
		if cursor ~= nil and selection:Has(cursor) then
			index = indexOf(rows, cursor)
		end
		if not index and #selected > 0 then
			index = indexOf(rows, selected[#selected])
		end
		local action, target = Navigation.resolve(rows, index, key, function(instance)
			return tree:HasChildren(instance)
		end)
		if action == "Select" and target then
			local instance = rows[target].Instance
			if Input.isShiftDown() and #selected > 0 and (key == "Up" or key == "Down") then
				selection:SetRange(order(), instance)
			else
				selection:Set({ instance })
			end
			cursor = instance
			list:ScrollTo(target)
		elseif target and (action == "Expand" or action == "Collapse") then
			tree:SetExpanded(rows[target].Instance, action == "Expand")
		end
	end

	-- Only while hovering the list, so Delete doesn't hit something by accident. Keys typed into a text box,
	-- including Roblox's chat and console, come as processed.
	scope:Connect(UserInputService.InputBegan, function(input, processed)
		if
			processed
			or input.UserInputType ~= Enum.UserInputType.Keyboard
			or UserInputService:GetFocusedTextBox()
			or not Input.isTopmost(list.Frame, Input.pointer())
		then
			return
		end
		local key = input.KeyCode
		local picking = selection.Pick:get() ~= nil
		if key == Enum.KeyCode.Escape then
			if picking then
				selection.Pick:set(nil)
			elseif #selection.Items:get() > 0 then
				selection:Set({})
			end
			return
		elseif NAVIGATION_KEYS[key] then
			if not picking then -- Selecting would end the pick
				navigate(NAVIGATION_KEYS[key])
			end
			return
		elseif key == Enum.KeyCode.A and Input.isCtrlDown() then
			if not picking then
				selection:Set(order())
			end
			return
		end

		local selected = selection.Items:get()
		if #selected == 0 then
			return
		end
		local method
		if key == Enum.KeyCode.F2 and #selected == 1 and not selected[1]:IsA("Player") then
			menuContext.StartRename(selected[1])
		elseif key == Enum.KeyCode.Delete or key == Enum.KeyCode.Backspace then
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
		if method and NOT_FOR_SERVICES[method] and ContextMenu.hasService(context.API, selected) then
			notify(`Services can't be {NOT_FOR_SERVICES[method]}`)
		elseif method == "Delete" then
			ContextMenu.delete(scope, menuContext, selected)
		elseif method then
			task.spawn(actions[method], actions, selected)
		end
	end)
end
