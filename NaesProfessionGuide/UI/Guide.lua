-- Guide window: current step, the plan's steps, the shopping list, planned vs real spending.
-- Display only: buttons change what is shown or print where to go, nothing else.
local _, ns = ...
local UI = { tab = "steps", offset = 0 }
ns.UI = UI

local ROWS, ROW_H, WIDTH, HEIGHT = 14, 18, 470, 590
local COLORS = { orange = "ffff8040", yellow = "ffffff00", green = "ff40c040", grey = "ff808080", red = "ffff2020" }

local function L(k) return ns.L[k] end
local function money(c) return ns.FormatMoney(c) end
local function colorize(text, color) return "|c" .. (COLORS[color] or "ffffffff") .. text .. "|r" end
local function itemName(id) return ns.ItemName(id) end
local function solid(tex, r, g, b, a)
	if tex.SetColorTexture then tex:SetColorTexture(r, g, b, a) else tex:SetTexture(r, g, b, a) end
end

---------------------------------------------------------------------------
-- Text helpers (also used by the tooltip module and /npg commands)
---------------------------------------------------------------------------
function UI.DescribeAcq(choice)
	local out = {}
	if not choice then return out end
	local function where(npc, zone) return string.format("%s (%s)", npc or L("UNKNOWN_NPC"), zone or L("UNKNOWN_ZONE")) end
	local k = choice.kind
	if k == "trainer" then
		out[#out + 1] = string.format(L("ACQ_TRAINER"), where(choice.npc, choice.zone))
	elseif k == "vendor" then
		local extra = choice.limited and (" — " .. L("LIMITED_STOCK")) or ""
		out[#out + 1] = string.format(L("ACQ_VENDOR"), where(choice.npc, choice.zone)) .. extra
	elseif k == "ah" then
		out[#out + 1] = string.format(L("ACQ_AH"), choice.source or "?", ns.FormatAge(choice.age))
	end
	for _, w in ipairs(choice.where or choice.alt or {}) do
		if w.kind == "drop" then out[#out + 1] = string.format(L("ACQ_DROP"), where(w.npc, w.zone))
		elseif w.kind == "quest" then out[#out + 1] = string.format(L("ACQ_QUEST"), w.quest or "?", where(w.npc, w.zone))
		elseif w.kind == "rep" then out[#out + 1] = string.format(L("ACQ_REP"), where(w.npc, w.zone))
		else out[#out + 1] = L("ACQ_UNKNOWN") end
	end
	if choice.hard then out[#out + 1] = choice.excluded and L("HARD_EXCLUDED") or L("HARD_NOTE") end
	return out
end

local KIND_LABEL = {
	owned = "SRC_OWNED", made = "SRC_MADE", vendor = "SRC_VENDOR", ah = "SRC_AH", ahdeep = "SRC_AHDEEP",
	gather = "SRC_GATHER", craft = "SRC_CRAFT", estimate = "SRC_ESTIMATE",
}

function UI.StepTitle(st)
	return string.format(L("STEP_LINE"), st.craftsN, st.recipe.name or "?", st.from, st.to)
end

function UI.FillStepTooltip(tt, st)
	tt:AddLine(UI.StepTitle(st), 1, 1, 1)
	local th = st.cand.th
	tt:AddLine(string.format(L("THRESHOLDS"), th.orange, th.yellow, th.green, th.grey)
		.. (th.estimated and (" " .. L("ESTIMATED")) or ""), 0.8, 0.8, 0.8)
	tt:AddDoubleLine(L("GROSS"), money(st.gross))
	tt:AddDoubleLine(L("RESALE"), money(st.resale))
	local r = ns.Planner.result
	local info = st.recipe.item and r and r.ctx and r.ctx:Info(st.recipe.item)
	if info and info.ah then
		tt:AddDoubleLine("  " .. L("SRC_AH"), ns.Prices:Describe(info.ah), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
	end
	if info and (info.vsell or 0) > 0 then
		tt:AddDoubleLine("  " .. L("SRC_VENDOR"), money(info.vsell), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
	end
	if st.sale and (st.sale.ah or 0) > 0 then
		tt:AddLine(string.format(L("RESALE_SPLIT"), st.sale.ah, st.sale.vendor or 0), 0.7, 0.7, 0.7)
	end
	tt:AddDoubleLine(L("NET"), money(st.net))
	if st.acqChoice then
		tt:AddDoubleLine(L("RECIPE_COST"), money(st.acq or 0))
		for _, line in ipairs(UI.DescribeAcq(st.acqChoice)) do tt:AddLine(line, 1, 0.82, 0) end
	end
	tt:AddLine(" ")
	for _, l in ipairs(st.reagents) do
		local label = L(KIND_LABEL[l.kind] or "SRC_AH")
		local detail = ""
		if l.source then detail = string.format(" (%s, %s)", l.source, ns.FormatAge(l.age))
		elseif l.npc then detail = string.format(" (%s, %s)", l.npc, l.zone or "?") end
		local indent = string.rep("  ", l.depth or 0)
		tt:AddDoubleLine(string.format("%s%.1f × %s", indent, l.n, itemName(l.id)), label .. " " .. money(l.unit) .. detail, 1, 1, 1, 0.8, 0.8, 0.8)
	end
end

function UI.FillItemTooltip(tt, it, info)
	tt:AddDoubleLine(L("NEED"), string.format("%d", math.ceil(it.need - 1e-6)))
	tt:AddDoubleLine(L("IN_BAGS"), string.format(L("BAGS_BANK"), it.bags or 0, math.max(0, it.bank or 0)))
	if it.owned > 0 then tt:AddDoubleLine(L("SRC_OWNED"), string.format("%d", math.ceil(it.owned - 1e-6))) end
	if it.made > 0 then tt:AddDoubleLine(L("SRC_MADE"), string.format("%d", math.ceil(it.made - 1e-6))) end
	if it.craft > 0 then tt:AddDoubleLine(L("SRC_CRAFT"), string.format("%d", math.ceil(it.craft - 1e-6))) end
	if it.vendor > 0 then
		local v = it.vendorInfo or {}
		tt:AddDoubleLine(string.format("%s: %d", L("SRC_VENDOR"), math.ceil(it.vendor - 1e-6)),
			string.format("%s (%s, %s)", money(v.price), v.npc or "?", v.zone or "?"))
	end
	if it.ah > 0 then
		tt:AddDoubleLine(string.format("%s: %d", L("SRC_AH"), math.ceil(it.ah - 1e-6)), ns.Prices:Describe(it.price))
		if it.price and it.price.qty then tt:AddDoubleLine(L("AH_QTY"), tostring(it.price.qty)) end
		if it.maxPrice then tt:AddDoubleLine(L("MAX_PRICE"), money(it.maxPrice), 1, 0.82, 0) end
	elseif info and info.ah then
		tt:AddDoubleLine(L("SRC_AH"), ns.Prices:Describe(info.ah))
	end
	if it.gather > 0 then tt:AddDoubleLine(L("SRC_GATHER"), string.format("%d", math.ceil(it.gather - 1e-6))) end
	if it.estimate > 0 then tt:AddLine(L("PRICE_ESTIMATED"), 1, 0.5, 0.5) end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function button(parent, text, w, h)
	local b = _G.CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, h or 20)
	b:SetText(text)
	return b
end

local function check(parent, label, get, set)
	local c = _G.CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetSize(22, 22)
	local fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", c, "RIGHT", 0, 1)
	fs:SetText(label)
	c.label = fs
	c:SetScript("OnShow", function(self) self:SetChecked(get()) end)
	c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
	return c
end

function UI:Create()
	if self.frame then return self.frame end
	local template = _G.BackdropTemplateMixin and "BackdropTemplate" or nil
	local f = _G.CreateFrame("Frame", "NaesProfessionGuideFrame", _G.UIParent, template)
	self.frame = f
	f:SetSize(WIDTH, HEIGHT)
	local pos = ns.db.ui
	f:SetPoint(pos.point or "CENTER", _G.UIParent, pos.point or "CENTER", pos.x or 0, pos.y or 0)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 },
		})
	end
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, _, x, y = self:GetPoint()
		ns.db.ui.point, ns.db.ui.x, ns.db.ui.y = point, x, y
	end)
	f:SetScript("OnShow", function() UI:Update() end)
	f:Hide()
	if type(_G.UISpecialFrames) == "table" then table.insert(_G.UISpecialFrames, "NaesProfessionGuideFrame") end

	local close = _G.CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -4, -4)

	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	f.title:SetPoint("TOPLEFT", 16, -14)
	f.title:SetText("Nae's Profession Guide")
	f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4)

	-- Plan selector
	f.modes = {}
	local prev
	for i, mode in ipairs(ns.Planner.MODES) do
		local b = button(f, L("MODE_" .. mode:upper()), 145)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -56) end
		b:SetScript("OnClick", function()
			ns.db.settings.mode = mode
			UI.offset = 0
			UI:Update()
		end)
		f.modes[i] = b
		b.mode = mode
		prev = b
	end

	f.summary = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.summary:SetPoint("TOPLEFT", 16, -84)
	f.summary:SetWidth(WIDTH - 32)
	f.summary:SetJustifyH("LEFT")
	f.compare = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.compare:SetPoint("TOPLEFT", f.summary, "BOTTOMLEFT", 0, -3)
	f.compare:SetWidth(WIDTH - 32)
	f.compare:SetJustifyH("LEFT")

	-- Current step
	local cur = _G.CreateFrame("Frame", nil, f)
	cur:SetPoint("TOPLEFT", 12, -120)
	cur:SetSize(WIDTH - 24, 56)
	cur.bg = cur:CreateTexture(nil, "BACKGROUND")
	cur.bg:SetAllPoints()
	solid(cur.bg, 1, 0.82, 0, 0.12)
	cur.head = cur:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	cur.head:SetPoint("TOPLEFT", 6, -5)
	cur.head:SetText(L("CURRENT_STEP"))
	cur.text = cur:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	cur.text:SetPoint("TOPLEFT", cur.head, "BOTTOMLEFT", 0, -3)
	cur.text:SetWidth(WIDTH - 150)
	cur.text:SetJustifyH("LEFT")
	cur.cost = cur:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cur.cost:SetPoint("TOPLEFT", cur.text, "BOTTOMLEFT", 0, -2)
	cur:EnableMouse(true)
	cur:SetScript("OnEnter", function(self)
		if not self.step then return end
		_G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		UI.FillStepTooltip(_G.GameTooltip, self.step)
		_G.GameTooltip:Show()
	end)
	cur:SetScript("OnLeave", function() _G.GameTooltip:Hide() end)
	cur.missing = button(cur, L("MISSING_RECIPE"), 120)
	cur.missing:SetPoint("RIGHT", -6, 0)
	cur.missing:SetScript("OnEnter", function(self)
		local st = cur.step
		if not (st and st.acqChoice) then return end
		_G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		_G.GameTooltip:AddLine(st.recipe.name or "?", 1, 1, 1)
		for _, line in ipairs(UI.DescribeAcq(st.acqChoice)) do _G.GameTooltip:AddLine(line, 1, 0.82, 0, true) end
		_G.GameTooltip:Show()
	end)
	cur.missing:SetScript("OnLeave", function() _G.GameTooltip:Hide() end)
	cur.missing:SetScript("OnClick", function()
		local st = cur.step
		if not (st and st.acqChoice) then return end
		ns.Print(string.format(L("MISSING_PRINT"), st.recipe.name or "?"))
		for _, line in ipairs(UI.DescribeAcq(st.acqChoice)) do ns.Print("  " .. line) end
	end)
	f.cur = cur

	-- Tabs
	f.tabSteps = button(f, L("TAB_STEPS"), 110)
	f.tabSteps:SetPoint("TOPLEFT", 14, -182)
	f.tabSteps:SetScript("OnClick", function() UI.tab = "steps"; UI.offset = 0; UI:Update() end)
	f.tabShop = button(f, L("TAB_SHOPPING"), 110)
	f.tabShop:SetPoint("LEFT", f.tabSteps, "RIGHT", 4, 0)
	f.tabShop:SetScript("OnClick", function() UI.tab = "shopping"; UI.offset = 0; UI:Update() end)
	f.recalc = button(f, L("RECALC"), 100)
	f.recalc:SetPoint("TOPRIGHT", -14, -182)
	f.recalc:SetScript("OnClick", function() ns.Planner:Request("button", 0) end)

	-- List
	f.rows = {}
	for i = 1, ROWS do
		local r = _G.CreateFrame("Button", nil, f)
		r:SetSize(WIDTH - 28, ROW_H)
		r:SetPoint("TOPLEFT", 14, -206 - (i - 1) * ROW_H)
		r.hl = r:CreateTexture(nil, "BACKGROUND")
		r.hl:SetAllPoints()
		solid(r.hl, 1, 0.82, 0, 0.18)
		r.hl:Hide()
		r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.left:SetPoint("LEFT", 4, 0)
		r.left:SetWidth(WIDTH - 150)
		r.left:SetJustifyH("LEFT")
		r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.right:SetPoint("RIGHT", -4, 0)
		r.right:SetJustifyH("RIGHT")
		r:SetScript("OnEnter", function(self)
			if not self.entry then return end
			_G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			UI:FillEntryTooltip(_G.GameTooltip, self.entry)
			_G.GameTooltip:Show()
		end)
		r:SetScript("OnLeave", function() _G.GameTooltip:Hide() end)
		f.rows[i] = r
	end
	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(_, delta)
		UI.offset = math.max(0, UI.offset - delta * 3)
		UI:Update()
	end)

	-- Options
	local set = ns.db.settings
	f.optBags = check(f, L("OPT_BAGS"), function() return set.useOwned end, function(v) set.useOwned = v; ns.Planner:Request("opt", 0) end)
	f.optBags:SetPoint("TOPLEFT", 14, -210 - ROWS * ROW_H)
	f.optResale = check(f, L("OPT_RESALE"), function() return set.resale end, function(v) set.resale = v; ns.Planner:Request("opt", 0) end)
	f.optResale:SetPoint("LEFT", f.optBags.label, "RIGHT", 12, -1)
	f.optGather = check(f, L("OPT_GATHER"), function() return set.gather end, function(v) set.gather = v; ns.Planner:Request("opt", 0) end)
	f.optGather:SetPoint("LEFT", f.optResale.label, "RIGHT", 12, -1)

	f.track = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.track:SetPoint("BOTTOMLEFT", 16, 34)
	f.track:SetWidth(WIDTH - 32)
	f.track:SetJustifyH("LEFT")
	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.status:SetPoint("BOTTOMLEFT", 16, 16)
	f.status:SetWidth(WIDTH - 32)
	f.status:SetJustifyH("LEFT")
	return f
end

---------------------------------------------------------------------------
-- Entries of the list
---------------------------------------------------------------------------
function UI:Entries(result, plan, rank)
	local list = {}
	if self.tab == "shopping" then
		for _, it in ipairs(result.shopping[plan.mode] or {}) do list[#list + 1] = { kind = "item", item = it } end
		return list
	end
	local pending = {}
	for _, t in ipairs(result.training or {}) do pending[#pending + 1] = t end
	local function flushTraining(upTo)
		while pending[1] and pending[1].atSkill < upTo do
			list[#list + 1] = { kind = "train", train = table.remove(pending, 1) }
		end
	end
	for _, st in ipairs(plan.steps) do
		flushTraining(st.to)
		list[#list + 1] = { kind = "step", step = st, current = rank >= st.from and rank < st.to }
	end
	flushTraining(math.huge)
	if not plan.complete then list[#list + 1] = { kind = "gap", at = plan.reached } end
	return list
end

function UI:FillEntryTooltip(tt, e)
	if e.kind == "step" then
		UI.FillStepTooltip(tt, e.step)
	elseif e.kind == "train" then
		local t = e.train.tier
		tt:AddLine(L("TIER_" .. t.key), 1, 1, 1)
		tt:AddDoubleLine(L("COST"), money(t.cost))
		tt:AddDoubleLine(L("LEVEL_REQ"), tostring(t.level))
		tt:AddLine(t.fromTrainer and L("TIER_READ") or L("TIER_DEFAULT"), 0.7, 0.7, 0.7, true)
	elseif e.kind == "item" then
		tt:AddLine(itemName(e.item.id), 1, 1, 1)
		local r = ns.Planner.result
		UI.FillItemTooltip(tt, e.item, r and r.ctx and r.ctx:Info(e.item.id))
	elseif e.kind == "gap" then
		tt:AddLine(L("GAP_HELP"), 1, 0.5, 0.5, true)
	end
end

local function entryText(e)
	if e.kind == "step" then
		local st = e.step
		local text = colorize(UI.StepTitle(st), st.color)
		if st.estimated then text = text .. " |cff999999*|r" end
		if st.acqChoice then text = text .. " |cffff8080[" .. L("NEW_RECIPE") .. "]|r" end
		return text, money(st.net + (st.acq or 0))
	elseif e.kind == "train" then
		local t = e.train.tier
		local text = string.format(L("TRAIN_LINE"), L("TIER_" .. t.key), e.train.atSkill)
		if e.train.blocked then text = text .. " |cffff4040" .. string.format(L("LEVEL_NEEDED"), t.level) .. "|r" end
		return "|cff80c0ff" .. text .. "|r", money(t.cost)
	elseif e.kind == "item" then
		local it = e.item
		local buy = math.ceil(it.ah + it.vendor - 1e-6)
		local where = {}
		if it.vendor > 0 then where[#where + 1] = L("SRC_VENDOR") end
		if it.ah > 0 then where[#where + 1] = L("SRC_AH") end
		if it.gather > 0 then where[#where + 1] = L("SRC_GATHER") end
		if it.craft > 0 then where[#where + 1] = L("SRC_CRAFT") end
		local text = string.format(L("SHOP_LINE"), buy, itemName(it.id), math.ceil(it.need - 1e-6), it.bags or 0)
		if #where > 0 then text = text .. " — " .. table.concat(where, ", ") end
		return text, it.maxPrice and (L("MAX_SHORT") .. " " .. money(it.maxPrice)) or ""
	elseif e.kind == "gap" then
		return "|cffff6060" .. string.format(L("GAP_LINE"), e.at) .. "|r", ""
	end
	return "", ""
end

---------------------------------------------------------------------------
-- Update
---------------------------------------------------------------------------
function UI:Update()
	local f = self.frame
	if not f or not f:IsShown() then return end
	local r = ns.Planner.result
	local mode = ns.db.settings.mode or "cheap"
	for _, b in ipairs(f.modes) do
		if b.mode == mode then b:LockHighlight() else b:UnlockHighlight() end
	end
	local status = {}
	if ns.Planner.computing then status[#status + 1] = L("COMPUTING") end
	f.cur.step = nil
	f.cur.missing:Hide()
	for _, row in ipairs(f.rows) do row:Hide() end

	if not r or r.status ~= "ok" then
		local msg = L("STATUS_" .. ((r and r.status) or "none"):upper())
		f.sub:SetText(r and r.prof and ns.Professions.LocalName(r.prof) or "")
		f.summary:SetText(msg)
		f.compare:SetText("")
		f.cur.text:SetText("")
		f.cur.cost:SetText("")
		f.track:SetText("")
		f.status:SetText(table.concat(status, " · "))
		return
	end

	local plan = r.plans[mode]
	local live = ns.Planner:Skill(r.prof) or r.rank
	f.sub:SetText(string.format("%s  %d / %d  (%s %d)", ns.Professions.LocalName(r.prof), live, r.target, L("MAX"), r.maxRank or 0))
	local t = plan.totals
	f.summary:SetText(string.format(L("SUMMARY"), money(t.gross), money(t.resale), money(t.net), money(t.acq), money(r.trainCost or 0)))
	local cmp = {}
	for _, m in ipairs(ns.Planner.MODES) do
		local p = r.plans[m]
		cmp[#cmp + 1] = string.format("%s: %s / %d", L("MODE_" .. m:upper()), money(p.totals.net + p.totals.acq), math.ceil(p.totals.crafts))
	end
	f.compare:SetText(table.concat(cmp, "   "))

	local _, cur = ns.Planner:CurrentStep(plan, live)
	if cur then
		f.cur.step = cur
		f.cur.text:SetText(colorize(UI.StepTitle(cur), ns.Model.Color(live, cur.cand.th)))
		f.cur.cost:SetText(string.format(L("STEP_COST"), money(cur.gross), money(cur.resale), money(cur.net)))
		if cur.acqChoice then f.cur.missing:Show() end
	else
		f.cur.text:SetText(plan.complete and L("STATUS_DONE") or string.format(L("GAP_LINE"), plan.reached))
		f.cur.cost:SetText("")
	end

	local entries = self:Entries(r, plan, live)
	self.offset = math.min(self.offset, math.max(0, #entries - ROWS))
	for i = 1, ROWS do
		local e = entries[i + self.offset]
		local row = f.rows[i]
		if e then
			local left, right = entryText(e)
			row.left:SetText(left)
			row.right:SetText(right)
			row.entry = e
			if e.current then row.hl:Show() else row.hl:Hide() end
			row:Show()
		end
	end

	local planned, tr = ns.Tracker:Planned(live)
	if planned then
		local diff = tr.spent - planned
		f.track:SetText(string.format(L("TRACK_LINE"), money(planned), money(tr.spent),
			(diff > 0 and "|cffff6060+" or "|cff60ff60") .. ns.FormatMoney(diff, true) .. "|r"))
	else
		f.track:SetText("")
	end
	local src = #r.sources > 0 and table.concat(r.sources, ", ") or L("NO_PRICE_SOURCE")
	status[#status + 1] = string.format(L("STATUS_LINE"), src, r.recipes)
	f.status:SetText(table.concat(status, " · "))
end

function UI:Toggle()
	local f = self:Create()
	if f:IsShown() then f:Hide() else f:Show() end
end

return UI
