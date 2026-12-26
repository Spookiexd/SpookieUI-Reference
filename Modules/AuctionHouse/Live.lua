-- Live prices: what an item costs on the AH right now, one search at a time and only when the server's throttle is
-- ready (C_AuctionHouse.IsThrottledMessageSystemReady; at most 100 searches a minute). Auctionator's pattern: the
-- item key's info must be loaded before a search, or the server ignores it; commodities answer with
-- COMMODITY_SEARCH_RESULTS_UPDATED, other items with ITEM_SEARCH_RESULTS_UPDATED.
--   ns.AuctionLive.Price(itemID, callback, urgent, maxAge, itemKey, sell)
--     callback(lowestUnit | nil, rows, isCommodity, reason)
--   reason: nil for an answer; "timeout" or "cancelled" when there was none - callers must not read that as "no
--   listings" (review 0.32: a Deals row was marked Sold, or stayed "..." for good).
--   rows: { { unit, quantity, total, bid (items: the raw buyoutAmount, what Blizzard's Buyout button bids), auctionID (items only), link (items, when the server sends it), own, ownUnits
--     (commodities: our units in the row) } } cheapest first
--   urgent: a click waits for this answer - the request moves to the front of the queue.
--   maxAge: an answer at most this many seconds old is given at once, without a search (Sell). Deals never passes
--   it: a purchase needs the auctions as they are now.
--   itemKey: search exactly this version (a bag item's own key, Sell).
--   sell: every version of the item (Deals): a plain search with the bare key whose answers are read under the bare key
--     and under every full key heard within the settle. (It was SendSellSearchQuery, which Forever never answers.)
--     Never shared with a plain or an exact-key search.
-- One search per item: a request for an item already queued or in flight joins it, and one answer serves every
-- caller (0.33.0 in game: eight rows of one bracer made eight searches in a row). Every request ends in exactly one
-- callback: an answer, the TIMEOUT, or "cancelled".
-- Random-suffix items (2026-10-05, /spookie ahprobe in game): the bare key's search answered under 20:0 with no rows
-- for "Gleaming Claymore of the Owl" while it was listed - its auctions are filed under keys that carry the suffix.
-- So an item search that ends with no rows is not "none listed" yet: the request goes back to the front of the queue
-- for a browse by the item's name (SendBrowseQuery; each result names an itemKey), then searches each key the browse
-- gave for this item ID, one at a time, and answers with the rows of all of them (callers tell the versions apart by
-- the rows' links). Only a browse that answered in full with no key for the item is "none listed" (an empty answer);
-- no browse answer, no name, a key that never answered, or keys left out answer with a reason (never "none listed").
-- info (5th callback argument) says what was tried: { searched, answered, browse, keys, partial, dear, dearMin }.
-- opts (7th argument, Deals' quick check, 2026-10-06 "the Deals page lags, a row takes ~20 s"):
--   browseFirst: the item is a random-suffix version (its name carries the suffix): its auctions are never under the
--     key the plain search answers with, so that search and its EMPTY_WAIT are skipped - the browse goes first.
--   cheapest: the cheapest auction of any version (Sell's gear, 2026-11-06): the browse alone answers, with one row
--     at the lowest minPrice of the item's keys (BrowseDone).
--   maxUnit: the most one auction may cost to be worth anything to the caller. The browse names each key's minPrice
--     (BrowseResultInfo, AuctionHouseDocumentation.lua); a key whose cheapest auction costs more is not searched
--     (info.dear counts them, info.dearMin the cheapest of their prices). Only for items sold one per auction.
--   owned (with an exact itemKey: the Auctions tab's Check undercuts, 0.99.111): the key is one of our own auctions,
--     so its answer always holds our listing. The rows are read under our key; an answer under another key of the item
--     counts only when its rows hold one of this key's own auctions (opts.ownedIDs: auctionID -> true), else it is
--     ignored (a late answer of another version we sell). Empty is never "none listed" and never a
--     browse: no rows when the key answered in full is a reason (Retry), as is the timeout. Its own request (never
--     shared with Sell's exact searches).
--   background (0.99.114, the user 2026-11-15: "..."): work nobody clicked
--     for (Deals' quick check). Every search goes through this one queue, by priority: 1 a click (urgent), 2 a page's
--     own work (Check undercuts), 3 background. Background goes only when nothing else waits, never while a scan waits
--     for its list (L.PauseBackground), never within QUIET s of a search or browse answer that was not ours (the
--     player's own Blizzard searches), never past a busy throttle, and at most BG_PER_MIN messages a minute (the
--     server allows about 100: the rest stay the player's). A click on a background request lifts it to 1.
--   noBrowse (true, or a function asked when it matters): no browse by name after a search without rows - it would
--     put its answer in Blizzard's own Buy list. The answer is then a reason. A caller without it who joins lifts it.
--   who: the caller's name for the search log (L.Log, /spookie ahprobe): "deals", "sell", "prices", "auctions".
-- Another kind of message (0.99.488, L.Raw): the Trader's one search for every watched item (SearchForItemKeys) and its
-- reading of your own auctions (QueryOwnedAuctions) go through this queue too, one message each, answered by the event
-- the caller names - so they wait for the throttle like a search, and never push a press out of the client's one
-- waiting place.
-- The search log (0.99.114): every request's queue wait, throttle wait, the server's answer time and the result, the
-- last LOG_KEEP in the store (liveTrace), so a report says what is the server and what is us.
local _, ns = ...

local L = {}
ns.AuctionLive = L

local Guard = ns.Guard("auction")
-- ITEM_TIMEOUT: a search known to be for single items (Deals, gear in Sell). Plain item searches
-- answered fast in game (2026-10-01, ahprobe 2315) and a press waits for this one: 3 s, not the 5 s of the rest.
local TIMEOUT, ITEM_TIMEOUT, KEY_TRIES = 5, 3, 10
-- A search without an exact key may answer once per version of the item, each answer under that version's full key
-- (Forever files item results under the full key, rulebook 2026-10-01). After the first such answer the request
-- keeps listening for SETTLE s and then answers with the rows of every key it heard (bounded by TIMEOUT).
local SETTLE = 0.3
-- An answer with no rows yet waits up to EMPTY_WAIT s after the first answer for another key's (then it is empty).
local EMPTY_WAIT = 1.5
-- AUCTION_HOUSE_THROTTLED_SYSTEM_READY is the signal to go on, but a queue that waits only for it stalls for good if
-- it never comes (0.33.0: rows stuck at "..."). The throttle is also polled every THROTTLE_POLL s; after
-- THROTTLE_WAIT s the search is sent anyway, and TIMEOUT answers it if the server ignored it - except while a
-- purchase is in flight (L.Hold): a forced search then could draw an AUCTION_HOUSE_SHOW_ERROR that Deals.lua would
-- read as its bid refused (review 0.33.1).
local THROTTLE_POLL, THROTTLE_WAIT = 0.5, 10
-- MAX_KEYS: the most item keys one request searches after a browse (each is one throttled message); more keys than
-- that answer as partial.
local MAX_KEYS = 12

-- A search the client dropped (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED within DROP_WINDOW s of the send, no answer
-- yet) is sent again once the throttle opens, at most DROP_RETRIES times - Auctionator's throttle frame replays its
-- last call on that event. Before (0.83.0), a dropped search sat out its whole TIMEOUT and then read Retry.
local DROP_WINDOW, DROP_RETRIES = 1.5, 2

-- Background searches (see the head): QUIET s after a search answer that was not ours, BG_PER_MIN messages a minute.
local QUIET, BG_PER_MIN = 3, 60
-- The search log: the last LOG_KEEP requests. CACHE_AGE: an answer older than this is let go (only Sell reads the
-- cache, with a 120 s limit).
local LOG_KEEP, CACHE_AGE = 120, 120

local queue, current = {}, nil
local throttledSince, held
local paused -- a purchase waits for the server (L.Pause, below)
local bgPaused -- a scan waits for its list (L.PauseBackground, below)
local foreignAt = 0 -- the last search answer that was not ours (the player's own search)
local ownAt -- when our last request was answered (the same frame's answer events are ours: GetTime is per frame)
local bgSent = {} -- the times of the background messages sent in the last minute
local events = CreateFrame("Frame")

-- Has the server sent every row of this key's search? Blizzard's item list (Blizzard_AuctionHouseItemList.lua,
-- RefreshScrollFrame) reads an answer with no rows and HasFullItemSearchResults false as still loading (its spinner)
-- and reads again on ITEM_SEARCH_RESULTS_ADDED (Blizzard_AuctionHouseItemBuyFrame.lua OnEvent). 0.83.0 took such an
-- answer as "no rows under this key": every random-suffix Deals row ended at Retry after ~10 s while Blizzard's Browse
-- listed the auctions (2026-10-09 in game). No such function, or an error: full (the old reading).
local function Full(key)
	local has = C_AuctionHouse.HasFullItemSearchResults
	if type(has) ~= "function" or type(key) ~= "table" then return true end
	local ok, full = pcall(has, key)
	return not ok or full ~= false
end

local function Answer(request, ...)
	for _, callback in ipairs(request.callbacks) do Guard(callback)(...) end
end

-- The last answer per request id, for callers that accept a recent one (L.Price's maxAge): reopening the Sell popup
-- must not search the same items again (0.33.2 in game).
local cache = {}

-- info (5th callback argument, for /spookie ahprobe): { searched = "level:suffix" of the key sent first, answered = the
-- keys the first search's answers named, in order, browse = what the browse by name gave ("3 keys, 5 listed", "none",
-- "no answer", ...; nil when none was needed), keys = each key searched after it with its rows ("20:12720=2"),
-- partial = true when a key never answered or keys were left out }.
local function KeyText(key) return ("%s:%s"):format(tostring(key and key.itemLevel or 0), tostring(key and key.itemSuffix or 0)) end

local function Unlisten()
	for _, event in ipairs({ "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
		"AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "OWNED_AUCTIONS_UPDATED" }) do
		events:UnregisterEvent(event)
	end
end

-- The search log: one line per request (L.Log; the store's liveTrace, newest last): the time, who asked, the item, the
-- priority, then q (s it waited in the queue behind others), thr (s it waited for the client's throttle), srv (s from
-- its first message to its answer, its stages included), the messages it took, and how it ended. rtt: every answer's
-- time after its message (count, sum, most), the server's own speed.
local function Store() return ns.Auction and ns.Auction.Store and ns.Auction.Store() end
local function Log(request, reason)
	local store = Store()
	if not (store and request.queuedAt) then return end
	local now = GetTime()
	local first = request.firstSent
	local line = ("%s %s %d p%d q%.1f thr%.1f srv%s n%d %s"):format(date("%H:%M:%S"), request.who or "?", request.itemID or 0,
		request.prio or 2, (first or now) - request.queuedAt - (request.thr or 0), request.thr or 0,
		first and ("%.2f"):format(now - first) or "-", request.messages or 0, reason or "ok")
	if type(store.liveTrace) ~= "table" then store.liveTrace = {} end
	local trace = store.liveTrace
	trace[#trace + 1] = line
	while #trace > LOG_KEEP do table.remove(trace, 1) end
end
local function Rtt(request)
	if not request.sentAt then return end
	local store = Store()
	if not store then return end
	local rtt = type(store.liveRtt) == "table" and store.liveRtt or { n = 0, sum = 0, most = 0 }
	store.liveRtt = rtt
	local took = GetTime() - request.sentAt
	rtt.n, rtt.sum, rtt.most = rtt.n + 1, rtt.sum + took, math.max(rtt.most, took)
end
L.LogLines = function() local store = Store() return store and store.liveTrace or {} end
-- The first answer to each message counts once (a key's rows may come in several events).
local function Answered(request)
	ownAt = GetTime() -- this frame's answer events are ours (a next stage may be out before the watch hears them)
	if request.sentAt and request.rttFor ~= request.sentAt then
		request.rttFor = request.sentAt
		Rtt(request)
	end
end

local lastPrune = 0
local function Finish(unit, rows, isCommodity, reason)
	local request = current
	current = nil
	Unlisten()
	local now = GetTime()
	ownAt = now
	if request and not reason and not request.dear then
		cache[request.id] = { at = now, unit = unit, rows = rows or {}, isCommodity = isCommodity }
	end
	-- Answers nobody can use any more go (sweep 2026-11-15: the cache kept every answer of the session).
	if now - lastPrune > 30 then
		lastPrune = now
		for id, hit in pairs(cache) do if now - hit.at > CACHE_AGE then cache[id] = nil end end
	end
	if request then Log(request, reason) end
	if request then
		-- full: every key read answered with all its rows (HasFullItemSearchResults); false when a key held more than
		-- the first page (Deals then searches once more for the rest when its found auctions run out).
		Answer(request, unit, rows or {}, isCommodity, reason, { searched = KeyText(request.key), answered = request.answered or {},
			browse = request.browse, keys = request.tried or {}, partial = request.partial, dear = request.dear, dearMin = request.dearMin,
			full = not request.notFull })
	end
	L.Next()
end

-- The request waits at the front of the queue for its next message (the browse, the next key): one message at a
-- time, each when the throttle allows (L.Next).
-- A request L.Clear let go of (the page that asked closed, Sell is posting) sends nothing more: it answers
-- "cancelled" instead of its next stage (review 2026-10-05: a browse and 12 key searches kept going during a post).
-- Where a request goes in the queue: after every request of its priority or a higher one, first come first served
-- (front: before the first of its own priority - a request's next stage goes before its peers, never before a more
-- urgent request). Review 0.99.114: a click's request at the very front let the Auctions check, which chains one
-- search after another, pass a click that was already waiting.
local function Place(request, front)
	local prio = request.prio or 2
	for i, other in ipairs(queue) do
		local p = other.prio or 2
		if p > prio or (front and p == prio) then table.insert(queue, i, request) return end
	end
	queue[#queue + 1] = request
end

local function Requeue(request)
	if request.cleared then
		Finish(nil, nil, nil, "cancelled")
		return
	end
	current = nil
	Unlisten()
	Place(request, true)
	L.Next()
end

-- Every waiting request is answered "cancelled", so no caller waits for good.
local function Drop()
	local dropped = queue
	queue = {}
	throttledSince = nil
	for _, request in ipairs(dropped) do Answer(request, nil, {}, nil, "cancelled") end
end

-- The cheapest price that is not ours; nil when every row is ours (our own listing is not the market).
local function Lowest(rows)
	for _, row in ipairs(rows) do
		if not row.own then return row.unit end
	end
	return nil
end
L.Lowest = Lowest

local function ReadCommodities(itemID)
	local rows = {}
	for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0 do
		local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
		if info and info.unitPrice then
			local quantity = info.quantity or 1
			local ownUnits = info.containsOwnerItem and math.min(quantity, info.numOwnerItems or 0) or 0
			rows[#rows + 1] = { unit = info.unitPrice, quantity = quantity, total = info.unitPrice * quantity, own = info.containsOwnerItem and info.numOwnerItems == info.quantity, ownUnits = ownUnits }
		end
	end
	return rows
end

-- The rows filed under one key, added to `into`; an auction already there (seen: auctionID -> true) is skipped.
-- Second result: how many buyable rows the key holds, those already in `into` included (a key's own answer must not
-- read as empty because a late page of another key brought the same auctions first).
local function ReadItemsInto(itemKey, into, seen)
	local held = 0
	for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0 do
		local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
		if info and info.buyoutAmount and info.buyoutAmount > 0 then held = held + 1 end
		if info and info.buyoutAmount and info.buyoutAmount > 0 and not (info.auctionID and seen[info.auctionID]) then
			if info.auctionID then seen[info.auctionID] = true end
			-- buyoutAmount is the price of ONE item, not of the stack: Blizzard's sell frame puts it straight into its
			-- per-item price box and its total is quantity * that price (Blizzard_AuctionHouseItemSellFrame.lua:325, 440).
			-- Divided by the stack it read far too low (2026-10-04: Shredder Operating Manual - Page 9 "lowest 8c"
			-- while the cheapest was 5s).
			local quantity = info.quantity or 1
			into[#into + 1] = { unit = info.buyoutAmount, quantity = quantity, total = info.buyoutAmount * quantity, bid = info.buyoutAmount, auctionID = info.auctionID, link = info.itemLink, own = info.containsOwnerItem,
				owner = type(info.owners) == "table" and ns.Plain(info.owners[1], "string") or nil }
		end
	end
	return into, held
end

local function Sorted(rows)
	table.sort(rows, function(a, b) return a.unit < b.unit end)
	return rows
end

local function ReadItems(itemKey)
	return Sorted(ReadItemsInto(itemKey, {}, {}))
end

-- A key with no item level and no suffix: the one the search was made with (MakeItemKey(itemID)).
local function IsBare(itemKey)
	return (tonumber(itemKey.itemLevel) or 0) == 0 and (tonumber(itemKey.itemSuffix) or 0) == 0
end

local function SameKey(a, b)
	return a.itemID == b.itemID and (tonumber(a.itemLevel) or 0) == (tonumber(b.itemLevel) or 0)
		and (tonumber(a.itemSuffix) or 0) == (tonumber(b.itemSuffix) or 0)
		and (tonumber(a.battlePetSpeciesID) or 0) == (tonumber(b.battlePetSpeciesID) or 0)
end

-- The first search found rows: they are the answer. None: the item's keys are looked up by name first (a random-
-- suffix version is filed under its own key, 2026-10-05), never "none listed" from the first search alone.
local function ItemDone(request, rows)
	if #rows > 0 then
		Finish(Lowest(rows), rows, false)
		return
	end
	-- (0.99.514, report 20261213-205159: "..." - liveTrace 20:51:55, the Trader's round in
	-- the background: the Ace of Elementals' own search gave no rows, so it was browsed by name, and Blizzard's Buy page
	-- shows whatever browse was answered last. noBrowse: the caller's search never takes the player's list.)
	local quiet = request.noBrowse
	if type(quiet) == "function" then quiet = quiet() end
	if quiet then
		Finish(nil, nil, nil, "no rows, and a search behind the player's own list never browses")
		return
	end
	request.stage, request.heard, request.emptyWait, request.notFull, request.timedOut, request.loading = "browse", nil, nil, nil, nil, nil
	Requeue(request)
end

-- After the browse's keys: the rows of every key searched. None: "none listed" only if every key answered and the
-- browse did not count any auction; else a reason (the row reads Retry, never Sold).
local function KeysDone(request)
	local rows = Sorted(request.merged or {})
	-- Sell's cheapest version (BrowseDone): the lowest of anyone else's rows under our versions, or the other
	-- versions' cheapest. A key that never answered leaves the other versions' price (a reason when there is none).
	if request.cheapest then
		local unit, clean = Lowest(rows), request.clean
		if clean and (not unit or clean < unit) then unit = clean end
		if not unit and request.partial then Finish(nil, nil, nil, "not every key answered") return end
		Finish(unit, unit and { { unit = unit, quantity = 1, total = unit } } or {}, false)
		return
	end
	if #rows == 0 and (request.partial or (request.listed or 0) > 0) then
		Finish(nil, nil, nil, request.partial and "not every key answered" or "the browse listed auctions no key search returned")
		return
	end
	Finish(Lowest(rows), rows, false)
end

local function NextKey(request)
	request.keyIndex = request.keyIndex + 1
	if request.keys[request.keyIndex] then Requeue(request) else KeysDone(request) end
end

-- The browse by name answered: this item's keys (each once), then a search per key.
local function BrowseDone(request, failed)
	if failed then
		request.browse = "failed"
		Finish(nil, nil, nil, "the browse failed")
		return
	end
	local results = C_AuctionHouse.GetBrowseResults() or {}
	-- The browse event names no query: an answer is ours only if every result's name holds the name we searched. A
	-- late answer to an earlier request's browse, or the player's own Browse search, is not (review 2026-10-05: it
	-- would read "none listed"); the timeout then answers with a reason.
	-- A result whose item info has not loaded yet (no name) proves nothing either way: it no longer throws the answer
	-- away (0.83.0: one uncached other item in the answer made the browse run into its TIMEOUT - 5 s, then Retry).
	local want = (request.browseName or ""):lower()
	for _, result in ipairs(results) do
		local info = result and result.itemKey and C_AuctionHouse.GetItemKeyInfo(result.itemKey)
		local name = info and info.itemName
		if result.itemKey and result.itemKey.itemID ~= request.itemID and type(name) == "string" and not name:lower():find(want, 1, true) then return end
	end
	local keys, seen, listed, total = {}, {}, 0, 0
	request.counted = {}
	for _, result in ipairs(results) do
		local key = result and result.itemKey
		if type(key) == "table" and key.itemID == request.itemID then
			local id = KeyText(key) .. ":" .. tostring(key.battlePetSpeciesID or 0)
			if not seen[id] then
				seen[id] = true
				total = total + 1
				local minPrice = tonumber(result.minPrice)
				if request.maxUnit and minPrice and minPrice > request.maxUnit then
					-- Its cheapest auction is already too dear for the caller: not searched (a key search per version is
					-- what made a Deals row take ~20 s).
					request.dear = (request.dear or 0) + 1
					request.dearMin = math.min(request.dearMin or minPrice, minPrice)
				elseif #keys < MAX_KEYS then
					listed = listed + (tonumber(result.totalQuantity) or 0)
					keys[#keys + 1] = key
					request.counted[#keys] = tonumber(result.totalQuantity) or 0
				end
			end
		end
	end
	if total == 0 then
		if C_AuctionHouse.HasFullBrowseResults() then
			request.browse = "none"
			Finish(nil, {}, false) -- a browse that could see the item's auctions found none: none listed
		else
			request.browse = "none in the first page"
			Finish(nil, nil, nil, "the browse did not reach the item")
		end
		return
	end
	-- The cheapest version only (Sell's gear, opts.cheapest): the browse names each version's cheapest auction, so one
	-- message answers. A version holding one of our own auctions may have ours as its cheapest: when it is cheaper than
	-- every other version, its key is searched (cheapest first, KeysDone) for the rows of anyone else.
	if request.cheapest then
		local clean, owned = nil, {}
		for _, result in ipairs(results) do
			local key, minPrice = result and result.itemKey, tonumber(result and result.minPrice)
			if type(key) == "table" and key.itemID == request.itemID and minPrice and minPrice > 0 then
				if result.containsOwnerItem then owned[#owned + 1] = { key = key, min = minPrice }
				elseif not clean or minPrice < clean then clean = minPrice end
			end
		end
		table.sort(owned, function(a, b) return a.min < b.min end)
		local keys = {}
		for _, o in ipairs(owned) do
			if (not clean or o.min < clean) and #keys < MAX_KEYS then keys[#keys + 1] = o.key end
		end
		request.browse = ("%d key%s, cheapest %s, %d of ours to search"):format(total, total == 1 and "" or "s", tostring(clean), #keys)
		request.clean = clean
		if #keys == 0 then
			Finish(clean, clean and { { unit = clean, quantity = 1, total = clean } } or {}, false)
			return
		end
		request.keys, request.keyIndex, request.listed = keys, 1, 0
		request.merged, request.seenAuctions, request.tried, request.done, request.counted = {}, {}, {}, {}, {}
		request.stage = "keys"
		Requeue(request)
		return
	end
	request.browse = ("%d key%s, %d listed%s"):format(total, total == 1 and "" or "s", listed,
		request.dear and (", %d too dear"):format(request.dear) or "")
	if #keys == 0 then
		-- Every key too dear: nothing to buy, known from the browse alone.
		Finish(nil, {}, false)
		return
	end
	if total - (request.dear or 0) > #keys then request.partial = true end
	request.listed, request.keys, request.keyIndex = listed, keys, 1
	request.merged, request.seenAuctions, request.tried, request.done = {}, {}, {}, {}
	request.stage = "keys"
	Requeue(request)
end

-- A settling request answers with the rows of every key it heard (each auction once), its own key included. With
-- no rows yet it keeps listening up to EMPTY_WAIT s (final): an empty first answer is not "none listed" while another
-- key's answer may still come (2026-10-04 in game: Deals rows read Sold right after a scan).
local function Collect(request, final)
	local rows, seen = {}, {}
	ReadItemsInto(request.key, rows, seen)
	for _, key in pairs(request.heard) do ReadItemsInto(key, rows, seen) end
	if #rows == 0 and not final then
		if not request.emptyWait then
			request.emptyWait = true
			local sent = request.sent
			C_Timer.After(EMPTY_WAIT - SETTLE, Guard(function() if current == request and request.sent == sent then Collect(request, true) end end))
		end
		return
	end
	local loading = false
	for _, key in pairs(request.heard) do
		if not Full(key) then request.notFull, loading = true, true end
	end
	-- None yet but a key is still loading (not full): its rows come with ADDED (Heard reads them at once); only the
	-- request's own timeout ends the wait.
	if #rows == 0 and loading and not request.timedOut then return end
	ItemDone(request, Sorted(rows))
end

local function Heard(request, itemKey)
	local id = ("%s:%s"):format(tostring(itemKey.itemLevel or 0), tostring(itemKey.itemSuffix or 0))
	request.heard = request.heard or {}
	local new = not request.heard[id]
	request.heard[id] = { itemID = itemKey.itemID, itemLevel = itemKey.itemLevel, itemSuffix = itemKey.itemSuffix, battlePetSpeciesID = itemKey.battlePetSpeciesID }
	-- Every new key settles again: a later version's answer is read too.
	if new then
		local sent = request.sent
		C_Timer.After(SETTLE, Guard(function() if current == request and request.sent == sent then Collect(request) end end))
	elseif request.emptyWait then
		-- More rows for a key already heard (ITEM_SEARCH_RESULTS_ADDED) while the empty wait runs: read them now, not
		-- when EMPTY_WAIT ends.
		Collect(request)
	end
end

-- The AH closed: the search that is out will never be answered. Its callers hear "cancelled" (nothing failed) rather
-- than the timeout's "failed" (the session simulator: Deals rows read Retry after a close and reopen). One frame
-- later, when Blizzard has hidden the window: callbacks that ask again then find it closed (L.Next drops them).
local function Closed()
	if AuctionHouseFrame and AuctionHouseFrame:IsShown() then return end
	Drop()
	if current then Finish(nil, nil, nil, "cancelled") end
	if not current and #queue == 0 then events:UnregisterEvent("AUCTION_HOUSE_CLOSED") end
	L.Next() -- an empty queue lets the background watch go
end

-- An answer while the request searches the browse's keys one by one: the rows under the key searched (and under the
-- key the answer names). An answer under another key with no rows is a late one of an earlier search: not this key's.
-- An answer with no rows yet that is not full (HasFullItemSearchResults false) is still loading: the rows follow with
-- ITEM_SEARCH_RESULTS_ADDED (or another UPDATED), and only that answers the key. A late page of a key already done
-- (request.done) adds its rows but never answers the key searched now.
local function KeyAnswer(request, answerKey)
	local key = request.keys[request.keyIndex]
	local same = SameKey(answerKey, key)
	local _, got = ReadItemsInto(key, request.merged, request.seenAuctions)
	if not same then
		local _, more = ReadItemsInto(answerKey, request.merged, request.seenAuctions)
		if request.done[KeyText(answerKey)] then
			if got == 0 then return end
		else
			got = got + more
		end
	end
	if got == 0 and not same then return end
	if got == 0 and not Full(answerKey) then return end
	if not Full(answerKey) then request.notFull = true end
	request.done[KeyText(key)] = true
	-- A key the browse counted auctions under that searched empty: its version is not known to be gone (Retry).
	if got == 0 and (request.counted[request.keyIndex] or 0) > 0 then request.partial = true end
	request.tried[#request.tried + 1] = ("%s=%d"):format(KeyText(key), got)
	NextKey(request)
end

-- An owned key's answer (opts.owned): the rows under our key; none there, the rows under the key the answer names when
-- they hold our listing. No rows and the answer is our key's, in full: a reason (our listing should be there). Still
-- loading, or another key's answer without ours: the next answer or the timeout decides.
local function OwnedAnswer(request, answerKey)
	if SameKey(answerKey, request.key) then
		local rows = ReadItems(request.key)
		if #rows > 0 then
			request.notFull = not Full(request.key) or nil
			Finish(Lowest(rows), rows, false)
		elseif Full(answerKey) then
			Finish(nil, nil, nil, "our own listing was not in the answer")
		end
		return
	end
	-- Another key's answer counts only when its rows hold one of THIS key's own auctions (opts.ownedIDs): two
	-- versions we sell of one item are searched one after the other, and a late ADDED of the one before must never
	-- answer this one (review 0.99.111).
	local ids = request.ownedIDs
	if not ids then return end
	local other = ReadItems(answerKey)
	for _, row in ipairs(other) do
		if row.own and row.auctionID and ids[row.auctionID] then
			request.notFull = not Full(answerKey) or nil
			Finish(Lowest(other), other, false)
			return
		end
	end
end

events:SetScript("OnEvent", Guard(function(_, event, arg)
	if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		events:UnregisterEvent(event)
		L.Next()
		return
	end
	if event == "AUCTION_HOUSE_CLOSED" then
		C_Timer.After(0, Guard(Closed))
		return
	end
	if not current then return end
	if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		-- The event names no message: it is taken as ours when it follows our send closely and nothing has answered it.
		-- Never while a purchase is out (L.Pause: the drop is more likely the purchase's, Deals.lua handles that).
		local request = current
		if not paused and request.sentAt and GetTime() - request.sentAt <= DROP_WINDOW and request.heardSent ~= request.sent
			and (request.drops or 0) < DROP_RETRIES then
			request.drops, request.sentAt = (request.drops or 0) + 1, nil
			L.dropped = (L.dropped or 0) + 1
			Requeue(request) -- the same stage again, when the throttle opens
		end
		return
	end
	-- A raw message (L.Raw): the event its caller named answers it; nothing else is read for it.
	if current.raw then
		if event == current.rawEvent then
			current.heardSent = current.sent
			Answered(current)
			Finish(nil, {}, nil)
		end
		return
	end
	if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_FAILURE" then
		if current.stage == "browse" then
			current.heardSent = current.sent
			Answered(current)
			BrowseDone(current, event == "AUCTION_HOUSE_BROWSE_FAILURE")
		end
		return
	end
	-- Only the first page of results is read: sorted by price, the cheap auctions a deal needs come first
	-- (RequestMoreItemSearchResults exists, Blizzard_AuctionHouseItemBuyFrame.lua:105, but is not needed for that).
	if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and arg == current.itemID then
		if current.stage then return end -- the browse's keys are item keys: a commodity answer is someone else's
		Answered(current)
		local rows = ReadCommodities(current.itemID)
		Finish(Lowest(rows), rows, true)
	-- Matched on the itemID alone, as Blizzard's own frames do. 0.33.1 also required item level and suffix 0 in the
	-- answer's key; Forever's answers did not pass that, so every item search ran into its TIMEOUT (0.33.2 in game:
	-- four gear items took 20 s).
	-- ITEM_SEARCH_RESULTS_ADDED (more rows for a key: the rows of an answer that came still loading) is read like an
	-- UPDATED; 0.83.0 never listened to it.
	elseif (event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED") and type(arg) == "table" and arg.itemID == current.itemID then
		local request = current
		if request.stage ~= "browse" then request.heardSent = request.sent Answered(request) end
		if request.stage == "keys" then
			KeyAnswer(request, arg)
			return
		end
		if request.stage then return end -- the browse is out: a late item answer is not its answer
		request.answered = request.answered or {}
		if event == "ITEM_SEARCH_RESULTS_UPDATED" then request.answered[#request.answered + 1] = KeyText(arg) end
		-- An exact-key search (Sell): the rows under the key the answer names - Forever files them under the item's
		-- full key (2026-10-01, /spookie sellwhy: a cape searched by its bare item ID read no rows, Browse showed two).
		-- No rows yet and not full: still loading, the rows follow (ADDED).
		if request.owned then
			OwnedAnswer(request, arg)
			return
		end
		if request.exact then
			local rows = ReadItems(arg)
			if #rows == 0 and not Full(arg) then request.loading = arg return end -- the timeout reads it as it is then
			request.notFull = not Full(arg) or nil
			ItemDone(request, rows)
			return
		end
		-- A sell search: Blizzard's sell list reads the bare key it searched with; when that holds rows, they are every
		-- version at once.
		-- No rows there: the versions may still be on their way under their full keys - wait for them with the
		-- settle (review 0.34: an empty bare answer first would have read as "none listed").
		if request.sell and not request.heard then
			local rows = ReadItems(request.key)
			if #rows > 0 then
				request.notFull = not Full(request.key) or nil
				Finish(Lowest(rows), rows, false)
				return
			end
			Heard(request, arg)
			return
		end
		-- An answer under the bare key holds everything there is; one under a full key may be one version of several:
		-- listen a moment longer for the others (Heard, Collect).
		-- No rows yet and not full: still loading - heard like a full key's answer, so its rows (ADDED) are read when they come.
		if IsBare(arg) and not request.heard and Full(arg) then
			ItemDone(request, ReadItems(arg))
		elseif IsBare(arg) and not request.heard and #ReadItems(arg) > 0 then
			request.notFull = true
			ItemDone(request, ReadItems(arg))
		else
			Heard(request, arg)
		end
	end
end))

local function Register(event)
	if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
end
-- AUCTION_HOUSE_CLOSED is listened to from the first request (L.Price) until a close leaves none (Closed; plan
-- 2026-10-12 Task 28: nothing with every AH feature off).

local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

-- The name the browse searches with: the item's own (base) name, so every version of it is in the answer.
local function BrowseName(itemID)
	local name = C_Item.GetItemInfo(itemID)
	if type(name) ~= "string" or name == "" then
		local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
		name = info and info.itemName
	end
	return type(name) == "string" and name ~= "" and name or nil
end

-- A message of this request goes out now: its time (the drop window, the answer's time), the log's counts, and a
-- background one in the minute's count.
local function Sent(request)
	local now = GetTime()
	request.sentAt = now
	request.firstSent = request.firstSent or now
	request.messages = (request.messages or 0) + 1
	L.sends = (L.sends or 0) + 1
	if request.prio == 3 then bgSent[#bgSent + 1] = now end
end

-- The browse: AUCTION_HOUSE_BROWSE_RESULTS_UPDATED answers it (Blizzard_AuctionHouseBrowseResultsFrame.lua:74); the
-- query's shape is Blizzard's own (Blizzard_AuctionHouseFrame.lua:815-823). No answer within TIMEOUT: a reason.
local function SendBrowse(request, tries)
	local name = BrowseName(request.itemID)
	if not name and tries < KEY_TRIES then
		-- The stage it waits for: a drop sent again meanwhile (Requeue) has its own wait (sweep 2026-11-15: two chains).
		local sent = request.sent
		C_Timer.After(0.2, Guard(function() if current == request and request.sent == sent then SendBrowse(request, tries + 1) end end))
		return
	end
	if not name then
		request.browse = "no item name"
		Finish(nil, nil, nil, "the item's name never loaded")
		return
	end
	request.browseName = name
	Register("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	Register("AUCTION_HOUSE_BROWSE_FAILURE")
	local sent = request.sent
	C_Timer.After(TIMEOUT, Guard(function()
		if current ~= request or request.sent ~= sent then return end
		request.browse = "no answer"
		Finish(nil, nil, nil, "timeout")
	end))
	Register("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	Sent(request)
	C_AuctionHouse.SendBrowseQuery({ searchString = name, sorts = SORTS, filters = {}, itemClassFilters = {} })
end

local function Send(request, tries)
	if current ~= request then return end
	-- A new stage first counts as sent, so the last stage's timers (they compare request.sent) never act on this one
	-- while it waits out a pause (review 0.66.1).
	if tries == 0 then request.sent = (request.sent or 0) + 1 end
	-- Paused while a purchase waits for the server (L.Pause): this stage goes out when it ends - one waiting loop per
	-- stage, and none for a request the page cleared.
	if paused then
		if request.cleared then Finish(nil, nil, nil, "cancelled") return end
		local sent = request.sent
		C_Timer.After(0.2, Guard(function()
			if request.sent == sent then Send(request, tries == 0 and -1 or tries) end
		end))
		return
	end
	if tries < 0 then tries = 0 end
	if request.raw then
		Register(request.rawEvent)
		Register("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
		local sent = request.sent
		C_Timer.After(TIMEOUT, Guard(function()
			if current ~= request or request.sent ~= sent then return end
			Finish(nil, nil, nil, "timeout")
		end))
		Sent(request)
		request.raw()
		return
	end
	if request.stage == "browse" then
		SendBrowse(request, tries)
		return
	end
	local key = request.stage == "keys" and request.keys[request.keyIndex] or request.key
	-- The key's item info first (GetItemKeyInfo loads it); a search without it is dropped by the server.
	if not C_AuctionHouse.GetItemKeyInfo(key) and tries < KEY_TRIES then
		local sent = request.sent
		C_Timer.After(0.2, Guard(function() if request.sent == sent then Send(request, tries + 1) end end))
		return
	end
	Register("COMMODITY_SEARCH_RESULTS_UPDATED")
	Register("ITEM_SEARCH_RESULTS_UPDATED")
	Register("ITEM_SEARCH_RESULTS_ADDED")
	Register("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	-- The timeout first: an error in the call below must not leave the request (and the queue) waiting for good. A
	-- request that heard answers and is still settling answers with those; a key of the browse's that never answers
	-- is noted and the next key searched.
	local sent = request.sent
	C_Timer.After((request.sell or request.exact or request.stage) and ITEM_TIMEOUT or TIMEOUT, Guard(function()
		if current ~= request or request.sent ~= sent then return end
		if request.stage == "keys" then
			request.partial = true
			request.tried[#request.tried + 1] = KeyText(key) .. "=no answer"
			NextKey(request)
		elseif request.owned then Finish(nil, nil, nil, "timeout")
		elseif request.heard then request.timedOut = true Collect(request, true)
		elseif request.loading then ItemDone(request, ReadItems(request.loading)) else Finish(nil, nil, nil, "timeout") end
	end))
	-- Always a plain search: Forever never answers SendSellSearchQuery (2026-10-01, /spookie ahprobe 2315: the plain
	-- search answered under itemLevel 20 / suffix 0 with its rows readable, the sell search answered nothing; every
	-- Deals press on gear sat at "..." until the timeout). A "sell" request keeps its every-version reading.
	Sent(request)
	C_AuctionHouse.SendSearchQuery(key, SORTS, true)
	-- The item the server's item search results hold now (Deals' press log notes it at each bid: Blizzard's own
	-- Buyout bids on a row of the results on screen, Blizzard_AuctionHouseFrame.lua:11).
	L.lastSearched = request.itemID
end

-- The item of the last item search sent (nil before any).
function L.LastSearched() return L.lastSearched end

local Poll = ns.Debounce(THROTTLE_POLL, Guard(function() L.Next() end))

-- Background waits (see the head): the seconds until the queue's background request may go, 0 when it may now.
-- watch: the search answers that are not ours (the player's own searches), heard only while background work waits.
local watch = CreateFrame("Frame")
local WATCHED = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_UPDATED" }
watch:SetScript("OnEvent", Guard(function(_, event, arg)
	-- In the frame one of ours was answered: ours (the next request may already be out when this frame hears it).
	if GetTime() == ownAt then return end
	local request = current
	if request then
		-- An answer to our own message is not the player's.
		if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and (request.stage == "browse" or request.rawEvent == event) then return end
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" and arg == request.itemID then return end
		if event == "ITEM_SEARCH_RESULTS_UPDATED" and type(arg) == "table" and arg.itemID == request.itemID then return end
	end
	foreignAt = GetTime()
end))
local function Watch(on)
	for _, event in ipairs(WATCHED) do
		if on and C_EventUtils.IsEventValid(event) then watch:RegisterEvent(event) elseif not on then watch:UnregisterEvent(event) end
	end
end
local function BackgroundWait()
	if bgPaused then return THROTTLE_POLL end
	local now = GetTime()
	while bgSent[1] and now - bgSent[1] >= 60 do table.remove(bgSent, 1) end
	local wait = foreignAt + QUIET - now
	if #bgSent >= BG_PER_MIN then wait = math.max(wait, bgSent[1] + 60 - now) end
	return math.max(0, wait)
end
local bgTimer -- one timer at a time for a background request that has to wait
local function WaitBackground(seconds)
	if bgTimer then return end
	bgTimer = true
	C_Timer.After(math.max(0.1, seconds), Guard(function() bgTimer = nil L.Next() end))
end

function L.Next()
	-- The watch is on while any background work waits, whatever is out or first (review 0.99.114: the player's own
	-- search answered while a page's search was out went unheard).
	local anyBackground = false
	for _, request in ipairs(queue) do if request.prio == 3 then anyBackground = true break end end
	Watch(anyBackground)
	if current or #queue == 0 then
		throttledSince = nil
		return
	end
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
		Drop()
		Watch(false)
		return
	end
	local head = queue[1]
	local background = head.prio == 3
	if background then
		-- Only background work waits: anything else would stand first in the queue.
		-- Nothing in the background while a post or a purchase holds the queue (0.99.606, report 20261222-185311: the
		-- Trader's watch, one search a second, kept the server busy and the Post button on "..."): the last
		-- Hold(false) asks again.
		if held then return end
		local wait = BackgroundWait()
		if wait > 0 then WaitBackground(wait) return end
	end
	if not C_AuctionHouse.IsThrottledMessageSystemReady() then
		throttledSince = throttledSince or GetTime()
		-- Background never goes past a busy throttle: the message there may be the player's own.
		if held or background or GetTime() - throttledSince < THROTTLE_WAIT then
			Register("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			Poll()
			return
		end
	end
	if throttledSince then
		local now = GetTime()
		head.thr = math.min((head.thr or 0) + now - throttledSince, now - (head.queuedAt or now))
	end
	throttledSince = nil
	events:UnregisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	current = table.remove(queue, 1)
	if not current.raw then current.key = current.key or C_AuctionHouse.MakeItemKey(current.itemID) end
	Send(current, 0)
end

-- Requests and answers are shared per id: the item ID for a plain search, "s:" and the item ID for a sell search,
-- the item ID, level and suffix for an exact key - so the three never merge.
-- A sell search with a price bound (opts.maxUnit) is its own request: its answer leaves dear keys out, which a
-- caller without the bound (Prices) must never get (review 0.63.1).
local function KeyId(itemID, itemKey, sell, maxUnit, cheapest, owned)
	if type(itemKey) == "table" then
		return ("%s%d:%d:%d"):format(owned and "o:" or "", itemID, tonumber(itemKey.itemLevel) or 0, tonumber(itemKey.itemSuffix) or 0)
	end
	if sell and cheapest then return "b:" .. itemID end
	if sell then return "s:" .. itemID .. (maxUnit and (":" .. maxUnit) or "") end
	return tostring(itemID)
end

function L.Price(itemID, callback, urgent, maxAge, itemKey, sell, opts)
	local exact = type(itemKey) == "table"
	sell = not exact and sell and true or nil
	-- The priority (see the head): a click 1, background 3 (a click on it wins), else 2.
	local prio = urgent and 1 or (type(opts) == "table" and opts.background and 3) or 2
	local who = type(opts) == "table" and type(opts.who) == "string" and opts.who or nil
	local owned = exact and opts and opts.owned and true or nil
	local ownedIDs = owned and type(opts.ownedIDs) == "table" and opts.ownedIDs or nil
	local noBrowse = type(opts) == "table" and opts.noBrowse or nil
	opts = sell and opts or nil
	local cheapest = opts and opts.cheapest and true or nil
	local id = KeyId(itemID, itemKey, sell, opts and opts.maxUnit, cheapest, owned)
	local hit = maxAge and cache[id]
	if hit and GetTime() - hit.at <= maxAge then
		Guard(callback)(hit.unit, hit.rows, hit.isCommodity)
		return
	end
	if current and current.id == id then
		current.callbacks[#current.callbacks + 1] = callback
		if not noBrowse then current.noBrowse = nil end
		if prio < current.prio then current.prio = prio end -- its next stages go at the new priority
		return
	end
	for index, request in ipairs(queue) do
		if request.id == id then
			request.callbacks[#request.callbacks + 1] = callback
			if not noBrowse then request.noBrowse = nil end
			-- A more urgent caller lifts the request to its priority (urgent: to the front, as before).
			if prio < request.prio or (prio == 1 and index > 1) then
				table.remove(queue, index)
				request.prio = math.min(prio, request.prio)
				Place(request)
				L.Next()
			end
			return
		end
	end
	local request = { id = id, itemID = itemID, key = exact and itemKey or nil, exact = exact or nil, owned = owned, ownedIDs = ownedIDs, sell = sell, callbacks = { callback },
		maxUnit = opts and opts.maxUnit or nil, cheapest = cheapest, stage = opts and (opts.browseFirst or cheapest) and "browse" or nil,
		prio = prio, who = who, noBrowse = noBrowse, queuedAt = GetTime() }
	Place(request)
	Register("AUCTION_HOUSE_CLOSED")
	L.Next()
end

-- One message of another kind through the queue (see the head): send() makes the call, the event named answers it.
--   L.Raw(id, send, event, callback, opts)   callback(nil, {}, nil, reason) - reason nil: the event came;
--   "timeout" or "cancelled": it did not. opts: who (the log's name), background (priority 3).
-- A request of the same id still waiting or out is joined, as with a search.
function L.Raw(id, send, event, callback, opts)
	id = "raw:" .. tostring(id)
	local prio = type(opts) == "table" and opts.background and 3 or 2
	if current and current.id == id then
		current.callbacks[#current.callbacks + 1] = callback
		return
	end
	for _, request in ipairs(queue) do
		if request.id == id then
			request.callbacks[#request.callbacks + 1] = callback
			return
		end
	end
	Place({ id = id, raw = send, rawEvent = event, callbacks = { callback }, prio = prio,
		who = type(opts) == "table" and type(opts.who) == "string" and opts.who or nil, queuedAt = GetTime() })
	Register("AUCTION_HOUSE_CLOSED")
	L.Next()
end

-- While any caller holds it, a search waits for the throttle however long it takes (a purchase or a post is in
-- flight: see THROTTLE_WAIT). Each caller holds and releases its own (review 0.34: Deals releasing a shared flag
-- let a forced search fail a Sell post). L.Hold(who, on); the old L.Hold(on) is one anonymous holder.
local holders = {}
function L.Hold(who, on)
	if type(who) ~= "string" then who, on = "default", who end
	holders[who] = on and true or nil
	held = next(holders) ~= nil or nil
	if not held then L.Next() end
end

-- No search or browse goes out at all while a purchase waits for the server (2026-10-06, Deals in game: "Buy next does
-- nothing, no purchase, no message" - Waiting for the server... then back, for good, while the quick check went on
-- searching other items (checked 2/55 -> 4/55) during each press). Blizzard's own buy frames never search while a
-- purchase is open; a search in between may drop the server's purchase (its quote or the bid's result list).
-- L.Pause(who, on); a stage that was due goes out when the last pause ends.
local pausers = {}
function L.Pause(who, on)
	pausers[who] = on and true or nil
	paused = next(pausers) ~= nil or nil
	if not paused then L.Next() end
end
function L.Paused() return paused and true or false end

-- Background searches only (priority 3) wait while any caller holds this: a scan waiting for its list (Scan.lua), so
-- nobody's click waits for the server's 20-60 s (the user 2026-11-15: every search was slow while scans waited).
local bgPausers = {}
function L.PauseBackground(who, on)
	bgPausers[who] = on and true or nil
	bgPaused = next(bgPausers) ~= nil or nil
	if not bgPaused then L.Next() end
end
function L.BackgroundPaused() return bgPaused and true or false end
-- Read only (docs/harness/ahqueue.lua): the queue's priorities in order, and the background messages of the last minute.
function L.QueueState()
	local prios = {}
	for i, request in ipairs(queue) do prios[i] = request.prio end
	return prios, #bgSent, current and current.prio or nil
end

-- Forgets every cached answer (docs/harness/run.lua: each test starts from a clean AH).
function L.Forget()
	cache = {}
	bgSent, foreignAt = {}, 0
end

-- Drops what is waiting (the page that asked closed); a search already sent still answers, but sends no next stage.
function L.Clear()
	if current then current.cleared = true end
	Drop()
end

-- /spookie ahprobe <itemID> (Core.lua): how Forever answers item searches, for the open questions in the rulebook
-- (2026-10-01). With the AH open: a plain SendSearchQuery with the bare key; a browse by the item's name, printing
-- every result key of the item (itemLevel, itemSuffix, totalQuantity: 2026-10-05, which key holds a random-suffix
-- version's auctions?); a search with the first of those keys that carries a suffix; then - when a copy is in the
-- bags - one with that copy's own key (GetItemKeyFromItem). Each waits for the throttle; for PROBE_LISTEN s after
-- each, every answer is printed with its key, the row counts under that key, the bare, suffix and bag keys, and its
-- first rows with their links ("!" for "|"). No sell search:
-- Forever never answers SendSellSearchQuery (2026-10-01, ahprobe 2315). Self-contained: its own event frame, and it
-- touches none of the queue's state.
local PROBE_LISTEN, PROBE_WAIT = 3, 3
local probe

local function ProbePrint(text) ns.Print("ahprobe: " .. text) end

-- The first bag copy's own key (printed with its link), or nil.
local function ProbeBag(itemID)
	-- Every bag, the reagent bag too (audit 2026-10-08), from the shared snapshot (UI/Bags.lua).
	local bag, slot, info
	ns.Bags.Each(function(b, s, i)
		if i.itemID == itemID then bag, slot, info = b, s, i return true end
	end)
	if info then
		local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
		local ok, key = pcall(C_AuctionHouse.GetItemKeyFromItem, location)
		ProbePrint("bag link: " .. tostring(info.hyperlink):gsub(string.char(124), "!"))
		if ok and type(key) == "table" then
			ProbePrint(("bag %d/%d key: itemLevel %s, itemSuffix %s"):format(bag, slot, tostring(key.itemLevel), tostring(key.itemSuffix)))
			return key
		end
		ProbePrint(("bag %d/%d: GetItemKeyFromItem gave nothing (%s)"):format(bag, slot, tostring(key)))
		return nil
	end
	ProbePrint("no copy of " .. itemID .. " in the bags: only the bare-key search")
	return nil
end

-- The full scan's and Deals' facts first (2026-10-04, Deals v2): does ReplicateItems exist, when is the next one
-- allowed, what did the last one take; do purchases land in the bags or the mailbox; is a stack bid at its per-item
-- price or the stack's.
local function ProbeFacts()
	local S = ns.AuctionScan
	local wait = S and S.Cooldown and S.Cooldown() or 0
	local stats = S and S.Stats and S.Stats()
	ProbePrint(("ReplicateItems %s; next full scan %s; last: %s"):format(
		C_AuctionHouse.ReplicateItems and "exists" or "MISSING",
		wait > 0 and ("in %d:%02d"):format(math.floor(wait / 60), wait % 60) or "now",
		stats and ("%d auctions, server %.1f s, reading %.1f s"):format(stats.rows or 0, stats.wait or 0, stats.read or 0) or "none yet"))
	local store = ns.Auction.Store()
	-- What the last scan attempt did, step by step (Scan.lua Send: throttle, drops, answer; 2026-11-07).
	local steps = type(store.scanTrace) == "table" and store.scanTrace or nil
	ProbePrint("last scan attempt: " .. (steps and #steps > 0 and table.concat(steps, "; ") or "none saved"))
	local delivery = { bags = "land in the bags", mail = "come by mail" }
	ProbePrint(("Deals: purchases %s; stack bids %s"):format(delivery[store.dealsDelivery] or "not seen yet",
		store.dealsStackBid == "total" and "at the stack's price" or "at the per-item price (Blizzard's)"))
	-- How often the client dropped one of our searches (AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED) and it went out again.
	ProbePrint(("searches sent %d, dropped by the client and sent again %d"):format(L.sends or 0, L.dropped or 0))
	-- The server's own speed and the last searches (the search log: queue, throttle and server time apart).
	local rtt = type(store.liveRtt) == "table" and store.liveRtt or nil
	if rtt and rtt.n > 0 then
		ProbePrint(("server answers: %d, on average %.2f s, at most %.2f s"):format(rtt.n, rtt.sum / rtt.n, rtt.most))
	end
	local log = L.LogLines()
	for i = math.max(1, #log - 5), #log do ProbePrint("search: " .. log[i]) end
	-- The first Deals rows: the key searched, the keys answered, what became of the rows (open the Deals page first).
	local lines = ns.AuctionDeals and ns.AuctionDeals.Diagnose and ns.AuctionDeals.Diagnose(4) or {}
	if #lines == 0 then ProbePrint("Deals rows: none searched yet (open the Deals page, wait a moment, probe again)") end
	for _, line in ipairs(lines) do ProbePrint("Deals row: " .. line) end
	-- The last presses and what the server said to each (2026-10-06: "I press Buy next for 5 minutes and nothing is
	-- bought" - every purchase path was still marked "live test pending").
	local presses = ns.AuctionDeals and ns.AuctionDeals.PressLog and ns.AuctionDeals.PressLog() or {}
	if #presses == 0 then ProbePrint("Deals presses: none this session") end
	for _, line in ipairs(presses) do ProbePrint("Deals press: " .. line) end
end

function ns.AuctionLive.Probe(itemID)
	itemID = tonumber(itemID)
	ProbeFacts()
	if not itemID then ProbePrint("give an item ID for the search part") return end
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then ProbePrint("open the Auction House first") return end
	if probe then ProbePrint("a probe is running") return end
	local bare = C_AuctionHouse.MakeItemKey(itemID)
	C_AuctionHouse.GetItemKeyInfo(bare) -- loads the key's info (a search without it may be dropped)
	local frame = CreateFrame("Frame")
	local run = { frame = frame, sent = "none" }
	probe = run
	ProbePrint("plain searches only (Forever does not answer the sell search)")
	local bagKey = ProbeBag(itemID)
	local function ShowLink(link) return link and (link:gsub(string.char(124), "!")) or "no link" end
	-- The browse by name's answer: every result key of this item ID, and the first one that carries a suffix.
	local function Browse()
		local results = C_AuctionHouse.GetBrowseResults() or {}
		local mine = {}
		for _, result in ipairs(results) do
			if result.itemKey and result.itemKey.itemID == itemID then mine[#mine + 1] = result end
		end
		ProbePrint(("[browse] %d results, %d of item %d, full %s"):format(#results, #mine, itemID, tostring(C_AuctionHouse.HasFullBrowseResults())))
		for _, result in ipairs(mine) do
			local key = result.itemKey
			local info = C_AuctionHouse.GetItemKeyInfo(key)
			ProbePrint(("  browse key: itemLevel %s, itemSuffix %s, pet %s, totalQuantity %s, minPrice %s, name %s"):format(
				tostring(key.itemLevel), tostring(key.itemSuffix), tostring(key.battlePetSpeciesID), tostring(result.totalQuantity),
				tostring(result.minPrice), tostring(info and info.itemName)))
			if not run.suffixKey and (tonumber(key.itemSuffix) or 0) ~= 0 then run.suffixKey = key end
		end
		if #mine == 0 then
			for i = 1, math.min(5, #results) do
				local key = results[i].itemKey
				ProbePrint(("  other result: itemID %s, itemLevel %s, itemSuffix %s"):format(tostring(key and key.itemID), tostring(key and key.itemLevel), tostring(key and key.itemSuffix)))
			end
		end
		-- No key with a suffix: the first of the item's keys is searched instead (the open question is which key holds rows).
		run.suffixKey = run.suffixKey or (mine[1] and mine[1].itemKey)
	end
	frame:SetScript("OnEvent", Guard(function(_, event, arg)
		if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
			if run.sent == "browse by name" and not run.browsed then
				run.browsed = true
				Browse()
			end
			return
		end
		if event == "AUCTION_HOUSE_BROWSE_FAILURE" then
			ProbePrint("[browse] AUCTION_HOUSE_BROWSE_FAILURE")
			return
		end
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
			if arg == itemID then
				ProbePrint(("[%s] commodity answer: %d rows"):format(run.sent, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0))
				for i = 1, math.min(5, C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) do
					local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
					if info then ProbePrint(("  row %d: quantity %s, unitPrice %s"):format(i, tostring(info.quantity), tostring(info.unitPrice))) end
				end
			end
			return
		end
		if type(arg) ~= "table" or arg.itemID ~= itemID then return end
		local suffixKey = run.suffixKey
		-- ADDED: more rows for a key whose answer came still loading (2026-10-09: is that how suffix rows arrive?). full:
		-- HasFullItemSearchResults for the answer's key.
		ProbePrint(("[%s%s] answer key: itemID %s, itemLevel %s, itemSuffix %s - rows under it %d, under the bare key %d%s%s, full %s"):format(
			run.sent, event == "ITEM_SEARCH_RESULTS_ADDED" and " +added" or "", tostring(arg.itemID), tostring(arg.itemLevel), tostring(arg.itemSuffix),
			C_AuctionHouse.GetNumItemSearchResults(arg) or 0, C_AuctionHouse.GetNumItemSearchResults(bare) or 0,
			suffixKey and (", under the suffix key %d"):format(C_AuctionHouse.GetNumItemSearchResults(suffixKey) or 0) or "",
			bagKey and (", under the bag key %d"):format(C_AuctionHouse.GetNumItemSearchResults(bagKey) or 0) or "",
			tostring(Full(arg))))
		-- The raw rows with their links: which version each auction is, and is buyoutAmount one item's price (2026-10-04)?
		local readKey = arg
		if (C_AuctionHouse.GetNumItemSearchResults(arg) or 0) == 0 and run.searchedKey then readKey = run.searchedKey end
		for i = 1, math.min(5, C_AuctionHouse.GetNumItemSearchResults(readKey) or 0) do
			local info = C_AuctionHouse.GetItemSearchResultInfo(readKey, i)
			if info then
				ProbePrint(("  row %d: quantity %s, buyoutAmount %s, minBid %s, own %s, link %s"):format(i, tostring(info.quantity),
					tostring(info.buyoutAmount), tostring(info.minBid), tostring(info.containsOwnerItem), ShowLink(info.itemLink)))
			end
		end
	end))
	for _, event in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "COMMODITY_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_FAILURE" }) do
		if C_EventUtils.IsEventValid(event) then frame:RegisterEvent(event) end
	end
	local function Stop()
		if probe ~= run then return end
		probe = nil
		frame:UnregisterAllEvents()
		ProbePrint("done")
	end
	-- Each step waits for the throttle (polled, at most PROBE_WAIT s), sends, and listens PROBE_LISTEN s; then the next.
	local function When(ready, waited)
		if probe ~= run then return end
		if C_AuctionHouse.IsThrottledMessageSystemReady() or waited >= PROBE_WAIT then
			ready()
		else
			C_Timer.After(0.25, Guard(function() When(ready, waited + 0.25) end))
		end
	end
	local steps, Step = {}, nil
	function Step(i)
		if probe ~= run then return end
		local step = steps[i]
		if not step then Stop() return end
		When(function()
			if step() == false then Step(i + 1) return end
			C_Timer.After(PROBE_LISTEN, Guard(function() Step(i + 1) end))
		end, 0)
	end
	local function Search(label, key)
		run.sent, run.searchedKey = label, key
		C_AuctionHouse.GetItemKeyInfo(key)
		C_AuctionHouse.SendSearchQuery(key, SORTS, true)
		ProbePrint(("sent SendSearchQuery(%s: itemLevel %s, itemSuffix %s)"):format(label, tostring(key.itemLevel), tostring(key.itemSuffix)))
	end
	-- 1. The bare key (what Deals sends first).
	steps[1] = function() Search("bare key search", bare) end
	-- 2. A browse by the item's name (2026-10-05: suffix versions answered no rows under the bare search's key).
	steps[2] = function()
		local name = BrowseName(itemID)
		if not name then ProbePrint("[browse] the item's name is not loaded: probe again") return false end
		run.sent = "browse by name"
		C_AuctionHouse.SendBrowseQuery({ searchString = name, sorts = SORTS, filters = {}, itemClassFilters = {} })
		ProbePrint(("sent SendBrowseQuery(%q)"):format(name))
	end
	-- 3. The first browse key with a suffix (else the item's first browse key): its rows, with links.
	steps[3] = function()
		if not run.browsed then ProbePrint("[browse] no answer within " .. PROBE_LISTEN .. " s") end
		if not run.suffixKey then ProbePrint("no browse key to search") return false end
		Search("browse key search", run.suffixKey)
	end
	-- 4. The bag copy's own key, when there is one.
	steps[4] = function()
		if not bagKey then return false end
		Search("bag key search", bagKey)
	end
	Step(1)
end

if ns.Auction then ns.Auction.Probe = ns.AuctionLive.Probe end
