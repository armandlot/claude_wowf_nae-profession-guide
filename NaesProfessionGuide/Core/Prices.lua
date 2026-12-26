-- Price sources, read from the addons the player has installed, in this order:
-- TradeSkillMaster (TSM_API), Forever Profiteer (no public API: its internal calls, under pcall),
-- Auctionator (Auctionator.API.v1), then the game's own merchant prices.
-- Nothing is copied from them: prices are asked for when a plan is computed and kept only in memory.
-- Every price comes with its source and, when the source gives one, its age.
local _, ns = ...
local Prices = { sources = {} }
ns.Prices = Prices

local CALLER = "NaesProfessionGuide"
local function num(v) v = ns.Num(v); if v and v > 0 then return v end end

---------------------------------------------------------------------------
-- TradeSkillMaster
---------------------------------------------------------------------------
local TSM = { key = "TSM", label = "TSM" }
function TSM.Available()
	local api = _G.TSM_API
	return type(api) == "table" and type(api.GetCustomPriceValue) == "function"
end
local function tsmValue(source, id)
	return num(ns.Call(_G.TSM_API.GetCustomPriceValue, source, "i:" .. id))
end
function TSM.AH(id)
	local price, label = tsmValue("DBMinBuyout", id), "TSM DBMinBuyout"
	if not price then price, label = tsmValue("DBMarket", id), "TSM DBMarket" end
	if not price then return nil end
	local qty
	if type(_G.TSM_API.GetAuctionQuantity) == "function" then
		qty = ns.Num(ns.Call(_G.TSM_API.GetAuctionQuantity, "i:" .. id))
	end
	-- TSM does not hand out the time of its scan: the age stays unknown (shown as such).
	return { price = price, qty = qty, source = label }
end
function TSM.Market(id)
	local rate = ns.Num(ns.Call(_G.TSM_API.GetCustomPriceValue, "DBRegionSaleRate", "i:" .. id))
	local perDay = ns.Num(ns.Call(_G.TSM_API.GetCustomPriceValue, "DBRegionSoldPerDay", "i:" .. id))
	-- Ratios may come back scaled by 1000 depending on the TSM build.
	if rate and rate > 1 then rate = rate / 1000 end
	if perDay and perDay > 1000 then perDay = perDay / 1000 end
	if not rate and not perDay then return nil end
	return { sellRate = rate, soldPerDay = perDay, source = "TSM" }
end

---------------------------------------------------------------------------
-- Forever Profiteer: ForeverProfiteer.Market.Current(item) -> price, quantity, age (seconds);
-- ForeverProfiteer.Prices.Sell(item) -> what it sells for now. Internal calls: always pcall.
---------------------------------------------------------------------------
local FP = { key = "FP", label = "Forever Profiteer" }
local function fpTable(name)
	local fp = _G.ForeverProfiteer
	local t = type(fp) == "table" and fp[name]
	return type(t) == "table" and t or nil
end
function FP.Available()
	local m = fpTable("Market")
	return m ~= nil and type(m.Current) == "function"
end
function FP.AH(id)
	local price, qty, age = ns.Call(fpTable("Market").Current, id)
	price, qty, age = num(price), ns.Num(qty), ns.Num(age)
	if not price or qty == 0 then return nil end
	return { price = price, qty = qty, age = age, source = FP.label }
end
function FP.Sell(id)
	local p = fpTable("Prices")
	if not (p and type(p.Sell) == "function") then return nil end
	return num(ns.Call(p.Sell, id))
end

---------------------------------------------------------------------------
-- Auctionator
---------------------------------------------------------------------------
local ATR = { key = "Auctionator", label = "Auctionator" }
local function atrApi()
	local a = _G.Auctionator
	local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
	return type(api) == "table" and api or nil
end
function ATR.Available()
	local api = atrApi()
	return api ~= nil and type(api.GetAuctionPriceByItemID) == "function"
end
function ATR.AH(id)
	local api = atrApi()
	local price = num(ns.Call(api.GetAuctionPriceByItemID, CALLER, id))
	if not price then return nil end
	local days = type(api.GetAuctionAgeByItemID) == "function" and ns.Num(ns.Call(api.GetAuctionAgeByItemID, CALLER, id))
	-- Auctionator keeps no quantity: the planner assumes a limited depth (setting).
	return { price = price, age = days and days * 86400 or nil, source = ATR.label }
end

Prices.sources = { TSM, FP, ATR }

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------
function Prices:Available()
	local out = {}
	for _, s in ipairs(self.sources) do
		if s.Available() then out[#out + 1] = s.label end
	end
	return out
end

-- Auction house buy price: first source (by priority) that knows the item.
-- { price, qty|nil, age|nil (seconds), source }
function Prices:AH(id)
	for _, s in ipairs(self.sources) do
		if s.Available() then
			local r = s.AH(id)
			if r then
				r.time = r.age and (ns.Now() - r.age) or nil
				return r
			end
		end
	end
	return nil
end

-- Price a crafted item sells for (Forever Profiteer's estimate when present).
function Prices:SellPrice(id)
	if FP.Available() then return FP.Sell(id) end
	return nil
end

function Prices:Market(id)
	if TSM.Available() then return TSM.Market(id) end
	return nil
end

-- Merchant price paid to you, from the game's item API.
function Prices:VendorSell(id)
	return ns.VendorSellPrice(id)
end

-- Text for tooltips: "12s 50c (TSM, 3 h)".
function Prices:Describe(rec)
	if not rec then return ns.L.PRICE_NONE end
	local when = rec.age and ns.FormatAge(rec.age) or ns.L.AGE_UNKNOWN
	return string.format("%s (%s, %s)", ns.FormatMoney(rec.price), rec.source or "?", when)
end

return Prices
