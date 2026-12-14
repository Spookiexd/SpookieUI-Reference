-- Combat > GCD tracker (wave 2, docs/mockups/wave2.html "Focus, GCD, ring" and the GCD tracker page): your casts
-- leave the player cast bar's left end and scroll left, 4 s across 220 units (Length changes the time, not the
-- width). A cast that follows the one before within 0.3 s (and never closer than an icon's width, so two icons never
-- overlap) takes the lane above: off-GCD casts such as Blood Fury. Under the icons an activity line: gold while a cast
-- runs, white while the global cooldown runs, nothing where nothing was pressed. After a fight longer than 10 s one
-- chat line: how long nothing was cast or on the GCD, its share of the fight, and the longest gap.
-- 0.77.6 (in game, a hunter auto-shooting: "Fight 0:22 - idle 22.3 s (100 %)"): a swing counts as activity too - each
-- PLAYER_SWING (melee or ranged; rulebook "PLAYER_SWING is the shot itself") and each Auto Shot / Shoot that goes off
-- (UNIT_SPELLCAST_SUCCEEDED 75 / 5019, the same frame) is busy until the next swing may go (its plain duration; a secret
-- or missing one: the last plain one of that kind, else the ranged weapon's speed, else 2 s). The combat log is off
-- limits on Forever (rulebook "Combat log is off limits"). Swings are never drawn on the strip.
-- 0.78.1 (in game on 0.78.0, a level-30 hunter auto-shooting a whole fight with a gun: still "idle 13.8 s (100 %)"):
-- the swing events above never reached this frame in that fight, or came with a payload Plain() threw away (a secret
-- swing type / spell ID). Activity now rests on the two auto toggles, whose events carry no payload at all (rulebook
-- "PLAYER_SWING is the shot itself": START/STOP_AUTOREPEAT_SPELL fire with none): from START_AUTOREPEAT_SPELL to
-- STOP_AUTOREPEAT_SPELL (Auto Shot, Shoot) you are busy, retries while moving or out of range included; from
-- PLAYER_ENTER_COMBAT to PLAYER_LEAVE_COMBAT (the auto attack toggle) too, cut while a plain main-hand
-- PLAYER_SWING_RANGE_UPDATE says the target is out of reach. The swings still count (a secret swing type too).
-- /spookie downtimeprobe prints which of these events fired around the last fight and what each source added.
--
-- Motion: the scroll is time, so it is linear and engine-driven - each icon and each line piece gets one
-- AnimationGroup of Translations (cumulative in order, as Blizzard's InterruptShakeAnim relies on) and two Alphas: in
-- over 120 ms while already moving, out over the last 300 ms. No Lua runs per frame. Reduce motion: no animation;
-- a 0.5 s ticker (only while something is on the strip) moves everything in steps.
-- Your own casts only, never secret. The global cooldown's length is C_Spell.GetSpellCooldown(61304) when it is a
-- plain number; its isActive (NeverSecret) says whether a cast started one at all; a secret length counts as the
-- class's usual 1.5 s (1 s for rogues) - unless a GCD we know of still runs (an off-GCD cast in combat), then none.
-- Only casts you pressed: a START / SUCCEEDED is drawn when it matches a UNIT_SPELLCAST_SENT (by castGUID; a secret
-- one: a SENT within the last 1.5 s); a triggered spell (no SENT of its own) is not, and starts no GCD.
-- With "In combat" the strip is hidden out of a fight: the last 2 s of casts are kept and drawn at their true age when
-- it shows, so the cast that starts the fight is on it.
local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "gcdTracker"
local Guard = ns.Guard("GCD tracker")
local issecret = issecretvalue or function() return false end

local db
local unlocked, testing = false, false
local shared = false -- the one move mode shows its sample (UI/MoveMode.lua)
local strip, mover, previewStrip
local fight, fightStart = false, nil
local hideToken = 0
local stepTicker, fakeTicker

local WIDTH = 220
local OFF_GCD_WINDOW = 0.3
local GCD_SPELL = 61304
local SKIP = { [75] = true, [5019] = true, [6603] = true } -- Auto Shot, Shoot, Auto Attack: not pressed
local AUTO_RANGED = { [75] = true, [5019] = true } -- Auto Shot, Shoot (a wand): a ranged swing that went off
local SWING_RANGED = 2 -- PLAYER_SWING's swingType: 0 main hand, 1 off hand, 2 ranged
local SWING_STAND_IN, SWING_MAX = 2, 6 -- seconds: a swing's length when none can be read; never longer than this
local CAST_COLOR = { 0.965, 0.761, 0.165, 1 }
local GCD_COLOR = { 1, 1, 1, 0.7 }
local SENT_MATCH = 1.5 -- seconds: a SUCCEEDED with a secret castGUID counts as pressed only this soon after a SENT
local SENT_KEEP = 3 -- seconds a SENT is kept to match its SUCCEEDED by castGUID
local RECENT_KEEP = 2 -- seconds of casts kept while the strip is hidden (drawn when it shows)

local Plain = ns.Plain

-- Lazy start (Core.lua def.Start): db is nil until the tracker was on. The options preview and the self-test's stand-in
-- strip draw before that, with the saved settings.
local function Settings() return db or (SpookieUIDB and ns.GetDB(MODULE_ID)) end

local function Length() local s = Settings() return (s and s.length) or 4 end
local function Speed() return WIDTH / Length() end
local function IconSize() local s = Settings() return (s and s.iconSize) or 20 end
local function LaneY(lane) return 6 + (lane == 1 and (IconSize() + 2) or 0) end

local function DefaultGcd()
	local _, class = UnitClass("player")
	return Plain(class, "string") == "ROGUE" and 1.0 or 1.5
end

--------------------------------------------------------------------------------
-- Downtime (pure; docs/harness/wave2b.lua checks it)
--------------------------------------------------------------------------------

-- spans: { { from, to }, ... } in seconds; the fight from t0 to t1. Returns idle seconds, idle percent (whole),
-- the longest gap, and the busy seconds. Overlaps count once; what lies outside the fight is cut off.
local function Downtime(spans, t0, t1)
	local length = t1 - t0
	if length <= 0 then return 0, 0, 0, 0 end
	local list = {}
	for _, span in ipairs(spans or {}) do
		local from, to = math.max(span[1], t0), math.min(span[2], t1)
		if to > from then list[#list + 1] = { from, to } end
	end
	table.sort(list, function(a, b) return a[1] < b[1] end)
	local busy, longest, cursor = 0, 0, t0
	for _, span in ipairs(list) do
		if span[1] > cursor then longest = math.max(longest, span[1] - cursor) end
		if span[2] > cursor then
			busy = busy + span[2] - math.max(span[1], cursor)
			cursor = span[2]
		end
	end
	longest = math.max(longest, t1 - cursor)
	local idle = length - busy
	return idle, math.floor(idle / length * 100 + 0.5), longest, busy
end

local function Clock(seconds)
	seconds = math.max(0, math.floor(seconds + 0.5))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function SummaryLine(spans, t0, t1)
	local idle, percent, longest = Downtime(spans, t0, t1)
	return ("Fight %s - idle %.1f s (%d %%), longest gap %.1f s."):format(Clock(t1 - t0), idle, percent, longest)
end

--------------------------------------------------------------------------------
-- The strip
--------------------------------------------------------------------------------

local function NewStrip(parent)
	local s = CreateFrame("Frame", nil, parent)
	s:SetClipsChildren(true)
	s.track = s:CreateTexture(nil, "BACKGROUND")
	s.track:SetColorTexture(0, 0, 0, 0.45)
	s.track:SetPoint("BOTTOMLEFT", 0, 1)
	s.track:SetPoint("BOTTOMRIGHT", 0, 1)
	s.track:SetHeight(3)
	-- No "now" line at the right end (until 0.87.33 a gold 1-unit line: the user had it taken out, 2026-10-11).
	s.free, s.live, s.freeSegs, s.liveSegs = {}, {}, {}, {}
	s.lastSpawn = { [0] = -math.huge, [1] = -math.huge }
	return s
end

local function SizeStrip(s)
	s:SetSize(WIDTH, 2 * IconSize() + 10)
end

local function Release(s, icon)
	if icon.group then icon.group:Stop() end
	icon:Hide()
	for i = #s.live, 1, -1 do if s.live[i] == icon then table.remove(s.live, i) break end end
	s.free[#s.free + 1] = icon
end

local function ReleaseSeg(s, seg)
	if seg.group then seg.group:Stop() end
	seg:Hide()
	for i = #s.liveSegs, 1, -1 do if s.liveSegs[i] == seg then table.remove(s.liveSegs, i) break end end
	s.freeSegs[#s.freeSegs + 1] = seg
end

local function NewIcon(s)
	local icon = CreateFrame("Frame", nil, s)
	icon.edge = icon:CreateTexture(nil, "BACKGROUND")
	icon.edge:SetColorTexture(0, 0, 0, 1)
	icon.edge:SetPoint("TOPLEFT", -1, 1)
	icon.edge:SetPoint("BOTTOMRIGHT", 1, -1)
	icon.tex = icon:CreateTexture(nil, "ARTWORK")
	icon.tex:SetAllPoints()
	icon.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local group = icon:CreateAnimationGroup()
	icon.moveIn = group:CreateAnimation("Translation")
	icon.moveIn:SetOrder(1)
	icon.fadeIn = group:CreateAnimation("Alpha")
	icon.fadeIn:SetOrder(1)
	icon.fadeIn:SetFromAlpha(0)
	icon.fadeIn:SetToAlpha(1)
	icon.fadeIn:SetDuration(0.12)
	icon.fadeIn:SetSmoothing("OUT")
	icon.move = group:CreateAnimation("Translation")
	icon.move:SetOrder(2)
	icon.moveOut = group:CreateAnimation("Translation")
	icon.moveOut:SetOrder(3)
	icon.fadeOut = group:CreateAnimation("Alpha")
	icon.fadeOut:SetOrder(3)
	icon.fadeOut:SetFromAlpha(1)
	icon.fadeOut:SetToAlpha(0)
	icon.fadeOut:SetDuration(0.3)
	icon.fadeOut:SetSmoothing("IN")
	group:SetScript("OnFinished", Guard(function() Release(s, icon) end))
	icon.group = group
	return icon
end

local function NewSeg(s)
	local seg = s:CreateTexture(nil, "ARTWORK")
	seg:SetHeight(3)
	local group = seg:CreateAnimationGroup()
	seg.move = group:CreateAnimation("Translation")
	group:SetScript("OnFinished", Guard(function() ReleaseSeg(s, seg) end))
	seg.group = group
	return seg
end

-- Reduce motion: everything on the strip moves in 0.5 s steps; the ticker runs only while something is there.
local function StepAll()
	for _, s in ipairs({ strip, previewStrip }) do
		if s and not s.static then
			local now = GetTime()
			for i = #s.live, 1, -1 do
				local icon = s.live[i]
				local age = now - icon.born
				if age >= Length() then Release(s, icon) else
					icon:ClearAllPoints()
					icon:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -math.floor(age * Speed()), LaneY(icon.lane))
				end
			end
			for i = #s.liveSegs, 1, -1 do
				local seg = s.liveSegs[i]
				local age = now - seg.born
				if age >= Length() + seg.span then ReleaseSeg(s, seg) else
					seg:ClearAllPoints()
					seg:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", -math.floor(age * Speed()), 1)
				end
			end
		end
	end
	local any = (strip and (#strip.live + #strip.liveSegs) > 0)
	if not any and stepTicker then stepTicker:Cancel() stepTicker = nil end
end

local function EnsureStepper()
	if not stepTicker then stepTicker = C_Timer.NewTicker(0.5, Guard(StepAll)) end
end

-- A piece of the activity line from now for `seconds`: it enters at the right end as the time passes.
-- born: when it began (default now); an older one starts that far along, as if it had been on the strip all along.
local function AddSeg(s, seconds, kind, born)
	local settings = Settings()
	if not (settings and settings.activity) or seconds <= 0 then return nil end
	local speed, length = Speed(), Length()
	born = born or GetTime()
	local age = math.max(0, GetTime() - born)
	if age >= length + seconds then return nil end
	local seg = table.remove(s.freeSegs) or NewSeg(s)
	seg.born, seg.span, seg.kind = born, seconds, kind
	local color = kind == "cast" and CAST_COLOR or GCD_COLOR
	seg:SetColorTexture(color[1], color[2], color[3], color[4])
	seg:SetDrawLayer("ARTWORK", kind == "cast" and 2 or 1)
	seg:SetWidth(math.max(1, seconds * speed))
	seg:ClearAllPoints()
	seg:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", -age * speed, 1)
	seg:Show()
	s.liveSegs[#s.liveSegs + 1] = seg
	if Motion.reduced then
		EnsureStepper()
	else
		seg.move:SetOffset(-(WIDTH + (seconds - age) * speed), 0)
		seg.move:SetDuration(length + seconds - age)
		seg.group:Play()
	end
	return seg
end

-- A cast that ended early: its gold piece is cut at the time it really took.
local function TrimSeg(seg)
	if not seg or not seg:IsShown() then return end
	local took = GetTime() - seg.born
	if took < seg.span then
		seg.span = math.max(took, 0.02)
		seg:SetWidth(math.max(1, seg.span * Speed()))
	end
end

local function PickLane(s, now)
	local settings = Settings()
	if not (settings and settings.offLane) then return 0 end
	local need = math.max(OFF_GCD_WINDOW, (IconSize() + 1) / Speed())
	if now - s.lastSpawn[0] >= need then return 0 end
	if now - s.lastSpawn[1] >= need then return 1 end
	return 0
end

-- born: the cast's time; one from before the strip showed starts as far along as its age.
local function AddIcon(s, texture, born)
	local icon = table.remove(s.free) or NewIcon(s)
	local size, speed, length = IconSize(), Speed(), Length()
	local age = math.max(0, GetTime() - born)
	icon.lane = PickLane(s, born)
	s.lastSpawn[icon.lane] = born
	icon.born = born
	icon:SetSize(size, size)
	icon.tex:SetTexture(texture)
	icon:ClearAllPoints()
	icon:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -age * speed, LaneY(icon.lane))
	icon:SetAlpha(1)
	icon:Show()
	s.live[#s.live + 1] = icon
	if Motion.reduced then
		EnsureStepper()
	else
		local middle = math.max(0.01, length - 0.42 - age)
		icon.moveIn:SetOffset(-0.12 * speed, 0)
		icon.moveIn:SetDuration(0.12)
		icon.move:SetOffset(-middle * speed, 0)
		icon.move:SetDuration(middle)
		icon.moveOut:SetOffset(-0.3 * speed, 0)
		icon.moveOut:SetDuration(0.3)
		icon.group:Play()
	end
	return icon
end

local function ClearStrip(s)
	if not s then return end
	for i = #s.live, 1, -1 do Release(s, s.live[i]) end
	for i = #s.liveSegs, 1, -1 do ReleaseSeg(s, s.liveSegs[i]) end
	s.lastSpawn[0], s.lastSpawn[1] = -math.huge, -math.huge
	s.gcdEndsAt = 0
end

--------------------------------------------------------------------------------
-- Casts
--------------------------------------------------------------------------------

local intervals = {} -- busy spans { from, to } since the fight began (and the last few seconds before it)
local gcdEndsAt = 0
local casting -- the cast with a cast time running now: { guid, seg, span, channel, entry }
local recent = {} -- casts while the strip was hidden: { texture, born, castSeconds, gcdEnd, seg }, the last 2 s
local sent = {} -- your UNIT_SPELLCAST_SENTs not yet matched: { guid (false: secret), at }

local swingLength = {} -- swingType -> the last plain PLAYER_SWING duration

-- The auto toggles: when each began counting (GetTime()), nil while off. Melee also waits while out of reach.
local autoRepeatSince, meleeSince
local meleeOn, meleeOut = false, false

-- /spookie downtimeprobe: the activity events seen lately ({ name, at }), the last fight's summary.
local LOG_KEEP, LOG_LEAD = 400, 3 -- entries kept; seconds before a fight whose events count for it (the pull)
-- A ring of two parallel arrays (audit 2026-10-08: no table per event, no shift of 399 entries when full).
local logNames, logTimes, logNext, logCount = {}, {}, 1, 0
local lastFight -- { from, to, line, busy = { source -> seconds } }

local function Note(name)
	logNames[logNext], logTimes[logNext] = name, GetTime()
	logNext = logNext % LOG_KEEP + 1
	if logCount < LOG_KEEP then logCount = logCount + 1 end
end

-- The entries oldest first: fn(name, at).
local function EachLogged(fn)
	local first = logCount < LOG_KEEP and 1 or logNext
	for k = 0, logCount - 1 do
		local i = (first - 1 + k) % LOG_KEEP + 1
		fn(logNames[i], logTimes[i])
	end
end

-- source: "cast", "gcd", "swing", "autoRepeat" or "melee" (the probe's split; the downtime line counts them all once).
local function Busy(from, to, source)
	-- Out of a fight only the last few seconds are kept (the pull's own casts count for the fight it starts).
	if not fight then
		for i = #intervals, 1, -1 do if intervals[i][2] < from - 5 then table.remove(intervals, i) end end
	end
	intervals[#intervals + 1] = { from, to, source }
	return intervals[#intervals]
end

-- Auto Shot / Shoot repeating: START_AUTOREPEAT_SPELL until STOP_AUTOREPEAT_SPELL.
local function AutoRepeat(on)
	local now = GetTime()
	if on then
		autoRepeatSince = autoRepeatSince or now
	elseif autoRepeatSince then
		Busy(autoRepeatSince, now, "autoRepeat")
		autoRepeatSince = nil
	end
end

-- Auto attack: on from PLAYER_ENTER_COMBAT to PLAYER_LEAVE_COMBAT, counted while the target is in reach.
local function MeleeUpdate()
	local now = GetTime()
	local want = meleeOn and not meleeOut
	if want and not meleeSince then
		meleeSince = now
	elseif not want and meleeSince then
		Busy(meleeSince, now, "melee")
		meleeSince = nil
	end
end

-- A fight ends while a toggle is still on: its span so far counts for this fight, the rest for the next.
local function CloseOpen(now)
	if autoRepeatSince then Busy(autoRepeatSince, now, "autoRepeat") autoRepeatSince = now end
	if meleeSince then Busy(meleeSince, now, "melee") meleeSince = now end
end

-- Where the global cooldown that this cast started ends, or nil when it started none.
local function GcdEnd(now)
	local ok, info = pcall(C_Spell.GetSpellCooldown, GCD_SPELL)
	if ok and type(info) == "table" then
		if info.isActive == false then return nil end
		local start, length = Plain(info.startTime, "number"), Plain(info.duration, "number")
		if start and length and length > 0 then return start + length end
		if length == 0 then return nil end
	end
	-- A secret (or unreadable) length: while a GCD we know of still runs this cast started none (off the GCD); it must
	-- not stretch the running one.
	if gcdEndsAt > now then return nil end
	return now + DefaultGcd()
end

local function Shown() return strip and strip:IsShown() end

-- A swing went off (melee, or Auto Shot / Shoot): busy until the next one may go. Downtime only (never drawn).
local function Swing(kind, duration)
	local now = GetTime()
	duration = Plain(duration, "number")
	if duration and duration > 0 then
		swingLength[kind] = duration
	else
		duration = swingLength[kind]
		if not duration and kind == SWING_RANGED and UnitRangedDamage then
			local ok, speed = pcall(UnitRangedDamage, "player")
			speed = ok and Plain(speed, "number") or nil
			if speed and speed > 0 then duration = speed end
		end
		duration = duration or SWING_STAND_IN
	end
	Busy(now, now + math.min(duration, SWING_MAX), "swing")
end

-- One cast on the strip. opts: castSeconds (a cast-time or channel spell), gcdEnd (when known), texture.
-- Drawn only: the strip keeps its own GCD end, so a cast inside a running GCD (off the GCD) adds no white piece.
local function Spawn(s, texture, now, castSeconds, gcdEnd)
	AddIcon(s, texture, now)
	local castSeg
	if castSeconds and castSeconds > 0 then castSeg = AddSeg(s, castSeconds, "cast", now) end
	local last = s.gcdEndsAt or 0
	if gcdEnd and gcdEnd > last + 0.05 and gcdEnd > now then
		AddSeg(s, gcdEnd - math.max(now, last), "gcd", now)
		s.gcdEndsAt = gcdEnd
	end
	return castSeg
end

-- A real cast: its busy spans for the downtime line (always), and on the strip when it is up.
local function Track(spellID, now, castSeconds, gcdEnd)
	local castSpan
	if castSeconds and castSeconds > 0 then castSpan = Busy(now, now + castSeconds, "cast") end
	if gcdEnd and gcdEnd > gcdEndsAt + 0.05 and gcdEnd > now then
		Busy(math.max(now, gcdEndsAt), gcdEnd, "gcd")
		gcdEndsAt = gcdEnd
	end
	local ok, texture = pcall(C_Spell.GetSpellTexture, spellID)
	texture = ok and texture or 134400
	if Shown() then
		return Spawn(strip, texture, now, castSeconds, gcdEnd), castSpan
	end
	-- Hidden ("In combat", out of a fight): kept for a moment - this may be the cast that starts the fight.
	for i = #recent, 1, -1 do if now - recent[i].born > RECENT_KEEP then table.remove(recent, i) end end
	local entry = { texture = texture, born = now, castSeconds = castSeconds, gcdEnd = gcdEnd }
	recent[#recent + 1] = entry
	return nil, castSpan, entry
end

-- The strip just showed: the casts of the last 2 s, each at its true age.
local function DrawRecent()
	local now = GetTime()
	local list = recent
	recent = {}
	for _, entry in ipairs(list) do
		if now - entry.born <= RECENT_KEEP then
			entry.seg = Spawn(strip, entry.texture, entry.born, entry.castSeconds, entry.gcdEnd)
			if casting and casting.entry == entry then casting.seg = entry.seg end
		end
	end
end

local function SpellTexture(spellID)
	local ok, texture = pcall(C_Spell.GetSpellTexture, spellID)
	return ok and texture or 134400
end

local function CastSeconds(channel)
	local startMs, endMs, tradeSkill
	if channel then
		local _
		_, _, _, startMs, endMs, tradeSkill = UnitChannelInfo("player")
	else
		local _
		_, _, _, startMs, endMs, tradeSkill = UnitCastingInfo("player")
	end
	startMs, endMs = Plain(startMs, "number"), Plain(endMs, "number")
	if tradeSkill == true then return nil, true end
	if startMs and endMs and endMs > startMs then return (endMs - startMs) / 1000 end
	return nil
end

-- UNIT_SPELLCAST_SENT: a cast you pressed (guid nil: secret).
local function OnSent(guid)
	local now = GetTime()
	for i = #sent, 1, -1 do if now - sent[i].at > SENT_KEEP then table.remove(sent, i) end end
	sent[#sent + 1] = { guid = guid or false, at = now }
end

-- Did you press this cast (its SENT is used up)? A readable castGUID: a SENT with the same castGUID, or one whose
-- castGUID was secret within the last 1.5 s. A secret castGUID: any SENT within the last 1.5 s. Anything else is a
-- triggered spell (a proc, a weapon effect) and is not drawn.
local function Pressed(guid)
	local now = GetTime()
	for i = #sent, 1, -1 do if now - sent[i].at > SENT_KEEP then table.remove(sent, i) end end
	if guid then
		for i = 1, #sent do
			if sent[i].guid == guid then table.remove(sent, i) return true end
		end
	end
	for i = #sent, 1, -1 do
		local entry = sent[i]
		if (not guid or entry.guid == false) and now - entry.at <= SENT_MATCH then table.remove(sent, i) return true end
	end
	return false
end

local function OnCastStart(spellID, guid, channel)
	if not spellID or SKIP[spellID] then return end
	if not Pressed(guid) then return end
	local seconds, trade = CastSeconds(channel)
	if trade then return end
	if not seconds then
		local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
		local ms = ok and type(info) == "table" and Plain(info.castTime, "number")
		seconds = ms and ms / 1000 or 0
	end
	local now = GetTime()
	local seg, span, entry = Track(spellID, now, seconds, GcdEnd(now))
	casting = { guid = guid, seg = seg, span = span, channel = channel, entry = entry }
end

local function OnCastEnd()
	if not casting then return end
	TrimSeg(casting.seg)
	local entry = casting.entry
	if entry and not entry.seg and entry.castSeconds then
		entry.castSeconds = math.max(0.02, math.min(entry.castSeconds, GetTime() - entry.born))
	end
	if casting.span then casting.span[2] = math.min(casting.span[2], GetTime()) end
	casting = nil
end

local function OnSucceeded(spellID, guid)
	if casting and guid and casting.guid == guid then
		if not casting.channel then casting = nil end
		return
	end
	if SKIP[spellID] then
		if AUTO_RANGED[spellID] then
			Note("UNIT_SPELLCAST_SUCCEEDED " .. spellID)
			Swing(SWING_RANGED) -- the shot itself (its PLAYER_SWING, same frame, overlaps)
		end
		return
	end
	if not Pressed(guid) then return end
	local now = GetTime()
	Track(spellID, now, nil, GcdEnd(now))
end

--------------------------------------------------------------------------------
-- Fights, showing, fake casts
--------------------------------------------------------------------------------

local function Moving() return (unlocked or testing or shared) and db and db.enabled end

local function WantShown()
	if not (db and db.enabled) then return false end
	if Moving() then return true end
	return db.show == "always" or fight
end

local function UpdateShown()
	if not strip then return end
	local want = WantShown()
	if want then
		hideToken = hideToken + 1
		local was = strip:IsShown()
		strip:Show()
		if not was then DrawRecent() end
	elseif strip:IsShown() then
		-- Between fights: the last casts scroll out first, then the strip goes.
		hideToken = hideToken + 1
		local token = hideToken
		C_Timer.After(Length(), Guard(function()
			if token == hideToken and not WantShown() then
				ClearStrip(strip)
				strip:Hide()
			end
		end))
	end
end

local function StartFight()
	fight = true
	fightStart = GetTime()
	-- Keep the casts of the last moments before the fight (the pull itself); older ones go.
	for i = #intervals, 1, -1 do if intervals[i][2] < fightStart - 2 then table.remove(intervals, i) end end
	UpdateShown()
end

-- Busy seconds per source in [t0, t1] (the probe's split).
local function BusyBySource(spans, t0, t1)
	local bySource, out = {}, {}
	for _, span in ipairs(spans) do
		local source = span[3] or "?"
		bySource[source] = bySource[source] or {}
		table.insert(bySource[source], span)
	end
	for source, list in pairs(bySource) do
		local _, _, _, busy = Downtime(list, t0, t1)
		out[source] = busy
	end
	return out
end

local function EndFight()
	local now = GetTime()
	-- Close the open toggles while still in the fight: out of one, Busy() drops every span that ended more than 5 s
	-- before the new one starts (the fight's early casts).
	CloseOpen(now)
	fight = false
	local line
	if fightStart then
		line = SummaryLine(intervals, fightStart, now)
		lastFight = { from = fightStart, to = now, line = line, busy = BusyBySource(intervals, fightStart, now) }
	end
	if line and db and db.enabled and db.summary and now - fightStart > (db.summaryOver or 10) then
		ns.Print(line)
	end
	fightStart = nil
	intervals = {}
	UpdateShown()
end

-- A stand-in cast through the same path as a real one (test mode, Move, the self-test). kind: "gcd", "off" (off the
-- GCD), "cast" (a 2 s cast).
local FAKE_SPELLS = { gcd = 3044, off = 20572, cast = 19434 } -- Arcane Shot, Blood Fury, Aimed Shot
local function FakeCast(kind, s)
	s = s or strip
	if not s then return end
	local now = GetTime()
	local texture = SpellTexture(FAKE_SPELLS[kind] or 3044)
	if kind == "off" then
		Spawn(s, texture, now, nil, nil)
	elseif kind == "cast" then
		Spawn(s, texture, now, 2, now + 1.5)
	else
		Spawn(s, texture, now, nil, now + 1.5)
	end
end

local function StopFakes()
	if fakeTicker then fakeTicker:Cancel() fakeTicker = nil end
end

local function RunFakes()
	StopFakes()
	local step = 0
	fakeTicker = C_Timer.NewTicker(1.6, Guard(function()
		step = step % 4 + 1
		if not (strip and strip:IsShown()) then return end
		if step == 3 then
			FakeCast("cast")
		else
			FakeCast("gcd")
			if step == 2 then C_Timer.After(0.15, Guard(function() if fakeTicker then FakeCast("off") end end)) end
		end
	end))
end

--------------------------------------------------------------------------------
-- Place, Move
--------------------------------------------------------------------------------

-- By default it runs out of the player cast bar's left end, on its line; once moved, a point on the screen.
local function Place()
	strip:ClearAllPoints()
	local point = Settings().point -- the self-test's stand-in strip is placed before the tracker started
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		strip:SetPoint("CENTER", UIParent, "CENTER", point[1], point[2])
		return
	end
	local cast = PlayerCastingBarFrame
	local okForbidden, forbidden = pcall(function() return cast and cast:IsForbidden() end)
	if cast and okForbidden and not forbidden then
		strip:SetPoint("BOTTOMRIGHT", cast, "BOTTOMLEFT", -26, -12)
	else
		strip:SetPoint("CENTER", UIParent, "CENTER", -240, -274)
	end
end

local function SavePoint()
	local x, y = strip:GetCenter()
	local cx, cy = UIParent:GetCenter()
	if not (x and y and cx and cy) or issecret(x) or issecret(cx) then return end
	db.point = { math.floor(x - cx + 0.5), math.floor(y - cy + 0.5) }
end

local function Build()
	if strip then return end
	strip = NewStrip(UIParent)
	strip:SetFrameStrata("MEDIUM")
	strip:SetMovable(true)
	strip:SetClampedToScreen(true)
	strip:EnableMouse(false)
	strip:Hide()
	mover = ns.AlertStack.NewMover(strip, "GCD tracker", function() return unlocked or testing or shared end, function()
		SavePoint()
		Place()
	end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, first, a, b, c)
	if event == "PLAYER_SWING" then -- swingDuration, swingType
		-- A secret swing type is still a swing (0.78.1): only which hand is unknown.
		local kind = Plain(a, "number")
		Note("PLAYER_SWING type " .. (kind and tostring(kind) or "secret"))
		Swing(kind or "secret", first)
	elseif event == "START_AUTOREPEAT_SPELL" or event == "STOP_AUTOREPEAT_SPELL" then -- no payload
		Note(event)
		AutoRepeat(event == "START_AUTOREPEAT_SPELL")
	elseif event == "PLAYER_ENTER_COMBAT" or event == "PLAYER_LEAVE_COMBAT" then -- the auto attack toggle, no payload
		Note(event)
		meleeOn = event == "PLAYER_ENTER_COMBAT"
		if not meleeOn then meleeOut = false end
		MeleeUpdate()
	elseif event == "PLAYER_SWING_RANGE_UPDATE" then -- swingType, isInRange, checksRange (only while a check is on)
		local kind, inRange, checks = Plain(first, "number"), Plain(a, "boolean"), Plain(b, "boolean")
		if kind == 0 then
			Note("PLAYER_SWING_RANGE_UPDATE main hand " .. (checks == false and "unchecked" or inRange == true and "in reach"
				or inRange == false and "out of reach" or "secret"))
			-- Only a plain "checked and out of reach" pauses melee; anything else counts as in reach.
			meleeOut = checks == true and inRange == false
			MeleeUpdate()
		end
	elseif event == "UNIT_SPELLCAST_SENT" then -- unit, target, castGUID, spellID
		local spellID = Plain(c, "number")
		if spellID and AUTO_RANGED[spellID] then Note("UNIT_SPELLCAST_SENT " .. spellID) end
		if spellID and not SKIP[spellID] then OnSent(Plain(b, "string")) end
	elseif event == "PLAYER_REGEN_DISABLED" then
		StartFight()
		if mover then mover:Hide() end
	elseif event == "PLAYER_REGEN_ENABLED" then
		EndFight()
	elseif event == "UNIT_SPELLCAST_START" then
		OnCastStart(Plain(b, "number"), Plain(a, "string"), false)
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		OnCastStart(Plain(b, "number"), Plain(a, "string"), true)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local spellID = Plain(b, "number")
		if spellID then OnSucceeded(spellID, Plain(a, "string")) else Note("UNIT_SPELLCAST_SUCCEEDED secret spell") end
	elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED"
		or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		local guid = Plain(a, "string")
		if casting and (not guid or not casting.guid or guid == casting.guid or event == "UNIT_SPELLCAST_CHANNEL_STOP") then OnCastEnd() end
	end
end))

local CAST_EVENTS = { "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_CHANNEL_STOP" }
local ACTIVITY_EVENTS = { "PLAYER_SWING", "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL", "PLAYER_ENTER_COMBAT",
	"PLAYER_LEAVE_COMBAT" }
-- The melee reach on a frame of its own, same handler: a frame with PLAYER_SWING and PLAYER_SWING_RANGE_UPDATE both is
-- how the wave 2 checks find the swing timer's (docs/harness/wave2spec.lua FrameWith).
local reachEvents = CreateFrame("Frame")
reachEvents:SetScript("OnEvent", events:GetScript("OnEvent"))

-- /spookie downtimeprobe: for a bug report when the downtime line looks wrong. Whether each activity event is
-- registered, which of them fired around the last fight (from 3 s before it: the pull), what each source added to
-- the busy time, and the toggles now. During a fight: the fight so far.
local SOURCE_LABELS = { { "cast", "casts" }, { "gcd", "GCD" }, { "swing", "swings" }, { "autoRepeat", "auto-repeat" },
	{ "melee", "auto attack" } }
local function Probe()
	local function Say(text) ns.Print("downtimeprobe: " .. text) end
	local now = GetTime()
	Say(("GCD tracker %s, summary %s (fights over %s s)."):format(db and db.enabled and "on" or "off",
		db and db.summary and "on" or "off", tostring(db and db.summaryOver or 10)))
	local reg = {}
	for _, event in ipairs(ACTIVITY_EVENTS) do
		reg[#reg + 1] = event .. " " .. (events:IsEventRegistered(event) and "yes" or "NO")
	end
	reg[#reg + 1] = "PLAYER_SWING_RANGE_UPDATE " .. (reachEvents:IsEventRegistered("PLAYER_SWING_RANGE_UPDATE") and "yes" or "NO")
	reg[#reg + 1] = "UNIT_SPELLCAST_SUCCEEDED " .. (events:IsEventRegistered("UNIT_SPELLCAST_SUCCEEDED") and "yes" or "NO")
	Say("registered: " .. table.concat(reg, ", "))
	local from, to, line, busy
	if fight and fightStart then
		from, to = fightStart, now
		line = "(in a fight) " .. SummaryLine(intervals, from, to)
		busy = BusyBySource(intervals, from, to)
		-- The toggles still on count up to now.
		if autoRepeatSince then busy.autoRepeat = (busy.autoRepeat or 0) + now - math.max(autoRepeatSince, from) end
		if meleeSince then busy.melee = (busy.melee or 0) + now - math.max(meleeSince, from) end
	elseif lastFight then
		from, to, line, busy = lastFight.from, lastFight.to, lastFight.line, lastFight.busy
		line = ("(ended %.0f s ago) %s"):format(now - to, line)
	end
	if not from then
		Say("no fight since the last /reload.")
	else
		Say("last fight " .. line)
		local parts = {}
		for _, pair in ipairs(SOURCE_LABELS) do parts[#parts + 1] = ("%s %.1f s"):format(pair[2], busy[pair[1]] or 0) end
		Say("busy by source (they overlap): " .. table.concat(parts, ", "))
		local counts, order = {}, {}
		EachLogged(function(name, at)
			if at >= from - LOG_LEAD and at <= to then
				if not counts[name] then order[#order + 1] = name end
				counts[name] = (counts[name] or 0) + 1
			end
		end)
		if #order == 0 then
			Say("events: none of the activity events fired from 3 s before the fight to its end.")
		else
			for i, name in ipairs(order) do order[i] = name .. " x" .. counts[name] end
			Say("events: " .. table.concat(order, ", "))
		end
	end
	Say(("now: auto-repeat %s, auto attack %s%s."):format(autoRepeatSince and "on" or "off", meleeOn and "on" or "off",
		meleeOn and meleeOut and " (out of reach)" or ""))
end

-- The probe lives here, beside what it reads: /spookie probe downtime (and its old name /spookie downtimeprobe).
ns.Slash.Probe("downtime", Guard(Probe), "the GCD tracker's downtime: events seen, auto-repeat and auto attack", "downtimeprobe")

local function Layout()
	Build()
	SizeStrip(strip)
	Place()
	mover:SetShown(Moving() and not InCombatLockdown())
	if Moving() then
		if not fakeTicker then RunFakes() end
	elseif fakeTicker then
		StopFakes()
		ClearStrip(strip)
	end
	UpdateShown()
end

local function Refresh(settings)
	db = settings
	fight = InCombatLockdown() and true or false
	if fight and not fightStart then fightStart = GetTime() end
	events:UnregisterAllEvents()
	reachEvents:UnregisterAllEvents()
	if db.enabled then
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		for _, event in ipairs(CAST_EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterUnitEvent(event, "player") end
		end
		-- The downtime line's swings, auto toggles and melee reach (no unit: they are always the player's), only while
		-- the summary is on: nothing else reads them (options audit 2026-10-18).
		if db.summary then
			if C_EventUtils.IsEventValid("PLAYER_SWING_RANGE_UPDATE") then reachEvents:RegisterEvent("PLAYER_SWING_RANGE_UPDATE") end
			for _, event in ipairs(ACTIVITY_EVENTS) do
				if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
			end
		else
			autoRepeatSince, meleeSince, meleeOn, meleeOut = nil, nil, false, false -- no STOP / LEAVE can come now
		end
	else
		autoRepeatSince, meleeSince, meleeOn, meleeOut = nil, nil, false, false -- no STOP / LEAVE can come now
		StopFakes()
		if strip then ClearStrip(strip) strip:Hide() end
	end
	Layout()
	if previewStrip then SizeStrip(previewStrip) end
end

ns.GcdTracker = {
	Strip = function() return strip end,
	PreviewStrip = function() return previewStrip end, -- the options preview's strip (docs/harness/combatidle.lua)
	Downtime = Downtime,
	SummaryLine = SummaryLine,
	FakeCast = FakeCast,
	Clear = function()
		ClearStrip(strip) gcdEndsAt = 0 recent = {} sent = {} swingLength = {}
		autoRepeatSince, meleeSince, meleeOn, meleeOut = nil, nil, false, false
		logNames, logTimes, logNext, logCount, lastFight = {}, {}, 1, 0, nil
	end,
	Probe = Probe,
	LastFight = function() return lastFight end,
	Lane = function(icon) return icon and icon.lane end,
	-- Where an icon is drawn now: its right edge this far left of the strip's right end. Its rectangle cannot say: the
	-- Translation animations move what is drawn, not the frame's anchors (Tests/Wave2B.lua gcd.fake).
	Offset = function(icon) return icon and icon.born and math.max(0, GetTime() - icon.born) * Speed() or nil end,
	IconSize = IconSize,
	Icons = function(s) return (s or strip) and (s or strip).live or {} end,
	Segments = function(s) return (s or strip) and (s or strip).liveSegs or {} end,
	Intervals = function() return intervals end,
	Fighting = function() return fight end,
	Stepping = function() return stepTicker ~= nil end,
	StepAll = StepAll,
	SetShownForTest = function(on) Build() SizeStrip(strip) Place() strip:SetShown(on and true or false) end,
}

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "GCD tracker",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		show = "combat", length = 4, iconSize = 20, offLane = true, activity = true,
		summary = true, summaryOver = 10,
		point = false, -- false: out of the player cast bar's left end; else { x, y } of its centre from the screen's centre
	},
	-- Lazy start (Core.lua def.Start): the strip is built the first time the tracker is on, never while it stays off.
	-- The registry's downtime row has no switch of its own, so the tracker's own switch says when it is active.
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
	-- The test contract (plan 2026-10-19 Task 7): the stand-in casts in the strip, and the strip on screen.
	Shown = function() return (testing and strip ~= nil and strip:IsShown()) and true or false end,
}

-- The one move mode (UI/MoveMode.lua): the strip with its stand-in casts, saved as its centre (db.point).
ns.MoveMode.Register("gcdTracker", {
	quick = { "show", "iconSize", "length" }, size = "iconSize",
	label = "GCD tracker", module = MODULE_ID, keys = { "point" }, default = { -240, -274 },
	frame = function() if db then Build() end return strip end,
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
local function Choices(list)
	local out = {}
	for _, pair in ipairs(list) do out[#out + 1] = { value = pair[1], label = pair[2] } end
	return out
end

-- The preview: your last casts, drawn still (the mockup's sample: an off-GCD cast in the lane above, a cast, GCDs).
local function DrawPreview()
	local s = previewStrip
	if not s then return end
	local db = Settings() -- also before the tracker started (lazy start)
	ClearStrip(s)
	SizeStrip(s)
	local speed, size = Speed(), IconSize()
	local function Item(spellID, age, lane, alpha)
		local icon = table.remove(s.free) or NewIcon(s)
		icon.group:Stop()
		icon.lane = lane
		icon:SetSize(size, size)
		icon.tex:SetTexture(SpellTexture(spellID))
		icon:ClearAllPoints()
		icon:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -math.floor(age * speed), LaneY(lane))
		icon:SetAlpha(alpha or 1)
		icon:Show()
		s.live[#s.live + 1] = icon
	end
	local function Piece(from, to, kind)
		if not db.activity then return end
		local seg = table.remove(s.freeSegs) or NewSeg(s)
		seg.group:Stop()
		local color = kind == "cast" and CAST_COLOR or GCD_COLOR
		seg:SetColorTexture(color[1], color[2], color[3], color[4])
		seg:SetWidth(math.max(1, (from - to) * speed))
		seg:ClearAllPoints()
		seg:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", -math.floor(from * speed), 1)
		seg:Show()
		s.liveSegs[#s.liveSegs + 1] = seg
	end
	Piece(0.4, 0, "gcd")
	Piece(1.9, 0.4, "cast")
	Piece(3.4, 1.9, "gcd")
	Item(3044, 0.4, 0)
	Item(20572, 0.35, db.offLane and 1 or 0)
	Item(19434, 1.9, 0)
	Item(2643, 3.4, 0, 0.5)
end

ns.modules[MODULE_ID].page = {
	search = "gcd global cooldown tracker downtime idle casts history",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = ModuleOn,
			tip = "Drag the tracker; stand-in casts run while you do.", moveMode = true,
			onClick = function()
				if InCombatLockdown() then return end
				unlocked = not unlocked
				if db then Layout() end
			end },
	},
	preview = {
		Build = function(frame)
			previewStrip = NewStrip(frame)
			previewStrip.static = true
			previewStrip:SetPoint("CENTER", 20, 4)
			local label = Style.Text(frame, 11, "muted")
			label:SetPoint("BOTTOMLEFT", 10, 6)
			label:SetText("Preview: your last casts")
		end,
		OnShow = DrawPreview,
		Update = DrawPreview,
	},
	footer = "Move places it; it runs out of the player cast bar by default  \194\183  Right-click a row for its default",
	sections = {
		{ title = "Tracker", options = {
			{ key = "show", label = "Show", type = "choice", dependsOn = "enabled",
				choices = Choices({ { "combat", "In combat" }, { "always", "Always" } }) },
			{ key = "length", label = "Time shown", type = "slider", min = 2, max = 8, step = 1, unit = " s", dependsOn = "enabled" },
			{ key = "iconSize", label = "Icon size", type = "slider", min = 14, max = 32, step = 1, dependsOn = "enabled" },
			{ key = "offLane", label = "Off-GCD lane", type = "check", dependsOn = "enabled",
				tip = "A cast within 0.3 s of the one before goes in a lane above." },
			{ key = "activity", label = "Activity line", type = "check", dependsOn = "enabled",
				tip = "Gold while a cast runs, white while the global cooldown runs, nothing where nothing was pressed." },
		} },
		{ title = "Downtime", side = true, options = {
			{ key = "summary", label = "Summary in chat", type = "check", dependsOn = "enabled",
				tip = "After the fight: how long nothing was cast, on the global cooldown or swinging (auto attack, Auto Shot), and the longest gap." },
			{ key = "summaryOver", label = "Fights over", type = "slider", min = 5, max = 60, step = 1, unit = " s", dependsOn = "summary", enabledIf = ModuleOn },
		} },
	},
}
