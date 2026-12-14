-- The nameplate used by previews, and the style chooser that greets the Cast bar page: one row per style in
-- CastTimer.styles, each with a live sample cast in that style. Picking one applies it and the page takes over.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local S = {}
ns.CastTimerStyles = S

local MODULE_ID = "castTimer"

--------------------------------------------------------------------------------
-- Plate metrics: how large a real nameplate is on screen. The one source every preview takes its sizes, scales,
-- opacities and spacing from, so a preview shows what the game draws.
--
-- Screen size of one plate unit = base x g x s
--   base  the effective scale of the real plates' parent. Real plates hang on the world, not on UIParent, so the
--         UI scale does not reach them (and our options window does follow it: that difference is why previews were
--         the wrong size). Measured from a real plate when one is on screen (plate:GetParent():GetEffectiveScale(),
--         kept as a ratio to WorldFrame's so it follows later UI or display changes); else WorldFrame's own.
--   g     a global factor: 1 unless the real plates' own scales fall outside what the cvars allow (see Calibrate).
--   s     the plate's own scale (the game's cvars): nameplateMaxScale close by, nameplateMinScale far away, and
--         nameplateSelectedScale on top of that for your target.
-- A preview plate in a frame of ours is drawn at SetScale(base x g x s / frame:GetEffectiveScale()).
--
-- Plate units (Blizzard_NamePlates.lua, Forever's Camelot constants): the plate is C_NamePlate.GetNamePlateSize()
-- (UpdateNamePlateSize :628, with the Health bar page's width and height factors), its bars NamePlateSetupOptions
-- (UpdateNamePlateOptions :551): cast bar at the bottom, the gap, the health bar above it, inset by insetWidth on
-- both sides (Blizzard_NamePlateUnitFrame.lua UpdateAnchors :686-708).
--
-- Stacking is the engine's (C++). What the source says: Blizzard tells it one size per plate ("C++ needs to know the
-- size of the nameplates", :633) and never calls SetStackingBoundsFrame (its only Lua definition is the no-op at
-- :713); the cvars' help: "Percentage amount for vertical/horizontal overlap of nameplates". The rule used: two plates
-- of one stacking type whose centres are less than (plate width x nameplateOverlapH x s) apart sideways are kept
-- (H x nameplateOverlapV x s) apart vertically. H is measured from real plates pushed together (Calibrate) when the
-- world shows some; until then the model: the bars' extent (cast bar + gap + health bar), which matched the in-game
-- screenshot of 2026-09-28 (Block, Medium) where the full plate height (with its aura row) did not.
--------------------------------------------------------------------------------

local M = {}
ns.PlateMetrics = M

-- Blizzard's own numbers for a client whose tables cannot be read (Camelot/Blizzard_NamePlateConstants.lua: the
-- Block style at Medium, Forever's default look).
local BLIZZARD = { width = 190, health = 20, cast = 16, gap = 2, inset = 12, level = 23, nameFont = 14, nameGap = 2, aura = 25 }
local SANE_SCALE = { 0.05, 20 } -- an effective scale outside this is a failed read, not a setting
local AGREE = 0.04 -- measured values within 4% of each other are one value
local STACK_RANGE = { 0.5, 1.5 } -- a measured H must lie between half the bars' extent and 1.5 plate heights

local function Number(value, fallback)
	if type(value) ~= "number" or (issecretvalue and issecretvalue(value)) then return fallback end
	if value ~= value or value == math.huge or value == -math.huge then return fallback end
	return value
end

local function CVar(name, fallback)
	local ok, value = pcall(GetCVar, name)
	if not ok or (type(value) ~= "string" and type(value) ~= "number") then return fallback end
	return Number(tonumber(value), fallback)
end

local function Forbidden(frame)
	if type(frame) ~= "table" then return true end
	local ok, forbidden = pcall(frame.IsForbidden, frame)
	return not ok or forbidden == true
end

-- The numbers a frame's getter answers (nil for a forbidden frame, a failed call or a secret value).
local function Ask(frame, method)
	if Forbidden(frame) then return end
	local ok, a, b = pcall(frame[method], frame)
	if not ok then return end
	return Number(a), Number(b)
end

local function Index(frame, key) return frame[key] end

local function Field(frame, key)
	if Forbidden(frame) then return end
	local ok, value = pcall(Index, frame, key)
	if ok then return value end
end

local function Median(list)
	if #list == 0 then return end
	table.sort(list)
	local middle = math.floor((#list + 1) / 2)
	return #list % 2 == 1 and list[middle] or (list[middle] + list[middle + 1]) / 2
end

local function WorldScale()
	local world = Ask(WorldFrame, "GetEffectiveScale")
	if world and world > 0 then return world, "WorldFrame" end
	local ui = Ask(UIParent, "GetEffectiveScale")
	return ui and ui > 0 and ui or 1, "UIParent"
end

-- The Health bar page's height factor: it sets the bars' heights itself (Appearance.lua, "Bar heights").
local function HeightFactor()
	local db = ns.GetDB and ns.GetDB("nameplateAppearance")
	return db and db.enabled and Number(db.plateHeight, 100) / 100 or 1
end

local measured = {} -- this session: parentRatio, global, stack, stackKey, plates, pairs, done

-- base and g as last measured, kept across sessions (a record, ns.RECORDS): a preview opened before any real plate
-- is on screen uses them. The user, 2026-10-01: the previews opened large and shrank the moment the first friendly
-- plate showed (g measured below 1).
-- g only corrects how far the plates' drawn scale strays from the cvars; outside GLOBAL_RANGE it is a misread, never a
-- setting. 0.33.6 saved g = 0.0175, read from plates still fading in (drawn at a sliver of their size), and every
-- preview after a /reload was a dot. Such plates (PLATE_RANGE outside the cvar range) are not measured either.
local GLOBAL_RANGE, PARENT_RANGE, PLATE_RANGE = { 0.5, 2 }, { 0.2, 5 }, { 0.5, 2 }

local function Within(value, range)
	value = Number(value)
	if value and value >= range[1] and value <= range[2] then return value end
end

local function Saved()
	local db = ns.GetDB and ns.GetDB(MODULE_ID)
	if not db then return {} end
	if type(db.plateMetrics) ~= "table" then db.plateMetrics = {} end
	local saved = db.plateMetrics
	saved.parentRatio, saved.global = Within(saved.parentRatio, PARENT_RANGE), Within(saved.global, GLOBAL_RANGE)
	return saved
end

-- A new measurement replaces the known value only when it differs by more than AGREE: plates at other distances or
-- mid-tween read a little apart, and every replace redrew the previews a pixel off (2026-10-01).
local function Settle(known, new)
	if not known or math.abs(new / known - 1) > AGREE then return new end
	return known
end

-- Everything in plate units at s = 1.
local function Layout()
	local o = type(NamePlateSetupOptions) == "table" and NamePlateSetupOptions or {}
	local f = HeightFactor()
	local L = {}
	L.health = Number(o.healthBarHeight, BLIZZARD.health) * f
	L.cast = Number(o.castBarHeight, BLIZZARD.cast) * f
	L.gap = Number(o.castBarToHealthBarSpacing, BLIZZARD.gap)
	L.bars = L.cast + L.gap + L.health
	local ok, width, height = pcall(C_NamePlate.GetNamePlateSize)
	L.width = Number(ok and width, BLIZZARD.width)
	L.height = Number(ok and height, BLIZZARD.aura + BLIZZARD.health + BLIZZARD.cast)
	L.inset = Number(o.insetWidth, BLIZZARD.inset)
	L.content = math.max(1, L.width - 2 * L.inset) -- the bars' width
	-- Room around the health bar's centre: the bar or the level box, and a name above the bar for the styles that
	-- put it there (UpdateAnchors :746-771).
	local half = math.max(L.health, Number(o.playerLevelDiffHeight, BLIZZARD.level)) / 2
	local styles = type(NamePlateConstants) == "table" and NamePlateConstants.NAME_ANCHOR_STYLES
	local inside = type(styles) == "table" and styles.InsideHealthBar
	local nameAbove = o.unitNameAnchorStyle ~= nil and o.unitNameAnchorStyle ~= inside
	L.up = half + (nameAbove and (Number(o.healthBarFontHeight, BLIZZARD.nameFont) + Number(o.healthBarToNameAboveSpacing, BLIZZARD.nameGap)) or 0)
	L.down = half
	return L
end

local function StackKey(L)
	return ("%.1f:%.1f:%.1f"):format(L.width, L.height, L.bars)
end

-- The whole picture: plate units (Layout), base, g, the per-plate scales and opacities, the stacking numbers.
function M.Get()
	local L = Layout()
	local world, worldSource = WorldScale()
	local saved = Saved()
	local ratio = measured.parentRatio or Number(saved.parentRatio)
	L.base = world * (ratio or 1)
	L.baseSource = measured.parentRatio and "measured" or ratio and "saved" or worldSource
	L.global = measured.global or Number(saved.global) or 1
	local near = CVar("nameplateMaxScale", 1)
	L.scales = { near = near, far = CVar("nameplateMinScale", 0.8), target = CVar("nameplateSelectedScale", 1.2) * near }
	local nearAlpha = CVar("nameplateMaxAlpha", 1)
	L.alphas = { near = nearAlpha, far = CVar("nameplateMinAlpha", 0.6), target = CVar("nameplateSelectedAlpha", 1),
		occluded = nearAlpha * CVar("nameplateOccludedAlphaMult", 0.4) }
	L.overlapH, L.overlapV = CVar("nameplateOverlapH", 0.8), CVar("nameplateOverlapV", 1.1)
	if measured.stack and measured.stackKey == StackKey(L) then
		L.stack, L.stackSource = measured.stack, "measured"
	else
		L.stack, L.stackSource = L.bars, "model"
	end
	L.plates = measured.plates or 0
	return L
end

-- Plate units to a frame's own units: a plate at scale s inside `frame` is drawn at SetScale(M.ToPreview(frame) * s).
-- The scale the options window's preview fit gives the stage frame is on (UI/Panel.lua "Preview fit": the stage
-- carries fitPv), 1 off a stage: true size is worked out without it, and the fit's own shrink is said by the corner note.
local function FitScaleOf(frame)
	local at = frame
	for _ = 1, 12 do
		if type(at) ~= "table" then return 1 end
		if rawget(at, "fitPv") then
			local s = Ask(at, "GetScale")
			return (s and s > 0) and s or 1
		end
		local ok, parent = pcall(at.GetParent, at)
		at = ok and parent or nil
	end
	return 1
end

function M.ToPreview(frame, L)
	L = L or M.Get()
	local own = Ask(frame, "GetEffectiveScale")
	if not own or own <= 0 then own = 1 end
	return L.base * L.global / (own / FitScaleOf(frame))
end

-- Stacking, in plate units at scale s: how far apart sideways two plates may stand and still stack, and how far
-- apart vertically stacked plates are kept.
function M.StackReach(L, s) return L.width * L.overlapH * s end
function M.StackStep(L, s) return L.stack * L.overlapV * s end

-- One line per real plate on screen: its scales, size and screen position (screen units: coordinates x effective
-- scale). Everything read through Ask, so a forbidden plate or a secret value is skipped, never compared.
local function Unit(plate)
	local unit = Field(plate, "unitToken")
	if type(unit) ~= "string" then unit = Field(Field(plate, "UnitFrame"), "unit") end
	if type(unit) == "string" and not (issecretvalue and issecretvalue(unit)) then return unit end
end

-- fn(...)'s first result when it is a plain boolean, else nil (missing, throws, secret or another type).
local function CallBoolean(fn, ...)
	return ns.Plain((ns.Call(fn, ...)), "boolean")
end

function M.ReadPlates()
	local list = {}
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	if not ok or type(plates) ~= "table" then return list end
	for _, plate in ipairs(plates) do
		local eff = Ask(plate, "GetEffectiveScale")
		if eff and eff > 0 then
			local okParent, parent = pcall(plate.GetParent, plate)
			local parentEff = okParent and Ask(parent, "GetEffectiveScale") or nil
			local own = Ask(plate, "GetScale")
			local unitFrame = Field(plate, "UnitFrame")
			local x, y = Ask(plate, "GetCenter")
			local width, height = Ask(plate, "GetSize")
			local unit = Unit(plate)
			local entry = {
				unit = unit, eff = eff, parentEff = parentEff, own = own,
				drawn = Ask(unitFrame, "GetEffectiveScale") or eff,
				base = parentEff or (own and own > 0 and eff / own) or nil,
				x = x and x * eff, y = y and y * eff, width = width, height = height,
				bar = Ask(Field(unitFrame, "HealthBarsContainer"), "GetWidth"),
				hostile = unit and CallBoolean(UnitCanAttack, "player", unit),
				target = unit and CallBoolean(UnitIsUnit, unit, "target"),
			}
			if entry.base and (entry.base < SANE_SCALE[1] or entry.base > SANE_SCALE[2]) then entry.base = nil end
			entry.ratio = entry.base and entry.drawn / entry.base -- the plate's own scale as drawn (g x s)
			list[#list + 1] = entry
		end
	end
	return list
end

-- The pairs of plates that stack by the rule above: same stacking type (and that type stacked), close enough
-- sideways. H (plate units) is what their vertical distance says it is.
function M.StackPairs(plates, L)
	local B = ns.BlizzardCastBar
	local stacked = { [true] = B and B.Get("Enemy", "stack"), [false] = B and B.Get("Friendly", "stack") }
	local out = {}
	for i = 1, #plates do
		for j = i + 1, #plates do
			local a, b = plates[i], plates[j]
			if a.x and b.x and a.ratio and b.ratio and a.hostile ~= nil and a.hostile == b.hostile and stacked[a.hostile] then
				local unitSize = (a.base + b.base) / 2 * (a.ratio + b.ratio) / 2 -- screen units per plate unit at s = 1
				local dx, dy = math.abs(a.x - b.x) / unitSize, math.abs(a.y - b.y) / unitSize
				if dx < L.width * L.overlapH then
					out[#out + 1] = { a = a, b = b, dx = dx, dy = dy, stack = dy / L.overlapV }
				end
			end
		end
	end
	return out
end

-- Reads the real plates on screen and corrects base, g and H by them. Returns true when anything changed.
function M.Calibrate()
	local L = M.Get()
	local before = ("%.3f:%.3f:%.2f"):format(L.base, L.global, L.stack)
	local plates = M.ReadPlates()
	measured.plates = #plates
	if #plates == 0 then return false end
	local world = WorldScale()
	local bases, factors = {}, {}
	local low, high = math.min(L.scales.near, L.scales.far), math.max(L.scales.near, L.scales.far)
	for _, plate in ipairs(plates) do
		if plate.base then
			bases[#bases + 1] = plate.base
			-- g: how far the plate's own scale lies outside what the cvars allow (1 inside the range); a plate far
			-- outside it is still fading in or out, not a measurement
			local top = plate.target and high * CVar("nameplateSelectedScale", 1.2) or high
			if plate.ratio >= low * PLATE_RANGE[1] and plate.ratio <= top * PLATE_RANGE[2] then
				local expected = math.max(low, math.min(top, plate.ratio))
				factors[#factors + 1] = plate.ratio / expected
			end
		end
	end
	local saved = Saved()
	local ratio = Within(Median(bases) and Median(bases) / world, PARENT_RANGE)
	if ratio then
		measured.parentRatio = Settle(measured.parentRatio or saved.parentRatio, ratio)
		saved.parentRatio = measured.parentRatio
	end
	local global = Within(Median(factors), GLOBAL_RANGE)
	if global then
		measured.global = Settle(measured.global or saved.global, math.abs(global - 1) > AGREE and global or 1)
		saved.global = measured.global
	end

	-- H: the closest stacked pairs are the ones the engine pushed apart; two or more that agree are a measurement.
	L = M.Get()
	local found = {}
	for _, pair in ipairs(M.StackPairs(plates, L)) do
		if pair.stack >= L.bars * STACK_RANGE[1] and pair.stack <= L.height * STACK_RANGE[2] then found[#found + 1] = pair.stack end
	end
	table.sort(found)
	measured.pairs = #found
	if #found >= 2 and found[2] <= found[1] * (1 + AGREE) then
		local sum, count = 0, 0
		for _, value in ipairs(found) do
			if value <= found[1] * (1 + AGREE) then sum, count = sum + value, count + 1 end
		end
		local key = StackKey(L)
		measured.stack = Settle(measured.stackKey == key and measured.stack or nil, sum / count)
		measured.stackKey = key
	end
	L = M.Get()
	-- Nothing left to learn from more plates until a size or a cvar changes (M.SizeChanged, the events below).
	measured.done = measured.parentRatio ~= nil and L.stackSource == "measured"
	return ("%.3f:%.3f:%.2f"):format(L.base, L.global, L.stack) ~= before
end

-- Previews follow at once: the cast previews rescaled, the open page's scene redrawn (Plate:Set rescales).
M.scalers = {} -- one function per cast preview plate (BuildRealPlate), cheap: it only sets the scale
local function PreviewsChanged()
	for _, rescale in ipairs(M.scalers) do rescale() end
	local Panel = ns.Panel
	if Panel and Panel.CurrentPage and Panel.RefreshPage then
		local id = Panel.CurrentPage()
		if id then Panel.RefreshPage(id) end
	end
end

-- The cvars a preview reads; a change made in Blizzard's own settings redraws an open preview too.
local WATCHED = {
	nameplateMinScale = true, nameplateMaxScale = true, nameplateSelectedScale = true, nameplateMinAlpha = true,
	nameplateMaxAlpha = true, nameplateSelectedAlpha = true, nameplateOccludedAlphaMult = true, nameplateOverlapH = true,
	nameplateOverlapV = true, nameplateSize = true, nameplateStyle = true, nameplateAuraScale = true,
	nameplateDebuffPadding = true, nameplateStackingTypes = true, uiScale = true, useUiScale = true,
}

-- New plates are measured only while there is something to measure (0.80.0 audit M1: every NAME_PLATE_UNIT_ADDED
-- built the whole metrics picture, about 10 pcalls and 4 tables, for the rest of the session, with the cast bar off
-- too): until base, g and H are measured, and at most MAX_TRIES plate measurements per change of size or cvars. They
-- come from the plate bus (PlateBus.lua, Task 9) as a rider: measured only while some plate feature keeps the bus
-- listening, and the size, scale and cvar events below are registered only then too.
local MAX_TRIES = 20
local tries, watching = 0, false
local metricEvents = CreateFrame("Frame")
local function WatchPlates()
	watching = not measured.done and tries < MAX_TRIES
end

local pending, refresh, fromPlates -- one timer at a time: a slider drag fires CVAR_UPDATE on every step
local function Recalibrate()
	pending = nil
	local always = refresh
	refresh = nil
	if fromPlates then tries = tries + 1 end
	fromPlates = nil
	if M.Calibrate() or always then PreviewsChanged() end
	WatchPlates()
end

local function Schedule(delay, always)
	if always then refresh = true end
	if pending then return end
	pending = true
	C_Timer.After(delay, Recalibrate)
end

-- The plates' size changed without a cvar (the Health bar page's width and height): measure afresh.
function M.SizeChanged()
	measured.done = false
	tries = 0
	WatchPlates()
end

-- Read-only, for SpookieProbe's "/probe plates": the numbers the previews use, so the probe can set them beside
-- the real plates in one report.
function SpookieUI_PlateMetrics()
	local L = M.Get()
	L.pairs = measured.pairs or 0
	return L
end

local METRIC_EVENTS = { "PLAYER_ENTERING_WORLD", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "CVAR_UPDATE" }
WatchPlates()
-- UI or display size, a cvar, a new zone: the plates move and scale, and the previews must follow even without
-- plates; what was measured may no longer hold, so new plates are measured again.
local function Changed()
	M.SizeChanged()
	Schedule(0.1, true)
end
metricEvents:SetScript("OnEvent", ns.Guard("Plate metrics")(function(_, event, name)
	if event == "CVAR_UPDATE" and not WATCHED[name] then return end
	Changed()
end))
ns.PlateBus.Add("plateMetrics", {
	order = 35,
	rider = true,
	Active = function() return watching end,
	-- The first plate measures base and g; later ones only while H is still the model (more plates, more pairs).
	Added = function()
		if measured.done then return end
		fromPlates = true
		Schedule(0.5) -- once the engine has placed and stacked the plate
	end,
})
-- The bus started listening (a plate feature turned on): what changed meanwhile is measured afresh, as after a size
-- change; the open page is redrawn only when the measurement moved (the switch was just flipped on it). Stopped:
-- nothing here listens either.
ns.PlateBus.Watch(function(listening)
	for _, event in ipairs(METRIC_EVENTS) do
		if listening then metricEvents:RegisterEvent(event) else metricEvents:UnregisterEvent(event) end
	end
	if listening then
		M.SizeChanged()
		Schedule(0.1)
	end
end)

--------------------------------------------------------------------------------
-- Preview nameplate
--------------------------------------------------------------------------------

-- Blizzard's own nameplate as a still picture [LIVE 2026-09-21, /probe plate]: a unit frame from the real template
-- with no unit, no events and no OnUpdate, so none of Blizzard's unit code ever runs on it (with a unit that code runs
-- tainted and trips over secret health). It is laid out by Blizzard's own functions from the player's nameplate
-- settings; health, name and level are put in by hand. Pieces a unit would switch off are hidden.
local OPTIONAL_PIECES = {
	"aggroHighlight", "aggroHighlightBase", "aggroHighlightAdditive", "aggroHighlightMask", "aggroFlash",
	"selectionHighlight", "behindCameraIcon", "classificationIndicator", "RaidTargetFrame", "ClassificationFrame",
	"SoftTargetFrame", "LevelFrame", "AurasFrame", "WidgetContainer", "myHealPrediction", "otherHealPrediction",
	"totalAbsorb", "totalAbsorbOverlay", "overAbsorbGlow", "overHealAbsorbGlow", "myHealAbsorb",
	"myHealAbsorbLeftShadow", "myHealAbsorbRightShadow",
}

local function Silence(unitFrame)
	unitFrame:UnregisterAllEvents()
	unitFrame:SetScript("OnUpdate", nil)
	unitFrame:SetScript("OnEvent", nil)
end

-- After each of a preview plate's layout passes (ApplyFrameOptions): the Health bar and Name and level pages' look
-- on top, as the plates in the world get it after theirs (Appearance.lua, A.LayoutPreview). Without it the previews
-- showed Blizzard's plate whatever the settings (2026-10-11).
local function Restyle(unitFrame)
	local appearance = ns.NameplateAppearance
	if appearance and appearance.LayoutPreview then appearance.LayoutPreview(unitFrame) end
end

S.previews = {} -- one relayout function per preview plate, for Nameplates > Appearance

-- The preview strip's own spacing (our window's layout, not the game's): its edge, the least gap between two
-- scene columns, the band at the bottom that holds the captions, and the captions' baseline in it (0.97.9: 8, as the
-- corner note 8 under the top - the preview's fit keeps 8 free at the top and the bottom, UI/Panel.lua).
local EDGE, COLUMN_GAP, CAPTION_BAND, CAPTION_Y = 8, 16, 24, 8

-- A frame's size for laying a preview out in: its own, else its parent's (a scene frame is anchored to the strip
-- and may not be laid out yet), else the standard strip's.
local function Room(frame)
	local width, height = Ask(frame, "GetWidth"), Ask(frame, "GetHeight")
	if not (width and width > 1 and height and height > 1) then
		local ok, parent = pcall(frame.GetParent, frame)
		if ok and parent then width, height = Ask(parent, "GetWidth"), Ask(parent, "GetHeight") end
	end
	if not (width and width > 1) then width = ns.Panel and ns.Panel.CONTENT or 678 end
	if not (height and height > 1) then height = ns.Panel and ns.Panel.PREVIEW or 84 end
	return width, height
end

-- A small note in a preview's top-right corner: "True size" when the plates are drawn as the game draws them, else
-- how far they had to be shrunk to fit - the scene's own shrink times the preview fit's (UI/Panel.lua tells it with
-- the stage's OnFitScale). Never shrunk without saying so. The note is the strip's, not the picture: kept in the
-- strip's corner and left out of the fit (fitIgnore).
local function SizeNoteText(frame)
	local note = frame.spookieSizeNote
	if not note then return end
	local fit = (frame.spookiePlateFit or 1) * (frame.spookieFitScale or 1)
	if fit >= 0.995 then
		note:SetText("True size")
	else
		note:SetText(("Scaled to fit: %d%%"):format(math.floor(fit * 100 + 0.5)))
	end
end

local function NoteOnFitScale(frame, s)
	frame.spookieFitScale = s
	SizeNoteText(frame)
end

function S.SizeNote(frame, fit)
	local note = frame.spookieSizeNote -- our own frame: a field of ours
	if not note then
		note = Style.Text(frame, 11, "muted")
		note.fitIgnore = true
		local strip = frame.fitPv and frame.fitPv.frame or frame
		note:SetPoint("TOPRIGHT", strip, "TOPRIGHT", -EDGE, -EDGE)
		frame.spookieSizeNote = note
		frame.OnFitScale = NoteOnFitScale
	end
	frame.spookiePlateFit = fit
	SizeNoteText(frame)
end

-- A sample's health: numbers of a plausible size, so the health text Blizzard writes on the bar reads like a real
-- plate's ("70%", "868").
local SAMPLE_MAX_HEALTH = 1240

-- What CompactUnitFrame_UpdatePlayerLevelDiff does for a unit: the number centred on the box art
-- (playerLevelDiffIcon is the box itself on this client), coloured by difficulty, no skull.
local function SetLevel(unitFrame, value)
	local level = unitFrame.PlayerLevelDiffFrame
	local okColor, color = pcall(level.GetDifficultyColor, level, value - (UnitLevel("player") or value))
	level.playerLevelDiffText:ClearAllPoints()
	level.playerLevelDiffText:SetPoint("CENTER", level.playerLevelDiffIcon, "CENTER", 0, 0)
	level.playerLevelDiffText:SetText(okColor and color and color:WrapTextInColorCode(value) or value)
	level.playerLevelDiffText:Show()
	level.playerLevelDiffIcon:Show()
	if level.highLevelTexture then level.highLevelTexture:Hide() end
end

-- The template instance itself: a base frame with the unit frame in it, laid out by Blizzard's own functions, no
-- unit, silenced, optional pieces hidden. The caller places `base`.
local function NewRealPlate(parent)
	local base = CreateFrame("Frame", nil, parent)
	Mixin(base, NamePlateScriptBaseMixin) -- the no-op hit-test methods ApplyFrameOptions calls on its nameplate
	base:SetSize(C_NamePlate.GetNamePlateSize())

	local unitFrame = CreateFrame("Button", nil, base, "NamePlateUnitFrameTemplate")
	unitFrame:SetAllPoints(base)
	unitFrame:SetNamePlateFrame(base)
	Silence(unitFrame)
	-- The level box is laid out only for a plate that "should display" one; without a unit that is never.
	local level = unitFrame.PlayerLevelDiffFrame
	level.ShouldDisplay = function() return true end
	unitFrame:ApplyFrameOptions(NamePlateSetupOptions, NamePlateEnemyFrameOptions)
	Silence(unitFrame)
	Restyle(unitFrame)

	for _, key in ipairs(OPTIONAL_PIECES) do
		local piece = unitFrame[key]
		if piece and piece.Hide then piece:Hide() end
	end
	unitFrame:Show()
	unitFrame.HealthBarsContainer:Show()
	local health = unitFrame.HealthBarsContainer.healthBar
	health:Show()
	health:SetMinMaxValues(0, SAMPLE_MAX_HEALTH)
	health:SetValue(SAMPLE_MAX_HEALTH * 0.7)
	health:SetStatusBarColor(0.8, 0.05, 0.05)
	unitFrame.name:SetText("Kolkar Stormer")
	unitFrame.name:SetVertexColor(1, 1, 1)
	unitFrame.name:Show()
	SetLevel(unitFrame, 14)
	-- The health bar is drawn with its "selected" border (the template's default), so the level box gets its own:
	-- that border is what makes the box as tall as the health bar on a targeted plate (it reaches 2 px past the
	-- box at top and bottom).
	level:SetIsTarget(true)
	level:Show()
	return base, unitFrame
end

local function RealPlateAvailable()
	return NamePlateScriptBaseMixin and NamePlateSetupOptions and NamePlateEnemyFrameOptions and C_NamePlate.GetNamePlateSize
end

-- The cast preview's plate: far away (what most plates on screen are), at true size, its bars centred in `parent`.
-- Beside it goes the room a style's plate-high icon and timer box take; when all that does not fit, one factor
-- shrinks it and the corner note says so.
local function PlaceCastPreview(base, parent)
	local L = M.Get()
	local s = L.scales.far
	local k = M.ToPreview(parent, L)
	local bars = Number(ns.TestMode.CastBarsHeight(), L.cast) * HeightFactor() + L.gap + L.health
	local width, height = Room(parent)
	local needW = (L.content + 2 * bars) * s * k -- the bars, and a plate-high square on each side
	local needH = (bars + L.up - L.down) * s * k -- and a name above the bar for the styles that put it there
	local fit = math.min(1, (width - 2 * EDGE) / needW, (height - 2 * EDGE) / needH)
	-- A parent narrower than its edges, or a far scale of 0, gives 0, a negative or NaN: never a scale of that.
	if not (fit > 0.05) then fit = 0.05 end
	local scale = s * k * fit
	base:SetScale((scale > 0.01 and scale < 100) and scale or 1)
	-- A nameplate keeps its bars at its bottom edge and leaves the rest empty; centre the bars, not the frame.
	base:ClearAllPoints()
	base:SetPoint("CENTER", parent, "CENTER", 0, (L.height - bars) / 2)
	S.SizeNote(parent, fit)
end

-- After a change of the scales: every cast preview plate at its new size (M.scalers).
function S.RescalePreviews()
	for _, rescale in ipairs(M.scalers) do rescale() end
end

local function BuildRealPlate(parent)
	if not RealPlateAvailable() then return end
	local base, castBar
	local ok = pcall(function()
		local unitFrame
		base, unitFrame = NewRealPlate(parent)
		local function Rescale() pcall(PlaceCastPreview, base, parent) end
		Rescale()

		unitFrame.CastBarsContainer:Show()
		castBar = ns.TestMode.AdoptCastBar(unitFrame.CastBarsContainer.castBar, "Lightning Bolt")
		M.scalers[#M.scalers + 1] = Rescale
		S.previews[#S.previews + 1] = function()
			pcall(function()
				base:SetSize(C_NamePlate.GetNamePlateSize()) -- the width and height settings change it
				unitFrame:ApplyFrameOptions(NamePlateSetupOptions, NamePlateEnemyFrameOptions)
				Silence(unitFrame)
				Restyle(unitFrame)
			end)
			Rescale()
		end
	end)
	if ok and castBar then return base, castBar end
	if base then base:Hide() end
end

-- Returns the plate (the sample's host) and its cast bar: Blizzard's real nameplate, or nothing when the build failed
-- (the preview then stays empty; the static template has worked on every build since 69913, rulebook section 13).
function S.BuildPlate(parent)
	return BuildRealPlate(parent)
end

--------------------------------------------------------------------------------
-- Scene plates: more still nameplates for the preview strip's scenes (UI/Panel.lua, "scenes")
--
-- The same template instance as above without a cast, placed by the scene. Everything a unit would decide is set by
-- hand in plate:Set: name and its colour, level, health, whether it is the target, scale and opacity. Our own
-- decorations (the faction emblem, the elite dragon, the target arrows) come from the Appearance module's preview
-- helpers, which read the settings but no unit. Nothing here touches a real nameplate.
--
--   plate = S.NewScenePlate(parent)
--   plate.holder   an unscaled frame; the health bar's centre sits on its centre. Place it with plate:Place(x, y).
--   plate.frame    the unit frame, what decorations hang on (it has HealthBarsContainer)
--   plate:Set({ name =, nameColor = { r, g, b }, level =, health = 0..1, healthColor = { r, g, b },
--               target = bool, scale =, alpha = })   any field left out keeps its last value
--   scale is the game's own per-plate scale (M.Get().scales); the plate is drawn at M.ToPreview x scale x plate.fit,
--   so at fit 1 it is exactly as large as a real plate at that scale. S.Arrange lays scenes out and sets the fit.
--------------------------------------------------------------------------------

local Plate = {}
Plate.__index = Plate

function Plate:Place(x, y)
	self.x, self.y = x, y
	self.holder:ClearAllPoints()
	self.holder:SetPoint("CENTER", self.holder:GetParent(), "CENTER", x, y)
end

-- The real plate's base sits so that its health bar is centred on the holder: Blizzard stacks the cast bar area,
-- the gap and the health bar from the unit frame's bottom edge. Offsets on the scaled base are in its own units,
-- so the bar stays centred at any scale.
local function AnchorReal(self)
	local L = M.Get()
	self.healthHeight = L.health
	local healthCentre = Number(ns.TestMode.CastBarsHeight(), L.cast) * HeightFactor() + L.gap + L.health / 2
	self.base:ClearAllPoints()
	self.base:SetPoint("CENTER", self.holder, "CENTER", 0, L.height / 2 - healthCentre)
end

function Plate:Set(info)
	local state = self.state
	for key, value in pairs(info or {}) do state[key] = value end
	local frame = self.frame
	local name, health = frame.name, frame.HealthBarsContainer.healthBar
	name:SetText(state.name or "")
	local c = state.nameColor or { 1, 1, 1 }
	name:SetVertexColor(c[1], c[2], c[3])
	local hc = state.healthColor or { 0.8, 0.05, 0.05 }
	health:SetStatusBarColor(hc[1], hc[2], hc[3])
	health:SetValue(SAMPLE_MAX_HEALTH * (state.health or 0.7))
	self.base:SetScale(M.ToPreview(self.holder) * (state.scale or 1) * (self.fit or 1))
	self.holder:SetAlpha(state.alpha or 1)
	if state.level then pcall(SetLevel, frame, state.level) end
	-- Blizzard's own look for "not the target": no selected border, the bar a little darker (NamePlateHealthBarMixin).
	pcall(health.SetIsTarget, health, state.target and true or false)
	pcall(frame.PlayerLevelDiffFrame.SetIsTarget, frame.PlayerLevelDiffFrame, state.target and true or false)
	-- The target glow and the dim of other plates, when a border or glow of the Health bar page is chosen.
	local appearance = ns.NameplateAppearance
	if appearance and appearance.TargetPreview then pcall(appearance.TargetPreview, frame, state.target and "target" or false) end
	-- Blizzard writes the health text from the bar's values and its nameplateInfoDisplay setting.
	pcall(health.UpdateTextDisplay, health)
end

function Plate:Relayout()
	pcall(function()
		self.base:SetSize(C_NamePlate.GetNamePlateSize())
		self.frame:ApplyFrameOptions(NamePlateSetupOptions, NamePlateEnemyFrameOptions)
		Silence(self.frame)
		Restyle(self.frame)
		self.frame.CastBarsContainer.castBar:Hide()
		AnchorReal(self)
	end)
	self:Set()
end

function S.NewScenePlate(parent)
	local plate = setmetatable({ state = {} }, Plate)
	plate.holder = CreateFrame("Frame", nil, parent)
	plate.holder:SetSize(1, 1)
	plate.holder:SetPoint("CENTER")
	-- No stand-in: a template the client refused is an error the scene's build reports (UI/Panel.lua SceneFrame).
	plate.base, plate.frame = NewRealPlate(plate.holder)
	plate.frame.CastBarsContainer.castBar:Hide()
	AnchorReal(plate)
	S.previews[#S.previews + 1] = function() plate:Relayout() end
	plate:Set()
	return plate
end

-- A scene's caption: a small line under a plate, on one baseline along the strip's bottom (own-window text: it
-- annotates the picture, it is not part of the game).
function S.Caption(parent, x)
	local caption = Style.Text(parent, 11, "muted")
	caption:SetPoint("BOTTOM", parent, "BOTTOM", x or 0, CAPTION_Y)
	return caption
end

-- Lays a scene out: columns side by side across the frame, each one or more plates with a caption under it.
--   columns = { { caption = fontString (optional), plates = { { plate =, scale =, dx =, dy =, left =, right = } } } }
--   scale        the game's per-plate scale (M.Get().scales)
--   dx, dy       the plate's health-bar centre from its column's anchor, in plate units at scale 1 (M.StackStep
--                and the like give these), 0 when left out
--   left, right  room decorations take beyond the bars' ends, in the plate's own units (A.PreviewRoom)
--   top          how far above the health bar's centre the plate's drawing reaches (icons over it), plate units
--   bottom       how far below it (a name brought down with a line under it, Friendly.lua), plate units
-- Every plate is drawn at true size (M.ToPreview) when the scene fits; when it does not, the whole scene is shrunk
-- by one factor and the corner note says so (S.SizeNote). Returns each plate's place { x, y } (from the frame's
-- centre, in its units) in column order, and the factor. With `defer` the plates are not moved (the caller glides
-- them there). Laid out, the plates' drawn pieces are measured (S.CaptionRoom): a column whose plates reach closer to
-- its caption than CAPTION_GAP is laid out once more with that much more reach below.
function S.Arrange(frame, columns, defer, again)
	local L = M.Get()
	local k = M.ToPreview(frame, L)
	local width, height = Room(frame)
	local total, tallest = 0, 0
	for _, column in ipairs(columns) do
		local l, r, t, b
		for _, entry in ipairs(column.plates) do
			local s, dx, dy = entry.scale or 1, entry.dx or 0, entry.dy or 0
			local half = L.content / 2
			l = math.min(l or math.huge, dx - (half + (entry.left or 0)) * s)
			r = math.max(r or -math.huge, dx + (half + (entry.right or 0)) * s)
			-- top: icons drawn above the plate (a debuff row, icons above the name), in plate units from the bar's centre
			t = math.max(t or -math.huge, dy + math.max(L.up, tonumber(entry.top) or 0) * s)
			b = math.min(b or math.huge, dy - math.max(L.down, tonumber(entry.bottom) or 0) * s)
		end
		column.box = { l or 0, r or 0, t or 0, b or 0 }
		total = total + (column.box[2] - column.box[1])
		tallest = math.max(tallest, column.box[3] - column.box[4])
	end
	local roomW = width - 2 * EDGE - COLUMN_GAP * math.max(0, #columns - 1)
	local roomH = height - CAPTION_BAND - EDGE
	local fit = 1
	if total > 0 then fit = math.min(fit, roomW / (total * k)) end
	if tallest > 0 then fit = math.min(fit, roomH / (tallest * k)) end
	fit = math.max(fit, 0.05)
	local unit = k * fit
	-- The room left over goes evenly around the columns; the plates sit in the middle of the space above the captions.
	local spare = (width - 2 * EDGE - total * unit) / math.max(1, #columns)
	local x = -width / 2 + EDGE
	local middle = (CAPTION_BAND - EDGE) / 2
	local places = {}
	for _, column in ipairs(columns) do
		local l, r, t, b = column.box[1], column.box[2], column.box[3], column.box[4]
		x = x + spare / 2
		local anchorX, anchorY = x - l * unit, middle - (t + b) / 2 * unit
		for _, entry in ipairs(column.plates) do
			local px, py = anchorX + (entry.dx or 0) * unit, anchorY + (entry.dy or 0) * unit
			places[#places + 1] = { px, py }
			entry.plate.fit = fit
			entry.plate:Set({ scale = entry.scale or 1 })
			if not defer then entry.plate:Place(px, py) end
		end
		if column.caption then
			column.captionX = anchorX + (l + r) / 2 * unit
			column.caption:ClearAllPoints()
			column.caption:SetPoint("BOTTOM", frame, "BOTTOM", column.captionX, CAPTION_Y)
		end
		x = x + (r - l) * unit + spare / 2
	end
	if not defer then
		local short = S.CaptionRoom(frame, columns)
		if short and not again then
			for index, column in ipairs(columns) do
				local need = short[index]
				if need then
					for _, entry in ipairs(column.plates) do
						-- twice: the column's box stays centred on its middle, so a taller box lifts the plate by half of it
						entry.bottom = math.max(L.down, tonumber(entry.bottom) or 0) + 2 * need / (unit * (entry.scale or 1))
					end
				end
			end
			return S.Arrange(frame, columns, defer, true)
		end
		if short then S.DropCaptions(frame, columns, short) end
	end
	S.SizeNote(frame, fit)
	return places, fit
end

-- The captions clear of what the plates really draw (0.97.9; report 2026-10-21 03:09: a friendly player's guild line
-- "..." lay on its caption "Friendly player" - the columns are placed from an estimated reach, and the
-- guild line hangs from the name's bottom, taller than its size). Each column's plates' shown pieces are measured
-- (Panel.MeasureDrawn: what the client gives a rect for, in the scene's units); returns, by column, how much lower they
-- reach than CAPTION_GAP above its caption allows ({ [index] = units }), or nil when every caption is clear (or
-- nothing could be measured: the estimate stands).
local CAPTION_GAP = 4
function S.CaptionRoom(frame, columns)
	local Panel = ns.Panel
	if not (Panel and Panel.MeasureDrawn) then return nil end
	local height = select(2, Room(frame))
	local short
	for index, column in ipairs(columns) do
		local caption = column.caption
		if caption then
			local lowest
			for _, entry in ipairs(column.plates) do
				local measured = Panel.MeasureDrawn(entry.plate.holder, frame)
				if measured and (not lowest or measured.union.b < lowest) then lowest = measured.union.b end
			end
			if lowest then
				local ok, h = pcall(caption.GetStringHeight, caption)
				h = (ok and type(h) == "number" and not (issecretvalue and issecretvalue(h))) and h or 11
				local need = (-height + CAPTION_Y + h) + CAPTION_GAP - lowest
				if need > 0.5 then
					short = short or {}
					short[index] = need
				end
			end
		end
	end
	return short
end

-- Still short after the second layout: every caption goes down by the most any column needs, on one line still (the
-- preview's fit, UI/Panel.lua, takes the taller picture back into the strip).
function S.DropCaptions(frame, columns, short)
	local drop = 0
	for _, need in pairs(short) do drop = math.max(drop, need) end
	for _, column in ipairs(columns) do
		if column.caption then
			column.caption:ClearAllPoints()
			column.caption:SetPoint("BOTTOM", frame, "BOTTOM", column.captionX or 0, CAPTION_Y - drop)
		end
	end
end

-- Class colours for sample players: the client's own (C_ClassColor), else the classic values.
local CLASS_FALLBACK = {
	WARRIOR = { 0.78, 0.61, 0.43 }, PALADIN = { 0.96, 0.55, 0.73 }, HUNTER = { 0.67, 0.83, 0.45 },
	ROGUE = { 1, 0.96, 0.41 }, PRIEST = { 1, 1, 1 }, SHAMAN = { 0, 0.44, 0.87 }, MAGE = { 0.25, 0.78, 0.92 },
	WARLOCK = { 0.53, 0.53, 0.93 }, DRUID = { 1, 0.49, 0.04 },
}
function S.ClassColorTable(token)
	local r, g, b = ns.ClassColor(token)
	if r then return { r, g, b } end
	return CLASS_FALLBACK[token] or { 1, 1, 1 }
end

-- Blizzard's reaction colours for a nameplate's health bar (hostile, neutral, friendly).
S.HOSTILE, S.NEUTRAL, S.FRIENDLY = { 0.8, 0.05, 0.05 }, { 0.9, 0.8, 0.1 }, { 0.1, 0.75, 0.1 }


--------------------------------------------------------------------------------
-- Chooser
--------------------------------------------------------------------------------

local CARDS = {
	boxed = { name = "Boxed", text = "The number sits in a dark box just outside the bar." },
	inline = { name = "Inline", text = "Just the number, inside the right end of the bar, after the spell and its target." },
	icon = { name = "Big icon", text = "Inline, plus a plate-high spell icon left of the nameplate." },
}
-- Rows, not columns: a full-size nameplate with a big icon on its left and a timer box on its right needs the width.
-- TOP: the cards under the chooser's own title and lead; EMBEDDED_TOP: under the lead alone, the chooser drawn under
-- Enemy plates' shared preview and tab row (UI/Panel.lua: the page's title and tab already name it).
local GAP, ROW_HEIGHT, STAGE_WIDTH, TOP, EMBEDDED_TOP = 10, 118, 330, 58, 30

local lead, skip, cards, picking

local function Close(fromStage)
	ns.Panel.CloseOverlay(MODULE_ID, fromStage)
end

local function Pick(card)
	if picking then return end
	picking = true
	card.border:SetColor("accent")
	-- The choice registers for a beat, the rest fades, then the chosen stage grows into the page's preview strip.
	local others = { lead, skip }
	for _, other in ipairs(cards) do
		if other ~= card then others[#others + 1] = other end
	end
	for _, frame in ipairs(others) do Motion.FadeOut(frame, 0.18, 0.14) end
	Motion.Tween(0.33, 0, function() end, function()
		ns.CastTimer.ApplyStyle(card.key)
		Close(card.stage)
	end)
end

local function BuildCard(parent, key, index, top)
	local info = CARDS[key]
	local width = ns.Panel.CONTENT
	local card = CreateFrame("Button", nil, parent)
	card.key = key
	card:SetSize(width, ROW_HEIGHT)
	card:SetPoint("TOPLEFT", 0, -(top + (index - 1) * (ROW_HEIGHT + GAP)))
	Style.Solid(card, "BACKGROUND", "panel"):SetAllPoints()
	card.border = Style.Border(card, "line")

	card.stage = CreateFrame("Frame", nil, card)
	card.stage:SetPoint("TOPLEFT", 1, -1)
	card.stage:SetSize(STAGE_WIDTH, ROW_HEIGHT - 2)
	local world = card.stage:CreateTexture(nil, "BACKGROUND")
	world:SetAllPoints()
	world:SetColorTexture(0.169, 0.204, 0.180, 1)
	card.plate, card.bar = S.BuildPlate(card.stage)

	local textLeft, textWidth = STAGE_WIDTH + 16, width - STAGE_WIDTH - 30
	local name = Style.Text(card, 15, "text")
	name:SetPoint("TOPLEFT", textLeft, -12)
	name:SetText(info.name)
	card.tag = Style.Text(card, 11, "muted")
	card.tag:SetPoint("BOTTOMLEFT", name, "BOTTOMRIGHT", 8, 1)

	local text = Style.Text(card, 12, "muted")
	text:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -5)
	text:SetWidth(textWidth)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(true)
	text:SetText(info.text)


	card:SetScript("OnEnter", function(self) if not picking then self.border:SetColor("lineHi") end end)
	card:SetScript("OnLeave", function(self) if not picking then self.border:SetColor("line") end end)
	card:SetScript("OnClick", Pick)
	return card
end

-- opts.embedded (UI/Panel.lua): drawn under a page's shared preview and tab row, with no title of its own. The height it
-- takes is frame.contentHeight (the panel scrolls it where the room under the tab row is less).
local function Build(frame, opts)
	local embedded = opts and opts.embedded
	local top = embedded and EMBEDDED_TOP or TOP
	if not embedded then
		local title = Style.Text(frame, 18, "text")
		title:SetPoint("TOPLEFT", 0, 0)
		title:SetText("Cast bar")
	end

	lead = CreateFrame("Frame", nil, frame)
	lead:SetPoint("TOPLEFT", 0, embedded and 0 or -28)
	lead:SetSize(ns.Panel.CONTENT, 16)
	lead.text = Style.Text(lead, 12, "muted")
	lead.text:SetPoint("LEFT")

	cards = {}
	for index, key in ipairs(ns.CastTimer.styleOrder) do cards[index] = BuildCard(frame, key, index, top) end

	skip = CreateFrame("Button", nil, frame)
	skip:SetPoint("TOPRIGHT", frame, "TOPLEFT", ns.Panel.CONTENT, -(top + #cards * (ROW_HEIGHT + GAP) + 2))
	frame.contentHeight = top + #cards * (ROW_HEIGHT + GAP) + 24 -- the skip line under the cards
	skip.text = Style.Text(skip, 12, "muted")
	skip.text:SetPoint("RIGHT")
	skip:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	skip:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	skip:SetScript("OnClick", function()
		ns.GetDB(MODULE_ID).styleChosen = true -- first visit: the defaults are the Boxed style already
		Close()
	end)
end

local function OnShow()
	picking = false
	local firstVisit = not ns.GetDB(MODULE_ID).styleChosen
	lead.text:SetText(firstVisit
		and "Pick a starting style for the cast timer. Everything can be changed afterwards."
		or "Picking a style resets the look (position, box, alignment). Format and color settings stay as they are.")
	skip.text:SetText(firstVisit and "Skip, keep Boxed" or "Cancel")
	skip:SetSize(math.ceil(skip.text:GetStringWidth()) + 4, 18)

	local current = not firstVisit and ns.CastTimer.CurrentStyle()
	for index, card in ipairs(cards) do
		card.border:SetColor("line")
		card.tag:SetText(card.key == current and "current" or "")
		-- Same length, started in the same frame: the samples run in step and can be compared.
		ns.TestMode.AddPreview(card.plate, card.bar, ns.CastTimer.styles[card.key])
		Motion.Rise(card, 0.09 + (index - 1) * 0.05)
	end
	Motion.Rise(lead, 0.04)
	Motion.Rise(skip, 0.26)
end

local function OnHide()
	for _, card in ipairs(cards or {}) do ns.TestMode.RemovePreview(card.plate) end
end

S.overlay = {
	ShouldShow = function(db) return not db.styleChosen end,
	Build = Build,
	OnShow = OnShow,
	OnHide = OnHide,
}
