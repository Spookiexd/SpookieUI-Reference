-- Guide > Map and arrow: the one redraw driver for every minimap layer of ours (RaresMinimap.lua, LibraryBooks.lua with
-- the Sleeping Bag pin, MapExtras.lua, RouteLine.lua). One OnUpdate on one frame, one set of moving events, for all
-- of them (plan 2026-10-12 Task 26, audit I2: until then four drivers of their own, out of step, each with its own
-- moving events, and the rares a 2-second look of their own standing still).
--   Walking: between PLAYER_STARTED_MOVING and _STOPPED_MOVING (or _TURNING with Rotate Minimap on) every layer that
--     has something to draw (its walk()) redraws every `every` seconds (10 a second by default); where you stop, each
--     one that redrew once more. At rest nothing runs.
--   Carried (0.80.2, in game: "when I fly, the icons on the minimap don't follow - they lie still"): a taxi and a boat
--     move you without a moving event.
--     Taxi: PLAYER_CONTROL_LOST, then UnitOnTaxi("player") (asked again a moment later: the flag may lag the event; a
--       /reload in the air asks at PLAYER_ENTERING_WORLD). It ends on PLAYER_CONTROL_GAINED, or at the first tick that
--       finds UnitOnTaxi false (a missed event).
--     Boat or zeppelin: no event at all. Standing still within DOCK_RANGE yards of a boat's or a zeppelin's end
--       (Data/Transport.lua) a 1-second look compares your place; a change without a moving event in between means
--       you are carried. Carried ends after STILL_FOR seconds in one place (the dock at the other end). A loading
--       screen on the way keeps it.
--     Away from a dock (report 20261118-170610, the user on the Orgrimmar - Undercity zeppelin: "..."; the rare's pin stood where the last redraw put it while the zeppelin flew on over Tirisfal): where
--       you stop walking, after a loading screen and on a new zone, one look a second later (a glance, no ticker) -
--       a zeppelin's loading screen or a walk on its deck put you mid-air, far from both docks, where the dock look
--       never ran. A place that cannot be read (a loading screen, a map not loaded yet) is not standing still: it
--       does not end a ride for BLIND_FOR seconds.
--     While carried: RATE seconds between ticks (5 a second - the pins pass smoothly at half a walk's cost), each tick
--     calls every layer with shared = true (the view read once in the frame: RaresMinimap.lua FrameView). When it
--     ends: each layer once more with ended = true (the pins where you landed).
-- The facing is read by each redraw, so a turning minimap (Rotate Minimap) turns with the flight too.
-- Off is free: the driver's events are registered only while some minimap layer is on (each layer's on(), asked again
-- by T.Refresh from the layer's own refresh); with none on nothing listens, looks or ticks.

local _, ns = ...

local T = {}
ns.MinimapTick = T

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("minimap on flights")

local RATE = 0.2       -- seconds between redraws while carried
local WALK = 0.1       -- a layer's default seconds between redraws while you walk or turn
local WATCH = 1        -- seconds between looks at your place while standing near a dock
local STILL_FOR = 3    -- seconds in one place that end a boat ride
local DOCK_RANGE = 150 -- yards from a boat's or a zeppelin's end where a ride may start
local EPSILON = 0.5    -- yards: less is no change
local BLIND_FOR = 30   -- seconds a ride goes on with no place to read (a loading screen is about 10)
local BLIND_LOOKS = 5  -- looks the dock look waits for a place it can read

local layers = {} -- { fn, on, walk, every, clock, walked }
local driver = CreateFrame("Frame") -- file scope: its CPU is billed to SpookieUI (rulebook 10.3)
local events = CreateFrame("Frame")
local taxi, carried, moving, turning, movedSince = false, false, false, false, false
local ride = false -- the carried ticks run
local armed = false -- the events are registered (some layer is on)
local watcher -- the 1-second look near a dock
local last = {} -- the place at the last look: continent, north, west, the time it was last different (at), since when
-- no place could be read on a ride (blind)
local blindLooks = 0 -- the 1-second look's looks without two places to compare
local ticks, walks = 0, 0 -- docs/harness

-- A layer: fn(shared, ended, carriedTick) - shared: a tick (read the frame's view); ended: the ride or the walk is
-- over, one redraw where you are; carriedTick: the tick of a ride (else of a walk). opts (all optional):
--   on()    the layer's switches on: the driver listens while any layer's is;
--   walk()  something to redraw while you walk or turn (on, out of instances, a target...): the walking ticks;
--   every   seconds between its walking redraws (WALK).
-- A listener checks its own layer and returns at once when it has nothing to do. Returns the layer (T.Walking).
function T.Listen(fn, opts)
	opts = opts or {}
	local layer = { fn = Guard(fn), on = opts.on, walk = opts.walk, every = opts.every or WALK, clock = 0, walked = false }
	layers[#layers + 1] = layer
	return layer
end

local function OnTaxi()
	local on = UnitOnTaxi and UnitOnTaxi("player")
	return not issecretvalue(on) and on == true
end

-- Turning moves the pins only when the minimap turns with you (Blizzard's "Rotate Minimap", CVar rotateMinimap).
local function Rotating()
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	local ok, value = pcall(get, "rotateMinimap")
	if not ok or issecretvalue(value) or tostring(value) ~= "1" then return false end
	local api = C_Minimap and C_Minimap.IsRotateMinimapIgnored
	if api then
		local okIgnored, ignored = pcall(api)
		if okIgnored and not issecretvalue(ignored) and ignored == true then return false end
	end
	return true
end

local function Position()
	local Nav = ns.Nav
	if not (Nav and Nav.PlayerWorldPosition) then return end
	local c, north, west = Nav.PlayerWorldPosition()
	if issecretvalue(c) or issecretvalue(north) or issecretvalue(west) or type(north) ~= "number" or type(west) ~= "number" then return end
	return c, north, west
end

-- Whether the place changed since the last look (and the look remembered); then whether there were two places to
-- compare (false: no place now, or none read before it - nothing is known about standing still).
local function Moved()
	local c, north, west = Position()
	if not c then return false, false end
	local compared = last.c ~= nil
	local changed = compared and (last.c ~= c or math.abs(last.north - north) > EPSILON or math.abs(last.west - west) > EPSILON)
	last.c, last.north, last.west = c, north, west
	if changed or not last.at then last.at = GetTime() end
	return changed, compared
end

local function NearDock()
	local c, north, west = Position()
	if not c then return false end
	for _, link in ipairs(ns.Data and ns.Data.Transport or {}) do
		if link.kind == "boat" or link.kind == "zeppelin" then
			for _, dock in ipairs({ link.a, link.b }) do
				if dock and dock.c == c then
					local dn, dw = dock.x - north, dock.y - west
					if dn * dn + dw * dw <= DOCK_RANGE * DOCK_RANGE then return true end
				end
			end
		end
	end
	return false
end

local function Running() return driver:GetScript("OnUpdate") ~= nil end

local function Notify(shared, ended)
	for i = 1, #layers do layers[i].fn(shared, ended, true) end
end

local function Wants(layer) return layer.walk ~= nil and layer.walk() == true end

-- Walking ends (you stopped, or nothing is left to draw): each layer that redrew once more, where you are.
local function EndWalk()
	for i = 1, #layers do
		local layer = layers[i]
		if layer.walked then
			layer.walked = false
			layer.fn(false, true, false)
		end
	end
end

local Update -- below

-- The OnUpdate on or off as the state asks: a ride, or a walk with some layer wanting it.
local function Drive()
	local walking = false
	if not ride and (moving or turning) then
		for i = 1, #layers do if Wants(layers[i]) then walking = true break end end
	end
	if (ride or walking) and not Running() then
		driver.clock = RATE -- a ride's first redraw at once
		if walking then
			-- Each walking layer's first redraw at once; where you stop it redraws once more even if no frame ran.
			for i = 1, #layers do
				local layer = layers[i]
				if Wants(layer) then layer.clock, layer.walked = layer.every, true end
			end
		end
		driver:SetScript("OnUpdate", Update)
	elseif not (ride or walking) and Running() then
		driver:SetScript("OnUpdate", nil)
		EndWalk()
	end
end

local function StopWatch()
	if watcher then watcher:Cancel() watcher = nil end
end

local Watch -- below

local function Start()
	if ride then return end
	-- A walk going on gives way to the ride (its layers' last redraw first).
	if Running() then driver:SetScript("OnUpdate", nil) EndWalk() end
	ride = true
	Drive()
end

-- The ride is over: no more ride ticks, one redraw where you are; standing at a dock the look goes on.
local function Stop()
	if not ride then return end
	ride = false
	driver:SetScript("OnUpdate", nil)
	Notify(false, true)
	if not moving and NearDock() then Watch() end
	Drive()
end

local function WalkTick(elapsed)
	local any = false
	for i = 1, #layers do
		local layer = layers[i]
		if Wants(layer) then
			any = true
			layer.walked = true
			layer.clock = layer.clock + elapsed
			if layer.clock >= layer.every then
				layer.clock = 0
				layer.fn(true, false, false)
			end
		else
			layer.walked = false
		end
	end
	if any then walks = walks + 1 else Drive() end
end

local function Tick(self, elapsed)
	elapsed = elapsed or 0
	if not ride then
		if moving or turning then WalkTick(elapsed) else Drive() end
		return
	end
	self.clock = (self.clock or 0) + elapsed
	if self.clock < RATE then return end
	self.clock = 0
	if taxi and not OnTaxi() then taxi = false end -- landed without the event
	if carried then
		local changed, compared = Moved()
		local now = GetTime()
		if changed or moving or movedSince then
			movedSince, last.at, last.blind = false, now, nil
		elseif not compared then
			-- No place to compare (a loading screen on the way, the first read after it): not standing still, for a while.
			last.blind = last.blind or now
			if now - last.blind < BLIND_FOR then last.at = now end
		else
			last.blind = nil
		end
		if now - (last.at or 0) >= STILL_FOR then carried = false end
	end
	if not (taxi or carried) then Stop() return end
	ticks = ticks + 1
	Notify(true, false)
end
Update = Guard(Tick)

-- The 1-second look (Watch): a changed place without a moving event between looks is a boat or a zeppelin.
local function Look()
	if taxi or carried then StopWatch() return end
	local changed, compared = Moved()
	if moving or movedSince then movedSince = false return end
	if changed then
		carried = true
		last.at, last.blind = GetTime(), nil
		StopWatch()
		Start()
	elseif not compared then
		-- no two places (no place to read now): the dock look tries a few more times
		blindLooks = blindLooks + 1
		if blindLooks >= BLIND_LOOKS then StopWatch() end
	elseif not NearDock() then
		StopWatch() -- standing still away from a dock
	end
end
local GuardedLook = Guard(Look)

-- The dock look: once a second while you stand within DOCK_RANGE of a boat's or a zeppelin's end.
function Watch()
	if watcher or taxi or carried or not armed then return end
	last.c, last.at, movedSince, blindLooks = nil, nil, false, 0
	Moved()
	watcher = C_Timer.NewTicker(WATCH, GuardedLook)
end

-- Away from a dock: one look WATCH seconds later (a glance; no ticker), cancelled by a walk or a newer glance. Asked
-- where you stop walking, after a loading screen and on a new zone (report 20261118-170610: a zeppelin's loading screen
-- or a walk on its deck puts you mid-air, far from both towers, where the dock look never ran). Nothing to glance at
-- while no place can be read (the zone change after the loading screen asks again).
local glance = 0 -- the glance asked for last; a newer one or a walk calls it off
local function Glanced(token)
	if token ~= glance or watcher or not armed then return end
	Look()
end
local GuardedGlanced = Guard(Glanced)
local function Glance()
	if watcher or taxi or carried or not armed or not Position() then return end
	last.c, last.at, movedSince, blindLooks = nil, nil, false, 0
	Moved()
	glance = glance + 1
	local token = glance
	C_Timer.After(WATCH, function() GuardedGlanced(token) end)
end

-- Standing still somewhere new (you stopped walking, a loading screen, a new zone): the dock look or a glance.
local function LookHere()
	if taxi or carried then return end
	if NearDock() then Watch() else Glance() end
end

local function CheckTaxi()
	if not armed then return end
	local on = OnTaxi()
	if on == taxi then return end
	taxi = on
	if on then
		StopWatch()
		Start()
	elseif not carried then
		Stop()
	end
end
local GuardedCheckTaxi = Guard(CheckTaxi)

local EVENTS = { "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING",
	"PLAYER_STARTED_TURNING", "PLAYER_STOPPED_TURNING", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" then
		CheckTaxi()
		-- UnitOnTaxi may follow the event a moment later
		C_Timer.After(0.3, GuardedCheckTaxi)
		C_Timer.After(1, GuardedCheckTaxi)
	elseif event == "PLAYER_STARTED_MOVING" then
		moving, movedSince = true, true
		StopWatch() -- walking moves you: the dock look (or the glance) starts again where you stop
		glance = glance + 1
		Drive()
	elseif event == "PLAYER_STOPPED_MOVING" then
		moving = false
		Drive()
		LookHere()
	elseif event == "ZONE_CHANGED_NEW_AREA" then
		if not moving then LookHere() end
	elseif event == "PLAYER_STARTED_TURNING" then
		turning = Rotating()
		Drive()
	elseif event == "PLAYER_STOPPED_TURNING" then
		turning = false
		Drive()
	else -- a loading screen: a flight goes on after a /reload; a boat ride keeps going over it; a turn ends
		moving = IsPlayerMoving and IsPlayerMoving() == true or false
		turning = false
		last.c, last.at = nil, nil
		if carried then Moved() last.at = GetTime() end
		CheckTaxi()
		Drive()
		if not moving then LookHere() end
	end
end))

-- A layer's switch or what it has to draw changed (its own refresh calls this): the events on while some layer is
-- on, everything stopped and forgotten with none; the walking ticks again as the layers now want them.
function T.Refresh()
	local on = false
	for i = 1, #layers do
		local layer = layers[i]
		if layer.on and layer.on() == true then on = true break end
	end
	if on ~= armed then
		armed = on
		events:UnregisterAllEvents()
		if on then
			for _, event in ipairs(EVENTS) do
				if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
			end
			moving, turning, movedSince = IsPlayerMoving and IsPlayerMoving() == true or false, false, false
			CheckTaxi() -- a layer turned on in the air
		else
			StopWatch()
			taxi, carried, moving, turning, movedSince, ride = false, false, false, false, false, false
			if Running() then driver:SetScript("OnUpdate", nil) end
			for i = 1, #layers do layers[i].walked = false end
			last = {}
		end
	end
	Drive()
end

-- Whether a layer's walking redraws run now (MapExtras' MinimapRunning, the harness).
function T.Walking(layer)
	return Running() and not ride and layer ~= nil and layer.walked == true
end

-- docs/harness/fixes0802.lua, guideidle.lua
function T.StateForTest()
	return { running = Running(), taxi = taxi, carried = carried, watching = watcher ~= nil, ticks = ticks, walks = walks,
		driver = driver, events = events, listeners = #layers, armed = armed, ride = ride, moving = moving,
		RATE = RATE, WATCH = WATCH, STILL_FOR = STILL_FOR, WALK = WALK, BLIND_FOR = BLIND_FOR, BLIND_LOOKS = BLIND_LOOKS }
end
T.LookForTest = Look
