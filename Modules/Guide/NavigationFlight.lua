-- The flight bar of Map and arrow (split out of Navigation.lua 2026-10-19, behaviour unchanged: that chunk was at
-- Lua's 200 locals). Loaded right after NavigationMap.lua. Navigation.lua's state comes from ns.NavKit: Kit.DB(), Kit.Target(),
-- Kit.Route() and Kit.Arrow() are read each time (they change while playing); Navigation.lua's Refresh calls
-- Kit.FlightRefresh and Kit.StyleFlightBar (below) where its own code for them used to be.

local _, ns = ...

local Style = ns.Style
local Nav = ns.Nav
local Kit = ns.NavKit
local Guard = ns.Guard("navigation")

--------------------------------------------------------------------------------
-- Flight bar: time to arrival on a flight path, under the arrow
--
-- The look (0.99.371; the user 2026-12-04, from two mocks built in the UI simulator, docs/mockups/flight-bar-2026-12-04):
-- Blizzard's own timer bar - the breath and fatigue bar's art and numbers (Blizzard_MirrorTimer/Mainline/MirrorTimer.xml:
-- a StatusBar 13 high filled with ui-castingbar-filling-standard, ui-castingbar-background 1 around it,
-- ui-castingbar-frame 2 around it) - with the destination on the left and the time on the right, each once:
--   * Text position "Over the bar" (flightTextPlace "under", the default; the saved value keeps its old name): the two
--     texts on a line over the bar, their outer edges on the frame's edges.
--   * "On a plate" (flightTextPlace "inside"): Blizzard's text box (ui-castingbar-textbox) under the bar, as wide as
--     the frame, a row of the font's size + 10 (20 at least) with the texts centred in it, 6 in from the edges; the
--     name in the game's gold.
--   * Text "X  0:44" (flightText "full"; a saved "short" becomes it) or "0:44" ("time": no name).
--   * Bar width is the least width: a name and a time that need more widen the bar for that flight - never "...",
--     never one text over the other. The font, size and outline are the flight bar's own settings.
--   * A route no source times has no time: an empty bar, the name and a muted "first flight".
--   * The arrow's own title and distance lines stay empty for the flight's own target (Navigation.lua ShowLeg,
--     ShowDistance): the bar names it.
--
-- The client has no flight time (live functions: TakeTaxiNode, GetTaxiMapID, UnitOnTaxi, C_TaxiMap; nothing with a
-- duration), so it is done the way InFlight does it: the route is caught in a post-hook on TakeTaxiNode
-- (C_TaxiMap.GetAllTaxiNodes: the node in state Current is where you are, the one with that slotIndex where you
-- go), the flight is timed from PLAYER_CONTROL_LOST to PLAYER_CONTROL_GAINED, and the time is kept per route in
-- the settings (flights["from > to"]). A route flown before counts down its known time; the first flight of a
-- route shows how much of the straight line is behind you and the arrow's own closing-rate estimate. With no
-- target of your own the arrow points at the landing flight master meanwhile and goes away on arrival.
--
-- Where a route's time comes from, first hit wins: your own flight (settings), the times measured on Forever
-- (Data/Flights.lua FlightsForever, a table per side, imported from a SavedVariables file or a report by
-- data-sources/import-flights.js), then
-- InFlight's Classic table (shown with "~"; since 0.99.374 it also holds every direct route InFlight lacks, timed
-- from the client's own taxi paths), then, for a flight over several stops, the sum of its hops (also "~"): the game
-- names the stops it will fly (Hops below), each hop is a direct route. Classic names are bare ("Crossroads") where Forever's taxi nodes may
-- carry the zone ("The Crossroads, Northern Barrens"), so a miss on the exact key retries on loose names: the part
-- before the comma, without a leading "The", in lower case.
--------------------------------------------------------------------------------

local pendingFlight, flight
local muted = Style.colors.muted
local DIM = ns.Hex(muted)

local looseNames = {} -- name -> its loose form (asked for thousands of times while planning)
local function LooseName(name)
	local known = looseNames[name]
	if known then return known end
	local raw = name
	name = name:gsub(",.*$", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[Tt]he ", "")
	name = name:lower()
	looseNames[raw] = name
	return name
end

local function LooseKey(key)
	local from, to = key:match("^(.-) > (.+)$")
	if not from then return key:lower() end
	return LooseName(from) .. " > " .. LooseName(to)
end

-- The generated tables never change while playing, so their loose index is built once; your own times are looked
-- up without one (they grow during play and stay few).
local looseIndex = {}
local function RouteTime(times, key, cache)
	if not times then return nil end
	if times[key] then return times[key] end
	local loose = LooseKey(key)
	if not cache then
		for known, seconds in pairs(times) do
			if LooseKey(known) == loose then return seconds end
		end
		return nil
	end
	local index = looseIndex[times]
	if not index then
		index = {}
		for known, seconds in pairs(times) do index[LooseKey(known)] = seconds end
		looseIndex[times] = index
	end
	return index[loose]
end

-- Seconds of the flight between two taxi nodes by name ("Thunder Bluff", "Crossroads"), the same sources in the same
-- order as the flight bar: your own flights, Forever's measured times, then InFlight's Classic table. Returns seconds
-- and true when only the Classic estimate knows it; nil when no source does (Modules/Guide/Route.lua then estimates
-- from the distance).
-- Answers are kept per pair (the route planner asks for every pair of flight nodes on every plan; review 0.77.3: the
-- loose look-up over your own flights ran for every miss, ~240 ms a plan). Your own flights get a loose index of their
-- own, built when first asked and again after a flight is timed or the settings change (Nav.ForgetFlightTimes).
local flightMemo, ownIndex = {}, nil
local NONE = {}
Nav.flightGeneration = 0 -- grows when the times may have changed (Route.lua keeps its own per-pair costs until then)
local pairIndex -- loose from -> loose to -> { seconds, classic }: every source in one table (Nav.FlightPair)
function Nav.ForgetFlightTimes() flightMemo, ownIndex, pairIndex = {}, nil, nil Nav.flightGeneration = Nav.flightGeneration + 1 end
local function OwnTime(key)
	Nav.CleanFlightTimes()
	local own = Kit.DB() and Kit.DB().flights
	if type(own) ~= "table" then return nil end
	if own[key] then return own[key] end
	if not ownIndex then
		ownIndex = {}
		for known, seconds in pairs(own) do ownIndex[LooseKey(known)] = seconds end
	end
	return ownIndex[LooseKey(key)]
end
-- The same answer without building a string per question (the route planner asks for every pair of flight nodes): the
-- sources merged once into a table by loose names, the Classic table first, Forever's and your own over it.
local function AddPairs(times, classic)
	for key, seconds in pairs(times or {}) do
		local from, to = tostring(key):match("^(.-) > (.+)$")
		if from then
			local a, b = LooseName(from), LooseName(to)
			pairIndex[a] = pairIndex[a] or {}
			pairIndex[a][b] = { seconds, classic }
		end
	end
end
function Nav.FlightPair(from, to)
	if type(from) ~= "string" or type(to) ~= "string" then return nil end
	Nav.CleanFlightTimes()
	if not pairIndex then
		pairIndex = {}
		local faction = UnitFactionGroup and UnitFactionGroup("player")
		AddPairs(ns.Data.Flights and ns.Data.Flights[faction or ""], true)
		AddPairs(ns.Data.FlightsForever and ns.Data.FlightsForever[faction or ""], false)
		AddPairs(Kit.DB() and Kit.DB().flights, false)
	end
	local row = pairIndex[LooseName(from)]
	local hit = row and row[LooseName(to)]
	if hit then return hit[1], hit[2] end
	return nil
end

function Nav.FlightSeconds(from, to)
	if type(from) ~= "string" or type(to) ~= "string" then return nil end
	local key = from .. " > " .. to
	local memo = flightMemo[key]
	if memo then
		if memo == NONE then return nil end
		return memo[1], memo[2]
	end
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	local known = OwnTime(key) or RouteTime(ns.Data.FlightsForever and ns.Data.FlightsForever[faction or ""], key, true)
	local classic
	if not known then classic = RouteTime(ns.Data.Flights and ns.Data.Flights[faction or ""], key, true) end
	if known then flightMemo[key] = { known, false } return known, false end
	if classic then flightMemo[key] = { classic, true } return classic, true end
	flightMemo[key] = NONE
	return nil
end

-- "The Crossroads, Northern Barrens" -> "The Crossroads": the zone is on the map already.
local function ShortName(name)
	return (name:gsub(",.*$", ""))
end

local BAR_HEIGHT, TEXT_GAP, PLATE_PAD = 13, 12, 6

local function OnPlate() return Kit.DB().flightTextPlace == "inside" end

-- The bar as wide as its setting, or as the two texts need. It only grows within a flight: the time's width changes
-- with its digits, and a bar that breathes with them would be worse than a wide one.
local function FitFlightBar(bar)
	local nameWidth, timeWidth = bar.name:GetStringWidth() or 0, bar.time:GetStringWidth() or 0
	local need = nameWidth + timeWidth + (nameWidth > 0 and TEXT_GAP or 0) + (OnPlate() and 2 * PLATE_PAD or -2)
	local width = math.max(Kit.DB().flightWidth, math.ceil(need), bar.widest or 0)
	bar.widest = width
	if bar.shownWidth ~= width then
		bar.shownWidth = width
		bar.status:SetWidth(width)
		bar:SetWidth(width + 4)
	end
end

local function StyleFlightBar(bar)
	local db = Kit.DB()
	local size = db.flightFontSize
	for _, text in ipairs({ bar.name, bar.time }) do
		if db.flightOutline == "default" then
			Style.ApplyDefaultOutline(text, SystemFont_NamePlate, size, db.flightFont)
		else
			Style.SetFont(text, db.flightFont, size, Style.Flags(db.flightOutline))
			text:SetShadowColor(0, 0, 0, db.flightOutline == "none" and 1 or 0)
			text:SetShadowOffset(1, -1)
		end
		text:ClearAllPoints()
	end
	local plate = OnPlate()
	bar.status:ClearAllPoints()
	bar.plate:ClearAllPoints()
	bar.plate:SetShown(plate)
	if plate then
		local row = math.max(20, math.floor(size + 10))
		bar.status:SetPoint("TOP", bar, "TOP", 0, -2)
		bar.plate:SetPoint("TOPLEFT", bar.status, "TOPLEFT", -2, 0)
		bar.plate:SetPoint("BOTTOMRIGHT", bar.status, "BOTTOMRIGHT", 2, -(row + 2))
		bar.name:SetPoint("LEFT", bar.status, "BOTTOMLEFT", PLATE_PAD, -(2 + row / 2))
		bar.time:SetPoint("RIGHT", bar.status, "BOTTOMRIGHT", -PLATE_PAD, -(2 + row / 2))
		bar.name:SetTextColor(1, 0.82, 0)
		bar:SetHeight(2 + BAR_HEIGHT + 2 + row)
	else
		bar.status:SetPoint("BOTTOM", bar, "BOTTOM", 0, 2)
		bar.name:SetPoint("BOTTOMLEFT", bar.status, "TOPLEFT", -1, 6)
		bar.time:SetPoint("BOTTOMRIGHT", bar.status, "TOPRIGHT", 1, 6)
		bar.name:SetTextColor(1, 1, 1)
		bar:SetHeight(2 + BAR_HEIGHT + 6 + math.floor(size + 2))
	end
	bar.widest, bar.shownWidth = nil, nil
	FitFlightBar(bar)
end

-- The bar, made once, and placed: under the arrow's text while the arrow shows - under the "no hearthstone" box while
-- that shows, so the bar never covers it (2026-09-27); the box sits 34 left of centre, so the bar is shifted back.
-- With the arrow off or hidden (0.89.3: the flight bar has its own switch) it stands alone on the screen where the
-- arrow would be (ns.ArrowPoint). bar.below says what it hangs under now.
local function FlightBar()
	local bar = Kit.Arrow().flight
	if not bar then
		bar = CreateFrame("Frame", nil, Kit.Arrow())
		Kit.Arrow().flight = bar
		bar:SetSize(154, 36)
		local status = CreateFrame("StatusBar", nil, bar)
		status:SetHeight(BAR_HEIGHT)
		local fill = status:CreateTexture(nil, "ARTWORK")
		fill:SetAtlas("ui-castingbar-filling-standard")
		status:SetStatusBarTexture(fill)
		status:SetMinMaxValues(0, 1)
		status:SetValue(0)
		local back = status:CreateTexture(nil, "BACKGROUND")
		back:SetAtlas("ui-castingbar-background")
		back:SetPoint("TOPLEFT", -1, 1)
		back:SetPoint("BOTTOMRIGHT", 1, -1)
		bar.status = status
		bar.plate = bar:CreateTexture(nil, "BACKGROUND")
		bar.plate:SetAtlas("ui-castingbar-textbox")
		-- the frame and the texts on a frame of their own over the fill (a status bar's fill is drawn over its
		-- parent's regions)
		local over = CreateFrame("Frame", nil, bar)
		over:SetAllPoints(bar)
		over:SetFrameLevel(status:GetFrameLevel() + 1)
		local border = over:CreateTexture(nil, "OVERLAY")
		border:SetAtlas("ui-castingbar-frame")
		border:SetPoint("TOPLEFT", status, "TOPLEFT", -2, 2)
		border:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", 2, -2)
		bar.name = over:CreateFontString(nil, "OVERLAY", nil, 2)
		bar.time = over:CreateFontString(nil, "OVERLAY", nil, 2)
		for _, text in ipairs({ bar.name, bar.time }) do
			if SystemFont_NamePlate then text:SetFontObject(SystemFont_NamePlate) end -- "Default" outline = this font's halo
			text:SetTextColor(1, 1, 1)
			text:SetWordWrap(false)
		end
		StyleFlightBar(bar)
		bar:Hide()
		bar.place = FlightBar
	end
	local below = UIParent
	if Kit.DB().arrow and Kit.Arrow():IsShown() then below = Kit.Arrow().noHearth:IsShown() and Kit.Arrow().noHearth or Kit.Arrow().step end
	if bar.below ~= below then
		bar.below = below
		bar:SetParent(below == UIParent and UIParent or Kit.Arrow())
		bar:ClearAllPoints()
		if below == UIParent then
			local x, y = ns.ArrowPoint(Kit.DB())
			bar:SetPoint("TOP", UIParent, "TOPLEFT", x, y)
		else
			bar:SetPoint("TOP", below, "BOTTOM", below == Kit.Arrow().step and 0 or 34, -4)
		end
	end
	return bar
end
Nav.FlightBar = function() return Kit.Arrow() and Kit.Arrow().flight end -- docs/harness/splitmap.lua

local function Clock(seconds)
	seconds = math.max(0, math.floor(seconds + 0.5))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

-- What the bar expected against what the flight took, the last flights of the session (SpookieProbe copies it into a
-- report): how far off the estimates are is read there, not guessed.
local TRACE_MAX = 30
local function TraceFlight(entry)
	local trace = rawget(_G, "SpookieUIFlightTrace")
	if type(trace) ~= "table" then trace = {} rawset(_G, "SpookieUIFlightTrace", trace) end
	trace[#trace + 1] = entry
	if #trace > TRACE_MAX then table.remove(trace, 1) end
end

-- A kept time no flight can have flown (0.99.528; report 20261217-002747: "..." - his Summit of Eternity > Orgrimmar was kept at 38 s, the time to Tainted
-- Foothills, its first stop). A flight over several stops takes at least as long as the quickest chain of direct legs
-- (Data/TaxiNetwork.lua): a leg at the time it was flown in, else at FAST yards a second, the fastest any direct leg was
-- ever flown. Measured on his 153 kept times, 56 of them over stops: the eight that ended at a stop stand at 0.12 to
-- 0.89 of that, every other at 0.96 or more - SHARE lies between. (0.99.511 asked the game for the route's stops and
-- the Classic table for its time; a route to a place Classic did not have passed.) Your own times are gone through once
-- a session, at the first question for a flight's time; a time seen to arrive stays, and so does a direct leg's.
local FAST, SHARE = 53, 0.92
local function Legs(own)
	local net, side = ns.Data.TaxiNetwork, UnitFactionGroup and UnitFactionGroup("player")
	if not net or not (side == "Horde" or side == "Alliance") then return nil end
	local forever, flown = ns.Data.FlightsForever and ns.Data.FlightsForever[side], {}
	for key, seconds in pairs(own) do flown[LooseKey(key)] = seconds end
	local mine, names, out = side == "Horde" and "H" or "A", {}, {}
	for id, node in pairs(net.nodes) do
		if node[6] == mine or node[6] == "B" then
			names[id] = LooseName(node[1])
			out[names[id]] = out[names[id]] or {}
		end
	end
	for _, leg in ipairs(net.legs) do
		local from, to = names[leg[1]], names[leg[2]]
		if from and to then
			local key = from .. " > " .. to
			out[from][to] = flown[key] or RouteTime(forever, key, true) or leg[3] / FAST
		end
	end
	return out
end
-- Seconds of the quickest chain from a node to every node it reaches.
local function Quickest(legs, from)
	local best, done = { [from] = 0 }, {}
	while true do
		local node
		for name, seconds in pairs(best) do
			if not done[name] and (not node or seconds < best[node]) then node = name end
		end
		if not node then return best end
		done[node] = true
		for name, seconds in pairs(legs[node] or NONE) do
			if not best[name] or best[node] + seconds < best[name] then best[name] = best[node] + seconds end
		end
	end
end
-- The quickest a route can be when `seconds` is too short for it, else nil. chains: the answers of one round, kept.
local function TooShort(legs, chains, key, seconds)
	local from, to = LooseKey(key):match("^(.-) > (.+)$")
	if not (from and legs[from]) or legs[from][to] then return nil end
	chains[from] = chains[from] or Quickest(legs, from)
	local least = chains[from][to]
	return least and seconds < least * SHARE and least or nil
end
function Nav.FlightTooShort(key, seconds)
	local legs = Legs(Kit.DB() and Kit.DB().flights or NONE)
	return legs ~= nil and TooShort(legs, {}, key, seconds) ~= nil
end
local cleaned -- the settings table gone through
function Nav.CleanFlightTimes()
	local own = Kit.DB() and Kit.DB().flights
	if type(own) ~= "table" or own == cleaned then return end
	local legs = Legs(own)
	if not legs then return end
	cleaned = own
	local sure, chains, gone = Kit.DB().flightsSure, {}, {}
	for key, seconds in pairs(own) do
		if not (type(sure) == "table" and sure[key]) then
			local least = TooShort(legs, chains, key, seconds)
			if least then gone[key] = least end
		end
	end
	for key, least in pairs(gone) do
		TraceFlight({ key = key, dropped = own[key], least = math.floor(least + 0.5) })
		own[key] = nil
	end
	if next(gone) then Nav.ForgetFlightTimes() end
end

-- 0.99.511 (report 20261213-091813: "..." - his own time for Ratchet > Orgrimmar was 69 s, the time to the Crossroads; it had
-- been 210 until late November): a flight can end at a stop on its way - the game's own button on a flight asks for
-- it (TaxiRequestEarlyLanding, Blizzard_ActionBar VehicleLeaveButton.lua) - and what it took until then was kept as
-- the whole route's time. A flight that ends further from where it was bought to than LAND_NEAR yards (and than a
-- sixth of the way) did not get there: its time is not the route's. Where the distance is not known it counts as
-- arrived, as before. The line is chosen, not measured: every flight's trace entry carries `left` and `start` (yards),
-- so the next report says how far from a node's map point real arrivals end.
-- A time kept from a flight SEEN to arrive is marked in the settings' flightsSure: the check on kept times further
-- down (Nav.CleanFlightTimes) is for the others, and leaves these alone.
local LAND_NEAR = 300
local function LandedShort(left)
	local start = flight.startDistance
	if not (left and start and start > 0) then return false end
	return left > math.max(LAND_NEAR, start / 6)
end

-- unsaved: the flight was cut short (the bar turned off mid-air), so its time is not the route's.
local function EndFlight(unsaved)
	if not flight then return end
	local seconds = GetTime() - flight.started
	local left = not flight.sample and flight.place and Nav.Measure(flight.place) or nil
	local short = not flight.sample and not unsaved and (LandedShort(left) or left == nil and Nav.FlightTooShort(flight.key, seconds))
	if not flight.sample and not unsaved then
		TraceFlight({ key = flight.key, hops = flight.hops, source = flight.source, expected = flight.expected, seconds = math.floor(seconds + 0.5),
			left = left and math.floor(left + 0.5) or nil, start = flight.startDistance and math.floor(flight.startDistance + 0.5) or nil,
			short = short or nil })
	end
	if short then unsaved = true end
	if seconds > 5 and not flight.sample and not unsaved then
		Kit.DB().flights = Kit.DB().flights or {}
		Kit.DB().flights[flight.key] = math.floor(seconds + 0.5)
		Kit.DB().flightsSure = Kit.DB().flightsSure or {}
		Kit.DB().flightsSure[flight.key] = (left ~= nil and (flight.startDistance or 0) > 0) and true or nil
		Nav.ForgetFlightTimes()
	end
	if Kit.Arrow() and Kit.Arrow().flight then Kit.Arrow().flight:Hide() end
	if flight.ownTarget and Kit.Target() and Kit.Target().flight then Nav.Clear() end
	-- Landed on the way somewhere: the route is planned again from here (0.77.2).
	if not flight.sample and Kit.Target() and Kit.Route() and not Kit.Target().flight then C_Timer.After(1, Guard(function() Nav.Replan() end)) end
	flight = nil
end

-- Every frame of a flight: the fill, and the two texts when the shown second, the flight or the format changes (not
-- a new string every frame). An estimate (InFlight's Classic time) carries a muted "~"; a route no source knows has
-- no time - the bar stays empty and says "first flight" (the straight-line share once shown there followed the
-- direction of flight, not the route, and misled: the user, 2026-10-05).
local function UpdateFlight(bar)
	if not flight or not Kit.DB().flightBar then bar:Hide() return end
	if flight.sample then
		if GetTime() - flight.started > flight.expected then flight.started = GetTime() end -- test mode loops
	elseif not (UnitOnTaxi and UnitOnTaxi("player")) then
		flight.landed = (flight.landed or 0) + 1 -- a frame or two off the taxi without the event: landed anyway
		if flight.landed > 30 then EndFlight() end
		return
	end
	local share, left
	if flight.expected then
		local elapsed = GetTime() - flight.started
		share, left = math.min(1, elapsed / flight.expected), flight.expected - elapsed
	end
	bar.status:SetValue(share or 0)
	FlightBar() -- placed again when the arrow came or went (see FlightBar)
	local second = left and math.max(0, math.floor(left + 0.5)) or -1
	if bar.textSecond ~= second or bar.textFlight ~= flight or bar.textMode ~= Kit.DB().flightText then
		if bar.textFlight ~= flight then bar.widest = nil end
		bar.textSecond, bar.textFlight, bar.textMode = second, flight, Kit.DB().flightText
		bar.name:SetText(Kit.DB().flightText == "time" and "" or ShortName(flight.to))
		bar.time:SetText(left and ((flight.classic and (DIM .. "~|r") or "") .. Clock(left)) or (DIM .. "first flight|r"))
		FitFlightBar(bar)
	end
end

-- Test mode on this page: a looping sample flight, so the look can be judged without flying. Returns the bar while
-- the sample runs (docs/harness/run.lua drives it).
function Nav.SampleFlight(on)
	if not Kit.Arrow() then return end
	if on then
		if flight or not (Kit.DB() and Kit.DB().flightBar) then return end
		flight = { sample = true, key = "sample", to = "The Crossroads, Northern Barrens", started = GetTime(), expected = 75 }
		local bar = FlightBar()
		bar:SetScript("OnUpdate", Guard(UpdateFlight))
		bar:Show()
		return bar
	elseif flight and flight.sample then
		flight = nil
		if Kit.Arrow().flight then Kit.Arrow().flight:Hide() end
	end
end

-- The stops of a flight as the game draws them on the flight map (Blizzard_FlightMap HighlightRouteToPin:
-- GetNumRoutes and TaxiGetNodeSlot, both in the live client), as { from, to } names per hop. Which stops a flight
-- makes depends on the nodes you know, so they are read here and not worked out. nil for a direct flight, and when
-- a stop has no name.
local function Hops(slot, nodes)
	if not (GetNumRoutes and TaxiGetNodeSlot) then return nil end
	local count = ns.Plain(GetNumRoutes(slot), "number")
	if not count or count < 2 then return nil end
	local names = {}
	for _, node in ipairs(nodes) do
		if node.slotIndex then names[node.slotIndex] = node.name end
	end
	local hops = {}
	for i = 1, count do
		local from, to = names[TaxiGetNodeSlot(slot, i, true)], names[TaxiGetNodeSlot(slot, i, false)]
		if not (from and to) then return nil end
		hops[i] = { from, to }
	end
	return hops
end

-- The sum of a flight's hops, nil when one of them has no time. A chained flight does not land at its stops, so the
-- sum runs a little long (against InFlight's own chained times: within seconds for most, tens of seconds for a few).
local function HopSeconds(hops)
	if not hops then return nil end
	local total = 0
	for _, hop in ipairs(hops) do
		local seconds = Nav.FlightSeconds(hop[1], hop[2])
		if not seconds then return nil end
		total = total + seconds
	end
	return total
end

-- The route's measured time: yours, else the Forever table's (import-flights.js holds its rows against the same rule).
local function MeasuredTime(key)
	Nav.CleanFlightTimes()
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	return RouteTime(Kit.DB() and Kit.DB().flights, key) or RouteTime(ns.Data.FlightsForever and ns.Data.FlightsForever[faction or ""], key, true)
end

local function StartFlight()
	local pending = pendingFlight
	pendingFlight = nil
	if not (pending and Kit.DB() and Kit.DB().flightBar and Kit.Arrow()) then return end
	if not (UnitOnTaxi and UnitOnTaxi("player")) then return end
	local key = pending.from .. " > " .. pending.to
	local faction = UnitFactionGroup("player")
	local data = ns.Data
	local known = MeasuredTime(key)
	local classic = not known and RouteTime(data.Flights and data.Flights[faction], key, true) or nil
	local summed = not (known or classic) and HopSeconds(pending.hops) or nil
	flight = { key = key, to = pending.to, started = GetTime(), expected = known or classic or summed, classic = (classic or summed) ~= nil,
		source = known and "measured" or classic and "table" or summed and "hops" or "none", hops = pending.hops and #pending.hops or 1 }
	local place = { mapID = pending.mapID, x = pending.x, y = pending.y, title = "Flying to " .. ShortName(pending.to), direct = true, flight = true }
	if not Kit.Target() then
		Nav.SetTarget(place)
		flight.ownTarget = true
	end
	flight.place = place
	flight.startDistance = Nav.Measure(place)
	local bar = FlightBar()
	bar.status:SetValue(0)
	bar:SetScript("OnUpdate", Guard(UpdateFlight))
	bar:Show()
end

-- The time of a flight from where you stand to the flight map's node `slot`, as the flight bar would count it: the
-- route's own time (yours, Forever's, the Classic table), else the sum of its hops. Returns seconds and true when it is
-- an estimate (the Classic table or summed hops); nil when no source knows it.
function Nav.TaxiSeconds(slot)
	local mapID = GetTaxiMapID and GetTaxiMapID()
	local nodes = mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(mapID)
	if not nodes then return nil end
	local from, to
	for _, node in ipairs(nodes) do
		if Enum.FlightPathState and node.state == Enum.FlightPathState.Current then from = node end
		if node.slotIndex == slot then to = node end
	end
	if not (from and to) or from == to then return nil end
	local hops = Hops(slot, nodes)
	local key = from.name .. " > " .. to.name
	local seconds = MeasuredTime(key)
	if seconds then return seconds, false end
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	seconds = RouteTime(ns.Data.Flights and ns.Data.Flights[faction or ""], key, true)
	if seconds then return seconds, true end
	seconds = HopSeconds(hops)
	if seconds then return seconds, true end
	return nil
end

-- The flight map's tooltip on a node you can fly to: one line with the flight's time (the user 2026-12-05, report
-- 023348: "..."). After Blizzard's TaxiNodeOnButtonEnter
-- (Blizzard_UIPanels_Game/Shared/TaxiFrame.lua: name, cost, GameTooltip:Show); nothing of Blizzard's is written.
local function TaxiTooltip(button)
	if not (Kit.DB() and Kit.DB().flightBar) or not GameTooltip:IsOwned(button) then return end
	local slot = button.GetID and ns.Plain(button:GetID(), "number")
	if not (slot and TaxiNodeGetType) or ns.Plain(TaxiNodeGetType(slot), "string") ~= "REACHABLE" then return end
	local seconds, about = Nav.TaxiSeconds(slot)
	if seconds then
		GameTooltip:AddDoubleLine("Flight time", (about and "~" or "") .. Clock(seconds), 1, 0.82, 0, 1, 1, 1)
	else
		GameTooltip:AddDoubleLine("Flight time", "first flight", 1, 0.82, 0, 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end
Nav.TaxiTooltip = TaxiTooltip -- docs/harness

-- The flight picked on the flight map, hooked the first time the flight bar is on (Refresh; plan 2026-10-12 Task 25),
-- not at load: the hook stays until /reload and checks the switch. A field, not a local (written when
-- Navigation.lua's main chunk was at Lua's 200-locals limit).
function Nav.HookTaxi()
	if Nav.taxiHooked or not TakeTaxiNode then return end
	Nav.taxiHooked = true
	ns.Features.Hooked({ "flightBar" }, function() return Kit.DB() and Kit.DB().flightBar and true or false end)
	hooksecurefunc("TakeTaxiNode", Guard(function(slot)
		if not (Kit.DB() and Kit.DB().flightBar) then return end
		local mapID = GetTaxiMapID and GetTaxiMapID()
		local nodes = mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(mapID)
		if not nodes then return end
		local from, to
		for _, node in ipairs(nodes) do
			if Enum.FlightPathState and node.state == Enum.FlightPathState.Current then from = node end
			if node.slotIndex == slot then to = node end
		end
		if from and to and from ~= to and to.position then
			pendingFlight = { from = from.name, to = to.name, mapID = mapID, x = to.position.x, y = to.position.y, at = GetTime(), hops = Hops(slot, nodes) }
		end
	end))
	if TaxiNodeOnButtonEnter then hooksecurefunc("TaxiNodeOnButtonEnter", Guard(TaxiTooltip)) end
end

local flightEvents = CreateFrame("Frame")
flightEvents:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_CONTROL_LOST" then
		if pendingFlight and GetTime() - pendingFlight.at < 15 then C_Timer.After(0.2, Guard(StartFlight)) end
	elseif event == "PLAYER_CONTROL_GAINED" then
		if flight then C_Timer.After(0.2, Guard(function() if flight and not flight.sample and not (UnitOnTaxi and UnitOnTaxi("player")) then EndFlight() end end)) end
	end
end))

-- Navigation.lua's Refresh: the flight bar's events and the taxi hook follow its switch; a flight under way ends
-- (unsaved) when the bar goes off.
function Kit.FlightRefresh(settings)
	flightEvents:UnregisterAllEvents()
	if settings.flightText == "short" then settings.flightText = "full" end -- 0.99.371: "To X · 0:44 left" and "X  0:44" are one look now
	if flight and not settings.flightBar then EndFlight(true) end
	if settings.flightBar then
		Nav.HookTaxi()
		for _, event in ipairs({ "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }) do
			if C_EventUtils.IsEventValid(event) then flightEvents:RegisterEvent(event) end
		end
	end
end
Kit.StyleFlightBar = StyleFlightBar
