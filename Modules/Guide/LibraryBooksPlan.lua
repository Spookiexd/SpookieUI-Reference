-- The Library Books route planner (split out of LibraryBooks.lua 2026-10-19, behaviour unchanged: that chunk was at
-- Lua's 200 locals): the planner table's functions (Books.PLAN) and P.Plan. Loaded right after LibraryBooks.lua, which
-- made the table and shares its helpers through ns.LibraryBooksKit.

local _, ns = ...

local Books = ns.LibraryBooks
local Kit = ns.LibraryBooksKit
local Guard = ns.Guard("library books")
local Nav = ns.Nav
local P = Books.PLAN
local DB, MyLevel, Side, Trainer, State, Pool = Kit.DB, Kit.MyLevel, Kit.Side, Kit.Trainer, Kit.State, Kit.Pool
local Counts, GoalBooks, Skipped = Kit.Counts, Kit.GoalBooks, Kit.Skipped

-- The zone's mob level range: lo, hi (nil in cities).
function P.Range(book)
	if not book.level then return nil end
	local lo, hi = book.level:match("^(%d+)%-(%d+)$")
	hi = tonumber(hi) or tonumber(book.level)
	return tonumber(lo) or hi, hi
end

function P.Enemy() return Side() == "H" and "Alliance" or "Horde" end

-- What a book costs beyond the trip, in seconds, and why in words ("mobs 45-55, up to 25 levels above you").
function P.Danger(book)
	local level, enemy = MyLevel(), P.Enemy()
	local lo, hi = P.Range(book)
	local words = {}
	local cost = 0
	if book.guarded == enemy then
		cost = P.DANGER_K * P.GUARDED_D * P.GUARDED_D
		words[#words + 1] = ("a guarded %s town"):format(enemy)
	end
	local d = hi and math.max(0, hi - level) or 0
	if d > 0 then
		cost = cost + P.DANGER_K * d * d
		words[#words + 1] = ("mobs %d-%d, up to %d level%s above you"):format(lo, hi, d, d == 1 and "" or "s")
	end
	if book.territory == enemy then
		cost = cost + P.ENEMY_LAND
		if book.guarded ~= enemy then words[#words + 1] = enemy .. " land" end
	elseif book.territory == "Contested" or book.territory == "Neutral" then
		cost = cost + P.CONTESTED
	end
	return cost, #words > 0 and table.concat(words, "; ") or nil
end
Books.Danger = P.Danger

-- Where a book is fetched from for the plan: its spot, or the cave mouth (the trip ends there); an alt spot is a place
-- of its own (the nearer one is taken).
function P.SpotPlaces(book)
	local list = {}
	local main = book.entrance and { mapID = book.uiMap, x = book.entrance.x / 100, y = book.entrance.y / 100 }
		or { mapID = book.uiMap, x = book.x / 100, y = book.y / 100 }
	list[1] = main
	for _, spot in ipairs(book.alt or {}) do list[#list + 1] = { mapID = spot.uiMap, x = spot.x / 100, y = spot.y / 100 } end
	return list
end

-- Real travel seconds between two places (the route planner's search, a few ms: P.Refine asks one a frame), kept per pair
-- of rounded world points and the number of flight paths known (a new one changes every answer).
P.cache = {}
function P.WorldOf(place)
	if place.wx then return place.c, place.wx, place.wy end
	if not (Nav and Nav.PlaceWorldPosition) then return nil end
	return Nav.PlaceWorldPosition(place)
end
function P.Travel(from, to)
	local fc, fx, fy = P.WorldOf(from)
	local tc, tx, ty = P.WorldOf(to)
	if not (fc and tc) then return nil end
	local flights = ns.Route and ns.Route.FlightCount and ns.Route.FlightCount() or 0
	if flights ~= P.flights then P.cache, P.flights = {}, flights end
	local key = ("%d:%d:%d>%d:%d:%d"):format(fc, math.floor(fx / 20), math.floor(fy / 20), tc, math.floor(tx / 20), math.floor(ty / 20))
	local known = P.cache[key]
	if known then return known end
	local seconds
	local route = ns.Route
	if route and route.TravelSeconds then
		local ok, s = pcall(route.TravelSeconds, { c = fc, wx = fx, wy = fy }, { c = tc, wx = tx, wy = ty }, route.TravelSpeed and route.TravelSpeed())
		if ok then seconds = s end
	end
	if not seconds then
		local dx, dy = fx - tx, fy - ty
		seconds = fc == tc and math.sqrt(dx * dx + dy * dy) / 7 or 3600
	end
	P.cache[key] = seconds
	return seconds
end
Books.ForgetTravel = function() P.cache, P.flights = {}, nil end

function P.On()
	local db = DB()
	return db.booksSmartRoute ~= false and ns.Route ~= nil
end

-- P.plan: the last plan (nil: worked out again when asked)
function Books.Replan() P.plan = nil end

-- The plan's travel times (review 0.77.3: real searches for every pair cost seconds when the board opened): every place
-- is anchored once (its world point and nearest flight master, Route.QuickAnchor), and the times while choosing are the
-- route planner's quick estimate between anchors, kept per pair (Route.Quick: walking, your flights' real times, boats
-- and zeppelins; no search). The chosen order's legs are then timed with real searches, one a frame (P.Refine).
function P.Prepare(from)
	local route = ns.Route
	local q = route.QuickPrepare(route.TravelSpeed and route.TravelSpeed())
	return { q = q, start = route.QuickAnchor(q, from.c, from.wx, from.wy), anchors = {}, memo = {} }
end

function P.Anchors(ctx, book)
	local list = ctx.anchors[book]
	if list then return list end
	list = {}
	for _, place in ipairs(P.SpotPlaces(book)) do
		local c, x, y = P.WorldOf(place)
		if c then list[#list + 1] = ns.Route.QuickAnchor(ctx.q, c, x, y) end
	end
	ctx.anchors[book] = list
	return list
end

function P.Quick(ctx, a, b)
	local row = ctx.memo[a]
	if not row then row = {} ctx.memo[a] = row end
	local s = row[b]
	if not s then s = ns.Route.Quick(ctx.q, a, b) row[b] = s end
	return s
end

-- The stops in a greedy order (the nearest next): order, seconds[book] from the stop before, spots[book] (anchors).
function P.Tour(ctx, books)
	local order, seconds, spots, left = {}, {}, {}, {}
	for _, book in ipairs(books) do left[book] = true end
	local cur = ctx.start
	for _ = 1, #books do
		local best, bestTravel, bestSpot
		for _, book in ipairs(books) do
			if left[book] then
				for _, anchor in ipairs(P.Anchors(ctx, book)) do
					local s = P.Quick(ctx, cur, anchor)
					if not bestTravel or s < bestTravel then best, bestTravel, bestSpot = book, s, anchor end
				end
			end
		end
		if not best then break end
		left[best] = nil
		order[#order + 1], seconds[best], spots[best] = best, bestTravel, bestSpot
		cur = bestSpot
	end
	return order, seconds, spots
end

-- The chosen order's legs timed with the route planner's own searches, one a frame; the board redrawn once at the end.
function P.Refine(result, from, spots)
	local i = 0
	local prev = { c = from.c, wx = from.wx, wy = from.wy }
	local function Step()
		if P.plan ~= result then return end -- planned again meanwhile
		i = i + 1
		local book = result.order[i]
		if not book then
			result.exact = true
			if Books.Redraw then Books.Redraw() end
			return
		end
		local spot = spots[book]
		local place = { c = spot.c, wx = spot.x, wy = spot.y }
		local s = P.Travel(prev, place)
		if s then result.info[book].seconds = s end
		prev = place
		C_Timer.After(0, Guard(Step))
	end
	C_Timer.After(0, Guard(Step))
end

-- The plan: { order = { book, ... } (the stops, in order), info = { [book] = { seconds, danger, why, over } },
-- left = { [book] = why } (open books not on the way), need, exact (true once the legs are timed with real searches) }.
-- nil when it cannot be made (the fixed route then). Which books: every open one in a tour, then the one costing most
-- (its danger + the trip it adds to the tour) dropped, again, until the goal's count is left; the order is the tour's.
-- opts (the harness): { from = place }; with opts nothing is kept or refined.
local function Plan(opts)
	if P.plan and not opts then return P.plan end
	if not P.On() and not opts then return nil end
	local from = opts and opts.from
	if not from then
		local c, x, y
		if Nav and Nav.PlayerWorldPosition then c, x, y = Nav.PlayerWorldPosition() end
		if not c then return nil end
		from = { c = c, wx = x, wy = y }
	end
	if not opts then Books.plans = (Books.plans or 0) + 1 end -- docs/harness/guideidle.lua: the plans made
	local handed, carried = Counts()
	local need = math.max(0, GoalBooks() - handed - carried)
	local pool, dangers = {}, {}
	for _, book in ipairs(Pool()) do
		if not Trainer(book) and State(book) == "todo" and not Skipped(book) then
			pool[#pool + 1] = book
			dangers[book] = { P.Danger(book) }
		end
	end
	local result = { order = {}, info = {}, left = {}, need = need }
	if need == 0 then -- the goal's count is in hand: nothing to plan
		for _, book in ipairs(pool) do result.left[book] = "not needed for your goal" end
		result.exact = true
		if not opts then P.plan = result end
		return result
	end
	local ctx = P.Prepare(from)
	local dropped = {}
	while #pool > need do
		local order, seconds, spots = P.Tour(ctx, pool)
		local worst, worstValue
		local inTour = {}
		for i, book in ipairs(order) do
			inTour[book] = true
			local prev = i == 1 and ctx.start or spots[order[i - 1]]
			local nextBook = order[i + 1]
			local saved = seconds[book]
			if nextBook then saved = saved + seconds[nextBook] - P.Quick(ctx, prev, spots[nextBook]) end
			local value = dangers[book][1] + saved
			if not worstValue or value > worstValue then worst, worstValue = book, value end
		end
		for _, book in ipairs(pool) do if not inTour[book] then worst = book break end end -- no way there at all
		if not worst then break end
		for i, book in ipairs(pool) do if book == worst then table.remove(pool, i) break end end
		dropped[#dropped + 1] = worst
	end
	local order, seconds, spots = P.Tour(ctx, pool)
	result.order = order
	for _, book in ipairs(order) do
		result.info[book] = { seconds = seconds[book], danger = dangers[book][1], why = dangers[book][2] }
	end
	for _, book in ipairs(dropped) do result.left[book] = dangers[book][2] or "farther away than the books on your way" end
	-- "Chosen over": the nearest book left out that costs more than this stop (Blasted Lands next to the Swamp of Sorrows).
	for _, book in ipairs(order) do
		local nearest, nearestTravel
		for _, other in ipairs(dropped) do
			if dangers[other][1] > dangers[book][1] then
				local anchor = P.Anchors(ctx, other)[1]
				local s = anchor and P.Quick(ctx, spots[book], anchor)
				if s and (not nearestTravel or s < nearestTravel) then nearest, nearestTravel = other, s end
			end
		end
		result.info[book].over = nearest
	end
	if not opts then
		P.plan = result
		P.Refine(result, from, spots)
	end
	return result
end
Books.Plan = Plan

-- The books on your way, the fixed route's way: every librarian book handed in, then the first ones still open in route
-- order (not left out of the way) until the goal's count is reached. Books in the bags always count as on the way.
function P.FixedList()
	local n = GoalBooks()
	local handed = Counts()
	local need = math.max(0, n - handed)
	local list = {}
	for _, book in ipairs(Pool()) do
		if not Trainer(book) then
			local state = State(book)
			if state == "done" then
				list[#list + 1] = book
			elseif need > 0 and (state == "bags" or not Skipped(book)) then
				list[#list + 1] = book
				need = need - 1
			end
		end
	end
	return list
end
P.Plan = Plan -- LibraryBooks.lua: MainList, GridItems, RouteRows
