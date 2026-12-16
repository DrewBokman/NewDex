--!strict
-- Run with `lune run tests/AppsConsole.spec.luau` from the repository root.
-- Checks the Console's toolbar layout and its selection of log lines.
local Helpers = require("./Helpers")

local GLOBALS = { math = math, string = string, table = table, next = next }
local Toolbar = Helpers.load("src/Dex_Client/main_NewDex/Apps/Console/Toolbar.lua", GLOBALS)
local LineSelection = Helpers.load("src/Dex_Client/main_NewDex/Apps/Console/LineSelection.lua", GLOBALS)

-- Whether two parts on the same row overlap
local function overlaps(a, b): boolean
	return a.Row == b.Row and a.X < b.X + b.Width and b.X < a.X + a.Width
end

-- Checks that no parts overlap, that each fits the width, and that the field isn't squeezed
local function check(width: number, buttonsWidth: number, label: string)
	local parts, rows = Toolbar.arrange(width, true, buttonsWidth)
	local list = { parts.Switch, parts.Filters, parts.Field, parts.Buttons }
	for index, part in list do
		assert(part.X >= 0 and part.X + part.Width <= width, `{label}: part {index} doesn't fit in {width}`)
		for other = index + 1, #list do
			assert(not overlaps(part, list[other]), `{label}: parts {index} and {other} overlap`)
		end
	end
	assert(parts.Field.Width >= math.min(Toolbar.MIN_FIELD, width), `{label}: the field is {parts.Field.Width} wide`)
	return parts, rows
end

---------------------------------------------------------------------------------------------------
-- Toolbar: one row when there's room, more rows instead of overlapping when there isn't

do
	-- A wide floating Console, with and without the code execution buttons
	local parts, rows, compact = Toolbar.arrange(704, true, 104)
	assert(rows == 1 and not compact, "a wide Console has one row with full filter names")
	assert(parts.Field.X == 334 and parts.Field.Width == 704 - 334 - 6 - 104, "the field takes the space between")
	assert(parts.Buttons.X + parts.Buttons.Width == 704, "the buttons end at the right edge")
	local withCode = check(704, 224, "wide with code execution")
	assert(withCode.Field.Width >= Toolbar.MIN_FIELD and withCode.Buttons.Row == 0, "the buttons from extensions still fit")

	-- Docked to a side: 340 wide, so the bar is 324
	for _, buttonsWidth in { 104, 224 } do
		local docked, dockedRows, dockedCompact = Toolbar.arrange(324, true, buttonsWidth)
		check(324, buttonsWidth, `docked with {buttonsWidth} of buttons`)
		assert(dockedRows == 2 and dockedCompact, `a docked Console has two rows, not {dockedRows}`)
		assert(docked.Field.Row == 1 and docked.Buttons.Row == 1, "the field and buttons share the second row")
		assert(docked.Buttons.X + docked.Buttons.Width == 324, "the buttons stay on the right")
	end

	-- The narrowest window
	for _, width in { 204, 260, 400, 500, 580 } do
		check(width, 224, `{width} wide`)
	end

	-- Without a view switch the filters start the row
	local single = Toolbar.arrange(704, false, 104)
	assert(single.Filters.X == 0 and single.Switch == nil, "without a switch the filters come first")

	-- flow on its own: a flexible item grows, and items after it move along
	local placed, count = Toolbar.flow(100, { { Width = 20 }, { Width = 30, Flexible = true }, { Width = 10 } }, 5)
	assert(count == 1 and placed[2].Width == 30 + 30 and placed[3].X == 90, "the flexible item takes what's left")
end

---------------------------------------------------------------------------------------------------
-- Selecting lines: plain, Ctrl and Shift clicks, and the text shown for them

do
	local shown = {}
	for index = 1, 6 do
		shown[index] = {
			Message = `message {index}`,
			Text = `line {index}`,
			Time = if index == 3 then "" else "12:00:0" .. index,
		}
	end
	local selected, anchor = {}, nil
	local function click(index: number, mode: string?)
		selected, anchor = LineSelection.click(selected, shown, anchor, shown[index], mode)
	end
	local function count(): number
		return #LineSelection.ordered(selected, shown)
	end

	click(2)
	assert(count() == 1 and selected[shown[2]], "a click selects one line")
	click(5, "Range")
	assert(count() == 4 and selected[shown[2]] and selected[shown[5]], "Shift selects the lines between")
	click(4, "Range")
	assert(count() == 3 and not selected[shown[5]], "the range starts from the same line")
	click(6, "Toggle")
	assert(count() == 4 and selected[shown[6]], "Ctrl adds a line")
	click(3, "Toggle")
	assert(count() == 3 and not selected[shown[3]], "Ctrl removes a selected line")
	click(1)
	assert(count() == 1 and selected[shown[1]], "a plain click selects only that line")
	click(1)
	assert(count() == 0 and anchor == nil, "clicking the only selected line deselects it")

	assert(LineSelection.text({ shown[2] }, 100) == "message 2", "one line shows its whole message")
	local text = LineSelection.text(LineSelection.ordered(LineSelection.all(shown), shown), 1000)
	local expected = "12:00:01 line 1\n12:00:02 line 2\n         line 3\n12:00:04 line 4\n12:00:05 line 5\n12:00:06 line 6"
	assert(text == expected, `lines are shown with their times:\n{text}`)
	assert(#LineSelection.text(LineSelection.ordered(LineSelection.all(shown), shown), 20) == 20, "the text is capped")
	assert(#LineSelection.ordered({ [{}] = true }, shown) == 0, "lines out of view aren't shown")
end

print("Console checks passed")
