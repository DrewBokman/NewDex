-- Text for the values a function returned, shown after Call Function

local Format = {}

local TABLE_LIMIT = 20 -- Entries shown of a table

--- Describes one value: strings are quoted, instances show their path, and tables their first entries.
--- Tables within tables are only shown as {...}.
function Format.value(value, nested: boolean?): string
	local kind = typeof(value)
	if kind == "string" then
		return string.format("%q", value)
	elseif kind == "Instance" then
		return value:GetFullName()
	elseif kind == "table" then
		if nested then
			return "{...}"
		end
		local parts, length = {}, #value
		for key, item in value do
			if #parts == TABLE_LIMIT then
				table.insert(parts, "...")
				break
			elseif type(key) == "number" and key >= 1 and key <= length and key % 1 == 0 then
				table.insert(parts, Format.value(item, true))
			elseif type(key) == "string" and string.match(key, "^[%a_][%w_]*$") then
				table.insert(parts, `{key} = {Format.value(item, true)}`)
			else
				table.insert(parts, `[{Format.value(key, true)}] = {Format.value(item, true)}`)
			end
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	elseif kind == "number" or kind == "boolean" or kind == "nil" or kind == "EnumItem" then
		return tostring(value)
	end
	return `{kind}({tostring(value)})`
end

--- Describes the values from table.pack, one per line and numbered when there are several. Empty for none.
function Format.values(packed: { n: number, [number]: any }): string
	if packed.n == 1 then
		return Format.value(packed[1])
	end
	local lines = {}
	for index = 1, packed.n do
		lines[index] = `{index}: {Format.value(packed[index])}`
	end
	return table.concat(lines, "\n")
end

return Format
