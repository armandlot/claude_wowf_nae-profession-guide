-- Planner: gathers what the game and the price addons say, runs the optimizer in the
-- background for three plans (cheapest with resale, without resale, fastest), and derives
-- the shopping list and the training steps. Recomputed on every skill point and craft.
local _, ns = ...
local Planner = { result = nil, version = 0 }
ns.Planner = Planner

local Model, Costs, Optimizer, P = ns.Model, ns.Costs, ns.Optimizer, ns.Professions
local huge = math.huge

Planner.MODES = { "cheap", "noresale", "fast" }

---------------------------------------------------------------------------
-- Inventory: bags (+ bank, which the client remembers once visited)
---------------------------------------------------------------------------
function Planner.ItemCount(id, withBank)
	local f = (_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount
	return ns.Num(ns.Call(f, id, withBank and true or false)) or 0
end

---------------------------------------------------------------------------
-- Which profession, which skill
---------------------------------------------------------------------------
function Planner:Profession()
	return ns.char.profession or ns.char.lastWindow
end

function Planner:Skill(prof)
	local skillKey = P.SkillKey(prof)
	local live = P.ReadSkills()[skillKey]
	if live then
		ns.char.skills[skillKey] = { rank = live.rank, max = live.max, t = ns.Now() }
		return live.rank, live.max
	end
	local s = ns.char.skills[skillKey]
	if s then return s.rank, s.max end
end

---------------------------------------------------------------------------
-- Building the context
---------------------------------------------------------------------------
local function recipeFor(prof, key, rec, known)
	if not rec.reagents or #rec.reagents == 0 then return nil end
	local th = Model.Resolve(rec.skill)
	return {
		key = key, prof = prof, name = rec.name, item = rec.item,
		madeAvg = ((rec.madeMin or 1) + (rec.madeMax or rec.madeMin or 1)) / 2,
		reagents = rec.reagents, th = th, known = known and known[key] or false,
		sources = ns.Data:SourcesFor(prof, key), recipeItem = rec.recipeItem,
	}
end

function Planner:BuildContext(Y)
	Y = Y or function() end
	local faction = ns.Clean(ns.Call(_G.UnitFactionGroup, "player"))
	local db = ns.db
	-- Intermediate reagents the character can craft (bars, bolts...), any known profession.
	local makes, list = {}, {}
	for prof, known in pairs(ns.char.known) do
		for key in pairs(known) do list[#list + 1] = { prof, key, known } end
	end
	for i, e in ipairs(list) do
		local rec = ns.Data:Recipe(e[1], e[2])
		if rec and rec.item and not makes[rec.item] then
			makes[rec.item] = recipeFor(e[1], e[2], rec, e[3])
		end
		if i % 20 == 0 then Y() end
	end
	return Costs.NewContext({
		settings = db.settings,
		faction = faction,
		info = function(id)
			return {
				ah = ns.Prices:AH(id),
				vendor = ns.Data:BestVendor(id, faction),
				vsell = ns.Prices:VendorSell(id),
				sellPrice = ns.Prices:SellPrice(id),
				market = ns.Prices:Market(id),
				owned = Planner.ItemCount(id, true),
				bags = Planner.ItemCount(id, false),
				gatherRate = db.gather[id],
			}
		end,
		craftFor = function(id) return makes[id] end,
	})
end

---------------------------------------------------------------------------
-- Shopping list
---------------------------------------------------------------------------
-- From a plan: per item, how many come from bags, earlier crafts, crafting, vendors, the auction
-- house or farming, and the highest auction price worth paying (above it another recipe wins).
function Planner.Shopping(ctx, plan, margin)
	margin = margin or 0.2
	local items, order = {}, {}
	for si, st in ipairs(plan.steps) do
		local stepAH = {}
		for _, l in ipairs(st.reagents) do
			local it = items[l.id]
			if not it then
				local I = ctx:Info(l.id)
				it = { id = l.id, first = si, need = 0, owned = 0, made = 0, craft = 0, ah = 0, ahCost = 0,
					vendor = 0, vendorCost = 0, gather = 0, estimate = 0, bags = I.bags or I.owned or 0,
					bank = (I.owned or 0) - (I.bags or I.owned or 0), price = I.ah, vendorInfo = I.vendor, maxPrice = huge }
				items[l.id] = it
				order[#order + 1] = it
			end
			local k, n = l.kind, l.n
			if k == "craft" then it.craft = it.craft + n
			else
				it.need = it.need + n
				if k == "owned" then it.owned = it.owned + n
				elseif k == "made" then it.made = it.made + n
				elseif k == "vendor" then it.vendor = it.vendor + n; it.vendorCost = it.vendorCost + n * l.unit
				elseif k == "ah" or k == "ahdeep" then
					it.ah = it.ah + n; it.ahCost = it.ahCost + n * l.unit
					stepAH[l.id] = (stepAH[l.id] or 0) + n
				elseif k == "gather" then it.gather = it.gather + n
				elseif k == "estimate" then it.estimate = it.estimate + n
				end
			end
		end
		for id, q in pairs(stepAH) do
			local it = items[id]
			local unit = it.price and it.price.price or 0
			local cap
			if st.slack and q > 0 then cap = unit + st.slack / q else cap = unit * (1 + margin) end
			if cap < it.maxPrice then it.maxPrice = cap end
		end
	end
	for _, it in ipairs(order) do
		if it.maxPrice == huge then it.maxPrice = nil end
	end
	table.sort(order, function(a, b)
		if a.first ~= b.first then return a.first < b.first end
		return a.id < b.id
	end)
	return order
end

---------------------------------------------------------------------------
-- Running
---------------------------------------------------------------------------
function Planner:Request(reason, delay)
	self.dirty = reason or true
	if self.timer then return end
	self.timer = true
	local after = _G.C_Timer and _G.C_Timer.After
	local fire = function()
		self.timer = nil
		self:Run()
	end
	if after then after(delay or 0.5, fire) else fire() end
end

function Planner:Run()
	if not ns:EnsureData() then return end
	local prof = self:Profession()
	if not prof then
		self.result = { status = "noprof" }
		ns:Refresh()
		return
	end
	local rank, maxRank = self:Skill(prof)
	local target = ns.db.settings.target or 300
	if not rank then
		self.result = { status = "noskill", prof = prof }
		ns:Refresh()
		return
	end
	if rank >= target then
		self.result = { status = "done", prof = prof, rank = rank, target = target }
		ns:Refresh()
		return
	end
	self.version = self.version + 1
	local version = self.version
	self.computing = true
	ns:Refresh()
	local S = ns.Scheduler
	local Y = S.Yield
	S:Start("plan", function()
		local ctx = self:BuildContext(Y)
		local known = ns.char.known[prof] or {}
		-- Copy first: a scan may add recipes while this job waits for the next frame.
		local all = {}
		for key, rec in pairs(ns.Data:Recipes(prof)) do all[#all + 1] = { key, rec } end
		local recipes = {}
		for _, kr in ipairs(all) do
			local key, rec = kr[1], kr[2]
			local r = recipeFor(prof, key, rec, known)
			if r then
				recipes[#recipes + 1] = r
				-- Prices are read here, a few items per slice, not in the middle of the optimizer.
				for _, g in ipairs(r.reagents) do ctx:Info(g.id); Y() end
				if r.item then ctx:Info(r.item) end
				if r.recipeItem then ctx:Info(r.recipeItem) end
				Y()
			end
		end
		local cands = Optimizer.Prepare(ctx, recipes, target, Y)
		Y()
		local plans = {}
		for _, mode in ipairs(Planner.MODES) do
			plans[mode] = Optimizer.Run(ctx, { from = rank, to = target, mode = mode, cands = cands, yield = Y })
			Y()
		end
		local tiers = Model.Tiers(ns.Data:Tiers(prof))
		local training, trainCost = {}, 0
		local level = ns.Num(ns.Call(_G.UnitLevel, "player")) or 0
		for _, t in ipairs(Model.TrainingNeeded(rank, maxRank or rank, target, tiers)) do
			t.blocked = level < (t.tier.level or 0)
			training[#training + 1] = t
			trainCost = trainCost + (t.tier.cost or 0)
		end
		local shopping = {}
		for _, mode in ipairs(Planner.MODES) do
			shopping[mode] = Planner.Shopping(ctx, plans[mode], ns.db.settings.maxPriceMargin)
			Y()
		end
		if version ~= self.version then return end
		self.result = {
			status = "ok", prof = prof, rank = rank, maxRank = maxRank, target = target,
			plans = plans, shopping = shopping, training = training, trainCost = trainCost,
			ctx = ctx, recipes = #recipes, time = ns.Now(), sources = ns.Prices:Available(),
		}
	end, function(ok)
		self.computing = false
		if ok and self.result and self.result.status == "ok" then
			ns.Tracker:OnPlan(self.result)
		end
		ns:Refresh()
	end)
end

-- Step the player is on, in the selected plan.
function Planner:CurrentStep(plan, rank)
	if not plan then return nil end
	for i, st in ipairs(plan.steps) do
		if rank >= st.from and rank < st.to then return i, st end
	end
	return plan.steps[1] and 1 or nil, plan.steps[1]
end

-- Reagent use of an item in the selected plan (for tooltips).
function Planner:ItemUse(id)
	local r = self.result
	if not r or r.status ~= "ok" then return nil end
	for _, it in ipairs(r.shopping[ns.db.settings.mode or "cheap"] or {}) do
		if it.id == id then return it, r.ctx:Info(id) end
	end
end

return Planner
