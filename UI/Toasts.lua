-- One toast area (0.97.6; the user 2026-10-21: one shared place for SpookieUI's own toasts; docs/specs/2026-10-21-
-- toast-area.md): the level-up toast (Modules/Training/Toast.lua), the drop alerts (Modules/Character/DropAlerts.lua),
-- the rare alert (Modules/Guide/Rares.lua) and every Hook.Tip in toast form - the Library Books and Sleeping Bag
-- notices while the minimap button is hidden (UI/Hook.lua) - pop up here, one over the other.
--   * Only ours. Blizzard's toasts (AlertFrame and its subsystems, the event toasts) are never written, called or
--     anchored to: the default place is Blizzard's first alert spot as a number (AlertFrames.xml: AlertFrame at
--     UIParent BOTTOM 0, 128, 10 high; AlertFrames.lua puts each alert 10 over the one before).
--   * Each toast keeps its own frame, look, sound, timing, click and right-click; the area only places it. An owner
--     shows its frame and calls Toasts.Push(frame, opts); the frame leaves the stack when it hides (OnHide, hooked once),
--     or with Toasts.Remove.
--   * Newest nearest the anchor, GAP between two, centred on the anchor's x; at most MAX - a new one makes the oldest
--     leave at once, through its owner (opts.evict, else Hide).
--   * Motion (docs/DESIGN.md 3): the others slide to their slots in 280 ms (ease-out); opts.rise lifts the new one into
--     place (the rare alert's 6 and a tip's 4, as they arrived before). In combat and with Reduce motion: at once.
--   * The place: the one move mode (UI/MoveMode.lua, the "Toasts" box over a sample stack of every kind that is on) or
--     General > Toasts; saved in the General module as toastPoint = { x, y } (the anchor point from the screen's centre:
--     the first toast's bottom centre, its top centre when growing down; false = the default) and toastGrow ("up" /
--     "down").
--   * The size (0.99.112, General > Toasts > Toast size and the move mode's element dialog: toastScale, 50-200 %): each
--     toast in the stack and the holder at that scale (a toast leaving the stack gets its own back), the anchor where
--     it is. Blizzard's own alerts can stand beside the area (UI/GameAlerts.lua, "With SpookieUI's toasts"): each
--     layout tells GameAlerts.Follow, which places them from the area's rectangle; nothing here touches them.
-- Nothing here is protected and nothing protected is anchored to it: the secure click layers over the level-up toast and
-- the drop alerts (Widgets.MicroLayer) are placed by coordinates on the pointer's enter, never anchored.

local _, ns = ...

local Motion = ns.Motion
local Toasts = {}
ns.Toasts = Toasts

local Guard = ns.Guard("toasts")
local issecret = issecretvalue or function() return false end

local MAX = 4
local GAP = 10 -- Blizzard's alert stack: each alert 10 over the one before
local DEFAULT_Y = 148 -- Blizzard's first alert: AlertFrame's top (BOTTOM 128 + 10 high) + 10
local HOME_Y = 60 -- no saved place: the first toast's bottom this far over the screen's centre (above the character)
local SLIDE = 0.28
local WIDTH, MIN_HEIGHT = 312, 89 -- the holder at rest: the level-up toast's size
-- The width the area keeps for its widest toast (the rare alert, Modules/Guide/Rares.lua: 360): what Blizzard's alerts
-- stand beside (UI/GameAlerts.lua), fixed so they do not move sideways when a wider toast comes or goes (0.99.115).
local ROOM_W = 360
Toasts.MAX, Toasts.GAP, Toasts.DEFAULT_Y, Toasts.WIDTH, Toasts.ROOM_W = MAX, GAP, DEFAULT_Y, WIDTH, ROOM_W

local holder
local stack = {} -- shown toasts, newest first
local info = setmetatable({}, { __mode = "k" }) -- frame -> { kind, evict, y (from the anchor, along the growth), rise }
local watched = setmetatable({}, { __mode = "k" }) -- frames whose OnHide is hooked
local kinds, kindOrder = {}, {}
local sampling = false

local function Num(value)
	if issecret(value) or type(value) ~= "number" or value ~= value then return nil end
	return value
end

local function InCombat() return InCombatLockdown() and true or false end

local function Settings() return ns.GetDB and ns.GetDB("launchers") or nil end

local function Grow()
	local db = Settings()
	return (db and db.toastGrow == "down") and "down" or "up"
end

local function SavedPoint()
	local db = Settings()
	local p = db and db.toastPoint
	if type(p) == "table" and Num(p[1]) and Num(p[2]) then return p end
	return nil
end

-- The area's size (0.99.112, toastScale 50-200 %): every toast in the stack and the holder at this scale, the anchor
-- where it is (the holder's offsets are UIParent's divided by it).
local function Scale()
	local db = Settings()
	local percent = Num(db and db.toastScale)
	if not percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- A toast at the area's size; one that leaves the stack gets its own size back (a notice tip is shown elsewhere too).
local function ScaleFrame(frame, k)
	if not (frame and frame.SetScale) then return end
	if math.abs((Num(frame:GetScale()) or 1) - k) > 0.001 then frame:SetScale(k) end -- a float scale: never exact
end

--------------------------------------------------------------------------------
-- The anchor
--------------------------------------------------------------------------------

local function Place()
	if not holder then return end
	holder:ClearAllPoints()
	local edge = Grow() == "down" and "TOP" or "BOTTOM"
	local p = SavedPoint()
	local k = Scale()
	holder:SetScale(k)
	if p then
		holder:SetPoint(edge, UIParent, "CENTER", p[1] / k, p[2] / k)
	else
		-- No saved place (the user 2026-11-23: "..."): from the screen's
		-- centre, so the same on any screen; growing down, the first toast's top where its bottom would be plus its height.
		holder:SetPoint(edge, UIParent, "CENTER", 0, (edge == "TOP" and (HOME_Y + MIN_HEIGHT) or HOME_Y) / k)
	end
end

local function Holder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpookieUIToasts", UIParent)
	holder:SetSize(WIDTH, MIN_HEIGHT)
	holder:SetFrameStrata("HIGH")
	holder:SetMovable(true) -- the move mode's drag (StartMoving) needs nothing written then
	holder:EnableMouse(false)
	Place()
	return holder
end
Toasts.Holder = Holder

-- One toast at its slot: y along the growth from the anchor, rise below it (the arrive lift still to go).
local function Anchor(frame)
	local i = info[frame]
	if not (i and holder) then return end
	frame:ClearAllPoints()
	if Grow() == "down" then
		-- growing down the newest comes from the anchor's side: its lift starts above its slot
		local y = (i.y or 0) - (i.rise or 0)
		frame:SetPoint("TOP", holder, "TOP", 0, y ~= 0 and -y or 0)
	else
		frame:SetPoint("BOTTOM", holder, "BOTTOM", 0, (i.y or 0) - (i.rise or 0))
	end
end

-- A toast hidden while the screen was (Alt-Z, a cinematic) fired no OnHide: it leaves here. Only one seen shown since
-- its push (an owner may push its frame just before it shows it).
local function Prune()
	for index = #stack, 1, -1 do
		local frame = stack[index]
		local i = info[frame]
		if frame:IsShown() then
			if i then i.seen = true end
		elseif not i or i.seen then
			table.remove(stack, index)
			Motion.Stop(frame, "toastSlot")
			Motion.Stop(frame, "toastRise")
			if i then i.y, i.rise, i.sliding = nil, 0, nil end
			ScaleFrame(frame, 1)
		end
	end
end

local function Layout(instant)
	Prune()
	local h = Holder()
	local still = instant or InCombat()
	local at, width = 0, WIDTH
	local k = Scale()
	for _, frame in ipairs(stack) do
		local i = info[frame]
		ScaleFrame(frame, k) -- the holder's scale: its slots are in the same units
		local target = at
		if i.y == nil or still then
			Motion.Stop(frame, "toastSlot")
			i.y, i.sliding = target, nil
			Anchor(frame)
		elseif i.y ~= target then
			local from = i.y
			-- The pointer on a toast that moves away: a secure click layer over it would stay where it was.
			if ns.Widgets and ns.Widgets.HideClickLayer and frame.IsMouseOver and frame:IsMouseOver() then ns.Widgets.HideClickLayer() end
			i.sliding = true
			Motion.Run(frame, "toastSlot", SLIDE, 0, function(p)
				i.y = from + (target - from) * p
				Anchor(frame)
			end, function() i.sliding = nil end, Motion.EaseOut)
		else
			Anchor(frame)
		end
		at = at + (Num(frame:GetHeight()) or MIN_HEIGHT) + GAP
		width = math.max(width, Num(frame:GetWidth()) or 0)
	end
	-- Sized to the stack from its anchor edge (the move mode's box wraps it); the anchor itself never moves.
	h:SetSize(width, math.max(MIN_HEIGHT, at - GAP))
	-- Blizzard's alerts "with SpookieUI's toasts" stand beside the area (UI/GameAlerts.lua): placed again from it.
	if ns.GameAlerts then ns.GameAlerts.Follow() end
end

--------------------------------------------------------------------------------
-- The stack
--------------------------------------------------------------------------------

local function IndexOf(frame)
	for index, f in ipairs(stack) do if f == frame then return index end end
	return nil
end

function Toasts.Remove(frame)
	local index = IndexOf(frame)
	if not index then return false end
	table.remove(stack, index)
	Motion.Stop(frame, "toastSlot")
	Motion.Stop(frame, "toastRise")
	local i = info[frame]
	if i then i.y, i.rise = nil, 0 end
	ScaleFrame(frame, 1)
	Layout()
	return true
end

-- Hidden by its owner (its fade ended, a click, the owner turning off): out of the stack. Hidden only with its parent
-- (Alt-Z, a cinematic) it keeps its slot: IsShown is still true then.
local function Watch(frame)
	if watched[frame] then return end
	watched[frame] = true
	frame:HookScript("OnHide", function(self)
		if not self:IsShown() then Toasts.Remove(self) end
	end)
	frame:HookScript("OnShow", function(self)
		local i = info[self]
		if i then i.seen = true end
	end)
end

local function Evict(frame)
	local i = info[frame]
	local evict = i and i.evict
	if type(evict) == "function" then
		local ok, err = pcall(evict, frame)
		if not ok then geterrorhandler()(err) end
	end
	if frame:IsShown() then frame:Hide() end
end

-- frame: the owner's own toast, shown (or about to be). opts: kind (a Toasts.Kind key), evict(frame) (the owner takes
-- it away at once when the stack is full; default Hide), rise (units it lifts into place, out of combat), riseTime.
-- A frame already in the stack comes to the front. Returns the frame.
function Toasts.Push(frame, opts)
	if type(frame) ~= "table" or not frame.SetPoint then return nil end
	opts = opts or {}
	Holder()
	Watch(frame)
	-- One layer for the whole area: HIGH, as the holder (a notice tip comes in DIALOG, Hook.Tip). Its move-mode box is
	-- HIGH too, so Blizzard's Edit Mode window (DIALOG) stays above the area and its samples (2026-11-09 screenshot:
	-- the Toasts box and its samples covered the Edit Mode window's options).
	if frame.GetFrameStrata and frame:GetFrameStrata() ~= "HIGH" then frame:SetFrameStrata("HIGH") end
	local index = IndexOf(frame)
	if index then table.remove(stack, index) end
	Motion.Stop(frame, "toastSlot")
	Motion.Stop(frame, "toastRise")
	local i = info[frame] or {}
	info[frame] = i
	i.kind, i.evict, i.y, i.rise, i.seen = opts.kind, opts.evict, nil, 0, frame:IsShown() and true or false
	table.insert(stack, 1, frame)
	while #stack > MAX do
		local oldest = table.remove(stack)
		local old = info[oldest]
		if old then old.y, old.rise = nil, 0 end
		ScaleFrame(oldest, 1)
		Motion.Stop(oldest, "toastSlot")
		Motion.Stop(oldest, "toastRise")
		Evict(oldest)
	end
	Layout()
	local rise = Num(opts.rise)
	if rise and rise > 0 and not InCombat() and not Motion.reduced then
		i.rise = rise
		Anchor(frame)
		Motion.Run(frame, "toastRise", opts.riseTime or 0.2, 0, function(p)
			i.rise = rise * (1 - p)
			Anchor(frame)
		end, nil, Motion.EaseOut)
	end
	return frame
end

function Toasts.Stack() return stack end -- read only (the harness, the self-test)
-- Moving to its slot now: an owner's secure click layer (Widgets.MicroLayer ready) is not laid over it then - the layer
-- is placed by the rectangle at the pointer's enter and would stay there while the toast moves on.
function Toasts.Sliding(frame) return info[frame] ~= nil and info[frame].sliding == true end
-- A toast's own secure layer may be laid: not while it slides, not over a move-mode sample.
function Toasts.LayerReady(frame) return not sampling and not Toasts.Sliding(frame) end
function Toasts.KindOf(frame) return info[frame] and info[frame].kind end
function Toasts.Grow() return Grow() end
function Toasts.Moved() return SavedPoint() ~= nil end

-- The settings changed (General's Refresh: Grow, Reset, a profile): the anchor and every slot again, at once.
function Toasts.Refresh()
	if not holder then return end
	Place()
	Layout(true)
end

--------------------------------------------------------------------------------
-- Kinds: who can show a toast here, whether it can now, and its sample for the move mode
--------------------------------------------------------------------------------

-- key, def = { label, order (oldest first in the sample stack), on() (its own switch on), sample(on) (a quiet stand-in
-- pushed and held while on; false takes it away) }.
function Toasts.Kind(key, def)
	if type(key) ~= "string" or type(def) ~= "table" or type(def.on) ~= "function" then
		error("Toasts.Kind: needs a key and on()", 2)
	end
	def.key = key
	if not kinds[key] then kindOrder[#kindOrder + 1] = key end
	kinds[key] = def
	table.sort(kindOrder, function(a, b) return (kinds[a].order or 50) < (kinds[b].order or 50) end)
end
function Toasts.Kinds() return kinds, kindOrder end

local function Try(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, result = pcall(fn, ...)
	if not ok then geterrorhandler()(result) return nil end
	return result
end

function Toasts.KindOn(key)
	local kind = kinds[key]
	return kind ~= nil and Try(kind.on) and true or false
end

function Toasts.AnyOn()
	for _, key in ipairs(kindOrder) do
		if Toasts.KindOn(key) then return true end
	end
	return false
end

-- The sample stack (the move mode): every kind that is on, oldest first, so the level-up toast stands at the anchor.
function Toasts.Samples(on)
	on = on and true or false
	if on == sampling then return end
	sampling = on
	for _, key in ipairs(kindOrder) do
		local kind = kinds[key]
		if not on or Toasts.KindOn(key) then Try(kind.sample, on) end
	end
	if holder then Layout(true) end
end

--------------------------------------------------------------------------------
-- Moving
--------------------------------------------------------------------------------

-- After a drop or a nudge (the move mode placed the holder's centre): its anchor edge into toastPoint, placed again.
local function Save()
	local db = Settings()
	local rect = ns.MoveMode and ns.MoveMode.Rect(Holder())
	if db and rect then
		local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
		local x = rect.l + rect.w / 2 - W / 2
		local y = (Grow() == "down" and rect.b + rect.h or rect.b) - H / 2
		db.toastPoint = { math.floor(x + 0.5), math.floor(y + 0.5) }
	end
	Place()
	Layout(true) -- (Blizzard's alerts beside the area follow: Layout)
end
Toasts.Save = Save

-- General > Toasts > Move: the move mode with the area chosen (its sample stack up).
function Toasts.Move()
	local MoveMode = ns.MoveMode
	if not MoveMode then return false end
	if not Toasts.AnyOn() then
		ns.Print("no toast is on: turn one on (the level-up toast, drop alerts, the rare alert) to place the toast area.")
		return false
	end
	if MoveMode.IsActive() then MoveMode.Choose("toasts") return true end
	return MoveMode.Enter("own", "toasts")
end

function Toasts.Reset()
	if InCombat() then return end
	ns.SetOption("launchers", "toastPoint", false)
	Toasts.Refresh()
end

-- Every text PlaceNote can say (the options row measures its note column by them: UI/Panel.lua NoteRoom).
Toasts.PLACE_NOTES = { "Moved", "Default place" }
function Toasts.PlaceNote() return SavedPoint() and Toasts.PLACE_NOTES[1] or Toasts.PLACE_NOTES[2] end

-- The one move mode: the holder over its sample stack, saved as its anchor (toastPoint). Its default centre is the
-- level-up toast at Blizzard's first alert spot on a 768-high screen (148 + 89 / 2 - 384).
ns.MoveMode.Register("toasts", {
	label = "Toasts", module = "launchers", keys = { "toastPoint" }, default = { 0, 60 + 89 / 2 },
	-- a generic Size (0.99.112): every toast in the area at that scale, around the area's anchor
	quick = { "toastGrow", { key = "toastScale", label = "Size" } }, size = "toastScale",
	-- Its box over the samples (all HIGH in the area, Toasts.Push): grabbing the stack drags it, never clicks a sample;
	-- HIGH at level 1000 keeps it over them and under Blizzard's Edit Mode window (DIALOG).
	strata = "HIGH",
	enabled = function() return Toasts.AnyOn() end,
	frame = Holder,
	sample = Guard(function(on) Toasts.Samples(on) end),
	save = Save,
	apply = function() Toasts.Refresh() end,
})
