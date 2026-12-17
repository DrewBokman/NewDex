--!strict
-- Checks the server view's change tracking (ServerContext) and the edits Dex's client can ask for
-- (Actions), with fake instances.
local Helpers = require("./Helpers")

---------------------------------------------------------------------------------------------------
-- Fake instances, close enough to Roblox's for these modules

local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(handler)
		local key = {}
		handlers[key] = handler
		return {
			Disconnect = function()
				handlers[key] = nil
			end,
		}
	end
	function signal:Fire(...)
		for _, handler in table.clone(handlers) do
			handler(...)
		end
	end
	return signal
end

local SUPERCLASSES = {
	Script = { "BaseScript" },
	Model = { "PVInstance" },
	Part = { "BasePart", "PVInstance" },
	Player = {},
}

local fields = setmetatable({}, { __mode = "k" }) -- instance -> its fields
local methods = {}

local function new(className: string, name: string?, parent: any?): any
	local instance = {}
	fields[instance] = {
		ClassName = className,
		Name = name or className,
		Parent = nil,
		Children = {},
		ChildAdded = newSignal(),
		ChildRemoved = newSignal(),
		Changed = {},
		Attributes = {},
	}
	setmetatable(instance, {
		__index = function(_, key)
			return methods[key] or fields[instance][key]
		end,
		__newindex = function(_, key, value)
			local own = fields[instance]
			if key == "Parent" then
				local old = own.Parent
				if old == value then
					return
				elseif old then
					local siblings = fields[old].Children
					table.remove(siblings, table.find(siblings, instance))
					fields[old].ChildRemoved:Fire(instance)
				end
				own.Parent = value
				if value then
					table.insert(fields[value].Children, instance)
					fields[value].ChildAdded:Fire(instance)
				end
			elseif own[key] ~= value then
				own[key] = value
				if own.Changed[key] then
					own.Changed[key]:Fire()
				end
			end
		end,
		__tostring = function()
			return fields[instance].Name
		end,
	})
	if parent then
		instance.Parent = parent
	end
	return instance
end

function methods:GetChildren()
	return table.clone(fields[self].Children)
end
function methods:FindFirstChildWhichIsA(className)
	for _, child in fields[self].Children do
		if child:IsA(className) then
			return child
		end
	end
	return nil
end
function methods:FindFirstChild(name)
	for _, child in fields[self].Children do
		if fields[child].Name == name then
			return child
		end
	end
	return nil
end
function methods:GetPivot()
	return fields[self].CFrame or fields[self].Pivot
end
function methods:PivotTo(cframe)
	fields[self].Pivot = cframe
end
function methods:IsA(className)
	local own = fields[self].ClassName
	return className == "Instance" or own == className or table.find(SUPERCLASSES[own] or {}, className) ~= nil
end
function methods:IsDescendantOf(ancestor)
	local current = fields[self].Parent
	while current do
		if current == ancestor then
			return true
		end
		current = fields[current].Parent
	end
	return false
end
function methods:GetPropertyChangedSignal(name)
	local changed = fields[self].Changed
	changed[name] = changed[name] or newSignal()
	return changed[name]
end
function methods:Destroy()
	for _, child in self:GetChildren() do
		child:Destroy()
	end
	self.Parent = nil
end
function methods:Clone()
	local copy = new(fields[self].ClassName, fields[self].Name)
	for _, child in fields[self].Children do
		child:Clone().Parent = copy
	end
	return copy
end
function methods:SetAttribute(name, value)
	fields[self].Attributes[name] = value
end
function methods:GetAttributes()
	return table.clone(fields[self].Attributes)
end
function methods:GetTags()
	return {}
end

local function mockTypeof(value: any): string
	return if fields[value] then "Instance" else typeof(value)
end

local game = new("DataModel", "Game")
function game:GetService()
	return {}
end
local workspace = new("Workspace", "Workspace", game)

local idle = 0
local ServerContext = Helpers.load("src/Server/ServerContext.luau", {
	game = game,
	typeof = mockTypeof,
	-- The idle sweep runs forever, it isn't needed here
	task = {
		spawn = function()
			idle += 1
		end,
	},
})
assert(idle == 1, "the idle sweep was started")

local player = { Name = "Viewer", UserId = 1, Parent = {} }
local function request(...)
	return ServerContext.request(player, ...)
end

-- The change for an instance's id in a changes answer
local function changeFor(answer, id: number)
	for _, change in answer.Changes do
		if change.Id == id then
			return change
		end
	end
	return nil
end

local function ids(descriptions)
	local found = {}
	for _, description in descriptions do
		table.insert(found, description[1])
	end
	table.sort(found)
	return table.concat(found, ",")
end

---------------------------------------------------------------------------------------------------
-- Changes send differences, not whole child lists

local partA = new("Part", "A", workspace)
local partB = new("Part", "B", workspace)
local script = new("Script", "Combat", workspace)
script.Enabled = true

local rootId = request("root")
local top = request("children", rootId, true)
assert(#top.Children == 1 and top.Children[1][2] == "Workspace", "the game's children are described")
local workspaceId = top.Children[1][1]
local first = request("children", workspaceId, true)
assert(first.Count == 3 and #first.Children == 3, "the first answer has every child")
local idOf = {}
for _, description in first.Children do
	idOf[description[2]] = description[1]
end

local answer = request("changes")
assert(answer.Root == rootId and #answer.Changes == 0, "nothing changed yet")

partA.Name = "A2"
answer = request("changes")
local change = changeFor(answer, workspaceId)
assert(change and change.Children == nil, "a change only has the differences")
assert(#change.Added == 1 and change.Added[1][2] == "A2" and #change.Removed == 0, "only the renamed child is sent")
assert(change.Count == 3, "with the number of children")

local partC = new("Part", "C", workspace)
partB.Parent = nil
change = changeFor(request("changes"), workspaceId)
assert(change and ids(change.Added) ~= "" and change.Added[1][2] == "C", "a new child is added")
assert(#change.Removed == 1 and change.Removed[1] == idOf.B, "a removed child is sent by id")

-- Renaming there and back between polls sends nothing
partC.Name = "Temporary"
partC.Name = "C"
answer = request("changes")
assert(changeFor(answer, workspaceId) == nil, "a child that looks the same isn't sent")

-- Rows show disabled scripts differently, so Enabled is watched
script.Enabled = false
change = changeFor(request("changes"), workspaceId)
assert(change and #change.Added == 1 and change.Added[1][2] == "Combat", "a disabled script is sent again")
assert(change.Added[1][6] == false, "as disabled")

-- A full list again starts over
local again = request("children", workspaceId, true)
assert(#again.Children == 3 and again.Count == 3, "children are sent whole when asked for")
assert(#request("changes").Changes == 0, "and nothing is left over")

-- Unwatched instances aren't reported
request("unwatch", workspaceId)
partA.Name = "A3"
assert(changeFor(request("changes"), workspaceId) == nil, "unwatched instances have no changes")

---------------------------------------------------------------------------------------------------
-- Children past the ones watched one by one: edits made through Dex mark them changed

local big = new("Folder", "Big", workspace)
local children = {}
for index = 1, 210 do
	children[index] = new("Part", `Part{index}`, big)
end
request("children", workspaceId, true)
local bigId
for _, description in request("children", workspaceId, true).Children do
	if description[2] == "Big" then
		bigId = description[1]
	end
end
assert(#request("children", bigId, true).Children == 210, "the big folder is watched")
request("changes")

children[210].Name = "Renamed"
assert(changeFor(request("changes"), bigId) == nil, "only the first children are watched for renames")
ServerContext.changed(children[210])
change = changeFor(request("changes"), bigId)
assert(change and #change.Added == 1 and change.Added[1][2] == "Renamed", "changed() sends the child again")

---------------------------------------------------------------------------------------------------
-- Actions: protecting Dex, parents only the client has, and reasons for refusals

local holder = new("Folder", "HoldsDex", workspace)
local model = new("Model", "Group", workspace)
local modelHolder = new("Model", "GroupWithDex", workspace)
local fakePlayer = new("Player", "Someone", game)
local holders = { [holder] = true, [modelHolder] = true }

local roblox = require("@lune/roblox")
local Vector3, CFrame = roblox.Vector3, roblox.CFrame
local Actions = Helpers.load("src/Server/Actions.luau", {
	game = game,
	typeof = mockTypeof,
	Vector3 = Vector3,
	CFrame = CFrame,
	Instance = {
		new = function(className)
			return new(className)
		end,
	},
})
local actions = Actions.new({
	Permissions = {
		GetRank = function()
			return 1
		end,
	},
	ServerContext = ServerContext,
	LogHistory = {},
	HoldsDex = function(instance)
		return holders[instance] == true
	end,
})
local session = { Clipboard = {} }

local function refusal(name: string, args): string
	local ok, problem = pcall(actions[name], session, args, player)
	assert(not ok, `{name} should have been refused`)
	return tostring(problem)
end

local function says(text: string, expected: string): boolean
	return string.find(text, expected, 1, true) ~= nil
end

assert(says(refusal("destroy", { holder }), "contains Dex's own instances"), "what holds Dex can't be deleted")
assert(holder.Parent == workspace, "and it's still there")
assert(says(refusal("setproperty", { holder, "Parent", game }), "contains Dex"), "or moved")
assert(says(refusal("ungroup", { modelHolder }), "contains Dex"), "or ungrouped")
local inWorkspace = #workspace:GetChildren()
assert(says(refusal("copy", { holder }), "can't be copied"), "or copied")
assert(says(refusal("duplicate", { holder, workspace, true }), "can't be copied"), "or duplicated")
assert(#session.Clipboard == 0 and #workspace:GetChildren() == inWorkspace, "and nothing was copied")
assert(actions.setproperty(session, { holder, "Name", "Renamed holder" }, player) == true, "it can be renamed")
assert(actions.ungroup(session, { model }, player) ~= nil and model.Parent == nil, "other models are ungrouped")

local loose = new("Part", "Loose", workspace)
assert(actions.destroy(session, { loose }, player) == true and loose.Parent == nil, "other instances are deleted")

-- A parent that only exists on the client reaches the server as nil, and the client says it sent one
assert(says(refusal("instancenew", { "Folder", nil, true }), "isn't on the server"), "a missing parent is refused")
assert(says(refusal("duplicate", { partA, nil, true }), "isn't on the server"), "also when duplicating")
local made = actions.instancenew(session, { "Folder", workspace, true }, player)
assert(made.Parent == workspace, "a parent that arrived is used")
local orphan = actions.instancenew(session, { "Folder" }, player)
assert(orphan and orphan.Parent == nil, "no parent at all is still allowed")

-- Locked player properties say why
assert(says(refusal("setproperty", { fakePlayer, "Name", "Admin" }), "A player's Name can't be changed"), "locked")

-- Renames through Dex show in the server view even past the watched children
request("changes")
actions.setproperty(session, { children[209], "Name", "Through Dex" }, player)
change = changeFor(request("changes"), bigId)
assert(change and #change.Added == 1 and change.Added[1][2] == "Through Dex", "a rename through Dex is sent")

-- Search says whether there were more matches than it sends
function methods:GetDescendants()
	local found = {}
	for _, child in fields[self].Children do
		local below = child:GetDescendants()
		table.insert(found, child)
		table.move(below, 1, #below, #found + 1, found)
	end
	return found
end
local haystack = new("Folder", "Haystack", workspace)
for index = 1, 501 do
	new("Part", `Needle{index}`, haystack)
end
local found = request("search", "NEEDLE")
assert(#found.Results == 500 and found.Truncated == true, "500 matches are sent, and it says there were more")
local fewer = request("search", "needle1")
assert(#fewer.Results == 111 and fewer.Truncated == false, `all the matches are sent ({#fewer.Results})`)
haystack:Destroy()

-- Teleport: the server moves the player's character on top of the target, still facing the same way
do
	local tower = new("Part", "Tower", workspace)
	tower.CFrame = CFrame.new(0, 10, 0)
	tower.Size = Vector3.new(4, 20, 4)
	local character = new("Model", "Character", workspace)
	local root = new("Part", "HumanoidRootPart", character)
	root.CFrame = CFrame.new(50, 0, 50) * CFrame.Angles(0, math.rad(90), 0)
	local mover = { Name = "Mover", UserId = 5, Parent = {}, Character = nil }

	local ok, problem = pcall(actions.teleport, session, { tower }, mover)
	assert(not ok and string.find(tostring(problem), "hasn't spawned", 1, true), "no character, no teleport")

	mover.Character = character
	assert(actions.teleport(session, { tower, Vector3.new(0, 2, 0) }, mover) == true, "teleports")
	local landed = character:GetPivot()
	-- The top is at 20, then 3 studs and the offset of 2
	assert(math.abs(landed.Position.Y - 25) < 1e-4 and math.abs(landed.Position.X) < 1e-4, `on top ({landed.Position})`)
	assert(landed.LookVector:Dot(root.CFrame.LookVector) > 0.999, "facing the same way")

	actions.teleport(session, { tower, Vector3.new(0, 1e9, 0) }, mover)
	assert(math.abs(character:GetPivot().Position.Y - 23) < 1e-4, "an offset too far is ignored")
	ok = pcall(actions.teleport, session, { workspace }, mover)
	assert(not ok, "Workspace has no top")
	ok = pcall(actions.teleport, session, { "Tower" }, mover)
	assert(not ok, "only instances")
	character:Destroy()
	tower:Destroy()
end

print("ServerContext: ok")
