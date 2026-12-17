-- Dex calls this after it makes its windows

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeAssist = require(script.Stores.CodeAssist)
local CommandBar = require(script.CommandBar)
local Executor = require(script.Stores.Executor)
local Input = require(Dex.Core.Input)
local Layout = require(script.ScriptEditor.Layout)
local ScriptEditor = require(script.ScriptEditor)
local Scripts = require(script.Stores.Scripts)
local Server = require(Dex.Stores.Server)
local State = require(Dex.Core.State)

local MAX_SCRIPTS = 100
local MAX_SCRIPT_SOURCE = 100000
local CHUNK_NAME = "NewDex"

--- Without a server, code is compiled here with Lumen and scripts are kept until Dex closes
local function addLocalActions(actions)
	local Lumen = require(script.Lumen)
	local saved = {}
	local function find(name: string): number?
		for index, entry in saved do
			if entry.Name == name then
				return index
			end
		end
		return nil
	end
	local function checkName(name: any): string
		assert(type(name) == "string", "The name must be text.")
		name = string.match(name, "^%s*(.-)%s*$")
		assert(name ~= "" and #name <= 60 and not string.find(name, "%c"), "Invalid name.")
		return name
	end

	--- The line and message of a compiler error, like the server's
	local function parseError(problem: string): (number, string)
		local line, message = string.match(problem, ":(%d+): ([^\n]+)")
		return tonumber(line) or 1, message or problem
	end

	--- Like the server's: code that doesn't compile fails with "Line N: message"
	function actions.loadstringclient(source: string)
		assert(type(source) == "string" and #source <= MAX_SCRIPT_SOURCE, "Missing or too long code.")
		local bytecode, problem = Lumen.toBytecode(source, CHUNK_NAME)
		if type(bytecode) ~= "string" then
			local line, message = parseError(tostring(problem))
			error(`Line {line}: {message}`, 0)
		end
		return bytecode
	end
	function actions.checksyntax(source: string)
		local compiled, problem = Lumen.compile(source, CHUNK_NAME)
		if compiled or type(problem) ~= "string" then
			return nil
		end
		local line, message = parseError(problem)
		return { Line = line, Message = message }
	end
	function actions.listscripts()
		return saved
	end
	--- Like the server's: isNew refuses a name that another script has instead of replacing it
	function actions.savescript(name, source, isNew)
		name = checkName(name)
		assert(type(source) == "string" and #source <= MAX_SCRIPT_SOURCE, "The script is too long.")
		local index = find(name)
		assert(not (index and isNew == true), "A script with that name already exists.")
		assert(index or #saved < MAX_SCRIPTS, `You can't save more than {MAX_SCRIPTS} scripts.`)
		saved[index or #saved + 1] = { Name = name, Source = source }
		return true
	end
	function actions.renamescript(name, newName)
		name, newName = checkName(name), checkName(newName)
		local index = assert(find(name), "That script doesn't exist.")
		assert(name == newName or not find(newName), "A script with that name already exists.")
		saved[index] = { Name = newName, Source = saved[index].Source }
		return true
	end
	function actions.deletescript(name)
		local index = find(checkName(name))
		if index then
			table.remove(saved, index)
		end
		return true
	end
end

return function(dex)
	if dex.Portable and Server.Local then
		addLocalActions(Server.Local)
	end
	local incoming, editorOpen = State.value(nil), State.value(false)
	local window

	--[[
		Opens the console, or brings it to the front. The first time, before it has a place of its own, it
		opens where it covers as little of the script editor as it can.
	]]
	local function showConsole()
		local console = dex.Console.Window
		local frame = window and window.Frame
		local isNew = console.LastPosition == nil and console.Docked:get() == nil and console.Home == nil
		local gui = frame and frame:FindFirstAncestorOfClass("ScreenGui")
		if isNew and gui and not console.Open:get() then
			local at = Input.toOffset(gui, frame.AbsolutePosition)
			local area = {
				X = at.X,
				Y = at.Y,
				Width = frame.AbsoluteSize.X,
				Height = frame.AbsoluteSize.Y,
			}
			local size, screen = console.FloatSize, gui.AbsoluteSize
			local x, y = Layout.beside(area, size.X, size.Y, screen.X, screen.Y)
			console.LastPosition = Vector2.new(x, y)
		end
		if console.Show then
			console.Show()
		else
			console.Open:set(true)
		end
	end

	local context = {
		CodeAssist = CodeAssist.new(dex.API),
		-- Where Dex lets extensions write to the console's logs, run code is logged in the log of where it ran
		Executor = Executor.new(dex.Console.Log),
		Overlay = dex.Overlay,
		Scripts = Scripts.new(),
		View = dex.Console.View,
		Open = editorOpen,
		Incoming = incoming,
		Views = if dex.Portable then { "Client" } else { "Client", "Server" },
		ShowConsole = showConsole,
		--- Where Dex has it, check() is asked before Dex unloads, and returns what would be lost, or nil
		AddUnloadCheck = dex.AddUnloadCheck,
	}

	window = dex.AddWindow({
		Title = "Script Editor",
		Size = Vector2.new(820, 520),
		Build = function(scope, content)
			ScriptEditor(scope, content, context)
		end,
	})
	dex.Scope:Add(window.Open:onChange(function(open)
		editorOpen:set(open)
	end))

	-- Opens the editor, or brings it to the front, with code as a new script if it's given
	CommandBar(dex.Scope, dex.Console, context, function(code: string?)
		if window.Show then
			window.Show()
		else
			window.Open:set(true)
		end
		if code then
			incoming:set({ Code = code })
		end
	end)
end
