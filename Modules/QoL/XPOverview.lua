-- The leveling window (0.99.623; rebuilt from the sketch docs/mockups/xp-window-v8 the user approved 2026-12-24,
-- https://claude.ai/artifact/3CfEcfyWXBCmmKFLsjihkw). The pointer on the XP bar (or the pet's) for HOVER_WAIT opens it;
-- it stays while the pointer is on a bar or on the window, a click on a bar or a drag pins it, a fight closes it.
--
-- Look: the dark panel Farming and the dungeon run window share (UI/DarkPanel.lua: plate, gold corners, banner,
-- one-pixel lines), 280 wide. Every text is a label or a value (the user: "...").
-- Top to bottom:
--   * banner: Level N and its percent; right: Time to level, or - when the completed quests are enough for the level -
--     With quests and where they put you
--   * the bar, edge to edge in its slot: your XP, then two lanes - quests on top (Completed orange, Incomplete yellow),
--     Rested under (blue): neither lane can hide the other
--   * Completed / Incomplete / Rested: value and percent of the level, in the lane's colour
--   * XP/hour (the session: its XP over its time, Away left out) / vs average (your last five levels) / With quests
--   * the graph: XP/hour along ONE line of played time, from level 1 to now. The mouse wheel widens or narrows the
--     stretch shown, without steps; the right edge is always now. Close up a point is five minutes (XPRate.Points, kept
--     seven days); as the stretch widens the points are pooled little by little, counted from now backwards, and Away
--     is left out of the pace at every width. Before the kept points each level is a stretch at its own pace (played
--     time: Away included - the game keeps nothing else for them). Faint lines mark where a level began.
--   * the account's other characters: a switch each; a line per character, level by level under your own levels
--   * Session (its time and XP, and the button that starts it from zero) / Average
--   * hunters: the pet's level, XP/hour and time to its level
-- Lines: a Line object with Media/Textures/Line.png, whose long edges fade (docs/tools/make-line-art.py). The chart
-- before 0.99.623 drew solid colour quads, which step at every angle (the user's picture, 2026-12-24).
-- Data: XPBar.State, XPRate (session, played, points, level history), XPPetBar.Data.
local _, ns = ...

local Guard = ns.Guard("xp overview")
local Motion = ns.Motion
local D = ns.DarkPanel
local C = D.C
local issecret = issecretvalue or function() return false end

local XO = {}
ns.XPOverview = XO

local W, HEAD, PAD = 280, 28, 10
local GW, GH = W - 2 * PAD, 74
local HOVER_WAIT, LEAVE_GRACE = 0.15, 0.12
local IN_TIME, OUT_TIME, RISE = 0.18, 0.14, 8
local MIN_SPAN, POINT = 1800, 300
local LINE = "Interface\\AddOns\\SpookieUI\\Media\\Textures\\Line.png"
local ORANGE, YELLOW, BLUE = { 1, 0.61, 0.10 }, { 1, 0.82, 0.29 }, { 0.29, 0.64, 1 }
local PURPLE, GOOD, BAD = { 0.77, 0.55, 1 }, { 0.31, 0.84, 0.35 }, { 1, 0.54, 0.24 }
local DIM = { 0.66, 0.62, 0.54 }

-- XP to the next level, levels 1-59 (Classic).
local XP_TO_LEVEL = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000,
	17700, 19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600,
	62800, 67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100,
	141200, 147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800 }

local panel
local events = CreateFrame("Frame") -- a fight closes it: listened to only while it is open
local wanted, pinned, owner = false, false, nil
local closing = false
local hooked = {}
local altOn = {} -- guid -> true: that character's line is on (this session)
local span, spanTo, yMax = 3600, 3600, 40000
local Paint, Render
local sample -- the window simulator's stand-in for the bar's numbers (XO.SetStateForTest)

local function R() return ns.XPRate end
local function NotSecret(v) if issecret(v) then return nil end return v end
local function Big(n) return R() and R().Big(n) or tostring(n) end
local function Span(s) return s and R() and R().Span(s) or "-" end
-- 31234 -> "31.2k", 950 -> "950"
local function K(n)
	n = n or 0
	if n >= 1000 then return ("%.1fk"):format(n / 1000) end
	return tostring(math.floor(n + 0.5))
end
local function MyGUID() return NotSecret(UnitGUID("player")) end
local function ClassRGB(class) return ns.ClassColor and { ns.ClassColor(class, 1, 1, 1) } or { 1, 1, 1 } end

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

-- Every character with a level history: { guid, name, class, me, top, rec }, you first, then the most levels.
local function Characters()
	local out, me = {}, MyGUID()
	for guid, rec in pairs(type(SpookieUIDB.levels) == "table" and SpookieUIDB.levels or {}) do
		if type(rec) == "table" then
			local top = 0
			for k in pairs(rec) do if type(k) == "number" and k > top then top = k end end
			if guid == me then
				local lvl = NotSecret(UnitLevel("player"))
				if type(lvl) == "number" and lvl > top then top = lvl end
			end
			if top > 1 or guid == me then
				out[#out + 1] = { guid = guid, name = rec.name or "?", class = rec.class, me = guid == me, top = top, rec = rec }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.me ~= b.me then return a.me end
		if a.top ~= b.top then return a.top > b.top end
		return a.name < b.name
	end)
	return out
end

local function Took(rec, level)
	local entry = rec and rec[level]
	local took = type(entry) == "table" and entry.took
	if type(took) ~= "number" or took <= 0 then return nil end
	return took, type(entry.at) == "number" and entry.at or nil
end

-- A character's XP per hour on a level (the level's XP over its played time), nil where it is not known.
local function LevelRate(rec, level)
	local took = Took(rec, level)
	local need = XP_TO_LEVEL[level]
	if not (took and need) then return nil end
	return need / took * 3600
end

-- Your average: the XP of your last five finished levels over their played time (fewer when fewer are known).
local function Average(rec, level)
	local xp, time, n = 0, 0, 0
	for l = level - 1, math.max(1, level - 5), -1 do
		local took = Took(rec, l)
		if took and XP_TO_LEVEL[l] then xp, time, n = xp + XP_TO_LEVEL[l], time + took, n + 1 end
	end
	if n == 0 then return nil, 0 end
	return xp / time * 3600, n
end
XO.Average = Average

-- The line of played time: { seg = { { t0, t1, rate, level, took } coarse | { t0, t1, xp, active, away, hole, level, fine } },
-- T = played now, fineStart = where the kept five-minute points begin, spans = { { t0, t1, level } } your levels }.
local function Timeline(state, rec)
	local Rate = R()
	local total, thisLevel = nil, nil
	if Rate and Rate.Played then total, thisLevel = Rate.Played() end
	local level = state.level or 0
	local seg, spans = {}, {}
	local lastEnd = 0
	for l = 1, level - 1 do
		local took, at = Took(rec, l)
		if took and at then
			seg[#seg + 1] = { t0 = at - took, t1 = at, rate = (XP_TO_LEVEL[l] or 0) / took * 3600, level = l, took = took }
			lastEnd = at
		end
	end
	local T = total or (lastEnd + (thisLevel or 0))
	local start = total and thisLevel and (total - thisLevel) or lastEnd
	if T > start + 1 then
		seg[#seg + 1] = { t0 = start, t1 = T, rate = (state.cur or 0) / (T - start) * 3600, level = level, took = T - start, current = true }
	end
	-- the kept points, from the first one to now; a five minutes without a point is a hole
	local points = Rate and Rate.Points and Rate.Points() or {}
	local fineStart = T
	if #points > 0 and total then
		local byIndex = {}
		for _, p in ipairs(points) do byIndex[p.index] = p end
		local first, last = points[1].index, math.floor((T - 1) / POINT)
		fineStart = first * POINT
		-- (the coarse stretches end where the points begin)
		for i = #seg, 1, -1 do
			if seg[i].t0 >= fineStart then table.remove(seg, i)
			elseif seg[i].t1 > fineStart then seg[i].t1 = fineStart end
		end
		for index = first, last do
			local p = byIndex[index]
			local t0, t1 = index * POINT, math.min(T, (index + 1) * POINT)
			local active = math.max(0, (t1 - t0) - (p and p.away or 0))
			seg[#seg + 1] = { t0 = t0, t1 = t1, xp = p and p.xp or 0, active = p and active or 0, away = p ~= nil and active < 15,
				hole = p == nil, level = p and p.level or level, fine = true }
		end
	end
	-- your levels along the line (the others are drawn under them)
	for _, q in ipairs(seg) do
		local s = spans[#spans]
		if s and s.level == q.level and math.abs(s.t1 - q.t0) < 1 then s.t1 = q.t1
		else spans[#spans + 1] = { t0 = q.t0, t1 = q.t1, level = q.level } end
	end
	return { seg = seg, T = T, fineStart = fineStart, spans = spans, level = level }
end

-- Catmull-Rom through the points, never past a neighbour's value: { { x, y } } with SMOOTH pieces between two points.
local SMOOTH = 3
local function Smooth(pts)
	if #pts < 3 then return pts end
	local out = { pts[1] }
	for i = 1, #pts - 1 do
		local p0, p1, p2, p3 = pts[i - 1] or pts[i], pts[i], pts[i + 1], pts[i + 2] or pts[i + 1]
		local lo, hi = math.min(p1[2], p2[2]), math.max(p1[2], p2[2])
		for s = 1, SMOOTH do
			local t = s / SMOOTH
			local t2, t3 = t * t, t * t * t
			local y = 0.5 * ((2 * p1[2]) + (-p0[2] + p2[2]) * t + (2 * p0[2] - 5 * p1[2] + 4 * p2[2] - p3[2]) * t2 + (-p0[2] + 3 * p1[2] - 3 * p2[2] + p3[2]) * t3)
			out[#out + 1] = { p1[1] + (p2[1] - p1[1]) * t, math.max(lo, math.min(hi, y)) }
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function Spot()
	local db = ns.GetDB("xpBar") or {}
	return tonumber(db.overviewX) or 0, tonumber(db.overviewY) or 60
end

local function Place(rise)
	local x, y = Spot()
	panel:ClearAllPoints()
	panel:SetPoint("CENTER", UIParent, "CENTER", x, y - (rise or 0))
end

-- The window's tooltip: a title and label / value rows, beside the window (never over what it explains).
local function Tip(title, rows, sum)
	GameTooltip:SetOwner(panel, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local room = (UIParent:GetRight() or 0) - (panel:GetRight() or 0)
	if room > 240 then GameTooltip:SetPoint("TOPLEFT", panel, "TOPRIGHT", 10, 0) else GameTooltip:SetPoint("TOPRIGHT", panel, "TOPLEFT", -10, 0) end
	GameTooltip:SetText(title, C.gold[1], C.gold[2], C.gold[3])
	for _, row in ipairs(rows or {}) do GameTooltip:AddDoubleLine(row[1], row[2], DIM[1], DIM[2], DIM[3], 1, 1, 1) end
	if sum then GameTooltip:AddDoubleLine(sum[1], sum[2], C.gold[1], C.gold[2], C.gold[3], 1, 1, 1) end
	GameTooltip:Show()
end
local function TipOff() if panel and GameTooltip:IsOwned(panel) then GameTooltip:Hide() end end

-- A part to point at: its tooltip is built when the pointer comes (tip: a function giving title, rows, sum).
local function Hot(parent, tip)
	local f = CreateFrame("Frame", nil, parent)
	f:EnableMouse(true)
	f.hi = D.Tex(f, "HIGHLIGHT", 0, C.hover, 0.10)
	f.hi:SetAllPoints()
	f:SetScript("OnEnter", Guard(function() local t, rows, sum = tip() if t then Tip(t, rows, sum) end end))
	f:SetScript("OnLeave", TipOff)
	return f
end

-- A label over a value (the three-in-a-row cells).
local function Cell(parent, x, width, size, tip)
	local c = Hot(parent, tip)
	c:SetSize(width, size + 15)
	c:SetPoint("TOPLEFT", x, 0)
	c.key = D.Tex(c, "ARTWORK")
	c.key:SetSize(7, 7)
	c.key:SetPoint("TOPLEFT", 0, -3)
	c.key:Hide()
	c.k = D.Shadowed(D.Font(c, 10, C.soft))
	c.k:SetPoint("TOPLEFT", 0, 0)
	c.v = D.Shadowed(D.Font(c, size, C.white))
	c.v:SetPoint("TOPLEFT", 0, -14)
	c.s = D.Shadowed(D.Font(c, 11, DIM))
	c.s:SetPoint("BOTTOMLEFT", c.v, "BOTTOMRIGHT", 4, 1)
	function c:Key(color)
		self.key:SetColorTexture(color[1], color[2], color[3], 1)
		self.key:Show()
		self.k:SetPoint("TOPLEFT", 12, 0)
	end
	return c
end

local function Rule(parent)
	local t = D.Tex(parent, "BORDER", 0, C.line2)
	t:SetHeight(1)
	return t
end

-- One part of the bar: an atlas fill cut to a..b of the bar's width and v0..v1 of its height.
local function Part(tex, atlas, a, b, v0, v1, width, height)
	local XPBar = ns.XPBar
	local info = XPBar and XPBar.AtlasInfo and XPBar.AtlasInfo(atlas)
	a, b = math.max(0, a), math.min(1, b)
	if b <= a then tex:Hide() return end
	if info and info.file then
		tex:SetTexture(info.file)
		local l, r, t, bt = info.l, info.r, info.t, info.b
		tex:SetTexCoord(l + (r - l) * a, l + (r - l) * b, t + (bt - t) * v0, t + (bt - t) * v1)
	else
		tex:SetColorTexture(1, 1, 1, 1)
	end
	tex:ClearAllPoints()
	tex:SetPoint("TOPLEFT", width * a, -height * v0)
	tex:SetSize(math.max(0.5, width * (b - a)), height * (v1 - v0))
	tex:Show()
end

local function Pool(make)
	local list, used = {}, 0
	return {
		Get = function()
			used = used + 1
			if not list[used] then list[used] = make() end
			list[used]:Show()
			return list[used]
		end,
		Done = function() for i = used + 1, #list do list[i]:Hide() end used = 0 end,
		list = list,
	}
end

local function BuildGraph(body)
	local g = CreateFrame("Frame", nil, body)
	g:SetSize(GW, GH)
	g:EnableMouse(true)
	g:EnableMouseWheel(true)
	g.axis = D.Tex(g, "BORDER", 0, C.edge)
	g.axis:SetPoint("BOTTOMLEFT", 0, -1)
	g.axis:SetPoint("BOTTOMRIGHT", 0, -1)
	g.axis:SetHeight(1)
	g.avg = D.Tex(g, "ARTWORK", 1, C.corner, 0.9)
	g.avg:SetHeight(1)
	g.top = D.Shadowed(D.Font(g, 10, DIM))
	g.top:SetPoint("TOPLEFT", 0, 0)
	g.none = D.Shadowed(D.Font(g, 11, DIM))
	g.none:SetPoint("CENTER")
	g.none:SetText("No history yet")
	g.guide = D.Tex(g, "OVERLAY", 2, C.corner, 0.75)
	g.guide:SetWidth(1)
	g.guide:Hide()
	g.dot = g:CreateTexture(nil, "OVERLAY", nil, 3)
	g.dot:SetTexture("Interface\\AddOns\\SpookieUI\\Media\\Textures\\Disc64.png")
	g.dot:SetSize(7, 7)
	g.dot:Hide()
	g.fills = Pool(function() return g:CreateTexture(nil, "BACKGROUND", nil, 1) end)
	g.marks = Pool(function() local t = D.Tex(g, "BACKGROUND", 2, C.corner, 0.16) t:SetWidth(1) return t end)
	local function NewLine(sub, color, alpha)
		return function()
			local l = g:CreateLine(nil, "ARTWORK", nil, sub)
			l:SetTexture(LINE)
			if color then l:SetVertexColor(color[1], color[2], color[3], alpha or 1) end
			return l
		end
	end
	g.under = Pool(NewLine(2, { 0, 0, 0 }, 0.55))
	g.mine = Pool(NewLine(4, PURPLE))
	g.others = Pool(NewLine(3))
	g.words = Pool(function() local fs = D.Shadowed(D.Font(g, 10, DIM)) fs:SetJustifyH("CENTER") return fs end)
	g:SetScript("OnMouseWheel", Guard(function(_, delta)
		if not g.tl then return end
		spanTo = math.max(MIN_SPAN, math.min(math.max(MIN_SPAN, g.tl.T), spanTo * math.exp(-delta * 0.16)))
	end))
	g:SetScript("OnLeave", function() g.guide:Hide() g.dot:Hide() g.probe = nil TipOff() end)
	return g
end

local function Build()
	panel = CreateFrame("Frame", "SpookieUIXPOverview", UIParent)
	panel:SetSize(W, 360)
	panel:SetFrameStrata("HIGH")
	panel:SetToplevel(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	Place()
	-- drag to move: a moved window stays open (pinned) and keeps its place
	panel:SetMovable(true)
	panel:RegisterForDrag("LeftButton")
	panel:SetScript("OnDragStart", function(self)
		if InCombatLockdown() then return end
		pinned, closing = true, false
		Motion.Stop(self, "show") self:SetAlpha(1)
		self:StartMoving()
	end)
	panel:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		local cx, cy = self:GetCenter()
		local ux, uy = UIParent:GetCenter()
		local scale = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
		local db = ns.GetDB("xpBar")
		if db and cx and ux then
			db.overviewX = math.floor(cx * scale - ux + 0.5)
			db.overviewY = math.floor(cy * scale - uy + 0.5)
		end
		Place()
	end))
	panel:Hide()
	D.Shadow(panel)
	D.Plate(panel, C.bg)
	D.Corners(panel)

	-- banner
	local head = CreateFrame("Frame", nil, panel)
	head:SetPoint("TOPLEFT")
	head:SetPoint("TOPRIGHT")
	head:SetHeight(HEAD)
	head.bg = D.Tex(head, "BACKGROUND")
	head.bg:SetAllPoints()
	D.Gradient(head.bg, "HORIZONTAL", { 40 / 255, 30 / 255, 18 / 255, 0.96 }, { 58 / 255, 42 / 255, 24 / 255, 0.9 })
	head.line = D.Tex(head, "BORDER", 0, D.Rgb("#8d6f3a"))
	head.line:SetPoint("BOTTOMLEFT")
	head.line:SetPoint("BOTTOMRIGHT")
	head.line:SetHeight(1)
	panel.level = D.Shadowed(D.Font(head, 14, C.gold))
	panel.level:SetPoint("LEFT", PAD, 0)
	panel.pct = D.Shadowed(D.Font(head, 14, C.white))
	panel.pct:SetPoint("LEFT", panel.level, "RIGHT", 8, 0)
	panel.close = D.IconButton(head, "Close", 18)
	panel.close:SetPoint("RIGHT", -5, 0)
	panel.close:SetScript("OnClick", function() XO.Close(true) end)
	local right = Hot(head, function() return panel.rightTip and panel.rightTip() end)
	right:SetPoint("RIGHT", panel.close, "LEFT", -4, 0)
	right:SetHeight(20)
	panel.rightValue = D.Shadowed(D.Font(right, 13, C.gold))
	panel.rightValue:SetPoint("RIGHT", -2, 0)
	panel.rightPct = D.Shadowed(D.Font(right, 13, C.white))
	panel.rightPct:SetPoint("RIGHT", -2, 0)
	panel.rightLabel = D.Shadowed(D.Font(right, 11, C.soft))
	panel.rightKey = D.Tex(right, "ARTWORK", 0, ORANGE)
	panel.rightKey:SetSize(7, 7)
	panel.right = right

	local body = CreateFrame("Frame", nil, panel)
	body:SetPoint("TOPLEFT", 0, -HEAD)
	body:SetPoint("BOTTOMRIGHT")
	panel.body = body

	-- the bar in its slot: a black line, the gold-brown edge, nothing between them and the fills
	local slot = CreateFrame("Frame", nil, body)
	slot:SetPoint("TOPLEFT", PAD, -9)
	slot:SetSize(GW, 16)
	local outer = D.Tex(slot, "BACKGROUND", -2, C.edge) outer:SetPoint("TOPLEFT", -2, 2) outer:SetPoint("BOTTOMRIGHT", 2, -2)
	local inner = D.Tex(slot, "BACKGROUND", -1, { 0, 0, 0 }) inner:SetPoint("TOPLEFT", -1, 1) inner:SetPoint("BOTTOMRIGHT", 1, -1)
	slot.bg = D.Tex(slot, "BACKGROUND", 0, D.Rgb("#0b0907")) slot.bg:SetAllPoints()
	slot.xp, slot.done, slot.open, slot.rest = slot:CreateTexture(nil, "ARTWORK", nil, 1), slot:CreateTexture(nil, "ARTWORK", nil, 1), slot:CreateTexture(nil, "ARTWORK", nil, 1), slot:CreateTexture(nil, "ARTWORK", nil, 1)
	slot.split = D.Tex(slot, "ARTWORK", 2, { 0, 0, 0 })
	slot.split:SetHeight(1)
	slot.ticks = {}
	for i = 1, 9 do
		local t = D.Tex(slot, "ARTWORK", 3, { 0, 0, 0 }, 0.55)
		t:SetWidth(1)
		t:SetPoint("TOPLEFT", math.floor(GW * i / 10), 0)
		t:SetPoint("BOTTOMLEFT", math.floor(GW * i / 10), 0)
		slot.ticks[i] = t
	end
	panel.slot = slot
	slot.hotXP = Hot(slot, function() return panel.tips and panel.tips.xp() end)
	slot.hotDone = Hot(slot, function() return panel.tips and panel.tips.done() end)
	slot.hotOpen = Hot(slot, function() return panel.tips and panel.tips.open() end)
	slot.hotRest = Hot(slot, function() return panel.tips and panel.tips.rest() end)

	-- Completed / Incomplete / Rested
	local q3 = CreateFrame("Frame", nil, body)
	q3:SetPoint("TOPLEFT", PAD, -(9 + 16 + 8))
	q3:SetSize(GW, 32)
	local third = GW / 3
	panel.done = Cell(q3, 0, third - 8, 13, function() return panel.tips.done() end) panel.done:Key(ORANGE) panel.done.k:SetText("Completed")
	panel.open = Cell(q3, third + 1, third - 8, 13, function() return panel.tips.open() end) panel.open:Key(YELLOW) panel.open.k:SetText("Incomplete")
	panel.rest = Cell(q3, 2 * third + 2, third - 8, 13, function() return panel.tips.rest() end) panel.rest:Key(BLUE) panel.rest.k:SetText("Rested")
	panel.q3 = q3
	local r1 = Rule(body) r1:SetPoint("TOPLEFT", 0, -(9 + 16 + 8 + 32 + 5)) r1:SetPoint("TOPRIGHT", 0, -(9 + 16 + 8 + 32 + 5))

	-- XP/hour / vs average / With quests
	local n3 = CreateFrame("Frame", nil, body)
	n3:SetPoint("TOPLEFT", PAD, -(70 + 7))
	n3:SetSize(GW, 35)
	panel.rate = Cell(n3, 0, third - 8, 16, function() return panel.tips.rate() end) panel.rate.k:SetText("XP/hour")
	panel.vs = Cell(n3, third + 1, third - 8, 16, function() return panel.tips.vs() end) panel.vs.k:SetText("vs average")
	panel.withq = Cell(n3, 2 * third + 2, third - 8, 16, function() return panel.tips.withq() end)
	panel.withq.v:SetTextColor(C.gold[1], C.gold[2], C.gold[3])
	for i = 1, 2 do
		for _, parent in ipairs({ q3, n3 }) do
			local sep = D.Tex(parent, "BORDER", 0, C.line)
			sep:SetWidth(1)
			sep:SetPoint("TOPLEFT", i * third - 8 + (i - 1), 0)
			sep:SetPoint("BOTTOMLEFT", i * third - 8 + (i - 1), 0)
		end
	end
	local r2 = Rule(body) r2:SetPoint("TOPLEFT", 0, -(77 + 35 + 5)) r2:SetPoint("TOPRIGHT", 0, -(77 + 35 + 5))

	-- the graph: its head (the stretch shown, the average's key, - and +), the plot, the foot
	local gy = 117 + 7
	panel.gTitle = D.Shadowed(D.Font(body, 10, C.soft))
	panel.gTitle:SetPoint("TOPLEFT", PAD, -gy)
	panel.zoomIn = D.IconButton(body, "Plus", 16)
	panel.zoomIn:SetPoint("TOPRIGHT", -PAD, -(gy - 3))
	panel.zoomOut = D.IconButton(body, "Minus", 16)
	panel.zoomOut:SetPoint("RIGHT", panel.zoomIn, "LEFT", -1, 0)
	D.Hint(panel.zoomIn, "Zoom in") D.Hint(panel.zoomOut, "Zoom out")
	panel.zoomIn:SetScript("OnClick", function() spanTo = math.max(MIN_SPAN, spanTo / 2) end)
	panel.zoomOut:SetScript("OnClick", function() local g = panel.graph if g.tl then spanTo = math.min(math.max(MIN_SPAN, g.tl.T), spanTo * 2) end end)
	local avgKey = Hot(body, function() return panel.tips.avg() end)
	avgKey:SetPoint("RIGHT", panel.zoomOut, "LEFT", -6, 0)
	avgKey:SetHeight(14)
	panel.avgText = D.Shadowed(D.Font(avgKey, 10, DIM))
	panel.avgText:SetPoint("RIGHT", -2, 0)
	panel.avgSwatch = D.Tex(avgKey, "ARTWORK", 0, C.corner)
	panel.avgSwatch:SetSize(12, 1)
	panel.avgSwatch:SetPoint("RIGHT", panel.avgText, "LEFT", -5, 0)
	panel.avgKey = avgKey
	local graph = BuildGraph(body)
	graph:SetPoint("TOPLEFT", PAD, -(gy + 17))
	panel.graph = graph
	panel.axisLabels = Pool(function() return D.Shadowed(D.Font(body, 10, DIM)) end)
	panel.afterGraph = gy + 17 + GH + 4 + 13 + 4 -- the y under the foot's numbers

	-- the other characters' switches (built as they are needed), then Session and Average
	panel.chips = Pool(function()
		local b = CreateFrame("Button", nil, body)
		b:SetHeight(20)
		b.bg = D.Tex(b, "BACKGROUND", 0, D.Rgb("#0d0b09")) b.bg:SetAllPoints()
		b.edge = D.Edge(b, "BORDER", 0, C.line, 0)
		b.key = D.Tex(b, "ARTWORK")
		b.key:SetSize(7, 7)
		b.key:SetPoint("LEFT", 5, 0)
		b.text = D.Shadowed(D.Font(b, 11, C.dim))
		b.text:SetPoint("LEFT", 17, 0)
		b:SetScript("OnClick", Guard(function(self) if self.click then self.click() end end))
		return b
	end)
	panel.rChips = Rule(body)
	local kd = CreateFrame("Frame", nil, body)
	kd:SetSize(W, 21 * 2 + 6)
	panel.kd = kd
	local function Row(y, label, tip)
		local row = Hot(kd, tip)
		row:SetPoint("TOPLEFT", 0, -y)
		row:SetSize(W, 21)
		row.k = D.Shadowed(D.Font(row, 12, DIM))
		row.k:SetPoint("LEFT", PAD, 0)
		row.k:SetText(label)
		row.v = D.Shadowed(D.Font(row, 12, C.white))
		row.v:SetPoint("RIGHT", -PAD, 0)
		return row
	end
	panel.session = Row(3, "Session", function() return panel.tips.session() end)
	panel.reset = D.IconButton(panel.session, "Reset", 18)
	panel.reset:SetPoint("LEFT", panel.session.k, "RIGHT", 6, 0)
	D.Hint(panel.reset, "Reset session")
	panel.reset:SetScript("OnClick", Guard(function() if R() and R().ResetSession then R().ResetSession() Paint() end end))
	panel.average = Row(24, "Average", function() return panel.tips.avg() end)
	-- the pet (hunters)
	panel.rPet = Rule(body)
	local pet = Hot(body, function() return panel.tips.pet() end)
	pet:SetSize(W, 21)
	pet.k = D.Shadowed(D.Font(pet, 12, DIM)) pet.k:SetPoint("LEFT", PAD, 0)
	pet.v = D.Shadowed(D.Font(pet, 12, C.white)) pet.v:SetPoint("RIGHT", -PAD, 0)
	panel.pet = pet

	tinsert(UISpecialFrames, "SpookieUIXPOverview")
	panel:SetScript("OnHide", function()
		pinned, closing = false, false
		Motion.Stop(panel, "show")
		panel:SetAlpha(1)
		Place()
		TipOff()
	end)
	local tick, sinceLeave = 0, nil
	panel:SetScript("OnUpdate", Guard(function(_, elapsed)
		-- stays while the pointer is on a bar or the window; goes LEAVE_GRACE after it left both
		local over = panel:IsMouseOver() or (owner and owner:IsMouseOver())
		if over or pinned or wanted then sinceLeave = nil
		elseif not closing then
			sinceLeave = (sinceLeave or 0) + elapsed
			if sinceLeave >= LEAVE_GRACE then sinceLeave = nil XO.Close(true) return end
		end
		-- the stretch glides to where it was asked to go: a fifth of the way a frame (at once with reduced motion)
		local d = spanTo - span
		if math.abs(d) > math.max(2, span * 0.002) then
			span = Motion.reduced and spanTo or (span + d * math.min(1, elapsed * 12))
			Render()
		elseif d ~= 0 then
			span = spanTo
			Render()
		end
		-- the pointer on the graph
		local g = panel.graph
		if g:IsMouseOver() and g.tl then
			local x = (GetCursorPosition() / (g:GetEffectiveScale() or 1)) - (g:GetLeft() or 0)
			x = math.max(0, math.min(GW, x))
			if g.probe ~= math.floor(x) then g.probe = math.floor(x) XO.Probe(x) end
		elseif g.probe then
			g.probe = nil
			g.guide:Hide() g.dot:Hide()
			TipOff()
		end
		tick = tick + elapsed
		if tick >= 1 then tick = 0 Paint(true) end
	end))
end

--------------------------------------------------------------------------------
-- The graph
--------------------------------------------------------------------------------

-- The kept points pooled for the stretch shown: about three screen units a point, counted from now backwards.
local function Groups(tl)
	local fine = {}
	for _, q in ipairs(tl.seg) do if q.fine then fine[#fine + 1] = q end end
	local per = math.max(1, math.ceil(3 / (POINT / span * GW)))
	local out = {}
	local e = #fine
	-- (the newest point is only as old as the five minutes have run: under half of them it joins the point before, so
	-- the line's right end is not a few seconds' worth)
	local young = e >= 2 and (fine[e].t1 - fine[e].t0) < POINT / 2
	while e > 0 do
		local from = math.max(1, e - per + 1 - ((young and e == #fine) and 1 or 0))
		local xp, active, away, holes = 0, 0, 0, 0
		for i = from, e do
			local q = fine[i]
			xp, active = xp + q.xp, active + q.active
			if q.hole then holes = holes + 1 elseif q.away then away = away + (q.t1 - q.t0) else away = away + math.max(0, (q.t1 - q.t0) - q.active) end
		end
		table.insert(out, 1, { t0 = fine[from].t0, t1 = fine[e].t1, xp = xp, active = active, awaySeconds = away,
			rate = active >= 15 and xp / active * 3600 or 0, gone = active < 15, hole = holes == e - from + 1, level = fine[e].level })
		e = from - 1
	end
	return out
end

Render = function()
	local g = panel and panel.graph
	local tl = g and g.tl
	if not tl then return end
	local T, t0 = tl.T, tl.T - span
	local function X(t) return (t - t0) / span * GW end
	local groups = Groups(tl)
	g.groups = groups
	-- a level that is narrow on screen is one point; a wide one is a flat stretch
	local function Ends(a, b)
		local px = X(b) - X(a)
		if px < 16 then return { (a + b) / 2 } end
		local m = (b - a) * math.min(0.3, 9 / px)
		return { a + m, b - m }
	end
	local runs, run = {}, {}
	for _, q in ipairs(tl.seg) do
		if not q.fine and q.t1 > t0 - span * 0.1 then
			for _, t in ipairs(Ends(q.t0, q.t1)) do run[#run + 1] = { X(t), q.rate } end
		end
	end
	for _, gr in ipairs(groups) do
		if gr.t1 > t0 - span * 0.1 then
			if gr.gone then
				if #run > 0 then runs[#runs + 1] = run end
				run = {}
			else
				run[#run + 1] = { X((gr.t0 + gr.t1) / 2), gr.rate }
			end
		end
	end
	if #run > 0 then runs[#runs + 1] = run end
	-- the others, level by level under your own levels
	local others = {}
	for _, c in ipairs(panel.alts or {}) do
		if altOn[c.guid] then
			local pts = {}
			for _, s in ipairs(tl.spans) do
				local rate = LevelRate(c.rec, s.level)
				if rate and s.t1 > t0 - span * 0.1 then
					for _, t in ipairs(Ends(s.t0, s.t1)) do pts[#pts + 1] = { X(t), rate } end
				end
			end
			others[#others + 1] = { c = c, pts = pts }
		end
	end
	-- the scale: the highest value in view, rounded up to a ten thousand; it glides too
	local peak = math.max(40000, panel.avg or 0)
	local function See(list) for _, p in ipairs(list) do if p[1] >= -4 and p[1] <= GW + 4 and p[2] > peak then peak = p[2] end end end
	for _, r in ipairs(runs) do See(r) end
	for _, o in ipairs(others) do See(o.pts) end
	local want = math.ceil(peak / 10000) * 10000
	yMax = math.abs(want - yMax) < 300 and want or (yMax + (want - yMax) * 0.2)
	local function Y(v) return 2 + math.min(v, yMax * 1.06) / yMax * (GH - 8) end
	g.X, g.Y, g.t0 = X, Y, t0
	g.top:SetText(K(yMax):gsub("%.0k", "k"))
	g.none:SetShown(#runs == 0 and #others == 0)
	-- where a level began
	local lastX = nil
	for i = #tl.spans, 2, -1 do
		local x = X(tl.spans[i].t0)
		if x > 1 and x < GW - 1 and (not lastX or lastX - x >= 7) then
			lastX = x
			local m = g.marks.Get()
			m:ClearAllPoints()
			m:SetPoint("BOTTOMLEFT", x, 0)
			m:SetHeight(GH - 4)
		end
	end
	g.marks.Done()
	if panel.avg then
		g.avg:ClearAllPoints()
		g.avg:SetPoint("BOTTOMLEFT", 0, Y(panel.avg))
		g.avg:SetPoint("BOTTOMRIGHT", 0, Y(panel.avg))
		g.avg:Show()
	else
		g.avg:Hide()
	end
	-- the lines, and the fill under yours
	local heights = {}
	local function Draw(pool, pts, thick, color)
		local curve = Smooth(pts)
		if #curve == 1 then curve = { curve[1], { curve[1][1] + 1, curve[1][2] } } end
		for i = 1, #curve - 1 do
			local a, b = curve[i], curve[i + 1]
			if b[1] >= -2 and a[1] <= GW + 2 then
				local ax, bx = math.max(-2, a[1]), math.min(GW + 2, b[1])
				local ay = a[2] + (b[2] - a[2]) * (b[1] > a[1] and (ax - a[1]) / (b[1] - a[1]) or 0)
				local by = a[2] + (b[2] - a[2]) * (b[1] > a[1] and (bx - a[1]) / (b[1] - a[1]) or 0)
				local l = pool.Get()
				l:SetStartPoint("BOTTOMLEFT", g, math.max(0, ax), Y(ay))
				l:SetEndPoint("BOTTOMLEFT", g, math.min(GW, bx), Y(by))
				l:SetThickness(thick)
				if color then l:SetVertexColor(color[1], color[2], color[3], 1) end
			end
		end
		return curve
	end
	for _, o in ipairs(others) do
		if #o.pts > 0 then
			Draw(g.under, o.pts, 5)
			Draw(g.others, o.pts, 2.6, ClassRGB(o.c.class))
		end
	end
	for _, r in ipairs(runs) do
		Draw(g.under, r, 7)
		local curve = Draw(g.mine, r, 4)
		for i = 1, #curve - 1 do
			local a, b = curve[i], curve[i + 1]
			for x = math.max(0, math.ceil(a[1] / 2) * 2), math.min(GW - 2, b[1]), 2 do
				local f = b[1] > a[1] and (x - a[1]) / (b[1] - a[1]) or 0
				heights[x] = math.max(heights[x] or 0, Y(a[2] + (b[2] - a[2]) * f))
			end
		end
	end
	for x, h in pairs(heights) do
		local t = g.fills.Get()
		t:ClearAllPoints()
		t:SetPoint("BOTTOMLEFT", x, 0)
		t:SetSize(2, math.max(1, h))
		D.Gradient(t, "VERTICAL", { 0.63, 0.36, 1, 0 }, { 0.63, 0.36, 1, 0.42 })
	end
	g.fills.Done() g.under.Done() g.mine.Done() g.others.Done()
	-- a word in a gap wide enough to hold one
	local i = 1
	while i <= #groups do
		local gr = groups[i]
		local word = gr.hole and nil or (gr.gone and "Away" or (gr.xp == 0 and "No XP" or nil))
		if word then
			local j = i
			while j + 1 <= #groups and not groups[j + 1].hole and (groups[j + 1].gone and "Away" or (groups[j + 1].xp == 0 and "No XP" or nil)) == word do j = j + 1 end
			local xa, xb = math.max(0, X(gr.t0)), math.min(GW, X(groups[j].t1))
			if xb - xa >= 34 then
				local fs = g.words.Get()
				fs:ClearAllPoints()
				fs:SetPoint("BOTTOM", g, "BOTTOMLEFT", (xa + xb) / 2, 3)
				fs:SetText(word)
			end
			i = j + 1
		else
			i = i + 1
		end
	end
	g.words.Done()
	-- the head and the foot: time while the stretch is inside this level, levels once it reaches back past it
	local first = tl.level
	for _, s in ipairs(tl.spans) do if s.t1 > t0 then first = s.level break end end
	panel.gTitle:SetText(first < tl.level and ("Level " .. first .. " - " .. tl.level) or (math.abs(span - 3600) < 90 and "Last hour" or ("Last " .. Span(span))))
	local labels, taken = { { GW, "Now", "RIGHT" } }, { { GW - 24, GW } }
	if first == tl.level then
		labels[#labels + 1] = { 0, "-" .. Span(span), "LEFT" }
		taken[#taken + 1] = { 0, 44 }
	end
	local marks = {}
	for i2 = 2, #tl.spans do
		local x = X(tl.spans[i2].t0)
		if x > 1 and x < GW - 1 then marks[#marks + 1] = { x, tl.spans[i2].level } end
	end
	table.sort(marks, function(a, b)
		local ra, rb = (a[2] % 10 == 0 and 2 or 0) + (a[2] % 5 == 0 and 1 or 0), (b[2] % 10 == 0 and 2 or 0) + (b[2] % 5 == 0 and 1 or 0)
		if ra ~= rb then return ra > rb end
		return a[2] > b[2]
	end)
	for _, m in ipairs(marks) do
		local free = true
		for _, tk in ipairs(taken) do if not (m[1] + 9 < tk[1] - 6 or m[1] - 9 > tk[2] + 6) then free = false break end end
		if free then
			labels[#labels + 1] = { m[1], tostring(m[2]), "CENTER" }
			taken[#taken + 1] = { m[1] - 9, m[1] + 9 }
		end
	end
	for _, l in ipairs(labels) do
		local fs = panel.axisLabels.Get()
		fs:ClearAllPoints()
		if l[3] == "RIGHT" then fs:SetPoint("TOPRIGHT", g, "BOTTOMRIGHT", 0, -4)
		elseif l[3] == "LEFT" then fs:SetPoint("TOPLEFT", g, "BOTTOMLEFT", 0, -4)
		else fs:SetPoint("TOP", g, "BOTTOMLEFT", l[1], -4) end
		fs:SetText(l[2])
	end
	panel.axisLabels.Done()
	panel.zoomOut:Look(spanTo >= T - 1 and "off" or "normal")
	panel.zoomIn:Look(spanTo <= MIN_SPAN + 1 and "off" or "normal")
end

-- The pointer on the graph at x: a line and a dot at that moment, and its numbers beside the window.
function XO.Probe(x)
	local g = panel and panel.graph
	local tl = g and g.tl
	if not (tl and g.X) then return end
	local t = math.min(tl.T - 1, g.t0 + x / GW * span)
	local function Others(level)
		local rows = {}
		for _, c in ipairs(panel.alts or {}) do
			local rate = altOn[c.guid] and LevelRate(c.rec, level)
			if rate then rows[#rows + 1] = { c.name, K(rate) .. "/hr" } end
		end
		return rows
	end
	local title, rows, sum, rate, gone
	if t >= tl.fineStart and g.groups and #g.groups > 0 then
		local gr = g.groups[#g.groups]
		for _, q in ipairs(g.groups) do if t >= q.t0 and t < q.t1 then gr = q break end end
		local near, far = math.floor((tl.T - gr.t1) / 60 + 0.5), math.floor((tl.T - gr.t0) / 60 + 0.5)
		title = near < 1 and ("Last " .. Span(far * 60)) or (Span(near * 60) .. " - " .. Span(far * 60) .. " ago")
		rate, gone = gr.rate, gr.gone or gr.hole
		if gr.hole then rows = { { "No data", Span(gr.t1 - gr.t0) } }
		elseif gr.gone then rows = { { "Away", Span(gr.awaySeconds) } }
		else
			rows = { { "XP", Big(gr.xp) }, { "XP/hour", K(gr.rate) } }
			if gr.awaySeconds >= 60 then rows[#rows + 1] = { "Away", Span(gr.awaySeconds) } end
			for _, r in ipairs(Others(gr.level)) do rows[#rows + 1] = r end
			if panel.avg then sum = { "vs average", (gr.rate >= panel.avg and "+" or "-") .. K(math.abs(gr.rate - panel.avg)) } end
		end
	else
		local q = tl.seg[1]
		for _, s in ipairs(tl.seg) do if not s.fine and t >= s.t0 and t < s.t1 then q = s break end end
		if not q or q.fine then return end
		title, rate = "Level " .. q.level, q.rate
		rows = { { "XP/hour", K(q.rate) } }
		for _, r in ipairs(Others(q.level)) do rows[#rows + 1] = r end
		rows[#rows + 1] = { "Time", Span(q.took) }
	end
	g.guide:ClearAllPoints()
	g.guide:SetPoint("BOTTOMLEFT", x, 0)
	g.guide:SetHeight(GH)
	g.guide:Show()
	if gone or not rate then g.dot:Hide()
	else
		g.dot:ClearAllPoints()
		g.dot:SetPoint("CENTER", g, "BOTTOMLEFT", x, g.Y(rate))
		g.dot:Show()
	end
	Tip(title, rows, sum)
end

--------------------------------------------------------------------------------
-- Paint
--------------------------------------------------------------------------------

Paint = function(light)
	if not panel then return end
	local XPBar, Rate = ns.XPBar, R()
	local s = sample or (XPBar and XPBar.State and XPBar.State()) or {}
	local level, cur, max = s.level or 0, s.cur or 0, math.max(1, s.max or 1)
	local frac = math.min(1, cur / max)
	local left = math.max(0, max - cur)
	local ready, nReady, open, nOpen, rested = s.ready or 0, s.nReady or 0, s.open or 0, s.nOpen or 0, s.rested or 0
	local chars = Characters()
	local me
	panel.alts = {}
	for _, c in ipairs(chars) do if c.me then me = c else panel.alts[#panel.alts + 1] = c end end
	local rec = me and me.rec or {}
	local rate = Rate and Rate.SessionRate and Rate.SessionRate()
	local avg, avgLevels = Average(rec, level)
	panel.avg = avg
	local seconds, sessionXP, away = 0, 0, false
	if Rate and Rate.Session then seconds, sessionXP, away = Rate.Session() end

	-- banner
	panel.level:SetText("Level " .. level)
	panel.pct:SetText(math.floor(frac * 100) .. "%")
	local enough = ready >= left and ready > 0
	local reachLevel, into, of = level + 1, 0, XP_TO_LEVEL[level + 1] or 0
	if enough then
		into = ready - left
		while of > 0 and into >= of and XP_TO_LEVEL[reachLevel + 1] do into, reachLevel = into - of, reachLevel + 1 of = XP_TO_LEVEL[reachLevel] end
	end
	local ttl = rate and rate > 0 and left / rate * 3600 or nil
	panel.rightPct:SetShown(enough)
	panel.rightValue:ClearAllPoints()
	if enough then
		panel.rightLabel:SetText("") -- (the banner also holds the level, its percent and the close button: no room for the words; the Completed lane's colour says it)
		panel.rightValue:SetText("Level " .. reachLevel)
		panel.rightPct:SetText(of > 0 and (math.floor(into / of * 100) .. "%") or "")
		panel.rightValue:SetPoint("RIGHT", panel.rightPct, "LEFT", -5, 0)
	else
		panel.rightLabel:SetText("Time to level")
		panel.rightValue:SetText(ttl and Span(ttl) or "-")
		panel.rightValue:SetPoint("RIGHT", -2, 0)
	end
	panel.rightLabel:ClearAllPoints()
	panel.rightLabel:SetPoint("RIGHT", panel.rightValue, "LEFT", -6, 0)
	panel.rightKey:SetShown(enough)
	panel.rightKey:ClearAllPoints()
	panel.rightKey:SetPoint("RIGHT", panel.rightValue, "LEFT", -6, 0)
	panel.right:SetWidth((enough and 13 or (panel.rightLabel:GetStringWidth() or 60)) + (panel.rightValue:GetStringWidth() or 40) + (enough and (panel.rightPct:GetStringWidth() or 20) + 6 or 0) + 12)

	-- the bar
	local slot = panel.slot
	local A = XPBar and XPBar.ATLAS or {}
	local F = XPBar and XPBar.FILLS or {}
	local r1, r2 = frac + ready / max, frac + (ready + open) / max
	Part(slot.xp, A.xp, 0, frac, 0, 1, GW, 16)
	Part(slot.done, F.orange or A.quests, frac, r1, 0, 0.56, GW, 16)
	Part(slot.open, F.yellow or A.quests, math.min(1, r1), r2, 0, 0.56, GW, 16)
	Part(slot.rest, A.rested, frac, frac + rested / max, 0.56, 1, GW, 16)
	local reach = math.min(1, math.max(r2, frac + rested / max))
	slot.split:ClearAllPoints()
	slot.split:SetPoint("TOPLEFT", GW * frac, -8)
	slot.split:SetWidth(math.max(0.5, GW * (reach - frac)))
	slot.split:SetShown(reach > frac)
	local function Zone(hot, a, b, top, bottom)
		a, b = math.max(0, a), math.min(1, b)
		hot:SetShown(b > a)
		hot:ClearAllPoints()
		hot:SetPoint("TOPLEFT", GW * a, -16 * top)
		hot:SetSize(math.max(1, GW * (b - a)), 16 * (bottom - top))
	end
	Zone(slot.hotXP, 0, frac, 0, 1)
	Zone(slot.hotDone, frac, r1, 0, 0.56)
	Zone(slot.hotOpen, math.min(1, r1), r2, 0, 0.56)
	Zone(slot.hotRest, frac, frac + rested / max, 0.56, 1)

	-- Completed / Incomplete / Rested
	local function Lane(cell, xp, color)
		if xp > 0 then
			cell.v:SetText(K(xp))
			cell.v:SetTextColor(color[1], color[2], color[3])
			cell.s:SetText(math.floor(xp / max * 100 + 0.5) .. "%")
		else
			cell.v:SetText("-")
			cell.v:SetTextColor(DIM[1], DIM[2], DIM[3])
			cell.s:SetText("")
		end
	end
	Lane(panel.done, ready, ORANGE) Lane(panel.open, open, YELLOW) Lane(panel.rest, rested, BLUE)

	-- XP/hour / vs average / With quests
	panel.rate.v:SetText(rate and K(rate) or "-")
	if rate and avg and avg > 0 then
		local pct = math.floor((rate / avg - 1) * 100 + 0.5)
		local up = pct >= 0
		panel.vs.v:SetText((up and "+" or "-") .. math.abs(pct) .. "%")
		panel.vs.v:SetTextColor((up and GOOD or BAD)[1], (up and GOOD or BAD)[2], (up and GOOD or BAD)[3])
	else
		panel.vs.v:SetText("-")
		panel.vs.v:SetTextColor(DIM[1], DIM[2], DIM[3])
	end
	local after
	if enough then
		panel.withq.k:SetText("Level " .. (reachLevel + 1) .. " in")
		after = rate and rate > 0 and of > 0 and (of - into) / rate * 3600 or nil
	else
		panel.withq.k:SetText("With quests")
		after = rate and rate > 0 and (left - ready) / rate * 3600 or nil
	end
	panel.withq.v:SetText(after and Span(after) or "-")

	-- Session / Average
	panel.session.v:SetText(Span(seconds) .. "   +" .. K(sessionXP))
	panel.average.v:SetText(avg and (K(avg) .. "/hr") or "-")
	panel.avgText:SetText(avg and ("Average " .. K(avg)) or "")
	panel.avgKey:SetWidth((panel.avgText:GetStringWidth() or 60) + 22)
	panel.avgKey:SetShown(avg ~= nil)

	-- the tooltips of the parts
	panel.rightTip = function()
		if enough then return "With quests", { { "Remaining", Big(left) }, { "Quests", "+" .. Big(ready) } }, { "Level " .. reachLevel, Big(into) .. " / " .. Big(of) } end
		return "Time to level", { { "Remaining", Big(left) }, { "XP/hour", rate and K(rate) or "-" } }, { "Time", ttl and Span(ttl) or "-" }
	end
	panel.tips = {
		xp = function() return "Experience", { { "Current", Big(cur) }, { "Needed", Big(max) } }, { "Remaining", Big(left) } end,
		done = function() return "Completed quests", { { "Quests", tostring(nReady) }, { "XP", "+" .. Big(ready) } }, { "Of level", math.floor(ready / max * 100 + 0.5) .. "%" } end,
		open = function() return "Incomplete quests", { { "Quests", tostring(nOpen) }, { "XP", "+" .. Big(open) } }, { "Of level", math.floor(open / max * 100 + 0.5) .. "%" } end,
		rest = function() return "Rested", { { "Rested XP", Big(rested) }, { "Kill XP", "x2" } } end,
		rate = function() return "XP/hour", { { "Session XP", Big(sessionXP) }, { "Played", Span(seconds) } } end,
		vs = function()
			if not (rate and avg) then return "vs average", { { "XP/hour", rate and (K(rate) .. "/hr") or "-" }, { "Average", avg and (K(avg) .. "/hr") or "-" } } end
			return "vs average", { { "XP/hour", K(rate) .. "/hr" }, { "Average", K(avg) .. "/hr" } }, { "Difference", (rate >= avg and "+" or "-") .. K(math.abs(rate - avg)) }
		end,
		withq = function()
			if enough then return "Time to level " .. (reachLevel + 1), { { "Remaining", Big(of - into) }, { "XP/hour", rate and K(rate) or "-" } }, { "Time", after and Span(after) or "-" } end
			return "With quests", { { "Remaining", Big(left) }, { "Quests", "-" .. Big(ready) }, { "Left", Big(math.max(0, left - ready)) } }, { "Time to level", after and Span(after) or "-" }
		end,
		session = function() return "Session", { { "Played", Span(seconds) }, { "XP", Big(sessionXP) }, { "Away", away and "now" or "excluded" } }, { "XP/hour", rate and K(rate) or "-" } end,
		avg = function()
			local rows = {}
			for l = math.max(1, level - 5), level - 1 do
				local took = Took(rec, l)
				if took then rows[#rows + 1] = { "Level " .. l .. "  " .. Span(took), K(XP_TO_LEVEL[l] / took * 3600) .. "/hr" } end
			end
			return "Average", rows, { avgLevels == 1 and "Last level" or ("Last " .. avgLevels .. " levels"), avg and (K(avg) .. "/hr") or "-" }
		end,
		pet = function() return panel.petTip and panel.petTip() end,
	}

	if light and panel.graph.tl then
		-- (the second's tick: the numbers above; the graph's line is read again below only when its data moved)
		local t = Rate and Rate.Played and Rate.Played()
		if t and math.abs(t - panel.graph.tl.T) < 20 then return end
	end

	-- the graph's data, then what lies under it
	panel.graph.tl = Timeline(s, rec)
	if spanTo > math.max(MIN_SPAN, panel.graph.tl.T) then spanTo = math.max(MIN_SPAN, panel.graph.tl.T) end
	if span > spanTo and spanTo == math.max(MIN_SPAN, panel.graph.tl.T) then span = spanTo end
	local levelsIn = {}
	for _, sp in ipairs(panel.graph.tl.spans) do if sp.t1 > panel.graph.tl.T - span then levelsIn[sp.level] = true end end
	local y, x, rows = panel.afterGraph, PAD, 0
	for _, c in ipairs(panel.alts) do
		if rows < 2 or x + 60 <= W - PAD then
			local has = false
			for l in pairs(levelsIn) do if LevelRate(c.rec, l) then has = true break end end
			local b = panel.chips.Get()
			b.text:SetText(c.name .. "  " .. c.top)
			local width = (b.text:GetStringWidth() or 60) + 24
			if x + width > W - PAD and x > PAD then x, y = PAD, y + 24 end
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", x, -y)
			b:SetWidth(width)
			local on = altOn[c.guid] and has
			local rgb = ClassRGB(c.class)
			b.key:SetColorTexture(rgb[1], rgb[2], rgb[3], on and 1 or 0.45)
			b.text:SetTextColor((on and C.white or C.dim)[1], (on and C.white or C.dim)[2], (on and C.white or C.dim)[3])
			b.edge:SetColor(on and C.btnEdge or C.line)
			b.bg:SetColorTexture(on and 0.14 or 0.05, on and 0.11 or 0.04, on and 0.07 or 0.035, 1)
			b.click = function()
				if not has then
					-- nothing of this character in the stretch shown: it widens to where its levels are
					altOn[c.guid] = true
					local reachBack = panel.graph.tl.T
					for _, sp in ipairs(panel.graph.tl.spans) do if LevelRate(c.rec, sp.level) then reachBack = math.min(reachBack, sp.t0) end end
					spanTo = math.min(panel.graph.tl.T, (panel.graph.tl.T - reachBack) * 1.04)
				else
					altOn[c.guid] = not altOn[c.guid]
				end
				Paint()
			end
			x, rows = x + width + 4, rows + 1
		end
	end
	panel.chips.Done()
	if #panel.alts > 0 then y = y + 20 + 6 end
	panel.rChips:ClearAllPoints()
	panel.rChips:SetPoint("TOPLEFT", 0, -y)
	panel.rChips:SetPoint("TOPRIGHT", 0, -y)
	panel.kd:ClearAllPoints()
	panel.kd:SetPoint("TOPLEFT", 0, -y)
	y = y + 21 * 2 + 6
	-- the pet (hunters)
	local PetBar = ns.XPPetBar
	local data = PetBar and PetBar.Data and PetBar.Data()
	local _, class = UnitClass("player")
	local showPet = class == "HUNTER" and UnitExists("pet") and data and (data.level or 0) > 0
	panel.pet:SetShown(showPet and true or false)
	panel.rPet:SetShown(showPet and true or false)
	if showPet then
		panel.rPet:ClearAllPoints()
		panel.rPet:SetPoint("TOPLEFT", 0, -y)
		panel.rPet:SetPoint("TOPRIGHT", 0, -y)
		panel.pet:ClearAllPoints()
		panel.pet:SetPoint("TOPLEFT", 0, -(y + 3))
		local petRate = PetBar.Rate and PetBar.Rate()
		local petLeft = math.max(0, (data.max or 0) - (data.cur or 0))
		panel.pet.k:SetText("Pet level " .. data.level)
		panel.pet.v:SetText(petRate and petRate > 0 and (K(petRate) .. "/hr") or "-")
		panel.petTip = function()
			return "Pet", { { "Level", tostring(data.level) }, { "XP", Big(data.cur or 0) .. " / " .. Big(data.max or 0) }, { "XP/hour", petRate and petRate > 0 and K(petRate) or "-" } },
				{ "Time to level", petRate and petRate > 0 and not data.atMax and Span(petLeft / petRate * 3600) or "-" }
		end
		y = y + 21 + 6
	end
	panel:SetHeight(HEAD + y + 2)
	Render()
end

--------------------------------------------------------------------------------
-- Open and close
--------------------------------------------------------------------------------

local function On()
	local db = ns.GetDB("xpBar")
	return db and db.enabled and db.overview and true or false
end
XO.On = On

local function Show()
	if InCombatLockdown() or not On() then return end
	if not panel then Build() end
	if panel:IsShown() and not closing then return end
	local from = panel:IsShown() and panel:GetAlpha() or 0
	closing = false
	Paint()
	events:SetScript("OnEvent", Guard(function() XO.Close() end))
	events:RegisterEvent("PLAYER_REGEN_DISABLED")
	panel:SetAlpha(from)
	panel:Show()
	Motion.Run(panel, "show", IN_TIME * (1 - from), 0, function(p)
		local a = from + (1 - from) * p
		panel:SetAlpha(a)
		Place(RISE * (1 - a))
	end, function() panel:SetAlpha(1) Place() end, Motion.EaseOut)
end

-- fade: fade and sink out (the pointer left, the X); without it at once (Esc, a fight, the harness).
function XO.Close(fade)
	wanted, pinned = false, false
	events:UnregisterEvent("PLAYER_REGEN_DISABLED")
	if not (panel and panel:IsShown()) then return end
	if not fade or Motion.reduced or InCombatLockdown() then panel:Hide() return end
	if closing then return end
	closing = true
	local from = panel:GetAlpha()
	Motion.Run(panel, "show", OUT_TIME, 0, function(p)
		local a = from * (1 - p)
		panel:SetAlpha(a)
		Place(RISE * p)
	end, function() if closing then panel:Hide() end end)
end

-- From XPBar.Hover: the pointer came onto a bar (on) or left it.
function XO.SetWanted(on, from)
	if not On() then return end
	wanted = on and true or false
	if on then
		owner = from or owner
		if from and not hooked[from] and from.HookScript then
			hooked[from] = true
			-- Click a bar: the window stays open (click again to let it go)
			from:HookScript("OnMouseDown", Guard(function(_, button)
				if not On() or button ~= "LeftButton" then return end
				pinned = not pinned
				if pinned then Show() end
				if panel and panel:IsShown() then Paint() end
			end))
		end
		C_Timer.After(HOVER_WAIT, Guard(function() if wanted then Show() end end))
	end
end

-- Opens the window and keeps it open (as a click on the bar does), or closes it: for a key, and the window simulator,
-- whose page has no XP bar to point at.
function XO.Toggle()
	if panel and panel:IsShown() and not closing then XO.Close(true) return end
	pinned = true
	Show()
end
SpookieUI_ToggleLeveling = Guard(function() XO.Toggle() end)

-- For the harness and the simulator: the stretch shown (seconds), set at once; what the graph drew.
function XO.SetSpanForTest(seconds)
	span, spanTo = seconds, seconds
	if panel and panel:IsShown() then Paint() end
end
-- A stand-in for the XP bar's numbers ({ level, cur, max, rested, ready, nReady, open, nOpen }; nil: the bar's own again).
function XO.SetStateForTest(state)
	sample = state
	if panel and panel:IsShown() then Paint() end
end
function XO.SetAltForTest(guid, on) altOn[guid] = on and true or nil if panel and panel:IsShown() then Paint() end end
function XO.TimelineForTest(state, rec) return Timeline(state, rec) end
