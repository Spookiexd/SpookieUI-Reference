-- The locked quest's card (docs/mockups/locked-quests/SPEC.md v2 section 3, locked-card.html; approved 2026-11-15). It
-- answers one question for a player who barely reads, "what do I do now?": the quest's name, pips for how far along
-- you are, ONE action with the game's own cursor for it and the place, and "Guide me". No counts, levels, other ways or
-- other quests (the user on v1: "..."); Shift adds the way's steps, names only.
--
-- In the game's language (DESIGN.md 1): our own frame as RareCard.lua's - TooltipBackdropTemplate, TOOLTIP strata, no
-- mouse, clamped to the screen - Friz and Blizzard's font colours. Built once; every show fills the same regions.
--
-- Layout in UI units (Card.Layout, pure: the harness checks it), width 252, padding 10 top, 12 sides, 9 bottom:
--   pin    the map pin's own look 30 drawn (20 seen) at (7, 6): QuestNormal desaturated (vertex 0.82) with the lock, or
--          the yellow bang for a quest you can take now (Find).
--   name   x 40, top 10, GameTooltipHeaderText 14, HIGHLIGHT, wrapping in 200.
--   pips   6 under the name: levelup-dot-gold 9 x 9, 3 apart (a step left: desaturated, brightness 0.5, alpha 0.8);
--          one per step of the way picked, at most 12 (LockedQuests.lua LQ.Pips). None for a quest you can take now.
--   action 11 below: the cursor icon 26 at x 11; at x 46 the verb in NORMAL (gold) and the who in HIGHLIGHT at 13,
--          wrapping (never cut); under it, 2 apart, the place and the yards at 12 in GRAY ("Gadgetzan, Tanaris ·
--          8,770 yd"). Too low a level (Find): one red line at x 40, "Needs level 50", in its place.
--   steps  Shift held: under a hairline 10 below, rows 17 high from 7 under it: a pip at x 13 and the name at x 28 (12),
--          done GRAY, the next NORMAL, the rest HIGHLIGHT; "and" joins an all-of step. Redrawn in place, no motion.
--   footer 10 below: NPE_LeftClick 14 at x 12 and "Guide me" (12, GRAY) at x 30; at the right a Shift key cap (10 GRAY in
--          a 1-unit grey edge, 14 high), shown once the card has been up 1 s (one hint at first), hidden while Shift is down
--          or when there are no steps. No place: no footer.
-- Placement: map - right of the pin, 6 from its visible edge, tops level, flipped left when needed; minimap - left of
-- the minimap, its right edge 6 from the rim, top level with the pin; Find - left of the panel, level with the row;
-- always 4 inside the screen.
-- Motion (UI/Motion.lua): in 100 ms alpha plus 4 units from the owner's side, out 80 ms; pin to pin within 150 ms (or
-- Shift) swaps the content and replays nothing; in combat the fade without the slide; Reduce motion: end states.

local _, ns = ...

local Motion, Style = ns.Motion, ns.Style
local Guard = ns.Guard("locked card")
local issecretvalue = issecretvalue or function() return false end

local Card = {}
ns.LockedCard = Card

Card.W, Card.PAD_T, Card.PAD_X, Card.PAD_B = 252, 10, 12, 9
Card.NAME_X, Card.NAME_W = 40, 252 - 40 - 12
Card.ACT_X, Card.ACT_W = 46, 252 - 46 - 12
Card.PIP, Card.PIP_STEP = 9, 12
Card.ROW = 17
Card.GAP = 6
Card.EDGE = 4
Card.ARRIVE, Card.LEAVE, Card.HOP, Card.SLIDE = 0.1, 0.08, 0.15, 4
Card.KEY_AFTER = 1 -- seconds the card is up before the Shift key cap shows (one hint at first: Guide me)

-- The game's own cursors (SPEC section 2: what the player sees pointing at the NPC), drawn at 26.
Card.ICONS = {
	talk = "Interface\\Cursor\\Speak", click = "Interface\\Cursor\\Interact", start = "Interface\\Cursor\\Interact",
	turnin = "Interface\\Cursor\\QuestTurnIn",
}
Card.FINISH_ATLAS = "quest-in-progress-icon-yellow"

local function Color(global, r, g, b)
	local c = _G[global]
	if type(c) == "table" and c.r then return { c.r, c.g, c.b } end
	return { r, g, b }
end
local GOLD = Color("NORMAL_FONT_COLOR", 1, 0.82, 0)
local WHITE = Color("HIGHLIGHT_FONT_COLOR", 1, 1, 1)
local GREY = Color("GRAY_FONT_COLOR", 0.5, 0.5, 0.5)
local RED = Color("RED_FONT_COLOR", 1, 0.125, 0.125)

local function Number(v) if type(v) == "number" and not issecretvalue(v) and v == v then return v end end

--------------------------------------------------------------------------------
-- What it says (pure)
--------------------------------------------------------------------------------

-- info: LockedQuests.lua LQ.Info; shift: the steps too. -> { title, available, pips = { true/false ... }, verb, who,
-- where, icon = { file | atlas }, need, steps = { { text, state } } or nil, footer, key }
function Card.Content(info, shift)
	local c = { title = info.title or "", available = info.state == "available", giver = info.giver }
	local LQ = ns.LockedQuests
	c.pips = (LQ and LQ.Pips(info.n, info.d)) or {}
	local a = info.action or {}
	c.verb, c.who = a.verb or "", a.who or ""
	local yards = Number(a.yards)
	local D = ns.MapFindData
	local where, far = a.where or "", yards and D and D.YardsText(yards) or nil
	if where ~= "" and far then c.where = where .. " · " .. far else c.where = (where ~= "" and where) or far end
	if a.kind == "finish" then c.icon = { atlas = Card.FINISH_ATLAS } else c.icon = { file = Card.ICONS[a.kind] or Card.ICONS.talk } end
	c.need = info.need
	local steps = info.steps or {}
	if shift and #steps > 0 then c.steps = steps end
	c.footer = info.place and "Guide me" or nil
	c.key = c.footer ~= nil and not shift and #steps > 0
	return c
end

-- content + the measured heights { title, action, where, need } -> every number it is drawn with (pure).
function Card.Layout(c, h)
	h = h or {}
	local L = { w = Card.W }
	local y = Card.PAD_T
	L.titleY = y
	y = y + math.max(17, h.title or 17)
	if #c.pips > 0 then
		L.pipsY = y + 6
		y = L.pipsY + Card.PIP
	end
	L.actY = y + 11
	if c.need then
		L.needY = L.actY
		y = L.actY + math.max(16, h.need or 16)
	else
		L.iconY = L.actY + 1
		L.whereY = L.actY + math.max(16, h.action or 16) + 2
		y = math.max(L.actY + 30, c.where and (L.whereY + math.max(15, h.where or 15)) or (L.actY + math.max(16, h.action or 16)))
	end
	if c.steps then
		L.ruleY = y + 10
		L.stepsY = L.ruleY + 7
		y = L.stepsY + #c.steps * Card.ROW
	end
	if c.footer then
		L.footY = y + 10
		y = L.footY + 14
	end
	L.h = y + Card.PAD_B
	return L
end

-- Beside the owner (edges in the card parent's units, y up; inset: how far its visible art sits inside its frame):
-- right of it, 6 from its visible edge, tops level; on its left when the right side would leave the screen; 4 inside
-- the screen. Returns left, top, flipped (pure).
function Card.PlaceFor(ownerLeft, ownerRight, ownerTop, inset, w, h, screenW, screenH)
	local left, flipped = ownerRight - inset + Card.GAP, false
	if left + w > screenW - Card.EDGE then left, flipped = ownerLeft + inset - Card.GAP - w, true end
	left = math.max(Card.EDGE, math.min(left, screenW - Card.EDGE - w))
	local top = ownerTop - inset
	top = math.max(h + Card.EDGE, math.min(top, screenH - Card.EDGE))
	return left, top, flipped
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local card

local function FontString(parent, object, size, color)
	local fs = parent:CreateFontString(nil, "OVERLAY", object)
	local ok, path = pcall(fs.GetFont, fs)
	Style.SetFont(fs, ok and path or "Fonts\\FRIZQT__.TTF", size, nil)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	return fs
end

local function HasAtlas(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return type(info) == "table"
end

local function Pip(tex, done)
	if HasAtlas("levelup-dot-gold") then tex:SetAtlas("levelup-dot-gold") else tex:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1) end
	tex:SetDesaturated(not done)
	if done then tex:SetVertexColor(1, 1, 1) tex:SetAlpha(1) else tex:SetVertexColor(0.5, 0.5, 0.5) tex:SetAlpha(0.8) end
end
Card.Pip = Pip

local function Build()
	if card then return card end
	local f = ns.Style.SolidPlate(CreateFrame("Frame", nil, UIParent, "TooltipBackdropTemplate"))
	f:SetFrameStrata("TOOLTIP")
	f:SetClampedToScreen(true)
	f:EnableMouse(false)
	f:Hide()
	f.owner, f.quest, f.kind, f.panel, f.leaving, f.hiddenAt, f.place, f.shift, f.upSince = false, false, false, false, false, false, false, false, 0
	f.bang = f:CreateTexture(nil, "ARTWORK")
	f.bang:SetSize(30, 30)
	f.bang:SetPoint("TOPLEFT", f, "TOPLEFT", 7, -6)
	f.lock = f:CreateTexture(nil, "OVERLAY")
	f.lock:SetSize(9, 12)
	f.lock:SetPoint("TOPLEFT", f.bang, "TOPLEFT", 17, -15)
	f.title = FontString(f, "GameTooltipHeaderText", 14, WHITE)
	f.title:SetWidth(Card.NAME_W)
	f.title:SetWordWrap(true)
	f.pips = {}
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(26, 26)
	f.action = FontString(f, "GameTooltipText", 13, WHITE)
	f.action:SetWidth(Card.ACT_W)
	f.action:SetWordWrap(true)
	f.where = FontString(f, "GameTooltipText", 12, GREY)
	f.where:SetWidth(Card.ACT_W)
	f.where:SetWordWrap(true)
	f.need = FontString(f, "GameTooltipText", 13, RED)
	f.need:SetWidth(Card.NAME_W)
	f.rule = f:CreateTexture(nil, "ARTWORK")
	f.rule:SetColorTexture(1, 1, 1, 0.08)
	f.rule:SetHeight(1)
	f.rows = {}
	f.mouse = f:CreateTexture(nil, "ARTWORK")
	f.mouse:SetSize(14, 14)
	f.footer = FontString(f, "GameTooltipText", 12, GREY)
	f.footer:SetWordWrap(false)
	f.keyCap = CreateFrame("Frame", nil, f)
	f.keyCap:SetHeight(14)
	f.keyCap.edge = Style.Border(f.keyCap, "line", "OVERLAY")
	f.keyCap.edge:SetRGBA(GREY[1] * 0.73, GREY[2] * 0.73, GREY[3] * 0.73, 1)
	f.keyCap.text = FontString(f.keyCap, "GameTooltipText", 10, GREY)
	f.keyCap.text:SetWordWrap(false)
	f.keyCap.text:SetPoint("CENTER", 0, 0)
	f.keyCap.text:SetJustifyH("CENTER")
	f.keyCap.text:SetText("Shift")
	f:SetScript("OnHide", function(self)
		self:SetScript("OnUpdate", nil)
		self:UnregisterAllEvents()
		self.owner, self.quest, self.leaving = false, false, false
	end)
	f:SetScript("OnEvent", Guard(function(self)
		local shift = IsShiftKeyDown() and true or false
		if shift ~= self.shift and self:IsShown() and not self.leaving then Card.Redraw() end
	end))
	card = f
	return f
end

local function At(region, f, x, y)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
end

local function Height(fs)
	local ok, h = pcall(fs.GetStringHeight, fs)
	return ok and Number(h) or nil
end

local function Draw(f, c)
	-- the pin's look
	if HasAtlas("QuestNormal") then f.bang:SetAtlas("QuestNormal") else f.bang:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon") end
	f.bang:SetDesaturated(not c.available)
	local g = c.available and 1 or 0.82
	f.bang:SetVertexColor(g, g, g)
	if c.available then f.lock:Hide() else
		local LQ = ns.LockedQuests
		if HasAtlas(LQ.LOCK) then f.lock:SetAtlas(LQ.LOCK) else f.lock:SetTexture(LQ.LOCK_FILE) end
		f.lock:Show()
	end
	-- (the quest's own giver in grey under its name, when the action is somewhere else; the title's measured height
	-- carries the second line through Card.Layout)
	f.title:SetText(c.giver and (c.title .. "\n" .. ns.Hex(GREY) .. c.giver .. "|r") or c.title)
	f.action:SetText(ns.Hex(GOLD) .. c.verb .. "|r " .. c.who)
	f.where:SetText(c.where or "")
	f.need:SetText(c.need or "")
	local L = Card.Layout(c, { title = Height(f.title), action = Height(f.action), where = c.where and Height(f.where) or nil, need = c.need and Height(f.need) or nil })
	f:SetSize(L.w, L.h)
	At(f.title, f, Card.NAME_X, L.titleY)
	-- pips
	for i, done in ipairs(c.pips) do
		local t = f.pips[i]
		if not t then t = f:CreateTexture(nil, "ARTWORK") t:SetSize(Card.PIP, Card.PIP) f.pips[i] = t end
		Pip(t, done)
		At(t, f, Card.NAME_X + (i - 1) * Card.PIP_STEP, L.pipsY)
		t:Show()
	end
	for i = #c.pips + 1, #f.pips do f.pips[i]:Hide() end
	-- the action, or the red line
	if c.need then
		At(f.need, f, Card.NAME_X, L.needY)
		f.need:Show()
		f.icon:Hide() f.action:Hide() f.where:Hide()
	else
		f.need:Hide()
		if c.icon.atlas and HasAtlas(c.icon.atlas) then f.icon:SetAtlas(c.icon.atlas) else f.icon:SetTexture(c.icon.file or Card.ICONS.talk) end
		At(f.icon, f, Card.PAD_X - 1, L.iconY)
		At(f.action, f, Card.ACT_X, L.actY)
		f.icon:Show() f.action:Show()
		if c.where then At(f.where, f, Card.ACT_X, L.whereY) f.where:Show() else f.where:Hide() end
	end
	-- the steps (Shift)
	local n = c.steps and #c.steps or 0
	if n > 0 then
		f.rule:ClearAllPoints()
		f.rule:SetPoint("TOPLEFT", f, "TOPLEFT", Card.PAD_X, -L.ruleY)
		f.rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", -Card.PAD_X, -L.ruleY)
		f.rule:Show()
	else
		f.rule:Hide()
	end
	for i = 1, n do
		local row = f.rows[i]
		if not row then
			row = { pip = f:CreateTexture(nil, "ARTWORK"), text = FontString(f, "GameTooltipText", 12) }
			row.pip:SetSize(Card.PIP, Card.PIP)
			row.text:SetWidth(Card.W - 28 - Card.PAD_X)
			row.text:SetWordWrap(false)
			f.rows[i] = row
		end
		local s = c.steps[i]
		local y = L.stepsY + (i - 1) * Card.ROW
		Pip(row.pip, s.state == "done")
		At(row.pip, f, Card.PAD_X + 1, y + 4)
		At(row.text, f, 28, y + 2)
		row.text:SetText(s.text)
		local col = s.state == "done" and GREY or s.state == "next" and GOLD or WHITE
		row.text:SetTextColor(col[1], col[2], col[3])
		row.pip:Show() row.text:Show()
	end
	for i = n + 1, #f.rows do f.rows[i].pip:Hide() f.rows[i].text:Hide() end
	-- footer
	if c.footer then
		At(f.mouse, f, Card.PAD_X, L.footY)
		if HasAtlas("NPE_LeftClick") then f.mouse:SetAtlas("NPE_LeftClick") f.mouse:Show() else f.mouse:Hide() end
		At(f.footer, f, Card.PAD_X + 18, L.footY + 1)
		f.footer:SetText(c.footer)
		f.footer:Show()
		local ok, w = pcall(f.keyCap.text.GetUnboundedStringWidth, f.keyCap.text)
		f.keyCap:SetWidth(math.ceil((ok and Number(w) or 24) + 8))
		f.keyCap:ClearAllPoints()
		f.keyCap:SetPoint("TOPRIGHT", f, "TOPRIGHT", -Card.PAD_X, -(L.footY - 1))
		f.keyCap:SetShown(c.key and (GetTime() - (f.upSince or 0)) >= Card.KEY_AFTER)
	else
		f.mouse:Hide() f.footer:Hide() f.keyCap:Hide()
	end
	return L
end

-- Owner's edges in the card parent's units (nil when they cannot be read).
local function Edges(owner, f)
	local l, r, t = owner:GetLeft(), owner:GetRight(), owner:GetTop()
	local os, cs = owner:GetEffectiveScale(), f:GetParent():GetEffectiveScale()
	l, r, t, os, cs = Number(l), Number(r), Number(t), Number(os), Number(cs)
	if not (l and r and t and os and cs and cs > 0) then return nil end
	local k = os / cs
	return l * k, r * k, t * k, (r - l) * k
end

local function Place(f, offset)
	local p = f.place
	if not p then return end
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", f:GetParent(), "BOTTOMLEFT", p.left + (p.flipped and offset or -offset), p.top)
end

-- Where the card goes for its kind: the map pin, the minimap (left of it), the Find panel (left of it).
local function Locate(f, L)
	local owner = f.owner
	local parent = f:GetParent()
	local sw, sh = Number(parent:GetWidth()), Number(parent:GetHeight())
	local l, r, t, w = Edges(owner, f)
	if not (l and sw and sh) then
		f.place = false
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", owner, "TOPRIGHT", Card.GAP, 0)
		return
	end
	local inset = (w or 0) / 6 -- the bang's visible 20 of its 30 drawn
	local left, top, flipped
	if f.kind == "minimap" or f.kind == "find" then
		local edge = f.kind == "minimap" and Minimap or f.panel
		local el = edge and Edges(edge, f)
		local right = el or l
		left = math.max(Card.EDGE, right - Card.GAP - L.w)
		top = math.max(L.h + Card.EDGE, math.min(t - (f.kind == "minimap" and inset or 0), sh - Card.EDGE))
		flipped = true
	else
		left, top, flipped = Card.PlaceFor(l, r, t, inset, L.w, L.h, sw, sh)
	end
	f.place = { left = left, top = top, flipped = flipped }
	Place(f, 0)
end

local function Still() return Motion.reduced or InCombatLockdown() end

local function NotVisible() return false end
local function OwnerGone(self)
	local owner = self.owner
	local ok, visible = pcall(owner and owner.IsVisible or NotVisible, owner)
	if not (ok and visible) then Card.Hide() end
end

-- Fills the card for its quest (nil: nothing to say any more - it goes).
local function Fill(f)
	local LQ = ns.LockedQuests
	local info = LQ and f.quest and LQ.Info(f.quest, f.kind == "find")
	if not info then return nil end
	f.shift = IsShiftKeyDown() and true or false
	local c = Card.Content(info, f.shift)
	f.content = c
	return Draw(f, c)
end

-- Shows the card for quest id beside owner. kind: "map", "minimap" or "find" (panel: the Find panel's frame).
function Card.ShowFor(owner, id, kind, panel)
	if not (owner and id) then return end
	local f = Build()
	local now = GetTime()
	local quick = f:IsShown() or (f.hiddenAt and now - f.hiddenAt < Card.HOP)
	Motion.Stop(f, "fade")
	f.leaving = false
	f.owner, f.quest, f.kind, f.panel = owner, id, kind or "map", panel or false
	if not quick then
		-- up since now (a hop from pin to pin keeps it): the Shift cap joins after Card.KEY_AFTER, redrawn in place
		local since = now
		f.upSince = since
		C_Timer.After(Card.KEY_AFTER, Guard(function()
			if f:IsShown() and not f.leaving and f.upSince == since then Card.Redraw() end
		end))
	end
	local L = Fill(f)
	if not L then f:Hide() return end
	Locate(f, L)
	f:SetScript("OnUpdate", OwnerGone)
	if C_EventUtils.IsEventValid("MODIFIER_STATE_CHANGED") then f:RegisterEvent("MODIFIER_STATE_CHANGED") end
	f:Show()
	if quick or Motion.reduced then
		f:SetAlpha(1)
		Place(f, 0)
		return f
	end
	local slide = InCombatLockdown() and 0 or Card.SLIDE
	Motion.Run(f, "fade", Card.ARRIVE, 0, function(p)
		f:SetAlpha(p)
		Place(f, slide * (1 - p))
	end)
	return f
end

-- The same card again in place (Shift, a title that arrived): no motion.
function Card.Redraw()
	local f = card
	if not (f and f:IsShown()) or f.leaving then return end
	local L = Fill(f)
	if not L then Card.Hide() return end
	Locate(f, L)
end

-- Hides the card; owner given: only while it is that owner's.
function Card.Hide(owner)
	local f = card
	if not (f and f:IsShown()) or (owner and f.owner ~= owner) or f.leaving then return end
	f.hiddenAt = GetTime()
	f:UnregisterAllEvents()
	if Still() then
		Motion.Stop(f, "fade")
		f:Hide()
		return
	end
	f.leaving = true
	Motion.Run(f, "fade", Card.LEAVE, 0, function(p) f:SetAlpha(1 - p) end, function()
		f:Hide()
		f:SetAlpha(1)
	end, function(t) return t * t end)
end

function Card.Shown() return card ~= nil and card:IsShown() and not card.leaving and card.quest or nil end
function Card.FrameForTest() return card end -- docs/harness
