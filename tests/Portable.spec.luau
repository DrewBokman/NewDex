--!strict
-- Checks that portable Dex answers requests on the client instead of waiting for a server.
local Helpers = require("./Helpers")

local waited = false
local Server = Helpers.load("src/Dex_Client/main_NewDex/Stores/Server.lua", {
	game = {
		GetService = function()
			return {
				WaitForChild = function()
					waited = true
					error("portable Dex waited for the server")
				end,
			}
		end,
	},
	require = function()
		return { is = function()
			return false
		end }
	end,
	script = { Parent = { RemoteInstance = {} } },
	string = string,
	pcall = pcall,
	select = select,
	table = table,
	type = type,
	setmetatable = setmetatable,
})

assert(not Server.isPortable(), "Dex has a server unless told otherwise")
local seen = nil
Server.Local = {
	copy = function(...)
		seen = table.pack(...)
		return true
	end,
	broken = function()
		error("no", 0)
	end,
}
assert(Server.isPortable(), "Local actions make Dex portable")

local ok, result = Server.invoke("Copy", "a", nil, "c")
assert(ok and result == true, "actions are found by their lowercase name")
assert(seen and seen.n == 3 and seen[3] == "c", "every argument is passed, nil included")

local missing, message = Server.invoke("Loadstring", "print(1)")
assert(not missing and string.find(message, "needs the NewDex server", 1, true), "missing actions explain why")
local failed, problem = Server.invoke("Broken")
assert(not failed and problem == "no", "errors are returned")
local requested = Server.request("children", 1)
assert(not requested and not waited, "the server view is refused without waiting")

-- Actions/Local: Copy keeps the copy, so Copy, Cut and Paste work in portable Dex
local function fakeInstance(name: string): any
	local instance = { Name = name, ClassName = "Part", Parent = nil :: any }
	function instance.IsA(_, className: string): boolean
		return className == "Part" or className == "Instance"
	end
	function instance.Clone(self)
		return fakeInstance(self.Name)
	end
	return instance
end
local LocalActions = Helpers.load("src/Dex_Client/main_NewDex/Actions/Local.lua", {
	game = {
		GetService = function()
			return {}
		end,
	},
	typeof = function(value: any): string
		return if type(value) == "table" and value.Clone then "Instance" else typeof(value)
	end,
	assert = assert,
	pcall = pcall,
	string = string,
	table = table,
	type = type,
})
local actions = LocalActions()
local copied, copyProblem = pcall(actions.copy, fakeInstance("Wall"))
assert(copied and copyProblem == true, `copying works ({copyProblem})`)
local folder = fakeInstance("Folder")
local pasted = actions.paste(folder)
assert(#pasted == 1 and pasted[1].Name == "Wall" and pasted[1].Parent == folder, "the copy is pasted")

print("Portable checks passed")
