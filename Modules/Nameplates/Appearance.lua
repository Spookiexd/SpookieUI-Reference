-- Nameplates > Health bar and name: Blizzard's nameplates, restyled. The health bar's texture, the name's and
-- level's font, size and position, how the level is shown (box, number only, or not at all), and a dragon for
-- elites and rares. The cast bar's fill is applied here too (it follows the cast events with the other plate passes), but its
-- settings belong to the Cast bar page (module castTimer: castTexture and the four colours).
-- Two pages, two switches (0.89.2): Health bar (this module) and Name and level (module nameplateText, end of file); the
-- settings of both live in this module's table.
--
-- How it sticks (from Blizzard's source for client 1.60.1, see docs/ROADMAP.md):
--   * NamePlateUnitFrameMixin:UpdateAnchors is the one place Blizzard sets the health bar's fill texture and lays
--     the plate out; it runs when a plate is handed out and when nameplate options change, not per frame. Our look
--     goes back on after it from events, not hooks: NAME_PLATE_UNIT_ADDED (the plate handed out) and the driver's
--     option events one frame later. No Blizzard nameplate method is hooked (on build 70291 such a hook made
--     Blizzard's own calls find nil; rulebook "hooksecurefunc on a Blizzard manager").
--   * The cast bar's fill is set by NamePlateCastingBarMixin:UpdateBarFillTexture at cast start, stop and interrupt.
--     Blizzard's colours live in its art, so with a texture of ours the colour is ours to set; ours follows the cast
--     events. The cast's type is secret: "interrupted" comes from the cast timer's events, and "cannot be
--     interrupted" is folded into a colour by C_CurveUtil.EvaluateColorFromBoolean without being read.
--   * Only widget methods are called on Blizzard's frames; nothing is written onto them, and their geometry is
--     never read (it can be secret). Bars are not moved: the clickable area is derived from them and is protected.
--   * "Default" puts Blizzard's textures and fonts back (Style.ApplyTexture/ApplyFont remember what was there).

local _, ns = ...

local Style = ns.Style
local issecretvalue = issecretvalue or function() return false end
local A = {}
ns.NameplateAppearance = A

local MODULE_ID = "nameplateAppearance"
local TEXT_MODULE_ID = "nameplateText" -- the Name and level page: its own switch; its settings live in this module's table
local BLIZZARD = Style.BLIZZARD_TEXTURE
local db

-- Two switches (0.89.2, plan 2026-10-12 Task 21): the Health bar page's (this module's enabled) for the bar's look -
-- texture, size, colour, border, glow, health text, arrows, elite marker and faction emblem - and the Name and level
-- page's (nameplateText.enabled) for the name's and the level's font, size, place and level look.
local function StyleActive()
	return db and db.enabled and true or false
end

local function TextActive()
	if not db then return false end
	local text = ns.GetDB(TEXT_MODULE_ID)
	return type(text) == "table" and text.enabled == true
end

-- A pass over a plate is wanted while either page is on.
local function PassOn()
	return StyleActive() or TextActive()
end

-- The Name and level settings as the plates take them: the page's own while it is on, Blizzard's while it is off (no
-- offsets, Blizzard's name width, the level box, smooth scaling). The font and size are left to Blizzard's own pass then.
local TextSetting
do
	local BLIZZARD_TEXT = { nameX = 0, nameY = 0, nameWidth = 100, level = "box", levelX = 0, levelY = 0, crispText = false }
	function TextSetting(key)
		if TextActive() then return db[key] end
		return BLIZZARD_TEXT[key]
	end
end

local function LevelMode()
	return TextSetting("level")
end

local Guard = ns.Guard("nameplate appearance")

--------------------------------------------------------------------------------
-- Border and target glow (docs/mockups/nameplate-border-glow.html)
--
-- Blizzard's frame around the bar is two pieces of art: the health bar's bgTexture (UI-HUD-CoolDownManager-Bar-BG)
-- and the level box (PlayerLevelDiffFrame.playerLevelDiffIcon). A style of ours puts those pieces at alpha 0 - never
-- hidden, moved or resized, since Blizzard shows, hides and anchors them in its own passes - and draws plain color
-- textures of ours on the health bar and the level box, the way Blizzard's NamePlateFullBorderTemplate is built: a
-- dark backing under the fill, rings of four edges outside it. "Blizzard" gives the alphas back.
--
-- Which Blizzard piece belongs to which setting (0.26.1, after the gold frame on a targeted plate with Border None):
--   Border       bgTexture, playerLevelDiffIcon, deselectedOverlay (the rounded darkening of plates that are neither
--                target nor focus), AND the two selectedBorders: healthBar.selectedBorder (UI-HUD-Nameplates-Selected)
--                and the level box's (ui-hud-nameplates-levelindicator-selected). They are Blizzard's frame drawn in
--                its "selected" state - anchored to bgTexture's corners (Blizzard_NamePlateUnitFrame.lua:802-803),
--                shown by NamePlateHealthBarMixin:UpdateSelectionBorder (Blizzard_NamePlateHealthBar.lua:100) from
--                SetIsTarget/SetIsFocus. Its tint is the global NAMEPLATE_BORDER_TARGET_COLOR (:104), which Forever
--                does not define (not in the live table dump), so no SetVertexColor runs and the atlas shows in its
--                own gold. With a border of ours that is a second, rounded Blizzard frame around the target.
--   Target glow  "Blizzard" with Blizzard's border: the selectedBorders above. With a border of ours: Blizzard's other
--                target highlight, the selectionHighlight brighten (UI-TargetingFrame-BarFill, additive at 0.25 over
--                the fill, Blizzard_NamePlates.xml:298), which Blizzard itself shows only on the Classic style
--                (CompactUnitFrame_UpdateSelectionHighlight, CompactUnitFrame.lua:894; displaySelectionHighlight,
--                Blizzard_NamePlates.lua:474). A copy of ours is drawn (Blizzard hides and shows its own, and in
--                combat only alpha may touch it). "Tight" and "Off" leave every Blizzard target piece at alpha 0.
-- Blizzard never sets these alphas, but it re-runs UpdateSelectionBorder on every target and focus change, so a
-- post-hook on both mixins (health bar and level box) puts ours back each time, in combat too (alpha only).
-- Corners: the Default fill is rounded (the alpha of its atlas); a square backing or dim of ours behind or over it
-- showed dark pixels at the four corners on every plate (screenshot 2026-09-28). With the Default texture and a style
-- without a line (None, Shadow), backing, dim and brighten are masked with the fill's own atlas, the same mask
-- ApplyPlate gives a custom texture. With a line style (Pixel, Thick, Pixel and shadow) the backing stays square: it
-- fills the ring's corners, so the ring reads as one box. A custom texture is square, so nothing is masked.
-- Which plate is the target: UnitIsUnit(plate unit, "target") is plain in and out of combat (live dump 2026-09-22,
-- and Blizzard's UpdateIsTarget compares it itself). Should it ever come back secret, the glow's and the dim's
-- alpha are set from it with SetAlphaFromBoolean instead of a branch.
-- Classic (Interface\Tooltips\Nameplate-Border) is left out: the live dump cannot confirm that file on this client.
--------------------------------------------------------------------------------

-- Per style: the rings outside the edge { outset, width, color } ("line" is the chosen color) and where a glow starts.
local BORDERS = {
	none = { rings = {}, out = 0 },
	pixel = { rings = { { 1, 1, "line" } }, out = 1 },
	thick = { rings = { { 2, 2, "line" } }, out = 2 },
	shadow = { rings = { { 1, 1, { 0, 0, 0, 0.45 } }, { 2, 1, { 0, 0, 0, 0.25 } }, { 3, 1, { 0, 0, 0, 0.10 } } }, out = 0 },
	pixelShadow = { rings = { { 1, 1, "line" }, { 2, 1, { 0, 0, 0, 0.35 } }, { 3, 1, { 0, 0, 0, 0.14 } } }, out = 1 },
}
local LINE_STYLES = { pixel = true, thick = true, pixelShadow = true }
local BLIZZARD_OUT = 2 -- Blizzard's frame art reaches about 2 units past the bar
local MAX_RINGS, MAX_GLOW = 3, 2 -- the glow: a core ring and one halo ring (up to six one-unit rings until phase 1)
local BACKING_ALPHA, DIM_ALPHA = 0.55, 0.30

local BAR_ATLAS = "UI-HUD-CoolDownManager-Bar" -- the Default fill; its alpha is the bar's rounded silhouette
local HIGHLIGHT_FILE = "Interface\\TargetingFrame\\UI-TargetingFrame-BarFill" -- Blizzard's selectionHighlight art
local HIGHLIGHT_ALPHA = 0.25 -- its alpha in the template (Blizzard_NamePlates.xml:298)

local parts = setmetatable({}, { __mode = "k" }) -- health bar or level box -> our textures
local touched = setmetatable({}, { __mode = "k" }) -- unit frame -> true while Blizzard's pieces carry alphas of ours
local previewState = setmetatable({}, { __mode = "k" }) -- preview unit frame (no unit) -> "target", "focus" or false
local owners = setmetatable({}, { __mode = "k" }) -- health bar or level box -> its unit frame (for the selection hooks)
local masks = setmetatable({}, { __mode = "k" }) -- health bar -> our mask texture made from the fill's atlas
local maskedBy = setmetatable({}, { __mode = "k" }) -- texture -> true while the health bar's mask is on it

local function OwnBorder()
	return StyleActive() and BORDERS[db.borderStyle] ~= nil
end

-- The health bar's silhouette as a mask of ours (made once per bar, over the whole bar).
local function BarMask(health)
	local mask = masks[health]
	if not mask then
		mask = health:CreateMaskTexture()
		mask:SetAtlas(BAR_ATLAS)
		mask:SetAllPoints(health)
		masks[health] = mask
	end
	return mask
end

-- Puts the bar's mask on a texture, or takes it off (only textures of ours, and the fill in ApplyPlate).
local function SetMasked(texture, health, on)
	if on and not maskedBy[texture] then
		texture:AddMaskTexture(BarMask(health))
		maskedBy[texture] = true
	elseif not on and maskedBy[texture] then
		texture:RemoveMaskTexture(masks[health])
		maskedBy[texture] = nil
	end
end

-- Whether our square textures on the health bar must take the fill's rounded shape: the Default texture is rounded,
-- and a style without a line has no ring to square the corners off (see the header).
local function RoundBacking(style)
	return db and db.healthTexture == BLIZZARD and not LINE_STYLES[style]
end

-- Whether a look of ours touches Blizzard's frame pieces: the Health bar page's border and glow, or a level look other
-- than Blizzard's box from the Name and level page (Number and Hidden take the box's art away).
local function PiecesOurs()
	return StyleActive() or LevelMode() ~= "box"
end

-- Alphas for Blizzard's pieces from the settings (on: PiecesOurs): see the header for who owns what.
-- Worked out once per settings change (Refresh bumps alphaGeneration), not per plate and selection change.
local alphaGeneration = 1
local alphaSets = { [true] = { generation = 0 }, [false] = { generation = 0 } }
local function BlizzardAlphas(on)
	on = on and true or false
	local set = alphaSets[on]
	if set.generation == alphaGeneration then return set end
	set.generation = alphaGeneration
	local styled = on and StyleActive()
	local style = styled and db.borderStyle or "blizzard"
	local ownBorder = BORDERS[style] ~= nil
	local blizzardGlow = not styled or db.glowStyle == "blizzard"
	local box = not on or LevelMode() == "box"
	set.bg = ownBorder and 0 or 1
	set.deselected = ownBorder and 0 or 1
	set.selected = (blizzardGlow and not ownBorder) and 1 or 0
	set.levelIcon = (box and not ownBorder) and 1 or 0
	set.levelSelected = (box and blizzardGlow and not ownBorder) and 1 or 0
	set.highlight = blizzardGlow and HIGHLIGHT_ALPHA or 0
	return set
end

--------------------------------------------------------------------------------
-- Whole physical pixels (the Tight glow's jitter, docs/research/betterblizzplates-study.md section 6)
--
-- The rings used to be one UI unit wide on the health bar itself: they took the plate's scale (distance scaling,
-- the target's larger scale), so one unit swept through roughly 0.75-1.1 pixels as the plate moved, both edges of a
-- line rounded on their own, and the line was drawn 0, 1 or 2 pixels wide frame by frame; six additive rings
-- overlapped and gapped by turns. Now the rings sit on a holder of ours that ignores the plate's scale (as
-- Blizzard's own NamePlateBorderTemplate, ignoreParentScale="true"), anchored over the bar, and every outset and
-- width is a whole number of physical pixels: both edges of a line carry the same fraction, round the same way and
-- the line keeps its width while the plate moves. Sizes in the settings stay in the plate's units at scale 1 (the
-- UI's scale), converted to pixels once per draw: the look is today's, only rounded.
-- SetRoundLayoutToNearestPixel (Blizzard's own fix) is flagged IsProtectedFunction and is not called; texture
-- snapping stays on (a whole-pixel colour line wants the grid).
--------------------------------------------------------------------------------

local function PlainNumber(value)
	return type(value) == "number" and not issecretvalue(value) and value == value and value > 0 and value < math.huge
end

-- One physical pixel in a region's own units: UI/Glow.lua's Glow.PixelSize (PixelUtil.GetPixelToUIUnitFactor, 768 / the
-- screen's physical height, over the region's effective scale; 1 for an answer that is not a plain number). A holder's
-- effective scale is its own scale (it ignores the plate's); one of a plate's units at plate scale 1 is
-- 1 / Glow.PixelSize(UIParent) pixels. (0.98.8: shared, out of this file's 200 locals.)

local function Round(value)
	return math.floor(value + 0.5)
end

-- The holder for a host's rings: a frame of ours over the host, ignoring the plate's scale.
local function NewHolder(host)
	local holder = CreateFrame("Frame", nil, host)
	pcall(holder.SetIgnoreParentScale, holder, true)
	pcall(holder.SetScale, holder, 1)
	holder:SetAllPoints(host)
	return holder
end

local function Ring(host, layer, sublevel, blend)
	local ring = {}
	for side = 1, 4 do
		local texture = host:CreateTexture(nil, layer, nil, sublevel)
		if blend then texture:SetBlendMode(blend) end
		pcall(texture.SetSnapToPixelGrid, texture, true)
		pcall(texture.SetTexelSnappingBias, texture, 0)
		texture:Hide()
		ring[side] = texture
	end
	return ring
end

-- A ring of width w whose outer edge is o units outside the host's edges: top, bottom, left, right.
local function PlaceRing(ring, host, o, w)
	local top, bottom, left, right = ring[1], ring[2], ring[3], ring[4]
	top:ClearAllPoints()
	top:SetPoint("TOPLEFT", host, "TOPLEFT", -o, o)
	top:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", o, o - w)
	bottom:ClearAllPoints()
	bottom:SetPoint("TOPLEFT", host, "BOTTOMLEFT", -o, -o + w)
	bottom:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", o, -o)
	left:ClearAllPoints()
	left:SetPoint("TOPLEFT", host, "TOPLEFT", -o, o - w)
	left:SetPoint("BOTTOMRIGHT", host, "BOTTOMLEFT", -o + w, -o + w)
	right:ClearAllPoints()
	right:SetPoint("TOPLEFT", host, "TOPRIGHT", o - w, o - w)
	right:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", o, -o + w)
end

local function PaintRing(ring, r, g, b, a)
	for side = 1, 4 do ring[side]:SetColorTexture(r, g, b, a) end
end

local function ShowRing(ring, visible)
	for side = 1, 4 do ring[side]:SetShown(visible) end
end

-- lit is true, false or a secret boolean: a secret one goes to the alpha, never into a branch.
local function LightRing(ring, lit)
	if issecretvalue(lit) then
		for side = 1, 4 do
			local texture = ring[side]
			if texture.SetAlphaFromBoolean then
				texture:Show()
				texture:SetAlphaFromBoolean(lit, 1, 0)
			else
				texture:Hide()
			end
		end
		return
	end
	for side = 1, 4 do
		ring[side]:SetAlpha(1)
		ring[side]:SetShown(lit)
	end
end

-- Our textures on a health bar or a level box, made the first time they are needed. The backing sits under the
-- fill, the rings outside the edge, the dim over the fill but under the texts, the glow on top and additive.
local function Parts(host)
	local p = parts[host]
	if p then return p end
	p = { rings = {}, glow = {} }
	p.back = host:CreateTexture(nil, "BACKGROUND", nil, -8)
	p.back:SetAllPoints(host)
	p.back:SetColorTexture(0, 0, 0, BACKING_ALPHA)
	p.back:Hide()
	p.dim = host:CreateTexture(nil, "ARTWORK", nil, 7)
	p.dim:SetAllPoints(host)
	p.dim:SetColorTexture(0, 0, 0, DIM_ALPHA)
	p.dim:Hide()
	-- The rings (border and glow) on the holder, in whole pixels (see "Whole physical pixels" above).
	p.holder = NewHolder(host)
	for index = 1, MAX_RINGS do p.rings[index] = Ring(p.holder, "BACKGROUND", -7) end
	for index = 1, MAX_GLOW do p.glow[index] = Ring(p.holder, "OVERLAY", 7, "ADD") end
	parts[host] = p
	return p
end

-- For the harness: our parts on a health bar or level box (nil before the first draw).
function A.PartsFor(host)
	return parts[host]
end

local function DrawBorder(host, style, isHealth)
	local spec = BORDERS[style]
	local p = parts[host]
	if not spec then
		if p then
			p.back:Hide()
			for _, ring in ipairs(p.rings) do ShowRing(ring, false) end
		end
		return
	end
	p = Parts(host)
	p.back:Show()
	-- The backing and the dim on the health bar take the fill's rounded corners when it has them (not the level box).
	if isHealth then
		local round = RoundBacking(style)
		SetMasked(p.back, host, round)
		SetMasked(p.dim, host, round)
	end
	local line = db.borderColor or { 0, 0, 0 }
	local unit, px = 1 / ns.Glow.PixelSize(UIParent), ns.Glow.PixelSize(p.holder)
	for index = 1, MAX_RINGS do
		local ring, r = p.rings[index], spec.rings[index]
		if r then
			-- outset and width in whole pixels: the inner edge rounded, the width at least one pixel
			local inner = Round((r[1] - r[2]) * unit)
			local width = math.max(1, Round(r[1] * unit) - inner)
			PlaceRing(ring, p.holder, (inner + width) * px, width * px)
			local c = r[3]
			if c == "line" then PaintRing(ring, line[1], line[2], line[3], 1) else PaintRing(ring, c[1], c[2], c[3], c[4]) end
			ShowRing(ring, true)
		else
			ShowRing(ring, false)
		end
	end
end

local function Clamp(value, low, high, fallback)
	if type(value) ~= "number" then return fallback end
	return math.max(low, math.min(high, value))
end

local function GlowColor()
	local choice = db.glowColor
	if choice == "gold" then
		if NORMAL_FONT_COLOR then return NORMAL_FONT_COLOR:GetRGB() end
		return 1, 0.82, 0
	elseif choice == "class" then
		local _, token = UnitClass("player")
		local S = ns.CastTimerStyles
		local c = S and token and S.ClassColorTable(token) or { 1, 1, 1 }
		return c[1], c[2], c[3]
	elseif choice == "custom" then
		local c = db.glowCustom or { 1, 1, 1 }
		return c[1], c[2], c[3]
	end
	return 1, 1, 1
end

-- The focus keeps Blizzard's own orange, in the same Tight shape.
local function FocusColor()
	local c = NamePlateConstants and NamePlateConstants.FOCUS_TARGET_BORDER_COLOR
	if c then return c.r, c.g, c.b end
	return 1, 0.49, 0.039
end

-- Tight, in whole pixels (see "Whole physical pixels"): a core ring one unit wide just outside the border at the
-- full intensity, and for Size 2 and up one halo ring out to Size units at the mean of what the one-unit rings used
-- to give there (each outward at half the one inside it: 1/2, 1/4, ...), so the glow reads as bright as before.
local GLOW_SIZE_MAX = 6
local function HaloShare(size)
	if size < 2 then return 0 end
	local sum = 0
	for k = 2, size do sum = sum + 0.5 ^ (k - 1) end
	return sum / (size - 1)
end

-- The glow's rings in pixels for the settings: core width, halo width, the outset where the core starts.
local function GlowPixels(size)
	local spec = BORDERS[db.borderStyle]
	local unit = 1 / ns.Glow.PixelSize(UIParent)
	local out = Round((spec and spec.out or BLIZZARD_OUT) * unit)
	local core = math.max(1, Round(unit))
	local total = math.max(core, Round(size * unit))
	return core, total - core, out
end

-- A plate that is plainly neither target nor focus (58 of a city's 60) only hides rings that show: nothing placed or
-- painted (the plate burst audit, 2026-10-12: 38 widget calls on every hand-out). A secret answer keeps the full draw,
-- its alpha from the boolean. p.glowOn: the rings may show (drawn since they were last hidden).
local function DrawGlow(host, tight, r, g, b, lit)
	local p = parts[host]
	if not tight or (not issecretvalue(lit) and not lit) then
		if p and p.glowOn ~= false then
			for _, ring in ipairs(p.glow) do ShowRing(ring, false) end
			p.glowOn = false
		end
		return
	end
	p = Parts(host)
	p.glowOn = true
	local size = Clamp(db.glowSize, 1, GLOW_SIZE_MAX, 2)
	local intensity = Clamp(db.glowIntensity, 20, 100, 80) / 100
	local core, halo, out = GlowPixels(size)
	local px = ns.Glow.PixelSize(p.holder)
	local coreRing, haloRing = p.glow[1], p.glow[2]
	PlaceRing(coreRing, p.holder, (out + core) * px, core * px)
	PaintRing(coreRing, r, g, b, intensity)
	LightRing(coreRing, lit)
	if halo > 0 then
		PlaceRing(haloRing, p.holder, (out + core + halo) * px, halo * px)
		PaintRing(haloRing, r, g, b, intensity * HaloShare(size))
		LightRing(haloRing, lit)
	else
		ShowRing(haloRing, false)
	end
end

-- Whether the plate is your target and your focus: a preview says so itself, a real plate asks about its unit.
local function PlateState(frame)
	local preview = previewState[frame]
	if preview ~= nil then return preview == "target", preview == "focus" end
	local unit = frame.unit
	if type(unit) ~= "string" or not UnitExists(unit) then return false, false end
	return UnitIsUnit(unit, "target"), UnitIsUnit(unit, "focus")
end

local function Pieces(frame)
	local container = frame.HealthBarsContainer
	return container and container.healthBar, frame.PlayerLevelDiffFrame
end

-- The glow and the dim follow the target and the focus; everything else is ApplyBorder's.
local function ApplyTarget(frame)
	if frame:IsForbidden() then return end
	local health, level = Pieces(frame)
	local on = StyleActive()
	local tight = on and db.glowStyle == "tight"
	local own = OwnBorder()
	local isTarget, isFocus = PlateState(frame)
	local secret = issecretvalue(isTarget) or issecretvalue(isFocus)
	local lit, r, g, b
	if secret then
		lit = isTarget
		r, g, b = GlowColor()
	elseif isTarget then
		lit = true
		r, g, b = GlowColor()
	elseif isFocus then
		lit = true
		r, g, b = FocusColor()
	else
		lit, r, g, b = false, 1, 1, 1
	end
	if health then
		DrawGlow(health, tight, r, g, b, lit)
		-- Blizzard's darkening of plates that are neither target nor focus is art that runs a unit past the bar
		-- with round corners; with a border of ours ours stands in, over the fill (masked to it when rounded: DrawBorder).
		local p = parts[health]
		if own then
			p = Parts(health)
			if secret then
				p.dim:Show()
				if p.dim.SetAlphaFromBoolean then p.dim:SetAlphaFromBoolean(isTarget, 0, 1) else p.dim:Hide() end
			else
				p.dim:SetAlpha(1)
				p.dim:SetShown(not lit)
			end
		elseif p then
			p.dim:Hide()
		end
		-- "Blizzard" glow with a border of ours: Blizzard's selectionHighlight brighten, a copy of ours (header).
		local brighten = own and db.glowStyle == "blizzard"
		p = parts[health]
		if brighten then
			p = Parts(health)
			if not p.lift then
				p.lift = health:CreateTexture(nil, "ARTWORK", nil, 6)
				p.lift:SetTexture(HIGHLIGHT_FILE)
				p.lift:SetBlendMode("ADD")
				-- over the filled part, as Blizzard's is (anchored to the fill; its rectangle is never read)
				if not pcall(p.lift.SetAllPoints, p.lift, health.barTexture) then p.lift:SetAllPoints(health) end
			end
			SetMasked(p.lift, health, RoundBacking(db.borderStyle))
			if secret then
				p.lift:Show()
				if p.lift.SetAlphaFromBoolean then p.lift:SetAlphaFromBoolean(isTarget, HIGHLIGHT_ALPHA, 0) else p.lift:Hide() end
			else
				p.lift:SetAlpha(HIGHLIGHT_ALPHA)
				p.lift:SetShown(isTarget and true or false)
			end
		elseif p and p.lift then
			p.lift:Hide()
		end
	end
	if level then DrawGlow(level, tight and LevelMode() == "box", r, g, b, lit) end
end

local function SetPieceAlpha(piece, alpha)
	if piece then pcall(piece.SetAlpha, piece, alpha) end
end

-- Border style, Blizzard's pieces and the glow for one plate. Runs after Blizzard's layout pass (UpdateAnchors)
-- and on a settings change. With the page switched off (and the level Blizzard's box), a plate we changed gets
-- Blizzard's alphas back once.
local function ApplyBorder(frame)
	if frame:IsForbidden() then return end
	local on = PiecesOurs()
	if not on and not touched[frame] then return end
	touched[frame] = on or nil
	local health, level = Pieces(frame)
	local style = StyleActive() and db.borderStyle or "blizzard"
	local box = not on or LevelMode() == "box"
	local alphas = BlizzardAlphas(on)
	if health then
		owners[health] = frame
		SetPieceAlpha(health.bgTexture, alphas.bg)
		SetPieceAlpha(health.deselectedOverlay, alphas.deselected)
		SetPieceAlpha(health.selectedBorder, alphas.selected)
		DrawBorder(health, style, true)
	end
	SetPieceAlpha(frame.selectionHighlight, alphas.highlight)
	if level then
		owners[level] = frame
		SetPieceAlpha(level.playerLevelDiffIcon, alphas.levelIcon)
		SetPieceAlpha(level.selectedBorder, alphas.levelSelected)
		DrawBorder(level, box and style or "blizzard")
	end
	ApplyTarget(frame)
end

-- After Blizzard's UpdateSelectionBorder (target or focus changed, on a real plate or a preview): the selected
-- border and the dim overlay back to our alphas. Runs in combat: alpha on Blizzard's textures, nothing else.
local function AfterSelectionBorder(piece)
	local frame = owners[piece]
	if not frame or piece:IsForbidden() or not touched[frame] then return end
	local alphas = BlizzardAlphas(PiecesOurs())
	if piece.bgTexture then -- the health bar
		SetPieceAlpha(piece.selectedBorder, alphas.selected)
		SetPieceAlpha(piece.deselectedOverlay, alphas.deselected)
	else -- the level box
		SetPieceAlpha(piece.selectedBorder, alphas.levelSelected)
	end
end

-- A preview plate (ours, no unit) drawn as your target, your focus or neither: state "target", "focus" or false.
-- Called right after the preview's own SetIsTarget calls: with no event to follow there (the in-game plates follow
-- target events), our alphas go back on the selected borders here - else Blizzard's box showed round a bare number
-- (report 2026-10-10, "the preview shows boxes").
function A.TargetPreview(frame, state)
	previewState[frame] = state or false
	if not frame:IsForbidden() then
		local health, level = Pieces(frame)
		if health then AfterSelectionBorder(health) end
		if level then AfterSelectionBorder(level) end
	end
	ApplyTarget(frame)
end


--------------------------------------------------------------------------------
-- The plate
--------------------------------------------------------------------------------

local shifted = setmetatable({}, { __mode = "k" }) -- unit frame -> { nameX, nameY, levelX, levelY } already applied

-- Blizzard anchors the name and the level box afresh in every layout pass; between passes, a changed offset is
-- applied as the difference to what the plate already carries, so plates on screen follow the slider at once.
-- The plate's record is reset once per layout pass (ShiftsFresh), before both regions shift: until 0.80.0 each Shift
-- call made a new record on a fresh pass, so the level's call wiped the name's, and the next settings change moved
-- the name by its whole offset a second time (audit Low, Appearance.lua:457).
local function ShiftsFresh(frame)
	local state = shifted[frame]
	if not state then
		shifted[frame] = { nameX = 0, nameY = 0, levelX = 0, levelY = 0 }
	else
		state.nameX, state.nameY, state.levelX, state.levelY = 0, 0, 0, 0
	end
end

local levelMoved = setmetatable({}, { __mode = "k" }) -- level frame -> { x, y } of ours already on its anchor
-- What we changed that Blizzard never sets back, per kind (weak keys), so it is given back when a page goes off:
--   levelHidden   level frame -> true while the Hidden look has it at alpha 0
--   barsMoved     unit frame -> true while its bars carry a level look's anchors
--   healthStyled  health bar -> true while its texts carry our height and justification
--   textsStyled   unit frame -> true while its name and level carry our font
--   crisped       font string -> true while it is crisp by our hand
-- (Unstyle: these records, and the functions that give it back, further down.)
local Unstyle = {}
for _, kind in ipairs({ "levelHidden", "barsMoved", "healthStyled", "textsStyled", "crisped" }) do Unstyle[kind] = setmetatable({}, { __mode = "k" }) end

-- Whether this plate has a level box beside its bars: Blizzard's own test (UpdateAnchors :681). A friendly player
-- shown as a name never has one (Camelot's ShouldDisplay). Nil when the answer cannot be had (a refused or secret
-- read): the callers then keep the box's room as before 0.88.2, the bars and the name's centre alike.
function A.LevelShows(frame)
	local level = frame.PlayerLevelDiffFrame
	if not (level and level.ShouldDisplay) then return false end
	local ok, shows = pcall(level.ShouldDisplay, level, frame.unit)
	if not ok or issecretvalue(shows) then return nil end
	return shows and true or false
end

-- The level box's width: the size Blizzard gives it (:237, playerLevelDiffWidth), read from the setup and not from
-- the frame - the client refuses to measure a plate's regions ("Can't measure restricted regions", 0.88.1 probe).
function A.LevelWidth(frame)
	local options = NamePlateSetupOptions
	local width = type(options) == "table" and tonumber(options.playerLevelDiffWidth)
	if width then return width end
	local level = frame.PlayerLevelDiffFrame
	local ok, measured = pcall(level.GetWidth, level)
	if ok and type(measured) == "number" and not issecretvalue(measured) then return measured end
	return 0
end

-- Box after Number or Hidden (the Name and level page turned off, or Box chosen) on a plate whose bars we moved: the
-- two right anchors Blizzard's UpdateAnchors gives (:691, :707: the cast bar inset, the health bar a level box short of
-- it while the box shows), only when the level's answer is plain. Else, and on a pooled frame (no unit), Blizzard's
-- own pass puts them back when the plate is handed out.
function Unstyle.Bars(frame)
	local container, casts = frame.HealthBarsContainer, frame.CastBarsContainer
	local options = NamePlateSetupOptions
	if not (container and casts and type(options) == "table") or frame:IsForbidden() then return end
	local shows = A.LevelShows(frame)
	if shows == nil or not frame.unit then return end
	local okC = pcall(casts.SetPoint, casts, "BOTTOMRIGHT", frame, "BOTTOMRIGHT", -options.insetWidth, 0)
	local okH = pcall(container.SetPoint, container, "BOTTOMRIGHT", casts, "TOPRIGHT", shows and -A.LevelWidth(frame) or 0, options.castBarToHealthBarSpacing)
	if okC and okH then Unstyle.barsMoved[frame] = nil end
end

-- Where the bars end for the level's look: Blizzard runs the cast bar the full width and stops the health bar short
-- of the box (Blizzard_NamePlateUnitFrame.lua:691,707). Hidden: the health bar gets that room back. Number: both bars
-- end where the health bar ends - only while the box shows (a friendly player's name-only plate has none: shortened
-- there, the bars and the name centred on them sat half a box left of the character, the user 0.88.1). Box: Blizzard's
-- (given back by Unstyle.Bars after one of the other two).
local function LevelBars(frame)
	local level, container, casts = frame.PlayerLevelDiffFrame, frame.HealthBarsContainer, frame.CastBarsContainer
	if not (level and container and casts) then return end
	local options = NamePlateSetupOptions
	if type(options) ~= "table" then return end
	local mode = LevelMode()
	if mode == "hidden" then
		Unstyle.barsMoved[frame] = true
		container:SetPoint("BOTTOMRIGHT", casts, "TOPRIGHT", 0, options.castBarToHealthBarSpacing)
	elseif mode == "number" then
		Unstyle.barsMoved[frame] = true
		local levelWidth = A.LevelShows(frame) ~= false and A.LevelWidth(frame) or 0
		casts:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(options.insetWidth + levelWidth), 0)
		container:SetPoint("BOTTOMRIGHT", casts, "TOPRIGHT", 0, options.castBarToHealthBarSpacing)
	elseif Unstyle.barsMoved[frame] then
		Unstyle.Bars(frame)
	end
end

-- The level's offset, moved by the difference only. Blizzard sets this anchor once (XML, LEFT to the health bar's
-- RIGHT) and never again, so what we moved stays on it: kept per level frame and never reset by a layout pass (the
-- name's offset is, since UpdateAnchors re-anchors the name). Reset with the rest, it added up on every pass and the
-- number crept sideways (report 2026-10-10). 0.87.18 re-anchored the frame instead (ClearAllPoints + SetPoint) and
-- followed the cast bar's size; plates then flickered and flew off (2026-10-10): both gone.
local function PlaceLevel(level)
	local moved = levelMoved[level]
	if not moved then moved = { 0, 0 } levelMoved[level] = moved end
	local x, y = TextSetting("levelX"), TextSetting("levelY")
	local dx, dy = x - moved[1], y - moved[2]
	if (dx ~= 0 or dy ~= 0) and pcall(level.AdjustPointsOffset, level, dx, dy) then moved[1], moved[2] = x, y end
end

local function Shift(frame, region, keyX, keyY)
	local state = shifted[frame]
	if not state then ShiftsFresh(frame) state = shifted[frame] end
	local x, y = TextSetting(keyX), TextSetting(keyY)
	local dx, dy = x - state[keyX], y - state[keyY]
	if dx ~= 0 or dy ~= 0 then
		if pcall(region.AdjustPointsOffset, region, dx, dy) then state[keyX], state[keyY] = x, y end
	end
end

local separators = setmetatable({}, { __mode = "k" }) -- health bar -> our separator glyph between percent and amount

-- Smooth scaling is never set by Blizzard after the XML (smoothScaling="true"): a string we made crisp is remembered,
-- so it can be given Blizzard's back when no pass of ours meets it again (both pages off).
local function SetSmooth(text, smooth)
	if pcall(text.SetSmoothScaling, text, smooth) then Unstyle.crisped[text] = (not smooth) or nil end
end

-- A style stamp per plate (Naowh study 2026-10-06, finding 5). Blizzard runs ApplyFrameOptions (fonts, text heights)
-- and UpdateAnchors (fill texture, anchors, heights) on every plate it hands out (NamePlateBaseMixin:SetUnit), so
-- those parts are applied every time. What Blizzard never sets - smooth scaling, the health texts' rectangle height
-- and vertical justification, our separator - keeps on the frame and is set again only when the plate's stamp is
-- older than the settings (lookGeneration, bumped by Refresh). The settings-derived values are worked out once
-- per generation too, so a plate builds no strings or tables.
local plateStamps = setmetatable({}, { __mode = "k" }) -- unit frame -> the generation its lasting parts were set in
local lookGeneration = 1
local look = { generation = 0 }

local function Look()
	if look.generation ~= lookGeneration then
		look.generation = lookGeneration
		look.font = db.font ~= BLIZZARD and db.font or nil
		-- "default": the font object's own flags and its slug halo stay (nil keeps them in ApplyFont), as the health text has
		look.flags = db.fontOutline ~= "default" and Style.Flags(db.fontOutline, db.fontSharp) or nil
		look.textFont = db.healthTextFont ~= BLIZZARD and db.healthTextFont or nil
		look.textSize = db.healthTextSize > 0 and db.healthTextSize or nil
		look.textFlags = db.healthTextOutline ~= "default" and Style.Flags(db.healthTextOutline, db.healthTextSharp) or nil
	end
	return look
end

local function At(text, p, rel, relPoint, dx, dy)
	if not text then return end
	text:ClearAllPoints()
	pcall(text.SetPoint, text, p, rel, relPoint, dx, dy)
end

-- One health text: font and text height every time (ApplyFrameOptions put Blizzard's back), the rest when lasting.
local function StyleHealthText(text, L, lasting)
	if not text then return end
	pcall(Style.ApplyFont, text, L.textFont, L.textSize, L.textFlags)
	pcall(text.SetTextHeight, text, L.textSize)
	if not lasting then return end
	SetSmooth(text, not TextSetting("crispText"))
	-- the same rectangle height and middle justification for all three, so the amount, the separator and
	-- the percent sit on one line (Blizzard's Left/RightText rectangles differ; the amount rode high, 2026-09-24)
	if L.textSize then pcall(text.SetHeight, text, L.textSize + 4) end
	pcall(text.SetJustifyV, text, "MIDDLE")
end

-- Name width (db.nameWidth, % of the bar's width, 100 = Blizzard's): the name's right edge moves out by the extra,
-- so a long name is cut later - or never - when the room is there. Not while the name ends before a health text at the
-- bar's right end (the cut above: the name never runs under the numbers). Moved by the difference only, like the
-- offsets: reset with Blizzard's layout pass (fresh) and by the cut's own anchor.
local nameCut = setmetatable({}, { __mode = "k" })   -- unit frame -> true when this pass cut the name before a number
local widened = setmetatable({}, { __mode = "k" })   -- unit frame -> extra already on the name's right edge
local function NameWidth(frame, fresh)
	local name = frame.name
	if not name or name:IsForbidden() then return end
	if fresh or nameCut[frame] then widened[frame] = 0 end
	local cut = nameCut[frame]
	nameCut[frame] = nil
	local content = ns.PlateMetrics and ns.PlateMetrics.Get and tonumber(ns.PlateMetrics.Get().content) or 0
	local want = (cut or content <= 0) and 0 or math.floor(content * ((tonumber(TextSetting("nameWidth")) or 100) - 100) / 100 + 0.5)
	local delta = want - (widened[frame] or 0)
	if delta == 0 then return end
	for index = 1, 3 do
		local ok, point, rel, relPoint, x, y = pcall(name.GetPoint, name, index)
		if not ok or type(point) ~= "string" or issecretvalue(point) then break end
		if point:find("RIGHT", 1, true) and not issecretvalue(x) and type(x) == "number" and not issecretvalue(rel) then
			if pcall(name.SetPoint, name, point, rel, relPoint, x + delta, y) then widened[frame] = want end
			return
		end
	end
end

-- fresh: Blizzard has just laid the plate out (we are in the UpdateAnchors hook). Only then may relative changes,
-- like shifting the name, be made; a re-apply on a plate already styled must not shift it a second time.
-- Two parts, each under its page's switch (Task 21): the bar's look (style: texture, health text, bar heights) and the
-- name and level (text: fonts, sizes, crisp text, offsets, name width, the level's look). With one page off its part
-- is left to Blizzard's own pass: the fonts are not touched, and what Blizzard never resets (offsets moved by the
-- difference, smooth scaling, the level's look) is set to Blizzard's (TextSetting).
local function ApplyPlate(frame, fresh)
	if frame:IsForbidden() then return end
	local options = NamePlateSetupOptions
	local container = frame.HealthBarsContainer
	local health = container and container.healthBar
	local style, text = StyleActive(), TextActive()

	-- The bar's shape (rounded ends) is the alpha of Blizzard's fill atlas, so a flat texture of ours showed square
	-- corners over the frame art (2026-09-23). A mask made from that same atlas gives our texture the same silhouette;
	-- Default removes it again, and so does a square border of ours (Border section).
	if style and health and health.barTexture then
		Style.ApplyTexture(health.barTexture, db.healthTexture)
		SetMasked(health.barTexture, health, db.healthTexture ~= BLIZZARD and not BORDERS[db.borderStyle])
	end

	-- Name and level: our font, or Blizzard's own back again ("Default"), at the size and outline asked for. In
	-- "name only" mode Blizzard restricts the name's FontString; a refused call is skipped inside ApplyFont.
	local L = Look()
	local font, flags = L.font, L.flags
	local lasting = plateStamps[frame] ~= lookGeneration -- the parts Blizzard never resets are due again
	local levelText = frame.PlayerLevelDiffFrame and frame.PlayerLevelDiffFrame.playerLevelDiffText
	-- Blizzard renders the name with SetTextHeight(healthBarFontHeight) on top of its font object: the glyphs are
	-- rasterised at the font's size and stretched to that height. A font of ours set at another size but left with
	-- Blizzard's text height was stretched the same way - blurred, and shimmering as the plate moved (2026-09-23).
	-- Font size and text height are kept equal, so the text is drawn at its own size.
	-- And Blizzard's nameplate strings carry smoothScaling: on a plate drawn at 0.8 or 1.2 the text height stays
	-- fractional (11.5 x 0.8 = 9.2 px) and the glyphs blur. Crisp text snaps the height to whole pixels instead
	-- (SetSmoothScaling(false), SimpleFontStringAPIDocumentation: "text height will not snap ... if true").
	local smooth = not TextSetting("crispText")
	if text then
		Unstyle.textsStyled[frame] = true
		local nameSize = db.nameSize > 0 and db.nameSize or options.healthBarFontHeight
		Style.ApplyNameFont(frame.name, font, nameSize, flags, true) -- every alphabet (Style.lua "Names in every alphabet")
		pcall(frame.name.SetTextHeight, frame.name, nameSize)
	end
	if lasting then SetSmooth(frame.name, smooth) end
	if levelText then
		if text then
			local levelSize = db.levelSize > 0 and db.levelSize or options.levelFontHeight
			Style.ApplyFont(levelText, font, levelSize, flags)
			pcall(levelText.SetTextHeight, levelText, levelSize)
		end
		if lasting then SetSmooth(levelText, smooth) end
	end
	local castBar = frame.CastBarsContainer and frame.CastBarsContainer.castBar
	if castBar and lasting then
		if castBar.Text then SetSmooth(castBar.Text, smooth) end
		if castBar.CastTargetNameText then SetSmooth(castBar.CastTargetNameText, smooth) end
	end

	if fresh then
		ShiftsFresh(frame)
		Unstyle.barsMoved[frame] = nil -- Blizzard has just anchored the bars itself
	end
	Shift(frame, frame.name, "nameX", "nameY")

	-- The health text: Blizzard writes it (TextStatusBar: TextString for one value, LeftText + RightText for percent
	-- and amount together); font, size, outline and place are ours. Anchors on a FontString are plain widget calls.
	if style and health then
		Unstyle.healthStyled[health] = true
		local textFont = L.textFont
		local inset, x, y = 3, db.healthTextX, db.healthTextY
		local single, percent, amount = health.TextString, health.LeftText, health.RightText
		-- With both shown Blizzard writes the percent in LeftText and the amount in RightText (TextStatusBar.lua:180).
		-- "Together" puts them side by side with a separator of ours between; "Ends" leaves one at each end.
		local separator = separators[health]
		local newSeparator = not separator
		if newSeparator then
			separator = health:CreateFontString(nil, "OVERLAY")
			separators[health] = separator
		end
		StyleHealthText(single, L, lasting)
		StyleHealthText(percent, L, lasting)
		StyleHealthText(amount, L, lasting)
		-- The separator is ours: Blizzard never resets it, so it is styled only when its look is due.
		if lasting or newSeparator then
			StyleHealthText(separator, L, true)
			separator:SetText(db.healthTextSeparator ~= "none" and db.healthTextSeparator or "")
		end
		-- Blizzard switches the health texts between outlined and plain font objects by name placement: the separator
		-- follows on every pass (review 0.70.5).
		if not textFont and single and separator then pcall(separator.SetFontObject, separator, single:GetFontObject()) end
		local position, gap = db.healthTextPosition, db.healthTextSpacing
		local point = position == "left" and "LEFT" or position == "center" and "CENTER" or "RIGHT"
		local edge = position == "left" and inset or position == "right" and -inset or 0
		At(single, point, health, point, edge + x, y)
		if percent and amount then
			local first, second = amount, percent
			if db.healthTextOrder == "percentFirst" then first, second = percent, amount end
			if position == "left" then
				At(first, "LEFT", health, "LEFT", edge + x, y)
				At(separator, "LEFT", first, "RIGHT", gap, 0)
				At(second, "LEFT", separator, "RIGHT", gap, 0)
			elseif position == "center" then
				At(separator, "CENTER", health, "CENTER", x, y)
				At(first, "RIGHT", separator, "LEFT", -gap, 0)
				At(second, "LEFT", separator, "RIGHT", gap, 0)
			else
				At(second, "RIGHT", health, "RIGHT", edge + x, y)
				At(separator, "RIGHT", second, "LEFT", -gap, 0)
				At(first, "RIGHT", separator, "LEFT", -gap, 0)
			end
			local B = ns.BlizzardCastBar
			separator:SetShown(B and B.Get("CurrentHealthPercent", "info") and B.Get("CurrentHealthValue", "info") or false)
		else
			separator:Hide()
		end
		-- The name ends before a health text at the bar's right end: a second anchor on its right, so a long name
		-- is cut with "..." by the FontString itself instead of running under the numbers (screenshot 2026-09-24).
		local B2 = ns.BlizzardCastBar
		local showPercent, showAmount = B2 and B2.Get("CurrentHealthPercent", "info"), B2 and B2.Get("CurrentHealthValue", "info")
		if frame.name and not frame.name:IsForbidden() and (showPercent or showAmount) and position == "right" then
			local nearest
			if showPercent and showAmount then
				nearest = db.healthTextOrder == "percentFirst" and percent or amount
			else
				nearest = single
			end
			if nearest then
				pcall(frame.name.SetPoint, frame.name, "RIGHT", nearest, "LEFT", -4, 0)
				nameCut[frame] = true
			end
		end
	end
	NameWidth(frame, fresh)

	-- Bar heights: Blizzard's setup heights (UpdateAnchors: HealthBarsContainer:SetHeight, castBar:SetHeight) scaled.
	if style and container and frame.CastBarsContainer then
		local f = db.plateHeight / 100
		pcall(container.SetHeight, container, options.healthBarHeight * f)
		local castBar = frame.CastBarsContainer.castBar
		if castBar then pcall(castBar.SetHeight, castBar, options.castBarHeight * f) end
		pcall(frame.CastBarsContainer.SetHeight, frame.CastBarsContainer, options.castBarHeight * f)
	end

	local level = frame.PlayerLevelDiffFrame
	if level then
		local mode = LevelMode()
		level:SetAlpha(mode == "hidden" and 0 or 1)
		Unstyle.levelHidden[level] = mode == "hidden" or nil
		-- The box's art and its target border: ApplyBorder, which runs right after this (they depend on the border too).
		-- Our X and Y on it, by the difference since the last pass (PlaceLevel).
		PlaceLevel(level)
		LevelBars(frame)
	end
	plateStamps[frame] = lookGeneration
end

--------------------------------------------------------------------------------
-- Width
--
-- Blizzard tells the engine the plate's size in NamePlateDriverMixin:UpdateNamePlateSize (C_NamePlate.SetNamePlateSize,
-- Blizzard_NamePlates.lua:635) from the nameplate size setting; the bars stretch with it (the cast bar hangs off
-- the unit frame's edges, the health bar off the cast bar). This runs after that and scales the width, so the bars
-- get longer without the size setting's taller bars. Out of combat only, like Blizzard's own call.
--------------------------------------------------------------------------------

local widthBase -- { width, height } as Blizzard last set them
local applyingWidth
local shown = { w = 1, h = 1 } -- the factors the plates have right now (the tween moves them)
local widthTween -- the running tween's id, so a newer value cancels an older one mid-way

local function SetSize(wf, hf)
	applyingWidth = true
	pcall(C_NamePlate.SetNamePlateSize, widthBase.width * wf, widthBase.height * hf)
	applyingWidth = false
	shown.w, shown.h = wf, hf
	if ns.PlateMetrics and ns.PlateMetrics.SizeChanged then ns.PlateMetrics.SizeChanged() end -- plates are measured afresh
end

-- A changed width or height eases over to its new value (0.3 s) instead of jumping, on the plates and in the
-- preview strip alike; Blizzard's own call at login or a size change lands at once.
-- The factors the settings want: the page's Width and Height while it is on, Blizzard's own (1) while it is off.
local function WantedSize()
	local on = StyleActive()
	return on and db.plateWidth / 100 or 1, on and db.plateHeight / 100 or 1
end

-- Whether the plates carry that size (a change made in combat waits for its end, a tween for its last step).
local function SizeHeld()
	local wf, hf = WantedSize()
	return math.abs(wf - shown.w) < 0.001 and math.abs(hf - shown.h) < 0.001
end

local UpdateEvents -- below (Module): every event set of this file registered by the settings

local function ApplyWidth(animate)
	if not widthBase or not C_NamePlate.SetNamePlateSize or InCombatLockdown() or applyingWidth then return end
	local wf, hf = WantedSize()
	if not animate or not ns.Motion or (math.abs(wf - shown.w) < 0.001 and math.abs(hf - shown.h) < 0.001) then
		widthTween = nil
		SetSize(wf, hf)
		return
	end
	local fromW, fromH = shown.w, shown.h
	local id = {}
	widthTween = id
	ns.Motion.Tween(0.3, 0, function(p)
		if widthTween ~= id or InCombatLockdown() then return end
		SetSize(fromW + (wf - fromW) * p, fromH + (hf - fromH) * p)
		if p > 0 and A.RefreshPreviews then A.RefreshPreviews() end
		if p >= 1 then UpdateEvents() end -- Blizzard's size reached after the page went off: nothing left to follow
	end)
end

-- Blizzard's size, read the way its driver reads it, one frame after anything that makes it set the size again. Until
-- 0.87.7 this was a hooksecurefunc on NamePlateDriverFrame.UpdateNamePlateSize; with it in place every CVar change
-- ended in Blizzard_NamePlates.lua:611 "attempt to call a nil value" on build 70291 (reports 2026-10-10: 229 with
-- SpookieUI, none without). Nothing of the driver frame is written or hooked now.
local function ReadBlizzardSize()
	local driver = NamePlateDriverFrame
	if type(driver) ~= "table" or type(driver.GetNamePlateWidth) ~= "function" or type(driver.GetNamePlateScale) ~= "function" then return end
	local registry, constants = CVarCallbackRegistry, NamePlateConstants
	if not (registry and registry.GetCVarNumberOrDefault and constants and constants.STYLE_CVAR) then return end
	local okS, style = pcall(registry.GetCVarNumberOrDefault, registry, constants.STYLE_CVAR)
	if not okS then return end
	local okC, scale = pcall(driver.GetNamePlateScale, driver, style)
	if not okC then return end
	local okW, width = pcall(driver.GetNamePlateWidth, driver, style, scale)
	local okH, height = pcall(driver.GetNamePlateHeight, driver, style, scale)
	if okW and okH and type(width) == "number" and type(height) == "number" then widthBase = { width = width, height = height } end
end

-- Registered only while our size is wanted or still on the plates (UpdateEvents below): the page on with a Width or
-- Height other than 100, or turned off in combat with Blizzard's size not yet given back (PLAYER_REGEN_ENABLED gives it back).
local SIZE_EVENTS = { "CVAR_UPDATE", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }
local sizeEvents = CreateFrame("Frame")
local sizeQueued = false
sizeEvents:SetScript("OnEvent", function()
	if sizeQueued then return end
	sizeQueued = true
	C_Timer.After(0, Guard(function()
		sizeQueued = false
		local before = widthBase
		ReadBlizzardSize()
		-- Blizzard's own call put its size back only when its size changed; the camera's CVars and the like change nothing.
		local now = C_NamePlate.GetNamePlateSize and { pcall(C_NamePlate.GetNamePlateSize) }
		local drawn = now and now[1] and now[2]
		local want = widthBase and shown and widthBase.width * shown.w
		if before ~= widthBase and (not before or before.width ~= widthBase.width or before.height ~= widthBase.height)
			or (type(drawn) == "number" and want and math.abs(drawn - want) > 0.5) or not SizeHeld() then
			ApplyWidth() -- not SizeHeld: a change made in combat, applied at its end
		end
		UpdateEvents() -- our size given back after the page went off: nothing left to follow
	end))
end)

--------------------------------------------------------------------------------
-- Elite and rare: a small dragon left of the health bar (the "Small icon" choice; "Dragon around the level" below)
--
-- Blizzard's plates carry a ClassificationFrame with exactly this. Up to build 70450 Forever switched it off in
-- Camelot/Blizzard_NamePlateFrameOptionsOverrides.lua (showClassificationIndicator = false); from 70755 that line is
-- gone and Options > Nameplates shows a "Rarity icon" checkbox, so Blizzard's icon shows only when the player ticks
-- it (nameplateInfoDisplay cvar's rarity bit, off by default) - then both icons show. Its options table is Blizzard's
-- to write, not ours, so
-- a texture of our own goes where Blizzard's would sit: right of the plate's left edge, where UpdateAnchors puts the
-- raid target icon. UnitClassification is a plain string in combat (live dump 2026-09-22).
--------------------------------------------------------------------------------

-- The section is a block (0.99.87): its own locals stop counting against Lua's 200 per file when it ends. These are
-- the names the rest of the file uses, set inside.
local dragons, RING_WIDTH, RING_X, ringDragons, EliteMarker, Decoration, ApplyDragon, previewDecor
do
	local DRAGONS = { -- classic convention: gold for elites, silver for rares
		elite = "nameplates-icon-elite-gold", worldboss = "nameplates-icon-elite-gold",
		rare = "nameplates-icon-elite-silver", rareelite = "nameplates-icon-elite-silver",
	}
	local ELITE_ATLAS = {} -- the atlases above as a set: the icon that takes the elite icon's X / Y
	for _, atlas in pairs(DRAGONS) do ELITE_ATLAS[atlas] = true end
	dragons = setmetatable({}, { __mode = "k" }) -- unit frame -> our texture

	-- The player's offset for the elite marks (eliteRingX, eliteRingY, eliteIconX, eliteIconY), 0 before it is set;
	-- 0 while the Health bar page is off (nothing of ours is drawn then anyway).
	function A.EliteOffset(key)
		local value = StyleActive() and db and db[key]
		-- a plain finite number, negative too (PlainNumber is for sizes: above 0 only)
		if type(value) ~= "number" or issecretvalue(value) or value ~= value or math.abs(value) == math.huge then return 0 end
		return value
	end

	-- Dragon size as a factor (eliteRingSize, a percent; 1 before it is set).
	function A.RingScale()
		local value = StyleActive() and db and db.eliteRingSize
		return PlainNumber(value) and value / 100 or 1
	end

	-- Players get their faction in the dragon's place instead (0.14.67): Blizzard's own crisp atlases, in a few styles;
	-- each style lists its atlases per faction in order of preference, and C_Texture.GetAtlasInfo picks the first the
	-- client has. UnitIsPlayer and UnitFactionGroup are plain in combat (Camelot's CheckFaction reads them the same way).
	local FACTION_STYLES = {
		crest = { Horde = { "charactercreate-icon-horde" }, Alliance = { "charactercreate-icon-alliance" } },
		badge = { Horde = { "UI-HUD-UnitFrame-SmallCircle-Horde" }, Alliance = { "UI-HUD-UnitFrame-SmallCircle-Alliance" } },
		banner = { Horde = { "UI-HUD-UnitFrame-Player-PVP-HordeIcon" }, Alliance = { "UI-HUD-UnitFrame-Player-PVP-AllianceIcon" } },
		symbol = { Horde = { "HordeSymbol" }, Alliance = { "AllianceSymbol" } },
	}
	local FACTION_FALLBACK = { "crest", "badge", "symbol", "banner" }

	-- The client's atlases do not change in a session: the first one found per style and faction is kept (false: none),
	-- so a hostile player's plate asks GetAtlasInfo once per style, not on every plate (audit Low).
	local factionFound = { Horde = {}, Alliance = {} }
	local function StyleAtlas(style, faction)
		local known = factionFound[faction][style]
		if known == nil then
			known = false
			for _, name in ipairs(FACTION_STYLES[style][faction]) do
				local ok, info = pcall(C_Texture.GetAtlasInfo, name)
				if ok and info then known = name break end
			end
			factionFound[faction][style] = known
		end
		return known
	end

	local function FactionAtlas(faction)
		if faction ~= "Horde" and faction ~= "Alliance" then return end
		local first = FACTION_STYLES[db.factionStyle] and db.factionStyle or "crest"
		local atlas = StyleAtlas(first, faction)
		if atlas then return atlas end
		for _, style in ipairs(FACTION_FALLBACK) do
			if style ~= first then
				atlas = StyleAtlas(style, faction)
				if atlas then return atlas end
			end
		end
	end

	--------------------------------------------------------------------------------
	-- The dragon around the level (docs/research/betterblizzplates-study.md section 1A; the user's screenshot of
	-- BetterBlizzPlates' "...", our own build): the Shadowlands adventure-table ring
	-- "Adventures-Ring-Gold-Dragon", stretched to 38 x (health bar height + 26) and centred on Blizzard's level frame at
	-- (+1, -1). Its centre is hollow, so the level number (box or bare number) shows through.
	--   * On a frame of ours, a child of PlayerLevelDiffFrame one level above it: it hides, fades and scales with the
	--     level, and Blizzard's frame is only an anchor - never moved, re-parented or written on (0.87.18).
	--   * elite and worldboss gold; rare desaturated (silver); rareelite silver with a small star at the top
	--     (UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Star, Blizzard's own rare-elite star on Forever's
	--     ClassificationFrame, when the client has it; else no star); everything else nothing.
	--   * The client's atlas table is asked once (C_Texture.GetAtlasInfo): without the ring, and with the level hidden
	--     (nothing to go around), the small icon left of the bar stands in.
	--   * Drawn on NAME_PLATE_UNIT_ADDED, UNIT_CLASSIFICATION_CHANGED, every layout pass (the bar's height follows the
	--     nameplate size and our Height) and every settings change; events only, nothing per frame.
	--   * Its own size and place (2026-11-15, the user: "..."): Dragon
	--     size (eliteRingSize, % of the 38 x (bar + 26) above, the star with it) and X / Y (eliteRingX, eliteRingY) on
	--     top of the (+1, -1). The level's X / Y move Blizzard's level frame, the number with it; the ring rides on it,
	--     so it follows the number wherever it is put and the ring's own X / Y move only the ring. The number is
	--     centred in the level frame (its FontString has no anchors of its own: all points on the frame), so the ring
	--     stays centred on the number at any level size; the player's screenshot (size 12, X -7) had the hollow within
	--     a pixel of the number, the ring's left jaws on the bar's end because it could only move with the number.
	--   * The small icon takes its own X / Y (eliteIconX, eliteIconY) the same way; a faction emblem keeps its place.
	--------------------------------------------------------------------------------

	local RING_ATLAS = "Adventures-Ring-Gold-Dragon"
	local STAR_ATLASES = { "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Star", "UnitFrame-Target-PortraitOn-Boss-Rare-Star" }
	local RING_PAD, RING_Y = 26, -1
	RING_WIDTH, RING_X = 38, 1
	local STAR_SIZE = 14
	ringDragons = setmetatable({}, { __mode = "k" }) -- unit frame -> { frame, art, star } of ours

	-- What the client's atlas table says, once per session (asked again only if GetAtlasInfo itself was replaced).
	local atlasCache = { lookup = nil }
	local function AtlasKnown(name)
		local lookup = C_Texture and C_Texture.GetAtlasInfo
		if atlasCache.lookup ~= lookup then atlasCache = { lookup = lookup } end
		local known = atlasCache[name]
		if known == nil then
			local ok, info = false, nil
			if lookup then ok, info = pcall(lookup, name) end
			known = (ok and type(info) == "table") and true or false
			atlasCache[name] = known
		end
		return known
	end

	local function StarAtlas()
		for _, name in ipairs(STAR_ATLASES) do
			if AtlasKnown(name) then return name end
		end
	end

	function EliteMarker()
		local marker = db and db.eliteMarker
		if marker == "off" or marker == "icon" or marker == "dragon" then return marker end
		return "dragon"
	end

	-- What a plate gets, from the settings and what the unit is: a player's faction emblem left of the bar (hostile: can
	-- be attacked), or for an NPC the small icon left of the bar or the dragon around the level. Returns the icon's
	-- atlas and size, and as third value the classification when the dragon around the level is wanted.
	function Decoration(isPlayer, faction, hostile, classification)
		if not StyleActive() then return end
		if isPlayer then
			local mode = db.factionIcon or "enemies"
			if mode == "all" or (mode == "enemies" and hostile) then return FactionAtlas(faction), db.factionSize end
			return
		end
		local marker = EliteMarker()
		if marker == "off" or not DRAGONS[classification] then return end
		if marker == "dragon" and LevelMode() ~= "hidden" and AtlasKnown(RING_ATLAS) then return nil, nil, classification end
		return DRAGONS[classification], db.dragonSize
	end

	local function PlaceDecoration(frame, atlas, size)
		local dragon = dragons[frame]
		if not atlas then
			if dragon then dragon:Hide() end
			return
		end
		if not dragon then
			dragon = frame:CreateTexture(nil, "OVERLAY")
			dragons[frame] = dragon
		end
		dragon:SetAtlas(atlas)
		dragon:SetSize(size, size)
		dragon:ClearAllPoints()
		-- the elite and rare icon takes the player's X / Y; a faction emblem in the same place does not
		local x, y = 0, 0
		if ELITE_ATLAS[atlas] then x, y = A.EliteOffset("eliteIconX"), A.EliteOffset("eliteIconY") end
		if pcall(dragon.SetPoint, dragon, "RIGHT", frame.HealthBarsContainer, "LEFT", -2 + x, y) then dragon:Show() else dragon:Hide() end
	end

	-- The health bar's height as our layout sets it (ApplyPlate: Blizzard's setup height times Height), from Blizzard's
	-- options table - never the bar's own geometry, which can be secret.
	local function BarHeight()
		local options = NamePlateSetupOptions
		local height = type(options) == "table" and options.healthBarHeight
		if not PlainNumber(height) then height = 10 end
		local factor = (StyleActive() and PlainNumber(db.plateHeight)) and db.plateHeight / 100 or 1
		return height * factor
	end

	-- The dragon around the level for a classification (nil: none). Returns whether it is drawn; false sends the caller
	-- to the small icon (no level frame on this plate, or no anchor to it).
	local function PlaceRingDragon(frame, classification)
		local d = ringDragons[frame]
		local level = frame.PlayerLevelDiffFrame
		if not classification or not level then
			if d then d.frame:Hide() end
			return false
		end
		if not d then
			local holder = CreateFrame("Frame", nil, level)
			local art = holder:CreateTexture(nil, "ARTWORK")
			art:SetAllPoints(holder)
			local star = holder:CreateTexture(nil, "OVERLAY")
			star:Hide()
			d = { frame = holder, art = art, star = star }
			ringDragons[frame] = d
		end
		-- one level above Blizzard's level frame (its number is on it): read each time, Blizzard may change it
		local okLevel, frameLevel = pcall(level.GetFrameLevel, level)
		if okLevel and type(frameLevel) == "number" and not issecretvalue(frameLevel) then pcall(d.frame.SetFrameLevel, d.frame, frameLevel + 1) end
		local scale = A.RingScale()
		d.frame:SetSize(RING_WIDTH * scale, (BarHeight() + RING_PAD) * scale)
		d.frame:ClearAllPoints()
		if not pcall(d.frame.SetPoint, d.frame, "CENTER", level, "CENTER", RING_X + A.EliteOffset("eliteRingX"), RING_Y + A.EliteOffset("eliteRingY")) then
			d.frame:Hide()
			return false
		end
		d.art:SetAtlas(RING_ATLAS, false)
		d.art:SetDesaturated(classification == "rare" or classification == "rareelite")
		d.classification = classification
		local star = classification == "rareelite" and StarAtlas()
		if star then
			d.star:SetAtlas(star, false)
			d.star:SetSize(STAR_SIZE * scale, STAR_SIZE * scale)
			d.star:ClearAllPoints()
			d.star:SetPoint("CENTER", d.frame, "TOP", 0, -4 * scale)
			d.star:Show()
		else
			d.star:Hide()
		end
		d.frame:Show()
		return true
	end

	local function Decorate(frame, atlas, size, ringClass)
		if ringClass and not PlaceRingDragon(frame, ringClass) then
			atlas, size = DRAGONS[ringClass], db.dragonSize -- no level frame to go around: the small icon
			ringClass = nil
		elseif not ringClass then
			PlaceRingDragon(frame, nil)
		end
		PlaceDecoration(frame, atlas, size)
	end

	function ApplyDragon(frame)
		if frame:IsForbidden() then return end
		local unit = frame.unit
		local atlas, size, ringClass
		if type(unit) == "string" and UnitExists(unit) then
			local isPlayer = UnitIsPlayer(unit)
			atlas, size, ringClass = Decoration(isPlayer, isPlayer and UnitFactionGroup(unit), isPlayer and UnitCanAttack("player", unit),
				not isPlayer and UnitClassification(unit))
		end
		Decorate(frame, atlas, size, ringClass)
	end

	-- For the harness: the dragon around the level on a plate (nil before the first one), and the small icon.
	function A.DragonFor(frame)
		return ringDragons[frame], dragons[frame]
	end

	-- For the options panel's preview plates (frames of ours from the template, with no unit): the same emblem or dragon,
	-- drawn from the settings and a description instead of a unit. Kept per plate, so the preview's next layout pass
	-- (A.LayoutPreview) draws it again at the new bar height.
	-- info: { player = true, faction = "Horde" | "Alliance", hostile = bool }  or  { classification = "elite" | "rare" | ... }
	previewDecor = setmetatable({}, { __mode = "k" }) -- preview unit frame -> its info
	function A.DecoratePreview(frame, info)
		previewDecor[frame] = info
		Decorate(frame, Decoration(info.player, info.faction, info.hostile, info.classification))
	end
end

--------------------------------------------------------------------------------
-- Bar colour (study section 1, phase 1 item 3): Blizzard's own, by reaction (hostile red, neutral yellow, friendly
-- green: the client's FACTION_BAR_COLORS), or by reaction with class colours for players.
--
-- Painted with the health bar's SetStatusBarColor (a widget method) when a plate is handed out and on every settings
-- change. Blizzard paints the bar again in CompactUnitFrame_UpdateHealthColor (faction change, threat, the plate's
-- own updates); ours goes back on right after it from a post-hook on that GLOBAL function (the rulebook allows
-- globals; no Blizzard mixin method is hooked), installed the first time a colour of ours is chosen. Blizzard keeps
-- its grey for tapped and dead units, and its threat colour while the nameplate threat display's bar colour is on
-- and the unit has threat on you. A player's class is identity data: read only when
-- C_Secrets.ShouldUnitIdentityBeSecret says it is plain, else the reaction colour.
--------------------------------------------------------------------------------

local REACTION_FALLBACK = { -- classic FACTION_BAR_COLORS, should the client's table be missing
	{ 0.8, 0.3, 0.22 }, { 0.8, 0.3, 0.22 }, { 0.75, 0.27, 0 }, { 0.9, 0.7, 0 },
	{ 0, 0.6, 0.1 }, { 0, 0.6, 0.1 }, { 0, 0.6, 0.1 }, { 0, 0.6, 0.1 },
}
local barColored = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its bar carries a colour of ours

local function BarColorMode()
	local mode = StyleActive() and db.barColor
	if mode == "reaction" or mode == "class" then return mode end
end

local function Truthy(value) -- a secret counts as "yes": Blizzard's colour is kept
	return issecretvalue(value) or value and true or false
end

local function IdentityPlain(unit)
	local secrets = C_Secrets
	if not (secrets and secrets.ShouldUnitIdentityBeSecret) then return true end
	local ok, secret = pcall(secrets.ShouldUnitIdentityBeSecret, unit)
	return ok and not Truthy(secret)
end

local function ReactionColor(reaction)
	if type(reaction) ~= "number" or issecretvalue(reaction) then return end
	local c = type(FACTION_BAR_COLORS) == "table" and FACTION_BAR_COLORS[reaction]
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b end
	c = REACTION_FALLBACK[reaction]
	if c then return c[1], c[2], c[3] end
end

-- The colour of ours for a plate, or nothing (Blizzard's stays).
local function BarColorFor(frame)
	local mode = BarColorMode()
	if not mode then return end
	local unit = frame.unit
	if type(unit) ~= "string" or not UnitExists(unit) then return end
	if Truthy(UnitIsTapDenied and UnitIsTapDenied(unit)) or Truthy(UnitIsDead and UnitIsDead(unit)) then return end
	local okThreat, threatColor = pcall(function() return frame.displayThreatHealthBarColor end)
	if okThreat and Truthy(threatColor) and UnitThreatSituation then
		local ok, status = pcall(UnitThreatSituation, "player", unit)
		if not ok or issecretvalue(status) or (type(status) == "number" and status > 0) then return end
	end
	if mode == "class" then
		local isPlayer = UnitIsPlayer(unit)
		if Truthy(isPlayer) then
			if issecretvalue(isPlayer) or not IdentityPlain(unit) then return end
			local ok, token = pcall(UnitClassBase, unit)
			if ok and type(token) == "string" and not issecretvalue(token) and ns.ClassColor then
				local r, g, b = ns.ClassColor(token)
				if r then return r, g, b end
			end
		end
	end
	local ok, reaction = pcall(UnitReaction, unit, "player")
	if ok then return ReactionColor(reaction) end
end

local function ApplyBarColor(frame)
	if frame:IsForbidden() then return end
	local health = frame.HealthBarsContainer and frame.HealthBarsContainer.healthBar
	if not health then return end
	local r, g, b = BarColorFor(frame)
	if r then
		pcall(health.SetStatusBarColor, health, r, g, b)
		barColored[frame] = true
	elseif barColored[frame] then
		-- ours off again: Blizzard's own function paints its colour back (it compares with what the bar has)
		barColored[frame] = nil
		if type(CompactUnitFrame_UpdateHealthColor) == "function" then pcall(CompactUnitFrame_UpdateHealthColor, frame) end
	end
end

local barColorHooked = false
local GuardedBarColor = Guard(ApplyBarColor)
local function HookBarColor()
	if barColorHooked or not BarColorMode() or type(CompactUnitFrame_UpdateHealthColor) ~= "function" then return end
	barColorHooked = true
	ns.Features.Hooked({ "plateStyle" }, function() return BarColorMode() ~= nil end)
	hooksecurefunc("CompactUnitFrame_UpdateHealthColor", function(frame)
		-- every compact unit frame passes here (raid frames too): only nameplates, only while a colour of ours is on
		if not BarColorMode() or type(frame) ~= "table" then return end
		local unit = frame.unit
		if type(unit) ~= "string" or not unit:find("^nameplate") then return end
		GuardedBarColor(frame)
	end)
end

--------------------------------------------------------------------------------
-- The cast bar's fill
--------------------------------------------------------------------------------

-- The cast bar's settings live with the Cast bar page.
local function CastSettings()
	return ns.GetDB("castTimer")
end

-- The bar's background (Blizzard's ui-castingbar-background atlas), tinted and faded by the Cast bar page's settings;
-- white at full opacity is Blizzard's own look.
local function ApplyCastBackground(bar, cast)
	local background = bar.Background
	if not background then return end
	pcall(Style.ApplyTexture, background, cast.castBackgroundTexture) -- "Default" puts Blizzard's atlas back
	local colour = cast.castBackground or { 1, 1, 1 }
	pcall(background.SetVertexColor, background, colour[1], colour[2], colour[3])
	pcall(background.SetAlpha, background, (cast.castBackgroundOpacity or 100) / 100)
end

-- Whether the cast bar settings are Blizzard's look: then a bar we never styled is left alone, and while no bar is
-- styled the cast events queue nothing at all (FlushCasts below). A bar we styled once is put back by the full pass.
local function CastAtDefaults(cast)
	if cast.castTexture ~= BLIZZARD or cast.castBackgroundTexture ~= BLIZZARD then return false end
	if (cast.castBackgroundOpacity or 100) ~= 100 then return false end
	local colour = cast.castBackground
	return not colour or (colour[1] == 1 and colour[2] == 1 and colour[3] == 1)
end
local castStyled = setmetatable({}, { __mode = "k" }) -- cast bar -> true once we set anything on it

local function ApplyCastFill(bar, isFull)
	local cast = CastSettings()
	if not cast then return end
	if not castStyled[bar] then
		if CastAtDefaults(cast) then return end
		if bar:IsForbidden() then return end
		castStyled[bar] = true
	elseif bar:IsForbidden() then
		return
	end
	ApplyCastBackground(bar, cast)
	-- Blizzard has just set its own fill (a different atlas per state), so "Default" means: leave it, colour white.
	local castTexture = Style.OwnMedia(cast.castTexture, BLIZZARD) -- another addon's while it is off: Blizzard's
	if castTexture == BLIZZARD then bar:SetStatusBarColor(1, 1, 1) return end
	bar:SetStatusBarTexture(castTexture)
	local color = isFull and cast.castDoneColor or cast.castColor
	bar:SetStatusBarColor(color[1], color[2], color[3])
end

-- The two colour objects for EvaluateColorFromBoolean, made again only when the colours change (audit M2: two
-- CreateColor per cast, each a copy of ColorMixin).
local castColors = { sr = false }
local function CastColors(cast)
	local s, n, c = cast.castShieldColor, cast.castColor, castColors
	if c.sr ~= s[1] or c.sg ~= s[2] or c.sb ~= s[3] or c.nr ~= n[1] or c.ng ~= n[2] or c.nb ~= n[3] then
		c.sr, c.sg, c.sb, c.nr, c.ng, c.nb = s[1], s[2], s[3], n[1], n[2], n[3]
		c.shielded = CreateColor(s[1], s[2], s[3], 1)
		c.normal = CreateColor(n[1], n[2], n[3], 1)
	end
	return c.shielded, c.normal
end

-- From the cast timer, which sees the cast events. notInterruptible may be a secret boolean.
function A.OnCastStart(bar, notInterruptible)
	local cast = CastSettings()
	if not cast or cast.castTexture == BLIZZARD or type(notInterruptible) == "nil" then return end
	if not (C_CurveUtil and C_CurveUtil.EvaluateColorFromBoolean) then return end
	local shielded, normal = CastColors(cast)
	local color = C_CurveUtil.EvaluateColorFromBoolean(notInterruptible, shielded, normal)
	bar:SetStatusBarColor(color:GetRGB())
end

function A.OnCastInterrupted(bar)
	local cast = CastSettings()
	if not cast or cast.castTexture == BLIZZARD then return end
	local color = cast.castInterruptedColor
	bar:SetStatusBarColor(color[1], color[2], color[3])
end

--------------------------------------------------------------------------------
-- Target arrows: one at each end of your target's health bar, pointing in
--
-- Textures of ours on the plate's unit frame, anchored to HealthBarsContainer (never to a bar whose rectangle may
-- be secret). Which plate is the target: UnitIsUnit(plate unit, "target"), which is secret on restricted maps: then
-- the arrows are shown and their alpha set from the secret boolean (SetAlphaFromBoolean, as ApplyTarget's glow), never
-- tested in Lua (0.80.0, the taint audit). Atlases are tried in order and checked with C_Texture.GetAtlasInfo; without
-- any, the arrows are "»" and "«" in the plate's font.
--------------------------------------------------------------------------------

local ARROW_ATLASES = { left = { "NPE_ArrowRight", "common-icon-forwardarrow" }, right = { "NPE_ArrowLeft", "common-icon-backarrow" } }
local arrows = setmetatable({}, { __mode = "k" }) -- unit frame -> { left, right }

local function ArrowAtlas(side)
	for _, name in ipairs(ARROW_ATLASES[side]) do
		local ok, info = pcall(C_Texture.GetAtlasInfo, name)
		if ok and info then return name end
	end
end

local function MakeArrow(frame, side)
	local atlas = ArrowAtlas(side)
	local arrow
	if atlas then
		arrow = frame:CreateTexture(nil, "OVERLAY")
		arrow:SetAtlas(atlas)
	else
		arrow = frame:CreateFontString(nil, "OVERLAY")
		Style.SetFont(arrow, Style.GAME_FONT, 14, "OUTLINE")
		arrow:SetText(side == "left" and "»" or "«")
	end
	return arrow
end

local function PlaceArrows(frame, isTarget)
	local pair = arrows[frame]
	local secret = issecretvalue(isTarget)
	local wanted = StyleActive() and db.targetArrows and (secret or isTarget)
	if not wanted then
		if pair then pair.left:Hide() pair.right:Hide() end
		return
	end
	if not pair then
		pair = { left = MakeArrow(frame, "left"), right = MakeArrow(frame, "right") }
		arrows[frame] = pair
	end
	local container = frame.HealthBarsContainer
	if not container then return end
	local size, gap = db.arrowSize, db.arrowGap
	for side, arrow in pairs(pair) do
		if arrow.SetAtlas then arrow:SetSize(size, size) end
		arrow:ClearAllPoints()
		local ok
		if side == "left" then ok = pcall(arrow.SetPoint, arrow, "RIGHT", container, "LEFT", -gap, 0)
		else ok = pcall(arrow.SetPoint, arrow, "LEFT", container, "RIGHT", gap, 0) end
		if not ok then
			arrow:Hide()
		elseif secret then
			if arrow.SetAlphaFromBoolean then
				arrow:Show()
				arrow:SetAlphaFromBoolean(isTarget, 1, 0)
			else
				arrow:Hide() -- no way to show it on the target alone
			end
		else
			arrow:SetAlpha(1)
			arrow:Show()
		end
	end
end

local function ApplyArrows(frame)
	if frame:IsForbidden() then return end
	local unit = frame.unit
	PlaceArrows(frame, type(unit) == "string" and UnitExists(unit) and UnitIsUnit(unit, "target"))
end

-- A preview plate (ours, no unit) drawn as the target or not.
function A.ArrowsPreview(frame, isTarget)
	PlaceArrows(frame, isTarget)
end

-- Room our decorations take beyond the ends of a preview plate's bars, in the plate's own units (before its scale):
-- the emblem or dragon left of the bar (PlaceDecoration: its size and 2 of gap), the target arrows on both sides
-- (PlaceArrows). info as for DecoratePreview, plus target = bool. For the preview's layout (CastTimerStyles.Arrange).
function A.PreviewRoom(info)
	local left, right = 0, 0
	if not StyleActive() then return left, right end
	local atlas, size, ringClass = Decoration(info.player, info.faction, info.hostile, info.classification)
	if atlas and type(size) == "number" then
		-- the elite icon moved left by its X takes that much more room (a faction emblem keeps its place)
		local x = info.player and 0 or A.EliteOffset("eliteIconX")
		left = math.max(0, size + 2 - x)
	end
	-- the ring past the level box (28 wide at scale 1), at the Dragon size and moved by its X
	if ringClass then right = math.max(0, (RING_WIDTH * A.RingScale() - 28) / 2 + RING_X + A.EliteOffset("eliteRingX")) end
	if info.target and db.targetArrows then
		local arrow = (db.arrowSize or 0) + (db.arrowGap or 0)
		left, right = math.max(left, arrow), math.max(right, arrow)
	end
	return left, right
end

-- Target and focus changes (0.80.0 audit H5): no event of ours and no loop over every plate. Blizzard re-runs
-- UpdateSelectionBorder only on the plates whose target or focus state changed (NamePlateUnitFrameMixin:UpdateIsTarget
-- / UpdateIsFocus return early otherwise, Blizzard_NamePlateUnitFrame.lua:399-434; the health bar's SetIsTarget /
-- SetIsFocus call it, Blizzard_NamePlateHealthBar.lua:142-157), so the old and the new plate get their arrows and glow
-- from that hook (AfterSelection below), in combat too. With the page off nothing of ours is on a plate (touched).
local function AfterSelection(piece)
	local frame = owners[piece]
	if not frame or not touched[frame] or piece:IsForbidden() then return end
	AfterSelectionBorder(piece)
	if not piece.bgTexture then return end -- the level box: its glow is drawn with the health bar's (ApplyTarget)
	ApplyTarget(frame)
	ApplyArrows(frame)
end

--------------------------------------------------------------------------------
-- Hooks: installed now, before any nameplate frame exists
--------------------------------------------------------------------------------

-- Each piece guarded on its own (an error in one leaves the others running), built once.
local GuardedPlate, GuardedBorder, GuardedDragon, GuardedArrows = Guard(ApplyPlate), Guard(ApplyBorder), Guard(ApplyDragon), Guard(ApplyArrows)
local GuardedTarget = Guard(ApplyTarget)
-- Blizzard has just laid the plate out (SetUnit: ApplyFrameOptions, then OnUnitSet). Until 0.87.9 this ran from a
-- hooksecurefunc on NamePlateUnitFrameMixin.UpdateAnchors; on build 70291 Blizzard's own self:UpdateAnchors() then
-- found nil (Blizzard_NamePlateUnitFrame.lua:246, report 2026-10-10; rulebook "hooksecurefunc on a Blizzard manager").
local GuardedOwnLayout = Guard(function(frame)
	if PassOn() then ApplyPlate(frame, true) end
	ApplyBorder(frame)
end)
-- the dragon around the level follows the bar's height; a preview plate (no unit) keeps the one it was given
local GuardedLayoutDragon = Guard(function(frame)
	local info = previewDecor[frame]
	if info then A.DecoratePreview(frame, info) else ApplyDragon(frame) end
end)
-- Each piece under a guard of its own, Friendly plates' name and name-only look last (Friendly.lua): an error in one
-- must not leave a new plate without its dragon or its name off-centre. A plate handed out (handOut) leaves Friendly
-- plates out: its own plate bus consumer (order 60) decorates it after this one, once (Task 10; it ran twice per plate
-- with this page on, performance audit #4).
-- What the layout passes cost (/spookie probe friendly): passes, total and worst ms since the last /reload.
local clock = debugprofilestop
local passCount, passTotal, passWorst = 0, 0, 0
function A.PassCost() return passCount, passTotal, passWorst end
-- One plate's name and health text laid out again without Blizzard's pass: Friendly plates give a name back to the
-- plate's own place when an NPC's bar comes back on an event (Friendly.lua CentreName) - the cut before the numbers too.
function A.RelayoutText(frame)
	if PassOn() then GuardedPlate(frame, false) end
end
local function GuardedLayout(frame, handOut)
	local start = clock and clock()
	GuardedOwnLayout(frame)
	GuardedLayoutDragon(frame)
	if not handOut and ns.PlateFriendly and ns.PlateFriendly.AfterLayout then ns.PlateFriendly.AfterLayout(frame) end
	if start then
		local spent = clock() - start
		passCount, passTotal = passCount + 1, passTotal + spent
		if spent > passWorst then passWorst = spent end
	end
end

-- The options panel's preview plates (CastTimerStyles: frames of ours from Blizzard's template, no unit) are laid out
-- by their own ApplyFrameOptions call, and get our look from here right after it. Until 0.87.9 the UpdateAnchors hook
-- did this for them as for every plate; with the hook gone nothing did, and the previews showed Blizzard's level box,
-- target frame, font and text size while the plates in the world carried the settings (report 2026-10-11, "are you
-- looking at my preview?").
function A.LayoutPreview(frame)
	GuardedLayout(frame)
end

-- A plate handed out: one pass for the layout, the arrows, the dragon and the glow. Until 0.87.12 these ran from
-- hooksecurefunc on NamePlateUnitFrameMixin.OnUnitSet / OnUnitCleared; on build 70291 a hook on a Blizzard mixin's Lua
-- method can make Blizzard's own call of it find nil (rulebook "hooksecurefunc on a Blizzard manager"). Now the events
-- the driver hands plates out on (NamePlateDriverMixin:OnEvent -> OnNamePlateAdded -> SetUnit -> OnUnitSet, the only
-- caller): right away when Blizzard has already set the plate up in this dispatch, else one frame later. The Settings
-- window's own preview plate (NamePlatePreviewMixin, set up without an event) keeps Blizzard's look.
local SELECTED_UNITS = { "target", "focus" }
local selectedFrames = {} -- unit frames that were the target or focus at the last pass (or were handed out as one)
local function SelectedFrame(unit)
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	local frame = ok and plate and plate.UnitFrame
	if frame and not frame:IsForbidden() then return frame end
end
-- A plate handed out while it is the target or focus (it walked into range, /reload with a target, a pooled frame
-- re-used) is lit by PlateAdded, so the next target or focus change must restyle it: record it like a restyle pass would.
local NoteSelected = Guard(function(frame)
	for _, unit in ipairs(SELECTED_UNITS) do
		if SelectedFrame(unit) == frame then selectedFrames[frame] = true end
	end
end)
local function PlateAdded(frame)
	NoteSelected(frame)
	GuardedLayout(frame, true) -- its dragon too; Friendly plates' look from its own consumer
	GuardedArrows(frame)
	GuardedTarget(frame)
	GuardedBarColor(frame)
end
local PlateRemoved = Guard(function(frame)
	selectedFrames[frame] = nil
	local pair = arrows[frame]
	if pair then pair.left:Hide() pair.right:Hide() end
	if dragons[frame] then dragons[frame]:Hide() end
	if ringDragons[frame] then ringDragons[frame].frame:Hide() end
	barColored[frame] = nil -- Blizzard paints the next unit's bar itself
	if not frame:IsForbidden() then
		local health, level = Pieces(frame)
		if health and parts[health] then DrawGlow(health, false) end
		if level and parts[level] then DrawGlow(level, false) end
	end
end)
-- A new plate's pass is wanted while the Health bar page (style, elite marker and faction emblem: StyleActive) or the
-- Name and level page (TextActive) is on. Friendly plates decorate a new plate from a bus consumer of their own (Task 10).
local function PassWanted()
	return PassOn()
end
-- The re-layout after Blizzard's option pass is wanted while the page is on, or while the Friendly plates page is,
-- whose look goes on at its end (GuardedLayout: Friendly.lua AfterLayout). 0.89.4: that page has no switch of its
-- own; one of its features on (Friendly.lua AnyOn: name only or the icons).
local function FriendlyOn()
	local friendly = ns.GetDB and ns.GetDB("plateFriendly")
	local F = ns.PlateFriendly
	return friendly and F and F.AnyOn and F.AnyOn(friendly) or false
end
local function RelayoutWanted()
	return PassWanted() or FriendlyOn()
end

-- Plates handed out and taken back come from the plate bus (PlateBus.lua; Task 9): the driver's own events, looked up
-- once there, and only while the layout pass has something to do.
ns.PlateBus.Add(MODULE_ID, {
	order = 20,
	Active = PassWanted,
	Added = PlateAdded,
	Removed = function(frame) if frame then PlateRemoved(frame) end end,
})

-- A rare turned elite (or back): only its dragon, on its own plate. Registered only while the elite marker is on.
local classEvents = CreateFrame("Frame")
classEvents:SetScript("OnEvent", function(_, _, unit)
	if type(unit) ~= "string" or not unit:find("^nameplate") or not C_NamePlate.GetNamePlateForUnit then return end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	local frame = ok and plate and not plate:IsForbidden() and plate.UnitFrame
	if frame and not frame:IsForbidden() and frame.unit == unit then GuardedDragon(frame) end
end)
-- Blizzard's option pass (UpdateNamePlateOptions: ApplyFrameOptions, so UpdateAnchors, on every plate) after one of
-- the driver's own CVars or a display change: every plate laid out afresh, one frame later. The debuff padding CVar
-- too: every plate registers UpdateAnchors for it with CVarCallbackRegistry (NamePlateUnitFrameMixin:OnUnitSet), which
-- resets the bar heights and the name's and health texts' anchors without an option pass.
local RELAYOUT_CVARS = { [NamePlateConstants and NamePlateConstants.DEBUFF_PADDING_CVAR or "nameplateDebuffPadding"] = true }
-- Registered while the page or Friendly plates is on (RelayoutWanted; UpdateEvents below).
local relayout = CreateFrame("Frame")
-- UI_SCALE_CHANGED: the rings' whole pixels are worked out from the UI's scale (see "Whole physical pixels").
local RELAYOUT_EVENTS = { "CVAR_UPDATE", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "VARIABLES_LOADED" }
local relayoutQueued = false
relayout:SetScript("OnEvent", function(_, event, name)
	if event == "CVAR_UPDATE" then
		local driver = NamePlateDriverFrame
		local watched = type(driver) == "table" and type(driver.optionCVars) == "table" and driver.optionCVars
		if not ((watched and watched[name]) or RELAYOUT_CVARS[name]) then return end
	end
	if relayoutQueued then return end
	relayoutQueued = true
	C_Timer.After(0, function()
		relayoutQueued = false
		if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
		local ok, plates = pcall(C_NamePlate.GetNamePlates)
		for _, plate in ipairs(ok and plates or {}) do
			local frame = plate.UnitFrame
			if frame and not frame:IsForbidden() then GuardedLayout(frame) end
		end
	end)
end)
-- Target and focus changes: Blizzard shows its selected borders again (NamePlateHealthBarMixin:UpdateSelectionBorder,
-- Blizzard_NamePlateHealthBar.lua:90; Camelot's NameplateLevelFrameMixin:UpdateSelectionBorder); ours follow one frame
-- later. Cast fills the same way after the cast events (Blizzard's UpdateBarFillTexture: CastingBarFrame.lua). Both
-- were hooksecurefunc on the mixins until 0.87.10; on build 70291 Blizzard's own self:UpdateBarFillTexture() then
-- found nil (CastingBarFrame.lua:581 FinishSpell, report 2026-10-10). No nameplate mixin method is hooked for these now.
-- Only the plates that were or now are the target or focus are restyled: Blizzard's selection border follows those two
-- alone (Blizzard_NamePlateUnitFrame.lua:399-434), so the soft-target changes - constant while you turn among mobs - are
-- not listened to (performance audit 2026-10-11 item 2: every plate was restyled, about 7,900 widget calls per change
-- with 20 plates, border and glow on).
local GuardedSelection = Guard(AfterSelection)
local GuardedCastFill = Guard(ApplyCastFill)
-- A preview's still cast bar (Enemy plates' shared preview, EnemyPreview.lua: a template bar of ours, no unit) filled
-- and backed as the Cast bar page sets it, as the plates' casts are after their events. full: the cast finished (its
-- Finished colour; Test mode's looping sample, TestMode.lua).
function A.CastFillPreview(bar, full) GuardedCastFill(bar, full and true or false) end
-- One plate's selection look redrawn (called through the table: docs/harness/platetarget.lua counts the calls).
function A.Reselect(frame)
	local health, level = Pieces(frame)
	if health then GuardedSelection(health) end
	if level then GuardedSelection(level) end
end
local selectionQueued = false
local function RestyleSelection()
	selectionQueued = false
	if not C_NamePlate.GetNamePlateForUnit then return end
	local now = {}
	for _, unit in ipairs(SELECTED_UNITS) do
		local frame = SelectedFrame(unit)
		if frame then now[frame] = true end
	end
	for frame in pairs(selectedFrames) do
		if not now[frame] and not frame:IsForbidden() then A.Reselect(frame) end
	end
	for frame in pairs(now) do A.Reselect(frame) end
	selectedFrames = now
end
local CAST_FULL = { UNIT_SPELLCAST_START = false, UNIT_SPELLCAST_CHANNEL_START = false, UNIT_SPELLCAST_EMPOWER_START = false,
	UNIT_SPELLCAST_DELAYED = false, UNIT_SPELLCAST_CHANNEL_UPDATE = false, UNIT_SPELLCAST_SUCCEEDED = true,
	UNIT_SPELLCAST_STOP = true, UNIT_SPELLCAST_CHANNEL_STOP = true, UNIT_SPELLCAST_EMPOWER_STOP = true,
	UNIT_SPELLCAST_FAILED = true, UNIT_SPELLCAST_INTERRUPTED = true }
-- Cast fills: the units whose cast changed this frame, flushed once next frame by one function (performance audit
-- 2026-10-11 item 5: a closure and a timer per nameplate cast event, also at the default look - 20-60 a second in a
-- pull). At Blizzard's look, with no bar of ours styled, nothing is queued at all; a bar styled before is still put
-- back by the full pass (ApplyCastFill).
local castQueue, castQueued = {}, false -- unit token -> true when a full pass is due (a cast ended)
local function FlushCasts()
	castQueued = false
	for unit, full in pairs(castQueue) do
		castQueue[unit] = nil
		local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
		local frame = ok and plate and plate.UnitFrame
		if frame and not frame:IsForbidden() then
			local bar = frame.CastBarsContainer and frame.CastBarsContainer.castBar
			if bar then GuardedCastFill(bar, full) end
		end
	end
end
A.FlushCasts = FlushCasts -- docs/harness/platecast.lua counts the passes queued
function A.ForgetCastStyled() wipe(castStyled) end -- docs/harness/platecast.lua: a clean start
-- Target and focus are registered only while a selection look of ours applies, the cast events only while the cast look
-- is not Blizzard's (UpdateEvents below).
local SELECTION_EVENTS = { "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED" }
local follow = CreateFrame("Frame")
follow:SetScript("OnEvent", function(_, event, unit)
	local full = CAST_FULL[event]
	if full ~= nil then
		if type(unit) ~= "string" or not unit:find("^nameplate") or not C_NamePlate.GetNamePlateForUnit then return end
		if not next(castStyled) then
			local cast = CastSettings()
			if not cast or CastAtDefaults(cast) then return end
		end
		castQueue[unit] = full or castQueue[unit] or false
		if not castQueued then
			castQueued = true
			C_Timer.After(0, FlushCasts)
		end
		return
	end
	if selectionQueued then return end
	selectionQueued = true
	C_Timer.After(0, RestyleSelection)
end)

-- Whether a look of ours must follow the target and the focus: a border or glow of ours, the level other than
-- Blizzard's box (Blizzard shows the box's selected border again on every change; the Name and level page's, so with
-- the Health bar page off too), or the target arrows.
local function SelectionLook()
	if LevelMode() ~= "box" then return true end
	if not StyleActive() then return false end
	return (BORDERS[db.borderStyle] ~= nil or db.glowStyle ~= "blizzard" or db.targetArrows) and true or false
end

-- Whether the cast bar's look (the Cast bar page's settings) is not Blizzard's.
local function CastLookOn()
	local cast = CastSettings()
	return cast and not CastAtDefaults(cast) or false
end

local function SetEvents(frame, list, on)
	for _, event in ipairs(list) do
		if on then pcall(frame.RegisterEvent, frame, event) else frame:UnregisterEvent(event) end
	end
end

-- Every event set of this file, registered by the settings (Task 9: nothing at all while the page, the Friendly plates
-- page and the cast look are all off). Called from Refresh, from the Cast bar page's Refresh (its look) and when our
-- size has been given back.
local sizeRegistered = false
UpdateEvents = function()
	SetEvents(relayout, RELAYOUT_EVENTS, RelayoutWanted())
	-- At Width and Height 100 the plates carry Blizzard's own size: nothing to keep, so nothing is listened to.
	local wf, hf = WantedSize()
	sizeRegistered = math.abs(wf - 1) > 0.001 or math.abs(hf - 1) > 0.001 or not SizeHeld()
	SetEvents(sizeEvents, SIZE_EVENTS, sizeRegistered)
	SetEvents(follow, SELECTION_EVENTS, SelectionLook())
	local castLook = CastLookOn()
	if not castLook and next(castStyled) then
		-- back to Blizzard's look: every bar we styled gets it back now (no cast event of ours puts it back later)
		for bar in pairs(castStyled) do
			if not bar:IsForbidden() then GuardedCastFill(bar, true) end
		end
		wipe(castStyled)
	end
	for event in pairs(CAST_FULL) do
		if castLook then pcall(follow.RegisterEvent, follow, event) else follow:UnregisterEvent(event) end
	end
	if StyleActive() and EliteMarker() ~= "off" then
		pcall(classEvents.RegisterEvent, classEvents, "UNIT_CLASSIFICATION_CHANGED")
	else
		classEvents:UnregisterEvent("UNIT_CLASSIFICATION_CHANGED")
	end
	ns.PlateBus.Update()
end
A.UpdateEvents = UpdateEvents -- CastTimer.lua (the cast look), Friendly.lua (its re-layout rides ours); docs/harness/platecast.lua
function A.RelayoutFrame() return relayout end -- docs/harness/platebus.lua

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- The cast bar's texture and colours moved to the Cast bar page (0.14.5): values saved here are carried over once.
local function MigrateCastSettings(settings)
	local cast = ns.GetDB("castTimer")
	if not cast or settings.castTexture == nil then return end
	for _, key in ipairs({ "castTexture", "castColor", "castDoneColor", "castInterruptedColor", "castShieldColor" }) do
		if settings[key] ~= nil then
			cast[key] = settings[key]
			settings[key] = nil
		end
	end
end

-- Every preview plate laid out again (Blizzard's pass, then ours: A.LayoutPreview), once per frame however many
-- settings changed in it: a slider drag or a profile switch refreshes the module many times, and each pass runs over
-- every preview plate built so far (two dozen once the nameplate pages have been opened).
local previewsQueued = false
local RunPreviews = Guard(function()
	previewsQueued = false
	for _, relayout in ipairs(ns.CastTimerStyles and ns.CastTimerStyles.previews or {}) do relayout() end
	if ns.TestMode and ns.TestMode.Restyle then ns.TestMode.Restyle() end
end)
function A.RefreshPreviews()
	if previewsQueued then return end
	previewsQueued = true
	C_Timer.After(0, RunPreviews)
end

--------------------------------------------------------------------------------
-- A page turned off: what Blizzard never sets again goes back to Blizzard's now (Task 21 review). The fonts, text
-- heights and the bars' and texts' anchors are Blizzard's own pass's on every plate it hands out (ApplyFrameOptions,
-- UpdateAnchors); the rest below is not, so a pooled frame would keep it.
--------------------------------------------------------------------------------

-- Blizzard's health texts have no size and no vertical justification in the XML (Blizzard_NamePlates.xml:137-152):
-- height 0 (sized to the text), MIDDLE, smooth scaling on.
function Unstyle.Text(text)
	if not text then return end
	pcall(text.SetHeight, text, 0)
	pcall(text.SetJustifyV, text, "MIDDLE")
	SetSmooth(text, true)
end

-- The Health bar page off: every bar we styled loses our separator and gets Blizzard's text rectangles back.
Unstyle.Health = Guard(function()
	for health in pairs(Unstyle.healthStyled) do
		Unstyle.healthStyled[health] = nil
		if not health:IsForbidden() then
			if separators[health] then separators[health]:Hide() end
			Unstyle.Text(health.TextString)
			Unstyle.Text(health.LeftText)
			Unstyle.Text(health.RightText)
		end
	end
end)

-- The Name and level page off: the plates on screen whose name and level carry our font get Blizzard's back once
-- (Style.ApplyFont with no font: the one found there before ours, as Friendly.lua does) at Blizzard's text heights
-- (ApplyFrameOptions :233, :238). A pooled frame gets them from Blizzard's pass when it is handed out.
Unstyle.Fonts = Guard(function()
	local options = NamePlateSetupOptions
	local nameHeight = type(options) == "table" and PlainNumber(options.healthBarFontHeight) and options.healthBarFontHeight
	local levelHeight = type(options) == "table" and PlainNumber(options.levelFontHeight) and options.levelFontHeight
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		local frame = not plate:IsForbidden() and plate.UnitFrame
		if frame and Unstyle.textsStyled[frame] and not frame:IsForbidden() then
			if frame.name then
				pcall(Style.ApplyNameFont, frame.name, nil, nil, nil, true)
				if nameHeight then pcall(frame.name.SetTextHeight, frame.name, nameHeight) end
			end
			local levelText = frame.PlayerLevelDiffFrame and frame.PlayerLevelDiffFrame.playerLevelDiffText
			if levelText then
				pcall(Style.ApplyFont, levelText, nil, nil, nil)
				if levelHeight then pcall(levelText.SetTextHeight, levelText, levelHeight) end
			end
		end
	end
	wipe(Unstyle.textsStyled)
end)

-- Both pages off: no pass of ours meets a plate any more. Every level frame we moved goes back by our offset (Blizzard
-- set its anchor once, in XML) and to alpha 1; every string we made crisp is smooth again; on the plates on screen
-- the name's offset and width go back and the bars get Blizzard's anchors after the Number or Hidden look
-- (Unstyle.Bars: only with a plain answer; else, and on pooled frames, at the next hand-out).
Unstyle.Levels = Guard(function()
	for level in pairs(levelMoved) do
		if not level:IsForbidden() then
			PlaceLevel(level)
			if Unstyle.levelHidden[level] then
				pcall(level.SetAlpha, level, 1)
				Unstyle.levelHidden[level] = nil
			end
		end
	end
	for text in pairs(Unstyle.crisped) do
		if not text:IsForbidden() then SetSmooth(text, true) end
	end
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		local frame = not plate:IsForbidden() and plate.UnitFrame
		if frame and not frame:IsForbidden() then
			if frame.name then Shift(frame, frame.name, "nameX", "nameY") end
			NameWidth(frame, false)
			if Unstyle.barsMoved[frame] then Unstyle.Bars(frame) end
		end
	end
end)

local function Refresh(settings)
	db = settings
	MigrateCastSettings(settings)
	-- The sliders ran to 200 before 0.14.84; a value past the new end is brought to it.
	if type(db.plateWidth) == "number" and db.plateWidth > 150 then db.plateWidth = 150 end
	if type(db.plateHeight) == "number" and db.plateHeight > 150 then db.plateHeight = 150 end
	-- "Elite dragon left of the bar" (a check) became the Classification choice: a check switched off stays off.
	if db.dragons ~= nil then
		if db.dragons == false then db.eliteMarker = "off" end
		db.dragons = nil
	end
	HookBarColor()
	-- Blizzard's size: while the size events were not registered the plates carried Blizzard's own size (ours is given
	-- back before they go), so what the engine has now is Blizzard's, however the nameplate size changed meanwhile.
	if (not widthBase or not sizeRegistered) and C_NamePlate.GetNamePlateSize then
		local okW, width, height = pcall(C_NamePlate.GetNamePlateSize)
		if okW and type(width) == "number" and not issecretvalue(width) and not issecretvalue(height) then widthBase = { width = width, height = height } end
	end
	ApplyWidth(true)
	lookGeneration = lookGeneration + 1 -- every plate's lasting parts are due again
	alphaGeneration = alphaGeneration + 1 -- and Blizzard's pieces' alphas
	if ns.CastTimer and ns.CastTimer.LayoutChanged then ns.CastTimer.LayoutChanged() end -- its line follows Crisp text
	-- Plates already on screen: what can be re-applied without Blizzard's layout pass is re-applied.
	if ns.PlateFriendly and ns.PlateFriendly.ForgetCap then ns.PlateFriendly.ForgetCap() end -- the name cap follows the width
	for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
		if not plate:IsForbidden() and plate.UnitFrame then
			if PassOn() then GuardedPlate(plate.UnitFrame, false) end
			GuardedBorder(plate.UnitFrame)
			GuardedDragon(plate.UnitFrame)
			GuardedArrows(plate.UnitFrame)
			GuardedBarColor(plate.UnitFrame)
			if ns.PlateFriendly and ns.PlateFriendly.AfterLayout then ns.PlateFriendly.AfterLayout(plate.UnitFrame, true) end
		end
	end
	-- Off: the frames in Blizzard's pool that still carry our border alphas get Blizzard's back now (or only the Name
	-- and level page's level look), since with the page off no pass of ours may meet them when they are handed out again.
	if not StyleActive() then
		for frame in pairs(touched) do GuardedBorder(frame) end
		Unstyle.Health()
	end
	if not TextActive() and next(Unstyle.textsStyled) then Unstyle.Fonts() end
	if not PassOn() then Unstyle.Levels() end
	UpdateEvents()
	-- The previews are frames of ours from Blizzard's template, so their layout pass is ours to run: they follow
	-- every change at once, including back to Blizzard's look.
	A.RefreshPreviews()
end

local function FontChoices()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = BLIZZARD, label = "Default" })
	return fonts
end

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Health bar",
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { fontOutline = "default", crispText = false, eliteMarker = "off", healthTextSeparator = "none", healthTextSpacing = 1 },
	neutral = { enabled = false, eliteMarker = "off" },
	defaults = {
		enabled = true,
		healthTexture = BLIZZARD,
		barColor = "blizzard", -- "blizzard", "reaction" or "class" (reaction, class colours for players)
		font = BLIZZARD, fontOutline = "thin", fontSharp = false, nameSize = 10, crispText = true,
		nameX = 0, nameY = 0, nameWidth = 100,
		level = "box", -- "box", "number" or "hidden"
		levelSize = 10, levelX = 0, levelY = 0, plateWidth = 100, plateHeight = 100,
		eliteMarker = "dragon", dragonSize = 14, -- "off", "icon" (small, left of the bar) or "dragon" (around the level)
		eliteIconX = 0, eliteIconY = 0, -- the small icon's own offset (dragonSize is its size)
		eliteRingSize = 100, eliteRingX = 0, eliteRingY = 0, -- the dragon around the level: % of its standard size, its own offset
		factionIcon = "enemies", factionStyle = "crest", factionSize = 28, -- players: their faction where the dragon sits
		targetArrows = false, arrowSize = 16, arrowGap = 2,
		-- Border and target glow: Blizzard's own until the player picks another.
		borderStyle = "blizzard", borderColor = { 0, 0, 0 },
		glowStyle = "blizzard", glowColor = "white", glowCustom = { 0.624, 0.482, 1 }, glowSize = 2, glowIntensity = 80,
		-- The health text the game writes on the bar (what it shows is the nameplateInfoDisplay cvar, read live).
		healthTextFont = BLIZZARD, healthTextSize = 10, healthTextOutline = "default", healthTextSharp = false, -- Blizzard's nameplate font is 10
		healthTextPosition = "right", healthTextX = 0, healthTextY = 0,
		healthTextOrder = "amountFirst", healthTextSeparator = "|", healthTextSpacing = 3,
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

--------------------------------------------------------------------------------
-- The "target" preview scene of Enemy plates' shared strip (EnemyPreview.lua takes it from A.SCENES): still Blizzard
-- plates from CastTimerStyles.NewScenePlate, restyled by ApplyPlate like every plate (A.LayoutPreview after each
-- layout), with the decorations drawn from the settings. Since menu v3 (Task 8) the Health bar and Name and level tabs
-- draw no strip of their own; their sections' preview = "plates" / "target" / "elite" name the shared strip's scenes
-- (Task 18 removed this file's own "plates" scene and the two pages' preview specs, drawn nowhere since).
--------------------------------------------------------------------------------

-- Every size, scale and gap comes from the plate metrics (CastTimerStyles: PlateMetrics, Arrange): the plates are
-- drawn as large as the game draws them, side by side with their captions.
local function ScenePlates(frame, captions)
	local S = ns.CastTimerStyles
	frame.plates, frame.captions = {}, {}
	for index, caption in ipairs(captions) do
		frame.plates[index] = S.NewScenePlate(frame)
		frame.captions[index] = S.Caption(frame)
		frame.captions[index]:SetText(caption)
	end
end

-- One plate per column: { scale, room = decoration info for A.PreviewRoom }.
local function SceneLayout(frame, specs)
	local columns = {}
	for index, spec in ipairs(specs) do
		local left, right = A.PreviewRoom(spec.room or {})
		columns[index] = { caption = frame.captions[index], plates = { { plate = frame.plates[index], scale = spec.scale, left = left, right = right } } }
	end
	ns.CastTimerStyles.Arrange(frame, columns)
end

local SCENES = {
	-- Your target with its arrows, beside a plate that is not.
	target = {
		Build = function(frame) ScenePlates(frame, { "Your target", "Other plates" }) end,
		Update = function(frame)
			local scales = ns.PlateMetrics.Get().scales
			frame.plates[1]:Set({ name = "Kolkar Stormer", level = 14, health = 0.7, target = true })
			frame.plates[2]:Set({ name = "Kolkar Wrangler", level = 15, health = 1, target = false })
			A.ArrowsPreview(frame.plates[1].frame, true)
			A.ArrowsPreview(frame.plates[2].frame, false)
			SceneLayout(frame, { { scale = scales.target, room = { target = true } }, { scale = scales.far } })
		end,
	},
}
-- Its "plates" and "elite" (normal, elite, rare and rare elite) are EnemyPreview.lua's own (menu v3 Tasks 8 and 10).
A.SCENES = SCENES

-- The health text's rows follow what the game writes on the bar (its own setting, read as Show reads it): nothing to
-- place or style with None, and the order and separator only with both numbers.
function A.HealthTextShown()
	local B = ns.BlizzardCastBar
	return B.Get("CurrentHealthPercent", "info") or B.Get("CurrentHealthValue", "info")
end
function A.HealthTextBoth()
	local B = ns.BlizzardCastBar
	return B.Get("CurrentHealthPercent", "info") and B.Get("CurrentHealthValue", "info")
end

function A.ArrowsOn(settings) return settings.targetArrows and true or false end

-- Test mode on the Enemy plates page's Health bar tab (menu v3, Data/Menu.lua TEST): tests.preview, the shared strip's
-- scene held while it runs, is given by EnemyPreview.lua (it holds the scenes; this module loads before it).
ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Health bar", options = {
			{ key = "enabled", label = "Restyle the health bar", type = "check" },
		} },
		-- Texture, Width and Height as one set on one row (options v3).
		{ title = "Bar", preview = "plates", options = {
			{ key = "healthTexture", label = "Texture", type = "select", width = 170, choices = Style.GetTextures, dependsOn = "enabled",
				tip = "Width and Height are percent of Blizzard's width and health and cast bar heights for the chosen nameplate size; the bars stretch with them. 100 is Blizzard's.",
				-- 100 sits in the middle of both, so Blizzard's size is the thumb's center and either way is a nudge.
				with = {
					{ key = "plateWidth", label = "Width", type = "slider", min = 50, max = 150, step = 1, dependsOn = "enabled" },
					{ key = "plateHeight", label = "Height", type = "slider", min = 50, max = 150, step = 1, dependsOn = "enabled" },
				} },
			{ key = "barColor", label = "Color", type = "choice", dependsOn = "enabled", choices = {
				{ value = "blizzard", label = "Blizzard" }, { value = "reaction", label = "By reaction" }, { value = "class", label = "Class for players" } },
				tip = "By reaction: hostile red, neutral yellow, friendly green. Class for players: the same, with players in their class color. Tapped and dead units keep Blizzard's grey, and Blizzard's threat color stays while its nameplate threat display colors the bar." },
		} },
		-- Style and its color on one row; the color is for the styles that draw a line.
		{ title = "Border", preview = "target", options = {
			{ key = "borderStyle", label = "Style", type = "select", width = 150, dependsOn = "enabled", choices = {
				{ value = "blizzard", label = "Blizzard" }, { value = "none", label = "None" }, { value = "pixel", label = "Pixel" },
				{ value = "thick", label = "Thick pixel" }, { value = "shadow", label = "Shadow" }, { value = "pixelShadow", label = "Pixel and shadow" } },
				tip = "The frame around the health bar and the level box. Blizzard: the game's own. None and Shadow keep the bar's round ends; the line styles draw a square frame, which suits a square texture.",
				with = {
					{ key = "borderColor", label = "Color", type = "color", dependsOn = "enabled", enabledIf = function(settings) return LINE_STYLES[settings.borderStyle] or false end,
						tip = "For Pixel, Thick pixel and Pixel and shadow." },
				} },
		} },
		{ title = "Health text on the bar", preview = "plates", rows = {
			{ "Show" },
			{ "healthTextPosition", "healthTextOrder" },
			{ "healthTextSeparator", "healthTextSpacing" },
			{ "healthTextFont" },
			{ "healthTextX", "healthTextY" },
		}, options = {
			-- What the game writes is its own nameplateInfoDisplay cvar (two bits), read and written live, so it
			-- shows in combat too and survives lost SavedVariables. The rest is ours.
			{ label = "Show", type = "choice", gameSetting = true, tip = "Written by the game itself on the bar. Percentage and value together sit side by side with a separator.", choices = {
				{ value = "none", label = "None" }, { value = "percent", label = "Percentage" }, { value = "amount", label = "Value" }, { value = "both", label = "Both" } },
				get = function()
					local B = ns.BlizzardCastBar
					local percent, amount = B.Get("CurrentHealthPercent", "info"), B.Get("CurrentHealthValue", "info")
					return percent and amount and "both" or percent and "percent" or amount and "amount" or "none"
				end,
				set = function(value)
					local B = ns.BlizzardCastBar
					B.Set("CurrentHealthPercent", value == "percent" or value == "both", "info")
					B.Set("CurrentHealthValue", value == "amount" or value == "both", "info")
					ns.RefreshModule(MODULE_ID)
				end,
				reset = function() -- the game's default: no health text
					local B = ns.BlizzardCastBar
					B.Set("CurrentHealthPercent", false, "info")
					B.Set("CurrentHealthValue", false, "info")
					ns.RefreshModule(MODULE_ID)
				end },
			-- Amount and percent always sit side by side with the separator (the "at both ends" layout went 0.14.84).
			-- Rows: show | position, order | separator, spacing | font set | X, Y.
			{ key = "healthTextPosition", label = "Position", type = "choice", dependsOn = "enabled", enabledIf = A.HealthTextShown, hint = "Show: None", tip = "Where the text sits in the bar.", choices = {
				{ value = "left", label = "Left" }, { value = "center", label = "Center" }, { value = "right", label = "Right" } } },
			{ key = "healthTextOrder", label = "Order", type = "choice", dependsOn = "enabled", enabledIf = A.HealthTextBoth, hint = "Show: Both only", choices = {
				{ value = "amountFirst", label = "Value first" }, { value = "percentFirst", label = "Percentage first" } } },
			{ key = "healthTextSeparator", label = "Separator", type = "choice", dependsOn = "enabled", enabledIf = A.HealthTextBoth, hint = "Show: Both only", choices = {
				{ value = "|", label = "|" }, { value = "/", label = "/" }, { value = "-", label = "-" }, { value = "none", label = "None" } } },
			{ key = "healthTextSpacing", label = "Spacing", type = "slider", min = 0, max = 12, step = 1, dependsOn = "enabled", enabledIf = A.HealthTextBoth, hint = "Show: Both only", tip = "Room on each side of the separator." },
			{ key = "healthTextFont", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled", enabledIf = A.HealthTextShown, hint = "Show: None",
				tip = "Default is Blizzard's nameplate font, size 10. Outline Default is the font's own soft halo, Blizzard's look. Sharp: no smoothing, every edge on whole pixels.",
				with = {
					{ key = "healthTextSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, dependsOn = "enabled" },
					{ key = "healthTextOutline", label = "Outline", type = "choice", dependsOn = "enabled", choices = {
						{ value = "default", label = "Default" }, { value = "none", label = "None" }, { value = "thin", label = "Thin" }, { value = "thick", label = "Thick" } } },
					{ key = "healthTextSharp", label = "Sharp", type = "check", dependsOn = "enabled" },
				} },
			{ key = "healthTextX", label = "X offset", type = "slider", min = -30, max = 30, step = 1, dependsOn = "enabled", enabledIf = A.HealthTextShown, hint = "Show: None" },
			{ key = "healthTextY", label = "Y offset", type = "slider", min = -10, max = 10, step = 1, dependsOn = "enabled", enabledIf = A.HealthTextShown, hint = "Show: None" },
		} },
		-- Name and level have a page of their own (0.14.83), at the end of this file; the settings stay here.
		-- Size and Intensity shape Tight only; the focus keeps Blizzard's orange in the same shape.
		{ title = "Target glow", preview = "target", rows = {
			{ "glowStyle" },
			{ "glowColor" },
			{ "glowSize" },
		}, options = {
			{ key = "glowStyle", label = "Style", type = "choice", dependsOn = "enabled", choices = {
				{ value = "blizzard", label = "Blizzard" }, { value = "tight", label = "Tight" }, { value = "off", label = "Off" } },
				tip = "The light around your target. Blizzard: the game's own. Tight is a thin bright line. Your focus gets the same shape in Blizzard's orange." },
			{ key = "glowColor", label = "Color", type = "choice", dependsOn = "enabled", enabledIf = function(settings) return settings.glowStyle == "tight" end, choices = {
				{ value = "white", label = "White" }, { value = "gold", label = "Gold" }, { value = "class", label = "Class" }, { value = "custom", label = "Custom" } },
				tip = "Class: your own class color.",
				with = {
					{ key = "glowCustom", label = "", type = "color", dependsOn = "enabled", enabledIf = function(settings) return settings.glowStyle == "tight" and settings.glowColor == "custom" end },
				} },
			{ key = "glowSize", label = "Size", type = "slider", min = 1, max = 6, step = 1, dependsOn = "enabled", enabledIf = function(settings) return settings.glowStyle == "tight" end,
				with = {
					{ key = "glowIntensity", label = "Intensity", type = "slider", min = 20, max = 100, step = 5, unit = "%", dependsOn = "enabled", enabledIf = function(settings) return settings.glowStyle == "tight" end },
				} },
		} },
		{ title = "Your target", preview = "target", options = {
			{ key = "targetArrows", label = "Arrows at the bar's ends", type = "check", dependsOn = "enabled", tip = "Two arrows pointing in at the plate you have targeted. How much larger that plate is drawn is Target size on the General page." },
			{ key = "arrowSize", label = "Arrow size", type = "slider", min = 8, max = 32, step = 1, dependsOn = "enabled", enabledIf = A.ArrowsOn },
			{ key = "arrowGap", label = "Gap to the bar", type = "slider", min = 0, max = 12, step = 1, dependsOn = "enabled", enabledIf = A.ArrowsOn },
		} },
		-- "Elite and rare" moved to the Name and level page (phase 1, 2026-10-11): the dragon goes around the level.
		-- "Faction on players" lives on the General page (0.14.78) with these settings, see General.lua.
	},
}

--------------------------------------------------------------------------------
-- Page "Nameplates > Name and level" (0.14.83): the name's and the level's settings, which live in this module's
-- table and are drawn by ApplyPlate above, offered on a page of their own. Since 0.89.2 (plan 2026-10-12 Task 21) the
-- page has its own switch (nameplateText.enabled, its module's only key): name and level restyled without the health
-- bar, or the bar without them. The elite marker on this page stays with the Health bar page's switch.
--------------------------------------------------------------------------------

local function AppearanceDB()
	return ns.GetDB(MODULE_ID) or {}
end

-- One of this module's settings as an option on the text page: read and written here, refreshed here. The page's own
-- switch greys a row through dependsOn = "enabled" (the text module's table); enabledIf is asked with this module's
-- settings, and needsStyle greys a row while the Health bar page is off.
local function Proxy(key, spec)
	-- Its default while the module has no settings yet (a slider must never be handed nil: UI/Widgets.lua Slider).
	spec.get = function()
		local value = AppearanceDB()[key]
		if value == nil then value = (ns.modules[MODULE_ID].defaults or {})[key] end
		return value
	end
	spec.set = function(value)
		local settings = ns.GetDB(MODULE_ID)
		if not settings then return end
		settings[key] = value
		ns.RefreshModule(MODULE_ID)
	end
	spec.reset = function()
		ns.ResetOption(MODULE_ID, key)
		ns.RefreshModule(MODULE_ID)
	end
	local inner, needsStyle = spec.enabledIf, spec.needsStyle
	spec.needsStyle = nil
	if inner or needsStyle then
		spec.enabledIf = function()
			local look = AppearanceDB()
			if needsStyle and not look.enabled then return false end
			return not inner or inner(look) and true or false
		end
	end
	return spec
end

ns.RegisterModule(TEXT_MODULE_ID, {
	group = "Nameplates",
	title = "Name and level",
		neutral = { enabled = false },
	defaults = { enabled = true },
	-- The switch is read by this file's passes (TextActive): a change re-runs the Health bar module's Refresh.
	Refresh = function() ns.RefreshModule(MODULE_ID) end,
})

-- 0.89.2 (plan 2026-10-12 Task 21): name and level rode on the Health bar page's switch; the text page's own switch
-- starts where that one was. Copied once into saved settings and stored profiles, and into differences written before.
ns.Migrations.Split({ id = "plateTextSplit", ver = "0.89.2", module = TEXT_MODULE_ID, copy = {
	{ from = { MODULE_ID, "enabled" }, to = { TEXT_MODULE_ID, "enabled" } },
} })

-- The exports below are for Friendly.lua (the name and level it leaves to this page) and the harness.
A.StyleActive, A.TextActive, A.LevelMode = StyleActive, TextActive, LevelMode

-- Which elite mark the settings draw on an NPC plate: "icon", "dragon" or nil (Off). With the level hidden the small
-- icon stands in for the dragon (Decoration). For the Elite and rare section's rows.
function A.EliteMarkShown()
	local marker = AppearanceDB().eliteMarker or (ns.modules[MODULE_ID].defaults or {}).eliteMarker
	if marker == "icon" then return "icon" end
	if marker == "dragon" then return LevelMode() == "hidden" and "icon" or "dragon" end
end

-- Test mode on the Enemy plates page's Name and level tab (menu v3, Data/Menu.lua TEST): tests.preview, the shared strip's
-- scene held while it runs, is given by EnemyPreview.lua (it holds the scenes; this module loads before it).
ns.modules[TEXT_MODULE_ID].page = {
	noReset = true,
	offDetail = "name and level are Blizzard's; Elite and rare follows the Health bar page",
	sections = {
		{ title = "Name", options = {
			Proxy("font", { label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled",
				tip = "The level uses this font too. Default is Blizzard's nameplate font, size 10 at the Medium nameplate size. Outline Default is the font's own soft halo, Blizzard's look. Sharp: no smoothing, every edge on whole pixels; crisp at small sizes, rough on large text.",
				with = {
					Proxy("nameSize", { label = "Size", type = "slider", min = 6, max = 20, step = 0.5, dependsOn = "enabled" }),
					Proxy("fontOutline", { label = "Outline", type = "choice", dependsOn = "enabled", choices = {
						{ value = "default", label = "Default" }, { value = "none", label = "None" }, { value = "thin", label = "Thin" }, { value = "thick", label = "Thick" } } }),
					Proxy("fontSharp", { label = "Sharp", type = "check", dependsOn = "enabled" }),
				} }),
			Proxy("nameWidth", { label = "Name width", type = "slider", min = 50, max = 200, step = 5, unit = "%", dependsOn = "enabled",
				tip = "How far a long name may run before it is cut, as a share of the bar's width (100: Blizzard's). A name that ends before the health numbers keeps that end." }),
			Proxy("nameX", { label = "X offset", type = "slider", min = -30, max = 30, step = 1, dependsOn = "enabled" }),
			Proxy("nameY", { label = "Y offset", type = "slider", min = -30, max = 30, step = 1, dependsOn = "enabled" }),
			Proxy("crispText", { label = "Crisp text", type = "check", dependsOn = "enabled", tip = "Text on a plate drawn smaller or larger than 1:1 (far away, or your target) snaps to whole pixels instead of blurring. Off is Blizzard's smooth scaling." }),
		} },
		{ title = "Level", options = {
			Proxy("level", { label = "Show the level as", type = "choice", dependsOn = "enabled", choices = {
				{ value = "box", label = "Box" }, { value = "number", label = "Number" }, { value = "hidden", label = "Hidden" } },
				tip = "Number: the bare number, and both bars end at the health bar's end. The name's font is used." }),
			Proxy("levelSize", { label = "Size", type = "slider", min = 6, max = 20, step = 0.5, dependsOn = "enabled", enabledIf = function(db) return db.level ~= "hidden" end, hint = "hidden",
				with = {
					Proxy("levelX", { label = "X", type = "slider", min = -30, max = 30, step = 1, dependsOn = "enabled", enabledIf = function(db) return db.level ~= "hidden" end }),
					Proxy("levelY", { label = "Y", type = "slider", min = -30, max = 30, step = 1, dependsOn = "enabled", enabledIf = function(db) return db.level ~= "hidden" end }),
				} }),
		} },
		-- Elites and rares (phase 1, 2026-10-11): one choice. Under it the drawn mark's own row, as the Level section has
		-- it - size, X and Y as a set (2026-11-15): Icon size where the small icon is drawn, Dragon size where the
		-- dragon goes around the level; only that row is on the page (rowShownIf), none with Off. Drawn by the Health bar
		-- page's pass (registry: plateElite needs plateStyle), so greyed while that page is off.
		{ title = "Elite and rare", preview = "elite", options = {
			Proxy("eliteMarker", { label = "Classification", type = "choice", needsStyle = true, hint = "Health bar page is off", choices = {
				{ value = "off", label = "Off" }, { value = "icon", label = "Small icon" }, { value = "dragon", label = "Dragon around level" } },
				tip = "Gold for elites and world bosses, silver for rares, silver with a star for rare elites. Small icon: Blizzard's rarity dragon left of the bar. Dragon around level: a dragon ring around the level, the number showing through its middle; with the level hidden the small icon stands in." }),
			Proxy("dragonSize", { label = "Icon size", type = "slider", min = 10, max = 24, step = 1, needsStyle = true,
				rowShownIf = function() return A.EliteMarkShown() == "icon" end,
				tip = "The small icon's size, and its X and Y from its place left of the bar.",
				with = {
					Proxy("eliteIconX", { label = "X", type = "slider", min = -30, max = 30, step = 1, needsStyle = true }),
					Proxy("eliteIconY", { label = "Y", type = "slider", min = -30, max = 30, step = 1, needsStyle = true }),
				} }),
			Proxy("eliteRingSize", { label = "Dragon size", type = "slider", min = 50, max = 150, step = 5, unit = "%", needsStyle = true,
				rowShownIf = function() return A.EliteMarkShown() == "dragon" end,
				tip = "The dragon's size (100% fits Blizzard's level box), and its X and Y from the level's centre. It follows the level wherever the level's own X and Y put it; these move the dragon alone.",
				with = {
					Proxy("eliteRingX", { label = "X", type = "slider", min = -30, max = 30, step = 1, needsStyle = true }),
					Proxy("eliteRingY", { label = "Y", type = "slider", min = -30, max = 30, step = 1, needsStyle = true }),
				} }),
		} },
	},
}
