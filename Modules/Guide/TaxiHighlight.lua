-- Guide > Map and arrow: "Highlight the flight destination". When the arrow's route says to fly (its leg now is a
-- flight, or a walk to a flight master followed by a flight) and the flight master's map opens, the node to fly to
-- gets a soft glow behind it in the route line's colour: a short load-in (0.6 -> 1.08 -> 1.0 in scale while it fades in, 0.35 s), then a
-- slow pulse (scale 1.0 -> 1.15 -> 1.0, alpha 0.5 -> 0.9, 2 s, sine ease in-out). A faint line follows the flight's
-- hops from here to there. Reduce motion: the glow stands still at one strength. Gone when the map closes.
-- The setting lives on the Map and arrow page (Modules/Guide/Navigation.lua: taxiHighlight).
--
-- Forever's flight map is the legacy TaxiFrame (FOREVER-RULEBOOK "Flight points": FlightMapFrame does not exist;
-- live frames dump: TaxiFrame > TaxiRouteMap; Blizzard_UIPanels_Game.toc loads Shared\TaxiFrame.lua for mainline,
-- which camelot is). Its TaxiFrame_OnShow creates TaxiButton<i> on TaxiRouteMap and places each at its node; our
-- OnShow hook runs after it, so the buttons are placed by then.
--
-- Taint (rulebook): nothing of Blizzard's is written. TaxiFrame gets HookScript only; the buttons and the taxi API
-- (NumTaxiNodes, TaxiNodeName, TaxiNodeGetType, GetNumRoutes, TaxiGetNodeSlot) are only read. Our own frame is a
-- child of TaxiRouteMap one level under the buttons (behind the node), takes no mouse (the node's tooltip and click
-- stay Blizzard's), and our own textures are anchored to the buttons.

local _, ns = ...

local Taxi = {}
ns.TaxiHighlight = Taxi

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("taxi highlight")

local GLOW = ns.Style.MEDIA .. "Map\\TaxiGlow.png" -- docs/make-taxi-glow.js: a soft white ring over a faint core
local SOFT_LINE = ns.Style.MEDIA .. "Map\\SoftLine.png"
-- The route line's colour (Map and arrow > Route line > Colour; 0.91.15, the user: "..."), so the glow
-- matches the line and the ring; warm gold until 0.91.15.
local function Color() return ns.Nav and ns.Nav.RouteColor and ns.Nav.RouteColor() or { 1, 0.82, 0.38 } end
local GLOW_SIZE = 44 -- at scale 1; the ring's peak sits just outside the 16 px node
local LOAD_TIME, START_SCALE, OVERSHOOT, PEAK_AT = 0.35, 0.6, 1.08, 0.7
local PERIOD, PULSE_SCALE, ALPHA_LOW, ALPHA_HIGH = 2, 0.15, 0.5, 0.9
local STATIC_ALPHA = 0.75 -- Reduce motion
local LINE_ALPHA, LINE_WIDTH, MAX_HOPS = 0.5, 5, 12

local holder -- our frame, built on first use
local shownSlot -- the taxi node highlighted now

local IsPlain = ns.IsPlain

local function EaseOut(t) return 1 - (1 - t) ^ 3 end
local function EaseInOut(t) return t < 0.5 and 4 * t * t * t or 1 - (-2 * t + 2) ^ 3 / 2 end

-- The look at t seconds after the map opened: glow scale, glow alpha, line alpha. Pure, so the harness can read it.
function Taxi.State(t)
	if t < LOAD_TIME then
		local p = math.max(0, t / LOAD_TIME)
		local scale
		if p < PEAK_AT then
			scale = START_SCALE + (OVERSHOOT - START_SCALE) * EaseOut(p / PEAK_AT)
		else
			scale = OVERSHOOT - (OVERSHOOT - 1) * EaseInOut((p - PEAK_AT) / (1 - PEAK_AT))
		end
		local fade = EaseOut(p)
		return scale, ALPHA_LOW * fade, LINE_ALPHA * fade
	end
	local wave = (1 - math.cos(2 * math.pi * ((t - LOAD_TIME) % PERIOD) / PERIOD)) / 2 -- 0 -> 1 -> 0, sine in-out
	return 1 + PULSE_SCALE * wave, ALPHA_LOW + (ALPHA_HIGH - ALPHA_LOW) * wave, LINE_ALPHA
end
Taxi.LOAD_TIME, Taxi.PERIOD, Taxi.STATIC_ALPHA = LOAD_TIME, PERIOD, STATIC_ALPHA

local function Settings()
	local ok, db = pcall(ns.GetDB, "navigation")
	return ok and db or nil
end

-- "Crossroads, The Barrens" -> "Crossroads" (the route keeps node names so, Modules/Guide/Route.lua RecordFlights);
-- the loose form also drops a leading "The" and the case.
local function Bare(name) return (name:gsub(",.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function Loose(name) return (Bare(name):gsub("^[Tt]he ", ""):lower()) end

-- The flight node the arrow wants flown to now, by name: the current leg's when it is a flight, or the next leg's
-- when the current one walks to a flight master. A flight leg is the whole flight to its landing (Route.lua, 2026-11-15:
-- the taxi flies its stops by itself), so the glow is on where you pick on the map, never on a stop on the way.
function Taxi.Destination()
	local db = Settings()
	-- Its own switch and the route planner (Route.lua) that says where to fly (0.89.3: no module switch).
	local route = ns.GetDB("route")
	if not (db and db.taxiHighlight and route and route.enabled ~= false) then return end
	local Nav = ns.Nav
	if not (Nav and Nav.CurrentLeg) then return end
	local leg, after = Nav.CurrentLeg()
	if not leg then return end
	local flight
	if leg.kind == "ride" and leg.to and leg.to.kind == "flight" then
		flight = leg
	elseif leg.kind == "walk" and leg.to and leg.to.kind == "flight" and after and after.kind == "ride" and after.to and after.to.kind == "flight" then
		flight = after
	end
	local name = flight and flight.to.label
	if type(name) == "string" and name ~= "" then return name end
end

-- The taxi map's slot of that node (TaxiButton<slot>): an exact bare name first, else the loose one. Never the node
-- you stand at, never a slot the map does not draw.
function Taxi.FindSlot(name)
	if not (NumTaxiNodes and TaxiNodeName and TaxiNodeGetType) then return end
	local count = NumTaxiNodes()
	if not (IsPlain(count) and type(count) == "number") then return end
	local bare, loose, looseHit = Bare(name), Loose(name), nil
	for slot = 1, count do
		local kind = TaxiNodeGetType(slot)
		if IsPlain(kind) and kind ~= "NONE" and kind ~= "CURRENT" then
			local nodeName = TaxiNodeName(slot)
			if IsPlain(nodeName) and type(nodeName) == "string" then
				if Bare(nodeName) == bare then return slot end
				if not looseHit and Loose(nodeName) == loose then looseHit = slot end
			end
		end
	end
	return looseHit
end

local function Apply(scale, alpha, lineAlpha)
	holder.glow:SetSize(GLOW_SIZE * scale, GLOW_SIZE * scale)
	holder.glow:SetAlpha(alpha)
	for i = 1, holder.usedLines do holder.lines[i]:SetAlpha(lineAlpha) end
	holder.scale, holder.alpha, holder.lineAlpha = scale, alpha, lineAlpha
end

local function OnUpdate(self, elapsed)
	self.time = self.time + elapsed * ((ns.Motion and ns.Motion.speed) or 1)
	Apply(Taxi.State(self.time))
end

local function Build(parent)
	holder = CreateFrame("Frame", nil, parent)
	holder:SetAllPoints(parent)
	holder:EnableMouse(false)
	holder:Hide()
	holder.glow = holder:CreateTexture(nil, "ARTWORK")
	holder.glow:SetTexture(GLOW, "CLAMP", "CLAMP", "TRILINEAR")
	holder.glow:SetBlendMode("ADD")
	holder.lines, holder.usedLines = {}, 0
end

-- The flight's hops (Blizzard's own hover draws the same path: GetNumRoutes, TaxiGetNodeSlot), each a soft line
-- from button centre to button centre.
local function DrawPath(slot)
	holder.usedLines = 0
	local color = Color() -- read on every draw: the colour may have changed since the last flight map
	holder.glow:SetVertexColor(color[1], color[2], color[3])
	if not (GetNumRoutes and TaxiGetNodeSlot) then return end
	local hops = GetNumRoutes(slot)
	if not (IsPlain(hops) and type(hops) == "number") then return end
	for hop = 1, math.min(hops, MAX_HOPS) do
		local from, to = TaxiGetNodeSlot(slot, hop, true), TaxiGetNodeSlot(slot, hop, false)
		local a = IsPlain(from) and _G["TaxiButton" .. tostring(from)]
		local b = IsPlain(to) and _G["TaxiButton" .. tostring(to)]
		if a and b then
			holder.usedLines = holder.usedLines + 1
			local line = holder.lines[holder.usedLines]
			if not line then
				line = holder:CreateLine(nil, "BACKGROUND")
				line:SetTexture(SOFT_LINE, "CLAMP", "CLAMP", "TRILINEAR")
				line:SetThickness(LINE_WIDTH)
				holder.lines[holder.usedLines] = line
			end
			line:SetVertexColor(color[1], color[2], color[3])
			line:ClearAllPoints()
			line:SetStartPoint("CENTER", a)
			line:SetEndPoint("CENTER", b)
			line:Show()
		end
	end
	for i = holder.usedLines + 1, #holder.lines do holder.lines[i]:Hide() end
end

function Taxi.Remove()
	shownSlot = nil
	if not holder then return end
	holder:SetScript("OnUpdate", nil)
	holder:Hide()
end

-- The map is open: highlight the destination, unless it already is (the event and the OnShow hook both ask).
function Taxi.Update()
	if not (TaxiFrame and TaxiFrame:IsShown()) then Taxi.Remove() return end
	local name = Taxi.Destination()
	local slot = name and Taxi.FindSlot(name)
	local button = slot and _G["TaxiButton" .. slot]
	if not button then Taxi.Remove() return end
	if shownSlot == slot and holder and holder:IsShown() then return end
	local parent = TaxiRouteMap or TaxiFrame
	if not holder then Build(parent) end
	holder:SetFrameLevel(math.max(0, (button:GetFrameLevel() or 1) - 1))
	holder.glow:ClearAllPoints()
	holder.glow:SetPoint("CENTER", button, "CENTER")
	DrawPath(slot)
	shownSlot, holder.slot, holder.name = slot, slot, name
	holder:Show()
	if ns.Motion and ns.Motion.reduced then
		holder:SetScript("OnUpdate", nil)
		Apply(1, STATIC_ALPHA, LINE_ALPHA)
	else
		holder.time = 0
		Apply(Taxi.State(0))
		holder:SetScript("OnUpdate", Guard(OnUpdate))
	end
end

-- TaxiFrame's OnShow / OnHide, hooked the first time the highlight is on (options audit 2026-10-18: not at load with it
-- off). A HookScript stays until /reload; with the highlight off Taxi.Update finds no destination and draws nothing.
local hooked = false
local function HookTaxi()
	if hooked or not (TaxiFrame and TaxiFrame.HookScript) then return end
	hooked = true
	TaxiFrame:HookScript("OnShow", Guard(Taxi.Update))
	TaxiFrame:HookScript("OnHide", Guard(Taxi.Remove))
end

local events = CreateFrame("Frame")
-- From Map and arrow's Refresh (Modules/Guide/Navigation.lua): the flight map's events only while the highlight is on
-- (plan 2026-10-12 Task 26); off, a glow still up goes.
function Taxi.Refresh(db)
	events:UnregisterAllEvents()
	if not (db and db.taxiHighlight) then Taxi.Remove() return end
	HookTaxi()
	for _, event in ipairs({ "TAXIMAP_OPENED", "TAXIMAP_CLOSED" }) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
end
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "TAXIMAP_CLOSED" then
		Taxi.Remove()
	else
		C_Timer.After(0, Guard(Taxi.Update)) -- after Blizzard has shown and laid out the map
	end
end))

Taxi.HolderForTest = function() return holder end -- docs/harness/run.lua
