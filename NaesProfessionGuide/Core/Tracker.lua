-- Tracker: planned spending versus real spending.
-- Real spending is what the player paid for items of the shopping list (merchant purchases,
-- auction buyouts/bids) and for recipes and training at a trainer. It watches the game's own
-- purchase functions with hooksecurefunc (read-only: it never calls them).
local _, ns = ...
local Tracker = {}
ns.Tracker = Tracker

local function track()
	local prof = ns.Planner:Profession()
	return prof and ns.char.track[prof], prof
end

-- Planned spending of a plan: reagents bought (vendor, auction house), recipes, training.
function Tracker.PlannedSpend(plan)
	local out = {}
	for _, st in ipairs(plan.steps) do
		local buy = 0
		for _, l in ipairs(st.reagents) do
			if l.kind == "vendor" or l.kind == "ah" or l.kind == "ahdeep" then buy = buy + l.n * l.unit end
		end
		out[#out + 1] = { from = st.from, to = st.to, spend = buy + (st.acq or 0) }
	end
	return out
end

-- Called after each plan: starts tracking the first time a profession gets a plan.
function Tracker:OnPlan(result)
	local t = ns.char.track[result.prof]
	if t and t.target == result.target then return end
	local plan = result.plans[ns.db.settings.mode or "cheap"]
	ns.char.track[result.prof] = {
		start = ns.Now(), startSkill = result.rank, target = result.target,
		steps = Tracker.PlannedSpend(plan), training = result.trainCost or 0,
		spent = 0, vendor = 0, ah = 0, trainer = 0, items = {},
	}
end

function Tracker:Reset()
	local _, prof = track()
	if prof then ns.char.track[prof] = nil end
	ns.Planner:Request("reset", 0.1)
end

-- Planned spending up to the current skill (steps prorated by points done).
function Tracker:Planned(rank)
	local t = track()
	if not t then return nil end
	local sum = 0
	for _, s in ipairs(t.steps) do
		if rank >= s.to then sum = sum + s.spend
		elseif rank > s.from then sum = sum + s.spend * (rank - s.from) / (s.to - s.from) end
	end
	return sum, t
end

local function wanted(id)
	return id and ns.Planner:ItemUse(id) ~= nil
end

local function spend(kind, amount, id, n)
	local t = track()
	if not t or not amount or amount <= 0 then return end
	t.spent = t.spent + amount
	t[kind] = (t[kind] or 0) + amount
	if id then t.items[id] = (t.items[id] or 0) + (n or 1) end
	ns:Refresh()
end

function Tracker:Attach()
	if not _G.hooksecurefunc then return end
	if _G.BuyMerchantItem then
		_G.hooksecurefunc("BuyMerchantItem", function(index, quantity)
			local id = ns.ItemIDFromLink(ns.Call(_G.GetMerchantItemLink, index))
			if not wanted(id) then return end
			local _, _, price, stack = ns.Call(_G.GetMerchantItemInfo, index)
			price, stack = ns.Num(price), ns.Num(stack) or 1
			quantity = ns.Num(quantity) or stack
			if price then spend("vendor", price * quantity / math.max(stack, 1), id, quantity) end
		end)
	end
	if _G.PlaceAuctionBid then
		_G.hooksecurefunc("PlaceAuctionBid", function(listType, index, bid)
			local id = ns.ItemIDFromLink(ns.Call(_G.GetAuctionItemLink, listType, index))
			if not wanted(id) then return end
			local _, _, count = ns.Call(_G.GetAuctionItemInfo, listType, index)
			spend("ah", ns.Num(bid), id, ns.Num(count) or 1)
		end)
	end
	if _G.BuyTrainerService then
		_G.hooksecurefunc("BuyTrainerService", function(index)
			local _, prof = track()
			if not prof then return end
			local P = ns.Professions
			local skillName = ns.Call(_G.GetTrainerServiceSkillReq, index)
			local name = ns.Call(_G.GetTrainerServiceInfo, index)
			local a, b = P.KeyFromName(skillName), P.KeyFromName(name)
			local mine = { [prof] = true, [P.SkillKey(prof)] = true }
			if not (mine[a] or mine[b]) then return end
			spend("trainer", ns.Num(ns.Call(_G.GetTrainerServiceCost, index)))
		end)
	end
end

return Tracker
