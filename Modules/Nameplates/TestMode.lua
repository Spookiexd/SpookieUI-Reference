-- Test mode: looping sample casts, so the cast timer can be tuned without hunting for a caster.
--
-- A sample owns a cast bar and a CastTimer display fed with a duration object created here. The bar is built from
-- Blizzard's own nameplate cast bar template and ends the way a real cast does (fill, fade out, hide), and the
-- display is the same one real casts use, so what a sample shows is what combat shows.
--   * world samples: one per visible nameplate, a bar of our own laid exactly over Blizzard's cast bar
--   * the preview sample: the mock nameplate inside the options panel
-- Blizzard's own bars are never touched.

local _, ns = ...

local T = {}
ns.TestMode = T

local REST = 0.7       -- pause between loops, seconds; longer than the bar's fade-out
local TICK = 0.1
local SAMPLE_ICON = "Interface\\Icons\\Spell_Nature_Lightning"

local samples = {}                                   -- host -> sample
local overlays = setmetatable({}, { __mode = "k" }) -- nameplate -> our sample bar (reused)
local enabled = false
local ticker

local function TimerEnabled()
	return ns.CastTimer.ready and ns.GetDB("castTimer").enabled
end

--------------------------------------------------------------------------------
-- Sample bars
--------------------------------------------------------------------------------

-- Styles one of our template bars the way Blizzard_NamePlates styles the real ones
-- (NamePlateUnitFrameMixin:ApplyFrameOptions, UpdateAnchors and UpdateCastBarDisplay).
local function StyleCastBar(bar)
	local options = NamePlateSetupOptions
	bar:SetHeight(options.castBarHeight)
	bar.Text:SetTextHeight(options.castBarFontHeight)
	bar:ApplyStyleAndAnchoring(options)

	-- Read straight from the cvar: Blizzard's callback registry may still hold the old value right after a change.
	local Shown = ns.BlizzardCastBar.Get
	bar:SetNameTextShown(Shown("SpellName"))
	bar:SetIconShown(Shown("SpellIcon"))
	-- The target name follows Blizzard's setting, so a preview shows honestly what shares the bar with the timer.
	bar:SetTargetNameTextShown(Shown("SpellTarget"))
	bar:SetTargetNameText(ns.PlayerName())
	bar:SetIsHighlightedImportantCast(false)
	-- The sample is "aimed at you" (its target name is yours), so Blizzard's glow for that shows when it is enabled.
	bar:SetIsHighlightedCastTarget(Shown("HighlightWhenCastTarget"))
end

-- A cast bar from Blizzard's nameplate template, anchored inside `container` (which stands in for the unit frame's
-- CastBarsContainer). Returns nil if the client refuses any part of it.
function T.CreateCastBar(container, label)
	if not (NamePlateSetupOptions and NamePlateConstants and CastingBarType) then return end
	local ok, bar = pcall(CreateFrame, "StatusBar", nil, container, "NamePlateCastingBarTemplate")
	if not ok or not bar then return end
	return T.AdoptCastBar(bar, label)
end

-- Turns a bar made from Blizzard's template (ours, never one of Blizzard's live ones) into a sample bar.
function T.AdoptCastBar(bar, label)
	bar:Hide()
	-- The mixin's OnUpdate reads the bar's width to move the spark, and sizes inside the nameplate tree can be
	-- secret. The engine fills the bar from a duration instead, and the spark rides the fill's edge.
	bar:SetScript("OnUpdate", nil)
	if not pcall(StyleCastBar, bar) then return end
	bar.Text:SetText(label)
	bar.Icon:SetTexture(SAMPLE_ICON)
	bar.sampleLabel = label
	return bar
end

-- Height of the area a nameplate reserves for its cast bar (the bar, plus icon and name when those sit below it).
function T.CastBarsHeight()
	local options = NamePlateSetupOptions
	if options.spellNameInsideCastBar then return options.castBarHeight end
	return options.castBarHeight + options.castIconHeight
end

-- Puts a template bar in the state CastingBarMixin:HandleCastStart leaves a real one in.
local function BeginCast(bar, length)
	bar.barType = CastingBarType.Standard
	bar:UpdateBarFillTexture(false)
	bar:StopAnims()
	bar:ApplyAlpha(1)
	bar.maxValue = length
	bar:SetMinMaxValues(0, length)
	bar:SetValue(0)
	bar.Spark:ClearAllPoints()
	bar.Spark:SetPoint("CENTER", bar:GetStatusBarTexture(), "RIGHT", 0, 0)
	bar.Spark:Show()
	-- An interrupted sample left Blizzard's "Interrupted" in the bar's own text.
	if bar.sampleLabel and bar.Text then bar.Text:SetText(bar.sampleLabel) end
end

--------------------------------------------------------------------------------
-- One sample
--------------------------------------------------------------------------------

-- A preview sample's fill as the Cast bar page paints the plates' (opts.paint: Enemy plates' cast scene): the casting
-- colour at its start, the finished or interrupted colour at its end (Appearance.lua; Blizzard's art with Default).
local function Paint(sample, how)
	local A = sample.opts and sample.opts.paint and ns.NameplateAppearance
	if not A then return end
	if how == "interrupted" then
		if A.OnCastInterrupted then pcall(A.OnCastInterrupted, sample.bar) end
	elseif A.CastFillPreview then
		pcall(A.CastFillPreview, sample.bar, how == "finished")
	end
end

-- With the cast timer's end words on, the samples take turns ending each way a real cast can: a success, an
-- interrupt (by you, in your class colour), a cast the caster dropped. A preview sample may say its own (opts.Outcome).
local OUTCOMES = { "success", "interrupted", "canceled" }

local function SampleOutcome(sample)
	local opts = sample.opts
	if opts and opts.Outcome then return opts.Outcome(sample.loops or 1) end
	if not (TimerEnabled() and ns.GetDB("castTimer").endWord) then return nil end
	return OUTCOMES[((sample.loops or 1) - 1) % #OUTCOMES + 1]
end

local function StartLoop(sample)
	local now = GetTime()
	local duration = C_DurationUtil.CreateDuration()
	duration:SetTimeFromStart(now, sample.length)
	sample.endsAt, sample.restUntil = now + sample.length, nil
	sample.loops = (sample.loops or 0) + 1
	local opts = sample.opts
	-- An interrupt cuts the cast at 60 % (a preview whose own outcome is "interrupted": Enemy plates' cast scene).
	if opts and opts.Outcome and opts.Outcome(sample.loops) == "interrupted" then sample.endsAt = now + sample.length * 0.6 end
	if opts and opts.OnLoop then pcall(opts.OnLoop, sample.loops) end

	local bar = sample.bar
	BeginCast(bar, sample.length)
	Paint(sample, "casting")
	bar:Show()
	bar:SetTimerDuration(duration) -- the engine fills the bar from the duration
	-- Fetched every loop: a real cast on this plate moves the display over to Blizzard's bar.
	sample.display = ns.CastTimer.GetDisplay(sample.host, bar)
	sample.display.style = sample.style
	if TimerEnabled() then
		ns.CastTimer.Start(sample.display, duration, false,
			{ name = bar.sampleLabel or "Sample cast", texture = sample.icon or SAMPLE_ICON, target = ns.PlayerName(),
				class = select(2, UnitClass("player")), isYou = sample.loops % 2 == 1 }) -- every other loop reads "YOU"
	end
end

local function InterruptSample(sample, bar)
	-- Blizzard's own interrupted look on our template bar: red, held, faded.
	pcall(bar.HandleInterruptOrSpellFailed, bar, true, "UNIT_SPELLCAST_INTERRUPTED", nil, nil)
	Paint(sample, "interrupted")
	local hex
	local _, class = UnitClass("player")
	if class and C_ClassColor and C_ClassColor.GetClassColor then
		local ok, color = pcall(C_ClassColor.GetClassColor, class)
		if ok and color and color.GenerateHexColor then hex = color:GenerateHexColor() end
	end
	ns.CastTimer.Stop(sample.display, INTERRUPTED or "Interrupted", false, nil, { name = ns.PlayerName(), hex = hex })
end

local function Rest(sample, now)
	sample.restUntil = now + REST
	local bar = sample.bar
	local outcome = SampleOutcome(sample)
	if outcome == "interrupted" then
		InterruptSample(sample, bar)
		return
	end
	-- FinishSpell is what Blizzard's bar runs when its cast time is up: full bar, fade out, hide.
	if pcall(bar.FinishSpell, bar) then
		Paint(sample, "finished")
		ns.CastTimer.Finish(sample.display, outcome)
		return
	end
	ns.CastTimer.Stop(sample.display)
	bar:Hide()
end

local function Tick()
	local now = GetTime()
	for _, sample in pairs(samples) do
		if not sample.suspended then
			if sample.restUntil then
				if now >= sample.restUntil then StartLoop(sample) end
			elseif now >= sample.endsAt then
				Rest(sample, now)
			end
		end
	end
end

local function UpdateTicker()
	if next(samples) then
		ticker = ticker or C_Timer.NewTicker(TICK, Tick)
	elseif ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local function AddSample(host, bar, length, style, opts)
	pcall(StyleCastBar, bar) -- nameplate settings may have changed since last time
	local sample = { host = host, bar = bar, length = length, style = style, opts = opts, icon = opts and opts.icon }
	samples[host] = sample
	StartLoop(sample)
	UpdateTicker()
end

local function RemoveSample(host)
	local sample = samples[host]
	if not sample then return end
	samples[host] = nil
	if not sample.suspended then ns.CastTimer.Stop(sample.display) end
	sample.bar:Hide()
	UpdateTicker()
end

--------------------------------------------------------------------------------
-- World samples
--------------------------------------------------------------------------------

local function GetOverlay(plate, realBar)
	local overlay = overlays[plate]
	if not overlay then
		local container = CreateFrame("Frame", nil, plate)
		overlay = T.CreateCastBar(container, "Sample cast")
		if not overlay then return end
		overlay.container = container
		overlays[plate] = overlay
	end
	-- The bar anchors itself inside its container the way the real one does inside the real bar's.
	local container = overlay.container
	container:ClearAllPoints()
	container:SetAllPoints(realBar:GetParent())
	-- Just above the real cast bar, below the timer (which sits at bar level + 5).
	local ok, level = pcall(realBar.GetFrameLevel, realBar)
	overlay:SetFrameLevel((ok and not (issecretvalue and issecretvalue(level)) and level or 100) + 1)
	return overlay
end

local plateCount = 0

local function AddPlate(plate)
	if not plate or plate:IsForbidden() or samples[plate] then return end
	local bar = ns.CastTimer.GetCastBar(plate)
	if not bar then return end
	local overlay = GetOverlay(plate, bar)
	if not overlay then return end
	plateCount = plateCount + 1
	AddSample(plate, overlay, 1.5 + (plateCount % 5) * 0.5) -- 1.5 .. 3.5 s, staggered
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, unit)
	if event == "PLAYER_REGEN_DISABLED" then
		local wasOn = enabled
		T.SetEnabled(false, "combat") -- the options window's Test mode pauses and starts them again after the fight
		-- Said only when they do not come back by themselves: the window's Test mode runs them on the page open now and
		-- starts them again after the fight (its band says "waits for the end of combat"); /spookie test, or samples
		-- kept after the window closed (Keep test mode on when closed), stay off.
		if wasOn and not T.WindowResumes() then ns.Print("test mode turned off: you entered combat.") end
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		AddPlate(C_NamePlate.GetNamePlateForUnit(unit))
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		if plate then RemoveSample(plate) end
	end
end)

function T.IsEnabled()
	return enabled
end

-- Whether the options window's Test mode runs the samples (T.test) on the page it shows now: then it starts them again
-- after a fight.
function T.WindowResumes()
	local Panel, Tree = ns.Panel, ns.Menu
	local window = Panel and Panel.Window and Panel.Window()
	if not (window and window:IsShown() and Panel.IsTestMode and Panel.IsTestMode() and Tree and Tree.TestOf) then return false end
	local key, tab = Panel.CurrentPage(), Panel.CurrentTab()
	local entry = key and Tree.TestOf(key, tab)
	for _, test in ipairs(entry and entry.tests or {}) do
		if test == T.test then return true end
	end
	return false
end

-- reason: "combat" when a fight turns the samples off (Panel.OnTestModeChanged keeps the window's Test mode on then).
function T.SetEnabled(value, reason)
	value = value and true or false
	if value == enabled then return end
	if value then
		if not ns.CastTimer.ready then
			ns.Print("test mode needs the cast timer, which is not available on this client.")
			return
		end
		if InCombatLockdown() then
			ns.Print("test mode cannot be started in combat.")
			return
		end
	end
	enabled = value
	if enabled then
		events:RegisterEvent("NAME_PLATE_UNIT_ADDED")
		events:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		for _, plate in ipairs(C_NamePlate.GetNamePlates()) do AddPlate(plate) end
	else
		events:UnregisterAllEvents()
		for host in pairs(samples) do
			if overlays[host] then RemoveSample(host) end
		end
	end
	if ns.Panel.OnTestModeChanged then ns.Panel.OnTestModeChanged(enabled, reason) end
end

function T.Toggle()
	T.SetEnabled(not enabled)
	if enabled then ns.Print("test mode on. Show enemy nameplates (V) to see sample casts. /spookie test to stop.") end
end

-- What "Test mode" means on the nameplate pages: sample casts on every visible nameplate. Menu v3 (Data/Menu.lua TEST)
-- runs it on Nameplates > General and Enemy plates > Cast bar (castTimer's, CastTimerOptions.lua). The General module
-- loads before this file, so it is given the test from here.
T.test = {
	Start = function() T.SetEnabled(true) end,
	-- stillWanted: the panel's Test mode box is still ticked (the window is closing or another page opened). Only
	-- then may the Cast bar page's "keep test mode on" setting hold the samples; an unticked box always stops them
	-- (0.14.40: samples ran on with the box off and the window closed).
	Stop = function(stillWanted)
		if not (stillWanted and ns.GetDB("castTimer").testModeStays) then T.SetEnabled(false) end
	end,
	-- A sample runs on a visible nameplate (a world sample: our bar laid over a plate's; the options preview's own
	-- sample does not count). No plate in sight: nothing shows.
	Shown = function()
		if not enabled then return false end
		for host in pairs(samples) do
			if overlays[host] then return true end
		end
		return false
	end,
}
if ns.modules.nameplatesGeneral then ns.modules.nameplatesGeneral.test = T.test end

--------------------------------------------------------------------------------
-- Preview sample (options panel)
--------------------------------------------------------------------------------

-- style: optional entry of CastTimer.styles that this preview shows instead of the saved look. opts (optional; menu v3
-- Test mode's scenes, plan 2026-10-19 Task 10): { length = the cast's seconds (3), icon = its texture, paint = true
-- (the Cast bar page's fill colours on it), Outcome = function(loop) -> "interrupted" | "success" | nil (how each
-- loop ends; an interrupt cuts it at 60 %), OnLoop = function(loop) (each cast's start) }.
function T.AddPreview(host, bar, style, opts)
	if not (host and bar) or samples[host] or not ns.CastTimer.ready then return end -- no host: the preview plate failed
	AddSample(host, bar, opts and opts.length or 3, style, opts)
end

-- A preview plate's layout pass hid its cast bar (CastTimerStyles Plate:Relayout): shown again, restyled, while its
-- sample is mid-cast.
function T.Reshow(host)
	local sample = samples[host]
	if not sample or sample.suspended or sample.restUntil then return end
	pcall(StyleCastBar, sample.bar)
	if sample.bar.sampleLabel then sample.bar.Text:SetText(sample.bar.sampleLabel) end
	Paint(sample, "casting")
	sample.bar:Show()
end

-- The preview sample on host (nil while none): how many casts it has started (the harness).
function T.PreviewLoops(host)
	local sample = samples[host]
	return sample and sample.loops
end

-- Blizzard's nameplate settings changed: every sample bar takes them on.
function T.Restyle()
	for _, sample in pairs(samples) do pcall(StyleCastBar, sample.bar) end
end

function T.RemovePreview(host)
	RemoveSample(host)
end

--------------------------------------------------------------------------------
-- Hooks from the cast timer
--------------------------------------------------------------------------------

-- A real cast takes over the plate's display; the sample steps aside until it ends and its bar has faded out.
function T.OnRealCast(plate, active)
	local sample = samples[plate]
	if not sample then return end
	sample.suspended = active
	if active then
		sample.bar:Hide()
	else
		sample.restUntil = GetTime() + REST
	end
end

function T.OnSettingsChanged()
	if TimerEnabled() then return end
	for _, sample in pairs(samples) do
		if not sample.suspended then ns.CastTimer.Stop(sample.display) end
	end
end
