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
	-- Why the last code didn't run, shown under the bar until the code changes
	local runProblem = State.value(nil)

	--[[
		Yields while code runs, and shows why it failed under the bar. label names a saved script. Executor:Run
		can return false and a reason; when it returns nothing, there's nothing to show.
	]]
	local function run(source: string, where: string, label: string?)
		local ok, reason = executor:Run(source, where, label)
		if ok ~= false or scope:IsDestroyed() then
			return
		end
		if not label and code:get() == "" then
			-- Keep the code, so it can be fixed
			code:set(source)
		end
		local failed = `Running {label or "code"} on the {string.lower(where)} failed`
		runProblem:set({
			Severity = "Error",
			Message = if type(reason) == "string" then `{failed}: {reason}` else `{failed}.`,
		})
	end

	local function runSaved(entry)
		local where = view:get()
		Confirm(scope, context, entry.Source, where, function()
			runProblem:set(nil)
			task.spawn(run, entry.Source, where, `"{entry.Name}"`)
		end)
	end

	local scriptsButton
	--- Opens the menu of saved scripts. problem is why they couldn't be loaded.
	local function openScripts(problem: string?)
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
		if problem then
			table.insert(items, { Text = problem, Disabled = true })
		elseif #items == 0 then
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

	-- Yields until the saved scripts are loaded, waiting for a load that's already running, and returns why
	-- they couldn't be, or nil
	local function loadScripts(): string?
		local ok, reason = context.Scripts:Load()
		if ok then
			return nil
		end
		return if type(reason) == "string" then `Couldn't load saved scripts: {reason}` else "Couldn't load saved scripts"
	end

	console.AddButton("Editor", 52, function()
		local source = code:get()
		openEditor(if string.match(source, "^%s*$") then nil else source)
	end)
	local loadingScripts = false
	scriptsButton = console.AddButton("Scripts", 60, function()
		if context.Scripts.Loaded:get() then
			openScripts()
			return
		elseif loadingScripts then
			return
		end
		loadingScripts = true
		scriptsButton.Text = "..."
		task.spawn(function()
			local problem = loadScripts()
			loadingScripts = false
			if not scope:IsDestroyed() then
				scriptsButton.Text = "Scripts"
				openScripts(problem)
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
	-- The globals the code assigns, from the last lint, so completion can suggest those assigned further on
	local lastGlobals = nil
	scope:Add(code:onChange(function(source)
		runProblem:set(nil)
		local found, info = assist:Lint(source)
		lintProblems:set(found)
		lastGlobals = info and info.Globals
		compileProblem:set(nil)
		checkScope:Clear()
		checkScope:Add(task.delay(CHECK_DELAY, function()
			local found = assist:CheckSyntax(source, "Console")
			if code:get() == source then
				compileProblem:set(found)
			end
		end))
	end))
	-- A failed run first. Skip unused locals, they're normal in one line.
	local shownProblem = State.computed(scope, { problems, runProblem }, function(found, failed)
		if failed then
			return failed
		end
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
		Name = "Problem",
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
		Placeholder = State.computed(scope, { view }, function(where)
			return `Run code on the {string.lower(where)} (Ctrl+Space for suggestions)`
		end),
		-- Where the code runs, when it can run in more than one place
		Badge = if context.Views and #context.Views > 1
			then State.computed(scope, { view }, function(where)
				return { Text = where, Color = if where == "Server" then "Warning" else "TextMuted" }
			end)
			else nil,
		Text = code,
		Overlay = context.Overlay,
		Diagnostics = problems,
		Complete = function(source, cursor, explicit)
			return assist:Complete(source, cursor, explicit, lastGlobals)
		end,
		OnSubmit = function()
			local source, where = code:get(), view:get()
			if string.match(source, "^%s*$") then
				return
			end
			Confirm(scope, context, source, where, function()
				code:set("")
				task.spawn(run, source, where)
				task.defer(function()
					if not scope:IsDestroyed() then
						box:CaptureFocus()
					end
				end)
			end)
		end,
		-- Several lines would be joined into one here, so they go to the script editor
		OnMultiline = function(pasted)
			box:ReleaseFocus()
			openEditor(pasted)
		end,
		Props = {
			Name = "CommandBar",
			Position = UDim2.new(0, 8, 1, -BAR + 6),
			Size = UDim2.new(1, -16, 0, BAR - 12),
			Parent = content,
		},
	})

	-- The history entry shown, and what was typed before browsing started
	local browsed, draft = nil, nil
	scope:Add(code:onChange(function(text)
		if text ~= browsed then
			browsed, draft = nil, nil
			executor:StopBrowsing()
		end
	end))
	scope:Connect(UserInputService.InputBegan, function(input)
		if not box:IsFocused() or field.IsSuggesting() then
			return
		end
		local step = (input.KeyCode == Enum.KeyCode.Up and 1) or (input.KeyCode == Enum.KeyCode.Down and -1)
		if step == 1 and browsed == nil then
			draft = code:get()
		end
		local earlier = step and executor:Browse(step)
		if earlier == "" and draft then
			-- Back past the newest entry: what was being typed, which also stops browsing
			local typed = draft
			browsed, draft = nil, nil
			code:set(typed)
			box.CursorPosition = #box.Text + 1
		elseif earlier then
			browsed = earlier
			code:set(earlier)
			box.CursorPosition = #box.Text + 1
		end
	end)
end
