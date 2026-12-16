local Dex = script:FindFirstAncestor("main_NewDex")

local CodeText = require(script.Parent.Components.CodeText)
local Dialog = require(Dex.Components.Dialog)

local WARNING = "Only run code that you understand and trust. It can damage your game or account."

--- Asks before code runs, showing it line by line as it will run. Only asks the first time.
return function(scope, context, source: string, where: string, onConfirmed: () -> ())
	local executor = context.Executor
	if executor.Confirmed then
		onConfirmed()
		return
	end
	local shown, lines = CodeText.preview(source)
	Dialog(scope, context.Overlay, {
		Title = `Run code on the {string.lower(where)}?`,
		Message = if lines > 1 then `{WARNING} This code has {lines} lines.` else WARNING,
		Code = shown,
		SubmitText = "Run",
		OnSubmit = function()
			executor.Confirmed = true
			onConfirmed()
			return nil
		end,
	})
end
