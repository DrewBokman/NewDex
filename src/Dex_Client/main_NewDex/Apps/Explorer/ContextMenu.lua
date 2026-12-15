local Dialog = require(script.Parent.Parent.Parent.Components.Dialog)
local Menu = require(script.Parent.Parent.Parent.Components.Menu)

local CALLABLE = { "BaseRemoteEvent", "RemoteFunction", "BindableEvent", "BindableFunction" }

local ContextMenu = {}

local function isAny(instances, className: string): boolean
	for _, instance in instances do
		if instance:IsA(className) then
			return true
		end
	end
	return false
end

--- Opens the list of classes which can be created within the selection.
function ContextMenu.openInsert(scope, context, position: Vector2)
	local groups = { {}, {} }
	for name, class in context.API.Classes do
		if not class.Tags.NotCreatable and not class.Tags.Service then
			table.insert(groups[if class.Tags.Deprecated then 2 else 1], name)
		end
	end

	local parents = context.Selection.Items:get()
	local items = {}
	for index, names in groups do
		table.sort(names)
		if index == 2 and #names > 0 then
			table.insert(items, { Divider = true, Text = "Deprecated" })
		end
		for _, name in names do
			table.insert(items, {
				Text = name,
				Class = name,
				OnActivated = function()
					task.spawn(context.Actions.Insert, context.Actions, name, parents)
				end,
			})
		end
	end
	Menu.open(scope, context.Overlay, { Items = items, MaxHeight = 420, Position = position, Searchable = true })
end

function ContextMenu.open(scope, context, position: Vector2)
	local actions, tree = context.Actions, context.Tree
	local selected = context.Selection.Items:get()
	local first = selected[1]
	if not first then
		return
	end
	local hasPlayer = isAny(selected, "Player")
	local items = {}

	local function add(text, icon, method, shortcut, disabled)
		table.insert(items, {
			Text = text,
			Icon = icon,
			Shortcut = shortcut,
			Disabled = disabled,
			OnActivated = if type(method) == "string"
				then function()
					task.spawn(actions[method], actions, selected)
				end
				else method,
		})
	end
	local function divide()
		table.insert(items, { Divider = true })
	end

	if not hasPlayer then
		add("Cut", "Cut", "Cut", "Ctrl+X")
		add("Copy", "Copy", "Copy", "Ctrl+C")
	end
	add("Paste Into", "Paste", "Paste", "Ctrl+Shift+V", not actions:CanPaste())
	if not hasPlayer then
		add("Duplicate", "Copy", "Duplicate", "Ctrl+D")
	end
	add("Delete", "Delete", "Delete", "Del")
	if not hasPlayer then
		add("Rename", "Rename", function()
			context.StartRename(first)
		end, "F2", #selected ~= 1)
		divide()
		add("Group", "Group", "Group", "Ctrl+G")
		add("Ungroup", "Ungroup", "Ungroup", "Ctrl+U", not isAny(selected, "Model"))
	end
	divide()
	add("Select Children", "SelectChildren", "SelectChildren")
	add("Jump to Parent", "JumpToParent", "SelectParents")
	add("Expand All", nil, function()
		tree:SetAllExpanded(selected, true)
	end)
	add("Collapse All", nil, function()
		tree:SetAllExpanded(selected, false)
	end)
	if tree.Query:get() ~= "" then
		add("Clear Search and Jump to", nil, function()
			tree:ClearSearchAndReveal(first)
		end)
	end
	divide()
	add("Insert Object", "InsertObject", function()
		ContextMenu.openInsert(scope, context, position)
	end)
	-- These fire from the client, so hide them in the server view
	for _, className in if context.IsServer then {} else CALLABLE do
		if first:IsA(className) then
			add("Call Function", "CallFunction", function()
				Dialog(scope, context.Overlay, {
					Title = `Call {first.Name}`,
					SubmitText = "Call",
					Fields = { { Key = "Arguments", Label = "Arguments", Placeholder = 'e.g. "player1", 42, true' } },
					OnSubmit = function(values)
						task.spawn(function()
							local problem = actions:Call(first, values.Arguments)
							if problem then
								warn(`Failed to call {first:GetFullName()}: {problem}`)
							end
						end)
						return nil
					end,
				})
			end)
			break
		end
	end
	add("Show Path", nil, function()
		Dialog(scope, context.Overlay, {
			Title = first.Name,
			Message = `{first.ClassName}\n\n{actions:GetPath(first)}`,
		})
	end)
	if isAny(selected, "PVInstance") then
		add("Teleport To", "TeleportTo", "TeleportTo")
		local viewable = if typeof(first) == "Instance" then first else first.Instance
		if #selected == 1 and viewable and not first:IsA("WorldRoot") and not first:IsA("Terrain") then
			add("View Model", nil, function()
				context.ViewModel(viewable)
			end)
		end
	end
	if hasPlayer then
		add("Select Character", nil, "SelectCharacters")
	end

	Menu.open(scope, context.Overlay, { Items = items, Position = position, Width = 230 })
end

return ContextMenu
