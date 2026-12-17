--[[
	The Explorer's actions. Each one asks the server. In the client view, changes are also made on this
	client, and instances which only exist here are copied, pasted, duplicated, created and ungrouped here,
	since the server can't see them. What couldn't be done is warned about and fired through Problem.
]]

local Players = game:GetService("Players")

local LocalActions = require(script.Parent.Local)
local RemoteInstance = require(script.Parent.Parent.Stores.RemoteInstance)
local Server = require(script.Parent.Parent.Stores.Server)
local Signal = require(script.Parent.Parent.Core.Signal)

local PARALLEL_LIMIT = 32 -- Server requests in flight at once, for actions on many instances
local TELEPORT_HEIGHT = 3 -- Studs from the top of the target to the character's root part
local NOT_ARRIVED = "It was made on the server, but hasn't reached this client yet."

-- Turns a list of words into a set
local function set(words: string): { [string]: boolean }
	local result = {}
	for _, word in string.split(words, " ") do
		result[word] = true
	end
	return result
end

-- Luau's reserved words, which can't follow a dot in a path
local KEYWORDS = set(
	"and break do else elseif end false for function if in local nil not or repeat return then true until while"
)

-- Members of every instance, in case the reflection data leaves some out. A child with one of these
-- names can't be reached by indexing its parent.
local INSTANCE_MEMBERS = set(table.concat({
	"Archivable ClassName Name Parent AncestryChanged AttributeChanged Changed ChildAdded ChildRemoved",
	"DescendantAdded DescendantRemoving Destroying AddTag ClearAllChildren Clone Destroy FindFirstAncestor",
	"FindFirstAncestorOfClass FindFirstAncestorWhichIsA FindFirstChild FindFirstChildOfClass",
	"FindFirstChildWhichIsA FindFirstDescendant GetActor GetAttribute GetAttributeChangedSignal GetAttributes",
	"GetChildren GetDebugId GetDescendants GetFullName GetPropertyChangedSignal GetStyled GetTags HasTag IsA",
	"IsAncestorOf IsDescendantOf IsPropertyModified Remove RemoveTag ResetPropertyToDefault SetAttribute",
	"WaitForChild archivable className children clone destroy findFirstChild getChildren isA isDescendantOf remove",
}, " "))

--[[
	The server has one clipboard, shared by both views. Instances which only exist on this client are
	copied into Clones instead, which only the client view pastes from. Local holds this client's own
	actions, made when first needed.
]]
local clipboard = { Count = 0, Clones = {} :: { Instance }, Local = nil :: any }

local Instances = {}
Instances.__index = Instances

--- isServer: use the server view
function Instances.new(selection, tree, settings, api, isServer: boolean?)
	return setmetatable({
		--- Fired with a short message when an action couldn't do all it was asked to
		Problem = Signal.new(),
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

-- Removes where an error was raised from its message, which only matters to Dex's own code
local function clean(reason: any): string
	return (string.gsub(tostring(reason), "^[^\n]-:%d+: ", ""))
end

-- Whether a server error means the instance only exists on this client, so it reached the server as nil
local function isClientOnly(reason: any): boolean
	local text = tostring(reason)
	return string.find(text, "must be an instance", 1, true) ~= nil
		or string.find(text, "isn't on the server", 1, true) ~= nil
end

-- Whether the server refused because the instance is, or contains, one of Dex's own: its remotes or this
-- client's Dex_Client. Changing this client's copy of them would break Dex here, so it isn't done either.
local function isDexOwn(reason: any): boolean
	return string.find(tostring(reason), "Dex's own instances", 1, true) ~= nil
end

--[[
	Calls run(item, index) for every item and returns once all of them are done. Up to PARALLEL_LIMIT run
	at once, as each may wait for the server. An error in one is reported without stopping the others.
]]
local function each(items, run: (any, number) -> ())
	local total, claimed, running = #items, 0, 0
	local caller, waiting = coroutine.running(), false
	local function work()
		while claimed < total do
			claimed += 1
			local index = claimed
			local ok, problem = pcall(run, items[index], index)
			if not ok then
				task.spawn(error, problem, 0)
			end
		end
		running -= 1
		if running == 0 and waiting then
			waiting = false
			if coroutine.status(caller) == "suspended" then
				task.spawn(caller)
			end
		end
	end
	for _ = 1, math.min(total, PARALLEL_LIMIT) do
		running += 1
		task.spawn(work)
	end
	if running > 0 then
		waiting = true
		coroutine.yield()
	end
end

-- The values of results[1] to results[count] which aren't nil, in order
local function collect(results, count: number)
	local found = {}
	for index = 1, count do
		if results[index] ~= nil then
			table.insert(found, results[index])
		end
	end
	return found
end

-- The values in lists[1] to lists[count], in order
local function flatten(lists, count: number)
	local found = {}
	for index = 1, count do
		for _, value in lists[index] or {} do
			table.insert(found, value)
		end
	end
	return found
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

-- What changing the property is called in a message about it
local function verbFor(property: string): string
	if property == "Name" then
		return "rename"
	elseif property == "Parent" then
		return "move"
	end
	return `change {property} of`
end

--- Warns about each failure, so it reaches the Console, and fires Problem once for all of them.
--- failures: array of { Name, Reason }
function Instances:_report(verb: string, failures)
	if #failures == 0 then
		return
	end
	for _, failure in failures do
		warn(`Dex couldn't {verb} {failure.Name}: {failure.Reason}`)
	end
	local first = failures[1]
	self.Problem:Fire(
		if #failures == 1
			then `Couldn't {verb} {first.Name}: {first.Reason}`
			else `Couldn't {verb} {#failures} instances. The reasons are in the Console.`
	)
end

--- Warns when this client made a change that the server refused for a reason other than the instance
--- only being here, since other players won't see it. what describes the change, in the past tense.
local function warnIfOnlyHere(what: string, ok: boolean, result: any)
	if not ok and not isClientOnly(result) and not Server.isPortable() then
		warn(`Dex {what} only on this client: {clean(result)}`)
	end
end

--- This client's own actions, for instances the server can't see. nil in the server view, and in
--- portable Dex, where every request already runs on this client.
function Instances:_local()
	if self._isServer or Server.isPortable() then
		return nil
	end
	if not clipboard.Local then
		clipboard.Local = LocalActions()
	end
	return clipboard.Local
end

--- Whether a request failed, or gave back nothing, because the instance or parent only exists on this client
function Instances:_onlyHere(ok: boolean, result: any, parent: Instance?): boolean
	if not ok then
		return isClientOnly(result)
	elseif result ~= nil or typeof(parent) ~= "Instance" then
		return false
	end
	-- A server which ignores parents it couldn't receive makes the instance without one, and gives back nil
	local found, problem = Server.request("locate", parent)
	return not found and isClientOnly(problem)
end

--- Also applies a change locally, unless this is the server view.
--- Returns whether it was applied, and the error if it failed.
function Instances:_change(callback): (boolean, string?)
	if self._isServer then
		return false, nil
	end
	local ok, problem = pcall(callback)
	return ok, if ok then nil else clean(problem)
end

function Instances:_select(instances)
	if #instances > 0 then
		self._selection:Set(instances)
		self._tree:Reveal(instances[1])
	end
end

--- Whether there's anything to paste. Only the client view pastes what only this client could copy.
function Instances:CanPaste(): boolean
	return clipboard.Count > 0 or (not self._isServer and #clipboard.Clones > 0)
end

--- Copies one instance into the server's clipboard. When only this client has the instance, it's copied
--- here instead. Returns why it couldn't be copied, or nil and the copy made here, if one was.
function Instances:_copy(instance): (string?, Instance?)
	local ok, result = Server.invoke("Copy", instance)
	if ok and result == true then
		clipboard.Count += 1
		return nil, nil
	end
	if self:_local() and not ok and isClientOnly(result) then
		local cloned, clone = pcall(function()
			return instance:Clone()
		end)
		if cloned and clone then
			return nil, clone
		end
		return (if cloned then "This instance can't be copied." else clean(clone)), nil
	end
	return (if ok then "This instance can't be copied." else clean(result)), nil
end

--- Replaces the clipboard with copies of the instances, and returns those copied. Players and instances
--- that can't be archived are left out first, and the clipboard is only replaced if anything is left.
--- verb names the action in messages.
function Instances:_fillClipboard(instances: { Instance }, verb: string): { Instance }
	local failures, candidates = {}, {}
	for _, instance in instances do
		if isPlayer(instance) then
			table.insert(failures, { Name = instance.Name, Reason = "Players can't be copied." })
		elseif typeof(instance) == "Instance" and not instance.Archivable then
			table.insert(failures, { Name = instance.Name, Reason = "This instance can't be copied." })
		else
			table.insert(candidates, instance)
		end
	end
	local copied, clones = {}, {}
	if #candidates > 0 then
		Server.invoke("ClearClipboard")
		clipboard.Count, clipboard.Clones = 0, {}
		each(candidates, function(instance, index)
			local name = instance.Name
			local reason, clone = self:_copy(instance)
			if reason then
				table.insert(failures, { Name = name, Reason = reason })
			else
				copied[index], clones[index] = instance, clone
			end
		end)
		-- In the order they were selected, however the server's answers arrived
		clipboard.Clones = collect(clones, #candidates)
	end
	self:_report(verb, failures)
	return collect(copied, #candidates)
end

--- Replaces the clipboard. Players can't be copied.
function Instances:Copy(instances: { Instance })
	self:_fillClipboard(instances, "copy")
end

--- Deletes the instances and deselects those deleted. The server checks ranks before removing players.
function Instances:Delete(instances: { Instance })
	-- Instances inside others in the list go with them, so only the outermost are deleted
	local listed, owners, targets = {}, {}, {}
	for _, instance in instances do
		listed[instance] = true
	end
	for _, instance in instances do
		local owner, current = instance, instance.Parent
		while current do
			if listed[current] then
				owner = current
			end
			current = current.Parent
		end
		owners[instance] = owner
		if owner == instance then
			table.insert(targets, instance)
		end
	end

	local deleted, failures, count = {}, {}, 0
	each(targets, function(instance)
		local name = instance.Name
		local ok, result = Server.invoke("Destroy", instance)
		local reason = if ok and result == true
			then nil
			elseif ok then "This instance can't be deleted."
			else clean(result)
		if not isPlayer(instance) and not (not ok and isDexOwn(result)) then
			-- After the server, as an instance destroyed here would reach it as nil
			local applied, problem = self:_change(function()
				instance:Destroy()
			end)
			if applied then
				warnIfOnlyHere(`deleted {name}`, ok, result)
				reason = nil
			elseif problem and reason and isClientOnly(reason) then
				reason = problem
			end
		end
		if reason then
			table.insert(failures, { Name = name, Reason = reason })
		else
			deleted[instance] = true
			count += 1
		end
	end)
	if count > 0 then
		local remaining = {}
		for _, instance in self._selection.Items:get() do
			if not deleted[owners[instance] or instance] then
				table.insert(remaining, instance)
			end
		end
		self._selection:Set(remaining)
	end
	self:_report("delete", failures)
end

--- Only deletes what could be copied
function Instances:Cut(instances: { Instance })
	self:Delete(self:_fillClipboard(instances, "cut"))
end

--- Pastes the clipboard into each parent, and selects what was pasted. In the client view, copies of
--- instances only this client had are pasted on this client.
function Instances:Paste(parents: { Instance })
	local actions = self:_local()
	local clones = if actions then clipboard.Clones else {}
	local hasLocal = #clones > 0
	local pasted, failures = {}, {}
	each(parents, function(parent, index)
		local name, objects = parent.Name, {}
		if clipboard.Count > 0 or not hasLocal then
			local ok, result = Server.invoke("Paste", parent)
			if ok and type(result) == "table" then
				for _, object in result do
					table.insert(objects, object)
				end
			elseif not ok then
				table.insert(failures, {
					Name = name,
					Reason = if actions and isClientOnly(result)
						then "It only exists on this client, and the copies are on the server."
						else clean(result),
				})
			end
		end
		if hasLocal and typeof(parent) == "Instance" then
			local ok, result = pcall(function()
				local made = {}
				for _, original in clones do
					local copy = original:Clone()
					copy.Parent = parent
					table.insert(made, copy)
				end
				return made
			end)
			if ok then
				for _, object in result do
					table.insert(objects, object)
				end
			else
				table.insert(failures, { Name = name, Reason = clean(result) })
			end
		end
		if #objects > 0 then
			self._tree:SetExpanded(parent, true)
		end
		pasted[index] = objects
	end)
	self:_select(flatten(pasted, #parents))
	self:_report("paste into", failures)
end

--- Copies each instance into its own parent, and selects the copies. Players can't be duplicated.
function Instances:Duplicate(instances: { Instance })
	local targets, failures = {}, {}
	for _, instance in instances do
		if isPlayer(instance) then
			table.insert(failures, { Name = instance.Name, Reason = "Players can't be duplicated." })
		elseif instance.Parent then
			table.insert(targets, instance)
		end
	end
	local clones = {}
	each(targets, function(instance, index)
		local name, parent = instance.Name, instance.Parent
		-- The last argument says a parent was sent, as in _create
		local ok, result = Server.invoke("Duplicate", instance, parent, parent ~= nil)
		if ok and result then
			clones[index] = result
			return
		end
		local actions = self:_local()
		if actions and self:_onlyHere(ok, result, parent) then
			local made, clone = pcall(actions.duplicate, instance, parent)
			if made then
				clones[index] = clone
				return
			end
			ok, result = false, clone
		end
		table.insert(failures, { Name = name, Reason = if ok then NOT_ARRIVED else clean(result) })
	end)
	self:_select(collect(clones, #targets))
	self:_report("duplicate", failures)
end

--- Sets a property, here too in the client view. Returns why, if neither the server nor this client could.
--- Warns if only this client could. Name and Parent are asked of the server first, and aren't changed here
--- when the server refused because the instance is one of Dex's own.
function Instances:_setProperty(instance: Instance, property: string, value: any): string?
	local name = instance.Name
	local function change()
		return self:_change(function()
			(instance :: any)[property] = value
		end)
	end
	local applied, problem, ok, result
	if property == "Name" or property == "Parent" then
		ok, result = Server.invoke("SetProperty", instance, property, value)
		if ok or not isDexOwn(result) then
			applied, problem = change()
		end
	else
		applied, problem = change()
		ok, result = Server.invoke("SetProperty", instance, property, value)
	end
	if applied then
		warnIfOnlyHere(`changed {property} of {name}`, ok, result)
		return nil
	elseif ok and result ~= false then
		return nil
	elseif not ok and not (problem and isClientOnly(result)) then
		return clean(result)
	end
	return problem or `{property} can't be changed.`
end

--- Sets the property of each instance to value. Returns the failures, as { Name, Reason }.
function Instances:_setAll(instances: { Instance }, property: string, value: any)
	local failures = {}
	each(instances, function(instance)
		local name = instance.Name
		local reason = self:_setProperty(instance, property, value)
		if reason then
			table.insert(failures, { Name = name, Reason = reason })
		end
	end)
	return failures
end

--- Sets a property, here too in the client view, and reports it if that failed
function Instances:SetProperty(instance: Instance, property: string, value: any)
	local name = instance.Name
	local reason = self:_setProperty(instance, property, value)
	if reason then
		self:_report(verbFor(property), { { Name = name, Reason = reason } })
	end
end

--- Skips players, and anything that contains the new parent
function Instances:Move(instances: { Instance }, parent: Instance)
	local moving = {}
	for _, instance in instances do
		if instance ~= parent and not isPlayer(instance) and not contains(instance, parent) then
			table.insert(moving, instance)
		end
	end
	local failures = self:_setAll(moving, "Parent", parent)
	if instances[1] then
		if self._isServer then
			self._tree:Relocate(instances[1])
		end
		self._tree:Reveal(instances[1])
	end
	self:_report("move", failures)
end

--- Creates an instance on the server, or on this client when the parent only exists here.
--- Returns it, or nil and why it couldn't.
function Instances:_create(className: string, parent: Instance?): (Instance?, string?)
	-- The last argument says a parent was sent, so the server can refuse one that reached it as nil
	local ok, result = Server.invoke("InstanceNew", className, parent, parent ~= nil)
	if ok and result then
		return result, nil
	end
	local actions = self:_local()
	if actions and self:_onlyHere(ok, result, parent) then
		local made, new = pcall(actions.instancenew, className, parent)
		if made then
			return new, nil
		end
		return nil, clean(new)
	end
	return nil, if ok then NOT_ARRIVED else clean(result)
end

--- Creates an instance of the class in each parent, and selects them
function Instances:Insert(className: string, parents: { Instance })
	local created, failures = {}, {}
	each(parents, function(parent, index)
		local name = parent.Name
		local instance, reason = self:_create(className, parent)
		if instance then
			created[index] = instance
		else
			table.insert(failures, { Name = name, Reason = reason })
		end
	end)
	self:_select(collect(created, #parents))
	self:_report(`insert {className} into`, failures)
end

--- Puts the instances in a new model, next to the last of them. Players can't be grouped.
function Instances:Group(instances: { Instance })
	for _, instance in instances do
		if isPlayer(instance) then
			self:_report("group", { { Name = instance.Name, Reason = "Players can't be grouped." } })
			return
		end
	end
	local last = instances[#instances]
	if not last then
		return
	end
	local model, reason = self:_create("Model", last.Parent)
	if not model then
		self:_report("group", { { Name = last.Name, Reason = reason } })
		return
	end
	local failures = self:_setAll(instances, "Parent", model)
	self:_select({ model })
	self:_report("group", failures)
end

--- Moves the children of each model to the model's parent and removes the model, then selects the children.
--- Workspace and anything else that isn't a model are skipped.
function Instances:Ungroup(instances: { Instance })
	local models = {}
	for _, model in instances do
		if model:IsA("Model") and not model:IsA("WorldRoot") then
			table.insert(models, model)
		end
	end
	local released, failures = {}, {}
	each(models, function(model, index)
		local name = model.Name
		local ok, result = Server.invoke("Ungroup", model)
		if ok then
			released[index] = if type(result) == "table" then result else nil
			return
		end
		local actions = self:_local()
		if actions and isClientOnly(result) then
			local done, children = pcall(actions.ungroup, model)
			if done then
				released[index] = children
				return
			end
			result = children
		end
		table.insert(failures, { Name = name, Reason = clean(result) })
	end)
	self:_select(flatten(released, #models))
	self:_report("ungroup", failures)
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

--- Selects the children of every instance, asking the server for them in the server view
function Instances:SelectChildren(instances: { Instance })
	local found = {}
	each(instances, function(instance, index)
		found[index] = self:_childrenOf(instance)
	end)
	self:_select(flatten(found, #instances))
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

--- The middle of the top of a part's or model's bounds in the world, however it's rotated
function Instances.topOf(instance: PVInstance): Vector3
	local cframe, size = instance:GetPivot(), Vector3.zero
	if instance:IsA("BasePart") then
		cframe, size = (instance :: BasePart).CFrame, (instance :: BasePart).Size
	elseif instance:IsA("Model") then
		local ok, box, boxSize = pcall(function()
			return (instance :: Model):GetBoundingBox()
		end)
		if ok then
			cframe, size = box, boxSize
		end
	end
	local height = math.abs(cframe.RightVector.Y) * size.X
		+ math.abs(cframe.UpVector.Y) * size.Y
		+ math.abs(cframe.LookVector.Y) * size.Z
	return cframe.Position + Vector3.new(0, height / 2, 0)
end

--- Whether the game uses Server Authority, where only the server can move characters
function Instances.isServerAuthority(): boolean
	local ok, result = pcall(function()
		return (workspace :: any).AuthorityMode == (Enum :: any).AuthorityMode.Server
	end)
	return ok and result == true
end

--- Whether Teleport To asks the server: with Server Authority, unless there's no NewDex server
function Instances.teleportsOnServer(): boolean
	return Instances.isServerAuthority() and not Server.Local
end

--[[
	Moves the local character on top of the first part or model, still facing the way it did. Workspace
	and Terrain are skipped, as they have no top to stand on. Fires Problem if nothing could be done.
	With Server Authority the server moves it, since a move made here would be undone, and parts only
	the server has can be teleported to too. Yields then.
]]
function Instances:TeleportTo(instances: { Instance })
	if Instances.teleportsOnServer() then
		for _, item in instances do
			local canStandOn = item:IsA("PVInstance") and not item:IsA("WorldRoot") and not item:IsA("Terrain")
			if canStandOn then
				local ok, problem = Server.invoke("Teleport", item, self._settings.Explorer.TeleportToOffset)
				if not ok then
					local reason = string.gsub(tostring(problem), "^[%w_%.]+:%d+: ", "")
					self.Problem:Fire(`Couldn't teleport: {reason}`)
				end
				return
			end
		end
		self.Problem:Fire("Select a part or model to teleport to.")
		return
	end
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		self.Problem:Fire("Couldn't teleport: your character hasn't spawned.")
		return
	end
	local notHere = false -- A part or model in the server view that isn't on this client
	for _, item in instances do
		local instance = toLocal(item)
		local canStandOn = instance
			and instance:IsA("PVInstance")
			and not instance:IsA("WorldRoot")
			and not instance:IsA("Terrain")
		if canStandOn then
			local position = Instances.topOf(instance :: PVInstance)
				+ Vector3.new(0, TELEPORT_HEIGHT, 0)
				+ self._settings.Explorer.TeleportToOffset
			root.CFrame = CFrame.new(position) * root.CFrame.Rotation
			return
		end
		notHere = notHere or (not instance and item:IsA("PVInstance"))
	end
	self.Problem:Fire(
		if notHere
			then "Couldn't teleport: the part or model isn't on this client."
			else "Select a part or model to teleport to."
	)
end

-- An argument as typed: quoted text, true, false, nil, a number, or else the text itself. Empty is nil.
local function parseArgument(text: string): any
	local quoted = string.match(text, '^"(.*)"$') or string.match(text, "^'(.*)'$")
	if quoted then
		return quoted
	elseif text == "true" or text == "false" then
		return text == "true"
	elseif text == "" or text == "nil" then
		return nil
	end
	return tonumber(text) or text
end

--- Splits what was typed for Call into arguments, at commas outside quotes. Empty arguments and an
--- unquoted nil are nil. Returns them packed, with their count in n.
function Instances.parseArguments(text: string): { n: number, [number]: any }
	local arguments = { n = 0 }
	if string.match(text, "^%s*$") then
		return arguments
	end
	local position = 1
	while true do
		local start = string.find(text, "%S", position) or #text + 1
		local quote = string.match(text, "^[\"']", start)
		local close = quote and string.find(text, quote, start + 1, true)
		local comma = string.find(text, ",", (close or start - 1) + 1, true) or #text + 1
		local argument = string.match(string.sub(text, start, comma - 1), "^(.-)%s*$") :: string
		arguments.n += 1
		arguments[arguments.n] = parseArgument(argument)
		if comma > #text then
			return arguments
		end
		position = comma + 1
	end
end

--- Fires or invokes a remote or bindable with the arguments typed in. Returns true and what a function
--- returned, packed with its count in n (events return nothing), or false and the error if it failed.
function Instances:Call(instance: Instance, text: string): (boolean, any)
	local arguments = Instances.parseArguments(text)
	local results = { n = 0 }
	local ok, problem = pcall(function()
		if instance:IsA("RemoteFunction") then
			results = table.pack(instance:InvokeServer(table.unpack(arguments, 1, arguments.n)))
		elseif instance:IsA("BindableFunction") then
			results = table.pack(instance:Invoke(table.unpack(arguments, 1, arguments.n)))
		elseif instance:IsA("BaseRemoteEvent") then
			(instance :: any):FireServer(table.unpack(arguments, 1, arguments.n))
		elseif instance:IsA("BindableEvent") then
			instance:Fire(table.unpack(arguments, 1, arguments.n))
		end
	end)
	if not ok then
		return false, tostring(problem)
	end
	return true, results
end

--- Whether a class has a property, method or event called name
function Instances:_isMember(className: string, name: string): boolean
	if INSTANCE_MEMBERS[name] then
		return true
	end
	local class = self._api.Classes[className]
	while class do
		for _, members in { class.Properties, class.Functions, class.Events } do
			for _, member in members or {} do
				if member.Name == name then
					return true
				end
			end
		end
		class = class.Superclass
	end
	return false
end

--- Whether indexing the parent with the child's name gives the child, and not a member of the parent
function Instances:_indexesChild(parent, child): boolean
	if self._isServer then
		return not self:_isMember(parent.ClassName, child.Name)
	end
	local ok, value = pcall(function()
		return (parent :: any)[child.Name]
	end)
	-- Another child of the same name still means the name reaches the children
	return ok
		and typeof(value) == "Instance"
		and (value == child or (value.Parent == parent and value.Name == child.Name))
end

--- A Luau expression that finds the instance, starting at game
function Instances:GetPath(instance: Instance): string
	local path, current = "", instance
	while current and current.ClassName ~= "DataModel" do
		local parent = current.Parent
		local name = current.Name
		local class = self._api.Classes[current.ClassName]
		local part
		if parent and parent.ClassName == "DataModel" and class and class.Tags.Service then
			part = `:GetService("{current.ClassName}")`
		elseif
			parent
			and not self._isServer
			and self._settings.Explorer.CopyPathUseGetChildren
			and parent:FindFirstChild(name) ~= current
		then
			part = `:GetChildren()[{table.find(parent:GetChildren(), current)}]`
		elseif parent and not self:_indexesChild(parent, current) then
			-- Indexing would give the parent's property, method or event of that name
			part = `:FindFirstChild({string.format("%q", name)})`
		elseif string.match(name, "^[%a_][%w_]*$") and not KEYWORDS[name] then
			part = `.{name}`
		else
			part = `[{string.format("%q", name)}]`
		end
		path = part .. path
		current = parent :: Instance
	end
	return if current then `game{path}` else `nil{path}`
end

return Instances
