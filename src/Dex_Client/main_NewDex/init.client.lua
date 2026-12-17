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

local VERSION = "NewDex 1.5.1"

local ClientAccess = require(script.Stores.ClientAccess)
local ClickToSelect = require(script.Apps.Explorer.ClickToSelect)
local Dialog = require(script.Components.Dialog)
local Extensions = require(script.Boot.Extensions)
local Goodbye = require(script.Shell.Goodbye)
local Instances = require(script.Actions.Instances)
local InstanceTree = require(script.Stores.InstanceTree)
local Launcher = require(script.Shell.Launcher)
local LoadingScreen = require(script.Shell.LoadingScreen)
local LocalActions = require(script.Actions.Local)
local Logs = require(script.Stores.Logs)
local New = require(script.Core.New)
local Properties = require(script.Stores.Properties)
local Reflection = require(script.Data.Reflection)
local RemoteInstance = require(script.Stores.RemoteInstance)
local Scope = require(script.Core.Scope)
local Selection = require(script.Stores.Selection)
local SelectionVisuals = require(script.Apps.Explorer.SelectionVisuals)
local Server = require(script.Stores.Server)
local ServerAccess = require(script.Stores.ServerAccess)
local ServerTree = require(script.Stores.ServerTree)
local Session = require(script.Boot.Session)
local Settings = require(script.Stores.Settings)
local Sounds = require(script.Theme.Sounds)
local State = require(script.Core.State)
local Windows = require(script.Boot.Windows)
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

local unload = Session(scope, dex, playerGui, isPortable)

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
	local shownSelection = { Items = State.value({}) }
	local contexts
	local function showSelection()
		-- Cloned so it updates even if only settings changed
		shownSelection.Items:set(table.clone(contexts:Get().Selection.Items:get()))
	end
	local windows = Workspace.new(scope, shellGui)
	local options = {
		API = api,
		Version = VERSION,
		Portable = isPortable,
		Overlay = overlay,
		Logs = Logs.new(scope),
		Client = client,
		Server = server,
		ServerAccess = serverAccess,
		OnSettingsChanged = showSelection,
	}
	local made = Windows.create(scope, windows, options)
	contexts = made.Contexts
	scope:Add(contexts.Current:onChange(showSelection))
	scope:Add(client.Selection.Items:onChange(showSelection))
	scope:Add(server.Selection.Items:onChange(showSelection))
	SelectionVisuals(scope, playerGui, shownSelection, Settings)
	ClickToSelect(scope, contexts, Settings)

	local whatWouldBeLost = Extensions(scope, script.Extensions, windows, made, options)

	local launcher = Launcher(scope, launcherGui, {
		Apps = made.Apps,
		OnUnload = function()
			-- Portable Dex keeps saved scripts only until it's unloaded, and comes back when the player rejoins
			local message = if isPortable
				then "Dex will close until you rejoin, and scripts will be lost, including saved ones."
				else "All Dex windows will close."
			for _, lost in whatWouldBeLost() do
				message ..= ` {lost}`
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
	windows:Enter({ made.Explorer, made.Properties }, 0.1)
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
