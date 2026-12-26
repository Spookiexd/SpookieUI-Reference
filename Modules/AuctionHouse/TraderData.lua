-- Trader, the data (the user, 2026-12-10: Darkmoon cards bought to sell - "..."). Off by default
-- (auction.traderTab): a tool for somebody who trades, not for everyone.
--   The watch list: items picked by the player (account-wide), each with an optional "buy under" price.
--   The watch: while the Auction House is open, each watched item is searched again and again through Live.lua's one
--     queue (its throttle and priorities): every ROUND_PAGE s with the Trader page up, every ROUND_BACK s behind
--     another page. An answer gives the lowest listing, how many are listed, which auctions are yours and whether
--     somebody is under them; a listing at or under the item's "buy under" price is an alert.
--   Ticks: what the watch saw, kept per house and item as flat triples (time, lowest listing, units listed), only
--     when something changed or HEARTBEAT s passed; a triple with price 0 ends a stretch of watching (the Auction
--     House closed). TICK_KEEP triples per item.
--   Web data (optional, the folder SpookieUI_TraderData written by Tools\SpookieTraderData.ps1 outside the game -
--     an addon cannot reach the internet): hourly and daily points per item from Umbral Market's price API, read
--     from Blizzard about once an hour. Credit where it shows: "Data by Umbral Market" (their terms).
--   Candles: ticks and web points folded into candles of a time frame (5 m .. 1 day): open, high, low, close of the
--     LOWEST LISTING (the Auction House shows listings, never sales) and the units listed at the close.
-- Buying, posting and cancelling need the player's own click each time (C_AuctionHouse.PlaceBid, PostItem and
-- CancelAuction have HasRestrictions): Trader.lua calls them from its buttons' OnClick only.

local _, ns = ...

local A = ns.Auction
local TD = {}
ns.TraderData = TD

local Guard = ns.Guard("auction trader")
local Plain = ns.Plain

-- (0.99.474, report 20261210-051936, "...": 10 s with the window up, was 20)
local ROUND_PAGE, ROUND_BACK = 10, 60 -- seconds between two searches of one item
-- 0.99.488 (the user, 2026-12-11: "..."; liveTrace: 21 items, one
-- search a second without a pause, so a round took 21 s and the Auction House was never free for a press):
--   One search for all: C_AuctionHouse.SearchForItemKeys names every watched item in one message; its answer (browse
--     rows: each item's lowest price and count) says which items changed, and only those are searched by themselves
--     (the listings, yours, the snipes). Asked BULK_EVERY s apart with the window up. Blizzard's own pages never call
--     it on Forever, so it proves itself: an item counts as covered once an answer has held it; no answer BULK_FAILS
--     times in a row (or answers without one watched item) and it is not asked again this session - the watch then
--     goes on as before, one item after the other. A covered item is still searched by itself every HEART s (the one
--     the window shows: FOCUS_HEART).
--   MIN_GAP: the least time between two of the watch's messages (the server allows about 100 a minute).
--   CONFIRM_REST: after a press's answer the item is searched once more - this long after the last press, so a row
--     of quick presses meets a free Auction House each time.
local BULK_EVERY, BULK_FAILS, HEART, FOCUS_HEART = 3, 2, 60, 15
local MIN_GAP, CONFIRM_REST, STEP_EVERY = 0.7, 1.2, 0.25
-- (0.99.494) BUY_CONFIRM_REST: after a purchase the confirming search waits this long instead - a run of Buy presses
-- walks down the listings the client holds, and the item's own search in between empties them for a moment
-- (traderTrace 2026-12-12 02:07:48: "not held (0 rows)", the one press of 31 that did not buy). BUY_REST: how long
-- after the last sign of a purchase the one search for all rests (BuyWaits, below).
local BUY_CONFIRM_REST, BUY_REST = 4, 30
local STEP_MAX = 1500                 -- frames an hourly web point is spread over at most, in a frame under an hour
local HEARTBEAT = 300                 -- a tick at least this often while the item is watched
local TICK_KEEP = 4000                -- triples kept per item and house
local WATCH_MAX = 60                  -- the list holds this many items at most (20 before 0.99.489: it scrolls now, and has folders)
local ANSWER_WAIT = 30                -- an item whose search got no answer is asked again after this
local ADDON = "SpookieUI_TraderData"
TD.WATCH_MAX, TD.TICK_KEEP, TD.HEARTBEAT = WATCH_MAX, TICK_KEEP, HEARTBEAT
-- (0.99.498, the user's yes of 2026-12-12 to "...": the minute frame drew next to nothing but a
-- flat line - a price seldom changes within a minute)
TD.FRAMES = { { key = "5m", seconds = 300 }, { key = "15m", seconds = 900 }, { key = "1h", seconds = 3600 },
	{ key = "4h", seconds = 14400 }, { key = "1D", seconds = 86400 } }

local listeners = {}
function TD.Listen(fn) listeners[#listeners + 1] = Guard(fn) end -- (guarded once, not at every fire)
local function Fire(what, itemID) for _, fn in ipairs(listeners) do fn(what, itemID) end end

function TD.On() return A.db ~= nil and A.db.traderTab and true or false end

--------------------------------------------------------------------------------
-- The store
--------------------------------------------------------------------------------

local function Store()
	local store = A.Store()
	if type(store.trader) ~= "table" then store.trader = {} end
	local t = store.trader
	if type(t.watch) ~= "table" then t.watch = {} end   -- itemID -> { under = copper or nil }
	if type(t.order) ~= "table" then t.order = {} end   -- itemIDs in the list's order
	if type(t.ticks) ~= "table" then t.ticks = {} end   -- house key -> itemID -> { t, price, units, ... }
	if type(t.folders) ~= "table" then t.folders = {} end -- { { id, name, closed } } in the list's order (Folders, below)
	-- 0.99.494, once (the user's yes of 2026-12-12): a Buy under of exactly 8 gold is cleared. 0.99.487 let the value
	-- written for one card follow from row to row; the settings of 2026-12-12 04:24 still held it on seven Elementals
	-- cards and Five of Warlords, which sell at 19 to 58 gold. The limits written since (10g, 10g 99s, 14g 88s) stay.
	if not t.underFix then
		t.underFix = 1
		local cleared = {}
		for itemID, w in pairs(t.watch) do
			if type(w) == "table" and w.under == 80000 then
				w.under = nil
				cleared[#cleared + 1] = tostring(itemID)
			end
		end
		if #cleared > 0 then
			table.sort(cleared)
			TD.Trace("Buy under of exactly 8 gold cleared, once, on items " .. table.concat(cleared, ", "))
		end
	end
	-- 0.99.508, once (report 20261212-174151, "..."): every Buy under kept
	-- until now is cleared. A click on a listing wrote it and it stayed for good; which of the kept ones were clicked
	-- is not known, and the five his settings of 2026-12-13 07:05 held (22g 00s 90c, 12g 98s 80c, 9g 99s 99c,
	-- 7g 77s 77c, 1g 88s) read as listings' prices. From here on a clicked one goes by itself (TD.DropPicks).
	if (t.underFix or 0) < 2 then
		t.underFix = 2
		local cleared = {}
		for itemID, w in pairs(t.watch) do
			if type(w) == "table" and w.under ~= nil then
				cleared[#cleared + 1] = ("%s (%s)"):format(tostring(itemID), tostring(w.under))
				w.under, w.pick = nil, nil
			end
		end
		if #cleared > 0 then
			table.sort(cleared)
			TD.Trace("Buy under cleared, once, on items " .. table.concat(cleared, ", "))
		end
	end
	return t
end

-- The list as one string too, with the region and the faction, at the store's top: the downloader outside the game
-- (Tools\SpookieTraderData.ps1) reads them from the saved file.
local function SaveIds()
	local store = A.Store()
	store.traderIds = table.concat(Store().order, ",")
	local region = GetCurrentRegion and Plain(GetCurrentRegion(), "number")
	store.traderRegion = region == 1 and "us" or region == 3 and "eu" or store.traderRegion
	local faction = UnitFactionGroup and Plain(UnitFactionGroup("player"), "string")
	if faction then store.traderFaction = faction:lower() end
end

-- Snipes (0.99.477, the refinement brief's point 3): a listing of somebody else that stands far under the next one
-- (SnipePct per cent or more, 30 unless changed; the user's example: 10g when the next is 20g), or at or under the
-- item's own "buy under" price. The window lists them in a box of their own that is empty until there is one, with a
-- Buy button each and a sound that the window's own tick turns off.
-- 0.99.480 (reports 20261210-064926/064938: four "snipes" of Five of Elementals at 17 to 20g, "next 30g 45s" - but 12
-- cards stood at 17 to 20g and 3 at 30g: the market was 17g and the 30g ones were the odd ones out; the user: "..."). A snipe is the odd one out: at most SNIPE_UNITS units under the gap, and at least as
-- many over it.
local SNIPE_PCT, SNIPE_UNITS, TRACE_KEEP = 30, 3, 300
local snipes = {} -- itemID -> { { itemID, id = auctionID, unit, bid, next, pct, units } }, cheapest first

function TD.SnipePct()
	local pct = Plain(Store().snipePct, "number")
	return pct and pct >= 5 and pct <= 90 and math.floor(pct) or SNIPE_PCT
end
function TD.Sound() return Store().sound ~= false end
function TD.SetSound(on) Store().sound = on and true or false end

-- The Trader's own trace (the store's traderTrace, the newest TRACE_KEEP lines): every press that buys, posts or
-- cancels and what the Auction House answered, so the next uploaded report says whether it worked.
-- (0.99.488: the same line again is counted on its line - forty refused Cancel presses in a row, 2026-12-11 23:48,
-- pushed everything else out of the 120 lines kept then.)
local traceLast, traceCount
function TD.Trace(text)
	local store = A.Store()
	if type(store.traderTrace) ~= "table" then store.traderTrace = {} end
	local trace = store.traderTrace
	if text == traceLast and #trace > 0 then
		traceCount = traceCount + 1
		trace[#trace] = date("%H:%M:%S") .. " " .. text .. " (x" .. traceCount .. ")"
		return
	end
	traceLast, traceCount = text, 1
	trace[#trace + 1] = date("%H:%M:%S") .. " " .. text
	while #trace > TRACE_KEEP do table.remove(trace, 1) end
end

-- The snipes among an item's listings (rows: { unit, own, auctionID, bid, quantity }): the few cheapest units that
-- stand pct per cent or more under the next price - SNIPE_UNITS units at most (yours counted), and at least as many
-- units listed over the gap as under it, so the cheap ones are the odd ones out and not the market (pct nil: no such
-- rule - what is sold by the unit); and those at or under `under`. Your own are never one. Cheapest first:
-- { { id, unit, bid, next = the price they are measured against, pct = how far under it, units } }.
-- 0.99.488 (report 20261211-231630, "...": his own Five of
-- Warlords at 19g 99s 97c, two of somebody else's at 19g 99s 98c called a snipe 60% under the next): a listing at or
-- over your own cheapest is never one - that is the price you sell at yourself.
-- 0.99.494 (the user, 2026-12-12: "...";
-- report 20261212-035608: Seven of Elementals at 49g a snipe "27% under" the only other listing at the neutral
-- house, with 32g its price at his own): a listing far under the next is only a snipe at or under SNIPE_OVER times
-- the item's normal price (TD.Normal) - since 0.99.510 well under it, see below; one over
-- SNIPE_DEAR times it (only your own alert price makes such a one now) is marked `dear` and the window shows the
-- ratio. normal nil - no price history: it stays one, marked `blind`, and the window says so. One at or under the
-- alert price is the player's own word and always counts.
-- The lines are measured: 30 days of hourly data, 37 items, the first hour of each listing 25%+ under the next
-- price (457), bought and sold at the next day's median - at 1.0 to 1.2 times the normal price 58% gained (median
-- +7%), at 1.2 to 1.5 30% (-15%), at 1.5 to 2 25% (-32%), over 2 7% (-46%, 109 of them: bait). His own flip of
-- 2026-12-12 01:38 (Two of Warlords at 12g 10s, sold for 22g 10s) stood at 1.3: shown with its ratio, not hidden.
-- 0.99.510 (report 20261213-085250: "..." -
-- Elementals Deck at 299g and 330g, the next at 450g and 580g, its normal price 278g 50s: 1.07 and 1.18 times it, so
-- both were snipes "34% under the next" with no warning). The next listing is the very price somebody sets who
-- drives an item up. A listing far under the next is a snipe only when it ALSO stands well under the normal price
-- (0.99.510: at or under 0.9 times it; 0.99.512: his own per cent, see SNIPE_MARGIN): bought there and sold at the
-- normal price it leaves a gain after the Auction House's 5% cut.
-- At or over the normal price it never is one (the line of 0.99.494 - up to 1.5 times it - is gone, and with it the
-- 1.3 flip that line was drawn for). The snipe says what it stands under: `against` and `ref` ("next" or "normal",
-- the lower of the two), `pct` how far. Your own Alert price still always counts; one over SNIPE_DEAR times the
-- normal price says so (`dear`).
-- The 30 days of hourly data cut again (36 items, 460 listings 25%+ under the next, bought at the lowest, sold at
-- the next day's median less the cut): under 0.75 times the normal price 181 listings, half gained (median -1%:
-- falling prices); 0.75 to 0.9: 33, 67% gained (+45%); 0.9 to 1.0: 23, 52% (+3%); 1.0 to 1.2: 64, 52% (+3%); 1.2 to
-- 1.5: 29, 28% (-13%); over 1.5: 130, 11% (-50%). From 0.9 up nothing is left after the cut: that is the line.
-- 0.99.512 (report 20261213-100648, the next morning hour: "..." - Eight of
-- Elementals at 25g 96s, the next at 34g 96s, its normal price 31g 23s 63c: 26% under the next, 17% under the normal
-- price, and the row read "-17%" beside his box "Under the next by 25"). His per cent is the line against BOTH: a
-- snipe stands pct per cent or more under the next price AND under the normal price - SNIPE_MARGIN per cent at
-- least under the normal one, whatever the box says (under that nothing is left after the cut). So the per cent a
-- row shows - against the lower of the two - is never under his own. (The 0.75-0.9 listings of the study above,
-- its best ones, alert again when he sets the box to 10-25: his choice.)
local SNIPE_MARGIN, SNIPE_DEAR = 10, 1.2
TD.SNIPE_MARGIN = SNIPE_MARGIN
function TD.FindSnipes(rows, pct, under, normal)
	local list, all, myLow = {}, 0, nil
	for _, row in ipairs(rows or {}) do
		local unit = Plain(row.unit, "number")
		if unit and unit > 0 then
			local units = Plain(row.quantity, "number") or 1
			list[#list + 1] = { unit = unit, row = row, units = units }
			all = all + units
			if row.own and (not myLow or unit < myLow) then myLow = unit end
		end
	end
	table.sort(list, function(a, b) return a.unit < b.unit end)
	local cut, nextPrice = 0, nil
	if pct then
		local below = 0
		for i = 1, #list - 1 do
			below = below + list[i].units
			if below > SNIPE_UNITS or below > all - below then break end
			if list[i].unit * 100 <= list[i + 1].unit * (100 - pct) then cut, nextPrice = i, list[i + 1].unit end
		end
	end
	local out = {}
	for i, entry in ipairs(list) do
		local far = i <= cut and (normal == nil or entry.unit * 100 <= normal * (100 - math.max(pct, SNIPE_MARGIN)))
		local asked = under ~= nil and entry.unit <= under
		if not (far or asked) then break end
		if not entry.row.own and not (myLow and entry.unit >= myLow) then
			local after = far and nextPrice or nil
			if not after then
				for j = i + 1, #list do if list[j].unit > entry.unit then after = list[j].unit break end end
			end
			-- what it stands under: the lower of the next price and the normal price
			local against, ref = after, after and "next" or nil
			if normal and entry.unit < normal and (not against or normal < against) then against, ref = normal, "normal" end
			out[#out + 1] = { id = entry.row.auctionID, unit = entry.unit, bid = Plain(entry.row.bid, "number") or entry.unit, next = after,
				against = against, ref = ref,
				pct = against and math.floor((1 - entry.unit / against) * 100 + 0.5) or nil, units = entry.units,
				blind = far and not asked and normal == nil or nil,
				ratio = normal and entry.unit / normal or nil, dear = normal ~= nil and entry.unit > normal * SNIPE_DEAR or nil }
		end
	end
	return out
end

-- Every snipe among the watched items now, the furthest under its next price first.
function TD.Snipes()
	local out = {}
	for _, itemID in ipairs(Store().order) do
		for _, snipe in ipairs(snipes[itemID] or {}) do out[#out + 1] = snipe end
	end
	table.sort(out, function(a, b)
		if (a.pct or -1) ~= (b.pct or -1) then return (a.pct or -1) > (b.pct or -1) end
		if a.itemID ~= b.itemID then return a.itemID < b.itemID end
		return a.unit < b.unit
	end)
	return out
end

function TD.Watched() return Store().order end
function TD.IsWatched(itemID) return Store().watch[itemID] ~= nil end

function TD.Add(itemID)
	itemID = Plain(itemID, "number")
	local t = Store()
	if not itemID or t.watch[itemID] then return false end
	if #t.order >= WATCH_MAX then return false, "full" end
	t.watch[itemID] = {}
	t.order[#t.order + 1] = itemID
	SaveIds()
	Fire("list", itemID)
	return true
end

function TD.Remove(itemID)
	local t = Store()
	if not t.watch[itemID] then return end
	t.watch[itemID], snipes[itemID] = nil, nil
	for index, id in ipairs(t.order) do if id == itemID then table.remove(t.order, index) break end end
	SaveIds()
	Fire("list", itemID)
end

-- Buy under: the price up to which the window's Buy button buys the item's cheapest listing (nil: none).
-- 0.99.492 (the user, 2026-12-12: "..."): it was also the
-- price under which a listing counted as a snipe. That is its own price now (Alert, the Snipes panel's box), so a
-- limit set to buy a few cards no longer fills the snipes' list and sounds the alert.
function TD.Under(itemID) local w = Store().watch[itemID] return w and w.under or nil end
function TD.Alert(itemID) local w = Store().watch[itemID] return w and w.alert or nil end
function TD.SetAlert(itemID, copper)
	local w = Store().watch[itemID]
	if not w then return end
	copper = Plain(copper, "number")
	w.alert = copper and copper > 0 and math.floor(copper) or nil
	TD.UnderChanged(itemID)
end
-- 0.99.508 (reports 20261212-174151, "...", and -174223, "i should also be able to deselect.. now i perma
-- mark this one"): a Buy under set by a click on a listing is a pick (w.pick) - the item's while it shows. It goes
-- when another item is picked, when the window opens anew and when the Auction House closes (TD.DropPicks). One
-- written into the boxes stays, as before.
-- 0.99.524 (reports 20261214-230028, "...", and -230122): a pick also holds how many (w.pickN):
-- the auctions from the top through the clicked line. Each bid takes one off (TD.PickTake); none left, nothing is
-- bought. count nil: no number, every one at or under the price.
local pickSerial = {} -- itemID -> a number that is new with every pick (a late answer never counts on another pick)
function TD.SetUnder(itemID, copper, pick, count)
	local w = Store().watch[itemID]
	if not w then return end
	copper = Plain(copper, "number")
	local to = copper and copper > 0 and math.floor(copper) or nil
	-- (the same price written again - the boxes are read back when the pointer leaves one - leaves a pick a pick)
	if pick or to ~= w.under then
		w.pick = to ~= nil and pick and true or nil
		w.pickN = w.pick and Plain(count, "number") or nil
		pickSerial[itemID] = (pickSerial[itemID] or 0) + 1
	end
	w.under = to
	TD.UnderChanged(itemID)
end
function TD.Picked(itemID) local w = Store().watch[itemID] return w ~= nil and w.pick == true and w.under ~= nil end
-- How many the pick still takes (nil: no pick, or one without a number), and the pick's own number.
function TD.PickLeft(itemID)
	if not TD.Picked(itemID) then return nil end
	return Store().watch[itemID].pickN, pickSerial[itemID]
end
-- A bid of the pick went out (by -1) or came to nothing (by 1): only on the pick it was sent for.
function TD.PickTake(itemID, serial, by)
	local left, now = TD.PickLeft(itemID)
	if left and serial == now then Store().watch[itemID].pickN = math.max(0, left + by) end
end
-- (no word to the listeners: the window paints anew where this is called from, and a closed Auction House shows none)
function TD.DropPicks()
	for _, w in pairs(Store().watch) do
		if type(w) == "table" and w.pick then w.under, w.pick, w.pickN = nil, nil, nil end
	end
end
-- The sale's sound off for an item (0.99.498; TraderSales.lua plays it): nil - on, as for every item to start with.
function TD.SaleQuiet(itemID) local w = Store().watch[itemID] return w ~= nil and w.quiet == true end
function TD.SetSaleQuiet(itemID, quiet)
	local w = Store().watch[itemID]
	if w then w.quiet = quiet and true or nil end
end
-- The same for the word that somebody went under you or stands at your price (0.99.508, the "undercut" fire of
-- TD.OnAnswer; Trader.lua plays it): nil - on.
function TD.CutQuiet(itemID) local w = Store().watch[itemID] return w ~= nil and w.cutQuiet == true end
function TD.SetCutQuiet(itemID, quiet)
	local w = Store().watch[itemID]
	if w then w.cutQuiet = quiet and true or nil end
end
-- The floor (0.99.494, the investigation's proposal 5, the user's yes of 2026-12-12): the price the window's Post
-- never goes under by itself for the item (nil: none) - the market may fall under it, your price stays.
function TD.Floor(itemID) local w = Store().watch[itemID] return w and w.floor or nil end
function TD.SetFloor(itemID, copper)
	local w = Store().watch[itemID]
	if not w then return end
	copper = Plain(copper, "number")
	w.floor = copper and copper > 0 and math.floor(copper) or nil
	Fire("state", itemID)
end

-- How many of the item one press of Post puts up (0.99.478; 1 unless changed - the window keeps it within what the
-- bags hold). The game's own sell page posts several alike with one press too (PostItem's quantity).
function TD.PostCount(itemID)
	local w = Store().watch[itemID]
	return w and Plain(w.post, "number") or 1
end
function TD.SetPostCount(itemID, count)
	local w = Store().watch[itemID]
	if not w then return end
	count = Plain(count, "number")
	w.post = count and count > 1 and math.floor(count) or nil
end

--------------------------------------------------------------------------------
-- Folders
--------------------------------------------------------------------------------

-- 0.99.489 (the user, 2026-12-11: "..."): the
-- store's folders = { { id, name, closed } } in the list's order; an item's folder is its watch entry's `folder` (nil:
-- none - it stands under the folders). A closed folder's items are still watched, at the slow pace (Slow, below).
local FOLDER_NAME = 24 -- letters a folder's name holds at most
local function FolderName(name)
	name = type(name) == "string" and name:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", "") or ""
	if name == "" then name = "Folder" end
	return name:sub(1, FOLDER_NAME)
end
function TD.Folders() return Store().folders end
function TD.Folder(id)
	for index, f in ipairs(Store().folders) do
		if f.id == id then return f, index end
	end
	return nil
end
function TD.AddFolder(name)
	local t = Store()
	t.folderSeq = (Plain(t.folderSeq, "number") or 0) + 1
	t.folders[#t.folders + 1] = { id = t.folderSeq, name = FolderName(name) }
	Fire("folders")
	return t.folderSeq
end
function TD.RenameFolder(id, name)
	local f = TD.Folder(id)
	if not f then return end
	f.name = FolderName(name)
	Fire("folders")
end
-- The folder goes; its items stay on the list, without a folder.
function TD.RemoveFolder(id)
	local t = Store()
	local f, index = TD.Folder(id)
	if not f then return end
	table.remove(t.folders, index)
	for _, w in pairs(t.watch) do
		if type(w) == "table" and w.folder == id then w.folder = nil end
	end
	Fire("folders")
end
function TD.SetFolderClosed(id, closed)
	local f = TD.Folder(id)
	if not f then return end
	f.closed = closed and true or nil
	Fire("folders")
end
-- The item's folder (its id), nil without one (or when the folder is gone).
function TD.FolderOf(itemID)
	local w = Store().watch[itemID]
	local id = w and w.folder
	return id and TD.Folder(id) and id or nil
end
function TD.SetFolder(itemID, id)
	local w = Store().watch[itemID]
	if not w then return end
	w.folder = id and TD.Folder(id) and id or nil
	Fire("folders")
end

--------------------------------------------------------------------------------
-- Bought and in the mailbox
--------------------------------------------------------------------------------

-- 0.99.492 (the user, 2026-12-12: "...").
-- Per character (the store's trader.mail[character]):
--   seen[itemID]: how many of a watched item the mailbox held when it was last read (MAIL_INBOX_UPDATE - the game
--     shows the mailbox to addons only while it is open);
--   pending[itemID] = { n, at, base }: bought since and not seen in the mailbox yet (the game's own line "You won an
--     auction for ..." while the Auction House is open, whichever window bought it). base: what the mailbox held of
--     the item when the first of them was bought - only what shows over it has arrived (Planner.lua counts its own
--     routes' purchases the same way, while a route runs).
-- A purchase is settled when the mailbox shows it, or when a reading that saw every letter comes MAIL_SETTLE s or
-- more after it (it is in the counts then, or it never came); MAIL_KEEP s at most (a letter lives 30 days).
local MAIL_KEEP, MAIL_SETTLE = 30 * 86400, 7200
local function MailStore()
	local t = Store()
	if type(t.mail) ~= "table" then t.mail = {} end
	local key = ns.CharacterKey and ns.CharacterKey() or "?"
	local m = t.mail[key]
	if type(m) ~= "table" then
		m = {}
		t.mail[key] = m
	end
	if type(m.seen) ~= "table" then m.seen = {} end
	if type(m.pending) ~= "table" then m.pending = {} end
	return m
end
-- How many of the item are yours outside the bags: in the mailbox as last read, plus bought and on their way there.
-- (0.99.493, review: every reading now uses the purchases up by what it shows over the reading before - three
-- bought, a reading that showed two, both taken out, and the count stood at three for days.)
function TD.InMail(itemID)
	local m = MailStore()
	local seen = Plain(m.seen[itemID], "number") or 0
	local e = m.pending[itemID]
	if type(e) ~= "table" then return seen end
	if GetServerTime() - (e.at or 0) >= MAIL_KEEP then
		m.pending[itemID] = nil
		return seen
	end
	return seen + math.max(0, e.n or 0)
end
-- A purchase of a watched item went through.
function TD.Bought(itemID, count)
	count = Plain(count, "number") or 1
	if not Store().watch[itemID] or count < 1 then return end
	local m = MailStore()
	local e = m.pending[itemID]
	if type(e) == "table" and GetServerTime() - (e.at or 0) < MAIL_KEEP then
		e.n, e.at = (e.n or 0) + count, GetServerTime()
	else
		m.pending[itemID] = { n = count, at = GetServerTime(), base = Plain(m.seen[itemID], "number") or 0 }
	end
	Fire("mail", itemID)
end
-- A purchase named by one of its two signs - the game's chat line ("chat": every purchase while the Auction House is
-- open) or the window's own Buy answered ("event") - counted once: the sign that comes second within PAIR s is the
-- same purchase. (The chat line alone was the plan; whether it reaches addons on Forever as a system message is not
-- seen live yet - review 0.99.493.)
local PAIR = 5
local signs = {} -- itemID -> { chat = { times }, event = { times } }: purchases one sign counted, the other not yet
function TD.Purchase(sign, itemID, count)
	local rec = signs[itemID]
	if not rec then
		rec = { chat = {}, event = {} }
		signs[itemID] = rec
	end
	local now = GetTime()
	for _, list in pairs(rec) do
		while list[1] and now - list[1] > PAIR do table.remove(list, 1) end
	end
	local other = sign == "chat" and rec.event or rec.chat
	if other[1] then
		table.remove(other, 1) -- counted when the other sign came
		return false
	end
	local mine = sign == "chat" and rec.chat or rec.event
	mine[#mine + 1] = now
	TD.Bought(itemID, count)
	return true
end
-- The game's line for a purchase (ERR_AUCTION_WON_S, "You won an auction for Six of Warlords", with "(x4)" for
-- units): the watched item it names and how many, or nil.
function TD.ParseWon(text)
	text = Plain(text, "string")
	if not text then return nil end
	local fmt = type(ERR_AUCTION_WON_S) == "string" and ERR_AUCTION_WON_S or "You won an auction for %s"
	local prefix = fmt:match("^(.-)%%s")
	if not prefix or prefix == "" then return nil end
	local at = text:find(prefix, 1, true)
	if not at then return nil end
	local what = text:sub(at + #prefix):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
	local linked = tonumber(what:match("|Hitem:(%d+)"))
	local name = what:match("|h%[(.-)%]|h") or what
	local count = tonumber(name:match("%([xX](%d+)%)%s*$")) or tonumber(what:match("%([xX](%d+)%)%s*$")) or 1
	name = name:gsub("%s*%([xX]%d+%)%s*$", ""):gsub("^%[", ""):gsub("%]$", ""):gsub("%.$", "")
	if linked and Store().watch[linked] then return linked, count end
	for _, itemID in ipairs(Store().order) do
		if Plain(ns.Call(C_Item.GetItemInfo, itemID), "string") == name then return itemID, count end
	end
	return nil
end
-- The mailbox as it is listed now: the watched items in it, and the purchases it settles.
function TD.ReadMail()
	if not (GetInboxNumItems and GetInboxItem) then return end
	local shown, total = GetInboxNumItems()
	shown, total = Plain(shown, "number") or 0, Plain(total, "number")
	-- every letter read: the inbox holds no more than it shows - and it shows letters (one not loaded yet reads 0)
	local whole = shown > 0 and (total == nil or total <= shown)
	local watch, counts = Store().watch, {}
	for i = 1, shown do
		for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
			local _, id, _, count = GetInboxItem(i, a)
			id, count = Plain(id, "number"), Plain(count, "number")
			if id and count and watch[id] then counts[id] = (counts[id] or 0) + count end
		end
	end
	local m = MailStore()
	m.seen = counts
	local now = GetServerTime()
	for id, e in pairs(m.pending) do
		if type(e) ~= "table" then
			m.pending[id] = nil
		else
			-- what this reading shows over the last one has arrived: off the purchases still on their way; the base
			-- follows every reading (up and down: letters come and are taken out)
			local have = counts[id] or 0
			if have > (e.base or 0) then e.n = (e.n or 0) - (have - (e.base or 0)) end
			e.base = have
			-- (an inbox that shows no letter at all settles an old purchase too: it was taken out before a reading saw it)
			if (e.n or 0) <= 0 then m.pending[id] = nil
			elseif (whole or shown == 0) and now - (e.at or 0) >= MAIL_SETTLE then m.pending[id] = nil end
		end
	end
	Fire("mail")
end

--------------------------------------------------------------------------------
-- Ticks
--------------------------------------------------------------------------------

local function Ticks(itemID, make)
	local t = Store()
	local house = A.HouseKey()
	if type(t.ticks[house]) ~= "table" then if not make then return nil end t.ticks[house] = {} end
	if type(t.ticks[house][itemID]) ~= "table" then if not make then return nil end t.ticks[house][itemID] = {} end
	return t.ticks[house][itemID]
end

-- One look at the item: its lowest listing and the units listed. price 0 = the watching stops here.
function TD.Tick(itemID, at, price, units)
	local list = Ticks(itemID, true)
	local n = #list
	local lastAt, lastPrice, lastUnits = list[n - 2], list[n - 1], list[n]
	if price == 0 then
		if n == 0 or lastPrice == 0 then return false end -- nothing watched since the last stop
	elseif n > 0 and lastPrice == price and lastUnits == units and at - lastAt < HEARTBEAT then
		return false
	end
	list[n + 1], list[n + 2], list[n + 3] = at, price, units
	if #list > TICK_KEEP * 3 then
		local drop = #list - TICK_KEEP * 3
		for i = 1, #list - drop do list[i] = list[i + drop] end
		for i = #list, #list - drop + 1, -1 do list[i] = nil end
	end
	return true
end

-- What the watch saw last of an item, before this visit's first answer (0.99.488, report 20261211-232957 "...": after a /reload every row stood at "..." until its turn came, 20 s for the list): the newest tick with
-- a price - lowest, units listed, when. nil: never seen.
function TD.Last(itemID)
	local list = Ticks(itemID, false)
	if not list then return nil end
	for i = #list - 2, 1, -3 do
		if (list[i + 1] or 0) > 0 then return list[i + 1], list[i + 2], list[i] end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Web data (SpookieUI_TraderData, written outside the game)
--------------------------------------------------------------------------------

local web, webAsked
function TD.Web()
	if web or webAsked then return web end
	if InCombatLockdown() then return nil end
	webAsked = true
	if C_AddOns and C_AddOns.DoesAddOnExist and not ns.Call(C_AddOns.DoesAddOnExist, ADDON) then return nil end
	if C_AddOns and C_AddOns.LoadAddOn then pcall(C_AddOns.LoadAddOn, ADDON) end
	local data = rawget(_G, "SpookieUI_TraderWeb")
	if type(data) == "table" then
		web = data
		rawset(_G, "SpookieUI_TraderWeb", nil)
	end
	return web
end
function TD.SetWeb(data) web, webAsked = data, true TD.ForgetNormals() end -- the harness

-- 0.99.503 (report 20261212-061154: "..."): the downloader writes the realm's three houses now - its own house as before (hours, days, trades, the
-- order book), the other two under `others` (hours, days, the order book), and `houses` names which is which.
--   TD.Home(): the player's own faction's house, "horde" or "alliance". TD.Here(): the house stood at - "neutral" at
--   Booty Bay, Gadgetzan and Everlook, else the faction's.
-- A house is always NAMED by who asks (the window's view, the normal price): nothing here keeps a "viewed house",
-- so what is bought, posted and measured stays with the house the player stands at whatever the window shows.
function TD.Home()
	local faction = UnitFactionGroup and Plain(UnitFactionGroup("player"), "string")
	faction = faction and faction:lower()
	return (faction == "horde" or faction == "alliance") and faction or nil
end
function TD.Here() return A.AtNeutral() and "neutral" or TD.Home() end
-- The web file's table of a house's rows: the file itself for its own house, one of its `others` for another.
-- faction nil: the file's own house. A file of before 0.99.503 names no houses: it is read as until then - for the
-- player's faction and for the house stood at (the window at Blackwater showed it too; a downloader not started
-- again must not empty that chart) - and it has nothing for any other house.
local function WebHouse(faction)
	local data = TD.Web()
	if not data then return nil end
	if faction == nil then return data end
	local houses = type(data.houses) == "table" and data.houses or nil
	if not houses then return (faction == TD.Home() or faction == TD.Here()) and data or nil end
	local own = tonumber(data.house)
	for id, name in pairs(houses) do
		if name == faction then
			if id == own then return data end
			local other = type(data.others) == "table" and data.others[id]
			return type(other) == "table" and other or nil
		end
	end
	return nil
end
-- Whether the web file holds a house, and the time of that house's newest hour.
function TD.WebHas(faction) return WebHouse(faction) ~= nil end
function TD.WebAt(faction)
	local house = WebHouse(faction)
	return house and tonumber(house.at) or nil
end

-- An item's web rows of a kind, oldest first (0.99.475: the downloader's second format, from auctionhouse.tk.gg):
--   "hours": { t, p = the cheapest listing, q = units listed, s = units sold in the hour, hi and lo = the dearest and
--            the cheapest unit sold in it, val = copper paid for them }
--   "days":  { t, o, h, l, c = the day's candle, s = units sold, q = units listed }
-- The first format (0.99.469-474, Umbral Market's hourly and daily points "ts:lowest:units") is read as hours and
-- days without sales, until the downloader has run again.
local parsed = setmetatable({}, { __mode = "k" })
local SHAPES = {
	hours = { key = "hours", old = "hourly", fields = { "t", "p", "q", "s", "hi", "lo", "val" } },
	days = { key = "days", old = "daily", fields = { "t", "o", "h", "l", "c", "s", "q" } },
	trades = { key = "trades", fields = { "t", "p", "n" } },
	book = { key = "book", fields = { "p", "n" } },
}
function TD.WebRows(itemID, kind, faction)
	local data, shape = WebHouse(faction), SHAPES[kind]
	if not (data and shape) then return nil end
	local packed = type(data[shape.key]) == "table" and data[shape.key][itemID]
	local old = false
	if type(packed) ~= "string" and shape.old then
		packed, old = type(data[shape.old]) == "table" and data[shape.old][itemID], true
	end
	if type(packed) ~= "string" then return nil end
	parsed[data] = parsed[data] or {}
	local key = kind .. itemID
	local out = parsed[data][key]
	if not out then
		out = {}
		for chunk in packed:gmatch("[^;]+") do
			local row, n = {}, 0
			for number in chunk:gmatch("%d+") do
				n = n + 1
				if shape.fields[n] then row[shape.fields[n]] = tonumber(number) end
			end
			if old and n >= 3 then
				-- "ts:lowest:units": a day's row has its one price as its whole candle
				if kind == "days" then row = { t = row.t, o = row.o, h = row.o, l = row.o, c = row.o, s = 0, q = row.h }
				else row = { t = row.t, p = row.p, q = row.q, s = 0, hi = 0, lo = 0, val = 0 } end
			end
			if n >= 2 then out[#out + 1] = row end
		end
		parsed[data][key] = out
	end
	return out
end

-- What the web data says of an item besides its rows: { sold = units a day (a region's average, Umbral Market),
-- sale = its average sale price, sold24 = units sold in the last 24 hours of this house, paid24 = the average price
-- paid for one of them (nil without a sale), at = the newest hour's time }, or nil.
function TD.WebFacts(itemID, faction)
	local data = WebHouse(faction)
	if not data then return nil end
	local facts = { at = tonumber(data.at) }
	local packed = type(data.items) == "table" and data.items[itemID] -- (the file's own house only)
	if type(packed) == "string" then
		local sold, sale = packed:match("^([%d%.]*):(%d*)")
		facts.sold, facts.sale = tonumber(sold), tonumber(sale)
	end
	local hours = TD.WebRows(itemID, "hours", faction)
	if hours and #hours > 0 then
		-- (0.99.504: the last 24 HOURS by their time, counted back from the house's newest hour. It summed the last 24
		-- ROWS, and an hour with nothing listed has no row: at a thin house "sold in 24 h" reached back days - and the
		-- other houses' page of 0.99.503 decides by it whether a sale there is worth a sum)
		local from = (facts.at or hours[#hours].t or 0) - 24 * 3600
		local units, paid = 0, 0
		for i = #hours, 1, -1 do
			local row = hours[i]
			if (row.t or 0) <= from then break end
			units, paid = units + (row.s or 0), paid + (row.val or 0)
		end
		facts.sold24 = units
		facts.paid24 = units > 0 and paid > 0 and math.floor(paid / units) or nil
	end
	return facts
end

function TD.WebCredit()
	local data = TD.Web()
	return data and Plain(data.credit, "string") or nil
end

-- What the web data saw last of an item at a house: its cheapest listing, the units listed, the hour's time.
-- An hour with nothing listed is not in the data: when the item's newest hour is WEB_GONE s older than the house's
-- newest, none is listed there now - nil for the price, 0 units, the house's time. nil alone: nothing known.
-- Read from the end of the item's text, not by parsing its hours (a list of twenty items is twenty texts of up to
-- 1440 hours each: parsed on the first press of a house's button that was a hitch), and kept per file and item.
local WEB_GONE = 2 * 3600
local tails = setmetatable({}, { __mode = "k" })
function TD.WebLast(itemID, faction)
	local data = WebHouse(faction)
	if not data then return nil end
	local kept = tails[data]
	if not kept then
		kept = {}
		tails[data] = kept
	end
	local tail = kept[itemID]
	if tail == nil then
		tail = false
		local packed = type(data.hours) == "table" and data.hours[itemID]
		if type(packed) == "string" and #packed > 0 then
			-- the last hour's row: what stands after the last ";" (a row is under 80 characters)
			local from = 1
			for i = #packed - 1, math.max(1, #packed - 120), -1 do
				if packed:byte(i) == 59 then from = i + 1 break end
			end
			local t, p, q = packed:sub(from):match("^(%d+):(%d+):?(%d*)")
			t, p = tonumber(t), tonumber(p)
			if t and p and p > 0 then tail = { t = t, p = p, q = tonumber(q) or 0 } end
		end
		kept[itemID] = tail
	end
	if not tail then return nil end
	local at = tonumber(data.at)
	if at and at - tail.t > WEB_GONE then return nil, 0, at end
	return tail.p, tail.q, tail.t
end

--------------------------------------------------------------------------------
-- Names (the window's search)
--------------------------------------------------------------------------------

-- Every plain item the scans have priced, by name. Reports 20261210-052126 and -052515 ("..."): the search asked the Prices tab's name index, which learns names only while its own page
-- is up - so it knew what the client had met already, the bags' items. Now the window keeps its own: the web data's
-- names at once (when downloaded: every item of the house), and the client is asked for each other priced item,
-- NAME_STEP every NAME_TICK s while the window is open (GetItemInfo asks the server for an item the client has not
-- met; GET_ITEM_INFO_RECEIVED brings its name).
local NAME_STEP, NAME_TICK = 60, 0.2
local lowerNames, shownNames, nameCount = {}, {}, 0 -- itemID -> name in small letters / as written; how many
local toAsk, askAt, nameTicker
local nameEvents = CreateFrame("Frame")

function TD.LearnName(itemID, name)
	if type(itemID) ~= "number" or type(name) ~= "string" or name == "" or lowerNames[itemID] then return end
	lowerNames[itemID], shownNames[itemID] = name:lower(), name
	nameCount = nameCount + 1
end
function TD.Names() return lowerNames, nameCount end
function TD.NameOf(itemID) return shownNames[itemID] end

nameEvents:SetScript("OnEvent", Guard(function(_, _, itemID, success)
	itemID = Plain(itemID, "number")
	if itemID and success ~= false and not lowerNames[itemID] then TD.LearnName(itemID, Plain(ns.Call(C_Item.GetItemInfo, itemID), "string")) end
end))

-- The window opened: the names start (or go on) coming.
function TD.StartNames()
	local data = TD.Web()
	if data and type(data.names) == "table" and not data.namesRead then
		data.namesRead = true
		for itemID, name in pairs(data.names) do TD.LearnName(itemID, name) end
	end
	if not toAsk then
		toAsk, askAt = {}, 1
		for key in pairs(A.House()) do
			local itemID = not key:find("[+:]") and tonumber(key)
			if itemID and not lowerNames[itemID] then toAsk[#toAsk + 1] = itemID end
		end
	end
	nameEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	if nameTicker or askAt > #toAsk then return end
	nameTicker = C_Timer.NewTicker(NAME_TICK, Guard(function()
		for _ = 1, NAME_STEP do
			local itemID = toAsk[askAt]
			if not itemID then
				nameTicker:Cancel()
				nameTicker = nil
				return
			end
			askAt = askAt + 1
			if not lowerNames[itemID] then TD.LearnName(itemID, Plain(ns.Call(C_Item.GetItemInfo, itemID), "string")) end
		end
	end))
end

-- The window closed: nothing is asked or heard while it is.
function TD.StopNames()
	if nameTicker then nameTicker:Cancel() nameTicker = nil end
	nameEvents:UnregisterAllEvents()
end

--------------------------------------------------------------------------------
-- The normal price
--------------------------------------------------------------------------------

-- 0.99.494: what an item usually stands at - the median of its lowest listing, hour by hour, over the newest
-- NORMAL_HOURS hours anything is known of, none older than NORMAL_OLD. The snipes and a bid are measured against it
-- (FindSnipes, BuyRisk), so a lone dear listing with a dearer one behind it is no bargain.
--   From the web data's hours (the downloader reads the player's own faction's house) and the watch's own ticks at
--   that house, the newer of the two per hour. At the neutral house the web data alone when there is any - what the
--   card goes for at home is what it is worth there too - else the ticks made at the neutral house.
--   nil with fewer than NORMAL_MIN hours known: the callers say "no price history", they never pass it in silence.
-- Why 24 hours: his 100 purchases of 2026-12-08..12 against the site's hourly lowest (data-sources/
-- trader-study-2026-12-12, flow/bought.json and lab/data) - the median purchase stood at 1.00 of the 24 hour median,
-- nine of ten at or under 1.19, three over 1.5; against 72 hours 88 of 100 stood over 1.5 (prices rose 266% in those
-- days). And over 37 items the lowest listing stood over 1.5 times its 24 hour median in 16% of all hours: the cheap
-- ones had sold out and a dear one was the lowest - the hours this is for.
local NORMAL_HOURS, NORMAL_MIN, NORMAL_OLD, NORMAL_KEEP = 24, 6, 3 * 86400, 60
local normals = {} -- itemID -> { at = GetTime(), price = copper or false, hours }
function TD.Normal(itemID)
	local hit = normals[itemID]
	if hit and GetTime() - hit.at < NORMAL_KEEP then return hit.price or nil, hit.hours end
	local now = GetServerTime()
	local byHour, any = {}, false
	local function Put(at, price)
		if type(at) == "number" and type(price) == "number" and price > 0 and now - at <= NORMAL_OLD and at - now <= 3600 then
			byHour[math.floor(at / 3600)], any = price, true
		end
	end
	-- (0.99.503: the player's own faction's house by its name - the file holds three houses now)
	for _, row in ipairs(TD.WebRows(itemID, "hours", TD.Home()) or {}) do Put(row.t, row.p) end
	if not (any and A.AtNeutral()) then
		local list = Ticks(itemID, false)
		for i = 1, list and #list - 2 or 0, 3 do Put(list[i], list[i + 1]) end -- (oldest first: an hour's last look stands)
	end
	local hours = {}
	for hour in pairs(byHour) do hours[#hours + 1] = hour end
	table.sort(hours, function(a, b) return a > b end)
	local prices = {}
	for index = 1, math.min(#hours, NORMAL_HOURS) do prices[index] = byHour[hours[index]] end
	local price
	if #prices >= NORMAL_MIN then
		table.sort(prices)
		local mid = math.floor((#prices + 1) / 2)
		price = #prices % 2 == 1 and prices[mid] or math.floor((prices[mid] + prices[mid + 1]) / 2)
	end
	normals[itemID] = { at = GetTime(), price = price or false, hours = #prices }
	return price, #prices
end
-- (new web data, another house, the harness: what was kept is let go)
function TD.ForgetNormals() wipe(normals) end

-- Whether a bid of `unit` copper for the item is asked about before it is sent (Trader.lua's PlaceBuy): "over" - more
-- than BUY_ASK times its normal price - or "blind" - no normal price known; then the normal price. nil: fine.
local BUY_ASK = 1.5
function TD.BuyRisk(itemID, unit)
	local normal = TD.Normal(itemID)
	if not normal then return "blind" end
	if unit > normal * BUY_ASK then return "over", normal end
	return nil, normal
end

--------------------------------------------------------------------------------
-- Candles
--------------------------------------------------------------------------------

-- The candles of an item in a time frame, oldest first: { { t = the frame's start, o, h, l, c, q = units listed at
-- its close, v = units sold in it (nil: not known), web = true when only web data made it } }.
--   A day: the web's own daily candle (open, high, low, close and units sold - kept by the downloader for good); a
--     day without one comes from your own full scans (the Prices tab's history) and from the hours after the last.
--   An hour: the web's hourly row - it opens where the hour before closed, closes at its cheapest listing, and its
--     wick reaches the dearest and the cheapest unit sold in it; the units sold are its volume.
--   Under an hour nobody has anything (Blizzard publishes each house about once an hour): the hours stand as steps,
--     marked web so the chart draws them dimmer, the newest STEP_MAX frames at most.
--   The watch's ticks count in every frame, and a stretch of watching fills the frames it spans without a change
--     (the price stood still) - never across a stop.
-- faction (0.99.503): the house whose candles these are - its web rows; your own scans and the watch's ticks are
-- of the house you stand at and count for that one only. nil: the web file's own house with the ticks, as before.
function TD.Candles(itemID, seconds, faction)
	local here = faction == nil or faction == TD.Here()
	local byStart, order = {}, {}
	local function Put(at, price, units, isWeb)
		local start = math.floor(at / seconds) * seconds
		local c = byStart[start]
		if not c then
			c = { t = start, o = price, h = price, l = price, c = price, q = units, web = isWeb or nil }
			byStart[start] = c
			order[#order + 1] = c
			return c
		end
		if price > c.h then c.h = price end
		if price < c.l then c.l = price end
		c.c, c.q = price, units
		if not isWeb then c.web = nil end
		return c
	end
	local hours = TD.WebRows(itemID, "hours", faction) or {}
	if seconds >= 86400 then
		local entry = here and A.Entry and A.Entry(tostring(itemID))
		for _, d in ipairs(type(entry) == "table" and type(entry.days) == "table" and entry.days or {}) do
			if d.price and d.price > 0 and d.day then Put(ns.AuctionPrices.Midday(d.day), d.price, 0, true) end
		end
		local days = TD.WebRows(itemID, "days", faction) or {}
		for _, d in ipairs(days) do
			if (d.c or 0) > 0 then
				local start = math.floor(d.t / seconds) * seconds
				local c = byStart[start]
				if not c then
					c = { t = start }
					byStart[start] = c
					order[#order + 1] = c
				end
				local open = (d.o or 0) > 0 and d.o or d.c
				c.o, c.c, c.q, c.v, c.web = open, d.c, d.q or 0, d.s or 0, true
				c.h = math.max(open, d.c, d.h or 0)
				c.l = math.min(open, d.c, (d.l or 0) > 0 and d.l or d.c)
			end
		end
		-- the hours after the last daily candle (today, or a day the site has not closed yet)
		local lastDay = days[#days] and days[#days].t or 0
		for _, row in ipairs(hours) do
			if row.p > 0 and row.t >= lastDay + 86400 then
				local c = Put(row.t, row.p, row.q, true)
				c.v = (c.v or 0) + (row.s or 0)
			end
		end
	elseif seconds >= 3600 then
		for _, row in ipairs(hours) do
			if row.p > 0 then
				local c = Put(row.t, row.p, row.q, true)
				if (row.hi or 0) > c.h then c.h = row.hi end
				if (row.lo or 0) > 0 and row.lo < c.l then c.l = row.lo end
				c.v = (c.v or 0) + (row.s or 0)
			end
		end
	else
		local budget = STEP_MAX
		for i = #hours, 1, -1 do
			local point, after = hours[i], hours[i + 1]
			if point.p > 0 then
				local from = math.floor(point.t / seconds) * seconds
				local to = (after and math.min(after.t, point.t + 7200) or point.t + 3600) - seconds
				for start = to - (to % seconds), from, -seconds do
					if budget <= 0 then break end
					Put(start, point.p, point.q, true)
					budget = budget - 1
				end
			end
			if budget <= 0 then break end
		end
	end
	local list = here and Ticks(itemID, false)
	if list then
		local prevAt, prevPrice, prevUnits
		for i = 1, #list, 3 do
			local at, price, units = list[i], list[i + 1], list[i + 2]
			if prevAt and prevPrice > 0 then
				-- the price stood from the last look to this one (or to the stop): every frame between carries it
				local from = math.floor(prevAt / seconds) * seconds + seconds
				local to = math.floor(at / seconds) * seconds
				local steps = 0
				for start = from, (price > 0 and to - seconds or to), seconds do
					if not byStart[start] or byStart[start].web then Put(start, prevPrice, prevUnits) end
					steps = steps + 1
					if steps > 2000 then break end
				end
			end
			if price > 0 then
				local c = Put(at, price, units)
				-- a frame opens where the last one closed while the watching went on
				if prevAt and prevPrice > 0 and c.o == price and c.h == price and c.l == price and math.floor(prevAt / seconds) * seconds < c.t then
					c.o = prevPrice
					if prevPrice > c.h then c.h = prevPrice end
					if prevPrice < c.l then c.l = prevPrice end
				end
			end
			prevAt, prevPrice, prevUnits = at, price, units
		end
	end
	table.sort(order, function(a, b) return a.t < b.t end)
	-- a web frame opens where the one before closed (an hour's row is one price by itself)
	for i = 2, #order do
		local c, before = order[i], order[i - 1]
		if c.web and seconds < 86400 and c.t - before.t <= seconds * 2 and c.o == c.c then
			c.o = before.c
			if c.o > c.h then c.h = c.o end
			if c.o < c.l then c.l = c.o end
		end
	end
	-- Your own trades (0.99.524, report 20261214-195807: "..."): the web data looks at the house once an hour and misses what happens between - it had 16g and "0 sold" in
	-- the hour he sold one at 35g. What you paid or got is a price the item went for: the frame's wick reaches it, and
	-- the units sold are at least yours. A frame without a candle gets one, within the chart's own time.
	-- (After the loop above: your price is no close the next frame opens at.)
	if here and order[1] then
		local from, added, own = order[1].t, false, {}
		for _, m in ipairs(TD.Marks(itemID)) do
			local start = math.floor(m.t / seconds) * seconds
			if start >= from and m.p > 0 then
				local c = byStart[start]
				if not c then
					c = { t = start, o = m.p, h = m.p, l = m.p, c = m.p, q = 0 }
					byStart[start], added = c, true
					order[#order + 1] = c
				end
				if m.p > c.h then c.h = m.p end
				if m.p < c.l then c.l = m.p end
				own[c] = (own[c] or 0) + m.n
				if seconds >= 3600 then c.v = math.max(c.v or 0, own[c]) end
			end
		end
		if added then table.sort(order, function(a, b) return a.t < b.t end) end
	end
	return order
end

-- Your own purchases and sales of an item on every character, oldest first, for the chart's marks (Bought.lua's
-- logs): { { t, kind = "buy" | "sell", p = the price of one, n = how many } }.
function TD.Marks(itemID)
	local out = {}
	local store = A.Store()
	local name = C_Item and C_Item.GetItemInfo and Plain(ns.Call(C_Item.GetItemInfo, itemID), "string")
	for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.id == itemID and (e.n or 0) > 0 and e.t then out[#out + 1] = { t = e.t, kind = "buy", p = (e.c or 0) / e.n, n = e.n } end
		end
	end
	for _, log in pairs(type(store.soldLog) == "table" and store.soldLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and (e.id == itemID or (e.id == nil and name ~= nil and e.name == name)) and (e.n or 0) > 0 and e.t then
				out[#out + 1] = { t = e.t, kind = "sell", p = (e.c or 0) / e.n, n = e.n }
			end
		end
	end
	table.sort(out, function(a, b) return a.t < b.t end)
	return out
end

--------------------------------------------------------------------------------
-- The watch
--------------------------------------------------------------------------------

local state = {}   -- itemID -> { at, seen, lowest, other, mine = { { id, unit } }, myLowest, units, auctions, rows, status, commodity, reason }
local asked = {}   -- itemID -> GetTime() of a search still out
local lastAsk = {} -- itemID -> GetTime() of its last search
local alerted = {} -- auctionID (or "c" .. itemID .. ":" .. price) -> true: said once
local ticker, pageUp, open
local held         -- the pointer is on a button that posts, cancels or buys: the watch starts nothing (TD.Hold)
local focus        -- the item the window shows (TD.Focus)
local dirty = {}   -- itemID -> true: the one search saw it change, or a press changed it - searched next
local keys = {}    -- itemID -> "itemLevel:itemSuffix", the key its own search answered under
local lastSend = 0 -- GetTime() of the watch's last message
-- The one search for all (see the head): out = one is out, at = GetTime() of its last answer, seen = itemID ->
-- { min, qty } in that answer, covered = itemID -> true once an answer held the item, proven = an answer has held a
-- watched item, fails = answers missing or empty in a row, off = not asked again this session.
local bulk = { seen = {}, covered = {}, fails = 0 }

function TD.State(itemID) return state[itemID] end

-- 0.99.490 (report 20261212-014833, "..."; traderTrace and liveTrace
-- 01:46-01:48: four Buy presses on one live auction did nothing - the client never sent the bid: no QUEUED, no
-- error - and the fifth bought it). Each of the four had a list search (the one search for all of 0.99.488, a
-- browse) between the item's own search and the press; the fifth had none. So a bid is only taken for an auction of
-- an item search the client still holds, and a browse answer makes it let go of those. Another item's search or a
-- reading of your auctions in between does no harm (both stood before the press that worked).
--   browseAt: GetTime() of the last browse answer heard, whoever asked (ours, Live.lua's, the player's own).
--   Fresh(itemID): the item's own search answered after it - only then is a bid sent (Trader.lua PlaceBuy).
--   Buyable(itemID): it has a snipe, or a listing at or under its Buy under. While any item is buyable the one
--     search for all rests (the watch goes on one item after the other, as before 0.99.488), and a browse answer that
--     comes anyway is followed by the buyable items' own searches at once.
local browseAt = 0
function TD.Fresh(itemID)
	local s = state[itemID]
	-- (not while the one search for all is out: its answer is on its way and takes the bid with it - review 0.99.493)
	return s ~= nil and s.seen ~= nil and s.seen > browseAt and not bulk.out
end
function TD.Buyable(itemID)
	local s = state[itemID]
	if not (s and s.at) or s.commodity then return false end
	if snipes[itemID] and #snipes[itemID] > 0 then return true end
	local under = TD.Under(itemID)
	if TD.PickLeft(itemID) == 0 then return false end
	return under ~= nil and s.other ~= nil and s.other <= under
end
-- 0.99.494 (report 20261212-033515, "..."; liveTrace 03:47-03:52 and 04:12-04:14: 458
-- single searches and not one search for all): the one search rested while ANY item had a listing at or under its
-- Buy under - Three of Warlords stood at 10g with a limit of 10g, for hours, and every item was searched by itself
-- (the list's foot: "All checked within 55 s"). A bid is only ever sent for the item the window shows and for a
-- snipe, so only those keep the one search waiting, and only while a purchase may be near:
--   the shown item, when Buy would take a listing: BUY_REST s after the last sign of interest (the pointer on a
--     button, an item picked, a limit written);
--   a snipe: BUY_REST s after the newest one was said - the time to reach its Buy.
-- After that the one search goes on - less often the more there is to buy (Step) - and what a bid may be sent for
-- (Wanted) is searched again after each of its answers (OnBrowse) and when the pointer comes to a button (Hold).
local interest = -math.huge -- GetTime() of the last sign that a purchase of the shown item may come
local alertAt = -math.huge  -- GetTime() of the newest snipe's alert
function TD.Interest() interest = GetTime() end
local function Wanted(itemID)
	if snipes[itemID] and #snipes[itemID] > 0 then return true end
	return itemID == focus and TD.Buyable(itemID)
end
local restSaid = {} -- itemID -> GetTime() its rest was last written in the trace (REST_SAY s apart at most)
local REST_SAY = 600
local function BuyWaits()
	local now, why = GetTime(), nil
	if focus and now - interest <= BUY_REST and TD.Buyable(focus) then
		why = focus
	elseif now - alertAt <= BUY_REST then
		for _, itemID in ipairs(Store().order) do
			if snipes[itemID] and #snipes[itemID] > 0 then why = itemID break end
		end
	end
	if not why then return false end
	if now - (restSaid[why] or -math.huge) > REST_SAY then
		restSaid[why] = now
		TD.Trace(("the one search for all rests up to %d s: item %d may be bought (%s)"):format(BUY_REST, why,
			why == focus and "the item shown" or "a new snipe"))
	end
	return true
end
-- Whether the client's own item search results hold the auction now: the trace's word at a Buy press, so the next
-- report says what the client had ("held", "not held (N rows)").
function TD.ClientHolds(itemID, auctionID)
	local AH = C_AuctionHouse
	if not (AH.GetNumItemSearchResults and AH.GetItemSearchResultInfo and AH.MakeItemKey) then return "not known" end
	local level, suffix = (keys[itemID] or ""):match("^(%d+):(%d+)$")
	local key = AH.MakeItemKey(itemID, tonumber(level) or 0, tonumber(suffix) or 0)
	local n = Plain(ns.Call(AH.GetNumItemSearchResults, key), "number") or 0
	for index = 1, n do
		local info = ns.Call(AH.GetItemSearchResultInfo, key, index)
		if type(info) == "table" and Plain(info.auctionID, "number") == auctionID then return "held" end
	end
	return ("not held (%d rows)"):format(n)
end
-- A search of the item is out now (the window's small spinner).
function TD.Asking(itemID) return asked[itemID] ~= nil and GetTime() - asked[itemID] < ANSWER_WAIT end

-- "undercut": one of yours is listed and somebody is under your cheapest; "tied": at the same price; "lowest": yours
-- is the cheapest; "none": you list none.
local function Status(s)
	if not s.myLowest then return "none" end
	if not s.other then return "lowest" end
	if s.other < s.myLowest then return "undercut" end
	if s.other == s.myLowest then return "tied" end
	return "lowest"
end
local CUT_RANK = { lowest = 1, tied = 2, undercut = 3 } -- (how far from the cheapest yours stands; "none" has no place)

--------------------------------------------------------------------------------
-- Your own auctions, as the game lists them
--------------------------------------------------------------------------------

-- 0.99.488 (reports 20261211-152720, -233445, traderTrace 23:34 and 23:48: "..." -
-- then the same auction cancelled at once after a visit to Blizzard's Auctions page; a card posted at 23:48:36 was
-- refused forty times): C_AuctionHouse.CanCancelAuction answers from the client's list of your auctions, and that
-- list is only as new as its last reading - Blizzard reads it when its Auctions page opens. The Trader now reads it
-- itself (QueryOwnedAuctions through Live.lua's queue): when the window opens, after every post, sale and cancel, and
-- at a Cancel press on an auction the list does not hold yet. The list also says which of yours are sold and wait
-- for their money (never cancelled, never counted as on sale) and how long each has left.
--   owned.list: { { id, itemID, unit = the buyout, quantity, sold, left = seconds } } in the game's order;
--   owned.byID: by auction; owned.at: GetTime() of the last reading (nil: never read this visit).
local SOLD = Enum and Enum.AuctionStatus and type(Enum.AuctionStatus.Sold) == "number" and Enum.AuctionStatus.Sold or 1
local owned = { list = {}, byID = {} }
local ownedOut, ownedDone -- a reading is out; GetTime() of the last one answered
local ownedOwed, ownedTimer -- a reading was asked for while it could not go; its timer is set
local ownedAsked            -- GetTime() of a reading the Trader sent that is not answered yet
local OWNED_ANSWER = 15     -- seconds a list heard after it counts as that reading's answer

function TD.Owned() return owned end
-- What the list read last says of an auction: "sold", "active", or nil when it does not hold it.
function TD.OwnedKnows(id)
	local a = id and owned.byID[id]
	return a and (a.sold and "sold" or "active") or nil
end

-- answer: the list is what a reading asked for came back with (the harness passes it; the event's handler below
-- tells by ownedAsked) - then what it no longer holds has left, and a sale heard takes its auction's price
-- (0.99.507, TraderSales.lua TS.Listed). A list the game sends unasked only adds what is on sale.
function TD.ReadOwned(answer)
	local list, byID = {}, {}
	local got = ns.Call(C_AuctionHouse.GetOwnedAuctions)
	if type(got) == "table" then
		for _, info in ipairs(got) do
			local key = type(info) == "table" and type(info.itemKey) == "table" and info.itemKey or nil
			local id, itemID = key and Plain(info.auctionID, "number"), key and Plain(key.itemID, "number")
			if id and itemID then
				local a = { id = id, itemID = itemID, sold = Plain(info.status, "number") == SOLD, quantity = Plain(info.quantity, "number") or 1,
					unit = Plain(info.buyoutAmount, "number"), left = Plain(info.timeLeftSeconds, "number") }
				list[#list + 1] = a
				byID[id] = a
			end
		end
	end
	owned.list, owned.byID, owned.at = list, byID, GetTime()
	if type(got) == "table" and ns.TraderSales then
		-- (the game holds more of yours than it sent - C_AuctionHouse.HasFullOwnedAuctionResults - : nothing is "gone")
		local whole = type(C_AuctionHouse.HasFullOwnedAuctionResults) ~= "function" or ns.Call(C_AuctionHouse.HasFullOwnedAuctionResults) ~= false
		ns.TraderSales.Listed(list, answer and whole or false)
	end
end

-- How many of yours are up, and for how many of them the state's word is true (0.99.521, report 20261214-170826: "7 Low"
-- stood over one that was the cheapest and seven somebody was under): lowest - under everybody else's; tied - at their
-- lowest. An auction just posted counts too (its row has no auction id yet, so s.mine does not hold it).
function TD.Stand(s)
	local up, best = 0, 0
	local function Count(unit, n)
		up = up + n
		if not s.other or unit < s.other or (s.status == "tied" and unit == s.other) then best = best + n end
	end
	if s.commodity then
		for _, a in ipairs(s.mine or {}) do Count(a.unit, 1) end
	else
		for _, row in ipairs(s.rows or {}) do
			local unit = Plain(row.unit, "number")
			local listed = row.own and row.auctionID and owned.byID[row.auctionID]
			if row.own and unit and unit > 0 and not (listed and listed.sold) then Count(unit, Plain(row.quantity, "number") or 1) end
		end
	end
	return up, best
end

-- An auction cancelled: off the list until the next reading.
function TD.OwnedDrop(id)
	if not (id and owned.byID[id]) then return end
	owned.byID[id] = nil
	for index, a in ipairs(owned.list) do
		if a.id == id then table.remove(owned.list, index) break end
	end
end

-- Reads the list again (only with the Trader's window up: a reading clears the selection on Blizzard's Auctions
-- page). One at a time, and OWNED_REST s apart at least unless `now` (a press waits for it).
-- A reading asked for while one is out, or within the rest, is owed: it goes when that ends (a post made right after
-- a reading would else stay out of the list, and its first Cancel be asked for twice).
local OWNED_REST = 3
local function OwedLater(seconds)
	if ownedTimer then return end
	ownedTimer = true
	C_Timer.After(seconds, Guard(function()
		ownedTimer = nil
		if ownedOwed then TD.AskOwned(true) end
	end))
end
function TD.AskOwned(now)
	if not (open and pageUp) or type(C_AuctionHouse.QueryOwnedAuctions) ~= "function" then return false end
	if ownedOut then ownedOwed = true return false end
	local wait = not now and ownedDone and OWNED_REST - (GetTime() - ownedDone) or 0
	if wait > 0 then
		ownedOwed = true
		OwedLater(wait)
		return false
	end
	ownedOwed, ownedOut, ownedAsked = nil, true, GetTime()
	local order = Enum.AuctionHouseSortOrder
	local sorts = { { sortOrder = order.Name, reverseSort = false }, { sortOrder = order.Price, reverseSort = false } }
	ns.AuctionLive.Raw("traderowned", function() C_AuctionHouse.QueryOwnedAuctions(sorts) end, "OWNED_AUCTIONS_UPDATED", function(_, _, _, reason)
		ownedOut, ownedDone = nil, GetTime()
		if reason and reason ~= "cancelled" then TD.Trace("your auctions: no answer (" .. tostring(reason) .. ")") end
		if ownedOwed then OwedLater(OWNED_REST) end
	end, { who = "trader-own" })
	return true
end

--------------------------------------------------------------------------------
-- An item's state
--------------------------------------------------------------------------------

-- The item's snipes from its state's rows; a new one (said once per auction; sold by the unit: once per price) fires
-- "alert".
local function Resnipe(itemID, s)
	local found = TD.FindSnipes(s.rows, not s.commodity and TD.SnipePct() or nil, TD.Alert(itemID), TD.Normal(itemID))
	local fresh = false
	for _, snipe in ipairs(found) do
		snipe.itemID = itemID
		local key = snipe.id or ("c" .. itemID .. ":" .. snipe.unit)
		-- (0.99.497: not for an item's row that waits for its next id - the rest of a row just bought from, known already)
		if not alerted[key] then alerted[key], fresh = true, fresh or snipe.id ~= nil or s.commodity == true end
	end
	snipes[itemID] = found
	s.alert = #found > 0
	if fresh then
		alertAt = GetTime() -- (a purchase may be near: the one search for all rests a while, BuyWaits)
		Fire("alert", itemID)
	end
end

function TD.SetSnipePct(pct)
	pct = Plain(pct, "number")
	Store().snipePct = pct and math.max(5, math.min(90, math.floor(pct))) or nil
	for _, itemID in ipairs(Store().order) do
		local s = state[itemID]
		if s and s.rows then
			Resnipe(itemID, s)
			if TD.Buyable(itemID) and not TD.Fresh(itemID) then dirty[itemID] = true end
		end
	end
	Fire("list")
end

-- A snipe was bought (or tried): off the list until the next answer says what is left.
function TD.DropSnipe(itemID, id)
	local list = snipes[itemID]
	for index, snipe in ipairs(list or {}) do
		if snipe.id == id then table.remove(list, index) break end
	end
	if state[itemID] then state[itemID].alert = list ~= nil and #list > 0 end
end

-- The state's sums from its rows: the lowest listing, somebody else's lowest (and that auction), yours (the cheapest,
-- and each with its auction for a cancel), the units and auctions listed, the status. One of yours that the game
-- lists as sold (it waits for its money) is not on sale: left out.
local function Recount(s, itemID)
	s.lowest, s.other, s.myLowest, s.units, s.auctions, s.mine = nil, nil, nil, 0, 0, {}
	local cheapestOther
	for _, row in ipairs(s.rows) do
		local unit = Plain(row.unit, "number")
		local sold = row.own and row.auctionID and owned.byID[row.auctionID] and owned.byID[row.auctionID].sold
		if unit and unit > 0 and not sold then
			s.units = s.units + (Plain(row.quantity, "number") or 1)
			s.auctions = s.auctions + 1
			if not s.lowest or unit < s.lowest then s.lowest = unit end
			if row.own then
				if not s.myLowest or unit < s.myLowest then s.myLowest = unit end
				if row.auctionID then s.mine[#s.mine + 1] = { id = row.auctionID, unit = unit } end
			elseif not s.other or unit < s.other then
				s.other, cheapestOther = unit, row
			end
		end
	end
	s.cheapest = cheapestOther -- somebody else's cheapest auction (items: auctionID and bid for a purchase)
	-- (0.99.489) what is sold by the unit: its rows name no auction, so yours on sale - each with its auction, for a
	-- cancel - come from the game's list of your auctions
	-- Whether the game's amount for one of those is the price of one unit or of the stack is not known on Forever
	-- (Auctions.lua's head: "not measured for owned commodities"), so it is matched against the search's rows that
	-- hold units of yours: the same number - per unit; the row's price times the stack - the stack's. Neither: left
	-- out (no state, no Cancel undercut for it; its own Cancel in My auctions stays) and said once in the trace.
	if s.commodity and itemID and owned.at then
		for _, a in ipairs(owned.list) do
			if a.itemID == itemID and not a.sold and a.unit then
				local unit
				for _, row in ipairs(s.rows) do
					local each = Plain(row.unit, "number")
					if each and (row.own or (Plain(row.ownUnits, "number") or 0) > 0) then
						if each == a.unit then unit = each break end
						if each * a.quantity == a.unit then unit = each end
					end
				end
				if unit then
					s.mine[#s.mine + 1] = { id = a.id, unit = unit }
					if not s.myLowest or unit < s.myLowest then s.myLowest = unit end
				elseif not s.unitSaid then
					s.unitSaid = true
					TD.Trace(("item %d, sold by the unit: your auction %d reads %d for %d units and no row of yours stands at that price - left out"):format(itemID, a.id, a.unit, a.quantity))
				end
			end
		end
	end
	s.status = Status(s)
end

-- 0.99.514 (reports 20261213-201750 to 201917: "..."): auction 616672181 was listed in every search and refused with error 4 at every bid - on Blizzard's own
-- Buy page too ("The item was not found"). An auction the game refused that way is left out of this visit's answers: no
-- row, no snipe, no lowest price to undercut.
local dead = {} -- auctionID -> true
function TD.Dead(itemID, auctionID)
	if not auctionID then return end
	dead[auctionID] = true
	TD.Trace(("item %d: auction %s is not there (error 4) - hidden for this visit"):format(itemID, tostring(auctionID)))
	TD.DropSnipe(itemID, auctionID)
	TD.DropRow(itemID, auctionID)
end

-- An answer of Live.lua for a watched item (rows: cheapest first, row.own = ours).
-- (0.99.506, report 20261212-163333, "...") cut: the game gave only the first
-- part of the item's listings (Live.lua's `full` false) - whether that happens for his cards is not known, so the
-- trace says it once an item a visit and the order panel's count carries a "+" (s.cut).
function TD.OnAnswer(itemID, rows, isCommodity, reason, cut)
	asked[itemID] = nil
	if not Store().watch[itemID] then return end
	local s = state[itemID] or {}
	state[itemID] = s
	s.reason = reason
	if reason then Fire("state", itemID) return end
	dirty[itemID] = nil
	-- (a list of its own: a press changes it at once - DropRow, AddOwn - and Live.lua keeps the answer's for Sell)
	local own = {}
	for _, row in ipairs(rows or {}) do if not (row.auctionID and dead[row.auctionID]) then own[#own + 1] = row end end
	local had = s.rows ~= nil -- (an answer before this one, this visit)
	s.at, s.seen, s.rows, s.commodity = GetServerTime(), GetTime(), own, isCommodity and true or false
	if cut and not s.cut then TD.Trace(("item %d: the game's answer holds %d rows and is not all of its listings"):format(itemID, #own)) end
	s.cut = cut and true or nil
	-- 0.99.508 (report 20261213-070438: "..."): said when an ANSWER makes the state worse - yours the cheapest, then tied or under; tied, then under -
	-- and your cheapest has not gone up (it sold, ran out or was cancelled: nobody went under you). Not at the visit's
	-- first answer (nothing to compare with), and not from a press of your own (AddOwn, DropRow: those count anew
	-- without coming through here, and what they left is what the next answer is compared with).
	local was, wasMine = had and CUT_RANK[s.status] or nil, s.myLowest
	Recount(s, itemID)
	local is = CUT_RANK[s.status]
	if was and is and is > was and wasMine and s.myLowest and s.myLowest <= wasMine then
		TD.Trace(("item %d: %s - theirs %s, yours %s"):format(itemID, s.status, tostring(s.other), tostring(s.myLowest)))
		Fire("undercut", itemID)
	end
	TD.Tick(itemID, s.at, s.lowest or 0, s.units)
	Resnipe(itemID, s)
	Fire("state", itemID)
end

-- A press changed what is listed, known before the next search says so (0.99.488, reports 20261211-230910 "..." and traderTrace 23:04-23:09: Buy went on bidding on the auction just bought, or one already gone -
-- six "item not found" in a row - because the list stood still until its next search):
--   DropRow: an auction bought, cancelled or gone - off the rows, the sums made again (Buy takes the next cheapest).
--   AddOwn: `count` of yours posted at `unit` - on the rows as yours, without an auction until the next search.
local function Changed(itemID, s)
	Recount(s, itemID)
	Resnipe(itemID, s)
	Fire("state", itemID)
end
-- 0.99.497 (report 20261212-060545 and his 06:05 screenshot: nine rows, forty cards): a row of an item search is every
-- auction alike of one seller - "x5" - under ONE of their ids (Live.lua's rows; traderTrace 2026-12-12 03:34: eleven
-- purchases at one price, eleven ids, a search between each). DropRow took the whole row away after one card, so
-- the next press bid on the dearer row while four cheaper cards stood there. A row with more left is counted down
-- and its id let go (row.stale): nothing can be bid on it until the item's next search tells the next id, and that
-- search goes at once (TD.Confirm).
function TD.DropRow(itemID, auctionID)
	local s = state[itemID]
	if not (s and s.rows and auctionID) then return false end
	for index, row in ipairs(s.rows) do
		if row.auctionID == auctionID then
			local quantity = Plain(row.quantity, "number") or 1
			if quantity > 1 then
				row.quantity, row.total = quantity - 1, (Plain(row.unit, "number") or 0) * (quantity - 1)
				row.auctionID, row.stale = nil, true
			else
				table.remove(s.rows, index)
			end
			Changed(itemID, s)
			return true
		end
	end
	return false
end
function TD.AddOwn(itemID, unit, count)
	local s = state[itemID]
	unit = Plain(unit, "number")
	if not (s and s.rows and unit and unit > 0) then return false end
	for _ = 1, math.max(1, Plain(count, "number") or 1) do
		local at = #s.rows + 1
		for index, row in ipairs(s.rows) do
			if (Plain(row.unit, "number") or 0) > unit then at = index break end
		end
		table.insert(s.rows, at, { unit = unit, quantity = 1, total = unit, own = true })
	end
	Changed(itemID, s)
	return true
end

-- A browse answer was heard: what the client held of item searches is gone. What a bid may be sent for (Wanted: the
-- snipes' items, the shown item when Buy would take a listing) is searched again at once (a press's own kind of
-- search: it goes under a resting pointer too). (0.99.494: it was every item with a listing under its limit.)
-- (0.99.497: three counts - 0.99.496's first live visit said "222 searches for all ... 332 list searches of others
-- heard", more than our own: whether those follow our own answers or are somebody else's, the next trace tells)
local heard = { ours = 0, after = 0, other = 0 }
function TD.OnBrowse()
	browseAt = GetTime()
	if not open then return end
	-- (ours answers in this same frame: bulk.out still set, or OnBulk has just written bulk.at; "after": within two
	-- seconds of ours)
	if bulk.out or bulk.at == GetTime() then heard.ours = heard.ours + 1
	elseif bulk.at and GetTime() - bulk.at < 2 then heard.after = heard.after + 1
	else heard.other = heard.other + 1 end
	local any = false
	for _, itemID in ipairs(Store().order) do
		if Wanted(itemID) then
			any = true
			dirty[itemID] = true -- (first in the watch's line too, should the search asked for here be refused: one is out)
			TD.Ask(itemID, true)
		end
	end
	if any then Fire("fresh") end
end
-- An item's Buy under changed: its snipes are made again, and when a listing may be bought now, its own search is
-- made new first if a list search has come since.
function TD.UnderChanged(itemID)
	local s = state[itemID]
	if s and s.rows then Resnipe(itemID, s) end
	TD.Interest()
	if open and TD.Buyable(itemID) and not TD.Fresh(itemID) then TD.Ask(itemID, true) end
	Fire("state", itemID)
end

local singles = 0 -- searches of one item this visit (the trace's sum at its end)
function TD.Ask(itemID, urgent)
	if asked[itemID] and GetTime() - asked[itemID] < ANSWER_WAIT then return false end
	asked[itemID], lastAsk[itemID] = GetTime(), GetTime()
	lastSend = GetTime()
	singles = singles + 1
	Fire("ask", itemID)
	ns.AuctionLive.Price(itemID, function(_, rows, isCommodity, reason, info)
		-- the key the answer came under: the one search for all names the item by it
		local key = type(info) == "table" and type(info.answered) == "table" and info.answered[1]
		if not reason and type(key) == "string" then keys[itemID] = key end
		TD.OnAnswer(itemID, rows, isCommodity, reason, type(info) == "table" and info.full == false)
	end, urgent and true or nil, nil, nil, nil, { who = "trader", background = not (pageUp or urgent) or nil,
		noBrowse = function() return not pageUp end })
	return true
end

-- After a press's answer (0.99.488): the item is searched once more and your auctions read again - CONFIRM_REST s
-- after the last press, so a row of quick presses (post, post, post) meets a free Auction House each time. Until
-- then the item waits first in the watch's line.
-- (0.99.494) bought = the press bought one and Buy would take another: the search waits BUY_CONFIRM_REST s after the
-- last press instead, so a run of Buy presses is not met by the item's own search (it empties what the client holds
-- of the item until its answer, and a bid in that moment is not sent). The list is right meanwhile: the auction
-- bought left it at the press (DropRow).
local confirmSerial = 0
function TD.Confirm(itemID, bought)
	if itemID and Store().watch[itemID] then dirty[itemID] = true end
	confirmSerial = confirmSerial + 1
	local serial = confirmSerial
	-- (0.99.497) a row the purchase came from has more left, under ids only a search tells: at once - the long rest is
	-- for a run down rows of one auction each, where the next id is known already
	local rest = CONFIRM_REST
	local s = itemID and state[itemID]
	local waits = false
	for _, row in ipairs(s and s.rows or {}) do
		if row.stale then waits = true break end
	end
	if waits then rest = 0
	elseif bought and itemID and TD.Buyable(itemID) then rest = BUY_CONFIRM_REST end
	C_Timer.After(rest, Guard(function()
		if serial ~= confirmSerial or not open then return end
		if ns.AuctionLive.Paused() then TD.Confirm(itemID, bought) return end -- a press is out: after its answer
		if itemID and Store().watch[itemID] then TD.Ask(itemID, true) end
		TD.AskOwned()
	end))
end

--------------------------------------------------------------------------------
-- The one search for all
--------------------------------------------------------------------------------

-- The answer (reason nil: the browse rows are there; else no answer): which watched items it holds, each one's
-- lowest price and count against the answer before - a change, a new one or one gone is searched by itself next.
-- An answer that holds only other items is somebody else's browse (the player's own): not read.
function TD.OnBulk(reason, took)
	bulk.out = nil
	bulk.at = GetTime()
	local order = Store().order
	if reason then
		if reason ~= "timeout" then return end
		bulk.fails = bulk.fails + 1
		if bulk.fails >= (bulk.proven and BULK_FAILS * 3 or BULK_FAILS) then
			bulk.off = true
			TD.Trace(("one search for all: no answer %d times, back to one search per item"):format(bulk.fails))
		end
		return
	end
	local results = ns.Call(C_AuctionHouse.GetBrowseResults)
	local now, found, foreign = {}, 0, 0
	if type(results) == "table" then
		for _, result in ipairs(results) do
			local key = type(result) == "table" and type(result.itemKey) == "table" and result.itemKey or nil
			local itemID = key and Plain(key.itemID, "number")
			if itemID and Store().watch[itemID] then
				local min, qty = Plain(result.minPrice, "number") or 0, Plain(result.totalQuantity, "number") or 0
				local e = now[itemID]
				if not e then
					e = { min = 0, qty = 0 }
					now[itemID] = e
					found = found + 1
				end
				if min > 0 and (e.min == 0 or min < e.min) then e.min = min end
				e.qty = e.qty + qty
			elseif itemID then
				foreign = foreign + 1
			end
		end
	end
	if found == 0 and foreign > 0 then return end
	if found == 0 then
		-- nothing of the list in it: none is listed at all (possible), or the search does not answer by these keys
		local listed = false
		for _, itemID in ipairs(order) do
			local s = state[itemID]
			if s and s.at and (s.units or 0) > 0 then listed = true break end
		end
		if listed then
			bulk.fails = bulk.fails + 1
			if bulk.fails >= BULK_FAILS and not bulk.proven then
				bulk.off = true
				TD.Trace("one search for all: answered without any watched item, back to one search per item")
			end
		end
		return
	end
	bulk.fails = 0
	if not bulk.proven then
		bulk.proven = true
		TD.Trace(("one search for all: %d of %d items answered in %.1f s"):format(found, #order, took or 0))
	end
	for _, itemID in ipairs(order) do
		local e, before = now[itemID], bulk.seen[itemID]
		if e then
			bulk.covered[itemID] = true
			-- (sold by the unit: thousands of units come and go all the time - liveTrace 2026-12-12, the elixir searched
			-- after every answer; only its lowest price counts as a change)
			local byUnit = state[itemID] and state[itemID].commodity
			if before and (before.min ~= e.min or (before.qty ~= e.qty and not byUnit)) then dirty[itemID] = true end
			if not before and not (state[itemID] and state[itemID].at) then dirty[itemID] = true end
		elseif before then
			dirty[itemID] = true -- it was listed and is gone
		end
		bulk.seen[itemID] = e
	end
	Fire("bulk")
end

local function Bulk()
	local order = Store().order
	local list = {}
	for _, itemID in ipairs(order) do
		local level, suffix = (keys[itemID] or ""):match("^(%d+):(%d+)$")
		list[#list + 1] = C_AuctionHouse.MakeItemKey(itemID, tonumber(level) or 0, tonumber(suffix) or 0)
	end
	bulk.out = true
	bulk.count = (bulk.count or 0) + 1
	local sentAt = GetTime()
	lastSend = sentAt
	local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
	ns.AuctionLive.Raw("traderbulk", function() C_AuctionHouse.SearchForItemKeys(list, sorts) end, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function(_, _, _, why)
		TD.OnBulk(why, GetTime() - sentAt)
	end, { who = "trader-all" })
end

-- How old the item's price is, in seconds (nil: not seen this visit): since its own search, or since the last one
-- search for all that found it unchanged.
function TD.Age(itemID)
	local s = state[itemID]
	if not (s and s.seen) then return nil end
	local at = s.seen
	if bulk.proven and bulk.covered[itemID] and not dirty[itemID] and bulk.at and bulk.at > at then at = bulk.at end
	return GetTime() - at
end
-- The oldest price on the list, in seconds; nil while an item has none yet.
function TD.OldestAge()
	local oldest = 0
	for _, itemID in ipairs(Store().order) do
		local age = TD.Age(itemID)
		if not age then return nil end
		if age > oldest then oldest = age end
	end
	return oldest
end
-- Read only (the harness, the report): what the one search for all has come to.
function TD.BulkState() return bulk, dirty end

--------------------------------------------------------------------------------
-- The watch's steps
--------------------------------------------------------------------------------

-- The pointer is on a button that posts, cancels or buys (Trader.lua's Hand): the watch starts nothing, so the
-- Auction House is free when the click comes. What is out already answers; a press's own confirming search goes.
-- (0.99.494) The pointer coming to a button is a sign that a purchase may be near (BuyWaits), and what a bid may be
-- sent for is searched again now if a list search came after its own: its answer is there before the click.
function TD.Hold(on)
	held = on and true or nil
	if not (on and open) then return end
	TD.Interest()
	for _, itemID in ipairs(Store().order) do
		if Wanted(itemID) and not TD.Fresh(itemID) then TD.Ask(itemID, true) end
	end
end
function TD.Held() return held and true or false end
-- The item the window shows: searched by itself more often than the rest.
function TD.Focus(itemID)
	focus = itemID
	TD.Interest()
end

-- One step of the watch (every STEP_EVERY s while the Auction House is open). One message at a time is ours, MIN_GAP
-- s apart at least; Live.lua's queue and throttle do the rest. In this order:
--   1. an item that changed (the one search saw it, or a press did): the one that waited longest;
--   2. the one search for all, with the window up, BULK_EVERY s after its last answer;
--   3. the item that waited longest, when its round has come - ROUND_PAGE s with the window up (ROUND_BACK behind
--      another page); an item the one search covers: HEART s (the one the window shows: FOCUS_HEART).
-- Nothing starts while the pointer is on a button (TD.Hold) or a press waits for its answer (Live.lua's Pause).
-- (0.99.489) An item in a closed folder goes at the slow pace - but for the one the window shows.
local function Slow(itemID)
	if itemID == focus then return false end
	local id = TD.FolderOf(itemID)
	local f = id and TD.Folder(id)
	return f ~= nil and f.closed == true
end
local function Step()
	if not (open and TD.On()) or held or bulk.out or ns.AuctionLive.Paused() then return end
	local now = GetTime()
	if now - lastSend < MIN_GAP then return end
	local order = Store().order
	for _, itemID in ipairs(order) do
		if asked[itemID] and now - asked[itemID] < ANSWER_WAIT then return end -- ours is out: wait for it
	end
	local pick, oldest
	for _, itemID in ipairs(order) do
		local last = lastAsk[itemID] or -math.huge
		if dirty[itemID] and (not oldest or last < oldest) then pick, oldest = itemID, last end
	end
	if pick then TD.Ask(pick) return end
	-- (the one search starts when every item has had its own first answer: the key each is filed under comes with it;
	-- it rests while any item is buyable - its answer makes the client let go of what a bid needs, see TD.Fresh)
	local one = pageUp and not bulk.off and #order >= 2 and type(C_AuctionHouse.SearchForItemKeys) == "function"
	if one then
		for _, itemID in ipairs(order) do
			if not (state[itemID] and state[itemID].at) then one = false break end
		end
	end
	if one and BuyWaits() then one = false end
	-- (0.99.494) each item a bid may be sent for is searched again after the one search's answer: two seconds more
	-- between two of them per such item, six items' worth at most, so the messages stay well under the server's pace
	local wanted = 0
	if one then
		for _, itemID in ipairs(order) do if Wanted(itemID) then wanted = wanted + 1 end end
	end
	if one and now - (bulk.at or -math.huge) >= BULK_EVERY + 2 * math.min(6, wanted) then Bulk() return end
	for _, itemID in ipairs(order) do
		local last = lastAsk[itemID] or -math.huge
		local round = pageUp and not Slow(itemID) and ROUND_PAGE or ROUND_BACK
		if one and bulk.proven and bulk.covered[itemID] then round = itemID == focus and FOCUS_HEART or HEART end
		if now - last >= round and (not oldest or last < oldest) then pick, oldest = itemID, last end
	end
	if pick then TD.Ask(pick) end
end
TD.Step = Step

-- The Trader page is up (its own work: searched more often, your auctions read) or not (behind another page:
-- background).
function TD.PageUp(up)
	pageUp = up and true or false
	if pageUp then TD.AskOwned() end
end
-- (the harness: the Auction House counted as open or closed, without its events; and its closing as the game's event does it)
function TD.SetOpen(on) open = on and true or false end
function TD.Closed() TD.StopWatch() end

local events -- the frame of the watch's own events (made below)
local function Stop()
	if events then events:UnregisterEvent("CHAT_MSG_SYSTEM") end
	-- (0.99.494) what the visit's searching came to, for the next report: "does scanning all at once not work?"
	if open and ((bulk.count or 0) > 0 or singles > 0) then
		TD.Trace(("this visit: %d searches for all, %d of one item; list answers heard: %d ours, %d more within 2 s of ours, %d others"):format(
			bulk.count or 0, singles, heard.ours, heard.after, heard.other))
	end
	bulk.count, singles, interest, alertAt = nil, 0, -math.huge, -math.huge
	heard.ours, heard.after, heard.other = 0, 0, 0
	wipe(restSaid)
	TD.ForgetNormals() -- (the next visit may be to another house)
	open = false
	if ticker then ticker:Cancel() ticker = nil end
	local now = GetServerTime()
	for _, itemID in ipairs(Store().order) do TD.Tick(itemID, now, 0, 0) end
	wipe(asked)
	wipe(dead)
	wipe(snipes) -- nothing can be bought with the Auction House closed
	wipe(dirty)
	-- (0.99.493, review) what this visit saw is not what the next will find: the listings and their auctions go, so
	-- Buy and the lines' Cancel wait for a new answer instead of acting on old auctions (the list shows the last
	-- prices muted, TD.Last)
	wipe(state)
	TD.DropPicks() -- (0.99.508: a Buy under clicked on a listing was this visit's)
	browseAt = GetTime()
	held, ownedOut, ownedOwed, ownedAsked = nil, nil, nil, nil
	bulk.out, bulk.at = nil, nil
	-- (your auctions are read again at the next visit: sales and expiries happen meanwhile)
	owned.list, owned.byID, owned.at = {}, {}, nil
end

-- (0.99.507) the mails of your sales too: Bought.lua reads them into its log (itself only while the purchase log's own
-- switch is on; each mail is logged once, whoever reads), and the sales heard take their prices from it (TS.Join)
local ReadMailSoon = ns.Debounce(0.3, Guard(function()
	if not TD.On() then return end
	TD.ReadMail()
	if ns.AuctionBought and ns.AuctionBought.ReadMail then ns.AuctionBought.ReadMail() end
	if ns.TraderSales then ns.TraderSales.Join() end
end))
events = CreateFrame("Frame")
-- The Auction House is open: the watch runs, and the purchase line is heard (only while it is open).
local function Started()
	open = true
	SaveIds()
	if not ticker then ticker = C_Timer.NewTicker(STEP_EVERY, Guard(Step)) end
	events:RegisterEvent("CHAT_MSG_SYSTEM")
end
TD.StopWatch = Stop
events:SetScript("OnEvent", Guard(function(_, event, text)
	if event == "AUCTION_HOUSE_SHOW" then
		Started()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		Stop()
	elseif event == "CHAT_MSG_SYSTEM" then
		local itemID, count = TD.ParseWon(text)
		if itemID then TD.Purchase("chat", itemID, count) end
	elseif event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
		ReadMailSoon()
	elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
		TD.OnBrowse()
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		-- (ours, or Blizzard's Auctions page reading it: both are the list as it is now)
		local answer = ownedAsked ~= nil and GetTime() - ownedAsked < OWNED_ANSWER
		ownedAsked = nil
		TD.ReadOwned(answer)
		for itemID, s in pairs(state) do
			if s.rows and Store().watch[itemID] then Recount(s, itemID) end
		end
		Fire("owned")
	end
end))

-- 0.99.500 (report 20261212-061350: "..." - his alt's window was bronze, his main's slate): the Trader's settings in the options live in
-- each character's profile. The account's copy of them (the store's traderShared) makes them one:
--   at a character's login it takes the account's values where they differ from its own;
--   a value of its own that is not the module's default, with none in the account's copy yet, becomes the account's
--     (the first logins after this version: the main's slate must not lose to an alt's untouched bronze);
--   after that, a value CHANGED on a character is the account's (0.99.502: 0.99.500 wrote all three at every pass -
--     an alt with the untouched bronze look that changed the duration made bronze the account's look);
--   another profile chosen on a character is a login again: it takes the account's values.
-- Everything else of the Trader - the list, the folders, the limits, the prices seen, the ledger - was the account's
-- already (SpookieUIAuctionDB).
local SHARED = { "traderTab", "traderTheme", "duration" }
local sharedSeen    -- key -> this character's value at the last pass (nil before the login pass)
local sharedProfile -- the profile that pass was made in
-- login: start with the login pass again (the harness). Returns true when this character took a value.
function TD.ShareSettings(login)
	local db = A.db
	if type(db) ~= "table" then return false end
	local profile = ns.Profiles and ns.Profiles.Active and ns.Profiles.Active() or nil
	local first = login or sharedSeen == nil or profile ~= sharedProfile
	if first then sharedSeen = {} end
	sharedProfile = profile
	local store = A.Store()
	if type(store.traderShared) ~= "table" then store.traderShared = {} end
	local shared, took = store.traderShared, false
	local defaults = ns.modules.auction and ns.modules.auction.defaults or {}
	for _, key in ipairs(SHARED) do
		if first then
			if shared[key] ~= nil then
				if db[key] ~= shared[key] then db[key], took = shared[key], true end
			elseif db[key] ~= nil and db[key] ~= defaults[key] then
				shared[key] = db[key]
			end
		elseif db[key] ~= sharedSeen[key] then
			shared[key] = db[key]
		end
		sharedSeen[key] = db[key]
	end
	return took
end

-- With the module's other parts, at every settings change (AuctionHouse.lua ApplyTabs).
A.tabApply[#A.tabApply + 1] = function()
	-- (this character took the account's settings: every part of the module applies them - once, the next pass takes none)
	if TD.ShareSettings() then C_Timer.After(0, Guard(function() ns.RefreshModule("auction") end)) end
	if TD.On() then
		events:RegisterEvent("AUCTION_HOUSE_SHOW")
		events:RegisterEvent("AUCTION_HOUSE_CLOSED")
		if C_EventUtils.IsEventValid("OWNED_AUCTIONS_UPDATED") then events:RegisterEvent("OWNED_AUCTIONS_UPDATED") end
		if C_EventUtils.IsEventValid("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") then events:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end
		events:RegisterEvent("MAIL_SHOW")
		events:RegisterEvent("MAIL_INBOX_UPDATE")
		-- (turned on with the Auction House already open: the watch starts now, not at the next visit - review 0.99.493)
		if not open and AuctionHouseFrame and AuctionHouseFrame:IsShown() then Started() end
	else
		events:UnregisterAllEvents()
		if open then Stop() end
	end
end
