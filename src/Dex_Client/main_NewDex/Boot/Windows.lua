--!strict
-- Makes the windows of Dex's own apps, and gives each app the stores it uses. Apps don't know each other, so
-- what one does to another, such as View Model in the Explorer's menu, is connected here.

local AboutApp = require(script.Parent.Parent.Apps.About)
local Changelog = require(script.Parent.Parent.Data.Changelog)
local ChangelogApp = require(script.Parent.Parent.Apps.Changelog)
local ConsoleApp = require(script.Parent.Parent.Apps.Console)
local Contexts = require(script.Parent.Parent.Stores.Contexts)
local ContextSwitcher = require(script.Parent.Parent.Shell.ContextSwitcher)
local Credits = require(script.Parent.Parent.Data.Credits)
local Editors = require(script.Parent.Parent.Components.Editors)
local ExplorerApp = require(script.Parent.Parent.Apps.Explorer)
local Menu = require(script.Parent.Parent.Components.Menu)
local ModelViewerApp = require(script.Parent.Parent.Apps.ModelViewer)
local PropertiesApp = require(script.Parent.Parent.Apps.Properties)
local Logs = require(script.Parent.Parent.Stores.Logs)
local Scope = require(script.Parent.Parent.Core.Scope)
local ServerAccess = require(script.Parent.Parent.Stores.ServerAccess)
local Settings = require(script.Parent.Parent.Stores.Settings)
local SettingsApp = require(script.Parent.Parent.Apps.Settings)
local State = require(script.Parent.Parent.Core.State)
local WorkspaceTypes = require(script.Parent.Parent.Shell.Workspace.Types)

type Window = WorkspaceTypes.Window

-- What this needs of the Shell's Workspace
export type Workspace = {
	AddWindow: (self: any, options: WorkspaceTypes.Options) -> Window,
}

--- What create is given (see create)
export type Options = {
	API: any,
	Version: string,
	Portable: boolean,
	Overlay: ScreenGui,
	Logs: Logs.Logs,
	Client: Contexts.ClientContext,
	Server: Contexts.ServerContext,
	ServerAccess: ServerAccess.ServerAccess,
	OnSettingsChanged: () -> (),
}

--- A launcher entry for a window
export type App = {
	Name: string,
	Open: State.State<boolean>,
	SetOpen: (open: boolean) -> (),
	Show: () -> (),
	IsShown: () -> boolean,
}

--- What create returns
export type Made = {
	Apps: { App },
	Contexts: Contexts.Contexts,
	Console: any,
	ConsoleWindow: Window,
	Explorer: Window,
	Properties: Window,
}

local Windows = {}

--- A launcher entry for a window
function Windows.toApp(name: string, window: Window): App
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

--[[
	windows is the Workspace they go in. options:
	  API, Version, Portable, Overlay (a ScreenGui for menus and dialogs)
	  Logs, Client, Server, ServerAccess: stores
	  OnSettingsChanged(): a setting that changes how instances show was changed

	Returns { Apps, Contexts, Console, ConsoleWindow, Explorer, Properties }. Apps are the launcher's entries.
	Console is what its app returned.
]]
function Windows.create(scope: Scope.Scope, windows: Workspace, options: Options): Made
	local api, overlay, isPortable = options.API, options.Overlay, options.Portable
	local logs, client, server, serverAccess = options.Logs, options.Client, options.Server, options.ServerAccess
	local viewed = State.value(nil :: Instance?)
	local settingsOpened = State.value(0)
	local explorer: Window, propertiesWindow: Window, modelWindow: Window, settingsWindow: Window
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
					for _, context: Contexts.Context<any> in { client, server } :: { any } do
						if category == "Explorer" then
							context.Tree:Refresh()
						else
							context.Properties.Refresh()
						end
					end
					options.OnSettingsChanged()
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
			AboutApp(windowScope, content, { Version = options.Version, Credits = Credits })
		end,
	})
	local changelogWindow = windows:AddWindow({
		Title = "What's New",
		Size = Vector2.new(380, 440),
		Build = function(windowScope, content)
			ChangelogApp(windowScope, content, { Releases = Changelog })
		end,
	})
	for _, context: Contexts.Context<any> in { client, server } :: { any } do
		scope:Add(propertiesWindow.Open:onChange(function()
			context.Selection.Pick:set(nil)
		end))
	end

	return {
		Apps = {
			Windows.toApp("Explorer", explorer),
			Windows.toApp("Properties", propertiesWindow),
			Windows.toApp("Console", consoleWindow),
			Windows.toApp("Model Viewer", modelWindow),
			Windows.toApp("Settings", settingsWindow),
			Windows.toApp("About", aboutWindow),
			Windows.toApp("What's New", changelogWindow),
		},
		Contexts = contexts,
		Console = console,
		ConsoleWindow = consoleWindow,
		Explorer = explorer,
		Properties = propertiesWindow,
	}
end

return Windows
