--[[
	NewDex as a module, for admin systems and other scripts that load NewDex themselves instead of
	having the NewDex script in ServerScriptService.

		local loadNewDex = require(assetId) -- or require(path.to.MainModule)
		local NewDex = loadNewDex({ ChatCommands = {}, GetRank = function(player) ... end })
		NewDex.Give(player)

	load(overrides) puts NewDex in ServerScriptService, changes its Config with overrides, starts
	it, and returns its server API (see Api.md). Features, CodeExecution and RemoteSpy are merged
	into the Config's own tables; every other key replaces the Config's value. A key set to
	false turns that option off, such as OwnerRank = false.

	NewDex runs once per server: later calls return the same API and ignore their overrides. If a
	NewDex is already in ServerScriptService, that one is used, with its own Config.

	https://github.com/DrewBokman/NewDex
]]

local ServerScriptService = game:GetService("ServerScriptService")

-- Config tables whose keys are merged instead of replaced
local MERGED = { Features = true, CodeExecution = true, RemoteSpy = true }
-- Options where false means off, which NewDex's Config writes as nil
local OFF_IS_NIL = { OwnerRank = true, StudioRank = true, GetRank = true }

local LOADED_ATTRIBUTE = "LoadedByModule" -- On a NewDex this loader started
local template = script:WaitForChild("NewDex")
local loaded = nil

local function apply(config, overrides)
	for key, value in overrides do
		if MERGED[key] and type(value) == "table" and type(config[key]) == "table" then
			for name, setting in value do
				config[key][name] = setting
			end
		elseif value == false and OFF_IS_NIL[key] then
			config[key] = nil
		else
			config[key] = value
		end
	end
end

-- A NewDex that was installed the usual way: a Script with Api and Config next to it
local function findInstalled(): Instance?
	for _, child in ServerScriptService:GetChildren() do
		if child:IsA("Script") and child:FindFirstChild("Api") and child:FindFirstChild("Config") then
			if child:FindFirstChild("Dex_Client") then
				return child
			end
		end
	end
	return nil
end

return function(overrides: { [string]: any }?)
	if loaded then
		return loaded
	end

	local installed = findInstalled()
	if installed and installed:GetAttribute(LOADED_ATTRIBUTE) then
		-- Started by another copy of this module, such as the bundled one and the published one
		loaded = require(installed.Api)
	elseif installed then
		warn(
			`[NewDex] NewDex is already installed at {installed:GetFullName()}; using it with its own Config.`
				.. " Remove it to let this loader configure NewDex."
		)
		loaded = require(installed.Api)
	else
		local root = template:Clone()
		root.Name = "NewDex"
		root.Enabled = false -- This loader starts it, after changing the Config
		root:SetAttribute(LOADED_ATTRIBUTE, true)
		root.Parent = ServerScriptService
		apply(require(root.Config), overrides or {})
		loaded = require(root.Api)
	end
	loaded.start()
	return loaded
end
