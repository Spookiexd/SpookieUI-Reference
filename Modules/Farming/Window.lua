-- The Farming window (docs/superpowers/specs/2026-12-22-farming-design.md, part 1; look docs/mockups/farming-v5, approved
-- 2026-12-22). 880 x 556 in the dungeon run window's look (UI/DarkPanel.lua):
--   the banner: Farming, the tabs Farms and History, close
--   the strip: Count - Loot, Skinning, Herbs, Ore, Fishing (Farms.lua F.Count, shared with the block) -, For my level, Search
--   Farms: one list, the most gold an hour first, a column per counted kind with a thin line between; beside it the chosen
--   farm (Panel.lua). A farm with nothing of the counted kinds is not listed. A search finds every farm, poor ones and
--   dungeons too, and by an item's name where it comes from.
--   History: the player's own runs (History.lua).
-- Speed: the window shows at once; the data pack is loaded a frame later and the list is worked out in slices over frames
-- (Farms.lua F.Prepare), kept until prices or skills change; only the rows in view have frames (DarkPanel List). How long
-- each part took here is kept in the farming records (farmTrace), so a report tells it.
-- A panel beside Blizzard's (UI/PanelSlots.lua) until dragged; Esc closes it. Built at the first open, never at login.
local _, ns = ...

local Win = {}
ns.FarmWindow = Win

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, F, D = ns.FarmLists, ns.Farms, ns.DarkPanel
local C = D.C

-- The window's own records (never part of a profile or a Reset): the tab, For my level, a dragged place; the load trace.
if ns.RECORDS then ns.RECORDS.farmView, ns.RECORDS.farmTrace = true, true end

local W, H, BANNER, STRIP, LIST_W = 880, 556, 40, 38, 540
local TOP = BANNER + STRIP
local HEAD, ROW = 26, 45
local PAD, ICON = 12, 30
local SEARCH_DELAY, REDRAW_DELAY = 0.2, 0.3
Win.W, Win.H, Win.TOP, Win.LIST_W, Win.ROW = W, H, TOP, LIST_W, ROW

local TABS = { { "farms", "Farms" }, { "history", "History" } }

local frame
local rows, searched -- the farms listed; the item the search is about
local selected       -- the chosen farm's key
local columns        -- { { kind, right, width } }, Gold/hr last

local function View()
	local db = ns.GetDB and ns.GetDB("farming") or {}
	if type(db.farmView) ~= "table" then db.farmView = {} end
	local v = db.farmView
	if v.mine == nil then v.mine = true end
	if v.tab ~= "history" then v.tab = "farms" end
	return v
end
Win.View = View

local function Search() return frame and frame.search and (Plain(frame.search:GetText(), "string") or "") or "" end
function Win.Search() return Search() end
local function Ms() return debugprofilestop and debugprofilestop() or 0 end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

-- The columns for the counted kinds: as the sketch 64 each and 70 for Gold/hr; with all five a little narrower.
local function Columns(on)
	local kinds = {}
	for _, kind in ipairs(F.KINDS) do if on[kind] then kinds[#kinds + 1] = kind end end
	local each, last = #kinds > 4 and 58 or 64, #kinds > 4 and 62 or 70
	local out = {}
	local x = LIST_W - PAD - last - #kinds * each
	local nameRight = x
	for _, kind in ipairs(kinds) do
		out[#out + 1] = { kind = kind, x = x, width = each }
		x = x + each
	end
	out[#out + 1] = { x = x, width = last }
	return out, nameRight
end

local function MakeRow(b)
	b.hl = D.Tex(b, "BACKGROUND", 0, C.rowHover) b.hl:SetAllPoints() b.hl:Hide()
	b.sel = D.Tex(b, "BACKGROUND", 1) b.sel:SetAllPoints()
	D.Gradient(b.sel, "HORIZONTAL", { 59 / 255, 44 / 255, 19 / 255, 1 }, { 36 / 255, 27 / 255, 14 / 255, 1 })
	b.bar = D.Tex(b, "BORDER", 1, C.corner)
	b.bar:SetPoint("TOPLEFT") b.bar:SetPoint("BOTTOMLEFT") b.bar:SetWidth(2)
	b.line = D.Tex(b, "BORDER", 0, D.Rgb("#211b14"))
	b.line:SetPoint("BOTTOMLEFT") b.line:SetPoint("BOTTOMRIGHT") b.line:SetHeight(1)
	b.ring = D.Tex(b, "ARTWORK", -2, D.Rgb("#594a2f")) b.ring:SetSize(ICON + 4, ICON + 4)
	b.black = D.Tex(b, "ARTWORK", -1, { 0, 0, 0 }) b.black:SetSize(ICON + 2, ICON + 2)
	b.icon = D.Icon(b, ICON)
	b.icon:SetPoint("LEFT", PAD, 0)
	b.ring:SetPoint("CENTER", b.icon) b.black:SetPoint("CENTER", b.icon)
	b.name = D.Font(b, 13, C.white)
	b.name:SetPoint("TOPLEFT", PAD + ICON + 10, -8)
	b.name:SetJustifyH("LEFT")
	b.place = D.Font(b, 11, C.place)
	b.place:SetPoint("TOPLEFT", PAD + ICON + 10, -25)
	b.place:SetJustifyH("LEFT")
	b.name.cutWithTip, b.place.cutWithTip = true, true -- (the row's tooltip says a cut name whole)
	b.cells = {}
	b:SetScript("OnEnter", function(self)
		self.hl:Show()
		if self.name.cut or self.place.cut then
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT", PAD + ICON + 10, 0)
			GameTooltip:SetText(self.nameText, 1, 1, 1)
			GameTooltip:AddLine(self.placeText, C.place[1], C.place[2], C.place[3])
			GameTooltip:Show()
		end
	end)
	b:SetScript("OnLeave", function(self)
		self.hl:Hide()
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
	end)
end

local function Cell(b, i)
	local c = b.cells[i]
	if not c then
		c = { line = D.Tex(b, "BORDER", 0, C.line), text = D.Font(b, 12, C.white) }
		c.line:SetWidth(1)
		c.text:SetJustifyH("RIGHT")
		b.cells[i] = c
	end
	return c
end
-- A row's cells on the shared columns: texts[i] for column i (nil: "-", greyed), sizes[i] or 12.
function Win.DrawCells(b, cols, texts, last)
	for i, col in ipairs(cols) do
		local c, text = Cell(b, i), texts[i]
		c.line:ClearAllPoints()
		c.line:SetPoint("TOPLEFT", col.x, 0)
		c.line:SetPoint("BOTTOMLEFT", col.x, 0)
		c.line:Show()
		c.text:SetFont(D.FONT, i == #cols and last or 12, "")
		c.text:SetText(text or "-")
		local color = text and C.white or D.Rgb("#6f6657")
		c.text:SetTextColor(color[1], color[2], color[3])
		c.text:ClearAllPoints()
		c.text:SetPoint("RIGHT", b, "LEFT", col.x + col.width - (i == #cols and 0 or 7), 0)
		c.text:Show()
	end
	for i = #cols + 1, #b.cells do b.cells[i].line:Hide() b.cells[i].text:Hide() end
end
function Win.DrawName(b, icon, name, place, right)
	b.icon:SetTexture(icon)
	b.nameText, b.placeText = name, place
	local room = right - (PAD + ICON + 10) - 6
	D.FitText(b.name, name, room, 13)
	D.FitText(b.place, place, room, 11)
end
function Win.Select(b, on)
	b.sel:SetShown(on)
	b.bar:SetShown(on)
end
Win.MakeRow = MakeRow

local nameRight = 0
local function DrawRow(b, row)
	local farm = row.farm
	local icon
	if farm.best then icon = select(2, L.Deps().item(farm.best)) end
	local kind = farm.gather or (farm.water and "fish") or "loot"
	local place = F.PlaceText(farm)
	if searched and (row.item or 0) >= 0.5 then place = ("%s  |cffffd100%d/hr|r"):format(place, math.floor(row.item + 0.5)) end
	Win.DrawName(b, icon or F.KIND_ICON[kind], farm.name, place, nameRight)
	local texts = {}
	for i, col in ipairs(columns) do
		local copper = row.gold
		if col.kind then copper = row.kinds[col.kind] end
		texts[i] = copper and copper > 0 and D.CoinText(copper, true) or nil
	end
	-- (a kind the farm does not have stays "-")
	Win.DrawCells(b, columns, texts, 15)
	Win.Select(b, farm.key == selected)
	b:SetScript("OnClick", Guard(function() Win.Choose(farm.key) end))
end

-- Sorting by a click on a header: the biggest first (names from A), again the other way, a third time as it was.
-- sort = { by = column key, up = smallest first } or nil for the list's own order. Returns the next one.
function Win.NextSort(sort, by)
	local first = by == "name"
	if not sort or sort.by ~= by then return { by = by, up = first } end
	if sort.up == first then return { by = by, up = not first } end
	return nil
end
-- Sorts the rows by value(row, by); rows without one always last, equal ones as they stood.
function Win.Sort(list, sort, value)
	if not sort then return end
	local at, v = {}, {}
	for i, row in ipairs(list) do at[row], v[row] = i, value(row, sort.by) end
	table.sort(list, function(a, b)
		local x, y = v[a], v[b]
		if x ~= y then
			if x == nil or y == nil then return y == nil end
			if sort.up then return x < y end
			return x > y
		end
		return at[a] < at[b]
	end)
end

-- One header's click area and arrow.
local function HeadButton(head, i)
	local b = head.buttons[i]
	if not b then
		b = CreateFrame("Button", nil, head)
		b.hl = D.Tex(b, "BACKGROUND", 0, C.rowHover) b.hl:SetAllPoints() b.hl:Hide()
		b.arrow = b:CreateTexture(nil, "OVERLAY")
		b.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
		b.arrow:SetSize(7, 7)
		b:SetScript("OnEnter", function(self) self.hl:Show() end)
		b:SetScript("OnLeave", function(self) self.hl:Hide() end)
		b:SetScript("OnClick", Guard(function(self) if head.onSort then head.onSort(self.by) end end))
		head.buttons[i] = b
	end
	return b
end

-- A header over a list on its columns; the first label over the names. keys: each column's sort key; sort: the order now.
function Win.DrawHead(head, cols, first, labels, keys, sort)
	head.first:SetText(first)
	for i = 0, #cols do
		local b, col = HeadButton(head, i), cols[i]
		b.by = i == 0 and "name" or keys[i]
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", col and col.x + 1 or 0, 0)
		b:SetPoint("BOTTOMRIGHT", head, "BOTTOMLEFT", col and col.x + col.width + (i == #cols and PAD or 0) or cols[1].x, 1)
		b:Show()
	end
	for i = #cols + 1, #head.buttons do head.buttons[i]:Hide() end
	for i, col in ipairs(cols) do
		local c = head.cells[i]
		if not c then
			c = { line = D.Tex(head, "BORDER", 0, C.line), text = D.Font(head, 11, C.soft) }
			c.line:SetWidth(1)
			head.cells[i] = c
		end
		c.line:ClearAllPoints()
		c.line:SetPoint("TOPLEFT", col.x, 0)
		c.line:SetPoint("BOTTOMLEFT", col.x, 0)
		c.line:Show()
		c.text:ClearAllPoints()
		c.text:SetPoint("RIGHT", head, "LEFT", col.x + col.width - (i == #cols and 0 or 7), 0)
		c.text:SetText(labels[i])
		c.text:Show()
	end
	for i = 0, #cols do
		local b = head.buttons[i]
		local text, on = i == 0 and head.first or head.cells[i].text, sort ~= nil and sort.by == b.by
		local color = (on or not sort and labels[i] == "Gold/hr") and C.gold or C.soft
		text:SetTextColor(color[1], color[2], color[3])
		b.arrow:ClearAllPoints()
		b.arrow:SetPoint("LEFT", text, "RIGHT", i == 0 and 4 or 1, 0)
		b.arrow:SetTexCoord(0, 0.5625, on and sort.up and 1 or 0, on and sort.up and 0 or 1)
		b.arrow:SetShown(on)
	end
	for i = #cols + 1, #head.cells do head.cells[i].line:Hide() head.cells[i].text:Hide() end
end
function Win.MakeHead(parent)
	local head = CreateFrame("Frame", nil, parent)
	head:SetPoint("TOPLEFT")
	head:SetSize(LIST_W, HEAD)
	head.first = D.Font(head, 11, C.soft)
	head.first:SetPoint("LEFT", PAD, 0)
	head.cells, head.buttons = {}, {}
	local line = D.Tex(head, "BORDER", 0, C.line2)
	line:SetPoint("BOTTOMLEFT") line:SetPoint("BOTTOMRIGHT") line:SetHeight(1)
	return head
end

local function Empty(text)
	frame.empty:SetText(text or "")
	frame.empty:SetShown(text ~= nil)
end

local function Chosen()
	for i, row in ipairs(rows or {}) do if row.farm.key == selected then return row, i end end
end

-- The order of the list: what a header was clicked to, else the best gold an hour (a searched item: the most of it).
local function Sorting(on)
	local s = View().sort
	if type(s) ~= "table" or not (s.by == "gold" or s.by == "name" or on[s.by]) then s = nil end
	return s or not searched and { by = "gold", up = false } or nil
end
local function SortValue(row, by)
	if by == "name" then return row.farm.name:lower() end
	if by == "gold" then return row.gold end
	local copper = row.kinds[by]
	return copper and copper > 0 and copper or nil
end

-- Draws the list and the chosen farm from what is worked out. keep: stay where the list was scrolled.
local function Draw(keep)
	if not (frame and frame:IsShown() and View().tab == "farms") then return end
	local t = Ms()
	local on = F.Count()
	rows, searched = F.Rows({ on = on, mine = View().mine, search = Search() })
	columns, nameRight = Columns(on)
	local sort = Sorting(on)
	if View().sort then Win.Sort(rows, sort, SortValue) end
	local labels, keys = {}, {}
	for i, col in ipairs(columns) do labels[i], keys[i] = col.kind and F.KIND_NAME[col.kind] or "Gold/hr", col.kind or "gold" end
	local first = "Farm"
	if searched then first = "Farms with " .. (L.Deps().item(searched) or "this item") end
	Win.DrawHead(frame.farms.head, columns, first, labels, keys, sort)
	frame.farms.head.onSort = function(by)
		View().sort = Win.NextSort(sort, by)
		Draw()
	end
	if not Chosen() then selected = rows[1] and rows[1].farm.key or nil end
	frame.list:Set(rows, keep)
	local any = false
	for _, kind in ipairs(F.KINDS) do any = any or on[kind] end
	local query = strtrim(Search())
	Empty(#rows == 0 and (query ~= "" and ('Nothing found for "%s".'):format(query) or not any and "Nothing to show. Turn on Loot or a profession."
		or "Nothing here for your level and skills. Turn off For my level to see all.") or nil)
	ns.FarmPanel.Show(Chosen(), on, searched)
	Win.trace.draw = math.floor((Ms() - t) * 10) / 10
	Win.WatchNames()
end

function Win.Choose(key)
	selected = key
	frame.list:Draw()
	ns.FarmPanel.Show(Chosen(), F.Count(), searched)
	Win.WatchNames()
end

--------------------------------------------------------------------------------
-- Loading
--------------------------------------------------------------------------------

Win.trace = {}
local events

local function KeepTrace()
	local t = Win.trace
	t.build = F.trace.ms
	t.frames, t.longest = F.trace.frames, F.trace.longest
	t.at, t.version = GetServerTime(), ns.VERSION
	ns.GetDB("farming").farmTrace = t
end

local function Load()
	if not (frame and frame:IsShown()) then return end
	local t = Ms()
	local ok, why = L.Load()
	if not ok then
		Empty(why == "COMBAT" and "The farm list loads when you are out of combat." or L.WhyText(why) or "The farming data is not there.")
		if why == "COMBAT" then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
		return
	end
	if not Win.trace.load then Win.trace.load = math.floor((Ms() - t) * 10) / 10 end
	F.Prepare(function()
		Draw()
		KeepTrace()
	end)
end

-- The farms tab: at once when the list is there, else a frame after the window showed.
local function Fill(keep)
	if not (frame and frame:IsShown()) then return end
	local tab = View().tab
	frame.farms:SetShown(tab == "farms")
	frame.count:SetShown(tab == "farms")
	frame.history:SetShown(tab == "history")
	if tab == "history" then ns.FarmHistory.Fill(keep) return end
	if L.Load == nil then return end
	if ns.FarmData.Loaded() and L.Load() and F.Ready() then Draw(keep) return end
	if not rows then Empty("Working out what pays today...") end
	C_Timer.After(0, Guard(Load))
end
Win.Fill = function(keep) Fill(keep) end

-- A switch was pressed here or in the block's menu.
function Win.CountChanged()
	if not frame then return end
	for _, b in ipairs(frame.switches) do b:Draw() end
	if F.List() then Draw(true) end
end
-- New prices (Farming.lua): the old list stays until the new one is worked out.
function Win.PricesChanged() Fill(true) end

-- Names the client has not loaded yet: drawn again a moment after they come.
function Win.WatchNames()
	if L.missing then events:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function SetTab(tab)
	View().tab = tab
	for _, b in ipairs(frame.tabButtons) do b:Draw() end
	frame.search:ClearFocus()
	Fill()
end
Win.SetTab = function(tab) if frame then SetTab(tab) end end

local function Banner(f)
	local ban = CreateFrame("Frame", nil, f)
	ban:SetPoint("TOPLEFT") ban:SetPoint("TOPRIGHT")
	ban:SetHeight(BANNER)
	local bg = D.Tex(ban, "BACKGROUND") bg:SetAllPoints()
	D.Gradient(bg, "VERTICAL", { 23 / 255, 19 / 255, 15 / 255, 1 }, { 42 / 255, 33 / 255, 23 / 255, 1 })
	local line = D.Tex(ban, "BORDER", 0, D.Rgb("#4a3b24"))
	line:SetPoint("BOTTOMLEFT") line:SetPoint("BOTTOMRIGHT") line:SetHeight(1)
	local title = D.Shadowed(D.Font(ban, 18, C.gold))
	title:SetPoint("LEFT", PAD, 0)
	title:SetText("Farming")
	f.tabButtons = {}
	local x = PAD + math.ceil(D.Measure(18, "Farming")) + 26
	for i, def in ipairs(TABS) do
		local b = CreateFrame("Button", nil, ban)
		local w = math.ceil(D.Measure(13, def[2])) + 28
		b:SetSize(w, BANNER)
		b:SetPoint("LEFT", x, 0)
		x = x + w
		b.text = D.Font(b, 13, C.soft)
		b.text:SetPoint("CENTER")
		b.text:SetText(def[2])
		b.under = D.Tex(b, "ARTWORK", 0, C.corner)
		b.under:SetPoint("BOTTOMLEFT", 10, 0) b.under:SetPoint("BOTTOMRIGHT", -10, 0) b.under:SetHeight(2)
		b.tab = def[1]
		function b:Draw()
			local on = View().tab == self.tab
			local color = (on or self.hover) and C.white or C.soft
			self.text:SetTextColor(color[1], color[2], color[3])
			self.under:SetShown(on)
		end
		b:SetScript("OnEnter", function(self) self.hover = true self:Draw() end)
		b:SetScript("OnLeave", function(self) self.hover = false self:Draw() end)
		b:SetScript("OnClick", Guard(function(self)
			if PlaySound and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_TAB then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
			SetTab(self.tab)
		end))
		f.tabButtons[i] = b
	end
	f.close = D.IconButton(ban, "Close", 20)
	f.close:SetPoint("RIGHT", -10, 0)
	f.close:SetScript("OnClick", function() f:Hide() end)
end

local function Switch(parent, kind)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(3 + 18 + 6 + math.ceil(D.Measure(12, F.KIND_NAME[kind])) + 9, 24)
	b.bg = D.Tex(b, "BACKGROUND", 0, C.pop) b.bg:SetAllPoints()
	b.edge = D.Edge(b, "BORDER", 0, C.line, 0)
	b.icon = D.Icon(b, 18)
	b.icon:SetPoint("LEFT", 3, 0)
	b.icon:SetTexture(F.KIND_ICON[kind])
	b.text = D.Font(b, 12, C.white)
	b.text:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
	b.text:SetText(F.KIND_NAME[kind])
	b.kind = kind
	function b:Draw()
		local on = F.Count()[kind] and true or false
		local bg, edge, text = on and D.Rgb("#241c11") or C.pop, on and C.btnEdge or C.line, on and C.white or C.dim
		self.bg:SetColorTexture(bg[1], bg[2], bg[3], 1)
		self.edge:SetColor(self.hover and C.hover or edge)
		self.text:SetTextColor(text[1], text[2], text[3])
		self.icon:SetDesaturated(not on)
		self.icon:SetVertexColor(on and 1 or 0.55, on and 1 or 0.55, on and 1 or 0.55)
		self.on = on
	end
	b:SetScript("OnEnter", function(self) self.hover = true self:Draw() end)
	b:SetScript("OnLeave", function(self) self.hover = false self:Draw() end)
	b:SetScript("OnClick", Guard(function() F.SetCount(kind, not F.Count()[kind]) end))
	return b
end

local function Strip(f)
	local strip = CreateFrame("Frame", nil, f)
	strip:SetPoint("TOPLEFT", 0, -BANNER) strip:SetPoint("TOPRIGHT", 0, -BANNER)
	strip:SetHeight(STRIP)
	local line = D.Tex(strip, "BORDER", 0, C.line2)
	line:SetPoint("BOTTOMLEFT") line:SetPoint("BOTTOMRIGHT") line:SetHeight(1)
	-- (the switches and the tick go away on History)
	f.count = CreateFrame("Frame", nil, strip)
	f.count:SetAllPoints()
	local label = D.Font(f.count, 12, C.soft)
	label:SetPoint("LEFT", PAD, 0)
	label:SetText("Count")
	local x = PAD + math.ceil(D.Measure(12, "Count")) + 10
	f.switches = {}
	for i, kind in ipairs(F.KINDS) do
		local b = Switch(f.count, kind)
		b:SetPoint("LEFT", x, 0)
		x = x + b:GetWidth() + 6
		f.switches[i] = b
	end
	local search = CreateFrame("EditBox", nil, strip)
	search:SetSize(132, 24)
	search:SetPoint("RIGHT", -10, 0)
	search:SetFont(D.FONT, 12, "")
	search:SetTextColor(1, 1, 1)
	search:SetTextInsets(8, 8, 0, 0)
	search:SetAutoFocus(false)
	search:SetMaxLetters(60)
	D.Tex(search, "BACKGROUND", 0, C.field):SetAllPoints()
	D.Edge(search, "BORDER", 0, C.popEdge, 0)
	search.hint = D.Font(search, 12, C.dim)
	search.hint:SetPoint("LEFT", 8, 0)
	search.hint:SetText("Search")
	local Soon = ns.Debounce(SEARCH_DELAY, Guard(function() if View().tab == "history" or F.List() then Fill() end end), true)
	search:SetScript("OnTextChanged", Guard(function(self)
		self.hint:SetShown((Plain(self:GetText(), "string") or "") == "")
		Soon()
	end))
	search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	search:SetScript("OnEscapePressed", function(self)
		if (Plain(self:GetText(), "string") or "") ~= "" then self:SetText("") else self:ClearFocus() end
	end)
	f.search = search
	f.mine = D.Tick(f.count, "For my level", function() return View().mine end, Guard(function(self)
		View().mine = not View().mine
		self:Draw()
		if F.List() then Draw() end
	end))
	f.mine:SetPoint("RIGHT", search, "LEFT", -PAD, 0)
end

local function Build()
	if frame then return frame end
	local f = CreateFrame("Frame", "SpookieUIFarming", UIParent)
	frame = f
	f:SetSize(W, H)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:RegisterForDrag("LeftButton")
	f:Hide()
	D.Plate(f, C.bg, 1)
	D.Shadow(f)
	D.Corners(f)
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		View().point = { point, relPoint, math.floor((tonumber(x) or 0) + 0.5), math.floor((tonumber(y) or 0) + 0.5) }
	end))
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIFarming") end
	Banner(f)
	Strip(f)
	local function Page()
		local page = CreateFrame("Frame", nil, f)
		page:SetPoint("TOPLEFT", 0, -TOP)
		page:SetPoint("BOTTOMRIGHT")
		page:Hide()
		-- the right side, 340 wide
		page.side = CreateFrame("Frame", nil, page)
		page.side:SetPoint("TOPLEFT", LIST_W, 0)
		page.side:SetPoint("BOTTOMRIGHT")
		D.Tex(page.side, "BACKGROUND", 0, C.side):SetAllPoints()
		local line = D.Tex(page.side, "BORDER", 0, C.line2)
		line:SetPoint("TOPLEFT") line:SetPoint("BOTTOMLEFT") line:SetWidth(1)
		page.head = Win.MakeHead(page)
		return page
	end
	f.farms, f.history = Page(), Page()
	f.list = D.List(f.farms, ROW, MakeRow, DrawRow)
	f.list:SetPoint("TOPLEFT", 0, -HEAD)
	f.list:SetSize(LIST_W, H - TOP - HEAD)
	f.empty = D.Font(f.farms, 13, C.place)
	f.empty:SetPoint("TOP", f.farms, "TOPLEFT", LIST_W / 2, -HEAD - 60)
	ns.FarmPanel.Build(f.farms.side)
	ns.FarmHistory.Build(f.history)
	-- Names that load while shown, the end of combat (the data loads only out of it).
	events = CreateFrame("Frame")
	local Redraw = ns.Debounce(REDRAW_DELAY, Guard(function()
		if not frame:IsShown() then return end
		L.missing = false
		if View().tab == "history" then ns.FarmHistory.Fill(true) elseif F.List() then Draw(true) end
		if not L.missing then events:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
	end))
	events:SetScript("OnEvent", Guard(function(_, event, itemID)
		if event == "PLAYER_REGEN_ENABLED" then
			events:UnregisterEvent("PLAYER_REGEN_ENABLED")
			Fill()
		else
			L.Arrived(Plain(itemID, "number"))
			Redraw()
		end
	end))
	f:SetScript("OnShow", Guard(function()
		for _, b in ipairs(f.switches) do b:Draw() end
		for _, b in ipairs(f.tabButtons) do b:Draw() end
		f.mine:Draw()
		Fill()
	end))
	f:SetScript("OnHide", Guard(function()
		events:UnregisterAllEvents()
		f.search:ClearFocus()
	end))
	-- (a run started or stopped, new loot: the button's word, History)
	ns.FarmRecorder.OnChange(Guard(function()
		if not f:IsShown() then return end
		if View().tab == "history" then ns.FarmHistory.Fill(true) else ns.FarmPanel.DrawButtons() end
	end))
	-- A panel beside Blizzard's (UI/PanelSlots.lua) until dragged (after the window's own OnShow / OnHide).
	if ns.PanelSlots and ns.PanelSlots.Add then
		ns.PanelSlots.Add(f, {
			key = "farming",
			width = function() return W end,
			close = function() f:Hide() end,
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
-- Open / close
--------------------------------------------------------------------------------

-- tab: "farms" / "history" (nil: as it was left); search: looks for this at once.
function Win.Open(tab, search)
	if not ns.FarmRecorder.Enabled() then
		ns.Print("Farming is off. Turn it on in /spookie > Guides & tools > Farming.")
		return
	end
	Build()
	if tab == "farms" or tab == "history" then View().tab = tab end
	if search then frame.search:SetText(search) end
	if frame:IsShown() then SetTab(View().tab) return end
	Place()
	frame:Show()
end

function Win.Toggle()
	if frame and frame:IsShown() then frame:Hide() else Win.Open() end
end

function Win.Close() if frame then frame:Hide() end end
function Win.Frame() return frame end
-- docs/harness/farmingui.lua, the self-test
function Win.State() return { rows = rows, searched = searched, selected = selected, columns = columns, nameRight = nameRight, head = frame and frame.farms.head } end

ns.Slash.Register("farm", function(rest)
	local word = strtrim((rest or ""):lower())
	Guard(Win.Open)((word == "farms" or word == "history") and word or nil)
end, "the Farming window: what is worth farming and your own runs", "[history]")
