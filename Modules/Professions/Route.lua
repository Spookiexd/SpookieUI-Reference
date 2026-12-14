-- Profession planner: the route (docs/mockups/profession-planner/SPEC.md v4.2, "Route rule"). Pure: no frames, no
-- events; it reads our own data (Data/Professions.lua, Data/ProfessionsRecipes.lua) and what it is handed, and returns
-- the steps. Tested at home by docs/harness/profroute.lua.
--
-- Skill-up chance at skill s (the game's rule): below yellow 1; from yellow to grey (grey - s) / (grey - yellow);
-- at grey or over 0. Green (from the midpoint of yellow and grey) is allowed only with opts.green.
--
-- Per skill point the route takes the recipe that is best for opts.prio:
--   "cost" (Cheapest, default): the lowest net copper per point = (reagents bought - what one craft sells for) /
--     chance, plus the recipe's learning cost spread over the points it can still give. Crafts break ties.
--   "fast" (Fastest): the fewest crafts per point (1 / chance); net copper breaks ties.
-- Consecutive points with the same recipe make one step. A rank's cap (Apprentice 75, ...) puts a Train step in.
--
-- Prices: reagent unit = the lower of a vendor's price (Data item rows) and opts.ahPrice(item); neither known -> the
-- recipe cannot be used. Owned items (opts.owned) are used before buying. A sale is the vendor price, or with
-- opts.sell == "ah" the AH price after the 5% cut when one is known (bind on pickup: vendor).
-- Learning: known recipes cost nothing; the trainer's price; a vendor recipe (opts.vendor), limited stock too
-- (opts.limited); a recipe item on the AH at its price (opts.ahRecipes, default on). Drops and quests are left out.

local _, ns = ...
ns.ProfessionRoute = ns.ProfessionRoute or {}
local R = ns.ProfessionRoute

local AH_CUT = 0.95
local CAST_SECONDS = 3 -- a craft's cast when nothing better is known
local TRAVEL_MINUTES = 5 -- a trip to a vendor for a recipe (Fastest only)
-- A vendor's item is bought on the AH only when the AH is at least this much cheaper (a trip to the AH for a copper
-- less is no saving: Coarse Thread, Fine Thread, Crystal Vial)
R.AH_OVER_VENDOR = 0.9
-- Selling on the AH costs a deposit that is lost when it does not sell: counted as a cost, the share of the vendor
-- price an 8-hour auction asks (Classic: 2 h 5%, 8 h 20%, 24 h 60% at your side's AH)
R.AH_DEPOSIT = 0.2
R.EXPENSIVE_TIMES = 4   -- a step this many times the median cost per point is expensive
R.EXPENSIVE_MIN = 20000 -- and at least 2 gold a point
R.EXPENSIVE_LOOKBACK = 5 -- the steps before it compared with

local function Data() return ns.Data and ns.Data.Professions end

-- item id -> { quality, stack, sell, buy, bop, name } from the packed item lines (memoised)
local itemMemo = {}
function R.Item(id)
	if not id or id == 0 then return nil end
	local hit = itemMemo[id]
	if hit ~= nil then return hit or nil end
	local P = Data()
	local blob = P and P.items
	local row = nil
	if blob then
		local s = blob:find("\n" .. id .. ":", 1, true)
		if s then
			local e = blob:find("\n", s + 1, true) or (#blob + 1)
			local line = blob:sub(s + 1 + #tostring(id) + 1, e - 1)
			local q, st, sell, buy, bop, name = line:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(.*)$")
			if q then row = { quality = tonumber(q), stack = tonumber(st), sell = tonumber(sell), buy = tonumber(buy), bop = bop == "1", name = name } end
		end
	end
	itemMemo[id] = row or false
	return row
end

-- An item's id by its English name (our data's), or nil (memoised).
local byName = {}
function R.ItemByName(name)
	if not name or name == "" then return nil end
	local hit = byName[name]
	if hit ~= nil then return hit or nil end
	local P = Data()
	local blob = P and P.items
	local id
	if blob then
		local plain = name:gsub("(%W)", "%%%1")
		id = tonumber(blob:match("\n(%d+):%d+,%d+,%d+,%d+,%d+," .. plain .. "\n"))
	end
	byName[name] = id or false
	return id
end

-- One recipe string -> a table.
function R.Parse(text)
	local spell, out, count, req, yellow, grey, reagents, recipeItem, sources =
		text:match("^(%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%S+) (%d+) (%S+)$")
	if not spell then return nil end
	local r = { spell = tonumber(spell), out = tonumber(out), count = tonumber(count), req = tonumber(req),
		yellow = tonumber(yellow), grey = tonumber(grey), recipeItem = tonumber(recipeItem), reagents = {}, sources = {} }
	r.green = math.floor((r.yellow + r.grey) / 2)
	if reagents ~= "-" then
		for id, n in reagents:gmatch("(%d+)%*(%d+)") do r.reagents[#r.reagents + 1] = { tonumber(id), tonumber(n) } end
	end
	if sources ~= "-" then
		for token in sources:gmatch("[^,]+") do r.sources[#r.sources + 1] = token end
	end
	return r
end

-- spell -> cast seconds, cooldown seconds (Data/ProfessionsCraft.lua; memoised)
local craftMemo = {}
function R.Craft(spell)
	local hit = craftMemo[spell]
	if hit then return hit[1], hit[2] end
	local P = Data()
	local blob = P and P.craft
	local cast, cd = CAST_SECONDS, 0
	if blob then
		local c, d = blob:match("\n" .. spell .. ":(%d*):(%d*)")
		if c and c ~= "" then cast = tonumber(c) / 1000 end
		if d and d ~= "" then cd = tonumber(d) end
	end
	craftMemo[spell] = { cast, cd }
	return cast, cd
end

-- A line's recipes; one with a cooldown (transmutes, Mooncloth) never carries a route: a point a day is no route.
function R.Recipes(line, yield)
	local P = Data()
	local list = {}
	for _, text in ipairs(P and P.recipes and P.recipes[line] or {}) do
		if yield then yield() end -- the first read of a line looks every craft time up (plantest: 40 ms cold)
		local r = R.Parse(text)
		if r then
			local cast, cd = R.Craft(r.spell)
			r.cast, r.cooldown = cast, cd
			if cd == 0 then list[#list + 1] = r end
		end
	end
	return list
end

function R.Chance(r, skill)
	if skill < r.yellow then return 1 end
	if skill >= r.grey then return 0 end
	return (r.grey - skill) / (r.grey - r.yellow)
end

-- What learning a recipe costs (copper, minutes), or nil when it cannot be learned with these options.
function R.LearnCost(r, opts)
	if opts.known and opts.known(r.spell) then return 0, 0 end
	-- what the pattern asks of you (build-professions.js, 2026-12-03): a reputation (R<faction>.<standing>) or a
	-- specialization (S<spell>) you do not have - not learnable, whatever sells it (Goblin patterns for a Gnomish
	-- engineer, Thorium Brotherhood plans at Neutral)
	for _, s in ipairs(r.sources) do
		local faction, standing = s:match("^R(%d+)%.(%d+)$")
		if faction and not (opts.repMet and opts.repMet(tonumber(faction), tonumber(standing))) then return nil end
		local spec = s:match("^S(%d+)$")
		if spec and not (opts.hasSpell and opts.hasSpell(tonumber(spec))) then return nil end
		-- your side's trainers teach it only after a quest (U<side><quest>): not before it is done
		local side, quest = s:match("^U([AH])(%d+)$")
		if side and side == opts.side and not (opts.questDone and opts.questDone(tonumber(quest))) then return nil end
	end
	local best, bestMin = nil, 0
	local function Take(c, m) if c and (not best or c < best) then best, bestMin = c, m end end
	-- 0.99.417 (Alchemy 1-275, the user 2026-12-06: Recipe: Rage Potion and Recipe: Great Rage Potion bought, then the
	-- route dropped both): a pattern you own (bags, bank, mail, on its way) costs what it would sell to a vendor
	if r.recipeItem and r.recipeItem > 0 and opts.owned and opts.owned(r.recipeItem) > 0 then
		local item = R.Item(r.recipeItem)
		Take(item and item.sell or 0, 0)
	end
	for _, s in ipairs(r.sources) do
		local cost = s:match("^T(%d+)@")
		if cost then Take(tonumber(cost), 0) end
		-- (opts.soldOut[spell][npc]: a vendor seen without the pattern this session - PlannerRun.lua; the route is
		-- recalculated without it, the user 2026-12-03: "...")
		local npc, price, limited = s:match("^V(%d+)%.(%d+)(%.?L?)$")
		local gone = npc and opts.soldOut and opts.soldOut[r.spell] and opts.soldOut[r.spell][tonumber(npc)]
		if price and not gone and opts.vendor ~= false and (limited == "" or opts.limited) then Take(tonumber(price), TRAVEL_MINUTES) end
	end
	-- the recipe item on the AH: only while it is listed - not when the route's own search found none (opts.ahLeft 0),
	-- and in the game only when the newest scan saw it (opts.ahRecipePrice: a price from an older scan is a pattern sold
	-- days ago). The user 2026-12-05, Barbaric Leggings for an Alliance friend: "..." - the search found none, the replan priced the old price again.
	local listed = opts.ahLeft and r.recipeItem and opts.ahLeft[r.recipeItem]
	local ahRecipe = opts.ahRecipePrice or opts.ahPrice
	if r.recipeItem and r.recipeItem > 0 and opts.ahRecipes ~= false and ahRecipe and listed ~= 0 then
		Take(ahRecipe(r.recipeItem), 0)
	end
	-- a recipe learned with the profession itself (no source, no recipe item, trainable from 1)
	-- (the client's mark, the B token - not "no source known": a new recipe with no known source is not yours)
	if not best then for _, s in ipairs(r.sources) do if s == "B" then Take(0, 0) break end end end
	return best, bestMin
end

local function VendorBuy(id)
	local item = R.Item(id)
	return item and item.buy and item.buy > 0 and item.buy or nil
end

-- What n units of an item cost when `done` units of it are already planned (done below 0: that many still owned,
-- counted at what they would sell for: HeldValue).
-- Each unit is the cheaper of a vendor (any amount) and the next AH listing on the item's ladder (opts.ahLadder:
-- { unit, count, ... } cheapest first); past the ladder's last unit the last step's price, and `short` is set. No
-- ladder: opts.ahPrice as one flat price. nil when no price is known at all.
-- What one unit you own is worth: what selling it would bring, as the route sells (the Sell choice: the vendor, or the
-- AH after its cut and deposit, never below the vendor). The user 2026-12-03: "..." - using them costs what they would have sold for.
local function HeldValue(id, opts)
	local item = R.Item(id)
	if not item then return 0 end
	local vendor = item.sell or 0
	if opts.sell == "ah" and not item.bop and opts.ahPrice then
		local ah = opts.ahPrice(id)
		if ah then return math.max(vendor, math.floor(ah * AH_CUT) - math.floor(vendor * R.AH_DEPOSIT)) end
	end
	return vendor
end

local BuyMarket
local function Buy(id, n, done, opts)
	if n <= 0 then return 0 end
	local free = done < 0 and math.min(n, -done) or 0
	local held = free > 0 and free * HeldValue(id, opts) or 0
	n, done = n - free, math.max(0, done)
	if n <= 0 then return held end
	local cost, short, made = BuyMarket(id, n, done, opts)
	if cost == nil then return nil end
	return cost + held, short, made
end
-- n units bought (none of them owned), `done` of the item already planned.
function BuyMarket(id, n, done, opts)
	local vendor = VendorBuy(id)
	-- made from cheaper materials with a recipe you already have (Light Leather from Ruined Leather Scraps; opts.makeUnit,
	-- set by R.Plan): the third return is how many of n are made
	local make = opts.makeUnit and opts.makeUnit(id, n)
	local ladder = opts.ahLadder and opts.ahLadder(id)
	if not ladder then
		local ah = opts.ahPrice and opts.ahPrice(id)
		local unit = vendor and ah and (ah < vendor * R.AH_OVER_VENDOR and ah or vendor) or vendor or ah
		if make and (not unit or make < unit) then return make * n, nil, n end
		return unit and unit * n or nil
	end
	local cost, skip, short = 0, done, false
	local lastPrice
	for i = 1, #ladder - 1, 2 do
		local price, count = ladder[i], ladder[i + 1]
		lastPrice = price
		if (vendor and price >= vendor * R.AH_OVER_VENDOR) or (make and price >= make) then break end
		if skip >= count then skip = skip - count
		else
			local take = math.min(n, count - skip)
			cost, n, skip = cost + take * price, n - take, 0
			if n <= 0 then return cost end
		end
	end
	if make and (not vendor or make < vendor) then return cost + n * make, nil, n end
	if vendor then return cost + n * vendor end
	return cost + n * lastPrice, true
end
R.Buy = Buy
-- { lesser, greater }: Magic, Astral, Mystic, Nether, Eternal essences
R.ESSENCES = { { 10938, 10939 }, { 10998, 11082 }, { 11134, 11135 }, { 11174, 11175 }, { 16202, 16203 } }

-- A ladder ({ unit, count, ... }) cut to its first n units; n nil = as it is. None left keeps the first price with no
-- units, so Buy prices the need and says short.
function R.CapLadder(ladder, n)
	if not ladder or n == nil then return ladder end
	local out, have = {}, 0
	for i = 1, #ladder - 1, 2 do
		if have >= n then break end
		local take = math.min(ladder[i + 1], n - have)
		out[#out + 1], out[#out + 2] = ladder[i], take
		have = have + take
	end
	if #out == 0 and ladder[1] then out[1], out[2] = ladder[1], 0 end
	return #out > 0 and out or nil
end
-- An intermediate is made only when that saves this share of buying it (CJ's rule of thumb: making must pay)
R.MAKE_SAVES = 0.95
-- Mining: its smelting recipes make bars for the other lines (the makers below)
R.SMELT_LINE = 186

local function Usable(r, opts)
	for _, rg in ipairs(r.reagents) do
		if not Buy(rg[1], 1, 0, opts) then return false end
	end
	return true
end

local VENDOR_SALE = { sell = "vendor" }
local function SaleValue(r, opts)
	local item = R.Item(r.out)
	if not item then return 0 end
	local vendor = (item.sell or 0) * r.count
	if opts.sell == "ah" and not item.bop and opts.ahPrice then
		local ah = opts.ahPrice(r.out)
		if ah then
			local deposit = math.floor((item.sell or 0) * R.AH_DEPOSIT)
			return math.max(vendor, (math.floor(ah * AH_CUT) - deposit) * r.count)
		end
	end
	return vendor
end

-- opts: line, from, to, prio ("cost" | "fast"), sell ("vendor" | "ah"), green, vendor, limited, ahRecipes,
-- ahPrice(item) -> copper | nil, owned(item) -> count, known(spell) -> bool, rankCap (the cap trained now)
local PlanCore
-- The route, then smoothed (the user 2026-12-01, CJ's idea "no zigzag"): a short craft step (under SMOOTH_MIN points)
-- is tried with the recipe of the step before it for its points; kept when the whole route costs at most SMOOTH_TOL (or
-- SMOOTH_PCT of its materials) more and gets as far. Fewer recipes to learn and fewer switches. Cheapest only.
R.SMOOTH_MIN, R.SMOOTH_TOL, R.SMOOTH_PCT, R.SMOOTH_TRIES = 5, 10000, 0.03, 6
R.DP_AVOID, R.DP_TRIP_SECONDS = 1e7, 600 -- (the shortest route, PlanCore: a point to keep away from; a trip's time)
local PlanSmooth
-- Green recipes (0.99.387; the user 2026-12-04, reports 093756 / 093812: with "..." ticked Cheapest gave a
-- route both dearer and longer - "how can it even be an option?" - and his answer: the planner decides). With opts.green
-- nil both routes are made: the one that takes a green recipe only where nothing else gives a point, and the one that
-- lets green recipes compete. The second is taken only when it is better at what was asked - Cheapest: at least
-- GREEN_GAIN copper more in total; Fastest: less time - or gets further. plan.greens says which. An explicit opts.green
-- (true / false) plans that one way (the harness, another planner's picks).
R.GREEN_GAIN = 10000
-- What a route is worth when two are held against each other: its total, less the threshold of each trip it makes to
-- a place off the way (opts.tripMin: a trip has to save that much - PlanCore's rule, here for whole routes).
local function Worth(opts, plan)
	return (plan.totals.pickNet or plan.totals.net) - (plan.trips or 0) * (opts.tripMin or 0)
end
-- a is the better route for what was asked, by more than gain (copper for Cheapest, seconds for Fastest).
local function BetterRoute(opts, a, b, gain)
	if a.reached ~= b.reached then return a.reached > b.reached end
	if (a.totals.unforced or 0) ~= (b.totals.unforced or 0) then return (a.totals.unforced or 0) < (b.totals.unforced or 0) end
	-- Not at any price (measured on a real scan, 2026-12-04: a Fastest Blacksmithing route 32 minutes shorter cost 549
	-- gold more; a Cheapest First Aid route 6 gold cheaper took 26 minutes longer): Cheapest takes a longer route only
	-- when it saves MINUTE_WORTH for each minute more; Fastest takes a dearer one only up to MINUTE_PRICE for each
	-- minute saved.
	local longer = (a.totals.seconds - b.totals.seconds) / 60
	if opts.prio == "fast" then
		if -longer * 60 < (gain and 1 or 0.5) then return false end
		return Worth(opts, b) - Worth(opts, a) <= -longer * R.MINUTE_PRICE
	end
	return Worth(opts, a) - Worth(opts, b) >= math.max(gain or 1, longer * R.MINUTE_WORTH)
end
R.MINUTE_WORTH, R.MINUTE_PRICE = 1000, 50000
-- Two ways to a route (0.99.388; the user 2026-12-04: "...", and of a crafting planner
-- he trusts: "I think theirs is good" - its idea, not its code): point by point, each point the best recipe there
-- (PlanCore as it was), and the shortest route - the cheapest chain of recipes over all the points at once (PlanCore
-- with opts.dp: it sees that a recipe a little dearer now saves learning another one later, which point by point
-- cannot). Both are walked for real, with the Auction House's ladders and what you own; the shortest one is taken only
-- when its walked total is better. opts.dp = false: point by point alone.
local function BestOf(opts)
	local plan = PlanSmooth(opts)
	if opts.dp == false or opts.force then return plan end
	local short = PlanSmooth(setmetatable({ dp = true }, { __index = opts }))
	if BetterRoute(opts, short, plan) then
		short.shortest = true
		return short
	end
	return plan
end
-- The route you are on (opts.keep(skill) -> its recipe's spell there): a new calculation takes the place of it only when
-- it is better by KEEP_GAIN. 0.99.418 (the audit after the user's Alchemy 1-275, 2026-12-06: owning exactly what the
-- Blacksmithing route needs from 75, the calculation from 75 chose another route - +31.6 gold kept, -18.1 gold new, with
-- 60 gold of what was bought left over): point by point, what you own is spent on the first recipe that can use it,
-- so a route worked out again around bought materials can be far worse than the one they were bought for.
R.KEEP_GAIN = 5000
local function PlanFresh(opts)
	if opts.green ~= nil then return BestOf(opts) end
	local without = BestOf(setmetatable({ green = false }, { __index = opts }))
	local with = BestOf(setmetatable({ green = true }, { __index = opts }))
	local pick = BetterRoute(opts, with, without, R.GREEN_GAIN) and with or without
	pick.greens = pick == with
	return pick
end
local function Shorts(p) local n = 0 for _, st in ipairs(p.steps) do if st.short then n = n + 1 end end return n end
local function Picks(plan)
	local at = {}
	for _, st in ipairs(plan.steps) do
		if st.kind == "craft" then for s = st.from, st.to - 1 do at[s] = st.r.spell end end
	end
	return function(skill) return at[skill] end
end
function R.Plan(opts)
	if opts.force then return PlanSmooth(opts) end
	local pick = PlanFresh(opts)
	-- what you own as well: the route worked out as if you owned nothing, then walked with what you own - taken when it
	-- is better (the same audit: point by point, owned materials go to the first recipe that can use them)
	if opts.owned then
		local blind = PlanFresh(setmetatable({ owned = false }, { __index = opts }))
		local walked = PlanSmooth(setmetatable({ force = Picks(blind) }, { __index = opts }))
		if Shorts(walked) <= Shorts(pick) and BetterRoute(opts, walked, pick) then pick = walked end
	end
	if opts.keep then
		local kept = PlanSmooth(setmetatable({ force = opts.keep }, { __index = opts }))
		-- (never a route that now runs short where the new one does not: the replan of an item gone from the AH)
		if Shorts(kept) <= Shorts(pick) and not BetterRoute(opts, pick, kept, R.KEEP_GAIN) then
			kept.kept = true
			return kept
		end
	end
	return pick
end
function PlanSmooth(opts)
	local plan = PlanCore(opts)
	if opts.prio == "fast" or opts.force or opts.smooth == false then return plan end
	local tries = 0
	local i = 1
	while i <= #plan.steps and tries < R.SMOOTH_TRIES do
		local st, prev = plan.steps[i], nil
		for j = i - 1, 1, -1 do if plan.steps[j].kind == "craft" then prev = plan.steps[j] break end end
		if st.kind == "craft" and prev and st.to - st.from < R.SMOOTH_MIN and prev.name ~= st.name then
			tries = tries + 1
			-- every point as the plan has it, this step's points with the recipe before it
			local names = {}
			for _, s in ipairs(plan.steps) do
				if s.kind == "craft" then for k = s.from, s.to - 1 do names[k] = s.name end end
			end
			for k = st.from, st.to - 1 do names[k] = prev.name end
			local try = setmetatable({ force = function(skill) return names[skill] end }, { __index = opts })
			local other = PlanCore(try)
			local tol = math.max(R.SMOOTH_TOL, (plan.totals.materials or 0) * R.SMOOTH_PCT)
			if other.reached >= plan.reached and not other.totals.unforced and (plan.totals.pickNet or plan.totals.net) - (other.totals.pickNet or other.totals.net) <= tol then
				other.skipped = plan.skipped
				plan = other
				-- the steps changed: look again from the step before
				i = math.max(1, i - 1)
			else
				i = i + 1
			end
		else
			i = i + 1
		end
	end
	return plan
end

function PlanCore(opts)
	-- (a trial plan reads the first plan's opts: its makers must not price this plan's makers - review 2026-12-01)
	opts.makeUnit = false
	-- in the game: the last scan's ladders (Modules/AuctionHouse/Scan.lua) unless the caller hands its own
	if opts.ahLadder == nil and ns.AuctionScan and ns.AuctionScan.Ladder then
		local scan, left = ns.AuctionScan.Ladder, opts.ahLeft
		-- an item the route searched itself since the scan: no more units than that search listed (PL.ahLeft)
		opts.ahLadder = left and function(id) return R.CapLadder(scan(id), left[id]) end or scan
	end
	local P = Data()
	local recipes = R.Recipes(opts.line, opts.yield)
	local ranks = P and P.ranks and P.ranks[opts.line] or {}
	local fast = opts.prio == "fast"
	local learned = {}
	-- planned[item]: units the route uses so far, starting at minus what is owned (those are free)
	local function Start()
		local t = {}
		for _, r in ipairs(recipes) do
			if opts.yield then opts.yield() end -- owned counts: an item count call per reagent
			for _, rg in ipairs(r.reagents) do t[rg[1]] = t[rg[1]] or -(opts.owned and opts.owned(rg[1]) or 0) end
		end
		return t
	end
	local planned = Start()
	local cap = opts.rankCap
	if not cap then
		for _, rank in ipairs(ranks) do if rank[2] <= opts.from then cap = rank[4] end end
		cap = cap or 75
	end

	-- per recipe, what does not change between points
	local fixed = {}
	local ahSale = { sell = "ah", ahPrice = opts.ahPrice } -- (fixed[r].ah: what it brings on the AH, for the other total)
	for _, r in ipairs(recipes) do
		if opts.yield then opts.yield() end -- the prices of every recipe: a slice of its own (plantest: 94 ms in one)
		local learn, minutes = R.LearnCost(r, opts)
		-- made at one of Forever's stations (a Tanning Rack, a Loom ...; the user 2026-12-01): only when you have one
		local station = opts.station and opts.station(r)
		if station and not opts.stations then learn = nil end
		-- sale: what the route shows (the Sell choice); pick: what it chooses by - the vendor's price only. The Auction
		-- House never picks a recipe (the user 2026-12-05, report 031540: Cheapest + Sell AH made 1,204 crafts in 75
		-- minutes where 317 do it in 21, counting hundreds of potions sold at the lowest listing while the AH already
		-- holds 1,500 of each - "it almost fools the user"). A leveling route makes what leveling needs; what it makes
		-- can then be sold, and the ledger says for how much.
		if learn and Usable(r, opts) then
			fixed[r] = { sale = SaleValue(r, opts), pick = SaleValue(r, VENDOR_SALE), ah = SaleValue(r, ahSale), learn = learn, minutes = minutes }
		end
	end

	-- Intermediates (the user 2026-12-01, CJ's idea): an item a reagent of the route can be made from, with a recipe of
	-- this line you have now (no learning, needs no more than your skill), at its materials' price per unit made. Priced
	-- before opts.makeUnit is set: one level deep, never a loop.
	local makers = {}
	if opts.make ~= false then
		for _, r in ipairs(recipes) do
			local f = fixed[r]
			if f and f.learn == 0 and r.req <= opts.from and #r.reagents > 0 then
				local unit, ok = 0, true
				for _, rg in ipairs(r.reagents) do
					local c = Buy(rg[1], rg[2], 0, opts)
					if not c then ok = false break end
					unit = unit + c
				end
				if ok then
					unit = unit / math.max(1, r.count)
					if not makers[r.out] or unit < makers[r.out].unit then makers[r.out] = { unit = unit, r = r } end
				end
			end
		end
		-- Smelting (the user 2026-12-08: "..."): a bar from Mining's smelting recipes you know, within your Mining skill (opts.smelt =
		-- { skill, known(r) }: Planner.lua), at its ore's price - the ore in your bags counts as held, as any material.
		-- makers[item].line names Mining, so the run opens Smelting to make it (PlannerRun.lua).
		local smelt = opts.smelt
		if smelt and opts.line ~= R.SMELT_LINE then
			for _, r in ipairs(R.Recipes(R.SMELT_LINE)) do
				if r.req <= (smelt.skill or 0) and #r.reagents > 0 and smelt.known(r) then
					local unit, ok = 0, true
					for _, rg in ipairs(r.reagents) do
						local c = Buy(rg[1], rg[2], 0, opts)
						if not c then ok = false break end
						unit = unit + c
					end
					if ok then
						unit = unit / math.max(1, r.count)
						if not makers[r.out] or unit < makers[r.out].unit then makers[r.out] = { unit = unit, r = r, line = R.SMELT_LINE } end
					end
				end
			end
		end
		-- Enchanting essences (2026-12-03, a crafting planner's "Convertir 3 en 1"): 3 lesser make 1 greater and 1
		-- greater splits into 3 lesser, by using the item - no recipe, no skill. Each size is a maker of the other at that
		-- price, as a recipe would be (st.make[item].convert names the item to use: PlannerRun.lua).
		for _, pair in ipairs(R.ESSENCES) do
			local lesser, greater = pair[1], pair[2]
			for _, way in ipairs({ { out = greater, from = lesser, n = 3, count = 1 }, { out = lesser, from = greater, n = 1, count = 3 } }) do
				local c = Buy(way.from, way.n, 0, opts)
				if c then
					local unit = c / way.count
					if not makers[way.out] or unit < makers[way.out].unit then
						makers[way.out] = { unit = unit, r = { reagents = { { way.from, way.n } }, count = way.count, convert = way.from } }
					end
				end
			end
		end
		-- The unit price of n made (0.99.337, the user 2026-12-02: "..."): its materials bought along
		-- their own ladders for all n, not one unit's cheapest listing. Refined Deeprock Salt comes from the Salt Shaker's
		-- 3-day cooldown, so the AH holds a few; a material the ladder cannot cover (short) means none are made - buy the
		-- item instead. Materials priced without makeUnit: one level deep, never a loop.
		local plain = setmetatable({ makeUnit = false }, { __index = opts })
		local memo = {}
		opts.makeUnit = function(id, n)
			local m = makers[id]
			if not m then return nil end
			local r = m.r
			local crafts = math.max(1, math.ceil((n or 1) / math.max(1, r.count) - 1e-9))
			local key = id .. ":" .. crafts
			local hit = memo[key]
			if hit == nil then
				local cost = 0
				for _, rg in ipairs(r.reagents) do
					local c, short = Buy(rg[1], rg[2] * crafts, 0, plain)
					if not c or short then cost = nil break end
					cost = cost + c
				end
				hit = cost and cost / (crafts * math.max(1, r.count)) / R.MAKE_SAVES or false
				memo[key] = hit
			end
			return hit or nil
		end
	end

	-- Trips (the user 2026-12-01: "..."): opts.placeOf(r) names
	-- where a recipe is learned (a city or zone; nil: no trip - known, the AH, a trainer where you are). The first recipe
	-- from a place not on the route yet must save at least opts.tripMin over the best choice without that trip, else the
	-- route stays where it is; what it would have saved is kept as plan.skipped.
	local visited = {}
	for k in pairs(opts.home or {}) do visited[k] = true end
	local tripMin = opts.tripMin or 0
	local placeMemo = {}
	local function PlaceOf(r)
		if not opts.placeOf or learned[r] then return nil end
		local hit = placeMemo[r]
		if hit == nil then hit = opts.placeOf(r) or false placeMemo[r] = hit end
		return hit or nil
	end
	local function Score(r, skill, raw)
		local f = fixed[r]
		if not f or r.req > skill then return nil end
		local p = R.Chance(r, skill)
		if p <= 0 then return nil end
		local isGreen = skill >= r.green
		local crafts = 1 / p
		local cost, short = 0, false
		for _, rg in ipairs(r.reagents) do
			local c, sh = Buy(rg[1], rg[2] * crafts, planned[rg[1]], opts)
			cost = cost + c
			if sh then short = true end
		end
		local net = cost - f.pick * crafts
		if not raw and not learned[r] and f.learn > 0 then
			local span = math.max(1, math.min(r.grey, opts.to) - skill)
			net = net + f.learn / span
		end
		local seconds = crafts * r.cast + ((not raw and not learned[r]) and f.minutes * 60 or 0)
		local trip = PlaceOf(r)
		if trip and visited[trip] then trip = nil end
		-- the choice carries the trip's threshold spread over the points the recipe can give (as its learning cost)
		local choose = net
		if trip and tripMin > 0 then choose = net + tripMin / math.max(1, math.min(r.grey, opts.to) - skill) end
		return { r = r, p = p, crafts = crafts, net = net, choose = choose, seconds = seconds, green = isGreen, trip = trip, short = short }
	end

	local function Better(a, b)
		if not b then return true end
		-- a recipe whose materials the last scan cannot cover (more than the AH lists) loses to one it can (the user
		-- 2026-12-03: "..." with 20 on the AH - "check if there are enough items on the AH")
		if (a.short or false) ~= (b.short or false) then return not a.short end
		if a.green ~= b.green and not opts.green then return not a.green end
		if fast then
			if math.abs(a.seconds - b.seconds) > 1e-6 then return a.seconds < b.seconds end
			return a.net < b.net
		end
		local an, bn = a.choose or a.net, b.choose or b.net
		if math.abs(an - bn) > 0.5 then return an < bn end
		return a.crafts < b.crafts
	end

	-- The shortest route (opts.dp): over the points from..to, the chain of recipes with the least total - a point's
	-- price as the walk below counts it (materials for 1 / chance crafts less what they sell for; seconds for Fastest),
	-- and to change to a recipe its learning (and a trip's threshold when it is learned off the way). Each point keeps,
	-- per recipe, the best total that ends on it and which recipe it came from; the walk then follows the chain
	-- (dpPick) and prices it for real. A green point (with green recipes not competing) and a point the Auction House
	-- cannot cover cost DP_AVOID on top: taken only where nothing else gives the point, as the walk's own rule.
	local dpPick
	if opts.dp and not opts.force then
		dpPick = {}
		local INF = math.huge
		local prev, bestAll, bestR = {}, 0, nil
		local back, last = {}, nil
		for s = opts.from, opts.to - 1 do
			if opts.yield then opts.yield() end
			local now, from = {}, {}
			local nextBest, nextR = INF, nil
			for n, r in ipairs(recipes) do
				-- (a point prices every recipe: the planner's slice ends inside it too - plantest, a 91 ms slice)
				if opts.yield and n % 24 == 0 then opts.yield() end
				local sc = Score(r, s, true)
				if sc then
					local f = fixed[r]
					local point = fast and sc.seconds or sc.net
					if (sc.green and not opts.green) or sc.short then point = point + R.DP_AVOID end
					local fee = fast and f.minutes * 60 or f.learn
					if sc.trip then fee = fee + (fast and R.DP_TRIP_SECONDS or tripMin) end
					local stay, switch = prev[r], bestAll + fee
					local total
					if stay and stay <= switch then total, from[r] = stay + point, r
					else total, from[r] = switch + point, bestR or false end
					now[r] = total
					if total < nextBest then nextBest, nextR = total, r end
				end
			end
			if not nextR then break end
			back[s], last = from, s
			prev, bestAll, bestR = now, nextBest, nextR
		end
		local r = bestR
		for s = last or (opts.from - 1), opts.from, -1 do
			if not r then break end
			dpPick[s] = r
			r = back[s][r] or nil
		end
	end

	local steps, totals = {}, { materials = 0, sales = 0, pickSales = 0, ahSales = 0, trainer = 0, crafts = 0, seconds = 0 }
	local skipped = {}
	local trips = 0
	local greenForced = 0 -- points made on a green recipe with Green recipes off (no other recipe there)
	local cur
	local skill = opts.from
	while skill < opts.to do
		if opts.yield then opts.yield() end -- the planner slices a long route over frames (Planner.lua PL.NewCalc)
		if skill >= cap then
			local nextRank
			for _, rank in ipairs(ranks) do if rank[4] > cap and rank[2] <= skill then nextRank = rank break end end
			if not nextRank then break end
			steps[#steps + 1] = { kind = "train", at = skill, name = nextRank[1], cost = nextRank[5] }
			totals.trainer = totals.trainer + nextRank[5]
			cap = nextRank[4]
			cur = nil
		end
		local best
		-- opts.force(skill) -> output item name: a fixed route (the harness prices another planner's picks with ours)
		local want = opts.force and opts.force(skill)
		local pick = dpPick and dpPick[skill]
		for _, r in ipairs(recipes) do
			local s = Score(r, skill)
			if s and want then
				-- (a number: the recipe's spell - enchants make no item; docs/tools/cjsim.lua)
				if type(want) == "number" then
					if r.spell ~= want then s = nil end
				else
					local item = R.Item(r.out)
					if not (item and item.name == want) then s = nil end
				end
			end
			if s and pick and r ~= pick then s = nil end
			if s and Better(s, best) then best = s end
		end
		if not best and pick then -- the chain's recipe cannot give this point after all (a cap, a ladder): the best there
			for _, r in ipairs(recipes) do
				local s = Score(r, skill)
				if s and Better(s, best) then best = s end
			end
		end
		if not best and want then -- the fixed pick cannot be used with our data here: our own pick, counted
			totals.unforced = (totals.unforced or 0) + 1
			for _, r in ipairs(recipes) do
				local s = Score(r, skill)
				if s and Better(s, best) then best = s end
			end
		end
		if not best then
			steps[#steps + 1] = { kind = "stuck", at = skill }
			break
		end
		-- a cheaper recipe that only lost on its trip: what staying saved you from (shown as skipped detours)
		if tripMin > 0 and not fast and not want and not pick then
			local plain
			for _, rr in ipairs(recipes) do
				local s = Score(rr, skill)
				if s then
					s.choose = s.net -- the same rules as the route, without the trip
					if Better(s, plain) then plain = s end
				end
			end
			if plain and plain.r ~= best.r and plain.trip and plain.net < best.net then
				skipped[plain.r] = skipped[plain.r] or { r = plain.r, place = plain.trip, saves = 0 }
				skipped[plain.r].saves = skipped[plain.r].saves + (best.net - plain.net)
			end
		end
		if best.trip then
			visited[best.trip] = true
			trips = trips + 1
		end
		local r, f = best.r, fixed[best.r]
		if not cur or cur.r ~= r then
			cur = { kind = "craft", r = r, from = skill, to = skill, expected = 0, learn = 0 }
			if not learned[r] then
				learned[r] = true
				cur.learn = f.learn
				totals.trainer = totals.trainer + f.learn
				totals.seconds = totals.seconds + f.minutes * 60
			end
			steps[#steps + 1] = cur
		end
		cur.expected = cur.expected + best.crafts
		-- how much the number of crafts for this point varies (a craft gives the point with chance p: the count is
		-- geometric, variance (1 - p) / p^2): the run's cushion on what it buys (PlannerRun.lua RUN.Cushion)
		cur.var = (cur.var or 0) + (1 - best.p) / (best.p * best.p)
		-- Green recipes off and still a green point: Better takes orange / yellow whenever there is one, so here nothing
		-- else gives a point (Crafter's Journal's rule too: "Green only at levels where there's nothing else"). Said on
		-- the plan (the user 2026-12-02), never a stop.
		-- (0.99.387: marked on the step also when green recipes compete - greenPick: taken because the route is better so)
		-- (a point the smoothing gave to the recipe before it - want - is marked too: it is green all the same)
		if best.green then
			cur.greenAt = cur.greenAt or skill
			cur.greenPoints = (cur.greenPoints or 0) + 1
			if opts.green or want then cur.greenPick = true else greenForced = greenForced + 1 end
		end
		for _, rg in ipairs(r.reagents) do planned[rg[1]] = planned[rg[1]] + rg[2] * best.crafts end
		-- 0.99.417 (the user 2026-12-06 after Alchemy 1-275: 130 Fire Oil bought while the route made 60 of its own for
		-- Elixir of Fire Power): what a chosen craft makes is there for the points after it, as what you own is
		if planned[r.out] ~= nil then planned[r.out] = planned[r.out] - best.crafts * math.max(1, r.count or 1) end
		cur.to = skill + 1
		skill = skill + 1
	end

	-- crafts are whole; reagents bought after what is owned, along each item's ladder in route order. 0.99.417: what an
	-- earlier step made is used first (produced) - not bought, and not sold by the step that made it (its sale comes off)
	local used = Start()
	local produced, maker = {}, {}
	local SALE_KEYS = { "sales", "pickSales", "ahSales" }
	for _, st in ipairs(steps) do
		if opts.yield then opts.yield() end
		if st.kind == "craft" then
			local r, f = st.r, fixed[st.r]
			st.crafts = math.ceil(st.expected - 1e-9)
			local buy = 0
			for _, rg in ipairs(r.reagents) do
				local need = rg[2] * st.crafts
				local own = math.min(need, produced[rg[1]] or 0)
				if own > 0 then
					produced[rg[1]] = produced[rg[1]] - own
					local m = maker[rg[1]]
					for _, k in ipairs(SALE_KEYS) do
						local unit = m[k] / m.count
						m.st[k] = m.st[k] - own * unit
						totals[k] = totals[k] - own * unit
					end
					st.fromRoute = st.fromRoute or {}
					st.fromRoute[rg[1]] = (st.fromRoute[rg[1]] or 0) + own
					need = need - own
				end
				local c, short, made = Buy(rg[1], need, used[rg[1]], opts)
				buy = buy + c
				if short then st.short = true end
				if made and made > 0 and makers[rg[1]] then
					st.make = st.make or {}
					st.make[rg[1]] = { count = made, spell = makers[rg[1]].r.spell, convert = makers[rg[1]].r.convert, line = makers[rg[1]].line }
				end
				used[rg[1]] = used[rg[1]] + need
			end
			st.materials = buy
			st.sales = f.sale * st.crafts
			local per = math.max(1, r.count or 1)
			produced[r.out] = (produced[r.out] or 0) + st.crafts * per
			maker[r.out] = { st = st, sales = f.sale, pickSales = f.pick, ahSales = f.ah, count = per }
			st.pickSales = f.pick * st.crafts
			st.ahSales = f.ah * st.crafts
			st.seconds = st.crafts * r.cast
			local item = R.Item(r.out)
			st.name = item and item.name or ("spell " .. r.spell)
			totals.materials = totals.materials + buy
			totals.sales = totals.sales + st.sales
			totals.pickSales = totals.pickSales + st.pickSales
			totals.ahSales = totals.ahSales + st.ahSales
			totals.crafts = totals.crafts + st.crafts
			totals.seconds = totals.seconds + st.seconds
		end
	end
	totals.net = totals.sales - totals.materials - totals.trainer
	totals.pickNet = totals.pickSales - totals.materials - totals.trainer -- what routes are held against each other by
	-- both totals at once (the window shows the other sale under its Total): selling to a vendor, selling on the AH
	totals.vendorNet, totals.ahNet = totals.pickNet, totals.ahSales - totals.materials - totals.trainer

	-- Expensive points (the user, 2026-11-30: Tailoring's last 3 points cost 1,500g). A craft step costs
	-- (materials + learning - sales) / its points per point; it is expensive at EXPENSIVE_TIMES the route's median step
	-- and at least EXPENSIVE_MIN copper a point. Expensive steps at the route's end give plan.stopAt (the skill to stop
	-- at instead) and plan.stopSaves (what stopping there saves): the window offers "Stop at 297, save 1,500g".
	-- Compared with the steps just before (higher skill costs more by nature: the whole route's median flagged every
	-- step past 225 in Tailoring): the median of the last EXPENSIVE_LOOKBACK steps that were not expensive themselves.
	local recent = {}
	local median = 0
	for _, st in ipairs(steps) do
		if st.kind == "craft" then
			st.perPoint = (st.materials + st.learn - (st.pickSales or st.sales)) / math.max(1, st.to - st.from)
			local sorted = {}
			for i, v in ipairs(recent) do sorted[i] = v end
			table.sort(sorted)
			median = sorted[math.max(1, math.ceil(#sorted / 2))] or st.perPoint
			st.expensive = #sorted > 0 and st.perPoint >= R.EXPENSIVE_MIN and st.perPoint >= median * R.EXPENSIVE_TIMES
			if not st.expensive then
				recent[#recent + 1] = st.perPoint
				if #recent > R.EXPENSIVE_LOOKBACK then table.remove(recent, 1) end
			end
		end
	end
	local stopAt, saves
	for i = #steps, 1, -1 do
		local st = steps[i]
		if st.kind == "craft" then
			if not st.expensive then break end
			stopAt, saves = st.from, (saves or 0) + st.materials + st.learn - (st.pickSales or st.sales)
		elseif st.kind == "train" then
			stopAt, saves = st.at, (saves or 0) + st.cost
		end
	end
	local skippedList = {}
	for _, s in pairs(skipped) do
		local item = R.Item(s.r.out)
		s.name = item and item.name or ("spell " .. s.r.spell)
		skippedList[#skippedList + 1] = s
	end
	table.sort(skippedList, function(a, b) return a.saves > b.saves end)
	return { steps = steps, totals = totals, reached = skill, median = median, stopAt = stopAt, stopSaves = saves, skipped = skippedList, trips = trips,
		greenForced = greenForced > 0 and greenForced or nil }
end
