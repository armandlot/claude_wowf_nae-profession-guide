-- The whole addon in a simulated game: locales, scanners, price sources, planner, UI, perf.
local H = require("harness")
local M = require("wowmock")

M.install(_G)

local ns = {}
local dataNs = {}
M.loadAddOn = function(name)
	if name ~= "NaesProfessionGuide_Data" then return false, "MISSING" end
	H.loadToc(dataNs, "NaesProfessionGuide_Data/NaesProfessionGuide_Data.toc", name)
	M.fire("ADDON_LOADED", name)
	return true
end

H.loadToc(ns, "NaesProfessionGuide/NaesProfessionGuide.toc")
M.fire("ADDON_LOADED", "NaesProfessionGuide")
M.fire("PLAYER_LOGIN")
local S = ns.Scheduler

local function run() S:RunAll(100000) end

---------------------------------------------------------------------------
H.suite("locales")
---------------------------------------------------------------------------
local function specs(s)
	local out = {}
	for f in tostring(s):gmatch("%%[%d%.]*[sdf]") do out[#out + 1] = f end
	return table.concat(out, ",")
end

H.test("7 languages, every key, same format specifiers", function()
	local en = ns.locales.enUS
	local codes = { "frFR", "deDE", "esES", "itIT", "ptBR", "ruRU" }
	H.eq(#codes + 1, 7)
	for _, code in ipairs(codes) do
		local t = ns.locales[code]
		H.truthy(t, code .. " missing")
		for k, v in pairs(en) do
			H.truthy(t[k] ~= nil, code .. " lacks " .. k)
			H.eq(specs(t[k]), specs(v), code .. "." .. k)
		end
		for k in pairs(t) do H.truthy(en[k] ~= nil, code .. " has unknown key " .. k) end
	end
end)

H.test("every key used in the code exists in English", function()
	local missing = {}
	local dirs = { "NaesProfessionGuide/Core", "NaesProfessionGuide/UI", "NaesProfessionGuide" }
	for _, d in ipairs(dirs) do
		local p = io.popen('ls "' .. H.root .. "/" .. d .. '"/*.lua 2>/dev/null')
		for file in p:lines() do
			local src = io.open(file):read("*a")
			for k in src:gmatch('L%("([A-Z_][A-Z0-9_]*)"%)') do if not ns.locales.enUS[k] then missing[#missing + 1] = k end end
			for k in src:gmatch('[^%w]L%.([A-Z_][A-Z0-9_]*)') do if not ns.locales.enUS[k] then missing[#missing + 1] = k end end
		end
		p:close()
	end
	for _, m in ipairs({ "CHEAP", "NORESALE", "FAST" }) do
		if not ns.locales.enUS["MODE_" .. m] then missing[#missing + 1] = "MODE_" .. m end
	end
	for _, t in ipairs(ns.Model.TIERS) do
		if not ns.locales.enUS["TIER_" .. t.key] then missing[#missing + 1] = "TIER_" .. t.key end
	end
	H.eq(table.concat(missing, " "), "")
end)

H.test("client language is followed, English as fallback", function()
	ns.SetLocale("frFR")
	H.eq(ns.L.TAB_SHOPPING, "Liste de courses")
	H.eq(ns.FormatMoney(12345, true), "1po 23pa 45pc")
	ns.SetLocale("esMX")
	H.eq(ns.L.MODE_FAST, "Más rápido")
	ns.SetLocale("enUS")
	H.eq(ns.L.NOT_A_KEY, "NOT_A_KEY")
end)

---------------------------------------------------------------------------
H.suite("price sources")
---------------------------------------------------------------------------
H.test("priority TSM > Forever Profiteer > Auctionator, with source and age", function()
	_G.TSM_API = { GetCustomPriceValue = function(src, item)
		if item == "i:1" and src == "DBMinBuyout" then return 100 end
	end, GetAuctionQuantity = function() return 7 end }
	_G.ForeverProfiteer = { Market = { Current = function(item)
		if item == 1 or item == 2 then return 90, 3, 3600 end
	end } }
	_G.Auctionator = { API = { v1 = {
		GetAuctionPriceByItemID = function(_, id) if id <= 3 then return 80 end end,
		GetAuctionAgeByItemID = function() return 2 end,
	} } }
	local r = ns.Prices:AH(1)
	H.eq(r.source, "TSM DBMinBuyout"); H.eq(r.price, 100); H.eq(r.qty, 7); H.eq(r.age, nil)
	r = ns.Prices:AH(2)
	H.eq(r.source, "Forever Profiteer"); H.eq(r.qty, 3); H.eq(r.age, 3600)
	r = ns.Prices:AH(3)
	H.eq(r.source, "Auctionator"); H.eq(r.age, 2 * 86400); H.eq(r.qty, nil)
	H.eq(ns.Prices:AH(4), nil)
end)

H.test("an erroring or secret source is skipped, never fatal", function()
	_G.ForeverProfiteer = { Market = { Current = function() error("internal change") end } }
	local secret = {}
	M.secret[secret] = true
	_G.TSM_API = { GetCustomPriceValue = function() return secret end }
	local r = ns.Prices:AH(2)
	H.eq(r.source, "Auctionator")
	_G.TSM_API, _G.ForeverProfiteer, _G.Auctionator = nil, nil, nil
	H.eq(#ns.Prices:Available(), 0)
end)

---------------------------------------------------------------------------
H.suite("reading the game")
---------------------------------------------------------------------------
M.items = {
	[2589] = { name = "Linen Cloth", sell = 13, count = 10, bagCount = 6 },
	[2996] = { name = "Bolt of Linen Cloth", sell = 25 },
	[2320] = { name = "Coarse Thread", sell = 2 },
	[5001] = { name = "Simple Shirt", sell = 15 },
	[5002] = { name = "Pattern: Fancy Shirt", sell = 100, class = 9, sub = 2 },
	[5003] = { name = "Fancy Shirt", sell = 60 },
	[5004] = { name = "Linen Cloak", sell = 20 },
}
M.skills = { { name = "Tailoring", rank = 1, max = 75 } }
M.trade = { name = "Tailoring", rank = 1, max = 75, recipes = {
	{ name = "Bolt of Linen Cloth", type = "optimal", item = 2996, reagents = { { id = 2589, count = 2 } } },
	{ name = "Simple Shirt", type = "optimal", item = 5001, reagents = { { id = 2996, count = 1 }, { id = 2320, count = 1 } } },
} }

H.test("profession window: recipes, reagents, colour, known", function()
	M.fire("TRADE_SKILL_SHOW")
	run()
	H.truthy(ns.Data, "data addon loaded on demand")
	local r = ns.Data:Recipe("TAILORING", "i:2996")
	H.eq(r.name, "Bolt of Linen Cloth")
	H.eq(r.reagents[1].id, 2589)
	H.eq(r.reagents[1].count, 2)
	H.eq(r.skill.yLo, 2, "orange at 1: yellow is above 1")
	H.truthy(ns.char.known.TAILORING["i:5001"])
	H.eq(ns.char.lastWindow, "TAILORING")
end)

H.test("merchant: reagents, recipe item with tooltip, secret NPC name dropped", function()
	local secretName = "secret-npc"
	M.secret[secretName] = true
	M.npcName, M.npcGUID, M.npcFaction = secretName, "Creature-0-1-0-1-1234-000", nil
	M.tooltips[5002] = { "Pattern: Fancy Shirt", "Requires Tailoring (40)", "Reagents: Bolt of Linen Cloth (2), Coarse Thread" }
	M.merchant = { items = {
		{ id = 2320, price = 10, stack = 1 },
		{ id = 5002, price = 400, stack = 1, avail = 1 },
	} }
	M.fire("MERCHANT_SHOW")
	run()
	local v = ns.Data:BestVendor(2320, "Alliance")
	H.eq(v.price, 10)
	H.eq(v.npc, nil, "secret name not stored")
	local key = ns.Data:KeyByName("TAILORING", "Fancy Shirt")
	H.eq(key, "n:fancy shirt")
	local r = ns.Data:Recipe("TAILORING", key)
	H.eq(r.skill.learn, 40)
	H.eq(r.reagents[1].id, 2996)
	H.eq(r.reagents[1].count, 2)
	H.eq(r.reagents[2].id, 2320)
	local src = ns.Data:SourcesFor("TAILORING", key)
	H.eq(src.vendors[1].price, 400)
	H.eq(src.vendors[1].limited, true)
end)

H.test("trainer: training tier cost/level and trainer recipes", function()
	M.npcName, M.npcGUID = "Trainer Bob", "Creature-0-1-0-1-999-000"
	M.trainer = { services = {
		{ name = "Tailoring", sub = "Journeyman", cat = "available", cost = 480, level = 10, skillName = "Tailoring", skillRank = 50 },
		{ name = "Linen Cloak", cat = "available", cost = 90, level = 1, skillName = "Tailoring", skillRank = 15, item = 5004 },
	} }
	M.fire("TRAINER_SHOW")
	run()
	H.eq(ns.Data:Tiers("TAILORING")[2].cost, 480)
	local r = ns.Data:Recipe("TAILORING", "i:5004")
	H.eq(r.trainer.cost, 90)
	H.eq(r.trainer.npc, "Trainer Bob")
	H.eq(r.skill.learn, 15)
end)

H.test("a recipe item seen first is merged when its window key appears", function()
	M.trade.recipes[3] = { name = "Fancy Shirt", type = "optimal", item = 5003, reagents = { { id = 2996, count = 2 }, { id = 2320, count = 1 } } }
	M.trade.rank = 40
	M.fire("TRADE_SKILL_SHOW")
	run()
	H.eq(ns.Data:Recipe("TAILORING", "n:fancy shirt"), nil, "stub replaced")
	local r = ns.Data:Recipe("TAILORING", "i:5003")
	H.eq(r.recipeItem, 5002)
	H.eq(r.skill.learn, 40)
	table.remove(M.trade.recipes, 3)
	M.trade.rank = 1
	ns.char.known.TAILORING["i:5003"] = nil
end)

H.test("recipe loot is recorded with its source", function()
	M.loot = { { id = 5002, guid = "Creature-0-1-0-1-777-000" } }
	M.fire("LOOT_OPENED")
	local drops = ns.Data:SourcesFor("TAILORING", "i:5003").drops
	H.eq(#drops, 1)
	H.eq(drops[1].npcID, 777)
	M.loot = nil
end)

---------------------------------------------------------------------------
H.suite("planner and guide")
---------------------------------------------------------------------------
H.test("plans are computed in the background, all three modes", function()
	_G.TSM_API = { GetCustomPriceValue = function(src, item)
		local id = tonumber(item:match("%d+"))
		if src == "DBMinBuyout" then return ({ [2589] = 50, [2996] = 200, [5001] = 30, [5003] = 400 })[id] end
	end, GetAuctionQuantity = function(item)
		return ({ ["i:2589"] = 400, ["i:2996"] = 5, ["i:5001"] = 3, ["i:5003"] = 2 })[item]
	end }
	ns.db.settings.target = 75
	ns.db.settings.hardMode = "exclude"
	S:ResetStats()
	ns.Planner:Request("test", 0)
	run()
	local r = ns.Planner.result
	H.eq(r.status, "ok")
	for _, mode in ipairs(ns.Planner.MODES) do
		H.truthy(r.plans[mode], mode)
		H.truthy(#r.plans[mode].steps > 0, mode .. " has steps")
		H.truthy(r.plans[mode].complete, mode .. " reaches the target")
	end
	H.truthy(S.stats.maxSlice < 16, "slice " .. S.stats.maxSlice)
	local cheap = r.plans.cheap
	local last = cheap.steps[#cheap.steps]
	H.eq(last.to, 75)
	H.eq(#r.training, 0, "max 75, target 75: no training")
end)

H.test("shopping list: bags first, auction stock respected", function()
	local r = ns.Planner.result
	local cloth
	for _, it in ipairs(r.shopping.cheap) do if it.id == 2589 then cloth = it end end
	H.truthy(cloth, "linen cloth on the list")
	H.truthy(cloth.owned <= 10 + 1e-6, "no more than 10 from bags/bank")
	H.truthy(cloth.ah <= 400 + 1e-6, "no more than the 400 listed")
	H.eq(cloth.bags, 6)
	H.eq(cloth.bank, 4)
	H.truthy(cloth.ah == 0 or cloth.maxPrice ~= nil, "max price given for auction purchases")
end)

H.test("missing recipe: where to get it", function()
	ns.db.settings.hardMode = "allow"
	ns.Planner:Request("test", 0)
	run()
	local found
	for _, st in ipairs(ns.Planner.result.plans.cheap.steps) do
		if st.acqChoice then found = st end
	end
	if found then
		local lines = ns.UI.DescribeAcq(found.acqChoice)
		H.truthy(#lines > 0)
	end
	local choice = { kind = "vendor", npc = "Vendor Ann", zone = "Goldshire", limited = true }
	local lines = ns.UI.DescribeAcq(choice)
	H.truthy(lines[1]:find("Vendor Ann", 1, true) and lines[1]:find("Goldshire", 1, true))
end)

H.test("guide window and tooltips render", function()
	ns.UI:Toggle()
	H.truthy(ns.UI.frame:IsShown())
	ns.UI:Update()
	H.truthy(ns.UI.frame.summary.text:find("Reagents", 1, true), ns.UI.frame.summary.text)
	ns.UI.tab = "shopping"
	ns.UI:Update()
	local row = ns.UI.frame.rows[1]
	H.truthy(row.entry and row.entry.kind == "item")
	row.scripts.OnEnter(row)
	ns.UI.tab = "steps"
	ns.UI:Update()
	ns.UI.frame.rows[1].scripts.OnEnter(ns.UI.frame.rows[1])
	local tt = M.newFrame()
	ns.Tooltip.Add(tt, 2589)
	local text = table.concat(tt.lines, "\n")
	H.truthy(text:find("TSM", 1, true), text)
	ns.UI.frame.cur.scripts.OnEnter(ns.UI.frame.cur)
end)

H.test("recomputed when a point is gained", function()
	M.skills[1].rank = 20
	M.fire("SKILL_LINES_CHANGED")
	run()
	H.eq(ns.Planner.result.rank, 20)
	H.eq(ns.Planner.result.plans.cheap.steps[1].from, 20)
end)

H.test("real spending vs planned", function()
	M.merchant = { items = { { id = 2320, price = 10, stack = 1 } } }
	_G.BuyMerchantItem(1, 5)
	local planned, t = ns.Tracker:Planned(20)
	H.eq(t.vendor, 50)
	H.truthy(planned >= 0)
	ns.UI:Update()
	H.truthy(ns.UI.frame.track.text:find("50", 1, true), ns.UI.frame.track.text)
end)

H.test("/npg commands", function()
	local slash = _G.SlashCmdList.NAESPROFESSIONGUIDE
	M.printed = {}
	slash("perf")
	H.truthy(#M.printed >= 3)
	slash("target 70")
	run()
	H.eq(ns.db.settings.target, 70)
	slash("hard penalize 5")
	H.eq(ns.db.settings.hardPenalty, 50000)
	slash("rate 2589 120")
	H.eq(ns.db.gather[2589], 120)
	slash("bags off")
	H.eq(ns.db.settings.useOwned, false)
	slash("prof tail")
	H.eq(ns.char.profession, "TAILORING")
	slash("missing"); slash("data"); slash("help"); slash("")
	run()
end)

return H
