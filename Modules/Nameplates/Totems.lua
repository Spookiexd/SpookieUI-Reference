-- Nameplates > Totems: a big glowing icon over an enemy totem's plate with its time left and its name under it, for
-- the totems on the list (PvP: Grounding, Tremor, Earthbind, Mana Tide, ...); the others' plates can be hidden.
-- (docs/research/betterblizzplates-study.md section 3, phase 4: our own design.)
--
-- Which unit is a totem, and which totem:
--   * the NPC ID from UnitGUID ("Creature-0-...-<npc>-<spawn>") when the GUID is plain, against the summon spells'
--     NPCs of the client's own DB2 (Data/PlateSpells.lua, data-sources/build-platespells.js) - that also gives the
--     rank's duration;
--   * else the name, without the rank Forever puts after it ("Searing Totem III", screenshot 2026-10-11), when
--     UnitName is plain;
--   * else UnitCreatureType == "Totem" (a plain string in combat, Filters.lua) says it is a totem, not which one.
--   A secret answer is never compared: that way of telling is skipped. UnitIsMinion (UnitDocumentation.lua) is in
--   the client too, but a pet or guardian answers it the same way; the creature type is the narrower test.
-- The time left: no API tells an enemy totem's age, so the clock starts when its plate is first seen (kept per GUID
-- while the GUID is plain, so a plate that comes back does not restart it) and runs the rank's duration. A totem put
-- down beyond plate range shows more time than it has. The number is the cooldown frame's own countdown - no OnUpdate.
-- Hiding the others: alpha 0 on the plate's unit frame through Filters.lua (the one owner of that alpha); the engine
-- still places the plate.

local _, ns = ...

local Style = ns.Style
local P = ns.PlateAuras
local issecret = issecretvalue or function() return false end
local T = {}
ns.PlateTotems = T

local MODULE_ID = "plateTotems"
local db

local Guard = ns.Guard("totem plates")
local TOTEMS = P.DATA.totems or {}

-- Spookie's PvP picks: on unless unticked; the rest off unless ticked.
local DEFAULT_ON = { grounding = true, tremor = true, earthbind = true, manaTide = true, windfury = true, poisonCleansing = true,
	diseaseCleansing = true, searing = true, healingStream = true, magma = true, stoneclaw = true, decoy = true }
local function DefaultOn(entry) return DEFAULT_ON[entry.key] == true end
T.DefaultOn = DefaultOn

local byNpc, byName = {}, {}
for _, entry in ipairs(TOTEMS) do
	for npc in pairs(entry.npcs or {}) do byNpc[npc] = entry end
	byName[entry.label] = entry
end

local function Active()
	return db and db.enabled and true or false
end

local function Listed(entry)
	return entry and P.EntryOn(db and db.totems, entry, DefaultOn) or false
end

--------------------------------------------------------------------------------
-- Telling totems apart
--------------------------------------------------------------------------------

-- npc ID and GUID, each nil when not plain.
local function NpcOf(unit)
	local ok, guid = pcall(UnitGUID, unit)
	if not ok or issecret(guid) or type(guid) ~= "string" then return nil, nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id), guid end
	return nil, guid
end

local function BaseName(unit)
	local ok, name = pcall(UnitName, unit)
	if not ok or issecret(name) or type(name) ~= "string" then return nil end
	return (name:gsub("%s+[IVX]+$", ""))
end

-- entry (or nil), whether the unit is a totem at all, its npc ID and GUID.
local function MatchNow(unit)
	local npc, guid = NpcOf(unit)
	local entry = npc and byNpc[npc]
	if not entry then
		local base = BaseName(unit)
		entry = base and byName[base]
	end
	local isTotem = entry ~= nil
	if not isTotem then
		local ok, kind = pcall(UnitCreatureType, unit)
		isTotem = ok and not issecret(kind) and kind == "Totem"
	end
	return entry, isTotem, npc, guid
end

-- One match per plate (performance audit #4: Filters' "only the listed ones", the enemy kind's Wants, the totem kind's
-- Wants and BindTotem each asked, every one a UnitGUID, strsplit, UnitName, gsub and UnitCreatureType): kept per
-- nameplate token while this page is on, dropped when the plate goes (this file's plate bus consumer below), on every
-- settings change and whenever the bus starts or stops listening. Four flat maps, no table per plate.
local matched, matchEntry, matchTotem, matchNpc, matchGuid = {}, {}, {}, {}, {}
local function Forget(unit)
	matched[unit], matchEntry[unit], matchTotem[unit], matchNpc[unit], matchGuid[unit] = nil, nil, nil, nil, nil
end
local function ForgetAll()
	wipe(matched) wipe(matchEntry) wipe(matchTotem) wipe(matchNpc) wipe(matchGuid)
end

function T.Match(unit)
	if not (Active() and type(unit) == "string" and not issecret(unit) and unit:find("^nameplate%d")) then return MatchNow(unit) end
	if not matched[unit] then
		matched[unit] = true
		matchEntry[unit], matchTotem[unit], matchNpc[unit], matchGuid[unit] = MatchNow(unit)
	end
	return matchEntry[unit], matchTotem[unit], matchNpc[unit], matchGuid[unit]
end

ns.PlateBus.Add(MODULE_ID, {
	order = 45,
	Active = Active,
	Removed = function(_, unit) Forget(unit) end,
})
ns.PlateBus.Watch(ForgetAll)

local function SideOK(unit)
	if not db.enemyOnly then return true end
	return P.UnitKind(unit) == "enemy"
end

-- A listed totem this page draws an icon for.
function T.Claims(unit)
	if not Active() then return false end
	local entry, isTotem = T.Match(unit)
	return isTotem and SideOK(unit) and Listed(entry) or false
end

-- Filters.lua: an unlisted totem's plate is hidden while "only the listed ones" is on.
function T.Hides(unit)
	if not (Active() and db.hideOthers) then return false end
	local entry, isTotem = T.Match(unit)
	return isTotem and SideOK(unit) and not Listed(entry) or false
end

-- For /spookie probe plateauras.
function T.Describe(unit)
	local entry, isTotem, npc = T.Match(unit)
	if not isTotem then return "not a totem" end
	return ("%s (npc %s), listed %s, shown %s"):format(entry and entry.label or "unknown totem", tostring(npc or "?"),
		tostring(Listed(entry)), tostring(T.Claims(unit)))
end

--------------------------------------------------------------------------------
-- The icon on the plate (a set of frames of ours, pooled through the shared engine)
--------------------------------------------------------------------------------

local seen = {} -- GUID -> GetTime() when its plate was first seen
local function FirstSeen(guid)
	local now = GetTime()
	if not guid then return now end
	for key, at in pairs(seen) do if now - at > 600 then seen[key] = nil end end
	if not seen[guid] then seen[guid] = now end
	return seen[guid]
end

local bars = setmetatable({}, { __mode = "k" }) -- unit frame -> true while its health bar carries our alpha 0

local function NewTotemSet()
	local set = {}
	local holder = CreateFrame("Frame", nil, P.stash)
	holder:SetSize(30, 30)
	set.holder = holder
	set.r = P.IconRegions(holder)
	pcall(set.r.swipe.SetHideCountdownNumbers, set.r.swipe, false)
	pcall(set.r.swipe.SetDrawEdge, set.r.swipe, false)
	set.name = holder:CreateFontString(nil, "OVERLAY")
	set.name:SetPoint("TOP", holder, "BOTTOM", 0, -2)
	return set
end

-- The glow and the icon's motion (UI/Glow.lua; the user's Spirit Link Totem example, 2026-10-11): none by default
-- (the user disliked a default glow, 2026-10-11); when picked, in the totem's element colour (Auto), the name under it in
-- the same colour. Motion and loops run only while the icon shows, and never under Reduce motion (Glow.lua).
local function TotemColor(entry)
	local element = entry and entry.element
	return ns.Glow.Color(db.glowAuto, db.glowColor, ns.Glow.ELEMENT_COLORS[element] or ns.Glow.ELEMENT_COLORS.OTHER)
end

local function PaintTotem(set)
	local color = TotemColor(set.entry)
	local look = set.r.look
	if look then
		look.glowColor = color
		P.GlowIcon(set.r)
	end
	if db.nameTinted then set.name:SetTextColor(color[1] or 1, color[2] or 1, color[3] or 1)
	else set.name:SetTextColor(1, 1, 1) end
end

-- "Only in the last N s" (glowBelow, glowBelowSec; the user, 2026-10-11): the glow and the icon's motion wait until
-- the totem's time left drops under the threshold. The clock is ours (first seen + the rank's duration: plain numbers,
-- never secret), so one C_Timer per bound totem starts them at that moment - in combat too. A totem whose duration is
-- unknown never gets there. (Aura icons cannot do this: the engine keeps their time to itself; their time text's "Under N s" colour and
-- motion are the engine's own colour curve, PlateAuras.lua UnderOf.) With neither a glow nor a motion chosen there is
-- nothing to start: no timer.
local function GlowOrMotion(settings)
	return settings.glowStyle ~= "none" or settings.anim ~= "none"
end
local function GateTotem(set, start, duration)
	set.gateSerial = (set.gateSerial or 0) + 1
	if set.gateTimer then set.gateTimer:Cancel() set.gateTimer = nil end
	local wait = 0
	if db.glowBelow and GlowOrMotion(db) then
		local threshold = tonumber(db.glowBelowSec) or 3
		if duration and duration > 0 and start then wait = start + duration - threshold - GetTime() else wait = math.huge end
	end
	set.r.waiting = wait > 0
	if wait > 0 and wait ~= math.huge then
		local serial = set.gateSerial
		set.gateTimer = C_Timer.NewTimer(wait, Guard(function()
			if set.gateSerial ~= serial then return end -- rebound or released since
			set.gateTimer = nil
			set.r.waiting = false
			PaintTotem(set)
		end))
	end
end

local function TextFont(fontString, size)
	if SystemFont_NamePlate then Style.ApplyDefaultOutline(fontString, SystemFont_NamePlate, size, nil)
	else Style.SetFont(fontString, Style.GAME_FONT, size, "OUTLINE") end
end

-- Our own frames: styled any time.
local function ApplyTotem(set)
	set.holder:SetSize(db.size, db.size)
	local look = P.TextLook(db, "timer")
	P.StyleIcon(set.r, { size = db.size, glow = db.glowStyle or "none", glowColor = TotemColor(set.entry),
		glowSize = (tonumber(db.glowSize) or 100) / 100, glowStrength = (tonumber(db.glowStrength) or 85) / 100, anim = db.anim or "none",
		timer = true, timerSize = db.timerSize, swipe = true, text = look })
	pcall(set.r.swipe.SetHideCountdownNumbers, set.r.swipe, not db.timer)
	-- the same bare numbers as the aura icons ("24", "3m"; PlateAuras.lua TimeFormatter)
	if set.r.swipe.SetCountdownFormatter then pcall(set.r.swipe.SetCountdownFormatter, set.r.swipe, P.TimeFormatter()) end
	-- the time is the cooldown frame's own countdown (a FontString of our Cooldown frame): font, outline, shadow, colour
	local ok, countdown = pcall(set.r.swipe.GetCountdownFontString, set.r.swipe)
	if ok and countdown and countdown.SetFont then
		pcall(P.StyleText, countdown, db.timerSize, look)
		local c = type(db.timerColor) == "table" and db.timerColor or { 1, 1, 1 }
		pcall(countdown.SetTextColor, countdown, c[1] or 1, c[2] or 1, c[3] or 1)
	end
	set.countdown = ok and countdown or nil
	TextFont(set.name, db.nameSize)
	set.name:SetShown(db.showName and true or false)
	PaintTotem(set)
end

local function BindTotem(set, unit, frame)
	local entry, _, npc, guid = T.Match(unit)
	local holder = set.holder
	-- a frame of ours with plain frames inside (no engine button): guarded all the same (PlateAuras.lua AttachToPlate)
	P.AttachToPlate(holder, frame, 8)
	holder:ClearAllPoints()
	local health = frame.HealthBarsContainer
	local lift = (db.showName and (db.nameSize + 4) or 2) + db.y
	if health then pcall(holder.SetPoint, holder, "BOTTOM", health, "TOP", db.x, lift) end
	set.r.icon:SetTexture(entry and entry.icon or 136232)
	local duration = entry and ((npc and entry.npcs[npc]) or entry.duration) or 0
	local start = FirstSeen(guid)
	if duration > 0 then
		pcall(set.r.swipe.SetCooldown, set.r.swipe, start, duration)
	else
		pcall(set.r.swipe.Clear, set.r.swipe)
	end
	GateTotem(set, start, duration)
	local ok, name = pcall(UnitName, unit)
	-- a secret name goes in as it is (never tested: no "and"/"or" on it, rulebook 6.1)
	if ok then set.name:SetText(name) else set.name:SetText("") end
	-- this totem's element colour on the glow and the name (the set may have shown another totem before)
	set.entry = entry
	PaintTotem(set)
	holder:Show()
	if db.hideBar and health then
		bars[frame] = true
		P.HoldBar(frame, "totem", { full = true }) -- the bar's alpha has one owner (PlateAuras.lua), shared with Friendly.lua
	end
end

local function UnbindTotem(set)
	local frame = set.frame
	set.gateSerial = (set.gateSerial or 0) + 1 -- a pending "last N s" start is void
	if set.gateTimer then set.gateTimer:Cancel() set.gateTimer = nil end
	P.DetachFromPlate(set.holder) -- hidden: its glow's and motion's loops stop with it (UI/Glow.lua)
	if frame and bars[frame] then
		bars[frame] = nil
		P.HoldBar(frame, "totem", nil)
	end
end

P.RegisterKind("totem", {
	prebuild = 0,
	Active = Active,
	Wants = function(unit) return T.Claims(unit) end,
	New = NewTotemSet,
	Apply = ApplyTotem,
	Bind = BindTotem,
	Unbind = UnbindTotem,
})

--------------------------------------------------------------------------------
-- Preview: two enemy totems, as the settings draw them
--------------------------------------------------------------------------------

local SAMPLES = { { key = "grounding", name = "Grounding Totem", left = 31 }, { key = "searing", name = "Searing Totem III", left = 22 } }

-- Test mode (menu v3, plan 2026-10-19 Task 10): while the page's stand-ins run, the totems' time left counts down from
-- 15 s and starts again at 0 (testClock: when it started), the preview redrawn on one 1 s ticker. Nothing else runs.
-- sceneFrames: every frame the scene was built on (the options window's strip; a self-test or the harness may build it
-- on frames of its own too), kept weakly; the visible ones are drawn and counted.
local TEST_FROM = 15
local testClock, testTicker
local sceneFrames = setmetatable({}, { __mode = "k" })

-- Seconds left on the sample totems: the test's clock while it runs, else the sample's own still value.
local function SampleLeft(sample)
	if not testClock then return sample.left end
	return TEST_FROM - (GetTime() - testClock) % TEST_FROM
end

local function PreviewTotem(frame, index)
	local plate = frame.plates[index]
	local unitFrame = plate.frame
	frame.sets = frame.sets or {}
	local set = frame.sets[index]
	if not set then
		set = NewTotemSet()
		-- our own preview plate: allowed; if ever refused the sample stays in the hidden stash (no preview icon)
		pcall(set.holder.SetParent, set.holder, unitFrame)
		frame.sets[index] = set
	end
	local sample = SAMPLES[index]
	local entry
	for _, totem in ipairs(TOTEMS) do if totem.key == sample.key then entry = totem end end
	set.entry = entry -- its element colour (Grounding: air, Searing: fire); the glow and motion run as on the plates
	-- "only in the last N s": the sample's glow shows when its time left is under the threshold, as on a plate
	local left = SampleLeft(sample)
	set.r.waiting = db.glowBelow and left > (tonumber(db.glowBelowSec) or 3) or false
	ApplyTotem(set)
	set.holder:ClearAllPoints()
	set.holder:SetPoint("BOTTOM", unitFrame.HealthBarsContainer, "TOP", db.x, (db.showName and (db.nameSize + 4) or 2) + db.y)
	set.holder:SetFrameLevel(P.LevelAbove(unitFrame, 8))
	set.r.icon:SetTexture(entry and entry.icon or 136232)
	-- the time left as the cooldown frame's own countdown, from the same start every second of one round (while the test
	-- runs never shorter than its 15 s round)
	local duration = entry and entry.duration or 45
	if testClock then duration = math.max(duration, TEST_FROM) end
	pcall(set.r.swipe.SetCooldown, set.r.swipe, GetTime() - (duration - left), duration)
	set.name:SetText(sample.name)
	local shown = Active() and entry and Listed(entry)
	set.holder:SetShown(shown and true or false)
	local health = unitFrame.HealthBarsContainer
	if health then health:SetAlpha((shown and db.hideBar) and 0 or 1) end
end

-- How far above the bar's centre the totem icon reaches (plate units): the scene keeps it inside the preview.
function T.PreviewTop()
	local half = (tonumber(ns.PlateMetrics.Get().health) or 10) / 2
	if not db then return half end
	local lift = (db.showName and ((tonumber(db.nameSize) or 10) + 4) or 2) + (tonumber(db.y) or 0)
	return half + lift + (tonumber(db.size) or 32) + 4
end

local SCENES = {
	totems = {
		Build = function(frame)
			sceneFrames[frame] = true
			P.ScenePlates(frame, { "Grounding Totem", "Searing Totem" })
		end,
		Update = function(frame)
			local S = ns.CastTimerStyles
			for index, sample in ipairs(SAMPLES) do
				frame.plates[index]:Set({ name = sample.name, nameColor = { 1, 0.13, 0.13 }, healthColor = S.HOSTILE, level = 50, health = 1 })
				PreviewTotem(frame, index)
			end
			local far = ns.PlateMetrics.Get().scales.near
			S.Arrange(frame, {
				{ caption = frame.captions[1], plates = { { plate = frame.plates[1], scale = far, top = T.PreviewTop() } } },
				{ caption = frame.captions[2], plates = { { plate = frame.plates[2], scale = far, top = T.PreviewTop() } } },
			})
		end,
	},
}

-- The page's stand-ins (Data/Menu.lua TEST): the clock above and its ticker, from Start to Stop.
local function TestTick()
	if not db then return end
	for frame in pairs(sceneFrames) do
		if frame:IsVisible() and frame.plates then
			for index in ipairs(SAMPLES) do PreviewTotem(frame, index) end
		end
	end
end
local MODULE_TEST = {
	Start = function()
		testClock = GetTime()
		if testTicker then testTicker:Cancel() end
		testTicker = C_Timer.NewTicker(1, Guard(TestTick))
		TestTick()
	end,
	Stop = function()
		if testTicker then testTicker:Cancel() end
		testTicker, testClock = nil, nil
		TestTick() -- the still picture again
	end,
	Shown = function()
		if testClock == nil then return false end
		for frame in pairs(sceneFrames) do if frame:IsVisible() then return true end end
		return false
	end,
}

-- Test seam (read only): seconds left on the first preview totem.
function T.PreviewTimeLeft() return SampleLeft(SAMPLES[1]) end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	if type(db.totems) ~= "table" then db.totems = {} end
	-- once: a glow or motion still at 0.87.40/41's default goes to None (the user disliked the default glow, 2026-10-11)
	P.GlowsOffOnce(db, "glowsOff0874", { glowStyle = "soft", anim = "breathe" })
	ForgetAll() -- a page turned off and on again missed the plates taken back meanwhile
	P.Changed() -- also the plate bus (PlateAuras.lua UpdateEvents): this file's consumer follows the switch
	-- the hidden plates are Filters.lua's: it asks T.Hides on every plate again
	if ns.NameplateFilter and ns.NameplateFilter.ApplyAll then ns.NameplateFilter.ApplyAll() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Totems",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		enemyOnly = true, size = 32, x = 0, y = 2,
		-- glow and motion (UI/Glow.lua): none until picked; then in the element's colour. glowBelow: only in the last
		-- glowBelowSec seconds (GateTotem).
		glowStyle = "none", glowAuto = true, glowColor = { 1, 0.55, 0.1 }, glowSize = 100, glowStrength = 85, anim = "none",
		glowBelow = false, glowBelowSec = 3,
		timer = true, timerSize = 14, showName = true, nameSize = 11, nameTinted = true,
		timerFont = Style.BLIZZARD_TEXTURE, timerOutline = "default", timerShadow = false, timerColor = { 1, 1, 1 },
		hideOthers = false, hideBar = false,
		totems = {}, -- totem key -> true / false; never set: Spookie's PvP picks on (DEFAULT_ON), the rest off
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- The game's own switches for totem plates (Filters.lua's: the engine needs minions on for totems).
local function CVarOn(cvar)
	local value = GetCVar(cvar)
	return value == "1" or value == 1 or value == true
end

-- The glow's own rows matter only with a glow; Auto color and Color also tint the name (Element color).
local function GlowOn(settings) return settings.glowStyle ~= "none" end
local function TintUsed(settings) return GlowOn(settings) or (settings.showName and settings.nameTinted) and true or false end

ns.modules[MODULE_ID].test = MODULE_TEST

ns.modules[MODULE_ID].page = {
	preview = { default = "totems", scenes = SCENES, height = 120 },
	sections = {
		{ title = "Totem icon", preview = "totems", rows = {
			{ "enemyOnly", "hideBar" },
			{ heading = "Layout" },
			{ "size" },
			{ "x" },
			{ heading = "Look" },
			{ "glowStyle" },
			{ "glowSize" },
			{ "anim" },
			{ "glowBelow" },
			{ heading = "Time" },
			{ "timer" },
			{ "timerFont" },
			{ heading = "Name" },
			{ "showName" },
		}, options = {
			{ key = "enemyOnly", label = "Enemy totems only", type = "check" },
			{ key = "hideBar", label = "Hide their health bar", type = "check", tip = "The listed totems' bars fade out under the icon; the plate still targets on a click." },
			{ key = "size", label = "Size", type = "slider", min = 12, max = 64, step = 1 },
			{ key = "x", label = "Offset X", type = "slider", min = -40, max = 40, step = 1,
				with = {
					{ key = "y", label = "Y", type = "slider", min = -20, max = 40, step = 1 },
				} },
			{ key = "glowStyle", label = "Glow", type = "select", width = 110, choices = ns.Glow.STYLE_CHOICES, tip = ns.Glow.STYLE_TIP,
				with = {
					{ key = "glowAuto", label = "Auto color", type = "check", enabledIf = TintUsed,
						tip = ns.Glow.AUTO_TIP .. " Totems: their element - earth green, fire orange, water blue, air pale sky." },
					{ key = "glowColor", label = "Color", type = "color", enabledIf = function(settings) return TintUsed(settings) and not settings.glowAuto end },
				} },
			{ key = "glowSize", label = "Glow size", type = "slider", min = 50, max = 200, step = 10, unit = "%", enabledIf = GlowOn, hint = "Glow: None",
				with = {
					{ key = "glowStrength", label = "Strength", type = "slider", min = 20, max = 100, step = 5, unit = "%" },
				} },
			{ key = "glowBelow", label = "Only in the last", type = "check", enabledIf = GlowOrMotion, hint = "no glow or motion",
				tip = "The glow and the icon's motion start when the totem has fewer seconds left than this, e.g. 3.5. Off: from the moment its plate shows.",
				with = {
					{ key = "glowBelowSec", label = "Seconds", type = "slider", min = 0.5, max = 60, step = 0.1, unit = " s", dependsOn = "glowBelow", enabledIf = GlowOrMotion },
				} },
			{ key = "anim", label = "Icon motion", type = "select", width = 110, choices = ns.Glow.ANIM_CHOICES, tip = ns.Glow.ANIM_TIP },
			{ key = "timer", label = "Time left", type = "check", tip = "Counted from when its plate first appeared, for that rank's duration: a totem dropped out of plate range shows more time than it has.",
				with = {
					{ key = "timerColor", label = "Color", type = "color", dependsOn = "timer" },
				} },
			{ key = "timerFont", label = "Font", type = "select", width = 120, choices = P.FontChoices, dependsOn = "timer",
				tip = "The time left on the totem icon. Outline Default is the nameplate font's own soft halo.",
				with = {
					{ key = "timerSize", label = "Size", type = "slider", min = 6, max = 32, step = 1, dependsOn = "timer" },
					{ key = "timerOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "timer" },
					{ key = "timerShadow", label = "Shadow", type = "check", dependsOn = "timer" },
				} },
			{ key = "showName", label = "Name under the icon", type = "check",
				with = {
					{ key = "nameSize", label = "Size", type = "slider", min = 6, max = 18, step = 0.5, dependsOn = "showName" },
					{ key = "nameTinted", label = "Element color", type = "check", dependsOn = "showName", tip = "The name in the totem's element color, or in the glow's Color with Auto color off. Off: white." },
				} },
		} },
		{ title = "Totem plates", preview = "totems", rows = {
			{ "Show enemy totem plates" },
			{ "hideOthers" },
		}, options = {
			{ label = "Show enemy totem plates", type = "check", gameSetting = true,
				tip = "The game's own switches: enemy minions and enemy totems (totems need minions on). The same as Which plates.",
				get = function() return CVarOn("nameplateShowEnemyMinions") and CVarOn("nameplateShowEnemyTotems") end,
				set = function(value)
					if InCombatLockdown() then return end
					SetCVar("nameplateShowEnemyTotems", value and "1" or "0")
					if value then SetCVar("nameplateShowEnemyMinions", "1") end
				end,
				reset = function()
					if InCombatLockdown() then return end
					local default = GetCVarDefault and GetCVarDefault("nameplateShowEnemyTotems")
					if default then SetCVar("nameplateShowEnemyTotems", default) end
				end },
			{ key = "hideOthers", label = "Only the listed totems get a plate", type = "check", tip = "Other totems' plates fade to nothing; a click on the spot still targets them." },
		} },
		P.ChecklistSection({
			title = "Totems to show", preview = "totems", entries = TOTEMS, field = "totems", moduleId = MODULE_ID,
			group = function(entry) return entry.element end, default = DefaultOn,
			enabledIf = function(settings) return settings.enabled and true or false end, hint = "the page is off",
			tip = "Gets the big icon. Matched by the totem's NPC, or its name without the rank.",
		}),
	},
}
