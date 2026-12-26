-- Quality of life > Auction House, part 1 (docs/specs/2026-09-30-auction-house-design.md): a Scan button on the AH
-- (Scan.lua), 14 days of prices (Prices.lua) and a price line at the bottom of item tooltips, under Item ID.
-- Prices live in their own SavedVariable, SpookieUIAuctionDB, per realm and faction, so the settings file stays small.
local _, ns = ...

local P = ns.AuctionPrices
local MODULE_ID = "auction"
local A = {}
ns.Auction = A

local Guard = ns.Guard("auction")

-- The neutral auction houses (client data, the AuctionHouse table, unchanged in builds 70755-70938): the faction
-- houses take a 5% deposit rate and a 5% cut, Steamwheedle's "Blackwater Auction House" (faction 369: Booty Bay,
-- Gadgetzan, Everlook) 25% and 15%. No API names the house (rulebook "commodities and item classes": no
-- GetAuctionHouseInfo, no IsNeutralAuctionHouse), so the zone the player stands in while the AH is open tells them
-- apart: Stranglethorn Vale 1434, Tanaris 1446, Winterspring 1452 (Forever's map IDs). Its prices are a house of their
-- own ("realm-Neutral"): until 0.99.114 a neutral scan went into the faction's prices.
local NEUTRAL_ZONES = { [1434] = true, [1446] = true, [1452] = true }
local neutralAt, neutral
function A.AtNeutral()
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then return false end
	local now = GetTime()
	if neutralAt == now then return neutral end -- once a frame: tooltips ask for the house per line
	neutralAt, neutral = now, false
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	for _ = 1, 4 do -- the zone, or a map inside it
		if type(map) ~= "number" then break end
		if NEUTRAL_ZONES[map] then neutral = true break end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
		map = type(info) == "table" and info.parentMapID or nil
	end
	return neutral
end
-- Our AH tooltips beside the window, never over it (0.99.114, the user 2026-11-15 on Cancel undercut's: "..."): GameTooltip outside AuctionHouseFrame's right edge, its top level
-- with the owner's; left of the window when the screen has no room on the right (prefer "left": that side first); over
-- the window's top edge when neither side has room (0.99.115). Owned by `owner` as before (IsOwned, Hide on leave).
-- Returns the side it took ("right", "left", "above").
local TIP_ROOM, TIP_GAP = 330, 4
function A.TipBeside(owner, prefer)
	local frame = AuctionHouseFrame
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	if not frame then GameTooltip:SetPoint("TOPLEFT", owner, "TOPRIGHT", TIP_GAP, 0) return "right" end
	local scale = frame:GetEffectiveScale() or 1
	local tipScale = GameTooltip:GetEffectiveScale() or 1
	local screen = UIParent and UIParent:GetRight() and UIParent:GetRight() * (UIParent:GetEffectiveScale() or 1) or math.huge
	local right, left = (frame:GetRight() or 0) * scale, (frame:GetLeft() or 0) * scale
	local roomRight = right + TIP_ROOM * tipScale <= screen
	local roomLeft = left - TIP_ROOM * tipScale >= 0
	local side = prefer == "left" and (roomLeft or not roomRight) and "left" or (roomRight or not roomLeft) and "right" or "left"
	local top, ownerTop = frame:GetTop(), owner and owner.GetTop and owner:GetTop()
	-- No room on either side (the window as wide as a small screen allows, 1024 at scale 1): over the window's top edge
	-- in the owner's column, growing up, rather than clamped back over the prices (0.99.115, the layout lint).
	if not roomRight and not roomLeft then
		local ownerLeft = owner and owner.GetLeft and owner:GetLeft()
		local ownerScale = owner and owner.GetEffectiveScale and owner:GetEffectiveScale() or scale
		local dx = ownerLeft and (ownerLeft * ownerScale - left) / tipScale or 0
		GameTooltip:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", math.max(0, dx), TIP_GAP)
		return "above"
	end
	local dy = (top and ownerTop) and (ownerTop - top) * scale / tipScale or 0
	if side == "right" then
		GameTooltip:SetPoint("TOPLEFT", frame, "TOPRIGHT", TIP_GAP, math.min(0, dy))
	else
		GameTooltip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -TIP_GAP, math.min(0, dy))
	end
	return side
end

-- The AH tooltips' last line, what the mouse does (0.99.116, the user 2026-11-15: "..."): Blizzard's own mouse-button art (the new player tutorial's atlases, checked with
-- C_Texture.GetAtlasInfo, kept once found), "Click" / "Right-click" without it, then a few words; Shift as a word. parts: a list
-- of { "left" | "right" | "shift", words }, joined by two spaces. One grey line, never wrapped.
local MOUSE_ATLAS = { left = "newplayertutorial-icon-mouse-leftbutton", right = "newplayertutorial-icon-mouse-rightbutton" }
local MOUSE_WORD = { left = "Click", right = "Right-click", shift = "Shift" }
local mouseMarks = {}
function A.Mouse(which)
	local mark = mouseMarks[which]
	if mark == nil then
		local atlas = MOUSE_ATLAS[which]
		local info = atlas and C_Texture and C_Texture.GetAtlasInfo and ns.Call(C_Texture.GetAtlasInfo, atlas)
		if type(info) ~= "table" then return MOUSE_WORD[which] or tostring(which) end -- asked again next time
		mark = ("|A:%s:14:11|a"):format(atlas)
		mouseMarks[which] = mark
	end
	return mark
end
function A.HintLine(parts)
	local out = {}
	for _, part in ipairs(parts) do out[#out + 1] = A.Mouse(part[1]) .. " " .. part[2] end
	return table.concat(out, "  ")
end
A.HINT_GREY = 0.5

-- A.houseOverride: the house a scan read, while its prices are saved (Scan.lua RunSlice; the AH may be closed by then).
-- Every price, history day, deal and Sell suggestion is read and written under this key, so the neutral house's never
-- mix with the faction's. Away from an open neutral AH it is the faction's house.
function A.HouseKey()
	if A.houseOverride then return A.houseOverride end
	return (ns.RealmName() or "?") .. "-" .. (A.AtNeutral() and "Neutral" or UnitFactionGroup("player") or "Neutral")
end

-- version 1: every key's full string (its days); version 2: the latest prices only, the days in SpookieUI_AuctionHistory
-- (History.lua moves them at the first load of the history file).
local function Store()
	local db = SpookieUIAuctionDB
	if type(db) ~= "table" or (db.version ~= 1 and db.version ~= 2) then
		SpookieUIAuctionDB = { version = 1, lastReplicate = 0, houses = {} }
	end
	return SpookieUIAuctionDB
end
A.Store = Store

-- Single items (gear, a card: one per auction) take a copper price like everything else. Report 20261210-033219,
-- Blizzard's own list of Three of Elementals: auctions at 58g 97s 98c and 58g 97s 99c, a copper apart. In the beta
-- (2026-10-01) a post at 8s 99c failed with "Internal auction error" and single items were kept to whole silver until
-- 0.99.467; should this house refuse a copper price again, Sell.lua notes it here (itemCopperRefused) and whole
-- silver is back. A.singleCopper false: the harness, whose server is the beta's.
-- The game says so itself where it can (C_AuctionHouse.SupportsCopperValues: Blizzard's sell page shows its copper box
-- by it, Blizzard_AuctionHouseSellFrame.lua:88): its answer comes first.
A.singleCopper = true
function A.SingleCopper()
	if not A.singleCopper or Store().itemCopperRefused then return false end
	local supports = C_AuctionHouse and C_AuctionHouse.SupportsCopperValues
	if supports then
		local ok, answer = pcall(supports)
		if ok and ns.Plain(answer, "boolean") == false then return false end
	end
	return true
end

function A.House()
	local store = Store()
	local key = A.HouseKey()
	store.houses[key] = store.houses[key] or {}
	return store.houses[key]
end

-- A key's latest price as { day, price, units, at, lowest, normal } (normal: the median of the kept days, or nil), from
-- SpookieUI's own store in either version. Tooltips, the loot feed and the Recipes window read this.
function A.Latest(key)
	local packed = A.House()[key]
	if type(packed) ~= "string" then return nil end
	if Store().version == 2 then return P.UnpackLatest(packed) end
	local entry = P.Unpack(packed)
	entry.normal = P.Normal(entry)
	return entry
end

-- A key's entry with its days for the Prices tab and the Sell list: the full string (version 1), or the history file's
-- (version 2: loaded here when it is not yet); a key the history does not hold is its latest price with its normal.
function A.Entry(key)
	if Store().version ~= 2 then
		local packed = A.House()[key]
		return packed and P.Unpack(packed) or nil
	end
	local H = ns.AuctionHistory
	local history = H and H.Load() and H.House()
	local packed = history and history[key]
	local latest = A.Latest(key)
	if not packed then return latest end
	local entry = P.Unpack(packed)
	-- Scans made while the history addon was missing reached SpookieUI's latest price only: when that is the newer scan
	-- (by day, then by time), the history's days keep their place and the head is the latest scan's.
	if latest and entry.day and (latest.day > entry.day or (latest.day == entry.day and (latest.at or 0) > (entry.at or 0))) then
		entry.day, entry.price, entry.units, entry.at, entry.lowest = latest.day, latest.price, latest.units, latest.at, latest.lowest
	end
	return entry
end

local versioned -- item IDs with a version key in this house (the tooltip's fallback); rebuilt after a scan or prune
-- The limits the page sets (P.LIMITS without settings); account-wide records, not profile settings (below).
function A.Limits(settings)
	settings = settings or A.db
	if type(settings) ~= "table" then return P.LIMITS end
	return {
		days = tonumber(settings.historyDays) or P.LIMITS.days,
		versionDays = tonumber(settings.versionDays) or P.LIMITS.versionDays,
		versionUnseen = tonumber(settings.versionUnseen) or P.LIMITS.versionUnseen,
	}
end

-- Prunes every house by the limits (P.PruneKey): days past an item's history length go, a random-suffix version is cut to
-- its latest scan (or its chosen days) and goes once unseen for versionUnseen days, keys with nothing left go, and so do
-- bare item-ID keys that a newer scan priced by version (P.PruneHouse). Runs at login and right after a settings change
-- (Refresh): once per day per house while the limits stay the same (store.pruned[house] = the day), and again at once
-- when any limit changed (store.prunedWith). A shorter length deletes saved history for good; a longer one restores
-- nothing. store.bareDone[house]: no bare key from before 0.33.5 is left, that pass is over.
local function Prune(settings)
	local store = Store()
	local today = P.Day(GetServerTime())
	local limits = A.Limits(settings)
	if type(store.pruned) ~= "table" then store.pruned = {} end
	if type(store.bareDone) ~= "table" then store.bareDone = {} end
	-- New limits (a shorter history chosen on the page, or the first login with them) apply now, not tomorrow.
	local signature = P.LimitsKey(limits)
	if store.prunedWith ~= signature then store.pruned, store.prunedWith = {}, signature end
	for key, house in pairs(store.houses) do
		if store.pruned[key] ~= today then
			if store.version == 2 then
				P.PruneLatest(house, today, limits) -- the days live in the history file (History.lua H.Prune)
			else
				local left = P.PruneHouse(house, today, store.bareDone[key], limits)
				store.bareDone[key] = not left or nil
			end
			store.pruned[key] = today
		end
	end
	-- Version 2: the history file follows the same limits at once when it is loaded (otherwise at its next load).
	local H = ns.AuctionHistory
	if store.version == 2 and H and H.Loaded() then H.Prune() end
	versioned = nil
end
A.Prune = Prune -- docs/harness/ahretention.lua

-- A scan's price into the store (Scan.lua Save): its history kept as long as the limits say. Version 2: the days go to
-- the history file (loaded at the Auction House, where scans run) and SpookieUI keeps the latest price with its normal;
-- with the history addon not loaded, the latest price is written and the last known normal kept. An outlier
-- (P.OUTLIER) writes nothing, as before. P.RecordFast: P.Record's string without its tables (audit #1); the full string
-- is unpacked once, for the normal price and the latest one.
-- A refused price is kept in refused (the last one per key, REFUSED_MAX keys): for a report to read, and as the first
-- half of a proof - about the same price CONFIRM seconds later is what the item costs now, whatever it cost before
-- (a price that jumped while you were away would be refused for as long as the old days are kept). Not past
-- P.OUTLIER x P.OUTLIER times the last one: a million gold for a 2-gold item stays a joke however long it is up.
local REFUSED_MAX, CONFIRM = 60, 600
local function Refused(key, price, units, at, base)
	local store = Store()
	if type(store.refused) ~= "table" then store.refused = {} end
	local list, first = store.refused, at
	for i = #list, 1, -1 do
		local was = list[i]
		if was.key == key then
			if was.first and was.seen and price < was.seen * 2 and price > was.seen / 2 then first = was.first end
			table.remove(list, i)
		end
	end
	local last = base and tonumber(base:match("^%-?%d+:(%d+)"))
	if first and at and at - first >= CONFIRM and last and price <= last * P.OUTLIER * P.OUTLIER then return true end
	list[#list + 1] = { key = key, seen = price, units = units, at = at, first = first, kept = last }
	while #list > REFUSED_MAX do table.remove(list, 1) end
	return false
end
-- The packed string with this price in it; base itself when the price was refused. An item sold one by one with
-- P.CROWD auctions or more up is recorded whatever it cost before.
local function Recorded(key, base, today, price, units, at, lowest, keep)
	local full = P.RecordFast(base, today, price, units, at, lowest, keep)
	if full ~= base then return full end
	local id = tonumber(key:match("^(%d+)"))
	local market = id and (units or 0) >= P.CROWD and ns.AuctionScan.IsStackable(id) == false
	if market or Refused(key, price, units, at, base) then return P.RecordFast(base, today, price, units, at, lowest, keep, true) end
	return base
end

function A.Record(key, today, price, units, at, lowest)
	local house = A.House()
	local keep = P.KeepDays(key, A.Limits())
	if Store().version ~= 2 then
		house[key] = Recorded(key, house[key], today, price, units, at, lowest, keep)
		return
	end
	local H = ns.AuctionHistory
	local history = H and H.House()
	local base = history and history[key] or P.HeadOf(house[key])
	local full = Recorded(key, base, today, price, units, at, lowest, keep)
	if full == base then return end
	local old = P.UnpackLatest(house[key])
	local entry = P.Unpack(full)
	local normal
	if history then
		history[key] = keep > 0 and full or nil
		-- A key the history lacks starts from one day: the normal stays the last known one until it has three days.
		normal = keep > 0 and (P.Normal(entry) or (old and old.normal)) or nil
	else
		normal = old and old.normal
	end
	house[key] = P.PackLatest(entry, normal)
end

-- True when the house prices this item ID by version ("id+bonus", "id:suffix"): a tooltip without a link then has
-- no single price to show.
local versionedHouse -- the house table versioned was built from (the house changes at a neutral AH, 0.99.114)
local function Versioned(id)
	local house = A.House()
	if not versioned or versionedHouse ~= house then
		versioned, versionedHouse = {}, house
		for key in pairs(house) do
			local base = key:match("^(%d+)[+:]")
			if base then versioned[base] = true end
		end
	end
	return versioned[id] or false
end
-- itemID -> its keys in this house, built once a frame at most (sweep 2026-11-15: Sell priced each gear item of a
-- category by walking every key of the house, all in one frame). Gone after a scan (onDone), with another house table
-- and in the next frame (a prune or a test may change the keys).
local keysOf, keysHouse, keysAt
local function KeysOf(id)
	local house = A.House()
	if not keysOf or keysHouse ~= house or keysAt ~= GetTime() then
		keysOf, keysHouse, keysAt = {}, house, GetTime()
		for key in pairs(house) do
			if type(key) == "string" then
				local base = key:match("^(%d+)")
				if base then
					local list = keysOf[base]
					if not list then list = {} keysOf[base] = list end
					list[#list + 1] = key
				end
			end
		end
	end
	return keysOf[id]
end
function A.ForgetVersions() versioned, keysOf = nil, nil end

-- The key of an item's cheapest version in the newest scan that saw any of them (Sell.lua prices gear by it): the
-- bare item ID or a version key ("4568+12727"); nil when no scan has seen the item.
function A.CheapestVersion(itemID)
	local id = tostring(itemID)
	local plus, colon = id .. "+", id .. ":"
	local bestKey, best
	for _, key in ipairs(KeysOf(id) or {}) do
		if key == id or key:sub(1, #plus) == plus or key:sub(1, #colon) == colon then
			local entry = A.Latest(key)
			local day, price = entry and entry.day or 0, entry and entry.price
			if price and (not best or day > best.day or (day == best.day and price < best.price)) then
				bestKey, best = key, { day = day, price = price }
			end
		end
	end
	return bestKey
end
ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = A.ForgetVersions

-- The module's features have their own switches since 0.88.9 (plan 2026-10-12 Task 17): the Prices and Deals tabs
-- (PricesTab.lua, Deals.lua), the sell strip on Blizzard's Sell page (Sell.lua) and the price line in item tooltips.
-- Each of them reads the scans, so the Scan button, a scan and the history file's load go with any of them: the price
-- line alone keeps its prices fresh too.
function A.AnyOn(settings)
	settings = settings or A.db
	return type(settings) == "table" and (settings.pricesTab or settings.dealsTab or settings.sellTab or settings.priceLine) and true or false
end

-- Each tab file's own apply (it builds its tab the first time it is on at the Auction House and shows or hides it),
-- run at every settings change: a tab follows its switch without a /reload.
A.tabApply = {}
local function ApplyTabs()
	for _, apply in ipairs(A.tabApply) do Guard(apply)() end
end

local function Refresh(settings)
	A.db = settings
	-- A changed history length applies at once (a no-op once today's prune ran with these limits). Only while an AH
	-- feature is on (plan 2026-10-12 Task 28): off, nothing is scanned, so nothing grows; the next turn-on prunes.
	if A.AnyOn(settings) then Guard(Prune)(settings) end
	if A.TooltipCache then A.TooltipCache:Clear() end -- Compare with normal, Date
	if ns.Disenchant then ns.Disenchant.Clear() end
	if A.RefreshTooltip then A.RefreshTooltip() end
	if A.WaitForAH then A.WaitForAH() end -- the Scan button (built here once the AH is loaded) before its refresh
	if A.RefreshButton then A.RefreshButton() end
	ApplyTabs()
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Auction House",
	defaults = {
		-- Our tabs (0.88.9: the module's own switch until then): Prices, Deals, and the sell strip on Blizzard's Sell page.
		pricesTab = true, dealsTab = true, sellTab = true,
		-- On Blizzard's Auctions tab, the summary box and the Check undercuts button (Auctions.lua,
		-- docs/mockups/ah-auctions-summary.html, 2026-11-09); off in a fresh install's setup like every AH feature
		auctionsTab = true,
		priceLine = true, normalLine = true, dateStyle = "date",
		disenchantLine = true, -- 0.99.607: what an item disenchants into, in its tooltip (Disenchant.lua)
		boughtLog = true, -- 0.99.465: what you buy is kept (Bought.lua); never in a tooltip since 0.99.480
		traderTab = false, -- 0.99.469: the Trader tab (Trader.lua): off for everyone until turned on (the user's call)
		traderTheme = "bronze", -- 0.99.487: the Trader window's colours (TraderSkin.lua: bronze, slate, graphite)
		-- Selling (parts 2-3): undercut "copper" (1c under the lowest), "percent" (1% under) or "match"; duration
		-- index 1/2/3 = 2/8/24 hours (vanilla); a slot is "low" under lowPercent of the normal price.
		undercut = "copper", duration = 3, lowPercent = 80, postKey = "SPACE",
		keepList = {}, -- the old Keep list (until 0.49): moved to Auto when the sell window opens (Sell.lua States)
		sellStates = {}, -- itemID -> "always" | "keep" (nil: Auto), chosen by right-clicking a row in the sell window
		sellCounts = {}, -- itemID -> how many of it one Create posts (nil: all), from the same menu (0.99.466)
		-- Deals (v2): skip purchases that earn less than dealsMinProfit copper; the page's sort ("buy" = profit per
		-- press, "each", "total"); the key that presses Buy next while the page is open.
		dealsMinProfit = 0, dealsSort = "buy", dealsKey = "SPACE",
		-- Price history (spec 2026-10-11 section 9 "Saved file"): days of scans a plain item keeps, days a random-suffix
		-- version keeps (0 = its latest scan only), days unseen after which a version is dropped (Prices.lua P.LIMITS).
		-- The account's, not a profile's: records (below).
		historyDays = 14, versionDays = 0, versionUnseen = 3,
	},
	-- 0.88.8: the setup's Off is every feature off (the price line was on there, kept dark by the module's switch)
	neutral = { pricesTab = false, dealsTab = false, sellTab = false, priceLine = false, disenchantLine = false, auctionsTab = false, boughtLog = false },
	OnEnable = function(settings)
		Refresh(settings)
	end,
	Refresh = Refresh,
})

-- 0.88.9 (plan 2026-10-12 Task 17): the module's switch retires. Each tab takes it over; the price line no longer needs
-- it, so a price line that showed nothing while it was off goes off. Off's price line went from on to off with it (the
-- switch kept it dark there): a difference that has the switch on and leaves the line out still means on.
ns.Migrations.Split({ id = "auctionTabsSplit", ver = "0.88.9", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	new = { pricesTab = { on = true, off = false }, dealsTab = { on = true, off = false }, sellTab = { on = true, off = false } },
	gated = { priceLine = false },
	oldDefaults = { spookie = { priceLine = true }, neutral = { priceLine = true }, qol = { priceLine = true } } })

-- 0.88.8: a fresh install's (the setup's Off) switch went from on to off. A difference from it written before (a profile
-- string, a package, the preset's Quality of life) that leaves the switch out still means on: the keys that took it over
-- in 0.88.9 (the history runs after the splits, so the retired "enabled" would come back as a key this version does not
-- know), and the price line it let through.
for _, key in ipairs({ "pricesTab", "dealsTab", "sellTab", "priceLine" }) do
	ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, key, true)
end
-- The switch itself too (Task 37): a difference that leaves it out goes through the split with the value it meant
-- when it was written (Migrations MasterAt); the history never brings the retired key back.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)

-- The history limits are the account's, as both price files are (final review 2026-10-11): an alt on another profile,
-- or a switch to one, must not prune the account's history to that profile's shorter limits. Records (Core.lua
-- ns.RECORDS) stay in the live settings on a profile switch and never go into a profile, an export or a backup; the
-- first run after this change keeps the values the live profile had. A Reset of the page and the setup leave them as
-- they are (neither deletes saved history by surprise); a row's right-click still puts its default back.
ns.RECORDS.historyDays, ns.RECORDS.versionDays, ns.RECORDS.versionUnseen = true, true, true

local function PriceOn(settings) return settings.priceLine end

--------------------------------------------------------------------------------
-- Test mode (Auction House; menu v3, plan 2026-10-19 Task 12). The Auction House is Blizzard's window: opened by the
-- player, never from addon code (rulebook). Its stand-ins are in the page's strip, drawn by the Prices and Deals tabs'
-- own row builders (PricesTab.lua and Deals.lua Init) with stand-in numbers: Linen Cloth's Prices row, and two Deals
-- rows (what the auctions cost, what a vendor pays, the profit). The Deals rows are the list's width scaled to the strip,
-- their Buy button not drawn: nothing is bought, searched or written.
--------------------------------------------------------------------------------

local DEALS_WIDTH, DEALS_SCALE, DEALS_ROW = 761, 0.86, 20 -- Deals.lua's rows (x 8-769 of the AH, 20 high; 0.99.111)
local STAND_IN_PRICE = { key = "2589", itemID = 2589, count = 120, today = 26, index = 1 } -- Linen Cloth, 26c each
local STAND_IN_DEALS = {
	{ itemID = 4306, commodity = true, vendor = 150, count = 20, buyout = 2000, profit = 1000, tiers = { { 100, 20 } }, index = 1 }, -- Silk Cloth
	{ itemID = 4338, commodity = true, vendor = 250, count = 12, buyout = 2400, profit = 600, tiers = { { 200, 12 } }, index = 2 }, -- Mageweave Cloth
}
local ahHolders = setmetatable({}, { __mode = "k" }) -- every frame the strip's scene was built on
local ahTesting = false

local function BuildStandIns(frame)
	ahHolders[frame] = true
	local Style = ns.Style
	frame.pricesHead = Style.Text(frame, 11, "muted")
	frame.pricesHead:SetPoint("TOPLEFT", 16, -6)
	frame.pricesHead:SetText("Prices tab")
	frame.priceRow = CreateFrame("Button", nil, frame)
	frame.priceRow:SetSize(280, 22)
	frame.priceRow:SetPoint("TOPLEFT", 16, -22)
	frame.dealsHead = Style.Text(frame, 11, "muted")
	frame.dealsHead:SetPoint("TOPLEFT", 16, -52)
	frame.dealsHead:SetText("Deals tab")
	local box = CreateFrame("Frame", nil, frame)
	box:SetScale(DEALS_SCALE)
	box:SetSize(DEALS_WIDTH, DEALS_ROW * 2)
	box:SetPoint("TOPLEFT", 16 / DEALS_SCALE, -68 / DEALS_SCALE)
	frame.dealRows = {}
	for i = 1, #STAND_IN_DEALS do
		local row = CreateFrame("Button", nil, box)
		row:SetSize(DEALS_WIDTH, DEALS_ROW)
		row:SetPoint("TOPLEFT", 0, -(i - 1) * DEALS_ROW)
		frame.dealRows[i] = row
	end
end

local function DrawStandIns(frame)
	if not frame.priceRow then return end
	local row = STAND_IN_PRICE
	row.name = C_Item.GetItemInfo(row.itemID) or "Linen Cloth"
	row.day = P.Day(GetServerTime())
	if ns.AuctionPricesTab and ns.AuctionPricesTab.Init then
		ns.AuctionPricesTab.Init(frame.priceRow, row)
		frame.priceRow:SetScript("OnClick", nil) -- the tab's click opens its chart: there is none here
	end
	if ns.AuctionDeals and ns.AuctionDeals.Init then
		for i, deal in ipairs(STAND_IN_DEALS) do
			local dealRow = frame.dealRows[i]
			ns.AuctionDeals.Init(dealRow, deal)
			dealRow.buy:Hide()
			dealRow.status:Hide()
		end
	end
end

ns.modules[MODULE_ID].test = {
	Start = function() ahTesting = true end,
	Stop = function() ahTesting = false end,
	Shown = function()
		if not ahTesting then return false end
		for frame in pairs(ahHolders) do if frame:IsVisible() then return true end end
		return false
	end,
}
-- Read only, for the harness: the stand-in rows of a visible strip (else of any built one): { price = row, deals = { row, row } }.
A.StandInRows = function()
	local pick
	for frame in pairs(ahHolders) do
		pick = frame
		if frame:IsVisible() then break end
	end
	return pick and { price = pick.priceRow, deals = pick.dealRows } or nil
end

ns.modules[MODULE_ID].page = {
	preview = { testOnly = true, height = 120, default = "rows",
		scenes = { rows = { Build = Guard(BuildStandIns), Update = Guard(DrawStandIns) } } },
	sections = {
		{ title = "Prices", search = "disenchant enchanting dust essence shard crystal ah auction price scan tooltip market value history tab bought paid purchase log remember", rows = {
			{ "pricesTab" },
			{ "priceLine", "normalLine" },
			{ "dateStyle" },
			{ "disenchantLine" },
			{ "boughtLog" },
		}, options = {
			{ key = "pricesTab", label = "Prices tab", type = "check", tip = "A Prices tab on the Auction House: what an item sold for over the days of your scans, as a chart. Press Scan on the Auction House window to scan, once every 15 minutes." },
			{ key = "priceLine", label = "Price in item tooltips", type = "check", tip = "The vendor price, the lowest listing and the market price from your last scan, together at the bottom of item tooltips. Hold Shift for a whole stack. Press Scan on the Auction House window to scan, once every 15 minutes." },
			{ key = "normalLine", label = "Compare with normal", type = "check", enabledIf = PriceOn, tip = "Beside the market price: how far it lies from the normal price (the median of the last 14 days of scans, once three days are known), when 5% or more." },
			{ key = "dateStyle", label = "Date", type = "choice", enabledIf = PriceOn, choices = {
				{ value = "date", label = "30 Sep" }, { value = "age", label = "2 days ago" } } },
			{ key = "disenchantLine", label = "Disenchant in item tooltips", type = "check", tip = "What a weapon or a piece of armor can be disenchanted into: how many of each and the chance, and what a disenchant is worth on average in your last scan. Always there for an enchanter; without Enchanting, hold Shift." },
			{ key = "boughtLog", label = "Remember what you buy and sell", type = "check", tip = "What you buy on the Auction House is kept, and what you sell once its mail is in your mailbox. It is a log for you alone: the Trader window shows it for the item you look at, no tooltip does." },
		} },
		{ title = "Trader", search = "trader trade watch list undercut snipe candle chart flip cards alert buy under theme colour color look", rows = {
			{ "traderTab", "traderTheme" },
		}, options = {
			-- (0.99.487, the user 2026-12-11: three colour themes for the Trader window, picked here; TraderSkin.lua)
			{ key = "traderTheme", label = "Look", type = "choice", dependsOn = "traderTab", choices = {
				{ value = "bronze", label = "Bronze" }, { value = "slate", label = "Slate" }, { value = "graphite", label = "Graphite" } } },
			{ key = "traderTab", label = "Trader tab", type = "check", tip = "A Trader tab on the Auction House for trading a few items: drop them on its list and it checks each again and again while the window is open - the lowest listing, who is under you, a chart of the price. Buy, Post 1 and Cancel undercut from the same place. Price history: data by auctionhouse.tk.gg and Umbral Market (umbralmarket.com/forever), once downloaded with Tools\\SpookieTraderData in the SpookieUI folder." },
		} },
		{ title = "Deals", search = "deals vendor flip buy next profit minimum key space tab", rows = {
			{ "dealsTab" },
			{ "dealsMinProfit", "dealsKey" },
		}, options = {
			{ key = "dealsTab", label = "Deals tab", type = "check", tip = "A Deals tab on the Auction House: auctions from your last scan that a vendor pays more for, bought with one press each. A vendor then has a Sell deals button." },
			{ key = "dealsMinProfit", label = "Minimum profit", type = "choice", dependsOn = "dealsTab", tip = "Deals skips any purchase that earns less than this from a vendor: one auction of gear, or the whole cheap quantity of a stackable.", choices = {
				{ value = 0, label = "Any" }, { value = 10, label = "10c" }, { value = 50, label = "50c" }, { value = 100, label = "1s" }, { value = 500, label = "5s" } } },
			{ key = "dealsKey", label = "Buy key", type = "choice", dependsOn = "dealsTab", tip = "While the Deals page is open, this key presses Buy next. The game needs a key press or click for every purchase. Any key: Key Bindings > AddOns > SpookieUI.", choices = {
				{ value = "SPACE", label = "Space" }, { value = "none", label = "None" } } },
		} },
		{ title = "Selling", search = "sell post undercut duration auction queue space keep category type strip", rows = {
			{ "sellTab" },
			{ "undercut", "duration" },
			{ "lowPercent", "postKey" },
			{ "Kept items" },
		}, options = {
			{ key = "sellTab", label = "Sell by type", type = "check", tip = "On Blizzard's Sell page: your bag items by type, priced from your scans, put up one press at a time." },
			{ key = "undercut", label = "Undercut", type = "choice", dependsOn = "sellTab", tip = "How far under the lowest listing your auctions go up. Your own listing is never undercut. ", choices = {
				{ value = "copper", label = "1c" }, { value = "percent", label = "1%" }, { value = "match", label = "Match" } } },
			{ key = "duration", label = "Duration", type = "choice", dependsOn = "sellTab", choices = {
				{ value = 1, label = "2h" }, { value = 2, label = "8h" }, { value = 3, label = "24h" } } },
			{ key = "lowPercent", label = "Low price warning", type = "slider", min = 50, max = 95, step = 5,
				enabledIf = function(settings) return settings.sellTab or settings.pricesTab or false end,
				tip = "Under this share of the normal price: Low; under half of it: Far under normal; halfway to normal: A bit low. The Prices tab's chart marks the same line." },
			{ key = "postKey", label = "Post key", type = "choice", dependsOn = "sellTab", tip = "While the post queue is open, this key presses its Post button. The game needs a key or click for every auction.", choices = {
				{ value = "SPACE", label = "Space" }, { value = "none", label = "None" } } },
			{ label = "Kept items", type = "button", text = "All to Auto", onClick = function()
				local db = ns.GetDB(MODULE_ID)
				if db then db.keepList, db.sellStates = {}, {} end
				ns.Print("every item in the sell window is on Auto again (price-checked, on when the price is good).")
			end, tip = "Right-click a row in the sell window to choose Auto, Always sell or Keep. This puts every item back on Auto." },
		} },
		-- Blizzard's Auctions tab (Auctions.lua, docs/mockups/ah-auctions-summary.html).
		{ title = "Your auctions", search = "auctions tab total value incoming sold mail undercut check cheapest lowest tied owned", rows = {
			{ "auctionsTab" },
		}, options = {
			{ key = "auctionsTab", label = "Auctions summary", type = "check", tip = "On Blizzard's Auctions tab: what your auctions are worth and the gold from sold ones on its way by mail, in the bottom bar, and a Check undercuts button that looks up the cheapest other seller of each auction. After a check it cancels the undercut ones, one per click." },
		} },
		{ title = "Price history", search = "history days keep saved file size random suffix version of the bear unseen drop", rows = {
			{ "historyDays" },
			{ "versionDays" },
			{ "versionUnseen" },
		}, options = {
			{ key = "historyDays", label = "Items keep", type = "choice", enabledIf = A.AnyOn, tip = "How many days of scans an item keeps. Its normal price and trend come from them; more days make the saved file bigger. Choosing fewer deletes the older saved days now; choosing more again does not bring them back. The three lengths are the same for every character and profile.", choices = {
				{ value = 7, label = "7 days" }, { value = 14, label = "14 days" }, { value = 30, label = "30 days" } } },
			{ key = "versionDays", label = "Random-suffix versions keep", type = "choice", enabledIf = A.AnyOn, tip = "Items such as \"of the Bear\" are priced per version, and most are listed once. Latest scan: each keeps only its last price (no normal price or trend), which keeps the saved file about half the size. Choosing fewer deletes the saved history now; choosing more again does not bring it back.", choices = {
				{ value = 0, label = "Latest scan" }, { value = 7, label = "7 days" }, { value = 14, label = "14 days" } } },
			{ key = "versionUnseen", label = "Drop a version unseen for", type = "choice", enabledIf = A.AnyOn, tip = "A random-suffix version that no scan has seen for this long is forgotten.", choices = {
				{ value = 3, label = "3 days" }, { value = 7, label = "7 days" }, { value = 14, label = "14 days" } } },
		} },
	},
}

--------------------------------------------------------------------------------
-- Tooltip line: at the very bottom, under Item ID (the Tooltips module registers its post-call first; this file
-- loads later in the toc, so its post-call runs after it).
--------------------------------------------------------------------------------

local MUTED = { 0.52, 0.54, 0.57 }
local TEXT = { 0.86, 0.87, 0.88 }

local Money = ns.Money

-- A price from today: how long ago the scan that saw the item ran (entry.at, the scan's time in the price entry).
-- The user, 2026-10-01: "01 Oct" says today, not how long ago. The house's last scan is not it: an item missing from
-- that scan keeps the price of an earlier one. An entry from before scans had a time says "today".
local function Ago(entry)
	if not entry.at then return "today" end
	local minutes = math.max(0, math.floor((GetServerTime() - entry.at) / 60))
	if minutes < 1 then return "just now" end
	if minutes < 60 then return minutes .. " min ago" end
	return math.floor(minutes / 60) .. " h ago"
end

local function When(entry, today)
	local day = entry.day
	if day >= today then return Ago(entry) end
	if A.db.dateStyle == "age" then
		local ago = today - day
		return ago == 1 and "yesterday" or (ago .. " days ago")
	end
	return date("%d %b", P.Midday(day)) or "?"
end

local SAME_SHARE = 0.15 -- the lowest within 15 % of the market: one price line
-- A single item's price as an auction of it would go up: to the copper (A.SingleCopper), else rounded down to whole
-- silver as Sell.lua's Price does then. Commodities always keep their copper.
local function ShownPrice(key, price)
	if A.SingleCopper() then return price end
	local id = tonumber(key:match("^(%d+)"))
	if not (id and ns.AuctionScan.IsStackable(id) == false) then return price end
	return math.max(100, math.floor(price / 100) * 100)
end
-- An item sold one per auction (gear, a card): its lowest listing is its price.
local function Single(key)
	local id = tonumber(key:match("^(%d+)"))
	return id ~= nil and ns.AuctionScan.IsStackable(id) == false
end

-- The tooltip's word for the house its prices are from (0.99.116, the user 2026-11-15: a neutral house's prices differ
-- a lot from the faction's): "Auction" for the faction's, "Neutral auction" while the open Auction House is a neutral one.
function A.HouseLabel()
	return A.HouseKey():find("%-Neutral$") and "Neutral auction" or "Auction"
end

-- stack: Shift held, the count to price (a stack the game names, else a full stack): "Auction x20", like "Vendor x20".
function A.TooltipLines(key, stack, today)
	local entry = A.Latest(key)
	if not entry then return {} end
	local AH = A.HouseLabel()
	-- The last scan's lowest listing, then its market price (P.ScanPrice: what a buying-size lot costs each) against
	-- the normal price only when they differ by 5% or more ("9s  -20%" orange, "+15%" green). A "Normal" line with the
	-- same number said nothing (the user, 2026-10-03). The lowest alone misleads on a deep item (one cheap unit), the
	-- market alone on a thin one; Light Leather at 52c beside 252 at 40c (2026-10-07) asked for both. A price stored
	-- before 0.77.6 has no lowest: the market line alone, with the date.
	local right = Money(ShownPrice(key, entry.price))
	local normal = A.db.normalLine and entry.normal
	if normal and normal > 0 then
		local diff = math.floor((entry.price / normal - 1) * 100 + 0.5) -- the scan's own price, not the whole-silver one
		if diff <= -5 then
			right = "|cffff8040-" .. -diff .. "%|r  " .. right -- before the money: the coins line up with the lines above and below (2026-11-24)
		elseif diff >= 5 then
			right = "|cff40ff40+" .. diff .. "%|r  " .. right
		end
	end
	local when = When(entry, today)
	local lines
	-- 0.99.0 (the user: "..."): the lowest gets its own line only when it is more than
	-- SAME_SHARE under the market; closer, one line "AH (when)" with the market price says it all.
	local lowest = entry.lowest and ShownPrice(key, entry.lowest)
	local market = ShownPrice(key, entry.price)
	if lowest and Single(key) then
		-- 0.99.467 (report 20261210-021952, a Darkmoon card: "..."): an item sold one
		-- per auction has one price that matters, its cheapest auction.
		lines = { { ("%s (%s)"):format(AH, when), Money(lowest) } }
	elseif lowest and market > 0 and lowest < market * (1 - SAME_SHARE) then
		lines = { { ("%s lowest (%s)"):format(AH, when), Money(lowest) }, { AH .. " market", right } }
	elseif lowest then
		lines = { { ("%s (%s)"):format(AH, when), right } }
	else
		lines = { { ("%s market (%s)"):format(AH, when), right } }
	end
	-- The stack's line is muted (OnItem): a sum of the market price, not a price of its own. Shift: the stack the
	-- tooltip is about, or a full stack of the item when the game names no count (0.99.116).
	if stack and stack > 1 then
		lines[#lines + 1] = { ("%s x%d"):format(AH, stack), Money(entry.price * stack), muted = true }
	end
	return lines
end

-- The price key for a tooltip: the link's version; with no link the bare item ID, unless the house prices that item
-- by version (which one would this be?).
function A.TooltipKey(link, data)
	local key = P.KeyFromLink(link)
	if not key and data and type(data.id) == "number" and not (issecretvalue and issecretvalue(data.id)) then
		local id = tostring(data.id)
		if not Versioned(id) then key = id end
	end
	return key
end

-- Shift held: the count to price (0.99.116, the user 2026-11-15: "...").
-- The stack the game names for the slot under the pointer - a bag or bank slot (the shared snapshot, UI/Bags.lua), or
-- any item button Blizzard counted (SetItemButtonCount keeps button.count: mail, the loot window, the merchant's
-- buyback, the AH's own item displays) -, else a full stack of the item (C_Item.GetItemMaxStackSizeByID; full = true).
-- nil without Shift, for an item that does not stack, or when nothing can be read plainly.
local function Count(value)
	value = ns.Plain(value, "number")
	if value and value == value and value >= 1 then return math.floor(value) end
	return nil
end
local function StackCount(tooltip, id)
	if not IsShiftKeyDown() then return nil end
	local owner = tooltip:GetOwner()
	local count
	if type(owner) == "table" and not (owner.IsForbidden and owner:IsForbidden()) then
		if owner.GetBagID and owner.GetID then
			local info = ns.Bags.Info(owner:GetBagID(), owner:GetID()) -- the shared snapshot (UI/Bags.lua); a bank slot live
			count = info and Count(info.stackCount)
		end
		count = count or Count(rawget(owner, "count"))
		local item = rawget(owner, "Item") -- the loot window's element (LootFrame.lua: its Item is the counted button)
		if not count and type(item) == "table" then count = Count(rawget(item, "count")) end
		-- one of your auctions on the AH's Auctions tab (the user 2026-12-06, report 063021: "..."): the row's OwnedAuctionInfo has the auction's
		-- quantity (AuctionHouseUtil.SetAuctionHouseTooltip owns the tooltip by the row; an owned auction has a status)
		local row = rawget(owner, "rowData")
		if not count and type(row) == "table" and row.auctionID ~= nil and row.status ~= nil then count = Count(row.quantity) end
	end
	if count and count > 1 then return count, false end
	local max = id and C_Item and C_Item.GetItemMaxStackSizeByID and Count(ns.Call(C_Item.GetItemMaxStackSizeByID, id))
	if max and max > 1 then return max, true end
	return nil
end

-- The finished lines per price key (audit 2026-10-08 H4: Blizzard refreshes a hovered item's tooltip 5 times a second,
-- and each refresh unpacked the price entry and built about 25 tables and 40 strings). A record holds while the key's
-- packed entry is the same string (a scan or a sale writes a new one), the minute is the same ("12 min ago") and the
-- item's kind is known the same way (gear shows whole silver); the settings clear it (Refresh). Shift (a stack's sum)
-- is built each time.
local tipCache = ns.TooltipLines.New()
A.TooltipCache = tipCache
local STACKABLE_CODE = { [true] = 1, [false] = 2 }

-- GameTooltip, and ItemRefTooltip (0.99.116): an item link clicked in chat - a loot line, a roll's winner, a trade
-- message - opens Blizzard's ItemRefTooltip (ItemRef.lua SetItemRef -> ItemRefTooltip:ItemRefSetHyperlink), which got no
-- price line. Every other item tooltip of the loot window, the roll frames, the "you won" toast and the professions
-- window is GameTooltip (LootFrame.lua SetLootItem, GroupLootFrame.lua SetLootRollItem, AlertFrameSystems.lua
-- SetHyperlink, Blizzard_Professions.lua SetItemByID / SetRecipeResultItem) and already had it when the house has a
-- price for that item (a random-suffix version is priced alone: a version no scan listed shows none).
local function PriceTooltip(tooltip)
	return tooltip == GameTooltip or (tooltip ~= nil and tooltip == rawget(_G, "ItemRefTooltip"))
end

-- The tooltip our price lines go on: the price line is on and the owner writes no price block of its own (the Sell
-- popup's slots mark themselves: the "Auction House" and "Normal" lines would show the same numbers twice,
-- docs/mockups/ah-v3-popup-tip.png).
local function OwnsPrices(tooltip)
	if not PriceTooltip(tooltip) or tooltip:IsForbidden() or not (A.db and A.db.priceLine) then return false end
	local owner = tooltip:GetOwner()
	return not (type(owner) == "table" and rawget(owner, "spookieNoPriceLines"))
end

-- One price block (the user 2026-11-23, report "...": Blizzard's "Sell Price" sat in the middle of the
-- tooltip, our AH lines at the bottom). With the price line on, the game's sell price line is taken out - a line
-- pre-call that returns true consumes the line and its money (TooltipDataHandler.lua ProcessLinePreCalls,
-- TooltipDataRules.SellPrice) - and its price shows as "Vendor" on top of our block: for one, like the AH lines;
-- Shift: the stack. A tooltip with no sell price line (an item vendors don't buy) gets no Vendor line.
local vendorSeen = setmetatable({}, { __mode = "k" })
local function OnSellPrice(tooltip, lineData)
	if type(tooltip) ~= "table" or rawget(tooltip, "isShopping") or not OwnsPrices(tooltip) then return false end
	local price = type(lineData) == "table" and ns.Plain(lineData.price, "number")
	if not price or price <= 0 then return false end
	vendorSeen[tooltip] = { price, ns.Plain(lineData.maxPrice, "number") }
	return true
end
A.OnSellPrice = OnSellPrice -- for docs/harness/ahfix1116.lua

local function VendorLine(tooltip, id, stack)
	local seen = vendorSeen[tooltip]
	vendorSeen[tooltip] = nil
	if not seen then return end
	local unit = id and C_Item and C_Item.GetItemInfo and ns.Plain(select(11, ns.Call(C_Item.GetItemInfo, id)), "number")
	local label, right = "Vendor", nil
	if unit and unit > 0 then
		if stack and stack > 1 then label, unit = ("Vendor x%d"):format(stack), unit * stack end
		right = Money(unit)
	else
		-- the item's info not cached yet: the game's own number (the hovered stack's), a range as the game writes it
		right = Money(seen[1])
		if seen[2] and seen[2] > seen[1] then right = right .. " - " .. Money(seen[2]) end
	end
	tooltip:AddDoubleLine(label, right, MUTED[1], MUTED[2], MUTED[3], TEXT[1], TEXT[2], TEXT[3])
end

local function Prices(tooltip, data)
	if not OwnsPrices(tooltip) then
		vendorSeen[tooltip] = nil
		return
	end
	local dataID = data and ns.Plain(data.id, "number")
	local _, link = tooltip:GetItem()
	local key = A.TooltipKey(link, data)
	local packed = key and A.House()[key]
	if key and not packed then
		-- The link names a version no scan priced (bonus or suffix fields: a roll frame's link, report 20261121-231705
		-- "..."); an item the house does not price by version takes its plain price, the rule A.TooltipKey
		-- keeps without a link. A versioned item keeps none (which version would it be?).
		local bare = dataID and tostring(dataID)
		if bare and bare ~= key and not Versioned(bare) then key, packed = bare, A.House()[bare] end
	end
	local id = (packed and tonumber(key:match("^(%d+)"))) or dataID
	local stack = StackCount(tooltip, id)
	VendorLine(tooltip, id, stack)
	if not packed then return end
	local now = GetServerTime()
	-- the house in the stamp too: its word ("Neutral AH") is in the lines
	local stamp = (math.floor(now / 60) * 4 + (STACKABLE_CODE[id and ns.AuctionScan.IsStackable(id)] or 0)) * 2 + (A.HouseLabel() == "Auction" and 0 or 1)
	local record = not stack and tipCache:Get(key, packed, stamp)
	if not record then
		record = stack and ns.TooltipLines.New():Start(nil) or tipCache:Start(key, packed, stamp)
		for _, line in ipairs(A.TooltipLines(key, stack, P.Day(now))) do
			local color = line.muted and MUTED or TEXT
			record:AddDoubleLine(line[1], line[2], MUTED[1], MUTED[2], MUTED[3], color[1], color[2], color[3])
		end
	end
	ns.TooltipLines.Show(tooltip, record)
end

-- One post-call for both blocks, so what an item disenchants into always stands under its prices.
local function OnItem(tooltip, data)
	Prices(tooltip, data)
	if not (A.db and A.db.disenchantLine) or not PriceTooltip(tooltip) or tooltip:IsForbidden() then return end
	local owner = tooltip:GetOwner()
	if type(owner) == "table" and rawget(owner, "spookieNoPriceLines") then return end
	local _, link = tooltip:GetItem()
	ns.Disenchant.Show(tooltip, type(data) == "table" and ns.Plain(data.id, "number") or nil, ns.Plain(link, "string"))
end

A.OnItemTooltip = OnItem -- the post-call itself, for docs/harness/ah1115.lua

local hooked
-- A tile reads "Fully off after /reload" only once it was on itself: one hook serves both.
local noted = {}
local function NoteHook(id, key)
	if noted[id] or not (hooked and A.db[key]) then return end
	noted[id] = true
	ns.Features.Hooked({ id }, function() return A.db and (A.db.priceLine or A.db.disenchantLine) and true or false end)
end

local function InstallTooltip()
	if hooked or not (A.db and (A.db.priceLine or A.db.disenchantLine)) then return end
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then return end
	hooked = true
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, Guard(OnItem))
	if TooltipDataProcessor.AddLinePreCall and Enum.TooltipDataLineType and Enum.TooltipDataLineType.SellPrice then
		TooltipDataProcessor.AddLinePreCall(Enum.TooltipDataLineType.SellPrice, Guard(OnSellPrice))
	end
end

function A.RefreshTooltip()
	InstallTooltip()
	NoteHook("ahPriceLines", "priceLine")
	NoteHook("ahDisenchant", "disenchantLine")
end

--------------------------------------------------------------------------------
-- Scan button on Blizzard's AH window (Blizzard_AuctionHouseUI loads on demand). Placement is part 1's; part 2's
-- designer mockup may move it.
--------------------------------------------------------------------------------

local button
local Motion = ns.Motion
local DONE_SHOWN = 2 -- seconds the button says how many prices a finished scan brought

local function FreshResult()
	local result = ns.AuctionScan.lastResult
	return result and GetTime() - result.at < DONE_SHOWN and result or nil
end

-- Short enough to fit the button at any count: the exact rows are in its tooltip.
local function ButtonText()
	local S = ns.AuctionScan
	-- A slow server keeps the number (2026-11-07 the user: "..." with no number read as broken); the tooltip
	-- says the server is slow.
	-- "Saving prices" in the tooltip: the button's 96 cut "Scanning 34%" at size 11 (BuildButton).
	if S.state == "saving" then return ("Saving %d%%"):format(math.floor(S.SaveShare() * 100)) end
	if S.state == "suspended" then return ("Paused %d%%"):format(math.floor(S.Progress() * 100)) end
	-- Past the time the server took last time: the seconds waited, which always move (0.99.114).
	local waited, expected
	if S.Waited then waited, expected = S.Waited() end
	if waited and expected and waited > expected then return ("Waiting %ds"):format(math.floor(waited)) end
	if S.state ~= "idle" then return ("Scan %d%%"):format(math.floor(S.Progress() * 100)) end
	local done = FreshResult()
	if done then return ("%d prices"):format(done.keys) end
	local wait = S.Cooldown()
	if wait > 0 then return ("Wait %d:%02d"):format(math.floor(wait / 60), wait % 60) end
	return "Scan"
end

A.ScanText = ButtonText -- the Deals page's own Scan button says the same
A.ScanButtonShown = function() return button ~= nil and button:IsShown() end -- docs/harness/splitah.lua
A.ScanAge = function() return button and button.age, button and button.last end -- docs/harness/ah1115.lua

-- How long ago a scan was (server time): minutes under an hour, hours within 72 hours, days after that (the user,
-- 2026-11-06).
function A.AgoText(at)
	local ago = math.max(0, GetServerTime() - at)
	if ago < 60 then return "just now" end
	if ago < 3600 then return ("%d min ago"):format(math.floor(ago / 60)) end
	if ago < 72 * 3600 then return ("%d h ago"):format(math.floor(ago / 3600)) end
	local days = math.floor(ago / 86400)
	return ("%d day%s ago"):format(days, days == 1 and "" or "s")
end

-- The short form beside the button, after a small clock (0.99.116, the user 2026-11-15: "32m a..." was cut "all the
-- time" - 44 units between the button and the star held "32m ago" in the game only cut): "now", "32m", "5h", "3d", at
-- most three characters; "-" before the first scan. The long form, "Last scan: 32 min ago", and the house are in the
-- tooltip of the button and of the time itself. (0.99.49-0.99.115: "12m ago", before that two lines "Last scan|...".)
function A.ShortAgo(at)
	local ago = math.max(0, GetServerTime() - at)
	if ago < 60 then return "now" end
	if ago < 3600 then return ("%dm"):format(math.floor(ago / 60)) end
	if ago < 72 * 3600 then return ("%dh"):format(math.floor(ago / 3600)) end
	return ("%dd"):format(math.min(99, math.floor(ago / 86400)))
end

local AGE_ICON, AGE_GAP = 12, 2 -- the clock before the last scan's time (BuildButton)

-- From the last finished scan in this house (the deals' time: saved the moment every row is read, Scan.lua SaveDeals).
local function LastScanAt()
	local _, at = ns.AuctionScan.Deals()
	return type(at) == "number" and at or nil
end
local function LastScanText()
	local at = LastScanAt()
	return at and A.ShortAgo(at) or "-"
end

function A.RefreshButton()
	if not button then return end
	button:SetShown(A.AnyOn())
	local text = ButtonText()
	button:SetText(text)
	-- As wide as its text (MIN_W at least), so the last scan's time beside it has room; that time shows only while the
	-- button says Scan (scanning, saving or waiting, the button itself says what goes on).
	local label = button:GetFontString()
	local width = label and label.GetUnboundedStringWidth and label:GetUnboundedStringWidth()
	if type(width) == "number" then button:SetWidth(math.max(button.minW, math.ceil(width) + 16)) end
	if button.age then
		button.last:SetText(LastScanText())
		local w = button.last:GetUnboundedStringWidth()
		button.age:SetWidth(AGE_ICON + AGE_GAP + (type(w) == "number" and math.ceil(w) or 18))
		button.age:SetShown(text == "Scan")
	end
	local S = ns.AuctionScan
	button:SetEnabled(S.state == "idle" and S.Cooldown() == 0)
	-- The line is the scan's progress (S.Progress), redrawn every frame while it runs. When it is done the line glides
	-- to full (280 ms), the button glows once in gold (120 ms in, 320 ms out), and the line fades out (200 ms).
	local inner = button:GetWidth() - 8
	local done = S.state == "idle" and FreshResult()
	if S.state ~= "idle" then
		Motion.Stop(button, "bar")
		button.barShare, button.barTarget = S.Progress(), nil
		button.bar:SetAlpha(1)
		button.bar:Show()
		button.bar:SetWidth(math.max(1, inner * button.barShare))
		return
	end
	local target = done and 1 or 0
	if target ~= button.barTarget then
		local from = button.barShare or 0
		button.barTarget = target
		if target == 0 then
			Motion.Run(button, "bar", 0.2, 0, function(p) button.bar:SetAlpha(1 - p) end, function()
				button.barShare = 0
				button.bar:Hide()
			end)
		else
			button.bar:SetAlpha(1)
			button.bar:Show()
			Motion.Run(button, "bar", 0.28, 0, function(p)
				button.barShare = from + (target - from) * p
				button.bar:SetWidth(math.max(1, inner * button.barShare))
			end)
		end
	end
	if done and button.glowFor ~= done then
		button.glowFor = done
		Motion.Run(button, "glow", 0.12, 0, function(p) button.glow:SetAlpha(p) end, function()
			Motion.Run(button, "glow", 0.32, 0, function(p) button.glow:SetAlpha(1 - p) end)
		end)
	end
end

-- The progress line sits on the button's bottom edge: at 3 up it ran through the bottom of "Scanning..." at the full
-- font size (2026-09-30 screenshot); the label is centred at size 11 (ScanFont) and clears it.
local LINE_Y = 2
local function StartScan()
	local ok, reason = ns.AuctionScan.Start()
	if not ok then ns.Print("no scan: " .. reason .. ".") end
	A.RefreshButton()
end
A.StartScan = StartScan

-- /spookie scan reset: our own 15-minute timer only. The server keeps its own; if it still says no, the scan's
-- 60-second timeout says so in chat.
function A.ResetTimer()
	if ns.AuctionScan.state ~= "idle" then ns.Print("a scan is running; the timer is left as it is.") return end
	Store().lastReplicate = 0
	ns.Print("scan timer reset. The server has its own 15 minutes and may still refuse an early scan.")
	A.RefreshButton()
end

local function ButtonTooltip(self)
	local S = ns.AuctionScan
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:AddLine("Scan the Auction House")
	GameTooltip:AddLine("Reads every auction at once and keeps today's prices for item tooltips. One scan every 15 minutes.", 1, 1, 1, true)
	local at = LastScanAt()
	-- While a scan runs, the old time is the last *finished* scan (2026-11-07 the user read "29 h ago" mid-scan as the
	-- scan not counting); it becomes "just now" the moment every row is read.
	local last = at and A.AgoText(at) or "none yet"
	if S.state == "idle" then
		GameTooltip:AddLine("Last scan: " .. last, 0.86, 0.87, 0.88)
	else
		GameTooltip:AddLine("Scanning now (last finished scan: " .. last .. ")", 0.86, 0.87, 0.88)
	end
	-- 0.99.116: whose prices these are (a neutral house's are kept apart from the faction's since 0.99.114)
	GameTooltip:AddLine(A.HouseKey():find("%-Neutral$") and "Neutral house: its prices are kept apart" or "Your faction's house", 0.52, 0.54, 0.57)
	if S.state == "reading" then
		GameTooltip:AddLine(("%d / %d auctions read"):format(S.progress.read, S.progress.total), 0.86, 0.87, 0.88)
	elseif S.state == "suspended" then
		GameTooltip:AddLine(("%d / %d auctions read"):format(S.progress.read, S.progress.total), 0.86, 0.87, 0.88)
		GameTooltip:AddLine("The Auction House closed during the scan. It goes on when you open the Auction House again, if the list is still there.", 0.86, 0.87, 0.88, true)
	elseif S.state == "saving" then
		GameTooltip:AddLine(("Saving prices: %d / %d items"):format(S.progress.saved or 0, S.progress.keys or 0), 0.86, 0.87, 0.88)
	elseif S.state == "waiting" then
		if S.Slow() then
			GameTooltip:AddLine("The server is slower than last time. A big Auction House can take a minute; if it stays silent, the scan asks once more by itself.", 0.86, 0.87, 0.88, true)
		else
			local expected = Store().waitSeconds or 11
			GameTooltip:AddLine(("The server is preparing the list (about %d seconds)."):format(math.floor(expected + 0.5)), 0.86, 0.87, 0.88)
		end
	end
	GameTooltip:Show()
end

-- Blizzard's own button, in the search row left of the favourites star, past the window's portrait, with the last
-- scan's time beside it (the user, 2026-11-06: between the search box and Filter it read as part of the search, and
-- Search sat far away). The AH window is Blizzard's, so the button looks like its Search button. It hangs on the
-- search bar, so it goes with it (the Buy tab). 0.29.0 sat in the title bar under the window's border (frame levels
-- 500-515); 0.29.1 under the window looked like a fourth tab, and "Reading 60750 / 74116" ran out of its frame.
local SCAN_FONT_SIZE = 11
local function ScanFont(kind, source)
	local font = CreateFont("SpookieUIScanFont" .. kind)
	font:CopyFontObject(source)
	local file, _, flags = source:GetFont()
	if file then font:SetFont(file, SCAN_FONT_SIZE, flags or "") end
	return font
end

local function BuildButton()
	if button or not AuctionHouseFrame then return end
	local bar = AuctionHouseFrame.SearchBar
	if type(bar) ~= "table" then bar = nil end -- a client without Blizzard's search bar: the fallback place below
	button = CreateFrame("Button", nil, bar or AuctionHouseFrame, "UIPanelButtonTemplate")
	-- On the star's line (Blizzard_AuctionHouseFrame.xml: the 40-high search bar at y -29), clear of the window's
	-- portrait: the portrait's ring reaches about 60 in and draws over everything there (PortraitContainer, frame level
	-- 400; 0.99.49 sat under it, 2026-11-06 screenshot). As wide as its text (RefreshButton). The star sits at the
	-- search bar's left, x 170 (618 wide at TOPRIGHT -12 of the 800 window): "Scan" (48) at 66, then 6, the clock 12,
	-- 2 and the time ("32m": about 20) end near 154, clear of it.
	button.minW = 48
	button:SetSize(button.minW, 22)
	button:SetPoint("LEFT", AuctionHouseFrame, "TOPLEFT", 66, -49)
	-- The last scan's time (0.99.116): Blizzard's AH clock (auctionhouse-icon-clock, its own time-left mark in
	-- Blizzard_AuctionHouseUtil.lua) and at most three characters, on the button's middle line (the star's: the search
	-- bar's 40 high row at -29); the frame is as wide as they are (RefreshButton), so it never reaches the star, and
	-- shows the button's tooltip.
	button.age = CreateFrame("Frame", nil, button)
	button.age:SetHeight(16)
	button.age:SetPoint("LEFT", button, "RIGHT", 6, 0)
	button.age:EnableMouse(true)
	button.age:SetScript("OnEnter", Guard(ButtonTooltip))
	button.age:SetScript("OnLeave", function() GameTooltip:Hide() end)
	local clock = button.age:CreateTexture(nil, "ARTWORK")
	clock:SetSize(AGE_ICON, AGE_ICON)
	clock:SetPoint("LEFT", 0, 0)
	if C_Texture and C_Texture.GetAtlasInfo and ns.Call(C_Texture.GetAtlasInfo, "auctionhouse-icon-clock") then
		clock:SetAtlas("auctionhouse-icon-clock")
	else
		clock:Hide()
	end
	button.clock = clock
	button.last = button.age:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	button.last:SetPoint("LEFT", clock, "RIGHT", AGE_GAP, 0)
	button.last:SetJustifyH("LEFT")
	button.last:SetWordWrap(false)
	-- Blizzard's button fonts one point smaller (11): at 12 "Scanning 24%" ran past the edges, the Small ones (10)
	-- read too small (2026-09-30 screenshots). Copies, so Blizzard's own fonts stay as they are. Centred: the smaller
	-- text clears the progress line on the bottom edge. The label keeps inside the button, cut with "..." if ever
	-- too long.
	button:SetNormalFontObject(ScanFont("Normal", GameFontNormal))
	button:SetHighlightFontObject(ScanFont("Highlight", GameFontHighlight))
	button:SetDisabledFontObject(ScanFont("Disable", GameFontDisable))
	local label = button:GetFontString()
	if label then
		label:ClearAllPoints()
		label:SetPoint("LEFT", 5, 0)
		label:SetPoint("RIGHT", -5, 0)
		label:SetWordWrap(false)
	end
	button:SetScript("OnClick", Guard(StartScan))
	button:SetScript("OnEnter", Guard(ButtonTooltip))
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetMotionScriptsWhileDisabled(true) -- the tooltip explains a greyed-out button too
	-- Progress: a thin gold line along the button's bottom edge while the rows are read.
	button.bar = button:CreateTexture(nil, "OVERLAY")
	button.bar:SetColorTexture(1, 0.82, 0, 0.85)
	button.bar:SetHeight(2)
	button.bar:SetPoint("BOTTOMLEFT", 4, LINE_Y)
	button.bar:Hide()
	-- The done glow: gold, added over the button's face.
	button.glow = button:CreateTexture(nil, "OVERLAY", nil, 1)
	button.glow:SetPoint("TOPLEFT", 3, -3)
	button.glow:SetPoint("BOTTOMRIGHT", -3, 3)
	button.glow:SetColorTexture(1, 0.82, 0, 0.3)
	button.glow:SetBlendMode("ADD")
	button.glow:SetAlpha(0)
	ns.AuctionScan.OnChange = A.RefreshButton
	local ticker = 0
	button:SetScript("OnUpdate", Guard(function(_, elapsed)
		-- Every frame while a scan runs (the progress), else twice a second (the countdown, the "N prices" moment).
		ticker = ticker + elapsed
		if ns.AuctionScan.state ~= "idle" or ticker >= 0.5 then ticker = 0 A.RefreshButton() end
	end))
	A.RefreshButton()
end

-- Blizzard's Auction House loads on demand. One waiter for the Scan button and every tab (PricesTab.lua, Deals.lua,
-- Sell.lua), listening only while an AH feature is on and the window is not loaded yet (plan 2026-10-12 Task 28;
-- Refresh calls A.WaitForAH). Turned on after it loaded, Refresh builds the button and the tabs at once.
-- The Auctions tab summary (Auctions.lua) reads no scan: it waits for the window too, without the Scan button.
local function NeedsAH(settings)
	settings = settings or A.db
	return A.AnyOn(settings) or (type(settings) == "table" and (settings.auctionsTab or settings.traderTab) and true or false)
end
local loader = CreateFrame("Frame")
loader:SetScript("OnEvent", Guard(function(_, _, name)
	if name ~= "Blizzard_AuctionHouseUI" then return end
	loader:UnregisterAllEvents()
	if not NeedsAH() then return end
	if A.AnyOn() then BuildButton() end
	ApplyTabs()
end))
-- A search's price (the user 2026-12-06, report 062403: "..."): an item sold by the unit, once its search has answered in full (HasFullCommoditySearchResults), is
-- priced from those rows the way a scan prices it (P.ScanPriceFlat; the reagents' ladder too) - whoever searched: the
-- player in Blizzard's window, Deals, Sell, the profession route. The tooltips read the new entry at once (their cache
-- holds only while the packed entry is the same); the planner's prices read the house.
local searchEvents = CreateFrame("Frame")
local tellSoon = false
local function PriceFromSearch(itemID)
	local AH = C_AuctionHouse
	if type(itemID) ~= "number" or not (AH and AH.GetNumCommoditySearchResults and AH.GetCommoditySearchResultInfo) then return end
	if AH.HasFullCommoditySearchResults and ns.Plain(ns.Call(AH.HasFullCommoditySearchResults, itemID)) == false then return end
	local list = {}
	for i = 1, (ns.Plain(ns.Call(AH.GetNumCommoditySearchResults, itemID), "number") or 0) do
		local info = ns.Call(AH.GetCommoditySearchResultInfo, itemID, i)
		local unit = type(info) == "table" and ns.Plain(info.unitPrice, "number")
		local count = type(info) == "table" and ns.Plain(info.quantity, "number")
		if unit and count and unit > 0 and count > 0 then list[#list + 1], list[#list + 2] = unit, count end
	end
	if #list == 0 then return end
	local price, units, lowest = P.ScanPriceFlat(list)
	if not price then return end
	local key, now = tostring(itemID), GetServerTime()
	A.Record(key, P.Day(now), price, units, now, lowest)
	local S = ns.AuctionScan
	local store = Store()
	local ladders = type(store.ladders) == "table" and store.ladders[A.HouseKey()]
	if ladders and S and S.PackLadder and ladders[key] then
		local ok, packed = pcall(S.PackLadder, list)
		if ok and packed then ladders[key] = packed end
	end
	-- the professions' costs and options read prices again, as after a scan (Sources.lua's onDone), once per half second
	if not tellSoon then
		tellSoon = true
		C_Timer.After(0.5, Guard(function()
			tellSoon = false
			local PS, Pr = ns.ProfessionSources, ns.Professions
			if PS and PS.Invalidate then PS.Invalidate() end
			if Pr and Pr.Fire then Pr.Fire("prices") end
		end))
	end
end
-- A plain search's list (the user 2026-12-07, report 201659: "..."): Blizzard's browse list holds only each item's cheapest unit (BrowseResultInfo.minPrice), not the
-- rows a price is made of, so nothing was priced until a row was opened. Each item sold by the unit in the list (at
-- most BROWSE_PRICE of them, in the list's order) is searched in the background (Live.lua priority 3: after the
-- player's own searches, never past a busy throttle); its answer is priced by PriceFromSearch above. An item priced
-- within BROWSE_FRESH s is skipped.
local BROWSE_PRICE, BROWSE_FRESH = 10, 300
local function PriceFromBrowse()
	local AH, L = C_AuctionHouse, ns.AuctionLive
	if not (AH and AH.GetBrowseResults and AH.GetItemKeyInfo and L and L.Price) then return end
	local results = ns.Call(AH.GetBrowseResults)
	if type(results) ~= "table" then return end
	local now, asked = GetServerTime(), 0
	for _, result in ipairs(results) do
		if asked >= BROWSE_PRICE then break end
		local itemKey = type(result) == "table" and result.itemKey
		local itemID = type(itemKey) == "table" and ns.Plain(itemKey.itemID, "number")
		local info = itemID and ns.Call(AH.GetItemKeyInfo, itemKey)
		if type(info) == "table" and ns.Plain(info.isCommodity) == false and (ns.Plain(itemKey.itemSuffix, "number") or 0) == 0
			and not Versioned(tostring(itemID)) then
			-- An item sold one per auction: the list itself names its cheapest auction (BrowseResultInfo.minPrice) and
			-- how many are listed - its price, at once (report 20261210-042753: "...").
			local lowest, listed = ns.Plain(result.minPrice, "number"), ns.Plain(result.totalQuantity, "number")
			if lowest and lowest > 0 then
				A.Record(tostring(itemID), P.Day(now), lowest, math.max(1, listed or 1), now, lowest)
			end
		elseif type(info) == "table" and ns.Plain(info.isCommodity) == true then
			local latest = A.Latest(tostring(itemID))
			if not (latest and latest.at and now - latest.at < BROWSE_FRESH) then
				asked = asked + 1
				L.Price(itemID, function() end, false, nil, nil, nil, { background = true, who = "browse", noBrowse = true })
			end
		end
	end
end
-- What the single-item pricing below saw, for a report (the last 30 lines of the store's priceTrace).
local function PriceNote(text)
	local store = Store()
	if type(store.priceTrace) ~= "table" then store.priceTrace = {} end
	local trace = store.priceTrace
	trace[#trace + 1] = date("%H:%M:%S") .. " " .. text
	while #trace > 30 do table.remove(trace, 1) end
end

-- The same for an item sold one per auction (report 20261210-021952, Four of Elementals: "..." - searched, posted, and its tooltip still read yesterday's scan: only items sold by the unit were priced
-- from a search). Its plain key's answer, once it is full, is priced like a scan's rows: each auction's buyout for one.
-- An item the house prices by version (random suffixes) is left to the scan.
local function PriceFromItemSearch(itemKey)
	local AH = C_AuctionHouse
	if type(itemKey) ~= "table" or not (AH and AH.GetNumItemSearchResults and AH.GetItemSearchResultInfo) then return end
	local itemID = ns.Plain(itemKey.itemID, "number")
	if not itemID or (ns.Plain(itemKey.itemSuffix, "number") or 0) ~= 0 or Versioned(tostring(itemID)) then return end
	-- (0.99.472, reports 20261210-042720 and -042753: the card's tooltip still read yesterday's price after its
	-- searches. An answer that is not full is priced too: the rows come cheapest first, and the lowest listing - what
	-- a single item's tooltip shows - is in the first of them. What was seen is kept for a report: priceTrace.)
	local full = not AH.HasFullItemSearchResults or ns.Plain(ns.Call(AH.HasFullItemSearchResults, itemKey)) ~= false
	local list = {}
	for i = 1, (ns.Plain(ns.Call(AH.GetNumItemSearchResults, itemKey), "number") or 0) do
		local info = ns.Call(AH.GetItemSearchResultInfo, itemKey, i)
		local unit = type(info) == "table" and ns.Plain(info.buyoutAmount, "number")
		local count = type(info) == "table" and (ns.Plain(info.quantity, "number") or 1)
		if unit and unit > 0 and count and count > 0 then list[#list + 1], list[#list + 2] = unit, count end
	end
	if #list == 0 then PriceNote(("item %d: an answer without rows (full %s)"):format(itemID, tostring(full))) return end
	local price, units, lowest = P.ScanPriceFlat(list)
	if not price then return end
	local now = GetServerTime()
	A.Record(tostring(itemID), P.Day(now), price, units, now, lowest)
	PriceNote(("item %d: %d rows (full %s), lowest %s"):format(itemID, #list / 2, tostring(full), tostring(lowest)))
end
A.PriceFromItemSearch = PriceFromItemSearch -- docs/harness

searchEvents:SetScript("OnEvent", Guard(function(_, event, itemID)
	if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then PriceFromBrowse() return end
	if event == "ITEM_SEARCH_RESULTS_UPDATED" then PriceFromItemSearch(itemID) return end
	PriceFromSearch(ns.Plain(itemID, "number"))
end))

function A.WaitForAH()
	local loaded = C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI")
	if A.AnyOn() and loaded then BuildButton() end
	if A.AnyOn() then
		searchEvents:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
		searchEvents:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
		searchEvents:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	else
		searchEvents:UnregisterAllEvents()
	end
	if NeedsAH() and not loaded then loader:RegisterEvent("ADDON_LOADED") else loader:UnregisterAllEvents() end
end
