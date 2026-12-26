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
-- The glide (2026-12-21, the user's video Wow_EDa5QesUHO.mp4: "..." - measured, a pin
--   stood still 2-3 frames and jumped 2-3 px, every third frame at 30 fps = these 10 redraws a second): between
--   redraws each layer's frame is moved, every frame, by how far you went since its pins were drawn (T.Anchor, which
--   every layer calls with the view it drew from). One move per layer and frame, no pin touched: the pins slide with
--   the map; the redraws (what is in reach, the rim) keep their pace. With Rotate Minimap the move turns as the pins
--   did, and turning redraws every frame (a turn cannot be slid). A pin held at the rim (pin.edge, its place in pin.x,
--   pin.y: rares, books) is moved back as far, so it stays on the rim. The route line is not slid: it starts at you.
--   (Review 2026-12-21: sliding it moved its start off your arrow.)
-- The facing is read by each redraw, so a turning minimap (Rotate Minimap) turns with the flight too.
-- In a battleground, dungeon or arena it rests (2026-12-16): every layer's walk() already said no there (all they draw is
--   out in the world), so nothing was drawn, but each start and stop of a walk still asked all six and looked for a dock.
--   Inside, only the loading screen out is listened for; after it everything starts as after any loading screen.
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
local resting = false -- inside an instance: only the loading screen is listened for
local watcher -- the 1-second look near a dock
local last = {} -- the place at the last look: continent, north, west, the time it was last different (at), since when
-- no place could be read on a ride (blind)
local blindLooks = 0 -- the 1-second look's looks without two places to compare
local ticks, walks = 0, 0 -- docs/harness
local glides = 0 -- frames the layers were slid (docs/harness, /spookie probe minimap)
local anchored = {} -- [layer frame] = the view its pins were drawn from: continent, north, west, yards to units, turn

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

-- A layer's frame over the minimap, moved by dx, dy (its size stays the minimap's).
local function Slide(frame, dx, dy)
	if frame.spookieGlideX == dx and frame.spookieGlideY == dy then return end
	frame.spookieGlideX, frame.spookieGlideY = dx, dy
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", Minimap, "TOPLEFT", dx, dy)
	frame:SetPoint("BOTTOMRIGHT", Minimap, "BOTTOMRIGHT", dx, dy)
end

-- A layer drew its pins from this view: its frame back over the minimap, the view kept for the glide.
function T.Anchor(frame, v, pins)
	if not (frame and v) then return end
	local a = anchored[frame]
	if not a then a = {} anchored[frame] = a end
	a.c, a.north, a.west, a.upy, a.rotate, a.cos, a.sin = v.continent, v.north, v.west, v.unitsPerYard, v.rotate, v.cos, v.sin
	a.pins = pins -- (the layer's own pin list: the rim pins' and the readout's, /spookie minimapcheck)
	-- Each pin's art off the whole-pixel grid (once a pin): the minimap's ground slides between pixels, and art held to
	-- whole pixels steps a pixel at a time beside it - the vibration the user still saw after the glide (2026-12-22).
	for _, pin in ipairs(pins or {}) do
		if not pin.spookieSmooth then
			pin.spookieSmooth = true
			for _, region in ipairs({ pin:GetRegions() }) do
				if region.SetSnapToPixelGrid then pcall(region.SetSnapToPixelGrid, region, false) end
				if region.SetTexelSnappingBias then pcall(region.SetTexelSnappingBias, region, 0) end
			end
		end
	end
	-- (a rim pin moved back by the glide: its layer is redrawing it now, from its own pin.x, pin.y)
	for _, pin in ipairs(pins or {}) do
		if pin.spookieRimX then pin.x, pin.y, pin.spookieRimX, pin.spookieRimY = nil, nil, nil, nil end
	end
	Slide(frame, 0, 0)
end

-- Every frame while you move or are carried: each shown layer slid by how far you went since it was drawn. The pins'
-- own math (RaresMinimap.lua Project): a point's x is (your west - its west) yards, y (its north - your north), turned
-- with the facing; so moving by (dn, dw) moves every pin by (dw, -dn), turned the same way.
local function Glide()
	local Nav = ns.Nav
	local c, north, west
	if Nav and Nav.PlayerWorldPosition then c, north, west = Nav.PlayerWorldPosition() end
	if issecretvalue(c) or issecretvalue(north) or issecretvalue(west) or type(north) ~= "number" or type(west) ~= "number" then c = nil end
	glides = glides + 1
	for frame, a in pairs(anchored) do
		if frame:IsShown() then
			if c and c == a.c and a.upy then
				local dx, dy = (west - a.west) * a.upy, (a.north - north) * a.upy
				if a.rotate then dx, dy = dx * a.cos + dy * a.sin, dy * a.cos - dx * a.sin end
				Slide(frame, dx, dy)
				-- pins at the rim stay on it: moved back as far as their layer went
				for _, pin in ipairs(a.pins or {}) do
					if pin.edge and pin:IsShown() then
						local bx, by = pin.spookieRimX or pin.x, pin.spookieRimY or pin.y
						if type(bx) == "number" and type(by) == "number" then
							-- (the layer's own pin.x cleared: its next placing anchors afresh, not "unchanged")
							pin.spookieRimX, pin.spookieRimY, pin.x, pin.y = bx, by, nil, nil
							pin:ClearAllPoints()
							pin:SetPoint("CENTER", frame, "CENTER", bx - dx, by - dy)
						end
					end
				end
			else
				Slide(frame, 0, 0)
			end
		end
	end
end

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
			-- (turning with Rotate Minimap: every frame - the glide cannot turn the pins)
			if layer.clock >= (turning and 0 or layer.every) then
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
	if next(anchored) then Glide() end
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

local function InInstance()
	local inside = IsInInstance and IsInInstance()
	if issecretvalue(inside) then return true end
	return inside and true or false
end

-- Everything stopped and forgotten (no layer on, or an instance).
local function Forget()
	StopWatch()
	glance = glance + 1
	taxi, carried, moving, turning, movedSince, ride = false, false, false, false, false, false
	if Running() then driver:SetScript("OnUpdate", nil) end
	for i = 1, #layers do layers[i].walked = false end
	last = {}
end

-- The events as the state asks: none with no layer on, the loading screen alone inside an instance, else all.
local function Arm()
	events:UnregisterAllEvents()
	if not armed then return end
	for _, event in ipairs(EVENTS) do
		if (not resting or event == "PLAYER_ENTERING_WORLD") and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_ENTERING_WORLD" and InInstance() ~= resting then
		resting = not resting
		if resting then Forget() end
		Arm()
	end
	if resting then return end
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
		resting = InInstance()
		Arm()
		if on and not resting then
			moving, turning, movedSince = IsPlayerMoving and IsPlayerMoving() == true or false, false, false
			CheckTaxi() -- a layer turned on in the air
		else
			Forget()
		end
	end
	if not resting then Drive() end
end

-- Whether a layer's walking redraws run now (MapExtras' MinimapRunning, the harness).
function T.Walking(layer)
	return Running() and not ride and layer ~= nil and layer.walked == true
end

-- docs/harness/fixes0802.lua, guideidle.lua
function T.StateForTest()
	return { running = Running(), taxi = taxi, carried = carried, watching = watcher ~= nil, ticks = ticks, walks = walks, glides = glides, anchored = anchored,
		driver = driver, events = events, listeners = #layers, armed = armed, ride = ride, moving = moving, resting = resting,
		RATE = RATE, WATCH = WATCH, STILL_FOR = STILL_FOR, WALK = WALK, BLIND_FOR = BLIND_FOR, BLIND_LOOKS = BLIND_LOOKS }
end
T.LookForTest = Look
-- /spookie minimapcheck (2026-12-21): a line under the minimap with the yards to the nearest quest giver and mailbox
-- pin of ours, and the minimap's radius - the ruler for where the game's own icons of those kinds appear (they are not
-- readable by an addon; the user walks away until the game's icon goes and reads the yards). Read from our own pins:
-- each one's place on its layer plus the layer's glide, in yards through the layer's scale.
local readout
-- While the check shows, our quest giver and mailbox pins are hidden (alpha 0, still placed and counted): every "!" and
-- mailbox left on the minimap is the game's own, so the user sees which one goes (the user 2026-12-21: two "!" side by
-- side, "you don't know which one it is").
local function Measured(a)
	for _, pin in ipairs(a.pins or {}) do
		if (pin.spot and pin.spot.kind == "mail") or (pin.data and pin.data.offers) then return true end
	end
	return false
end
local function HideOurs(hide)
	for frame, a in pairs(anchored) do
		if hide and Measured(a) then frame:SetAlpha(0) frame.spookieCheckHidden = true
		elseif not hide and frame.spookieCheckHidden then frame:SetAlpha(1) frame.spookieCheckHidden = nil end
	end
end
local function Nearest()
	local best = {}
	for frame, a in pairs(anchored) do
		if frame:IsShown() and a.upy and a.upy > 0 then
			local fx, fy = frame.spookieGlideX or 0, frame.spookieGlideY or 0
			for _, pin in ipairs(a.pins or {}) do
				local kind = pin:IsShown() and (pin.spot and pin.spot.kind == "mail" and "mailbox" or (pin.data and pin.data.offers and "quest giver")) or nil
				if kind then
					local _, _, _, x, y = pin:GetPoint(1)
					if type(x) == "number" and type(y) == "number" then
						local yards = math.sqrt((x + fx) ^ 2 + (y + fy) ^ 2) / a.upy
						if not best[kind] or yards < best[kind] then best[kind] = yards end
					end
				end
			end
		end
	end
	return best
end
local function ReadoutText()
	local best = Nearest()
	local MM = ns.RaresMinimap
	local v = MM and MM.View and MM.View()
	local parts = {}
	for _, kind in ipairs({ "quest giver", "mailbox" }) do
		parts[#parts + 1] = kind .. " " .. (best[kind] and math.floor(best[kind] + 0.5) .. " yd" or "-")
	end
	local zoom = Minimap.GetZoom and Minimap:GetZoom()
	parts[#parts + 1] = "minimap radius " .. (v and math.floor(v.yards + 0.5) .. " yd" or "?") .. " (zoom " .. tostring(zoom) .. ")"
	return "Ours hidden. Nearest of ours: " .. table.concat(parts, " | ")
end
function T.Readout()
	if not readout then
		readout = CreateFrame("Frame", nil, UIParent)
		readout:SetSize(460, 32)
		readout:SetPoint("TOPRIGHT", Minimap, "BOTTOMRIGHT", 0, -28)
		readout.text = readout:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		readout.text:SetAllPoints()
		readout.text:SetJustifyH("RIGHT")
		readout.clock = 0
		readout:SetScript("OnUpdate", Guard(function(self, elapsed)
			self.clock = self.clock + elapsed
			if self.clock < 0.1 then return end
			self.clock = 0
			HideOurs(true)
			self.text:SetText(ReadoutText())
		end))
		readout:Hide()
	end
	readout:SetShown(not readout:IsShown())
	HideOurs(readout:IsShown())
	if readout:IsShown() then readout.text:SetText(ReadoutText()) end
	return readout:IsShown()
end
ns.Slash.Register("minimapcheck", function()
	local on = Guard(T.Readout)()
	ns.Print(on and "Minimap check on: SpookieUI's quest giver and mailbox icons are hidden, so every one you see is the game's. The line under the minimap gives the yards to ours. Walk away from one until the game's icon goes, and note the yards. /spookie minimapcheck again turns it off."
		or "Minimap check off.")
end, "yards to our nearest quest giver and mailbox on the minimap (to measure where the game's icons show)")

-- docs/harness/minimapglide.lua
T.GlideForTest = Glide
T.ReadoutTextForTest = ReadoutText
function T.ForgetForTest(frame) anchored[frame] = nil end
