local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local ContextMenu = require(script.ContextMenu)
local Corner = require(script.Parent.Parent.Components.Corner)
local IconButton = require(script.Parent.Parent.Components.IconButton)
local Input = require(script.Parent.Parent.Core.Input)
local InstanceTree = require(script.Parent.Parent.Stores.InstanceTree)
local Label = require(script.Parent.Parent.Components.Label)
local Navigation = require(script.Navigation)
local New = require(script.Parent.Parent.Core.New)
local Row = require(script.Row)
local Selection = require(script.Parent.Parent.Stores.Selection)
local ServerTree = require(script.Parent.Parent.Stores.ServerTree)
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

--[[
	What the app is given: a view's stores, the API dump, the ScreenGui for menus and dialogs, whether it's
	the server view, what View Model does, and Solid, which puts a backing behind the toolbar for a
	see-through window
]]
export type Context = {
	Tree: InstanceTree.InstanceTree | ServerTree.ServerTree,
	Selection: Selection.Selection,
	Actions: any, -- The view's Actions.Instances, which apps can't name
	API: any,
	Overlay: ScreenGui,
	IsServer: boolean,
	ViewModel: (instance: Instance) -> (),
	Solid: boolean?,
}

return function(scope, content: Frame, context: Context)
	local tree, selection, actions = context.Tree, context.Selection, context.Actions
	if context.Solid then
		-- In a see-through window, only the list shows the game: the toolbar stays solid
		local backing = New(scope, "Frame", {
			Name = "ToolbarBacking",
			BackgroundColor3 = Theme.color("Surface"),
			Size = UDim2.new(1, 0, 0, TOOLBAR_HEIGHT),
			ZIndex = 0,
			Parent = content,
		})
		Theme.glass(scope, backing, "Surface")
	end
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
			Name = "SearchBox",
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
		Props = { Name = "MoreButton", Position = UDim2.new(1, -32, 0, 5), Text = "…", Parent = content },
	})

	local function order()
		local instances = {}
		for _, row in tree.Rows:get() do
			if row.Instance then -- Not the row hidden services are folded under
				table.insert(instances, row.Instance)
			end
		end
		return instances
	end

	local scrollNearEdge -- Defined once the list exists
	local boxing = false -- A box selection is being dragged, so the click that ends it doesn't select a row
	local function select(instance)
		if boxing then
			return
		end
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
		Name = "DragGhost",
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
	-- Scrolls while the pointer is near the top or bottom of the list, returns whether it did
	scrollNearEdge = function(pointer, deltaTime: number): boolean
		local frame = list.Frame
		local origin, size = frame.AbsolutePosition, frame.AbsoluteWindowSize
		if pointer.X < origin.X or pointer.X > origin.X + size.X then
			return false
		end
		local up = math.clamp((origin.Y + SCROLL_EDGE - pointer.Y) / SCROLL_EDGE, 0, 1)
		local down = math.clamp((pointer.Y - (origin.Y + size.Y - SCROLL_EDGE)) / SCROLL_EDGE, 0, 1)
		local canvas = frame.CanvasPosition
		local bottom = math.max(0, frame.AbsoluteCanvasSize.Y - size.Y)
		local y = math.clamp(canvas.Y + (down - up) * SCROLL_SPEED * deltaTime, 0, bottom)
		if y == canvas.Y then
			return false
		end
		frame.CanvasPosition = Vector2.new(canvas.X, y)
		return true
	end

	--[[
		Drags a box from where the pointer was pressed, and selects the rows it covers. It's drawn in the
		list's canvas, so it stays with the rows when the list scrolls. Ctrl or Shift adds to the selection.
		A click without a drag clears the selection if clearOnClick: below the rows, not on a row's blank space,
		where the click selects the row.
	]]
	local function boxSelect(input, clearOnClick: boolean)
		local frame = list.Frame
		local function canvasY(position): number
			return position.Y - frame.AbsolutePosition.Y + frame.CanvasPosition.Y
		end
		local function canvasX(position): number
			return position.X - frame.AbsolutePosition.X + frame.CanvasPosition.X
		end
		local start = Vector2.new(canvasX(input.Position), canvasY(input.Position))
		local adding = Input.isCtrlDown() or Input.isShiftDown()
		local before = if adding then selection.Items:get() else {}
		local boxScope = scope:Child()
		local box, pointer = nil, nil

		local function update()
			if not pointer then
				return
			end
			local x, y = canvasX(pointer), canvasY(pointer)
			local width = math.max(frame.AbsoluteCanvasSize.X, frame.AbsoluteWindowSize.X)
			local height = math.max(frame.AbsoluteCanvasSize.Y, frame.AbsoluteWindowSize.Y)
			x, y = math.clamp(x, 0, width), math.clamp(y, 0, height)
			local left, top = math.min(start.X, x), math.min(start.Y, y)
			box.Position = UDim2.fromOffset(left, top)
			box.Size = UDim2.fromOffset(math.abs(x - start.X), math.abs(y - start.Y))

			local rows = tree.Rows:get()
			local first = math.floor(top / ROW_HEIGHT) + 1
			local last = math.min(#rows, math.floor(math.max(start.Y, y) / ROW_HEIGHT) + 1)
			local chosen, seen = table.clone(before), {}
			for _, instance in before do
				seen[instance] = true
			end
			for index = math.max(1, first), last do
				local instance = rows[index].Instance
				if instance and not seen[instance] then
					seen[instance] = true
					table.insert(chosen, instance)
				end
			end
			selection:Set(chosen)
		end

		Input.drag(scope, input, function(position, delta)
			if not box then
				if delta.Magnitude < DRAG_DISTANCE then
					return
				end
				boxing = true
				box = New(boxScope, "Frame", {
					Name = "SelectionBox",
					BackgroundColor3 = Theme.color("Accent"),
					BackgroundTransparency = 0.85,
					ZIndex = 20,
					Parent = frame,
				})
				Corner(boxScope, box, "Small")
				New(boxScope, "UIStroke", {
					Color = Theme.color("Accent"),
					Transparency = 0.3,
					Thickness = 1,
					Parent = box,
				})
				boxScope:Connect(RunService.RenderStepped, function(deltaTime)
					if pointer and scrollNearEdge(pointer, deltaTime) then
						update()
					end
				end)
			end
			pointer = position
			update()
		end, function()
			boxScope:Destroy()
			if not box and not adding and clearOnClick then
				selection:Set({}) -- A click on empty space
			end
			task.defer(function()
				boxing = false
			end)
		end)
	end

	local function press(instance, input, onName: boolean?)
		if selection.Pick:get() then
			return
		end
		if onName == false and input.UserInputType == Enum.UserInputType.MouseButton1 then
			boxSelect(input, false)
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
			if not row or not row.Instance then
				dropTarget:set(nil)
			elseif not current or current.Instance ~= row.Instance then
				dropTarget:set({ Instance = row.Instance, Valid = canDrop(row.Instance) })
			end
		end
		local function scroll(deltaTime: number)
			if pointer and scrollNearEdge(pointer, deltaTime) then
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
				local at = Input.toOffset(ghost.Parent, position)
				ghost.Position = UDim2.fromOffset(at.X + 12, at.Y + 4)
				aim(position)
			end
		end, function(position)
			dragScope:Destroy()
			ghost.Visible = false
			dropTarget:set(nil)
			local target = dragged and #dragged > 0 and rowAt(position)
			if target and target.Instance and canDrop(target.Instance) then
				task.spawn(actions.Move, actions, dragged, target.Instance)
			end
		end)
	end

	-- Where each instance is in the list, worked out again when the rows change, so a row can tell
	-- whether the rows next to it are selected
	local rowIndex = nil
	scope:Add(tree.Rows:onChange(function()
		rowIndex = nil
	end))
	local function neighborSelected(instance, offset: number): boolean
		local rows = tree.Rows:get()
		if not rowIndex then
			rowIndex = {}
			for index, row in rows do
				if row.Instance then
					rowIndex[row.Instance] = index
				end
			end
		end
		local index = rowIndex[instance]
		local neighbor = index and rows[index + offset]
		return neighbor ~= nil and neighbor.Instance ~= nil and selection:Has(neighbor.Instance)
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
				OnInsert = function(instance, position)
					ContextMenu.openInsert(scope, menuContext, position, { instance })
				end,
				Rows = tree.Rows,
				NeighborSelected = neighborSelected,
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
			Name = "TreeList",
			Position = UDim2.fromOffset(0, TOOLBAR_HEIGHT),
			Size = UDim2.new(1, 0, 1, -TOOLBAR_HEIGHT),
			Parent = content,
		},
	})
	-- A drag from the empty space below the rows selects with a box
	scope:Connect(list.Frame.InputBegan, function(input)
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			and not selection.Pick:get()
			and list:IndexAt(input.Position) == nil
			and Input.isTopmost(list.Frame, input.Position)
		then
			boxSelect(input, true)
		end
	end)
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
		Name = "EmptyMessage",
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
		Name = "Notice",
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
			return instance ~= nil and tree:HasChildren(instance)
		end)
		if action == "Select" and target and rows[target].Fold then
			-- Steps over the row hidden services are folded under
			target += if key == "Up" then -1 else 1
			if not rows[target] then
				return
			end
		end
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

	--[[
		While the pointer is over the list, the arrow keys move through it instead of the character:
		an action bound above the character controls takes them. It does the moving itself, as the
		keys may then come to InputBegan as processed.
	]]
	local ARROWS = { Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right }
	local arrowAction = `NewDex_ExplorerArrows_{math.random(1, 1e9)}`
	local arrowsBound = false
	--[[
		Games with Server Authority, or PlayerScriptsUseInputActionSystem on, move the character with the
		Input Action System instead. A context above theirs that sinks the arrows stops it there: its
		bindings take the keys from every context below it. Engines without it skip this.
	]]
	local arrowContext = nil
	pcall(function()
		local context = Instance.new("InputContext")
		context.Name = "NewDex_ExplorerArrows"
		context.Priority = 100000
		context.Sink = true
		context.Enabled = false
		local action = Instance.new("InputAction")
		action.Name = "Arrows"
		action.Parent = context
		for _, key in { Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right } do
			local binding = Instance.new("InputBinding")
			binding.Name = key.Name
			binding.KeyCode = key
			binding.Parent = action
		end
		context.Parent = list.Frame:FindFirstAncestorWhichIsA("LayerCollector") or list.Frame
		arrowContext = scope:Add(context)
	end)
	local function holdArrows(hold: boolean)
		if hold == arrowsBound then
			return
		end
		arrowsBound = hold
		if arrowContext then
			pcall(function()
				arrowContext.Enabled = hold
			end)
		end
		if hold then
			ContextActionService:BindActionAtPriority(arrowAction, function(_, state, input)
				if state ~= Enum.UserInputState.Begin then
					return Enum.ContextActionResult.Sink
				end
				if UserInputService:GetFocusedTextBox() then
					return Enum.ContextActionResult.Pass
				end
				if selection.Pick:get() == nil then
					navigate(NAVIGATION_KEYS[input.KeyCode])
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value + 1, table.unpack(ARROWS))
		else
			ContextActionService:UnbindAction(arrowAction)
		end
	end
	local function checkPointer()
		holdArrows(list.Frame.Visible and Input.isTopmost(list.Frame, Input.pointer()))
	end
	scope:Connect(UserInputService.InputChanged, function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			checkPointer()
		end
	end)
	-- Windows can move, close or cover the list while the pointer stays still
	local checked = 0
	scope:Connect(RunService.Heartbeat, function(delta)
		checked += delta
		if checked >= 0.25 then
			checked = 0
			checkPointer()
		end
	end)
	scope:Add(function()
		holdArrows(false)
	end)

	-- Only while hovering the list, so Delete doesn't hit something by accident. Keys typed into a text box,
	-- including Roblox's chat and console, come as processed.
	-- Escape clears the selection, or stops picking. Roblox takes Escape for its menu, which a game can't
	-- stop, so this runs even though the key was processed.
	local function escape()
		if not Input.isTopmost(list.Frame, Input.pointer()) or UserInputService:GetFocusedTextBox() then
			return
		end
		if selection.Pick:get() ~= nil then
			selection.Pick:set(nil)
		elseif #selection.Items:get() > 0 then
			selection:Set({})
		end
	end
	-- Some clients don't pass Escape to games at all, only open the menu: if it opens while the pointer is
	-- over the Explorer, that was Escape, since the menu's own button is elsewhere
	pcall(function()
		scope:Connect(GuiService.MenuOpened, escape)
	end)

	scope:Connect(UserInputService.InputBegan, function(input, processed)
		if input.KeyCode == Enum.KeyCode.Escape and input.UserInputType == Enum.UserInputType.Keyboard then
			escape()
			return
		end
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
		if NAVIGATION_KEYS[key] then
			if arrowsBound and table.find(ARROWS, key) then
				return -- The action moved already
			end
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
