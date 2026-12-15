-- Dex calls this after it makes its windows

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeAssist = require(script.Stores.CodeAssist)
local CommandBar = require(script.CommandBar)
local Executor = require(script.Stores.Executor)
local ScriptEditor = require(script.ScriptEditor)
local Scripts = require(script.Stores.Scripts)
local State = require(Dex.Core.State)

return function(dex)
	local incoming, editorOpen = State.value(nil), State.value(false)
	local context = {
		CodeAssist = CodeAssist.new(dex.API),
		Executor = Executor.new(),
		Overlay = dex.Overlay,
		Scripts = Scripts.new(),
		View = dex.Console.View,
		Open = editorOpen,
		Incoming = incoming,
		ShowConsole = function()
			dex.Console.Window.Open:set(true)
		end,
	}

	local window = dex.AddWindow({
		Title = "Script Editor",
		Size = Vector2.new(820, 520),
		Build = function(scope, content)
			ScriptEditor(scope, content, context)
		end,
	})
	dex.Scope:Add(window.Open:onChange(function(open)
		editorOpen:set(open)
	end))

	CommandBar(dex.Scope, dex.Console, context, function(code: string?)
		window.Open:set(true)
		if code then
			incoming:set({ Code = code })
		end
	end)
end
