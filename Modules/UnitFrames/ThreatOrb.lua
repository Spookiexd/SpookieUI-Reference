-- Unit frames > Threat orb (docs/mockups/threat-orb.html, variant A "Liquid light", the user's pick 2026-10-07): your
-- threat on the target (and/or focus) as a level of light inside its portrait ring - a translucent body that rises
-- with your share of the pull point, a calm double wave on its surface, motes drifting up through it, the ring warming
-- from 80 %, Blizzard's threat colours by level, a number from 50 %. It shows while someone else holds the mob (a tank,
-- your pet) and goes when you take it: the crest (a ring swells off the rim, 360 ms) and the orb fades.
--
-- What it reads: scaledPercentage from UnitDetailedThreatSituation("player", unit) - 100 = you pull aggro. Shown only
-- in combat, on a hostile NPC that is alive, while a value comes back and isTanking is false (ThreatOrb.Decide, pure).
-- On Forever the threat API answers nothing while solo (/spookie threatprobe 2026-10-07: UnitDetailedThreatSituation
-- nil for you and your pet, not secret): the orb then never shows. It is for groups.
--
-- Three paths, as the threat meter (Modules/Combat/Threat.lua):
--   readable  everything below; Lua tweens colour, number and rim along the level (<= 400 ms, Motion), then stops.
--   secret    (ShouldUnitThreatValuesBeSecret) Lua compares nothing. The fill: StatusBar:SetValue(secret) with the
--             engine's ExponentialEaseOut. The number: SetFormattedText("%.0f%%", secret). Aggro: the aggro layer's
--             SetAlphaFromBoolean(isTanking, 0, 1). Colour: BodyHeat.tga (colour baked by height); surface, band and
--             motes in one pale light. Gates (spec 2): a narrow StatusBar fed the same secret (min X - 0.5, max X + 0.5)
--             whose fill texture a clipping frame is anchored to - the number lives in one at 50 %, the rim in one at
--             80..100 % (revealed bottom-up), the whole orb in one at Hide below X. The engine draws them, so they
--             snap at X (no fade: nothing in Lua knows when X is crossed); the gate bar eases like the fill, so the
--             snap lands when the drawn level reaches X. No crest, no drain (no Lua knows the value).
--   hidden    nothing comes back: no orb.
-- Hide below X (readable): the orb fades in over 300 ms (ease-out) when your threat reaches X and out over 400 ms
-- (ease-in) when it drops under X - 2 (a 2-point band, so a level sitting on X does not flicker).
--
-- Frames (spec 3): a child frame of ours on TargetFrame / FocusFrame centred on the portrait's mask, levels counted from the
-- portrait container's; nothing is written on Blizzard's frames, nothing of Blizzard's is anchored to ours, no mouse.
-- Motion (docs/DESIGN.md "Combat status motion"): the waves are TextureCoordTranslation loops and the motes Translation
-- + Alpha loops (animation groups, C-side: no Lua per frame when settled); level, colour, number and fades are short
-- Motion tweens. Reduce motion makes it static (still line, no motes, no crest, every change instant).
-- Cost: threat events only in combat; one redraw per 0.1 s at most; a level tween's steps write only the colours that
-- moved and the number when its rounded value changed (PaintLevel), the settings' look is painted apart (PaintLook).
local _, ns = ...

local Motion = ns.Motion
local Guard = ns.Guard("threat orb")
local issecret = issecretvalue or function() return false end

local TO = {}
ns.ThreatOrb = TO

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\ThreatOrb\\"
local WHITE = "Interface\\Buttons\\WHITE8x8"

-- Geometry (units): the hole is Blizzard's portrait mask, 57 across (TargetFrame.xml: the 58 portrait, its CircleMask
-- 1 in from the top and the right). The textures are drawn in proportion (docs/make-threat-orb.js: hole 51, ring 60,
-- frame 72), so the rest scales with it: the ring 67 lands on Blizzard's gold ring (58 to 67 across, measured on the
-- live target frame 2026-10-16, report 20261016-113617: "...").
local R, SIZE, HOLE, RING = 28.5, 80, 57, 67
local SURFACE_H = 9
-- Look (spec 5, variant A): alphas before the glow multiplier.
local BODY_ALPHA, BAND_ALPHA, LINE_ALPHA, WAVE_ALPHA, MOTE_ALPHA, RIM_ALPHA, CREST_ALPHA = 0.42, 0.4, 0.85, 0.55, 0.85, 0.9, 0.9
local FLASH = 0.8 -- the body flashes x1.8 at the crest
-- Motion (the mockup's motion table).
local TAU, SETTLE = 0.11, 0.4          -- the level's ease (exponential, settles in about 330 ms)
local APPEAR, LEAVE = 0.2, 0.24        -- fade in ease-out / drain and fade out ease-in
local GATE_IN, GATE_OUT = 0.3, 0.4     -- Hide below: in ease-out / out ease-in
local NUM_IN, NUM_OUT = 0.2, 0.15      -- the number's fade
local NUM_ON, NUM_OFF = 50, 47         -- Above 50 %: on at 50, off under 47
local HIDE_BAND = 2                    -- Hide below X: off under X - 2
local CREST_TIME, CREST_FADE_AT, CREST_FLASH = 0.36, 0.12, 0.16
local CREST_SCALE = 1.22
local BATCH = 0.1
local WAVES = { { file = "Wave", period = 9, dir = 1 }, { file = "Wave2", period = 14, dir = -1 } }
local MOTE_X = { -12, 7, -3, 15, -17, 2 }
local MOTE_SIZE, MOTE_RISE, MOTE_TIME, MOTE_IN, MOTE_OUT, MOTE_STAGGER = 6, 54, 5.5, 0.6, 0.8, 0.917

--------------------------------------------------------------------------------
-- Colours: Blizzard's GetThreatStatusColor(0..3), asked once with plain indices, blended by level
--------------------------------------------------------------------------------

local FALLBACK = { [0] = { 0.69, 0.69, 0.69 }, [1] = { 1, 1, 0.47 }, [2] = { 1, 0.6, 0 }, [3] = { 1, 0, 0 } }
local function StatusColour(index)
	if GetThreatStatusColor then
		local ok, r, g, b = pcall(GetThreatStatusColor, index)
		if ok and type(r) == "number" and type(g) == "number" and type(b) == "number" and not (issecret(r) or issecret(g) or issecret(b)) then
			return { r, g, b }
		end
	end
	return FALLBACK[index]
end
local STOPS = {
	{ 0, StatusColour(0) }, { 30, StatusColour(0) }, { 60, StatusColour(1) }, { 85, StatusColour(2) }, { 100, StatusColour(3) },
}

local function Clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

-- The colour of a level (0..100): grey to 30 %, yellow 60, orange 85, red 100.
local function Ramp(v)
	v = Clamp(v, 0, 100)
	for i = 2, #STOPS do
		local b = STOPS[i]
		if v <= b[1] then
			local a = STOPS[i - 1]
			local k = (b[1] > a[1]) and (v - a[1]) / (b[1] - a[1]) or 0
			return a[2][1] + (b[2][1] - a[2][1]) * k, a[2][2] + (b[2][2] - a[2][2]) * k, a[2][3] + (b[2][3] - a[2][3]) * k
		end
	end
	local last = STOPS[#STOPS][2]
	return last[1], last[2], last[3]
end

local function Lighten(r, g, b, k) return r + (1 - r) * k, g + (1 - g) * k, b + (1 - b) * k end

-- Colour strength: 0 is white light, 1 Blizzard's colours, more pushes them further from their grey.
local function Saturate(r, g, b, k)
	if k == 1 then return r, g, b end
	local grey = 0.3 * r + 0.59 * g + 0.11 * b
	return Clamp(grey + (r - grey) * k, 0, 1), Clamp(grey + (g - grey) * k, 0, 1), Clamp(grey + (b - grey) * k, 0, 1)
end

local function Smooth(a, b, v)
	local t = Clamp((v - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local function Linear(t) return t end
local function EaseIn(t) return t * t * t end
local EaseOut = Motion.EaseOutStrong

TO.Ramp = Ramp

--------------------------------------------------------------------------------
-- Settings (they live in the unitFrames module: the orb is a section of the Unit frames page)
--------------------------------------------------------------------------------

local db -- the unitFrames settings

local function Setting(key, fallback)
	local value = db and db[key]
	if value == nil then return fallback end
	return value
end
local function Glow() return Clamp(Setting("orbGlow", 100) / 100, 0, 2) end
local function ColourK() return Clamp(Setting("orbColour", 100) / 100, 0, 2) end
local function WaveK() return Clamp(Setting("orbWave", 100) / 100, 0, 2) end
local function MoteCount() return Clamp(math.floor(Setting("orbMotes", 6) + 0.5), 0, #MOTE_X) end
-- Full: waves and motes; Calm: waves; Still: nothing ambient, no crest. Reduce motion is Still.
local function MotionMode()
	if Motion.reduced then return "still" end
	local mode = Setting("orbMotion", "full")
	if mode ~= "calm" and mode ~= "still" then mode = "full" end
	return mode
end
local function Interpolation()
	local enum = Enum and Enum.StatusBarInterpolation
	if Motion.reduced or type(enum) ~= "table" then return nil end
	return enum.ExponentialEaseOut
end
local function SetBarValue(bar, value)
	local interpolation = Interpolation()
	if interpolation then bar:SetValue(value, interpolation) else bar:SetValue(value) end
end
local function A(v) return Clamp(v, 0, 1) end

--------------------------------------------------------------------------------
-- The rule (pure): what an orb does with what the game gave
--------------------------------------------------------------------------------

-- input: show (the option covers this unit), combat, exists, hostile (an NPC you can attack), dead, value (scaled %:
-- a number, a secret or nil), tanking (true/false/secret/nil), was ("shown"/"hidden"), fresh (a new mob since it
-- showed), numberMode ("above"/"always"/"never"), numberWas, hideBelow (0 = off), gateWas.
-- Returns { state = "hidden" | "show" | "crest" | "drain", secret, number = true/false/"gate", gate = true/false/"gate",
-- aggroGate = true when isTanking is secret (the engine hides it) }. Secret values are never compared here.
-- out (optional): a table to fill instead of a new one (the live orbs reuse one per unit).
local function LeaveAs(out, leaving, kind)
	out.state = leaving and kind or "hidden"
	return out
end

function TO.Decide(i, out)
	if out then
		out.state, out.number, out.gate, out.aggroGate = "hidden", false, false, nil
	else
		out = { state = "hidden", number = false, gate = false }
	end
	local value, tanking = i.value, i.tanking
	local secretValue = issecret(value)
	out.secret = secretValue
	local leaving = i.was == "shown" and not i.fresh
	if not (i.show and i.exists and i.hostile) then return out end -- no mob, or another one: at once, no drain
	if i.dead or not i.combat then return LeaveAs(out, leaving, "drain") end
	if type(value) == "nil" then return LeaveAs(out, leaving, "drain") end -- off its threat list, or the game gives nothing
	if not secretValue and type(value) ~= "number" then return LeaveAs(out, leaving, "drain") end
	if issecret(tanking) then
		out.aggroGate = true
	elseif tanking == true then
		return LeaveAs(out, leaving, "crest") -- you have it now
	end
	out.state = "show"
	local mode = i.numberMode
	if mode == "never" then out.number = false
	elseif mode == "always" then out.number = true
	elseif secretValue then out.number = "gate"
	else out.number = (i.numberWas and value >= NUM_OFF) or value >= NUM_ON end
	local x = tonumber(i.hideBelow) or 0
	if x <= 0 then out.gate = true
	elseif secretValue then out.gate = "gate"
	else out.gate = (i.gateWas and value >= x - HIDE_BAND) or value >= x end
	return out
end

--------------------------------------------------------------------------------
-- An orb: our frames on a portrait
--------------------------------------------------------------------------------

local orbs = {}     -- unit -> orb (the real frames: "target", "focus")
local preview       -- the options preview's orb
local redraws = 0   -- for the harness: batching
local boolScale     -- SetAlphaFromBoolean's alpha scale on this client (1, or 255 if it takes bytes)

local function HoleMask(frame, root)
	local mask = frame:CreateMaskTexture()
	mask:SetTexture(MEDIA .. "Mask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetSize(HOLE, HOLE)
	mask:SetPoint("CENTER", root, "CENTER", 0, 0)
	return mask
end

local function Layer(frame, layer, sub, file, w, h, mask, wrap)
	local texture = frame:CreateTexture(nil, layer, nil, sub or 0)
	if wrap then texture:SetTexture(MEDIA .. file, "REPEAT", "CLAMP") else texture:SetTexture(MEDIA .. file) end
	texture:SetBlendMode("ADD")
	if w then texture:SetSize(w, h) end
	if mask then texture:AddMaskTexture(mask) end
	return texture
end

local function AlphaAnim(group, from, to, duration, delay, smoothing)
	local anim = group:CreateAnimation("Alpha")
	anim:SetFromAlpha(from)
	anim:SetToAlpha(to)
	anim:SetDuration(duration)
	if delay and delay > 0 then anim:SetStartDelay(delay) end
	anim:SetSmoothing(smoothing or "NONE")
	return anim
end

-- anchor: the portrait's mask (the hole's centre); level(): the frame level the orb sits on (the portrait container's
-- + 3: over the ring art); circle: Blizzard's level circle, cut out of the orb (nil: none).
local function Build(parent, anchor, level, circle)
	local o = { anchor = anchor, levelOf = level, state = "hidden", level = 0, numberOn = false, gateOn = true, groups = {}, tints = {} }
	local root = CreateFrame("Frame", nil, parent)
	o.root = root
	root:SetSize(SIZE, SIZE)
	root:EnableMouse(false)
	root:SetFrameLevel(math.max(parent:GetFrameLevel(), level()))
	root:Hide()
	if anchor then root:SetPoint("CENTER", anchor, "CENTER", 0, 0) else root:SetPoint("CENTER") end

	-- The crest rides the root: it is not faded with the orb (it is the moment the orb goes).
	o.crest = Layer(root, "OVERLAY", 2, "Crest", RING, RING)
	o.crest:SetPoint("CENTER")
	o.crest:SetAlpha(0)
	o.crestGroup = o.crest:CreateAnimationGroup()
	local scale = o.crestGroup:CreateAnimation("Scale")
	scale:SetScaleFrom(1, 1)
	scale:SetScaleTo(CREST_SCALE, CREST_SCALE)
	scale:SetOrigin("CENTER", 0, 0)
	scale:SetDuration(CREST_TIME)
	scale:SetSmoothing("OUT")
	o.crestAlpha = AlphaAnim(o.crestGroup, CREST_ALPHA, 0, CREST_TIME, 0, "OUT")

	-- fade: appear / leave; aggro: the engine's isTanking gate; gate: Hide below (a fade, or the engine's clip).
	o.fade = CreateFrame("Frame", nil, root)
	o.fade:SetAllPoints(root)
	o.aggro = CreateFrame("Frame", nil, o.fade)
	o.aggro:SetAllPoints(root)
	o.gate = CreateFrame("Frame", nil, o.aggro)
	o.gate:SetAllPoints(root)
	o.gate:SetClipsChildren(true)

	-- 1 the body: a StatusBar filling up (the texture is cut, not squeezed), under the hole mask
	local bar = CreateFrame("StatusBar", nil, o.gate)
	o.bar = bar
	bar:SetSize(HOLE, HOLE)
	bar:SetPoint("CENTER", root, "CENTER", 0, 0)
	bar:SetOrientation("VERTICAL")
	bar:SetMinMaxValues(0, 100)
	bar:SetStatusBarTexture(MEDIA .. "Body")
	bar:SetValue(0)
	o.fill = bar:GetStatusBarTexture()
	o.fill:SetBlendMode("ADD")
	local barMask = HoleMask(bar, root)
	o.fill:AddMaskTexture(barMask)
	o.flash = Layer(bar, "ARTWORK", 1, "Body", nil, nil, barMask)
	o.flash:SetAllPoints(o.fill)
	o.flash:SetAlpha(0)
	o.flashGroup = o.flash:CreateAnimationGroup()
	o.flashAlpha = AlphaAnim(o.flashGroup, FLASH * BODY_ALPHA, 0, CREST_FLASH, 0, "OUT")

	-- the liquid: everything below the surface (ends at the fill's top)
	o.liquid = CreateFrame("Frame", nil, o.gate)
	o.liquid:SetPoint("TOPLEFT", o.fill, "TOPLEFT", 0, 0)
	o.liquid:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
	o.liquid:SetClipsChildren(true)
	local liquidMask = HoleMask(o.liquid, root)
	o.band = Layer(o.liquid, "ARTWORK", 0, "Band", HOLE, 11, liquidMask)
	o.band:SetPoint("TOP", o.liquid, "TOP", 0, 0)
	-- 4 motes: each rises 54 units in 5.5 s, fades in 0.6 s and out 0.8 s, staggered 0.92 s (Play's offset)
	o.motes = {}
	for index, x in ipairs(MOTE_X) do
		local mote = Layer(o.liquid, "ARTWORK", 2, "Mote", MOTE_SIZE, MOTE_SIZE, liquidMask)
		mote:SetPoint("CENTER", root, "CENTER", x, -(R + 2))
		mote:SetAlpha(0)
		local group = mote:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local rise = group:CreateAnimation("Translation")
		rise:SetOffset(0, MOTE_RISE)
		rise:SetDuration(MOTE_TIME)
		local fadeIn = AlphaAnim(group, 0, MOTE_ALPHA, MOTE_IN, 0)
		local fadeOut = AlphaAnim(group, MOTE_ALPHA, 0, MOTE_OUT, MOTE_TIME - MOTE_OUT)
		o.motes[index] = { texture = mote, group = group, fadeIn = fadeIn, fadeOut = fadeOut, offset = ((index - 1) * MOTE_STAGGER) % MOTE_TIME }
		o.groups[#o.groups + 1] = group
	end

	-- 2 + 3 the surface: a line on the level, two waves drifting apart (texture coordinate loops)
	o.surface = CreateFrame("Frame", nil, o.gate)
	o.surface:SetSize(HOLE, SURFACE_H)
	o.surface:SetPoint("CENTER", o.fill, "TOP", 0, 0)
	local surfaceMask = HoleMask(o.surface, root)
	o.line = Layer(o.surface, "ARTWORK", 0, "Line", nil, nil, surfaceMask)
	o.line:SetPoint("LEFT", o.surface, "LEFT", 0, 0)
	o.line:SetPoint("RIGHT", o.surface, "RIGHT", 0, 0)
	o.line:SetHeight(SURFACE_H)
	o.waves = {}
	for index, spec in ipairs(WAVES) do
		local wave = Layer(o.surface, "ARTWORK", index, spec.file, nil, nil, surfaceMask, true)
		wave:SetPoint("LEFT", o.surface, "LEFT", 0, 0)
		wave:SetPoint("RIGHT", o.surface, "RIGHT", 0, 0)
		wave:SetHeight(SURFACE_H)
		wave:SetTexCoord(0, 1, 0, 1)
		local group = wave:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local drift = group:CreateAnimation("TextureCoordTranslation")
		if drift.SetOffset then drift:SetOffset(spec.dir, 0) end -- not on every client: the waves then stand still
		drift:SetDuration(spec.period)
		o.waves[index] = { texture = wave, group = group }
		o.groups[#o.groups + 1] = group
	end

	-- 5 the rim from 80 % (unmasked: it is the ring's own light), in a clip frame the secret path gates
	o.rimClip = CreateFrame("Frame", nil, o.gate)
	o.rimClip:SetAllPoints(root)
	o.rimClip:SetClipsChildren(true)
	o.rim = Layer(o.rimClip, "ARTWORK", 0, "Rim", RING, RING)
	o.rim:SetPoint("CENTER", root, "CENTER", 0, 0)
	o.rim:SetAlpha(0)

	-- 10 the number: Blizzard's large highlight font (Friz Quadrata) at 13 with an outline, white
	o.numClip = CreateFrame("Frame", nil, o.gate)
	o.numClip:SetAllPoints(root)
	o.numClip:SetClipsChildren(true)
	o.number = o.numClip:CreateFontString(nil, "OVERLAY")
	local file = _G.GameFontHighlightLarge and _G.GameFontHighlightLarge.GetFont and _G.GameFontHighlightLarge:GetFont()
	if type(file) ~= "string" or issecret(file) then file = ns.Style.GAME_FONT end
	o.number:SetFont(file, 13, "OUTLINE")
	local white = _G.HIGHLIGHT_FONT_COLOR
	if white and white.GetRGB then o.number:SetTextColor(white:GetRGB()) else o.number:SetTextColor(1, 1, 1) end
	o.number:SetPoint("CENTER", root, "CENTER", 0, 1)
	o.number:SetAlpha(0)
	o.number:SetText("")

	-- Blizzard's level circle sits over the ring's lower right (Blizzard draws it over the portrait): cut out of every
	-- texture, so the light stays on the portrait and its ring (report 20261016-113617: "..."). A mask per frame on the circle's rect, white outside it (CLAMPTOWHITE, as the XP bar's round ends).
	if circle then
		local function Bite(frame, ...)
			local mask = frame:CreateMaskTexture()
			mask:SetTexture(MEDIA .. "LevelBite", "CLAMPTOWHITE", "CLAMPTOWHITE")
			mask:SetAllPoints(circle)
			for i = 1, select("#", ...) do select(i, ...):AddMaskTexture(mask) end
		end
		local motes, waves = {}, {}
		for index, mote in ipairs(o.motes) do motes[index] = mote.texture end
		for index, wave in ipairs(o.waves) do waves[index] = wave.texture end
		Bite(root, o.crest)
		Bite(bar, o.fill, o.flash)
		Bite(o.liquid, o.band, unpack(motes))
		Bite(o.surface, o.line, unpack(waves))
		Bite(o.rimClip, o.rim)
	end
	return o
end

-- Every layer's level from the root's, the root's from the portrait container's (rulebook: levels relative).
local function Relevel(o)
	local base = math.max(o.root:GetParent():GetFrameLevel(), o.levelOf())
	if o.root:GetFrameLevel() ~= base then o.root:SetFrameLevel(base) end
	local order = { o.fade, o.aggro, o.gate, o.bar, o.liquid, o.surface, o.rimClip, o.numClip }
	for index, frame in ipairs(order) do frame:SetFrameLevel(base + index) end
end

-- A gate for the secret path: a bar fed the secret, its fill texture the clip frame's edge.
local function GateBar(o, key, vertical, lo, hi)
	local bar = o[key]
	if not bar then
		bar = CreateFrame("StatusBar", nil, o.root)
		bar:SetStatusBarTexture(WHITE)
		bar:SetStatusBarColor(0, 0, 0, 0)
		if vertical then
			bar:SetOrientation("VERTICAL")
			bar:SetSize(RING, RING)
			bar:SetPoint("CENTER", o.root, "CENTER", 0, 0)
		else
			bar:SetAllPoints(o.root)
		end
		o[key] = bar
	end
	bar:SetMinMaxValues(lo, hi)
	bar:Show()
	return bar
end

local function ClipTo(clip, bar, vertical)
	local fill = bar:GetStatusBarTexture()
	clip:ClearAllPoints()
	if vertical then
		clip:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
		clip:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
	else
		clip:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
		clip:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
	end
end

local function Unclip(o, clip)
	clip:ClearAllPoints()
	clip:SetAllPoints(o.root)
end

local function HideGates(o)
	for _, key in ipairs({ "hideGateBar", "numGateBar", "rimGateBar" }) do
		if o[key] then o[key]:Hide() end
	end
end

-- SetAlphaFromBoolean takes "SingleColorValue" alphas (the API docs' default is 255): measured once with a plain
-- boolean on our own frame, so the secret call gets the scale this client uses.
local function BoolScale(frame)
	if boolScale then return boolScale end
	boolScale = 1
	if frame.SetAlphaFromBoolean then
		local ok = pcall(frame.SetAlphaFromBoolean, frame, false, 0, 1)
		local alpha = ok and frame:GetAlpha()
		if type(alpha) == "number" and not issecret(alpha) and alpha > 0 and alpha < 0.5 then boolScale = 255 end
	end
	frame:SetAlpha(1)
	return boolScale
end

--------------------------------------------------------------------------------
-- Painting
--------------------------------------------------------------------------------

-- Split in two (audit #7): the look that follows the settings is painted when the orb appears and when a setting
-- changed; only what follows the level is painted on every step of the level's tween, and a colour that moved less
-- than 1/255 since its last write is not written again.
local lookGen = 0 -- bumped by TO.Refresh: every orb repaints its look before its next level
local STEP = 1 / 255
local abs = math.abs

-- The level's colour, or the secret path's pale light (v nil), at the Colour strength.
local function BodyColour(v, ck)
	local r, g, b
	if v then
		r, g, b = Ramp(v)
	else
		r, g, b = Lighten(1, 1, 0.47, 0.35) -- the pale light over the heat body
	end
	return Saturate(r, g, b, ck)
end

-- Writes region:method(r, g, b[, a]) unless every component is within 1/255 of the last write under key. force: the
-- secret path, which writes everything (as before) and leaves nothing to skip against.
local function Tint(o, key, region, method, r, g, b, a, force)
	local last = o.tints[key]
	if force then
		o.tints[key] = nil
	elseif last and abs(last[1] - r) < STEP and abs(last[2] - g) < STEP and abs(last[3] - b) < STEP
		and abs(last[4] - (a or 1)) < STEP then
		return
	else
		if not last then last = {} o.tints[key] = last end
		last[1], last[2], last[3], last[4] = r, g, b, a or 1
	end
	if a then region[method](region, r, g, b, a) else region[method](region, r, g, b) end
end

-- Everything that does not follow the level: wave heights and strength, the motes' and crest's fade alphas, the
-- line or the waves, the opacity. Stamped with the settings generation and Reduce motion (set outside TO.Refresh).
local function PaintLook(o)
	o.lookGen, o.lookReduced = lookGen, Motion.reduced
	local k = Glow()
	local w = WaveK()
	local still = MotionMode() == "still" or w <= 0
	o.line:SetShown(still)
	for _, wave in ipairs(o.waves) do
		-- Waves: the wave's height is its amplitude (0.5 at the lowest strength, 1.5 at 200 %), its alpha fades below
		-- 100 % (the region's alpha: the level's colour goes on its vertex colour)
		wave.texture:SetHeight(SURFACE_H * (0.5 + 0.5 * w))
		wave.texture:SetAlpha(A(WAVE_ALPHA * LINE_ALPHA * k * math.min(1, w)))
		wave.texture:SetShown(not still)
	end
	for _, mote in ipairs(o.motes) do
		mote.fadeIn:SetToAlpha(A(MOTE_ALPHA * k))
		mote.fadeOut:SetFromAlpha(A(MOTE_ALPHA * k))
	end
	o.crestAlpha:SetFromAlpha(A(CREST_ALPHA * k))
	o.flashAlpha:SetFromAlpha(A(FLASH * BODY_ALPHA * k))
	o.root:SetAlpha(Clamp(Setting("orbOpacity", 100) / 100, 0, 1))
end

-- The motes' tint: set for the level a change heads to (SetLevel), not on every step of its tween - five-unit lights
-- drifting up through the body, ahead of the surface's colour by a third of a second at most.
local function TintMotes(o, v, force)
	local r, g, b = BodyColour(v, ColourK())
	local mr, mg, mb = Lighten(r, g, b, 0.45)
	for index, mote in ipairs(o.motes) do Tint(o, index, mote.texture, "SetVertexColor", mr, mg, mb, nil, force) end
end

-- What follows the level (readable path); v nil is the secret path's look, written in full.
local function PaintLevel(o, v)
	if o.lookGen ~= lookGen or o.lookReduced ~= Motion.reduced then PaintLook(o) end
	local force = v == nil
	local k, ck = Glow(), ColourK()
	local r, g, b = BodyColour(v, ck)
	if v then
		Tint(o, "bar", o.bar, "SetStatusBarColor", r, g, b, A(BODY_ALPHA * k))
	else
		o.tints.bar = nil
		o.bar:SetStatusBarColor(1, 1, 1, A(BODY_ALPHA * k))
		o.fill:SetDesaturation(1 - math.min(1, ck))
		TintMotes(o, nil, true)
	end
	Tint(o, "flash", o.flash, "SetVertexColor", r, g, b, nil, force)
	Tint(o, "band", o.band, "SetVertexColor", r, g, b, A(BAND_ALPHA * k), force)
	local lr, lg, lb = Lighten(r, g, b, 0.35)
	Tint(o, "line", o.line, "SetVertexColor", lr, lg, lb, A(0.8 * LINE_ALPHA * k), force)
	for index, wave in ipairs(o.waves) do Tint(o, "wave" .. index, wave.texture, "SetVertexColor", lr, lg, lb, nil, force) end
	local surface = not v or (v > 0.5 and v < 99.5)
	if surface ~= o.surfaceShown then
		o.surfaceShown = surface
		o.surface:SetShown(surface)
	end
	local rr, rg, rb
	if v then
		rr, rg, rb = Lighten(r, g, b, 0.1)
	else -- the secret rim shows from 80 %: the colour near the pull point
		rr, rg, rb = Ramp(92)
		rr, rg, rb = Saturate(rr, rg, rb, ck)
		rr, rg, rb = Lighten(rr, rg, rb, 0.1)
	end
	Tint(o, "rim", o.rim, "SetVertexColor", rr, rg, rb, nil, force)
	local rimAlpha = A(RIM_ALPHA * k * (v and Smooth(80, 100, v) or 1))
	-- (gone under 80 % means exactly 0, not a last write a hair above it)
	if force or o.rimAlpha == nil or abs(o.rimAlpha - rimAlpha) >= STEP or (rimAlpha == 0) ~= (o.rimAlpha == 0) then
		o.rimAlpha = not force and rimAlpha or nil
		o.rim:SetAlpha(rimAlpha)
	end
	local cr, cg, cb = Lighten(rr, rg, rb, 0.45)
	Tint(o, "crest", o.crest, "SetVertexColor", cr, cg, cb, nil, force)
	if v then
		local shown = math.floor(v + 0.5)
		if shown ~= o.numberShown then
			o.numberShown = shown
			o.number:SetFormattedText("%.0f%%", shown)
		end
	end
end

-- Every write is made again at the next paint (the orb appears, the path changes).
local function Unpaint(o)
	for key in pairs(o.tints) do o.tints[key] = nil end
	o.rimAlpha, o.surfaceShown, o.numberShown = nil, nil, nil
end

-- The readable or the secret look: the body texture and the gates.
local function SetPath(o, secret)
	if o.secret == secret then return end
	o.secret = secret
	Unpaint(o)
	-- the file on the bar's own fill texture: its mask, blend and anchors (liquid, surface, flash) stay
	o.bodyFile = MEDIA .. (secret and "BodyHeat" or "Body")
	o.fill:SetTexture(o.bodyFile)
	if not secret then
		o.fill:SetDesaturation(0)
		HideGates(o)
		Unclip(o, o.gate)
		Unclip(o, o.numClip)
		Unclip(o, o.rimClip)
		o.aggro:SetAlpha(1)
	end
end

--------------------------------------------------------------------------------
-- Motion
--------------------------------------------------------------------------------

local function FadeTo(o, slot, region, to, duration, ease, delay, done)
	local from = region:GetAlpha()
	if from == to and not done and (delay or 0) == 0 then Motion.Stop(o, slot) return end
	Motion.Run(o, slot, duration, delay or 0, function(p) region:SetAlpha(from + (to - from) * p) end, done, ease)
end

-- The waves and the motes, per Motion and the orb's settings; off when the orb is hidden or gated out.
local function Ambient(o, on)
	local mode = MotionMode()
	local waves = on and mode ~= "still" and WaveK() > 0
	for _, wave in ipairs(o.waves) do
		if waves then
			if not wave.group:IsPlaying() then wave.group:Play() end
		elseif wave.group:IsPlaying() then
			wave.group:Stop()
		end
	end
	local count = (on and mode == "full") and MoteCount() or 0
	for index, mote in ipairs(o.motes) do
		if index <= count then
			mote.texture:Show()
			if not mote.group:IsPlaying() then mote.group:Play(false, mote.offset) end
		else
			if mote.group:IsPlaying() then mote.group:Stop() end
			mote.texture:Hide()
		end
	end
	o.ambient = waves or count > 0
end

local function StopAll(o)
	for _, group in ipairs(o.groups) do group:Stop() end
	o.crestGroup:Stop()
	o.flashGroup:Stop()
	o.ambient = false
end

-- At once: no fade (a new mob, no mob, switched off).
local function Hide(o)
	for _, slot in ipairs({ "fade", "level", "number", "gate" }) do Motion.Stop(o, slot) end
	StopAll(o)
	o.root:Hide()
	o.state, o.leaving = "hidden", nil -- the level stays: shown again on the same mob, nothing replays from 0
	o.numberOn = false
end

-- The level, eased: the bar in the engine, colour / rim / number following it in a short tween (readable).
-- Its steps paint only what follows the level (PaintLevel); the motes take the colour the level heads to at once.
local function SetLevel(o, v)
	SetBarValue(o.bar, v)
	TintMotes(o, v)
	local from = o.level or 0
	if Motion.reduced or from == v then
		Motion.Stop(o, "level")
		o.level = v
		PaintLevel(o, v)
		return
	end
	Motion.Run(o, "level", SETTLE, 0, function(p)
		local level = p >= 1 and v or v + (from - v) * math.exp(-p * SETTLE / TAU)
		o.level = level
		PaintLevel(o, level)
	end, nil, Linear)
end

local function Leave(o, kind)
	if o.leaving then return end
	o.leaving = kind
	if kind == "drain" and not o.secret then SetLevel(o, 0) elseif kind == "drain" then SetBarValue(o.bar, 0) end
	o.hideDone = o.hideDone or function() Hide(o) end
	FadeTo(o, "fade", o.fade, 0, LEAVE, EaseIn, 0, o.hideDone)
end

-- 9 the crest: one ring swells off the rim, the body flashes, the orb fades from 120 to 360 ms. Readable path only;
-- with Motion Still / Reduce motion, or while Hide below keeps it out, the orb simply goes.
local function Crest(o)
	if o.leaving then return end
	if o.secret or MotionMode() == "still" or not o.gateOn then return Leave(o, "fade") end
	o.leaving = "crest"
	Motion.Stop(o, "level")
	SetBarValue(o.bar, 100)
	o.level = 100
	TintMotes(o, 100)
	PaintLevel(o, 100)
	o.crestGroup:Stop()
	o.crestGroup:Play()
	o.flashGroup:Stop()
	o.flashGroup:Play()
	o.hideDone = o.hideDone or function() Hide(o) end
	FadeTo(o, "fade", o.fade, 0, CREST_TIME - CREST_FADE_AT, EaseIn, CREST_FADE_AT, o.hideDone)
end

-- Shown with a value: appear, or follow it in place.
local function Present(o, result, value, tanking, fresh)
	local appearing = o.state ~= "shown"
	local returning = o.leaving ~= nil
	if returning then
		o.crestGroup:Stop()
		o.flashGroup:Stop()
		o.leaving = nil
	end
	o.state = "shown"
	SetPath(o, result.secret)
	if appearing then
		Relevel(o)
		o.root:Show()
		o.fade:SetAlpha(0)
		if fresh or o.level == nil then o.level = 0 end
		Unpaint(o)
		PaintLook(o)
		if not o.secret then
			o.bar:SetValue(o.level)
			TintMotes(o, o.level)
			PaintLevel(o, o.level)
		else
			o.bar:SetValue(0)
		end
		o.number:SetAlpha(0)
		o.numberOn = false
		-- Hide below on appearing: where it stands, no fade (the whole orb fades in)
		o.gateOn = result.gate == true or result.gate == "gate"
		o.gate:SetAlpha(o.gateOn and 1 or 0)
		FadeTo(o, "fade", o.fade, 1, APPEAR, EaseOut)
	elseif returning then
		FadeTo(o, "fade", o.fade, 1, APPEAR, EaseOut)
	end
	-- aggro: the engine hides it while a secret isTanking is true
	if result.aggroGate then
		o.aggro:SetAlphaFromBoolean(tanking, 0, BoolScale(o.aggro))
	else
		o.aggro:SetAlpha(1)
	end
	if o.secret then
		SetBarValue(o.bar, value)
		PaintLook(o)
		PaintLevel(o, nil)
		o.number:SetFormattedText("%.0f%%", value)
		o.numberShown = nil -- the engine's text now: the readable path writes its own again
		-- the number: "gate" behind the 50 % gate, else on or off outright
		if result.number == "gate" then
			SetBarValue(GateBar(o, "numGateBar", false, NUM_ON - 0.5, NUM_ON + 0.5), value)
			ClipTo(o.numClip, o.numGateBar, false)
			o.number:SetAlpha(1)
		else
			if o.numGateBar then o.numGateBar:Hide() end
			Unclip(o, o.numClip)
			o.number:SetAlpha(result.number and 1 or 0)
		end
		o.numberOn = result.number
		-- the rim: revealed bottom-up from 80 to 100 %
		SetBarValue(GateBar(o, "rimGateBar", true, 80, 100), value)
		ClipTo(o.rimClip, o.rimGateBar, true)
		-- Hide below: the engine's clip at X (it snaps, see the header)
		if result.gate == "gate" then
			local x = Setting("orbHideBelow", 0)
			SetBarValue(GateBar(o, "hideGateBar", false, x - 0.5, x + 0.5), value)
			ClipTo(o.gate, o.hideGateBar, false)
		else
			if o.hideGateBar then o.hideGateBar:Hide() end
			Unclip(o, o.gate)
		end
		o.gate:SetAlpha(1)
		o.gateOn = true
		Ambient(o, true)
		return
	end
	SetLevel(o, value)
	-- the number: fades in at 50 %, out under 47 % (Above 50 %), or always / never
	if result.number ~= o.numberOn or appearing then
		o.numberOn = result.number
		FadeTo(o, "number", o.number, result.number and 1 or 0, result.number and NUM_IN or NUM_OUT, EaseOut)
	end
	-- Hide below: fades in 300 ms at X, out 400 ms under X - 2
	if result.gate ~= o.gateOn then
		o.gateOn = result.gate
		if result.gate then
			Ambient(o, true)
			FadeTo(o, "gate", o.gate, 1, GATE_IN, EaseOut)
		else
			FadeTo(o, "gate", o.gate, 0, GATE_OUT, EaseIn, 0, function() if not o.gateOn then Ambient(o, false) end end)
		end
	else
		Ambient(o, o.gateOn)
	end
end

local function Apply(o, result, value, tanking, fresh)
	if fresh and o.state == "shown" then Hide(o) end -- another mob: the portrait changed at once
	if result.state == "show" then
		Present(o, result, value, tanking, fresh)
	elseif result.state == "crest" then
		Crest(o)
	elseif result.state == "drain" then
		Leave(o, "drain")
	elseif o.state ~= "hidden" then
		Hide(o)
	end
end

--------------------------------------------------------------------------------
-- What the game gives
--------------------------------------------------------------------------------

local Plain = ns.Plain

local function InFight()
	if InCombatLockdown() then return true end
	local ok, combat = pcall(UnitAffectingCombat, "player")
	return ok and Plain(combat, "boolean") == true
end

-- The orb has its own switch (0.88.9, plan Task 14): it does not need the Unit frames' own switch, and it draws in
-- Blizzard's portrait ring either way.
local function OrbOn()
	return db ~= nil and Setting("orbShow", "target") ~= "off"
end

local function ShowsOn(unit)
	if not db then return false end
	local mode = Setting("orbShow", "target")
	return mode == "both" or mode == unit
end

-- One input and one result table per unit, reused by every update (M3).
local inputs, results = {}, {}

local function Read(unit, fresh)
	local o = orbs[unit]
	local input = inputs[unit]
	if not input then input = {} inputs[unit] = input end
	input.show, input.combat, input.exists, input.hostile, input.dead = ShowsOn(unit), InFight(), UnitExists(unit) and true or false, false, false
	input.was, input.fresh = o and o.state or "hidden", fresh or (o and o.fresh) or false
	input.numberMode, input.numberWas = Setting("orbNumber", "above"), o and o.numberOn == true
	input.hideBelow, input.gateWas = Setting("orbHideBelow", 0), o and o.gateOn == true
	input.value, input.tanking = nil, nil
	if input.exists then
		local okCan, can = pcall(UnitCanAttack, "player", unit)
		local okPlayer, isPlayer = pcall(UnitIsPlayer, unit)
		input.hostile = okCan and Plain(can, "boolean") == true and not (okPlayer and Plain(isPlayer, "boolean") == true)
		local okDead, dead = pcall(UnitIsDead, unit)
		input.dead = okDead and Plain(dead, "boolean") == true
		if input.show and input.hostile and input.combat then
			local ok, tanking, _, scaled = pcall(UnitDetailedThreatSituation, "player", unit)
			if ok then input.value, input.tanking = scaled, tanking end
		end
	end
	return input
end

local function UpdateUnit(unit, fresh)
	local o = orbs[unit]
	if not o then return end
	local input = Read(unit, fresh)
	local result = results[unit]
	if not result then result = {} results[unit] = result end
	TO.Decide(input, result)
	Apply(o, result, input.value, input.tanking, input.fresh)
	if result.state == "show" then o.fresh = false end
end

local function Update()
	redraws = redraws + 1
	for unit in pairs(orbs) do UpdateUnit(unit) end
end

local Schedule = ns.Debounce(BATCH, Guard(Update))

--------------------------------------------------------------------------------
-- The real orbs on TargetFrame / FocusFrame, events
--------------------------------------------------------------------------------

local HOSTS = { target = "TargetFrame", focus = "FocusFrame" }

-- The portrait's mask and the level circle of a target-style frame (TargetFrame.xml: TargetFrameContainer.PortraitMask,
-- TargetFrameContent.TargetFrameContentMain.LevelBackgroundCircle, shown by Camelot's TargetFrame.lua), read only.
local function PortraitOf(frame)
	local container = frame.TargetFrameContainer
	if not (container and not container:IsForbidden()) then return end
	local content = frame.TargetFrameContent
	local main = content and content.TargetFrameContentMain
	return container, container.PortraitMask, main and main.LevelBackgroundCircle
end

local function BuildReal(unit)
	if orbs[unit] then return orbs[unit] end
	local frame = _G[HOSTS[unit]]
	if type(frame) ~= "table" or frame:IsForbidden() then return nil end
	local container, portrait, circle = PortraitOf(frame)
	local function Level()
		local base = container and container:GetFrameLevel() or frame:GetFrameLevel()
		if type(base) ~= "number" or issecret(base) then base = frame:GetFrameLevel() end
		return base + 3
	end
	local o = Build(frame, portrait, Level, circle)
	if not portrait then
		o.root:ClearAllPoints()
		o.root:SetPoint("CENTER", frame, "TOPRIGHT", -55.5, -48.5) -- Blizzard's mask: the 58 portrait at TOPRIGHT -26, -19, 1 in
	end
	o.unit = unit
	orbs[unit] = o
	return o
end

local events = CreateFrame("Frame")      -- while on: the fight's start and end
local fightEvents = CreateFrame("Frame") -- in a fight: threat, target, focus
local buildPending = false

local function WatchFight(on)
	fightEvents:UnregisterAllEvents()
	if not on then return end
	fightEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
	if C_EventUtils.IsEventValid("PLAYER_FOCUS_CHANGED") then fightEvents:RegisterEvent("PLAYER_FOCUS_CHANGED") end
	if C_EventUtils.IsEventValid("UNIT_THREAT_LIST_UPDATE") then fightEvents:RegisterUnitEvent("UNIT_THREAT_LIST_UPDATE", "target", "focus") end
	if C_EventUtils.IsEventValid("UNIT_THREAT_SITUATION_UPDATE") then fightEvents:RegisterUnitEvent("UNIT_THREAT_SITUATION_UPDATE", "player") end
end

-- Our frames on Blizzard's: made out of combat only (a child frame of TargetFrame, nothing written on it).
local function BuildWanted()
	if InCombatLockdown() then buildPending = true return end
	buildPending = false
	for unit in pairs(HOSTS) do
		if ShowsOn(unit) then BuildReal(unit) end
	end
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		WatchFight(true)
		Update()
	elseif event == "PLAYER_REGEN_ENABLED" then
		WatchFight(false)
		if buildPending then BuildWanted() end
		Update()
	end
end))

fightEvents:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_TARGET_CHANGED" then
		if orbs.target then orbs.target.fresh = true UpdateUnit("target", true) end
	elseif event == "PLAYER_FOCUS_CHANGED" then
		if orbs.focus then orbs.focus.fresh = true UpdateUnit("focus", true) end
	else
		Schedule()
	end
end))

function TO.Refresh(settings)
	db = settings
	lookGen = lookGen + 1
	events:UnregisterAllEvents()
	local on = OrbOn()
	if on then
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		BuildWanted()
	end
	WatchFight(on and InFight())
	for unit, o in pairs(orbs) do
		if not ShowsOn(unit) then Hide(o) end
	end
	if on then Update() end
	TO.PreviewUpdate()
end

--------------------------------------------------------------------------------
-- The preview (Unit frames page, scene "threatOrb") and the self-test's samples
--------------------------------------------------------------------------------

local PREVIEW_LEVEL = 70

-- target: the preview's target frame (Modules/UnitFrames/Preview.lua), with .portraitMask and .levelCircle (Blizzard's,
-- copied from the live frame). (Latent, left as is in menu v3 Task 18: the orb stays on the FIRST target frame it is
-- given; the unit frames' strip is built once in game, so that is the window's.)
function TO.AttachPreview(target)
	if preview or type(target) ~= "table" then return preview end
	local function Level() return target:GetFrameLevel() + 3 end
	preview = Build(target, target.portraitMask, Level, target.levelCircle)
	preview.sample = PREVIEW_LEVEL
	return preview
end

-- The preview orb at v (readable path, an NPC someone else holds, in a fight): the scene and the self-test.
function TO.ShowSample(v)
	if not preview then return nil end
	v = tonumber(v) or PREVIEW_LEVEL
	preview.sample = v
	local result = TO.Decide({
		show = true, combat = true, exists = true, hostile = true, dead = false, value = v, tanking = false,
		was = preview.state, fresh = false, numberMode = Setting("orbNumber", "above"), numberWas = preview.numberOn == true,
		hideBelow = Setting("orbHideBelow", 0), gateWas = preview.gateOn == true,
	})
	Apply(preview, result, v, false, false)
	return preview
end

-- You pull aggro on the preview orb: the crest.
function TO.SampleAggro()
	if not preview or preview.state ~= "shown" then return nil end
	Apply(preview, { state = "crest" }, 100, true, false)
	return preview
end

function TO.PreviewStart()
	if not preview then return end
	if OrbOn() then TO.ShowSample(preview.sample or PREVIEW_LEVEL)
	else Hide(preview) end
end

function TO.PreviewStop()
	if preview then Hide(preview) end
end

-- A setting changed: the preview redrawn in place (nothing replays).
function TO.PreviewUpdate()
	if not (preview and preview.root:IsVisible()) then return end
	if not OrbOn() then Hide(preview) return end
	if preview.state == "shown" and not preview.leaving then
		TO.ShowSample(preview.sample or PREVIEW_LEVEL)
		Ambient(preview, preview.gateOn)
	else
		TO.PreviewStart()
	end
end

-- Test mode on Threat > Orb (menu v3, plan 2026-10-19 Task 11; tests.orb in UnitFrames.lua): the preview orb runs
-- 0 -> 100 -> 0 in steps of 5 every 0.15 s (one ticker); at 100 you pull aggro (the crest) and the cycle waits out the
-- crest (CYCLE_PAUSE ticks) before it drains back from 95. While the scene is not on show the level still moves
-- (preview.sample), so its OnShow opens where the cycle is. Off: the resting level (70) back, drawn at once when the
-- scene shows. The ticker's handle is checked on every tick (a cancelled one never draws).
local CYCLE_STEP, CYCLE_EVERY = 5, 0.15
local CYCLE_PAUSE = math.ceil(CREST_TIME / CYCLE_EVERY)
local cycle -- { ticker, v, dir, pause } while it runs

local function PreviewOnShow() return preview ~= nil and preview.root:GetParent():IsVisible() end

local function CycleTick(run)
	if cycle ~= run or not preview then return end
	if run.pause > 0 then run.pause = run.pause - 1 return end
	local v = run.v + run.dir * CYCLE_STEP
	if v >= 100 then v, run.dir = 100, -1 elseif v <= 0 then v, run.dir = 0, 1 end
	run.v = v
	if not (PreviewOnShow() and OrbOn()) then preview.sample = v return end
	TO.ShowSample(v)
	if v == 100 then
		TO.SampleAggro()
		run.pause = CYCLE_PAUSE
	end
end

function TO.SampleCycle(on)
	if cycle then cycle.ticker:Cancel() end
	cycle = nil
	if not on then
		if preview then
			preview.sample = PREVIEW_LEVEL
			if PreviewOnShow() then TO.PreviewStart() end
		end
		return
	end
	local run = { v = 0, dir = 1, pause = 0 }
	cycle = run
	run.ticker = C_Timer.NewTicker(CYCLE_EVERY, Guard(function() CycleTick(run) end))
	if not preview then return end
	if PreviewOnShow() and OrbOn() then TO.ShowSample(0) else preview.sample = 0 end
end

-- The cycle's stand-in on screen: the preview orb on its shown scene, the orb drawn (or the crest's short wait).
function TO.SampleCycleShown()
	if not (cycle and PreviewOnShow() and OrbOn()) then return false end
	return preview.root:IsShown() or cycle.pause > 0
end

--------------------------------------------------------------------------------
-- /spookie threatprobe: the orb's readings (Modules/Combat/Threat.lua adds them to its report; "orb" runs them alone)
--------------------------------------------------------------------------------

local function Show(value)
	if issecret(value) then return "<secret>" end
	if type(value) == "number" then return ("%.1f"):format(value) end
	return tostring(value)
end

local probeFrames
-- Add(line) for each line now; Later(line) for the readings that need time (about 0.6 s), then done(lines).
function TO.Probe(Add, done)
	local later = {}
	local function Later(text) later[#later + 1] = text end
	Add("  orb: setting " .. tostring(Setting("orbShow", "target")) .. (db and (db.enabled and "" or ", Unit frames off") or " (not refreshed yet)") ..
		", Reduce motion " .. (Motion.reduced and "on" or "off") .. ", motion " .. MotionMode())
	local anyValue, solo = false, not IsInGroup()
	for _, unit in ipairs({ "target", "focus" }) do
		if UnitExists(unit) then
			local okS, secretValues = pcall(C_Secrets and C_Secrets.ShouldUnitThreatValuesBeSecret, "player", unit)
			local ok, tanking, status, scaled = pcall(UnitDetailedThreatSituation, "player", unit)
			if ok and type(scaled) ~= "nil" then anyValue = true end
			local path = not ok and "error" or type(scaled) == "nil" and "hidden (nil)" or issecret(scaled) and "secret" or "readable"
			Add(("  orb %s: scaledPercentage %s, isTanking %s (%s), status %s - path %s; ValuesBeSecret %s"):format(unit,
				ok and Show(scaled) or "error", ok and Show(tanking) or "error", ok and (issecret(tanking) and "secret" or "plain") or "-",
				ok and Show(status) or "-", path, okS and Show(secretValues) or "missing"))
			local o = orbs[unit]
			if o then
				Add(("  orb %s frame: state %s, shown %s, level %s, number %s, gate %s, root level %s over container %s"):format(unit,
					tostring(o.state), tostring(o.root:IsShown()), Show(o.level), tostring(o.numberOn), tostring(o.gateOn),
					Show(o.root:GetFrameLevel()), Show(o.levelOf() - 3)))
			end
		end
	end
	if not anyValue and solo then
		Add("  orb: threat values are only given in a group on Forever (nil solo, not secret) - the orb stays away solo; probe again in a group fight where a tank or your pet holds the mob")
	end
	-- The gate trick and the engine pieces, on frames of our own.
	if not probeFrames then
		local host = CreateFrame("Frame", nil, UIParent)
		host:SetSize(72, 72)
		host:SetPoint("CENTER", UIParent, "CENTER", 0, 300)
		host:SetAlpha(0.01)
		local gate = CreateFrame("StatusBar", nil, host)
		gate:SetAllPoints(host)
		gate:SetStatusBarTexture(WHITE)
		gate:SetMinMaxValues(49.5, 50.5)
		local clip = CreateFrame("Frame", nil, host)
		clip:SetPoint("TOPLEFT", gate, "TOPLEFT", 0, 0)
		clip:SetPoint("BOTTOMRIGHT", gate:GetStatusBarTexture(), "BOTTOMRIGHT", 0, 0)
		clip:SetClipsChildren(true)
		local ease = CreateFrame("StatusBar", nil, host)
		ease:SetAllPoints(host)
		ease:SetMinMaxValues(0, 100)
		local wave = host:CreateTexture(nil, "ARTWORK")
		wave:SetTexture(MEDIA .. "Wave", "REPEAT", "CLAMP")
		wave:SetAllPoints(host)
		wave:AddMaskTexture(HoleMask(host, host))
		local group = wave:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local drift = group:CreateAnimation("TextureCoordTranslation")
		drift:SetOffset(1, 0)
		drift:SetDuration(9)
		local offsetGroup = host:CreateAnimationGroup()
		local hold = offsetGroup:CreateAnimation("Alpha")
		hold:SetFromAlpha(0.01)
		hold:SetToAlpha(0.01)
		hold:SetDuration(5.5)
		probeFrames = { host = host, gate = gate, clip = clip, ease = ease, group = group, offsetGroup = offsetGroup }
	end
	local P = probeFrames
	P.host:Show()
	local function Width(region)
		local ok, w = pcall(region.GetWidth, region)
		if not ok then return "error" end
		return Show(w)
	end
	-- the gate with a plain value above and below 50, and with the target's own value
	P.gate:SetValue(60)
	local above = Width(P.clip)
	P.gate:SetValue(40)
	local below = Width(P.clip)
	local fillShown = P.gate:GetStatusBarTexture():IsShown()
	Add(("  orb gate (49.5..50.5 bar, clip frame on its fill): plain 60 -> clip width %s, plain 40 -> %s (fill shown at 40: %s); want 72 and 0"):format(above, below, Show(fillShown)))
	local unitValue
	for _, unit in ipairs({ "target", "focus" }) do
		if not unitValue and UnitExists(unit) then
			local ok, _, _, scaled = pcall(UnitDetailedThreatSituation, "player", unit)
			if ok and type(scaled) ~= "nil" then unitValue = scaled end
		end
	end
	if type(unitValue) ~= "nil" then
		local okSet, err = pcall(P.gate.SetValue, P.gate, unitValue)
		Add(("  orb gate fed your threat: SetValue %s, clip width %s (secret width = the engine keeps it)"):format(okSet and "ok" or ("error " .. Show(err)), Width(P.clip)))
	end
	Add(("  orb SetAlphaFromBoolean alpha scale: %s (1 = 0..1 alphas, 255 = bytes)"):format(Show(BoolScale(P.host))))
	P.host:SetAlpha(0.01)
	-- the interpolation's real settle time
	local okInterp = type(P.ease.GetInterpolatedValue) == "function"
	P.ease:SetValue(0)
	local interpolation = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut
	if interpolation then P.ease:SetValue(100, interpolation) end
	local samples = {}
	-- the wave loop and Play's offset
	P.group:Play()
	local okOffset = pcall(P.offsetGroup.Play, P.offsetGroup, false, 2)
	local function Sample(at)
		C_Timer.After(at, Guard(function()
			if okInterp then samples[#samples + 1] = ("%.0f ms %s"):format(at * 1000, Show(P.ease:GetInterpolatedValue())) end
		end))
	end
	for _, at in ipairs({ 0.1, 0.2, 0.33, 0.5 }) do Sample(at) end
	C_Timer.After(0.6, Guard(function()
		Later("  orb interpolation (0 -> 100, ExponentialEaseOut): " .. (okInterp and table.concat(samples, ", ") or "GetInterpolatedValue missing"))
		local okE, elapsed = pcall(P.offsetGroup.GetElapsed, P.offsetGroup)
		Later(("  orb AnimationGroup:Play(false, 2): call %s, elapsed after 0.6 s %s (about 2.6 = the offset works; 0.6 = ignored, the motes rise in step)"):format(
			okOffset and "ok" or "error", okE and Show(elapsed) or "error"))
		Later(("  orb wave loop (TextureCoordTranslation on a masked REPEAT texture): playing %s - watch the faint wave 300 above the screen centre while the probe runs"):format(Show(P.group:IsPlaying())))
		P.group:Stop()
		P.offsetGroup:Stop()
		P.host:Hide()
		if done then done(later) end
	end))
end

--------------------------------------------------------------------------------
-- The harness's view
--------------------------------------------------------------------------------

TO.Orb = function(unit) return orbs[unit] end
TO.ShowsOn = ShowsOn
TO.Preview = function() return preview end
TO.Redraws = function() return redraws end
TO.Update = Update
TO.Schedule = Schedule
TO.MotionMode = MotionMode
TO.Constants = {
	R = R, SIZE = SIZE, RING = RING, LEAVE = LEAVE, CREST_TIME = CREST_TIME, BODY_ALPHA = BODY_ALPHA,
}
