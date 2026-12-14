-- Swing timer bars of our own: which swings to show (ranged only, for a hunter), no border art, hidden while no
-- swing is running. Beside the ranged bar: the distance to the target, and the bar takes its own colour inside Auto
-- Shot's dead zone (docs/mockups/ranged-range-readout.html). The distance can take a range colour (red too close,
-- orange to green, teal at full reach, grey past it), on the text or on a small box (RangeColor, ShowReadout).
-- The range readout has its own switch (rangeReadout, 0.88.9, plan 2026-10-12 Task 15): it runs with the bars off too,
-- then on a place of its own (rangePoint, its own move mode entry; by default where the ranged bar would be). The dead
-- zone colour stays with the bars.
--
-- Wave 2 (docs/mockups/wave2.html, "Swing bars"), the marks drawn on a bar and how a swing behaves:
--   * Out of range (Red / Dim / Off): every enabled bar asks the game for its own range check
--     (C_SwingTimer.EnableRangeCheck per swing type, asked again at every swing: Blizzard's bar switches it off for
--     itself). Red (the default since 2026-10-12, the user: "..."): the fill turns Blizzard red and the bar says "Out of range" in its own font, the
--     swing type's name hidden meanwhile; a secret answer goes through EvaluateColorFromBoolean and
--     SetAlphaFromBoolean, never read. Dim: the bar fades to 0.4 (the behaviour before). The dead zone colour wins.
--     Only a running swing shows it (0.92.5, report 20261017-090445: "..."); 0.88.x held an idle bar up out of range against a hostile target. The dead zone
--     without its own colour follows the choice ("Too close" in Red). The old "Dim out of range" check is a split in
--     Migrations.lua's framework (live settings, stored profiles, strings, packages, the preset): off -> Off, on -> Red.
--   * Auto Shot window (ranged): the swing's last "Stand still for" seconds (0.7 by default, 0.92.6; 0.5 before), a white
--     0.17 band with a 0.6 left edge. Moving into it holds the bar at its line until you stand, then the band fills over
--     that time (Shot.Hold / Shot.Aim); the Stand still warning rings the bar white while you must stand, light red with
--     "Stand still" while the shot waits (PLAYER_STARTED_MOVING / STOPPED_MOVING).
--   * Swing end window (melee): the last N s (Length) plus your latency (GetNetStats world ms) as a brighter end.
--   * Cast tick: where the cast you are casting ends against the running swing, from the spell's own cast time
--     (C_Spell.GetSpellInfo castTime, never secret) at UNIT_SPELLCAST_SENT, again at START. Pinned to the bar's end in
--     light red when the cast ends after the swing (the swing waits for it). It moves only when a new swing starts.
--   * A weapon swap (slots 16-18) starts that hand's swing over at the new speed; a secret speed (in combat) empties
--     the bar until the next swing. PLAYER_DEAD stops and hides every bar.
--   * Paladin seals colour the main-hand bar (the seal's name when Swing type is on); Judgement or 30 s puts gold
--     back. Read from the paladin's own casts (UNIT_SPELLCAST_SUCCEEDED), never from auras (secret in combat).
--   The old "Cast marker" setting migrates: its wind-up to Auto Shot window, a chosen spell to Cast tick.
--   * Auto Shot ready (0.94.4, 2026-10-19; 0.94.3's first shot, the user: "..."; on 0.94.3 "basically
--     like before", then: "technically, as soon as my Auto Shot is active we should show the swing bar"). A swing starts
--     only at PLAYER_SWING, the shot itself, so the aim before a shot no swing leads up to had no bar; 0.94.3 showed it
--     from a SENT after a defer, but the first recorder upload (build 70450) showed the SENT about 0.45 s before a first
--     shot, refused retries failing in the same frame, and no SENT at all for most shots. Now, while Auto Shot is on (a
--     START to its STOP; a shot alone after a /reload does not bring it) and the ranged bar runs no swing, it is up
--     "ready" (Shot.Ready): the whole
--     bar (the last ranged swing, else the weapon's speed, else 2.8 s), the fill at the Stand still window's line -
--     held in the dead zone (its colour or "Too close", as a swing's; a hunter's only: a wand has none), past Auto
--     Shot's reach or with no hostile target (Out of range's choice) where it is, never backwards (full after a swing),
--     and at the line while moving (the Stand still warning); filling the window over the aim (SENT to
--     shot as measured, 0.45 s until then; leaving the dead zone: exit to shot as measured, the aim + 0.25 s until then)
--     from the moment the shot can go, then full until it comes - no end, no fade. A SENT nothing refused within 50 ms
--     re-syncs the fill's pace (and may end a hold only "out" of range). The shot's PLAYER_SWING takes over as any shot; STOP_AUTOREPEAT_SPELL
--     fades it (200 ms ease-in, engine-driven; Reduce motion or a secret alpha: at once); PLAYER_DEAD stops it.
--     Blizzard's autoRangedCombat (live dump cvars.txt, default 1; the user: "..."): in the dead zone with it on (or the main-hand bar swinging) the ready bar hides, as
--     only melee shows there; a STOP there is the game's switch to melee, not Auto Shot off (Shot.switched), and leaving
--     the dead zone or a START brings it back (no START or shot within 3 s of leaving: off). A STOP outside it fades the
--     bar as for off, but a dead-zone entry within 3 s still makes it the switch. Whether the switch sends
--     STOP / START at all the recorder tells. The dead zone and the range come from the range check below, run while
--     Auto Shot is on with the ranged bar and its window on (no event of it registered otherwise). "Only in combat"
--     still hides the bars. A recorder (the record swingFacts, kept across /reloads per game build, read by
--     SpookieUI_ProbeFacts().swing, saved by SpookieProbe's BetaCheck): attempts and how they end, the aim, START and
--     dead-zone exit to the shot, and the STOP / START each dead-zone change brings.
--
-- Blizzard's swing timer (Blizzard_SwingTimer, this client only) is left alone; it can be switched off from this
-- page through its own cvar. Facts from Blizzard's source for client 1.60.1:
--   * PLAYER_SWING(swingDuration, swingType) is the only signal that a swing began, and its duration is a plain
--     number (Blizzard does arithmetic on it). There is no API for a swing already in progress, so after /reload a
--     bar stays empty until the next swing.
--   * PLAYER_SWING_RANGE_UPDATE(swingType, isInRange, checksRange) reports range only while someone asked for it
--     with C_SwingTimer.EnableRangeCheck(swingType, enable): we ask for the ranged swing ourselves.
--   * C_Spell.GetSpellInfo(spell).castTime (ms) is never secret, so the cast tick needs no live cast data.
-- No Lua runs per frame during a swing: the engine fills the bar from a duration object (StatusBar:SetTimerDuration)
-- and writes the countdown through a text binding, as the nameplate cast timer does (rulebook section 14; Naowh
-- study 2026-10-06, combat.md 3.1); one C_Timer per swing catches its end. A client without those falls back to an
-- OnUpdate that runs only during a swing. The range ticker runs only while a target exists and the distance, the
-- dead zone colour or the ready bar (Auto Shot on) needs it, builds no tables, and repaints only when the bracket
-- changed (combat.md 3.2).

local addonName, ns = ...

local Style = ns.Style
local MODULE_ID = "swingTimer"
local db
local issecretvalue = issecretvalue or function() return false end

local SWINGS = {} -- filled by Prepare (below), when Enum.PlayerSwingType is known to exist
-- Lazy start (Core.lua def.Start): nothing of the timer is built until it is on. Prepare is the one-time setup that
-- the start, the options preview and test mode share (defined with the module registration, below).
local Prepare

-- The settings the options preview and test mode draw with: the live ones once the timer started, else the saved ones,
-- read fresh each time (a profile switch while it is off cannot leave a stale table here).
local function Settings()
	if not ns.Started(MODULE_ID) then db = ns.GetDB(MODULE_ID) end
	return db
end

local container, testTicker, walkTicker, rangeTicker, readout
local readoutPlace -- the readout's own place while it is not beside the ranged bar (PlaceReadout)
local readoutSample = false -- the one move mode shows the readout alone: a stand-in reading while no target gives one
-- Two reasons to show the bars movable: the player unlocked them, or test mode is on. One flag for both let stopping
-- the test lock bars the player had unlocked (quality sweep 2026-09-28).
local unlocked, testing = false, false
local shared = false -- the one move mode shows its sample (UI/MoveMode.lua)
local function Moving() return unlocked or testing or shared end
local bars = {} -- swing enum value -> bar
-- Test mode's next swing for a bar (set by test.Start below): a bar swings back to back while test mode runs, and a bar
-- turned on during it starts at once (0.78.1: the 0.5 s ticker left gaps with no end window and no cast tick, and a
-- bar enabled mid-test - the off hand of a hunter - waited up to 0.5 s for its first swing; the self-test read it
-- at 0.4 s: "offHand end window not visible", "offHand cast tick not visible", "cast tick not visible").
local testRestart
local OUT_OF_RANGE_ALPHA = 0.4
local OUT_OF_RANGE_TEXT = "Out of range"
local TOO_CLOSE_TEXT = "Too close" -- the dead zone with "Dead zone colour" off, Out of range: Red
local OUT_OF_RANGE_CHOICES = { { value = "red", label = "Red" }, { value = "dim", label = "Dim" }, { value = "off", label = "Off" } }

-- What a bar does out of range: "red", "dim" or "off" (anything else reads as the default, Red).
local function OutOfRangeMode()
	local mode = db and db.outOfRange
	if mode == "dim" or mode == "off" then return mode end
	return "red"
end

-- The range readout's own switch, and whether it sits beside the ranged bar (the bars and the ranged bar on) or on its
-- own place.
local function ReadoutOn() return db ~= nil and db.rangeReadout == true end
local function OnBar() return db ~= nil and db.enabled == true and db.ranged == true end

--------------------------------------------------------------------------------
-- Distance to the target
--
-- The client gives no yards to a hostile unit, only yes/no range checks against "target". Each check below answers
-- "is the target within N yards"; a binary search over them finds the two that bracket the target ("10-20 yd").
-- Auto Shot's own reach is read from the spell (35, 41 with Hawk Eye), never typed. Every answer may be nil (no
-- answer: item not cached, spell not known) or a secret: such a check is skipped, never compared. A target we
-- cannot attack takes its own list (FRIENDLY_CHECKS below), out of combat only.
--------------------------------------------------------------------------------

-- The section is a block (0.99.87): its own locals stop counting against Lua's 200 per file when it ends. These are
-- the names the rest of the file uses, set inside.
local AUTO_SHOT, SHOOT, MELEE_SPELLS, RANGE_INTERVAL, CHECKS, FRIENDLY_CHECKS, blockedInCombat, ForgetAutoShotRange
local SortedChecks, InCombat, FriendlyBlocked, Attackable, LiveAnswer, AnswersAt, Yards, Sample, SameReading, RedRGB
local RANGE_GREY, RANGE_COLOR_CHOICES, RangeColor, HasTarget
do
	AUTO_SHOT = 75
	SHOOT = 5019 -- wands: auto-repeat like Auto Shot
	MELEE_SPELLS = { 2974, 2973 } -- Wing Clip, Raptor Strike: melee reach when the main hand swing cannot answer
	local DEAD_ZONE_EDGE = 8 -- yards: closer than this, Auto Shot cannot fire
	RANGE_INTERVAL = 0.15 -- about 7 checks a second, only while needed
	CHECKS = {
		{ yards = 5, kind = "melee", label = "melee (main hand swing range, else Wing Clip / Raptor Strike)" },
		{ yards = 8, kind = "interact", id = 3, close = true, label = "CheckInteractDistance 3" },
		{ yards = 10, kind = "item", id = 17626, close = true },
		{ yards = 20, kind = "item", id = 10645 },
		{ yards = 25, kind = "item", id = 13289 },
		{ yards = 28, kind = "interact", id = 4, label = "CheckInteractDistance 4" },
		{ yards = 30, kind = "item", id = 835 },
		{ kind = "autoShot", id = AUTO_SHOT, label = "Auto Shot (75)" }, -- yards: the spell's maxRange
		{ yards = 35, kind = "item", id = 18904 },
		{ yards = 40, kind = "item", id = 4945 },
		{ yards = 100, kind = "spell", id = 1130, label = "Hunter's Mark (1130)" },
	}
	for index, check in ipairs(CHECKS) do
		check.order = index
		check.label = check.label or ("item " .. check.id)
	end

	-- A target we cannot attack (friendly, or a neutral that cannot be attacked): attack spells answer nil there, so
	-- the list above says nothing. These checks work on such a target, but only out of combat: in combat the game
	-- restricts item and interact range checks against a unit we cannot attack (LibRangeCheck-3.0 keeps them out
	-- there too), and no hunter spell at this level is cast on another friendly unit. So in combat the distance
	-- text is hidden for such a target and none of these is called. Reaches from LibRangeCheck-3.0's Classic Era
	-- friendly item and interact lists. No Auto Shot here, so no dead zone and no red.
	FRIENDLY_CHECKS = {
		{ yards = 5, kind = "item", id = 1970 }, -- Restoring Balm
		{ yards = 8, kind = "interact", id = 3, label = "CheckInteractDistance 3" },
		{ yards = 10, kind = "item", id = 17626 }, -- Frostwolf Muzzle
		{ yards = 15, kind = "item", id = 1251 }, -- Linen Bandage
		{ yards = 20, kind = "item", id = 21519 }, -- Mistletoe
		{ yards = 25, kind = "item", id = 13289 }, -- Egan's Blaster
		{ yards = 28, kind = "interact", id = 4, label = "CheckInteractDistance 4" },
		{ yards = 30, kind = "item", id = 954 }, -- Scroll of Strength
		{ yards = 35, kind = "item", id = 18904 }, -- Zorbin's Ultra-Shrinker
		{ yards = 40, kind = "item", id = 18662 }, -- Heavy Leather Ball
	}
	for index, check in ipairs(FRIENDLY_CHECKS) do
		check.order = index
		check.label = check.label or ("item " .. check.id)
	end

	-- The game blocks a call it protects in combat with a popup, which pcall cannot catch. If it ever blocks one of
	-- our item or interact checks (ADDON_ACTION_BLOCKED names it), those checks are left out in combat from then on.
	blockedInCombat = false

	-- A boolean answer we may read; nil for no answer or a secret.
	local function Known(value)
		if type(value) ~= "boolean" or issecretvalue(value) then return nil end
		return value
	end

	-- Auto Shot's reach, read once and kept (GetSpellInfo makes a table per call, and the range ticker asks several times
	-- a tick); read again on SPELLS_CHANGED / PLAYER_EQUIPMENT_CHANGED (Hawk Eye, the ranged weapon) and on every forced
	-- update. A read that gives nothing is not kept.
	-- A read that gave nothing is kept as "none" until the same events (audit 2026-10-08 M5: a class without Auto Shot
	-- made two GetSpellInfo tables per tick).
	local autoShotLow, autoShotHigh, autoShotNone
	local function AutoShotRange()
		if autoShotHigh then return autoShotLow, autoShotHigh end
		if autoShotNone then return nil, nil end
		local ok, info = pcall(C_Spell.GetSpellInfo, AUTO_SHOT)
		if not (ok and type(info) == "table") then autoShotNone = true return nil, nil end
		local low, high = info.minRange, info.maxRange
		if type(high) ~= "number" or issecretvalue(high) or high <= 0 then autoShotNone = true return nil, nil end
		if type(low) ~= "number" or issecretvalue(low) then low = nil end
		autoShotLow, autoShotHigh = low, high
		return low, high
	end
	function ForgetAutoShotRange() autoShotLow, autoShotHigh, autoShotNone = nil, nil, nil end

	-- The checks in order of reach, Auto Shot among them at its reach (left out while the spell gives none).
	local sortedFor, sorted = false, nil
	-- The reading's text, built once per bracket and kept (BracketText below): emptied whenever the order changes.
	local textMemo = {}
	function SortedChecks()
		local _, max = AutoShotRange()
		if sorted and sortedFor == max then return sorted end
		sorted, sortedFor = {}, max
		textMemo = {} -- the cached texts are keyed by list positions, which a new order changes (review 0.70.5)
		for _, check in ipairs(CHECKS) do
			if check.kind == "autoShot" then
				if max then check.yards = max sorted[#sorted + 1] = check end
			else
				sorted[#sorted + 1] = check
			end
		end
		table.sort(sorted, function(a, b)
			if a.yards ~= b.yards then return a.yards < b.yards end
			return a.order < b.order
		end)
		return sorted
	end

	function InCombat()
		local ok, combat = pcall(InCombatLockdown)
		return ok and combat == true
	end

	-- In combat for the friendly rule: the lockdown, or the player already flagged in combat a moment before it.
	function FriendlyBlocked()
		if InCombat() then return true end
		local ok, combat = pcall(UnitAffectingCombat, "player")
		return not ok or Known(combat) ~= false
	end

	-- Whether the target can be attacked. Anything but a readable yes counts as no: the friendly rules are the safe ones.
	function Attackable()
		local ok, value = pcall(UnitCanAttack, "player", "target")
		return ok and Known(value) == true
	end

	-- One check's raw answer against the real target: true, false, nil or a secret. attackable: the target can be
	-- attacked; when not, item and interact checks are never called in combat.
	function LiveAnswer(check, attackable)
		if (check.kind == "item" or check.kind == "interact") and not attackable and FriendlyBlocked() then return nil end
		local ok, value
		if check.kind == "melee" then
			if C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange and Enum.PlayerSwingType then
				ok, value = pcall(C_SwingTimer.IsTargetWithinSwingRange, Enum.PlayerSwingType.MainHand)
			end
			if not ok or type(value) == "nil" then
				for _, spell in ipairs(MELEE_SPELLS) do
					ok, value = pcall(C_Spell.IsSpellInRange, spell, "target")
					if ok and type(value) ~= "nil" then break end
				end
			end
		elseif check.kind == "interact" then
			if blockedInCombat and InCombat() then return nil end
			ok, value = pcall(CheckInteractDistance, "target", check.id)
		elseif check.kind == "item" then
			if blockedInCombat and InCombat() then return nil end
			ok, value = pcall(C_Item.IsItemInRange, check.id, "target")
		else -- "spell", "autoShot"
			ok, value = pcall(C_Spell.IsSpellInRange, check.id, "target")
		end
		if not ok then return nil end
		return value
	end

	-- A stand-in target at a known distance (test mode, the options preview): what every check would say.
	function AnswersAt(distance)
		return function(check)
			if check.kind == "autoShot" then return distance >= DEAD_ZONE_EDGE and distance <= check.yards end
			return distance <= check.yards
		end
	end

	function Yards(value) return ("%d"):format(math.floor(value + 0.5)) end

	-- One Sample's answers, kept in module-level scratch arrays wiped per call (the range ticker runs about seven times
	-- a second: no table or closure is made per tick). Sample is never re-entered.
	local SCRATCH_SIZE = math.max(#CHECKS, #FRIENDLY_CHECKS)
	local sampleRaw, sampleKnown = {}, {}
	local sampleList, sampleAnswer, sampleArg

	local function Raw(i)
		if sampleKnown[i] == nil then
			sampleRaw[i] = sampleAnswer(sampleList[i], sampleArg)
			local value = Known(sampleRaw[i])
			if value == nil then sampleKnown[i] = "?" else sampleKnown[i] = value end
		end
		return sampleRaw[i]
	end

	local function Ask(i)
		Raw(i)
		if sampleKnown[i] == "?" then return nil end
		return sampleKnown[i]
	end

	-- The reading's text, built once per bracket and kept: key = list, the two bracket ends and Auto Shot's reach.
	local function BracketText(kind, list, lo, hi, max)
		local key = ((((kind == "red" and 2 or 0) + (list == FRIENDLY_CHECKS and 1 or 0)) * 100 + (lo or 0)) * 100 + (hi or 0)) * 1000 + (max or 0)
		local text = textMemo[key]
		if text == nil then
			local loYards, hiYards = lo and list[lo].yards, hi and list[hi].yards
			if kind == "red" then
				text = Yards(max) .. "+ yd"
			elseif loYards and hiYards then
				text = Yards(loYards) .. "-" .. Yards(hiYards) .. " yd"
			elseif loYards then
				text = Yards(loYards) .. "+ yd"
			elseif hiYards then
				text = "0-" .. Yards(hiYards) .. " yd"
			else
				text = false
			end
			textMemo[key] = text
		end
		return text or nil
	end

	-- A reading of the target's distance from answer(check, arg), written into `into` (a new table when nil):
	--   text            "8-10 yd", "35+ yd", "Too close", or nil when no check could tell
	--   tone            "normal", "red" (past Auto Shot's reach) or "dead" (too close to shoot)
	--   deadZone        true when the target is inside Auto Shot's dead zone (both answers readable)
	--   deadZoneSecret  Auto Shot's secret answer when the target is close and the spell's answer cannot be read: the
	--                   bar takes its colour from it without reading it
	--   outOfRange      past Auto Shot's reach
	--   friendly, list  which list was asked (friendly: FRIENDLY_CHECKS, "0-5 yd" up to "40+ yd", no dead zone, no red)
	function Sample(answer, friendly, into, arg)
		local list = friendly and FRIENDLY_CHECKS or SortedChecks()
		for i = 1, SCRATCH_SIZE do sampleRaw[i], sampleKnown[i] = nil, nil end
		sampleList, sampleAnswer, sampleArg = list, answer, arg
		local known = sampleKnown

		-- Close: the 8 or the 10 yard check says yes. With Auto Shot saying no, that is the dead zone.
		local close, closeKnown, autoIndex = false, false, nil
		for i, check in ipairs(list) do
			if check.close then
				Raw(i)
				if known[i] ~= "?" then closeKnown = true end
				if known[i] == true then close = true end
			elseif check.kind == "autoShot" then
				autoIndex = i
			end
		end
		local deadZone, deadZoneSecret = false, nil
		if autoIndex then
			local shot = Raw(autoIndex)
			if close and known[autoIndex] == false then
				deadZone = true
				known[autoIndex] = true -- the target is within the spell's reach, only under its minimum
			elseif close and issecretvalue(shot) then
				deadZoneSecret = shot
			elseif not closeKnown and known[autoIndex] == false then
				known[autoIndex] = "?" -- "no" means too far or too close, and nothing says which
			end
		end

		-- lo: the farthest check that says no (the target is beyond it); hi: the nearest that says yes.
		local first, last, lo, hi = 1, #list, nil, nil
		while first <= last do
			local mid = math.floor((first + last) / 2)
			local yes = Ask(mid)
			if yes == nil then
				-- This one cannot tell: the nearest one inside the window that can (below first, then above).
				local found
				for step = 1, last - first do
					local j = mid - step
					if j >= first and j <= last then
						local a = Ask(j)
						if a ~= nil then found, yes = j, a end
					end
					if not found then
						j = mid + step
						if j >= first and j <= last then
							local a = Ask(j)
							if a ~= nil then found, yes = j, a end
						end
					end
					if found then break end
				end
				if not found then break end
				mid = found
			end
			if yes then hi, last = mid, mid - 1 else lo, first = mid, mid + 1 end
		end
		sampleAnswer, sampleArg = nil, nil

		local reading = into or {}
		reading.tone, reading.deadZone, reading.deadZoneSecret, reading.outOfRange = "normal", deadZone, deadZoneSecret, false
		reading.lo, reading.hi, reading.friendly, reading.list, reading.text = lo, hi, friendly and true or false, list, nil
		local loYards, hiYards = lo and list[lo].yards, hi and list[hi].yards
		local _, max = AutoShotRange()
		if friendly then
			reading.text = BracketText("", list, lo, hi, nil)
		elseif deadZone or (hiYards and hiYards <= DEAD_ZONE_EDGE) then
			reading.text, reading.tone = "Too close", "dead"
		elseif loYards and max and loYards >= max then
			reading.text, reading.tone, reading.outOfRange = BracketText("red", list, nil, nil, max), "red", true
		elseif loYards then
			reading.text = BracketText("", list, lo, hiYards and hi or nil, nil)
		end
		return reading
	end

	-- Two readings say the same (the bar and the readout would be painted the same). A secret answer in either is never
	-- the same: it cannot be compared, only drawn from.
	function SameReading(a, b)
		if not (a and b) then return a == b end
		if type(a.deadZoneSecret) ~= "nil" or type(b.deadZoneSecret) ~= "nil" then return false end
		return a.lo == b.lo and a.hi == b.hi and a.list == b.list and a.text == b.text and a.tone == b.tone
			and a.deadZone == b.deadZone and a.outOfRange == b.outOfRange and a.friendly == b.friendly
	end

	function RedRGB()
		local color = RED_FONT_COLOR
		if type(color) == "table" and type(rawget(color, "r")) == "number" then return color.r, color.g, color.b end
		return 1, 0.125, 0.125
	end

	-- Range colour: a semantic colour for how far the target is, from the bracket our checks found (never from a raw
	-- answer, so a secret is never touched). Too close = the dead zone colour (red); in reach it runs orange, yellow,
	-- green by the bracket's middle, and teal for the last bracket that ends at Auto Shot's own reach (35 yd, 41 with
	-- Hawk Eye: whatever the spell says). Past that reach: grey, not red - red already means "too close", and in "Box
	-- only" there is no text to tell the two apart (the bar itself says "Out of range" in red there, Out of range: Red).
	local RANGE_TEAL = { 0.22, 0.84, 0.78 }
	RANGE_GREY = { 0.55, 0.55, 0.55 }
	local RANGE_STOPS = { -- yards, colour
		{ 8, { 1.00, 0.50, 0.15 } },
		{ 20, { 1.00, 0.84, 0.22 } },
		{ 30, { 0.40, 0.86, 0.32 } },
	}
	RANGE_COLOR_CHOICES = {
		{ value = "text", label = "Text" }, { value = "box", label = "Box" }, { value = "boxOnly", label = "Box only" }, { value = "off", label = "Off" },
	}

	-- The colour stops, with Auto Shot's own reach as the last (teal) one; made again only when that reach changed.
	local stopsFor, stops = false, nil
	local function RangeStops()
		local _, max = AutoShotRange()
		if stops and stopsFor == max then return stops end
		stops, stopsFor = { RANGE_STOPS[1], RANGE_STOPS[2], RANGE_STOPS[3] }, max
		if max and max > RANGE_STOPS[3][1] then stops[4] = { max, RANGE_TEAL } end
		return stops
	end

	-- r, g, b for a reading, or nil when it has no range colour (no bracket, or a friendly target: no Auto Shot there).
	function RangeColor(reading)
		if not (reading and reading.text) or reading.friendly then return nil end
		if reading.tone == "dead" then
			if db.deadZone then return db.deadZoneColor[1], db.deadZoneColor[2], db.deadZoneColor[3] end
			return RedRGB()
		end
		if reading.tone == "red" then return RANGE_GREY[1], RANGE_GREY[2], RANGE_GREY[3] end
		local list = reading.list
		local hi = reading.hi and list[reading.hi]
		if not hi then return nil end
		if hi.kind == "autoShot" then return RANGE_TEAL[1], RANGE_TEAL[2], RANGE_TEAL[3] end
		local lo = reading.lo and list[reading.lo]
		local yards = ((lo and lo.yards or DEAD_ZONE_EDGE) + hi.yards) / 2
		local stops = RangeStops()
		if yards <= stops[1][1] then local c = stops[1][2] return c[1], c[2], c[3] end
		for i = 2, #stops do
			if yards <= stops[i][1] then
				local a, b = stops[i - 1], stops[i]
				local t = (yards - a[1]) / (b[1] - a[1])
				return a[2][1] + (b[2][1] - a[2][1]) * t, a[2][2] + (b[2][2] - a[2][2]) * t, a[2][3] + (b[2][3] - a[2][3]) * t
			end
		end
		local c = stops[#stops][2]
		return c[1], c[2], c[3]
	end

	function HasTarget()
		local ok, exists = pcall(UnitExists, "target")
		if not (ok and Known(exists) == true) then return false end
		local okDead, dead = pcall(UnitIsDeadOrGhost, "target")
		return not (okDead and Known(dead) == true)
	end
end

--------------------------------------------------------------------------------
-- One bar
--------------------------------------------------------------------------------

-- Auto Shot's stand-still (build 70425: "Auto Shot now requires you to stand still for 0.5 seconds before shooting";
-- in game it feels like 0.7, the user 2026-10-17 - latency): the ranged bar's last part. autoShotStill sets it.
local Shot = {} -- Auto Shot's stand-still (one local: the main chunk is near Lua's 200)
function Shot.Still()
	local s = tonumber(db and db.autoShotStill) or 0.7
	return math.max(0.3, math.min(1.2, s))
end
local LIGHT_RED = { 1, 0.45, 0.40 } -- DESIGN.md's light red: the window while moving, a tick that clips the swing
local SEAL_DURATION = 30
-- The seals' colours on the main-hand bar (docs/mockups/wave2.html SEALS), by the words after "Seal of ".
local SEALS = {
	["Righteousness"] = { 0.60, 0.80, 1.00 },
	["the Crusader"] = { 1.00, 0.82, 0.25 },
	["Command"] = { 1.00, 0.50, 0.20 },
	["Justice"] = { 0.75, 0.45, 1.00 },
	["Light"] = { 1.00, 0.95, 0.60 },
	["Wisdom"] = { 0.35, 0.60, 1.00 },
}
local SEAL_LABELS = { ["the Crusader"] = "Crusader" }
local JUDGEMENT = "Judgement"
local SLOT_SWINGS = { [16] = "mainHand", [17] = "offHand", [18] = "ranged" } -- inventory slot -> swing key
local SPEED_INDEX = { mainHand = 1, offHand = 2, ranged = 3 } -- UnitAttackSpeed's returns

local moving = false -- between PLAYER_STARTED_MOVING and STOPPED_MOVING (test mode walks you too)
local sampleOwned = false -- the self-test set its own stand-ins (ns.SwingTimer.Sample): test mode leaves them be
local cast -- the cast running now: { endsAt, guid, spell }; our own spell's cast time, never secret
local seal -- the paladin's seal on the main-hand bar: { label, color }, until Judgement or 30 s
local sealToken = 0

-- Your world latency in seconds (GetNetStats' fourth return, ms); 0 when it cannot be read.
local function Latency()
	local ok, _, _, _, world = pcall(GetNetStats)
	if ok and type(world) == "number" and not issecretvalue(world) and world > 0 then return world / 1000 end
	return 0
end

-- The width of the bar's fill, from the bar's own size (the fill is anchored inside it, 1 unit each side).
local function FillWidth(bar)
	local width = bar:GetWidth()
	if type(width) ~= "number" or issecretvalue(width) then return 0 end
	return math.max(0, width - 2)
end

local function SetWindowAlpha(bar, alpha)
	bar.window:SetAlpha(alpha)
	bar.windowEdge:SetAlpha(alpha)
	bar.latency:SetAlpha(alpha)
end

-- The window's colour: light red on the ranged bar while the shot is held (you were moving when it came: Stand still
-- warning), else white.
local function PaintWindow(bar)
	-- (the ready bar held for the range or the target is not waiting for you: white)
	if bar.swing.ranged and bar.phase == "held" and db.windowMoving and (not bar.ready or bar.holdReason == "moving") then
		bar.window:SetColorTexture(LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3], 0.55)
		bar.windowEdge:SetColorTexture(LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3], 1)
	else
		bar.window:SetColorTexture(1, 1, 1, 0.17)
		bar.windowEdge:SetColorTexture(1, 1, 1, 0.6)
	end
end

-- Seconds of a bar's end window and of the latency part in it; 0 when the bar's mark is off.
local function WindowSeconds(bar)
	if bar.swing.ranged then return db.autoShotWindow and Shot.Still() or 0, 0 end
	if not db.swingWindow then return 0, 0 end
	return db.swingWindowLength or 0.4, db.swingWindowLatency and Latency() or 0
end

local function HideWindow(bar)
	bar.window:Hide()
	bar.windowEdge:Hide()
	bar.latency:Hide()
end

-- The window at the bar's right end, sized once per swing (it never moves during one).
local function LayoutWindow(bar)
	if not (bar.endsAt and bar.duration) then HideWindow(bar) return end
	local length, latency = WindowSeconds(bar)
	local total = math.min(length + latency, bar.duration)
	if total <= 0 then HideWindow(bar) return end
	local width = FillWidth(bar)
	bar.window:SetWidth(math.max(1, total / bar.duration * width))
	bar.window:Show()
	bar.windowEdge:Show()
	if latency > 0 then
		bar.latency:SetWidth(math.max(1, math.min(latency, total) / bar.duration * width))
		bar.latency:Show()
	else
		bar.latency:Hide()
	end
	PaintWindow(bar)
end

local function HideTick(bar)
	bar.tick:Hide()
	bar.tickEdge:Hide()
	bar.tickAt, bar.tickClip = nil, nil
end

-- The cast tick on one bar: where the running cast ends against this swing; pinned to the end in light red when it
-- ends after the swing would (the swing waits for it). Placed when a swing or a cast starts, never per frame.
-- bar.sampleTick (0..1, 1 = clips): the options preview's stand-in cast.
local function PlaceTick(bar)
	if not db.castTick then HideTick(bar) return end
	if cast and cast.endsAt < GetTime() then cast = nil end -- its end event never came (a quiet failure): it is over
	local at, clip
	if bar.sampleTick and bar.endsAt then
		at, clip = math.min(bar.sampleTick, 1), bar.sampleTick >= 1
	elseif cast and bar.endsAt and bar.startedAt and bar.duration and bar.duration > 0 then
		clip = cast.endsAt > bar.endsAt
		at = clip and 1 or math.max(0, (cast.endsAt - bar.startedAt) / bar.duration)
	end
	if not at then HideTick(bar) return end
	local x = at * FillWidth(bar)
	local height = db.height or 12
	for _, texture in ipairs({ bar.tickEdge, bar.tick }) do
		texture:ClearAllPoints()
		texture:SetPoint("CENTER", bar.fill, "LEFT", x, 0)
	end
	bar.tick:SetSize(2, height + 4)
	bar.tickEdge:SetSize(4, height + 6)
	if clip then
		bar.tick:SetColorTexture(LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3], 1)
	else
		bar.tick:SetColorTexture(1, 1, 1, 1)
	end
	bar.tick:Show()
	bar.tickEdge:Show()
	bar.tickAt, bar.tickClip = at, clip
end

local function PlaceTicks()
	for _, bar in pairs(bars) do PlaceTick(bar) end
end

-- The bar's own colour: the seal's on the main-hand bar while one is on (Seal colours), else the chosen colour.
local function BarRGB(bar)
	if seal and db.sealColors and bar.swing.key == "mainHand" then return seal.color[1], seal.color[2], seal.color[3] end
	return db.color[1], db.color[2], db.color[3]
end

-- The bar's name: the seal on the main-hand bar while one is on, else the swing type.
local function BarLabel(bar)
	if seal and db.sealColors and bar.swing.key == "mainHand" then return seal.label end
	return bar.swing.label
end

-- The engine's timer pieces (all in the live dump; rulebook section 14). Without them a bar runs on an OnUpdate.
local function EngineTimers()
	return C_DurationUtil and C_DurationUtil.CreateDuration and C_DurationUtil.CreateDurationTextBinding
		and C_StringUtil and C_StringUtil.CreateNumericRuleFormatter and Enum.NumericRuleFormatRounding
		and Enum.StatusBarTimerDirection and Enum.StatusBarInterpolation and true or false
end

-- Tenths of a second, rounded up so the last moment of a swing never reads 0.0. One formatter for every bar.
local timeFormatter
local function TimeFormatter()
	if not timeFormatter then
		timeFormatter = C_StringUtil.CreateNumericRuleFormatter()
		timeFormatter:SetBreakpoints({ { threshold = 0, format = "%.1f", step = 0.1, rounding = Enum.NumericRuleFormatRounding.Up } })
	end
	return timeFormatter
end

-- A bar's duration object and countdown binding, made once. The binding writes bar.time from the duration on the
-- client side. false when the engine pieces are missing or refuse: the bar then runs on OnUpdate below.
local function SetUpEngine(bar)
	if not EngineTimers() then return false end
	local ok = pcall(function()
		bar.dur = C_DurationUtil.CreateDuration()
		local binding = C_DurationUtil.CreateDurationTextBinding()
		binding:SetFontString(bar.time)
		binding:SetDuration(bar.dur)
		binding:SetFormatter(TimeFormatter())
		binding:SetUpdateInterval(0.05)
		binding:SetZeroDurationText("")
		binding:SetExpiredText("")
		binding:SetEnabled(false)
		bar.binding = binding
	end)
	return ok and bar.dur ~= nil and bar.binding ~= nil
end

-- An enabled bar shows while it is moved or tested, while it swings, and between swings with "Hide between swings"
-- off. Out of range marks only a running swing (report 20261017-090445: an idle bar never comes up for it). "..." still rules: it hides the container the bars sit in.
local function Visibility(bar)
	if bar.loop then return end
	if not db[bar.swing.key] then bar:Hide() return end
	-- the ready bar in melee (Shot.HoldReason "melee"): only the melee bar shows there (the user, 0.92.5)
	if bar.ready and bar.holdReason == "melee" and not Moving() then bar:Hide() return end
	bar:SetShown(Moving() or bar.endsAt ~= nil or not db.hideWhenReady)
end

-- A bar at rest: empty, no text. A bar the engine's timer owns does not repaint from SetValue, so it is parked on a
-- finished RemainingTime duration, which paints a static empty bar (Naowh's IdleRow, combat.md 2.1).
local function IdleBar(bar)
	if bar.engine then
		pcall(bar.binding.SetEnabled, bar.binding, false)
		bar.dur:SetTimeFromStart(GetTime() - 1, 1)
		if not pcall(bar.fill.SetTimerDuration, bar.fill, bar.dur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.RemainingTime) then
			bar.fill:SetValue(0)
		end
	else
		bar.fill:SetValue(0)
	end
	bar.time:SetText("")
end

-- The swing is over (or stopped): the end timer and any OnUpdate go, the bar rests.
local function StopSwing(bar)
	bar.swingId = (bar.swingId or 0) + 1
	if bar.endTimer then bar.endTimer:Cancel() bar.endTimer = nil end
	if bar.lineTimer then bar.lineTimer:Cancel() bar.lineTimer = nil end
	bar.phase = nil -- Auto Shot's stand-still (Shot.Hold below) goes with the swing
	if bar.ring then bar.ring:Hide() end
	if bar.holdText then bar.holdText:Hide() end
	bar:SetScript("OnUpdate", nil)
	bar.endsAt = nil
	IdleBar(bar)
	HideWindow(bar)
	HideTick(bar)
	Shot.Clear(bar) -- the ready state (or its fade) goes with it
end

local function EndSwing(bar)
	StopSwing(bar)
	if bar.loop then bar.loop() return end -- the options preview: swing after swing
	if testing and testRestart and db[bar.swing.key] then testRestart(bar) return end -- test mode: swing after swing
	-- Auto Shot still repeating: the ranged bar stays up ready, full while the shot can go (it was full a moment ago)
	if bar.swing.ranged and Shot.Ready(bar, true) then return end
	Visibility(bar)
end

-- The fallback: a client without the engine timers fills the bar and writes the text from Lua, during a swing only.
-- The ready fill runs on its own length (bar.timing) and stays full past its end.
local function OnUpdate(bar)
	local remaining = bar.endsAt - GetTime()
	if remaining <= 0 then
		if bar.ready then bar:SetScript("OnUpdate", nil) bar.fill:SetValue(1) return end
		EndSwing(bar)
		return
	end
	bar.fill:SetValue(1 - remaining / (bar.timing or bar.duration))
	if db.showTime then bar.time:SetFormattedText("%.1f", remaining) end
end

-- Auto Shot's stand-still on the ranged bar (the user, 2026-10-17, the pick "C, edge" of docs/mockups/autoshot-stand-
-- still.html, and: "if you waited out the swing while running you must stand still 0.5 s to shoot, and now the bar is
-- already full, so if you don't stop in time you don't know how long to stand"). The last Shot.Still() of the swing
-- is the window. At its line (bar.lineTimer):
--   * standing: "aim" - the fill runs on through the window, a white ring round the bar (Stand still warning on);
--   * moving: "held" - the fill stops at the line, the ring and the window go light red, "Stand still" in the middle,
--     the time shows the stand-still seconds; no end timer runs (the shot waits for you).
-- Stopping while held: "aim" again from the line, the window filling over Shot.Still() as the time counts it down -
-- how long to stand. Moving while aiming: held again, back at the line. The shot (the next PLAYER_SWING) starts the
-- next swing and everything goes; an aim that ran out without a shot (out of range, line of sight) ends the swing as
-- before. Only with the Auto Shot window on, never on a preview's looping bar.
function Shot.Cue(bar)
	local phase = db.windowMoving and bar.phase or nil
	-- no cue while no shot can go: out of range, inside the dead zone (review 0.92.6: "Stand still" over "Out of range")
	local reading = bar.reading
	if bar.outOfRange or (reading and (reading.outOfRange or reading.deadZone)) then phase = nil end
	-- the ready bar held for anything but moving (the dead zone, range, no target): no stand-still cue either
	local blocked = bar.ready and bar.phase == "held" and bar.holdReason ~= "moving"
	if blocked then phase = nil end
	local held = phase == "held"
	if phase and not bar.ring then
		bar.ring = CreateFrame("Frame", nil, bar)
		bar.ring:SetPoint("TOPLEFT", -2, 2)
		bar.ring:SetPoint("BOTTOMRIGHT", 2, -2)
		bar.ringBorder = Style.Border(bar.ring, "line", "OVERLAY")
	end
	if bar.ring then
		if phase then
			local r, g, b = 1, 1, 1
			if held then r, g, b = LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3] end
			bar.ringBorder:SetRGBA(r, g, b, held and 1 or 0.85)
			bar.ring:Show()
		else
			bar.ring:Hide()
		end
	end
	-- "Stand still" whenever the shot waits (a stopped bar needs its reason, review 0.92.6), the warning or not
	local waiting = not blocked and (bar.phase == "held" and phase ~= nil or (bar.phase == "held" and not db.windowMoving and not (bar.outOfRange or (reading and (reading.outOfRange or reading.deadZone)))))
	if bar.holdText then bar.holdText:SetShown(waiting and true or false) end
	if bar.window:IsShown() then PaintWindow(bar) end
end

-- The fill parked at a fraction of the bar (the engine's timer owns it: a very long duration that far in, which moves
-- a millionth a second), its countdown off and the stand-still seconds written instead.
function Shot.Park(bar, fraction, text)
	if bar.engine then
		pcall(bar.binding.SetEnabled, bar.binding, false)
		-- a start of 1 s or later (GetTime counts from the machine's start; a start at 0 or below may read as none)
		local now = GetTime()
		local long = math.min(1e6, (now - 1) / math.max(fraction, 1e-3))
		local parked = long > 1 and pcall(bar.dur.SetTimeFromStart, bar.dur, now - fraction * long, long)
			and pcall(bar.fill.SetTimerDuration, bar.fill, bar.dur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.ElapsedTime)
		if not parked then return false end -- refused: the caller ends the swing (an engine-owned fill ignores SetValue)
	else
		bar:SetScript("OnUpdate", nil)
		bar.fill:SetValue(fraction)
	end
	if db.showTime then bar.time:SetText(text) else bar.time:SetText("") end
	return true
end

local HOLD_MOST = 10 -- s a shot may wait for you before the bar gives up (no Auto Shot comes, review 0.92.6)
function Shot.Hold(bar)
	if not (bar.duration and bar.endsAt) then return end
	-- Auto Shot stopped (the mob died, you stopped it): nothing waits, the swing is over
	if Shot.repeating == false then EndSwing(bar) return end
	local still = Shot.Still()
	bar.phase = "held"
	if bar.endTimer then bar.endTimer:Cancel() bar.endTimer = nil end
	bar.swingId = (bar.swingId or 0) + 1 -- an end timer already fired for the old id is a no-op
	if not Shot.Park(bar, math.max(0, (bar.duration - still) / bar.duration), ("%.1f"):format(still)) then EndSwing(bar) return end
	bar.endsAt = GetTime() + still -- still a running swing for the other marks; nothing ends it while held
	local id = bar.swingId
	bar.endTimer = C_Timer.NewTimer(HOLD_MOST, function() bar.onEnd(id) end) -- held this long: over
	Shot.Cue(bar)
end

-- From the line again: the window fills over the stand-still seconds, then the swing ends unless a shot came first.
function Shot.Aim(bar)
	if not bar.duration then return end
	local still, now = Shot.Still(), GetTime()
	local id = (bar.swingId or 0) + 1
	bar.swingId = id
	bar.phase = "aim"
	bar.startedAt, bar.endsAt = now - (bar.duration - still), now + still
	local engine = false
	if bar.engine then
		engine = pcall(bar.dur.SetTimeFromStart, bar.dur, bar.startedAt, bar.duration)
			and pcall(bar.fill.SetTimerDuration, bar.fill, bar.dur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.ElapsedTime)
		if engine then pcall(bar.binding.SetEnabled, bar.binding, db.showTime and true or false) else bar.engine = false end
	end
	if bar.endTimer then bar.endTimer:Cancel() bar.endTimer = nil end
	if engine then
		bar.endTimer = C_Timer.NewTimer(still, function() bar.onEnd(id) end)
	else
		bar:SetScript("OnUpdate", OnUpdate)
	end
	Shot.Cue(bar)
end

-- The line of the window: aim standing, held moving.
function Shot.AtLine(bar)
	if moving then Shot.Hold(bar) else
		bar.phase = "aim"
		Shot.Cue(bar)
	end
end

-- Moving started or stopped: the ranged bar's stand-still follows.
function Shot.Moved(bar)
	if bar and bar.ready then Shot.Ready(bar) return end -- the ready bar: held while you move, filling once you stand
	if not (bar and bar.phase) then return end
	if moving and bar.phase == "aim" then Shot.Hold(bar)
	elseif not moving and bar.phase == "held" then Shot.Aim(bar) end
end

local function StartSwing(bar, duration)
	-- UnitAttackSpeed is a plain number out of combat and a secret in combat (live dump 2026-09-22): test mode may
	-- hand one over, and a secret cannot be compared or used in arithmetic.
	if type(duration) ~= "number" or (issecretvalue and issecretvalue(duration)) or duration <= 0 then return end
	if bar.endTimer then bar.endTimer:Cancel() bar.endTimer = nil end
	Shot.Clear(bar) -- the shot after the ready bar: this swing takes the bar over as it is, nothing flashes
	local now = GetTime()
	bar.duration, bar.endsAt, bar.startedAt = duration, now + duration, now
	local id = (bar.swingId or 0) + 1
	bar.swingId = id
	local engine = false
	if bar.engine then
		engine = pcall(bar.dur.SetTimeFromStart, bar.dur, now, duration)
		engine = engine and pcall(bar.fill.SetTimerDuration, bar.fill, bar.dur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.ElapsedTime)
		if engine then
			pcall(bar.binding.SetEnabled, bar.binding, db.showTime and true or false)
			-- The end of this swing; a newer swing makes it a no-op (the id).
			bar.endTimer = C_Timer.NewTimer(duration, function() bar.onEnd(id) end)
		else
			bar.engine = false -- refused once: this bar runs on OnUpdate from now on
		end
	end
	if not engine then bar.fill:SetValue(0) end
	-- The marks for this swing: the end window, and the cast tick against it (a cast running on: it moves now).
	LayoutWindow(bar)
	PlaceTick(bar)
	-- Auto Shot's stand-still: at the window's line it aims or holds (Shot.AtLine); a new shot clears the last one's
	bar.phase = nil
	if bar.lineTimer then bar.lineTimer:Cancel() bar.lineTimer = nil end
	Shot.Cue(bar)
	if bar.swing.ranged and db.autoShotWindow and not bar.loop then
		local still = Shot.Still()
		if still < duration * 0.9 then bar.lineTimer = C_Timer.NewTimer(duration - still, function() bar.onLine(id) end) end
	end
	bar:Show()
	Visibility(bar)
	if not engine then bar:SetScript("OnUpdate", OnUpdate) end
end

local function CreateBar(swing, parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar.swing = swing
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar.border = Style.Border(bar, "line", "BORDER")
	bar.border:SetRGBA(0, 0, 0, 1)

	bar.fill = CreateFrame("StatusBar", nil, bar)
	bar.fill:SetPoint("TOPLEFT", 1, -1)
	bar.fill:SetPoint("BOTTOMRIGHT", -1, 1)
	bar.fill:SetMinMaxValues(0, 1)
	bar.fill:SetValue(0)

	bar.spark = bar.fill:CreateTexture(nil, "OVERLAY")
	bar.spark:SetColorTexture(1, 1, 1, 0.9)
	bar.spark:SetWidth(1)
	-- The end window at the bar's right end, over the fill: Auto Shot's wind-up, or the melee swing's last moments
	-- with the latency part brighter at the very end (LayoutWindow sizes it per swing).
	bar.window = bar.fill:CreateTexture(nil, "OVERLAY", nil, -3)
	bar.window:SetPoint("TOPRIGHT")
	bar.window:SetPoint("BOTTOMRIGHT")
	bar.windowEdge = bar.fill:CreateTexture(nil, "OVERLAY", nil, -2)
	bar.windowEdge:SetWidth(1)
	bar.windowEdge:SetPoint("TOPLEFT", bar.window, "TOPLEFT")
	bar.windowEdge:SetPoint("BOTTOMLEFT", bar.window, "BOTTOMLEFT")
	bar.latency = bar.fill:CreateTexture(nil, "OVERLAY", nil, -2)
	bar.latency:SetColorTexture(1, 1, 1, 0.34)
	bar.latency:SetPoint("TOPRIGHT")
	bar.latency:SetPoint("BOTTOMRIGHT")
	-- The cast tick: 2 wide and 4 taller than the bar, white on a black edge (light red when the cast clips the
	-- swing). Over the fill and the window, under the texts (OVERLAY 3).
	bar.tickEdge = bar.fill:CreateTexture(nil, "OVERLAY", nil, 1)
	bar.tickEdge:SetColorTexture(0, 0, 0, 1)
	bar.tick = bar.fill:CreateTexture(nil, "OVERLAY", nil, 2)
	bar.tick:SetColorTexture(1, 1, 1, 1)
	HideWindow(bar)
	HideTick(bar)

	bar.time = bar.fill:CreateFontString(nil, "OVERLAY")
	bar.time:SetDrawLayer("OVERLAY", 3)
	if SystemFont_NamePlate then bar.time:SetFontObject(SystemFont_NamePlate) end -- "Default" outline = this font's slug halo
	bar.time:SetPoint("RIGHT", -3, 0)
	bar.name = bar.fill:CreateFontString(nil, "OVERLAY")
	bar.name:SetDrawLayer("OVERLAY", 3)
	if SystemFont_NamePlate then bar.name:SetFontObject(SystemFont_NamePlate) end
	bar.name:SetPoint("LEFT", 3, 0)
	-- "Out of range" in the bar's middle (Out of range: Red), in the same font as the two above (StyleBar).
	bar.rangeText = bar.fill:CreateFontString(nil, "OVERLAY")
	bar.rangeText:SetDrawLayer("OVERLAY", 3)
	if SystemFont_NamePlate then bar.rangeText:SetFontObject(SystemFont_NamePlate) end
	bar.rangeText:SetPoint("CENTER")
	bar.rangeText:SetText(OUT_OF_RANGE_TEXT)
	bar.rangeText:Hide()
	-- Auto Shot held (Shot.Hold): "Stand still" in the middle, and a 1-unit ring 2 out round the bar (Shot.Cue).
	bar.holdText = bar.fill:CreateFontString(nil, "OVERLAY")
	bar.holdText:SetDrawLayer("OVERLAY", 3)
	if SystemFont_NamePlate then bar.holdText:SetFontObject(SystemFont_NamePlate) end
	bar.holdText:SetPoint("CENTER")
	bar.holdText:SetText("Stand still")
	bar.holdText:Hide()
	-- (the ring is made the first time it shows: Shot.Cue)
	bar.engine = SetUpEngine(bar)
	bar.onEnd = ns.Guard("swing timer")(function(id)
		if bar.swingId == id and bar.endsAt then EndSwing(bar) end
	end)
	bar.onLine = ns.Guard("swing timer")(function(id)
		if bar.swingId == id and bar.endsAt then Shot.AtLine(bar) end
	end)
	-- Auto Shot ready: a SENT stood its defer (Shot.Sync), and the fade ended (Shot.Faded).
	bar.onSent = ns.Guard("swing timer")(function(token) Shot.Sync(bar, token) end)
	bar.onFaded = ns.Guard("swing timer")(function() if bar.fading then Shot.Faded(bar) end end)
	return bar
end

-- The two colours EvaluateColorFromBoolean picks between, made once and refilled per paint.
local inReachColor, deadZoneColor
local function PaintSecretShot(bar, shot, r, g, b, dead)
	if db.deadZone then
		inReachColor = inReachColor or CreateColor(r, g, b, 1)
		deadZoneColor = deadZoneColor or CreateColor(dead[1], dead[2], dead[3], 1)
		inReachColor.r, inReachColor.g, inReachColor.b, inReachColor.a = r, g, b, 1
		deadZoneColor.r, deadZoneColor.g, deadZoneColor.b, deadZoneColor.a = dead[1], dead[2], dead[3], 1
		local color = C_CurveUtil.EvaluateColorFromBoolean(shot, inReachColor, deadZoneColor)
		bar.fill:SetStatusBarColor(color:GetRGB())
		-- No shot to time in the dead zone: the window goes there, drawn from the same boolean.
		bar.window:SetAlphaFromBoolean(shot, 1, 0)
		bar.windowEdge:SetAlphaFromBoolean(shot, 1, 0)
		bar:SetAlpha(1)
	end
end

-- The ranged bar's distance readout sits on the bar's middle ("Inside") and shows: the warning text would lie under
-- it, so the text stays off there (the red fill still warns; the readout says how far).
local function ReadoutCovers(bar)
	return bar.swing.ranged and ReadoutOn() and (bar.loop or OnBar()) and db.distancePlace == "inside" and bar.reading ~= nil
		and bar.reading.text ~= nil
end

-- The warning text ("Out of range", or "Too close" in the dead zone) on or off; the swing type's name goes while it
-- shows, and the time left too where the text would reach it on a narrow bar (bar.rangeHidesTime, FitRangeText).
local function ShowRangeText(bar, on, label)
	if on and ReadoutCovers(bar) then on = false end
	if on then bar.rangeText:SetText(label or OUT_OF_RANGE_TEXT) end
	bar.rangeText:SetShown(on)
	bar.rangeText:SetAlpha(1)
	bar.name:SetAlpha(on and 0 or 1)
	bar.time:SetAlpha((on and bar.rangeHidesTime) and 0 or 1)
end

-- Red from a secret answer (true = in reach; false = out of it, or Auto Shot's dead zone with label "Too close"),
-- drawn from it, never read or compared: the fill picks the bar's colour or red, the text and the texts it covers take
-- their alpha from the same boolean.
local outOfRangeColor
local function PaintSecretRange(bar, inRange, r, g, b, label)
	inReachColor = inReachColor or CreateColor(r, g, b, 1)
	outOfRangeColor = outOfRangeColor or CreateColor(1, 0, 0, 1)
	local rr, rg, rb = RedRGB()
	inReachColor.r, inReachColor.g, inReachColor.b, inReachColor.a = r, g, b, 1
	outOfRangeColor.r, outOfRangeColor.g, outOfRangeColor.b, outOfRangeColor.a = rr, rg, rb, 1
	local color = C_CurveUtil.EvaluateColorFromBoolean(inRange, inReachColor, outOfRangeColor)
	bar.fill:SetStatusBarColor(color:GetRGB())
	if ReadoutCovers(bar) then return end
	bar.rangeText:SetText(label or OUT_OF_RANGE_TEXT)
	bar.rangeText:Show()
	bar.rangeText:SetAlphaFromBoolean(inRange, 0, 1)
	bar.name:SetAlphaFromBoolean(inRange, 1, 0)
	if bar.rangeHidesTime then bar.time:SetAlphaFromBoolean(inRange, 1, 0) end
end

-- A font string's width at its own size; 0 when it cannot be read.
local function TextWidth(fs)
	local ok, width = pcall(fs.GetUnboundedStringWidth or fs.GetStringWidth, fs)
	if ok and type(width) == "number" and not issecretvalue(width) and width > 0 then return width end
	return 0
end

-- "Out of range" whole on the bar: a bar too narrow for it at the chosen size (Friz 10 is about 60 wide, the narrowest
-- bar's fill 58) scales the text down to fit, to half at least (bar.rangeScale). The time left at the right edge goes
-- while the text shows when the two would meet (bar.rangeHidesTime); measured as "0.0" in the same font. "Too close"
-- (the dead zone) is shorter and fits wherever this does.
local function FitRangeText(bar)
	local text = bar.rangeText
	pcall(text.SetTextScale, text, 1)
	text:SetText("0.0")
	local timeWidth = TextWidth(text)
	text:SetText(OUT_OF_RANGE_TEXT)
	local width, fill = TextWidth(text), FillWidth(bar)
	bar.rangeFitPending = width == 0 or nil -- the font not loaded yet: fitted again at the next paint
	local room, scale = fill - 4, 1
	if width > room and width > 0 and room > 0 then
		scale = math.max(0.5, room / width)
		pcall(text.SetTextScale, text, scale)
	end
	bar.rangeScale = scale
	bar.rangeHidesTime = db.showTime and (fill + width * scale) / 2 + 2 > fill - 3 - timeWidth or false
end

-- Auto Shot's secret answer near the target with "Dead zone colour" off: the dead zone follows Out of range (Red: red
-- and "Too close", the Auto Shot window gone; Dim: 0.4; Off: nothing), drawn from the answer, never read.
local function PaintSecretDeadZone(bar, shot, r, g, b)
	local mode = OutOfRangeMode()
	if mode == "dim" then
		bar:SetAlphaFromBoolean(shot, 1, OUT_OF_RANGE_ALPHA)
	elseif mode == "red" then
		PaintSecretRange(bar, shot, r, g, b, TOO_CLOSE_TEXT)
		bar.window:SetAlphaFromBoolean(shot, 1, 0)
		bar.windowEdge:SetAlphaFromBoolean(shot, 1, 0)
	end
end

-- The bar's colour and alpha from what is known about range: Blizzard's range event (bar.outOfRange, or its secret
-- answer in bar.inRangeSecret) and our own reading (bar.reading). Instant, no fades (the mockup: like Blizzard's
-- action bar range colour).
-- Out of range, every bar, from the game's own range check for its swing type: Red turns the fill red and says so,
-- Dim fades the bar to 0.4 (wave 2's "Dim out of range"), Off leaves it be. The dead zone colour comes first; without
-- it the dead zone follows the same choice, saying "Too close".
local function PaintColours(bar)
	local r, g, b = BarRGB(bar)
	local dead = db.deadZoneColor
	local reading = bar.reading
	local mode = OutOfRangeMode()
	bar.fill:SetStatusBarColor(r, g, b)
	SetWindowAlpha(bar, 1)
	ShowRangeText(bar, false)
	bar:SetAlpha(1)
	if reading and reading.deadZone then
		if db.deadZone then
			bar.fill:SetStatusBarColor(dead[1], dead[2], dead[3])
			SetWindowAlpha(bar, 0) -- no shot to time in the dead zone
		elseif mode == "dim" then
			bar:SetAlpha(OUT_OF_RANGE_ALPHA)
		elseif mode == "red" then
			bar.fill:SetStatusBarColor(RedRGB())
			SetWindowAlpha(bar, 0)
			ShowRangeText(bar, true, TOO_CLOSE_TEXT)
		end
		return
	end
	if reading and type(reading.deadZoneSecret) ~= "nil" then
		-- Auto Shot's answer is secret: true = in reach, false = the dead zone. Drawn from it, never read.
		local ok
		if db.deadZone then
			ok = pcall(PaintSecretShot, bar, reading.deadZoneSecret, r, g, b, dead)
		else
			ok = pcall(PaintSecretDeadZone, bar, reading.deadZoneSecret, r, g, b)
		end
		if ok then return end
		bar.fill:SetStatusBarColor(r, g, b)
		SetWindowAlpha(bar, 1)
		ShowRangeText(bar, false)
		bar:SetAlpha(1)
	end
	if mode == "off" then return end
	local out
	-- the ready bar with no hostile target follows Out of range too (Shot.HoldReason "target")
	if (reading and reading.outOfRange) or (bar.ready and bar.holdReason == "target") then
		out = true
	elseif type(bar.inRangeSecret) ~= "nil" then
		local ok
		if mode == "dim" then
			ok = pcall(bar.SetAlphaFromBoolean, bar, bar.inRangeSecret, 1, OUT_OF_RANGE_ALPHA)
		else
			ok = pcall(PaintSecretRange, bar, bar.inRangeSecret, r, g, b)
		end
		if ok then return end
		out = false -- refused: drawn as in range
		bar.fill:SetStatusBarColor(r, g, b)
	else
		out = bar.outOfRange
	end
	if not out then
		ShowRangeText(bar, false)
		bar:SetAlpha(1)
	elseif mode == "dim" then
		bar:SetAlpha(OUT_OF_RANGE_ALPHA)
	else
		bar.fill:SetStatusBarColor(RedRGB())
		ShowRangeText(bar, true)
	end
	if bar.phase then Shot.Cue(bar) end -- Auto Shot's stand-still cue steps aside out of range and in the dead zone
end

-- Colours, then whether the bar shows. A text measured before its font was loaded (width 0) is fitted again first.
local function PaintBar(bar)
	if bar.rangeFitPending then FitRangeText(bar) end
	PaintColours(bar)
	Visibility(bar)
end

--------------------------------------------------------------------------------
-- The distance text
--------------------------------------------------------------------------------

-- Each place with its own X/Y: choosing a place puts these back.
local PLACES = {
	left = { point = "RIGHT", relative = "LEFT", x = -6, y = 0 },
	right = { point = "LEFT", relative = "RIGHT", x = 6, y = 0 },
	above = { point = "BOTTOM", relative = "TOP", x = 0, y = 2 },
	below = { point = "TOP", relative = "BOTTOM", x = 0, y = -2 },
	inside = { point = "CENTER", relative = "CENTER", x = 0, y = 0 },
}
local PLACE_CHOICES = {
	{ value = "left", label = "Left" }, { value = "right", label = "Right" }, { value = "above", label = "Above" },
	{ value = "below", label = "Below" }, { value = "inside", label = "Inside" },
}

-- The distance text's outline: the shared four, and Shadow - no outline, a black drop shadow one pixel down right
-- (2026-10-11: the user found the thin outline harsh on the box's light fill).
local DISTANCE_OUTLINES = {}
for _, choice in ipairs(Style.OUTLINES) do DISTANCE_OUTLINES[#DISTANCE_OUTLINES + 1] = choice end
DISTANCE_OUTLINES[#DISTANCE_OUTLINES + 1] = { value = "shadow", label = "Shadow" }

-- Physical pixels (2026-10-11, the user: the box looked pixelated round its text and border). Nothing in the chain is
-- scaled with SetScale; the softness came from where things land: a box sized and placed in UI units sits on
-- fractions of a pixel (one unit is 0.75-1.9 pixels by UI scale and resolution), its 1-unit border drew 1 or 2
-- pixels wide by edge, and text centred in it started half a pixel off. Now the box's size, its place, its border and
-- the text's offset inside it are whole physical pixels (the nameplate glow's fix, Nameplates/Appearance.lua;
-- Blizzard's PixelUtil works the same: 768 / the screen's physical height is one pixel at scale 1).
-- (0.99.116: SpookieUI's one pixel helper, UI/Pixel.lua; this file had a copy.) value rounded to whole pixels of size
-- px (at least least pixels when given).
local function PixelSize(region) return ns.Pixel.Size(region) end
local function Snap(value, px, least) return ns.Pixel.Snap(value, px, least) end

-- The readout: its text, and the small box behind it for the "Box" and "Box only" range colours. One frame holds
-- both (the text over the box); the box is a flat fill with a border a shade darker (one UI unit rounded to whole
-- pixels, at least one), its four corner pixels left out, which at this size reads as a rounded corner and stays
-- crisp. Edges and fill are placed by FitBox.
local function CreateReadout(parent)
	local ro = { frame = CreateFrame("Frame", nil, parent) }
	ro.frame:SetSize(1, 1)
	ro.fill = ro.frame:CreateTexture(nil, "BACKGROUND")
	ro.edges = {}
	for i = 1, 4 do ro.edges[i] = ro.frame:CreateTexture(nil, "BORDER") end
	for _, texture in ipairs({ ro.fill, unpack(ro.edges) }) do
		pcall(texture.SetSnapToPixelGrid, texture, true)
		pcall(texture.SetTexelSnappingBias, texture, 0)
	end
	ro.text = ro.frame:CreateFontString(nil, "OVERLAY")
	ro.text:SetFont(Style.GAME_FONT, 10, "OUTLINE")
	ro.text:Hide()
	ro.fill:Hide()
	for _, edge in ipairs(ro.edges) do edge:Hide() end
	return ro
end

-- The fill and the four edges for a border of t: each edge stops t short of the corners.
local function PlaceEdges(ro, t)
	if ro.edgeWidth == t then return end
	ro.edgeWidth = t
	ro.fill:ClearAllPoints()
	ro.fill:SetPoint("TOPLEFT", t, -t)
	ro.fill:SetPoint("BOTTOMRIGHT", -t, t)
	for i, e in ipairs({ { "TOPLEFT", t, 0, "TOPRIGHT", -t, 0, true }, { "BOTTOMLEFT", t, 0, "BOTTOMRIGHT", -t, 0, true },
		{ "TOPLEFT", 0, -t, "BOTTOMLEFT", 0, t }, { "TOPRIGHT", 0, -t, "BOTTOMRIGHT", 0, t } }) do
		local edge = ro.edges[i]
		edge:ClearAllPoints()
		edge:SetPoint(e[1], e[2], e[3])
		edge:SetPoint(e[4], e[5], e[6])
		if e[7] then edge:SetHeight(t) else edge:SetWidth(t) end
	end
end

-- An outlined string reserves about 0.32 units per glyph at its right (rulebook, "outlined text reserves width per
-- glyph" [LIVE], thin outline): its ink sits left of its centre by half of that.
local OUTLINE_RESERVE = 0.32

-- The box at w x h units, in whole pixels, placed at its anchor with its corner on a pixel, the text centred on whole
-- pixels inside it. ro.anchor = { point, relativeTo, relativePoint, x, y } (StyleReadout).
local function FitBox(ro, w, h)
	local frame, text = ro.frame, ro.text
	local px = PixelSize(frame)
	w, h = Snap(w, px, 2), Snap(h, px, 2)
	-- The range ticker shows the same reading about seven times a second: only a change is laid out again.
	local key = ("%s|%s|%s|%s|%s"):format(w, h, px, text:IsShown() and (text:GetText() or "") or "", tostring(ro.anchor))
	if ro.fitKey == key then return end
	ro.fitKey = key
	frame:SetSize(w, h)
	PlaceEdges(ro, Snap(1, px, 1))
	local a = ro.anchor
	if a then
		frame:ClearAllPoints()
		frame:SetPoint(a[1], a[2], a[3], a[4], a[5])
		local okL, left = pcall(frame.GetLeft, frame)
		local okB, bottom = pcall(frame.GetBottom, frame)
		if okL and okB and type(left) == "number" and type(bottom) == "number" and not issecretvalue(left) and not issecretvalue(bottom) then
			local dx, dy = Snap(left, px) - left, Snap(bottom, px) - bottom
			if math.abs(dx) > 1e-6 or math.abs(dy) > 1e-6 then
				frame:ClearAllPoints()
				frame:SetPoint(a[1], a[2], a[3], a[4] + dx, a[5] + dy)
			end
		end
	end
	if text:IsShown() then
		local tw, th = text:GetStringWidth() or 0, text:GetStringHeight() or 0
		local shift = 0
		if ro.outlined then shift = #(text:GetText() or "") * OUTLINE_RESERVE / 2 end
		local ox = Snap((w - tw) / 2 + shift, px) - (w - tw) / 2
		local oy = Snap((h - th) / 2, px) - (h - th) / 2
		text:ClearAllPoints()
		text:SetPoint("CENTER", frame, "CENTER", ox, oy)
	end
end

local function Boxed() return db.rangeColor == "box" or db.rangeColor == "boxOnly" end

-- The box in r, g, b (fill shown) or as an outline only (fill false: no bracket to colour); nil hides it.
local function PaintBox(ro, r, g, b, fill)
	if not r then
		ro.fill:Hide()
		for _, edge in ipairs(ro.edges) do edge:Hide() end
		return
	end
	ro.fill:SetColorTexture(r, g, b, 1)
	ro.fill:SetShown(fill)
	for _, edge in ipairs(ro.edges) do
		edge:SetColorTexture(r * 0.55, g * 0.55, b * 0.55, 1)
		edge:Show()
	end
end

-- bar: the ranged bar (or a preview's) the readout sits beside by Position, X and Y; alone: bar is the readout's own
-- place (readoutPlace), and the readout sits centred on it.
local function StyleReadout(ro, bar, alone)
	local text = ro.text
	-- The box's text uses the chosen colour and outline like the plain text does (2026-10-05: it was always dark or
	-- white by the box's brightness, so the Colour swatch did nothing and the text read black by default).
	local outline = db.distanceOutline
	if outline == "default" then
		Style.ApplyDefaultOutline(text, SystemFont_NamePlate, db.distanceFontSize, db.distanceFont)
	else
		Style.SetFont(text, db.distanceFont, db.distanceFontSize, Style.Flags(outline))
	end
	ro.outlined = outline == "thin"
	-- Shadow: one physical pixel (one unit rounded to pixels) down and right, black. Default keeps the plate font's own
	-- shadow; the outlines have none (as before).
	if outline == "shadow" then
		local s = Snap(1, PixelSize(ro.frame), 1)
		text:SetShadowOffset(s, -s)
		text:SetShadowColor(0, 0, 0, 1)
	elseif outline == "default" then
		local base = SystemFont_NamePlate
		local ok, sx, sy = pcall(function() return base:GetShadowOffset() end)
		if ok and type(sx) == "number" and type(sy) == "number" then
			text:SetShadowOffset(sx, sy)
			local okColour, r, g, b, a = pcall(function() return base:GetShadowColor() end)
			if okColour and type(r) == "number" then text:SetShadowColor(r, g, b, a or 1) end
		end
	else
		text:SetShadowOffset(0, 0)
	end
	local place = alone and PLACES.inside or PLACES[db.distancePlace] or PLACES.right
	local x, y = db.distanceX, db.distanceY
	if alone then x, y = 0, 0 end
	text:ClearAllPoints()
	ro.frame:ClearAllPoints()
	ro.fitKey = nil -- the next FitBox lays the box out again
	if Boxed() then
		ro.anchor = { place.point, bar, place.relative, x, y }
		ro.frame:SetPoint(place.point, bar, place.relative, x, y)
		text:SetPoint("CENTER", ro.frame, "CENTER", 0, 0)
	else
		ro.anchor = nil
		ro.frame:SetPoint("CENTER", bar, "CENTER")
		text:SetPoint(place.point, bar, place.relative, x, y)
	end
end

-- The box's size from its own settings (2026-10-11: no longer from the font size). Width 0 fits the text with
-- BOX_PAD each side (Box) or is 1.4 x the height (Box only); a set width still grows to keep the text inside its border.
local BOX_PAD = 4
local function BoxSize(ro, withText)
	local h = tonumber(db.distanceBoxHeight) or 14
	local w = tonumber(db.distanceBoxWidth) or 0
	if withText then
		local tw = math.ceil(ro.text:GetStringWidth() or 0)
		if w <= 0 then w = tw + BOX_PAD * 2
		elseif w < tw + 2 then w = tw + 2 end
	elseif w <= 0 then
		w = math.floor(h * 1.4 + 0.5)
	end
	return w, h
end

-- The text (and box) for a reading; hidden with no reading, nothing known, or the option off. The box modes keep an
-- outline-only box while the target is there but no check can tell (every answer secret in combat): neutral rather
-- than the last colour, which would be a guess once the target moves.
local function ShowReadout(ro, reading)
	local text = ro.text
	if not (ReadoutOn() and reading and (reading.text or Boxed())) then
		text:SetText("")
		text:Hide()
		PaintBox(ro, nil)
		return
	end
	if Boxed() then
		local r, g, b = RangeColor(reading)
		local fill = reading.text ~= nil
		if not r then
			if fill then r, g, b = db.distanceColor[1], db.distanceColor[2], db.distanceColor[3] -- a friendly target
			else r, g, b = RANGE_GREY[1], RANGE_GREY[2], RANGE_GREY[3] end
		end
		PaintBox(ro, r, g, b, fill)
		if db.rangeColor == "box" and reading.text then
			text:SetText(reading.text)
			text:SetTextColor(db.distanceColor[1], db.distanceColor[2], db.distanceColor[3])
			text:Show()
			FitBox(ro, BoxSize(ro, true))
		else
			text:SetText("")
			text:Hide()
			FitBox(ro, BoxSize(ro, false))
		end
		return
	end
	PaintBox(ro, nil)
	text:SetText(reading.text)
	local r, g, b
	if db.rangeColor == "text" then r, g, b = RangeColor(reading) end
	if r then
		text:SetTextColor(r, g, b)
	elseif reading.tone == "red" then
		text:SetTextColor(RedRGB())
	elseif reading.tone == "dead" then
		if db.deadZone then
			text:SetTextColor(db.deadZoneColor[1], db.deadZoneColor[2], db.deadZoneColor[3])
		else
			text:SetTextColor(RedRGB())
		end
	else
		text:SetTextColor(db.distanceColor[1], db.distanceColor[2], db.distanceColor[3])
	end
	text:Show()
end

local walkStep = 1
local WALK = { 40, 36, 33, 29, 27, 22, 15, 9, 6, 3, 6, 9, 15, 22, 27, 29, 33, 36 } -- test mode: yards, in and out

local MOVE_SAMPLE_YARDS = 22 -- the move mode's stand-in reading for the readout alone (in reach, past the dead zone)

-- Range is read for the readout, for the dead zone colour on the ranged bar, and for the ready bar while Auto Shot repeats
-- (Shot.Watch: the dead zone and the range decide whether it holds or fills).
local function NeedsRange() return ReadoutOn() or (OnBar() and db.deadZone) or Shot.Watch() or false end

-- force: paint even when the bracket is the same as last time (a setting or the target changed); the ticker passes
-- nothing and repaints only when the reading changed. Two reading tables per bar take turns: none is made per tick.
local function UpdateRange(force)
	local bar = bars[Enum.PlayerSwingType and Enum.PlayerSwingType.Ranged]
	if not (bar and readout) then return end
	if force then ForgetAutoShotRange() end
	local spare = bar.spareReading
	if not spare then
		spare = {}
		bar.spareReading = spare
	end
	local reading
	if NeedsRange() then
		if testing then
			reading = Sample(AnswersAt(WALK[walkStep]), false, spare)
		elseif HasTarget() then
			-- A target we cannot attack: nothing unless "Friendly targets" is on (off by default - the user, 2026-10-03:
			-- no distance on friendly mobs); then friendly checks out of combat, in combat none at all, the text hidden.
			local attackable = Attackable()
			if attackable or (db.distanceFriendly and not FriendlyBlocked()) then
				reading = Sample(LiveAnswer, not attackable, spare, attackable)
			end
		end
		if not reading and readoutSample and ReadoutOn() and not OnBar() then
			reading = Sample(AnswersAt(MOVE_SAMPLE_YARDS), false, spare)
		end
	end
	if not force and SameReading(reading, bar.reading) then return end
	if reading then bar.spareReading = bar.reading end
	bar.reading = reading
	if not testing then Shot.Track(reading) end -- the ready bar: in or out of the dead zone (after bar.reading: its reason)
	-- The bars off and not moved or tested: only the readout shows (Layout paints the bars when they come on).
	if db.enabled or Moving() then PaintBar(bar) end
	ShowReadout(readout, reading)
end

-- The ticker runs only while an option that reads range is on and test mode is, or a target that a reading can come
-- from: one we can attack, or any with "Friendly targets" on (audit 2026-10-08 M5: it ran on every friendly or idle
-- target, out of combat too, for a text that stays empty). A target turning hostile asks again (UNIT_FACTION).
local function WantTicker()
	if not NeedsRange() then return false end
	if testing then return true end
	return HasTarget() and (db.distanceFriendly or Attackable()) or false
end

local RangeTick = ns.Guard("swing timer range")(function()
	if not WantTicker() then
		if rangeTicker then rangeTicker:Cancel() rangeTicker = nil end
	end
	UpdateRange(false)
end)

local function UpdateTicker()
	local want = WantTicker()
	if want and not rangeTicker then
		rangeTicker = C_Timer.NewTicker(RANGE_INTERVAL, RangeTick)
	elseif not want and rangeTicker then
		rangeTicker:Cancel()
		rangeTicker = nil
	end
	UpdateRange(true)
end

--------------------------------------------------------------------------------
-- Layout
--------------------------------------------------------------------------------

-- Everything about a bar's look that the settings decide; the size and place are the caller's.
local function StyleBar(bar)
	-- Another addon's texture while it is off or missing: our own (a black bar otherwise, 2026-10-22).
	local texture = db.texture == Style.BLIZZARD_TEXTURE and "Interface\\TargetingFrame\\UI-StatusBar" or Style.OwnMedia(db.texture, Style.MEDIA .. "Textures\\Smooth.png")
	bar.fill:SetStatusBarTexture(texture)
	bar.spark:ClearAllPoints()
	bar.spark:SetPoint("TOP", bar.fill:GetStatusBarTexture(), "TOPRIGHT")
	bar.spark:SetPoint("BOTTOM", bar.fill:GetStatusBarTexture(), "BOTTOMRIGHT")
	bar.bg:SetColorTexture(0, 0, 0, db.backgroundOpacity / 100)
	bar.border:SetShown(db.border)
	if db.fontOutline == "default" then
		Style.ApplyDefaultOutline(bar.time, SystemFont_NamePlate, db.fontSize, db.font) -- the chosen font with the plate name's halo and shadow
		Style.ApplyDefaultOutline(bar.name, SystemFont_NamePlate, db.fontSize, db.font)
		Style.ApplyDefaultOutline(bar.rangeText, SystemFont_NamePlate, db.fontSize, db.font)
		Style.ApplyDefaultOutline(bar.holdText, SystemFont_NamePlate, db.fontSize, db.font)
	else
		Style.SetFont(bar.time, db.font, db.fontSize, Style.Flags(db.fontOutline))
		Style.SetFont(bar.name, db.font, db.fontSize, Style.Flags(db.fontOutline))
		Style.SetFont(bar.rangeText, db.font, db.fontSize, Style.Flags(db.fontOutline))
		Style.SetFont(bar.holdText, db.font, db.fontSize, Style.Flags(db.fontOutline))
	end
	FitRangeText(bar)
	PaintBar(bar) -- after the fit: it decides whether the time left goes with the text
	bar.time:SetShown(db.showTime)
	if bar.engine and bar.endsAt and bar.phase ~= "held" then pcall(bar.binding.SetEnabled, bar.binding, db.showTime and true or false) end
	-- the warning switched on or off mid-swing; the window off: a held shot has nothing to wait for
	if bar.phase then
		if db.autoShotWindow then Shot.Cue(bar) else EndSwing(bar) end
	end
	bar.name:SetText((db.showName or Moving()) and BarLabel(bar) or "")
	-- The marks follow the settings now (a running swing keeps its place; an idle bar has none).
	if bar.endsAt then LayoutWindow(bar) end
	PlaceTick(bar)
end

-- The bars' top left from the screen's top left: where they were dragged, else (false, the old { "TOPLEFT", 0, 0 },
-- anything SetPoint cannot take) the default - centred, 170 under the screen's centre. Worked out here, not at OnEnable
-- only: a profile switch or an import puts the default back while the module runs.
local function Point()
	local p = db.point
	if type(p) == "table" and ns.POINT_NAMES[p[1]] and ns.PlaceNumber(p[2]) and ns.PlaceNumber(p[3]) and not (p[2] == 0 and p[3] == 0) then
		return p[1], p[2], p[3]
	end
	return nil
end

-- The readout's own place, used while it is not beside the ranged bar: about the size of the readout (the box's own
-- size in the box modes, else room for "28-30 yd" in its font), its top left from the screen's top left like the bars'
-- point. rangePoint false: centred where the ranged bar would be - the bars' top row, dragged or at their default.
local function ReadoutSize()
	local size = tonumber(db.distanceFontSize) or 10
	local h, w = math.max(size + 6, 12), math.floor(size * 4.5 + 0.5)
	if Boxed() then
		h = tonumber(db.distanceBoxHeight) or 14
		local bw = tonumber(db.distanceBoxWidth) or 0
		w = bw > 0 and bw or (db.rangeColor == "boxOnly" and math.floor(h * 1.4 + 0.5) or w)
	end
	return w, h
end

local function PlaceReadout()
	readoutPlace:SetSize(ReadoutSize())
	readoutPlace:ClearAllPoints()
	local p = db.rangePoint
	if type(p) == "table" and ns.POINT_NAMES[p[1]] and ns.PlaceNumber(p[2]) and ns.PlaceNumber(p[3]) then
		readoutPlace:SetPoint(p[1], UIParent, p[1], p[2], p[3])
		return
	end
	local anchor, x, y = Point()
	if anchor then
		-- the bars' left edge on this screen, whichever side their place is kept from (0.99.1)
		readoutPlace:SetPoint("CENTER", UIParent, "TOPLEFT", ns.ColumnLeft(anchor, x, db.width) + db.width / 2, y - db.height / 2)
	else
		readoutPlace:SetPoint("CENTER", UIParent, "CENTER", 0, -170 - db.height / 2)
	end
end

-- The readout beside the ranged bar while the bars and the ranged bar are on, else centred on its own place.
local function LayoutReadout()
	local ranged = bars[Enum.PlayerSwingType.Ranged]
	if OnBar() and ranged then
		StyleReadout(readout, ranged)
	else
		PlaceReadout()
		StyleReadout(readout, readoutPlace, true)
	end
end

local function Layout()
	container:ClearAllPoints()
	local anchor, x, y = Point()
	if anchor then
		container:SetPoint(anchor, UIParent, anchor, x, y)
	else
		-- The default hangs on the screen's centre itself, not on numbers worked out from UIParent's size at one moment
		-- (a later scale or resolution change left those stale): its top 170 under the centre, under the combat timer
		-- (0, -144, 16 high) and the focus cast bar's text box (bottom at -132).
		container:SetPoint("TOP", UIParent, "CENTER", 0, -170)
	end

	local shown = 0
	for _, swing in ipairs(SWINGS) do
		local bar = bars[swing.enum]
		local enabled = db[swing.key]
		if enabled then
			bar:ClearAllPoints()
			bar:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -shown * (db.height + 3))
			bar:SetSize(db.width, db.height)
			shown = shown + 1
			StyleBar(bar)
			if testing and testRestart and not bar.endsAt then testRestart(bar) end
			Visibility(bar)
		else
			bar:Hide()
		end
	end
	container:SetSize(db.width, math.max(1, shown * (db.height + 3) - 3))
	-- Off: only while it is being moved or tested (test mode's end must not leave the bars of an off timer up).
	container:SetShown(Moving() or (db.enabled and (not db.combatOnly or UnitAffectingCombat("player"))) and true or false)
	container:EnableMouse(Moving())
	-- The distance text is not tied to the bar's visibility: it stays between swings and out of combat.
	LayoutReadout()
	UpdateTicker()
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

-- The game's own range answer for one bar's swing type, when the target changes (Blizzard's bar does the same).
local function ReadSwingRange(bar)
	if not (C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange) then return end
	local ok, inRange = pcall(C_SwingTimer.IsTargetWithinSwingRange, bar.swing.enum)
	bar.inRangeSecret, bar.outOfRange = nil, false
	if ok and issecretvalue(inRange) then bar.inRangeSecret = inRange
	elseif ok then bar.outOfRange = inRange == false end
end

local function ReadSwingRanges()
	if not db.enabled then return end -- the readout alone: it reads its own range (UpdateRange)
	for _, bar in pairs(bars) do
		if db[bar.swing.key] then
			ReadSwingRange(bar)
			PaintBar(bar)
		end
	end
end

-- Range events for a bar's swing type whether or not Blizzard's bar asks for them, asked again at every swing:
-- Blizzard's bar switches the check off for itself (Blizzard_SwingTimer.lua UpdateRangeCheckRegistration). Never
-- switched off by us: Blizzard's bar may be the one that needs them then.
local function EnableRange(bar)
	if not (C_SwingTimer and C_SwingTimer.EnableRangeCheck and db[bar.swing.key]) then return end
	if bar.swing.ranged or OutOfRangeMode() ~= "off" then pcall(C_SwingTimer.EnableRangeCheck, bar.swing.enum, true) end
end

-- Again for every bar after Blizzard's own bars may have switched the check off: right away and once more a frame
-- later (Blizzard's bar answers the same change in its own handler, in no fixed order with ours).
local function EnableRanges()
	for _, bar in pairs(bars) do EnableRange(bar) end
end
local function EnableRangesSoon()
	EnableRanges()
	C_Timer.After(0, ns.Guard("swing timer")(EnableRanges))
end

local function NameBar(bar)
	bar.name:SetText((db.showName or Moving()) and BarLabel(bar) or "")
end

local function SetMoving(on)
	moving = on and true or false
	local bar = bars[Enum.PlayerSwingType and Enum.PlayerSwingType.Ranged]
	if bar then
		PaintWindow(bar)
		Shot.Moved(bar) -- Auto Shot's stand-still: held while you move, aiming once you stand
	end
end

local Plain = ns.Plain

local function SpellInfo(spell)
	if type(spell) ~= "number" or issecretvalue(spell) then return nil end
	local ok, info = pcall(C_Spell.GetSpellInfo, spell)
	if ok and type(info) == "table" then return info end
	return nil
end

-- A cast of yours began (SENT, then START when the client starts it): the tick on every running bar, from the
-- spell's own cast time. Instants leave the running cast alone.
local function CastStarted(guid, spell)
	if type(spell) ~= "number" or issecretvalue(spell) or spell == AUTO_SHOT or spell == SHOOT then return end -- auto-repeat, sent again while it cannot fire; never a cast
	local info = SpellInfo(spell)
	local castTime = info and Plain(info.castTime)
	if type(castTime) ~= "number" or castTime <= 0 then return end
	cast = cast or {}
	cast.endsAt, cast.guid, cast.spell = GetTime() + castTime / 1000, Plain(guid), spell
	PlaceTicks()
end

-- The cast is over (done, stopped, failed, interrupted): its tick goes. A readable castGUID must be ours (Auto Shot
-- fails quietly every 0.5 s while it cannot fire: another cast); one we cannot read ends whatever runs.
local function CastEnded(guid)
	if not cast then return end
	local plain = Plain(guid)
	if plain ~= nil and cast.guid ~= nil and plain ~= cast.guid then return end
	cast = nil
	PlaceTicks()
end

local function IsPaladin()
	local _, class = UnitClass("player")
	return class == "PALADIN"
end

-- The seal on the main-hand bar (nil: gold again). It goes after 30 s by itself, or at Judgement.
local function SetSeal(label, color)
	sealToken = sealToken + 1
	if label then
		seal = { label = label, color = color }
		local token = sealToken
		C_Timer.After(SEAL_DURATION, ns.Guard("swing timer")(function()
			if token == sealToken then SetSeal(nil) end
		end))
	else
		seal = nil
	end
	local bar = bars[Enum.PlayerSwingType.MainHand]
	if bar then
		PaintBar(bar)
		NameBar(bar)
	end
end

local function SealCast(spell)
	if not (db.sealColors and IsPaladin()) then return end
	local info = SpellInfo(spell)
	local name = info and Plain(info.name)
	if type(name) ~= "string" then return end
	if name == JUDGEMENT then
		if seal then SetSeal(nil) end
		return
	end
	local which = name:match("^Seal of (.+)$")
	if which and SEALS[which] then SetSeal(SEAL_LABELS[which] or which, SEALS[which]) end
end

-- The weapon in each of slots 16-18 when last looked (false: empty or unreadable).
local weaponIDs = {}
local function WeaponIn(slot)
	local ok, id = pcall(GetInventoryItemID, "player", slot)
	return ok and Plain(id) or false
end
local function ReadWeapons()
	for slot in pairs(SLOT_SWINGS) do weaponIDs[slot] = WeaponIn(slot) end
end

local function BarFor(key)
	for _, bar in pairs(bars) do
		if bar.swing.key == key then return bar end
	end
end

-- A weapon swap: that hand's swing starts over at the new weapon's speed, as the server does (a running swing, or
-- any in combat). A speed we cannot read (secret in combat) empties the bar until the next swing.
local function WeaponsChanged()
	for slot, key in pairs(SLOT_SWINGS) do
		local id = WeaponIn(slot)
		if id ~= weaponIDs[slot] then
			weaponIDs[slot] = id
			local bar = BarFor(key)
			if bar and db[key] and (bar.endsAt or InCombat()) then
				local speed = select(SPEED_INDEX[key], UnitAttackSpeed("player"))
				if type(speed) == "number" and not issecretvalue(speed) and speed > 0 then
					StartSwing(bar, speed)
				else
					StopSwing(bar)
					Visibility(bar)
				end
			end
		end
	end
end

-- Death: every bar stops and goes at once, nothing is left half full for the release.
local function Died()
	cast = nil
	Shot.Stopped() -- no Auto Shot attempt outlives you, nor its repeat (the game starts it again: START)
	Shot.first, Shot.switched, Shot.repeating, Shot.autoOn, Shot.inDead = nil, nil, nil, nil, nil
	if seal then SetSeal(nil) end
	for _, bar in pairs(bars) do
		StopSwing(bar)
		bar:SetShown(Moving())
	end
	UpdateTicker() -- the ready bar's range check stops with Auto Shot
end

--------------------------------------------------------------------------------
-- Auto Shot ready (0.94.4; the header says why). While Auto Shot repeats and the ranged bar runs no swing, the bar is up
-- "ready" (bar.ready): the whole bar, the fill at the Stand still window's line, held there while the shot cannot go
-- (bar.holdReason: "moving", "dead" the dead zone, "out" past Auto Shot's reach, "target" no hostile target) or hidden
-- in melee ("melee": the dead zone with Blizzard's autoRangedCombat on, or the main-hand bar swinging), and filling the
-- window over the aim time from the moment the shot can go (Shot.Run sets only the pace from where the fill is, so it
-- never runs backwards), then full until the shot. Shot.first: the Auto Shot attempt now, for the timing re-sync and the
-- recorder: { at = its SENT's time, guid (plain, else false), token, defer, synced, done }. Shot.inDead: the dead zone
-- by the range check (true / false / nil unknown). Shot.switched: Auto Shot stopped by the game's own switch to melee
-- (autoRangedCombat), kept while you stand in the dead zone, so leaving it brings the bar back without a START.
--------------------------------------------------------------------------------

Shot.SYNC_DEFER = 0.05 -- s: a SENT re-syncs the fill once nothing refused it by then (refused retries fail in the frame)
Shot.SYNC_LEARN_MOST = 0.15 -- s at most that defer may learn (Shot.Learn)
Shot.SWITCH_WAIT = 3 -- s after leaving the dead zone, switched to melee, for a START or a shot before the bar goes
Shot.START_TRUST = 0.5 -- s a START outweighs a "too close" reading (the game switched back to Auto Shot: out by its word)
Shot.ZONE_EVENT = 1 -- s a STOP / START before a dead-zone change still counts as its event (the recorder)
Shot.FADE = 0.2 -- s, ease-in (DESIGN.md: combat status motion, its own show / hide fades at most 400 ms)
Shot.FACTS_KEEP = 5 -- timings kept per list: the first ones of the game build
Shot.FACTS_VER = "0.94.4" -- the record's format: another one, or a new game build, starts the record fresh
-- The recorder (facts, not tests): kept across /reloads in the swing settings' record swingFacts (ns.RECORDS: never in a
-- profile, an export, a backup, the preset or a reset), small and bounded, fresh for each game build and format; read by
-- SpookieUI_ProbeFacts().swing (ns.SwingTimer.Facts), which SpookieProbe's BetaCheck saves at logout.
--   sent           Auto Shot SENTs while the ranged bar ran no swing (attempts); synced: those nothing refused within the
--                  defer (they re-sync the fill)
--   shots          attempts that ended in a shot; shotTimes: seconds from SENT to PLAYER_SWING, the first five (the aim)
--   failedQuick    attempts refused within the defer; quickFailTimes: their seconds, the first five
--   failedLate     synced attempts refused later; failTimes: their seconds, the first five
--   stopped        attempts STOP_AUTOREPEAT_SPELL or death ended; superseded: attempts a newer SENT replaced. So sent =
--                  shots + failedQuick + failedLate + stopped + superseded, and the one in flight.
--   rangedSwings   ranged PLAYER_SWINGs (every shot)
--   sentBusy       Auto Shot SENTs while a ranged swing ran; busyTimes: seconds since the last ranged shot, first five
--   readyShown     times the ready bar came up
--   starts, stops  START_AUTOREPEAT_SPELL / STOP_AUTOREPEAT_SPELL; startTimes: START to the next ranged shot, first five
--   entries, exits dead-zone changes by the range check; exitTimes: exit (or a START that switched back) to the next
--                  ranged shot, first five
--   stopAfterEntry / startAfterExit: for the first five entries / exits, seconds to the STOP / START that followed (below
--                  0: it came first, within 1 s; -1: none before the next change)
--   switched       STOPs taken as the game's switch to melee (autoRangedCombat on, in the dead zone)
--   deadZoneSecret times the dead-zone answer turned secret (the range check cannot tell, so nothing changes)
--   learnedDefer   the re-sync defer learnt (Shot.Learn), false while none
Shot.FACTS_COUNTS = { "sent", "synced", "shots", "failedQuick", "failedLate", "stopped", "superseded", "rangedSwings",
	"sentBusy", "readyShown", "starts", "stops", "entries", "exits", "switched", "deadZoneSecret" }
Shot.FACTS_LISTS = { "shotTimes", "quickFailTimes", "failTimes", "busyTimes", "startTimes", "exitTimes", "stopAfterEntry",
	"startAfterExit" }
ns.RECORDS.swingFacts = true

-- The record for this game build: made (or started fresh) when missing, unless peek (then nil). Nil without settings.
function Shot.Record(peek)
	local settings = db or ns.GetDB(MODULE_ID)
	if type(settings) ~= "table" then return nil end
	local record = settings.swingFacts
	if record ~= nil and record == Shot.checked then return record end
	local ok, _, build = pcall(GetBuildInfo)
	build = ok and Plain(build) ~= nil and tostring(build) or "?"
	if type(record) ~= "table" or record.ver ~= Shot.FACTS_VER or record.build ~= build then
		if peek then return nil end
		record = { ver = Shot.FACTS_VER, build = build, learnedDefer = false }
		for _, key in ipairs(Shot.FACTS_COUNTS) do record[key] = 0 end
		for _, key in ipairs(Shot.FACTS_LISTS) do record[key] = {} end
		settings.swingFacts = record
	end
	Shot.checked = record
	return record
end

-- A count up (count given), and seconds into a list while it has room (list given), to the millisecond.
function Shot.Note(count, list, seconds)
	local record = Shot.Record()
	if not record then return end
	if count then record[count] = (tonumber(record[count]) or 0) + 1 end
	if not (list and seconds) then return end
	local times = record[list]
	if type(times) ~= "table" then times = {} record[list] = times end
	if #times < Shot.FACTS_KEEP then times[#times + 1] = math.floor(seconds * 1000 + 0.5) / 1000 end
end

-- The median of a list of seconds, clamped; default while it has none. One scratch table, filled per call (a call per
-- aim, never per frame).
Shot.scratch = {}
function Shot.Median(list, default, low, high)
	local s, n = Shot.scratch, 0
	for i = #s, 1, -1 do s[i] = nil end
	if type(list) == "table" then
		for _, v in ipairs(list) do if type(v) == "number" and v >= 0 then n = n + 1 s[n] = v end end
	end
	if n == 0 then return default end
	table.sort(s)
	local m = n % 2 == 1 and s[(n + 1) / 2] or (s[n / 2] + s[n / 2 + 1]) / 2
	return math.max(low, math.min(high, m))
end

-- The aim: SENT to shot as this account measured it (shotTimes' median; 0.45 s until there is one; 0.3-0.8). Leaving the
-- dead zone: exit to shot as measured (exitTimes; until then the aim and 0.25 s for the client's retry; 0.3-1.2).
function Shot.AimTime()
	local record = Shot.Record(true)
	return Shot.Median(record and record.shotTimes, 0.45, 0.3, 0.8)
end
function Shot.ExitAim()
	local record = Shot.Record(true)
	return Shot.Median(record and record.exitTimes, math.min(1.2, Shot.AimTime() + 0.25), 0.3, 1.2)
end

-- How long a SENT must stand before it re-syncs the fill: refused retries fail in the same frame (8 of the 9 refused in
-- the first recorder upload; one at 0.077 s), so 50 ms skips those and still leaves about 0.4 s of a 0.45 s aim; or what Shot.Learn
-- learnt for this build, at most 0.15 s.
function Shot.Defer()
	local record = Shot.Record(true)
	return math.max(Shot.SYNC_DEFER, math.min(Shot.SYNC_LEARN_MOST, record and tonumber(record.learnedDefer) or 0))
end

-- Learning the defer: a synced attempt refused quietly (FAILED_QUIET) before 0.4 s while you stood and cast nothing of
-- your own (an interrupt, line of sight or range says nothing about the server's pace), twice in a row. Any other end of
-- a synced attempt, or a shot, breaks the row (Shot.quiet). The defer moves to the slower of the two and 50 ms, at most
-- Shot.SYNC_LEARN_MOST, for this build (the record).
function Shot.Learn(event, seconds)
	local casting = cast ~= nil and cast.endsAt ~= nil and cast.endsAt > GetTime()
	if event ~= "UNIT_SPELLCAST_FAILED_QUIET" or moving or casting or seconds >= 0.4 then Shot.quiet = nil return end
	if not Shot.quiet then Shot.quiet = seconds return end
	local record = Shot.Record()
	if record then
		record.learnedDefer = math.max(tonumber(record.learnedDefer) or 0,
			math.min(Shot.SYNC_LEARN_MOST, math.max(Shot.quiet, seconds) + 0.05))
	end
	Shot.quiet = nil
end

-- The ready bar's whole length, so the window sits where a swing puts it: the last ranged swing this session
-- (PLAYER_SWING's plain duration), else the ranged weapon's speed (UnitAttackSpeed's third, as test mode reads it, else
-- UnitRangedDamage's first; plain only: secret in combat), else 2.8 s (test mode's stand-in). At least the window and
-- 0.3 s, so the window never takes the whole bar.
function Shot.Length(still)
	local length = Shot.lastDuration
	if not length then
		local ok, _, _, speed = pcall(UnitAttackSpeed, "player")
		speed = ok and Plain(speed, "number") or nil
		if not (speed and speed > 0) then
			local okRanged, rangedSpeed = pcall(UnitRangedDamage, "player")
			speed = okRanged and Plain(rangedSpeed, "number") or nil
		end
		length = (speed and speed > 0) and speed or 2.8
	end
	return math.max(length, still + 0.3)
end

-- Blizzard's autoRangedCombat (live dump cvars.txt, default 1; Settings > Combat): Auto Shot and auto attack switch by
-- themselves as you come into and out of melee range. Plain only; GetCVar when GetCVarBool gives nothing.
function Shot.AutoRanged()
	local ok, on = pcall(C_CVar.GetCVarBool, "autoRangedCombat")
	if ok and type(on) == "boolean" and not issecretvalue(on) then return on end
	local okRaw, raw = pcall(GetCVar, "autoRangedCombat")
	return okRaw and Plain(raw, "string") == "1" or false
end

-- Auto Shot on by the game's word: Shot.autoOn, true from START_AUTOREPEAT_SPELL to STOP (nil after death or with the
-- feature off). A shot alone (PLAYER_SWING, after a /reload) sets only Shot.repeating, which the swing window's hold
-- reads; the ready bar waits for a START. The range check runs for it while Auto Shot is on, or while a switch to melee
-- is kept (Shot.switched true) or may still come (Shot.switched "pending", Shot.AutoStop).
function Shot.Watch()
	return Shot.firstOn == true and (Shot.autoOn == true or Shot.switched ~= nil)
end

-- The ready bar is wanted: the ranged bar and its window on, Auto Shot on (or switched to melee), no test.
function Shot.ReadyOn(bar)
	return Shot.firstOn == true and (Shot.autoOn == true or Shot.switched == true) and db ~= nil
		and db[bar.swing.key] == true and not testing and not bar.loop
end

function Shot.MeleeSwinging()
	local melee = bars[Enum.PlayerSwingType.MainHand]
	return melee ~= nil and db.mainHand == true and melee.endsAt ~= nil
end

-- Auto Shot known (a hunter): only then is anything inside 8 yards a dead zone - a wand (Shoot) has none.
function Shot.HasAutoShot()
	local ok, known = pcall(IsPlayerSpell, AUTO_SHOT)
	return ok and Plain(known) == true
end

-- Why the shot cannot go now (nil: it can). The dead zone first; in melee with autoRangedCombat (or the main-hand bar
-- swinging) only the melee bar shows. Out of range from our reading, or the game's plain answer unless our reading puts
-- the target inside 8 yards (stepping into melee the game's "out of range" is its dead zone, which our next reading
-- names: no "Out of range" flash meanwhile). A secret answer is drawn (PaintColours), never a reason.
function Shot.HoldReason(bar)
	if Shot.inDead == true then
		if Shot.autoRanged or Shot.MeleeSwinging() then return "melee" end
		return "dead"
	end
	if not (HasTarget() and Attackable()) then return "target" end
	local reading = bar.reading
	if reading and reading.outOfRange then return "out" end
	if bar.outOfRange == true and not (reading and reading.tone == "dead") then return "out" end
	if moving then return "moving" end
	return nil
end

function Shot.Line(bar) return math.max(0, (bar.duration - Shot.Still()) / bar.duration) end

-- Where the ready fill is now: where it is held, its place while it fills, full once it waits.
function Shot.Fraction(bar)
	if bar.phase ~= "aim" then return bar.heldAt or Shot.Line(bar) end
	if not bar.timing then return 1 end
	return math.max(0, math.min(1, (GetTime() - bar.timingStart) / bar.timing))
end

-- The ready fill from f now to full at endAt: an engine duration of its own length (bar.timing) so the fill keeps its
-- place and only its pace changes; the countdown shows the seconds to the shot. Past endAt it stays full: the shot is
-- waited for, nothing ends it. bar.duration stays the whole bar's (the window's place).
function Shot.Run(bar, f, endAt)
	local now = GetTime()
	f = math.max(0, math.min(1, f))
	bar.phase, bar.heldAt = "aim", nil
	bar.endsAt, bar.startedAt = endAt, endAt - bar.duration
	bar:SetScript("OnUpdate", nil)
	local left = endAt - now
	if f >= 1 or left <= 0.01 then
		bar.timing, bar.timingStart = nil, nil
		if not Shot.Park(bar, 1, "") then bar.engine = false Shot.Park(bar, 1, "") end
		return
	end
	local total = left / (1 - f)
	bar.timing, bar.timingStart = total, now - f * total
	local engine = false
	if bar.engine then
		engine = pcall(bar.dur.SetTimeFromStart, bar.dur, bar.timingStart, total)
			and pcall(bar.fill.SetTimerDuration, bar.fill, bar.dur, Enum.StatusBarInterpolation.Immediate, Enum.StatusBarTimerDirection.ElapsedTime)
		if engine then pcall(bar.binding.SetEnabled, bar.binding, db.showTime and true or false) else bar.engine = false end
	end
	if not engine then bar:SetScript("OnUpdate", OnUpdate) end
end

-- The ready fill held at f (bar.heldAt): moving shows the stand-still seconds (as a swing's hold), the rest no time.
function Shot.ReadyHold(bar, reason, f)
	local still = Shot.Still()
	bar.timing, bar.timingStart = nil, nil
	bar.phase, bar.heldAt = "held", f
	bar.endsAt = GetTime() + still
	bar.startedAt = bar.endsAt - bar.duration
	local text = reason == "moving" and ("%.1f"):format(still) or ""
	if not Shot.Park(bar, f, text) then bar.engine = false Shot.Park(bar, f, text) end
end

-- The ready bar after any change (Auto Shot, a swing's end, moving, the range, the target): up, held, filling or gone.
-- full: a swing just ended (the bar was full a moment ago). The fill never runs backwards ("never runs backwards", the
-- user): held where it is (full after a swing; the line coming up) for the range, the target or the dead zone, and
-- filling on from there. Two exceptions, both a fresh stand-still: moving holds at the line (the swing window's rule:
-- stand the whole window again), and leaving the dead zone fills from the line (the user: the band filling from there;
-- in melee the bar was hidden). bar.holdReason false (Shot.Failed) asks again without a change.
function Shot.Ready(bar, full)
	if not bar then return false end
	if not Shot.ReadyOn(bar) then
		if bar.ready and not bar.fading then StopSwing(bar) Visibility(bar) end
		return false
	end
	if bar.endsAt and not bar.ready then return false end -- a swing runs (or holds for you)
	if bar.fading then Shot.Clear(bar) end -- Auto Shot back during the fade: up again
	local reason = Shot.HoldReason(bar)
	local coming = not bar.ready
	local before = bar.holdReason
	local f
	if coming then
		if bar.endTimer then bar.endTimer:Cancel() bar.endTimer = nil end
		if bar.lineTimer then bar.lineTimer:Cancel() bar.lineTimer = nil end
		bar.swingId = (bar.swingId or 0) + 1
		bar.ready = true
		bar.duration = Shot.Length(Shot.Still())
		before = nil
		f = full and 1 or Shot.Line(bar)
		Shot.Note("readyShown")
	elseif reason == before then
		return true
	else
		f = Shot.Fraction(bar)
	end
	bar.holdReason = reason
	if reason == "moving" then
		Shot.ReadyHold(bar, reason, Shot.Line(bar))
	elseif reason then
		Shot.ReadyHold(bar, reason, f)
	else
		local leaving = before == "dead" or before == "melee"
		if leaving or before == "moving" then f = Shot.Line(bar) end
		Shot.Run(bar, f, GetTime() + (leaving and Shot.ExitAim() or Shot.AimTime()))
	end
	LayoutWindow(bar)
	PlaceTick(bar)
	if coming then EnableRange(bar) end
	Shot.Cue(bar)
	PaintBar(bar)
	return true
end

-- A dead-zone change for the recorder: the STOP (entry) or START (exit) it may bring, timed from it (below 0 when the
-- event came first, within Shot.ZONE_EVENT); a change that never got its event is -1 at the next one.
function Shot.CloseWait()
	if not Shot.wait then return end
	Shot.Note(nil, Shot.wait == "entry" and "stopAfterEntry" or "startAfterExit", -1)
	Shot.wait = nil
end
function Shot.Zone(kind, now)
	Shot.CloseWait()
	local last = Shot.lastStartAt
	if kind == "entry" then last = Shot.lastStopAt end
	if last and now - last <= Shot.ZONE_EVENT then
		Shot.Note(nil, kind == "entry" and "stopAfterEntry" or "startAfterExit", last - now)
	else
		Shot.wait, Shot.waitAt = kind, now
	end
end

-- The range check's reading (UpdateRange: about seven a second while watched, and only when the reading changed): the
-- dead zone in or out. Auto Shot's own answer says the dead zone (reading.deadZone); with that answer secret or
-- missing, the bracket does (anything inside 8 yards, tone "dead") - but only for a hunter: a wand has no dead zone. A
-- START keeps a "too close" reading out for Shot.START_TRUST (Shot.TrustOver reads again after it). A change moves the
-- ready bar (not while Shot.AutoStop reads: it decides itself).
function Shot.Track(reading)
	if not Shot.Watch() then return end
	local now, dead = GetTime(), nil
	if reading and not reading.friendly then
		if type(reading.deadZoneSecret) ~= "nil" then
			if not Shot.secretSeen then Shot.secretSeen = true Shot.Note("deadZoneSecret") end
		else
			Shot.secretSeen = nil
		end
		if reading.deadZone or (reading.tone == "dead" and Shot.HasAutoShot()) then dead = true
		elseif reading.text then dead = false end
	end
	local was = Shot.inDead
	if dead ~= nil and dead ~= was and not (dead and Shot.trustUntil and now < Shot.trustUntil) then
		Shot.Zoned(dead, was, now)
	end
	-- also without a dead-zone change: the reading may have gone out of (or back into) Auto Shot's reach
	if not Shot.deciding then Shot.Ready(bars[Enum.PlayerSwingType.Ranged]) end
end

-- The dead zone changed (was: nil for the first known answer, no change to record). Into it while a switch to melee may
-- still come (a STOP just before): it is the switch. Out of it switched: the game has Shot.SWITCH_WAIT to switch back.
function Shot.Zoned(dead, was, now)
	Shot.inDead = dead
	if dead and Shot.switched == "pending" then
		Shot.switched = true
		Shot.Note("switched")
	end
	if was == nil then return end
	if dead then
		Shot.Note("entries")
		Shot.Zone("entry", now)
		Shot.exitAt = nil
	else
		Shot.Note("exits")
		Shot.Zone("exit", now)
		Shot.exitAt = now
		if Shot.switched then Shot.SwitchWait() end
	end
end

-- Shot.SWITCH_WAIT from now for a START, a shot or (pending) the dead zone before the switch is given up.
function Shot.SwitchWait()
	Shot.switchToken = (Shot.switchToken or 0) + 1
	local token = Shot.switchToken
	C_Timer.After(Shot.SWITCH_WAIT, ns.Guard("swing timer")(function() Shot.SwitchOver(token) end))
end

-- No START, shot or dead zone came in time: Auto Shot is off after all.
function Shot.SwitchOver(token)
	if token ~= Shot.switchToken or not Shot.switched or Shot.autoOn == true or Shot.inDead == true then return end
	Shot.switched = nil
	Shot.Off()
end

-- The ready bar goes softly (Auto Shot off); the range check stops unless something else needs it.
function Shot.Off()
	local bar = bars[Enum.PlayerSwingType.Ranged]
	if bar and bar.ready then Shot.Fade(bar) end
	UpdateTicker()
end

-- START_TRUST is over: the range read again, forced (an unchanged reading would not reach Shot.Track).
function Shot.TrustOver(token)
	if token ~= Shot.trustToken or not Shot.trustUntil then return end
	Shot.trustUntil = nil
	if Shot.Watch() then UpdateRange(true) end
end

-- START_AUTOREPEAT_SPELL: Auto Shot on. With autoRangedCombat in the dead zone it is the game switching back: out by its
-- word, before the range check says so.
function Shot.AutoStart()
	local now = GetTime()
	Shot.Note("starts")
	Shot.lastStartAt, Shot.startAt = now, now
	if Shot.wait == "exit" then Shot.Note(nil, "startAfterExit", now - Shot.waitAt) Shot.wait = nil end
	Shot.repeating, Shot.autoOn, Shot.switched = true, true, nil
	if Shot.autoRanged and Shot.inDead == true then
		Shot.inDead, Shot.trustUntil, Shot.exitAt = false, now + Shot.START_TRUST, now
		Shot.trustToken = (Shot.trustToken or 0) + 1
		local token = Shot.trustToken
		C_Timer.After(Shot.START_TRUST, ns.Guard("swing timer")(function() Shot.TrustOver(token) end))
	end
	UpdateTicker()
	Shot.Ready(bars[Enum.PlayerSwingType.Ranged])
end

-- STOP_AUTOREPEAT_SPELL: Auto Shot off - unless autoRangedCombat switched it to melee: in the dead zone by a fresh
-- reading, switched at once (the bar hidden while melee shows, back when you leave the dead zone); not in it (yet: the
-- range check may be a tick behind), the bar fades as for off, and a dead-zone entry within Shot.SWITCH_WAIT still makes
-- it the switch (Shot.Zoned) - else the watch ends (Shot.SwitchOver). A melee swing alone is no switch.
function Shot.AutoStop()
	local now = GetTime()
	Shot.Note("stops")
	Shot.lastStopAt = now
	if Shot.wait == "entry" then Shot.Note(nil, "stopAfterEntry", now - Shot.waitAt) Shot.wait = nil end
	Shot.Stopped()
	Shot.repeating, Shot.autoOn = false, false
	local bar = bars[Enum.PlayerSwingType.Ranged]
	if Shot.firstOn and Shot.autoRanged and HasTarget() and Attackable() then
		Shot.switched = "pending" -- watched while the range is read now
		Shot.deciding = true
		UpdateRange(false)
		Shot.deciding = nil
		if Shot.inDead == true then
			if Shot.switched ~= true then Shot.switched = true Shot.Note("switched") end
			Shot.Ready(bar)
			return
		end
		Shot.SwitchWait()
	else
		Shot.switched = nil
	end
	if bar and bar.ready then Shot.Fade(bar)
	elseif bar and bar.phase == "held" then EndSwing(bar) end -- nothing waits any more
	UpdateTicker()
end

-- UNIT_SPELLCAST_SENT (unit, target, castGUID, spellID) for Auto Shot while the ranged bar runs no swing (or is ready):
-- an attempt; standing Shot.Defer() unrefused it re-syncs the ready fill (Shot.Sync). The target is secret, never read.
function Shot.Sent(guid, spell)
	if not Shot.firstOn or Plain(spell, "number") ~= AUTO_SHOT then return end
	local bar = bars[Enum.PlayerSwingType.Ranged]
	if not bar then return end
	local now = GetTime()
	if bar.endsAt and not bar.ready then
		-- a swing runs: no attempt; when it comes against the last shot says whether a SENT leads a shot at all
		Shot.Note("sentBusy", Shot.lastSwingAt and "busyTimes", Shot.lastSwingAt and now - Shot.lastSwingAt)
		return
	end
	local attempt = Shot.first
	if attempt and not attempt.done then Shot.Note("superseded") end
	attempt = attempt or {}
	Shot.first = attempt
	Shot.token = (Shot.token or 0) + 1
	local token = Shot.token
	attempt.at, attempt.guid, attempt.token, attempt.defer = now, Plain(guid, "string") or false, token, Shot.Defer()
	attempt.synced, attempt.done = false, false
	Shot.Note("sent")
	C_Timer.After(attempt.defer, function() bar.onSent(token) end)
end

-- The SENT stood: the shot comes about the aim after it. A filling bar takes that end from where it is (faster or
-- slower, never backwards; full stays full). A bar held only for range ("out": our check or the game's said out of
-- reach) while you stand is aiming by the client's word, so it fills on from where it is held. Never over the dead zone,
-- melee or no target: those our own state knows, and nothing would correct a wrong take-over there.
function Shot.Sync(bar, token)
	local attempt = Shot.first
	if not (attempt and attempt.token == token and not attempt.done) then return end
	attempt.synced = true
	Shot.Note("synced")
	if not (bar.ready and Shot.ReadyOn(bar)) then return end
	local endAt = attempt.at + Shot.AimTime()
	if bar.phase == "aim" then
		Shot.Run(bar, Shot.Fraction(bar), endAt)
	elseif bar.holdReason == "out" and not moving then
		bar.holdReason = nil
		Shot.Run(bar, Shot.Fraction(bar), endAt)
		Shot.Cue(bar)
		PaintBar(bar)
	end
end

-- Auto Shot stopped, or you died: the attempt in flight ends with neither a shot nor a fail.
function Shot.Stopped()
	local attempt = Shot.first
	if attempt and not attempt.done then
		attempt.done = true
		Shot.Note("stopped")
		if attempt.synced then Shot.quiet = nil end -- another end of a synced attempt: no row of quiet refusals
	end
end

-- A shot went (PLAYER_SWING, ranged): the recorder's timings that end in it; the swing takes the bar (StartSwing).
function Shot.Swung(duration)
	duration = Plain(duration, "number")
	if duration and duration > 0 then Shot.lastDuration = duration end
	local now = GetTime()
	Shot.Note("rangedSwings")
	Shot.lastSwingAt, Shot.quiet = now, nil
	if Shot.switched == true then Shot.switched = nil end -- shooting again: the switch to melee is over
	if Shot.startAt then Shot.Note(nil, "startTimes", now - Shot.startAt) Shot.startAt = nil end
	if Shot.exitAt then Shot.Note(nil, "exitTimes", now - Shot.exitAt) Shot.exitAt = nil end
	local attempt = Shot.first
	if attempt and not attempt.done then
		attempt.done = true
		Shot.Note("shots", "shotTimes", now - attempt.at)
	end
end

-- UNIT_SPELLCAST_FAILED_QUIET / FAILED / INTERRUPTED (unit, castGUID, spellID) for Auto Shot: the attempt's, unless both
-- castGUIDs read and differ (an older attempt's). A synced attempt refused later: the ready bar asks again why (its
-- re-sync, or a take-over of a range hold, may have been wrong), from where the fill is.
function Shot.Failed(event, guid, spell)
	local attempt = Shot.first
	if not attempt or attempt.done or Plain(spell, "number") ~= AUTO_SHOT then return end
	local plain = Plain(guid, "string")
	if plain and attempt.guid and plain ~= attempt.guid then return end
	attempt.done = true
	local seconds = GetTime() - attempt.at
	if not attempt.synced then
		Shot.Note("failedQuick", "quickFailTimes", seconds)
		return
	end
	Shot.Note("failedLate", "failTimes", seconds)
	Shot.Learn(event, seconds)
	local bar = bars[Enum.PlayerSwingType.Ranged]
	if bar and bar.ready and not bar.fading then
		bar.holdReason = false
		Shot.Ready(bar)
	end
end

-- The target changed: its dead zone is not known yet, a switch to melee was for the old one.
function Shot.Retarget()
	Shot.CloseWait()
	Shot.inDead, Shot.exitAt, Shot.trustUntil, Shot.secretSeen = nil, nil, nil, nil
	if Shot.switched then
		Shot.switched = nil
		Shot.Off()
		return
	end
	Shot.Ready(bars[Enum.PlayerSwingType.Ranged])
end

-- Auto Shot off: the ready bar fades over Shot.FADE, an engine Alpha animation (no Lua per frame), then rests as after
-- any swing (Shot.Faded). Reduce motion, a bar not on screen, or an alpha drawn from a secret answer (Dim): at once. A bar
-- that stays up between swings (Hide between swings off, moved or tested) fades only its fill, so the empty bar never
-- blinks.
function Shot.Fade(bar)
	if not bar.ready or bar.fading then return end
	bar:SetScript("OnUpdate", nil)
	bar.phase = nil
	if bar.ring then bar.ring:Hide() end
	if bar.holdText then bar.holdText:Hide() end
	if (ns.Motion and ns.Motion.reduced) or not bar:IsVisible() then EndSwing(bar) return end
	local stays = Moving() or not db.hideWhenReady
	local target, group = bar, bar.fade
	if stays then target, group = bar.fill, bar.fillFade end
	local from = target:GetAlpha()
	if issecretvalue(from) or type(from) ~= "number" then EndSwing(bar) return end
	if not group then
		group = target:CreateAnimationGroup()
		group.alpha = group:CreateAnimation("Alpha")
		group.alpha:SetDuration(Shot.FADE)
		group.alpha:SetToAlpha(0)
		group.alpha:SetSmoothing("IN")
		group:SetToFinalAlpha(true)
		group:SetScript("OnFinished", bar.onFaded)
		if stays then bar.fillFade = group else bar.fade = group end
	end
	group.alpha:SetFromAlpha(from) -- from where it is (Dim out of range: 0.4)
	bar.fading = group
	group:Play()
end

-- The fade ended: the bar rests (hidden between swings unless shown anyway), the faded alpha back to its own.
function Shot.Faded(bar)
	bar.fading = nil
	EndSwing(bar)
	bar.fill:SetAlpha(1)
	PaintBar(bar)
end

-- The ready state gone at once (a swing took over, the bar stopped): its own pace goes, a fade still playing stops.
function Shot.Clear(bar)
	bar.timing, bar.timingStart, bar.heldAt = nil, nil, nil
	if not (bar.ready or bar.fading) then return end
	local group = bar.fading
	bar.ready, bar.fading, bar.holdReason = nil, nil, nil
	if group then
		group:Stop()
		bar.fill:SetAlpha(1)
		PaintColours(bar)
	end
end

local CAST_ENDS = { UNIT_SPELLCAST_STOP = true, UNIT_SPELLCAST_FAILED = true, UNIT_SPELLCAST_FAILED_QUIET = true,
	UNIT_SPELLCAST_INTERRUPTED = true }

local events = CreateFrame("Frame")
events:SetScript("OnEvent", ns.Guard("swing timer")(function(_, event, a, b, c, d)
	if event == "PLAYER_SWING" then
		local bar = bars[b]
		if bar and db[bar.swing.key] then
			if bar.swing.ranged then
				Shot.repeating = true -- a shot went: Auto Shot (or Shoot) repeats
				Shot.Swung(a) -- the recorder's timings end in it; this swing takes the ready bar over
			end
			StartSwing(bar, a)
			EnableRange(bar)
		end
	elseif event == "UNIT_SPELLCAST_SENT" then -- unit, target, castGUID, spellID
		if Shot.casts then CastStarted(c, d) end
		Shot.Sent(c, d)
	elseif event == "UNIT_SPELLCAST_START" then -- unit, castGUID, spellID
		CastStarted(b, c)
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		CastEnded(b)
		SealCast(c)
	elseif CAST_ENDS[event] then -- unit, castGUID, spellID
		if Shot.casts then CastEnded(b) end
		if event ~= "UNIT_SPELLCAST_STOP" then Shot.Failed(event, b, c) end -- Auto Shot's attempt refused
	elseif event == "START_AUTOREPEAT_SPELL" then
		Shot.AutoStart() -- repeating: the ranged bar comes up ready
	elseif event == "STOP_AUTOREPEAT_SPELL" then
		Shot.AutoStop() -- off (the ready bar fades), or the game's switch to melee
	elseif event == "PLAYER_STARTED_MOVING" then
		SetMoving(true)
	elseif event == "PLAYER_STOPPED_MOVING" then
		SetMoving(false)
	elseif event == "WEAPON_SLOT_CHANGED" then
		WeaponsChanged()
		EnableRangesSoon()
	elseif event == "CVAR_UPDATE" then
		if type(a) == "string" and not issecretvalue(a) then
			local name = a:lower()
			if name == "showswingtimer" then EnableRangesSoon() end
			if name == "autorangedcombat" and Shot.firstOn then -- the ready bar hides in melee while it is on
				Shot.autoRanged = Shot.AutoRanged()
				Shot.Ready(bars[Enum.PlayerSwingType.Ranged])
			end
		end
	elseif event == "PLAYER_DEAD" then
		Died()
	elseif event == "PLAYER_SWING_RANGE_UPDATE" then
		if issecretvalue(a) then return end
		local bar = bars[a]
		if not bar then return end
		bar.inRangeSecret, bar.outOfRange = nil, false
		if issecretvalue(b) or issecretvalue(c) then
			if not issecretvalue(c) and c then bar.inRangeSecret = b end -- read by SetAlphaFromBoolean only
		else
			bar.outOfRange = (c and b == false) and true or false
		end
		PaintBar(bar)
		if bar.ready then
			-- out of reach or back: the ready bar holds or fills; "out" stepping into melee is the dead zone, read now
			if bar.outOfRange then UpdateRange(false) end
			Shot.Ready(bar)
		end
	elseif event == "PLAYER_TARGET_CHANGED" then
		ReadSwingRanges()
		Shot.Retarget() -- the new target's dead zone is not known yet
		UpdateTicker()
	elseif event == "UNIT_FACTION" then -- the target turned hostile or friendly: the range ticker on or off
		ReadSwingRanges()
		UpdateTicker()
	elseif event == "PLAYER_EQUIPMENT_CHANGED" then
		ForgetAutoShotRange()
		if db.enabled and type(a) == "number" and not issecretvalue(a) and SLOT_SWINGS[a] then WeaponsChanged() end
	elseif event == "SPELLS_CHANGED" then
		ForgetAutoShotRange()
	elseif event == "ADDON_ACTION_BLOCKED" then
		-- The game blocked one of our range checks in combat: leave those out in combat from now on.
		if a == addonName and type(b) == "string" and (b:find("IsItemInRange") or b:find("CheckInteractDistance")) and not blockedInCombat then
			blockedInCombat = true
			ns.Print("swing timer: the game blocks item range checks in combat; the distance uses spell checks there.")
		end
	else -- combat state
		container:SetShown(Moving() or not db.combatOnly or event == "PLAYER_REGEN_DISABLED")
	end
end))

local function Build()
	container = CreateFrame("Frame", nil, UIParent)
	container:SetFrameStrata("MEDIUM")
	container:SetMovable(true)
	container:SetClampedToScreen(true)
	container:RegisterForDrag("LeftButton")
	container:SetScript("OnDragStart", container.StartMoving)
	container:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		-- Stored from the nearest of the screen's left edge, middle or right edge (0.99.1, ns.ScreenColumn); Layout anchors it.
		local column, x = ns.ScreenColumn(self:GetLeft(), self:GetWidth())
		db.point = { column, x, self:GetTop() - UIParent:GetHeight() }
		Layout()
	end)
	for _, swing in ipairs(SWINGS) do bars[swing.enum] = CreateBar(swing, container) end
	-- The distance text's own frame: shown while the bars are hidden (between swings, "Only in combat").
	local holder = CreateFrame("Frame", nil, UIParent)
	holder:SetFrameStrata("MEDIUM")
	holder:SetFrameLevel(container:GetFrameLevel() + 20) -- over the bar, for "Inside"
	holder:SetSize(1, 1)
	holder:SetPoint("CENTER")
	readout = CreateReadout(holder)
	-- The readout's own place while it is not beside the ranged bar (PlaceReadout): no regions, moved by the one move mode.
	readoutPlace = CreateFrame("Frame", nil, UIParent)
	readoutPlace:SetFrameStrata("MEDIUM")
	readoutPlace:SetMovable(true)
	readoutPlace:SetClampedToScreen(true)
	readoutPlace:SetSize(1, 1)
	readoutPlace:SetPoint("CENTER")
	-- Item range checks answer nil until the item is cached.
	for _, list in ipairs({ CHECKS, FRIENDLY_CHECKS }) do
		for _, check in ipairs(list) do
			if check.kind == "item" then pcall(C_Item.RequestLoadItemDataByID, check.id) end
		end
	end
end

--------------------------------------------------------------------------------
-- Options preview: the ranged bar as the settings make it, swinging over and over at the character's own speed, a
-- stand-in target at 18 yards; the dead zone scene the same at 5 yards, the out of range scene at 40 (out of reach
-- whatever class looks: the game's own answer stood in, so it shows without Auto Shot's reach too).
--------------------------------------------------------------------------------

local previews = {} -- scene name -> bar
local PREVIEW_CYCLE = { 18, 22, 27, 29, 33, 40, 9, 15 } -- yards: 10-20 first (the scene's own 18), then outwards

local function Cycling() return ReadoutOn() and db.rangeColor ~= "off" end

local function PreviewSpeed()
	local _, _, ranged = UnitAttackSpeed("player") -- a secret in combat: then a stand-in
	if type(ranged) == "number" and not (issecretvalue and issecretvalue(ranged)) and ranged > 0 then return ranged end
	return 2.5
end

local function RefreshPreview()
	if not db then return end
	for _, preview in pairs(previews) do
		if preview:IsVisible() then
			if not (preview.cycle and Cycling()) then preview.distance, preview.step = preview.baseDistance, 0 end
			preview:SetSize(db.width, db.height)
			preview.reading = Sample(AnswersAt(preview.distance))
			StyleBar(preview)
			StyleReadout(preview.readout, preview)
			ShowReadout(preview.readout, preview.reading)
			if not preview.endsAt then StartSwing(preview, PreviewSpeed()) end
		end
	end
end

-- cycle: stand-in distances the scene steps through, one per swing, while a range colour is on - every colour in
-- turn at the calm pace of the swing itself, no ticker of its own.
local function PreviewBuilder(name, distance, cycle, outOfRange)
	return function(frame)
		local preview = CreateBar({ key = "ranged", label = "Ranged", ranged = true }, frame)
		preview:SetPoint("CENTER", -20, 0)
		preview.distance, preview.baseDistance, preview.cycle, preview.step = distance, distance, cycle, 0
		preview.outOfRange = outOfRange and true or false
		preview.sampleTick = 0.8 -- a stand-in Aimed Shot that ends before the shot (the mockup's preview)
		preview.loop = function()
			if preview.cycle and Cycling() then
				preview.step = preview.step % #preview.cycle + 1
				preview.distance = preview.cycle[preview.step]
				preview.reading = Sample(AnswersAt(preview.distance))
				PaintBar(preview)
				ShowReadout(preview.readout, preview.reading)
			end
			StartSwing(preview, PreviewSpeed())
		end
		preview.readout = CreateReadout(frame)
		preview.readout.frame:SetFrameLevel(preview:GetFrameLevel() + 5) -- over the bar, for "Inside"
		previews[name] = preview
	end
end

local function StopPreview(name)
	return function()
		local preview = previews[name]
		if not preview then return end
		StopSwing(preview)
	end
end

-- The panel calls OnShow / Update before it shows the scene's frame (UI/Panel.lua SwitchScene), when the bar is not
-- visible yet and RefreshPreview skips it: so once more on the next frame, when it is (2026-10-04: the preview
-- stayed empty).
local function ShowPreview()
	-- Also before the timer ever started (lazy start): the preview's own bars need only the settings and the swing kinds.
	local settings = Settings()
	if not (settings and Prepare(settings)) then return end
	RefreshPreview()
	C_Timer.After(0, ns.Guard("swing timer")(RefreshPreview))
end

local function Refresh(settings)
	db = settings
	if not container then Build() end
	RefreshPreview()
	events:UnregisterAllEvents()
	-- Auto Shot ready (Shot.firstOn): on only with the ranged bar, its window and the auto-repeat events (below); the casts
	-- the cast tick and the seals read (Shot.casts) apart from it, so either runs without the other.
	Shot.firstOn, Shot.casts = false, false
	if db.enabled then
		events:RegisterEvent("PLAYER_SWING")
		events:RegisterEvent("PLAYER_SWING_RANGE_UPDATE")
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		events:RegisterEvent("PLAYER_TARGET_CHANGED")
		events:RegisterUnitEvent("UNIT_FACTION", "target")
		if C_EventUtils.IsEventValid("ADDON_ACTION_BLOCKED") then events:RegisterEvent("ADDON_ACTION_BLOCKED") end
		if db.ranged or ReadoutOn() then events:RegisterEvent("SPELLS_CHANGED") end -- Hawk Eye: Auto Shot's reach
		-- The ranged weapon (Auto Shot's reach) and a weapon swap in any of the three hands.
		events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
		if C_EventUtils.IsEventValid("WEAPON_SLOT_CHANGED") then events:RegisterEvent("WEAPON_SLOT_CHANGED") end
		events:RegisterEvent("PLAYER_DEAD")
		events:RegisterEvent("CVAR_UPDATE") -- Blizzard's swing timers turned off: they switch the range check off
		ReadWeapons()
		-- Moving holds Auto Shot (the stand-still, Shot.Hold): only while the window can show; and only while Auto Shot
		-- repeats (START / STOP_AUTOREPEAT_SPELL: "repeating now" comes only from them, rulebook).
		if db.ranged and db.autoShotWindow and C_EventUtils.IsEventValid("PLAYER_STARTED_MOVING") then
			events:RegisterEvent("PLAYER_STARTED_MOVING")
			events:RegisterEvent("PLAYER_STOPPED_MOVING")
			for _, event in ipairs({ "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL" }) do
				if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
			end
			Shot.firstOn = C_EventUtils.IsEventValid("STOP_AUTOREPEAT_SPELL") and true or false
			Shot.autoRanged = Shot.AutoRanged() -- melee and Auto Shot switch by themselves (CVAR_UPDATE follows it)
			if not testing then
				local ok, now = pcall(IsPlayerMoving)
				moving = ok and Plain(now) == true
			end
		end
		-- Your own casts: the cast tick, and a paladin's seals and Judgement.
		Shot.casts = (db.castTick or (db.mainHand and db.sealColors and IsPaladin())) and true or false
		if Shot.casts then
			for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
				"UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED" }) do
				events:RegisterUnitEvent(event, "player")
			end
		else
			cast = nil -- no end event can come for it now
		end
		-- Auto Shot's attempts (the ready fill's re-sync, the recorder): their SENT and the three ways one is refused.
		if Shot.firstOn then
			for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED" }) do
				events:RegisterUnitEvent(event, "player")
			end
		else
			-- no fail, shot or START of it is heard now: its state goes (a START brings it back when it is on again)
			Shot.first, Shot.switched, Shot.autoOn, Shot.repeating, Shot.inDead = nil, nil, nil, nil, nil
		end
		if not db.sealColors and seal then SetSeal(nil) end
		for _, bar in pairs(bars) do
			EnableRange(bar)
		end
		ReadSwingRanges()
		Layout()
		Shot.Ready(bars[Enum.PlayerSwingType.Ranged]) -- up, or gone with the ranged bar or its window
	else
		container:Hide()
		Shot.first, Shot.switched, Shot.autoOn, Shot.repeating, Shot.inDead = nil, nil, nil, nil, nil
		Shot.Ready(bars[Enum.PlayerSwingType.Ranged]) -- the ready state goes with the bars
		if ReadoutOn() then
			-- The readout alone: the target and its faction, Auto Shot's reach (Hawk Eye, the ranged weapon), and the
			-- game's block on item checks in combat.
			events:RegisterEvent("PLAYER_TARGET_CHANGED")
			events:RegisterUnitEvent("UNIT_FACTION", "target")
			if C_EventUtils.IsEventValid("ADDON_ACTION_BLOCKED") then events:RegisterEvent("ADDON_ACTION_BLOCKED") end
			events:RegisterEvent("SPELLS_CHANGED")
			events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
		end
		LayoutReadout()
		UpdateTicker()
	end
end

-- The old "Cast marker" (one select, ranged bar only) becomes two marks: its Auto Shot wind-up the Auto Shot window,
-- a chosen spell the cast tick (now from whatever you cast). "None" leaves both off. Once: the key goes.
local function MigrateMarker(settings)
	local old = settings.marker
	if old == nil then return end
	settings.marker = nil
	if old == "none" then
		settings.autoShotWindow, settings.castTick = false, false
	elseif old == "windup" then
		settings.autoShotWindow = true
	elseif type(old) == "string" then
		settings.autoShotWindow, settings.castTick = false, true
	end
end

-- 2026-10-12: the "Dim out of range" check (dimRange) became the choice Out of range (Red / Dim / Off). Off reads as
-- Off; on as Red - the user wants the warning even where Dim was on; no key at all takes the default (Red). The old key
-- goes. Migrations.lua carries it over everywhere a setting lives: the live settings and stored profiles at load (once),
-- profile strings, UI packages and the preset by the version that wrote them.
ns.Migrations.Split({ id = "swingOutOfRange", ver = "0.88.7", module = MODULE_ID, master = "dimRange", retire = true,
	masterDefaults = { spookie = true, neutral = true, qol = true },
	new = { outOfRange = { on = "red", off = "off" } } })

-- 0.88.9 (plan 2026-10-12 Task 15): the range readout has its own switch (rangeReadout). Before, it showed while the
-- swing timer, the ranged bar and "Distance to target" (distance) were all on. Carried over from whichever of those
-- three a table has: one of them off -> off; the switch on (the other two on, or left out: both on by default in
-- every setup) -> on. Only the switch left out of a difference says nothing: the setup's default then, which is the
-- old switch's (Spookie's and Quality of life on, Off off). distance stays a key of old settings but no longer
-- switches anything: the readout's own switch took its place on the page.
local function ReadoutWas(_, t)
	if t.enabled == false or t.ranged == false or t.distance == false then return false end
	if t.enabled == true then return true end
	return nil
end
ns.Migrations.Split({ id = "swingRangeReadout", ver = "0.88.9", module = MODULE_ID, copy = {
	{ from = { MODULE_ID, "enabled" }, to = { MODULE_ID, "rangeReadout" }, map = ReadoutWas },
	{ from = { MODULE_ID, "ranged" }, to = { MODULE_ID, "rangeReadout" }, map = ReadoutWas },
	{ from = { MODULE_ID, "distance" }, to = { MODULE_ID, "rangeReadout" }, map = ReadoutWas },
} })

-- The self-test's stand-ins take over from test mode's own: the stand-in target holds at 22 yards (in reach, past the
-- dead zone), and test mode stops moving you and casting for you.
local HOLD_YARDS = 22
local function OwnSamples()
	if sampleOwned then return end
	sampleOwned = true
	cast = nil
	for index, yards in ipairs(WALK) do
		if yards == HOLD_YARDS then walkStep = index break end
	end
	if testing then UpdateRange(true) end
end

-- For /spookie rangeprobe (Core.lua; Modules/Combat/RangeProbe.lua adds RangeProbe) and the harness
-- (docs/harness/run.lua, "swing timer range").
ns.SwingTimer = {
	-- the range checks as the readout asks them, for the probe (RangeProbe.lua; moved out of this file's 200 locals)
	ProbeParts = { AUTO_SHOT = AUTO_SHOT, MELEE_SPELLS = MELEE_SPELLS, FRIENDLY_CHECKS = FRIENDLY_CHECKS, InCombat = InCombat,
		BlockedInCombat = function() return blockedInCombat end, Attackable = Attackable, FriendlyBlocked = FriendlyBlocked,
		LiveAnswer = LiveAnswer, SortedChecks = SortedChecks, Yards = Yards, Sample = Sample },
	Update = function() UpdateRange(true) end,
	RangedBar = function() return bars[Enum.PlayerSwingType.Ranged] end,
	Readout = function() return readout and readout.text end,
	ReadoutBox = function() return readout end, -- { frame, fill, edges, text }
	ReadoutPlace = function() return readoutPlace end, -- the readout's own place while it is not beside the ranged bar
	ReadoutAlone = function() return ReadoutOn() and not OnBar() end,
	RangeColor = RangeColor,
	Preview = function(name) return previews[name] end, -- the options preview scene's bar; its .readout, .loop
	Ticking = function() return rangeTicker ~= nil end,
	Tick = function() RangeTick() end, -- one range tick as the ticker runs it (unforced: an unchanged reading stops early)
	-- Auto Shot ready (docs/harness/firstshot1019.lua): the attempt now, the defer, the bar's length, the state table,
	-- whether an event is registered, and the recorder's saved record (a copy, never made here) with what applies now,
	-- for SpookieUI_ProbeFacts (Nameplates/PlateBus.lua).
	First = function() return Shot.first end,
	Defer = function() return Shot.Defer() end,
	FirstLength = function() return Shot.Length(Shot.Still()) end,
	Shot = function() return Shot end,
	Listens = function(event) return events:IsEventRegistered(event) and true or false end,
	Facts = function()
		local out = { still = Shot.Still(), defer = Shot.Defer(), aim = Shot.AimTime(), exitAim = Shot.ExitAim(),
			lastSwing = Shot.lastDuration or false, on = Shot.firstOn or false, autoRanged = Shot.autoRanged or false }
		local record = Shot.Record(true)
		if record then
			for key, value in pairs(record) do out[key] = type(value) == "table" and { unpack(value) } or value end
		end
		return out
	end,
	-- Wave 2 (Tests/Wave2A.lua, docs/harness/wave2a.lua): the bars by key, the state the marks are drawn from, and
	-- stand-ins the self-test sets in place of the game (test mode stops sampling its own while one is set).
	Bar = function(key) return BarFor(key) end,
	Moving = function() return moving end,
	Cast = function() return cast end,
	Seal = function() return seal end,
	MigrateMarker = MigrateMarker,
	Sample = {
		Moving = function(on) OwnSamples() SetMoving(on) end,
		-- fraction of the running swing where a stand-in cast ends (1 or more: it clips); nil: none.
		Cast = function(fraction)
			OwnSamples()
			cast = nil
			for _, bar in pairs(bars) do
				bar.sampleTick = fraction
				PlaceTick(bar)
			end
		end,
		OutOfRange = function(on)
			if on then OwnSamples() end
			for _, bar in pairs(bars) do
				bar.inRangeSecret, bar.outOfRange = nil, on and true or false
				PaintBar(bar)
			end
		end,
		Seal = function(name)
			if name and SEALS[name] then OwnSamples() SetSeal(SEAL_LABELS[name] or name, SEALS[name]) else SetSeal(nil) end
		end,
	},
}

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Swing timer",
	neutral = { enabled = false, rangeReadout = false },
	defaults = {
		enabled = true,
		-- mainHand on since 0.93.x (options audit 2026-10-18): the tile promises melee bars, a fresh warrior got none.
		ranged = true, mainHand = true, offHand = false,
		hideWhenReady = true, combatOnly = false,
		width = 180, height = 12,
		texture = Style.MEDIA .. "Textures\\Smooth.png",
		color = { 0.95, 0.75, 0.25 },
		backgroundOpacity = 60, border = false,
		deadZone = true, deadZoneColor = { 0.85, 0.22, 0.18 },
		showTime = true, showName = false,
		font = Style.GAME_FONT, fontSize = 10, fontOutline = "thin",
		-- Wave 2: what every bar does out of range (Red / Dim / Off, 2026-10-12), the marks, a paladin's seal colours.
		outOfRange = "red", sealColors = true,
		autoShotWindow = true, windowMoving = true, autoShotStill = 0.7,
		swingWindow = true, swingWindowLength = 0.4, swingWindowLatency = true,
		castTick = true,
		-- The range readout (0.88.9): its own switch and its own place while it is not beside the ranged bar (false:
		-- where the ranged bar would be). The old switch, distance, is read only from saved tables by the split below.
		rangeReadout = true, rangePoint = false,
		distanceColor = { 1, 1, 1 }, distanceFriendly = false, rangeColor = "text",
		distanceFont = Style.GAME_FONT, distanceFontSize = 10, distanceOutline = "thin",
		distancePlace = "right", distanceX = 6, distanceY = 0,
		-- The range box's own size (2026-10-11), apart from the font: width 0 fits the text; 14 high as before at size 10.
		distanceBoxWidth = 0, distanceBoxHeight = 14,
		point = false, -- false: centred, 170 under the screen's centre (Layout); else { "TOPLEFT", x, y } from the top left
	},
	-- Lazy start (Core.lua def.Start): the bars are built the first time the timer or the range readout is on, never
	-- while both stay off. The registry's Blizzard swing timer row has no switch of its own, so the two switches say
	-- when it is active.
	Start = function(settings)
		db = settings
		if Prepare(settings) and not container then Build() end
	end,
	Active = function(settings) return settings.enabled == true or settings.rangeReadout == true end,
	Refresh = function(settings)
		if ns.SwingTimerReady then Refresh(settings) end
	end,
})

-- The settings carried over (every call: the start, and the preview or test mode of a timer that never started), then
-- once per session the swing kinds. False on a client without swing events: nothing of the timer is drawn there.
local prepared
Prepare = function(settings)
	MigrateMarker(settings)
	-- Before 0.77.0 the default was { "TOPLEFT", 0, 0 }, replaced here: that one is the default place now.
	local p = settings.point
	if type(p) == "table" and p[2] == 0 and p[3] == 0 then settings.point = false end
	if prepared ~= nil then return prepared end
	if not (Enum.PlayerSwingType and C_EventUtils and C_EventUtils.IsEventValid("PLAYER_SWING")) then
		ns.Print("swing timer is off: this client has no swing events.")
		prepared = false
		return false
	end
	SWINGS = {
		{ key = "ranged", enum = Enum.PlayerSwingType.Ranged, label = "Ranged", ranged = true },
		{ key = "mainHand", enum = Enum.PlayerSwingType.MainHand, label = "Main hand" },
		{ key = "offHand", enum = Enum.PlayerSwingType.OffHand, label = "Off hand" },
	}
	ns.SwingTimerReady = true
	prepared = true
	return true
end

-- Test mode: every enabled bar swings over and over, at the character's real attack speed, and a stand-in target
-- walks in and out of range (the distance text and the dead zone colour change as it goes). It moves you now and
-- then (the Auto Shot window turns red) and casts a stand-in spell each swing: one that ends inside the swing, the
-- next one past it (the tick pinned light red at the end).
local testCastFits = true
local function TestCast(duration)
	if sampleOwned then return end
	cast = cast or {}
	cast.endsAt, cast.guid, cast.spell = GetTime() + duration * (testCastFits and 0.75 or 1.25), nil, nil
	testCastFits = not testCastFits
	PlaceTicks()
end

local function EndSamples()
	sampleOwned = false
	cast = nil
	for _, bar in pairs(bars) do bar.sampleTick = nil end
	local ok, now = pcall(IsPlayerMoving)
	SetMoving(ok and Plain(now) == true)
end

ns.modules[MODULE_ID].test = {
	Start = function()
		-- Also while the timer is off and never started: the player asked to see it, so the bars are built here.
		local settings = Settings()
		if not (settings and Prepare(settings)) then return end
		if not container then Build() end
		testing = true
		Shot.Ready(bars[Enum.PlayerSwingType.Ranged]) -- the ready bar gives way to the test swings
		walkStep = 1
		sampleOwned = false
		-- A hand with no weapon answers nil or 0 (2026-10-07 self-test, a hunter without an off-hand: its bar showed
		-- but never swung, so no end window and no cast tick): the stand-in speed then, as for nil.
		local function Speed(enum)
			local main, off, ranged = UnitAttackSpeed("player")
			local value, default = main, 2.4
			if enum == Enum.PlayerSwingType.OffHand then value = off
			elseif enum == Enum.PlayerSwingType.Ranged then value, default = ranged, 2.8 end
			value = Plain(value)
			return (type(value) == "number" and value > 0) and value or default
		end
		-- The top enabled bar sets the pace of the stand-in casts (one per its swing: fits, clips, fits...).
		local function Leader()
			for _, swing in ipairs(SWINGS) do
				if db[swing.key] and bars[swing.enum] then return bars[swing.enum] end
			end
		end
		testRestart = function(bar)
			StartSwing(bar, Speed(bar.swing.enum))
			if bar == Leader() and bar.duration then TestCast(bar.duration) end
		end
		local function Swing()
			for _, bar in pairs(bars) do
				if db[bar.swing.key] and not bar.endsAt then testRestart(bar) end
			end
		end
		Layout()
		Swing()
		testTicker = C_Timer.NewTicker(0.5, Swing)
		walkTicker = C_Timer.NewTicker(0.6, function()
			if not sampleOwned then
				walkStep = walkStep % #WALK + 1
				SetMoving(walkStep % 6 < 2)
			end
			UpdateRange(true)
		end)
	end,
	Stop = function()
		if testTicker then testTicker:Cancel() testTicker = nil end
		if walkTicker then walkTicker:Cancel() walkTicker = nil end
		testing = false
		if ns.SwingTimerReady and container then
			EndSamples()
			Layout()
		end
	end,
}

-- The one move mode (UI/MoveMode.lua): the bars as Move shows them, saved from the nearest of the screen's left edge,
-- middle or right edge (db.point, 0.99.1). The default (false) is worked out from the screen in Layout: centred, 170
-- under the centre.
ns.MoveMode.Register("swingTimer", {
	quick = { "width", "height", { key = "fontSize", label = "Text size" }, "combatOnly" }, size = "width",
	label = "Swing timer", module = MODULE_ID, keys = { "point" }, column = true, default = { 0, -176 },
	enabled = function() return db and db.enabled and ns.SwingTimerReady and true or false end,
	frame = function() return container end,
	sample = function(on)
		shared = on and true or false
		if ns.SwingTimerReady and container then Layout() end
	end,
	save = function()
		if not (db and container) then return end
		local left, top = container:GetLeft(), container:GetTop()
		if not (left and top) then return end
		local column, x = ns.ScreenColumn(left, container:GetWidth())
		db.point = { column, x, top - UIParent:GetHeight() }
		Layout()
	end,
	reset = function()
		if not db then return end
		db.point = false
		if ns.SwingTimerReady and container then Layout() end
	end,
	apply = function() if ns.SwingTimerReady and container then Layout() end end,
})

-- The range readout on its own place (bars or ranged bar off): its own entry, saved from the nearest of the screen's
-- left edge, middle or right edge (db.rangePoint, 0.99.1). Beside the bars it moves with them (the entry above). With no target the mode shows a
-- stand-in reading (22 yards).
ns.MoveMode.Register("rangeReadout", {
	quick = { { key = "distanceFontSize", label = "Text size" }, "distanceBoxWidth", { key = "distanceBoxHeight", label = "Box height" } },
	size = "distanceFontSize",
	label = "Range readout", module = MODULE_ID, keys = { "rangePoint" }, column = true, default = { 0, -176 },
	enabled = function() return ns.SwingTimerReady and readoutPlace ~= nil and ReadoutOn() and not OnBar() end,
	frame = function() return readoutPlace end,
	sample = function(on)
		readoutSample = on and true or false
		if readoutPlace then UpdateRange(true) end
	end,
	save = function()
		if not (db and readoutPlace) then return end
		local left, top = readoutPlace:GetLeft(), readoutPlace:GetTop()
		if not (left and top) then return end
		local column, x = ns.ScreenColumn(left, readoutPlace:GetWidth())
		db.rangePoint = { column, x, top - UIParent:GetHeight() }
		LayoutReadout()
	end,
	reset = function()
		if not db then return end
		db.rangePoint = false
		if readoutPlace then LayoutReadout() end
	end,
	apply = function() if readoutPlace then LayoutReadout() end end,
})

-- Choosing a position puts X and Y back to that position's own.
local function SetPlace(value)
	local settings = ns.GetDB(MODULE_ID)
	local place = PLACES[value]
	if not (settings and place) then return end
	settings.distancePlace, settings.distanceX, settings.distanceY = value, place.x, place.y
	ns.RefreshModule(MODULE_ID)
end

local function ModuleOn(settings) return settings.enabled end
local function BarsOrReadout(settings) return settings.enabled or settings.rangeReadout end
local function BoxOn(settings) return settings.rangeReadout and (settings.rangeColor == "box" or settings.rangeColor == "boxOnly") end
-- Position, X and Y place the readout beside the ranged bar; on its own place it sits centred (moved in Move mode).
local function BesideBar(settings) return settings.rangeReadout and settings.enabled and settings.ranged end

ns.modules[MODULE_ID].page = {
	-- The range readout has its own switch (Distance to target) and runs with the bars off.
	offDetail = "no swing bars; the range readout runs on its own switch",
	-- Move / Lock in the title row (options v3): the bars become draggable; Lock puts them back.
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			-- With the bars off the range readout has a place of its own: Move places it in the one move mode.
			enabledIf = function(settings) return settings.enabled or settings.rangeReadout end,
			tip = "Drag the bars; test mode shows them while you do. With the bars off it places the range readout.", moveMode = true,
			onClick = function()
				local settings = ns.GetDB(MODULE_ID)
				if settings and not settings.enabled then
					if ns.SwingTimerReady and readoutPlace and ReadoutOn() then ns.MoveMode.Enter("own", "rangeReadout") end
					return
				end
				unlocked = not unlocked
				if ns.SwingTimerReady and container then Layout() end
			end },
	},
	preview = {
		Build = PreviewBuilder("default", 18, PREVIEW_CYCLE),
		OnShow = ShowPreview,
		OnHide = StopPreview("default"),
		Update = ShowPreview,
		scenes = {
			deadZone = { Build = PreviewBuilder("deadZone", 5), OnShow = ShowPreview, OnHide = StopPreview("deadZone"), Update = ShowPreview },
			outOfRange = { Build = PreviewBuilder("outOfRange", 40, nil, true), OnShow = ShowPreview, OnHide = StopPreview("outOfRange"), Update = ShowPreview },
		},
	},
	footer = "Right-click a row for its default  \194\183  Test mode walks a target in and out of range and moves you",
	sections = {
		{ title = "Swing timer", options = {
			{ key = "enabled", label = "Show SpookieUI's swing timer", type = "check" },
			{ label = "Show Blizzard's swing timers", type = "check", gameSetting = true,
				get = function() return GetCVarBool("showSwingTimer") end,
				set = function(value)
					if InCombatLockdown() then return end
					SetCVar("showSwingTimer", value and "1" or "0")
					if db and db.enabled then EnableRangesSoon() end
				end },
		} },
		{ title = "Swings", flow = true, options = {
			{ key = "ranged", label = "Ranged", type = "check", dependsOn = "enabled" },
			{ key = "mainHand", label = "Main hand", type = "check", dependsOn = "enabled" },
			{ key = "offHand", label = "Off hand", type = "check", dependsOn = "enabled" },
		} },
		{ title = "When", side = true, options = {
			{ key = "hideWhenReady", label = "Hide between swings", type = "check", dependsOn = "enabled" },
			{ key = "combatOnly", label = "Only in combat", type = "check", dependsOn = "enabled" },
		} },
		-- Wave 2 (docs/mockups/wave2.html, Options > Swing timer): Range and Paladin side by side, then every mark drawn on
		-- the bars in one section. One option per row (hand rows: the packer would put checks side by side).
		{ title = "Range", rows = { { "outOfRange" }, { "deadZone" } }, options = {
			{ key = "outOfRange", label = "Out of range", type = "choice", choices = OUT_OF_RANGE_CHOICES, dependsOn = "enabled", preview = "outOfRange",
				tip = "While the target is out of a swing's reach. Red: a running swing turns red and says \"Out of range\"; a bar between swings does not come up for it. Dim: the bar fades to 40 %. Off: no change. With Dead zone color off, the dead zone follows this choice (Red says \"Too close\")." },
			-- The range readout's "Too close" takes the dead zone colour too: both rows stay live while either is on.
			{ key = "deadZone", label = "Dead zone color", type = "check", enabledIf = BarsOrReadout, preview = "deadZone",
				tip = "The ranged bar and the range readout take this color while the target is too close to shoot (inside 8 yards).",
				with = {
					{ key = "deadZoneColor", label = "", type = "color", dependsOn = "deadZone", enabledIf = BarsOrReadout, preview = "deadZone" },
				} },
		} },
		{ title = "Paladin", side = true, meta = "Paladins", options = {
			{ key = "sealColors", label = "Seal colors", type = "check", dependsOn = "enabled",
				enabledIf = function(settings) return ModuleOn(settings) and IsPaladin() end, hint = "Paladins",
				tip = "The main-hand bar takes your seal's color. Judgement, or the seal's 30 s, puts it back." },
		} },
		{ title = "Marks", rows = {
			{ "autoShotWindow" }, { "autoShotStill" }, { "windowMoving" }, { "swingWindow" }, { "swingWindowLength" }, { "swingWindowLatency" }, { "castTick" },
		}, options = {
			{ key = "autoShotWindow", label = "Auto Shot window", type = "check", dependsOn = "enabled", note = "Ranged bar",
				tip = "The last part of the ranged swing, where you must stand still for the shot (Stand still for). Moving into it holds the bar at its line until you stop; then the part fills over that time and the shot goes. While Auto Shot is on and no swing runs, the bar waits at that part and fills once the shot can go (Only in combat hides it before a pull)." },
			{ key = "autoShotStill", label = "Stand still for", type = "slider", min = 0.5, max = 1, step = 0.05, unit = " s",
				dependsOn = "autoShotWindow", enabledIf = ModuleOn,
				tip = "How long Auto Shot needs you standing still. The game says 0.5 s; with your latency it is nearer 0.7 s." },
			{ key = "windowMoving", label = "Stand still warning", type = "check", dependsOn = "autoShotWindow", enabledIf = ModuleOn,
				tip = "A ring round the ranged bar while you must stand still, white; light red with \"Stand still\" while the shot waits because you moved. No ring: run." },
			{ key = "swingWindow", label = "Swing end window", type = "check", dependsOn = "enabled", note = "Melee bars",
				tip = "The last moments of a melee swing, with your latency as the brighter end." },
			{ key = "swingWindowLength", label = "Length", type = "slider", min = 0.1, max = 1, step = 0.05, unit = " s",
				dependsOn = "swingWindow", enabledIf = ModuleOn },
			{ key = "swingWindowLatency", label = "Add latency", type = "check", dependsOn = "swingWindow", enabledIf = ModuleOn },
			{ key = "castTick", label = "Cast tick", type = "check", dependsOn = "enabled", note = "Every bar",
				tip = "Where the cast you are casting now ends against the swing. Light red when it ends after the swing: the swing waits for it." },
		} },
		{ title = "Bar", rows = {
			{ "width", "height" },
			{ "texture" },
			{ "border" },
		}, options = {
			{ key = "width", label = "Width", type = "slider", min = 60, max = 400, step = 5, dependsOn = "enabled" },
			{ key = "height", label = "Height", type = "slider", min = 4, max = 30, step = 1, dependsOn = "enabled" },
			{ key = "texture", label = "Texture", type = "select", width = 160, choices = Style.GetTextures, dependsOn = "enabled",
				with = {
					{ key = "color", label = "Color", type = "color", dependsOn = "enabled" },
					{ key = "backgroundOpacity", label = "Background opacity", type = "slider", min = 0, max = 100, step = 5, unit = "%", dependsOn = "enabled" },
				} },
			{ key = "border", label = "Border", type = "check", dependsOn = "enabled" },
		} },
		{ title = "Text", options = {
			{ key = "showTime", label = "Time left", type = "check", dependsOn = "enabled" },
			{ key = "showName", label = "Swing type", type = "check", dependsOn = "enabled" },
			{ key = "font", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "enabled", tip = "The engine draws two outline widths and nothing in between.",
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, dependsOn = "enabled" },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled" },
				} },
		} },
		{ title = "Range readout", rows = {
			{ "rangeReadout" },
			{ "rangeColor" },
			{ "distanceBoxWidth" },
			{ "distanceFont" },
			{ "distancePlace" },
			{ "distanceX" },
		}, options = {
			{ key = "rangeReadout", label = "Distance to target", type = "check", search = "range readout yards",
				tip = "Yards to your target, with or without the swing bars: beside the ranged bar while it shows, else on a place of its own (Move puts it where you want). Shows a range such as 10-20 yd when the game only answers range checks. \"Too close\" inside 8 yards. With \"Range color\" off: white, red past Auto Shot's range. Friendly targets only with \"Friendly targets\" on. Hidden with no target.",
				with = {
					-- The text's own colour: used with Range colour Off, inside the Box, and for a friendly target (no range
					-- colour there, ShowReadout); otherwise Text colours the digits by range and Box only has no text.
					{ key = "distanceColor", label = "Text color", type = "color", dependsOn = "rangeReadout",
						enabledIf = function(settings) return settings.rangeReadout and (settings.rangeColor == "off" or settings.rangeColor == "box" or settings.distanceFriendly) end,
						tip = "The distance text's color with Range color Off, inside the Box, and on friendly targets." },
					{ key = "distanceFriendly", label = "Friendly targets", type = "check", dependsOn = "rangeReadout",
						tip = "Also show the distance to friendly targets (NPCs, players). Out of combat only: the game blocks those checks in combat." },
				} },
			{ key = "rangeColor", label = "Range color", type = "choice", choices = RANGE_COLOR_CHOICES, dependsOn = "rangeReadout",
				tip = "Colors the distance by how far the target is: the dead zone color too close to shoot, then orange, yellow and green, teal in the last band up to Auto Shot's full range, gray past it. Box: a small colored box with the distance inside. Box only: just the box, no text. Off: the text in its own color." },
			{ key = "distanceBoxWidth", label = "Box width", type = "slider", min = 0, max = 120, step = 1, dependsOn = "rangeReadout", enabledIf = BoxOn,
				tip = "The range box's own size, apart from the font size. Width 0 fits the text (Box) or is 1.4 times the height (Box only); a set width still grows to keep the text inside.",
				with = {
					{ key = "distanceBoxHeight", label = "Height", type = "slider", min = 4, max = 40, step = 1, dependsOn = "rangeReadout", enabledIf = BoxOn },
				} },
			{ key = "distanceFont", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "rangeReadout",
				tip = "Shadow: no outline, a soft black shadow under the text - the lightest look, also on the box.",
				with = {
					{ key = "distanceFontSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, dependsOn = "rangeReadout" },
					{ key = "distanceOutline", label = "Outline", type = "choice", choices = DISTANCE_OUTLINES, dependsOn = "rangeReadout" },
				} },
			{ key = "distancePlace", label = "Position", type = "choice", choices = PLACE_CHOICES, set = SetPlace, dependsOn = "rangeReadout", enabledIf = BesideBar,
				hint = "Beside the ranged bar",
				tip = "Where the text sits on the ranged bar. Without the swing bars (or the ranged bar) the readout sits on its own place instead: Move puts it there. Choosing a position puts X and Y back to that position's own." },
			{ key = "distanceX", label = "X", type = "slider", min = -50, max = 50, step = 1, dependsOn = "rangeReadout", enabledIf = BesideBar,
				with = {
					{ key = "distanceY", label = "Y", type = "slider", min = -50, max = 50, step = 1, dependsOn = "rangeReadout", enabledIf = BesideBar },
				} },
		} },
	},
}

-- 0.94.0 (options audit 2026-10-18): the out-of-range hold's distance went with its path (after swingRangeReadout,
-- 0.88.9, which still reads it); the melee bar is on by default, as the feature's tile promises.
ns.Migrations.Split({ id = "swingDistanceRetired", ver = "0.94.0", module = MODULE_ID, reset = { "distance" } })
ns.Migrations.DefaultChanged("0.94.0", "all", MODULE_ID, "mainHand", false)

-- Places kept from the screen's left edge before 0.99.1 to their column (Core.lua ns.FitOldPlaces), with the widths
-- they are laid out at: the bars' width, and the readout's about-size (ReadoutSize's, from the settings at hand).
local function FitTopLeft(width)
	return function(value, settings, screen)
		if not (type(value) == "table" and value[1] == "TOPLEFT" and ns.PlaceNumber(value[2]) and ns.PlaceNumber(value[3])) then return nil end
		if value[2] == 0 and value[3] == 0 then return nil end -- the old "default" mark (Point)
		local column, x = ns.ScreenColumn(value[2], width(settings), screen)
		return { column, x, value[3] }
	end
end
table.insert(ns.PlaceFits, { module = MODULE_ID, key = "point", fit = FitTopLeft(function(s) return tonumber(s.width) or (db and db.width) or 180 end) })
table.insert(ns.PlaceFits, { module = MODULE_ID, key = "rangePoint", fit = FitTopLeft(function(s)
	local box = tonumber(s.distanceBoxWidth) or 0
	return box > 0 and box or math.floor((tonumber(s.distanceFontSize) or 10) * 4.5 + 0.5)
end) })
