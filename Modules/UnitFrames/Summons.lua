-- Unit frames > Summon timers: the rings under the player frame for what you summon that the game tracks as a totem
-- slot (a Hunter's Summon Hawk on Forever, a Shaman's totems), as rings of our own that can be moved (Move mode) and
-- sized (the user, 2026-11-06: "...").
--
-- Why our own (read 2026-11-06 in references/wow-ui-source-forever, Blizzard_UnitFrame/Mainline/TotemFrame.xml/.lua):
--   * Blizzard's rings are TotemFrame, a PlayerBottomManagedFrame laid out inside PlayerFrame's bottom container (no
--     Edit Mode system): moving or hiding it from addon code would run that container's layout in our execution.
--   * So it is never moved, hidden or reparented: while ours are on it is see-through (SetAlpha 0, which runs no
--     layout) and its buttons take no mouse (one frame after each PLAYER_TOTEM_UPDATE, when Blizzard's Update has
--     acquired them; no hook on TotemFrame:Update - rulebook). Off again: alpha 1 and the mouse back.
--   * The look is Blizzard's TotemButtonTemplate's: the round icon (CircleMask), the ring art
--     (UI-HUD-UnitFrame-TotemFrame, 30 for a 22 icon), a dark reversed swipe and the time under it. Sized as a whole.
--   * No right-click dismiss: DestroyTotem is protected (Blizzard's button calls it from secure code); ours would need
--     secure buttons, which cannot be shown or hidden in combat, when summons come and go.
-- APIs (TotemDocumentation.lua): GetTotemInfo(slot) -> haveTotem, name, startTime, duration, icon; GetTotemTimeLeft;
-- PLAYER_TOTEM_UPDATE. Secret when the slot is secret (SecretWhenTotemSlotSecret) - in a fight every slot is (probe
-- 2026-11-07, "Secret slots" below): a secret is never read, only handed to the widgets.
-- The time is redrawn by a ticker that runs only while a ring shows (rulebook 10.4: no OnUpdate).

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "summons"
local db

local Guard = ns.Guard("summon timers")
local issecretvalue = issecretvalue or function() return false end

local SLOTS = 4 -- MAX_TOTEMS (Blizzard_FrameXMLBase/Constants.lua)
local TICK = 0.25
local RING_ART = "UI-HUD-UnitFrame-TotemFrame"
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local SAMPLE_ICON = "Interface\\Icons\\Ability_Hunter_Pet_Owl" -- a bird for the stand-ins
local SAMPLE = { { left = 18, length = 30 }, { left = 3, length = 30 } } -- Move mode's two stand-in hawks

local holder, ticker
local rings = {}
local active = {} -- ring index -> slot, in slot order, this update
local sampling, testing, unlocked = false, false, false
local function Moving() return sampling or testing or unlocked end

--------------------------------------------------------------------------------
-- Rings
--------------------------------------------------------------------------------

local function TimeText(left)
	if left >= 60 then return ("%d m"):format(math.ceil(left / 60)) end
	return ("%d s"):format(math.ceil(left))
end

local function NewRing(index)
	local ring = CreateFrame("Frame", nil, holder)
	ring:EnableMouse(true)
	ring.icon = ring:CreateTexture(nil, "BACKGROUND", nil, 2)
	ring.mask = ring:CreateMaskTexture()
	ring.mask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	ring.mask:SetAllPoints(ring.icon)
	ring.icon:AddMaskTexture(ring.mask)
	ring.cooldown = CreateFrame("Cooldown", nil, ring, "CooldownFrameTemplate")
	ring.cooldown:SetAllPoints(ring.icon)
	ring.cooldown:SetReverse(true)
	ring.cooldown:SetHideCountdownNumbers(true)
	ring.cooldown:SetDrawEdge(false)
	ring.cooldown:SetSwipeTexture(MASK)
	ring.cooldown:SetSwipeColor(0, 0, 0, 0.65)
	ring.art = ring:CreateTexture(nil, "OVERLAY")
	ring.art:SetAtlas(RING_ART)
	ring.time = ring:CreateFontString(nil, "OVERLAY")
	Style.SetFont(ring.time, Style.GAME_FONT, 10, "OUTLINE") -- a font before any SetText (rulebook 5.3)
	ring.time:SetWordWrap(false)
	ring:SetScript("OnEnter", function(self)
		if not self.slot or not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
		pcall(GameTooltip.SetTotem, GameTooltip, self.slot)
		GameTooltip:Show()
	end)
	ring:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	ring:Hide()
	rings[index] = ring
	return ring
end

-- One ring's size and text place: the ring art at db.size, the icon 22/30 of it, offset as Blizzard's (1, -1.5 of 30).
local function SizeRing(ring)
	local size = db.size
	local icon = size * 22 / 30
	ring:SetSize(size, size)
	ring.art:ClearAllPoints()
	ring.art:SetSize(size, size)
	ring.art:SetPoint("CENTER", ring, "CENTER", size / 30, -1.5 * size / 30)
	ring.icon:ClearAllPoints()
	ring.icon:SetSize(icon, icon)
	ring.icon:SetPoint("CENTER")
	Style.SetFont(ring.time, db.font, db.timeSize, Style.Flags(db.timeOutline))
	ring.time:ClearAllPoints()
	if db.timePlace == "center" then
		ring.time:SetPoint("CENTER", ring.icon, "CENTER", 0, 0)
	else
		ring.time:SetPoint("TOP", ring, "BOTTOM", 0, 2)
	end
	ring.time:SetShown(db.timePlace ~= "off")
end

-- The rings in a row from the corner the row grows from; the holder is as large as the shown rings (one ring when none).
local GROW = { right = { "TOPLEFT", 1, 0 }, left = { "TOPRIGHT", -1, 0 }, down = { "TOPLEFT", 0, -1 }, up = { "BOTTOMLEFT", 0, 1 } }
local function Arrange(count)
	local grow = GROW[db.grow] or GROW.right
	local size, gap = db.size, db.spacing
	local extra = db.timePlace == "below" and (db.timeSize + 2) or 0 -- room for the time under a ring
	local stepX, stepY = grow[2] * (size + gap), grow[3] * (size + gap + extra)
	for index = 1, count do
		local ring = rings[index]
		ring:ClearAllPoints()
		ring:SetPoint(grow[1], holder, grow[1], (index - 1) * stepX, (index - 1) * stepY)
	end
	local n = math.max(1, count)
	local across = grow[2] ~= 0
	holder:SetSize(across and (n * size + (n - 1) * gap) or size,
		across and (size + extra) or (n * (size + extra) + (n - 1) * gap))
end

--------------------------------------------------------------------------------
-- The slots
--------------------------------------------------------------------------------

local function Tick()
	local any = false
	for index, slot in ipairs(active) do
		local ring = rings[index]
		if slot == 0 then -- a stand-in: its time is written once, its swipe runs by itself (no ticker for it)
			ring.time:SetText(TimeText(SAMPLE[index].left))
		else
			-- The time left is plain out of a fight and secret in one, whatever the ring was drawn from: a ring drawn
			-- before the pull meets a secret here too (audit 2026-11-11: it wrote "" and the ticker stopped, so the
			-- time stayed empty after the fight as well). A secret is formatted by the widget itself, never read here
			-- (rulebook 13: SetFormattedText takes a secret number); it ticks while the ring shows -
			-- PLAYER_TOTEM_UPDATE takes the ring away.
			local left = GetTotemTimeLeft and GetTotemTimeLeft(slot)
			if issecretvalue(left) then
				pcall(ring.time.SetFormattedText, ring.time, "%.0f s", left)
				any = true
			elseif type(left) == "number" and left > 0 then
				ring.time:SetText(TimeText(left))
				any = true
			else
				ring.time:SetText("")
			end
		end
	end
	if not any and ticker then ticker:Cancel() ticker = nil end
end

local function StartTicker()
	if ticker then return end
	ticker = C_Timer.NewTicker(TICK, Guard(Tick))
end

-- Secret slots (GetTotemInfo is SecretWhenTotemSlotSecret). /spookie probe summons in game, 2026-11-07, a Hunter in a
-- fight: every slot's haveTotem, startTime and duration SECRET; the never-used slots' name and icon nil; a Hawk that
-- is out: name and icon SECRET; a Hawk that has gone: name SECRET, icon nil. 0.99.51-0.99.64 skipped every secret
-- slot (no rings in a fight); 0.99.65 drew all four and hid the empty ones with SetAlphaFromBoolean(have) (empty rings);
-- 0.99.66 took "a name came back" as filled, which kept a gone Hawk's ring without a time (the user, 2026-11-07: "..."). So: a slot is filled while its icon comes back (a secret or a
-- value - never compared: issecretvalue first; nil = empty or gone); the icon goes straight to SetTexture (secrets
-- allowed), the time is formatted by the FontString from GetTotemTimeLeft (Tick), and the swipe is tried from
-- GetTotemDuration's duration object (SetCooldownFromDurationObject; whether it took is kept in ring.swipe for the probe).
local function SecretSwipe(ring, slot)
	local dur = GetTotemDuration and GetTotemDuration(slot)
	ring.swipe = "no duration object"
	pcall(ring.cooldown.Clear, ring.cooldown) -- no swipe left from an earlier summon
	if not dur then return end
	local ok, err = pcall(ring.cooldown.SetCooldownFromDurationObject, ring.cooldown, dur, true)
	ring.swipe = ok and "set" or ("error: " .. tostring(err))
end
local function PlainRing(ring)
	ring.secret, ring.swipe, ring.iconFrom = nil, nil, nil
	ring:SetAlpha(1)
end

local function Update()
	if not (holder and db) then return end
	local shown = db.enabled or testing
	wipe(active)
	if shown then
		local secret = false
		for slot = 1, SLOTS do
			local have, _, start, duration, icon = GetTotemInfo(slot)
			if issecretvalue(have) or issecretvalue(start) or issecretvalue(duration) or issecretvalue(icon) then secret = true break end
		end
		for slot = 1, SLOTS do
			local have, _, start, duration, icon = GetTotemInfo(slot)
			if secret then
				-- filled while its icon comes back (issecretvalue first, so a secret is never compared); nil = empty or gone
				if issecretvalue(icon) or icon ~= nil then
					local index = #active + 1
					active[index] = slot
					local ring = rings[index] or NewRing(index)
					ring.slot, ring.secret = slot, true
					ring:SetAlpha(1)
					ring.icon:SetTexture(icon)
					ring.iconFrom = "its own"
					SecretSwipe(ring, slot)
				end
			elseif have and type(duration) == "number" and duration > 0 then
				local index = #active + 1
				active[index] = slot
				local ring = rings[index] or NewRing(index)
				ring.slot = slot
				PlainRing(ring)
				ring.icon:SetTexture(icon)
				ring.cooldown:SetCooldown(start, duration)
			end
		end
		if #active == 0 and Moving() then
			for index = 1, #SAMPLE do
				active[index] = 0
				local ring = rings[index] or NewRing(index)
				ring.slot = nil
				PlainRing(ring)
				ring.icon:SetTexture(SAMPLE_ICON)
				ring.cooldown:SetCooldown(GetTime() - (SAMPLE[index].length - SAMPLE[index].left), SAMPLE[index].length)
			end
		end
	end
	for index, ring in ipairs(rings) do
		if active[index] then SizeRing(ring) end
		ring:SetShown(active[index] ~= nil)
	end
	Arrange(#active)
	holder:SetShown(#active > 0)
	if #active > 0 then
		Tick()
		if active[1] ~= 0 then StartTicker() end
	elseif ticker then
		ticker:Cancel()
		ticker = nil
	end
end

--------------------------------------------------------------------------------
-- Blizzard's rings: see-through while ours are on (header)
--------------------------------------------------------------------------------

local quiet, quietFrame = false, nil
local function QuietButtons(mouse)
	local frame = _G.TotemFrame
	local pool = frame and frame.totemPool
	if type(pool) ~= "table" or type(pool.EnumerateActive) ~= "function" then return end
	local ok, iter, state, start = pcall(pool.EnumerateActive, pool)
	if not ok or type(iter) ~= "function" then return end
	local count = 0
	for button in iter, state, start do
		count = count + 1
		if count > SLOTS * 2 then break end -- a pool holds one button per slot; never more
		if type(button) == "table" and type(button.EnableMouse) == "function" then button:EnableMouse(mouse) end
	end
end

local function QuietBlizzard(on)
	local frame = _G.TotemFrame
	if not frame or (frame.IsForbidden and frame:IsForbidden()) then return end
	if on == quiet and frame == quietFrame then return end
	quiet, quietFrame = on, frame
	pcall(frame.SetAlpha, frame, on and 0 or 1) -- not protected (TotemFrame.xml), but never an error over a look
	QuietButtons(not on)
	-- The buttons Blizzard's TotemFrame:Update acquires for a new summon: their mouse taken one frame after our own
	-- PLAYER_TOTEM_UPDATE (the events frame below). 0.99.51-0.99.63 did it with hooksecurefunc(TotemFrame, "Update"),
	-- a hook on a Blizzard Lua method - forbidden since 0.87.13 (rulebook: Blizzard's own calls to a hooked method
	-- can fail with "attempt to call a nil value"); removed 2026-11-07.
end
local function QuietLater()
	if quiet then C_Timer.After(0, Guard(function() if quiet then QuietButtons(false) end end)) end
end

--------------------------------------------------------------------------------
-- Place
--------------------------------------------------------------------------------

-- No saved place: over the player frame's bars (0.99.234); before that where Blizzard's rings sit, under the pet frame's left end, else under the
-- player frame. Anchoring ours to theirs only reads their position.
local SUMMON_GAP = 46 -- over the name box (about 20) and the combat timer above it (about 20)
local function Place()
	holder:ClearAllPoints()
	local point = db.point
	local corner = (GROW[db.grow] or GROW.right)[1]
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		holder:SetPoint(corner, UIParent, "BOTTOMLEFT", point[1], point[2])
		return
	end
	local pet, player = _G.PetFrame, _G.PlayerFrame
	-- 0.99.234 (the user 2026-11-25, screenshot): centred over the player frame's bars, a little above its name box and
	-- the combat timer; anchored to the bars, so it follows the player frame wherever it is moved or scaled to.
	local function Sub(t, key) local v = type(t) == "table" and rawget(t, key) or nil return type(v) == "table" and v or nil end
	local bars = Sub(Sub(Sub(player, "PlayerFrameContent"), "PlayerFrameContentMain"), "HealthBarsContainer")
	local okBars, placed = pcall(function() return bars ~= nil and bars.GetLeft ~= nil and bars:GetLeft() ~= nil end)
	-- The pet frame only while it is shown and placed: without a pet (a mage) it may never have been laid out, and a
	-- point on a frame with no rect put the rings in the screen's top left corner (the user, 2026-11-23, Reset).
	local okShown, shown = pcall(function() return pet and pet:IsShown() and pet:GetLeft() ~= nil end)
	if okBars and placed == true then
		holder:SetPoint("BOTTOM", bars, "TOP", 0, SUMMON_GAP)
	elseif okShown and shown == true then
		holder:SetPoint("TOPLEFT", pet, "BOTTOMLEFT", -6, -4)
	elseif player then
		holder:SetPoint("TOPLEFT", player, "BOTTOMLEFT", 90, 0)
	else
		holder:SetPoint("CENTER", UIParent, "CENTER", -300, 120)
	end
end

-- Kept as the corner the row grows from, from the screen's bottom left: a ring more or less never moves the first one.
local function SavePosition()
	local corner = (GROW[db.grow] or GROW.right)[1]
	local x = corner:find("RIGHT") and holder:GetRight() or holder:GetLeft()
	local y = corner:find("BOTTOM") and holder:GetBottom() or holder:GetTop()
	if not (x and y) then return end
	db.point = { x, y }
end

local function Layout()
	if not holder then return end
	QuietBlizzard(db.enabled and true or false)
	Place()
	holder:SetMovable(true)
	holder:EnableMouse(unlocked)
	holder.box:SetShown(Moving())
	Update()
end

-- The rings are read again when a summon changes, at a login or zone, and when a fight ends: the slots are plain again
-- then (in the fight they were secret), so the times go back to "3 m" from the widget's own "178 s".
local EVENTS = { "PLAYER_TOTEM_UPDATE", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }

local function Build()
	holder = CreateFrame("Frame", nil, UIParent)
	holder:SetFrameStrata("LOW")
	holder:SetClampedToScreen(true)
	holder:SetSize(30, 30)
	holder:RegisterForDrag("LeftButton")
	holder:SetScript("OnDragStart", function(self) if unlocked then self:StartMoving() end end)
	holder:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		SavePosition()
		Layout()
	end))
	-- Only while it can be moved: a faint box shows what to grab.
	holder.box = Style.Solid(holder, "BACKGROUND", "bg", 0.5)
	holder.box:SetPoint("TOPLEFT", -3, 3)
	holder.box:SetPoint("BOTTOMRIGHT", 3, -3)
	holder.box:Hide()
	holder:Hide()
	local events = CreateFrame("Frame")
	for _, event in ipairs(EVENTS) do events:RegisterEvent(event) end
	events:SetScript("OnEvent", Guard(function() if db then Update() QuietLater() end end))
	holder.events = events
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Start(settings)
	db = settings
	if not holder then Build() end
end

local function Refresh(settings)
	db = settings
	if not holder then
		if not db.enabled then return end
		Build()
	end
	if not db.enabled and not testing then
		-- off: nothing of ours listens or shows, Blizzard's rings are themselves again
		holder.events:UnregisterAllEvents()
		QuietBlizzard(false)
		holder:Hide()
		if ticker then ticker:Cancel() ticker = nil end
		return
	end
	for _, event in ipairs(EVENTS) do holder.events:RegisterEvent(event) end
	Layout()
end

ns.RegisterModule(MODULE_ID, {
	group = "Unit frames",
	title = "Summon timers",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		size = 30, -- the ring art's size (Blizzard's: 30, its icon 22)
		spacing = 2,
		grow = "right", -- "right", "left", "down", "up": where the next ring goes
		timePlace = "below", -- "below", "center", "off"
		font = Style.GAME_FONT, timeSize = 10, timeOutline = "thin",
		point = false, -- false: centred over the player frame's bars; else { x, y } of the first ring's corner
	},
	Start = Start,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

-- Test mode: two stand-in hawks while the page is open, even when the module is off.
ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		db = db or ns.GetDB(MODULE_ID)
		if db and not holder then Build() end
		if db then Layout() end
	end,
	Stop = function()
		testing = false
		if db then Refresh(db) end
	end,
	Shown = function() return (testing and holder ~= nil and holder:IsShown()) and true or false end,
}

-- The one move mode (UI/MoveMode.lua): the rings (two stand-ins when nothing is summoned), kept by the corner they
-- grow from (db.point).
ns.MoveMode.Register("summons", {
	quick = { "size", "grow", "spacing" }, size = "size",
	label = "Summon timers", module = MODULE_ID, keys = { "point" }, default = { -380, 120 },
	frame = function() return holder end,
	sample = function(on)
		sampling = on and true or false
		if db and holder then Layout() end
	end,
	save = function()
		if not (db and holder) then return end
		SavePosition()
		Layout()
	end,
})

local function On(settings) return settings.enabled end

ns.modules[MODULE_ID].page = {
	search = "summon hawk totem totems guardian timers rings ring",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = On,
			tip = "Drag the rings where you want them; Lock keeps them there.", moveMode = true,
			onClick = function()
				unlocked = not unlocked
				if db then Layout() end
			end },
	},
	footer = "What you summon that the game times (Summon Hawk, totems)  \194\183  Right-click a row for its default",
	sections = {
		{ title = "Summon timers", rows = {
			{ "size", "spacing" },
			{ "grow" },
			{ "Position" },
		}, options = {
			{ key = "size", label = "Size", type = "slider", min = 18, max = 64, step = 1, dependsOn = "enabled",
				tip = "How large each ring is. Blizzard's are 30." },
			{ key = "spacing", label = "Spacing", type = "slider", min = -6, max = 20, step = 1, dependsOn = "enabled",
				tip = "The room between two rings." },
			{ key = "grow", label = "Next ring", type = "choice", dependsOn = "enabled",
				choices = { { value = "right", label = "Right" }, { value = "left", label = "Left" }, { value = "down", label = "Down" }, { value = "up", label = "Up" } },
				tip = "Where a second summon's ring goes." },
			{ label = "Position", type = "button", text = "Reset", tip = "Back under the pet frame, where Blizzard's rings are.",
				onClick = function()
					local settings = db or ns.GetDB(MODULE_ID)
					if not settings then return end
					settings.point = false
					if db and holder then Layout() end
				end },
		} },
		{ title = "Summon time", options = {
			{ key = "timePlace", label = "Time", type = "choice", dependsOn = "enabled",
				choices = { { value = "below", label = "Below" }, { value = "center", label = "On the ring" }, { value = "off", label = "Off" } },
				tip = "Below: under the ring, as Blizzard's. On the ring: over the icon." },
			{ key = "font", label = "Font", type = "select", width = 120, choices = Style.GetFonts, dependsOn = "enabled",
				with = {
					{ key = "timeSize", label = "Size", type = "slider", min = 6, max = 24, step = 0.5, dependsOn = "enabled" },
					{ key = "timeOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled" },
				} },
		} },
	},
}

-- docs/harness/summons.lua reads the rings through this.
ns.Summons = {
	Holder = function() return holder end,
	Rings = function() return rings end,
	Active = function() return active end,
	Quiet = function() return quiet end,
	Update = Update,
	Tick = Tick,
}

-- /spookie probe summons (report 2026-11-07: "my summons don't show at all after I moved them"): the settings, the
-- holder's place and state, each totem slot as the game gives it, and Blizzard's rings.
local function Probe()
	local P = ns.Print
	local settings = db or ns.GetDB(MODULE_ID)
	local point = settings and settings.point
	P(("summons probe: enabled %s, point %s, grow %s, testing %s, sampling %s, unlocked %s"):format(
		tostring(settings and settings.enabled), type(point) == "table" and ("%.1f, %.1f"):format(point[1] or -1, point[2] or -1) or tostring(point),
		tostring(settings and settings.grow), tostring(testing), tostring(sampling), tostring(unlocked)))
	P(("  screen (UIParent) %.0f x %.0f, scale %.3f"):format(UIParent:GetWidth() or 0, UIParent:GetHeight() or 0, UIParent:GetEffectiveScale() or 0))
	if not holder then P("  holder: not built") else
		local l, b, w, h = holder:GetRect()
		P(("  holder: shown %s, visible %s, alpha %.2f, rect %s, points %d, events %s"):format(tostring(holder:IsShown()), tostring(holder:IsVisible()),
			holder:GetAlpha() or -1, l and ("%.0f,%.0f %.0fx%.0f"):format(l, b, w, h) or "none", holder:GetNumPoints() or 0,
			tostring(holder.events and holder.events:IsEventRegistered("PLAYER_TOTEM_UPDATE"))))
	end
	for slot = 1, SLOTS do
		local ok, have, name, start, duration, icon = pcall(GetTotemInfo, slot)
		local function S(v) if issecretvalue(v) then return "SECRET" end return tostring(v) end
		P(("  slot %d: ok %s, have %s, name %s, start %s, duration %s, icon %s"):format(slot, tostring(ok), S(have), S(name), S(start), S(duration), S(icon)))
	end
	P(("  active rings now: %d"):format(#active))
	for index, slot in ipairs(active) do
		local ring = rings[index]
		P(("  ring %d: slot %s, secret %s, icon from %s, swipe %s, alpha %.2f, time text %s"):format(index, tostring(slot),
			tostring(ring.secret), tostring(ring.iconFrom), tostring(ring.swipe), ring:GetAlpha() or -1,
			issecretvalue(ring.time:GetText()) and "SECRET (drawn)" or tostring(ring.time:GetText())))
	end
	local totem = _G.TotemFrame
	if totem then P(("  Blizzard TotemFrame: shown %s, alpha %.2f (0 = see-through while ours are on)"):format(tostring(totem:IsShown()), totem:GetAlpha() or -1)) end
end
if ns.Slash and ns.Slash.Probe then
	ns.Slash.Probe("summons", Guard(Probe), "summon timers: settings, place, totem slots", "summonprobe")
end
