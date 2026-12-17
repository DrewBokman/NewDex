--[[
	Checks the types of the files in src that start with --!strict. Other files aren't checked.

	  lune run scripts/types path/to/globalTypes.d.luau

	Needs rojo and luau-lsp, which aftman installs, and Roblox's types, which luau-lsp publishes:
	https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/1.55.0/scripts/globalTypes.d.luau
]]
local fs = require("@lune/fs")
local process = require("@lune/process")

local SOURCEMAP = "sourcemap.json"

local definitions = process.args[1]
if not definitions or not fs.isFile(definitions) then
	print("Give the path of globalTypes.d.luau. The top of scripts/types.luau says where to get it.")
	process.exit(1)
end

local strict = {}
local function visit(folder: string)
	for _, name in fs.readDir(folder) do
		local path = `{folder}/{name}`
		if fs.isDir(path) then
			visit(path)
		elseif string.match(name, "%.luau?$") and string.match(fs.readFile(path), "^%-%-!strict") then
			table.insert(strict, path)
		end
	end
end
visit("src")
table.sort(strict)

local map = process.exec("rojo", { "sourcemap", "default.project.json", "-o", SOURCEMAP })
assert(map.ok, map.stderr)
local arguments = { "analyze", `--defs={definitions}`, `--sourcemap={SOURCEMAP}` }
table.move(strict, 1, #strict, #arguments + 1, arguments)
local result = process.exec("luau-lsp", arguments)

-- It also reports the files these require, which may not be strict
local problems = 0
for line in string.gmatch(result.stdout .. "\n" .. result.stderr, "[^\r\n]+") do
	local path = string.match(line, "^(src/[^%(]+)%(%d+,%d+%): ")
	if path and table.find(strict, path) then
		print(line)
		problems += 1
	end
end
if problems > 0 then
	print(`{problems} type problems`)
	process.exit(1)
elseif not result.ok and not string.find(result.stdout .. result.stderr, "%(%d+,%d+%): ") then
	print(result.stderr) -- It couldn't check anything
	process.exit(1)
end
print(`Types are fine in {#strict} strict files`)
