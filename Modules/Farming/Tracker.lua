-- Farming's session block (wave 2 of docs/plans/2026-11-20-farming-build.md; spec docs/mockups/farming-2026-11-20.md
-- "Session tracker block", still farming-2026-11-20-session.png): docked under the objective tracker
-- (Modules/Guide/TrackerDock.lua, after Library Books, the Sleeping Bag and the dungeon quests), shown only while a
-- session runs. Icons only - the one place in Farming without names; each icon's name is in its tooltip:
--   header  "Farming" (the tracker header's art and font); a click opens the window, the minus folds the lines
--   line 1  [pocket watch] the farming time, then a count per kind looted ([skull] kills, [pelt] skins, [herb] herbs,
--           [pick] nodes, [rod] catches); while paused the time greys and "Paused: resting" (AFK, dead) stands instead
--   line 2  the gold so far (every item at its worth, greys at the vendor's, the corpses' money) and gold/hr beside it
--   line 3  the loot as bag slots: each item's icon with its count on it (greys left out: their worth is in the gold),
--           the most worth first, as many to a line as the width holds
-- Tooltips (GameTooltip grid, Tip.lua): a slot - the item, "From: Kills / Skinning", This session (Looted 23 33/hr,
-- Each (AH - 5%), Total, Gold/hr, Share of gold), Market (Listed now, 7 days), the scan's age; lines 1 and 2 - the
-- session's totals (Time: farming, paused; Counts and the main kind's pace; Gold: items, greys, money from corpses,
-- total, gold/hr; Bags: free slots).
-- Motion: arrives 200 ms fading in from 6 lower when a session starts, leaves fading out in 140 ms when it stops (the
-- player's click; nothing at a login or in combat); the numbers change in place, nothing moves.
-- Cost: built at the first session, never at login; one 1 s ticker while it shows (the clock, and a redraw when the
-- pause state changed: a rest-area pause starts by time alone), cancelled when it hides. The data redraws on the
-- recorder's change callback (Recorder.lua R.OnChange: once per frame of changes), not by polling.
local _, ns = ...

local Tr = {}
ns.FarmTracker = Tr

local Guard = ns.Guard("farming")
local Plain = ns.Plain
local L, T = ns.FarmLists, ns.FarmTip

local HEADER_ATLAS = "ui-questtracker-secondary-objective-header"
local COLLAPSE_ATLAS, EXPAND_ATLAS = "ui-questtrackerbutton-secondary-collapse", "ui-questtrackerbutton-secondary-expand"
local COLLAPSE_FILE, EXPAND_FILE = "Interface\\Buttons\\UI-MinusButton-Up", "Interface\\Buttons\\UI-PlusButton-Up"
local LINE1_Y, LINE2_Y, SLOTS_Y = 32, 56, 78
local ICON, SLOT, SLOT_STEP = 18, 24, 28
local SLOT_LINES = 2
local WIDTH = 250
-- What each kind's count is (the tooltip's words) and its icon, in the order line 1 shows them.
-- A pool's catch ("p", Recorder.lua) counts with fishing everywhere in the block: one rod, one count.
local KINDS = { "d", "s", "h", "m", "f", "k", "o" }
local SAME = { p = "f" }
local function Tries(rec, kind)
	local t = rec.tries or {}
	local n = t[kind] or 0
	for other, as in pairs(SAME) do if as == kind then n = n + (t[other] or 0) end end
	return n
end
local KIND_ICON = { d = L.ICON.kills, s = L.ICON.skins, h = L.ICON.herbs, m = L.ICON.ore, f = L.ICON.casts, k = L.ICON.loot, o = L.ICON.chest }
local KIND_WORD = { d = "Kills", s = "Skinned", h = "Herbs", m = "Nodes", f = "Catches", k = "Picked", o = "Chests" }
-- (c: opened from the bags - a clam, a junkbox; a source word only, never a count on line 1)
local FROM_WORD = { d = "Kills", s = "Skinning", h = "Herbalism", m = "Mining", f = "Fishing", k = "Pick Pocket", o = "Chests", c = "Opened" }
local PER_HOUR = { d = "Kills/hr", s = "Skins/hr", h = "Herbs/hr", m = "Nodes/hr", f = "Catches/hr", k = "Picks/hr", o = "Chests/hr" }
local PAUSE_WORD = { afk = "AFK", dead = "dead", rest = "resting" }
Tr.KIND_WORD = KIND_WORD

local tracker, ticker
local collapsed = false
local width = WIDTH
local sums -- the drawn session's worth: { total, items, greys, coin, each = { [id] = copper }, quality = { [id] = q } }

local function Running() return ns.FarmRecorder.Running() end
local function Font(parent, template, color)
	local fs = parent:CreateFontString(nil, "OVERLAY", template)
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	fs:SetWordWrap(false)
	return fs
end
local function Look(texture, atlas, file)
	local Hook = ns.Hook
	if Hook and Hook.Look then return Hook.Look(texture, atlas, file) end
	texture:SetTexture(file)
	return true
end
local function Trim(texture) texture:SetTexCoord(0.07, 0.93, 0.07, 0.93) end

--------------------------------------------------------------------------------
-- The session's numbers
--------------------------------------------------------------------------------

-- Worth of everything looted, split as the totals tooltip says it.
local function Sums(rec)
	local M = ns.FarmModel
	local deps = M.Deps()
	local out = { items = 0, greys = 0, coin = rec.coin or 0, each = {}, how = {}, quality = {}, unknown = 0 }
	for id, n in pairs(rec.items or {}) do
		local quality = deps.info(id)
		out.quality[id] = quality
		local each, how = M.ItemValue(id, deps)
		out.each[id], out.how[id] = each, how
		if each then
			if quality == 0 then out.greys = out.greys + each * n else out.items = out.items + each * n end
		else
			out.unknown = out.unknown + 1
		end
	end
	out.total = out.items + out.greys + out.coin
	return out
end
Tr.Sums = Sums

-- Every per-hour number of the block and its tooltips waits for a minute of farming time (a rate from seconds is noise).
local MIN_RATE = 60
local function RateHours(rec)
	local seconds = ns.FarmRecorder.ActiveSeconds(rec)
	if seconds < MIN_RATE then return nil end
	return seconds / 3600
end
Tr.MIN_RATE = MIN_RATE
-- Why the session counts no time now (AFK, dead, a rest area after its idle time: Recorder.PausedWhy), or nil.
local function PausedWhy(rec)
	local R = ns.FarmRecorder
	if R.PausedWhy then return R.PausedWhy(rec) end
	return rec.pausedAt and (rec.pauseWhy or "afk") or nil
end
local drawnPause

-- The slots: items that are not grey (a quality not yet known counts as not grey), the most worth first.
local function Slots(rec)
	local out = {}
	for id, n in pairs(rec.items or {}) do
		if sums.quality[id] ~= 0 then out[#out + 1] = { item = id, count = n, worth = (sums.each[id] or 0) * n } end
	end
	table.sort(out, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		if a.count ~= b.count then return a.count > b.count end
		return a.item < b.item
	end)
	return out
end
Tr.Slots = function(rec) if not sums then sums = Sums(rec) end return Slots(rec) end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local function SlotTip(self)
	local rec = Running()
	local id = self.item
	if not (rec and id) then return end
	local deps = L.Deps()
	local name, icon = deps.item(id)
	local from = {}
	for key, s in pairs(rec.src or {}) do
		local kind = ns.FarmRecorder.ParseSource(key)
		kind = SAME[kind] or kind
		if s.i and s.i[id] and kind and FROM_WORD[kind] then from[FROM_WORD[kind]] = true end
	end
	local words = {}
	for _, kind in ipairs(KINDS) do if from[FROM_WORD[kind]] then words[#words + 1] = FROM_WORD[kind] end end
	if from[FROM_WORD.c] then words[#words + 1] = FROM_WORD.c end
	local n = rec.items[id] or 0
	local hours = RateHours(rec)
	local each = sums.each[id]
	local total = each and each * n or nil
	local share
	if total and sums.total > 0 then
		local p = total / sums.total
		share = p < 0.01 and "under 1%" or T.Percent(p)
	end
	local market = T.Market(id)
	local eachLabel = (sums.how and sums.how[id] == "vendor") and "Each (vendor)" or "Each (AH - 5%)"
	T.Show(self, "ANCHOR_LEFT", {
		title = T.Icon(icon, 16) .. " " .. (name or ("Item " .. id)),
		sub = #words > 0 and ("From: " .. table.concat(words, " / ")) or nil,
		sections = {
			{ head = "This session", rows = {
				{ "Looted", tostring(n), hours and T.Grey(T.Whole(n / hours) .. "/hr") or T.Grey("-/hr") },
				{ eachLabel, each and T.Coins(each) or T.Grey("no price") },
				{ "Total", total and T.Coins(total) or T.Grey("-") },
				{ "Gold/hr", (total and hours) and T.Coins(total / hours) or T.Grey("-") },
				{ "Share of gold", share or T.Grey("-") },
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
	if not rec then return end
	local R = ns.FarmRecorder
	local seconds = R.ActiveSeconds(rec)
	local paused = math.max(0, GetServerTime() - rec.start - seconds)
	local hours = RateHours(rec)
	local place = ns.FarmModel.MainPlace(rec)
	local placeName = place and tonumber(place) and L.Deps().zone(tonumber(place)) or nil
	local since = date("%H:%M", rec.start)
	local counts = {}
	for _, kind in ipairs(KINDS) do
		local n = Tries(rec, kind)
		if n > 0 then counts[#counts + 1] = { T.Icon(KIND_ICON[kind], 16) .. " " .. KIND_WORD[kind], tostring(n) } end
	end
	local main = R.SessionKind(rec)
	main = SAME[main] or main
	if main and PER_HOUR[main] then counts[#counts + 1] = { PER_HOUR[main], hours and T.Whole(Tries(rec, main) / hours) or T.Grey("-") } end
	local free = ns.Bags and ns.Bags.FreeTotal and ns.Bags.FreeTotal({ reagent = false })
	local sections = {
		{ head = "Time", rows = { { "Farming", T.Clock(seconds) }, { "Paused", T.Grey(T.Clock(paused)) } } },
	}
	if #counts > 0 then sections[#sections + 1] = { head = "Counts", rows = counts } end
	sections[#sections + 1] = { head = "Gold", rows = {
		{ "Items (AH - 5%)", T.Coins(sums.items) },
		{ "Grey items", T.Coins(sums.greys) },
		{ "Money (corpses)", T.Coins(sums.coin) },
		{ T.Color("Total", T.GOLD), T.Coins(sums.total) },
		{ "Gold/hr", hours and T.Coins(sums.total / hours) or T.Grey("-") },
	} }
	if (sums.unknown or 0) > 0 then table.insert(sections[#sections].rows, 4, { T.Grey("No price yet"), T.Grey(sums.unknown .. (sums.unknown == 1 and " item" or " items")) }) end
	if free then sections[#sections + 1] = { head = "Bags", rows = { { "Free slots", tostring(free) } } } end
	local more = tracker and tracker.more or {}
	if #more > 0 then
		local rows = {}
		local deps = L.Deps()
		for _, it in ipairs(more) do
			local name, icon = deps.item(it.item)
			rows[#rows + 1] = { T.Icon(icon, 16) .. " " .. (name or ("Item " .. it.item)), tostring(it.count) }
		end
		sections[#sections + 1] = { head = "More loot", rows = rows }
	end
	T.Show(self, "ANCHOR_LEFT", { title = "Farming", sub = (placeName and (placeName .. " \194\183 ") or "") .. "since " .. since, sections = sections })
end

--------------------------------------------------------------------------------
-- The block
--------------------------------------------------------------------------------

local function Build()
	local f = CreateFrame("Frame", "SpookieUIFarmingTracker", UIParent)
	f:SetSize(WIDTH, 104)
	f:SetClampedToScreen(true)
	f:Hide()
	f.head = CreateFrame("Button", nil, f)
	f.head:SetPoint("TOPLEFT")
	f.head:SetSize(WIDTH, 26)
	f.headBg = f.head:CreateTexture(nil, "BACKGROUND")
	f.headBg:SetSize(300, 30)
	f.headBg:SetPoint("TOPLEFT", -20, 2)
	if not Look(f.headBg, HEADER_ATLAS) then f.headBg:SetColorTexture(0, 0, 0, 0.3) end
	f.title = Font(f.head, "ObjectiveTrackerHeaderFont", T.GOLD)
	f.title:SetPoint("TOPLEFT", 7, -6)
	f.title:SetText("Farming")
	f.head:SetScript("OnClick", Guard(function()
		if ns.FarmWindow then ns.FarmWindow.Toggle() end
	end))
	f.head:SetScript("OnEnter", Guard(function(self)
		T.Show(self, "ANCHOR_LEFT", { title = "Farming", sub = "Click: open the Farming window" })
	end))
	f.head:SetScript("OnLeave", function(self) T.Hide(self) end)
	f.minus = CreateFrame("Button", nil, f.head)
	f.minus:SetSize(16, 16)
	f.minus:SetPoint("TOPRIGHT", -2, -5)
	f.minus.art = f.minus:CreateTexture(nil, "ARTWORK")
	f.minus.art:SetAllPoints()
	f.minus:SetScript("OnClick", Guard(function()
		collapsed = not collapsed
		Tr.Draw()
		if ns.TrackerDock then ns.TrackerDock.Request() end
	end))
	-- Lines 1 and 2 (one hover area: the session's totals).
	f.body = CreateFrame("Frame", nil, f)
	f.body:SetPoint("TOPLEFT", 0, -(LINE1_Y - 2))
	f.body:SetSize(WIDTH, LINE2_Y - LINE1_Y + 20)
	f.body:EnableMouse(true)
	f.body:SetScript("OnEnter", Guard(TotalsTip))
	f.body:SetScript("OnLeave", function(self) T.Hide(self) end)
	f.chips = {}
	f.paused = Font(f.body, "ObjectiveTrackerLineFont", T.GREY)
	f.gold = Font(f.body, "ObjectiveTrackerLineFont", T.WHITE)
	f.gold:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -(LINE2_Y + 2))
	f.slots = {}
	tracker = f
	return f
end

local function Chip(i)
	local c = tracker.chips[i]
	if c then return c end
	c = {}
	c.icon = tracker.body:CreateTexture(nil, "ARTWORK")
	c.icon:SetSize(ICON, ICON)
	Trim(c.icon)
	c.text = Font(tracker.body, "ObjectiveTrackerLineFont", T.WHITE)
	tracker.chips[i] = c
	return c
end

local function Slot(i)
	local s = tracker.slots[i]
	if s then return s end
	s = CreateFrame("Button", nil, tracker)
	s:SetSize(SLOT, SLOT)
	s.icon = s:CreateTexture(nil, "ARTWORK")
	s.icon:SetAllPoints()
	Trim(s.icon)
	s.edge = s:CreateTexture(nil, "BACKGROUND")
	s.edge:SetPoint("TOPLEFT", -1, 1)
	s.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	s.edge:SetColorTexture(0, 0, 0, 1)
	s.count = s:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	s.count:SetPoint("BOTTOMRIGHT", -1, 1)
	s.count:SetJustifyH("RIGHT")
	s:SetScript("OnEnter", Guard(SlotTip))
	s:SetScript("OnLeave", function(self) T.Hide(self) end)
	-- Right-click: take the item out of this session (Recorder.RemoveItem); the menu's row is the confirmation.
	s:RegisterForClicks("RightButtonUp")
	s:SetScript("OnClick", Guard(function(self)
		local rec, id = Running(), self.item
		if not (rec and id and ns.ContextMenu) then return end
		T.Hide(self)
		local name = L.Deps().item(id)
		ns.ContextMenu(self, function(_, root)
			root:CreateTitle(name or ("Item " .. id))
			root:CreateButton("Remove from this session", function() ns.FarmRecorder.RemoveItem(rec.id, id) end)
		end)
	end))
	tracker.slots[i] = s
	return s
end

-- Line 1: the time, then the counts (or the pause); each chip as wide as its text, 10 apart; a chip that would run
-- past the block's width is left out (its count is in the totals tooltip) - never cut.
local function DrawLine1(rec)
	local R = ns.FarmRecorder
	local why = PausedWhy(rec)
	local items = { { L.ICON.time, T.Clock(R.ActiveSeconds(rec)), why ~= nil } }
	if not why then
		for _, kind in ipairs(KINDS) do
			local n = Tries(rec, kind)
			if n > 0 then items[#items + 1] = { KIND_ICON[kind], tostring(n) } end
		end
	end
	local x, shown = 8, 0
	for i, it in ipairs(items) do
		local c = Chip(i)
		c.text:SetText(it[2])
		local w = math.ceil(Plain(c.text:GetUnboundedStringWidth(), "number") or 30)
		if i > 1 and x + ICON + 4 + w > width - 4 then
			c.icon:Hide()
			c.text:Hide()
		else
			c.icon:SetTexture(it[1])
			c.icon:ClearAllPoints()
			c.icon:SetPoint("TOPLEFT", tracker, "TOPLEFT", x, -LINE1_Y)
			c.text:ClearAllPoints()
			c.text:SetPoint("LEFT", c.icon, "RIGHT", 4, 0)
			c.text:SetWidth(w + 2)
			if it[3] then c.text:SetTextColor(T.GREY[1], T.GREY[2], T.GREY[3]) else c.text:SetTextColor(1, 1, 1) end
			c.icon:SetDesaturated(it[3] == true)
			c.icon:Show()
			c.text:Show()
			x = x + ICON + 4 + w + 10
			shown = i
		end
	end
	for i = #items + 1, #tracker.chips do tracker.chips[i].icon:Hide() tracker.chips[i].text:Hide() end
	if why then
		tracker.paused:SetText(why == "wait" and "Starts at the first loot" or ("Paused: " .. (PAUSE_WORD[why] or "away")))
		local w = math.ceil(Plain(tracker.paused:GetUnboundedStringWidth(), "number") or 80)
		tracker.paused:ClearAllPoints()
		tracker.paused:SetPoint("TOPLEFT", tracker, "TOPLEFT", x, -(LINE1_Y + 2))
		tracker.paused:SetWidth(w + 2)
		tracker.paused:Show()
	else
		tracker.paused:Hide()
	end
	return shown
end

local function GoldLine(rec)
	local hours = RateHours(rec)
	local per = hours and (T.Coins(sums.total / hours) .. "/hr") or "-/hr"
	local grey = PausedWhy(rec) and { 0.5, 0.5, 0.5 } or T.GREY
	return T.Coins(sums.total) .. "     " .. T.Color(per, grey)
end

-- Redraws the block from the running session (version changed, a start, the pause).
function Tr.Draw()
	local rec = Running()
	if not (tracker and rec) then return end
	sums = Sums(rec)
	drawnPause = PausedWhy(rec) or false
	Look(tracker.minus.art, collapsed and EXPAND_ATLAS or COLLAPSE_ATLAS, collapsed and EXPAND_FILE or COLLAPSE_FILE)
	tracker.body:SetShown(not collapsed)
	DrawLine1(rec)
	tracker.gold:SetText(GoldLine(rec))
	tracker.gold:SetWidth(width - 12)
	local all = Slots(rec)
	local perLine = math.max(1, math.floor((width - 8) / SLOT_STEP))
	-- At most SLOT_LINES lines of slots; the rest are named in the totals tooltip ("More loot").
	local slots, more = {}, {}
	for i, it in ipairs(all) do
		if i <= perLine * SLOT_LINES then slots[#slots + 1] = it else more[#more + 1] = it end
	end
	tracker.more = more
	for i, it in ipairs(slots) do
		local s = Slot(i)
		local _, icon = L.Deps().item(it.item)
		s.item = it.item
		s.icon:SetTexture(icon)
		s.count:SetText(it.count > 1 and tostring(it.count) or "")
		s:ClearAllPoints()
		s:SetPoint("TOPLEFT", tracker, "TOPLEFT", 8 + ((i - 1) % perLine) * SLOT_STEP, -(SLOTS_Y + math.floor((i - 1) / perLine) * SLOT_STEP))
		s:SetShown(not collapsed)
	end
	for i = #slots + 1, #tracker.slots do tracker.slots[i]:Hide() end
	local lines = math.max(1, math.ceil(#slots / perLine))
	tracker:SetHeight(collapsed and 30 or (#slots > 0 and (SLOTS_Y + (lines - 1) * SLOT_STEP + SLOT) or (LINE2_Y + 18)))
end

-- Every second: the clock, gold/hr (the time goes on), a redraw when the pause state changed.
local function Tick()
	local rec = Running()
	if not (tracker and rec) then Tr.Refresh() return end
	if (PausedWhy(rec) or false) ~= drawnPause then
		Tr.Draw()
		if ns.TrackerDock then ns.TrackerDock.Request() end
		return
	end
	if collapsed then return end
	local c = tracker.chips[1]
	if c then
		c.text:SetText(T.Clock(ns.FarmRecorder.ActiveSeconds(rec)))
		local w = math.ceil(Plain(c.text:GetUnboundedStringWidth(), "number") or 30)
		if w + 2 > (c.text.width or 0) then DrawLine1(rec) end
		c.text.width = w + 2
	end
	tracker.gold:SetText(GoldLine(rec))
end
Tr.Tick = Tick

local function Place()
	if ns.TrackerDock and ns.TrackerDock.Place("farming") then return end
	tracker:ClearAllPoints()
	tracker:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -330, -400)
end

local function SetWidth(w)
	w = w and math.max(200, math.min(400, w)) or WIDTH
	if w == width or not tracker then width = w return end
	width = w
	tracker:SetWidth(w)
	tracker.head:SetWidth(w)
	tracker.body:SetWidth(w)
	if tracker:IsShown() then Tr.Draw() end
end

local leaving = false
-- Shows the block while a session runs and the feature is on, hides it otherwise. animate: the player's click (the
-- window's Start / Stop farming): it arrives or leaves; else it just shows or hides.
function Tr.Refresh(animate)
	local Hook = ns.Hook
	local rec = ns.FarmRecorder.Enabled() and Running() or nil
	local hidden = ns.TrackerDock and ns.TrackerDock.Hidden("farming")
	if not rec or hidden then
		if ticker then ticker:Cancel() ticker = nil end
		if tracker and tracker:IsShown() and not leaving then
			if animate and not hidden and Hook and Hook.Animate then
				leaving = true
				Hook.Animate(tracker, "leave", 0.14, 0, function(p) tracker:SetAlpha(1 - p) end, function()
					leaving = false
					tracker:Hide()
					tracker:SetAlpha(1)
					if ns.TrackerDock then ns.TrackerDock.Request() end
				end, Hook.EaseIn, true)
			else
				tracker:Hide()
				if ns.TrackerDock then ns.TrackerDock.Request() end
			end
		end
		return
	end
	local fresh = not tracker
	if fresh then Build() end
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
				if ns.TrackerDock then ns.TrackerDock.Request() end
			end, nil, true)
		end
	end
	if not ticker and C_Timer and C_Timer.NewTicker then ticker = C_Timer.NewTicker(1, Guard(Tick)) end
	if ns.TrackerDock then ns.TrackerDock.Request() end
end

-- The recorder changed (loot, a pause, a session started or stopped elsewhere): the block redraws, or shows / hides.
ns.FarmRecorder.OnChange(Guard(function()
	if tracker and tracker:IsShown() and Running() then
		Tr.Draw()
		if ns.TrackerDock then ns.TrackerDock.Request() end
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
		docked = function() return ns.FarmRecorder.Enabled() end,
		refresh = function() Tr.Refresh() end,
		width = SetWidth,
	})
end
