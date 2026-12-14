-- The plate bus (docs/plans/2026-10-12-modules-menus-rest.md decision D5, Task 9): one listener for plates handed out
-- and taken back, shared by every nameplate feature.
--
--   * One frame holds NAME_PLATE_UNIT_ADDED and NAME_PLATE_UNIT_REMOVED, registered only while some consumer is active
--     (PlateBus.Update, called from each consumer's Refresh). With every plate feature off nothing is registered.
--   * A new plate is looked up once (C_NamePlate.GetNamePlateForUnit in a pcall; the plate and its unit frame not
--     forbidden; the unit frame already set to this unit by Blizzard's driver), and the active consumers get it in a
--     fixed order: Filters 10, Appearance 20, CastTimer 30, CastTimerStyles 35, PlateAuras 40, Totems 45, Friendly 60,
--     Rares 70. Friendly's look goes on last (audit #4).
--   * A plate Blizzard has not set up yet in this dispatch waits in one shared set; one timer per frame (a module-level
--     function, no closure per plate) hands every waiting plate out as soon as it is ready, for up to five frames.
--   * No Blizzard nameplate mixin or method is hooked (rulebook section 7 and the 2026-10-10 entry: on build 70291 such
--     hooks made Blizzard's own calls find nil): the driver's own events and GetNamePlateForUnit only. IsForbidden is
--     asked before anything else on a plate. The bus reads no unit values; the event's token is checked for a secret.
--
-- API (Task 10 builds on it):
--   PlateBus.Add(name, { order = n, Added = fn(frame, unit), Removed = fn(frame, unit), Active = fn(), rider = bool })
--       Added: the plate's unit frame, ready (frame.unit == unit) and not forbidden.
--       Removed: the unit frame seen at ADDED (Blizzard drops plate.UnitFrame before the event), or nil when none was
--                seen or it is forbidden now; called for every REMOVED while the consumer is active.
--       Active: asked once per frame, the answer kept until the next frame or PlateBus.Update (an error counts as
--               false); only active consumers are called. A consumer whose answer changes calls PlateBus.Update.
--       rider: true for a consumer that never keeps the bus listening by itself (the plate metrics: they measure only
--              while some plate feature is on).
--   PlateBus.Update()      registers or unregisters the two events by whether any non-rider consumer is active.
--   PlateBus.FrameOf(unit) the unit frame seen at ADDED for the unit (nil when not seen, or the bus is not listening).
--   PlateBus.Listening()   whether the events are registered.
--   PlateBus.Watch(fn)     fn(listening) after the bus starts or stops listening (CastTimerStyles' other events).
--   PlateBus.FlushPending  the one timer function (harness: count it in the timer queue).
--   PlateBus.Cost()        { worst, worstPlates, last, lastPlates }: ms spent on plates in the worst and the last busy
--                          frame since /reload, and how many plates each had (/spookie probe friendly).
--   PlateBus.ConsumerCost() per consumer: its ms in that worst frame (ADDED, REMOVED) and its average per plate.

local _, ns = ...

local B = {}
ns.PlateBus = B

local issecret = issecretvalue or function() return false end
local Guard = ns.Guard("plate bus")

local consumers = {}  -- in ascending order: { name, order, Added, Removed, Active, rider }
local frameOf = {}    -- unit token -> the unit frame seen at ADDED
local pending = {}    -- unit token -> frames waited: handed out before Blizzard set its plate up
local flushQueued = false
local listening = false
local watchers = {}

local events = CreateFrame("Frame") -- bare until a consumer is active

-- A consumer is asked once per frame (GetTime is constant within one): a city's burst of 60 plates asked every consumer
-- 60 times on the way in and again on the way out (the plate burst audit, 2026-10-12). An answer only changes through
-- a settings change, which ends in B.Update: that forgets every answer.
local function Ask(c)
	if not c.Active then return true end
	local now = GetTime()
	if c.askedAt == now then return c.asked end
	local ok, active = pcall(c.Active)
	c.askedAt, c.asked = now, ok and active and true or false
	return c.asked
end

-- What the plates cost (/spookie probe friendly): the time spent handing plates out and taking them back, summed per
-- frame - the worst frame since /reload and the last busy one, each with its number of plates - and per consumer: its
-- share of that worst frame (ADDED and REMOVED) and its average per plate since /reload. Two clock reads per consumer
-- and plate.
local clock = debugprofilestop
local cost = { at = nil, spent = 0, plates = 0, worst = 0, worstPlates = 0, last = 0, lastPlates = 0 }
-- A new frame: every consumer's share of it starts at 0.
local function Roll()
	local now = GetTime()
	if cost.at == now then return end
	cost.at, cost.spent, cost.plates = now, 0, 0
	for _, c in ipairs(consumers) do c.frameAdded, c.frameRemoved = 0, 0 end
end
local function Spent(started)
	cost.spent, cost.plates = cost.spent + math.max(0, clock() - started), cost.plates + 1
	cost.last, cost.lastPlates = cost.spent, cost.plates
	if cost.spent > cost.worst then
		cost.worst, cost.worstPlates = cost.spent, cost.plates
		for _, c in ipairs(consumers) do c.worstAdded, c.worstRemoved = c.frameAdded or 0, c.frameRemoved or 0 end
	end
end
function B.Cost()
	return { worst = cost.worst, worstPlates = cost.worstPlates, last = cost.last, lastPlates = cost.lastPlates }
end
-- Per consumer, most costly in the worst frame first: { name, worstAdded, worstRemoved, added (ms per hand-out on
-- average), removed (ms per take-back on average) }.
function B.ConsumerCost()
	local list = {}
	for _, c in ipairs(consumers) do
		list[#list + 1] = { name = c.name, worstAdded = c.worstAdded or 0, worstRemoved = c.worstRemoved or 0,
			added = (c.nAdded or 0) > 0 and c.sumAdded / c.nAdded or 0, removed = (c.nRemoved or 0) > 0 and c.sumRemoved / c.nRemoved or 0 }
	end
	table.sort(list, function(a, b) return a.worstAdded + a.worstRemoved > b.worstAdded + b.worstRemoved end)
	return list
end

-- The plate's unit frame once Blizzard has set it to this unit, else nil.
local function Lookup(unit)
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then return end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	if not ok or type(plate) ~= "table" or plate:IsForbidden() then return end
	local frame = plate.UnitFrame
	if frame and not frame:IsForbidden() and frame.unit == unit then return frame end
end

local function Added(frame, unit)
	frameOf[unit] = frame
	for _, c in ipairs(consumers) do
		if c.Added and Ask(c) then
			local t0 = clock()
			c.Added(frame, unit)
			local spent = math.max(0, clock() - t0)
			c.frameAdded = (c.frameAdded or 0) + spent
			c.sumAdded, c.nAdded = (c.sumAdded or 0) + spent, (c.nAdded or 0) + 1
		end
	end
end

local function Removed(frame, unit)
	for _, c in ipairs(consumers) do
		if c.Removed and Ask(c) then
			local t0 = clock()
			c.Removed(frame, unit)
			local spent = math.max(0, clock() - t0)
			c.frameRemoved = (c.frameRemoved or 0) + spent
			c.sumRemoved, c.nRemoved = (c.sumRemoved or 0) + spent, (c.nRemoved or 0) + 1
		end
	end
end

-- The plates that were not ready last frame: each handed out once Blizzard has set it up, asked again for up to
-- MAX_WAIT frames (one timer per frame for all of them), then dropped.
local MAX_WAIT = 5
local function FlushPending()
	flushQueued = false
	local again = false
	for unit, waited in pairs(pending) do
		local frame = listening and Lookup(unit)
		if frame then
			pending[unit] = nil
			Roll()
			local started = clock()
			Added(frame, unit)
			Spent(started)
		elseif listening and waited < MAX_WAIT then
			pending[unit] = waited + 1
			again = true
		else
			pending[unit] = nil
		end
	end
	if again and not flushQueued then
		flushQueued = true
		C_Timer.After(0, FlushPending)
	end
end
B.FlushPending = FlushPending -- docs/harness/platebus.lua counts the timers queued

events:SetScript("OnEvent", function(_, event, unit)
	if type(unit) ~= "string" or issecret(unit) then return end
	Roll()
	local started = clock()
	if event == "NAME_PLATE_UNIT_ADDED" then
		pending[unit] = nil
		local frame = Lookup(unit)
		if frame then
			Added(frame, unit)
			Spent(started)
			return
		end
		pending[unit] = 1
		if not flushQueued then
			flushQueued = true
			C_Timer.After(0, FlushPending)
		end
		return
	end
	-- NAME_PLATE_UNIT_REMOVED
	pending[unit] = nil
	local frame = frameOf[unit]
	frameOf[unit] = nil
	if frame and frame:IsForbidden() then frame = nil end
	Removed(frame, unit)
	Spent(started)
end)

-- The plates already on screen when the bus starts listening: their frames, so their removal reaches the consumers
-- (each consumer's Refresh has styled them already).
local function Seed()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		if type(plate) == "table" and not plate:IsForbidden() then
			local frame = plate.UnitFrame
			local unit = frame and not frame:IsForbidden() and frame.unit
			if type(unit) == "string" and not issecret(unit) then frameOf[unit] = frame end
		end
	end
end

function B.Add(name, def)
	def.name = name
	def.order = def.order or 100
	if def.Added then def.Added = ns.Guard(name)(def.Added) end
	if def.Removed then def.Removed = ns.Guard(name)(def.Removed) end
	for index, c in ipairs(consumers) do
		if c.name == name then table.remove(consumers, index) break end
	end
	local at = #consumers + 1
	for index, c in ipairs(consumers) do
		if def.order < c.order then at = index break end
	end
	table.insert(consumers, at, def)
end

function B.Update()
	for _, c in ipairs(consumers) do c.askedAt = nil end -- every consumer is asked afresh
	local want = false
	for _, c in ipairs(consumers) do
		if not c.rider and Ask(c) then want = true break end
	end
	if want == listening then return end
	listening = want
	if want then
		pcall(events.RegisterEvent, events, "NAME_PLATE_UNIT_ADDED")
		pcall(events.RegisterEvent, events, "NAME_PLATE_UNIT_REMOVED")
		Seed()
	else
		events:UnregisterEvent("NAME_PLATE_UNIT_ADDED")
		events:UnregisterEvent("NAME_PLATE_UNIT_REMOVED")
		wipe(frameOf)
		wipe(pending)
	end
	for _, fn in ipairs(watchers) do Guard(fn)(want) end
end

function B.FrameOf(unit)
	return frameOf[unit]
end

function B.Listening()
	return listening
end

function B.Watch(fn)
	watchers[#watchers + 1] = fn
end

-- For docs/harness/platebus.lua: the event frame, and the consumers in call order (their Added/Removed are the
-- guarded functions the bus calls; a test may wrap them).
function B.Frame() return events end
function B.Consumers() return consumers end

-- Read-only, for SpookieProbe's PlateTrace (saved at logout): what plates cost - the worst frame since /reload and
-- each consumer's share of it - so a stutter when many plates come at once is pinned to one consumer from game data.
function SpookieUI_PlateCost()
	return B.Cost(), B.ConsumerCost()
end

-- Read-only, for SpookieProbe's BetaCheck (saved at logout): the friendly light sets' aura slots (entry 12 of
-- docs/audit/2026-10-18-workarounds.md, settled 0.94.2: the slotsBroken fallback is gone, the count stays as a health
-- line), and whether the engine took the plate aura text binding and the seconds formatter (entry 14, still open).
-- Also Share all's pushes this session (DungeonShare.lua Share.Facts: from the click / from timers, and how many of each
-- were heard): index 0 at login ruled out protection, these say whether a push from a timer reaches the party. And the
-- swing timer's first-shot recorder (swing, 0.94.3).
function SpookieUI_ProbeFacts()
	local facts = {}
	local friendly, auras = ns.PlateFriendly, ns.PlateAuras
	if friendly and friendly.StrangerSlots then
		local ok, slots, failed, lastError = pcall(friendly.StrangerSlots)
		if ok then facts.strangerSlots, facts.strangerFailed, facts.strangerError = slots, failed, lastError and tostring(lastError) end
	end
	if auras then facts.binding, facts.formatter = auras.bindingState or "not handed yet", auras.formatterState or "not refused" end
	local share = ns.DungeonShare
	if share and share.Facts then
		local ok, pushes = pcall(share.Facts)
		if ok then facts.share = pushes end
	end
	-- Auto Shot's first shot (0.94.3, Combat/SwingTimer.lua Shot.facts): this session's attempts, and the seconds from
	-- each SENT to its shot or its fail - the real aim time on Forever, to tune Stand still for (0.7 by default).
	local swing = ns.SwingTimer
	if swing and swing.Facts then
		local ok, attempts = pcall(swing.Facts)
		if ok then facts.swing = attempts end
	end
	-- Show the quest you track (0.99.366, QoL/QuestFocus.lua): the last 20 picks and what came of each
	local focus = ns.QuestFocus
	if focus and focus.Facts then
		local ok, picks = pcall(focus.Facts)
		if ok then facts.questFocus = picks end
	end
	-- Find anything (0.99.513, Guide/FindWorld.lua): this session's searches, what is on the map, the markers drawn a zone
	local find = ns.FindWorld
	if find and find.Facts then
		local ok, seen = pcall(find.Facts)
		if ok then facts.find = seen end
	end
	return facts
end
