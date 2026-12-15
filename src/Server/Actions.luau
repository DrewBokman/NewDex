--[[
	What Dex's client can ask the server to do to the game.

	Each action is called as action(session, args, player), after the player was checked for
	the Dex feature. session holds the player's clipboard. Actions that need another feature
	check it themselves. Other modules add actions to the table returned by Actions.new.
]]

local CollectionService = game:GetService("CollectionService")

-- Changing these could give someone else's rank, or remove a player without the rank check in destroy
local LOCKED_PLAYER_PROPERTIES = { parent = true, userid = true, name = true }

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

--- Creates the actions. context has Permissions, ServerContext and LogHistory (an array).
function Actions.new(context)
	local permissions, serverContext = context.Permissions, context.ServerContext

	return {
		destroy = function(_session, args, player: Player)
			local target = assertInstance(args[1], "The target")
			if target:IsA("Player") then
				local theirs, ours = permissions:GetRank(target), permissions:GetRank(player)
				assert(
					target ~= player and (theirs == nil or (ours ~= nil and theirs < ours)),
					`You can't remove {target.DisplayName} (@{target.Name}), their rank isn't lower than yours.`
				)
			end
			target:Destroy()
			return true
		end,
		clearclipboard = function(session)
			session.Clipboard = {}
			return true
		end,
		duplicate = function(_session, args)
			local new = assert(assertInstance(args[1], "The target"):Clone(), "This instance can't be copied.")
			new.Parent = args[2]
			waitForReplication()
			return new
		end,
		copy = function(session, args)
			local new = assert(assertInstance(args[1], "The target"):Clone(), "This instance can't be copied.")
			table.insert(session.Clipboard, new)
			return true -- Can't return the copy, it isn't parented
		end,
		paste = function(session, args)
			local parent = assertInstance(args[1], "The parent")
			local pasted = {}
			for _, original in session.Clipboard do
				local cloned = original:Clone()
				cloned.Parent = parent
				table.insert(pasted, cloned)
			end
			waitForReplication()
			return pasted
		end,
		setproperty = function(_session, args)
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
			if value == nil or isLocked(target, property) then
				return false
			end
			(target :: any)[property] = value
			return true
		end,
		setpropertyattribute = function(_session, args)
			local target, name, value = assertInstance(args[1], "The target"), args[2], args[3]
			assert(type(name) == "string", "Invalid attribute.")
			if value == nil then
				return false
			end
			target:SetAttribute(name, value)
			return true
		end,
		-- Sets a property or attribute to nil
		clear = function(_session, args)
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
		ungroup = function(_session, args)
			local model = assertInstance(args[1], "The model")
			assert(model:IsA("Model") and not model:IsA("WorldRoot"), "Only models can be ungrouped.")
			local parent = assert(model.Parent, "The model has no parent.")
			local children = model:GetChildren()
			for _, child in children do
				child.Parent = parent
			end
			model:Destroy()
			waitForReplication()
			return children
		end,
		instancenew = function(_session, args)
			local className, parent = args[1], args[2]
			assert(type(className) == "string" and #className <= 100, "Invalid class name.")
			assert(parent == nil or typeof(parent) == "Instance", "Invalid parent.")
			local ok, new = pcall(Instance.new, className)
			assert(ok, `{className} can't be created.`)
			new.Parent = parent
			waitForReplication()
			return new
		end,
		addtag = function(_session, args)
			local target, tag = assertInstance(args[1], "The target"), args[2]
			assert(type(tag) == "string" and tag ~= "" and #tag <= 100, "Invalid tag.")
			CollectionService:AddTag(target, tag)
			return true
		end,
		removetag = function(_session, args)
			local target, tag = assertInstance(args[1], "The target"), args[2]
			assert(type(tag) == "string", "Invalid tag.")
			CollectionService:RemoveTag(target, tag)
			return true
		end,
		getserverloghistory = function()
			return context.LogHistory
		end,
		servercontext = function(_session, args, player: Player)
			return serverContext.request(player, table.unpack(args, 1, table.maxn(args)))
		end,
	}
end

return Actions
