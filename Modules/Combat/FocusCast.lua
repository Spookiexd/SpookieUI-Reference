-- Combat > Focus cast bar (wave 2, docs/mockups/wave2.html "Focus, GCD, ring" and the Focus cast bar page): your
-- focus's casts on Blizzard's own cast bar art (CastingBarFrameBaseTemplate's atlases: textbox, background, fill,
-- frame, pip, shield), 208 x 11 under your character in the player cast bar's column. Our colours answer one question
-- only - can I kick it now: the fill is Blizzard's desaturated and tinted Ready (green) or On cooldown (burnt orange),
-- with a tick where your interrupt comes back. Not interruptible and Interrupted look exactly like Blizzard's.
--
-- Nothing here reads a secret (rulebook section 6; enemy cast data is always secret, rulebook 13 /probe cast):
--   * The fill runs on the engine: StatusBar:SetTimerDuration(UnitCastingDuration("focus")), a channel with
--     RemainingTime (it drains right to left, as Blizzard's does). The time left is a duration text binding.
--   * "Not interruptible" (a secret boolean) goes straight into SetAlphaFromBoolean on the uninterruptible fill, the
--     shield, the icon and the tick.
--   * The kick's state is a game-decided boolean: C_Spell.GetSpellCooldownDuration(spell, ignoreGCD):IsZero(), passed
--     to Texture:SetVertexColorFromBoolean (SecretArguments AllowedWhenTainted). It is asked again on
--     SPELL_UPDATE_COOLDOWN, when a hidden Cooldown frame fed the same duration object finishes (OnCooldownDone), and
--     when the cooldown's end is a plain number, by a timer: the colour flips the moment the kick is back.
--   * The tick: a second, invisible StatusBar whose range is the cast's start and end time and whose value is the
--     kick's end time (SetMinMaxValues / SetValue take secrets, AllowedWhenTainted); the tick is anchored to the edge
--     of that bar's fill, so the engine places it. A kick that comes back after the cast ends pins it to the end.
-- Facts (Blizzard's source for client 1.60.1): CastingBarFrame.lua (atlases, INTERRUPTED / FAILED, HoldFadeOutAnim =
-- 1.0 s hold + 0.3 s fade, FadeOutAnim = 0.2 s + 0.3 s), Mainline/CastingBarFrame.xml (layout), SpellDocumentation
-- (GetSpellCooldownDuration), LuaDurationObjectAPI (IsZero, GetStartTime, GetEndTime), SimpleStatusBarAPI.
local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "focusCast"
local Guard = ns.Guard("focus cast bar")
local issecret = issecretvalue or function() return false end

local db
-- Lazy start (Core.lua def.Start): db is nil until the bar was on. The options preview, the page's interrupt list and
-- the self-test's stand-in draw before that, with the saved settings.
local function Settings() return db or (SpookieUIDB and ns.GetDB(MODULE_ID)) end
local unlocked, testing = false, false
local shared = false -- the one move mode shows its sample (UI/MoveMode.lua)
local hud, mover, previewBar, previewLabel
local kickSpell -- what the bar watches for this character (a spell id), or nil
local standInTicker

local HEIGHT = 11
local DEFAULT_Y = -114 -- the mockup: the bar's top 492 under the screen's top at 768 high, centred
local FILL = {
	std = "ui-castingbar-filling-standard", chan = "ui-castingbar-filling-channel",
	full = "ui-castingbar-full-standard", fullChan = "ui-castingbar-full-channel",
	unint = "ui-castingbar-uninterruptable", intr = "ui-castingbar-interrupted",
}
local OUTLINES = Style.OUTLINES -- Default, None, Thin, Thick: every outline setting offers the same four (UI/Style.lua)

-- Interrupts per class, first known wins ("Auto"). Rank 1 ids; the rank this character has is found by name.
local INTERRUPTS = {
	ROGUE = { 1766 },           -- Kick
	WARRIOR = { 6552, 72 },     -- Pummel, Shield Bash
	SHAMAN = { 8042 },          -- Earth Shock
	MAGE = { 2139 },            -- Counterspell
	WARLOCK = { 19244 },        -- Spell Lock (the felhunter's)
}
-- Other spells a player may watch instead (stuns, silences), when known.
local OTHER_SPELLS = {
	ROGUE = { 1776, 408 },      -- Gouge, Kidney Shot
	WARRIOR = { 12809 },        -- Concussion Blow
	PALADIN = { 853 },          -- Hammer of Justice
	PRIEST = { 15487 },         -- Silence
	DRUID = { 5211, 16979 },    -- Bash, Feral Charge
	WARLOCK = { 6789 },         -- Death Coil
}
local PET_SPELLS = { [19244] = true }

local Plain = ns.Plain

local function PlayerClass()
	local _, class = UnitClass("player")
	return Plain(class, "string")
end

-- The spell id this character has for a list entry (the rank it knows), or nil.
local function Known(id)
	if PET_SPELLS[id] then
		local ok, known = pcall(IsSpellKnown, id, true)
		return (ok and known == true) and id or nil
	end
	local okPlayer, isPlayer = pcall(IsPlayerSpell, id)
	if okPlayer and isPlayer == true then return id end
	local okInfo, info = pcall(C_Spell.GetSpellInfo, id)
	local name = okInfo and type(info) == "table" and Plain(info.name, "string")
	if not name then return nil end
	local okName, byName = pcall(C_Spell.GetSpellInfo, name)
	local other = okName and type(byName) == "table" and Plain(byName.spellID, "number")
	if other then
		local okKnown, known = pcall(IsPlayerSpell, other)
		if okKnown and known == true then return other end
	end
	return nil
end

local function SpellName(id)
	local ok, info = pcall(C_Spell.GetSpellInfo, id)
	return ok and type(info) == "table" and Plain(info.name, "string") or ("Spell " .. tostring(id))
end

-- The spell the bar watches: the chosen one when this character knows it, else the class's own interrupt.
local function ResolveKick(settings)
	settings = settings or Settings()
	if not settings or settings.interrupt == "none" then return nil end
	if type(settings.interrupt) == "number" then
		local chosen = Known(settings.interrupt)
		if chosen then return chosen end
	end
	for _, id in ipairs(INTERRUPTS[PlayerClass() or ""] or {}) do
		local known = Known(id)
		if known then return known end
	end
	return nil
end

local function HasCandidates()
	local class = PlayerClass() or ""
	if INTERRUPTS[class] then return true end
	for _, id in ipairs(OTHER_SPELLS[class] or {}) do if Known(id) then return true end end
	return false
end

local function InterruptChoices()
	local class = PlayerClass() or ""
	-- A class with nothing to pick (a hunter): the select reads "None", one choice.
	if not HasCandidates() then
		local settings = Settings()
		return { { value = (settings and settings.interrupt == "none") and "none" or "auto", label = "None" } }
	end
	local auto = "Class interrupt"
	for _, id in ipairs(INTERRUPTS[class] or {}) do
		if Known(id) then auto = SpellName(id) break end
	end
	local list = { { value = "auto", label = auto } }
	for _, group in ipairs({ INTERRUPTS[class] or {}, OTHER_SPELLS[class] or {} }) do
		for _, id in ipairs(group) do
			if Known(id) then list[#list + 1] = { value = id, label = SpellName(id) } end
		end
	end
	list[#list + 1] = { value = "none", label = "None" }
	return list
end

local function InterruptNote()
	if HasCandidates() then
		local settings = Settings()
		if ResolveKick() == nil and settings and settings.interrupt ~= "none" then return "Not learned yet" end
		return nil
	end
	return "None for " .. (ns.CLASS_PLURAL[PlayerClass() or ""] or "this class")
end

--------------------------------------------------------------------------------
-- One bar (the HUD and the options preview are both made here)
--------------------------------------------------------------------------------

local function EngineTimers()
	return C_DurationUtil and C_DurationUtil.CreateDuration and C_DurationUtil.CreateDurationTextBinding
		and C_StringUtil and C_StringUtil.CreateNumericRuleFormatter and Enum.NumericRuleFormatRounding
		and Enum.StatusBarTimerDirection and Enum.StatusBarInterpolation and true or false
end

local timeFormatter
local function TimeFormatter()
	if not timeFormatter then
		timeFormatter = C_StringUtil.CreateNumericRuleFormatter()
		timeFormatter:SetBreakpoints({ { threshold = 0, format = "%.1f", step = 0.1, rounding = Enum.NumericRuleFormatRounding.Up } })
	end
	return timeFormatter
end

local readyColor, cooldownColor
local function KickColors()
	local db = Settings()
	local r = db and db.readyColor or { 0.333, 0.847, 0.376 }
	local c = db and db.cooldownColor or { 0.910, 0.467, 0.227 }
	readyColor = readyColor or CreateColor(r[1], r[2], r[3], 1)
	cooldownColor = cooldownColor or CreateColor(c[1], c[2], c[3], 1)
	readyColor.r, readyColor.g, readyColor.b, readyColor.a = r[1], r[2], r[3], 1
	cooldownColor.r, cooldownColor.g, cooldownColor.b, cooldownColor.a = c[1], c[2], c[3], 1
	return readyColor, cooldownColor
end

local function SetAtlas(texture, atlas)
	if not (C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas)) then return false end
	texture:SetAtlas(atlas)
	return true
end

-- The fill's texture and what is anchored to it (the uninterruptible fill, the pip). SetStatusBarTexture may hand
-- back another texture object: everything is anchored again after each change.
local function SetFill(b, atlas)
	b:SetStatusBarTexture(atlas)
	local fill = b:GetStatusBarTexture()
	fill:SetDrawLayer("ARTWORK", 0)
	b.unint:ClearAllPoints()
	b.unint:SetAllPoints(fill)
	b.spark:ClearAllPoints()
	b.spark:SetPoint("CENTER", fill, "RIGHT", 0, 0)
	return fill
end

local function NewBar(parent)
	local b = CreateFrame("StatusBar", nil, parent)
	b:SetSize(208, HEIGHT)
	b:SetMinMaxValues(0, 1)
	b:SetValue(0)

	b.textBorder = b:CreateTexture(nil, "BACKGROUND", nil, 0)
	b.textBorder:SetPoint("TOPLEFT", 0, 0)
	b.textBorder:SetPoint("BOTTOMRIGHT", 0, -12)
	if not SetAtlas(b.textBorder, "ui-castingbar-textbox") then b.textBorder:SetColorTexture(0.03, 0.03, 0.02, 0.72) end
	b.background = b:CreateTexture(nil, "BACKGROUND", nil, 2)
	b.background:SetPoint("TOPLEFT", -1, 1)
	b.background:SetPoint("BOTTOMRIGHT", 1, -1)
	if not SetAtlas(b.background, "ui-castingbar-background") then b.background:SetColorTexture(0.08, 0.07, 0.06, 1) end

	b.unint = b:CreateTexture(nil, "ARTWORK", nil, 1)
	if not SetAtlas(b.unint, FILL.unint) then b.unint:SetColorTexture(0.7, 0.7, 0.7, 1) end
	b.unint:SetAlpha(0)
	b.spark = b:CreateTexture(nil, "OVERLAY", nil, 2)
	b.spark:SetSize(6, 16)
	SetAtlas(b.spark, "ui-castingbar-pip")
	SetFill(b, FILL.std)

	b.border = b:CreateTexture(nil, "ARTWORK", nil, 4)
	b.border:SetPoint("TOPLEFT", -2, 2)
	b.border:SetPoint("BOTTOMRIGHT", 2, -2)
	SetAtlas(b.border, "ui-castingbar-frame")
	b.shield = b:CreateTexture(nil, "ARTWORK", nil, 5)
	b.shield:SetSize(29, 33)
	b.shield:SetPoint("TOPLEFT", -27, 4)
	SetAtlas(b.shield, "ui-castingbar-shield")
	b.shield:SetAlpha(0)
	-- The icon with a 1-unit black edge, 5 left of the bar (Blizzard's place).
	b.iconEdge = b:CreateTexture(nil, "ARTWORK", nil, 2)
	b.iconEdge:SetColorTexture(0, 0, 0, 1)
	b.iconEdge:SetSize(18, 18)
	b.iconEdge:SetPoint("RIGHT", b, "LEFT", -4, 0)
	b.icon = b:CreateTexture(nil, "ARTWORK", nil, 3)
	b.icon:SetSize(16, 16)
	b.icon:SetPoint("CENTER", b.iconEdge, "CENTER")
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

	b.text = b:CreateFontString(nil, "OVERLAY")
	b.text:SetFont(Style.GAME_FONT, 10, "")
	b.text:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 24, -1)
	b.text:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", -24, -1)
	b.text:SetHeight(11)
	b.text:SetJustifyH("CENTER")
	b.text:SetWordWrap(false)
	b.time = b:CreateFontString(nil, "OVERLAY")
	b.time:SetFont(Style.GAME_FONT, 10, "")
	b.time:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", -4, -1)
	b.time:SetHeight(11)
	b.time:SetJustifyH("RIGHT")

	-- The tick: placed by the engine at the edge of an invisible bar's fill (see the head of this file). Two frames:
	-- the outer one hides it for an uninterruptible cast, the inner one once the kick is ready.
	b.tickBar = CreateFrame("StatusBar", nil, b)
	b.tickBar:SetAllPoints(b)
	b.tickBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
	b.tickBar:SetStatusBarColor(0, 0, 0, 0)
	b.tickBar:SetMinMaxValues(0, 1)
	b.tickBar:SetValue(0)
	b.tickHolder = CreateFrame("Frame", nil, b)
	b.tickHolder:SetAllPoints(b)
	b.tickHolder:SetFrameLevel(b:GetFrameLevel() + 2)
	b.tickInner = CreateFrame("Frame", nil, b.tickHolder)
	b.tickInner:SetAllPoints(b)
	b.tickEdge = b.tickInner:CreateTexture(nil, "OVERLAY", nil, 0)
	b.tickEdge:SetColorTexture(0, 0, 0, 1)
	b.tickEdge:SetSize(4, 19)
	b.tick = b.tickInner:CreateTexture(nil, "OVERLAY", nil, 1)
	b.tick:SetColorTexture(1, 1, 1, 1)
	b.tick:SetSize(2, 17)
	b.tick:SetPoint("CENTER", b.tickEdge, "CENTER")
	b.tickHolder:Hide()

	-- A cooldown frame that draws nothing: its OnCooldownDone tells us the kick is back (no Lua reads the time).
	b.kickCD = CreateFrame("Cooldown", nil, b)
	b.kickCD:SetSize(1, 1)
	b.kickCD:SetPoint("CENTER")
	pcall(b.kickCD.SetDrawSwipe, b.kickCD, false)
	pcall(b.kickCD.SetDrawEdge, b.kickCD, false)
	pcall(b.kickCD.SetDrawBling, b.kickCD, false)
	pcall(b.kickCD.SetHideCountdownNumbers, b.kickCD, true)

	-- Blizzard's two endings (CastingBarFrameTemplates.xml): FadeOutAnim and HoldFadeOutAnim.
	b.fadeOut = b:CreateAnimationGroup()
	local fade = b.fadeOut:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0)
	fade:SetDuration(0.3)
	fade:SetStartDelay(0.2)
	b.fadeOut:SetToFinalAlpha(true)
	b.holdFade = b:CreateAnimationGroup()
	local hold = b.holdFade:CreateAnimation("Alpha")
	hold:SetFromAlpha(1)
	hold:SetToAlpha(1)
	hold:SetDuration(1.0)
	hold:SetOrder(1)
	local out = b.holdFade:CreateAnimation("Alpha")
	out:SetFromAlpha(1)
	out:SetToAlpha(0)
	out:SetDuration(0.3)
	out:SetOrder(2)
	b.holdFade:SetToFinalAlpha(true)
	local function Ended() b.state = nil b:Hide() b:SetAlpha(1) end
	b.fadeOut:SetScript("OnFinished", Guard(Ended))
	b.holdFade:SetScript("OnFinished", Guard(Ended))

	if EngineTimers() then
		pcall(function()
			b.fullDur = C_DurationUtil.CreateDuration()
			local binding = C_DurationUtil.CreateDurationTextBinding()
			binding:SetFontString(b.time)
			binding:SetFormatter(TimeFormatter())
			binding:SetUpdateInterval(0.05)
			binding:SetZeroDurationText("")
			binding:SetExpiredText("")
			binding:SetEnabled(false)
			b.binding = binding
		end)
	end
	b:Hide()
	return b
end

-- Size, font, icon and time from the settings.
local function Configure(b)
	local db = Settings()
	if not (b and db) then return end
	b:SetWidth(db.width or 208)
	local flags = Style.Flags(db.fontOutline or "thin")
	for _, fs in ipairs({ b.text, b.time }) do
		if flags == nil then
			-- Default: the chosen font with the halo and shadow of Blizzard's cast bar text (the plate name's recipe)
			Style.ApplyDefaultOutline(fs, SystemFont_NamePlate, db.fontSize or 10, db.font)
			-- the font object brings its own colour and alignment: ours back on top
			fs:SetTextColor(1, 1, 1)
			fs:SetJustifyH(fs == b.time and "RIGHT" or "CENTER")
		else
			Style.SetFont(fs, db.font, db.fontSize or 10, flags)
			fs:SetShadowColor(0, 0, 0, flags == "" and 1 or 0)
			fs:SetShadowOffset(1, -1)
		end
	end
	b.showIcon = db.icon and true or false
	b.icon:SetShown(b.showIcon)
	b.iconEdge:SetShown(b.showIcon)
	b.time:SetShown(db.time and true or false)
end

local function StopAnims(b)
	b.fadeOut:Stop()
	b.holdFade:Stop()
	if b.holdTimer then b.holdTimer:Cancel() b.holdTimer = nil end
	b:SetAlpha(1)
end

-- The fill at full, the engine's timer released: a finished duration, as the swing timer parks its bars.
local function FullBar(b)
	if b.fullDur and pcall(b.fullDur.SetTimeFromStart, b.fullDur, GetTime() - 1, 1)
		and pcall(b.SetTimerDuration, b, b.fullDur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.ElapsedTime) then
		return
	end
	b:SetMinMaxValues(0, 1)
	b:SetValue(1)
end

-- The kick colour on the fill and the tick. ready: the game's boolean (maybe secret), never compared here.
local function PaintKick(b, hasKick, ready, cdDur)
	local fill = b:GetStatusBarTexture()
	b.hasKick = hasKick
	if not hasKick then
		fill:SetDesaturated(false)
		fill:SetVertexColor(1, 1, 1, 1)
		b.tickHolder:Hide()
		return
	end
	local good, late = KickColors()
	fill:SetDesaturated(true)
	if fill.SetVertexColorFromBoolean then
		fill:SetVertexColorFromBoolean(ready, good, late)
	else
		local color = C_CurveUtil.EvaluateColorFromBoolean(ready, good, late)
		fill:SetVertexColor(color:GetRGBA())
	end
	local db = Settings()
	if not (db and db.tick) or type(cdDur) == "nil" or type(b.dur) == "nil" then
		b.tickHolder:Hide()
		return
	end
	local dur = b.dur
	local okStart, start = pcall(function() return dur:GetStartTime() end)
	local okEnd, finish = pcall(function() return dur:GetEndTime() end)
	local okKick, back = pcall(function() return cdDur:GetEndTime() end)
	if not (okStart and okEnd and okKick) or type(start) == "nil" or type(finish) == "nil" or type(back) == "nil" then
		b.tickHolder:Hide()
		return
	end
	b.tickBar:SetReverseFill(b.channel and true or false)
	b.tickBar:SetMinMaxValues(start, finish)
	b.tickBar:SetValue(back)
	b.tickEdge:ClearAllPoints()
	b.tickEdge:SetPoint("CENTER", b.tickBar:GetStatusBarTexture(), b.channel and "LEFT" or "RIGHT", 0, 0)
	b.tickInner:SetAlphaFromBoolean(ready, 0, 1)
	b.tickHolder:Show()
end

-- Not interruptible (the game's boolean, maybe secret): Blizzard's grey fill and shield, no icon, no tick.
local function PaintInterruptible(b, notInterruptible)
	if type(notInterruptible) == "nil" then notInterruptible = false end
	b.notInterruptible = notInterruptible
	b.unint:SetAlphaFromBoolean(notInterruptible, 1, 0)
	b.shield:SetAlphaFromBoolean(notInterruptible, 1, 0)
	b.tickHolder:SetAlphaFromBoolean(notInterruptible, 0, 1)
	b.icon:SetAlphaFromBoolean(notInterruptible, 0, 1)
	b.iconEdge:SetAlphaFromBoolean(notInterruptible, 0, 1)
end

-- A cast on the bar. cast = { text, texture, dur, channel, notInterruptible, kick = function() return hasKick, ready,
-- cdDur end }. Everything in it may be secret but the channel flag.
local function StartCast(b, cast)
	StopAnims(b)
	b.state = "cast"
	b.channel = cast.channel and true or false
	b.dur = cast.dur
	b.kick = cast.kick
	SetFill(b, b.channel and FILL.chan or FILL.std)
	b.spark:Show()
	local direction = b.channel and Enum.StatusBarTimerDirection.RemainingTime or Enum.StatusBarTimerDirection.ElapsedTime
	if not pcall(b.SetTimerDuration, b, cast.dur, Enum.StatusBarInterpolation.Immediate, direction) then
		b:SetMinMaxValues(0, 1)
		b:SetValue(b.channel and 1 or 0)
	end
	local db = Settings()
	if b.binding and db and db.time then
		pcall(b.binding.SetDuration, b.binding, cast.dur)
		pcall(b.binding.SetEnabled, b.binding, true)
	elseif b.binding then
		pcall(b.binding.SetEnabled, b.binding, false)
		b.time:SetText("")
	end
	b.text:SetText(cast.text)
	b.icon:SetTexture(cast.texture)
	PaintInterruptible(b, cast.notInterruptible)
	if cast.kick then PaintKick(b, cast.kick()) else PaintKick(b, false) end
	b:Show()
end

-- The cast's time changed (pushed back, a channel shortened): the same bar, the new duration.
local function UpdateDuration(b, dur)
	if b.state ~= "cast" or type(dur) == "nil" then return end
	b.dur = dur
	local direction = b.channel and Enum.StatusBarTimerDirection.RemainingTime or Enum.StatusBarTimerDirection.ElapsedTime
	pcall(b.SetTimerDuration, b, dur, Enum.StatusBarInterpolation.Immediate, direction)
	local db = Settings()
	if b.binding and db and db.time then pcall(b.binding.SetDuration, b.binding, dur) end
	if b.kick then PaintKick(b, b.kick()) end
end

local function RepaintKick(b)
	if b and b.state == "cast" and b.kick then PaintKick(b, b.kick()) end
end

-- The hidden cooldown frame's end: the kick is back, the colour is asked again (no Lua reads the time).
local function WireBar(b)
	b.kickCD:SetScript("OnCooldownDone", Guard(function()
		if b.kickDone then return end
		b.kickDone = true
		local ok, err = pcall(RepaintKick, b)
		b.kickDone = nil
		if not ok then error(err, 0) end
	end))
	return b
end

-- how: "done" (Blizzard's fade), "interrupted" / "failed" (red, held 1 s, faded 0.3 s), "gone" (at once).
local function StopCast(b, how)
	if not b or not b.state then return end
	if b.binding then pcall(b.binding.SetEnabled, b.binding, false) end
	b.time:SetText("")
	b.tickHolder:Hide()
	if how == "gone" then
		StopAnims(b)
		b.state = nil
		b:Hide()
		return
	end
	if b.state ~= "cast" then return end -- already ending (STOP after INTERRUPTED)
	b.spark:Hide()
	if how == "interrupted" or how == "failed" then
		b.state = "interrupted"
		local fill = SetFill(b, FILL.intr)
		fill:SetDesaturated(false)
		fill:SetVertexColor(1, 1, 1, 1)
		b.unint:SetAlpha(0)
		b.shield:SetAlpha(0)
		FullBar(b)
		b.text:SetText(how == "failed" and (FAILED or "Failed") or (INTERRUPTED or "Interrupted"))
		if Motion.reduced then
			b.holdTimer = C_Timer.NewTimer(1.0, Guard(function() b.holdTimer = nil b.state = nil b:Hide() end))
		else
			b.holdFade:Play()
		end
	else
		b.state = "ending"
		FullBar(b)
		if Motion.reduced then
			b.state = nil
			b:Hide()
		else
			b.fadeOut:Play()
		end
	end
end

--------------------------------------------------------------------------------
-- The focus
--------------------------------------------------------------------------------

local function ArmKickWatch(b, cdDur)
	if type(cdDur) == "nil" then return end
	pcall(b.kickCD.SetCooldownFromDurationObject, b.kickCD, cdDur, false)
	-- When the cooldown's end is a plain number, a timer too (one per cast, the newest wins).
	local okInfo, info = pcall(C_Spell.GetSpellCooldown, kickSpell)
	local start = okInfo and type(info) == "table" and Plain(info.startTime, "number")
	local length = okInfo and type(info) == "table" and Plain(info.duration, "number")
	if start and length and length > 0 then
		local left = start + length - GetTime()
		if left > 0 then
			b.kickToken = (b.kickToken or 0) + 1
			local token = b.kickToken
			C_Timer.After(left + 0.05, Guard(function() if b.kickToken == token then RepaintKick(b) end end))
		end
	end
end

-- The kick's state now: hasKick, ready (the game's boolean), the cooldown's duration object.
local function RealKick()
	if not kickSpell then return false end
	local ok, cdDur = pcall(C_Spell.GetSpellCooldownDuration, kickSpell, true)
	if not ok or type(cdDur) == "nil" then return true, true, nil end
	local okZero, ready = pcall(function() return cdDur:IsZero() end)
	if not okZero or not (issecret(ready) or type(ready) == "boolean") then return true, true, nil end
	-- Armed only while the kick may be on cooldown (a readable true: ready, nothing to watch), and never from the
	-- watch's own end (OnCooldownDone -> RepaintKick -> here would arm it again at once).
	local readyPlain = not issecret(ready) and ready == true
	if hud and not readyPlain and not hud.kickDone then ArmKickWatch(hud, cdDur) end
	return true, ready, cdDur
end

local function ReadFocus(channel)
	local text, texture, notInterruptible, dur, name
	if channel then
		local _
		name, text, texture, _, _, _, notInterruptible = UnitChannelInfo("focus")
		dur = UnitChannelDuration and UnitChannelDuration("focus")
	else
		local _
		name, text, texture, _, _, _, _, notInterruptible = UnitCastingInfo("focus")
		dur = UnitCastingDuration and UnitCastingDuration("focus")
	end
	if type(name) == "nil" or type(dur) == "nil" then return nil end
	return { text = text, texture = texture, dur = dur, channel = channel, notInterruptible = notInterruptible, kick = RealKick }
end

local function Hostile()
	if not db.hostileOnly then return true end
	local ok, can = pcall(UnitCanAttack, "player", "focus")
	if not ok or issecret(can) then return true end
	return can == true
end

local cdEvents = CreateFrame("Frame")
cdEvents:SetScript("OnEvent", Guard(function() RepaintKick(hud) end))

local function WatchCooldowns(on)
	if on then cdEvents:RegisterEvent("SPELL_UPDATE_COOLDOWN") else cdEvents:UnregisterAllEvents() end
end

local function FromFocus()
	if not (hud and db and db.enabled) or unlocked or testing or shared then return end
	if not UnitExists("focus") or not Hostile() then
		StopCast(hud, "gone")
		WatchCooldowns(false)
		return
	end
	local cast = ReadFocus(false) or ReadFocus(true)
	if cast then
		StartCast(hud, cast)
		WatchCooldowns(kickSpell ~= nil)
	else
		StopCast(hud, "gone")
		WatchCooldowns(false)
	end
end

local FOCUS_EVENTS = {
	"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP",
	"UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE",
}

local PlaceAgain -- Place, once it is defined below: the docked bar reads the focus frame's place again on a new focus
local events = CreateFrame("Frame")
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, _, _, _, interruptedBy)
	if event == "PLAYER_FOCUS_CHANGED" then
		if PlaceAgain and hud and db and type(db.point) ~= "table" then PlaceAgain() end
		FromFocus()
	elseif event == "EDIT_MODE_LAYOUTS_UPDATED" or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
		-- the focus frame may have moved or changed size: the docked bar follows it
		if PlaceAgain and hud and db and type(db.point) ~= "table" then PlaceAgain() end
	elseif event == "SPELLS_CHANGED" or event == "UNIT_PET" or event == "PET_BAR_UPDATE" then
		-- Spell Lock goes with the felhunter: asked again when the pet changes.
		kickSpell = ResolveKick()
		if hud and hud.state == "cast" and not (unlocked or testing or shared) then
			WatchCooldowns(kickSpell ~= nil)
			RepaintKick(hud)
		end
	elseif unlocked or testing or shared or not hud then
		return
	elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
		if not Hostile() then return end
		local cast = ReadFocus(event == "UNIT_SPELLCAST_CHANNEL_START")
		if cast then
			StartCast(hud, cast)
			WatchCooldowns(kickSpell ~= nil)
		end
	elseif event == "UNIT_SPELLCAST_DELAYED" then
		UpdateDuration(hud, UnitCastingDuration and UnitCastingDuration("focus"))
	elseif event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
		UpdateDuration(hud, UnitChannelDuration and UnitChannelDuration("focus"))
	elseif event == "UNIT_SPELLCAST_INTERRUPTIBLE" or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
		if hud.state == "cast" then PaintInterruptible(hud, event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE") end
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
		StopCast(hud, "interrupted")
		WatchCooldowns(false)
	elseif event == "UNIT_SPELLCAST_FAILED" then
		if hud.state == "cast" and not hud.channel then StopCast(hud, "failed") WatchCooldowns(false) end
	elseif event == "UNIT_SPELLCAST_STOP" then
		if hud.state == "cast" and not hud.channel then StopCast(hud, "done") WatchCooldowns(false) end
	elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		if hud.state ~= "cast" or not hud.channel then return end
		-- A channel has no INTERRUPTED: its stop names who interrupted it. A plain empty value is a normal end; a
		-- secret one cannot be told apart and ends as a normal channel.
		local plain = Plain(interruptedBy, "string")
		StopCast(hud, (plain and plain ~= "") and "interrupted" or "done")
		WatchCooldowns(false)
	end
end)))

--------------------------------------------------------------------------------
-- Stand-in casts (test mode, Move, the preview, the self-test): our own durations, plain values
--------------------------------------------------------------------------------

local function Duration(seconds, from)
	local dur = C_DurationUtil and C_DurationUtil.CreateDuration and C_DurationUtil.CreateDuration()
	if dur then pcall(dur.SetTimeFromStart, dur, from or GetTime(), seconds) end
	return dur
end

-- opts: cast (seconds), kick (seconds until the kick is back; nil = no kick, 0 = ready), channel, notInterruptible,
-- text, texture. The kick flips to ready by itself when its time is up.
local function StandIn(b, opts)
	opts = opts or {}
	local now = GetTime()
	local castFor = opts.cast or 2.5
	local kick = { has = opts.kick ~= nil, ready = (opts.kick or 0) <= 0, cdDur = nil }
	if kick.has and not kick.ready then kick.cdDur = Duration(opts.kick, now) end
	b.standIn = kick
	b.standInToken = (b.standInToken or 0) + 1
	local token = b.standInToken
	StartCast(b, {
		text = opts.text or "Shadow Bolt", texture = opts.texture or 136197, dur = Duration(castFor, now),
		channel = opts.channel, notInterruptible = opts.notInterruptible and true or false,
		kick = function() return kick.has, kick.ready, kick.cdDur end,
	})
	if kick.has and not kick.ready then
		C_Timer.After(opts.kick, Guard(function()
			if b.standInToken ~= token then return end
			kick.ready = true
			RepaintKick(b)
		end))
	end
	return b
end

-- The stand-in's kick used again: on cooldown for this long (the colour flips back).
local function StandInKick(b, seconds)
	local kick = b and b.standIn
	if not kick then return end
	kick.has, kick.ready, kick.cdDur = true, false, Duration(seconds)
	local token = b.standInToken
	RepaintKick(b)
	C_Timer.After(seconds, Guard(function()
		if b.standInToken ~= token then return end
		kick.ready = true
		RepaintKick(b)
	end))
end

local STAND_IN_STEPS = {
	{ cast = 2.5, kick = 1.4, interrupt = 2.0 },
	{ cast = 2.5, kick = 0 },
	{ cast = 2.5, kick = 0, channel = true, text = "Mind Flay", texture = 136208 },
	{ cast = 2.0, notInterruptible = true, text = "Fireball", texture = 135812 },
}

local function StopStandIn()
	if standInTicker then standInTicker:Cancel() standInTicker = nil end
	if hud then hud.standInToken = (hud.standInToken or 0) + 1 end
end

local function RunStandIn()
	StopStandIn()
	if not hud then return end
	local step = 0
	local function Next()
		step = step % #STAND_IN_STEPS + 1
		local s = STAND_IN_STEPS[step]
		local hasKick = kickSpell ~= nil or testing
		StandIn(hud, { cast = s.cast, kick = hasKick and s.kick or nil, channel = s.channel, text = s.text, texture = s.texture,
			notInterruptible = s.notInterruptible })
		if s.interrupt then
			local token = hud.standInToken
			C_Timer.After(s.interrupt, Guard(function() if hud.standInToken == token then StopCast(hud, "interrupted") end end))
		end
	end
	Next()
	standInTicker = C_Timer.NewTicker(3.6, Guard(Next))
end

--------------------------------------------------------------------------------
-- Place, Move
--------------------------------------------------------------------------------

-- The focus frame's bars (health and mana) as left, right, bottom in UIParent units, or nil while they have no place.
local DOCK_GAP = 12 -- clears the level badge under the portrait
local function FocusBars()
	local focus = rawget(_G, "FocusFrame")
	local content = focus and focus.TargetFrameContent
	local main = content and content.TargetFrameContentMain
	local bars = main and main.HealthBarsContainer
	if not bars then return end
	local mana = main.ManaBar or bars
	-- the user 2026-11-25: as wide as the whole frame (bars to the portrait's right edge), a little under it
	local container = focus.TargetFrameContainer
	local portrait = container and container.Portrait
	local ok, left, right, bottom = pcall(function()
		local r, b = bars:GetRight(), mana:GetBottom()
		if portrait then
			local pr, pb = portrait:GetRight(), portrait:GetBottom()
			if type(pr) == "number" and not issecret(pr) and pr > r then r = pr end
			if type(pb) == "number" and not issecret(pb) and pb < b then b = pb end
		end
		return bars:GetLeft(), r, b
	end)
	if not ok or type(left) ~= "number" or type(right) ~= "number" or type(bottom) ~= "number" or issecret(left) or issecret(right) or issecret(bottom) then return end
	-- (bars with no real place yet - nothing laid out, a stand-in world - read as no place: the default stays)
	if right - left < 40 or bottom <= 0 then return end
	local scale = (focus:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
	return left * scale, right * scale, bottom * scale
end

-- No saved place (the user 2026-11-23: "..."): right under the focus
-- frame's bars and as wide as they are, read from their place each time (anchored to UIParent, never to Blizzard's
-- secure frame), so it sits there on any screen. A Width of their own (not the default 208) is kept. Moved, it keeps
-- its own place and Width.
local function Place()
	hud:ClearAllPoints()
	local db = Settings()
	local point = db.point -- the self-test's stand-in places the bar before it started
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		hud:SetPoint("CENTER", UIParent, "CENTER", point[1], point[2])
		return
	end
	local left, right, bottom = FocusBars()
	if left then
		if (db.width or 208) == 208 then hud:SetWidth(math.max(80, right - left)) end
		hud:SetPoint("TOP", UIParent, "BOTTOMLEFT", (left + right) / 2, bottom - DOCK_GAP)
	else
		hud:SetPoint("CENTER", UIParent, "CENTER", 0, DEFAULT_Y)
	end
end
PlaceAgain = Place

local function SavePoint()
	local x, y = hud:GetCenter()
	local cx, cy = UIParent:GetCenter()
	if not (x and y and cx and cy) or issecret(x) or issecret(cx) then return end
	db.point = { math.floor(x - cx + 0.5), math.floor(y - cy + 0.5) }
end

local function Build()
	if hud then return end
	hud = WireBar(NewBar(UIParent))
	hud:SetFrameStrata("MEDIUM")
	hud:SetMovable(true)
	hud:SetClampedToScreen(true)
	hud:EnableMouse(false)
	mover = ns.AlertStack.NewMover(hud, "Focus cast bar", function() return unlocked or testing or shared end, function()
		SavePoint()
		Place()
	end)
end

local function Layout()
	Build()
	Configure(hud)
	Place()
	local moving = (unlocked or testing or shared) and db.enabled
	mover:SetShown(moving and not InCombatLockdown())
	if moving then
		if not standInTicker then RunStandIn() end
	elseif standInTicker then
		StopStandIn()
		StopCast(hud, "gone")
		FromFocus()
	end
end

local function RegisterEvents()
	events:UnregisterAllEvents()
	WatchCooldowns(false)
	if not db.enabled then return end
	events:RegisterEvent("PLAYER_FOCUS_CHANGED")
	for _, event in ipairs({ "EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	events:RegisterEvent("SPELLS_CHANGED")
	events:RegisterUnitEvent("UNIT_PET", "player")
	if C_EventUtils.IsEventValid("PET_BAR_UPDATE") then events:RegisterEvent("PET_BAR_UPDATE") end
	for _, event in ipairs(FOCUS_EVENTS) do
		if C_EventUtils.IsEventValid(event) then events:RegisterUnitEvent(event, "focus") end
	end
end

local function Refresh(settings)
	db = settings
	readyColor, cooldownColor = nil, nil
	kickSpell = ResolveKick()
	Layout()
	RegisterEvents()
	if previewBar then Configure(previewBar) end
	if db.enabled then
		if not (unlocked or testing or shared) then FromFocus() end
	else
		StopStandIn()
		StopCast(hud, "gone")
	end
end

-- Edit Mode closed: the focus frame may sit elsewhere or at another scale now; the docked bar follows it.
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("EditMode.Exit", Guard(function()
		if hud and db and db.enabled and type(db.point) ~= "table" then Place() end
	end), events)
end

ns.FocusCast = {
	Bar = function() return hud end,
	PreviewBar = function() return previewBar end,
	NewBar = NewBar,
	StandIn = function(opts) Build() Configure(hud) Place() return StandIn(hud, opts) end,
	StandInKick = function(seconds) StandInKick(hud, seconds) end,
	StopStandIn = function() StopStandIn() if hud then StopCast(hud, "gone") end end,
	StopCast = StopCast,
	FromFocus = FromFocus,
	KickSpell = function() return kickSpell end,
	InterruptChoices = InterruptChoices,
	Colors = function() local a, b = KickColors() return a, b end,
	CooldownWatched = function() return cdEvents:IsEventRegistered("SPELL_UPDATE_COOLDOWN") end,
}

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Focus cast bar",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		width = 208, icon = true, time = true,
		font = Style.GAME_FONT, fontSize = 10, fontOutline = "thin",
		hostileOnly = true,
		interrupt = "auto", -- "auto" (the class's interrupt), a spell id, or "none"
		readyColor = { 0.333, 0.847, 0.376 }, cooldownColor = { 0.910, 0.467, 0.227 }, -- green, burnt orange
		tick = true,
		point = false, -- false: centred, 114 under the screen's centre; else { x, y } of its centre from the screen's centre
	},
	-- Lazy start (Core.lua def.Start): the bar is built the first time it is on, never while it stays off.
	Start = function(settings)
		db = settings
		Build()
	end,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		if db then Layout() end
	end,
	Stop = function()
		testing = false
		if db then Layout() end
	end,
	-- The test contract (plan 2026-10-19 Task 7): the stand-in casts on the bar, and the bar on screen.
	Shown = function() return (testing and hud ~= nil and hud:IsShown()) and true or false end,
}

-- The one move mode (UI/MoveMode.lua): the bar with its stand-in cast, saved as its centre (db.point).
ns.MoveMode.Register("focusCast", {
	quick = { "width", { key = "fontSize", label = "Text size" }, "icon" }, size = "width",
	label = "Focus cast bar", module = MODULE_ID, keys = { "point" }, default = { 0, DEFAULT_Y },
	frame = function() if db then Build() end return hud end,
	sample = function(on)
		shared = on and true or false
		if db then Layout() end
	end,
	save = function()
		SavePoint()
		Place()
	end,
})

local function ModuleOn(settings) return settings.enabled end
local function KickOn(settings) return settings.enabled and ResolveKick(settings) ~= nil end

-- The preview: Blizzard's colours for a class without an interrupt, else ready and on cooldown in turn.
local function PreviewLoop()
	if not previewBar then return end
	local hasKick = ResolveKick() ~= nil
	previewLabel:SetText(hasKick and "Preview: interrupt ready, then on cooldown" or "Preview: Blizzard's colours (no interrupt for this class)")
	StandIn(previewBar, { cast = 2.5, kick = hasKick and (previewBar.flip and 1.4 or 0) or nil })
	previewBar.flip = not previewBar.flip
end

ns.modules[MODULE_ID].page = {
	search = "focus cast bar interrupt kick pummel counterspell earth shock spell lock shield bash",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = ModuleOn,
			tip = "Drag the focus cast bar; a stand-in cast shows while you do.", moveMode = true,
			onClick = function()
				if InCombatLockdown() then return end
				unlocked = not unlocked
				if db then Layout() end
			end },
	},
	preview = {
		Build = function(frame)
			previewBar = WireBar(NewBar(frame))
			previewBar:SetPoint("CENTER", 0, 8)
			Configure(previewBar)
			previewLabel = Style.Text(frame, 11, "muted")
			previewLabel:SetPoint("BOTTOMLEFT", 10, 6)
		end,
		OnShow = function()
			if not previewBar then return end
			Configure(previewBar)
			PreviewLoop()
			previewBar.loop = previewBar.loop or C_Timer.NewTicker(3.2, Guard(PreviewLoop))
		end,
		OnHide = function()
			if not previewBar then return end
			if previewBar.loop then previewBar.loop:Cancel() previewBar.loop = nil end
			previewBar.standInToken = (previewBar.standInToken or 0) + 1
			StopCast(previewBar, "gone")
		end,
		Update = function() if previewBar then Configure(previewBar) end end,
	},
	footer = "Set a focus with /focus  \194\183  Test mode casts on a stand-in focus, kick on and off cooldown",
	sections = {
		{ title = "Bar", options = {
			{ key = "width", label = "Width", type = "slider", min = 150, max = 320, step = 2, dependsOn = "enabled" },
			{ key = "icon", label = "Spell icon", type = "check", dependsOn = "enabled" },
			{ key = "time", label = "Time left", type = "check", dependsOn = "enabled" },
			{ key = "font", label = "Font", type = "select", width = 150, choices = Style.GetFonts, dependsOn = "enabled",
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 8, max = 16, step = 0.5, dependsOn = "enabled" },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = OUTLINES, dependsOn = "enabled" },
				} },
			{ key = "hostileOnly", label = "Hostile casters only", type = "check", dependsOn = "enabled",
				tip = "A friendly focus's casts are left alone." },
		} },
		{ title = "Interrupt", options = {
			{ key = "interrupt", label = "Interrupt", type = "select", width = 150, choices = InterruptChoices, dependsOn = "enabled",
				enabledIf = function(settings) return settings.enabled and HasCandidates() end,
				note = function() return InterruptNote() end, noteColor = "faint",
				tip = "Picked for your class (Kick, Pummel or Shield Bash, Earth Shock, Counterspell, the felhunter's Spell Lock). You can choose another known spell, e.g. a stun." },
			-- KickOn alone: interrupt is a select ("auto", "none" or a spell), always truthy as a dependsOn.
			{ key = "readyColor", label = "Interrupt ready", type = "color", enabledIf = KickOn,
				tip = "The bar's fill while your interrupt is ready; the second color while it is on cooldown.",
				with = {
					{ key = "cooldownColor", label = "On cooldown", type = "color", enabledIf = KickOn },
				} },
			{ key = "tick", label = "Kick-ready tick", type = "check", enabledIf = KickOn,
				tip = "A mark on the bar where your interrupt comes back." },
		} },
	},
}
