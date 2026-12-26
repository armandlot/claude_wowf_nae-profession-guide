-- Skill-up model, recipe choice, limited stocks, resale. Run: lua5.1 tests/run.lua
local H = require("harness")

local function core()
	local ns = {}
	H.load(ns, "NaesProfessionGuide/Core/Util.lua")
	H.load(ns, "NaesProfessionGuide/Core/Model.lua")
	H.load(ns, "NaesProfessionGuide/Core/Costs.lua")
	H.load(ns, "NaesProfessionGuide/Core/Optimizer.lua")
	H.load(ns, "NaesProfessionGuide/Core/Scheduler.lua")
	return ns
end

-- A tiny world: items with prices, recipes with thresholds.
local function world(ns, items, settings, craftFor)
	return ns.Costs.NewContext({
		settings = settings or {},
		faction = "Alliance",
		info = function(id)
			local i = items[id]
			if not i then return {} end
			local copy = {}
			for k, v in pairs(i) do copy[k] = v end
			return copy
		end,
		craftFor = craftFor,
	})
end

local function recipe(key, item, reagents, th, known, sources, made)
	return {
		key = key, name = key, item = item, madeAvg = made or 1, reagents = reagents,
		th = th, known = known ~= false, sources = sources or {},
	}
end

local function plan(ns, ctx, recipes, from, to, mode)
	local cands = ns.Optimizer.Prepare(ctx, recipes, to)
	return ns.Optimizer.Run(ctx, { from = from, to = to, mode = mode or "cheap", cands = cands })
end

local TH = function(o, y, g, x) return { orange = o, yellow = y, green = g, grey = x } end

---------------------------------------------------------------------------
H.suite("skill-up model")
---------------------------------------------------------------------------
H.test("chance by colour", function()
	local ns = core()
	local th = TH(1, 25, 37, 50)
	H.eq(ns.Model.Chance(0, th), 0, "red")
	H.eq(ns.Model.Chance(10, th), 1, "orange")
	H.eq(ns.Model.Chance(25, th), 1, "first yellow point")
	H.near(ns.Model.Chance(30, th), 0.8, 1e-9, "(50-30)/(50-25)")
	H.near(ns.Model.Chance(49, th), 0.04, 1e-9)
	H.eq(ns.Model.Chance(50, th), 0, "grey")
	H.eq(ns.Model.Color(30, th), "yellow")
	H.eq(ns.Model.Color(40, th), "green")
	H.eq(ns.Model.Color(55, th), "grey")
end)

H.test("expected crafts per point and between two skills", function()
	local ns = core()
	local th = TH(1, 25, 37, 50)
	H.near(ns.Model.ExpectedCrafts(30, th), 1.25, 1e-9)
	H.eq(ns.Model.ExpectedCrafts(50, th), math.huge)
	H.near(ns.Model.CraftsBetween(th, 1, 25), 24, 1e-9)
	-- 25..49: sum of 25/(50-s)
	local expected = 0
	for s = 25, 49 do expected = expected + 25 / (50 - s) end
	H.near(ns.Model.CraftsBetween(th, 25, 50), expected, 1e-9)
	local cum = ns.Model.Cumulative(th, 300)
	H.near(cum[50] - cum[25], expected, 1e-9, "prefix sums")
end)

H.test("thresholds learned from the trade skill window", function()
	local ns = core()
	local sk = { learn = 100 }
	local est = ns.Model.Resolve(sk)
	H.truthy(est.estimated, "estimated before any observation")
	H.eq(est.yellow, 125)
	ns.Model.Observe(sk, 110, "orange")
	ns.Model.Observe(sk, 111, "yellow") -- yellow is now exactly 111
	ns.Model.Observe(sk, 118, "green")
	ns.Model.Observe(sk, 117, "yellow")
	ns.Model.Observe(sk, 129, "green")
	ns.Model.Observe(sk, 130, "grey")
	local th = ns.Model.Resolve(sk)
	H.eq(th.yellow, 111)
	H.eq(th.green, 118)
	H.eq(th.grey, 130)
	H.eq(th.estimated, false)
end)

H.test("training tiers needed", function()
	local ns = core()
	local tiers = ns.Model.Tiers({ [3] = { cost = 12345, level = 20 } })
	H.eq(tiers[3].cost, 12345, "value read at the trainer wins")
	local need = ns.Model.TrainingNeeded(60, 75, 300, tiers)
	H.eq(#need, 3)
	H.eq(need[1].tier.key, "JOURNEYMAN")
	H.eq(need[1].atSkill, 60)
	H.eq(need[2].atSkill, 125)
	H.eq(#ns.Model.TrainingNeeded(60, 150, 150, tiers), 0)
end)

---------------------------------------------------------------------------
H.suite("recipe choice")
---------------------------------------------------------------------------
H.test("cheapest recipe per point wins", function()
	local ns = core()
	local ctx = world(ns, { [1] = { vendor = { price = 10 } }, [2] = { vendor = { price = 5 } } })
	local p = plan(ns, ctx, {
		recipe("A", 101, { { id = 1, count = 1 } }, TH(1, 40, 50, 60)),
		recipe("B", 102, { { id = 2, count = 1 } }, TH(1, 40, 50, 60)),
	}, 1, 30)
	H.truthy(p.complete)
	H.eq(#p.steps, 1)
	H.eq(p.steps[1].key, "B")
	H.near(p.totals.gross, 29 * 5, 1e-6)
	H.eq(p.steps[1].craftsN, 29)
end)

H.test("yellow recipe costs more crafts than an orange one", function()
	local ns = core()
	local ctx = world(ns, { [1] = { vendor = { price = 10 } }, [2] = { vendor = { price = 9 } } })
	-- B is cheaper per craft but yellow (1 point in 2 crafts on average): A wins.
	local p = plan(ns, ctx, {
		recipe("A", 101, { { id = 1, count = 1 } }, TH(1, 60, 70, 80)),
		recipe("B", 102, { { id = 2, count = 1 } }, TH(1, 10, 20, 30)),
	}, 20, 25)
	H.eq(p.steps[1].key, "A")
end)

H.test("recipe cost is paid once and weighed against the savings", function()
	local ns = core()
	local items = { [1] = { vendor = { price = 10 } }, [2] = { vendor = { price = 2 } } }
	local recipes = {
		recipe("Known", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)),
		recipe("Trainer", 102, { { id = 2, count = 1 } }, TH(1, 90, 95, 100), false,
			{ trainer = { cost = 300, npc = "Trainer", zone = "Town" } }),
	}
	-- 10 points: 10x10 = 100 < 300 + 10x2
	local short = plan(ns, world(ns, items), recipes, 1, 11)
	H.eq(short.steps[1].key, "Known")
	-- 80 points: 800 > 300 + 160
	local long = plan(ns, world(ns, items), recipes, 1, 81)
	H.eq(#long.steps, 1)
	H.eq(long.steps[1].key, "Trainer")
	H.eq(long.totals.acq, 300)
	H.eq(long.steps[1].acqChoice.kind, "trainer")
end)

H.test("hard recipes: penalized, excluded or allowed", function()
	local ns = core()
	local items = { [1] = { vendor = { price = 10 } }, [2] = { vendor = { price = 1 } } }
	local recipes = {
		recipe("Known", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)),
		recipe("Drop", 102, { { id = 2, count = 1 } }, TH(1, 90, 95, 100), false,
			{ drops = { { npc = "Ogre", zone = "Hills" } } }),
	}
	local p = plan(ns, world(ns, items, { hardMode = "exclude" }), recipes, 1, 51)
	H.eq(p.steps[1].key, "Known")
	p = plan(ns, world(ns, items, { hardMode = "allow" }), recipes, 1, 51)
	H.eq(p.steps[1].key, "Drop")
	H.truthy(p.steps[1].acqChoice.hard)
	p = plan(ns, world(ns, items, { hardMode = "penalize", hardPenalty = 1000 }), recipes, 1, 51)
	H.eq(p.steps[1].key, "Known", "50 x 9 saved < 1000 penalty")
end)

H.test("vendor recipe of the other faction is not counted", function()
	local ns = core()
	local items = { [1] = { vendor = { price = 10 } }, [2] = { vendor = { price = 1 } } }
	local recipes = {
		recipe("Known", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)),
		recipe("Horde", 102, { { id = 2, count = 1 } }, TH(1, 90, 95, 100), false,
			{ vendors = { { price = 5, faction = "Horde", npc = "Vendor" } } }),
	}
	local p = plan(ns, world(ns, items, { hardMode = "exclude" }), recipes, 1, 51)
	H.eq(p.steps[1].key, "Known")
end)

H.test("fast plan minimizes crafts, not gold", function()
	local ns = core()
	local items = { [1] = { vendor = { price = 100 } }, [2] = { vendor = { price = 1 } } }
	local recipes = {
		recipe("Orange", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)),
		recipe("Yellow", 102, { { id = 2, count = 1 } }, TH(1, 2, 20, 40)),
	}
	local cheap = plan(ns, world(ns, items), recipes, 10, 20, "cheap")
	local fast = plan(ns, world(ns, items), recipes, 10, 20, "fast")
	H.eq(cheap.steps[1].key, "Yellow")
	H.eq(fast.steps[1].key, "Orange")
	H.truthy(fast.totals.crafts < cheap.totals.crafts)
end)

H.test("no recipe beyond a skill: plan stops there", function()
	local ns = core()
	local ctx = world(ns, { [1] = { vendor = { price = 10 } } })
	local p = plan(ns, ctx, { recipe("A", 101, { { id = 1, count = 1 } }, TH(1, 20, 30, 40)) }, 1, 75)
	H.eq(p.complete, false)
	H.eq(p.reached, 40)
end)

---------------------------------------------------------------------------
H.suite("limited stocks")
---------------------------------------------------------------------------
H.test("auction quantity caps the cheap source", function()
	local ns = core()
	local ctx = world(ns, { [1] = { ah = { price = 10, qty = 20, source = "TSM" }, vendor = { price = 50 } } })
	local L = ns.Costs.NewLedger()
	H.eq(ns.Costs.Supply(ctx, L, 1, 20), 200)
	H.eq(ns.Costs.Supply(ctx, L, 1, 200), 20 * 10 + 180 * 50, "180 units at the vendor, not 200 at 10")
	local ctx2 = world(ns, { [1] = { ah = { price = 10, qty = 20 } } })
	H.eq(ns.Costs.Supply(ctx2, ns.Costs.NewLedger(), 1, 200), math.huge, "no other source: not feasible")
end)

H.test("unknown auction quantity: assumed depth then a premium", function()
	local ns = core()
	local ctx = world(ns, { [1] = { ah = { price = 10 } } }, { unknownDepth = 10, depthPremium = 0.5 })
	H.eq(ns.Costs.Supply(ctx, ns.Costs.NewLedger(), 1, 30), 10 * 10 + 20 * 15)
end)

H.test("stock used by one step is gone for the next", function()
	local ns = core()
	-- Cheap reagent: 20 on the auction house. Other recipe: vendor reagent at 3.
	local ctx = world(ns, {
		[1] = { ah = { price = 1, qty = 20, source = "TSM" } },
		[2] = { vendor = { price = 3 } },
	})
	local p = plan(ns, ctx, {
		recipe("Scarce", 101, { { id = 1, count = 1 } }, TH(1, 200, 210, 220)),
		recipe("Plenty", 102, { { id = 2, count = 1 } }, TH(1, 200, 210, 220)),
	}, 1, 61)
	H.truthy(p.complete)
	local used = 0
	for _, st in ipairs(p.steps) do
		for _, l in ipairs(st.reagents) do if l.id == 1 then used = used + l.n end end
	end
	H.near(used, 20, 1e-6, "all 20 cheap units used, never more")
	H.near(p.totals.gross, 20 * 1 + 40 * 3, 1e-6)
end)

H.test("items in bags are free and counted once", function()
	local ns = core()
	local ctx = world(ns, { [1] = { owned = 5, vendor = { price = 10 } } })
	local L = ns.Costs.NewLedger()
	local rec = {}
	H.eq(ns.Costs.Supply(ctx, L, 1, 8, rec), 30)
	H.eq(ns.Costs.Supply(ctx, L, 1, 2), 20, "bag units already used")
	local off = world(ns, { [1] = { owned = 5, vendor = { price = 10 } } }, { useOwned = false })
	H.eq(ns.Costs.Supply(off, ns.Costs.NewLedger(), 1, 8), 80)
end)

H.test("intermediate crafted reagent (bars, bolts) when cheaper", function()
	local ns = core()
	-- bolt (3) = 2 x cloth (4); bolt on AH at 30, cloth at 5 -> crafting costs 10
	local bolt = recipe("Bolt", 3, { { id = 4, count = 2 } }, TH(1, 25, 37, 50))
	local ctx = world(ns, { [3] = { ah = { price = 30, qty = 100 } }, [4] = { ah = { price = 5, qty = 100 } } },
		nil, function(id) if id == 3 then return bolt end end)
	H.eq(ns.Costs.Supply(ctx, ns.Costs.NewLedger(), 3, 10), 100)
end)

H.test("gathering yourself at a gold-per-hour value", function()
	local ns = core()
	local items = { [1] = { ah = { price = 100, qty = 100 }, gatherRate = 60 } }
	local on = world(ns, items, { gather = true, goldPerHour = 3000 })
	H.eq(ns.Costs.Supply(on, ns.Costs.NewLedger(), 1, 10), 500, "3000 / 60 = 50 per unit")
	local off = world(ns, items)
	H.eq(ns.Costs.Supply(off, ns.Costs.NewLedger(), 1, 10), 1000)
end)

---------------------------------------------------------------------------
H.suite("resale")
---------------------------------------------------------------------------
H.test("auction value: (price - 5 % - deposit) x sell rate", function()
	local ns = core()
	local ctx = world(ns, { [9] = { ah = { price = 1000 }, vsell = 100, market = { sellRate = 0.5, soldPerDay = 2 } } },
		{ depositRate = 0.15, ahCut = 0.05, horizonDays = 7 })
	local unit, cap = ns.Costs.AuctionUnitValue(ctx, 9)
	H.near(unit, (1000 * 0.95 - 15) * 0.5, 1e-9)
	H.eq(cap, 14)
end)

H.test("sales per day cap the auction part, the rest goes to the merchant", function()
	local ns = core()
	local ctx = world(ns, { [9] = { ah = { price = 1000 }, vsell = 100, market = { sellRate = 1, soldPerDay = 1 } } },
		{ depositRate = 0, horizonDays = 5 })
	local L = ns.Costs.NewLedger()
	local rec = {}
	local v = ns.Costs.Resale(ctx, L, 9, 8, rec)
	H.near(v, 5 * 950 + 3 * 100, 1e-9)
	H.eq(rec.ah, 5)
	H.eq(ns.Costs.Resale(ctx, L, 9, 2), 200, "cap already used by the first batch")
end)

H.test("merchant price when the auction house pays less", function()
	local ns = core()
	local ctx = world(ns, { [9] = { ah = { price = 110 }, vsell = 100, market = { sellRate = 0.3, soldPerDay = 10 } } })
	H.eq(ns.Costs.Resale(ctx, ns.Costs.NewLedger(), 9, 4), 400)
end)

H.test("net cost = reagents - expected resale", function()
	local ns = core()
	local ctx = world(ns, { [1] = { vendor = { price = 100 } }, [101] = { vsell = 30 } })
	local p = plan(ns, ctx, { recipe("A", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)) }, 1, 11)
	H.near(p.totals.gross, 1000, 1e-9)
	H.near(p.totals.resale, 300, 1e-9)
	H.near(p.totals.net, 700, 1e-9)
	local nr = plan(ns, ctx, { recipe("A", 101, { { id = 1, count = 1 } }, TH(1, 90, 95, 100)) }, 1, 11, "noresale")
	H.near(nr.totals.net, 1000, 1e-9)
end)

H.test("a product kept for a later step instead of being bought", function()
	local ns = core()
	-- Bolt (3): 2 cloth (4) at 5 each, sells to merchant for 1. Shirt uses 1 bolt.
	-- Bolt on the auction house: 50. Making bolts first then shirts is cheaper.
	local items = {
		[3] = { ah = { price = 50, qty = 100 }, vsell = 1 },
		[4] = { vendor = { price = 5 } },
		[5] = { vsell = 0 },
	}
	local ctx = world(ns, items)
	local p = plan(ns, ctx, {
		recipe("Bolt", 3, { { id = 4, count = 2 } }, TH(1, 10, 15, 20)),
		recipe("Shirt", 5, { { id = 3, count = 1 } }, TH(10, 40, 45, 50)),
	}, 1, 20)
	H.truthy(p.complete)
	local usedMade = 0
	for _, st in ipairs(p.steps) do
		for _, l in ipairs(st.reagents) do
			if l.id == 3 and l.kind == "made" then usedMade = usedMade + l.n end
			H.truthy(not (l.id == 3 and (l.kind == "ah" or l.kind == "ahdeep")), "no bolt bought at 50")
		end
	end
	H.truthy(usedMade > 0, "bolts made earlier were used")
end)

---------------------------------------------------------------------------
H.suite("background work")
---------------------------------------------------------------------------
H.test("jobs yield within the frame budget", function()
	local ns = core()
	local S = ns.Scheduler
	local fakeNow = 0
	ns.ClockMs = function() return fakeNow end
	local steps = 0
	S:Start("t", function()
		for _ = 1, 100 do
			fakeNow = fakeNow + 1 -- each unit of work costs 1 ms
			steps = steps + 1
			S.Yield()
		end
	end)
	local frames = S:RunAll(1000) + 1
	H.eq(steps, 100)
	H.truthy(S.stats.maxSlice <= S.budgetMs, "slice above budget: " .. S.stats.maxSlice)
	H.eq(S.stats.overruns, 0)
	H.truthy(frames >= 25, "work spread over frames")
end)

H.test("a full plan runs in short slices (4 ms budget, 16 ms limit)", function()
	local ns = core()
	local items, recipes = {}, {}
	for i = 1, 60 do
		items[i] = { ah = { price = 10 + i, qty = 50 }, vendor = (i % 3 == 0) and { price = 40 + i } or nil }
		local o = (i * 5) % 280 + 1
		recipes[#recipes + 1] = recipe("R" .. i, 1000 + i, { { id = i, count = 1 + i % 3 }, { id = (i % 60) + 1, count = 1 } },
			TH(o, o + 20, o + 30, o + 40))
	end
	local ctx = world(ns, items)
	local S = ns.Scheduler
	S:ResetStats()
	local result
	S:Start("plan", function()
		local cands = ns.Optimizer.Prepare(ctx, recipes, 300)
		result = ns.Optimizer.Run(ctx, { from = 1, to = 300, mode = "cheap", cands = cands, yield = S.Yield })
	end)
	S:RunAll(100000)
	H.truthy(result and result.complete, "plan done")
	H.truthy(S.stats.maxSlice < 16, string.format("max slice %.2f ms", S.stats.maxSlice))
	io.write(string.format("       %d frames, max slice %.2f ms, work %.0f ms\n",
		S.stats.frames, S.stats.maxSlice, S.stats.lastJobs.plan.work))
end)

return H
