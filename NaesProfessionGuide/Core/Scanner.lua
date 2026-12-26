-- Scanners: read what the game shows the player (profession windows, trainers, merchants,
-- loot windows, quest rewards) and keep it in the data addon. Read-only: nothing is clicked,
-- bought, learned or looted for the player.
local _, ns = ...
local Scanner = {}
ns.Scanner = Scanner
local P = ns.Professions

---------------------------------------------------------------------------
-- Context helpers (secret values are dropped)
---------------------------------------------------------------------------
local function zone()
	return ns.Clean(ns.Call(_G.GetRealZoneText)) or ns.Clean(ns.Call(_G.GetZoneText))
end

local function npcIDFromGUID(guid)
	if type(guid) ~= "string" or ns.IsSecret(guid) then return nil end
	-- "Creature-0-serverID-instanceID-zoneUID-npcID-spawnUID"
	local kind, id = guid:match("^(%a+)%-[^%-]*%-[^%-]*%-[^%-]*%-[^%-]*%-(%d+)")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end

local function npcInfo(unit)
	unit = unit or "npc"
	local name = ns.Clean(ns.Call(_G.UnitName, unit))
	local id = npcIDFromGUID(ns.Call(_G.UnitGUID, unit))
	local faction = ns.Clean(ns.Call(_G.UnitFactionGroup, unit))
	return { npc = name, npcID = id, zone = zone(), faction = faction }, id and ("npc:" .. id) or ("name:" .. tostring(name))
end

---------------------------------------------------------------------------
-- Tooltip reading (C_TooltipInfo when present, else a hidden tooltip)
---------------------------------------------------------------------------
local scanTip
function Scanner.TooltipLines(itemID)
	local out = {}
	local ti = _G.C_TooltipInfo
	if ti and ti.GetItemByID then
		local data = ns.Call(ti.GetItemByID, itemID)
		if type(data) == "table" and type(data.lines) == "table" then
			for _, l in ipairs(data.lines) do
				local t = ns.Clean(l.leftText)
				if type(t) == "string" then out[#out + 1] = t end
			end
			return out
		end
	end
	if not _G.CreateFrame then return out end
	if not scanTip then
		scanTip = _G.CreateFrame("GameTooltip", "NaesProfessionGuideScanTip", nil, "GameTooltipTemplate")
	end
	scanTip:SetOwner(_G.WorldFrame, "ANCHOR_NONE")
	scanTip:ClearLines()
	pcall(scanTip.SetHyperlink, scanTip, "item:" .. itemID)
	for i = 1, scanTip:NumLines() do
		local fs = _G["NaesProfessionGuideScanTipTextLeft" .. i]
		local t = fs and ns.Clean(fs:GetText())
		if type(t) == "string" then out[#out + 1] = t end
	end
	scanTip:Hide()
	return out
end

-- Global format string ("Requires %s (%d)") -> Lua pattern with captures.
local function toPattern(fmt)
	if type(fmt) ~= "string" then return nil end
	fmt = fmt:gsub("%%%d+%$", "%%") -- "%1$s" -> "%s"
	local p = fmt:gsub("([%(%)%.%[%]%+%-%*%?%^%$])", "%%%1")
	p = p:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end
Scanner.toPattern = toPattern

-- Reads a recipe item's tooltip: required skill, reputation requirement, reagent list.
function Scanner.ReadRecipeTooltip(itemID)
	local lines = Scanner.TooltipLines(itemID)
	local skillPat = toPattern(_G.ITEM_MIN_SKILL)
	local repPat = toPattern(_G.ITEM_REQ_REPUTATION)
	local reagentsPrefix = type(_G.SPELL_REAGENTS) == "string" and _G.SPELL_REAGENTS:gsub("%%s", "") or nil
	local info = {}
	for _, line in ipairs(lines) do
		if skillPat and not info.skill then
			local _, n = line:match(skillPat)
			if n then info.skill = tonumber(n) end
		end
		if repPat and line:match(repPat) then info.rep = true end
		if reagentsPrefix and reagentsPrefix ~= "" and line:sub(1, #reagentsPrefix) == reagentsPrefix then
			info.reagents = Scanner.ParseReagents(line:sub(#reagentsPrefix + 1))
		end
	end
	return info
end

-- "Linen Cloth (2), Coarse Thread" -> { {id, count} } using names already seen; nil if any is unknown.
function Scanner.ParseReagents(text)
	if not ns.Data then return nil end
	local list = {}
	for part in text:gmatch("[^,，]+") do
		part = part:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$")
		local name, count = part:match("^(.-)%s*%((%d+)%)$")
		name, count = name or part, tonumber(count) or 1
		local id = ns.Data:IdByName(name)
		if not id then return nil end
		list[#list + 1] = { id = id, count = count }
	end
	return #list > 0 and list or nil
end

local function isRecipeItem(id)
	local class, sub = ns.ItemClass(id)
	if class == P.RECIPE_CLASS then return P.RECIPE_SUBCLASS[sub] or ("SUB:" .. tostring(sub)) end
end

-- A recipe item was seen somewhere: register it (profession, required skill, reagents).
local function noteRecipeItem(id)
	local prof = isRecipeItem(id)
	if not prof then return nil end
	local name = ns.ItemInfo(id)
	local tip = Scanner.ReadRecipeTooltip(id)
	local ri = ns.Data:SaveRecipeItem(id, prof, type(name) == "string" and name or nil, tip.skill)
	if tip.reagents then ns.Data:SaveRecipeItemReagents(id, tip.reagents) end
	return ri, tip
end

---------------------------------------------------------------------------
-- Profession windows
---------------------------------------------------------------------------
function Scanner:ProfessionWindow(kind)
	local win = (kind == "craft") and P.ReadCraftWindow() or P.ReadTradeWindow()
	if not win or not win.key then return nil end
	if not ns:EnsureData() then return win end
	local char = ns.char
	char.known[win.key] = char.known[win.key] or {}
	local known = char.known[win.key]
	for _, r in ipairs(win.recipes) do
		ns.Data:SaveWindowRecipe(win.key, r, win.rank)
		known[r.key] = true
		ns.Scheduler.Yield()
	end
	char.skills[P.SkillKey(win.key)] = { rank = win.rank, max = win.maxRank, t = ns.Now() }
	char.windowSkill[win.key] = P.SkillKey(win.key)
	return win
end

---------------------------------------------------------------------------
-- Trainers
---------------------------------------------------------------------------
local TIER_BY_SKILL = { [0] = 1, [50] = 2, [125] = 3, [200] = 4 }

function Scanner:Trainer()
	if not _G.GetNumTrainerServices or not ns:EnsureData() then return end
	local who = npcInfo("npc")
	local n = ns.Num(ns.Call(_G.GetNumTrainerServices)) or 0
	for i = 1, n do
		local name, _, category = ns.Call(_G.GetTrainerServiceInfo, i)
		if type(name) == "string" and category ~= "header" then
			local cost = ns.Num(ns.Call(_G.GetTrainerServiceCost, i)) or 0
			local level = ns.Num(ns.Call(_G.GetTrainerServiceLevelReq, i))
			local skillName, skillRank = ns.Call(_G.GetTrainerServiceSkillReq, i)
			local item = ns.ItemIDFromLink(ns.Call(_G.GetTrainerServiceItemLink, i))
			local profKey = P.KeyFromName(skillName)
			local selfKey = P.KeyFromName(name)
			if selfKey and P.SPELLS[selfKey] then
				-- A training tier ("Journeyman Tailoring"): index from the skill it requires.
				local tier = TIER_BY_SKILL[ns.Num(skillRank) or 0]
				if tier then ns.Data:SetTier(selfKey, tier, cost, level) end
			elseif profKey and P.SPELLS[profKey] then
				local reagents
				if _G.GetTrainerServiceNumReagents and _G.GetTrainerServiceReagentInfo then
					reagents = {}
					for j = 1, ns.Num(ns.Call(_G.GetTrainerServiceNumReagents, i)) or 0 do
						local rName, _, rCount = ns.Call(_G.GetTrainerServiceReagentInfo, i, j)
						local id = ns.Data:IdByName(rName)
						if not id then reagents = nil break end
						reagents[#reagents + 1] = { id = id, count = ns.Num(rCount) or 1 }
					end
				end
				local key = P.RecipeKey(item, name)
				ns.Data:SaveTrainerRecipe(profKey, key, name, item, {
					cost = cost, level = level, skill = ns.Num(skillRank),
					npc = who.npc, zone = who.zone, faction = who.faction, reagents = reagents,
				})
				if category == "used" then
					ns.char.known[profKey] = ns.char.known[profKey] or {}
					ns.char.known[profKey][key] = true
				end
			end
		end
		ns.Scheduler.Yield()
	end
end

---------------------------------------------------------------------------
-- Merchants
---------------------------------------------------------------------------
local function merchantItem(i)
	local mf = _G.C_MerchantFrame
	if mf and mf.GetItemInfo then
		local t = ns.Call(mf.GetItemInfo, i)
		if type(t) == "table" then
			return t.name, t.price, t.stackCount, t.numAvailable, t.hasExtendedCost
		end
	end
	local name, _, price, stack, avail, _, _, ext = ns.Call(_G.GetMerchantItemInfo, i)
	return name, price, stack, avail, ext
end

function Scanner:Merchant()
	if not _G.GetMerchantNumItems or not ns:EnsureData() then return end
	local who, npcKey = npcInfo("npc")
	local n = ns.Num(ns.Call(_G.GetMerchantNumItems)) or 0
	for i = 1, n do
		local id = ns.ItemIDFromLink(ns.Call(_G.GetMerchantItemLink, i))
		local name, price, stack, avail, ext = merchantItem(i)
		price, stack, avail = ns.Num(price), ns.Num(stack) or 1, ns.Num(avail)
		if id and price and price > 0 and not ext then
			ns.Data:RememberName(id, name)
			local rep = false
			if isRecipeItem(id) then
				local _, tip = noteRecipeItem(id)
				rep = tip and tip.rep or false
			end
			ns.Data:SaveVendorItem(id, npcKey, {
				npc = who.npc, npcID = who.npcID, zone = who.zone, faction = who.faction,
				price = price / math.max(stack, 1), stack = stack,
				limited = avail ~= nil and avail >= 0, limitedCount = (avail and avail >= 0) and avail or nil,
				rep = rep,
			})
		end
		ns.Scheduler.Yield()
	end
end

---------------------------------------------------------------------------
-- Loot windows and quest rewards (recipe items only)
---------------------------------------------------------------------------
function Scanner:Loot()
	if not _G.GetNumLootItems then return end
	local n = ns.Num(ns.Call(_G.GetNumLootItems)) or 0
	for i = 1, n do
		local id = ns.ItemIDFromLink(ns.Call(_G.GetLootSlotLink, i))
		if id and isRecipeItem(id) and ns:EnsureData() then
			noteRecipeItem(id)
			local guid = ns.Call(_G.GetLootSourceInfo, i)
			local npcID = npcIDFromGUID(guid)
			local mob
			if guid and not ns.IsSecret(guid) and ns.Call(_G.UnitGUID, "target") == guid then
				mob = ns.Clean(ns.Call(_G.UnitName, "target"))
			end
			ns.Data:SaveDrop(id, npcID and ("npc:" .. npcID) or ("zone:" .. tostring(zone())), { npc = mob, npcID = npcID, zone = zone() })
		end
	end
end

function Scanner:Quest()
	if not _G.GetQuestItemLink then return end
	local title = ns.Clean(ns.Call(_G.GetTitleText))
	local who = npcInfo("npc")
	for _, kind in ipairs({ "reward", "choice" }) do
		local count = kind == "reward" and ns.Call(_G.GetNumQuestRewards) or ns.Call(_G.GetNumQuestChoices)
		for i = 1, ns.Num(count) or 0 do
			local id = ns.ItemIDFromLink(ns.Call(_G.GetQuestItemLink, kind, i))
			if id and isRecipeItem(id) and ns:EnsureData() then
				noteRecipeItem(id)
				ns.Data:SaveQuestReward(id, "q:" .. tostring(title), { quest = title, npc = who.npc, zone = who.zone, faction = who.faction })
			end
		end
	end
end

return Scanner
