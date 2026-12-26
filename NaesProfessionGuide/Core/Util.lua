-- Nae's Profession Guide - shared helpers.
-- Display-only addon: nothing in here buys, crafts, moves or clicks anything for the player.
local ADDON, ns = ...
ns = ns or {}
ns.name = ADDON or "NaesProfessionGuide"
ns.version = "0.1.0"
ns.DATA_ADDON = "NaesProfessionGuide_Data"

-- Public handle: the LoadOnDemand data addon attaches its store through it.
_G.NaesProfessionGuide = ns

local floor, huge, type, select, pcall = math.floor, math.huge, type, select, pcall
local unpack = unpack or table.unpack

ns.INF = huge

---------------------------------------------------------------------------
-- Secret values (restricted API results, mainly inside instances).
-- A secret value must never be compared, concatenated or stored: we drop it.
---------------------------------------------------------------------------
function ns.IsSecret(v)
	if v == nil then return false end
	local f = _G.issecretvalue
	if type(f) ~= "function" then return false end
	local ok, res = pcall(f, v)
	return ok and res == true
end

-- Returns every value, with secret ones replaced by nil.
function ns.Clean(...)
	local n = select("#", ...)
	if n == 0 then return end
	local t = { ... }
	for i = 1, n do
		if ns.IsSecret(t[i]) then t[i] = nil end
	end
	return unpack(t, 1, n)
end

-- Calls fn under pcall (other addons, optional APIs) and cleans the results.
function ns.Call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local res = { pcall(fn, ...) }
	if not res[1] then return nil end
	return ns.Clean(unpack(res, 2, table.maxn(res)))
end

function ns.Num(v)
	if ns.IsSecret(v) then return nil end
	if type(v) == "number" and v == v then return v end
	return nil
end

---------------------------------------------------------------------------
-- Clock
---------------------------------------------------------------------------
function ns.ClockMs()
	local f = _G.debugprofilestop
	if type(f) == "function" then return f() end
	return os.clock() * 1000
end

function ns.Now()
	local f = _G.time or os.time
	return f()
end

---------------------------------------------------------------------------
-- Tables
---------------------------------------------------------------------------
function ns.CopyFlat(src, dst)
	dst = dst or {}
	if src then for k, v in pairs(src) do dst[k] = v end end
	return dst
end

function ns.Merge(defaults, into)
	into = into or {}
	for k, v in pairs(defaults) do
		if type(v) == "table" then
			if type(into[k]) ~= "table" then into[k] = {} end
			ns.Merge(v, into[k])
		elseif into[k] == nil then
			into[k] = v
		end
	end
	return into
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
function ns.ItemIDFromLink(link)
	if type(link) ~= "string" or ns.IsSecret(link) then return nil end
	local id = link:match("item:(%d+)")
	return id and tonumber(id) or nil
end

function ns.ItemInfo(id)
	if not id then return nil end
	local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
	return ns.Call(f, id)
end

function ns.ItemName(id)
	local name = ns.ItemInfo(id)
	if type(name) == "string" then return name end
	local db = ns.Data and ns.Data.ItemName and ns.Data:ItemName(id)
	return db or ("item:" .. tostring(id))
end

-- Vendor sell price (what a merchant pays you), from the game's item API.
function ns.VendorSellPrice(id)
	local v = select(11, ns.ItemInfo(id))
	return ns.Num(v) or 0
end

function ns.ItemClass(id)
	local f = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
	local _, _, _, _, _, classID, subClassID = ns.Call(f, id)
	return classID, subClassID
end

---------------------------------------------------------------------------
-- Money
---------------------------------------------------------------------------
function ns.FormatMoney(copper, plain)
	if copper == nil then return "?" end
	if copper == huge then return "∞" end
	local L = ns.L or {}
	local neg = copper < 0
	copper = floor(math.abs(copper) + 0.5)
	local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
	local G, S, C = L.GOLD_ABBR or "g", L.SILVER_ABBR or "s", L.COPPER_ABBR or "c"
	if not plain then
		G, S, C = "|cffffd700" .. G .. "|r", "|cffc7c7cf" .. S .. "|r", "|cffeda55f" .. C .. "|r"
	end
	local out = {}
	if g > 0 then out[#out + 1] = g .. G end
	if s > 0 or (g > 0 and c > 0) then out[#out + 1] = s .. S end
	if c > 0 or #out == 0 then out[#out + 1] = c .. C end
	return (neg and "-" or "") .. table.concat(out, " ")
end

-- "3 h", "2 d": age of a price.
function ns.FormatAge(seconds)
	local L = ns.L or {}
	if not seconds then return L.AGE_UNKNOWN or "?" end
	if seconds < 3600 then return string.format(L.AGE_MINUTES or "%d min", floor(seconds / 60)) end
	if seconds < 86400 then return string.format(L.AGE_HOURS or "%d h", floor(seconds / 3600)) end
	return string.format(L.AGE_DAYS or "%d d", floor(seconds / 86400))
end

function ns.Print(...)
	local msg = "|cff66ccffNPG|r: " .. table.concat({ ... }, " ")
	local frame = _G.DEFAULT_CHAT_FRAME
	if frame and frame.AddMessage then frame:AddMessage(msg) else print(msg) end
end

return ns
