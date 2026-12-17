-- Run with `lune run tests/CodeuiComponents.spec.luau` from the repository root.
-- Runs the code editor, the command bar field, the completion list, the command bar and the run confirmation
-- on fake instances, and checks what they do when keys are pressed, text is typed and suggestions are clicked.
local Helpers = require("./Helpers")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local Vector2, Vector3, Color3 = roblox.Vector2, roblox.Vector3, roblox.Color3
-- Roblox rounds offsets that aren't whole numbers, where Lune refuses them
local UDim2 = {
	new = function(xScale, xOffset, yScale, yOffset)
		return roblox.UDim2.new(xScale or 0, math.round(xOffset or 0), yScale or 0, math.round(yOffset or 0))
	end,
	fromOffset = function(x, y)
		return roblox.UDim2.fromOffset(math.round(x), math.round(y))
	end,
	fromScale = roblox.UDim2.fromScale,
}
local ROOT = "src/Dex_Client/main_NewDex/"
local EXTENSION = `{ROOT}Extensions/CodeExecution/`

-- Enum.X.Y is the string "X.Y"
local Enum = setmetatable({}, {
	__index = function(_, kind)
		return setmetatable({}, {
			__index = function(_, item)
				return `{kind}.{item}`
			end,
		})
	end,
})

--- A signal with Connect and Fire
local function signal()
	local handlers = {}
	local self = {}
	function self:Connect(handler)
		local connection = {}
		handlers[connection] = handler
		function connection.Disconnect()
			handlers[connection] = nil
		end
		connection.Destroy = connection.Disconnect
		return connection
	end
	function self:Fire(...)
		for connection, handler in table.clone(handlers) do
			if handlers[connection] then
				handler(...)
			end
		end
	end
	return self
end

local EVENTS = { Activated = true, Focused = true, FocusLost = true, InputBegan = true, InputChanged = true, InputEnded = true }
local made = {}

--[[
	A fake instance: properties are stored, events are signals, and setting a property fires its
	GetPropertyChangedSignal right away. Set(key, value) stores without firing, and Changed(key) fires.
	A TextBox has a caret of -1 without focus, like in Roblox.
]]
local function instance(className: string)
	local values = {
		ClassName = className,
		Visible = true,
		AbsolutePosition = Vector2.new(0, 0),
		AbsoluteSize = Vector2.new(400, 300),
		AbsoluteWindowSize = Vector2.new(400, 300),
		TextBounds = Vector2.new(0, 0),
	}
	if className == "ScrollingFrame" then
		values.CanvasPosition = Vector2.new(0, 0)
	elseif className == "TextBox" then
		values.CursorPosition = -1
		values.SelectionStart = -1
		values.Text = ""
	end
	local signals = {}
	local object = {}
	local function changed(name)
		signals[name] = signals[name] or signal()
		return signals[name]
	end
	local methods = {
		GetPropertyChangedSignal = function(_, name)
			return changed(name)
		end,
		Destroy = function()
			values.Destroyed = true
		end,
		CaptureFocus = function()
			local wasFocused = values.Focused
			values.Focused = true
			if not wasFocused then
				changed("Event Focused"):Fire()
			end
			if values.CursorPosition < 1 then
				object.CursorPosition = #values.Text + 1
			end
		end,
		ReleaseFocus = function()
			values.Focused = false
			object.CursorPosition = -1
			changed("Event FocusLost"):Fire(false)
		end,
		IsFocused = function()
			return values.Focused == true
		end,
		Set = function(_, key, value)
			values[key] = value
		end,
		Changed = function(_, key)
			if signals[key] then
				signals[key]:Fire()
			end
		end,
	}
	setmetatable(object, {
		__index = function(_, key)
			if values[key] ~= nil then
				return values[key]
			elseif EVENTS[key] then
				return changed(`Event {key}`)
			end
			return methods[key]
		end,
		__newindex = function(_, key, value)
			values[key] = value
			if signals[key] then
				signals[key]:Fire()
			end
		end,
	})
	table.insert(made, object)
	return object
end

local function find(check, after: number?)
	for index = (after or 0) + 1, #made do
		if check(made[index]) and not made[index].Destroyed then
			return made[index]
		end
	end
	return nil
end
local function all(check, after: number?)
	local found = {}
	for index = (after or 0) + 1, #made do
		if check(made[index]) and not made[index].Destroyed then
			table.insert(found, made[index])
		end
	end
	return found
end

-- Modules are required by these names
local function token(name: string)
	return { Name = name }
end
local Dex = {
	Components = {
		Caret = token("Caret"),
		Corner = token("Corner"),
		Dialog = token("Dialog"),
		Interaction = token("Interaction"),
		Label = token("Label"),
		Menu = token("Menu"),
	},
	Core = {
		Highlighter = token("Highlighter"),
		Input = token("Input"),
		New = token("New"),
		Scope = token("Scope"),
		State = token("State"),
	},
	Theme = token("Theme"),
}
Dex.Components.Parent = Dex
Dex.Core.Parent = Dex
local Extension = {
	Colors = token("Colors"),
	Confirm = token("Confirm"),
	Luau = { Lexer = token("Lexer") },
	Components = {
		CodeEditor = token("CodeEditor"),
		CodeField = token("CodeField"),
		CodeText = token("CodeText"),
		CompletionPopup = token("CompletionPopup"),
	},
}
Extension.Components.Parent = Extension
Extension.Luau.Parent = Extension

local modules = {}
local function fakeRequire(target)
	return assert(modules[target], `nothing fakes {target.Name}`)
end

local held = {} -- Keys held down, by name
local UserInputService = {
	InputBegan = signal(),
	InputChanged = signal(),
	InputEnded = signal(),
	IsKeyDown = function(_, key)
		return held[key] == true
	end,
}
-- Monospaced: 8 by 16 pixels a character
local TextService = {
	GetTextSize = function(_, text: string)
		local widest, lines = 0, 0
		for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
			widest = math.max(widest, #line)
			lines += 1
		end
		return Vector2.new(widest * 8, lines * 16)
	end,
}
local RunService = { Heartbeat = signal() }
local game = {
	GetService = function(_, name)
		local services = { UserInputService = UserInputService, TextService = TextService, RunService = RunService }
		return assert(services[name], `no fake {name}`)
	end,
}

--[[
	Lune can keep running forever after task.cancel stops a delayed thread on a busy machine. The modules get
	delays that a cancel only marks as stopped: the delayed function is skipped, and the thread still ends.
	Other threads are cancelled as usual.
]]
local stoppedDelays = setmetatable({}, { __mode = "k" })
local moduleTask = setmetatable({
	delay = function(seconds: number, callback, ...)
		local thread
		thread = task.delay(seconds, function(...)
			if stoppedDelays[thread] == false then
				callback(...)
			end
		end, ...)
		stoppedDelays[thread] = false
		return thread
	end,
	cancel = function(thread)
		if stoppedDelays[thread] == false then
			stoppedDelays[thread] = true
		else
			task.cancel(thread)
		end
	end,
}, { __index = task })

local globals = {
	Color3 = Color3,
	Enum = Enum,
	Instance = { new = instance },
	UDim = roblox.UDim,
	UDim2 = UDim2,
	Vector2 = Vector2,
	game = game,
	require = fakeRequire,
	task = moduleTask,
	utf8 = utf8,
}
--- Loads a module with the fakes, as if it were in folder
local function load(path: string, folder, as)
	local environment = table.clone(globals)
	environment.script = {
		Parent = folder,
		FindFirstAncestor = function()
			return Dex
		end,
	}
	modules[as] = Helpers.load(path, environment)
	return modules[as]
end

local State = load(`{ROOT}Core/State.lua`, Dex.Core, Dex.Core.State)
local Scope = Helpers.load(`{ROOT}Core/Scope.lua`, { task = moduleTask })
load(`{ROOT}Core/New.lua`, Dex.Core, Dex.Core.New)

-- Every color is different
local colors = {}
local COLORS = {
	"Surface",
	"SurfaceRaised",
	"Field",
	"Hover",
	"Press",
	"Selected",
	"Border",
	"BorderSubtle",
	"Text",
	"TextMuted",
	"TextDisabled",
	"Warning",
	"Danger",
	"Info",
}
for _, kind in { "Keyword", "Global", "Call", "String", "Number", "Comment" } do
	table.insert(COLORS, `Code{kind}`)
end
for index, name in COLORS do
	colors[name] = State.value(Color3.fromRGB(index, index, index))
end
local Theme = {
	Mode = State.value("Dark"),
	Font = "Font",
	FontBold = "FontBold",
	Text = { Small = 13, Body = 14, Title = 15 },
	Radius = { Small = roblox.UDim.new(0, 4), Medium = roblox.UDim.new(0, 6), Full = roblox.UDim.new(1, 0) },
	color = function(name)
		return (assert(colors[name], `unknown color {name}`))
	end,
}
modules[Dex.Theme] = Theme
modules[Dex.Core.Scope] = {} -- Components require it only for its type

local keys = { Ctrl = false, Shift = false }
local drags = {}
modules[Dex.Core.Input] = {
	isPrimary = function(input)
		return input.UserInputType == "UserInputType.MouseButton1" or input.UserInputType == "UserInputType.Touch"
	end,
	isCtrlDown = function()
		return keys.Ctrl
	end,
	isShiftDown = function()
		return keys.Shift
	end,
	--- Keeps onMove and onEnd, so a test can move and release
	drag = function(_, _, onMove, onEnd)
		table.insert(drags, { Move = onMove, End = onEnd })
	end,
	-- The fake guis start at the top-left, like Dex's, which ignore the inset
	toOffset = function(_, position)
		return position
	end,
}
modules[Dex.Components.Interaction] = function() end
load(`{ROOT}Components/Corner.lua`, Dex.Components, Dex.Components.Corner)
load(`{ROOT}Components/Label.lua`, Dex.Components, Dex.Components.Label)
local dialogs = {}
modules[Dex.Components.Dialog] = function(_, _, options)
	table.insert(dialogs, options)
end
local menus = {}
modules[Dex.Components.Menu] = {
	open = function(_, _, options)
		table.insert(menus, options)
	end,
}
-- Shows ghost text in brackets, so tests can see where it is
modules[Dex.Core.Highlighter] = {
	format = function(source, _, ghost, from)
		if ghost then
			source = `{string.sub(source, 1, ghost.At - 1)}[{ghost.Text}]{string.sub(source, ghost.At)}`
		end
		return string.sub(source, from or 1)
	end,
}
load(`{ROOT}Components/Caret.luau`, Dex.Components, Dex.Components.Caret)
load(`{EXTENSION}Luau/Lexer.luau`, Extension.Luau, Extension.Luau.Lexer)
load(`{EXTENSION}Colors.luau`, Extension, Extension.Colors)
load(`{EXTENSION}Components/CodeText.luau`, Extension.Components, Extension.Components.CodeText)
load(`{EXTENSION}Components/CompletionPopup.luau`, Extension.Components, Extension.Components.CompletionPopup)
local CodeEditor = load(`{EXTENSION}Components/CodeEditor.luau`, Extension.Components, Extension.Components.CodeEditor)
local CodeField = load(`{EXTENSION}Components/CodeField.luau`, Extension.Components, Extension.Components.CodeField)
load(`{EXTENSION}Confirm.luau`, Extension, Extension.Confirm)
local CommandBar = load(`{EXTENSION}CommandBar.luau`, Extension, token("CommandBar"))

local overlay = instance("ScreenGui")
overlay.AbsoluteSize = Vector2.new(1000, 800)

-- Suggests a few methods after a colon
local METHODS = { "GetService", "GetChildren", "GetAttribute" }
local function complete(source: string, cursor: number)
	local before = string.sub(source, 1, cursor - 1)
	local from, word = string.match(before, ":()([%w_]*)$")
	if not from then
		return nil
	end
	local items = {}
	for _, name in METHODS do
		if string.sub(name, 1, #word) == word then
			table.insert(items, { Label = name, Kind = "Method" })
		end
	end
	return { From = from, Items = items }
end

local function boxAfter(start: number)
	return assert(find(function(object)
		return object.ClassName == "TextBox"
	end, start))
end
--- The rows of the completion list made after start, which are its buttons
local function suggestionRows(start: number)
	return all(function(object)
		return object.ClassName == "TextButton" and object.ZIndex == 52
	end, start)
end
local function visibleSuggestions(start: number)
	local labels = {}
	for _, row in suggestionRows(start) do
		if row.Visible and row.Parent.Visible then
			local label = find(function(object)
				return object.ClassName == "TextLabel" and object.Parent == row and object.Font == "Font.Code"
			end, start)
			table.insert(labels, label.Text)
		end
	end
	return labels
end

--- Lets deferred threads and short delays run
local function settle(seconds: number?)
	task.wait(seconds)
	task.wait()
end

--[[
	Changes the box the way typing does. With deferred signals, the text and the caret both change before
	the handlers run; without them, the text handler runs before the caret moves.
]]
local function typeInto(box, text: string, cursor: number, deferred: boolean)
	if deferred then
		box:Set("Text", text)
		box:Set("CursorPosition", cursor)
		box:Changed("Text")
		box:Changed("CursorPosition")
	else
		box.Text = text
		box.CursorPosition = cursor
	end
	settle()
end
--- Inserts text at the caret, replacing the selection if there is one
local function typeText(box, inserted: string, deferred: boolean)
	local source, cursor, anchor = box.Text, box.CursorPosition, box.SelectionStart
	local first, last = cursor, cursor
	if anchor > 0 and anchor ~= cursor then
		first, last = math.min(anchor, cursor), math.max(anchor, cursor)
	end
	box:Set("SelectionStart", -1)
	typeInto(box, string.sub(source, 1, first - 1) .. inserted .. string.sub(source, last), first + #inserted, deferred)
end
local function press(key: string)
	UserInputService.InputBegan:Fire({ UserInputType = "UserInputType.Keyboard", KeyCode = `KeyCode.{key}` })
	settle()
end
local function editor(source: string, settings: { [string]: boolean }?)
	local start = #made
	local text = State.value(source)
	local scope = Scope.new()
	CodeEditor(scope, {
		Text = text,
		Overlay = overlay,
		Complete = complete,
		Settings = settings,
		Props = { Size = UDim2.fromOffset(400, 300) },
	})
	local box = boxAfter(start)
	box:CaptureFocus()
	return box, text, start, scope
end
--- Puts the caret at position, as a click does
local function moveCaret(box, position: number)
	box.CursorPosition = position
	settle()
end

-- Enter at the end of a line that has another line after it
for _, deferred in { true, false } do
	-- Auto indent reads the line Enter was pressed on
	local box = editor("if x then\nend")
	moveCaret(box, 10)
	typeText(box, "\n", deferred)
	assert(box.Text == "if x then\n    \nend", `indents after then ({box.Text})`)
	if deferred then
		assert(box.CursorPosition == 15, `the caret is on the new line ({box.CursorPosition})`)
	end

	-- Enter picks a suggestion without removing the line break after the word
	box = editor("local p = game:GetSe\nprint(p)")
	moveCaret(box, 21)
	typeText(box, "r", deferred)
	assert(box.CursorPosition == 22, "typed")
	typeText(box, "\n", deferred)
	assert(box.Text == "local p = game:GetService()\nprint(p)", `Enter accepts the suggestion ({box.Text})`)
	if deferred then
		assert(box.CursorPosition == 27, `between its brackets ({box.CursorPosition})`)
	end

	-- A suggestion that is the word already typed doesn't take Enter
	box = editor("x = game:GetServic")
	moveCaret(box, 19)
	typeText(box, "e", deferred)
	typeText(box, "\n", deferred)
	assert(box.Text == "x = game:GetService\n", `Enter adds a line after a word typed in full ({box.Text})`)

	-- Ctrl+Enter takes the line break back out, and leaves the caret where it was
	box = editor("print(1)\nprint(2)")
	moveCaret(box, 9)
	keys.Ctrl = true
	typeText(box, "\n", deferred)
	keys.Ctrl = false
	assert(box.Text == "print(1)\nprint(2)", "Ctrl+Enter doesn't add a line")
	if deferred then
		assert(box.CursorPosition == 9, `the caret stays at the end of the line ({box.CursorPosition})`)
	end
end

-- Enter after a line that opens a block adds its end, unless it has one
for _, deferred in { true, false } do
	local box = editor("if x then")
	moveCaret(box, 10)
	typeText(box, "\n", deferred)
	assert(box.Text == "if x then\n    \nend", `adds end ({box.Text})`)
	if deferred then
		assert(box.CursorPosition == 15, `the caret is inside the block ({box.CursorPosition})`)
	end

	box = editor("f(function())")
	moveCaret(box, 13)
	typeText(box, "\n", deferred)
	assert(box.Text == "f(function()\n    \nend)", `end goes before the bracket ({box.Text})`)

	box = editor("repeat")
	moveCaret(box, 7)
	typeText(box, "\n", deferred)
	assert(box.Text == "repeat\n    \nuntil", `repeat gets until ({box.Text})`)

	box = editor("local t = {}")
	moveCaret(box, 12)
	typeText(box, "\n", deferred)
	assert(box.Text == "local t = {\n    \n}", `brackets open onto their own lines ({box.Text})`)

	-- Enter before the last bracket of a for line finishes it: do after the bracket, the caret in the block
	box = editor("for i,v in pairs(workspace:GetChildren())")
	moveCaret(box, 41)
	typeText(box, "\n", deferred)
	assert(
		box.Text == "for i,v in pairs(workspace:GetChildren()) do\n    \nend",
		`the bracket stays on the line and do follows it ({box.Text})`
	)
	if deferred then
		assert(box.CursorPosition == 50, `the caret is in the block ({box.CursorPosition})`)
	end

	box = editor("    if ready")
	moveCaret(box, 13)
	typeText(box, "\n", deferred)
	assert(box.Text == "    if ready then\n        \n    end", `if gets then and end ({box.Text})`)

	box = editor("while true do\nend")
	moveCaret(box, 14)
	typeText(box, "\n", deferred)
	assert(box.Text == "while true do\n    \nend", `a finished line with its end only indents ({box.Text})`)

	box = editor("for i in pairs(")
	moveCaret(box, 16)
	typeText(box, "\n", deferred)
	assert(not string.find(box.Text, "do"), `an open bracket isn't finished ({box.Text})`)

	box = editor("if x then", { AutoEnd = false })
	moveCaret(box, 10)
	typeText(box, "\n", deferred)
	assert(box.Text == "if x then\n    ", `the setting turns it off ({box.Text})`)
end

-- Long code is colored too, only around the lines in view, and again as it scrolls
do
	local lines = {}
	for index = 1, 3000 do
		table.insert(lines, `local value{index} = {index}`)
	end
	local start = #made
	local box = editor(table.concat(lines, "\n"))
	local highlighted = assert(find(function(object)
		return object.ClassName == "TextLabel" and object.RichText == true
	end, start), "the colored label")
	local scroller = box.Parent.Parent
	scroller.CanvasPosition = Vector2.new(0, 0)
	assert(string.find(highlighted.Text, "^local value1 = 1\n"), `the top lines are colored ({string.sub(highlighted.Text, 1, 40)})`)
	assert(#highlighted.Text < 20000, `only around the lines in view ({#highlighted.Text})`)
	scroller.CanvasPosition = Vector2.new(0, 16 * 2000)
	assert(string.find(highlighted.Text, "value2000", 1, true), "scrolled down, the lines there are colored")
	assert(not string.find(highlighted.Text, "value1 =", 1, true), "and not the top ones")
	assert(highlighted.Position.Y.Offset > 16 * 1900, "the label is over them")
	-- Scrolled far down, the code gets shorter in lines, as after Minify: no error, its last lines show
	box:Set("Text", string.rep("x = 1 ", 2000) .. "\n" .. string.rep("y = 2 ", 2000))
	box:Set("CursorPosition", -1)
	box:Changed("Text")
	settle()
	assert(string.find(highlighted.Text, "y = 2", 1, true), `the last lines are colored ({string.sub(highlighted.Text, 1, 30)})`)
end

-- Backspace in a line's indentation erases a whole indent level, as Tab added one
do
	local box = editor("        x")
	moveCaret(box, 9)
	typeInto(box, "       x", 8, true) -- Backspace
	assert(box.Text == "    x" and box.CursorPosition == 5, `one indent level goes ({box.Text})`)
	typeInto(box, "   x", 4, true)
	assert(box.Text == "x" and box.CursorPosition == 1, `and the next ({box.Text})`)

	box = editor("      x") -- Six spaces: back to four
	moveCaret(box, 7)
	typeInto(box, "     x", 6, true)
	assert(box.Text == "    x", `to the previous level ({box.Text})`)

	box = editor("a   b") -- Spaces after code are erased one at a time
	moveCaret(box, 5)
	typeInto(box, "a  b", 4, true)
	assert(box.Text == "a  b", `only in indentation ({box.Text})`)
end

-- Holding Backspace erases faster the longer it's held, then a word at a time, and it all undoes as one
do
	local box = editor("local value = abc + defgh")
	box:CaptureFocus()
	moveCaret(box, 26)
	press("Backspace")
	typeInto(box, "local value = abc + defg", 25, true)
	assert(box.Text == "local value = abc + defg", `at first one at a time ({box.Text})`)
	task.wait(0.85)
	typeInto(box, "local value = abc + def", 24, true)
	assert(box.Text == "local value = abc + de", `held, two at a time ({box.Text})`)
	task.wait(1.2)
	typeInto(box, "local value = abc + d", 22, true)
	assert(box.Text == "local value = abc + ", `held longer, the rest of the word ({box.Text})`)
	typeInto(box, "local value = abc +", 20, true)
	assert(box.Text == "local value = abc ", `then the next run, a symbol ({box.Text})`)
	UserInputService.InputEnded:Fire({ UserInputType = "UserInputType.Keyboard", KeyCode = "KeyCode.Backspace" })
	typeInto(box, "local value = abc", 18, true)
	assert(box.Text == "local value = abc", `let go, one at a time again ({box.Text})`)
end

-- Brackets and quotes close themselves, a typed closer steps over the one that's there, and erasing
-- an opener erases its closer
do
	local box = editor("")
	moveCaret(box, 1)
	typeText(box, "(", true)
	assert(box.Text == "()" and box.CursorPosition == 2, `( closes ({box.Text})`)
	typeText(box, ")", true)
	assert(box.Text == "()" and box.CursorPosition == 3, `) steps over ({box.Text}, {box.CursorPosition})`)

	box = editor("")
	moveCaret(box, 1)
	typeText(box, "[", true)
	assert(box.Text == "[]", `[ closes ({box.Text})`)
	typeInto(box, "]", 1, true) -- Backspace
	assert(box.Text == "" and box.CursorPosition == 1, `erasing [ erases ] ({box.Text})`)

	box = editor("")
	moveCaret(box, 1)
	typeText(box, '"', true)
	assert(box.Text == '""' and box.CursorPosition == 2, `quotes close ({box.Text})`)
	typeText(box, "a", true)
	typeText(box, '"', true)
	assert(box.Text == '"a"' and box.CursorPosition == 4, `a typed quote steps over ({box.Text})`)

	box = editor("isn")
	moveCaret(box, 4)
	typeText(box, "'", true)
	assert(box.Text == "isn'", `no closing quote after a word ({box.Text})`)

	box = editor("x")
	moveCaret(box, 1)
	typeText(box, "(", true)
	assert(box.Text == "(x", `no closer before a word ({box.Text})`)

	box = editor("", { AutoCloseBrackets = false, AutoCloseQuotes = true })
	moveCaret(box, 1)
	typeText(box, "(", true)
	assert(box.Text == "(", `the setting turns brackets off ({box.Text})`)
	typeText(box, "'", true)
	assert(box.Text == "(''", `but not quotes ({box.Text})`)
end

-- Undo and redo still work when the text box undoes on its own first, as Roblox's can: its change is
-- put back, and Dex's own history runs
for _, deferred in { true, false } do
	local box, text = editor("")
	moveCaret(box, 1)
	for _, character in { "l", "o", "c", "a", "l", " ", "x" } do
		typeText(box, character, deferred)
	end
	keys.Ctrl, held["KeyCode.Z"] = true, true
	typeInto(box, "local x", 6, deferred) -- The box's own undo, which knows nothing of Dex's steps
	typeInto(box, "loca", 5, deferred)
	assert(box.Text == "local x", `the box's undo is put back ({box.Text})`)
	press("Z")
	assert(box.Text == "local ", `Dex undoes ({box.Text})`)
	held["KeyCode.Z"] = nil
	held["KeyCode.Y"] = true
	typeInto(box, "", 1, deferred) -- The box's own redo
	press("Y")
	held["KeyCode.Y"] = nil
	keys.Ctrl = false
	assert(box.Text == "local x" and text:get() == "local x", `Dex redoes ({box.Text})`)
end

-- Undo takes back what the editor added with a key in one step, and Ctrl+A (⌘A on a Mac) selects all
for _, deferred in { true, false } do
	local box = editor("x = ")
	moveCaret(box, 5)
	typeText(box, "(", deferred)
	assert(box.Text == "x = ()", `closed ({box.Text})`)
	keys.Ctrl = true
	press("Z")
	keys.Ctrl = false
	assert(box.Text == "x = ", `one undo takes the pair back ({box.Text})`)

	box = editor("if x then")
	moveCaret(box, 10)
	typeText(box, "\n", deferred)
	assert(box.Text == "if x then\n    \nend", "end added")
	keys.Ctrl = true
	press("Z")
	keys.Ctrl = false
	assert(box.Text == "if x then", `one undo takes the line and its end back ({box.Text})`)

	keys.Ctrl = true
	press("A")
	keys.Ctrl = false
	assert(box.SelectionStart == 1 and box.CursorPosition == #box.Text + 1, "Ctrl+A selects everything")
end

-- The selected suggestion shows faded after the caret, and Tab fills it in
do
	local start = #made
	local box = editor("x = game:GetSer")
	local label = find(function(object)
		return object.ClassName == "TextLabel" and object.RichText == true and object.ZIndex == 3
	end, start)
	moveCaret(box, 16)
	typeText(box, "v", true)
	assert(label.Text == "x = game:GetServ[ice]", `the rest of the suggestion follows the caret ({label.Text})`)
	press("Tab")
	assert(box.Text == "x = game:GetService()", `Tab fills it in, with brackets ({box.Text})`)
	assert(box.CursorPosition == 21, `the caret is between them ({box.CursorPosition})`)
	assert(label.Text == "x = game:GetService()", `and the ghost is gone ({label.Text})`)

	box = editor("x = game:GetSer", { InlineSuggestions = false, SuggestWhileTyping = true })
	label = find(function(object)
		return object.ClassName == "TextLabel" and object.RichText == true and object.ZIndex == 3
	end, #made - 40)
	moveCaret(box, 16)
	typeText(box, "v", true)
	assert(not string.find(box.Text, "%["), "no ghost with the setting off")

	start = #made
	box = editor("x = game:GetSer", { SuggestWhileTyping = false })
	moveCaret(box, 16)
	typeText(box, "v", true)
	assert(#visibleSuggestions(start) == 0, "no suggestions while typing with the setting off")
end

-- Indent guides run through indented lines
do
	local start = #made
	editor("if x then\n    y()\n\n    z()\nend")
	local guides = all(function(object)
		return object.ClassName == "Frame" and object.BackgroundTransparency == 0.82 and object.Visible
	end, start)
	assert(#guides == 1, `one guide for the block ({#guides})`)
	-- Lines 2 to 4, 16 pixels each, after 6 of padding
	assert(guides[1].Position == UDim2.fromOffset(6, 22), `at the first level ({guides[1].Position})`)
	assert(guides[1].Size == UDim2.fromOffset(1, 48), `through the blank line ({guides[1].Size})`)

	start = #made
	editor("if x then\n    y()\nend", { IndentGuides = false })
	assert(#all(function(object)
		return object.ClassName == "Frame" and object.BackgroundTransparency == 0.82 and object.Visible
	end, start) == 0, "the setting turns them off")
end

-- Clicking a suggestion inserts it, although the click takes the focus from the box first
do
	local box, _, start = editor("local p = game:Get\nprint(p)", { AutoCloseBrackets = false })
	moveCaret(box, 19)
	typeText(box, "S", true)
	assert(#visibleSuggestions(start) == 1, "one suggestion")
	local row = suggestionRows(start)[1]
	local click = { UserInputType = "UserInputType.MouseButton1", Position = Vector3.new(0, 0, 0) }
	row.InputBegan:Fire(click)
	-- The press takes the focus, which leaves the box without a caret
	box:ReleaseFocus()
	settle()
	assert(#visibleSuggestions(start) == 1, "the list stays open while it's pressed")
	settle(0.5)
	assert(#visibleSuggestions(start) == 1, "even for a slow click")
	row.Activated:Fire()
	drags[#drags].End()
	settle()
	assert(box.Text == "local p = game:GetService\nprint(p)", `the click inserts the suggestion ({box.Text})`)
	assert(box:IsFocused() and box.CursorPosition == 26, "and the box has the focus back")

	-- A press that ends somewhere else keeps the list, and gives the focus back
	moveCaret(box, 26)
	typeText(box, ":", true)
	typeText(box, "G", true)
	assert(#visibleSuggestions(start) == 3, "three suggestions")
	row = suggestionRows(start)[2]
	row.InputBegan:Fire(click)
	box:ReleaseFocus()
	local currentLine = find(function(object)
		return object.ClassName == "Frame" and object.BackgroundTransparency == 0.5
	end, start)
	assert(not currentLine.Visible, "no current line without focus")
	drags[#drags].End()
	settle()
	assert(box:IsFocused(), "the focus is back")
	assert(box.CursorPosition == 28 and currentLine.Visible, "at the caret it had, with its line shown again")
	assert(#visibleSuggestions(start) == 3, "the list is still open")
	-- Focus lost without pressing the list closes it
	box:ReleaseFocus()
	settle(0.5)
	assert(#visibleSuggestions(start) == 0, "closed after the focus is lost")
end

-- The list scrolls with the mouse wheel and a finger, and the keys keep the selection in view
do
	local many = {}
	for index = 1, 30 do
		table.insert(many, { Label = `Item{index}`, Kind = "Field" })
	end
	local scope = Scope.new()
	local start = #made
	local accepted = nil
	local popup = modules[Extension.Components.CompletionPopup](scope, overlay, function(item)
		accepted = item
	end)
	popup.Show(many, Vector2.new(100, 100), Vector2.new(100, 80))
	local rows = suggestionRows(start)
	assert(visibleSuggestions(start)[1] == "Item1", "starts at the top")
	local thumb = find(function(object)
		return object.ClassName == "Frame" and object.Size and object.Size.X.Offset == 3
	end, start)
	assert(thumb and thumb.Visible, "shows that there are more")
	local thumbTop = thumb.Position.Y.Offset

	rows[1].InputChanged:Fire({ UserInputType = "UserInputType.MouseWheel", Position = Vector3.new(0, 0, -1) })
	assert(visibleSuggestions(start)[1] == "Item4", `the wheel scrolls down ({visibleSuggestions(start)[1]})`)
	assert(thumb.Position.Y.Offset > thumbTop, "the scroll bar follows")
	assert(popup.Selected().Label == "Item1", "without moving the selection")
	rows[1].InputChanged:Fire({ UserInputType = "UserInputType.MouseWheel", Position = Vector3.new(0, 0, 10) })
	assert(visibleSuggestions(start)[1] == "Item1", "and stops at the top")
	for _ = 1, 20 do
		rows[1].InputChanged:Fire({ UserInputType = "UserInputType.MouseWheel", Position = Vector3.new(0, 0, -1) })
	end
	assert(visibleSuggestions(start)[1] == "Item23", "and at the bottom")
	assert(#visibleSuggestions(start) == 8, "eight rows")

	-- Clicking picks the row under the pointer
	rows[2].Activated:Fire()
	assert(accepted and accepted.Label == "Item24", "the clicked row")

	-- Moving the selection scrolls back to it
	popup.Move(1)
	assert(popup.Selected().Label == "Item2" and visibleSuggestions(start)[1] == "Item2", "keys show the selection")

	-- A finger dragged up scrolls down, and doesn't pick a row when it's lifted
	accepted = nil
	local touch = { UserInputType = "UserInputType.Touch", Position = Vector3.new(0, 0, 0) }
	rows[3].InputBegan:Fire(touch)
	assert(popup.IsPressed(), "pressed")
	drags[#drags].Move(nil, Vector2.new(0, -22 * 5))
	assert(visibleSuggestions(start)[1] == "Item7", `dragging scrolls ({visibleSuggestions(start)[1]})`)
	rows[3].Activated:Fire()
	drags[#drags].End()
	assert(accepted == nil, "a drag doesn't pick a row")
	assert(not popup.IsPressed(), "released")
	scope:Destroy()
end

-- Undo and redo
for _, deferred in { true, false } do
	local box, text = editor("")
	moveCaret(box, 1)
	for _, character in { "l", "o", "c", "a", "l", " ", "x" } do
		typeText(box, character, deferred)
	end
	assert(box.Text == "local x", "typed")
	keys.Ctrl = true
	press("Z")
	assert(box.Text == "local ", `undo the last word ({box.Text})`)
	press("Z")
	assert(box.Text == "local", "undo the space")
	press("Z")
	assert(box.Text == "", "undo the first word")
	assert(text:get() == "", "the state follows")
	press("Y")
	assert(box.Text == "local", "redo")
	keys.Shift = true
	press("Z")
	keys.Shift = false
	assert(box.Text == "local ", "Ctrl+Shift+Z redoes too")
	keys.Ctrl = false

	-- Dex's own edits are steps too: a comment toggle, and a suggestion with the word typed before it
	box = editor("print(1)\nprint(2)")
	moveCaret(box, 3)
	keys.Ctrl = true
	press("Slash")
	keys.Ctrl = false
	assert(box.Text == "-- print(1)\nprint(2)", "commented")
	moveCaret(box, #box.Text + 1)
	typeText(box, "\n", deferred)
	for _, character in { "g", "a", "m", "e", ":", "G", "e", "t", "S" } do
		typeText(box, character, deferred)
	end
	press("Tab")
	assert(box.Text == "-- print(1)\nprint(2)\ngame:GetService()", `Tab accepts ({box.Text})`)
	keys.Ctrl = true
	press("Z")
	assert(box.Text == "-- print(1)\nprint(2)\ngame:GetS", `undo the suggestion ({box.Text})`)
	press("Z")
	press("Z")
	press("Z")
	press("Z")
	assert(box.Text == "-- print(1)\nprint(2)", `undo back to the comment ({box.Text})`)
	press("Z")
	assert(box.Text == "print(1)\nprint(2)", `undo the comment ({box.Text})`)
	keys.Ctrl = false

	-- If the key also types a letter, it doesn't stay
	box = editor("")
	moveCaret(box, 1)
	typeText(box, "a", deferred)
	typeText(box, "+", deferred)
	keys.Ctrl = true
	UserInputService.InputBegan:Fire({ UserInputType = "UserInputType.Keyboard", KeyCode = "KeyCode.Z" })
	typeText(box, "z", deferred)
	keys.Ctrl = false
	assert(box.Text == "a", `the typed letter is gone ({box.Text})`)

	-- Opening another script forgets the history
	box, text = editor("a")
	moveCaret(box, 2)
	typeText(box, "b", deferred)
	text:set("other")
	settle()
	keys.Ctrl = true
	press("Z")
	keys.Ctrl = false
	assert(box.Text == "other", "nothing to undo in another script")

	-- Even when its tabs are turned into spaces
	text:set("if x then\n\tother()\nend")
	settle()
	assert(box.Text == "if x then\n    other()\nend" and text:get() == box.Text, `tabs to spaces ({box.Text})`)
	keys.Ctrl = true
	press("Z")
	keys.Ctrl = false
	assert(box.Text == "if x then\n    other()\nend", `undo doesn't bring back the last script ({box.Text})`)
end

-- Tab and Shift+Tab with lines selected
for _, typesTab in { false, true } do
	local box = editor("a\nb\nc")
	box:Set("SelectionStart", 1)
	box:Set("CursorPosition", 4)
	if typesTab then
		-- The box replaced the selection with a tab before the key was handled
		box:Set("Text", "\t\nc")
		box:Set("CursorPosition", 2)
		box:Set("SelectionStart", -1)
		press("Tab")
		box:Changed("Text")
		settle()
	else
		press("Tab")
	end
	assert(box.Text == "    a\n    b\nc", `indents the selected lines ({box.Text})`)
	assert(box.SelectionStart == 1 and box.CursorPosition == 12, "they stay selected")
	keys.Shift = true
	press("Tab")
	keys.Shift = false
	assert(box.Text == "a\nb\nc", `Shift+Tab outdents them ({box.Text})`)
	assert(box.SelectionStart == 1 and box.CursorPosition == 4, "still selected")
end
do
	local box = editor("        x = 1")
	moveCaret(box, 11)
	keys.Shift = true
	press("Tab")
	keys.Shift = false
	assert(box.Text == "    x = 1" and box.CursorPosition == 7, "Shift+Tab outdents the caret's line")
	press("Tab")
	assert(box.Text == "    x     = 1" and box.CursorPosition == 11, "Tab without a selection inserts spaces")
end

-- The current line can be seen in every mode
do
	local start = #made
	editor("x")
	local currentLine = find(function(object)
		return object.ClassName == "Frame" and object.BackgroundTransparency == 0.5
	end, start)
	assert(currentLine.BackgroundColor3 == colors.Hover:get(), "hover color in Dark")
	Theme.Mode:set("Light")
	assert(currentLine.BackgroundColor3 == colors.Press:get(), "press color in Light")
	assert(currentLine.BackgroundTransparency < 0.5, "stronger in Light")
	Theme.Mode:set("Dark")
	assert(currentLine.BackgroundTransparency == 0.5, "back in Dark")
end

-- The box's own text is hidden, so the caret and the selection are drawn for it
do
	local start = #made
	local box = editor("ab\ncdef")
	moveCaret(box, 5) -- Before the d
	local caret = find(function(object)
		return object.ClassName == "Frame" and object.Size == UDim2.fromOffset(2, 16)
	end, start)
	-- 6 pixels of padding, 8 by 16 pixels a character, and the caret is 2 wide around its place
	assert(caret and caret.Visible and caret.Position == UDim2.fromOffset(13, 22), "the caret is drawn before the d")

	box.SelectionStart = 2
	settle()
	local function selected()
		return all(function(object)
			return object.ClassName == "Frame" and object.BackgroundColor3 == colors.Selected:get() and object.Visible
		end, start)
	end
	local rects = selected()
	table.sort(rects, function(a, b)
		return a.Position.Y.Offset < b.Position.Y.Offset
	end)
	assert(#rects == 2, `one rectangle a line ({#rects})`)
	assert(
		rects[1].Position == UDim2.fromOffset(14, 6) and rects[1].Size == UDim2.fromOffset(16, 16),
		"the b and the line break after it are selected"
	)
	assert(
		rects[2].Position == UDim2.fromOffset(6, 22) and rects[2].Size == UDim2.fromOffset(8, 16),
		"and the c on the next line"
	)

	box.SelectionStart = -1
	settle()
	assert(#selected() == 0, "the selection goes away")
	box:ReleaseFocus()
	settle()
	assert(not caret.Visible, "and the caret goes away without focus")
end

-- The command bar's field
local function field(options)
	local start = #made
	local text = State.value("")
	options.Text = text
	options.Overlay = overlay
	options.Complete = complete
	options.OnSubmit = options.OnSubmit or function() end
	local scope = Scope.new()
	local _, box = CodeField(scope, options)
	box:CaptureFocus()
	return box, text, start
end
do
	local submitted = false
	local box, text, start = field({
		OnSubmit = function()
			submitted = true
		end,
	})
	typeText(box, "game:Get", true)
	typeText(box, "S", true)
	assert(#visibleSuggestions(start) == 1, "suggests")

	-- Enter takes the focus, which removes the caret before FocusLost
	box:Set("Focused", false)
	box.CursorPosition = -1
	box.FocusLost:Fire(true)
	settle()
	assert(not submitted, "Enter with a suggestion doesn't run the code")
	assert(text:get() == "game:GetService", `it accepts the suggestion ({text:get()})`)

	-- A suggestion that is the word already typed doesn't take Enter, which runs the code
	typeText(box, ":GetServic", true)
	typeText(box, "e", true)
	box:Set("Focused", false)
	box.CursorPosition = -1
	box.FocusLost:Fire(true)
	settle()
	assert(submitted, "Enter after a word typed in full runs the code")
	assert(text:get() == "game:GetService:GetService", `the text stays as typed ({text:get()})`)
	submitted = false
	box:CaptureFocus()

	-- Enter that types a line break before the field sees the key picks the suggestion, with no space
	typeText(box, ":GetChil", true)
	typeText(box, "d", true)
	typeText(box, "\n", true)
	box:Set("Focused", false)
	box.FocusLost:Fire(true)
	settle()
	assert(text:get() == "game:GetService:GetService:GetChildren", `Enter's line break picks it ({text:get()})`)
	assert(not submitted, "and doesn't run the code")
	box:CaptureFocus()

	-- Clicking a suggestion
	typeText(box, ":Get", true)
	typeText(box, "A", true)
	local row = suggestionRows(start)[1]
	row.InputBegan:Fire({ UserInputType = "UserInputType.MouseButton1", Position = Vector3.new(0, 0, 0) })
	box:ReleaseFocus()
	settle()
	row.Activated:Fire()
	drags[#drags].End()
	settle()
	assert(text:get() == "game:GetService:GetService:GetChildren:GetAttribute", `the click inserts it ({text:get()})`)
end
do
	-- Pasted lines go somewhere else instead of being joined
	local pasted = nil
	local box, text = field({
		OnMultiline = function(code)
			pasted = code
		end,
	})
	typeText(box, "x = 1", true)
	typeText(box, "\n-- teleport\r\nplayer:Kick()", true)
	assert(pasted == "x = 1\n-- teleport\nplayer:Kick()", `the pasted code is handed over ({pasted})`)
	assert(box.Text == "x = 1" and text:get() == "x = 1", "the field keeps what it had")

	-- A line break at the end of a pasted line is only joined
	pasted = nil
	typeText(box, " + 2\n", true)
	assert(pasted == nil and text:get() == "x = 1 + 2 ", `one line stays ({text:get()})`)

	-- Without somewhere to go, they're joined
	box, text = field({})
	typeText(box, "a\nb", true)
	assert(text:get() == "a b", "joined")
end

-- The command bar
local function commandBar(views)
	local start = #made
	local scope = Scope.new()
	local content = instance("Frame")
	local footer = State.value(0)
	local view = State.value("Client")
	local opened = {}
	local executor = {
		Confirmed = true,
		Ran = {},
		_history = {},
		_position = 0,
		Run = function(self, source, where, label)
			table.insert(self.Ran, { Source = source, Where = where, Label = label })
			if self.Fails then
				return false, self.Fails
			end
			return if self.Old then nil else true
		end,
		StopBrowsing = function(self)
			self._position = 0
		end,
		-- Like Executor:Browse: nil at either end, and "" back past the newest entry
		Browse = function(self, step)
			local position = math.clamp(self._position + step, 0, #self._history)
			if position == self._position then
				return nil
			end
			self._position = position
			return self._history[#self._history - position + 1] or ""
		end,
	}
	local scripts = {
		List = State.value({}),
		Loaded = State.value(false),
		Load = function(self)
			return self.OnLoad(self)
		end,
	}
	local context = {
		Executor = executor,
		CodeAssist = {
			Lint = function()
				return {}
			end,
			CheckSyntax = function()
				return nil
			end,
			Complete = function()
				return nil
			end,
		},
		Scripts = scripts,
		Overlay = overlay,
		Views = views,
	}
	local buttons = {}
	local console = {
		View = view,
		Content = content,
		Footer = footer,
		AddButton = function(name, _, onActivated)
			local button = instance("TextButton")
			button.Text = name
			buttons[name] = { Button = button, Activate = onActivated }
			return button
		end,
	}
	CommandBar(scope, console, context, function(source)
		table.insert(opened, source or false)
	end)
	local box = boxAfter(start)
	local problem = find(function(object)
		return object.ClassName == "TextLabel" and object.Font == "Font.Code" and object.Parent == content
	end, start)
	local badge = find(function(object)
		return object.ClassName == "TextLabel" and object.Font == "FontBold"
	end, start)
	box:CaptureFocus()
	return {
		Box = box,
		View = view,
		Executor = executor,
		Scripts = scripts,
		Problem = problem,
		Badge = badge,
		Buttons = buttons,
		Opened = opened,
		Scope = scope,
	}
end
local function submit(bar)
	bar.Box:Set("Focused", false)
	bar.Box.CursorPosition = -1
	bar.Box.FocusLost:Fire(true)
	settle()
end

-- It says where code runs
do
	local bar = commandBar({ "Client", "Server" })
	assert(string.find(bar.Box.PlaceholderText, "client"), bar.Box.PlaceholderText)
	assert(bar.Badge.Visible and bar.Badge.Text == "Client", "the badge says client")
	bar.View:set("Server")
	assert(string.find(bar.Box.PlaceholderText, "server"), "the placeholder follows the view")
	assert(bar.Badge.Text == "Server" and bar.Badge.TextColor3 == colors.Warning:get(), "the badge stands out")
	local portable = commandBar({ "Client" })
	assert(not portable.Badge.Visible, "no badge when code can only run in one place")
end

-- A run that fails says why, and keeps the code
do
	local bar = commandBar({ "Client", "Server" })
	bar.View:set("Server")
	bar.Executor.Fails = "Line 1: Expected ')'"
	typeText(bar.Box, 'print("hi"', true)
	submit(bar)
	assert(bar.Executor.Ran[1].Source == 'print("hi"' and bar.Executor.Ran[1].Where == "Server", "ran on the server")
	assert(bar.Box.Text == 'print("hi"', "the code is back in the bar")
	assert(bar.Problem.Visible, "the problem is shown")
	assert(bar.Problem.Text == "Running code on the server failed: Line 1: Expected ')'", bar.Problem.Text)
	bar.Box:CaptureFocus()
	typeText(bar.Box, ")", true)
	assert(not bar.Problem.Visible, "until the code changes")

	-- A run that works clears the bar
	bar.Executor.Fails = nil
	submit(bar)
	assert(bar.Box.Text == "" and not bar.Problem.Visible, "cleared")

	-- An executor that returns nothing still works
	bar.Executor.Old = true
	bar.Box:CaptureFocus()
	typeText(bar.Box, "x()", true)
	submit(bar)
	assert(bar.Box.Text == "" and not bar.Problem.Visible, "nothing to show")
end

-- The saved scripts menu says when they're loading or couldn't be loaded
do
	local bar = commandBar({ "Client" })
	bar.Scripts.OnLoad = function()
		task.wait(0.1)
		return false, "No access."
	end
	bar.Buttons.Scripts.Activate()
	assert(bar.Buttons.Scripts.Button.Text == "...", "loading")
	bar.Buttons.Scripts.Activate()
	settle(0.2)
	assert(#menus == 1, "one menu")
	assert(bar.Buttons.Scripts.Button.Text == "Scripts", "loaded")
	local texts = {}
	for _, item in menus[1].Items do
		table.insert(texts, item.Text or "")
	end
	assert(table.find(texts, "Couldn't load saved scripts: No access."), table.concat(texts, ", "))
	assert(not table.find(texts, "No saved scripts"), "doesn't say there are none")

	-- Another load is running, and Load waits for it
	bar.Scripts.OnLoad = function(scripts)
		task.wait(0.3)
		scripts.List:set({ { Name = "Fly", Source = "fly()" } })
		scripts.Loaded:set(true)
		return true
	end
	bar.Buttons.Scripts.Activate()
	settle(0.1)
	assert(#menus == 1, "waits for that load")
	settle(0.5)
	assert(#menus == 2 and menus[2].Items[1].Text == "Fly", "then shows the scripts")
	bar.Buttons.Scripts.Activate()
	assert(#menus == 3, "opens at once once loaded")
end

-- Browsing the history keeps what was being typed
do
	local bar = commandBar({ "Client" })
	bar.Executor._history = { "first()", "second()" }
	typeText(bar.Box, "draft", true)
	press("Up")
	assert(bar.Box.Text == "second()", "the newest entry")
	press("Up")
	assert(bar.Box.Text == "first()", "an older one")
	press("Down")
	press("Down")
	assert(bar.Box.Text == "draft", `back to the draft ({bar.Box.Text})`)
	press("Up")
	press("Down")
	assert(bar.Box.Text == "draft", "again")
	-- Editing a browsed entry makes it the draft
	press("Up")
	typeText(bar.Box, "!", true)
	press("Up")
	press("Down")
	assert(bar.Box.Text == "second()!", bar.Box.Text)
end

-- Pasting lines into the command bar opens them in the script editor
do
	local bar = commandBar({ "Client" })
	typeText(bar.Box, "-- teleport\nplayer:Kick()", true)
	assert(bar.Opened[1] == "-- teleport\nplayer:Kick()", "opened in the editor")
	assert(bar.Box.Text == "", "not joined in the bar")
end

-- The confirmation shows code line by line
do
	local bar = commandBar({ "Client", "Server" })
	bar.Executor.Confirmed = false
	bar.View:set("Server")
	local source = "for _, p in game.Players:GetPlayers() do\n    -- don't kick:\n    p:Kick()\nend"
	local Confirm = modules[Extension.Confirm]
	local confirmed = false
	Confirm(bar.Scope, { Executor = bar.Executor, Overlay = overlay }, source, "Server", function()
		confirmed = true
	end)
	local dialog = dialogs[#dialogs]
	assert(dialog.Code == source, dialog.Code)
	assert(string.find(dialog.Message, "4 lines"), dialog.Message)
	assert(dialog.Title == "Run code on the server?", dialog.Title)
	dialog.OnSubmit()
	assert(confirmed and bar.Executor.Confirmed, "runs once confirmed")
end

print("Code editor and command bar checks passed")
