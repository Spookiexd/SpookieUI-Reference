-- Nameplates > Friendly plates > Your buffs: a second row of icons on friendly players' plates, apart from the icons
-- above the name (Friendly.lua: crowd control, defensives, cooldowns), with the buffs YOU cast on that player - Arcane
-- Intellect, Blessing of Kings, Power Word: Fortitude, Mark of the Wild - and nobody else's, never the permanent ones
-- (Retribution Aura and the other paladin auras, Trueshot Aura). Every such buff shows by itself; the page's hide list
-- takes single ones out. (The user, 2026-10-21; spec docs/specs/2026-10-21-buffrow-design.md.)
--
-- Who reads the auras: the engine, never this file (PlateAuras.lua header) - so it works in combat, where a friend's
-- aura data is secret and C_UnitAuras refuses tainted code. One Blizzard aura container per plate:
--   * filter string HELPFUL|PLAYER: AuraUtil.AuraFilters' PLAYER is "cast by the player, pet or vehicle"
--     (Blizzard_FrameXMLUtil/AuraUtil.lua:270; the debuff row's own/others split uses it since 0.14.30);
--   * candidate filters { maxDuration = math.huge, excludeSpellIDs = the hide list }: maxDuration is the engine's own
--     duration test - "Any non-nil value implicitly hides permanent auras" (Blizzard_CustomAuraContainer.lua:106-111),
--     applied as `duration > maxDuration or duration == 0` -> out (Blizzard_AuraContainerUtil.lua:157-162), inside the
--     engine, on secret values too; excludeSpellIDs applies to helpful auras on player-controlled units
--     (CanApplyIdentityCandidateFilters, :70), which every friendly player is. Should the engine ever not allow it on
--     some unit, the list is simply not applied there (the hidden buff shows; nothing else changes, nothing errors).
-- Nothing here needs to be known in combat: no aura, duration or caster is read by Lua at any time (/spookie probe
-- buffrow reads them out of combat, for the report only).
--
-- Cost (the plate burst lesson, 2026-10-12): with "At most" 1 (the default) every friendly player gets one engine
-- button, an aura slot (AddAuraSlot: one button; accepted on 1.60.1 since 2026-10-19). With 2 or more your party and
-- raid get an aura group (the engine builds its buttons ten at a time, AddAuraGroup) and other players keep the one
-- slot, so a city full of strangers stays light. Both kinds are stepped (PlateAuras.lua "The builder"); the group is
-- urgent (in combat a party member's plate gets it at once), the one-slot sets keep to the builder's budget.
--
-- Place: beside the name, the health bar or the plate, on the side it grows to (Left: the row's right edge GAP left of
-- the anchor's left edge, centred on it; Right, Up, Down the same way), then Offset X / Y. "The name" is the name's
-- text, not its box: Friendly.lua gives a centred name a box as wide as the name cap, so a short name's box reaches far
-- past its letters. A FontString of ours (the ghost: alpha 0, one anchor and no width, so it is as wide as its text, as
-- Friendly.lua's health name copies are) carries the name's text and font on the name's justified point; the row hangs
-- on it. Its text follows Blizzard's name passes (a post-hook on the global CompactUnitFrame_UpdateName, installed the
-- first time a ghost is made) and its look follows the plate passes (the end of Friendly.lua's Decorate, and this
-- file's plate bus consumer after Friendly's). A secret name goes in untouched (SetText) and is never looked at (rulebook 6.2).
--
-- Also here (same page, same ghost): the raid target marker beside the name - section "The raid target marker" below.

local _, ns = ...

local P = ns.PlateAuras
local issecret = issecretvalue or function() return false end
local Plain = ns.Plain
local B = {}
ns.PlateBuffRow = B

local MODULE_ID = "plateFriendly" -- the Friendly plates page's settings
local Guard = ns.Guard("friendly buff row")
local FILTER = "HELPFUL|PLAYER"
local GAP = 2 -- units between the row and what it sits beside
local SPACING = 2 -- units between two icons
local db -- plateFriendly's settings (B.Refresh, from Friendly.lua's Refresh)

--------------------------------------------------------------------------------
-- The hide list: the class buffs one casts on others, every rank (Data/SpellIndex.lua); ticked = hidden
--------------------------------------------------------------------------------

local NAMES = {
	{ "MAGE", "Arcane Intellect", "Arcane Brilliance", "Amplify Magic", "Dampen Magic" },
	{ "PRIEST", "Power Word: Fortitude", "Prayer of Fortitude", "Divine Spirit", "Prayer of Spirit", "Shadow Protection",
		"Prayer of Shadow Protection", "Fear Ward", "Power Word: Shield", "Renew" },
	{ "DRUID", "Mark of the Wild", "Gift of the Wild", "Thorns", "Rejuvenation", "Regrowth" },
	{ "PALADIN", "Blessing of Kings", "Blessing of Might", "Blessing of Wisdom", "Blessing of Salvation", "Blessing of Light",
		"Greater Blessing of Kings", "Greater Blessing of Might", "Greater Blessing of Wisdom", "Greater Blessing of Salvation",
		"Greater Blessing of Light" },
	{ "SHAMAN", "Water Walking", "Water Breathing" },
	{ "WARLOCK", "Unending Breath", "Detect Invisibility" },
	{ "WARRIOR", "Battle Shout" },
}

-- { key, label, class, icon, ids } per name the spell index has (a name it lacks is left out).
local function BuildList()
	local index = {}
	for _, row in ipairs(ns.Data and type(ns.Data.SpellIndex) == "table" and ns.Data.SpellIndex or {}) do index[row[1]] = row end
	local list = {}
	for _, class in ipairs(NAMES) do
		for i = 2, #class do
			local row = index[class[i]]
			if row then
				local key = class[i]:gsub("[^%w]", ""):gsub("^%u", string.lower)
				local ids = {}
				for n, id in ipairs(row[3]) do ids[n] = id end
				list[#list + 1] = { key = key, label = class[i], class = class[1], icon = row[2], ids = ids }
			end
		end
	end
	return list
end
B.LIST = BuildList()

local function NotHidden() return false end

-- The engine's candidate filters for the current settings: permanent auras out, the ticked and your own added spells
-- out. Worked out on every settings change (B.Refresh); one table shared by every set (the engine copies it).
local candidates = { maxDuration = math.huge }
local function WorkOutCandidates()
	local hide = P.IdSet(B.LIST, function(entry) return P.EntryOn(db.buffRowHidden, entry, NotHidden) end)
	hide = P.WithCustom(hide, db.buffRowCustom)
	candidates = { maxDuration = math.huge, excludeSpellIDs = hide }
end
function B.Candidates() return candidates end -- docs/harness/buffrow.lua

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local refused = {} -- kind name -> the error of a step the client refused: that kind waits for a settings change

local function On()
	return db and db.buffRow and P.Supported() and true or false
end
B.On = On

local function Slots() return math.max(1, math.min(6, math.floor(tonumber(db and db.buffRowSlots) or 1))) end
local function Size() return math.max(8, tonumber(db and db.buffRowSize) or 18) end
local function Many() return Slots() > 1 end

-- Where the row sits for "Grows": its own point on the anchor's point, the gap outward, and the engine's flow for a
-- group (the first icon nearest the anchor, the next ones outward).
local PLACES = {
	left = { point = "RIGHT", rel = "LEFT", x = -GAP, y = 0, axis = "Horizontal", flow = "BOTTOMRIGHT", h = "Left", v = "Up", dx = -1, dy = 0 },
	right = { point = "LEFT", rel = "RIGHT", x = GAP, y = 0, axis = "Horizontal", flow = "BOTTOMLEFT", h = "Right", v = "Up", dx = 1, dy = 0 },
	up = { point = "BOTTOM", rel = "TOP", x = 0, y = GAP, axis = "Vertical", flow = "BOTTOMLEFT", h = "Right", v = "Up", dx = 0, dy = 1 },
	down = { point = "TOP", rel = "BOTTOM", x = 0, y = -GAP, axis = "Vertical", flow = "TOPLEFT", h = "Right", v = "Down", dx = 0, dy = -1 },
}
local function Place() return PLACES[db and db.buffRowGrow] or PLACES.left end

--------------------------------------------------------------------------------
-- The name's text (the ghost)
--------------------------------------------------------------------------------

local ghosts = setmetatable({}, { __mode = "k" }) -- plate unit frame -> { holder, text, last, point, lookGen }
local lookGen = 1 -- bumped on every settings change: a ghost copies the name's font again

local function GhostLook(frame, g)
	local name, text = frame.name, g.text
	local okO, object = pcall(name.GetFontObject, name)
	local hasObject = okO and not issecret(object) and type(object) == "table"
	if hasObject then pcall(text.SetFontObject, text, object) end
	local ok, file, size, flags = pcall(name.GetFont, name)
	file, size, flags = ok and Plain(file, "string"), ok and Plain(size, "number"), ok and Plain(flags, "string") or ""
	-- no SetFont when the object gives the same font already: a family (every alphabet) would be cut back to one file
	local okC, cFile, cSize, cFlags = pcall(text.GetFont, text)
	local same = hasObject and okC and file and Plain(cFile, "string") == file and Plain(cSize, "number") == size
		and (Plain(cFlags, "string") or "") == flags
	if file and size and not same then pcall(text.SetFont, text, file, size, flags) end
	-- a font before any text (a FontString without one raises "Font not set")
	if not (hasObject or (file and size)) and SystemFont_NamePlate then pcall(text.SetFontObject, text, SystemFont_NamePlate) end
	-- Friendly.lua's name look sets the text height (Name > Size) on friendly players' names
	if db and db.nameLook then pcall(text.SetTextHeight, text, tonumber(db.nameSize) or 11) end
	pcall(text.SetWordWrap, text, false)
end

-- The name's text when it changed (a secret one always, never compared), cut at the name cap like the name when that
-- is ours (Friendly.lua CentreAnchor: centred names are as wide as the cap), on the name's justified point.
local function GhostText(frame, g, force)
	local name, text = frame.name, g.text
	local okT, value = pcall(name.GetText, name)
	if not okT then return end
	local plain = not issecret(value)
	if plain and not force and g.last == value then return end
	g.last = plain and value or nil
	pcall(text.SetText, text, value)
	local width = 0
	local F = ns.PlateFriendly
	if F and F.CentredOf and F.CentredOf(frame) and F.NameCap then
		local okW, full = pcall(text.GetUnboundedStringWidth, text)
		local cap = F.NameCap()
		if okW and not issecret(full) and type(full) == "number" and full > cap then width = cap end
	end
	pcall(text.SetWidth, text, width)
	local okJ, justify = pcall(name.GetJustifyH, name)
	justify = okJ and Plain(justify, "string") or "CENTER"
	local point = (justify == "LEFT" or justify == "RIGHT") and justify or "CENTER"
	if g.point ~= point then
		g.point = point
		text:ClearAllPoints()
		pcall(text.SetPoint, text, point, name, point, 0, 0)
	end
end

local hooked = false
local function HookNames()
	if hooked or type(CompactUnitFrame_UpdateName) ~= "function" then return end
	hooked = true
	if ns.Features and ns.Features.Hooked then
		-- the raid marker makes ghosts too (PlaceMarker): while it moves, a /reload would hook the names again anyway
		ns.Features.Hooked({ "friendlyBuffRow" }, function()
			return (On() and B.OnName()) or (B.MarkerOnName and B.MarkerOnName()) or false
		end)
	end
	local Sync = Guard(function(frame)
		-- a first name first (Interface > Names), whatever order the hooks run in (as Friendly.lua's copies do)
		if ns.PlayerNames then pcall(ns.PlayerNames.Apply, frame) end
		GhostText(frame, ghosts[frame])
	end)
	hooksecurefunc("CompactUnitFrame_UpdateName", function(frame)
		-- every compact unit frame passes here: only plates with a ghost of ours
		if type(frame) == "table" and ghosts[frame] then Sync(frame) end
	end)
end

-- The ghost on `frame`'s name, its look and text brought up to date; nil when the plate has no name (or refuses one).
local function Ghost(frame)
	local name = frame.name
	if not name then return nil end
	local g = ghosts[frame]
	if not g then
		local ok, holder = pcall(CreateFrame, "Frame", nil, frame)
		if not ok or not holder then return nil end
		pcall(holder.SetAllPoints, holder, frame)
		holder:SetAlpha(0) -- never drawn: only its size and place count
		g = { holder = holder, text = holder:CreateFontString(nil, "OVERLAY") }
		ghosts[frame] = g
		HookNames()
	end
	if g.lookGen ~= lookGen then
		g.lookGen = lookGen
		GhostLook(frame, g)
		GhostText(frame, g, true)
	else
		GhostText(frame, g)
	end
	return g.text
end
B.GhostOf = function(frame) local g = ghosts[frame] return g and g.text end -- docs/harness/buffrow.lua, the self-test

-- The row hangs on the name's text: Next to Name, and Up from the health bar (the name sits on the bar's top, so
-- the row would cover it) - both above the icon row Friendly.lua puts over that player's name (UpLift).
function B.OnName()
	local to = db and db.buffRowAnchor
	return to == "name" or (to == "health" and db.buffRowGrow == "up")
end

-- What the row hangs on: the name's text, the health bar, or the plate.
local function Target(frame)
	local to = db and db.buffRowAnchor
	if to == "plate" then return frame end
	if not B.OnName() then return frame.HealthBarsContainer or frame end
	return Ghost(frame) or frame.HealthBarsContainer or frame
end
B.Target = Target

-- How far up past the name's top Friendly.lua's crowd control / defensive icon row reaches on this plate (0 when the
-- player gets none; frame nil: the options' player sample): what goes above the name sits above that row.
local function UpLift(frame)
	local F = ns.PlateFriendly
	return F and F.IconReach and F.IconReach(frame) or 0
end

-- The row's lift on this plate: going up from the name's text, past the icon row.
local function RowLift(frame)
	return (Place() == PLACES.up and B.OnName()) and UpLift(frame) or 0
end

--------------------------------------------------------------------------------
-- The icons
--------------------------------------------------------------------------------

local look -- one look for every icon of the row, for the current settings (B.Refresh forgets it)
local function Look()
	if not look then
		look = { size = Size(), glow = "none", anim = "none", timer = db.buffRowTimer ~= false, timerSize = tonumber(db.buffRowTimerSize) or 9,
			swipe = true, text = P.TextLook(db, "buffRowTimer") }
	end
	return look
end

local function StyleRegion(r)
	local size = Size()
	pcall(r.host.SetSize, r.host, size, size)
	P.StyleIcon(r, Look())
end

-- One button's regions, styled and handed over - only inside the engine's initializeFrame (rulebook "Style an engine
-- aura button only inside initializeFrame").
local InitIcon = Guard(function(set, button)
	if set.anchor then
		button:ClearAllPoints()
		button:SetAllPoints(set.anchor)
	end
	local r = P.IconRegions(button, true)
	r.role = "buffRow"
	set.regions[#set.regions + 1] = r
	StyleRegion(r)
	P.HandOver(button, r, true)
end)

local function NewContainer()
	local container = CreateFrame("AuraContainer", nil, P.stash, "CustomAuraContainerTemplate")
	container:SetSize(1, 1)
	pcall(container.SetEditModePreviewEnabled, container, false)
	P.EnableOnce(container) -- on for good, only shown and hidden from now on (PlateAuras.lua P.EnableOnce)
	return container
end

-- A step the client refused: the kind stops until the next settings change (else the builder would begin and drop a
-- set every frame), and the error goes to the kind's lastError through the builder.
local function Refuse(kind, err)
	refused[kind] = tostring(err)
	error(refused[kind], 0)
end

local function Layout()
	local size = Size()
	return { elementWidth = size, elementHeight = size, elementSpacing = SPACING, lineSpacing = SPACING, groupSpacing = 0, layoutIndex = 1 }
end

local function Flow(container)
	local A = AnchorUtil
	if not (A and A.FlowLayoutAxis and A.FlowDirection) then return end
	local place = Place()
	pcall(container.SetFlowLayoutAxis, container, A.FlowLayoutAxis[place.axis])
	pcall(container.SetFlowLayoutAnchorPoint, container, place.flow)
	pcall(container.SetFlowLayoutGrowthDirection, container, A.FlowDirection[place.h], A.FlowDirection[place.v])
end

-- The row's place on the plate: `region` (the container of a group, the slot's anchor) on the target's side.
local function PlaceOn(region, frame)
	local place = Place()
	region:ClearAllPoints()
	pcall(region.SetPoint, region, place.point, Target(frame), place.rel, place.x + (tonumber(db.buffRowX) or 0),
		place.y + RowLift(frame) + (tonumber(db.buffRowY) or 0))
end

local PlaceMarker -- below (the raid target marker): it keeps clear of a row on its side

local function Attach(set, unit, frame)
	local container = set.container
	P.AttachToPlate(container, frame, 5) -- guarded; see PlateAuras.lua "Putting a set's top frame on a plate"
	if set.anchor then
		-- a slot: the container only holds it (it never lays a slot out); our anchor carries the button
		container:ClearAllPoints()
		pcall(container.SetPoint, container, "CENTER", frame, "CENTER", 0, 0)
		PlaceOn(set.anchor, frame)
	else
		PlaceOn(container, frame)
	end
	container:SetUnit(unit)
	container:Show()
	PlaceMarker(frame)
end

local function Detach(set)
	P.DetachFromPlate(set.container)
	if set.frame then PlaceMarker(set.frame) end
end

local function Restyle(set)
	for _, r in ipairs(set.regions) do StyleRegion(r) end
end

-- Whether a plate's unit is in your party or raid (Friendly.lua InGroup: a secret answer counts as in the group).
local memberOf = {} -- unit token -> its answer when its row was last decided (a roster change rebinds only changes)
local function InGroup(unit)
	local F = ns.PlateFriendly
	local member = F and F.InGroup and F.InGroup(unit) or false
	memberOf[unit] = member
	return member
end

-- Your party and raid, with "At most" 2 or more: an aura group of up to that many.
P.RegisterKind("buffRow", {
	prebuild = 2,
	urgent = true,
	plateKind = "friendlyPlayer",
	styledOnInit = true,
	Active = function() return On() and Many() and not refused.buffRow end,
	Wants = function(unit) return P.UnitKind(unit) == "friendlyPlayer" and InGroup(unit) end,
	Begin = function()
		local set = { regions = {} }
		set.container = NewContainer()
		Flow(set.container)
		return set
	end,
	Step = function(set)
		if set.done then return true, nil end
		set.done = true
		local filter = P.PickFilter({ FILTER })
		if not filter then Refuse("buffRow", "the client refused the filter " .. FILTER) end
		local container = set.container
		local ok, err = pcall(container.AddAuraGroup, container, "buffs", filter, {
			maxFrameCount = Slots(),
			candidateFilters = candidates,
			layout = Layout(),
			initializeFrame = function(button) InitIcon(set, button) end,
		})
		if not ok then Refuse("buffRow", err) end
		return true, "group"
	end,
	Apply = function(set)
		local container = set.container
		Flow(container)
		pcall(container.SetFlowLayoutMaximumLineSize, container, nil)
		if not set.done then return end
		pcall(container.SetAuraGroupMaxFrameCount, container, "buffs", Slots())
		pcall(container.SetAuraGroupLayout, container, "buffs", Layout())
		pcall(container.SetAuraGroupCandidateFilters, container, "buffs", candidates)
	end,
	Restyle = Restyle,
	Bind = Attach,
	Unbind = Detach,
})

-- Everyone else (and everyone while "At most" is 1): one aura slot, one button on an anchor of ours. Not urgent: a
-- battleground's 20-40 friendly plates in one burst keep to the builder's budget in combat too (as Friendly.lua's
-- strangers), a few frames later instead of one hitch (review 0.97.7).
P.RegisterKind("buffRowOne", {
	prebuild = 2,
	plateKind = "friendlyPlayer",
	styledOnInit = true,
	Active = function() return On() and not refused.buffRowOne end,
	Wants = function(unit)
		if P.UnitKind(unit) ~= "friendlyPlayer" then return false end
		local member = InGroup(unit)
		return not (member and Many())
	end,
	Begin = function()
		local set = { regions = {} }
		set.container = NewContainer()
		-- made before the slot (as Friendly.lua's strangers' anchors): nothing of ours is moved under the container later
		set.anchor = CreateFrame("Frame", nil, set.container)
		set.anchor:SetSize(Size(), Size())
		return set
	end,
	Step = function(set)
		if set.done then return true, nil end
		set.done = true
		local filter = P.PickFilter({ FILTER })
		if not filter then Refuse("buffRowOne", "the client refused the filter " .. FILTER) end
		local container = set.container
		local ok, err = pcall(container.AddAuraSlot, container, "buff", filter, {
			candidateFilters = candidates,
			initializeFrame = function(button) InitIcon(set, button) end,
		})
		if not ok then Refuse("buffRowOne", err) end
		return true, "slot"
	end,
	Apply = function(set)
		set.anchor:SetSize(Size(), Size())
		if set.done then pcall(set.container.SetAuraSlotCandidateFilters, set.container, "buff", candidates) end
	end,
	Restyle = Restyle,
	Bind = Attach,
	Unbind = Detach,
})

-- The bound set on a unit's plate (either kind), if any.
local function BoundSet(unit)
	return P.BoundSet("buffRow", unit) or P.BoundSet("buffRowOne", unit)
end
B.BoundSet = BoundSet

-- A plate's row placed again (its name's look or text may have changed with a plate pass).
local function Replace(frame)
	local unit = frame and frame.unit
	if type(unit) ~= "string" or issecret(unit) or not On() then return end
	local set = BoundSet(unit)
	if not (set and set.frame == frame) then return end
	PlaceOn(set.anchor or set.container, frame)
end
local GuardedReplace = Guard(Replace)

--------------------------------------------------------------------------------
-- The raid target marker (the user, 2026-10-21 screenshot: on a name-only NPC, "...", Blizzard's blue
-- square sat about 150 px left of the name)
--------------------------------------------------------------------------------
-- Blizzard's plate anchors its RaidTargetFrame in UpdateAnchors (Blizzard_NamePlateUnitFrame.lua:846-860): BOTTOM 10
-- over the name on one of its own name-only plates, else RIGHT on the HealthBarsContainer's LEFT - where the bar would
-- be. A name-only NPC is ours (its bar at alpha 0, Friendly.lua) and a centred name is moved by us, so the marker hung
-- out at the invisible bar's left end. Now, on friendly players' and friendly and neutral NPCs' plates, it sits beside
-- the name's text (the ghost above, so it follows Offset Y, the Name and level page's offsets and every name length):
-- Left of the name (default, centred on the name's height, MARKER_GAP between), Above, Right, or Blizzard's place
-- (untouched; a marker we moved gets Blizzard's own rule above back, for the plate as it is now - anchors read at our
-- first move could be stale after a duel - and an options sample the anchors read then). Only while something of the
-- Friendly plates page runs: our name moves are what leave Blizzard's place behind, so with the page all off (the Off
-- setup) the marker is Blizzard's and nothing is built. Blizzard's rule leaves out its -levelFrameWidth for a level box
-- shown LEFT of the bar (not this client's layout: the box sits right). Moved the way Friendly.lua moves Blizzard's name: anchors and size only, each call in
-- a pcall, never on a forbidden plate or marker; nameplate frames are not protected, so in combat too. Never Show() or
-- Hide(): Blizzard decides whether a marker shows (NamePlateRaidTargetMixin:UpdateShownState). Left of the name with the
-- row of your buffs there too (Next to Name, Grows Left), the marker keeps clear of the row's place (one icon on a
-- one-slot set, At most on a group). A plate taken back, and every enemy plate, has Blizzard's place.
local MARKER_GAP = 3
local MARKER_PLACES = {
	left = { point = "RIGHT", rel = "LEFT", x = -MARKER_GAP, y = 0 },
	above = { point = "BOTTOM", rel = "TOP", x = 0, y = MARKER_GAP },
	right = { point = "LEFT", rel = "RIGHT", x = MARKER_GAP, y = 0 },
}
local MARKER_KINDS = { friendlyPlayer = true, friendlyNpc = true, neutralNpc = true }
local markers = setmetatable({}, { __mode = "k" }) -- plate unit frame -> { points, w, h } while its marker is ours

local function MarkerOf(frame)
	local ok, marker = pcall(function() return frame.RaidTargetFrame end)
	if not ok or type(marker) ~= "table" then return nil end
	local okF, forbidden = pcall(marker.IsForbidden, marker)
	if not okF or issecret(forbidden) or forbidden then return nil end
	return marker
end

-- The marker's anchors as they are, when the client lets us read them (asked on the options' sample plates only).
local function ReadPoints(marker)
	local okN, n = pcall(marker.GetNumPoints, marker)
	n = okN and Plain(n, "number")
	if not n or n < 1 then return nil end
	local points = {}
	for index = 1, n do
		local ok, point, rel, relPoint, x, y = pcall(marker.GetPoint, marker, index)
		if not ok or type(point) ~= "string" or issecret(point) or issecret(rel) or type(relPoint) ~= "string" or issecret(relPoint)
			or not Plain(x, "number") or not Plain(y, "number") then return nil end
		points[index] = { point, rel, relPoint, x, y }
	end
	return points
end

-- Blizzard's own place, as UpdateAnchors sets it.
local function BlizzardMarker(frame, marker)
	local function Put(point, rel, relPoint, x, y)
		if not rel then return end
		if not (PixelUtil and PixelUtil.SetPoint and pcall(PixelUtil.SetPoint, marker, point, rel, relPoint, x, y)) then
			pcall(marker.SetPoint, marker, point, rel, relPoint, x, y)
		end
	end
	local okO, only = pcall(function() return frame.IsShowOnlyName and frame:IsShowOnlyName() end)
	if okO and not issecret(only) and only == true then Put("BOTTOM", frame.name, "TOP", 0, 10)
	else Put("RIGHT", frame.HealthBarsContainer, "LEFT", 0, 0) end
end

local function RestoreMarker(frame, marker)
	local mine = markers[frame]
	if not mine then return end
	markers[frame] = nil
	pcall(marker.ClearAllPoints, marker)
	-- a real plate: Blizzard's rule for the plate as it is now (a name-only plate may have turned hostile meanwhile, so
	-- anchors read at our first move could be stale); our previews: the anchors read then
	if mine.preview and mine.points then
		for _, p in ipairs(mine.points) do pcall(marker.SetPoint, marker, p[1], p[2], p[3], p[4], p[5]) end
	else
		BlizzardMarker(frame, marker)
	end
	pcall(marker.SetSize, marker, mine.w, mine.h)
end

-- Room the row of your buffs takes on the marker's side of the name: Left / Right with the row beside the name growing
-- that way, Above with the row going up over the name (B.OnName). The marker sits beyond it. Every other pair is apart:
-- a row beside the name sits at the name's height, one going up or down is centred on it, one beside the health bar or
-- the plate is out past the bar.
local function RowRoom(frame, side)
	if not On() then return 0 end
	local grow = db.buffRowGrow
	if side == "above" then
		if not (grow == "up" and B.OnName()) then return 0 end
	elseif not (db.buffRowAnchor == "name" and grow == side) then
		return 0
	end
	local unit = frame.unit
	if type(unit) ~= "string" or issecret(unit) then return 0 end
	local set = BoundSet(unit)
	if not (set and set.frame == frame) then return 0 end
	local n = set.anchor and 1 or Slots()
	local extent = GAP + n * Size() + (n - 1) * SPACING
	if side == "left" then return extent - (tonumber(db.buffRowX) or 0) end
	if side == "right" then return extent + (tonumber(db.buffRowX) or 0) end
	return extent + (tonumber(db.buffRowY) or 0)
end

function PlaceMarker(frame) -- declared above (Attach)
	if not (db and frame) then return end
	local okF, forbidden = pcall(frame.IsForbidden, frame)
	if not okF or issecret(forbidden) or forbidden then return end
	local marker = MarkerOf(frame)
	if not marker then return end
	local F = ns.PlateFriendly
	local kind = F and F.KindOf and F.KindOf(frame)
	local place = MARKER_PLACES[db.raidMarker]
	-- only while something of Friendly plates runs (it is our name moves that leave Blizzard's place behind): with the
	-- page all off - the Off setup - the marker stays Blizzard's, and nothing is built
	local running = On() or (F and F.AnyOn and F.AnyOn(db))
	if not (running and place and MARKER_KINDS[kind] and frame.name) then
		RestoreMarker(frame, marker)
		return
	end
	if not markers[frame] then
		local okS, w, h = pcall(marker.GetSize, marker)
		local preview = type(frame.unit) ~= "string" -- the options' sample plates have no unit
		markers[frame] = { preview = preview, points = preview and ReadPoints(marker) or nil, w = okS and Plain(w, "number") or 22,
			h = okS and Plain(h, "number") or 22 }
	end
	local size = math.max(8, tonumber(db.raidMarkerSize) or 22)
	pcall(marker.SetSize, marker, size, size)
	pcall(marker.ClearAllPoints, marker)
	local x, y = place.x + (tonumber(db.raidMarkerX) or 0), place.y + (tonumber(db.raidMarkerY) or 0)
	if place == MARKER_PLACES.left then x = x - math.max(0, RowRoom(frame, "left"))
	elseif place == MARKER_PLACES.right then x = x + math.max(0, RowRoom(frame, "right"))
	else -- above: past the icon row (players only: NPCs have none), then the row
		y = y + (kind == "friendlyPlayer" and UpLift(frame) or 0) + math.max(0, RowRoom(frame, "above"))
	end
	pcall(marker.SetPoint, marker, place.point, Ghost(frame) or frame.name, place.rel, x, y)
end
B.PlaceMarker = PlaceMarker
B.MarkerMoved = function(frame) return markers[frame] ~= nil end -- docs/harness/buffrow.lua, the self-test
local GuardedMarker = Guard(PlaceMarker)

local function MarkerOn() return (db and MARKER_PLACES[db.raidMarker] ~= nil or next(markers) ~= nil) and true or false end

-- The marker hangs on the name's ghost (PlaceMarker): moved, and something of the page runs. HookNames' check.
function B.MarkerOnName()
	local F = ns.PlateFriendly
	return db and MARKER_PLACES[db.raidMarker] ~= nil and (On() or (F and F.AnyOn and F.AnyOn(db))) and true or false
end

-- A plate pass may have restyled the name (Friendly's look, the Name and level page's): its ghost copies the font again
-- (cheap: no SetFont when it is the same), so a set bound before Friendly's look in the hand-out frame (combat) and a
-- reused plate measure the name as it is drawn now.
local function RefreshGhost(frame)
	local g = frame and ghosts[frame]
	if not g or not frame.name then return end
	GhostLook(frame, g)
	GhostText(frame, g, true)
end
local GuardedRefreshGhost = Guard(RefreshGhost)

-- Friendly.lua's Decorate, last (every plate pass: a hand-out, a layout pass, a faction or name change, a settings
-- change): the row and the marker follow the name.
function B.AfterLayout(frame)
	GuardedRefreshGhost(frame)
	GuardedReplace(frame)
	GuardedMarker(frame)
end

-- After Friendly's look on every plate handed out (order 65: Friendly 60): a set bound in the hand-out frame (combat,
-- urgent) took the name before Friendly styled it, and a marker Friendly's pass did not reach (its features off) is
-- placed. A plate taken back gets Blizzard's marker place back. A rider: it never keeps the bus listening by itself.
ns.PlateBus.Add("plateBuffRow", {
	order = 65,
	rider = true,
	Active = function() return On() or MarkerOn() end,
	Added = function(frame)
		RefreshGhost(frame)
		Replace(frame)
		PlaceMarker(frame)
	end,
	Removed = function(seen, unit)
		memberOf[unit] = nil
		if seen and markers[seen] and not seen:IsForbidden() then
			local marker = MarkerOf(seen)
			if marker then RestoreMarker(seen, marker) else markers[seen] = nil end
		end
	end,
})

--------------------------------------------------------------------------------
-- Roster: with "At most" 2 or more a player joining or leaving your group changes kind
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local rosterQueued = false
local function Roster()
	rosterQueued = false
	if not (On() and Many() and C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		local unit = frame and not frame:IsForbidden() and frame.unit
		if type(unit) == "string" and not issecret(unit) and P.UnitKind(unit) == "friendlyPlayer" then
			local was = memberOf[unit]
			if InGroup(unit) ~= was then
				P.RefreshUnit("buffRow", unit)
				P.RefreshUnit("buffRowOne", unit)
			end
		end
	end
end
events:SetScript("OnEvent", Guard(function()
	if rosterQueued then return end
	rosterQueued = true
	C_Timer.After(0, Guard(Roster))
end))

local function UpdateEvents()
	if On() and Many() then pcall(events.RegisterEvent, events, "GROUP_ROSTER_UPDATE") else events:UnregisterEvent("GROUP_ROSTER_UPDATE") end
end

-- Friendly.lua's Refresh, before it asks the engine for the changes (P.Changed): this page's settings.
function B.Refresh(settings)
	db = settings
	if type(db.buffRowHidden) ~= "table" then db.buffRowHidden = {} end
	if type(db.buffRowCustom) ~= "table" then db.buffRowCustom = {} end
	wipe(refused) -- a settings change tries a refused kind again
	look = nil
	lookGen = lookGen + 1
	WorkOutCandidates()
	UpdateEvents()
end

--------------------------------------------------------------------------------
-- Preview: stand-ins on the Friendly plates page's player sample
--------------------------------------------------------------------------------

-- Arcane Intellect first (the user's stand-in), more of them while "At most" is above 1; still: the time a long buff
-- shows ("29m"), in Test mode: counting down with the page's other samples.
local SAMPLES = {
	{ icon = 135932, still = "29m", left = 6, of = 1800, at = 1740 },
	{ icon = 135987, still = "24m", left = 7, of = 1800, at = 1440 },
	{ icon = 136078, still = "12m", left = 4, of = 1800, at = 720 },
}

-- The part a click finds: "Your buffs · click to find its setting" (EnemyPreview.lua HotRegion), the Grows row.
local function Part(scene)
	if scene.buffPart ~= nil then return scene.buffPart or nil end
	local E = ns.EnemyPlatePreview
	scene.buffPart = false
	if not (E and E.HotRegion) then return nil end
	local layer = CreateFrame("Frame", nil, scene)
	layer:SetAllPoints()
	layer:SetFrameLevel(scene:GetFrameLevel() + 60)
	scene.buffPart = E.HotRegion(layer, { name = "Your buffs", level = 3, reveal = function()
		local F = ns.PlateFriendly
		local option = F and F.RowOption and F.RowOption("buffRowGrow")
		if option and ns.Panel and ns.Panel.Reveal then ns.Panel.Reveal(MODULE_ID, option) end
	end })
	return scene.buffPart
end

-- The friendly NPC sample wears a raid marker (the blue square of the user's report) at the place the settings give;
-- the sample is a plate of ours (CastTimerStyles.NewScenePlate), so its marker is ours to show.
local function PreviewMarker(scene)
	local npc = scene.plates and scene.plates[2] and scene.plates[2].frame
	local marker = npc and MarkerOf(npc)
	if not marker then return end
	if not scene.markerSet then
		scene.markerSet = true
		if marker.RaidTargetIcon and SetRaidTargetIconTexture then pcall(SetRaidTargetIconTexture, marker.RaidTargetIcon, 6) end
	end
	pcall(marker.Show, marker)
	PlaceMarker(npc)
end
B.PreviewMarker = function(scene) local npc = scene and scene.plates and scene.plates[2] return npc and MarkerOf(npc.frame) end

function B.Preview(scene, unitFrame)
	if not (db and scene and unitFrame) then return end
	PreviewMarker(scene)
	scene.buffIcons = scene.buffIcons or {}
	local icons = scene.buffIcons
	local shown = On() and math.min(Slots(), #SAMPLES) or 0
	local size, place = Size(), Place()
	local target, lift = Target(unitFrame), RowLift(unitFrame)
	local F = ns.PlateFriendly
	local test = F and F.PreviewTest
	local text = P.TextLook(db, "buffRowTimer")
	for index, sample in ipairs(SAMPLES) do
		local icon = icons[index]
		if not icon then
			icon = P.PreviewIcon(unitFrame)
			icons[index] = icon
		end
		local label, elapsed, duration = sample.still, sample.at, sample.of
		if test and test.clock and test.Time then
			label, elapsed = test.Time(sample.left)
			duration = test.SECONDS
		end
		icon:Set({ size = size, icon = sample.icon, glow = "none", anim = "none", timer = db.buffRowTimer ~= false,
			timerSize = tonumber(db.buffRowTimerSize) or 9, text = text, label = label, left = tonumber(label) or math.huge,
			elapsed = elapsed, duration = duration, shown = index <= shown })
		icon.frame:SetFrameLevel(P.LevelAbove(unitFrame, 5))
		icon.frame:ClearAllPoints()
		local step = (index - 1) * (size + SPACING)
		icon.frame:SetPoint(place.point, target, place.rel, place.x + (tonumber(db.buffRowX) or 0) + place.dx * step,
			place.y + lift + (tonumber(db.buffRowY) or 0) + place.dy * step)
	end
	local part = Part(scene)
	if part then
		part:SetShown(shown > 0)
		if shown > 0 then
			-- over the whole row, whichever way it grows: the top-left icon and the bottom-right one
			local first, last = icons[1].frame, icons[shown].frame
			local topLeft, bottomRight = first, last
			if place.dx < 0 or place.dy > 0 then topLeft, bottomRight = last, first end
			part:ClearAllPoints()
			part:SetPoint("TOPLEFT", topLeft, "TOPLEFT", 0, 0)
			part:SetPoint("BOTTOMRIGHT", bottomRight, "BOTTOMRIGHT", 0, 0)
		end
	end
end
B.PreviewIcons = function(scene) return scene and scene.buffIcons end -- docs/harness/buffrow.lua, the self-test
B.PreviewPart = function(scene) return scene and scene.buffPart or nil end

-- How far the preview's row reaches above and below the sample bar's centre (plate units; for the scene to keep it in
-- its box): nameFoot / nameTop the name's, half the bar's half height. nil when the row is off.
function B.PreviewReach(nameFoot, nameTop, half)
	if not On() then return nil end
	local size, place = Size(), Place()
	local n = math.min(Slots(), #SAMPLES)
	local low, high
	if db.buffRowAnchor == "plate" then low, high = -half - 4, half + 2
	elseif not B.OnName() then low, high = -half, half
	else low, high = nameFoot, nameTop end
	local y = (tonumber(db.buffRowY) or 0) + RowLift(nil)
	local extent = n * size + (n - 1) * SPACING
	if place.dy > 0 then return high + GAP + extent + y, high + GAP + y end
	if place.dy < 0 then return low - GAP + y, low - GAP - extent + y end
	local mid = (low + high) / 2 + y
	return mid + size / 2, mid - size / 2
end

--------------------------------------------------------------------------------
-- Options: two sections at the end of the Friendly plates page
--------------------------------------------------------------------------------

local GROWS = { { value = "left", label = "Left" }, { value = "right", label = "Right" }, { value = "up", label = "Up" }, { value = "down", label = "Down" } }
local ANCHORS = { { value = "name", label = "Name" }, { value = "health", label = "Health bar" }, { value = "plate", label = "Plate" } }
local function RowOn(settings) return settings.buffRow and true or false end

local MARKERS = { { value = "left", label = "Left" }, { value = "above", label = "Above" }, { value = "right", label = "Right" },
	{ value = "blizzard", label = "Blizzard's place" } }
local function MarkerMoves(settings) return settings.raidMarker ~= "blizzard" end

local page = ns.modules[MODULE_ID] and ns.modules[MODULE_ID].page
if page and page.sections then
	-- the raid target marker, right after the Name section (it sits beside the name)
	local at = #page.sections + 1
	for index, section in ipairs(page.sections) do if section.title == "Name" then at = index + 1 end end
	table.insert(page.sections, at, { title = "Raid target marker", preview = "friendly", rows = {
		{ "raidMarker" },
		{ "raidMarkerSize" },
		{ "raidMarkerX" },
	}, options = {
		{ key = "raidMarker", label = "Place", type = "choice", choices = MARKERS,
			tip = "Where the skull, square and the other raid markers sit on friendly players and NPCs: left of the name, centred on its height (the default), above it, right of it, or where Blizzard puts it - on a name-only NPC that is where its hidden bar would start, far left of the name. Follows the name's Offset Y. With your buffs on the same side of the name (left, right, or going up over it), it stays beyond the place of your buffs, so on a player it sits that much further out even when none of your buffs shows. Above stays over the crowd control and defensive icons too. Moved only while something of this page is on." },
		{ key = "raidMarkerSize", label = "Size", type = "slider", min = 12, max = 40, step = 1, enabledIf = MarkerMoves, hint = "Blizzard's place",
			tip = "The marker's size; Blizzard's is 22." },
		{ key = "raidMarkerX", label = "Offset X", type = "slider", min = -40, max = 40, step = 1, enabledIf = MarkerMoves, hint = "Blizzard's place",
			tip = "Moves the marker from its place: X to the side, Y up or down.",
			with = {
				{ key = "raidMarkerY", label = "Y", type = "slider", min = -40, max = 40, step = 1, enabledIf = MarkerMoves },
			} },
	} })
	page.sections[#page.sections + 1] = { title = "Your buffs", preview = "friendly", rows = P.WithOptions({
		{ "buffRow" },
		{ heading = "Layout" },
		{ "buffRowSize" },
		{ "buffRowGrow" },
		{ "buffRowAnchor" },
		{ "buffRowX" },
	}, P.TimeRows("buffRow", { noSwipe = true })), options = P.WithOptions({
		{ key = "buffRow", label = "Your buffs on friendly players", type = "check",
			tip = "The buffs you cast on a friendly player - Arcane Intellect, Blessing of Kings, Power Word: Fortitude - in a row of their own beside the name, in combat too. Never other players' buffs, never permanent ones such as Retribution Aura. Hide single ones in the list below." },
		{ key = "buffRowSize", label = "Size", type = "slider", min = 12, max = 40, step = 1, dependsOn = "buffRow",
			with = {
				{ key = "buffRowSlots", label = "At most", type = "slider", min = 1, max = 6, step = 1, dependsOn = "buffRow",
					tip = "How many of your buffs show on one player. Above 1 it is your party and raid; other players show one, which keeps a city light." },
			} },
		{ key = "buffRowGrow", label = "Grows", type = "choice", choices = GROWS, dependsOn = "buffRow",
			tip = "The side the row sits on and the way it grows: Left starts just left of what it sits beside and goes on to the left. Up from the name or the health bar starts over the name and over the crowd control and defensive icons there. Or click your buffs in the preview." },
		{ key = "buffRowAnchor", label = "Next to", type = "choice", choices = ANCHORS, dependsOn = "buffRow",
			tip = "What the row sits beside: the name's text, the health bar or the whole plate. On a name-only plate the health bar is hidden but keeps its place." },
		{ key = "buffRowX", label = "Offset X", type = "slider", min = -40, max = 40, step = 1, dependsOn = "buffRow",
			tip = "Moves the row from its place: X to the side, Y up or down.",
			with = {
				{ key = "buffRowY", label = "Y", type = "slider", min = -40, max = 40, step = 1, dependsOn = "buffRow" },
			} },
	}, P.TimeOptions("buffRow", "buffRow", "your buffs on friendly players", { noSwipe = true })) }
	page.sections[#page.sections + 1] = P.ChecklistSection({
		title = "Buffs to hide", preview = "friendly", entries = B.LIST, field = "buffRowHidden", moduleId = MODULE_ID,
		custom = "buffRowCustom", want = "buff", group = function(entry) return entry.class end, default = NotHidden,
		enabledIf = RowOn, hint = "your buffs are off",
		tip = "Ticked: never shown in the row of your buffs. Every other buff you cast that has a duration shows.",
	})
end

--------------------------------------------------------------------------------
-- /spookie probe buffrow: the row's sets, and what the game says about your buffs on the friendly players in sight
--------------------------------------------------------------------------------

local function Show(value)
	if issecret(value) then return "<secret>" end
	return tostring(value)
end

ns.Slash.Probe("buffrow", function()
	local Print = ns.Print
	Print(("buffrow: %s, at most %d, grows %s, next to %s, filter %s %s, hidden spell IDs %d"):format(On() and "on" or "off",
		Slots(), tostring(db and db.buffRowGrow), tostring(db and db.buffRowAnchor), FILTER,
		P.ValidFilter(FILTER) and "accepted" or "REFUSED", (function()
			local n = 0
			for _ in pairs(candidates.excludeSpellIDs or {}) do n = n + 1 end
			return n
		end)()))
	for _, name in ipairs({ "buffRow", "buffRowOne" }) do
		local kind = P.kinds[name]
		local bound = 0
		for _ in pairs(kind and kind.bound or {}) do bound = bound + 1 end
		local okA, active = pcall(kind.Active)
		-- (no "failed" or "error" in a line that reports none: the harness reads such chat lines as faults)
		Print(("  %s: %s, %d built, %d on plates, %d free%s%s%s"):format(name, okA and active and "on" or "off", #kind.all, bound,
			#kind.free, (kind.failed or 0) > 0 and (", steps refused " .. kind.failed) or "",
			refused[name] and (", waiting for a settings change: " .. refused[name]:sub(1, 80)) or "",
			kind.lastError and (", last error: " .. kind.lastError:sub(1, 80)) or ""))
	end
	local auras = C_UnitAuras
	local readable = not InCombatLockdown() and auras and auras.GetUnitAuras
	if readable and C_Secrets and C_Secrets.ShouldAurasBeSecret then
		local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
		readable = ok and not issecret(secret) and secret ~= true
	end
	if not readable then
		Print("  auras are secret now (combat): only the engine reads them, the row works on - probe out of combat to see them listed")
		return
	end
	local shown = 0
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		local unit = frame and not frame:IsForbidden() and frame.unit
		if shown < 5 and type(unit) == "string" and P.UnitKind(unit) == "friendlyPlayer" then
			shown = shown + 1
			local set = BoundSet(unit)
			local visible = 0
			for _, r in ipairs(set and set.regions or {}) do
				local okV, on = pcall(r.button.IsVisible, r.button)
				if okV and not issecret(on) and on == true then visible = visible + 1 end
			end
			local list = {}
			local okL, mine = pcall(auras.GetUnitAuras, unit, FILTER)
			for _, aura in ipairs(okL and type(mine) == "table" and mine or {}) do
				if not issecret(aura) and type(aura) == "table" then
					local id, duration = aura.spellId, aura.duration
					local hidden = not issecret(id) and candidates.excludeSpellIDs and candidates.excludeSpellIDs[id]
					local permanent = not issecret(duration) and duration == 0
					list[#list + 1] = ("%s (%s, %ss%s)"):format(Show(aura.name), Show(id), Show(duration),
						hidden and ", hidden" or permanent and ", permanent: out" or "")
				end
			end
			local okN, name = pcall(UnitName, unit)
			Print(("  %s: %s - %s set, %d icon(s) shown; yours: %s"):format(unit, okN and Show(name) or "?",
				set and (set.anchor and "one-slot" or "group") or "no", visible, #list > 0 and table.concat(list, ", ") or "none"))
		end
	end
	if shown == 0 then Print("  no friendly player plate in sight") end
end, "friendly plates: the row of your buffs - its sets, and your buffs on the players in sight")
