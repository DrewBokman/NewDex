--!strict
--[[
	Draws the caret and the selection for a TextBox whose own text is hidden.

	The code fields show their text in a highlighted label and set the box's TextTransparency to 1.
	Roblox draws the box's caret and selection with its text, so they disappear too; this draws them
	instead.

	options:
	- Box: the TextBox
	- Below: a frame under the text, for the selection
	- Above: a frame over the text, for the caret
	- CaretAt(position): where the caret before byte position is, as a Vector2 in those frames
	- Rects(from, to): the selection from byte from up to byte to, as { { X, Y, Width } }, one per line.
	  It may leave out lines that can't be seen.
	- LineHeight(): the height of a line
	Returns { Draw }, to call when the text moves without the box changing, such as on a scroll.

	Caret.monospaceRects works out Rects for monospaced text.
]]

local RunService = game:GetService("RunService")

local Dex = script:FindFirstAncestor("main_NewDex")

local New = require(Dex.Core.New)
local Theme = require(Dex.Theme)

local BLINK = 0.53 -- Seconds the caret is shown, then hidden
local CARET_WIDTH = 2

local Caret = {}

-- What this needs from a Core.Scope
type Owner = {
	Add: <T>(self: any, object: T) -> T,
	Connect: (self: any, event: any, handler: (...any) -> ...any) -> any,
	IsDestroyed: (self: any) -> boolean,
}

-- A line of a selection, in the frames' space
export type Rect = { X: number, Y: number, Width: number }

-- See monospaceRects
export type Metrics = { CharWidth: number, LineHeight: number, Origin: Vector2, Top: number?, Bottom: number? }

-- See the top of this file
export type Options = {
	Box: TextBox,
	Below: GuiObject,
	Above: GuiObject,
	CaretAt: (position: number) -> Vector2,
	Rects: (from: number, to: number) -> { Rect },
	LineHeight: () -> number,
}

--[[
	The selection rectangles for monospaced text, from byte from up to byte to, one per line. metrics:
	CharWidth, LineHeight, and Origin, where the first character's top-left is. Lines outside Top and
	Bottom, if given, are left out.
]]
function Caret.monospaceRects(source: string, from: number, to: number, metrics: Metrics): { Rect }
	local charWidth, lineHeight, origin = metrics.CharWidth, metrics.LineHeight, metrics.Origin
	local top, bottom = metrics.Top or -math.huge, metrics.Bottom or math.huge
	local rects: { Rect } = {}
	local line, lineStart = 1, 1
	local index = string.find(source, "\n", 1, true)
	while index and index < from do
		line += 1
		lineStart = index + 1
		index = string.find(source, "\n", index + 1, true)
	end
	local position = from
	while position < to do
		local y = origin.Y + (line - 1) * lineHeight
		if y > bottom then
			break
		end
		local newline = string.find(source, "\n", position, true)
		local continues = newline ~= nil and newline < to
		local stop = if continues and newline then newline else to
		if y + lineHeight >= top then
			local before = string.sub(source, lineStart, position - 1)
			local selected = string.sub(source, position, stop - 1)
			table.insert(rects, {
				X = origin.X + (utf8.len(before) or #before) * charWidth,
				Y = y,
				-- A selected line break shows as a character's width
				Width = ((utf8.len(selected) or #selected) + (if continues then 1 else 0)) * charWidth,
			})
		end
		if not continues or not newline then
			break
		end
		position = newline + 1
		lineStart = position
		line += 1
	end
	return rects
end

function Caret.new(scope: Owner, options: Options): { Draw: () -> () }
	local box = options.Box
	local caret = New(scope, "Frame", {
		Name = "Caret",
		BackgroundColor3 = Theme.color("Text"),
		BackgroundTransparency = 0,
		Visible = false,
		ZIndex = 10,
		Parent = options.Above,
	})
	local rects: { Frame } = {}
	local lastMove = os.clock()
	local focused = false

	-- Roblox draws its own when the box's text shows, such as while it's empty
	local function ownText(): boolean
		return box.TextTransparency < 1
	end

	local function draw()
		local cursor, anchor = box.CursorPosition, box.SelectionStart
		local height = options.LineHeight()

		local shown: { Rect } = {}
		if cursor > 0 and anchor > 0 and anchor ~= cursor and not ownText() then
			shown = options.Rects(math.min(anchor, cursor), math.max(anchor, cursor))
		end
		for index, rect in shown do
			local frame = rects[index]
			if not frame then
				frame = New(scope, "Frame", {
					Name = "Selection",
					BackgroundColor3 = Theme.color("Selected"),
					BackgroundTransparency = 0,
					Parent = options.Below,
				})
				rects[index] = frame
			end
			frame.Position = UDim2.fromOffset(rect.X, rect.Y)
			frame.Size = UDim2.fromOffset(math.max(rect.Width, 1), height)
			frame.Visible = true
		end
		for index = #shown + 1, #rects do
			rects[index].Visible = false
		end

		if focused and cursor > 0 and not ownText() then
			local at = options.CaretAt(cursor)
			caret.Position = UDim2.fromOffset(at.X - CARET_WIDTH / 2, at.Y)
			caret.Size = UDim2.fromOffset(CARET_WIDTH, height)
			caret.Visible = true
		else
			caret.Visible = false
		end
		lastMove = os.clock()
	end

	-- Several of these can change for one keypress, so the drawing waits until they all have
	local queued = false
	local function queue()
		if queued then
			return
		end
		queued = true
		task.defer(function()
			queued = false
			if not scope:IsDestroyed() then
				draw()
			end
		end)
	end
	for _, property in { "CursorPosition", "SelectionStart", "Text", "TextTransparency" } do
		scope:Connect(box:GetPropertyChangedSignal(property), queue)
	end
	scope:Connect(box.Focused, function()
		focused = true
		queue()
	end)
	scope:Connect(box.FocusLost, function()
		focused = false
		queue()
	end)

	-- Blinks, but stays on while the caret moves
	scope:Connect(RunService.Heartbeat, function()
		if focused and box.CursorPosition > 0 and not ownText() then
			caret.Visible = (os.clock() - lastMove) % (BLINK * 2) < BLINK
		end
	end)

	return { Draw = draw }
end

return Caret
