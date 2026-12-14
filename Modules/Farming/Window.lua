-- The Farming window (wave 2 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md v4, the
-- mockup's source docs/mockups/farming-2026-11-20/app.js and its stills farming-2026-11-20-*.png). A Blizzard panel:
--   * ButtonFrameTemplate without its portrait, 740 x 540, title "Farming"; its inset from y 58 to 26 over the foot; a
--     panel beside Blizzard's (UI/PanelSlots.lua) until dragged; Esc closes it (UISpecialFrames).
--   * The strip: SearchBoxTemplate (200 wide) with suggestions while typing (the materials whose name holds the text,
--     icon + name, TooltipBackdropTemplate as AutoCompleteBox; a click or Enter puts the name in the box, nothing else);
--     "Only what I can do" (UICheckButtonTemplate) and "Show dungeons" (default off: open world only); on the five
--     place tabs the UIRadioButtonTemplate pair right-aligned - By place / By <item> (By item, By leather, By herb, By
--     ore, By fish), one or the other, remembered per tab (spec open question 3, its recommendation).
--   * The list (WowScrollBoxList + MinimalScrollBar), column heads as Blizzard's Auction House table heads
--     (ColumnDisplayButtonShortTemplate, GameFontHighlightSmall, the sort arrow beside the sorted head's text), the AH
--     row art (auctionhouse-rowstripe-1, -ui-row-highlight, -ui-row-select). Place tabs one line a row (24), All, its
--     search and History two (36). Numbers right-aligned under right-aligned heads, at least 10 apart; Gold/hr at
--     616-696. NO truncation: each column's need is measured (its head and every value, with the game's own font) and
--     the layout fitted to it - a number column grows to the left, a too-long name drops the column the spec lets go
--     (Water, Level) and takes its room. A click on a head sorts by it (again: the other way).
--   * The foot: Start farming / Stop farming (UIPanelButtonTemplate, left) - a session for the tab's kind (Farming's
--     recorder, R.Start); "Show on map" (right): shown until its self-check finds taint (Panel.lua CheckMapTaint), on while a
--     row is chosen. Bottom tabs All, Mobs, Skinning, Herbalism, Mining, Fishing, History (PanelTabButtonTemplate).
--   * Every detail in GameTooltip (Tip.lua's grid): a place's gold an hour and what it is made of with the market facts,
--     a material's chance (Classic, yours, the range, no data yet), what a head or a check means.
-- Hooks (wave 3, Panel.lua and History.lua): Win.onRowClick(row, layoutKey) after a row is chosen (the side panel),
-- Win.history (the History tab's drawer: Win.history.Draw(window, content)), Win.onFill(tab) at the start of every fill
-- (the panel closes when its row is no longer chosen; History's list goes on another tab).
-- Motion (spec "Motion"): only the select bar's slide (140 ms, ease-out) - never the tabs, the By switch, tooltips or
-- search; Reduce motion and combat give the end state (Hook.Animate).
-- Built at the first open (the menu's button, /spookie farm), never at login; the feature off closes it.
local _, ns = ...

local Win = {}
ns.FarmWindow = Win

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, T = ns.FarmLists, ns.FarmTip

-- The window's own records (never part of a profile or a Reset): the tab, By per tab, the two checks, a dragged place.
if ns.RECORDS then ns.RECORDS.farmView = true end

local W, H = 740, 540
local INSET_TOP, INSET_FOOT = 58, 26
local LIST_X, HEAD_Y, LIST_Y, RW = 6, 4, 25, 704
local ROW1, ROW2 = 24, 36
local COL_GAP = 10
local SLIDE = 0.14
local MAX_REFILLS, REFILL_DELAY, SEARCH_DELAY = 10, 0.3, 0.2
local MAX_SUGGEST, SUGGEST_ROW = 8, 18
Win.W, Win.H, Win.RW = W, H, RW

local ROW_FONT, LINE2_FONT, SMALL_FONT, HEAD_FONT = "GameFontHighlightMedium", "GameFontHighlight", "GameFontDisableSmall", "GameFontHighlightSmall"
Win.FONTS = { row = ROW_FONT, line2 = LINE2_FONT, small = SMALL_FONT, head = HEAD_FONT }

--------------------------------------------------------------------------------
-- Layouts (the spec's columns; x and w in the 704-wide row)
--------------------------------------------------------------------------------

local function Head(icon, word) return icon and (T.Icon(icon, 14) .. " " .. word) or word end
local GOLD = { key = "gold", x = 616, w = 80, align = "r", head = Head(L.ICON.gold, "Gold/hr"), num = true }
local function Col(key, x, w, align, head, extra)
	local c = { key = key, x = x, w = w, align = align, head = head, num = align == "r" }
	for k, v in pairs(extra or {}) do c[k] = v end
	return c
end
local function CopyCol(c) local out = {} for k, v in pairs(c) do out[k] = v end return out end
-- drop: the order a column gives its room to a name that needs it (1 first); name: the column whose text may not be cut.
local LAYOUTS = {
	["fish-p"] = { lines = 1, sort = "gold", cols = { Col("place", 8, 330, "l", "Place", { name = true }), Col("water", 350, 60, "l", "Water", { drop = 1 }),
		Col("skill", 420, 44, "r", "Skill"), Col("perh", 480, 90, "r", Head(L.ICON.casts, "Catches/hr")), GOLD } },
	["mobs-p"] = { lines = 1, sort = "gold", cols = { Col("place", 8, 350, "l", "Place", { name = true }), Col("level", 372, 60, "l", "Level", { drop = 1 }),
		Col("perh", 444, 90, "r", Head(L.ICON.kills, "Kills/hr")), GOLD } },
	["skin-p"] = { lines = 1, sort = "gold", cols = { Col("place", 8, 330, "l", "Place", { name = true }), Col("level", 352, 60, "l", "Level", { drop = 1 }),
		Col("skill", 424, 44, "r", "Skill"), Col("perh", 480, 90, "r", Head(L.ICON.skins, "Skins/hr")), GOLD } },
	["herb-p"] = { lines = 1, sort = "gold", cols = { Col("place", 8, 400, "l", "Place", { name = true }), Col("skill", 424, 44, "r", "Skill"),
		Col("perh", 480, 90, "r", Head(L.ICON.herbs, "Herbs/hr")), GOLD } },
	["mine-p"] = { lines = 1, sort = "gold", cols = { Col("place", 8, 400, "l", "Place", { name = true }), Col("skill", 424, 44, "r", "Skill"),
		Col("perh", 480, 90, "r", Head(L.ICON.ore, "Ore/hr")), GOLD } },
	["fish-i"] = { lines = 1, sort = "gold", cols = { Col("item", 8, 200, "l", "Fish", { name = true }), Col("best", 220, 246, "l", "Best place", { name = true }),
		Col("skill", 476, 40, "r", "Skill"), Col("perh", 526, 80, "r", "Fish/hr"), GOLD } },
	["mobs-i"] = { lines = 1, sort = "gold", cols = { Col("item", 8, 200, "l", "Item", { name = true }), Col("best", 220, 246, "l", "Best place", { name = true }),
		Col("chance1", 476, 60, "r", "Chance"), Col("perh", 546, 60, "r", "Items/hr"), GOLD } },
	["skin-i"] = { lines = 1, sort = "gold", cols = { Col("item", 8, 200, "l", "Leather", { name = true }), Col("best", 220, 246, "l", "Best place", { name = true }),
		Col("skill", 476, 40, "r", "Skill"), Col("perh", 526, 80, "r", "Skins/hr"), GOLD } },
	["herb-i"] = { lines = 1, sort = "gold", cols = { Col("item", 8, 200, "l", "Herb", { name = true }), Col("best", 220, 246, "l", "Best place", { name = true }),
		Col("skill", 476, 40, "r", "Skill"), Col("perh", 526, 80, "r", "Herbs/hr"), GOLD } },
	["mine-i"] = { lines = 1, sort = "gold", cols = { Col("item", 8, 200, "l", "Ore", { name = true }), Col("best", 220, 246, "l", "Best place", { name = true }),
		Col("skill", 476, 40, "r", "Skill"), Col("perh", 526, 80, "r", "Ore/hr"), GOLD } },
	all = { lines = 2, sort = "gold", cols = { Col("place2", 8, 400, "l", "Place", { name = true }), Col("level", 424, 60, "l", "Level", { drop = 1 }), GOLD } },
	item = { lines = 2, sort = "chance", cols = { Col("source", 8, 282, "l", "Source", { name = true }), Col("level", 300, 56, "l", "Level", { drop = 1 }),
		Col("chance", 368, 150, "l", "Chance"), Col("yours", 528, 60, "r", "Yours"), GOLD } },
	hist = { lines = 2, cols = {} },
}
Win.LAYOUTS = LAYOUTS
-- The radio pair's second word per tab.
local BY_WORD = { mobs = "By item", skin = "By leather", herb = "By herb", mine = "By ore", fish = "By fish" }
Win.BY_WORD = BY_WORD
local TAB_LABEL = { all = "All", mobs = "Mobs", skin = "Skinning", herb = "Herbalism", mine = "Mining", fish = "Fishing", history = "History" }

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local frame
local view, list, scrollBar
local result -- what L.Build gave for the shown tab
local fitted -- the shown layout's columns, fitted
local layoutKey
local sorts = {} -- layout -> { key, up }
local selected -- the chosen row's key
local refills = 0

local function View()
	local db = ns.GetDB and ns.GetDB("farming") or {}
	if type(db.farmView) ~= "table" then db.farmView = {} end
	local v = db.farmView
	if type(v.by) ~= "table" then v.by = {} end
	if v.only == nil then v.only = true end
	if v.dungeons == nil then v.dungeons = false end
	if not TAB_LABEL[v.tab or ""] then v.tab = "all" end
	return v
end
Win.View = View

local function Search() return frame and frame.search and (Plain(frame.search:GetText(), "string") or "") or "" end

function Win.Options()
	local v = View()
	return { tab = v.tab, by = v.by[v.tab] == "item" and "item" or "place", only = v.only, dungeons = v.dungeons, search = Search() }
end

--------------------------------------------------------------------------------
-- Cells: what a column shows for a row (line 1, line 2 and colours)
--------------------------------------------------------------------------------

local function WithZone(name, zone)
	if zone and zone ~= "" then return name .. T.Grey(", " .. zone) end
	return name
end

local function SkillText(row)
	if not row.skill then return "-" end
	local me = result and result.player and result.player.skills[row.tab]
	if me and row.skill > me then return T.Color(tostring(row.skill), { 1, 0.45, 0.4 }) end
	return tostring(row.skill)
end

-- Every pace and gold an hour is worked out from the data (Lists.lua): "~" before it, "-" when it is not known.
local function GoldText(row)
	if not row.gold then return T.Grey("-") end
	return "~" .. T.MoneyWhole(row.gold)
end
local function PaceText(perHour)
	if not perHour then return T.Grey("-") end
	return "~" .. T.Whole(perHour)
end

local function ItemText(itemID, size)
	local deps = L.Deps()
	local name, icon = deps.item(itemID)
	return T.Icon(icon, size or 16) .. " " .. (name or ("Item " .. itemID))
end

-- line1, line2 (or nil), and the colour of line 2 (nil: as its font).
local CELL = {
	-- (c.short: the column had no room for the zones - Win.Fit; the row's tooltip names the zone)
	place = function(row, c) if c and c.short then return row.name end return WithZone(row.name, row.zoneName) end,
	place2 = function(row, c)
		local tryIcon = L.TRY[row.tab] and L.TRY[row.tab].icon
		local two = T.Icon(tryIcon, 15) .. " " .. (L.TAB_WORD[row.tab] or "")
		if row.best then two = two .. "     " .. ItemText(row.best, 15) end
		if c and c.short then return row.name, two end
		return WithZone(row.name, row.zoneName), two
	end,
	water = function(row) return row.water or "" end,
	level = function(row) if row.level then return T.Levels(row.level[1], row.level[2]) end return T.Grey("-") end,
	skill = function(row) return SkillText(row) end,
	perh = function(row) return PaceText(row.perHour) end,
	gold = function(row) return GoldText(row) end,
	item = function(row) return T.Icon(row.icon, 18) .. " " .. row.name end,
	-- (short: the column had no room for the zones; the row's tooltip names it)
	best = function(row, c) if c and c.short then return row.placeName or "?" end return WithZone(row.placeName or "?", row.zoneName) end,
	chance1 = function(row) return T.Percent(row.chance) end,
	source = function(row, c)
		local two = T.Icon(L.HOW_ICON[row.kind], 15) .. " " .. (row.how or "")
		local where = (c and c.short) and "" or (row.zoneName or "")
		if row.top then where = where .. " \194\183 top dropper" end
		if where ~= "" then two = two .. "     " .. T.Grey(where) end
		return row.name, two
	end,
	chance = function(row)
		local c = row.chance
		if c.state == "classic" then return T.Percent(c.classic), "Classic" end
		if c.state == "own" then return T.Percent(c.own), "Yours" end
		if c.state == "uncertain" then return T.Range(c.low, c.high), T.Color("Uncertain", T.ORANGE) end
		return T.Icon(L.ICON.unknown, 15) .. " " .. T.Grey("No data yet"), "Farm it to learn"
	end,
	yours = function(row)
		local c = row.chance
		if c and c.m and c.m > 0 then return ("%d/%d"):format(c.n, c.m) end
		return T.Grey("-")
	end,
}
Win.CELL = CELL

-- Sort values per column (numbers high first, names A to Z first).
local SORTV = {
	place = function(r) return (r.name or ""):lower() end, place2 = function(r) return (r.name or ""):lower() end,
	water = function(r) return r.water or "" end, level = function(r) return r.level and r.level[1] or -1 end,
	skill = function(r) return r.skill or -1 end, perh = function(r) return r.perHour or -1 end, gold = function(r) return r.gold or -1 end,
	item = function(r) return (r.name or ""):lower() end, best = function(r) return (r.placeName or ""):lower() end,
	chance1 = function(r) return r.chance or -1 end, source = function(r) return (r.name or ""):lower() end,
	chance = function(r) return r.sortKey or -2 end, yours = function(r) return r.chance and r.chance.m or -1 end,
}

--------------------------------------------------------------------------------
-- Fitting the columns to their text (never cut)
--------------------------------------------------------------------------------

local measurers = {}
-- Widths already measured this fill (font -> text -> width): a tab lists every place now (thousands of rows, most of
-- their texts repeated), and Win.Fit measures every row for each placing it tries. Emptied at each fill (a font size
-- change comes with one).
local widths = {}
local function Measure(text, font)
	text = text or ""
	local known = widths[font]
	if not known then known = {} widths[font] = known end
	local hit = known[text]
	if hit then return hit end
	local fs = measurers[font]
	if not fs then
		fs = frame.content:CreateFontString(nil, "OVERLAY", font)
		fs:Hide()
		measurers[font] = fs
	end
	fs:SetText(text)
	local w = math.ceil(Plain(fs:GetUnboundedStringWidth(), "number") or 0)
	known[text] = w
	return w
end
Win.Measure = function(text, font) if frame then return Measure(text, font) end return 0 end

local ARROW_W = 12 -- the sort arrow beside a head's text

-- Each column's need: its head (with the arrow when sorted) and every row's lines.
local function Needs(cols, rows, sortKey)
	local need = {}
	for i, c in ipairs(cols) do
		local n = Measure(c.head, HEAD_FONT) + (c.key == sortKey and ARROW_W or 0) + 4
		local cell = CELL[c.key]
		for _, row in ipairs(rows) do
			local one, two = cell(row, c)
			n = math.max(n, Measure(one, ROW_FONT))
			if two then n = math.max(n, Measure(two, c.key == "chance" and SMALL_FONT or LINE2_FONT)) end
		end
		need[i] = n
	end
	return need
end

-- One placing: the columns after the names from the right - Gold/hr where the spec has it, each left of the next with
-- COL_GAP at least between them, at its spec width or (compact) at just what its text needs, grown to the left when the
-- text needs more than the spec gives; then the name columns (one or two at the left) share what is left: the first
-- as wide as it needs, the second (Best place) from its spec x when there is room, else right after the first.
local function PlaceCols(cols, need, compact)
	local names = 0
	while cols[names + 1] and cols[names + 1].name do names = names + 1 end
	local right = nil
	for i = #cols, names + 1, -1 do
		local c = cols[i]
		local edge = c.x + c.w
		if right then edge = math.min(edge, right - COL_GAP) end
		local w = (compact and c.key ~= "gold") and need[i] or math.max(c.w, need[i])
		c.x, c.w = edge - w, w
		right = c.x
	end
	local limit = (right or (RW + COL_GAP)) - COL_GAP
	local first = cols[1]
	first.x = 8
	if names >= 2 then
		local second = cols[2]
		first.w = math.max(need[1], math.min(first.w, limit - need[2] - COL_GAP - 8))
		second.x = math.max(first.x + first.w + COL_GAP, math.min(second.x, limit - need[2]))
		second.w = limit - second.x
	else
		first.w = limit - first.x
	end
	for i = 1, math.max(names, 1) do if need[i] > cols[i].w then return false end end
	return true
end

-- The layout fitted to its rows, each step only when the one before it does not fit the names: the spec's places; the
-- number columns at their text's width; Best place without its zone; the columns the spec lets go (drop, lowest
-- first); every name column without its zone (the row's tooltip names it); then the columns after the names but
-- Gold/hr, the nearest first, give their room. Never a cut text: past all that a name would need more than the row
-- (about 80 letters), which no name in the data has.
local SHORTENS = { place = true, place2 = true, source = true }
function Win.Fit(layout, rows, sortKey)
	local base = {}
	for _, c in ipairs(layout.cols) do base[#base + 1] = CopyCol(c) end
	local dropped = {}
	local cols
	local function Try()
		local need = Needs(base, rows, sortKey)
		for _, compact in ipairs({ false, true }) do
			cols = {}
			for i, c in ipairs(base) do cols[i] = CopyCol(c) end
			if PlaceCols(cols, need, compact) then return true end
		end
		return false
	end
	local function Drop(at)
		dropped[#dropped + 1] = base[at].key
		table.remove(base, at)
	end
	if Try() then return cols, dropped end
	for _, c in ipairs(base) do if c.key == "best" then c.short = true end end
	if Try() then return cols, dropped end
	while true do
		local victim, at
		for i, c in ipairs(base) do if c.drop and (not victim or c.drop < victim.drop) then victim, at = c, i end end
		if not victim then break end
		Drop(at)
		if Try() then return cols, dropped end
	end
	for _, c in ipairs(base) do if SHORTENS[c.key] then c.short = true end end
	if Try() then return cols, dropped end
	while true do
		local at
		for i, c in ipairs(base) do if not c.name and c.key ~= "gold" then at = i break end end
		if not at then break end
		Drop(at)
		if Try() then return cols, dropped end
	end
	return cols, dropped
end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local function ScanAt(at, item)
	local m = T.Market(item)
	if m and m.at and (not at or m.at > at) then return m.at, m end
	return at, m
end

local function ItemsSection(row, title)
	local tab = row.tab
	local herbs = tab == "herb" or tab == "mine"
	local first = (row.ownValue or herbs) and (herbs and "Share" or "Per try") or "Chance"
	if tab == "mobs" and not row.ownValue then first = "Chance" end
	local section = { head = title, cols = { first, "Price", "Listed", "7 days" }, rows = {} }
	local at
	local shown = 0
	for _, it in ipairs(row.items) do
		if shown >= 8 then break end
		shown = shown + 1
		local market
		at, market = ScanAt(at, it.item)
		local share = (it.perTry or 0) * (it.share or 1)
		local amount = (it.own and not herbs) and ("%.2f"):format(it.perTry or 0):gsub("0+$", ""):gsub("%.$", "") or T.Percent(share)
		-- ("~" before a chance that is classic-db's equal split of a group's rest: an estimate)
		if it.estimate and not it.own then amount = "~" .. amount end
		section.rows[#section.rows + 1] = { ItemText(it.item, 16), amount, it.each and T.Coins(it.each) or T.Grey("no price"),
			market and T.Listed(market.listed) or nil, market and market.spark and { spark = market.spark } or nil }
	end
	if row.coin and row.coin > 0 then
		section.rows[#section.rows + 1] = { T.Icon(L.ICON.gold, 16) .. " " .. T.Grey("Money"), nil, T.Coins(row.coin) }
	end
	if row.other then
		section.rows[#section.rows + 1] = { T.Icon(L.ICON.loot, 16) .. " " .. T.Grey("Other items"), nil, T.Coins(row.other) }
	end
	if row.missing then
		section.rows[#section.rows + 1] = { T.Icon(L.ICON.unknown, 16) .. " " .. T.Grey("Not in the data"), T.Percent(row.missing), nil }
	end
	if (row.partial or 0) > 0 then
		section.rows[#section.rows + 1] = { T.Grey("No price yet"), nil, T.Grey(row.partial .. (row.partial == 1 and " item" or " items")) }
	end
	if row.value then
		section.rows[#section.rows + 1] = { T.Color(L.TRY[tab].one, T.GOLD), nil, T.Coins(row.value) }
	end
	return section, at
end

-- second: the values in the grid's second column (under Price, beside a four-column section), else the first.
local function PerHourSection(row, second)
	local try = L.TRY[row.tab]
	-- (every rate reads "/hr", the user's rule over the mockup's bare numbers; worked out from the data, never measured)
	local tries = row.perHour and ("~" .. T.Whole(row.perHour) .. "/hr") or T.Grey("-")
	local gold = row.gold and ("~" .. T.Coins(row.gold) .. "/hr") or T.Grey("-")
	local a = { T.Icon(try.icon, 16) .. " " .. try.word }
	local g = { T.Icon(L.ICON.gold, 16) .. " Gold " .. T.Grey("(estimate)") }
	local at = second and 3 or 2
	a[at], g[at] = tries, gold
	local rows = { a, g }
	if row.landing and row.landing < 1 then
		local l = { T.Icon(L.ICON.casts, 16) .. " Casts that land" }
		l[at] = T.Percent(row.landing)
		rows[#rows + 1] = l
	end
	return { head = "Per hour", rows = rows }
end

local function SubLine(row)
	local parts = {}
	if row.zoneName then parts[#parts + 1] = T.Grey(row.zoneName) end
	if row.level and (row.tab == "mobs" or row.tab == "skin") then parts[#parts + 1] = T.Levels(row.level[1], row.level[2]) end
	if row.water then parts[#parts + 1] = T.Grey(row.water == "Pools" and "Pools" or "Open water") end
	if row.tab == "herb" or row.tab == "mine" then parts[#parts + 1] = T.Grey(L.TAB_WORD[row.tab]) end
	return #parts > 0 and table.concat(parts, T.Grey(" \194\183 ")) or nil
end

-- A place's gold an hour: tries and gold per hour, then what one try gives, then the scan's age.
function Win.PlaceTip(owner, row)
	local items, at = ItemsSection(row, L.TRY[row.tab].each)
	return T.Show(owner, "ANCHOR_RIGHT", { title = row.name, sub = SubLine(row), sections = { PerHourSection(row, true), items },
		foot = T.ScanLine(at) or T.Grey("No AH scan yet") })
end

-- A material in a By-item list: where, how many an hour there, its price.
function Win.ItemTip(owner, row)
	local market = T.Market(row.item)
	local try = L.TRY[row.tab]
	local deps = L.Deps()
	local name = deps.item(row.item) or row.name
	local sections = {
		{ head = "Per hour", rows = {
			{ T.Icon(try.icon, 16) .. " " .. try.word, row.at and row.at.perHour and ("~" .. T.Whole(row.at.perHour) .. "/hr") or T.Grey("-") },
			{ ItemText(row.item, 16), row.perHour and ("~" .. T.Whole(row.perHour) .. "/hr") or T.Grey("-") },
			{ T.Icon(L.ICON.gold, 16) .. " Gold " .. T.Grey("(estimate)"), row.gold and ("~" .. T.Coins(row.gold) .. "/hr") or T.Grey("-") },
		} },
		{ head = "Market", rows = {
			{ "Each (AH - 5%)", row.each and T.Coins(row.each) or T.Grey("no price") },
			{ "Listed now", market and T.Listed(market.listed) or T.Grey("-") },
			{ "7 days", market and market.spark and { spark = market.spark } or T.Grey("-") },
		} },
	}
	return T.Show(owner, "ANCHOR_RIGHT", { title = T.Icon(row.icon, 16) .. " " .. name, sub = T.Grey(WithZone(row.placeName or "", row.zoneName)),
		sections = sections, foot = T.ScanLine(market and market.at) or T.Grey("No AH scan yet") })
end

local TRY_WORD = { d = "kills", s = "skins", h = "nodes", m = "nodes", f = "casts", p = "casts", o = "chests", k = "picks" }
-- A source of a searched material (the All tab's item view): Classic's chance, the player's own, the range.
function Win.SourceTip(owner, row)
	local c = row.chance
	local deps = L.Deps()
	local name, icon = deps.item(row.item)
	local rows = {}
	rows[#rows + 1] = { "Classic rate", c.classic and T.Percent(c.classic) or T.Grey(ns.FarmData.Material(row.item) and "none (new item)" or "none") }
	if c.m and c.m > 0 then
		rows[#rows + 1] = { "Yours", ("%d of %d %s"):format(c.n, c.m, TRY_WORD[row.kind] or "tries") }
		if c.state == "uncertain" or c.state == "own" then rows[#rows + 1] = { "Likely", T.Range(c.low, c.high) } end
		-- (few own tries never replace Classic's: said on a labelled line)
		if c.classic and c.uncertain then rows[#rows + 1] = { "Shown", "Classic " .. T.Percent(c.classic) .. T.Grey(" (too few tries)") } end
	else
		rows[#rows + 1] = { "Yours", T.Grey("no " .. (TRY_WORD[row.kind] or "tries") .. " yet") }
	end
	if row.row and row.row.wowhead then rows[#rows + 1] = { "Wowhead", row.top and "top dropper" or "names it" } end
	local sections = { { head = T.Icon(icon, 16) .. " " .. T.Color(name or ("Item " .. row.item), T.GOLD), rows = rows } }
	if row.at then sections[#sections + 1] = PerHourSection(row.at) end
	local sub = {}
	if row.zoneName then sub[#sub + 1] = T.Grey(row.zoneName) end
	if row.level then sub[#sub + 1] = T.Levels(row.level[1], row.level[2]) end
	return T.Show(owner, "ANCHOR_RIGHT", { title = row.name, sub = #sub > 0 and table.concat(sub, T.Grey(" \194\183 ")) or nil, sections = sections })
end

local HEAD_TIPS = {
	gold = function() return { title = "Gold/hr", sections = { { head = "Counts", rows = {
		{ "Items", "AH price - 5%" }, { "Grey items", "vendor price" }, { "Money", "from corpses" } } } },
		foot = "~ = worked out from the game's data" } end,
	chance = function() return { title = "Chance", sections = { { head = "From", rows = {
		{ "Classic", "Classic database" }, { "Yours", "your own loot, " .. ns.FarmModel.UNCERTAIN .. "+ tries" },
		{ "Uncertain", "your loot, under " .. ns.FarmModel.UNCERTAIN } } } } } end,
	yours = function() return { title = "Yours", sub = "Drops / tries you recorded" } end,
	perh = function() return { title = "Per hour", sub = "From spawns and respawn times, at most what one player does" } end,
}

local function CheckTip(owner, which)
	if which == "only" then
		local player = (result and result.player) or L.Deps().player()
		local rows = { { "Level", tostring(player.level) } }
		for _, tab in ipairs({ "fish", "skin", "herb", "mine" }) do
			rows[#rows + 1] = { T.Icon(L.TRY[tab].icon, 16) .. " " .. L.PROFESSION[tab], player.skills[tab] and tostring(player.skills[tab]) or T.Grey("not learned") }
		end
		return T.Show(owner, "ANCHOR_RIGHT", { title = "Only what I can do", sub = "Hides places above your level or skill, and elites", sections = { { head = "Yours", rows = rows } } })
	end
	return T.Show(owner, "ANCHOR_RIGHT", { title = "Show dungeons", sub = "Adds dungeon and raid mobs, nodes and waters" })
end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local Fill -- below

-- With the place panel open a row's tooltip (ANCHOR_RIGHT) lay over the panel's model and map while the player went
-- down the list (the user 2026-11-22: "..."). Then it
-- goes left of the window, level with the row; with no room there it is not shown (the panel says the same).
local TIP_GAP = 4
local function KeepClearOfPanel(rowButton)
	local panel = ns.FarmPanel and ns.FarmPanel.Frame()
	if not (panel and panel:IsShown() and GameTooltip:IsOwned(rowButton)) then return end
	local tipScale, winScale = GameTooltip:GetEffectiveScale() or 1, frame:GetEffectiveScale() or 1
	local left, top = frame:GetLeft(), rowButton:GetTop()
	local width = GameTooltip:GetWidth()
	if not (left and top and width) then GameTooltip:Hide() return end
	if left * winScale - TIP_GAP * winScale < width * tipScale then GameTooltip:Hide() return end
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", (left * winScale - TIP_GAP * winScale) / tipScale, top * (rowButton:GetEffectiveScale() or 1) / tipScale)
end

local function RowEnter(self)
	local row = self.row
	if not row then return end
	if layoutKey == "item" then Win.SourceTip(self, row)
	elseif row.item and row.at then Win.ItemTip(self, row)
	elseif row.place then Win.PlaceTip(self, row) end
	KeepClearOfPanel(self)
end

-- slide: the player chose a row (the bar slides from the last one); else it stands at its row at once.
local function SelectBar(slide)
	if not (list and frame.selectBar) then return end
	local bar = frame.selectBar
	local index
	for i, row in ipairs(result and result.rows or {}) do if row.key == selected then index = i break end end
	if not index then bar:Hide() bar.y = nil return end
	local h = (LAYOUTS[layoutKey] or {}).lines == 2 and ROW2 or ROW1
	local y = (index - 1) * h
	bar:SetHeight(h)
	local from = bar:IsShown() and bar.y or nil
	bar.y = y
	bar:Show()
	if slide and from and from ~= y and ns.Hook and ns.Hook.Animate then
		ns.Hook.Animate(bar, "slide", SLIDE, 0, function(p)
			bar:ClearAllPoints()
			bar:SetPoint("TOPLEFT", 0, -(from + (y - from) * p))
			bar:SetPoint("RIGHT")
		end, nil, nil, true)
	else
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", 0, -y)
		bar:SetPoint("RIGHT")
	end
end

local function RowClick(self)
	local row = self.row
	if not row then return end
	selected = row.key
	SelectBar(true)
	if Win.onRowClick then Win.onRowClick(row, layoutKey) end
	KeepClearOfPanel(self) -- (the click opened the panel under the row's tooltip)
end

local function RowWidgets(button)
	if button.cells then return end
	button:SetHeight(ROW1)
	button.stripe = button:CreateTexture(nil, "BACKGROUND")
	button.stripe:SetAllPoints()
	if not (ns.Hook and ns.Hook.Look and ns.Hook.Look(button.stripe, "auctionhouse-rowstripe-1")) then button.stripe:SetColorTexture(1, 1, 1, 0.03) end
	button.hl = button:CreateTexture(nil, "HIGHLIGHT")
	button.hl:SetAllPoints()
	if not (ns.Hook and ns.Hook.Look and ns.Hook.Look(button.hl, "auctionhouse-ui-row-highlight")) then button.hl:SetColorTexture(1, 1, 1, 0.08) end
	button.hl:SetBlendMode("ADD")
	button.cells, button.lines2 = {}, {}
	button:SetScript("OnEnter", Guard(RowEnter))
	button:SetScript("OnLeave", function(self) T.Hide(self) end)
	button:SetScript("OnClick", Guard(RowClick))
end

local function CellString(button, i, two)
	local pool = two and button.lines2 or button.cells
	local fs = pool[i]
	if not fs then
		fs = button:CreateFontString(nil, "OVERLAY", two and LINE2_FONT or ROW_FONT)
		fs:SetWordWrap(false)
		pool[i] = fs
	end
	return fs
end

local function InitRow(button, elem)
	RowWidgets(button)
	local row = elem.row
	button.row = row
	local lines = elem.lines
	local h = lines == 2 and ROW2 or ROW1
	button:SetHeight(h)
	button.stripe:SetShown(elem.index % 2 == 1)
	for i, c in ipairs(fitted or {}) do
		local one, two = CELL[c.key](row, c)
		local fs = CellString(button, i)
		fs:ClearAllPoints()
		fs:SetWidth(c.w)
		fs:SetJustifyH(c.align == "r" and "RIGHT" or "LEFT")
		fs:SetText(one or "")
		fs:SetTextColor(1, 1, 1)
		local y = lines == 2 and (two and -3 or -10) or -5
		fs:SetPoint("TOPLEFT", button, "TOPLEFT", c.x, y)
		fs:Show()
		local fs2 = CellString(button, i, true)
		if two then
			fs2:SetFontObject(c.key == "chance" and SMALL_FONT or LINE2_FONT)
			fs2:ClearAllPoints()
			fs2:SetWidth(c.w)
			fs2:SetJustifyH("LEFT")
			fs2:SetText(two)
			fs2:SetPoint("TOPLEFT", button, "TOPLEFT", c.x, -19)
			fs2:Show()
		else
			fs2:SetText("")
			fs2:Hide()
		end
	end
	for i = #(fitted or {}) + 1, #button.cells do button.cells[i]:Hide() end
	for i = #(fitted or {}) + 1, #button.lines2 do button.lines2[i]:Hide() end
	button:SetAlpha(1)
end
Win.InitRow = InitRow

local function SortRows(rows, key, up)
	local value = SORTV[key]
	if not value then return end
	local text = type(value(rows[1] or {})) == "string"
	table.sort(rows, function(a, b)
		local va, vb = value(a), value(b)
		if va == vb then return (a.name or "") < (b.name or "") end
		if text then if up then return va > vb end return va < vb end
		if up then return va < vb end
		return va > vb
	end)
end

local function HeadClick(self)
	local key = self.key
	local s = sorts[layoutKey] or {}
	if s.key == key then s.up = not s.up else s.key, s.up = key, false end
	sorts[layoutKey] = s
	Fill(true)
end

local function DrawHeads()
	local holder = frame.heads
	holder.buttons = holder.buttons or {}
	local s = sorts[layoutKey] or {}
	local sortKey = s.key or (LAYOUTS[layoutKey] or {}).sort
	for i, c in ipairs(fitted or {}) do
		local b = holder.buttons[i]
		if not b then
			local ok, made = pcall(CreateFrame, "Button", nil, holder, "ColumnDisplayButtonShortTemplate")
			b = ok and made or CreateFrame("Button", nil, holder)
			b:SetHeight(19)
			b.label = b:CreateFontString(nil, "OVERLAY", HEAD_FONT)
			b.label:SetWordWrap(false)
			b.arrow = b:CreateTexture(nil, "OVERLAY")
			if not (ns.Hook and ns.Hook.Look and ns.Hook.Look(b.arrow, "auctionhouse-ui-sortarrow")) then b.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow") end
			b.arrow:SetSize(9, 9)
			b:SetScript("OnClick", Guard(HeadClick))
			b:SetScript("OnEnter", Guard(function(self)
				local tip = HEAD_TIPS[self.key == "chance1" and "chance" or self.key]
				if tip then T.Show(self, "ANCHOR_RIGHT", tip()) end
			end))
			b:SetScript("OnLeave", function(self) T.Hide(self) end)
			holder.buttons[i] = b
		end
		b.key = c.key
		local cellX = i == 1 and 0 or c.x - 6
		local cellRight = fitted[i + 1] and (fitted[i + 1].x - 6) or RW
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", holder, "TOPLEFT", cellX, 0)
		b:SetWidth(cellRight - cellX)
		local w = Measure(c.head, HEAD_FONT) + 4
		b.label:SetText(c.head)
		b.label:SetWidth(w)
		b.label:ClearAllPoints()
		local lx = (c.align == "r" and (c.x + c.w - w) or c.x) - cellX
		b.label:SetPoint("LEFT", b, "LEFT", lx, 0)
		b.label:SetJustifyH(c.align == "r" and "RIGHT" or "LEFT")
		b.arrow:ClearAllPoints()
		if c.key == sortKey then
			if c.align == "r" then b.arrow:SetPoint("RIGHT", b.label, "LEFT", -3, 0) else b.arrow:SetPoint("LEFT", b.label, "RIGHT", 3, 0) end
			b.arrow:SetTexCoord(0, 1, s.up and 1 or 0, s.up and 0 or 1)
			b.arrow:Show()
		else
			b.arrow:Hide()
		end
		b:Show()
	end
	for i = #(fitted or {}) + 1, #holder.buttons do holder.buttons[i]:Hide() end
end

--------------------------------------------------------------------------------
-- The strip, the foot, the tabs
--------------------------------------------------------------------------------

local function SessionKind() return L.SESSION_KIND[View().tab] end

local function UpdateFoot()
	if not frame then return end
	local R = ns.FarmRecorder
	frame.sessionButton:SetText(R.Running() and "Stop farming" or "Start farming")
end

local function PlaceRadios()
	local tab = View().tab
	local word = BY_WORD[tab]
	local shown = word ~= nil
	frame.radioPlace:SetShown(shown)
	frame.radioItem:SetShown(shown)
	if not shown then return end
	local byItem = View().by[tab] == "item"
	frame.radioPlace:SetChecked(not byItem)
	frame.radioItem:SetChecked(byItem)
	frame.radioItem.label:SetText(word)
	local wb = Measure(word, "GameFontNormal")
	local wa = Measure("By place", "GameFontNormal")
	frame.radioItem.label:SetWidth(wb)
	frame.radioPlace.label:SetWidth(wa)
	frame.radioItem:SetHitRectInsets(0, -(5 + wb), 0, 0)
	frame.radioPlace:SetHitRectInsets(0, -(5 + wa), 0, 0)
	frame.radioItem:ClearAllPoints()
	frame.radioItem:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(14 + 5 + wb), -34)
	frame.radioPlace:ClearAllPoints()
	frame.radioPlace:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(14 + 5 + wb + 16 + 16 + 5 + wa), -34)
end

local function SetTab(tab)
	local v = View()
	v.tab = tab
	selected = nil
	if frame.selectBar then frame.selectBar:Hide() frame.selectBar.y = nil end
	for i, t in ipairs(L.TABS) do
		if t == tab and PanelTemplates_SetTab then pcall(PanelTemplates_SetTab, frame, i) end
	end
	Fill()
end
Win.SetTab = function(tab) if frame and TAB_LABEL[tab] then SetTab(tab) end end

--------------------------------------------------------------------------------
-- Search suggestions (AutoCompleteBox's look; a click or Enter only puts the name in the box)
--------------------------------------------------------------------------------

local function HideSuggest() if frame and frame.suggest then frame.suggest:Hide() end end

local function PickSuggest(name)
	frame.search:SetText(name)
	frame.search:ClearFocus()
	HideSuggest()
end

local function ShowSuggest()
	local box = frame.search
	local text = strtrim(Search())
	local drop = frame.suggest
	if text == "" or not box:HasFocus() or not L.Load() then drop:Hide() return end
	local hits = L.Materials(text, L.Deps(), MAX_SUGGEST)
	if #hits == 0 or (#hits == 1 and hits[1].name:lower() == text:lower()) then drop:Hide() return end
	drop.rows = drop.rows or {}
	local widest = 0
	for i, hit in ipairs(hits) do
		local r = drop.rows[i]
		if not r then
			r = CreateFrame("Button", nil, drop)
			r:SetHeight(SUGGEST_ROW)
			r.text = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			r.text:SetPoint("LEFT", 6, 0)
			r.text:SetWordWrap(false)
			r.text:SetJustifyH("LEFT")
			r.hl = r:CreateTexture(nil, "HIGHLIGHT")
			r.hl:SetAllPoints()
			if not (ns.Hook and ns.Hook.Look and ns.Hook.Look(r.hl, "auctionhouse-ui-row-highlight")) then r.hl:SetColorTexture(1, 1, 1, 0.1) end
			r.hl:SetBlendMode("ADD")
			r:SetScript("OnClick", Guard(function(self) PickSuggest(self.name) end))
			drop.rows[i] = r
		end
		local _, icon = L.Deps().item(hit.item)
		local label = T.Icon(icon, 15) .. " " .. hit.name
		r.name = hit.name
		r.text:SetText(label)
		local w = Measure(label, "GameFontNormal")
		r.text:SetWidth(w + 2)
		widest = math.max(widest, w)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", 5, -5 - (i - 1) * SUGGEST_ROW)
		r:SetPoint("RIGHT", -5, 0)
		r:Show()
	end
	for i = #hits + 1, #drop.rows do drop.rows[i]:Hide() end
	drop.first = hits[1].name
	drop:SetSize(math.max(200, widest + 24), 10 + #hits * SUGGEST_ROW)
	drop:Show()
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function Sink() if ns.Style and ns.Style.SinkBorder then ns.Style.SinkBorder(frame) end end

local function NewCheck(parent, label, x, tip, onClick)
	local ok, check = pcall(CreateFrame, "CheckButton", nil, parent, "UICheckButtonTemplate")
	if not ok then check = CreateFrame("CheckButton", nil, parent) end
	check:SetSize(24, 24)
	check.label = check:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	check.label:SetPoint("LEFT", check, "RIGHT", 1, 0)
	check.label:SetText(label)
	check.label:SetWordWrap(false)
	local w = Measure(label, "GameFontNormal")
	check.label:SetWidth(w + 2)
	check.labelWidth = w + 2
	if check.Text and check.Text.SetText then check.Text:SetText("") end
	check:SetHitRectInsets(0, -(w + 3), 0, 0)
	check:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -30)
	check:SetScript("OnClick", Guard(onClick))
	check:SetScript("OnEnter", Guard(function(self) CheckTip(self, tip) end))
	check:SetScript("OnLeave", function(self) T.Hide(self) end)
	return check
end

local function NewRadio(parent, label, by)
	local ok, radio = pcall(CreateFrame, "CheckButton", nil, parent, "UIRadioButtonTemplate")
	if not ok then radio = CreateFrame("CheckButton", nil, parent) end
	radio:SetSize(16, 16)
	radio.label = radio:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	radio.label:SetPoint("LEFT", radio, "RIGHT", 5, 0)
	radio.label:SetWordWrap(false)
	radio.label:SetText(label)
	if radio.text and radio.text.SetText then radio.text:SetText("") end
	radio:SetScript("OnClick", Guard(function()
		local v = View()
		v.by[v.tab] = by
		selected = nil
		if frame.selectBar then frame.selectBar:Hide() frame.selectBar.y = nil end
		Fill()
	end))
	return radio
end

local itemEvents -- GET_ITEM_INFO_RECEIVED while a name is awaited and the window shows; combat's end while waiting
local RefillSoon

-- The window's width for the panel layout (UI/PanelSlots.lua): with the side panel open, the two as one.
function Win.SlotWidth()
	local panel = ns.FarmPanel and ns.FarmPanel.Frame()
	return W + ((panel and panel:IsShown()) and ((ns.FarmPanel.W or 0) + (ns.FarmPanel.GAP or 0)) or 0)
end

-- PanelSlots: no room any more for the window (a Blizzard panel opened). The side panel gives way first - its Hidden
-- asks for a new layout, where the window alone may still fit; the window closes only when the panel is shut.
function Win.SlotClose()
	local panel = ns.FarmPanel and ns.FarmPanel.Frame()
	if panel and panel:IsShown() then ns.FarmPanel.Close(false) elseif frame then frame:Hide() end
end

local function Build()
	if frame then return frame end
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIFarming", UIParent, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then
		f = CreateFrame("Frame", "SpookieUIFarming", UIParent)
		f.bg = f:CreateTexture(nil, "BACKGROUND")
		f.bg:SetAllPoints()
		f.bg:SetColorTexture(0.06, 0.05, 0.04, 0.97)
	elseif ButtonFrameTemplate_HidePortrait then
		pcall(ButtonFrameTemplate_HidePortrait, f)
	end
	frame = f
	f:SetSize(W, H)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:Hide()
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		View().point = { point, relPoint, math.floor((tonumber(x) or 0) + 0.5), math.floor((tonumber(y) or 0) + 0.5) }
	end))
	if f.SetTitle then pcall(f.SetTitle, f, "Farming") end
	-- Its X hides it itself (LibraryBooks.lua: Blizzard's close goes through HideUIPanel).
	if f.CloseButton then f.CloseButton:SetScript("OnClick", Guard(function() f:Hide() end)) end
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIFarming") end
	if f.Inset then
		f.Inset:ClearAllPoints()
		f.Inset:SetPoint("TOPLEFT", 4, -INSET_TOP)
		f.Inset:SetPoint("BOTTOMRIGHT", -6, INSET_FOOT)
	end
	-- Everything of ours above the template's inset; its border at the window's own level (Style.SinkBorder).
	local content = CreateFrame("Frame", nil, f)
	content:SetAllPoints(f)
	content:SetFrameLevel(f:GetFrameLevel() + 5)
	f.content = content
	Sink()
	-- The strip.
	local search = CreateFrame("EditBox", nil, content, "SearchBoxTemplate")
	search:SetSize(200, 20)
	search:SetPoint("TOPLEFT", f, "TOPLEFT", 18 + 4, -32) -- the template's left cap hangs 4 out
	search:SetAutoFocus(false)
	f.search = search
	local SearchSoon = ns.Debounce(SEARCH_DELAY, Guard(function() Fill() end), true)
	-- (typed, cleared with the box's x, or a suggestion put in: the list follows a moment later)
	search:HookScript("OnTextChanged", Guard(function()
		ShowSuggest()
		SearchSoon()
	end))
	-- (a moment later: a click on a suggestion takes the focus first)
	search:HookScript("OnEditFocusLost", function() if C_Timer and C_Timer.After then C_Timer.After(0.3, HideSuggest) else HideSuggest() end end)
	search:SetScript("OnEnterPressed", Guard(function(self)
		if f.suggest:IsShown() and f.suggest.first then PickSuggest(f.suggest.first) else self:ClearFocus() end
	end))
	search:SetScript("OnEscapePressed", function(self)
		if (Plain(self:GetText(), "string") or "") ~= "" then self:SetText("") else self:ClearFocus() end
	end)
	local okDrop, drop = pcall(CreateFrame, "Frame", nil, content, "TooltipBackdropTemplate")
	if not okDrop then drop = CreateFrame("Frame", nil, content) end
	drop:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -6, 0)
	drop:SetFrameStrata("DIALOG")
	drop:Hide()
	f.suggest = drop
	f.onlyCheck = NewCheck(content, "Only what I can do", 18 + 200 + 16, "only", function(self)
		View().only = self:GetChecked() and true or false
		Fill()
	end)
	f.dungeonCheck = NewCheck(content, "Show dungeons", 18 + 200 + 16 + 24 + f.onlyCheck.labelWidth + 16, "dungeons", function(self)
		View().dungeons = self:GetChecked() and true or false
		Fill()
	end)
	f.radioPlace = NewRadio(content, "By place", "place")
	f.radioItem = NewRadio(content, "By item", "item")
	-- The list in the inset.
	local inset = f.Inset or content
	local heads = CreateFrame("Frame", nil, content)
	heads:SetPoint("TOPLEFT", inset, "TOPLEFT", LIST_X, -HEAD_Y)
	heads:SetSize(RW, 19)
	f.heads = heads
	list = CreateFrame("Frame", nil, content, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", inset, "TOPLEFT", LIST_X, -LIST_Y)
	list:SetPoint("BOTTOMLEFT", inset, "BOTTOMLEFT", LIST_X, 6)
	list:SetWidth(RW)
	scrollBar = CreateFrame("EventFrame", nil, content, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
	scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 6, 0)
	view = CreateScrollBoxListLinearView()
	view:SetElementExtentCalculator(function(_, elem) return type(elem) == "table" and elem.h or ROW1 end)
	view:SetElementInitializer("Button", Guard(InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, scrollBar, view)
	f.list = list
	-- The select bar: in the scroll target, so it scrolls with the rows; over them (its own level), never the mouse's.
	local target = list.GetScrollTarget and list:GetScrollTarget() or list.ScrollTarget
	if type(target) == "table" and target.CreateTexture then
		local bar = CreateFrame("Frame", nil, target)
		bar:SetFrameLevel((Plain(target:GetFrameLevel(), "number") or 1) + 20)
		bar:EnableMouse(false)
		bar.art = bar:CreateTexture(nil, "OVERLAY")
		bar.art:SetAllPoints()
		if not (ns.Hook and ns.Hook.Look and ns.Hook.Look(bar.art, "auctionhouse-ui-row-select")) then bar.art:SetColorTexture(0.2, 0.4, 1, 0.3) end
		bar.art:SetBlendMode("ADD")
		bar:SetAlpha(0.8)
		bar:Hide()
		f.selectBar = bar
	end
	-- The empty state (centred in the inset): an icon, a line.
	f.emptyIcon = content:CreateTexture(nil, "ARTWORK")
	f.emptyIcon:SetSize(36, 36)
	f.emptyIcon:SetPoint("CENTER", inset, "CENTER", 0, 16)
	f.emptyIcon:SetAlpha(0.6)
	f.empty = content:CreateFontString(nil, "OVERLAY", "GameFontDisableMed3")
	f.empty:SetPoint("TOP", f.emptyIcon, "BOTTOM", 0, -8)
	f.empty:SetWidth(W - 40)
	f.empty:SetJustifyH("CENTER")
	f.empty:SetWordWrap(true)
	-- The foot.
	local session = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	session:SetSize(128, 22)
	session:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 6, 4)
	session:SetText("Start farming")
	session:SetScript("OnClick", Guard(function()
		local R = ns.FarmRecorder
		if R.Running() then R.Stop() else R.Start(SessionKind()) end
		UpdateFoot()
		if ns.FarmTracker then ns.FarmTracker.Refresh(true) end
	end))
	f.sessionButton = session
	local map = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	map:SetSize(128, 22)
	map:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 4)
	map:SetText("Show on map")
	map:SetEnabled(false) -- (on while a row with a zone is chosen: Panel.lua)
	f.mapButton = map
	-- The tabs at the foot.
	f.tabButtons = {}
	for i, tab in ipairs(L.TABS) do
		local b = CreateFrame("Button", "SpookieUIFarmingTab" .. i, f, "PanelTabButtonTemplate")
		b:SetID(i)
		b:SetText(TAB_LABEL[tab])
		if i == 1 then b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 11, 2) else b:SetPoint("TOPLEFT", f.tabButtons[i - 1], "TOPRIGHT", 3, 0) end
		if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 0, nil, 70) end
		b:SetScript("OnClick", Guard(function(self)
			if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
			SetTab(L.TABS[self:GetID()])
		end))
		f.tabButtons[i] = b
	end
	f.numTabs = #L.TABS
	f.Tabs = f.tabButtons
	-- Names that load, prices after a scan, the end of combat (the data loads only out of it).
	itemEvents = CreateFrame("Frame")
	RefillSoon = ns.Debounce(REFILL_DELAY, Guard(function()
		if not (frame and frame:IsShown()) or refills >= MAX_REFILLS then return end
		refills = refills + 1
		Fill(true)
	end))
	itemEvents:SetScript("OnEvent", Guard(function(_, event, itemID)
		if event == "GET_ITEM_INFO_RECEIVED" then
			L.Arrived(Plain(itemID, "number"))
			RefillSoon()
		elseif event == "PLAYER_REGEN_ENABLED" then
			itemEvents:UnregisterEvent("PLAYER_REGEN_ENABLED")
			if frame:IsShown() then Fill() end
		end
	end))
	local S = ns.AuctionScan
	if S and type(S.onDone) == "table" then
		S.onDone[#S.onDone + 1] = function() if frame and frame:IsShown() then Fill(true) end end
	end
	f:SetScript("OnShow", Guard(function()
		Sink()
		refills = 0
		local v = View()
		f.onlyCheck:SetChecked(v.only)
		f.dungeonCheck:SetChecked(v.dungeons)
		for i, t in ipairs(L.TABS) do
			if t == v.tab and PanelTemplates_SetTab then pcall(PanelTemplates_SetTab, f, i) end
		end
		Fill()
	end))
	f:SetScript("OnHide", Guard(function()
		itemEvents:UnregisterAllEvents()
		HideSuggest()
		if GameTooltip:IsOwned(f) then GameTooltip:Hide() end
	end))
	-- A panel beside Blizzard's (UI/PanelSlots.lua) until dragged (after the window's own OnShow / OnHide).
	if ns.PanelSlots and ns.PanelSlots.Add then
		ns.PanelSlots.Add(f, {
			key = "farming",
			-- (with the side panel open the window takes its width too: Panel.lua asks for a new layout on open and close)
			width = Win.SlotWidth,
			-- No room any more: the side panel gives way first (its Hidden asks for a new layout, where the window alone
			-- may still fit); the window closes only when the panel is already shut.
			close = Win.SlotClose,
			managed = function() local p = View().point return not (type(p) == "table" and p[1]) end,
			forget = function() View().point = false end,
		})
	end
	return f
end

local function Place()
	if ns.PanelSlots and ns.PanelSlots.Place and ns.PanelSlots.Place(frame) then return end
	local p = View().point
	frame:ClearAllPoints()
	if type(p) == "table" and ns.POINT_NAMES and ns.POINT_NAMES[p[1]] and ns.POINT_NAMES[p[2]] then
		frame:SetPoint(p[1], UIParent, p[2], tonumber(p[3]) or 0, tonumber(p[4]) or 0)
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	end
end

--------------------------------------------------------------------------------
-- Fill
--------------------------------------------------------------------------------

local function ShowEmpty(text, icon)
	frame.empty:SetText(text or "")
	frame.empty:SetShown(text ~= nil)
	if icon then frame.emptyIcon:SetTexture(icon) end
	frame.emptyIcon:SetShown(text ~= nil and icon ~= nil)
end

function Fill(keepScroll)
	if not frame then return end
	-- (keepScroll: a refill for data that came in; anything else is the player asking, and names may come in again)
	if keepScroll ~= true then refills = 0 end
	wipe(widths)
	local v = View()
	if Win.onFill then Win.onFill(v.tab) end
	PlaceRadios()
	frame.onlyCheck:SetShown(v.tab ~= "history")
	frame.dungeonCheck:SetShown(v.tab ~= "history")
	frame.mapButton:SetShown(v.tab ~= "history" and ns.FarmPanel ~= nil and ns.FarmPanel.ShowOnMap())
	UpdateFoot()
	if v.tab == "history" then
		result, layoutKey, fitted = { rows = {} }, "hist", {}
		DrawHeads()
		view:SetDataProvider(CreateDataProvider({}))
		if Win.history and Win.history.Draw then
			ShowEmpty(nil)
			Win.history.Draw(frame, frame.content)
		else
			ShowEmpty("Your farming sessions will be listed here.", L.ICON.time)
		end
		return
	end
	local loaded, why = L.Load()
	if not loaded then
		result, layoutKey, fitted = { rows = {} }, nil, {}
		DrawHeads()
		view:SetDataProvider(CreateDataProvider({}))
		ShowEmpty(L.WhyText(why) or "Farming data is not there", L.ICON.unknown)
		if why == "COMBAT" then itemEvents:RegisterEvent("PLAYER_REGEN_ENABLED") end
		return
	end
	L.missing = false
	result = L.Build(Win.Options())
	result.player = L.Deps().player()
	layoutKey = result.layout
	local layout = LAYOUTS[layoutKey]
	local s = sorts[layoutKey]
	if s and s.key then SortRows(result.rows, s.key, s.up) end
	fitted, result.dropped = Win.Fit(layout, result.rows, (s and s.key) or layout.sort)
	DrawHeads()
	local elems = {}
	local h = layout.lines == 2 and ROW2 or ROW1
	for i, row in ipairs(result.rows) do elems[i] = { row = row, lines = layout.lines, h = h, index = i } end
	local keep = keepScroll == true and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil
	view:SetDataProvider(CreateDataProvider(elems), keep)
	if result.empty then ShowEmpty(result.empty.text, result.empty.icon) else ShowEmpty(nil) end
	SelectBar()
	if L.missing then itemEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED") else itemEvents:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
end
Win.Fill = function(...) if frame then Fill(...) end end

--------------------------------------------------------------------------------
-- Open / close
--------------------------------------------------------------------------------

function Win.Open(tab)
	if not ns.FarmRecorder.Enabled() then
		ns.Print("Farming is off. Turn it on in /spookie > Guides & tools > Farming.")
		return
	end
	Build()
	if frame:IsShown() then
		if tab and TAB_LABEL[tab] then SetTab(tab) else Fill() end
		return
	end
	if tab and TAB_LABEL[tab] then View().tab = tab end
	Place()
	frame:Show()
end

function Win.Toggle()
	if frame and frame:IsShown() then frame:Hide() else Win.Open() end
end

function Win.Close() if frame then frame:Hide() end end
function Win.Frame() return frame end
-- docs/harness/farmingui.lua
function Win.State() return { result = result, layout = layoutKey, fitted = fitted, selected = selected, sorts = sorts, view = view, list = list } end

ns.Slash.Register("farm", function(rest)
	local word = strtrim((rest or ""):lower())
	local tab
	for key, label in pairs(TAB_LABEL) do if label:lower() == word or key == word then tab = key end end
	Guard(Win.Open)(tab)
end, "the Farming window: where to farm a material and your gold per hour", "[tab]")
