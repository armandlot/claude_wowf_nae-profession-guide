-- Item tooltips: for reagents of the current plan, the price, its source and its date,
-- how many are needed, how many are in bags/bank, and the most worth paying.
local _, ns = ...
local Tooltip = {}
ns.Tooltip = Tooltip

local function L(k) return ns.L[k] end

function Tooltip.Add(tt, id)
	if not id or not ns.db or not ns.db.settings.tooltips then return end
	local it, info = ns.Planner:ItemUse(id)
	if not it then return end
	tt:AddLine(" ")
	tt:AddLine("Nae's Profession Guide", 0.4, 0.8, 1)
	ns.UI.FillItemTooltip(tt, it, info)
end

local function fromTooltip(tt)
	if not tt or not tt.GetItem then return nil end
	local _, link = tt:GetItem()
	return ns.ItemIDFromLink(link)
end

function Tooltip:Attach()
	local TDP, Enum = _G.TooltipDataProcessor, _G.Enum
	if TDP and TDP.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
		TDP.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tt, data)
			local id = data and ns.Num(data.id) or fromTooltip(tt)
			Tooltip.Add(tt, id)
		end)
		return
	end
	for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
		local tt = _G[name]
		if tt and tt.HookScript then
			tt:HookScript("OnTooltipSetItem", function(self) Tooltip.Add(self, fromTooltip(self)) end)
		end
	end
end

return Tooltip
