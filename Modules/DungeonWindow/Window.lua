-- Dungeon run window, the frame (docs/mockups/dungeon-run-v4: src.html is the look, live.js the behaviour, motion.md
-- every motion; approved in full 2026-12-17). One frame, two looks: the window (244 wide, banner, gold-edged plate) and
-- docked in the objective list (Modules/Guide/TrackerDock.lua, the mock-up's docked state). Sizes are the mock-up's CSS
-- pixels = UI units.
--
-- Motion: every duration and delay of motion.md times Model.SLOW (4) through ns.Motion (one driver); Reduce motion = the
-- end state at once. In combat only what the fight changes moves (kills, loot, numbers, the clicked target); an
-- instance freed, the "ahead" word and the reset glow wait for the fight's end. Hover cards come and go at once.
--
-- Click to target (research 5.1): one SecureActionButton per portrait, type "macro", "/targetexact <name>", parented to
-- UIParent and laid over its portrait by screen position, only out of combat (never a child of or anchored to the
-- window: a protected child would lock the window's moving, sizing and hiding in combat, rulebook "Anchoring a protected
-- frame"). In combat the window does not move: no drag, and docked the dock keeps it where it is (TrackerDock's
-- "dragging"); closing waits for the fight's end. A group fight whose members' names we do not hold has no macro.
local _, ns = ...

local Wn = {}
ns.DungeonWindow = Wn

local Mo, R = ns.DungeonWindowModel, ns.DungeonWindowRun
local Guard = ns.Guard("dungeon window")
local Plain = ns.Plain

local SLOW = Mo.SLOW
-- (every file of ours is named with its .png: the client looks for .blp and .tga alone when a path has no extension -
-- live 2026-12-17, GetTexture nil for "...DungeonWindow\\Close", every icon of this window and the map blank)
local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\DungeonWindow\\"
local FONT = "Fonts\\FRIZQT__.TTF"
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
-- Smooth shapes drawn at about the size they show (docs/tools/make-smooth-art.py; the user 2026-12-17: "..." - the client shrinks an addon .png without mipmaps, so a 128 px ring at 48 px stepped): a white ring (band
-- 3/22 of its radius) and a white disc with a soft edge, 64 px each.
local RING = "Interface\\AddOns\\SpookieUI\\Media\\Textures\\Ring64.png"
local WIDTH, DOCK_WIDTH = 244, 250
local BANNER, BAR = 66, 21
local FARM_H = 26 -- the farm section over the bosses (0.99.569: time, kills, opened, each in a fixed slot)
local NUMS_H, CALM_H = 46, 26 -- (the numbers row: 6 more since 0.99.543 for the line over it)
local ICON_CROP, ROW_CROP = 0.054, 0.076 -- background-size 112 % / 118 %

-- The drawing itself (colours, plates, edges, number text, icon buttons) is shared with Farming: UI/DarkPanel.lua.
local D = ns.DarkPanel
local C, Tex, Font, Shadowed, Measure, Atlas, Gradient, Edge = D.C, D.Tex, D.Font, D.Shadowed, D.Measure, D.Atlas, D.Gradient, D.Edge
local Shadow, Plate, Disc, CoinText, NumberText, IconButton, Rgb = D.Shadow, D.Plate, D.Disc, D.CoinText, D.NumberText, D.IconButton, D.Rgb
Wn.C, Wn.Measure, Wn.CoinText = C, Measure, CoinText

--------------------------------------------------------------------------------
-- Motion: motion.md's times x SLOW, ease-out = cubic-bezier(.23,1,.32,1), ease-in for leaving only
--------------------------------------------------------------------------------

local function Bezier(x1, y1, x2, y2)
	return function(t)
		if t <= 0 then return 0 end
		if t >= 1 then return 1 end
		local a, b, u = 0, 1, t
		for _ = 1, 26 do
			u = (a + b) / 2
			local x = 3 * (1 - u) * (1 - u) * u * x1 + 3 * (1 - u) * u * u * x2 + u * u * u
			if x < t then a = u else b = u end
		end
		return 3 * (1 - u) * (1 - u) * u * y1 + 3 * (1 - u) * u * u * y2 + u * u * u
	end
end
local OUT, IN = Bezier(0.23, 1, 0.32, 1), Bezier(0.4, 0, 1, 1)
local function LIN(t) return t end
Wn.OUT, Wn.IN = OUT, IN

local function Reduced() return ns.Motion == nil or ns.Motion.reduced == true end

-- One tween: ms and delay in motion.md's base times.
local function Run(owner, slot, ms, delay, step, ease, done)
	local Motion = ns.Motion
	if Reduced() or not ms or ms <= 0 then
		if Motion then Motion.Stop(owner, slot) end
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, ms / 1000 * SLOW, (delay or 0) / 1000 * SLOW, step, done, ease or OUT)
end

-- Go(o, { field = to }, ms, delay, ease, done): o's numbers from wherever they are when it starts (a newer one on the
-- same fields retargets from there); o.apply(o) draws them.
local function Go(o, to, ms, delay, ease, done)
	local keys = {}
	for k in pairs(to) do keys[#keys + 1] = k end
	table.sort(keys)
	local from
	Run(o, table.concat(keys, ","), ms, delay, function(p)
		if not from then
			if p <= 0 then return end
			from = {}
			for _, k in ipairs(keys) do from[k] = o[k] end
		end
		for _, k in ipairs(keys) do o[k] = from[k] + (to[k] - from[k]) * p end
		o.apply(o)
	end, ease, done)
end
Wn.Go = Go

local gen = 0 -- a new window (Mount) cancels what an older one asked for later
local function Later(ms, fn)
	if Reduced() or not ms or ms <= 0 then fn() return end
	local g = gen
	C_Timer.After(ms / 1000 * SLOW, Guard(function() if g == gen then fn() end end))
end

--------------------------------------------------------------------------------
-- State of the window on screen
--------------------------------------------------------------------------------

local win          -- the frame
local P = {}       -- its parts
local S = {}       -- what it shows: run, mode, order, docked, combat, defer, out ("left" | "done"), shut, scroll
local card         -- the hover card
local overlays = {} -- secure target buttons, one per portrait
local overlaysWanted = false
local busyUntil = 0
local closedFor -- a run's start: the player closed the window for that run
local ticker
local db

local function Settings() return db or {} end

--------------------------------------------------------------------------------
-- Portraits
--------------------------------------------------------------------------------

local function Portrait(parent, size)
	local t = CreateFrame("Frame", nil, parent)
	t:SetSize(size, size)
	t.glow = t:CreateTexture(nil, "BACKGROUND", nil, -2)
	t.glow:SetTexture(MEDIA .. "Glow.png")
	t.glow:SetPoint("CENTER")
	t.glow:SetVertexColor(1, 210 / 255, 70 / 255)
	t.glow:SetAlpha(0)
	t.d1 = Disc(t, "BACKGROUND", 0, size + 6, { 0, 0, 0 })
	-- the ring: a smooth ring picture (report 20261217-204050: "..." - three stacked discs left a
	-- 1-pixel edge), tinted; its inner edge meets the portrait
	t.ring = t:CreateTexture(nil, "BACKGROUND", nil, 1)
	t.ring:SetTexture(RING)
	t.ring:SetSize(size + 6, size + 6)
	t.ring:SetPoint("CENTER")
	t.ring:SetVertexColor(C.ring[1], C.ring[2], C.ring[3])
	t.mask = t:CreateMaskTexture()
	t.mask:SetTexture(CIRCLE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	t.mask:SetPoint("CENTER")
	t.grey = t:CreateTexture(nil, "ARTWORK", nil, 0)
	t.grey:SetPoint("CENTER")
	t.grey:AddMaskTexture(t.mask)
	t.col = t:CreateTexture(nil, "ARTWORK", nil, 1)
	t.col:SetPoint("CENTER")
	t.col:AddMaskTexture(t.mask)
	t.mark = t:CreateTexture(nil, "ARTWORK", nil, 2)
	t.mark:SetPoint("CENTER")
	t.mark:Hide()
	t.top = CreateFrame("Frame", nil, t)
	t.top:SetAllPoints()
	t.top:SetFrameLevel(t:GetFrameLevel() + 4)
	t.ckF = CreateFrame("Frame", nil, t.top)
	t.ckF:SetPoint("CENTER")
	t.ck = t.ckF:CreateTexture(nil, "OVERLAY")
	t.ck:SetAllPoints()
	Atlas(t.ck, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
	t.star = t.top:CreateTexture(nil, "OVERLAY", nil, 1)
	t.star:SetSize(14, 14)
	t.star:SetPoint("TOPRIGHT", t, "TOPRIGHT", 3, 3)
	Atlas(t.star, "vignettekill", "Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
	t.star:Hide()
	-- the drawn state, tweened: ringC (colour), cA (the colour picture over its grey copy), ck (check alpha, scale), gA (glow)
	t.ringC = { r = C.ring[1], g = C.ring[2], b = C.ring[3], apply = function(o) t.ring:SetVertexColor(o.r, o.g, o.b) end }
	t.cO = { a = 1, apply = function(o)
		t.col:SetAlpha(o.a)
		t.grey:SetAlpha(o.a < 1 and 1 or 0)
		if t.model then t.model:SetAlpha(0.45 + 0.55 * o.a) end
		if t.mark:IsShown() then t.mark:SetDesaturated(o.a < 0.5) end
	end }
	t.ckO = { a = 0, s = 1, apply = function(o)
		t.ckF:SetAlpha(o.a)
		t.ckF:SetScale(math.max(0.01, o.s))
	end }
	t.gO = { a = 0, apply = function(o) t.glow:SetAlpha(0.85 * o.a) end }
	t.cO.apply(t.cO) t.ckO.apply(t.ckO) t.gO.apply(t.gO) t.ringC.apply(t.ringC)
	function t:Size(s)
		self.size = s
		self:SetSize(s, s)
		self.d1:SetSize(s + 6, s + 6)
		self.ring:SetSize(s + 6, s + 6)
		-- the picture 2 wider than the ring's opening: the round mask's hard edge lies under the smooth ring
		self.mask:SetSize(s + 2, s + 2)
		self.grey:SetSize(s + 2, s + 2)
		self.col:SetSize(s + 2, s + 2)
		self.mark:SetSize(math.floor(s * 0.62), math.floor(s * 0.62))
		self.glow:SetSize(s * 2, s * 2)
		local ck = s >= 32 and 20 or 16
		self.ckF:SetSize(ck, ck)
		if self.model then self.model:SetSize(math.floor(s * 0.7), math.floor(s * 0.7)) end
	end
	t:Size(size)
	return t
end

-- The picture of an entry: the game's portrait camera; a framed model where that camera shows nothing useful
-- (Model.NO_PORTRAIT); the elite mark when no model is known.
local function Picture(t, entry)
	local display = entry and type(entry.display) == "number" and entry.display > 0 and entry.display or nil
	t.col:Show() t.grey:Show() t.mark:Hide()
	if t.model then t.model:Hide() end
	if display and Mo.NO_PORTRAIT[display] then
		t.col:Hide() t.grey:Hide()
		if not t.model then
			t.model = CreateFrame("PlayerModel", nil, t)
			t.model:SetPoint("CENTER")
			t.model:SetFrameLevel(t:GetFrameLevel() + 1)
			t:Size(t.size)
		end
		t.model:Show()
		pcall(t.model.SetDisplayInfo, t.model, display)
		if ns.ModelFit and ns.ModelFit.Attach then pcall(ns.ModelFit.Attach, t.model) end
		return
	end
	local ok = display and SetPortraitTextureFromCreatureDisplayID
		and pcall(SetPortraitTextureFromCreatureDisplayID, t.col, display)
		and pcall(SetPortraitTextureFromCreatureDisplayID, t.grey, display)
	if ok then
		t.grey:SetDesaturated(true)
		t.grey:SetVertexColor(0.62, 0.62, 0.62)
		return
	end
	t.col:Hide() t.grey:Hide()
	t.mark:Show()
	Atlas(t.mark, "nameplates-icon-elite-gold", "Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
end
Wn.Picture = Picture
-- The dungeon map window (Modules/DungeonMap) draws its bosses, plate, buttons and fonts with these same parts.
Wn.Kit = { Portrait = Portrait, Plate = Plate, Shadow = Shadow, Edge = Edge, Disc = Disc, Font = Font, Atlas = Atlas,
	Gradient = Gradient, IconButton = IconButton, MEDIA = MEDIA }

local function RingColor(i)
	local e = R.Bosses()[i]
	if S.run and S.run.killed[i] then return C.dead end
	if S.target == i then return C.tgt end
	return e and e.rare and C.rare or C.ring
end

--------------------------------------------------------------------------------
-- The hover card: next to what you point at (right of it, left only when the screen has no room), its top level with
-- it, a small soft shadow, no mouse, at once (the user 2026-12-17)
--------------------------------------------------------------------------------

local function BuildCard()
	card = CreateFrame("Frame", "SpookieUIDungeonWindowCard", UIParent)
	card:SetFrameStrata("TOOLTIP")
	card:EnableMouse(false)
	card:SetClampedToScreen(true)
	card:Hide()
	card.shadow = Shadow(card)
	card.plate = Plate(card, C.card)
	card.plate.o:Hide()
	-- boss
	card.boss = CreateFrame("Frame", nil, card)
	card.boss:SetAllPoints()
	card.face = Portrait(card.boss, 72)
	card.face:SetPoint("TOP", 0, -10)
	card.name = Font(card.boss, 14, C.gold)
	card.name:SetPoint("TOPLEFT", 9, -89)
	card.name:SetWidth(132)
	card.name:SetWordWrap(true)
	card.name:SetJustifyH("LEFT")
	card.stateIcon = card.boss:CreateTexture(nil, "OVERLAY")
	card.stateIcon:SetSize(13, 13)
	card.state = Font(card.boss, 11, C.mute)
	card.state:SetPoint("LEFT", card.stateIcon, "RIGHT", 5, 0)
	-- item and gold
	card.list = CreateFrame("Frame", nil, card)
	card.list:SetAllPoints()
	card.icon = card.list:CreateTexture(nil, "ARTWORK")
	card.icon:SetSize(30, 30)
	card.icon:SetPoint("TOPLEFT", 9, -8)
	card.icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	card.iconBack = Tex(card.list, "BORDER", 0, { 0, 0, 0 })
	card.iconBack:SetPoint("TOPLEFT", card.icon, "TOPLEFT", -1, 1)
	card.iconBack:SetPoint("BOTTOMRIGHT", card.icon, "BOTTOMRIGHT", 1, -1)
	card.title = Font(card.list, 13, C.white)
	card.title:SetWordWrap(true)
	card.title:SetJustifyH("LEFT")
	card.rows = {}
	card.sum = Tex(card.list, "ARTWORK", 0, C.line)
	card.sum:SetHeight(1)
end

local function CardRow(i)
	local r = card.rows[i]
	if r then return r end
	r = { l = Font(card.list, 11, C.mute), v = Font(card.list, 11, C.white) }
	r.v:SetJustifyH("RIGHT")
	card.rows[i] = r
	return r
end

-- Places the card beside the hovered region (right of it; left when the screen has no room), top level with it.
local function PlaceCard(owner)
	local scale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local left, right, top = Plain(owner:GetLeft(), "number"), Plain(owner:GetRight(), "number"), Plain(owner:GetTop(), "number")
	card:ClearAllPoints()
	if not (left and right and top) then card:SetPoint("CENTER") return end
	left, right, top = left * scale, right * scale, top * scale
	local cw, ch = card:GetWidth(), card:GetHeight()
	local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
	local x = right + 6
	if x + cw > sw - 4 then x = left - 6 - cw end
	local y = math.min(top, sh - 4)
	y = math.max(y, ch + 4)
	card:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
	card.placedX, card.placedY = x, y
end

local function ShowCard(owner)
	PlaceCard(owner)
	card:Show()
end

local function HideCard()
	if card then card:Hide() end
	if S.hot then S.hot.hot:SetShown(false) S.hot = nil end
end
Wn.HideCard = HideCard

local function BossCard(owner, i)
	if not card then BuildCard() end
	local e = R.Bosses()[i]
	if not e then return end
	card.list:Hide() card.boss:Show()
	card:SetWidth(150)
	Picture(card.face, e)
	local dead = S.run and S.run.killed[i]
	card.face.ringC.r, card.face.ringC.g, card.face.ringC.b = unpack(e.rare and C.rare or C.ring)
	card.face.ringC.apply(card.face.ringC)
	card.face.cO.a = 1
	card.face.cO.apply(card.face.cO)
	card.name:SetText(e.name)
	-- (the lines from the name's own width too: the game can answer one line's height for a name it wraps in two, and
	-- the card then ended above "Hungerer" - report 20261218-030350, Taragaman the Hungerer)
	local lines = math.max(1, math.ceil((Measure(14, e.name) + 1) / 132))
	local nameH = math.max(17 * lines, Plain(card.name:GetStringHeight(), "number") or 17)
	card.stateIcon:ClearAllPoints()
	card.stateIcon:SetPoint("TOPLEFT", 9, -(89 + nameH + 2))
	if dead then
		Atlas(card.stateIcon, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
		local at = date("%H:%M", dead)
		card.state:SetText(("Killed %s, %s in"):format(at, Mo.Clock(dead - S.run.started)))
		card.stateIcon:Show() card.state:Show()
	elseif e.rare then
		Atlas(card.stateIcon, "vignettekill", "Interface\\TargetingFrame\\UI-TargetingFrame-Skull")
		card.state:SetText("Rare")
		card.stateIcon:Show() card.state:Show()
	else
		card.stateIcon:Hide() card.state:Hide()
	end
	card:SetHeight(89 + nameH + ((dead or e.rare) and 17 or 0) + 10)
	ShowCard(owner)
end

-- rows: { { label, value, sum } } ; head: { icon, title, color } or nil
local function ListCard(owner, width, head, rows)
	if not card then BuildCard() end
	card.boss:Hide() card.list:Show()
	card:SetWidth(width)
	local y = 8
	if head then
		card.icon:SetTexture(head.icon)
		card.icon:Show()
		card.iconBack:Show()
		card.title:SetWidth(width - 18 - 38)
		card.title:SetText(head.title or "")
		local c = head.color or C.white
		card.title:SetTextColor(c[1], c[2], c[3])
		card.title:ClearAllPoints()
		local th = math.max(15, Plain(card.title:GetStringHeight(), "number") or 15)
		card.title:SetPoint("LEFT", card.icon, "RIGHT", 8, 0)
		card.title:Show()
		y = y + math.max(30, th) + 7
	else
		card.icon:Hide() card.title:Hide() card.iconBack:Hide()
	end
	card.sum:Hide()
	for i, row in ipairs(rows) do
		local r = CardRow(i)
		if row.sum then
			y = y + 6
			card.sum:ClearAllPoints()
			card.sum:SetPoint("TOPLEFT", 9, -y)
			card.sum:SetPoint("TOPRIGHT", -9, -y)
			card.sum:Show()
			y = y + 6
		end
		local lc = row.sum and C.gold or C.mute
		r.l:SetTextColor(lc[1], lc[2], lc[3])
		local vc = row.sum and C.gold or C.white
		r.v:SetTextColor(vc[1], vc[2], vc[3])
		r.l:SetText(row[1])
		r.v:SetText(row[2] or "")
		r.l:ClearAllPoints() r.l:SetPoint("TOPLEFT", 9, -y)
		r.v:ClearAllPoints() r.v:SetPoint("TOPRIGHT", -9, -y)
		r.l:Show() r.v:Show()
		y = y + 15 + (i < #rows and 2 or 0)
	end
	for i = #rows + 1, #card.rows do card.rows[i].l:Hide() card.rows[i].v:Hide() end
	card:SetHeight(y + 8)
	ShowCard(owner)
end

local function ItemCard(owner, id)
	local run = S.run
	if not run then return end
	local name, quality, icon = R.ItemInfo(id)
	local n = run.items[id] or 0
	local each, how = R.Each(id)
	local rows = { { "Looted", tostring(n) } }
	if R.IsQuest(id) then
		rows[2] = { "Quest item", "" }
	elseif each then
		rows[2] = { how == "vendor" and "Vendor" or "Auction House", CoinText(each * n) }
	else
		rows[2] = { "No price yet", "" }
	end
	ListCard(owner, 168, { icon = icon or 134400, title = name or ("Item " .. id), color = C.quality[quality or 1] }, rows)
end

local function GoldCard(owner)
	local s = R.Sums(S.run)
	ListCard(owner, 168, nil, {
		{ "Items (AH - 5%)", CoinText(s.items) },
		{ "Grey items", CoinText(s.greys) },
		{ "Money (corpses)", CoinText(s.coin) },
		{ "Total", CoinText(s.total), sum = true },
	})
end

--------------------------------------------------------------------------------
-- Building the frame
--------------------------------------------------------------------------------

local Resize, DrawNums, SetMode, ScrollTo, ShowList, HideList, ShowMenu, HideMenu, Leave, PlaceOverlays

local function Build()
	win = CreateFrame("Frame", "SpookieUIDungeonWindow", UIParent)
	win:SetFrameStrata("MEDIUM")
	-- (not toplevel: a click must never raise it above the portraits' secure buttons, which lie 30 levels above it)
	-- (not clamped by the client: a clamp would move the window on its own as it grows, off its secure buttons in a
	-- fight; a drop is kept on the screen instead)
	win:SetMovable(true)
	win:EnableMouse(true)
	win:SetWidth(WIDTH)
	win:SetHeight(200)
	win:Hide()
	P.shadow = Shadow(win, 0.9)
	P.plate = Plate(win, C.bg)
	-- the background's opacity (Settings().bgAlpha, the cog's slider): the plate, its edge and shadow, the docked
	-- backdrop and the farm row's band fade together; the header art and the text stay
	P.bgO = { a = 1, apply = function(o) Wn.ApplyBg(o.a) end }
	-- the gold corner marks (the mock-up's ::after: 11 x 2 and 2 x 11 at each outer corner)
	P.corners = {}
	for _, spec in ipairs({ { "TOPLEFT", -3, 3, 11, 2 }, { "TOPLEFT", -3, 3, 2, 11 }, { "TOPRIGHT", 3, 3, 11, 2 }, { "TOPRIGHT", 3, 3, 2, 11 },
		{ "BOTTOMLEFT", -3, -3, 11, 2 }, { "BOTTOMLEFT", -3, -3, 2, 11 }, { "BOTTOMRIGHT", 3, -3, 11, 2 }, { "BOTTOMRIGHT", 3, -3, 2, 11 } }) do
		local t = Tex(win, "BORDER", 2, C.corner)
		t:SetSize(spec[4], spec[5])
		t:SetPoint(spec[1], spec[2], spec[3])
		P.corners[#P.corners + 1] = t
	end
	-- the unlocked outline (outline 1 dashed #e9c765, offset 6)
	P.dash = {}
	for i = 1, 4 do
		local t = win:CreateTexture(nil, "BORDER", nil, 3)
		t:SetTexture(MEDIA .. (i <= 2 and "DashH.png" or "DashV.png"))
		t:SetVertexColor(C.dash[1], C.dash[2], C.dash[3])
		if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
		P.dash[i] = t
	end
	-- (the strip is 512 long, 4 on and 4 off: each side takes as much of it as it is long)
	win:SetScript("OnSizeChanged", function(self, w, h)
		w, h = Plain(w, "number") or WIDTH, Plain(h, "number") or 300
		P.dash[1]:SetTexCoord(0, math.min(1, (w + 12) / 512), 0, 1) P.dash[2]:SetTexCoord(0, math.min(1, (w + 12) / 512), 0, 1)
		P.dash[3]:SetTexCoord(0, 1, 0, math.min(1, (h + 12) / 512)) P.dash[4]:SetTexCoord(0, 1, 0, math.min(1, (h + 12) / 512))
	end)
	P.dash[1]:SetPoint("TOPLEFT", -6, 6) P.dash[1]:SetPoint("TOPRIGHT", 6, 6)
	P.dash[2]:SetPoint("BOTTOMLEFT", -6, -6) P.dash[2]:SetPoint("BOTTOMRIGHT", 6, -6)
	P.dash[3]:SetPoint("TOPLEFT", -6, 6) P.dash[3]:SetPoint("BOTTOMLEFT", -6, -6)
	P.dash[4]:SetPoint("TOPRIGHT", 6, 6) P.dash[4]:SetPoint("BOTTOMRIGHT", 6, -6)

	-- banner
	local ban = CreateFrame("Frame", nil, win)
	P.ban = ban
	ban:SetPoint("TOPLEFT") ban:SetPoint("TOPRIGHT")
	ban:SetHeight(BANNER)
	ban.art = ban:CreateTexture(nil, "BACKGROUND", nil, 0)
	ban.art:SetAllPoints()
	ban.g1 = ban:CreateTexture(nil, "BACKGROUND", nil, 1)
	ban.g1:SetPoint("TOPLEFT") ban.g1:SetPoint("TOPRIGHT") ban.g1:SetHeight(BANNER * 0.34)
	Gradient(ban.g1, "VERTICAL", { 0, 0, 0, 0 }, { 0, 0, 0, 0.28 })
	ban.g2 = ban:CreateTexture(nil, "BACKGROUND", nil, 1)
	ban.g2:SetPoint("TOPLEFT", 0, -BANNER * 0.34) ban.g2:SetPoint("TOPRIGHT", 0, -BANNER * 0.34) ban.g2:SetHeight(BANNER * 0.28)
	Gradient(ban.g2, "VERTICAL", { 18 / 255, 16 / 255, 14 / 255, 0.35 }, { 0, 0, 0, 0 })
	ban.g3 = ban:CreateTexture(nil, "BACKGROUND", nil, 1)
	ban.g3:SetPoint("BOTTOMLEFT") ban.g3:SetPoint("BOTTOMRIGHT") ban.g3:SetHeight(BANNER * 0.38)
	Gradient(ban.g3, "VERTICAL", { C.bg[1], C.bg[2], C.bg[3], 1 }, { 18 / 255, 16 / 255, 14 / 255, 0.35 })
	ban.name = Shadowed(Font(ban, 18, C.gold))
	ban.name:SetPoint("BOTTOMLEFT", 9, 6)
	ban.name:SetJustifyH("LEFT")
	ban.timer = NumberText(ban, 18, C.white, true)
	ban.timer.frame:SetPoint("BOTTOMRIGHT", -9, 7)
	-- (0.99.569: the header time is gone, the farm section's clock is the one time - the user: "not two")
	ban.timer.frame:Hide()
	-- the buttons: loot, reset, lock, cog, close (right 6, top 6, 2 apart)
	P.btn = {}
	local names = { { "loot", "Loot" }, { "reset", "Reset" }, { "lock", "Locked" }, { "menu", "Cog" }, { "x", "Minus" } }
	for k, spec in ipairs(names) do
		local b = IconButton(ban, spec[2])
		b:SetPoint("TOPRIGHT", -6 - (#names - k) * 20, -6)
		P.btn[spec[1]] = b
	end
	P.btn.reset.check = P.btn.reset:CreateTexture(nil, "ARTWORK", nil, 2)
	P.btn.reset.check:SetSize(14, 14)
	P.btn.reset.check:SetPoint("CENTER")
	Atlas(P.btn.reset.check, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
	P.btn.reset.checkO = { a = 0, s = 1, apply = function(o) P.btn.reset.check:SetAlpha(o.a) P.btn.reset.check:SetSize(14 * o.s, 14 * o.s) end }
	P.btn.reset.checkO.apply(P.btn.reset.checkO)
	P.resetO = { c = 0, b = 0, g = 0, apply = function(o) Wn.ApplyReset(o) end }
	-- the FPS box, Zul'Farrak only (the user 2026-12-19: "..."): the game setting useMaxFPS, the cap itself (maxFPS) left as it is
	local fps = CreateFrame("Button", nil, ban)
	P.btn.fps = fps
	fps:SetSize(40, 18)
	fps.box = CreateFrame("Frame", nil, fps)
	fps.box:SetSize(14, 14)
	fps.box:SetPoint("LEFT", 0, 0)
	fps.box.bg = Tex(fps.box, "BACKGROUND", 0, { 0, 0, 0 }, 0.55) fps.box.bg:SetAllPoints()
	fps.box.edge = Edge(fps.box, "BORDER", 0, C.btnEdge, 0)
	fps.check = fps.box:CreateTexture(nil, "ARTWORK")
	fps.check:SetSize(14, 14)
	fps.check:SetPoint("CENTER")
	Atlas(fps.check, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
	fps.label = Shadowed(Font(fps, 11, C.soft))
	fps.label:SetPoint("LEFT", fps.box, "RIGHT", 4, 0)
	fps.label:SetText("FPS")
	function fps:Update()
		local ok, on = pcall(C_CVar.GetCVarBool, "useMaxFPS")
		on = ok and on == true
		self.on = on
		self.check:SetShown(on)
		local c = (on or self.hover) and C.gold or C.soft
		self.label:SetTextColor(c[1], c[2], c[3])
		local w = math.ceil(Plain(self.label:GetUnboundedStringWidth(), "number") or 22)
		self:SetWidth(14 + 4 + w)
	end
	local function FpsTip(self)
		self.hover = true
		self:Update()
		local okM, cap = pcall(C_CVar.GetCVar, "maxFPS")
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Lock foreground FPS", 1, 1, 1)
		GameTooltip:AddLine(self.on and "On" or "Off", self.on and 0.31 or 0.7, self.on and 0.83 or 0.67, self.on and 0.35 or 0.6)
		if okM and cap then GameTooltip:AddLine("Max FPS: " .. tostring(cap), 0.9, 0.8, 0.5) end
		GameTooltip:Show()
	end
	fps:SetScript("OnEnter", Guard(FpsTip))
	fps:SetScript("OnClick", Guard(function(self)
		pcall(C_CVar.SetCVar, "useMaxFPS", self.on and "0" or "1")
		self:Update()
		if self:IsMouseOver() then FpsTip(self) end
	end))
	fps:SetScript("OnLeave", function(self) self.hover = false self:Update() GameTooltip:Hide() end)
	fps:Hide()

	-- docked bar (the objective list's header look)
	local bar = CreateFrame("Frame", nil, win)
	P.bar = bar
	bar:SetPoint("TOPLEFT") bar:SetPoint("TOPRIGHT")
	bar:SetHeight(BAR)
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	Gradient(bar.bg, "HORIZONTAL", { 40 / 255, 30 / 255, 18 / 255, 0.92 }, { 40 / 255, 30 / 255, 18 / 255, 0.25 })
	bar.line = Tex(bar, "BORDER", 0, Rgb("#8d6f3a"))
	bar.line:SetPoint("BOTTOMLEFT") bar.line:SetPoint("BOTTOMRIGHT") bar.line:SetHeight(1)
	bar.name = Shadowed(Font(bar, 13, C.gold))
	bar.name:SetPoint("LEFT", 8, 0)
	bar.name:SetJustifyH("LEFT")
	bar.name:SetWordWrap(false)
	bar.time = Shadowed(Font(bar, 11, Rgb("#e9e2d3")))
	bar.name:SetPoint("RIGHT", bar.time, "LEFT", -6, 0)
	bar.cog = IconButton(bar, "Cog")
	bar.cog:SetPoint("RIGHT", -2, 0)
	bar.time:SetPoint("RIGHT", bar.cog, "LEFT", -6, 0)
	bar.inner = Tex(win, "BACKGROUND", -4, Rgb("#0f0c0a"), 0.7)
	bar.inner:SetPoint("TOPLEFT", 0, -BAR) bar.inner:SetPoint("BOTTOMRIGHT")
	bar:Hide()

	-- the thin gold progress line
	local pr = CreateFrame("Frame", nil, win)
	P.pr = pr
	pr:SetPoint("TOPLEFT", 0, -BANNER) pr:SetPoint("TOPRIGHT", 0, -BANNER)
	pr:SetHeight(2)
	pr.bg = Tex(pr, "BACKGROUND", 0, C.prBg) pr.bg:SetAllPoints()
	pr.glow = Tex(pr, "BORDER", 0, { 1, 200 / 255, 80 / 255 }, 0.3)
	pr.glow:SetPoint("LEFT", 0, 0) pr.glow:SetHeight(6)
	pr.fill = pr:CreateTexture(nil, "ARTWORK")
	pr.fill:SetPoint("TOPLEFT") pr.fill:SetPoint("BOTTOMLEFT")
	Gradient(pr.fill, "HORIZONTAL", { C.prA[1], C.prA[2], C.prA[3], 1 }, { C.prB[1], C.prB[2], C.prB[3], 1 })
	P.prO = { v = 0, apply = function(o)
		local total = S.prTotal or 1
		local w = total > 0 and math.max(0, math.min(1, o.v / total)) * (win:GetWidth()) or 0
		pr.fill:SetWidth(math.max(0.01, w)) pr.glow:SetWidth(math.max(0.01, w))
		pr.fill:SetShown(w > 0.5) pr.glow:SetShown(w > 0.5)
	end }

	-- the farm section over the bosses (the user 2026-12-19: "...", the header
	-- time gone so there are not two; "they move around when the numbers change": each sits in a fixed slot, on the
	-- numbers' grid below - 70 | the rest | 70 between 9 and 9 - and a number grows to the right only)
	local farm = CreateFrame("Frame", nil, win)
	P.farm = farm
	farm:SetHeight(FARM_H)
	farm.bg = Tex(farm, "BACKGROUND", 1, { 0, 0, 0 }, 0.22) farm.bg:SetAllPoints()
	farm.line = Tex(farm, "BORDER", 0, C.line2) farm.line:SetPoint("BOTTOMLEFT") farm.line:SetPoint("BOTTOMRIGHT") farm.line:SetHeight(1)
	farm.slots = {}
	for k, file in ipairs({ "INV_Misc_PocketWatch_01", "INV_Misc_Bone_HumanSkull_01", "INV_Box_01" }) do
		local slot = CreateFrame("Frame", nil, farm)
		slot:SetPoint("TOP", 0, -5)
		slot:SetHeight(FARM_H - 10)
		slot:EnableMouse(true)
		if k > 1 then
			slot.div = Tex(slot, "BORDER", 0, C.line)
			slot.div:SetPoint("TOPLEFT") slot.div:SetPoint("BOTTOMLEFT") slot.div:SetWidth(1)
		end
		slot.icon = slot:CreateTexture(nil, "ARTWORK")
		slot.icon:SetSize(15, 15)
		slot.icon:SetPoint("LEFT", k > 1 and 9 or 0, 0)
		slot.icon:SetTexture("Interface\\Icons\\" .. file)
		slot.icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
		slot.text = Font(slot, 12, C.white)
		slot.text:SetPoint("LEFT", slot.icon, "RIGHT", 5, 0)
		slot.text:SetPoint("RIGHT", -2, 0)
		slot.text:SetJustifyH("LEFT")
		slot.text:SetWordWrap(false)
		slot.word = ({ "Time farmed here", "Kills", "Chests opened" })[k]
		slot:SetScript("OnEnter", Guard(function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(self.word, 1, 1, 1)
			if k == 1 then GameTooltip:AddLine("Every run since you closed the window or came from another dungeon", nil, nil, nil, true) end
			GameTooltip:Show()
		end))
		slot:SetScript("OnLeave", function() GameTooltip:Hide() end)
		farm.slots[k] = slot
	end
	farm.slots[1]:SetPoint("LEFT", 9, 0) farm.slots[1]:SetWidth(70)
	farm.slots[3]:SetPoint("RIGHT", -9, 0) farm.slots[3]:SetWidth(70)
	farm.slots[2]:SetPoint("LEFT", farm.slots[1], "RIGHT") farm.slots[2]:SetPoint("RIGHT", farm.slots[3], "LEFT")

	-- tiles
	P.tiles = CreateFrame("Frame", nil, win)
	P.tiles:SetPoint("TOPLEFT", farm, "BOTTOMLEFT")
	P.tiles:SetPoint("TOPRIGHT", farm, "BOTTOMRIGHT")
	P.tiles:SetHeight(1)
	P.portraits = {}

	-- numbers: XP/hr | Gold | Gold/hr (grid 70 / 1fr / 70, padding 1 9 8, a line before the 2nd and 3rd)
	local nums = CreateFrame("Frame", nil, win)
	P.nums = nums
	nums:SetPoint("TOPLEFT", P.tiles, "BOTTOMLEFT")
	nums:SetPoint("TOPRIGHT", P.tiles, "BOTTOMRIGHT")
	nums:SetHeight(NUMS_H)
	-- the line between the bosses and the numbers (report 20261217-235035: "..."), as the one over Instances
	nums.line = Tex(nums, "BORDER", 0, C.line2) nums.line:SetPoint("TOPLEFT") nums.line:SetPoint("TOPRIGHT") nums.line:SetHeight(1)
	nums.cells = {}
	for k = 1, 3 do
		local c = CreateFrame("Frame", k == 2 and "SpookieUIDungeonWindowGold" or nil, nums)
		c:EnableMouse(k == 2)
		c.label = Font(c, 10, C.soft)
		c.value = NumberText(c, 15, C.white)
		if k > 1 then
			c.div = Tex(c, "BORDER", 0, C.line)
			c.div:SetPoint("TOPLEFT") c.div:SetPoint("BOTTOMLEFT") c.div:SetWidth(1)
		end
		c.label:SetPoint("TOPLEFT", k > 1 and 9 or 0, 0)
		c.value.frame:SetPoint("TOPLEFT", k > 1 and 9 or 0, -13)
		nums.cells[k] = c
	end
	-- the grid: 70 | the rest | 70 between 9 and 9, the cells' top at 1, 31 high
	local cells = nums.cells
	for _, c in ipairs(cells) do c:SetHeight(31) end
	cells[1]:SetPoint("TOPLEFT", 9, -7) cells[1]:SetWidth(70)
	cells[3]:SetPoint("TOPRIGHT", -9, -7) cells[3]:SetWidth(70)
	nums.farm = farm.slots -- (the farm section's slots, above)
	cells[2]:SetPoint("TOPLEFT", cells[1], "TOPRIGHT") cells[2]:SetPoint("BOTTOMRIGHT", cells[3], "BOTTOMLEFT")
	nums.cells[1].label:SetText("XP/hr")
	nums.cells[2].label:SetText("Gold")
	nums.cells[3].label:SetText("Gold/hr")
	nums.cells[2]:SetScript("OnEnter", Guard(function(self) if S.run then GoldCard(self) end end))
	nums.cells[2]:SetScript("OnLeave", HideCard)
	P.numO = { xp = 0, gold = 0, rate = -1, apply = function() DrawNums() end }

	-- loot (the box's height tweens; the viewports clip)
	local lw = CreateFrame("Frame", nil, win)
	P.lw = lw
	lw:SetPoint("TOPLEFT", nums, "BOTTOMLEFT")
	lw:SetPoint("TOPRIGHT", nums, "BOTTOMRIGHT")
	lw:SetHeight(0.01)
	lw:SetClipsChildren(true)
	lw:EnableMouseWheel(true)
	lw.bg = Tex(lw, "BACKGROUND", 0, C.pop) lw.bg:SetAllPoints()
	lw.line = Tex(lw, "BORDER", 0, C.line2) lw.line:SetPoint("TOPLEFT") lw.line:SetPoint("TOPRIGHT") lw.line:SetHeight(1)
	lw:SetScript("OnMouseWheel", Guard(function(_, delta)
		if not S.view then return end
		local M = Mo.MODE[S.mode]
		ScrollTo(math.floor(S.view.sc.y / M.row + 0.5) + (delta < 0 and 1 or -1))
	end))
	P.lwO = { h = 0, la = 0, bg = 0, apply = function(o)
		lw:SetHeight(math.max(0.01, o.h))
		lw:SetShown(o.h > 0.3)
		local c = S.mode == "names" and C.line or C.line2
		lw.line:SetColorTexture(c[1], c[2], c[3], o.la)
		lw.bg:SetAlpha(o.bg)
		Resize()
	end }

	-- instances
	local calm = CreateFrame("Frame", nil, win)
	P.calm = calm
	calm:SetPoint("TOPLEFT", lw, "BOTTOMLEFT")
	calm:SetPoint("TOPRIGHT", lw, "BOTTOMRIGHT")
	calm:SetHeight(CALM_H)
	calm:EnableMouse(true)
	calm.line = Tex(calm, "BORDER", 0, C.line2) calm.line:SetPoint("TOPLEFT") calm.line:SetPoint("TOPRIGHT") calm.line:SetHeight(1)
	calm.label = Font(calm, 10, C.dim)
	calm.label:SetPoint("LEFT", 9, 0)
	calm.label:SetText("Instances")
	calm.marks = {}
	local mx = 9 + Measure(10, "Instances") + 8
	for k = 1, 5 do
		local m = CreateFrame("Frame", nil, calm)
		m:SetSize(15, 5)
		m:SetPoint("LEFT", mx + (k - 1) * 18, 0)
		m.bg = Tex(m, "BACKGROUND", 0, C.mark) m.bg:SetAllPoints()
		m.fill = Tex(m, "ARTWORK", 0, C.used)
		m.fill:SetPoint("TOPLEFT") m.fill:SetPoint("BOTTOMLEFT")
		m.o = { w = 0, a = 1, r = C.used[1], g = C.used[2], b = C.used[3], apply = function(o)
			m.fill:SetWidth(math.max(0.01, o.w))
			m.fill:SetShown(o.w > 0.2)
			m.fill:SetColorTexture(o.r, o.g, o.b, 1)
			m.fill:SetAlpha(o.a)
		end }
		calm.marks[k] = m
	end
	calm.em = Font(calm, 10, C.mute)
	calm.em:SetPoint("RIGHT", -9, 0)
	calm.em:SetJustifyH("RIGHT")
	P.emO = { a = 1, apply = function(o) calm.em:SetAlpha(o.a) end }
	calm:SetScript("OnEnter", Guard(function() ShowList() end))
	calm:SetScript("OnLeave", Guard(function() C_Timer.After(0, Guard(function() HideList(false) end)) end))

	-- the lockout list, unfolding under the marks
	local pw = CreateFrame("Frame", nil, win)
	P.pw = pw
	pw:SetPoint("TOPLEFT", calm, "BOTTOMLEFT")
	pw:SetPoint("TOPRIGHT", calm, "BOTTOMRIGHT")
	pw:SetHeight(0.01)
	pw:SetClipsChildren(true)
	pw:EnableMouse(true)
	pw:Hide()
	pw:SetScript("OnLeave", Guard(function() C_Timer.After(0, Guard(function() HideList(false) end)) end))
	pw.inner = CreateFrame("Frame", nil, pw)
	pw.inner:SetPoint("TOPLEFT") pw.inner:SetPoint("TOPRIGHT")
	pw.inner:SetHeight(100)
	pw.bg = Tex(pw.inner, "BACKGROUND", 0, C.pop) pw.bg:SetAllPoints()
	pw.top = Tex(pw.inner, "BORDER", 0, C.popEdge) pw.top:SetPoint("TOPLEFT") pw.top:SetPoint("TOPRIGHT") pw.top:SetHeight(1)
	pw.line = Font(pw.inner, 11, C.listText)
	pw.line:SetPoint("TOPLEFT", 9, -8)
	pw.line:SetJustifyH("LEFT")
	pw.head = {}
	pw.rows = {}
	P.pwO = { h = 0, a = 0, apply = function(o)
		pw:SetHeight(math.max(0.01, o.h))
		pw:SetShown(o.h > 0.3)
		pw.inner:SetAlpha(o.a)
		Resize()
	end }

	-- the cogwheel menu
	P.menu = CreateFrame("Frame", nil, win)
	P.menu:SetFrameLevel(win:GetFrameLevel() + 40)
	P.menu:SetWidth(172)
	P.menu:SetPoint("TOPRIGHT", -8, -28)
	P.menu:EnableMouse(true)
	P.menu:Hide()
	Plate(P.menu, C.menu, 0.99).o:Hide()
	P.menuShadow = Shadow(P.menu, 0.8)
	P.menuO = { a = 0, apply = function(o) P.menu:SetAlpha(o.a) end }

	-- clicks
	P.btn.menu:SetScript("OnClick", Guard(function() if P.menu:IsShown() and not S.menuClosing then HideMenu() else ShowMenu() end end))
	bar.cog:SetScript("OnClick", Guard(function() if P.menu:IsShown() and not S.menuClosing then HideMenu() else ShowMenu() end end))
	-- (2026-12-19: a friend closed the docked window in Zul'Farrak and could not get it back without leaving - the
	-- user: "...")
	P.btn.x:SetScript("OnClick", Guard(function() Wn.SetSmall(not S.small) end))
	P.btn.lock:SetScript("OnClick", Guard(function() Wn.SetLocked(not Wn.Locked()) end))
	P.btn.reset:SetScript("OnClick", Guard(function() Wn.ResetClick() end))
	P.btn.loot:SetScript("OnClick", Guard(function() Wn.ToggleLoot() end))
	win:SetScript("OnMouseDown", Guard(function(_, button)
		if P.menu:IsShown() and not P.menu:IsMouseOver() then HideMenu() end
		if button == "LeftButton" and not S.docked and not Wn.Locked() and not InCombatLockdown() and P.ban:IsMouseOver() then
			win.dragging = true
			for _, o in pairs(overlays) do o:Hide() end
			win:StartMoving()
		end
	end))
	win:SetScript("OnMouseUp", Guard(function()
		if not win.dragging then return end
		win:StopMovingOrSizing()
		win.dragging = false
		local left, top = Plain(win:GetLeft(), "number"), Plain(win:GetTop(), "number")
		if left and top then
			local sw, sh = UIParent:GetWidth() or 1024, UIParent:GetHeight() or 768
			left = math.max(0, math.min(left, sw - win:GetWidth()))
			top = math.max(win:GetHeight(), math.min(top, sh))
			Settings().dwPoint = { x = left, y = top }
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
		end
		PlaceOverlays()
	end))
	win:SetScript("OnHide", function()
		HideCard()
		-- the Farming block comes back once this window is gone (it hides while this shows, Farming/Tracker.lua)
		if ns.FarmTracker then ns.GuardCall("dungeon window", ns.FarmTracker.Refresh) end
	end)
	win:SetScript("OnShow", function()
		if ns.FarmTracker then ns.GuardCall("dungeon window", ns.FarmTracker.Refresh) end
	end)
end

--------------------------------------------------------------------------------
-- The menu
--------------------------------------------------------------------------------

local menuRows
local function MenuItem(y, label, kind, key)
	local b = CreateFrame("Button", nil, P.menu)
	b:SetPoint("TOPLEFT", 0, -y) b:SetPoint("TOPRIGHT", 0, -y)
	b:SetHeight(20)
	b.hl = Tex(b, "BACKGROUND", 0, Rgb("#be9c62"), 0.22) b.hl:SetAllPoints() b.hl:Hide()
	b.box = CreateFrame("Frame", nil, b)
	b.box:SetSize(11, 11)
	b.box:SetPoint("LEFT", 9, 0)
	if kind == "radio" then
		b.boxEdge = Disc(b.box, "BORDER", 0, 11, C.check)
		b.boxIn = Disc(b.box, "BORDER", 1, 9, C.menu)
		b.dot = Disc(b.box, "ARTWORK", 0, 5, C.checkOn)
	else
		b.boxEdge = Edge(b.box, "BORDER", 0, C.check, 0)
		b.dot = Tex(b.box, "ARTWORK", 0, C.checkOn) b.dot:SetSize(5, 5) b.dot:SetPoint("CENTER")
	end
	b.text = Font(b, 11, C.white)
	b.text:SetPoint("LEFT", b.box, "RIGHT", 7, 0)
	b.text:SetText(label)
	b.key = key
	b:SetScript("OnEnter", function(self) self.hl:Show() end)
	b:SetScript("OnLeave", function(self) self.hl:Hide() end)
	b:SetScript("OnClick", Guard(function(self) Wn.MenuPick(self.key) end))
	return b
end

local function BuildMenu()
	menuRows = {}
	local y = 5
	local function Rule()
		local t = Tex(P.menu, "ARTWORK", 0, C.line)
		t:SetPoint("TOPLEFT", 8, -(y + 4)) t:SetPoint("TOPRIGHT", -8, -(y + 4)) t:SetHeight(1)
		y = y + 9
	end
	menuRows.dock = MenuItem(y, "Dock to objectives", "check", "dock") y = y + 20
	menuRows.lock = MenuItem(y, "Lock position", "check", "lock") y = y + 20
	Rule()
	local label = Font(P.menu, 10, C.soft)
	label:SetPoint("TOPLEFT", 9, -(y + 2))
	label:SetText("Loot")
	y = y + 15
	menuRows.icons = MenuItem(y, "Icons", "radio", "icons") y = y + 20
	menuRows.names = MenuItem(y, "Icons, names and gold", "radio", "names") y = y + 20
	Rule()
	menuRows.open = MenuItem(y, "Open in every dungeon", "check", "open") y = y + 20
	menuRows.tell = MenuItem(y, "Tell the party on reset", "check", "tell") y = y + 20
	Rule()
	menuRows.bg = Wn.BgSlider(y) y = y + 38
	Rule()
	menuRows.stats = MenuItem(y, "Reset stats", "check", "stats") y = y + 20
	menuRows.stats.box:Hide()
	menuRows.close = MenuItem(y, "Close the window", "check", "close") y = y + 20
	menuRows.close.box:Hide()
	P.menu:SetHeight(y + 5)
end

-- The background's opacity now (0..1) on every piece that is the window's backdrop.
function Wn.ApplyBg(a)
	a = math.max(0, math.min(1, a or 1))
	for _, k in ipairs({ "o", "g", "i", "bg" }) do if P.plate[k] then P.plate[k]:SetAlpha(a) end end
	for i = 1, #P.shadow do P.shadow[i]:SetAlpha(0.9 * a) end
	P.bar.inner:SetAlpha(0.7 * a)
	if P.farm and P.farm.bg then P.farm.bg:SetAlpha(0.22 * a) end
end
local function BgSetting()
	local v = tonumber(Settings().bgAlpha)
	return v and math.max(0, math.min(100, v)) or 100
end
-- Fades to the setting (motion.md: 250 ms), or sets it at once.
function Wn.FadeBg(now)
	local to = BgSetting() / 100
	if now then P.bgO.a = to P.bgO.apply(P.bgO) return end
	Go(P.bgO, { a = to }, 250, 0, OUT)
end

-- The cog's Background row: a label with its value and a thin slider (5 a step), live while dragged.
function Wn.BgSlider(y)
	local row = CreateFrame("Frame", nil, P.menu)
	row:SetPoint("TOPLEFT", 0, -y) row:SetPoint("TOPRIGHT", 0, -y)
	row:SetHeight(36)
	row.label = Font(row, 11, C.white)
	row.label:SetPoint("TOPLEFT", 9, -4)
	row.label:SetText("Background")
	row.value = Font(row, 11, C.soft)
	row.value:SetPoint("TOPRIGHT", -9, -4)
	local sl = CreateFrame("Slider", nil, row)
	row.slider = sl
	sl:SetOrientation("HORIZONTAL")
	sl:SetPoint("TOPLEFT", 9, -21) sl:SetPoint("TOPRIGHT", -9, -21)
	sl:SetHeight(10)
	sl:SetMinMaxValues(0, 100)
	sl:SetValueStep(5)
	if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
	sl.track = Tex(sl, "BACKGROUND", 0, C.line) sl.track:SetPoint("LEFT") sl.track:SetPoint("RIGHT") sl.track:SetHeight(3)
	sl.fill = Tex(sl, "BORDER", 0, C.gold, 0.8) sl.fill:SetPoint("LEFT") sl.fill:SetHeight(3)
	local thumb = sl:CreateTexture(nil, "ARTWORK")
	thumb:SetSize(8, 12)
	thumb:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], 1)
	sl:SetThumbTexture(thumb)
	function row:Show_(v)
		row.value:SetText(("%d%%"):format(v))
		local w = Plain(sl:GetWidth(), "number") or 150
		sl.fill:SetWidth(math.max(0.01, w * v / 100))
	end
	sl:SetScript("OnValueChanged", Guard(function(self, value, user)
		value = math.floor((Plain(value, "number") or 100) / 5 + 0.5) * 5
		row:Show_(value)
		if not user or R.preview then return end -- (the preview never changes a setting)
		Settings().bgAlpha = value
		if ns.SetOption then pcall(ns.SetOption, "dungeonWindow", "bgAlpha", value) end
		Wn.FadeBg(true)
	end))
	return row
end

local function MenuMarks(names)
	local db_ = Settings()
	if names == nil then names = S.mode == "names" end
	menuRows.dock.dot:SetShown(S.docked == true)
	menuRows.lock.dot:SetShown(Wn.Locked())
	menuRows.icons.dot:SetShown(not names)
	menuRows.names.dot:SetShown(names)
	menuRows.open.dot:SetShown(db_.openAuto ~= false)
	menuRows.tell.dot:SetShown(db_.tellParty ~= false)
	menuRows.bg.slider:SetValue(BgSetting())
	menuRows.bg:Show_(BgSetting())
end

function ShowMenu()
	if not menuRows then BuildMenu() end
	S.menuClosing = false
	MenuMarks()
	P.menu:ClearAllPoints()
	if S.docked then P.menu:SetPoint("TOPRIGHT", P.bar, "BOTTOMRIGHT", 0, -2) else P.menu:SetPoint("TOPRIGHT", -8, -28) end
	P.menu:Show()
	P.btn.menu:Look("on")
	P.menuO.a = P.menu:IsShown() and P.menuO.a or 0
	Go(P.menuO, { a = 1 }, 120, 0, OUT)
end

function HideMenu(done)
	if not (P.menu and P.menu:IsShown()) then if done then done() end return end
	S.menuClosing = true
	P.btn.menu:Look("normal")
	Go(P.menuO, { a = 0 }, 90, 0, IN, function()
		S.menuClosing = false
		P.menu:Hide()
		if done then done() end
	end)
end

--------------------------------------------------------------------------------
-- Layout
--------------------------------------------------------------------------------

local function HeaderH() return S.docked and BAR or (BANNER + 2) end

function Resize()
	if not win then return end
	local h = S.small and HeaderH() or (HeaderH() + FARM_H + (P.tiles:GetHeight() or 0) + NUMS_H + P.lwO.h + CALM_H + P.pwO.h)
	win:SetHeight(math.max(1, h))
	if not S.docked and not win.dragging then
		-- anchored at its top: it grows downward, the portraits never move
		local pt = Settings().dwPoint
		if pt and not S.rising then
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y)
		end
	end
end

local function LootH()
	local n = #(S.order or {})
	if n == 0 or S.shut then return 0 end
	local M = Mo.MODE[S.mode]
	return M.pad + M.h(n)
end
Wn.LootH = LootH

-- The portraits, in rows (Model.TilePlaces), and every portrait's rest look.
local function LayoutTiles()
	local list = R.Bosses()
	local size = S.docked and 28 or 32
	-- (report 20261217-204050: "..." - each ring is 6 wider than its portrait)
	local gap, rowGap = S.docked and 10 or 11, S.docked and 8 or 9
	local padX = S.docked and 11 or 13
	local width = win:GetWidth()
	local places, h = Mo.TilePlaces(#list, size, gap, rowGap, width - 2 * padX, S.docked and 9 or 10, S.docked and 10 or 11)
	P.farm:ClearAllPoints()
	if S.docked then
		P.farm:SetPoint("TOPLEFT", P.bar, "BOTTOMLEFT") P.farm:SetPoint("TOPRIGHT", P.bar, "BOTTOMRIGHT")
	else
		P.farm:SetPoint("TOPLEFT", P.pr, "BOTTOMLEFT") P.farm:SetPoint("TOPRIGHT", P.pr, "BOTTOMRIGHT")
	end
	P.tiles:SetHeight(h)
	for i, e in ipairs(list) do
		local t = P.portraits[i]
		if not t then
			t = Portrait(P.tiles, size)
			P.portraits[i] = t
		end
		t:Size(size)
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", P.tiles, "TOPLEFT", padX + places[i].x, -places[i].y)
		t:SetFrameLevel(P.tiles:GetFrameLevel() + 1)
		t.top:SetFrameLevel(t:GetFrameLevel() + 4)
		t.index = i
		Picture(t, e)
		local dead = S.run and S.run.killed[i]
		t.star:SetShown(e.rare == true)
		t.cO.a = dead and 0 or 1
		t.cO.apply(t.cO)
		t.ckO.a, t.ckO.s = dead and 1 or 0, 1
		t.ckO.apply(t.ckO)
		local c = RingColor(i)
		t.ringC.r, t.ringC.g, t.ringC.b = c[1], c[2], c[3]
		t.ringC.apply(t.ringC)
		t.gO.a = (S.target == i) and 1 or 0
		t.gO.apply(t.gO)
		if S.target == i then t:SetFrameLevel(P.tiles:GetFrameLevel() + 3) t.top:SetFrameLevel(t:GetFrameLevel() + 4) end
		t:Show()
	end
	for i = #list + 1, #P.portraits do P.portraits[i]:Hide() end
end

--------------------------------------------------------------------------------
-- Numbers
--------------------------------------------------------------------------------

function DrawNums()
	local o = P.numO
	local cells = P.nums.cells
	if S.atTop then
		cells[1].label:SetText("Loot")
		cells[1].value:Set(Mo.CoinParts(o.xp))
	else
		cells[1].label:SetText("XP/hr")
		cells[1].value:Set({ { Mo.ShortXP(o.xp) } })
	end
	cells[2].value:Set(Mo.CoinParts(o.gold))
	local run = S.run
	local farm = P.nums.farm
	farm[1].text:SetText(Mo.Clock(R.FarmSeconds(run)))
	farm[2].text:SetText(tostring(run and run.kills or 0))
	farm[3].text:SetText(tostring(run and run.opened or 0))
	if o.rate < 0 then cells[3].value:Set({ { "-" } }) else cells[3].value:Set(Mo.CoinParts(o.rate, true)) end
end

-- The numbers the run has now: XP an hour (or the loot's worth at the top level), gold, gold an hour.
local function Numbers()
	local run = S.run
	local sums = R.Sums(run)
	local secs = R.FarmSeconds(run)
	local hours = secs >= 60 and secs / 3600 or nil
	local first
	S.atTop = R.MaxLevel()
	if S.atTop then first = sums.items else first = hours and (run and run.xp or 0) / hours or 0 end
	return first, sums.total, hours and sums.total / hours or -1
end

-- Counting up to the new values (motion.md: 280 / 350 / 280); now = at once.
local function Nums(now)
	local xp, gold, rate = Numbers()
	local o = P.numO
	if now or Reduced() then
		o.xp, o.gold, o.rate = xp, gold, rate
		DrawNums()
		return
	end
	if o.xp ~= xp then Go(o, { xp = xp }, 280, 0, OUT) end
	if o.gold ~= gold then Go(o, { gold = gold }, 350, 0, OUT) end
	if rate >= 0 and o.rate ~= rate then
		if o.rate < 0 then o.rate = rate * 0.6 end
		Go(o, { rate = rate }, 280, 0, OUT)
	end
end

--------------------------------------------------------------------------------
-- Loot slots
--------------------------------------------------------------------------------

local function SlotEdge(f, inset, color, a)
	local e = Edge(f, "OVERLAY", inset == 0 and 0 or 1, color, inset, a)
	return e
end

local function NewSlot(V, id)
	local mode = V.mode
	local f = CreateFrame("Button", nil, V.cn)
	f.id = id
	f:EnableMouse(true)
	if mode == "icons" then
		f:SetSize(24, 24)
		f.icon = f:CreateTexture(nil, "ARTWORK")
		f.icon:SetAllPoints()
		f.icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
		f.edge = SlotEdge(f, 0, { 0, 0, 0 })
		f.hot = SlotEdge(f, 1, C.soft)
		f.hot:SetShown(false)
		f.cH = CreateFrame("Frame", nil, f)
		f.cH:SetSize(20, 12)
		f.cH:SetFrameLevel(f:GetFrameLevel() + 2)
		f.count = Font(f.cH, 12, C.white, "OVERLAY", "OUTLINE")
		f.count:SetPoint("BOTTOMRIGHT")
		f.count:SetJustifyH("RIGHT")
		f.w, f.h = 24, 24
	else
		f:SetSize(226, 21)
		f.icon = f:CreateTexture(nil, "ARTWORK")
		f.icon:SetSize(17, 17)
		f.icon:SetPoint("LEFT", 0, 0)
		f.icon:SetTexCoord(ROW_CROP, 1 - ROW_CROP, ROW_CROP, 1 - ROW_CROP)
		f.line = Tex(f, "BORDER", 0, C.soft, 0.09)
		f.line:SetPoint("TOPLEFT", 24, 0) f.line:SetPoint("TOPRIGHT") f.line:SetHeight(1)
		f.name = Font(f, 11, C.white)
		f.name:SetPoint("LEFT", 24, 0)
		f.name:SetJustifyH("LEFT")
		f.cH = CreateFrame("Frame", nil, f)
		f.cH:SetSize(30, 14)
		f.count = Font(f.cH, 11, C.mute)
		f.count:SetPoint("LEFT")
		f.value = Font(f, 11, C.white)
		f.value:SetPoint("RIGHT")
		f.value:SetJustifyH("RIGHT")
		f.hot = { SetShown = function() end }
		f.w, f.h = 226, 21
	end
	f:SetScript("OnEnter", Guard(function(self)
		if S.hot and S.hot ~= self then S.hot.hot:SetShown(false) end
		S.hot = self
		self.hot:SetShown(true)
		ItemCard(self, self.id)
	end))
	f:SetScript("OnLeave", function() HideCard() end)
	-- o: place (x, y of its top left in the list), alpha, scale; p: the count's pulse
	f.o = { x = 0, y = 0, a = 1, s = 1, apply = function(o)
		local s = math.max(0.01, o.s)
		f:SetScale(s)
		f:ClearAllPoints()
		f:SetPoint("CENTER", V.cn, "TOPLEFT", (o.x + f.w / 2) / s, -(o.y + f.h / 2) / s)
		f:SetAlpha(o.a)
	end }
	f.p = { s = 1, apply = function(o)
		local s = math.max(0.01, o.s)
		f.cH:SetScale(s)
		f.cH:ClearAllPoints()
		if mode == "icons" then f.cH:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1 / s, 0) else f.cH:SetPoint("LEFT", f.name, "RIGHT", 5 / s, 0) end
	end }
	f.p.apply(f.p)
	return f
end

-- The slot's look from the run: icon, count, (names) name, value, the line above all but the first.
local function FillSlot(f, k)
	local run = S.run
	local id = f.id
	local n = run and run.items[id] or 0
	local name, quality, icon = R.ItemInfo(id)
	if not icon and C_Item and C_Item.GetItemIconByID then icon = Plain(ns.Call(C_Item.GetItemIconByID, id), "number") end
	f.icon:SetTexture(icon or 134400)
	if f.value then
		local c = C.quality[quality or 1] or C.white
		f.name:SetText(name or ("Item " .. id))
		f.name:SetTextColor(c[1], c[2], c[3])
		f.count:SetText(n > 1 and ("\195\151" .. n) or "")
		local each = R.Each(id)
		if R.IsQuest(id) then
			f.value:SetText("quest") f.value:SetTextColor(C.mute[1], C.mute[2], C.mute[3])
		else
			f.value:SetText(each and CoinText(each * n) or "-") f.value:SetTextColor(1, 1, 1)
		end
		local room = 226 - 24 - (Plain(f.value:GetStringWidth(), "number") or 50) - (n > 1 and 30 or 0) - 8
		-- (a name too long for its room at 11 takes 10, so it stays whole: Superior Mana Potion beside its count)
		local text = f.name:GetText() or ""
		local need = Measure(11, text) + 2
		f.name:SetFont(FONT, need > room and 10 or 11, "")
		if need > room then need = Measure(10, text) + 2 end
		f.name:SetWidth(math.max(40, math.min(room, need)))
		f.line:SetShown((k or 1) > 1)
	else
		f.count:SetText(n > 1 and tostring(n) or "")
	end
end

local function NewView(mode, hidden)
	local M = Mo.MODE[mode]
	local V = { mode = mode, S = {} }
	V.vp = CreateFrame("Frame", nil, P.lw)
	V.vp:SetPoint("TOPLEFT", M.vp[1], -M.vp[2])
	V.vp:SetWidth(M.vp[3])
	V.vp:SetHeight(1)
	V.vp:SetClipsChildren(true)
	V.cn = CreateFrame("Frame", nil, V.vp)
	V.cn:SetPoint("TOPLEFT") V.cn:SetWidth(M.vp[3]) V.cn:SetHeight(1)
	V.sb = CreateFrame("Frame", nil, P.lw)
	V.sb:SetPoint("TOPRIGHT", -2, -7) V.sb:SetPoint("BOTTOMRIGHT", -2, 7) V.sb:SetWidth(3)
	V.sb.bg = Tex(V.sb, "BACKGROUND", 0, C.track) V.sb.bg:SetAllPoints()
	V.th = Tex(V.sb, "ARTWORK", 0, C.thumb)
	V.th:SetPoint("TOPLEFT") V.th:SetPoint("TOPRIGHT")
	V.o = { a = hidden and 0 or 1, apply = function(o) V.vp:SetAlpha(o.a) V.sb:SetAlpha(o.a * V.sbo.a) end }
	V.sc = { y = 0, apply = function(o)
		V.cn:ClearAllPoints()
		V.cn:SetPoint("TOPLEFT", V.vp, "TOPLEFT", 0, o.y)
	end }
	V.sbo = { a = 0, h = 0, y = 0, apply = function(o)
		V.sb:SetAlpha(o.a * V.o.a)
		V.sb:SetShown(o.a > 0.01)
		V.th:SetHeight(math.max(0.01, o.h))
		V.th:ClearAllPoints()
		V.th:SetPoint("TOPLEFT", 0, -o.y) V.th:SetPoint("TOPRIGHT", 0, -o.y)
	end }
	V.o.apply(V.o)
	for k, id in ipairs(S.order) do
		local f = NewSlot(V, id)
		V.S[id] = f
		local x, y = M.pos(k)
		f.o.x, f.o.y, f.o.a, f.o.s = x, y, 1, 1
		f.o.apply(f.o)
		FillSlot(f, k)
		f.shown = S.run and S.run.items[id]
		f:Show()
	end
	return V
end

local function VpSize(now)
	local V = S.view
	if not V then return end
	local M = Mo.MODE[V.mode]
	local n = #S.order
	local h, full = M.h(n), M.full(n)
	V.vp:SetHeight(math.max(1, h))
	V.cn:SetHeight(math.max(1, full))
	local track = LootH() - 14
	local need = full > h + 1
	local to = { a = need and 1 or 0, h = need and math.max(8, track * h / full) or 0, y = need and track * V.sc.y / full or 0 }
	if now then
		V.sbo.a, V.sbo.h, V.sbo.y = to.a, to.h, to.y
		V.sbo.apply(V.sbo)
	else
		Go(V.sbo, { a = to.a }, 160, 0, OUT)
		Go(V.sbo, { h = to.h, y = to.y }, 180, 0, OUT)
	end
end

local function DropView(V)
	if not V then return end
	for _, f in pairs(V.S) do f:Hide() f:SetParent(nil) end
	V.vp:Hide() V.sb:Hide()
end

local function BuildLoot()
	DropView(S.view)
	S.order = R.Order(S.run)
	S.view = NewView(S.mode, false)
	VpSize(true)
	local H = LootH()
	P.lwO.h, P.lwO.la, P.lwO.bg = H, H > 0 and 1 or 0, H > 0 and (S.mode == "names" and 1 or 0) or 0
	P.lwO.apply(P.lwO)
	P.btn.loot:Look(#S.order > 0 and not S.shut and "on" or "normal")
end

-- A loot batch (live.js loot(), motion.md "New loot"): A a slot that changes row or would pass a neighbour fades out
-- where it is (80); B the rest slide to their new place (160); the box grows a row meanwhile (200); C new slots and the
-- ones from A fade and grow in at their place (160, 40 apart, at most 8). A later batch waits for this one.
function Wn.Loot()
	if not (win and win:IsShown() and S.view) then return end
	local now = GetTime()
	if now < busyUntil then
		local g = gen
		C_Timer.After(busyUntil - now + 0.01, Guard(function() if g == gen then Wn.Loot() end end))
		return
	end
	local V, mode = S.view, S.mode
	local M = Mo.MODE[mode]
	local old = S.order
	local new = R.Order(S.run)
	S.order = new
	local H0, first = P.lwO.h, #old == 0
	local H = LootH()
	local grow = H > H0 + 0.5
	local plan = Mo.PlanBatch(old, new, mode, grow)
	if first then P.btn.loot:Look(S.shut and "normal" or "on") end
	for id in pairs(plan.hop) do
		local f = V.S[id]
		if f then Go(f.o, { a = 0, s = 0.85 }, 80, 0, IN) end
	end
	for _, id in ipairs(plan.slides) do
		local f = V.S[id]
		local x, y = M.pos(plan.newIdx[id])
		Go(f.o, { x = x, y = y }, 160, plan.tA, OUT)
	end
	if grow then
		Go(P.lwO, { h = H }, 200, 0, OUT)
		if first then Go(P.lwO, { la = 1, bg = mode == "names" and 1 or 0 }, 160, 0, OUT) end
	end
	V.vp:SetHeight(math.max(V.vp:GetHeight() or 1, M.h(#new)))
	V.cn:SetHeight(math.max(1, M.full(#new)))
	-- counts: a slot that stays shows its new count at once and pulses (1.3 -> 1 from its corner)
	local run = S.run
	for _, id in ipairs(old) do
		local f = V.S[id]
		if f and run.items[id] and f.shown ~= run.items[id] then
			f.shown = run.items[id]
			if plan.hop[id] then
				Later(plan.tC, function() FillSlot(f, plan.newIdx[id]) end)
			else
				FillSlot(f, plan.newIdx[id])
				f.p.s = 1.3
				f.p.apply(f.p)
				Go(f.p, { s = 1 }, 200, 0, OUT)
			end
		end
	end
	Later(plan.tC, function() VpSize(false) end)
	local come = {}
	for _, id in ipairs(new) do if plan.hop[id] or not plan.oldIdx[id] then come[#come + 1] = id end end
	for i, id in ipairs(come) do
		local d = plan.tC + math.min(i - 1, 7) * 40
		local k = plan.newIdx[id]
		if not plan.oldIdx[id] then
			local f = NewSlot(V, id)
			V.S[id] = f
			f.shown = run.items[id]
			local x, y = M.pos(k)
			f.o.x, f.o.y, f.o.a, f.o.s = x, y, 0, 0.7
			f.o.apply(f.o)
			FillSlot(f, k)
			f:Show()
			Go(f.o, { a = 1 }, 160, d, OUT)
			Go(f.o, { s = 1 }, 160, d, OUT)
		else
			local f = V.S[id]
			Later(d, function()
				local x, y = M.pos(k)
				f.o.x, f.o.y, f.o.s = x, y, 0.7
				f.o.apply(f.o)
				FillSlot(f, k)
				Go(f.o, { a = 1 }, 160, 0, OUT)
				Go(f.o, { s = 1 }, 160, 0, OUT)
			end)
		end
	end
	-- the names look draws a line above every row but the first: a row that slid keeps its look until its place says
	if mode == "names" then for _, id in ipairs(plan.slides) do local f = V.S[id] f.line:SetShown(plan.newIdx[id] > 1) end end
	if Reduced() then busyUntil = 0 return end
	busyUntil = GetTime() + (plan.tC + 160 + math.max(0, math.min(#come - 1, 7)) * 40 + 10) / 1000 * SLOW
end

-- Reset stats: the old list fades out (100) while the box folds away (200); a batch still moving finishes first.
function Wn.ClearLoot()
	if not (win and win:IsShown() and S.view) then return end
	local now = GetTime()
	if now < busyUntil then
		local g = gen
		C_Timer.After(busyUntil - now + 0.01, Guard(function() if g == gen then Wn.ClearLoot() end end))
		return
	end
	HideCard()
	local oldV = S.view
	S.order, S.shut = R.Order(S.run), false
	S.view = NewView(S.mode, false)
	VpSize(true)
	Go(oldV.o, { a = 0 }, 100, 0, IN, function() DropView(oldV) end)
	local H = LootH()
	Go(P.lwO, { h = H, la = H > 0 and 1 or 0, bg = H > 0 and S.mode == "names" and 1 or 0 }, 200, 0, OUT)
	P.btn.loot:Look(#S.order > 0 and "on" or "normal")
	if not Reduced() then busyUntil = GetTime() + 0.21 * SLOW end
end

-- Icons <-> Icons, names and gold: the menu closes first; the old list fades out (100), the box resizes (240), the
-- new one fades in from 100 (160): a fade-through, never both on top of each other.
function SetMode(names)
	local mode = names and "names" or "icons"
	if S.mode == mode then return end
	Settings().lootView = mode
	S.mode = mode
	if not (win and win:IsShown() and S.view) then return end
	local oldV = S.view
	Go(oldV.o, { a = 0 }, 100, 0, IN, function() DropView(oldV) end)
	S.view = NewView(mode, true)
	VpSize(true)
	if #S.order > 0 and not S.shut then
		Go(P.lwO, { h = LootH() }, 240, 0, OUT)
		Go(P.lwO, { bg = mode == "names" and 1 or 0 }, 240, 0, OUT)
	end
	local V = S.view
	Go(V.o, { a = 1 }, 160, 100, OUT)
	if not Reduced() then busyUntil = math.max(busyUntil, GetTime() + 0.31 * SLOW) end
end
Wn.SetMode = function(names) SetMode(names) end

function ScrollTo(row)
	local V = S.view
	if not V then return end
	local M = Mo.MODE[V.mode]
	local n = #S.order
	local max = M.full(n) - M.h(n)
	local y = math.max(0, math.min(max, row * M.row))
	Go(V.sc, { y = y }, 160, 0, OUT)
	local full = M.full(n)
	if full > 0 then Go(V.sbo, { y = (LootH() - 14) * y / full }, 160, 0, OUT) end
end
Wn.ScrollTo = function(row) ScrollTo(row) end

function Wn.ToggleLoot()
	if S.small then Wn.SetSmall(false) return end -- folded: Loot unfolds it first
	if not S.view or #S.order == 0 then return end
	S.shut = not S.shut
	P.btn.loot:Look(S.shut and "normal" or "on")
	Go(P.lwO, { h = LootH() }, 200, 0, S.shut and IN or OUT)
	Go(S.view.o, { a = S.shut and 0 or 1 }, S.shut and 90 or 160, S.shut and 0 or 60, OUT)
end

--------------------------------------------------------------------------------
-- Instances
--------------------------------------------------------------------------------

-- Changes that time makes wait until the fight is over (nothing moves by itself in combat).
-- One run after the fight, without the run's own events (module off, the dock's tracker collapsed in combat).
local regenWait, regenList
local function AfterCombat(fn)
	if not InCombatLockdown() then fn() return end
	regenList = regenList or {}
	regenList[#regenList + 1] = fn
	if not regenWait then
		regenWait = CreateFrame("Frame")
		regenWait:SetScript("OnEvent", Guard(function(self)
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			local list = regenList
			regenList = nil
			for _, f in ipairs(list or {}) do f() end
		end))
	end
	regenWait:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local function Calm(fn)
	if S.combat then S.defer[#S.defer + 1] = fn else fn() end
end

local function MarkColor(full) return full and C.full or C.used end

local function DrawMarks(now)
	local entries = R.Locks()
	local used = math.min(#entries, 5)
	local full = #entries >= 5
	for k, m in ipairs(P.calm.marks) do
		local c = MarkColor(full)
		if now then
			m.o.w = k <= used and 15 or 0
			m.o.a = 1
			m.o.r, m.o.g, m.o.b = c[1], c[2], c[3]
			m.o.apply(m.o)
		else
			Go(m.o, { r = c[1], g = c[2], b = c[3] }, 240, 0, OUT)
		end
	end
	S.used = used
	local word, kind = Mo.MarkWord(entries, R.clock())
	local col = kind == "full" and C.fullText or C.mute
	P.calm.em:SetTextColor(col[1], col[2], col[3])
	if now then P.calm.em:SetText(word) S.word = word end
end

-- Every second: an instance spent (the fill grows from the left), one freed (it fades), the word swapped (out 100, in 160).
local function TickMarks()
	local entries = R.Locks()
	local used = math.min(#entries, 5)
	if S.marksPending then
		-- (one change waits for the fight's end already; it reads the count when it runs)
	elseif used > (S.used or 0) then
		S.marksPending = true
		Calm(function()
			S.marksPending = false
			used = math.min(#R.Locks(), 5)
			for k = (S.used or 0) + 1, used do
				local m = P.calm.marks[k]
				m.o.w, m.o.a = 0, 1
				m.o.apply(m.o)
				Go(m.o, { w = 15 }, 240, 0, OUT)
			end
			S.used = used
			DrawMarks(false)
		end)
	elseif used < (S.used or 0) then
		S.marksPending = true
		Calm(function()
			S.marksPending = false
			used = math.min(#R.Locks(), 5)
			for k = used + 1, S.used or 0 do
				local m = P.calm.marks[k]
				Go(m.o, { a = 0 }, 240, 0, OUT, function() m.o.w, m.o.a = 0, 1 m.o.apply(m.o) end)
			end
			S.used = used
			DrawMarks(false)
		end)
	end
	local word, kind = Mo.MarkWord(entries, R.clock())
	if word ~= S.word and not S.wordPending then
		-- (a clock that runs - "Next in 2:14" - changes in place; a new word fades)
		if kind == "full" and (S.word or ""):find("^Next in") then
			P.calm.em:SetText(word)
			S.word = word
		else
			S.wordPending = true
			Calm(function()
				Go(P.emO, { a = 0 }, 100, 0, IN)
				Later(100, function()
					P.calm.em:SetText(word)
					local col = kind == "full" and C.fullText or C.mute
					P.calm.em:SetTextColor(col[1], col[2], col[3])
					S.word, S.wordPending = word, false
					Go(P.emO, { a = 1 }, 160, 0, OUT)
				end)
			end)
		end
	end
end

local function Clock(t) return date("%H:%M", t) end

local function ListRow(i)
	local pw = P.pw
	local r = pw.rows[i]
	if r then return r end
	r = CreateFrame("Frame", nil, pw.inner)
	r:SetHeight(18)
	r.line = Tex(r, "BORDER", 0, C.rowLine) r.line:SetPoint("TOPLEFT") r.line:SetPoint("TOPRIGHT") r.line:SetHeight(1)
	r.cols = {}
	for k = 1, 4 do
		local f = Font(r, 11, C.white)
		f:SetJustifyH(k == 1 and "LEFT" or "RIGHT")
		r.cols[k] = f
	end
	r.x = CreateFrame("Button", nil, r)
	r.x:SetSize(12, 12)
	r.x.icon = r.x:CreateTexture(nil, "ARTWORK")
	r.x.icon:SetSize(7, 7)
	r.x.icon:SetPoint("CENTER")
	r.x.icon:SetTexture(MEDIA .. "Close.png")
	r.x.icon:SetVertexColor(C.xRow[1], C.xRow[2], C.xRow[3])
	r.x:SetScript("OnEnter", function(self) self.icon:SetVertexColor(1, 1, 1) end)
	r.x:SetScript("OnLeave", function(self) self.icon:SetVertexColor(C.xRow[1], C.xRow[2], C.xRow[3]) end)
	r.x:SetScript("OnClick", Guard(function(self) R.RemoveEntry(self.entry) end))
	pw.rows[i] = r
	return r
end

-- Columns: 1fr 38 38 46 12 inside 9 .. width-9.
local function PlaceCols(r, width, y)
	local inner = width - 18
	local xs = { 0, inner - 12 - 46 - 38 - 38, inner - 12 - 46 - 38, inner - 12 - 46 }
	local ws = { inner - 12 - 46 - 38 - 38, 38, 38, 46 }
	r:ClearAllPoints()
	r:SetPoint("TOPLEFT", 9, -y)
	r:SetWidth(inner)
	for k = 1, 4 do
		r.cols[k]:ClearAllPoints()
		r.cols[k]:SetPoint("LEFT", r, "LEFT", xs[k], 0)
		r.cols[k]:SetWidth(ws[k])
	end
	if r.x then r.x:ClearAllPoints() r.x:SetPoint("RIGHT", r, "RIGHT", 0, 0) end
end

local function FillList()
	local pw = P.pw
	local entries, lockedAt = R.Locks()
	local now = R.clock()
	local width = win:GetWidth()
	local bold, rest, no = Mo.ListLine(entries, now, lockedAt, Clock)
	if no then
		pw.line:SetText(bold .. rest)
		pw.line:SetTextColor(C.bad[1], C.bad[2], C.bad[3])
	else
		pw.line:SetText(("|cff4fd35a%s|r%s"):format(bold, rest))
		pw.line:SetTextColor(C.listText[1], C.listText[2], C.listText[3])
	end
	local y = 8 + 15 + 6
	if not pw.head.cols then
		pw.head = CreateFrame("Frame", nil, pw.inner)
		pw.head:SetHeight(15)
		pw.head.cols = {}
		for k = 1, 4 do
			local f = Font(pw.head, 10, C.soft)
			f:SetJustifyH(k == 1 and "LEFT" or "RIGHT")
			pw.head.cols[k] = f
		end
		pw.head.cols[2]:SetText("In") pw.head.cols[3]:SetText("Free") pw.head.cols[4]:SetText("Left")
	end
	PlaceCols(pw.head, width, y)
	y = y + 15
	for i, e in ipairs(entries) do
		local r = ListRow(i)
		PlaceCols(r, width, y)
		local seen = e.name ~= nil
		r.cols[1]:SetText(seen and e.name or "Not seen")
		r.cols[2]:SetText(seen and Clock(e.t) or "?")
		r.cols[3]:SetText(Clock(e.t + Mo.HOUR))
		r.cols[4]:SetText(Mo.Clock(e.t + Mo.HOUR - now))
		local c = seen and C.white or C.bad
		for k = 1, 3 do r.cols[k]:SetTextColor(c[1], c[2], c[3]) end
		local lc = seen and C.left or C.bad
		r.cols[4]:SetTextColor(lc[1], lc[2], lc[3])
		r.x.entry = i
		r:Show()
		y = y + 18
	end
	for i = #entries + 1, #pw.rows do pw.rows[i]:Hide() end
	y = y + 9
	pw.inner:SetHeight(y)
	return y
end

function ShowList()
	if not win or S.listOn then return end
	if S.small then Wn.SetSmall(false) end -- (the list opens on the window unfolded)
	local entries = R.Locks()
	if #entries == 0 then return end
	S.listOn = true
	local h = FillList()
	P.pw:Show()
	Go(P.pwO, { h = h }, 200, 0, OUT)
	Go(P.pwO, { a = 1 }, 140, 60, OUT)
end
Wn.ShowList = function() ShowList() end

-- force: fold even with the mouse on it
function HideList(force)
	if not (win and S.listOn) then return end
	if not force and (P.calm:IsMouseOver() or P.pw:IsMouseOver()) then return end
	S.listOn = false
	Go(P.pwO, { a = 0 }, 80, 0, IN)
	Go(P.pwO, { h = 0 }, 140, 0, OUT)
end
Wn.HideList = function(force) HideList(force) end

--------------------------------------------------------------------------------
-- The reset button: grey inside, gold with a slow breathing glow outside, a check after the click
--------------------------------------------------------------------------------

local function ApplyReset(o)
	local b = P.btn.reset
	local c0, c1 = C.btnOff, C.gold
	b.icon:SetVertexColor(c0[1] + (c1[1] - c0[1]) * o.c, c0[2] + (c1[2] - c0[2]) * o.c, c0[3] + (c1[3] - c0[3]) * o.c)
	b.bg:Show() b.bg:SetAlpha(o.b)
	b.edge:SetShown(o.b > 0.01)
	b.edge:SetColor(C.ready, o.b)
	b.glow:SetAlpha(0.55 * o.g)
end

Wn.ApplyReset = ApplyReset

local function Pulse()
	if Reduced() or S.out ~= "left" or S.combat or not (win and win:IsShown()) then return end
	Run(P.resetO, "pulse", 1600, 0, function(p)
		P.resetO.g = 1 - 0.55 * math.sin(math.pi * p)
		ApplyReset(P.resetO)
	end, LIN, function() Pulse() end)
end

local function StopPulse()
	if ns.Motion then ns.Motion.Stop(P.resetO, "pulse") end
	if S.out == "left" then Go(P.resetO, { g = 1 }, 160, 0, OUT) end
end

local function ResetLook(state, animate)
	local b = P.btn.reset
	b.look = "custom"
	S.out = state
	if state == "left" then
		b:Enable()
		b:SetIcon("Reset")
		b.icon:SetAlpha(1)
		P.btn.reset.checkO.a = 0 P.btn.reset.checkO.apply(P.btn.reset.checkO)
		if animate then
			Go(P.resetO, { c = 1, b = 1, g = 1 }, 200, 0, OUT)
			Later(200, Pulse)
		else
			P.resetO.c, P.resetO.b, P.resetO.g = 1, 1, 1
			ApplyReset(P.resetO)
			Pulse()
		end
	elseif state == "done" and not animate then
		b:Disable()
		if ns.Motion then ns.Motion.Stop(P.resetO, "pulse") end
		P.resetO.c, P.resetO.b, P.resetO.g = 0, 0, 0
		ApplyReset(P.resetO)
		b.icon:SetAlpha(0) b.shade:SetAlpha(0)
		local ck = P.btn.reset.checkO
		ck.a, ck.s = 1, 1
		ck.apply(ck)
	elseif state == "done" then
		b:Disable()
		if ns.Motion then ns.Motion.Stop(P.resetO, "pulse") end
		Go(P.resetO, { c = 0 }, 160, 0, OUT)
		Go(P.resetO, { b = 0, g = 0 }, 160, 0, IN)
		local io = { a = 1, apply = function(o) b.icon:SetAlpha(o.a) b.shade:SetAlpha(o.a) end }
		Go(io, { a = 0 }, 100, 0, IN)
		Later(100, function()
			local ck = P.btn.reset.checkO
			ck.a, ck.s = 0, 1.4
			ck.apply(ck)
			Go(ck, { a = 1, s = 1 }, 180, 0, OUT)
		end)
	else
		b:Disable()
		if ns.Motion then ns.Motion.Stop(P.resetO, "pulse") end
		b:SetIcon("Reset")
		b.icon:SetAlpha(1) b.shade:SetAlpha(1)
		P.btn.reset.checkO.a = 0 P.btn.reset.checkO.apply(P.btn.reset.checkO)
		if animate then
			Go(P.resetO, { c = 0, b = 0, g = 0 }, 160, 0, OUT)
		else
			P.resetO.c, P.resetO.b, P.resetO.g = 0, 0, 0
			ApplyReset(P.resetO)
		end
	end
end

--------------------------------------------------------------------------------
-- Bosses: target, kill, revive
--------------------------------------------------------------------------------

local function Target(i)
	local list = R.Bosses()
	local was = S.target
	if was == i then return end
	local old = was and P.portraits[was]
	local new = i and P.portraits[i]
	S.target = i
	if old then
		local c = list[was] and list[was].rare and C.rare or C.ring
		if not (S.run and S.run.killed[was]) then Go(old.ringC, { r = c[1], g = c[2], b = c[3] }, 160, 0, OUT) end
	end
	if new then Go(new.ringC, { r = C.tgt[1], g = C.tgt[2], b = C.tgt[3] }, 160, 0, OUT) end
	-- the glow never travels (the user 2026-12-17): it fades out on the old one, in on the new one (Motion.Hop's way);
	-- each portrait owns its glow, raised above its neighbours while it shows
	local function In()
		if not new or S.target ~= i then return end
		new:SetFrameLevel(P.tiles:GetFrameLevel() + 3)
		new.top:SetFrameLevel(new:GetFrameLevel() + 4)
		Go(new.gO, { a = 1 }, old and 120 or 160, 0, OUT)
	end
	if old then
		Go(old.gO, { a = 0 }, 70, 0, OUT, function()
			old:SetFrameLevel(P.tiles:GetFrameLevel() + 1)
			old.top:SetFrameLevel(old:GetFrameLevel() + 4)
			In()
		end)
	else
		In()
	end
end
Wn.Target = function(i) if win then Target(i) end end

local function KillLook(i)
	local t = P.portraits[i]
	if not t then return end
	Go(t.cO, { a = 0 }, 240, 0, OUT)
	Go(t.ringC, { r = C.dead[1], g = C.dead[2], b = C.dead[3] }, 240, 0, OUT)
	t.ckO.a, t.ckO.s = 0, 1.4
	t.ckO.apply(t.ckO)
	Go(t.ckO, { a = 1, s = 1 }, 200, 80, OUT)
	if S.target == i then
		S.target = nil
		Go(t.gO, { a = 0 }, 160, 0, IN)
	end
end

local function ProgressCount()
	local n, total = 0, 0
	for i, e in ipairs(R.Bosses()) do
		if not e.rare then
			total = total + 1
			if S.run and S.run.killed[i] then n = n + 1 end
		end
	end
	return n, total
end

local function Revive()
	local k = 0
	for i, t in ipairs(P.portraits) do
		if t:IsShown() and t.ckO.a > 0 then
			local d = math.min(k, 7) * 40
			k = k + 1
			local e = R.Bosses()[i]
			local c = e and e.rare and C.rare or C.ring
			Go(t.ckO, { a = 0 }, 120, d, IN)
			Go(t.cO, { a = 1 }, 240, d + 60, OUT)
			Go(t.ringC, { r = c[1], g = c[2], b = c[3] }, 240, d + 60, OUT)
		end
	end
	Go(P.prO, { v = 0 }, 280, 0, OUT)
end

--------------------------------------------------------------------------------
-- Click to target: secure buttons over the portraits, set and placed out of combat only
--------------------------------------------------------------------------------

local function Overlay(i)
	local b = overlays[i]
	if b then return b end
	if InCombatLockdown() then return nil end
	b = CreateFrame("Button", "SpookieUIDungeonWindowBoss" .. i, UIParent, "SecureActionButtonTemplate")
	-- Up AND down: with ActionButtonUseKeyDown the secure click acts on the press (rulebook 2026-10-03, Rares.lua).
	-- (the left button only: no right-click action on a portrait, the user 2026-12-16)
	b:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
	b:SetFrameStrata("MEDIUM")
	b:HookScript("PreClick", Guard(function() R.Clicked(i) end))
	b:SetScript("OnEnter", Guard(function(self)
		local t = P.portraits[i]
		if t and not (S.run and S.run.killed[i]) and S.target ~= i then
			local e = R.Bosses()[i]
			local c = e and e.rare and C.white or C.hover
			t.ring:SetVertexColor(c[1], c[2], c[3])
		end
		if t then BossCard(t, i) end
	end))
	b:SetScript("OnLeave", Guard(function()
		local t = P.portraits[i]
		if t then t.ringC.apply(t.ringC) end
		HideCard()
	end))
	overlays[i] = b
	return b
end
Wn.Overlays = function() return overlays end

function PlaceOverlays()
	if InCombatLockdown() then overlaysWanted = true return end
	overlaysWanted = false
	local list = R.Bosses()
	local shown = win and win:IsShown() and not S.leaving
	local ui = UIParent:GetEffectiveScale()
	for i, t in ipairs(P.portraits or {}) do
		local e = list[i]
		local b = (shown and t:IsVisible() and e) and Overlay(i) or overlays[i]
		if b then
			local cx, cy = t:GetCenter()
			cx, cy = Plain(cx, "number"), Plain(cy, "number")
			if shown and t:IsVisible() and e and cx and cy then
				local k = t:GetEffectiveScale() / ui
				b:SetAttribute("type", e.target and "macro" or nil)
				b:SetAttribute("macrotext", e.target and ("/targetexact " .. e.target) or nil)
				b:ClearAllPoints()
				b:SetSize((t.size + 6) * k, (t.size + 6) * k)
				b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * k, cy * k)
				b:SetFrameLevel(win:GetFrameLevel() + 30)
				b:Show()
				b.placed = { cx * k, cy * k }
			else
				b:Hide()
			end
		end
	end
	for i = #(P.portraits or {}) + 1, #overlays do if overlays[i] then overlays[i]:Hide() end end
end
Wn.PlaceOverlays = function() PlaceOverlays() end

--------------------------------------------------------------------------------
-- Showing a run
--------------------------------------------------------------------------------

local EJ_BG = { rfc = "RagefireChasm", wc = "WailingCaverns", dm = "Deadmines", sfk = "ShadowfangKeep", bfd = "BlackfathomDeeps",
	stocks = "TheStockade", gnomer = "Gnomeregan", rfk = "RazorfenKraul", sm = "ScarletMonastery", rfd = "RazorfenDowns",
	ulda = "Uldaman", zf = "ZulFarrak", mara = "Maraudon", st = "SunkenTemple", brd = "BlackrockDepths", brs = "BlackrockSpire",
	dire = "DireMaul", scholo = "Scholomance", strat = "Stratholme" }
-- Forever's own dungeons: their loading screen pictures (research section 4, wago.tools; not tried in the game - the
-- texture call's answer decides, else the plain plate)
local LOADING = { hot = 7963781, rol = 7963782, exc = 7963777, dal = 7963775, drown = 7963741, krol = 7963780, alcaz = 7963734, bmh = 7963784, shaper = 7963783 }
local EJ_Y = { sm = 214, gnomer = 196 }
Wn.Banners = { ej = EJ_BG, loading = LOADING, ejY = EJ_Y } -- the dungeon map window's header picture too

local function PaintBanner(key)
	local art = P.ban.art
	local name = EJ_BG[key]
	art:Show()
	if name and art:SetTexture("Interface\\EncounterJournal\\UI-EJ-BACKGROUND-" .. name) ~= false then
		-- the picture is 350 wide from x 16 in its 512 file; the banner's 244 x 66 cut from its row (Dungeon quests'
		-- banner rows: ejY 200, Scarlet Monastery 214, Gnomeregan 196)
		local k = WIDTH / 350
		local top = (EJ_Y[key] or 200) + 4
		art:SetTexCoord(16 / 512, 366 / 512, top / 512, (top + BANNER / k) / 512)
		return
	end
	local file = LOADING[key]
	if file and art:SetTexture(file) ~= false then
		-- (a 16:9 picture: the 244 x 66 band round 46 % of its height)
		local v = (BANNER / WIDTH) * (16 / 9)
		art:SetTexCoord(0, 1, 0.46 - v / 2, 0.46 + v / 2)
		return
	end
	art:Hide()
end

local function Placed()
	local pt = Settings().dwPoint
	if pt then return pt end
	-- the first time undocked: the middle of the screen (the user 2026-12-16), unlocked
	local w, h = UIParent:GetWidth() or 1024, UIParent:GetHeight() or 768
	pt = { x = math.floor((w - WIDTH) / 2), y = math.floor((h + (win:GetHeight() or 300)) / 2) }
	-- (kept from the first real showing on; the preview and Test mode change no saved setting)
	if not R.preview then Settings().dwPoint = pt end
	return pt
end

local function ApplyLook()
	local docked = S.docked
	P.shadow:SetShown(not docked)
	P.plate:SetShown(not docked)
	P.plate.bg:SetShown(not docked)
	for _, t in ipairs(P.corners) do t:SetShown(not docked) end
	P.ban:SetShown(not docked)
	P.pr:SetShown(not docked)
	P.bar:SetShown(docked)
	P.bar.inner:SetShown(docked and not S.small)
	local unlocked = not docked and not Wn.Locked()
	for _, t in ipairs(P.dash) do t:SetShown(unlocked) end
	P.btn.lock:SetIcon(Wn.Locked() and "Locked" or "Open")
	P.btn.lock:Look(unlocked and "on" or "normal")
	-- docked, loot, reset and close sit on the bar beside the cog (2026-12-18: a friend lost Reset when docked);
	-- the lock stays on the banner: the dock places the block
	local banKeys = { loot = 4, reset = 3, x = 0 }
	local barKeys = { loot = 3, reset = 2, x = 0 }
	for key in pairs(banKeys) do
		local b = P.btn[key]
		b:SetParent(docked and P.bar or P.ban)
		b:ClearAllPoints()
		if docked then b:SetPoint("RIGHT", -2 - barKeys[key] * 20, 0)
		else b:SetPoint("TOPRIGHT", -6 - banKeys[key] * 20, -6) end
	end
	P.bar.cog:ClearAllPoints()
	P.bar.cog:SetPoint("RIGHT", -22, 0)
	-- the FPS box left of loot, in Zul'Farrak only
	local fps = P.btn.fps
	local zf = S.run and S.run.key == "zf"
	fps:SetParent(docked and P.bar or P.ban)
	fps:ClearAllPoints()
	fps:SetPoint("RIGHT", P.btn.loot, "LEFT", -6, 0)
	fps:SetShown(zf and true or false)
	if zf then fps:Update() end
	P.bar.time:ClearAllPoints()
	P.bar.time:SetPoint("RIGHT", zf and fps or P.btn.loot, "LEFT", -6, 0)
	P.bar.time:SetWidth(0.01)
	P.bar.time:Hide()
	win:SetWidth(docked and (S.dockWidth or DOCK_WIDTH) or WIDTH)
end

local function Place()
	if S.docked then
		if ns.TrackerDock and ns.TrackerDock.Place("dungeonWindow") then return end
	end
	local pt = Placed()
	win:ClearAllPoints()
	win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y)
end

-- The run's rest look, everything at its value now (no motion).
local function Draw()
	local run = S.run
	local name = run and (run.name or run.key) or ""
	P.ban.name:SetText(name)
	P.bar.name:SetText(name)
	PaintBanner(run and run.key)
	ApplyLook()
	Wn.FadeBg(true)
	LayoutTiles()
	local n, total = ProgressCount()
	S.prTotal = total
	P.prO.v = n
	P.prO.apply(P.prO)
	Nums(true)
	BuildLoot()
	DrawMarks(true)
	P.pwO.h, P.pwO.a = 0, 0
	P.pwO.apply(P.pwO)
	S.listOn = false
	Resize()
	-- the timer and the name share the banner's bottom line: the name stops before the timer
	local secs = R.Elapsed(run)
	P.ban.timer:Set({ { Mo.Clock(secs) } })
	P.bar.time:SetText(Mo.Clock(secs))
	P.ban.name:SetWidth(math.max(40, win:GetWidth() - 18))
end

local function Tick()
	if not (win and win:IsShown() and S.run) then return end
	-- the farm clock every second, a count running or not (the header time is gone since 0.99.569)
	P.nums.farm[1].text:SetText(Mo.Clock(R.FarmSeconds(S.run)))
	-- (the per-hour numbers drift with the clock: set in place unless a count is running)
	local xp, gold, rate = Numbers()
	local o = P.numO
	if ns.Motion and ns.Motion.ActiveCount and ns.Motion.ActiveCount() == 0 then
		o.xp, o.gold, o.rate = xp, gold, rate
		DrawNums()
	end
	TickMarks()
	if S.listOn then FillList() end
	if not S.combat and not InCombatLockdown() then
		-- docked, the objective list may have moved the block; dragged or rising, it is placed at the end
		local t = P.portraits[1]
		local b = overlays[1]
		if t and b and b.placed and t:IsShown() then
			local cx, cy = t:GetCenter()
			local k = t:GetEffectiveScale() / UIParent:GetEffectiveScale()
			if Plain(cx, "number") and (math.abs(cx * k - b.placed[1]) > 0.5 or math.abs(cy * k - b.placed[2]) > 0.5) then PlaceOverlays() end
		elseif overlaysWanted then
			PlaceOverlays()
		end
	end
	-- two minutes after you walked out the window goes
	local run = S.run
	if run.outAt and R.clock() - run.outAt >= Mo.STAY and not R.Here() and not S.leaving then Leave() end
end

local function StartTicker()
	if ticker or not (C_Timer and C_Timer.NewTicker) then return end
	ticker = C_Timer.NewTicker(1, Guard(Tick))
end
local function StopTicker()
	if ticker then ticker:Cancel() ticker = nil end
end
Wn.TickForTest = function() Tick() end

-- Shows the run: arrive (fade in + 6 up, 200) or at once.
function Wn.Show(arrive)
	local run = R.Current()
	if not run then return end
	if not win then Build() end
	gen = gen + 1
	busyUntil = 0
	S.run = run
	S.mode = Settings().lootView == "names" and "names" or "icons"
	S.docked = Settings().dwDock == true
	S.small = Settings().dwSmall == true
	S.combat = R.InCombat()
	-- a fight that ended after the 2-minute close never reached us: the dock's hold goes with the new show
	win.dragging = (S.docked and S.combat) and true or false
	S.defer = S.defer or {}
	S.target = R.Target()
	S.leaving = false
	S.shut = false
	if ns.Motion then ns.Motion.Stop(win, "a") ns.Motion.Stop(win, "rise") end
	HideMenu()
	P.menu:Hide()
	P.menuO.a = 0
	Draw()
	Wn.ApplySmall()
	ResetLook(run.reset and run.outAt and "done" or (run.outAt and R.CanReset() and "left" or nil), false)
	if S.docked and ns.TrackerDock and ns.TrackerDock.Hidden("dungeonWindow") then
		win:Hide()
		return
	end
	Place()
	win:Show()
	if arrive and not Reduced() and not S.docked then
		local pt = Placed()
		S.rising = true
		win:SetAlpha(0)
		local o = { a = 0, y = 6, apply = function(o)
			win:SetAlpha(o.a)
			win:ClearAllPoints()
			win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y - o.y)
		end }
		o.apply(o)
		Go(o, { a = 1, y = 0 }, 200, 0, OUT, function() S.rising = false Resize() PlaceOverlays() end)
	elseif arrive and S.docked and not Reduced() then
		win:SetAlpha(0)
		win.arriveUntil = GetTime() + 0.25 * SLOW
		local o = { a = 0, apply = function(o) win:SetAlpha(o.a) end }
		Go(o, { a = 1 }, 200, 0, OUT, function() win.arriveUntil = nil end)
	else
		win:SetAlpha(1)
	end
	StartTicker()
	PlaceOverlays()
	if ns.TrackerDock then ns.TrackerDock.Request() end
end

-- The window goes: a fade out (200, ease-in), no slide; waits for the fight's end (the portraits' buttons can only go
-- then).
function Leave()
	if not (win and win:IsShown()) or S.leaving then return end
	if InCombatLockdown() then
		S.closeAfterCombat = true
		return
	end
	S.leaving = true
	HideCard()
	HideMenu()
	PlaceOverlays()
	local o = { a = win:GetAlpha(), apply = function(o) win:SetAlpha(o.a) end }
	Go(o, { a = 0 }, 200, 0, IN, function()
		win:Hide()
		win:SetAlpha(1)
		S.leaving = false
		StopTicker()
		PlaceOverlays()
		if ns.TrackerDock then ns.TrackerDock.Request() end
	end)
end
Wn.Leave = function() Leave() end

function Wn.Close()
	if S.run then closedFor = S.run.started end
	R.EndFarm()
	Leave()
end

function Wn.Frame() return win end

-- Folded: the header alone (name, buttons), as Farming's block folds; the run goes on counting. Kept per account
-- (Settings().dwSmall); the preview keeps its own.
local SECTIONS = { "farm", "tiles", "nums", "lw", "calm", "pw" }
function Wn.ApplySmall()
	if not win then return end
	local small = S.small == true
	for _, k in ipairs(SECTIONS) do if P[k] then P[k]:SetShown(not small) end end
	if P.bar.inner then P.bar.inner:SetShown(S.docked and not small) end
	P.btn.x:SetIcon(small and "Plus" or "Minus")
	Resize()
	PlaceOverlays()
	if S.docked and ns.TrackerDock then ns.TrackerDock.Request() end
end
function Wn.SetSmall(on)
	S.small = on and true or false
	if not R.preview then Settings().dwSmall = S.small end
	Wn.ApplySmall()
end
-- Open again after a close (/spookie dungeon): the run's window, folded or not as it was.
function Wn.Reopen()
	local run = R.Current()
	if not run then return false end
	closedFor = nil
	if InCombatLockdown() then S.showAfterCombat = true return true end
	Wn.Show(false)
	return true
end
function Wn.Showing() return win ~= nil and win:IsShown() and true or false end
function Wn.Previewing() return R.preview ~= nil and win ~= nil and win:IsShown() end
function Wn.State() return S end
function Wn.Parts() return P end
-- (the preview shows the mock-up's locked look and keeps its own lock: it changes no saved setting)
function Wn.Locked()
	if R.preview then return S.previewLock ~= false end
	local v = Settings().dwLocked
	return v == true
end

function Wn.SetLocked(on)
	if R.preview then S.previewLock = on and true or false
	else Settings().dwLocked = on and true or false end
	if win then ApplyLook() end
	if menuRows then MenuMarks() end
end

-- Dock / undock: the window leaves where it is (fade 140), arrives in the other place (fade + 6 up, 200); nothing
-- flies across.
function Wn.SetDock(on)
	on = on and true or false
	if InCombatLockdown() or R.preview then return end
	Settings().dwDock = on
	if not (win and win:IsShown()) then S.docked = on return end
	HideMenu()
	local o = { a = win:GetAlpha(), apply = function(o) win:SetAlpha(o.a) end }
	for _, b in pairs(overlays) do b:Hide() end
	Go(o, { a = 0 }, 140, 0, IN, function()
		S.docked = on
		Draw()
		Place()
		if ns.TrackerDock then ns.TrackerDock.Request() end
		local pt = Placed()
		local r = { a = 0, y = 6, apply = function(r)
			win:SetAlpha(r.a)
			if not S.docked then
				win:ClearAllPoints()
				win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y - r.y)
			end
		end }
		S.rising = not on
		r.apply(r)
		Go(r, { a = 1, y = 0 }, 200, 0, OUT, function() S.rising = false Resize() PlaceOverlays() end)
	end)
end

function Wn.MenuPick(key)
	if key == "icons" or key == "names" then
		MenuMarks(key == "names")
		HideMenu()
		Later(90, function() SetMode(key == "names") end)
		return
	end
	if key == "close" then HideMenu(function() Wn.Close() end) return end
	-- the preview never changes a setting (tests never change settings)
	if R.preview then HideMenu() return end
	if key == "stats" then HideMenu() R.ResetStats() return end
	if key == "dock" then Wn.SetDock(not S.docked) return end
	if key == "lock" then Wn.SetLocked(not Wn.Locked()) return end
	local db_ = Settings()
	if key == "open" then
		db_.openAuto = db_.openAuto == false
		if ns.SetOption then pcall(ns.SetOption, "dungeonWindow", "openAuto", db_.openAuto) end
	elseif key == "tell" then
		db_.tellParty = db_.tellParty == false
		if ns.SetOption then pcall(ns.SetOption, "dungeonWindow", "tellParty", db_.tellParty) end
	end
	MenuMarks()
	HideMenu()
end

function Wn.ResetClick()
	if S.out ~= "left" or R.preview then return end
	R.ResetInstances()
end

--------------------------------------------------------------------------------
-- The run's changes
--------------------------------------------------------------------------------

local function OnRun(what, a, b)
	if what == "enter" then
		local run = R.Current()
		if not run then return end
		if win and win:IsShown() and S.run == run then
			-- back in the same run: the reset button greys again
			ResetLook(nil, true)
			return
		end
		if win and win:IsShown() then Wn.Show(false) return end -- a new run while the last one still shows: redrawn
		if not a and closedFor == run.started then return end
		closedFor = nil
		if Settings().openAuto == false and not (win and win:IsShown()) then return end
		if InCombatLockdown() then S.showAfterCombat = true return end
		Wn.Show(true)
		return
	end
	if not (win and win:IsShown()) then
		if what == "combat" and a == false then
			if S.showAfterCombat then S.showAfterCombat = false Wn.Show(true) end
			if overlaysWanted then PlaceOverlays() end
		end
		return
	end
	if what == "leave" then
		if R.CanReset() then ResetLook("left", true) end
		TickMarks()
	elseif what == "outside" then
		Wn.Show(false)
	elseif what == "gone" then
		Leave()
	elseif what == "kill" then
		KillLook(a)
		local n = ProgressCount()
		Go(P.prO, { v = n }, 280, 0, OUT)
	elseif what == "loot" then
		Wn.Loot()
		Nums(false)
	elseif what == "numbers" then
		Nums(false)
	elseif what == "stats" then
		Wn.ClearLoot()
		Nums(true)
	elseif what == "target" then
		Target(a)
	elseif what == "reset" then
		ResetLook("done", true)
		Revive()
	elseif what == "lockout" then
		TickMarks()
		if S.listOn then
			local h = FillList()
			Go(P.pwO, { h = h }, 200, 0, OUT)
		end
	elseif what == "combat" then
		S.combat = a
		if a then
			StopPulse()
			-- docked, the dock keeps the block where it is while the fight lasts: the portraits' buttons stay on them
			if S.docked then win.dragging = true end
		else
			if S.docked then win.dragging = false if ns.TrackerDock then ns.TrackerDock.Request() end end
			local d = S.defer
			S.defer = {}
			for _, fn in ipairs(d) do fn() end
			if S.out == "left" then Pulse() end
			if S.closeAfterCombat then S.closeAfterCombat = false Leave() end
			if overlaysWanted then PlaceOverlays() end
			C_Timer.After(0.1, Guard(function() PlaceOverlays() end))
		end
	end
end
R.OnChange(Guard(OnRun))

-- The module's switch and options (DungeonWindow.lua).
function Wn.SetDB(settings) db = settings end
function Wn.Refresh(settings, on)
	db = settings
	if not on then
		StopTicker()
		if win and win:IsShown() then
			-- off in a fight: the run's events are gone with the switch, so our own wait closes it after the fight
			AfterCombat(function()
				if db and db.enabled ~= false and R.Enabled() then return end
				if win and win:IsShown() then win:Hide() PlaceOverlays() end
			end)
		end
		return
	end
	if win and win:IsShown() then
		Wn.FadeBg()
		local mode = Settings().lootView == "names" and "names" or "icons"
		if mode ~= S.mode then SetMode(mode == "names") end
	elseif R.Current() and (R.Here() or R.ShownOutside()) and Settings().openAuto ~= false and not InCombatLockdown() then
		Wn.Show(false)
	end
end

-- The dock: our block in the objective list (after the dungeon quests, before Farming).
if ns.TrackerDock then
	ns.TrackerDock.Register("dungeonWindow", {
		order = 2.5,
		frame = function() return win end,
		docked = function() return S.docked == true and S.run ~= nil end,
		refresh = function()
			if not (win and S.run) then return end
			local hidden = S.docked and ns.TrackerDock.Hidden("dungeonWindow")
			if hidden and win:IsShown() and InCombatLockdown() then
				AfterCombat(function()
					if win and win:IsShown() and S.docked and ns.TrackerDock.Hidden("dungeonWindow") then win:Hide() PlaceOverlays() end
				end)
			elseif hidden and win:IsShown() then win:Hide() PlaceOverlays()
			elseif not hidden and not win:IsShown() and S.docked and R.Current() and (R.Here() or R.ShownOutside()) and not InCombatLockdown() then Wn.Show(false) end
		end,
		width = function(w)
			local width = w and math.max(220, math.min(300, w)) or DOCK_WIDTH
			if S.dockWidth == width then return end
			S.dockWidth = width
			if win and S.docked then win:SetWidth(width) LayoutTiles() Resize() end
		end,
	})
end

--------------------------------------------------------------------------------
-- The preview (/spookie dungeonwindow <state>): the mock-up's Zul'Farrak run in its four states, docked and the list
-- view, outside a dungeon (docs/tools/uisim scenario dungeonwindow). Never stored.
--------------------------------------------------------------------------------

local PREVIEW_ITEMS = { { 9639, 1 }, { 9640, 1 }, { 4338, 14 }, { 3928, 3 }, { 11177, 1 }, { 4306, 22 }, { 13443, 2 }, { 1477, 1 },
	{ 9405, 1 }, { 9408, 1 }, { 9407, 1 }, { 1076, 1 }, { 9523, 20 }, { 3771, 6 }, { 3864, 2 }, { 10660, 1 }, { 9379, 1 }, { 9406, 1 }, { 11284, 200 }, { 1108, 1 } }
local PREVIEW = {
	enter = { time = 5, xp = 0, coin = 0, used = 1, dead = {}, items = 0 },
	mid = { time = 400, xp = 45200 * 400 / 3600, coin = 14200, used = 3, dead = { 3, 4, 5 }, target = 6, items = 18, kills = 34, opened = 1 },
	full = { time = 511, xp = 47100 * 511 / 3600, coin = 15100, used = 5, dead = { 3, 4, 5, 6, 7, 8 }, target = 1, items = 15, kills = 52, opened = 2 },
	left = { time = 592, xp = 44800 * 592 / 3600, coin = 18000, used = 3, dead = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 12 }, out = true, items = 20, kills = 71, opened = 3 },
}
PREVIEW.docked, PREVIEW.names, PREVIEW.list, PREVIEW.menu = PREVIEW.mid, PREVIEW.mid, PREVIEW.mid, PREVIEW.mid

function Wn.Preview(state)
	if state == nil or state == "off" then
		local was = R.preview ~= nil
		R.UsePreview(nil)
		R.previewLocks = nil
		if not was then return end
		-- back to the real run when there is one to show, else gone
		if R.Current() and (R.Here() or R.ShownOutside()) and Settings().openAuto ~= false then
			Wn.Show(false)
		elseif win and not InCombatLockdown() then
			win:Hide()
			StopTicker()
			PlaceOverlays()
		end
		return
	end
	local p = PREVIEW[state] or PREVIEW.mid
	local now = R.clock()
	local run = { key = "zf", name = "Zul'Farrak", started = now - p.time, killed = {}, items = {}, coin = p.coin, xp = p.xp, kills = p.kills or 0, opened = p.opened or 0, before = p.before or 0 }
	for k, i in ipairs(p.dead) do run.killed[i] = run.started + 120 + k * 90 end
	for k = 1, p.items do local it = PREVIEW_ITEMS[k] run.items[it[1]] = it[2] end
	if p.out then run.outAt = now end
	local entries = {}
	local offsets = p.used == 5 and { 3460, 2860, 2260, 1660, 460 } or { 26 * 60 + 40, 16 * 60 + 40, 6 * 60 + 40 }
	for k = 1, p.used do entries[k] = { t = now - (offsets[k] or 0), name = "Zul'Farrak" } end
	if p.used == 1 then entries[1].t = now - 5 end
	R.previewLocks = entries
	R.UsePreview(run, Mo.Bosses("zf"))
	local db_ = Settings()
	local keep = { db_.dwDock, db_.lootView }
	db_.dwDock = state == "docked"
	db_.lootView = state == "names" and "names" or "icons"
	Wn.Show(false)
	db_.dwDock, db_.lootView = keep[1], keep[2]
	S.target = nil
	if p.target then S.target = p.target LayoutTiles() end
	if p.out then ResetLook("left", false) end
	if state == "list" then ShowList() end
	if state == "menu" then ShowMenu() end
	if ns.Motion and ns.Motion.Finish then ns.Motion.Finish() end
end
