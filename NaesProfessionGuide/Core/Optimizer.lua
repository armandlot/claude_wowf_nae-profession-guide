-- Optimizer: dynamic programming over skill points.
-- best[s] = cheapest expected way found to reach skill s. From every reached s, each usable
-- recipe may be crafted for a run of points (a "segment"); its cost is the expected number of
-- crafts times its reagents, minus the expected resale, plus obtaining the recipe the first time.
-- Each state carries the ledger of its path (what was bought, used and produced) so limited
-- stocks are shared along the plan: the 21st unit of an item with 20 on the auction house is
-- priced at the next way to get it, not at the auction price.
local _, ns = ...
local Optimizer = {}
ns.Optimizer = Optimizer

local Model, Costs = ns.Model, ns.Costs
local huge, min, ceil = math.huge, math.min, math.ceil

-- Segment lengths tried from each skill (plus colour changes and the target).
Optimizer.LENGTHS = { 1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25, 30, 40, 50, 60, 75, 100 }
-- "fast" plan: one craft weighs more than any gold amount, gold only breaks ties.
local CRAFT_WEIGHT = 1e9

Optimizer.MODES = { cheap = true, noresale = true, fast = true }

local function noop() end


-- Same item listed twice: one line, so the stock check sees the whole need at once.
local function mergeReagents(list)
	local out, at = {}, {}
	for _, g in ipairs(list) do
		local i = at[g.id]
		if i then out[i] = { id = g.id, count = out[i].count + g.count }
		else out[#out + 1] = { id = g.id, count = g.count }; at[g.id] = #out end
	end
	return out
end

-- Prepares the candidates: thresholds, prefix sums of expected crafts, acquisition cost.
function Optimizer.Prepare(ctx, recipes, target, yield)
	local Y = yield or noop
	local cands = {}
	for _, src in ipairs(recipes) do
		local r = src
		if src.reagents then
			r = setmetatable({ reagents = mergeReagents(src.reagents) }, { __index = src })
		end
		if r.reagents and #r.reagents > 0 and r.th then
			local acq, choice = Costs.Acquire(ctx, r)
			local cum, last = Model.Cumulative(r.th, target)
			cands[#cands + 1] = {
				recipe = r, key = r.key, th = r.th, cum = cum, last = last,
				acq = acq, acqChoice = choice, known = r.known,
				bounds = { r.th.yellow, r.th.green, r.th.grey },
			}
		end
		Y()
	end
	return cands
end

local function segmentCost(ctx, L, c, crafts, mode)
	local net = Costs.Segment(ctx, L, c.recipe, crafts, nil, mode == "noresale")
	if net == huge then return huge, huge end
	if mode == "fast" then return crafts * CRAFT_WEIGHT + net, net end
	return net, net
end

-- Replays the segment that reached state s on a copy of its predecessor's ledger: what it
-- really buys and uses. The estimate made while searching priced each reagent on its own;
-- the replay is the reference. Returns false when the replay finds the stock short.
local function materialize(ctx, best, s, noResale)
	local b = best[s]
	if b.ledger then return true end
	local p = best[b.pred]
	local L = Costs.CopyLedger(p.ledger)
	local rec = { reagents = {}, sale = {} }
	local net, gross, resale = Costs.Segment(ctx, L, b.cand.recipe, b.crafts, rec, noResale)
	if net == huge then return false end
	L.acq[b.cand.key] = true
	b.cost = b.cost + (net - b.est)
	b.ledger, b.rec, b.net, b.gross, b.resale = L, rec, net, gross, resale
	return true
end

-- opts = { from =, to =, mode =, yield = fn, cands = (from Prepare) }
function Optimizer.Run(ctx, opts)
	local s0, T, mode = opts.from, opts.to, opts.mode or "cheap"
	local Y = opts.yield or noop
	local cands = opts.cands
	local best = {}
	best[s0] = { cost = 0, ledger = Costs.NewLedger() }
	local noResale = mode == "noresale"

	for s = s0, T - 1 do
		if best[s] and not materialize(ctx, best, s, noResale) then best[s] = nil end
		Y()
		local b = best[s]
		if b then
			local L = b.ledger
			for ci = 1, #cands do
				local c = cands[ci]
				if c.acq < huge and c.th.orange <= s and s < c.last then
					local acq = (c.known or L.acq[c.key]) and 0 or c.acq
					local base = b.cost + (mode == "fast" and 0 or acq)
					local c0 = c.cum[s]
					local maxEnd = min(T, c.last)
					local function try(e)
						if e <= s or e > maxEnd then return end
						local crafts = c.cum[e] - c0
						local cost, net = segmentCost(ctx, L, c, crafts, mode)
						if cost ~= huge then
							local total = base + cost
							local cur = best[e]
							if not cur or total < cur.cost - 1e-6 then
								best[e] = { cost = total, pred = s, cand = c, crafts = crafts, acq = acq, est = net }
							end
						end
						Y()
					end
					for _, k in ipairs(Optimizer.LENGTHS) do
						if s + k > maxEnd then break end
						try(s + k)
					end
					for _, e in ipairs(c.bounds) do try(e) end
					try(maxEnd)
				end
			end
		end
	end

	-- Highest skill reached (the target, unless no known/obtainable recipe goes further).
	local reached = T
	while reached > s0 and not (best[reached] and materialize(ctx, best, reached, noResale)) do
		reached = reached - 1
	end
	return Optimizer.Build(ctx, best, s0, reached, T, mode, cands, Y)
end

-- Turns the DP states into steps, merging consecutive segments of the same recipe.
function Optimizer.Build(ctx, best, s0, reached, T, mode, cands, Y)
	local chain = {}
	local s = reached
	while s > s0 do
		local b = best[s]
		table.insert(chain, 1, { from = b.pred, to = s, b = b })
		s = b.pred
	end
	local steps = {}
	local totals = { gross = 0, resale = 0, net = 0, acq = 0, crafts = 0 }
	for _, seg in ipairs(chain) do
		local b, c = seg.b, seg.b.cand
		local last = steps[#steps]
		if last and last.key == c.key then
			last.to = seg.to
			last.crafts = last.crafts + b.crafts
			last.gross = last.gross + b.gross
			last.resale = last.resale + b.resale
			for _, l in ipairs(b.rec.reagents) do last.reagents[#last.reagents + 1] = l end
			last.sale.ah = (last.sale.ah or 0) + (b.rec.sale.ah or 0)
			last.sale.vendor = (last.sale.vendor or 0) + (b.rec.sale.vendor or 0)
			last.segments[#last.segments + 1] = seg
		else
			steps[#steps + 1] = {
				key = c.key, recipe = c.recipe, cand = c, from = seg.from, to = seg.to,
				crafts = b.crafts, gross = b.gross, resale = b.resale,
				acq = b.acq, acqChoice = (not c.known and not best[seg.from].ledger.acq[c.key]) and c.acqChoice or nil,
				reagents = ns.CopyFlat(b.rec.reagents), sale = ns.CopyFlat(b.rec.sale),
				color = Model.Color(seg.from, c.th), estimated = c.th.estimated,
				segments = { seg },
			}
		end
	end
	for _, st in ipairs(steps) do
		st.craftsN = ceil(st.crafts - 1e-6)
		st.net = st.gross - st.resale
		totals.gross = totals.gross + st.gross
		totals.resale = totals.resale + st.resale
		totals.acq = totals.acq + (st.acq or 0)
		totals.crafts = totals.crafts + st.crafts
		-- Slack against the best other single recipe over the same points: how much more the
		-- reagents of this step may cost before another recipe becomes cheaper.
		local L = best[st.from].ledger
		local own = st.net + (st.acq or 0)
		local alt = huge
		for _, c in ipairs(cands) do
			if c.key ~= st.key and c.acq < huge and c.th.orange <= st.from and st.to <= c.last then
				local crafts = c.cum[st.to] - c.cum[st.from]
				local net = Costs.Segment(ctx, L, c.recipe, crafts, nil, mode == "noresale")
				if net < huge then
					local a = net + ((c.known or L.acq[c.key]) and 0 or c.acq)
					if a < alt then alt = a end
				end
			end
			if Y then Y() end
		end
		st.alt = alt
		st.slack = (alt < huge) and (alt - own) or nil
	end
	totals.net = totals.gross - totals.resale
	return {
		mode = mode, from = s0, to = T, reached = reached, complete = reached >= T,
		steps = steps, totals = totals,
	}
end

return Optimizer
