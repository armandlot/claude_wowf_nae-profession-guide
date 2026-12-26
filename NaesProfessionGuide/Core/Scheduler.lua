-- Background jobs: long computations run in coroutines, a few milliseconds per frame.
-- A job calls Scheduler.Yield() often; it gives the frame back once the slice budget is used.
-- Budget: 4 ms of work per frame at most; a slice over 16 ms counts as an overrun (/npg perf).
local _, ns = ...
local Scheduler = {
	budgetMs = 4,      -- work per frame
	overrunMs = 16,    -- a slice longer than this is reported
	marginMs = 1,      -- stop that much before the budget: the last unit of work (and a GC step) must fit too
	jobs = {},         -- name -> { co, onDone, started, frames, work }
	order = {},
	stats = { slices = 0, frames = 0, maxSlice = 0, maxFrame = 0, overruns = 0, jobs = 0, lastJobs = {} },
}
ns.Scheduler = Scheduler

local clock = function() return ns.ClockMs() end
local running, sliceStart, sliceLimit = nil, 0, 0

-- Called from inside jobs. Never call it inside pcall, a metamethod or a sort comparator:
-- Lua 5.1 cannot yield across those.
function Scheduler.Yield()
	if running and clock() - sliceStart >= sliceLimit then
		coroutine.yield()
	end
end

-- Starts (or restarts) a job. fn(...) runs in a coroutine; onDone(ok, result) when finished.
function Scheduler:Start(name, fn, onDone)
	if self.jobs[name] then self:Cancel(name) end
	local job = { name = name, co = coroutine.create(fn), onDone = onDone, started = clock(), frames = 0, work = 0, maxSlice = 0 }
	self.jobs[name] = job
	self.order[#self.order + 1] = name
	if self.frame and self.frame.Show then self.frame:Show() end
	return job
end

function Scheduler:Cancel(name)
	self.jobs[name] = nil
	for i = #self.order, 1, -1 do
		if self.order[i] == name then table.remove(self.order, i) end
	end
end

function Scheduler:IsRunning(name)
	return self.jobs[name] ~= nil
end

-- One frame of work. Returns true while jobs remain.
function Scheduler:Step()
	local frameStart = clock()
	local stats = self.stats
	local worked = false
	while #self.order > 0 do
		local spent = clock() - frameStart
		if spent >= self.budgetMs - self.marginMs then break end
		local name = self.order[1]
		local job = self.jobs[name]
		running, sliceStart, sliceLimit = job, clock(), self.budgetMs - self.marginMs - spent
		local ok, err = coroutine.resume(job.co)
		running = nil
		local slice = clock() - sliceStart
		worked = true
		job.work = job.work + slice
		if slice > job.maxSlice then job.maxSlice = slice end
		stats.slices = stats.slices + 1
		if slice > stats.maxSlice then stats.maxSlice = slice end
		if slice > self.overrunMs then stats.overruns = stats.overruns + 1 end
		local finished = not ok or coroutine.status(job.co) == "dead"
		if finished then
			self:Cancel(name)
			job.total = clock() - job.started
			job.frames = job.frames + 1
			stats.jobs = stats.jobs + 1
			stats.lastJobs[name] = { work = job.work, frames = job.frames, total = job.total, maxSlice = job.maxSlice }
			if not ok then ns.Print("|cffff4040error|r", tostring(err)) end
			if job.onDone then job.onDone(ok, err) end
		else
			job.frames = job.frames + 1
			-- one slice per job per frame keeps frames short when several jobs wait
			break
		end
	end
	if worked then
		stats.frames = stats.frames + 1
		local f = clock() - frameStart
		if f > stats.maxFrame then stats.maxFrame = f end
	end
	return #self.order > 0
end

-- Runs every job to completion (tests, or `/npg perf` comparisons). Returns frames used.
function Scheduler:RunAll(maxFrames)
	local n = 0
	while self:Step() do
		n = n + 1
		if maxFrames and n >= maxFrames then break end
	end
	return n
end

function Scheduler:ResetStats()
	self.stats = { slices = 0, frames = 0, maxSlice = 0, maxFrame = 0, overruns = 0, jobs = 0, lastJobs = {} }
end

-- Driver frame (in game only).
function Scheduler:Attach()
	if self.frame or not _G.CreateFrame then return end
	local f = _G.CreateFrame("Frame")
	f:Hide()
	f:SetScript("OnUpdate", function(frame)
		if not Scheduler:Step() then frame:Hide() end
	end)
	self.frame = f
end

return Scheduler
