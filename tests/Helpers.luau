--!strict
-- Loads the repository's modules in Lune, with a few Roblox globals filled in.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local task = require("@lune/task")

local Helpers = {}

--- Runs the module at path (from the repository root) and returns what it returns.
--- globals are added to its environment.
function Helpers.load(path: string, globals: { [string]: any }?): any
	local environment: { [string]: any } = { task = task, typeof = typeof }
	for name, value in globals or {} do
		environment[name] = value
	end
	return luau.load(fs.readFile(path), {
		debugName = path,
		environment = environment :: any,
	})()
end

return Helpers
