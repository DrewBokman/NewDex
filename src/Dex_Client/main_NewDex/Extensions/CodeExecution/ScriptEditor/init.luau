local Dex = script:FindFirstAncestor("main_NewDex")

local Button = require(Dex.Components.Button)
local CodeEditor = require(script.Parent.Components.CodeEditor)
local Confirm = require(script.Parent.Confirm)
local Dialog = require(Dex.Components.Dialog)
local IconButton = require(Dex.Components.IconButton)
local Label = require(Dex.Components.Label)
local New = require(Dex.Core.New)
local Rows = require(script.Rows)
local SegmentedControl = require(Dex.Components.SegmentedControl)
local State = require(Dex.Core.State)
local TextField = require(Dex.Components.TextField)
local Theme = require(Dex.Theme)
local VirtualList = require(Dex.Components.VirtualList)

local TOOLBAR = 38
local SIDEBAR = 180
local PROBLEMS = 96
local STATUS = 22
local LINT_DELAY = 0.15 -- Seconds without typing before the code is linted
local CHECK_DELAY = 0.8 -- Seconds without typing before the server compiles the code
local NEW_SCRIPT = 'print("Hello world!")\n'

--- Incoming is a State, set it to { Code } to open code as a new script
return function(scope, content: Frame, context)
	local scripts, executor, assist = context.Scripts, context.Executor, context.CodeAssist
	local view = context.View

	-- Name is nil if it was never saved
	local current = State.value({ Name = nil, Saved = NEW_SCRIPT })
	local code = State.value(NEW_SCRIPT)
	local dirty = State.computed(scope, { current, code }, function(script, source)
		return script.Saved ~= source
	end)
	local lintProblems, compileProblem = State.value({}), State.value(nil)
	local problems = State.computed(scope, { lintProblems, compileProblem }, function(found, compiled)
		if not compiled then
			return found
		end
		local all = table.clone(found)
		table.insert(all, 1, compiled)
		table.sort(all, function(a, b)
			return a.Start < b.Start
		end)
		return all
	end)
	local caret = State.value("Ln 1, Col 1")
	local busy = State.value(false)
	local filter = State.value("")

	scope:Add(context.Open:observe(function(open)
		if open then
			task.spawn(scripts.Load, scripts)
		end
	end))

	local lintScope = scope:Child()
	scope:Add(code:observe(function(source)
		compileProblem:set(nil)
		lintScope:Clear()
		lintScope:Add(task.delay(LINT_DELAY, function()
			lintProblems:set((assist:Lint(source)))
		end))
		lintScope:Add(task.delay(CHECK_DELAY, function()
			local found = assist:CheckSyntax(source, "ScriptEditor")
			if code:get() == source then
				compileProblem:set(found)
			end
		end))
	end))

	local function whenDiscarded(onDiscarded)
		if not dirty:get() then
			onDiscarded()
			return
		end
		local name = current:get().Name or "the new script"
		Dialog(scope, context.Overlay, {
			Title = "Discard changes?",
			Message = `The changes to {name} haven't been saved.`,
			SubmitText = "Discard",
			OnSubmit = function()
				onDiscarded()
				return nil
			end,
		})
	end

	local function open(name, source)
		current:set({ Name = name, Saved = source })
		code:set(source)
	end

	local function report(problem)
		if problem then
			Dialog(scope, context.Overlay, { Title = "Couldn't save script", Message = problem })
		end
	end

	-- Asks for a name if it doesn't have one
	local function save(askName: boolean?)
		local name = current:get().Name
		local function store(chosen)
			busy:set(true)
			local edited, source = current:get(), code:get()
			local problem = scripts:Save(chosen, source)
			busy:set(false)
			if problem then
				return problem
			end
			-- They might have opened another script
			if current:get() == edited then
				current:set({ Name = chosen, Saved = source })
			end
			return nil
		end
		if name and not askName then
			task.spawn(function()
				report(store(name))
			end)
			return
		end
		Dialog(scope, context.Overlay, {
			Title = if name then "Save as" else "Save script",
			Message = "Saved scripts are kept until you leave this server.",
			Fields = { { Key = "Name", Label = "Name", Placeholder = "My script", Default = name } },
			SubmitText = "Save",
			OnSubmit = function(values)
				local chosen = string.match(values.Name or "", "^%s*(.-)%s*$")
				if chosen == "" then
					return "Give the script a name."
				elseif chosen ~= name and scripts:Get(chosen) then
					return "A script with that name already exists."
				end
				return store(chosen)
			end,
		})
	end

	local function rename()
		local name = current:get().Name
		if not name then
			save(true)
			return
		end
		Dialog(scope, context.Overlay, {
			Title = "Rename script",
			Fields = { { Key = "Name", Label = "Name", Default = name } },
			SubmitText = "Rename",
			OnSubmit = function(values)
				local chosen = string.match(values.Name or "", "^%s*(.-)%s*$")
				if chosen == "" then
					return "Give the script a name."
				elseif chosen == name then
					return nil
				end
				local edited = current:get()
				local problem = scripts:Rename(name, chosen)
				if problem then
					return problem
				end
				if current:get() == edited then
					current:set({ Name = chosen, Saved = edited.Saved })
				end
				return nil
			end,
		})
	end

	local function delete()
		local name = current:get().Name
		if not name then
			whenDiscarded(function()
				open(nil, NEW_SCRIPT)
			end)
			return
		end
		Dialog(scope, context.Overlay, {
			Title = `Delete {name}?`,
			Message = "This can't be undone.",
			SubmitText = "Delete",
			OnSubmit = function()
				local edited = current:get()
				local problem = scripts:Delete(name)
				if problem then
					return problem
				end
				-- Keep the code open as a new script
				if current:get() == edited then
					current:set({ Name = nil, Saved = "" })
				end
				return nil
			end,
		})
	end

	local function run(source, name)
		local where = view:get()
		if string.match(source, "^%s*$") then
			return
		end
		Confirm(scope, context, source, where, function()
			context.ShowConsole()
			task.spawn(executor.Run, executor, source, where, if name then `"{name}"` else "the script editor's code")
		end)
	end

	scope:Add(context.Incoming:onChange(function(request)
		if request then
			whenDiscarded(function()
				open(nil, request.Code)
				current:set({ Name = nil, Saved = "" })
			end)
		end
	end))

	local sidebar = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Surface"),
		BackgroundTransparency = 0,
		Size = UDim2.new(0, SIDEBAR, 1, 0),
		Parent = content,
	})
	New(scope, "Frame", {
		BackgroundColor3 = Theme.color("BorderSubtle"),
		BackgroundTransparency = 0,
		Position = UDim2.new(1, -1, 0, 0),
		Size = UDim2.new(0, 1, 1, 0),
		Parent = sidebar,
	})
	TextField(scope, {
		Clearable = true,
		Placeholder = "Saved scripts",
		Text = filter,
		Props = {
			Position = UDim2.fromOffset(8, 7),
			Size = UDim2.new(1, -16 - Theme.Control - 4, 0, Theme.Control),
			Parent = sidebar,
		},
	})
	IconButton(scope, {
		OnActivated = function()
			whenDiscarded(function()
				open(nil, NEW_SCRIPT)
			end)
		end,
		Props = {
			Position = UDim2.new(1, -8 - Theme.Control, 0, 7),
			Text = "+",
			TextSize = Theme.Text.Title,
			Parent = sidebar,
		},
	})
	local shown = State.computed(scope, { scripts.List, filter }, function(list, query)
		local needle = string.lower(query)
		local result = {}
		for _, entry in list do
			if needle == "" or string.find(string.lower(entry.Name), needle, 1, true) then
				table.insert(result, entry)
			end
		end
		return result
	end)
	local listArea = New(scope, "Frame", {
		Position = UDim2.fromOffset(4, TOOLBAR),
		Size = UDim2.new(1, -8, 1, -TOOLBAR - 4),
		Parent = sidebar,
	})
	VirtualList(scope, {
		Items = shown,
		RowHeight = 26,
		Equal = function(a, b)
			return a.Name == b.Name and a.Source == b.Source
		end,
		CreateRow = function(rowScope, item, container)
			Rows.Script(rowScope, item, container, {
				Current = current,
				OnOpened = function(entry)
					if entry.Name ~= current:get().Name then
						whenDiscarded(function()
							open(entry.Name, entry.Source)
						end)
					end
				end,
				OnRun = function(entry)
					run(entry.Source, entry.Name)
				end,
			})
		end,
		Props = { Size = UDim2.fromScale(1, 1), Parent = listArea },
	})
	Label(scope, {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 40),
		Text = State.computed(scope, { scripts.Loaded, scripts.List }, function(loaded, list)
			return if not loaded then "Loading..." elseif #list == 0 then "Saved scripts appear here." else ""
		end),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = listArea,
	})

	local main = New(scope, "Frame", {
		Position = UDim2.fromOffset(SIDEBAR, 0),
		Size = UDim2.new(1, -SIDEBAR, 1, 0),
		Parent = content,
	})
	local toolbar = New(scope, "Frame", {
		Position = UDim2.fromOffset(8, 7),
		Size = UDim2.new(1, -16, 0, Theme.Control),
		Parent = main,
	})
	Label(scope, {
		Font = Theme.FontBold,
		Size = UDim2.new(1, -420, 1, 0),
		Text = State.computed(scope, { current, dirty }, function(script, isDirty)
			return `{script.Name or "New script"}{if isDirty then " •" else ""}`
		end),
		Parent = toolbar,
	})
	local function tool(text, offset, width, onActivated)
		return IconButton(scope, {
			OnActivated = onActivated,
			Props = {
				Position = UDim2.new(1, offset, 0, 0),
				Size = UDim2.fromOffset(width, Theme.Control),
				Text = text,
				Parent = toolbar,
			},
		})
	end
	local saveButton = tool("Save", -414, 44, function()
		save(false)
	end)
	scope:Add(busy:observe(function(isBusy)
		saveButton.Text = if isBusy then "..." else "Save"
	end))
	tool("Save as", -366, 56, function()
		save(true)
	end)
	tool("Rename", -306, 56, rename)
	tool("Delete", -246, 50, delete)
	SegmentedControl(scope, {
		Choices = { "Client", "Server" },
		Value = view,
		OnSelected = function(name)
			view:set(name)
		end,
		Props = { Position = UDim2.new(1, -190, 0, 0), Size = UDim2.new(0, 120, 1, 0), Parent = toolbar },
	})
	Button(scope, {
		Variant = "Primary",
		OnActivated = function()
			run(code:get(), current:get().Name)
		end,
		Props = {
			Position = UDim2.new(1, -64, 0, 0),
			Size = UDim2.fromOffset(64, Theme.Control),
			Text = "▶ Run",
			Parent = toolbar,
		},
	})

	local editor = CodeEditor(scope, {
		Text = code,
		Diagnostics = problems,
		Overlay = context.Overlay,
		Complete = function(source, cursor, explicit)
			return assist:Complete(source, cursor, explicit)
		end,
		OnCaret = function(line, column)
			caret:set(`Ln {line}, Col {column}`)
		end,
		OnSave = function()
			save(false)
		end,
		OnRun = function()
			run(code:get(), current:get().Name)
		end,
		Props = {
			Position = UDim2.fromOffset(8, TOOLBAR),
			Size = UDim2.new(1, -16, 1, -TOOLBAR - PROBLEMS - STATUS - 8),
			Parent = main,
		},
	})

	local problemsArea = New(scope, "Frame", {
		BackgroundColor3 = Theme.color("Field"),
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 8, 1, -PROBLEMS - STATUS - 4),
		Size = UDim2.new(1, -16, 0, PROBLEMS),
		Parent = main,
	})
	New(scope, "UICorner", { CornerRadius = Theme.Radius.Medium, Parent = problemsArea })
	VirtualList(scope, {
		Items = problems,
		RowHeight = 20,
		CreateRow = function(rowScope, item, container)
			Rows.Problem(rowScope, item, container, {
				OnSelected = function(problem)
					editor.GoTo(problem.Line, problem.Column)
				end,
			})
		end,
		Props = { Position = UDim2.fromOffset(0, 2), Size = UDim2.new(1, 0, 1, -4), Parent = problemsArea },
	})
	Label(scope, {
		Position = UDim2.fromOffset(10, 4),
		Size = UDim2.new(1, -20, 0, 18),
		Text = "No problems found",
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		Visible = State.computed(scope, { problems }, function(found)
			return #found == 0
		end),
		Parent = problemsArea,
	})

	local status = New(scope, "Frame", {
		Position = UDim2.new(0, 10, 1, -STATUS),
		Size = UDim2.new(1, -20, 0, STATUS),
		Parent = main,
	})
	Label(scope, {
		Size = UDim2.new(0.6, 0, 1, 0),
		Text = State.computed(scope, { problems }, function(found)
			local counts = { Error = 0, Warning = 0, Info = 0 }
			for _, problem in found do
				counts[problem.Severity] += 1
			end
			return `Errors: {counts.Error}  Warnings: {counts.Warning}  Notes: {counts.Info}`
		end),
		TextColor3 = Theme.color("TextDisabled"),
		TextSize = Theme.Text.Small,
		Parent = status,
	})
	Label(scope, {
		Font = Enum.Font.Code,
		Position = UDim2.fromScale(0.6, 0),
		Size = UDim2.new(0.4, 0, 1, 0),
		Text = caret,
		TextColor3 = Theme.color("TextMuted"),
		TextSize = Theme.Text.Small,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = status,
	})
end
