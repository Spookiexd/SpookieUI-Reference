-- Farming's model (wave 1 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md): the
-- numbers the window and the tooltips show, worked out from the recorder's records (Recorder.lua), the data pack
-- (Data.lua) and the Auction House scans. Pure functions: what they read from the game (prices, item info, the clock)
-- comes in through `deps` (M.Deps() binds the real ones), so docs/harness/farming.lua checks them with numbers.
--
-- Chance (the user, 2026-11-20): a Classic material shows Classic's chance as a plain % beside the player's own "n of m";
-- few own tries never replace a Classic value - both are given. Without a Classic value the player's own n/m is the
-- chance, with a 95 % Wilson range; under UNCERTAIN tries it is "uncertain"; with no try at all, "none" ("No data yet").
-- FOR THE WINDOW: own n/m is per kill since 0.99.421 (a tagged creature's death is a try, looted or not - Recorder.lua
-- OnDeath), as Classic's chance is; before, only a lootable corpse was a try and n/m read high for often-empty mobs. A source
-- with a locked slot (a group's roll) is no try at all (Recorder.lua).
-- Pace: per hour of farming time (paused time left out) over the counted sessions, per place, kind or source.
-- Value (the user, 2026-11-20): the HIGHER of an item's Auction House price less the 5 % cut (P.CUT: the faction
-- house's; the window never knows which house the player will sell at) and its vendor price - vendors often pay more
-- right now; the vendor's alone with no AH price; a grey item always at the vendor's. A price the client has not given yet is unknown, never 0 (the result says how many).
-- Gold per hour = value per try x tries per hour. The pace is NEVER the player's own (the user, 2026-11-22: sessions
-- are play, not measurement): it is worked out from the data alone (M.KillPace, M.NodePace, M.PoolPace, M.FishPace)
-- and always shown with "~"; without the data for it the pace is unknown (nil, shown "-"), never a guess.
-- Unusual?: a session whose gold per hour sits far from that place's other counted sessions (Tukey's fences): outside
-- [Q1 - 1.5 x spread, Q3 + 1.5 x spread] of the others, spread = their Q3 - Q1 but at least a quarter of their median,
-- with at least UNUSUAL_MIN other sessions of MIN_PACE seconds at the same place. It marks, never removes (spec
-- "History", open question 2: 1.5 times the place's spread). A History list asks it per row: each place's gold per
-- hour list is worked out once per recorder version, deps and minute (M.Unusual's cache).
-- Market facts: SpookieUI's own latest scan (ns.Auction.Latest: price, units listed, the scan's time, the normal price)
-- answers anywhere; the 7-day line needs the price history (ns.Auction.Entry), whose load-on-demand addon loads
-- away from the Auction House too (History.lua H.Load is a plain LoadAddOn) - only when asked (opts.history), never in
-- combat (days = nil then, historyWhy = "combat"); its days are those P.Days compares (the latest scan's formula).
local _, ns = ...

local M = {}
ns.FarmModel = M

M.Z = 1.96               -- 95 %
M.UNCERTAIN = 30         -- own tries under this: "uncertain"
M.MIN_PACE = 10 * 60     -- seconds of a counted session before Unusual? judges its gold an hour
M.UNUSUAL_MIN = 3        -- other sessions at a place before one can be "unusual"
M.FENCE = 1.5
-- What one player can do in an hour at most (the caps on the data's supply; conservative on purpose):
M.CAP = {
	kill = 45,   -- 80 s a kill: the fight (~30 s at level), loot or skin and walk to the next (~20 s), eat / drink (~30 s)
	elite = 12,  -- an elite, rare or boss: 5 minutes a kill, the pull, the fight and the rest after it
	herb = 40,   -- 90 s a herb: the ride to the next node in the open (most of it), dismount, the 3 s gather
	ore = 30,    -- 2 minutes a vein: veins are sparser than herbs and the 5 s mining cast comes on top of the ride
	cast = 160,  -- 22 s a cast: cast and bobber (~2 s), the bite inside the bobber's 20 s (~12 s), reel, loot, re-aim
}
-- A fishing cast lands (skill - base + 5) % of the time (CMaNGOS), 0 to 100: base + 95 lands every cast.
M.LAND_ALL = 95

--------------------------------------------------------------------------------
-- Pace: from the data alone (the module comment), tries an hour or nil
--------------------------------------------------------------------------------

-- How many spawns come back an hour: spots up at a time x 3600 / their mean respawn (nil without either).
function M.Supply(up, respawn)
	if not (up and up > 0 and respawn and respawn > 0) then return nil end
	return up * 3600 / respawn
end

-- Kills (or skins) an hour of one mob in one zone: its supply, at most M.CAP.kill (M.CAP.elite for rank > 0).
function M.KillPace(up, respawn, rank)
	local supply = M.Supply(up, respawn)
	if not supply then return nil end
	return math.min(supply, (rank or 0) > 0 and M.CAP.elite or M.CAP.kill)
end

-- Nodes an hour of a zone's node kinds ({ { up, respawn } }): their supply summed, at most the cap ("herb" / "ore").
function M.NodePace(nodes, cap)
	local sum
	for _, n in ipairs(nodes) do
		local s = M.Supply(n.up, n.respawn)
		if s then sum = (sum or 0) + s end
	end
	if not sum then return nil end
	return math.min(sum, M.CAP[cap] or M.CAP.herb)
end

-- The share of casts that land (0-1) at a fishing skill over a base skill; nil when the base is not known. No skill
-- given (Fishing not learned): 1 - what a fisher who lands every cast gets.
function M.Landing(skill, base)
	if base == nil then return nil end
	if not skill then return 1 end
	return math.max(0, math.min(100, skill - base + 5)) / 100
end

-- Catches an hour of open water: casts an hour x the share that lands.
function M.FishPace(landing)
	if not landing then return nil end
	return M.CAP.cast * landing
end

-- Catches an hour of a pool kind in a zone: what its pools give back (spots up x catches each x 3600 / respawn), at most
-- the casts that land in that hour.
function M.PoolPace(up, respawn, catches, landing)
	local supply = M.Supply(up, respawn)
	if not (supply and catches and landing) then return nil end
	return math.min(supply * catches, M.CAP.cast * landing)
end

local function CUT()
	local P = ns.AuctionPrices
	return P and P.CUT or 0.05
end

--------------------------------------------------------------------------------
-- Chance
--------------------------------------------------------------------------------

-- The Wilson score interval of n successes in m tries: low, high (0-1).
function M.Wilson(n, m, z)
	if not (m and m > 0) then return nil end
	z = z or M.Z
	local p = n / m
	local z2 = z * z
	local denom = 1 + z2 / m
	local centre = (p + z2 / (2 * m)) / denom
	local half = z * math.sqrt(p * (1 - p) / m + z2 / (4 * m * m)) / denom
	return math.max(0, centre - half), math.min(1, centre + half)
end

-- A source's chance: classic (0-1 or nil) and the player's own n of m. Returns
-- { state = "classic" | "own" | "uncertain" | "none", classic, n, m, own (n / m or nil), low, high, uncertain }.
-- state says what leads: Classic's value when there is one (own n/m given beside it, never instead), else own.
function M.Chance(classic, n, m)
	n, m = n or 0, m or 0
	local out = { classic = classic, n = n, m = m }
	if m > 0 then
		out.own = n / m
		out.low, out.high = M.Wilson(n, m)
		out.uncertain = m < M.UNCERTAIN
	end
	if classic then
		out.state = "classic"
	elseif m == 0 then
		out.state = "none"
	elseif out.uncertain then
		out.state = "uncertain"
	else
		out.state = "own"
	end
	return out
end

-- One item's own n/m from one source's totals (Recorder.Totals()[source]).
function M.OwnOf(totals, itemID)
	if not totals then return 0, 0 end
	return (totals.h and totals.h[itemID]) or 0, totals.t or 0
end

--------------------------------------------------------------------------------
-- Records: time and place
--------------------------------------------------------------------------------

local function Active(rec, now)
	local R = ns.FarmRecorder
	return R and R.ActiveSeconds(rec, now) or 0
end

-- The place a record mostly happened at (most tries), or its day block's zone.
function M.MainPlace(rec)
	if rec.zone then return rec.zone end
	local best, most
	for place, n in pairs(rec.places or {}) do
		if not most or n > most or (n == most and tostring(place) < tostring(best)) then best, most = place, n end
	end
	return best
end

local function IsSession(rec) return rec.start ~= nil end

-- The pace over counted sessions: { seconds, hours, sessions, tries = { [kind] = n }, perHour = { [kind] = n },
-- items = { [id] = n }, itemsPerHour = { [id] = n }, coin, coinPerHour }. filter (optional): place (the session's main
-- place), source (only that source's tries, items and coin), kind. records: the list to read (default: the recorder's
-- counted records). Day blocks have no time and are never read here.
function M.Pace(filter, records, now)
	filter = filter or {}
	local R = ns.FarmRecorder
	records = records or (R and R.Counted()) or {}
	local out = { seconds = 0, sessions = 0, tries = {}, perHour = {}, items = {}, itemsPerHour = {}, coin = 0 }
	for _, rec in ipairs(records) do
		if IsSession(rec) and rec.count ~= false and (not filter.place or M.MainPlace(rec) == filter.place) then
			local seconds = Active(rec, now)
			if seconds > 0 then
				local used = false
				for key, s in pairs(rec.src or {}) do
					local kind = R and R.ParseSource(key) or key:sub(1, 1)
					if (not filter.source or key == filter.source) and (not filter.kind or kind == filter.kind) then
						used = true
						out.tries[kind] = (out.tries[kind] or 0) + (s.t or 0)
						for id, n in pairs(s.i or {}) do out.items[id] = (out.items[id] or 0) + n end
						out.coin = out.coin + (s.c or 0)
					end
				end
				if used or not (filter.source or filter.kind) then
					out.seconds = out.seconds + seconds
					out.sessions = out.sessions + 1
				end
			end
		end
	end
	out.hours = out.seconds / 3600
	if out.hours > 0 then
		for k, n in pairs(out.tries) do out.perHour[k] = n / out.hours end
		for id, n in pairs(out.items) do out.itemsPerHour[id] = n / out.hours end
		out.coinPerHour = out.coin / out.hours
	end
	return out
end

--------------------------------------------------------------------------------
-- Value
--------------------------------------------------------------------------------

-- The game's side: an item's AH price per unit (copper, SpookieUI's latest scan of this realm and faction, or nil) and
-- its quality and vendor price (nil when the client has not loaded the item yet); the clock.
local defaultDeps
function M.Deps()
	if defaultDeps then return defaultDeps end
	defaultDeps = {
		price = function(itemID)
			local A = ns.Auction
			local latest = A and A.Latest and ns.Call(A.Latest, tostring(itemID))
			return type(latest) == "table" and latest.price or nil
		end,
		info = function(itemID)
			if not (C_Item and C_Item.GetItemInfo) then return nil end
			local name, _, quality, _, _, _, _, _, _, _, sellPrice = ns.Call(C_Item.GetItemInfo, itemID)
			if not name then return nil end
			return ns.Plain(quality, "number"), ns.Plain(sellPrice, "number")
		end,
		now = function() return GetServerTime() end,
	}
	return defaultDeps
end

-- One unit's worth: copper and how ("ah" | "vendor"), or nil when nothing is known yet. quality / vendor: the item's,
-- when the caller knows them (the data pack's items table): the client is not asked then.
function M.ItemValue(itemID, deps, quality, vendor)
	deps = deps or M.Deps()
	if quality == nil then quality, vendor = deps.info(itemID) end
	if quality == 0 then return vendor, vendor and "vendor" or nil end
	local price = deps.price(itemID)
	local net = price and math.floor(price * (1 - CUT())) or nil
	if net and (not vendor or net >= vendor) then return net, "ah" end
	if vendor then return vendor, "vendor" end
	return nil
end

-- What items and coin are worth: copper, and how many item kinds had no known value (left out of the sum).
function M.ValueOf(items, coin, deps)
	deps = deps or M.Deps()
	local total, unknown = coin or 0, 0
	for id, n in pairs(items or {}) do
		local each = M.ItemValue(id, deps)
		if each then total = total + each * n else unknown = unknown + 1 end
	end
	return total, unknown
end

-- One source's worth per try (its items and coin over its tries), or nil with no try.
function M.ValuePerTry(totals, deps)
	if not (totals and (totals.t or 0) > 0) then return nil end
	local value, unknown = M.ValueOf(totals.i, totals.c, deps)
	return value / totals.t, unknown
end

-- Gold per hour from a value per try and the data's pace (tries an hour): copper an hour, or nil when either is not
-- known (never a guessed pace).
function M.GoldPerHour(valuePerTry, pace)
	if not (valuePerTry and pace) then return nil end
	return valuePerTry * pace
end

-- A session's gold per hour (everything it got: items and coin), or nil under a minute of farming time.
function M.RecordGoldPerHour(rec, deps, now)
	if not IsSession(rec) then return nil end
	deps = deps or M.Deps()
	local seconds = Active(rec, now or deps.now())
	if seconds < 60 then return nil end
	local value = M.ValueOf(rec.items, rec.coin, deps)
	return value / (seconds / 3600)
end

--------------------------------------------------------------------------------
-- Unusual?
--------------------------------------------------------------------------------

local function Quantile(sorted, q)
	local n = #sorted
	if n == 0 then return nil end
	local pos = 1 + (n - 1) * q
	local lo = math.floor(pos)
	local hi = math.min(n, lo + 1)
	return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo)
end

-- Each place's counted sessions of MIN_PACE seconds with their gold per hour, sorted by it: { [place] = { { rec, g } } }.
-- Worked out once per records list (or the recorder's version), deps and minute: a History list asks per row.
local placeCache = {}
local function PlaceList(records, deps, now)
	local R = ns.FarmRecorder
	local minute = math.floor(now / 60)
	local c = placeCache
	if c.lists and c.records == records and c.deps == deps and c.minute == minute and (records or c.version == (R and R.Version())) then
		return c.lists
	end
	local lists = {}
	for _, other in ipairs(records or (R and R.Counted()) or {}) do
		if IsSession(other) and other.count ~= false and Active(other, now) >= M.MIN_PACE then
			local g = M.RecordGoldPerHour(other, deps, now)
			if g then
				local place = M.MainPlace(other)
				lists[place] = lists[place] or {}
				local list = lists[place]
				list[#list + 1] = { rec = other, g = g }
			end
		end
	end
	for _, list in pairs(lists) do table.sort(list, function(a, b) return a.g < b.g end) end
	placeCache = { lists = lists, records = records, deps = deps, minute = minute, version = R and R.Version() }
	return lists
end

-- Whether a session's gold per hour is far from its place's other counted sessions: unusual (boolean) and
-- { value, median, q1, q3, spread, low, high, others }; nil (not judged) with too few others or too little time.
function M.Unusual(rec, records, deps, now)
	deps = deps or M.Deps()
	now = now or deps.now()
	if not IsSession(rec) or Active(rec, now) < M.MIN_PACE then return nil end
	local value = M.RecordGoldPerHour(rec, deps, now)
	if not value then return nil end
	local place = M.MainPlace(rec)
	local others = {}
	for _, e in ipairs(PlaceList(records, deps, now)[place] or {}) do
		if e.rec ~= rec then others[#others + 1] = e.g end
	end
	if #others < M.UNUSUAL_MIN then return nil end
	local q1, median, q3 = Quantile(others, 0.25), Quantile(others, 0.5), Quantile(others, 0.75)
	local spread = math.max(q3 - q1, median * 0.25)
	local low, high = q1 - M.FENCE * spread, q3 + M.FENCE * spread
	return value < low or value > high, { value = value, median = median, q1 = q1, q3 = q3, spread = spread, low = low, high = high, others = #others }
end

--------------------------------------------------------------------------------
-- Market facts
--------------------------------------------------------------------------------

-- An item's market: { price (per unit), net (after the cut), listed (units in the latest scan), at (its server time),
-- age (seconds), normal (the median of the kept days) } from SpookieUI's own latest scan, plus with opts.history the
-- last 7 days { { day, price } } from the price history (loads its addon when it is not yet). nil without a scan.
function M.Market(itemID, opts, now)
	local A = ns.Auction
	if not (A and A.Latest) then return nil end
	local key = tostring(itemID)
	local latest = ns.Call(A.Latest, key)
	if type(latest) ~= "table" or not latest.price then return nil end
	now = now or GetServerTime()
	local out = { price = latest.price, net = math.floor(latest.price * (1 - CUT())), listed = latest.units, at = latest.at,
		age = latest.at and math.max(0, now - latest.at) or nil, normal = latest.normal }
	if opts and opts.history and A.Entry then
		-- (A.Entry loads the history's addon: never in combat)
		if InCombatLockdown and InCombatLockdown() then out.historyWhy = "combat" return out end
		local entry = ns.Call(A.Entry, key)
		local P = ns.AuctionPrices
		local today = P and P.Day and P.Day(now)
		out.days = {}
		if type(entry) == "table" and type(entry.days) == "table" and today then
			local days = P.Days and ns.Call(P.Days, entry) or entry.days
			for _, d in ipairs(type(days) == "table" and days or {}) do
				if d.day > today - 7 then out.days[#out.days + 1] = { day = d.day, price = d.price } end
			end
		end
	end
	return out
end
