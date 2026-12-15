-- Dex calls this after it makes its windows

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeAssist = require(script.Stores.CodeAssist)
local CommandBar = require(script.CommandBar)
local Executor = require(script.Stores.Executor)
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

	function actions.loadstringclient(source: string)
		assert(type(source) == "string" and #source <= MAX_SCRIPT_SOURCE, "Missing or too long code.")
		local bytecode, problem = Lumen.toBytecode(source, CHUNK_NAME)
		return assert(bytecode, problem)
	end
	function actions.checksyntax(source: string)
		local compiled, problem = Lumen.compile(source, CHUNK_NAME)
		if compiled or type(problem) ~= "string" then
			return nil
		end
		local line, message = string.match(problem, ":(%d+): ([^\n]+)")
		return { Line = tonumber(line) or 1, Message = message or problem }
	end
	function actions.listscripts()
		return saved
	end
	function actions.savescript(name, source)
		name = checkName(name)
		assert(type(source) == "string" and #source <= MAX_SCRIPT_SOURCE, "The script is too long.")
		local index = find(name)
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
	local context = {
		CodeAssist = CodeAssist.new(dex.API),
		Executor = Executor.new(),
		Overlay = dex.Overlay,
		Scripts = Scripts.new(),
		View = dex.Console.View,
		Open = editorOpen,
		Incoming = incoming,
		Views = if dex.Portable then { "Client" } else { "Client", "Server" },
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
