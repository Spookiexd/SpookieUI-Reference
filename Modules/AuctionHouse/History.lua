-- The Auction House price history in its own load-on-demand addon (spec 2026-10-11 section 9 "Saved file"; the user,
-- 2026-10-11: "..."). SpookieUI_AuctionHistory holds nothing but its
-- SavedVariables, SpookieUIAuctionHistoryDB: { version = 1, houses = { [house] = { [key] = packed } }, pruned }.
-- This file loads it (C_AddOns.LoadAddOn) when the Auction House opens or the Prices tab asks, once per session, and
-- owns the table. A client that cannot load it (the folder not synced, disabled in the AddOn list, LoadAddOn refused)
-- keeps working from SpookieUI's own store as before; /spookie probe lod says which.
local _, ns = ...
local P = ns.AuctionPrices

local H = {}
ns.AuctionHistory = H
H.ADDON = "SpookieUI_AuctionHistory"

local Guard = ns.Guard("auction")
local tried, loaded, why = false, false, nil

-- Loads the addon once per session; true when its table is there. A failure is not tried again until the next reload.
function H.Load()
	if loaded then return true end
	if tried then return false, why end
	tried = true
	if not (C_AddOns and C_AddOns.LoadAddOn) then
		why = "NO_API"
		return false, why
	end
	local ok, done, reason = pcall(C_AddOns.LoadAddOn, H.ADDON)
	if ok and done then
		loaded = true
		Guard(H.Prepare)()
	else
		why = ok and tostring(reason or "NOT_LOADED") or "ERROR"
	end
	return loaded, why
end

function H.Loaded() return loaded end

-- The history table (nil until the addon loaded); a missing or unknown one starts empty.
function H.DB()
	if not loaded then return nil end
	if type(SpookieUIAuctionHistoryDB) ~= "table" or SpookieUIAuctionHistoryDB.version ~= 1 then
		SpookieUIAuctionHistoryDB = { version = 1, houses = {}, pruned = {} }
	end
	return SpookieUIAuctionHistoryDB
end

-- This house's history (nil until loaded). It never loads by itself: the Auction House opening or the Prices tab does.
function H.House()
	local db = H.DB()
	if not db then return nil end
	local key = ns.Auction.HouseKey()
	db.houses[key] = db.houses[key] or {}
	return db.houses[key]
end

-- The move, at the first load of the history file: every house's strings are copied into it and SpookieUI's store turns
-- into latest prices (version 2). Until 0.93 it ran in two phases with a token in both files, so that no price was lost
-- on a client that did not keep the file - the beta's SavedVariables loss, fixed since build 70009 (workarounds audit
-- 2026-10-18; the user's store is version 2 since 2026-10-11). A new install's empty store moves at once too.
-- A copy never replaces a house: it merges per key, because after the move the history file holds the only copy of the
-- days, and a store that was reset or restored to an older version 1 file must not wipe or roll them back. A key the
-- history lacks is copied as it is; for a key both hold, the days of both are kept (the newer scan's on the same day)
-- and the head is the newer scan's (day, then time - parsed, never compared as strings).
local function Readable(packed)
	if type(packed) ~= "string" then return nil end
	local entry = P.Unpack(packed)
	if entry.day and entry.price and entry.units then return entry end
	return nil
end

local function HeadNewer(a, b)
	if a.day ~= b.day then return a.day > b.day end
	return (a.at or 0) > (b.at or 0)
end

local function MergeKey(have, mine)
	if have == mine then return have end
	local kept, fresh = Readable(have), Readable(mine)
	if not fresh then return have end
	if not kept then return mine end
	local newer, older = kept, fresh
	if HeadNewer(fresh, kept) then newer, older = fresh, kept end
	local byDay = {}
	for _, d in ipairs(older.days) do byDay[d.day] = d end
	for _, d in ipairs(newer.days) do byDay[d.day] = d end
	local days = {}
	for _, d in pairs(byDay) do days[#days + 1] = d end
	if newer == kept and #days == #kept.days then return have end -- nothing in the copy that the history lacks
	table.sort(days, function(a, b) return a.day < b.day end)
	newer.days = days
	return P.Pack(newer)
end

local function CopyHouses(store, db)
	for houseKey, house in pairs(store.houses) do
		local into = db.houses[houseKey]
		if type(into) ~= "table" then into = {} db.houses[houseKey] = into end
		for key, packed in pairs(house) do
			if Readable(packed) then -- a broken string is not copied
				into[key] = type(into[key]) == "string" and MergeKey(into[key], packed) or packed
			end
		end
	end
end

function H.Migrate(store, db)
	CopyHouses(store, db)
	local moved = next(store.houses) ~= nil
	local latest = {}
	for houseKey, house in pairs(store.houses) do
		local out, into = {}, db.houses[houseKey] or {}
		for key, packed in pairs(house) do
			local from = Readable(into[key]) and into[key] or packed -- the merged string has the most days
			if Readable(from) then out[key] = P.LatestOf(from) end
		end
		latest[houseKey] = out
	end
	-- A key only the history holds (the store was reset, or restored from an older file) gets its latest price too:
	-- tooltips, the loot feed and the Recipes window read the store. Within the limits, as P.PruneLatest keeps them.
	local today = P.Day(GetServerTime())
	local limits = ns.Auction.Limits()
	for houseKey, house in pairs(db.houses) do
		if type(house) == "table" then
			local out = latest[houseKey] or {}
			for key, packed in pairs(house) do
				local day = out[key] == nil and type(key) == "string" and Readable(packed) and P.HeadDay(packed)
				local limit = P.IsVersionKey(key) and limits.versionUnseen or limits.days
				if day and day > today - limit then out[key] = P.LatestOf(packed) end
			end
			if next(out) then latest[houseKey] = out end
		end
	end
	-- (historyToken / token: the two-phase move's marks, cleared from files that still carry one)
	store.houses, store.version, store.historyToken = latest, 2, nil
	db.token = nil
	store.pruned = {}
	ns.Auction.ForgetVersions()
	if moved then ns.Print("Auction House: the price history now loads only at the Auction House.") end
	return "done"
end

-- The history file pruned by the page's limits, once a day per house (and at once when the limits change). A version
-- keeps no history at "Latest scan": it goes from the file (SpookieUI keeps its latest price).
function H.Prune()
	local file = H.DB() -- the history file, not a settings table
	if not file or ns.Auction.Store().version ~= 2 then return end
	local today = P.Day(GetServerTime())
	local limits = ns.Auction.Limits()
	local signature = P.LimitsKey(limits)
	if type(file.pruned) ~= "table" or file.prunedWith ~= signature then file.pruned, file.prunedWith = {}, signature end
	if type(file.houses) ~= "table" then file.houses = {} end
	for houseKey, house in pairs(file.houses) do
		if type(house) ~= "table" then
			file.houses[houseKey] = nil
		elseif file.pruned[houseKey] ~= today then
			for key, packed in pairs(house) do
				-- a value that is not a price string (a damaged or hand-edited file) goes; the rest is still pruned
				if type(key) ~= "string" or type(packed) ~= "string" then
					house[key] = nil
				elseif P.IsVersionKey(key) and limits.versionDays <= 0 then
					house[key] = nil
				else
					house[key] = P.PruneKey(key, packed, today, limits)
				end
			end
			file.pruned[houseKey] = today
		end
	end
end

-- One scan moved from a faction's house to its realm's neutral house, once (0.99.116; the user's "2. ja" to a one-time
-- clean-up, 2026-11-15). Until 0.99.114 a scan at a neutral auction house was saved as the faction's prices. The
-- user's Everlook scan of 15 Nov 02:56 (SpookieProbe's trail: AUCTION_HOUSE_SHOW at Auctioneer Grizzlin, Winterspring,
-- "scan done: 37588 auctions" at 02:56:52; reports 20261115-025857 / 030336) went into the Horde house: every price
-- whose latest scan is that scan carries its scan minute, 458036 (minutes since P.EPOCH), and day 318. No other scan
-- of day 318 reached the Horde house (no other head of that day), so its day 318 is that scan alone.
-- Matched by the scan minute stored in each price's head, never by price. Per faction house ("<realm>-Horde" /
-- "-Alliance"), for every key whose latest scan is that one:
--   * the neutral house of the same realm ("<realm>-Neutral") gets that scan: its head, and day 318 in its days
--     (merged with what the neutral house already has: a newer head of its own stays, a day it has stays);
--   * the faction's house keeps its days before it, its head being its last day kept (price of that day, no scan
--     time, units unknown: 0), or loses the key when that scan was its only one;
--   * the Deals list saved by that scan moves too (its time is the scan's).
-- Anything else is left as it is. It runs once, when the history file is there (version 2: the days are in it; it
-- loads at the Auction House), and marks itself done in SpookieUIAuctionDB.moves; with nothing to move (another
-- character's realm, a friend's install) it only sets the mark. Returns how many prices moved.
H.EVERLOOK_SCAN = { flag = "everlook20261115", minute = 458036, day = 318 }
local function FactionHouse(houseKey) return type(houseKey) == "string" and (houseKey:find("%-Horde$") or houseKey:find("%-Alliance$")) and true or false end
function H.MoveScan(store, file, scan)
	if type(store) ~= "table" or type(store.houses) ~= "table" or type(scan) ~= "table" then return 0 end
	if type(store.moves) == "table" and store.moves[scan.flag] then return 0 end
	if store.version == 2 and not (type(file) == "table" and type(file.houses) == "table") then return 0 end -- waits for the days
	local at = P.EPOCH + scan.minute * 60
	local moved = 0
	-- A full price string split: the scan's own entry for the neutral house, and the faction's days before it (or nil).
	local function Split(packed)
		local e = type(packed) == "string" and P.Unpack(packed)
		if not (e and e.day == scan.day and e.at == at) then return nil end
		local keep, own = {}, nil
		for _, d in ipairs(e.days) do
			if d.day == scan.day then own = d else keep[#keep + 1] = d end
		end
		local n = { day = e.day, price = e.price, units = e.units, at = e.at, lowest = e.lowest, metric = e.metric,
			days = { own or { day = scan.day, price = e.price, scans = 1, metric = e.metric } } }
		local rest
		if #keep > 0 then
			local last = keep[#keep]
			rest = { day = last.day, price = last.price, units = 0, metric = last.metric or 1, days = keep }
		end
		return n, rest
	end
	-- The scan's entry into what the neutral house already has (a full string or nil): a full string.
	local function Merge(existing, n)
		local e = type(existing) == "string" and P.Unpack(existing)
		if not (e and e.day) then return P.Pack(n) end
		local has = false
		for _, d in ipairs(e.days) do if d.day == scan.day then has = true end end
		if not has then
			e.days[#e.days + 1] = n.days[1]
			table.sort(e.days, function(a, b) return a.day < b.day end)
		end
		if e.day < n.day or (e.day == n.day and (e.at or 0) < n.at) then
			e.day, e.price, e.units, e.at, e.lowest, e.metric = n.day, n.price, n.units, n.at, n.lowest, n.metric
		end
		return P.Pack(e)
	end
	local faction = {}
	for houseKey, house in pairs(store.houses) do
		if FactionHouse(houseKey) and type(house) == "table" then faction[#faction + 1] = houseKey end
	end
	for _, houseKey in ipairs(faction) do
		local house = store.houses[houseKey]
		local nKey = (houseKey:gsub("%-[^%-]+$", "-Neutral"))
		local keys = {}
		for key in pairs(house) do keys[#keys + 1] = key end
		for _, key in ipairs(keys) do
			local value = house[key]
			if store.version == 2 then
				local latest = P.UnpackLatest(value)
				if latest and latest.day == scan.day and latest.at == at then
					local hist = file.houses[houseKey]
					local histValue = type(hist) == "table" and hist[key] or nil
					local n, rest = Split(histValue)
					-- No history of that scan: the neutral side is built from the latest scan alone. A history entry whose
					-- newest day is an older scan (the file not saved after the Everlook scan) stays as it is, and the
					-- faction's latest is read from it again (review 0.99.118: it was dropped).
					local keepHist = false
					if not n then
						n = { day = latest.day, price = latest.price, units = latest.units, at = latest.at, lowest = latest.lowest,
							metric = P.METRIC, days = { { day = scan.day, price = latest.price, scans = 1, metric = P.METRIC } } }
						rest = nil
						keepHist = type(histValue) == "string"
					end
					file.houses[nKey] = type(file.houses[nKey]) == "table" and file.houses[nKey] or {}
					local merged = Merge(file.houses[nKey][key], n)
					if P.KeepDays(key, ns.Auction.Limits()) > 0 then file.houses[nKey][key] = merged end
					store.houses[nKey] = type(store.houses[nKey]) == "table" and store.houses[nKey] or {}
					local have = P.UnpackLatest(store.houses[nKey][key])
					if not have or have.day < n.day or (have.day == n.day and (have.at or 0) <= n.at) then
						local m = P.Unpack(merged)
						store.houses[nKey][key] = P.PackLatest(m, P.Normal(m))
					end
					if keepHist then
						house[key] = P.LatestOf(histValue)
					elseif rest then
						if type(hist) == "table" then hist[key] = P.Pack(rest) end
						house[key] = P.PackLatest(rest, P.Normal(rest))
					else
						if type(hist) == "table" then hist[key] = nil end
						house[key] = nil
					end
					moved = moved + 1
				end
			else
				local n, rest = Split(value)
				if n then
					store.houses[nKey] = type(store.houses[nKey]) == "table" and store.houses[nKey] or {}
					store.houses[nKey][key] = Merge(store.houses[nKey][key], n)
					house[key] = rest and P.Pack(rest) or nil
					moved = moved + 1
				end
			end
		end
		local deals = type(store.deals) == "table" and store.deals[houseKey]
		if type(deals) == "table" and type(deals.at) == "number" and math.floor((deals.at - P.EPOCH) / 60) == scan.minute then
			local there = store.deals[nKey]
			if not (type(there) == "table" and type(there.at) == "number" and there.at > deals.at) then store.deals[nKey] = deals end
			store.deals[houseKey] = nil
		end
	end
	store.moves = type(store.moves) == "table" and store.moves or {}
	store.moves[scan.flag] = true
	return moved
end

-- Right after the addon loaded: the move (a version 1 store), the prune, then the one-time scan move (H.MoveScan).
function H.Prepare()
	local db = H.DB()
	if not db then return end
	local store = ns.Auction.Store()
	if store.version == 1 then H.Migrate(store, db) end
	H.Prune()
	if H.MoveScan(store, db, H.EVERLOOK_SCAN) > 0 then
		if ns.Auction.ForgetVersions then ns.Auction.ForgetVersions() end
		if ns.Auction.TooltipCache then ns.Auction.TooltipCache:Clear() end
	end
end

-- docs/harness/ahhistory.lua, ahsplit.lua: as after a /reload (nothing loaded on demand yet this session).
function H.ForgetSession() tried, loaded, why = false, false, nil end

-- Listened to only while a tab or the price line is on (plan 2026-10-12 Task 28): each reads the scans this history
-- keeps. AuctionHouse.lua's Refresh runs every tabApply, at login and at each settings change.
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function()
	if ns.Auction.AnyOn() then H.Load() end
end))
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = function()
	if ns.Auction.AnyOn() then events:RegisterEvent("AUCTION_HOUSE_SHOW") else events:UnregisterEvent("AUCTION_HOUSE_SHOW") end
	-- Turned on at an open auction house: its AUCTION_HOUSE_SHOW has passed, so the history loads now.
	if ns.Auction.AnyOn() and AuctionHouseFrame and AuctionHouseFrame:IsShown() then H.Load() end
end

-- /spookie probe lod: whether this client loads a load-on-demand addon of ours and keeps its SavedVariables (rulebook
-- section 4: a brand-new folder after a /reload is still [OPEN]). Run it, /reload, run it again: "runs" goes up by one
-- when the history file was written at the reload and read back.
local function Ask(fn, ...)
	if type(fn) ~= "function" then return "missing" end
	local ok, a, b = pcall(fn, ...)
	if not ok then return "error" end
	return tostring(a) .. (b ~= nil and (" " .. tostring(b)) or "")
end
ns.Slash.Probe("lod", function()
	local api = C_AddOns or {}
	ns.Print(("lod: %s exists %s, enabled %s, load on demand %s, loaded %s"):format(H.ADDON, Ask(api.DoesAddOnExist, H.ADDON),
		Ask(api.GetAddOnEnableState, H.ADDON, UnitName("player")), Ask(api.IsAddOnLoadOnDemand, H.ADDON), Ask(api.IsAddOnLoaded, H.ADDON)))
	local done, reason = H.Load()
	ns.Print(("lod: LoadAddOn %s%s, now loaded %s"):format(tostring(done), reason and (" (" .. reason .. ")") or "", Ask(api.IsAddOnLoaded, H.ADDON)))
	local file = H.DB()
	if file then
		file.probeRuns = (tonumber(file.probeRuns) or 0) + 1
		local houses = 0
		for _ in pairs(file.houses) do houses = houses + 1 end
		ns.Print(("lod: history file read back, runs %d (one more than last time = it was saved), %d house(s)"):format(file.probeRuns, houses))
	end
	local store = ns.Auction.Store()
	ns.Print(("lod: SpookieUI's price store version %s"):format(tostring(store.version)))
end, "whether the Auction House history addon loads and keeps its file")
