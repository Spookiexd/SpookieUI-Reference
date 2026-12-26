-- Blizzard's Buy page: a history button beside the search box and suggestions while typing (docs/mockups/ah-overhaul.html
-- "Buy page", ah-overhaul-buy.png and -motion-dropdown-60ms.png, approved 2026-11-14). Blizzard's language (docs/DESIGN.md
-- section 1). AH units from its TOPLEFT:
--   * The history button: SquareIconButtonTemplate (32 x 32, the favourites star's), the AH's own clock
--     (auctionhouse-icon-clock, the time column's icon), 6 right of the search box (x 458-490, y 33-65, 65 left of
--     Filter). A click opens the history list; again, or Escape, closes it.
--   * One dropdown in AutoCompleteBox's look (TooltipBackdropTemplate) under the box, x 206-490 from y 61, rows 18 high,
--     GameFontNormal, at most MAX_SHOWN; a grey footer (GameFontDisableSmall).
--     History: the most used searches (then the most recent), each with its first result's price the last time; the row
--     under the pointer shows an x (common-search-clearbutton) that forgets it.
--     Typing: the player's matching past searches first (the clock), then the items in the bags, then item names from
--     SpookieUI's price data (the Prices tab's name index: the item's icon, quality colour, latest price). Real matches
--     only (the start of the name, of one of its words, or inside it); a typo only when nothing matches for real and
--     from 5 letters on ("mageweve" finds Mageweave Cloth; "m73" finds M73 Frag Grenade and nothing else). H.Closeness.
--   * A click, or the arrow keys, only put the text into Blizzard's search box (SetText; a click also SetFocus). The
--     player's Enter searches: Blizzard's own OnEnterPressed -> StartSearch runs untainted. Never from our code:
--     SearchBar:StartSearch, AuctionHouseFrame:SendBrowseQuery or SearchButton:Click - Blizzard's search writes its
--     own fields and calls SetDisplayMode (Blizzard_AuctionHouseFrame.lua ~794-826), the displayMode taint Tabs.lua
--     describes (docs/harness/ahlook.lua scans the module for them).
--   * Recording: HookScript on the box's Enter and the Search button's click (post-hooks, never replacements); the price
--     is the first result's minPrice from the next AUCTION_HOUSE_BROWSE_RESULTS_UPDATED (listened to for PRICE_WAIT s
--     after a search, and only when that result's name holds the search). Kept per character in SpookieUIAuctionDB
--     (searches[name-realm]), at most MAX_KEPT entries (over it the least recent goes, never the one just searched).
--     The browse event is let go after PRICE_WAIT s or when the AH closes. The list closes when the search bar hides
--     (Blizzard's tabs) and when one of our tabs is picked.
--   * Motion: the dropdown opens from the box (alpha 0 to 1, y -4 to 0, 160 ms ease-out), closes in 120 ms (ease-in);
--     typing updates it in place, new rows fade in 120 ms; the highlight slides between rows in 120 ms. Reduce motion
--     and combat: none.
-- Built the first time an Auction House feature is on (ns.Auction.AnyOn, the Scan button's rule) with Blizzard's search
-- bar there; the hooks check the switch, so off they do nothing, and the button hides.
local _, ns = ...

local H = {}
ns.AuctionSearchHistory = H

local Guard = ns.Guard("auction")
local Motion = ns.Motion

local MAX_SHOWN, MAX_KEPT = 8, 30
local ROW_H, WIDTH, PAD = 18, 284, 5
local TYPO = 2 -- letters a typed text may be off by
local PRICE_WAIT = 10
local TYPE_DELAY = 0.12
local OWN_ICON = "auctionhouse-icon-clock"

local function On() return ns.Auction and ns.Auction.AnyOn and ns.Auction.AnyOn() or false end

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

-- Kept per character under ns.CharacterKey ("Name Surname-Realm"); before 2026-11-20 under the first name alone (audit
-- 2026-11-20 H3). Registered so ns.MigrateCharacterKeys moves the old key once at login and Profiles.ForgetOthers clears
-- other characters' searches. Read only: never makes the table.
ns.RegisterCharacterStore("searches", function()
	local db = SpookieUIAuctionDB
	return type(db) == "table" and db.searches or nil
end)

local function Trim(text) return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- This character's searches: { text, n (times searched), at (server time), price (copper, the last run's) }.
local function Searches()
	local store = ns.Auction.Store()
	store.searches = type(store.searches) == "table" and store.searches or {}
	local who = ns.CharacterKey()
	if type(store.searches[who]) ~= "table" then store.searches[who] = {} end
	return store.searches[who]
end

local function ByUse(a, b)
	if (a.n or 0) ~= (b.n or 0) then return (a.n or 0) > (b.n or 0) end
	return (a.at or 0) > (b.at or 0)
end

local pending -- the search waiting for its price: { entry, until_ }
local events -- made at the first search (off = free: nothing at load)
local OnBrowse -- below

function H.Record(text)
	text = Trim(text)
	if text == "" then return nil end
	local list = Searches()
	local low, entry = text:lower(), nil
	for _, e in ipairs(list) do if e.text:lower() == low then entry = e break end end
	if entry then
		entry.n, entry.at, entry.text = (entry.n or 0) + 1, GetServerTime(), text
	else
		entry = { text = text, n = 1, at = GetServerTime() }
		list[#list + 1] = entry
	end
	-- Over the limit: the least recently searched of the others goes, never the one just recorded (review 0.99.111:
	-- evicting the least used threw every new search out once the list was full of older ones).
	while #list > MAX_KEPT do
		local oldest
		for i, e in ipairs(list) do
			if e ~= entry and (not oldest or (e.at or 0) < (list[oldest].at or 0)) then oldest = i end
		end
		if not oldest then break end
		table.remove(list, oldest)
	end
	local wait = { entry = entry, until_ = GetTime() + PRICE_WAIT }
	pending = wait
	C_Timer.After(PRICE_WAIT, function() if pending == wait then H.StopWaiting() end end)
	if not events then
		events = CreateFrame("Frame")
		events:SetScript("OnEvent", OnBrowse)
	end
	if C_EventUtils.IsEventValid("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") then events:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end
	return entry
end

-- The first result of the player's search names its price (Blizzard's list shows the cheapest of each item).
OnBrowse = Guard(function()
	local wait = pending
	if not wait or GetTime() > wait.until_ then
		pending = nil
		events:UnregisterAllEvents()
		return
	end
	local results = C_AuctionHouse.GetBrowseResults and C_AuctionHouse.GetBrowseResults() or {}
	local first = results[1]
	if not (type(first) == "table" and first.itemKey) then return end
	local info = C_AuctionHouse.GetItemKeyInfo(first.itemKey)
	local name = info and type(info.itemName) == "string" and info.itemName:lower()
	-- A browse of ours (Live.lua) answering meanwhile is not the player's: its first result's name does not hold the search.
	if name and not name:find(wait.entry.text:lower(), 1, true) then return end
	local price = ns.Plain(first.minPrice, "number")
	if price and price > 0 then wait.entry.price = price end
	pending = nil
	events:UnregisterAllEvents()
end)

-- No price is waited for any more (the time ran out, the AH closed): the browse event is let go.
-- A search waits for its price (the browse event is registered): docs/harness/ahlook.lua.
function H.Waiting() return pending ~= nil and events ~= nil and events:IsEventRegistered("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end

function H.StopWaiting()
	pending = nil
	if events then events:UnregisterAllEvents() end
end

function H.History()
	local list = {}
	for i, e in ipairs(Searches()) do list[i] = e end
	table.sort(list, ByUse)
	local rows = {}
	for i = 1, math.min(MAX_SHOWN, #list) do
		rows[i] = { kind = "own", text = list[i].text, price = list[i].price }
	end
	return rows
end

function H.Remove(text)
	local list = Searches()
	local low = Trim(text):lower()
	for i = #list, 1, -1 do if list[i].text:lower() == low then table.remove(list, i) end end
end

-- Letters to change, add or drop to turn a into b (Levenshtein), stopping early past `limit`.
local function Distance(a, b, limit)
	local m, n = #a, #b
	if math.abs(m - n) > limit then return limit + 1 end
	local previous = {}
	for j = 0, n do previous[j] = j end
	for i = 1, m do
		local current, best = { [0] = i }, i
		local ca = a:byte(i)
		for j = 1, n do
			local cost = ca == b:byte(j) and 0 or 1
			local v = math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
			current[j] = v
			if v < best then best = v end
		end
		if best > limit then return limit + 1 end
		previous = current
	end
	return previous[n]
end

-- How close a typed text is to a name (0.99.114, the user 2026-11-15: "m73" listed amber hoops, archer's belts and
-- ballast mauls - "why are lots of random equippable items shown? I type exactly what an item in my bag is called"):
--   0     the name starts with it
--   0.25  one of the name's words starts with it ("frag" in "M73 Frag Grenade")
--   0.5   the name holds it elsewhere (3 letters typed at least: one or two letters are inside nearly every name)
--   1 + n a typo: n edits to the start of the name or of one of its words (prefixes one shorter to one longer than the
--         text), the same first letter - only from TYPO_MIN letters typed, at most 1 edit up to 7 letters and TYPO from
--         8. Before, 3 letters and 2 edits: "m73" was two edits from every word that starts with "mo", "ma" or "mi".
-- nil: no match.
local TYPO_MIN, TYPO_LONG = 5, 8
local ITEMS_RANKED = 64 -- price-data matches ranked by how often they were listed (H.Suggest)
local function TypoLimit(typed)
	if #typed < TYPO_MIN then return nil end
	return #typed >= TYPO_LONG and TYPO or 1
end
local function WordStart(name, at)
	if at == 1 then return true end
	local before = name:sub(at - 1, at - 1)
	return not before:find("[%w]")
end
function H.Closeness(typed, name)
	typed, name = Trim(typed):lower(), tostring(name or ""):lower()
	if typed == "" then return nil end
	local at = name:find(typed, 1, true)
	if at == 1 then return 0 end
	local inside
	while at do
		if WordStart(name, at) then return 0.25 end
		inside = inside or at
		at = name:find(typed, at + 1, true)
	end
	if inside and #typed >= 3 then return 0.5 end
	local limit = TypoLimit(typed)
	if not limit then return nil end
	local first, best = typed:byte(1), limit + 1
	local start = 1
	while start do
		if name:byte(start) == first and WordStart(name, start) then
			for length = #typed - 1, #typed + 1 do
				best = math.min(best, Distance(typed, name:sub(start, start + length - 1), limit))
			end
		end
		local nextWord = name:find("[^%w][%w]", start)
		start = nextWord and nextWord + 1 or nil
	end
	return best <= limit and 1 + best or nil
end

-- Item names from the Prices tab's name index (key -> lower-case name), one per name: { name, key, itemID }.
local itemNames, fromIndex, builtAt
local NAMES_FRESH = 5 -- seconds: names the index loads meanwhile join at the next rebuild
local function ItemNames()
	local P = ns.AuctionPricesTab
	local index = P and P.Names and P.Names() or nil
	if not index then return {} end
	if index == fromIndex and itemNames and GetTime() - builtAt < NAMES_FRESH then return itemNames end
	fromIndex, itemNames, builtAt = index, {}, GetTime()
	local seen = {}
	for key, name in pairs(index) do
		local kept = seen[name]
		-- One row per name: the plain item's key before a version's.
		if not kept or (not key:find("[+:]") and kept.key:find("[+:]")) then
			local entry = { name = name, key = key, itemID = tonumber(key:match("^(%d+)")) }
			if not kept then itemNames[#itemNames + 1] = entry else for k, v in pairs(entry) do kept[k] = v end end
			seen[name] = kept or entry
		end
	end
	return itemNames
end
function H.ForgetNames() itemNames, fromIndex = nil, nil end

-- The items in the bags (0.99.114: the grenade the user typed was in the bags, and never on the AH, so the price data
-- had no name for it): { name (lower case), proper, itemID, count }, one per item. The bank is not known between
-- visits (UI/Bags.lua reads bags 0-5), so it is not a source.
local function BagNames()
	local list = {}
	if not (ns.Bags and ns.Bags.Counts) then return list end
	for itemID, count in pairs(ns.Bags.Counts()) do
		local proper = ns.Plain(C_Item.GetItemInfo(itemID), "string")
		if proper and proper ~= "" then list[#list + 1] = { name = proper:lower(), proper = proper, itemID = itemID, count = count } end
	end
	return list
end

-- The suggestions for a typed text, at most MAX_SHOWN, never padded with weak matches (fewer rows rather than random
-- ones). Sources in this order: the player's own past searches, the items in the bags, then item names from the price
-- data; each name once. Within a source: the closest match first (start, word start, inside), then the most used
-- search / the most held item / the item most listed in the last scan, then the name. A typo counts only when no
-- source has a real match. Row: { kind = "own" | "item", text, price, itemID, key }.
function H.Suggest(typed)
	typed = Trim(typed)
	if typed == "" then return {} end
	local groups, any = { own = {}, bags = {}, items = {} }, false
	local taken = {}
	for _, e in ipairs(Searches()) do
		local low = tostring(e.text or ""):lower()
		local c = not taken[low] and H.Closeness(typed, e.text)
		if c then
			taken[low] = true
			groups.own[#groups.own + 1] = { kind = "own", text = e.text, price = e.price, c = c, n = e.n or 0, at = e.at or 0 }
			any = any or c < 1
		end
	end
	for _, item in ipairs(BagNames()) do
		local c = not taken[item.name] and H.Closeness(typed, item.name)
		if c then
			taken[item.name] = true
			groups.bags[#groups.bags + 1] = { kind = "item", name = item.name, text = item.proper, itemID = item.itemID,
				key = tostring(item.itemID), c = c, n = item.count }
			any = any or c < 1
		end
	end
	for _, item in ipairs(ItemNames()) do
		local c = not taken[item.name] and H.Closeness(typed, item.name)
		if c then
			taken[item.name] = true
			groups.items[#groups.items + 1] = { kind = "item", name = item.name, key = item.key, itemID = item.itemID, c = c }
			any = any or c < 1
		end
	end
	local rows = {}
	local function Add(list, order)
		local kept = {}
		for _, r in ipairs(list) do if not any or r.c < 1 then kept[#kept + 1] = r end end
		table.sort(kept, order)
		for _, r in ipairs(kept) do
			if #rows >= MAX_SHOWN then return end
			if r.kind == "own" then
				rows[#rows + 1] = { kind = "own", text = r.text, price = r.price }
			else
				local latest = ns.Auction.Latest and ns.Auction.Latest(r.key)
				local proper = r.text or C_Item.GetItemInfo(ns.AuctionPrices.ItemString and ns.AuctionPrices.ItemString(r.key) or r.itemID)
				rows[#rows + 1] = { kind = "item", text = proper or r.name, price = latest and latest.price, itemID = r.itemID, key = r.key }
			end
		end
	end
	Add(groups.own, function(a, b)
		if a.c ~= b.c then return a.c < b.c end
		if a.n ~= b.n then return a.n > b.n end
		return a.at > b.at
	end)
	Add(groups.bags, function(a, b)
		if a.c ~= b.c then return a.c < b.c end
		if a.n ~= b.n then return a.n > b.n end
		return a.name < b.name
	end)
	-- The price data's items: how many the last scan saw listed (its latest units), read only for the closest
	-- ITEMS_RANKED (one or two letters typed match thousands: each unpack per keystroke would hitch, review 0.99.114).
	table.sort(groups.items, function(a, b)
		if a.c ~= b.c then return a.c < b.c end
		return a.name < b.name
	end)
	for i = #groups.items, ITEMS_RANKED + 1, -1 do groups.items[i] = nil end
	for _, r in ipairs(groups.items) do
		local latest = ns.Auction.Latest and ns.Auction.Latest(r.key)
		r.n = latest and tonumber(latest.units) or 0
	end
	Add(groups.items, function(a, b)
		if a.c ~= b.c then return a.c < b.c end
		if a.n ~= b.n then return a.n > b.n end
		return a.name < b.name
	end)
	return rows
end

--------------------------------------------------------------------------------
-- The button and the dropdown
--------------------------------------------------------------------------------

local button, drop, highlight, footer
local rowFrames = {}
local shown = { mode = nil, rows = {}, pick = nil }
H.shown = shown -- read only (docs/harness/ahlook.lua)
local built, hooked
local closing -- the dropdown is fading out (template frames answer unknown fields in the harness: kept here)
local Close, Open -- below

local function Box()
	local bar = AuctionHouseFrame and AuctionHouseFrame.SearchBar
	local box = type(bar) == "table" and bar.SearchBox
	return type(box) == "table" and box or nil, bar
end

local function Animate(owner, slot, duration, step, done, ease)
	if InCombatLockdown() then
		Motion.Stop(owner, slot)
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, 0, step, done, ease)
end
local function EaseIn(t) return t * t * t end

local function PlaceDrop(dy)
	local box = Box()
	drop:ClearAllPoints()
	drop:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -PAD, -1 + dy)
end

local function PlaceHighlight(index, dy)
	highlight:ClearAllPoints()
	highlight:SetPoint("TOPLEFT", drop, "TOPLEFT", 4, -PAD - (index - 1) * ROW_H + (dy or 0))
	highlight:SetSize(WIDTH - 10, ROW_H)
end

local function Footer()
	if shown.mode == "history" then return "Most used first \194\183 a click puts it in the box" end
	return "Arrow keys pick \194\183 Enter searches the box"
end

local function DrawRow(row, data, index, fresh)
	row.data = data
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", drop, "TOPLEFT", 4, -PAD - (index - 1) * ROW_H)
	row:SetSize(WIDTH - 10, ROW_H)
	if data.kind == "own" then
		row.icon:SetTexCoord(0, 1, 0, 1)
		row.icon:SetAtlas(OWN_ICON)
		row.icon:SetAlpha(0.75)
	else
		row.icon:SetTexture(C_Item.GetItemIconByID(data.itemID))
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		row.icon:SetAlpha(1)
	end
	row.text:SetText(data.text)
	local r, g, b = NORMAL_FONT_COLOR:GetRGB()
	if data.kind == "item" and data.itemID then
		local _, _, quality = C_Item.GetItemInfo(data.itemID)
		if quality and quality ~= 1 then r, g, b = C_Item.GetItemQualityColor(quality) end
	end
	row.color = { r, g, b }
	row.text:SetTextColor(r, g, b)
	-- Two coin units at most (P.CompactCopper): a long price ran into the name (sweep 2026-11-15).
	row.price:SetText(data.price and ns.Money(ns.AuctionPrices.CompactCopper(data.price)) or "")
	row.remove:Hide()
	row.price:ClearAllPoints()
	row.price:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	row:Show()
	if fresh then
		row:SetAlpha(0)
		Animate(row, "fade", 0.12, function(p) row:SetAlpha(p) end)
	else
		Motion.Stop(row, "fade")
		row:SetAlpha(1)
	end
end

-- Draws shown.rows; rows that were on show before stay without a fade (typing updates in place).
local function Draw(before)
	local was = {}
	for _, text in ipairs(before or {}) do was[text] = true end
	for i, data in ipairs(shown.rows) do DrawRow(rowFrames[i], data, i, before ~= nil and not was[data.text]) end
	for i = #shown.rows + 1, #rowFrames do rowFrames[i]:Hide() rowFrames[i].data = nil end
	footer:SetText(Footer())
	drop:SetHeight(PAD + #shown.rows * ROW_H + 16 + 4)
	if shown.pick and shown.rows[shown.pick] then
		highlight:Show()
		PlaceHighlight(shown.pick)
	else
		highlight:Hide()
	end
end

-- Opens (or redraws) the dropdown with rows in a mode ("history" / "typing").
function Open(mode, rows)
	local before
	if drop:IsShown() and shown.mode == mode then
		before = {}
		for i, data in ipairs(shown.rows) do before[i] = data.text end
	end
	shown.mode, shown.rows, shown.pick = mode, rows, nil
	if #rows == 0 then Close() return end
	Draw(before)
	if not drop:IsShown() or closing then
		closing = nil
		drop:Show()
		Animate(drop, "open", 0.16, function(p)
			drop:SetAlpha(p)
			PlaceDrop(4 * (1 - p))
		end)
	end
end

function Close()
	shown.mode, shown.pick = nil, nil
	if not (drop and drop:IsShown()) or closing then return end
	closing = true
	Animate(drop, "open", 0.12, function(p)
		drop:SetAlpha(1 - p)
		PlaceDrop(4 * p)
	end, function()
		closing = nil
		drop:Hide()
		drop:SetAlpha(1)
		PlaceDrop(0)
	end, EaseIn)
end
H.Close = function() if drop then Close() end end

-- The text into Blizzard's box: SetText only (no search); focus with a click.
local function Put(text, focus)
	local box = Box()
	if not box then return end
	box:SetText(text)
	if box.SetCursorPosition then box:SetCursorPosition(#text) end
	if focus then box:SetFocus() end
end
H.Put = Put

-- The arrow keys: the highlight moves (it slides), and its row's text goes into the box.
function H.Arrow(key)
	if not (drop and On()) then return end
	if not drop:IsShown() or #shown.rows == 0 then
		if key ~= "DOWN" then return end
		local box = Box()
		local text = box and box:GetText() or ""
		local rows = Trim(text) == "" and H.History() or H.Suggest(text)
		if #rows == 0 then return end
		Open(Trim(text) == "" and "history" or "typing", rows)
	end
	local from = shown.pick
	local n = #shown.rows
	local to
	if key == "DOWN" then to = from and math.min(n, from + 1) or 1
	elseif key == "UP" then to = from and math.max(1, from - 1) or n
	else return end
	shown.pick = to
	Put(shown.rows[to].text)
	highlight:Show()
	if from and from ~= to then
		local dy = (to - from) * ROW_H
		Animate(highlight, "slide", 0.12, function(p) PlaceHighlight(to, dy * (1 - p)) end)
	else
		highlight:SetAlpha(0)
		PlaceHighlight(to)
		Animate(highlight, "fade", 0.12, function(p) highlight:SetAlpha(p) end)
	end
end

local Typed = ns.Debounce(TYPE_DELAY, Guard(function()
	local box = Box()
	if not (box and On() and drop) then return end
	local text = box:GetText() or ""
	if Trim(text) == "" then Close() return end
	Open("typing", H.Suggest(text))
end))

local function NewRow(index)
	local row = CreateFrame("Button", nil, drop)
	row:SetHeight(ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row.hl = row:CreateTexture(nil, "HIGHLIGHT")
	row.hl:SetAllPoints()
	row.hl:SetAtlas("auctionhouse-ui-row-highlight")
	row.hl:SetBlendMode("ADD")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(14, 14)
	row.icon:SetPoint("LEFT", 3, 0)
	row.text = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.text:SetPoint("LEFT", 22, 0)
	row.text:SetPoint("RIGHT", row, "RIGHT", -96, 0)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	row.price = row:CreateFontString(nil, "OVERLAY", "Number13FontWhite")
	row.price:SetJustifyH("RIGHT")
	row.remove = CreateFrame("Button", nil, row)
	row.remove:SetSize(12, 12)
	row.remove:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	row.remove.icon = row.remove:CreateTexture(nil, "ARTWORK")
	row.remove.icon:SetAllPoints()
	row.remove.icon:SetAtlas("common-search-clearbutton")
	row.remove.icon:SetAlpha(0.5)
	row.remove:Hide()
	local function Hover(on)
		if not row.data then return end
		local removable = on and shown.mode == "history"
		row.remove:SetShown(removable)
		row.price:ClearAllPoints()
		row.price:SetPoint("RIGHT", row, "RIGHT", removable and -20 or -4, 0)
		if on then row.text:SetTextColor(1, 1, 1) elseif row.color then row.text:SetTextColor(row.color[1], row.color[2], row.color[3]) end
	end
	row:SetScript("OnEnter", function() Hover(true) end)
	row:SetScript("OnLeave", function() if not row.remove:IsMouseOver() then Hover(false) end end)
	row.remove:SetScript("OnEnter", function(self) self.icon:SetAlpha(1) Hover(true) end)
	row.remove:SetScript("OnLeave", function(self) self.icon:SetAlpha(0.5) Hover(false) end)
	row.remove:SetScript("OnClick", Guard(function()
		if not row.data then return end
		H.Remove(row.data.text)
		Open("history", H.History())
	end))
	row:SetScript("OnClick", Guard(function()
		if not row.data then return end
		Put(row.data.text, true)
		Close()
	end))
	rowFrames[index] = row
	return row
end

local function ButtonTooltip(self)
	ns.Auction.TipBeside(self) -- under the button it covered the list's prices
	GameTooltip:AddLine("Search history", 1, 1, 1)
	local n = #Searches()
	if n == 0 then
		GameTooltip:AddLine("Your searches show here once you have searched.", DISABLED_FONT_COLOR:GetRGB())
	else
		GameTooltip:AddLine("Your last searches, most used first, each with the price of the first item it showed the last time.", NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	end
	GameTooltip:Show()
end

local function Build()
	local box, bar = Box()
	if built or not box then return end
	built = true
	button = CreateFrame("Button", nil, bar, "SquareIconButtonTemplate")
	button:SetSize(32, 32)
	button:SetPoint("LEFT", box, "RIGHT", 6, 0)
	if button.Icon then
		button.Icon:SetAtlas(OWN_ICON)
		button.Icon:SetSize(16, 16)
	end
	button:SetScript("OnClick", Guard(function()
		if drop:IsShown() and not closing and shown.mode == "history" then Close() return end
		local rows = H.History()
		if #rows == 0 then return end
		Open("history", rows)
	end))
	button:SetScript("OnEnter", Guard(ButtonTooltip))
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	drop = ns.Style.SolidPlate(CreateFrame("Frame", nil, bar, "TooltipBackdropTemplate"))
	drop:SetFrameStrata("DIALOG")
	drop:SetWidth(WIDTH)
	drop:EnableMouse(true)
	PlaceDrop(0)
	drop:Hide()
	highlight = drop:CreateTexture(nil, "ARTWORK")
	highlight:SetAtlas("auctionhouse-ui-row-highlight")
	highlight:SetBlendMode("ADD")
	highlight:Hide()
	for i = 1, MAX_SHOWN do NewRow(i) end
	footer = drop:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	footer:SetPoint("BOTTOMLEFT", drop, "BOTTOMLEFT", 10, 6)
	H.Widgets = function() return { button = button, drop = drop, rows = rowFrames, highlight = highlight, footer = footer } end
end

-- The hooks on Blizzard's box and Search button (HookScript: post-hooks, never replacements), once; off, they do
-- nothing.
local function Hook()
	local box, bar = Box()
	if hooked or not box then return end
	hooked = true
	box:HookScript("OnTextChanged", function(_, userInput)
		if userInput and On() and drop then Typed() end
	end)
	box:HookScript("OnArrowPressed", function(_, key)
		if On() then Guard(H.Arrow)(key) end
	end)
	box:HookScript("OnEnterPressed", function(self)
		if not On() then return end
		Guard(H.Record)(self:GetText())
		if drop then Close() end
	end)
	box:HookScript("OnEscapePressed", function() if drop then Close() end end)
	box:HookScript("OnEditFocusLost", function()
		if not drop then return end
		-- A click on a row takes the focus first: the row's click closes the dropdown itself.
		C_Timer.After(0.2, Guard(function() if drop:IsShown() and not drop:IsMouseOver() then Close() end end))
	end)
	local search = type(bar) == "table" and bar.SearchButton
	if type(search) == "table" and search.HookScript then
		search:HookScript("OnClick", function()
			if not On() then return end
			local b = Box()
			if b then Guard(H.Record)(b:GetText()) end
			if drop then Close() end
		end)
	end
	AuctionHouseFrame:HookScript("OnHide", function()
		H.StopWaiting()
		if drop then Close() end
	end)
	-- The list never stays over another page: Blizzard's tabs hide the search bar, ours lie over it (Tabs.lua).
	if type(bar) == "table" and bar.HookScript then bar:HookScript("OnHide", function() if drop then Close() end end) end
	if ns.AuctionTabs then hooksecurefunc(ns.AuctionTabs, "Select", function() if drop then Close() end end) end -- our own table
end

-- The switch: any Auction House feature (the Scan button's rule). Runs at every settings change and when
-- Blizzard_AuctionHouseUI loads (AuctionHouse.lua A.tabApply).
local function Apply()
	if On() and AuctionHouseFrame then
		Build()
		Hook()
	end
	if button then button:SetShown(On()) end
	if drop and not On() then Close() end
	if not On() then
		pending = nil
		if events then events:UnregisterAllEvents() end
	end
end
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = Apply
H.Apply = Apply
