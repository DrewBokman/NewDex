local UserInputService = game:GetService("UserInputService")

local Dex = script:FindFirstAncestor("main_NewDex")

local CodeField = require(script.Parent.Components.CodeField)
local Confirm = require(script.Parent.Confirm)
local Label = require(Dex.Components.Label)
local Menu = require(Dex.Components.Menu)
local State = require(Dex.Core.State)
local Theme = require(Dex.Theme)

local BAR = 40
local PROBLEM = 20
local CHECK_DELAY = 0.6 -- Seconds without typing before the server checks the code

--- context is the same one the script editor gets
return function(scope, console, context, openEditor)
	local executor, assist, view, content = context.Executor, context.CodeAssist, console.View, console.Content
	local code = State.value("")

	local function runSaved(entry)
		local where = view:get()
		Confirm(scope, context, entry.Source, where, function()
			task.spawn(executor.Run, executor, entry.Source, where, `"{entry.Name}"`)
		end)
	end

	local scriptsButton
	local function openScripts()
		local items = {}
		for _, entry in context.Scripts.List:get() do
			table.insert(items, {
				Text = entry.Name,
				Shortcut = string.lower(view:get()),
				OnActivated = function()
					runSaved(entry)
				end,
			})
		end
		if #items == 0 then
			table.insert(items, { Text = "No saved scripts", Disabled = true })
		end
		table.insert(items, { Divider = true })
		table.insert(items, {
			Text = "Open the script editor",
			OnActivated = function()
				openEditor(nil)
			end,
		})
		Menu.open(scope, context.Overlay, {
			Items = items,
			Position = scriptsButton.AbsolutePosition + Vector2.new(0, scriptsButton.AbsoluteSize.Y + 4),
			FlipHeight = scriptsButton.AbsoluteSize.Y,
			MaxHeight = 320,
			Searchable = #items > 8,
			Width = 240,
		})
	end
	console.AddButton("Editor", 52, function()
		local source = code:get()
		openEditor(if string.match(source, "^%s*$") then nil else source)
	end)
	scriptsButton = console.AddButton("Scripts", 60, function()
		if context.Scripts.Loaded:get() then
			openScripts()
			return
		end
		task.spawn(function()
			context.Scripts:Load()
			if not scope:IsDestroyed() then
				openScripts()
			end
		end)
	end)

	local lintProblems, compileProblem = State.value({}), State.value(nil)
	local problems = State.computed(scope, { lintProblems, compileProblem }, function(found, compiled)
		if not compiled then
			return found
		end
		local all = table.clone(found)
		table.insert(all, 1, compiled)
		return all
	end)
	local checkScope = scope:Child()
	scope:Add(code:onChange(function(source)
		lintProblems:set((assist:Lint(source)))
		compileProblem:set(nil)
		checkScope:Clear()
		checkScope:Add(task.delay(CHECK_DELAY, function()
			local found = assist:CheckSyntax(source, "Console")
			if code:get() == source then
				compileProblem:set(found)
			end
		end))
	end))
	-- Skip unused locals, they're normal in one line
	local shownProblem = State.computed(scope, { problems }, function(found)
		local worst = nil
		for _, problem in found do
			if problem.Severity == "Error" then
				return problem
			elseif not worst and problem.Severity == "Warning" and not string.find(problem.Message, "never used") then
				worst = problem
			end
		end
		return worst
	end)
	scope:Add(shownProblem:observe(function(problem)
		console.Footer:set(BAR + (if problem then PROBLEM else 0))
	end))

	Label(scope, {
		Font = Enum.Font.Code,
		Position = UDim2.new(0, 12, 1, -BAR - PROBLEM + 2),
		Size = UDim2.new(1, -24, 0, PROBLEM - 2),
		Text = State.computed(scope, { shownProblem }, function(problem)
			return if problem then problem.Message else ""
		end),
		TextColor3 = State.computed(scope, { shownProblem, Theme.Mode }, function(problem)
			return Theme.color(if problem and problem.Severity == "Error" then "Danger" else "Warning"):get()
		end),
		TextSize = Theme.Text.Small,
		Visible = State.computed(scope, { shownProblem }, function(problem)
			return problem ~= nil
		end),
		Parent = content,
	})

	local box, field
	local _
	_, box, field = CodeField(scope, {
		Placeholder = "Run code (Ctrl+Space for suggestions)",
		Text = code,
		Overlay = context.Overlay,
		Diagnostics = problems,
		Complete = function(source, cursor, explicit)
			return assist:Complete(source, cursor, explicit)
		end,
		OnSubmit = function()
			local source, where = code:get(), view:get()
			if string.match(source, "^%s*$") then
				return
			end
			Confirm(scope, context, source, where, function()
				code:set("")
				task.spawn(executor.Run, executor, source, where)
				task.defer(function()
					if not scope:IsDestroyed() then
						box:CaptureFocus()
					end
				end)
			end)
		end,
		Props = {
			Position = UDim2.new(0, 8, 1, -BAR + 6),
			Size = UDim2.new(1, -16, 0, BAR - 12),
			Parent = content,
		},
	})

	local browsed = nil
	scope:Add(code:onChange(function(text)
		if text ~= browsed then
			browsed = nil
			executor:StopBrowsing()
		end
	end))
	scope:Connect(UserInputService.InputBegan, function(input)
		if not box:IsFocused() or field.IsSuggesting() then
			return
		end
		local step = (input.KeyCode == Enum.KeyCode.Up and 1) or (input.KeyCode == Enum.KeyCode.Down and -1)
		local earlier = step and executor:Browse(step)
		if earlier then
			browsed = earlier
			code:set(earlier)
			box.CursorPosition = #box.Text + 1
		end
	end)
end
