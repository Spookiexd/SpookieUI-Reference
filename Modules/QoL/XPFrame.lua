-- Quality of life > Experience bars: the one frame around your XP bar and your pet's (XPBar.lua, XPPetBar.lua). The
-- page's Look picks it: the user's own bronze frame (Bronze, the default since 0.92.6; "Bronze" below) or no frame of
-- ours at all (None, since 0.97.2: Blizzard's own bar art on ours; "None" below). The first look, a carved wooden hood
-- (2026-10-09, docs/mockups/xp-bars-v2.html), went in 0.99.92: a saved Wood is Bronze now (XPBar.lua's migration).
--
-- Both looks share what is not in their own sections:
--   * The side: XPFrame.Side compares the bar's centre with UIParent's - "under" in the screen's upper half (the pet's
--     row under your bar, toward the screen's middle), "over" in the lower half, everything mirrored.
--   * Coordinates: x along the row from your bar's left end, d (depth) from the screen edge toward the middle; Y turns
--     a depth into an offset on the bar's edge-side corner. Each look hands Layout its outline in these terms
--     (BronzeOutline, PlainOutline): where the pet's row lies, how deep the frame reaches, where the hover panels hang.
--   * Portraits: SetPortraitTexture masked by CircleMask over a black disc, in Forever's small minimap ring
--     (ui-hud-minimap-frame-cycle-c60(-2x), UiTextureAtlasMember 39256/39257; then Talents-Main-Ring-c60, then a pale
--     bronze disc). RING_SHARE of the row's height with GROOVE_Y either side of it (2.24: 1.6 times the 1.4 of the
--     first ring, the user's 2026-10-09 ask), times each portrait's Size option (50-200 %); centred GROOVE_X left of
--     the row's left end (None: on the bar's own left end), moved by its X / Y offset options (UI units, + right / up)
--     and then clamped inside UIParent: the whole ring stays on the screen.
--   * The pet row's coming and going, Fold away, the edge the hover panels hang from.
-- The hover panels (XPInfo.lua, Blizzard's metal-and-stone panel art; yours and the pet's side by side) slide out from
-- under this frame's centre-side edge, under the tray: XPFrame.Edge says where that edge is after each Layout.
-- Layers: the tray (bar level - 3: the bronze frame's beds), the pet bar (bar level - 1: it slides out from behind
-- yours), your bar (Blizzard's container + 10, XPBar.lua), the bronze frame's cover (+ 2), the rings (+ 5). All MEDIUM
-- strata, parent UIParent, no mouse (the bars take the pointer). Nothing here touches a Blizzard frame but reading the
-- container's place.
-- Motion (ns.Motion; docs/DESIGN.md): pet summoned - the frame grows for its row (grow 0 -> 1, 280 ms ease-out: the
-- bronze frame's art with the pet's slot fades in), after 60 ms the pet row fades in and slides 4 -> 0 out from behind
-- your bar (200 ms ease-out), its ring fades in and scales 0.92 -> 1; dismissed - row and ring fade with a 3-unit slide
-- back toward your bar (140 ms ease-in), the frame shrinks back (200 ms ease-in-out from 60 ms). A portrait turned on
-- fades and scales in (200 ms), off fades (140 ms). In combat (or with Reduce motion) every one of these lands at once;
-- only the bars' fills ease (XPBar.lua, XPPetBar.lua).

local _, ns = ...

local Motion = ns.Motion
local Guard = ns.Guard("experience bars frame")
local issecret = issecretvalue or function() return false end

local XPFrame = {}
ns.XPFrame = XPFrame

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\XP\\"

-- Geometry (UI units). The first look's groove reached GROOVE_X past its bar's ends and GROOVE_Y past its long sides:
-- the rings still take their size and place from it, so a portrait stays where it was.
local GROOVE_X, GROOVE_Y = 5, 1.5
local PET_SHARE = 0.64 -- the pet row's width against your bar's in None, centred
local SUMMON_GROW, SUMMON_ROW, DISMISS_ROW, DISMISS_GROW, ROW_DELAY = 0.28, 0.2, 0.14, 0.2, 0.06
local FADE_IN, FADE_OUT = 0.2, 0.14

local RING_BRONZE = { 0.78, 0.62, 0.36 }
local RING_ATLASES = { "ui-hud-minimap-frame-cycle-c60-2x", "ui-hud-minimap-frame-cycle-c60", "Talents-Main-Ring-c60" }
local RING_FACE = 0.70 -- the portrait's share of the ring (the ring's inner opening)
local RING_SHARE = 2.24 -- a ring's size for its row's height plus 2 * GROOVE_Y (28 for 20, times 1.6 since 2026-10-09)
local RING_KEYS = { player = "portrait", pet = "petPortrait" } -- each ring's options: <prefix>Size, X, Y
XPFrame.RING_ATLASES = RING_ATLASES

local db
local tray, spots = nil, {}
local rings = {} -- player, pet

-- The pet row's motion state.
local petTarget = false -- the pet bar is wanted on screen
local grow = 0 -- 0..1: the frame's share of its full depth with the pet's row
local slide = 0 -- units toward your bar
local petAlpha = 0
local petRingScale = 1 -- the pet ring's arrival scale (0.92 -> 1)

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local function InCombat()
	if InCombatLockdown() then return true end
	local affecting = UnitAffectingCombat and UnitAffectingCombat("player")
	if issecret(affecting) then return true end
	return affecting and true or false
end

-- Summon, dismiss and portrait changes land at once in combat and with Reduce motion.
local function Instant() return Motion.reduced or InCombat() end
XPFrame.Instant = Instant

local function EaseIn(t) return t * t * t end
local function EaseInOut(t) if t < 0.5 then return 4 * t * t * t end return 1 - (-2 * t + 2) ^ 3 / 2 end

local function Num(v) return type(v) == "number" and not issecret(v) end

-- An atlas the client has: the first of names, with its size (nil: none of them).
local function HasAtlas(name)
	if not (C_Texture and C_Texture.GetAtlasInfo) then return nil end
	local ok, info = pcall(C_Texture.GetAtlasInfo, name)
	if ok and type(info) == "table" then return info end
	return nil
end
local function FirstAtlas(names)
	for _, name in ipairs(names) do
		local info = HasAtlas(name)
		if info then return name, info end
	end
	return nil
end
XPFrame.FirstAtlas = FirstAtlas

local function SetAtlasSafe(texture, name)
	local ok, result = pcall(texture.SetAtlas, texture, name)
	return ok and result ~= false
end

-- filter: SetTexture's filterMode (nil: the default).
local function SetFile(texture, file, wrapH, wrapV, filter)
	local ok, result = pcall(texture.SetTexture, texture, file, wrapH, wrapV, filter)
	return ok and result ~= false
end

-- Off the pixel grid: the art keeps the exact place and size it is given (snapped, its box rounds on its own).
local function NoSnap(texture)
	if texture.SetSnapToPixelGrid then texture:SetSnapToPixelGrid(false) end
	if texture.SetTexelSnappingBias then texture:SetTexelSnappingBias(0) end
	return texture
end

local function Settings() return db end

local function IsHunter()
	local _, class = UnitClass("player")
	return class == "HUNTER"
end

--------------------------------------------------------------------------------
-- Build
--------------------------------------------------------------------------------

local function NewRing(key)
	local ring = CreateFrame("Frame", nil, UIParent)
	ring:SetFrameStrata("MEDIUM")
	ring:EnableMouse(false)
	ring:Hide()
	ring.disc = ring:CreateTexture(nil, "BACKGROUND")
	ring.disc:SetColorTexture(0, 0, 0, 1)
	ring.disc:SetPoint("CENTER")
	ring.face = ring:CreateTexture(nil, "ARTWORK")
	ring.face:SetPoint("CENTER")
	-- CircleMask (Blizzard's PetFrame.xml) on the face and the disc; without it they stay square.
	local mask = ring:CreateMaskTexture()
	mask:SetAllPoints(ring.face)
	if SetAtlasSafe(mask, "CircleMask") then
		ring.face:AddMaskTexture(mask)
		local discMask = ring:CreateMaskTexture()
		discMask:SetAllPoints(ring.disc)
		if SetAtlasSafe(discMask, "CircleMask") then ring.disc:AddMaskTexture(discMask) end
	end
	ring.art = ring:CreateTexture(nil, "OVERLAY")
	ring.art:SetAllPoints()
	local atlas = FirstAtlas(RING_ATLASES)
	if not (atlas and SetAtlasSafe(ring.art, atlas)) then
		-- No ring art on this client: a pale bronze disc behind the face reads as a rim.
		ring.art:SetColorTexture(RING_BRONZE[1], RING_BRONZE[2], RING_BRONZE[3], 1)
		ring.art:SetDrawLayer("BACKGROUND", -1)
		local artMask = ring:CreateMaskTexture()
		artMask:SetAllPoints(ring.art)
		if SetAtlasSafe(artMask, "CircleMask") then ring.art:AddMaskTexture(artMask) end
	end
	ring.unit = key == "player" and "player" or "pet"
	ring.want = false
	ring.alpha, ring.scale = 0, 1
	return ring
end

local function Build()
	tray = CreateFrame("Frame", "SpookieUIXPFrame", UIParent)
	tray:SetFrameStrata("MEDIUM")
	tray:EnableMouse(false)
	tray:SetSize(1, 1)
	tray:Hide()
	-- Anchors the rings centre on (a ring scales about its own centre: no offset on its own point).
	for _, key in ipairs({ "player", "pet" }) do
		local spot = tray:CreateTexture(nil, "BACKGROUND")
		spot:SetSize(1, 1)
		spots[key] = spot
		rings[key] = NewRing(key)
		rings[key]:SetPoint("CENTER", spot, "CENTER")
	end
end

--------------------------------------------------------------------------------
-- Geometry
--------------------------------------------------------------------------------

-- "under" when the bar is in the screen's upper half (the frame hangs from the top, the pet's row goes down), "over"
-- in the lower half. A place that cannot be read (secret, not laid out yet) counts as the upper half.
function XPFrame.Side(region)
	if not (region and region.GetCenter) then return "under" end
	local _, y = region:GetCenter()
	local _, uy = UIParent:GetCenter()
	if not (Num(y) and Num(uy)) then return "under" end
	local s, us = region:GetEffectiveScale(), UIParent:GetEffectiveScale()
	if not (Num(s) and Num(us)) or us <= 0 then return "under" end
	return (y * s / us) >= uy and "under" or "over"
end

-- The pet bar's height for your bar's: 0.7 of it, at least 9.
function XPFrame.PetHeight(h)
	return math.max(9, math.floor((h or 0) * 0.7 + 0.5))
end

-- The pet row's left and width under a bar w wide in None: PET_SHARE of it, centred.
function XPFrame.PetSpan(w)
	local pw = math.floor(w * PET_SHARE + 0.5)
	return (w - pw) / 2, pw
end

-- Units from the screen edge to the row's near side (its top under, its bottom over), at least 0.
local function EdgeGap(row, under)
	local s, us = row:GetEffectiveScale(), UIParent:GetEffectiveScale()
	local near = under and row:GetTop() or row:GetBottom()
	local screen = under and UIParent:GetTop() or UIParent:GetBottom()
	if not (Num(s) and Num(us) and Num(near) and Num(screen)) or s <= 0 then return 0 end
	local gap = under and (screen * us - near * s) / s or (near * s - screen * us) / s
	return math.max(0, gap)
end

--------------------------------------------------------------------------------
-- Drawing the frame
--------------------------------------------------------------------------------

local layout -- this paint's frame: { row1, anchor, under, level, E }
local edge -- the last layout's centre-side edge, for the hover panel (XPFrame.Edge)

-- The y offset of depth d from the first row's edge-side corner.
local function Y(d)
	if layout.under then return -(d - layout.E) end
	return d - layout.E
end

-- A plain box: x0..x1 across, d0..d1 in depth.
local function Box(texture, x0, x1, d0, d1)
	local ya, yb = Y(d0), Y(d1)
	texture:ClearAllPoints()
	texture:SetPoint("TOPLEFT", layout.row1, layout.anchor, x0, math.max(ya, yb))
	texture:SetPoint("BOTTOMRIGHT", layout.row1, layout.anchor, x1, math.min(ya, yb))
	texture:Show()
end

--------------------------------------------------------------------------------
-- Bronze: the user's own frame (0.92.6)
--
-- The user, 2026-10-17: "..." - and then
-- two images of their own (dark bronze with leaves, transparent): the bar alone, and with a slot for the pet's bar
-- (docs/mockups/xp-bar-user-art; docs/make-xp-bronze-art.js makes Media/XP/BronzeAlone.png and BronzePet.png from
-- them, 2048 x 128, the art from the top-left corner at near its size on the user's screen, and prints the numbers
-- below in texture pixels). Drawn ABOVE the bars (their fills reach under it at both ends, BRONZE_PAD, so the slots'
-- round ends shape them - the fills' own ends are cut straight): your bar's slot is your bar,
-- the art scaled to its width; its top meets the screen edge (XPBar moves the bar so, XPFrame.BarOffset). Behind each
-- slot a dark bed and Blizzard's bar background, under the frame by BRONZE_PAD too. A pet out: the second image
-- cross-fades in as the frame grows (grow), the pet's bar in its lower slot. At the screen's bottom both are flipped.
--------------------------------------------------------------------------------

local BRONZE = {
	alone = { file = MEDIA .. "BronzeAlone.png", w = 1376, h = 68, slot = { 138.24, 22.4, 1238.4, 49.28 }, bottom = 67, flat = { 100, 1280 } },
	pet = { file = MEDIA .. "BronzePet.png", w = 1378, h = 102, slot = { 136.96, 24.96, 1240.96, 49.92 }, petSlot = { 393.6, 67.2, 984.32, 86.4 },
		bottom = 101, mainBottom = 70, flat = { 100, 1280 }, tab = { 337, 1040 } },
}
local BRONZE_TEX_W, BRONZE_TEX_H = 2048, 128
local BRONZE_PAD = 5 -- units a fill and its bed reach under the frame past each slot's ends (2 past its long sides)
local BRONZE_BED = { 0.02, 0.015, 0.04 }
local bronze = {} -- the frame's own pieces: cover (a frame over the bars), alone, pet, beds

-- Blizzard's XP container away from the screen edge (Classic layout: the bar sits on the action bar, 45+ units up).
-- The bronze frame hangs from the edge and the fold pulls toward it, so either would put the bar under the action
-- buttons (MainActionBar is level 50, ours the container's + 10): the user, 2026-10-23, "...". There the bronze draws as None, in Blizzard's place, and nothing folds.
local EDGE_AWAY = 20
function XPFrame.AwayFromEdge()
	local target = ns.XPBar and ns.XPBar.Container and ns.XPBar.Container()
	if not (target and target.GetTop) then return false end
	return EdgeGap(target, XPFrame.Side(target) == "under") > EDGE_AWAY
end

-- The page's Look: "none" (Blizzard's own bar, no frame of ours: "None" below) or "bronze" - the default, and what
-- any other saved value reads as (a "wood" from before 0.99.92 that no migration met). nil without settings.
function XPFrame.Look()
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	if s == nil then return nil end
	if s.look == "none" then return "none" end
	if XPFrame.AwayFromEdge() then return "none" end
	return "bronze"
end

function XPFrame.Bronze() return XPFrame.Look() == "bronze" end
function XPFrame.LookNone() return XPFrame.Look() == "none" end

-- Units per texture pixel for an art whose slot is w units wide, and the slot's height in units.
local function BronzeScale(art, w) return w / (art.slot[3] - art.slot[1]) end

-- The units from the screen edge to the near side of a bar w x h that puts the bar-alone art's top on the edge (the bar
-- centred in its slot).
local function BronzeNeed(w, h)
	local art = BRONZE.alone
	local u = BronzeScale(art, w)
	return art.slot[2] * u + ((art.slot[4] - art.slot[2]) * u - h) / 2
end

-- The bronze frame's size: bar and frame together, a share of Blizzard's container (the user, 10:34: "too big").
function XPFrame.BronzeSize()
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	local size = s and tonumber(s.bronzeSize) or 80
	return math.max(0.5, math.min(1, size / 100))
end

local FoldAway -- below (Fold away): the units folded toward the screen edge now

-- How far XPBar.Reanchor moves your bar off Blizzard's container (y, + up) so the frame hangs from the screen edge:
-- Edit Mode keeps the bar's width and side, the frame its height.
function XPFrame.BarOffset(target, height)
	-- None: in Blizzard's place, only the fold's pull toward the screen edge
	if target and XPFrame.LookNone() then
		local away = FoldAway()
		return XPFrame.Side(target) == "under" and away or -away
	end
	if not (XPFrame.Bronze() and target) then return 0 end
	local w, h = target:GetWidth(), height or target:GetHeight()
	if Num(w) and Num(h) and not height then w, h = w * XPFrame.BronzeSize(), h * XPFrame.BronzeSize() end
	if not (Num(w) and Num(h)) or w <= 0 then return 0 end
	local under = XPFrame.Side(target) == "under"
	local gap = EdgeGap(target, under)
	local move = BronzeNeed(w, h) - gap - XPFrame.TopShift(target) -- toward the middle; up by the fold and a pixel
	return under and -move or move
end

-- Fold away (the user, 2026-10-17: "..."). fold: 0 out (as usual), 1 folded - the whole bronze frame (bar, art, pet bar, rings) pulled foldDistance
-- units toward the screen edge and at foldOpacity. The pointer on either bar unfolds it (220 ms ease-out); leaving
-- folds it again after FOLD_GRACE (200 ms ease-in). In combat or with Reduce motion at once. Off: fold 0.
local FOLD_IN, FOLD_OUT, FOLD_GRACE = 0.22, 0.2, 0.35 -- out a little faster than in (DESIGN.md)
local fold, foldWanted, foldToken = 0, false, 0

local function FoldOn()
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	return s ~= nil and s.foldAway == true and not XPFrame.AwayFromEdge()
end
FoldAway = function()
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	return FoldOn() and (tonumber(s.foldDistance) or 6) * fold or 0
end
function XPFrame.FoldAlpha()
	if not FoldOn() then return 1 end
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	local low = math.max(0, math.min(100, tonumber(s.foldOpacity) or 30)) / 100
	return 1 - fold * (1 - low)
end
-- Units the whole frame is pulled toward the screen edge now, and one screen pixel (the user: "...").
function XPFrame.TopShift(target)
	local px = 0
	local scale = target and target:GetEffectiveScale()
	if Num(scale) and scale > 0 then px = ns.Pixel.Size(target) end -- (0.99.116: UI/Pixel.lua, this was a copy)
	return px + FoldAway()
end

local function FoldStep()
	if ns.XPBar and ns.XPBar.Reanchor then ns.XPBar.Reanchor() else XPFrame.Layout() end
end

-- The bars' mouse area reaches the folded place toward the screen edge whatever the fold: a pointer there never sees
-- the bar slide out from under it and fold back over it (review 0.92.9: an endless fold / unfold under a still pointer).
function XPFrame.HitReach(frame, under)
	if not (frame and frame.SetHitRectInsets) then return end
	local s = ns.GetDB and ns.GetDB("xpBar") or db
	local reach = FoldOn() and (tonumber(s.foldDistance) or 6) or 0
	if under then frame:SetHitRectInsets(0, 0, -reach, 0) else frame:SetHitRectInsets(0, 0, 0, -reach) end
end

-- The pointer came onto a bar (on) or left them.
function XPFrame.SetFoldWanted(on)
	foldWanted = on and true or false
	foldToken = foldToken + 1
	if not FoldOn() then
		if fold ~= 0 then fold = 0 FoldStep() end
		return
	end
	local function Go()
		local to = foldWanted and 0 or 1
		Motion.Stop(XPFrame, "fold")
		if Instant() then fold = to FoldStep() return end
		local from = fold
		Motion.Run(XPFrame, "fold", foldWanted and FOLD_IN or FOLD_OUT, 0, function(p)
			fold = from + (to - from) * p
			FoldStep()
		end, nil, foldWanted and Motion.EaseOut or EaseIn)
	end
	if foldWanted then Go() return end
	local token = foldToken
	C_Timer.After(FOLD_GRACE, Guard(function() if token == foldToken and not foldWanted then Go() end end))
end
function XPFrame.Fold() return fold end -- docs/harness

local function BronzeBuild()
	if bronze.cover then return end
	bronze.cover = CreateFrame("Frame", nil, UIParent)
	bronze.cover:SetFrameStrata("MEDIUM")
	bronze.cover:EnableMouse(false)
	bronze.cover:SetAllPoints(tray)
	for _, key in ipairs({ "alone", "pet" }) do
		local texture = bronze.cover:CreateTexture(nil, "ARTWORK", nil, key == "pet" and 1 or 0) -- the pet's over the other
		-- LINEAR: near 1:1 on screen TRILINEAR read a softer mip level (the user, 10:34: "...")
		if not SetFile(texture, BRONZE[key].file, "CLAMP", "CLAMP", "LINEAR") then texture:SetColorTexture(0.12, 0.09, 0.06, 1) end
		NoSnap(texture)
		texture:Hide()
		bronze[key] = texture
	end
	for _, key in ipairs({ "bedMain", "bedPet" }) do
		local bed = tray:CreateTexture(nil, "BACKGROUND", nil, 1)
		bed:SetColorTexture(BRONZE_BED[1], BRONZE_BED[2], BRONZE_BED[3], 1)
		bed:Hide()
		bronze[key] = bed
		local back = tray:CreateTexture(nil, "BORDER")
		if not SetAtlasSafe(back, "UI-HUD-ExperienceBar-Background") then back:SetColorTexture(0, 0, 0, 0.5) end
		back:Hide()
		bronze[key .. "Back"] = back
	end
end

-- The outline in the bronze frame's terms (x from the first row's left end, d from the screen edge), with the fields
-- Layout and the hover panels read (XPFrame.Edge). w, h: the first row's size; E: its gap to the screen edge; pet: nil
-- or { h = pet bar height }; k: the pet row's share of its depth (0..1, the summon / dismiss tween).
local function BronzeOutline(w, h, E, pet, k)
	local o = { w = w, h = h, E = E }
	o.rimRow = { x = 0, d = E, w = w, h = h }
	local A = BRONZE.alone
	local uA = BronzeScale(A, w)
	o.alone = { u = uA, top = E - ((A.slot[4] - A.slot[2]) * uA - h) / 2 - A.slot[2] * uA }
	o.alone.left = -A.slot[1] * uA
	local slotTop = E - ((A.slot[4] - A.slot[2]) * uA - h) / 2
	o.mainSlot = { d0 = slotTop, d1 = slotTop + (A.slot[4] - A.slot[2]) * uA }
	o.plateL, o.plateR = (A.flat[1] - A.slot[1]) * uA, (A.flat[2] - A.slot[1]) * uA
	o.plateD = o.alone.top + A.bottom * uA
	o.depth, o.outer, o.plateOuter = o.plateD, o.plateD, o.plateD
	o.maxW = o.plateR - o.plateL
	if pet then
		local B = BRONZE.pet
		local uB = BronzeScale(B, w)
		local top = E - ((B.slot[4] - B.slot[2]) * uB - h) / 2 - B.slot[2] * uB
		o.pet = { u = uB, top = top, left = -B.slot[1] * uB }
		local ps = B.petSlot
		local slotH = (ps[4] - ps[2]) * uB
		o.petRow = { x = (ps[1] - B.slot[1]) * uB, w = (ps[3] - ps[1]) * uB, h = pet.h, d = top + ps[2] * uB + (slotH - pet.h) / 2 }
		o.petSlot = { d0 = top + ps[2] * uB, d1 = top + ps[4] * uB }
		o.tab = true
		o.tabFreeL, o.tabR = (B.tab[2] - B.slot[1]) * uB, (ps[3] - B.slot[1]) * uB
		-- the plate beside the tab and the tab's bottom, as the tab grows
		o.plateD = top + B.mainBottom * uB
		o.plateOuter = o.plateD
		o.depth = o.plateD + (top + B.bottom * uB - o.plateD) * (k or 1)
		o.outer = o.depth
		o.maxW = o.petRow.w
	end
	return o
end

-- An art on the cover: its top-left corner at (left, top) in units on the first row, u units a texture pixel, flipped
-- at the screen's bottom.
local function BronzeArt(texture, art, place, alpha)
	if alpha <= 0.001 then texture:Hide() return end
	local x0, d0 = place.left, place.top
	Box(texture, x0, x0 + art.w * place.u, d0, d0 + art.h * place.u)
	local r, b = art.w / BRONZE_TEX_W, art.h / BRONZE_TEX_H
	if layout.under then texture:SetTexCoord(0, r, 0, b) else texture:SetTexCoord(0, r, b, 0) end
	texture:SetAlpha(alpha)
end

local function BronzeBed(key, x0, x1, slot, alpha)
	local bed, back = bronze[key], bronze[key .. "Back"]
	if not slot or alpha <= 0.001 then bed:Hide() back:Hide() return end
	Box(bed, x0 - BRONZE_PAD, x1 + BRONZE_PAD, slot.d0 - 2, slot.d1 + 2)
	Box(back, x0 - BRONZE_PAD, x1 + BRONZE_PAD, slot.d0 - 2, slot.d1 + 2)
	bed:SetAlpha(alpha)
	back:SetAlpha(alpha)
end

local function DrawBronze(o, petRow)
	BronzeBuild()
	bronze.cover:SetFrameLevel(layout.level + 2) -- over your bar (container + 10) and the pet's, under the rings (+ 5)
	bronze.cover:Show()
	local fa = XPFrame.FoldAlpha()
	bronze.cover:SetAlpha(fa)
	tray:SetAlpha(fa)
	local own = ns.XPBar and ns.XPBar.Frame()
	if own then own:SetAlpha(fa) end
	-- the bar's text over the frame (its left text sits in the slot's round end)
	local bar = ns.XPBar and ns.XPBar.Frame()
	if bar and bar.textFrame then bar.textFrame:SetFrameLevel(layout.level + 3) end
	-- the art's top not on the screen edge (the container moved or resized under us): the bar is placed again
	local need = math.max(0, BronzeNeed(o.w, o.h) - XPFrame.TopShift(layout.row1)) -- EdgeGap is never below 0
	-- (at most three tries in a row: an offset the screen cannot give, as a bar wider than it, is not chased every frame)
	if layout.row1 == bar and math.abs(layout.E - need) > 0.5 and ns.XPBar and ns.XPBar.QueueReanchor then
		bronze.tries = (bronze.tries or 0) + 1
		if bronze.tries <= 3 then ns.XPBar.QueueReanchor() end
	else
		bronze.tries = 0
	end
	local k = petRow and math.max(0, math.min(1, grow)) or 0
	-- the bar-alone art stays whole under the pet's while it fades in (review: both at half let the bed show through)
	BronzeArt(bronze.alone, BRONZE.alone, o.alone, k >= 0.999 and 0 or 1)
	if o.pet then BronzeArt(bronze.pet, BRONZE.pet, o.pet, k) else bronze.pet:Hide() end
	BronzeBed("bedMain", 0, o.w, o.mainSlot, 1)
	if petRow then BronzeBed("bedPet", petRow.x, petRow.x + petRow.w, o.petSlot, petAlpha) else BronzeBed("bedPet", 0, 0, nil, 0) end
end

local function HideBronze()
	if bronze.cover then bronze.cover:Hide() end
	for _, key in ipairs({ "bedMain", "bedMainBack", "bedPet", "bedPetBack" }) do if bronze[key] then bronze[key]:Hide() end end
end
XPFrame.BRONZE, XPFrame.BRONZE_PAD = BRONZE, BRONZE_PAD
function XPFrame.BronzePieces() return bronze end -- docs/harness

--------------------------------------------------------------------------------
-- None: Blizzard's own bar (0.97.2)
--
-- The user, 2026-10-21: a third Look with no frame art of ours at all - as if the module were off, Blizzard's XP bar in
-- its own Edit Mode place and size - with everything else of ours on it (colours, the quest layers, the pet's bar,
-- portraits, the text, the hover panels). Your bar lies on Blizzard's container - at Size 100 exactly,
-- smaller centred on it (the user, 2026-10-23: Size, Fold away and its opacity with None too; XPBar.Reanchor puts the
-- mouse shield over the container while ours is smaller or folded off it) - and draws Blizzard's own background, frame and pip itself (XPBar.ApplyLook;
-- the container stays faded under it as with every look). Nothing of the tray is drawn. The pet's bar, which Blizzard
-- has not on the HUD, is drawn the same way (XPPetBar.lua): PET_SHARE of your bar's width, centred, PLAIN_GAP units past
-- your bar toward the screen's middle. The portraits centre on each bar's own left end (ringPad 0); the hover
-- panels hang from your bar's centre-side edge at its right end, or from the pet's bar when they do not fit beside it.
--------------------------------------------------------------------------------

local PLAIN_GAP = 3

-- The outline in None's terms, with the fields Layout and the hover panels read (as BronzeOutline; no tween share: the
-- pet's row is simply there or not).
local function PlainOutline(w, h, E, pet)
	local o = { w = w, h = h, E = E, plain = true }
	o.rimRow = { x = 0, d = E, w = w, h = h, ringPad = 0 }
	o.plateL, o.plateR, o.plateD = 0, w, E + h
	o.depth, o.outer, o.plateOuter = o.plateD, o.plateD, o.plateD
	o.maxW = w
	if pet then
		local pl, pw = XPFrame.PetSpan(w)
		o.petRow = { x = pl, d = o.plateD + PLAIN_GAP, w = pw, h = pet.h, ringPad = 0 }
		o.tab = true
		o.tabFreeL, o.tabR = pl + pw, pl + pw
		o.depth = o.petRow.d + pet.h
		o.outer = o.depth
		o.maxW = pw
	end
	return o
end
XPFrame.PlainOutline, XPFrame.PLAIN_GAP = PlainOutline, PLAIN_GAP

-- A ring's options: size (a share of the standard ring), x and y offsets; the defaults without settings.
local function RingOptions(key)
	local prefix = RING_KEYS[key] or "portrait"
	local size, x, y = db and tonumber(db[prefix .. "Size"]), db and tonumber(db[prefix .. "X"]), db and tonumber(db[prefix .. "Y"])
	return (size or 100) / 100, x or 0, y or 0
end

-- Ring size for a row height: RING_SHARE of it with GROOVE_Y either side, times the ring's Size option (key: "player"
-- / "pet"; none: the standard ring).
local function RingSize(rowH, key)
	local share = key and RingOptions(key) or 1
	return math.max(8, math.floor((rowH + 2 * GROOVE_Y) * RING_SHARE * share + 0.5))
end
XPFrame.RingSize = RingSize

-- The ring's centre (x, y offsets on the layout's anchor) kept inside UIParent: a ring the player moved (whole false)
-- may reach half past the screen edge, never further; a ring in its own place (whole: no X / Y offset) stays whole on
-- the screen. Unreadable places (secret, not laid out) leave it where asked.
local function OnScreen(x, y, r, whole)
	local row1 = layout.row1
	local rs, us = row1:GetEffectiveScale(), UIParent:GetEffectiveScale()
	local ax = row1:GetLeft()
	local ay = layout.under and row1:GetTop() or row1:GetBottom()
	local w, h = UIParent:GetWidth(), UIParent:GetHeight()
	if not (Num(rs) and Num(us) and Num(ax) and Num(ay) and Num(w) and Num(h)) or rs <= 0 then return x, y end
	local px, py = (ax + x) * rs, (ay + y) * rs
	-- Only the centre is kept on the screen (0.86.6) for a ring the player moves toward the screen edge: keeping the
	-- whole ring inside stopped a top-of-screen bar's ring at about -10 up (2026-10-09). 0.98.9 (self-test xp.none:
	-- "your portrait: partly off screen"): None centres the ring on the bar's own left end, so a bar at the top of the
	-- screen put the ring's top half past it with no offset at all - in its own place the whole ring stays inside.
	local m = whole and Num(r) and r > 0 and r / 2 * rs or 0
	px = math.max(m, math.min(w * us - m, px))
	py = math.max(m, math.min(h * us - m, py))
	return px / rs - ax, py / rs - ay
end

-- alpha / scale: the row's share on top of the ring's own (the pet ring comes and goes with the pet row). The ring is
-- centred GROOVE_X left of the row's left end (None: on the bar's own left end, row.ringPad 0), moved by its offsets,
-- kept on the screen (OnScreen).
local function PlaceRing(key, row, extraD, alpha, scale)
	local ring, spot = rings[key], spots[key]
	if not row then ring:Hide() return end
	alpha = ring.alpha * (alpha or 1)
	scale = ring.scale * (scale or 1)
	local r = RingSize(row.h, key)
	local face = math.floor(r * RING_FACE + 0.5) + 2
	ring:SetSize(r, r)
	ring.face:SetSize(face, face)
	ring.disc:SetSize(face, face)
	local _, offX, offY = RingOptions(key)
	local x, y = OnScreen(row.x - (row.ringPad or GROOVE_X) + offX, Y(row.d + (extraD or 0) + row.h / 2) + offY, r, offX == 0 and offY == 0)
	spot:ClearAllPoints()
	spot:SetPoint("CENTER", layout.row1, layout.anchor, x, y)
	ring.x, ring.y, ring.size = x, y, r -- for the harness and the text inset
	ring:SetFrameLevel(layout.level + 5)
	ring:SetAlpha(alpha * (XPFrame.FoldAlpha and XPFrame.FoldAlpha() or 1))
	ring:SetScale(math.max(0.01, scale))
	ring:SetShown(alpha > 0.001)
end

--------------------------------------------------------------------------------
-- Layout: every piece in place for the state now (cheap: called on each tween step)
--------------------------------------------------------------------------------

local function PetBarFrame() return ns.XPPetBar and ns.XPPetBar.Frame() end
local function PlayerBar() return ns.XPBar and ns.XPBar.Frame() end

-- Where the pet bar goes when your bar is hidden (max level, XP off): Blizzard's main container, or the secondary one
-- when the main one shows another bar (a watched reputation) and the secondary none.
local function PetHome()
	local main, second = rawget(_G, "MainStatusTrackingBarContainer"), rawget(_G, "SecondaryStatusTrackingBarContainer")
	local XPBar = ns.XPBar
	if type(main) == "table" and type(second) == "table" and XPBar and XPBar.ShowsABar
		and XPBar.ShowsABar(main) and not XPBar.ShowsABar(second) then
		return second
	end
	if type(main) == "table" then return main end
	return nil
end

local function On() return db and db.enabled and true or false end

-- The portrait setting asks for this ring (pet: a hunter's).
local function RingWanted(key)
	local p = db and db.portraits or "none"
	local pet = PetBarFrame()
	local hasPet = IsHunter() and pet ~= nil and pet:IsShown() -- the pet bar shows while a pet is out
	if key == "player" then return p == "both" or (p == "withPet" and hasPet) end
	return hasPet and (p == "withPet" or p == "both")
end

function XPFrame.Layout()
	if not tray then return end
	local bar, pet = PlayerBar(), PetBarFrame()
	-- Edit Mode gives Blizzard's bar back (XPBar.Reanchor): the whole frame steps aside, the pet bar too, and comes
	-- back with it.
	local editing = ns.XPBar and ns.XPBar.EditMode and ns.XPBar.EditMode()
	if pet then
		if editing or not On() then
			pet:Hide()
		elseif petTarget and not pet:IsShown() then
			pet:Show()
		end
	end
	local playerShown = On() and bar ~= nil and bar:IsShown() and bar:GetNumPoints() > 0
	local petShown = pet ~= nil and pet:IsShown()
	local row1, rowH, rowW
	if playerShown then
		row1 = bar
		rowW, rowH = bar:GetWidth(), bar:GetHeight()
	elseif petShown and On() then
		-- Your bar is gone: the pet bar takes the frame alone, on Blizzard's container.
		local home = PetHome()
		if not home then pet:Hide() end
		if home then
			pet:ClearAllPoints()
			-- the bronze frame hangs from the screen edge for the pet's bar alone too (review 0.92.6)
			local petH = XPFrame.PetHeight(home:GetHeight())
			local dy = XPFrame.BarOffset(home, petH)
			pet:SetPoint("LEFT", home, "LEFT", 0, dy)
			pet:SetPoint("RIGHT", home, "RIGHT", 0, dy)
			pet:SetHeight(petH)
			pet:SetFrameLevel((home:GetFrameLevel() or 1) + 10)
			pet:SetAlpha(XPFrame.FoldAlpha())
			row1 = pet
			rowW, rowH = pet:GetWidth(), pet:GetHeight()
		end
	end
	if not row1 or not (Num(rowW) and Num(rowH)) or rowW <= 0 then
		tray:Hide()
		HideBronze()
		for _, ring in pairs(rings) do ring:Hide() end
		if ns.XPBar and ns.XPBar.SetTextInset then ns.XPBar.SetTextInset(0) end
		edge = nil
		if ns.XPInfo then ns.XPInfo.Place() end -- no frame: no panel
		return
	end
	local under = XPFrame.Side(row1) == "under"
	local E = EdgeGap(row1, under)
	layout = { row1 = row1, anchor = under and "TOPLEFT" or "BOTTOMLEFT", under = under, level = row1:GetFrameLevel() or 1, E = E }
	local withPet = playerShown and petShown
	local petH = XPFrame.PetHeight(rowH)
	local o
	if XPFrame.LookNone() then o = PlainOutline(rowW, rowH, E, withPet and { h = petH } or nil)
	else o = BronzeOutline(rowW, rowH, E, withPet and { h = petH } or nil, grow) end
	tray:SetFrameLevel(math.max(1, layout.level - 3))
	tray:ClearAllPoints()
	tray:SetPoint("TOPLEFT", row1, "TOPLEFT")
	tray:Show()
	-- The pet row: out from behind your bar, in the bronze frame's slot or (None) PLAIN_GAP past your bar.
	if withPet then
		local r = o.petRow
		pet:ClearAllPoints()
		pet:SetPoint(under and "TOPLEFT" or "BOTTOMLEFT", row1, layout.anchor, r.x, Y(r.d - slide))
		pet:SetSize(r.w, petH)
		pet:SetFrameLevel(math.max(1, layout.level - 1))
		pet:SetAlpha(petAlpha * XPFrame.FoldAlpha())
	end
	-- the fold's opacity on both looks (1 without Fold away)
	tray:SetAlpha(XPFrame.FoldAlpha())
	if bar then bar:SetAlpha(XPFrame.FoldAlpha()) XPFrame.HitReach(bar, under) end
	if pet then XPFrame.HitReach(pet, under) end
	-- None draws nothing of the tray: the bronze frame's pieces step aside.
	if o.plain then HideBronze() else DrawBronze(o, withPet and o.petRow or nil) end
	-- Rings: yours at your row's left end, the pet's at its row's.
	PlaceRing("player", playerShown and o.rimRow or nil)
	if playerShown then
		PlaceRing("pet", withPet and o.petRow or nil, -slide, petAlpha, petRingScale)
	else
		PlaceRing("pet", o.rimRow)
	end
	if ns.XPBar and ns.XPBar.SetTextInset then
		local inset = 0
			-- Past the ring's right edge (its size and X offset), measured from the bar's left end.
		local ring = rings.player
		if playerShown and ring.want and ring.x then inset = math.max(0, math.floor(ring.x + ring.size / 2 + 0.5)) end
		ns.XPBar.SetTextInset(inset)
	end
	-- The pet bar's centre: on its own row, or the first row when it has the frame alone.
	local petCx = (withPet and o.petRow.x + o.petRow.w / 2) or ((not playerShown and petShown) and rowW / 2) or nil
	edge = { row1 = row1, anchor = layout.anchor, under = under, level = tray:GetFrameLevel(), depth = o.depth, cx = rowW / 2,
		E = E, maxW = o.maxW, outer = o.outer, rowW = rowW, petCx = petCx,
		plateL = o.plateL, plateR = o.plateR, plateOuter = o.plateOuter, tabFreeL = o.tabFreeL, tabR = o.tabR }
	if ns.XPInfo then ns.XPInfo.Place() end -- the hover panels follow the pet's row and the side
end

-- For the hover panels (XPInfo.lua): where the frame's centre-side edge is now, or nil while the frame is hidden.
-- { row1, anchor, under, level (the tray's), depth (from the screen edge to the frame's centre-side edge, past the
-- pet's row when it is out), outer (that edge, where the panels hang from), cx (the first row's centre), rowW (its
-- width), petCx (the pet bar's centre, nil without one), E (the row's gap to the screen edge), maxW, plateL / plateR
-- (the ends of the straight edge along your bar: the plate), plateOuter (that edge's depth, the pet's row aside),
-- tabFreeL / tabR (with the pet's row out: the plate is free from there to plateR; the right end of the pet row's own
-- edge) }. XPFrame.Y turns a depth into the y offset on row1's anchor.
function XPFrame.Edge()
	if not (tray and tray:IsShown() and edge) then return nil end
	return edge
end
function XPFrame.Y(e, d)
	if e.under then return -(d - (e.E or 0)) end
	return d - (e.E or 0)
end

--------------------------------------------------------------------------------
-- The pet row coming and going
--------------------------------------------------------------------------------

-- A ring's face from its unit (the game's portrait; black while it has none).
local function Portrait(key)
	local ring = rings[key]
	if ring and ring.want then
		local ok = pcall(SetPortraitTexture, ring.face, ring.unit)
		if not ok then ring.face:SetColorTexture(0, 0, 0, 1) end
	end
end
XPFrame.Portrait = Portrait

-- Lands the pet row where its target is now (combat, Reduce motion, no room for motion).
local function LandPet()
	local pet = PetBarFrame()
	Motion.Stop(XPFrame, "grow")
	Motion.Stop(XPFrame, "row")
	petRingScale = 1
	if petTarget then
		grow, slide, petAlpha = 1, 0, 1
		if pet then pet:Show() end
	else
		grow, slide, petAlpha = 0, 0, 0
		if pet then pet:Hide() end
	end
end

-- The rings wanted again as the pet bar comes or goes (0.98.9, self-test xp.pet: "the pet's portrait ring: not
-- visible"): RingWanted reads the pet bar on screen, and only a settings pass (ApplyPortraits) asked it - so with
-- Portraits Both or With pet set while no pet bar showed, a pet bar coming later came without its ring (and With pet
-- without yours) until the next settings change. The pet's ring has no fade of its own: it comes and goes with the
-- pet row (Layout's petAlpha); yours fades as a portrait turned on or off (animate: a summon / dismiss seen).
local function SyncPetRing(animate)
	for _, key in ipairs({ "pet", "player" }) do
		local ring = rings[key]
		local want = ring and (On() and RingWanted(key) or false)
		if ring and want ~= (ring.want or false) then
			ring.want = want
			if want then Portrait(key) end
			Motion.Stop(ring, "fade")
			local target = want and 1 or 0
			if key == "pet" or not animate or Instant() then
				ring.alpha, ring.scale = target, 1
			elseif want then
				Motion.Run(ring, "fade", FADE_IN, 0, function(p) ring.alpha, ring.scale = p, 0.92 + 0.08 * p XPFrame.Layout() end, nil, Motion.EaseOut)
			else
				local from = ring.alpha
				Motion.Run(ring, "fade", FADE_OUT, 0, function(p) ring.alpha = from * (1 - p) XPFrame.Layout() end, nil, EaseIn)
			end
		end
	end
end

-- The pet bar wanted on screen (on) or not; animate: a summon / dismiss the player saw happen.
function XPFrame.SetPet(on, animate)
	if not tray then Build() end
	on = on and true or false
	local pet = PetBarFrame()
	if not pet then return end
	local changed = on ~= petTarget
	petTarget = on
	if on then Portrait("pet") end
	local bar = PlayerBar()
	local playerShown = bar and bar:IsShown()
	if not changed or not animate or Instant() or not playerShown then
		if changed or not animate then LandPet() end
		SyncPetRing()
		XPFrame.Layout()
		return
	end
	if on then
		pet:Show()
		SyncPetRing()
		local g0 = grow
		Motion.Run(XPFrame, "grow", SUMMON_GROW, 0, function(p) grow = g0 + (1 - g0) * p XPFrame.Layout() end, nil, Motion.EaseOut)
		local a0 = petAlpha
		Motion.Run(XPFrame, "row", SUMMON_ROW, ROW_DELAY, function(p)
			slide, petAlpha = 4 * (1 - p), a0 + (1 - a0) * p
			petRingScale = 0.92 + 0.08 * p
			XPFrame.Layout()
		end, nil, Motion.EaseOut)
	else
		local a0 = petAlpha
		petRingScale = 1
		Motion.Run(XPFrame, "row", DISMISS_ROW, 0, function(p)
			slide, petAlpha = 3 * p, a0 * (1 - p)
			XPFrame.Layout()
		end, nil, EaseIn)
		local g0 = grow
		Motion.Run(XPFrame, "grow", DISMISS_GROW, ROW_DELAY, function(p) grow = g0 * (1 - p) XPFrame.Layout() end, function()
			grow, slide, petAlpha = 0, 0, 0
			pet:Hide()
			SyncPetRing()
			XPFrame.Layout()
		end, EaseInOut)
	end
end

function XPFrame.PetTarget() return petTarget end
function XPFrame.Grow() return grow end
function XPFrame.Slide() return slide end

--------------------------------------------------------------------------------
-- Portraits
--------------------------------------------------------------------------------

local function ApplyPortraits(animate)
	for _, key in ipairs({ "player", "pet" }) do
		local ring = rings[key]
		local want = On() and RingWanted(key)
		local was = ring.want
		ring.want = want
		if want then Portrait(key) end
		-- The ring's own share; the pet's also follows the pet row on screen (Layout multiplies them).
		local target = want and 1 or 0
		Motion.Stop(ring, "fade")
		if want == was or not animate or Instant() then
			ring.alpha, ring.scale = target, 1
		elseif want then
			Motion.Run(ring, "fade", FADE_IN, 0, function(p) ring.alpha, ring.scale = target * p, 0.92 + 0.08 * p XPFrame.Layout() end, nil, Motion.EaseOut)
		else
			local from = ring.alpha
			Motion.Run(ring, "fade", FADE_OUT, 0, function(p) ring.alpha = from * (1 - p) XPFrame.Layout() end, nil, EaseIn)
		end
	end
	XPFrame.Layout()
end

--------------------------------------------------------------------------------
-- Events and settings
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local registered = false

-- UNIT_PET a frame later (ns.PetEventsLater, rulebook "Events fired inside a secure call"): the pet's face is drawn in
-- an execution of our own, never in the dispatch Blizzard's pet bar shares (audit 2026-11-11).
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, unit)
	if event == "PLAYER_REGEN_DISABLED" then
		-- Nothing but the fills moves in combat: what runs lands now.
		LandPet()
		for _, ring in pairs(rings) do
			Motion.Stop(ring, "fade")
			ring.alpha, ring.scale = ring.want and 1 or 0, 1
		end
		XPFrame.Layout()
		return
	end
	if event == "UNIT_PORTRAIT_UPDATE" or event == "UNIT_MODEL_CHANGED" then
		if unit == "player" then Portrait("player") elseif unit == "pet" then Portrait("pet") end
		return
	end
	if event == "UNIT_PET" then
		Portrait("pet")
		return
	end
	-- PLAYER_ENTERING_WORLD, DISPLAY_SIZE_CHANGED, UI_SCALE_CHANGED: faces again, the side and the edge may have moved.
	Portrait("player")
	Portrait("pet")
	XPFrame.Layout()
end)))

local EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }
local UNIT_EVENTS = { "UNIT_PORTRAIT_UPDATE", "UNIT_MODEL_CHANGED" }

local function Register(on)
	if on == registered then return end
	registered = on
	for _, event in ipairs(EVENTS) do
		if on and (not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event)) then
			events:RegisterEvent(event)
		elseif not on then
			events:UnregisterEvent(event)
		end
	end
	for _, event in ipairs(UNIT_EVENTS) do
		if on and (not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event)) then
			events:RegisterUnitEvent(event, "player", "pet")
		elseif not on then
			events:UnregisterEvent(event)
		end
	end
	if on then events:RegisterUnitEvent("UNIT_PET", "player") else events:UnregisterEvent("UNIT_PET") end
end

-- XPBar.lua hands over the settings (animate: a change the player just made on the page).
function XPFrame.Refresh(settings, animate)
	db = settings
	if not tray then Build() end
	-- Fold away switched on: folded at rest (unless the pointer is on a bar); off: out
	Motion.Stop(XPFrame, "fold")
	if FoldOn() then fold = (ns.XPBar and ns.XPBar.Hovering and ns.XPBar.Hovering()) and 0 or 1 else fold = 0 end
	Register(On())
	ApplyPortraits(animate)
	XPFrame.Layout()
end

-- For the harness and the self-test.
function XPFrame.Tray() return tray end
function XPFrame.Rings() return rings end
function XPFrame.Settings() return Settings() end
XPFrame.GROOVE_X, XPFrame.GROOVE_Y, XPFrame.PET_SHARE = GROOVE_X, GROOVE_Y, PET_SHARE
