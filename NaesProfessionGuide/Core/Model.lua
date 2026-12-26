-- Skill-up model: recipe colours, chance of a point, expected crafts, training tiers.
-- Pure logic (no game API), tested offline in tests/test_model.lua.
local _, ns = ...
local Model = {}
ns.Model = Model

local huge, max, min, floor = math.huge, math.max, math.min, math.floor

-- Colours as given by the trade skill API ("optimal" = orange, "medium" = yellow,
-- "easy" = green, "trivial" = grey).
Model.API_COLOR = { optimal = "orange", medium = "yellow", easy = "green", trivial = "grey", difficult = "red" }

-- Training tiers. cap = highest skill the tier allows, skillReq = skill needed to train it.
-- cost (copper) and level are defaults only: the values read at a trainer replace them
-- (Data store: tiers[profession][index]).
Model.TIERS = {
	{ key = "APPRENTICE", cap = 75,  skillReq = 0,   level = 5,  cost = 10 },
	{ key = "JOURNEYMAN", cap = 150, skillReq = 50,  level = 10, cost = 500 },
	{ key = "EXPERT",     cap = 225, skillReq = 125, level = 20, cost = 10000 },
	{ key = "ARTISAN",    cap = 300, skillReq = 200, level = 35, cost = 50000 },
}

-- Offsets used only while a threshold has not been narrowed down by what the
-- player's own trade skill window showed (see Model.Observe). Flagged as estimated.
Model.DEFAULT_OFFSETS = { yellow = 25, green = 37, grey = 50 }

---------------------------------------------------------------------------
-- Colour and chance
---------------------------------------------------------------------------
-- th = { orange =, yellow =, green =, grey = }
function Model.Color(skill, th)
	if skill < th.orange then return "red" end
	if skill < th.yellow then return "orange" end
	if skill < th.green then return "yellow" end
	if skill < th.grey then return "green" end
	return "grey"
end

-- Chance that one craft gives a point.
-- orange: 1; between yellow and grey: (grey - skill) / (grey - yellow); grey: 0.
function Model.Chance(skill, th)
	if skill < th.orange then return 0 end
	if skill < th.yellow then return 1 end
	if skill >= th.grey then return 0 end
	local span = th.grey - th.yellow
	if span <= 0 then return 0 end
	return (th.grey - skill) / span
end

-- Expected number of crafts to gain the point from `skill` to `skill + 1`.
function Model.ExpectedCrafts(skill, th)
	local p = Model.Chance(skill, th)
	if p <= 0 then return huge end
	return 1 / p
end

-- Expected crafts from `from` to `to` (to > from). huge if some point is unreachable.
function Model.CraftsBetween(th, from, to)
	local total = 0
	for s = from, to - 1 do
		local e = Model.ExpectedCrafts(s, th)
		if e == huge then return huge end
		total = total + e
	end
	return total
end

-- Prefix sums of expected crafts, cum[s] = crafts needed from th.orange to s.
-- Lets the optimizer price any segment in O(1).
function Model.Cumulative(th, upTo)
	local cum, total = {}, 0
	local last = min(upTo, th.grey)
	cum[th.orange] = 0
	for s = th.orange, last - 1 do
		total = total + Model.ExpectedCrafts(s, th)
		cum[s + 1] = total
	end
	return cum, last
end

---------------------------------------------------------------------------
-- Thresholds learned from the game
---------------------------------------------------------------------------
-- sk = { learn = n (from trainer / recipe item), learnObs = lowest skill seen,
--        yLo, yHi, gLo, gHi, xLo, xHi } : bounds for yellow, green and grey (x).
local function lower(sk, k, v) if sk[k] == nil or v > sk[k] then sk[k] = v end end
local function upper(sk, k, v) if sk[k] == nil or v < sk[k] then sk[k] = v end end

-- A contradiction (data from another client build): keep the bound just observed.
local function fixBounds(sk, lo, hi, keepLo)
	if sk[lo] and sk[hi] and sk[lo] > sk[hi] then
		if keepLo then sk[hi] = nil else sk[lo] = nil end
	end
end

-- Record that the recipe showed `color` at `skill`.
function Model.Observe(sk, skill, color)
	if type(skill) ~= "number" then return sk end
	if sk.learnObs == nil or skill < sk.learnObs then sk.learnObs = skill end
	if color == "orange" then
		lower(sk, "yLo", skill + 1); lower(sk, "gLo", skill + 1); lower(sk, "xLo", skill + 1)
		fixBounds(sk, "yLo", "yHi", true); fixBounds(sk, "gLo", "gHi", true); fixBounds(sk, "xLo", "xHi", true)
	elseif color == "yellow" then
		upper(sk, "yHi", skill)
		lower(sk, "gLo", skill + 1); lower(sk, "xLo", skill + 1)
		fixBounds(sk, "yLo", "yHi", false); fixBounds(sk, "gLo", "gHi", true); fixBounds(sk, "xLo", "xHi", true)
	elseif color == "green" then
		upper(sk, "yHi", skill); upper(sk, "gHi", skill)
		lower(sk, "xLo", skill + 1)
		fixBounds(sk, "yLo", "yHi", false); fixBounds(sk, "gLo", "gHi", false); fixBounds(sk, "xLo", "xHi", true)
	elseif color == "grey" then
		upper(sk, "yHi", skill); upper(sk, "gHi", skill); upper(sk, "xHi", skill)
		fixBounds(sk, "yLo", "yHi", false); fixBounds(sk, "gLo", "gHi", false); fixBounds(sk, "xLo", "xHi", false)
	end
	return sk
end

local function clamp(v, lo, hi)
	if lo and v < lo then v = lo end
	if hi and v > hi then v = hi end
	return v
end

-- Thresholds to plan with. estimated = true while any of them is not pinned down.
function Model.Resolve(sk)
	sk = sk or {}
	local learn = sk.learn or sk.learnObs or 1
	local off = Model.DEFAULT_OFFSETS
	local y = clamp(learn + off.yellow, sk.yLo, sk.yHi)
	local g = clamp(learn + off.green, sk.gLo, sk.gHi)
	local x = clamp(learn + off.grey, sk.xLo, sk.xHi)
	if y < learn then y = learn end
	if g < y then g = y end
	if x <= y then x = y + 1 end
	if g > x then g = x end
	local exact = sk.learn ~= nil
		and sk.yLo ~= nil and sk.yLo == sk.yHi
		and sk.xLo ~= nil and sk.xLo == sk.xHi
	return { orange = learn, yellow = y, green = g, grey = x, estimated = not exact }
end

---------------------------------------------------------------------------
-- Training
---------------------------------------------------------------------------
-- overrides[i] = { cost =, level = } read at a trainer.
function Model.Tiers(overrides)
	local out = {}
	for i, t in ipairs(Model.TIERS) do
		local o = overrides and overrides[i]
		out[i] = {
			index = i, key = t.key, cap = t.cap, skillReq = t.skillReq,
			cost = (o and o.cost) or t.cost, level = (o and o.level) or t.level,
			fromTrainer = o ~= nil,
		}
	end
	return out
end

-- Tiers to buy to go from `skill` (current max rank `maxRank`) up to `target`.
-- Each entry: { tier, atSkill } where atSkill is the earliest skill it can be trained at.
function Model.TrainingNeeded(skill, maxRank, target, tiers)
	local need = {}
	for _, t in ipairs(tiers) do
		local prevCap = t.index > 1 and tiers[t.index - 1].cap or 0
		if t.cap > (maxRank or 0) and prevCap < target then
			need[#need + 1] = { tier = t, atSkill = max(skill, t.skillReq) }
		end
	end
	return need
end

return Model
