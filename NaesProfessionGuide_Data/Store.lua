-- Nae's Profession Guide - Data (LoadOnDemand).
-- Holds the large data sets the guide plans with: recipes, trainers, vendors, loot and quest
-- sources. Everything in it was read in game by the guide's scanners, on this account
-- (trade skill and craft windows, trainers, merchants, loot windows, quest rewards).
-- Nothing is shipped from a website: on a fresh install it is empty and fills as you play.
local ADDON = ...
local NPG = _G.NaesProfessionGuide
if not NPG then return end

local Store = { SCHEMA = 1 }

local function now() return (_G.time or os.time)() end
local function lower(s) return type(s) == "string" and s:lower() or nil end

function Store:Init(sv)
	if type(sv) ~= "table" or sv.schema ~= self.SCHEMA then
		sv = { schema = self.SCHEMA }
	end
	for _, k in ipairs({ "recipes", "recipeItems", "vendors", "drops", "quests", "tiers", "names", "itemNames" }) do
		if type(sv[k]) ~= "table" then sv[k] = {} end
	end
	self.db = sv
	self.nameIndex = {}
	return sv
end

---------------------------------------------------------------------------
-- Item names (to read reagent lists from tooltips, and to show names of uncached items)
---------------------------------------------------------------------------
function Store:RememberName(id, name)
	if not id or type(name) ~= "string" or NPG.IsSecret(name) then return end
	self.db.names[name:lower()] = id
	self.db.itemNames[id] = name
end
function Store:ItemName(id) return self.db.itemNames[id] end
function Store:IdByName(name) return name and self.db.names[name:lower()] end

---------------------------------------------------------------------------
-- Recipes
---------------------------------------------------------------------------
function Store:Recipes(prof)
	local t = self.db.recipes[prof]
	if not t then t = {}; self.db.recipes[prof] = t end
	return t
end

function Store:Recipe(prof, key)
	return self:Recipes(prof)[key]
end

local function index(self, prof)
	local idx = self.nameIndex[prof]
	if not idx then
		idx = {}
		for key, r in pairs(self:Recipes(prof)) do
			if r.name then idx[r.name:lower()] = key end
		end
		self.nameIndex[prof] = idx
	end
	return idx
end

function Store:KeyByName(prof, name)
	return name and index(self, prof)[name:lower()]
end

local function ensure(self, prof, key, name)
	local recipes = self:Recipes(prof)
	local r = recipes[key]
	if not r then
		r = { skill = {} }
		recipes[key] = r
		-- A stub made from a recipe item ("n:name") becomes this recipe once its real key is known.
		local old = name and index(self, prof)[name:lower()]
		if old and old ~= key and old:sub(1, 2) == "n:" and recipes[old] and not recipes[old].item then
			local stub = recipes[old]
			r.skill, r.recipeItem, r.reagents, r.trainer = stub.skill or {}, stub.recipeItem, stub.reagents, stub.trainer
			r.name = stub.name
			recipes[old] = nil
			index(self, prof)[name:lower()] = key
			for _, ri in pairs(self.db.recipeItems) do
				if ri.prof == prof and ri.key == old then ri.key = key end
			end
		end
	end
	if name and not r.name then
		r.name = name
		index(self, prof)[name:lower()] = key
	end
	r.skill = r.skill or {}
	return r
end

-- Links recipe items seen earlier (vendor, loot, quest) that name this recipe.
local function linkPending(self, prof, key, r)
	if not r.name then return end
	local want = r.name:lower()
	for itemID, ri in pairs(self.db.recipeItems) do
		if ri.prof == prof and not ri.key and lower(ri.recipe) == want then
			ri.key = key
			r.recipeItem = itemID
			if ri.skill and not r.skill.learn then r.skill.learn = ri.skill end
		end
	end
end

-- A recipe as read in the profession window, seen at skill `skill` with colour `color`.
function Store:SaveWindowRecipe(prof, w, skill)
	local r = ensure(self, prof, w.key, w.name)
	r.item = w.item or r.item
	r.spell = w.spell or r.spell
	r.madeMin, r.madeMax = w.madeMin or r.madeMin or 1, w.madeMax or r.madeMax or 1
	if w.reagents then
		r.reagents = {}
		for i, g in ipairs(w.reagents) do
			r.reagents[i] = { id = g.id, count = g.count }
			self:RememberName(g.id, g.name)
		end
	end
	if skill and w.color then NPG.Model.Observe(r.skill, skill, w.color) end
	r.seen = now()
	linkPending(self, prof, w.key, r)
	return r
end

-- A recipe as listed by a trainer.
-- info = { cost, level, skill, npc, zone, faction, reagents? }
function Store:SaveTrainerRecipe(prof, key, name, item, info)
	local r = ensure(self, prof, key, name)
	r.item = item or r.item
	if info.skill then r.skill.learn = info.skill end
	r.trainer = { cost = info.cost, level = info.level, npc = info.npc, zone = info.zone, faction = info.faction, seen = now() }
	if info.reagents and not r.reagents then r.reagents = info.reagents end
	linkPending(self, prof, key, r)
	return r
end

function Store:SetTier(prof, index, cost, level)
	self.db.tiers[prof] = self.db.tiers[prof] or {}
	self.db.tiers[prof][index] = { cost = cost, level = level, seen = now() }
end

function Store:Tiers(prof)
	return self.db.tiers[prof]
end

---------------------------------------------------------------------------
-- Recipe items (patterns, plans, formulas...) and where they come from
---------------------------------------------------------------------------
-- itemName: the recipe item's name; skill: "Requires <profession> (n)" read on its tooltip.
function Store:SaveRecipeItem(itemID, prof, itemName, skill)
	local ri = self.db.recipeItems[itemID] or {}
	self.db.recipeItems[itemID] = ri
	ri.prof = prof
	ri.name = itemName or ri.name
	ri.recipe = NPG.Professions.RecipeNameFromItem(ri.name) or ri.recipe
	ri.skill = skill or ri.skill
	if not ri.key and ri.recipe then
		ri.key = self:KeyByName(prof, ri.recipe)
	end
	if not ri.key and ri.recipe then
		-- Not seen in any window or at a trainer yet: keep a stub so the recipe exists.
		local key = NPG.Professions.RecipeKey(nil, ri.recipe)
		ri.key = key
		ensure(self, prof, key, ri.recipe)
	end
	local r = ri.key and self:Recipe(prof, ri.key)
	if r then
		r.recipeItem = itemID
		if skill and not r.skill.learn then r.skill.learn = skill end
		if ri.reagents and not r.reagents then r.reagents = ri.reagents end
	end
	return ri
end

function Store:SaveRecipeItemReagents(itemID, reagents)
	local ri = self.db.recipeItems[itemID]
	if not ri or not reagents then return end
	ri.reagents = reagents
	local r = ri.key and self:Recipe(ri.prof, ri.key)
	if r and not r.reagents then r.reagents = reagents end
end

---------------------------------------------------------------------------
-- Vendors: anything a merchant sells (reagents and recipe items)
---------------------------------------------------------------------------
-- data = { npc, zone, faction, price (per unit), stack, limited, rep }
function Store:SaveVendorItem(itemID, npcKey, data)
	local v = self.db.vendors[itemID] or {}
	self.db.vendors[itemID] = v
	data.seen = now()
	v[npcKey] = data
end

local function factionOk(f, mine)
	return f == nil or f == "Neutral" or mine == nil or f == mine
end

-- Cheapest vendor usable by `faction` for a reagent: { price, cap|nil, npc, zone }.
function Store:BestVendor(itemID, faction)
	local best
	for _, d in pairs(self.db.vendors[itemID] or {}) do
		if not d.rep and d.price and factionOk(d.faction, faction) then
			if not best or d.price < best.price then best = d end
		end
	end
	if not best then return nil end
	return { price = best.price, cap = best.limited and best.limitedCount or nil, npc = best.npc, zone = best.zone, faction = best.faction }
end

---------------------------------------------------------------------------
-- Loot and quests
---------------------------------------------------------------------------
function Store:SaveDrop(itemID, srcKey, data)
	local d = self.db.drops[itemID] or {}
	self.db.drops[itemID] = d
	local e = d[srcKey] or { count = 0 }
	e.npc, e.npcID, e.zone = data.npc or e.npc, data.npcID or e.npcID, data.zone or e.zone
	e.count, e.seen = (e.count or 0) + 1, now()
	d[srcKey] = e
end

function Store:SaveQuestReward(itemID, questKey, data)
	local q = self.db.quests[itemID] or {}
	self.db.quests[itemID] = q
	data.seen = now()
	q[questKey] = data
end

---------------------------------------------------------------------------
-- Planning view
---------------------------------------------------------------------------
-- Sources in the form Costs.Acquire reads.
function Store:SourcesFor(prof, key)
	local r = self:Recipe(prof, key)
	if not r then return {} end
	local s = {}
	if r.trainer then s.trainer = r.trainer end
	local item = r.recipeItem
	if item then
		s.item = item
		s.vendors = {}
		for _, d in pairs(self.db.vendors[item] or {}) do s.vendors[#s.vendors + 1] = d end
		s.drops = {}
		for _, d in pairs(self.db.drops[item] or {}) do s.drops[#s.drops + 1] = d end
		s.quests = {}
		for _, q in pairs(self.db.quests[item] or {}) do s.quests[#s.quests + 1] = q end
	end
	return s
end

-- Recipes (any profession) that make `itemID`.
function Store:RecipesMaking(itemID)
	local out = {}
	for prof, list in pairs(self.db.recipes) do
		for key, r in pairs(list) do
			if r.item == itemID then out[#out + 1] = { prof = prof, key = key, recipe = r } end
		end
	end
	return out
end

function Store:Stats()
	local n = { recipes = 0, vendors = 0, drops = 0, quests = 0, recipeItems = 0 }
	for _, list in pairs(self.db.recipes) do for _ in pairs(list) do n.recipes = n.recipes + 1 end end
	for _ in pairs(self.db.vendors) do n.vendors = n.vendors + 1 end
	for _ in pairs(self.db.drops) do n.drops = n.drops + 1 end
	for _ in pairs(self.db.quests) do n.quests = n.quests + 1 end
	for _ in pairs(self.db.recipeItems) do n.recipeItems = n.recipeItems + 1 end
	return n
end

NPG.DataStore = Store

-- SavedVariables are available once ADDON_LOADED fires for this addon (right inside LoadAddOn).
if _G.CreateFrame then
	local f = _G.CreateFrame("Frame")
	f:RegisterEvent("ADDON_LOADED")
	f:SetScript("OnEvent", function(frame, _, name)
		if name ~= ADDON then return end
		frame:UnregisterEvent("ADDON_LOADED")
		_G.NaesProfessionGuide_DataDB = Store:Init(_G.NaesProfessionGuide_DataDB)
		NPG:AttachData(Store)
	end)
end
