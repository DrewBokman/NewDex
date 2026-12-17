-- Run with `lune run tests/Boot.spec.luau` from the repository root.
-- Runs what Dex starts with, Boot/Windows and Boot/Extensions, on fake apps, stores and windows.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")

local ROOT = "src/Dex_Client/main_NewDex/"
local State = Helpers.load(`{ROOT}Core/State.lua`)
local Scope = Helpers.load(`{ROOT}Core/Scope.lua`)

--- Stands for the modules of Dex: script.Parent.Parent.Apps.Console is the string "Apps.Console"
local function modulePath(path: string): any
	return setmetatable({}, {
		__index = function(_, name)
			return modulePath(if path == "" then name else `{path}.{name}`)
		end,
		__tostring = function()
			return path
		end,
	})
end

-- The apps keep what they were given
local built = {}
local function app(name: string, result: any?)
	return function(_, _, context)
		built[name] = context
		return result
	end
end

local switched = {}
local shownPrinted = true
local contexts
local modules = {
	["Core.State"] = State,
	["Data.Changelog"] = {},
	["Data.Credits"] = {},
	["Components.Editors"] = function() end,
	["Components.Menu"] = { close = function() end },
	["Stores.Settings"] = {},
	-- Required only for their types
	["Core.Scope"] = {},
	["Stores.Logs"] = {},
	["Stores.ServerAccess"] = {},
	["Shell.Workspace.Types"] = {},
	["Stores.Contexts"] = {
		new = function(_, options)
			contexts = { Client = options.Client, Server = options.Server, Current = State.value("Client"), Options = options }
			function contexts:Switch(name)
				table.insert(switched, name)
			end
			function contexts:ShowPrinted()
				return shownPrinted
			end
			return contexts
		end,
	},
	["Shell.ContextSwitcher"] = function(scope, content, options)
		options.Build(scope, content, "Client")
	end,
	["Apps.About"] = app("About"),
	["Apps.Changelog"] = app("Changelog"),
	["Apps.Console"] = app("Console", { Content = "content", View = "view", Footer = "footer", AddButton = "add" }),
	["Apps.Explorer"] = app("Explorer"),
	["Apps.ModelViewer"] = app("ModelViewer"),
	["Apps.Properties"] = app("Properties"),
	["Apps.Settings"] = app("Settings"),
}
local environment = {
	Enum = { MessageType = { MessageWarning = "Warning" } },
	Vector2 = roblox.Vector2,
	script = { Parent = { Parent = modulePath("") } },
	require = function(path)
		return modules[tostring(path)] or error(`nothing fakes {path}`)
	end,
}
local Windows = Helpers.load(`{ROOT}Boot/Windows.lua`, environment)

local function newStores()
	local refreshed = { Tree = 0, Properties = 0 }
	return {
		Refreshed = refreshed,
		Tree = {
			Refresh = function()
				refreshed.Tree += 1
			end,
		},
		Properties = {
			Refresh = function()
				refreshed.Properties += 1
			end,
		},
		Selection = { Pick = State.value("picking") },
		Actions = {},
	}
end

local scope = Scope.new()
local windows = {}
function windows:AddWindow(options)
	local window = { Open = State.value(false), Title = options.Title }
	function window.Show()
		window.Open:set(true)
	end
	function window.IsShown()
		return window.Open:get()
	end
	options.Build(scope, {})
	return window
end
local logged = {}
local changes = 0
local options = {
	API = "api",
	Version = "NewDex Test",
	Portable = false,
	Overlay = "overlay",
	Logs = {
		Add = function(_, context, message)
			table.insert(logged, `{context}: {message}`)
		end,
	},
	Client = newStores(),
	Server = newStores(),
	ServerAccess = {},
	OnSettingsChanged = function()
		changes += 1
	end,
}
local made = Windows.create(scope, windows, options)

local function names()
	local result = {}
	for _, entry in made.Apps do
		table.insert(result, entry.Name)
	end
	return table.concat(result, ", ")
end

-- The windows, and what connects them
do
	assert(names() == "Explorer, Properties, Console, Model Viewer, Settings, About, What's New", names())
	assert(not contexts.Options.IsShown(), "nothing is open")
	made.Apps[1].SetOpen(true)
	assert(made.Explorer.Open:get() and contexts.Options.IsShown(), "the Explorer opens from the launcher")
	assert(not contexts.Options.PropertiesShown())

	built.Explorer.ViewModel("a model")
	assert(made.Apps[4].IsShown() and built.ModelViewer.Viewed:get() == "a model", "View Model opens the viewer")
	built.ModelViewer.Close()
	assert(built.ModelViewer.Viewed:get() == nil, "closing it forgets the model")

	made.Properties.Open:set(true)
	assert(options.Client.Selection.Pick:get() == nil, "opening Properties stops picking")

	assert(not built.Console.Open:get())
	made.ConsoleWindow.Open:set(true)
	assert(built.Console.Open:get(), "the Console knows it's open")
	shownPrinted = false
	built.Console.OnLink({ Token = 1 })
	assert(logged[1] == "Server: That instance doesn't exist anymore.", `a dead link says so ({logged[1]})`)
end

-- Settings refresh what they change, in both views
do
	built.Settings.OnChanged("Explorer")
	built.Settings.OnChanged("Properties")
	built.Settings.OnChanged("ScriptEditor")
	for _, stores in { options.Client, options.Server } do
		assert(stores.Refreshed.Tree == 1 and stores.Refreshed.Properties == 1, "refreshed once each")
	end
	assert(changes == 2, "the script editor reads its own settings")
end

-- Extensions: one that fails is skipped, windows go after the Console, and unload checks are asked
do
	local given
	local extensions = {
		["1"] = function(dex)
			given = dex
			dex.AddWindow({ Title = "Remote Spy", Build = function() end })
			dex.AddUnloadCheck(function()
				return nil
			end)
			dex.AddUnloadCheck(function()
				error("broken check")
			end)
			dex.AddUnloadCheck(function()
				return "Unsaved code will be lost."
			end)
		end,
		["2"] = function()
			error("broken extension")
		end,
	}
	local warnings = {}
	local Extensions = Helpers.load(`{ROOT}Boot/Extensions.lua`, {
		script = { Parent = { Windows = "Windows" } },
		require = function(target)
			return if target == "Windows" then Windows else extensions[target.Name]
		end,
		warn = function(text)
			table.insert(warnings, text)
		end,
	})
	local folder = {
		GetChildren = function()
			return { { Name = "2" }, { Name = "1" } }
		end,
	}
	local lost = Extensions(scope, folder, windows, made, options)
	assert(#warnings == 1 and string.find(warnings[1], "broken extension"), "the broken one is warned about")
	assert(string.find(names(), "Console, Remote Spy, Model Viewer", 1, true), names())
	assert(given.API == "api" and given.Overlay == "overlay" and given.Portable == false and given.Scope == scope)
	assert(given.Console.Content == "content" and given.Console.Window == made.ConsoleWindow)
	given.Console.Log("Client", "hello", "Output")
	assert(logged[#logged] == "Client: hello", "it can log")
	local texts = lost()
	assert(#texts == 1 and texts[1] == "Unsaved code will be lost.", "only what would be lost")
end

print("Boot checks passed")
