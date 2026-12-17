--[[
	New Dex
	Developed by Moon

	Dex is a debugging suite designed to help the user debug games and find any potential vulnerabilities.

	Original notice:

	This is the final version of this script.
	You are encouraged to edit, fork, do whatever with this. I pretty much won't be updating it anymore.
	Though I would appreciate it if you kept the credits in the script if you enjoy this hard work.

	If you want more info, you can join the server: https://discord.io/zinnia
	Note that very limited to no support will be provided.
]]

local Players = game:GetService("Players")

local VERSION = "NewDex 1.5.0"

local AboutApp = require(script.Apps.About)
local Changelog = require(script.Data.Changelog)
local ChangelogApp = require(script.Apps.Changelog)
local ClientAccess = require(script.Stores.ClientAccess)
local ClickToSelect = require(script.Apps.Explorer.ClickToSelect)
local ConsoleApp = require(script.Apps.Console)
local Contexts = require(script.Stores.Contexts)
local ContextSwitcher = require(script.Shell.ContextSwitcher)
local Credits = require(script.Data.Credits)
local Dialog = require(script.Components.Dialog)
local Editors = require(script.Components.Editors)
local ExplorerApp = require(script.Apps.Explorer)
local Goodbye = require(script.Shell.Goodbye)
local Instances = require(script.Actions.Instances)
local InstanceTree = require(script.Stores.InstanceTree)
local Launcher = require(script.Shell.Launcher)
local LoadingScreen = require(script.Shell.LoadingScreen)
local LocalActions = require(script.Actions.Local)
local Logs = require(script.Stores.Logs)
local Menu = require(script.Components.Menu)
local ModelViewerApp = require(script.Apps.ModelViewer)
local New = require(script.Core.New)
local Properties = require(script.Stores.Properties)
local PropertiesApp = require(script.Apps.Properties)
local Reflection = require(script.Data.Reflection)
local RemoteInstance = require(script.Stores.RemoteInstance)
local Scope = require(script.Core.Scope)
local Selection = require(script.Stores.Selection)
local SelectionVisuals = require(script.Apps.Explorer.SelectionVisuals)
local Server = require(script.Stores.Server)
local ServerAccess = require(script.Stores.ServerAccess)
local ServerTree = require(script.Stores.ServerTree)
local Settings = require(script.Stores.Settings)
local SettingsApp = require(script.Apps.Settings)
local Sounds = require(script.Theme.Sounds)
local State = require(script.Core.State)
local Workspace = require(script.Shell.Workspace)

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local dex = script
local scope = Scope.new()
-- Custom sounds, from Config.Sounds or the attributes of portable Dex's folder
Sounds.configure(dex.Parent)
Sounds.preload()

-- Portable Dex runs without the NewDex server: no server view, and edits stay on this client
local isPortable = dex.Parent ~= nil and dex.Parent:GetAttribute("Portable") == true
if isPortable and dex.Parent:GetAttribute("OnlyInStudio") == true and not game:GetService("RunService"):IsStudio() then
	dex:Destroy()
	return
end
if isPortable then
	Server.Local = LocalActions()
end

-- linger keeps this script running that long after Dex closes, for the goodbye's sounds
local function unload(linger: number?)
	if not scope:IsDestroyed() then
		Menu.close()
		scope:Destroy()
		if linger and linger > 0 then
			task.delay(linger, function()
				Sounds.clear()
				dex:Destroy()
			end)
		else
			Sounds.clear()
			dex:Destroy()
		end
	end
end

-- Two Dexes would get each other's updates
scope:Connect(playerGui.ChildAdded, function(child)
	if child.Name == "Dex_Client" and child ~= dex.Parent then
		unload()
	end
end)

-- Shows a Roblox notification. SetCore fails until Roblox's own scripts are ready.
local function notify(title: string, text: string)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", { Title = title, Text = text, Duration = 6 })
	end)
end

-- The server closes Dex when it's taken away, and says why. It can also tell the player something, which
-- Stores/Logs also writes to the Server log. Portable Dex has no server to wait for.
if not isPortable then
	scope:Add(task.spawn(function()
		local event = game:GetService("ReplicatedStorage"):WaitForChild("NewDex_LogEvent") :: RemoteEvent
		if not scope:IsDestroyed() then
			scope:Connect(event.OnClientEvent, function(message)
				-- Messages for an older copy of Dex wait until this copy listens
				if type(message) ~= "table" or not Server.isForThisCopy(message) then
					return
				elseif message.Close == true then
					-- Unloading destroys every Dex gui, so the reason is shown by Roblox
					local reason = if type(message.Reason) == "string"
						then message.Reason
						else "You no longer have access to Dex."
					notify("Dex closed", reason)
					warn(`Dex closed: {reason}`)
					unload()
				elseif type(message.Notice) == "string" then
					notify("Dex", message.Notice)
				end
			end)
		end
	end))
end

local loadingScope = scope:Child()
local setProgress, closeLoading, showFailure = LoadingScreen(loadingScope, playerGui, VERSION)

--- Reads the API, then builds the stores, windows and launcher. Stops early if Dex is unloaded meanwhile.
local function start()
	setProgress("Reading classes", 0.2)
	if scope:IsDestroyed() then
		return
	end
	local api = Reflection.FetchAPI()
	local rmd = Reflection.FetchRMD(api)

	setProgress("Preparing", 0.5)
	if scope:IsDestroyed() then
		return
	end
	-- Above the game's own interface, so it can be inspected while it's open, but below Dex's menus and dialogs
	-- Dex's guis cover the whole screen, under Roblox's top bar too
	local shellGui = New(scope, "ScreenGui", {
		Name = "Dex_Shell",
		DisplayOrder = 99990,
		IgnoreGuiInset = true,
		Parent = playerGui,
	})
	-- Shown when Dex has loaded, with the windows
	local launcherGui = New(scope, "ScreenGui", {
		Name = "Dex_Launcher",
		DisplayOrder = 99995,
		Enabled = false,
		IgnoreGuiInset = true,
		Parent = playerGui,
	})
	local overlay = New(scope, "ScreenGui", {
		Name = "Dex_Overlay",
		DisplayOrder = 100000,
		IgnoreGuiInset = true,
		Parent = playerGui,
	})

	local function createContext(tree, access, isServer)
		local selection = Selection.new(scope)
		return {
			Tree = tree,
			Selection = selection,
			Properties = Properties.new(scope, selection, Settings, api, rmd, access),
			Actions = Instances.new(selection, tree, Settings, api, isServer),
		}
	end

	RemoteInstance.setClasses(api.Classes)
	local serverAccess = ServerAccess.new(api)
	local client = createContext(InstanceTree.new(scope, Settings, rmd), ClientAccess, false)
	local server = createContext(ServerTree.new(scope, Settings, rmd), serverAccess, true)

	setProgress("Loading apps", 0.7)
	if scope:IsDestroyed() then
		return
	end
	local logs = Logs.new(scope)
	local viewed = State.value(nil)
	local settingsOpened = State.value(0)
	local windows = Workspace.new(scope, shellGui)
	local showSelection
	local explorer, propertiesWindow, modelWindow, settingsWindow
	local contexts = Contexts.new(scope, {
		Client = client,
		Server = server,
		Access = serverAccess,
		IsShown = function()
			return explorer.Open:get() or propertiesWindow.Open:get()
		end,
		PropertiesShown = function()
			return propertiesWindow.Open:get()
		end,
	})
	explorer = windows:AddWindow({
		Title = "Explorer",
		Dock = "Right",
		Translucent = true,
		Build = function(windowScope, content)
			ContextSwitcher(windowScope, content, {
				Context = contexts.Current,
				Solid = true, -- Only the list is see-through
				OnSelected = if isPortable
					then nil
					else function(name)
						Menu.close()
						contexts:Switch(name)
					end,
				Build = function(appScope, body, name)
					local context = (contexts :: any)[name]
					ExplorerApp(appScope, body, {
						Tree = context.Tree,
						Selection = context.Selection,
						Actions = context.Actions,
						IsServer = name == "Server",
						API = api,
						Overlay = overlay,
						Solid = true,
						ViewModel = function(instance)
							viewed:set(instance)
							modelWindow.Show()
						end,
					})
				end,
			})
		end,
	})
	propertiesWindow = windows:AddWindow({
		Title = "Properties",
		Dock = "Right",
		Build = function(windowScope, content)
			ContextSwitcher(windowScope, content, {
				Context = contexts.Current,
				Build = function(appScope, body, name)
					local context = (contexts :: any)[name]
					PropertiesApp(appScope, body, {
						Properties = context.Properties,
						Selection = context.Selection,
						Settings = Settings,
						Overlay = overlay,
						OpenEditor = function(typeName, value, onApply)
							Editors(appScope, overlay, typeName, value, onApply)
						end,
					})
				end,
			})
		end,
	})
	local consoleOpen = State.value(false)
	local console
	local consoleWindow = windows:AddWindow({
		Title = "Console",
		Size = Vector2.new(720, 420),
		Build = function(windowScope, content)
			console = ConsoleApp(windowScope, content, {
				Logs = logs,
				Open = consoleOpen,
				-- An instance printed by code run with Dex: select it in the Explorer
				OnLink = function(link)
					task.spawn(function()
						if contexts:ShowPrinted(link) then
							explorer.Show()
						else
							logs:Add(
								if link.Token then "Server" else "Client",
								"That instance doesn't exist anymore.",
								Enum.MessageType.MessageWarning
							)
						end
					end)
				end,
				Views = if isPortable then { "Client" } else { "Client", "Server" },
			})
		end,
	})
	scope:Add(consoleWindow.Open:onChange(function(open)
		consoleOpen:set(open)
	end))
	modelWindow = windows:AddWindow({
		Title = "Model Viewer",
		Size = Vector2.new(380, 300),
		Build = function(windowScope, content)
			ModelViewerApp(windowScope, content, {
				Viewed = viewed,
				Overlay = overlay,
				GetPath = function(instance)
					return client.Actions:GetPath(instance)
				end,
				Close = function()
					modelWindow.Open:set(false)
				end,
			})
		end,
	})
	scope:Add(modelWindow.Open:onChange(function(open)
		if not open then
			viewed:set(nil)
		end
	end))
	settingsWindow = windows:AddWindow({
		Title = "Settings",
		Size = Vector2.new(360, 480),
		Build = function(windowScope, content)
			SettingsApp(windowScope, content, {
				Settings = Settings,
				Opened = settingsOpened,
				OnChanged = function(category)
					if category == "ScriptEditor" then
						return -- The editor reads its settings as it needs them
					end
					for _, context in { client, server } do
						if category == "Explorer" then
							context.Tree:Refresh()
						else
							context.Properties.Refresh()
						end
					end
					showSelection()
				end,
			})
		end,
	})
	scope:Add(settingsWindow.Open:onChange(function()
		settingsOpened:set(settingsOpened:get() + 1)
	end))
	local aboutWindow = windows:AddWindow({
		Title = "About",
		Size = Vector2.new(340, 360),
		Build = function(windowScope, content)
			AboutApp(windowScope, content, { Version = VERSION, Credits = Credits })
		end,
	})
	local changelogWindow = windows:AddWindow({
		Title = "What's New",
		Size = Vector2.new(380, 440),
		Build = function(windowScope, content)
			ChangelogApp(windowScope, content, { Releases = Changelog })
		end,
	})
	for _, context in { client, server } do
		scope:Add(propertiesWindow.Open:onChange(function()
			context.Selection.Pick:set(nil)
		end))
	end
	local shownSelection = { Items = State.value({}) }
	showSelection = function()
		-- Cloned so it updates even if only settings changed
		shownSelection.Items:set(table.clone(contexts:Get().Selection.Items:get()))
	end
	scope:Add(contexts.Current:onChange(showSelection))
	scope:Add(client.Selection.Items:onChange(showSelection))
	scope:Add(server.Selection.Items:onChange(showSelection))
	SelectionVisuals(scope, playerGui, shownSelection, Settings)
	ClickToSelect(scope, contexts, Settings)

	-- A launcher entry for a window
	local function toApp(name, window)
		return {
			Name = name,
			Open = window.Open,
			SetOpen = function(open)
				window.Open:set(open)
			end,
			Show = window.Show,
			IsShown = window.IsShown,
		}
	end

	local apps = {
		toApp("Explorer", explorer),
		toApp("Properties", propertiesWindow),
		toApp("Console", consoleWindow),
		toApp("Model Viewer", modelWindow),
		toApp("Settings", settingsWindow),
		toApp("About", aboutWindow),
		toApp("What's New", changelogWindow),
	}

	-- Asked before Dex unloads: each returns what would be lost, or nil
	local unloadChecks: { () -> string? } = {}
	for _, module in script.Extensions:GetChildren() do
		local ok, problem = pcall(function()
			require(module)({
				Scope = scope,
				API = api,
				--- True when there's no NewDex server; Stores.Server's Local actions can be extended
				Portable = isPortable,
				Overlay = overlay,
				Console = table.freeze({
					Window = consoleWindow,
					Content = console.Content,
					View = console.View,
					Footer = console.Footer,
					AddButton = console.AddButton,
					--- Adds a line to the "Client" or "Server" log, as an Enum.MessageType
					Log = function(context: string, message: string, messageType: Enum.MessageType)
						logs:Add(context, message, messageType)
					end,
				}),
				--- options are the same as Workspace:AddWindow
				AddWindow = function(options)
					local window = windows:AddWindow(options)
					table.insert(apps, 4, toApp(options.Title, window))
					return window
				end,
				--- check() is asked before Dex unloads, and returns what would be lost, such as unsaved work, or nil
				AddUnloadCheck = function(check: () -> string?)
					table.insert(unloadChecks, check)
				end,
			})
		end)
		if not ok then
			warn(`Dex extension {module.Name} failed to load: {problem}`)
		end
	end

	local launcher = Launcher(scope, launcherGui, {
		Apps = apps,
		OnUnload = function()
			-- Portable Dex keeps saved scripts only until it's unloaded, and comes back when the player rejoins
			local message = if isPortable
				then "Dex will close until you rejoin, and scripts will be lost, including saved ones."
				else "All Dex windows will close."
			for _, check in unloadChecks do
				local ok, lost = pcall(check)
				if ok and type(lost) == "string" and lost ~= "" then
					message ..= ` {lost}`
				end
			end
			Dialog(scope, overlay, {
				Title = "Unload Dex?",
				Message = message,
				SubmitText = "Unload",
				OnSubmit = function()
					-- So the server stops sending this copy its output
					Server.close()
					-- A little goodbye, which plays on after Dex's windows are gone
					local ok, length = pcall(Goodbye, playerGui)
					task.defer(unload, if ok then length else 0)
				end,
			})
		end,
	})

	setProgress("Ready", 1)
	if scope:IsDestroyed() then
		return
	end
	-- As the loading screen fades, the Explorer and Properties slide in and the Dex button drops in
	closeLoading()
	Sounds.play("Ready")
	launcherGui.Enabled = true
	launcher.Enter(0.3)
	windows:Enter({ explorer, propertiesWindow }, 0.1)
end

-- If anything fails, say so instead of leaving the loading screen up, then clean up what was made
local ok, problem = xpcall(start, debug.traceback)
if not ok and not scope:IsDestroyed() then
	warn(`Dex couldn't start: {problem}`)
	showFailure("Dex couldn't start. The error is in the Developer Console.")
	-- Only just before unloading: the server removes a closed copy a few seconds later, and this script with it
	task.delay(6, function()
		Server.close()
		unload()
	end)
end
