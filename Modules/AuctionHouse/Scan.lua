-- Auction House full scan (docs/specs/2026-09-30-auction-house-design.md, part 1). C_AuctionHouse.ReplicateItems
-- loads the whole AH at once, at most every 15 minutes per account; REPLICATE_ITEM_LIST_UPDATE says it is there.
-- [LIVE 2026-09-30] it exists on Forever: 77,267 rows, the list 11.1 s after the call. It is the only full scan; there
-- is no other "getall" to fall back to (without it, Scan says so and Deals works from the last saved list and live
-- item searches). Rows are read in frame-sized batches: at least 250 (Auctionator's proven pace), more while the frame
-- has time left (BUDGET_MS, at most BATCH_MAX) - never the whole list in one frame (rulebook 2026-09-30 incident). A row
-- without full info waits for its item (ItemEventListener); the scan ends 2 s after the last row, and a row that never
-- loads counts by item id alone. The AH closing before the list came drops the scan - the request still counts with
-- the server, so our 15-minute timer keeps running (0.99.114; it was given back until then); after it
-- came (0.99.114) the scan reads on when the rows stay readable, else it pauses until the AH opens with the same list
-- (S.state "suspended") - the server's 15 minutes run from its answer either way. The request waits for the client's
-- message throttle and goes again if the client drops it (Send, below). No answer within 150 s (TIMEOUT): asked once
-- more (S.Timeout), then refused, said in chat. What the last scan took is kept (S.Stats, /spookie ahprobe), and what
-- the last attempt did (store.scanTrace, the same probe). The prices are saved over several
-- frames too (state "saving", SaveSlice): the whole list in one frame froze the game for 0.8 s (audit #1).
local _, ns = ...

local P = ns.AuctionPrices
local S = ns.AuctionScan or {}
ns.AuctionScan = S

local Guard = ns.Guard("auction")
-- TIMEOUT: the server's wait grows with the AH: 12 s for 222,061 rows, 20 s for 273,869, 24 s for 314,815 (2026-12-06
-- mornings), about 64 s for 359,685 one evening (2026-12-04). At 30 s every evening scan was asked twice and given up
-- after 60 s (the user and a friend 2026-12-06, "..." while Auctionator's scan, which waits,
-- got the list). 90 s, then one more ask: up to 180 s (0.99.428) - and the first such scan, 400,677 rows, took 190 s
-- with its read, so about 160 s of waiting, asked twice (the user 2026-12-06). 150 s, then one more: up to 300 s (0.99.429).
local THROTTLE, BATCH, SETTLE, TIMEOUT = 900, 250, 2, 150
-- No answer within TIMEOUT: the scan asks again by itself RETRIES times before it gives up (S.Timeout).
local RETRIES = 1
-- A batch reads BATCH rows, then more while it has spent under READ_MS of the frame, at most BATCH_MAX. 0.99.114:
-- 321,641 rows took 27 s at 6 ms a frame (2026-11-14, every frame stopped at the 250 floor); 10 ms with half the work
-- per row (one link call, a link -> key memo) reads them in about half the time. BUDGET_MS: the save's slices.
local BUDGET_MS, READ_MS, BATCH_MAX = 6, 10, 4000
-- A save slice records SAVE_MIN keys, then more while it has spent under BUDGET_MS of the frame.
local SAVE_MIN = 50

S.state = "idle"
S.progress = { read = 0, total = 0 }
S.onDone = {}

-- pendingByItem: itemID -> the row indices waiting for that item (one item callback per item, not per row).
-- readDone: every batch has been read; only then may the last loaded item end the scan (review 0.29.0: an early
-- item load ended a large scan with its later batches unread).
local rowsByKey, pendingByItem, waiting, readDone, generation = {}, {}, 0, false, 0
-- linkKey: each link's price key for this scan (P.KeyFromLink's own memo keeps 2000 links and started over ~160 times
-- in a 321k scan); nextRow: the next row to read (a scan the AH closed on goes on from there, Resume); house: the
-- house the scan reads (the zone at the start: a save after the AH closed still files it there).
local linkKey, linkCount, nextRow, house = {}, 0, 0, nil
local LINK_MEMO = 100000
local suspendedAt -- when the AH closed on a scan whose list went with it (S.state "suspended")
-- Deals (part 5, v2 page: docs/mockups/ah-deals-v2.html): rows that cost less than a vendor pays, found while reading.
-- vendorPrice caches each item's sell price for the scan (C_Item.GetItemInfo return 11; loaded for every row with
-- full info). One deal per item version (the user, 2026-10-04: "...", not a row per price):
--   a stackable (a commodity on Forever): one deal per item, its cheap units as tiers { unit, count } cheapest first.
--     A commodity purchase takes the cheapest units of all listings anyway, so one press buys every cheap unit;
--   anything else: one deal per item version (S.VariantKey: suffix and bonus IDs), its auctions as lots
--     { count, buyout } most profit first. One press buys one auction (PlaceBid needs a hardware event per auction).
--   Both carry count (units), buyout (what all of them cost), profit (what a vendor pays more), auctions, vendor.
-- dealGroups: group key (see AddDeal) -> the deal.
local deals, dealGroups, vendorPrice = {}, {}, {}
-- 500 deals on the page; a deal keeps at most MAX_LOTS auctions (the most profitable), so the saved list stays small.
local MAX_DEALS, MAX_LOTS = 500, 500
-- The saved deal list's format. 4: one deal per item version with tiers / lots. Older lists (3: grouped by unit or lot
-- price; 0.32 ungrouped) are regrouped when read.
local DEALS_VERSION = 4
-- What the scan in progress has taken so far (S.Stats keeps the last finished one's).
local readStarted, waitTook
-- The save in progress (SaveStart): the keys to record in order, the next one, the scan's time and day, what the scan
-- took (written to the store with the last slice), the keys priced so far and how many slices it has taken.
local saveKeys, saveNext, saveNow, saveToday, saveStats, savePriced, saveGen, saveSlices = {}, 1, 0, 0, nil, 0, 0, 0
local events = CreateFrame("Frame")

local function Changed() if S.OnChange then Guard(S.OnChange)() end end

function S.Cooldown()
	local last = ns.Auction.Store().lastReplicate or 0
	return math.max(0, last + THROTTLE - GetServerTime())
end

-- The scan's request goes through the client's Auction House message throttle like a search does, and a message the
-- client cannot send it drops (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED): the server never hears it and no list comes.
-- 2026-11-07 the user's scans all ended "..." ("..."); the likeliest
-- cause is a busy throttle - the AH just opened, Blizzard's browse and our price searches (Live.lua) going out. So
-- while a scan waits for its list our own searches hold (L.Pause "scan"), the request goes only once the throttle is
-- ready (AUCTION_HOUSE_THROTTLED_SYSTEM_READY, polled every POLL s, sent anyway after READY_WAIT s), and a drop right
-- after it (DROP_WINDOW s) sends it again, at most DROP_RESENDS times. trace: what this attempt did, kept in the store
-- (scanTrace) for /spookie ahprobe, so the next refusal says why instead of a guess.
local READY_WAIT, POLL, DROP_WINDOW, DROP_RESENDS = 10, 0.5, 1.5, 2
local THROTTLE_EVENTS = { "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" }
local trace, livePaused, due, dueSince, sentAt, polling

local function Note(text)
	if not trace or #trace.lines >= 30 then return end
	trace.lines[#trace.lines + 1] = ("%.1fs %s"):format(GetTime() - trace.started, text)
end
local function KeepTrace()
	if trace then ns.Auction.Store().scanTrace = trace.lines end
end
-- How our searches (Live.lua) wait for the scan: "all" until the request has gone out (a busy throttle drops it,
-- 2026-11-07), then "background" until the list comes (0.99.114, the user 2026-11-15: every search stood still for the
-- server's 20-60 s, three times in a row), nil.
local function PauseLive(level)
	level = level or nil
	if livePaused == level then return end
	livePaused = level
	local L = ns.AuctionLive
	if L and L.Pause then L.Pause("scan", level == "all") end
	if L and L.PauseBackground then L.PauseBackground("scan", level ~= nil) end
end
local function UnregisterThrottle()
	for _, event in ipairs(THROTTLE_EVENTS) do events:UnregisterEvent(event) end
end

local function Stop()
	S.state = "idle"
	events:UnregisterAllEvents()
	PauseLive(nil)
	due, sentAt, polling = nil, nil, nil
	rowsByKey, pendingByItem, waiting, readDone = {}, {}, 0, false
	linkKey, linkCount, nextRow, house = {}, 0, 0, nil
	if ns.Auction then ns.Auction.houseOverride = nil end
	deals, dealGroups, vendorPrice = {}, {}, {}
	saveKeys, saveStats = {}, nil
	generation = generation + 1 -- timers of the old scan see a new generation and do nothing
	Changed()
end

-- A key's rows as one flat list { unit1, count1, unit2, count2, ... } (P.ScanPriceFlat): a table per listing held
-- 14.6 MB for 100k listings in the harness (audit #1).
local function Add(key, unit, count)
	local list = rowsByKey[key]
	if not list then list = {} rowsByKey[key] = list end
	local n = #list
	list[n + 1], list[n + 2] = unit, count
end

-- A commodity: bought by count (StartCommoditiesPurchase), not by auction. true / false, or nil while the item is not
-- cached (GetItemMaxStackSizeByID answers nil then: after a /reload, review 0.33).
function S.IsStackable(itemID)
	local stack = C_Item.GetItemMaxStackSizeByID(itemID)
	if stack == nil then return nil end
	return stack > 1
end

-- Which version of an item a link is: the price key (P.KeyFromLink: suffix and bonus IDs - on Forever a random suffix
-- is a bonus ID, 2026-10-01), or the item ID when there is no link.
function S.VariantKey(link, itemID)
	return P.KeyFromLink(link) or tostring(itemID)
end

-- One auction into its deal (row: itemID, link, count, buyout, vendor, commodity). deal.commodity is settled here when
-- it can be (the scan reads loaded rows, so it nearly always can); unknown, the deal is kept like a single item
-- (Deals.lua asks the stack size again at buy time, and a live search that answers as a commodity switches it).
local function AddDeal(into, groups, row)
	local commodity = row.commodity
	if commodity == nil then commodity = S.IsStackable(row.itemID) end
	local key = commodity and ("c:" .. row.itemID) or ("i:" .. S.VariantKey(row.link, row.itemID))
	local deal = groups[key]
	if not deal then
		deal = { itemID = row.itemID, link = row.link, vendor = row.vendor, commodity = commodity, count = 0, buyout = 0, profit = 0, auctions = 0 }
		if commodity then deal.tiers = {} else deal.lots = {} end
		groups[key] = deal
		into[#into + 1] = deal
	end
	deal.count = deal.count + row.count
	deal.buyout = deal.buyout + row.buyout
	deal.auctions = deal.auctions + 1
	deal.profit = deal.vendor * deal.count - deal.buyout
	if commodity then
		-- tierAt: unit -> its tier while the deal is built (a list walk per row was rows x tiers; Tidy drops it).
		local unit = row.buyout / row.count
		deal.tierAt = deal.tierAt or {}
		local tier = deal.tierAt[unit]
		if tier then tier[2] = tier[2] + row.count return end
		tier = { unit, row.count }
		deal.tiers[#deal.tiers + 1] = tier
		deal.tierAt[unit] = tier
	else
		deal.lots[#deal.lots + 1] = { row.count, row.buyout }
	end
end

-- Tidy: each deal's tiers cheapest first, lots most profitable first (cut to MAX_LOTS, the sums following the cut).
local function Tidy(deal)
	deal.tierAt = nil
	if deal.tiers then
		table.sort(deal.tiers, function(a, b) return a[1] < b[1] end)
	elseif deal.lots then
		local vendor = deal.vendor
		table.sort(deal.lots, function(a, b)
			local pa, pb = vendor * a[1] - a[2], vendor * b[1] - b[2]
			if pa ~= pb then return pa > pb end
			return a[2] < b[2]
		end)
		if #deal.lots > MAX_LOTS then
			for i = #deal.lots, MAX_LOTS + 1, -1 do deal.lots[i] = nil end
			local count, buyout = 0, 0
			for _, lot in ipairs(deal.lots) do count, buyout = count + lot[1], buyout + lot[2] end
			deal.count, deal.buyout, deal.auctions = count, buyout, #deal.lots
			deal.profit = vendor * count - buyout
		end
	end
end

-- This character's names as an auction's owner may read: the full one ("My Character") and the first part. Once per
-- session (a scan reads thousands of rows).
local myFull, myFirst
local function IsMine(owner)
	if not myFull or myFull == "?" then myFull, myFirst = ns.PlayerName(), ns.PlayerFirstName() or false end
	return owner == myFull or owner == myFirst
end

-- One row into rowsByKey; false when its item is not loaded yet.
local function ReadRow(index, final)
	local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID, hasAllInfo = C_AuctionHouse.GetReplicateItemInfo(index)
	if not itemID or not count or count <= 0 then return true end
	if not buyout or buyout <= 0 then return true end -- bid only: no buyout to learn from
	-- The player's own auctions are not the market (2026-10-01 in game: the cape the user had posted at 9s became
	-- the scan's price, under the 10s everyone else asked) and are never a deal to buy.
	if owner and IsMine(owner) then return true end
	if not hasAllInfo and not final then return false, itemID end
	local link = C_AuctionHouse.GetReplicateItemLink(index)
	local key = link and linkKey[link]
	if not key then
		key = P.KeyFromLink(link) or tostring(itemID)
		if link then
			linkCount = linkCount + 1
			if linkCount > LINK_MEMO then linkKey, linkCount = {}, 1 end -- bounded: links that are all different
			linkKey[link] = key
		end
	end
	Add(key, buyout / count, count)
	-- An item not cached yet answers no vendor price; it is not remembered as none, so a later row of the item (or the
	-- final pass) asks again once it has loaded.
	local vendor = vendorPrice[itemID]
	if vendor == nil then
		vendor = select(11, C_Item.GetItemInfo(itemID))
		vendorPrice[itemID] = vendor
	end
	local profit = vendor and P.DealProfit(buyout, count, vendor)
	if profit then
		AddDeal(deals, dealGroups, { itemID = itemID, link = link, count = count, buyout = buyout, vendor = vendor, profit = profit })
	end
	return true
end

-- Best profit first, at most MAX_DEALS (Deals.lua sorts the page its own way).
local function SortAndCap(list)
	for _, deal in ipairs(list) do Tidy(deal) end
	table.sort(list, function(a, b) return a.profit > b.profit end)
	for i = #list, MAX_DEALS + 1, -1 do list[i] = nil end
	return list
end

-- The deals of the last finished scan in this house.
local function SaveDeals()
	local store = ns.Auction.Store()
	if type(store.deals) ~= "table" then store.deals = {} end
	store.deals[house or ns.Auction.HouseKey()] = { at = GetServerTime(), version = DEALS_VERSION, list = SortAndCap(deals) }
end

local function Positive(value) return type(value) == "number" and value > 0 end

-- A saved list of an older format (or damaged): entries that are not whole deals are dropped, the rest regrouped
-- auction by auction (a v3 group of N auctions is N lots of `lot` at `lotBuyout`). The version is stamped at once, so
-- the deal tables (and the rows' state in Deals.lua) are not rebuilt on every read; an item whose kind was unknown
-- here is settled at buy time (review 0.33.1).
local MIGRATE_AUCTIONS = 1000 -- per old entry, at most (a damaged count must not loop for long)
local function Migrate(saved)
	local list, groups = {}, {}
	for _, deal in ipairs(type(saved.list) == "table" and saved.list or {}) do
		if type(deal) == "table" and type(deal.itemID) == "number" and Positive(deal.count) and Positive(deal.buyout)
			and Positive(deal.vendor) and Positive(deal.profit) then
			local commodity
			if type(deal.commodity) == "boolean" then commodity = deal.commodity end
			local link = type(deal.link) == "string" and deal.link or nil
			local auctions = math.min(MIGRATE_AUCTIONS, Positive(deal.auctions) and math.floor(deal.auctions) or 1)
			local lot = Positive(deal.lot) and deal.lot or deal.count / auctions
			local lotBuyout = Positive(deal.lotBuyout) and deal.lotBuyout or deal.buyout / auctions
			for _ = 1, auctions do
				AddDeal(list, groups, { itemID = deal.itemID, link = link, count = lot, buyout = lotBuyout, vendor = deal.vendor, commodity = commodity })
			end
		end
	end
	saved.list = SortAndCap(list)
	saved.version = DEALS_VERSION
	if type(saved.at) ~= "number" then saved.at = nil end
end

function S.Deals()
	local store = ns.Auction.Store()
	local found = type(store.deals) == "table" and store.deals[ns.Auction.HouseKey()]
	if type(found) ~= "table" then return {}, nil end
	if found.version ~= DEALS_VERSION then Migrate(found) end
	return found.list, found.at
end

local RunSlice

-- Price ladders (the profession planner, Modules/Professions/Route.lua: buying 60 costs the 60 cheapest, not 60 x the
-- lowest). Kept for recipe reagents only (Data/ProfessionsRecipes.lua; a set built once), from the last scan alone:
-- store.ladders[house][itemID] = "unit:count,unit:count,..." cheapest first: listings within LADDER_BAND of a step's
-- first unit price join that step (at their average), at most LADDER_STEPS steps; the rest is one last step at its
-- MEDIAN unit price. (Until 0.99.400 the 13th step on was one step at its average: a few listings at 50x pulled it up -
-- 6,240 Linen Cloth "at 20s" - so a big route was priced far too dear and the buy guard held big buys to that average;
-- docs/tools/cjsim.lua, 2026-12-05.) Read by S.Ladder.
local LADDER_STEPS, LADDER_BAND = 16, 1.05
local reagentSet
local function Reagents()
	if reagentSet then return reagentSet end
	reagentSet = {}
	local data = ns.Data and ns.Data.Professions and ns.Data.Professions.recipes
	for _, list in pairs(data or {}) do
		for _, text in ipairs(list) do
			local reagents = text:match("^%d+ %d+ %d+ %d+ %d+ %d+ (%S+)")
			if reagents and reagents ~= "-" then
				for id in reagents:gmatch("(%d+)%*") do reagentSet[id] = true end
			end
		end
	end
	return reagentSet
end

function S.PackLadder(rows)
	if type(rows) ~= "table" or #rows < 2 then return nil end
	local pairsList = {}
	for i = 1, #rows - 1, 2 do pairsList[#pairsList + 1] = { rows[i], rows[i + 1] } end
	table.sort(pairsList, function(a, b) return a[1] < b[1] end)
	local steps, tail, tailUnits = {}, {}, 0
	for _, p in ipairs(pairsList) do
		local last = steps[#steps]
		if #tail == 0 and last and p[1] <= last[4] * LADDER_BAND then
			last[3], last[2] = last[3] + p[1] * p[2], last[2] + p[2] -- [3]: the step's total copper
		elseif #tail == 0 and #steps < LADDER_STEPS then
			steps[#steps + 1] = { p[1], p[2], p[1] * p[2], p[1] } -- [4]: the step's first unit price
		else
			tail[#tail + 1] = p
			tailUnits = tailUnits + p[2]
		end
	end
	if tailUnits > 0 then
		-- (the median unit of the rest: the units are in price order)
		local half, acc, median = tailUnits / 2, 0, tail[#tail][1]
		for _, p in ipairs(tail) do
			acc = acc + p[2]
			if acc >= half then median = p[1] break end
		end
		steps[#steps + 1] = { median, tailUnits, median * tailUnits, median }
	end
	local out = {}
	-- %.0f: the client's %d is 32-bit - a listing at 223,856 gold a unit (2238567574 copper) stopped the whole save
	-- with "integer overflow" (report 20261205-015226: the scan never counted, "...")
	for i, st in ipairs(steps) do out[i] = ("%.0f:%.0f"):format(math.floor(st[3] / st[2] + 0.5), st[2]) end
	return table.concat(out, ",")
end

-- itemID -> { unit, count, unit, count, ... } cheapest first, from this house's last scan; nil when none.
function S.Ladder(itemID)
	local store = ns.Auction.Store()
	local mine = type(store.ladders) == "table" and store.ladders[ns.Auction.HouseKey()]
	local packed = type(mine) == "table" and mine[tostring(itemID)]
	if type(packed) ~= "string" then return nil end
	local list = {}
	for unit, count in packed:gmatch("(%d+):(%d+)") do list[#list + 1], list[#list + 2] = tonumber(unit), tonumber(count) end
	return #list > 0 and list or nil
end

local ladderInto -- this save's table (store.ladders[house], emptied at the save's start)

-- The scan's prices into the store, one slice per frame (audit #1: 12,000 keys in one frame froze the game for 0.8 s
-- and made 34 MB of garbage). A slice records SAVE_MIN keys, then more while it has spent under BUDGET_MS. The clock
-- is read per slice (debugprofilestop; the harness counts with its own). The scan's time goes with each price
-- (P.Record's `at`): a price keeps the time of the scan that saw it. So does the lowest listing, which the tooltip
-- shows beside the market price. After the last key: the stats, the chat line, the button's result, the listeners.
local function SaveSlice(gen)
	if gen ~= generation or S.state ~= "saving" then return true end
	saveSlices = saveSlices + 1
	local clock = debugprofilestop
	local started = clock and clock()
	local first, total = saveNext, #saveKeys
	local index = first
	while index <= total do
		if index - first >= SAVE_MIN and not (started and clock() - started < BUDGET_MS) then break end
		local key = saveKeys[index]
		local price, units, lowest = P.ScanPriceFlat(rowsByKey[key])
		if price then ns.Auction.Record(key, saveToday, price, units, saveNow, lowest) savePriced = savePriced + 1 end
		-- one item that cannot be packed loses its ladder, never the rest of the save
		if ladderInto and Reagents()[key] then
			local ok, packed = pcall(S.PackLadder, rowsByKey[key])
			ladderInto[key] = ok and packed or nil
		end
		rowsByKey[key] = nil -- done with: the rows go as the save goes
		index = index + 1
	end
	saveNext = index
	S.progress.saved = index - 1
	if index <= total then
		Changed()
		C_Timer.After(0, RunSlice)
		return true
	end
	local store = ns.Auction.Store()
	local stats = saveStats
	store.scanStats = stats
	local saved = type(store.deals) == "table" and store.deals[house or ns.Auction.HouseKey()]
	ns.Print(("scan done: %d auctions read in %d s, %d items priced, %d deals."):format(stats.rows,
		math.floor((stats.wait or 0) + (stats.read or 0) + 0.5), savePriced, saved and #saved.list or 0))
	S.lastResult = { keys = savePriced, at = GetTime() } -- the button shows it for a moment (AuctionHouse.lua)
	for _, listener in ipairs(S.onDone) do Guard(listener)() end -- pages that show scan results (Deals, Prices)
	Stop()
	return true
end
local GuardedSlice = Guard(SaveSlice)

-- The next slice: one function for every slice, no closure per slice or key. A slice that fails ends the save (the
-- keys recorded so far stay), so the button never hangs at "Saving".
-- The prices go to the house the scan read (house: the zone at its start, ns.Auction.HouseKey), wherever the player
-- is by now.
function RunSlice()
	local gen = saveGen
	ns.Auction.houseOverride = house
	local ok = GuardedSlice(gen)
	ns.Auction.houseOverride = nil
	if not ok and gen == generation and S.state == "saving" then Stop() end
end

-- Every row is read: the deals are saved at once, the prices over the next frames (SaveSlice).
local function SaveStart(gen)
	SaveDeals()
	saveNow = GetServerTime()
	saveToday = P.Day(saveNow)
	-- What this scan took (S.Stats): the server's wait, the reading, the rows. Written with the last slice.
	saveStats = { rows = S.progress.total, wait = waitTook, read = readStarted and (GetTime() - readStarted) or nil, at = saveNow }
	local keys = {}
	for key in pairs(rowsByKey) do keys[#keys + 1] = key end
	local store = ns.Auction.Store()
	if type(store.ladders) ~= "table" then store.ladders = {} end
	ladderInto = {}
	store.ladders[house or ns.Auction.HouseKey()] = ladderInto
	saveKeys, saveNext, savePriced, saveGen, saveSlices = keys, 1, 0, gen, 0
	S.state = "saving"
	S.progress.saved, S.progress.keys = 0, #keys
	RunSlice()
end

local ListLost -- below
local function Finish(gen)
	if gen ~= generation or S.state ~= "reading" then return true end
	if (C_AuctionHouse.GetNumReplicateItems() or 0) ~= S.progress.total then ListLost(gen) return true end
	for _, indices in pairs(pendingByItem) do -- never loaded: counted by item id
		for _, index in ipairs(indices) do ReadRow(index, true) end
	end
	SaveStart(gen)
	return true
end

-- Harness only (docs/harness/ahslices.lua): a save of these rows (key -> { unit1, count1, ... } as Add keeps them, used
-- up by the save) as if a scan had just read them; and the slices the last save took.
function S.TestSave(rows)
	if not SpookieUIHarness then return end -- never in the game: it would stop a running scan
	Stop()
	if C_EventUtils.IsEventValid("AUCTION_HOUSE_CLOSED") then events:RegisterEvent("AUCTION_HOUSE_CLOSED") end
	rowsByKey = rows
	local count = 0
	for _, list in pairs(rows) do count = count + #list / 2 end
	S.state = "reading"
	S.progress.read, S.progress.total = count, count
	waitTook, readStarted = 0, GetTime()
	SaveStart(generation)
end
function S.SliceCount() return saveSlices end

-- A reading step that throws ends the scan and says so (sweep 2026-11-15: an error left it at "Scan 7x%" for the rest
-- of the visit, unguarded timers, nothing scheduled). The server answered: its 15 minutes run (lastReplicate stays).
local function Failed(gen)
	if gen ~= generation or (S.state ~= "reading" and S.state ~= "suspended") then return end
	ns.Print(("scan stopped: an error while reading the auctions (%d / %d), nothing was saved."):format(S.progress.read, S.progress.total))
	Note("an error while reading")
	KeepTrace()
	Stop()
end
-- The list changed under the scan (the client let it go): stopped, nothing saved; the server's 15 minutes still run.
function ListLost(gen)
	if gen ~= generation or S.state ~= "reading" then return end
	Note(("the list went at row %d"):format(nextRow))
	KeepTrace()
	ns.Print(("scan stopped: the auction list went away at %d / %d auctions, nothing was saved."):format(nextRow, S.progress.total))
	Stop()
end
local GuardedFinish = Guard(Finish)
local function FinishSoon(gen, delay)
	C_Timer.After(delay, function()
		if gen == generation and S.state == "reading" and not GuardedFinish(gen) then Failed(gen) end
	end)
end

local function Settle(gen)
	C_Timer.After(SETTLE, function()
		if waiting == 0 and gen == generation and S.state == "reading" and not GuardedFinish(gen) then Failed(gen) end
	end)
end

function S.ItemLoaded(itemID)
	if S.state ~= "reading" then return end
	local indices = pendingByItem[itemID]
	if not indices then return end
	pendingByItem[itemID] = nil
	for _, index in ipairs(indices) do ReadRow(index, true) end
	waiting = waiting - #indices
	if waiting == 0 and readDone then Settle(generation) end
end

local Clock = debugprofilestop -- milliseconds, for the frame budget; without it every batch is BATCH rows

-- One frame's rows from nextRow on. True when it ran (or had nothing to do); nil only from an error (Guard).
local function ReadBatch(gen)
	if gen ~= generation or S.state ~= "reading" then return true end
	-- The list's count as it came (S.progress.total): a list that shrinks or empties meanwhile (the AH closed after the
	-- rows read as there) is not a whole scan - nothing is saved (review 0.99.114).
	local total = S.progress.total
	if (C_AuctionHouse.GetNumReplicateItems() or 0) ~= total then ListLost(gen) return true end
	local first = nextRow
	local last = math.min(total - 1, first + BATCH_MAX - 1)
	local started = Clock and Clock()
	for index = first, last do
		-- BATCH rows always; past that only while the frame's budget lasts.
		if index - first >= BATCH and not (started and Clock() - started < READ_MS) then
			last = index - 1
			break
		end
		local done, itemID = ReadRow(index, false)
		if not done then
			local indices = pendingByItem[itemID]
			if not indices then
				indices = {}
				pendingByItem[itemID] = indices
				-- taint: allowed - Blizzard's item-load listener for addons; it keeps only our callback
				if ItemEventListener then ItemEventListener:AddCallback(itemID, Guard(function() S.ItemLoaded(itemID) end)) end
			end
			indices[#indices + 1] = index
			waiting = waiting + 1
		end
	end
	nextRow = math.max(first, last + 1)
	S.progress.read = nextRow
	Changed()
	if nextRow < total then
		C_Timer.After(0.01, function() S.ReadOn(gen) end)
	elseif not readDone then
		readDone = true
		if waiting == 0 then Settle(gen) end
		FinishSoon(gen, 10) -- items that never load do not hold the scan forever
	end
	return true
end
local GuardedBatch = Guard(ReadBatch)
function S.ReadOn(gen)
	if not GuardedBatch(gen) then Failed(gen) end
end

-- Can the rows still be read? The AH closing mid-read (2026-11-14 23:59: closed 9 s into a 27 s read, the 50 s scan
-- thrown away and the server's 15 minutes spent) may or may not take the list with it - not known on Forever; the
-- scan looks (the same count, the next row answers) and notes which it was (scanTrace).
local function Readable()
	local total = S.progress.total
	if total <= 0 or (C_AuctionHouse.GetNumReplicateItems() or 0) ~= total then return false end
	if nextRow >= total then return true end
	local itemID = select(17, C_AuctionHouse.GetReplicateItemInfo(nextRow))
	return itemID ~= nil
end

-- Reading again after a pause (the AH open again with the same list): from the next unread row, or on to the end.
local function Resume(gen)
	S.state = "reading"
	events:UnregisterEvent("AUCTION_HOUSE_SHOW")
	Note(("reading on from row %d"):format(nextRow))
	KeepTrace()
	Changed()
	if not readDone then
		S.ReadOn(gen)
	elseif waiting == 0 then
		Settle(gen)
	else
		FinishSoon(gen, 10)
	end
end

local function NextScanAt()
	local wait = S.Cooldown()
	return wait > 0 and (" The next scan is possible in %d:%02d."):format(math.floor(wait / 60), wait % 60) or ""
end

-- Ask the server for the list once the throttle lets it go (see READY_WAIT above). due: the generation a request is
-- owed to; dueSince: when it became owed. Each send has its own 30 s timer (S.Timeout with that send's number), set
-- before the call: a call that throws must not leave the scan waiting for good with our searches held (sweep
-- 2026-11-15). DROP_WINDOW s after the send, with no drop, our searches go on (background work keeps waiting).
local function Send(gen)
	if gen ~= generation or S.state ~= "waiting" or due ~= gen then return end
	local Ready = C_AuctionHouse.IsThrottledMessageSystemReady
	local ready = not Ready or Ready() == true
	if not ready and GetTime() - dueSince < READY_WAIT then
		if not trace.busyAt then
			trace.busyAt = GetTime()
			Note("throttle busy - waiting")
		end
		if C_EventUtils.IsEventValid("AUCTION_HOUSE_THROTTLED_SYSTEM_READY") then
			events:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end
		if polling ~= gen then
			polling = gen
			C_Timer.After(POLL, Guard(function()
				if polling == gen then polling = nil end
				Send(gen)
			end))
		end
		return
	end
	if trace.busyAt then
		trace.busy = trace.busy + GetTime() - trace.busyAt
		trace.busyAt = nil
	end
	due = nil
	trace.sends = trace.sends + 1
	local now = GetTime()
	sentAt = now
	S.waitStarted = now
	Note(ready and "asked the server" or "asked the server (throttle still busy)")
	local sends = trace.sends
	C_Timer.After(TIMEOUT, Guard(function() S.Timeout(gen, sends) end))
	C_Timer.After(DROP_WINDOW, Guard(function()
		if gen == generation and S.state == "waiting" and sentAt == now then PauseLive("background") end
	end))
	Changed()
	C_AuctionHouse.ReplicateItems()
end
local function SendSoon(gen)
	due, dueSince = gen, GetTime()
	PauseLive("all")
	Send(gen)
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		if S.state == "waiting" then Note("throttle ready") Send(generation) end
		return
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		if S.state ~= "waiting" then return end
		-- The event names no message: it is taken as ours when it follows our send closely (as Live.lua does).
		if sentAt and GetTime() - sentAt <= DROP_WINDOW and trace.drops < DROP_RESENDS then
			trace.drops = trace.drops + 1
			sentAt = nil
			Note("dropped by the client - asking again")
			SendSoon(generation)
		else
			Note("a message was dropped")
		end
		return
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT"
		or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" then
		if S.state == "waiting" then Note(event:gsub("^AUCTION_HOUSE_THROTTLED_MESSAGE_", "throttle "):lower()) end
		return
	end
	if event == "AUCTION_HOUSE_CLOSED" then
		-- Saving: every row was read, so the save goes on to its end (it needs no Auction House).
		if S.state == "saving" or S.state == "suspended" or S.state == "idle" then
			if S.state == "idle" then Stop() end
			return
		end
		-- Reading (0.99.114): the server has answered, so its 15 minutes run whatever happens next (2026-11-14: the
		-- timer given back, two more presses sat at "68%" for a minute each and were refused). The rows still readable:
		-- the scan reads on. Not: it waits (suspended) for the AH to open again with the same list.
		if S.state == "reading" then
			if Readable() then
				Note(("the Auction House closed at row %d: the list stays, reading on"):format(nextRow))
				KeepTrace()
				return
			end
			S.state, suspendedAt = "suspended", GetTime()
			if C_EventUtils.IsEventValid("AUCTION_HOUSE_SHOW") then events:RegisterEvent("AUCTION_HOUSE_SHOW") end
			Note(("the Auction House closed at row %d: the list went with it"):format(nextRow))
			KeepTrace()
			ns.Print(("scan paused at %d / %d auctions: the Auction House closed. Open it again to finish the scan."):format(nextRow, S.progress.total))
			Changed()
			return
		end
		-- Waiting for the list: the request reached the server, and the server counts it (0.99.114, 2026-11-14 23:59 -
		-- 00:02: after a cancelled scan "Scan is ready again" twice, and twice no answer). Until 0.99.113 our timer was
		-- given back here (the user's call, 2026-09-30); now the button waits the server's 15 minutes. /spookie scan
		-- reset still gives it back by hand. Not sent yet (the throttle was busy): nothing reached the server.
		if trace and trace.sends == 0 then ns.Auction.Store().lastReplicate = 0 end
		ns.Print("scan stopped: the Auction House closed before the server sent the list, nothing was saved." .. NextScanAt())
		Note("the Auction House closed")
		KeepTrace()
		Stop()
	elseif event == "AUCTION_HOUSE_SHOW" and S.state == "suspended" then
		-- The same list still with the client: read on. Else it is gone for good: nothing saved, and the server's 15
		-- minutes still run (Scan says when). A list kept past those minutes is too old to be today's prices.
		if Readable() and GetTime() - (suspendedAt or 0) < THROTTLE then
			Note("the Auction House opened: the list is there")
			Resume(generation)
		else
			Note("the Auction House opened: the list is gone")
			KeepTrace()
			ns.Print("the paused scan could not go on: the auction list is gone, nothing was saved." .. NextScanAt())
			Stop()
		end
	elseif event == "REPLICATE_ITEM_LIST_UPDATE" and S.state == "waiting" then
		events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
		UnregisterThrottle()
		due = nil
		local total = C_AuctionHouse.GetNumReplicateItems() or 0
		-- An empty list is not a scan: it would save over the last scan's deals (sweep 2026-11-15).
		if total <= 0 then
			Note("the list came empty")
			KeepTrace()
			ns.Print("scan stopped: the server sent an empty list, nothing was saved." .. NextScanAt())
			Stop()
			return
		end
		S.state = "reading"
		S.progress.read, S.progress.total = 0, total
		Note(("the list came: %d auctions"):format(total))
		KeepTrace()
		PauseLive(nil) -- reading needs no messages: our searches may go on
		-- How long the server took this time, from the scan's first request (a second request does not start the clock
		-- over): the next scan's progress estimate (see S.Progress).
		local took = GetTime() - (S.scanStarted or S.waitStarted or GetTime())
		if took > 1 and took < (RETRIES + 1) * TIMEOUT then ns.Auction.Store().waitSeconds = took end
		waitTook, readStarted = took, GetTime()
		nextRow = 0
		S.ReadOn(generation)
	end
end))

-- The server's silence is sometimes one lost answer: 2026-11-06 a scan sat at ~68% for its 30 s, gave up, and a press
-- at once was answered in 4 s. So a first timeout asks again by itself (RETRIES), the progress starting over; only
-- after that it gives up and says so. RETRIES is set at the top (the list's handler above reads it too).
local retried = 0
-- sends: the send this timer belongs to (Send); a later send (a drop sent again) has its own timer.
function S.Timeout(gen, sends)
	if gen and gen ~= generation then return end
	if S.state ~= "waiting" then return end
	if sends and trace and sends ~= trace.sends then return end
	Note(("no answer in %d s"):format(TIMEOUT))
	if retried < RETRIES and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
		retried = retried + 1
		ns.Print("the server did not send the list yet - asking again.")
		SendSoon(generation)
		Changed()
		return
	end
	-- Unanswered still counts with the server (0.99.114, see AUCTION_HOUSE_CLOSED above): our timer keeps running, so
	-- the button never says Scan while the server would not answer. The counts in brackets are for the bug report: how
	-- often it asked, how often the client dropped it, how long it waited for the throttle (/spookie ahprobe).
	local busy = trace and trace.busy + (trace.busyAt and GetTime() - trace.busyAt or 0) or 0
	ns.Print(("no answer from the server, nothing was scanned.%s [asked %d, dropped %d, throttle wait %.1f s]"):format(
		NextScanAt(), trace and trace.sends or 0, trace and trace.drops or 0, busy))
	KeepTrace()
	Stop()
end

-- The whole scan's progress, 0..1. The server sends nothing while it prepares the list (11 s on Forever, 2026-09-30),
-- so that part is estimated from how long it took last time and counts as the first 70%; reading the rows (about 5 s)
-- is the next 20%, measured; saving the prices afterwards the last 10% (keys saved of the scan's keys), so the line
-- only ever grows. The estimate stops short of 70% if the server is slower this time. The button's "Saving n%" counts
-- the save alone (S.SaveShare).
local WAIT_SHARE, READ_SHARE, WAIT_DEFAULT = 0.7, 0.2, 11
function S.SaveShare()
	local keys = S.progress.keys or 0
	return keys > 0 and math.min(1, (S.progress.saved or 0) / keys) or 1
end
function S.Progress()
	if S.state == "saving" then
		return WAIT_SHARE + READ_SHARE + (1 - WAIT_SHARE - READ_SHARE) * S.SaveShare()
	elseif S.state == "waiting" then
		-- From the scan's first request: a second request (S.Timeout) does not send the line back to 0 (2026-11-07 the
		-- user: "it goes to about 2/3, then starts over"). Up to the expected time the line covers 90% of the wait part,
		-- after that it keeps creeping towards the end of it instead of standing still, so the number always moves.
		local expected = ns.Auction.Store().waitSeconds or WAIT_DEFAULT
		local t = GetTime() - (S.scanStarted or S.waitStarted or GetTime())
		local f = t < expected and 0.9 * t / expected or 0.9 + 0.09 * (1 - math.exp(-(t - expected) / expected))
		return WAIT_SHARE * f
	elseif S.state == "reading" or S.state == "suspended" then
		local total = S.progress.total
		return WAIT_SHARE + READ_SHARE * (total > 0 and S.progress.read / total or 0)
	end
	return 0
end

-- The last finished scan: { rows, wait (s the server took), read (s reading took), at (server time) }, or nil.
function S.Stats()
	local stats = ns.Auction.Store().scanStats
	return type(stats) == "table" and stats or nil
end

-- While the scan waits for the list: the seconds since its first request and the time the server took last time. Past
-- that time the button counts the seconds instead of a share that only creeps (the user 2026-11-15: "...").
function S.Waited()
	if S.state ~= "waiting" then return nil end
	return GetTime() - (S.scanStarted or S.waitStarted or GetTime()), ns.Auction.Store().waitSeconds or WAIT_DEFAULT
end

-- The server is taking clearly longer than last time (the button's tooltip says so; the button keeps its number).
function S.Slow()
	if S.state ~= "waiting" then return false end
	local expected = ns.Auction.Store().waitSeconds or WAIT_DEFAULT
	return GetTime() - (S.scanStarted or S.waitStarted or GetTime()) > expected * 1.5
end

function S.Start()
	if not ns.Auction.AnyOn() then return false, "every Auction House feature is off" end
	-- ReplicateItems needs the AH open; a call without it would spend the 15 minutes for nothing.
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false, "open the Auction House first" end
	if S.state ~= "idle" then return false, "a scan is running" end
	local wait = S.Cooldown()
	if wait > 0 then return false, ("the next scan is possible in %d:%02d"):format(math.floor(wait / 60), wait % 60) end
	if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems) then return false, "this client has no full scan" end
	Stop()
	for _, event in ipairs({ "REPLICATE_ITEM_LIST_UPDATE", "AUCTION_HOUSE_CLOSED" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	-- SYSTEM_READY only while a send waits for it (Send)
	for i = 2, #THROTTLE_EVENTS do
		if C_EventUtils.IsEventValid(THROTTLE_EVENTS[i]) then events:RegisterEvent(THROTTLE_EVENTS[i]) end
	end
	S.state = "waiting"
	S.waitStarted = GetTime()
	S.scanStarted = S.waitStarted -- the first request: progress and the server's time count from here
	retried = 0
	S.progress.read, S.progress.total = 0, 0
	ns.Auction.Store().lastReplicate = GetServerTime()
	house = ns.Auction.HouseKey() -- this house's scan, wherever the player is when it is saved
	trace = { started = GetTime(), sends = 0, drops = 0, busy = 0, lines = {} }
	SendSoon(generation) -- holds our searches until the request has gone out (PauseLive)
	Changed()
	return true
end
