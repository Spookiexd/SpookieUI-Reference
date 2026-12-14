-- Farming's History tab (wave 3 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md v4
-- "History", stills farming-2026-11-20-{history,history-detail,history-delete}.png, the mockup's HIST rows and
-- sessionDetail in docs/mockups/farming-2026-11-20/app.js). Drawn by the Farming window when its History tab fills
-- (Window.lua: Win.history.Draw(window, content)) in a list of our own over the window's (empty) one, hidden again by
-- any other tab's fill (Win.onFill, Panel.lua): the same Auction House heads and row art, two-line rows (36):
--   Session  line 1: when · place ("Today 21:14 · Mount Hyjal"; a day block: its day, no time) and, for an entry far
--            off the place's others, an "Unusual?" tag (Model.lua M.Unusual; its tooltip: this session against your
--            usual here, and that it still counts); line 2: the first two items (the most worth first, no greys) as
--            icon + name + count - one when two do not fit (never cut)
--   Kind     icon + word: the session's kind (Recorder.lua R.SessionKind), "Loot" for a day block (loot outside
--            sessions: one block per place and day)
--   Time, Kills, Gold/hr (the session's own, Model.lua M.RecordGoldPerHour; "-" for a day block or under a minute)
--   Count    a check: off, the entry changes no number anywhere (Recorder.lua R.SetCount); its row dimmed, the check not
-- Newest first. The window's search box filters by place, item or kind. Columns at the mockup's places when the text
-- fits, else each number column at its text's width from the right; nothing is cut.
-- A click on a row opens the side panel (Panel.lua) with the entry: facts (place, date, time, paused, the counts with
-- their icons, gold/hr), Loot (icon + name, Count, its pace "117/hr", Value; then Money, Grey items, Total; lines that
-- do not fit fold into "N more items" with a tooltip), the Unusual? note with your usual here; the bar: Count and
-- Delete. Delete asks in the bar itself - "Delete this session?" with Delete first and drawn as the main answer, then
-- Keep (UI/Widgets.lua Widgets.Answers, the panel look) - never a StaticPopup (memory: an addon-shown StaticPopup
-- taints Blizzard's dialog list).
-- Motion: the select bar slides 140 ms as the window's (spec "Motion"); nothing else moves in the list.
-- Cost: nothing at login (this file only sets the window's hook); built at the first History fill; the recorder's
-- change callback redraws it only while it shows; names that load are listened for only while a name is missing.
local _, ns = ...

local H = {}
ns.FarmHistory = H

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, T = ns.FarmLists, ns.FarmTip

local ROW_H = 36
local LIST_X, HEAD_Y, LIST_Y = 6, 4, 25
local COL_GAP = 10
local DIM = 0.45
local SLIDE = 0.14
local MAX_REFILLS, REFILL_DELAY = 10, 0.3
local FONT = { line1 = "GameFontHighlightMedium", line2 = "GameFontHighlight", num = "GameFontHighlightMedium", head = "GameFontHighlightSmall",
	tag = "GameFontDisableSmall", fact = "GameFontHighlightMedium", small = "GameFontDisableSmall", section = "GameFontNormal", bar = "GameFontNormal" }
H.FONT = FONT
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local GREY_ICON = "Interface\\Icons\\INV_Misc_Bag_10"

-- A kind letter's word and icon (the window's tab words; a day block is "Loot").
local KIND = {
	d = { "Mobs", L.ICON.kills }, s = { "Skinning", L.ICON.skins }, h = { "Herbalism", L.ICON.herbs }, m = { "Mining", L.ICON.ore },
	f = { "Fishing", L.ICON.casts }, p = { "Fishing", L.ICON.casts }, k = { "Pick Pocket", L.ICON.loot }, o = { "Chests", L.ICON.chest },
}
local LOOT_KIND = { "Loot", L.ICON.loot }
-- The counts the detail lists, in this order (a pool's catch counts with fishing).
local COUNTS = { { "d", "Kills", L.ICON.kills }, { "s", "Skinned", L.ICON.skins }, { "h", "Herbs", L.ICON.herbs }, { "m", "Nodes", L.ICON.ore },
	{ "f", "Catches", L.ICON.casts }, { "k", "Picked", L.ICON.loot }, { "o", "Chests", L.ICON.chest } }

-- The columns (x, w in the window's 704-wide row; the mockup's COLS.hist, Kind and Time 2 narrower so every column
-- stands 10 apart as the window's).
local COLS = {
	{ key = "session", x = 8, w = 284, align = "l", head = "Session" },
	{ key = "kind", x = 304, w = 84, align = "l", head = "Kind" },
	{ key = "time", x = 398, w = 60, align = "r", head = "Time" },
	{ key = "kills", x = 468, w = 58, align = "r", head = T.Icon(L.ICON.kills, 14) .. " Kills" },
	{ key = "gold", x = 536, w = 74, align = "r", head = T.Icon(L.ICON.gold, 14) .. " Gold/hr" },
	{ key = "count", x = 622, w = 70, align = "c", head = "Count" },
}

--------------------------------------------------------------------------------
-- The rows (no frames: docs/harness/farmingpanel.lua reads them)
--------------------------------------------------------------------------------

local function Today() return ns.FarmRecorder.Today() end

-- "Today" or "18 Nov" for a server time.
local function DayOf(t)
	local stamp = tonumber(date("%Y%m%d", t))
	if stamp == Today() then return "Today" end
	return ("%d %s"):format(stamp % 100, MONTHS[math.floor(stamp / 100) % 100] or "?")
end

-- When an entry was: a session's day and start ("Today 21:14", "18 Nov 19:02"), a day block's day.
function H.When(rec)
	if rec.start then return DayOf(rec.start) .. date(" %H:%M", rec.start) end
	local day = tonumber(rec.day) or 0
	if day == Today() then return "Today" end
	return ("%d %s"):format(day % 100, MONTHS[math.floor(day / 100) % 100] or "?")
end

-- A place key's name: a zone (its map's name), a dungeon ("i<instance>"), or "Unknown place".
function H.PlaceName(place)
	place = tostring(place or "?")
	local id = tonumber(place)
	if id then return L.Deps().zone(id) or ("Zone " .. id) end
	local inst = tonumber(place:match("^i(%d+)$") or "")
	if inst then
		local FD = ns.FarmData
		local known = FD.Loaded() and FD.Instance(inst)
		if known then return known.name end
		local name = Plain(ns.Call(GetRealZoneText, inst), "string")
		if name and name ~= "" then return name end
		return "Dungeon"
	end
	return "Unknown place"
end

-- An entry's kind: { word, icon }.
function H.Kind(rec)
	if not rec.start then return LOOT_KIND end
	local kind = ns.FarmRecorder.SessionKind(rec)
	return KIND[kind or ""] or LOOT_KIND
end

-- An entry's numbers: { rec, id, session, when, place, placeName, kind, items = { { item, count, worth } } (no greys,
-- most worth first), seconds, kills, gold, count, unusual, info, sums }.
function H.Row(rec, now)
	local R, M = ns.FarmRecorder, ns.FarmModel
	local place = M.MainPlace(rec)
	local sums = ns.FarmTracker.Sums(rec)
	local items = {}
	for id, n in pairs(rec.items or {}) do
		if sums.quality[id] ~= 0 then items[#items + 1] = { item = id, count = n, worth = (sums.each[id] or 0) * n } end
	end
	table.sort(items, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		if a.count ~= b.count then return a.count > b.count end
		return a.item < b.item
	end)
	local row = { rec = rec, id = rec.id, session = rec.start ~= nil, when = H.When(rec), day = rec.start and DayOf(rec.start) or H.When(rec),
		place = place, placeName = H.PlaceName(place),
		kind = H.Kind(rec), items = items, kills = (rec.tries or {}).d or 0, count = rec.count ~= false, sums = sums }
	if row.session then
		row.seconds = R.ActiveSeconds(rec, now)
		row.gold = M.RecordGoldPerHour(rec, nil, now)
		local unusual, info = M.Unusual(rec, nil, nil, now)
		row.unusual, row.info = unusual == true, info
	end
	row.t = rec.start or rec.lastAt or 0
	return row
end

-- Every entry, newest first, those the search keeps (place, an item's name, the kind's word).
function H.Rows(query, now)
	local R = ns.FarmRecorder
	local q = strtrim(query or ""):lower()
	local deps = L.Deps()
	local out = {}
	for _, records in ipairs({ R.Sessions(), R.Days() }) do
		for _, rec in ipairs(records) do
			local row = H.Row(rec, now)
			local keep = q == ""
			if not keep then
				keep = row.placeName:lower():find(q, 1, true) ~= nil or row.kind[1]:lower():find(q, 1, true) ~= nil
				if not keep then
					for id in pairs(rec.items or {}) do
						local name = deps.item(id)
						if name and name:lower():find(q, 1, true) then keep = true break end
					end
				end
			end
			if keep then out[#out + 1] = row end
		end
	end
	table.sort(out, function(a, b)
		if a.t ~= b.t then return a.t > b.t end
		return a.id > b.id
	end)
	return out
end

-- "13-17[g]": a range of gold an hour, both ends in the bigger end's coin.
local function MoneyRange(lo, hi)
	lo, hi = math.max(0, lo or 0), math.max(0, hi or 0)
	local unit, coin = 1, T.COIN.copper
	if hi >= 9950 then unit, coin = 10000, T.COIN.gold elseif hi >= 99.5 then unit, coin = 100, T.COIN.silver end
	local a, b = math.floor(lo / unit + 0.5), math.floor(hi / unit + 0.5)
	-- (one number when both ends round alike: "8[g]", never "8-8")
	if a == b then return a .. coin end
	return ("%d-%d"):format(a, b) .. coin
end

-- A row's cells: line 1, line 2 (for a width: two items, else one), kind, time, kills, gold.
local function ItemPair(it, deps)
	local name, icon = deps.item(it.item)
	return T.Icon(icon, 15) .. " " .. (name or ("Item " .. it.item)) .. " " .. T.Grey(tostring(it.count))
end
-- (short: the day without the clock - the last resort for a place name too long for the column)
function H.Line1(row, short) return (short and row.day or row.when) .. T.Grey(" \194\183 " .. row.placeName) end
function H.Line2(row, width, measure)
	local deps = L.Deps()
	local one = row.items[1] and ItemPair(row.items[1], deps) or T.Grey("Nothing looted")
	if not row.items[2] then return one end
	local two = one .. "     " .. ItemPair(row.items[2], deps)
	if not width or measure(two, FONT.line2) <= width then return two end
	return one
end
-- The Session cell in a width: line 1 (without its clock as the last resort), where the Unusual? tag goes (1: after
-- line 1; 2: after line 2, which then keeps one item; nil: none), line 2. Returns line1, its width, the tag's line,
-- line2. (Measure: the list's own, set below.)
local Measure
function H.SessionCell(row, width)
	local tag = Measure("Unusual?", FONT.tag) + 8 + 6
	for _, short in ipairs({ false, true }) do
		local l1 = H.Line1(row, short)
		local w1 = Measure(l1, FONT.line1) + 2
		if not row.unusual then
			if w1 <= width or short then return l1, w1, nil, H.Line2(row, width, Measure) end
		elseif w1 + tag <= width then
			return l1, w1, 1, H.Line2(row, width, Measure)
		else
			local l2 = H.Line2(row, width - tag, Measure)
			if (w1 <= width and Measure(l2, FONT.line2) + 2 + tag <= width) or short then return l1, w1, 2, l2 end
		end
	end
end
function H.KindText(row) return T.Icon(row.kind[2], 15) .. " " .. row.kind[1] end
function H.TimeText(row) return row.session and T.Clock(row.seconds) or T.Grey("-") end
function H.KillsText(row) return row.kills > 0 and tostring(row.kills) or T.Grey("-") end
function H.GoldText(row) return row.gold and T.MoneyWhole(row.gold) or T.Grey("-") end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local function UnusualTip(owner, row)
	local info = row.info or {}
	return T.Show(owner, "ANCHOR_RIGHT", { title = "Unusual?", sections = { { head = T.Icon(L.ICON.gold, 16) .. " Gold/hr", rows = {
		{ "This session", T.MoneyWhole(info.value) },
		{ "Your usual here", MoneyRange(info.q1, info.q3) },
	} } }, foot = row.count and "Still counted. Untick Count if it was not normal play." or "Not counted." })
end

local function CountTip(owner)
	return T.Show(owner, "ANCHOR_RIGHT", { title = "Count", sub = "Off: this entry changes no number" })
end

local HEAD_TIPS = {
	gold = function() return { title = "Gold/hr", sections = { { head = "Counts", rows = { { "Items", "AH price - 5%" }, { "Grey items", "vendor price" }, { "Money", "from corpses" } } } } } end,
	count = function() return { title = "Count", sub = "Off: this entry changes no number" } end,
	kind = function() return { title = "Kind", sub = "What the session was for; Loot: loot outside sessions" } end,
}

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local box, heads, list, scrollBar, view, selectBar
local rows -- the shown rows
local fitted
local selected -- the chosen entry's id
local refills = 0
local names, RefillSoon
local win

local measurers = {}
function Measure(text, font)
	local fs = measurers[font]
	if not fs then
		fs = box:CreateFontString(nil, "OVERLAY", font)
		fs:Hide()
		measurers[font] = fs
	end
	fs:SetText(text or "")
	return math.ceil(Plain(fs:GetUnboundedStringWidth(), "number") or 0)
end
H.Measure = function(text, font) if box then return Measure(text, font) end return 0 end

-- The columns fitted to the rows: the mockup's places when Session's text fits; else the number columns at their
-- text's width from the right (Count stays), Session takes the rest. Line 2 gives up its second item before that.
function H.Fit(list_)
	local cols = {}
	for i, c in ipairs(COLS) do local copy = {} for k, v in pairs(c) do copy[k] = v end cols[i] = copy end
	local need = {}
	for i, c in ipairs(cols) do need[i] = Measure(c.head, FONT.head) + 4 end
	local tag = Measure("Unusual?", FONT.tag) + 8 + 6
	for _, row in ipairs(list_) do
		-- (the least the cell needs: line 2 with one item; the tag on line 1, or on line 2 when that is less)
		local w1, w2 = Measure(H.Line1(row), FONT.line1) + 2, Measure(H.Line2(row, 1, Measure), FONT.line2) + 2
		local n = math.max(w1, w2)
		if row.unusual then n = math.min(math.max(w1 + tag, w2), math.max(w1, w2 + tag)) end
		need[1] = math.max(need[1], n)
		need[2] = math.max(need[2], Measure(H.KindText(row), FONT.num))
		need[3] = math.max(need[3], Measure(H.TimeText(row), FONT.num))
		need[4] = math.max(need[4], Measure(H.KillsText(row), FONT.num))
		need[5] = math.max(need[5], Measure(H.GoldText(row), FONT.num))
	end
	need[6] = math.max(need[6], 24)
	local fits = need[1] <= cols[2].x - COL_GAP - cols[1].x
	for i = 2, 5 do if need[i] > cols[i].w then fits = false end end
	if fits then return cols end
	-- From the right: Count at its head's width at the right end, each number column left of the next at its text's
	-- width.
	local countRight = cols[6].x + cols[6].w
	cols[6].w = need[6]
	cols[6].x = countRight - need[6]
	local right = cols[6].x
	for i = 5, 2, -1 do
		cols[i].x, cols[i].w = right - COL_GAP - need[i], need[i]
		right = cols[i].x
	end
	cols[1].w = right - COL_GAP - cols[1].x
	return cols
end

local function SelectBar(animate)
	if not selectBar then return end
	local index
	for i, row in ipairs(rows or {}) do if row.id == selected then index = i break end end
	if not index then selectBar:Hide() selectBar.y = nil return end
	local y = (index - 1) * ROW_H
	local from = selectBar:IsShown() and selectBar.y or nil
	selectBar.y = y
	selectBar:SetHeight(ROW_H)
	selectBar:Show()
	if animate and from and from ~= y and ns.Hook and ns.Hook.Animate then
		ns.Hook.Animate(selectBar, "slide", SLIDE, 0, function(p)
			selectBar:ClearAllPoints()
			selectBar:SetPoint("TOPLEFT", 0, -(from + (y - from) * p))
			selectBar:SetPoint("RIGHT")
		end, nil, nil, true)
	else
		selectBar:ClearAllPoints()
		selectBar:SetPoint("TOPLEFT", 0, -y)
		selectBar:SetPoint("RIGHT")
	end
end

local ShowDetail -- below

local function RowClick(self)
	local row = self.row
	if not row then return end
	selected = row.id
	SelectBar(true)
	ShowDetail(row.rec)
end

local function CountClick(self)
	local row = self:GetParent().row
	if not row then return end
	-- (the recorder's OnChange redraws the list and the panel)
	ns.FarmRecorder.SetCount(row.id, self:GetChecked() and true or false)
end

local function Widgets(button)
	if button.line1 then return end
	button:SetHeight(ROW_H)
	button.stripe = button:CreateTexture(nil, "BACKGROUND")
	button.stripe:SetAllPoints()
	local Hook = ns.Hook
	if not (Hook and Hook.Look and Hook.Look(button.stripe, "auctionhouse-rowstripe-1")) then button.stripe:SetColorTexture(1, 1, 1, 0.03) end
	button.hl = button:CreateTexture(nil, "HIGHLIGHT")
	button.hl:SetAllPoints()
	if not (Hook and Hook.Look and Hook.Look(button.hl, "auctionhouse-ui-row-highlight")) then button.hl:SetColorTexture(1, 1, 1, 0.08) end
	button.hl:SetBlendMode("ADD")
	local function FS(font, justify)
		local fs = button:CreateFontString(nil, "OVERLAY", font)
		fs:SetWordWrap(false)
		fs:SetJustifyH(justify or "LEFT")
		return fs
	end
	button.line1, button.line2 = FS(FONT.line1), FS(FONT.line2)
	button.kind, button.time, button.kills, button.gold = FS(FONT.num), FS(FONT.num, "RIGHT"), FS(FONT.num, "RIGHT"), FS(FONT.num, "RIGHT")
	-- The Unusual? tag: a thin frame around a small word; its tooltip says why.
	local tag = CreateFrame("Button", nil, button)
	tag:SetHeight(16)
	tag.text = tag:CreateFontString(nil, "OVERLAY", FONT.tag)
	tag.text:SetPoint("CENTER", 0, 0)
	tag.text:SetWordWrap(false)
	tag.text:SetText("Unusual?")
	local edge = ns.Style.Border(tag, "line", "OVERLAY")
	edge:SetRGBA(1, 1, 1, 0.28)
	tag:SetScript("OnEnter", Guard(function(self) UnusualTip(self, self:GetParent().row) end))
	tag:SetScript("OnLeave", function(self) T.Hide(self) end)
	tag:SetScript("OnClick", Guard(function(self) RowClick(self:GetParent()) end))
	button.tag = tag
	local ok, check = pcall(CreateFrame, "CheckButton", nil, button, "UICheckButtonTemplate")
	if not ok then check = CreateFrame("CheckButton", nil, button) end
	check:SetSize(24, 24)
	if check.Text and check.Text.SetText then check.Text:SetText("") end
	check:SetScript("OnClick", Guard(CountClick))
	check:SetScript("OnEnter", Guard(function(self) CountTip(self) end))
	check:SetScript("OnLeave", function(self) T.Hide(self) end)
	button.check = check
	button:SetScript("OnClick", Guard(RowClick))
end

local function Cell(fs, button, text, c, y)
	fs:SetText(text or "")
	fs:SetWidth(c.w)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", button, "TOPLEFT", c.x, y)
	fs:Show()
end

function H.InitRow(button, elem)
	Widgets(button)
	local row = elem.row
	button.row = row
	button:SetHeight(ROW_H)
	button.stripe:SetShown(elem.index % 2 == 1)
	local cols = fitted or COLS
	local c1 = cols[1]
	-- Lines 1 and 2 as wide as their text; the tag after line 1, or after line 2 when line 1 has no room for it.
	local line1, w1, tagOn, line2 = H.SessionCell(row, c1.w)
	button.line1:SetText(line1)
	button.line1:SetWidth(w1)
	button.line1:ClearAllPoints()
	button.line1:SetPoint("TOPLEFT", button, "TOPLEFT", c1.x, -3)
	button.line1:Show()
	local w2 = Measure(line2, FONT.line2) + 2
	button.line2:SetText(line2)
	button.line2:SetWidth(w2)
	button.line2:ClearAllPoints()
	button.line2:SetPoint("TOPLEFT", button, "TOPLEFT", c1.x, -19)
	button.line2:Show()
	button.tag:SetShown(tagOn ~= nil)
	if tagOn then
		button.tag:SetWidth(Measure("Unusual?", FONT.tag) + 8)
		button.tag:ClearAllPoints()
		button.tag:SetPoint("TOPLEFT", button, "TOPLEFT", c1.x + (tagOn == 1 and w1 or w2) + 6, tagOn == 1 and -3 or -18)
	end
	Cell(button.kind, button, H.KindText(row), cols[2], -10)
	Cell(button.time, button, H.TimeText(row), cols[3], -10)
	Cell(button.kills, button, H.KillsText(row), cols[4], -10)
	Cell(button.gold, button, H.GoldText(row), cols[5], -10)
	local cc = cols[6]
	button.check:ClearAllPoints()
	button.check:SetPoint("TOPLEFT", button, "TOPLEFT", cc.x + math.floor((cc.w - 24) / 2), -6)
	button.check:SetChecked(row.count)
	-- Excluded: dimmed, but its check.
	local a = row.count and 1 or DIM
	for _, part in ipairs({ button.line1, button.line2, button.kind, button.time, button.kills, button.gold, button.tag }) do part:SetAlpha(a) end
	button.check:SetAlpha(1)
	button:SetAlpha(1)
end

local function DrawHeads()
	heads.buttons = heads.buttons or {}
	for i, c in ipairs(fitted) do
		local b = heads.buttons[i]
		if not b then
			local ok, made = pcall(CreateFrame, "Button", nil, heads, "ColumnDisplayButtonShortTemplate")
			b = ok and made or CreateFrame("Button", nil, heads)
			b:SetHeight(19)
			b.label = b:CreateFontString(nil, "OVERLAY", FONT.head)
			b.label:SetWordWrap(false)
			b:SetScript("OnEnter", Guard(function(self)
				local tip = HEAD_TIPS[self.key]
				if tip then T.Show(self, "ANCHOR_RIGHT", tip()) end
			end))
			b:SetScript("OnLeave", function(self) T.Hide(self) end)
			heads.buttons[i] = b
		end
		b.key = c.key
		local cellX = i == 1 and 0 or c.x - 6
		local cellRight = fitted[i + 1] and (fitted[i + 1].x - 6) or ns.FarmWindow.RW
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", heads, "TOPLEFT", cellX, 0)
		b:SetWidth(cellRight - cellX)
		local w = Measure(c.head, FONT.head) + 4
		b.label:SetText(c.head)
		b.label:SetWidth(w)
		b.label:ClearAllPoints()
		local lx = (c.align == "r" and (c.x + c.w - w) or c.align == "c" and (c.x + math.floor((c.w - w) / 2)) or c.x) - cellX
		b.label:SetPoint("LEFT", b, "LEFT", lx, 0)
		b:Show()
	end
end

local function ShowEmpty(text)
	if not win then return end
	if win.empty then
		win.empty:SetText(text or "")
		win.empty:SetShown(text ~= nil)
	end
	if win.emptyIcon then
		win.emptyIcon:SetTexture(L.ICON.time)
		win.emptyIcon:SetShown(text ~= nil)
	end
end

local function Unlisten() if names then names:UnregisterAllEvents() end end

-- Fills the list again (keepScroll: where it was).
function H.Refill(keepScroll)
	if not (box and box:IsShown()) then return end
	local query = (ns.FarmWindow.Options() or {}).search or ""
	local was = L.missing
	L.missing = false
	rows = H.Rows(query)
	fitted = H.Fit(rows)
	DrawHeads()
	local elems = {}
	for i, row in ipairs(rows) do elems[i] = { row = row, h = ROW_H, index = i } end
	local keep = keepScroll == true and ScrollBoxConstants and ScrollBoxConstants.RetainScrollPosition or nil
	view:SetDataProvider(CreateDataProvider(elems), keep)
	local missing = L.missing
	L.missing = was or missing
	if #rows == 0 then
		local q = strtrim(query)
		local any = #ns.FarmRecorder.Sessions() + #ns.FarmRecorder.Days() > 0
		ShowEmpty((any and q ~= "") and ('No session at "%s"'):format(q) or "Your farming sessions will be listed here.")
	else
		ShowEmpty(nil)
	end
	-- the chosen entry gone (deleted, or the search left it out): no bar
	SelectBar(false)
	if missing and refills < MAX_REFILLS then names:RegisterEvent("GET_ITEM_INFO_RECEIVED") else Unlisten() end
end

function H.Hide()
	if box then box:Hide() end
	selected = nil
	if selectBar then selectBar:Hide() selectBar.y = nil end
end

local function Build(window, content)
	if box then return box end
	win = window
	box = CreateFrame("Frame", nil, content)
	box:SetAllPoints(content)
	box:SetFrameLevel(content:GetFrameLevel() + 2)
	local inset = window.Inset or content
	local RW = ns.FarmWindow.RW
	heads = CreateFrame("Frame", nil, box)
	heads:SetPoint("TOPLEFT", inset, "TOPLEFT", LIST_X, -HEAD_Y)
	heads:SetSize(RW, 19)
	list = CreateFrame("Frame", nil, box, "WowScrollBoxList")
	list:SetPoint("TOPLEFT", inset, "TOPLEFT", LIST_X, -LIST_Y)
	list:SetPoint("BOTTOMLEFT", inset, "BOTTOMLEFT", LIST_X, 6)
	list:SetWidth(RW)
	scrollBar = CreateFrame("EventFrame", nil, box, "MinimalScrollBar")
	scrollBar:SetPoint("TOPLEFT", list, "TOPRIGHT", 6, 0)
	scrollBar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 6, 0)
	view = CreateScrollBoxListLinearView()
	view:SetElementExtentCalculator(function() return ROW_H end)
	view:SetElementInitializer("Button", Guard(H.InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(list, scrollBar, view)
	local target = list.GetScrollTarget and list:GetScrollTarget() or list.ScrollTarget
	if type(target) == "table" and target.CreateTexture then
		selectBar = CreateFrame("Frame", nil, target)
		selectBar:SetFrameLevel((Plain(target:GetFrameLevel(), "number") or 1) + 20)
		selectBar:EnableMouse(false)
		selectBar.art = selectBar:CreateTexture(nil, "OVERLAY")
		selectBar.art:SetAllPoints()
		local Hook = ns.Hook
		if not (Hook and Hook.Look and Hook.Look(selectBar.art, "auctionhouse-ui-row-select")) then selectBar.art:SetColorTexture(0.2, 0.4, 1, 0.3) end
		selectBar.art:SetBlendMode("ADD")
		selectBar:SetAlpha(0.8)
		selectBar:Hide()
	end
	box.list, box.heads = list, heads
	window:HookScript("OnHide", Guard(function() Unlisten() end))
	box:SetScript("OnHide", Guard(function() Unlisten() if ns.FarmPanel.Mode() == "session" then ns.FarmPanel.Close(false) end end))
	-- Names that load while shown; the recorder's changes.
	names = CreateFrame("Frame")
	RefillSoon = ns.Debounce(REFILL_DELAY, Guard(function()
		if not (box:IsShown()) or refills >= MAX_REFILLS then return end
		refills = refills + 1
		H.Refill(true)
	end))
	names:SetScript("OnEvent", Guard(function(_, _, itemID)
		L.Arrived(Plain(itemID, "number"))
		RefillSoon()
	end))
	ns.FarmRecorder.OnChange(function() if box:IsShown() then Guard(H.Refill)(true) end end)
	return box
end

-- Window.lua's hook: the History tab fills.
function H.Draw(window, content)
	Build(window, content)
	ns.FarmPanel.HookWindow()
	refills = 0
	box:Show()
	H.Refill(false)
end

function H.State() return { rows = rows, fitted = fitted, selected = selected, box = box, list = list, heads = heads, selectBar = selectBar } end

--------------------------------------------------------------------------------
-- The detail (in the side panel)
--------------------------------------------------------------------------------

local P = ns.FarmPanel -- (Panel.lua loads before this file)
local DETAIL_TOP, FACT, LOOT_ROW, PAD = 32, 18, 22, 12

-- The bar: Count and Delete; while asking, the question and the answers (Delete first, Keep).
local function Bar(bar)
	if bar.check then return end
	local ok, check = pcall(CreateFrame, "CheckButton", nil, bar, "UICheckButtonTemplate")
	if not ok then check = CreateFrame("CheckButton", nil, bar) end
	check:SetSize(24, 24)
	check:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 2, 1)
	if check.Text and check.Text.SetText then check.Text:SetText("") end
	check.label = check:CreateFontString(nil, "OVERLAY", FONT.bar)
	check.label:SetPoint("LEFT", check, "RIGHT", 1, 0)
	check.label:SetWordWrap(false)
	check.label:SetText("Count")
	check:SetScript("OnClick", Guard(function(self)
		-- (the recorder's OnChange redraws the list and the panel)
		if bar.id then ns.FarmRecorder.SetCount(bar.id, self:GetChecked() and true or false) end
	end))
	check:SetScript("OnEnter", Guard(function(self) CountTip(self) end))
	check:SetScript("OnLeave", function(self) T.Hide(self) end)
	bar.check = check
	local delete = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
	delete:SetSize(90, 22)
	delete:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -2, 2)
	delete:SetText("Delete")
	delete:SetScript("OnClick", Guard(function() H.Ask(true) end))
	bar.delete = delete
	bar.question = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	bar.question:SetPoint("LEFT", bar, "LEFT", 6, 0)
	bar.question:SetWordWrap(false)
	bar.question:Hide()
	bar.answers = ns.Widgets.Answers(bar, { look = "panel", main = "Delete", other = "Keep",
		onMain = Guard(function() H.DeleteShown() end), onOther = Guard(function() H.Ask(false) end) })
	bar.answers:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -2, 2)
	bar.answers:Hide()
end

local shownBar -- the bar of the session content

-- Asks in the bar (on) or goes back to Count and Delete.
function H.Ask(on)
	local bar = shownBar
	if not (bar and bar.check) then return end
	bar.asking = on and true or false
	bar.check:SetShown(not on)
	bar.check.label:SetShown(not on)
	bar.delete:SetShown(not on)
	bar.question:SetShown(on)
	bar.answers:SetShown(on)
	if on then
		local text = bar.isSession and "Delete this session?" or "Delete this loot?"
		bar.question:SetText(text)
		bar.question:SetWidth(P.Measure(text, "GameFontHighlight") + 2)
	end
end

-- The answer Delete: the entry goes, the panel closes, the list follows.
function H.DeleteShown()
	local bar = shownBar
	if not (bar and bar.id) then return end
	local id = bar.id
	H.Ask(false)
	ns.FarmRecorder.Delete(id)
	if selected == id then selected = nil end
	P.Close(false)
	H.Refill(true)
end

-- The entry's detail content (module comment).
local function DrawDetail(body, bar, rec)
	local R, M = ns.FarmRecorder, ns.FarmModel
	local Pooled, Put, Release = P.Pooled, P.Put, P.Release
	body.texts = body.texts or {}
	Release(body.texts)
	body.icons = body.icons or {}
	for _, ic in ipairs(body.icons) do ic:Hide() end
	local icons = 0
	local W, H_ = P.W, P.H
	local row = H.Row(rec)
	local session = row.session
	local y = DETAIL_TOP
	local right = W - PAD
	-- Facts: one column, label left (grey, icon + word), value right.
	local facts = { { "Place", row.placeName }, { "Date", row.when } }
	if session then
		local seconds = row.seconds or 0
		local whole = math.max(0, (rec.stop or GetServerTime()) - rec.start)
		facts[#facts + 1] = { "Time", T.Clock(seconds) }
		facts[#facts + 1] = { "Paused", T.Grey(T.Clock(math.max(0, whole - seconds))) }
	end
	local tries = rec.tries or {}
	local anyCount = false
	for _, c in ipairs(COUNTS) do
		local n = (tries[c[1]] or 0) + (c[1] == "f" and (tries.p or 0) or 0)
		if n > 0 then
			anyCount = true
			facts[#facts + 1] = { T.Icon(c[3], 16) .. " " .. c[2], tostring(n) }
		end
	end
	if not anyCount then facts[#facts + 1] = { T.Icon(L.ICON.kills, 16) .. " Kills", "0" } end
	if session then facts[#facts + 1] = { T.Icon(L.ICON.gold, 16) .. " Gold/hr", row.gold and T.Coins(row.gold) or T.Grey("-") } end
	for _, fact in ipairs(facts) do
		Put(Pooled(body.texts, body, FONT.fact, T.GREY), body, fact[1], PAD, y)
		Put(Pooled(body.texts, body, FONT.fact), body, fact[2], right, y, true)
		y = y + FACT
	end
	y = y + 8
	-- Loot: the head, its column heads, then each item (most worth first), Money, Grey items, Total.
	local sums = row.sums
	local hours = session and (row.seconds or 0) >= 60 and (row.seconds / 3600) or nil
	local items = {}
	for _, it in ipairs(row.items) do items[#items + 1] = it end
	local deps = L.Deps()
	local function Line(it)
		local name, icon = deps.item(it.item)
		local each = sums.each[it.item]
		return { icon = icon, name = name or ("Item " .. it.item), count = tostring(it.count), perh = hours and (T.Whole(it.count / hours) .. "/hr") or nil,
			value = each and T.Coins(each * it.count) or T.Grey("-"), item = it.item, n = it.count, worth = each and each * it.count or nil }
	end
	local lines = {}
	for _, it in ipairs(items) do lines[#lines + 1] = Line(it) end
	-- The columns from the right: Value, the pace, Count; the names take the rest (every line, and what a folded
	-- line could hold: at most all the items' count, the total's worth).
	local valueW, perhW, countW = P.Measure("Value", FONT.small) + 2, 0, P.Measure("Count", FONT.small) + 2
	local function Worth(copper) if (copper or 0) > 0 then return T.Coins(copper) end return T.Grey("-") end
	local closing = { { name = "Money", value = Worth(sums.coin) }, { name = "Grey items", value = Worth(sums.greys) }, { name = "Total", value = Worth(sums.total) } }
	local allCount = 0
	for _, l in ipairs(lines) do
		allCount = allCount + l.n
		valueW = math.max(valueW, P.Measure(l.value, FONT.fact) + 2)
		if l.perh then perhW = math.max(perhW, P.Measure(T.Grey(l.perh), FONT.fact) + 2) end
		countW = math.max(countW, P.Measure(l.count, FONT.fact) + 2)
	end
	countW = math.max(countW, P.Measure(tostring(allCount), FONT.fact) + 2)
	for _, l in ipairs(closing) do valueW = math.max(valueW, P.Measure(l.value, FONT.fact) + 2) end
	local valueR = right
	local perhR = valueR - valueW - 10
	local countR = perhW > 0 and (perhR - perhW - 8) or perhR
	local nameX = PAD + 18 + 5
	local nameNeed = 0
	for _, l in ipairs(lines) do nameNeed = math.max(nameNeed, P.Measure(l.name, FONT.fact) + 2) end
	if nameX + nameNeed > countR - countW - 10 and perhW > 0 then
		-- (no room for the pace: Count closes up to Value)
		perhW = 0
		countR = perhR
	end
	-- A name still too long for its room goes on two lines (never cut); its line is taller.
	local nameW = countR - countW - 10 - nameX
	for _, l in ipairs(lines) do
		l.wrap = P.Measure(l.name, FONT.fact) + 2 > nameW
		l.h = l.wrap and (LOOT_ROW + 14) or LOOT_ROW
	end
	-- Room: what is left above the bar after the three closing lines and the Unusual? note; lines over it fold into one.
	local unusualH = row.unusual and (8 + 22 + FACT) or 0
	local bottom = H_ - 30 - 4
	local budget = bottom - y - (20 + 14 + 3 * LOOT_ROW + 2 + unusualH)
	local used, fit = 0, 0
	for i, l in ipairs(lines) do
		local after = (i < #lines) and LOOT_ROW or 0 -- (room for the folded line while more follow)
		if used + l.h + after > budget then break end
		used, fit = used + l.h, i
	end
	local folded = {}
	if fit > 0 and fit == #lines - 1 then fit = fit - 1 end -- (never fold a single line: "1 more" saves no room)
	if fit < #lines then
		local keep = {}
		for i = 1, fit do keep[i] = lines[i] end
		local worth, count = 0, 0
		for i = fit + 1, #lines do folded[#folded + 1] = lines[i] worth = worth + (lines[i].worth or 0) count = count + lines[i].n end
		keep[#keep + 1] = { icon = L.ICON.loot, name = ("%d more item%s"):format(#folded, #folded == 1 and "" or "s"), count = tostring(count), value = T.Coins(worth), more = true,
			folded = folded, h = LOOT_ROW }
		lines = keep
	end
	local head = Pooled(body.texts, body, FONT.section, T.GOLD)
	local hw = Put(head, body, "Loot", PAD, y)
	body.rule = body.rule or body:CreateTexture(nil, "ARTWORK")
	body.rule:SetColorTexture(1, 1, 1, 1)
	if body.rule.SetGradient and CreateColor then body.rule:SetGradient("HORIZONTAL", CreateColor(1, 0.82, 0, 0.35), CreateColor(1, 0.82, 0, 0.05)) end
	body.rule:SetHeight(1)
	body.rule:ClearAllPoints()
	body.rule:SetPoint("TOPLEFT", body, "TOPLEFT", PAD + hw + 6, -(y + 7))
	body.rule:SetPoint("RIGHT", body, "RIGHT", -PAD, 0)
	body.rule:Show()
	y = y + 18
	Put(Pooled(body.texts, body, FONT.small, T.GREY), body, "Count", countR, y, true)
	Put(Pooled(body.texts, body, FONT.small, T.GREY), body, "Value", valueR, y, true)
	y = y + 14
	body.rows = body.rows or {}
	for _, rf in ipairs(body.rows) do rf:Hide() end
	local function Icon(file)
		icons = icons + 1
		local tex = body.icons[icons]
		if not tex then
			tex = body:CreateTexture(nil, "ARTWORK")
			tex:SetSize(18, 18)
			tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
			body.icons[icons] = tex
		end
		tex:SetTexture(file)
		tex:ClearAllPoints()
		tex:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
		tex:Show()
	end
	local shownLines = {}
	for i, l in ipairs(lines) do
		Icon(l.icon)
		local nameFs = Pooled(body.texts, body, FONT.fact, l.more and T.GREY or T.WHITE)
		if l.wrap then
			nameFs:SetWordWrap(true)
			nameFs:SetMaxLines(2)
			nameFs:SetText(l.name)
			nameFs:SetWidth(nameW)
			nameFs:ClearAllPoints()
			nameFs:SetPoint("TOPLEFT", body, "TOPLEFT", nameX, -(y + 2))
			nameFs:Show()
		else
			Put(nameFs, body, l.name, nameX, y + 2)
		end
		nameFs.isName = true
		Put(Pooled(body.texts, body, FONT.fact), body, l.count, countR, y + 2, true)
		if l.perh and perhW > 0 then Put(Pooled(body.texts, body, FONT.fact), body, T.Grey(l.perh), perhR, y + 2, true) end
		Put(Pooled(body.texts, body, FONT.fact), body, l.value, valueR, y + 2, true)
		if l.more then
			local rf = body.rows[1]
			if not rf then
				rf = CreateFrame("Frame", nil, body)
				rf:SetHeight(LOOT_ROW)
				rf:EnableMouse(true)
				rf:SetScript("OnEnter", Guard(function(self)
					local list_ = {}
					for _, f in ipairs(self.folded or {}) do list_[#list_ + 1] = { T.Icon(f.icon, 16) .. " " .. f.name, f.count, f.value } end
					T.Show(self, "ANCHOR_RIGHT", { title = self.title, sections = { { head = "Loot", cols = { "Count", "Value" }, rows = list_ } } })
				end))
				rf:SetScript("OnLeave", function(self) T.Hide(self) end)
				body.rows[1] = rf
			end
			rf.folded, rf.title = l.folded, l.name
			rf:ClearAllPoints()
			rf:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
			rf:SetPoint("RIGHT", body, "RIGHT", -PAD, 0)
			rf:Show()
		end
		shownLines[i] = l
		y = y + (l.h or LOOT_ROW)
	end
	body.nameRight = nameX + nameW
	Icon(L.ICON.gold)
	Put(Pooled(body.texts, body, FONT.fact, T.GREY), body, "Money", nameX, y + 2)
	Put(Pooled(body.texts, body, FONT.fact), body, closing[1].value, valueR, y + 2, true)
	y = y + LOOT_ROW
	Icon(GREY_ICON)
	Put(Pooled(body.texts, body, FONT.fact, T.GREY), body, "Grey items", nameX, y + 2)
	Put(Pooled(body.texts, body, FONT.fact), body, closing[2].value, valueR, y + 2, true)
	y = y + LOOT_ROW + 2
	Put(Pooled(body.texts, body, FONT.fact, T.GOLD), body, "Total", PAD, y + 2)
	Put(Pooled(body.texts, body, FONT.fact), body, closing[3].value, valueR, y + 2, true)
	y = y + LOOT_ROW
	-- Unusual?: the tag (its tooltip) and your usual here.
	body.tag = body.tag or (function()
		local tag = CreateFrame("Button", nil, body)
		tag:SetHeight(16)
		tag.text = tag:CreateFontString(nil, "OVERLAY", FONT.tag)
		tag.text:SetPoint("CENTER", 0, 0)
		tag.text:SetWordWrap(false)
		tag.text:SetText("Unusual?")
		local edge = ns.Style.Border(tag, "line", "OVERLAY")
		edge:SetRGBA(1, 1, 1, 0.28)
		tag:SetScript("OnEnter", Guard(function(self) UnusualTip(self, self.row) end))
		tag:SetScript("OnLeave", function(self) T.Hide(self) end)
		return tag
	end)()
	body.tag:SetShown(row.unusual == true)
	if row.unusual then
		y = y + 8
		body.tag.row = row
		body.tag:SetWidth(P.Measure("Unusual?", FONT.tag) + 8)
		body.tag:ClearAllPoints()
		body.tag:SetPoint("TOPLEFT", body, "TOPLEFT", PAD, -y)
		y = y + 22
		Put(Pooled(body.texts, body, FONT.fact, T.GREY), body, "Your usual here", PAD, y)
		Put(Pooled(body.texts, body, FONT.fact, T.GREY), body, MoneyRange(row.info.q1, row.info.q3) .. "/hr", right, y, true)
		y = y + FACT
	end
	body.detail = { row = row, lines = shownLines, folded = folded, bottom = y, facts = facts }
	-- The bar.
	Bar(bar)
	shownBar = bar
	bar.id, bar.isSession = rec.id, session
	bar.check:SetChecked(row.count)
	if not bar.asking then H.Ask(false) end
end

ShowDetail = function(rec)
	P = P or ns.FarmPanel
	if not rec then return end
	local id = rec.id
	local again = P.Mode() == "session" and select(2, P.Mode()) == id
	if shownBar and not again then H.Ask(false) end
	P.Present("session", id, rec.start and "Session" or "Loot outside sessions", function(body, bar)
		local current = ns.FarmRecorder.Find(id)
		if not current then P.Close(false) return end
		DrawDetail(body, bar, current)
	end)
end
H.ShowDetail = function(rec) P = P or ns.FarmPanel return ShowDetail(rec) end

-- The panel closed: no row chosen.
local function PanelClosed()
	if shownBar then shownBar.asking = false end
	selected = nil
	if selectBar then selectBar:Hide() selectBar.y = nil end
end

if ns.FarmWindow then ns.FarmWindow.history = H end
if ns.FarmPanel then
	local before = ns.FarmPanel.onClose
	ns.FarmPanel.onClose = function() if before then before() end PanelClosed() end
end
