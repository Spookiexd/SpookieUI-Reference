-- Selling by category (parts 2-3; the popup as a list: docs/mockups/ah-sell-v4.html and ah-sell-v4-*.png).
--   Strip: nine bag-style slots in the empty band at the top of Blizzard's Sell page, one per category (Bags.lua),
--     lit with the number of different items in it. Blizzard's page itself is left alone.
--   Popup: to the right of the AH window (the user's pick), 460 wide, Blizzard's AH list look: one 22-high row per
--     item - a check box (ticked: posted by Create), the icon, "Name xN" in its quality colour with an outlined tag
--     for Always sell or Keep, the price each (two money units at most, its own right-aligned column) and the Price
--     check chip (v5, ah-sell-v5.html: Good, -N% in yellow / orange / light red, Vendor, Nobody else, Old (date),
--     No history, No price, Not checked, Checking...; the sentence is in the tooltip). Each item has a state, chosen
--     from a right-click menu on its row and kept per itemID (db.sellStates; the user, 2026-10-04: "..."): Auto (the default: price-checked on every visit, ticked at Good price, A bit low, no history or the
--     scan's price; unticked at Low, Far under normal or when a vendor pays more), Always sell (ticked whatever the
--     verdict, still checked and shown) and Keep (never listed, never checked: the row stays, dimmed, tagged Keep,
--     reading Not checked). A left click ticks or unticks a row for this window only. A row with no price takes no
--     tick. Under the pointer a small arrow at the row's right end checks the live price again (Blizzard's spinner in
--     its place meanwhile); Re-check prices (Blizzard's square refresh button in the header) does it for every row not
--     kept. Prices found in the last LIVE_MAX_AGE s (2 minutes: the AH is busy) are reused when the popup opens, older
--     ones are searched again. Ten rows show. Header: "N of M will be posted".
--     Footer: "You get about" (its tooltip: sale price, the AH cut, what you get, the deposit); [Create N Auctions].
--   Queue: the same list, only what is posted. One press (the button, or Space while it shows) posts one entry: a
--     commodity's whole quantity in one PostCommodity, identical items together through PostItem's multisell. The
--     game needs a press per auction; the button waits for the server's throttle between posts.
local _, ns = ...

local P, Bags, Motion = ns.AuctionPrices, ns.AuctionBags, ns.Motion
local Guard = ns.Guard("auction")
local ShowWarningNote -- the note under Blizzard's post warning (below the queue's events)

local SLOT, GAP = 32, 5
-- The popup's geometry (ah-sell-v4.html): the inset at y 62 holds the column headers (22) and the rows (22 each) from
-- y 86; as many rows show as the Auction House window's height holds (MaxRows, below), more scroll. Rows are 436
-- wide, 424 beside the scroll bar.
local WIDTH, ROW, MIN_ROWS, LIST_Y, HEAD = 460, 22, 10, 62, 22
local FOOT = 4 + 10 + 22 + 12 -- under the rows: the inset's bottom, the gap, the footer's buttons and the margin
local LIST_TOP = LIST_Y + HEAD + 2
local ROW_W, ROW_W_SCROLL = 436, 424
-- The Price each column: 66 wide, wider (leftward, the names give way) when a price needs it, never over the verdicts.
local EACH_MIN, EACH_MAX, EACH_GAP = 66, 140, 6
-- The Price check chip (ah-sell-v5.html, 2026-10-05: "a long red text you can't even read"): a short word on a tint of
-- its colour, 14 high, 4 padding, never cut off. Blizzard's green / yellow / orange font colours; the far-under chip
-- uses a light red, as RED_FONT_COLOR on the dark inset could not be read. muted: grey text, no tint.
local CHIP_H, CHIP_PAD = 14, 4
local LIGHT_RED = { 1, 0.45, 0.4 }
local CHIPS = {
	good = { fill = { 0.1, 1, 0.1, 0.14 } },
	bitlow = { fill = { 1, 1, 0, 0.13 } },
	verylow = { fill = { 1, 0.5, 0.25, 0.17 } },
	waylow = { fill = { 1, 0.19, 0.13, 0.22 } },
	neutral = { fill = { 1, 1, 1, 0.09 } },
	muted = {},
}
local function ChipText(kind)
	if kind == "good" then return GREEN_FONT_COLOR:GetRGB() end
	if kind == "bitlow" then return YELLOW_FONT_COLOR:GetRGB() end
	if kind == "verylow" then return ORANGE_FONT_COLOR:GetRGB() end
	if kind == "waylow" then return LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3] end
	if kind == "neutral" then return 0.91, 0.91, 0.91 end
	return DISABLED_FONT_COLOR:GetRGB()
end
local TIMES, MINUS = "\195\151", "-" -- U+00D7 (Latin-1, in Friz); a plain hyphen, U+2212 may be missing from the fonts
local GREY = "|cff808080"
local READY_TEX, NOT_READY_TEX = "Interface\\RaidFrame\\ReadyCheck-Ready", "Interface\\RaidFrame\\ReadyCheck-NotReady"

local strip, popup, list, postButton
local rows = {} -- the list's row buttons, reused: bag rows (row.item) and queue rows (row.entry)
local categoryItems = {} -- categoryID -> items (Bags.Read)
local current -- { category, label, items = { item... }, deadline } while the popup is open
local queue -- { entries, index, posted, value, net, deposit, pending, built } while posting
local TurnsOn, Toggle, FillList, Again, RecheckAll -- defined below (what a click does to a row, the list, re-checks)

-- An item's state (right-click menu): "auto" (nil in the saved table), "always" or "keep". The old Keep list (an
-- unticked row stayed off for good, 0.34.1-0.49) is moved to Auto once, so those items are checked again (the user,
-- 2026-10-04: everything read Off and was never re-checked).
local STATES = { auto = "Auto", always = "Always sell", keep = "Keep" }
local TAGS = { always = "Always sell", keep = "Keep" } -- the outlined tag after a row's name (Auto has none)
local function DB() return ns.Auction.db end
local function States()
	local db = DB()
	if type(db.sellStates) ~= "table" then db.sellStates = {} end
	if type(db.keepList) == "table" and next(db.keepList) then db.keepList = {} end -- migrated: Auto
	return db.sellStates
end
local function StateOf(itemID) local state = States()[itemID] return STATES[state] and state or "auto" end

-- How many of an item one Create posts: all of them, or the number picked in the row's right-click menu and kept per
-- itemID (db.sellCounts). The user, 2026-12-10: eight of one Darkmoon card in the bags, one or two at a time on the
-- Auction House - the deposit, and a price that moves. item.have is what the bags hold, item.count what goes up.
local COUNT_CHOICES = { 1, 2, 3, 5, 10, 20 }
local function Counts()
	local db = DB()
	if type(db.sellCounts) ~= "table" then db.sellCounts = {} end
	return db.sellCounts
end
local function Limit(item, have)
	item.have = have or item.have or item.count
	local limit = tonumber(Counts()[item.itemID])
	item.count = (limit and limit >= 1) and math.min(item.have, math.floor(limit)) or item.have
end

-- Money as the game writes it, never below zero.
local function Coins(copper) return ns.Money(math.max(0, copper)) end
-- The list's money (the Each column, the total): two units at most, the rest rounded off (P.CompactCopper).
local function CompactMoney(copper) return GetMoneyString(P.CompactCopper(copper), true) end
local function ItemName(item) return C_Item.GetItemInfo(item.link or item.itemID) or ("item " .. item.itemID) end
local function EaseIn(t) return t * t * t end

-- Motion of the list (docs/DESIGN.md): Motion.Run, which jumps to the end with Reduce motion; in combat too.
local function Animate(owner, slot, duration, delay, step, done, ease)
	if InCombatLockdown() then
		Motion.Stop(owner, slot)
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, delay, step, done, ease)
end

--------------------------------------------------------------------------------
-- Pricing an item: last scan now, the live lowest listing when its search answers.
--------------------------------------------------------------------------------

local function Undercut(live)
	local how = DB().undercut
	if how == "match" then return 0 end
	if how == "percent" then return math.max(1, math.floor(live * 0.01)) end
	return 1
end

local function Deposit(item, price)
	local ok, deposit
	if item.commodity then
		ok, deposit = pcall(C_AuctionHouse.CalculateCommodityDeposit, item.itemID, DB().duration, item.count)
	else
		ok, deposit = pcall(C_AuctionHouse.CalculateItemDeposit, item.locations[1], DB().duration, item.count)
	end
	return ok and deposit or 0
end

-- Gear (sold one per auction) is priced by the cheapest auction of ANY version of it - what Blizzard's own list beside
-- the popup shows (the user, 2026-11-06: a Grunt Axe "..." read 30g, from one Tiger listed once, while
-- Grunt Axes sold at 17-21s; its exact-version search and the key-by-key searches behind it took minutes). Live: one
-- browse answers it (Live.lua opts.cheapest). Scan: the cheapest version in the newest scan that saw the item
-- (ns.Auction.CheapestVersion), looked up once per item.
local function ByCheapest(item)
	-- known to stack to 1 only: an item not loaded yet reads commodity false (Bags.lua IsCommodity) and stays on the
	-- plain search, which tells (Check)
	return item.commodity == false and ns.AuctionScan.IsStackable(item.itemID) == false
end

local function ScanKey(item)
	if not ByCheapest(item) then return item.key end
	if item.cheapestKey == nil then item.cheapestKey = ns.Auction.CheapestVersion(item.itemID) or false end
	return item.cheapestKey or item.key
end

local SINGLE_UNDERCUT_FROM = 10000 -- copper: without copper prices, a single item from a gold up goes one silver under
local function Price(item)
	local entry = ns.Auction.Entry(ScanKey(item))
	item.normal = entry and (entry.normal or P.Normal(entry))
	-- The fall-back is the scan's market price, not its lowest listing (0.77.6 stores both): an old scan's lowest may be
	-- one cheap unit long sold, the market price (cheapest 15%, at most 200 units) is what the item went for. The
	-- normal price is of the same formula (P.Normal uses P.Days).
	local scan = entry and entry.price
	-- The undercut applies to a scan price too (the user, 2026-10-01: a 9s scan price posted at 9s, not 8s 99c).
	local base = item.live or scan
	local undercut = base and Undercut(base) or 0
	item.price = P.PostPrice(item.live, scan, undercut)
	-- Gear and other single items post in whole silver (Blizzard_AuctionHouseSellFrame.lua:427, "AH prices must be in
	-- silver increments"). 2026-10-01 in game: every item at 8s 99c failed with "Internal auction error". An undercut
	-- under a silver cannot be made there, so the item matches the lowest price (the user's choice, 2026-10-01: not a
	-- whole silver under it); a larger undercut (a percent of a big price) is kept, in whole silver. Commodities keep
	-- their copper (Forever lists them at 23c).
	-- 0.99.467: single items take a copper price like everything else (ns.Auction.SingleCopper: Blizzard's own list
	-- showed them a copper apart) - never under a silver. Where the house refuses copper on them (the beta did; noted
	-- by Fail below), whole silver: from a gold up one silver under the lowest, under a gold the lowest matched.
	item.matched = nil
	if item.price and base and not item.commodity then
		if ns.Auction.SingleCopper() then
			item.price = math.max(COPPER_PER_SILVER, item.price)
		else
			local step = undercut > 0 and undercut < COPPER_PER_SILVER and base >= SINGLE_UNDERCUT_FROM
			local target = step and base - COPPER_PER_SILVER or (undercut < COPPER_PER_SILVER and base or base - undercut)
			item.price = math.max(COPPER_PER_SILVER, math.floor(target / COPPER_PER_SILVER) * COPPER_PER_SILVER)
			item.matched = undercut > 0 and undercut < COPPER_PER_SILVER and not step or nil
		end
	end
	-- Where the price came from (0.33 in game: a silent fall-back to an old scan posted at yesterday's price). Once the
	-- live search has answered or failed, a price from a scan older than today, or none at all, is stale. A scan price
	-- is stale too, today's or not, when the live search failed or never answered (audit 0.34: a failed check was
	-- invisible behind today's scan). The verdict says which: "Nobody else lists it" or "Old price (date)".
	item.source = item.live and "live" or (scan and "scan") or nil
	item.scanDay = entry and entry.day
	local unanswered = item.checked == "failed" or (item.overdue and not item.checked)
	item.stale = (item.checked or item.overdue) and (not item.price or (item.source == "scan"
		and (unanswered or (item.scanDay or 0) < P.Day(GetServerTime()))))
	-- An item not loaded yet answers no vendor price: priced again when its info arrives (Sell's item frame below).
	local vendor = select(11, C_Item.GetItemInfo(item.itemID))
	item.vendor, item.vendorUnknown = vendor or 0, vendor == nil or nil
	item.deposit = item.price and Deposit(item, item.price) or 0
	item.state = P.SlotState(item.price, item.count, item.vendor, item.normal, DB().lowPercent / 100, P.Cut(), item.deposit)
	-- The selection: Keep never; a click this window (item.pick, true or false) over everything else; Always sell
	-- whenever there is a price; Auto when the price is worth it ("ready": not Low, not Far under normal, not a vendor
	-- pays more - a live price that makes the vendor the better buyer takes the item out, review 0.32).
	item.mode = StateOf(item.itemID)
	item.keep = item.mode == "keep" or nil
	item.off = item.keep -- the row steps back and reads Keep
	if item.keep then
		item.selected = false
	elseif item.pick ~= nil then
		item.selected = item.pick and item.price ~= nil
	elseif item.mode == "always" then
		item.selected = item.price ~= nil
	else
		item.selected = item.state == "ready"
	end
end

--------------------------------------------------------------------------------
-- The list: one row per item
--------------------------------------------------------------------------------

-- The footer's sums over the selected rows: sale (price x count), you get (after the cut), deposit. item.price is the
-- posted price (whole silver for gear, Price()), so the total adds what the queue will post. auctions: what Create
-- makes - one per gear piece (PostItem's multisell lists each copy alone), one per commodity row.
local function Summary()
	local s = { selected = 0, auctions = 0, sale = 0, net = 0, deposit = 0, checked = 0 }
	for _, item in ipairs(current.items) do
		if item.checked or item.overdue or item.keep then s.checked = s.checked + 1 end -- a kept item is never checked
		if item.selected and item.price then
			s.selected = s.selected + 1
			s.auctions = s.auctions + (item.commodity and 1 or item.count)
			s.sale = s.sale + item.price * item.count
			s.net = s.net + P.NetAfterFees(item.price, item.count, 0, P.Cut())
			s.deposit = s.deposit + item.deposit
		end
	end
	return s
end

local function ScanDate(day)
	return (date("!%d %b", P.EPOCH + day * 86400):gsub("^0", ""))
end

-- A row takes a left click when there is something to tick: a price, and not kept (Keep is changed in the menu).
local function Clickable(item)
	return not item.keep and item.price ~= nil
end

-- The row's Price check chip, the most important first (ah-sell-v5.html verdict()): Keep (not checked) > Checking >
-- No price > Vendor > Old (date) > Nobody else > against the normal price (P.PriceVerdict: -N% in three colours, Good)
-- > No history. Text, then the chip's kind (CHIPS); the full sentence is the tooltip's (Sentence below).
local function Verdict(item, spinning)
	if item.keep then return "Not checked", "muted" end
	if spinning or item.rechecking or not (item.checked or item.overdue) then return "Checking...", "muted" end
	if not item.price then return "No price", "muted" end
	if item.state == "vendor" then return "Vendor", "waylow" end
	if item.source == "scan" then
		-- The search answered with nothing of anyone else's: today's scan or older, the price is the scan's.
		if item.checked == "answered" then return "Nobody else", "neutral" end
		return ("Old (%s)"):format(ScanDate(item.scanDay or 0)), "neutral"
	end
	local kind, below = P.PriceVerdict(item.price, item.normal, DB().lowPercent / 100)
	if kind == "good" then return "Good", "good" end
	if kind == "nohistory" then return "No history", "neutral" end
	return ("%s%d%%"):format(MINUS, below), kind
end

-- Tooltips open to the popup's left, level with what they explain (ah-sell-v4-hover.png): never off the screen on
-- the right, never over the list.
local function TipLeft(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local top, popupTop = owner:GetTop(), popup:GetTop()
	GameTooltip:SetPoint("TOPRIGHT", popup, "TOPLEFT", 2, (top and popupTop) and (top - popupTop + 2) or 0)
end

-- The row's tooltip (0.99.116, the user 2026-11-15 on the Gigantic War Axe's: "..."): built around the one decision - post it or not.
--   1  the item's name (and the count), in its quality colour;
--   2  the verdict: what Create does with the row now, in the verdict's colour (Posts / Not posted / Vendor it /
--      Kept / Checking / No price);
--   3  why, in a few words, small and grey or in the chip's colour (a vendor: what the AH would net; the chip in words;
--      which scan the price is from);
--   4  the numbers, label left and money right, always in this order: Lowest now, Normal;
--   5  how it got ticked, where it lies (Blizzard's sell slot, locked), grey;
--   6  one grey line of what the mouse does, with Blizzard's mouse-button art (AuctionHouse.lua HintLine).
-- The row already shows the price each and the chip; the sentences of 0.77-0.99.115 are cut to their facts.
local TIP_GREY = 0.6

-- Line 2: text, r, g, b.
local function Lead(item, spinning)
	if item.keep then return "Kept: not posted, not checked", TIP_GREY, TIP_GREY, TIP_GREY end
	if spinning or item.rechecking or not (item.checked or item.overdue) then return "Checking the price now...", TIP_GREY, TIP_GREY, TIP_GREY end
	if not item.price then return "No price: none listed, no scan", TIP_GREY, TIP_GREY, TIP_GREY end
	if item.selected then
		if item.count > 1 then return ("Posts %d at %s each"):format(item.count, Coins(item.price)), 1, 1, 1 end
		return "Posts at " .. Coins(item.price), 1, 1, 1
	end
	if item.state == "vendor" then
		local vendorAll = (item.vendor or 0) > 0 and Coins(item.vendor * item.count) or "?"
		return "Vendor it: " .. vendorAll, LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3]
	end
	return ("Not posted: %s%s"):format(Coins(item.price), item.count > 1 and " each" or ""), 0.8, 0.8, 0.8
end

-- Line 3, the reason: { text, r, g, b } or nil (Keep, Checking, No price: the lead says it).
local function Sentence(item, spinning)
	if item.keep or spinning or item.rechecking or not (item.checked or item.overdue) or not item.price then return nil end
	if item.state == "vendor" then
		-- (0.99.196: the deposit comes back on a sale, so the sale's money is after the cut only)
		local net = P.NetAfterFees(item.price, item.count, 0, P.Cut())
		return { ("AH would net %s if it sells"):format(Coins(math.max(0, net))), TIP_GREY, TIP_GREY, TIP_GREY }
	end
	if item.source == "scan" and item.checked == "answered" then
		return { "Nobody else lists it: scan of " .. ScanDate(item.scanDay or 0), TIP_GREY, TIP_GREY, TIP_GREY }
	end
	if item.source == "scan" then
		return { "No answer from the AH: scan of " .. ScanDate(item.scanDay or 0), TIP_GREY, TIP_GREY, TIP_GREY }
	end
	local kind, below = P.PriceVerdict(item.price, item.normal, DB().lowPercent / 100)
	if kind == "nohistory" then return { "No normal price yet (under 3 days)", TIP_GREY, TIP_GREY, TIP_GREY } end
	local text = ({ good = "Good: at or near normal", bitlow = ("A bit low: %d%% under normal"):format(below),
		verylow = ("Low: %d%% under normal"):format(below), waylow = ("Far under normal: %d%%"):format(below) })[kind]
	return { text, ChipText(kind) }
end

-- Line 5: how it got ticked against its chip, or how its price was made: { text, r, g, b } or nil.
local function Why(item, spinning)
	if item.keep or spinning or item.rechecking or not item.price then return nil end
	if item.selected and item.state ~= "ready" then
		if item.pick then return { "On by you, this time only", TIP_GREY, TIP_GREY, TIP_GREY } end
		if item.mode == "always" then return { "Always sell: ticked whatever the price", TIP_GREY, TIP_GREY, TIP_GREY } end
	end
	if item.matched then return { "Matches the lowest (gear: whole silver)", TIP_GREY, TIP_GREY, TIP_GREY } end
	return nil
end

-- A weapon or a piece of armour (the client's own item class, known without a server answer).
local WEAPON_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Weapon or 2
local ARMOR_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Armor or 4
local function Gear(item)
	local id = item and item.itemID
	if not id then return false end
	local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, id)
	return ok and (classID == WEAPON_CLASS or classID == ARMOR_CLASS) or false
end
ns.AuctionSellGear = Gear -- docs/harness

-- The row's tooltip (ah-sell-v5-hover.png): the name, the plain answer, the chip in words, the lowest and normal
-- price, why it is ticked, Blizzard's sell slot, and one muted line of controls. Blizzard's item tooltip with Shift
-- held (without SpookieUI's own "Auction House" and "Normal" lines: the row is marked, see AuctionHouse.lua) - and
-- always for gear (0.99.624, report 20261224-025723 over Sell Gear's Glyphed Boots: "..."): its stats first, then the verdict and the prices as before.
local function RowTooltip(row)
	local item = row.item
	if not item then return end
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	local grey = TIP_GREY
	TipLeft(row)
	-- A recipe's tooltip carries the whole crafted item and Blizzard's "Equipped" comparison, which covered the list
	-- (2026-10-03 in game): the full tooltip only with Shift.
	local gear = Gear(item)
	local full = gear or IsShiftKeyDown()
	if full then
		GameTooltip:SetHyperlink(item.link or ("item:" .. item.itemID))
		GameTooltip:AddLine(" ")
	else
		local name, _, quality = C_Item.GetItemInfo(item.link or item.itemID)
		local qr, qg, qb = 1, 1, 1
		if quality then qr, qg, qb = C_Item.GetItemQualityColor(quality) end
		GameTooltip:AddLine((name or ItemName(item)) .. (item.count > 1 and (" |cff999999" .. TIMES .. item.count .. "|r") or ""), qr, qg, qb)
	end
	local spinning = row.spinning
	-- A recipe (the user 2026-12-02: "..."): Blizzard's own
	-- requirement line, your characters and the recipe, then the verdict and one price each for the AH and a vendor.
	local PR = ns.Professions
	local recipe = not full and PR and PR.RecipeByItem and PR.RecipeByItem(item.itemID)
	if recipe then
		GameTooltip:AddLine(Lead(item, spinning))
		local info = PR.LineInfo and PR.LineInfo(recipe.line)
		local mine = PR.MyProfession and PR.MyProfession(recipe.line)
		local fmt = type(ITEM_MIN_SKILL) == "string" and ITEM_MIN_SKILL or "Requires %s (%d)"
		local ok = mine and (mine.skill or 0) >= (recipe.req or 0)
		local cr, cg, cb = 1, 1, 1
		if not ok then cr, cg, cb = RED_FONT_COLOR:GetRGB() end
		GameTooltip:AddLine(fmt:format(info and info.name or "?", recipe.req or 0), cr, cg, cb)
		local owners = PR.RecipeOwners and PR.RecipeOwners(recipe) or {}
		if #owners > 0 then
			GameTooltip:AddLine(" ")
			for _, o in ipairs(owners) do
				if o.state == "known" then
					GameTooltip:AddDoubleLine(o.name, "Known", 1, 1, 1, GREEN_FONT_COLOR:GetRGB())
				elseif o.state == "learn" then
					GameTooltip:AddDoubleLine(o.name, ("Can learn (%d)"):format(o.skill or 0), 1, 1, 1, 1, 1, 1)
				else
					local rr, rg, rb = RED_FONT_COLOR:GetRGB()
					GameTooltip:AddDoubleLine(o.name, ("Skill %d of %d"):format(o.skill or 0, recipe.req or 0), 1, 1, 1, rr, rg, rb)
				end
			end
		end
		GameTooltip:AddLine(" ")
		if item.price and not item.keep and not (spinning or item.rechecking) then
			local ah = item.live or item.price
			GameTooltip:AddDoubleLine("Auction House", Coins(ah), r, g, b, 1, 1, 1)
		end
		if (item.vendor or 0) > 0 then GameTooltip:AddDoubleLine("Vendor", Coins(item.vendor * item.count), r, g, b, 1, 1, 1) end
	else
	GameTooltip:AddLine(Lead(item, spinning))
	local sentence = Sentence(item, spinning)
	if sentence then GameTooltip:AddLine(sentence[1], sentence[2], sentence[3], sentence[4]) end
	if item.price and not item.keep and not (spinning or item.rechecking) then
		-- Where the price comes from: the lowest listing now (one other seller can set it far under the scan's
		-- average), or nothing listed (the scan's price), or no answer from the AH; then the normal price.
		if item.live then
			GameTooltip:AddDoubleLine("Lowest now", Coins(item.live), r, g, b, 1, 1, 1)
		elseif item.checked == "answered" then
			GameTooltip:AddDoubleLine("Lowest now", "none", r, g, b, grey, grey, grey)
		elseif item.checked == "failed" or item.overdue then
			GameTooltip:AddDoubleLine("Lowest now", "no answer", r, g, b, grey, grey, grey)
		end
		if item.normal then GameTooltip:AddDoubleLine("Normal", Coins(item.normal), r, g, b, 1, 1, 1) end
	end
	local why = Why(item, spinning)
	if why then GameTooltip:AddLine(why[1], why[2], why[3], why[4]) end
	end
	-- Blizzard's own Sell page locks the item in its slot; the queue posts it from there all the same, as Blizzard's
	-- Post does (2026-10-03: it was missing from the popup).
	if item.inBlizzardSlot then
		GameTooltip:AddLine("In Blizzard's sell slot: posts from there", grey, grey, grey)
	elseif item.locked then
		GameTooltip:AddLine("Locked in your bags", grey, grey, grey)
	end
	-- One grey line of what the mouse does.
	local hints = {}
	if Clickable(item) and not (spinning or item.rechecking) then hints[#hints + 1] = { "left", "post/skip" } end
	hints[#hints + 1] = { "right", "Auto/Always/Keep" }
	if not full then hints[#hints + 1] = { "shift", "item" } end -- (gear shows its own tooltip already)
	local hint = ns.Auction.HINT_GREY
	GameTooltip:AddLine(ns.Auction.HintLine(hints), hint, hint, hint)
	GameTooltip:Show()
	-- Never the comparison tooltips beside it (they open right, over the list).
	if GameTooltip_HideShoppingTooltips then pcall(GameTooltip_HideShoppingTooltips, GameTooltip) end
end

-- The total's tooltip (ah-sell-v4-tip.png): what makes it - sale price, the AH cut, what you get - and the deposit,
-- paid now and back when they sell. While posting: what is posted so far.
local function TotalTooltip(owner)
	local title, sale, net, deposit, depositLabel, depositNote
	if queue then
		title, sale, net, deposit = "Posted so far", queue.value, queue.net, queue.deposit
		depositLabel, depositNote = "Deposit paid", "Back when they sell."
	elseif current then
		local s = Summary()
		title, sale, net, deposit = "If everything sells", s.sale, s.net, s.deposit
		depositLabel, depositNote = "Deposit", "Paid now, back when they sell."
	else
		return
	end
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	local grey = 0.6
	TipLeft(owner)
	GameTooltip:AddLine(title, 1, 1, 1)
	GameTooltip:AddDoubleLine("Sale price", Coins(sale), r, g, b, 1, 1, 1)
	GameTooltip:AddDoubleLine(("AH cut (%d%%)"):format(math.floor(P.Cut() * 100 + 0.5)), MINUS .. Coins(sale - net), r, g, b, 1, 1, 1)
	GameTooltip:AddDoubleLine("You get", Coins(net), r, g, b, 1, 1, 1)
	GameTooltip:AddLine(" ")
	GameTooltip:AddDoubleLine(depositLabel, Coins(deposit), r, g, b, 1, 1, 1)
	GameTooltip:AddLine(depositNote, grey, grey, grey, true)
	GameTooltip:Show()
end

-- "You get about" and the sum (Number18FontWhite), or "Nothing to post" without a sum.
local function SetTotal(net)
	local label, value = popup.totalLabel, popup.total
	if net then
		label:SetText("You get about")
		label:SetTextColor(NORMAL_FONT_COLOR:GetRGB())
		value:SetText(CompactMoney(net))
	else
		label:SetText("Nothing to post")
		label:SetTextColor(DISABLED_FONT_COLOR:GetRGB())
		value:SetText("")
	end
	popup.totalHit:SetWidth(math.max(40, (label:GetStringWidth() or 0) + 4 + (value:GetStringWidth() or 0)))
end

local function UpdateFooter()
	local s = Summary()
	if popup.recheck then
		local searching = false
		for _, item in ipairs(current.items) do if item.searching then searching = true end end
		local enabled = not searching and not queue
		popup.recheck:SetEnabled(enabled)
		if popup.recheck.Icon then popup.recheck.Icon:SetDesaturated(not enabled) end
		popup.recheckSpinner:SetShown(searching)
	end
	popup.count:SetText(("%d of %d will be posted"):format(s.selected, #current.items))
	SetTotal(s.selected > 0 and s.net or nil)
	-- Nothing is created on a price the AH has not been asked about yet: the button waits for every live search to
	-- answer or fail. Then the number of auctions it makes (audit 0.34: it counted slots, three belts read "1").
	if s.checked < #current.items then
		popup.post:SetText(("Checking prices %d/%d"):format(s.checked, #current.items))
		popup.post:SetEnabled(false)
	else
		popup.post:SetText(s.auctions == 0 and "Create Auction" or ("Create %d Auction%s"):format(s.auctions, s.auctions == 1 and "" or "s"))
		popup.post:SetEnabled(s.selected > 0)
	end
end

-- Column geometry, in row coordinates, from the row's width W (ah-sell-v5.html COL): the name from 50 up to the Price
-- each column, Price each right-aligned to W - 132, the chip from W - 124 (100 wide, to W - 24), the re-check arrow at
-- W - 20. The queue's status has no chip and no arrow: it runs to the row's end.
local function Columns(width, eachW)
	local eachRight = width - 132
	return { width = width, nameX = 50, nameW = eachRight - eachW - EACH_GAP - 50, eachRight = eachRight, eachW = eachW,
		verdictX = width - 124, verdictW = 100, slotX = width - 20 }
end

-- The name and, for Always sell and Keep, the outlined tag right after it; the name gives way to the tag ("...").
local function LayoutName(row)
	local c = popup.columns
	if not c then return end
	local item = row.item
	local tag = item and not queue and TAGS[item.mode]
	if not tag then
		row.tagBox:Hide()
		row.name:SetWidth(c.nameW)
		return
	end
	row.tagText:SetText(tag)
	local tagW = math.ceil(row.tagText:GetUnboundedStringWidth() or 0) + 6
	local nameW = math.max(20, math.min(math.ceil(row.name:GetUnboundedStringWidth() or 0) + 2, c.nameW - tagW - 6))
	row.name:SetWidth(nameW)
	row.tagBox:SetSize(tagW, 13)
	row.tagBox:ClearAllPoints()
	row.tagBox:SetPoint("LEFT", row, "LEFT", c.nameX + nameW + 6, 0)
	row.tagBox:Show()
end

-- The chip behind the verdict: its tint, as wide as the text and its padding (never past the column), or none.
local function SetChip(row, kind)
	row.chipKind = kind -- docs/harness/ahsim.lua
	local fill = CHIPS[kind] and CHIPS[kind].fill
	local c = popup.columns
	if not (fill and c) then row.chip:Hide() return end
	row.chip:SetColorTexture(fill[1], fill[2], fill[3], fill[4])
	row.chip:ClearAllPoints()
	row.chip:SetPoint("LEFT", row, "LEFT", c.verdictX, 0)
	row.chip:SetSize(math.min(c.verdictW, math.ceil(row.verdict:GetUnboundedStringWidth() or 0) + 2 * CHIP_PAD), CHIP_H)
	row.chip:Show()
end

-- The widest Each text of the first count rows: the column grows to it (never past EACH_MAX), the names give way.
local function MeasureEach(count)
	local widest = 0
	for index = 1, count do
		local row = rows[index]
		if row then widest = math.max(widest, row.each:GetUnboundedStringWidth() or 0) end
	end
	return math.min(EACH_MAX, math.max(EACH_MIN, math.ceil(widest) + 2))
end

local function ApplyColumns(width, eachW)
	local c = Columns(width, eachW)
	popup.columns = c -- docs/harness/ahsim.lua: the money column never overlaps the names
	list:SetWidth(width)
	list.child:SetWidth(width)
	for _, row in ipairs(rows) do
		row:SetWidth(width)
		row.name:SetWidth(c.nameW)
		row.each:ClearAllPoints()
		row.each:SetPoint("RIGHT", row, "LEFT", c.eachRight, 0)
		row.each:SetWidth(c.eachW)
		row.verdict:ClearAllPoints()
		row.verdict:SetPoint("LEFT", row, "LEFT", c.verdictX + CHIP_PAD, 0)
		row.verdict:SetWidth((queue and queue.built) and (width - c.verdictX - CHIP_PAD) or (c.verdictW - CHIP_PAD))
		if row.item then
			LayoutName(row)
			SetChip(row, row.chipKind)
		end
		for _, frame in ipairs({ row.refresh, row.spinner }) do
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", row, "TOPLEFT", c.slotX, -3)
		end
	end
	-- The headers over their columns, in popup coordinates (the rows start at x 12).
	local item, each, verdict = popup.headers[1], popup.headers[2], popup.headers[3]
	item:SetPoint("TOPLEFT", popup, "TOPLEFT", 12, -(LIST_Y + 2))
	item:SetWidth(c.eachRight - c.eachW - 2)
	each:SetPoint("TOPLEFT", popup, "TOPLEFT", 12 + c.eachRight - c.eachW - 2, -(LIST_Y + 2))
	each:SetWidth(c.eachW + 8)
	verdict:SetPoint("TOPLEFT", popup, "TOPLEFT", 12 + c.verdictX - 4, -(LIST_Y + 2))
	verdict:SetWidth(width - c.verdictX + 4)
	popup.here:SetWidth(width)
end

-- The list's visible height (listHeight: rows x 22, fractional while the queue's rows close up); the inset, the
-- popup and the footer (anchored under the inset) follow.
-- While the first-run introduction is up (UI/Hook.lua, 318 high from 28 under the top), the popup is at least tall
-- enough to hold it; the plate closing sizes it again (HookDef's onClose).
local PLATE_TOP, PLATE_HEIGHT, PLATE_GAP = 28, 318, 12
local lastListHeight = 0
local function SetListHeight(listHeight)
	lastListHeight = listHeight
	list:SetHeight(math.max(1, listHeight))
	popup.inset:SetHeight(HEAD + 2 + listHeight + 4)
	local height = LIST_Y + HEAD + 2 + listHeight + FOOT
	if ns.Hook and ns.Hook.IsShown(popup) then height = math.max(height, PLATE_TOP + PLATE_HEIGHT + PLATE_GAP) end
	popup:SetHeight(height)
end
-- The rows that show without scrolling (0.99.116, the user 2026-11-15: ten rows scrolled with room below: "..."): the popup's top is the AH window's top (OpenCategory), so it may be as
-- tall as that window - in the popup's own units -, and the list grows with the row count up to that; ten at least.
local function MaxRows()
	local ah = rawget(_G, "AuctionHouseFrame")
	local h = ah and ns.Plain(ns.Call(ah.GetHeight, ah), "number")
	local k = ah and popup and ns.Plain(ns.Call(ah.GetEffectiveScale, ah), "number")
	local own = popup and ns.Plain(ns.Call(popup.GetEffectiveScale, popup), "number")
	if not (h and h > 0) then return MIN_ROWS end
	if k and own and own > 0 then h = h * k / own end
	return math.max(MIN_ROWS, math.floor((h - LIST_Y - HEAD - 2 - FOOT) / ROW))
end
local function ListHeight(count) return math.min(count, MaxRows()) * ROW end

local function Place(row, index)
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -(index - 1) * ROW)
	row.stripe:SetShown(index % 2 == 0)
end

-- "Name xN": the name in its quality colour (darker on a row that is not ticked), the count in grey.
local function SetName(row, item, dim)
	local some = (item.have or item.count) > item.count -- only some of them go up (Limit)
	row.name:SetText(ItemName(item) .. ((item.count > 1 or some) and (" " .. GREY .. TIMES .. item.count .. (some and (" of " .. item.have) or "") .. "|r") or ""))
	local r, g, b = C_Item.GetItemQualityColor(item.quality or 1)
	if type(r) ~= "number" then r, g, b = 1, 1, 1 end
	local shade = dim and 0.5 or 1
	row.name:SetTextColor(r * shade, g * shade, b * shade)
end

-- A row whose price is being checked again (the arrow): Blizzard's spinner (SpinnerTemplate, the AH's own loading
-- spinner) in the arrow's place, the verdict reads "Checking...", the price grey. It shows SPIN_MIN s at least (an
-- answer in a few frames showed nothing, 2026-10-01). Then the spinner fades out, the price and the verdict fade in,
-- and when the price changed the row lights up and fades (ah-sell-v4-motion-recheck-60ms.png). Fades are 120 ms in,
-- 100 ms out, the light 350 ms; Reduce motion and combat: no fades, no light.
local SPIN_MIN, FLASH = 0.4, 0.35

local function StopSpinner(row, landed)
	local spinner = row.spinner
	row.spinning, row.spinSince = nil, nil
	Animate(spinner, "fade", 0.1, 0, function(p) spinner:SetAlpha(1 - p) end, function()
		spinner:Hide()
		spinner:SetAlpha(1)
	end, EaseIn)
	if not landed then return end
	local each, verdict, chip = row.each, row.verdict, row.chip
	Animate(each, "fade", 0.12, 0, function(p) each:SetAlpha(p) end)
	Animate(verdict, "fade", 0.12, 0, function(p) verdict:SetAlpha(p) chip:SetAlpha(p) end)
	local item = row.spinItem
	if item and item.price ~= row.spinBefore and not Motion.reduced and not InCombatLockdown() then
		local flash = row.flash
		flash:SetAlpha(1)
		flash:Show()
		Motion.Run(flash, "fade", FLASH, 0, function(p) flash:SetAlpha(1 - p) end, function() flash:Hide() end)
	end
end

local UpdateRow

-- Starts, holds or ends the row's spinner for its item's state; true while it shows.
local function UpdateSpinner(row)
	local item = row.item
	if item and item.rechecking then
		if not (row.spinning and row.spinItem == item) then
			row.spinning, row.spinItem, row.spinSince, row.spinBefore, row.spinHeld = true, item, GetTime(), item.price, nil
			local spinner = row.spinner
			Motion.Stop(row.flash, "fade")
			row.flash:Hide()
			row.refresh:Hide()
			spinner:SetAlpha(0)
			spinner:Show()
			Animate(spinner, "fade", 0.12, 0, function(p) spinner:SetAlpha(p) end)
		end
		return true
	end
	if not row.spinning then return false end
	local left = row.spinSince and SPIN_MIN - (GetTime() - row.spinSince) or 0
	if left > 0.02 and not row.spinHeld and row.spinItem == item then
		-- the answer came early: the spinner stays its minimum, then the price lands
		if not row.spinWait then
			row.spinWait = true
			C_Timer.After(left, Guard(function()
				row.spinWait, row.spinHeld = nil, true
				if row.item and not queue then UpdateRow(row) end
			end))
		end
		return true
	end
	StopSpinner(row, row.spinItem == item)
	return false
end

-- A bag row (ah-sell-v4-normal.png, -verdicts.png): ticked or not (grey box: nothing to turn on); a row that is not
-- ticked steps back (grey icon, darker name, grey price); the price each, or "-"; the verdict.
function UpdateRow(row)
	local item = row.item
	local spinning = UpdateSpinner(row)
	local clickable = Clickable(item) and true or false
	row.takesClick = clickable -- docs/harness/ahsim.lua: the grey box
	row.check:Show()
	row.check:SetChecked(item.selected and true or false)
	row.check:SetEnabled(clickable)
	row.check:SetAlpha(clickable and 1 or 0.5)
	row.mark:Hide()
	row.markSpinner:Hide()
	local dim = not item.selected and not spinning
	row.icon:SetTexture(item.icon)
	if ns.BagMarks then ns.BagMarks.PaintNumber(row, row.icon, 18, item.itemID) end
	row.icon:SetDesaturated(dim)
	local shade = dim and 0.5 or 1
	row.icon:SetVertexColor(shade, shade, shade)
	SetName(row, item, dim)
	-- While the spinner shows, the price it started from (the new one lands with the verdict).
	local price = item.price
	if spinning then price = row.spinBefore end
	row.each:SetText(price and CompactMoney(price) or "-")
	if price and not spinning and not dim then row.each:SetTextColor(1, 1, 1) else row.each:SetTextColor(DISABLED_FONT_COLOR:GetRGB()) end
	local text, kind = Verdict(item, spinning)
	row.verdict:SetText(text)
	row.verdict:SetTextColor(ChipText(kind))
	SetChip(row, kind)
	LayoutName(row)
	row.tagText:SetTextColor((dim and 0.6 or 0.78), (dim and 0.6 or 0.78), (dim and 0.6 or 0.78))
	if row.hovered then
		row.refresh:SetShown(not spinning and not item.searching)
		row.hover:SetShown(clickable)
	end
end

-- The row under the pointer (ah-sell-v4-hover.png): Blizzard's row highlight (none on a row that takes no click),
-- the check box's edge lit, the re-check arrow, the tooltip. A queue row only lights.
local function RowHover(row, on)
	row.hovered = on or nil
	local bagRow = row.item ~= nil and not queue
	row.hover:SetShown(on and (row.entry ~= nil or (bagRow and Clickable(row.item) and true)) or false)
	if on and bagRow then row.check:LockHighlight() else row.check:UnlockHighlight() end
	row.refresh:SetShown(on and bagRow and not row.spinning and not row.item.searching or false)
	if on and bagRow then
		RowTooltip(row)
	elseif not on then
		GameTooltip:Hide()
	end
end

-- A left or right click anywhere on a row ticks or unticks it (Toggle); not while its price is checked again, not a
-- row with no price, not while posting (the rows fading into the queue take no clicks).
-- The state menu (ns.ContextMenu, as the mail and map buttons): the three states, the current one marked.
local function StateMenu(row)
	local item = row.item
	ns.ContextMenu(row, function(_, root)
		root:CreateTitle(ItemName(item))
		for _, state in ipairs({ "auto", "always", "keep" }) do
			root:CreateRadio(STATES[state], function() return StateOf(item.itemID) == state end, function()
				ns.AuctionSellSetState(item.itemID, state)
			end)
		end
		-- How many go up (Limit): only for an item the bags hold more than one of.
		local have = item.have or item.count
		if have > 1 then
			if root.CreateDivider then root:CreateDivider() end
			root:CreateRadio("Post all " .. have, function() return Counts()[item.itemID] == nil end, function() ns.AuctionSellSetCount(item.itemID, nil) end)
			for _, n in ipairs(COUNT_CHOICES) do
				if n < have then
					root:CreateRadio("Post " .. n, function() return Counts()[item.itemID] == n end, function() ns.AuctionSellSetCount(item.itemID, n) end)
				end
			end
		end
	end)
end

local function RowClick(row, mouse)
	local item = row.item
	if not item or queue then return end
	if mouse == "RightButton" then StateMenu(row) return end
	if row.spinning or item.rechecking or not Clickable(item) then return end
	Toggle(item)
	if row.hovered then RowTooltip(row) end
end

-- Shift pressed or let go over a row: its tooltip switches between short and the item's own at once. Registered
-- only while the popup is shown (PopupEvents; Naowh study 2026-10-06, finding 8).
local shiftWatch = CreateFrame("Frame")
local PopupEvents -- set with the item info watcher below
shiftWatch:SetScript("OnEvent", Guard(function(_, _, key)
	if not (popup and popup:IsShown()) or queue or not (key == "LSHIFT" or key == "RSHIFT") then return end
	for _, row in ipairs(rows) do
		if row.hovered and row.item then RowTooltip(row) end
	end
end))

local function Row(index)
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Button", nil, list.child)
	row:SetHeight(ROW)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	-- Blizzard's AH list look (Blizzard_AuctionHouseItemList.xml): the row stripe on every other row and the row
	-- highlight (ADD), shown by hand: a row with no price has none.
	row.stripe = row:CreateTexture(nil, "BACKGROUND")
	row.stripe:SetAllPoints()
	row.stripe:SetAtlas("auctionhouse-rowstripe-1")
	row.hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.hover:SetAllPoints()
	row.hover:SetAtlas("auctionhouse-ui-row-highlight")
	row.hover:SetBlendMode("ADD")
	row.hover:Hide()
	-- A changed price lands: the row lights in gold (the Sell queue's selection bar, brighter) and fades.
	row.flash = CreateFrame("Frame", nil, row)
	row.flash:SetAllPoints()
	local fill = row.flash:CreateTexture(nil, "BACKGROUND", nil, 2)
	fill:SetAllPoints()
	fill:SetColorTexture(1, 0.78, 0.24, 0.22)
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		local line = row.flash:CreateTexture(nil, "BORDER")
		line:SetColorTexture(1, 0.86, 0.47, 0.7)
		line:SetHeight(1)
		line:SetPoint(edge .. "LEFT")
		line:SetPoint(edge .. "RIGHT")
	end
	row.flash:Hide()
	-- Blizzard's check box, drawn 20 x 20; the row takes the click, the box only shows it.
	row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	row.check:SetSize(20, 20)
	row.check:SetPoint("TOPLEFT", 2, -1)
	row.check:EnableMouse(false)
	-- The queue's marks in the check box's place: Blizzard's ready-check tick and cross, the spinner while posting.
	row.mark = row:CreateTexture(nil, "OVERLAY")
	row.mark:SetSize(16, 16)
	row.mark:SetPoint("TOPLEFT", 4, -3)
	row.mark:Hide()
	row.markSpinner = CreateFrame("Frame", nil, row, "SpinnerTemplate")
	row.markSpinner:SetSize(16, 16)
	row.markSpinner:SetPoint("TOPLEFT", 4, -3)
	row.markSpinner:Hide()
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(18, 18)
	row.icon:SetPoint("TOPLEFT", 26, -2)
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.name:SetPoint("LEFT", row, "LEFT", 50, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.each = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.each:SetJustifyH("RIGHT")
	row.each:SetWordWrap(false)
	row.verdict = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall2")
	row.verdict:SetJustifyH("LEFT")
	row.verdict:SetWordWrap(false)
	-- The verdict's chip (a colour texture under the text) and the state tag (an outline of four 1-unit lines).
	row.chip = row:CreateTexture(nil, "ARTWORK", nil, -1)
	row.chip:Hide()
	row.tagBox = CreateFrame("Frame", nil, row)
	row.tagBox:Hide()
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = row.tagBox:CreateTexture(nil, "BORDER")
		line:SetColorTexture(1, 1, 1, 0.28)
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[1] == "TOPLEFT" and edge[2] == "TOPRIGHT" or edge[1] == "BOTTOMLEFT" then line:SetHeight(1) else line:SetWidth(1) end
	end
	row.tagText = row.tagBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.tagText:SetPoint("CENTER", 0, 0)
	row.tagText:SetWordWrap(false)
	-- Check the price again: Blizzard's refresh arrow, small, at the row's right end - only under the pointer.
	row.refresh = CreateFrame("Button", nil, row)
	row.refresh:SetSize(16, 16)
	local arrow = row.refresh:CreateTexture(nil, "ARTWORK")
	arrow:SetAllPoints()
	arrow:SetTexture("Interface\\Buttons\\UI-RefreshButton")
	local lit = row.refresh:CreateTexture(nil, "HIGHLIGHT")
	lit:SetAllPoints()
	lit:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	lit:SetBlendMode("ADD")
	row.refresh:Hide()
	row.refresh:SetScript("OnClick", Guard(function()
		if row.item and not queue then Again(row.item) end
	end))
	row.refresh:SetScript("OnEnter", Guard(function(self)
		TipLeft(self)
		GameTooltip:AddLine("Check the price again", 1, 1, 1)
		GameTooltip:Show()
	end))
	row.refresh:SetScript("OnLeave", Guard(function()
		if row:IsMouseOver() then
			if row.item and not queue then RowTooltip(row) end
		else
			RowHover(row, false)
		end
	end))
	row.spinner = CreateFrame("Frame", nil, row, "SpinnerTemplate")
	row.spinner:SetSize(16, 16)
	row.spinner:SetFrameLevel(row:GetFrameLevel() + 3)
	row.spinner:Hide()
	-- The tooltip writes its own price block: SpookieUI's item-tooltip lines stay out of it (AuctionHouse.lua).
	row.spookieNoPriceLines = true
	row:SetScript("OnClick", Guard(RowClick))
	row:SetScript("OnEnter", Guard(function(self) RowHover(self, true) end))
	-- Onto the re-check arrow is still on the row.
	row:SetScript("OnLeave", Guard(function(self)
		if self:IsMouseOver() then return end
		RowHover(self, false)
	end))
	rows[index] = row
	return row
end

-- A row back at rest, no motion of an earlier popup left on it (a reopen within a fade).
local function ResetRow(row)
	for _, part in ipairs({ row, row.check, row.verdict, row.chip, row.tagBox, row.each, row.name, row.icon, row.mark, row.markSpinner, row.spinner, row.flash }) do
		Motion.Stop(part, "fade")
		Motion.Stop(part, "dim")
		part:SetAlpha(1)
	end
	row.flash:Hide()
	row.mark:Hide()
	row.markSpinner:Hide()
	row.hover:Hide()
	row.refresh:Hide()
	row.hovered, row.statusText, row.doneShown, row.markTexture = nil, nil, nil, nil
end

-- Layout from the top (ah-sell-v4.html drawList): header to 62, the inset (headers 22 + rows + 6), 10, the footer
-- (22), 12. Called for every answer: rows change in place.
function FillList()
	local items = current.items
	for index, row in ipairs(rows) do
		if index > #items then
			row.item, row.entry = nil, nil
			if row.spinning then StopSpinner(row) end
			row:Hide()
		end
	end
	for index, item in ipairs(items) do
		local row = Row(index)
		row.item, row.entry = item, nil
		Place(row, index)
		UpdateRow(row)
		row:Show()
	end
	ApplyColumns(#items > MaxRows() and ROW_W_SCROLL or ROW_W, MeasureEach(#items))
	SetListHeight(ListHeight(#items))
	popup.bar:SetShown(#items > MaxRows())
	list.child:SetHeight(math.max(1, #items * ROW))
	UpdateFooter()
end

-- The lowest live listing that prices this item, cheapest first: never our own; for an item that is not a commodity
-- only the same version (suffix and bonus IDs, ns.AuctionScan.VariantKey) - a "of the Bear" belt is not priced by an
-- "of the Monkey" one. A row without a link counts only for an item that has no versions. nil: none listed.
local function LiveLowest(item, rows, isCommodity)
	local variant = ns.AuctionScan.VariantKey
	local want = not isCommodity and variant(item.link, item.itemID)
	for _, row in ipairs(rows) do
		if not row.own then
			if isCommodity then return row.unit end
			if row.link then
				if variant(row.link, item.itemID) == want then return row.unit end
			elseif want == tostring(item.itemID) then
				return row.unit
			end
		end
	end
	return nil
end

-- One item's live search, sent ahead of other pages' (urgent: the Create button waits for it). item.checked:
-- nil while it runs, "answered" or "failed" (timeout) after. "cancelled" is no answer: the Prices or Deals page
-- cleared Live's queue while Sell waited (review 0.33.1). The row waits again and Recheck() sends it when the Sell
-- page or the popup is back.
-- A live price found in the last LIVE_MAX_AGE s is used at once: reopening the popup does not search again. force
-- (the row's re-check arrow): always a new search, and the row shows the spinner until it answers.
local LIVE_MAX_AGE = 120 -- the AH is busy (the user, 2026-10-04): older prices are searched again on open
-- The last live price of each item this session (key -> { unit, at }): a list opened again shows it while its rows are
-- searched anew, not the last full scan's price (report 20261210-024017: "..." - yesterday's scan,
-- on a category looked at a minute before). LIVE_SHOW_AGE s at most.
local LIVE_SHOW_AGE = 1800
local lastLive = {}
-- The bag item's own AH key (its version: suffix, item level), searched with as Blizzard's sell page does; nil for a
-- commodity (searched by item ID) or when the client cannot tell. 2026-10-01: searched by the bare item ID, gear
-- answered with no rows read and every piece showed "no price".
local function ItemKey(item)
	if item.commodity or not item.locations or not item.locations[1] then return nil end
	local ok, key = pcall(C_AuctionHouse.GetItemKeyFromItem, item.locations[1])
	return ok and type(key) == "table" and key or nil
end

local function Check(item, force)
	local items = current.items
	item.checked, item.searching, item.cancelled, item.overdue = nil, true, nil, nil
	item.rechecking = force or nil
	local cheapest = ByCheapest(item)
	ns.AuctionLive.Price(item.itemID, function(unit, rows, isCommodity, reason)
		if not (current and current.items == items) then return end
		item.searching, item.rechecking = nil, nil
		if reason == "cancelled" then
			item.cancelled = true
			if not queue then FillList() end
			return
		end
		item.checked = reason and "failed" or "answered"
		-- The answer says what the item is: an item read before it was loaded (commodity status unknown) is settled here,
		-- so a stack posts with PostCommodity and keeps its copper (the harness's session simulator: Wool read uncached
		-- went up through PostItem at 1s).
		if not reason and isCommodity ~= nil then item.commodity = isCommodity and true or false end
		if cheapest then item.live = not reason and unit or nil
		else item.live = not reason and LiveLowest(item, rows or {}, isCommodity) or nil end
		item.liveRows, item.liveReason, item.liveCommodity = rows, reason, isCommodity -- /spookie sellwhy
		if not reason and item.key then lastLive[item.key] = { unit = item.live, at = GetTime() } end
		if queue then return end
		Price(item)
		FillList()
	end, true, not force and LIVE_MAX_AGE or nil, not cheapest and ItemKey(item) or nil, cheapest or nil, { cheapest = cheapest or nil, who = "sell" })
end

-- A way out of a slow check (review 0.33.1): CHECK_DEADLINE s after a batch of searches went out, rows still
-- without an answer count as overdue - priced from the scan ("Old price") - and Create can be used.
local CHECK_DEADLINE = 30
local function Deadline()
	local token = {}
	current.deadline = token
	C_Timer.After(CHECK_DEADLINE, Guard(function()
		if not (current and current.deadline == token) then return end
		for _, item in ipairs(current.items) do
			if not item.checked then
				item.overdue = true
				if item.liveShown then item.live, item.liveShown = nil, nil end -- no new answer: the scan's price, said as old
				Price(item)
			end
		end
		if not queue then FillList() end
	end))
end

-- Sends again what was cancelled, while the popup still shows this category.
local function Recheck()
	if not (current and popup and popup:IsShown()) or queue then return end
	local any
	for _, item in ipairs(current.items) do
		if item.cancelled and not item.checked and not item.keep then
			Check(item)
			any = true
		end
	end
	if any then
		Deadline()
		FillList()
	end
end

-- A left click: ticked or not for this window only (item.pick), every row of the item alike; it also ticks a row its
-- state left out (a vendor pays more) - it posts at its price. The next popup follows the item's state again.
function TurnsOn(item)
	if item.keep or item.selected then return false end
	return item.price ~= nil
end

function Toggle(item)
	local id = item.itemID
	local on = TurnsOn(item)
	for _, other in ipairs(current.items) do
		if other.itemID == id then
			other.pick = on
			Price(other)
		end
	end
	FillList()
end

-- Re-check prices (the header button): every row not kept searched again, past the cache. Live's queue waits for the
-- server's throttle between searches; the button shows the spinner until the last answers.
function RecheckAll()
	if not current or queue then return end
	local any
	for _, item in ipairs(current.items) do
		if not item.keep and not item.searching then
			item.pick = nil
			Check(item, true)
			any = true
		end
	end
	if any then
		Deadline()
		FillList()
	end
end

-- A state chosen in the menu: saved, the item priced again (Keep -> Auto/Always: checked now; -> Keep: stops).
-- The row menu's count: n of the item per Create, nil = all of them. The open list follows at once.
function ns.AuctionSellSetCount(itemID, n)
	Counts()[itemID] = n
	if queue or not current then return end
	for _, item in ipairs(current.items) do
		if item.itemID == itemID then
			Limit(item)
			Price(item)
		end
	end
	FillList()
end

function ns.AuctionSellSetState(itemID, state)
	States()[itemID] = state ~= "auto" and state or nil
	if not current then return end
	for _, item in ipairs(current.items) do
		if item.itemID == itemID then
			item.pick = nil
			Price(item)
			if not item.keep and not (item.checked or item.searching) then Check(item) Deadline() end
		end
	end
	if not queue then FillList() end
	if strip then strip.Refresh() end
end

-- The re-check arrow: the item's live price again, past the cache; the Create button waits for it like for the first.
function Again(item)
	if item.searching or queue then return end
	Check(item, true)
	Deadline()
	FillList()
end

--------------------------------------------------------------------------------
-- The queue: the same list, rows tick off
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")

-- POST_TIMEOUT: no word from the server about a post for this long and the row is marked; every multisell step
-- starts it again. THROTTLE_POLL: while the button waits for the throttle it also asks every half second, in case
-- AUCTION_HOUSE_THROTTLED_SYSTEM_READY never comes (as Live.lua does, 0.33.0).
local POST_TIMEOUT, THROTTLE_POLL = 15, 0.5
local function Entry() return queue and queue.entries[queue.index] end
ns.AuctionSellQueueIndex = function() return queue and queue.index end -- docs/harness/run.lua
ns.AuctionSellQueue = function() return queue end -- docs/harness/run.lua

local ERROR_TEXT = { error = "Not posted", gone = "Not in bags", locked = "In sell slot" }

-- The row the gold highlight marks: the next to post. While a post waits for the server it already marks the next
-- row (the posting row has the spinner, ah-sell-v4-queue.png).
local function NextIndex()
	return queue.index + ((queue.pending and not queue.pending.confirm) and 1 or 0)
end

-- Keeps the next row and one more under it in view: the list scrolls with the highlight (200 ms, the same moment).
local function Follow(index)
	local count = #queue.entries
	local visible = math.min(count, MaxRows())
	local maxScroll = math.max(0, (count - visible) * ROW)
	local from = list:GetVerticalScroll() or 0
	local y = (math.min(index, count) - 1) * ROW
	local to = from
	if y + 2 * ROW > from + visible * ROW then to = y + 2 * ROW - visible * ROW elseif y < from then to = y end
	to = math.max(0, math.min(maxScroll, to))
	if to == from then return end
	Animate(list, "scroll", 0.2, 0, function(p) list:SetVerticalScroll(from + (to - from) * p) end, nil, Motion.EaseOut)
end

-- The highlight on the next row slides there from the one just posted: 140 ms ease-out (docs/DESIGN.md "Highlights
-- slide"); it is placed, not slid, the first time, and fades out when the queue is done.
local function MoveHighlight(index)
	local here = popup.here
	if index > #queue.entries then
		if here:IsShown() and not here.leaving then
			here.leaving = true
			Animate(here, "fade", 0.14, 0, function(p) here:SetAlpha(1 - p) end, function()
				here:Hide()
				here:SetAlpha(1)
				here.leaving = nil
			end, EaseIn)
		end
		return
	end
	local y = -(index - 1) * ROW
	local from = here.y
	here.y = y
	if here.leaving then
		Motion.Stop(here, "fade")
		here:SetAlpha(1)
		here.leaving = nil
	end
	here:Show()
	if not from or from == y then
		Motion.Stop(here, "move")
		here:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, y)
	else
		Animate(here, "move", 0.14, 0, function(p) here:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, from + (y - from) * p) end, nil, Motion.EaseOut)
	end
	Follow(index)
end

-- One queue row (ah-sell-v4-queue.png): the mark in the check box's place (nothing, the spinner while posting, a tick
-- when posted, a cross when not), the status where the verdict was: Not yet / Next / Posting... / Posted / Not posted.
-- A changed status fades in (120 ms); a posted row steps back (200 ms).
local function PaintEntry(row, i, entry, nextIndex)
	local posting = i == queue.index and queue.pending ~= nil and not queue.pending.confirm
	local text, r, g, b
	if entry.status == "done" then
		text, r, g, b = "Posted", GREEN_FONT_COLOR:GetRGB()
	elseif entry.status == "partly" then
		text, r, g, b = ("%d of %d posted"):format(entry.done or 0, entry.count), RED_FONT_COLOR:GetRGB()
	elseif entry.status then
		text, r, g, b = ERROR_TEXT[entry.status] or "Not posted", RED_FONT_COLOR:GetRGB()
	elseif posting then
		text, r, g, b = "Posting...", DISABLED_FONT_COLOR:GetRGB()
	elseif i == nextIndex then
		text, r, g, b = "Next", 1, 1, 1
	else
		text, r, g, b = "Not yet", DISABLED_FONT_COLOR:GetRGB()
	end
	local verdict = row.verdict
	verdict:SetTextColor(r, g, b)
	if row.statusText ~= text then
		local changed = row.statusText ~= nil
		row.statusText = text
		verdict:SetText(text)
		if changed then Animate(verdict, "fade", 0.12, 0, function(p) verdict:SetAlpha(p) end) end
	end
	local done = entry.status == "done"
	if row.doneShown ~= done then
		local first = row.doneShown == nil
		row.doneShown = done
		local name, each, icon = row.name, row.each, row.icon
		local text, art = done and 0.55 or 1, done and 0.6 or 1
		local fromText, fromArt = name:GetAlpha(), icon:GetAlpha()
		if first then fromText, fromArt = text, art end
		Animate(name, "dim", 0.2, 0, function(p)
			name:SetAlpha(fromText + (text - fromText) * p)
			each:SetAlpha(fromText + (text - fromText) * p)
			icon:SetAlpha(fromArt + (art - fromArt) * p)
		end)
	end
	local spinner = row.markSpinner
	if posting and not spinner:IsShown() then
		spinner:SetAlpha(0)
		spinner:Show()
		Animate(spinner, "fade", 0.12, 0, function(p) spinner:SetAlpha(p) end)
	elseif not posting and spinner:IsShown() and not row.markSpinnerLeaving then
		row.markSpinnerLeaving = true
		Animate(spinner, "fade", 0.1, 0, function(p) spinner:SetAlpha(1 - p) end, function()
			spinner:Hide()
			spinner:SetAlpha(1)
			row.markSpinnerLeaving = nil
		end, EaseIn)
	end
	local want = done and READY_TEX or (entry.status and NOT_READY_TEX) or nil
	if want ~= row.markTexture then
		row.markTexture = want
		local mark = row.mark
		if want then
			mark:SetTexture(want)
			mark:SetAlpha(0)
			mark:Show()
			Animate(mark, "fade", 0.12, 0, function(p) mark:SetAlpha(p) end)
		else
			mark:Hide()
		end
	end
end

-- What the queue brings after the cut: what is up so far plus every row still to post (2026-10-05 in game: "You get
-- about 0c" before the first post).
local function QueueNet()
	local net = queue.net
	for i = queue.index, #queue.entries do
		local entry = queue.entries[i]
		if not entry.status then net = net + P.NetAfterFees(entry.price, entry.count, 0, P.Cut()) end
	end
	return net
end

-- The header counts what is posted (and what is not, in red), the total what posting brings, the button says what a
-- press does now and, while it cannot, what it waits for.
local function UpdateQueue()
	if not queue then return end
	-- Every entry done and nothing out: the hold on the search queue ends now, not when the popup closes (sweep
	-- 2026-11-15: a finished queue still showing Close kept every page's searches from passing a busy throttle).
	if not Entry() and not queue.pending then ns.AuctionLive.Hold("sell", false) end
	local errors = 0
	for _, entry in ipairs(queue.entries) do
		if entry.status and entry.status ~= "done" then errors = errors + 1 end
	end
	if queue.built then
		local nextIndex = NextIndex()
		for i, entry in ipairs(queue.entries) do
			local row = rows[i]
			if row and row.entry == entry then PaintEntry(row, i, entry, nextIndex) end
		end
		MoveHighlight(nextIndex)
	end
	popup.queueCount:SetText(("%d of %d posted"):format(queue.posted, #queue.entries)
		.. (errors > 0 and ("|cffff2020, %d not posted|r"):format(errors) or ""))
	SetTotal(QueueNet())
	local entry = Entry()
	local ready = C_AuctionHouse.IsThrottledMessageSystemReady()
	popup.stop:SetShown(entry ~= nil)
	if not entry then
		popup.keyHint:SetText("")
		postButton:SetText("Close")
		postButton:SetEnabled(true)
	elseif queue.pending then
		postButton:SetText(queue.pending.confirm and "Confirm" or "Waiting for the post...")
		postButton:SetEnabled(queue.pending.confirm and ready or false)
	elseif not ready then
		postButton:SetText("Server busy...")
		postButton:SetEnabled(false)
	else
		postButton:SetText("Post next") -- the header counts, the highlighted row names it (0.33 in game: the long text was cut)
		postButton:SetEnabled(true)
	end
	-- Waiting for the throttle: ask again in THROTTLE_POLL s (audit 0.34: the button waited only for the event).
	if entry and not ready and not queue.polling then
		local polled = queue
		polled.polling = true
		C_Timer.After(THROTTLE_POLL, Guard(function()
			polled.polling = nil
			if queue == polled then UpdateQueue() end
		end))
	end
end

-- Never in combat, either way: PLAYER_REGEN_DISABLED clears the key as combat starts and PLAYER_REGEN_ENABLED puts it
-- back (review 0.32: a close in combat called ClearOverrideBindings and was blocked).
local function Bind(on)
	if InCombatLockdown() then return end
	if on and DB().postKey ~= "none" then
		SetOverrideBindingClick(popup, true, DB().postKey, "SpookieUIAuctionPostButton", "LeftButton")
	else
		ClearOverrideBindings(popup)
	end
end

local function Advance(status)
	local entry = Entry()
	if entry then entry.status = status end
	if queue then
		queue.pending = nil
		queue.index = queue.index + 1
	end
	UpdateQueue()
end

-- What count auctions of an entry put on the AH: Posted and the deposit paid (audit 0.34: the deposit was added at
-- the press, failed posts too). A part of a multisell pays its part of the deposit. net: what that brings after the
-- AH's cut (the total).
local copperRefused = 0 -- single-item posts at a copper price refused in a row (Fail)
local function Record(entry, count)
	if not (queue and count and count > 0) then return end
	if not entry.commodity and entry.price % COPPER_PER_SILVER ~= 0 then copperRefused = 0 end -- one went up
	queue.value = queue.value + entry.price * count
	queue.net = queue.net + P.NetAfterFees(entry.price, count, 0, P.Cut())
	queue.deposit = queue.deposit + (entry.deposit or 0) * count / entry.count
end

-- The current row did not go up (an error, or no word): marked, with what a multisell got up before it stopped.
local function Fail(pending)
	local entry = Entry()
	if entry and pending.done and pending.done > 0 then
		Record(entry, pending.done)
		entry.done = pending.done
		Advance("partly")
	else
		-- A single item at a copper price refused twice running, none accepted between: this house wants whole silver
		-- for them, as the beta did (ns.Auction.SingleCopper). Told once; the next list is priced so.
		if entry and not entry.commodity and entry.price % COPPER_PER_SILVER ~= 0 and not pending.inBlizzardSlot then
			copperRefused = copperRefused + 1
			if copperRefused >= 2 and ns.Auction.SingleCopper() then
				ns.Auction.Store().itemCopperRefused = true
				ns.Print("the Auction House refused a price with copper on a single item twice: such items go up in whole silver from now on.")
			end
		end
		-- Part of it was in Blizzard's sell slot when it was sent: the row says so (the likeliest reason, and what the
		-- player can change: take it out of that slot and post again).
		Advance(pending.inBlizzardSlot and "locked" or "error")
	end
end

-- How many of this key the bags hold now (units of a commodity, pieces of gear), locked stacks included.
local ALL_BAGS = { reagent = true }
local function InBags(key)
	local n = 0
	-- Every bag, the reagent bag too (audit 2026-10-08), from the shared snapshot (UI/Bags.lua).
	ns.Bags.Each(function(_, _, info)
		if info.itemID and (P.KeyFromLink(info.hyperlink) or tostring(info.itemID)) == key then
			n = n + (info.stackCount or 1)
		end
	end, ALL_BAGS)
	return n
end

-- The bags say what the server did with a post it never answered: nothing left them - it was dropped, and no late
-- answer will come (0.36 counted one anyway, and took the next row's own answer for it: every later row read "Not
-- posted" though it went up, the session simulator); all of it left - it went up, only the word is missing; some -
-- a multisell stopped part way.
local function TimedOut(pending)
	local entry = Entry()
	local gone = pending.before and math.max(0, pending.before - InBags(entry.key)) or 0
	local done = math.max(pending.done or 0, entry.commodity and 0 or gone)
	if gone == 0 and done == 0 then
		Fail(pending)
		return
	end
	queue.late = queue.late + 1
	if gone >= entry.count then
		queue.posted = queue.posted + 1
		Record(entry, entry.count)
		Advance("done")
		return
	end
	pending.done = done
	Fail(pending)
end

-- No word about a post for POST_TIMEOUT s: the row is marked (TimedOut) and the queue moves on rather than wait for
-- good. A new call (a multisell step, a Confirm) replaces the running one. The server may still answer later: that
-- late AUCTION_HOUSE_AUCTION_CREATED must not count for the next row (queue.late).
local function Arm(pending)
	local token = {}
	pending.timer = token
	C_Timer.After(POST_TIMEOUT, Guard(function()
		if not (queue and queue.pending == pending and pending.timer == token) or pending.confirm then return end
		TimedOut(pending)
	end))
end

-- The bag locations that hold this entry's item now, of its own version (P.KeyFromLink, as Bags.Read keys it; audit
-- 0.34: an item ID alone let a belt of another suffix, put in the slot meanwhile, go up at this one's price). The
-- saved slots first; when any of them changed, the bags are read again for the key.
local function Holds(location, key)
	if not C_Item.DoesItemExist(location) then return false end
	local itemID = C_Item.GetItemID(location)
	return itemID ~= nil and (P.KeyFromLink(C_Item.GetItemLink(location)) or tostring(itemID)) == key
end

-- Locked stacks count (Blizzard's sell slot locks the item it holds, and Blizzard posts from that location itself);
-- unlocked ones go first, so the post is made from a stack nothing else holds when there is one.
local function IsLocked(location)
	local ok, locked = pcall(C_Item.IsLocked, location)
	return ok and locked and true or false
end

local function UnlockedFirst(locations)
	local free, held = {}, {}
	for _, location in ipairs(locations) do
		table.insert(IsLocked(location) and held or free, location)
	end
	for _, location in ipairs(held) do free[#free + 1] = location end
	return free
end

local function Locations(entry)
	local found = {}
	for _, location in ipairs(entry.locations) do
		if Holds(location, entry.key) then found[#found + 1] = location end
	end
	-- A commodity's post takes the units of every stack of it, wherever they are now (a split stack sits in a new slot
	-- while the saved ones still hold the item): its stacks are always read again.
	if #found == #entry.locations and not entry.commodity then return UnlockedFirst(found) end
	found = {}
	ns.Bags.Each(function(bag, slot, info)
		if info.itemID and (P.KeyFromLink(info.hyperlink) or tostring(info.itemID)) == entry.key then
			found[#found + 1] = ItemLocation:CreateFromBagAndSlot(bag, slot)
		end
	end, ALL_BAGS)
	entry.locations = found
	return UnlockedFirst(found)
end

-- The units these stacks hold now; nil when a stack cannot be read.
local function Units(locations)
	local units = 0
	for _, location in ipairs(locations) do
		local info = location.GetBagAndSlot and C_Container.GetContainerItemInfo(location:GetBagAndSlot())
		if not (info and info.stackCount) then return nil end
		units = units + info.stackCount
	end
	return units
end

-- Any of these locations sits in Blizzard's own sell slot (read, never written).
local function InBlizzardSlot(locations)
	for _, location in ipairs(locations) do
		if location.GetBagAndSlot and Bags.InBlizzardSlot(location:GetBagAndSlot()) then return true end
	end
	return false
end

-- What the last presses and the server said, for /spookie ahprobe post.
local postLog = { events = {} }
local function Log(text)
	postLog.last = ("%s (%.1f)"):format(text, GetTime())
end

-- One press: post the current entry, or confirm what the server asked to confirm. Called straight from the button's
-- OnClick (or the post key's CLICK binding): PostItem / PostCommodity need that hardware event and never run from a
-- timer or an event.
local PressBody
local function Press()
	if not queue then return end
	local ok, err = pcall(PressBody)
	if ok then return end
	postLog.error = tostring(err)
	ns.HandleError(err) -- to BugSack / the error window, as Guard does
	ns.Print("posting stopped: " .. tostring(err) .. " - /spookie probe ah post says more.")
	if queue and Entry() then
		queue.pending = nil
		Advance("error")
	end
end

function PressBody()
	local entry = Entry()
	if not entry then ns.Auction.CloseSell() return end
	-- The throttle closed without a word (no event says so): the button shows the wait and starts polling, rather
	-- than a press that silently does nothing (the session simulator: "Post next" stayed while Space did nothing).
	if not C_AuctionHouse.IsThrottledMessageSystemReady() then Log("press: server busy") UpdateQueue() return end
	local pending = queue.pending
	if pending and pending.confirm then
		if entry.commodity then
			C_AuctionHouse.ConfirmPostCommodity(pending.location, DB().duration, entry.count, entry.price)
		else
			C_AuctionHouse.ConfirmPostItem(pending.location, DB().duration, entry.count, nil, entry.price)
		end
		pending.confirm = nil
		Log("press: confirm sent")
		Arm(pending) -- audit 0.34: a Confirm the server never answered left the queue waiting for good
		UpdateQueue()
		return
	end
	if pending then Log("press: a post is still waiting for the server") return end
	local locations = Locations(entry)
	if #locations == 0 then Log("press: the item is gone from the bags") Advance("gone") return end
	-- Gear: one piece a slot, so as many auctions as pieces are still there (a sold or moved piece is not asked for).
	-- A commodity: as many units as its stacks still hold, when that is fewer (a stack sold or used meanwhile: asking
	-- for more than there is fails the whole post). The row shows the new count.
	local have
	if entry.commodity then have = Units(locations) else have = #locations end
	if have and have < entry.count then
		entry.deposit = (entry.deposit or 0) * have / entry.count
		entry.count = have
		local row = rows[queue.index]
		if queue.built and row and row.entry == entry then SetName(row, entry, false) end
	end
	local location = locations[1]
	local before = InBags(entry.key) -- what TimedOut compares with
	local needsConfirmation
	if entry.commodity then
		needsConfirmation = C_AuctionHouse.PostCommodity(location, DB().duration, entry.count, entry.price)
	else
		needsConfirmation = C_AuctionHouse.PostItem(location, DB().duration, entry.count, nil, entry.price)
	end
	Log(("press: %s(%d x %d) returned %s"):format(entry.commodity and "PostCommodity" or "PostItem", entry.count, entry.price, tostring(needsConfirmation)))
	local pending = { location = location, confirm = needsConfirmation and true or nil,
		multisell = not entry.commodity and entry.count > 1 or nil, inBlizzardSlot = InBlizzardSlot(locations) or nil, before = before }
	queue.pending = pending
	if not pending.confirm then Arm(pending) end
	UpdateQueue()
end
ns.AuctionSellPress = Press -- docs/harness/run.lua

-- /spookie ahprobe post: the queue's state - the row, what is pending and for how long, the throttle, the last press
-- and its Post call's result, the last events, an error if one stopped it.
function ns.Auction.PostProbe()
	local function Say(text) ns.Print("ahprobe post: " .. text) end
	if not queue then
		Say("no post queue open" .. (current and (" (popup: " .. current.label .. ", Create is " .. tostring(popup.post:IsEnabled() and "enabled" or "disabled") .. ")") or ""))
	else
		local entry = Entry()
		Say(("row %d of %d: %s; posted %d; pending %s; throttle %s"):format(queue.index, #queue.entries,
			entry and ((C_Item.GetItemInfo(entry.itemID) or entry.itemID) .. " x" .. entry.count .. " at " .. entry.price) or "none",
			queue.posted, queue.pending and (queue.pending.confirm and "confirm" or "post") or "none",
			C_AuctionHouse.IsThrottledMessageSystemReady() and "ready" or "busy"))
		Say("button: " .. tostring(postButton:GetText()) .. (postButton:IsEnabled() and "" or " (disabled)"))
	end
	Say("last press: " .. (postLog.last or "none"))
	for _, line in ipairs(postLog.events) do Say("event: " .. line) end
	if postLog.error then Say("stopped by: " .. postLog.error) end
end

-- The note under Blizzard's AUCTION_HOUSE_POST_WARNING dialog (own frame, anchored to the dialog; nothing anchors to
-- it). It goes with the dialog.
local WARNING = "AUCTION_HOUSE_POST_WARNING"
local warningNote
local function WarningNote()
	if warningNote then return warningNote end
	local Style = ns.Style
	local note = CreateFrame("Frame", nil, UIParent) -- own frame
	note:SetFrameStrata("DIALOG")
	note:SetSize(300, 28)
	Style.Solid(note, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(note, "lineHi")
	note.text = Style.Text(note, 12, "text")
	note.text:SetPoint("CENTER")
	note.text:SetText("Confirm on the post queue posts it. Cancel closes this.")
	note:SetScript("OnUpdate", function(self)
		local dialog = self.dialog
		if not (dialog and dialog:IsShown()) or (type(dialog.which) == "string" and dialog.which ~= WARNING) then self:Hide() end
	end)
	note:SetScript("OnHide", function(self) self.dialog = nil end)
	note:Hide()
	warningNote = note
	return note
end
ShowWarningNote = Guard(function()
	local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(WARNING)
	if not dialog then return end
	local note = WarningNote()
	note.dialog = dialog
	note:ClearAllPoints()
	note:SetPoint("TOP", dialog, "BOTTOM", 0, -4)
	note:Show()
end)
ns.AuctionSellWarningNote = function() return warningNote end -- docs/harness/run.lua, ahsim.lua

events:SetScript("OnEvent", Guard(function(_, event, a, b)
	if not queue then return end
	if event ~= "PLAYER_REGEN_DISABLED" and event ~= "PLAYER_REGEN_ENABLED" then
		table.insert(postLog.events, 1, ("%s %s %s (%.1f)"):format(event, tostring(a), tostring(b), GetTime()))
		postLog.events[6] = nil
	end
	if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
		UpdateQueue()
		return
	end
	if event == "PLAYER_REGEN_DISABLED" then ClearOverrideBindings(popup) return end -- still allowed as combat starts
	if event == "PLAYER_REGEN_ENABLED" then Bind(true) return end
	-- The server asks to confirm a post: Blizzard opens its own dialog, whose Accept does nothing for our post (its
	-- sell frames hold no pending post). Ours is the Confirm on the button. 0.80.0 (taint round A): the dialog is no
	-- longer closed from here - StaticPopup_Hide from addon code ran its OnHide and StaticPopup's shared bookkeeping
	-- under our taint. A note of ours under it says Confirm posts and Cancel (or Esc) closes it.
	if event == "AUCTION_HOUSE_POST_WARNING" then C_Timer.After(0, ShowWarningNote) return end
	-- The late answer to a post that timed out (Arm): it belongs to that row, not to the one now waiting.
	if event == "AUCTION_HOUSE_AUCTION_CREATED" and queue.late > 0 then
		queue.late = queue.late - 1
		return
	end
	local entry, pending = Entry(), queue.pending
	if not (entry and pending) then return end
	-- A multisell's steps: each one is word from the server, so the timeout starts again; the last count is kept,
	-- so a multisell that fails half way still records what went up (audit 0.34). A step counting to another total
	-- is not this row's.
	if event == "AUCTION_MULTISELL_START" then
		if pending.multisell then Arm(pending) end
		return
	end
	if event == "AUCTION_MULTISELL_UPDATE" then
		if not (pending.multisell and a and b == entry.count) then return end
		if a < b then
			pending.done = a
			Arm(pending)
			return
		end
	end
	if (event == "AUCTION_HOUSE_AUCTION_CREATED" and not pending.multisell) or event == "AUCTION_MULTISELL_UPDATE" then
		queue.posted = queue.posted + 1
		Record(entry, entry.count)
		Advance("done")
	elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "AUCTION_MULTISELL_FAILURE" or event == "AUCTION_HOUSE_SHOW_ERROR" then
		Fail(pending)
	end
end))

local QUEUE_EVENTS = { "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_MULTISELL_START",
	"AUCTION_MULTISELL_UPDATE", "AUCTION_HOUSE_POST_ERROR", "AUCTION_MULTISELL_FAILURE", "AUCTION_HOUSE_SHOW_ERROR",
	"AUCTION_HOUSE_POST_WARNING", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }

-- The list as the queue (the end of Create's motion, or at once): row i is entry i, the check box gives way to the
-- mark, the verdict to the status, the re-check arrow goes; the columns stay where they were (width).
local function BuildQueueList(width, fadeIn)
	queue.built = true
	local count = #queue.entries
	for index, row in ipairs(rows) do
		ResetRow(row)
		if row.spinning then StopSpinner(row) end
		row.item, row.entry = nil, queue.entries[index]
		local entry = row.entry
		if entry then
			Place(row, index)
			row.check:Hide()
			row.chip:Hide()
			row.tagBox:Hide()
			row.chipKind = nil
			row.icon:SetTexture(entry.icon)
			if ns.BagMarks then ns.BagMarks.PaintNumber(row, row.icon, 18, entry.itemID) end
			row.icon:SetDesaturated(false)
			row.icon:SetVertexColor(1, 1, 1)
			SetName(row, entry, false)
			row.each:SetText(CompactMoney(entry.price))
			row.each:SetTextColor(1, 1, 1)
			row:Show()
		else
			row:Hide()
		end
	end
	ApplyColumns(width, MeasureEach(count))
	SetListHeight(ListHeight(count))
	popup.bar:SetShown(count > MaxRows())
	list.child:SetHeight(math.max(1, count * ROW))
	list:SetVerticalScroll(0)
	local head = popup.headers[3]
	head:SetText("Status")
	popup.here.y = nil -- the first highlight is placed, not slid
	popup.bagPage:Hide()
	UpdateQueue()
	-- The marks, the statuses, the header and the counts fade in (120 ms), the highlight where the queue starts
	-- (160 ms); from then on it only slides.
	local parts = { head, popup.queueCount, popup.keyHint }
	for index = 1, count do parts[#parts + 1] = rows[index].verdict end
	for _, part in ipairs(parts) do
		if fadeIn then
			part:SetAlpha(0)
			Animate(part, "fade", 0.12, 0, function(p) part:SetAlpha(p) end)
		else
			Motion.Stop(part, "fade")
			part:SetAlpha(1)
		end
	end
	local here = popup.here
	if fadeIn and here:IsShown() then
		here:SetAlpha(0)
		Animate(here, "fade", 0.16, 0, function(p) here:SetAlpha(p) end)
	end
end

-- Create (ah-sell-v4-motion-create-260ms.png): rows that are not posted fade out (140 ms ease-in), the check boxes,
-- verdicts, their header and the count fade (120 ms ease-in); from 100 ms the kept rows close the gaps while the list
-- and the popup shrink (280 ms ease-out); then the queue's parts fade in. Reduce motion and combat: at once.
local function Morph(kept, total)
	local started, width = queue, popup.columns.width
	Motion.Stop(popup, "morph")
	if Motion.reduced or InCombatLockdown() then
		BuildQueueList(width, false)
		return
	end
	local function FadeOut(part, duration)
		Animate(part, "fade", duration, 0, function(p) part:SetAlpha(1 - p) end, nil, EaseIn)
	end
	for index = 1, total do
		local row = rows[index]
		row.refresh:Hide()
		row.hover:Hide()
		if kept[index] then
			FadeOut(row.check, 0.12)
			FadeOut(row.verdict, 0.12)
			FadeOut(row.chip, 0.12)
			FadeOut(row.tagBox, 0.12)
		else
			FadeOut(row, 0.14)
		end
	end
	FadeOut(popup.headers[3], 0.12)
	FadeOut(popup.count, 0.12)
	popup.queueCount:SetAlpha(0)
	popup.keyHint:SetAlpha(0)
	local fromHeight, toHeight = ListHeight(total), ListHeight(#queue.entries)
	local fromScroll = list:GetVerticalScroll() or 0
	Animate(popup, "morph", 0.28, 0.1, function(p)
		for index, j in pairs(kept) do
			rows[index]:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -((index - 1) + (j - index) * p) * ROW)
		end
		SetListHeight(fromHeight + (toHeight - fromHeight) * p)
		list:SetVerticalScroll(fromScroll * (1 - p))
	end, function()
		if queue == started then BuildQueueList(width, true) end
	end, Motion.EaseOut)
end

local function StartQueue()
	if not current then return end
	local entries, kept = {}, {}
	for index, item in ipairs(current.items) do
		-- Live prices still being checked (the button says so). A kept row is never checked: it does not hold Create
		-- back (2026-10-05 in game: with a Keep row Create read "Create 2 Auctions" and a click did nothing).
		if not (item.checked or item.overdue or item.keep) then return end
		if item.selected and item.price then
			entries[#entries + 1] = { key = item.key, itemID = item.itemID, link = item.link, icon = item.icon, quality = item.quality,
				count = item.count, price = item.price, deposit = item.deposit, commodity = item.commodity, locations = item.locations }
			kept[index] = #entries
		end
	end
	if #entries == 0 then return end
	queue = { entries = entries, index = 1, posted = 0, value = 0, net = 0, deposit = 0, late = 0 }
	-- No price search while posting (audit 0.34): one still waiting is dropped, and Live sends none past the throttle,
	-- whose AUCTION_HOUSE_SHOW_ERROR would mark the row being posted. Released in StopQueue.
	ns.AuctionLive.Clear()
	ns.AuctionLive.Hold("sell", true)
	for _, event in ipairs(QUEUE_EVENTS) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	GameTooltip:Hide()
	-- Create becomes Post next, Cancel becomes Stop, in place (the queue page's own buttons).
	popup.post:Hide()
	popup.cancel:Hide()
	popup.queuePage:Show()
	local key = DB().postKey
	popup.keyHint:SetText(key ~= "none" and GetBindingText(key) .. " posts the next" or "")
	popup:SetTitle("Posting " .. current.label)
	Bind(true)
	Morph(kept, #current.items)
	UpdateQueue()
end

--------------------------------------------------------------------------------
-- The popup window
--------------------------------------------------------------------------------

local function StopQueue()
	if queue then ns.AuctionLive.Hold("sell", false) end
	queue = nil
	events:UnregisterAllEvents()
	if popup then Bind(false) end
end

-- /spookie sellwhy: each popup item's version key, its price's source, and the live search's first rows with their
-- version keys - links print with "!" for "|" so the chat shows them as text (2026-10-01: gear showed "no price").
function ns.Auction.SellWhy()
	if not current then
		ns.Print("open a Sell category first.")
		return
	end
	local variant = ns.AuctionScan.VariantKey
	local function ShowLink(link) return link and (link:gsub("|", "!")) or "no link" end
	for _, item in ipairs(current.items) do
		ns.Print(("%s  key %s  live %s  scan %s  %s"):format(ShowLink(item.link), variant(item.link, item.itemID),
			tostring(item.live), tostring(item.price), item.liveReason or (item.liveRows and "answered" or "not asked")))
		for i, row in ipairs(item.liveRows or {}) do
			if i > 3 then
				ns.Print(("   ... %d rows in all"):format(#item.liveRows))
				break
			end
			ns.Print(("   %s  key %s  %s%s"):format(ShowLink(row.link), row.link and variant(row.link, item.itemID) or "-",
				tostring(row.unit), row.own and "  (yours)" or ""))
		end
	end
end

function ns.Auction.CloseSell()
	StopQueue()
	current = nil
	if popup then Motion.Stop(popup, "morph") end
	if popup and popup:IsShown() then
		Animate(popup, "show", 0.15, 0, function(p) popup:SetAlpha(1 - p) end, function() popup:Hide() popup:SetAlpha(1) end)
	end
	if strip then strip.Refresh() end
end

-- A gold bar (fill and a line top and bottom): the queue's next row, as the Deals page's Confirm row.
local function GoldBar(parent)
	local bar = CreateFrame("Frame", nil, parent)
	local fill = bar:CreateTexture(nil, "BACKGROUND", nil, 3)
	fill:SetAllPoints()
	fill:SetColorTexture(1, 0.84, 0.43, 0.13)
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		local line = bar:CreateTexture(nil, "BORDER")
		line:SetColorTexture(1, 0.86, 0.47, 0.5)
		line:SetHeight(1)
		line:SetPoint(edge .. "LEFT")
		line:SetPoint(edge .. "RIGHT")
	end
	return bar
end

-- The footer's two answers (docs/DESIGN.md 4 "Answers"), 22 high, under the inset's right end (2 in from its right
-- edge, 10 under it): the main one 154 wide first, the other 80 after it, 6 apart.
local function FooterAnswers(parent, inset, main, onMain, other, onOther, mainName)
	local pair = ns.Widgets.Answers(parent, { look = "panel", main = main, onMain = onMain, other = other, onOther = onOther,
		height = 22, gap = 6, mainName = mainName })
	for button, width in pairs({ [pair.main] = 154, [pair.other] = 80 }) do
		button:SetWidth(width)
		local label = button:GetFontString()
		if label then label:SetWordWrap(false) end
	end
	pair:Layout()
	pair:SetPoint("TOPRIGHT", inset, "BOTTOMRIGHT", -2, -10)
	return pair
end

-- The first-run introduction (UI/Hook.lua, Blizzard's look: the popup is a Blizzard portrait frame). It sits 28 under
-- the top; SetListHeight keeps the popup tall enough for it while it is up, and sizes it back when it closes.
local function HookDef()
	if not popup then return nil end
	return {
		key = "ahSell", title = "Sell by type", icon = "Interface\\Icons\\INV_Misc_Bag_10",
		what = "Every item of one kind from your bags, checked against what is listed now.",
		steps = {
			{ icon = "Interface\\Icons\\INV_Fabric_Linen_01", a = "Pick a type", b = "the slots on Sell" },
			{ icon = "Interface\\Icons\\INV_Scroll_03", a = "Check the ticks", b = "right-click: Keep" },
			{ icon = "Interface\\Icons\\INV_Misc_Coin_02", a = "Create auctions", b = "then Space per post" },
		},
		why = "A fair price comes ticked; one that is low, or that a vendor beats, waits for you.",
		button = "Got it", buttonWidth = 120,
		tips = {
			{ text = "Click a row to tick or untick it; right-click to always sell it or keep it.", target = rows[1], side = "left" },
			{ text = "Re-check prices looks up every row's live price again.", target = popup.recheck, side = "right", button = "Got it" },
		},
		dim = popup.inset, top = PLATE_TOP,
		onClose = function() if popup then SetListHeight(lastListHeight) end end,
	}
end

-- The border sunk under the rows (Style.SinkBorder: the NineSlice at the popup's own level) left Blizzard's portrait
-- at its template level 400, over the border: the metal corner's ring drew under the icon, so the icon's square edge
-- and the row behind showed at the ring's top (the user 2026-11-15, screenshots 0337-36 / 0337-44; Library Books had
-- the same, report 2026-10-11). Blizzard's own order, counted from the popup's level: the portrait (with its round
-- mask, as the template has it) at +1, the border at +2 with its ring over the portrait's edge, every part of the
-- window from +3: the popup's children and the inset's (the inset itself uses its parent's level -
-- InsetFrameTemplate's useParentLevel -, so its own art stays under the border as in Blizzard's windows; the rows,
-- headers and scroll bar on it go over). A part with a higher level of its own (the title, the glow) keeps it. On
-- every show.
local function LayerPopup()
	ns.Style.SinkBorder(popup)
	local base = ns.Plain(popup:GetFrameLevel(), "number") or 1
	local pc, slice = popup.PortraitContainer, popup.NineSlice
	if type(pc) == "table" and pc.SetFrameLevel then pc:SetFrameLevel(base + 1) end
	if type(slice) == "table" and slice.SetFrameLevel then slice:SetFrameLevel(base + 2) end
	local parts = { popup:GetChildren() }
	if popup.inset then for _, child in ipairs({ popup.inset:GetChildren() }) do parts[#parts + 1] = child end end
	-- the same parts by name (a client or stand-in whose GetChildren answers nothing)
	for _, part in pairs({ list, popup.bar, popup.help, popup.totalHit, postButton, popup.recheck and popup.recheck:GetParent(), popup.CloseButton }) do
		parts[#parts + 1] = part
	end
	for _, header in ipairs(popup.headers or {}) do parts[#parts + 1] = header end
	for _, child in ipairs(parts) do
		if type(child) == "table" and child ~= pc and child ~= slice and child ~= popup.inset and child.GetFrameLevel and child.SetFrameLevel then
			local level = ns.Plain(child:GetFrameLevel(), "number")
			if level and level < base + 3 then child:SetFrameLevel(base + 3) end
		end
	end
end
-- Read only, for the harness (docs/harness/ahfix1116.lua): the popup, once built.
ns.AuctionSellPopup = function() return popup end

local function BuildPopup()
	popup = CreateFrame("Frame", "SpookieUIAuctionSellFrame", UIParent, "PortraitFrameTemplate")
	popup:SetSize(WIDTH, 200)
	popup:SetFrameStrata("HIGH")
	popup:SetClampedToScreen(true) -- 460 wide beside the AH: on a narrow screen it stays on it
	popup:EnableMouse(true)
	popup:Hide()
	popup:SetScript("OnHide", Guard(function()
		PopupEvents(false)
		StopQueue()
		current = nil
		if strip then strip.Refresh() end
	end))
	popup:HookScript("OnShow", Guard(function() LayerPopup() PopupEvents(true) end))
	if popup.CloseButton then popup.CloseButton:SetScript("OnClick", Guard(function() ns.Auction.CloseSell() end)) end
	-- The list (both pages): the inset, Blizzard's AH column headers, the rows in a scroll frame with Blizzard's
	-- minimal scroll bar beside them when there are more than ten.
	local inset = CreateFrame("Frame", nil, popup, "InsetFrameTemplate")
	inset:SetPoint("TOPLEFT", 8, -LIST_Y)
	inset:SetWidth(WIDTH - 16)
	popup.inset = inset
	-- The "i" over the portrait's corner, where Blizzard's help plates put it: the introduction again.
	popup.help = ns.Hook.HelpButton(popup, "ahSell", function() return HookDef() end)
	popup.help:SetPoint("TOPLEFT", popup, "TOPLEFT", 39, 20)
	popup.headers = {}
	for index, label in ipairs({ "Item", "Price each", "Price check" }) do
		-- Blizzard's own AH header button (Blizzard_AuctionHouseTableBuilder.xml:203, 19 high), disabled as Blizzard
		-- leaves a header it does not sort by.
		local header = CreateFrame("Button", nil, inset, "AuctionHouseTableHeaderStringTemplate")
		header:SetHeight(19)
		header:SetText(label)
		header:SetEnabled(false)
		header.Arrow:Hide()
		if index == 2 then
			header.Text:ClearAllPoints()
			header.Text:SetPoint("RIGHT", header, "RIGHT", -8, 0)
			header.Text:SetJustifyH("RIGHT")
		end
		popup.headers[index] = header
	end
	list = CreateFrame("ScrollFrame", nil, inset)
	list:SetPoint("TOPLEFT", popup, "TOPLEFT", 12, -LIST_TOP)
	list:SetSize(ROW_W, ROW)
	list.child = CreateFrame("Frame", nil, list)
	list.child:SetSize(ROW_W, ROW)
	list:SetScrollChild(list.child)
	list:EnableMouseWheel(true)
	popup.bar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
	popup.bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 3, 0)
	popup.bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 3, 0)
	ScrollUtil.InitScrollFrameWithScrollBar(list, popup.bar)
	if list.SetPanExtent then list:SetPanExtent(3 * ROW) end -- a wheel step: three rows
	popup.bar:Hide()
	popup.here = GoldBar(list.child)
	popup.here:SetHeight(ROW)
	popup.here:SetFrameLevel(list.child:GetFrameLevel() + 10) -- over the rows, as the AH's own selection
	popup.here:Hide()
	-- The footer under the inset: "You get about" and the sum (its tooltip explains it), the two buttons.
	popup.totalHit = CreateFrame("Frame", nil, popup)
	popup.totalHit:SetHeight(26)
	popup.totalHit:SetPoint("TOPLEFT", inset, "BOTTOMLEFT", 4, -9)
	popup.totalHit:EnableMouse(true)
	popup.totalLabel = popup.totalHit:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	popup.totalLabel:SetPoint("LEFT", 0, 0)
	popup.total = popup.totalHit:CreateFontString(nil, "OVERLAY", "Number18FontWhite")
	popup.total:SetPoint("LEFT", popup.totalLabel, "RIGHT", 4, 0)
	popup.totalHit:SetScript("OnEnter", Guard(function(self)
		popup.total:SetTextColor(1, 1, 1)
		TotalTooltip(self)
	end))
	popup.totalHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- The list page: "N of M selected", Create and Cancel.
	local bag = CreateFrame("Frame", nil, popup)
	bag:SetAllPoints()
	popup.bagPage = bag
	popup.count = bag:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	popup.count:SetPoint("TOPLEFT", 70, -30)
	-- Re-check prices: every row not kept searched again. Blizzard's square refresh button (RefreshButtonTemplate, as on
	-- the AH's own lists; v5: the red panel button read as a danger button), Blizzard's spinner beside it while any
	-- search runs.
	popup.recheck = CreateFrame("Button", nil, bag, "RefreshButtonTemplate")
	popup.recheck:SetSize(26, 26)
	popup.recheck:SetPoint("TOPRIGHT", -12, -28)
	popup.recheck:SetMotionScriptsWhileDisabled(true)
	popup.recheck:SetScript("OnClick", Guard(function() RecheckAll() end))
	popup.recheck:SetScript("OnEnter", Guard(function(self)
		TipLeft(self)
		GameTooltip:AddLine("Re-check prices")
		GameTooltip:AddLine("Asks the AH for every item's lowest price again (not the kept ones).", 1, 1, 1, true)
		GameTooltip:Show()
	end))
	popup.recheck:SetScript("OnLeave", function() GameTooltip:Hide() end)
	popup.recheckSpinner = CreateFrame("Frame", nil, bag, "SpinnerTemplate")
	popup.recheckSpinner:SetSize(16, 16)
	popup.recheckSpinner:SetPoint("RIGHT", popup.recheck, "LEFT", -4, 0)
	popup.recheckSpinner:Hide()
	-- The answers (docs/DESIGN.md 4 "Answers"): Create first, in the template's gold; Cancel after it, white.
	popup.answers = FooterAnswers(bag, inset, "Create Auction", Guard(StartQueue), CANCEL or "Cancel", Guard(function() ns.Auction.CloseSell() end))
	popup.post, popup.cancel = popup.answers.main, popup.answers.other
	-- The queue page: "N of M posted", the key's hint, Post next and Stop in their places.
	local page = CreateFrame("Frame", nil, popup)
	page:SetAllPoints()
	page:Hide()
	popup.queuePage = page
	popup.queueCount = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	popup.queueCount:SetPoint("TOPLEFT", 70, -30)
	popup.keyHint = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	popup.keyHint:SetPoint("TOPRIGHT", -14, -32)
	-- The post key clicks Post next by name (SetOverrideBindingClick): a hardware event, as the game needs per post.
	-- Post next first, Stop after it (the answers); with the queue done Stop hides and Close keeps Post next's place.
	popup.queueAnswers = FooterAnswers(page, inset, "Post next", Guard(Press), "Stop", Guard(function() ns.Auction.CloseSell() end), "SpookieUIAuctionPostButton")
	postButton, popup.stop = popup.queueAnswers.main, popup.queueAnswers.other
	postButton:SetMotionScriptsWhileDisabled(true)
end

ns.AuctionSellStart = function() StartQueue() end -- docs/harness/run.lua
ns.AuctionSellClick = function(index, mouse) -- docs/harness/run.lua: a click on the popup's row number index
	local row = rows[index]
	if row and row.item then row:GetScript("OnClick")(row, mouse) end -- own frame: the popup's row
end
ns.AuctionSellCell = function(index) return rows[index] end -- docs/harness/run.lua: a row (its parts, its tooltip)
ns.AuctionSellStrip = function() return strip end -- docs/harness/run.lua: the strip's badges and tooltips

-- The popup follows the bags (the user 2026-12-08, report 040357: "..."): an item gone from the bags leaves its row, one with fewer left keeps the
-- count the bags have; with nothing left the popup closes. Not while our own queue posts (it counts its own).
local function FollowBags()
	if queue or not (current and popup and popup:IsShown()) then return end
	local now = Bags.Read()[current.category] or {}
	local have = {}
	for _, item in ipairs(now) do have[item.key] = item end
	local kept, changed = {}, false
	for _, item in ipairs(current.items) do
		local there = have[item.key]
		if there then
			if there.count ~= (item.have or item.count) then
				Limit(item, there.count)
				item.locations, changed = there.locations, true
			end
			kept[#kept + 1] = item
		else
			changed = true
		end
	end
	if not changed then return end
	current.items = kept
	if #kept == 0 then ns.Auction.CloseSell() return end
	FillList()
end

local function OpenCategory(category)
	-- audit 0.34: a strip click while posting dropped the queue half way; Stop ends it. A queue with nothing left to
	-- post (its button says Close) gives way (the session simulator: the strip did nothing until Close).
	-- 2026-10-05: a queue left at Next with nothing posted blocked every other category: one that has posted nothing
	-- and has nothing in flight gives way; one half way stays (audit 0.34).
	if queue and Entry() and (queue.pending or queue.index > 1 or queue.posted > 0) then return end
	if not popup then BuildPopup() end
	categoryItems = Bags.Read() -- the bags as they are now; off items too (they show, unticked)
	local items = categoryItems[category.id]
	if not items or #items == 0 then return end
	StopQueue()
	-- A click while the close fade still runs: the fade stops (its end would hide the popup and drop this category).
	Motion.Stop(popup, "show")
	Motion.Stop(popup, "morph")
	popup:SetAlpha(1)
	current = { category = category.id, label = category.label, items = items }
	for _, item in ipairs(items) do
		Limit(item, item.count)
		local seen = item.key and lastLive[item.key]
		if seen and GetTime() - seen.at <= LIVE_SHOW_AGE then item.live, item.liveShown = seen.unit, true end -- until its new answer
		Price(item)
	end
	-- By name (report 20261210-035623: "..." -
	-- the bags' order did: a card in a later slot sat far from its deck); two versions of one name by their key.
	local names = {}
	for _, item in ipairs(items) do names[item] = ItemName(item) end
	table.sort(items, function(x, y)
		if names[x] ~= names[y] then return names[x] < names[y] end
		return tostring(x.key or "") < tostring(y.key or "")
	end)
	-- Kept rows sort to the bottom (the user, 2026-10-05), each group in the order it had.
	for index, item in ipairs(items) do item.order = index end
	table.sort(items, function(x, y)
		if (x.keep and 1 or 0) ~= (y.keep and 1 or 0) then return not x.keep end
		return x.order < y.order
	end)
	popup:ClearAllPoints()
	popup:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 12, 0)
	popup:SetTitle("Sell " .. category.label)
	if popup.SetPortraitToAsset then popup:SetPortraitToAsset(Bags.Icon(category)) end
	-- The list page as it was before any Create: its parts back at rest.
	for _, part in ipairs({ popup.bagPage, popup.count, popup.headers[3], popup.queueCount, popup.keyHint, popup.here }) do
		Motion.Stop(part, "fade")
		part:SetAlpha(1)
	end
	popup.bagPage:Show()
	popup.post:Show()
	popup.cancel:Show()
	popup.queuePage:Hide()
	popup.headers[3]:SetText("Price check")
	popup.here:Hide()
	popup.here.leaving = nil
	for _, row in ipairs(rows) do ResetRow(row) end
	Motion.Stop(list, "scroll")
	list:SetVerticalScroll(0)
	FillList()
	-- Arrive from the strip's side: fade in and slide 12 units over 200 ms (docs/DESIGN.md).
	if not popup:IsShown() then
		popup:SetAlpha(0)
		popup:Show()
		Animate(popup, "show", 0.2, 0, function(p)
			popup:SetAlpha(p)
			popup:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 12 - 12 * (1 - p), 0)
		end)
	end
	strip.Refresh()
	-- Live prices: each item's lowest listing now; rows update as the answers come.
	ns.AuctionLive.Clear()
	for _, item in ipairs(items) do if not item.keep then Check(item) end end
	Deadline()
	if ns.Hook.Show(popup, HookDef()) then SetListHeight(lastListHeight) end -- room for the plate
end
-- An item that was not loaded when it was priced (no vendor price yet: it could have gone up under what a vendor
-- pays) is priced again when its info arrives.
local infos = CreateFrame("Frame")
infos:SetScript("OnEvent", Guard(function(_, _, itemID)
	if not (current and popup and popup:IsShown()) or queue then return end
	local any
	for _, item in ipairs(current.items) do
		if item.itemID == itemID and item.vendorUnknown then
			Price(item)
			any = true
		end
	end
	if any then FillList() end
end))
-- Both watchers listen only while the popup is shown: GET_ITEM_INFO_RECEIVED comes in floods in a fresh session.
PopupEvents = function(on)
	if on then
		shiftWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
		if C_EventUtils.IsEventValid("GET_ITEM_INFO_RECEIVED") then infos:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
	else
		shiftWatch:UnregisterEvent("MODIFIER_STATE_CHANGED")
		infos:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
	end
end

ns.AuctionSellOpen = function(id) -- docs/harness/run.lua
	for _, category in ipairs(Bags.CATEGORIES) do
		if category.id == id then OpenCategory(category) end
	end
end

--------------------------------------------------------------------------------
-- The strip on Blizzard's Sell page
--------------------------------------------------------------------------------

local SELL_MODES = { ItemSell = true, CommoditiesSell = true, WoWTokenSell = true }

local function IsSellMode(mode)
	local modes = AuctionHouseFrameDisplayMode
	if type(mode) ~= "table" or type(modes) ~= "table" then return false end
	for name in pairs(SELL_MODES) do
		if modes[name] == mode then return true end
	end
	return false
end

-- How many of a category's items are not kept: the strip's badge and its tooltip.
local function OnCount(items)
	local count = 0
	for _, item in ipairs(items) do
		if StateOf(item.itemID) ~= "keep" then count = count + 1 end
	end
	return count
end

local function BuildStrip()
	strip = CreateFrame("Frame", nil, AuctionHouseFrame)
	strip:SetSize(#Bags.CATEGORIES * (SLOT + GAP) - GAP, SLOT)
	strip:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 256, -29) -- 7 under the title bar
	strip:Hide()
	local title = strip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("LEFT", strip, "LEFT", 170 - 256, 0)
	title:SetText("Sell by type")
	strip.slots = {}
	for index, category in ipairs(Bags.CATEGORIES) do
		local slot = CreateFrame("ItemButton", nil, strip)
		slot:SetSize(SLOT, SLOT)
		slot:SetPoint("LEFT", (index - 1) * (SLOT + GAP), 0)
		-- ItemButton's border art is sized for 37; scaled with the slot so it frames the icon.
		local normal = slot:GetNormalTexture()
		if normal then normal:SetSize(64 * SLOT / 37, 64 * SLOT / 37) end
		SetItemButtonTexture(slot, Bags.Icon(category))
		slot.category = category
		slot.selectedBorder = slot:CreateTexture(nil, "OVERLAY", nil, 3)
		slot.selectedBorder:SetTexture("Interface\\Buttons\\CheckButtonHilight")
		slot.selectedBorder:SetBlendMode("ADD")
		slot.selectedBorder:SetAllPoints()
		slot.selectedBorder:Hide()
		slot:SetScript("OnClick", Guard(function(self) OpenCategory(self.category) end))
		slot:SetScript("OnEnter", Guard(function(self)
			-- The same count as the badge: the items that are on (audit 0.34: the tooltip counted off ones too).
			local items = categoryItems[self.category.id] or {}
			local on = OnCount(items)
			local text
			if on > 0 then
				text = ("%d item%s to sell. Click to choose and post."):format(on, on == 1 and "" or "s")
			elseif #items > 0 then
				text = ("%d item%s, all kept. Right-click one in the list to sell it."):format(#items, #items == 1 and "" or "s")
			else
				text = "Nothing in your bags for this."
			end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(self.category.label)
			GameTooltip:AddLine(text, 1, 1, 1, true)
			GameTooltip:Show()
		end))
		slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
		strip.slots[index] = slot
	end
	function strip.Refresh()
		categoryItems = Bags.Read()
		for _, slot in ipairs(strip.slots) do
			-- The count is what is on; a category whose items are all off stays clickable (to turn them on), dark.
			local items = categoryItems[slot.category.id] or {}
			local count = OnCount(items)
			SetItemButtonCount(slot, count > 0 and count or nil)
			SetItemButtonDesaturated(slot, count == 0)
			local shade = count > 0 and 1 or 0.45
			SetItemButtonTextureVertexColor(slot, shade, shade, shade)
			slot:SetEnabled(#items > 0)
			slot.selectedBorder:SetShown(current and current.category == slot.category.id or false)
		end
	end
	-- Blizzard's display mode set (Tabs.lua T.OnDisplayMode: its pages' OnShow, its tabs' OnClick, a bag item put up for
	-- sale). Not a hooksecurefunc on SetDisplayMode: rulebook "hooksecurefunc on a Blizzard manager frame broke its own
	-- event handler" (build 70291).
	ns.AuctionTabs.OnDisplayMode(Guard(function(self)
		local show = DB().sellTab and IsSellMode(self.displayMode)
		strip:SetShown(show)
		if show then
			strip.Refresh()
			Recheck() -- back on the Sell page: what Prices or Deals cancelled is asked again
		elseif popup and popup:IsShown() then
			ns.Auction.CloseSell() -- the popup belongs to the Sell page (the user, 2026-10-01)
		end
	end))
	-- Our own tabs (Prices, Deals) lie over Blizzard's page without a SetDisplayMode: they close the popup too.
	hooksecurefunc(ns.AuctionTabs, "Select", Guard(function()
		if popup and popup:IsShown() then ns.Auction.CloseSell() end
	end))
	AuctionHouseFrame:HookScript("OnHide", Guard(function() ns.Auction.CloseSell() end))
	-- Bag changes redraw the strip; listened to only while it is shown.
	local bags = CreateFrame("Frame")
	bags:SetScript("OnEvent", Guard(function()
		if strip:IsShown() and not queue then
			strip.Refresh()
			FollowBags()
		end
	end))
	strip:HookScript("OnShow", function() bags:RegisterEvent("BAG_UPDATE_DELAYED") end)
	strip:HookScript("OnHide", function() bags:UnregisterEvent("BAG_UPDATE_DELAYED") end)
	if strip:IsShown() then bags:RegisterEvent("BAG_UPDATE_DELAYED") end
end

local function Setup()
	if strip or not AuctionHouseFrame then return end
	BuildStrip()
end

-- The strip's switch (sellTab, 0.88.9): built the first time it is on with the Auction House's window loaded. Off
-- hides it and closes its popup at once; on shows it at once when Blizzard's Sell page is up (AuctionHouse.lua runs
-- this at every settings change).
local function Apply()
	local on = DB() and DB().sellTab and true or false
	if on and AuctionHouseFrame then Setup() end
	if not strip then return end
	if not on then
		strip:Hide()
		if popup and popup:IsShown() then ns.Auction.CloseSell() end
	elseif not strip:IsShown() and AuctionHouseFrame:IsShown() and IsSellMode(AuctionHouseFrame.displayMode) then
		strip:Show()
		strip.Refresh()
	end
end
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = Apply

-- Blizzard_AuctionHouseUI loading later runs Apply through AuctionHouse.lua's one waiter (A.WaitForAH, Task 28).
if C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then Apply() end
