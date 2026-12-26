-- Profession planner: the route (docs/mockups/profession-planner/SPEC.md v4.2, "Route rule"; rebuilt 2026-12-16 after
-- docs/research/2026-12-16-planner-root-causes.md). Pure: no frames, no events; it reads our own data
-- (Data/Professions.lua, Data/ProfessionsRecipes.lua) and what it is handed, and returns the steps. Tested at home by
-- docs/harness/profroute.lua, profaudit.lua and plannerdrive.lua.
--
-- Skill-up chance at skill s (the game's rule): below yellow 1; from yellow to grey (grey - s) / (grey - yellow);
-- at grey or over 0. Green: from the midpoint of yellow and grey.
--
-- A route is a chain of recipes and the visits that teach them, the cheapest in copper ("cost", Cheapest) or in
-- minutes ("fast", Fastest) with the visits counted (Choose). Consecutive points with the same recipe make one step;
-- a rank is trained on the first visit that can, not only at the cap. The steps are cut into rounds (R.Rounds): one
-- Auction House visit each.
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

-- How a recipe is learned: { { kind = "known" | "own" | "trainer" | "vendor" | "ah", cost, zones }, ... } - zones: where
-- its trainers or its vendor of your side stand (nil: not asked for); empty = it cannot be with these options.
function R.LearnWays(r, opts)
	if opts.known and opts.known(r.spell) then return { { kind = "known", cost = 0 } } end
	local ways = {}
	-- what the pattern asks of you (build-professions.js, 2026-12-03): a reputation (R<faction>.<standing>) or a
	-- specialization (S<spell>) you do not have - not learnable, whatever sells it (Goblin patterns for a Gnomish
	-- engineer, Thorium Brotherhood plans at Neutral)
	for _, s in ipairs(r.sources) do
		local faction, standing = s:match("^R(%d+)%.(%d+)$")
		if faction and not (opts.repMet and opts.repMet(tonumber(faction), tonumber(standing))) then return ways end
		local spec = s:match("^S(%d+)$")
		if spec and not (opts.hasSpell and opts.hasSpell(tonumber(spec))) then return ways end
		-- your side's trainers teach it only after a quest (U<side><quest>): not before it is done
		local side, quest = s:match("^U([AH])(%d+)$")
		if side and side == opts.side and not (opts.questDone and opts.questDone(tonumber(quest))) then return ways end
	end
	local function Add(kind, cost, zones) ways[#ways + 1] = { kind = kind, cost = cost, zones = zones } end
	-- 0.99.417 (Alchemy 1-275, the user 2026-12-06: Recipe: Rage Potion and Recipe: Great Rage Potion bought, then the
	-- route dropped both): a pattern you own (bags, bank, mail, on its way) costs what it would sell to a vendor
	if r.recipeItem and r.recipeItem > 0 and opts.owned and opts.owned(r.recipeItem) > 0 then
		local item = R.Item(r.recipeItem)
		Add("own", item and item.sell or 0)
	end
	for _, s in ipairs(r.sources) do
		local cost, set = s:match("^T(%d+)@(%d*)")
		if cost then
			local zones = opts.zonesOf and opts.zonesOf("trainer", tonumber(set) or 0) or nil
			-- (none of its trainers is of your side: nowhere to learn it)
			if not zones or next(zones) then Add("trainer", tonumber(cost), zones) end
		end
		-- (opts.soldOut[spell][npc]: a vendor seen without the pattern this session - PlannerRun.lua; the route is
		-- recalculated without it, the user 2026-12-03: "...")
		local npc, price, limited = s:match("^V(%d+)%.(%d+)(%.?L?)$")
		local gone = npc and opts.soldOut and opts.soldOut[r.spell] and opts.soldOut[r.spell][tonumber(npc)]
		if price and not gone and opts.vendor ~= false and (limited == "" or opts.limited) then
			local zones = opts.zonesOf and opts.zonesOf("vendor", tonumber(npc)) or nil
			if not zones or next(zones) then Add("vendor", tonumber(price), zones) end
		end
	end
	-- the recipe item on the AH: only while it is listed - not when the route's own search found none (opts.ahLeft 0),
	-- and in the game only when the newest scan saw it (opts.ahRecipePrice: a price from an older scan is a pattern sold
	-- days ago). The user 2026-12-05, Barbaric Leggings for an Alliance friend: "..." - the search found none, the replan priced the old price again.
	local listed = opts.ahLeft and r.recipeItem and opts.ahLeft[r.recipeItem]
	local ahRecipe = opts.ahRecipePrice or opts.ahPrice
	if r.recipeItem and r.recipeItem > 0 and opts.ahRecipes ~= false and ahRecipe and listed ~= 0 then
		local price = ahRecipe(r.recipeItem)
		if price then Add("ah", price) end
	end
	-- a recipe learned with the profession itself (no source, no recipe item, trainable from 1)
	-- (the client's mark, the B token - not "no source known": a new recipe with no known source is not yours)
	if #ways == 0 then for _, s in ipairs(r.sources) do if s == "B" then Add("known", 0) break end end end
	return ways
end
-- What learning a recipe costs at its cheapest: copper and the way, or nil when it cannot be learned with these options.
function R.LearnCost(r, opts)
	local best
	for _, way in ipairs(R.LearnWays(r, opts)) do if not best or way.cost < best.cost then best = way end end
	if best then return best.cost, best end
	return nil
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

-- opts: line, from, to, prio ("cost" | "fast"), sell ("vendor" | "ah"), green (nil: they compete; false: only where
-- nothing else gives a point), vendor, limited, ahRecipes, ahPrice(item) -> copper | nil, owned(item) -> count,
-- known(spell) -> bool, rankCap (the cap trained now), level (yours); where things are: base (the city the errands are
-- done in), zonesOf(kind, id) -> { [zone] = true } on your side ("trainer": a trainer set, "vendor": an npc, "rank": a
-- rank's row), cities ({ [zone] = true }: an Auction House and a trainer of the line), tripMin (copper a trip must save)

--------------------------------------------------------------------------------
-- The choice (2026-12-16, docs/research/2026-12-16-planner-root-causes.md 9.1-9.2; before it every skill point took its
-- best recipe, a trainer's recipe cost its fee and no time, and ranks were trained only at the cap: 19 trainer visits in
-- one Engineering route, two of them for a single point). Recipe and visit are chosen together: a visit has a price, it
-- teaches every recipe of its place up to your skill and the next rank, so the cheapest chain of recipes AND visits is a
-- shortest path over the skill points. Cheapest counts copper, a minute as MINUTE_WORTH; Fastest counts seconds, the gold
-- at MINUTE_PRICE a minute.
--------------------------------------------------------------------------------
R.MINUTE_WORTH, R.MINUTE_PRICE = 1000, 50000
R.VISIT = { cost = 10000, fast = 90 }    -- a walk to a trainer (or a pattern's vendor) in the city you craft in
R.AWAY = { cost = 50000, fast = 600 }    -- another zone and back (opts.tripMin takes the copper's place)
R.SWITCH = { cost = 600, fast = 15 }     -- another recipe: more kinds of material, one more thing to buy and make
R.RISK = 0.02                            -- the share of a visit a point costs per unit its number of crafts varies:
                                         -- the last points of a green stretch are where the material runs out
R.SHORT_STEP = 3                         -- a craft step of fewer points is worked away (Tidy) when that costs little
R.SHORT_WORTH = { cost = 10000, fast = 90 }
R.AVOID = 1e7                            -- a point to keep away from: taken only where nothing else gives it
R.KEEP_WIDTH = 6                         -- the ways kept per skill point where a visit is made
R.BATCH = 10                             -- a point is priced as one of this many crafts bought together
R.PLACES = 5                             -- the base and the zones the choice may travel to, at most
R.DEAR_TOOL = 50000                      -- a tool of this price weighs in the choice of a recipe
R.SHOP_SECONDS = 180                     -- a round's Auction House and mailbox (the route's time)

local function Fast(opts) return opts.prio == "fast" end
local function Pick(opts, t) return Fast(opts) and t.fast or t.cost end
local function Away(opts) return Fast(opts) and R.AWAY.fast or math.max(R.VISIT.cost, opts.tripMin or R.AWAY.cost) end
-- copper (Priced) and seconds (Timed) in the unit the choice counts in
local function Priced(opts, copper) return Fast(opts) and copper * 60 / R.MINUTE_PRICE or copper end
local function Timed(opts, seconds) return Fast(opts) and seconds or seconds * R.MINUTE_WORTH / 60 end

-- { [skill] = the recipe's spell } of a plan's steps.
local function Picks(plan)
	local at = {}
	for _, st in ipairs(plan.steps) do
		if st.kind == "craft" then for s = st.from, st.to - 1 do at[s] = st.r.spell end end
	end
	return at
end
local function Shorts(p) local n = 0 for _, st in ipairs(p.steps) do if st.short then n = n + 1 end end return n end

-- What a whole route costs in the choice's unit: what two routes are held against each other by.
function R.Cost(opts, plan)
	local t, crafts, short = plan.totals, 0, 0
	for _, st in ipairs(plan.steps) do
		if st.kind == "craft" then
			crafts = crafts + 1
			if st.to - st.from < R.SHORT_STEP then short = short + 1 end
		end
	end
	return Priced(opts, -t.pickNet) + Timed(opts, t.castSeconds) + crafts * Pick(opts, R.SWITCH) + short * Pick(opts, R.SHORT_WORTH)
		+ t.visits * Pick(opts, R.VISIT) + t.away * Away(opts)
end
-- a is the better route: it gets further; never with more points its recipes cannot give, or more steps the Auction House
-- cannot cover; else it costs less by more than gain.
local function BetterRoute(opts, a, b, gain)
	if not b then return true end
	if a.reached ~= b.reached then return a.reached > b.reached end
	if (a.totals.unforced or 0) ~= (b.totals.unforced or 0) then return (a.totals.unforced or 0) < (b.totals.unforced or 0) end
	local sa, sb = Shorts(a), Shorts(b)
	if sa ~= sb then return sa < sb end
	return R.Cost(opts, b) - R.Cost(opts, a) > (gain or 0)
end

-- The rank trained on a visit to `place` at `skill` (its row), or nil: the next one over the cap, when its skill is
-- there, its trainers stand there and your level allows it. Levels short: only at the cap, where nothing else is left to
-- do (the guide then says the level; until it every point of the old cap is worth making).
local function RankAt(opts, ranks, cap, place, skill)
	for _, rank in ipairs(ranks) do
		if rank[4] > cap then
			if rank[2] > skill or (opts.level and opts.level < (rank[3] or 0) and skill < cap) then return nil end
			-- (Artisan Cooking and First Aid: no trainer set, a quest that asks for the whole cap)
			if (rank[7] or 0) == 0 and rank[4] == 300 and skill < cap then return nil end
			local zones = opts.zonesOf and opts.zonesOf("rank", rank)
			if zones and next(zones) and not zones[place] then return nil end
			return rank
		end
	end
	return nil
end

-- What the choice and the walk share for one set of options (C): the recipes that can be used, how each is learned, what
-- a craft brings, the makers of intermediates. C.opts is a table of its own over the caller's.
local function Setup(given)
	local opts = setmetatable({ makeUnit = false }, { __index = given })
	local P = Data()
	local C = { opts = opts, fixed = {}, makers = {}, ranks = P and P.ranks and P.ranks[opts.line] or {} }
	-- in the game: the last scan's ladders (Modules/AuctionHouse/Scan.lua) unless the caller hands its own
	if opts.ahLadder == nil and ns.AuctionScan and ns.AuctionScan.Ladder then
		local scan, left = ns.AuctionScan.Ladder, opts.ahLeft
		-- an item the route searched itself since the scan: no more units than that search listed (PL.ahLeft)
		opts.ahLadder = left and function(id) return R.CapLadder(scan(id), left[id]) end or scan
	end
	C.recipes = R.Recipes(opts.line, opts.yield)
	-- The tools a recipe asks for and you do not own (Data/ProfessionTools.lua; 2026-12-16: Enchanting's routes never said
	-- that they need rods): what the cheapest that serves costs - at a vendor, at the Auction House, or made with a recipe
	-- of the line. Every tool once: C.Tools(spell) = { { key, cost }, ... }; one that cannot be had costs AVOID.
	local toolMemo = {}
	local function ToolOf(part)
		if toolMemo[part] then return toolMemo[part] end
		local cost = R.AVOID
		for id in part:gmatch("%d+") do
			id = tonumber(id)
			if opts.owned and opts.owned(id) > 0 then cost = 0 break end
			cost = math.min(cost, VendorBuy(id) or R.AVOID, opts.ahPrice and opts.ahPrice(id) or R.AVOID)
			for _, r in ipairs(C.recipes) do
				if r.out == id then
					local learn, sum = R.LearnCost(r, opts), 0
					for _, rg in ipairs(r.reagents) do sum = sum + (Buy(rg[1], rg[2], 0, opts) or R.AVOID) end
					if learn then cost = math.min(cost, learn + sum) end
				end
			end
		end
		toolMemo[part] = { part, cost }
		return toolMemo[part]
	end
	local T = ns.Data and ns.Data.ProfessionTools
	function C.Tools(spell)
		local out = {}
		for part in (T and T.spells and T.spells[spell] or ""):gmatch("[^,]+") do out[#out + 1] = ToolOf(part) end
		return out
	end
	function C.ToolCost(spell)
		local sum = 0
		for _, tool in ipairs(C.Tools(spell)) do sum = sum + tool[2] end
		return sum
	end
	local ahSale = { sell = "ah", ahPrice = opts.ahPrice } -- (fixed[r].ah: what it brings on the AH, for the other total)
	for _, r in ipairs(C.recipes) do
		if opts.yield then opts.yield() end -- the prices of every recipe: a slice of its own (plantest: 94 ms in one)
		local ways = R.LearnWays(r, opts)
		-- made at one of Forever's stations (a Tanning Rack, a Loom ...; the user 2026-12-01): only when you have one
		local station = opts.station and opts.station(r)
		if station and not opts.stations then ways = {} end
		-- sale: what the route shows (the Sell choice); pick: what it chooses by - the vendor's price only. The Auction
		-- House never picks a recipe (the user 2026-12-05, report 031540: Cheapest + Sell AH made 1,204 crafts in 75
		-- minutes where 317 do it in 21, counting hundreds of potions sold at the lowest listing while the AH already
		-- holds 1,500 of each - "it almost fools the user"). A leveling route makes what leveling needs; what it makes
		-- can then be sold, and the ledger says for how much.
		if #ways > 0 and Usable(r, opts) and C.ToolCost(r.spell) < R.AVOID then
			C.fixed[r] = { sale = SaleValue(r, opts), pick = SaleValue(r, VENDOR_SALE), ah = SaleValue(r, ahSale), ways = ways }
		end
	end
	if opts.make == false then return C end

	-- Intermediates (the user 2026-12-01, CJ's idea): an item a reagent of the route can be made from, with a recipe of
	-- this line you have now (no learning, needs no more than your skill), at its materials' price per unit made. Priced
	-- before opts.makeUnit is set: one level deep, never a loop.
	local makers = C.makers
	local function Maker(r, out, line)
		local unit = 0
		for _, rg in ipairs(r.reagents) do
			local c = Buy(rg[1], rg[2], 0, opts)
			if not c then return end
			unit = unit + c
		end
		unit = unit / math.max(1, r.count)
		if not makers[out] or unit < makers[out].unit then makers[out] = { unit = unit, r = r, line = line } end
	end
	for _, r in ipairs(C.recipes) do
		local f = C.fixed[r]
		if f and f.ways[1].kind == "known" and r.req <= opts.from and #r.reagents > 0 then Maker(r, r.out) end
	end
	-- Smelting (the user 2026-12-08: "..."): a bar from Mining's smelting recipes you know, within your Mining skill (opts.smelt =
	-- { skill, known(r) }: Planner.lua), at its ore's price - the ore in your bags counts as held, as any material.
	-- makers[item].line names Mining, so the run opens Smelting to make it (PlannerRun.lua).
	local smelt = opts.smelt
	if smelt and opts.line ~= R.SMELT_LINE then
		for _, r in ipairs(R.Recipes(R.SMELT_LINE)) do
			if r.req <= (smelt.skill or 0) and #r.reagents > 0 and smelt.known(r) then Maker(r, r.out, R.SMELT_LINE) end
		end
	end
	-- Enchanting essences (2026-12-03, a crafting planner's "Convertir 3 en 1"): 3 lesser make 1 greater and 1
	-- greater splits into 3 lesser, by using the item - no recipe, no skill. Each size is a maker of the other at that
	-- price, as a recipe would be (st.make[item].convert names the item to use: PlannerRun.lua).
	for _, pair in ipairs(R.ESSENCES) do
		Maker({ reagents = { { pair[1], 3 } }, count = 1, convert = pair[1] }, pair[2])
		Maker({ reagents = { { pair[2], 1 } }, count = 3, convert = pair[2] }, pair[1])
	end
	-- The unit price of n made (0.99.337, the user 2026-12-02: "..."): its materials bought along
	-- their own ladders for all n, not one unit's cheapest listing. Refined Deeprock Salt comes from the Salt Shaker's
	-- 3-day cooldown, so the AH holds a few; a material the ladder cannot cover (short) means none are made - buy the
	-- item instead. Materials priced without makeUnit: one level deep, never a loop.
	-- 2026-12-16 (the user's Engineering run: "..." at skill 1 gave 27 points the route had not
	-- counted, and 27 of the 30 Dynamite bought for were never made): a recipe of this line that still gives points where
	-- its product is used (C.skill) is a step of its own or none - never made on the side.
	local plain = setmetatable({ makeUnit = false }, { __index = opts })
	local memo = {}
	opts.makeUnit = function(id, n)
		local m = makers[id]
		if not m then return nil end
		local r = m.r
		if not m.line and not r.convert and C.skill and R.Chance(r, C.skill) > 0 then return nil end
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
	return C
end

-- The cap trained at the route's start: opts.rankCap, else the highest rank the skill allows.
local function StartCap(C)
	local opts = C.opts
	if opts.rankCap then return opts.rankCap end
	local cap
	for _, rank in ipairs(C.ranks) do if rank[2] <= opts.from then cap = rank[4] end end
	return cap or 75
end

-- The places the choice may visit: the base first, then the zones that teach what the places before them do not, the one
-- that covers most first (a rank counts as five recipes).
local function Places(C)
	local opts = C.opts
	local base = opts.base or "home"
	local out, open = { base }, {}
	if not opts.zonesOf then return out end
	for _, r in ipairs(C.recipes) do
		local f = C.fixed[r]
		if f then
			-- (a recipe the base teaches, or that needs no place, opens none)
			local free = false
			for _, way in ipairs(f.ways) do if not way.zones or way.zones[base] then free = true end end
			if not free then for _, way in ipairs(f.ways) do open[#open + 1] = { zones = way.zones, weight = 1 } end end
		end
	end
	for _, rank in ipairs(C.ranks) do
		local zones = rank[4] > (opts.rankCap or 0) and opts.zonesOf("rank", rank)
		if zones and next(zones) and not zones[base] then open[#open + 1] = { zones = zones, weight = 5 } end
	end
	while #open > 0 and #out < R.PLACES do
		local cover = {}
		for _, n in ipairs(open) do for zone in pairs(n.zones) do cover[zone] = (cover[zone] or 0) + n.weight end end
		local best, most
		for zone, n in pairs(cover) do
			-- (a city first on a tie: its Auction House lets the route go on there)
			if opts.cities and opts.cities[zone] then n = n + 0.5 end
			if not best or n > most or (n == most and zone < best) then best, most = zone, n end
		end
		if not best then break end
		out[#out + 1] = best
		for i = #open, 1, -1 do if open[i].zones[best] then table.remove(open, i) end end
	end
	return out
end

-- The cheapest chain of recipes and visits from opts.from to opts.to (or as far as it goes): { [skill] = the recipe's
-- spell }. blind: priced as if you owned nothing. hint (from the route walked before it, Hint below, or nil):
-- use[item] = units that route bought, so a point of another recipe is priced past them on the ladder; want[item] = what
-- it paid for one; avoid[spell] = a step of it ran out of what the Auction House lists.
-- push: how much more than its price a visit weighs (a second opinion: the chain prices its points one by one, so the
-- cheaper of two ways by its count is not always the cheaper one walked).
local function Choose(C, blind, hint, push)
	local opts = C.opts
	local places = Places(C)
	local index = {} -- zone -> its number in places
	for i, zone in ipairs(places) do index[zone] = i end
	local visitCost, awayCost, switch = Pick(opts, R.VISIT) * (push or 1), Away(opts) * (push or 1), Pick(opts, R.SWITCH)
	local from, to = opts.from, opts.to

	-- The recipes that give a point somewhere on the way. home: what learning it costs wherever you are (known, owned, a
	-- pattern from the Auction House); spots[place] = { req (the skill the visit needs), fee, vendor }.
	local list, at = {}, {}
	for s = from, to - 1 do at[s] = {} end
	for _, r in ipairs(C.recipes) do
		local f = C.fixed[r]
		if f and r.grey > from then
			local e = { r = r, f = f, price = {}, spots = {}, n = #list + 1 }
			-- (a dear tool - the Arcanite rod - is paid for by the recipe that brings it on; the small ones many recipes
			-- share are only counted in the walk)
			local tools = C.ToolCost(r.spell)
			for _, way in ipairs(f.ways) do
				local fee = Priced(opts, way.cost + (tools >= R.DEAR_TOOL and tools or 0))
				if way.kind == "trainer" then
					if not way.zones then e.spots[1] = { req = r.req, fee = fee }
					else for zone in pairs(way.zones) do if index[zone] then e.spots[index[zone]] = { req = r.req, fee = fee } end end end
				elseif way.kind == "vendor" then
					-- a pattern's vendor is a walk of its own, in the city you are in or on a trip there
					fee = fee + visitCost
					if not way.zones then e.home = math.min(e.home or math.huge, fee)
					else
						for zone in pairs(way.zones) do
							local p = index[zone]
							if p and not (e.spots[p] and e.spots[p].fee <= fee) then e.spots[p] = { req = 0, fee = fee, vendor = true } end
						end
					end
				else e.home = math.min(e.home or math.huge, fee) end
			end
			if e.home or next(e.spots) then
				list[e.n] = e
				for s = math.max(from, r.req), math.min(to, r.grey) - 1 do at[s][#at[s] + 1] = e end
			end
		end
	end

	-- What one point with a recipe costs, its materials at a batch's price.
	local function Point(e, s)
		local hit = e.price[s]
		if hit then return hit end
		local r, crafts = e.r, 1 / R.Chance(e.r, s)
		C.skill = s
		local cost, short = 0, false
		local mine = hint and hint.own[r.spell]
		for _, rg in ipairs(r.reagents) do
			local done = hint and math.max(0, (hint.use[rg[1]] or 0) - (mine and mine[rg[1]] or 0)) or 0
			if not blind then done = done - opts.owned(rg[1]) end
			local c, sh = Buy(rg[1], rg[2] * crafts * R.BATCH, done, opts)
			cost = cost + c / R.BATCH
			if sh then short = true end
		end
		C.skill = nil
		-- what it makes is worth its sale, or what the route pays for it where a step uses it
		local worth = e.f.pick
		if hint and hint.want[r.out] then worth = math.max(worth, hint.want[r.out] * math.max(1, r.count)) end
		local p = Priced(opts, cost - worth * crafts) + Timed(opts, crafts * r.cast)
		p = p + visitCost * R.RISK * (1 - 1 / crafts) * crafts * crafts
		if short or (hint and hint.avoid[r.spell]) or (s >= r.green and opts.green == false) then p = p + R.AVOID end
		e.price[s] = p
		return p
	end

	-- the skills a visit to a place is worth trying at: where one of its recipes or a rank can first be learned
	local marks = {}
	for p in ipairs(places) do
		marks[p] = { [from] = true }
		for _, e in ipairs(list) do if e.spots[p] then marks[p][e.spots[p].req] = true end end
		for _, rank in ipairs(C.ranks) do marks[p][rank[2]] = true end
	end

	-- A node: the route having just made a visit (or the start) at skill `at`. v[place] = the skill of the last visit
	-- there (0 none), cap, base, last = the recipe in hand, learned = { [spell] = true } on the way, from = the node before.
	local nodes = {}
	for s = from, to do nodes[s] = {} end
	-- n covers m: no dearer, and everything m can learn n can
	local function Covers(n, m)
		if n.cost > m.cost or n.cap < m.cap or n.base ~= m.base then return false end
		for p in ipairs(places) do if n.v[p] < m.v[p] then return false end end
		return true
	end
	local function Put(node)
		local l = nodes[node.at]
		for _, n in ipairs(l) do if Covers(n, node) then return end end
		for i = #l, 1, -1 do if Covers(node, l[i]) then table.remove(l, i) end end
		local i = 1
		while l[i] and l[i].cost <= node.cost do i = i + 1 end
		table.insert(l, i, node)
		if #l > R.KEEP_WIDTH then l[#l] = nil end
	end
	-- The visits worth making from node at skill s (the chain from it cost `cost`, ends on `last`; learned() = what is
	-- known by then): each puts another node there.
	local function Visits(node, s, cost, last, learned)
		for p, zone in ipairs(places) do
			if marks[p][s] or s >= node.cap then
				local price = cost + (p == node.base and visitCost or awayCost)
				local l = nodes[s]
				if #l < R.KEEP_WIDTH or price < l[#l].cost then
					local v = node.v[p]
					local rank = RankAt(opts, C.ranks, node.cap, zone, s)
					local gain = rank ~= nil
					if not gain then
						for _, e in ipairs(list) do
							local spot = e.spots[p]
							if spot and not e.home and e.r.grey > s and (spot.vendor and v == 0 or not spot.vendor and spot.req > v and spot.req <= s) then gain = true break end
						end
					end
					if gain then
						local n = { cost = price, at = s, cap = rank and rank[4] or node.cap, v = {}, base = node.base, last = last, learned = learned(), from = node }
						for k in ipairs(places) do n.v[k] = k == p and s or node.v[k] end
						if p ~= node.base and opts.cities and opts.cities[zone] then n.base = p end
						Put(n)
					end
				end
			end
		end
	end

	-- The chain of recipes from a node to skill `stop`, with what its visits taught; each(skill, cost, recipe) after every
	-- point. back[(skill - from) * width + n] = the recipe the chain ending on n had a point before (0: none).
	local width, back = #list + 1, {}
	local function Chain(node, stop, each)
		local fee = {}
		for _, e in ipairs(list) do
			local f = node.learned[e.r.spell] and 0 or e.home
			for p, spot in pairs(e.spots) do
				-- (a vendor's pattern where you are or were; a trainer's recipe by the skill of the visit)
				local there = spot.vendor and (node.v[p] > 0 or p == node.base) or not spot.vendor and node.v[p] > 0 and node.v[p] >= spot.req
				if there and (not f or spot.fee < f) then f = spot.fee end
			end
			fee[e.n] = f or false
		end
		local cost, now = {}, {}
		local top, topE = node.cost, node.last
		for s = node.at, math.min(node.cap, stop) - 1 do
			local row = (s - from) * width
			local nextTop, nextE = math.huge, nil
			for _, e in ipairs(at[s]) do
				local n = e.n
				if fee[n] then
					local c = topE == e and top or top + (topE and switch or 0) + fee[n]
					local stay = cost[n]
					if stay and stay <= c then c = stay back[row + n] = n else back[row + n] = topE and topE.n or 0 end
					c = c + Point(e, s)
					now[n] = c
					if c < nextTop then nextTop, nextE = c, e end
				end
			end
			if not nextE then return end
			for n in pairs(cost) do cost[n] = nil end
			cost, now = now, cost
			top, topE = nextTop, nextE
			if each then each(s + 1, top, topE) end
		end
	end
	-- the recipes of that chain, backwards from the point before `stop`, ending on recipe e: fn(skill, recipe)
	local function Trace(node, stop, e, fn)
		local n = e and e.n or 0
		for s = stop - 1, node.at, -1 do
			if n == 0 then return end
			fn(s, list[n].r)
			n = back[(s - from) * width + n]
		end
	end

	local start = { cost = 0, at = from, cap = StartCap(C), v = {}, base = 1, learned = {} }
	for p in ipairs(places) do start.v[p] = 0 end
	nodes[from][1] = start
	local best -- the cheapest way to the target (or to the furthest point reached): { at, cost, node, e }
	for s0 = from, to - 1 do
		local done = {}
		while true do
			-- (a visit may open another one at the same skill - two places: each node once, those put meanwhile too)
			local node
			for _, n in ipairs(nodes[s0]) do if not done[n] then node = n break end end
			if not node then break end
			done[node] = true
			if opts.yield then opts.yield() end
			Visits(node, s0, node.cost, node.last, function() return node.learned end)
			Chain(node, to, function(s, top, e)
				if not best or s > best.at or (s == best.at and top < best.cost) then best = { at = s, cost = top, node = node, e = e } end
				if s >= to then return end
				if opts.yield then opts.yield() end
				Visits(node, s, top, e, function()
					local learned = {}
					for spell in pairs(node.learned) do learned[spell] = true end
					Trace(node, s, e, function(_, r) learned[r.spell] = true end)
					return learned
				end)
			end)
		end
	end
	-- the recipes along the best way: each stretch is made once more (its chain was written over)
	local picks = {}
	local node, stop, e = best and best.node, best and best.at, best and best.e
	while node do
		Chain(node, stop)
		Trace(node, stop, e, function(s, r) picks[s] = r.spell end)
		node, stop, e = node.from, node.at, node.last
	end
	return picks
end

-- What the choice learns from a walked route (Choose's hint). old: the hint that route was chosen with.
local function Hint(plan, old)
	local h = { use = {}, own = {}, want = {}, avoid = {} }
	for spell in pairs(old and old.avoid or {}) do h.avoid[spell] = true end
	for _, st in ipairs(plan.steps) do
		if st.kind == "craft" then
			local own = h.own[st.r.spell] or {}
			h.own[st.r.spell] = own
			for id, b in pairs(st.bought) do
				h.use[id], own[id] = (h.use[id] or 0) + b.n, (own[id] or 0) + b.n
				if b.n > 0 then h.want[id] = math.max(h.want[id] or 0, b.cost / b.n) end
			end
			if st.short then h.avoid[st.r.spell] = true end
		end
	end
	return h
end

-- The route walked for real: force(skill) -> the recipe to use there (its spell, or its product's English name: the
-- harness, another planner's picks). Ladders, what you own, what earlier steps made, ranks and visits: a visit is made
-- as late as it can be - where a recipe needs it or the cap is reached - and then teaches all its place has for you.
local function Walk(C, force)
	local opts, recipes, ranks, fixed, makers = C.opts, C.recipes, C.ranks, C.fixed, C.makers
	local cap, base = StartCap(C), opts.base or "home"
	local learned, seen = {}, {} -- recipes used on the way; [zone] = the skill of the last visit there
	-- planned[item]: units the route uses so far, starting at minus what is owned
	local function Start()
		local t = {}
		for _, r in ipairs(recipes) do
			if opts.yield then opts.yield() end -- owned counts: an item count call per reagent
			for _, rg in ipairs(r.reagents) do t[rg[1]] = t[rg[1]] or -(opts.owned and opts.owned(rg[1]) or 0) end
		end
		return t
	end
	local planned = Start()
	local function Score(r, skill)
		local f = fixed[r]
		if not f or r.req > skill then return nil end
		local p = R.Chance(r, skill)
		if p <= 0 then return nil end
		local crafts, cost, short = 1 / p, 0, false
		C.skill = skill
		for _, rg in ipairs(r.reagents) do
			local c, sh = Buy(rg[1], rg[2] * crafts, planned[rg[1]], opts)
			cost = cost + c
			if sh then short = true end
		end
		C.skill = nil
		return { r = r, p = p, crafts = crafts, short = short, worth = Priced(opts, cost - f.pick * crafts) + Timed(opts, crafts * r.cast) }
	end

	local steps = {}
	local totals = { materials = 0, sales = 0, pickSales = 0, ahSales = 0, trainer = 0, crafts = 0, castSeconds = 0, visits = 0, away = 0 }
	local cur
	-- a visit to a zone (nil: where you are): every rank it can train now, one more errand
	local function Visit(zone, skill)
		zone = zone or base
		if seen[zone] ~= skill then
			if zone == base then totals.visits = totals.visits + 1 else totals.away = totals.away + 1 end
		end
		seen[zone] = skill
		if opts.cities and opts.cities[zone] then base = zone end
		while opts.to > cap do
			local rank = RankAt(opts, ranks, cap, zone, skill)
			if not rank then break end
			steps[#steps + 1] = { kind = "train", at = skill, name = rank[1], cost = rank[5], cap = rank[4], level = rank[3], place = opts.zonesOf and zone or nil }
			totals.trainer = totals.trainer + rank[5]
			cap, cur = rank[4], nil
		end
	end
	-- where to go for something taught in these zones: the city you are in, else the zone that teaches most of what the
	-- route needs after it, else a city, else by name
	local function ZoneFor(zones, skill)
		if not zones or zones[base] then return base end
		local best, most
		for zone in pairs(zones) do
			local n = opts.cities and opts.cities[zone] and 0.5 or 0
			for s = skill, opts.to - 1, 5 do
				for _, r in ipairs(recipes) do
					if fixed[r] and force(s) == r.spell then
						for _, way in ipairs(fixed[r].ways) do if way.zones and way.zones[zone] and not way.zones[base] then n = n + 1 end end
					end
				end
			end
			if not best or n > most or (n == most and zone < best) then best, most = zone, n end
		end
		return best
	end
	-- how recipe r is learned at this skill: the way that costs least with the walk to it counted -> way, the zone to visit
	-- now (nil: none, it was taught on an earlier visit), the zone it is learned in
	local function Learn(r, skill)
		local best, bestZone, bestCost, bestAt
		for _, way in ipairs(fixed[r].ways) do
			local cost, zone, had = Priced(opts, way.cost), nil, nil
			if way.kind == "trainer" or way.kind == "vendor" then
				if way.kind == "trainer" then
					for z, at in pairs(seen) do if at >= r.req and (not way.zones or way.zones[z]) and (not had or z == base) then had = z end end
				end
				if not had then
					zone = ZoneFor(way.zones, skill)
					cost = cost + (zone == base and Pick(opts, R.VISIT) or Away(opts))
				end
			end
			if not best or cost < bestCost then best, bestZone, bestCost, bestAt = way, zone, cost, zone or had end
		end
		return best, bestZone, bestAt
	end

	local greenForced = 0 -- green points where no orange or yellow recipe is to be had
	local skill = opts.from
	while skill < opts.to do
		if opts.yield then opts.yield() end -- the planner slices a long route over frames (Planner.lua PL.NewCalc)
		if skill >= cap then
			local nextRank
			for _, rank in ipairs(ranks) do if rank[4] > cap and rank[2] <= skill then nextRank = rank break end end
			if not nextRank then break end
			local zones = opts.zonesOf and opts.zonesOf("rank", nextRank)
			Visit(zones and next(zones) and ZoneFor(zones, skill) or base, skill)
		end
		local want, best = force(skill), nil
		for _, r in ipairs(recipes) do
			local item = type(want) == "string" and R.Item(r.out)
			if r.spell == want or (item and item.name == want) then best = Score(r, skill) if best then break end end
		end
		if not best then -- the pick cannot be used here: the best there is, counted
			if want then totals.unforced = (totals.unforced or 0) + 1 end
			for _, r in ipairs(recipes) do
				local s = Score(r, skill)
				if s and (not best or (best.short and not s.short) or (best.short == s.short and s.worth < best.worth)) then best = s end
			end
		end
		if not best then
			steps[#steps + 1] = { kind = "stuck", at = skill }
			break
		end
		local r = best.r
		local way, zone, place
		if not learned[r] then
			way, zone, place = Learn(r, skill)
			if zone then Visit(zone, skill) end
		end
		if not cur or cur.r ~= r then
			cur = { kind = "craft", r = r, from = skill, to = skill, expected = 0, var = 0, learn = 0 }
			if not learned[r] then
				learned[r] = true
				cur.learn, cur.how, cur.place = way.cost, way.kind, opts.zonesOf and place or nil
				totals.trainer = totals.trainer + way.cost
			end
			steps[#steps + 1] = cur
		end
		cur.expected = cur.expected + best.crafts
		-- how much the number of crafts for this point varies (a craft gives the point with chance p: the count is
		-- geometric, variance (1 - p) / p^2): the cushion on what a round buys (PlannerDecide.lua)
		cur.var = cur.var + (1 - best.p) / (best.p * best.p)
		-- a green point: taken because the route is better so, or because nothing else gives one ("Green only at levels
		-- where there's nothing else"). Said on the plan (the user 2026-12-02), never a stop.
		if skill >= r.green then
			cur.greenAt = cur.greenAt or skill
			cur.greenPoints = (cur.greenPoints or 0) + 1
			local other = false
			for _, x in ipairs(recipes) do if fixed[x] and x.req <= skill and skill < x.green then other = true break end end
			if other then cur.greenPick = true else greenForced = greenForced + 1 end
		end
		for _, rg in ipairs(r.reagents) do planned[rg[1]] = planned[rg[1]] + rg[2] * best.crafts end
		-- 0.99.417 (the user 2026-12-06 after Alchemy 1-275: 130 Fire Oil bought while the route made 60 of its own for
		-- Elixir of Fire Power): what a chosen craft makes is there for the points after it, as what you own is
		if planned[r.out] ~= nil then planned[r.out] = planned[r.out] - best.crafts * math.max(1, r.count or 1) end
		skill = skill + 1
		cur.to = skill
	end

	-- crafts are whole; reagents bought after what is owned, along each item's ladder in route order. 0.99.417: what an
	-- earlier step made is used first (produced) - not bought, and not sold by the step that made it (its sale comes off)
	local used = Start()
	local tooled = {}
	local produced, maker = {}, {}
	local SALE_KEYS = { "sales", "pickSales", "ahSales" }
	for _, st in ipairs(steps) do
		if opts.yield then opts.yield() end
		if st.kind == "craft" then
			local r, f = st.r, fixed[st.r]
			st.crafts = math.ceil(st.expected - 1e-9)
			st.bought = {} -- [item] = { n, cost }: what the Auction House or a vendor sells for this step
			local buy = 0
			C.skill = st.from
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
				local n = need - math.min(need, math.max(0, -used[rg[1]])) - (made or 0)
				if n > 0 then st.bought[rg[1]] = { n = n, cost = c / need * n } end
				used[rg[1]] = used[rg[1]] + need
			end
			C.skill = nil
			for _, tool in ipairs(C.Tools(r.spell)) do if not tooled[tool[1]] then tooled[tool[1]] = true buy = buy + tool[2] end end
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
			totals.castSeconds = totals.castSeconds + st.seconds
		end
	end
	totals.net = totals.sales - totals.materials - totals.trainer
	totals.pickNet = totals.pickSales - totals.materials - totals.trainer -- what routes are held against each other by
	-- both totals at once (the window shows the other sale under its Total): selling to a vendor, selling on the AH
	totals.vendorNet, totals.ahNet = totals.pickNet, totals.ahSales - totals.materials - totals.trainer
	return { steps = steps, totals = totals, reached = skill, greenForced = greenForced > 0 and greenForced or nil }
end

-- A short step (under SHORT_STEP points) is given to the recipe beside it, or takes a few points from it, where the route
-- costs no more by R.Cost's count (a short step costs SHORT_WORTH there): no visit and no purchase for a single point.
R.TIDY_TRIES = 16
local function Tidy(C, plan)
	if C.opts.smooth == false then return plan end
	local tries, i = 0, 1
	while i <= #plan.steps and tries < R.TIDY_TRIES do
		local st, better = plan.steps[i], nil
		if st.kind == "craft" and st.to - st.from < R.SHORT_STEP then
			for _, dir in ipairs({ -1, 1 }) do
				local j = i + dir
				while plan.steps[j] and plan.steps[j].kind ~= "craft" do j = j + dir end
				local beside = plan.steps[j]
				if beside and beside.r ~= st.r then
					local few = math.min(beside.to - beside.from, 2 * R.SHORT_STEP - (st.to - st.from))
					for _, give in ipairs({ true, false }) do
						tries = tries + 1
						local at = Picks(plan)
						if give then for s = st.from, st.to - 1 do at[s] = beside.r.spell end
						elseif dir < 0 then for s = beside.to - few, beside.to - 1 do at[s] = st.r.spell end
						else for s = beside.from, beside.from + few - 1 do at[s] = st.r.spell end end
						local try = Walk(C, function(s) return at[s] end)
						if BetterRoute(C.opts, try, better or plan) then better = try end
					end
				end
			end
		end
		if better then plan, i = better, math.max(1, i - 1) else i = i + 1 end
	end
	return plan
end

--------------------------------------------------------------------------------
-- Rounds (the same study, 9.1): one Auction House list, the mail, the trainers, then crafting - until the visit that
-- trains the next rank. Every step gets st.round. Whoever stops early has bought one round, not the whole route.
--------------------------------------------------------------------------------
R.ROUND_SMALL = 30000  -- a round whose materials cost less than this is bought with the next one ...
R.ROUND_SLOTS = 60     -- ... when the two fill no more bag slots than this
R.ROUND_POINTS = 20    -- and a round of fewer points always is
-- steps: a plan's (st.r) or a saved route's (recipeOf(st) gives its recipe). Returns the number of rounds.
function R.Rounds(steps, recipeOf)
	local parts, part = {}, nil
	for i, st in ipairs(steps) do
		if not part or (st.kind == "train" and part.points > 0) then
			part = { first = i, points = 0, cost = 0, units = {} }
			parts[#parts + 1] = part
		end
		if st.kind == "craft" then
			part.points, part.cost = part.points + st.to - st.from, part.cost + (st.materials or 0)
			local r = st.r or (recipeOf and recipeOf(st))
			for _, rg in ipairs(r and r.reagents or {}) do part.units[rg[1]] = (part.units[rg[1]] or 0) + rg[2] * (st.crafts or 0) end
		end
		part.last = i
	end
	local function Slots(a, b)
		local n, all = 0, {}
		for _, p in ipairs({ a, b }) do for id, u in pairs(p.units) do all[id] = (all[id] or 0) + u end end
		for id, u in pairs(all) do local item = R.Item(id) n = n + math.ceil(u / math.max(1, item and item.stack or 1)) end
		return n
	end
	local i = 1
	while parts[i + 1] do
		local a, b = parts[i], parts[i + 1]
		if a.points < R.ROUND_POINTS or b.points < R.ROUND_POINTS or (a.cost < R.ROUND_SMALL and Slots(a, b) <= R.ROUND_SLOTS) then
			a.last, a.points, a.cost = b.last, a.points + b.points, a.cost + b.cost
			for id, u in pairs(b.units) do a.units[id] = (a.units[id] or 0) + u end
			table.remove(parts, i + 1)
		else i = i + 1 end
	end
	for n, p in ipairs(parts) do for k = p.first, p.last do steps[k].round = n end end
	return #parts
end

-- Expensive points (the user, 2026-11-30: Tailoring's last 3 points cost 1,500g). A craft step costs
-- (materials + learning - sales) / its points per point; it is expensive at EXPENSIVE_TIMES the route's median step
-- and at least EXPENSIVE_MIN copper a point. Expensive steps at the route's end give plan.stopAt (the skill to stop
-- at instead) and plan.stopSaves (what stopping there saves): the window offers "Stop at 297, save 1,500g".
-- Compared with the steps just before (higher skill costs more by nature: the whole route's median flagged every
-- step past 225 in Tailoring): the median of the last EXPENSIVE_LOOKBACK steps that were not expensive themselves.
local function Expensive(plan)
	local steps, recent, median = plan.steps, {}, 0
	for _, st in ipairs(steps) do
		if st.kind == "craft" then
			st.perPoint = (st.materials + st.learn - st.pickSales) / math.max(1, st.to - st.from)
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
	plan.median = median
	for i = #steps, 1, -1 do
		local st = steps[i]
		if st.kind == "craft" then
			if not st.expensive then break end
			plan.stopAt, plan.stopSaves = st.from, (plan.stopSaves or 0) + st.materials + st.learn - st.pickSales
		elseif st.kind == "train" then
			plan.stopAt, plan.stopSaves = st.at, (plan.stopSaves or 0) + st.cost
		end
	end
end

-- The route: chosen as if you owned nothing, chosen again with the first one's purchases on the ladders, again with the
-- visits weighing more (PUSH; and a fourth time when all of them run out of something), and once more with what you own where you own any of it - each walked for
-- real with what you own, the best of them taken. The route you are on (opts.keep(skill) -> its recipe's spell there)
-- stays unless the new one is better by KEEP_GAIN: 0.99.418, the audit after the user's Alchemy 1-275 (2026-12-06: owning
-- exactly what the Blacksmithing route needs from 75, the calculation from 75 chose another one, 60 gold of what was
-- bought left over).
R.PUSH = 2.5
R.KEEP_GAIN = { cost = 5000, fast = 60 }
function R.Plan(opts)
	local C = Setup(opts)
	local best
	if opts.force then best = Walk(C, opts.force)
	else
		local function Try(blind, hint, push)
			local at = Choose(C, blind, hint, push)
			local plan = Walk(C, function(s) return at[s] end)
			if BetterRoute(opts, plan, best) then best = plan end
			return plan
		end
		local hint
		for pass = 1, 4 do
			local plan = Try(true, hint, pass == 3 and R.PUSH or nil)
			if pass >= 3 and Shorts(best) == 0 then break end
			hint = Hint(plan, hint)
		end
		local any = false
		if opts.owned then
			for _, r in ipairs(C.recipes) do
				if C.fixed[r] then for _, rg in ipairs(r.reagents) do if opts.owned(rg[1]) > 0 then any = true break end end end
				if any then break end
				-- (an item count call per reagent: with nothing owned, every reagent of the line in one slice)
				if opts.yield then opts.yield() end
			end
		end
		if any then Try(false, hint) end
		best = Tidy(C, best)
		if opts.keep then
			local kept = Walk(C, opts.keep)
			best.keptNet = kept.totals.pickNet
			if not BetterRoute(opts, best, kept, Pick(opts, R.KEEP_GAIN)) then
				kept.kept = true
				best = kept
			end
		end
	end
	local t = best.totals
	t.rounds = R.Rounds(best.steps)
	-- the errands take time too (the run of 2026-12-15: 36 minutes planned, casting only; 75 played for two thirds of it)
	t.seconds = t.castSeconds + t.visits * R.VISIT.fast + t.away * R.AWAY.fast + t.rounds * R.SHOP_SECONDS
	Expensive(best)
	return best
end
