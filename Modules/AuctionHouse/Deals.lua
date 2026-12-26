-- The Deals tab, v2 (docs/mockups/ah-deals-v2.html): auctions that cost less than a vendor pays, from the last scan
-- (Scan.lua: one deal per item version), bought as fast as the game allows.
-- Layout (docs/mockups/ah-overhaul.html and ah-overhaul-deals-after.png, 0.99.111), AH units: no dark plate - the
-- window's own background (Tabs.lua opts.window); the header band centred on y 50: the summary from x 66, the scan's
-- time right-aligned to x 606, Scan 140 x 22 at x 614, the i at x 759-791 (Tabs.lua). The list in Blizzard's item list
-- look at x 4-795 from y 74 (header buttons, rows 20 high with Blizzard's stripes, row highlight, the row select on the
-- deal Buy next takes, its MinimalScrollBar in the grey strip); columns Item 8-322, Price 322-402, Vendor 402-480, Each
-- 480-552, Per buy 552-634, Total 634-708, Buy 708-769; money in coins. The foot: Blizzard's bottom bar, bags from
-- x 180, the next purchase right-aligned to x 631, Buy next 158 x 22 at x 639-797.
--
-- Hard constraints (Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua for this client, rulebook
-- "Auction House: Deals v2"):
--   * C_AuctionHouse.PlaceBid and StartCommoditiesPurchase are HasRestrictions: each needs its own hardware event (a
--     click or a key press). One click can never buy 200 auctions, and a timer or an event handler can never place a
--     bid. So the fast flow is ONE Buy next button (bound to a key while the page is open: SetOverrideBindingClick, the
--     post key's proven pattern; any key via Key Bindings > AddOns, Bindings.xml) that buys the next best deal at once,
--     with no confirm dialog, and moves on.
--   * ConfirmCommoditiesPurchase has no restriction flag in the docs: it is sent from COMMODITY_PRICE_UPDATED by itself
--     when the quoted total is still under what a vendor pays, so a stackable (a commodity on Forever: Torn Bear
--     Pelt) costs one press for its whole cheap quantity. Measured working in game (the user's file, 2026-10-17:
--     dealsAutoConfirm "works"); the "needs a press after all" fallback went in 0.93 (workarounds audit 2026-10-18).
--     A confirm the server never answers is released like any purchase (BUY_TIMEOUT, 10 s for a commodity).
--   * GetReplicateItemInfo has no auctionID, so a single item cannot be bid on from the scan: one item search per item
--     (Live.lua, every version; results read under the full key Forever files them under) finds all its auctions, and
--     every press after that is one PlaceBid on the next one - 200 pants are one search and 200 presses, no search in
--     between. The search answers the first page (sorted by price); when a deal's found auctions run out it is
--     searched once more for the rest - unless the answer was full (HasFullItemSearchResults): then the deal is done. A bid on an auction that sold meanwhile is refused (AUCTION_HOUSE_SHOW_ERROR
--     ItemNotFound): that auction is dropped and the next press bids on the next one; MISSES refusals in a row mean
--     the list is stale and the deal is searched again.
--   * One purchase is in flight at a time (AUCTION_HOUSE_SHOW_ERROR names no auction). A press goes out even while the
--     throttle is closed, as Blizzard's buy frames do (the client queues it); one the client drops comes back for the
--     next press. While the player is pressing (or the pointer is on a Buy button), no search-ahead goes out (it would
--     hold the throttle when the next press comes): searches ahead wait for IDLE s without a press, or go at once when
--     nothing is ready.
--   * A press on a row whose auctions are not known (never searched, or older than FRESH) searches them; the next press
--     (the row's Buy or the key) buys that row.
--   * Where purchases land (bags or the mailbox) is learned from the first one (Store().dealsDelivery); in the bags,
--     Buy next stops when they are full. Gold: a deal you cannot afford is skipped ("No gold") and the next taken.
-- Ranking: by what one press earns (one auction of gear, the whole cheap quantity of a stackable), or per unit, or in
-- total (the column headers). Purchases that earn less than the Minimum profit option are left out. What Deals bought
-- is remembered (DealsVendor.lua) so the merchant window can sell exactly that.
local _, ns = ...

local Guard = ns.Guard("auction")
local Motion = ns.Motion

local ROW = 20 -- Blizzard's item list rows (AuctionHouseItemListLineTemplate)
-- The next deal's row select slides from the row it left after a purchase: 140 ms, at most this many rows.
local MARK_SLIDE, MARK_ROWS = 0.14, 4
-- PREFETCH: item deals near the top whose found auctions are searched again once they are older than FRESH (every
-- deal on the page is searched once, best first - the quick check); AHEAD: while buying, item deals kept searched ahead of the
-- one being bought; IDLE: seconds without a press before a search-ahead may hold the throttle; MISSES: refused bids
-- in a row before a deal's found auctions count as stale.
local PREFETCH, AHEAD, IDLE, MISSES = 4, 2, 1, 3
-- BUY_TIMEOUT: a purchase with no answer is released; LATE: a released bid still counts if it completes this soon;
-- LEARN_DELAY: after a purchase, when the bags are looked at to learn where purchases land.
local BUY_TIMEOUT, LATE, LEARN_DELAY = 6, 5, 1.5
-- FRESH: found auctions older than this are searched again before a bid (2026-10-06 in game, after 7 min AFK: every
-- press bid on an auction found before the AFK, the server never answered a bid on an auction that had gone, each
-- press sat BUY_TIMEOUT s and the next took the next stale one - "after 20 s nothing happens, like a loop").
local FRESH = 90
local BUY_NEXT_NAME = "SpookieUIDealsBuyNext"

local page, view, list, summary, stamp, scanButton, empty, emptyWhy, emptyScan
local footBags, footNext, buyNext, buySpinner
local headers = {}
local deals, order = {}, {}
-- deal -> { found (live auctions still to buy: { id, total, count, profit }, most profit first; nil = never searched),
--   used (auctionID -> true: bought or tried), offer (a stackable's live tiers { unit, count } after a commodity search),
--   searching, recount, urgent (a press asked for the search), result ("bought" / "gone" / "priceup" / "failed"),
--   nowEach, misses, lastFound, bought (purchases), units, spent, profit }
local state = setmetatable({}, { __mode = "k" })
-- The purchase in flight: { deal, kind = "bid" | "commodity", auction (bid), units, cost, total, full, step
-- ("pricing" / "buying"), before (bag count at the press) }.
local busy
local lateBids = {} -- a released or refused bid's auctionID -> { deal, auction }, for LATE s
-- This visit's purchases (the summary's "Bought 37 / 200"; the chat reminder when the AH closes).
local session = { presses = 0, units = 0, spent = 0, profit = 0, value = 0 }
local lastPress = -math.huge
local pageOn = false
local searchOut -- the deal whose search-ahead is out (one at a time)
-- serverBusy: when the server last dropped or refused a purchase as busy (the foot says press again, BUSY_NOTE s).
local aheadTimer, serverBusy
local hovering -- the pointer is on a Buy button (Hover)
local BUSY_NOTE = 5
local marked -- the deal Buy next takes now (Blizzard's row select on its row)
local lastMarked -- the last deal marked (a purchase in between unmarks the row for a moment)
local Refresh, Ahead, Hover -- defined below; most steps end with both
-- The last presses and their answers, newest last (/spookie ahprobe; each answer is also said in the chat, so a press
-- never ends in silence). last: whether the item was the one the server searched last (Live.LastSearched).
local pressLog = {}
local function ErrorName(code)
	for name, value in pairs(Enum.AuctionHouseError or {}) do if value == code then return name end end
	return tostring(code)
end
local function DealName(deal) return C_Item.GetItemInfo(deal.link or deal.itemID) or ("item " .. deal.itemID) end
local function LogPress(deal, auction, units, cost)
	local live = ns.AuctionLive.LastSearched and ns.AuctionLive.LastSearched()
	local entry = { at = date("%H:%M:%S"), item = deal.itemID, auction = auction and auction.id, amount = auction and (auction.bid or auction.total) or cost,
		units = units, kind = auction and "bid" or "commodity", last = live == deal.itemID, lastItem = live, result = "sent",
		sends = ns.AuctionLive.sends or 0 }
	pressLog[#pressLog + 1] = entry
	if #pressLog > 12 then table.remove(pressLog, 1) end
	return entry
end
local function Logged(entry, result, say)
	if not entry or entry.result ~= "sent" then return end
	entry.result = result
	entry.during = (ns.AuctionLive.sends or 0) - (entry.sends or 0) -- searches sent while it waited (none since L.Pause)
	ns.Print("Deals: " .. say)
end
local Stale -- below

local function DB() return ns.Auction.db or {} end
local function Store() return ns.Auction.Store() end
local function MinProfit() return math.max(1, tonumber(DB().dealsMinProfit) or 0) end

--------------------------------------------------------------------------------
-- Money in coins, as every Blizzard AH list and the Prices tab show it (Blizzard's GetMoneyString; 0.99.111, the
-- overhaul's audit #8: "2s 50c" letters before): the digits white, or in the given colour (profit green, a finished
-- row grey).
--------------------------------------------------------------------------------
local WHITE, GREEN, GREY = "|cffffffff", "|cff19ff19", "|cff808080"

local function Coin(copper, digits, flat)
	copper = math.max(0, math.floor((copper or 0) + 0.5))
	local color = flat or digits
	local text = GetMoneyString(copper, true)
	if color and color ~= WHITE then return color .. text .. "|r" end
	return text
end

--------------------------------------------------------------------------------
-- What a deal offers
--------------------------------------------------------------------------------

-- The purchase path: what the scan settled, else the stack size now, else a single item until a search says otherwise.
local function IsCommodity(deal)
	if deal.commodity ~= nil then return deal.commodity end
	return ns.AuctionScan.IsStackable(deal.itemID) or false
end

local function State(deal)
	local s = state[deal]
	if not s then
		s = { used = {}, bought = 0, units = 0, spent = 0, profit = 0, misses = 0 }
		state[deal] = s
	end
	return s
end

-- A stackable's tiers { unit, count } cheapest first: live ones after a commodity search, else the scan's (a deal the
-- scan kept as single items because its kind was unknown: its lots).
local function Tiers(deal, s)
	if s and s.offer then return s.offer end
	if deal.tiers then return deal.tiers end
	local tiers = {}
	for _, lot in ipairs(deal.lots or {}) do tiers[#tiers + 1] = { lot[2] / lot[1], lot[1] } end
	table.sort(tiers, function(a, b) return a[1] < b[1] end)
	return tiers
end

-- What one press on a stackable buys: the cheapest units under the vendor price that the gold covers. full: every
-- cheap unit (false: the gold ran out first).
local function Offer(deal, s)
	local money = GetMoney()
	local units, cost, full = 0, 0, true
	for _, tier in ipairs(Tiers(deal, s)) do
		local unit, count = tier[1], tier[2]
		if unit >= deal.vendor then break end
		local take = math.min(count, unit > 0 and math.floor((money - cost) / unit) or count)
		if take > 0 then units, cost = units + take, cost + take * unit end
		if take < count then full = false break end
	end
	return units, math.ceil(cost), full
end

-- A commodity search's rows as tiers: units not ours, cheapest first.
local function LiveTiers(rows)
	local tiers = {}
	for _, row in ipairs(rows) do
		local free = (row.quantity or 0) - (row.ownUnits or (row.own and row.quantity or 0))
		if free > 0 and row.unit then tiers[#tiers + 1] = { row.unit, free } end
	end
	return tiers
end

-- The name in a link ("[Buccaneer's Cape of the Monkey]"): a random suffix is part of it.
local function LinkName(link) return type(link) == "string" and link:match("|h%[(.-)%]|h") or nil end

-- Is a live row the deal's version? The same version key (suffix and bonus IDs), or else the same name: the scan's
-- link and the search's link may carry different bonus IDs for the same thing (an item level or context bonus), and
-- 2026-10-04 in game ~27 of ~30 rows read Sold right after a scan - a strict key match rejected every row and nothing
-- rejected counted as "still listed". A row or deal without a link (or name) cannot be told apart: it matches, and
-- the profit check (the row's own vendor price too, when known) keeps the purchase a deal.
local function SameVersion(deal, link)
	if not (deal.link and link) then return true end
	local variant = ns.AuctionScan.VariantKey
	if variant(link, deal.itemID) == variant(deal.link, deal.itemID) then return true end
	local a, b = LinkName(link), LinkName(deal.link)
	return not (a and b) or a == b
end

-- A single item's live auctions worth buying: the deal's version, never ours, never one already tried, earning at
-- least the minimum. Each keeps what the live row asks (the bid offers exactly that). Second result: auctions of the
-- version are listed, only too dear ("Price up", not "Sold"); third: the cheapest of those per unit; fourth: what
-- happened to each row (s.diag, /spookie ahprobe).
local function Build(deal, s, rows)
	local min = MinProfit()
	local found, dearer, cheapest = {}, false, nil
	local diag = { rows = #rows, matched = 0, other = 0, own = 0, tried = 0, dear = 0 }
	for _, row in ipairs(rows) do
		if not (row.auctionID and row.total and (row.quantity or 0) > 0) then
			diag.other = diag.other + 1
		elseif row.own then
			diag.own = diag.own + 1
		elseif s.used[row.auctionID] then
			diag.tried = diag.tried + 1
		elseif not SameVersion(deal, row.link) then
			diag.other = diag.other + 1
		else
			local vendor = deal.vendor
			local own = row.link and select(11, C_Item.GetItemInfo(row.link))
			if type(own) == "number" and own > 0 and own < vendor then vendor = own end
			local profit = vendor * row.quantity - row.total
			if profit >= min then
				diag.matched = diag.matched + 1
				found[#found + 1] = { id = row.auctionID, total = row.total, bid = row.bid or row.total, count = row.quantity, profit = profit }
			else
				diag.dear = diag.dear + 1
				dearer = true
				local each = row.total / row.quantity
				if not cheapest or each < cheapest then cheapest = each end
			end
		end
	end
	s.diag = diag
	table.sort(found, function(a, b)
		if a.profit ~= b.profit then return a.profit > b.profit end
		return a.id < b.id
	end)
	return found, dearer, cheapest
end

-- A deal's scan lots summed once per minimum profit (sweep 2026-11-15: every refresh walked up to 500 lots of every
-- deal - 500 x 500 - on each search answer). The lots never change after the scan; the saved deal stays as it was.
local lotSums = setmetatable({}, { __mode = "k" }) -- deal -> { min, units, cost, profit, best, presses }

-- What is still open on a deal: units, cost, profit, best (what one press earns), presses.
local function Numbers(deal)
	local s = state[deal]
	local min = MinProfit()
	if IsCommodity(deal) then
		local units, cost = 0, 0
		for _, tier in ipairs(Tiers(deal, s)) do
			if tier[1] < deal.vendor then units, cost = units + tier[2], cost + tier[1] * tier[2] end
		end
		local profit = deal.vendor * units - cost
		if units == 0 or profit < min then return 0, 0, 0, 0, 0 end
		return units, cost, profit, profit, 1
	end
	local units, cost, profit, best, presses = 0, 0, 0, 0, 0
	local function Add(count, total, earn)
		units, cost, profit, presses = units + count, cost + total, profit + earn, presses + 1
		if earn > best then best = earn end
	end
	if s and s.found then
		for _, a in ipairs(s.found) do Add(a.count, a.total, a.profit) end
	else
		local sums = lotSums[deal]
		if sums and sums.min == min and sums.lots == deal.lots then return sums.units, sums.cost, sums.profit, sums.best, sums.presses end
		for _, lot in ipairs(deal.lots or {}) do
			local earn = deal.vendor * lot[1] - lot[2]
			if earn >= min then Add(lot[1], lot[2], earn) end
		end
		lotSums[deal] = { min = min, lots = deal.lots, units = units, cost = cost, profit = profit, best = best, presses = presses }
	end
	return units, cost, profit, best, presses
end

-- Found auctions too old to bid on (FRESH): the deal is searched again first.
function Stale(s)
	return s.found ~= nil and #s.found > 0 and (GetTime() - (s.foundAt or 0)) > FRESH
end

-- What one press on a deal buys now: "commodity", units, cost, full | "item", auction | nil (finished, waiting for an
-- answer, or not affordable).
local function Ready(deal)
	local s = state[deal]
	if s and (s.result or s.searching or s.recount) then return nil end
	if IsCommodity(deal) then
		local units, cost, full = Offer(deal, s)
		if units > 0 and deal.vendor * units - cost >= MinProfit() then return "commodity", units, cost, full end
		return nil
	end
	if not (s and s.found) or Stale(s) then return nil end
	local money = GetMoney()
	for _, auction in ipairs(s.found) do
		if auction.total <= money then return "item", auction end
	end
	return nil
end

-- Open but out of reach of the gold you have ("No gold" on its row; Buy next takes the next deal).
local function Short(deal)
	local s = state[deal]
	if s and (s.result or s.searching or s.recount) then return false end
	if Ready(deal) then return false end
	if IsCommodity(deal) then return select(5, Numbers(deal)) > 0 end
	if s and Stale(s) then return false end -- old auctions: searched again on a press, not "No gold"
	return s ~= nil and s.found ~= nil and #s.found > 0
end

-- A row the player pressed while its auctions were unknown comes first once they are found (the press searched; the
-- next press buys it, not another deal) - the latest such press wins.
local function NextDeal()
	local asked, at
	for _, deal in ipairs(order) do
		local s = state[deal]
		if s and s.asked and (not at or s.asked > at) and Ready(deal) then asked, at = deal, s.asked end
	end
	if asked then return asked end
	for _, deal in ipairs(order) do
		if Ready(deal) then return deal end
	end
	return nil
end

-- A row pressed for its auctions whose search is still out (at most ASK_WAIT s): Buy next waits for it rather than
-- buying another deal in between - the player asked for that row.
local ASK_WAIT = 15
local function AskedSearching()
	for _, deal in ipairs(order) do
		local s = state[deal]
		if s and s.asked and (s.searching or s.recount) and GetTime() - s.asked < ASK_WAIT then return deal end
	end
	return nil
end

-- Free slots in the bags that take anything (the reagent bag only takes reagents).
local function FreeSlots()
	return ns.Bags.FreeTotal({ reagent = false }) -- the shared snapshot (UI/Bags.lua)
end

local function BagsFull()
	return Store().dealsDelivery == "bags" and FreeSlots() == 0
end

--------------------------------------------------------------------------------
-- Order on the page
--------------------------------------------------------------------------------

local function SortKey(deal, sort)
	local units, _, profit, best = Numbers(deal)
	if units == 0 then return 0 end
	if sort == "each" then return profit / units end
	if sort == "total" then return profit end
	return best
end

-- The deals on the page: those with a purchase worth the minimum (and rows already finished, in place), sorted.
-- Rebuilt for a new list, a header click and when the page opens - never under the pointer while buying.
local function Order()
	local sort = DB().dealsSort or "buy"
	order = {}
	for i, deal in ipairs(deals) do
		deal.index = i
		local s = state[deal]
		if select(5, Numbers(deal)) > 0 or (s and (s.result or s.bought > 0)) then
			deal.sortKey = SortKey(deal, sort)
			order[#order + 1] = deal
		end
	end
	table.sort(order, function(a, b)
		if a.sortKey ~= b.sortKey then return a.sortKey > b.sortKey end
		return a.index < b.index
	end)
	for i, deal in ipairs(order) do deal.row = i end
end

--------------------------------------------------------------------------------
-- Searches
--------------------------------------------------------------------------------

-- An item answer applied to a deal: its auctions, or why there are none - Bought, Price up, Sold. An answer that did
-- not search every key of the item (info.partial, Live.lua: a key never answered, or too many keys) holding none of
-- the deal's version is Retry, never Sold (2026-10-05: random-suffix versions read Sold right after a scan).
local function Settle(deal, s, rows, info)
	deal.commodity = false
	local found, dearer, cheapest = Build(deal, s, rows)
	s.found, s.misses, s.lastFound, s.foundAt = found, 0, #found, GetTime()
	-- full: the answer held every auction of the keys read (Live.lua info.full, HasFullItemSearchResults), so once these
	-- are bought the deal is done - no search "for the rest" that left the row showing the scan's count meanwhile.
	s.full = not (info and info.full == false)
	if #found > 0 then return end
	if s.bought > 0 then s.result = "bought"
	elseif dearer then s.result, s.nowEach = "priceup", cheapest
	-- Every key the browse showed was too dear to search (Live.lua opts.maxUnit): no version is cheap. (Some keys searched:
	-- this version may have sold - Sold below, as before.)
	elseif info and info.dear and not info.partial and #(info.keys or {}) == 0 then s.result, s.nowEach = "priceup", info.dearMin
	elseif info and info.partial then s.result, s.reason = "failed", "not every key of the item answered"
	else s.result = "gone" end
end

-- The quick check's shortcuts for an item sold one per auction (Live.lua opts): a random-suffix version (its name
-- is not the item's own) goes to the browse at once, and versions whose cheapest auction already costs more than the
-- dearest vendor price of the item's deals (less the minimum profit) are not searched.
local function SearchOpts(deal, background)
	-- who: the search log's name; background: the quick check (Ahead), which waits for anything the player does (Live.lua).
	if IsCommodity(deal) or ns.AuctionScan.IsStackable(deal.itemID) then return { who = "deals", background = background } end
	local base, name = C_Item.GetItemInfo(deal.itemID), LinkName(deal.link)
	local most = 0
	for _, other in ipairs(deals) do
		if other.itemID == deal.itemID and (other.vendor or 0) > most then most = other.vendor end
	end
	return { browseFirst = type(base) == "string" and type(name) == "string" and name ~= base or nil,
		maxUnit = most > 0 and (most - MinProfit()) or nil, who = "deals", background = background }
end

-- One item search for a deal (every version of the item; Live.lua shares one search between callers). An answer as a
-- commodity settles the deal's kind and gives its live tiers. The answer holds every version of the item, so it also
-- settles the other versions' deals that have not been searched yet: two suffix versions of one item cost one search
-- (and one browse by name) between them.
-- ahead: the quick check's search (Ahead). It is the one search ahead out (searchOut) whatever its place in the queue,
-- and never marks its row as waiting for a press (review 0.63.1: urgent sweep searches piled up at the queue's front,
-- one more every 2 s, each row spinning).
local function Search(deal, urgent, ahead)
	local s = State(deal)
	if s.searching then
		if urgent and not ahead and not s.urgent then
			s.urgent = true
			ns.AuctionLive.Price(deal.itemID, function() end, true, nil, nil, true, SearchOpts(deal)) -- moves the queued search to the front (and lifts a quick check's to a click's priority)
		end
		return
	end
	s.searching, s.urgent = true, (urgent and not ahead) or nil
	if ahead or not urgent then searchOut = deal end
	local token = {}
	s.searchToken = token
	ns.AuctionLive.Price(deal.itemID, function(_, rows, isCommodity, reason, info)
		if searchOut == deal then searchOut = nil end
		if s.searchToken ~= token then return end
		s.searching, s.urgent = nil, nil
		s.keys = info -- { searched, answered } (/spookie ahprobe)
		s.reason = reason
		if reason == "cancelled" then
			-- The page closed or the AH did: nothing is known; searched again when the page opens.
		elseif reason then
			s.result = "failed"
		elseif isCommodity then
			deal.commodity = true
			s.offer = LiveTiers(rows)
			if select(5, Numbers(deal)) == 0 then s.result = #rows > 0 and "priceup" or "gone" end
		else
			Settle(deal, s, rows, info)
			-- Only an answer that went through the browse holds every version's rows (a first search with rows may hold
			-- one version only: review 2026-10-05).
			for _, other in ipairs(info and info.browse and order or {}) do
				local o = state[other]
				if other ~= deal and other.itemID == deal.itemID and not IsCommodity(other)
					and not (o and (o.searching or o.recount or o.result or o.found)) then
					o = State(other)
					o.keys, o.reason = info, nil
					Settle(other, o, rows, info)
				end
			end
		end
		Refresh()
		Ahead()
	end, urgent and not ahead, nil, nil, true, SearchOpts(deal, ahead))
end

-- A stackable the server could not sell as asked (some units sold, the price went up): a commodity search counts the
-- units still under the vendor price; the next press buys those. None left: Sold / Price up.
-- prime (Ahead's search of the next commodity, below): the deal stays ready while it is out - 0.83.0 blocked it, so
-- a press then did nothing (2026-10-09: "the first press does nothing, the second buys"). Its answer is not applied
-- once a purchase of the deal is out or done since (it would bring the bought units back onto the row).
local function Recount(deal, prime)
	local s = State(deal)
	if prime then s.priming = true else s.recount = true end
	local boughtAt = s.bought
	ns.AuctionLive.Price(deal.itemID, function(_, rows, isCommodity, reason, info)
		if prime then
			s.priming = nil
			if reason or s.bought ~= boughtAt or (busy and busy.deal == deal) then Refresh() return end
		end
		s.recount = nil
		if reason == "cancelled" then
			s.offer = nil
		elseif reason then
			s.result, s.keys, s.reason = "failed", info, reason
		elseif not isCommodity then
			-- Not a commodity after all (a stackable sold per auction, like a quest page): bought auction by auction.
			s.offer, s.keys = nil, info
			Settle(deal, s, rows, info)
		else
			s.offer = LiveTiers(rows)
			if select(5, Numbers(deal)) == 0 then
				s.result = #rows > 0 and "priceup" or "gone"
				s.nowEach = rows[1] and rows[1].unit or nil
			end
		end
		Refresh()
		Ahead()
	end, true, nil, nil, nil, { who = "deals" })
end

-- Searches ahead (the quick check): every item deal not finished gets its auctions found, best first (AHEAD once
-- buying has started); the first PREFETCH again when their auctions are older than FRESH. One search at a time. While the player is pressing and something is ready, they wait for IDLE s of quiet (a search
-- holds the throttle, and a press then could not buy); with nothing ready they go at once.
function Ahead()
	if not pageOn or searchOut or busy then return end
	local nextDeal = NextDeal()
	local ready = nextDeal ~= nil
	-- Before buying starts the whole page is checked, best deals first (the quick check); while buying, AHEAD.
	local limit = session.presses > 0 and AHEAD or math.huge
	local seen = 0
	for _, deal in ipairs(order) do
		local s = state[deal]
		if not IsCommodity(deal) and not (s and s.result) then
			seen = seen + 1
			if seen > limit and ready then return end
			-- Found auctions gone old are searched again only near the top (PREFETCH): the rest wait for a press, so the
			-- check does not go round the page for ever.
			local stale = s and s.found and ((#s.found == 0 and (s.lastFound or 0) > 0) or (Stale(s) and seen <= PREFETCH))
			if not (s and s.searching) and (not (s and s.found) or stale) then
				-- The pointer on a Buy button counts as a press about to come: the throttle is kept open for it.
				local quiet = GetTime() - lastPress >= IDLE and not hovering
				if ready and not quiet then
					if not aheadTimer then
						aheadTimer = true
						C_Timer.After(IDLE, Guard(function() aheadTimer = nil Ahead() end))
					end
					return
				end
				Search(deal, not ready, true)
				return
			end
		end
	end
	-- Nothing left to check, and the next press buys a commodity: it is searched last, so the server's search results
	-- are that item's when the press comes (Blizzard buys a commodity from its own search results on screen,
	-- Blizzard_AuctionHouseCommoditiesBuyFrame.lua:132; 2026-10-06: Wool Cloth presses after other items' searches never
	-- got a price). Each press logs the item searched last (/spookie ahprobe) to tell whether this matters.
	if nextDeal and IsCommodity(nextDeal) then
		local s = State(nextDeal)
		if ns.AuctionLive.LastSearched() ~= nextDeal.itemID and not s.recount and not s.priming and not s.primed then
			s.primed = true
			Recount(nextDeal, true)
		end
	end
end

-- The pointer on a Buy button (a row's or Buy next): no search ahead goes out while it is there (Ahead), so a click
-- finds the throttle open. Leaving counts as a press just made: the quiet lasts IDLE s more.
function Hover(on)
	hovering = on or nil
	if not on then lastPress = math.max(lastPress, GetTime()) end
end

--------------------------------------------------------------------------------
-- Purchases
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local PURCHASE_EVENTS = { "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR", "COMMODITY_PRICE_UPDATED",
	"COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" }
-- DROP_WINDOW: a drop this soon after a press, before any answer, is the press's message. QUEUE_WAIT: a purchase sent
-- while the throttle was closed that the client neither queued, sent, dropped nor answered within this many seconds
-- is taken as dropped (back for the next press) rather than waiting out BUY_TIMEOUT.
local DROP_WINDOW, QUEUE_WAIT = 1.5, 1

-- While a purchase is in flight the live search queue never forces a search past the throttle (Live.lua L.Hold).
local function Listen(on)
	for _, event in ipairs(PURCHASE_EVENTS) do
		if on and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) elseif not on then events:UnregisterEvent(event) end
	end
	if not on and next(lateBids) then events:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED") end
	ns.AuctionLive.Hold("deals", on)
	ns.AuctionLive.Pause("deals", on and true or false)
end

local function Done()
	if busy and busy.deal and state[busy.deal] then state[busy.deal].primed = nil end
	busy = nil
	Listen(false)
end

local function BagCount(itemID)
	local count = C_Item.GetItemCount and C_Item.GetItemCount(itemID)
	return type(count) == "number" and count or nil
end

-- A purchase that went through: the deal's and the visit's sums, and the item remembered for the merchant.
local function Record(deal, units, spent)
	local s = State(deal)
	local profit = deal.vendor * units - spent
	s.bought, s.units, s.spent, s.profit = s.bought + 1, s.units + units, s.spent + spent, s.profit + profit
	session.presses, session.units = session.presses + 1, session.units + units
	session.spent, session.profit, session.value = session.spent + spent, session.profit + profit, session.value + deal.vendor * units
	if ns.AuctionDealsVendor then ns.AuctionDealsVendor.Add(deal.itemID, units) end
end

-- Where purchases land, learned once from the first one: the bags (the count went up) or the mailbox.
local function Learn(itemID, before, units)
	if Store().dealsDelivery or not before then return end
	C_Timer.After(LEARN_DELAY, Guard(function()
		if Store().dealsDelivery then return end
		local now = BagCount(itemID)
		Store().dealsDelivery = (now and now >= before + units) and "bags" or "mail"
		Refresh()
	end))
end

-- A released or refused bid: if its purchase completes within LATE s after all, it counts.
local function Late(deal, auction)
	lateBids[auction.id] = { deal = deal, auction = auction }
	C_Timer.After(LATE, Guard(function()
		if lateBids[auction.id] then
			lateBids[auction.id] = nil
			if not busy then Listen(false) end
		end
	end))
end

local function LateBought(auctionID)
	local late = lateBids[auctionID]
	lateBids[auctionID] = nil
	Record(late.deal, late.auction.count, late.auction.total)
	if not busy then Listen(false) end
	Refresh()
end

-- A purchase message the client dropped: nothing was bought or refused. The auction (or the stackable's units) stays
-- for the next press, and the foot says press again (serverBusy). A bid that completes after all still counts (Late).
local function PutBack(b)
	Logged(b.log, "dropped", ("the server was busy, %s was not bought: press again."):format(DealName(b.deal)))
	if b.kind == "bid" then
		local s = State(b.deal)
		s.used[b.auction.id] = nil
		table.insert(s.found, 1, b.auction)
	else
		C_AuctionHouse.CancelCommoditiesPurchase()
	end
	serverBusy = GetTime()
	busy = nil
	Listen(false)
	if b.kind == "bid" then Late(b.deal, b.auction) end
	Refresh()
end

-- A purchase that will not finish on its own (the list was replaced, the AH closed, the server went quiet): a started
-- commodity purchase is cancelled; an unanswered bid still counts if it completes within LATE s.
local function Release()
	if not busy then return end
	local b = busy
	if b.kind == "commodity" then C_AuctionHouse.CancelCommoditiesPurchase() end
	Done()
	if b.kind == "bid" then Late(b.deal, b.auction) end
	if Refresh then Refresh() end
end

local function Watch(token)
	C_Timer.After(BUY_TIMEOUT, Guard(function()
		if busy ~= token then return end
		-- A commodity's quote may come late under the throttle: it keeps the old 10 s (review 0.63.1).
		if token.kind == "commodity" and not token.extended then
			token.extended = true
			C_Timer.After(10 - BUY_TIMEOUT, Guard(function()
				if busy == token then
					Logged(token.log, "no answer", ("no answer from the server to the purchase of %s (10 s)."):format(DealName(token.deal)))
					Release()
				end
			end))
			return
		end
		-- A bid the server never answered: the found list is taken as stale and searched again (no next stale bid).
		if token.kind == "bid" then
			Logged(token.log, "no answer", ("no answer from the server to the bid on %s (%d s)."):format(DealName(token.deal), BUY_TIMEOUT))
		end
		if token.kind == "bid" then
			local s = State(token.deal)
			s.misses, s.found, s.lastFound = 0, {}, math.max(1, s.lastFound or 0)
		end
		Release()
		Ahead()
	end))
end

-- Bought units leave a stackable's tiers (cheapest first); what is left is still offered (the gold ran out before).
local function Without(tiers, units)
	local left = {}
	for _, tier in ipairs(tiers) do
		local take = math.min(tier[2], units)
		units = units - take
		if tier[2] > take then left[#left + 1] = { tier[1], tier[2] - take } end
	end
	return left
end

-- What a bid on an auction offers. GetItemSearchResultInfo().buyoutAmount is the price of ONE item (Blizzard's sell
-- frame, Blizzard_AuctionHouseItemSellFrame.lua:325/440), and Blizzard's own Buyout button bids exactly that raw value
-- (Blizzard_AuctionHouseUtil.lua:134 -> Blizzard_AuctionHouseFrame.lua:859 -> :11 PlaceBid(auctionID, buyout)), also
-- for a stack. Gear is one item per auction, so it makes no difference there. For a stack of a non-stackable kind (a
-- quest page) the server might want the whole stack's price instead: a bid refused as too low on a stack switches to
-- the total for good (Store().dealsStackBid = "total", /spookie ahprobe says which). [SRC, live test pending]
local function BidAmount(auction)
	if auction.count > 1 and Store().dealsStackBid == "total" then return auction.total end
	return auction.bid or auction.total
end

-- A single item's bid ended. Refused: the auction is dropped (it sold, or was never ours to take) - unless the server
-- was only busy, or the gold fell short: then it stays for the next press.
local function BidDone(bought, code)
	local deal, auction, before = busy.deal, busy.auction, busy.before
	if bought then Logged(busy.log, "bought", ("bought %s."):format(DealName(deal)))
	else Logged(busy.log, "refused " .. ErrorName(code), ("the server refused %s: %s."):format(DealName(deal), ErrorName(code))) end
	local s = State(deal)
	Done()
	if bought then
		Record(deal, auction.count, auction.total)
		Learn(deal.itemID, before, auction.count)
		s.misses = 0
	else
		local E = Enum.AuctionHouseError or {}
		local tooLow = code ~= nil and (code == E.HigherBid or code == E.BidIncrement or code == E.MinBid)
		if tooLow and auction.count > 1 and Store().dealsStackBid ~= "total" then
			Store().dealsStackBid = "total" -- the per-item price was too low for a stack: the stack's price from now on
			s.used[auction.id] = nil
			table.insert(s.found, 1, auction)
		elseif code ~= nil and (code == E.IsBusy or code == E.DatabaseError or code == E.NotEnoughMoney) then
			if code == E.IsBusy then serverBusy = GetTime() end
			s.used[auction.id] = nil
			table.insert(s.found, 1, auction)
		else
			Late(deal, auction)
			s.misses = s.misses + 1
		end
	end
	-- Searched again by Ahead (which keeps quiet while the player presses on other deals): after MISSES refusals in a row
	-- (the found list is stale), or when the found auctions ran out - the search read the first page of its answer, so
	-- once more for the rest; an empty answer then ends the deal.
	-- The last found auction bought from an answer that held them all (s.full): the deal is done at once - Bought, its
	-- numbers what was bought (2026-10-09 in game: after a purchase the row still read the scan's count, as if more
	-- were there to buy, until a search for the rest came back).
	if s.misses >= MISSES then
		s.misses, s.found, s.lastFound = 0, {}, math.max(1, s.lastFound or 0)
	elseif #s.found == 0 and ((s.lastFound or 0) == 0 or (bought and s.full)) then
		s.result = s.bought > 0 and "bought" or "gone"
	end
	Refresh()
	Ahead()
end

events:SetScript("OnEvent", Guard(function(_, event, a, b)
	if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and lateBids[a] and not (busy and busy.kind == "bid" and busy.auction.id == a) then
		LateBought(a)
		return
	end
	if not busy then return end
	if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		-- The client dropped the purchase's message (the throttle was closed and its queue full).
		local b = busy
		if b.sentAt and GetTime() - b.sentAt <= DROP_WINDOW and not b.heard and (b.step == "pricing" or (b.kind == "bid" and b.step == "buying")) then PutBack(b) end
		return
	end
	if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" then
		busy.accepted = true -- the client took it: its answer will come
		return
	end
	busy.heard = true
	local deal = busy.deal
	if busy.kind == "bid" then
		if event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and a == busy.auction.id then
			BidDone(true)
		elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
			BidDone(false, a)
		end
		return
	end
	if event == "COMMODITY_PRICE_UPDATED" then
		if busy.step ~= "pricing" then return end -- a repeat after the confirm went out
		-- b: the total the server will charge now (repeats while the quote is open: Blizzard_AuctionHouseBuyDialog.lua
		-- :140-155). Still earning the minimum: bought; else cancelled, never bought, and the units recounted.
		local units = busy.units
		if b and deal.vendor * units - b >= MinProfit() then
			busy.total = b
			busy.step = "buying"
			C_AuctionHouse.ConfirmCommoditiesPurchase(deal.itemID, units)
		else
			Logged(busy.log, "price up", ("%s costs more now than a vendor pays: not bought."):format(DealName(deal)))
			State(deal).nowEach = b and b / math.max(1, units) or nil
			C_AuctionHouse.CancelCommoditiesPurchase()
			Done()
			Recount(deal)
		end
		Refresh()
	elseif event == "COMMODITY_PRICE_UNAVAILABLE" or event == "COMMODITY_PURCHASE_FAILED" or event == "AUCTION_HOUSE_SHOW_ERROR" then
		-- Usually some units sold: count what is still cheap and offer that.
		Logged(busy.log, "refused " .. event .. (event == "AUCTION_HOUSE_SHOW_ERROR" and (" " .. ErrorName(a)) or ""),
			("the server did not sell %s (%s): counting what is still cheap."):format(DealName(deal), event))
		Done()
		Recount(deal)
		Refresh()
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		local s = State(deal)
		Logged(busy.log, "bought", ("bought %d x %s."):format(busy.units, DealName(deal)))
		local units, total, full, before = busy.units, busy.total or busy.cost, busy.full, busy.before
		local tiers = Tiers(deal, s)
		Done()
		Record(deal, units, total)
		Learn(deal.itemID, before, units)
		s.offer = Without(tiers, units)
		if full or select(5, Numbers(deal)) == 0 then s.result = "bought" end
		Refresh()
		Ahead()
	end
end))

-- A press: Buy next (target nil) or a row's own Buy. A hardware event - every protected call starts from here.
local function Press(target)
	-- The first-run introduction covers the page (UI/Hook.lua): a press (Buy next, its key) only closes it, so Space
	-- never buys a row the player cannot see.
	if ns.Hook and page and ns.Hook.IsShown(page) then
		ns.Hook.Close(page, "dismiss")
		return
	end
	if busy then return end
	-- one purchase in flight across the house: the crates tab's Buy (Professions/Crates.lua) has one out
	if ns.RecipesCrates and ns.RecipesCrates.Buying and ns.RecipesCrates.Buying() then return end
	if BagsFull() then Refresh() return end
	-- Any press is the player at work: no search ahead goes out for IDLE s, so the throttle is open for the next one.
	lastPress = GetTime()
	local deal = target
	if deal then
		local s = State(deal)
		if s.result then
			-- A finished row starts over: searched (or priced) again - listings change.
			s.result, s.nowEach = nil, nil
			s.asked = GetTime()
			if IsCommodity(deal) then s.offer = nil Recount(deal) else Search(deal, true) end
			Refresh()
			return
		end
		if not IsCommodity(deal) and (not s.found or Stale(s)) then
			-- Its auctions are not known yet: this press finds them (a bid needs an auctionID, which only an item search
			-- gives). The deal is then what Buy next takes (Refresh: marked), so the next press - the row's Buy or the
			-- key - buys at once.
			s.asked = GetTime()
			Search(deal, true)
			Refresh()
			return
		end
	else
		if AskedSearching() then Refresh() return end
		deal = NextDeal()
		if not deal then Ahead() Refresh() return end
	end
	local kind, x, y, full = Ready(deal)
	if not kind then Refresh() return end
	-- No throttle check before a purchase (0.83.0 had one: a press while the quick check's search was out did nothing
	-- at all - "the first press does nothing, the second buys", 2026-10-09). Blizzard's buy frames never check it
	-- (only its sell frame does, Blizzard_AuctionHouseSellFrame.lua:487): the client queues a throttled message
	-- (AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED). One it drops (..._DROPPED) or the server refuses as busy (IsBusy) puts
	-- the auction back for the next press (events below).
	serverBusy = nil
	local throttled = not C_AuctionHouse.IsThrottledMessageSystemReady()
	local s = State(deal)
	s.asked = nil
	if kind == "commodity" then
		busy = { deal = deal, kind = "commodity", units = x, cost = y, full = full, step = "pricing", before = BagCount(deal.itemID),
			log = LogPress(deal, nil, x, y), sentAt = GetTime() }
		Listen(true)
		Watch(busy)
		C_AuctionHouse.StartCommoditiesPurchase(deal.itemID, x)
	else
		for i, auction in ipairs(s.found) do
			if auction == x then table.remove(s.found, i) break end
		end
		s.used[x.id] = true
		busy = { deal = deal, kind = "bid", auction = x, step = "buying", before = BagCount(deal.itemID), log = LogPress(deal, x), sentAt = GetTime() }
		Listen(true)
		Watch(busy)
		C_AuctionHouse.PlaceBid(x.id, BidAmount(x))
	end
	if throttled then
		local token = busy
		token.throttled = true
		C_Timer.After(QUEUE_WAIT, Guard(function()
			if busy == token and not token.accepted and not token.heard then PutBack(token) end
		end))
	end
	Refresh()
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local function ItemName(deal)
	return C_Item.GetItemInfo(deal.link or deal.itemID) or C_Item.GetItemInfo(deal.itemID) or ("item " .. deal.itemID)
end

-- "16 x Rough Bronze Leggings for 1g 44s 00c  profit 62c" (what a press buys).
local function Describe(deal, units, cost, profit)
	local _, _, quality = C_Item.GetItemInfo(deal.itemID)
	local hex = quality and select(4, C_Item.GetItemQualityColor(quality))
	local color = type(hex) == "string" and ("|c" .. hex) or "|cffffffff"
	return ("%d x %s%s|r for %s  |cffffd100profit|r %s"):format(units, color, ItemName(deal), Coin(cost), Coin(profit, GREEN))
end

local function NextText(deal)
	local kind, x, y = Ready(deal)
	if kind == "commodity" then return Describe(deal, x, y, deal.vendor * x - y) end
	if kind == "item" then return Describe(deal, x.count, x.total, x.profit) end
	return ""
end

-- Presses still open over the page: the summary's "~N presses" and "Bought 37 / N".
local function Totals()
	local open, profit, presses = 0, 0, 0
	for _, deal in ipairs(order) do
		local s = state[deal]
		if not (s and s.result) then
			local _, _, earn, _, n = Numbers(deal)
			if n > 0 then open, profit, presses = open + 1, profit + earn, presses + n end
		end
	end
	return open, profit, presses
end

-- The quick check's progress after the scan's time: "Scanned 05:39 · checked 34 / 60" (item deals with an answer).
local stampBase = ""
local function UpdateStamp()
	if not stamp then return end
	local checked, total = 0, 0
	for _, deal in ipairs(order) do
		if not IsCommodity(deal) then
			total = total + 1
			local s = state[deal]
			if s and (s.result or (s.found and not Stale(s))) then checked = checked + 1 end
		end
	end
	-- Two short lines (0.99.114, the user 2026-11-15: "..." ran into "Scanned 14 Nov, 23:01 · checked 0 /
	-- 495" on one line): the scan's time, then the check's count under it.
	if total == 0 or stampBase == "" then stamp:SetText(stampBase) return end
	stamp:SetText(stampBase .. "\n" .. (checked >= total and "all checked" or ("checked %d / %d"):format(checked, total)))
end

local function UpdateSummary()
	if not summary then return end
	UpdateStamp()
	local open, profit, presses = Totals()
	if session.presses > 0 then
		summary:SetText(("|cffffd100Bought|r %s%d / %d|r     |cffffd100Profit so far|r %s"):format(WHITE, session.presses, session.presses + presses, Coin(session.profit, GREEN)))
	else
		summary:SetText(("%s%d|r |cffffd100deal%s|r     |cffffd100Profit|r %s     %s~%d press%s|r"):format(WHITE, open, open == 1 and "" or "s",
			Coin(profit), GREY, presses, presses == 1 and "" or "es"))
	end
end

local function SetSpinner(on)
	if on and not buySpinner:IsShown() then
		buySpinner:SetAlpha(0)
		buySpinner:Show()
		Motion.Run(buySpinner, "fade", 0.12, 0, function(p) buySpinner:SetAlpha(p) end)
	elseif not on then
		Motion.Stop(buySpinner, "fade")
		buySpinner:Hide()
	end
end

-- The foot strip: bags, what the next press buys, Buy next.
local function UpdateFoot()
	if not buyNext then return end
	if Store().dealsDelivery == "mail" then
		footBags:SetText("To your mailbox")
		footBags:SetTextColor(DISABLED_FONT_COLOR:GetRGB())
	else
		local free = FreeSlots()
		footBags:SetText(free == 0 and "Bags full" or ("Bags %d free"):format(free))
		if free == 0 then footBags:SetTextColor(RED_FONT_COLOR:GetRGB()) else footBags:SetTextColor(DISABLED_FONT_COLOR:GetRGB()) end
	end
	local label, enabled, text, spin = "Buy next", false, "", false
	if busy then
		label, spin = "", true
		local b = busy
		if b.kind == "bid" then text = Describe(b.deal, b.auction.count, b.auction.total, b.auction.profit)
		else text = Describe(b.deal, b.units, b.total or b.cost, b.deal.vendor * b.units - (b.total or b.cost)) end
	elseif BagsFull() then
		label, text = "Bags full", "Make room in your bags to go on."
	elseif AskedSearching() then
		-- A pressed row's search: say whose, and that the next press buys it.
		text = ("Finding auctions of %s... the next press buys it."):format(ItemName(AskedSearching()))
	elseif marked then
		enabled, text = true, NextText(marked)
		if serverBusy and GetTime() - serverBusy < BUSY_NOTE then text = "|cffffd100Server busy, press again:|r " .. text end
	else
		local waiting = searchOut ~= nil
		for _, deal in ipairs(order) do
			local s = state[deal]
			if s and (s.searching or s.recount) then waiting = true end
		end
		if waiting then text = "Finding auctions..."
		elseif session.units > 0 then
			text = Store().dealsDelivery == "mail" and "All bought. Take them from a mailbox and sell them at any vendor."
				or "All bought. Sell them at any vendor: the merchant window has Sell deals."
		elseif #order > 0 then
			text = "Nothing left you can afford."
		end
	end
	buyNext:SetText(label)
	buyNext:SetEnabled(enabled)
	SetSpinner(spin)
	footNext:SetText(text)
	if GameTooltip:IsOwned(buyNext) and buyNext.tip then buyNext.tip(buyNext) end
end

function Refresh()
	if not page then return end
	marked = (not busy) and NextDeal() or nil
	if view and list then list:ForEachFrame(function(row) if row.Update then row:Update() end end) end
	-- The mark moved on (a purchase, a row gone): it slides from the row it left (docs/DESIGN.md "Highlights slide").
	if marked and lastMarked and marked ~= lastMarked and view and list then
		local from, to
		for i, deal in ipairs(order) do
			if deal == lastMarked then from = i end
			if deal == marked then to = i end
		end
		local rows = from and to and math.max(-MARK_ROWS, math.min(MARK_ROWS, to - from)) or 0
		if rows ~= 0 then
			list:ForEachFrame(function(row)
				if row.deal ~= marked or not row.select then return end
				Motion.Run(row, "slide", MARK_SLIDE, 0, function(p)
					local y = rows * ROW * (1 - p)
					row.select:ClearAllPoints()
					row.select:SetPoint("TOPLEFT", 0, y)
					row.select:SetPoint("BOTTOMRIGHT", 0, y)
				end)
			end)
		end
	end
	if marked then lastMarked = marked end
	UpdateSummary()
	UpdateFoot()
end

-- The row's last column: Buy (a disabled Buy with Blizzard's spinner while its purchase or a search it asked for
-- waits), Confirm, or a result as text that a press starts over: Bought (a tick), Sold (grey), Price up (orange),
-- Retry; "No gold" while the gold does not reach.
local RESULT = { bought = "Bought", gone = "Sold", priceup = "Price up", failed = "Retry" }
local ORANGE = { 1, 0.5, 0.25 }
local function ResultColor(result)
	if result == "gone" then return DISABLED_FONT_COLOR:GetRGB() end
	if result == "priceup" or result == "failed" or result == "short" then return ORANGE[1], ORANGE[2], ORANGE[3] end
	return 1, 1, 1
end

local function DealTooltip(owner)
	local deal = owner:GetParent().deal
	if not deal then return end
	local s = state[deal]
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	local grey = DISABLED_FONT_COLOR
	local name = ItemName(deal)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	if s and s.result == "bought" then
		GameTooltip:AddLine(("Bought %d %s"):format(s.units, name), 1, 1, 1)
		GameTooltip:AddDoubleLine("Paid", Coin(s.spent), r, g, b, 1, 1, 1)
		GameTooltip:AddDoubleLine("Vendor pays", Coin(s.spent + s.profit), r, g, b, 1, 1, 1)
		GameTooltip:AddLine(ns.Auction.HintLine({ { "left", "search again" } }), ns.Auction.HINT_GREY, ns.Auction.HINT_GREY, ns.Auction.HINT_GREY)
		GameTooltip:Show()
		return
	end
	if s and (s.result == "gone" or s.result == "priceup" or s.result == "failed") then
		GameTooltip:AddLine(name, 1, 1, 1)
		if s.result == "gone" then GameTooltip:AddLine("Someone bought it first.", grey:GetRGB())
		elseif s.result == "failed" then GameTooltip:AddLine("The server did not answer.", RED_FONT_COLOR:GetRGB())
		else
			if s.nowEach then GameTooltip:AddDoubleLine("Now", Coin(s.nowEach) .. " each", r, g, b, 1, 1, 1) end
			GameTooltip:AddDoubleLine("Vendor pays", Coin(deal.vendor) .. " each", r, g, b, 1, 1, 1)
			GameTooltip:AddLine("Over the vendor price: not bought", ORANGE[1], ORANGE[2], ORANGE[3])
		end
		GameTooltip:AddLine(ns.Auction.HintLine({ { "left", "search again" } }), ns.Auction.HINT_GREY, ns.Auction.HINT_GREY, ns.Auction.HINT_GREY)
		GameTooltip:Show()
		return
	end
	local kind, x, y = Ready(deal)
	local units, cost
	if kind == "commodity" then units, cost = x, y
	elseif kind == "item" then units, cost = x.count, x.total
	else units, cost = select(1, Numbers(deal)), select(2, Numbers(deal)) end
	GameTooltip:AddLine(("Buy %s%s"):format(units > 1 and (units .. " ") or "", name), 1, 1, 1)
	GameTooltip:AddDoubleLine("Total", Coin(cost), r, g, b, 1, 1, 1)
	GameTooltip:AddDoubleLine("Vendor pays", Coin(deal.vendor * units), r, g, b, 1, 1, 1)
	local _, _, _, _, presses = Numbers(deal)
	if not IsCommodity(deal) and presses > 1 then GameTooltip:AddLine(("One auction per click, %d left"):format(presses), grey:GetRGB()) end
	if Short(deal) then GameTooltip:AddLine("Not enough gold.", ORANGE[1], ORANGE[2], ORANGE[3])
	elseif busy and busy.deal ~= deal then GameTooltip:AddLine("Another purchase is under way.", grey:GetRGB())
	elseif s and (s.searching or s.recount) then GameTooltip:AddLine("Finding its auctions...", grey:GetRGB())
	else GameTooltip:AddLine(ns.Auction.HintLine({ { "left", "buy" } }), ns.Auction.HINT_GREY, ns.Auction.HINT_GREY, ns.Auction.HINT_GREY) end
	GameTooltip:Show()
end

-- The list's columns in AH units (docs/mockups/ah-overhaul.html spec "Deals"): Item 8-322, Price 322-402, Vendor
-- 402-480, Each 480-552, Per buy 552-634, Total 634-708, Buy 708-769. A row starts at x 8, so its own x is the AH's
-- less 8. Money right-aligned 8 inside its column, as Blizzard's Buyout Price; the count right-aligned at x 314; the
-- icon 14 in Blizzard's small icon border at x 14, the name from x 34; Buy a red button 52 x 18 at x 713.
local ROW_LEFT = 8
-- The page (Tabs.lua) starts at AH x 4, y 24; the header band is centred on y 50, its first item at x 66; the list
-- from x 4, y 74.
local PAGE_X, PAGE_Y, BAND_LEFT, BAND_MID, LIST_LEFT, LIST_TOP = 4, 24, 66, 50, 4, 74
local HEADERS = { { "Item", 8, 322 }, { "Price", 322, 402 }, { "Vendor", 402, 480 }, { "Each", 480, 552, "each" },
	{ "Per buy", 552, 634, "buy" }, { "Total", 634, 708, "total" }, { "", 708, 769 } }
local COLUMNS = { price = 394 - ROW_LEFT, vendor = 472 - ROW_LEFT, each = 544 - ROW_LEFT, perBuy = 626 - ROW_LEFT, total = 700 - ROW_LEFT }
local ICON_LEFT, NAME_LEFT, TIMES_RIGHT, BUY_LEFT, BUY_WIDTH, BUY_HEIGHT = 14 - ROW_LEFT, 34 - ROW_LEFT, 314 - ROW_LEFT, 713 - ROW_LEFT, 52, 18
local FADE_IN = 0.12
local SELECT_ALPHA = 0.8 -- Blizzard's row select on the next deal (the mockup's .sel)

local function BuildRow(row)
	row:SetHeight(ROW)
	-- Blizzard's item list row (Blizzard_AuctionHouseItemList.xml AuctionHouseItemListLineTemplate): the stripes
	-- auctionhouse-rowstripe-1 / -2 by turns, the row highlight on hover (ADD), the row select (ADD) on the deal Buy
	-- next takes.
	row.stripe = row:CreateTexture(nil, "BACKGROUND")
	row.stripe:SetAllPoints()
	row.stripe:SetAtlas("auctionhouse-rowstripe-1")
	row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
	row.highlight:SetAllPoints()
	row.highlight:SetAtlas("auctionhouse-ui-row-highlight")
	row.highlight:SetBlendMode("ADD")
	row.select = row:CreateTexture(nil, "OVERLAY")
	row.select:SetAllPoints()
	row.select:SetAtlas("auctionhouse-ui-row-select")
	row.select:SetBlendMode("ADD")
	row.select:SetAlpha(SELECT_ALPHA)
	row.select:Hide()
	-- Blizzard's item cell (AuctionHouseTableCellItemDisplayTemplate): the icon 14, its small border 16 over it.
	row.icon = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.icon:SetSize(14, 14)
	row.icon:SetPoint("LEFT", ICON_LEFT, 0)
	row.iconBorder = row:CreateTexture(nil, "BACKGROUND", nil, 2)
	row.iconBorder:SetAtlas("auctionhouse-itemicon-small-border")
	row.iconBorder:SetSize(16, 16)
	row.iconBorder:SetPoint("CENTER", row.icon)
	-- Number14FontWhite: the font of Blizzard's own AH lists (Blizzard_AuctionHouseTableBuilder.xml).
	row.name = row:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
	row.name:SetPoint("LEFT", row, "LEFT", NAME_LEFT, 0)
	row.name:SetWidth(TIMES_RIGHT - NAME_LEFT - 44)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.times = row:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	row.times:SetPoint("RIGHT", row, "LEFT", TIMES_RIGHT, 0)
	row.times:SetJustifyH("RIGHT")
	for key, right in pairs(COLUMNS) do
		local text = row:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
		text:SetPoint("RIGHT", row, "LEFT", right, 0)
		text:SetJustifyH("RIGHT")
		row[key] = text
	end
	row.buy = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.buy:SetSize(BUY_WIDTH, BUY_HEIGHT)
	row.buy:SetNormalFontObject("GameFontNormalSmall")
	row.buy:SetHighlightFontObject("GameFontHighlightSmall")
	row.buy:SetDisabledFontObject("GameFontDisableSmall")
	row.buy:SetPoint("LEFT", row, "LEFT", BUY_LEFT, 0)
	row.buy:SetScript("OnClick", Guard(function(self) Press(self:GetParent().deal) end))
	row.buy:SetScript("OnEnter", Guard(function(self) Hover(true) DealTooltip(self) end))
	row.buy:SetScript("OnLeave", function() Hover(false) GameTooltip:Hide() end)
	row.buy:SetMotionScriptsWhileDisabled(true)
	-- Waiting for the server: Blizzard's spinner on the disabled button, in place of its label.
	row.spinner = CreateFrame("Frame", nil, row.buy, "SpinnerTemplate")
	row.spinner:SetSize(14, 14)
	row.spinner:SetPoint("CENTER")
	row.spinner:SetFrameLevel(row.buy:GetFrameLevel() + 2)
	row.spinner:Hide()
	-- A result as text in the button's column, pressable (a press starts over).
	row.status = CreateFrame("Button", nil, row)
	row.status:SetSize(BUY_WIDTH + 10, 22)
	row.status:SetPoint("LEFT", row, "LEFT", BUY_LEFT - 5, 0)
	row.status.text = row.status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.status.tick = row.status:CreateTexture(nil, "OVERLAY")
	row.status.tick:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
	row.status.tick:SetSize(14, 14)
	row.status.tick:SetPoint("RIGHT", row.status.text, "LEFT", -1, 0)
	row.status:SetScript("OnClick", Guard(function(self) Press(self:GetParent().deal) end))
	row.status:SetScript("OnEnter", Guard(function(self)
		self.text:SetTextColor(1, 1, 1)
		DealTooltip(self)
	end))
	row.status:SetScript("OnLeave", function(self)
		local s = self:GetParent().deal and state[self:GetParent().deal]
		self.text:SetTextColor(ResultColor(s and s.result or (Short(self:GetParent().deal) and "short")))
		GameTooltip:Hide()
	end)
	row.status:Hide()
	row:SetScript("OnEnter", function(self)
		if not self.deal then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink(self.deal.link or ("item:" .. self.deal.itemID))
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	function row:Update()
		local deal = self.deal
		if not deal then return end
		local s = state[deal]
		local result = s and s.result
		local short = not result and Short(deal)
		local mine = busy and busy.deal == deal
		local waiting = mine or (s and s.urgent and (s.searching or s.recount)) and true or false
		local checking = not result and not waiting and s and (s.searching or s.recount) and not (s.found and #s.found > 0 and not Stale(s))
		local shownAs = result or (short and "short") or (waiting and "wait") or (checking and "checking") or "open"
		local changed = self.shownDeal == deal and self.shownAs ~= shownAs
		self.shownDeal, self.shownAs = deal, shownAs
		local status = self.status
		local asText = result ~= nil or short or checking
		self.buy:SetShown(not asText)
		status:SetShown(asText)
		if asText then
			status.text:SetText(result and RESULT[result] or checking and "Checking" or "No gold")
			status.text:SetTextColor(ResultColor(result or (checking and "gone") or "short"))
			status.text:ClearAllPoints()
			status.text:SetPoint("CENTER", result == "bought" and 8 or 0, 0)
			status.tick:SetShown(result == "bought")
			if changed then Motion.Run(status, "fade", FADE_IN, 0, function(p) status:SetAlpha(p) end) else status:SetAlpha(1) end
		else
			self.buy:SetText(waiting and "" or "Buy")
			self.buy:SetEnabled(not waiting and (not busy or mine) and not BagsFull())
			if waiting and not self.spinner:IsShown() then
				self.spinner:SetAlpha(0)
				self.spinner:Show()
				Motion.Run(self.spinner, "fade", FADE_IN, 0, function(p) self.spinner:SetAlpha(p) end)
			elseif not waiting then
				Motion.Stop(self.spinner, "fade")
				self.spinner:Hide()
			end
		end
		self.select:SetShown(marked == deal)
		if GameTooltip:IsOwned(self.buy) and self.buy:IsShown() then DealTooltip(self.buy) end
		if GameTooltip:IsOwned(status) and status:IsShown() then DealTooltip(status) end
		-- The numbers: what is still open, live once searched; a finished row keeps what it bought, in grey.
		local faded = result ~= nil
		local units, cost, profit, best
		if result == "bought" or (faded and s.units > 0) then
			units, cost, profit, best = s.units, s.spent, s.profit, nil
		else
			units, cost, profit, best = Numbers(deal)
			-- The scan's numbers only for a deal nothing is known about yet. Once searched or bought from, an empty deal
			-- reads empty, never the scan's count again (2026-10-09: bought auctions stayed on the row, as if there were
			-- more to buy).
			if units == 0 and not (s and (s.found or s.offer or s.bought > 0)) then units, cost, profit, best = deal.count, deal.buyout, deal.profit, nil end
		end
		local flat = faded and GREY or nil
		local nr, ng, nb = unpack(self.nameColor or { 1, 1, 1 })
		if faded then nr, ng, nb = DISABLED_FONT_COLOR:GetRGB() end
		self.name:SetTextColor(nr, ng, nb)
		self.times:SetText(units > 0 and ("x" .. units) or "")
		-- The money columns are 72-82 wide: two coin units at most (P.CompactCopper, as Sell's list), so "12g 34s 56c"
		-- no longer runs into the next column (sweep 2026-11-15); the tooltip keeps the exact sums.
		local Short = ns.AuctionPrices.CompactCopper
		self.price:SetText(units > 0 and Coin(Short(cost / units), nil, flat) or "")
		self.vendor:SetText(Coin(Short(deal.vendor), nil, flat))
		self.each:SetText(units > 0 and Coin(Short(profit / units), GREEN, flat) or "")
		self.perBuy:SetText(best and Coin(Short(best), GREEN, flat) or "")
		self.total:SetText(Coin(Short(profit), GREEN, flat))
		self.icon:SetAlpha(faded and 0.45 or 1)
		self.stripe:SetAtlas((deal.row or deal.index or 0) % 2 == 1 and "auctionhouse-rowstripe-1" or "auctionhouse-rowstripe-2")
	end
	row.built = true
end

local function InitRow(row, deal)
	if not row.built then BuildRow(row) end
	row.deal = deal
	-- A recycled row: a slide still running on it stops, its select sits on its own row.
	Motion.Stop(row, "slide")
	row.select:ClearAllPoints()
	row.select:SetAllPoints()
	-- An item the client has not loaded yet: no name (never "item 4349", 0.35.0 in game) until its info arrives.
	local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(deal.link or deal.itemID)
	row.icon:SetTexture(icon or C_Item.GetItemIconByID(deal.itemID))
	row.name:SetText(name or "")
	local r, g, b = 1, 1, 1
	if quality then r, g, b = C_Item.GetItemQualityColor(quality) end
	row.nameColor = { r or 1, g or 1, b or 1 }
	row:Update()
end

-- Rows whose item was not cached when drawn get their name, colour and icon when the item's info arrives.
local names = CreateFrame("Frame")
names:SetScript("OnEvent", Guard(function(_, _, itemID)
	if not (view and list) then return end
	list:ForEachFrame(function(row)
		if row.deal and row.deal.itemID == itemID then InitRow(row, row.deal) end
	end)
end))

-- Bags and gold change what Buy next can do.
local watch = CreateFrame("Frame")
watch:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then ClearOverrideBindings(watch) return end -- still allowed as combat starts
	if event == "PLAYER_REGEN_ENABLED" then
		if pageOn and DB().dealsKey ~= "none" then SetOverrideBindingClick(watch, true, DB().dealsKey or "SPACE", BUY_NEXT_NAME, "LeftButton") end
		return
	end
	Refresh()
	Ahead()
end))

-- The buy key, while the page is open; never in combat (Sell.lua's Bind, review 0.32).
local function Bind(on)
	if InCombatLockdown() then return end
	if on and DB().dealsKey ~= "none" then
		SetOverrideBindingClick(watch, true, DB().dealsKey or "SPACE", BUY_NEXT_NAME, "LeftButton")
	else
		ClearOverrideBindings(watch)
	end
end

-- "1 Oct", without date()'s leading zero.
local function Day(at) return (date("%d %b", at):gsub("^0", "")) end

local function UpdateScan()
	if not scanButton then return end
	local S = ns.AuctionScan
	scanButton:SetText(ns.Auction.ScanText and ns.Auction.ScanText() or "Scan")
	scanButton:SetEnabled(S.state == "idle" and S.Cooldown() == 0)
end

-- On every show of the page (Tabs.lua) and after a scan. A new list (another scan's: Scan.lua saves a new table)
-- releases a purchase on the old list's rows; showing the same list again (a tab switch and back) leaves a purchase
-- or an open quote alone and keeps rows in place.
local function Fill()
	local found, at = ns.AuctionScan.Deals()
	local same = found == deals
	if not same then Release() end
	if not page then return end
	deals = found
	-- The same list again keeps its rows in place while buying; otherwise sorted afresh (the minimum profit may have changed).
	if not same or #order == 0 or (session.presses == 0 and not busy) then Order() end
	local today = at and ns.AuctionPrices.Day(at) == ns.AuctionPrices.Day(GetServerTime())
	local none = #order == 0
	if not at then stampBase = ""
	elseif today then stampBase = "Scanned " .. date("%H:%M", at)
	else stampBase = "Scanned " .. Day(at) .. date(", %H:%M", at) end
	stamp:SetText(stampBase)
	-- The empty state (docs/mockups/ah-v3-deals-empty.png), the pattern Prices shares: a gold line, a grey line, Scan.
	empty:SetText(today and "No deals in today's scan" or "No scan today")
	empty:SetShown(none)
	emptyWhy:SetShown(none)
	emptyScan:SetShown(none)
	summary:SetShown(not none or session.presses > 0)
	for _, header in ipairs(headers) do
		local on = header.sort and header.sort == (DB().dealsSort or "buy")
		header.Arrow:SetShown(on and true or false)
	end
	local provider = CreateDataProvider(order)
	view:SetDataProvider(provider, same and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil)
	pageOn = true
	if C_EventUtils.IsEventValid("GET_ITEM_INFO_RECEIVED") then names:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
		if C_EventUtils.IsEventValid(event) then watch:RegisterEvent(event) end
	end
	Bind(true)
	UpdateScan()
	Refresh()
	Ahead()
end

local function SetSort(sort)
	local db = ns.Auction.db
	if db then db.dealsSort = sort end
	Order()
	Fill()
end

local function BuyNextTooltip(self)
	ns.Auction.TipBeside(self) -- above the button it covered the last rows' prices (sweep 2026-11-15)
	GameTooltip:AddLine("Buy next")
	GameTooltip:AddLine("Buys at once, with no confirm dialog: one auction of gear, or every cheap unit of a stackable.", 1, 1, 1, true)
	GameTooltip:AddLine("The game needs a key press or click for each purchase.", DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true)
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	local key = DB().dealsKey
	if key and key ~= "none" then GameTooltip:AddDoubleLine("Key", GetBindingText and GetBindingText(key) or key, r, g, b, 1, 1, 1) end
	local _, _, presses = Totals()
	GameTooltip:AddDoubleLine("Presses left", "~" .. presses, r, g, b, 1, 1, 1)
	GameTooltip:Show()
end

local function Build(frame)
	page = frame
	-- The header band, centred on y 50 (docs/mockups/ah-overhaul.html grid; the page starts at AH x 4, y 24): "187
	-- deals   Profit 76s 76c   ~412 presses" (while buying: "Bought 37 / 200   Profit so far 7g 40s") from x 66; the
	-- scan's time right-aligned to x 606; the page's own Scan button 140 x 22 at x 614 (the i at 759-791 is Tabs.lua's).
	-- Text on the page's text layer, over the window background (Tabs.lua LevelPlates).
	local band = frame.textLayer or frame
	summary = band:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	summary:SetPoint("LEFT", frame, "TOPLEFT", BAND_LEFT - PAGE_X, -(BAND_MID - PAGE_Y))
	scanButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	scanButton:SetSize(140, 22)
	scanButton:SetPoint("LEFT", frame, "TOPLEFT", 614 - PAGE_X, -(BAND_MID - PAGE_Y))
	scanButton:SetScript("OnClick", Guard(function() ns.Auction.StartScan() UpdateScan() end))
	scanButton:SetMotionScriptsWhileDisabled(true)
	-- The scan's time and the check's count: two small lines right-aligned to x 606 (UpdateStamp). The summary ends 12
	-- before them and never wraps: no long count runs into them (0.99.114).
	stamp = band:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	stamp:SetPoint("RIGHT", frame, "TOPLEFT", 606 - PAGE_X, -(BAND_MID - PAGE_Y))
	stamp:SetJustifyH("RIGHT")
	summary:SetPoint("RIGHT", stamp, "LEFT", -12, 0)
	summary:SetJustifyH("LEFT")
	summary:SetWordWrap(false)
	local ticker, aheadTick, lastOld = 0, 0, 0
	frame:SetScript("OnUpdate", Guard(function(_, elapsed)
		-- The Scan button's countdown and progress (twice a second, every frame while a scan runs).
		ticker = ticker + elapsed
		if ns.AuctionScan.state ~= "idle" or ticker >= 0.5 then ticker = 0 UpdateScan() end
		-- Found auctions go old (FRESH) with no event to say so: every 2 s the check looks again.
		aheadTick = aheadTick + elapsed
		if aheadTick >= 2 then
			aheadTick = 0
			if pageOn and Ahead then
				Ahead()
				-- Redrawn only when a row went old (a redraw resets an open tooltip).
				local old = 0
				for _, deal in ipairs(order) do local s = state[deal] if s and Stale(s) then old = old + 1 end end
				if old ~= lastOld then lastOld = old Refresh() end
			end
		end
	end))
	-- The list in Blizzard's item list look (Blizzard_AuctionHouseItemList.xml AuctionHouseItemListTemplate, as its
	-- All Auctions list): x 4-795 from y 74. The header row on top; the inset (InsetFrameTemplate's nine-slice) from 19
	-- under it, filled with Blizzard's list background (auctionhouse-background-index); the rows 6 under the headers,
	-- as wide as them (to x 769); Blizzard's MinimalScrollBar in the grey strip 9 to their right.
	local area = CreateFrame("Frame", nil, frame)
	area:SetPoint("TOPLEFT", frame, "TOPLEFT", LIST_LEFT - PAGE_X, -(LIST_TOP - PAGE_Y))
	area:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 0)
	local inset = CreateFrame("Frame", nil, area, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 0, -19)
	inset:SetPoint("BOTTOMRIGHT")
	if inset.Bg then inset.Bg:Hide() end
	local background = inset:CreateTexture(nil, "BACKGROUND", nil, -6)
	background:SetAtlas("auctionhouse-background-index")
	background:SetPoint("TOPLEFT", 3, -3)
	background:SetPoint("BOTTOMRIGHT", -3, 3)
	frame.inset = area
	-- Column headers: Blizzard's own AH header button (Blizzard_AuctionHouseTableBuilder.xml:203, 19 high), its text
	-- left as Blizzard has it. Each, Per buy and Total sort the page (descending, Blizzard's arrow on the active one).
	for _, s in ipairs(HEADERS) do
		local label, left, right, sort = s[1], s[2], s[3], s[4]
		local header = CreateFrame("Button", nil, area, "AuctionHouseTableHeaderStringTemplate")
		header:SetPoint("TOPLEFT", area, "TOPLEFT", left - LIST_LEFT, -1)
		header:SetSize(right - left, 19)
		header:SetText(label)
		header.sort = sort
		header:SetEnabled(sort ~= nil)
		if sort then header:SetScript("OnClick", Guard(function() SetSort(sort) end)) end
		header.Arrow:Hide()
		header.Arrow:SetTexCoord(0, 1, 0, 1)
		headers[#headers + 1] = header
	end
	list = CreateFrame("Frame", nil, area, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", area, "TOPLEFT", ROW_LEFT - LIST_LEFT, -(1 + 19 + 6))
	list:SetPoint("RIGHT", area, "LEFT", 769 - LIST_LEFT, 0)
	list:SetPoint("BOTTOM", area, "BOTTOM", 0, 3)
	local bar = CreateFrame("EventFrame", nil, area, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 9, 0)
	bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 9, 4)
	view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW)
	view:SetElementInitializer("Button", Guard(InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, bar, view)
	empty = inset:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	empty:SetPoint("CENTER", 0, 20)
	emptyWhy = inset:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	emptyWhy:SetPoint("TOP", empty, "BOTTOM", 0, -6)
	emptyWhy:SetText("Auctions that cost less than a vendor pays show here after a scan.")
	emptyWhy:SetTextColor(0.78, 0.78, 0.78)
	emptyScan = CreateFrame("Button", nil, inset, "UIPanelButtonTemplate")
	emptyScan:SetSize(96, 22)
	emptyScan:SetPoint("TOP", emptyWhy, "BOTTOM", 0, -12)
	emptyScan:SetText("Scan")
	emptyScan:SetScript("OnClick", Guard(function() ns.Auction.StartScan() UpdateScan() end))
	-- The foot (Blizzard's bottom bar, where it keeps its own Cancel Auction / Buy Now): bags from x 180, what the next
	-- press buys right-aligned to x 631, Buy next 158 x 22 at x 639-797, y 511-533.
	local foot = frame.foot
	local footText = foot.textLayer or foot
	footBags = footText:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	footBags:SetPoint("LEFT", AuctionHouseFrame, "BOTTOMLEFT", 180, 538 - 522)
	buyNext = CreateFrame("Button", BUY_NEXT_NAME, foot, "UIPanelButtonTemplate")
	buyNext:SetSize(158, 22)
	buyNext:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -3, 538 - 533)
	buyNext:SetScript("OnClick", Guard(function() Press(nil) end))
	buyNext:SetScript("OnEnter", Guard(function(self) Hover(true) BuyNextTooltip(self) end))
	buyNext:SetScript("OnLeave", function() Hover(false) GameTooltip:Hide() end)
	buyNext:SetMotionScriptsWhileDisabled(true)
	buyNext.tip = BuyNextTooltip
	buySpinner = CreateFrame("Frame", nil, buyNext, "SpinnerTemplate")
	buySpinner:SetSize(16, 16)
	buySpinner:SetPoint("CENTER")
	buySpinner:SetFrameLevel(buyNext:GetFrameLevel() + 2)
	buySpinner:Hide()
	footNext = footText:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	footNext:SetPoint("RIGHT", buyNext, "LEFT", -8, 0)
	footNext:SetPoint("LEFT", footBags, "RIGHT", 16, 0)
	footNext:SetJustifyH("RIGHT")
	footNext:SetWordWrap(false)
	frame:SetScript("OnHide", function()
		pageOn, hovering = false, nil -- before Clear: its cancelled answers must not start the next search-ahead
		names:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
		for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do watch:UnregisterEvent(event) end
		Bind(false)
		Release() -- a purchase in flight: the pause on every other page's searches ends now (review 0.66.1)
		ns.AuctionLive.Clear()
	end)
end

-- The AH closed: the purchase in flight is released, and what this visit bought is said once - with where to sell it.
local function Closed()
	Release()
	if session.units > 0 then
		local mail = Store().dealsDelivery == "mail"
		ns.Print(("Deals: bought %d item%s for %s, a vendor pays %s. %s at any merchant: its window has a Sell deals button."):format(
			session.units, session.units == 1 and "" or "s", GetMoneyString(session.spent, true), GetMoneyString(session.value, true),
			mail and "They come by mail: take them from a mailbox, then sell them" or "Sell them"))
	end
	session = { presses = 0, units = 0, spent = 0, profit = 0, value = 0 }
end

-- The first-run introduction (UI/Hook.lua, Blizzard's look: the page sits in the Auction House window).
local function HookDef()
	if not page then return nil end
	return {
		key = "ahDeals", title = "Deals", icon = "Interface\\Icons\\INV_Misc_Coin_02",
		what = "Auctions from your last scan that cost less than a vendor pays for them.",
		steps = {
			{ icon = "Interface\\Icons\\INV_Misc_PocketWatch_01", a = "Scan", b = "every 15 minutes" },
			{ icon = "Interface\\Icons\\INV_Misc_Coin_02", a = "Buy next", b = "one press, one buy" },
			{ icon = "Interface\\Icons\\INV_Misc_Bag_10", a = "Sell to a vendor", b = "Sell deals, any vendor" },
		},
		why = "Every row is profit. The best per press comes first; Each, Per buy and Total sort.",
		button = "Got it", buttonWidth = 120,
		tips = {
			{ text = "Scan reads every auction, once in 15 minutes; Deals and Prices fill from it.", target = scanButton, side = "bottom" },
			{ text = "Buy next buys the top row. The game wants one press per purchase: Space by default.", target = buyNext, side = "top", button = "Got it" },
		},
		dim = page.inset,
	}
end

local setUp
local function Setup()
	if setUp then return end
	setUp = true
	ns.AuctionTabs.Hook()
	ns.AuctionTabs.Add("deals", "Deals", "Deals", Build, Fill, HookDef, { window = true })
	AuctionHouseFrame:HookScript("OnHide", Guard(Closed))
end

-- The tab's switch (dealsTab, 0.88.9): built the first time it is on with the Auction House's window loaded, then
-- shown or hidden by it (AuctionHouse.lua runs this at every settings change).
local function Apply()
	local db = ns.Auction.db
	local on = db and db.dealsTab and true or false
	if on and AuctionHouseFrame then Setup() end
	ns.AuctionTabs.SetShown("deals", on)
end
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = Apply

ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = function()
	if page and page:IsShown() then Fill() end
end

-- Key Bindings > AddOns > SpookieUI: any key presses Buy next (a CLICK binding: the key press is the hardware event).
_G["BINDING_NAME_CLICK " .. BUY_NEXT_NAME .. ":LeftButton"] = "Deals: buy next"

-- Blizzard_AuctionHouseUI loading later runs Apply through AuctionHouse.lua's one waiter (A.WaitForAH, Task 28).
if C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then Apply() end

-- /spookie ahprobe: for the first n single-item deals on the page, what their search sent and heard and what became
-- of its rows (2026-10-04: rows read Sold right after a scan).
local function Diagnose(n)
	local lines = {}
	for _, deal in ipairs(order) do
		if #lines >= n then break end
		if not IsCommodity(deal) then
			local s = state[deal]
			local d, k = s and s.diag, s and s.keys
			lines[#lines + 1] = ("%s (%d, version %s): %s; searched key %s, answered %s; rows %s - cheap %s, too dear %s, other version %s, ours %s, tried %s"):format(
				ItemName(deal), deal.itemID, ns.AuctionScan.VariantKey(deal.link, deal.itemID),
				s and (({ bought = "Bought", gone = "Sold", priceup = "Price up", failed = "Retry" })[s.result or ""] or (s.searching and "searching") or (s.found and "found") or "not searched") or "not searched",
				k and k.searched or "-", k and (#k.answered > 0 and table.concat(k.answered, " ") or "none") or "-",
				d and d.rows or "-", d and d.matched or "-", d and d.dear or "-", d and d.other or "-", d and d.own or "-", d and d.tried or "-")
			-- The browse by name and the keys searched after it (Live.lua: a first search with no rows, 2026-10-05).
			if k and k.browse then
				lines[#lines] = lines[#lines] .. ("; browse %s, keys tried %s%s"):format(k.browse,
					k.keys and #k.keys > 0 and table.concat(k.keys, " ") or "none", k.partial and " (partial)" or "")
			end
			if s and s.reason then lines[#lines] = lines[#lines] .. "; the search: " .. s.reason end
		end
	end
	return lines
end

-- For docs/harness/run.lua and the session simulator: presses, a deal's state, the page's parts.
ns.AuctionDeals = {
	Press = Press,
	Busy = function() return busy ~= nil end, -- (the crates tab's Buy waits while Deals has a purchase out)
	BuyNext = function() Press(nil) end,
	PressLog = function()
		local out = {}
		for _, e in ipairs(pressLog) do
			out[#out + 1] = ("%s %s item %s auction %s %s %s, last search %s: %s, searches meanwhile %s"):format(e.at, e.kind or "bid",
				tostring(e.item), tostring(e.auction), e.units and ("x" .. e.units .. " for") or "bid", tostring(e.amount),
				e.last and "this item" or ("item " .. tostring(e.lastItem)), e.result, tostring(e.during or "-"))
		end
		return out
	end,
	Next = NextDeal,
	State = function(deal) return state[deal] end,
	-- One word for a deal: its purchase in flight ("pricing" / "buying"), its result, or "searching",
	-- "ready" (a press buys), "short" (no gold), nil (nothing known yet).
	Step = function(deal)
		if busy and busy.deal == deal then return busy.step end
		local s = state[deal]
		if s and s.result then return s.result end
		if s and (s.searching or s.recount) then return "searching" end
		if Ready(deal) then return "ready" end
		if Short(deal) then return "short" end
		return nil
	end,
	Bought = function(deal) return state[deal] and state[deal].bought or 0 end,
	Fill = Fill,
	Order = function() return order end,
	Sort = SetSort,
	Session = function() return session end,
	List = function() return list end,
	Headers = function() return headers end, -- docs/harness/ahlook.lua
	Init = function(row, deal) return InitRow(row, deal) end,
	Summary = function() return summary and summary:GetText() end,
	Band = function() return summary, stamp end, -- docs/harness/ahbugs1115.lua (the header's two texts)
	BuyNextTooltip = function() if buyNext then BuyNextTooltip(buyNext) end end, -- docs/harness/ahbugs1115.lua
	Foot = function() return { button = buyNext, text = footNext, bags = footBags } end,
	Coin = Coin,
	Busy = function() return busy end,
	Diagnose = Diagnose,
}
