-- Startup, events and slash commands.
local ADDON, ns = ...
local L = ns.L
local P, Planner, Scheduler = ns.Professions, ns.Planner, ns.Scheduler

local DEFAULTS = {
	settings = ns.Merge(ns.Costs.DEFAULTS, {
		target = 300, mode = "cheap", tooltips = true, maxPriceMargin = 0.2,
	}),
	gather = {},  -- itemID -> units per hour you farm
	ui = {},
}
local CHAR_DEFAULTS = { known = {}, skills = {}, windowSkill = {}, track = {} }

---------------------------------------------------------------------------
-- Data addon (LoadOnDemand)
---------------------------------------------------------------------------
function ns:AttachData(store)
	self.Data = store
end

local warned
function ns:EnsureData()
	if self.Data then return true end
	local load = (_G.C_AddOns and _G.C_AddOns.LoadAddOn) or _G.LoadAddOn
	local ok, reason = ns.Call(load, ns.DATA_ADDON)
	if self.Data then return true end
	if not warned then
		warned = true
		ns.Print(string.format(L.DATA_MISSING, ns.DATA_ADDON, tostring(reason or ok or "?")))
	end
	return false
end

function ns:Refresh()
	if ns.UI and ns.UI.frame then ns.UI:Update() end
end

---------------------------------------------------------------------------
-- Scans run as background jobs too (a trade skill window can list hundreds of recipes).
---------------------------------------------------------------------------
local function scanJob(name, fn)
	Scheduler:Start(name, fn, function(ok)
		if ok then Planner:Request(name, 0.3) end
	end)
end

local handlers = {}

function handlers.TRADE_SKILL_SHOW() ns.windowOpen = true; scanJob("scan-trade", function()
	local win = ns.Scanner:ProfessionWindow("trade")
	if win and win.key then ns.char.lastWindow = win.key end
end) end
handlers.TRADE_SKILL_UPDATE = handlers.TRADE_SKILL_SHOW

function handlers.CRAFT_SHOW() ns.windowOpen = true; scanJob("scan-craft", function()
	local win = ns.Scanner:ProfessionWindow("craft")
	if win and win.key then ns.char.lastWindow = win.key end
end) end
handlers.CRAFT_UPDATE = handlers.CRAFT_SHOW

function handlers.TRADE_SKILL_CLOSE() ns.windowOpen = false end
handlers.CRAFT_CLOSE = handlers.TRADE_SKILL_CLOSE

function handlers.TRAINER_SHOW() scanJob("scan-trainer", function() ns.Scanner:Trainer() end) end
handlers.TRAINER_UPDATE = handlers.TRAINER_SHOW

function handlers.MERCHANT_SHOW() scanJob("scan-merchant", function() ns.Scanner:Merchant() end) end
handlers.MERCHANT_UPDATE = handlers.MERCHANT_SHOW

function handlers.LOOT_OPENED() ns.Scanner:Loot() end
function handlers.QUEST_DETAIL() ns.Scanner:Quest() end
handlers.QUEST_COMPLETE = handlers.QUEST_DETAIL

function handlers.SKILL_LINES_CHANGED() Planner:Request("skill", 0.3) end
handlers.CHAT_MSG_SKILL = handlers.SKILL_LINES_CHANGED

function handlers.UNIT_SPELLCAST_SUCCEEDED(unit)
	-- A craft (spell cast while a profession window is open): bags and skill may have changed.
	if unit == "player" and ns.windowOpen and Planner.result and Planner.result.status == "ok" then
		Planner:Request("craft", 1)
	end
end

function handlers.BAG_UPDATE_DELAYED()
	if ns.UI.frame and ns.UI.frame:IsShown() then Planner:Request("bags", 2) end
end

function handlers.AUCTION_HOUSE_CLOSED() Planner:Request("prices", 1) end

function handlers.PLAYER_LOGIN()
	if Planner:Profession() then Planner:Request("login", 3) end
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function onOff(v, current)
	if v == "on" or v == "1" or v == "true" then return true end
	if v == "off" or v == "0" or v == "false" then return false end
	return not current
end

local function printPerf()
	local s = Scheduler.stats
	ns.Print(string.format(L.PERF_HEAD, Scheduler.budgetMs, Scheduler.overrunMs))
	ns.Print(string.format(L.PERF_LINE, s.slices, s.frames, s.maxSlice, s.maxFrame, s.overruns))
	for name, j in pairs(s.lastJobs) do
		ns.Print(string.format(L.PERF_JOB, name, j.work, j.frames, j.total, j.maxSlice))
	end
	local ok = s.maxFrame <= Scheduler.budgetMs + 0.5 and s.overruns == 0
	ns.Print(ok and L.PERF_OK or L.PERF_BAD)
end

local function setProfession(arg)
	if arg == "" then
		ns.Print(L.PROF_LIST)
		for key in pairs(P.SPELLS) do
			local s = ns.char.skills[P.SkillKey(key)] or P.ReadSkills()[P.SkillKey(key)]
			if s then ns.Print(string.format("  %s (%d/%d)", P.LocalName(key), s.rank or 0, s.max or 0)) end
		end
		return
	end
	local want = arg:lower()
	for key in pairs(P.SPELLS) do
		local name = P.LocalName(key)
		if name and name:lower():find(want, 1, true) == 1 then
			ns.char.profession = key
			ns.Print(string.format(L.PROF_SET, name))
			Planner:Request("prof", 0)
			return
		end
	end
	ns.Print(string.format(L.PROF_UNKNOWN, arg))
end

local commands = {}
function commands.prof(a) setProfession(a) end
function commands.target(a)
	local n = tonumber(a)
	if not n or n < 1 then ns.Print(L.HELP_TARGET) return end
	ns.db.settings.target = math.floor(n)
	ns.Print(string.format(L.TARGET_SET, ns.db.settings.target))
	Planner:Request("target", 0)
end
function commands.mode(a)
	if a == "cheap" or a == "noresale" or a == "fast" then ns.db.settings.mode = a; ns:Refresh() else ns.Print(L.HELP_MODE) end
end
local function toggle(key, label)
	return function(a)
		ns.db.settings[key] = onOff(a, ns.db.settings[key])
		ns.Print(string.format("%s: %s", L[label], ns.db.settings[key] and L.ON or L.OFF))
		Planner:Request(key, 0)
	end
end
commands.bags = toggle("useOwned", "OPT_BAGS")
commands.resale = toggle("resale", "OPT_RESALE")
commands.gather = toggle("gather", "OPT_GATHER")
commands.tooltip = toggle("tooltips", "OPT_TOOLTIPS")
function commands.gold(a)
	local g = tonumber(a)
	if not g then ns.Print(L.HELP_GOLD) return end
	ns.db.settings.goldPerHour = g * 10000
	ns.Print(string.format(L.GOLD_SET, ns.FormatMoney(ns.db.settings.goldPerHour)))
	Planner:Request("gold", 0)
end
function commands.rate(a)
	local item, n = a:match("^(.-)%s+(%d+)$")
	local id = item and (ns.ItemIDFromLink(item) or tonumber(item))
	if not id then ns.Print(L.HELP_RATE) return end
	ns.db.gather[id] = tonumber(n) > 0 and tonumber(n) or nil
	ns.Print(string.format(L.RATE_SET, ns.ItemName(id), tonumber(n)))
	Planner:Request("rate", 0)
end
function commands.hard(a)
	local mode, gold = a:match("^(%a+)%s*(%d*)$")
	if mode ~= "allow" and mode ~= "penalize" and mode ~= "exclude" then ns.Print(L.HELP_HARD) return end
	ns.db.settings.hardMode = mode
	if gold and gold ~= "" then ns.db.settings.hardPenalty = tonumber(gold) * 10000 end
	ns.Print(string.format(L.HARD_SET, L["HARD_" .. mode:upper()], ns.FormatMoney(ns.db.settings.hardPenalty)))
	Planner:Request("hard", 0)
end
function commands.perf(a)
	if a == "run" then
		Scheduler:ResetStats()
		ns.perfReport = true
		Planner:Request("perf", 0)
		ns.Print(L.PERF_STARTED)
	elseif a == "reset" then
		Scheduler:ResetStats()
	else
		printPerf()
	end
end
function commands.data()
	if not ns:EnsureData() then return end
	local n = ns.Data:Stats()
	ns.Print(string.format(L.DATA_STATS, n.recipes, n.recipeItems, n.vendors, n.drops, n.quests))
end
function commands.missing()
	local r = Planner.result
	if not r or r.status ~= "ok" then ns.Print(L.STATUS_NONE) return end
	local any = false
	for _, st in ipairs(r.plans[ns.db.settings.mode or "cheap"].steps) do
		if st.acqChoice then
			any = true
			ns.Print(string.format(L.MISSING_PRINT, st.recipe.name or "?"))
			for _, line in ipairs(ns.UI.DescribeAcq(st.acqChoice)) do ns.Print("  " .. line) end
		end
	end
	if not any then ns.Print(L.NO_MISSING) end
end
function commands.reset() ns.Tracker:Reset(); ns.Print(L.TRACK_RESET) end
function commands.recalc() Planner:Request("slash", 0) end
function commands.help()
	for _, k in ipairs({ "HELP_1", "HELP_2", "HELP_3", "HELP_4", "HELP_5", "HELP_6", "HELP_7", "HELP_8", "HELP_9" }) do
		ns.Print(L[k])
	end
end

local function slash(msg)
	msg = (msg or ""):match("^%s*(.-)%s*$")
	local cmd, rest = msg:match("^(%S+)%s*(.*)$")
	if not cmd then ns.UI:Toggle() return end
	local fn = commands[cmd:lower()]
	if fn then fn(rest or "") else commands.help() end
end

---------------------------------------------------------------------------
-- Boot
---------------------------------------------------------------------------
local frame = _G.CreateFrame and _G.CreateFrame("Frame")
ns.eventFrame = frame

local function init()
	_G.NaesProfessionGuideDB = ns.Merge(DEFAULTS, _G.NaesProfessionGuideDB)
	_G.NaesProfessionGuideCharDB = ns.Merge(CHAR_DEFAULTS, _G.NaesProfessionGuideCharDB)
	ns.db, ns.char = _G.NaesProfessionGuideDB, _G.NaesProfessionGuideCharDB
	Scheduler:Attach()
	ns.Tracker:Attach()
	ns.Tooltip:Attach()
	-- `/npg perf run`: report once the plan is done.
	local done = Planner.Run
	Planner.Run = function(self, ...)
		done(self, ...)
		if ns.perfReport and Scheduler.jobs.plan then
			local job = Scheduler.jobs.plan
			local onDone = job.onDone
			job.onDone = function(...)
				if onDone then onDone(...) end
				ns.perfReport = nil
				printPerf()
			end
		end
	end
	for event in pairs(handlers) do
		if event ~= "PLAYER_LOGIN" then pcall(frame.RegisterEvent, frame, event) end
	end
	_G.SLASH_NAESPROFESSIONGUIDE1 = "/npg"
	_G.SlashCmdList = _G.SlashCmdList or {}
	_G.SlashCmdList.NAESPROFESSIONGUIDE = slash
end

if frame then
	frame:RegisterEvent("ADDON_LOADED")
	frame:RegisterEvent("PLAYER_LOGIN")
	frame:SetScript("OnEvent", function(_, event, a1, ...)
		if event == "ADDON_LOADED" then
			if a1 == ADDON then init() end
			return
		end
		local h = handlers[event]
		if h and ns.db then h(a1, ...) end
	end)
end

ns.commands, ns.handlers, ns.Init = commands, handlers, init
