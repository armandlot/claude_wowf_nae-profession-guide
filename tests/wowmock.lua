-- Simulated game API, just enough for the addon to load and run outside the game.
-- Every value here is invented test data, not game data.
local M = { frames = {}, timers = {}, secret = {}, printed = {} }

local function noop() end

-- Generic frame/region: any unknown method is a no-op.
local Frame = {}
Frame.__index = function(t, k)
	local v = rawget(Frame, k)
	if v ~= nil then return v end
	return noop
end
function Frame:Show() self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end
function Frame:Hide() self.shown = false end
function Frame:IsShown() return self.shown end
function Frame:SetScript(name, fn) self.scripts[name] = fn end
function Frame:GetScript(name) return self.scripts[name] end
function Frame:HookScript(name, fn) self.hooks[name] = fn end
function Frame:RegisterEvent(e) self.events[e] = true end
function Frame:UnregisterEvent(e) self.events[e] = nil end
function Frame:CreateFontString() local f = M.newFrame(); f.text = ""; return f end
function Frame:CreateTexture() return M.newFrame() end
function Frame:SetText(t) self.text = t end
function Frame:GetText() return self.text end
function Frame:GetPoint() return "CENTER", nil, "CENTER", 10, 20 end
function Frame:GetChecked() return self.checked end
function Frame:SetChecked(v) self.checked = v end
function Frame:NumLines() return 0 end
function Frame:AddLine(t) self.lines[#self.lines + 1] = t end
function Frame:AddDoubleLine(a, b) self.lines[#self.lines + 1] = tostring(a) .. " | " .. tostring(b) end
function Frame:GetItem() return nil, self.itemLink end

function M.newFrame(name)
	local f = setmetatable({ scripts = {}, hooks = {}, events = {}, lines = {}, shown = true }, Frame)
	M.frames[#M.frames + 1] = f
	if name then _G[name] = f end
	return f
end

function M.fire(event, ...)
	for _, f in ipairs(M.frames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

-- World state used by the API below; tests change it.
M.items = {}        -- id -> { name, sell, class, sub, count, bagCount }
M.skills = {}       -- { {name, rank, max} }
M.trade = nil       -- { name, rank, max, recipes = { {name, type, item, made, reagents = {{id, count}}} } }
M.merchant = nil    -- { npc, faction, items = { {id, price, stack, avail} } }
M.trainer = nil     -- { npc, services = { {name, sub, cat, cost, level, skillName, skillRank, item} } }
M.tooltips = {}     -- id -> { lines }
M.locale = "enUS"
M.money = 1000000

function M.install(G)
	G = G or _G
	G.GetLocale = function() return M.locale end
	G.CreateFrame = function(_, name) return M.newFrame(name) end
	G.UIParent = M.newFrame()
	G.WorldFrame = M.newFrame()
	G.GameTooltip = M.newFrame()
	G.ItemRefTooltip = M.newFrame()
	G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) M.printed[#M.printed + 1] = msg end }
	G.UISpecialFrames = {}
	G.SlashCmdList = {}
	G.debugprofilestop = function() return os.clock() * 1000 end
	G.time = os.time
	G.C_Timer = { After = function(_, fn) fn() end }
	G.hooksecurefunc = function(name, fn)
		local orig = G[name]
		G[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
	end
	G.issecretvalue = function(v) return M.secret[v] == true end
	G.strsplit = function(sep, s)
		local out = {}
		for part in (s .. sep):gmatch("(.-)%" .. sep) do out[#out + 1] = part end
		return unpack(out)
	end

	-- Items
	G.GetItemInfo = function(id)
		local i = M.items[id]
		if not i then return nil end
		return i.name, "item:" .. id, 1, 1, 1, "Trade Goods", "Cloth", 20, "", 0, i.sell or 0
	end
	G.GetItemInfoInstant = function(id)
		local i = M.items[id] or {}
		return id, "", "", "", 0, i.class or 7, i.sub or 0
	end
	G.GetItemCount = function(id, bank)
		local i = M.items[id] or {}
		return bank and (i.count or 0) or (i.bagCount or i.count or 0)
	end
	G.ITEM_MIN_SKILL = "Requires %s (%d)"
	G.ITEM_REQ_REPUTATION = "Requires %s - %s"
	G.SPELL_REAGENTS = "Reagents: %s"
	G.C_TooltipInfo = {
		GetItemByID = function(id)
			local lines = {}
			for _, t in ipairs(M.tooltips[id] or {}) do lines[#lines + 1] = { leftText = t } end
			return { lines = lines }
		end,
	}

	-- Spells and skills
	local SPELLS = { [3908] = "Tailoring", [2259] = "Alchemy", [2575] = "Mining", [2656] = "Smelting", [7411] = "Enchanting" }
	G.GetSpellInfo = function(id) return SPELLS[id] end
	G.GetNumSkillLines = function() return #M.skills end
	G.GetSkillLineInfo = function(i)
		local s = M.skills[i]
		return s.name, false, false, s.rank, 0, 0, s.max
	end
	G.UnitLevel = function() return M.level or 60 end
	G.UnitFactionGroup = function(unit) if unit == "player" then return "Alliance" end return M.npcFaction end
	G.UnitName = function(unit) if unit == "npc" then return M.npcName end return "Player" end
	G.UnitGUID = function(unit) if unit == "npc" then return M.npcGUID end end
	G.GetRealZoneText = function() return M.zone or "Elwynn Forest" end
	G.GetMoney = function() return M.money end

	-- Trade skill window
	G.GetTradeSkillLine = function()
		if not M.trade then return "UNKNOWN", 0, 0 end
		return M.trade.name, M.trade.rank, M.trade.max
	end
	G.GetNumTradeSkills = function() return M.trade and #M.trade.recipes or 0 end
	G.GetTradeSkillInfo = function(i) local r = M.trade.recipes[i]; return r.name, r.type, 0, true end
	G.GetTradeSkillItemLink = function(i) local r = M.trade.recipes[i]; return r.item and ("|Hitem:" .. r.item .. ":0|h[x]|h") end
	G.GetTradeSkillNumMade = function(i) local r = M.trade.recipes[i]; return r.made or 1, r.made or 1 end
	G.GetTradeSkillNumReagents = function(i) return #M.trade.recipes[i].reagents end
	G.GetTradeSkillReagentInfo = function(i, j)
		local g = M.trade.recipes[i].reagents[j]
		return (M.items[g.id] or {}).name, nil, g.count, 0
	end
	G.GetTradeSkillReagentItemLink = function(i, j) return "item:" .. M.trade.recipes[i].reagents[j].id end

	-- Merchant
	G.GetMerchantNumItems = function() return M.merchant and #M.merchant.items or 0 end
	G.GetMerchantItemLink = function(i) return "item:" .. M.merchant.items[i].id end
	G.GetMerchantItemInfo = function(i)
		local it = M.merchant.items[i]
		return (M.items[it.id] or {}).name, nil, it.price, it.stack or 1, it.avail or -1, true, true, false
	end
	G.BuyMerchantItem = function() end

	-- Trainer
	G.GetNumTrainerServices = function() return M.trainer and #M.trainer.services or 0 end
	G.GetTrainerServiceInfo = function(i) local s = M.trainer.services[i]; return s.name, s.sub, s.cat end
	G.GetTrainerServiceCost = function(i) return M.trainer.services[i].cost end
	G.GetTrainerServiceLevelReq = function(i) return M.trainer.services[i].level end
	G.GetTrainerServiceSkillReq = function(i) local s = M.trainer.services[i]; return s.skillName, s.skillRank, true end
	G.GetTrainerServiceItemLink = function(i) local s = M.trainer.services[i]; return s.item and ("item:" .. s.item) end
	G.BuyTrainerService = function() end

	-- Loot
	G.GetNumLootItems = function() return M.loot and #M.loot or 0 end
	G.GetLootSlotLink = function(i) return "item:" .. M.loot[i].id end
	G.GetLootSourceInfo = function(i) return M.loot[i].guid end

	-- Addon loading
	G.LoadAddOn = function(name)
		if M.loadAddOn then return M.loadAddOn(name) end
		return false, "MISSING"
	end
end

return M
