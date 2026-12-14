-- Combat > Helpers (wave 1, docs/mockups/wave1.html): small things for fights, each with its own switch.
--   Centre dot     a 6-unit dot at the screen's centre (a white texture masked to a circle, a 1-unit larger black disc
--                  behind it at 0.6), 80 % opacity; white with the target in melee range, red out of it. The colour
--                  flips at once (no tween). Range is asked only while a hostile target exists.
--   Combat timer   crossed swords + m:ss, a 1 s ticker only in combat; after combat grey, held 3 s, faded 200 ms
--                  (or kept); optionally one chat line with the time.
--   Cursor         the game's ClipCursor setting on for the fight; the player's own value is kept in the CVar backup
--                  (Modules/QoL/CVarBackup.lua, survives a Reset or the setup) and put back after combat, or at the
--                  next login when the game closed in combat.
--   Cursor ring    (wave 2, docs/mockups/wave2.html) a 44-unit ring on the pointer at 0.26 white: the outer sweep is
--                  the global cooldown (white), the inner one your cast (Blizzard gold), one Cooldown swipe each with
--                  our ring texture (Media/Textures/Ring.png), started at UNIT_SPELLCAST_SENT. Red while a hostile
--                  target is out of melee - the centre dot's own range answer, a secret one through
--                  SetVertexColorFromBoolean. An optional trail (12 points, 0.25 s). It follows the pointer per
--                  frame, and only while it is shown.
--   The combat timer's default place is y 528 on the mockup's 768 screen (centre 0, -144), above a three-bar swing
--   stack; a timer saved at the old default (0, -190) moves with it.
--   Combat log     in dungeons and raids: always, ask (a question in Blizzard's popup look on a frame of our own, once
--                  per instance and difficulty, remembered; its Don't ask again turns Ask into Always or Never), or
--                  never. Logging we started stops when you leave, or at once when it is set to Never.
--   A /reload mid-fight starts the timer at login (timed from then).
--   Debuff sounds  a sound when a Poison, Disease or Curse lands on you: C_UnitAuras.AddAuraSound per spell ID
--                  (Data/DebuffSounds.lua), registered again when an addon restriction ends.
--
-- Facts (Blizzard's API docs and source for client 1.60.1, the live dump references/live/idle):
--   * C_SwingTimer.IsTargetWithinSwingRange(swingType) -> isInRange, nil "when no range check could be made ... Nil
--     must not be treated as out of range" (SwingTimerDocumentation.lua). Its answer may be secret in combat
--     (rulebook 6): a secret answer colours the dot through Texture:SetVertexColorFromBoolean (SecretArguments
--     AllowedWhenTainted), never by comparing it. We never call EnableRangeCheck: Blizzard's own swing timer
--     (Blizzard_SwingTimer.lua) switches it on and off for itself.
--   * ClipCursor is a cvar of this client (live dump cvars: default "0").
--   * LoggingCombat([on]) is a global of this client (live dump; Blizzard's /combatlog uses it); GetInstanceInfo's 8th
--     return is the instance ID (rulebook 13). /combatlog is a plain slash command (Blizzard_ChatFrameBase/Shared/
--     SlashCommands.lua: CheckAddSlashCommand, not CheckAddSecureSlashCommand), so LoggingCombat is not protected and
--     is called in a fight as out of one.
--   * C_UnitAuras.AddAuraSound(Enum.UnitAuraSoundTrigger.Added, { unitToken, spellID, soundFileID | soundFileName,
--     outputChannel, throttleSeconds }) -> auraSoundID; RemoveAuraSound(id). HasRestrictions: tried guarded, and again
--     on ADDON_RESTRICTION_STATE_CHANGED with state Inactive (RestrictedActionsDocumentation.lua).
--   * Atlas UI-HUD-UnitFrame-Player-CombatIcon: the player frame's crossed swords (Mainline PlayerFrame.xml).

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "combatHelpers"
local Guard = ns.Guard("combat helpers")
local issecret = issecretvalue or function() return false end

local db
local fight = false
-- Any helper on: the module's tiles in the registry (Data/Features.lua, module combatHelpers) - what makes it active.
local function AnyOn(s)
	return (s.dot or s.timer or s.cursor or s.ring or (s.combatLog or "never") ~= "never"
		or s.poison or s.disease or s.curse) and true or false
end
local testing = false
local unlocked = false
local shared = false -- the one move mode shows its sample (UI/MoveMode.lua)

local SWORDS_ATLAS = "UI-HUD-UnitFrame-Player-CombatIcon"
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local RANGE_TICK = 0.2
local HOLD, FADE = 3, 0.2
local TIMER_DEFAULT, OLD_TIMER_DEFAULT = { 0, -144 }, { 0, -190 } -- the combat timer's centre from the screen's centre
local GREY = (DISABLED_FONT_COLOR and DISABLED_FONT_COLOR.GetRGB) and { DISABLED_FONT_COLOR:GetRGB() } or { 0.5, 0.5, 0.5 }
local DEBUFF_TYPES = { "Poison", "Disease", "Curse" }

local Plain = ns.Plain

local function Color(value, r, g, b)
	if type(value) == "table" and type(value[1]) == "number" then return value[1], value[2], value[3] end
	return r, g, b
end

local PaintRing -- the cursor ring's colour from the range answer (Cursor ring, below)
local ring -- the cursor ring's frame, made the first time it is wanted

--------------------------------------------------------------------------------
-- Centre dot
--------------------------------------------------------------------------------

local dot, rangeTicker
local dotState -- the last plain answer: true in range, false out of it, "secret", nil no check (shown as in range)

local function BuildDot()
	if dot then return end
	dot = CreateFrame("Frame", "SpookieUICentreDot", UIParent)
	dot:SetFrameStrata("HIGH")
	dot:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	dot:EnableMouse(false)
	dot.disc = dot:CreateTexture(nil, "BACKGROUND")
	dot.disc:SetPoint("CENTER")
	dot.disc:SetColorTexture(0, 0, 0, 0.6)
	dot.discMask = dot:CreateMaskTexture()
	dot.discMask:SetAllPoints(dot.disc)
	dot.discMask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	dot.disc:AddMaskTexture(dot.discMask)
	dot.fill = dot:CreateTexture(nil, "ARTWORK")
	dot.fill:SetPoint("CENTER")
	dot.fill:SetColorTexture(1, 1, 1, 1)
	dot.fillMask = dot:CreateMaskTexture()
	dot.fillMask:SetAllPoints(dot.fill)
	dot.fillMask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	dot.fill:AddMaskTexture(dot.fillMask)
	dot:Hide()
end

-- A hostile target: one we can attack. A secret answer counts as hostile (we only ask the range then).
local function HostileTarget()
	if not UnitExists("target") then return false end
	local can = UnitCanAttack("player", "target")
	if issecret(can) then return true end
	return can and true or false
end

-- The dot's colour from the range answer: plain answers by value, a secret one through the engine. The two colour
-- objects are made once and refilled, as the ring's (audit 2026-10-08 M10: two CreateColor tables per 0.2 s tick).
local dotIn, dotOut
local function PaintDot(answer)
	if not dot then return end
	local r, g, b = Color(db.dotColor, 1, 1, 1)
	local or_, og, ob = Color(db.dotOutColor, 1, 0.13, 0.13)
	if issecret(answer) then
		dotState = "secret"
		dotIn = dotIn or CreateColor(r, g, b, 1)
		dotOut = dotOut or CreateColor(or_, og, ob, 1)
		dotIn.r, dotIn.g, dotIn.b, dotIn.a = r, g, b, 1
		dotOut.r, dotOut.g, dotOut.b, dotOut.a = or_, og, ob, 1
		dot.fill:SetVertexColorFromBoolean(answer, dotIn, dotOut)
	elseif answer == false then
		dotState = false
		dot.fill:SetVertexColor(or_, og, ob, 1)
	else
		dotState = answer == true and true or nil
		dot.fill:SetVertexColor(r, g, b, 1)
	end
end

-- One range answer for the dot and the cursor ring: asked while either shows and a hostile target exists.
local function RangeWanted()
	return ((dot and dot:IsShown()) or (ring and ring:IsShown())) and HostileTarget()
end

local function AskRange()
	if not RangeWanted() then PaintDot(nil) PaintRing(nil) return end
	local answer
	if C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange and Enum.PlayerSwingType then
		local ok, value = pcall(C_SwingTimer.IsTargetWithinSwingRange, Enum.PlayerSwingType.MainHand)
		if ok then answer = value end
	end
	PaintDot(answer)
	PaintRing(answer)
end

local function StopRange()
	if rangeTicker then rangeTicker:Cancel() rangeTicker = nil end
end

-- The range ticker runs only while it can matter: the dot or the ring shows and a hostile target exists.
local function UpdateRange()
	if RangeWanted() then
		AskRange()
		if not rangeTicker then rangeTicker = C_Timer.NewTicker(RANGE_TICK, Guard(AskRange)) end
	else
		StopRange()
		PaintDot(nil)
		PaintRing(nil)
	end
end

local function DotWanted()
	if testing then return true end
	if not db.dot then return false end
	if db.dotShow == "always" then return true end
	if db.dotShow == "target" then return UnitExists("target") and true or false end
	return fight
end

local function UpdateDot()
	-- Built the first time it is wanted: a dot that is off costs nothing.
	if not (dot or DotWanted()) then UpdateRange() return end
	BuildDot()
	local size = db.dotSize or 6
	dot:SetSize(size + 2, size + 2)
	dot.disc:SetSize(size + 2, size + 2)
	dot.fill:SetSize(size, size)
	dot:SetAlpha((db.dotOpacity or 80) / 100)
	dot:SetShown(DotWanted())
	UpdateRange()
end

--------------------------------------------------------------------------------
-- Combat timer
--------------------------------------------------------------------------------

local timer, timerTicker, timerMover
local startedAt, lastElapsed = nil, 0
local fadeToken = 0

local function Clock(seconds)
	seconds = math.max(0, math.floor(seconds))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function TimerMoving() return unlocked or testing or shared end

local function PlaceTimer()
	timer:ClearAllPoints()
	local point = db.timerPoint
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		timer:SetPoint("CENTER", UIParent, "CENTER", point[1], point[2])
		return
	end
	-- No saved place (the user 2026-11-23, a screenshot): on the player frame, its right edge on the bars' right edge,
	-- just above the name - read from their place each time and anchored to UIParent (never to Blizzard's secure frame),
	-- so it sits there on any screen. Without a readable player frame: the mockup's place (wave 2).
	local player = rawget(_G, "PlayerFrame")
	local content = player and player.PlayerFrameContent
	local main = content and content.PlayerFrameContentMain
	local bars, name = main and main.HealthBarsContainer, rawget(_G, "PlayerName") or (main and main.Name)
	local ok, right, top = pcall(function() return bars:GetRight(), (name and name:GetTop()) or bars:GetTop() end)
	if ok and type(right) == "number" and type(top) == "number" and not issecret(right) and not issecret(top) and right > 40 and top > 40 then
		local scale = (player:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
		timer:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", right * scale, top * scale + 6)
	else
		timer:SetPoint("CENTER", UIParent, "CENTER", TIMER_DEFAULT[1], TIMER_DEFAULT[2])
	end
end

-- A timer saved exactly at the wave 1 default (0, -190) was never really placed: it moves to the new default. Any
-- other saved place is the player's and stays.
local function MigrateTimer()
	local point = db.timerPoint
	if type(point) == "table" and point[1] == OLD_TIMER_DEFAULT[1] and point[2] == OLD_TIMER_DEFAULT[2] then db.timerPoint = false end
end

local function SaveTimerPoint()
	local x, y = timer:GetCenter()
	local cx, cy = UIParent:GetCenter()
	if not (x and y and cx and cy) then return end
	db.timerPoint = { math.floor(x - cx + 0.5), math.floor(y - cy + 0.5) }
end

local function StyleTimer()
	if db.timerOutline == "default" then
		Style.ApplyDefaultOutline(timer.text, GameFontHighlightLarge, db.timerSize, db.timerFont)
	else
		Style.SetFont(timer.text, db.timerFont, db.timerSize, Style.Flags(db.timerOutline))
	end
	local size = math.max(12, math.floor((db.timerSize or 14) + 2))
	timer.swords:SetSize(size, size)
end

local function SizeTimer()
	local width = timer.text:GetUnboundedStringWidth()
	if issecret(width) or type(width) ~= "number" then width = 40 end
	timer:SetSize(timer.swords:GetWidth() + 5 + math.ceil(width), math.max(timer.swords:GetHeight(), 16))
end

local function BuildTimer()
	if timer then return end
	timer = CreateFrame("Frame", "SpookieUICombatTimer", UIParent)
	timer:SetFrameStrata("MEDIUM")
	timer:SetMovable(true)
	timer:SetClampedToScreen(true)
	timer:EnableMouse(false)
	timer.swords = timer:CreateTexture(nil, "ARTWORK")
	timer.swords:SetPoint("LEFT")
	if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(SWORDS_ATLAS) then
		timer.swords:SetAtlas(SWORDS_ATLAS)
	else
		timer.swords:SetTexture("Interface\\Icons\\INV_Sword_04") -- a stand-in should the atlas be missing
	end
	timer.text = timer:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
	timer.text:SetPoint("LEFT", timer.swords, "RIGHT", 5, 0)
	timer.text:SetJustifyH("LEFT")
	timer.text:SetWordWrap(false)
	timerMover = ns.AlertStack.NewMover(timer, "Combat timer", TimerMoving, function()
		SaveTimerPoint()
		PlaceTimer()
	end)
	timer:Hide()
end

local function TimerColor(active)
	if active then
		timer.text:SetTextColor(1, 1, 1)
		timer.swords:SetAlpha(1)
	else
		timer.text:SetTextColor(GREY[1], GREY[2], GREY[3])
		timer.swords:SetAlpha(0.5)
	end
end

local function Tick()
	if not startedAt then return end
	lastElapsed = GetTime() - startedAt
	timer.text:SetText(Clock(lastElapsed))
	SizeTimer()
end

local function StopTicker()
	if timerTicker then timerTicker:Cancel() timerTicker = nil end
end

local function StartTimer()
	if not (timer or db.timer) then return end -- built the first time it is wanted
	BuildTimer()
	fadeToken = fadeToken + 1
	Motion.Stop(timer, "fade")
	if not db.timer then return end
	startedAt = GetTime()
	lastElapsed = 0
	StyleTimer()
	TimerColor(true)
	timer:SetAlpha(1)
	Tick()
	timer:Show()
	StopTicker()
	timerTicker = C_Timer.NewTicker(1, Guard(Tick)) -- only in combat
end

-- gone: switched off mid-fight - the timer goes at once, without its chat line.
local function StopTimer(gone)
	if not startedAt then return end
	Tick()
	startedAt = nil
	StopTicker()
	if gone then
		fadeToken = fadeToken + 1
		if timer then Motion.Stop(timer, "fade") timer:Hide() timer:SetAlpha(1) end
		return
	end
	if db.timerChat and lastElapsed >= 1 then ns.Print("combat lasted " .. Clock(lastElapsed) .. ".") end
	if not timer then return end
	TimerColor(false)
	if db.timerAfter == "keep" or TimerMoving() then return end
	fadeToken = fadeToken + 1
	local token = fadeToken
	C_Timer.After(HOLD, Guard(function()
		if token ~= fadeToken or startedAt then return end
		Motion.Run(timer, "fade", FADE, 0, function(p) timer:SetAlpha(1 - p) end, function()
			if token == fadeToken and not startedAt then timer:Hide() timer:SetAlpha(1) end
		end, function(t) return t * t * t end)
	end))
end

local sample = false -- the timer shows a sample (test mode, Move)

local function LayoutTimer()
	if not (timer or db.timer or TimerMoving()) then return end -- built the first time it is wanted
	BuildTimer()
	StyleTimer()
	PlaceTimer()
	timerMover:SetShown(TimerMoving() and not InCombatLockdown())
	if startedAt then SizeTimer() return end -- a fight runs: it keeps going
	if TimerMoving() then
		timer.text:SetText(lastElapsed > 0 and Clock(lastElapsed) or "0:42")
		TimerColor(true)
		timer:SetAlpha(1)
		timer:Show()
		sample = true
	elseif sample then
		sample = false
		if db.timer and db.timerAfter == "keep" and lastElapsed > 0 then
			timer.text:SetText(Clock(lastElapsed))
			TimerColor(false)
			timer:Show()
		else
			timer:Hide()
		end
	end
	if not db.timer and not TimerMoving() then timer:Hide() end
	SizeTimer()
end

--------------------------------------------------------------------------------
-- Cursor: ClipCursor for the fight, the player's own value kept and put back
--------------------------------------------------------------------------------

-- The player's value is kept by Modules/QoL/CVarBackup.lua (SpookieUIDB.cvarBackup, owner "combatHelpers"), not in
-- this module's settings: a page Reset or the setup in combat cannot lose it, and a crash is healed at the next login.
-- (Read at call time: CVarBackup.lua loads after this file.)
local CLIP = "ClipCursor"

local function ClipHeld() return type(ns.CVarBackup.Store()[CLIP]) == "table" end

local function ClipOn()
	if not db.cursor or ClipHeld() then return end
	ns.CVarBackup.Apply(MODULE_ID, CLIP, "1")
end

local function ClipRestore()
	if ClipHeld() then ns.CVarBackup.Restore(CLIP) end
end

-- Builds before the move kept the player's value in db.cursorBackup: it moves to the backup store once.
local function MigrateClip()
	local old = db.cursorBackup
	db.cursorBackup = nil
	if type(old) ~= "string" or ClipHeld() then return end
	ns.CVarBackup.Store()[CLIP] = { was = old, set = "1", owner = MODULE_ID }
end

--------------------------------------------------------------------------------
-- Cursor ring (wave 2): GCD outside, cast inside, red out of melee, an optional trail
--------------------------------------------------------------------------------

local RING_FILE = Style.MEDIA .. "Textures\\Ring.png" -- 128 x 128, a white ring with a band of 3/22 of its radius
local TRAIL_FILE = Style.MEDIA .. "Map\\Dot.png" -- a plain white disc
local GCD_SPELL = 61304 -- the global cooldown's own spell
local GCD_STAND_IN = 1.5 -- seconds, until the game's own GCD can be read (a moment after SENT)
local GCD_READ_DELAY = 0.1
local AUTO_SHOT = 75
local CAST_GOLD = { 0.965, 0.761, 0.165 } -- the mockup's inner sweep, Blizzard's cast bar gold
local GCD_WHITE_ALPHA = 0.92
local RING_REST_ALPHA, RING_OUT_ALPHA = 0.26, 0.85
local TRAIL_POINTS, TRAIL_TIME, TRAIL_SIZE, TRAIL_ALPHA = 12, 0.25, 6, 0.9

local trail
local ringState -- the last painted answer: true, false, "secret" or nil (shown as in range)
local ringIn, ringOut -- the two colours SetVertexColorFromBoolean picks between, made once and refilled
local ringCast -- the cast the inner sweep shows: its castGUID, or false when it cannot be read (a secret is never kept)
local lastGCD -- the last GCD length read plainly from the game, for the stand-in
local gcdReadToken = 0
local trailX, trailY, trailT, trailHead = {}, {}, {}, 0

local function SweepOn(kind)
	local sweeps = db.ringSweeps or "both"
	return sweeps == "both" or sweeps == kind
end

local function RingWanted()
	if testing then return true end
	if not db.ring then return false end
	return db.ringShow == "always" or fight
end

-- The trail: the last 12 pointer places, each fading out over 0.25 s and shrinking as it does. The newest place is
-- under the ring's own centre and is not drawn.
local function DrawTrail(x, y)
	local now = GetTime()
	trailHead = trailHead % TRAIL_POINTS + 1
	trailX[trailHead], trailY[trailHead], trailT[trailHead] = x, y, now
	for i = 1, TRAIL_POINTS do
		local point = trail.dots[i]
		local t = trailT[i]
		local age = t and (now - t) or TRAIL_TIME
		if i ~= trailHead and age < TRAIL_TIME then
			local a = TRAIL_ALPHA * (1 - age / TRAIL_TIME)
			local size = TRAIL_SIZE * (0.5 + a / 2)
			point:ClearAllPoints()
			point:SetPoint("CENTER", UIParent, "BOTTOMLEFT", trailX[i], trailY[i])
			point:SetSize(size, size)
			point:SetAlpha(a)
			point:Show()
		else
			point:Hide()
		end
	end
end

-- Per frame while the ring shows (and only then): the ring on the pointer, the trail behind it. A pointer that did not
-- move (same place, same scale) is not placed again, unless the trail is on: its points keep fading (audit C5).
local lastX, lastY, lastScale
local function FollowPointer(self)
	local x, y = GetCursorPosition()
	local scale = UIParent:GetEffectiveScale()
	if type(x) ~= "number" or type(y) ~= "number" or issecret(x) or issecret(y) or type(scale) ~= "number" or scale <= 0 then return end
	local trailing = trail and trail:IsShown()
	if x == lastX and y == lastY and scale == lastScale and not trailing then return end
	lastX, lastY, lastScale = x, y, scale
	x, y = x / scale, y / scale
	self:ClearAllPoints()
	self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
	if trail and trail:IsShown() then DrawTrail(x, y) end
end

local function SetUpSweep(cooldown, r, g, b, a)
	cooldown:SetSwipeTexture(RING_FILE)
	cooldown:SetSwipeColor(r, g, b, a)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	cooldown:SetHideCountdownNumbers(true)
	cooldown:SetReverse(false) -- the swipe is the time left: full at the start, draining clockwise
end

local function BuildRing()
	if ring then return end
	ring = CreateFrame("Frame", "SpookieUICursorRing", UIParent)
	ring:SetFrameStrata("TOOLTIP") -- on the pointer: over every window
	ring:EnableMouse(false)
	ring:SetSize(44, 44)
	ring.edge = ring:CreateTexture(nil, "BACKGROUND") -- a dark rim one unit outside the ring
	ring.edge:SetTexture(RING_FILE)
	ring.edge:SetVertexColor(0, 0, 0, 0.45)
	ring.edge:SetPoint("CENTER")
	ring.base = ring:CreateTexture(nil, "ARTWORK")
	ring.base:SetTexture(RING_FILE)
	ring.base:SetAllPoints()
	ring.gcd = CreateFrame("Cooldown", nil, ring)
	ring.gcd:SetAllPoints()
	SetUpSweep(ring.gcd, 1, 1, 1, GCD_WHITE_ALPHA)
	ring.cast = CreateFrame("Cooldown", nil, ring)
	SetUpSweep(ring.cast, CAST_GOLD[1], CAST_GOLD[2], CAST_GOLD[3], 1)
	ring:Hide()
	local follow = Guard(FollowPointer)
	ring:SetScript("OnShow", function(self)
		lastX, lastY, lastScale = nil, nil, nil -- placed again at once: it may have been anchored elsewhere meanwhile
		self:SetScript("OnUpdate", follow)
		follow(self)
	end)
	ring:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
	trail = CreateFrame("Frame", nil, UIParent)
	trail:SetFrameStrata("TOOLTIP")
	trail:EnableMouse(false)
	trail:SetAllPoints(UIParent)
	trail.dots = {}
	for i = 1, TRAIL_POINTS do
		local point = trail:CreateTexture(nil, "ARTWORK")
		point:SetTexture(TRAIL_FILE)
		point:Hide()
		trail.dots[i] = point
	end
	trail:Hide()
end

-- The base ring's colour from the range answer: plain answers by value, a secret one through the engine.
PaintRing = function(answer)
	if not ring then return end
	local r, g, b = Color(db.ringColor, 1, 1, 1)
	local or_, og, ob = Color(db.ringOutColor, 1, 0.25, 0.19)
	if issecret(answer) then
		ringState = "secret"
		ringIn = ringIn or CreateColor(r, g, b, RING_REST_ALPHA)
		ringOut = ringOut or CreateColor(or_, og, ob, RING_OUT_ALPHA)
		ringIn.r, ringIn.g, ringIn.b, ringIn.a = r, g, b, RING_REST_ALPHA
		ringOut.r, ringOut.g, ringOut.b, ringOut.a = or_, og, ob, RING_OUT_ALPHA
		ring.base:SetVertexColorFromBoolean(answer, ringIn, ringOut)
	elseif answer == false then
		ringState = false
		ring.base:SetVertexColor(or_, og, ob, RING_OUT_ALPHA)
	else
		ringState = answer == true and true or nil
		ring.base:SetVertexColor(r, g, b, RING_REST_ALPHA)
	end
end

local function LayoutRing()
	local size = db.ringSize or 44
	ring:SetSize(size, size)
	ring.edge:SetSize(size + 2, size + 2)
	local inset = size * 5 / 44 -- the mockup: the cast ring 5 inside the 44 ring
	ring.cast:ClearAllPoints()
	ring.cast:SetPoint("TOPLEFT", inset, -inset)
	ring.cast:SetPoint("BOTTOMRIGHT", -inset, inset)
	if not SweepOn("gcd") then ring.gcd:Clear() end
	if not SweepOn("cast") then ring.cast:Clear() ringCast = nil end
end

-- Built once the ring is on (hidden out of combat with "In combat": the sweeps of the cast that starts a fight run
-- before PLAYER_REGEN_DISABLED shows it).
local function UpdateRing()
	local wanted = RingWanted()
	if not (wanted or ring or db.ring) then return end
	BuildRing()
	LayoutRing()
	ring:SetShown(wanted)
	trail:SetShown(wanted and db.ringTrail and true or false)
	if not trail:IsShown() then
		for i = 1, TRAIL_POINTS do trail.dots[i]:Hide() trailT[i] = nil end
	end
	UpdateRange()
end

local function PlainNumber(value)
	if type(value) ~= "number" or issecret(value) then return nil end
	return value
end

-- The game's own GCD a moment after SENT: a duration object straight into the swipe (secret-safe; a zero one clears
-- the stand-in, e.g. after an off-GCD spell), else plain times when they can be read.
local function ReadGCD()
	if not (ring and SweepOn("gcd")) then return end
	if C_Spell.GetSpellCooldownDuration and ring.gcd.SetCooldownFromDurationObject then
		local ok, duration = pcall(C_Spell.GetSpellCooldownDuration, GCD_SPELL)
		if ok and type(duration) ~= "nil" and pcall(ring.gcd.SetCooldownFromDurationObject, ring.gcd, duration, true) then return end
	end
	local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
	if not (ok and type(info) == "table") then return end
	local start, length = PlainNumber(info.startTime), PlainNumber(info.duration)
	if not (start and length) then return end
	if length > 0 then
		lastGCD = length
		ring.gcd:SetCooldown(start, length)
	else
		ring.gcd:Clear()
	end
end

local function SpellCastTime(spell)
	if not PlainNumber(spell) then return 0 end
	local ok, info = pcall(C_Spell.GetSpellInfo, spell)
	local castTime = ok and type(info) == "table" and PlainNumber(info.castTime) or 0
	return castTime > 0 and castTime / 1000 or 0
end

-- The cast the inner sweep shows: a readable castGUID is kept to match its end; a secret one is not kept at all (false:
-- unknown, so any end of a player cast ends the sweep).
local function RememberCast(guid)
	if issecret(guid) or type(guid) ~= "string" then
		ringCast = false
	else
		ringCast = guid
	end
end

-- UNIT_SPELLCAST_SENT: both sweeps start now, the GCD as the usual 1.5 s until the game's own is read, the cast from
-- the spell's cast time. Auto Shot and other auto-repeat spells are left out (they are sent again every 0.5 s while
-- they cannot fire, and have no GCD).
local function RingSent(guid, spell)
	if not ring then return end
	if not PlainNumber(spell) or spell == AUTO_SHOT then return end
	local okRepeat, autoRepeat = pcall(C_Spell.IsAutoRepeatSpell, spell)
	if okRepeat and autoRepeat == true then return end
	local now = GetTime()
	if SweepOn("gcd") then
		ring.gcd:SetCooldown(now, lastGCD or GCD_STAND_IN)
		gcdReadToken = gcdReadToken + 1
		local token = gcdReadToken
		C_Timer.After(GCD_READ_DELAY, Guard(function() if token == gcdReadToken then ReadGCD() end end))
	end
	local castTime = SpellCastTime(spell)
	if SweepOn("cast") and castTime > 0 then
		ring.cast:SetCooldown(now, castTime)
		RememberCast(guid)
	end
end

-- UNIT_SPELLCAST_START: the cast as the client runs it (its own duration object when there is one).
local function RingCastStart(guid, spell)
	if not (ring and SweepOn("cast")) then return end
	local castTime = SpellCastTime(spell)
	if castTime <= 0 then return end
	RememberCast(guid)
	if UnitCastingDuration and ring.cast.SetCooldownFromDurationObject then
		local ok, duration = pcall(UnitCastingDuration, "player")
		if ok and type(duration) ~= "nil" and pcall(ring.cast.SetCooldownFromDurationObject, ring.cast, duration, true) then return end
	end
	ring.cast:SetCooldown(GetTime(), castTime)
end

-- The cast is over: the inner sweep goes. When both castGUIDs are readable the end must be the shown cast's (a refused
-- second spell fails with its own); when either cannot be read, any end of a player cast ends it. A secret is never
-- compared.
local function RingCastEnd(guid)
	if not ring then return end
	if type(ringCast) == "string" and not issecret(guid) and type(guid) == "string" then
		if guid ~= ringCast then return end
	end
	ringCast = nil
	ring.cast:Clear()
end

--------------------------------------------------------------------------------
-- Combat log
--------------------------------------------------------------------------------

local askedThisVisit = {} -- instance:difficulty -> true: asked in this session (until a /reload, or Forget)
local currentKey, currentName
local ask -- the question's frame, built the first time it is asked
local askDue -- { key, name }: the question came due in a fight and is put up when it ends
local quietLog = false -- the question's Always log says what it set in one chat line of its own (SetLogMode)
local Listen -- registers what the helpers need now (Events, below)

local function InstanceKey()
	local name, instanceType, difficultyID, _, _, _, _, instanceID = GetInstanceInfo()
	if instanceType ~= "party" and instanceType ~= "raid" then return nil end
	instanceID, difficultyID = Plain(instanceID, "number"), Plain(difficultyID, "number") or 0
	if not instanceID then return nil end
	return instanceID .. ":" .. difficultyID, Plain(name, "string") or "this instance"
end

local function Logging()
	local ok, on = pcall(LoggingCombat)
	return ok and on and true or false
end

local function StartLog(name)
	if Logging() then return end
	pcall(LoggingCombat, true)
	if Logging() then
		db.logStarted = true
		if not quietLog then ns.Print(("combat log on in %s (Logs\\WoWCombatLog.txt)."):format(name or "this instance")) end
	end
end

local function StopOurLog()
	if not db.logStarted then return end
	db.logStarted = false
	if Logging() then
		pcall(LoggingCombat, false)
		ns.Print("combat log off.")
	end
end

-- The question "Log combat in <dungeon>?" (0.99.107): a frame of our own with the look and the place of Blizzard's
-- popup, never a StaticPopup. A StaticPopup shown from addon code leaves a tainted entry in Blizzard's list of shown
-- dialogs (Blizzard_StaticPopup/StaticPopup.lua, the comment in StaticPopup_CollapseTable), and Blizzard's own code
-- that walks the list afterwards runs tainted: the Guild Control window was blocked for it twice, blamed on SpookieUI
-- (docs/FOREVER-RULEBOOK.md, "Dialogs, the panel manager ..."). The user, 2026-11-14: only the technique changes, it
-- looks and sits as before and must be answered, plus a small Don't ask again.
-- From Blizzard's source for this client (Blizzard_StaticPopup_Game/GameDialog.xml and GameDialog.lua,
-- Blizzard_StaticPopup/StaticPopup.lua):
--   * place: TOP of the screen frame, y -135, and each further popup hangs under the one before with no gap
--     (StaticPopup_SetUpPosition). Ours takes the first place, or hangs under the lowest of Blizzard's popups on
--     screen, by numbers read from StaticPopup1-4 (the live dump's four; never anchored to them) and from the dialogs
--     that StaticPopupSpecial_Show puts in the same slot (SPECIAL_POPUPS: the dungeon ready check, role checks,
--     invites). It never covers one
--     of them: while it is up the place is worked out again five times a second, so a popup that opens after ours
--     (Release Spirit, an invite, a resurrection) moves ours under it, and ours goes back up when it closes. Where
--     there is no room under them, it stays on the screen.
--   * look: 320 wide. The atlas UI-DialogBox-Background-Dark inset 7, under the atlas UI-DiamondDialogBox-Border over
--     the whole frame (GameDialogBaseMixin:OnLoad; GameDialogBackgroundTop in the live dump). The text in
--     UserScaledFontGameHighlight, 290 wide, 16 from the top; the buttons 9 under it, 10 apart, with the fonts
--     UserScaledFontGameNormal / Highlight / Disable, both as wide as the wider label + 20 and at least 120 x 21 (two
--     buttons that fit the 320: GetButtonSizeInfo; the template's 128 is its size before that); 16 under them. Those
--     font objects follow the game's Text size setting (canBeUserScaled, Blizzard_Fonts_Shared/Shared/
--     FontStyles.xml), so the sizes are measured from the text each time it shows (LayoutAsk).
--     The buttons are drawn with StaticPopupButtonTemplate's four files on plain buttons: the template itself
--     registers with Blizzard's text size manager and carries the popup's mixin (Widgets.Answers' dialog look,
--     2026-11-15: Log, the main answer, first in the gold font; Not here after it in the white one).
--   * sound: IG_MAINMENU_OPEN as it shows, IG_MAINMENU_CLOSE as it hides (GameDialogMixin:OnShow, OnHide).
-- It takes no keyboard (the player is walking into a dungeon) and Escape does not close it: it is not in
-- UISpecialFrames, so Blizzard's CloseAllWindows (Escape, dying, losing control, a loading screen) leaves it alone. It
-- stays until one of its buttons is clicked, the player leaves the instance or the option is no longer Ask.
local ASK_NAME = "SpookieUICombatLogAsk"
local ASK_TOP = -135
local ASK_WIDTH, ASK_TEXT_WIDTH, ASK_PAD = 320, 290, 16
local ASK_BUTTON_W, ASK_BUTTON_H, ASK_BUTTON_GAP, ASK_BUTTONS_Y, ASK_BUTTON_MARGIN = 120, 21, 10, 9, 20
local ASK_CHECK, ASK_CHECK_Y, ASK_FOOT = 20, 4, 10 -- Don't ask again: its box, the gap over it and under it
local ASK_BORDER, ASK_FILL = "UI-DiamondDialogBox-Border", "UI-DialogBox-Background-Dark"
local ASK_FOLLOW = 0.2 -- seconds between two looks at Blizzard's popups while the question is up
-- Blizzard's dialogs that take the same slot through StaticPopupSpecial_Show (Blizzard_StaticPopup/StaticPopup.lua:
-- StaticPopupSpecial_Show -> StaticPopup_SetUpPosition), every named caller in Blizzard's source for this client: the
-- dungeon ready check, role checks and polls, group, guild and battleground invites and the rest. Only read (shown,
-- bottom edge); a name this client lacks is skipped.
local SPECIAL_POPUPS = { "LFGDungeonReadyPopup", "LFDRoleCheckPopup", "LFGInvitePopup", "RolePollPopup",
	"LFGReadyCheckPopup", "LFGListApplicationDialog", "LFGListInviteDialog", "PVPReadyDialog", "PVPRoleCheckPopup",
	"PVPReadyPopup", "PVPFramePopup", "PetBattleQueueReadyFrame", "GuildInviteFrame", "QuickJoinRoleSelectionFrame",
	"AddFriendFrame", "FriendsFriendsFrame", "CreateBattleTagFrame", "BankCleanUpConfirmationPopup",
	"RecruitAFriendRecruitmentFrame", "WardrobeCustomSetEditFrame" }
ns.SpecialPopups = SPECIAL_POPUPS -- (Modules/Guide/MapCompanion.lua's question keeps clear of them too, 0.99.116)
local LOG_WHERE = "Change it under Combat > Helpers > Combat log > In instances."

-- The popup's own font object, which follows the Text size setting; the plain one should this client lack it.
local function PopupFont(name, plain)
	local font = _G[name]
	return type(font) == "table" and font or plain
end

-- Blizzard's first place, or under the lowest of Blizzard's popups on screen; where the screen has no room under
-- them, its bottom edge on the screen's. Set again only when it changed.
local function PlaceAsk()
	local y = ASK_TOP
	local top, scale = Plain(UIParent:GetTop(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
	if top and scale and scale > 0 then
		local function Above(popup)
			if type(popup) == "table" and popup.IsShown and Plain(popup:IsShown()) == true then
				local bottom, itsScale = Plain(popup:GetBottom(), "number"), Plain(popup:GetEffectiveScale(), "number")
				if bottom and itsScale then y = math.min(y, bottom * itsScale / scale - top) end
			end
		end
		for i = 1, 4 do Above(_G["StaticPopup" .. i]) end
		for _, name in ipairs(SPECIAL_POPUPS) do Above(_G[name]) end
		local screenBottom, height = Plain(UIParent:GetBottom(), "number"), Plain(ask:GetHeight(), "number")
		if screenBottom and height then y = math.max(y, screenBottom - top + height) end
	end
	if ask.y and math.abs(y - ask.y) < 0.01 then return end
	ask.y = y
	ask:ClearAllPoints()
	ask:SetPoint("TOP", UIParent, "TOP", 0, y)
end

-- While the question is up (its OnUpdate, and only then): Blizzard's popups come and go, ours keeps clear of them.
local function FollowPopups(self, elapsed)
	self.since = (self.since or 0) + elapsed
	if self.since < ASK_FOLLOW then return end
	self.since = 0
	PlaceAsk()
end

-- The sizes from the text as it is drawn now: both buttons as wide as the wider label + 20 (at least 120) and as high
-- as it needs (at least 21), the frame wider when two such buttons need it, as high as its rows.
local function LayoutAsk()
	local wide, high = ASK_BUTTON_W, ASK_BUTTON_H
	for _, button in ipairs({ ask.log, ask.notHere }) do
		local width, height = Plain(button.label:GetStringWidth(), "number"), Plain(button.label:GetStringHeight(), "number")
		if width then wide = math.max(wide, math.ceil(width) + ASK_BUTTON_MARGIN) end
		if height then high = math.max(high, math.ceil(height) + 9) end
	end
	ask.log:SetSize(wide, high)
	ask.notHere:SetSize(wide, high)
	ask.answers:Layout()
	local width = math.max(ASK_WIDTH, 2 * wide + ASK_BUTTON_GAP + 2 * ASK_PAD)
	ask.text:SetWidth(width - (ASK_WIDTH - ASK_TEXT_WIDTH))
	-- Don't ask again: the box and its label centred under the two answers; a click on the label ticks the box too.
	local labelWidth = math.ceil(Plain(ask.againLabel:GetStringWidth(), "number") or 80)
	ask.again:ClearAllPoints()
	ask.again:SetPoint("TOPLEFT", ask.text, "BOTTOM", -(ASK_CHECK + 2 + labelWidth) / 2, -(ASK_BUTTONS_Y + high + ASK_CHECK_Y))
	ask.again:SetHitRectInsets(0, -(2 + labelWidth), 0, 0)
	local textHeight = Plain(ask.text:GetStringHeight(), "number") or 12
	ask:SetSize(width, ASK_PAD + textHeight + ASK_BUTTONS_Y + high + ASK_CHECK_Y + ASK_CHECK + ASK_FOOT)
end

-- Ticked, the two answers are for every dungeon and raid: the option itself.
local function NameAskButtons()
	local always = ask.again:GetChecked()
	ask.log:SetText(always and "Always log" or "Log")
	ask.notHere:SetText(always and "Never log" or "Not here")
	LayoutAsk()
end

-- Always log / Never log: the option, set as its row on the page sets it (ns.SetOption: the refresh starts or stops
-- the log and listens for what the mode needs - with Never the helpers may have nothing left on), the open page and
-- the menu redrawn, and one chat line that says where it is.
local function SetLogMode(mode)
	quietLog = true
	ns.SetOption(MODULE_ID, "combatLog", mode)
	quietLog = false
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
	if mode == "always" then
		ns.Print("combat log: now always on in dungeons and raids (Logs\\WoWCombatLog.txt). " .. LOG_WHERE)
	else
		ns.Print("combat log: now never on in dungeons and raids, and no more questions. " .. LOG_WHERE)
	end
end

-- Log / Not here: kept for this instance and difficulty; Log starts it if the player is still there.
local function AnswerAsk(yes)
	local key, name, always = ask.key, ask.name, ask.again:GetChecked()
	ask:Hide()
	if not (key and db) then return end -- the self-test's stand-in: no answer is kept
	if always then
		SetLogMode(yes and "always" or "never")
	else
		db.logAnswers[key] = yes
		if yes and currentKey == key then StartLog(name) end
	end
end


local function BuildAsk()
	if ask then return end
	ask = CreateFrame("Frame", ASK_NAME, UIParent)
	ask:SetFrameStrata("DIALOG")
	ask:SetToplevel(true)
	ask:EnableMouse(true) -- over itself only, and no keyboard
	ask:SetWidth(ASK_WIDTH)
	ask:Hide()
	if C_Texture.GetAtlasInfo(ASK_BORDER) and C_Texture.GetAtlasInfo(ASK_FILL) then
		local fill = ask:CreateTexture(nil, "BACKGROUND", nil, -7)
		fill:SetAtlas(ASK_FILL)
		fill:SetPoint("TOPLEFT", 7, -7)
		fill:SetPoint("BOTTOMRIGHT", -7, 7)
		local border = ask:CreateTexture(nil, "BACKGROUND", nil, -4)
		border:SetAtlas(ASK_BORDER)
		border:SetAllPoints()
	else
		-- Should this client lack either atlas: Blizzard's older dialog border, as the Wowhead link's dialog has it
		-- (Modules/QoL/Quests.lua).
		CreateFrame("Frame", nil, ask, "DialogBorderTemplate"):SetAllPoints()
	end
	ask.text = ask:CreateFontString(nil, "ARTWORK")
	ask.text:SetFontObject(PopupFont("UserScaledFontGameHighlight", GameFontHighlight))
	ask.text:SetPoint("TOP", 0, -ASK_PAD)
	ask.text:SetWidth(ASK_TEXT_WIDTH)
	-- The answers (docs/DESIGN.md 4 "Answers"): Log first, on the left, in the popup's gold; Not here after it, white.
	ask.answers = ns.Widgets.Answers(ask, { look = "dialog", main = "Log", other = "Not here", gap = ASK_BUTTON_GAP,
		width = ASK_BUTTON_W, height = ASK_BUTTON_H,
		onMain = Guard(function() AnswerAsk(true) end), onOther = Guard(function() AnswerAsk(false) end) })
	ask.answers:SetPoint("TOP", ask.text, "BOTTOM", 0, -ASK_BUTTONS_Y)
	ask.log, ask.notHere = ask.answers.main, ask.answers.other
	-- Don't ask again: Blizzard's check box at its small size and a small grey label of ours (the template's own
	-- stays empty), placed by LayoutAsk.
	ask.again = CreateFrame("CheckButton", nil, ask, "UICheckButtonTemplate")
	ask.again:SetSize(ASK_CHECK, ASK_CHECK)
	ask.againLabel = ask:CreateFontString(nil, "ARTWORK")
	ask.againLabel:SetFontObject(PopupFont("UserScaledFontGameDisableSmall", GameFontDisableSmall))
	ask.againLabel:SetPoint("LEFT", ask.again, "RIGHT", 2, 0)
	ask.againLabel:SetText("Don't ask again")
	ask.again:SetScript("OnClick", Guard(function(self)
		PlaySound(self:GetChecked() and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		NameAskButtons()
	end))
	local follow = Guard(FollowPopups)
	ask:SetScript("OnShow", function(self)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPEN)
		self.since = 0
		self:SetScript("OnUpdate", follow)
	end)
	ask:SetScript("OnHide", function(self)
		PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE)
		self:SetScript("OnUpdate", nil)
	end)
end

-- key nil: the self-test's stand-in, which keeps no answer. One that is up for this instance already stays as it is.
local function ShowAsk(key, name)
	BuildAsk()
	if ask:IsShown() and ask.key == key and ask.name == name then return ask end
	ask.key, ask.name = key, name
	ask.text:SetText(("Log combat in %s?"):format(name or "this instance"))
	ask.again:SetChecked(false)
	NameAskButtons()
	PlaceAsk()
	ask:Show()
	return ask
end

-- The question goes with no answer: the player left, or the option is no longer Ask.
local function DropAsk()
	askDue = nil
	if ask and ask.key then ask:Hide() end
end

-- The fight is over: the question that waited for it (Listen heard its end), if it still stands.
local function AskNow()
	local due = askDue
	if not due then return end
	askDue = nil
	if db.combatLog == "ask" and currentKey == due.key and db.logAnswers[due.key] == nil then ShowAsk(due.key, due.name) end
end

local function UpdateLog()
	local key, name = InstanceKey()
	currentKey, currentName = key, name
	local mode = db.combatLog
	local answer = key and db.logAnswers[key]
	-- The question stands only in the instance it asks about, while Ask is chosen and has no answer there.
	local open = ask and ask:IsShown() and ask.key or (askDue and askDue.key)
	if open and not (mode == "ask" and key == open and answer == nil) then DropAsk() end
	if not key then
		StopOurLog()
		return
	end
	if mode == "always" then
		StartLog(name)
	elseif mode == "ask" then
		if answer == true then
			StartLog(name)
		elseif answer == nil and not askedThisVisit[key] then
			askedThisVisit[key] = true
			-- Never put up over a fight: one that is on is waited out.
			if InCombatLockdown() then askDue = { key = key, name = name } else ShowAsk(key, name) end
		end
	end
end

local function ForgetAnswers()
	local settings = db or ns.GetDB(MODULE_ID) -- the page's button works before the helpers started too (lazy start)
	if not settings then return end
	settings.logAnswers = {}
	askedThisVisit = {}
	ns.Print("combat log answers forgotten: every dungeon and raid asks again.")
end

--------------------------------------------------------------------------------
-- Debuff sounds
--------------------------------------------------------------------------------

local soundIDs = {}
local soundsFor, soundsFailed = nil, false -- the settings the registrations were made for; a refusal on the way

local function UnregisterSounds()
	if C_UnitAuras and C_UnitAuras.RemoveAuraSound then
		for _, id in ipairs(soundIDs) do pcall(C_UnitAuras.RemoveAuraSound, id) end
	end
	soundIDs = {}
end

local function SoundInfo(spellID, sound)
	local info = { unitToken = "player", spellID = spellID, outputChannel = "Master", throttleSeconds = 1 }
	if type(sound) == "number" then info.soundFileID = sound else info.soundFileName = sound end
	return info
end

-- Every enabled type's spells, once each. Stops at the first refusal (a restriction is on; tried again when it ends).
local function SoundSettings()
	local parts = {}
	for _, kind in ipairs(DEBUFF_TYPES) do
		local key = kind:lower()
		parts[#parts + 1] = tostring(db and db[key]) .. "=" .. tostring(db and db[key .. "Sound"])
	end
	return table.concat(parts, ",")
end

local function RegisterSounds()
	UnregisterSounds()
	soundsFor, soundsFailed = SoundSettings(), false
	local data = ns.Data and ns.Data.DebuffSounds
	if not (db and data and C_UnitAuras and C_UnitAuras.AddAuraSound and Enum.UnitAuraSoundTrigger) then return 0 end
	local trigger = Enum.UnitAuraSoundTrigger.Added
	for _, kind in ipairs(DEBUFF_TYPES) do
		local key = kind:lower()
		local sound = db[key .. "Sound"]
		if db[key] and sound and sound ~= 0 then
			for _, spellID in ipairs(data[kind] or {}) do
				local ok, id = pcall(C_UnitAuras.AddAuraSound, trigger, SoundInfo(spellID, sound))
				if not ok then soundsFailed = true return #soundIDs end
				if type(id) == "number" then soundIDs[#soundIDs + 1] = id end
			end
		end
	end
	return #soundIDs
end

-- From Refresh: registered again only when the sound settings changed or the last registration was refused.
local function UpdateSounds()
	if soundsFailed or soundsFor ~= SoundSettings() then RegisterSounds() end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local RING_CAST_ENDS = { UNIT_SPELLCAST_STOP = true, UNIT_SPELLCAST_FAILED = true, UNIT_SPELLCAST_FAILED_QUIET = true,
	UNIT_SPELLCAST_INTERRUPTED = true, UNIT_SPELLCAST_SUCCEEDED = true }

local function FightWanted() return (db.dot or db.timer or db.ring or db.cursor) and true or false end
local function LogWanted() return (db.combatLog or "never") ~= "never" end

-- Each event only while a helper that needs it is on, and for two things the module still owes after going off: the
-- fight's end while it holds the player's cursor setting, the leaving of an instance while a log it started runs.
-- The fight's end too while the combat log's question waits for it (AskNow).
Listen = function()
	events:UnregisterAllEvents()
	if FightWanted() or ClipHeld() or (askDue and InCombatLockdown()) then
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
	end
	if LogWanted() or db.logStarted then
		events:RegisterEvent("PLAYER_ENTERING_WORLD")
		events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	end
	if db.dot or db.ring then events:RegisterEvent("PLAYER_TARGET_CHANGED") end
	if (db.poison or db.disease or db.curse) and C_EventUtils and C_EventUtils.IsEventValid
		and C_EventUtils.IsEventValid("ADDON_RESTRICTION_STATE_CHANGED") then
		events:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
	end
	-- Your own casts start the cursor ring's sweeps.
	if db.ring and (db.ringSweeps or "both") ~= "none" then
		for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
			"UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED" }) do
			events:RegisterUnitEvent(event, "player")
		end
	end
end

events:SetScript("OnEvent", Guard(function(_, event, a, b, c, d)
	if event == "UNIT_SPELLCAST_SENT" then -- unit, target, castGUID, spellID
		RingSent(c, d)
	elseif event == "UNIT_SPELLCAST_START" then -- unit, castGUID, spellID
		RingCastStart(b, c)
	elseif RING_CAST_ENDS[event] then
		RingCastEnd(b)
	elseif event == "PLAYER_REGEN_DISABLED" then
		fight = true
		ClipOn()
		StartTimer()
		if timerMover then timerMover:Hide() end
		UpdateDot()
		UpdateRing()
	elseif event == "PLAYER_REGEN_ENABLED" then
		fight = false
		ClipRestore()
		StopTimer()
		UpdateDot()
		UpdateRing()
		AskNow() -- the combat log's question, if it waited for this
		Listen() -- a cursor setting given back, or the question asked, drops what it alone was listening for
	elseif event == "PLAYER_TARGET_CHANGED" then
		UpdateDot()
	elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
		UpdateLog()
		Listen() -- a log of ours stopped now drops what it alone was listening for
	elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
		local inactive = Enum.AddOnRestrictionState and Enum.AddOnRestrictionState.Inactive or 0
		if b == inactive then RegisterSounds() end
	end
end))

local function Refresh(settings)
	db = settings
	if type(db.logAnswers) ~= "table" then db.logAnswers = {} end
	fight = InCombatLockdown() and true or false
	if not db.cursor and not fight then ClipRestore() end
	UpdateDot()
	UpdateRing()
	if fight and db.timer and not startedAt then
		StartTimer() -- in a fight already (a /reload in combat, or switched on mid-fight): timed from now
	elseif startedAt and not db.timer then
		StopTimer(true) -- switched off mid-fight: the timer goes now
	end
	LayoutTimer()
	UpdateSounds()
	-- Never (or reset) inside an instance: a log we started stops now and the question goes; else the instance is
	-- asked about now.
	if LogWanted() then
		UpdateLog()
	else
		StopOurLog()
		DropAsk()
	end
	Listen() -- last: what the cursor and the log still owe is known now
end

-- Lazy start (Core.lua def.Start): the dot, the timer and the ring are each built the first time they are wanted; the
-- start carries the old settings over and gives back a cursor setting a crashed session left held.
local function Start(settings)
	db = settings
	MigrateClip()
	MigrateTimer()
	-- The game closed (or crashed) in combat: the player's own cursor setting comes back now.
	if not InCombatLockdown() then ClipRestore() end
end

ns.CombatHelpers = {
	Dot = function() return dot end,
	DotState = function() return dotState end,
	Paint = PaintDot, -- a range answer painted as if the game gave it (self-tests: the red dot)
	-- The combat log's question with a stand-in instance, for the self-test's screenshot (no answer is kept from it).
	-- Its frame: text, log, notHere, again (the Don't ask again box), againLabel.
	ShowLogPopup = function(name) return ShowAsk(nil, name or "The Deadmines") end,
	HideLogPopup = function() if ask then ask:Hide() end end,
	LogAsk = function() return ask end, -- docs/harness/wave1a.lua, wave1spec.lua
	LogAnswers = function() return db and db.logAnswers end,
	UpdateDot = UpdateDot,
	AskRange = AskRange,
	Ranging = function() return rangeTicker ~= nil end,
	Timer = function() return timer end,
	TimerTicking = function() return timerTicker ~= nil end,
	Clock = Clock,
	ForgetAnswers = ForgetAnswers,
	SoundCount = function() return #soundIDs end,
	Events = function() return events end, -- docs/harness/masters1.lua: what Listen() registered
	SetTesting = function(on)
		testing = on and true or false
		-- Test mode shows the helpers while they are off too: before the start with the saved settings, read fresh.
		if not ns.Started(MODULE_ID) then db = ns.GetDB(MODULE_ID) end
		if db then UpdateDot() LayoutTimer() UpdateRing() end
	end,
	-- Cursor ring (wave 2; Tests/Wave2A.lua, docs/harness/wave2a.lua)
	Ring = function() return ring end,
	Trail = function() return trail end,
	RingState = function() return ringState end,
	PaintRing = function(answer) PaintRing(answer) end, -- a range answer painted as if the game gave it
	UpdateRing = function() if db then UpdateRing() end end,
	TimerDefault = TIMER_DEFAULT,
	MigrateTimer = function() if db then MigrateTimer() end end,
	-- Both sweeps as a cast would start them (gcd and cast in seconds; nil leaves that one alone).
	RingSample = function(gcd, castTime)
		if not ring then return end
		local now = GetTime()
		if gcd then ring.gcd:SetCooldown(now, gcd) end
		if castTime then ring.cast:SetCooldown(now, castTime) end
	end,
}

-- Every helper off: a fresh install's (Off) helpers, and what the helpers became where the module switch was off
-- (0.89.4). The combat log's off is Never.
local GATED = { dot = false, ring = false, cursor = false, timer = false, combatLog = "never", poison = false, disease = false, curse = false }

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Helpers",
	neutral = GATED,
	defaults = {
		dot = true, dotShow = "combat", dotSize = 6, dotOpacity = 80, dotColor = { 1, 1, 1 }, dotOutColor = { 1, 0.13, 0.13 },
		timer = true, timerFont = Style.GAME_FONT, timerSize = 14, timerOutline = "thin", timerAfter = "fade", timerChat = false,
		timerPoint = false, -- false: centre 0, -144 (wave 2; wave 1 had -190); else { x, y } of its centre from the screen's centre
		cursor = true, -- the player's ClipCursor value while we hold it on: SpookieUIDB.cvarBackup (Modules/QoL/CVarBackup.lua)
		-- Cursor ring (wave 2): on in Spookie's setup; the trail off for everyone.
		ring = true, ringShow = "combat", ringSize = 44, ringSweeps = "both",
		ringColor = { 1, 1, 1 }, ringOutColor = { 1, 0.25, 0.19 }, ringTrail = false,
		combatLog = "ask", logAnswers = {}, logStarted = false, -- logStarted is a record (Core.lua ns.RECORDS): kept by a Reset
		-- Debuff sounds: off for everyone (wave 1 decision); a sound file id each (UI/AlertStack.lua SoundChoices).
		poison = false, disease = false, curse = false,
		poisonSound = 567397, diseaseSound = 567397, curseSound = 567397,
	},
	Start = Start,
	-- Active while a helper is on, and at a login that still owes the player something: a cursor setting held by a
	-- session that ended in combat, a combat log it started.
	Active = function(settings) return AnyOn(settings) or settings.logStarted == true or ClipHeld() end,
	Refresh = Refresh,
})

-- 0.89.4 (plan 2026-10-12 Task 22): the module's switch retires; each helper is its own switch. A helper that did
-- nothing while the switch was off goes off. Before, a fresh install (Off) had the dot, timer, cursor, ring and Ask
-- on under the switch that was off; Quality of life (the preset over Off's) had the switch on with them.
local OLD_HELPERS = { dot = true, ring = true, cursor = true, timer = true, combatLog = "ask", poison = false, disease = false, curse = false }
ns.Migrations.Split({ id = "helpersRowsSplit", ver = "0.89.4", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = GATED, oldDefaults = { spookie = OLD_HELPERS, neutral = OLD_HELPERS, qol = OLD_HELPERS } })

ns.modules[MODULE_ID].test = {
	Start = function() ns.CombatHelpers.SetTesting(true) end,
	Stop = function() ns.CombatHelpers.SetTesting(false) end,
	-- The test contract (plan 2026-10-19 Task 7): the dot, the combat timer or the cursor ring on screen for the test.
	Shown = function()
		if not testing then return false end
		return ((dot and dot:IsShown()) or (timer and timer:IsShown()) or (ring and ring:IsShown())) and true or false
	end,
}

-- The one move mode (UI/MoveMode.lua): the combat timer with its sample "0:42", saved as its centre (db.timerPoint).
ns.MoveMode.Register("combatTimer", {
	quick = { { key = "timerSize", label = "Text size" }, "timerAfter" }, size = "timerSize",
	label = "Combat timer", module = MODULE_ID, keys = { "timerPoint" }, default = TIMER_DEFAULT,
	enabled = function() return db and db.timer and true or false end,
	frame = function() if db then BuildTimer() end return timer end,
	sample = function(on)
		shared = on and true or false
		if db then LayoutTimer() end
	end,
	save = function()
		SaveTimerPoint()
		PlaceTimer()
	end,
})

local function Choices(list)
	local out = {}
	for _, pair in ipairs(list) do out[#out + 1] = { value = pair[1], label = pair[2] } end
	return out
end

local function SoundRow(kind)
	local key = kind:lower()
	return { key = key, label = kind, type = "check",
		preview = function() local settings = db or ns.GetDB(MODULE_ID) ns.AlertStack.PlaySound(settings and settings[key .. "Sound"]) end,
		tip = "A sound when a " .. key .. " lands on you, in combat too.",
		with = {
			{ key = key .. "Sound", label = "", type = "select", width = 150, choices = function() return ns.AlertStack.SoundChoices(false) end,
				dependsOn = key },
		} }
end

ns.modules[MODULE_ID].page = {
	search = "crosshair center centre dot melee range combat timer clock cursor clip window ring gcd global cooldown cast sweep trail combat log logging warcraftlogs debuff sound poison disease curse",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = function(settings) return settings.timer and true or false end,
			tip = "Drag the combat timer; the dot stays at the screen's center.", moveMode = true,
			onClick = function()
				if InCombatLockdown() then return end
				unlocked = not unlocked
				if db then LayoutTimer() end
			end },
	},
	footer = "Move places the combat timer; the ring stays on your pointer  \194\183  Right-click a row for its default",
	sections = {
		{ title = "Center dot", options = {
			{ key = "dot", label = "Center dot", type = "check" },
			{ key = "dotShow", label = "Show", type = "choice", dependsOn = "dot",
				choices = Choices({ { "combat", "In combat" }, { "target", "With a target" }, { "always", "Always" } }) },
			{ key = "dotSize", label = "Size", type = "slider", min = 2, max = 16, step = 1, dependsOn = "dot" },
			{ key = "dotOpacity", label = "Opacity", type = "slider", min = 10, max = 100, step = 5, unit = "%", dependsOn = "dot" },
			{ key = "dotColor", label = "In range", type = "color", dependsOn = "dot",
				tip = "Red when a hostile target is out of melee. Checked only while you have a hostile target.",
				with = {
					{ key = "dotOutColor", label = "Out of melee", type = "color", dependsOn = "dot" },
				} },
		} },
		{ title = "Combat timer", options = {
			{ key = "timer", label = "Combat timer", type = "check" },
			{ key = "timerFont", label = "Font", type = "select", width = 150, choices = Style.GetFonts, dependsOn = "timer",
				with = {
					{ key = "timerSize", label = "Size", type = "slider", min = 8, max = 32, step = 1, dependsOn = "timer" },
					{ key = "timerOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "timer" },
				} },
			{ key = "timerAfter", label = "After combat", type = "choice", dependsOn = "timer",
				choices = Choices({ { "fade", "Fade" }, { "keep", "Keep" } }), tip = "Fade: gray for 3 seconds, then gone. Keep: stays, gray, until the next fight." },
			{ key = "timerChat", label = "Time in chat", type = "check", dependsOn = "timer" },
		} },
		-- Wave 2: the cursor ring under the game setting, one option per row (docs/mockups/wave2.html, Options > Helpers).
		{ title = "Cursor", rows = {
			{ "cursor" }, { "ring" }, { "ringShow" }, { "ringSize" }, { "ringSweeps" }, { "ringColor" }, { "ringTrail" },
		}, options = {
			{ key = "cursor", label = "Keep in window in combat", type = "check", gameSetting = true, note = "Game setting",
				tip = "The game's Lock cursor to window setting, on for the fight; yours comes back after it." },
			{ key = "ring", label = "Cursor ring", type = "check",
				tip = "A ring on your pointer: the global cooldown sweeps its outside, your cast its inside. Red while a hostile target is out of melee." },
			{ key = "ringShow", label = "Show", type = "choice", dependsOn = "ring",
				choices = Choices({ { "combat", "In combat" }, { "always", "Always" } }) },
			{ key = "ringSize", label = "Size", type = "slider", min = 24, max = 80, step = 2, dependsOn = "ring" },
			{ key = "ringSweeps", label = "Sweeps", type = "choice", dependsOn = "ring",
				choices = Choices({ { "both", "GCD and cast" }, { "gcd", "GCD" }, { "cast", "Cast" }, { "none", "None" } }) },
			{ key = "ringColor", label = "Ring", type = "color", dependsOn = "ring",
				with = {
					{ key = "ringOutColor", label = "Out of melee", type = "color", dependsOn = "ring" },
				} },
			{ key = "ringTrail", label = "Trail", type = "check", dependsOn = "ring" },
		} },
		{ title = "Combat log", side = true, options = {
			{ key = "combatLog", label = "In instances", type = "choice",
				choices = Choices({ { "always", "Always" }, { "ask", "Ask" }, { "never", "Never" } }),
				tip = "Dungeons and raids. Ask: once per dungeon and difficulty, on entering; your answer is kept. Logging we started stops when you leave." },
			{ label = "Saved answers", type = "button", text = "Forget", onClick = ForgetAnswers,
				enabledIf = function(settings) return settings.combatLog == "ask" end,
				tip = "The answers Ask has kept, one per dungeon and difficulty." },
		} },
		{ title = "Debuff sounds", meta = "Play in combat too", metaColor = "muted", options = {
			SoundRow("Poison"),
			SoundRow("Disease"),
			SoundRow("Curse"),
		} },
	},
}
