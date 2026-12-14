-- Player, target and focus frames: Blizzard's frames, with class colour on the health bars, class colour on the
-- target's and focus's name strip, an optional name font, and time left on the target's buffs and debuffs.
--
-- From Blizzard's source for client 1.60.1, and from Class Colored UnitFrames - CommunityFix (Mirady, 12.1, read
-- 2026-09-23, references/ccuf-fix), which is how class colour is done on these frames in 12.x:
--   * The health bar takes the class colour: SetStatusBarDesaturated(true) + SetStatusBarColor after Blizzard's own
--     UnitFrameHealthBar_Update (a post-hook on that global). Player, target, focus and both targets-of-target.
--     Health values are secret here; only colour is written, nothing is read.
--   * Target/focus have a name strip of their own: <frame>.TargetFrameContent.TargetFrameContentMain.ReputationColor,
--     which Camelot colours by reaction. Since 0.92.2 every name box is filled by us (Name boxes below) and the strip
--     is hidden under it.
--   * UnitIsPlayer is never secret; the class token can be, and is checked before use. Player or not is asked in one
--     place (IsPlayerUnit: UnitIsPlayer, then the GUID), for the bars and the name boxes alike.
--   * The target's own aura buttons are out of reach: they load into the secure environment
--     (Blizzard_UnitFrame.toc, [LoadIntoEnvironment secure]) and are not even visible in the frame dump. Auras with
--     time left are Modules/UnitFrames/Auras.lua, a container of ours that the engine fills.
--
-- Every place is Blizzard's own, read from its regions while the game runs, never a number copied from its source:
-- build 70425 (2026-10-16) moved the names, the bars and the target's strip, and the numbers copied from the build
-- before put the target's name past the frame's left edge. The offsets the settings add are counted from Blizzard's
-- place. The measured places are the name boxes' insides (on the art, which has no region for them). When Blizzard's
-- place cannot be read (a status text holding a secret value has secret anchoring), it is Blizzard's XML place.

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "unitFrames"
local db

local issecretvalue = issecretvalue or function() return false end
local UNCHANGED = "blizzard"
local C = {} -- plain constants (C.NAME), one table so the main chunk stays well under Lua's 200 locals

local Guard = ns.Guard("unit frames")

-- Whether a unit is a player character, and how that was read (0.99.127, the user 2026-11-15: a friendly orc shaman's
-- name box in the NPCs' Friendly green while the health bar beside it had the class colour). UnitIsPlayer first; when
-- it says no (or cannot be read), the unit's GUID: a player's starts "Player-" (UnitGUID is plain for players and
-- creatures, rulebook live dump 2026-09-22). Every unit frame decision (health bar and name box) asks this one place,
-- so the two can never take different branches for the same answers. Second return, how: "api", "guid", "no", "secret".
local function IsPlayerUnit(unit)
	local ok, isPlayer = pcall(UnitIsPlayer, unit)
	local secret = ok and issecretvalue(isPlayer)
	if ok and not secret and isPlayer then return true, "api" end
	local okG, guid = pcall(UnitGUID, unit)
	if okG and type(guid) == "string" and not issecretvalue(guid) and guid:sub(1, 7) == "Player-" then return true, "guid" end
	return false, secret and "secret" or "no"
end

-- A player unit's class colour as r, g, b and its class file (nil when secret); nothing for anyone else.
local function UnitClassRGB(unit)
	if not IsPlayerUnit(unit) then return end
	local _, classFile = UnitClass(unit)
	local r, g, b = ns.ClassColor(classFile)
	if not r then return end
	return r, g, b, (type(classFile) == "string" and not issecretvalue(classFile)) and classFile or nil
end

-- The frame Blizzard keeps the name, the bars and the strip in (player, target, focus); nil for the small frames.
local function ContentMain(frame)
	local content = frame and (frame.TargetFrameContent or frame.PlayerFrameContent)
	return content and (content.TargetFrameContentMain or content.PlayerFrameContentMain)
end

local function HealthBarOf(frame)
	local main = ContentMain(frame)
	if main and main.HealthBarsContainer then return main.HealthBarsContainer.HealthBar end
	return frame and (frame.HealthBar or frame.healthbar)
end

local function ManaBarOf(frame)
	local main = ContentMain(frame)
	if main then return main.ManaBar or (main.ManaBarArea and main.ManaBarArea.ManaBar) end
	return frame and (frame.ManaBar or frame.manabar)
end

--------------------------------------------------------------------------------
-- Blizzard's own places
--
-- A region's first point as Blizzard set it, read the first time it is asked for - before any offset of ours - and
-- again after Blizzard places it anew (the name hook below drops it). Weak: nothing is written into Blizzard's frames.
--------------------------------------------------------------------------------

local blizzardPoints = setmetatable({}, { __mode = "k" })

-- home: { point, x, y } on the region's parent, Blizzard's XML place, for when the live one cannot be read. GetPoint is
-- SecretWhenAnchoringSecret (SimpleScriptRegionResizingAPIDocumentation.lua): once Blizzard has written a secret
-- value into a status text its point reads secret, and 0.92.2 then moved nothing until a /reload read it before the
-- first value (report 20261017-065041: "...").
local function BlizzardPoint(region, home)
	local base = blizzardPoints[region]
	if base then return base end
	local ok, point, rel, relPoint, x, y = pcall(region.GetPoint, region, 1)
	if ok and ns.Plain(point, "string") and ns.Plain(x, "number") and ns.Plain(y, "number") and ns.IsPlain(rel) then
		base = { point, rel, relPoint, x, y }
	elseif home then
		local okP, parent = pcall(region.GetParent, region)
		if not (okP and ns.IsPlain(parent)) then return end
		base = { home[1], parent, home[1], home[2], home[3] }
	else
		return
	end
	blizzardPoints[region] = base
	return base
end

-- The region at Blizzard's point moved by dx, dy (0, 0: exactly Blizzard's). home: as BlizzardPoint's.
local function PlaceFromBlizzard(region, dx, dy, home)
	local base = region and BlizzardPoint(region, home)
	if not base then return end
	region:ClearAllPoints()
	region:SetPoint(base[1], base[2], base[3], base[4] + dx, base[5] + dy)
end

--------------------------------------------------------------------------------
-- The health bars: texture, class colour for players, reaction colour for NPCs
--
-- Blizzard's bar art on this client is a gradient (light at the left, dark at the right end) in one green for every
-- NPC. A texture of ours makes the fill flat, and then the colour is ours to set: the class colour for players,
-- UnitSelectionColor for NPCs (red hostile, yellow neutral, green friendly, grey tapped - plain values in combat,
-- live dump 2026-09-22; Camelot's own TargetFrame:CheckFaction passes it straight to SetVertexColor).
--------------------------------------------------------------------------------

-- The pet too (0.14.32): left alone before, its bright Blizzard gradient sat under a flat class-coloured player bar.
local COLOURED_UNITS = { player = true, pet = true, target = true, focus = true, targettarget = true, focustarget = true }

-- The unit a health bar shows, the way Blizzard's own code tags it.
local function UnitOfBar(bar, unit)
	if type(bar.unit) == "string" then return bar.unit end
	local parent = bar:GetParent()
	if parent and type(parent.unit) == "string" then return parent.unit end
	if parent and parent.unitFrame and type(parent.unitFrame.unit) == "string" then return parent.unitFrame.unit end
	return unit
end

-- Blizzard's pure reaction colours (UnitSelectionColor: hostile 1,0,0, neutral 1,1,0, friendly 0,1,0) shout on a flat
-- fill (0.14.36 screenshot), so the three reaction colours are settings, defaulting to a softer set near Blizzard's
-- FACTION_BAR_COLORS. The friendly colour is also the plain green.
C.DEFAULT_HOSTILE, C.DEFAULT_NEUTRAL, C.DEFAULT_FRIENDLY = { 0.85, 0.3, 0.25 }, { 0.9, 0.75, 0.15 }, { 0.25, 0.8, 0.3 }
local function Palette(key, fallback)
	local c = db and db[key]
	if type(c) == "table" and c[1] and c[2] and c[3] then return c end
	return fallback
end
local function Friendly() return Palette("colorFriendly", C.DEFAULT_FRIENDLY) end
local function Hostile() return Palette("colorHostile", C.DEFAULT_HOSTILE) end

-- Red, orange or yellow by UnitReaction; friendly (5 and up) is the same medium green every other bar gets, not
-- FACTION_BAR_COLORS' dark 0, 0.6, 0.1 (a friendly bear as the target came out a murky green next to the pet frame's
-- bright one - screenshots 2026-09-24). Not UnitSelectionColor: that paints every player-controlled unit blue (a pet's
-- bar came out solid blue, 2026-09-23).
local function ReactionColor(unit)
	local ok, reaction = pcall(UnitReaction, unit, "player")
	if not ok or type(reaction) ~= "number" or issecretvalue(reaction) then return end
	local color = reaction >= 5 and Friendly() or reaction == 4 and Palette("colorNeutral", C.DEFAULT_NEUTRAL) or Hostile()
	return color[1], color[2], color[3]
end

-- A colour blended towards white (amount > 0) or black (amount < 0); amount -1..1, 0 the colour as it is.
local function Brighten(r, g, b, amount)
	if amount > 0 then return r + (1 - r) * amount, g + (1 - g) * amount, b + (1 - b) * amount end
	if amount < 0 then return r * (1 + amount), g * (1 + amount), b * (1 + amount) end
	return r, g, b
end

-- The brightness slider: positive blends a bar colour towards white, negative towards black (percent). The
-- saturation slider: negative blends it towards its own grey, positive pushes it away from it. 0 is the colour exactly
-- as it is; the shading below gives the depth. look: the unit frame settings (or the preview's neutral look).
local function Shade(look, r, g, b)
	r, g, b = Brighten(r, g, b, (look.healthBrightness or 0) / 100)
	local sat = math.max(-1, (look.healthSaturation or 0) / 100 * 1.5) -- -1 is grey, never past it
	if sat ~= 0 then
		local grey = 0.3 * r + 0.59 * g + 0.11 * b
		local function Pull(c) return math.max(0, math.min(1, c + (c - grey) * sat)) end
		r, g, b = Pull(r), Pull(g), Pull(b)
	end
	return r, g, b
end

-- Each class's own colours, two sets, each edited in its own window (Modules/UnitFrames/ClassColors.lua): the health
-- bars' (below) and the name boxes' (Name boxes). Keyed in the settings by the class's name ("Hunter"). A colour is ""
-- for the game's class colour, else "rrggbb": a string either way, so an import or a preset, which drop a value of
-- another type than its default (Profiles.lua ValidValue), keep it; the module's valid (below) checks its form.
C.BOX_CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
C.BOX_CLASS_NAME = {}
for _, class in ipairs(C.BOX_CLASSES) do C.BOX_CLASS_NAME[class] = class:sub(1, 1) .. class:sub(2):lower() end

-- "rrggbb" <-> 0..1 colours (anything else: nil, the class colour).
local function FromHex(text)
	if type(text) ~= "string" or not text:match("^%x%x%x%x%x%x$") then return end
	return tonumber(text:sub(1, 2), 16) / 255, tonumber(text:sub(3, 4), 16) / 255, tonumber(text:sub(5, 6), 16) / 255
end
local function ToHex(r, g, b)
	local function Byte(c) return math.max(0, math.min(255, math.floor((tonumber(c) or 0) * 255 + 0.5))) end
	return ("%02x%02x%02x"):format(Byte(r), Byte(g), Byte(b))
end

-- A unit's class file, or nil (an NPC, a refused or secret answer).
local function ClassOf(unit)
	local ok, _, class = pcall(UnitClass, unit)
	if ok and type(class) == "string" and not issecretvalue(class) then return class end
end

-- Each class's own health bar (report 2026-10-21: some class colours too bright on 0.97.0's bars):
-- health<Class>Color ("" the game's class colour, else "rrggbb") and health<Class>Brightness (-50..50, the blend the
-- bars' Brightness makes, for that class alone). Both empty for every setup: the game's colours.
C.CLASS_HEALTH_KEYS = {} -- all 18, for the Edit row's changed dot and Reset
C.CLASS_HEALTH_DEFAULTS = { Color = "", Brightness = 0 }
for _, class in ipairs(C.BOX_CLASSES) do
	for _, part in ipairs({ "Color", "Brightness" }) do C.CLASS_HEALTH_KEYS[#C.CLASS_HEALTH_KEYS + 1] = "health" .. C.BOX_CLASS_NAME[class] .. part end
end
local function ClassHealthKey(class, part) return C.BOX_CLASS_NAME[class] and ("health" .. C.BOX_CLASS_NAME[class] .. part) end

-- A class's health colour from the game's class colour r, g, b with that class's settings in look: its own colour in
-- place of the game's, then its own Brightness. The bars' Brightness and Saturation go on top in PaintBar (Shade).
local function ClassHealth(look, class, r, g, b)
	local name = C.BOX_CLASS_NAME[class]
	if not (name and look and r) then return r, g, b end
	local cr, cg, cb = FromHex(look["health" .. name .. "Color"])
	if cr then r, g, b = cr, cg, cb end
	local amount = tonumber(look["health" .. name .. "Brightness"]) or 0
	if amount ~= amount then amount = 0 end -- NaN
	return Brighten(r, g, b, math.max(-50, math.min(50, amount)) / 100)
end

-- The bar's mask, when it has one. Blizzard's live bars keep it on the parent (HealthBarsContainer.HealthBarMask on
-- the player, target and focus, the global PetFrameHealthBarMask on the pet) and put it on the fill at load
-- (Mainline/TargetFrame.lua:77-78): the fill's own first mask is taken. Before 0.99.2 only bar.HealthBarMask / .Mask /
-- .mask were looked at, so on the live frames our shade went on unmasked and drew over the frame's border along the
-- fill (the user, 2026-10-21: "..."). The preview's bars keep
-- theirs as .mask.
local function IsMask(mask)
	return type(mask) == "table" and not mask:IsForbidden() and mask.GetObjectType and mask:GetObjectType() == "MaskTexture"
end
local function MaskOf(bar)
	local mask = bar.HealthBarMask or bar.Mask or bar.mask
	if IsMask(mask) then return mask end
	local ok, fill = pcall(bar.GetStatusBarTexture, bar)
	if not (ok and type(fill) == "table" and fill.GetNumMaskTextures and fill.GetMaskTexture) then return nil end
	local okCount, count = pcall(fill.GetNumMaskTextures, fill)
	if not (okCount and type(count) == "number" and count > 0) then return nil end
	local okMask, first = pcall(fill.GetMaskTexture, fill, 1)
	if okMask and IsMask(first) then return first end
end

-- A texture of ours riding the bar's fill, under its mask. Widget calls only.
local function FillLayer(bar, sublevel)
	local texture = bar:CreateTexture(nil, "ARTWORK", nil, sublevel)
	local ok, fill = pcall(bar.GetStatusBarTexture, bar)
	if not (ok and fill and pcall(texture.SetAllPoints, texture, fill)) then texture:SetAllPoints(bar) end
	local mask = MaskOf(bar)
	if mask then pcall(texture.AddMaskTexture, texture, mask) end
	return texture
end

-- Blizzard's health atlas is a green gradient, dark towards the right; desaturated and tinted it stays that dark,
-- so a class colour came out grey-green and hostile red muddy (screenshots 2026-09-24, 0.14.32-0.14.35). A texture of
-- ours is a flat fill in the exact colour, with a shade of ours over it (clear at the left, dark at the right) that
-- keeps Blizzard's shape: lighter top and darker bottom, dark inner edges at both ends, a thin dark rim along the top
-- and bottom. The layers ride the fill, so the ends stay at the fill's ends as the bar drains. All black at some
-- alpha, so the colour itself stays what the settings say.
local FLAT = "Interface\\Buttons\\WHITE8x8"
C.SHADE = {
	{ point = "all", dir = "VERTICAL", from = 0.3, to = 0 },         -- bottom darker (VERTICAL: first colour at the bottom)
	{ point = "LEFT", width = 8, dir = "HORIZONTAL", from = 0.35, to = 0 },   -- left end cap
	{ point = "RIGHT", width = 12, dir = "HORIZONTAL", from = 0, to = 0.35 }, -- right end cap
	{ point = "TOP", height = 2, dir = "VERTICAL", from = 0, to = 0.3 },      -- top rim
	{ point = "BOTTOM", height = 2, dir = "VERTICAL", from = 0.3, to = 0 },   -- bottom rim
}
local shades = setmetatable({}, { __mode = "k" }) -- bar -> our shading layers

-- The SHADE layers made on owner, riding anchor (a bar's fill, or a name box's own fill), under mask when there is one.
local function MakeShade(owner, anchor, layer, sublevel, mask)
	local layers = {}
	for _, spec in ipairs(C.SHADE) do
		local texture = owner:CreateTexture(nil, layer, nil, sublevel)
		texture:SetColorTexture(0, 0, 0, 1)
		texture:SetGradient(spec.dir, CreateColor(0, 0, 0, spec.from), CreateColor(0, 0, 0, spec.to))
		if spec.point == "all" then
			if not pcall(texture.SetAllPoints, texture, anchor) then texture:SetAllPoints(owner) end
		elseif spec.width then
			pcall(texture.SetPoint, texture, "TOP" .. spec.point, anchor, "TOP" .. spec.point, 0, 0)
			pcall(texture.SetPoint, texture, "BOTTOM" .. spec.point, anchor, "BOTTOM" .. spec.point, 0, 0)
			texture:SetWidth(spec.width)
		else
			pcall(texture.SetPoint, texture, spec.point .. "LEFT", anchor, spec.point .. "LEFT", 0, 0)
			pcall(texture.SetPoint, texture, spec.point .. "RIGHT", anchor, spec.point .. "RIGHT", 0, 0)
			texture:SetHeight(spec.height)
		end
		if mask then pcall(texture.AddMaskTexture, texture, mask) end
		layers[#layers + 1] = texture
	end
	return layers
end

local function BarShade(bar, shown)
	local layers = shades[bar]
	if not layers then
		if not shown then return end
		local okFill, fill = pcall(bar.GetStatusBarTexture, bar)
		layers = MakeShade(bar, okFill and fill or bar, "ARTWORK", 1, MaskOf(bar))
		shades[bar] = layers
	end
	for _, texture in ipairs(layers) do texture:SetShown(shown) end
end

-- The sliders on Blizzard's own art (no class or reaction colour): a tint can only darken, so extra light is a
-- white texture with ADD blending over the fill at the slider's alpha, and less saturation is the fill texture's
-- own SetDesaturation. More saturation on the art is not possible. light, grey: 0..1.
local lights = setmetatable({}, { __mode = "k" })

local function LightBlizzardArt(bar, light, grey)
	local okFill, fill = pcall(bar.GetStatusBarTexture, bar)
	if okFill and fill then pcall(fill.SetDesaturation, fill, grey) end
	local texture = lights[bar]
	if not texture then
		if light <= 0 then return end
		texture = FillLayer(bar, 2)
		texture:SetColorTexture(1, 1, 1, 1)
		texture:SetBlendMode("ADD")
		lights[bar] = texture
	end
	texture:SetAlpha(light)
	texture:SetShown(light > 0)
end

-- A coloured bar on Blizzard's art is a flat fill in BASE of the colour plus an ADD layer of Blizzard's atlas
-- (desaturated) in LIFT of the colour: the bar is colour x (BASE + LIFT x the atlas's light), so it reaches the
-- colour exactly where the atlas is brightest and never past it. 0.14.73 tinted the atlas itself and added LIFT
-- on top, colour x 1.55 x light: hunter green clipped to lime with a yellow band along the top (screenshot
-- 2026-09-24). The body sits at about 0.85 of the colour, the ends and rims keep Blizzard's fall-off.
local BASE, LIFT = 0.5, 0.5
local fillAtlases = setmetatable({}, { __mode = "k" }) -- bar -> the atlas Blizzard's fill had before we touched it
local lifts = setmetatable({}, { __mode = "k" }) -- bar -> our ADD layer of that atlas

-- Blizzard's fill atlas of each live health bar we colour, from the code that sets it (this client's game type loads
-- Mainline as the family and Camelot as the game, Blizzard_UnitFrame.toc): the player's only in XML
-- (Mainline/PlayerFrame.xml:204; Camelot/PlayerFrame.lua:75-89 sets only the mask), target and focus on every
-- classification (Camelot/TargetFrame.lua:72), the pet's and the targets of target and focus in XML
-- (Mainline/PetFrame.xml:131, Mainline/TargetFrame.xml:477). nil for any other bar (the options' preview).
local KnownFill
do
	local KNOWN = {
		PlayerFrame = "UI-HUD-UnitFrame-Player-PortraitOn-Bar-Health",
		TargetFrame = "UI-HUD-UnitFrame-Target-PortraitOn-Bar-Health",
		FocusFrame = "UI-HUD-UnitFrame-Target-PortraitOn-Bar-Health",
		PetFrame = "UI-HUD-UnitFrame-TargetofTarget-PortraitOn-Bar-Health",
		TargetFrameToT = "UI-HUD-UnitFrame-TargetofTarget-PortraitOn-Bar-Health",
		FocusFrameToT = "UI-HUD-UnitFrame-TargetofTarget-PortraitOn-Bar-Health",
	}
	function KnownFill(bar)
		for name, atlas in pairs(KNOWN) do
			local frame = rawget(_G, name)
			if type(frame) == "table" and HealthBarOf(frame) == bar then return atlas end
		end
		return nil
	end
end

-- Remembered the first time the bar shows one, before its texture is replaced. Never remembered as "none": at login a
-- bar can be seen before Blizzard has set its art, and a cached "none" left every later paint on the greyed atlas
-- tinted at about half the class colour (2026-10-21 report on the player's bar: no layer of ours, the atlas tinted).
local function FillAtlas(bar)
	local known = fillAtlases[bar]
	if known then return known end
	local ok, fill = pcall(bar.GetStatusBarTexture, bar)
	-- Two lines: "ok and fill and pcall(...)" keeps only pcall's first value, so atlas was always nil and every bar
	-- took the greyed-tint fallback (classbar1021, 2026-10-21).
	local okA, atlas = false, nil
	if ok and fill then okA, atlas = pcall(fill.GetAtlas, fill) end
	if okA and type(atlas) == "string" and not issecretvalue(atlas) and atlas ~= "" then
		fillAtlases[bar] = atlas
		return atlas
	end
	-- A live bar's art not readable: the atlas Blizzard gives it (KnownFill), so a flat fallback never sticks - the
	-- player's bar gets its atlas only in XML, so neither this read nor Style.ApplyTexture would find it again.
	atlas = KnownFill(bar)
	if atlas then fillAtlases[bar] = atlas end
	return atlas
end

-- The ADD layer: Blizzard's atlas desaturated, in the bar's colour times LIFT, riding the fill. atlas nil hides it.
local function BarLift(bar, atlas, r, g, b)
	local lift = lifts[bar]
	if not atlas then
		if lift then lift:Hide() end
		return
	end
	if not lift then
		lift = FillLayer(bar, 1)
		lift:SetBlendMode("ADD")
		lifts[bar] = lift
	end
	lift:SetAtlas(atlas)
	lift:SetDesaturated(true)
	lift:SetVertexColor(r * LIFT, g * LIFT, b * LIFT)
	lift:Show()
end

local baseColors = setmetatable({}, { __mode = "k" }) -- bar -> { r, g, b } Blizzard had on it before we touched it
local WHITE = { 1, 1, 1 }

-- One bar in the look: r, g, b the unit colour, or nothing for Blizzard's own art. Returns the colour put on the fill
-- (the one a health tick must put back). The live bars and the preview's both come through here.
local function PaintBar(bar, look, r, g, b)
	FillAtlas(bar)
	local ownTexture = look.healthTexture ~= UNCHANGED
	Style.ApplyBarTexture(bar, look.healthTexture) -- "Default" puts Blizzard's atlas back; a texture of ours is flat
	BarShade(bar, r ~= nil and ownTexture) -- our gradient depth only on a flat texture of ours
	if r then
		r, g, b = Shade(look, r, g, b)
		LightBlizzardArt(bar, 0, 0) -- no extra light or desaturation on a coloured fill
		local atlas = not ownTexture and FillAtlas(bar) or nil
		if atlas then
			local ok, fill = pcall(bar.GetStatusBarTexture, bar)
			if ok and fill then pcall(fill.SetTexture, fill, FLAT) end
			BarLift(bar, atlas, r, g, b)
			r, g, b = r * BASE, g * BASE, b * BASE
		else
			BarLift(bar, nil)
			if not ownTexture then
				-- Blizzard's art not readable yet on a bar KnownFill does not know (the options' preview; the live bars get
				-- their known atlas): a flat fill in the exact colour with our shade, never the atlas greyed and tinted
				-- (that is about half the colour). The next paint finds the atlas and goes the way above.
				local ok, fill = pcall(bar.GetStatusBarTexture, bar)
				if ok and fill then pcall(fill.SetTexture, fill, FLAT) end
				BarShade(bar, true)
			end
			if bar.SetStatusBarDesaturated then bar:SetStatusBarDesaturated(true) end
		end
		bar:SetStatusBarColor(r, g, b)
		return r, g, b
	end
	-- Blizzard's own art again. The colour is a tint on the art and stays from the last class-coloured unit (a mob
	-- after a shaman was blue-green, 2026-09-23), so it goes back to Blizzard's own tint as first seen (white on the
	-- live player and target bars), darkened by a negative Brightness; extra light and grey are LightBlizzardArt's.
	BarLift(bar, nil)
	if not ownTexture then
		-- Blizzard's atlas back on a fill a coloured paint left flat, when Style.ApplyTexture had no original to put
		-- back (the fill was first seen before its art was readable)
		local atlas = FillAtlas(bar)
		local ok, fill = pcall(bar.GetStatusBarTexture, bar)
		local okA, now = false, nil
		if ok and fill then okA, now = pcall(fill.GetAtlas, fill) end
		local none = okA and not issecretvalue(now) and (now == nil or now == "")
		if atlas and none then pcall(fill.SetAtlas, fill, atlas) end
	end
	if bar.SetStatusBarDesaturated then bar:SetStatusBarDesaturated(false) end
	local dim = 1 + math.min(0, (look.healthBrightness or 0) / 100)
	local base = baseColors[bar] or WHITE
	r, g, b = base[1] * dim, base[2] * dim, base[3] * dim
	bar:SetStatusBarColor(r, g, b)
	LightBlizzardArt(bar, math.max(0, (look.healthBrightness or 0) / 100), math.max(0, -(look.healthSaturation or 0) / 100))
	return r, g, b
end

-- The look each bar was last given in full: the generation it was given in, the unit colour it was worked out for
-- (r, g, b, or nil for Blizzard's own art) and the colour put on the fill. UnitFrameHealthBar_Update sets the fill's
-- colour back on every health tick (UnitFrame.lua: SetStatusBarColor(0, 1, 0) unless lockColor) and nothing else,
-- so a tick for the same look puts only that colour back; the whole look is redone when the unit colour changed, on a
-- settings refresh, and on the events that make Blizzard redo the frame (target, focus, faction: ColorKnownHealthBars,
-- which bumps the generation). Naowh study 2026-10-06, combat.md 3.3.
local styled = setmetatable({}, { __mode = "k" }) -- bar -> { generation, r, g, b, fill r, fill g, fill b }
local styleGeneration = 1

local function Remember(bar, r, g, b, fr, fg, fb)
	local look = styled[bar]
	if not look then
		look = {}
		styled[bar] = look
	end
	look[1], look[2], look[3], look[4], look[5], look[6], look[7] = styleGeneration, r, g, b, fr, fg, fb
end

local function ColorHealthBar(bar, unit, full)
	if not (db and db.enabled) or not bar or bar:IsForbidden() then return end
	unit = UnitOfBar(bar, unit)
	if type(unit) ~= "string" or issecretvalue(unit) or not COLOURED_UNITS[unit] or not UnitExists(unit) then return end
	-- Blizzard's colour, read before our first paint only (after it the bar holds our colour). A secret one passes
	-- type(r) == "number" and cannot be multiplied (PaintBar), so each part goes through ns.Plain; anything not plain is
	-- not kept and PaintBar uses white (reference addons audit 2026-11-20, B2).
	if baseColors[bar] == nil and styled[bar] == nil then
		local ok, r, g, b = pcall(bar.GetStatusBarColor, bar)
		if ok then r, g, b = ns.Plain(r, "number"), ns.Plain(g, "number"), ns.Plain(b, "number") end
		if ok and r and g and b then baseColors[bar] = { r, g, b } end
	end
	local r, g, b
	if db.classHealth then
		local class
		r, g, b, class = UnitClassRGB(unit)
		if r then r, g, b = ClassHealth(db, class, r, g, b) end -- the class's own colour and brightness
	end
	if not r and not IsPlayerUnit(unit) and db.reactionHealth then r, g, b = ReactionColor(unit) end
	if not r and db.healthTexture ~= UNCHANGED then local c = Friendly() r, g, b = c[1], c[2], c[3] end -- a flat texture has no colour of its own
	local look = styled[bar]
	if not full and look and look[1] == styleGeneration and look[2] == r and look[3] == g and look[4] == b then
		bar:SetStatusBarColor(look[5], look[6], look[7])
		return
	end
	Remember(bar, r, g, b, PaintBar(bar, db, r, g, b))
end

-- TargetFrameMixin:CheckClassification puts Blizzard's health atlas back (Camelot/TargetFrame.lua
-- UpdateHealthBarVisuals), from Update() (the frame's target / focus / encounter / targetable events) and on
-- UNIT_CLASSIFICATION_CHANGED: that bar is styled in full again right after the frame's OnEvent (HookScript). Not a
-- hooksecurefunc on CheckClassification: on build 70291 that makes Blizzard's own self:Method() calls find nil
-- (rulebook "hooksecurefunc on a Blizzard manager"). Followed from HookFrames (below), the first time the frames are
-- enhanced: never while the module stays off (options audit 2026-10-18).
C.CLASSIFICATION_EVENTS = {
	PLAYER_ENTERING_WORLD = true, PLAYER_TARGET_CHANGED = true, PLAYER_FOCUS_CHANGED = true,
	INSTANCE_ENCOUNTER_ENGAGE_UNIT = true, UNIT_TARGETABLE_CHANGED = true, UNIT_CLASSIFICATION_CHANGED = true,
}
local HealthValueReplaced -- set with the status texts below
local RecheckNameBox -- set with the name boxes below
local KeepStrip -- set with the name boxes below

-- The skull and a level number together (reports 20261117-162300 "...",
-- 20261115 18:53). SpookieProbe's skull recorder (SpookieProbe/Skull.lua, kinds "skull" 20261117-162256, -162258,
-- -170911) read it on the live target frame: Blizzard's HighLevelTexture shown AND Blizzard's own LevelText
-- (TargetFrameContentMain.LevelText, owner Blizzard_UnitFrame) shown and visible, holding the level of the target
-- before (55 of a Scarlet Knight over Lord Tirion Fordring at level -1; 40 over a player read at level 0). Every
-- skull read the recorder kept had the number with it (10 of 10, 2026-11-17). Blizzard's CheckLevel
-- (Mainline/TargetFrame.lua, build 70755) hides that text whenever it shows the skull; why the text stays shown here
-- is not known. SpookieUI writes neither region's text or shown state. While the skull is shown, the text's alpha is
-- 0 (as HideStrip does with the name strip); it goes back to 1 when the skull goes. Read right after Blizzard's own
-- handler of the frame's events (the OnEvent hook below), so no frame shows both.
C.LEVEL_EVENTS = {
	PLAYER_ENTERING_WORLD = true, PLAYER_TARGET_CHANGED = true, PLAYER_FOCUS_CHANGED = true, UNIT_LEVEL = true,
	UNIT_FACTION = true, UNIT_TARGETABLE_CHANGED = true, INSTANCE_ENCOUNTER_ENGAGE_UNIT = true, GROUP_ROSTER_UPDATE = true,
}
local levelsHidden = setmetatable({}, { __mode = "k" }) -- Blizzard's LevelText -> true while its alpha is ours (0)
local function SyncLevel(frame)
	if not (db and db.enabled) and next(levelsHidden) == nil then return end -- off and nothing of ours: no reads
	if type(frame) ~= "table" or frame:IsForbidden() then return end
	local content = frame.TargetFrameContent
	if type(content) ~= "table" then return end
	local main = type(content.TargetFrameContentMain) == "table" and content.TargetFrameContentMain or nil
	local contextual = type(content.TargetFrameContentContextual) == "table" and content.TargetFrameContentContextual or nil
	local text, skull = main and main.LevelText, contextual and contextual.HighLevelTexture
	if type(text) ~= "table" or type(skull) ~= "table" or text:IsForbidden() then return end
	local ok, shown = pcall(skull.IsShown, skull)
	local hide = (db and db.enabled and ok and not issecretvalue(shown) and shown == true) and true or false
	if hide then
		if levelsHidden[text] then return end -- already ours at 0
		levelsHidden[text] = true
		pcall(text.SetAlpha, text, 0)
	elseif levelsHidden[text] then
		levelsHidden[text] = nil
		pcall(text.SetAlpha, text, 1)
	end
end

local function FollowClassification()
	for frame, unit in pairs({ [TargetFrame or false] = "target", [FocusFrame or false] = "focus" }) do
		if frame and not frame:IsForbidden() then
			frame:HookScript("OnEvent", Guard(function(_, event, arg1)
				-- the level text under the skull (SyncLevel, above): after Blizzard's CheckLevel for these events, and
				-- on any event of the frame while a text is held at 0 (Update runs on others too: GROUP_ROSTER_UPDATE)
				if C.LEVEL_EVENTS[event] or next(levelsHidden) ~= nil then SyncLevel(frame) end
				-- Blizzard's name strip held hidden under our box (KeepStrip, below)
				if KeepStrip then KeepStrip(frame) end
				-- 0.99.116: the name box again whenever the frame hears about its unit, if the unit now reads as
				-- something else than the box was painted for (RecheckNameBox, below)
				if RecheckNameBox and (C.CLASSIFICATION_EVENTS[event] or (not issecretvalue(arg1) and arg1 == unit)) then
					RecheckNameBox(frame, unit, event)
				end
				-- the focus frame's GROUP_ROSTER_UPDATE runs Update too (Mainline/TargetFrame.lua): its health number only
				if event == "GROUP_ROSTER_UPDATE" and frame == FocusFrame then
					if HealthValueReplaced then HealthValueReplaced(frame) end
					return
				end
				if not C.CLASSIFICATION_EVENTS[event] then return end
				styleGeneration = styleGeneration + 1
				ColorHealthBar(HealthBarOf(frame), unit, true)
				if HealthValueReplaced then HealthValueReplaced(frame) end
			end))
		end
	end
end

-- Every known bar in full, under a new generation (settings changed, or Blizzard redid the frames).
local function ColorKnownHealthBars()
	styleGeneration = styleGeneration + 1
	ColorHealthBar(HealthBarOf(PlayerFrame), "player", true)
	ColorHealthBar(HealthBarOf(PetFrame), "pet", true)
	ColorHealthBar(HealthBarOf(TargetFrame), "target", true)
	ColorHealthBar(HealthBarOf(FocusFrame), "focus", true)
	ColorHealthBar(HealthBarOf(TargetFrameToT), "targettarget", true)
	ColorHealthBar(HealthBarOf(FocusFrameToT), "focustarget", true)
end

--------------------------------------------------------------------------------
-- Name boxes
--
-- Build 70425's art draws a closed box over each name (yours, the target's, the focus's), see-through black inside.
-- The look is the user's pick of four drawn on their own screenshot (2026-10-17, "..."): Blizzard's
-- idea for the target's box, dark at the top with a colour rising from the bottom (the blue on a friendly player),
-- strong enough to read. Players in their class colour or dark, NPCs always in their reaction colour (the user:
-- "..."), grey when someone else tagged them. 0.92.2 filled the box flat at 70 %
-- and it was ugly (report 20261017-045055): pale, the gold name drowned in it, it covered the art's gold line at the
-- sides (the box is narrower than the bars' container it spanned) and stopped 2 px above the bottom.
-- 0.99.3 (report 2026-10-21): the NPCs' boxes have settings of their own, the players' all theirs: a look (Reaction
-- color, Dark, Blizzard's), each reaction's colour, opacity and saturation, Dark's opacity on the target and focus.
-- Blizzard's own strip (ReputationColor, target and focus) shows through the box as a weak glow; it is hidden while
-- a box of ours is drawn and shown again with Off.
-- The inside, measured on WoWScrnShot_101726_065041 (Off: the art alone) and 045055 (0.92.2's fill on the container)
-- at 1.36 px per unit: yours from 0.75 in at both sides, 2.25 to 19.5 above the health bars' container's top; the
-- target's and focus's 1.5 in at the left and 3 at the right, 1.5 to 18.75 above. The art's corners are cut at 45
-- degrees, so the top 2.25 and the bottom 0.75 are drawn that much shorter at both ends: no colour outside the line
-- (0.92.3 cut the bottom 1.5: two black pixels showed in each bottom corner, report 20261017-075305 - the art's bottom
-- corners are cut by one pixel, its top ones by three).
-- The bands lie on the art's own frame (PlayerFrameContainer / TargetFrameContainer), BACKGROUND sublevel 3 over the
-- art's 2: always over the art, always under the name and the bars, which sit in frames above it.
-- Dark: the art's inside reads about 0.7 of the ground under it (measured 2026-09-23 and 2026-10-11 on screenshots:
-- 0.675), so black at about 30 %. The art cannot be made lighter: from 30 % up a black layer of ours adds the rest
-- (1 - 0.7 * (1 - a) = the total), none at 30 %.
--------------------------------------------------------------------------------

C.BOX_ART = 0.30 -- what Blizzard's art draws: black at about 30 %
-- the inside: left inset, right inset, bottom and top above the health bars' container's top
C.BOX_PLACE = { player = { 0.75, 0.75, 2.25, 19.5 }, target = { 1.5, 3, 1.5, 18.75 } }
C.BOX_TOP, C.BOX_BOTTOM = 2.25, 0.75 -- the bands along the cut corners, each that much shorter at both ends

-- The glow's share of the colour at t (0 the top, 1 the bottom): the picked mockup's curve, drawn in four straight
-- bands (docs/mockups/namebox-looks/boxmock.js "glow").
local function GlowAlpha(t) return 0.85 * math.min(1, 0.95 * t ^ 1.6 + 0.12) end

-- A plain true from a unit query (a refused or secret answer is false).
local function Yes(fn, ...)
	local ok, value = pcall(fn, ...)
	return ok and not issecretvalue(value) and value and true or false
end

-- A saved percent as 0..1 (missing, NaN or secret: the default 30 %).
local function BoxAlpha(percent)
	if type(percent) ~= "number" or issecretvalue(percent) or percent ~= percent then percent = 30 end
	return math.max(0, math.min(100, percent)) / 100
end

-- The black layer that brings a box from the art's 30 % to the total a (0 when a is 30 % or less).
local function BoxLayer(total)
	if total <= C.BOX_ART then return 0 end
	return 1 - (1 - total) / (1 - C.BOX_ART)
end

-- A box's four bands over its inside, placed by the health bars' container (the live one, or the preview's). kind:
-- "player" for yours, anything else for the target's and focus's.
local function PlaceNameBox(box, container, kind)
	local place = C.BOX_PLACE[kind == "player" and "player" or "target"]
	local height = place[4] - place[3]
	local edges = { 0, C.BOX_TOP, height / 2, height - C.BOX_BOTTOM, height } -- from the top
	local cut = { C.BOX_TOP, 0, 0, C.BOX_BOTTOM }
	for i, band in ipairs(box.bands) do
		band:ClearAllPoints()
		band:SetPoint("TOPLEFT", container, "TOPLEFT", place[1] + cut[i], place[4] - edges[i])
		band:SetPoint("BOTTOMRIGHT", container, "TOPRIGHT", -(place[2] + cut[i]), place[4] - edges[i + 1])
	end
	box.height, box.edges = height, edges
end

-- A box's fill: four bands on owner's BACKGROUND layer, sublevel 3 (the live art's frame, or the preview's frame).
local function NameBox(owner, container, kind)
	local box = { bands = {} }
	for i = 1, 4 do
		local band = owner:CreateTexture(nil, "BACKGROUND", nil, 3)
		band:SetColorTexture(1, 1, 1, 1)
		band:Hide()
		box.bands[i] = band
	end
	PlaceNameBox(box, container, kind)
	return box
end

local function HideBox(box)
	for _, band in ipairs(box.bands) do band:Hide() end
end

-- Each class's own name box (report 2026-10-17 16:33: "adjust the amount of green in the name box ... a window for each
-- class, a color picker with a reset button, opacity, saturation, then apply"; docs/mockups/namebox-class-colors):
-- nameBox<Class>Color ("": the class colour, else "rrggbb"), nameBox<Class>Opacity (0-100, the glow's alpha scaled) and
-- nameBox<Class>Saturation (-100..100, Shade's pull, before the health bars' Brightness and Saturation).
C.CLASS_BOX_KEYS = {} -- all 27, for the Edit row's changed dot and Reset
C.CLASS_BOX_DEFAULTS = { Color = "", Opacity = 100, Saturation = 0 }
for _, class in ipairs(C.BOX_CLASSES) do
	for _, part in ipairs({ "Color", "Opacity", "Saturation" }) do C.CLASS_BOX_KEYS[#C.CLASS_BOX_KEYS + 1] = "nameBox" .. C.BOX_CLASS_NAME[class] .. part end
end
local function ClassBoxKey(class, part) return C.BOX_CLASS_NAME[class] and ("nameBox" .. C.BOX_CLASS_NAME[class] .. part) end

-- The NPCs' own name boxes (report 2026-10-21: "a separate option for NPCs and players ... all things separate for
-- both"): the same three settings per reaction as each class has, nameBoxNpc<Reaction>Color ("": the reaction colour,
-- the health bars' Friendly / Neutral / Hostile, grey for Tapped), ...Opacity, ...Saturation. Your pet is an NPC
-- (Friendly); a player is never one, your own frame always a player.
C.NPC_REACTIONS = { "FRIENDLY", "NEUTRAL", "HOSTILE", "TAPPED" }
C.NPC_REACTION_LABEL = { FRIENDLY = "Friendly", NEUTRAL = "Neutral", HOSTILE = "Hostile", TAPPED = "Tapped" }
C.NPC_BOX_NAME = {}
for _, reaction in ipairs(C.NPC_REACTIONS) do C.NPC_BOX_NAME[reaction] = "Npc" .. C.NPC_REACTION_LABEL[reaction] end
C.NPC_BOX_KEYS = {} -- all 12, for the Edit row's changed dot and Reset
for _, reaction in ipairs(C.NPC_REACTIONS) do
	for _, part in ipairs({ "Color", "Opacity", "Saturation" }) do C.NPC_BOX_KEYS[#C.NPC_BOX_KEYS + 1] = "nameBox" .. C.NPC_BOX_NAME[reaction] .. part end
end
local function NpcBoxKey(reaction, part) return C.NPC_BOX_NAME[reaction] and ("nameBox" .. C.NPC_BOX_NAME[reaction] .. part) end

-- A reaction's colour before its own settings, from look (the settings, or a window's draft over them): the health
-- bars' Friendly / Neutral / Hostile, grey for a mob someone else tagged.
C.REACTION_BASE = { FRIENDLY = { "colorFriendly", C.DEFAULT_FRIENDLY }, NEUTRAL = { "colorNeutral", C.DEFAULT_NEUTRAL }, HOSTILE = { "colorHostile", C.DEFAULT_HOSTILE } }
local function ReactionBase(look, reaction)
	local base = C.REACTION_BASE[reaction]
	if not base then return 0.5, 0.5, 0.5 end
	local c = look and look[base[1]]
	if not (type(c) == "table" and c[1] and c[2] and c[3]) then c = base[2] end
	return c[1], c[2], c[3]
end

-- A box's colour r, g, b with the settings named name ("Hunter", "NpcHostile") in look: r, g, b and the opacity 0..1.
local function TuneBox(look, name, r, g, b)
	if not (name and look and r) then return r, g, b, 1 end
	local cr, cg, cb = FromHex(look["nameBox" .. name .. "Color"])
	if cr then r, g, b = cr, cg, cb end
	local sat = tonumber(look["nameBox" .. name .. "Saturation"]) or 0
	sat = math.max(-1, sat / 100 * 1.5)
	if sat ~= 0 then
		local grey = 0.3 * r + 0.59 * g + 0.11 * b
		local function Pull(c) return math.max(0, math.min(1, c + (c - grey) * sat)) end
		r, g, b = Pull(r), Pull(g), Pull(b)
	end
	local opacity = tonumber(look["nameBox" .. name .. "Opacity"]) or 100
	return r, g, b, math.max(0, math.min(100, opacity)) / 100
end

-- A class's box colour from its glow colour r, g, b with that class's settings in look: r, g, b and the opacity 0..1.
local function ClassTune(look, class, r, g, b) return TuneBox(look, C.BOX_CLASS_NAME[class], r, g, b) end
-- An NPC's box: its reaction's colour with that reaction's settings in look: r, g, b and the opacity 0..1.
local function NpcTune(look, reaction)
	local r, g, b = ReactionBase(look, reaction)
	return TuneBox(look, C.NPC_BOX_NAME[reaction], r, g, b)
end

-- One box in the look: r, g, b the colour of the glow (the health bars' Brightness and Saturation on it), or nil for
-- dark at the total opacity `dark`. The fifth argument (a health atlas, 0.92.2's fill) is not used any more.
local function PaintBox(box, look, r, g, b, _, dark, opacity)
	if not r then
		local layer = BoxLayer(dark or C.BOX_ART)
		local black = CreateColor(0, 0, 0, layer)
		for _, band in ipairs(box.bands) do
			band:SetGradient("VERTICAL", black, black)
			band:SetShown(layer > 0)
		end
		return
	end
	r, g, b = Shade(look, r, g, b)
	for i, band in ipairs(box.bands) do
		-- VERTICAL runs from the bottom (first colour) to the top (second)
		local k = opacity or 1 -- a class's own Opacity
		local top, bottom = k * GlowAlpha(box.edges[i] / box.height), k * GlowAlpha(box.edges[i + 1] / box.height)
		band:SetGradient("VERTICAL", CreateColor(r, g, b, bottom), CreateColor(r, g, b, top))
		band:Show()
	end
end

-- An NPC's reaction as the name boxes group it: TAPPED for a mob someone else tagged, else by UnitReaction (5 and up
-- FRIENDLY - your pet too -, 4 NEUTRAL, below HOSTILE); FRIENDLY when it cannot be read, the plain green as before.
local function ReactionOf(unit)
	if not Yes(UnitPlayerControlled, unit) and Yes(UnitIsTapDenied, unit) then return "TAPPED" end
	local ok, reaction = pcall(UnitReaction, unit, "player")
	if not ok or type(reaction) ~= "number" or issecretvalue(reaction) then return "FRIENDLY" end
	return reaction >= 5 and "FRIENDLY" or reaction == 4 and "NEUTRAL" or "HOSTILE"
end

-- Whether a unit's box follows the NPCs' settings: anyone not a player (your pet too); your own frame never.
local function IsNpcBox(unit)
	return unit ~= "player" and UnitExists(unit) and not IsPlayerUnit(unit)
end

-- The colour a unit's box is filled with, and its opacity: a player's class colour with that class's settings
-- (nothing when the class cannot be read), an NPC's reaction colour with that reaction's settings. Dark is the
-- caller's.
local function BoxColor(unit)
	if IsPlayerUnit(unit) then
		local r, g, b = UnitClassRGB(unit)
		local class = ClassOf(unit)
		if class then return ClassTune(db, class, r, g, b) end
		return r, g, b
	end
	return NpcTune(db, ReactionOf(unit))
end

-- { Blizzard's frame, its unit, the players' Dark opacity, the NPCs' }; your frame is always a player's.
C.BOX_FRAMES = {
	{ "PlayerFrame", "player", "nameBoxAlpha", "nameBoxAlpha" },
	{ "TargetFrame", "target", "nameBoxAlphaTarget", "nameBoxNpcAlphaTarget" },
	{ "FocusFrame", "focus", "nameBoxAlphaFocus", "nameBoxNpcAlphaFocus" },
}
local nameBoxes = setmetatable({}, { __mode = "k" }) -- Blizzard's art frame -> its box of ours
local stripsHidden = setmetatable({}, { __mode = "k" }) -- Blizzard's ReputationColor -> true while ours covers it

-- Blizzard's strip under a box of ours: hidden while ours is drawn, its own alpha back after (touched only once ours
-- has been drawn, so Off on a fresh install leaves it alone).
local function HideStrip(main, hide)
	local strip = main.ReputationColor
	if type(strip) ~= "table" or (not hide and not stripsHidden[strip]) then return end
	stripsHidden[strip] = hide or nil
	pcall(strip.SetAlpha, strip, hide and 0 or 1)
end

-- Blizzard's strip back at full alpha while ours still covers it (report 20261118-152327, SpookieProbe 0.27.2's name
-- box record: our box painted for the druid at 15:20:01 with the strip hidden at the change, +0.5 s and +2 s; at
-- 15:23:27 the strip shown, visible, alpha 1, green, with no paint of ours in between - something outside SpookieUI
-- set its alpha back; SpookieProbe 0.28.1 records who). Held at 0 again on every event of the frame, which a player
-- target's health and power updates fire often. Only a read and, when needed, one SetAlpha.
KeepStrip = function(frame)
	local main = ContentMain(frame)
	local strip = main and main.ReputationColor
	if type(strip) ~= "table" or not stripsHidden[strip] then return end
	local ok, alpha = pcall(strip.GetAlpha, strip)
	if ok and type(alpha) == "number" and not issecretvalue(alpha) and alpha > 0 then pcall(strip.SetAlpha, strip, 0) end
end

-- What a box was painted for (0.99.116, the user 2026-11-15: an enemy player's box sometimes showed the NPCs' red
-- Hostile glow - 100 %, c20a0b in their settings - instead of the class's 45 % until the next target change, while
-- the health bar beside it, recoloured on every health update, had the class colour): "P" and the class for a player
-- ("P" alone while the class cannot be read), "N" and the reaction for an NPC, "-" for no unit. The frame's own events
-- for its unit (UNIT_NAME_UPDATE, UNIT_FACTION, UNIT_HEALTH, UNIT_PORTRAIT_UPDATE, ...) compare this and paint again
-- when the unit reads differently; 0.99.127 adds re-decisions of their own after a target / focus change (FollowUp,
-- below) and asks IsPlayerUnit, which falls back on the GUID when UnitIsPlayer says no.
local function BoxKind(unit)
	if not UnitExists(unit) then return "-" end
	if IsPlayerUnit(unit) then return "P" .. (ClassOf(unit) or "") end
	return "N" .. ReactionOf(unit)
end
local boxKinds = setmetatable({}, { __mode = "k" }) -- Blizzard's art frame -> BoxKind at its last paint

-- The name boxes' decision trail (0.99.127): the last 40 paints of the target's and focus's boxes, for SpookieProbe's
-- name box recorder (SpookieUI_NameBoxTrace, below) and docs/harness/namebox1115b.lua. Each: n (a running count), t
-- (GetTime), unit, why (what asked for the paint), was (the box's kind before), kind (BoxKind now), branch (class,
-- classUnknown, npc, dark, off), and the raw answers as plain words: isPlayer / guidPlayer / class / reaction ("secret"
-- when secret, "error" when the call failed). Never a name or a GUID.
local boxTrace = { list = {}, count = 0, max = 40, follow = { target = 0, focus = 0 }, delays = { 0.2, 1, 3 } } -- (and FollowUp's, below)
local function TraceBox(unit, why, was, kind, branch)
	if unit == "player" then return end
	local function Answer(fn, ...)
		local ok, a, b = pcall(fn, ...)
		if not ok then return "error" end
		if issecretvalue(a) or issecretvalue(b) then return "secret" end
		return a, b
	end
	local isPlayer = Answer(UnitIsPlayer, unit)
	local guid = Answer(UnitGUID, unit)
	local guidPlayer = guid
	if type(guid) == "string" and guid ~= "secret" and guid ~= "error" then guidPlayer = guid:sub(1, 7) == "Player-" end
	local c1, class = Answer(UnitClass, unit)
	if c1 == "secret" or c1 == "error" then class = c1 end
	local reaction = Answer(UnitReaction, unit, "player")
	boxTrace.count = boxTrace.count + 1
	local list = boxTrace.list
	list[#list + 1] = { n = boxTrace.count, t = GetTime(), unit = unit, why = why, was = was, kind = kind, branch = branch,
		isPlayer = isPlayer, guidPlayer = guidPlayer, class = type(class) == "string" and class or nil,
		reaction = (type(reaction) == "number" or reaction == "secret") and reaction or nil }
	if #list > boxTrace.max then table.remove(list, 1) end
end

-- alphaKey / npcAlphaKey: the frame's Dark opacity for a player / an NPC on it. Each group by its own look
-- (nameBoxPlayers / nameBoxNpcs): Class color or Reaction color, Dark, Blizzard's (off). why: who asked (the trail).
local function PaintNameBox(frame, unit, alphaKey, npcAlphaKey, why)
	if type(frame) ~= "table" or frame:IsForbidden() then return end
	local main = ContentMain(frame)
	local art = frame.TargetFrameContainer or frame.PlayerFrameContainer
	if not (main and main.HealthBarsContainer and art) or art:IsForbidden() then return end
	local box = nameBoxes[art]
	local was, kind = boxKinds[art], BoxKind(unit)
	boxKinds[art] = kind
	local npc = IsNpcBox(unit)
	local style = npc and db.nameBoxNpcs or db.nameBoxPlayers
	if not db.enabled or style == "off" then -- Off: Blizzard's art as it is
		if box then HideBox(box) end
		HideStrip(main, false)
		TraceBox(unit, why, was, kind, "off")
		return
	end
	if not box then
		box = NameBox(art, main.HealthBarsContainer, unit)
		nameBoxes[art] = box
	end
	local r, g, b, opacity
	if style ~= "dark" and UnitExists(unit) then r, g, b, opacity = BoxColor(unit) end
	local alpha = BoxAlpha(db[npc and npcAlphaKey or alphaKey])
	PaintBox(box, db, r, g, b, nil, alpha, opacity)
	-- the strip goes only while a band of ours is drawn: Dark at 30 % is Blizzard's art as it is, strip and all
	HideStrip(main, r ~= nil or BoxLayer(alpha) > 0)
	TraceBox(unit, why, was, kind, style == "dark" and "dark" or npc and "npc" or (r and ClassOf(unit)) and "class" or "classUnknown")
end

-- unit: only that frame's box (a target or focus change); nil: all three.
local function PaintNameBoxes(unit, why)
	for _, entry in ipairs(C.BOX_FRAMES) do
		if not unit or unit == entry[2] then PaintNameBox(_G[entry[1]], entry[2], entry[3], entry[4], why or "pass") end
	end
end

-- frame's box painted again only when its unit reads as something else than at the last paint (FollowClassification,
-- FollowUp). The health bar beside it is coloured again with it, so the two always show the same decision.
RecheckNameBox = function(frame, unit, why)
	if not (db and db.enabled) or type(frame) ~= "table" then return end
	local art = frame.TargetFrameContainer or frame.PlayerFrameContainer
	if not art or boxKinds[art] == nil or boxKinds[art] == BoxKind(unit) then return end
	PaintNameBoxes(unit, why or "recheck")
	ColorHealthBar(HealthBarOf(frame), unit, true)
end

-- Re-decisions after a target / focus change (0.99.127): the box is asked again 0.2 s, 1 s and 3 s after the paint,
-- whatever events come or not, so a unit that reads as something else a moment after the change (an NPC, then a
-- player; a player whose class is not known yet) gets its right box without waiting for an event of its frame. A
-- newer change makes the older timers do nothing (boxTrace.follow).
local function FollowUp(unit)
	local frame = unit == "target" and TargetFrame or unit == "focus" and FocusFrame or nil
	if not frame then return end
	boxTrace.follow[unit] = boxTrace.follow[unit] + 1
	local gen = boxTrace.follow[unit]
	for _, delay in ipairs(boxTrace.delays) do
		C_Timer.After(delay, Guard(function()
			if boxTrace.follow[unit] == gen then RecheckNameBox(frame, unit, "timer") end
		end))
	end
end

-- SpookieProbe's name box recorder (SpookieProbe/NameBox.lua): read only. A copy of the trail above, oldest first,
-- and the kinds the target's and focus's boxes were last painted for.
function SpookieUI_NameBoxTrace()
	local copy = {}
	for i, e in ipairs(boxTrace.list) do
		local c = {}
		for k, v in pairs(e) do c[k] = v end
		copy[i] = c
	end
	local function KindOf(frame)
		local art = type(frame) == "table" and (frame.TargetFrameContainer or frame.PlayerFrameContainer)
		return art and boxKinds[art] or nil
	end
	return { version = ns.VERSION, entries = copy, count = boxTrace.count,
		target = KindOf(TargetFrame), focus = KindOf(FocusFrame) }
end

--------------------------------------------------------------------------------
-- Portraits
--
-- Blizzard swaps a player's 3D portrait for the class atlas ("classicon-hunter": a bow filling the whole circle)
-- when the cvars ReplaceMyPlayerPortrait / ReplaceOtherPlayerPortraits are on (UnitFrame.lua:182,1058). This
-- runs after Blizzard's UnitFramePortrait_Update: Blizzard's (mode "portrait") leaves its picture alone, so those
-- two settings of Blizzard's keep working; 2D (0.97.4) draws the unit's flat face (SetPortraitTexture) whatever those
-- settings say, round under Blizzard's own mask; Class icon draws the square class icon
-- (Interface\Icons\ClassIcon_<class>) cropped by the zoom setting so the bow is a bow; 3D a model of ours.
-- Blizzard redraws its portrait on UNIT_PORTRAIT_UPDATE, PORTRAITS_UPDATED and every UnitFrame_Update (a new target
-- or focus), always through UnitFramePortrait_Update, which is hooked: ours follows each redraw. The portrait texture is Blizzard's; only
-- SetTexture/SetAtlas/SetTexCoord are called on it, and what Blizzard draws is put back when ours goes (Blizzard's
-- picked, or the module off).
--------------------------------------------------------------------------------

C.PORTRAIT_FRAMES = { [PlayerFrame] = "player", [TargetFrame] = "target", [FocusFrame] = "focus" }
C.PORTRAIT_DISC = { 0.07, 0.07, 0.08 } -- the dark disc behind a shrunk portrait or a 3D model

-- mode "portrait": Blizzard's own picture, left as Blizzard draws it (the face, or the class atlas with its
-- class-portrait cvars on; options audit 2026-10-18: it drew the face over those cvars); "face": the unit's flat 2D
-- face, also with those cvars on; "icon": the class's square spell-book icon; "model": the 3D character. An older
-- saved "atlas" reads as icon.
local function PortraitMode(mode)
	if mode == "atlas" then return "icon" end
	if mode == "icon" or mode == "model" or mode == "face" then return mode end
	return "portrait"
end

-- The sliders run -40..40: a saved or imported value outside that (or no number) is held to it, so the camera and
-- the shrink never get a NaN, an infinity or a negative size.
local function PortraitZoom(zoom)
	if type(zoom) ~= "number" or issecretvalue(zoom) or zoom ~= zoom then return 0 end
	return math.max(-40, math.min(40, zoom))
end

-- The class icon file; Blizzard's class atlas stands in when the client lacks the file (texture:SetTexture false).
local function ClassIconPath(class)
	return "Interface\\Icons\\ClassIcon_" .. class:sub(1, 1) .. class:sub(2):lower()
end

-- A dark disc under a circle mask, for behind a portrait.
local function Disc(parent, layer, sublevel)
	local disc = parent:CreateTexture(nil, layer, nil, sublevel)
	disc:SetColorTexture(C.PORTRAIT_DISC[1], C.PORTRAIT_DISC[2], C.PORTRAIT_DISC[3], 1)
	local mask = parent:CreateMaskTexture()
	mask:SetAtlas("CircleMask")
	mask:SetAllPoints(disc)
	disc:AddMaskTexture(mask)
	return disc
end

-- Zoomed out (a negative zoom): the portrait drawn smaller in its place over a dark disc of ours, so the whole
-- square icon fits inside the ring. Blizzard's portrait texture and mask are only moved and sized (widget methods);
-- what they were is remembered per region (weak table, nothing written into Blizzard's frames) and put back at zoom
-- 0 or more. The target's mask hangs off its portrait (TargetFrame.xml) and would shrink with it, so it is
-- re-hung on the disc; the player's mask is anchored on its own and stays.
local portraitOriginals = setmetatable({}, { __mode = "k" })
local backdrops = setmetatable({}, { __mode = "k" })

local function PortraitMaskOf(frame)
	local container = frame.TargetFrameContainer or frame.PlayerFrameContainer
	if not container or container:IsForbidden() then return end
	local mask = container.PortraitMask or container.PlayerPortraitMask
	return container, (mask and not mask:IsForbidden()) and mask or nil
end

-- Blizzard's portrait as it was before we touched it: its point, size, centre, and its mask's points.
local function PortraitOriginal(frame, portrait)
	local orig = portraitOriginals[portrait]
	if orig then return orig end
	local container, mask = PortraitMaskOf(frame)
	if not container then return end
	local ok, point, rel, relPoint, x, y = pcall(portrait.GetPoint, portrait, 1)
	local okSize, w, h = pcall(portrait.GetSize, portrait)
	x, y, w, h = ns.Plain(x, "number") or 0, ns.Plain(y, "number") or 0, ns.Plain(w, "number"), ns.Plain(h, "number")
	if not (ok and type(point) == "string" and okSize and w and h and w > 0) then return end
	orig = { point = point, rel = rel or container, relPoint = relPoint or point, x = x, y = y, w = w, h = h, maskPoints = {},
		cx = x + (point:find("LEFT") and w / 2 or point:find("RIGHT") and -w / 2 or 0),
		cy = y + (point:find("TOP") and -h / 2 or point:find("BOTTOM") and h / 2 or 0) }
	if mask then
		local okN, n = pcall(mask.GetNumPoints, mask)
		for i = 1, okN and n or 0 do
			local okP, mp, mrel, mrelPoint, mx, my = pcall(mask.GetPoint, mask, i)
			if okP and mp then orig.maskPoints[#orig.maskPoints + 1] = { mp, mrel, mrelPoint, mx or 0, my or 0 } end
		end
	end
	portraitOriginals[portrait] = orig
	return orig
end

local function ShrinkPortrait(frame, portrait, scale)
	local orig = PortraitOriginal(frame, portrait)
	if not orig then return end
	local container, mask = PortraitMaskOf(frame)
	local backdrop = backdrops[portrait]
	if scale >= 1 then
		if orig.shrunk then
			portrait:ClearAllPoints()
			portrait:SetPoint(orig.point, orig.rel, orig.relPoint, orig.x, orig.y)
			portrait:SetSize(orig.w, orig.h)
			if mask and #orig.maskPoints > 0 then
				mask:ClearAllPoints()
				for _, mp in ipairs(orig.maskPoints) do mask:SetPoint(mp[1], mp[2], mp[3], mp[4], mp[5]) end
			end
			if backdrop then backdrop:Hide() end
			orig.shrunk = nil
		end
		return
	end
	if not backdrop then
		backdrop = Disc(container, "BACKGROUND", 0) -- under the portrait (sublevel 1) and the art (2)
		backdrops[portrait] = backdrop
	end
	backdrop:ClearAllPoints()
	backdrop:SetPoint("CENTER", orig.rel, orig.relPoint, orig.cx, orig.cy)
	backdrop:SetSize(orig.w, orig.h)
	backdrop:Show()
	if mask and #orig.maskPoints > 0 then
		mask:ClearAllPoints()
		for _, mp in ipairs(orig.maskPoints) do
			mask:SetPoint(mp[1], mp[2] == portrait and backdrop or mp[2], mp[3], mp[4], mp[5])
		end
	end
	portrait:ClearAllPoints()
	portrait:SetPoint("CENTER", orig.rel, orig.relPoint, orig.cx, orig.cy)
	portrait:SetSize(orig.w * scale, orig.h * scale)
	orig.shrunk = true
end

-- The 3D model: a PlayerModel of ours where Blizzard's portrait was, one frame level under the container so the
-- ring art stays on top, over a dark disc drawn on the unit frame itself (under everything). Blizzard's 2D portrait
-- is kept at alpha 0 while the model shows. A model frame cannot be masked and draws everything inside its own
-- rectangle: at the portrait's full square its corners ran past the round ring (the user's screenshot 2026-10-21:
-- the hunter's bow tip outside the circle at the top left). So the model is the square inscribed in the circle
-- (ModelSide), centred on it, and nothing it draws can leave the ring. The zoom slider is the camera: 0 shows the head
-- and shoulders, -40 the whole body, +20 the face.
local models = setmetatable({}, { __mode = "k" })

-- The side of the square inside a circle of this diameter (its corners on the circle, never past it).
local function ModelSide(diameter)
	if type(diameter) ~= "number" or diameter ~= diameter or diameter <= 0 or diameter == math.huge then return 1 end
	return math.max(1, math.floor(diameter / math.sqrt(2)))
end

local function ModelOf(frame, portrait)
	local model = models[frame]
	if model then return model end
	local orig = PortraitOriginal(frame, portrait)
	local container = PortraitMaskOf(frame)
	if not (orig and container) then return end
	local disc = Disc(frame, "BACKGROUND")
	disc:SetSize(orig.w, orig.h)
	disc:SetPoint("CENTER", orig.rel, orig.relPoint, orig.cx, orig.cy)
	model = CreateFrame("PlayerModel", nil, frame)
	local side = ModelSide(math.min(orig.w, orig.h))
	model:SetSize(side, side)
	model:SetPoint("CENTER", orig.rel, orig.relPoint, orig.cx, orig.cy)
	model:SetFrameLevel(math.max(0, container:GetFrameLevel() - 1))
	model.disc = disc
	models[frame] = model
	return model
end

local function ShowModel(frame, portrait, unit, zoom)
	local model = ModelOf(frame, portrait)
	if not model then return end
	model:SetUnit(unit)
	if model.SetPortraitZoom then model:SetPortraitZoom(math.max(0, math.min(1, 0.8 + zoom / 50))) end
	model:SetPosition(0, 0, 0)
	model.disc:Show()
	model:Show()
	portrait:SetAlpha(0)
end

local function HideModel(frame, portrait)
	local model = models[frame]
	if model then model:Hide() model.disc:Hide() end
	if portrait then portrait:SetAlpha(1) end
end

-- Whether Blizzard draws the unit's class atlas instead of its face (UnitFrame_ShouldReplacePortrait,
-- UnitFrame.lua:1060, read again here: a human player and the cvar for you or for others).
local function ClassReplacesFace(unit)
	local okH, human = pcall(UnitIsHumanPlayer, unit)
	if not (okH and ns.Plain(human, "boolean")) then return false end
	local okU, you = pcall(UnitIsUnit, unit, "player")
	return GetCVarBool((okU and ns.Plain(you, "boolean")) and "ReplaceMyPlayerPortrait" or "ReplaceOtherPlayerPortraits") and true or false
end

-- What Blizzard's UnitFramePortrait_Update draws (UnitFrame.lua:182), drawn by us: the class atlas under its cvars,
-- else the face. For putting Blizzard's picture back, and for the preview's Blizzard's portraits.
local function BlizzardPortrait(texture, unit, disableMask)
	if ClassReplacesFace(unit) then
		local _, class = UnitClass(unit)
		local atlas = type(class) == "string" and not issecretvalue(class) and GetClassAtlas and GetClassAtlas(class)
		if atlas then texture:SetAtlas(atlas) return end
	end
	SetPortraitTexture(texture, unit, disableMask)
end

-- Portraits a class icon, a crop or a shrink of ours is on (weak: nothing written into Blizzard's frames).
local portraitsTouched = setmetatable({}, { __mode = "k" })

-- Blizzard's picture back, as it would draw it now: no crop, no shrink.
local function RestorePortrait(frame, portrait, unit)
	portraitsTouched[portrait] = nil
	portrait:SetTexCoord(0, 1, 0, 1)
	ShrinkPortrait(frame, portrait, 1)
	if unit and UnitExists(unit) then BlizzardPortrait(portrait, unit, frame.disablePortraitMask) end
end

local function ApplyPortrait(frame)
	if not (db and db.enabled) or frame:IsForbidden() then return end
	local unit = C.PORTRAIT_FRAMES[frame]
	local portrait = frame.portrait
	if not (unit and portrait) or not UnitExists(unit) then return end
	local you = unit == "player"
	local mode = PortraitMode(you and db.portrait or db.portraitOthers)
	local zoom = PortraitZoom(you and db.portraitZoom or db.portraitZoomOthers)
	if mode == "model" then
		ShowModel(frame, portrait, unit, zoom)
		return
	end
	HideModel(frame, portrait)
	-- 2D: the unit's face as Blizzard draws it without its class-portrait settings (UnitFramePortrait_Update), the
	-- zoom as for the class icon. Players and NPCs alike.
	if mode == "face" then
		portraitsTouched[portrait] = true
		SetPortraitTexture(portrait, unit, frame.disablePortraitMask)
		local inset = math.max(0, zoom) / 100
		portrait:SetTexCoord(inset, 1 - inset, inset, 1 - inset) -- also clears the class atlas's coordinates
		ShrinkPortrait(frame, portrait, 1 + math.min(0, zoom) / 100)
		return
	end
	-- Blizzard's, and an NPC under Class icon: Blizzard's own portrait, a crop of ours from before taken off.
	if mode == "portrait" or not IsPlayerUnit(unit) then
		if portraitsTouched[portrait] then RestorePortrait(frame, portrait, unit) end
		return
	end
	local _, class = UnitClass(unit)
	if type(class) ~= "string" or issecretvalue(class) then return end
	portraitsTouched[portrait] = true
	local ok, set = pcall(portrait.SetTexture, portrait, ClassIconPath(class))
	if not ok or set == false then
		local atlas = GetClassAtlas and GetClassAtlas(class)
		if atlas then portrait:SetAtlas(atlas) end
		return
	end
	local inset = math.max(0, zoom) / 100
	portrait:SetTexCoord(inset, 1 - inset, inset, 1 - inset)
	ShrinkPortrait(frame, portrait, 1 + math.min(0, zoom) / 100)
end

local function ApplyPortraits()
	for frame in pairs(C.PORTRAIT_FRAMES) do ApplyPortrait(frame) end
end

-- The module off: the models away and Blizzard's portraits back.
local function RestorePortraits()
	for frame, unit in pairs(C.PORTRAIT_FRAMES) do
		if not frame:IsForbidden() then
			HideModel(frame, frame.portrait)
			if frame.portrait and portraitsTouched[frame.portrait] then RestorePortrait(frame, frame.portrait, unit) end
		end
	end
end

--------------------------------------------------------------------------------
-- Target of target: an offset from where Blizzard puts it
--
-- Edit Mode moves the target frame, never its target-of-target, which hangs off the target frame's bottom right
-- corner. The offset here is added to Blizzard's own point. The frame is a secure unit button: it can only be
-- anchored out of combat, so a change made in combat waits for it to end.
--------------------------------------------------------------------------------

local totPending, totMoved

local function PlaceToT()
	if not TargetFrameToT or TargetFrameToT:IsForbidden() then return end
	local wanted = db.enabled and (db.totX ~= 0 or db.totY ~= 0)
	-- nothing to put anywhere: nothing is owed either (an offset set in a fight, then the module switched off in it)
	if not wanted and not totMoved then totPending = false return end
	if InCombatLockdown() then totPending = true return end
	totPending = false
	totMoved = wanted
	PlaceFromBlizzard(TargetFrameToT, wanted and db.totX or 0, wanted and db.totY or 0)
end

--------------------------------------------------------------------------------
-- Names and status texts
--------------------------------------------------------------------------------

-- The status texts (TextStatusBar: TextString, LeftText, RightText) of every bar we colour, in the chosen font.
-- Blizzard only writes text into them, so a font set once holds; "Default" puts Blizzard's back.
-- One status text in the chosen font (the live ones and the preview's).
-- id: the number it shows ("targetPowerValue"), whose own Size change (<id>Size, the user 2026-10-17: "...") goes on the Size of all of them.
local function StatusSize(id)
	local size = tonumber(db.statusSize) or 10
	local change = id and tonumber(db[id .. "Size"]) or 0
	return math.max(6, size + change)
end

local function StatusFont(text, id)
	if type(text) ~= "table" then return end
	local flags = db.statusOutline ~= "default" and Style.Flags(db.statusOutline, false) or nil
	pcall(Style.ApplyFont, text, db.statusFont ~= UNCHANGED and db.statusFont or nil, StatusSize(id), flags)
	pcall(text.SetDrawLayer, text, "OVERLAY", 7) -- above the fill and the shade layers we draw on the bar
end

local StatusTextIds -- (below, with the numbers' settings) live status text -> the number it shows

local function ApplyStatusFonts()
	local ids = StatusTextIds()
	for _, frame in pairs({ PlayerFrame, PetFrame, TargetFrame, FocusFrame, TargetFrameToT, FocusFrameToT }) do
		for _, bar in pairs({ HealthBarOf(frame), ManaBarOf(frame) }) do -- pairs: a missing bar leaves a hole
			if bar and not bar:IsForbidden() then
				for _, text in pairs({ bar.TextString, bar.HealthBarText, bar.ManaBarText, bar.LeftText, bar.RightText }) do StatusFont(text, ids[text]) end
			end
		end
	end
end

-- Your name and the target's and focus's: the ones the offsets move. The pet's (PetName) and the targets of target
-- and focus (.Name on the frame) take the font only.
local function OffsetNames()
	local names = { PlayerName }
	for _, frame in ipairs({ TargetFrame, FocusFrame }) do
		local main = ContentMain(frame)
		if main and main.Name then names[#names + 1] = main.Name end
	end
	return names
end

local function ApplyFonts()
	ApplyStatusFonts()
	local names = OffsetNames()
	names[#names + 1] = PetName
	for _, frame in ipairs({ TargetFrameToT, FocusFrameToT }) do
		if frame and frame.Name then names[#names + 1] = frame.Name end
	end
	for _, name in ipairs(names) do
		if type(name) == "table" then Style.ApplyNameFont(name, db.nameFont, db.nameSize, Style.Flags(db.nameOutline, db.nameSharp)) end
	end
end

-- The offsets from Blizzard's place. A name is touched only while an offset is set, and once more to put Blizzard's
-- place back when it goes (off, or both offsets 0) - so with no offset nothing moves a name, in combat or out.
local namesMoved = false

local function NamesWanted() return db.enabled and (db.nameOffsetX ~= 0 or db.nameOffsetY ~= 0) end

local function PlaceNames()
	local wanted = NamesWanted()
	if not (wanted or namesMoved) then return end
	namesMoved = wanted
	local dx, dy = wanted and db.nameOffsetX or 0, wanted and db.nameOffsetY or 0
	for _, name in ipairs(OffsetNames()) do PlaceFromBlizzard(name, dx, dy) end
end

-- Each bar's status texts, moved together from Blizzard's place, one part at a time (report 20261016-114308, the user:
-- "..."; Camelot's
-- TargetFrame.lua hangs the target's and focus's mana bar 4 past the health bar's end with its right text 3 in, the
-- health text 5 in: their mana number ends 6 further right). As the names: touched only while the text has an offset,
-- and once more to put Blizzard's place back.
-- Every number on its own (the user, 2026-10-17: "..."): TextStatusBar.lua shows the percent in LeftText and the value in RightText for BOTH, one text in the
-- middle (TextString) for NUMERIC and PERCENT. The settings are <part><text>X / <part><text>Y, text Percent, Value or
-- Single (STATUS_TEXTS).
-- homes: Blizzard's XML places of the bar's three texts on their parent, x of Percent (LEFT), Value (RIGHT) and Single
-- (CENTER) - used only when the live place reads secret (BlizzardPoint). PlayerFrame.xml (the health texts on
-- HealthBarsContainer, the power texts on the mana bar), TargetFrame.xml with Camelot's TargetFrame.lua (the mana
-- number RIGHT -3), PetFrame.xml. The focus frame is the target's template.
C.STATUS_PARTS = {
	{ value = "playerHealth", label = "Your health", frame = "PlayerFrame", power = false, homes = { 2, -2, 0 } },
	{ value = "playerPower", label = "Your power", frame = "PlayerFrame", power = true, homes = { 2, -2, 0 } },
	{ value = "petHealth", label = "Pet health", frame = "PetFrame", power = false, homes = { 0, 0, 0 } },
	{ value = "petPower", label = "Pet power", frame = "PetFrame", power = true, homes = { 4, 0, 2 } },
	-- Build 70755 (Camelot TargetFrame.lua): health number RIGHT -3 (set on every target change), power texts LEFT 6,
	-- RIGHT -7, CENTER 0 (set in OnLoad); were -5 and 2 / -3 / -4.
	{ value = "targetHealth", label = "Target health", frame = "TargetFrame", power = false, homes = { 2, -3, 0 } },
	{ value = "targetPower", label = "Target power", frame = "TargetFrame", power = true, homes = { 6, -7, 0 } },
	{ value = "focusHealth", label = "Focus health", frame = "FocusFrame", power = false, homes = { 2, -3, 0 } },
	{ value = "focusPower", label = "Focus power", frame = "FocusFrame", power = true, homes = { 6, -7, 0 } },
}
-- mock: the preview bar's text of that kind (Modules/UnitFrames/Preview.lua BAR_TEXTS); both: shown for BOTH; home:
-- its point and its x in the part's homes.
C.STATUS_TEXTS = {
	{ id = "Percent", fields = { "LeftText" }, label = " %", mock = "left", both = true, home = { "LEFT", 1 } },
	{ id = "Value", fields = { "RightText" }, label = " number", mock = "right", both = true, home = { "RIGHT", 2 } },
	{ id = "Single", fields = { "TextString", "HealthBarText", "ManaBarText" }, label = "", mock = "center", both = false, home = { "CENTER", 3 } },
}

-- A text's XML place in its part ({ point, x, y } for BlizzardPoint).
local function TextHome(part, text) return { text.home[1], part.homes[text.home[2]], 0 } end

local function StatusBarOf(part)
	local frame = _G[part.frame]
	local bar = frame and (part.power and ManaBarOf(frame) or HealthBarOf(frame))
	if bar and not bar:IsForbidden() then return bar end
end

-- Every status text's Blizzard place, read now: at load and on each refresh, before Blizzard writes a secret value
-- into it when that can still be read (BlizzardPoint keeps the first one it gets).
local function ReadStatusPlaces()
	for _, part in ipairs(C.STATUS_PARTS) do
		local bar = StatusBarOf(part)
		if bar then
			for _, text in ipairs(C.STATUS_TEXTS) do
				for _, field in ipairs(text.fields) do
					local region = bar[field]
					if type(region) == "table" then BlizzardPoint(region, TextHome(part, text)) end
				end
			end
		end
	end
end
pcall(ReadStatusPlaces)

-- The settings' name of the number a live status text shows ("targetPowerValue"), for its own size.
function StatusTextIds()
	local ids = {}
	for _, part in ipairs(C.STATUS_PARTS) do
		local bar = StatusBarOf(part)
		if bar then
			for _, text in ipairs(C.STATUS_TEXTS) do
				for _, field in ipairs(text.fields) do
					local region = bar[field]
					if type(region) == "table" and not ids[region] then ids[region] = part.value .. text.id end
				end
			end
		end
	end
	return ids
end
local textsMoved = {} -- <part><text> -> true while that text sits off Blizzard's place
local statusPart = "targetPowerValue" -- the number the page's X and Y show (this session only)
C.STATUS_KEYS = {} -- all 72 settings (X, Y and Size of 24 numbers), for the page's changed dot, count and Reset
for _, part in ipairs(C.STATUS_PARTS) do
	for _, text in ipairs(C.STATUS_TEXTS) do
		C.STATUS_KEYS[#C.STATUS_KEYS + 1] = part.value .. text.id .. "X"
		C.STATUS_KEYS[#C.STATUS_KEYS + 1] = part.value .. text.id .. "Y"
		C.STATUS_KEYS[#C.STATUS_KEYS + 1] = part.value .. text.id .. "Size"
	end
end

-- BOTH (and NONE, which the preview shows as BOTH) puts two numbers on a bar, NUMERIC and PERCENT one.
local function StatusBoth()
	local ok, mode = pcall(GetCVar, "statusTextDisplay")
	return not (ok and (mode == "NUMERIC" or mode == "PERCENT"))
end

-- The page's choice of number: the ones the game shows now, a moved one marked so none is forgotten off screen.
local function StatusChoices()
	local choices, both = {}, StatusBoth()
	for _, part in ipairs(C.STATUS_PARTS) do
		for _, text in ipairs(C.STATUS_TEXTS) do
			if text.both == both then
				local id = part.value .. text.id
				local changed = db and ((db[id .. "X"] or 0) ~= 0 or (db[id .. "Y"] or 0) ~= 0 or (db[id .. "Size"] or 0) ~= 0)
				local label = part.label .. text.label
				-- no parentheses in a choice (docs/DESIGN.md); the select is wide enough for the longest marked one
				choices[#choices + 1] = { value = id, label = changed and label .. " \194\183 changed" or label }
			end
		end
	end
	return choices
end

-- A number's name on the page ("Target power %"), for the preview's tooltip.
local function NumberLabel(id)
	for _, part in ipairs(C.STATUS_PARTS) do
		for _, text in ipairs(C.STATUS_TEXTS) do
			if part.value .. text.id == id then return part.label .. text.label end
		end
	end
	return id
end

-- The chosen number, kept to one the game shows now (the display setting changed under the page: its first one).
local function StatusPart()
	for _, choice in ipairs(StatusChoices()) do
		if choice.value == statusPart then return statusPart end
	end
	statusPart = StatusChoices()[1].value
	return statusPart
end

-- A live status text's Blizzard place for the number id ("targetPowerValue"), for the preview.
local function StatusPlace(region, id)
	for _, part in ipairs(C.STATUS_PARTS) do
		for _, text in ipairs(C.STATUS_TEXTS) do
			if part.value .. text.id == id then return BlizzardPoint(region, TextHome(part, text)) end
		end
	end
	return BlizzardPoint(region)
end

local function PlaceStatusTexts()
	for _, part in ipairs(C.STATUS_PARTS) do
		local bar = StatusBarOf(part)
		if bar then
			for _, text in ipairs(C.STATUS_TEXTS) do
				local id = part.value .. text.id
				local dx, dy = db[id .. "X"] or 0, db[id .. "Y"] or 0
				local wanted = db.enabled and (dx ~= 0 or dy ~= 0)
				if wanted or textsMoved[id] then
					textsMoved[id] = wanted or nil
					local done = {}
					for _, field in ipairs(text.fields) do
						local region = bar[field]
						if type(region) == "table" and not done[region] then
							done[region] = true
							PlaceFromBlizzard(region, wanted and dx or 0, wanted and dy or 0, TextHome(part, text))
						end
					end
				end
			end
		end
	end
end

-- Build 70755: Camelot's TargetFrameMixin:UpdateHealthBarVisuals does HealthBarsContainer.RightText:SetPoint("RIGHT",
-- -3, 0) on every target / focus change (Update -> CheckClassification), over our offset. Called from the OnEvent
-- hook above, after Blizzard's handler: Blizzard's place is that point (not read live - the hook also runs on events
-- where Blizzard did not place it, and the live point would then be ours), and an offset in use goes back on.
function HealthValueReplaced(frame)
	if not db then return end
	for _, part in ipairs(C.STATUS_PARTS) do
		if not part.power and _G[part.frame] == frame then
			local bar = StatusBarOf(part)
			local region = bar and bar.RightText
			local okP, parent = false, nil
			if type(region) == "table" then okP, parent = pcall(region.GetParent, region) end
			if okP and ns.IsPlain(parent) then
				local text = C.STATUS_TEXTS[2] -- Value (RightText)
				blizzardPoints[region] = { "RIGHT", parent, "RIGHT", part.homes[text.home[2]], 0 }
				local id = part.value .. text.id
				if textsMoved[id] then PlaceFromBlizzard(region, db[id .. "X"] or 0, db[id .. "Y"] or 0) end
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- What the next frame's pass redoes (M4, audit 2026-10-08): a target change restyles only the target and its target
-- (bars and name strip), a focus change only the focus pair; the portraits follow Blizzard's own
-- UnitFramePortrait_Update (hooked below). PLAYER_ENTERING_WORLD redoes everything. One guarded pass, built once;
-- every event in the same frame shares it.
local passQueued, passFull, passTarget, passFocus, passToT = false, false, false, false, false
local events = CreateFrame("Frame") -- its OnEvent is set under the pass, which lets one event go itself

local RunPass = Guard(function()
	passQueued = false
	local full, target, focus, tot = passFull, passTarget, passFocus, passToT
	passFull, passTarget, passFocus, passToT = false, false, false, false
	-- before the switch is looked at: a module switched off in a fight still owes the target of target its way back
	-- (Refresh keeps PLAYER_REGEN_ENABLED for it; audit 2026-11-11: it stayed moved until a /reload)
	if tot and totPending then PlaceToT() end
	if not db.enabled then
		-- nothing owed any more: a switched-off module listens to nothing (Refresh had kept this one event)
		if not totPending then events:UnregisterEvent("PLAYER_REGEN_ENABLED") end
		return
	end
	if full then
		ColorKnownHealthBars()
		PaintNameBoxes(nil, "full")
		ApplyPortraits()
		ApplyFonts()
		PlaceNames()
		PlaceStatusTexts()
		PlaceToT()
		return
	end
	if target or focus then styleGeneration = styleGeneration + 1 end
	if target then
		PaintNameBoxes("target", "target")
		ColorHealthBar(HealthBarOf(TargetFrame), "target", true)
		ColorHealthBar(HealthBarOf(TargetFrameToT), "targettarget", true)
		FollowUp("target")
	end
	if focus then
		PaintNameBoxes("focus", "focus")
		ColorHealthBar(HealthBarOf(FocusFrame), "focus", true)
		ColorHealthBar(HealthBarOf(FocusFrameToT), "focustarget", true)
		FollowUp("focus")
	end
	-- the page's preview draws a live NPC target as that NPC (Preview.lua RefreshView): drawn again while in sight.
	-- After the live boxes (0.99.127): an error in the preview can no longer keep the target's box from its paint.
	if target and ns.UnitFramePreview then Guard(ns.UnitFramePreview.Refresh)() end
end)

events:SetScript("OnEvent", function(_, event, unit)
	if event == "PLAYER_ENTERING_WORLD" then passFull = true
	elseif event == "PLAYER_REGEN_ENABLED" then passToT = true
	elseif event == "PLAYER_TARGET_CHANGED" then passTarget = true
	elseif event == "PLAYER_FOCUS_CHANGED" then passFocus = true
	elseif event == "UNIT_FACTION" then
		if unit == "focus" then passFocus = true else passTarget = true end
	end
	-- One frame later: Blizzard's own handlers for the same event have coloured and laid out the frame by then.
	if not passQueued then
		passQueued = true
		C_Timer.After(0, RunPass)
	end
end)

-- Blizzard's health bar, portrait and name passes on global functions, followed the first time the frames are
-- enhanced (plan 2026-10-12 Task 25), not at load: a hook stays until /reload, so every body checks the switch.
-- PlayerFrame_UpdatePlayerNameTextAnchor places your name anew (entering and leaving a vehicle, often in combat): its
-- new point is Blizzard's, and an offset, when one is set, goes on it again.
local framesHooked = false
local function HookFrames()
	if framesHooked then return end
	framesHooked = true
	FollowClassification()
	if UnitFrameHealthBar_Update then
		hooksecurefunc("UnitFrameHealthBar_Update", Guard(function(bar, unit) ColorHealthBar(bar, unit) end))
	end
	if UnitFramePortrait_Update then
		hooksecurefunc("UnitFramePortrait_Update", Guard(ApplyPortrait))
	end
	if PlayerFrame_UpdatePlayerNameTextAnchor and PlayerName then
		hooksecurefunc("PlayerFrame_UpdatePlayerNameTextAnchor", Guard(function()
			blizzardPoints[PlayerName] = nil
			if NamesWanted() then PlaceFromBlizzard(PlayerName, db.nameOffsetX, db.nameOffsetY) end
		end))
	end
	ns.Features.Hooked({ "unitFrameLook", "unitHealthColours", "unitPortraits" }, function() return db and db.enabled and true or false end)
end

local function Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	if db.enabled then
		HookFrames()
		events:RegisterEvent("PLAYER_ENTERING_WORLD")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		events:RegisterEvent("PLAYER_TARGET_CHANGED")
		if C_EventUtils.IsEventValid("PLAYER_FOCUS_CHANGED") then events:RegisterEvent("PLAYER_FOCUS_CHANGED") end
		events:RegisterUnitEvent("UNIT_FACTION", "target", "focus")
	end
	Guard(function()
		ReadStatusPlaces() -- Blizzard's places of the numbers, while they can still be read
		-- Off leaves Blizzard's fonts alone (quality sweep 2026-09-28: a fresh install took the names' outline);
		-- switching off after use keeps our fonts until /reload. The names' places go back to Blizzard's.
		if db.enabled then ApplyFonts() end
		PlaceNames()
		PlaceStatusTexts()
		PlaceToT()
		if db.enabled then ApplyPortraits() else RestorePortraits() end
		if ns.UnitFramePreview then ns.UnitFramePreview.Refresh() end
		-- Guarded on its own (review 0.78.1): an error in the orb must not stop the colouring below.
		if ns.ThreatOrb then Guard(ns.ThreatOrb.Refresh)(db) end
		-- The mana spark (ManaSpark.lua) has its own switch too and draws with the frames' switch off.
		if ns.ManaSpark then Guard(ns.ManaSpark.Refresh)(db) end
		ColorKnownHealthBars()
		PaintNameBoxes(nil, "refresh") -- after the bars: FillAtlas has read their own atlas before a texture of ours replaced it
		-- the level under the skull: hidden while on, Blizzard's alpha back when switched off
		SyncLevel(TargetFrame)
		SyncLevel(FocusFrame)
	end)()
	-- Switched off in a fight with the target of target moved: its way back waits for the fight's end (RunPass). The
	-- event is let go at the next Refresh.
	if not db.enabled and totPending then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
end

-- What the preview (Modules/UnitFrames/Preview.lua) draws with, so it is drawn exactly as the live frames are.
ns.UnitFrameLook = {
	UNCHANGED = UNCHANGED,
	SyncLevel = SyncLevel,             -- (frame): Blizzard's level text at alpha 0 while its skull shows (harness)
	Paint = PaintBar,                  -- (bar, look, r, g, b): a bar in the look; r nil = Blizzard's art
	FillAtlas = FillAtlas,             -- (bar): Blizzard's fill atlas, as it was before a texture of ours
	Friendly = Friendly,               -- { r, g, b }: friendly NPCs, your pet, a flat texture with no other colour
	Hostile = Hostile,
	BoxAlpha = BoxAlpha,               -- a saved opacity percent as 0..1
	NameBox = NameBox,                 -- (owner, health bars' container, kind): a name box's fill, "player" or the target's
	PaintBox = PaintBox,               -- (box, look, r, g, b, atlas, dark, opacity): r nil = dark at that total opacity
	ClassTune = ClassTune,             -- (look, class, r, g, b) -> r, g, b, opacity: a class's own name box
	NpcTune = NpcTune,                 -- (look, reaction) -> r, g, b, opacity: a reaction's own name box (NPCs)
	ReactionBase = ReactionBase,       -- (look, reaction) -> r, g, b: a reaction's colour before its own settings
	ReactionOf = ReactionOf,           -- (unit) -> "FRIENDLY" / "NEUTRAL" / "HOSTILE" / "TAPPED"
	ReactionColor = ReactionColor,     -- (unit) -> r, g, b: the health bars' reaction colour, nil when unread
	NPC_REACTIONS = C.NPC_REACTIONS, NPC_REACTION_LABEL = C.NPC_REACTION_LABEL, NPC_BOX_KEYS = C.NPC_BOX_KEYS, NpcBoxKey = NpcBoxKey,
	BOX_CLASSES = C.BOX_CLASSES, BOX_CLASS_NAME = C.BOX_CLASS_NAME, CLASS_BOX_KEYS = C.CLASS_BOX_KEYS, ClassBoxKey = ClassBoxKey, FromHex = FromHex, ToHex = ToHex,
	ClassHealth = ClassHealth,         -- (look, class, r, g, b) -> r, g, b: a class's own health colour, before Shade
	MaskOf = MaskOf,                   -- (bar): the mask our layers on it go under (the harness: docs/harness/barmask.lua)
	ShadeLayers = function(bar) return shades[bar] end,
	CLASS_HEALTH_KEYS = C.CLASS_HEALTH_KEYS, ClassHealthKey = ClassHealthKey,
	HideBox = HideBox,
	STATUS_TEXTS = C.STATUS_TEXTS,       -- the numbers on a bar, each with its own offsets (<part><text>X / Y)
	NumberLabel = NumberLabel,         -- (id): "Target power %"
	BlizzardPoint = BlizzardPoint,     -- (region): Blizzard's own first point, before any offset of ours
	StatusPlace = StatusPlace,         -- (region, id): a live status text's Blizzard place, its XML one when secret
	-- (text, id): a status text in the chosen font, at that number's own size
	StatusFont = function(text, id) if db then StatusFont(text, id) end end,
	PortraitMode = PortraitMode, PortraitZoom = PortraitZoom, ClassIconPath = ClassIconPath, Disc = Disc,
	ModelSide = ModelSide,             -- (diameter): a 3D portrait's square, inside the ring
	Model = function(frame) return models[frame] end, -- (frame): its 3D portrait, once made (the self-test)
	BlizzardPortrait = BlizzardPortrait, -- (texture, unit): what Blizzard's own portrait shows for the unit
	PortraitOriginal = function(frame) return frame and frame.portrait and PortraitOriginal(frame, frame.portrait) end,
}

local function FontChoices()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = UNCHANGED, label = "Default" })
	return fonts
end

-- Every number's place from Blizzard's, its own X and Y (STATUS_TEXTS; the page shows one number's at a time).
local function WithStatusDefaults(defaults)
	for _, key in ipairs(C.STATUS_KEYS) do defaults[key] = 0 end
	for _, class in ipairs(C.BOX_CLASSES) do
		for part, value in pairs(C.CLASS_BOX_DEFAULTS) do defaults[ClassBoxKey(class, part)] = value end
		for part, value in pairs(C.CLASS_HEALTH_DEFAULTS) do defaults[ClassHealthKey(class, part)] = value end
	end
	for _, reaction in ipairs(C.NPC_REACTIONS) do
		for part, value in pairs(C.CLASS_BOX_DEFAULTS) do defaults[NpcBoxKey(reaction, part)] = value end
	end
	return defaults
end

-- Each class key's own form, checked on import (Profiles.lua ValidValue: the module's valid[key]); its type is
-- checked there first. These keys have no option of their own on the page, so no slider's range would check them.
local function ClassKeyChecks()
	local function Colour(value) return value == "" or FromHex(value) ~= nil end
	local function Range(min, max) return function(value) return value >= min and value <= max end end
	local valid = {}
	for _, class in ipairs(C.BOX_CLASSES) do
		valid[ClassHealthKey(class, "Color")], valid[ClassHealthKey(class, "Brightness")] = Colour, Range(-50, 50)
		valid[ClassBoxKey(class, "Color")], valid[ClassBoxKey(class, "Opacity")], valid[ClassBoxKey(class, "Saturation")] = Colour, Range(0, 100), Range(-100, 100)
	end
	for _, reaction in ipairs(C.NPC_REACTIONS) do
		valid[NpcBoxKey(reaction, "Color")], valid[NpcBoxKey(reaction, "Opacity")], valid[NpcBoxKey(reaction, "Saturation")] = Colour, Range(0, 100), Range(-100, 100)
	end
	return valid
end

ns.RegisterModule(MODULE_ID, {
	group = "Unit frames",
	title = "Frames", -- the group is "Unit frames": the page does not repeat it
	-- orbShow: the orb has its own switch since 0.88.9 (below); Off kept it away through the Unit frames' switch before.
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { portrait = "portrait", nameSize = 10, nameOutline = "default" },
	neutral = { enabled = false, orbShow = "off", manaSpark = "off" },
	defaults = {
		enabled = true,
		classHealth = true,
		-- the name boxes: players in class colour or dark, NPCs (since 0.99.3 a look of their own) in their reaction
		-- colour or dark; Dark's opacities in percent, 30 = the box as Blizzard's art draws it
		nameBoxPlayers = "class", nameBoxAlpha = 30, nameBoxAlphaTarget = 30, nameBoxAlphaFocus = 30,
		nameBoxNpcs = "reaction", nameBoxNpcAlphaTarget = 30, nameBoxNpcAlphaFocus = 30,
		healthTexture = UNCHANGED, reactionHealth = true, healthBrightness = 0, totX = 0, totY = 0,
		colorFriendly = C.DEFAULT_FRIENDLY, colorNeutral = C.DEFAULT_NEUTRAL, colorHostile = C.DEFAULT_HOSTILE,
		healthSaturation = 0,
		statusFont = UNCHANGED, statusSize = 10, statusOutline = "default", -- the % and amount texts on the bars; Blizzard's TextStatusBarText is a 10 outline font
		portrait = "icon", portraitOthers = "portrait", portraitZoom = 0, portraitZoomOthers = 0,
		nameFont = UNCHANGED, nameSize = 11, nameOutline = "none", nameSharp = false, nameOffsetX = 0, nameOffsetY = 0,
		-- the threat orb (Modules/UnitFrames/ThreatOrb.lua): where, the number, motion, Hide below, and its look
		orbShow = "target", orbNumber = "above", orbMotion = "full", orbHideBelow = 0,
		orbColour = 100, orbOpacity = 100, orbWave = 100, orbMotes = 6, orbGlow = 100,
		-- 0.99.363: the five second rule spark on your mana bar (Modules/UnitFrames/ManaSpark.lua): "off", "rule" (until
		-- 0.99.404 also "ticks", the default then: Forever's regen has no ticks - ManaSpark.lua reads it as "rule")
		manaSpark = "rule",
	},
	-- 0.99.459 (the user, 2026-12-09: new features come on): the mana spark on under Quality of life too (its own
	-- "qol" setup group entry, Data/SetupGroups.lua)
	qolDefaults = { manaSpark = "rule" },
	OnEnable = Refresh,
	Refresh = Refresh,
})
WithStatusDefaults(ns.modules[MODULE_ID].defaults)
ns.modules[MODULE_ID].valid = ClassKeyChecks()
-- 0.99.404: the mana spark's "ticks" choice is gone (Forever's regen is continuous, ManaSpark.lua) and the default went
-- from "ticks" to "rule". A saved "ticks" becomes "rule"; "off" stays. Two steps, as a split copies only into a key
-- that is not there: the value moves aside, the key resets (a difference that left it out meant "ticks": today's
-- "rule" now), then it comes back mapped.
ns.Migrations.Split({ id = "manaSparkTicksAside", ver = "0.99.404", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "manaSpark" }, to = { MODULE_ID, "manaSparkWas" } } }, reset = { "manaSpark" } })
ns.Migrations.Split({ id = "manaSparkTicksBack", ver = "0.99.404", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "manaSparkWas" }, to = { MODULE_ID, "manaSpark" },
		map = function(value) if value == "ticks" then return "rule" end return value end } }, reset = { "manaSparkWas" } })
-- 0.99.459: a saved "off" goes (it shipped off under Quality of life): the setup's default applies
ns.Migrations.NowOn("0.99.459", MODULE_ID, { manaSpark = "off" })

-- 0.88.9 (plan 2026-10-12 Task 14): the threat orb has its own switch (Show on) and no longer needs "Enhance the unit
-- frames": it draws in Blizzard's portrait ring either way. The unit frames keep their switch; with it off the orb
-- never showed, so an orb set on behind an off switch goes off, once. A difference from before that has the switch on
-- and leaves Show on out meant the old default: Target for Off (Off's default is now Off), the same for the others.
ns.Migrations.Split({ id = "orbSplit", ver = "0.88.9", module = MODULE_ID, master = "enabled", retire = false,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = { orbShow = "off" },
	oldDefaults = { spookie = { orbShow = "target" }, neutral = { orbShow = "target" }, qol = { orbShow = "off" } } })

-- 0.92.0, build 70425's layout: the name offsets were counted from the old hand-copied anchors (and their default -2
-- made up for the old tight box); they now count from Blizzard's own place, so what was saved goes and 0 is Blizzard's
-- place (the user's choice, 2026-10-16). The "..." cover painted a pixel row of the old art and is gone.
-- The Target's strip check (classStrip) goes, with the two once-only marks the old inline moves left behind.
ns.Migrations.Split({ id = "unitFrames70425", ver = "0.92.0", module = MODULE_ID,
	reset = { "nameOffsetX", "nameOffsetY", "nameEdge", "classStrip", "targetStripMoved", "shadeBaseline" } })

-- 0.87.36 made the Target's strip check (classStrip) a choice (targetStrip); a check turned off reads as Reaction. Every
-- versioned difference was written after that move and already says targetStrip where it differs from the default,
-- so this reaches only a difference without a version (read as Migrations.FIRST, 0.88.3) and the first version's
-- own: a later one may hold an old classStrip off beside a targetStrip left out because the player chose the default.
ns.Migrations.Split({ id = "unitFramesStripChoice", ver = "0.88.4", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "classStrip" }, to = { MODULE_ID, "targetStrip" },
		map = function(on) if on == false then return "blizzard" end end } } })

-- 0.92.2: the name boxes are filled by us (70425's art hides Blizzard's strip), NPCs always in their reaction colour,
-- so the Target's choice (targetStrip: Reaction, Class color, Dark) becomes the players' (nameBoxPlayers: Class color,
-- Dark). Dark stays Dark; Reaction and Class color are Class color, the default. Each bar's numbers, moved together
-- per part until now (<part>TextX / Y, 0.92.1), get their own offsets: each of a bar's three texts takes the part's.
local statusCopies, statusOld = {}, {}
for _, part in ipairs(C.STATUS_PARTS) do
	for _, axis in ipairs({ "X", "Y" }) do
		local old = part.value .. "Text" .. axis
		statusOld[#statusOld + 1] = old
		for _, text in ipairs(C.STATUS_TEXTS) do
			statusCopies[#statusCopies + 1] = { from = { MODULE_ID, old }, to = { MODULE_ID, part.value .. text.id .. axis } }
		end
	end
end
statusCopies[#statusCopies + 1] = { from = { MODULE_ID, "targetStrip" }, to = { MODULE_ID, "nameBoxPlayers" },
	map = function(strip) if strip == "dark" then return "dark" end end }
statusOld[#statusOld + 1] = "targetStrip"
ns.Migrations.Split({ id = "unitFramesBoxesNumbers", ver = "0.92.2", module = MODULE_ID, copy = statusCopies, reset = statusOld })

-- 0.99.3 (report 2026-10-21: "a separate option for NPCs and players ... all things separate for both"): the NPCs'
-- boxes get a look of their own (nameBoxNpcs) and their own Dark opacities on the target and focus. Before, the
-- players' look decided the NPCs' boxes only through Blizzard's (off: every box Blizzard's); Class color and Dark both
-- left NPCs in their reaction colour, which is nameBoxNpcs' default. So Blizzard's is copied, anything else reads as
-- the default; the opacities are copied as they are (NPCs never showed them: they wait for NPCs' Dark). The
-- reactions' own colours (nameBoxNpc<Reaction>*) are new keys whose defaults are the colours NPCs had.
ns.Migrations.Split({ id = "unitFramesNpcBoxes", ver = "0.99.3", module = MODULE_ID, copy = {
	{ from = { MODULE_ID, "nameBoxPlayers" }, to = { MODULE_ID, "nameBoxNpcs" }, map = function(look) if look == "off" then return "off" end end },
	{ from = { MODULE_ID, "nameBoxAlphaTarget" }, to = { MODULE_ID, "nameBoxNpcAlphaTarget" } },
	{ from = { MODULE_ID, "nameBoxAlphaFocus" }, to = { MODULE_ID, "nameBoxNpcAlphaFocus" } },
} })

-- The Status text section's choice of number, and what picking one does: the page's X and Y read it, and the preview
-- marks it (Modules/UnitFrames/Preview.lua Focus). From a click on the number in the preview (reveal) the page also
-- glides to the choice's row and the locator marks it, so the click lands on the sliders it is about.
local NUMBERS -- the choice's option, below

local function PickNumber(id, reveal)
	statusPart = id
	if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
	if reveal and ns.Panel and ns.Panel.Reveal then ns.Panel.Reveal(MODULE_ID, NUMBERS) end
	if ns.UnitFramePreview then ns.UnitFramePreview.Focus(id) end
end

local function SetNumber(setting, value)
	ns.SetOption(MODULE_ID, StatusPart() .. setting, value)
	if ns.UnitFramePreview then ns.UnitFramePreview.Focus(statusPart) end
end

-- 220 wide: "Target power number · changed" was cut at 190 (UI check 0.92.3)
NUMBERS = { label = "Numbers", type = "select", width = 220, choices = StatusChoices, dependsOn = "enabled",
	get = StatusPart, set = function(value) PickNumber(value) end,
	keys = C.STATUS_KEYS, defaultText = "Blizzard's place and size for every number",
	tip = "Which number X and Y move: the % or the number on the health or power bar of you, your pet, the target or the focus. Or click a number in the preview." }

-- The name boxes' looks, players' and NPCs': rows of their own (NAME_BOX, NPC_BOX) so a click on a box in the preview
-- can find its group's. Off is named Blizzard's: it leaves that group's boxes as Blizzard draws them.
C.NAME_BOX = { key = "nameBoxPlayers", label = "Look", type = "choice", dependsOn = "enabled",
	choices = { { value = "class", label = "Class color" }, { value = "dark", label = "Dark" }, { value = "off", label = "Blizzard's" } },
	tip = "The box behind a player's name on your frame, the target and the focus: dark at the top with the color rising from the bottom, as Blizzard's own glow on the target, with the health bars' brightness and saturation. Class color: each class in its own color. Dark: Blizzard's see-through black. Blizzard's: the boxes as Blizzard draws them. NPCs have their own settings beside these." }
C.NPC_BOX = { key = "nameBoxNpcs", label = "Look", type = "choice", dependsOn = "enabled",
	choices = { { value = "reaction", label = "Reaction color" }, { value = "dark", label = "Dark" }, { value = "off", label = "Blizzard's" } },
	tip = "The box behind an NPC's name on the target and the focus, your pet's too. Reaction color: green friendly, yellow neutral, red hostile, gray when someone else tagged it, the same glow as the players'. Dark: Blizzard's see-through black. Blizzard's: the boxes as Blizzard draws them. Your own frame always follows the players' settings." }

local function ReactionColorsUsed(s) return s.enabled and (s.reactionHealth or s.nameBoxNpcs == "reaction") end

-- From a click on a name box in the preview (group: "npc" for the target drawn as an NPC): the page glides to that
-- group's look and the locator marks it.
local function RevealNameBoxes(group)
	if ns.Panel and ns.Panel.Reveal then ns.Panel.Reveal(MODULE_ID, group == "npc" and C.NPC_BOX or C.NAME_BOX) end
end

-- A Dark opacity slider of a group (look: its look key), live only under that group's Dark.
local function BoxOpacity(key, look, label, tip)
	return { key = key, label = label, type = "slider", min = 30, max = 100, step = 5, unit = "%",
		enabledIf = function(s) return s.enabled and s[look] == "dark" end, tip = tip }
end

ns.modules[MODULE_ID].page = {
	-- The threat orb has its own switch (Show on) and draws with the frames' switch off (ThreatOrb.lua OrbOn).
	offDetail = "the frames are Blizzard's; the threat orb follows its own Show on",
	preview = {
		-- one still row of auras: the frames are the subject here; a click on a number picks it (PickNumber)
		-- a click on a name box glides the page to the Name boxes section (RevealNameBoxes)
		-- Test mode's focus and party stand-ins go on this strip (standIns; tests.frames below)
		Build = function(strip) ns.UnitFramePreview.Build(strip, { static = true, standIns = true, pick = function(id) PickNumber(id, true) end, pickBox = RevealNameBoxes }) end,
		height = 200,
		OnShow = function() ns.UnitFramePreview.Refresh() end,
		-- The Threat orb section's rows show the same frames with the orb at 70 % on the target, its motion running.
		scenes = {
			threatOrb = {
				Build = function(frame)
					local view = ns.UnitFramePreview.Build(frame, { static = true })
					if view and ns.ThreatOrb then ns.ThreatOrb.AttachPreview(view.target) end
				end,
				Update = function()
					ns.UnitFramePreview.Refresh()
					if ns.ThreatOrb then ns.ThreatOrb.PreviewUpdate() end
				end,
				OnShow = function() if ns.ThreatOrb then ns.ThreatOrb.PreviewStart() end end,
				OnHide = function() if ns.ThreatOrb then ns.ThreatOrb.PreviewStop() end end,
			},
		},
	},
	sections = {
		{ title = "Unit frames", options = {
			{ key = "enabled", label = "Enhance the unit frames", type = "check" },
		} },
		{ title = "Health bars", rows = {
			{ "healthTexture" },
			{ "classHealth", "reactionHealth" },
			{ "colorFriendly" },
			{ "healthBrightness", "healthSaturation" },
			{ "Class colors" },
		}, options = {
			{ key = "healthTexture", label = "Texture", type = "select", width = 170, choices = Style.GetTextures, dependsOn = "enabled", tip = "Default: Blizzard's shape, a fill that darkens toward the right end, in the colors below. The other textures are flat or shaded fills of their own." },
			{ key = "classHealth", label = "Players in class color", type = "check", dependsOn = "enabled", tip = "Your own, the target's, the focus's and their targets' health bars. Off: players' bars keep the plain green (a shaman with a blue health bar over a blue mana bar is a lot of blue)." },
			{ key = "reactionHealth", label = "NPCs by reaction", type = "check", dependsOn = "enabled", tip = "Red hostile, yellow neutral; friendly NPCs and your pet keep the plain green. Off: every NPC in the plain green." },
			-- Friendly, Neutral and Hostile as one set on one row (options v3). Neutral and Hostile color NPCs' health bars
			-- with NPCs by reaction, and NPCs' name boxes under Reaction color where a reaction has no colour of its own
			-- (NpcTune): live while either uses them.
			{ key = "colorFriendly", label = "Friendly and the plain green", type = "color", dependsOn = "enabled", tip = "Friendly NPCs, your pet, and any bar with no class or reaction color. Neutral and Hostile: NPCs on the health bars with NPCs by reaction, and in NPC name boxes that keep these colors (Reaction colors).",
				with = {
					{ key = "colorNeutral", label = "Neutral", type = "color", enabledIf = ReactionColorsUsed },
					{ key = "colorHostile", label = "Hostile", type = "color", enabledIf = ReactionColorsUsed },
				} },
			{ key = "healthBrightness", label = "Brightness", type = "slider", min = -50, max = 50, step = 5, dependsOn = "enabled", tip = "Lighter or darker health colors, the name boxes too: the colors above, and Blizzard's own bar when they are off. 0 leaves them as they are." },
			{ key = "healthSaturation", label = "Saturation", type = "slider", min = -100, max = 100, step = 5, dependsOn = "enabled", tip = "Grayer or stronger health colors, the name boxes too; -100 is gray. Blizzard's own bar (colors off) can only go grayer." },
			-- Each class's own bar (Modules/UnitFrames/ClassColors.lua), as the name boxes' Class colors below.
			{ label = "Class colors", type = "button", text = "Edit", keys = C.CLASS_HEALTH_KEYS, defaultText = "Every class in the game's color",
				rowShownIf = function(s) return s.classHealth end, dependsOn = "enabled",
				onClick = function(button) if ns.HealthClassColors then ns.HealthClassColors.Open(button) end end,
				tip = "Each class's health bar: its own color and brightness, in a window with a preview. Brightness and Saturation above still go on top. Right-click a class there for the game's color. Nothing changes until Apply." },
		} },
		-- Players and NPCs side by side, row for row (report 2026-10-21: "all things separate for both"), as Your portrait
		-- and Other players' portraits: the look, the colours window, Dark's opacities.
		{ title = "Player name boxes", rows = {
			{ "nameBoxPlayers" },
			{ "Class colors" },
			{ "nameBoxAlphaTarget" },
			{ "nameBoxAlphaFocus" },
			{ "nameBoxAlpha" },
		}, options = {
			C.NAME_BOX,
			{ label = "Class colors", type = "button", text = "Edit", keys = C.CLASS_BOX_KEYS, defaultText = "Every class in its own color",
				rowShownIf = function(s) return s.nameBoxPlayers == "class" end, dependsOn = "enabled",
				onClick = function(button) if ns.NameBoxColors then ns.NameBoxColors.Open(button) end end,
				tip = "Each class's box: its color, opacity and saturation, in a window with a preview. Nothing changes until Apply." },
			BoxOpacity("nameBoxAlphaTarget", "nameBoxPlayers", "Target's opacity", "A player's Dark box on the target. 30 % is Blizzard's art as it is; it cannot be lighter, more darkens it."),
			BoxOpacity("nameBoxAlphaFocus", "nameBoxPlayers", "Focus's opacity", "A player's Dark box on the focus. 30 % is Blizzard's art as it is."),
			BoxOpacity("nameBoxAlpha", "nameBoxPlayers", "Your opacity", "Your own Dark box. 30 % is Blizzard's art as it is; it cannot be lighter, more darkens it."),
		} },
		{ title = "NPC name boxes", side = true, rows = {
			{ "nameBoxNpcs" },
			{ "Reaction colors" },
			{ "nameBoxNpcAlphaTarget" },
			{ "nameBoxNpcAlphaFocus" },
		}, options = {
			C.NPC_BOX,
			{ label = "Reaction colors", type = "button", text = "Edit", keys = C.NPC_BOX_KEYS, defaultText = "Each reaction in the health bars' color",
				rowShownIf = function(s) return s.nameBoxNpcs == "reaction" end, dependsOn = "enabled",
				onClick = function(button) if ns.NpcNameBoxColors then ns.NpcNameBoxColors.Open(button) end end,
				tip = "Friendly (your pet too), Neutral, Hostile and Tapped boxes: each one's color, opacity and saturation, in a window with a preview. Unchanged, a reaction keeps the health bars' Friendly, Neutral or Hostile color, Tapped its gray. Nothing changes until Apply." },
			BoxOpacity("nameBoxNpcAlphaTarget", "nameBoxNpcs", "Target's opacity", "An NPC's Dark box on the target. 30 % is Blizzard's art as it is; it cannot be lighter, more darkens it."),
			BoxOpacity("nameBoxNpcAlphaFocus", "nameBoxNpcs", "Focus's opacity", "An NPC's Dark box on the focus. 30 % is Blizzard's art as it is."),
		} },
		{ title = "Target of Target", options = {
			{ key = "totX", label = "X offset", type = "slider", min = -100, max = 100, step = 1, dependsOn = "enabled", tip = "From where Blizzard hangs it off the target frame. Edit Mode cannot move it. Applied out of combat." },
			{ key = "totY", label = "Y offset", type = "slider", min = -100, max = 100, step = 1, dependsOn = "enabled" },
		} },
		{ title = "Your portrait", options = {
			-- Blizzard's (value "portrait") leaves Blizzard's own picture and its two class-portrait settings alone, the zoom too.
			{ key = "portrait", label = "Shows", type = "choice", dependsOn = "enabled", choices = {
				{ value = "portrait", label = "Blizzard's" }, { value = "face", label = "2D" }, { value = "icon", label = "Class icon" }, { value = "model", label = "3D" } },
				tip = "Blizzard's: the game's own portrait, which follows its Replace My Frame Portrait setting. 2D: your character's flat face, whatever that setting says. Class icon: your class's emblem. 3D: your character live in the ring, with the zoom as the camera." },
			{ key = "portraitZoom", label = "Zoom", type = "slider", min = -40, max = 40, step = 1, dependsOn = "enabled",
				enabledIf = function(s) return PortraitMode(s.portrait) ~= "portrait" end, hint = "Blizzard's portrait",
				tip = "3D: the camera, 0 head and shoulders, -40 the whole body, +20 the face. 2D and Class icon: positive cuts that percent from every edge, negative shows it smaller inside the ring on a dark disc. 0 is Blizzard's fit." },
		} },
		{ title = "Other players' portraits", side = true, options = {
			{ key = "portraitOthers", label = "Shows", type = "choice", dependsOn = "enabled", choices = {
				{ value = "portrait", label = "Blizzard's" }, { value = "face", label = "2D" }, { value = "icon", label = "Class icon" }, { value = "model", label = "3D" } },
				tip = "The target and focus. Blizzard's: the game's own portraits, which follow its Replace Player Frame Portraits setting. 2D: the flat face, whatever that setting says. 2D and 3D show NPCs too; the class icon applies to players, NPCs keep Blizzard's portrait." },
			{ key = "portraitZoomOthers", label = "Zoom", type = "slider", min = -40, max = 40, step = 1, dependsOn = "enabled",
				enabledIf = function(s) return PortraitMode(s.portraitOthers) ~= "portrait" end, hint = "Blizzard's portrait",
				tip = "3D: the camera. 2D and Class icon: positive crops, negative shrinks inside the ring." },
		} },
		-- Modules/UnitFrames/ThreatOrb.lua (docs/mockups/threat-orb.html, variant A): one choice per row, the look as sliders.
		{ title = "Threat orb", preview = "threatOrb", search = "threat aggro pull orb portrait tank pet percent liquid",
			rows = {
				{ "orbShow" },
				{ "orbNumber" },
				{ "orbMotion" },
				{ "orbHideBelow", "orbOpacity" },
				{ "orbColour", "orbGlow" },
				{ "orbWave", "orbMotes" },
			}, options = {
			{ key = "orbShow", label = "Show on", type = "choice", choices = {
				{ value = "off", label = "Off" }, { value = "target", label = "Target" }, { value = "focus", label = "Focus" }, { value = "both", label = "Both" } },
				tip = "The orb sits in the portrait while someone else has the mob's attention. 100 % is where you take it. The game gives threat only in a group: solo the orb stays away." },
			{ key = "orbNumber", label = "Number", type = "choice", enabledIf = function(s) return s.orbShow ~= "off" end, choices = {
				{ value = "above", label = "Above 50 %" }, { value = "always", label = "Always" }, { value = "never", label = "Never" } },
				tip = "Your threat in % of the point where you pull aggro." },
			{ key = "orbMotion", label = "Motion", type = "choice", hint = "Reduce motion is on",
				enabledIf = function(s) return s.orbShow ~= "off" and not ns.Motion.reduced end, choices = {
				{ value = "full", label = "Full" }, { value = "calm", label = "Calm" }, { value = "still", label = "Still" } },
				tip = "Full: the waves and the rising motes. Calm: the waves only. Still: no motion, and no ring when you take aggro. Reduce motion (General) makes it still." },
			{ key = "orbHideBelow", label = "Hide below", type = "slider", min = 0, max = 90, step = 5, unit = "%",
				enabledIf = function(s) return s.orbShow ~= "off" end,
				tip = "The orb fades in when your threat reaches this and fades out when it drops under it. 0 shows it from the start." },
			{ key = "orbOpacity", label = "Opacity", type = "slider", min = 20, max = 100, step = 5, unit = "%",
				enabledIf = function(s) return s.orbShow ~= "off" end },
			{ key = "orbColour", label = "Color strength", type = "slider", min = 0, max = 150, step = 10, unit = "%",
				enabledIf = function(s) return s.orbShow ~= "off" end,
				tip = "100 % is Blizzard's threat colors (gray, yellow, orange, red); 0 is white light." },
			{ key = "orbGlow", label = "Glow", type = "slider", min = 50, max = 150, step = 5, unit = "%",
				enabledIf = function(s) return s.orbShow ~= "off" end,
				tip = "How bright every light of the orb is." },
			{ key = "orbWave", label = "Waves", type = "slider", min = 0, max = 200, step = 10, unit = "%",
				enabledIf = function(s) return s.orbShow ~= "off" end,
				tip = "The two waves on the surface: higher is taller and brighter. 0 is one still line." },
			{ key = "orbMotes", label = "Motes", type = "slider", min = 0, max = 6, step = 1,
				enabledIf = function(s) return s.orbShow ~= "off" end,
				tip = "How many specks rise through the light (Motion Full). 0 is none." },
		} },
		-- Modules/UnitFrames/ManaSpark.lua: one choice, its own switch (draws with the frames' switch off).
		{ title = "Mana spark", search = "mana five second rule 5sr regen tick spirit spark power bar casters", options = {
			{ key = "manaSpark", label = "On your mana bar", type = "choice", choices = {
				{ value = "off", label = "Off" }, { value = "rule", label = "5 second rule" } },
				tip = "After a spell that costs mana, a spark runs along your mana bar. Your mana comes back slowly until it reaches the end." },
		} },
		{ title = "Status text (health and power numbers)", rows = {
			{ "statusFont" },
			{ "Numbers", "Its size" },
			{ "X offset", "Y offset" },
		}, options = {
			{ key = "statusFont", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled", tip = "The percentage and value on the health and power bars of you, your pet, the target, the focus and their targets. Default is Blizzard's font, size 10.",
				with = {
					{ key = "statusSize", label = "Size", type = "slider", min = 6, max = 16, step = 0.5, dependsOn = "enabled" },
					{ key = "statusOutline", label = "Outline", type = "choice", dependsOn = "enabled", choices = {
						{ value = "default", label = "Default" }, { value = "none", label = "None" }, { value = "thin", label = "Thin" }, { value = "thick", label = "Thick" } } },
				} },
			-- one number at a time: the choice (NUMBERS) picks it, X, Y and its size read and write its three settings
			NUMBERS,
			{ label = "Its size", type = "slider", min = -4, max = 6, step = 0.5, dependsOn = "enabled",
				get = function() return db[StatusPart() .. "Size"] end, set = function(value) SetNumber("Size", value) end,
				reset = function() SetNumber("Size", 0) end,
				tip = "Added to the Size above for the chosen number only: 0 is the same size as the others." },
			{ label = "X offset", type = "slider", min = -20, max = 20, step = 1, dependsOn = "enabled",
				get = function() return db[StatusPart() .. "X"] end, set = function(value) SetNumber("X", value) end,
				reset = function() SetNumber("X", 0) end,
				tip = "From where Blizzard puts the chosen number; 0 is Blizzard's place." },
			{ label = "Y offset", type = "slider", min = -6, max = 6, step = 1, dependsOn = "enabled",
				get = function() return db[StatusPart() .. "Y"] end, set = function(value) SetNumber("Y", value) end,
				reset = function() SetNumber("Y", 0) end,
				tip = "From where Blizzard puts the chosen number; 0 is Blizzard's place, negative moves it down." },
		} },
		{ title = "Names", rows = {
			{ "nameFont" },
			{ "nameOffsetX", "nameOffsetY" },
		}, options = {
			{ key = "nameFont", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled", tip = "The names of you, your pet, the target, the focus and their targets. The engine draws two outline widths and nothing in between. Sharp, with an outline other than Default: no smoothing on the letters, every edge lands on whole pixels. Crisp at small sizes, rough on large text.",
				with = {
					{ key = "nameSize", label = "Size", type = "slider", min = 8, max = 16, step = 0.5, dependsOn = "enabled" },
					{ key = "nameOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled" },
					-- Outline Default keeps Blizzard's flags whole (Style.Flags gives nil): Sharp does nothing there.
					{ key = "nameSharp", label = "Sharp", type = "check", dependsOn = "enabled", enabledIf = function(s) return s.nameOutline ~= "default" end },
				} },
			{ key = "nameOffsetX", label = "X offset", type = "slider", min = -20, max = 20, step = 1, dependsOn = "enabled", tip = "Your name and the target's and focus's, from where Blizzard puts them; 0 is Blizzard's place. Your pet's and the targets of target keep Blizzard's." },
			{ key = "nameOffsetY", label = "Y offset", type = "slider", min = -6, max = 6, step = 1, dependsOn = "enabled", tip = "From where Blizzard puts the names; 0 is Blizzard's place, negative moves them down." },
		} },
	},
}

-- Test mode on the Frames page (menu v3, plan 2026-10-19 Task 9): a stand-in focus and two party frames in the
-- preview, their health and power (and the target's) moving every 1.5 s, the numbers per Status text. The preview
-- only: Blizzard's focus and party frames show real units.
ns.modules[MODULE_ID].tests = {
	frames = {
		Start = function() ns.UnitFramePreview.SetStandIns(true) end,
		Stop = function() ns.UnitFramePreview.SetStandIns(false) end,
		Shown = function() return ns.UnitFramePreview.StandInsShown() end,
	},
	-- Threat > Orb (Task 11): the orb on the threatOrb scene's target fills and empties, the crest at 100
	-- (ThreatOrb.SampleCycle); Stop puts the scene's resting level back.
	orb = {
		Start = function() if ns.ThreatOrb then ns.ThreatOrb.SampleCycle(true) end end,
		Stop = function() if ns.ThreatOrb then ns.ThreatOrb.SampleCycle(false) end end,
		Shown = function() return ns.ThreatOrb ~= nil and ns.ThreatOrb.SampleCycleShown() end,
	},
}
