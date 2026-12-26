-- Professions: stable keys, localized names, and reading the open profession window
-- (trade skill API, and the craft API that Enchanting uses on Classic-style clients).
local _, ns = ...
local P = {}
ns.Professions = P

-- Spell of each profession: its localized name comes from the game, in the client's language.
P.SPELLS = {
	ALCHEMY = 2259, BLACKSMITHING = 2018, ENCHANTING = 7411, ENGINEERING = 4036,
	LEATHERWORKING = 2108, TAILORING = 3908, COOKING = 2550, FIRSTAID = 3273,
	MINING = 2575, SMELTING = 2656, JEWELCRAFTING = 25229,
}
-- Skill line that a window levels (Smelting levels Mining).
P.SKILL_OF = { SMELTING = "MINING" }
-- Item class 9 (recipes): subclass -> profession.
P.RECIPE_SUBCLASS = {
	[1] = "LEATHERWORKING", [2] = "TAILORING", [3] = "ENGINEERING", [4] = "BLACKSMITHING",
	[5] = "COOKING", [6] = "ALCHEMY", [7] = "FIRSTAID", [8] = "ENCHANTING", [10] = "JEWELCRAFTING",
}
P.RECIPE_CLASS = 9

local byName, names

local function spellName(id)
	if _G.C_Spell and _G.C_Spell.GetSpellInfo then
		local info = ns.Call(_G.C_Spell.GetSpellInfo, id)
		if type(info) == "table" then return ns.Clean(info.name) end
		if type(info) == "string" then return info end
	end
	if _G.GetSpellInfo then return (ns.Call(_G.GetSpellInfo, id)) end
end

local function build()
	byName, names = {}, {}
	for key, id in pairs(P.SPELLS) do
		local n = spellName(id)
		if type(n) == "string" then
			names[key] = n
			byName[n:lower()] = key
		end
	end
end

function P.KeyFromName(name)
	if type(name) ~= "string" or ns.IsSecret(name) then return nil end
	if not byName then build() end
	return byName[name:lower()] or ("N:" .. name)
end

function P.LocalName(key)
	if not names then build() end
	if names[key] then return names[key] end
	if type(key) == "string" and key:sub(1, 2) == "N:" then return key:sub(3) end
	return ns.L["PROF_" .. tostring(key)] or tostring(key)
end

function P.SkillKey(key)
	return P.SKILL_OF[key] or key
end

-- Recipe key: product item when there is one, else the lower-case recipe name (enchants).
function P.RecipeKey(itemID, name)
	if itemID then return "i:" .. itemID end
	if type(name) == "string" then return "n:" .. name:lower() end
end

-- "Pattern: Red Linen Robe" -> "Red Linen Robe" (any language: text after the first colon).
function P.RecipeNameFromItem(itemName)
	if type(itemName) ~= "string" then return nil end
	local rest = itemName:match("^[^:：]+[:：]%s*(.+)$")
	return rest or itemName
end

---------------------------------------------------------------------------
-- Skill ranks without an open window (character skill list).
---------------------------------------------------------------------------
function P.ReadSkills()
	local out = {}
	local n = ns.Num(ns.Call(_G.GetNumSkillLines)) or 0
	for i = 1, n do
		local name, isHeader, _, rank, _, _, maxRank = ns.Call(_G.GetSkillLineInfo, i)
		if name and not isHeader and rank then
			local key = P.KeyFromName(name)
			if key then out[key] = { rank = rank, max = maxRank or rank, name = name } end
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Open window
---------------------------------------------------------------------------
local function reagentsOf(numFn, infoFn, linkFn, i)
	local list = {}
	local n = ns.Num(ns.Call(numFn, i)) or 0
	for j = 1, n do
		local name, _, count = ns.Call(infoFn, i, j)
		local id = ns.ItemIDFromLink(ns.Call(linkFn, i, j))
		count = ns.Num(count)
		if not id or not count then return nil end -- incomplete (item not cached yet)
		list[#list + 1] = { id = id, count = count, name = name }
	end
	return list
end

function P.ReadTradeWindow()
	if not _G.GetTradeSkillLine or not _G.GetNumTradeSkills then return nil end
	local name, rank, maxRank = ns.Call(_G.GetTradeSkillLine)
	if type(name) ~= "string" or name == "" or name == "UNKNOWN" then return nil end
	local win = { kind = "trade", name = name, key = P.KeyFromName(name), rank = ns.Num(rank), maxRank = ns.Num(maxRank), recipes = {} }
	local n = ns.Num(ns.Call(_G.GetNumTradeSkills)) or 0
	for i = 1, n do
		local rName, rType = ns.Call(_G.GetTradeSkillInfo, i)
		if rName and rType and rType ~= "header" and rType ~= "subheader" then
			local item = ns.ItemIDFromLink(ns.Call(_G.GetTradeSkillItemLink, i))
			local minMade, maxMade = ns.Call(_G.GetTradeSkillNumMade, i)
			minMade, maxMade = ns.Num(minMade) or 1, ns.Num(maxMade) or ns.Num(minMade) or 1
			local spell
			if _G.GetTradeSkillRecipeLink then
				local link = ns.Call(_G.GetTradeSkillRecipeLink, i)
				spell = type(link) == "string" and tonumber(link:match("enchant:(%d+)") or link:match("spell:(%d+)") or "")
			end
			win.recipes[#win.recipes + 1] = {
				key = P.RecipeKey(item, rName), name = rName, item = item, spell = spell,
				madeMin = minMade, madeMax = maxMade,
				reagents = reagentsOf(_G.GetTradeSkillNumReagents, _G.GetTradeSkillReagentInfo, _G.GetTradeSkillReagentItemLink, i),
				color = ns.Model.API_COLOR[rType],
			}
		end
		ns.Scheduler.Yield()
	end
	return win
end

function P.ReadCraftWindow()
	if not _G.GetNumCrafts or not _G.GetCraftInfo then return nil end
	local lineFn = _G.GetCraftDisplaySkillLine or _G.GetCraftSkillLine
	local name, rank, maxRank = ns.Call(lineFn, 1)
	if type(name) ~= "string" or name == "" then return nil end
	local win = { kind = "craft", name = name, key = P.KeyFromName(name), rank = ns.Num(rank), maxRank = ns.Num(maxRank), recipes = {} }
	local n = ns.Num(ns.Call(_G.GetNumCrafts)) or 0
	for i = 1, n do
		local rName, _, rType = ns.Call(_G.GetCraftInfo, i)
		if rName and rType and rType ~= "header" then
			win.recipes[#win.recipes + 1] = {
				key = P.RecipeKey(nil, rName), name = rName, madeMin = 1, madeMax = 1,
				reagents = reagentsOf(_G.GetCraftNumReagents, _G.GetCraftReagentInfo, _G.GetCraftReagentItemLink, i),
				color = ns.Model.API_COLOR[rType],
			}
		end
		ns.Scheduler.Yield()
	end
	return win
end

return P
