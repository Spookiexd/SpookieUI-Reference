-- Blizzard's Auctions tab (your own auctions): Check undercuts, then Cancel undercut, with Total value and Incoming in
-- the bottom bar (docs/mockups/ah-overhaul.html, its spec tables and ah-overhaul-auctions / -cancel-states.png,
-- approved 2026-11-14; before it docs/mockups/ah-auctions-summary.html). Blizzard's language (docs/DESIGN.md section 1):
-- its fonts, UIPanelButtonTemplate, SpinnerTemplate, the row-select atlas, GameTooltip. AH units from its TOPLEFT:
--   * Bottom bar, centred on y 522, from x 180 (right of Blizzard's money box, x 5-163): "Total value" (GameFontNormal),
--     8, the money (white numbers, coins), 24, "Incoming", 8, the money. Total value: the buyout of every active
--     auction; its tooltip: the count, the buyout total, the cut (P.Cut()), what you get, the auctions ending within the
--     hour. Incoming: sold auctions after the AH cut, on their way by mail; its tooltip: each sale with its time.
--     Blizzard's Cancel Auction (x 639-797) stays where it is.
--   * Header band, centred on y 50 like Blizzard's refresh button (x 759-791): the button 140 x 22 at x 614, y 39 -
--     Check undercuts / Stop / Cancel undercut (N) - and the result line (GameFontNormal) right-aligned to x 606, at
--     most RESULT_MAX wide so it never reaches Blizzard's Auctions | Bids tabs (Bids ends near x 224: its width is the
--     text + 40, at least 70, Blizzard_AuctionHouseTab.lua; docs/harness/ahundercut.lua computes it).
--   * Chips 44 x 14 at x 484-528, in Blizzard's Bid Price column (left free on a row without a bid): Lowest (green),
--     Tied (yellow), "-6%" (light red), Retry (grey; a click checks that version again). A row with a bid shows
--     Blizzard's bid there and gets no chip; sold rows get none.
--   * The next auction a click cancels: Blizzard's row-select atlas on its row, light red (SetVertexColor 1, .45, .40),
--     ADD, alpha .55 (.8 while the pointer is on the button), x 174-770.
--   * Our frames over Blizzard's pooled rows stay anchored to them and are re-read while the list shows; nothing is
--     written on Blizzard's frames.
-- The check: one live search per version (the auction's own itemKey, Live.lua's exact-key path with the owned flag:
-- our listing always answers, so no empty wait and no browse), top to bottom, every key's item info asked for when
-- the check starts. Our own listings are never the cheapest other.
-- The cancel flow (the user's decisions, 2026-11-14): after a check the button reads "..."; one click
-- cancels ONE auction (C_AuctionHouse.CancelAuction has HasRestrictions: it needs the click) - the marked one, top
-- first. An answer older than RECHECK_AGE is searched again first ("Checking <item> again"): still undercut, the next
-- click cancels it; no longer, its chip changes and the mark moves on. An auction whose cancel costs more than the
-- deposit (a bid on it: GetCancelCost > 0, or CanCancelAuction false) is skipped and named in the tooltip. After a
-- click the button waits (disabled, Blizzard's spinner) for AUCTION_CANCELED or the list without it; CANCEL_WAIT s
-- without either: "no answer", it stays next. Never a StaticPopup.
--   * Bids tab: nothing of ours. Blizzard's item view: the button, the chips and the mark step aside, the bottom bar
--     and the line stay, and a check pauses there (and whenever the page is not up).
--   * Motion (the mockup's inspector): the line arrives once from the button's side (fade + 6 units, 200 ms); spinners
--     fade in 120 ms, out 100 ms; a chip fades in 160 ms; the mark fades in 160 ms, slides to the next row 140 ms,
--     the last fades out 100 ms (ease-in). Reduce motion (Motion.Run) and combat: no motion.
-- Hooks: HookScript on Blizzard's Auctions page and the children that tell its views apart (hooked the first time
-- they are seen), a post-hook on our own Tabs table, AuctionHouseFrame's OnHide (stops a check), OWNED_AUCTIONS_UPDATED
-- while the page shows, AUCTION_CANCELED only while a cancel waits. Built only while the switch (auction.auctionsTab)
-- is on with the Auction House loaded (AuctionHouse.lua A.tabApply); never SetDisplayMode, never a field on a
-- Blizzard frame.
--
-- Unverified on Forever (in-game check: /spookie probe auctions prints the raw rows and each auction's key):
--   * an active auction's buyoutAmount is read as the price of ONE unit, as ItemSearchResultInfo's is; the value is
--     buyoutAmount x quantity. Not measured for owned commodities.
--   * a sold row's buyoutAmount is read as the sale's whole price before the cut (SoldGross is the one place to change).
--     The cut is the client data's (P.Cut: 5% at a faction house, 15% at a neutral one).
--   * an owned auction's itemKey names its version (item level and suffix): Blizzard's own item view searches with
--     the owned key (Blizzard_AuctionHouseAuctionsFrame.lua SelectItemKey). If its answer lands under another key,
--     Live.lua takes the key whose rows hold our listing.
local _, ns = ...

local O = {}
ns.AuctionOwned = O

local P, Motion = ns.AuctionPrices, ns.Motion
local Guard = ns.Guard("auction")
local Plain = ns.Plain

-- Geometry in AH units from its TOPLEFT, y down (the mockup's spec table).
local BUTTON_X, BUTTON_Y, BUTTON_W, BUTTON_H = 614, 39, 140, 22
local RESULT_RIGHT, RESULT_MID, RESULT_H, RESULT_MAX = 606, 50, 16, 340
local SUMMARY_X, SUMMARY_MID, LABEL_GAP, CELL_GAP = 180, 522, 8, 24
local AH_HEIGHT = 538
-- The chip: 44 x 14, x 484-528 on a row that ends at x 769 (Blizzard's Bid, Buyout and time columns are fixed widths
-- from the right, AuctionHouseTableBuilder.GetAllAuctionsLayout): its right edge 241 from the row's right.
local CHIP_W, CHIP_H, CHIP_FROM_RIGHT = 44, 14, 241
local MARK_LEFT, MARK_RIGHT = -2, 1 -- x 174-770 on a row from 176 to 769
local MARK_ALPHA, MARK_HOVER = 0.55, 0.8
local SOON = 3600 -- "Ending within 1 hour"
local SYNC = 0.1 -- seconds between re-reads of Blizzard's visible rows while chips show
local RECHECK_AGE = 120 -- an answer older than this is searched again before its auction is canceled
local CANCEL_WAIT = 5 -- seconds a cancel waits for the server
local LIGHT_RED = { 1, 0.45, 0.4 } -- the status chips' worst level (docs/DESIGN.md "Status chips")
local RETRY_GREY = 0.69
local CHIP_FILL = {
	lowest = { 0.1, 1, 0.1, 0.14 },
	tied = { 1, 1, 0, 0.13 },
	under = { 1, 0.19, 0.13, 0.22 },
	retry = { 1, 1, 1, 0.07 },
}
local DOT = " \194\183 " -- U+00B7 (Latin-1, in Friz)
local LIGHT_RED_CODE, GREY_CODE, GREEN_CODE, WHITE_CODE = "|cffff7366", "|cff808080", "|cff19ff19", "|cffffffff"

local function DB() return ns.Auction and ns.Auction.db end
local function On() local db = DB() return db and db.auctionsTab and true or false end

-- Enum.AuctionStatus: Active 0, Sold 1 (AuctionHouseDocumentation.lua).
local SOLD = Enum and Enum.AuctionStatus and type(Enum.AuctionStatus.Sold) == "number" and Enum.AuctionStatus.Sold or 1

--------------------------------------------------------------------------------
-- Data: the owned auctions, as plain records
--------------------------------------------------------------------------------

local auctions = {} -- records in Blizzard's order (GetOwnedAuctions): sold first, then by name
local records = setmetatable({}, { __mode = "k" }) -- OwnedAuctionInfo table -> its record (a row's rowData too)

-- An item key as text: one per version ("itemID:itemLevel:itemSuffix").
local function KeyText(key)
	return ("%d:%d:%d"):format(Plain(key.itemID, "number") or 0, Plain(key.itemLevel, "number") or 0, Plain(key.itemSuffix, "number") or 0)
end

-- One OwnedAuctionInfo as a plain record (every field through ns.Plain; nil when it is not an auction we can read).
local function Record(info)
	if type(info) ~= "table" then return nil end
	local kept = records[info]
	if kept then return kept end
	local key = type(info.itemKey) == "table" and info.itemKey or nil
	local itemID = key and Plain(key.itemID, "number")
	local status = Plain(info.status, "number")
	if not (itemID and status) then return nil end
	local record = {
		auctionID = Plain(info.auctionID, "number"), itemID = itemID, itemKey = key, keyText = KeyText(key), link = Plain(info.itemLink, "string"),
		sold = status == SOLD, quantity = Plain(info.quantity, "number") or 1,
		buyout = Plain(info.buyoutAmount, "number"), bid = Plain(info.bidAmount, "number"),
		timeLeft = Plain(info.timeLeftSeconds, "number"),
	}
	records[info] = record
	return record
end
O.Record = Record

local canceled = {} -- auctionID -> true: canceled this visit (gone from the list once Blizzard reads it again)

local function ReadOwned()
	local list = {}
	local owned = ns.Call(C_AuctionHouse.GetOwnedAuctions)
	if type(owned) == "table" then
		for _, info in ipairs(owned) do
			local record = Record(info)
			if record then list[#list + 1] = record end
		end
	end
	auctions = list
	return list
end

-- An auction still on sale: active and not canceled meanwhile.
local function Active(a) return not a.sold and not (a.auctionID and canceled[a.auctionID]) end

-- What a sold auction brought before the cut: Blizzard prints buyoutAmount beside "Incoming Amount:" (a sale won by
-- a bid has bidAmount). Read as the whole sale's price - unverified, see the file's head.
local function SoldGross(a)
	return a.buyout or a.bid
end

-- The bottom bar's numbers: count (active auctions), buyout (their buyout total), net (after the cut), incoming (sold,
-- after the cut), sold = { { auction, net } }, soon = active auctions ending within the hour.
function O.Totals(list)
	list = list or auctions
	local t = { count = 0, buyout = 0, net = 0, incoming = 0, sold = {}, soon = {} }
	for _, a in ipairs(list) do
		if a.sold then
			local gross = SoldGross(a)
			if gross then
				local net = P.NetAfterFees(gross, 1, 0, P.Cut())
				t.incoming = t.incoming + net
				t.sold[#t.sold + 1] = { auction = a, net = net }
			end
		elseif Active(a) then
			t.count = t.count + 1
			if a.buyout then
				t.buyout = t.buyout + a.buyout * a.quantity
				t.net = t.net + P.NetAfterFees(a.buyout, a.quantity, 0, P.Cut())
			end
			if a.timeLeft and a.timeLeft < SOON then t.soon[#t.soon + 1] = a end
		end
	end
	return t
end

-- Time left the way Blizzard's column prints it: 42m, 7h, 2d.
local function Short(seconds)
	if seconds < 3600 then return math.max(1, math.ceil(seconds / 60)) .. "m" end
	if seconds < 86400 then return math.floor(seconds / 3600) .. "h" end
	return math.floor(seconds / 86400) .. "d"
end
O.Short = Short

local function PlainName(a)
	return a.link and a.link:match("%[(.-)%]") or C_Item.GetItemInfo(a.itemID) or ("item " .. a.itemID)
end

local function ItemName(a)
	local name = PlainName(a)
	-- Equipment carries its item level in Blizzard's list ("Bandit Cloak of the Monkey (21)").
	local level = a.itemKey and Plain(a.itemKey.itemLevel, "number")
	if level and level > 0 then
		local info = ns.Call(C_AuctionHouse.GetItemKeyInfo, a.itemKey)
		if type(info) == "table" and info.isEquipment == true then name = ("%s (%d)"):format(name, level) end
	end
	return name
end

-- The name in its quality colour (the tooltip's Next and Skipped).
local function Coloured(a)
	local _, _, quality = C_Item.GetItemInfo(a.link or a.itemID)
	local hex = quality and select(4, C_Item.GetItemQualityColor(quality))
	return (type(hex) == "string" and ("|c" .. hex) or WHITE_CODE) .. PlainName(a) .. "|r"
end

--------------------------------------------------------------------------------
-- The check
--------------------------------------------------------------------------------

local answers = {} -- keyText -> { rows, commodity, reason, at = "HH:MM", time = GetTime() } (the last answer this visit)
local searching = {} -- keyText -> true while its search is out
-- state: "idle" (never checked: no result line, no chips), "running", "done", "stopped". keys: the versions of this
-- check, top to bottom ({ text, key, itemID }); index: how many answered; run: a newer run (or Stop) makes an older
-- answer stale.
local check = { state = "idle", keys = {}, index = 0, run = 0 }
O.check = check -- read only (docs/harness/ahowned.lua, ahundercut.lua)
-- The cancel round after a check: state nil | "recheck" | "waiting"; target (the record); count (canceled), nolonger
-- (re-checked, no longer undercut), noAnswer (the last cancel was not answered in time), token (a newer click or
-- answer makes an older timer stale).
local cancel = { count = 0, nolonger = 0, token = 0 }
O.cancel = cancel -- read only (docs/harness/ahundercut.lua)

-- The versions to check: one per item key of the active auctions with a buyout, in Blizzard's order.
local function Keys()
	local keys, seen = {}, {}
	for _, a in ipairs(auctions) do
		if Active(a) and a.buyout and not seen[a.keyText] then
			seen[a.keyText] = true
			keys[#keys + 1] = { text = a.keyText, key = a.itemKey, itemID = a.itemID }
		end
	end
	return keys
end

-- A row's verdict from its version's last answer: { st = "lowest" | "tied" | "under" | "retry", text, other, mine,
-- pct, underN, commodity }; nil for a sold row, an auction without a buyout, or a version not answered yet.
-- The cheapest other: the cheapest row that is not ours (a commodity row whose units are all ours is ours; one that
-- mixes ours and others' still shows others at that price). Every row of the answer is this version's: it is the
-- search of the auction's own key (Live.lua reads the rows under it).
-- Each verdict is kept with the answer and the price it came from (sweep 2026-11-15: the chips' 10-a-second re-read
-- rebuilt every verdict from its rows each time).
local verdicts = setmetatable({}, { __mode = "k" }) -- record -> { answer, buyout, verdict }
local Judge -- below
function O.Verdict(a)
	if not a or a.sold or not a.buyout then return nil end
	local answer = answers[a.keyText]
	if not answer then return nil end
	local kept = verdicts[a]
	if kept and kept.answer == answer and kept.buyout == a.buyout then return kept.verdict end
	local verdict = Judge(a, answer)
	verdicts[a] = { answer = answer, buyout = a.buyout, verdict = verdict }
	return verdict
end
function Judge(a, answer)
	if answer.reason then return { st = "retry", text = "Retry" } end
	local mine, commodity = a.buyout, answer.commodity
	local other, underN = nil, 0
	for _, row in ipairs(answer.rows) do
		local unit = Plain(row.unit, "number")
		if unit and not row.own then
			if not other or unit < other then other = unit end
			if unit < mine then
				underN = underN + (commodity and math.max(0, (row.quantity or 1) - (row.ownUnits or 0)) or 1)
			end
		end
	end
	if not other or other > mine then return { st = "lowest", text = "Lowest", other = other, mine = mine, commodity = commodity } end
	if other == mine then return { st = "tied", text = "Tied", other = other, mine = mine, commodity = commodity } end
	local pct = math.max(1, math.floor((mine - other) / mine * 100 + 0.5))
	return { st = "under", text = "-" .. pct .. "%", pct = pct, other = other, mine = mine, underN = underN, commodity = commodity }
end

local function Under(a)
	local verdict = Active(a) and O.Verdict(a)
	return verdict and verdict.st == "under" and verdict or nil
end

-- Skipped: a bid on it, or CanCancelAuction false. A cancel the game names a cost for beyond the deposit
-- (GetCancelCost > 0, or no readable answer) is no longer skipped (0.99.485, the user: "..." - the same as the
-- Trader since 0.99.483 and Blizzard's own cancel popup): the first click names the cost, the second pays it (FeeAsk).
local function Skipped(a)
	if a.bid ~= nil then return true end
	if not a.auctionID then return true end
	if C_AuctionHouse.CanCancelAuction and ns.Call(C_AuctionHouse.CanCancelAuction, a.auctionID) == false then return true end
	return false
end

-- The cost beyond the deposit a cancel of a needs agreeing to first: a number over 0, false for "the game does not
-- say", nil for none.
local function FeeOf(a)
	local cost = Plain(ns.Call(C_AuctionHouse.GetCancelCost, a.auctionID), "number")
	if cost == nil then return false end
	if cost > 0 then return cost end
	return nil
end

-- The undercut auctions a click cancels, top first (Blizzard's order), and the undercut ones skipped.
local function Left()
	local left, skipped = {}, {}
	if check.state ~= "done" then return left, skipped end
	for _, a in ipairs(auctions) do
		if Under(a) then
			if Skipped(a) then skipped[#skipped + 1] = a else left[#left + 1] = a end
		end
	end
	return left, skipped
end
O.Left = Left

-- Over the active auctions with a buyout: how many are undercut, unanswered, and in all.
local function Counts()
	local under, fail, n = 0, 0, 0
	for _, a in ipairs(auctions) do
		if Active(a) and a.buyout then
			n = n + 1
			local verdict = O.Verdict(a)
			if verdict and verdict.st == "under" then under = under + 1 elseif verdict and verdict.st == "retry" then fail = fail + 1 end
		end
	end
	return under, fail, n
end

-- The result line's text, or "" before any check.
function O.ResultText()
	if check.state == "idle" then return "" end
	local k = #check.keys
	if check.state == "running" then return ("%sChecking %d / %d|r"):format(WHITE_CODE, math.min(check.index + 1, k), k) end
	if check.state == "stopped" then return ("%sStopped at %d / %d|r"):format(GREY_CODE, check.index, k) end
	if cancel.state == "recheck" and cancel.target then return ("%sChecking %s again|r"):format(WHITE_CODE, PlainName(cancel.target)) end
	local ask = cancel.feeAsk
	if ask and Left()[1] == ask.a then
		-- (the marked row is the auction: the line names only the cost)
		if ask.cost then return ("%sCanceling costs %s more: click again|r"):format(WHITE_CODE, ns.Money(ask.cost)) end
		return WHITE_CODE .. "The cost is not told: click again|r"
	end
	local under, fail, n = Counts()
	local left, skipped = Left()
	local noAnswer = cancel.noAnswer and (GREY_CODE .. DOT .. "no answer|r") or ""
	if cancel.count > 0 or cancel.nolonger > 0 then
		if #left > 0 then
			local done = cancel.count > 0 and (GREY_CODE .. DOT .. cancel.count .. " canceled|r") or ""
			return ("%s%d undercut|r%s%s"):format(LIGHT_RED_CODE, under, done, noAnswer)
		end
		local parts = {}
		if cancel.count > 0 then parts[#parts + 1] = WHITE_CODE .. cancel.count .. " canceled|r" end
		if cancel.nolonger > 0 then parts[#parts + 1] = GREEN_CODE .. cancel.nolonger .. " no longer undercut|r" end
		if #skipped > 0 then parts[#parts + 1] = GREY_CODE .. #skipped .. " skipped (bid)|r" end
		return table.concat(parts, GREY_CODE .. DOT .. "|r")
	end
	if under > 0 and fail > 0 then
		return ("%s%d of %d undercut|r%s%s%d no answer|r%s"):format(LIGHT_RED_CODE, under, n, GREY_CODE, DOT, fail, noAnswer)
	elseif under > 0 then
		return ("%s%d of %d undercut|r%s"):format(LIGHT_RED_CODE, under, n, noAnswer)
	elseif fail > 0 then
		return ("%s%d of %d not answered|r"):format(GREY_CODE, fail, n)
	end
	return GREEN_CODE .. "None undercut|r"
end

local Update, Next, Paused -- below (the drawing, and whether the page lets the check go on)

local retryKept = {} -- keyText -> the answer a Retry replaced, kept until its search answers
-- The auction IDs of our active auctions of one version (Live.lua takes another key's answer only when its rows hold
-- one of these: never a late answer of another version we sell).
local function OwnedIDs(text)
	local ids = {}
	for _, a in ipairs(auctions) do
		if a.keyText == text and a.auctionID and not a.sold then ids[a.auctionID] = true end
	end
	return ids
end
-- One version's search. how: nil (the check), "single" (a Retry click), "recheck" (before a cancel).
local function Search(entry, run, how)
	local text = entry.text
	searching[text] = true
	if not how then check.current = text end
	Update()
	ns.AuctionLive.Price(entry.itemID, function(_, rows, isCommodity, reason)
		searching[text] = nil
		local recheck = how == "recheck" and cancel.state == "recheck" and cancel.token == run
		-- The Auction House closed: the search was dropped (Live answers "cancelled"); a running check stops there.
		if reason == "cancelled" and not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
			if not how and run == check.run and check.state == "running" then
				check.current, check.state = nil, "stopped"
			end
			if recheck then cancel.state, cancel.target = nil, nil end
			Update()
			return
		end
		-- Stopped (or a newer check started) while this was out: its answer is not this check's.
		if not how and (run ~= check.run or check.state ~= "running") then Update() return end
		if how == "recheck" and not recheck then Update() return end
		-- Another AH feature let go of the search queue (Deals' or the Prices tab's Clear, the sell popup): nothing
		-- failed. A check sends this version again once the page lets it (Next checks Paused); a Retry or a re-check
		-- keeps what it had.
		if reason == "cancelled" then
			if how == "single" then
				if answers[text] == nil then answers[text] = retryKept[text] end
				retryKept[text] = nil
			elseif how == "recheck" then
				cancel.state, cancel.target = nil, nil
			else
				check.current = nil
			end
			Update()
			if not how then Next() end
			return
		end
		if how == "single" then retryKept[text] = nil end
		if how == "recheck" then
			cancel.state, cancel.target = nil, nil
			-- No answer: the old one stays (the next click asks again); an answer replaces it, and an auction no longer
			-- undercut drops out of the round (its chip shows what it is now).
			if reason then cancel.noAnswer = true Update() return end
			local before = {}
			for _, a in ipairs(auctions) do if a.keyText == text and Under(a) then before[#before + 1] = a end end
			answers[text] = { rows = type(rows) == "table" and rows or {}, commodity = isCommodity and true or false, at = date("%H:%M"), time = GetTime() }
			for _, a in ipairs(before) do if not Under(a) then cancel.nolonger = cancel.nolonger + 1 end end
			Update()
			return
		end
		answers[text] = { rows = type(rows) == "table" and rows or {}, commodity = isCommodity and true or false, reason = reason, at = date("%H:%M"), time = GetTime() }
		if not how then
			check.current = nil
			check.index = check.index + 1
		end
		Update()
		if not how then Next() end
	-- Always a click's priority (0.99.114, the user 2026-11-15: "..."): the check
	-- was queued behind every other page's searches.
	end, true, nil, entry.key, nil, { owned = true, ownedIDs = OwnedIDs(text), who = "auctions" })
end

-- The next version, unless the page is not up (the item view, the Bids tab, another tab): Refresh calls this again
-- then.
function Next()
	if check.state ~= "running" or check.current or Paused() then return end
	local entry = check.keys[check.index + 1]
	if not entry then
		check.state, check.at = "done", date("%H:%M")
		Update()
		return
	end
	Search(entry, check.run)
end

local arrived -- the result line has arrived once (it slides in only the first time)
local ArriveResult -- below

local function ResetCancel()
	cancel.token = cancel.token + 1
	cancel.state, cancel.target, cancel.count, cancel.nolonger, cancel.noAnswer = nil, nil, 0, 0, nil
	cancel.feeOk, cancel.feeAsk = nil, nil
end

function O.Start()
	if not On() or check.state == "running" or cancel.state then return end
	local keys = Keys()
	if #keys == 0 then return end
	-- Every key's item info first (the server drops a search whose key is not loaded; Live waits for it otherwise).
	for _, entry in ipairs(keys) do ns.Call(C_AuctionHouse.GetItemKeyInfo, entry.key) end
	check.run = check.run + 1
	check.state, check.keys, check.index, check.current, check.at = "running", keys, 0, nil, nil
	-- A fresh check (also a right-click on the button while results show): the old answers go, the chips come back as
	-- the new answers land.
	answers, retryKept, searching = {}, {}, {}
	check.ids = {}
	for _, a in ipairs(auctions) do if Active(a) and a.auctionID then check.ids[a.auctionID] = true end end
	ResetCancel()
	if not arrived and ArriveResult then ArriveResult() end
	Update()
	Next()
end

function O.Stop()
	if check.state ~= "running" then return end
	check.run = check.run + 1
	if check.current then
		searching[check.current] = nil
		-- Let go of the search in flight (Live's own way), so the Sell strip's searches do not wait behind it.
		if ns.AuctionLive.Clear then ns.AuctionLive.Clear() end
	end
	check.current = nil
	if check.index >= #check.keys then check.state, check.at = "done", date("%H:%M") else check.state = "stopped" end
	Update()
end

-- A Retry chip's click: that version again, alone (not while a check runs or a cancel waits).
function O.Retry(text)
	if check.state == "running" or searching[text] or cancel.state then return end
	local entry
	for _, a in ipairs(auctions) do if a.keyText == text then entry = { text = text, key = a.itemKey, itemID = a.itemID } break end end
	if not entry then return end
	retryKept[text] = answers[text]
	answers[text] = nil
	Search(entry, nil, "single")
end

-- The cancel button's click: the marked auction, canceled now - or, with an answer older than RECHECK_AGE, searched
-- again first. Called only from the button's OnClick (CancelAuction needs the player's click).
function O.CancelNext()
	if check.state ~= "done" or cancel.state then return end
	local a = Left()[1]
	if not a then return end
	cancel.token = cancel.token + 1
	cancel.noAnswer = nil
	local answer = answers[a.keyText]
	if not (answer and answer.time) or GetTime() - answer.time > RECHECK_AGE then
		cancel.state, cancel.target = "recheck", a
		Search({ text = a.keyText, key = a.itemKey, itemID = a.itemID }, cancel.token, "recheck")
		Update()
		return
	end
	local fee = FeeOf(a)
	if fee ~= nil and cancel.feeOk ~= a.auctionID then
		-- the first click names the cost; the next click on this same auction pays it
		cancel.feeOk, cancel.feeAsk = a.auctionID, { a = a, cost = fee }
		Update()
		return
	end
	cancel.feeAsk = nil
	cancel.state, cancel.target = "waiting", a
	local token = cancel.token
	O.host:RegisterEvent("AUCTION_CANCELED")
	C_AuctionHouse.CancelAuction(a.auctionID)
	C_Timer.After(CANCEL_WAIT, Guard(function()
		if cancel.state ~= "waiting" or cancel.token ~= token then return end
		cancel.state, cancel.target, cancel.noAnswer = nil, nil, true
		O.host:UnregisterEvent("AUCTION_CANCELED")
		Update()
	end))
	Update()
end

-- The auction waited on is gone (AUCTION_CANCELED, or the list read again without it).
local function Canceled(auctionID)
	if auctionID then canceled[auctionID] = true end
	if cancel.state == "waiting" and cancel.target and cancel.target.auctionID == auctionID then
		cancel.state, cancel.target = nil, nil
		cancel.count = cancel.count + 1
		cancel.token = cancel.token + 1
		O.host:UnregisterEvent("AUCTION_CANCELED")
	end
end

-- Forgets every answer and the check (docs/harness: each case from a clean start).
function O.Reset()
	check.run = check.run + 1
	check.state, check.keys, check.index, check.current, check.at = "idle", {}, 0, nil, nil
	answers, searching, arrived = {}, {}, nil
	retryKept, canceled = {}, {}
	ResetCancel()
	if O.host then O.host:UnregisterEvent("AUCTION_CANCELED") end
	if Update then Update() end
end

function O.Searching(text) return searching[text] or false end

-- An active auction the check did not cover (posted since): the check's results no longer describe the list, so it
-- goes back to idle (review 0.99.111: newly posted auctions were never checked and the line miscounted).
local function Outdated()
	if check.state == "idle" or not check.ids then return false end
	for _, a in ipairs(auctions) do
		if Active(a) and a.auctionID and not check.ids[a.auctionID] then return true end
	end
	return false
end
-- Read only, for the harness: a version's answer (its age ages a re-check).
function O.Answer(text) return answers[text] end

--------------------------------------------------------------------------------
-- The frames
--------------------------------------------------------------------------------

local host, button, spinner, result, lineSpinner, layer, mark
local cells = {}
local slots = {} -- chip slots, reused: one per visible Blizzard row
local mode = "hidden" -- "all" (All Auctions), "item" (Blizzard's item view), "hidden" (Bids, another tab, closed, off)
local hooked = setmetatable({}, { __mode = "k" })
local pointerOnButton = false
local buttonCancels -- the button cancels now (a check found undercut auctions)
local leaving = {} -- spinner -> true while it fades out (template frames answer unknown fields in the harness)

-- Motion (docs/DESIGN.md): Motion.Run (Reduce motion jumps to the end); in combat none.
local function Animate(owner, slotName, duration, step, done, ease)
	if InCombatLockdown() then
		Motion.Stop(owner, slotName)
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slotName, duration, 0, step, done, ease)
end
local function EaseIn(t) return t * t * t end

local function Page() return AuctionHouseFrame and AuctionHouseFrame.AuctionsFrame end
local function Child(frame, key)
	local child = type(frame) == "table" and frame[key]
	return type(child) == "table" and type(child.IsShown) == "function" and child or nil
end

-- Which view of Blizzard's Auctions page is up. The Bids tab: Blizzard hides Cancel Auction there (SetTab); the item
-- view: its ItemDisplay shows (SetDisplayMode Item / Commodity); one of our tabs laid over the page (Tabs.lua).
local function Mode()
	local page = Page()
	if not (On() and type(page) == "table" and page:IsShown() and AuctionHouseFrame:IsShown()) then return "hidden" end
	if ns.AuctionTabs and ns.AuctionTabs.current then return "hidden" end
	local cancelButton = Child(page, "CancelAuctionButton")
	if cancelButton and not cancelButton:IsShown() then return "hidden" end
	local display = Child(page, "ItemDisplay")
	if display and display:IsShown() then return "item" end
	return "all"
end
O.Mode = function() return mode end

function Paused() return mode ~= "all" end

-- Beside the window, never over the list (0.99.114: under the button it covered the Bid and Buyout of the very auction
-- it names; AuctionHouse.lua TipBeside).
local function TipBelow(owner)
	ns.Auction.TipBeside(owner)
end
local function Gold() return NORMAL_FONT_COLOR:GetRGB() end
local function Line(left, right, r, g, b)
	local nr, ng, nb = Gold()
	if right then GameTooltip:AddDoubleLine(left, right, nr, ng, nb, 1, 1, 1)
	else GameTooltip:AddLine(left, r or 1, g or 1, b or 1, true) end
end

local function ValueTooltip(cell)
	ns.Auction.TipBeside(cell) -- above the bar it covered the last rows: the auctions it lists
	local t = O.Totals()
	if #auctions == 0 then
		GameTooltip:AddLine("You have no auctions", 1, 1, 1)
		GameTooltip:Show()
		return
	end
	if cell.key == "value" then
		GameTooltip:AddLine("Total value", 1, 1, 1)
		Line("Auctions on sale", tostring(t.count))
		Line("Buyout total", ns.Money(t.buyout))
		Line(("AH cut (%d%%)"):format(math.floor(P.Cut() * 100 + 0.5)), "-" .. ns.Money(t.buyout - t.net))
		Line("You get", ns.Money(t.net))
		GameTooltip:AddLine("If every auction sells at its price.", 0.6, 0.6, 0.6, true)
		if #t.soon > 0 then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine("Ending within 1 hour", Gold())
			local rr, rg, rb = RED_FONT_COLOR:GetRGB()
			for _, a in ipairs(t.soon) do
				GameTooltip:AddDoubleLine(ItemName(a) .. (a.quantity > 1 and (" x" .. a.quantity) or ""), Short(a.timeLeft), 1, 1, 1, rr, rg, rb)
			end
		end
	else
		GameTooltip:AddLine("Incoming", 1, 1, 1)
		if #t.sold == 0 then
			GameTooltip:AddLine("Nothing sold is on its way.", 0.6, 0.6, 0.6, true)
		else
			GameTooltip:AddLine("Sold, the gold comes by mail.", 0.6, 0.6, 0.6, true)
			GameTooltip:AddLine(" ")
			for _, sale in ipairs(t.sold) do
				local a = sale.auction
				local when = a.timeLeft and (" " .. GREY_CODE .. "in " .. Short(a.timeLeft) .. "|r") or ""
				GameTooltip:AddDoubleLine(ItemName(a) .. (a.quantity > 1 and (" x" .. a.quantity) or ""), ns.Money(sale.net) .. when, 1, 1, 1, 1, 1, 1)
			end
			GameTooltip:AddLine(" ")
			Line("After the AH cut", ns.Money(t.incoming))
		end
	end
	GameTooltip:Show()
end

local function ResultTooltip(owner)
	TipBelow(owner)
	GameTooltip:AddLine("Undercuts", 1, 1, 1)
	if check.state == "running" then
		GameTooltip:AddLine(("Checking %d of %d versions"):format(math.min(check.index + 1, #check.keys), #check.keys), 0.6, 0.6, 0.6)
	elseif check.at then
		GameTooltip:AddLine("Checked " .. check.at, 0.6, 0.6, 0.6)
	end
	local under, fail = {}, {}
	for _, a in ipairs(auctions) do
		local verdict = Active(a) and O.Verdict(a)
		if verdict and verdict.st == "under" then under[#under + 1] = { a, verdict } elseif verdict and verdict.st == "retry" then fail[#fail + 1] = a end
	end
	if #under > 0 then
		GameTooltip:AddLine(" ")
		for _, u in ipairs(under) do
			GameTooltip:AddDoubleLine(ItemName(u[1]), u[2].text, 1, 1, 1, LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3])
		end
	end
	if #fail > 0 then
		GameTooltip:AddLine(" ")
		for _, a in ipairs(fail) do GameTooltip:AddDoubleLine(ItemName(a), "no answer", 1, 1, 1, 0.6, 0.6, 0.6) end
	end
	if #under == 0 and #fail == 0 and check.state == "done" then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("You are the cheapest on every item.", GREEN_FONT_COLOR:GetRGB())
	end
	GameTooltip:Show()
end

-- The button's tooltip: what a click does now (the mockup's "Cancel undercut" tooltip while it cancels).
local function ButtonTooltip(self)
	TipBelow(self)
	local left, skipped = Left()
	local grey = DISABLED_FONT_COLOR
	if check.state == "running" then
		GameTooltip:AddLine("Stop", 1, 1, 1)
		GameTooltip:AddLine("The rows checked so far keep their result.", 0.6, 0.6, 0.6, true)
	elseif cancel.state == "waiting" then
		GameTooltip:AddLine("Cancel undercut", 1, 1, 1)
		GameTooltip:AddLine("Waiting for the server to cancel " .. Coloured(cancel.target) .. ".", 1, 1, 1, true)
	elseif cancel.state == "recheck" then
		GameTooltip:AddLine("Cancel undercut", 1, 1, 1)
		GameTooltip:AddLine("Its price was checked over 2 minutes ago: checking " .. Coloured(cancel.target) .. " again first.", 1, 1, 1, true)
	elseif #left > 0 then
		local a = left[1]
		local verdict = O.Verdict(a)
		local each = (a.quantity > 1 or verdict.commodity) and " each" or ""
		-- 0.99.116 (the user: "..."): the verdict, the
		-- numbers in two columns, the cost in a few grey words, one hint line with Blizzard's mouse buttons.
		GameTooltip:AddLine("Cancel undercut", 1, 1, 1)
		Line("Next", Coloured(a))
		Line("Yours", ns.Money(verdict.mine) .. each)
		Line("Cheapest other", ns.Money(verdict.other) .. each .. " " .. LIGHT_RED_CODE .. verdict.text .. "|r")
		GameTooltip:AddLine("One per click: back by mail, the deposit lost", grey.r, grey.g, grey.b)
		local answer = answers[a.keyText]
		if answer and answer.time and GetTime() - answer.time > RECHECK_AGE then
			GameTooltip:AddLine("Checked over 2 min ago: a click checks it first", grey.r, grey.g, grey.b)
		end
		if #skipped > 0 then
			local names = {}
			for _, s in ipairs(skipped) do names[#names + 1] = Coloured(s) end
			Line("Skipped", table.concat(names, ", "))
			GameTooltip:AddLine("A bid: canceling costs more than the deposit", grey.r, grey.g, grey.b)
		end
		GameTooltip:AddLine(("%d to cancel%schecked %s"):format(#left, DOT, check.at or "?"), grey.r, grey.g, grey.b)
		local hint = ns.Auction.HINT_GREY
		GameTooltip:AddLine(ns.Auction.HintLine({ { "left", "cancel" }, { "right", "check every auction again" } }), hint, hint, hint)
	elseif #Keys() == 0 then
		GameTooltip:AddLine("Check undercuts", 1, 1, 1)
		GameTooltip:AddLine("You have no auctions to check.", 0.6, 0.6, 0.6, true)
	else
		GameTooltip:AddLine("Check undercuts", 1, 1, 1)
		GameTooltip:AddLine("Looks up the cheapest other seller of each auction you have on sale, one at a time. Then the button cancels the undercut ones, one per click.", 1, 1, 1, true)
		if #skipped > 0 then
			local names = {}
			for _, s in ipairs(skipped) do names[#names + 1] = Coloured(s) end
			GameTooltip:AddLine(" ")
			Line("Undercut, with a bid", table.concat(names, ", "))
			GameTooltip:AddLine("Canceling costs more than the deposit: not canceled.", grey.r, grey.g, grey.b, true)
		end
	end
	GameTooltip:Show()
end

local function ChipTooltip(slot)
	local a = slot.auction
	local verdict = O.Verdict(a)
	if not verdict then return end
	local answer = answers[a.keyText]
	ns.Auction.TipBeside(slot) -- right of the chip it covered the row's Buyout and time
	local name = ItemName(a)
	local each = (a.quantity > 1 or verdict.commodity) and " each" or ""
	local checked = answer and answer.at and ("Checked " .. answer.at)
	if verdict.st == "under" then
		GameTooltip:AddLine(("Undercut by %d%%"):format(verdict.pct), LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3])
		GameTooltip:AddLine(name, Gold())
		Line("Cheapest other", ns.Money(verdict.other) .. each)
		Line("Yours", ns.Money(verdict.mine) .. each)
		if verdict.underN > 0 then
			if verdict.commodity then Line("Listed under yours", verdict.underN .. " units")
			else Line("Auctions under yours", tostring(verdict.underN)) end
		end
	elseif verdict.st == "tied" then
		GameTooltip:AddLine("Tied", YELLOW_FONT_COLOR:GetRGB())
		GameTooltip:AddLine(name, Gold())
		GameTooltip:AddLine("Another seller has the same price.", 1, 1, 1, true)
		Line("Price", ns.Money(verdict.mine) .. each)
	elseif verdict.st == "lowest" then
		GameTooltip:AddLine("Lowest", GREEN_FONT_COLOR:GetRGB())
		GameTooltip:AddLine(name, Gold())
		if verdict.other then
			local above = math.floor((verdict.other - verdict.mine) / verdict.mine * 100 + 0.5)
			Line("Next other seller", ns.Money(verdict.other) .. each .. " " .. GREY_CODE .. "+" .. above .. "%|r")
		else
			GameTooltip:AddLine("No one else is selling it.", 1, 1, 1, true)
		end
	else
		GameTooltip:AddLine("No answer", 1, 1, 1)
		GameTooltip:AddLine(name, Gold())
		GameTooltip:AddLine("The AH did not answer in time", 0.6, 0.6, 0.6)
		local hint = ns.Auction.HINT_GREY
		if check.state == "running" then
			GameTooltip:AddLine("The running check tries it again", hint, hint, hint)
		else
			GameTooltip:AddLine(ns.Auction.HintLine({ { "left", "check again" } }), hint, hint, hint)
		end
		checked = nil
	end
	if checked then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(checked, 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

local function ChipText(st)
	if st == "lowest" then return GREEN_FONT_COLOR:GetRGB() end
	if st == "tied" then return YELLOW_FONT_COLOR:GetRGB() end
	if st == "under" then return LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3] end
	return RETRY_GREY, RETRY_GREY, RETRY_GREY
end

local function NewSlot(index)
	local slot = CreateFrame("Button", nil, layer)
	slot:SetSize(CHIP_W, CHIP_H)
	slot.fill = slot:CreateTexture(nil, "BACKGROUND")
	slot.fill:SetAllPoints()
	slot.text = slot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall2")
	slot.text:SetPoint("CENTER", 0, 0)
	slot.text:SetWordWrap(false)
	slot:RegisterForClicks("LeftButtonUp")
	slot:SetScript("OnEnter", Guard(function(self)
		if self.drawn == "retry" then self.text:SetTextColor(1, 1, 1) end
		ChipTooltip(self)
	end))
	slot:SetScript("OnLeave", Guard(function(self)
		if self.drawn == "retry" then self.text:SetTextColor(ChipText("retry")) end
		GameTooltip:Hide()
	end))
	slot:SetScript("OnClick", Guard(function(self)
		if self.drawn == "retry" and self.auction then
			GameTooltip:Hide()
			O.Retry(self.auction.keyText)
		end
	end))
	slots[index] = slot
	return slot
end

local function SetChipAlpha(slot, alpha)
	slot.fill:SetAlpha(alpha)
	slot.text:SetAlpha(alpha)
end

-- One slot for one auction. drawn: the verdict's st on show, or nil. animate: the slot showed this same auction
-- before (a scroll or a reused row is drawn at once).
local function DrawSlot(slot, a, animate)
	local verdict = O.Verdict(a)
	local want = verdict and verdict.st or nil
	local was = slot.drawn
	slot.auction = a
	if want == nil then
		Motion.Stop(slot, "chip")
		slot:Hide()
		slot.drawn = nil
		return
	end
	slot:Show()
	local fill = CHIP_FILL[want]
	slot.fill:SetColorTexture(fill[1], fill[2], fill[3], fill[4])
	slot.text:SetText(verdict.text)
	slot.text:SetTextColor(ChipText(want))
	slot:EnableMouse(true)
	-- Only Retry takes clicks; the others show their tooltip and let a click through to Blizzard's row (selecting it
	-- for Blizzard's own Cancel Auction).
	if slot.SetMouseClickEnabled then slot:SetMouseClickEnabled(want == "retry") end
	if not animate or was == want then
		if not animate then Motion.Stop(slot, "chip") SetChipAlpha(slot, 1) end
	elseif was == nil then
		-- A new chip fades in, 160 ms; one that changes (a re-check) changes in place.
		Animate(slot, "chip", 0.16, function(p) SetChipAlpha(slot, p) end)
	else
		Motion.Stop(slot, "chip")
		SetChipAlpha(slot, 1)
	end
	slot.drawn = want
end

-- The mark on the next auction's row. row: Blizzard's row of the auction (nil: not on show). It fades in at its row,
-- slides from the row it was on to the next one, fades out when none is left.
local function Mark(row, a)
	if not mark then return end
	local id = a and a.auctionID
	if row and id then
		local wasRow, wasID = mark.row, mark.auctionID
		local from = 0
		if wasRow and wasID ~= id and mark:IsShown() and mark.shownAlpha then
			local top, nowTop = wasRow:GetTop(), row:GetTop()
			if top and nowTop then from = top - nowTop end
		end
		mark.row, mark.auctionID = row, id
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", row, "TOPLEFT", MARK_LEFT, from)
		mark:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", MARK_RIGHT, from)
		local target = pointerOnButton and MARK_HOVER or MARK_ALPHA
		if not mark:IsShown() or not mark.shownAlpha then
			mark:Show()
			mark.shownAlpha = true
			mark.texture:SetAlpha(0)
			Animate(mark, "fade", 0.16, function(p) mark.texture:SetAlpha(target * p) end)
		elseif wasID ~= id and from ~= 0 then
			Animate(mark, "slide", 0.14, function(p)
				local y = from * (1 - p)
				mark:ClearAllPoints()
				mark:SetPoint("TOPLEFT", row, "TOPLEFT", MARK_LEFT, y)
				mark:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", MARK_RIGHT, y)
			end)
		end
		return
	end
	if mark:IsShown() and mark.shownAlpha then
		mark.shownAlpha = nil
		local from = mark.texture:GetAlpha()
		Animate(mark, "fade", 0.1, function(p) mark.texture:SetAlpha(from * (1 - p)) end, function()
			if not mark.shownAlpha then mark:Hide() mark.row, mark.auctionID = nil, nil end
		end, EaseIn)
	end
end

-- Blizzard's visible rows of the All Auctions list (its ScrollBox's ScrollTarget children that show an auction), each
-- given a slot anchored to it. Rows half out of the list's view get none (our chips are not clipped by its ScrollBox).
local rowBuffer = {}
local function Rows(...)
	local n = select("#", ...)
	for i = 1, n do rowBuffer[i] = select(i, ...) end
	for i = n + 1, #rowBuffer do rowBuffer[i] = nil end
	return n
end

local function Sync()
	if not layer or not layer:IsShown() then return end
	local list = Child(Page(), "AllAuctionsList")
	local scroll = list and Child(list, "ScrollBox")
	local target = scroll and Child(scroll, "ScrollTarget")
	local n = target and Rows(target:GetChildren()) or 0
	local top, bottom = scroll and scroll:GetTop(), scroll and scroll:GetBottom()
	local nextAuction = Left()[1]
	local markRow
	local used = 0
	for i = 1, n do
		local row = rowBuffer[i]
		local data = type(row) == "table" and row.IsShown and row:IsShown() and rawget(row, "rowData")
		local a = data and Record(data)
		if a and Active(a) then
			local rowTop, rowBottom = row:GetTop(), row:GetBottom()
			local mid = rowTop and rowBottom and (rowTop + rowBottom) / 2
			if not (mid and top and bottom) or (mid <= top and mid >= bottom) then
				if nextAuction and a.auctionID == nextAuction.auctionID then markRow = row end
				-- A row with a bid shows Blizzard's bid in this column: no chip there.
				if a.bid == nil then
					used = used + 1
					local slot = slots[used] or NewSlot(used)
					if slot.row ~= row then
						slot.row = row
						slot:ClearAllPoints()
						slot:SetPoint("RIGHT", row, "RIGHT", -CHIP_FROM_RIGHT, 0)
					end
					local same = slot.auction ~= nil and slot.auction.auctionID == a.auctionID
					DrawSlot(slot, a, same)
				end
			end
		end
	end
	for i = used + 1, #slots do
		local slot = slots[i]
		slot.row, slot.auction, slot.drawn = nil, nil, nil
		Motion.Stop(slot, "chip")
		slot:Hide()
	end
	Mark(markRow, markRow and nextAuction)
	O.usedSlots = used -- docs/harness/ahowned.lua
end
O.Sync = Sync

-- While chips show: Blizzard's rows re-read every SYNC s (they scroll and are reused without an event of theirs we
-- may hook).
local chipTicker = 0
local LayerUpdate = Guard(function(_, elapsed)
	chipTicker = chipTicker + elapsed
	if chipTicker < SYNC then return end
	chipTicker = 0
	Sync()
end)

local function Fit(cell)
	local labelW = cell.label:GetUnboundedStringWidth()
	local valueW = cell.value:GetUnboundedStringWidth()
	labelW = type(labelW) == "number" and math.ceil(labelW) or 70
	valueW = type(valueW) == "number" and math.ceil(valueW) or 60
	cell.value:ClearAllPoints()
	cell.value:SetPoint("LEFT", cell, "LEFT", labelW + LABEL_GAP, 0)
	cell:SetWidth(labelW + LABEL_GAP + valueW)
end

local function SetValue(cell, text, grey)
	cell.value:SetText(text)
	if grey then cell.value:SetTextColor(DISABLED_FONT_COLOR:GetRGB()) else cell.value:SetTextColor(1, 1, 1) end
	Fit(cell)
end

-- The line's spinner (running, a re-check) and the button's (a cancel waits): fade in 120 ms, out 100 ms.
local function SetSpin(frame, on)
	if on and not frame:IsShown() then
		frame:SetAlpha(0)
		frame:Show()
		Animate(frame, "fade", 0.12, function(p) frame:SetAlpha(p) end)
	elseif not on and frame:IsShown() and not leaving[frame] then
		leaving[frame] = true
		Animate(frame, "fade", 0.1, function(p) frame:SetAlpha(1 - p) end, function()
			leaving[frame] = nil
			frame:Hide()
			frame:SetAlpha(1)
		end, EaseIn)
	elseif on then
		leaving[frame] = nil
		Motion.Stop(frame, "fade")
		frame:SetAlpha(1)
	end
end

-- Everything ours, drawn from the data: the bottom bar, the button, the result line, the chips and the mark.
function Update()
	if not host then return end
	local t = O.Totals()
	local none = #auctions == 0
	SetValue(cells.value, (none or t.count == 0) and "None" or ns.Money(t.buyout), none or t.count == 0)
	SetValue(cells.incoming, (none or #t.sold == 0) and "None" or ns.Money(t.incoming), none or #t.sold == 0)
	local running = check.state == "running"
	local left = Left()
	local busy = cancel.state ~= nil
	if running then
		button:SetText("Stop")
		button:SetEnabled(true)
	elseif #left > 0 or busy then
		button:SetText(("Cancel undercut (%d)"):format(#left))
		button:SetEnabled(not busy)
	else
		button:SetText("Check undercuts")
		button:SetEnabled(#Keys() > 0)
	end
	buttonCancels = (#left > 0 or busy) and not running or nil
	button:SetShown(mode == "all")
	SetSpin(spinner, cancel.state == "waiting")
	local text = O.ResultText()
	result.text:SetText(text)
	local width = result.text:GetUnboundedStringWidth()
	width = math.min(RESULT_MAX, type(width) == "number" and math.ceil(width) + 2 or 0)
	result:SetWidth(math.max(40, width))
	result:SetShown(text ~= "" and mode ~= "hidden")
	SetSpin(lineSpinner, text ~= "" and mode ~= "hidden" and (running or cancel.state == "recheck"))
	-- The chips: re-read while they can change (a check ran this visit); before the first check there are none, and
	-- no OnUpdate runs.
	local chips = mode == "all" and check.state ~= "idle"
	layer:SetShown(chips)
	layer:SetScript("OnUpdate", chips and LayerUpdate or nil)
	if chips then Sync() end
	if GameTooltip:IsOwned(button) then ButtonTooltip(button) end
	if GameTooltip:IsOwned(result) then ResultTooltip(result) end
end
O.Update = function() if Update then Update() end end

-- The line arrives from the button's side: fade in and 6 units to the left, 200 ms (once; later only its text).
function ArriveResult()
	arrived = true
	if not result then return end
	Animate(result, "arrive", 0.2, function(p)
		result:SetAlpha(p)
		result:SetPoint("RIGHT", AuctionHouseFrame, "TOPLEFT", RESULT_RIGHT + 6 * (1 - p), -RESULT_MID)
	end)
end

local function OnEvent(_, event, ...)
	if event == "OWNED_AUCTIONS_UPDATED" then
		ReadOwned()
		-- The auction a cancel waits on is gone from the list: canceled.
		if cancel.state == "waiting" and cancel.target then
			local still = false
			for _, a in ipairs(auctions) do if a.auctionID == cancel.target.auctionID then still = true break end end
			if not still then Canceled(cancel.target.auctionID) end
		end
		if Outdated() then O.Stop() O.Reset() return end
		Update()
	elseif event == "AUCTION_CANCELED" then
		Canceled(Plain((...), "number"))
		Update()
	end
end

-- The page's view changed (or ours did): show what belongs, listen while it shows, go on with a paused check.
local Refresh
local function HookOnce(frame)
	if not frame or hooked[frame] then return end
	hooked[frame] = true
	frame:HookScript("OnShow", function() O.Refresh() end) -- O.Refresh is guarded: an error stays ours
	frame:HookScript("OnHide", function() O.Refresh() end)
end

function Refresh()
	if not host then return end
	local page = Page()
	if type(page) == "table" and page.HookScript then
		HookOnce(page)
		HookOnce(Child(page, "CancelAuctionButton"))
		HookOnce(Child(page, "ItemDisplay"))
		HookOnce(Child(page, "AllAuctionsList"))
	end
	local was = mode
	mode = Mode()
	host:SetShown(mode ~= "hidden")
	if mode ~= "hidden" then
		host:RegisterEvent("OWNED_AUCTIONS_UPDATED")
		if was == "hidden" then
			ReadOwned()
			if Outdated() then O.Stop() O.Reset() end
		end
	else
		host:UnregisterEvent("OWNED_AUCTIONS_UPDATED")
	end
	-- Above Blizzard's list and its rows (their cells sit a few levels over the list), counted from the list's own
	-- level (rulebook "Frame levels"); the chips above the rest of ours.
	local list = Child(page, "AllAuctionsList")
	local base = list or (type(page) == "table" and page.GetFrameLevel and page)
	if base then
		host:SetFrameLevel(base:GetFrameLevel() + 10)
		layer:SetFrameLevel(host:GetFrameLevel() + 4)
	end
	Update()
	Next()
end
O.Refresh = Guard(function() if Refresh then Refresh() end end)

-- A bottom-bar cell: the gold label, 8, the money.
local function Cell(key, label)
	local cell = CreateFrame("Frame", nil, host)
	cell:SetHeight(18)
	cell:EnableMouse(true)
	cell.key = key
	cell.label = cell:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	cell.label:SetPoint("LEFT", 0, 0)
	cell.label:SetText(label)
	cell.value = cell:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
	cell.value:SetJustifyH("LEFT")
	cell.value:SetWordWrap(false)
	cell:SetScript("OnEnter", Guard(function(self)
		self.label:SetTextColor(1, 1, 1)
		ValueTooltip(self)
	end))
	cell:SetScript("OnLeave", function(self)
		self.label:SetTextColor(Gold())
		GameTooltip:Hide()
	end)
	cells[key] = cell
	Fit(cell)
	return cell
end

local function SetMarkHover(on)
	pointerOnButton = on
	if not (mark and mark:IsShown() and mark.shownAlpha) then return end
	local from, to = mark.texture:GetAlpha(), on and MARK_HOVER or MARK_ALPHA
	Animate(mark, "fade", 0.12, function(p) mark.texture:SetAlpha(from + (to - from) * p) end)
end

local function Build()
	local page = Page()
	if host or type(page) ~= "table" then return end
	host = CreateFrame("Frame", nil, page)
	host:SetAllPoints(AuctionHouseFrame)
	host:SetScript("OnEvent", Guard(OnEvent))
	O.host = host
	-- The bottom bar: Total value, then Incoming 24 to its right.
	local value = Cell("value", "Total value")
	value:SetPoint("LEFT", AuctionHouseFrame, "BOTTOMLEFT", SUMMARY_X, AH_HEIGHT - SUMMARY_MID)
	local incoming = Cell("incoming", "Incoming")
	incoming:SetPoint("LEFT", value, "RIGHT", CELL_GAP, 0)
	button = CreateFrame("Button", nil, host, "UIPanelButtonTemplate")
	button:SetSize(BUTTON_W, BUTTON_H)
	button:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", BUTTON_X, -BUTTON_Y)
	button:SetText("Check undercuts")
	button:SetMotionScriptsWhileDisabled(true) -- a greyed button says why
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", Guard(function(_, mouse)
		-- Right-click while results show: a fresh check (not while one runs or a cancel waits).
		if mouse == "RightButton" then
			if check.state ~= "running" and not cancel.state then O.Start() end
			return
		end
		if check.state == "running" then O.Stop()
		elseif buttonCancels then O.CancelNext()
		else O.Start() end
	end))
	button:SetScript("OnEnter", Guard(function(self) SetMarkHover(true) ButtonTooltip(self) end))
	button:SetScript("OnLeave", function() SetMarkHover(false) GameTooltip:Hide() end)
	-- Waiting for the server: Blizzard's spinner on the disabled button.
	spinner = CreateFrame("Frame", nil, button, "SpinnerTemplate")
	spinner:SetSize(16, 16)
	spinner:SetPoint("CENTER")
	spinner:SetFrameLevel(button:GetFrameLevel() + 2)
	spinner:Hide()
	result = CreateFrame("Frame", nil, host)
	result:SetSize(RESULT_MAX, RESULT_H)
	result:SetPoint("RIGHT", AuctionHouseFrame, "TOPLEFT", RESULT_RIGHT, -RESULT_MID)
	result:EnableMouse(true)
	-- Right-aligned at x 606, as wide as its text up to RESULT_MAX (then cut): it never reaches Blizzard's tabs.
	result.text = result:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	result.text:SetPoint("RIGHT")
	result.text:SetPoint("LEFT")
	result.text:SetJustifyH("RIGHT")
	result.text:SetWordWrap(false)
	result:SetScript("OnEnter", Guard(ResultTooltip))
	result:SetScript("OnLeave", function() GameTooltip:Hide() end)
	result:Hide()
	lineSpinner = CreateFrame("Frame", nil, result, "SpinnerTemplate")
	lineSpinner:SetSize(16, 16)
	lineSpinner:SetPoint("RIGHT", result.text, "LEFT", -6, 0)
	lineSpinner:Hide()
	layer = CreateFrame("Frame", nil, host)
	layer:SetAllPoints(host)
	layer:Hide()
	-- The mark: Blizzard's row-select art, light red, added over the row (under the chips).
	mark = CreateFrame("Frame", nil, layer)
	mark:SetFrameLevel(layer:GetFrameLevel())
	mark.texture = mark:CreateTexture(nil, "OVERLAY")
	mark.texture:SetAllPoints()
	mark.texture:SetAtlas("auctionhouse-ui-row-select")
	mark.texture:SetVertexColor(1, 0.45, 0.4)
	mark.texture:SetBlendMode("ADD")
	mark:Hide()
	if ns.AuctionTabs then
		-- Our own tabs lie over Blizzard's page without a display mode change (Tabs.lua): ours steps aside with them.
		hooksecurefunc(ns.AuctionTabs, "Select", Guard(function() Refresh() end)) -- our own table, not Blizzard's
		hooksecurefunc(ns.AuctionTabs, "Leave", Guard(function() Refresh() end))
		ns.AuctionTabs.OnDisplayMode(Guard(function()
			Refresh()
			C_Timer.After(0, O.Refresh) -- after Tabs.lua's own listener has handed the window back
		end))
	end
	-- Closing the AH forgets the check: the next visit starts from Check undercuts (review 0.99.111: results stayed
	-- until a /reload).
	AuctionHouseFrame:HookScript("OnHide", Guard(function()
		O.Stop()
		O.Reset()
		Refresh()
	end))
	ReadOwned()
end

-- The switch (auctionsTab): built the first time it is on with the Auction House loaded (AuctionHouse.lua runs this
-- at every settings change and when Blizzard_AuctionHouseUI loads). Off: the check stops and everything hides.
local function Apply()
	if On() and AuctionHouseFrame then Build() end
	if not host then return end
	if not On() then
		O.Stop()
		if cancel.state then cancel.state, cancel.target = nil, nil end
		host:UnregisterEvent("AUCTION_CANCELED")
	end
	Refresh()
end
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = Apply

-- Read only, for docs/harness/ahowned.lua and ahundercut.lua.
function O.Widgets()
	return { host = host, cells = cells, button = button, spinner = spinner, result = result, lineSpinner = lineSpinner,
		layer = layer, slots = slots, mark = mark }
end
-- The layout in AH units (docs/harness/ahundercut.lua checks it against Blizzard's tab rule).
O.Layout = { buttonX = BUTTON_X, buttonY = BUTTON_Y, buttonW = BUTTON_W, buttonH = BUTTON_H, resultRight = RESULT_RIGHT,
	resultMid = RESULT_MID, resultMax = RESULT_MAX, summaryX = SUMMARY_X, summaryMid = SUMMARY_MID, chipW = CHIP_W,
	chipFromRight = CHIP_FROM_RIGHT, recheckAge = RECHECK_AGE, cancelWait = CANCEL_WAIT }

-- /spookie probe auctions: the owned auctions as the client gives them (the unverified readings above: per unit or
-- the stack, a sold row's amount before or after the cut, each auction's key).
ns.Slash.Probe("auctions", function()
	if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then ns.Print("auctions: open the Auction House's Auctions tab first") return end
	local list = ReadOwned()
	ns.Print(("auctions: %d owned, full results %s, AH cut used %d%%"):format(#list,
		tostring(ns.Call(C_AuctionHouse.HasFullOwnedAuctionResults)), math.floor(P.Cut() * 100 + 0.5)))
	for i, a in ipairs(list) do
		if i > 20 then ns.Print("auctions: ... " .. (#list - 20) .. " more") break end
		ns.Print(("auctions: %s %s x%d, key %s, buyoutAmount %s, bidAmount %s, cancel cost %s, timeLeftSeconds %s"):format(a.sold and "SOLD" or "active",
			ItemName(a), a.quantity, a.keyText, tostring(a.buyout), tostring(a.bid),
			a.sold and "-" or tostring(a.auctionID and ns.Call(C_AuctionHouse.GetCancelCost, a.auctionID)), tostring(a.timeLeft)))
	end
	local t = O.Totals(list)
	ns.Print(("auctions: total value %s, incoming %s (compare with the mail's amounts)"):format(ns.Money(t.buyout), ns.Money(t.incoming)))
end, "your auctions as the client reports them: buyout per unit or per stack, a sold row's amount, each auction's item key (the Auctions tab)")
