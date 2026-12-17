local Dialog = require(script.Parent.Parent.Parent.Components.Dialog)
local Format = require(script.Parent.Format)
local Menu = require(script.Parent.Parent.Parent.Components.Menu)

local CALLABLE = { "BaseRemoteEvent", "RemoteFunction", "BindableEvent", "BindableFunction" }
local CONFIRM_COUNT = 10 -- Deleting more instances than this asks first
local WAIT_DELAY = 0.3 -- A function that takes longer to return shows that it's being waited for

local ContextMenu = {}

local function isAny(instances, className: string): boolean
	for _, instance in instances do
		if instance:IsA(className) then
			return true
		end
	end
	return false
end

-- The client instance an item stands for: itself, or a RemoteInstance's replicated copy, if there's one
local function toLocal(instance): Instance?
	return if typeof(instance) == "Instance" then instance else instance.Instance
end

--- Whether the instance is a service, which can't be deleted, copied or moved.
function ContextMenu.isService(api, instance): boolean
	local class = api.Classes[instance.ClassName]
	return class ~= nil and class.Tags.Service == true
end

--- Whether any of the instances is a service
function ContextMenu.hasService(api, instances): boolean
	for _, instance in instances do
		if ContextMenu.isService(api, instance) then
			return true
		end
	end
	return false
end

-- Whether one of the instances is a model that can be ungrouped. Workspace is a model, but can't be.
local function canUngroup(instances): boolean
	for _, instance in instances do
		if instance:IsA("Model") and not instance:IsA("WorldRoot") then
			return true
		end
	end
	return false
end

-- Whether one of the instances is a part or model on this client, which can be teleported to. Workspace
-- and Terrain have no top to stand on.
local function canTeleport(instances, actions): boolean
	-- With Server Authority the server teleports, so parts it alone has work too
	local onServer = type(actions.teleportsOnServer) == "function" and actions.teleportsOnServer()
	for _, item in instances do
		local instance = if onServer then item else toLocal(item)
		local canStandOn = instance
			and instance:IsA("PVInstance")
			and not instance:IsA("WorldRoot")
			and not instance:IsA("Terrain")
		if canStandOn then
			return true
		end
	end
	return false
end

--- Deletes instances. Asks first when that removes a player, many instances, or anything in the server view.
function ContextMenu.delete(scope, context, instances)
	local actions = context.Actions
	local players = 0
	for _, instance in instances do
		if instance:IsA("Player") then
			players += 1
		end
	end
	if players == 0 and #instances <= CONFIRM_COUNT and not context.IsServer then
		task.spawn(actions.Delete, actions, instances)
		return
	end
	local message = "This can't be undone."
	if players == 1 then
		message = `Deleting a player disconnects them from the game. {message}`
	elseif players > 1 then
		message = `Deleting players disconnects them from the game. {message}`
	end
	Dialog(scope, context.Overlay, {
		Title = if #instances == 1 then `Delete {instances[1].Name}?` else `Delete {#instances} instances?`,
		Message = message,
		SubmitText = "Delete",
		OnSubmit = function()
			task.spawn(actions.Delete, actions, instances)
			return nil
		end,
	})
end

-- Calls a remote or bindable with the arguments typed in, then shows what it returned or why it failed.
local function call(scope, context, target, text: string)
	local isFunction = target:IsA("RemoteFunction") or target:IsA("BindableFunction")
	local waiting = scope:Child()
	if isFunction then
		task.delay(WAIT_DELAY, function()
			if not waiting:IsDestroyed() then
				Dialog(waiting, context.Overlay, { Title = `Calling {target.Name}...`, Message = "Waiting for it to return." })
			end
		end)
	end
	-- Call returns true and the results, or false and the error
	local ok, outcome = context.Actions:Call(target, text)
	waiting:Destroy()
	local problem = if ok then nil else tostring(outcome)
	local results = if ok then outcome else nil

	if problem then
		warn(`Failed to call {target:GetFullName()}: {problem}`)
	end
	if scope:IsDestroyed() then
		return
	elseif problem then
		Dialog(scope, context.Overlay, { Title = `Couldn't call {target.Name}`, Message = problem })
	elseif not isFunction then
		print(`Fired {target:GetFullName()}`)
		context.Notify(`Fired {target.Name}`)
	elseif type(results) == "table" and type(results.n) == "number" then
		local values = Format.values(results)
		print(`{target:GetFullName()} returned {if results.n == 0 then "nothing" else values}`)
		Dialog(scope, context.Overlay, {
			Title = `{target.Name} returned`,
			Message = if results.n == 0 then "Nothing." else nil,
			Code = if results.n > 0 then values else nil,
		})
	else
		Dialog(scope, context.Overlay, { Title = `Called {target.Name}`, Message = "It ran without errors." })
	end
end

-- The Insert Object list's groups, in order. A class goes in the first whose bases include it or one of
-- its superclasses.
local INSERT_GROUPS = {
	{ "Scripts", { "LuaSourceContainer" } },
	{ "Parts and Models", { "BasePart", "Model", "PVInstance" } },
	{ "GUI", { "GuiBase", "UIBase", "UIComponent" } },
	{
		"Constraints and Attachments",
		{ "Constraint", "Attachment", "JointInstance", "WeldConstraint", "NoCollisionConstraint" },
	},
	{
		"Lights and Effects",
		{
			"Light",
			"ParticleEmitter",
			"Beam",
			"Trail",
			"PostEffect",
			"Fire",
			"Smoke",
			"Sparkles",
			"Explosion",
			"Highlight",
			"Atmosphere",
			"Sky",
			"Clouds",
		},
	},
	{ "Sound", { "Sound", "SoundEffect", "SoundGroup" } },
	{
		"Events",
		{ "RemoteEvent", "UnreliableRemoteEvent", "RemoteFunction", "BindableEvent", "BindableFunction" },
	},
	{ "Values", { "ValueBase" } },
	{ "Animation", { "Animation", "AnimationController", "Animator", "KeyframeSequence", "Keyframe", "Pose" } },
	{ "Humanoids", { "Humanoid", "HumanoidDescription", "Accessory", "Clothing", "CharacterAppearance" } },
	{ "Meshes and Decals", { "DataModelMesh", "FaceInstance", "SurfaceAppearance", "MaterialVariant" } },
}
local FREQUENT_COUNT = 10
-- Shown first until enough things have been inserted
local COMMON = {
	"Part",
	"Model",
	"Folder",
	"Script",
	"LocalScript",
	"ModuleScript",
	"ScreenGui",
	"Frame",
	"TextLabel",
	"UICorner",
}
local inserted = {} -- How many times each class was inserted this session
local insertOrder = {} -- When each class was last inserted, to break ties

local function groupOf(class): string
	local names = {}
	local current = class
	while current do
		names[current.Name] = true
		current = current.Superclass
	end
	for _, group in INSERT_GROUPS do
		for _, base in group[2] do
			if names[base] then
				return group[1]
			end
		end
	end
	return "Other"
end

--- The classes most inserted this session, then the common ones, up to FREQUENT_COUNT
local function frequent(creatable): { string }
	local used = {}
	for name in inserted do
		if creatable[name] then
			table.insert(used, name)
		end
	end
	table.sort(used, function(a, b)
		if inserted[a] ~= inserted[b] then
			return inserted[a] > inserted[b]
		end
		return insertOrder[a] > insertOrder[b]
	end)
	local result = {}
	for _, name in used do
		if #result < FREQUENT_COUNT then
			table.insert(result, name)
		end
	end
	for _, name in COMMON do
		if #result < FREQUENT_COUNT and creatable[name] and not table.find(result, name) then
			table.insert(result, name)
		end
	end
	return result
end

--- Opens the list of classes which can be created within parents, or the selection: the frequently used
--- first, then the rest by kind, then the deprecated.
function ContextMenu.openInsert(scope, context, position: Vector2, parents: { Instance }?)
	parents = parents or context.Selection.Items:get()
	local creatable = {}
	local grouped = {}
	local deprecated = {}
	for name, class in context.API.Classes do
		if not class.Tags.NotCreatable and not class.Tags.Service then
			creatable[name] = true
			if class.Tags.Deprecated then
				table.insert(deprecated, name)
			else
				local group = groupOf(class)
				grouped[group] = grouped[group] or {}
				table.insert(grouped[group], name)
			end
		end
	end

	local items = {}
	local function item(name: string)
		table.insert(items, {
			Text = name,
			Class = name,
			OnActivated = function()
				inserted[name] = (inserted[name] or 0) + 1
				insertOrder[name] = os.clock()
				task.spawn(context.Actions.Insert, context.Actions, name, parents)
			end,
		})
	end
	local function section(title: string, names: { string }, sorted: boolean?)
		if #names == 0 then
			return
		end
		if not sorted then
			table.sort(names)
		end
		table.insert(items, { Divider = true, Text = title })
		for _, name in names do
			item(name)
		end
	end
	local top = frequent(creatable)
	section("Frequently Used", top, true)
	for _, group in INSERT_GROUPS do
		section(group[1], grouped[group[1]] or {})
	end
	section("Other", grouped.Other or {})
	section("Deprecated", deprecated)
	Menu.open(scope, context.Overlay, { Items = items, MaxHeight = 420, Position = position, Searchable = true })
end

--[[
	Opens the actions for the selection at position. clicked is the row that was clicked: actions on a single
	instance use it. before is the selection from before a long press, so that touch users can add to it.
	context also needs StartRename(instance) and Notify(text).
]]
function ContextMenu.open(scope, context, position: Vector2, clicked, before)
	local actions, tree, selection = context.Actions, context.Tree, context.Selection
	local selected = selection.Items:get()
	local target = if clicked ~= nil and selection:Has(clicked) then clicked else selected[1]
	if not target then
		return
	end
	local hasPlayer = isAny(selected, "Player")
	local hasService = ContextMenu.hasService(context.API, selected)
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
		add("Cut", "Cut", "Cut", "Ctrl+X", hasService)
		add("Copy", "Copy", "Copy", "Ctrl+C", hasService)
	end
	add("Paste Into", "Paste", "Paste", "Ctrl+Shift+V", not actions:CanPaste())
	if not hasPlayer then
		add("Duplicate", "Copy", "Duplicate", "Ctrl+D", hasService)
	end
	add("Delete", "Delete", function()
		ContextMenu.delete(scope, context, selected)
	end, "Del", hasService)
	if not hasPlayer then
		add("Rename", "Rename", function()
			context.StartRename(target)
		end, "F2", #selected ~= 1)
		divide()
		add("Group", "Group", "Group", "Ctrl+G", hasService)
		add("Ungroup", "Ungroup", "Ungroup", "Ctrl+U", not canUngroup(selected))
	end
	divide()
	if before and clicked ~= nil and #before > 0 and not table.find(before, clicked) then
		add("Add to Selection", nil, function()
			local combined = table.clone(before)
			table.insert(combined, clicked)
			selection:Set(combined, clicked)
		end)
	elseif before and clicked ~= nil and #selected > 1 and selection:Has(clicked) then
		add("Remove from Selection", nil, function()
			selection:Toggle(clicked)
		end)
	end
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
			tree:ClearSearchAndReveal(target)
		end)
	end
	divide()
	add("Insert Object", "InsertObject", function()
		ContextMenu.openInsert(scope, context, position)
	end)
	-- These fire from the client, so hide them in the server view
	for _, className in if context.IsServer then {} else CALLABLE do
		if target:IsA(className) then
			add("Call Function", "CallFunction", function()
				Dialog(scope, context.Overlay, {
					Title = `Call {target.Name}`,
					SubmitText = "Call",
					Fields = { { Key = "Arguments", Label = "Arguments", Placeholder = 'e.g. "player1", 42, true' } },
					OnSubmit = function(values)
						-- Not waited for here, a function that never returns would keep the dialog open
						task.spawn(call, scope, context, target, values.Arguments)
						return nil
					end,
				})
			end)
			break
		end
	end
	add("Show Path", nil, function()
		Dialog(scope, context.Overlay, {
			Title = target.Name,
			Message = target.ClassName,
			Code = actions:GetPath(target),
		})
	end)
	if isAny(selected, "PVInstance") then
		add("Teleport To", "TeleportTo", "TeleportTo", nil, not canTeleport(selected, actions))
	end
	local viewable = toLocal(target)
	if viewable and viewable:IsA("PVInstance") and not viewable:IsA("WorldRoot") and not viewable:IsA("Terrain") then
		add("View Model", nil, function()
			context.ViewModel(viewable)
		end)
	end
	if hasPlayer then
		add("Select Character", nil, "SelectCharacters")
	end

	Menu.open(scope, context.Overlay, { Items = items, Position = position, Width = 230 })
end

return ContextMenu
