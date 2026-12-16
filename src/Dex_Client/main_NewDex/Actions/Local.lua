--[[
	The server's actions, done on this client, for portable Dex.

	Changes only happen on this client: nothing replicates to the server or other players.
	Extensions can add actions to the returned table, with lowercase names.
]]

local CollectionService = game:GetService("CollectionService")

-- Asset ids may be entered as only a number
local ASSET_HINTS = { "id$", "texture", "image", "sound", "mesh", "skybox", "decal" }

local function assertInstance(value: any, what: string): Instance
	assert(typeof(value) == "Instance", `{what} must be an instance.`)
	return value
end

local function assertNotPlayer(instance: Instance)
	assert(not instance:IsA("Player"), "Players can't be changed from portable Dex.")
end

--- Creates the actions, with their own clipboard
return function()
	local clipboard = {}

	return {
		clearclipboard = function()
			clipboard = {}
			return true
		end,
		copy = function(target)
			assertNotPlayer(assertInstance(target, "The target"))
			local new = assert(target:Clone(), "This instance can't be copied.")
			table.insert(clipboard, new)
			return true
		end,
		paste = function(parent)
			assertInstance(parent, "The parent")
			local pasted = {}
			for _, original in clipboard do
				local cloned = original:Clone()
				cloned.Parent = parent
				table.insert(pasted, cloned)
			end
			return pasted
		end,
		duplicate = function(target, parent)
			assertNotPlayer(assertInstance(target, "The target"))
			local new = assert(target:Clone(), "This instance can't be copied.")
			new.Parent = parent
			return new
		end,
		destroy = function(target)
			assertNotPlayer(assertInstance(target, "The target"))
			target:Destroy()
			return true
		end,
		setproperty = function(target, property, value)
			assertInstance(target, "The target")
			if type(value) == "string" and string.match(value, "^%d+$") then
				local lower = string.lower(property)
				for _, hint in ASSET_HINTS do
					if string.find(lower, hint) then
						value = `rbxassetid://{value}`
						break
					end
				end
			end
			if value == nil then
				return false
			end
			assertNotPlayer(target);
			(target :: any)[property] = value
			return true
		end,
		setpropertyattribute = function(target, name, value)
			assertInstance(target, "The target")
			if value == nil then
				return false
			end
			target:SetAttribute(name, value)
			return true
		end,
		clear = function(target, name, isAttribute)
			assertInstance(target, "The target")
			if isAttribute then
				target:SetAttribute(name, nil)
			else
				assert(name ~= "Parent" and not target:IsA("Player"), `{name} can't be cleared.`);
				(target :: any)[name] = nil
			end
			return true
		end,
		ungroup = function(model)
			assertInstance(model, "The model")
			assert(model:IsA("Model") and not model:IsA("WorldRoot"), "Only models can be ungrouped.")
			local parent = assert(model.Parent, "The model has no parent.")
			local children = model:GetChildren()
			for _, child in children do
				child.Parent = parent
			end
			model:Destroy()
			return children
		end,
		instancenew = function(className, parent)
			local ok, new = pcall(Instance.new, className)
			assert(ok, `{className} can't be created.`)
			new.Parent = parent
			return new
		end,
		addtag = function(target, tag)
			assertInstance(target, "The target")
			assert(type(tag) == "string" and tag ~= "", "Invalid tag.")
			CollectionService:AddTag(target, tag)
			return true
		end,
		removetag = function(target, tag)
			CollectionService:RemoveTag(assertInstance(target, "The target"), tag)
			return true
		end,
		getserverloghistory = function()
			return {}
		end,
	}
end
