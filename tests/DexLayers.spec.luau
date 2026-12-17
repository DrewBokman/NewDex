-- Run with `lune run Tests/DexLayers.spec.luau` from the repository root.
-- Checks which parts of Dex depend on which, so that they stay separate.
local fs = require("@lune/fs")

local ROOT = "src/Dex_Client/main_NewDex"
local FOLDERS = { "Core", "Theme", "Components", "Data", "Stores", "Actions", "Shell", "Apps", "Boot" }

-- What each folder may use, besides itself
local ALLOWED = {
	Core = {},
	Theme = { "Core" },
	Data = {},
	Components = { "Core", "Theme", "Data" },
	Stores = { "Core" },
	Actions = { "Core", "Stores" },
	Shell = { "Core", "Theme", "Components" },
	Apps = { "Core", "Theme", "Components", "Stores" },
	-- Puts the others together, so nothing else may use it
	Boot = { "Core", "Theme", "Components", "Data", "Stores", "Actions", "Shell", "Apps" },
}

-- The folder or file that a require resolves to, as a list of names below ROOT
local function resolve(path, expression)
	local current = string.split(path, "/")
	if current[#current] == "init" then
		table.remove(current)
	end
	for name in string.gmatch(expression, "%.([%w_]+)") do
		if name == "Parent" then
			table.remove(current)
		else
			table.insert(current, name)
		end
	end
	return current
end

local checked = 0
local function check(folder, path, source)
	for expression in string.gmatch(source, "require%(script([%w_%.]*)%)") do
		local target = resolve(path, expression)
		local targetPath = `{ROOT}/{table.concat(target, "/")}`
		assert(
			fs.isFile(`{targetPath}.lua`) or fs.isFile(`{targetPath}/init.lua`),
			`{path} requires {table.concat(target, ".")}, which doesn't exist`
		)
		local used = target[1]
		assert(used == folder or table.find(ALLOWED[folder], used), `{folder} may not use {used} ({path})`)
		if folder == "Apps" and used == "Apps" then
			assert(target[2] == string.split(path, "/")[2], `{path} may not use another app`)
		end
		checked += 1
	end
end

local function visit(folder, relative)
	for _, name in fs.readDir(`{ROOT}/{relative}`) do
		local path = `{relative}/{name}`
		if fs.isDir(`{ROOT}/{path}`) then
			visit(folder, path)
		elseif string.match(name, "%.lua$") then
			local source = fs.readFile(`{ROOT}/{path}`)
			check(folder, string.sub(path, 1, -5), source)
			assert(folder ~= "Stores" or not string.find(source, "Instance.new", 1, true), `{path} may not create UI`)
		end
	end
end

for _, folder in FOLDERS do
	assert(fs.isDir(`{ROOT}/{folder}`), `{folder} is missing`)
	visit(folder, folder)
end
assert(checked > 60, `only {checked} requires were found`)

-- The entry script may require anything that exists
for expression in string.gmatch(fs.readFile(`{ROOT}/init.client.lua`), "require%(script([%w_%.]*)%)") do
	local target = `{ROOT}/{table.concat(string.split(string.sub(expression, 2), "."), "/")}`
	assert(fs.isFile(`{target}.lua`) or fs.isFile(`{target}/init.lua`), `init requires {expression}, which doesn't exist`)
end

print(`Dex layer checks passed ({checked} requires)`)
