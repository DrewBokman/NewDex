--!strict
--[[
	What Dex's client can ask the server to do to the game.

	Each action is called as action(session, args, player), after the player was checked for
	the Dex feature. session holds the player's clipboard. Actions that need another feature
	check it themselves. Other modules add actions to the table returned by Actions.new.

	Api refuses requests that name NewDex's own instances before an action runs. Actions refuse
	to remove, move or copy instances that contain them.
]]

local CollectionService = game:GetService("CollectionService")

-- Changing these could give someone else's rank, or remove a player without the rank check in destroy
local LOCKED_PLAYER_PROPERTIES = { parent = true, userid = true, name = true }

--[[
	A player's session, from when they're given Dex until they leave (see Api.Give):
	- Id: also put on their copy of Dex, so a copy can tell messages for it from old ones
	- Clipboard: the copies they made
	- Rank: their rank when they were given Dex
	- Features: [feature] = whether their copy has it
	- Gui: their copy
	- Revoked: Dex was taken away. Their requests are refused.
	- Closed: they unloaded Dex. Nothing is sent to them, but their requests still work.
	- Notified: they were told that their rank allows more
]]
export type Session = {
	Id: number,
	Clipboard: { Instance },
	Rank: number,
	Features: { [string]: boolean },
	Gui: Instance?,
	Revoked: boolean?,
	Closed: boolean?,
	Notified: boolean?,
}

-- An action: args are what the client sent, checked by the action itself
export type Action = (session: Session, args: { any }, player: Player) -> any

-- What the actions need of the other server modules (see new)
export type Context = {
	Permissions: { GetRank: (self: any, player: Player) -> number? },
	ServerContext: {
		changed: (instance: Instance) -> (),
		request: (player: Player, ...any) -> ...any,
	},
	LogHistory: { any },
	HoldsDex: ((instance: Instance) -> boolean)?,
}

local Actions = {}

local function isLocked(instance: Instance, property: string): boolean
	return instance:IsA("Player") and LOCKED_PLAYER_PROPERTIES[string.lower(property)] == true
end

-- New instances have to replicate first, or the client gets nil
local function waitForReplication()
	task.wait()
	task.wait()
end

local function assertInstance(value: any, what: string): Instance
	assert(typeof(value) == "Instance", `{what} must be an instance.`)
	return value
end

-- The parent argument, which may be nil. hasParent is the client saying it sent one: then nil means
-- the parent only exists on that client, and the error says so, so the client can do it there.
local function parentArgument(parent: any, hasParent: any): Instance?
	if hasParent == true then
		assert(parent ~= nil, "The parent isn't on the server.")
	end
	assert(parent == nil or typeof(parent) == "Instance", "Invalid parent.")
	return parent
end

--[[
	Creates the actions. context has:
	- Permissions, ServerContext, and LogHistory (an array of server output)
	- HoldsDex(instance): boolean, optional. True when the instance contains NewDex's own
	  instances, so it can't be removed, moved or copied.
]]
local TELEPORT_HEIGHT = 3 -- Studs from the top of the target to the character's root part, as on the client
local MAX_TELEPORT_OFFSET = 10000

--- The middle of the top of a part or model, as Instances.topOf on the client works it out
local function topOf(instance: PVInstance): Vector3
	local cframe, size = instance:GetPivot(), Vector3.zero
	if instance:IsA("BasePart") then
		cframe, size = instance.CFrame, instance.Size
	elseif instance:IsA("Model") then
		local ok, box, boxSize = pcall(function()
			return instance:GetBoundingBox()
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

function Actions.new(context: Context): { [string]: Action }
	local permissions, serverContext = context.Permissions, context.ServerContext

	-- Errors if removing or moving the instance would take NewDex with it
	local holdsDex = context.HoldsDex
	local function assertMovable(instance: Instance)
		assert(
			not (holdsDex and holdsDex(instance)),
			"It contains Dex's own instances, which can't be moved or removed."
		)
	end

	-- Errors if a copy of the instance would include NewDex, such as its Dex_Client with every extension
	local function assertCopyable(instance: Instance)
		assert(
			not (holdsDex and holdsDex(instance)),
			"It contains Dex's own instances, which can't be copied."
		)
	end

	return {
		--[[
			Moves the player's own character on top of a part or model, still facing the way it did.
			args: the target and the offset from the Explorer's settings. With Server Authority, only the
			server can move characters, so Dex teleports from here then.
		]]
		teleport = function(_session, args: { any }, player: Player)
			local target = assertInstance(args[1], "The target")
			assert(
				target:IsA("PVInstance") and not target:IsA("WorldRoot") and not target:IsA("Terrain"),
				"Select a part or model to teleport to."
			)
			local offset = if typeof(args[2]) == "Vector3" then args[2] else Vector3.zero
			if offset.Magnitude ~= offset.Magnitude or offset.Magnitude > MAX_TELEPORT_OFFSET then
				offset = Vector3.zero -- Not a number, or too far
			end
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			assert(character and root and root:IsA("BasePart"), "Your character hasn't spawned.")
			local position = topOf(target :: PVInstance) + Vector3.new(0, TELEPORT_HEIGHT, 0) + offset
			character:PivotTo(CFrame.new(position) * root.CFrame.Rotation)
			return true
		end,
		destroy = function(_session, args: { any }, player: Player)
			local target = assertInstance(args[1], "The target")
			if target:IsA("Player") then
				local theirs: number?, ours: number? = permissions:GetRank(target), permissions:GetRank(player)
				assert(
					target ~= player and (theirs == nil or (ours ~= nil and theirs < ours)),
					`You can't remove {target.DisplayName} (@{target.Name}), their rank isn't lower than yours.`
				)
			end
			assertMovable(target)
			target:Destroy()
			return true
		end,
		clearclipboard = function(session: Session)
			session.Clipboard = {}
			return true
		end,
		-- args: target, parent, and whether a parent was sent
		duplicate = function(_session, args: { any })
			local target = assertInstance(args[1], "The target")
			local parent = parentArgument(args[2], args[3])
			assertCopyable(target)
			local new = assert(target:Clone(), "This instance can't be copied.")
			new.Parent = parent
			waitForReplication()
			return new
		end,
		copy = function(session: Session, args: { any })
			local target = assertInstance(args[1], "The target")
			assertCopyable(target)
			local new = assert(target:Clone(), "This instance can't be copied.")
			table.insert(session.Clipboard, new)
			return true -- Can't return the copy, it isn't parented
		end,
		paste = function(session: Session, args: { any })
			local parent = assertInstance(args[1], "The parent")
			local pasted: { Instance } = {}
			for _, original in session.Clipboard do
				local cloned = original:Clone()
				cloned.Parent = parent
				table.insert(pasted, cloned)
			end
			waitForReplication()
			return pasted
		end,
		setproperty = function(_session, args: { any })
			local target, property, value = assertInstance(args[1], "The target"), args[2], args[3]
			assert(type(property) == "string", "Invalid property.")

			-- Asset ids may be entered as only a number
			if type(value) == "string" and string.match(value, "^%d+$") then
				local lower = string.lower(property)
				for _, hint in { "id$", "texture", "image", "sound", "mesh", "skybox", "decal" } do
					if string.find(lower, hint) then
						value = `rbxassetid://{value}`
						break
					end
				end
			end

			-- Client-only instances arrive as nil, use clear to set nil
			if value == nil then
				return false
			end
			assert(not isLocked(target, property), `A player's {property} can't be changed.`)
			if string.lower(property) == "parent" then
				assertMovable(target)
			end
			(target :: any)[property] = value
			-- Rows show these, and only some children are watched for them
			if property == "Name" or property == "Enabled" then
				serverContext.changed(target)
			end
			return true
		end,
		setpropertyattribute = function(_session, args: { any })
			local target, name, value = assertInstance(args[1], "The target"), args[2], args[3]
			assert(type(name) == "string", "Invalid attribute.")
			if value == nil then
				return false
			end
			target:SetAttribute(name, value)
			return true
		end,
		-- Sets a property or attribute to nil
		clear = function(_session, args: { any })
			local target, name, isAttribute = assertInstance(args[1], "The target"), args[2], args[3]
			assert(type(name) == "string", "Invalid name.")
			if isAttribute then
				target:SetAttribute(name, nil)
			else
				assert(name ~= "Parent" and not isLocked(target, name), `{name} can't be cleared.`);
				(target :: any)[name] = nil
			end
			return true
		end,
		-- Done here because the client might not have every child streamed in
		ungroup = function(_session, args: { any })
			local model = assertInstance(args[1], "The model")
			assert(model:IsA("Model") and not model:IsA("WorldRoot"), "Only models can be ungrouped.")
			assertMovable(model)
			local parent = assert(model.Parent, "The model has no parent.")
			local children = model:GetChildren()
			for _, child in children do
				child.Parent = parent
			end
			model:Destroy()
			waitForReplication()
			return children
		end,
		-- args: class name, parent, and whether a parent was sent
		instancenew = function(_session, args: { any })
			local className = args[1]
			assert(type(className) == "string" and #className <= 100, "Invalid class name.")
			local parent = parentArgument(args[2], args[3])
			local ok, new = pcall(Instance.new, className)
			assert(ok, `{className} can't be created.`)
			new.Parent = parent
			waitForReplication()
			return new
		end,
		addtag = function(_session, args: { any })
			local target, tag = assertInstance(args[1], "The target"), args[2]
			assert(type(tag) == "string" and tag ~= "" and #tag <= 100, "Invalid tag.")
			CollectionService:AddTag(target, tag)
			return true
		end,
		removetag = function(_session, args: { any })
			local target, tag = assertInstance(args[1], "The target"), args[2]
			assert(type(tag) == "string", "Invalid tag.")
			CollectionService:RemoveTag(target, tag)
			return true
		end,
		getserverloghistory = function()
			return context.LogHistory
		end,
		servercontext = function(_session, args: { any }, player: Player)
			return serverContext.request(player, table.unpack(args, 1, table.maxn(args)))
		end,
	}
end

return Actions
