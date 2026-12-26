-- Cost engine: what reagents cost to get, what products are worth, what a recipe costs to obtain.
-- Pure logic working on a "context" (prices and data snapshot) and a "ledger" (what the plan has
-- already bought, used, produced and sold). Tested offline (tests/test_costs.lua).
local _, ns = ...
local Costs = {}
ns.Costs = Costs

local huge, min, max = math.huge, math.min, math.max
local EPS = 1e-9
local MAX_DEPTH = 3

Costs.DEFAULTS = {
	useOwned = true,          -- items in bags and bank cost 0
	resale = true,            -- credit the expected resale of what is crafted
	gather = false,           -- allow farming reagents yourself
	goldPerHour = 500000,     -- value of an hour of farming (copper)
	unknownDepth = 20,        -- AH quantity assumed when the price source does not give one
	depthPremium = 0.5,       -- +50 % beyond that assumed quantity
	ahCut = 0.05,             -- auction house commission
	depositRate = 0.15,       -- deposit = vendor sell price x this
	defaultSellRate = 0.3,    -- chance an auction sells, when no source gives one
	defaultSoldPerDay = 3,    -- units sold per day, when no source gives one
	horizonDays = 7,          -- sales are capped at soldPerDay x horizonDays
	hardMode = "penalize",    -- recipes from drops, quests, reputation: "allow", "penalize", "exclude"
	hardPenalty = 200000,     -- 20 g
	unknownPriceFactor = 0,   -- 0: no AH price = no AH; >0: estimate = vendor sell x factor
}

---------------------------------------------------------------------------
-- Ledger
---------------------------------------------------------------------------
local LEDGER_KEYS = { "own", "ah", "ven", "prod", "prodVal", "prodUsed", "sold", "acq" }

function Costs.NewLedger()
	local L = {}
	for _, k in ipairs(LEDGER_KEYS) do L[k] = {} end
	return L
end

function Costs.CopyLedger(src)
	local L = {}
	for _, k in ipairs(LEDGER_KEYS) do
		local t, s = {}, src[k]
		for key, v in pairs(s) do t[key] = v end
		L[k] = t
	end
	return L
end

local function add(t, k, v) t[k] = (t[k] or 0) + v end

---------------------------------------------------------------------------
-- Context
---------------------------------------------------------------------------
-- source = {
--   settings = {...},
--   info(id)     -> { ah = {price, qty|nil, age|nil, source}, vendor = {price, cap|nil, npc, zone},
--                     vsell = copper, sellPrice = copper|nil, market = {sellRate, soldPerDay}|nil,
--                     owned = n, gatherRate = units/hour|nil }
--   craftFor(id) -> recipe that makes id (known by the player), or nil
--   faction      -> "Alliance" | "Horde"
-- }
function Costs.NewContext(source)
	local ctx = {
		settings = ns.Merge(Costs.DEFAULTS, ns.CopyFlat(source.settings)),
		faction = source.faction,
		_info = source.info,
		_craftFor = source.craftFor,
		cache = {},
	}
	return setmetatable(ctx, { __index = Costs.ContextMethods })
end

Costs.ContextMethods = {}
local C = Costs.ContextMethods

local EMPTY = {}
function C:Info(id)
	local i = self.cache[id]
	if i == nil then
		i = self._info and self._info(id) or EMPTY
		i.owned = i.owned or 0
		i.vsell = i.vsell or 0
		self.cache[id] = i
	end
	return i
end

function C:CraftFor(id)
	return self._craftFor and self._craftFor(id) or nil
end

---------------------------------------------------------------------------
-- Reagent supply: cheapest mix of the ways to get `n` units of an item.
---------------------------------------------------------------------------
-- Scratch arrays, one set per recursion depth, so pricing allocates nothing
-- when it only estimates (it runs thousands of times per plan).
local scratch = {}
for d = 0, MAX_DEPTH + 1 do scratch[d] = { kind = {}, unit = {}, avail = {}, order = {}, n = 0 } end

local function push(s, kind, unit, avail)
	if avail <= EPS or unit == huge then return end
	local i = s.n + 1
	s.n = i
	s.kind[i], s.unit[i], s.avail[i], s.order[i] = kind, unit, avail, i
end

-- Insertion sort of the tier order by unit price (stable, tiny arrays, no closure).
local function sortTiers(s)
	local order, unit = s.order, s.unit
	for i = 2, s.n do
		local v, j = order[i], i - 1
		while j >= 1 and unit[order[j]] > unit[v] do
			order[j + 1] = order[j]
			j = j - 1
		end
		order[j + 1] = v
	end
end

local Supply -- forward declaration (recursive through crafting)

-- Cost of crafting `n` units of `id` from its own reagents.
local function craftCost(ctx, L, recipe, n, rec, depth, visiting)
	local made = recipe.madeAvg or 1
	local crafts = n / made
	local total = 0
	visiting[recipe.item] = true
	for _, r in ipairs(recipe.reagents) do
		local c = Supply(ctx, L, r.id, r.count * crafts, rec, depth + 1, visiting)
		if c == huge then total = huge break end
		total = total + c
	end
	visiting[recipe.item] = nil
	return total
end

-- Returns the cost of `n` units, or huge when they cannot all be had.
-- rec: nil to estimate only; a list to consume from the ledger and record
-- { id, kind, n, unit, npc, zone, source, age } lines.
Supply = function(ctx, L, id, n, rec, depth, visiting)
	if n <= EPS then return 0 end
	depth = depth or 0
	visiting = visiting or {}
	local set = ctx.settings
	local I = ctx:Info(id)
	local s = scratch[depth]
	s.n = 0

	local prod = (L.prod[id] or 0) - (L.prodUsed[id] or 0)
	if prod > EPS then push(s, "made", L.prodVal[id] or 0, prod) end
	if set.useOwned and I.owned > 0 then push(s, "owned", 0, I.owned - (L.own[id] or 0)) end
	local v = I.vendor
	if v and v.price then
		push(s, "vendor", v.price, v.cap and (v.cap - (L.ven[id] or 0)) or huge)
	end
	local ah = I.ah
	if ah and ah.price then
		local used = L.ah[id] or 0
		if ah.qty then
			push(s, "ah", ah.price, ah.qty - used)
		else
			push(s, "ah", ah.price, set.unknownDepth - used)
			push(s, "ahdeep", ah.price * (1 + set.depthPremium), huge)
		end
	elseif set.unknownPriceFactor > 0 and I.vsell > 0 then
		push(s, "estimate", I.vsell * set.unknownPriceFactor, huge)
	end
	if set.gather and I.gatherRate and I.gatherRate > 0 then
		push(s, "gather", set.goldPerHour / I.gatherRate, huge)
	end
	if depth < MAX_DEPTH and not visiting[id] then
		local recipe = ctx:CraftFor(id)
		if recipe then
			-- The scratch of deeper levels is reused by craftCost, ours is not.
			local c = craftCost(ctx, L, recipe, n, nil, depth, visiting)
			if c < huge then push(s, "craft", c / n, huge) end
		end
	end

	sortTiers(s)
	-- Copy the chosen order out of the scratch before consuming: consuming a
	-- "craft" tier recurses, which may reuse deeper scratch levels only.
	local remaining, cost = n, 0
	for k = 1, s.n do
		if remaining <= EPS then break end
		local i = s.order[k]
		local take = min(remaining, s.avail[i])
		local kind, unit = s.kind[i], s.unit[i]
		if rec then
			if kind == "craft" then
				local recipe = ctx:CraftFor(id)
				local sub = craftCost(ctx, L, recipe, take, rec, depth, visiting)
				unit = sub / take
			elseif kind == "made" then add(L.prodUsed, id, take)
			elseif kind == "owned" then add(L.own, id, take)
			elseif kind == "vendor" then add(L.ven, id, take)
			elseif kind == "ah" or kind == "ahdeep" then add(L.ah, id, take)
			end
			rec[#rec + 1] = {
				id = id, kind = kind, n = take, unit = unit, depth = depth,
				npc = kind == "vendor" and v.npc or nil, zone = kind == "vendor" and v.zone or nil,
				source = (kind == "ah" or kind == "ahdeep") and ah.source or nil,
				age = (kind == "ah" or kind == "ahdeep") and ah.age or nil,
			}
		end
		cost = cost + take * unit
		remaining = remaining - take
	end
	if remaining > EPS then return huge end
	return cost
end
Costs.Supply = Supply

---------------------------------------------------------------------------
-- Resale: best of auction house, merchant, or keeping it for a later step.
---------------------------------------------------------------------------
-- Value per unit at the auction house: (price - 5 % - deposit) x sell rate.
function Costs.AuctionUnitValue(ctx, id)
	local set, I = ctx.settings, ctx:Info(id)
	local price = I.sellPrice or (I.ah and I.ah.price)
	if not price then return 0, 0 end
	local m = I.market
	local rate = (m and m.sellRate) or set.defaultSellRate
	local perDay = (m and m.soldPerDay) or set.defaultSoldPerDay
	local deposit = I.vsell * set.depositRate
	local unit = (price * (1 - set.ahCut) - deposit) * rate
	return unit, perDay * set.horizonDays
end

-- Value credited for `n` units of `id` coming out of the crafts.
-- rec: nil to estimate; a table to record { ah =, ahUnit =, vendor =, vendorUnit = } and
-- put the units in the ledger, where later steps can use them as reagents
-- (at the value credited here: using them means not selling them).
function Costs.Resale(ctx, L, id, n, rec, noResale)
	if n <= EPS then return 0 end
	local value, ahN, unitAH, vs = 0, 0, 0, 0
	if not noResale and ctx.settings.resale then
		vs = ctx:Info(id).vsell
		local cap
		unitAH, cap = Costs.AuctionUnitValue(ctx, id)
		if unitAH > vs then
			ahN = max(0, min(n, cap - (L.sold[id] or 0)))
		end
		value = ahN * unitAH + (n - ahN) * vs
	end
	if rec then
		add(L.sold, id, ahN)
		local old, oldVal = L.prod[id] or 0, L.prodVal[id] or 0
		local left = old - (L.prodUsed[id] or 0)
		add(L.prod, id, n)
		-- Average credited value of the units still in hand.
		L.prodVal[id] = (left * oldVal + value) / (left + n)
		rec.ah, rec.ahUnit, rec.vendor, rec.vendorUnit = ahN, unitAH, n - ahN, vs
	end
	return value
end

---------------------------------------------------------------------------
-- A segment: `crafts` crafts of a recipe. Returns net, gross, resale.
---------------------------------------------------------------------------
function Costs.Segment(ctx, L, recipe, crafts, rec, noResale)
	local gross = 0
	local lines = rec and rec.reagents
	for _, r in ipairs(recipe.reagents) do
		local c = Supply(ctx, L, r.id, r.count * crafts, lines, 0, nil)
		if c == huge then return huge, huge, 0 end
		gross = gross + c
	end
	local resale = 0
	if recipe.item then
		resale = Costs.Resale(ctx, L, recipe.item, crafts * (recipe.madeAvg or 1), rec and rec.sale, noResale)
	end
	return gross - resale, gross, resale
end

---------------------------------------------------------------------------
-- Recipe acquisition
---------------------------------------------------------------------------
-- recipe.sources = { trainer = {cost, level, npc, zone}, vendors = { {price, faction, limited, rep, npc, zone} },
--                    item = recipe item id (auction house), drops = {...}, quests = {...} }
-- Returns cost, choice = { kind = "known"|"trainer"|"vendor"|"ah"|"hard", hard = bool, ... }
function Costs.Acquire(ctx, recipe)
	if recipe.known then return 0, { kind = "known" } end
	local set = ctx.settings
	local src = recipe.sources or {}
	local best, choice = huge, nil
	local function consider(cost, c)
		if cost < best then best, choice = cost, c end
	end
	if src.trainer and src.trainer.cost then
		consider(src.trainer.cost, { kind = "trainer", npc = src.trainer.npc, zone = src.trainer.zone, level = src.trainer.level })
	end
	local hard = {}
	for _, v in ipairs(src.vendors or EMPTY) do
		local factionOk = (v.faction == nil or v.faction == "Neutral" or v.faction == ctx.faction)
		if v.rep then
			hard[#hard + 1] = { kind = "rep", npc = v.npc, zone = v.zone, price = v.price }
		elseif factionOk and v.price then
			consider(v.price, { kind = "vendor", npc = v.npc, zone = v.zone, limited = v.limited, faction = v.faction })
		end
	end
	if src.item then
		local I = ctx:Info(src.item)
		if I.ah and I.ah.price and (I.ah.qty == nil or I.ah.qty > 0) then
			consider(I.ah.price, { kind = "ah", item = src.item, source = I.ah.source, age = I.ah.age })
		end
	end
	for _, d in ipairs(src.drops or EMPTY) do hard[#hard + 1] = { kind = "drop", npc = d.npc, zone = d.zone } end
	for _, q in ipairs(src.quests or EMPTY) do hard[#hard + 1] = { kind = "quest", quest = q.quest, npc = q.npc, zone = q.zone } end
	if best == huge then
		if #hard == 0 then hard[1] = { kind = "unknown" } end
		if set.hardMode == "exclude" then return huge, { kind = "hard", hard = true, where = hard, excluded = true } end
		local cost = (set.hardMode == "penalize") and set.hardPenalty or 0
		return cost, { kind = "hard", hard = true, where = hard }
	end
	choice.alt = (#hard > 0) and hard or nil
	return best, choice
end

return Costs
