-- The Prices tab (docs/mockups/ah-v3.html, ah-v3-prices-*.png): left, the sellable items in the bags (or, with text in
-- the search box, every item the scans have priced); right, the chosen item under one header, with a body chosen by
-- how many days of prices are known:
--   0 days   "No prices yet": what a vendor pays and Scan (the empty-state pattern Deals shares);
--   1 day    a price card: the last scan big, when it ran, then receipt rows (lowest listed now, listed, the normal
--            price or when it will be known, vendor pays) and how many more days a trend needs;
--   2-3 days the card plus one bar per known day (bars start at zero) and the change in words;
--   4+ days  the chart (Graph.lua): what each mark means is written in the chart itself, and the header's right side
--            holds the last scan's price, large, and a plain verdict (Cheap under the low line - lowPercent of the normal
--            price, the chart's orange dots and Sell's Low - in orange; Dear over the normal price by the same share, in
--            Sell's green; else Normal, white) with "1% under its usual 5s 48c" under it.
-- Layout (docs/mockups/ah-overhaul.html and ah-overhaul-prices-after.png, 0.99.111; the page starts at AH x 4, y 24):
-- the search box from x 66, centred on y 49 (the window's header band); both panels from y 73 (Blizzard's lists start
-- there); in the right panel the price right-aligned to x 784 (centre y 93), the verdict (y 116), the line under it
-- (y 136), the rule at y 159, the chart under it.
-- A new item whose body is of another kind cross-fades in place (the old one out in 100 ms, the new one in over
-- 200 ms after 60 ms); chart to chart, the day points move (Graph.lua); everything else changes in place.
-- One rule for prices (audit 2026-10-01): the list's "Latest", the card's and the legend's "Last scan" are the last
-- scan's price (entry.price, what the tooltip shows and Sell posts from); bars and the chart are each day's average of
-- its scans and say so on hover.
local _, ns = ...

local P = ns.AuctionPrices
local Guard = ns.Guard("auction")
local Motion = ns.Motion
local ROW, ICON, MAX_RESULTS = 22, 18, 200
-- The selection slides from the row it left (docs/DESIGN.md "Highlights slide"): 140 ms, at most this many rows.
local SLIDE, SLIDE_ROWS = 0.14, 4
-- Days known from which the chart replaces the card.
local CHART_AT = 4
-- The right panel's layout, in units from its top and from its centre line (docs/mockups/ah-v3.html fillCard):
-- receipt labels end 8 left of the centre, values start 14 after that; bars from 105 left of centre, 170 long.
local LABEL_X, VALUE_GAP = -8, 14
local BAR_LEFT, BAR_LENGTH, BAR_DATE_RIGHT, BAR_VALUE_RIGHT = -104, 170, -114, 178
local MAX_BARS = CHART_AT - 1
-- The right panel's height under the header's rule (0.99.111: the panel runs from y 73 to 509, 436 high; 86 for the
-- header and 6 at the foot leave 344; before, from y 24, 393).
local BODY_SPACE = 344

local page, view, search, graph, header
local Fill
-- The right side: the body of each kind and what it shows now.
local bodies = {}
local card, legend -- the card's strings and the chart legend's (same field names: today, normal, lowest, listed)
local detail = {} -- { kind, body, key, days, normal, lowest }
-- The row on the right. Kept across refills (a scan, a search, an item name arriving) and found again by its key.
local selected
-- The lowest-listing search for the selected item: { key, pending, lowest, reason }.
local live
-- Item names of the priced keys, lower case, so a search does not ask the client for thousands of items per key
-- press (review 0.32). Built on the first search, emptied after each scan. Looked up per item, not per key (audit #9:
-- 12,704 keys were 3,879 items): an item's name once by its ID, and a version's suffix (" of frost protection") once
-- per version part ("+12742", ":1025"), the same on every item; a key's name is its item's name and its part's suffix.
-- A name the client has not loaded yet is asked once and waits for its GET_ITEM_INFO_RECEIVED, never asked again
-- before; at most NAME_LOOKUPS such asks per pass.
local names -- key -> name
local itemNames, suffixes = {}, {} -- itemID -> name; part -> suffix ("" none; false: the name is not item + suffix)
local askedItems, askedParts = {}, {} -- itemID -> true; part -> the itemID whose version was asked
-- itemID -> the parts asked for it (Arrived looks them up at once: a scan's item loads came by the thousand and each
-- walked every asked part, sweep 2026-11-15)
local partsOf = {}
local complete -- every key named: a search does not walk the keys again
local NAME_LOOKUPS, SEARCH_DELAY = 300, 0.25
-- A name was not loaded at the last fill: GET_ITEM_INFO_RECEIVED fills again (once per NAME_REFILL seconds), at most
-- MAX_REFILLS times per open; after that the search runs from the names it has.
local missing
local NAME_REFILL, MAX_REFILLS = 0.3, 10
local refills = 0
local waitingRows = {} -- itemID -> true: a listed row whose name had not loaded

-- The version a key names: an item string with its suffix and bonus IDs, so a cape reads "of Frost Protection".
local function ItemRef(row)
	return row.link or P.ItemString(row.key) or row.itemID
end

local function NameIndex()
	names = names or {}
	if complete then return names end
	complete = true
	local lookups = 0
	-- One name; one the client has not loaded yet counts against the pass's budget and is waited for.
	local function Ask(ref)
		local name = C_Item.GetItemInfo(ref)
		if name then return name:lower() end
		lookups = lookups + 1
		missing = true
		return nil
	end
	for key in pairs(ns.Auction.House()) do
		local id, part
		if names[key] == nil then id, part = key:match("^(%d+)(.*)$") end
		if id then
			local itemID = tonumber(id)
			local name = itemNames[itemID]
			if name == nil and not askedItems[itemID] and lookups < NAME_LOOKUPS then
				name = Ask(itemID)
				itemNames[itemID] = name
				askedItems[itemID] = name == nil or nil
			end
			if name and part == "" then
				names[key] = name
			elseif name then
				local suffix = suffixes[part]
				if suffix == nil and not askedParts[part] and lookups < NAME_LOOKUPS then
					local full = Ask(P.ItemString(key) or itemID)
					if full then
						suffix = full:sub(1, #name) == name and full:sub(#name + 1) or false
						suffixes[part] = suffix
					else
						askedParts[part] = itemID
						local parts = partsOf[itemID]
						if not parts then parts = {} partsOf[itemID] = parts end
						parts[#parts + 1] = part
					end
				end
				-- A part whose name is not the item's plus a suffix: the item's name (the list shows the version's own).
				if suffix ~= nil then names[key] = suffix and name .. suffix or name end
			end
			-- Still waited on (or not asked yet, past the budget): the next GET_ITEM_INFO_RECEIVED is listened to.
			if names[key] == nil then complete, missing = false, true end
		end
	end
	return names
end

-- After a scan (new keys may have come in) and as the page hides (asked names that never came are asked again).
local function ForgetNames(all)
	if all then names, itemNames, suffixes = nil, {}, {} end
	askedItems, askedParts, waitingRows, complete = {}, {}, {}, false
	partsOf = {}
end

-- GET_ITEM_INFO_RECEIVED for an item we wait on: its name may be asked again (a refill updates only names that
-- arrived). True when it is worth a refill.
local function Arrived(itemID, success)
	local wanted = askedItems[itemID] or waitingRows[itemID] or false
	local parts = partsOf[itemID]
	if parts then
		for _, part in ipairs(parts) do
			if askedParts[part] == itemID then
				wanted = true
				if success ~= false then askedParts[part] = nil end
			end
		end
		if success ~= false then partsOf[itemID] = nil end
	end
	waitingRows[itemID] = nil
	if not wanted or success == false then return false end -- an item that does not exist: nothing will come
	askedItems[itemID] = nil
	complete = false
	return true
end

local Money = ns.Money

-- 1234 -> "1,234".
local function Count(n)
	local text = tostring(math.floor(n or 0)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (text:gsub("^,", ""))
end

local function Entry(key)
	return ns.Auction.Entry(key)
end

local function Today() return P.Day(GetServerTime()) end

local function DB() return ns.Auction.db end
local function LowShare() return DB() and DB().lowPercent and DB().lowPercent / 100 or nil end

-- The body for a number of known days: "none", "one", "few" or "chart".
local function Kind(known)
	if known == 0 then return "none" end
	if known == 1 then return "one" end
	if known < CHART_AT then return "few" end
	return "chart"
end

-- The rows: bag items by default; search text searches every priced key by item name. Bag counts and bag slots
-- (the live search asks for the bag item's own version) either way. A name the client has not loaded yet reads
-- blank until it arrives (never "item 4349"), and sorts last.
local function Rows()
	local rows, bag = {}, {}
	for _, items in pairs(ns.AuctionBags.Read(nil)) do
		for _, item in ipairs(items) do
			if not bag[item.key] then
				bag[item.key] = { key = item.key, itemID = item.itemID, link = item.link, count = item.count, locations = item.locations }
			end
		end
	end
	local text = search and search:GetText() or ""
	text = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then
		for _, row in pairs(bag) do rows[#rows + 1] = row end
	else
		for key, name in pairs(NameIndex()) do
			if name:find(text, 1, true) then
				rows[#rows + 1] = bag[key] or { key = key, itemID = tonumber(key:match("^(%d+)")) }
				if #rows >= MAX_RESULTS then break end
			end
		end
	end
	for _, row in ipairs(rows) do
		local entry = Entry(row.key)
		row.today, row.day = entry and entry.price, entry and entry.day
		row.name = C_Item.GetItemInfo(ItemRef(row))
		if not row.name then
			missing = true
			if row.itemID then waitingRows[row.itemID] = true end
			row.name = ""
		end
	end
	table.sort(rows, function(a, b)
		if a.name == b.name then return a.key < b.key end
		if a.name == "" then return false end
		if b.name == "" then return true end
		return a.name < b.name
	end)
	for i, row in ipairs(rows) do row.index = i end -- the stripe on every other row
	return rows
end

-- The lowest listing of this row's version, not ours: gear of another suffix or bonus is another item (as Sell
-- prices it, Sell.lua), and our own auctions are not the market. Rows come cheapest first. A row without a link
-- counts only for an item that has no versions.
local function Lowest(row, rows, isCommodity)
	local versioned = row.key:find("[+:]") ~= nil
	for _, listing in ipairs(rows or {}) do
		if not listing.own then
			if isCommodity then return listing.unit end
			if listing.link then
				if ns.AuctionScan.VariantKey(listing.link, row.itemID) == row.key then return listing.unit end
			elseif not versioned then
				return listing.unit
			end
		end
	end
	return nil
end

-- The selection mark on the visible rows, by key (a refill makes new row tables). slideFrom: the index the
-- selection left, so the mark glides in from there.
local function Mark(slideFrom)
	if not view then return end
	view:ForEachFrame(function(frame)
		local on = selected ~= nil and frame.row ~= nil and frame.row.key == selected.key
		frame.selected:SetShown(on)
		if not (on and slideFrom and Motion and frame.row.index) then return end
		local rows = math.max(-SLIDE_ROWS, math.min(SLIDE_ROWS, frame.row.index - slideFrom))
		if rows == 0 then return end
		Motion.Run(frame, "slide", SLIDE, 0, function(p)
			local y = rows * ROW * (1 - p)
			frame.selected:ClearAllPoints()
			frame.selected:SetPoint("TOPLEFT", 0, y)
			frame.selected:SetPoint("BOTTOMRIGHT", 0, y)
		end)
	end)
end

-- "Lowest listed now": "..." while the search runs, "?" when it gave no answer (not known, which is not "none
-- listed"), "none" when nothing of this version is listed.
local function LowestText()
	if not live or live.pending then return "..." end
	if live.reason then return "?" end
	return live.lowest and Money(live.lowest) or "none"
end

local function ShowLowest()
	local text = LowestText()
	card.lowest:SetText(text)
	-- The chart's green tick and its Now label follow (redrawn in place) once the chart on show is this item's.
	if detail.kind == "chart" and selected and detail.key == selected.key then
		local lowest = live and not live.pending and live.lowest or nil
		if lowest ~= detail.lowest or text ~= detail.nowText then
			detail.lowest, detail.nowText = lowest, text
			graph:SetData(detail.days, detail.normal, lowest, { low = LowShare(), now = text })
		end
	end
end

-- The header's verdict for a chart, one rule with the chart's dots and Sell's warning (review 0.99.111): the low line
-- is the Low price warning's share of the normal price (lowPercent, 80% by default). Under it: "Cheap", in the orange
-- of the chart's dots under that line and of Sell's "Low" (Prices.lua's "verylow"). Over the normal price by the same
-- share (120% at 80): "Dear", in Sell's green for a good price. Between: "Normal", white. Without a normal price:
-- Normal. low: the share (0..1).
local ORANGE_TEXT = { 1, 0.5, 0.25 } -- the chart's orange dots (Graph.lua) and ORANGE_FONT_COLOR, Sell's "Low"
local function Verdict(price, normal, low)
	low = low or 0.8
	local word, r, g, b = "Normal", 1, 1, 1
	if price and normal and normal > 0 then
		if price < normal * low then word, r, g, b = "Cheap", ORANGE_TEXT[1], ORANGE_TEXT[2], ORANGE_TEXT[3]
		elseif price > normal * (2 - low) then word, r, g, b = "Dear", GREEN_FONT_COLOR:GetRGB() end
	end
	local usual = ""
	if price and normal and normal > 0 then
		local pct = math.floor((1 - price / normal) * 100 + 0.5)
		if pct > 0 then usual = ("%d%% under its usual %s"):format(pct, Money(normal))
		elseif pct < 0 then usual = ("%d%% over its usual %s"):format(-pct, Money(normal))
		else usual = "At its usual " .. Money(normal) end
	end
	return word, { r, g, b }, usual
end

-- The body of a kind on show: a different body cross-fades in place (Motion.Run snaps with Reduce motion).
local function ShowBody(kind, animate)
	local body = bodies[(kind == "one" or kind == "few") and "card" or kind]
	local old = detail.body
	detail.body, detail.kind = body, kind
	for _, other in pairs(bodies) do
		if other ~= body and other ~= old then
			Motion.Stop(other, "fade")
			other:Hide()
		end
	end
	Motion.Stop(body, "fade")
	if old == body then
		body:SetAlpha(1)
		body:Show()
		return
	end
	if old and animate then
		Motion.Run(old, "fade", 0.1, 0, function(p) old:SetAlpha(1 - p) end, function()
			old:Hide()
			old:SetAlpha(1)
		end)
		body:SetAlpha(0)
		body:Show()
		Motion.Run(body, "fade", 0.2, Motion.reduced and 0 or 0.06, function(p) body:SetAlpha(p) end)
	else
		if old then
			Motion.Stop(old, "fade")
			old:SetAlpha(1)
			old:Hide()
		end
		body:SetAlpha(1)
		body:Show()
	end
end

-- The card's layout (docs/mockups/ah-v3.html fillCard): one block centred in the space under the header.
local function LayoutCard(days)
	local few = #days > 1
	local blockHeight = few and (96 + 30 + #days * 22 + 20 + 34) or (96 + 30 + 34)
	local y = 86 + math.floor((BODY_SPACE - (blockHeight + 60)) / 2 + 0.5)
	local function At(region, point, x, top) region:ClearAllPoints() region:SetPoint(point, card.frame, "TOP", x, -top) end
	At(card.labels.today, "TOP", 0, y)
	At(card.today, "TOP", 0, y + 18)
	At(card.when, "TOP", 0, y + 42)
	y = y + 70
	for i, key in ipairs({ "lowest", "listed", "normal", "vendor" }) do
		local top = y + (i - 1) * 20
		At(card.labels[key], "TOPRIGHT", LABEL_X, top)
		At(card[key], "TOPLEFT", LABEL_X + VALUE_GAP, top - 1)
	end
	y = y + 92
	At(card.rule, "TOP", 0, y)
	if few then
		y = y + 14
		local high = 0
		for _, d in ipairs(days) do high = math.max(high, d.price) end
		local today = Today()
		for i, bar in ipairs(card.bars) do
			local d = days[i]
			bar.date:SetShown(d ~= nil)
			bar.fill:SetShown(d ~= nil)
			bar.edge:SetShown(d ~= nil)
			bar.value:SetShown(d ~= nil)
			if d then
				local top, isToday = y + (i - 1) * 22, d.day == today
				bar.date:SetFontObject(isToday and "GameFontHighlightSmall" or "GameFontDisableSmall")
				bar.date:SetText(isToday and "Today" or ns.AuctionGraph.DateText(d.day))
				At(bar.date, "TOPRIGHT", BAR_DATE_RIGHT, top)
				bar.fill:SetWidth(math.max(2, math.floor(d.price / math.max(1, high) * BAR_LENGTH + 0.5)))
				bar.fill:SetAlpha(isToday and 1 or 0.55)
				At(bar.fill, "TOPLEFT", BAR_LEFT, top + 3)
				bar.value:SetText(Money(d.price))
				At(bar.value, "TOPRIGHT", BAR_VALUE_RIGHT, top - 1)
			end
		end
		y = y + #days * 22 + 4
		local first, last = days[1], days[#days]
		local pct = math.floor((last.price - first.price) / math.max(1, first.price) * 100 + 0.5)
		local when = ns.AuctionGraph.DateText(first.day)
		card.change:SetText(pct == 0 and ("The same as " .. when) or ("%d%% %s than %s"):format(math.abs(pct), pct < 0 and "lower" or "higher", when))
		At(card.change, "TOP", 0, y)
		card.change:Show()
		y = y + 30
	else
		for _, bar in ipairs(card.bars) do
			bar.date:Hide()
			bar.fill:Hide()
			bar.edge:Hide()
			bar.value:Hide()
		end
		card.change:Hide()
		y = y + 16
	end
	local more = CHART_AT - #days
	card.more:SetText(("Scan on %d more day%s to see a trend"):format(more, more == 1 and "" or "s"))
	At(card.more, "TOP", 0, y)
end

-- refresh: the same item drawn again with new data (a refill); its live search is kept, not sent again.
local function ShowItem(row, refresh)
	local changed = not (selected and selected.key == row.key)
	local slideFrom = not refresh and changed and selected and selected.index or nil
	selected = row
	local entry = Entry(row.key)
	-- Only days of the last scan's price formula (P.Days): bars, chart, change and normal compare like with like. A deep
	-- commodity's days from before 0.77.6 (no cap on the cheapest 15%) are left out, so it starts again at 1 day.
	local sameMetric = entry and P.Days(entry) or {}
	local known = #sameMetric
	local name, _, quality, _, _, _, _, _, _, icon, vendor = C_Item.GetItemInfo(ItemRef(row))
	header.icon:SetTexture(icon or C_Item.GetItemIconByID(row.itemID))
	header.name:SetText(name or row.name)
	local r, g, b = 1, 1, 1
	if quality then r, g, b = C_Item.GetItemQualityColor(quality) end
	header.name:SetTextColor(r or 1, g or 1, b or 1)
	header.count:SetText(row.count and ("%d in your bags"):format(row.count) or "Not in your bags")
	header.count:SetTextColor((row.count and HIGHLIGHT_FONT_COLOR or DISABLED_FONT_COLOR):GetRGB())
	local keep = P.KeepDays(row.key, ns.Auction.Limits())
	header.days:SetText(keep > 0 and ("%d of %d days known"):format(known, keep) or "Latest scan only")
	local normal = entry and (entry.normal or P.Normal(entry))
	local vendorText = vendor and vendor > 0 and Money(vendor) or "-"
	local days = {}
	for i, d in ipairs(sameMetric) do days[i] = { day = d.day, price = d.price, scans = d.scans } end
	-- The live search first: an answer from Live's cache comes at once and is then drawn with the rest.
	if not (refresh and live and live.key == row.key) then
		live = nil
		ns.AuctionLive.Clear()
		local request = { key = row.key, pending = true }
		live = request
		-- A bag item is searched as its own version (Blizzard's sell page does the same); a search result by item ID.
		local itemKey
		if row.locations and row.locations[1] then
			local ok, key = pcall(C_AuctionHouse.GetItemKeyFromItem, row.locations[1])
			if ok and type(key) == "table" then itemKey = key end
		end
		ns.AuctionLive.Price(row.itemID, function(_, listings, isCommodity, reason)
			if live ~= request then return end
			request.pending, request.reason = false, reason
			request.lowest = not reason and Lowest(row, listings, isCommodity) or nil
			if selected and selected.key == request.key then ShowLowest() end
		end, true, nil, itemKey, not itemKey and row.key:find("[+:]") ~= nil, { who = "prices" }) -- a version not in the bags: a sell
		-- search, which brings every version at once (as Deals does; review 0.34)
	end
	local kind = Kind(known)
	-- A key that keeps its latest scan only (a suffix version, Prices.lua P.LIMITS) has no days but is priced: the card,
	-- never the empty state, which is for an item no scan has seen.
	if kind == "none" and entry and #entry.days == 0 then kind = "one" end
	ShowBody(kind, not refresh and changed)
	-- The last scan; an older day names its date and greys, as the list does.
	local fresh = entry and entry.day == Today()
	local lastColor = fresh and HIGHLIGHT_FONT_COLOR or DISABLED_FONT_COLOR
	bodies.none.vendor:SetText(vendorText)
	card.vendor:SetText(vendorText)
	local listed = entry and Count(entry.units) or "-"
	card.listed:SetText(listed)
	card.today:SetText(Money(entry and entry.price))
	card.today:SetTextColor(lastColor:GetRGB())
	card.when:SetText(fresh and (entry.at and date("Today, %H:%M", entry.at) or "Today") or (entry and ns.AuctionGraph.DateText(entry.day) or ""))
	if normal then
		card.normal:SetFontObject("Number14FontWhite")
		card.normal:SetText(Money(normal))
	else
		local more = P.MIN_DAYS - known
		card.normal:SetFontObject("GameFontDisable")
		card.normal:SetText(keep > 0 and ("after %d more day%s"):format(more, more == 1 and "" or "s") or "Latest scan only")
	end
	legend.today:SetText(Money(entry and entry.price))
	legend.today:SetTextColor(lastColor:GetRGB())
	local word, color, usual = Verdict(entry and entry.price, normal, LowShare())
	legend.verdict:SetText(word)
	legend.verdict:SetTextColor(color[1], color[2], color[3])
	legend.usual:SetText(usual)
	if kind == "one" or kind == "few" then LayoutCard(days) end
	if keep <= 0 then card.more:SetText("Versions keep their latest scan only") end
	local lowest = live and not live.pending and live.lowest or nil
	if kind == "chart" then
		-- A chart after a chart moves its points from there; after a card or the empty state it is drawn in place.
		graph:SetData(days, normal, lowest, { low = LowShare(), now = LowestText(), animate = not refresh and changed and detail.key ~= nil and detail.wasChart })
	else
		graph:Reset()
	end
	detail.key, detail.days, detail.normal, detail.lowest, detail.wasChart, detail.nowText = row.key, days, normal, lowest, kind == "chart", LowestText()
	ShowLowest()
	Mark(slideFrom)
end

local function InitRow(frame, row)
	if not frame.built then
		frame:SetHeight(ROW)
		-- Blizzard's Auctions list stripe (Blizzard_AuctionHouseItemList.xml), on every other row.
		frame.stripe = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
		frame.stripe:SetAllPoints()
		frame.stripe:SetAtlas("auctionhouse-rowstripe-1")
		frame.selected = frame:CreateTexture(nil, "BACKGROUND")
		frame.selected:SetColorTexture(1, 0.82, 0, 0.15)
		local hl = frame:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 0.82, 0, 0.08)
		frame.icon = frame:CreateTexture(nil, "ARTWORK")
		frame.icon:SetSize(ICON, ICON)
		frame.icon:SetPoint("LEFT", 4, 0)
		frame.name = frame:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
		frame.name:SetPoint("LEFT", frame.icon, "RIGHT", 5, 0)
		frame.name:SetWidth(130)
		frame.name:SetJustifyH("LEFT")
		frame.name:SetWordWrap(false)
		-- A long name is cut, as in Blizzard's own Auctions list; the pointer on the row shows the item whole.
		frame.name.cutWithTip = true
		frame:SetScript("OnEnter", function(self)
			local itemID = self.row and self.row.itemID
			if not itemID then return end
			ns.Auction.TipBeside(self, "left") -- on the right it covered the chart of this very item
			GameTooltip:SetItemByID(itemID)
			GameTooltip:Show()
		end)
		frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
		frame.count = frame:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
		-- Latest is 72 wide and its price two coin units at most (P.CompactCopper): "1g 23s 45c" ran into the count
		-- (sweep 2026-11-15); the card and the tooltip keep the exact price.
		frame.count:SetPoint("RIGHT", frame, "LEFT", 196, 0)
		frame.price = frame:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
		frame.price:SetPoint("RIGHT", -8, 0)
		frame.price:SetJustifyH("RIGHT")
		frame.price:SetWordWrap(false)
		frame:SetScript("OnClick", Guard(function(self) ShowItem(self.row) end))
		frame.built = true
	end
	frame.row = row
	-- A recycled frame: a slide still running on it stops, the mark sits on its own row.
	if Motion then Motion.Stop(frame, "slide") end
	frame.selected:ClearAllPoints()
	frame.selected:SetAllPoints()
	frame.stripe:SetShown((row.index or 0) % 2 == 1)
	local _, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(ItemRef(row))
	frame.icon:SetTexture(icon or C_Item.GetItemIconByID(row.itemID))
	frame.name:SetText(row.name)
	local r, g, b = 1, 1, 1
	if quality then r, g, b = C_Item.GetItemQualityColor(quality) end
	frame.name:SetTextColor(r or 1, g or 1, b or 1)
	frame.count:SetText(row.count or "")
	frame.price:SetText(row.today and Money(ns.AuctionPrices.CompactCopper(row.today)) or "-")
	-- Not scanned today: the last scan's price stays, greyed (the column says "Latest", the card names the day).
	local fresh = row.day == Today()
	frame.price:SetTextColor(((fresh or not row.today) and HIGHLIGHT_FONT_COLOR or DISABLED_FONT_COLOR):GetRGB())
	frame.selected:SetShown(selected ~= nil and row.key == selected.key)
end

local itemEvents = CreateFrame("Frame")
local RefillSoon = ns.Debounce(NAME_REFILL, Guard(function()
	if not (page and page:IsShown()) or refills >= MAX_REFILLS then return end
	refills = refills + 1
	Fill(true)
end))
-- Past the refills an arrived name is still marked (no refill), so the next search has it.
itemEvents:SetScript("OnEvent", function(_, _, itemID, success)
	if Arrived(itemID, success) and refills < MAX_REFILLS then RefillSoon() end
end)

-- retain: keep the list's scroll position (a refill with new data, not a new search).
function Fill(retain)
	if not page then return end
	missing = false
	local rows = Rows()
	local keep = retain == true and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil
	view:SetDataProvider(CreateDataProvider(rows), keep)
	local again
	if selected then
		for _, row in ipairs(rows) do
			if row.key == selected.key then again = row break end
		end
	end
	-- The selection stays, found again by key, and the right side shows the new data. An item not in the list now
	-- (a search, an item sold) keeps the right side; only with nothing chosen yet does the first row open.
	if again or selected then
		ShowItem(again or selected, true)
	elseif rows[1] then
		ShowItem(rows[1])
	end
	if missing then itemEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED") else itemEvents:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
end

-- A receipt row on the card or the empty state: gold label right-aligned, white value after it.
local function Receipt(parent, label)
	local text = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	text:SetJustifyH("RIGHT")
	text:SetText(label)
	local value = parent:CreateFontString(nil, "OVERLAY", "Number14FontWhite")
	value:SetJustifyH("LEFT")
	return value, text
end

local function Centred(parent, font, y, text)
	local line = parent:CreateFontString(nil, "OVERLAY", font)
	line:SetPoint("TOP", parent, "TOP", 0, -y)
	if text then line:SetText(text) end
	return line
end

local function Rule(parent)
	local rule = parent:CreateTexture(nil, "ARTWORK")
	rule:SetColorTexture(0.23, 0.22, 0.2)
	rule:SetSize(240, 1)
	return rule
end

local function BuildNone(right)
	local body = CreateFrame("Frame", nil, right)
	body:SetAllPoints()
	body:Hide()
	-- Centred in the space under the header as before 0.99.111 (the panel starts 49 lower now: everything 24 up).
	Centred(body, "GameFontNormal", 166, "No prices yet")
	body.why = Centred(body, "GameFontHighlightSmall", 186, "It was not listed in any scan so far.")
	body.why:SetTextColor(0.78, 0.78, 0.78)
	local label
	body.vendor, label = Receipt(body, "Vendor pays")
	label:SetPoint("TOPRIGHT", body, "TOP", LABEL_X, -218)
	body.vendor:SetPoint("TOPLEFT", body, "TOP", LABEL_X + VALUE_GAP, -217)
	body.scan = CreateFrame("Button", nil, body, "UIPanelButtonTemplate")
	body.scan:SetSize(96, 22)
	body.scan:SetPoint("TOP", body, "TOP", 0, -252)
	body.scan:SetText("Scan")
	body.scan:SetScript("OnClick", Guard(function() ns.Auction.StartScan() end))
	bodies.none = body
end

local function BuildCard(right)
	local body = CreateFrame("Frame", nil, right)
	body:SetAllPoints()
	body:Hide()
	bodies.card = body
	card = { frame = body, labels = {}, bars = {} }
	card.labels.today = body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	card.labels.today:SetText("Last scan")
	card.today = body:CreateFontString(nil, "OVERLAY", "Number18FontWhite") -- the price, big
	card.when = body:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	for _, spec in ipairs({ { "lowest", "Lowest listed now" }, { "listed", "Listed" }, { "normal", "Normal price" }, { "vendor", "Vendor pays" } }) do
		card[spec[1]], card.labels[spec[1]] = Receipt(body, spec[2])
	end
	card.rule = Rule(body)
	for i = 1, MAX_BARS do
		local bar = {}
		bar.date = body:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		bar.date:SetJustifyH("RIGHT")
		bar.fill = body:CreateTexture(nil, "ARTWORK", nil, 1)
		bar.fill:SetColorTexture(1, 0.82, 0)
		bar.fill:SetHeight(8)
		-- A 1-unit dark edge around the bar, as the mockup draws it.
		bar.edge = body:CreateTexture(nil, "ARTWORK")
		bar.edge:SetColorTexture(0, 0, 0, 0.7)
		bar.edge:SetPoint("TOPLEFT", bar.fill, "TOPLEFT", -1, 1)
		bar.edge:SetPoint("BOTTOMRIGHT", bar.fill, "BOTTOMRIGHT", 1, -1)
		bar.value = body:CreateFontString(nil, "OVERLAY", "Number13FontWhite")
		bar.value:SetJustifyH("RIGHT")
		card.bars[i] = bar
	end
	card.change = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	card.more = body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
end

-- The chart's header, right: the last scan's price large (22, coins), the verdict under it (GameFontNormalLarge), the
-- line under that (small, grey); each right-aligned to x 784 (12 inside the panel). What the chart's marks mean is
-- written in the chart (Graph.lua); legend.lowest reads the chart's Now label (docs/harness).
local BIG_FONT_SIZE = 22
local function BigFont()
	local font = CreateFont("SpookieUIPricesBig")
	font:CopyFontObject(Number18FontWhite)
	local file, _, flags = Number18FontWhite:GetFont()
	if file then font:SetFont(file, BIG_FONT_SIZE, flags or "") end
	return font
end

local function BuildChart(right)
	local body = CreateFrame("Frame", nil, right)
	body:SetAllPoints()
	body:Hide()
	bodies.chart = body
	legend = { labels = {} }
	legend.today = body:CreateFontString(nil, "OVERLAY")
	legend.today:SetFontObject(BigFont())
	legend.today:SetPoint("RIGHT", body, "TOPRIGHT", -12, -20)
	legend.verdict = body:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	legend.verdict:SetPoint("RIGHT", body, "TOPRIGHT", -12, -43)
	legend.usual = body:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	legend.usual:SetPoint("RIGHT", body, "TOPRIGHT", -12, -63)
	legend.lowest = { GetText = function()
		local label = graph and graph.nowLabel
		return label and label:IsShown() and label:GetText() or nil
	end }
	graph = ns.AuctionGraph.Create(body)
	graph.frame:SetPoint("TOPLEFT", 8, -96)
	graph.frame:SetPoint("BOTTOMRIGHT", -8, 8)
end

local function Build(frame)
	page = frame
	search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	search:SetSize(222, 20)
	search:SetPoint("LEFT", frame, "TOPLEFT", 66, -25) -- AH x 70 (its art from 66), centred on y 49
	-- Searched once typing pauses for a moment, not on every key.
	local SearchSoon = ns.Debounce(SEARCH_DELAY, Guard(function() Fill() end), true)
	search:HookScript("OnTextChanged", function() SearchSoon() end)
	local left = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	left:SetPoint("TOPLEFT", 0, -49) -- AH y 73
	left:SetPoint("BOTTOMLEFT", 0, 0)
	left:SetWidth(298)
	frame.left = left
	-- Column headers with the look of Blizzard's AuctionHouseTableHeaderStringTemplate (its base template, 19 high),
	-- not clickable: the list has one order.
	for _, column in ipairs({ { "Item", 4, 164, "LEFT" }, { "Count", 168, 40, "RIGHT" }, { "Latest", 208, 72, "RIGHT" } }) do
		local head = CreateFrame("Button", nil, left, "ColumnDisplayButtonShortTemplate")
		head:SetPoint("TOPLEFT", column[2], -3)
		head:SetSize(column[3], 19)
		head:EnableMouse(false)
		head:SetNormalFontObject("GameFontHighlightSmall") -- Blizzard's header font, as on Deals and Blizzard's own lists
		head:SetText(column[1])
		local text = head:GetFontString()
		if text and column[4] == "RIGHT" then
			text:ClearAllPoints()
			text:SetPoint("RIGHT", -8, 0)
		end
	end
	local list = CreateFrame("Frame", nil, left, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", 4, -26)
	list:SetPoint("BOTTOMRIGHT", -18, 4)
	local bar = CreateFrame("EventFrame", nil, left, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 4, 0)
	bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 4, 0)
	view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW)
	view:SetElementInitializer("Button", Guard(InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, bar, view)
	local right = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 4, 0)
	right:SetPoint("BOTTOMRIGHT", 0, 0)
	frame.right = right
	header = {}
	header.icon = right:CreateTexture(nil, "ARTWORK")
	header.icon:SetSize(38, 38)
	header.icon:SetPoint("TOPLEFT", 12, -10)
	header.name = right:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	header.name:SetPoint("TOPLEFT", header.icon, "TOPRIGHT", 10, -2)
	header.name:SetWidth(210) -- clear of the price and verdict on the right
	header.name:SetJustifyH("LEFT")
	header.name:SetWordWrap(false)
	header.count = right:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	header.count:SetPoint("TOPLEFT", header.name, "BOTTOMLEFT", 0, -4)
	header.days = right:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	header.days:SetPoint("TOPLEFT", header.count, "BOTTOMLEFT", 0, -4)
	local divider = right:CreateTexture(nil, "ARTWORK")
	divider:SetHeight(1)
	divider:SetColorTexture(1, 1, 1, 0.1)
	divider:SetPoint("TOPLEFT", 8, -86)
	divider:SetPoint("TOPRIGHT", -8, -86)
	BuildNone(right)
	BuildCard(right)
	BuildChart(right)
	frame:SetScript("OnHide", function()
		live = nil -- the next open searches again; a cancelled search does not stay as "?"
		ns.AuctionLive.Clear()
		itemEvents:UnregisterAllEvents()
		refills = 0
		ForgetNames()
	end)
end

-- docs/harness/run.lua
ns.AuctionPricesTab = {
	Fill = function(...) return Fill(...) end, Rows = Rows, Show = ShowItem, Lowest = Lowest,
	Selected = function() return selected end, Live = function() return live end, Init = InitRow,
	-- The strings of the body on show: the chart's legend, else the card's (same field names; the empty state shows
	-- neither, its live search still fills them).
	Legend = function() return detail.kind == "chart" and legend or card end,
	Search = function() return search end, Kind = function() return detail.kind end,
	Bodies = function() return bodies end, Card = function() return card end, Graph = function() return graph end,
	Verdict = Verdict, Panels = function() return page and page.left, page and page.right end, -- docs/harness/ahlook.lua
	Names = NameIndex, ForgetNames = ForgetNames, Refills = function() return refills end, -- docs/harness/pricesnames.lua
}

-- The first-run introduction (UI/Hook.lua, Blizzard's look: the page sits in the Auction House window).
local function HookDef()
	if not page then return nil end
	return {
		key = "ahPrices", title = "Prices", icon = "Interface\\Icons\\INV_Misc_Coin_17",
		what = "What your items sell for: the last scan, the normal price, what a vendor pays.",
		steps = {
			{ icon = "Interface\\Icons\\INV_Misc_PocketWatch_01", a = "Scan", b = "each scan adds a day" },
			{ icon = "Interface\\Icons\\INV_Misc_Bag_10", a = "Pick an item", b = "from your bags" },
			{ icon = "Interface\\Icons\\INV_Misc_Coin_17", a = "Read its price", b = "a chart after 4 days" },
		},
		why = "Price an auction by the normal price, not by one cheap listing.",
		button = "Got it", buttonWidth = 120,
		tips = {
			{ text = "Type a name to search every item the scans have priced, not only your bags.", target = search, side = "bottom" },
			{ text = "Click an item for its prices; hover the chart to read one day.", target = page.left, side = "right", button = "Got it" },
		},
		dims = ns.Hook.Frames(page.left, page.right),
	}
end

local function Setup()
	ns.AuctionTabs.Hook()
	ns.AuctionTabs.Add("prices", "Prices", "Prices", Build, Fill, HookDef)
end

-- The tab's switch (pricesTab, 0.88.9): built the first time it is on with the Auction House's window loaded, then
-- shown or hidden by it (AuctionHouse.lua runs this at every settings change).
local function Apply()
	local db = ns.Auction.db
	local on = db and db.pricesTab and true or false
	if on and AuctionHouseFrame then Setup() end
	ns.AuctionTabs.SetShown("prices", on)
end
ns.Auction.tabApply[#ns.Auction.tabApply + 1] = Apply

ns.AuctionScan.onDone[#ns.AuctionScan.onDone + 1] = function()
	ForgetNames(true) -- new keys may have come in
	if page and page:IsShown() then Fill(true) end
end

-- Blizzard_AuctionHouseUI loading later runs Apply through AuctionHouse.lua's one waiter (A.WaitForAH, Task 28).
if C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then Apply() end
