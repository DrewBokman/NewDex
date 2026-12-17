--!strict
-- Run with `lune run tests/ConsoleLinks.spec.luau` from the repository root.
-- Checks how code run with Dex prints instances: as their paths, with links the console can follow.
local Helpers = require("./Helpers")

-- A fake instance: typeof says Instance, and GetFullName gives its path
local function instance(path: string): any
	return setmetatable({ Path = path }, {
		__tostring = function()
			return "Name only"
		end,
		__index = {
			GetFullName = function(self)
				return self.Path
			end,
		},
	})
end
local function fakeTypeof(value: any): string
	if type(value) == "table" and value.Path then
		return "Instance"
	end
	return typeof(value)
end

local Printed = Helpers.load("src/Dex_Client/main_NewDex/Core/Printed.lua", { typeof = fakeTypeof })

-- An instance prints as its path, and the link covers it
local part = instance("Workspace.Model.Part")
local text, links = Printed.format("found", part, 3)
assert(text == "found Workspace.Model.Part 3", `as its path ({text})`)
assert(#links == 1 and links[1].Instance == part, "one link")
assert(string.sub(text, links[1].Start, links[1].Finish) == "Workspace.Model.Part", "around the path")
local _, none = Printed.format("plain", nil, true)
assert(#none == 0, "no links without instances")

-- Links wait for their message, and are given once
Printed.link(text, links)
assert(Printed.take("something else") == nil, "other messages have none")
assert(Printed.take(text) == links, "the message gets its links")
assert(Printed.take(text) == nil, "only once")

-- The server sends numbers for instances, which find them again
local wire = Printed.toWire(links)
assert(#wire == 1 and wire[1].Start == links[1].Start and type(wire[1].Token) == "number", "a number for the instance")
assert(Printed.byToken(wire[1].Token) == part, "the number finds the instance")
assert(Printed.toWire(links)[1].Token == wire[1].Token, "the same instance keeps its number")
assert(#Printed.toWire(links, 10) == 0, "links past the kept text are left out")
assert(Printed.byToken("1") == nil and Printed.byToken(-5) == nil, "anything else finds nothing")

-- print and warn in code's globals print paths and keep the links
local printed, warned = {}, {}
local env = Printed.install({}, {
	print = function(message)
		table.insert(printed, message)
	end,
	warn = function(message)
		table.insert(warned, message)
	end,
})
env.print(part)
env.warn("missing", part)
assert(printed[1] == "Workspace.Model.Part", `print shows the path ({printed[1]})`)
assert(warned[1] == "missing Workspace.Model.Part", `warn too ({warned[1]})`)
assert(Printed.take(printed[1]) ~= nil and Printed.take(warned[1]) ~= nil, "both keep their links")

print("ConsoleLinks: ok")
