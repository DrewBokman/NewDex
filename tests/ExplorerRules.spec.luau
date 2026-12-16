-- Run with `lune run tests/ExplorerRules.spec.luau` from the repository root.
-- Checks the Explorer's keyboard moves, drop rules and how Call Function shows what was returned.
local Helpers = require("./Helpers")

local Navigation = Helpers.load("src/Dex_Client/main_NewDex/Apps/Explorer/Navigation.lua", { math = math })

-- Fake instances: a typeof that knows them, and a path for Format
local Fake = {}
Fake.__index = Fake
local function fake(name: string, parent: any?): any
	return setmetatable({ Name = name, Parent = parent }, Fake)
end
function Fake:GetFullName(): string
	return if self.Parent then `{self.Parent:GetFullName()}.{self.Name}` else self.Name
end
local Format = Helpers.load("src/Dex_Client/main_NewDex/Apps/Explorer/Format.lua", {
	typeof = function(value)
		return if getmetatable(value) == Fake then "Instance" else typeof(value)
	end,
	string = string,
	table = table,
	type = type,
	tostring = tostring,
})

-- Navigation.resolve over a small tree:
-- 1 Workspace (open)
-- 2   Model (open)
-- 3     Part
-- 4   Folder (closed, has children)
-- 5 Lighting
local rows = {
	{ Instance = "Workspace", Depth = 1, Expanded = true },
	{ Instance = "Model", Depth = 2, Expanded = true },
	{ Instance = "Part", Depth = 3, Expanded = false },
	{ Instance = "Folder", Depth = 2, Expanded = false },
	{ Instance = "Lighting", Depth = 1, Expanded = false },
}
local parents = { Workspace = true, Model = true, Folder = true }
local function hasChildren(instance)
	return parents[instance] == true
end
local function check(index, key, action, target, message)
	local gotAction, gotTarget = Navigation.resolve(rows, index, key, hasChildren)
	assert(
		gotAction == action and gotTarget == target,
		`{message}: expected {action} {target}, got {gotAction} {gotTarget}`
	)
end

check(3, "Up", "Select", 2, "Up selects the row above")
check(3, "Down", "Select", 4, "Down selects the row below")
check(1, "Up", "Select", 1, "Up stops at the first row")
check(5, "Down", "Select", 5, "Down stops at the last row")
check(nil, "Down", "Select", 1, "Down without a current row starts at the top")
check(nil, "Up", "Select", 5, "Up without a current row starts at the bottom")
check(nil, "Left", nil, nil, "Left without a current row does nothing")
check(2, "Left", "Collapse", 2, "Left collapses an open row")
check(3, "Left", "Select", 2, "Left on a closed row selects its parent")
check(4, "Left", "Select", 1, "the parent is the closest row above with less depth")
check(5, "Left", nil, nil, "a top row has no parent to go to")
check(4, "Right", "Expand", 4, "Right expands a closed row")
check(1, "Right", "Select", 2, "Right on an open row selects its first child")
check(3, "Right", nil, nil, "Right does nothing without children")
check(4, "Enter", "Expand", 4, "Enter expands a closed row")
check(2, "Enter", "Collapse", 2, "Enter collapses an open row")
check(3, "Enter", nil, nil, "Enter does nothing without children")
assert(Navigation.resolve({}, nil, "Down", hasChildren) == nil, "an empty tree has nowhere to go")

-- Navigation.canDrop
local game = fake("game")
local workspace = fake("Workspace", game)
local model = fake("Model", workspace)
local part = fake("Part", model)
local folder = fake("Folder", workspace)
assert(Navigation.canDrop({ part }, folder), "a part can move into another folder")
assert(not Navigation.canDrop({ part }, model), "moving into the current parent changes nothing")
assert(Navigation.canDrop({ part, folder }, model), "unless one of them comes from somewhere else")
assert(not Navigation.canDrop({ model }, model), "not into itself")
assert(not Navigation.canDrop({ model }, part), "not into its own descendant")
assert(not Navigation.canDrop({ folder, model }, part), "not into a descendant of any of them")
assert(Navigation.canDrop({ part }, game), "into the game itself")

-- Format.value
assert(Format.value("hi") == '"hi"', "strings are quoted")
assert(Format.value(42) == "42" and Format.value(true) == "true", "numbers and booleans as they are")
assert(Format.value(nil) == "nil", "nil is shown")
assert(Format.value(part) == "game.Workspace.Model.Part", `instances show their path, got {Format.value(part)}`)
assert(Format.value({ 1, "a" }) == '{1, "a"}', `arrays show their items, got {Format.value({ 1, "a" })}`)
assert(Format.value({ x = 1 }) == "{x = 1}", "names show as keys")
assert(Format.value({ ["two words"] = 1 }) == '{["two words"] = 1}', "other keys are bracketed")
assert(Format.value({ { 1 } }) == "{{...}}", "tables within tables are cut short")
local long = {}
for index = 1, 30 do
	long[index] = index
end
local shown = Format.value(long)
assert(string.find(shown, "20, ...}", 1, true) and not string.find(shown, "21", 1, true), `long tables stop, got {shown}`)

-- Format.values, from table.pack
assert(Format.values({ n = 0 }) == "", "nothing returned is empty")
assert(Format.values(table.pack("ok")) == '"ok"', "one value isn't numbered")
assert(Format.values(table.pack(1, nil, part)) == "1: 1\n2: nil\n3: game.Workspace.Model.Part", "nils in between are kept")

print("Explorer rule checks passed")
