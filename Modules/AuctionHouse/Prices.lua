-- Auction House prices: the numbers only, no WoW API (tested by docs/tests/auction-prices.lua).
-- One key per item (item id, or "id:suffix" for random-suffix items such as "of the Bear"). Per key a short string:
--   "<day>:<price>:<units>[:<at>[:<lowest>]]|<day>:<price>:<scans>[:<metric>],..."
-- latest scan first, then one entry per day (oldest first).
-- at: when that latest scan ran, in minutes since P.EPOCH (entries written before 2026-10-01 have none; empty when a
-- lowest follows). Unpack gives it back as a server time (entry.at), so a tooltip says how long ago the scan that saw
-- the item ran. lowest: that scan's cheapest unit buyout (entries written before 0.77.6 have none).
-- price = the scan's market price (P.ScanPrice): the average unit buyout of the cheapest 15% of the units listed, at
-- most P.CAP units and at least one, so a single troll listing does not set it and a deep commodity (Light Leather,
-- 12,507 listed) reads what a buying-size lot costs. A day's price is the average of that day's scans. 14 days are
-- kept; the normal price is the median of those of the latest scan's formula once 3 are known.
-- metric: the formula a day's price was made with (P.METRIC; no field = 1, before 0.77.6). A trend and the normal
-- price compare like with like (P.Days). (docs/specs/2026-09-30-auction-house-design.md, part 1.)
local _, ns = ...

local P = {}
ns.AuctionPrices = P

P.DAYS, P.MIN_DAYS = 14, 3

-- Saved-file retention (spec 2026-10-11 section 9 "Saved file", approved by the user 2026-10-11): days = the days of
-- scans a plain item keeps; versionDays = the days a random-suffix version keeps (0: its latest scan only);
-- versionUnseen = a version no scan has seen for this many days is dropped. 83 % of the saved prices were versions,
-- most listed once (performance audit item 3). The Auction House page sets all three (AuctionHouse.lua A.Limits).
P.LIMITS = { days = 14, versionDays = 0, versionUnseen = 3 }

-- A version key is "id:suffix" or "id+bonus,..." (P.KeyFromLink); a plain one is the item id.
function P.IsVersionKey(key)
	return type(key) == "string" and key:find("[:+]") ~= nil
end

-- The days of history a key keeps under these limits.
function P.KeepDays(key, limits)
	limits = limits or P.LIMITS
	if P.IsVersionKey(key) then return limits.versionDays end
	return limits.days
end

-- A packed key's head (its latest scan) without its days, and that scan's day.
function P.HeadOnly(packed)
	return (packed:match("^([^|]*)"))
end
function P.HeadDay(packed)
	return tonumber(packed:match("^(%-?%d+):"))
end

-- The limits as one string: a change of any of them prunes again at once (AuctionHouse.lua Prune).
function P.LimitsKey(limits)
	return ("%d:%d:%d"):format(limits.days, limits.versionDays, limits.versionUnseen)
end
P.EPOCH = 1767225600 -- 2026-01-01 00:00 UTC
-- The AH's cut of a sale (client data, the AuctionHouse table's ConsignmentRate): 5% at a faction house, 15% at a
-- neutral one (Booty Bay, Gadgetzan, Everlook). P.Cut(): the house the player stands at now (AuctionHouse.lua AtNeutral).
P.CUT, P.CUT_NEUTRAL = 0.05, 0.15
function P.Cut()
	local A = ns.Auction
	return A and A.AtNeutral and A.AtNeutral() and P.CUT_NEUTRAL or P.CUT
end
local SHARE = 0.15
-- The market price's formula: 1 = the cheapest 15% of the units (until 0.77.6), 2 = the same, at most P.CAP units
-- (2026-10-07: Light Leather read 52c while 252 sat at 40c). The two agree up to 1,333 units listed.
P.METRIC, P.CAP = 2, 200

-- Days are the player's own: local midnight to midnight, not UTC (until 2026-10-01 a scan at 01:00 in Sweden counted for
-- the day before). The offset from UTC is read once, from the client's clock, in whole quarter hours. Days stored
-- before the change keep their number: only a scan made between local midnight and UTC midnight sits one day early
-- (east of UTC; west of it one day late, which P.Record files in order).
local function UtcOffset()
	if not date then return 0 end
	local here, utc = date("*t"), date("!*t")
	if type(here) ~= "table" or type(utc) ~= "table" then return 0 end
	local days = here.yday - utc.yday
	if here.year ~= utc.year then days = here.year > utc.year and 1 or -1 end
	local seconds = days * 86400 + (here.hour - utc.hour) * 3600 + (here.min - utc.min) * 60
	return math.floor(seconds / 900 + 0.5) * 900
end
P.OFFSET = UtcOffset()

function P.Day(serverTime)
	return math.floor((serverTime + P.OFFSET - P.EPOCH) / 86400)
end

-- Midday of a day (P.Day's number) as a server time, for date() labels.
function P.Midday(day)
	return P.EPOCH - P.OFFSET + day * 86400 + 43200
end

-- item:<id>:<enchant>:<gem1>:<gem2>:<gem3>:<gem4>:<suffix>:<unique>:<linkLevel>:<spec>:<upgrade>:<context>:
--   <numBonusIDs>:<bonusID>...
-- The key is the item's version: its random suffix and its bonus IDs (sorted), never the unique ID or link level.
-- Forever gives random-suffix items their suffix as a bonus ID with the suffix field empty (2026-10-01 in game:
-- "Buccaneer's Cape of Frost Protection" is item:14167::::::::20:1485::1:1:12742:...), so without the bonus IDs every
-- version of the cape shared one price - a 9s cape of another suffix priced one that sells at 10s.
-- Memoized per link (audit 2026-10-08 H4: every tooltip refresh split the link into a table of fields); at most 2000
-- links kept, then the memo starts again.
local keyMemo, keyMemoSize = {}, 0
local KeyFromLinkRaw
function P.KeyFromLink(link)
	if type(link) ~= "string" then return nil end
	if issecretvalue and issecretvalue(link) then return nil end
	local hit = keyMemo[link]
	if hit ~= nil then return hit or nil end
	local key = KeyFromLinkRaw(link)
	if keyMemoSize >= 2000 then wipe(keyMemo) keyMemoSize = 0 end
	keyMemo[link] = key or false
	keyMemoSize = keyMemoSize + 1
	return key
end

function KeyFromLinkRaw(link)
	local id, rest = link:match("item:(%d+):([%-%d:]*)")
	if not id then return nil end
	local fields = {}
	for value in (rest .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = value end
	local suffix = tonumber(fields[6]) or 0
	local key = suffix ~= 0 and (id .. ":" .. suffix) or id
	local bonuses = tonumber(fields[12])
	if not bonuses or bonuses <= 0 then return key end
	local ids = {}
	for i = 13, 12 + bonuses do
		local bonus = tonumber(fields[i])
		if bonus then ids[#ids + 1] = bonus end
	end
	if #ids == 0 then return key end
	table.sort(ids)
	return key .. "+" .. table.concat(ids, ",")
end

-- The other way: an item string for a key ("id", "id:suffix", "id+bonus,bonus", "id:suffix+bonus"), so the client
-- names the version ("Buccaneer's Cape of Frost Protection", not the bare "Buccaneer's Cape"). nil for a bad key.
function P.ItemString(key)
	if type(key) ~= "string" then return nil end
	local id, suffix, bonuses = key:match("^(%d+):?(%-?%d*)%+?([%d,]*)$")
	if not id then return nil end
	if suffix == "" and bonuses == "" then return "item:" .. id end
	local fields = { "", "", "", "", "", suffix, "", "", "", "", "" }
	local ids = {}
	for bonus in bonuses:gmatch("%d+") do ids[#ids + 1] = bonus end
	fields[12] = #ids > 0 and tostring(#ids) or ""
	for _, bonus in ipairs(ids) do fields[#fields + 1] = bonus end
	return "item:" .. id .. ":" .. table.concat(fields, ":")
end

-- rows: { unit = copper each, count = units } per listing. Returns the market price (the average unit buyout of the
-- cheapest 15% of the units, at most P.CAP, at least one), the units listed and the lowest unit buyout.
function P.ScanPrice(rows)
	if #rows == 0 then return nil end
	table.sort(rows, function(a, b) return a.unit < b.unit end)
	local total = 0
	for _, row in ipairs(rows) do total = total + row.count end
	local want = math.max(1, math.min(P.CAP, math.ceil(total * SHARE)))
	local taken, sum = 0, 0
	for _, row in ipairs(rows) do
		local take = math.min(row.count, want - taken)
		sum, taken = sum + take * row.unit, taken + take
		if taken >= want then break end
	end
	return math.floor(sum / taken + 0.5), total, math.floor(rows[1].unit + 0.5)
end

-- P.ScanPrice for a flat list { unit1, count1, unit2, count2, ... }: Scan.lua keeps a scan's rows so, one table per key
-- instead of one per listing (100k listings held 14.6 MB as tables in the harness, audit #1). Sorted through an index
-- table reused from call to call; the list is left as it is.
local flatList, flatOrder = nil, {}
local function FlatByUnit(a, b) return flatList[a * 2 - 1] < flatList[b * 2 - 1] end
function P.ScanPriceFlat(list)
	local n = math.floor(#list / 2)
	if n == 0 then return nil end
	local order, total = flatOrder, 0
	for i = 1, n do order[i] = i total = total + list[i * 2] end
	for i = #order, n + 1, -1 do order[i] = nil end
	flatList = list
	table.sort(order, FlatByUnit)
	flatList = nil
	local want = math.max(1, math.min(P.CAP, math.ceil(total * SHARE)))
	local taken, sum = 0, 0
	for i = 1, n do
		local at = order[i] * 2
		local take = math.min(list[at], want - taken)
		sum, taken = sum + take * list[at - 1], taken + take
		if taken >= want then break end
	end
	return math.floor(sum / taken + 0.5), total, math.floor(list[order[1] * 2 - 1] + 0.5)
end

-- True when the cap bites at this many units listed: only there do the two formulas give different prices.
function P.Capped(units)
	return math.ceil((units or 0) * SHARE) > P.CAP
end

function P.Unpack(packed)
	local head, list = packed:match("^([^|]*)|?(.*)$")
	local day, price, units, at, lowest = head:match("^(%-?%d+):(%d+):(%d+):?(%d*):?(%d*)$")
	local entry = { day = tonumber(day), price = tonumber(price), units = tonumber(units), days = {}, metric = 1 }
	if at and at ~= "" then entry.at = P.EPOCH + tonumber(at) * 60 end
	if lowest and lowest ~= "" then entry.lowest = tonumber(lowest) end
	for item in list:gmatch("[^,]+") do
		local d, p, n, m = item:match("^(%-?%d+):(%d+):(%d+):?(%d*)$")
		if d then
			entry.days[#entry.days + 1] = { day = tonumber(d), price = tonumber(p), scans = tonumber(n), metric = tonumber(m) or 1 }
		end
	end
	-- The latest scan's formula is its day's (Record writes both at once).
	for _, d in ipairs(entry.days) do
		if d.day == entry.day then entry.metric = d.metric end
	end
	return entry
end

-- The head's optional fields as P.Pack writes them: ":<at>[:<lowest>]", "::<lowest>" or "". P.RecordFast shares it.
local function HeadTail(at, lowest)
	local tail = at and at >= P.EPOCH and (":%d"):format(math.floor((at - P.EPOCH) / 60)) or ""
	-- Prices with %.0f: the client's %d is 32-bit and a price past 2^31 copper (214k gold) overflowed it (2026-10-09).
	if lowest then tail = (tail == "" and ":" or tail) .. (":%.0f"):format(lowest) end
	return tail
end

function P.Pack(entry)
	local days = {}
	for i, d in ipairs(entry.days) do
		local metric = (d.metric or 1) ~= 1 and (":%d"):format(d.metric) or ""
		days[i] = ("%d:%.0f:%d%s"):format(d.day, d.price, d.scans, metric)
	end
	return ("%d:%.0f:%d%s|%s"):format(entry.day, entry.price, entry.units, HeadTail(entry.at, entry.lowest), table.concat(days, ","))
end

-- SpookieUI's own store once the history lives in SpookieUI_AuctionHistory (Modules/AuctionHouse/History.lua): per key
-- only its latest scan and its normal price, "day:price:units:at:lowest:normal" (at, lowest and normal may be empty).
-- Everything outside the Auction House (tooltips, the loot feed, the Recipes window) reads this; the days stay in the
-- history file, which loads at the Auction House.
function P.PackLatest(entry, normal)
	local at = entry.at and entry.at >= P.EPOCH and tostring(math.floor((entry.at - P.EPOCH) / 60)) or ""
	local lowest = entry.lowest and ("%.0f"):format(entry.lowest) or ""
	local norm = normal and ("%.0f"):format(normal) or ""
	return ("%d:%.0f:%d:%s:%s:%s"):format(entry.day, entry.price, entry.units, at, lowest, norm)
end

function P.UnpackLatest(packed)
	if type(packed) ~= "string" then return nil end
	local day, price, units, at, lowest, normal = packed:match("^(%-?%d+):(%d+):(%d+):(%d*):(%d*):(%d*)$")
	if not day then return nil end
	local entry = { day = tonumber(day), price = tonumber(price), units = tonumber(units), days = {}, metric = P.METRIC }
	if at ~= "" then entry.at = P.EPOCH + tonumber(at) * 60 end
	if lowest ~= "" then entry.lowest = tonumber(lowest) end
	if normal ~= "" then entry.normal = tonumber(normal) end
	return entry
end

-- A latest string's head as P.Unpack reads it (the normal price left off), or nil.
function P.HeadOf(latest)
	if type(latest) ~= "string" then return nil end
	return (latest:match("^(%-?%d+:%d+:%d+:%d*:%d*):%d*$"))
end

-- A full packed key as a latest string, its normal price worked out from its days.
function P.LatestOf(packed)
	local entry = P.Unpack(packed)
	return P.PackLatest(entry, P.Normal(entry))
end

-- The days a trend or the normal price may set against the latest scan: those of its formula. A day from before
-- 0.77.6 (metric 1) still counts while the latest scan is thin - the cap did not bite, both formulas give the same
-- number - but not for a deep item: its trend starts again from 0.77.6's first scan rather than set 40c against 52c.
function P.Days(entry)
	local metric = entry.metric or 1
	local oldToo = metric == P.METRIC and not P.Capped(entry.units)
	local days = {}
	for _, d in ipairs(entry.days) do
		local m = d.metric or 1
		if m == metric or (oldToo and m == 1) then days[#days + 1] = d end
	end
	return days
end

local function DropOld(entry, today, keepDays)
	local keep = keepDays or P.DAYS
	local kept = {}
	for _, d in ipairs(entry.days) do
		if d.day > today - keep then kept[#kept + 1] = d end
	end
	entry.days = kept
end

-- at (optional): the scan's server time (GetServerTime()); a scan that passes none leaves the entry without one.
-- lowest (optional): the scan's cheapest unit buyout (P.ScanPrice's third value). price is P.METRIC's market price.
-- The day's entry is found wherever it is and a new one goes in day order: after the switch to local days a player
-- west of UTC can have a stored day one ahead of today. A day averaged with the old formula (a scan before the update
-- on the same day) starts again from this scan: one day, one formula.
-- A troll listing (one auction at a million gold, 2026-10-09) is no price: a scan more than P.OUTLIER times the
-- item's usual price over the kept days is not recorded, so it can neither set the price nor drag a day's average.
-- 0.99.518 (report 20261214-040847, Two of Warlords: 186g on every page, 39g in the tooltip for two hours): a price can
-- climb past that in a day, and the cheapest of the kept days then refused every later one. So it must be as far over
-- the last price recorded too; force records it whatever it is (AuctionHouse.lua: many auctions ask about the same).
P.OUTLIER = 25
P.CROWD = 5 -- this many auctions of an item sold one by one are a market, not a troll
local function Outlier(price, usual, last)
	return usual ~= nil and price > usual * P.OUTLIER and (last == nil or price > last * P.OUTLIER)
end

function P.Record(packed, today, price, units, at, lowest, keepDays, force)
	local entry = packed and P.Unpack(packed) or { days = {} }
	local usual
	for _, d in ipairs(entry.days) do
		if d.day ~= today and d.price and d.price > 0 then usual = usual and math.min(usual, d.price) or d.price end
	end
	if not force and Outlier(price, usual, entry.price) then return packed end
	entry.day, entry.price, entry.units, entry.at, entry.lowest = today, price, units, at, lowest
	local found, after
	for i, d in ipairs(entry.days) do
		if d.day == today then found = d break end
		if d.day > today and not after then after = i end
	end
	if found and (found.metric or 1) ~= P.METRIC then
		found.price, found.scans, found.metric = price, 1, P.METRIC
	elseif found and Outlier(found.price, usual, price) then
		found.price, found.scans = price, 1 -- a day an outlier got into before 0.86.4 starts again
	elseif found then
		found.price = math.floor((found.price * found.scans + price) / (found.scans + 1) + 0.5)
		found.scans = found.scans + 1
	else
		table.insert(entry.days, after or #entry.days + 1, { day = today, price = price, scans = 1, metric = P.METRIC })
	end
	DropOld(entry, today, keepDays)
	if keepDays and keepDays <= 0 then return P.HeadOnly(P.Pack(entry)) end
	return P.Pack(entry)
end

-- P.Record for the scan's save (Scan.lua, audit #1): the same string back, made without P.Unpack / P.Pack. The days are
-- walked in the string, today's day is rewritten in place or spliced in day order, expired days are cut off the front
-- (as P.Prune does); the days in between are copied as they are. One scan of 12,000 keys through P.Record made 34 MB
-- of tables. Anything P.Pack would not have written as it stands (a damaged day, an explicit metric 1, a leading zero,
-- days out of order), a key without "|", keepDays <= 0 and today's day of another metric take P.Record itself. A key's
-- first price is its head and today's day.
local DAY_ITEM = "^(%-?%d+):(%d+):(%d+):?(%d*)"
local COMMA, COLON = 44, 58
function P.RecordFast(packed, today, price, units, at, lowest, keepDays, force)
	local keep = keepDays or P.DAYS
	local metric = P.METRIC ~= 1 and (":%d"):format(P.METRIC) or ""
	if packed == nil and keep > 0 then
		return ("%d:%.0f:%d%s|%d:%.0f:1%s"):format(today, price, units, HeadTail(at, lowest), today, price, metric)
	end
	local bar = packed and keep > 0 and packed:find("|", 1, true)
	-- A field starts after "|", ":", "," or "-": a "0" there followed by a digit is a leading zero.
	if not bar or packed:find("[|:,%-]0%d", bar) or packed:find("-0:", bar, true) then
		return P.Record(packed, today, price, units, at, lowest, keepDays, force)
	end
	local limit, len = today - keep, #packed
	-- cut: where the kept days start. found*: today's day. afterAt: the first later day (a new today goes before it).
	local pos, cut, kept = bar + 1, bar + 1, false
	local usual, foundAt, foundEnd, foundPrice, foundScans, foundMetric, afterAt
	while pos <= len do
		local _, last, d, p, n, m = packed:find(DAY_ITEM, pos)
		if not last then return P.Record(packed, today, price, units, at, lowest, keepDays, force) end
		local follow = packed:byte(last + 1)
		if (follow and (follow ~= COMMA or last + 1 == len)) or m == "1" or (m == "" and packed:byte(last) == COLON) then
			return P.Record(packed, today, price, units, at, lowest, keepDays, force)
		end
		local nextAt = follow and last + 2 or last + 1
		local day, value = tonumber(d), tonumber(p)
		if day <= limit then
			if kept then return P.Record(packed, today, price, units, at, lowest, keepDays, force) end -- out of order
			cut = nextAt
		else
			kept = true
		end
		if day == today then
			if not foundAt then foundAt, foundEnd, foundPrice, foundScans, foundMetric = pos, last, value, tonumber(n), m end
		else
			if value > 0 then usual = usual and math.min(usual, value) or value end
			if day > today and not afterAt and not foundAt then afterAt = pos end
		end
		pos = nextAt
	end
	if not force and Outlier(price, usual, tonumber(packed:match("^%-?%d+:(%d+)"))) then return packed end
	local head = ("%d:%.0f:%d%s|"):format(today, price, units, HeadTail(at, lowest))
	if foundAt then
		if (tonumber(foundMetric) or 1) ~= P.METRIC then return P.Record(packed, today, price, units, at, lowest, keepDays, force) end
		local dayPrice, scans = price, 1 -- a day an outlier got into before 0.86.4 starts again (P.Record)
		if not Outlier(foundPrice, usual, price) then
			dayPrice, scans = math.floor((foundPrice * foundScans + price) / (foundScans + 1) + 0.5), foundScans + 1
		end
		return head .. packed:sub(cut, foundAt - 1) .. ("%d:%.0f:%d%s"):format(today, dayPrice, scans, metric) .. packed:sub(foundEnd + 1)
	end
	local item = ("%d:%.0f:1%s"):format(today, price, metric)
	if afterAt then return head .. packed:sub(cut, afterAt - 1) .. item .. "," .. packed:sub(afterAt) end
	if cut > len then return head .. item end
	return head .. packed:sub(cut) .. "," .. item
end

-- Days are stored in order (P.Record), so the expired ones are the first after "|": they are cut off the string,
-- with no unpacking and no repacking. Only a key without "|" takes the slow way.
function P.Prune(packed, today, keepDays)
	local limit = today - (keepDays or P.DAYS)
	local cut = packed:find("|", 1, true)
	if cut then
		local pos = cut + 1
		while true do
			local _, last, day = packed:find("^(%-?%d+):[^,]*,?", pos)
			if not day or tonumber(day) > limit then break end
			pos = last + 1
		end
		if pos > #packed then return nil end
		if pos == cut + 1 then return packed end
		return packed:sub(1, cut) .. packed:sub(pos)
	end
	local entry = P.Unpack(packed)
	local before = #entry.days
	DropOld(entry, today, keepDays)
	if #entry.days == 0 then return nil end
	if #entry.days == before then return packed end
	return P.Pack(entry)
end

-- One key under the limits; nil when it goes. A version unseen for versionUnseen days goes; one kept with versionDays 0
-- keeps its latest scan (the head) only, else its days past versionDays are cut (a head-only version stays when history
-- is turned on). A plain key keeps `days` of history and goes once none is left, as before.
function P.PruneKey(key, packed, today, limits)
	if P.IsVersionKey(key) then
		local day = P.HeadDay(packed)
		if not day or day <= today - limits.versionUnseen then return nil end
		if limits.versionDays <= 0 then return P.HeadOnly(packed) end
		return P.Prune(packed, today, limits.versionDays) or P.HeadOnly(packed)
	end
	local oldest = P.OldestDay(packed)
	if oldest and oldest > today - limits.days then return packed end
	return P.Prune(packed, today, limits.days)
end

-- SpookieUI's own latest prices (store version 2): a key whose latest scan is older than its limit goes - a plain item
-- after `days`, a version after `versionUnseen`. The days themselves live in the history file (History.lua H.Prune).
function P.PruneLatest(house, today, limits)
	for key, latest in pairs(house) do
		local day = type(latest) == "string" and P.HeadDay(latest)
		local limit = P.IsVersionKey(key) and limits.versionUnseen or limits.days
		if not day or day <= today - limit then house[key] = nil end
	end
end

-- A whole house at login: every key pruned, and a bare item-ID key dropped once a newer scan priced the same item
-- under a version key ("id+bonus" or "id:suffix"). Bare keys of versioned gear are what scans before 0.33.5 wrote;
-- they would otherwise stay 14 days and price every version alike. "Newer": the version's last scan has a time and
-- the bare one has none or an older one, or (no times) a later day. A real bare version seen by the same scan keeps
-- its key (same time).
local function Newer(version, bare)
	if version.at then return not bare.at or version.at > bare.at end
	return not bare.at and version.day > bare.day
end

-- The oldest day a packed key holds. Days are stored in order (P.Record), so it is the first one after "|": a string
-- match, no unpacking (audit 2026-10-08 H1: unpacking 12,000 keys at every login took a second and 63 MB).
function P.OldestDay(packed)
	return tonumber(packed:match("|(%-?%d+):"))
end

-- bareDone: the house has no bare key from before 0.33.5 left, so that pass is skipped. Returns true while such a
-- key is still there (the caller keeps running the pass, once a day, until they are gone).
function P.PruneHouse(house, today, bareDone, limits)
	if limits then
		for key, packed in pairs(house) do house[key] = P.PruneKey(key, packed, today, limits) end
	else
		local limit = today - P.DAYS
		for key, packed in pairs(house) do
			local oldest = P.OldestDay(packed)
			if not oldest or oldest <= limit then house[key] = P.Prune(packed, today) end
		end
	end
	if bareDone then return false end
	-- Only a bare key from before 0.33.5 (no scan time stored) goes: a bare key the scan still writes is a real
	-- item with no versions and keeps its history (review 0.34). The head has a time when a 4th field is a number.
	local stale
	for key, packed in pairs(house) do
		if type(key) == "string" and key:find("^%d+$") and not packed:find("^%-?%d+:%d+:%d+:%d") then
			stale = stale or {}
			stale[key] = true
		end
	end
	if not stale then return false end
	local latest = {}
	for key, packed in pairs(house) do
		local id = type(key) == "string" and key:match("^(%d+)[+:]")
		if id and stale[id] then
			local entry = P.Unpack(packed)
			if entry.day and (not latest[id] or Newer(entry, latest[id])) then latest[id] = entry end
		end
	end
	local left = false
	for id in pairs(stale) do
		local bare = P.Unpack(house[id])
		if bare.day and not bare.at then
			if latest[id] and Newer(latest[id], bare) then house[id] = nil else left = true end
		end
	end
	return left
end

-- The median of the days of the latest scan's formula (P.Days), once 3 of them are known.
function P.Normal(entry)
	local days = P.Days(entry)
	local n = #days
	if n < P.MIN_DAYS then return nil end
	local prices = {}
	for i, d in ipairs(days) do prices[i] = d.price end
	table.sort(prices)
	if n % 2 == 1 then return prices[(n + 1) / 2] end
	return math.floor((prices[n / 2] + prices[n / 2 + 1]) / 2 + 0.5)
end

-- A deal (part 5): an auction that costs less than a vendor pays for what it holds. buyout is the whole auction's
-- price, vendor the vendor's price for one. The profit in copper, or nil when it is none.
function P.DealProfit(buyout, count, vendor)
	if not (buyout and buyout > 0 and vendor and vendor > 0 and count and count > 0) then return nil end
	local profit = vendor * count - buyout
	return profit > 0 and profit or nil
end

-- Selling (parts 2-3). The price an auction goes up at: the lowest live listing less the undercut, else the normal
-- price, never under 1 copper; nil when neither is known.
function P.PostPrice(live, normal, undercut)
	local base = live or normal
	if not base then return nil end
	return math.max(1, math.floor(base - (undercut or 1)))
end

-- What the AH brings after its cut and the deposit, in copper.
function P.NetAfterFees(price, count, deposit, cut)
	return math.floor(price * count * (1 - cut)) - (deposit or 0)
end

-- A popup slot: "none" (no price), "vendor" (a vendor pays at least what the AH brings - never posted unless
-- chosen), "low" (under threshold x the normal price), else "ready".
-- The vendor test compares the sale's money after the cut, without the deposit (0.99.196): the deposit comes back when
-- the auction sells (Blizzard support "How is the auction house fee calculated?"; Icy Veins on Forever's AH; our own
-- Sell popup says "back when they sell"). Until then it was taken off as a cost, so Keeper's Woolies at 1g 99s (1g 89s
-- after the cut, ~82s deposit) read "Vendor it" against 1g 36s (the user, 2026-11-23). The deposit is a risk only (lost
-- when it does not sell) and stays a parameter for callers that keep passing it.
function P.SlotState(price, count, vendor, normal, threshold, cut, deposit)
	if not price then return "none" end
	if vendor and vendor > 0 and P.NetAfterFees(price, count, 0, cut) <= vendor * count then return "vendor" end
	if normal and price < normal * threshold then return "low" end
	return "ready"
end

-- The Sell list's word on a price against its normal price (docs/mockups/ah-sell-v4.html): "waylow" under half of
-- threshold x normal (2026-10-04: -26% and -85% both read "Very low"), "verylow" under threshold x normal
-- (SlotState's "low", the same comparison), "bitlow" under halfway from there to the normal price, else "good";
-- "nohistory" without a normal price. Second value: how far under the normal price, in whole percent.
function P.PriceVerdict(price, normal, threshold)
	if not (price and normal and normal > 0) then return "nohistory", 0 end
	local below = math.floor((1 - price / normal) * 100 + 0.5)
	if price < normal * threshold / 2 then return "waylow", below end
	if price < normal * threshold then return "verylow", below end
	if price < normal * (1 + threshold) / 2 then return "bitlow", below end
	return "good", below
end

-- Copper rounded so GetMoneyString shows two units at most (the Sell list and its total, "about"): from 1 gold on
-- to whole silver, under it as it is (silver and copper).
function P.CompactCopper(copper)
	copper = math.max(0, math.floor((copper or 0) + 0.5))
	if copper >= 10000 then return math.floor(copper / 100 + 0.5) * 100 end
	return copper
end
