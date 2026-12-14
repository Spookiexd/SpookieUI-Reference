-- Bought: what you bought on the Auction House and what you paid (the user, 2026-12-10: "..." - until 0.99.465 nothing kept it: Deals kept the units left to sell, without a price). Each
-- purchase the game confirms is kept per character (SpookieUIAuctionDB.boughtLog[character], newest first, KEEP at
-- most): when, the item, how many, the total. It is a log and nothing else: the Trader window's panel reads it for
-- the item it shows. Until 0.99.479 an item's tooltip said "Bought 9 Dec - 20 x 1g 20s" too; the user, report
-- 20261210-054951: "..." - gone in 0.99.480.
--
-- How a purchase is seen. Nothing of Blizzard's is written: post-hooks on two C_AuctionHouse calls, and events.
--   * By the unit (a commodity): C_AuctionHouse.ConfirmCommoditiesPurchase(itemID, quantity) names the item and the
--     count - the post-hook the profession planner has had since 0.99.321 - the total is the price the server quoted
--     last (COMMODITY_PRICE_UPDATED: the unit price, the total; Blizzard_AuctionHouseBuyDialog.lua:140), and
--     COMMODITY_PURCHASE_SUCCEEDED makes it a purchase (COMMODITY_PURCHASE_FAILED: nothing kept).
--   * One auction (gear, a recipe): C_AuctionHouse.PlaceBid(auctionID, amount) names the auction and what was
--     offered, C_AuctionHouse.GetAuctionInfoByID says which item it is (Blizzard's own buyout dialog asks it the same,
--     Blizzard_AuctionHouseUtil.lua:668), and AUCTION_HOUSE_PURCHASE_COMPLETED(auctionID) makes it a purchase. A bid
--     that wins hours later is not seen: it comes by mail, with no event here.
-- What SpookieUI buys itself (Deals, the planner's F) goes through the same two calls.
-- Off = free: with the option off nothing is registered or hooked. On: one event from login (AUCTION_HOUSE_SHOW),
-- the purchase events only while the Auction House is open, the two hooks from the first visit.
-- Not seen in the game before 0.99.465: the last steps are kept for a report (SpookieUIAuctionDB.boughtTrace).

local _, ns = ...

local A = ns.Auction
local B = {}
ns.AuctionBought = B

local Guard = ns.Guard("auction bought")
local Plain = ns.Plain

local KEEP = 5000       -- purchases kept per character, and as many sales (the user, 2026-12-10: "a long history")
local WAIT = 30         -- seconds a confirm or a bid waits for the game's answer
local TRACE_KEEP = 30
B.KEEP = KEEP

-- Per character, like Deals' purchases: moved with a renamed key and cleared by Forget other characters (Core.lua).
ns.RegisterCharacterStore("boughtLog", function()
	local db = SpookieUIAuctionDB
	return type(db) == "table" and db.boughtLog or nil
end)

local newest -- itemID -> { entry, character } over every character (made when asked, dropped at a new purchase)

local function Note(text)
	local store = A.Store()
	if type(store.boughtTrace) ~= "table" then store.boughtTrace = {} end
	local trace = store.boughtTrace
	trace[#trace + 1] = date("%H:%M:%S") .. " " .. text
	while #trace > TRACE_KEEP do table.remove(trace, 1) end
end

-- This character's purchases, newest first.
function B.Log()
	local store = A.Store()
	if type(store.boughtLog) ~= "table" then store.boughtLog = {} end
	local key = ns.CharacterKey()
	if type(store.boughtLog[key]) ~= "table" then store.boughtLog[key] = {} end
	return store.boughtLog[key]
end

-- One purchase: the item, how many, what the whole purchase cost in copper, its link (one auction: which version).
function B.Add(itemID, count, total, link)
	itemID, count, total = Plain(itemID, "number"), Plain(count, "number"), Plain(total, "number")
	if not (itemID and count and count >= 1 and total and total > 0) then return nil end
	local log = B.Log()
	local entry = { t = GetServerTime(), id = itemID, n = count, c = math.floor(total + 0.5), l = Plain(link, "string") }
	table.insert(log, 1, entry)
	for i = #log, KEEP + 1, -1 do log[i] = nil end
	newest = nil
	return entry
end

-- The saved purchases changed under us (the harness puts the real ones back): the newest are looked up again.
function B.Forget() newest = nil end

-- Your newest purchase of an item on any character: the entry { t, id, n, c, l } and the character it was bought
-- on (nil: this one).
function B.Latest(itemID)
	if not newest then
		newest = {}
		local store = A.Store()
		local mine = ns.CharacterKey()
		for character, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
			for _, entry in ipairs(type(log) == "table" and log or {}) do
				local had = type(entry) == "table" and entry.id and newest[entry.id]
				if type(entry) == "table" and entry.id and (not had or (entry.t or 0) > (had[1].t or 0)) then
					newest[entry.id] = { entry, character ~= mine and character or nil }
				end
			end
		end
	end
	local found = newest[itemID]
	if found then return found[1], found[2] end
	return nil
end

--------------------------------------------------------------------------------
-- Sales (0.99.467, the user: "...")
--------------------------------------------------------------------------------

-- Each sale ends in a mail from the Auction House with its invoice: GetInboxInvoiceInfo(index) answers "seller", the
-- item's NAME (no item ID), the buyer, the price, the deposit that comes back and the house's cut - Blizzard's own
-- mail window reads it the same (MailFrame.lua:790). Read whenever the inbox is listed. A mail stays until its gold
-- is taken, so each is counted once: mails of one item and price that arrived within SAME_MAIL s are one group, and
-- a group is logged up to the most mails of it seen at one time (soldSeen, kept SEEN_DAYS days - a mail lives 30).
-- A sale is dated by its mail's arrival, worked out from the days the mail has left.
local SAME_MAIL, MAIL_DAYS, SEEN_DAYS = 90, 30, 32
ns.RegisterCharacterStore("soldLog", function()
	local db = SpookieUIAuctionDB
	return type(db) == "table" and db.soldLog or nil
end)
ns.RegisterCharacterStore("soldSeen", function()
	local db = SpookieUIAuctionDB
	return type(db) == "table" and db.soldSeen or nil
end)

local function Mine(field)
	local store = A.Store()
	if type(store[field]) ~= "table" then store[field] = {} end
	local key = ns.CharacterKey()
	if type(store[field][key]) ~= "table" then store[field][key] = {} end
	return store[field][key]
end

-- This character's sales, newest first: { t, name, id (when the client knows the name), n, c = the sale's price,
-- d = deposit back, f = the house's cut }.
function B.Sales() return Mine("soldLog") end

function B.AddSale(name, count, price, deposit, cut, at)
	name, count, price = Plain(name, "string"), Plain(count, "number") or 1, Plain(price, "number")
	if not (name and name ~= "" and price and price > 0) then return nil end
	local id = C_Item and C_Item.GetItemInfoInstant and Plain(ns.Call(C_Item.GetItemInfoInstant, name), "number") or nil
	local entry = { t = at or GetServerTime(), name = name, id = id, n = math.max(1, count), c = math.floor(price + 0.5),
		d = Plain(deposit, "number") or 0, f = Plain(cut, "number") or 0 }
	local log = B.Sales()
	local at1 = 1
	while log[at1] and (log[at1].t or 0) > entry.t do at1 = at1 + 1 end -- newest first
	table.insert(log, at1, entry)
	for i = #log, KEEP + 1, -1 do log[i] = nil end
	return entry
end

-- The inbox as it is listed now: every sale mail not counted yet becomes a sale. Returns how many were added.
function B.ReadMail()
	if not (GetInboxNumItems and GetInboxInvoiceInfo and GetInboxHeaderInfo) then return 0 end
	local now = GetServerTime()
	local seen = Mine("soldSeen")
	for i = #seen, 1, -1 do if now - (seen[i].t or 0) > SEEN_DAYS * 86400 then table.remove(seen, i) end end
	local groups = {} -- a group of soldSeen -> how many of its mails the inbox holds now
	local added = 0
	for index = 1, Plain(GetInboxNumItems(), "number") or 0 do
		local ok, kind, name, _, bid, _, deposit, cut, _, _, _, count = pcall(GetInboxInvoiceInfo, index)
		kind, name, bid = Plain(kind, "string"), Plain(name, "string"), Plain(bid, "number")
		if ok and kind == "seller" and name and bid and bid > 0 then
			local okH, _, _, _, _, _, _, daysLeft = pcall(GetInboxHeaderInfo, index)
			daysLeft = okH and Plain(daysLeft, "number") or nil
			local arrived = daysLeft and math.floor(now + (daysLeft - MAIL_DAYS) * 86400) or now
			local group
			for _, g in ipairs(seen) do
				if g.name == name and g.c == bid and math.abs((g.t or 0) - arrived) <= SAME_MAIL then group = g break end
			end
			if not group then
				group = { name = name, c = bid, t = arrived, k = 0 }
				seen[#seen + 1] = group
			end
			groups[group] = (groups[group] or 0) + 1
			if groups[group] > (group.k or 0) then
				group.k = groups[group]
				B.AddSale(name, Plain(count, "number") or 1, bid, deposit, cut, arrived)
				added = added + 1
			end
		end
	end
	return added
end

-- Every purchase and sale on every character, newest first (0.99.481, the Trader window's Log - the user, report
-- 20261210-054951: "..."): { { t, kind = "buy" | "sell", id, name, n, c = what the lot
-- cost or sold for, f = the house's cut of a sale } }, and the sums { boughtN, boughtC, soldN, soldC, soldNet }.
function B.All()
	local out = {}
	local sums = { boughtN = 0, boughtC = 0, soldN = 0, soldC = 0, soldNet = 0 }
	local store = A.Store()
	for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.t and (e.c or 0) > 0 then
				out[#out + 1] = { t = e.t, kind = "buy", id = e.id, n = e.n or 1, c = e.c }
				sums.boughtN, sums.boughtC = sums.boughtN + (e.n or 1), sums.boughtC + e.c
			end
		end
	end
	for _, log in pairs(type(store.soldLog) == "table" and store.soldLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.t and (e.c or 0) > 0 then
				out[#out + 1] = { t = e.t, kind = "sell", id = e.id, name = e.name, n = e.n or 1, c = e.c, f = e.f or 0 }
				sums.soldN, sums.soldC, sums.soldNet = sums.soldN + (e.n or 1), sums.soldC + e.c, sums.soldNet + e.c - (e.f or 0)
			end
		end
	end
	table.sort(out, function(a, b)
		if a.t ~= b.t then return a.t > b.t end
		if a.kind ~= b.kind then return a.kind < b.kind end
		return (a.id or 0) < (b.id or 0)
	end)
	return out, sums
end

-- What an item cost and brought on every character: { boughtN, boughtC, soldN, soldC (before the cut), soldNet (what
-- the mails paid for the sales: price - cut) }.
function B.Totals(itemID)
	local t = { boughtN = 0, boughtC = 0, soldN = 0, soldC = 0, soldNet = 0 }
	local store = A.Store()
	local name = C_Item and C_Item.GetItemInfo and Plain(ns.Call(C_Item.GetItemInfo, itemID), "string")
	for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.id == itemID then t.boughtN, t.boughtC = t.boughtN + (e.n or 1), t.boughtC + (e.c or 0) end
		end
	end
	for _, log in pairs(type(store.soldLog) == "table" and store.soldLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and (e.id == itemID or (e.id == nil and name ~= nil and e.name == name)) then
				t.soldN, t.soldC, t.soldNet = t.soldN + (e.n or 1), t.soldC + (e.c or 0), t.soldNet + (e.c or 0) - (e.f or 0)
			end
		end
	end
	return t
end

-- What the newest `count` bought of an item cost each, on every character (0.99.501, the Trader's "Paid each"): the
-- ones still held are the ones bought last - those before them are the ones sold. The price of one, and how many
-- purchases it is of (fewer than `count` when more are held than were bought here). nil without a purchase.
function B.PaidEach(itemID, count)
	local buys = {}
	local store = A.Store()
	for _, log in pairs(type(store.boughtLog) == "table" and store.boughtLog or {}) do
		for _, e in ipairs(type(log) == "table" and log or {}) do
			if type(e) == "table" and e.id == itemID and (e.c or 0) > 0 then buys[#buys + 1] = e end
		end
	end
	if #buys == 0 then return nil end
	table.sort(buys, function(a, b) return (a.t or 0) > (b.t or 0) end)
	local left, cost, n = math.max(1, count or 1), 0, 0
	for _, e in ipairs(buys) do
		local take = math.min(left, e.n or 1)
		cost, n, left = cost + e.c / (e.n or 1) * take, n + take, left - take
		if left <= 0 then break end
	end
	return math.floor(cost / n + 0.5), n
end

--------------------------------------------------------------------------------
-- Seeing a purchase
--------------------------------------------------------------------------------

local quote   -- { total, at }: the price the server quoted last for the purchase by the unit that is open
local confirm -- { item, count, total, at }: a confirm sent, waiting for the game's answer
local bids = {} -- auctionID -> { item, count, total, link, at }

-- ConfirmCommoditiesPurchase(itemID, quantity) was called (by Blizzard's dialog, or by us).
function B.OnConfirm(itemID, quantity)
	itemID, quantity = Plain(itemID, "number"), Plain(quantity, "number")
	if not (itemID and quantity and quantity >= 1) then return end
	local now = GetTime()
	local total = quote and now - quote.at <= WAIT and quote.total or nil
	confirm = { item = itemID, count = quantity, total = total, at = now }
	Note(("confirm %d x%d total %s"):format(itemID, quantity, tostring(total)))
end

-- PlaceBid(auctionID, amount) was called.
function B.OnBid(auctionID, amount)
	auctionID, amount = Plain(auctionID, "number"), Plain(amount, "number")
	if not (auctionID and amount and amount > 0) then return end
	local info = C_AuctionHouse and C_AuctionHouse.GetAuctionInfoByID and ns.Call(C_AuctionHouse.GetAuctionInfoByID, auctionID)
	local key = type(info) == "table" and info.itemKey or nil
	local item = type(key) == "table" and Plain(key.itemID, "number") or nil
	if not item then Note(("bid %d amount %d: no item for the auction"):format(auctionID, amount)) return end
	local now = GetTime()
	for id, bid in pairs(bids) do if now - bid.at > WAIT then bids[id] = nil end end
	bids[auctionID] = { item = item, count = Plain(info.quantity, "number") or 1, total = amount, link = Plain(info.itemLink, "string"), at = now }
	Note(("bid %d amount %d item %d x%d"):format(auctionID, amount, item, bids[auctionID].count))
end

function B.OnEvent(event, a, b)
	if event == "COMMODITY_PRICE_UPDATED" then
		local total = Plain(b, "number")
		if total and total > 0 then quote = { total = total, at = GetTime() } end
	elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
		local c = confirm
		confirm, quote = nil, nil
		if c and GetTime() - c.at <= WAIT and c.total then
			B.Add(c.item, c.count, c.total)
			Note(("bought %d x%d for %d"):format(c.item, c.count, c.total))
		else
			Note("bought by the unit, but " .. (c and "no price was quoted" or "no confirm was seen"))
		end
	elseif event == "COMMODITY_PURCHASE_FAILED" then
		if confirm then Note(("not bought: %d x%d"):format(confirm.item, confirm.count)) end
		confirm, quote = nil, nil
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		local auctionID = Plain(a, "number")
		local bid = auctionID and bids[auctionID]
		if bid then
			bids[auctionID] = nil
			if GetTime() - bid.at <= WAIT then
				B.Add(bid.item, bid.count, bid.total, bid.link)
				Note(("bought auction %d: %d x%d for %d"):format(auctionID, bid.item, bid.count, bid.total))
			end
		else
			Note("an auction was bought that no bid named: " .. tostring(auctionID))
		end
	end
end

local OPEN_EVENTS = { "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
	"AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_CLOSED" }
local events = CreateFrame("Frame")
local callsHooked = false

local function On() return A.db ~= nil and A.db.boughtLog and true or false end

local function HookCalls()
	if callsHooked or not C_AuctionHouse then return end
	callsHooked = true
	if type(C_AuctionHouse.ConfirmCommoditiesPurchase) == "function" then
		hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", Guard(function(item, count) if On() then B.OnConfirm(item, count) end end))
	end
	if type(C_AuctionHouse.PlaceBid) == "function" then
		hooksecurefunc(C_AuctionHouse, "PlaceBid", Guard(function(auctionID, amount) if On() then B.OnBid(auctionID, amount) end end))
	end
end

local ReadMailSoon = ns.Debounce(0.5, Guard(function() if On() then B.ReadMail() end end))
events:SetScript("OnEvent", Guard(function(self, event, a, b)
	if event == "MAIL_INBOX_UPDATE" or event == "MAIL_SHOW" then
		ReadMailSoon()
	elseif event == "AUCTION_HOUSE_SHOW" then
		HookCalls()
		for _, name in ipairs(OPEN_EVENTS) do self:RegisterEvent(name) end
	elseif event == "AUCTION_HOUSE_CLOSED" then
		for _, name in ipairs(OPEN_EVENTS) do self:UnregisterEvent(name) end
		confirm, quote = nil, nil
		wipe(bids)
	else
		B.OnEvent(event, a, b)
	end
end))

--------------------------------------------------------------------------------
-- The tooltip line
--------------------------------------------------------------------------------

local function Apply()
	if On() then
		events:RegisterEvent("AUCTION_HOUSE_SHOW")
		events:RegisterEvent("MAIL_SHOW")
		events:RegisterEvent("MAIL_INBOX_UPDATE")
	else
		events:UnregisterAllEvents()
		confirm, quote = nil, nil
		wipe(bids)
	end
end

-- With the module's other parts, at every settings change (AuctionHouse.lua ApplyTabs).
A.tabApply[#A.tabApply + 1] = Apply
