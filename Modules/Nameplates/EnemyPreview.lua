-- Enemy plates' one preview (menu v3: docs/specs/2026-10-18-menu-v3-design.md 4e; plan 2026-10-19 Task 8; the model's
-- PREVIEWS.enemyPlate and model-enemyplates*.png). One strip, 150 high, above the Enemy plates page's tab row and the
-- same on every tab (Data/Menu.lua: the page's preview = "enemyPlate"; UI/Panel.lua draws it once and keeps it as
-- page.pagePreview). The tabs' own module strips are not drawn on that page.
--
-- What it shows, every part from the current settings and redrawn in place when a value changes (Update; nothing runs
-- or loops in it - Test mode's scenes, at the end of this file, do):
--   * the main plate: "Defias Evoker", level 18, 70 % health, your target, at the target scale, its health bar's centre
--     at x 400, y 74 of the strip. Blizzard's own template (CastTimerStyles.NewScenePlate: the plate the previews use,
--     with no unit), so the Health bar and Name and level pages restyle it as they restyle the plates in the world
--     (A.LayoutPreview after each layout): health text, level, name font. Our target glow and arrows (A.ArrowsPreview),
--     the elite mark (A.DecoratePreview), and a still cast of Shadow Bolt at 55 % on the template's own cast bar with
--     the cast timer's number and box as the Cast bar page sets them;
--   * a second plate at x 120, y 82: Kalira, a level 30 mage (class-coloured name), 45 % health;
--   * auras (PlateAuras' preview icons), each while its row is on: the big buff Ice Block (7) beside Kalira, your
--     debuffs Hunter's Mark 41, Serpent Sting 12 and Wing Clip 6 above the main plate's name, the crowd control icon
--     Freezing Trap (4) beside it - placed as the plates place them (P.PlaceSide), their sweeps paused.
-- Every part is a mouse region of ours: under the pointer a 1-unit white outline at 0.35 fades in (120 ms) with the
-- tooltip "<part> · click to find its setting"; a left click finds its row (Panel.RevealIn: its tab, a glide, the mark).
-- Scenes (UI/Panel.lua, "Preview scenes"): this picture is "plates", the default; a row whose schema names "target"
-- shows the Health bar page's scene of that name (Appearance.lua SCENES), one that names "elite" this file's normal,
-- elite, rare and rare elite plates. Test mode holds one scene per tab while its stand-ins run: health, elite, cast, auras (Task
-- 10, below). Everything is our own frames on Blizzard's art; no Blizzard window is opened.

local _, ns = ...

local PAGE = "enemyPlates"
local E = { height = 150 }
ns.EnemyPlatePreview = E

-- The model's places (strip units from its top left) and the still cast.
local MAIN_X, MAIN_Y, OTHER_X, OTHER_Y = 400, 74, 120, 82
local CAST_AT, REMAINING = 0.55, 1.42 -- Shadow Bolt's fill, and the time its timer shows (decimals: "1", "1.4", "1.42")
local LINE_GAP = 4 -- the still cast's own line ends this far before the number inside the bar (or its box)
local SHADOW_BOLT = "Interface\\Icons\\Spell_Shadow_ShadowBolt"
local DEBUFFS = { -- yours above the bar: icon, time left, its whole duration (the paused sweep)
	{ "Interface\\Icons\\Ability_Hunter_SniperShot", 41, 120 },
	{ "Interface\\Icons\\Ability_Hunter_Quickshot", 12, 15 },
	{ "Interface\\Icons\\Ability_Rogue_Trip", 6, 10 },
}

-- The model's hot list, verbatim: the part, and the tab, section and row its click finds. level: drawn over the parts
-- of a lower level where they overlap (the number over its box, an icon over the bar).
local PARTS = {
	{ name = "Big buff", tab = "Auras", section = "Big buffs", label = "Big icon for defensives", level = 3 },
	{ name = "Other plate", tab = "Health bar", section = "Bar", label = "Color", level = 1 },
	{ name = "Debuffs above the bar", tab = "Auras", section = "Debuffs above the bar", label = "Row of debuffs", level = 3 },
	{ name = "Crowd control icon", tab = "Auras", section = "Crowd control", label = "Big icon beside the plate", level = 3 },
	{ name = "Health bar", tab = "Health bar", section = "Bar", label = "Texture", level = 1 },
	{ name = "Health text", tab = "Health bar", section = "Health text on the bar", label = "Show", level = 1 },
	{ name = "Border", tab = "Health bar", section = "Border", label = "Style", level = 2 },
	{ name = "Target glow", tab = "Health bar", section = "Target glow", label = "Style", level = 2 },
	{ name = "Name", tab = "Name and level", section = "Name", label = "Font", level = 2 },
	{ name = "Level", tab = "Name and level", section = "Level", label = "Show the level as", level = 2 },
	{ name = "Elite and rare", tab = "Name and level", section = "Elite and rare", label = "Classification", level = 2 },
	{ name = "Cast bar fill", tab = "Cast bar", section = "Fill", label = "Texture", level = 1 },
	{ name = "Cast bar background", tab = "Cast bar", section = "Background", label = "Texture", level = 1 },
	{ name = "Spell icon", tab = "Cast bar", section = "Spell icon", label = "Position", level = 2 },
	{ name = "Spell name", tab = "Cast bar", section = "Text", label = "Font", level = 2 },
	{ name = "Cast timer number", tab = "Cast bar", section = "Format", label = "Decimals", level = 3 },
	{ name = "Box behind the number", tab = "Cast bar", section = "Box behind the number", label = "Show box", level = 2 },
}
local partByName = {}
for _, part in ipairs(PARTS) do partByName[part.name] = part end

-- A module's settings, or its defaults while it has none (never nil: the preview draws either way).
local function DB(id)
	local def = ns.modules[id]
	return ns.GetDB(id) or (def and def.defaults) or {}
end

--------------------------------------------------------------------------------
-- The parts' mouse regions
--------------------------------------------------------------------------------

local function Outline(region)
	local outline = CreateFrame("Frame", nil, region)
	outline:SetPoint("TOPLEFT", region, "TOPLEFT", -2, 2)
	outline:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 2, -2)
	local function Edge(a, b, width, height)
		local line = outline:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(1, 1, 1, 0.35)
		line:SetPoint(a)
		line:SetPoint(b)
		if width then line:SetWidth(width) else line:SetHeight(height) end
	end
	Edge("TOPLEFT", "TOPRIGHT", nil, 1)
	Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1)
	Edge("TOPLEFT", "BOTTOMLEFT", 1)
	Edge("TOPRIGHT", "BOTTOMRIGHT", 1)
	outline:SetAlpha(0)
	return outline
end

local function FadeOutline(outline, to)
	local from = outline:GetAlpha()
	ns.Motion.Run(outline, "hot", 0.12, 0, function(p) outline:SetAlpha(from + (to - from) * p) end)
end

local function HotRegion(layer, part)
	local region = CreateFrame("Frame", nil, layer)
	region:SetFrameLevel(layer:GetFrameLevel() + part.level)
	region:EnableMouse(true)
	region.outline = Outline(region)
	region:SetScript("OnEnter", function(self)
		FadeOutline(self.outline, 1)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(part.name .. " · click to find its setting", 0.86, 0.87, 0.88, true)
		GameTooltip:Show()
	end)
	region:SetScript("OnLeave", function(self)
		FadeOutline(self.outline, 0)
		if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
	end)
	region:SetScript("OnMouseUp", function(self, button)
		if button ~= "LeftButton" then return end
		if part.reveal then part.reveal() else ns.Panel.RevealIn(PAGE, part.tab, part.section, part.label) end
	end)
	return region
end
-- Friendly plates' preview parts (Friendly.lua): the same region, its click the part's own reveal().
E.HotRegion = HotRegion

-- Anchors a part between two points of other regions (each { point, relativeTo, relativePoint, x, y }).
local function Span(region, a, b)
	region:ClearAllPoints()
	region:SetPoint(a[1], a[2], a[3], a[4] or 0, a[5] or 0)
	if b then region:SetPoint(b[1], b[2], b[3], b[4] or 0, b[5] or 0) end
end

--------------------------------------------------------------------------------
-- The still cast: the template's own cast bar in the state a cast at 55 % leaves it, and the timer's number and box
--------------------------------------------------------------------------------

local EDGES = { outline = { "OUTLINE", false }, shadow = { "", true }, none = { "", false } } -- as CastTimer.lua's Edge

local function CastFont(cast)
	local font = cast.textFont
	if type(font) ~= "string" or font == "" or font == ns.Style.BLIZZARD_TEXTURE then font = ns.Style.GAME_FONT end
	return font, tonumber(cast.textSize) or 10, EDGES[cast.textEdge] or EDGES.outline
end

local function Dress(text, cast)
	local font, size, edge = CastFont(cast)
	ns.Style.SetFont(text, font, size, edge[1])
	pcall(text.SetShadowColor, text, 0, 0, 0, edge[2] and 1 or 0)
	pcall(text.SetShadowOffset, text, 1, -1)
end

-- The number as the Format section writes it for REMAINING: its decimals and "s". (The whole-seconds threshold, the
-- low-time colour and the total are moments of a running cast: Test mode's sample shows those.)
local function NumberText(cast)
	local decimals = math.max(0, math.min(2, tonumber(cast.decimals) or 1))
	return ("%." .. decimals .. "f"):format(REMAINING) .. (cast.suffix and "s" or "")
end

-- The box's place on the bar (Height and position: "outside_right", "inside_left", "above_center", ...).
local function PlaceBox(box, bar, cast, L)
	local where, side = tostring(cast.position or "outside_right"):match("^(%a+)_(%a+)$")
	side = (side or "right"):upper()
	local x, y = tonumber(cast.offsetX) or 0, tonumber(cast.offsetY) or 0
	box:ClearAllPoints()
	if where == "above" or where == "below" then
		local horizontal = side == "CENTER" and "" or side
		local up = where == "above"
		box:SetPoint((up and "BOTTOM" or "TOP") .. horizontal, bar, (up and "TOP" or "BOTTOM") .. horizontal, x, y)
	elseif where == "inside" then
		box:SetPoint(side, bar, side, x, y)
	elseif side == "LEFT" then
		box:SetPoint("RIGHT", bar, "LEFT", -x, y)
	else
		box:SetPoint("LEFT", bar, "RIGHT", x, y)
	end
	local beside = where == "inside" or where == "outside"
	box:SetSize(cast.boxEnabled and (tonumber(cast.boxWidth) or 26) or 20,
		(beside and cast.boxMatchHeight ~= false) and L.cast or (tonumber(cast.boxHeight) or 14))
end

-- The line the cast timer writes in the bar while it runs (CastTimer.lua's dress, castbar v3): Blizzard's spell and
-- target names made invisible and ours in their place - "Shadow Bolt » YOU" (the target part while Blizzard's Target
-- name setting is on; the sample is aimed at you) from after the spell icon in the bar (or the bar's left end) up to
-- the number inside the bar's end, or the bar's end. Before 0.97.9 the still kept Blizzard's target name, which sat
-- under the number (the user's screenshot 2026-10-21). iconInBar: nil before the number is placed (the line hidden).
local function StillLine(frame, bar, cast, L, iconInBar)
	local blizzard = ns.BlizzardCastBar
	local own = iconInBar ~= nil and cast.enabled and (not blizzard or blizzard.Get("SpellName")) and true or false
	pcall(function()
		bar.Text:SetAlpha(own and 0 or 1)
		if bar.CastTargetNameText then bar.CastTargetNameText:SetAlpha(own and 0 or 1) end
	end)
	local line = frame.stillLine
	if not line then
		if not own then return end
		line = bar:CreateFontString(nil, "OVERLAY")
		line:SetWordWrap(false)
		line:SetJustifyH("LEFT")
		frame.stillLine = line
	end
	line:SetShown(own)
	if not own then return end
	Dress(line, cast)
	line:SetTextColor(1, 1, 1)
	local target = not blizzard or blizzard.Get("SpellTarget")
	line:SetText(target and "Shadow Bolt |cffb5b8bf\194\187|r |cffff2121YOU|r" or "Shadow Bolt")
	local where, side = tostring(cast.position or "outside_right"):match("^(%a+)_(%a+)$")
	local inside = where == "inside"
	local start = (iconInBar and L.cast or 0) + 4
	-- The number inside the bar's end: the line ends LINE_GAP before it - before its box when the box is drawn (the
	-- box's fill lies over the bar's texts), else before the number as drawn - and is right-aligned there, so its last
	-- word sits next to the time (0.98.1, the self-test's screenshot: left-aligned, "YOU" ended on the fill's edge under
	-- the spark, read "OU", with a wide gap before "1.4").
	local beforeNumber = inside and side ~= "left"
	line:ClearAllPoints()
	if inside and side == "left" then
		line:SetPoint("LEFT", frame.timer, "RIGHT", LINE_GAP, 0)
	else
		line:SetPoint("LEFT", bar, "LEFT", start, 0)
	end
	if beforeNumber then
		line:SetPoint("RIGHT", cast.boxEnabled and frame.timer or frame.timer.text, "LEFT", -LINE_GAP, 0)
	else
		line:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
	end
	line:SetJustifyH(beforeNumber and "RIGHT" or "LEFT")
end

local function Still(frame)
	local bar = frame.castBar
	if not bar then return end
	local cast = DB("castTimer")
	local L = ns.PlateMetrics.Get()
	local unit = frame.main.frame
	pcall(function()
		unit.CastBarsContainer:Show()
		if CastingBarType then bar.barType = CastingBarType.Standard end
		bar:UpdateBarFillTexture(false)
		bar:StopAnims()
		bar:ApplyAlpha(1)
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(CAST_AT)
		bar.Spark:ClearAllPoints()
		bar.Spark:SetPoint("CENTER", bar:GetStatusBarTexture(), "RIGHT", 0, 0)
		bar.Spark:Show()
		bar:Show()
	end)
	local appearance = ns.NameplateAppearance
	if appearance and appearance.CastFillPreview then appearance.CastFillPreview(bar) end
	-- the spell icon: in the bar (Blizzard's place, while Blizzard's own "Spell icon" setting shows it), left of the
	-- plate as tall as both bars, or none
	local placement = cast.iconPlacement or "bar"
	local blizzard = ns.BlizzardCastBar
	pcall(function()
		bar.Icon:SetTexture(SHADOW_BOLT)
		bar.Icon:SetShown(placement == "bar" and (not blizzard or blizzard.Get("SpellIcon") and true or false))
	end)
	local left = frame.leftIcon
	left:SetShown(placement == "left")
	left:ClearAllPoints()
	left:SetPoint("TOPRIGHT", unit.HealthBarsContainer, "TOPLEFT", -4, 0)
	left:SetSize(L.health + L.gap + L.cast, L.health + L.gap + L.cast)
	-- the spell name: the timer's own font while the timer runs, else Blizzard's
	pcall(bar.Text.SetText, bar.Text, "Shadow Bolt")
	if cast.enabled then
		Dress(bar.Text, cast)
	elseif SystemFont_NamePlateCastBar then
		pcall(bar.Text.SetFontObject, bar.Text, SystemFont_NamePlateCastBar)
	end
	-- the number and its box (the box's fill and edge as Box behind the number sets them)
	local timer = frame.timer
	timer:SetShown(cast.enabled and true or false)
	StillLine(frame, bar, cast, L, false)
	if not cast.enabled then return end
	PlaceBox(timer, bar, cast, L)
	StillLine(frame, bar, cast, L, placement == "bar" and (not blizzard or blizzard.Get("SpellIcon")) and true or false)
	local fill, edge = cast.boxColor or { 0, 0, 0 }, cast.boxBorderColor or { 0, 0, 0 }
	timer.fill:SetColorTexture(fill[1], fill[2], fill[3], (tonumber(cast.boxOpacity) or 60) / 100)
	timer.edge:SetColorTexture(edge[1], edge[2], edge[3], 1)
	timer.fill:SetShown(cast.boxEnabled and true or false)
	timer.edge:SetShown((cast.boxEnabled and cast.boxBorder) and true or false)
	local text = timer.text
	Dress(text, cast)
	local color = cast.textColor or { 1, 1, 1 }
	text:SetTextColor(color[1], color[2], color[3], 1)
	text:SetText(NumberText(cast))
	local align = cast.align == "LEFT" and "LEFT" or cast.align == "RIGHT" and "RIGHT" or "CENTER"
	local inset = tonumber(cast.textInset) or 4
	text:ClearAllPoints()
	text:SetPoint(align, timer, align, align == "LEFT" and inset or align == "RIGHT" and -inset or 0, 0)
	text:SetJustifyH(align)
end

--------------------------------------------------------------------------------
-- Auras
--------------------------------------------------------------------------------

local function Icon(icon, look, sweep)
	icon:Set(look)
	-- a still picture: the sweep stays where it was put (a sweep left running would empty itself)
	if sweep and icon.r and icon.r.swipe then pcall(icon.r.swipe.Pause, icon.r.swipe) end
end

-- An aura's time: still, the left and elapsed it is drawn with; running (Test mode's auras scene: since = when its
-- clock started), counting down from there and starting again at its whole duration when it reaches 0. Returns the
-- label and the elapsed time. The label's ceil is taken a hair (1e-6 s) low: a whole second the float clock reads as
-- 6.9999999 must not show the second before (final review 2026-10-19: "10" for 9 in the harness's full run).
local function AuraTime(left, duration, since)
	if not since then return tostring(left), duration - left end
	local elapsed = (duration - left + (GetTime() - since)) % duration
	return tostring(math.max(1, math.ceil(duration - elapsed - 1e-6))), elapsed
end

-- since: nil for the still picture (sweeps paused), else the running clock's start (sweeps run).
local function Auras(frame, since)
	local P = ns.PlateAuras
	local s = DB("plateAuras")
	local still = since == nil
	local main, other = frame.main.frame, frame.other.frame
	local name = P.NameRoom()
	local debuffSize, debuffY = tonumber(s.debuffSize) or 22, tonumber(s.debuffY) or 0
	-- the big buff beside Kalira, on the side Big buffs gives
	local buff = frame.buff
	local label, elapsed = AuraTime(7, 10, since)
	Icon(buff, P.GlowLook(s, "buff", P.AUTO_COLORS.bigDef, P.TimeLook(s, "buff", { size = tonumber(s.buffSize) or 30,
		icon = P.IconOf(P.DATA.buffs, "iceBlock"), label = label, elapsed = elapsed, duration = 10, shown = s.buffs and true or false })), still)
	P.PlaceSide(buff.frame, other, s.buffSide, tonumber(s.buffX) or 0, tonumber(s.buffY) or 0, nil, name, s.buffSpacing)
	buff.frame:SetFrameLevel(P.LevelAbove(other, 5))
	-- yours above the main plate's name, standing on one bottom edge
	local center = s.debuffAlign == "center"
	local x = center and -(#DEBUFFS * debuffSize + (#DEBUFFS - 1) * 2) / 2 or 0
	for index, spec in ipairs(DEBUFFS) do
		local icon = frame.debuffs[index]
		label, elapsed = AuraTime(spec[2], spec[3], since)
		Icon(icon, P.TimeLook(s, "debuff", { size = debuffSize, icon = spec[1], glow = false, label = label,
			elapsed = elapsed, duration = spec[3], shown = s.debuffs and true or false }), still)
		icon.frame:SetFrameLevel(P.LevelAbove(main, 5))
		icon.frame:ClearAllPoints()
		icon.frame:SetPoint("BOTTOMLEFT", main.HealthBarsContainer, center and "TOP" or "TOPLEFT", x, name + debuffY)
		x = x + debuffSize + 2
	end
	-- crowd control beside the main plate, above the debuff row when "above"
	local cc = frame.cc
	local lift = name + (s.debuffs and (debuffSize + 2 + debuffY) or 0)
	label, elapsed = AuraTime(4, 10, since)
	Icon(cc, P.GlowLook(s, "cc", P.AUTO_COLORS.cc, P.TimeLook(s, "cc", { size = tonumber(s.ccSize) or 32,
		icon = P.IconOf(P.DATA.cc, "freezingTrap"), label = label, elapsed = elapsed, duration = 10, shown = s.cc and true or false })), still)
	P.PlaceSide(cc.frame, main, s.ccSide, tonumber(s.ccX) or 0, tonumber(s.ccY) or 0, nil, lift, s.ccSpacing)
	cc.frame:SetFrameLevel(P.LevelAbove(main, 5))
end

--------------------------------------------------------------------------------
-- The parts' places (strip units: the cast bar's pieces by its width at the target scale) and which show
--------------------------------------------------------------------------------

local function PlaceParts(frame)
	local L = ns.PlateMetrics.Get()
	local scale = ns.PlateMetrics.ToPreview(frame, L) * L.scales.target
	local width, castHeight = L.content * scale, L.cast * scale
	local main, other = frame.main.frame, frame.other.frame
	local health, bar = main.HealthBarsContainer, frame.castBar or main.CastBarsContainer
	local cast, auras = DB("castTimer"), DB("plateAuras")
	local function R(name) return partByName[name].region end
	Span(R("Big buff"), { "TOPLEFT", frame.buff.frame, "TOPLEFT" }, { "BOTTOMRIGHT", frame.buff.frame, "BOTTOMRIGHT" })
	Span(R("Other plate"), { "TOPLEFT", other.HealthBarsContainer, "TOPLEFT" }, { "BOTTOMRIGHT", other.HealthBarsContainer, "BOTTOMRIGHT" })
	Span(R("Debuffs above the bar"), { "TOPLEFT", frame.debuffs[1].frame, "TOPLEFT" }, { "BOTTOMRIGHT", frame.debuffs[#DEBUFFS].frame, "BOTTOMRIGHT" })
	Span(R("Crowd control icon"), { "TOPLEFT", frame.cc.frame, "TOPLEFT" }, { "BOTTOMRIGHT", frame.cc.frame, "BOTTOMRIGHT" })
	Span(R("Health bar"), { "TOPLEFT", health, "TOPLEFT" }, { "BOTTOMRIGHT", health, "BOTTOM" })
	Span(R("Health text"), { "TOPLEFT", health, "TOP" }, { "BOTTOMRIGHT", health, "BOTTOMRIGHT" })
	Span(R("Border"), { "BOTTOMLEFT", health, "TOPLEFT", -4, 0 }, { "BOTTOMRIGHT", health, "TOPRIGHT", 4, 0 })
	R("Border"):SetHeight(4)
	Span(R("Target glow"), { "TOPLEFT", health, "BOTTOMLEFT", -4, 0 }, { "TOPRIGHT", health, "BOTTOMRIGHT", 4, 0 })
	R("Target glow"):SetHeight(3)
	Span(R("Name"), { "TOPLEFT", main.name, "TOPLEFT", 0, 2 }, { "BOTTOMRIGHT", main.name, "BOTTOMRIGHT", 0, -2 })
	Span(R("Level"), { "TOPLEFT", main.PlayerLevelDiffFrame, "TOPLEFT" }, { "BOTTOMRIGHT", main.PlayerLevelDiffFrame, "BOTTOMRIGHT" })
	Span(R("Elite and rare"), { "RIGHT", main.PlayerLevelDiffFrame, "LEFT", -2, 0 })
	R("Elite and rare"):SetSize(14, 14)
	-- the cast bar from its left end: spell icon | spell name | fill | background (the model's thirds)
	local function Piece(name, from, to)
		local region = R(name)
		Span(region, { "TOPLEFT", bar, "TOPLEFT", from, 0 }, { "BOTTOMLEFT", bar, "BOTTOMLEFT", from, 0 })
		region:SetWidth(math.max(4, to - from))
	end
	local placement = cast.iconPlacement or "bar"
	if placement == "left" then
		Span(R("Spell icon"), { "TOPLEFT", frame.leftIcon, "TOPLEFT" }, { "BOTTOMRIGHT", frame.leftIcon, "BOTTOMRIGHT" })
	else
		Piece("Spell icon", 0, castHeight)
	end
	-- The name starts after the icon in the bar, else at the bar's left end; it keeps 20 units at least (a narrow plate
	-- whose 35 % is less than the icon), and the fill's part starts where the name's ends (Piece keeps it 4 wide at least
	-- should that pass 55 %).
	local nameFrom = placement == "bar" and castHeight + 2 or 2
	local nameTo = math.max(nameFrom + 20, width * 0.35)
	Piece("Spell name", nameFrom, nameTo)
	Piece("Cast bar fill", nameTo, width * CAST_AT)
	Piece("Cast bar background", width * CAST_AT, width)
	Span(R("Box behind the number"), { "TOPLEFT", frame.timer, "TOPLEFT" }, { "BOTTOMRIGHT", frame.timer, "BOTTOMRIGHT" })
	Span(R("Cast timer number"), { "TOPLEFT", frame.timer.text, "TOPLEFT", -2, 2 }, { "BOTTOMRIGHT", frame.timer.text, "BOTTOMRIGHT", 2, -2 })
	-- A part shows while what it stands for is drawn: the auras by their rows, the number with the timer and its box with
	-- Show box too, the spell icon unless hidden, the level unless hidden, the health text unless Show is None.
	local A = ns.NameplateAppearance
	R("Big buff"):SetShown(auras.buffs and true or false)
	R("Debuffs above the bar"):SetShown(auras.debuffs and true or false)
	R("Crowd control icon"):SetShown(auras.cc and true or false)
	R("Cast timer number"):SetShown(cast.enabled and true or false)
	R("Box behind the number"):SetShown((cast.enabled and cast.boxEnabled) and true or false)
	R("Spell icon"):SetShown(placement ~= "hidden")
	R("Level"):SetShown(not (A.LevelMode and A.LevelMode() == "hidden"))
	R("Health text"):SetShown(not A.HealthTextShown or A.HealthTextShown() and true or false)
end

--------------------------------------------------------------------------------
-- The two plates and their aura icons ("plates", and Test mode's "auras")
--------------------------------------------------------------------------------

local RED = { 0.8, 0.05, 0.05 }

local function BuildPlates(frame)
	local S, P = ns.CastTimerStyles, ns.PlateAuras
	frame.other = S.NewScenePlate(frame)
	frame.main = S.NewScenePlate(frame)
	local unit = frame.main.frame
	frame.buff = P.PreviewIcon(frame.other.frame)
	frame.debuffs = {}
	for index = 1, #DEBUFFS do frame.debuffs[index] = P.PreviewIcon(unit) end
	frame.cc = P.PreviewIcon(unit)
end

-- The main plate (Defias Evoker, level 18, your target, at the target scale, its health bar's centre at x 400, y 74)
-- at `health`, with `classification`'s mark (nil: none); Kalira beside it when the scene has her.
local function DrawPlates(frame, health, classification)
	local S, A = ns.CastTimerStyles, ns.NameplateAppearance
	local L = ns.PlateMetrics.Get()
	local look = DB("nameplateAppearance")
	local mage = S.ClassColorTable("MAGE")
	local width, height = ns.Panel.CONTENT, E.height
	if frame.other then
		frame.other:Set({ name = "Kalira", nameColor = mage, level = 30, health = 0.45, target = false, scale = L.scales.near,
			healthColor = (look.enabled and look.barColor == "class") and mage or RED })
		frame.other:Place(OTHER_X - width / 2, height / 2 - OTHER_Y)
		A.ArrowsPreview(frame.other.frame, false)
	end
	frame.main:Set({ name = "Defias Evoker", nameColor = { 1, 1, 1 }, level = 18, health = health, healthColor = RED, target = true,
		scale = L.scales.target })
	frame.main:Place(MAIN_X - width / 2, height / 2 - MAIN_Y)
	A.DecoratePreview(frame.main.frame, { classification = classification })
	A.ArrowsPreview(frame.main.frame, true)
end

--------------------------------------------------------------------------------
-- The "plates" scene
--------------------------------------------------------------------------------

function E.Build(frame)
	local S = ns.CastTimerStyles
	BuildPlates(frame)
	local unit = frame.main.frame
	-- The template's own cast bar, shown again after a layout pass of the plate (Plate:Relayout hides it) while the strip
	-- is on screen; the passes run for every preview plate all session, and a strip shown later is drawn by its Update.
	frame.castBar = ns.TestMode.AdoptCastBar(unit.CastBarsContainer.castBar, "Shadow Bolt")
	S.previews[#S.previews + 1] = function()
		if frame:IsVisible() then pcall(Still, frame) end
	end
	frame.leftIcon = unit:CreateTexture(nil, "ARTWORK")
	frame.leftIcon:SetTexture(SHADOW_BOLT)
	frame.leftIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local timer = CreateFrame("Frame", nil, frame.castBar or unit)
	timer:SetFrameLevel(timer:GetFrameLevel() + 5)
	timer.edge = timer:CreateTexture(nil, "BACKGROUND", nil, -1)
	timer.edge:SetPoint("TOPLEFT", -1, 1)
	timer.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	timer.fill = timer:CreateTexture(nil, "BACKGROUND")
	timer.fill:SetAllPoints()
	timer.text = timer:CreateFontString(nil, "OVERLAY")
	ns.Style.SetFont(timer.text, ns.Style.GAME_FONT, 10, "OUTLINE")
	frame.timer = timer
	-- the parts over everything the plates draw (their icons sit 5 over the level box)
	local layer = CreateFrame("Frame", nil, frame)
	layer:SetAllPoints()
	layer:SetFrameLevel(frame:GetFrameLevel() + 60)
	frame.hotLayer = layer
	for _, part in ipairs(PARTS) do part.region = HotRegion(layer, part) end
end

function E.Update(frame)
	if not frame.main then return end
	DrawPlates(frame, 0.7, "elite")
	Still(frame)
	Auras(frame)
	PlaceParts(frame)
end

-- Nothing runs in this picture; leaving it takes a hover's outline and tooltip with it.
function E.OnShow() end
function E.OnHide()
	for _, part in ipairs(PARTS) do
		local region = part.region
		if region then
			ns.Motion.Stop(region.outline, "hot")
			region.outline:SetAlpha(0)
			if GameTooltip:GetOwner() == region then GameTooltip:Hide() end
		end
	end
end

-- The parts (the model's hot list) with their regions: { name, tab, section, label, region }.
function E.Parts() return PARTS end

--------------------------------------------------------------------------------
-- Test mode's scenes (plan 2026-10-19 Task 10): each tab's stand-ins hold one while they run (E.SceneTest below, the
-- modules' tests.preview; Data/Menu.lua TEST): hover and value changes leave it alone then, and it is redrawn in place
-- when a value changes.
--   health  the main plate alone at 60 %, your target (Health bar)
--   elite   a normal, an elite, a rare and a rare elite plate side by side (Name and level; also the Elite and rare
--           rows' scene, so every classification's mark is shown there)
--   cast    the main plate casting Shadow Bolt over and over (1.8 s, on TestMode's one ticker), the Cast bar page's
--           fill and timer on it: every other cast your interrupt is ready and cuts it (the Interrupted look and colour,
--           "Interrupted" and your name with end words on), between them it is on cooldown and the cast finishes
--   auras   the two plates with the crowd control, big buff and debuff timers counting down, each starting again at 0
--           (one 1 s ticker, only while the scene shows)
--------------------------------------------------------------------------------

local CAST_LENGTH = 1.8
local builtScenes = {} -- scene name -> its frame (Panel builds each once)
-- (Latent, left as is in menu v3 Task 18: a scene built again on another frame - only the harness does - takes it over.)

-- One plate per column with a caption under it (S.Arrange: true size when it fits, else shrunk with a note).
local function Columns(frame, specs)
	local S, A = ns.CastTimerStyles, ns.NameplateAppearance
	local columns = {}
	for index, spec in ipairs(specs) do
		local left, right = A.PreviewRoom(spec.room or {})
		columns[index] = { caption = frame.captions[index], plates = { { plate = frame.plates[index], scale = spec.scale, left = left, right = right } } }
	end
	S.Arrange(frame, columns)
end

local TEST_SCENES = {}

TEST_SCENES.health = {
	Build = function(frame) frame.main = ns.CastTimerStyles.NewScenePlate(frame) end,
	Update = function(frame) DrawPlates(frame, 0.6, nil) end,
}

local ELITES = {
	{ caption = "Normal", name = "Defias Thug", level = 16, health = 1 },
	{ caption = "Elite", name = "Defias Overseer", level = 20, health = 0.8, classification = "elite" },
	{ caption = "Rare", name = "Snort the Heckler", level = 17, health = 1, classification = "rare" },
	{ caption = "Rare elite", name = "Mor'Ladim", level = 35, health = 1, classification = "rareelite" },
}
TEST_SCENES.elite = {
	Build = function(frame)
		local S = ns.CastTimerStyles
		frame.plates, frame.captions = {}, {}
		for index, spec in ipairs(ELITES) do
			frame.plates[index] = S.NewScenePlate(frame)
			frame.captions[index] = S.Caption(frame)
			frame.captions[index]:SetText(spec.caption)
		end
	end,
	Update = function(frame)
		local A = ns.NameplateAppearance
		local near = ns.PlateMetrics.Get().scales.near
		local specs = {}
		for index, spec in ipairs(ELITES) do
			frame.plates[index]:Set({ name = spec.name, nameColor = { 1, 1, 1 }, level = spec.level, health = spec.health, healthColor = RED })
			A.DecoratePreview(frame.plates[index].frame, { classification = spec.classification })
			specs[index] = { scale = near, room = { classification = spec.classification } }
		end
		Columns(frame, specs)
	end,
}

-- Every other cast your interrupt is ready (the first one too) and cuts it; between them it is on cooldown.
local function Ready(loop) return loop % 2 == 1 end

TEST_SCENES.cast = {
	Build = function(frame)
		local S = ns.CastTimerStyles
		frame.main = S.NewScenePlate(frame)
		local unit = frame.main.frame
		pcall(unit.CastBarsContainer.Show, unit.CastBarsContainer)
		frame.castBar = ns.TestMode.AdoptCastBar(unit.CastBarsContainer.castBar, "Shadow Bolt")
		if frame.castBar then pcall(frame.castBar.Icon.SetTexture, frame.castBar.Icon, SHADOW_BOLT) end
		-- a layout pass of the plate hides its cast bar: back while the sample is mid-cast
		S.previews[#S.previews + 1] = function()
			if not frame:IsVisible() then return end
			pcall(unit.CastBarsContainer.Show, unit.CastBarsContainer)
			ns.TestMode.Reshow(unit)
		end
		frame.caption = S.Caption(frame, MAIN_X - ns.Panel.CONTENT / 2)
	end,
	Update = function(frame) DrawPlates(frame, 0.7, "elite") end,
	OnShow = function()
		local frame = builtScenes.cast
		if not (frame and frame.castBar) then return end
		ns.TestMode.AddPreview(frame.main.frame, frame.castBar, nil, { length = CAST_LENGTH, icon = SHADOW_BOLT, paint = true,
			Outcome = function(loop) return Ready(loop) and "interrupted" or "success" end,
			OnLoop = function(loop)
				frame.caption:SetText(Ready(loop) and "Your interrupt is ready" or "Your interrupt is on cooldown")
			end })
	end,
	OnHide = function()
		local frame = builtScenes.cast
		if frame and frame.main then ns.TestMode.RemovePreview(frame.main.frame) end
	end,
}

local auraClock, auraTicker -- the auras scene's clock start and its 1 s ticker, while it shows
TEST_SCENES.auras = {
	Build = BuildPlates,
	Update = function(frame)
		DrawPlates(frame, 0.7, "elite")
		Auras(frame, auraClock or GetTime())
	end,
	OnShow = function()
		auraClock = GetTime()
		if auraTicker then auraTicker:Cancel() end
		auraTicker = C_Timer.NewTicker(1, function()
			local frame = builtScenes.auras
			if frame and frame:IsVisible() then pcall(Auras, frame, auraClock) end
		end)
	end,
	OnHide = function()
		if auraTicker then auraTicker:Cancel() end
		auraTicker, auraClock = nil, nil
	end,
}

--------------------------------------------------------------------------------
-- The strip's spec for UI/Panel.lua (ns.PagePreviews[name], a Menu page's `preview`) and its scenes
--------------------------------------------------------------------------------

local shown -- the scene on show now (Panel tells, spec.Scene); a scene leaving forgets it

-- A scene whose frame is kept (builtScenes) and whose leaving forgets it as the one on show.
local function Tracked(name, from)
	return { Build = function(frame)
			builtScenes[name] = frame
			if from.Build then from.Build(frame) end
		end,
		Update = from.Update, OnShow = from.OnShow,
		OnHide = function()
			if from.OnHide then from.OnHide() end
			if shown == name then shown = nil end
		end }
end

E.spec = {
	height = E.height,
	clips = true, -- plates drawn large (a big nameplate size, a small UI scale) stay inside the strip
	default = "plates",
	scenes = {
		plates = Tracked("plates", { Build = E.Build, Update = E.Update, OnShow = E.OnShow, OnHide = E.OnHide }),
		target = Tracked("target", ns.NameplateAppearance.SCENES.target),
		health = Tracked("health", TEST_SCENES.health),
		elite = Tracked("elite", TEST_SCENES.elite),
		cast = Tracked("cast", TEST_SCENES.cast),
		auras = Tracked("auras", TEST_SCENES.auras),
	},
	Scene = function(name) shown = name end,
}
ns.PagePreviews = ns.PagePreviews or {}
ns.PagePreviews.enemyPlate = E.spec

-- The scene on show (nil while the strip is not). SetScene shows one at once on the open Enemy plates page, as resting
-- on one of its rows would; with hold, Test mode holds it while the open tab's stand-ins run (Panel.HoldScene; nil
-- lets it go). Returns the scene then on show.
function E.Scene() return shown end
function E.SetScene(name, hold)
	local Panel = ns.Panel
	if not (Panel and Panel.Showing and Panel.Showing(PAGE)) then return shown end
	if hold then
		if Panel.HoldScene then Panel.HoldScene(name) end
	elseif name and Panel.ShowScene then
		Panel.ShowScene(name)
	end
	return shown
end

-- A tab's stand-ins: its scene held while they run. Shown: held and drawn.
function E.SceneTest(name)
	local on = false
	return {
		Start = function()
			on = true
			E.SetScene(name, true)
		end,
		Stop = function()
			on = false
			E.SetScene(nil, true)
		end,
		Shown = function()
			local frame = builtScenes[name]
			return on and shown == name and frame ~= nil and frame:IsVisible() or false
		end,
	}
end

-- The four tabs' tests (Data/Menu.lua TEST: enemyPlates), given from here, where the scenes are: the modules load
-- before this file. The Cast bar tab also runs castTimer's own test (TestMode.lua's sample casts on the plates in sight).
for id, scene in pairs({ nameplateAppearance = "health", nameplateText = "elite", castTimer = "cast", plateAuras = "auras" }) do
	local def = ns.modules[id]
	if def then
		def.tests = def.tests or {}
		def.tests.preview = E.SceneTest(scene)
	end
end
