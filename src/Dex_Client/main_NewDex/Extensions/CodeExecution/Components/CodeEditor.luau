-- Tabs are stored as 4 spaces so the label and text box line up

local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeText = require(script.Parent.CodeText)
local Colors = require(script.Parent.Parent.Colors)
local CompletionPopup = require(script.Parent.CompletionPopup)
local Corner = require(Dex.Components.Corner)
local Caret = require(Dex.Components.Caret)
local Highlighter = require(Dex.Core.Highlighter)
local Input = require(Dex.Core.Input)
local New = require(Dex.Core.New)
local State = require(Dex.Core.State)
local Theme = require(Dex.Theme)

local FONT = Enum.Font.Code
local INDENT = CodeText.INDENT
local PADDING = 6
local GUTTER = 46
local MAX_HIGHLIGHTED = 20000 -- Rich text gets too long for a label after this: longer code is colored in parts
local SHOWN_MARGIN = 30 -- Lines colored above and below the ones in view, in long code, so a scroll needn't wait
local SHOWN_LIMIT = 15000 -- Roblox draws about 16384 characters of a text at most, so a colored part is kept under
local READ_BEHIND = 200 -- Lines read above those, so a string or comment that started there is colored right
local MAX_UNDERLINES = 200
-- Holding Backspace erases faster: by how long it's been held, each repeat erases this many characters,
-- then whole words
local HELD_ERASE = { { After = 0.8, Count = 2 }, { After = 1.4, Count = 4 } }
local HELD_WORDS = 2

local locate = CodeText.locate
local Lexer = require(script.Parent.Parent.Luau.Lexer)

-- Used when the options give no Settings, such as Dex's ScriptEditor settings
local DEFAULT_SETTINGS = {
	SuggestWhileTyping = true,
	InlineSuggestions = true,
	AutoEnd = true,
	AutoCloseBrackets = true,
	AutoCloseQuotes = true,
	IndentGuides = true,
}
local GUIDE_TRANSPARENCY = 0.82

local function countLines(text: string): number
	local _, count = string.gsub(text, "\n", "")
	return count + 1
end

--[[
	options: Text (State), Diagnostics, Complete(text, cursor, explicit), Overlay, TextSize, OnCaret(line, column),
		OnSave, OnRun, OnAccept(item)?, Settings?, Props
	Settings is a table read as it's needed (see DEFAULT_SETTINGS), so changes to it apply at once.
	The selected suggestion shows faded after the caret, and Tab or Enter fills it in. Brackets and quotes
	close themselves, and Enter after a line that opens a block adds its end.
	Keys: Tab and Shift+Tab indent and outdent the selected lines, Ctrl+/ comments them, Ctrl+Z undoes and
	Ctrl+Y or Ctrl+Shift+Z redoes, Ctrl+Space suggests, Ctrl+S saves, and Ctrl+Enter or F5 runs.
	Returns { Container, Box, GoTo(line, column) }
]]
return function(scope, options)
	local text = options.Text
	local diagnostics = options.Diagnostics or State.value({})
	local textSize = options.TextSize or State.value(Theme.Text.Body)
	local settings = options.Settings or DEFAULT_SETTINGS
	--- Whether a setting is on. One that's missing counts as on.
	local function on(name: string): boolean
		return settings[name] ~= false
	end

	local container = New(scope, "Frame", {
		Name = "CodeEditor",
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		ClipsDescendants = true,
	})
	for property, value in options.Props or {} do
		(container :: any)[property] = value
	end
	Corner(scope, container, "Medium", "BorderSubtle")

	local gutter = New(scope, "Frame", {
		Name = "Gutter",
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		ClipsDescendants = true,
		Size = UDim2.new(0, GUTTER, 1, 0),
		Parent = container,
	})
	local gutterContent = New(scope, "Frame", { Name = "GutterContent", Size = UDim2.new(1, 0, 0, 0), Parent = gutter })
	local numbers = New(scope, "TextLabel", {
		Name = "LineNumbers",
		Font = FONT,
		Position = UDim2.fromOffset(0, PADDING),
		Size = UDim2.new(1, -8, 1, 0),
		TextColor3 = Theme.color("TextDisabled"),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = gutterContent,
	})
	local markers = New(scope, "Frame", { Name = "LineMarkers", Size = UDim2.fromScale(1, 1), Parent = gutterContent })

	local scroller = New(scope, "ScrollingFrame", {
		Name = "Scroller",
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
	local content = New(scope, "Frame", { Name = "Content", Parent = scroller })
	-- Light's hover color is too close to the field to see, so the line uses the press color there
	local currentLine = New(scope, "Frame", {
		Name = "CurrentLine",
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
	local guideLayer = New(scope, "Frame", { Name = "GuideLayer", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = content })
	local selectionLayer = New(scope, "Frame", { Name = "SelectionLayer", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = content })
	local underlines = New(scope, "Frame", { Name = "Underlines", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = content })
	local highlighted = New(scope, "TextLabel", {
		Name = "Highlighted",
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
		Name = "Input",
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
	local caretLayer = New(scope, "Frame", { Name = "CaretLayer", Size = UDim2.fromScale(1, 1), ZIndex = 5, Parent = content })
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

	--- One rectangle per selected line that can be seen, from byte from up to byte to
	local function selectionRects(from: number, to: number)
		local canvas, window = scroller.CanvasPosition.Y, scroller.AbsoluteWindowSize.Y
		return Caret.monospaceRects(box.Text, from, to, {
			CharWidth = charWidth,
			LineHeight = lineHeight,
			Origin = Vector2.new(PADDING, PADDING),
			Top = canvas - lineHeight,
			Bottom = canvas + window + lineHeight,
		})
	end
	local caret = Caret.new(scope, {
		Box = box,
		Below = selectionLayer,
		Above = caretLayer,
		CaretAt = function(position: number)
			return pixelOf(box.Text, position)
		end,
		Rects = selectionRects,
		LineHeight = function()
			return lineHeight
		end,
	})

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
				Name = "Underline",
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
					Name = "LineMarker",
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

	local drawGuides -- Below, once paint's helpers are defined
	local paint -- Below
	local shownFrom, shownTo = nil, nil -- The lines of long code that are colored now, or nil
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
		-- Long code is colored again when the lines in view go past those colored
		if shownFrom then
			local canvas, window = scroller.CanvasPosition.Y, scroller.AbsoluteWindowSize.Y
			local first = math.floor((canvas - PADDING) / lineHeight) + 1
			local last = math.ceil((canvas + window - PADDING) / lineHeight)
			if first < shownFrom or last > shownTo then
				paint()
			end
		end
		drawGuides()
		-- Only the lines that can be seen are selected
		if box.SelectionStart > 0 then
			caret.Draw()
		end
	end)
	scope:Connect(scroller:GetPropertyChangedSignal("AbsoluteWindowSize"), layout)

	-- The selected suggestion's rest, shown faded after the caret: { At, Text }
	local ghost = nil

	--[[
		Indent guides: a faint line at each level of indentation, through the lines that are indented
		past it. Blank lines take the indentation of the next line that isn't blank. Only lines in view
		are drawn, a line for each run of lines.
	]]
	local guides = {}
	drawGuides = function()
		local shown = 0
		local source = box.Text
		if on("IndentGuides") then
			local canvas, window = scroller.CanvasPosition.Y, scroller.AbsoluteWindowSize.Y
			local first = math.max(1, math.floor((canvas - PADDING) / lineHeight))
			local last = math.ceil((canvas + window - PADDING) / lineHeight) + 1
			local levels = {}
			local lineNumber = 0
			for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
				lineNumber += 1
				if lineNumber > last + 200 then
					break
				end
				levels[lineNumber] = if string.find(line, "%S")
					then math.floor(#(string.match(line, "^ *") or "") / #INDENT)
					else false
			end
			-- Blank lines: the next line with text, so a block's guide runs through its blank lines
			local following = 0
			for index = #levels, 1, -1 do
				if levels[index] == false then
					levels[index] = following
				else
					following = levels[index]
				end
			end
			local stride = #INDENT * charWidth
			local open = {} -- level -> first line of its run
			local function finish(level, from, to)
				shown += 1
				local frame = guides[shown]
				if not frame then
					frame = New(scope, "Frame", {
						Name = "IndentGuide",
						BackgroundColor3 = Theme.color("TextMuted"),
						BackgroundTransparency = GUIDE_TRANSPARENCY,
						BorderSizePixel = 0,
						Parent = guideLayer,
					})
					guides[shown] = frame
				end
				frame.Position = UDim2.fromOffset(PADDING + (level - 1) * stride, PADDING + (from - 1) * lineHeight)
				frame.Size = UDim2.fromOffset(1, (to - from + 1) * lineHeight)
				frame.Visible = true
			end
			for index = first, math.min(last, #levels) + 1 do
				local level = if index <= math.min(last, #levels) then levels[index] else 0
				for depth, start in open do
					if depth > level then
						finish(depth, start, index - 1)
						open[depth] = nil
					end
				end
				for depth = 1, level do
					open[depth] = open[depth] or index
				end
			end
		end
		for index = shown + 1, #guides do
			guides[index].Visible = false
		end
	end

	-- Where each line starts in long code, worked out again when the code changes
	local startsOf, starts = nil, {}
	local function lineStarts(source: string)
		if startsOf ~= source then
			startsOf = source
			starts = { 1 }
			local index = string.find(source, "\n", 1, true)
			while index do
				table.insert(starts, index + 1)
				index = string.find(source, "\n", index + 1, true)
			end
		end
		return starts
	end
	function paint()
		local source = box.Text
		local colors = {}
		for _, kind in Colors.Code do
			colors[kind] = Theme.color(`Code{kind}`):get():ToHex()
		end
		local shownGhost = if ghost
			then { At = ghost.At, Text = ghost.Text, Color = Theme.color("TextMuted"):get():ToHex() }
			else nil
		if #source <= MAX_HIGHLIGHTED then
			shownFrom, shownTo = nil, nil
			highlighted.Position = UDim2.fromOffset(PADDING, PADDING)
			highlighted.Size = UDim2.new(1, -PADDING * 2, 1, -PADDING * 2)
			highlighted.Text = Highlighter.format(source, colors, shownGhost)
		else
			-- Long code: only the lines in view and around them are colored, in a label placed over them. The
			-- lines above are read too, so a string or comment that started there is colored right.
			local lines = lineStarts(source)
			local canvas, window = scroller.CanvasPosition.Y, scroller.AbsoluteWindowSize.Y
			local first = math.max(1, math.floor((canvas - PADDING) / lineHeight) + 1 - SHOWN_MARGIN)
			local last = math.min(#lines, math.ceil((canvas + window - PADDING) / lineHeight) + SHOWN_MARGIN)
			-- Within what Roblox draws, even with very long lines: from the lines in view out
			local top = math.max(1, math.floor((canvas - PADDING) / lineHeight) + 1)
			-- Scrolled past the end, as when the code just got shorter: the last lines
			top = math.min(top, #lines)
			first = math.min(first, top)
			last = math.max(last, top)
			local function length(from, to)
				return (if lines[to + 1] then lines[to + 1] - 1 else #source + 1) - lines[from]
			end
			while last > top and length(first, last) > SHOWN_LIMIT do
				if first < top then
					first += 1
				else
					last -= 1
				end
			end
			local readFrom = math.max(1, first - READ_BEHIND)
			local sliceStart = lines[readFrom]
			local sliceEnd = if lines[last + 1] then lines[last + 1] - 2 else #source
			local slice = string.sub(source, sliceStart, sliceEnd)
			local sliceGhost = if shownGhost
				then { At = shownGhost.At - sliceStart + 1, Text = shownGhost.Text, Color = shownGhost.Color }
				else nil
			if sliceGhost and (sliceGhost.At < 1 or sliceGhost.At > #slice + 1) then
				sliceGhost = nil
			end
			shownFrom, shownTo = first, last
			highlighted.Position = UDim2.fromOffset(PADDING, PADDING + (first - 1) * lineHeight)
			highlighted.Size = UDim2.new(1, -PADDING * 2, 0, (last - first + 1) * lineHeight)
			highlighted.Text = Highlighter.format(slice, colors, sliceGhost, lines[first] - sliceStart + 1)
		end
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
		drawGuides()
		caret.Draw()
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

	-- Shows the rest of the selected suggestion after the caret, if it starts with what's typed
	local function updateGhost()
		local before = ghost
		ghost = nil
		local item = suggestions and popup.Selected()
		local cursor = box.CursorPosition
		if item and on("InlineSuggestions") and cursor > 0 and box:IsFocused() then
			local from = item.From or suggestions.From
			local insert = item.Insert or item.Label
			local typed = string.sub(box.Text, from, cursor - 1)
			if from <= cursor and string.sub(insert, 1, #typed) == typed and #insert > #typed then
				ghost = { At = cursor, Text = string.sub(insert, #typed + 1) }
			end
		end
		if before or ghost then
			paint()
		end
	end

	local function closePopup()
		suggestions = nil
		popup.Hide()
		if ghost then
			ghost = nil
			paint()
		end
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
		updateGhost()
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
		-- Functions get their brackets, with the caret between them, unless they're already there
		local callable = item.Kind == "Function" or item.Kind == "Method"
		local brackets = callable
			and on("AutoCloseBrackets")
			and not item.Insert
			and string.sub(box.Text, cursor, cursor) ~= "("
		if brackets then
			replace(from, cursor, insert .. "()")
			box.CursorPosition = from + #insert + 1
			insert ..= "("
		else
			replace(from, cursor, insert)
		end
		if options.OnAccept then
			options.OnAccept(item)
		end
		if not box:IsFocused() then
			refocus(from + #insert)
		end
	end

	local previousText = ""
	-- The caret while the box showed previousText, which is where it was before an edit
	local caretBefore = 0
	local backspaceSince = nil -- When Backspace went down, while it's held
	-- From an undo or redo until the check after it, so a change that the key makes isn't recorded
	local applyingHistory = false
	-- Whether Ctrl+Z or Ctrl+Y (⌘ on a Mac) is held: the text box may undo on its own then, with its own history
	local function historyKeyDown(): boolean
		return Input.isCtrlDown()
			and (UserInputService:IsKeyDown(Enum.KeyCode.Z) or UserInputService:IsKeyDown(Enum.KeyCode.Y))
	end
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
			-- Line breaks as \r\n or \r, as Enter types on some keyboards, become \n, so Enter still works
			local function fix(value: string): string
				value = string.gsub(string.gsub(value, "\r\n", "\n"), "\r", "\n")
				return (string.gsub(value, "\t", INDENT))
			end
			local fixedBefore = fix(before)
			local fixed = fix(source)
			box.Text = fixed
			if cursor > 0 then
				box.CursorPosition = #fixedBefore + 1
			end
			return -- This runs again
		end
		if not applyingHistory and source ~= previousText and historyKeyDown() then
			-- The text box undid or redid something itself, before Dex saw the key. Its history doesn't know
			-- what Dex changed, and taking this as an edit would wipe Dex's own redo steps: put the text back,
			-- and let Dex's history do it when the key arrives.
			local cursor = box.CursorPosition
			setText(previousText)
			box.CursorPosition = math.min(cursor, #previousText + 1)
			return
		end

		local old = previousText
		previousText = source
		text:set(source)
		ghost = nil -- Its place moved; suggesting puts it back
		paint()
		layout()
		drawGuides()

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
			local line = string.sub(source, lineStart, at - 1)
			local base = string.match(line, "^ *") or ""
			local indentation = CodeText.indentAfter(line)
			-- What was after the caret, now on the new line
			local rest = string.match(source, "^ *([^\n]*)", at + 1) or ""
			local spaces = #(string.match(source, "^ *", at + 1) or "")
			local opener = string.match(line, "([%(%[{])%s*$")
			local closer = nil
			if on("AutoEnd") and #indentation > #base and string.find(rest, "^[%)%]},;%s]*$") then
				closer = CodeText.blockCloser(source, at, Lexer.tokenize(source))
			end
			-- Enter in a for, while or if line that's missing its do or then, such as before the last
			-- bracket of for i, v in pairs(x:GetChildren()): the rest of the line stays up there, the
			-- word goes after it, and the caret goes in the block
			local header = if on("AutoEnd") and string.find(rest, "^[%)%]}]*%s*$")
				then CodeText.missingHeaderWord(line .. rest)
				else nil
			if header then
				local finished = (string.gsub(line .. rest, "%s+$", "")) .. " " .. header
				local body = base .. INDENT
				local before = string.sub(source, 1, lineStart - 1)
				local after = string.sub(source, at + 1 + spaces + #rest)
				local closing = ""
				if header == "do" or not string.find(line, "^%s*elseif") then
					local candidate = before .. finished .. "\n" .. body .. after
					if CodeText.blockDepth(Lexer.tokenize(candidate)) > 0 then
						closing = "\n" .. base .. "end"
					end
				end
				setText(before .. finished .. "\n" .. body .. closing .. after)
				box.CursorPosition = #before + #finished + 1 + #body + 1
				closePopup()
				return
			elseif opener and string.sub(rest, 1, 1) == CodeText.PAIRS[opener] then
				-- Between brackets: the caret's line is indented, and the closer goes on the line after it
				replace(at + 1, at + 1 + spaces, indentation .. "\n" .. base)
				box.CursorPosition = at + 1 + #indentation
			elseif closer then
				replace(at + 1, at + 1 + spaces, indentation .. "\n" .. base .. closer)
				box.CursorPosition = at + 1 + #indentation
			elseif indentation ~= "" then
				replace(at + 1, at + 1, indentation)
			end
			closePopup()
			return
		end

		-- Brackets and quotes: typing a closer that's already next steps over it, and erasing an opener
		-- erases the closer that came with it
		-- Next to the same character, the comparison can't tell which one was typed, but the caret can
		local typedAt = at
		if #inserted == 1 and caretBefore > 0 and string.sub(source, caretBefore, caretBefore) == inserted then
			typedAt = caretBefore
		end
		local next = string.sub(source, typedAt + 1, typedAt + 1)
		local isQuote = inserted == '"' or inserted == "'" or inserted == "`"
		local closesBrackets, closesQuotes = on("AutoCloseBrackets"), on("AutoCloseQuotes")
		if not applyingHistory and removed == "" and #inserted == 1 then
			local wanted = if isQuote then closesQuotes else closesBrackets
			if wanted and next == inserted and (isQuote or string.find(inserted, "[%)%]}]")) then
				setText(old)
				box.CursorPosition = typedAt + 1
				closePopup()
				return
			end
			local closer = CodeText.PAIRS[inserted]
			if closer and wanted and CodeText.shouldClose(old, typedAt, inserted) then
				history:Record(old, typedAt)
				setText(string.sub(source, 1, typedAt) .. closer .. string.sub(source, typedAt + 1))
				box.CursorPosition = typedAt + 1
				if inserted == "(" or inserted == "{" then
					closePopup()
				else
					suggest(false) -- Strings and indexes can have suggestions
				end
				return
			end
		elseif not applyingHistory and inserted == "" and #removed == 1 then
			-- Backspace in the indentation at the start of a line erases back to the previous indent level,
			-- as Tab added a whole one. Delete, which leaves the caret where it was, erases one space.
			local cursor = box.CursorPosition
			if removed == " " and cursor > 0 and (caretBefore <= 0 or caretBefore == cursor + 1) then
				local _, _, lineStart = CodeText.locate(source, cursor)
				local lead = string.sub(source, lineStart, cursor - 1)
				local extra = #lead % #INDENT
				if extra > 0 and string.find(lead, "^ *$") then
					history:Record(old, cursor + 1)
					setText(string.sub(source, 1, cursor - 1 - extra) .. string.sub(source, cursor))
					box.CursorPosition = cursor - extra
					closePopup()
					return
				end
			end
			-- Held Backspace: each repeat erases more, then a word at a time
			local held = if backspaceSince then os.clock() - backspaceSince else 0
			if held >= HELD_ERASE[1].After and cursor > 0 and (caretBefore <= 0 or caretBefore == cursor + 1) then
				local before = string.sub(source, 1, cursor - 1)
				local more = 0
				if held >= HELD_WORDS then
					-- The rest of the word, or of the spaces or symbols, before the caret
					local run = string.match(before, "[%w_]+$") or string.match(before, "[ \t]+$")
						or string.match(before, "[^%w_%s]+$") or ""
					more = #run
				else
					for _, step in HELD_ERASE do
						if held >= step.After then
							more = step.Count - 1
						end
					end
					-- Not past the start of the line
					local lineStart = #before - (string.find(string.reverse(before), "\n", 1, true) or #before + 1) + 2
					more = math.min(more, cursor - lineStart)
				end
				if more > 0 then
					history:Record(old, cursor + 1, { Kind = "Erase", At = cursor - more })
					setText(string.sub(source, 1, cursor - 1 - more) .. string.sub(source, cursor))
					box.CursorPosition = cursor - more
					closePopup()
					return
				end
			end
			local closer = CodeText.PAIRS[removed]
			local wanted = if CodeText.PAIRS[removed] == removed then closesQuotes else closesBrackets
			if closer and wanted and string.sub(source, at, at) == closer then
				history:Record(old, at + 1)
				setText(string.sub(source, 1, at - 1) .. string.sub(source, at + 1))
				box.CursorPosition = at
				closePopup()
				return
			end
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
		local waitsForCtrlSpace = not on("SuggestWhileTyping") and not suggestions
		if (typedWord and not waitsForCtrlSpace) or (suggestions and inserted == "" and #removed == 1) then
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

	scope:Connect(UserInputService.InputEnded, function(input)
		if input.KeyCode == Enum.KeyCode.Backspace then
			backspaceSince = nil
		end
	end)
	scope:Connect(box.FocusLost, function()
		backspaceSince = nil
	end)
	scope:Connect(UserInputService.InputBegan, function(input)
		if input.UserInputType ~= Enum.UserInputType.Keyboard or not box:IsFocused() then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.Backspace then
			backspaceSince = os.clock()
		end
		if suggestions and (key == Enum.KeyCode.Up or key == Enum.KeyCode.Down) then
			-- The box moves the caret too
			local cursor = box.CursorPosition
			navigatingTo = cursor
			popup.Move(if key == Enum.KeyCode.Up then -1 else 1)
			task.defer(function()
				box.CursorPosition = cursor
				updateGhost()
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
			elseif key == Enum.KeyCode.A then
				-- Text boxes don't all take ⌘A on a Mac, so select everything here too
				task.defer(function()
					if box:IsFocused() then
						box.CursorPosition = #box.Text + 1
						box.SelectionStart = 1
					end
				end)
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
	drawGuides()

	return {
		Container = container,
		Box = box,
		--- Replaces all the code, as one step that Ctrl+Z undoes
		Replace = function(value: string)
			local old, cursor = box.Text, box.CursorPosition
			if value == old then
				return
			end
			closePopup()
			history:Record(old, if cursor > 0 then cursor else 1)
			setText(value)
			box.CursorPosition = math.clamp(cursor, 1, #value + 1)
		end,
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
