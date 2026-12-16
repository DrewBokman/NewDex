-- Tabs are stored as 4 spaces so the label and text box line up

local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeText = require(script.Parent.CodeText)
local Colors = require(script.Parent.Parent.Colors)
local CompletionPopup = require(script.Parent.CompletionPopup)
local Corner = require(Dex.Components.Corner)
local Highlighter = require(script.Parent.Parent.Luau.Highlighter)
local Input = require(Dex.Core.Input)
local New = require(Dex.Core.New)
local State = require(Dex.Core.State)
local Theme = require(Dex.Theme)

local FONT = Enum.Font.Code
local INDENT = CodeText.INDENT
local PADDING = 6
local GUTTER = 46
local MAX_HIGHLIGHTED = 20000 -- Rich text gets too long for a label after this
local MAX_UNDERLINES = 200

local locate = CodeText.locate

local function countLines(text: string): number
	local _, count = string.gsub(text, "\n", "")
	return count + 1
end

--[[
	options: Text (State), Diagnostics, Complete(text, cursor, explicit), Overlay, TextSize, OnCaret(line, column),
		OnSave, OnRun, Props
	Keys: Tab and Shift+Tab indent and outdent the selected lines, Ctrl+/ comments them, Ctrl+Z undoes and
	Ctrl+Y or Ctrl+Shift+Z redoes, Ctrl+Space suggests, Ctrl+S saves, and Ctrl+Enter or F5 runs.
	Returns { Container, Box, GoTo(line, column) }
]]
return function(scope, options)
	local text = options.Text
	local diagnostics = options.Diagnostics or State.value({})
	local textSize = options.TextSize or State.value(Theme.Text.Body)

	local container = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		ClipsDescendants = true,
	})
	for property, value in options.Props or {} do
		(container :: any)[property] = value
	end
	Corner(scope, container, "Medium", "BorderSubtle")

	local gutter = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		ClipsDescendants = true,
		Size = UDim2.new(0, GUTTER, 1, 0),
		Parent = container,
	})
	local gutterContent = New(scope, "Frame", { Size = UDim2.new(1, 0, 0, 0), Parent = gutter })
	local numbers = New(scope, "TextLabel", {
		Font = FONT,
		Position = UDim2.fromOffset(0, PADDING),
		Size = UDim2.new(1, -8, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = gutterContent,
	})
	local markers = New(scope, "Frame", { Size = UDim2.fromScale(1, 1), Parent = gutterContent })

	local scroller = New(scope, "ScrollingFrame", {
		BottomImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
		Position = UDim2.fromOffset(GUTTER, 0),
		ScrollBarImageColor3 = Theme.color("Border"),
		ScrollBarThickness = 8,
		ScrollingDirection = Enum.ScrollingDirection.XY,
		Size = UDim2.new(1, -GUTTER, 1, 0),
		TopImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
		VerticalScrollBarInset = Enum.ScrollBarInset.Always,
		HorizontalScrollBarInset = Enum.ScrollBarInset.Always,
		Parent = container,
	})
	local content = New(scope, "Frame", { Parent = scroller })
	-- Light's hover color is too close to the field to see, so the line uses the press color there
	local currentLine = New(scope, "Frame", {
		BackgroundColor3 = State.computed(
			scope,
			{ Theme.Mode, Theme.color("Hover"), Theme.color("Press") },
			function(mode, hover, press)
				return if mode == "Light" then press else hover
			end
		),
		BackgroundTransparency = State.computed(scope, { Theme.Mode }, function(mode)
			return if mode == "Light" then 0.3 else 0.5
		end),
		Size = UDim2.new(1, 0, 0, 0),
		Visible = false,
		Parent = content,
	})
	local underlines = New(scope, "Frame", { Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = content })
	local highlighted = New(scope, "TextLabel", {
		Font = FONT,
		Position = UDim2.fromOffset(PADDING, PADDING),
		RichText = true,
		Size = UDim2.new(1, -PADDING * 2, 1, -PADDING * 2),
		TextColor3 = Theme.color("Text"),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 3,
		Parent = content,
	})
	local box = New(scope, "TextBox", {
		Font = FONT,
		MultiLine = true,
		Position = UDim2.fromOffset(PADDING, PADDING),
		Size = UDim2.new(1, -PADDING * 2, 1, -PADDING * 2),
		TextColor3 = Theme.color("Text"),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 4,
		Parent = content,
	})
	scope:Add(textSize:observe(function(size)
		numbers.TextSize = size
		highlighted.TextSize = size
		box.TextSize = size
	end))

	-- Monospaced, so these are constant
	local charWidth, lineHeight = 8, 16
	local function measure()
		local size = textSize:get()
		local huge = Vector2.new(1e6, 1e6)
		charWidth = TextService:GetTextSize(string.rep("M", 40), size, FONT, huge).X / 40
		lineHeight = TextService:GetTextSize("M\nM", size, FONT, huge).Y - TextService:GetTextSize("M", size, FONT, huge).Y
	end
	measure()

	local function pixelOf(source: string, position: number): Vector2
		local line, _, lineStart = locate(source, position)
		local prefix = string.sub(source, lineStart, position - 1)
		local width = (utf8.len(prefix) or #prefix) * charWidth
		return Vector2.new(PADDING + width, PADDING + (line - 1) * lineHeight)
	end

	local markScope = scope:Child()
	local function drawDiagnostics()
		markScope:Clear()
		local source = box.Text
		local marked = {}
		for index, diagnostic in diagnostics:get() do
			if index > MAX_UNDERLINES then
				break
			end
			local start = math.clamp(diagnostic.Start, 1, #source + 1)
			local line, _, lineStart = locate(source, start)
			local lineEnd = string.find(source, "\n", lineStart, true) or (#source + 1)
			local finish = math.clamp(diagnostic.Finish, start, math.max(start, lineEnd - 1))
			local from = pixelOf(source, start)
			local underlined = string.sub(source, start, finish)
			local width = math.max(charWidth, (utf8.len(underlined) or #underlined) * charWidth)
			local color = Theme.color(Colors.Severity[diagnostic.Severity] or "Info")
			New(markScope, "Frame", {
				BackgroundColor3 = color,
				BackgroundTransparency = if diagnostic.Severity == "Info" then 0.5 else 0,
				Position = UDim2.fromOffset(from.X, from.Y + lineHeight - 2),
				Size = UDim2.fromOffset(width, 2),
				Parent = underlines,
			})
			-- Show the worst problem on the line
			local rank = if diagnostic.Severity == "Error" then 3 elseif diagnostic.Severity == "Warning" then 2 else 1
			if (marked[line] or 0) < rank then
				marked[line] = rank
				New(markScope, "Frame", {
					BackgroundColor3 = color,
					Position = UDim2.fromOffset(2, PADDING + (line - 1) * lineHeight + 2),
					Size = UDim2.fromOffset(3, lineHeight - 4),
					ZIndex = rank,
					Parent = markers,
				})
			end
		end
	end
	scope:Add(diagnostics:onChange(drawDiagnostics))

	local lineCount = 0
	local function layout()
		local source = box.Text
		local lines = countLines(source)
		if lines ~= lineCount then
			lineCount = lines
			local list = table.create(lines)
			for index = 1, lines do
				list[index] = tostring(index)
			end
			numbers.Text = table.concat(list, "\n")
		end
		local window = scroller.AbsoluteWindowSize
		local width = math.max(window.X, box.TextBounds.X + PADDING * 2 + charWidth * 2)
		local height = math.max(window.Y, lines * lineHeight + PADDING * 2 + lineHeight)
		content.Size = UDim2.fromOffset(width, height)
		scroller.CanvasSize = UDim2.fromOffset(width, height)
		gutterContent.Size = UDim2.new(1, 0, 0, height)
	end
	scope:Connect(scroller:GetPropertyChangedSignal("CanvasPosition"), function()
		gutterContent.Position = UDim2.fromOffset(0, -scroller.CanvasPosition.Y)
	end)
	scope:Connect(scroller:GetPropertyChangedSignal("AbsoluteWindowSize"), layout)

	local function paint()
		local source = box.Text
		if #source > MAX_HIGHLIGHTED then
			highlighted.Text = ""
			box.TextTransparency = 0
			return
		end
		local colors = {}
		for _, kind in Colors.Code do
			colors[kind] = Theme.color(`Code{kind}`):get():ToHex()
		end
		highlighted.Text = Highlighter.format(source, colors)
		-- The label shows the text, the box just has the caret
		box.TextTransparency = 1
	end
	scope:Add(Theme.Mode:onChange(function()
		paint()
		drawDiagnostics()
	end))
	scope:Add(textSize:onChange(function()
		measure()
		lineCount = 0
		layout()
		drawDiagnostics()
	end))

	-- Keep the caret in view
	local function followCaret()
		local position = box.CursorPosition
		if position < 1 then
			currentLine.Visible = false
			return
		end
		local source = box.Text
		local pixel = pixelOf(source, position)
		currentLine.Visible = true
		currentLine.Position = UDim2.fromOffset(0, pixel.Y)
		currentLine.Size = UDim2.new(1, 0, 0, lineHeight)

		local canvas, window = scroller.CanvasPosition, scroller.AbsoluteWindowSize
		local x, y = canvas.X, canvas.Y
		if pixel.X < x + PADDING then
			x = math.max(0, pixel.X - PADDING - charWidth * 4)
		elseif pixel.X > x + window.X - charWidth * 2 then
			x = pixel.X - window.X + charWidth * 4
		end
		if pixel.Y < y then
			y = pixel.Y - PADDING
		elseif pixel.Y + lineHeight > y + window.Y then
			y = pixel.Y + lineHeight + PADDING - window.Y
		end
		scroller.CanvasPosition = Vector2.new(math.max(0, x), math.max(0, y))

		if options.OnCaret then
			local line, column = locate(source, position)
			options.OnCaret(line, column, position)
		end
	end

	local suggestions = nil -- { Items, From } while the popup is open
	local lastCursor = 1 -- Before focus was lost
	-- Arrow keys and focusing move the caret, so this is where it's being put back
	local navigatingTo = nil

	--- Focuses the box with the caret at position. The caret might move elsewhere first, which is ignored.
	local function refocus(position: number)
		navigatingTo, lastCursor = position, position
		box:CaptureFocus()
		box.CursorPosition = position
		task.delay(0.1, function()
			-- In case it never moved
			if navigatingTo == position then
				navigatingTo = nil
			end
		end)
	end

	local accept
	local popup = CompletionPopup(scope, options.Overlay, function(item)
		accept(item)
	end, function()
		-- A press on the list that didn't pick a suggestion, such as scrolling it, gives the focus back
		if suggestions and not box:IsFocused() and not scope:IsDestroyed() then
			refocus(lastCursor)
		end
	end)

	local function closePopup()
		suggestions = nil
		popup.Hide()
	end

	local function suggest(explicit: boolean?)
		if not options.Complete or not box:IsFocused() then
			closePopup()
			return
		end
		local result = options.Complete(box.Text, box.CursorPosition, explicit)
		if not result or #result.Items == 0 then
			closePopup()
			return
		end
		suggestions = result
		local caret = pixelOf(box.Text, result.From)
		local origin = scroller.AbsolutePosition - scroller.CanvasPosition
		popup.Show(
			result.Items,
			origin + caret + Vector2.new(0, lineHeight + 2),
			origin + caret - Vector2.new(0, 2)
		)
	end

	-- Text we set ourselves. A flag doesn't work with deferred signals. Only the last text set is kept: the
	-- handler reads the text the box has when it runs, so earlier ones would never match and stay forever.
	local expected = {}
	local function setText(value: string)
		if box.Text ~= value then
			expected = { [value] = true }
			box.Text = value
		end
	end

	-- Puts the caret after the replacement
	local function replace(from: number, to: number, replacement: string)
		local source = box.Text
		setText(string.sub(source, 1, from - 1) .. replacement .. string.sub(source, to))
		box.CursorPosition = from + #replacement
	end

	-- Dex's own edits record the text before them here, and edits from the box are recorded as they're seen
	local history = CodeText.history()

	accept = function(chosen)
		local current = suggestions
		local item = chosen or popup.Selected()
		closePopup()
		if not current or not item then
			return
		end
		-- Clicking takes the focus, so there's no caret
		local cursor = if box.CursorPosition > 0 then box.CursorPosition else lastCursor
		local from, insert = item.From or current.From, item.Insert or item.Label
		history:Record(box.Text, cursor)
		replace(from, cursor, insert)
		if not box:IsFocused() then
			refocus(from + #insert)
		end
	end

	local previousText = ""
	-- The caret while the box showed previousText, which is where it was before an edit
	local caretBefore = 0
	-- From an undo or redo until the check after it, so a change that the key makes isn't recorded
	local applyingHistory = false
	-- Ignore tabs typed before this time, the key was already handled
	local swallowTabUntil = 0
	local function onTextChanged()
		local source = box.Text
		local removed, inserted, at = CodeText.difference(previousText, source)
		if string.find(source, "[\t\r]") then
			-- Tabs to spaces
			local cursor = box.CursorPosition
			local before = string.sub(source, 1, math.max(0, cursor - 1))
			if os.clock() < swallowTabUntil and string.find(before, "\t") then
				swallowTabUntil = 0
				local tab = string.find(before, "\t[^\t]*$")
				source = string.sub(source, 1, tab - 1) .. string.sub(source, tab + 1)
				before = string.sub(before, 1, tab - 1) .. string.sub(before, tab + 1)
			end
			local fixedBefore = string.gsub(string.gsub(before, "\r", ""), "\t", INDENT)
			local fixed = string.gsub(string.gsub(source, "\r", ""), "\t", INDENT)
			box.Text = fixed
			if cursor > 0 then
				box.CursorPosition = #fixedBefore + 1
			end
			return -- This runs again
		end

		local old = previousText
		previousText = source
		text:set(source)
		paint()
		layout()

		if expected[source] then
			expected[source] = nil
			return
		end
		if inserted == "\n" and removed == "" then
			-- With the caret at the end of a line, the next character is a line break too
			at = CodeText.newlineAt(source, box.CursorPosition, caretBefore, at)
			-- A suggestion that is the word already typed, as Ctrl+Space can show, would change nothing
			local item = suggestions and popup.Selected()
			local isTyped = item ~= nil
				and not item.Insert
				and not item.From
				and item.Label == string.sub(old, suggestions.From, at - 1)
			if isTyped then
				closePopup()
			end
			if suggestions then
				-- Enter picks the suggestion
				setText(old)
				box.CursorPosition = at
				accept()
				return
			elseif Input.isCtrlDown() then
				setText(old)
				box.CursorPosition = at
				return -- Ctrl+Enter runs instead
			end
			if not applyingHistory then
				history:Record(old, at)
			end
			-- Auto indent
			local _, _, lineStart = locate(source, at)
			local indentation = CodeText.indentAfter(string.sub(source, lineStart, at - 1))
			if indentation ~= "" then
				replace(at + 1, at + 1, indentation)
			end
			closePopup()
			return
		end

		if source ~= old and not applyingHistory then
			-- Typing or erasing a word is one step
			local edit = nil
			if removed == "" and string.find(inserted, "^[%w_]$") then
				edit = { Kind = "Type", At = at }
			elseif inserted == "" and #removed == 1 then
				edit = { Kind = "Erase", At = at }
			end
			history:Record(old, if caretBefore > 0 then caretBefore else at, edit)
		end

		-- Suggest while typing a word or erasing
		local typedWord = removed == "" and #inserted == 1 and string.find(inserted, "[%w_%.:\"'%[]")
		if typedWord or (suggestions and inserted == "" and #removed == 1) then
			suggest(false)
		else
			closePopup()
		end
	end
	scope:Connect(box:GetPropertyChangedSignal("Text"), onTextChanged)
	scope:Connect(box:GetPropertyChangedSignal("CursorPosition"), function()
		-- After the text handler, which might still have to see the edit that moved the caret
		task.defer(function()
			if box.CursorPosition > 0 and box.Text == previousText then
				caretBefore = box.CursorPosition
			end
		end)
		if navigatingTo then
			if box.CursorPosition == navigatingTo then
				navigatingTo = nil
				-- The caret's back, or was put after a suggestion: show its line again
				followCaret()
			end
			return -- Don't close suggestions for this
		end
		local cursor = box.CursorPosition
		if cursor > 0 then
			lastCursor = cursor
		end
		followCaret()
		-- This can run before the text handler if signals are deferred. Without focus there's no caret:
		-- pressing a suggestion takes the focus, and closing the list here would lose the click.
		if suggestions and cursor > 0 and box.Text == previousText then
			local word = string.sub(box.Text, suggestions.From, cursor - 1)
			if cursor < suggestions.From or string.find(word, "[^%w_]") then
				closePopup()
			end
		end
	end)
	scope:Connect(box.FocusLost, function()
		-- Pressing a suggestion takes the focus before the click registers, so wait while it's pressed
		task.delay(0.4, function()
			if not box:IsFocused() and not scope:IsDestroyed() and not popup.IsPressed() then
				closePopup()
			end
		end)
	end)

	local function toggleComment()
		local source = box.Text
		local cursor = box.CursorPosition
		local anchor = if box.SelectionStart > 0 then box.SelectionStart else cursor
		local start, finish = CodeText.lineRange(source, anchor, cursor)
		local block = string.sub(source, start, finish - 1)
		local commented = true
		for line in string.gmatch(block .. "\n", "([^\n]*)\n") do
			if string.find(line, "%S") and not string.find(line, "^%s*%-%-") then
				commented = false
			end
		end
		local changed = string.gsub(block .. "\n", "([^\n]*)\n", function(line)
			if not string.find(line, "%S") then
				return line .. "\n"
			elseif commented then
				return string.gsub(line, "^(%s*)%-%- ?", "%1", 1) .. "\n"
			end
			return (string.gsub(line, "^(%s*)", "%1-- ", 1)) .. "\n"
		end)
		changed = string.sub(changed, 1, -2)
		history:Record(source, cursor)
		replace(start, finish, changed)
	end

	--[[
		Indents the lines from anchor to cursor in source by a level, or with outdent, removes up to a level.
		A selection stays selected, covering whole lines. A caret stays at the same place in its line.
	]]
	local function indent(source: string, anchor: number, cursor: number, outdent: boolean)
		local start, finish = CodeText.lineRange(source, anchor, cursor)
		local changed, firstChange = CodeText.indentLines(string.sub(source, start, finish - 1), outdent)
		local result = string.sub(source, 1, start - 1) .. changed .. string.sub(source, finish)
		history:Record(source, cursor)
		closePopup()
		setText(result)
		box.SelectionStart = -1
		if anchor == cursor then
			box.CursorPosition = math.max(start, cursor + firstChange)
			return
		end
		local stop = start + #changed
		local caret, other = stop, start
		if cursor < anchor then
			caret, other = start, stop
		end
		box.CursorPosition = caret
		-- Selected after the box types its tab, if it does, so the tab doesn't replace the lines
		task.defer(function()
			if not scope:IsDestroyed() and box.Text == result then
				box.CursorPosition = caret
				box.SelectionStart = other
			end
		end)
	end

	--[[
		Undoes the last step, or redoes the last one undone. The key might also type a letter, or make the box
		change the text itself, so the text is set again after that.
	]]
	local function applyHistory(redo: boolean)
		local cursor = if box.CursorPosition > 0 then box.CursorPosition else lastCursor
		local source, caret
		if redo then
			source, caret = history:Redo(previousText, cursor)
		else
			source, caret = history:Undo(previousText, cursor)
		end
		local target, targetCaret = source or previousText, caret or cursor
		local changes = source ~= nil or box.Text ~= target
		closePopup()
		applyingHistory = true
		setText(target)
		if changes then
			box.SelectionStart = -1
			box.CursorPosition = targetCaret
		end
		task.defer(function()
			applyingHistory = false
			if not scope:IsDestroyed() and box.Text ~= target then
				setText(target)
				box.CursorPosition = targetCaret
			end
		end)
	end

	scope:Connect(UserInputService.InputBegan, function(input)
		if input.UserInputType ~= Enum.UserInputType.Keyboard or not box:IsFocused() then
			return
		end
		local key = input.KeyCode
		if suggestions and (key == Enum.KeyCode.Up or key == Enum.KeyCode.Down) then
			-- The box moves the caret too
			local cursor = box.CursorPosition
			navigatingTo = cursor
			popup.Move(if key == Enum.KeyCode.Up then -1 else 1)
			task.defer(function()
				box.CursorPosition = cursor
			end)
			task.delay(0.1, function()
				-- In case it never moved
				if navigatingTo == cursor then
					navigatingTo = nil
				end
			end)
		elseif key == Enum.KeyCode.Escape then
			closePopup()
		elseif key == Enum.KeyCode.Tab then
			-- The box might type a tab before or after this, or not at all
			swallowTabUntil = os.clock() + 0.3
			local source, cursor, anchor = box.Text, box.CursorPosition, box.SelectionStart
			if source ~= previousText then
				-- It typed it already, maybe over a selection
				local removed, inserted, at = CodeText.difference(previousText, source)
				if inserted == "\t" then
					source, cursor, anchor = previousText, at + #removed, if removed ~= "" then at else -1
					swallowTabUntil = 0
				end
			end
			local selects, outdent = anchor > 0 and anchor ~= cursor, Input.isShiftDown()
			if suggestions and not selects and not outdent then
				setText(source)
				box.CursorPosition = cursor
				accept()
			elseif selects or outdent then
				indent(source, if selects then anchor else cursor, cursor, outdent)
			else
				history:Record(source, cursor)
				setText(string.sub(source, 1, cursor - 1) .. INDENT .. string.sub(source, cursor))
				box.CursorPosition = cursor + #INDENT
			end
		elseif key == Enum.KeyCode.F5 then
			if options.OnRun then
				options.OnRun()
			end
		elseif Input.isCtrlDown() then
			if key == Enum.KeyCode.Space then
				task.defer(function()
					local cursor = box.CursorPosition
					if string.sub(box.Text, cursor - 1, cursor - 1) == " " then
						replace(cursor - 1, cursor, "")
					end
					suggest(true)
				end)
			elseif key == Enum.KeyCode.S and options.OnSave then
				options.OnSave()
			elseif (key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter) and options.OnRun then
				options.OnRun()
			elseif key == Enum.KeyCode.Slash then
				task.defer(function()
					local cursor = box.CursorPosition
					if string.sub(box.Text, cursor - 1, cursor - 1) == "/" then
						replace(cursor - 1, cursor, "")
					end
					toggleComment()
				end)
			elseif key == Enum.KeyCode.Z then
				-- Ctrl+Shift+Z redoes, like Ctrl+Y
				applyHistory(Input.isShiftDown())
			elseif key == Enum.KeyCode.Y then
				applyHistory(true)
			end
		end
	end)

	scope:Add(text:observe(function(value)
		-- Another script was opened
		if box.Text ~= value then
			closePopup()
			history:Clear()
			-- Tabs to spaces here: the text handler would record that as an edit, which undo could take back to
			-- the last script
			local fixed = string.gsub(string.gsub(value, "\r", ""), "\t", INDENT)
			expected = { [fixed] = true }
			box.Text = fixed
		end
	end))
	previousText = box.Text
	paint()
	layout()
	drawDiagnostics()

	return {
		Container = container,
		Box = box,
		--- Moves the caret to a line and column and focuses the editor.
		GoTo = function(line: number, column: number?)
			local source = box.Text
			local position = 1
			for _ = 2, line do
				local newline = string.find(source, "\n", position, true)
				if not newline then
					break
				end
				position = newline + 1
			end
			box:CaptureFocus()
			box.CursorPosition = position + (column or 1) - 1
		end,
	}
end
