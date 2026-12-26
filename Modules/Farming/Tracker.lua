-- The farming block among the objectives (docs/superpowers/specs/2026-12-22-farming-design.md, part 2; look
-- docs/mockups/farming-v5, approved 2026-12-22). There while a farm is started or paused, gone after Stop: no idle row,
-- no option for one (the user, twice). 250 wide:
--   the header: Farming; pause / continue, reset, the cogwheel (its menu: what counts, dock, lock, stop, the window), fold
--   the farm's (or the zone's) name, at the right why no time counts now (Paused, AFK, Dead, Resting)
--   Time, Gold, Gold/hr; one row per counted kind with its number and its gold; the loot, eight 24 px icons a line
-- What is counted (Farms.lua F.Count) is shared with the window: a kind switched off is hidden and out of every sum here,
-- still recorded (Recorder.lua), so it is back when it is switched on. The kind rows always add up to Gold.
-- Worth: Price.lua's verdict per item, as the farm list's.
-- Cost: nothing at login; made at the first start. It redraws when the recorder changes, and its three numbers once a
-- second while it shows.
local _, ns = ...

local Tr = {}
ns.FarmTracker = Tr

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, T, F, D = ns.FarmLists, ns.FarmTip, ns.Farms, ns.DarkPanel
local C = D.C

local WIDTH, HEAD, PLACE, NUMS, ROW, SLOT = 250, 26, 22, 46, 21, 24
local PER_LINE, SLOT_LINES, SLOT_GAP = 8, 3, 5
local MIN_RATE = 60 -- a rate waits for a minute of farming time (from seconds it is noise)
Tr.WIDTH, Tr.MIN_RATE = WIDTH, MIN_RATE
local PAUSE_WORD = { hand = "Paused", afk = "AFK", dead = "Dead", rest = "Resting", wait = "Starts at first loot" }

-- Placement: records, never part of a profile or a page's reset.
for _, key in ipairs({ "farmTrackerDock", "farmTrackerLocked", "farmTrackerPoint", "farmCount", "farmLast" }) do ns.RECORDS[key] = true end
local function FarmDB() return ns.GetDB and ns.GetDB("farming") or {} end
local function DockedHere() return FarmDB().farmTrackerDock ~= false end
local function LockedHere() return FarmDB().farmTrackerLocked == true end

local tracker, ticker
local collapsed = false
local width = WIDTH
local sums, drawnPause

local function Running() return ns.FarmRecorder.Running() end
local function Request() if ns.TrackerDock then ns.TrackerDock.Request() end end

--------------------------------------------------------------------------------
-- A session's numbers (no frames: History.lua and docs/harness read them too)
--------------------------------------------------------------------------------

-- What a record is worth: { items, greys, coin, total (all kinds), unknown = item kinds without a value, each / how /
-- quality = { [id] = ... }, kinds = { [kind] = copper }, got = { [kind] = { [id] = count } } }. The kinds: what the sources
-- say; everything no gathering source holds (rolled items, shared coin, clams, chests) is Loot, so they add up to total.
function Tr.Sums(rec)
	local info = ns.FarmModel.Deps().info
	local out = { items = 0, greys = 0, coin = rec.coin or 0, each = {}, how = {}, quality = {}, unknown = 0, kinds = {}, got = {} }
	local rest = {}
	for id, n in pairs(rec.items or {}) do
		local quality, vendor = info(id)
		local item = ns.FarmPrice.Item(id, quality, vendor)
		local each = item.each
		out.quality[id], out.each[id], out.how[id] = quality, each, item.state
		rest[id] = n
		if not each then out.unknown = out.unknown + 1
		elseif quality == 0 then out.greys = out.greys + each * n
		else out.items = out.items + each * n end
	end
	out.total = out.items + out.greys + out.coin
	local loot = out.total
	for key, src in pairs(rec.src or {}) do
		local kind = F.KIND_OF[ns.FarmRecorder.ParseSource(key) or ""]
		if kind then
			local gold, got = src.c or 0, out.got[kind] or {}
			out.got[kind] = got
			for id, n in pairs(src.i or {}) do
				n = math.min(n, rest[id] or 0)
				if n > 0 then
					rest[id] = rest[id] - n
					got[id] = (got[id] or 0) + n
					gold = gold + (out.each[id] or 0) * n
				end
			end
			out.kinds[kind] = (out.kinds[kind] or 0) + gold
			loot = loot - gold
		end
	end
	out.kinds.loot, out.got.loot = math.max(0, loot), {}
	for id, n in pairs(rest) do if n > 0 then out.got.loot[id] = n end end
	return out
end

local function Many(n, one, more) return ("%d %s"):format(n, n == 1 and one or more) end
-- What a kind row says beside its name, from the record's tries: "63 kills", "52 skins", "12 gathered".
function Tr.KindText(rec, kind)
	local t = rec.tries or {}
	if kind == "loot" then
		local other = (t.k or 0) + (t.o or 0)
		if (t.d or 0) == 0 and other > 0 then return Many(other, "opened", "opened") end
		return Many(t.d or 0, "kill", "kills")
	end
	if kind == "skin" then return Many(t.s or 0, "skin", "skins") end
	if kind == "fish" then return Many((t.f or 0) + (t.p or 0), "catch", "catches") end
	return Many(t[F.SESSION[kind]] or 0, "gathered", "gathered")
end
local function Tries(rec, kind)
	local t, n = rec.tries or {}, 0
	for letter, count in pairs(t) do if (F.KIND_OF[letter] or "loot") == kind then n = n + count end end
	return n
end
-- The kinds of a record that hold something, in the window's order; on: only the counted ones.
function Tr.Kinds(rec, s, on)
	local out = {}
	for _, kind in ipairs(F.KINDS) do
		if (not on or on[kind]) and (Tries(rec, kind) > 0 or (s.kinds[kind] or 0) > 0 or next(s.got[kind] or {})) then out[#out + 1] = kind end
	end
	return out
end
-- The gold and the items (no greys, the most worth first) of the counted kinds (on nil: all).
function Tr.Counted(s, on)
	local gold, counts, items = 0, {}, {}
	for _, kind in ipairs(F.KINDS) do
		if not on or on[kind] then
			gold = gold + (s.kinds[kind] or 0)
			for id, n in pairs(s.got[kind] or {}) do counts[id] = (counts[id] or 0) + n end
		end
	end
	for id, n in pairs(counts) do
		-- (a quality not known yet counts as not grey)
		if s.quality[id] ~= 0 then items[#items + 1] = { item = id, count = n, worth = (s.each[id] or 0) * n } end
	end
	table.sort(items, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		if a.count ~= b.count then return a.count > b.count end
		return a.item < b.item
	end)
	return gold, items
end

local function RateHours(rec)
	local seconds = ns.FarmRecorder.ActiveSeconds(rec)
	return seconds >= MIN_RATE and seconds / 3600 or nil
end

--------------------------------------------------------------------------------
-- Start and pause (the window's button, the block's, the key binding)
--------------------------------------------------------------------------------

-- Remembers the farm last chosen, per character: the key binding starts there.
local function Last()
	local db = FarmDB()
	db.farmLast = type(db.farmLast) == "table" and db.farmLast or {}
	return db.farmLast
end
-- Starts at a farm (Farms.lua), or without one at the last chosen, else under the zone's name. A run under way is saved first.
function Tr.Start(farm)
	local R = ns.FarmRecorder
	if not R.Enabled() then return end
	local at, kind
	if farm then
		at = { key = farm.key, name = farm.name }
		local on = F.Count()
		kind = farm.gather and F.SESSION[farm.gather] or farm.water and "f" or (on.skin and not on.loot) and "s" or "d"
		at.kind = kind
		Last()[ns.CharacterKey()] = at
	else
		at = Last()[ns.CharacterKey()]
		kind = at and at.kind
		if not at then
			local zone = Plain(ns.Call(GetRealZoneText), "string")
			at = zone and zone ~= "" and { name = zone } or nil
		end
	end
	if R.Running() then R.Stop() end
	R.Start(kind, at)
	Tr.Refresh(true)
end
function Tr.Stop()
	ns.FarmRecorder.Stop()
	Tr.Refresh(true)
end
-- Not running: starts; running: pauses or goes on. It never stops a run.
function Tr.Toggle()
	local R = ns.FarmRecorder
	if not R.Enabled() then return end
	local rec = Running()
	if not rec then Tr.Start() return end
	if R.PausedWhy(rec) == "hand" then R.Continue() else R.Pause() end
end

BINDING_NAME_SPOOKIEUI_FARMING = "Start or pause farming"
SpookieUI_ToggleFarming = Guard(function() Tr.Toggle() end)

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local HOW_WORD = { ah = "Each (Auction House)", usual = "Each (usual price)", odd = "Each (vendor, odd price)" }

local function SlotTip(self)
	local rec, id = Running(), self.item
	if not (rec and id and sums) then return end
	local name, icon = L.Deps().item(id)
	local n = self.count or 0
	local hours = RateHours(rec)
	local each = sums.each[id]
	local from = {}
	for _, kind in ipairs(F.KINDS) do if (sums.got[kind] or {})[id] then from[#from + 1] = F.KIND_NAME[kind] end end
	local market = T.Market(id)
	T.Show(self, "ANCHOR_LEFT", {
		title = T.Icon(icon, 16) .. " " .. (name or ("Item " .. id)),
		sub = table.concat(from, ", "),
		sections = {
			{ head = "This run", rows = {
				{ "Looted", tostring(n), hours and T.Grey(T.Whole(n / hours) .. "/hr") or nil },
				{ HOW_WORD[sums.how[id]] or "Each (vendor)", each and T.Coins(each) or T.Grey("no price") },
				{ "Total", each and T.Coins(each * n) or T.Grey("-") },
			} },
			{ head = "Market", rows = {
				{ "Listed now", market and T.Listed(market.listed) or T.Grey("-") },
				{ "7 days", market and market.spark and { spark = market.spark } or T.Grey("-") },
			} },
		},
		foot = T.ScanLine(market and market.at) or T.Grey("No AH scan yet"),
	})
end

local function TotalsTip(self)
	local rec = Running()
	if not (rec and sums) then return end
	local seconds = ns.FarmRecorder.ActiveSeconds(rec)
	local paused = rec.waiting and 0 or math.max(0, GetServerTime() - rec.start - seconds)
	local gold = { { "Items", T.Coins(sums.items) }, { "Grey items", T.Coins(sums.greys) }, { "Money", T.Coins(sums.coin) } }
	if sums.unknown > 0 then gold[#gold + 1] = { T.Grey("No price yet"), T.Grey(Many(sums.unknown, "item", "items")) } end
	local sections = { { head = "Time", rows = { { "Farming", T.Clock(seconds) }, { "Paused", T.Clock(paused) } } }, { head = "Gold, all kinds", rows = gold } }
	local free = ns.Bags and ns.Bags.FreeTotal and ns.Bags.FreeTotal({ reagent = false })
	if free then sections[#sections + 1] = { head = "Bags", rows = { { "Free slots", tostring(free) } } } end
	local more = tracker.more or {}
	if #more > 0 then
		local rows = {}
		for _, it in ipairs(more) do
			local name, icon = L.Deps().item(it.item)
			rows[#rows + 1] = { T.Icon(icon, 16) .. " " .. (name or ("Item " .. it.item)), tostring(it.count) }
		end
		sections[#sections + 1] = { head = "More loot", rows = rows }
	end
	T.Show(self, "ANCHOR_LEFT", { title = (rec.farm and rec.farm.name) or "Farming", sub = "Since " .. date("%H:%M", rec.start), sections = sections })
end

--------------------------------------------------------------------------------
-- The block
--------------------------------------------------------------------------------

local Place, Outline, SetWidth -- below

local function Header(f)
	f.head = CreateFrame("Button", nil, f)
	f.head:SetPoint("TOPLEFT")
	f.head:SetPoint("TOPRIGHT")
	f.head:SetHeight(HEAD)
	f.head.bg = D.Tex(f.head, "BACKGROUND")
	f.head.bg:SetAllPoints()
	D.Gradient(f.head.bg, "HORIZONTAL", { 40 / 255, 30 / 255, 18 / 255, 0.96 }, { 58 / 255, 42 / 255, 24 / 255, 0.9 })
	f.head.line = D.Tex(f.head, "BORDER", 0, D.Rgb("#8d6f3a"))
	f.head.line:SetPoint("BOTTOMLEFT")
	f.head.line:SetPoint("BOTTOMRIGHT")
	f.head.line:SetHeight(1)
	f.title = D.Shadowed(D.Font(f.head, 14, C.gold))
	f.title:SetPoint("LEFT", 9, 0)
	f.title:SetText("Farming")
	f.head:SetScript("OnClick", Guard(function() if ns.FarmWindow then ns.FarmWindow.Toggle() end end))
	-- from the right: fold, cogwheel, reset, pause
	local before
	local function Button(icon, hint, click)
		local b = D.IconButton(f.head, icon, 20)
		if before then b:SetPoint("RIGHT", before, "LEFT", -1, 0) else b:SetPoint("RIGHT", -4, 0) end
		before = b
		D.Hint(b, hint)
		b:SetScript("OnClick", Guard(click))
		return b
	end
	f.fold = Button("Minus", "Fold", function()
		collapsed = not collapsed
		Tr.Draw()
		Request()
	end)
	f.cog = Button("Cog", "Settings", function(self)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		f.menu:Toggle(self)
	end)
	f.reset = Button("Reset", "Save and start from zero", function() ns.FarmRecorder.Reset() end)
	f.pause = Button("Pause", "Pause", function(self)
		Tr.Toggle()
		if GameTooltip:IsOwned(self) then GameTooltip:SetText(self.hint, 1, 1, 1) GameTooltip:Show() end
	end)
end

local function CogMenu(f)
	local items = { { head = "Count" } }
	for _, kind in ipairs(F.KINDS) do
		items[#items + 1] = { tick = F.KIND_NAME[kind], get = function() return F.Count()[kind] end, click = function() F.SetCount(kind, not F.Count()[kind]) end }
	end
	items[#items + 1] = { head = "Block" }
	items[#items + 1] = { tick = "Dock to objectives", get = DockedHere, click = Guard(function() Tr.SetDock(not DockedHere()) f.menu:Close() end) }
	-- (docked it has no place of its own to lock)
	items[#items + 1] = { tick = "Lock position", get = LockedHere, click = function() Tr.SetLocked(not LockedHere()) end, shown = function() return not DockedHere() end }
	items[#items + 1] = { head = "Farming" }
	items[#items + 1] = { text = "Stop and save", click = Guard(function() Tr.Stop() end) }
	items[#items + 1] = { text = "Open Farming", click = Guard(function() ns.FarmWindow.Open() end) }
	f.menu = D.Menu(f, 176, items)
	f.menu:SetFrameStrata("DIALOG")
	f.menu.onChange = function(open) f.cog:Look(open and "on" or "normal") end
end

local NUMBERS = { { "Time", 0, 70 }, { "Gold", 70 }, { "Gold/hr", nil, 74 } } -- label, x, width

local function Build()
	local f = CreateFrame("Frame", "SpookieUIFarmingTracker", UIParent)
	f:SetSize(WIDTH, 104)
	f:SetClampedToScreen(true)
	f:Hide()
	Header(f)
	f.body = CreateFrame("Frame", nil, f)
	f.body:SetPoint("TOPLEFT", 0, -HEAD)
	f.body:SetPoint("BOTTOMRIGHT")
	f.body.bg = D.Tex(f.body, "BACKGROUND", 0, D.Rgb("#0f0c0a"), 0.86)
	f.body.bg:SetAllPoints()
	local function Line(y)
		local t = D.Tex(f.body, "BORDER", 0, C.line2)
		t:SetHeight(1)
		t:SetPoint("TOPLEFT", 0, -y)
		t:SetPoint("TOPRIGHT", 0, -y)
		return t
	end
	-- the place and the three numbers: one hover area, the run's totals
	f.info = CreateFrame("Frame", nil, f.body)
	f.info:SetPoint("TOPLEFT")
	f.info:SetPoint("TOPRIGHT")
	f.info:SetHeight(PLACE + NUMS)
	f.info:EnableMouse(true)
	f.info:SetScript("OnEnter", Guard(TotalsTip))
	f.info:SetScript("OnLeave", function(self) T.Hide(self) end)
	f.place = D.Shadowed(D.Font(f.info, 12, C.white))
	f.place:SetPoint("LEFT", f.info, "TOPLEFT", 9, -PLACE / 2)
	f.place:SetJustifyH("LEFT")
	f.state = D.Shadowed(D.Font(f.info, 12, C.gold))
	f.state:SetPoint("RIGHT", f.info, "TOPRIGHT", -9, -PLACE / 2)
	Line(PLACE - 1)
	Line(PLACE + NUMS - 1)
	f.numbers = {}
	for i, def in ipairs(NUMBERS) do
		local cell = CreateFrame("Frame", nil, f.info)
		cell:SetHeight(NUMS)
		if i == 3 then cell:SetPoint("TOPRIGHT", -9, -PLACE) else cell:SetPoint("TOPLEFT", i == 1 and 9 or def[2] + 9, -PLACE) end
		if def[3] then cell:SetWidth(def[3]) else cell:SetPoint("RIGHT", f.info, "RIGHT", -83, 0) end
		local pad = i == 1 and 0 or 9
		cell.label = D.Shadowed(D.Font(cell, 10, C.soft))
		cell.label:SetPoint("TOPLEFT", pad, -7)
		cell.label:SetText(def[1])
		if i > 1 then
			local v = D.Tex(cell, "BORDER", 0, C.line)
			v:SetWidth(1)
			v:SetPoint("TOPLEFT", 0, -6)
			v:SetPoint("BOTTOMLEFT", 0, 6)
		end
		cell.value = D.NumberText(cell, 16, C.white, true)
		cell.value.frame:SetPoint("TOPLEFT", pad, -20)
		f.numbers[i] = cell
	end
	f.rows, f.slots = {}, {}
	f.rowsLine = Line(0)
	CogMenu(f)
	-- undocked and unlocked: dragged by its header
	f:SetMovable(true)
	f.head:RegisterForDrag("LeftButton")
	f.head:SetScript("OnDragStart", Guard(function()
		if DockedHere() or LockedHere() or InCombatLockdown() then return end
		f.dragging = true
		f:StartMoving()
	end))
	f.head:SetScript("OnDragStop", Guard(function()
		if not f.dragging then return end
		f:StopMovingOrSizing()
		f.dragging = false
		local left, top = Plain(f:GetLeft(), "number"), Plain(f:GetTop(), "number")
		if left and top then FarmDB().farmTrackerPoint = { x = left, y = top } end
		Place()
	end))
	-- the unlocked outline (the dungeon run window's: 1 dashed, 6 outside)
	f.dash = {}
	for i = 1, 4 do
		local t = f:CreateTexture(nil, "BORDER", nil, 3)
		t:SetTexture(D.MEDIA .. (i <= 2 and "DashH.png" or "DashV.png"))
		t:SetVertexColor(C.dash[1], C.dash[2], C.dash[3])
		if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
		f.dash[i] = t
	end
	-- (a 512-long dashed strip: each side takes as much of it as it is long)
	f:HookScript("OnSizeChanged", function(_, w, h)
		w, h = Plain(w, "number") or WIDTH, Plain(h, "number") or 104
		for i = 1, 2 do f.dash[i]:SetTexCoord(0, math.min(1, (w + 12) / 512), 0, 1) end
		for i = 3, 4 do f.dash[i]:SetTexCoord(0, 1, 0, math.min(1, (h + 12) / 512)) end
	end)
	f.dash[1]:SetPoint("TOPLEFT", -6, 6) f.dash[1]:SetPoint("TOPRIGHT", 6, 6)
	f.dash[2]:SetPoint("BOTTOMLEFT", -6, -6) f.dash[2]:SetPoint("BOTTOMRIGHT", 6, -6)
	f.dash[3]:SetPoint("TOPLEFT", -6, 6) f.dash[3]:SetPoint("BOTTOMLEFT", -6, -6)
	f.dash[4]:SetPoint("TOPRIGHT", 6, 6) f.dash[4]:SetPoint("BOTTOMRIGHT", 6, -6)
	tracker = f
	return f
end

-- A kind row (History's detail draws the same): icon, name, its number, its gold.
function Tr.KindRow(parent, size, pad)
	size, pad = size or 16, pad or 9
	local r = CreateFrame("Frame", nil, parent)
	r:SetHeight(ROW)
	r.icon = D.Icon(r, size)
	r.icon:SetPoint("LEFT", pad, 0)
	r.name = D.Shadowed(D.Font(r, 12, C.white))
	r.name:SetPoint("LEFT", r.icon, "RIGHT", size > 16 and 8 or 7, 0)
	r.count = D.Shadowed(D.Font(r, 11, C.place))
	r.count:SetPoint("LEFT", r.name, "RIGHT", 6, 0)
	r.gold = D.Shadowed(D.Font(r, 12, C.white))
	r.gold:SetPoint("RIGHT", -pad, 0)
	function r:Set(rec, kind, gold)
		self.kind = kind
		self.icon:SetTexture(F.KIND_ICON[kind])
		self.name:SetText(F.KIND_NAME[kind])
		self.count:SetText(Tr.KindText(rec, kind))
		self.gold:SetText(D.CoinText(gold))
	end
	return r
end

local function Slot(i)
	local s = tracker.slots[i]
	if s then return s end
	s = CreateFrame("Button", nil, tracker.body)
	s:SetSize(SLOT, SLOT)
	s.icon = D.Icon(s, SLOT)
	s.icon:SetAllPoints()
	D.Edge(s, "OVERLAY", 0, { 0, 0, 0 }, 0)
	s.text = D.Font(s, 12, C.white, "OVERLAY", "OUTLINE")
	s.text:SetPoint("BOTTOMRIGHT", -1, 1)
	s:SetScript("OnEnter", Guard(SlotTip))
	s:SetScript("OnLeave", function(self) T.Hide(self) end)
	-- Right-click: take the item out of this run (Recorder.RemoveItem); the menu's row is the confirmation.
	s:RegisterForClicks("RightButtonUp")
	s:SetScript("OnClick", Guard(function(self)
		local rec, id = Running(), self.item
		if not (rec and id and ns.ContextMenu) then return end
		T.Hide(self)
		local name = L.Deps().item(id)
		ns.ContextMenu(self, function(_, root)
			root:CreateTitle(name or ("Item " .. id))
			root:CreateButton("Remove from this run", function() ns.FarmRecorder.RemoveItem(rec.id, id) end)
		end)
	end))
	tracker.slots[i] = s
	return s
end

-- A gold amount as number parts: gold and silver, gold alone from 1000 on (the cell's width).
local function GoldParts(copper) return ns.DungeonWindowModel.CoinParts(copper, copper >= 10000000) end
local shownGold = 0

local function DrawNumbers(rec)
	local n = tracker.numbers
	n[1].value:Set({ { T.Clock(ns.FarmRecorder.ActiveSeconds(rec)) } })
	n[2].value:Set(GoldParts(shownGold))
	local hours = RateHours(rec)
	n[3].value:Set(hours and ns.DungeonWindowModel.CoinParts(shownGold / hours, true) or { { "-" } })
end

-- Redraws the block from the running session (loot, a pause, a switch).
function Tr.Draw()
	local rec = Running()
	if not (tracker and rec) then return end
	local f = tracker
	sums = Tr.Sums(rec)
	local on = F.Count()
	local gold, items = Tr.Counted(sums, on)
	shownGold = gold
	drawnPause = ns.FarmRecorder.PausedWhy(rec) or false
	local hand = drawnPause == "hand"
	f.pause:SetIcon(hand and "Play" or "Pause")
	f.pause.hint = hand and "Continue" or "Pause"
	f.fold:SetIcon(collapsed and "Plus" or "Minus")
	f.fold.hint = collapsed and "Show" or "Fold"
	f.body:SetShown(not collapsed)
	if collapsed then f:SetHeight(HEAD) return end
	local state = PAUSE_WORD[drawnPause] or ""
	f.state:SetText(state)
	local place = rec.farm and rec.farm.name
	if not place then
		local id = tonumber(ns.FarmModel.MainPlace(rec) or "")
		place = id and L.Deps().zone(id) or "Farming"
	end
	D.FitText(f.place, place, width - 18 - (state ~= "" and D.Measure(12, state) + 8 or 0), 12)
	local color = (drawnPause and drawnPause ~= "wait") and C.dim or C.white
	for _, cell in ipairs(f.numbers) do
		if cell.value.color ~= color then
			cell.value.color = color
			for _, fs in ipairs(cell.value.fs) do fs:SetTextColor(color[1], color[2], color[3]) end
		end
	end
	DrawNumbers(rec)
	local y = PLACE + NUMS
	local kinds = Tr.Kinds(rec, sums, on)
	if #kinds > 0 then y = y + 3 end
	for i, kind in ipairs(kinds) do
		local r = f.rows[i]
		if not r then r = Tr.KindRow(f.body) f.rows[i] = r end
		r:Set(rec, kind, sums.kinds[kind] or 0)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", 0, -y)
		r:SetPoint("TOPRIGHT", 0, -y)
		r:Show()
		y = y + ROW
	end
	for i = #kinds + 1, #f.rows do f.rows[i]:Hide() end
	if #kinds > 0 then y = y + 3 end
	-- at most three lines of icons; the rest are named in the totals' tooltip
	f.more = {}
	for i = PER_LINE * SLOT_LINES + 1, #items do f.more[#f.more + 1] = items[i] end
	local count = math.min(#items, PER_LINE * SLOT_LINES)
	f.rowsLine:SetShown(#kinds > 0 and count > 0)
	f.rowsLine:ClearAllPoints()
	f.rowsLine:SetPoint("TOPLEFT", 0, -y)
	f.rowsLine:SetPoint("TOPRIGHT", 0, -y)
	local step = (width - 18 - SLOT) / (PER_LINE - 1)
	for i = 1, count do
		local it, s = items[i], Slot(i)
		local _, icon = L.Deps().item(it.item)
		s.item, s.count = it.item, it.count
		s.icon:SetTexture(icon)
		s.text:SetText(it.count > 1 and tostring(it.count) or "")
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", math.floor(9 + ((i - 1) % PER_LINE) * step + 0.5), -(y + 8 + math.floor((i - 1) / PER_LINE) * (SLOT + SLOT_GAP)))
		s:Show()
	end
	for i = count + 1, #f.slots do f.slots[i]:Hide() end
	if count > 0 then y = y + 8 + math.ceil(count / PER_LINE) * (SLOT + SLOT_GAP) - SLOT_GAP + 9 end
	f:SetHeight(HEAD + y)
end

-- Every second: the clock and gold/hr; a whole redraw when the pause changed.
local function Tick()
	local rec = Running()
	if not (tracker and rec) then Tr.Refresh() return end
	if (ns.FarmRecorder.PausedWhy(rec) or false) ~= drawnPause then
		Tr.Draw()
		Request()
	elseif not collapsed and not drawnPause then
		DrawNumbers(rec)
	end
end
Tr.Tick = Tick

--------------------------------------------------------------------------------
-- Where it stands
--------------------------------------------------------------------------------

function Outline()
	if not tracker then return end
	local show = not DockedHere() and not LockedHere()
	for _, t in ipairs(tracker.dash) do t:SetShown(show) end
end

function Place()
	Outline()
	if DockedHere() and ns.TrackerDock and ns.TrackerDock.Place("farming") then return end
	if DockedHere() then
		tracker:ClearAllPoints()
		tracker:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -330, -400)
		return
	end
	-- undocked: where it was dragged; the first time the middle of the screen
	local db = FarmDB()
	local pt = db.farmTrackerPoint
	if not pt then
		local w, h = UIParent:GetWidth() or 1024, UIParent:GetHeight() or 768
		pt = { x = math.floor((w - (tracker:GetWidth() or WIDTH)) / 2), y = math.floor((h + (tracker:GetHeight() or 104)) / 2) }
		db.farmTrackerPoint = pt
	end
	tracker:ClearAllPoints()
	tracker:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y)
end

-- Docking and undocking move a plain frame (no secure part): fine in combat too.
function Tr.SetDock(on)
	local db = FarmDB()
	db.farmTrackerDock = on and true or false
	if not on and db.farmTrackerLocked == nil then db.farmTrackerLocked = false end
	if tracker and tracker:IsShown() then
		local Hook = ns.Hook
		if Hook and Hook.Animate then
			Hook.Animate(tracker, "dock", 0.14 * 4, 0, function(p) tracker:SetAlpha(1 - p) end, function()
				Place()
				if not on then SetWidth(nil) end
				Request()
				Hook.Animate(tracker, "dock", 0.2 * 4, 0, function(p) tracker:SetAlpha(p) end, nil, nil, true)
			end, Hook.EaseIn, true)
		else
			Place()
		end
	end
	Request()
end
function Tr.SetLocked(on)
	FarmDB().farmTrackerLocked = on and true or false
	Outline()
end
function Tr.Docked() return DockedHere() end

function SetWidth(w)
	w = w and math.max(230, math.min(400, w)) or WIDTH
	if w == width or not tracker then width = w return end
	width = w
	tracker:SetWidth(w)
	if tracker:IsShown() then Tr.Draw() end
end

local leaving = false
-- Shows the block while a session runs and the feature is on, hides it otherwise. animate: the player's click (Start,
-- Stop): it arrives or leaves; else it just shows or hides.
function Tr.Refresh(animate)
	local Hook = ns.Hook
	local rec = ns.FarmRecorder.Enabled() and Running() or nil
	local hidden = ns.TrackerDock and ns.TrackerDock.Hidden("farming")
	-- the dungeon run window shows the same inside an instance (the user 2026-12-19: "..."): only the block hides, the recorder goes on
	if ns.DungeonWindow and ns.DungeonWindow.Showing and ns.DungeonWindow.Showing() then hidden = true end
	if not rec or hidden then
		if ticker then ticker:Cancel() ticker = nil end
		if tracker and tracker:IsShown() and not leaving then
			if animate and not hidden and Hook and Hook.Animate then
				leaving = true
				Hook.Animate(tracker, "leave", 0.14, 0, function(p) tracker:SetAlpha(1 - p) end, function()
					leaving = false
					tracker:Hide()
					tracker:SetAlpha(1)
					Request()
				end, Hook.EaseIn, true)
			else
				tracker:Hide()
				Request()
			end
		end
		return
	end
	if not tracker then Build() tracker:SetWidth(width) end
	if leaving and ns.Motion then ns.Motion.Stop(tracker, "leave") leaving = false tracker:SetAlpha(1) end
	local was = tracker:IsShown()
	Tr.Draw()
	if not was then
		Place()
		tracker:Show()
		if animate and Hook and Hook.Animate then
			local point, rel, relPoint, x, y = tracker:GetPoint(1)
			tracker.arriveUntil = (tonumber(GetTime()) or 0) + 0.25
			Hook.Animate(tracker, "arrive", 0.2, 0, function(p)
				tracker:SetAlpha(p)
				tracker:ClearAllPoints()
				tracker:SetPoint(point, rel, relPoint, x, y - 6 * (1 - p))
			end, function()
				tracker.arriveUntil = nil
				Request()
			end, nil, true)
		end
	end
	if not ticker and C_Timer and C_Timer.NewTicker then ticker = C_Timer.NewTicker(1, Guard(Tick)) end
	Request()
end

-- The recorder changed (loot, a pause, a session started or stopped elsewhere): the block redraws, or shows / hides.
ns.FarmRecorder.OnChange(Guard(function()
	if tracker and tracker:IsShown() and Running() then
		Tr.Draw()
		Request()
	elseif tracker or (ns.FarmRecorder.Enabled() and Running()) then
		Tr.Refresh()
	end
end))

function Tr.Frame() return tracker end
function Tr.Ticking() return ticker ~= nil end

if ns.TrackerDock then
	-- Order: the game's quests, Library Books (1), the Sleeping Bag (1.5), the dungeon quests (2), this block.
	ns.TrackerDock.Register("farming", {
		order = 3,
		frame = function() return tracker end,
		docked = function() return ns.FarmRecorder.Enabled() and DockedHere() end,
		refresh = function() Tr.Refresh() end,
		width = SetWidth,
	})
end
