-- Quality of life > Experience bars: the hover panels (2026-10-09; Blizzard's own panel art since 2026-10-11). The
-- pointer on either bar of the frame (XPBar.Hover) slides BOTH panels out from under the frame's centre-side edge
-- (XPFrame.lua), side by side: yours on the left, the pet's on the right (the user, 2026-10-11: "..."). Without a pet bar (no pet out, or a pet at your level that gains no XP:
-- XPPetBar.lua) only yours; with your bar hidden (max level) only the pet's. At the top of the screen they drop down
-- from behind the pet's row (or your bar's plate without a pet), at the bottom they rise. They replaced the GameTooltip:
-- the bars carry no text at rest (XPBar.lua defaults) and this is where the numbers are.
--
-- Content: XPBar.PanelLines(tip, who) - "player": XPBar.InfoLines (level and percent with the ready quests' share,
-- XP and XP left; rested, quests ready and open; XP per hour, time to level, kills and quests to level; time this
-- level, played, this session; the alts' pace), "pet": XPPetBar.InfoLines (the pet's level and percent, XP and XP
-- left, XP per hour, time to level, kills to level; happiness and loyalty). The lines come through a
-- GameTooltip-shaped collector (AddLine / AddDoubleLine; AddLine(" ") is a section break), so the harness reads them
-- the same way. The first line is the heading.
--
-- Look (the user, 2026-10-11: "..." - the Looking For Group
-- window's header; not the frame's own art, not a 1-unit line border, not the plain GameTooltip): a small Blizzard panel made of
-- the art Blizzard's own Camelot windows draw (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml,
-- PortraitFrameTexturedBaseTemplate; NineSliceLayouts.lua):
--   * border: NineSliceUtil.ApplyLayout(panel, "ButtonFrameTemplateNoPortrait") - the gold-trimmed metal frame
--     (UI-Frame-Metal-*) of ButtonFrameTemplate without a portrait, the frame of the Looking For Group window and of our
--     Equipment / Recipes / BiS dialogs. Its top corners hang far down (on Forever 95 high, 16 of it above the top) and
--     its bottom corners are cut to meet them (NineSliceUtil.UpdateCornerCropping, as Blizzard's ReadyCheck and bags
--     do) - which only works while the panel is at least as tall as the top corner's reach: a one-line panel showed the
--     top corners hanging past a bottomless band (0.87.33, the pet at your level). So a panel is never under MinHeight
--     (the corners' reach from their atlas info, plus room for the bottom trim; MIN_H without the art) and always has a
--     body. Without NineSliceUtil or the layout: no border (the title band stays).
--   * the metal's title band (TITLE_H) carries the heading: its left part in GameFontNormal gold, its right part white.
--   * fill: Interface\FrameGeneral\UI-Background-Rock tiled (the dark textured stone of the Group Finder panels), under
--     the title band's TopTileStreaks atlas (_UI-Frame-TopTileStreaks), as PortraitFrameTexturedBaseTemplate draws it.
--     A flat dark stone colour if the file is refused, no streaks without the atlas.
--   * section breaks: Blizzard's listing divider (shop-list-rule), a faint gold line without it.
--   * lines in GameTooltipText: labels NORMAL_FONT_COLOR (gold), values HIGHLIGHT (white), the tooltip's colours for
--     rested, ready, open, DISABLED grey for what is not known yet. Two columns, labels left, values right; width from
--     the longest line (at least MIN_W); it only grows while open.
-- Place since 0.92.4 (report 20261017-030629, the user: "..."): the panels hang from the plate's straight bottom at its right end -
-- yours flush with that end, the pet's GAP to the left of yours (the pet's alone takes the end), tops level on the
-- plate's outer edge (XPFrame.Edge plateR / plateOuter; a pet row out in the middle does not move them).
-- Too wide together for the plate's bottom, each gives up its MIN_W padding, never a line.
-- Before (2026-10-11, the user on yours alone dead centre under the bar: "..."): the panels hang either side of a seam on the frame's centre line (the rim row's
-- centre, which is also the pet tab's and the bar's 50 % divider), GAP apart like the two pages of an open book -
-- yours always ends GAP/2 left of it, the pet's always starts GAP/2 right of it, their tops level on the rim's outer
-- edge once out. Why: a lone panel centred under a bar this wide read as a stray tooltip; on the seam it has an edge
-- that lines up with something on the frame (the 50 % divider straight above its right edge), it sits on your side
-- (your ring and the fill start at the left end), and yours never jumps when the pet's panel joins or leaves - the
-- pet's simply opens the right-hand page. The pet's alone (your bar hidden at max level) keeps the right-hand page
-- the same way. Each keeps to its half of the room (the tab's straight bottom or the plate's, XPFrame.Edge.maxW,
-- less GAP) by giving up its MIN_W padding, never by cutting a line: a panel whose lines need more than its half is
-- as wide as they need and reaches past the room outwards, never across the seam.
-- Layers: MEDIUM strata, under the frame's tray (the panels two levels under, their text one), so the frame covers what
-- is still tucked in; no mouse.
-- Motion (ns.Motion, as before 0.87.32): in - 200 ms ease-out, fading in while sliding SLIDE units out from under the
-- frame; out - 140 ms ease-in back under it, fading; both panels as one. A 50 ms grace on leave lets the pointer cross
-- from one bar to the other: the panels stay. In combat or with Reduce motion they show and hide at once
-- (XPFrame.Instant). It reads only: no Blizzard frame is touched. While open a 1 s ticker keeps the times current; XP
-- events update them through XPBar.UpdateText, XPPetBar.Update and XPRate.OnChange (a pet summoned, dismissed or
-- reaching your level adds or takes away its panel in place). Nothing runs while they are hidden.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local Guard = ns.Guard("experience info panel")

local XPInfo = {}
ns.XPInfo = XPInfo

local SLIDE = 10 -- units the panels travel out from under the frame
local IN_TIME, OUT_TIME, GRACE = 0.2, 0.14, 0.05
local LAYOUT = "ButtonFrameTemplateNoPortrait"
local ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"
local STREAKS = "_UI-Frame-TopTileStreaks"
local RULE = "shop-list-rule"
local TITLE_H = 21 -- the metal's title band (PortraitFrameTexturedBaseTemplate's Bg starts at -21)
local TITLE_Y = 6 -- the heading's top in the band (ButtonFrameTemplate's TitleText: -1 - 5)
local PAD_X = 14 -- inside the metal's side trims
local BODY_TOP, PAD_BOTTOM = 9, 11 -- under the title band; above the bottom trim
local LINE_GAP = 3 -- between two lines
local COL_GAP = 24 -- between a label and its value
local SECTION, RULE_H = 13, 7 -- a section break's height; its divider's
local MIN_W = 240
local MIN_H = 96 -- the shortest panel when the metal's corners cannot be measured
local TRIM = 24 -- of the bottom corner left showing at the shortest (its trim)
local GAP = 8 -- between your panel and the pet's
local HEAD_SIZE, LINE_SIZE = 12, 12 -- GameFontNormal / GameTooltipText when a client has no font objects
local STONE = { 0.09, 0.08, 0.07 } -- the rock's tone, if the file is refused
local ORDER = { "player", "pet" } -- from the plate's right end inwards

local panels = {} -- by whose: { frame, rows, rules, width (only grows while open), need (its lines'), lineCount }
local offset, alpha = SLIDE, 0 -- units still tucked under the frame; the panels' alpha
local phase -- "in" while opening or open, "out" while closing, nil hidden
local wanted, hideToken = false, 0
local ticker

local function EaseIn(t) return t * t * t end

local function Instant()
	if ns.XPFrame and ns.XPFrame.Instant then return ns.XPFrame.Instant() end
	return Motion.reduced
end

-- An atlas only when the client has it (being in Blizzard's source proves nothing on Forever: rulebook, rare pins).
local function AtlasInfo(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	if type(info) == "table" then return info end
	return nil
end
local function HasAtlas(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return info ~= nil and info ~= false
end

-- The shortest panel the metal frame closes round: the top corner's reach below the top (its height less the part
-- above), less the bottom corner's drop below the bottom (as UpdateCornerCropping counts them), plus TRIM of the
-- bottom corner left uncut. MIN_H when the layout or the atlases are not there.
local function MinHeight()
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(LAYOUT)
	local top, bottom = layout and layout.TopLeftCorner, layout and layout.BottomLeftCorner
	local topInfo, bottomInfo = top and AtlasInfo(top.atlas), bottom and AtlasInfo(bottom.atlas)
	local h = MIN_H
	if topInfo and bottomInfo and type(topInfo.height) == "number" and type(bottomInfo.height) == "number" then
		local reach = topInfo.height - (top.y or 0) + (bottom.y or 0)
		h = math.max(MIN_H, math.ceil(reach + math.min(TRIM, bottomInfo.height)))
	end
	return h
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function Build(whose)
	local panel = CreateFrame("Frame", whose == "pet" and "SpookieUIXPInfoPet" or "SpookieUIXPInfo", UIParent)
	panel:SetFrameStrata("MEDIUM")
	panel:EnableMouse(false)
	panel:SetSize(MIN_W, MIN_H)
	panel:Hide()
	-- The stone: Blizzard's rock, tiled at its own size, inside the trims and under the title band.
	panel.rock = panel:CreateTexture(nil, "BACKGROUND", nil, -6)
	panel.rock:SetPoint("TOPLEFT", 2, -TITLE_H)
	panel.rock:SetPoint("BOTTOMRIGHT", -2, 2)
	if panel.rock:SetTexture(ROCK, "REPEAT", "REPEAT") ~= false then
		if panel.rock.SetHorizTile then panel.rock:SetHorizTile(true) end
		if panel.rock.SetVertTile then panel.rock:SetVertTile(true) end
		panel.rock.source = ROCK
	else
		panel.rock:SetColorTexture(STONE[1], STONE[2], STONE[3], 1)
		panel.rock.source = "colour"
	end
	-- The title band's streaks over the stone's top.
	if HasAtlas(STREAKS) then
		panel.streaks = panel:CreateTexture(nil, "BORDER")
		panel.streaks:SetAtlas(STREAKS, true)
		panel.streaks:SetPoint("TOPLEFT", 6, -TITLE_H)
		panel.streaks:SetPoint("TOPRIGHT", -2, -TITLE_H)
	end
	-- The metal: Blizzard's NineSlice layout on the panel itself (its pieces OVERLAY on the panel; the panel is its own
	-- NineSlice for UpdateCornerCropping).
	panel.layoutType = LAYOUT
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(LAYOUT)
	if layout and NineSliceUtil.ApplyLayout then
		panel.border = pcall(NineSliceUtil.ApplyLayout, panel, layout) and LAYOUT or nil
	end
	if panel.border then
		panel.NineSlice = panel
	else
		-- No metal: at least the title band's dark.
		panel.band = panel:CreateTexture(nil, "BACKGROUND", nil, -5)
		panel.band:SetPoint("TOPLEFT")
		panel.band:SetPoint("TOPRIGHT")
		panel.band:SetHeight(TITLE_H)
		panel.band:SetColorTexture(0.05, 0.045, 0.04, 1)
		panel.rock:SetPoint("TOPLEFT", 0, -TITLE_H)
		panel.rock:SetPoint("BOTTOMRIGHT", 0, 0)
	end
	-- The text over the metal (a level up: the NineSlice pieces are OVERLAY on the panel).
	panel.text = CreateFrame("Frame", nil, panel)
	panel.text:SetAllPoints()
	panel.text:EnableMouse(false)
	return { frame = panel, rows = {}, rules = {}, width = 0, who = whose }
end

local function Panel(whose)
	local P = panels[whose]
	if not P then
		P = Build(whose)
		panels[whose] = P
	end
	return P
end

-- A font string in a Blizzard font object (heading: GameFontNormal; lines: GameTooltipText), and that font's size.
local function SetFont(fs, heading)
	local object = rawget(_G, heading and "GameFontNormal" or "GameTooltipText")
	local size = heading and HEAD_SIZE or LINE_SIZE
	if type(object) == "table" and object.GetFont and fs.SetFontObject then
		fs:SetFontObject(object)
		local _, objectSize = object:GetFont()
		return tonumber(objectSize) or size
	end
	Style.SetFont(fs, Style.GAME_FONT, size, "")
	return size
end

local function Row(P, index)
	local row = P.rows[index]
	if row then return row end
	row = { left = P.frame.text:CreateFontString(nil, "OVERLAY"), right = P.frame.text:CreateFontString(nil, "OVERLAY") }
	for _, fs in pairs(row) do
		SetFont(fs, index == 1) -- a font before any SetText (rulebook 5.3)
		fs:SetWordWrap(false)
	end
	row.left:SetJustifyH("LEFT")
	row.right:SetJustifyH("RIGHT")
	P.rows[index] = row
	return row
end

-- A section's divider: Blizzard's listing rule, or a faint gold line.
local function Rule(P, index)
	local rule = P.rules[index]
	if rule then return rule end
	rule = P.frame:CreateTexture(nil, "ARTWORK")
	if HasAtlas(RULE) then
		rule:SetAtlas(RULE)
		rule:SetHeight(RULE_H)
		rule:SetAlpha(0.85)
		rule.source = RULE
	else
		rule:SetColorTexture(1, 0.82, 0, 0.3)
		rule:SetHeight(1)
		rule.source = "colour"
	end
	P.rules[index] = rule
	return rule
end

--------------------------------------------------------------------------------
-- Content
--------------------------------------------------------------------------------

-- A GameTooltip-shaped sink: the lines XPBar.PanelLines adds.
local function Collector()
	local c = { list = {} }
	function c:AddLine(text, r, g, b)
		if text == " " then self.list[#self.list + 1] = { gap = true } return end
		self.list[#self.list + 1] = { left = tostring(text), lc = { r or 1, g or 1, b or 1 } }
	end
	function c:AddDoubleLine(a, b, r1, g1, b1, r2, g2, b2)
		self.list[#self.list + 1] = { left = tostring(a), right = tostring(b), lc = { r1 or 1, g1 or 1, b1 or 1 }, rc = { r2 or 1, g2 or 1, b2 or 1 } }
	end
	return c
end

-- The lines of a panel now (whose: "player" or "pet"; yours when nil), without leading, trailing or doubled section
-- breaks.
function XPInfo.Lines(whose)
	local c = Collector()
	if ns.XPBar and ns.XPBar.PanelLines then ns.XPBar.PanelLines(c, whose or "player") end
	local out = {}
	for _, line in ipairs(c.list) do
		if not line.gap or (#out > 0 and not out[#out].gap) then out[#out + 1] = line end
	end
	while #out > 0 and out[#out].gap do out[#out] = nil end
	return out
end

-- Texts, dividers and rows of one panel in place; returns the width its longest line needs. The first line goes in the
-- title band, the rest on the stone under it. Never under MinHeight: the metal's corners need it.
local function Render(P)
	local panel = P.frame
	local lines = XPInfo.Lines(P.who)
	local y, need, used, ruled = TITLE_H + BODY_TOP, 0, 0, 0
	local first = true
	for _, line in ipairs(lines) do
		if line.gap then
			-- A break right under the heading needs none: the title band is one.
			if used > 1 then
				ruled = ruled + 1
				local rule = Rule(P, ruled)
				local mid = y + SECTION / 2 - LINE_GAP / 2
				rule:ClearAllPoints()
				rule:SetPoint("LEFT", panel, "TOPLEFT", PAD_X - 4, -mid)
				rule:SetPoint("RIGHT", panel, "TOPRIGHT", -(PAD_X - 4), -mid)
				rule:Show()
				y = y + SECTION
			end
		else
			used = used + 1
			local row = Row(P, used)
			local s = SetFont(row.left, first)
			SetFont(row.right, first)
			row.left:SetText(line.left)
			row.left:SetTextColor(line.lc[1], line.lc[2], line.lc[3])
			row.right:SetText(line.right or "")
			if line.rc then row.right:SetTextColor(line.rc[1], line.rc[2], line.rc[3]) end
			local top = first and TITLE_Y or y
			row.left:ClearAllPoints()
			row.left:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -top)
			row.right:ClearAllPoints()
			row.right:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD_X, -top)
			row.left:Show()
			row.right:SetShown(line.right ~= nil)
			local lw = tonumber(row.left:GetStringWidth()) or 0
			local rw = line.right and (tonumber(row.right:GetStringWidth()) or 0) or 0
			need = math.max(need, lw + (line.right and (COL_GAP + rw) or 0))
			if not first then y = y + s + LINE_GAP end
			first = false
		end
	end
	for i = used + 1, #P.rows do
		P.rows[i].left:Hide()
		P.rows[i].right:Hide()
	end
	for i = ruled + 1, #P.rules do P.rules[i]:Hide() end
	local height = math.max(TITLE_H + BODY_TOP, y - LINE_GAP) + PAD_BOTTOM
	height = math.max(height, MinHeight())
	panel:SetHeight(height)
	-- The metal's bottom corners cut to meet the top ones, as Blizzard's own small frames do.
	if panel.border and NineSliceUtil and NineSliceUtil.UpdateCornerCropping then
		pcall(NineSliceUtil.UpdateCornerCropping, panel, height)
	end
	P.lineCount = used
	return math.ceil(need) + 2 * PAD_X
end

--------------------------------------------------------------------------------
-- Which panels, place and motion
--------------------------------------------------------------------------------

-- The panels the frame has bars for now: yours while your bar is the frame's first row, the pet's while its bar is on
-- screen (XPPetBar.Shown: a pet out that can gain XP). Nil without a frame (module off, Edit Mode, max level without
-- a pet bar).
local function Members(e)
	if not e then return nil end
	local out = {}
	local bar = ns.XPBar and ns.XPBar.Frame and ns.XPBar.Frame()
	if bar and e.row1 == bar and bar:IsShown() then out.player = true end
	if e.petCx and ns.XPPetBar and ns.XPPetBar.Shown() then out.pet = true end
	if not (out.player or out.pet) then return nil end
	return out
end

local function StopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end

local function Gone()
	Motion.Stop(XPInfo, "slide")
	StopTicker()
	for _, P in pairs(panels) do
		P.frame:Hide()
		P.width = 0
	end
	phase, offset, alpha = nil, SLIDE, 0
end

-- Shows the panels of `members` (rendered, as wide as they need), hides the others.
local function Sync(members)
	for _, whose in ipairs(ORDER) do
		if members[whose] then
			local P = Panel(whose)
			if not P.frame:IsShown() then P.width = 0 end
			P.frame:Show()
			P.need = Render(P)
			P.width = math.max(P.width, P.need, MIN_W)
		elseif panels[whose] then
			panels[whose].frame:Hide()
			panels[whose].width = 0
		end
	end
end

-- Under the frame's centre-side edge, `offset` units of them still tucked under the frame: at the plate's right end
-- (0.92.4), yours flush with it and the pet's GAP to the left of yours, tops level. XPFrame.Layout calls this on each
-- step of its own tweens (a pet summoned while they are open moves them along).
function XPInfo.Place()
	if not phase then return end
	local XPFrame = ns.XPFrame
	local e = XPFrame and XPFrame.Edge()
	local members = Members(e)
	if not members then Gone() return end
	-- A pet bar came or went while open: its panel follows (closing: only the ones already out).
	local list = {}
	for _, whose in ipairs(ORDER) do
		local P = panels[whose]
		local shown = P and P.frame:IsShown()
		if members[whose] and not shown and phase == "in" then
			Sync(members)
			P, shown = panels[whose], true
		elseif shown and not members[whose] then
			P.frame:Hide()
			P.width, shown = 0, false
		end
		if shown then
			list[#list + 1] = P
		end
	end
	if #list == 0 then Gone() return end
	-- From the plate's right end inwards; too wide together for the plate's bottom, the padding past the lines goes.
	-- With the pet's tab out (it hangs lower, in the middle) the panels keep to the plate right of it when they fit
	-- there, else they hang from the tab's own bottom at its right end (review 0.92.4: under the tab otherwise).
	local total = GAP * (#list - 1)
	for _, P in ipairs(list) do total = total + P.width end
	local right = e.plateR or (e.cx + (e.maxW or 0) / 2)
	local room = e.plateL and (right - e.plateL) or e.maxW
	local depth = e.plateOuter or e.outer or e.depth
	if e.tabFreeL and e.tabR and total > right - e.tabFreeL - GAP then
		right, room, depth = e.tabR, e.maxW, e.outer or e.depth
	end
	local level = math.max(0, (e.level or 2) - 2)
	local y = XPFrame.Y(e, depth - offset)
	for _, P in ipairs(list) do
		local need = math.min(P.width, P.need or P.width)
		P.shownW = math.max(1, (room and total > room) and need or P.width)
		local x = right - P.shownW / 2
		right = right - P.shownW - GAP
		local panel = P.frame
		panel:SetFrameLevel(level)
		panel.text:SetFrameLevel(level + 1)
		panel:SetWidth(P.shownW)
		panel:ClearAllPoints()
		panel:SetPoint(e.under and "TOP" or "BOTTOM", e.row1, e.anchor, x, y)
		panel:SetAlpha(alpha)
	end
end

-- Contents again (the 1 s ticker, an XP event) while open.
function XPInfo.Update()
	if phase ~= "in" then return end
	local members = Members(ns.XPFrame and ns.XPFrame.Edge())
	if not members then Gone() return end
	Sync(members)
	XPInfo.Place()
end

local function Open()
	local members = Members(ns.XPFrame and ns.XPFrame.Edge())
	if not members then return end
	local anyShown = false
	for _, P in pairs(panels) do if P.frame:IsShown() then anyShown = true end end
	if not anyShown then offset, alpha = SLIDE, 0 end
	local wasIn = phase == "in"
	phase = "in"
	Sync(members)
	if not ticker then ticker = C_Timer.NewTicker(1, Guard(XPInfo.Update)) end
	if wasIn and anyShown then XPInfo.Place() return end -- already out (or on its way): new contents in place
	Motion.Stop(XPInfo, "slide")
	if Instant() or (offset <= 0 and alpha >= 1) then
		offset, alpha = 0, 1
		XPInfo.Place()
		return
	end
	local o0, a0 = offset, alpha
	XPInfo.Place()
	if not phase then return end
	Motion.Run(XPInfo, "slide", IN_TIME, 0, function(p)
		offset, alpha = o0 * (1 - p), a0 + (1 - a0) * p
		XPInfo.Place()
	end, nil, Motion.EaseOut)
end

local function Close()
	StopTicker()
	local anyShown = false
	for _, P in pairs(panels) do if P.frame:IsShown() then anyShown = true end end
	if not anyShown then phase = nil return end
	phase = "out"
	Motion.Stop(XPInfo, "slide")
	if Instant() then Gone() return end
	local o0, a0 = offset, alpha
	Motion.Run(XPInfo, "slide", OUT_TIME, 0, function(p)
		offset, alpha = o0 + (SLIDE - o0) * p, a0 * (1 - p)
		XPInfo.Place()
	end, function() if phase == "out" then Gone() end end, EaseIn)
end

-- The pointer arrived on a bar of the frame (on) or left one (off: closes after GRACE unless it arrived on the other
-- bar). Either bar opens both panels.
function XPInfo.SetWanted(on)
	hideToken = hideToken + 1
	wanted = on and true or false
	if wanted then
		Open()
		return
	end
	local token = hideToken
	C_Timer.After(GRACE, Guard(function()
		if token == hideToken and not wanted then Close() end
	end))
end

if ns.XPRate and ns.XPRate.OnChange then ns.XPRate.OnChange(function() XPInfo.Update() end) end

-- For the harness and the self-test (whose: "player" or "pet"; yours when nil).
function XPInfo.Frame(whose) local P = panels[whose or "player"] return P and P.frame end
function XPInfo.Shown(whose) local P = panels[whose or "player"] return P ~= nil and P.frame:IsShown() end
function XPInfo.Phase() return phase end
function XPInfo.Offset() return offset end
function XPInfo.Rows(whose) local P = panels[whose or "player"] return P and P.rows or {} end
function XPInfo.Rules(whose) local P = panels[whose or "player"] return P and P.rules or {} end
function XPInfo.MinHeight() return MinHeight() end
function XPInfo.Need(whose) local P = panels[whose or "player"] return P and P.need end
-- The full width Place sums to choose the plate or the pet's tab (P.width; drawn narrower when the plate is short).
function XPInfo.Width(whose) local P = panels[whose or "player"] return P and P.width end
XPInfo.SLIDE, XPInfo.MIN_W, XPInfo.MIN_H, XPInfo.TITLE_H, XPInfo.LAYOUT, XPInfo.GAP = SLIDE, MIN_W, MIN_H, TITLE_H, LAYOUT, GAP
