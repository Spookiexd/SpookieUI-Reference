-- Remaining cast time on nameplate cast bars.
--
-- Enemy cast times are secret values on this client: Lua may not compare or do arithmetic on them. So the
-- countdown is never computed here. A duration object (from UnitCastingDuration, or a sample one in test mode) is
-- handed to an engine DurationTextBinding, and the engine formats, colours and updates the text by itself.
-- There is no ticker and no OnUpdate in this file.
--
-- A "display" is one timer attached to a host frame and anchored to a bar. Real nameplates, test-mode samples and
-- the options preview all use the same display code.

local _, ns = ...

local Style = ns.Style
local M = {}
ns.CastTimer = M

local MODULE_ID = "castTimer"
local db

local issecretvalue = issecretvalue or function() return false end

local displays = setmetatable({}, { __mode = "k" }) -- host frame -> display
local unitDisplay = {}                              -- unit token -> display running a real cast

local remainFormatters, totalFormatter, colorCurve = {}, nil, nil -- remainFormatters: one per text alignment
local glyphCount, glyphPad, zeroTexts = 1, 0, {} -- see "Steady text" below

--------------------------------------------------------------------------------
-- Settings -> engine objects
--------------------------------------------------------------------------------

local TEXT_AREA = 26    -- units: the default box width
local TIMER_COLUMN = 20 -- units: the column the number is aligned in when there is no box (fits "10.5"), plus the inset

-- The nameplate size setting scales Blizzard's plates (Small 0.8 ... Huge 1.6, NamePlateSetupOptions); the
-- timer's own pixel values were tuned at Medium (1.0) and follow along, so a box or a number that fits a Medium
-- plate fits a Small one too. Off: the values are used as they are.
local function PlateScale()
	if db.scaleWithPlate == false or not NamePlateSetupOptions then return 1, 1 end
	local h, v = NamePlateSetupOptions.horizontalScale, NamePlateSetupOptions.verticalScale
	if type(h) ~= "number" or issecretvalue(h) then h = 1 end
	if type(v) ~= "number" or issecretvalue(v) then v = 1 end
	return h, v
end

-- One font for everything on the bar: spell name, separator, target and the number (Text tab, castbar v3).
-- Friz Quadrata 10 is Blizzard's own cast bar font (CAST_BAR_FONT_HEIGHT), scaled with the plate like Blizzard's.
local function TextFont()
	local font = db.textFont
	if type(font) ~= "string" or font == "" or font == Style.BLIZZARD_TEXTURE then font = Style.GAME_FONT end
	return font
end

local function TextSize()
	local _, v = PlateScale()
	return math.max(6, (tonumber(db.textSize) or 10) * v)
end

-- Edge: Outline is Blizzard's own thin OUTLINE (SystemFont_NamePlateCastBar), Shadow a black drop shadow at (1, -1)
-- with no outline, None neither. Returns the SetFont flags and whether the shadow shows.
local EDGES = { outline = { "OUTLINE", false }, shadow = { "", true }, none = { "", false } }
local function Edge()
	local edge = EDGES[db.textEdge] or EDGES.outline
	return edge[1], edge[2]
end

-- Applies the text look to one of our FontStrings.
local function DressText(text, size)
	local flags, shadow = Edge()
	-- every alphabet: the line holds the cast's target and "Interrupted <name>" (a Cyrillic or Chinese name drew boxes
	-- on one file, report 2026-10-21)
	Style.SetFontAllAlphabets(text, TextFont(), size or TextSize(), flags)
	text:SetShadowColor(0, 0, 0, shadow and 1 or 0)
	text:SetShadowOffset(1, -1)
end

local function NumberFormat(decimals)
	return "%." .. decimals .. "f" .. (db.suffix and "s" or "")
end

--------------------------------------------------------------------------------
-- Steady text
--
-- Seen live 2026-09-21: with an outline, the client reserves a little width after EVERY glyph that the ink does not
-- fill. A right-aligned "0.9" (3 glyphs) therefore ends further left than a right-aligned "2" (1 glyph), so the number
-- hops sideways when the format changes; centred text sits left of centre by half of it (3 glyphs ~ 1 unit, 1 glyph
-- ~ 0.3). The remaining time is secret, so Lua cannot know which format is on screen and shift it to match.
-- Instead every format is padded with spaces to the same glyph count (spaces are invisible and, right-aligned, stick
-- out on the side nobody sees), which makes the reserved width constant, and one fixed shift cancels it.
--------------------------------------------------------------------------------

local measure

-- Reserved width per glyph for the current font, measured from the client itself: outlined minus plain width of
-- the same string. Falls back to what was measured on screenshots if the client reports no difference.
local function Measurer()
	if not measure then
		measure = UIParent:CreateFontString(nil, "BACKGROUND")
		if SystemFont_NamePlateCastBar then measure:SetFontObject(SystemFont_NamePlateCastBar) end -- measured with the same base flags as the timer
		measure:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", -100, -100) -- off screen
		measure:SetAlpha(0)
	end
	return measure
end

-- The width of one of OUR OWN strings ("YOU", the separator) in the bar's font. Never a spell or target name: those
-- are secret, and so is any width measured from them (rulebook, /probe castname).
local function TextWidth(text, flags)
	local m = Measurer()
	Style.SetFont(m, TextFont(), TextSize(), flags or (Edge()))
	m:SetText(text)
	local width = m:GetStringWidth()
	if type(width) ~= "number" or issecretvalue(width) or width ~= width then return 0 end
	return width
end

local function MeasureGlyphPad()
	local flags = Edge()
	if flags == "" then return 0 end
	local sample = "0000000000"
	local pad = (TextWidth(sample, flags) - TextWidth(sample, "")) / #sample
	M.measuredPad = pad
	-- Do spaces get the same reserve? If not, padding formats with them evens out nothing. For /spookie version.
	local spaces = (" "):rep(#sample)
	M.measuredSpacePad = (TextWidth(spaces, flags) - TextWidth(spaces, "")) / #sample
	if pad > 0.05 and pad < 3 then return pad end
	return 0.67 -- thin outline: from screenshots
end

-- Pads a number format with spaces so it always renders `glyphCount` glyphs. Right-aligned text gets them in front,
-- centred text half on each side (only when that divides evenly), left-aligned text needs none.
local function Steady(format, glyphs, align)
	local missing = glyphCount - glyphs
	if missing <= 0 or align == "LEFT" then return format end
	if align == "RIGHT" then return (" "):rep(missing) .. format end
	if missing % 2 == 0 then return (" "):rep(missing / 2) .. format .. (" "):rep(missing / 2) end
	return format
end

local function Rebuild()
	local suffix = db.suffix and 1 or 0
	local whole = db.thresholdEnabled or db.decimals == 0
	local rounding = db.rounding == "nearest" and Enum.NumericRuleFormatRounding.Nearest or Enum.NumericRuleFormatRounding.Up
	-- One rule per thing that can be on screen, with how many glyphs it draws.
	-- Below half of the last shown digit the number would print as "0.0"; a plain "0" is shown there instead.
	local rules = { { threshold = 0, format = NumberFormat(0), glyphs = 1 + suffix } }
	if db.decimals > 0 then
		rules[#rules + 1] = { threshold = 0.5 / 10 ^ db.decimals, format = NumberFormat(db.decimals), glyphs = 2 + db.decimals + suffix }
	end
	if db.thresholdEnabled then
		rules[#rules + 1] = { threshold = db.thresholdSeconds, format = NumberFormat(0), glyphs = 1 + suffix, step = 1, rounding = rounding }
	end
	-- Ten seconds and more draw one glyph more.
	local last = rules[#rules]
	local tens = whole and ((db.thresholdEnabled and db.rounding ~= "nearest") and 9 or 9.5) or (10 - 0.5 / 10 ^ db.decimals)
	if tens > last.threshold then
		rules[#rules + 1] = { threshold = tens, format = last.format, glyphs = last.glyphs + 1, step = last.step, rounding = last.rounding }
	end

	glyphCount = 1
	for _, rule in ipairs(rules) do glyphCount = math.max(glyphCount, rule.glyphs) end
	glyphPad = MeasureGlyphPad()
	-- One formatter per alignment: the padding depends on it, and a style preview may be aligned differently from
	-- the saved settings. With a total in the text the glyph count is not ours to fix (the total is secret), so
	-- those formats stay unpadded.
	for _, align in ipairs({ "LEFT", "CENTER", "RIGHT" }) do
		local padFor = db.showTotal and "LEFT" or align
		local breakpoints = {}
		for i, rule in ipairs(rules) do
			breakpoints[i] = { threshold = rule.threshold, format = Steady(rule.format, rule.glyphs, padFor), step = rule.step, rounding = rule.rounding }
		end
		zeroTexts[align] = Steady(NumberFormat(0), 1 + suffix, padFor):format(0)
		remainFormatters[align] = C_StringUtil.CreateNumericRuleFormatter()
		remainFormatters[align]:SetBreakpoints(breakpoints)
	end

	totalFormatter = C_StringUtil.CreateNumericRuleFormatter()
	totalFormatter:SetBreakpoints({ { threshold = 0, format = NumberFormat(db.decimals) } })

	colorCurve = nil
	if db.lowColorEnabled then
		local low, normal = db.lowColor, db.textColor
		colorCurve = C_CurveUtil.CreateColorCurve()
		colorCurve:SetType(db.lowColorGradual and Enum.LuaCurveType.Linear or Enum.LuaCurveType.Step)
		colorCurve:AddPoint(0, CreateColor(low[1], low[2], low[3], 1))
		colorCurve:AddPoint(db.lowColorSeconds, CreateColor(normal[1], normal[2], normal[3], 1))
	end
end

--------------------------------------------------------------------------------
-- Layout
--
-- Two anchors on the same side make the holder follow the bar's height without ever reading it (sizes inside
-- the nameplate tree can be secret). Above/below and "custom height" use one anchor and an explicit height.
--------------------------------------------------------------------------------

local MATCHED = { -- position -> two {holderPoint, barPoint} pairs
	inside_left   = { { "TOPLEFT", "TOPLEFT" }, { "BOTTOMLEFT", "BOTTOMLEFT" } },
	inside_center = { { "TOP", "TOP" }, { "BOTTOM", "BOTTOM" } },
	inside_right  = { { "TOPRIGHT", "TOPRIGHT" }, { "BOTTOMRIGHT", "BOTTOMRIGHT" } },
	outside_left  = { { "TOPRIGHT", "TOPLEFT" }, { "BOTTOMRIGHT", "BOTTOMLEFT" } },
	outside_right = { { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" } },
}
local SINGLE = { -- position -> one {holderPoint, barPoint} pair
	inside_left   = { "LEFT", "LEFT" },
	inside_center = { "CENTER", "CENTER" },
	inside_right  = { "RIGHT", "RIGHT" },
	outside_left  = { "RIGHT", "LEFT" },
	outside_right = { "LEFT", "RIGHT" },
	above_left    = { "BOTTOMLEFT", "TOPLEFT" },
	above_center  = { "BOTTOM", "TOP" },
	above_right   = { "BOTTOMRIGHT", "TOPRIGHT" },
	below_left    = { "TOPLEFT", "BOTTOMLEFT" },
	below_center  = { "TOP", "BOTTOM" },
	below_right   = { "TOPRIGHT", "BOTTOMRIGHT" },
}

-- A display may carry a style (see M.styles) that overrides the look keys, so the style chooser can show
-- both styles side by side whatever the saved settings are.
local function Look(d, key)
	local style = d.style
	if style and style[key] ~= nil then return style[key] end
	return db[key]
end

-- The size Blizzard gives the spell icon inside the bar (NamePlateSetupOptions.castIconWidth: 12 at Medium, scaled
-- with the nameplate size setting). iconSize 0 means "this size".
local function BlizzardIconSize()
	local options = NamePlateSetupOptions
	local width = options and options.castIconWidth
	if type(width) ~= "number" or issecretvalue(width) or width <= 0 then return 12 end
	return width
end

-- What the slider shows for "Blizzard's size": whole units, like the slider's steps.
function M.BlizzardIconSize()
	return math.floor(BlizzardIconSize() + 0.5)
end

-- The spell icon's placement and whether it is ours. In the bar at Blizzard's size and no offset, Blizzard's own
-- icon stays (today's look, nothing of ours drawn); any other size or offset puts ours in its place, because
-- Blizzard's icon is never moved or resized. Left of the plate is always ours. Hidden: none at all.
-- Returns placement, ours, size (in the bar), x, y.
local LabelTexts, ClearLabels, AnchorLabels -- the one-line text's FontStrings (defined with FillDress below)

-- Where Blizzard writes the spell name and puts its icon: across the bar, or, for the styles that write it under the
-- bar (Modern, Thin, Health Focus, Legacy: spellNameInsideCastBar false), in a row as tall as the icon right under it
-- (Blizzard_NamePlateCastingBar.lua:76-83). There the bar is 6 units at Medium: our line across it was cut to the
-- middle 6 of its 10 (0.91.14). Returns the row's height under the bar, nil when the row is the bar.
local function RowBelow()
	local options = NamePlateSetupOptions
	if not (options and options.spellNameInsideCastBar == false) then return nil end
	local height = options.castIconHeight
	if type(height) ~= "number" or issecretvalue(height) or height <= 0 then height = 10 end
	return height
end

-- The bar's height from Blizzard's options, nil when unknown.
local function BarHeight()
	local height = NamePlateSetupOptions and NamePlateSetupOptions.castBarHeight
	if type(height) ~= "number" or issecretvalue(height) or height <= 0 then return nil end
	return height
end

local function IconLayout(d)
	local placement = Look(d, "iconPlacement") or "bar"
	local size = Look(d, "iconSize") or 0
	local x, y = Look(d, "iconOffsetX") or 0, Look(d, "iconOffsetY") or 0
	local ours = placement == "left" or (placement == "bar" and (size ~= 0 or x ~= 0 or y ~= 0))
	return placement, ours, size ~= 0 and size or BlizzardIconSize(), x, y
end

--------------------------------------------------------------------------------
-- Dressing: our spell icon (left of the nameplate, or in the bar at a size or offset of the player's) and the
-- one-line text "spell » target" inside the bar (castbar v3, docs/mockups/castbar-v3.html)
--
-- Both are ours and children of the cast bar, so they show, fade and hide with it. Blizzard's own icon, spell name
-- and target name are only made invisible (alpha 0) while ours stand in for them, and visible again otherwise;
-- nothing on Blizzard's bar is moved or re-anchored. Spell name, icon and target are secret for enemy casts: they
-- are never read, compared or measured here, only handed to SetTexture / SetFormattedText. A FontString that is
-- bounded left and right and does not wrap ends in "..." by itself when the text is too long, which is the only way
-- to truncate a text that cannot be measured.
--------------------------------------------------------------------------------

local dressed = setmetatable({}, { __mode = "k" }) -- cast bars whose own pieces are invisible right now

local function ShowBlizzardPieces(bar, icon, name, target)
	if bar.Icon then bar.Icon:SetAlpha(icon and 1 or 0) end
	if bar.BorderShield then bar.BorderShield:SetAlpha(icon and 1 or 0) end
	if bar.Text then bar.Text:SetAlpha(name and 1 or 0) end
	if bar.CastTargetNameText then bar.CastTargetNameText:SetAlpha(target and 1 or 0) end
	if bar.label then bar.label:SetAlpha(name and 1 or 0) end -- test mode's plain stand-in bar
	dressed[bar] = not (icon and name and target) and true or nil
end

-- Our line stands in for Blizzard's spell name and target name on every cast the timer runs on. Blizzard's "show
-- spell name" setting (Nameplates > General) still switches the text: off, Blizzard's own texts are left as they are
-- (its name then hidden by Blizzard itself, its target name shown by its own setting).
local function OwnText()
	return ns.BlizzardCastBar.Get("SpellName") and true or false
end

-- Our in-bar icon mirrors Blizzard's (CastingBarMixin:UpdateIconShown): the spell icon when the cast can be
-- interrupted and "Spell icon" is on in Blizzard's nameplate settings, the interrupt shield in its place when it
-- cannot. notInterruptible may be a secret boolean: it only goes to SetAlphaFromBoolean.
-- Module-level, so a cast builds no closure for the pcall (audit M2).
local function ShieldAlphas(d, notInterruptible, showIcon, hideWhenShielded)
	d.shield:SetAlphaFromBoolean(notInterruptible, 1, 0)
	if showIcon and hideWhenShielded then
		d.icon:SetAlphaFromBoolean(notInterruptible, 0, 1)
	else
		d.icon:SetAlpha(showIcon and 1 or 0)
	end
end

local function ShowShield(d, notInterruptible)
	local showIcon = ns.BlizzardCastBar.Get("SpellIcon") and true or false
	local options = NamePlateSetupOptions
	local hideWhenShielded = not options or options.hideIconWhenNotInterruptible ~= false
	local ok = type(notInterruptible) ~= "nil" and d.shield.SetAlphaFromBoolean
		and pcall(ShieldAlphas, d, notInterruptible, showIcon, hideWhenShielded)
	if not ok then
		d.icon:SetAlpha(showIcon and 1 or 0)
		d.shield:SetAlpha(0)
	end
end

-- The line, in plate units at Medium (approved mockup castbar-v3, 2026-10-03):
--   The text starts 4 after the spell icon in the bar, or 4 from the bar's left end without one. It ends 4 before
--   the number's column when the number sits inside the bar's right end (column 20 wide, 4 from the end: text up to
--   x 138 of 166), else 4 before the bar's end.
--   Separator: the » glyph with 3 units each side, in TARGET_GREY.
--   T, the target's least room: 30 units at size 10 (scaled with the size), or the width of "YOU" + 2 if wider, so
--   "YOU" always shows whole.
--   No target: the spell name across the whole room, "..." at its end.
--   A spell name that fits within the cap (room - separator - T): the name at its own width, the separator right
--   after it, the target from there to the room's end ("..." if needed).
--   A longer spell name: cut at the cap with "...", then the separator, then the target in the T that is left.
-- The spell name is secret, so its width is unknown. Both versions are drawn, and an invisible copy of the spell name
-- bounded to the cap answers IsTruncated(); SetAlphaFromBoolean (which takes a secret boolean) shows one version and
-- hides the other. If the client gives no usable answer (an error, or no boolean), the capped version shows always:
-- found out on the first cast and kept for the session (M.FitTest, /spookie version).
--
-- Who the target is cannot be read either: inside each version the target's part ("who") is made invisible when
-- PlayerIsSpellTarget says the cast is aimed at you, and "YOU" (outside it) visible instead. Inside "who", the target's
-- name in its class colour or the same name in green for your pet (UnitIsSpellTarget(unit, "pet")). The class colour
-- comes from C_ClassColor.GetClassColor, which accepts a secret class; the colour is only handed to SetVertexColor.
local GAP, SEP_PAD, MIN_TARGET = 4, 3, 30
local SEPARATOR = "\194\187" -- the guillemet
local TARGET_GREY = { 0.71, 0.72, 0.75 }
local fitWorks -- nil: not tried yet; true: IsTruncated drives the switch; false: always the capped version

function M.FitTest() return fitWorks end

local function RGB(color, r, g, b)
	if type(color) == "table" and color.GetRGB then return color:GetRGB() end
	return r, g, b
end

local function NewVersion(d)
	local v = {}
	v.frame = CreateFrame("Frame", nil, d.clip)
	v.frame:SetAllPoints(d.clip)
	v.frame:Hide()
	v.spell = v.frame:CreateFontString(nil, "OVERLAY")
	v.sep = v.frame:CreateFontString(nil, "OVERLAY")
	v.who = CreateFrame("Frame", nil, v.frame) -- the target's part; invisible when the cast is aimed at you
	v.target = v.who:CreateFontString(nil, "OVERLAY") -- the target's name in its class colour (grey without one)
	v.pet = v.who:CreateFontString(nil, "OVERLAY") -- the same name in green, when the target is your pet
	v.you = v.frame:CreateFontString(nil, "OVERLAY") -- "YOU"
	return v
end

-- The display's FontStrings never change: the list is built once per display (audit M2: it was two tables per call,
-- three or four calls per cast).
function LabelTexts(d)
	local list = d.labels
	if list then return list end
	list = { d.label, d.probe }
	for _, v in ipairs(d.versions) do
		list[#list + 1], list[#list + 2], list[#list + 3], list[#list + 4], list[#list + 5] = v.spell, v.sep, v.target, v.pet, v.you
	end
	d.labels = list
	return list
end

-- Everything empty, the line back to "spell name alone" (the probe stays invisible).
function ClearLabels(d)
	for _, text in ipairs(LabelTexts(d)) do text:SetText("") end
	d.label:SetAlpha(1)
	for _, v in ipairs(d.versions) do
		v.frame:Hide()
		v.frame:SetAlpha(1)
		v.who:SetAlpha(1)
		v.target:SetAlpha(1)
		v.pet:SetAlpha(0)
		v.you:SetAlpha(0)
	end
end

-- d.reserve: separator + T, what the capped spell name leaves free at the room's end. d.sepPad: 3 units, scaled.
function AnchorLabels(d)
	local clip, reserve, pad = d.clip, d.reserve or 0, d.sepPad or SEP_PAD
	for _, text in ipairs(LabelTexts(d)) do text:ClearAllPoints() end
	d.label:SetPoint("LEFT", clip, "LEFT", 0, 0)
	d.label:SetPoint("RIGHT", clip, "RIGHT", 0, 0)
	d.probe:SetPoint("LEFT", clip, "LEFT", 0, 0)
	d.probe:SetPoint("RIGHT", clip, "RIGHT", -reserve, 0)
	d.fit.spell:SetPoint("LEFT", clip, "LEFT", 0, 0) -- one anchor: its own width
	d.capped.spell:SetPoint("LEFT", clip, "LEFT", 0, 0)
	d.capped.spell:SetPoint("RIGHT", clip, "RIGHT", -reserve, 0)
	for _, v in ipairs(d.versions) do
		v.sep:SetPoint("LEFT", v.spell, "RIGHT", pad, 0)
		v.who:ClearAllPoints()
		v.who:SetPoint("TOP", clip, "TOP", 0, 0)
		v.who:SetPoint("BOTTOM", clip, "BOTTOM", 0, 0)
		v.who:SetPoint("LEFT", v.sep, "RIGHT", pad, 0)
		v.who:SetPoint("RIGHT", clip, "RIGHT", 0, 0)
		v.target:SetPoint("LEFT", v.who, "LEFT", 0, 0)
		v.target:SetPoint("RIGHT", v.who, "RIGHT", 0, 0)
		v.pet:SetPoint("LEFT", v.who, "LEFT", 0, 0)
		v.pet:SetPoint("RIGHT", v.who, "RIGHT", 0, 0)
		v.you:SetPoint("LEFT", v.sep, "RIGHT", pad, 0)
	end
end

-- Shows the version that fits: IsTruncated on the bounded copy, else (once found unusable) always the capped one.
local function FitAlphas(probe, fit, capped)
	local truncated = probe:IsTruncated()
	if type(truncated) ~= "boolean" then error("IsTruncated gave no boolean") end
	fit:SetAlphaFromBoolean(truncated, 0, 1)
	capped:SetAlphaFromBoolean(truncated, 1, 0)
end

local function ApplyFit(d)
	local fit, capped = d.fit.frame, d.capped.frame
	if fitWorks ~= false then
		local ok = pcall(FitAlphas, d.probe, fit, capped)
		if ok then
			fitWorks = true
			return
		end
		fitWorks = false
	end
	fit:SetAlpha(0)
	capped:SetAlpha(1)
end

-- The target's part of both versions: "YOU", your pet's name in green, or the target's name. isYou and isPet may be
-- secret booleans; they only go to SetAlphaFromBoolean.
local function WhoAlphas(v, isYou, isPet)
	v.who:SetAlphaFromBoolean(isYou, 0, 1)
	v.you:SetAlphaFromBoolean(isYou, 1, 0)
	v.target:SetAlphaFromBoolean(isPet, 0, 1)
	v.pet:SetAlphaFromBoolean(isPet, 1, 0)
end

local function SwitchWho(d, isYou, isPet)
	if type(isYou) == "nil" then isYou = false end
	if type(isPet) == "nil" then isPet = false end
	for _, v in ipairs(d.versions) do
		local ok = v.who.SetAlphaFromBoolean and pcall(WhoAlphas, v, isYou, isPet)
		if not ok then -- no way to switch on a secret: show the name
			v.who:SetAlpha(1)
			v.you:SetAlpha(0)
			v.target:SetAlpha(1)
			v.pet:SetAlpha(0)
		end
	end
end

-- full: sizes, anchors, fonts and colours too. Without it (the display's layout stamp is current, see Layout) only
-- what a cast's end undoes is set again: Blizzard's pieces made invisible and our pieces shown.
local function LayoutDress(d, full)
	local bar = d.bar
	local placement, ourIcon, iconSize, iconX, iconY = IconLayout(d)
	local noBlizzardIcon = ourIcon or placement == "hidden"
	local ownText = OwnText()
	if noBlizzardIcon or ownText or dressed[bar] then ShowBlizzardPieces(bar, not noBlizzardIcon, not ownText, not ownText) end
	d.dress:SetShown(ourIcon or ownText)
	d.iconFrame:SetShown(ourIcon)
	d.clip:SetShown(ownText)
	if not full then return end

	local options = NamePlateSetupOptions
	local sh, sv = PlateScale()
	if placement == "left" then
		-- As tall as health bar and cast bar together, square, left of the plate. The bars' border art reaches about
		-- 2 units past the bars themselves (measured on a 10:51 screenshot: the icon ended 3 px short at the top and
		-- 2 px at the bottom), so the icon is sized and placed by the borders' outer edge, not by the bar frames.
		local BORDER = 2
		local size = (options and (options.healthBarHeight + options.castBarToHealthBarSpacing + options.castBarHeight) or 36) + BORDER * 2
		d.iconFrame:SetSize(size, size)
		d.iconFrame:ClearAllPoints()
		d.iconFrame:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", -(BORDER + 2) + iconX * sh, -BORDER + iconY * sv)
		d.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- trims the icon art's own bevel, so the square edge is clean
		d.icon:SetAlpha(1)
		d.iconBorder:SetShown(true)
		d.shield:Hide()
	elseif ourIcon then
		-- Drawn like Blizzard's: the whole icon art, no border, at the bar's left end; the shield right-aligned on it.
		d.iconFrame:SetSize(iconSize, iconSize)
		d.iconFrame:ClearAllPoints()
		local row = RowBelow()
		if row then d.iconFrame:SetPoint("LEFT", bar, "BOTTOMLEFT", iconX * sh, -row / 2 + iconY * sv) -- in Blizzard's row
		else d.iconFrame:SetPoint("LEFT", bar, "LEFT", iconX * sh, iconY * sv) end
		d.icon:SetTexCoord(0, 1, 0, 1)
		d.iconBorder:SetShown(false)
		local scale = iconSize / BlizzardIconSize()
		local shieldW, shieldH = options and options.castBarShieldWidth, options and options.castBarShieldHeight
		if type(shieldW) ~= "number" or issecretvalue(shieldW) then shieldW = 10 end
		if type(shieldH) ~= "number" or issecretvalue(shieldH) then shieldH = 12 end
		d.shield:SetSize(shieldW * scale, shieldH * scale)
		d.shield:Show()
	end
	if not ownText then return end

	-- One font, size and edge for every piece of the line (and the number, see Layout).
	local size = TextSize()
	-- Crisp text as the names take it: the Name and level page's setting while that page is on, Blizzard's smooth off.
	local A, appearance = ns.NameplateAppearance, ns.GetDB("nameplateAppearance")
	local smooth = not (A and A.TextActive and A.TextActive() and appearance and appearance.crispText)
	-- Text height equal to the font size, as the names keep it (Appearance.lua, 2026-09-23): crisp text snaps the height
	-- to whole pixels, and a line left at another height drew squeezed glyphs (the user 2026-12-06: "...", report 091045). SpookieUICastTextTrace keeps what was set, for the reports.
	for _, text in ipairs(LabelTexts(d)) do
		DressText(text, size)
		pcall(text.SetTextHeight, text, size)
		pcall(text.SetSmoothScaling, text, smooth)
	end
	local h, v = PlateScale()
	local trace = rawget(_G, "SpookieUICastTextTrace")
	if type(trace) ~= "table" then trace = {} rawset(_G, "SpookieUICastTextTrace", trace) end
	local file, got = d.label:GetFont()
	trace.at, trace.size, trace.font, trace.got, trace.smooth = date("%H:%M:%S"), size, file and tostring(file):match("[^/\92]+$") or false, got or false, smooth
	trace.h, trace.v, trace.scale = h, v, d.label.GetEffectiveScale and d.label:GetEffectiveScale() or false
	d.label:SetTextColor(1, 1, 1)
	local redR, redG, redB = RGB(RED_FONT_COLOR, 1, 0.13, 0.13)
	local greenR, greenG, greenB = RGB(GREEN_FONT_COLOR, 0.1, 1, 0.1)
	for _, v in ipairs(d.versions) do
		v.spell:SetTextColor(1, 1, 1)
		v.sep:SetTextColor(TARGET_GREY[1], TARGET_GREY[2], TARGET_GREY[3])
		v.target:SetTextColor(1, 1, 1) -- tinted per cast with SetVertexColor
		v.pet:SetTextColor(greenR, greenG, greenB)
		v.you:SetTextColor(redR, redG, redB)
	end

	-- The room: after the icon in the bar (Blizzard's or ours, wherever the offset put it) or the bar's left end, up to
	-- the number's column or the bar's right end. A number inside the left end pushes the start past it instead.
	local position = Look(d, "position")
	local iconInBar = placement == "bar" and (ourIcon or ns.BlizzardCastBar.Get("SpellIcon"))
	local start = (iconInBar and math.max(0, iconX * sh + iconSize) or 0) + GAP * sh
	local clip = d.clip
	clip:ClearAllPoints()
	if position == "inside_left" then
		clip:SetPoint("LEFT", d.holder, "RIGHT", GAP * sh, 0)
	else
		clip:SetPoint("LEFT", bar, "LEFT", start, 0)
	end
	if position == "inside_right" then
		clip:SetPoint("RIGHT", d.holder, "LEFT", -GAP * sh, 0)
	else
		clip:SetPoint("RIGHT", bar, "RIGHT", -GAP * sh, 0)
	end
	-- Up and down: the row Blizzard writes its spell name in (RowBelow), never shorter than the text (a size larger
	-- than the bar, or Classic's 10-unit bar), centred on that row.
	local row = RowBelow()
	if row then
		local half = math.max(row, size) / 2
		clip:SetPoint("TOP", bar, "BOTTOM", 0, -row / 2 + half)
		clip:SetPoint("BOTTOM", bar, "BOTTOM", 0, -row / 2 - half)
	else
		local pad = math.max(0, size - (BarHeight() or size)) / 2
		clip:SetPoint("TOP", bar, "TOP", 0, pad)
		clip:SetPoint("BOTTOM", bar, "BOTTOM", 0, -pad)
	end

	-- Our own strings only are measured: the separator and "YOU" (never a name).
	d.sepPad = SEP_PAD * sh
	local target = math.max(MIN_TARGET * size / 10, TextWidth("YOU") + 2)
	d.reserve = d.sepPad * 2 + TextWidth(SEPARATOR) + target
	AnchorLabels(d)
end

-- The dressing comes off: our icon and one-line text hidden and emptied. restore: Blizzard's own icon, spell name
-- and target name visible again, for a cast its bar now shows alone. Our pieces are children of the cast bar and
-- outlive the cast: anything left on them would show over the next cast the timer does not run on (2026-10-02:
-- Blizzard's "Mend Pet" drawn over the previous cast's spell name, with that cast's "> YOU").
local function Undress(d, restore)
	d.dress:Hide()
	ClearLabels(d)
	if restore and d.bar and dressed[d.bar] then ShowBlizzardPieces(d.bar, true, true, true) end
end

-- Module-level helpers for the pcalls below, so a cast builds no closures (audit M2).
local function FillTexts(d, name, target)
	d.probe:SetFormattedText("%s", name)
	for _, v in ipairs(d.versions) do
		v.spell:SetFormattedText("%s", name)
		v.sep:SetText(SEPARATOR)
		v.target:SetFormattedText("%s", target)
		v.pet:SetFormattedText("%s", target)
		v.you:SetText("YOU")
	end
end

local function Tint(text, color)
	text:SetVertexColor(color:GetRGB())
end

-- The fit is asked again a frame after the text is set: one callback per display, made once, instead of a closure
-- per cast (audit M2). It looks at whatever cast the display runs then; a second look at a newer cast's line is
-- the same look that cast asks for itself.
local function Refit(d)
	local fn = d.refit
	if not fn then
		fn = function()
			if d.active and d.fit.frame:IsShown() then ApplyFit(d) end
		end
		d.refit = fn
	end
	C_Timer.After(0, fn)
end

-- info = { name, texture, target, class, isYou, isPet, notInterruptible }; any of them may be a secret value,
-- target and class may be nil.
local function FillDress(d, info)
	-- Cleared first: a new cast within an interrupt's 1.5 s hold skips its Undress, and with no info the old
	-- "Interrupted: X" would stay over the new cast (review castbar v3).
	ClearLabels(d)
	if not info then return end
	local placement, ourIcon = IconLayout(d)
	if ourIcon then
		pcall(d.icon.SetTexture, d.icon, info.texture)
		if placement == "bar" then ShowShield(d, info.notInterruptible) end
	end
	if not OwnText() then return end

	local label = d.label
	-- Blizzard's "show spell target name" (the Text tab's "Target name", Nameplates > General) decides whether the line
	-- carries the target.
	if type(info.target) == "nil" or not ns.BlizzardCastBar.Get("SpellTarget") then
		if not pcall(label.SetFormattedText, label, "%s", info.name) then label:SetText("") end
		return
	end

	local ok = pcall(FillTexts, d, info.name, info.target)
	if not ok then
		ClearLabels(d)
		if not pcall(label.SetFormattedText, label, "%s", info.name) then label:SetText("") end
		return
	end

	local color
	if type(info.class) ~= "nil" and C_ClassColor and C_ClassColor.GetClassColor then
		local okColor, result = pcall(C_ClassColor.GetClassColor, info.class)
		if okColor then color = result end
	end
	for _, v in ipairs(d.versions) do
		local target = v.target
		if not (color and pcall(Tint, target, color)) then
			target:SetVertexColor(TARGET_GREY[1], TARGET_GREY[2], TARGET_GREY[3])
		end
	end
	SwitchWho(d, info.isYou, info.isPet)

	d.fit.frame:Show()
	d.capped.frame:Show()
	ApplyFit(d)
	-- Asked again a frame later, once the client has laid the new text out.
	Refit(d)
end

-- The holder on the bar: two anchors on one side (the bar's height), or one and a height of ours.
local function AnchorHolder(holder, bar, matched, position, x, y, height)
	if matched then
		for _, pair in ipairs(matched) do holder:SetPoint(pair[1], bar, pair[2], x, y) end
	else
		local pair = SINGLE[position] or SINGLE.inside_right
		holder:SetPoint(pair[1], bar, pair[2], x, y)
		holder:SetHeight(height)
	end
end

-- The look of a display is laid out once per settings generation (audit M2: every cast re-laid the box, the
-- number's font, the line's fonts and colours, measured "YOU" and the separator, and re-anchored a dozen strings).
-- The generation moves with the settings (Refresh), any cvar (Blizzard's cast bar flags and the nameplate size are
-- cvars) and the Health bar page (crisp text); the stamp also holds the display's style, its bar and the plate scale.
local layoutGeneration = 1
function M.LayoutChanged() layoutGeneration = layoutGeneration + 1 end

local function Layout(d)
	local holder, text, bar = d.holder, d.text, d.bar
	local sh, sv = PlateScale()
	local x, y, position = Look(d, "offsetX") * sh, Look(d, "offsetY") * sv, Look(d, "position")
	local inset = db.textInset or GAP -- the room the number keeps from the box's (or bar's) end

	holder:ClearAllPoints()
	-- The area the number is aligned in: the box when there is one, otherwise the number's column (20 units) plus
	-- the inset, so a box width left over from a boxed style cannot push an inline number away from the bar's end.
	holder:SetWidth((Look(d, "boxEnabled") and db.boxWidth or (TIMER_COLUMN + inset)) * sh)
	local matched = db.boxMatchHeight and MATCHED[position]
	-- Anchoring to a bar whose rectangle the game keeps secret fails ("anchor family connection"): then there is
	-- no timer for this cast, Blizzard's bar shows on its own, and the first case is reported with its context.
	-- Asked on every cast: whether the game allows it is a property of the cast's bar now, not of the settings.
	local anchored = pcall(AnchorHolder, holder, bar, matched, position, x, y, db.boxHeight * sv)
	if not anchored then
		if not ns.castTimerAnchorReported then
			ns.castTimerAnchorReported = true
			local okName, hostName = pcall(function() return d.host and d.host.GetName and d.host:GetName() end)
			ns.Print(("cast timer: the game would not let the timer attach to this cast bar (position %s, combat %s, plate %s). Blizzard's bar is shown alone for such casts."):format(
				tostring(position), tostring(InCombatLockdown()), okName and tostring(hostName) or "?"))
		end
		return false
	end

	if d.stamp == layoutGeneration and d.stampStyle == d.style and d.stampBar == bar and d.stampH == sh and d.stampV == sv then
		LayoutDress(d, false)
		return true
	end

	local box = Look(d, "boxEnabled")
	d.bg:SetShown(box)
	d.bg:SetColorTexture(db.boxColor[1], db.boxColor[2], db.boxColor[3], db.boxOpacity / 100)
	d.border:SetShown(box and db.boxBorder)
	d.border:SetRGBA(db.boxBorderColor[1], db.boxBorderColor[2], db.boxBorderColor[3], 1)

	DressText(text) -- the line's font, size and edge
	text:ClearAllPoints()
	local align = Look(d, "align")
	text:SetJustifyH(align)
	-- The reserved width (see "Steady text") sits to the right of the ink: right-aligned text is pushed right by all
	-- of it, centred text by half.
	local reserved = glyphCount * glyphPad
	-- Measured on four screenshots (Expressway and Friz Quadrata at 13, two UI scales): centred outlined text sits
	-- about 1 unit left of centre whatever its length. Half the measured reserve explains ~0.5 of it; the rest is
	-- added as a constant. Cause of that rest unknown (glyph bearings and pixel snapping are the suspects).
	local CENTER_BIAS = Edge() ~= "" and 0.5 or 0
	local steady = align == "RIGHT" and reserved or (align == "CENTER" and reserved / 2 + CENTER_BIAS or 0)
	text:SetPoint(align, holder, align, (align == "LEFT" and inset * sh or (align == "RIGHT" and -inset * sh or 0)) + steady, 0)

	LayoutDress(d, true)
	d.stamp, d.stampStyle, d.stampBar, d.stampH, d.stampV = layoutGeneration, d.style, bar, sh, sv
	return true
end

-- What the timer reads once the cast is over: "0", or the total for a channel that counts up. Returns a format
-- string and whether it takes the total duration, which is secret for real casts and so can only be formatted in.
local function EndText(d)
	local zero = zeroTexts[Look(d, "align")] or "0"
	local countUp = d.isChannel and db.channelsCountUp
	if not countUp and not db.showTotal then return zero, false end
	local total = NumberFormat(db.decimals)
	local format = countUp and total or zero
	if db.showTotal then format = format .. db.separator:gsub("%%", "%%%%") .. total end
	return format, true
end

-- Points the display's binding at a duration with the current format and colour settings. The format is set up
-- once per settings generation, alignment and count direction; a cast after that only hands the binding its duration,
-- as Blizzard's own aura buttons do (Blizzard_CustomAuraButton.lua:609-611) (audit M2).
local function Bind(d)
	local binding = d.binding
	local align = Look(d, "align")
	local countUp = (d.isChannel and db.channelsCountUp) and true or false
	if d.bindStamp == layoutGeneration and d.bindAlign == align and d.bindCountUp == countUp then
		-- the end word and the end value set the text's colour; the curve sets it while one runs
		if not colorCurve then d.text:SetTextColor(db.textColor[1], db.textColor[2], db.textColor[3], 1) end
		binding:SetDuration(d.duration)
		binding:SetEnabled(true)
		return
	end
	binding:SetToDefaults()
	binding:ClearTextColorCurve()
	binding:SetFontString(d.text)
	binding:SetUpdateInterval(0.05)
	-- The duration runs out on the client a moment before the server's STOP event; the box must not go blank in
	-- between. With a total in the text there is no fixed string to show, so the formatter is left running.
	local endText, needsTotal = EndText(d)
	if not needsTotal then binding:SetExpiredText(endText) end
	binding:SetZeroDurationText("")

	local property = Enum.DurationTextBindingProperty.RemainingDuration
	if d.isChannel and db.channelsCountUp then
		property = Enum.DurationTextBindingProperty.ElapsedDuration
	end
	local components = { { property = property, formatter = remainFormatters[Look(d, "align")] or remainFormatters.CENTER } }
	local format = "{}"
	if db.showTotal then
		format = "{}" .. db.separator .. "{}"
		components[2] = { property = Enum.DurationTextBindingProperty.TotalDuration, formatter = totalFormatter }
	end
	binding:SetTextFormat(format, components)

	if colorCurve then
		binding:SetTextColorCurve(colorCurve, Enum.DurationTextBindingProperty.RemainingDuration)
	else
		d.text:SetTextColor(db.textColor[1], db.textColor[2], db.textColor[3], 1)
	end

	binding:SetDuration(d.duration)
	binding:SetEnabled(true)
	d.bindStamp, d.bindAlign, d.bindCountUp = layoutGeneration, align, countUp
end

--------------------------------------------------------------------------------
-- Displays
--------------------------------------------------------------------------------

-- host: frame that owns the display (a nameplate, or the preview). bar: the cast bar the timer is anchored to.
-- The holder is a child of the bar, so it is only visible while the bar is, and fades out with it.
function M.GetDisplay(host, bar)
	local d = displays[host]
	if not d then
		d = {}
		d.holder = CreateFrame("Frame", nil, bar)
		d.holder:Hide()
		d.bg = d.holder:CreateTexture(nil, "BACKGROUND")
		d.bg:SetAllPoints()
		d.border = Style.Border(d.holder, "line", "BORDER")
		d.text = d.holder:CreateFontString(nil, "OVERLAY")
		if SystemFont_NamePlateCastBar then d.text:SetFontObject(SystemFont_NamePlateCastBar) end
		DressText(d.text)
		d.binding = C_DurationUtil.CreateDurationTextBinding()

		d.dress = CreateFrame("Frame", nil, bar)
		d.dress:Hide()
		d.iconFrame = CreateFrame("Frame", nil, d.dress)
		d.icon = d.iconFrame:CreateTexture(nil, "ARTWORK")
		d.icon:SetAllPoints()
		d.iconBorder = Style.Border(d.iconFrame, "line", "OVERLAY")
		d.iconBorder:SetRGBA(0, 0, 0, 1)
		-- Blizzard's interrupt shield, in the icon's place for a cast that cannot be interrupted (in the bar only).
		d.shield = d.iconFrame:CreateTexture(nil, "ARTWORK", nil, 1)
		d.shield:SetAtlas("nameplates-InterruptShield")
		d.shield:SetPoint("RIGHT", d.iconFrame, "RIGHT", 0, 0)
		d.shield:SetAlpha(0)
		-- The text lives in a clipping frame spanning the room it may use (LayoutDress): nothing of it can reach
		-- under the number or past the bar.
		d.clip = CreateFrame("Frame", nil, d.dress)
		d.clip:SetClipsChildren(true)
		d.label = d.clip:CreateFontString(nil, "OVERLAY") -- the spell name alone (no target), or Blizzard's "Interrupted"
		d.probe = d.clip:CreateFontString(nil, "OVERLAY") -- never seen: the spell name bounded to the cap, for IsTruncated
		d.probe:SetAlpha(0)
		-- Two versions of "spell » target" (see the line's layout above): the spell name at its own width, and the
		-- spell name capped.
		d.fit, d.capped = NewVersion(d), NewVersion(d)
		d.versions = { d.fit, d.capped }
		for _, text in ipairs(LabelTexts(d)) do
			text:SetJustifyH("LEFT")
			text:SetWordWrap(false)
		end
		AnchorLabels(d)
		-- A cooldown frame that draws nothing, fed the cast's duration: its OnCooldownDone says the cast's time ran
		-- out without Lua ever reading that (secret) time. It tells a channel that ran its course from one the caster
		-- dropped. On UIParent, outside the nameplate tree, so it is always shown and keeps ticking.
		local okClock, clock = pcall(CreateFrame, "Cooldown", nil, UIParent)
		if okClock and clock then
			clock:SetSize(1, 1)
			clock:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
			pcall(clock.SetDrawSwipe, clock, false)
			pcall(clock.SetDrawEdge, clock, false)
			pcall(clock.SetDrawBling, clock, false)
			pcall(clock.SetHideCountdownNumbers, clock, true)
			clock:SetScript("OnCooldownDone", function() M.TimeUp(d) end)
			d.clock = clock
		end
		displays[host] = d
	end
	d.bar = bar
	d.holder:SetParent(bar)
	d.dress:SetParent(bar)
	d.dress:SetAllPoints(bar)
	-- Above the cast bar. Its level is read defensively: values inside the nameplate tree can be secret.
	local ok, level = pcall(bar.GetFrameLevel, bar)
	level = ok and not issecretvalue(level) and level or 100
	d.holder:SetFrameLevel(level + 5)
	d.dress:SetFrameLevel(level + 4)
	return d
end

-- Blizzard's FadeOutAnim on a finished cast bar: 0.2 s delay + 0.3 s fade, then the bar hides. A little margin on top.
local FADE = 0.6
-- Its HoldFadeOutAnim on an interrupted or failed cast: 1.0 s hold + 0.3 s fade, then the bar hides.
local HOLD = 1.5

-- The timers a cast's end asks for, without a closure or a table per cast end (reference addons audit 2026-11-20, B4;
-- as d.refit above): handler(d, a, b) a `delay` later. Each display has one callback per handler and delay, made the
-- first time, and a queue of the values each call was asked with (the cast's run, a unit, a bar). Timers of one delay
-- fire in the order they were asked for, so each callback takes the oldest values: the same check on the same values
-- as the closure it replaces, also when a newer cast ends while an older one's timer still waits.
local function Later(d, delay, handler, a, b)
	local byHandler = d.later
	if not byHandler then
		byHandler = {}
		d.later = byHandler
	end
	local byDelay = byHandler[handler]
	if not byDelay then
		byDelay = {}
		byHandler[handler] = byDelay
	end
	local q = byDelay[delay]
	if not q then
		q = { head = 1, tail = 0, a = {}, b = {} }
		q.fn = function()
			local i = q.head
			if i > q.tail then return end
			local x, y = q.a[i], q.b[i]
			q.a[i], q.b[i] = nil, nil
			if i >= q.tail then q.head, q.tail = 1, 0 else q.head = i + 1 end
			handler(d, x, y)
		end
		byDelay[delay] = q
	end
	local tail = q.tail + 1
	q.tail = tail
	q.a[tail], q.b[tail] = a, b
	C_Timer.After(delay, q.fn)
end

-- info: optional { name, texture, target } for the dressing, see FillDress.
function M.Start(d, duration, isChannel, info)
	d.duration, d.isChannel, d.active, d.info = duration, isChannel, true, info
	d.run = (d.run or 0) + 1
	if not Layout(d) then
		d.active, d.duration, d.info = false, nil, nil
		Undress(d, true) -- Blizzard's bar shows this cast alone
		return false
	end
	FillDress(d, info)
	Bind(d)
	d.holder:Show()
	-- The evidence for how this cast ends starts empty (see "How a cast ended" below).
	d.ending, d.succeededAt, d.timeUp = nil, nil, false
	d.clockArmed = d.clock and pcall(d.clock.SetCooldownFromDurationObject, d.clock, duration, false) or false
	return true
end

-- The words the timer says when a cast ends and "endWord" is on (castbar end word v2, 2026-10-11):
--   * "Success" in green in the number's place: the cast went through (UNIT_SPELLCAST_SUCCEEDED), or a channel ran
--     its full time.
--   * "Canceled" in grey in the number's place: the cast stopped with neither a success nor an interrupt.
--   * "Interrupted <who>" in the line, over the spell name and target (the number's place empty): the line has the
--     room the long text needs. Without our line (Blizzard's spell name off) "Interrupted" goes in the number's place.
-- An end that cannot be told for sure gets no word, only the end value: a wrong word is worse than none.
local INTERRUPTED_WORD = INTERRUPTED or "Interrupted"
local INTERRUPTED_HEX = "ffff5a36" -- Blizzard's interrupted red, a little lighter so it reads on the red bar
local END_WORDS = {
	success = { text = "Success", color = { 0.35, 0.85, 0.35 } },
	canceled = { text = "Canceled", color = { 0.62, 0.62, 0.62 } },
	interrupted = { text = INTERRUPTED_WORD, color = { 1, 0.35, 0.21 } },
}

-- The word comes off once it has stayed its time, unless another cast has started since (run).
local function EndWordOff(d, run)
	if d.run == run and not d.active then
		d.text:SetText("")
		d.holder:Hide()
	end
end

-- hold: how long the word stays (the bar's fade, or its red hold after an interrupt).
local function ShowEndWord(d, word, hold)
	d.text:SetText(word.text)
	d.text:SetTextColor(word.color[1], word.color[2], word.color[3], 1)
	d.holder:Show()
	Later(d, hold or FADE, EndWordOff, d.run)
end

-- A name or class that may be secret: a secret one counts as there (Lua cannot look inside it), a plain one only
-- when it is a non-empty string.
local function Present(value)
	if type(value) == "nil" then return false end
	if issecretvalue(value) then return true end
	return type(value) == "string" and value ~= ""
end

-- The class colour as a hex string for a colour code, or nil. The class may be secret: it only goes into the call.
local function ClassHex(class)
	if not Present(class) or not (C_ClassColor and C_ClassColor.GetClassColor) then return nil end
	local ok, color = pcall(C_ClassColor.GetClassColor, class)
	if not ok or type(color) ~= "table" then return nil end
	local okHex, hex = pcall(color.GenerateHexColor, color)
	if okHex and Present(hex) then return hex end
end

-- Who interrupted, from the GUID the event names (plain, secret or nil): their name, and their class colour when
-- they are a player. Returns nil when nobody can be named.
local function Interrupter(guid)
	if not Present(guid) then return nil end
	local name, class
	if GetPlayerInfoByGUID then
		local ok, _, englishClass, _, _, _, playerName = pcall(GetPlayerInfoByGUID, guid)
		if ok and Present(playerName) then name, class = playerName, englishClass end
	end
	if not name and UnitNameFromGUID then
		local ok, unitName = pcall(UnitNameFromGUID, guid)
		if ok and Present(unitName) then name = unitName end
	end
	if not name then return nil end
	return name, ClassHex(class)
end

local function SayInterruptedBy(label, name, hex)
	if hex then
		label:SetFormattedText("|c%s%s|r |c%s%s|r", INTERRUPTED_HEX, INTERRUPTED_WORD, hex, name)
	else
		label:SetFormattedText("|c%s%s|r %s", INTERRUPTED_HEX, INTERRUPTED_WORD, name)
	end
end

-- Blizzard's own text on an interrupted or failed bar ("Interrupted: <who>" in the interrupter's class colour,
-- CastingBarMixin:GetInterruptText, or "Failed"), copied into our line. Read a frame after the event, because
-- Blizzard's bar may handle the same event after us; it may be secret, so it is only handed on to SetFormattedText.
local function CopyText(d, bar)
	local text = bar.Text:GetText()
	if type(text) ~= "nil" then d.label:SetFormattedText("%s", text) end
end
local function CopyBlizzardText(d)
	local bar = d.bar
	if not bar or bar:IsForbidden() or not bar.Text then return end
	pcall(CopyText, d, bar)
end

-- The timers M.Stop and M.Finish ask for (Later): each acts only while no other cast has started since (run).
local function CopyBlizzardTextLater(d, run)
	if d.run == run and not d.active then CopyBlizzardText(d) end
end
local function UndressLater(d, run)
	if d.run == run and not d.active then Undress(d, true) end
end
local function StopLater(d, run)
	if d.run == run then M.Stop(d) end
end

-- The end value with the cast's total (it may be secret: only handed on to SetFormattedText).
local function WriteTotal(d, format)
	local total = d.duration:GetTotalDuration()
	d.text:SetFormattedText(format, total, total)
end

-- reason: optional text (INTERRUPTED, FAILED) that replaces the one-line spell text, as Blizzard does with its own
-- spell name while the bar is held in red. fromBlizzard: a real cast, whose bar Blizzard wrote its interrupt text on
-- (test-mode bars carry their sample's name instead). guid: who interrupted, as the event named them (plain, secret
-- or nil). who: { name, hex } for a test-mode sample's interrupter.
function M.Stop(d, reason, fromBlizzard, guid, who)
	if not d.active then return end
	d.active, d.duration, d.info, d.ending = false, nil, nil, nil
	pcall(d.binding.SetEnabled, d.binding, false)
	d.text:SetText("")
	d.holder:Hide()
	if reason then
		local run = d.run
		local interrupted = reason == INTERRUPTED_WORD
		if OwnText() then
			-- The whole room: no target, no number.
			ClearLabels(d)
			local said = false
			if interrupted and db.endWord then
				local name, hex
				if who then name, hex = who.name, who.hex else name, hex = Interrupter(guid) end
				if name then
					said = pcall(SayInterruptedBy, d.label, name, hex)
				elseif not Present(guid) then
					-- Nobody named: Blizzard's bar says the bare word too (CastingBarMixin:GetInterruptText).
					d.label:SetFormattedText("|c%s%s|r", INTERRUPTED_HEX, INTERRUPTED_WORD)
					said = true
				end
			end
			if not said then
				d.label:SetText(reason)
				-- Blizzard's own "Interrupted: <who>", which its secure code could name, a frame later.
				if fromBlizzard then Later(d, 0, CopyBlizzardTextLater, run) end
			end
		elseif interrupted and db.endWord then
			ShowEndWord(d, END_WORDS.interrupted, HOLD)
		end
		-- Our word and icon stay through Blizzard's red hold, then come off with the bar.
		Later(d, HOLD, UndressLater, run)
	else
		-- The bar has faded out, the plate is gone, or a new cast takes over and dresses again in the same frame.
		Undress(d, true)
	end
end

-- The cast is over and its bar fades out. The box stays up with the end value and fades with the bar (it is the
-- bar's child); once the bar is gone the display is shut down for real. outcome: "success", "canceled", or nil
-- when the end is not known for sure (the end value then, never a word).
function M.Finish(d, outcome)
	if not d.active then return end
	d.ending = nil
	pcall(d.binding.SetEnabled, d.binding, false)
	local word = db.endWord and END_WORDS[outcome]
	if word and outcome ~= "interrupted" then
		ShowEndWord(d, word)
		Later(d, FADE, StopLater, d.run)
		return
	end
	local format, needsTotal = EndText(d)
	if needsTotal then
		if not pcall(WriteTotal, d, format) then d.text:SetText("") end
	else
		d.text:SetText(format)
	end
	local color = db.lowColorEnabled and db.lowColor or db.textColor
	d.text:SetTextColor(color[1], color[2], color[3], 1)

	Later(d, FADE, StopLater, d.run)
end

--------------------------------------------------------------------------------
-- Real casts
--------------------------------------------------------------------------------

function M.GetCastBar(plate)
	local unitFrame = plate.UnitFrame
	local container = unitFrame and unitFrame.CastBarsContainer
	local bar = (container and container.castBar) or (unitFrame and unitFrame.castBar)
	if bar and not bar:IsForbidden() then return bar end
end

local function WantsUnit(unit)
	if db.showOn == "all" then return true end
	local attackable = UnitCanAttack("player", unit)
	if issecretvalue(attackable) then return db.showOn == "enemies" end
	if db.showOn == "enemies" then return attackable end
	return not attackable
end

-- The cast is gone at once (the plate left, a new cast takes over, the timer was turned off): no word.
local function StopUnit(unit)
	local d = unitDisplay[unit]
	if not d then return end
	unitDisplay[unit] = nil
	M.Stop(d)
	ns.TestMode.OnRealCast(d.host, false)
end

--------------------------------------------------------------------------------
-- How a cast ended
--------------------------------------------------------------------------------

-- Until 0.87.32 the first end event decided the word: every STOP said "Done", and the display was gone before an
-- INTERRUPTED or FAILED that came after the STOP could say otherwise; a cast the caster dropped (STOP alone) said
-- "Done" too. Now each end event is evidence, collected over the frame the cast ended in (they come in either order
-- within it) and decided a frame later:
--   * UNIT_SPELLCAST_INTERRUPTED, or a CHANNEL_STOP that names an interrupter: interrupted. Decided at once.
--   * UNIT_SPELLCAST_SUCCEEDED in the same moment as the STOP: success. (A channel's SUCCEEDED comes at its start,
--     so a channel succeeds when its time ran out: the display's hidden cooldown clock finished.)
--   * UNIT_SPELLCAST_FAILED / FAILED_QUIET, or a STOP with neither of the above before its time ran out: canceled.
--   * Anything else (the clock could not be set, or the time ran out without a SUCCEEDED): not known, no word.
-- A plain STOP waits up to END_WINDOW for a late SUCCEEDED or the clock (which may finish a moment after the server's
-- STOP) before it settles on "canceled".
local END_WINDOW = 0.25

-- The bar's fill in the "interrupted" colour (Appearance), and once more a frame later: Appearance paints the fill
-- itself a frame after the same events.
local function PaintInterruptedLater(d, run, bar)
	local A = ns.NameplateAppearance
	if d.run == run and A then pcall(A.OnCastInterrupted, bar) end
end
local function PaintInterrupted(d)
	local A, bar = ns.NameplateAppearance, d.bar
	if not (A and A.OnCastInterrupted and bar) then return end
	pcall(A.OnCastInterrupted, bar)
	Later(d, 0, PaintInterruptedLater, d.run, bar)
end

local function Conclude(unit, d, e)
	if unitDisplay[unit] == d then unitDisplay[unit] = nil end
	d.ending = nil
	local outcome
	if e.interrupted then
		outcome = "interrupted"
	elseif e.failed then
		outcome = "canceled"
	elseif e.channel then
		if e.clockArmed then outcome = e.timeUp and "success" or "canceled" end
	elseif e.succeeded then
		outcome = "success"
	elseif e.clockArmed and not e.timeUp then
		outcome = "canceled"
	end
	if outcome == "interrupted" or e.failed then PaintInterrupted(d) end
	if outcome == "interrupted" then
		M.Stop(d, INTERRUPTED_WORD, true, e.by)
	elseif e.failed and not db.endWord then
		M.Stop(d, FAILED or "Failed", true) -- Blizzard's own "Failed" in our line, as before the end words
	else
		M.Finish(d, outcome)
	end
	ns.TestMode.OnRealCast(d.host, false)
end

-- serial: which cast end this look is for (d.endSerial when it was asked). The evidence table is the display's own,
-- used again for every end (B4, Later above), so an older end's look is told from the current one by its serial.
local function Settle(d, unit, serial)
	local e = d.ending
	if not e or d.endSerial ~= serial or not d.active then return end
	local sure = e.interrupted or e.failed or (e.channel and e.timeUp) or (not e.channel and e.succeeded)
	if sure or e.waited then
		Conclude(unit, d, e)
		return
	end
	e.waited = true
	Later(d, END_WINDOW, Settle, unit, serial)
end

-- The evidence for the cast that just ended; the first end event opens it and freezes the number.
local function BeginEnd(unit, d)
	local e = d.ending
	if e then return e end
	pcall(d.binding.SetEnabled, d.binding, false)
	local succeededAt = d.succeededAt
	e = d.evidence
	if not e then
		e = {}
		d.evidence = e
	end
	e.channel, e.clockArmed, e.timeUp = d.isChannel, d.clockArmed, d.timeUp
	e.succeeded = not d.isChannel and succeededAt ~= nil and GetTime() - succeededAt <= END_WINDOW
	e.interrupted, e.by, e.failed, e.waited = nil, nil, nil, nil
	d.endSerial = (d.endSerial or 0) + 1
	d.ending = e
	Later(d, 0, Settle, unit, d.endSerial)
	return e
end

-- The display's hidden clock finished: the cast's time ran out.
function M.TimeUp(d)
	d.timeUp = true
	if d.ending then d.ending.timeUp = true end
end

local function EndEvent(unit, event, interruptedBy)
	local d = unitDisplay[unit]
	if not d or not d.active then return end
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if d.isChannel then return end -- a channel's SUCCEEDED comes when it starts
		if d.ending then d.ending.succeeded = true else d.succeededAt = GetTime() end
		return
	end
	local e
	if event == "UNIT_SPELLCAST_STOP" then
		if d.isChannel then return end -- an instant cast's STOP can arrive mid-channel
		e = BeginEnd(unit, d)
	elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		if not d.isChannel then return end
		e = BeginEnd(unit, d)
		-- A channel has no INTERRUPTED event; its STOP names the interrupter instead (possibly as a secret value).
		if type(interruptedBy) ~= "nil" then e.interrupted, e.by = true, interruptedBy end
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
		e = BeginEnd(unit, d)
		e.interrupted = true
		if type(interruptedBy) ~= "nil" then e.by = interruptedBy end
	else -- UNIT_SPELLCAST_FAILED, UNIT_SPELLCAST_FAILED_QUIET
		if d.isChannel and not d.ending then return end -- an instant cast tried mid-channel
		e = BeginEnd(unit, d)
		e.failed = true
	end
	-- An interrupt is the whole story: said at once, while Blizzard's bar turns red.
	if e.interrupted then Conclude(unit, d, e) end
end

-- Spell name, icon and cast target for the dressing. Every value may be secret: nothing here is compared or read,
-- except "is there a target at all", which type() answers for a secret too.
local function CastInfo(unit, isChannel, out)
	local name, _, texture, notInterruptible
	if isChannel then
		name, _, texture, _, _, _, notInterruptible = UnitChannelInfo(unit)
	else
		name, _, texture, _, _, _, _, notInterruptible = UnitCastingInfo(unit)
	end
	local target, class, isYou, isPet
	if UnitSpellTargetName then
		local show = true
		if UnitShouldDisplaySpellTargetName then show = UnitShouldDisplaySpellTargetName(unit) end
		if issecretvalue(show) or show then
			target = UnitSpellTargetName(unit)
			if UnitSpellTargetClass then class = UnitSpellTargetClass(unit) end
			if PlayerIsSpellTarget then isYou = PlayerIsSpellTarget(unit) end
			-- Your own pet as the target: its name in green. Asked only while you have a pet; any failure reads as "not
			-- the pet" (the name then shows in its class colour).
			local hasPet = UnitExists("pet")
			if UnitIsSpellTarget and not issecretvalue(hasPet) and hasPet then
				local okPet, onPet = pcall(UnitIsSpellTarget, unit, "pet")
				if okPet then isPet = onPet end
			end
		end
	end
	out.name, out.texture, out.target, out.class = name, texture, target, class
	out.isYou, out.isPet, out.notInterruptible = isYou, isPet, notInterruptible
	return out
end

-- Every cast the timer does not run on gets Blizzard's bar alone: its own pieces visible again, and nothing of
-- ours left from an earlier cast (plates are recycled, so that may have been another unit's).
local function Alone(plate, bar)
	local old = displays[plate]
	if old and old.bar == bar then
		Undress(old, true)
	elseif dressed[bar] then
		ShowBlizzardPieces(bar, true, true, true)
	end
end

-- Blizzard pools the nameplates' unit frames (Blizzard_NamePlates.lua:158-181, last released first handed out): a plate
-- may get the cast bar another plate had a moment ago, with that plate's display still on it - its end word showing,
-- its hold or fade timer pending, which would make Blizzard's spell and target names visible again under this plate's
-- line (SpookieProbe cast line recorder; the user's "Mana Burn" in two fonts, 2026-11-15). That display lets go of the
-- bar first: hidden and emptied, its timers spent (a newer run), and it never touches the bar again.
local function LetGo(plate, bar)
	for host, d in pairs(displays) do
		if host ~= plate and d.bar == bar then
			for unit, shown in pairs(unitDisplay) do
				if shown == d then unitDisplay[unit] = nil end
			end
			d.run = (d.run or 0) + 1
			d.active, d.duration, d.info, d.ending = false, nil, nil, nil
			pcall(d.binding.SetEnabled, d.binding, false)
			d.text:SetText("")
			d.holder:Hide()
			Undress(d, false)
			d.bar = nil
		end
	end
end

local function StartUnit(unit)
	StopUnit(unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate or plate:IsForbidden() then return end
	local bar = M.GetCastBar(plate)
	if not bar then return end
	LetGo(plate, bar)
	if not db.enabled or not WantsUnit(unit) then
		Alone(plate, bar)
		return
	end

	local isChannel = false
	local duration = UnitCastingDuration(unit)
	if type(duration) == "nil" then
		duration = UnitChannelDuration(unit)
		isChannel = true
	end
	if type(duration) == "nil" then
		Alone(plate, bar)
		return
	end
	-- A bar the game will not let us anchor to ("SetPoint would result in anchor family connection", seen live
	-- 2026-09-22) makes Layout fail below; that cast then gets Blizzard's bar alone. No guessing up front: a check on
	-- C_Secrets.ShouldUnitSpellCastingBeSecret (0.9.5) kept the timer off every cast inside an instance.

	local d = M.GetDisplay(plate, bar)
	d.host = plate
	unitDisplay[unit] = d
	ns.TestMode.OnRealCast(plate, true)
	d.castInfo = d.castInfo or {} -- one table per display, filled again on every cast (audit M2)
	local okInfo, info = pcall(CastInfo, unit, isChannel, d.castInfo)
	if not M.Start(d, duration, isChannel, okInfo and info or nil) then
		unitDisplay[unit] = nil
		ns.TestMode.OnRealCast(plate, false)
		return
	end
	if okInfo and ns.NameplateAppearance then pcall(ns.NameplateAppearance.OnCastStart, bar, info.notInterruptible) end
end

-- Read-only, for SpookieProbe's cast line recorder (CastLine.lua): what the timer holds for one cast bar, never a spell,
-- target or time. Returns: lines (displays on this bar whose line is shown), displays (displays on this bar), and for the
-- display showing a line (an active one first; else the first found): its cast count (run), active, whether its end is
-- being decided, whether the bar's own pieces are marked invisible (dressed), whether its plate still holds this bar,
-- and how many unit tokens point at it.
function SpookieUI_CastLineState(bar)
	if type(bar) ~= "table" then return 0, 0 end
	local lines, count, pick, pickHost, pickLine = 0, 0, nil, nil, false
	for host, d in pairs(displays) do
		if d.bar == bar then
			count = count + 1
			local line = d.dress:IsShown() and d.clip:IsShown() and true or false
			if line then lines = lines + 1 end
			if not pick or (line and not pickLine) or (line and d.active and not pick.active) then
				pick, pickHost, pickLine = d, host, line
			end
		end
	end
	if not pick then return 0, 0 end
	local okOwner, held = pcall(M.GetCastBar, pickHost)
	local units = 0
	for _, d in pairs(unitDisplay) do if d == pick then units = units + 1 end end
	return lines, count, pick.run or 0, pick.active and true or false, pick.ending and true or false,
		dressed[bar] and true or false, okOwner and held == bar or false, units
end

-- A plate handed out (the unit may already be mid-cast) and taken back come from the plate bus (PlateBus.lua, Task 9),
-- not from these sets.
local START = {
	UNIT_SPELLCAST_START = true,
	UNIT_SPELLCAST_CHANNEL_START = true,
}
-- The cast ended, or says how it ended: evidence for the end word (see "How a cast ended" above).
local ENDS = {
	UNIT_SPELLCAST_STOP = true,
	UNIT_SPELLCAST_CHANNEL_STOP = true,
	UNIT_SPELLCAST_SUCCEEDED = true,
	UNIT_SPELLCAST_INTERRUPTED = true,
	UNIT_SPELLCAST_FAILED = true,
	UNIT_SPELLCAST_FAILED_QUIET = true,
}
-- The cast turned (un)interruptible mid-way: our in-bar icon swaps icon and shield as Blizzard's does.
local SHIELD = {
	UNIT_SPELLCAST_INTERRUPTIBLE = false,
	UNIT_SPELLCAST_NOT_INTERRUPTIBLE = true,
}

local function ShieldUnit(unit, event)
	local d = unitDisplay[unit]
	if not d or not d.info then return end
	d.info.notInterruptible = SHIELD[event]
	local placement, ourIcon = IconLayout(d)
	if ourIcon and placement == "bar" then ShowShield(d, SHIELD[event]) end
end

-- Blizzard's cast bar flags (spell name, icon, target) and the nameplate size are cvars: a change lays the displays
-- out again on their next cast. Registered while the timer is on (turning it on lays every display out again).
local cvarWatch = CreateFrame("Frame")
cvarWatch:SetScript("OnEvent", M.LayoutChanged)

local reportedError = false
local function Handle(handler, unit, event, interruptedBy)
	local ok, err = pcall(handler, unit, event, interruptedBy)
	if not ok then ns.HandleError(err) end -- each distinct error to BugGrabber once (Core.lua)
	if not ok and not reportedError then
		reportedError = true
		ns.Print("cast timer error (shown once): " .. tostring(err))
	end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, unit, _, _, interruptedBy)
	-- The same cast also fires for "target" and other tokens; the nameplate token is the one that owns a plate.
	if type(unit) ~= "string" or not unit:find("^nameplate") then return end
	Handle(SHIELD[event] ~= nil and ShieldUnit or START[event] and StartUnit or EndEvent, unit, event, interruptedBy)
end)

-- New plates and the timer gone at once with its plate: the plate bus, while the timer is on.
ns.PlateBus.Add(MODULE_ID, {
	order = 30,
	Active = function() return M.ready and db and db.enabled and true or false end,
	Added = function(_, unit) Handle(StartUnit, unit, "NAME_PLATE_UNIT_ADDED") end,
	Removed = function(_, unit) Handle(StopUnit, unit, "NAME_PLATE_UNIT_REMOVED") end,
})

local function SetEventsRegistered(registered)
	events:UnregisterAllEvents()
	cvarWatch:UnregisterAllEvents()
	ns.PlateBus.Update()
	if not registered then return end
	cvarWatch:RegisterEvent("CVAR_UPDATE")
	for _, set in ipairs({ START, ENDS, SHIELD }) do
		for event in pairs(set) do pcall(events.RegisterEvent, events, event) end
	end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	-- The formatters, colour curve and measuring text are built only while the timer is on (turning it on builds them).
	if db.enabled then Rebuild() end
	M.LayoutChanged() -- every display lays itself out and binds its format again
	SetEventsRegistered(db.enabled)
	if not db.enabled then
		for unit in pairs(unitDisplay) do StopUnit(unit) end
		for bar in pairs(dressed) do ShowBlizzardPieces(bar, true, true, true) end
	else
		for _, d in pairs(displays) do
			if d.active then
				Layout(d)
				FillDress(d, d.info)
				Bind(d)
			end
		end
	end
	ns.TestMode.OnSettingsChanged()
	if ns.NameplateAppearance and ns.NameplateAppearance.RefreshPreviews then ns.NameplateAppearance.RefreshPreviews() end
end

local function HasEngineSupport()
	return C_DurationUtil and C_DurationUtil.CreateDurationTextBinding
		and C_StringUtil and C_StringUtil.CreateNumericRuleFormatter
		and C_CurveUtil and C_CurveUtil.CreateColorCurve
		and UnitCastingDuration and UnitChannelDuration
end

-- The looks most people want. A style writes only these keys (the box width included: a style must look as its
-- preview does); format, colour and the Text tab's font, size and edge are left alone. Every style has the one-line
-- "spell » target" text inside the bar (castbar v3).
-- "boxed" equals the defaults below.
M.styles = {
	boxed  = { position = "outside_right", boxEnabled = true,  boxWidth = TEXT_AREA, align = "CENTER", offsetX = 2, offsetY = 0, iconPlacement = "bar" },
	-- The number right-aligned in a 20-unit column at the bar's right end (4 from the end); the line stops 4 before it.
	inline = { position = "inside_right",  boxEnabled = false, boxWidth = TEXT_AREA, align = "RIGHT", offsetX = 0, offsetY = 0, iconPlacement = "bar" },
	-- Inline, plus a plate-high icon left of the nameplate. Blizzard's own icon is made invisible for it.
	icon   = { position = "inside_right",  boxEnabled = false, boxWidth = TEXT_AREA, align = "RIGHT", offsetX = 0, offsetY = 0, iconPlacement = "left" },
}
M.styleOrder = { "boxed", "inline", "icon" }

function M.ApplyStyle(key)
	local settings = ns.GetDB(MODULE_ID)
	for option, value in pairs(M.styles[key]) do settings[option] = value end
	settings.styleChosen = true
	ns.RefreshModule(MODULE_ID)
end

-- The style the saved settings amount to, or nil when they have been tuned by hand. Derived, never stored.
function M.CurrentStyle()
	local settings = ns.GetDB(MODULE_ID)
	for key, style in pairs(M.styles) do
		local same = true
		for option, value in pairs(style) do
			if settings[option] ~= value then same = false break end
		end
		if same then return key end
	end
end

M.defaults = {
	enabled = true,
	styleChosen = false, -- the style chooser greets the Cast bar page until a style is picked or skipped
	showOn = "all",
	testModeStays = false,
	decimals = 1,
	thresholdEnabled = true,
	thresholdSeconds = 1,
	rounding = "up",
	showTotal = false,
	separator = " / ",
	suffix = false,
	channelsCountUp = false,
	textColor = { 1, 1, 1 },
	lowColorEnabled = true,
	lowColorSeconds = 2,
	lowColor = { 1, 0.25, 0.2 },
	lowColorGradual = true,
	-- The Text tab: one font for spell name, target and number. Blizzard's own cast bar text: Friz Quadrata 10 with
	-- its thin outline. textEdge: "outline", "shadow" or "none".
	textFont = Style.GAME_FONT,
	textSize = 10,
	textEdge = "outline",
	align = "CENTER",
	boxEnabled = true,
	boxColor = { 0, 0, 0 },
	boxOpacity = 60,
	boxWidth = TEXT_AREA,
	boxMatchHeight = true,
	scaleWithPlate = true,
	boxHeight = 14,
	boxBorder = true,
	boxBorderColor = { 0, 0, 0 },
	iconPlacement = "bar", -- the spell icon: "bar" (Blizzard's place), "left" (plate-high, left of the plate), "hidden"
	iconSize = 0, -- in the bar; 0 is Blizzard's own size (NamePlateSetupOptions.castIconWidth), which the slider shows
	iconOffsetX = 0, iconOffsetY = 0, -- any of the three set: our icon replaces Blizzard's in the bar
	castTexture = Style.BLIZZARD_TEXTURE, -- the bar's fill; applied by the plate hooks in Appearance.lua
	castColor = { 1, 0.78, 0.2 }, castDoneColor = { 0.35, 0.85, 0.35 },
	castInterruptedColor = { 0.9, 0.2, 0.2 }, castShieldColor = { 0.6, 0.6, 0.6 },
	position = "outside_right",
	offsetX = 2, -- clears the "you are the target" glow, which Blizzard draws a little outside the cast bar
	offsetY = 0,
	textInset = 4, -- room the number keeps from the bar's or box's end
	endWord = false, -- "Success" / "Canceled" in the number's place, "Interrupted <who>" in the line, when a cast ends
	castBackgroundTexture = Style.BLIZZARD_TEXTURE, castBackground = { 1, 1, 1 }, castBackgroundOpacity = 100, -- the bar's background: Blizzard's atlas or a texture of ours, tinted; white at 100 is Blizzard's
}

-- Keys the Text tab replaced (castbar v3): the spell name's and the number's own font sets, the one-line switch and
-- its separator, the number's size link and sideways nudge.
local RETIRED = {
	"spellFont", "spellSize", "spellOutline", "spellSharp", "spellShadow", "spellShadowOffset",
	"font", "fontSize", "outline", "sharp", "shadow", "shadowOffset", "matchSpellSize", "textNudge",
	"mergedText", "targetSeparator",
}

-- castbar v3: the spell name's settings become the Text tab's (the line is mostly spell name). Any outline (Default
-- was Blizzard's own, Thin, Thick) is Outline; no outline with a shadow is Shadow; no outline and no shadow is None.
-- Every read is guarded: old saved data may hold anything (a boolean outline from before 0.14, a missing key).
local function MigrateText(settings)
	local font = settings.spellFont
	if type(font) == "string" and font ~= "" and font ~= Style.BLIZZARD_TEXTURE then
		settings.textFont = font
	else
		settings.textFont = Style.GAME_FONT
	end
	local size = tonumber(settings.spellSize)
	settings.textSize = size and size >= 6 and size <= 20 and size or 10
	local outline = settings.spellOutline
	if outline == "none" or outline == false then
		settings.textEdge = settings.spellShadow == false and "none" or "shadow" -- the shadow was on by default
	else
		settings.textEdge = "outline"
	end
	-- An untouched Inline or Big icon look gets the number's new place: right-aligned in its column.
	if settings.position == "inside_right" and not settings.boxEnabled and settings.align == "CENTER" then settings.align = "RIGHT" end
	if settings.textInset == 3 then settings.textInset = 4 end -- the default until castbar v3
	for _, key in ipairs(RETIRED) do settings[key] = nil end
end

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Cast bar",
	neutral = { enabled = false },
	defaults = M.defaults,
	OnEnable = function(settings)
		db = settings
		if not HasEngineSupport() then
			db = nil
			ns.Print("cast timer is off: this client lacks the duration text API it is built on.")
			return
		end
		M.ready = true
		-- The carry-overs below run once per saved setup: before 0.18.6 they ran at every login and undid choices the
		-- page offers - quality sweep 2026-09-28.
		local step = tonumber(settings.migrated) or 0
		if step < 1 then
			-- Inline and Big icon were right-aligned at offset -4 until 0.4.6; their number now sits in its column at 0.
			if settings.position == "inside_right" and settings.offsetX == -4 and not settings.boxEnabled then settings.offsetX = 0 end
		end
		if step < 2 then
			-- 0.20: the "Large icon left of the nameplate" check became Spell icon > Placement.
			if settings.bigIcon then settings.iconPlacement = "left" end
			settings.bigIcon = nil
		end
		if step < 3 then MigrateText(settings) end
		settings.migrated = math.max(step, 3)
		Refresh(settings)
	end,
	Refresh = function(settings)
		if M.ready then Refresh(settings) end
		-- The cast look (texture, colours, background) is set here and drawn by Appearance.lua, whose cast events follow
		-- it (with or without the timer's engine support).
		local A = ns.NameplateAppearance
		if A and A.UpdateEvents then A.UpdateEvents() end
	end,
})
