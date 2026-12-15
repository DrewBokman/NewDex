-- Everything here runs on the server too, and locally in case the instance is client-only

local Players = game:GetService("Players")

local RemoteInstance = require(script.Parent.Parent.Stores.RemoteInstance)
local Server = require(script.Parent.Parent.Stores.Server)

local clipboard = { Count = 0 } -- The server has one clipboard, shared by both views

local Instances = {}
Instances.__index = Instances

--- isServer: use the server view
function Instances.new(selection, tree, settings, api, isServer: boolean?)
	return setmetatable({
		_isServer = isServer == true,
		_selection = selection,
		_tree = tree,
		_settings = settings,
		_api = api,
	}, Instances)
end

local function isPlayer(instance: Instance): boolean
	return instance:IsA("Player")
end

-- Returns true if the instance was added to the clipboard
local function copy(instance: Instance): boolean
	if isPlayer(instance) then
		return false
	end
	local ok, copied = Server.invoke("Copy", instance)
	return ok and copied == true
end

-- Also applies a change locally, unless this is the server view
function Instances:_change(callback)
	if not self._isServer then
		pcall(callback)
	end
end

local function contains(ancestor, instance): boolean
	local current = instance.Parent
	while current do
		if current == ancestor then
			return true
		end
		current = current.Parent
	end
	return false
end

local function toLocal(instance): Instance?
	return if typeof(instance) == "Instance" then instance else instance.Instance
end

function Instances:_select(instances)
	if #instances > 0 then
		self._selection:Set(instances)
		self._tree:Reveal(instances[1])
	end
end

function Instances:CanPaste(): boolean
	return clipboard.Count > 0
end

--- Replaces the clipboard. Players can't be copied.
function Instances:Copy(instances: { Instance })
	Server.invoke("ClearClipboard")
	clipboard.Count = 0
	for _, instance in instances do
		if copy(instance) then
			clipboard.Count += 1
		end
	end
end

--- The server checks ranks before removing players
function Instances:Delete(instances: { Instance })
	for _, instance in instances do
		Server.invoke("Destroy", instance)
		if not isPlayer(instance) then
			self:_change(function()
				instance:Destroy()
			end)
		end
	end
	local deleted, remaining = {}, {}
	for _, instance in instances do
		deleted[instance] = true
	end
	for _, instance in self._selection.Items:get() do
		if not deleted[instance] then
			table.insert(remaining, instance)
		end
	end
	self._selection:Set(remaining)
end

--- Only deletes what could be copied
function Instances:Cut(instances: { Instance })
	Server.invoke("ClearClipboard")
	clipboard.Count = 0
	local cut = {}
	for _, instance in instances do
		if copy(instance) then
			clipboard.Count += 1
			table.insert(cut, instance)
		end
	end
	self:Delete(cut)
end

function Instances:Paste(parents: { Instance })
	local pasted = {}
	for _, parent in parents do
		local ok, objects = Server.invoke("Paste", parent)
		if ok and type(objects) == "table" then
			self._tree:SetExpanded(parent, true)
			for _, object in objects do
				table.insert(pasted, object)
			end
		end
	end
	self:_select(pasted)
end

function Instances:Duplicate(instances: { Instance })
	local clones = {}
	for _, instance in instances do
		if not isPlayer(instance) and instance.Parent then
			local ok, clone = Server.invoke("Duplicate", instance, instance.Parent)
			if ok and clone then
				table.insert(clones, clone)
			end
		end
	end
	self:_select(clones)
end

function Instances:SetProperty(instance: Instance, property: string, value: any)
	self:_change(function()
		(instance :: any)[property] = value
	end)
	Server.invoke("SetProperty", instance, property, value)
end

--- Skips players, and anything that contains the new parent
function Instances:Move(instances: { Instance }, parent: Instance)
	for _, instance in instances do
		if instance ~= parent and not isPlayer(instance) and not contains(instance, parent) then
			self:SetProperty(instance, "Parent", parent)
		end
	end
	if instances[1] then
		if self._isServer then
			self._tree:Relocate(instances[1])
		end
		self._tree:Reveal(instances[1])
	end
end

function Instances:Insert(className: string, parents: { Instance })
	local created = {}
	for _, parent in parents do
		local ok, instance = Server.invoke("InstanceNew", className, parent)
		if ok and instance then
			table.insert(created, instance)
		end
	end
	self:_select(created)
end

--- Does nothing if a player is selected
function Instances:Group(instances: { Instance })
	for _, instance in instances do
		if isPlayer(instance) then
			return
		end
	end
	local last = instances[#instances]
	if not last then
		return
	end
	local ok, model = Server.invoke("InstanceNew", "Model", last.Parent)
	if (not ok or not model) and self._isServer then
		return
	elseif not ok or not model then
		model = Instance.new("Model")
		model.Parent = last.Parent
	end
	for _, instance in instances do
		self:SetProperty(instance, "Parent", model)
	end
	self:_select({ model })
end

function Instances:Ungroup(instances: { Instance })
	local released = {}
	for _, model in instances do
		if model:IsA("Model") and not model:IsA("WorldRoot") then
			local ok, children = Server.invoke("Ungroup", model)
			if ok and type(children) == "table" then
				table.move(children, 1, #children, #released + 1, released)
			end
		end
	end
	self:_select(released)
end

function Instances:_childrenOf(instance)
	if not self._isServer then
		return instance:GetChildren()
	end
	local children = {}
	local ok, response = Server.request("children", instance.Id)
	for _, description in if ok then response.Children else {} do
		table.insert(children, RemoteInstance.from(description))
	end
	return children
end

function Instances:SelectChildren(instances: { Instance })
	local children = {}
	for _, instance in instances do
		for _, child in self:_childrenOf(instance) do
			table.insert(children, child)
		end
	end
	self:_select(children)
end

function Instances:SelectParents(instances: { Instance })
	local parents = {}
	for _, instance in instances do
		local parent = instance.Parent
		if parent and parent.ClassName ~= "DataModel" then
			table.insert(parents, parent)
		end
	end
	self:_select(parents)
end

function Instances:SelectCharacters(instances: { Instance })
	local characters = {}
	for _, instance in instances do
		local player = toLocal(instance)
		local character = player and player:IsA("Player") and player.Character
		if character and self._isServer then
			character = self._tree:Locate(character)
		end
		if character then
			table.insert(characters, character)
		end
	end
	self:_select(characters)
end

--- Moves the local character to the first part or model.
function Instances:TeleportTo(instances: { Instance })
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	for _, item in instances do
		local instance = toLocal(item)
		if instance and instance:IsA("PVInstance") then
			(root :: BasePart).CFrame = instance:GetPivot() + self._settings.Explorer.TeleportToOffset
			return
		end
	end
end

--- Returns the error if the call failed
function Instances:Call(instance: Instance, text: string): string?
	local arguments = {}
	local position = string.find(text, "[^%s,]")
	while position do
		-- Commas within quotes don't separate arguments
		local quote = string.match(text, "^[\"']", position)
		local close = quote and string.find(text, quote, position + 1, true)
		local comma = string.find(text, ",", (close or position - 1) + 1, true) or #text + 1
		local argument = string.match(string.sub(text, position, comma - 1), "^(.-)%s*$") :: string
		position = string.find(text, "[^%s,]", comma)
		local quoted = string.match(argument, '^"(.*)"$') or string.match(argument, "^'(.*)'$")
		if quoted then
			table.insert(arguments, quoted)
		elseif argument == "true" or argument == "false" then
			table.insert(arguments, argument == "true")
		else
			table.insert(arguments, tonumber(argument) or argument)
		end
	end

	local ok, problem = pcall(function()
		if instance:IsA("RemoteFunction") then
			instance:InvokeServer(table.unpack(arguments))
		elseif instance:IsA("BindableFunction") then
			instance:Invoke(table.unpack(arguments))
		elseif instance:IsA("BaseRemoteEvent") then
			(instance :: any):FireServer(table.unpack(arguments))
		elseif instance:IsA("BindableEvent") then
			instance:Fire(table.unpack(arguments))
		end
	end)
	return if ok then nil else tostring(problem)
end

function Instances:GetPath(instance: Instance): string
	local path, current = "", instance
	while current and current.ClassName ~= "DataModel" do
		local parent = current.Parent
		local class = self._api.Classes[current.ClassName]
		local part
		if parent and parent.ClassName == "DataModel" and class and class.Tags.Service then
			part = `:GetService("{current.ClassName}")`
		elseif
			parent
			and not self._isServer
			and self._settings.Explorer.CopyPathUseGetChildren
			and parent:FindFirstChild(current.Name) ~= current
		then
			part = `:GetChildren()[{table.find(parent:GetChildren(), current)}]`
		elseif string.match(current.Name, "^[%a_][%w_]*$") then
			part = `.{current.Name}`
		else
			part = `[{string.format("%q", current.Name)}]`
		end
		path = part .. path
		current = parent :: Instance
	end
	return if current then `game{path}` else `nil{path}`
end

return Instances
