-- Farming's History (docs/superpowers/specs/2026-12-22-farming-design.md, part 1: today's content in the new look): the
-- player's own runs, newest first, on the Farming window's second tab. They are facts about the runs only: they never
-- change the farm list (the user, twice: people go AFK and do not play at their best).
--   a row: the best item's icon, the farm's (or the zone's) name, when and what kind, "Unusual?" on a run far off the
--   place's others (Model.lua M.Unusual); Time, Kills, Gold/hr ("-" for loot outside runs, one block per place and day,
--   or under a minute); Count - off, the run is left out of what is usual there and its row dimmed
--   beside it the chosen run: its numbers, a row per kind (the block's own, Tracker.lua), its loot, Count and Delete
-- Delete asks in the foot itself, Delete first - never a StaticPopup (an addon-shown one
-- taints Blizzard's dialog list). The window's search looks through places, kinds and items.
-- Built with the window; nothing at login.
local _, ns = ...

local H = {}
ns.FarmHistory = H

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, T, F, D = ns.FarmLists, ns.FarmTip, ns.Farms, ns.DarkPanel
local C = D.C

local DIM, LINE_H, BUTTON_H, PAD, SIDE_W = 0.45, 22, 28, 12, 340
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- A kind letter's word and icon (loot outside runs is "Loot").
local KIND = {
	d = { "Mobs", L.ICON.kills }, s = { "Skinning", L.ICON.skins }, h = { "Herbalism", L.ICON.herbs }, m = { "Mining", L.ICON.ore },
	f = { "Fishing", L.ICON.casts }, p = { "Fishing", L.ICON.casts }, k = { "Pick Pocket", L.ICON.loot }, o = { "Chests", L.ICON.chest },
}
local LOOT_KIND = { "Loot", L.ICON.loot }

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
	local _, items = ns.FarmTracker.Counted(sums)
	local row = { rec = rec, id = rec.id, session = rec.start ~= nil, when = H.When(rec), place = place, placeName = H.PlaceName(place),
		name = rec.farm and rec.farm.name or H.PlaceName(place),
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
				keep = row.name:lower():find(q, 1, true) ~= nil or row.placeName:lower():find(q, 1, true) ~= nil or row.kind[1]:lower():find(q, 1, true) ~= nil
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

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local page, rows, selected, asking
local COLS = { { x = 540 - 12 - 48 - 70 - 56 - 68, width = 68 }, { x = 540 - 12 - 48 - 70 - 56, width = 56 }, { x = 540 - 12 - 48 - 70, width = 70 }, { x = 540 - 12 - 48, width = 48 } }
local LABELS = { "Time", "Kills", "Gold/hr", "Count" }
local KEYS = { "time", "kills", "gold", "count" }
local sort -- the header the player sorted by (Window.lua Win.NextSort), nil: newest first
local function SortValue(row, by)
	if by == "name" then return row.name:lower() end
	if by == "time" then return row.session and row.seconds or nil end
	if by == "kills" then return row.kills > 0 and row.kills or nil end
	if by == "count" then return row.count and 1 or 0 end
	return row.gold
end

local function UnusualTip(owner, row)
	local info = row.info or {}
	return T.Show(owner, "ANCHOR_RIGHT", { title = "Unusual?", sections = { { head = "Gold/hr", rows = {
		{ "This run", T.MoneyWhole(info.value) },
		{ "Your usual here", MoneyRange(info.q1, info.q3) },
	} } }, foot = row.count and "Untick Count if it was not normal play." or "Not counted." })
end

local function MakeRow(b)
	ns.FarmWindow.MakeRow(b)
	b.unusual = D.Font(b, 11, C.gold)
	b.unusual:SetPoint("LEFT", b.place, "RIGHT", 6, 0)
	b.unusual:SetText("Unusual?")
	b.tick = D.Tick(b, "", function() return b.row and b.row.count end, Guard(function()
		-- (the recorder's OnChange draws the page again)
		ns.FarmRecorder.SetCount(b.row.id, not b.row.count)
	end))
	b.tick:SetSize(20, 22)
	b.tick:SetPoint("CENTER", b, "LEFT", COLS[4].x + 27, 0)
	b.tick.box:ClearAllPoints()
	b.tick.box:SetPoint("CENTER")
	D.Hint(b.tick, "Off: left out of what is usual here")
	b:HookScript("OnEnter", Guard(function(self) if self.row and self.row.unusual then UnusualTip(self, self.row) end end))
	b:HookScript("OnLeave", function(self) T.Hide(self) end)
end

local function DrawRow(b, row)
	local W = ns.FarmWindow
	local best = row.items[1]
	local icon = best and select(2, L.Deps().item(best.item)) or row.kind[2]
	local sub = row.when .. ", " .. row.kind[1]
	W.DrawName(b, icon, row.name, sub, COLS[1].x - (row.unusual and 62 or 0))
	if not b.place.cut then b.place:SetWidth(D.Measure(11, sub) + 1) end
	b.unusual:SetShown(row.unusual == true)
	W.DrawCells(b, COLS, { row.session and T.Clock(row.seconds) or nil, row.kills > 0 and tostring(row.kills) or nil, row.gold and D.CoinText(row.gold, true) or nil, "" }, 12)
	W.Select(b, row.id == selected)
	b.tick:Draw()
	local a = row.count and 1 or DIM
	for _, part in ipairs({ b.icon, b.name, b.place, b.unusual }) do part:SetAlpha(a) end
	for _, c in ipairs(b.cells) do c.text:SetAlpha(a) end
	b:SetScript("OnClick", Guard(function() H.Choose(row.id) end))
end

--------------------------------------------------------------------------------
-- The chosen run
--------------------------------------------------------------------------------

local function MakeLine(r)
	r.hl = D.Tex(r, "BACKGROUND", 1, C.rowHover) r.hl:SetAllPoints() r.hl:Hide()
	r.icon = D.Icon(r, 18)
	r.icon:SetPoint("LEFT", PAD, 0)
	r.name = D.Font(r, 12, C.white)
	r.name:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
	r.name:SetJustifyH("LEFT")
	r.name.cutWithTip = true
	r.count = D.Font(r, 11, C.place)
	r.count:SetPoint("LEFT", r.name, "RIGHT", 7, 0)
	r.gold = D.Font(r, 12, C.white)
	r.gold:SetPoint("RIGHT", -PAD, 0)
	r:SetScript("OnEnter", function(self)
		self.hl:Show()
		if not self.name.cut then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText(self.full, 1, 1, 1)
		GameTooltip:Show()
	end)
	r:SetScript("OnLeave", function(self) self.hl:Hide() if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
end
local function DrawLine(r, it)
	local name, icon = it.label, it.icon
	if it.item then
		name, icon = L.Deps().item(it.item)
		name = name or ("Item " .. it.item)
	end
	r.full = name
	r.icon:SetTexture(icon)
	r.count:SetText(it.count and tostring(it.count) or "")
	r.gold:SetText(it.worth and it.worth > 0 and D.CoinText(it.worth) or "-")
	D.FitText(r.name, name, math.min(SIDE_W - 2 * PAD - 26 - 62 - (it.count and 30 or 0), D.Measure(12, name) + 1), 12)
end

local function Foot(side)
	side.tick = D.Tick(side, "Count", function() local row = H.Chosen() return row and row.count end, Guard(function()
		local row = H.Chosen()
		if row then ns.FarmRecorder.SetCount(row.id, not row.count) end
	end))
	side.tick:SetPoint("LEFT", side, "BOTTOMLEFT", PAD, PAD + BUTTON_H / 2)
	D.Hint(side.tick, "Off: left out of what is usual here")
	side.delete = D.RedButton(side, "Delete", 120)
	side.delete:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	side.delete:SetScript("OnClick", Guard(function() H.Ask(true) end))
	side.question = D.Font(side, 12, C.white)
	side.question:SetPoint("LEFT", side, "BOTTOMLEFT", PAD, PAD + BUTTON_H / 2)
	side.answers = ns.Widgets.Answers(side, { look = "panel", main = "Delete", other = "Keep", onMain = Guard(function() H.Delete() end),
		onOther = Guard(function() H.Ask(false) end) })
	side.answers:SetPoint("BOTTOMRIGHT", -PAD, PAD + 3)
end

-- Asks in the foot (on), Delete first, or goes back to Count and Delete.
function H.Ask(on)
	local side = page and page.side
	if not side then return end
	asking = on and true or false
	local row = H.Chosen()
	side.tick:SetShown(not asking)
	side.delete:SetShown(not asking)
	side.question:SetShown(asking)
	side.answers:SetShown(asking)
	side.question:SetText(row and row.session and "Delete this run?" or "Delete this loot?")
end
function H.Asking() return asking == true end
-- The answer Delete: the entry goes, the list follows (the recorder's OnChange).
function H.Delete()
	local row = H.Chosen()
	asking = false
	if row then ns.FarmRecorder.Delete(row.id) end
	H.Fill(true)
end

local function DrawDetail(row)
	local side = page.side
	side.box:SetShown(row ~= nil)
	if not row then return end
	local box, rec, sums = side.box, row.rec, row.sums
	D.FitText(box.name, row.name, SIDE_W - 2 * PAD, 16)
	local whole = row.session and math.max(0, (rec.stop or GetServerTime()) - rec.start - (row.seconds or 0)) or 0
	box.when:SetText(row.when .. ", " .. row.kind[1])
	box.paused:SetText(row.session and not rec.waiting and whole >= 60 and "Paused " .. T.Clock(whole) or "")
	local cells = { { "Time", row.session and T.Clock(row.seconds) or "-" }, { "Gold", D.CoinText(sums.total) }, { "Gold/hr", row.gold and D.CoinText(row.gold, true) or "-" } }
	for i, c in ipairs(box.cells) do c.label:SetText(cells[i][1]) c.value:SetText(cells[i][2]) end
	local y = 98
	box.usual:SetShown(row.unusual == true)
	if row.unusual then
		box.usual:SetText("Unusual? Your usual here " .. MoneyRange(row.info.q1, row.info.q3) .. "/hr")
		box.usual:ClearAllPoints()
		box.usual:SetPoint("TOPLEFT", PAD, -(y + 6))
		y = y + 26
	end
	y = y + 3
	local kinds = ns.FarmTracker.Kinds(rec, sums)
	for i, kind in ipairs(kinds) do
		local r = box.kinds[i]
		if not r then r = ns.FarmTracker.KindRow(box, 18, PAD) box.kinds[i] = r end
		r:Set(rec, kind, sums.kinds[kind] or 0)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", 1, -y)
		r:SetPoint("TOPRIGHT", 0, -y)
		r:Show()
		y = y + r:GetHeight()
	end
	for i = #kinds + 1, #box.kinds do box.kinds[i]:Hide() end
	box.line:ClearAllPoints()
	box.line:SetPoint("TOPLEFT", 0, -(y + 3))
	box.line:SetPoint("TOPRIGHT", 0, -(y + 3))
	y = y + 7
	local lines = {}
	for i, it in ipairs(row.items) do lines[i] = it end
	if sums.coin > 0 then lines[#lines + 1] = { label = "Money", icon = "Interface\\Icons\\INV_Misc_Coin_01", worth = sums.coin } end
	if sums.greys > 0 then lines[#lines + 1] = { label = "Grey items", icon = F.KIND_ICON.loot, worth = sums.greys } end
	side.loot:ClearAllPoints()
	side.loot:SetPoint("TOPLEFT", 1, -y)
	side.loot:SetPoint("BOTTOMRIGHT", 0, PAD + BUTTON_H + 8)
	side.loot:Set(lines, side.loot.id == row.id)
	side.loot.id = row.id
	side.tick:Draw()
	H.Ask(asking)
end

function H.Chosen() for _, row in ipairs(rows or {}) do if row.id == selected then return row end end end
function H.Choose(id)
	if id ~= selected then asking = false end
	selected = id
	page.list:Draw()
	DrawDetail(H.Chosen())
	ns.FarmWindow.WatchNames()
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

function H.Build(parent)
	page = parent
	local W = ns.FarmWindow
	page.list = D.List(page, W.ROW, MakeRow, DrawRow)
	page.list:SetPoint("TOPLEFT", page.head, "BOTTOMLEFT")
	page.list:SetSize(W.LIST_W, W.H - W.TOP - page.head:GetHeight())
	page.empty = D.Font(page, 13, C.place)
	page.empty:SetPoint("TOP", page, "TOPLEFT", W.LIST_W / 2, -86)
	page.head.onSort = function(by)
		sort = W.NextSort(sort, by)
		H.Fill()
	end
	local side = page.side
	local box = CreateFrame("Frame", nil, side)
	box:SetAllPoints()
	side.box = box
	box.name = D.Shadowed(D.Font(box, 16, C.gold))
	box.name:SetPoint("TOPLEFT", PAD, -11)
	box.name:SetJustifyH("LEFT")
	box.when = D.Font(box, 11, C.white)
	box.when:SetPoint("TOPLEFT", PAD, -31)
	box.paused = D.Font(box, 11, C.place)
	box.paused:SetPoint("TOPRIGHT", -PAD, -31)
	local function Line(y)
		local t = D.Tex(box, "BORDER", 0, C.line2)
		t:SetPoint("TOPLEFT", 0, -y) t:SetPoint("TOPRIGHT", 0, -y) t:SetHeight(1)
		return t
	end
	Line(48) Line(98)
	box.cells = {}
	for i = 1, 3 do
		local x = PAD + (i - 1) * (SIDE_W - 2 * PAD) / 3
		if i > 1 then
			local v = D.Tex(box, "BORDER", 0, C.line)
			v:SetPoint("TOPLEFT", x, -56) v:SetSize(1, 34)
		end
		local c = { label = D.Font(box, 10, C.soft), value = D.Font(box, 15, C.white) }
		c.label:SetPoint("TOPLEFT", x + (i > 1 and 9 or 0), -57)
		c.value:SetPoint("TOPLEFT", x + (i > 1 and 9 or 0), -71)
		box.cells[i] = c
	end
	box.usual = D.Font(box, 12, C.gold)
	box.kinds = {}
	box.line = Line(0)
	side.loot = D.List(box, LINE_H, MakeLine, DrawLine)
	Foot(box)
	for _, key in ipairs({ "tick", "delete", "question", "answers" }) do side[key] = box[key] end
end

-- Draws the page (keep: stay where the list was scrolled).
function H.Fill(keep)
	if not (page and page:IsShown()) then return end
	local query = strtrim(ns.FarmWindow.Search())
	rows = H.Rows(query)
	ns.FarmWindow.Sort(rows, sort, SortValue)
	ns.FarmWindow.DrawHead(page.head, COLS, "Run", LABELS, KEYS, sort)
	if not H.Chosen() then selected, asking = rows[1] and rows[1].id or nil, false end
	page.list:Set(rows, keep)
	local any = #ns.FarmRecorder.Sessions() + #ns.FarmRecorder.Days() > 0
	page.empty:SetText((any and query ~= "") and ('Nothing found for "%s".'):format(query) or "Your runs come here.")
	page.empty:SetShown(#rows == 0)
	DrawDetail(H.Chosen())
	ns.FarmWindow.WatchNames()
end
function H.State() return { rows = rows, selected = selected, page = page } end
