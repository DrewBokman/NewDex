-- Run with `lune run tests/MainModule.spec.luau` from the repository root.
-- Runs the NewDex MainModule on fakes, and checks that it installs NewDex once, changes its Config
-- with the overrides it's given, and uses a NewDex that's already installed.
local Helpers = require("./Helpers")

--- A fake instance with children, attributes and a parent
local function instance(className: string, name: string, children)
	local self = { ClassName = className, Name = name, Parent = nil, Attributes = {}, Children = {} }
	function self:IsA(class)
		return class == self.ClassName
	end
	function self:FindFirstChild(childName)
		return self.Children[childName]
	end
	function self:WaitForChild(childName)
		return assert(self.Children[childName], `no {childName}`)
	end
	function self:GetAttribute(attribute)
		return self.Attributes[attribute]
	end
	function self:SetAttribute(attribute, value)
		self.Attributes[attribute] = value
	end
	function self:GetFullName()
		return `ServerScriptService.{self.Name}`
	end
	for _, child in children or {} do
		self.Children[child.Name] = child
	end
	-- Children can be read as fields, like instance.Config
	return setmetatable(self, {
		__index = function(_, key)
			return rawget(self, "Children")[key]
		end,
	})
end

--- A world with a MainModule in it, and a fresh NewDex template each time
local function newWorld()
	local world = { Warnings = {}, Starts = 0, Config = nil, ServiceChildren = {} }
	local function newApi()
		local api = { Version = "1.1.0" }
		function api.start()
			world.Starts += 1
		end
		return api
	end
	world.Api = newApi()

	local template = instance("Script", "NewDex", {
		instance("ModuleScript", "Api"),
		instance("ModuleScript", "Config"),
		instance("ScreenGui", "Dex_Client"),
	})
	function template:Clone()
		local copy = instance("Script", self.Name, {
			instance("ModuleScript", "Api"),
			instance("ModuleScript", "Config"),
			instance("ScreenGui", "Dex_Client"),
		})
		copy.Enabled = true
		world.Clone = copy
		return copy
	end

	local service = {}
	function service:GetChildren()
		return world.ServiceChildren
	end
	local load = Helpers.load("module/MainModule.luau", {
		script = instance("ModuleScript", "MainModule", { template }),
		game = {
			GetService = function(_, name)
				assert(name == "ServerScriptService", `unexpected service {name}`)
				return service
			end,
		},
		warn = function(message)
			table.insert(world.Warnings, message)
		end,
		require = function(module)
			if module.Name == "Config" then
				world.Config = world.Config
					or {
						Users = { [1] = 3 },
						OwnerRank = 3,
						StudioRank = 3,
						ChatCommands = { "/dex" },
						Features = { Dex = 1, RemoteSpy = 2, CodeExecution = 3 },
						CodeExecution = { LogToOutput = true, LogSource = false },
					}
				return world.Config
			end
			return world.Api
		end,
	})
	world.Load = load
	return world
end

-- It installs NewDex disabled, changes the Config, and starts it once
do
	local world = newWorld()
	local api = world.Load({
		Users = {},
		OwnerRank = false,
		ChatCommands = {},
		Features = { RemoteSpy = 3 },
		CodeExecution = { LogSource = true },
		GiveOnJoin = true,
	})
	assert(api == world.Api and world.Starts == 1, "it starts NewDex and returns its API")
	local root = world.Clone
	assert(root.Parent ~= nil and root.Name == "NewDex", "NewDex is put in ServerScriptService")
	assert(root.Enabled == false, "with its script off, so only the loader starts it")
	assert(root:GetAttribute("LoadedByModule") == true, "and marked as started by the loader")

	local config = world.Config
	assert(next(config.Users) == nil and #config.ChatCommands == 0, "lists are replaced")
	assert(config.OwnerRank == nil, "false turns an option off")
	assert(config.StudioRank == 3, "options that aren't given are kept")
	assert(config.Features.Dex == 1 and config.Features.RemoteSpy == 3, "Features are merged")
	assert(config.CodeExecution.LogSource == true and config.CodeExecution.LogToOutput == true, "and so is CodeExecution")
	assert(config.GiveOnJoin == true, "new options are set")

	local again = world.Load({ OwnerRank = 3 })
	assert(again == api and world.Starts == 1 and config.OwnerRank == nil, "it only loads once per server")
	assert(#world.Warnings == 0, "without warnings")
end

-- A NewDex installed the usual way is used as it is, with a warning
do
	local world = newWorld()
	local installed = instance("Script", "NewDex", {
		instance("ModuleScript", "Api"),
		instance("ModuleScript", "Config"),
		instance("ScreenGui", "Dex_Client"),
	})
	world.ServiceChildren = { instance("Folder", "Other"), installed }
	local api = world.Load({ OwnerRank = false })
	assert(api == world.Api and world.Clone == nil, "the installed NewDex is used, nothing is copied")
	assert(world.Config == nil, "and its Config isn't changed")
	assert(#world.Warnings == 1 and string.find(world.Warnings[1], "already installed"), "with a warning")
end

-- One started by another copy of the module, such as the bundled one, is used without a warning
do
	local world = newWorld()
	local started = instance("Script", "NewDex", {
		instance("ModuleScript", "Api"),
		instance("ModuleScript", "Config"),
		instance("ScreenGui", "Dex_Client"),
	})
	started:SetAttribute("LoadedByModule", true)
	world.ServiceChildren = { started }
	local api = world.Load({})
	assert(api == world.Api and world.Clone == nil and #world.Warnings == 0, "the running NewDex is used quietly")
end

print("MainModule: ok")
