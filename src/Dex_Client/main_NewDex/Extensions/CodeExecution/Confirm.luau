local Dex = script:FindFirstAncestor("main_NewDex")

local Dialog = require(Dex.Components.Dialog)

--- Only asks the first time
return function(scope, context, source: string, where: string, onConfirmed: () -> ())
	local executor = context.Executor
	if executor.Confirmed then
		onConfirmed()
		return
	end
	Dialog(scope, context.Overlay, {
		Title = `Run code on the {string.lower(where)}?`,
		Message = "Only run code that you understand and trust. It can damage your game or account.",
		Code = (string.gsub(source, "%s%s%s%s%s+", "    ")), -- Don't let spaces hide code
		SubmitText = "Run",
		OnSubmit = function()
			executor.Confirmed = true
			onConfirmed()
			return nil
		end,
	})
end
