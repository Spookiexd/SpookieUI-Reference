-- Trader, the window: for somebody who trades a few items on the Auction House (the user, 2026-12-10: Darkmoon cards -
-- "..."). Off by
-- default (auction.traderTab). The data is TraderData.lua's, the chart TraderChart.lua's.
-- 0.99.469 drew it inside the Auction House's own content area (792 x 485); the user the same day: "...". Since 0.99.471 the Trader tab opens a window of its own over the
-- Auction House, from its top left corner - 70 % of the screen's width and 76 % of its height, 1400 x 860 at most,
-- 1000 x 640 at least; closing it goes back to the Auction House's page, and it closes with the Auction House.
-- The window, in its own units from its top left (W x H; PAD 14, TOP 64, the right column RW 360, the box BOX 156):
--   Header: the item's name at x 66, y 30 (GameFontNormalLarge), the candle under the pointer - or the newest - at
--     y 48; the time frames as five buttons 44 x 22 ending at the chart's right edge, y 34.
--   Chart: x PAD, y TOP, to the right column and the box (W - 2 PAD - RW - 10 wide).
--   Watch list: an inset RW wide right of the chart. Heads at y 8: "Item" x 10, "Lowest" right-aligned to x 250,
--     "Listed" to x 296, "You" to x 350. Rows 27 apart from y 28, each RW - 8 x 26: icon 20 at x 6, name from x 32
--     (150 wide), then the three columns (You: Low = yours is the cheapest, Tied, Under = somebody is under you).
--     Adding an item (0.99.472, reports 20261210-041544 and -043727: "..."): a search box over the list (x of the list, y 36, RW - 84 wide) finds items by name among
--     everything your scans have priced - Enter lists the matches to pick from; Bags beside it (76 wide) lists what
--     your bags hold; and an item dropped anywhere on the window is added. Dropping on the list never worked: its
--     frame is an InsetFrameTemplate, which draws at its parent's frame level (useParentLevel), so the window under
--     it took the mouse. Right-click a row: remove.
--   Box: an inset under both, BOX high. Line 1 (y 12, large): the lowest listing, how many are listed, yours. Line 2
--     (y 50): the price to post at - three units 96 apart from x 14 with their arrows - then Post 1 (x 320, 120 wide),
--     Cancel undercut (x 448, 170) and Buy (x 626, 170), each 26 high. Line 3 (y 98): "Buy under" with a gold box at
--     x 96, what the bags hold, what you bought and sold it for. Line 4 (y 128): what just happened, muted; the web
--     data's credit right-aligned. Right of the buttons, from x 820: the cheapest listings, six rows 18 apart from
--     y 32 under their head.
-- Buying, posting and cancelling each run from their button's own click (the game asks for that click).

local _, ns = ...

local A = ns.Auction
local TD, Chart = ns.TraderData, ns.TraderChart
local TL = ns.TraderList
local TR = {}
ns.AuctionTrader = TR

local Guard = ns.Guard("auction trader")
local Plain = ns.Plain

-- The window's grid (0.99.479, the refinement brief's point 5): three columns under the head - the chart with the
-- snipes' box over it, the item's panel (AW wide: the prices, Post, Cancel, Buy, the cheapest listings), the watch
-- list (RW wide) - each the window's whole height, PAD from the edges and GAP apart.
-- 0.99.487 (sketch A, docs/mockups/trader-v2/make.js): a title bar TITLE_H high, the columns from TOP, PAD from the
-- edges and GAP apart, FOOT left under them; the side columns SIDE_MIN to SIDE_MAX wide (TR.Side), the chart's
-- between. The look is TraderSkin.lua's.
local PAD, TOP, GAP, TITLE_H, FOOT = 12, 44, 12, 32, 12
local SIDE_MIN, SIDE_MAX, SIDE_SHARE = 330, 420, 0.2386
-- the order panel: its padding; a cheapest listings' row, and how many at most (0.99.505, report 20261212-163404, "...": at 15 the largest window left a fifth of the panel empty under Post - the listings take
-- what the height leaves now, 20 rows there; the wheel moves through the rest)
local PANEL_PAD, LADDER_STEP, LADDER_MAX = 12, 22, 40
local CHART_HEAD = 48       -- the chart's panel: the item's line over the chart
local LIST_ROWS_Y = 96      -- the watch list's first row (under the heading, the search and the column heads)
-- a watch row's columns: their right edges from the row's right (0.99.489: Bags between Listed and You)
-- (0.99.507: the price is written with its copper - "1,279g 88s 90c" is 110 wide, "72g" 30. Listed, Have and You
-- stand closer, and a row's name takes what its own price leaves: PRICE_MIN at least, and PRICE_GAP between them for
-- the spinner. Before, every price had 72 and "27g 98s 96c" would lie over the name.)
local COL_PRICE, COL_UNITS, COL_BAGS, COL_STATE = 136, 94, 64, 8
local PRICE_MIN, PRICE_GAP = 40, 20
local NAME_ROOM = COL_PRICE + PRICE_MIN + PRICE_GAP -- what the columns take of a row's width, right of the name, at least
local INDENT = 14     -- an item in a folder stands this far in
local Skin = ns.TraderSkin
local TABS_MIN, TABS_MAX = 200, 320 -- the panel under the chart (with its buttons' row)
-- Forever's post durations (the Sell page's Duration setting, AuctionHouse.lua: 1 = 2 h, 2 = 8 h, 3 = 24 h)
local DURATIONS = { { value = 1, label = "2 h" }, { value = 2, label = "8 h" }, { value = 3, label = "24 h" } }
local ROW_H, ROW_STEP, SUGGEST = 26, 27, 8
-- The snipes' list under the watch list (0.99.480, the user: "..."): its head, a row's step and
-- height, the fewest and the most rows, the listings its tooltip shows.
local SNIPE_STEP, SNIPE_ROW_H, SNIPE_MIN, SNIPE_MAX, TIP_ROWS = 36, 34, 3, 8, 14
local SNIPE_ALERT = 28 -- (0.99.492) the line under the snipes' heading: the shown item's own alert price
local WATCH_FULL = 96 + 24 + 20 * 27 -- the watch list's height with every row of a full list
local OUT_WAIT = 5 -- seconds the watch stands still after a press that buys or posts, at most (and 1.5 more per item posted)
local GREEN, YELLOW, RED = { 0.25, 0.9, 0.35 }, { 1, 0.82, 0 }, { 1, 0.45, 0.4 }
local STATUS = { lowest = { "Low", GREEN }, tied = { "Tied", YELLOW }, undercut = { "Under", RED } }
local UNITS = { { key = "gold", copper = 10000, icon = "Interface\\MoneyFrame\\UI-GoldIcon" },
	{ key = "silver", copper = 100, icon = "Interface\\MoneyFrame\\UI-SilverIcon" },
	{ key = "copper", copper = 1, icon = "Interface\\MoneyFrame\\UI-CopperIcon" } }

local win           -- the window once built
local selected      -- the item the chart and the box are about
local frameIndex = 3 -- TD.FRAMES: 1 h to start with (web data shows at once)
local step          -- copper the player moved the post price by (nil: the default)
local typed         -- the post price the player wrote, in copper (nil: it follows the listings)
local confirm       -- { location, price }: the server asked to confirm a post
-- 0.99.503 (report 20261212-061154: "..."): another of the
-- realm's houses whose downloaded prices the window shows - "horde", "alliance" or "neutral"; nil: the house you
-- stand at. A VIEW only: the list, the chart and the order panel show that house's web prices, and the order
-- panel's Post, Buy and Cancel send nothing from it. The snipes and the tabs of your own auctions stay with the
-- house you stand at, and so does everything the watch measures (TD.Normal, the snipes, the buy question).
local view
local HOUSES = { { key = "horde", label = "Horde", width = 58 }, { key = "alliance", label = "Alliance", width = 70 }, { key = "neutral", label = "Blackwater", width = 86 } }
local function ViewHouse() return view or TD.Here() end
HOUSES.names = {}
for _, def in ipairs(HOUSES) do HOUSES.names[def.key] = def.label end
-- (0.99.494) a Buy press that was asked about first - a price far over the item's normal price, or no price history
-- (PlaceBuy, below): { item, unit, cap, at, why }. The question holds for BUY_ASK_HOLD s after the first press; a
-- press meanwhile buys nothing, and the button counts the seconds down. (0.99.514, report 20261213-140427 "...": each press started the five seconds again, so they never ended for who kept pressing.)
-- After the hold the button reads "Buy anyway" for BUY_ASK_KEEP s.
local buyAsk
local BUY_ASK_HOLD, BUY_ASK_KEEP = 5, 15
-- The question that stands for a bid of `unit` for the item (nil: none), and whether it still holds.
local function BuyAsked(itemID, unit)
	if not (buyAsk and buyAsk.item == itemID and buyAsk.unit == unit and GetTime() - buyAsk.at < BUY_ASK_HOLD + BUY_ASK_KEEP) then return nil end
	return buyAsk, GetTime() - buyAsk.at < BUY_ASK_HOLD
end
-- The seconds the question still holds (the button counts them down).
local function BuyHold() return buyAsk and math.max(1, math.ceil(BUY_ASK_HOLD - (GetTime() - buyAsk.at) - 0.1)) or BUY_ASK_HOLD end
local note, noteUntil
-- (0.99.486, layout A of the sketch "...") the panel under the chart: "mine" (your auctions),
-- "sold" (sales heard), "log" (every purchase and sale); how far its list is scrolled
local tabView, logOffset = "mine", 0
local LOG_FOOT = 50 -- the numbers under the list
local LOG_ROW, LOG_TOP, LOG_EACH = 20, 30, 640 -- a log row's height, the first row's y, the width from which "Each" has room
local hovered       -- the candle under the pointer

local Money = ns.Money
-- Short: two coin units at most - for sums, averages and what is measured against them. (0.99.507, the user's yes of
-- 2026-12-12 to "...": he undercuts by one copper, and 29g 98s 96c read "29g
-- 99s" in the list, My auctions and the line under the price.) The price of one listing or one auction is written
-- whole, with its copper (Money): the list's Lowest, My auctions, Sold, a lot in Bought and the Log, the line under
-- the price, Buy's own price and the offer to post again.
local function Short(copper) return GetMoneyString(ns.AuctionPrices.CompactCopper(copper), true) end
-- How old a web price is, in words: "23 min old", "3 h old", "2 d old".
function TR.AgeText(seconds)
	if seconds < 5400 then return math.max(1, math.floor(seconds / 60 + 0.5)) .. " min old" end
	if seconds < 172800 then return math.floor(seconds / 3600 + 0.5) .. " h old" end
	return math.floor(seconds / 86400 + 0.5) .. " d old"
end
-- An item's name, asked of the game once (0.99.493: every repaint and every comparison of a sort asked again -
-- tens of thousands of calls a minute with a long list).
local names = {}
local function ItemName(itemID)
	local name = names[itemID]
	if name then return name end
	name = Plain(ns.Call(C_Item.GetItemInfo, itemID), "string")
	if name then names[itemID] = name end
	return name or ("item " .. itemID)
end
local out -- the press that waits for its answer (Out, below)
local function Say(text, seconds) note, noteUntil = text, GetTime() + (seconds or 6) end

-- A box being written in (a price, the count, Buy under, a folder's name) is finished: the game keeps the keyboard
-- in a box until it is told to let go. Its number counts before a press acts and before an arrow moves it, and a
-- click elsewhere in the window ends the writing. discard: what was written is thrown away - before another item is
-- shown or Auto is pressed, where the boxes come to mean something else (a half-written "40" for one card must
-- never be posted as the next card's price).
local function Unfocus(discard)
	local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
	if type(focus) ~= "table" or not rawget(focus, "traderField") then return end
	if discard then focus.left = true end
	focus:ClearFocus()
end
TR.Unfocus = Unfocus

-- The bags, read once per change (0.99.489: the list's Bags column asks for every row at every repaint): count =
-- itemID -> how many the bags hold, first = itemID -> the first slot that holds it and is not locked. Read again
-- after BAG_UPDATE_DELAYED, ITEM_LOCK_CHANGED and when the window opens (TR.BagsChanged).
local bagSnap
function TR.BagsChanged() bagSnap = nil end
-- The first bag slot that holds the item and is not locked, and how many of it the bags hold.
function TR.InBags(itemID)
	if not bagSnap then
		bagSnap = { count = {}, first = {} }
		for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
			for slot = 1, Plain(ns.Call(C_Container.GetContainerNumSlots, bag), "number") or 0 do
				local info = ns.Call(C_Container.GetContainerItemInfo, bag, slot)
				local id = type(info) == "table" and Plain(info.itemID, "number")
				if id then
					bagSnap.count[id] = (bagSnap.count[id] or 0) + (Plain(info.stackCount, "number") or 1)
					if not bagSnap.first[id] and not Plain(info.isLocked, "boolean") then bagSnap.first[id] = { bag = bag, slot = slot } end
				end
			end
		end
	end
	return bagSnap.first[itemID], bagSnap.count[itemID] or 0
end
-- How many of the item you have (0.99.494, report 20261212-033652: "..."): this character's bags, mailbox (as last read, and bought since: TD.InMail) and bank (as the Bank view saw
-- it last), and what your other characters hold as the item tooltip's "Owned" counts it (bags, bank, mailbox; none
-- without that module's records). Then this character's bags, its bank, and the others' sum. Post takes from the
-- bags only.
local OTHERS_FROM = { bags = true, bank = true, mail = true, worn = false }
function TR.Have(itemID)
	local _, bags = TR.InBags(itemID)
	local bank = ns.BankView and ns.BankView.TooltipCount and tonumber(ns.Call(ns.BankView.TooltipCount, itemID)) or 0
	local others = 0
	local parts = ns.Owned and ns.Owned.Lines and ns.Call(ns.Owned.Lines, itemID, OTHERS_FROM, false)
	for _, part in ipairs(type(parts) == "table" and parts or {}) do
		if not part.me then others = others + (tonumber(part.total) or 0) end
	end
	return bags + TD.InMail(itemID) + bank + others, bags, bank, others
end

-- What the buttons may do for an item's state (TraderData.State): the post price, how many of yours are undercut,
-- and whether the cheapest of somebody else's may be bought (at or under the item's "buy under" price).
-- (0.99.489) typed: a price the player wrote (copper) - it stands as written, whatever the listings say, and also
-- for an item nobody lists or the watch has not looked at yet.
-- (0.99.494) floor: the price Post never goes under by itself (TD.Floor) - a price that follows the listings or was
-- moved by the arrows stops at it (plan.floored); a written one stands, and Post asks about it once. buyCount and
-- buySum: how many of somebody else's stand at or under "buy under" and what they cost together - what a run of
-- Buy presses takes, one after the other. buyWait: the price Buy goes on at once the item's search has answered.
-- The watch list's You word: "Low", "2 Low" (both are), "1/8 Low" (one of your eight is).
function TR.StateWord(status, up, best)
	local word = STATUS[status][1]
	if up <= 1 then return word end
	return (best >= up and up or (best .. "/" .. up)) .. " " .. word
end

-- The seller's name on a listing: a whisper to them opens in the chat, as Blizzard's own menus open one.
function TR.Whisper(name)
	local util = _G.ChatFrameUtil
	local send = type(util) == "table" and util.SendTell or _G.ChatFrame_SendTell
	if name and type(send) == "function" then send(name) end
end

-- The game's tooltip of an item beside one of the window's frames.
function TR.ItemTip(owner, itemID)
	if not itemID then return end
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip:SetItemByID(itemID)
	GameTooltip:Show()
end
-- A frame that only listens for the pointer: a click on it still goes to the window under it. of(frame): its item.
function TR.TipOn(frame, of)
	frame:EnableMouse(true)
	if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
	frame:SetScript("OnEnter", function(self) TR.ItemTip(self, of(self)) end)
	frame:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
end

-- limit (0.99.524): how many a pick still takes, the cheapest first (TD.PickLeft); nil: all at or under the price.
function TR.Plan(s, under, moved, typed, floor, limit)
	local plan = { price = typed, mine = false, undercut = 0, buy = nil, buyCount = 0, buySum = 0 }
	if not s then return plan end
	local base, mine, other = ns.AuctionSellBox.Base(s.rows)
	plan.mine = mine
	-- 0.99.493 (review): a price moved by the arrows is an offset from SOMEBODY ELSE's lowest. It was an offset from
	-- the base - and once your own post was the cheapest, the base was your own price: one silver down, then Post,
	-- Post, Post walked the price down a silver and a copper each time.
	if typed then plan.price = typed
	elseif moved and other then plan.price = math.max(1, other + moved)
	else plan.price = ns.AuctionSellBox.Price(base, mine, moved) end
	if floor and not typed and plan.price and plan.price < floor then plan.price, plan.floored = floor, true end
	for _, auction in ipairs(s.mine or {}) do
		if s.other and auction.unit > s.other then plan.undercut = plan.undercut + 1 end
	end
	if under and limit ~= 0 and s.other and s.other <= under and s.cheapest and not s.commodity then
		if s.cheapest.auctionID then
			plan.buy = { id = s.cheapest.auctionID, bid = s.cheapest.bid or s.cheapest.unit, unit = s.other }
		else
			-- (0.99.497) the cheapest row has more of its auctions left, under ids the item's next search tells
			-- (TD.DropRow): Buy waits for that search - it does not go on to a dearer row meanwhile
			plan.buyWait = s.other
		end
	end
	if under and not s.commodity then
		for _, row in ipairs(s.rows or {}) do
			local unit = Plain(row.unit, "number")
			if unit and unit > 0 and unit <= under and not row.own then
				-- (0.99.497, report 20261212-060545, "...": "9 under it, 76g" over forty cards for 339g)
				-- a row is every auction alike of one seller: its quantity is how many cards, its bid the price of one
				local n = math.max(1, Plain(row.quantity, "number") or 1)
				if limit then n = math.max(0, math.min(n, limit - plan.buyCount)) end
				plan.buyCount, plan.buySum = plan.buyCount + n, plan.buySum + (Plain(row.bid, "number") or unit) * n
			end
		end
	end
	return plan
end

-- The window's size for a screen (UIParent's units): most of it, within 1000 x 640 and 1760 x 1000; and the item
-- panel's width in a window that wide.
function TR.Size(screenW, screenH)
	local w = math.max(1000, math.min(1760, math.floor(screenW * 0.84)))
	local h = math.max(640, math.min(1000, math.floor(screenH * 0.86)))
	return w, h, TR.Side(w)
end

-- (0.99.487) a side column's width in a window that wide: sketch A's 420 at 1760, never under SIDE_MIN.
function TR.Side(w) return math.max(SIDE_MIN, math.min(SIDE_MAX, math.floor(w * SIDE_SHARE + 0.5))) end

-- (0.99.487) the theme the options chose (auction.traderTheme), the default for a profile without it.
function TR.Theme() return Skin.Name(A.db and A.db.traderTheme) end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

-- A Darkmoon card's number on one of the window's icons (0.99.491: the cards' icons are all alike): the bags' badge
-- (BagMarks.lua, Bags.NewCard), in the icon's size.
local function NewCard(parent, icon, size)
	return ns.BagMarks and ns.BagMarks.NewCard and ns.BagMarks.NewCard(parent, icon, size) or CreateFrame("Frame", nil, parent)
end
local function CardMark(badge, itemID)
	if badge.SetCard then badge:SetCard(itemID) end
end

-- What a candle's own purchases and sales went for is the chart's card beside the candle since 0.99.625
-- (TraderChart.lua, "The card": a row a price, how many beside it). The line it was before, over the chart: "you
-- bought 3 at 7g, 3 at 7.68g" (0.99.498), a range past four prices ("30 at 1.88g to 15.99g", report 20261224-030620:
-- "..."), then a sum and an average (0.99.624) - the user,
-- 2026-12-26: "...", and not on one long line.

local function PaintHeader()
	if not win then return end
	-- (0.99.501: the item's icon and name stand at the order panel's head)
	win.name:SetText(selected and ItemName(selected) or "Pick an item in the list")
	win.icon:SetTexture(selected and TR.Icon(selected) or "Interface\\Icons\\INV_Misc_Coin_17")
	CardMark(win.iconCard, selected)
	local c = hovered or (win.chart.candles[#win.chart.candles])
	if selected and c then
		local color = c.c >= c.o and "|cff26a699" or "|cffef5350"
		win.ohlc:SetText(("%s   O %s   H %s   L %s   C %s%s|r   %s%s listed"):format(Chart.TimeText(c.t, win.chart.seconds),
			Chart.Short(c.o), Chart.Short(c.h), Chart.Short(c.l), color, Chart.Short(c.c), c.v and (c.v .. " sold   ") or "", tostring(c.q or 0)))
	else
		win.ohlc:SetText("") -- (the chart's own middle says why it is empty)
	end
	for index, button in ipairs(win.frames) do
		if index == frameIndex then button:LockHighlight() else button:UnlockHighlight() end
	end
end

-- A sale's or an auction's state as the panel shows it: lowest / tied / under by how much.
local function StateText(unit, other)
	if not other or unit < other then return "|cff5fd47aLowest|r" end
	if unit == other then return "|cffffd100Tied|r" end
	return "|cffff6b5eUnder by " .. Money(unit - other) .. "|r"
end

-- Your auctions on sale: { id = the auction, itemID, unit, other = somebody else's lowest, known = the watch has
-- looked at the item (its state can be told), left = seconds it has left }.
-- (0.99.488) From the game's own list of your auctions once it is read (TraderData.lua: every item, the time left,
-- none that is sold); before that, the watched items' as the watch last saw them.
local function MyAuctions()
	local list = {}
	local owned = TD.Owned()
	if owned.at then
		for _, a in ipairs(owned.list) do
			if not a.sold and a.unit then
				local s = TD.State(a.itemID)
				local unit, known = a.unit, s ~= nil and s.at ~= nil
				-- (sold by the unit: the game's amount may be for one or for the stack - the price each is the one the
				-- watch matched against the listings, TraderData.lua Recount; without it the state is not told)
				if s and s.commodity then
					known = false
					for _, mine in ipairs(s.mine or {}) do
						if mine.id == a.id then unit, known = mine.unit, true break end
					end
				end
				list[#list + 1] = { id = a.id, itemID = a.itemID, unit = unit, left = a.left, other = s and s.other, known = known,
					n = s and s.commodity and known and a.quantity or 1 }
			end
		end
	else
		for _, itemID in ipairs(TD.Watched()) do
			local s = TD.State(itemID)
			for _, auction in ipairs(s and s.mine or {}) do
				list[#list + 1] = { id = auction.id, itemID = itemID, unit = auction.unit, other = s.other, known = true }
			end
		end
	end
	table.sort(list, function(a, b)
		local ua, ub = a.other and a.unit > a.other or false, b.other and b.unit > b.other or false
		if ua ~= ub then return ua end -- the undercut ones first
		if a.itemID ~= b.itemID then return ItemName(a.itemID) < ItemName(b.itemID) end
		if a.unit ~= b.unit then return a.unit < b.unit end
		return (a.id or 0) < (b.id or 0)
	end)
	return list
end
TR.MyAuctions = MyAuctions

-- The time an auction has left, short: "23 h", "40 m".
local function LeftText(seconds)
	if seconds >= 3600 then return ("%d h"):format(math.floor(seconds / 3600)) end
	return ("%d m"):format(math.max(1, math.floor(seconds / 60)))
end

-- The Log (the Log button; a time frame's button brings the chart back): every purchase and sale the purchase log
-- holds, on every character, newest first - when, bought or sold, the item, the price of one, the lot's price. The
-- wheel scrolls it. It is the only place they are shown besides the item panel's sums.
-- The panel under the chart (0.99.486): one list, three views. Each row: when, a word, the item, a middle column, the
-- right column. The wheel scrolls it.
--   My auctions: the watched items' auctions of yours as the watch last saw them, the undercut ones first - the item,
--     its state (Lowest / Tied / Under by), its price.
--   Sold: the sales the game announced (TraderSales.lua), newest first - when, the item, the price you posted it at
--     (or "by mail" when the Trader did not post it).
--   Log: every purchase and sale the purchase log holds, on every character (Bought.lua), as since 0.99.481.
-- (0.99.488, report 20261211-235445: "...") a My auctions
-- row has its own Cancel at its right end (CANCEL_W wide; the price and the time left stand left of it) and shows
-- how long the auction has left.
-- 0.99.499 (report 20261212-060859: "..."): the views show the shown item only - and Bought is a view of its own - unless the button beside the tabs
-- is turned to all items (the store's traderScope, "all"; kept for the next visit and every character).
local HEADS = { mine = { "State", "Item", "Time left", "Price" }, bought = { "When", "Item", "Each", "Total" }, sold = { "When", "Item", "", "Price" },
	log = { "When", "Item", "Each", "Total" } }
local function Scope() return A.Store().traderScope == "all" and "all" or "item" end
TR.Scope = Scope
-- CANCEL_ONE: the word on a button that takes one auction down - an action of its own, not a dialog's second
-- answer (docs/harness/answers.lua looks for those by their word).
local CANCEL_W, CANCEL_ONE = 58, "Cancel"
-- the chart panel's width from which the tabs have their whole words, and the ticks their words; from TABS.words the
-- ticks' whole words (0.99.508: two ticks - measured, the widths in BuildWindow's own note)
local TABS = { room = 540, tight = 400, words = 640 } -- (one table: BuildWindow is near Lua's 60 upvalues)
local OHLC_ROOM = 300                  -- the room left of the time frame buttons the candle's line needs at the chart's head
-- The marked lines and the numbers under the list - the marked lines', else every listed one's (TraderList.lua). Alone
-- while the mouse drags over the lines.
function TR.PaintMarks()
	local log = win.log
	local rows = log.list or {}
	local marked = TL.Marked(rows)
	for _, row in ipairs(log.rows) do
		local e = row.at and rows[row.at]
		row.mark:SetShown(e ~= nil and TL.Has(e.key))
		row.bar:SetShown(e ~= nil and TL.Has(e.key))
	end
	local facts = #rows > 0 and TL.Facts(tabView, #marked > 0 and marked or rows, #marked > 0) or {}
	for index, cell in ipairs(log.facts) do
		local f = facts[index]
		cell.label:SetText(f and f.label or "")
		local text = ""
		if f and f.n then
			text = tostring(f.n) .. ((f.under or 0) > 0 and ("   |cffff6b5e" .. f.under .. " under|r") or "")
		elseif f and f.gain then
			text = (f.gain >= 0 and "|cff5fd47a+" or "|cffff6b5e-") .. Short(math.abs(f.gain)) .. "|r"
		elseif f then
			text = f.c and Money(math.floor(f.c)) or "-"
		end
		cell.value:SetText(text)
		-- (a sum wider than its place: in its two largest coins)
		if f and f.c and (Plain(cell.value:GetUnboundedStringWidth(), "number") or 0) > cell.value:GetWidth() then cell.value:SetText(Short(f.c)) end
	end
	log.range:SetText(#marked > 0 and ("|cffffd100%d of %d selected|r"):format(#marked, #rows)
		or #rows > #log.rows and ("%d-%d of %d"):format(logOffset + 1, math.min(#rows, logOffset + #log.rows), #rows) or "")
end

-- The line under the pointer while the button is held; over or under the list it scrolls that way.
function TR.DragMarks()
	local log = win and win.log
	if not log then return end
	local rows = log.list or {}
	if not IsMouseButtonDown("LeftButton") or not log:IsVisible() then
		log.drag:Hide()
		TL.Up()
		TR.PaintMarks()
		return
	end
	local _, y = GetCursorPosition()
	y = y / log:GetEffectiveScale()
	local first, count = log.rows[1], math.min(#log.rows, #rows - logOffset)
	local line = math.floor((first:GetTop() - y) / LOG_ROW) + 1
	local now = GetTime()
	if (line < 1 or line > #log.rows) and now - (log.scrolled or 0) > 0.06 then
		local to = math.max(0, math.min(#rows - #log.rows, logOffset + (line < 1 and -1 or 1)))
		log.scrolled = now
		if to ~= logOffset then
			logOffset = to
			TR.PaintTabs()
			rows = log.list
		end
	end
	if TL.Over(rows, logOffset + math.max(1, math.min(count, line))) then TR.PaintMarks() end
end
function TR.PressLine(row)
	TR.Unfocus()
	if not row.at then return end
	TL.Down(win.log.list, row.at, IsShiftKeyDown(), IsControlKeyDown())
	GameTooltip:Hide()
	win.log.drag:Show()
	TR.PaintMarks()
end

-- Today's lines, or all of them (kept for the next visit, every character's).
function TR.SetPeriod(today)
	A.Store().traderPeriod = today and "today" or nil
	logOffset = 0
	TL.Clear()
	TR.PaintTabs()
end

local function PaintTabs()
	if not (win and win.log) then return end
	local log = win.log
	local rows, empty
	-- the item the views are narrowed to (nil: every item), and whether a ledger line is of it (a sale by mail may name
	-- the item alone, without its id)
	local only = selected ~= nil and Scope() == "item" and selected or nil
	local onlyName = only and ItemName(only) or nil
	local function Of(id, name) return only == nil or id == only or (id == nil and name ~= nil and name == onlyName) end
	local today = A.Store().traderPeriod == "today"
	if tabView == "mine" then
		rows = {}
		for _, a in ipairs(MyAuctions()) do
			if Of(a.itemID) then
				rows[#rows + 1] = { key = a.id or (a.itemID .. ":" .. a.unit), kind = "up", id = a.itemID, n = a.n or 1, c = a.unit * (a.n or 1),
					f = math.floor(a.unit * (a.n or 1) * ns.AuctionPrices.Cut()), under = a.other ~= nil and a.unit > a.other, a = a }
			end
		end
		empty = only and "None of this item is yours on sale" or "None of the watched items is yours on sale"
	else
		rows = TL.Rows(tabView, today and TL.Midnight() or nil, Of)
		local word = tabView == "bought" and "bought" or tabView == "sold" and "sold" or "bought or sold"
		empty = "Nothing " .. word .. (only and " of this item" or "") .. (today and " today" or " yet")
	end
	log.list = rows
	local heads = HEADS[tabView]
	for index, head in ipairs(log.heads) do head:SetText(heads[index]) end
	-- the two right columns make room for a row's Cancel in My auctions
	local shift = tabView == "mine" and CANCEL_W + 8 or 0
	if log.shift ~= shift then
		log.shift = shift
		local function At(fs, parent, x, y)
			fs:ClearAllPoints()
			fs:SetPoint("TOPRIGHT", parent, "TOPLEFT", x - shift, -y)
		end
		At(log.heads[3], log, log.right - 120, 8)
		At(log.heads[4], log, log.right, 8)
		for _, row in ipairs(log.rows) do
			At(row.each, row, log.right - 120, 3)
			At(row.total, row, log.right, 3)
		end
	end
	logOffset = math.max(0, math.min(logOffset, #rows - #log.rows))
	for index, row in ipairs(log.rows) do
		local e = rows[index + logOffset]
		row.at = e and index + logOffset or nil
		row:SetShown(e ~= nil)
		if e then
			local a, many = e.a, e.n > 1 and not e.a
			-- (My auctions: the state in the first column - it shows in a narrow window too)
			row.when:SetText(a and (a.known and StateText(a.unit, a.other) or "") or not a and Chart.TimeText(e.t, tabView == "sold" and 60 or 3600) or "")
			row.kind:SetText(tabView ~= "log" and "" or e.kind == "buy" and "|cff59b3ffBought|r" or "|cffffd100Sold|r")
			row.icon:SetTexture(e.id and TR.Icon(e.id) or 134400)
			row.name:SetText((e.id and ItemName(e.id) or e.name or "?") .. (e.n > 1 and ("  x" .. e.n) or ""))
			row.each:SetText(a and (a.left and LeftText(a.left) or "") or many and e.c and Short(e.c / e.n) or "")
			row.total:SetText(a and Money(a.unit) or e.c and Money(e.c) or "|cff9d9d9dby mail|r")
			-- (0.99.507) the name ends where the row's own right columns begin - a price with its copper is wider
			-- than the room the build gave it in a narrow window; with no room for a name the icon alone names the item
			local edge = log.right - shift - math.ceil(Plain(row.total:GetStringWidth(), "number") or 0)
			if row.each:IsShown() and (e.each or "") ~= "" then
				edge = math.min(edge, log.right - 120 - shift - math.ceil(Plain(row.each:GetStringWidth(), "number") or 0))
			end
			local room = math.min(log.nameW, edge - log.nameX - 8)
			row.name:SetShown(room >= 24)
			row.name:SetWidth(math.max(24, room))
			row.icon:SetShown(edge - log.nameX >= -2)
			row.auction, row.tipItem = a and a.id and a or nil, e.id
			row.cancel:SetShown(row.auction ~= nil)
			row.cancel:SetEnabled(out == nil)
		end
	end
	log.empty:SetText(empty)
	log.empty:SetShown(#rows == 0)
	for _, b in ipairs(log.periods) do
		b:SetShown(tabView ~= "mine")
		if b.today == today then b:LockHighlight() else b:UnlockHighlight() end
	end
	TR.PaintMarks()
	for _, tab in ipairs(win.tabButtons or {}) do
		if tab.view == tabView then tab:LockHighlight() else tab:UnlockHighlight() end
	end
	if win.scope then
		local item = Scope() == "item"
		win.scope:SetText(win.scope.narrow and (item and "Item" or "All") or (item and "This item" or "All items"))
	end
	-- (0.99.498) the shown item's own sound
	if win.saleSound then
		win.saleSound:SetChecked(selected ~= nil and ns.TraderSales.SoundOn(selected))
		win.saleSound:SetEnabled(selected ~= nil)
	end
	if win.cutSound then
		win.cutSound:SetChecked(selected ~= nil and not TD.CutQuiet(selected))
		win.cutSound:SetEnabled(selected ~= nil)
	end
end

TR.PaintTabs = PaintTabs

local function PaintChart()
	if not win then return end
	local frame = TD.FRAMES[frameIndex]
	-- (0.99.503: the house shown - its web rows; your own marks and the watch's looks only for the house you stand at)
	win.chart:SetEmpty(selected and (view and "No web prices of this house for this one"
		or frame.seconds < 3600 and "Minute candles come from the watch:\nthey fill while this window is open"
		or (TD.WebCredit() and "No prices yet for this one"
			or "Hours and days of prices can be downloaded:\nrun Tools\\SpookieTraderData.bat in the SpookieUI folder,\nthen /reload")) or "Add an item to watch:\nsearch, Bags, or drop it here")
	win.chart:SetMarks(selected and not view and TD.Marks(selected) or {})
	win.chart:SetCandles(selected and TD.Candles(selected, frame.seconds, ViewHouse()) or {}, frame.seconds)
	PaintHeader()
end

-- An item's icon (the question mark while the client does not know it).
function TR.Icon(itemID)
	local icon = (select(5, ns.Call(C_Item.GetItemInfoInstant, itemID)))
	return Plain(icon) or 134400
end

-- The list's order (reports 20261210-045734, -045743: "...", "I should be able to click on these
-- up here to sort by name, price, listed"): by a column, kept for the next visit (the store's traderSort: "name",
-- "price", "listed" or "you", with "-" in front for the other way round). By name to start with.
local YOU_RANK = { undercut = 1, tied = 2, lowest = 3, none = 4 }
function TR.Sorted(order, sort)
	local key, down = (sort or "name"):match("^(%-?)(%a+)$")
	key, down = down, key == "-"
	local out, value = {}, {}
	for index, itemID in ipairs(order) do
		out[index] = itemID
		local s = TD.State(itemID)
		-- (before this visit's first answer: what the watch saw last, so the list does not reshuffle as answers come)
		local known, lastPrice, lastUnits = s and s.at, nil, nil
		-- (0.99.503: another house's view sorts by the prices it shows)
		if view then
			known = nil
			lastPrice, lastUnits = TD.WebLast(itemID, view)
		elseif not known then lastPrice, lastUnits = TD.Last(itemID) end
		if key == "price" then value[itemID] = known and s.lowest or lastPrice or math.huge
		elseif key == "listed" then value[itemID] = known and s.units or lastUnits or -1
		elseif key == "you" then value[itemID] = YOU_RANK[s and s.status or "none"] or 4
		elseif key == "bags" then value[itemID] = -(TR.Have(itemID))
		else value[itemID] = ItemName(itemID) end
	end
	table.sort(out, function(a, b)
		if value[a] ~= value[b] then
			if down then return value[a] > value[b] end
			return value[a] < value[b]
		end
		return a < b
	end)
	return out
end
local function Sort() return Plain(A.Store().traderSort, "string") or "name" end

-- The list's lines, in order (0.99.489): each folder's head with its items under it while it is open, then the items
-- without a folder; the items of a folder, and the loose ones, in the list's sort.
--   { folder = f, items = { itemID } } or { itemID = id, inFolder = the folder's id or nil }
function TR.Lines(order, sort)
	local lines, by, loose = {}, {}, {}
	for _, itemID in ipairs(TR.Sorted(order, sort)) do
		local id = TD.FolderOf(itemID)
		if id then
			by[id] = by[id] or {}
			by[id][#by[id] + 1] = itemID
		else
			loose[#loose + 1] = itemID
		end
	end
	for _, f in ipairs(TD.Folders()) do
		local items = by[f.id] or {}
		lines[#lines + 1] = { folder = f, items = items }
		if not f.closed then
			for _, itemID in ipairs(items) do lines[#lines + 1] = { itemID = itemID, inFolder = f.id } end
		end
	end
	for _, itemID in ipairs(loose) do lines[#lines + 1] = { itemID = itemID } end
	return lines
end

local listOffset = 0 -- how far the list is scrolled, in lines
local renaming       -- the folder whose name is being written (its id)

-- A folder's head: an arrow (open or closed), its name, how many items it holds; closed, how many of them have one
-- of yours undercut, and the snipe's red when one of them has a snipe.
local function PaintFolder(row, line)
	local f = line.folder
	local under, alert = 0, false
	for _, itemID in ipairs(line.items) do
		local s = TD.State(itemID)
		if s and s.status == "undercut" then under = under + 1 end
		if s and s.alert then alert = true end
	end
	row.fold:SetTexture(f.closed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
	row.fname:SetText(f.name)
	row.fname:SetShown(renaming ~= f.id)
	row.fcount:SetText((f.closed and under > 0 and ("|cffff7366" .. under .. " under|r   ") or "") .. #line.items)
	row.alert:SetShown(f.closed == true and alert)
end

local function PaintItem(row, line)
	local itemID = line.itemID
	local s = TD.State(itemID)
	local indent = line.inFolder and INDENT or 0
	if row.indent ~= indent then
		row.indent = indent
		row.icon:SetPoint("LEFT", 6 + indent, 0)
		row.name:SetPoint("LEFT", 32 + indent, 0)
	end
	-- (the fifth answer alone: Plain takes a type as its second argument, and the class ID stood there - every
	-- icon was the question mark, report 20261210-045654)
	row.icon:SetTexture(TR.Icon(itemID))
	CardMark(row.card, itemID)
	row.name:SetText(ItemName(itemID))
	if view then
		-- (0.99.503) another house: what the web data saw there last - "none" when it is not listed there now, "-"
		-- when the data has nothing of it
		local webPrice, webUnits = TD.WebLast(itemID, view)
		row.price:SetText(webPrice and Money(webPrice) or webUnits and "none" or "-")
		row.units:SetText(webUnits and tostring(webUnits) or "")
	elseif s and s.at then
		row.price:SetText(s.lowest and Money(s.lowest) or "none")
		row.units:SetText(tostring(s.units))
	else
		-- (0.99.488) not looked at yet this visit: what the watch saw last, muted, until its answer comes
		local lastPrice, lastUnits = TD.Last(itemID)
		local muted = Skin.Code("muted")
		row.price:SetText(lastPrice and (muted .. Money(lastPrice) .. "|r") or "...")
		row.units:SetText(lastPrice and (muted .. tostring(lastUnits or 0) .. "|r") or "")
	end
	-- (0.99.507) the name ends where this row's price begins
	local priceW = math.max(PRICE_MIN, math.ceil(Plain(row.price:GetStringWidth(), "number") or 0))
	local nameW = math.max(20, row:GetWidth() - 32 - indent - COL_PRICE - priceW - PRICE_GAP)
	if row.nameW ~= nameW then
		row.nameW = nameW
		row.name:SetWidth(nameW)
	end
	ns.Widgets.FitText(row.name) -- ("Three of Element...": whole, a little smaller)
	-- (0.99.489, the user: "...") nothing where you have none.
	-- (0.99.492: "when I buy one I want the number to go up - it comes to my mailbox, which I count as my bag") the
	-- bags and the mailbox together: what the mailbox held when last read, and what was bought since (TD.InMail)
	-- (0.99.494: "add the bank's sum to this so I see the total I have") the bank too, and your other characters: TR.Have
	local have = TR.Have(itemID)
	row.bags:SetText(have > 0 and tostring(have) or "")
	local status = s and STATUS[s.status]
	local under = 0
	if s and s.status == "undercut" then
		for _, auction in ipairs(s.mine or {}) do if auction.unit > s.other then under = under + 1 end end
	end
	-- more than one up: how many of them the word is true for ("1/8 Low", TR.StateWord); undercut: how many are under
	local up, best = 0, 0
	if s and status then up, best = TD.Stand(s) end
	-- (your own auctions' state is of the house you stand at: blank in another house's view, and no alert or spinner)
	row.state:SetText(view and "" or under > 0 and (under .. " under") or status and TR.StateWord(s.status, up, best) or "")
	ns.Widgets.FitText(row.state)
	if status then row.state:SetTextColor(status[2][1], status[2][2], status[2][3]) end
	row.pick:SetShown(itemID == selected)
	row.pickBar:SetShown(itemID == selected)
	row.alert:SetShown(not view and s and s.alert or false)
	row.spin:SetShown(not view and TD.Asking(itemID))
end

local function PaintList()
	if not win then return end
	local order = TD.Watched()
	local lines = TR.Lines(order, Sort())
	listOffset = math.max(0, math.min(listOffset, #lines - #win.rows))
	for _, head in ipairs(win.heads) do
		local now = Sort()
		local on = now == head.sort or now == "-" .. head.sort
		head.arrow:SetShown(on)
		if on then head.arrow:SetTexCoord(0, 0.5625, now:sub(1, 1) == "-" and 1 or 0, now:sub(1, 1) == "-" and 0 or 1) end
	end
	for index, row in ipairs(win.rows) do
		local line = lines[index + listOffset]
		row.line = line
		row.itemID = line and line.itemID or nil
		row:SetShown(line ~= nil)
		if line then
			local folder = line.folder ~= nil
			for _, part in ipairs(row.itemParts) do part:SetShown(not folder) end
			for _, part in ipairs(row.folderParts) do part:SetShown(folder) end
			if folder then
				row.pick:Hide()
				row.pickBar:Hide()
				row.spin:Hide()
				PaintFolder(row, line)
			else
				PaintItem(row, line)
			end
		end
	end
	win.listHint:SetShown(#order == 0 and #lines == 0)
	win.listCount:SetText((#order > 0 and (#order == 1 and "1 item" or (#order .. " items")) or "")
		.. (#lines > #win.rows and ("   %d-%d of %d"):format(listOffset + 1, listOffset + #win.rows, #lines) or ""))
	win.listFull:SetShown(#order > 0)
	TR.PaintAge()
end

-- The cheapest listings as the order panel lists them (0.99.501): the rows, and among them - when a post at `price`
-- would go up and the panel has GHOST_ROOM lines or more (a short panel keeps its few lines for the listings) - the
-- line that post would stand on: { unit, quantity = count, ghost = true }, over what is listed at the
-- same price (0.99.521, report 20261214-192058: at the top it says that you post at the lowest price).
local GHOST_ROOM = 4
function TR.Ladder(rows, price, count, room)
	local lines = {}
	for index = 1, rows and #rows or 0 do lines[index] = rows[index] end
	if price and room >= GHOST_ROOM then
		local at = #lines + 1
		for index, row in ipairs(lines) do
			if (Plain(row.unit, "number") or 0) >= price then at = index break end
		end
		table.insert(lines, at, { unit = price, quantity = count, ghost = true })
	end
	return lines
end

-- The list's foot: how old the oldest price on it is (0.99.488: it said "each item is checked about every 10 s",
-- which a list of twenty never was).
function TR.PaintAge()
	if not (win and win.listFull) then return end
	if view then
		local at = TD.WebAt(view)
		win.listFull:SetText(at and ("Web prices, " .. TR.AgeText(GetServerTime() - at)) or "No web prices")
		return
	end
	local age = TD.OldestAge()
	win.listFull:SetText(age and ("All checked within %d s"):format(math.max(1, math.ceil(age))) or "Checking...")
end

-- Another house's page of the order panel (0.99.503): the lowest listing where you stand and what the difference is
-- worth - bought here and sold there, bought there and sold here, each after the selling house's cut (5% at a
-- faction's house, 15% at Blackwater) - then that house's cheapest listings as the web data's order book has them.
-- It covers the panel's controls: nothing is bought or posted from a view.
--   What a sale would pay is NOT the lowest listing alone: a lone dear listing is no price anybody pays (the
--   site's own data of 2026-12-12: a card at 400g at Blackwater, one listed, none sold for days, 22g at home - "buy
--   here, sell there" would have read +318g; the user's word of 12-11 on prices far over the normal one). So: where
--   none sold in the last 24 hours the line says so and names no sum, and where buyers paid less on average than
--   the lowest listing asks, that average is the sale's price.
function TR.PaintAway(box, s)
	local away = box.away
	local here = TD.Here()
	away.title:SetText(HOUSES.names[view] .. ": web prices")
	local at = TD.WebAt(view)
	away.age:SetText(at and TR.AgeText(GetServerTime() - at) or "")
	local there, thereUnits
	if selected then there, thereUnits = TD.WebLast(selected, view) end
	local rows = {}
	if there then
		for _, level in ipairs(TD.WebRows(selected, "book", view) or {}) do
			if (level.p or 0) > 0 then rows[#rows + 1] = level end
		end
		table.sort(rows, function(a, b) return a.p < b.p end)
		if #rows == 0 then rows[1] = { p = there, n = thereUnits } end
	end
	for index, line in ipairs(away.lines) do
		local row = rows[index]
		line.price:SetText(row and Money(row.p) or "")
		line.units:SetText(row and ("x" .. (row.n or 1)) or "")
	end
	away.none:SetText(#rows == 0 and selected and (thereUnits and "None listed there now" or "No web prices of it there") or "")
	local mine = s and s.at and s.lowest or nil
	if selected and not (s and s.at) then mine = (TD.Last(selected)) end
	away.hereLabel:SetText(here and ("Lowest at " .. HOUSES.names[here]) or "Lowest here")
	away.here:SetText(mine and Money(mine) or selected and "-" or "")
	local P = ns.AuctionPrices
	-- buy: what one costs where it is bought; lowest: the lowest listing where it is sold, at `house`
	local function Gain(buy, lowest, house, where)
		if not (buy and lowest) then return selected and "-" or "" end
		local facts = TD.WebFacts(selected, house)
		if facts and facts.sold24 == 0 then return Skin.Code("muted") .. "none sold " .. where .. " in 24 h|r" end
		local sale = facts and facts.paid24 and facts.paid24 < lowest and facts.paid24 or lowest
		local left = math.floor(sale * (1 - (house == "neutral" and P.CUT_NEUTRAL or P.CUT))) - buy
		return (left >= 0 and "|cff5fd47a+" or "|cffff6b5e-") .. Short(math.abs(left)) .. "|r"
	end
	away.sellThere:SetText(Gain(mine, there, view, "there"))
	away.sellHere:SetText(Gain(there, mine, here, "here"))
	away.credit:SetText(TD.WebCredit() or "")
end

local function PaintBox()
	if not win then return end
	local box = win.box
	local s = selected and TD.State(selected) or nil
	local under = selected and TD.Under(selected) or nil
	local floor = selected and TD.Floor(selected) or nil
	local pickLeft = selected and TD.PickLeft(selected) or nil
	local plan = TR.Plan(s, under, step, typed, floor, pickLeft)
	box.plan = plan
	-- (0.99.501) the facts under the item's name: its lowest listing, how many are listed, how many you have on every
	-- character, how many sold here in a day (the web data)
	local known = selected ~= nil and s ~= nil and s.at ~= nil
	local web = selected and TD.WebFacts(selected, ViewHouse()) or nil
	if view then
		-- (0.99.503) another house: its web numbers in the facts, and its own page over the controls under them
		local webPrice, webUnits
		if selected then webPrice, webUnits = TD.WebLast(selected, view) end
		box.facts[1]:SetText(webPrice and Money(webPrice) or selected and (webUnits and "none" or "-") or "")
		box.facts[2]:SetText(webUnits and tostring(webUnits) or "")
	else
		box.facts[1]:SetText(known and (s.lowest and Money(s.lowest) or "none") or selected and (s and s.reason and "No answer yet" or "Looking...") or "")
		box.facts[2]:SetText(known and tostring(s.units) or "")
	end
	box.away:SetShown(view ~= nil)
	if view then TR.PaintAway(box, s) end
	box.facts[3]:SetText(selected and tostring((TR.Have(selected))) or "")
	box.facts[4]:SetText(web and web.sold24 and tostring(web.sold24) or selected and "-" or "")
	local price = plan.price
	for _, unit in ipairs(UNITS) do
		local part = box.parts[unit.key]
		local amount = price and (unit.copper == 10000 and math.floor(price / 10000) or math.floor(price / unit.copper) % 100) or nil
		-- (a box being written in is left alone: this runs at every answer of the watch)
		if not part.edit:HasFocus() then part.edit:SetText(amount and tostring(amount) or "") end
		part.up:SetEnabled(price ~= nil)
		part.down:SetEnabled(price ~= nil and price > unit.copper)
	end
	local location, have = nil, 0
	if selected then location, have = TR.InBags(selected) end
	box.location = location
	-- (0.99.489) sold by the unit: the watch's answer says so; before it, the game's word for the item in the bags
	-- (Enum.ItemCommodityStatus: 2 = sold by the unit)
	local commodity = s and s.at and s.commodity or false
	if not (s and s.at) and location and C_AuctionHouse.GetItemCommodityStatus then
		commodity = Plain(ns.Call(C_AuctionHouse.GetItemCommodityStatus, ItemLocation:CreateFromBagAndSlot(location.bag, location.slot)), "number") == 2
	end
	box.commodity = commodity
	-- how many one press posts: the item's own count, within what the game says can go up from that slot
	local most = have
	if location then
		most = Plain(ns.Call(C_AuctionHouse.GetAvailablePostCount, ItemLocation:CreateFromBagAndSlot(location.bag, location.slot)), "number") or have
	end
	local count = math.max(1, math.min(selected and TD.PostCount(selected) or 1, math.max(1, most)))
	box.count, box.most = count, most
	if not box.countEdit:HasFocus() then box.countEdit:SetText(tostring(count)) end
	box.inBags:SetText(selected and ("of " .. have .. " in bags") or "")
	-- under the price: what it is measured from (sketch A's "1c under the lowest (44g)")
	local base, mineBase, otherBase = nil, nil, nil
	if s and s.rows then base, mineBase, otherBase = ns.AuctionSellBox.Base(s.rows) end
	-- (0.99.489) a price written or moved: Auto brings back the one that follows the listings
	-- (0.99.507: the prices in it with their copper. The line has the panel's width, less Auto's while Auto shows; where
	-- the words do not fit - the smallest window - the short ones stand.)
	local function Hint(long, short)
		box.hint:SetWidth(math.max(40, box.hintRoom - ((typed ~= nil or step ~= nil) and 46 or 0)))
		box.hint:SetText(long)
		if short and (Plain(box.hint:GetStringWidth(), "number") or 0) > box.hint:GetWidth() then box.hint:SetText(short) end
	end
	if typed then
		Hint(base and ("written by you (the lowest is " .. Money(base) .. ")") or "written by you", base and ("the lowest is " .. Money(base)))
	elseif plan.floored then
		-- (0.99.494) the listings stand under your floor: the price stays at it and Post holds
		Hint("your floor: the lowest (" .. Money(otherBase or base) .. ") is under it", "under your floor: " .. Money(otherBase or base))
	elseif not base then
		Hint(selected and "write a price" or "")
	elseif step == nil then
		if mineBase then Hint("your price (" .. Money(base) .. ")") else Hint("1c under the lowest (" .. Money(base) .. ")", "1c under " .. Money(base)) end
	else
		local word = price > (otherBase or base) and "over" or "under"
		Hint(word .. " the lowest (" .. Money(otherBase or base) .. ")", word .. " " .. Money(otherBase or base))
	end
	box.auto:SetShown(typed ~= nil or step ~= nil)
	box.countUp:SetEnabled(location ~= nil and count < most)
	box.countDown:SetEnabled(count > 1)
	-- (0.99.488) Post says why it cannot be pressed, on the button; while a press waits for its answer (out) the
	-- three buttons take no click and the one pressed says what it is doing
	local why
	if not selected then why = "Post"
	elseif have == 0 then why = "None in your bags"
	elseif not location then why = "Locked in your bags"
	elseif not price then why = s and s.at and "Write a price" or "Looking..."
	-- (0.99.494) the listings stand under the item's floor: nothing is posted by itself - a price written, or moved
	-- on from the floor with an arrow, is the player's own word and posts
	elseif plan.floored then why = "Hold: under your floor" end
	box.post:SetText(out and out.kind == "post" and "Posting..." or confirm and "Confirm" or why or ("Post " .. count))
	box.post:SetEnabled(not out and not why)
	box.cancel:SetText(out and out.kind == "cancel" and "Cancelling..." or plan.undercut > 0 and ("Cancel %d undercut"):format(plan.undercut) or "Cancel undercut")
	box.cancel:SetEnabled(not out and plan.undercut > 0)
	-- 0.99.497 (report 20261212-060717: "..."): the button's words follow what a press would buy, not whether the listing has just been checked - a
	-- list search comes every few seconds, and "Checking..." came and went with each one. A press on a listing that
	-- must be checked first says so itself and has the item searched at once (PlaceBuy).
	-- "Buying...": a press is out - and, after a purchase from a row with more of its auctions left, until the search
	-- that tells the next one's id has answered (plan.buyWait): it reads Buy again exactly when a press can buy.
	-- A press that was asked about: the button says why while the question holds (a press then only makes it hold
	-- longer), then "Buy anyway".
	local asked, holds
	if plan.buy then asked, holds = BuyAsked(selected, plan.buy.unit) end
	-- (0.99.501: the button is small, beside Buy under - its words are short, and why a press was asked about stands
	-- on the line under it)
	box.buy:SetText((out and out.kind == "buy" or plan.buyWait ~= nil) and "Buying..." or holds and ("Wait " .. BuyHold() .. " s")
		or plan.buy and (asked and "Buy anyway" or ("Buy " .. Money(plan.buy.unit))) or "Buy")
	-- (0.99.507: the price with its copper where the button has room for it - it is 90 to 150 wide - else two coin units)
	local buyWord = box.buy:GetFontString()
	if plan.buy and not asked and not holds and buyWord and box.buy:GetText() == "Buy " .. Money(plan.buy.unit)
		and buyWord:GetStringWidth() > box.buy:GetWidth() - 8 then
		box.buy:SetText("Buy " .. Short(plan.buy.unit))
	end
	-- what a run of Buy presses takes: how many stand at or under the limit, and what they cost together
	-- (a sum of a hundred gold or more in whole gold: the line has room for no more)
	local countable = known and not s.commodity
	local sum = plan.buySum >= 1000000 and math.floor(plan.buySum / 10000 + 0.5) * 10000 or plan.buySum
	box.buyHint:SetText(asked and ("|cffff7366" .. asked.why .. "|r")
		or under and countable and (plan.buyCount > 0 and (pickLeft and "%d marked: %s" or "%d under it: %s"):format(plan.buyCount, Short(sum)) or "none under it") or "")
	-- the normal price: what the snipes and a Buy press are measured against (TD.Normal)
	local normal = selected and TD.Normal(selected) or nil
	box.normal:SetText(normal and ("Normal " .. Short(normal)) or known and "No price history" or "")
	box.buy:SetEnabled(not out and plan.buy ~= nil and (GetMoney() or 0) >= (plan.buy and plan.buy.bid or 0))
	-- Buy under: gold, silver and copper (0.99.489: it took whole gold only); left alone while one of them is written in
	local writing = false
	for _, unit in ipairs(UNITS) do if box.underParts[unit.key]:HasFocus() then writing = true end end
	if not writing then
		for _, unit in ipairs(UNITS) do
			local amount = under and (unit.copper == 10000 and math.floor(under / 10000) or math.floor(under / unit.copper) % 100) or nil
			box.underParts[unit.key]:SetText(amount and (amount > 0 or unit.copper == 10000) and tostring(amount) or "")
		end
	end
	-- (0.99.494) the floor's three boxes, as Buy under's
	local writingFloor = false
	for _, unit in ipairs(UNITS) do if box.floorParts[unit.key]:HasFocus() then writingFloor = true end end
	if not writingFloor then
		for _, unit in ipairs(UNITS) do
			local amount = floor and (unit.copper == 10000 and math.floor(floor / 10000) or math.floor(floor / unit.copper) % 100) or nil
			box.floorParts[unit.key]:SetText(amount and (amount > 0 or unit.copper == 10000) and tostring(amount) or "")
			box.floorParts[unit.key]:SetEnabled(selected ~= nil)
		end
	end
	-- (0.99.501, the sketch's "Paid each" and "Margin") what the cards you hold cost each - the newest purchases, as
	-- many as you have - and what one sale at the price would leave after the house's cut (your own ledger,
	-- Bought.lua - shown here only, never in a tooltip: report 20261210-054951)
	-- (0.99.521: the ones you have up count as held - taken down or posted, the sum moved by ten gold a card)
	local paid = selected and ns.AuctionBought and ns.AuctionBought.PaidEach(selected, math.max(1, (TR.Have(selected)) + (s and s.at and (TD.Stand(s)) or 0))) or nil
	box.paid:SetText(paid and Money(paid) or selected and "-" or "")
	local margin = paid and price and (math.floor(price * (1 - ns.AuctionPrices.Cut())) - paid) or nil
	box.margin:SetText(margin and ((margin >= 0 and "|cff5fd47a+" or "|cffff6b5e-") .. Short(math.abs(margin)) .. "|r") or selected and "-" or "")
	box.credit:SetText(TD.WebCredit() or "")
	local text = note and GetTime() < (noteUntil or 0) and note or ""
	if text == "" and selected and s and s.commodity then text = "Sold by the unit: bought on the Auction House's own page" end
	box.note:SetText(text)
	-- (0.99.486) every one you posted sold at one price: the offer to post as many again at it, with what the bags
	-- hold - in its own box at the panel's top (sketch A), in the place of "Yours" while it shows
	local again = selected and ns.TraderSales.Suggestion(selected) or nil
	local againCount = again and location and math.min(again.count, math.max(1, most)) or nil
	box.offer:SetShown(againCount ~= nil)
	box.note:SetShown(againCount == nil)
	if againCount then
		box.again:SetText("Post " .. againCount)
		box.againPlan = { count = againCount, unit = again.unit }
		box.offerText:SetText(("All %d sold at %s in %d min.\nPost %d more at that price?"):format(again.count, Money(again.unit), again.minutes, againCount))
	end
	-- the duration and the deposit this post would cost
	local duration = A.db and A.db.duration or 3
	for _, b in ipairs(box.durations) do
		if b.value == duration then b:LockHighlight() else b:UnlockHighlight() end
	end
	local deposit
	if location and commodity then
		deposit = Plain(ns.Call(C_AuctionHouse.CalculateCommodityDeposit, selected, duration, count), "number")
	elseif location then
		deposit = Plain(ns.Call(C_AuctionHouse.CalculateItemDeposit, ItemLocation:CreateFromBagAndSlot(location.bag, location.slot), duration, count), "number")
	end
	box.deposit:SetText(deposit and Short(deposit) or "-")
	-- the chart's line of your price (sketch A's "You 43.99")
	win.chart:SetYours(selected and not view and price or nil)
	-- The cheapest listings, and among them the line your post would stand on (0.99.501, the sketch's dashed "Post"
	-- row): at the price in the box, as many as the count, when a press of Post would post.
	local lines = TR.Ladder(s and s.rows, not why and not commodity and price or nil, count, #box.ladder)
	-- (0.99.505, report 20261212-163333, "...") the wheel moves
	-- through them (TR.ScrollLadder); the rows change with every answer and every press, so the place is fitted here
	local first = math.max(0, math.min(box.ladderOffset or 0, #lines - #box.ladder))
	box.ladderOffset, box.ladderLines = first, #lines
	-- which of them the lines show, counted as "Listed" over them counts - in cards, a row's quantity each, the
	-- post's own line left out: "1-38 of 92" (rows would read as a second, smaller "Listed"; his report 20261212-
	-- 060545 was that mix-up). "+": the game gave only the first part of the item's listings (TD.OnAnswer's cut).
	local before, shown, total = 0, 0, 0
	for index, row in ipairs(lines) do
		if not row.ghost then
			local n = math.max(1, Plain(row.quantity, "number") or 1)
			total = total + n
			if index <= first then before = before + n elseif index <= first + #box.ladder then shown = shown + n end
		end
	end
	box.ladderCount:SetText(#lines > #box.ladder and shown > 0 and ("%d-%d of %d%s"):format(before + 1, before + shown, total, s and s.cut and "+" or "") or "")
	-- (0.99.524) how many of somebody else's stand from the top through each line: what a click on it marks
	local upto, sofar = {}, 0
	for _, row in ipairs(lines) do
		if not row.ghost and not row.own then sofar = sofar + math.max(1, Plain(row.quantity, "number") or 1) end
		upto[row] = sofar
	end
	for index, line in ipairs(box.ladder) do
		local row = lines[index + first]
		local unit = row and Plain(row.unit, "number")
		local ghost = row ~= nil and row.ghost == true
		line.price:SetText(unit and ((ghost and Skin.Code("head") or "") .. Money(unit) .. (ghost and "|r" or "")) or "")
		line.units:SetText(unit and ("x" .. (Plain(row.quantity, "number") or 1)) or "")
		-- (0.99.514, report 20261213-143954 "...": the seller, where the game says)
		line.you:SetText(ghost and "Post" or unit and row.own and "You" or unit and row.owner and ("|cffa8adb8" .. row.owner .. "|r") or "")
		-- (0.99.488) one of yours with its auction known: its own Cancel
		local mine = unit and not ghost and row.own and Plain(row.auctionID, "number") or nil
		line.cancel.pick = mine and { id = mine, unit = unit } or nil
		line.cancel:SetShown(mine ~= nil)
		line.cancel:SetEnabled(out == nil)
		-- (0.99.492) a click on the line: Buy under is its price (not for what is sold by the unit: bought on Blizzard's page)
		-- (one of yours with nobody's over it marks nothing: no button)
		line.hit.unit = unit and not ghost and not (s and s.commodity) and upto[row] > 0 and unit or nil
		line.hit.count = line.hit.unit and upto[row] or nil
		line.hit.owner = line.hit.unit and not row.own and Plain(row.owner, "string") or nil
		line.hit:SetShown(line.hit.unit ~= nil)
		local takes = unit ~= nil and not ghost and under ~= nil and unit <= under and not row.own
			and (not pickLeft or upto[row] - math.max(1, Plain(row.quantity, "number") or 1) < pickLeft)
		line.mark:SetShown(takes)
		line.band:SetShown(takes)
		for _, hair in ipairs(line.ghost) do hair:SetShown(ghost) end
	end
	box.ladderHead:SetShown(#lines > 0)
end

-- The snipes' list: a row per snipe (as many as fit; the head counts them all).
local function PaintSnipes()
	if not win then return end
	local box = win.snipes
	local list = TD.Snipes()
	-- (the heading says "Snipes"; the count beside it, red while there is one)
	box.title:SetText(#list > 0 and ("|cffff7366" .. #list .. "|r") or "")
	box.empty:SetShown(#list == 0)
	local money = GetMoney() or 0
	for index, row in ipairs(box.cards) do
		local snipe = list[index]
		row.snipe = snipe
		row:SetShown(snipe ~= nil)
		if snipe then
			row.icon:SetTexture(TR.Icon(snipe.itemID))
			CardMark(row.card, snipe.itemID)
			row.name:SetText(ItemName(snipe.itemID))
			row.price:SetText(Money(snipe.unit))
			-- (0.99.494) one with no normal price to measure it against says so, one well over its normal price says by
			-- how much (the tooltip lists every listing); a press that was asked about: why, "Wait" while the question
			-- holds, then "Sure?"
			local asked, holds = BuyAsked(snipe.itemID, snipe.unit)
			row.next:SetText(asked and ("|cffff7366" .. asked.why .. "|r") or snipe.blind and "|cffff7366no price history|r"
				or snipe.dear and ("|cffff7366%.1fx the normal price|r"):format(snipe.ratio)
				or snipe.against and ((snipe.ref == "normal" and "normal " or "next ") .. Money(snipe.against)) or "")
			row.pct:SetText(snipe.pct and ("-" .. snipe.pct .. "%") or "")
			-- (0.99.497: the button no longer reads "..." between the watch's searches - a press says when it must wait)
			row.buy:SetText(holds and "Wait" or asked and "Sure?" or "Buy")
			row.buy:SetEnabled(snipe.id ~= nil and money >= snipe.bid and out == nil)
		end
	end
	box.sound:SetChecked(TD.Sound())
	if not box.pct:HasFocus() then box.pct:SetText(tostring(TD.SnipePct())) end
	-- the shown item's alert price (left alone while one of its boxes is written in)
	local alert = selected and TD.Alert(selected) or nil
	local writing = false
	for _, unit in ipairs(UNITS) do if box.alertParts[unit.key]:HasFocus() then writing = true end end
	if not writing then
		for _, unit in ipairs(UNITS) do
			local amount = alert and (unit.copper == 10000 and math.floor(alert / 10000) or math.floor(alert / unit.copper) % 100) or nil
			box.alertParts[unit.key]:SetText(amount and (amount > 0 or unit.copper == 10000) and tostring(amount) or "")
			box.alertParts[unit.key]:SetEnabled(selected ~= nil)
		end
	end
	box.alertItem:SetText(selected and ItemName(selected) or "")
end

-- A snipe's tooltip: every listing of the item now, the snipe's own price in green - the check that it really is
-- one cheap listing and the rest dearer.
local function SnipeTip(owner, snipe)
	local s = TD.State(snipe.itemID)
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip:AddLine(ItemName(snipe.itemID), 1, 1, 1)
	-- (0.99.510) the normal price it was measured against, first
	local normal = TD.Normal(snipe.itemID)
	if normal then GameTooltip:AddDoubleLine("Normal price", Money(normal), 0.8, 0.8, 0.8, 1, 1, 1) end
	GameTooltip:AddLine("Every listing now", 1, 0.82, 0)
	local rows = s and s.rows or {}
	for index = 1, math.min(#rows, TIP_ROWS) do
		local row = rows[index]
		local unit = Plain(row.unit, "number") or 0
		local mark = unit == snipe.unit and not row.own
		GameTooltip:AddDoubleLine(Money(unit), "x" .. (Plain(row.quantity, "number") or 1) .. (row.own and "  yours" or ""),
			mark and 0.25 or 1, mark and 0.9 or 1, mark and 0.35 or 1, 0.8, 0.8, 0.8)
	end
	if #rows > TIP_ROWS then GameTooltip:AddLine(("and %d dearer"):format(#rows - TIP_ROWS), 0.6, 0.6, 0.6) end
	GameTooltip:Show()
end

-- The three houses' buttons at the title bar's left: the one shown is chosen; one the web data has nothing of takes
-- no press (its tooltip says how to get it).
function TR.PaintHouses()
	if not (win and win.houses) then return end
	local here, shown = TD.Here(), ViewHouse()
	for _, def in ipairs(HOUSES) do
		local b = win.houses[def.key]
		if def.key == shown then b:LockHighlight() else b:UnlockHighlight() end
		b:SetEnabled(def.key == here or TD.WebHas(def.key))
	end
end
function TR.HouseTip(owner, def)
	local here = TD.Here()
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOMRIGHT")
	GameTooltip:AddLine(def.label, 1, 1, 1)
	if def.key == here then
		GameTooltip:AddLine("The house you stand at", 1, 0.82, 0)
	elseif TD.WebHas(def.key) then
		local at = TD.WebAt(def.key)
		GameTooltip:AddLine("Web prices" .. (at and (", " .. TR.AgeText(GetServerTime() - at)) or ""), 1, 0.82, 0)
		GameTooltip:AddLine("A look only: you buy and post where you stand", 0.8, 0.8, 0.8)
	else
		GameTooltip:AddLine("No web prices of this house yet", 1, 0.82, 0)
		GameTooltip:AddLine("Start the price downloader again, then /reload", 0.8, 0.8, 0.8)
	end
	GameTooltip:Show()
end

local function PaintAll()
	TR.PaintHouses()
	PaintSnipes()
	PaintList()
	PaintChart()
	PaintBox()
	PaintTabs()
end
TR.Paint = PaintAll

-- A press on a house's button: that house's web prices, or - the house you stand at - the live window again.
function TR.SetView(faction)
	local to = faction ~= TD.Here() and faction or nil
	if to == view or (to and not TD.WebHas(to)) then return end
	Unfocus(true) -- (what is being written belongs to the house stood at)
	view, hovered = to, nil
	PaintAll()
end
function TR.View() return view end

local function Select(itemID)
	if itemID == selected then return end
	Unfocus(true) -- (what is being written belongs to the item shown until now)
	selected, step, typed, confirm, hovered = itemID, nil, nil, nil, nil
	logOffset = 0 -- (the lists under the chart are the picked item's: from their top)
	if Scope() == "item" then TL.Clear() end
	if win and win.box then win.box.ladderOffset = 0 end -- (and its cheapest listings from the cheapest)
	TD.DropPicks() -- (0.99.508: a Buy under clicked on a listing was the item's while it showed)
	TD.Focus(itemID)
	if itemID then TD.Ask(itemID, true) end
	PaintAll()
end

--------------------------------------------------------------------------------
-- The buttons (each from its own click)
--------------------------------------------------------------------------------

-- 0.99.483 (report 20261211-024605: twenty Cancel presses in 7 s, none went out - "..."): the
-- watch sent its next search the moment the last one answered, so the Auction House's message queue was hardly ever
-- free for a press. The watch stands still while the pointer is on a button that posts, cancels or buys (and
-- HAND_REST s after it leaves), so the queue is free by the time the click comes. A pointer left resting on a button
-- stops the watch HAND_MAX s at most (each press starts that again).
-- 0.99.488 (reports 20261211-230910 "...", the error of -231003, the user: "..."):
--   - The pointer on a button stopped EVERY message (Live.lua's Pause), the search after a press too: the list stood
--     still under a resting pointer, and Buy went on bidding on the auction just bought (six "item not found" in a
--     row, traderTrace 23:04). Now only the watch's own rounds stand still (TD.Hold); a press changes the list at
--     once (TD.DropRow, TD.AddOwn) and its confirming search goes when the presses have stopped (TD.Confirm).
--   - A press on a busy Auction House was refused by us: Post said "Wait..." and took no click, Buy threw an error
--     (Busy() without its word). The client keeps one message waiting by itself (QUEUED, then sent - seen for a bid
--     and a cancel in the trails), so every press goes out at once now; the trace says when the Auction House was
--     busy at the press and whether the message waited in the client's queue.
--   - One press out at a time: until its answer the buttons say what is going on and take no click, so a row of
--     quick clicks never posts more than was meant.
--   - Post says on the button why it cannot be pressed (none in the bags was a button that looked alive).
local HAND_REST, HAND_MAX = 1.5, 8
local lowAsk -- { item, price, at }: the Post press that named a price far under the market (it stands LOW_ASK s)
local LOW_ASK = 15
local BUSY_NOTE = " - the Auction House was busy, sent anyway"
local handSerial = 0
local function Ready()
	local AH = C_AuctionHouse
	return not (AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady())
end
local function Release(serial)
	if handSerial ~= serial then return end
	TD.Hold(false)
end
local function Hand(on)
	if on then
		handSerial = handSerial + 1
		TD.Hold(true)
		local serial = handSerial
		C_Timer.After(HAND_MAX, Guard(function() Release(serial) end))
		return
	end
	local serial = handSerial
	C_Timer.After(HAND_REST, Guard(function() Release(serial) end))
end
TR.Hand = Hand
local function HandOff()
	handSerial = handSerial + 1
	TD.Hold(false)
end

-- What a press changes on the window: the three buttons, the snipes' Buy, the lists' Cancel.
local function PaintPress()
	PaintSnipes()
	PaintBox()
	PaintTabs()
end

local function Move(copper)
	Unfocus() -- (a number still being written counts first)
	-- (0.99.489) a written price is moved as it stands
	if typed then
		typed = math.max(1, typed + copper * (IsShiftKeyDown() and 10 or 1))
		confirm = nil
		PaintBox()
		return
	end
	-- (0.99.494) held at the floor: an arrow moves on from the floor, as a written price
	local plan = win and win.box and win.box.plan
	if plan and plan.floored then
		typed, step = math.max(1, plan.price + copper * (IsShiftKeyDown() and 10 or 1)), nil
		confirm = nil
		PaintBox()
		return
	end
	local s = selected and TD.State(selected)
	if not s then return end
	local base, mine, other = ns.AuctionSellBox.Base(s.rows)
	if not base then return end
	-- the offset is from somebody else's lowest (TR.Plan); with only your own listed, from your own
	local ref = other or base
	local default = other and (mine and base - other or -1) or 0
	local moved = (step or default) + copper * (IsShiftKeyDown() and 10 or 1)
	if ref + moved < 1 then moved = 1 - ref end
	step = moved ~= default and moved or nil
	confirm = nil
	PaintBox()
end
TR.Move = Move -- (the harness presses the arrows)

-- A press that buys, posts or cancels: nothing else of ours goes out until the Auction House has answered (a search
-- between a bid and its answer may make the server drop the purchase: Live.lua's note at L.Pause), and no other
-- press is taken. OUT_WAIT seconds at most (and 1.5 more per item posted): then the press counts as unanswered.
-- out (declared at the top): { kind = "buy" | "post" | "cancel", itemID, serial, pick (a cancel's auction), queued
-- (the client said it kept the message waiting) }
local outSerial = 0
local function OutDone(why)
	if not out then return end
	TD.Trace(("%s of item %d: %s%s"):format(out.kind, out.itemID, why, out.queued and " (it waited in the client's queue)" or ""))
	local itemID = out.itemID
	-- (0.99.524) the bid took one off the pick: one that came to nothing gives it back, the last one bought ends the pick
	if out.picked then
		if why ~= "bought" then
			TD.PickTake(itemID, out.picked, 1)
		else
			local left, serial = TD.PickLeft(itemID)
			if left == 0 and serial == out.picked then TD.SetUnder(itemID, nil) end
		end
	end
	-- a cancel that did not happen: the auction goes back on the list it left at the press
	if out.pick and why ~= "cancelled" then
		local s = TD.State(itemID)
		if s and s.mine then
			local back = true
			for _, auction in ipairs(s.mine) do if auction.id == out.pick.id then back = false break end end
			if back then s.mine[#s.mine + 1] = out.pick end
		end
	end
	out = nil
	ns.AuctionLive.Pause("trader", false)
	TD.Confirm(itemID, why == "bought")
end
local function Out(kind, itemID, total)
	outSerial = outSerial + 1
	local serial = outSerial
	out = { kind = kind, itemID = itemID, serial = serial }
	ns.AuctionLive.Pause("trader", true)
	C_Timer.After(OUT_WAIT + (total or 1) * 1.5, Guard(function()
		if not (out and out.serial == serial) then return end
		OutDone("no answer in time")
		Say("No answer from the Auction House: look at the list before you press again", 10)
		PaintPress()
	end))
end

-- A press that turned out to send nothing (a post the Auction House wants confirmed first): as if never out.
local function OutUndo()
	out = nil
	ns.AuctionLive.Pause("trader", false)
end

-- 0.99.490 (report 20261212-014833: four Buy presses that did nothing): a bid is only sent for an auction of the
-- item's own search with no list search after it (TD.Fresh) - else the client drops the bid without a word. A press
-- that comes too early searches the item again and says so. And the client has said QUEUED for every bid it took
-- (ten purchases of ten in the trails): one it says nothing of within BID_WORD s was not sent, and the press is
-- over then, not after OUT_WAIT.
local BID_WORD = 1.5
-- 0.99.494, two more things between a press and a bid:
--   The item's own search is out and the client holds nothing of the auction: the one press of 31 that did not buy
--     since 0.99.490 (traderTrace 2026-12-12 02:07:48, "not held (0 rows)") - nothing is sent, the press says so.
--   A price over TD.BuyRisk's line - far over the item's normal price - or for an item with no price history is
--     asked about once (the user, 2026-12-12: "..."). The button says why; the question holds BUY_ASK_HOLD s after the last press (see
--     BuyAsked: a row of presses cannot answer it), then the button reads "Buy anyway" (a snipe's: "Sure?") for
--     BUY_ASK_KEEP s: a press then buys, and for BUY_AGREED s the item is bought up to that price and
--     BUY_AGREE_OVER times it - never over the limit the press came with - without the question, so a run of Buy
--     presses down the listings is asked once.
-- unit: the price of one (what is measured; the bid is what is sent). cap: the limit the press came with (Buy under).
local BUY_AGREED, BUY_AGREE_OVER = 600, 1.25
local buyAgreed = {} -- itemID -> { unit, at }: bids up to this price go without the question
local function BuyAgrees(itemID, unit)
	local ok = buyAgreed[itemID]
	if ok and unit <= ok.unit and GetTime() - ok.at < BUY_AGREED then return true end
	local ask, holds = BuyAsked(itemID, unit)
	if ask and not holds then
		buyAgreed[itemID], buyAsk = { unit = ask.cap, at = GetTime() }, nil
		return true
	end
	return false
end
local function PlaceBuy(itemID, auctionID, bid, what, unit, cap)
	unit = unit or bid
	if not TD.Fresh(itemID) then
		TD.Trace(("%s: item %d, auction %s: a list search came after the item's own - nothing sent, the item is searched again (the client's results: %s)"):format(
			what, itemID, tostring(auctionID), TD.ClientHolds(itemID, auctionID)))
		TD.Ask(itemID, true)
		Say("Checking that listing: press again in a moment", 8)
		return false
	end
	local holds = TD.ClientHolds(itemID, auctionID)
	if TD.Asking(itemID) and holds:find("^not held") then
		TD.Trace(("%s: item %d, auction %s: the item's own search is out and the client holds nothing of it (%s) - nothing sent"):format(what, itemID, tostring(auctionID), holds))
		Say("Checking that listing: press again in a moment", 8)
		return false
	end
	local risk, normal = TD.BuyRisk(itemID, unit)
	if risk and not BuyAgrees(itemID, unit) then
		local ask, holds = BuyAsked(itemID, unit)
		if ask and holds then
			TD.Trace(("%s: item %d at %d copper: pressed while the question held"):format(what, itemID, unit))
			return false
		else
			local why = risk == "over" and ("%.1fx the normal price"):format(unit / normal) or "No price history"
			buyAsk = { item = itemID, unit = unit, at = GetTime(), why = why,
				cap = math.max(unit, math.min(cap or unit, math.floor(unit * BUY_AGREE_OVER))) }
			TD.Trace(("%s: item %d at %d copper: %s%s - asked"):format(what, itemID, unit, why, normal and (" (%d)"):format(normal) or ""))
		end
		Say((risk == "over" and ("%s is %.1f times the normal price (%s)"):format(Money(unit), unit / normal, Short(normal)) or "No price history for this item")
			.. (". To buy it anyway: wait %d s, then press Buy"):format(BUY_ASK_HOLD), BUY_ASK_HOLD + BUY_ASK_KEEP)
		-- (the button's words change, and the question goes, without another event)
		for second = 1, BUY_ASK_HOLD do C_Timer.After(second + 0.05, Guard(PaintPress)) end
		C_Timer.After(BUY_ASK_HOLD + BUY_ASK_KEEP + 0.05, Guard(PaintPress))
		return false
	end
	TD.Trace(("%s: item %d, auction %s, %d copper%s (the client's results: %s)"):format(what, itemID, tostring(auctionID), bid, Ready() and "" or BUSY_NOTE, holds))
	Out("buy", itemID)
	local serial = out.serial
	out.auctionID = auctionID
	C_AuctionHouse.PlaceBid(auctionID, bid)
	if cap then -- (the Buy button's, not a snipe's)
		local left, pick = TD.PickLeft(itemID)
		if left then
			out.picked = pick
			TD.PickTake(itemID, pick, -1)
		end
	end
	-- off the list at once: the next press takes the next cheapest (one the Auction House refuses for another reason
	-- than "gone" is back with the confirming search)
	TD.DropSnipe(itemID, auctionID)
	TD.DropRow(itemID, auctionID)
	C_Timer.After(BID_WORD, Guard(function()
		if not (out and out.serial == serial and out.kind == "buy") or out.queued then return end
		OutDone("the client said nothing of the bid: not sent")
		TD.Ask(itemID, true)
		Say("The game did not take that bid: press again", 8)
		PaintPress()
	end))
	return true
end

-- The price written into the three boxes (0.99.489, the user: "..."): it stands as
-- written until Auto, an arrow moves it, or another item is shown. Three empty boxes: back to the listings' price.
local function TypePrice()
	local box = win and win.box
	if not (box and selected) then return end
	local total, any = 0, false
	for _, unit in ipairs(UNITS) do
		local text = box.parts[unit.key].edit:GetText()
		local n = tonumber(text)
		if n then total, any = total + math.floor(n) * unit.copper, true end
	end
	-- (0.99.493, review) the gold box emptied while silver or copper stand: the gold as it stood - a written 20g 50s
	-- whose gold was deleted came out as 50 silver, and Post would have sold a card for that
	local now = box.plan and box.plan.price
	if any and now and box.parts.gold.edit:GetText() == "" then total = total + math.floor(now / 10000) * 10000 end
	if any and total > 0 then typed, step = total, nil else typed = nil end
	confirm = nil
	PaintBox()
end
local function AutoPrice()
	Unfocus(true)
	typed, step, confirm = nil, nil, nil
	PaintBox()
end
-- The count written into its box: within one and what can go up.
local function TypeCount()
	local box = win and win.box
	if not (box and selected) then return end
	local n = tonumber(box.countEdit:GetText())
	if n then TD.SetPostCount(selected, math.max(1, math.min(math.max(1, box.most or 1), math.floor(n)))) end
	confirm = nil
	PaintBox()
end

-- The count beside Post: one more or less, Shift: all the bags hold or back to one.
local function MoveCount(delta)
	Unfocus() -- (a number still being written counts first)
	local box = win and win.box
	if not (box and selected) then return end
	local most = math.max(1, box.most or 1)
	local count = IsShiftKeyDown() and (delta > 0 and most or 1) or math.max(1, math.min(most, (box.count or 1) + delta))
	TD.SetPostCount(selected, count)
	confirm = nil
	PaintBox()
end

-- The bag slot still holds the item (2026-12-14, the error log of 2026-12-13 13:50:40: a post sent from a slot the item
-- had left - the Auction House closed and opened again, the mail emptied in between - was a Lua error, and the press
-- stayed out until its time ran out. A slot with another item in it would have sold that one at this price).
function TR.StillThere(at, itemID)
	local info = at and ns.Call(C_Container.GetContainerItemInfo, at.bag, at.slot)
	return type(info) == "table" and Plain(info.itemID, "number") == itemID and not Plain(info.isLocked, "boolean")
end
local function NotThere(itemID)
	TD.Trace(("post press: item %d is not in that bag slot any more, nothing sent"):format(itemID))
	confirm = nil
	TR.BagsChanged()
	PaintBox()
	Say("Your bags changed: press Post again")
	PaintPress()
end

-- Post: box.count of the item with one press (PostItem's quantity, as the game's own sell page does it), each a
-- single auction at the price in the box.
local function Post()
	local box = win and win.box
	if not (box and selected) or out or view then return end -- (another house's view sends nothing)
	Unfocus()
	Hand(true) -- a press keeps the watch still a while longer
	local AH = C_AuctionHouse
	local duration = A.db and A.db.duration or 3
	local busy = Ready() and "" or BUSY_NOTE
	if confirm then
		if not TR.StillThere(confirm.at, selected) then NotThere(selected) return end
		TD.Trace(("post press (confirm): item %d x%d at %d copper%s"):format(selected, confirm.count, confirm.price, busy))
		Out("post", selected, confirm.count)
		if confirm.commodity then
			AH.ConfirmPostCommodity(confirm.location, duration, confirm.count, confirm.price)
		else
			AH.ConfirmPostItem(confirm.location, duration, confirm.count, nil, confirm.price)
		end
		confirm = nil
		Say("Posting...")
		PaintPress()
		return
	end
	local at, price, count = box.location, box.plan and box.plan.price, box.count or 1
	if box.plan and box.plan.floored then
		TD.Trace(("post press: item %d, nothing sent (the lowest stands under the item's floor of %d)"):format(selected, price))
		return
	end
	if not (at and price) then
		TD.Trace(("post press: item %d, nothing sent (%s)"):format(selected, at and "no price" or "none to post in the bags"))
		return
	end
	-- (0.99.493) a price under half the lowest listing is asked for once before it is posted (a slip of a digit in
	-- the written price must not sell a card for a tenth): the same press again within LOW_ASK s posts it
	-- (0.99.494) and a written price under the item's floor (a price that follows the listings stops at the floor by itself)
	local s = TD.State(selected)
	local market = s and (s.other or s.lowest)
	local floor = TD.Floor(selected)
	local half, low = market and price * 2 < market, floor and price < floor
	if (half or low) and not (lowAsk and lowAsk.item == selected and lowAsk.price == price and GetTime() - lowAsk.at < LOW_ASK) then
		lowAsk = { item = selected, price = price, at = GetTime() }
		TD.Trace(("post press: item %d at %d copper is under %s - asked"):format(selected, price,
			half and ("half the lowest (%d)"):format(market) or ("its floor (%d)"):format(floor)))
		Say(half and ("Under half the lowest (%s): press again to post at %s"):format(Money(market), Money(price))
			or ("Under your floor (%s): press again to post at %s"):format(Money(floor), Money(price)), LOW_ASK)
		PaintBox()
		return
	end
	lowAsk = nil
	if not TR.StillThere(at, selected) then NotThere(selected) return end
	local location = ItemLocation:CreateFromBagAndSlot(at.bag, at.slot)
	-- (0.99.489, the user: "...") sold by the unit: one auction of count units through
	-- PostCommodity, as the Sell list posts them (Sell.lua PressBody); else count single auctions through PostItem
	local commodity = box.commodity and true or false
	TD.Trace(("post press: item %d x%d at %d copper%s, bag %d slot %d%s"):format(selected, count, price, commodity and " each, by the unit" or "", at.bag, at.slot, busy))
	-- (the press counts as out before the call: the client may say QUEUED inside it)
	Out("post", selected, commodity and 1 or count)
	local needsConfirm
	if commodity then
		needsConfirm = AH.PostCommodity(location, duration, count, price)
	else
		needsConfirm = AH.PostItem(location, duration, count, nil, price)
	end
	if needsConfirm then
		-- the Auction House asks to confirm first: nothing is out yet
		OutUndo()
		confirm = { location = location, at = at, price = price, count = count, commodity = commodity }
		Say("The Auction House asks you to confirm: press again", 20)
	else
		Say(count > 1 and ("Posting %d at %s..."):format(count, Money(price)) or ("Posting at " .. Money(price) .. "..."))
	end
	-- postedOne: one answer for the whole post (a single auction, or units sold by the unit: one auction of them)
	box.posted, box.postedCount, box.postedItem, box.postedOne = price, count, selected, commodity or count == 1
	PaintPress()
end

-- 0.99.483 (report 20261211-025001: "..." over listings with no bid at
-- all - an invented reason): an auction the game asks a fee for is cancelled like Blizzard's own cancel dialog does it
-- (Blizzard_AuctionHouseFrame.lua: GetCancelCost, the money shown, then CancelAuction) - the first press names the
-- fee, the second pays it.
-- 0.99.488: one auction of yours, picked by the caller - Cancel undercut's dearest one, a row of My auctions, a
-- "yours" line of the cheapest listings (report 20261211-235445: "..."). An auction the game says cannot be cancelled is looked up in the list of your auctions (TraderData.lua):
-- sold - said so and off the list; not in the list - the list is read again and the press asked for once more (it
-- was "The game does not let you cancel these", forty presses long); in it and still refused - said as the game's.
local cancelAsk  -- { id, cost, at }: the press that named a fee (it stands ASK_KEEP s)
local ASK_KEEP = 15
local cancelWait -- the auction a press waits for the list of your auctions with
local function CancelAuction(itemID, pick)
	if not (itemID and pick and pick.id) then return end
	Hand(true) -- a press keeps the watch still a while longer
	-- One message out at a time, as the Auctions page does: a second message while one is queued makes the client drop
	-- the first (trail 2026-12-10 12:03:29: QUEUED, DROPPED, QUEUED within a second).
	if out then
		Say(out.kind == "cancel" and "Cancelling: wait for the answer" or "Wait for the answer to the last press")
		PaintBox()
		return
	end
	local AH = C_AuctionHouse
	if AH.CanCancelAuction and ns.Call(AH.CanCancelAuction, pick.id) == false then
		local known = TD.OwnedKnows(pick.id)
		TD.Trace(("cancel press: item %d, auction %s: the game says it cannot be cancelled; the list of your auctions %s"):format(itemID, tostring(pick.id),
			known and ("holds it as " .. known) or (TD.Owned().at and "does not hold it" or "is not read yet")))
		if known == "sold" then
			TD.DropRow(itemID, pick.id)
			Say("That one is sold: its money is on the way")
		elseif known then
			Say("The game does not let you cancel this one")
		else
			cancelWait = pick.id
			TD.AskOwned(true)
			Say("Reading your auctions: press again in a moment", 10)
		end
		PaintPress()
		return
	end
	local cost = Plain(ns.Call(AH.GetCancelCost, pick.id), "number")
	-- (a cost the game does not tell - nil - is asked too, as the Auctions page does: it may be one)
	if (cost == nil or cost > 0) and not (cancelAsk and cancelAsk.id == pick.id and GetTime() - cancelAsk.at < ASK_KEEP) then
		cancelAsk = { id = pick.id, cost = cost, at = GetTime() }
		TD.Trace(("cancel press: item %d, auction %s costs %s copper to cancel - asked"):format(itemID, tostring(pick.id), tostring(cost)))
		Say(cost and ("Cancelling costs " .. Money(cost) .. " more: press again to pay it") or "The cost of cancelling is not told: press again", 15)
		PaintBox()
		return
	end
	-- (cancelAsk stays: a fee once agreed is not asked again if the client drops this press)
	local s = TD.State(itemID)
	TD.Trace(("cancel press: item %d, auction %s at %d copper (lowest other %s, fee %s)%s"):format(itemID, tostring(pick.id), pick.unit or 0,
		tostring(s and s.other), tostring(cost), Ready() and "" or BUSY_NOTE))
	Out("cancel", itemID)
	out.pick = pick
	ns.TraderSales.Cancelling(pick.id) -- (its leaving the list is this cancel's, not a sale's)
	AH.CancelAuction(pick.id)
	-- gone from the list now, so the next press takes the next one (before, a quick second press picked the same
	-- auction again: trace 22:53:32)
	for i, auction in ipairs(s and s.mine or {}) do if auction.id == pick.id then table.remove(s.mine, i) break end end
	Say("Cancelling the one at " .. Money(pick.unit or 0) .. "...")
	PaintPress()
end

-- Cancel undercut: the dearest of yours that somebody is under - it is the furthest from selling. One the game
-- refuses although the list of your auctions holds it as on sale is passed over for the next.
local function CancelOne()
	local s = selected and TD.State(selected)
	if not (s and s.other) or view then return end
	local under = {}
	for _, auction in ipairs(s.mine or {}) do
		if auction.unit > s.other then under[#under + 1] = auction end
	end
	table.sort(under, function(a, b) return a.unit > b.unit end)
	local AH = C_AuctionHouse
	for _, auction in ipairs(under) do
		local refused = AH.CanCancelAuction and ns.Call(AH.CanCancelAuction, auction.id) == false
		if not (refused and TD.OwnedKnows(auction.id) == "active") then
			CancelAuction(selected, auction)
			return
		end
	end
	if #under > 0 then
		TD.Trace(("cancel press: item %d, %d undercut, the game refuses each (all in the list of your auctions)"):format(selected, #under))
		Say("The game does not let you cancel these")
		PaintBox()
	end
end

TR.CancelOne, TR.CancelAuction, TR.Select = CancelOne, CancelAuction, Select -- (the harness presses Cancel as the buttons do)

-- The button beside the tabs (0.99.499): the views of the shown item only, or of every item.
function TR.ToggleScope()
	A.Store().traderScope = Scope() == "item" and "all" or nil
	logOffset = 0
	TL.Clear()
	PaintTabs()
end
-- (the harness and the window simulator pick a view as its tab does)
function TR.SetTab(view)
	tabView, logOffset = view, 0
	TL.Clear()
	PaintTabs()
end

-- The tick beside "Sound on sale" (0.99.498, report 20261212-061032: "..."): the shown item's own.
function TR.SetSaleSound(on)
	if not selected then return end
	ns.TraderSales.SetSoundOn(selected, on)
	PaintTabs()
end
-- The tick beside it (0.99.508, report 20261213-070438): the shown item's word when somebody goes under you or
-- stands at your price - a sound and a chat line; on for every item until turned off for one.
function TR.SetCutSound(on)
	if not selected then return end
	TD.SetCutQuiet(selected, not on)
	PaintTabs()
end

-- The offer's button (0.99.486): as many as sold, at the price they sold at - the box's price and count set to it,
-- then the same Post as the Post button (its own click).
local function PostAgain()
	local box = win and win.box
	local plan = box and box.againPlan
	local s = selected and TD.State(selected)
	if not (plan and s) or out or view then return end
	Unfocus(true)
	typed, step = plan.unit, nil -- (the price that sold, as written)
	TD.SetPostCount(selected, plan.count)
	confirm = nil
	PaintBox()
	Post()
end

local function Buy()
	Unfocus()
	local box = win and win.box
	local buy = box and box.plan and box.plan.buy
	if not buy or out or view then return end
	Hand(true)
	if PlaceBuy(selected, buy.id, buy.bid, "buy press", buy.unit, TD.Under(selected)) then Say("Buying at " .. Money(buy.unit) .. "...") end
	PaintPress()
end

local function BuySnipe(snipe)
	if not (snipe and snipe.id) or out then return end
	Hand(true)
	if PlaceBuy(snipe.itemID, snipe.id, snipe.bid, "buy press (snipe, " .. tostring(snipe.pct) .. "% under " .. tostring(snipe.against) .. ", the " .. tostring(snipe.ref) .. ")", snipe.unit) then
		Say("Buying " .. ItemName(snipe.itemID) .. " at " .. Money(snipe.unit) .. "...")
	end
	PaintList()
	PaintPress()
end
TR.Buy, TR.BuySnipe, TR.Post = Buy, BuySnipe, Post -- (the harness presses them as the buttons do)

local function SetSnipePct()
	local strip = win and win.snipes
	if not strip then return end
	local pct = tonumber(strip.pct:GetText())
	if pct and pct ~= TD.SnipePct() then TD.SetSnipePct(pct) end
	strip.pct:ClearFocus()
	PaintSnipes()
end

-- The Snipes panel's alert price for the shown item (0.99.492): a listing of somebody else at or under it is a
-- snipe too - its own price now, no longer Buy under.
local function SetAlert()
	local strip = win and win.snipes
	if not (strip and selected) then return end
	local total = 0
	for _, unit in ipairs(UNITS) do
		local n = tonumber(strip.alertParts[unit.key]:GetText())
		if n then total = total + math.floor(n) * unit.copper end
	end
	TD.SetAlert(selected, total > 0 and total or nil)
	PaintSnipes()
end

local function SetUnder()
	local box = win and win.box
	if not (box and selected) then return end
	local total = 0
	for _, unit in ipairs(UNITS) do
		local n = tonumber(box.underParts[unit.key]:GetText())
		if n then total = total + math.floor(n) * unit.copper end
	end
	TD.SetUnder(selected, total > 0 and total or nil)
	PaintBox()
end

-- The floor written into its three boxes (0.99.494): Post never goes under it by itself for this item.
local function SetFloor()
	local box = win and win.box
	if not (box and selected) then return end
	local total = 0
	for _, unit in ipairs(UNITS) do
		local n = tonumber(box.floorParts[unit.key]:GetText())
		if n then total = total + math.floor(n) * unit.copper end
	end
	TD.SetFloor(selected, total > 0 and total or nil)
	confirm = nil
	PaintBox()
end

-- What the Auction House's error says (Enum.AuctionHouseError, AuctionHouseEnumsDocumentation.lua): the ones a press
-- of ours can meet, in plain words; another is named by its number.
local ERRORS = { [0] = "Not enough money", [1] = "Somebody bid higher", [3] = "That auction is your own", [4] = "That auction is gone: hidden from the list",
	[7] = "The Auction House was busy: press again", [8] = "The Auction House is not available now", [10] = "The Auction House had an error: press again",
	[12] = "Not enough of the item" }

local BagsSoon = ns.Debounce(0.1, Guard(function()
	PaintList()
	PaintBox()
end))
local events = CreateFrame("Frame")
local OnEvent = Guard(function(_, event, a, b)
	local box = win and win.box
	if event == "BAG_UPDATE_DELAYED" or event == "ITEM_LOCK_CHANGED" then
		-- (the bags' counts and the slot Post takes; no search: the bags change at every loot. A post that waits for
		-- its confirm is let go: its slot may hold another item now - review 0.99.493. One repaint per burst.)
		TR.BagsChanged()
		confirm = nil
		BagsSoon()
		return
	elseif event == "PLAYER_MONEY" then
		PaintSnipes()
		PaintBox()
		return
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" then
		if out then out.queued = true end
		return
	end
	if event == "AUCTION_HOUSE_AUCTION_CREATED" then
		-- (0.99.507) the new auction by its ID, at the price posted: a sale heard later is told from it (TraderSales.lua)
		if box and box.posted and box.postedItem then ns.TraderSales.Know(a, box.postedItem, box.posted) end
		-- (a post of several answers through the multisell's own events: this one comes per auction there too)
		if box and box.posted and box.postedOne then
			local n = box.postedCount or 1
			Say(n > 1 and ("Posted %d at %s each"):format(n, Money(box.posted)) or ("Posted at " .. Money(box.posted)), 10)
			if box.postedItem then
				ns.TraderSales.Posted(box.postedItem, box.posted, n)
				-- (a moved price with nobody else listed would be measured from your own new listing next: it stands as posted)
				local before = TD.State(box.postedItem)
				if step and box.postedItem == selected and not (before and before.other) then typed, step = box.posted, nil end
				TD.AddOwn(box.postedItem, box.posted, n)
				TD.SetPostCount(box.postedItem, 1)
			end
			box.posted = nil
			if out and out.kind == "post" then OutDone("created") end
		end
	elseif event == "AUCTION_MULTISELL_UPDATE" then
		a, b = Plain(a, "number"), Plain(b, "number")
		if not (box and box.posted and a and b and not box.postedOne) then return end
		if a < b then
			Say(("Posted %d of %d..."):format(a, b), 10)
			PaintBox()
			return
		end
		Say(("Posted %d at %s"):format(b, Money(box.posted)), 10)
		if box.postedItem then
			ns.TraderSales.Posted(box.postedItem, box.posted, b)
			TD.AddOwn(box.postedItem, box.posted, b)
			TD.SetPostCount(box.postedItem, 1) -- (0.99.609, the user: a count of several goes back to one once it is posted)
		end
		box.posted = nil
		if out and out.kind == "post" then OutDone(("all %d created"):format(b)) end
	elseif event == "AUCTION_MULTISELL_FAILURE" then
		if box and box.posted then Say("The Auction House stopped part way", 10) box.posted = nil end
		if out and out.kind == "post" then OutDone("stopped part way") end
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" then
		local code = Plain(a, "number")
		if box and box.posted then box.posted, confirm = nil, nil end
		if not out then return end
		Say(ERRORS[code or -1] or ("The Auction House refused it" .. (code and (" (error " .. code .. ")") or "")), 10)
		if code == 4 and out.kind == "buy" then TD.Dead(out.itemID, out.auctionID) end
		OutDone("refused" .. (code and (", error " .. code) or ""))
	elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
		Say("Bought", 10)
		if out and out.kind == "buy" then
			TD.Purchase("event", out.itemID, 1) -- (the Bags number; the game's chat line names the same purchase)
			OutDone("bought")
		else
			TD.Trace("a purchase completed with no Buy press out (one counted as not sent?)")
		end
	elseif event == "AUCTION_CANCELED" then
		-- The game sends this for an auction that leaves your list for any reason - a purchase and a sale too
		-- (traderTrace 2026-12-11: "cancel answered" after every "bought" and every "sale heard"; it wrote "Cancelled"
		-- over "Bought"). Ours only while a cancel is out, and when it names an auction, only that one.
		local id = Plain(a, "number")
		if not (out and out.kind == "cancel") then return end
		local itemID, pick = out.itemID, out.pick
		if id and id ~= 0 and pick and id ~= pick.id then
			TD.Trace(("a cancel notice for auction %d while the cancel of %s was out: not its answer"):format(id, tostring(pick.id)))
			return
		end
		Say("Cancelled", 10)
		if pick then
			ns.TraderSales.Cancelled(itemID, pick.unit, pick.id) -- (no longer up: the offer's count)
			-- (it comes back by mail: on its way, so the Bags number does not drop - review 0.99.493)
			local was = TD.Owned().byID[pick.id]
			TD.Bought(itemID, was and was.quantity or 1)
			TD.OwnedDrop(pick.id)
		end
		OutDone("cancelled" .. (id and "" or " (the notice named no auction)"))
		if pick then TD.DropRow(itemID, pick.id) end
	elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		-- Ours only when the client had said it kept our message waiting (QUEUED) before this: the drop that comes as
		-- our press takes the waiting place is of the message that stood there (a search of the watch's), and a press
		-- taken for dropped then would be pressed again - posted twice.
		if not (out and out.queued) then return end
		local kind = out.kind
		OutDone("dropped by the client")
		Say("The Auction House dropped that " .. (kind == "buy" and "purchase" or kind) .. ": press again", 10)
	end
	PaintPress()
end)
events:SetScript("OnEvent", OnEvent)
TR.OnEvent = function(event, a, b) OnEvent(events, event, a, b) end -- (the harness answers a press as the game does)
local EVENTS = { "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_CANCELED",
	"BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_MULTISELL_UPDATE", "AUCTION_MULTISELL_FAILURE", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
	"AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", "ITEM_LOCK_CHANGED" }

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Arrow(parent, up, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(16, 16)
	local name = up and "Up" or "Down"
	b:SetNormalTexture("Interface\\Buttons\\Arrow-" .. name .. "-Up")
	b:SetPushedTexture("Interface\\Buttons\\Arrow-" .. name .. "-Down")
	b:SetDisabledTexture("Interface\\Buttons\\Arrow-" .. name .. "-Disabled")
	b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	b:SetScript("OnClick", Guard(onClick))
	return b
end

local function Text(parent, font, x, y, justify)
	local fs = parent:CreateFontString(nil, "ARTWORK", font)
	if justify == "RIGHT" then fs:SetPoint("TOPRIGHT", parent, "TOPLEFT", x, -y) else fs:SetPoint("TOPLEFT", x, -y) end
	fs:SetJustifyH(justify or "LEFT")
	return fs
end

local function Drop()
	local kind, itemID = GetCursorInfo()
	if kind ~= "item" then return false end
	itemID = Plain(itemID, "number")
	ClearCursor()
	if not itemID then return true end
	TR.dropWatch(itemID)
	return true
end
TR.Drop = Drop

-- Items whose name holds the text, among everything the scans have priced (the Prices tab's name index: names the
-- client has not loaded yet come with later calls). Plain items only, no random-suffix versions; at most as many as asked for.
-- The names are kept as one sorted list, made again when more names have come - INDEX_AGE s after the last time at
-- most once it is long. Small and capital letters are the same; names that start with the text come first.
local INDEX_AGE = 3
local nameList, namesAt, namesFrom
function TR.Find(text, most)
	local found = {}
	text = type(text) == "string" and text:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
	if #text < 2 then return found end
	-- (0.99.474: the window's own names, TraderData.lua - the Prices tab's index knew only what the client had met)
	local names, count = TD.Names()
	if not nameList or (namesFrom ~= count and (count < 200 or GetTime() - namesAt > INDEX_AGE)) then
		nameList, namesAt, namesFrom = {}, GetTime(), count
		for itemID, name in pairs(names) do nameList[#nameList + 1] = { id = itemID, name = name } end
		table.sort(nameList, function(a, b) return a.name < b.name end)
	end
	most = most or 12
	local later = {}
	for _, item in ipairs(nameList) do
		local at = item.name:find(text, 1, true)
		if at == 1 then
			found[#found + 1] = item
			if #found >= most then break end
		elseif at and #later < most then
			later[#later + 1] = item
		end
	end
	for _, item in ipairs(later) do
		if #found >= most then break end
		found[#found + 1] = item
	end
	return found
end

-- The distinct items of the bags, by name: { { id, name } }.
function TR.BagItems()
	local seen, out = {}, {}
	for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
		for slot = 1, Plain(ns.Call(C_Container.GetContainerNumSlots, bag), "number") or 0 do
			local info = ns.Call(C_Container.GetContainerItemInfo, bag, slot)
			local id = type(info) == "table" and Plain(info.itemID, "number")
			if id and not seen[id] and not Plain(info.isBound, "boolean") then
				seen[id] = true
				out[#out + 1] = { id = id, name = ItemName(id) }
			end
		end
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

local function Watch(itemID)
	local ok, why = TD.Add(itemID)
	if not ok and why == "full" then Say("The list holds " .. TD.WATCH_MAX .. " items: remove one first") end
	Select(itemID)
	PaintAll()
end

-- A menu of items to pick one to watch (the search's matches, the bags).
local function PickFrom(owner, title, items)
	if #items == 0 then return false end
	ns.ContextMenu(owner, function(_, root)
		root:CreateTitle(title)
		for index, item in ipairs(items) do
			if index > 30 then break end
			root:CreateButton(ItemName(item.id), function() Watch(item.id) end)
		end
	end)
	return true
end

-- (0.99.487) a text of a theme role at x, y of its parent's top left (justify "RIGHT": x is its right edge)
local function SText(parent, font, role, x, y, justify)
	local fs = Skin.Text(parent, font, role)
	if justify == "RIGHT" then fs:SetPoint("TOPRIGHT", parent, "TOPLEFT", x, -y) else fs:SetPoint("TOPLEFT", x, -y) end
	fs:SetJustifyH(justify or "LEFT")
	return fs
end

-- 0.99.497 (his screenshots of 2026-12-12 03:56, 06:07 and 06:08: "Buy under 8g 95s" read 8 and 5, 10g 99s read 10 and
-- 9, 14g 88s read 14 and 8): a number box as wide as `digits` digits need in its own font - the 30 wide silver and
-- copper boxes hold two digits of the game's font, not of a wider one, and an edit box too narrow shows its last
-- digit only. Sets the box's width, `least` at the least, and returns it.
local digitMeasure
local function FitBox(e, digits, least)
	if not digitMeasure then
		digitMeasure = UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		digitMeasure:Hide()
	end
	local file, size, flags = e:GetFont()
	if file then digitMeasure:SetFont(file, size, flags) end
	digitMeasure:SetText(("8"):rep(digits))
	-- (Skin.Input's insets, 6 and 6, and 4 to spare)
	local w = math.max(least, math.ceil(Plain(digitMeasure:GetUnboundedStringWidth(), "number") or 0) + 16)
	e:SetWidth(w)
	return w
end

-- A button that posts, cancels or buys: the watch stands still under the pointer (Hand, above).
local function ActionButton(parent, width, height, label, kind, onClick)
	local b = Skin.Button(parent, width, height, label, kind, kind == "main" and "GameFontNormal" or nil)
	b:SetScript("OnClick", Guard(onClick))
	b:SetScript("OnEnter", Guard(function() Hand(true) end))
	b:SetScript("OnLeave", Guard(function() Hand(false) end))
	-- (0.99.494) also while it takes no press ("Checking...", a snipe's "..."): the pointer coming to it is what has
	-- the item searched again (TD.Hold), and a button that waits for that search must not wait for a pointer it cannot feel
	b:SetMotionScriptsWhileDisabled(true)
	return b
end

-- A watch list row (the list panel's own x): an item - icon 8, name 34, then Lowest / Listed / Bags / You
-- right-aligned - or a folder's head (0.99.489): an arrow, its name, how many items it holds.
--   Left click: the item is shown / the folder opens or closes. Right click: a menu (an item: move it to a folder,
--   out of its folder, remove it; a folder: rename, delete - its items stay on the list).
--   A row is dragged onto a folder (its head or one of its items) to move the item there; onto an item without a
--   folder, or the list's empty part, to take it out of its folder. An item dropped from the bags on a row is watched
--   in that row's folder. The wheel scrolls the list.
local dragged -- the item of the row being dragged
local function FolderAt(row)
	local line = row and row.line
	if not line then return nil end
	return line.folder and line.folder.id or line.inFolder
end
local function BuildRow(parent, index, width)
	local row = CreateFrame("Button", nil, parent)
	row:SetSize(width, ROW_H)
	row:SetPoint("TOPLEFT", 4, -(LIST_ROWS_Y + (index - 1) * ROW_STEP))
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.alert = row:CreateTexture(nil, "BACKGROUND")
	row.alert:SetAllPoints()
	row.alert:SetColorTexture(0.9, 0.2, 0.15, 0.28)
	row.pick = Skin.Fill(row, "sel", "BACKGROUND", 1)
	row.pickBar = row:CreateTexture(nil, "ARTWORK")
	row.pickBar:SetPoint("TOPLEFT")
	row.pickBar:SetPoint("BOTTOMLEFT")
	row.pickBar:SetWidth(2)
	Skin.OnApply(function(t) row.pickBar:SetColorTexture(Skin.RGBA(t.selBar)) end)
	-- where a dragged item would land: this row's folder
	row.drop = row:CreateTexture(nil, "BACKGROUND", nil, 3)
	row.drop:SetAllPoints()
	Skin.OnApply(function(t) row.drop:SetColorTexture(Skin.RGBA(t.sel)) end)
	row.drop:Hide()
	local hover = row:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	Skin.OnApply(function(t) hover:SetColorTexture(Skin.RGBA(t.hover)) end)
	local line = row:CreateTexture(nil, "BACKGROUND", nil, 2)
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	Skin.OnApply(function(t) line:SetColorTexture(Skin.RGBA(t.rule)) end)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(20, 20)
	row.icon:SetPoint("LEFT", 6, 0)
	row.card = NewCard(row, row.icon, 20)
	row.name = Skin.Text(row, "GameFontHighlight", "text")
	row.name:SetPoint("LEFT", 32, 0)
	row.name:SetWidth(math.max(20, width - 32 - NAME_ROOM))
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.indent = 0
	row.price = Skin.Text(row, "GameFontHighlight", "text")
	row.price:SetPoint("RIGHT", row, "LEFT", width - COL_PRICE, 0)
	row.units = Skin.Text(row, "GameFontHighlight", "text")
	row.units:SetPoint("RIGHT", row, "LEFT", width - COL_UNITS, 0)
	row.bags = Skin.Text(row, "GameFontHighlight", "text")
	row.bags:SetPoint("RIGHT", row, "LEFT", width - COL_BAGS, 0)
	row.state = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	row.state:SetPoint("RIGHT", row, "LEFT", width - COL_STATE, 0)
	row.state:SetWidth(COL_BAGS - COL_STATE - 2)
	row.state:SetJustifyH("RIGHT")
	row.state:SetWordWrap(false)
	-- the item is being checked right now: Blizzard's small spinner between the name and the price, faint (report
	-- 20261210-051936: "a nice little loading icon that doesn't stand out, showing when it refreshes")
	row.spin = CreateFrame("Frame", nil, row, "SpinnerTemplate")
	row.spin:SetSize(12, 12)
	row.spin:SetPoint("RIGHT", row.price, "LEFT", -4, 0)
	row.spin:SetAlpha(0.6)
	row.spin:Hide()
	-- a folder's head
	row.fold = row:CreateTexture(nil, "ARTWORK")
	row.fold:SetSize(14, 14)
	row.fold:SetPoint("LEFT", 8, 0)
	row.fname = Skin.Text(row, "GameFontNormal", "head")
	row.fname:SetPoint("LEFT", 32, 0)
	row.fname:SetWidth(math.max(20, width - 32 - 110))
	row.fname:SetJustifyH("LEFT")
	row.fname:SetWordWrap(false)
	row.fcount = Skin.Text(row, "GameFontHighlightSmall", "muted")
	row.fcount:SetPoint("RIGHT", row, "LEFT", width - COL_STATE, 0)
	row.itemParts = { row.icon, row.card, row.name, row.price, row.units, row.bags, row.state }
	row.folderParts = { row.fold, row.fname, row.fcount }
	for _, part in ipairs(row.folderParts) do part:Hide() end
	row:SetScript("OnClick", Guard(function(self, button)
		-- an item on the pointer (from the bags): watched, in this row's folder
		local kind, cursorItem = GetCursorInfo()
		if Drop() then
			cursorItem = kind == "item" and Plain(cursorItem, "number") or nil
			local folder = FolderAt(self)
			if cursorItem and folder then TD.SetFolder(cursorItem, folder) end
			return
		end
		local line = self.line
		if not line then return end
		if line.folder then
			local f = line.folder
			if button == "RightButton" then
				ns.ContextMenu(self, function(_, root)
					root:CreateTitle(f.name)
					root:CreateButton("Rename", function() TR.RenameFolder(f.id) end)
					root:CreateButton("Delete the folder (its items stay)", function()
						TD.RemoveFolder(f.id)
						PaintAll()
					end)
				end)
				return
			end
			TD.SetFolderClosed(f.id, not f.closed)
			PaintList()
			return
		end
		local itemID = line.itemID
		if button == "RightButton" then
			ns.ContextMenu(self, function(_, root)
				root:CreateTitle(ItemName(itemID))
				for _, f in ipairs(TD.Folders()) do
					if f.id ~= line.inFolder then
						root:CreateButton("Move to " .. f.name, function()
							TD.SetFolder(itemID, f.id)
							PaintList()
						end)
					end
				end
				if line.inFolder then
					root:CreateButton("Take out of its folder", function()
						TD.SetFolder(itemID, nil)
						PaintList()
					end)
				end
				root:CreateButton("Remove from the list", function()
					TD.Remove(itemID)
					if selected == itemID then selected = nil Select(TD.Watched()[1]) end
					PaintAll()
				end)
			end)
			return
		end
		Select(itemID)
	end))
	row:SetScript("OnReceiveDrag", Guard(function(self)
		local kind, cursorItem = GetCursorInfo()
		if not Drop() then return end
		cursorItem = kind == "item" and Plain(cursorItem, "number") or nil
		local folder = FolderAt(self)
		if cursorItem and folder then TD.SetFolder(cursorItem, folder) end
	end))
	-- dragging the row itself: its item goes to the folder of the row it is let go over
	row:RegisterForDrag("LeftButton")
	row:SetScript("OnDragStart", Guard(function(self)
		local line = self.line
		if not (line and line.itemID and win.ghost) then return end
		dragged = line.itemID
		win.ghost.icon:SetTexture(TR.Icon(dragged))
		win.ghost.name:SetText(ItemName(dragged))
		win.ghost:Show()
	end))
	row:SetScript("OnDragStop", Guard(function()
		if not dragged then return end
		local itemID = dragged
		dragged = nil
		win.ghost:Hide()
		for _, other in ipairs(win.rows) do
			other.drop:Hide()
			if other:IsShown() and other:IsMouseOver() then
				TD.SetFolder(itemID, FolderAt(other))
				PaintList()
				return
			end
		end
		-- let go on the list's empty part: out of its folder
		if win.list:IsMouseOver() then
			TD.SetFolder(itemID, nil)
			PaintList()
		end
	end))
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", Guard(function(_, delta) TR.ScrollList(delta) end))
	row:SetScript("OnEnter", function(self)
		if not self.itemID or dragged then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetItemByID(self.itemID)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	row:Hide()
	return row
end

-- The list under the chart (My auctions / Sold / Log): the heads, a row per line that fits, the sums at its foot. No
-- back of its own: it sits in its panel.
local function BuildLog(parent, width, height)
	local log = CreateFrame("Frame", nil, parent)
	log:SetSize(width, height)
	local each = width >= LOG_EACH
	local right = width - 14
	log.right = right
	-- (the name ends before the right columns where they stand furthest left: My auctions, beside a row's Cancel)
	local nameX, nameW = 182, (each and right - 240 or right - 110) - (CANCEL_W + 8) - 182
	log.nameX, log.nameW = nameX, math.max(40, nameW)
	-- the column heads, written by the view (PaintTabs)
	log.heads = { SText(log, "GameFontNormalSmall", "head", 10, 8), SText(log, "GameFontNormalSmall", "head", nameX - 22, 8),
		SText(log, "GameFontNormalSmall", "head", right - 120, 8, "RIGHT"), SText(log, "GameFontNormalSmall", "head", right, 8, "RIGHT") }
	log.heads[3]:SetShown(each)
	Skin.Rule(log, 24, 8, width - 16)
	log.rows = {}
	for index = 1, math.max(1, math.floor((height - LOG_TOP - LOG_FOOT) / LOG_ROW)) do
		local row = CreateFrame("Frame", nil, log)
		row:SetSize(width, LOG_ROW)
		row:SetPoint("TOPLEFT", 0, -(LOG_TOP + (index - 1) * LOG_ROW))
		if index % 2 == 0 then
			local stripe = row:CreateTexture(nil, "BACKGROUND", nil, 1)
			stripe:SetAllPoints()
			stripe:SetColorTexture(1, 1, 1, 0.025)
		end
		-- a marked line: the band and bar the listings Buy takes have
		row.mark = row:CreateTexture(nil, "BACKGROUND", nil, 2)
		row.mark:SetPoint("TOPLEFT", 4, 0)
		row.mark:SetPoint("BOTTOMRIGHT", -4, 0)
		row.bar = row:CreateTexture(nil, "ARTWORK")
		row.bar:SetPoint("TOPLEFT", 4, 0)
		row.bar:SetSize(2, LOG_ROW)
		local over = row:CreateTexture(nil, "HIGHLIGHT")
		over:SetAllPoints(row.mark)
		Skin.OnApply(function(t)
			local r, g, b = Skin.RGBA(t.selBar)
			row.mark:SetColorTexture(r, g, b, 0.22)
			row.bar:SetColorTexture(r, g, b, 1)
			over:SetColorTexture(Skin.RGBA(t.hover))
		end)
		row.mark:Hide()
		row.bar:Hide()
		row.when = SText(row, "GameFontHighlight", "text", 10, 3)
		row.kind = SText(row, "GameFontHighlight", "text", 104, 3)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(16, 16)
		row.icon:SetPoint("TOPLEFT", nameX - 22, -2)
		row.name = SText(row, "GameFontHighlight", "text", nameX, 3)
		row.name:SetWidth(math.max(40, nameW))
		row.name:SetWordWrap(false)
		row.each = SText(row, "GameFontHighlight", "text", right - 120, 3, "RIGHT")
		row.each:SetShown(each)
		row.total = SText(row, "GameFontHighlight", "text", right, 3, "RIGHT")
		-- (0.99.488) My auctions: this auction's own Cancel
		row.cancel = ActionButton(row, CANCEL_W, LOG_ROW - 2, CANCEL_ONE, "plain", function()
			local a = row.auction
			if a then CancelAuction(a.itemID, { id = a.id, unit = a.unit }) end
		end)
		row.cancel:SetPoint("TOPRIGHT", row, "TOPLEFT", right, -1)
		TR.TipOn(row, function(self) return not TL.Dragging() and self.tipItem or nil end)
		if row.SetMouseClickEnabled then row:SetMouseClickEnabled(true) end
		row:SetScript("OnMouseDown", Guard(function(self, mouse) if mouse == "LeftButton" and not GetCursorInfo() then TR.PressLine(self) end end))
		row:SetScript("OnMouseUp", Guard(function() if GetCursorInfo() then TR.Drop() end end))
		row:SetScript("OnReceiveDrag", Guard(function() TR.Drop() end))
		row.cancel:Hide()
		row:Hide()
		log.rows[index] = row
	end
	log.empty = Skin.Text(log, "GameFontDisableLarge", "muted")
	log.empty:SetPoint("CENTER")
	-- the numbers: a small name over each, as the order panel's facts; at the right Today / All time over the count
	local foot, side = height - LOG_FOOT + 4, 130
	Skin.Rule(log, foot - 1, 8, width - 16)
	log.facts = {}
	local room = width - 10 - side
	local cells = math.max(1, math.min(5, math.floor(room / 92)))
	for index = 1, cells do
		local x = 10 + math.floor((index - 1) * room / cells)
		local cell = { label = SText(log, "GameFontDisableSmall", "label", x, foot + 6), value = SText(log, "GameFontHighlight", "text", x, foot + 22) }
		cell.value:SetWidth(math.floor(room / cells) - 6)
		cell.value:SetJustifyH("LEFT")
		cell.value:SetWordWrap(false)
		log.facts[index] = cell
	end
	log.periods = {}
	for index, def in ipairs({ { "Today", 52, true }, { "All time", 62, false } }) do
		local b = Skin.Button(log, def[2], 20, def[1], "seg")
		b.today = def[3]
		b:SetPoint("TOPRIGHT", log, "TOPLEFT", index == 1 and right - 64 or right, -(foot + 3))
		b:SetScript("OnClick", Guard(function(self) TR.SetPeriod(self.today) end))
		log.periods[index] = b
	end
	log.range = SText(log, "GameFontDisableSmall", "muted", right, foot + 28, "RIGHT")
	log.drag = CreateFrame("Frame", nil, log) -- (runs only while the button is held on a line)
	log.drag:Hide()
	log.drag:SetScript("OnUpdate", Guard(function() TR.DragMarks() end))
	log:EnableMouseWheel(true)
	log:SetScript("OnMouseWheel", Guard(function(_, delta)
		logOffset = math.max(0, logOffset - delta * 3)
		PaintTabs()
	end))
	return log
end

-- The snipes' panel: its heading (the count, the Sound tick, the per cent) and a row per snipe - the item's icon and
-- name, its price over how far under the next price it is, Buy. A row's tooltip lists every listing of the item; a
-- click shows the item in the chart and the panel.
local function BuildSnipes(parent, width, height, onBuy, onPct, onPick)
	local box = Skin.Panel(parent, width, height, "Snipes")
	box.title = SText(box, "GameFontNormal", "muted", 80, 11)
	box.empty = Skin.Text(box, "GameFontDisable", "muted")
	box.empty:SetPoint("CENTER", 0, -(Skin.HEAD_H + SNIPE_ALERT) / 2)
	box.empty:SetText("Nothing far under the rest right now")
	-- (0.99.492, the user: "...") the shown item's alert price: gold, silver, copper under the heading
	local alertY = Skin.HEAD_H + 5
	SText(box, "GameFontHighlightSmall", "label", 12, alertY + 4):SetText("Alert under")
	box.alertParts = {}
	local ax = 86
	for index, unit in ipairs(UNITS) do
		local e = Skin.Input(box, 28, 20, "GameFontHighlightSmall")
		local w = FitBox(e, index == 1 and 4 or 2, index == 1 and 44 or 32)
		e:SetPoint("TOPLEFT", ax, -alertY)
		e:SetNumeric(true)
		e:SetMaxLetters(index == 1 and 6 or 2)
		e:SetJustifyH("RIGHT")
		e.traderField = true
		e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		e:SetScript("OnTabPressed", function(self)
			self:ClearFocus()
			box.alertParts[UNITS[index % #UNITS + 1].key]:SetFocus()
		end)
		e:SetScript("OnEscapePressed", function(self)
			self.left = true
			self:ClearFocus()
		end)
		e:SetScript("OnEditFocusLost", Guard(function(self)
			if self.left then
				self.left = nil
				TR.Paint()
				return
			end
			SetAlert()
		end))
		e:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("A listing of this item at or under this price is a snipe too", 1, 1, 1)
			GameTooltip:Show()
		end)
		e:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
		local coin = box:CreateTexture(nil, "ARTWORK")
		coin:SetSize(12, 12)
		coin:SetTexture(unit.icon)
		coin:SetPoint("LEFT", e, "RIGHT", 2, 0)
		box.alertParts[unit.key] = e
		ax = ax + w + 18
	end
	box.alertItem = SText(box, "GameFontDisableSmall", "muted", width - 12, alertY + 4, "RIGHT")
	box.alertItem:SetWidth(math.max(20, width - 12 - ax - 6))
	box.alertItem:SetJustifyH("RIGHT")
	box.alertItem:SetWordWrap(false)
	Skin.Rule(box, alertY + 24, 8, width - 16)
	local pctX = width - 34
	SText(box, "GameFontHighlightSmall", "label", width - 12, 11, "RIGHT"):SetText("%")
	box.pct = Skin.Input(box, 28, 20, "GameFontHighlightSmall")
	box.pct:SetPoint("TOPLEFT", pctX - 24, -6)
	box.pct:SetNumeric(true)
	box.pct:SetMaxLetters(2)
	box.pct:SetJustifyH("CENTER")
	box.pct:SetScript("OnEnterPressed", Guard(onPct))
	box.pct:SetScript("OnEscapePressed", function(self) self:ClearFocus() TR.Paint() end)
	box.pct:SetScript("OnEditFocusLost", Guard(onPct))
	-- (0.99.510, report 20261213-085250) what a snipe is, where its per cent is written
	box.pct:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("A snipe: a few listings this far under the next one", 1, 1, 1)
		GameTooltip:AddLine(("and this far under the normal price (%d%% at least)"):format(TD.SNIPE_MARGIN), 1, 0.82, 0)
		GameTooltip:Show()
	end)
	box.pct:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	local underText = SText(box, "GameFontHighlightSmall", "label", pctX - 30, 11, "RIGHT")
	underText:SetText("Under by") -- (0.99.512: under the next listing and under the normal price - the box's tooltip)
	box.sound = CreateFrame("CheckButton", nil, box, "UICheckButtonTemplate")
	box.sound:SetSize(22, 22)
	box.sound:SetPoint("RIGHT", underText, "LEFT", -52, 0)
	box.sound:SetScript("OnClick", Guard(function(self)
		TD.SetSound(self:GetChecked() and true or false)
		if TD.Sound() then PlaySound(SOUNDKIT.RAID_WARNING or 8959, "Master") end -- what it sounds like
	end))
	local soundText = Skin.Text(box, "GameFontHighlightSmall", "label")
	soundText:SetPoint("LEFT", box.sound, "RIGHT", 0, 0)
	soundText:SetText("Sound")
	box.cards = {}
	local rowW = width - 8
	for index = 1, math.max(1, math.floor((height - Skin.HEAD_H - 10 - SNIPE_ALERT) / SNIPE_STEP)) do
		local row = CreateFrame("Button", nil, box)
		row:SetSize(rowW, SNIPE_ROW_H)
		row:SetPoint("TOPLEFT", 4, -(Skin.HEAD_H + 6 + SNIPE_ALERT + (index - 1) * SNIPE_STEP))
		local back = row:CreateTexture(nil, "BACKGROUND")
		back:SetAllPoints()
		back:SetColorTexture(0.9, 0.2, 0.15, 0.16)
		local hover = row:CreateTexture(nil, "HIGHLIGHT")
		hover:SetAllPoints()
		Skin.OnApply(function(t) hover:SetColorTexture(Skin.RGBA(t.hover)) end)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(24, 24)
		row.icon:SetPoint("LEFT", 6, 0)
		row.card = NewCard(row, row.icon, 24)
		row.name = SText(row, "GameFontHighlight", "text", 38, 3)
		row.name:SetWidth(rowW - 38 - 70 - 100)
		row.name:SetWordWrap(false)
		row.next = SText(row, "GameFontDisableSmall", "muted", 38, 20)
		row.price = SText(row, "GameFontHighlight", "text", rowW - 70, 3, "RIGHT")
		row.pct = Text(row, "GameFontGreenSmall", rowW - 70, 20, "RIGHT")
		row.buy = ActionButton(row, 54, 24, "Buy", "main", function() onBuy(row.snipe) end)
		row.buy:SetPoint("RIGHT", -4, 0)
		row:SetScript("OnClick", Guard(function(self) if self.snipe then onPick(self.snipe.itemID) end end))
		row:SetScript("OnEnter", Guard(function(self) if self.snipe then SnipeTip(self, self.snipe) end end))
		row:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
		row:Hide()
		box.cards[index] = row
	end
	return box
end

-- The order panel (sketch A's right column), from its top: the heading "Order" with the item's name; the offer to
-- post as many again (or, without one, yours on sale); Sell (price each, count, duration, deposit, Post, Cancel); Buy;
-- This card (24 h sales here, yours bought and sold, profit) when the panel is tall enough; the last press's note;
-- the cheapest listings down to the foot; the web data's credit. Every x and y is the panel's own.
-- 0.99.501: the order panel as the sketch of 2026-12-12 (docs/mockups/trader-v3; the user's yes to "..."): the item at its head, a row of facts, the cheapest listings FIRST - where the
-- decision is made - with the line your post would stand on among them, then Buy under with its Buy on the same
-- line, then Sell: the price, the floor, what the cards cost you and what a sale would leave, the count, the
-- duration with the deposit, and Post and Cancel undercut side by side. Top down (inner width = width - 24):
--   head 44 (icon 26, the name) | facts 48 (Lowest, Listed, Have, Sold 24 h) | Cheapest listings: a heading 26 and
--   LADDER_STEP a row, 2 to LADDER_MAX rows - what the height leaves | Buy under 28 (Buy on its own 30 when the line
--   has no room for it) and its line 20 | Sell 28 | price 46 | floor 30 | paid 26 | count 30 | duration 30 (the
--   deposit on that line from 380 wide, else on its own 26) | the two buttons 42 | the note or the offer 50 |
--   the credit 24.
-- What came after the sketch has its place in it: the floor under the price, "N under it" and the normal price on
-- the line under Buy under, the note under the buttons. The sketch's margin was the price minus what was paid; here
-- it is what a sale leaves after the house's cut.
local function BuildPanel(parent, width, height)
	local box = Skin.Panel(parent, width, height)
	local inner, right = width - 2 * PANEL_PAD, width - PANEL_PAD
	local FIELD_X = PANEL_PAD + 88
	local wide = width >= 380
	-- the head: the item shown
	box.icon = box:CreateTexture(nil, "ARTWORK")
	box.icon:SetSize(26, 26)
	box.icon:SetPoint("TOPLEFT", PANEL_PAD, -9)
	box.iconCard = NewCard(box, box.icon, 26)
	box.itemName = SText(box, "GameFontNormalLarge", "head", PANEL_PAD + 34, 14)
	box.itemName:SetWidth(inner - 34)
	box.itemName:SetWordWrap(false)
	-- (0.99.521, report 20261214-192023 "...") the item's tooltip on its icon and name
	box.itemHit = CreateFrame("Frame", nil, box)
	box.itemHit:SetPoint("TOPLEFT", PANEL_PAD, -6)
	box.itemHit:SetSize(inner, 34)
	TR.TipOn(box.itemHit, function() return selected end)
	Skin.Rule(box, 44, 1, width - 2)
	-- the facts: a small name over each number
	box.facts = {}
	local fx = PANEL_PAD
	for index, def in ipairs({ { "Lowest", 0.36 }, { "Listed", 0.18 }, { "Have", 0.2 }, { "Sold 24 h", 0.26 } }) do
		local cell = math.floor(inner * def[2])
		SText(box, "GameFontDisableSmall", "label", fx, 52):SetText(def[1])
		local value = SText(box, "GameFontHighlight", "text", fx, 68)
		value:SetWidth(cell - 6)
		value:SetWordWrap(false)
		value:SetJustifyH("LEFT")
		box.facts[index] = value
		fx = fx + cell
	end
	Skin.Rule(box, 92, 1, width - 2)
	local y = 102
	local function Section(title)
		local head = SText(box, "GameFontNormal", "head", PANEL_PAD, y)
		head:SetText(title)
		Skin.Rule(box, y + 18, PANEL_PAD, inner)
		y = y + 28
		return head
	end
	local function Label(text, dy) SText(box, "GameFontHighlight", "label", PANEL_PAD, y + (dy or 5)):SetText(text) end
	-- a value in a field: the theme's input fill and edge, the number right-aligned and written in place (0.99.489:
	-- it could only be moved by its arrows), a coin, arrows at its right. onType runs when the writing ends - Enter,
	-- Tab (on to the next field), a click elsewhere in the window, a press of Post; Escape leaves the box as it was.
	local fields = {}
	local function Field(x, w, icon, onUp, onDown, onType, letters)
		local f = CreateFrame("Frame", nil, box)
		f:SetSize(w, 24)
		f:SetPoint("TOPLEFT", x, -y)
		Skin.Fill(f, "input")
		Skin.Edge(f, "inputEdge")
		local edit = CreateFrame("EditBox", nil, f)
		edit:SetPoint("TOPLEFT", 2, 0)
		edit:SetPoint("BOTTOMRIGHT", icon and -30 or -18, 0)
		edit:SetFontObject("GameFontHighlight")
		edit:SetJustifyH("RIGHT")
		edit:SetAutoFocus(false)
		edit:SetNumeric(true)
		edit:SetMaxLetters(letters)
		edit.traderField = true
		Skin.OnApply(function(t) edit:SetTextColor(Skin.RGBA(t.text)) end)
		local index = #fields + 1
		fields[index] = edit
		edit:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		edit:SetScript("OnTabPressed", function(self)
			self:ClearFocus()
			fields[index % #fields + 1]:SetFocus()
		end)
		edit:SetScript("OnEscapePressed", function(self)
			self.left = true
			self:ClearFocus()
		end)
		edit:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
		edit:SetScript("OnEditFocusLost", Guard(function(self)
			self:HighlightText(0, 0)
			if self.left then
				self.left = nil
				PaintBox()
				return
			end
			onType()
		end))
		f.edit = edit
		if icon then
			f.icon = f:CreateTexture(nil, "ARTWORK")
			f.icon:SetSize(12, 12)
			f.icon:SetTexture(icon)
			f.icon:SetPoint("RIGHT", f, "RIGHT", -17, 0)
		end
		f.up = Arrow(f, true, onUp)
		f.up:SetSize(12, 12)
		f.up:SetPoint("TOPRIGHT", -3, -1)
		f.down = Arrow(f, false, onDown)
		f.down:SetSize(12, 12)
		f.down:SetPoint("BOTTOMRIGHT", -3, 1)
		return f
	end
	-- Three small boxes - gold, silver, copper, each with its coin - at the fields' x on the line y stands at (Buy
	-- under, the floor). onDone runs when the writing ends (Enter, Tab on to the next, a click elsewhere); Escape
	-- leaves them as they were. Returns the boxes by coin and the x where they end.
	local function Coins(onDone)
		local parts, ux = {}, FIELD_X
		for index, unit in ipairs(UNITS) do
			local e = Skin.Input(box, 30, 24)
			-- (0.99.502: 36 at the least for two digits - the Price each boxes, whose "99" shows whole on his screen, give
			-- their digits 24 units; 30 gave 18, and FitBox's own measure only 4 to spare)
			local w = FitBox(e, index == 1 and 4 or 2, index == 1 and 48 or 36)
			e:SetPoint("TOPLEFT", ux, -y)
			e:SetNumeric(true)
			e:SetMaxLetters(index == 1 and 6 or 2)
			e:SetJustifyH("RIGHT")
			e.traderField = true
			e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
			e:SetScript("OnTabPressed", function(self)
				self:ClearFocus()
				parts[UNITS[index % #UNITS + 1].key]:SetFocus()
			end)
			e:SetScript("OnEscapePressed", function(self)
				self.left = true
				self:ClearFocus()
			end)
			e:SetScript("OnEditFocusLost", Guard(function(self)
				if self.left then
					self.left = nil
					PaintBox()
					return
				end
				onDone()
			end))
			local coin = box:CreateTexture(nil, "ARTWORK")
			coin:SetSize(12, 12)
			coin:SetTexture(unit.icon)
			coin:SetPoint("LEFT", e, "RIGHT", 2, 0)
			parts[unit.key] = e
			ux = ux + w + 18
		end
		return parts, ux
	end

	-- The cheapest listings, first: as many rows as the height leaves over what stands under them.
	-- (a panel under 380 wide gives Buy and the deposit a line of their own, 30 and 26; a short one has a lower note)
	local under = 8 + 28 + 20 + 28 + 46 + 30 + 26 + 30 + 30 + (wide and 0 or 56) + 42 + (height >= 660 and 50 or 34) + 24
	-- (0.99.506) which of them are shown when there are more than the lines, in cards: "1-38 of 92" (PaintBox)
	box.ladderCount = SText(box, "GameFontHighlightSmall", "muted", right, y + 2, "RIGHT")
	box.ladderHead = Section("Cheapest listings")
	box.ladder = {}
	local function Wheel(frame)
		frame:EnableMouseWheel(true)
		frame:SetScript("OnMouseWheel", Guard(function(_, delta) TR.ScrollLadder(delta) end))
	end
	for index = 1, math.max(2, math.min(LADDER_MAX, math.floor((height - y - under) / LADDER_STEP))) do
		local ly = y + (index - 1) * LADDER_STEP
		-- the price, how many at it, and whose it is: "You" on a line of yours (with its own Cancel at the right end,
		-- 0.99.488), "Post" on the line your post would stand on
		local line = { price = SText(box, "GameFontHighlight", "text", PANEL_PAD, ly + 4), units = SText(box, "GameFontHighlight", "text", PANEL_PAD + 148, ly + 4, "RIGHT"),
			you = Text(box, "GameFontNormalSmall", PANEL_PAD + 158, ly + 5) }
		line.you:SetWidth(inner - 158)
		line.you:SetJustifyH("LEFT")
		line.you:SetWordWrap(false)
		line.cancel = ActionButton(box, 52, LADDER_STEP - 4, CANCEL_ONE, "plain", function(self)
			if self.pick and selected and not view then CancelAuction(selected, self.pick) end
		end)
		line.cancel:SetPoint("TOPRIGHT", box, "TOPLEFT", right, -(ly + 2))
		line.cancel:Hide()
		-- (0.99.492, the user: "...") the line is a button; the lines Buy would take
		-- now (somebody else's, at or under Buy under) carry a mark at their left and a band across them (0.99.497)
		line.hit = CreateFrame("Button", nil, box)
		line.hit:SetPoint("TOPLEFT", PANEL_PAD - 6, -ly)
		line.hit:SetSize(right - 58 - PANEL_PAD + 6, LADDER_STEP)
		local over = line.hit:CreateTexture(nil, "HIGHLIGHT")
		over:SetAllPoints()
		Skin.OnApply(function(t) over:SetColorTexture(Skin.RGBA(t.hover)) end)
		line.mark = box:CreateTexture(nil, "ARTWORK")
		line.mark:SetSize(2, LADDER_STEP - 4)
		line.mark:SetPoint("TOPLEFT", PANEL_PAD - 6, -(ly + 2))
		Skin.OnApply(function(t) line.mark:SetColorTexture(Skin.RGBA(t.selBar)) end)
		line.mark:Hide()
		line.band = box:CreateTexture(nil, "BORDER") -- (over the panel's own fill, under the line's text)
		line.band:SetPoint("TOPLEFT", PANEL_PAD - 6, -ly)
		line.band:SetSize(right - PANEL_PAD + 6, LADDER_STEP)
		Skin.OnApply(function(t)
			local r, g, b = Skin.RGBA(t.selBar)
			line.band:SetColorTexture(r, g, b, 0.22)
		end)
		line.band:Hide()
		-- the line your post would stand on: a hairline over and under it (the sketch's dashed box), and between them a
		-- gold tint with a bar at its left (0.99.609, the user: "..."; gold as the
		-- word Post and the chart's line of your price, so it is never taken for the lines Buy would take)
		line.ghost = {}
		local tint = box:CreateTexture(nil, "BACKGROUND", nil, 2)
		tint:SetPoint("TOPLEFT", PANEL_PAD - 6, -ly)
		tint:SetSize(right - PANEL_PAD + 6, LADDER_STEP)
		tint:SetColorTexture(1, 0.82, 0, 0.13)
		tint:Hide()
		local bar = box:CreateTexture(nil, "ARTWORK")
		bar:SetPoint("TOPLEFT", PANEL_PAD - 6, -ly)
		bar:SetSize(3, LADDER_STEP)
		bar:SetColorTexture(1, 0.82, 0, 1)
		bar:Hide()
		line.ghost[3], line.ghost[4] = tint, bar
		for edge = 1, 2 do
			local hair = box:CreateTexture(nil, "BORDER")
			hair:SetPoint("TOPLEFT", PANEL_PAD - 6, -(ly + (edge - 1) * (LADDER_STEP - 1)))
			hair:SetSize(right - PANEL_PAD + 6, 1)
			hair:SetColorTexture(1, 0.82, 0, 0.6)
			hair:Hide()
			line.ghost[edge] = hair
		end
		-- (its word says what a click does now: on the line Buy under stands at, the click clears it)
		-- the last line the pick takes
		function line.hit:Marked()
			return self.unit ~= nil and selected ~= nil and TD.Under(selected) == self.unit and TD.PickLeft(selected) == self.count
		end
		local function Tip(self)
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			local n = self.count or 1
			GameTooltip:AddLine(self:Marked() and "Click: clear the mark" or n == 1 and "Click: mark this one" or ("Click: mark the %d cheapest"):format(n), 1, 1, 1)
			if self.owner then GameTooltip:AddLine("Right-click: whisper " .. self.owner, 1, 1, 1) end
			GameTooltip:Show()
		end
		line.hit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		line.hit:SetScript("OnClick", Guard(function(self, mouse)
			if not (self.unit and selected) then return end
			Unfocus(true)
			if mouse == "RightButton" then -- (0.99.521, report 20261214-192041)
				TR.Whisper(self.owner)
				return
			end
			-- (0.99.508, report 20261212-174223, "...") the line
			-- Buy under stands at, clicked again: no Buy under. A clicked one is a pick: the item's while it shows.
			if self:Marked() then
				TD.SetUnder(selected, nil)
				Say("Mark cleared", 4)
			else
				local n = self.count or 1
				TD.SetUnder(selected, self.unit, true, n)
				Say(n == 1 and "1 marked: Buy takes one, at most " .. Money(self.unit)
					or ("%d marked: Buy takes the cheapest first, one press each"):format(n), 8)
			end
			PaintBox()
			if GameTooltip:IsOwned(self) then Tip(self) end -- (its word is the other one now)
		end))
		line.hit:SetScript("OnEnter", Tip)
		line.hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
		line.hit:Hide()
		Wheel(line.hit)
		Wheel(line.cancel)
		box.ladder[index] = line
	end
	-- the wheel anywhere over the listings: a line that is a button takes it itself; on one that is none (the post's)
	-- and beside them the panel takes it, within the listings' rectangle - a frame that only measures, with no mouse
	-- of its own, so nothing lies over the lines' buttons
	local region = CreateFrame("Frame", nil, box)
	region:SetPoint("TOPLEFT", PANEL_PAD - 6, -y)
	region:SetSize(right - PANEL_PAD + 6, #box.ladder * LADDER_STEP)
	region:EnableMouse(false)
	box:EnableMouseWheel(true)
	box:SetScript("OnMouseWheel", Guard(function(_, delta) if region:IsMouseOver() then TR.ScrollLadder(delta) end end))
	y = y + #box.ladder * LADDER_STEP + 8

	-- Buy under: gold, silver and copper (0.99.489), and Buy on the same line where there is room for it
	Label("Buy under")
	local underEnd
	box.underParts, underEnd = Coins(SetUnder)
	box.under = box.underParts.gold -- (the window simulator's and old reports' name for the box)
	local buyRoom = right - underEnd - 4
	if buyRoom >= 90 then
		box.buy = ActionButton(box, math.min(150, buyRoom), 24, "Buy", "main", Buy) -- (0.99.507: 124 before - "Buy 279g 88s 90c" needs 132)
		box.buy:SetPoint("TOPRIGHT", box, "TOPLEFT", right, -y)
		y = y + 28
	else
		y = y + 28
		box.buy = ActionButton(box, inner, 24, "Buy", "main", Buy)
		box.buy:SetPoint("TOPLEFT", PANEL_PAD, -y)
		y = y + 30
	end
	-- under it: how many cards stand at or under the limit and what they cost together (0.99.494; why a press was
	-- asked about, while it is), and the item's normal price
	box.buyHint = SText(box, "GameFontHighlightSmall", "muted", FIELD_X, y + 2)
	box.buyHint:SetWidth(math.max(40, inner * 0.5))
	box.buyHint:SetWordWrap(false)
	box.normal = SText(box, "GameFontHighlightSmall", "muted", right, y + 2, "RIGHT")
	y = y + 20

	-- Sell
	Section("Sell")
	Label("Price each")
	box.parts = {}
	for index, unit in ipairs(UNITS) do
		local w = index == 1 and 66 or 56
		local x = FIELD_X + (index == 1 and 0 or (66 + 4 + (index - 2) * 60))
		local f = Field(x, w, unit.icon, function() Move(unit.copper) end, function() Move(-unit.copper) end, TypePrice, index == 1 and 6 or 2)
		box.parts[unit.key] = f
	end
	box.hint = SText(box, "GameFontDisableSmall", "muted", FIELD_X, y + 28)
	box.hintRoom = right - FIELD_X -- (Auto, 40 wide, stands at its right end while a price is written or moved: PaintBox)
	box.hint:SetWidth(math.max(40, box.hintRoom))
	box.hint:SetWordWrap(false)
	-- Auto: the price follows the listings again (shown while a price is written or moved)
	box.auto = Skin.Button(box, 40, 16, "Auto", "plain")
	box.auto:SetPoint("TOPRIGHT", box, "TOPLEFT", right, -(y + 26))
	box.auto:SetScript("OnClick", Guard(AutoPrice))
	box.auto:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("The price follows the listings again", 1, 1, 1)
		GameTooltip:Show()
	end)
	box.auto:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	box.auto:Hide()
	y = y + 46
	-- (0.99.494) the floor: the price Post never goes under by itself for this item
	Label("Floor")
	local floorEnd
	box.floorParts, floorEnd = Coins(SetFloor)
	local floorNote = SText(box, "GameFontDisableSmall", "muted", floorEnd + 2, y + 7)
	floorNote:SetWidth(math.max(10, right - floorEnd - 2))
	floorNote:SetWordWrap(false)
	-- (a panel too narrow for the words leaves them out: cut short they said nothing)
	floorNote:SetText(right - floorEnd - 2 >= 110 and "Post stays at or over it" or "")
	y = y + 30
	-- what the cards you hold cost each, and what one sale at the price would leave
	Label("Paid each", 2)
	box.paid = SText(box, "GameFontHighlight", "text", FIELD_X, y + 2)
	box.margin = SText(box, "GameFontHighlight", "text", right, y + 2, "RIGHT")
	local marginLabel = Skin.Text(box, "GameFontHighlight", "label")
	marginLabel:SetPoint("RIGHT", box.margin, "LEFT", -6, 0)
	marginLabel:SetText("Margin")
	y = y + 26
	Label("Count")
	local count = Field(FIELD_X, 54, nil, function() MoveCount(1) end, function() MoveCount(-1) end, TypeCount, 5)
	box.countEdit, box.countUp, box.countDown = count.edit, count.up, count.down
	box.inBags = SText(box, "GameFontHighlightSmall", "muted", FIELD_X + 62, y + 6)
	y = y + 30
	-- (0.99.486) how long a post stays up - Forever's three: 2 h, 8 h, 24 h (the Sell page's own Duration setting,
	-- one choice for both) - and the deposit the game keeps for this post, on the same line where there is room
	Label("Duration")
	box.durations = {}
	for index, def in ipairs(DURATIONS) do
		local b = Skin.Button(box, 46, 22, def.label, "seg")
		b:SetPoint("TOPLEFT", FIELD_X + (index - 1) * 46, -(y + 1))
		b.value = def.value
		b:SetScript("OnClick", Guard(function(self)
			ns.SetOption("auction", "duration", self.value)
			PaintBox()
		end))
		box.durations[index] = b
	end
	if wide then
		box.deposit = SText(box, "GameFontHighlight", "text", right, y + 5, "RIGHT")
		local depositLabel = Skin.Text(box, "GameFontHighlight", "label")
		depositLabel:SetPoint("RIGHT", box.deposit, "LEFT", -6, 0)
		depositLabel:SetText("Deposit")
	else
		y = y + 30
		Label("Deposit", 2)
		box.deposit = SText(box, "GameFontHighlight", "text", FIELD_X, y + 2)
		y = y - 4
	end
	y = y + 30
	-- Post, and Cancel undercut beside it
	local cancelW = wide and 150 or 128
	box.post = ActionButton(box, inner - cancelW - 8, 32, "Post", "main", Post)
	box.post:SetPoint("TOPLEFT", PANEL_PAD, -y)
	box.cancel = ActionButton(box, cancelW, 32, "Cancel undercut", "plain", CancelOne)
	box.cancel:SetPoint("TOPRIGHT", box, "TOPLEFT", right, -y)
	y = y + 42
	-- what the last press did; in its place, when every one you posted sold at one price, the offer to post as many
	-- again (0.99.486)
	box.note = SText(box, "GameFontDisable", "muted", PANEL_PAD, y)
	box.note:SetWidth(inner)
	box.note:SetJustifyV("TOP")
	box.note:SetMaxLines(3)
	box.offer = CreateFrame("Frame", nil, box)
	box.offer:SetSize(inner, 46)
	box.offer:SetPoint("TOPLEFT", PANEL_PAD, -y)
	Skin.Fill(box.offer, "offer")
	Skin.Edge(box.offer, "offerEdge")
	box.offerText = SText(box.offer, "GameFontHighlight", "offerText", 10, 8)
	box.offerText:SetWidth(inner - 110)
	box.offerText:SetJustifyV("TOP")
	box.again = ActionButton(box.offer, 82, 24, "Post", "main", function() PostAgain() end)
	box.again:SetPoint("RIGHT", -10, 0)
	box.offer:Hide()
	box.credit = Skin.Text(box, "GameFontDisableSmall", "muted")
	box.credit:SetPoint("BOTTOMLEFT", PANEL_PAD, 8)
	box.credit:SetWidth(inner)
	box.credit:SetJustifyH("LEFT")
	-- (0.99.503) another house's page: over everything under the facts row, so none of the controls takes a press.
	-- Top down: its title with the data's age 28 | the comparison first - it is what the view is asked for - three
	-- lines 26 each and their small print 30 | "Cheapest listings there" 28 and the house's order book, LADDER_STEP
	-- a row, what the height leaves (2 to LADDER_MAX rows) | the credit's room at the foot.
	local away = CreateFrame("Frame", nil, box)
	away:SetPoint("TOPLEFT", 1, -93)
	away:SetPoint("BOTTOMRIGHT", -1, 1)
	away:SetFrameLevel(box:GetFrameLevel() + 30)
	away:EnableMouse(true)
	Skin.Fill(away, "panel")
	local ax = PANEL_PAD - 1
	away.title = SText(away, "GameFontNormal", "head", ax, 9)
	away.age = SText(away, "GameFontDisableSmall", "muted", right - 1, 11, "RIGHT")
	Skin.Rule(away, 27, ax, inner)
	local function AwayRow(text, ry)
		local name = SText(away, "GameFontHighlight", "label", ax, ry)
		name:SetText(text)
		return SText(away, "GameFontHighlight", "text", right - 1, ry, "RIGHT"), name
	end
	away.here, away.hereLabel = AwayRow("Lowest here", 37)
	away.sellThere = AwayRow("Buy here, sell there", 63)
	away.sellHere = AwayRow("Buy there, sell here", 89)
	local small = SText(away, "GameFontDisableSmall", "muted", ax, 113)
	small:SetWidth(inner)
	small:SetJustifyH("LEFT")
	small:SetText("Sale price: the lowest listing, or the 24 h average paid if lower. After the house's cut.")
	local ay = 148
	SText(away, "GameFontNormal", "head", ax, ay):SetText("Cheapest listings there")
	Skin.Rule(away, ay + 18, ax, inner)
	away.lines = {}
	for index = 1, math.max(2, math.min(LADDER_MAX, math.floor((height - 93 - ay - 28 - 30) / LADDER_STEP))) do
		local ly = ay + 28 + (index - 1) * LADDER_STEP
		away.lines[index] = { price = SText(away, "GameFontHighlight", "text", ax, ly + 4),
			units = SText(away, "GameFontHighlight", "text", ax + 148, ly + 4, "RIGHT") }
	end
	away.none = SText(away, "GameFontHighlight", "muted", ax, ay + 32)
	away.credit = Skin.Text(away, "GameFontDisableSmall", "muted")
	away.credit:SetPoint("BOTTOMLEFT", ax, 7)
	away.credit:SetWidth(inner)
	away.credit:SetJustifyH("LEFT")
	away:Hide()
	box.away = away
	return box
end

-- The watch list's panel (the left column's top): heading, the search box and Bags, the column heads, the rows.
local function BuildWatchList(side, watchH, listX)
	-- the watch list's panel: heading, the search box and Bags, the column heads, the rows
	local list = Skin.Panel(win, side, watchH, "Watch list")
	list:SetPoint("TOPLEFT", listX, -TOP)
	win.list = list
	win.listCount = SText(list, "GameFontHighlightSmall", "muted", side - 12, 11, "RIGHT")
	local search = CreateFrame("EditBox", nil, list, "SearchBoxTemplate")
	search:SetSize(side - 12 - 70 - 18, 22)
	search:SetPoint("TOPLEFT", 18, -(Skin.HEAD_H + 8))
	search:SetAutoFocus(false)
	-- Suggestions under the box while typing (report 20261210-045631: "..."): the first SUGGEST matches, names that start with the text first; a click
	-- or Enter (the first one) adds it. The names come from one index kept while the window is used.
	local suggest = CreateFrame("Frame", nil, win)
	suggest:SetFrameStrata("DIALOG")
	suggest:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -4, -2)
	suggest:SetSize(side - 24, 10)
	Skin.Fill(suggest, "panel")
	Skin.Edge(suggest, "edge")
	suggest.rows = {}
	for index = 1, SUGGEST do
		local row = CreateFrame("Button", nil, suggest)
		row:SetSize(side - 28, 22)
		row:SetPoint("TOPLEFT", 2, -2 - (index - 1) * 22)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(18, 18)
		row.icon:SetPoint("LEFT", 2, 0)
		row.name = Skin.Text(row, "GameFontHighlight", "text")
		row.name:SetPoint("LEFT", 26, 0)
		local hover = row:CreateTexture(nil, "HIGHLIGHT")
		hover:SetAllPoints()
		Skin.OnApply(function(t) hover:SetColorTexture(Skin.RGBA(t.sel)) end)
		row:SetScript("OnClick", Guard(function(self)
			if not self.itemID then return end
			Watch(self.itemID)
			search:SetText("")
			search:ClearFocus()
			suggest:Hide()
		end))
		suggest.rows[index] = row
	end
	suggest:Hide()
	local function Suggest()
		local found = search:HasFocus() and TR.Find(search:GetText(), SUGGEST) or {}
		for index, row in ipairs(suggest.rows) do
			local item = found[index]
			row.itemID = item and item.id or nil
			row:SetShown(item ~= nil)
			if item then
				row.icon:SetTexture(TR.Icon(item.id))
				row.name:SetText(TD.NameOf(item.id) or item.name)
			end
		end
		suggest:SetHeight(#found * 22 + 4)
		suggest:SetShown(#found > 0)
		return found
	end
	search:HookScript("OnTextChanged", Guard(function(_, userInput) if userInput then Suggest() end end))
	search:HookScript("OnEditFocusLost", function() C_Timer.After(0.15, function() if not search:HasFocus() then suggest:Hide() end end) end)
	search:SetScript("OnEnterPressed", Guard(function(self)
		local found = Suggest()
		if found[1] then
			Watch(found[1].id)
			self:SetText("")
			self:ClearFocus()
			suggest:Hide()
		else
			local _, known = TD.Names()
			Say(("No item of that name among the %d known so far: names keep coming for a moment after the window opens"):format(known))
			PaintBox()
		end
	end))
	win.search = search
	local bags = Skin.Button(list, 64, 22, "Bags", "plain")
	bags:SetPoint("TOPRIGHT", list, "TOPLEFT", side - 12, -(Skin.HEAD_H + 8))
	bags:SetScript("OnClick", Guard(function(self)
		if not PickFrom(self, "Watch from your bags", TR.BagItems()) then Say("Nothing in your bags to watch") PaintBox() end
	end))
	-- the column heads: a click sorts by the column, a second one turns it round
	win.heads = {}
	for _, def in ipairs({ { "Item", "name", 12, "LEFT" }, { "Lowest", "price", side - 4 - COL_PRICE, "RIGHT" },
		{ "Listed", "listed", side - 4 - COL_UNITS, "RIGHT" }, { "Have", "bags", side - 4 - COL_BAGS, "RIGHT" },
		{ "You", "you", side - 4 - COL_STATE, "RIGHT" } }) do
		local head = CreateFrame("Button", nil, list)
		head.sort = def[2]
		head.text = Skin.Text(head, "GameFontNormalSmall", "head")
		head.text:SetText(def[1])
		head:SetSize(math.max(30, head.text:GetStringWidth() + 4), 18)
		if def[4] == "RIGHT" then
			head:SetPoint("TOPRIGHT", list, "TOPLEFT", def[3], -(LIST_ROWS_Y - 20))
			head.text:SetPoint("RIGHT")
		else
			head:SetPoint("TOPLEFT", def[3], -(LIST_ROWS_Y - 20))
			head.text:SetPoint("LEFT")
		end
		head.arrow = head:CreateTexture(nil, "ARTWORK")
		head.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
		head.arrow:SetSize(9, 8)
		if def[4] == "RIGHT" then head.arrow:SetPoint("RIGHT", head.text, "LEFT", -2, 0) else head.arrow:SetPoint("LEFT", head.text, "RIGHT", 2, 0) end
		head:SetScript("OnClick", Guard(function(self)
			A.Store().traderSort = Sort() == self.sort and ("-" .. self.sort) or self.sort
			PaintList()
		end))
		win.heads[#win.heads + 1] = head
	end
	Skin.Rule(list, LIST_ROWS_Y - 2, 8, side - 16)
	win.rows = {}
	for index = 1, math.min(TD.WATCH_MAX, math.floor((watchH - LIST_ROWS_Y - 28) / ROW_STEP)) do win.rows[index] = BuildRow(list, index, side - 8) end
	-- (0.99.489) folders: New folder at the list's foot; a folder's name is written in a box over its head
	local newFolder = Skin.Button(list, 84, 18, "New folder", "plain")
	newFolder:SetPoint("BOTTOMLEFT", 8, 6)
	newFolder:SetScript("OnClick", Guard(function()
		local id = TD.AddFolder("New folder")
		listOffset = 0
		PaintList()
		TR.RenameFolder(id)
	end))
	win.newFolder = newFolder
	local edit = Skin.Input(list, math.max(80, side - 8 - 30 - 110), 20)
	edit.traderField = true
	edit:SetMaxLetters(24)
	edit:SetFrameLevel(list:GetFrameLevel() + 10)
	edit:Hide()
	local function Named(keep)
		local id = renaming
		renaming = nil
		edit:Hide()
		if id and keep then TD.RenameFolder(id, edit:GetText()) end
		PaintList()
	end
	edit:SetScript("OnEnterPressed", Guard(function() Named(true) end))
	edit:SetScript("OnEscapePressed", Guard(function() Named(false) end))
	edit:SetScript("OnEditFocusLost", Guard(function(self)
		local keep = not self.left
		self.left = nil
		if renaming then Named(keep) end
	end))
	-- The folder's name is written where it stands (the folder must be on a row: the list is scrolled to its top first).
	function TR.RenameFolder(id)
		local f = TD.Folder(id)
		if not f then return end
		-- (its head on a row: the list is scrolled to it when it stands outside the rows shown)
		for index, line in ipairs(TR.Lines(TD.Watched(), Sort())) do
			if line.folder and line.folder.id == id then
				if index <= listOffset or index > listOffset + #win.rows then listOffset = math.max(0, index - 1) end
				break
			end
		end
		PaintList()
		for _, row in ipairs(win.rows) do
			if row:IsShown() and row.line and row.line.folder and row.line.folder.id == id then
				renaming = id
				edit:ClearAllPoints()
				edit:SetPoint("LEFT", row, "LEFT", 26, 0) -- (its text starts 6 in: at the name's x)
				edit:SetText(f.name)
				edit:Show()
				edit:SetFocus()
				edit:HighlightText()
				PaintList()
				return
			end
		end
	end
	-- the item being dragged, beside the pointer; the row under the pointer shows where it would land
	local ghost = CreateFrame("Frame", nil, win)
	ghost:SetFrameStrata("TOOLTIP")
	ghost:SetSize(180, 24)
	Skin.Fill(ghost, "panel")
	Skin.Edge(ghost, "edge")
	ghost.icon = ghost:CreateTexture(nil, "ARTWORK")
	ghost.icon:SetSize(18, 18)
	ghost.icon:SetPoint("LEFT", 3, 0)
	ghost.name = Skin.Text(ghost, "GameFontHighlight", "text")
	ghost.name:SetPoint("LEFT", 26, 0)
	ghost.name:SetWidth(148)
	ghost.name:SetJustifyH("LEFT")
	ghost.name:SetWordWrap(false)
	ghost:SetScript("OnUpdate", Guard(function(self)
		local x, y = GetCursorPosition()
		local scale = UIParent:GetEffectiveScale()
		self:ClearAllPoints()
		self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale + 14, y / scale - 6)
		for _, row in ipairs(win.rows) do row.drop:SetShown(row:IsShown() and row:IsMouseOver()) end
	end))
	ghost:Hide()
	win.ghost = ghost
end

-- The wheel over the list: three lines a notch.
function TR.ScrollList(delta)
	listOffset = math.max(0, listOffset - delta * 3)
	PaintList()
end

-- The wheel over the order panel's cheapest listings (0.99.505): three lines a notch, within what there is to show
-- (PaintBox fits the place to the rows it has).
function TR.ScrollLadder(delta)
	local box = win and win.box
	if not box or view then return end -- (another house's page lies over the listings)
	box.ladderOffset = math.max(0, (box.ladderOffset or 0) - delta * 3)
	PaintBox()
end

-- The window (sketch A, docs/mockups/trader-v2/make.js): a title bar, then three columns PAD from the edges and GAP
-- apart - the watch list over the snipes (SIDE wide), the chart over My auctions / Sold / Log, the order panel (SIDE).
local function BuildWindow()
	local W, H = TR.Size(UIParent:GetWidth(), UIParent:GetHeight())
	local side = TR.Side(W)
	local chartW = W - 2 * PAD - 2 * side - 2 * GAP
	local listH = H - TOP - FOOT
	local listX, chartX, boxX = PAD, PAD + side + GAP, PAD + side + GAP + chartW + GAP
	-- the middle column: the chart's panel over the panel of your auctions / sales / log
	local tabsH = math.max(TABS_MIN, math.min(TABS_MAX, math.floor(listH * 0.38)))
	local chartPanelH = listH - tabsH - GAP
	-- the left column: the watch list over the snipes (SNIPE_MIN to SNIPE_MAX rows, what a full watch list leaves)
	local snipeRows = math.max(SNIPE_MIN, math.min(SNIPE_MAX, math.floor((listH - WATCH_FULL - GAP - Skin.HEAD_H - 10 - SNIPE_ALERT) / SNIPE_STEP)))
	local snipeH = Skin.HEAD_H + 10 + SNIPE_ALERT + snipeRows * SNIPE_STEP
	local watchH = listH - snipeH - GAP
	win = CreateFrame("Frame", "SpookieUITraderFrame", UIParent)
	win:SetSize(W, H)
	win:SetFrameStrata("HIGH")
	win:SetClampedToScreen(true)
	win:EnableMouse(true)
	Skin.Fill(win, "win", "BACKGROUND", -8)
	Skin.Edge(win, "frameEdge", "BORDER")
	local bar = CreateFrame("Frame", nil, win)
	bar:SetPoint("TOPLEFT", 1, -1)
	bar:SetPoint("TOPRIGHT", -1, -1)
	bar:SetHeight(TITLE_H)
	Skin.Fill(bar, "title")
	Skin.Rule(bar, TITLE_H - 1, 0, W - 2)
	local title = Skin.Text(bar, "GameFontNormal", "titleText")
	title:SetPoint("CENTER")
	title:SetText("Trader")
	-- (0.99.503, report 20261212-061154: "...") the
	-- realm's three houses at the title bar's left, where his mark stood: the house you stand at is the chosen one
	-- when the window opens; a press on another shows its web prices (TR.SetView)
	win.houses = {}
	local hx = 10
	for _, def in ipairs(HOUSES) do
		local b = Skin.Button(bar, def.width, 20, def.label, "seg")
		b:SetPoint("LEFT", hx, 0)
		b:SetMotionScriptsWhileDisabled(true)
		b:SetScript("OnClick", Guard(function() TR.SetView(def.key) end))
		b:SetScript("OnEnter", Guard(function(self) TR.HouseTip(self, def) end))
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		win.houses[def.key] = b
		hx = hx + def.width + 2
	end
	local close = CreateFrame("Button", "SpookieUITraderFrameCloseButton", win, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	close:SetScript("OnClick", function() win:Hide() end)
	-- dragged by itself (any part that is not a button, the chart or a list), its place kept
	win:SetMovable(true)
	win:RegisterForDrag("LeftButton")
	win:SetScript("OnDragStart", function(self) self:StartMoving() end)
	win:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		local point, _, relative, x, y = self:GetPoint(1)
		A.Store().traderPoint = { point, relative, x, y }
	end))
	win:Hide()
	-- the chart's panel: the candle's numbers and the time frames at its head, the chart under them (0.99.501: the
	-- item's icon, name and facts stand in the order panel, as the sketch has them)
	local chartPanel = Skin.Panel(win, chartW, chartPanelH)
	chartPanel:SetPoint("TOPLEFT", chartX, -TOP)
	win.frames = {}
	for index, def in ipairs(TD.FRAMES) do
		local b = Skin.Button(chartPanel, 40, 22, def.key, "seg")
		b:SetPoint("TOPRIGHT", chartPanel, "TOPLEFT", chartW - 12 - (#TD.FRAMES - index) * 42, -13)
		b:SetScript("OnClick", Guard(function() TR.SetFrame(index) end))
		win.frames[index] = b
	end
	-- the candle under the pointer, in words: at the panel's head, cut short before the time frame buttons - where the
	-- head has the room for it (OHLC_ROOM; a narrower chart keeps it in its own top left corner, as before 0.99.501)
	local headRoom = chartW - 24 - #TD.FRAMES * 42 - 10 >= OHLC_ROOM
	if headRoom then
		win.ohlc = SText(chartPanel, "GameFontHighlightSmall", "text", 12, 19)
		win.ohlc:SetPoint("RIGHT", win.frames[1], "LEFT", -10, 0)
		win.ohlc:SetJustifyH("LEFT")
		win.ohlc:SetWordWrap(false)
	end
	win.chart = Chart.New(chartPanel, chartW - 2, chartPanelH - CHART_HEAD - 1)
	win.chart:SetPoint("TOPLEFT", 1, -CHART_HEAD)
	-- the legend in the chart's top right corner (and, in a narrow chart, the candle's numbers in its top left)
	local over = CreateFrame("Frame", nil, win.chart)
	over:SetAllPoints()
	over:SetFrameLevel(win.chart:GetFrameLevel() + 20)
	-- (in the chart's own corner it stands under the legend's line: a narrow chart has no room for both on one)
	-- (0.99.503: and there it wraps inside the chart - a candle with units sold made the line longer than a narrow
	-- chart is wide, and it ran on over the order panel; seen in the simulator's smallest window)
	if not headRoom then
		win.ohlc = SText(over, "GameFontHighlightSmall", "text", 8, 20)
		win.ohlc:SetWidth(chartW - 2 - 16)
		win.ohlc:SetJustifyH("LEFT")
		win.ohlc:SetWordWrap(true)
		win.ohlc:SetMaxLines(2)
	end
	-- (0.99.625) the card of your own purchases and sales stands under those lines: the legend's alone, or the
	-- candle's two lines of numbers too
	win.chart.cardTop = headRoom and 24 or 50
	local legend = {}
	local function Key(kind, label)
		local mark = over:CreateTexture(nil, "OVERLAY")
		mark:SetSize(6, 6)
		mark:SetRotation(math.rad(45))
		local text = Skin.Text(over, "GameFontHighlightSmall", "label")
		text:SetText(label)
		legend[#legend + 1] = { mark, text, kind }
	end
	Key("buy", "You bought")
	Key("sell", "You sold")
	Key("avg", "Average (20)")
	local lx = win.chart:GetWidth() - 70 - 8
	for i = #legend, 1, -1 do
		local mark, text, kind = legend[i][1], legend[i][2], legend[i][3]
		text:SetPoint("TOPRIGHT", over, "TOPLEFT", lx, -6)
		mark:SetPoint("RIGHT", text, "LEFT", -5, 0)
		if kind == "buy" then mark:SetColorTexture(0.35, 0.7, 1, 1)
		elseif kind == "sell" then mark:SetColorTexture(1, 0.82, 0, 1)
		else mark:SetRotation(0) mark:SetSize(14, 2) mark:SetColorTexture(1, 0.82, 0.25, 0.85) end
		lx = lx - text:GetStringWidth() - 30
	end
	win.chart.onHover = Guard(function(candle)
		hovered = candle
		PaintHeader()
	end)
	-- an item dropped anywhere on the window is watched (the panels take no mouse: the window does)
	win:SetScript("OnMouseUp", Guard(function() Drop() end))
	win:SetScript("OnMouseDown", Guard(function()
		TR.Unfocus()
		if win.log and win.log:IsMouseOver() then -- (beside the lines: none is marked)
			TL.Clear()
			TR.PaintMarks()
		end
	end))
	win:SetScript("OnReceiveDrag", Guard(Drop))
	win.chart:HookScript("OnMouseUp", Guard(function() Drop() end))
	win.chart:SetScript("OnReceiveDrag", Guard(Drop))
	-- under the chart: My auctions / Bought / Sold / Log, the button that says whose they are, and the sale sound's
	-- tick at the right. A chart panel under TABS.room wide has shorter words, and under TABS.tight the tick alone.
	local tabs = Skin.Panel(win, chartW, tabsH)
	tabs:SetPoint("TOPLEFT", chartX, -(TOP + chartPanelH + GAP))
	win.tabButtons = {}
	local roomy = chartW >= TABS.room
	-- (0.99.508) under TABS.tight the tabs stand 2 apart and the scope's button is 36 wide: the row ends at 238 and
	-- the two ticks (20 each, 2 apart, from the panel's right edge less 6) begin at 244 in the narrowest panel, 292 wide.
	-- From TABS.tight: the row ends at 256, the ticks with "Sale" and "Undercut" take 138. From TABS.room: 384. From
	-- TABS.words the whole words take 241.
	local wordy = chartW >= TABS.tight
	local tx = 10
	for index, def in ipairs({ { "mine", "My auctions", 96, "Mine", 46 }, { "bought", "Bought", 62, "Bought", 54 }, { "sold", "Sold", 56, "Sold", 42 },
		{ "log", "Log", 52, "Log", 38 } }) do
		local b = Skin.Button(tabs, roomy and def[3] or def[5], 24, roomy and def[2] or def[4], "seg", "GameFontHighlight")
		b:SetPoint("TOPLEFT", tx, -8)
		tx = tx + b:GetWidth() + (wordy and 4 or 2)
		b.view = def[1]
		b:SetScript("OnClick", Guard(function(self) TR.SetTab(self.view) end))
		win.tabButtons[index] = b
		win[def[1] .. "Button"] = b -- (win.logButton, win.soldButton, win.mineButton: the window simulator's targets)
	end
	win.scope = Skin.Button(tabs, roomy and 84 or wordy and 42 or 36, 24, "This item", "plain")
	win.scope.narrow = not roomy
	win.scope:SetPoint("TOPLEFT", tx + (wordy and 8 or 4), -8)
	win.scope:SetScript("OnClick", Guard(function() TR.ToggleScope() end))
	win.scope:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("These lists show the item you picked", 1, 1, 1)
		GameTooltip:AddLine("Click: every item, and back", 1, 0.82, 0)
		GameTooltip:Show()
	end)
	win.scope:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	-- (0.99.508) two ticks, from the right: the word when somebody goes under you, then the sale's. A panel under
	-- TABS.tight has the two ticks alone (their tooltips say which is which).
	local whole, tick = chartW >= TABS.words, wordy and 22 or 20
	local cutText = SText(tabs, "GameFontHighlightSmall", "label", chartW - (wordy and 12 or 6), 14, "RIGHT")
	cutText:SetText(whole and "Sound when undercut" or wordy and "Undercut" or "")
	local cut = CreateFrame("CheckButton", nil, tabs, "UICheckButtonTemplate")
	cut:SetSize(tick, tick)
	cut:SetPoint("RIGHT", cutText, "LEFT", wordy and -2 or 0, 0)
	cut:SetScript("OnClick", Guard(function(self) TR.SetCutSound(self:GetChecked() and true or false) end))
	cut:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("A sound when somebody goes under the item shown, or lists at your price", 1, 1, 1)
		GameTooltip:AddLine("On for every item until you turn it off for one", 1, 0.82, 0)
		GameTooltip:Show()
	end)
	cut:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	win.cutSound, win.cutSoundText = cut, cutText
	local soundText = Skin.Text(tabs, "GameFontHighlightSmall", "label")
	soundText:SetPoint("RIGHT", cut, "LEFT", wordy and -12 or -2, 0)
	soundText:SetJustifyH("RIGHT")
	soundText:SetText(whole and "Sound on sale" or wordy and "Sale" or "")
	local sound = CreateFrame("CheckButton", nil, tabs, "UICheckButtonTemplate")
	sound:SetSize(tick, tick)
	sound:SetPoint("RIGHT", soundText, "LEFT", wordy and -2 or 0, 0)
	sound:SetScript("OnClick", Guard(function(self) TR.SetSaleSound(self:GetChecked() and true or false) end))
	sound:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("A sound when the item shown sells", 1, 1, 1)
		GameTooltip:AddLine("On for every item until you turn it off for one", 1, 0.82, 0)
		GameTooltip:Show()
	end)
	sound:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	win.saleSound, win.saleSoundText = sound, soundText
	Skin.Rule(tabs, 39, 1, chartW - 2)
	win.log = BuildLog(tabs, chartW - 2, tabsH - 41)
	win.log:SetPoint("TOPLEFT", 1, -40)
	BuildWatchList(side, watchH, listX)
	win.snipes = BuildSnipes(win, side, snipeH, BuySnipe, SetSnipePct, Select)
	win.snipes:SetPoint("TOPLEFT", listX, -(TOP + watchH + GAP))
	win.listHint = Skin.Text(win.list, "GameFontDisableLarge", "muted")
	win.listHint:SetPoint("CENTER", 0, -20)
	win.listHint:SetWidth(side - 60)
	win.listHint:SetText("Search above, pick from your Bags,\nor drop an item on this window")
	win.listFull = Skin.Text(win.list, "GameFontDisableSmall", "muted")
	win.listFull:SetPoint("BOTTOMRIGHT", -12, 9)
	-- the order panel, the right column
	win.box = BuildPanel(win, side, listH)
	win.icon, win.iconCard, win.name = win.box.icon, win.box.iconCard, win.box.itemName
	win.box:SetPoint("TOPLEFT", boxX, -TOP)
	win.credit = win.box.credit
	win:SetScript("OnShow", function()
		TD.PageUp(true)
		for _, name in ipairs(EVENTS) do if C_EventUtils.IsEventValid(name) then events:RegisterEvent(name) end end
	end)
	win:SetScript("OnHide", Guard(function()
		TD.PageUp(false)
		TD.StopNames()
		events:UnregisterAllEvents()
		confirm, cancelAsk, cancelWait, lowAsk = nil, nil, nil, nil
		if win.box then win.box.posted, win.box.postedItem = nil, nil end
		HandOff()
		if out then OutDone("the window closed") end
		-- back to the Auction House's own page (the tab's page is only the way in)
		if ns.AuctionTabs.current == "trader" then ns.AuctionTabs.Leave() end
	end))
	local waited = 0
	win:SetScript("OnUpdate", Guard(function(_, elapsed)
		waited = waited + elapsed
		if waited < 1 then return end
		waited = 0
		if note and GetTime() >= (noteUntil or 0) then note = nil PaintBox() end
		TR.PaintAge()
	end))
	Skin.Apply(TR.Theme())
	-- it belongs to the Auction House: closed with it
	AuctionHouseFrame:HookScript("OnHide", Guard(function() win:Hide() end))
end

-- The chart's time frame (0.99.500: kept in the store - traderFrame, its key - for the next visit and every
-- character; it was 1 h again after every /reload).
function TR.SetFrame(index)
	if not TD.FRAMES[index] then return end
	frameIndex, hovered = index, nil
	A.Store().traderFrame = TD.FRAMES[index].key
	PaintChart()
end
local function Open()
	if not win then
		local kept = A.Store().traderFrame
		for index, def in ipairs(TD.FRAMES) do
			if def.key == kept then frameIndex = index end
		end
		BuildWindow()
	end
	if not win:IsShown() then
		-- where it was dragged to last; the screen's middle before that
		local at = A.Store().traderPoint
		local point, relative = type(at) == "table" and Plain(at[1], "string"), type(at) == "table" and Plain(at[2], "string")
		win:ClearAllPoints()
		if point and relative then
			win:SetPoint(point, UIParent, relative, Plain(at[3], "number") or 0, Plain(at[4], "number") or 0)
		else
			win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		end
		win:Show()
		view = nil -- (opened anew: the house you stand at)
	end
	TR.BagsChanged()
	TD.PageUp(true)
	TD.Web() -- the downloaded prices, when their folder is there
	TD.StartNames() -- the search's names
	-- (through Select: the watch is told which item shows, it is searched at once, and nothing written or moved
	-- for the item shown before stays - review 0.99.493)
	local show = selected and TD.IsWatched(selected) and selected or TD.Watched()[1]
	selected = nil
	Select(show)
	PaintAll()
end
TR.Open = Open -- the tab, and the window simulator (docs/tools/uisim, through SpookieUI_PlannerTest)

-- The tab's own page on the Auction House: the way in, and back in after the window was closed.
local function BuildTab(frame)
	local line = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	line:SetPoint("CENTER", 0, 30)
	line:SetText("The Trader has a window of its own")
	local open = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	open:SetSize(160, 26)
	open:SetPoint("CENTER", 0, -10)
	open:SetText("Open Trader")
	open:SetScript("OnClick", Guard(Open))
end

local cutAt = -math.huge -- GetTime() of the last undercut sound
TD.Listen(function(what, itemID)
	if what == "alert" then
		-- on the Master channel: heard with the sound effects off, and from the other screen
		if TD.Sound() then PlaySound(SOUNDKIT.RAID_WARNING or 8959, "Master") end
		for _, snipe in ipairs(TD.Snipes()) do
			if snipe.itemID == itemID then
				ns.Print(("Trader snipe: %s at %s%s."):format(ItemName(itemID), Money(snipe.unit),
					snipe.against and (", " .. (snipe.pct or 0) .. "% under the " .. (snipe.ref == "normal" and "normal price" or "next") .. " (" .. Money(snipe.against) .. ")") or ""))
				break
			end
		end
	end
	-- 0.99.508 (report 20261213-070438, "..."):
	-- a sound of its own (the snipe's is the raid warning, the sale's the coins), heard from the other screen like
	-- theirs, and a line that names the item. Several items in one round: one sound.
	if what == "undercut" and not TD.CutQuiet(itemID) then
		local s = TD.State(itemID)
		if GetTime() - cutAt >= 2 then
			cutAt = GetTime()
			PlaySound(SOUNDKIT.ALARM_CLOCK_WARNING_2 or 12867, "Master")
		end
		if s and s.other and s.myLowest then
			ns.Print(s.status == "tied" and ("Trader: %s, somebody lists at your price (%s)."):format(ItemName(itemID), Money(s.other))
				or ("Trader: %s undercut at %s (yours %s)."):format(ItemName(itemID), Money(s.other), Money(s.myLowest)))
		end
	end
	if not (win and win:IsShown()) then return end
	if what == "owned" then
		-- (0.99.488) the game's list of your auctions was read: My auctions, yours on the panel, a Cancel that waited
		if cancelWait then
			cancelWait = nil
			Say("Your auctions are read: press Cancel again", 8)
		end
		PaintList()
		PaintBox()
		PaintTabs()
		return
	end
	if what == "bulk" then TR.PaintAge() return end -- the one search for all answered: the list's age
	if what == "ask" then -- a search went out: only its row's spinner (it was a repaint of the whole list, twice a search)
		for _, row in ipairs(win.rows) do
			if row.itemID == itemID and row:IsShown() then row.spin:Show() end
		end
		return
	end
	if what == "folders" then PaintList() return end -- a folder made, named, opened, closed or filled
	if what == "mail" then -- a purchase, or the mailbox was read: the Bags column and the head's count
		PaintList()
		PaintBox()
		return
	end
	if what == "fresh" then -- a list search was heard: the Buy buttons wait for the items' own searches
		PaintSnipes()
		PaintBox()
		return
	end
	PaintList()
	if what == "ask" then return end -- a search went out: only the row's spinner changes
	PaintSnipes()
	if itemID == selected or what == "list" then
		PaintChart()
		PaintBox()
	end
	if what == "state" and tabView == "mine" then PaintTabs() end
end)
-- a sale heard or a post made: the Sold view, and the item's panel (the offer to post as many again)
ns.TraderSales.Listen(function(what, itemID)
	if not (win and win:IsShown()) then return end
	-- (a sale: the item is searched again and the game's list of your auctions read, when no press is under way)
	if what == "sold" then TD.Confirm(itemID) end
	PaintTabs()
	if itemID == selected then PaintBox() end
end)

TR.dropWatch = Watch -- (Drop stands above Watch in the file)

local function Setup()
	ns.AuctionTabs.Hook()
	ns.AuctionTabs.Add("trader", "Trader", "Trader", BuildTab, TR.Open)
end

-- The tab's switch (auction.traderTab, off by default): built the first time it is on with the Auction House's window
-- loaded, then shown or hidden by it.
A.tabApply[#A.tabApply + 1] = function()
	local on = TD.On()
	if on and AuctionHouseFrame then Setup() end
	ns.AuctionTabs.SetShown("trader", on)
	if win and not on then win:Hide() end
	-- (0.99.487) a theme picked in the options shows at once on an open window
	if win then Skin.Apply(TR.Theme()) end
end
