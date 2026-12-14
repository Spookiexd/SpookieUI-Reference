-- Trader, your own sales (0.99.486; the user's "..." of 2026-12-11 to the Trader sketch's points 3 to 5).
--   A sale the moment it happens: the game prints ERR_AUCTION_SOLD_S ("A buyer has been found for your auction of
--     %s.") as a system line - seen live in the reports of 2026-12-10 04:51-04:55 - wherever you are. It names the
--     item, not the price: the price is the one you posted it at (the posted record below) when that is known, and
--     the sale mail confirms it later (Bought.lua's soldLog stays the record of money).
--   A sound for it (SOUNDKIT.LOOT_WINDOW_COIN_SOUND, Blizzard's own coin sound on the sell page), a tick in the
--     window turns it off.
--   What you posted from the Trader: per item the price and how many, and how many of them sold since. When every
--     one of them sold at that one price, the window offers to post as many again at that price.
--   Profit: TraderList.lua's, since 0.99.521.
-- 0.99.507 (the user, 2026-12-12: "..." - ten sales of
-- that afternoon were heard "at nil": he posts each card a copper apart, and the notice names no price). A sale's
-- price now comes from the game's own signs, the first that tells:
--   1. the auction that leaves your list in the moment of the notice. The game sends AUCTION_CANCELED with an auction
--      ID for an auction that leaves your list for any reason, a sale too (traderTrace 2026-12-11 23:15:12 and
--      23:18:03: the cancel event in the second of each sale heard). The Trader knows its own auctions by their IDs -
--      from AUCTION_HOUSE_AUCTION_CREATED at its own post (the price is the one posted) and from the game's list of
--      your auctions (C_AuctionHouse.GetOwnedAuctions) - so the notice and the ID together name the price;
--   2. the game's list of your auctions read again (TraderData.lua reads it after every sale while the window is up,
--      and when it opens): what was on sale and is listed as sold, or is not listed any more - when as many left as
--      sales were heard since. More or fewer (a cancel on another page, an expiry): not told, the mail tells;
--   3. the sale's mail (Bought.lua's soldLog), which is the truth and corrects the others. On Forever the mail is
--      dated to the second of the sale (Bought.lua works its arrival out from the days it has left): of the 50
--      sales heard up to 2026-12-12, 16 have their mail dated the same second and the rest one second apart (Five
--      of Warlords heard ...150, mailed ...151 at 409987). When the mail can first be read is not measured.
-- Whether Forever lists an auction as sold at all (Enum.AuctionStatus.Sold) with the money in the mailbox at once,
-- and whether the cancel event of a sale names the auction sold, is not seen yet: each sign writes its own trace
-- line, so the next report says which of them told. Only the mail is proven: run over his saved data it joined 39
-- of the 50 sales, confirmed the 17 prices held and corrected none.
-- Off with the Trader (auction.traderTab): no event is heard then.

local _, ns = ...

local A = ns.Auction
local TS = {}
ns.TraderSales = TS

local Guard = ns.Guard("auction trader")
local Plain = ns.Plain

local SALES_KEEP = 200    -- sales heard, newest first
local SUGGEST_FOR = 7200  -- seconds the "post as many again" offer stays after the last of them sold
local PAIR = 3            -- seconds between the game's two signs of one sale: the notice by name, the auction leaving
local MAIL_PAIR = 5       -- seconds between a sale heard and its mail's arrival (seen: 0 or 1)
local OWN_GRACE = 5       -- seconds an auction just created may be missing from a reading of yours that was out already
local CANCEL_HOLD = 60    -- seconds a cancel press of the Trader's own explains its auction leaving
local OWN_KEEP = 50 * 3600 -- an auction not seen on sale for this long is forgotten (the longest runs 48 h)

local listeners = {}
function TS.Listen(fn) listeners[#listeners + 1] = fn end
local function Fire(what, itemID) for _, fn in ipairs(listeners) do Guard(fn)(what, itemID) end end

local function Store()
	local store = A.Store()
	if type(store.trader) ~= "table" then store.trader = {} end
	local t = store.trader
	-- { t, name, id, unit, who = the character that heard it (0.99.507), a = the auction it was, m = its mail's time,
	-- l = the price whose posted lot it took } newest first
	if type(t.sales) ~= "table" then t.sales = {} end
	-- (0.99.494) what the Trader posted, per character and house: "who|house" -> itemID -> record. Before, one table for
	-- the account (t.posted): nobody can tell whose its records were, so it is let go
	if type(t.postedBy) ~= "table" then t.postedBy, t.posted = {}, nil end
	-- (0.99.507) this character's auctions on sale at a house, by the game's auction ID: "who|house" -> auctionID ->
	-- { i = itemID, u = the price of one (nil: not sure), t = server time it was last seen on sale }
	if type(t.own) ~= "table" then t.own = {} end
	return t
end

-- The sale's sound is each item's own (0.99.498, report 20261212-061032: "..."): on unless turned off for the item (the watch list's store); an item not on
-- the list: on. Before, one switch for every sale (the store's saleSound: no longer read).
function TS.SoundOn(itemID)
	local TD = ns.TraderData
	return not (itemID and TD and TD.SaleQuiet(itemID))
end
function TS.SetSoundOn(itemID, on)
	if ns.TraderData then ns.TraderData.SetSaleQuiet(itemID, not on) end
end

-- 0.99.494 (report 20261212-035608, "...": the offer "All 1 sold at 22g 10s - Post 1 more" stood on another character, at another house - the
-- card was posted at 02:20 and sold at 02:34 on the first one, and the records were the account's): a record is the
-- character's that posted, at the house it posted at. Another character's post or sale never touches it, and the
-- offer shows on that character at that house only.
local function Who() return ns.CharacterKey and ns.CharacterKey() or "?" end
-- This character's records at a house: itemID -> record (make: the table is made when there is none).
local function Records(house, make)
	local by = Store().postedBy
	local key = Who() .. "|" .. house
	if type(by[key]) ~= "table" then
		if not make then return nil end
		by[key] = {}
	end
	return by[key]
end
-- fn(records) for this character's records at every house.
local function EachHouse(fn)
	local prefix = Who() .. "|"
	for key, records in pairs(Store().postedBy) do
		if type(records) == "table" and key:sub(1, #prefix) == prefix then fn(records) end
	end
end

local leavers = {}    -- auctions the game said left your list, no sale's yet: { id, item, unit, house, at = server time }
local cancelling = {} -- auctionID -> server time of the Trader's own cancel press on it

local function IdOf(name)
	-- an item this character posted or watches first (their names are known), then what the client knows by name
	local found
	EachHouse(function(records)
		for itemID in pairs(records) do
			if not found and Plain(ns.Call(C_Item.GetItemInfo, itemID), "string") == name then found = itemID end
		end
	end)
	if found then return found end
	-- (0.99.507) an item this character has on sale by the game's own list, or that just left it: posted on another
	-- page and not watched, the client may not know it by its name
	local tried = {}
	local function Is(itemID)
		if not itemID or tried[itemID] then return false end
		tried[itemID] = true
		return Plain(ns.Call(C_Item.GetItemInfo, itemID), "string") == name
	end
	local prefix = Who() .. "|"
	for key, own in pairs(Store().own) do
		if type(own) == "table" and key:sub(1, #prefix) == prefix then
			for _, k in pairs(own) do
				if type(k) == "table" and Is(k.i) then return k.i end
			end
		end
	end
	for _, l in ipairs(leavers) do
		if Is(l.item) then return l.item end
	end
	local TD = ns.TraderData
	for _, itemID in ipairs(TD and TD.Watched() or {}) do
		if Plain(ns.Call(C_Item.GetItemInfo, itemID), "string") == name then return itemID end
	end
	return C_Item.GetItemInfoInstant and Plain(ns.Call(C_Item.GetItemInfoInstant, name), "number") or nil
end

-- What the Trader posted of an item and is still up, as lots per price (the user posts one at a time at several prices
-- and cancels between - traderTrace 2026-12-10 22:26-22:57): { lots = { [unit] = count up }, batch = posted since the
-- last time none was up, sold = sold of them, t = the batch's first post, last = its last sale, prices = how many
-- prices the batch was posted at, mixed = a sale whose price could not be told }.
local function Up(p)
	local n, units, only = 0, 0, nil
	for unit, count in pairs(p.lots) do
		if count > 0 then n, units, only = n + count, units + 1, unit end
	end
	return n, units == 1 and only or nil
end
-- The item's record on this character at the house the player stands at (make: made when there is none).
local function Record(itemID, make)
	local records = Records(A.HouseKey(), make)
	local p = records and records[itemID]
	if type(p) ~= "table" or type(p.lots) ~= "table" then
		if not make then return nil end
		p = { lots = {}, batch = 0, sold = 0, prices = 0 }
		records[itemID] = p
	end
	return p
end
-- The record a sale of the item counts in: a sale is heard wherever you are and its notice names no house - this
-- character's record with one still up, at the house the player stands at first, else at another.
local function SoldRecord(itemID)
	local here = Record(itemID)
	if here and Up(here) > 0 then return here end
	local other
	EachHouse(function(records)
		local p = records[itemID]
		if not other and type(p) == "table" and type(p.lots) == "table" and Up(p) > 0 then other = p end
	end)
	return other or here
end

-- A post the Trader made and the game took: `count` of itemID at `unit` each.
function TS.Posted(itemID, unit, count, at)
	local p = Record(itemID, true)
	if Up(p) == 0 then p.lots, p.batch, p.sold, p.t, p.last, p.prices, p.mixed = {}, 0, 0, at or GetServerTime(), nil, 0, nil end
	if not p.lots[unit] then p.prices = p.prices + 1 end
	p.lots[unit] = (p.lots[unit] or 0) + count
	p.batch = p.batch + count
	p.at = GetServerTime() -- (a reading of your auctions that was out already does not hold it: TS.Listed waits)
	Fire("posted", itemID)
end

--------------------------------------------------------------------------------
-- Which auction a sale was (0.99.507, the head)
--------------------------------------------------------------------------------

-- This character's auctions on sale at a house (make: the table is made when there is none).
local function Own(house, make)
	local by = Store().own
	local key = Who() .. "|" .. house
	if type(by[key]) ~= "table" then
		if not make then return nil end
		by[key] = {}
	end
	return by[key]
end
-- An auction as this character knows it, and the house it stands at.
local function Known(id)
	local prefix = Who() .. "|"
	for key, own in pairs(Store().own) do
		if type(own) == "table" and key:sub(1, #prefix) == prefix and type(own[id]) == "table" then return own[id], key:sub(#prefix + 1) end
	end
	return nil
end

-- One lot fewer up at `unit` in this character's record of the item: at `house`, else where one is up at that price.
-- Only in a batch that began before the sale (at): he posts at the same price again and again - 19g 97s 98c three
-- times on 2026-12-12 - and a sale of an older batch must not take a newer one's lot.
local function LotDown(itemID, unit, house, at)
	local function Has(q)
		return type(q) == "table" and type(q.lots) == "table" and (q.lots[unit] or 0) > 0 and (q.t or 0) <= (at or math.huge)
	end
	local records = house and Records(house)
	local p = records and records[itemID]
	if not Has(p) then
		p = nil
		EachHouse(function(all)
			if not p and Has(all[itemID]) then p = all[itemID] end
		end)
	end
	if p then p.lots[unit] = p.lots[unit] - 1 end
	return p ~= nil
end
-- The lot a sale took at the notice was not its own after all: up again.
local function LotUp(itemID, unit)
	local done = false
	EachHouse(function(all)
		local q = all[itemID]
		if not done and type(q) == "table" and type(q.lots) == "table" and q.lots[unit] then q.lots[unit], done = q.lots[unit] + 1, true end
	end)
end
-- The posted lots follow a sale's price once it is known: the lot of that price is no longer up.
local function LotsFollow(sale, unit, house)
	if not sale.id then return end
	if sale.l and sale.l ~= unit then
		LotUp(sale.id, sale.l)
		sale.l = nil
	end
	if not sale.l and LotDown(sale.id, unit, house, sale.t) then sale.l = unit end
end

-- The sale was that auction: its price is the auction's. how: the trace's words for the sign that told.
local function Settle(sale, unit, id, house, how, quiet)
	local was = sale.unit
	LotsFollow(sale, unit, house)
	sale.unit, sale.a = unit, id
	if ns.TraderData then
		ns.TraderData.Trace(("sale of item %s: auction %s %s, at %d%s"):format(tostring(sale.id), tostring(id), how, unit,
			was and was ~= unit and (" (held as %d)"):format(was) or ""))
	end
	if not quiet then Fire("priced", sale.id) end
end

-- An auction of this character's is on sale at the house the player stands at: at its creation (the Trader's own
-- post - the price is the one posted) or in the game's list of your auctions. unit nil: its price of one is not sure.
function TS.Know(id, itemID, unit, at)
	id, itemID, unit = Plain(id, "number"), Plain(itemID, "number"), Plain(unit, "number")
	if not (id and id ~= 0 and itemID) then return end
	local own = Own(A.HouseKey(), true)
	local k = own[id]
	if type(k) ~= "table" then
		k = {}
		own[id] = k
	end
	k.i, k.u, k.t = itemID, k.u or unit, at or GetServerTime() -- (the price of its creation stays: it is the sure one)
end

-- The auction is no sale's: cancelled by the Trader, or the game said it ran out.
function TS.Forget(id)
	id = Plain(id, "number")
	if not id then return end
	local k, house = Known(id)
	if k then Own(house)[id] = nil end
	cancelling[id] = nil
	for index = #leavers, 1, -1 do
		if leavers[index].id == id then table.remove(leavers, index) end
	end
end

-- A cancel press of the Trader's goes out for the auction: its leaving is that cancel's, not a sale's.
function TS.Cancelling(id)
	id = Plain(id, "number")
	if id then cancelling[id] = GetServerTime() end
end

-- A cancel of the Trader's that the game took: one at `unit` is no longer up (id: the auction, when it is known).
function TS.Cancelled(itemID, unit, id)
	TS.Forget(id)
	local p = Record(itemID)
	if not (p and p.lots[unit] and p.lots[unit] > 0) then return end
	p.lots[unit] = p.lots[unit] - 1
	p.batch = math.max(0, p.batch - 1)
end

-- The game said the auction left your list (AUCTION_CANCELED - sent for a sale too, see the head). One of yours that
-- the Trader did not cancel: the sale of its item heard in this moment was this auction; with none heard yet it
-- waits PAIR s for the notice. No notice: it was cancelled on another page or ran out.
function TS.Left(id, at)
	id = Plain(id, "number")
	if not id or id == 0 then return end
	local k, house = Known(id)
	if not k then return end
	Own(house)[id] = nil
	local now = at or GetServerTime()
	if cancelling[id] and now - cancelling[id] <= CANCEL_HOLD then
		cancelling[id] = nil
		return
	end
	if not k.u then return end
	local who = Who()
	for _, sale in ipairs(Store().sales) do -- newest first
		if now - (sale.t or 0) > PAIR then break end
		if sale.id == k.i and sale.who == who and not sale.a and not sale.m and math.abs(now - sale.t) <= PAIR then
			Settle(sale, k.u, id, house, "left your auctions in the moment of the notice")
			return
		end
	end
	leavers[#leavers + 1] = { id = id, item = k.i, unit = k.u, house = house, at = now }
end

-- The auction of the item that left in the moment of a notice heard at `at` (the first of them), if any.
local function TakeLeaver(itemID, at)
	local now = GetServerTime()
	for index = #leavers, 1, -1 do
		if now - leavers[index].at > PAIR and at - leavers[index].at > PAIR then table.remove(leavers, index) end
	end
	for index, l in ipairs(leavers) do
		if l.item == itemID and math.abs(at - l.at) <= PAIR then return table.remove(leavers, index) end
	end
	return nil
end

-- The game's list of your auctions at this house, as just read: list = { { id, itemID, unit, quantity, sold } }.
-- answer: it is the whole answer to a reading asked for - what it does not hold has left. (Without it only what is
-- on sale is learnt: a list the game sends unasked may not be all of yours.)
--   An auction known on sale that is listed as sold, or not listed any more: it left. As many left of an item as
--     sales of it were heard since they were last seen on sale: they are those sales, each at its auction's price.
--   The posted lots (the "post as many again" offer, and the price a lone lot gives a sale at its notice) come down
--     to what the list holds on sale: a lot that sold among several prices, or was cancelled on another page, stayed
--     "up" until 0.99.506 - Eight of Warlords had seven lots up in the record on 2026-12-12 with one on sale, so
--     every sale after was one "of several prices" and got none.
function TS.Listed(list, answer, now)
	now = now or GetServerTime()
	local house = A.HouseKey()
	local own = Own(house, true)
	-- (another character's, another house's: what was not seen on sale for longer than an auction runs is let go)
	local all = Store().own
	for key, scope in pairs(all) do
		if type(scope) ~= "table" then
			all[key] = nil
		elseif scope ~= own then
			for id, k in pairs(scope) do
				if type(k) ~= "table" or now - (k.t or 0) > OWN_KEEP then scope[id] = nil end
			end
			if next(scope) == nil then all[key] = nil end
		end
	end
	local listed = {}
	for _, a in ipairs(list) do listed[a.id] = a end
	local gone = {} -- itemID -> { { id, unit, since, sold } }
	local knew, leftN = 0, 0
	for id, k in pairs(own) do
		knew = knew + 1
		local a = listed[id]
		local sold = a ~= nil and a.sold == true
		if type(k) ~= "table" or not k.i or now - (k.t or 0) > OWN_KEEP then
			own[id] = nil
		elseif sold or (a == nil and answer and now - (k.t or 0) > OWN_GRACE) then
			own[id] = nil
			if cancelling[id] and now - cancelling[id] <= CANCEL_HOLD then
				cancelling[id] = nil
			else
				gone[k.i] = gone[k.i] or {}
				table.insert(gone[k.i], { id = id, unit = k.u, since = k.t or 0, sold = sold })
				leftN = leftN + 1
			end
		end
	end
	-- (every one known left in one reading: it happens - they all ran out - but a list that came back empty by a fault
	-- would look the same and bring the posted lots down to nothing, so it is written down)
	if leftN >= 2 and leftN == knew and ns.TraderData then
		ns.TraderData.Trace(("your auctions: all %d known on sale left the list in one reading (%d listed now)"):format(leftN, #list))
	end
	local up = {} -- itemID -> { [unit] = how many are on sale at it }; false: one of its prices is not sure
	for _, a in ipairs(list) do
		if not a.sold then
			-- (the game's amount for a stack may be the stack's or one unit's - Auctions.lua's head: one alone is sure)
			TS.Know(a.id, a.itemID, (a.quantity or 1) == 1 and a.unit or nil, now)
			local unit = own[a.id] and own[a.id].u
			if not unit then
				up[a.itemID] = false
			elseif up[a.itemID] ~= false then
				up[a.itemID] = up[a.itemID] or {}
				up[a.itemID][unit] = (up[a.itemID][unit] or 0) + (a.quantity or 1)
			end
		end
	end
	if answer then
		for itemID, p in pairs(Records(house) or {}) do
			local at = up[itemID]
			if type(p) == "table" and type(p.lots) == "table" and at ~= false and now - (p.at or 0) > OWN_GRACE then
				for unit, count in pairs(p.lots) do
					local really = at and at[unit] or 0
					if count > really then p.lots[unit] = really end
				end
			end
		end
	end
	local who = Who()
	for itemID, left in pairs(gone) do
		local since, soldN = math.huge, 0
		for _, c in ipairs(left) do
			since = math.min(since, c.since)
			if c.sold then soldN = soldN + 1 end
		end
		-- this character's sales of the item heard since, with no auction and no mail yet: oldest first
		local waiting = {}
		for _, sale in ipairs(Store().sales) do
			if (sale.t or 0) < since - PAIR then break end
			if sale.id == itemID and sale.who == who and not sale.a and not sale.m then table.insert(waiting, 1, sale) end
		end
		-- (those listed as sold alone, when it is they that are as many as the sales)
		local pick = left
		if #waiting ~= #left and soldN == #waiting then
			pick = {}
			for _, c in ipairs(left) do if c.sold then pick[#pick + 1] = c end end
		end
		local sure = true
		for _, c in ipairs(pick) do if not c.unit then sure = false end end
		if #waiting > 0 and #waiting == #pick and sure then
			table.sort(pick, function(x, y)
				if x.since ~= y.since then return x.since < y.since end
				return x.unit < y.unit
			end)
			-- a sale that holds a price already takes the auction of that price; the others in their order
			local used = {}
			for pass = 1, 2 do
				for _, sale in ipairs(waiting) do
					if not sale.a then
						for index, c in ipairs(pick) do
							if not used[index] and (pass == 2 or sale.unit == c.unit) then
								used[index] = true
								Settle(sale, c.unit, c.id, house, c.sold and "is listed as sold" or "left the list of your auctions")
								break
							end
						end
					end
				end
			end
		elseif (#waiting > 0 or soldN > 0) and ns.TraderData then
			ns.TraderData.Trace(("your auctions: %d of item %d left the list (%d listed as sold), %d sale(s) heard since with no price: the mail tells"):format(
				#left, itemID, soldN, #waiting))
		end
	end
end

-- The mails of your sales (Bought.lua's soldLog: each sale mail once, dated by its arrival - the second of the sale on
-- Forever, the head) are the truth of their prices: a sale heard takes the price of the mail of its item nearest in
-- time, MAIL_PAIR s at most, one mail a sale. Of the character that heard it; a sale heard before 0.99.507 names no
-- character and takes any character's. Run when the mailbox was read, and once a session for the sales kept from
-- before. Returns how many sales it priced.
function TS.Join()
	local sales = Store().sales
	local logs = A.Store().soldLog
	if #sales == 0 or type(logs) ~= "table" then return 0 end
	local oldest = (sales[#sales].t or 0) - MAIL_PAIR
	local byName = {} -- name -> the sales heard of it, oldest first
	for index = #sales, 1, -1 do
		local s = sales[index]
		if s.name then
			byName[s.name] = byName[s.name] or {}
			table.insert(byName[s.name], s)
		end
	end
	local joined, changed = 0, 0
	for who, log in pairs(logs) do
		local mails = {} -- name -> this character's mails of it since the oldest sale kept, oldest first
		for _, e in ipairs(type(log) == "table" and log or {}) do -- newest first
			if type(e) == "table" and e.t and e.name and (e.c or 0) > 0 then
				if e.t < oldest then break end
				if byName[e.name] then
					mails[e.name] = mails[e.name] or {}
					table.insert(mails[e.name], 1, e)
				end
			end
		end
		for name, list in pairs(mails) do
			local heard, used = byName[name], {}
			-- (the mails joined before keep their sales)
			for _, s in ipairs(heard) do
				if s.m and (s.who == nil or s.who == who) then
					for index, e in ipairs(list) do
						if not used[index] and e.t == s.m then used[index] = true break end
					end
				end
			end
			for _, s in ipairs(heard) do
				if not s.m and (s.who == nil or s.who == who) then
					local best, gap
					for index, e in ipairs(list) do
						local d = math.abs(e.t - (s.t or 0))
						if not used[index] and d <= MAIL_PAIR and (not gap or d < gap) then best, gap = index, d end
					end
					if best then
						used[best] = true
						local e = list[best]
						local unit = math.floor(e.c / math.max(1, e.n or 1) + 0.5)
						if s.unit and s.unit ~= unit then
							changed = changed + 1
							if ns.TraderData then
								ns.TraderData.Trace(("sale of %s: held as %d, its mail says %d"):format(name, s.unit, unit))
							end
						end
						-- (a sale heard before 0.99.507 that holds a price took its lot at the notice, with no mark of
						-- it: its lots are left alone - the next answered reading of your auctions sets them right)
						if s.who ~= nil or s.unit == nil then LotsFollow(s, unit) end
						s.unit, s.m = unit, e.t
						joined = joined + 1
					end
				end
			end
		end
	end
	if joined > 0 then
		if ns.TraderData then ns.TraderData.Trace(("%d sale(s) heard matched with their mail (%d price(s) corrected)"):format(joined, changed)) end
		Fire("priced")
	end
	return joined
end

-- A sale heard (the game's notice, by name): recorded, the sound, the posted lots counted. Its price at the notice:
-- the auction that left in this moment (TS.Left), else the one price every one of yours up of that item stands at
-- (the Trader's lots, else the watch's last look at yours). None of them: the signs after tell (the head).
function TS.Sold(name, at)
	name = Plain(name, "string")
	if not name or name == "" then return nil end
	at = at or GetServerTime()
	local itemID = IdOf(name)
	local p = itemID and SoldRecord(itemID)
	local unit, lot
	if p then
		local up, only = Up(p)
		if up > 0 then
			p.sold, p.last = p.sold + 1, at
			if only then
				unit, lot = only, only
				p.lots[only] = p.lots[only] - 1
			else
				p.mixed = true -- one of several prices went: which one, the signs after tell
			end
		end
	end
	if not unit and itemID and ns.TraderData then
		local s = ns.TraderData.State(itemID)
		local one
		for _, auction in ipairs(s and s.mine or {}) do
			if one == nil then one = auction.unit elseif one ~= auction.unit then one = false break end
		end
		if one then unit = one end
	end
	local sale = { t = at, name = name, id = itemID, unit = unit, who = Who(), l = lot }
	local leaver = itemID and TakeLeaver(itemID, at)
	if leaver then Settle(sale, leaver.unit, leaver.id, leaver.house, "left your auctions in the moment of the notice", true) end
	local sales = Store().sales
	local index = 1
	while sales[index] and (sales[index].t or 0) > at do index = index + 1 end -- newest first, whatever order they come in
	table.insert(sales, index, sale)
	for i = #sales, SALES_KEEP + 1, -1 do sales[i] = nil end
	if TS.SoundOn(itemID) then PlaySound(SOUNDKIT.LOOT_WINDOW_COIN_SOUND or 120, "Master") end
	if ns.TraderData then ns.TraderData.Trace(("sale heard: %s (item %s, at %s)"):format(name, tostring(itemID), tostring(sale.unit))) end
	Fire("sold", itemID)
	return itemID
end

-- Sales heard, newest first; since: a server time (nil: all kept).
function TS.Sales(since)
	local out = {}
	for _, s in ipairs(Store().sales) do
		if since and (s.t or 0) < since then break end
		out[#out + 1] = s
	end
	return out
end

-- The offer to post as many again: every one posted at that price sold, the last within SUGGEST_FOR s.
-- { count, unit, minutes = how long they took } or nil.
-- Only for a batch posted at one price, every one of it sold (none cancelled, none left up).
function TS.Suggestion(itemID, now)
	local p = Record(itemID)
	if not (p and p.batch > 0 and p.prices == 1 and not p.mixed and p.sold >= p.batch and p.last and p.t) then return nil end
	if Up(p) > 0 then return nil end
	local unit = next(p.lots)
	now = now or GetServerTime()
	if not unit or now - p.last > SUGGEST_FOR then return nil end
	return { count = p.batch, unit = unit, minutes = math.max(1, math.floor((p.last - p.t) / 60 + 0.5)) }
end

-- The game's own notice: AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION (or ..._SHOW_NOTIFICATION) with
-- Enum.AuctionHouseNotification.AuctionSold and the item's name - Blizzard's EventRouting.lua sends it to
-- ChatFrameUtil.AddSystemMessage, which writes the line straight into the chat (no CHAT_MSG_SYSTEM).
local NOTICES = { "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", "AUCTION_HOUSE_SHOW_NOTIFICATION" }
local SOLD = Enum and Enum.AuctionHouseNotification and Enum.AuctionHouseNotification.AuctionSold or 4
-- One sale may come as both events: the other event with the same name within a moment is not counted again (the
-- same event twice is two sales - two cards can sell in one second).
local lastNotice -- { event, name, time }
function TS.OnNotice(event, kind, name)
	if Plain(kind, "number") ~= SOLD then return nil end
	name = Plain(name, "string")
	if not name or name == "" then return nil end
	local now = GetTime()
	if lastNotice and lastNotice[1] ~= event and lastNotice[2] == name and now - lastNotice[3] < 0.5 then return nil end
	lastNotice = { event, name, now }
	return TS.Sold(name)
end
local events = CreateFrame("Frame")
-- (0.99.507) and the game's word that an auction left your list, or ran out (the head)
local LEFT = { "AUCTION_CANCELED", "AUCTION_HOUSE_AUCTIONS_EXPIRED" }
events:SetScript("OnEvent", Guard(function(_, event, kind, name)
	if event == "AUCTION_CANCELED" then TS.Left(kind)
	elseif event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then TS.Forget(kind)
	else TS.OnNotice(event, kind, name) end
end))

-- (A.tabApply runs at every settings change and at login: heard from then on, the Auction House open or not)
A.tabApply[#A.tabApply + 1] = function()
	local on = ns.TraderData and ns.TraderData.On()
	for _, list in ipairs({ NOTICES, LEFT }) do
		for _, event in ipairs(list) do
			if on and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) else events:UnregisterEvent(event) end
		end
	end
	-- (once a session: the sales kept from before take the prices of the mails read since)
	if on and not TS.joinedOnce then
		TS.joinedOnce = true
		TS.Join()
	end
end
