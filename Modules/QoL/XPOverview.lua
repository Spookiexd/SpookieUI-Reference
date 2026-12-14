-- Quality of life > Experience bars > XP overview (0.99.283; the user, 2026-11-29). Version 2 (0.99.287; the user,
-- 2026-11-30: "..."; mockup
-- https://claude.ai/artifact/Ceec9WJmJaLDp59YLSXxAB). The pointer on the XP bar (or the pet's) for HOVER_WAIT opens
-- one window in the middle of the screen, nothing dimmed. It replaces the side panels (XPInfo.lua) while on.
--
-- Look: Blizzard's window - ButtonFrameTemplateNoPortrait's metal (NineSliceUtil) over UI-Background-Rock, as
-- XPInfo.lua draws it; the title in the metal's band (your name gold, level and class white); Blizzard's red close
-- button; Blizzard's fonts (GameFontNormal gold labels, GameFontHighlight white numbers); insets in the dark of
-- InsetFrameTemplate. Content, top to bottom:
--   * the level row: your level and the next in round gold rings, the bar between them - your XP purple, rested blue
--     after it, as Blizzard's own bar; "27,060 / 47,400 XP" and "20,340 XP to level 31" under it;
--   * an inset: Earned, Rested, and "Your quest log, all done": what every quest in the log gives when done
--     (XPBar.State ready + open), a gold bar of how much of the next level that covers, and the ready ones' share;
--   * four numbers: XP per hour (last 15 min), Level N in (and with the ready quests turned in), On this level (the
--     level before beside it), Played (this session beside it);
--   * tabs: Time to reach level / Time per level / XP per hour; the chart under them in an inset: the characters'
--     chips (class icon, name, level; a click hides an alt), one smooth line each (Catmull-Rom through the levels,
--     SMOOTH pieces per level, a dark under-stroke, yours thicker with a soft fill under it); pointing at the chart
--     shows a GameTooltip with every character at that level, fastest first;
--   * the pet (hunters whose pet still gains XP): round portrait, name, level, family, its bar, XP per hour, time to
--     its next level, kills to level.
-- Opens with a fade and an 8-unit rise (IN_TIME); goes with a fade and a sink (OUT_TIME) when the pointer has left
-- the bar and the window, or by its X. Esc and a fight close it at once. Shift-click the bar or drag the window keeps
-- it open; a dragged window keeps its place (db.overviewX / overviewY). Nothing runs while it is hidden.
-- Data: SpookieUIDB.levels (XPRate.lua), XPRate's rate and played time, XPBar.State, XPPetBar.Data.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local Guard = ns.Guard("xp overview")
local issecret = issecretvalue or function() return false end

local XO = {}
ns.XPOverview = XO

local W, PAD = 600, 18
local IN = W - 2 * PAD
local TITLE_H = 21
local CHART_H, CHART_L, CHART_B, CHART_T = 196, 40, 22, 10
local SMOOTH = 8 -- line pieces per level
local MIN_PIECE = 3 -- pixels: a shorter piece is merged into the next
local HOVER_WAIT, LEAVE_GRACE = 0.15, 0.12
local IN_TIME, OUT_TIME, RISE = 0.18, 0.14, 8
local LAYOUT = "ButtonFrameTemplateNoPortrait"
local ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"
local STREAKS = "_UI-Frame-TopTileStreaks"
local RING = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local QUEST_ICON = "Interface\\GossipFrame\\ActiveQuestIcon"
local GOLD = { 1, 0.82, 0 }
local GREY = { 0.62, 0.62, 0.62 }
local XP_TOP, XP_BOTTOM = { 0.65, 0.30, 1 }, { 0.29, 0.06, 0.53 }
local RESTED_TOP, RESTED_BOTTOM = { 0.42, 0.66, 1 }, { 0.18, 0.44, 0.82 }
local QUEST_TOP, QUEST_BOTTOM = { 1, 0.82, 0.29 }, { 0.78, 0.58, 0.06 }

-- XP to the next level, levels 1-59 (Classic).
local XP_TO_LEVEL = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000,
	17700, 19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600,
	62800, 67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100, 135100,
	141200, 147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800 }

local panel
-- a fight closes it: listened to only while it is open
local events = CreateFrame("Frame")
local wanted, pinned, owner = false, false, nil
local closing = false
local mode = "total"
local altOff = {} -- guid -> true: that alt's line hidden (this session)
local hooked = {}

local function XPRate() return ns.XPRate end
local function NotSecret(v) if issecret(v) then return nil end return v end

local function Big(n) return XPRate() and XPRate().Big(n) or tostring(n) end
local function Short(n) return XPRate() and XPRate().Short(n) or tostring(n) end
local function Span(s) return s and XPRate() and XPRate().Span(s) or "-" end

local function ClassAtlas(class)
	return type(class) == "string" and ("classicon-" .. class:lower()) or nil
end

local function SetClassIcon(tex, class)
	local atlas = ClassAtlas(class)
	local ok = atlas and pcall(tex.SetAtlas, tex, atlas)
	if not ok then tex:SetColorTexture(0.2, 0.2, 0.2, 1) end
end

local function RGB(class) return ns.ClassColor(class, 1, 1, 1) end

local function HasAtlas(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return info ~= nil and info ~= false
end

local function ColorCode(c) return ("|cff%02x%02x%02x"):format(c[1] * 255, c[2] * 255, c[3] * 255) end
local GOLD_HEX, GREY_HEX, WHITE_HEX = ColorCode(GOLD), ColorCode(GREY), "|cffffffff"

--------------------------------------------------------------------------------
-- The characters' lines
--------------------------------------------------------------------------------

local function MyGUID() local g = UnitGUID("player") return NotSecret(g) end

-- Every character with a level history: { guid, name, class, me, top, levels = rec }, you first, then the most levels.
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
	local entry = rec[level]
	local took = type(entry) == "table" and entry.took
	if type(took) ~= "number" or took <= 0 then return nil end
	return took
end

-- A character's value at a level in the chart's mode; nil where it is not known. The lines (0.99.293, the user: "..."): one level alone swings with a turn-in or an idle hour in town, so a line shows the levels
-- around it together (AVG levels each side: their XP over their time, not an average of rates); exact = that level
-- alone (the tooltip).
local AVG = 2
local function Value(c, level, exact)
	local rec = c.rec
	if mode == "total" then
		local before = rec[level - 1]
		return type(before) == "table" and type(before.at) == "number" and before.at / 3600 or nil
	end
	if not Took(rec, level) then return nil end
	local span = exact and 0 or AVG
	local took, xp, n = 0, 0, 0
	for l = level - span, level + span do
		local t, need = Took(rec, l), XP_TO_LEVEL[l]
		if t and need then took, xp, n = took + t, xp + need, n + 1 end
	end
	if n == 0 then return nil end
	if mode == "per" then return took / n / 3600 end
	return xp / took * 3600 / 1000 -- thousands of XP per hour
end

local function Fmt(v)
	if not v then return "-" end
	if mode == "rate" then return ("%.1fk XP / hour"):format(v) end
	return Span(v * 3600)
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

-- A font string in a Blizzard font object, with Style's font as the fallback.
local function Font(parent, object, size, color, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	local obj = rawget(_G, object)
	if type(obj) == "table" and obj.GetFont then fs:SetFontObject(obj)
	else fs = Style.Text(parent, size, "text") end
	if size and obj and obj.GetFont then
		local file, _, flags = obj:GetFont()
		if file then fs:SetFont(file, size, flags or "") end
	end
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	fs:SetShadowColor(0, 0, 0, 1)
	fs:SetShadowOffset(1, -1)
	return fs
end
local function Label(parent) return Font(parent, "GameFontNormalSmall", 11, GOLD) end
local function Value16(parent, size) return Font(parent, "GameFontHighlightLarge", size or 16, { 1, 1, 1 }) end
local function Small(parent, color) return Font(parent, "GameFontHighlightSmall", 11, color or GREY) end

local function Gradient(tex, top, bottom, a)
	tex:SetTexture("Interface\\Buttons\\WHITE8X8")
	tex:SetGradient("VERTICAL", CreateColor(bottom[1], bottom[2], bottom[3], a or 1), CreateColor(top[1], top[2], top[3], a or 1))
end

-- The dark of InsetFrameTemplate: a dark fill, a black line inside a worn bronze edge.
local function Inset(parent)
	local f = CreateFrame("Frame", nil, parent)
	local back = f:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.03, 0.027, 0.02, 0.74)
	local function Edge(p1, p2, x, y, w, h, r, g, b)
		local t = f:CreateTexture(nil, "BORDER")
		t:SetColorTexture(r, g, b, 1)
		t:SetPoint(p1) t:SetPoint(p2)
		if w then t:SetWidth(w) else t:SetHeight(h) end
		return t
	end
	Edge("TOPLEFT", "TOPRIGHT", 0, 0, nil, 1, 0.24, 0.21, 0.17)
	Edge("BOTTOMLEFT", "BOTTOMRIGHT", 0, 0, nil, 1, 0.24, 0.21, 0.17)
	Edge("TOPLEFT", "BOTTOMLEFT", 0, 0, 1, nil, 0.24, 0.21, 0.17)
	Edge("TOPRIGHT", "BOTTOMRIGHT", 0, 0, 1, nil, 0.24, 0.21, 0.17)
	return f
end

-- A bar: black edge, a thin bronze line round it, a dark well.
local function Well(parent, h)
	local f = CreateFrame("Frame", nil, parent)
	f:SetHeight(h)
	local ring = f:CreateTexture(nil, "BACKGROUND", nil, -2)
	ring:SetPoint("TOPLEFT", -2, 2) ring:SetPoint("BOTTOMRIGHT", 2, -2)
	ring:SetColorTexture(0.36, 0.30, 0.15, 1)
	local edge = f:CreateTexture(nil, "BACKGROUND", nil, -1)
	edge:SetPoint("TOPLEFT", -1, 1) edge:SetPoint("BOTTOMRIGHT", 1, -1)
	edge:SetColorTexture(0, 0, 0, 1)
	local well = f:CreateTexture(nil, "BACKGROUND")
	well:SetAllPoints()
	well:SetColorTexture(0.043, 0.039, 0.031, 1)
	return f
end

-- A level in a round gold ring.
local function Badge(parent, dim)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(34, 34)
	local ring = f:CreateTexture(nil, "BACKGROUND", nil, -1)
	ring:SetTexture(RING) ring:SetAllPoints()
	if dim then ring:SetVertexColor(0.42, 0.35, 0.17) else ring:SetVertexColor(0.72, 0.58, 0.18) end
	local inner = f:CreateTexture(nil, "BACKGROUND")
	inner:SetTexture(RING) inner:SetPoint("TOPLEFT", 2, -2) inner:SetPoint("BOTTOMRIGHT", -2, 2)
	inner:SetVertexColor(0.11, 0.09, 0.05)
	f.text = Value16(f, 15)
	f.text:SetJustifyH("CENTER")
	f.text:SetPoint("CENTER", 0, 0)
	if dim then f.text:SetTextColor(0.79, 0.76, 0.68) end
	return f
end

local function Tab(parent, label, onClick)
	local b = CreateFrame("Button", nil, parent)
	b.back = b:CreateTexture(nil, "BACKGROUND")
	b.back:SetAllPoints()
	b.back:SetColorTexture(0.17, 0.13, 0.06, 0.9)
	b.under = b:CreateTexture(nil, "ARTWORK")
	b.under:SetPoint("BOTTOMLEFT") b.under:SetPoint("BOTTOMRIGHT") b.under:SetHeight(2)
	b.under:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
	b.text = Font(b, "GameFontNormalSmall", 11, GOLD, "CENTER")
	b.text:SetPoint("CENTER", 0, 1)
	b.text:SetText(label)
	b:SetSize(math.ceil(b.text:GetStringWidth() or 60) + 26, 24)
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self) if not self.on then self.text:SetTextColor(1, 1, 1) end end)
	b:SetScript("OnLeave", function(self) if not self.on then self.text:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) end end)
	function b:SetOn(on)
		self.on = on
		self.back:SetShown(on) self.under:SetShown(on)
		if on then self.text:SetTextColor(1, 1, 1) else self.text:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) end
	end
	return b
end

local Paint, PaintChart, Readout

-- Where the window stands: dragged once (the user, 2026-11-30: "..."), it stays there.
local function Spot()
	local db = ns.GetDB("xpBar") or {}
	return tonumber(db.overviewX) or 0, tonumber(db.overviewY) or 60
end

local function Place(rise)
	local x, y = Spot()
	panel:ClearAllPoints()
	panel:SetPoint("CENTER", UIParent, "CENTER", x, y - (rise or 0))
end

local function Chrome()
	panel.rock = panel:CreateTexture(nil, "BACKGROUND", nil, -6)
	panel.rock:SetPoint("TOPLEFT", 2, -TITLE_H)
	panel.rock:SetPoint("BOTTOMRIGHT", -2, 2)
	if panel.rock:SetTexture(ROCK, "REPEAT", "REPEAT") ~= false then
		if panel.rock.SetHorizTile then panel.rock:SetHorizTile(true) end
		if panel.rock.SetVertTile then panel.rock:SetVertTile(true) end
	else
		panel.rock:SetColorTexture(0.09, 0.08, 0.07, 1)
	end
	if HasAtlas(STREAKS) then
		local streaks = panel:CreateTexture(nil, "BACKGROUND", nil, -5)
		streaks:SetAtlas(STREAKS, true)
		streaks:SetPoint("TOPLEFT", 6, -TITLE_H)
		streaks:SetPoint("TOPRIGHT", -2, -TITLE_H)
	end
	panel.layoutType = LAYOUT
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(LAYOUT)
	if layout and NineSliceUtil.ApplyLayout and pcall(NineSliceUtil.ApplyLayout, panel, layout) then
		panel.NineSlice = panel
	else
		local band = panel:CreateTexture(nil, "BACKGROUND", nil, -4)
		band:SetPoint("TOPLEFT") band:SetPoint("TOPRIGHT") band:SetHeight(TITLE_H)
		band:SetColorTexture(0.05, 0.045, 0.04, 1)
	end
end

local function Build()
	panel = CreateFrame("Frame", "SpookieUIXPOverview", UIParent)
	panel:SetWidth(W)
	panel:SetHeight(600)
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
	Chrome()
	-- everything over the metal (its pieces are OVERLAY on the window)
	local body = CreateFrame("Frame", nil, panel)
	body:SetAllPoints()
	body:SetFrameLevel(panel:GetFrameLevel() + 5)
	panel.body = body

	panel.title = Font(body, "GameFontNormal", 12, GOLD, "CENTER")
	panel.title:SetPoint("TOP", 0, -5)
	panel.title:SetWidth(W - 80)
	panel.close = CreateFrame("Button", nil, body, "UIPanelCloseButton")
	panel.close:SetPoint("TOPRIGHT", 1, 0)
	panel.close:SetScript("OnClick", function() XO.Close(true) end)

	-- the level row
	local y = TITLE_H + 12
	panel.now, panel.next = Badge(body), Badge(body, true)
	panel.now:SetPoint("TOPLEFT", PAD, -y)
	panel.next:SetPoint("TOPRIGHT", -PAD, -y)
	local track = Well(body, 18)
	track:SetPoint("LEFT", panel.now, "RIGHT", 10, 0)
	track:SetPoint("RIGHT", panel.next, "LEFT", -10, 0)
	panel.fill = track:CreateTexture(nil, "ARTWORK")
	Gradient(panel.fill, XP_TOP, XP_BOTTOM)
	panel.fill:SetPoint("TOPLEFT") panel.fill:SetPoint("BOTTOMLEFT")
	panel.rested = track:CreateTexture(nil, "ARTWORK")
	Gradient(panel.rested, RESTED_TOP, RESTED_BOTTOM)
	panel.ticks = {}
	for i = 1, 19 do
		local t = track:CreateTexture(nil, "ARTWORK", nil, 2)
		t:SetColorTexture(0, 0, 0, 0.45)
		t:SetWidth(1)
		panel.ticks[i] = t
	end
	panel.pct = Font(track, "GameFontHighlightSmall", 11, { 1, 1, 1 }, "CENTER")
	panel.pct:SetPoint("CENTER", 0, 0)
	panel.track = track
	y = y + 34 + 4
	panel.have = Small(body)
	panel.have:SetPoint("TOPLEFT", PAD + 44, -y)
	panel.left = Small(body)
	panel.left:SetJustifyH("RIGHT")
	panel.left:SetPoint("TOPRIGHT", -PAD - 44, -y)
	y = y + 14 + 10

	-- Earned, Rested, the quest log
	local legend = Inset(body)
	legend:SetPoint("TOPLEFT", PAD, -y)
	legend:SetSize(IN, 72)
	local colW = math.floor(IN / 4)
	local function Cell(x, w, swatch)
		local c = CreateFrame("Frame", nil, legend)
		c:SetPoint("TOPLEFT", x, 0) c:SetSize(w, 72)
		c.sw = c:CreateTexture(nil, "ARTWORK")
		c.sw:SetSize(10, 10) c.sw:SetPoint("TOPLEFT", 10, -9)
		if swatch then Gradient(c.sw, swatch[1], swatch[2]) end
		c.k = Label(c) c.k:SetPoint("TOPLEFT", 26, -8)
		c.v = Value16(c) c.v:SetPoint("TOPLEFT", 10, -24)
		c.s = Small(c) c.s:SetPoint("TOPLEFT", 10, -45)
		if x > 0 then
			local sep = c:CreateTexture(nil, "BORDER")
			sep:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.12)
			sep:SetPoint("TOPLEFT", 0, -8) sep:SetPoint("BOTTOMLEFT", 0, 8) sep:SetWidth(1)
		end
		return c
	end
	panel.earned = Cell(0, colW, { XP_TOP, XP_BOTTOM })
	panel.restCell = Cell(colW, colW, { RESTED_TOP, RESTED_BOTTOM })
	local q = Cell(colW * 2, IN - colW * 2)
	q.sw:SetTexture(QUEST_ICON) q.sw:SetSize(14, 14) q.sw:SetPoint("TOPLEFT", 8, -7)
	q.v:ClearAllPoints() q.v:SetPoint("TOPLEFT", 10, -22)
	q.from = Small(q) q.from:SetPoint("BOTTOMLEFT", q.v, "BOTTOMRIGHT", 6, 1)
	q.bar = Well(q, 6)
	q.bar:SetPoint("TOPLEFT", 10, -42) q.bar:SetPoint("TOPRIGHT", -10, -42)
	q.fill = q.bar:CreateTexture(nil, "ARTWORK")
	Gradient(q.fill, QUEST_TOP, QUEST_BOTTOM)
	q.fill:SetPoint("TOPLEFT") q.fill:SetPoint("BOTTOMLEFT")
	q.s:ClearAllPoints() q.s:SetPoint("TOPLEFT", 10, -51)
	q.ready = Small(q, GOLD) q.ready:SetPoint("TOPLEFT", 10, -62)
	q.ready:SetFont((q.ready:GetFont()), 10, "")
	q.s:SetFont((q.s:GetFont()), 10, "")
	panel.quests = q
	y = y + 72 + 6

	-- the rule
	local rule = body:CreateTexture(nil, "ARTWORK")
	if HasAtlas("shop-list-rule") then rule:SetAtlas("shop-list-rule") rule:SetHeight(8)
	else rule:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.25) rule:SetHeight(1) end
	rule:SetPoint("TOPLEFT", PAD - 4, -y) rule:SetPoint("TOPRIGHT", -PAD + 4, -y)
	y = y + 12

	-- four numbers
	panel.stats = {}
	for i = 1, 4 do
		local c = CreateFrame("Frame", nil, body)
		c:SetSize(colW, 50)
		c:SetPoint("TOPLEFT", PAD + (i - 1) * colW, -y)
		c.k = Label(c) c.k:SetPoint("TOPLEFT", 10, 0)
		c.v = Value16(c, 18) c.v:SetPoint("TOPLEFT", 10, -14)
		c.s = Small(c) c.s:SetPoint("TOPLEFT", 10, -36) c.s:SetPoint("RIGHT", -4, 0)
		panel.stats[i] = c
	end
	y = y + 50 + 10

	-- tabs and the chart
	panel.modes = {}
	local x = PAD + 6
	for _, m in ipairs({ { "total", "Time to reach level" }, { "per", "Time per level" }, { "rate", "XP per hour" } }) do
		local b = Tab(body, m[2], function() mode = m[1] Paint() end)
		b:SetPoint("TOPLEFT", x, -y)
		x = x + b:GetWidth() + 2
		b.mode = m[1]
		panel.modes[#panel.modes + 1] = b
	end
	y = y + 24
	local chart = Inset(body)
	chart:SetPoint("TOPLEFT", PAD, -y)
	chart:SetSize(IN, 30 + CHART_H)
	panel.chart = chart
	panel.chips = {}
	local plot = CreateFrame("Frame", nil, chart)
	plot:SetPoint("TOPLEFT", 0, -30)
	plot:SetSize(IN, CHART_H)
	plot:EnableMouse(true)
	plot:SetScript("OnLeave", function() GameTooltip:Hide() end)
	panel.plot = plot
	panel.lines, panel.shades, panel.fills, panel.dots, panel.labels, panel.grid = {}, {}, {}, {}, {}, {}
	panel.cross = plot:CreateLine(nil, "OVERLAY")
	panel.cross:SetThickness(1)
	panel.cross:SetColorTexture(1, 1, 1, 0.35)
	panel.cross:Hide()
	y = y + chart:GetHeight() + 10

	-- the pet
	local pet = Inset(body)
	pet:SetPoint("TOPLEFT", PAD, -y)
	pet:SetSize(IN, 66)
	pet.ring = pet:CreateTexture(nil, "ARTWORK", nil, -1)
	pet.ring:SetTexture(RING) pet.ring:SetSize(50, 50) pet.ring:SetPoint("LEFT", 10, 0)
	pet.ring:SetVertexColor(0.72, 0.58, 0.18)
	pet.portrait = pet:CreateTexture(nil, "ARTWORK")
	pet.portrait:SetSize(46, 46)
	pet.portrait:SetPoint("CENTER", pet.ring, "CENTER")
	local mask = pet:CreateMaskTexture()
	mask:SetTexture(RING, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(pet.portrait)
	pet.portrait:AddMaskTexture(mask)
	pet.name = Value16(pet, 14) pet.name:SetPoint("TOPLEFT", 72, -10)
	pet.level = Font(pet, "GameFontNormal", 13, GOLD) pet.level:SetPoint("LEFT", pet.name, "RIGHT", 8, 0)
	pet.family = Small(pet) pet.family:SetPoint("LEFT", pet.level, "RIGHT", 6, 0)
	local pw = 230
	pet.bar = Well(pet, 8)
	pet.bar:SetPoint("TOPLEFT", 72, -31) pet.bar:SetWidth(pw)
	pet.fill = pet.bar:CreateTexture(nil, "ARTWORK")
	Gradient(pet.fill, QUEST_TOP, QUEST_BOTTOM)
	pet.fill:SetPoint("TOPLEFT") pet.fill:SetPoint("BOTTOMLEFT")
	pet.xp = Small(pet) pet.xp:SetPoint("TOPLEFT", 72, -44)
	pet.cells = {}
	for i = 1, 3 do
		local c = CreateFrame("Frame", nil, pet)
		c:SetSize(80, 40)
		c:SetPoint("TOPLEFT", 72 + pw + 22 + (i - 1) * 84, -12)
		c.k = Label(c) c.k:SetPoint("TOPLEFT")
		c.v = Value16(c, 15) c.v:SetPoint("TOPLEFT", 0, -15)
		pet.cells[i] = c
	end
	panel.pet = pet
	panel.petY = y

	tinsert(UISpecialFrames, "SpookieUIXPOverview")
	panel:SetScript("OnHide", function()
		pinned, closing = false, false
		Motion.Stop(panel, "show")
		panel:SetAlpha(1)
		Place()
		if GameTooltip:IsOwned(plot) then GameTooltip:Hide() end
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
		-- the chart under the pointer
		if plot:IsMouseOver() then
			local cx = GetCursorPosition() / (plot:GetEffectiveScale() or 1)
			local left = plot:GetLeft() or 0
			if panel.scaleX then
				local level = math.floor((cx - left - CHART_L) / panel.scaleX + panel.minL + 0.5)
				level = math.max(panel.minL, math.min(panel.maxL, level))
				if level ~= panel.hoverL then panel.hoverL = level Readout(level) end
			end
		elseif panel.hoverL then
			panel.hoverL = nil
			Readout(nil)
		end
		tick = tick + elapsed
		if tick >= 1 then tick = 0 Paint(true) end
	end))
end

--------------------------------------------------------------------------------
-- Paint
--------------------------------------------------------------------------------

local function Pool(list, make)
	return function(i)
		local o = list[i]
		if not o then o = make() list[i] = o end
		return o
	end
end

local Line, Shade, Fill, Dot, AxisLabel, GridLine

local function Pools()
	local plot = panel.plot
	Line = Pool(panel.lines, function() return plot:CreateLine(nil, "ARTWORK", nil, 2) end)
	Shade = Pool(panel.shades, function() return plot:CreateLine(nil, "ARTWORK", nil, 1) end)
	Fill = Pool(panel.fills, function()
		local t = plot:CreateTexture(nil, "BORDER")
		return t
	end)
	Dot = Pool(panel.dots, function()
		local d = plot:CreateTexture(nil, "OVERLAY")
		d:SetTexture(RING)
		local edge = plot:CreateTexture(nil, "OVERLAY", nil, -1)
		edge:SetTexture(RING)
		edge:SetVertexColor(0, 0, 0, 1)
		d.edge = edge
		return d
	end)
	AxisLabel = Pool(panel.labels, function() return Small(plot) end)
	GridLine = Pool(panel.grid, function()
		local t = plot:CreateTexture(nil, "BACKGROUND", nil, 1)
		t:SetHeight(1)
		return t
	end)
end

local function Chips(chars)
	for _, chip in ipairs(panel.chips) do chip:Hide() end
	local right = IN - 8
	local placed = {}
	for i, c in ipairs(chars) do
		local chip = panel.chips[i]
		if not chip then
			chip = CreateFrame("Button", nil, panel.chart)
			chip:SetHeight(20)
			local back = chip:CreateTexture(nil, "BACKGROUND")
			back:SetAllPoints() back:SetColorTexture(0, 0, 0, 0.45)
			local function Edge(p1, p2, w, h)
				local t = chip:CreateTexture(nil, "BORDER") t:SetColorTexture(0.24, 0.21, 0.17, 1)
				t:SetPoint(p1) t:SetPoint(p2) if w then t:SetWidth(w) else t:SetHeight(h) end
			end
			Edge("TOPLEFT", "TOPRIGHT", nil, 1) Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
			Edge("TOPLEFT", "BOTTOMLEFT", 1) Edge("TOPRIGHT", "BOTTOMRIGHT", 1)
			chip.icon = chip:CreateTexture(nil, "ARTWORK") chip.icon:SetSize(16, 16) chip.icon:SetPoint("LEFT", 3, 0)
			chip.text = Font(chip, "GameFontHighlightSmall", 11) chip.text:SetPoint("LEFT", 23, 0)
			chip.lvl = Small(chip) chip.lvl:SetPoint("LEFT", chip.text, "RIGHT", 5, 0)
			panel.chips[i] = chip
		end
		SetClassIcon(chip.icon, c.class)
		chip.text:SetText(c.name)
		chip.lvl:SetText(tostring(c.top))
		local on = c.me or not altOff[c.guid]
		local r, g, b = RGB(c.class)
		chip.text:SetTextColor(r, g, b)
		chip:SetAlpha(on and 1 or 0.45)
		chip.icon:SetDesaturated(not on)
		chip:SetWidth(23 + math.ceil(chip.text:GetStringWidth() or 0) + 5 + math.ceil(chip.lvl:GetStringWidth() or 0) + 8)
		chip:SetScript("OnClick", not c.me and function() altOff[c.guid] = not altOff[c.guid] Paint() end or nil)
		placed[#placed + 1] = chip
	end
	-- right-aligned in the chart's top, as many as fit
	local x = right
	for i = #placed, 1, -1 do
		local chip = placed[i]
		local total = 0
		for k = 1, i do total = total + placed[k]:GetWidth() + 6 end
		if total - 6 <= right - 8 then
			x = right
			for k = i, 1, -1 do
				local ch = placed[k]
				x = x - ch:GetWidth()
				ch:ClearAllPoints()
				ch:SetPoint("TOPLEFT", panel.chart, "TOPLEFT", x, -6)
				ch:Show()
				x = x - 6
			end
			break
		end
		chip:Hide()
	end
end

-- Catmull-Rom through the points, SMOOTH pieces between two: { { x, y }, ... }
local function Smooth(pts)
	if #pts < 3 then return pts end
	local out = { pts[1] }
	for i = 1, #pts - 1 do
		local p0, p1, p2, p3 = pts[i - 1] or pts[i], pts[i], pts[i + 1], pts[i + 2] or pts[i + 1]
		for s = 1, SMOOTH do
			local t = s / SMOOTH
			local t2, t3 = t * t, t * t * t
			local function C(a, b, c, d) return 0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3) end
			local yv = C(p0[2], p1[2], p2[2], p3[2])
			local lo, hi = math.min(p1[2], p2[2]), math.max(p1[2], p2[2])
			out[#out + 1] = { C(p0[1], p1[1], p2[1], p3[1]), math.max(lo, math.min(hi, yv)) } -- never overshoots a level's value
		end
	end
	return out
end

function PaintChart()
	if not Line then Pools() end
	local chars = Characters()
	Chips(chars)
	panel.shown = {}
	local maxL, maxV = 2, 0
	for _, c in ipairs(chars) do
		if c.me or not altOff[c.guid] then
			panel.shown[#panel.shown + 1] = c
			for level = 2, c.top do
				local v = Value(c, level)
				if v then maxV = math.max(maxV, v) if level > maxL then maxL = level end end
			end
		end
	end
	maxL = math.max(maxL, 10)
	local minL = 2
	-- round steps for the left scale
	local raw = math.max(maxV, 0.01) / 4
	local mag = 10 ^ math.floor(math.log10(raw))
	local step
	for _, m in ipairs({ 1, 2, 2.5, 5, 10 }) do if m * mag >= raw then step = m * mag break end end
	local top = step * 4
	local plotW, plotH = IN - CHART_L - 14, CHART_H - CHART_B - CHART_T
	panel.minL, panel.maxL = minL, maxL
	panel.scaleX = plotW / (maxL - minL)
	local function X(level) return CHART_L + (level - minL) * panel.scaleX end
	local function Y(v) return CHART_B + v / top * plotH end
	panel.X, panel.Y = X, Y
	local li = 0
	for i = 0, 4 do
		local g = GridLine(i + 1)
		g:ClearAllPoints()
		g:SetPoint("BOTTOMLEFT", panel.plot, "BOTTOMLEFT", CHART_L, Y(step * i))
		g:SetWidth(plotW)
		g:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], i == 0 and 0.25 or 0.08)
		g:Show()
		li = li + 1
		local fs = AxisLabel(li)
		fs:ClearAllPoints()
		fs:SetJustifyH("RIGHT")
		fs:SetTextColor(GREY[1], GREY[2], GREY[3])
		fs:SetPoint("RIGHT", panel.plot, "BOTTOMLEFT", CHART_L - 6, Y(step * i))
		local v = step * i
		fs:SetText(mode == "rate" and (("%gk"):format(v)) or (("%gh"):format(v)))
		fs:Show()
	end
	for level = 10, maxL, 10 do
		li = li + 1
		local fs = AxisLabel(li)
		fs:ClearAllPoints()
		fs:SetJustifyH("CENTER")
		fs:SetTextColor(GREY[1], GREY[2], GREY[3])
		fs:SetPoint("TOP", panel.plot, "BOTTOMLEFT", X(level), CHART_B - 6)
		fs:SetText(tostring(level))
		fs:Show()
	end
	li = li + 1
	local lv = AxisLabel(li)
	lv:ClearAllPoints()
	lv:SetJustifyH("RIGHT")
	lv:SetPoint("TOPRIGHT", panel.plot, "BOTTOMLEFT", CHART_L - 6, CHART_B - 6)
	lv:SetText("Level")
	lv:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	lv:Show()
	for i = li + 1, #panel.labels do panel.labels[i]:Hide() end
	-- the lines: alts first, yours on top
	local n, d, f = 0, 0, 0
	for k = #panel.shown, 1, -1 do
		local c = panel.shown[k]
		local r, g, b = RGB(c.class)
		-- runs of known levels, each drawn smooth
		local runs, run = {}, nil
		for level = minL, c.top do
			local v = Value(c, level)
			if v then
				if not run then run = {} runs[#runs + 1] = run end
				run[#run + 1] = { X(level), Y(v) }
			else run = nil end
		end
		local last
		for _, pts in ipairs(runs) do
			-- pieces of at least MIN_PIECE pixels: the game leaves out a line much shorter than its thickness, and a
			-- curve of 1 px pieces drew dashed (report 2026-11-30 08:55, "the charts have gaps")
			local raw, sm = Smooth(pts), {}
			for i, p in ipairs(raw) do
				local q = sm[#sm]
				if not q or i == #raw or (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 >= MIN_PIECE * MIN_PIECE then sm[#sm + 1] = p end
			end
			for i = 2, #sm do
				local a, z = sm[i - 1], sm[i]
				n = n + 1
				local sh = Shade(n)
				sh:SetStartPoint("BOTTOMLEFT", panel.plot, a[1], a[2])
				sh:SetEndPoint("BOTTOMLEFT", panel.plot, z[1], z[2])
				sh:SetThickness(c.me and 5.5 or 4)
				sh:SetColorTexture(0, 0, 0, 0.5)
				sh:Show()
				local l = Line(n)
				l:SetStartPoint("BOTTOMLEFT", panel.plot, a[1], a[2])
				l:SetEndPoint("BOTTOMLEFT", panel.plot, z[1], z[2])
				l:SetThickness(c.me and 3 or 2)
				l:SetColorTexture(r, g, b, c.me and 1 or 0.75)
				l:Show()
				if c.me then
					-- the soft fill under your line: a column per piece, fading to nothing at the base
					f = f + 1
					local col = Fill(f)
					col:SetTexture("Interface\\Buttons\\WHITE8X8")
					col:SetGradient("VERTICAL", CreateColor(r, g, b, 0), CreateColor(r, g, b, 0.28))
					col:ClearAllPoints()
					local h = math.max(0.5, (a[2] + z[2]) / 2 - CHART_B)
					col:SetPoint("BOTTOMLEFT", panel.plot, "BOTTOMLEFT", a[1], CHART_B)
					col:SetSize(math.max(0.5, z[1] - a[1]), h)
					col:Show()
				end
			end
			last = pts[#pts]
		end
		if last then
			d = d + 1
			local dot = Dot(d)
			local s = c.me and 8 or 6
			dot:SetSize(s, s)
			dot:SetVertexColor(r, g, b)
			dot:ClearAllPoints()
			dot:SetPoint("CENTER", panel.plot, "BOTTOMLEFT", last[1], last[2])
			dot.edge:SetSize(s + 3, s + 3)
			dot.edge:ClearAllPoints()
			dot.edge:SetPoint("CENTER", dot)
			dot:Show() dot.edge:Show()
		end
	end
	for i = n + 1, #panel.lines do panel.lines[i]:Hide() panel.shades[i]:Hide() end
	for i = f + 1, #panel.fills do panel.fills[i]:Hide() end
	for i = d + 1, #panel.dots do panel.dots[i]:Hide() panel.dots[i].edge:Hide() end
	for _, b in ipairs(panel.modes) do b:SetOn(b.mode == mode) end
	Readout(panel.hoverL)
end

-- Pointing at the chart: a line at that level and a GameTooltip with every character there, fastest first.
function Readout(level)
	if not level then
		panel.cross:Hide()
		if GameTooltip:IsOwned(panel.plot) then GameTooltip:Hide() end
		return
	end
	local X = panel.X
	panel.cross:SetStartPoint("BOTTOMLEFT", panel.plot, X(level), CHART_B)
	panel.cross:SetEndPoint("BOTTOMLEFT", panel.plot, X(level), CHART_H - CHART_T + 4)
	panel.cross:Show()
	local list = {}
	for _, c in ipairs(panel.shown or {}) do
		local v = Value(c, level, true)
		if v then list[#list + 1] = { c = c, v = v } end
	end
	table.sort(list, function(a, b) if mode == "rate" then return a.v > b.v end return a.v < b.v end)
	GameTooltip:SetOwner(panel.plot, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local x = X(level)
	if x > IN / 2 then GameTooltip:SetPoint("TOPRIGHT", panel.plot, "TOPLEFT", x - 12, -4)
	else GameTooltip:SetPoint("TOPLEFT", panel.plot, "TOPLEFT", x + 12, -4) end
	GameTooltip:AddLine(mode == "total" and ("Time to reach level %d"):format(level)
		or mode == "per" and ("Time on level %d"):format(level) or ("XP per hour on level %d"):format(level), 1, 1, 1)
	if #list == 0 then
		GameTooltip:AddLine("Nobody's time is known here", GREY[1], GREY[2], GREY[3])
	end
	if mode ~= "total" and #list > 0 then
		GameTooltip:AddLine("This level alone; the lines show 5 levels together", GREY[1], GREY[2], GREY[3])
	end
	local best = list[1] and list[1].v
	for i, e in ipairs(list) do
		local cr, cg, cb = RGB(e.c.class)
		local right
		if i == 1 and #list > 1 then right = Fmt(e.v) .. "  |cff19ff19fastest|r"
		elseif i > 1 then
			right = Fmt(e.v) .. "  " .. GREY_HEX .. (mode == "rate" and ("%.1fk less"):format(best - e.v) or (Span((e.v - best) * 3600) .. " slower")) .. "|r"
		else right = Fmt(e.v) end
		GameTooltip:AddDoubleLine(e.c.name, right, cr, cg, cb, 1, 1, 1)
	end
	GameTooltip:Show()
end

local function PaintPet()
	local pet = panel.pet
	local PetBar = ns.XPPetBar
	local data = PetBar and PetBar.Data and PetBar.Data()
	local _, class = UnitClass("player")
	local show = class == "HUNTER" and UnitExists("pet") and data and (data.level or 0) > 0
	pet:SetShown(show and true or false)
	if not show then return false end
	SetPortraitTexture(pet.portrait, "pet")
	pet.name:SetText(data.name or NotSecret(UnitName("pet")) or "Pet")
	pet.level:SetText("Level " .. data.level)
	pet.family:SetText(NotSecret(UnitCreatureFamily("pet")) or "")
	local frac = data.max and data.max > 0 and math.min(1, (data.cur or 0) / data.max) or 0
	pet.fill:SetWidth(math.max(0.01, 230 * frac))
	pet.xp:SetText(data.atMax and "Max for your level"
		or (WHITE_HEX .. Big(data.cur or 0) .. "|r / " .. Big(data.max or 0) .. "  ·  " .. math.floor(frac * 100) .. "%"))
	local rate = PetBar.Rate and PetBar.Rate()
	local left = math.max(0, (data.max or 0) - (data.cur or 0))
	local kill = PetBar.KillXP and PetBar.KillXP()
	local cells = pet.cells
	cells[1].k:SetText("XP per hour") cells[1].v:SetText(rate and rate > 0 and Short(rate) or "-")
	cells[2].k:SetText("Level " .. (data.level + 1) .. " in") cells[2].v:SetText(rate and rate > 0 and not data.atMax and Span(left / rate * 3600) or "-")
	cells[3].k:SetText("Kills to level") cells[3].v:SetText(kill and kill > 0 and not data.atMax and ("~" .. Big(math.ceil(left / kill))) or "-")
	return true
end

function Paint(light)
	if not panel then return end
	local s = ns.XPBar and ns.XPBar.State and ns.XPBar.State() or {}
	local _, class = UnitClass("player")
	local className = NotSecret(UnitClass("player")) or ""
	local level, cur, max = s.level or 0, s.cur or 0, math.max(1, s.max or 1)
	panel.title:SetText(GOLD_HEX .. (NotSecret(UnitName("player")) or "") .. "|r  " .. WHITE_HEX .. "Level " .. level .. " " .. className .. "|r")
	panel.now.text:SetText(tostring(level))
	panel.next.text:SetText(tostring(level + 1))
	-- the bar: your XP, rested after it
	local w = panel.track:GetWidth() or (IN - 88)
	local frac = math.min(1, cur / max)
	panel.fill:SetWidth(math.max(0.01, w * frac))
	local rested = math.min(1 - frac, (s.rested or 0) / max)
	panel.rested:ClearAllPoints()
	panel.rested:SetPoint("TOPLEFT", panel.track, "TOPLEFT", w * frac, 0)
	panel.rested:SetPoint("BOTTOMLEFT", panel.track, "BOTTOMLEFT", w * frac, 0)
	panel.rested:SetWidth(math.max(0.01, w * rested))
	panel.rested:SetShown(rested > 0)
	for i, t in ipairs(panel.ticks) do
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", panel.track, "TOPLEFT", math.floor(w * i / 20), 0)
		t:SetPoint("BOTTOMLEFT", panel.track, "BOTTOMLEFT", math.floor(w * i / 20), 0)
	end
	panel.pct:SetText(math.floor(frac * 100) .. "%")
	local left = math.max(0, max - cur)
	panel.have:SetText(WHITE_HEX .. Big(cur) .. "|r / " .. Big(max) .. " XP")
	panel.left:SetText(WHITE_HEX .. Big(left) .. "|r XP to level " .. (level + 1))
	-- Earned, Rested, the quest log
	panel.earned.k:SetText("Earned")
	panel.earned.v:SetText(Big(cur))
	panel.earned.s:SetText(math.floor(frac * 100) .. "% of the level")
	panel.restCell.k:SetText("Rested")
	panel.restCell.v:SetText((s.rested or 0) > 0 and Big(s.rested) or "0")
	panel.restCell.s:SetText((s.rested or 0) > 0 and "double XP from kills" or "none now")
	local q = panel.quests
	local ready, nReady, open, nOpen = s.ready or 0, s.nReady or 0, s.open or 0, s.nOpen or 0
	local total, nAll = ready + open, nReady + nOpen
	q.k:SetText("Your quest log, all done")
	if nAll > 0 and total > 0 then
		q.v:SetText("+" .. Big(total) .. " XP")
		q.from:SetText(nAll == 1 and "from 1 quest" or ("from " .. nAll .. " quests"))
		local share = left > 0 and math.min(1, total / left) or 1
		q.fill:SetWidth(math.max(0.01, (q.bar:GetWidth() or 200) * share))
		q.fill:Show()
		q.s:SetText(share >= 1 and (WHITE_HEX .. "Enough|r for level " .. (level + 1))
			or (WHITE_HEX .. math.floor(share * 100) .. "%|r of the " .. Big(left) .. " you need for level " .. (level + 1)))
		q.ready:SetText(nReady > 0 and ((nReady == 1 and "1 of them" or (nReady .. " of them")) .. " ready to turn in now: +" .. Big(ready) .. " XP") or "")
	else
		q.v:SetText("-")
		q.from:SetText(nAll > 0 and "no XP known for them" or "no quests in your log")
		q.fill:Hide()
		q.s:SetText("")
		q.ready:SetText("")
	end
	-- the four numbers
	local R = XPRate()
	local rate = s.rate or (R and R.Rate())
	local st = panel.stats
	st[1].k:SetText("XP per hour")
	if rate and rate > 0 then
		st[1].v:SetText(Short(rate))
		st[1].s:SetText("over the last 15 min") -- a change against the 15 min before showed +42173% after a quiet quarter (2026-11-30)
	else
		st[1].v:SetText("-")
		st[1].s:SetText(rate and "no XP lately" or (R and R.After(R.WarmupLeft()) or ""))
	end
	st[2].k:SetText("Level " .. (level + 1) .. " in")
	st[2].v:SetText(rate and rate > 0 and Span(left / rate * 3600) or "-")
	if rate and rate > 0 and ready > 0 then
		st[2].s:SetText(ready >= left and "now, with the ready quests" or (Span((left - ready) / rate * 3600) .. " with the ready quests"))
	else st[2].s:SetText(Big(left) .. " XP to go") end
	local played, thisLevel = nil, nil
	if R then played, thisLevel = R.Played() end
	st[3].k:SetText("On this level")
	st[3].v:SetText(thisLevel and Span(thisLevel) or "-")
	local me = R and R.History(MyGUID())
	local prev = me and me[level - 1]
	st[3].s:SetText(type(prev) == "table" and prev.took and (("level %d took %s"):format(level - 1, Span(prev.took))) or "")
	st[4].k:SetText("Played")
	st[4].v:SetText(played and Span(played) or "-")
	local session = R and R.Session and R.Session()
	st[4].s:SetText(session and session > 0 and ("this session " .. Span(session)) or "")
	if not light then PaintChart() end
	local petShown = PaintPet()
	panel:SetHeight(panel.petY + (petShown and (66 + 14) or 6))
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
				if panel and panel:IsShown() then Paint(true) end
			end))
		end
		C_Timer.After(HOVER_WAIT, Guard(function() if wanted then Show() end end))
	end
end
