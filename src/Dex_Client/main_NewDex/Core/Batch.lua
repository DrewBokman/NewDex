--!strict
-- Runs something later, once for all the requests made until then. For several States set at once, see State.batch.

-- What this needs from a Core.Scope
type Owner = { Add: (self: any, object: any) -> any }

--- Returns a function that requests a run. Slow runs happen less often, so they use at most 10% of the time.
return function(scope: Owner, interval: number, run: () -> ()): () -> ()
	local scheduled, stopped, lastRun, cost = false, false, -math.huge, 0
	scope:Add(function()
		stopped = true
	end)

	return function()
		if scheduled or stopped then
			return
		end
		scheduled = true
		local function fire()
			scheduled = false -- Before run, in case it requests another
			if not stopped then
				local started = os.clock()
				lastRun = started
				run()
				lastRun = os.clock()
				cost = lastRun - started
			end
		end
		local remaining = math.max(interval, if cost > 0.005 then cost * 10 else 0) - (os.clock() - lastRun)
		if remaining > 0 then
			task.delay(remaining, fire)
		else
			task.defer(fire)
		end
	end
end
