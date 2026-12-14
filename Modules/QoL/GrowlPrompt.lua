-- Quality of life > Hunter: the Growl prompt. When Growl is on autocast in a dungeon or raid group (QoL.lua's
-- CheckGrowl decides), a small window asks whether it should stay on, with one clear switch that turns it off.
-- It replaced a one-line warning in the error frame that was gone in a second (the user, 2026-10-06: "...").
--
-- The switch is a SecureActionButtonTemplate of type "macro": "/petautocasttoggle <Growl>". Toggling a pet's autocast
-- is protected on this client: Blizzard's own pet bar does it from secure buttons (TogglePetAutocast,
-- Blizzard_ActionBar/Shared/PetActionBar.lua), and /petautocastoff|on|toggle are secure slash commands that call
-- C_Spell.SetSpellAutoCastEnabled (Blizzard_ChatFrameBase/Mainline/SlashCommandsOverrides.lua, added with
-- CheckAddSecureSlashCommand). SLASH_PET_AUTOCASTTOGGLE1 = "/petautocasttoggle" is in the live dump
-- (references/live/combat/constants.txt), rulebook section 13. Registered for up AND down clicks, as the rare
-- target button (Rares.lua: with ActionButtonUseKeyDown on, an "AnyUp" secure button never ran its macro).
--
-- A window holding a secure button may not be shown, hidden or changed in combat: it is built, filled, shown and hidden
-- only out of combat. PLAYER_REGEN_DISABLED (its handler runs before the lockdown starts) hides it at once; if Growl
-- is still on autocast it comes back 2 s after the fight. No secure snippets (rulebook 5.2).
--
-- States: "asking" (Autocast ON, the switch lit in the warning colour), "off" (the switch slides to OFF, "Growl
-- autocast is off" in the ok colour, the window leaves after HOLD unless pointed at), "leaving".

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("growl prompt")

local GROWL_SPELL = 2649 -- rank 1; ranks share the name the pet bar and the slash command use
local WIDTH, TOP = 300, -200 -- under the ammo prompt's slot (-140)
local INNER = WIDTH - 34
local HEIGHT = 168 -- the state line (y -108, 13 tall) ends 10 above the footer (156 cut it, report 2026-10-10)
local HOLD, AFTER_COMBAT = 2.5, 2
local SWITCH_W, SWITCH_H, KNOB = 52, 22, 16

local frame
local state -- nil (hidden), "asking", "off", "leaving"
local pending = false -- hidden by a fight while asking: asked again after it (once per instance)
-- The instance it was answered for (Keep it on, the close button, or a second fight): not asked again there, however
-- often the pet dies, is called back or a fight hides it (report 2026-10-10: "this window opens all the time in the
-- dungeon"). Cleared on leaving the instance.
local answered, backAfterFight = nil, false
local sampleWait = false -- Test mode's sample asked off in the lockdown: it goes as the fight ends (Sample, below)

local function InstanceKey()
	local inInstance = IsInInstance()
	if not inInstance then return nil end
	local name, _, difficulty, _, _, _, _, id = GetInstanceInfo()
	return tostring(id or name) .. ":" .. tostring(difficulty)
end
local events = CreateFrame("Frame")
-- Leaving an instance clears its answer: PLAYER_ENTERING_WORLD only while there is one to clear (plan 2026-10-12
-- Task 28; the OnEvent below lets it go).
local function Remember() events:RegisterEvent("PLAYER_ENTERING_WORLD") end

local function Animate(owner, slot, duration, delay, step, done, ease)
	if Motion.reduced then
		Motion.Stop(owner, slot)
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, delay, step, done, ease)
end

local function EaseIn(t) return t * t end

local function GrowlName()
	return C_Spell.GetSpellName and C_Spell.GetSpellName(GROWL_SPELL) or nil
end

local function Place(rise, scale)
	frame:SetScale(scale)
	frame:ClearAllPoints()
	frame:SetPoint("TOP", UIParent, "TOP", 0, (TOP - rise) / scale)
end

-- The switch at p (1 = ON, 0 = OFF): the knob's place, the fill and the label between the two colours.
local function SetSwitch(p)
	local s = frame.switch
	local wr, wg, wb = Style.Color("warn")
	local fr, fg, fb = Style.Color("field")
	s.fill:SetColorTexture(fr + (wr - fr) * p, fg + (wg - fg) * p, fb + (wb - fb) * p, 1)
	s.knob:ClearAllPoints()
	s.knob:SetPoint("LEFT", s, "LEFT", 3 + (SWITCH_W - KNOB - 6) * p, 0)
	s.on:SetAlpha(p)
	s.off:SetAlpha(1 - p)
end

local Leave, Dismiss

local function Build()
	frame = CreateFrame("Frame", nil, UIParent)
	frame:SetSize(WIDTH, HEIGHT)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:Hide()
	Style.Solid(frame, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(frame, "line"):SetRGBA(0, 0, 0, 1)
	local ring = CreateFrame("Frame", nil, frame)
	ring:SetPoint("TOPLEFT", 1, -1)
	ring:SetPoint("BOTTOMRIGHT", -1, 1)
	Style.Border(ring, "line")

	local header = CreateFrame("Frame", nil, frame)
	header:SetPoint("TOPLEFT", 2, -2)
	header:SetPoint("TOPRIGHT", -2, -2)
	header:SetHeight(30)
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	local rule = Style.Solid(header, "BORDER", "line")
	rule:SetPoint("TOPLEFT", header, "BOTTOMLEFT")
	rule:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT")
	rule:SetHeight(1)
	frame.title = Style.Text(header, 14, "text")
	frame.title:SetPoint("LEFT", 12, 0)
	frame.title:SetText("Growl is on autocast")
	local close = CreateFrame("Button", nil, header)
	close:SetSize(30, 29)
	close:SetPoint("RIGHT")
	close.text = Style.Text(close, 16, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", Guard(function() Dismiss() end))

	frame.why = Style.Text(frame, 12, "muted")
	frame.why:SetPoint("TOPLEFT", 17, -46)
	frame.why:SetWidth(INNER)
	frame.why:SetJustifyH("LEFT")
	frame.why:SetWordWrap(true)
	frame.why:SetText("In a group Growl taunts mobs off your tank. Turn it off for this dungeon?")

	-- The switch row: "Autocast" and its state at the left, the switch at the right.
	frame.label = Style.Text(frame, 12, "text")
	frame.label:SetPoint("TOPLEFT", 17, -92)
	frame.label:SetText("Autocast")
	frame.stateText = Style.Text(frame, 11, "warn")
	frame.stateText:SetPoint("TOPLEFT", 17, -108)

	local switch = CreateFrame("Button", nil, frame, "SecureActionButtonTemplate")
	switch:SetSize(SWITCH_W, SWITCH_H)
	switch:SetPoint("TOPRIGHT", -17, -92)
	switch:RegisterForClicks("AnyUp", "AnyDown")
	switch:SetAttribute("type", "macro")
	switch.fill = switch:CreateTexture(nil, "BACKGROUND")
	switch.fill:SetAllPoints()
	Style.Border(switch, "line")
	switch.knob = Style.Solid(switch, "ARTWORK", "text")
	switch.knob:SetSize(KNOB, KNOB)
	switch.on = Style.Text(switch, 11, "bg")
	switch.on:SetPoint("LEFT", 6, 0)
	switch.on:SetText("ON")
	switch.off = Style.Text(switch, 11, "muted")
	switch.off:SetPoint("RIGHT", -6, 0)
	switch.off:SetText("OFF")
	switch:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(state == "off" and "Turn Growl autocast back on" or "Turn Growl autocast off", 1, 1, 1)
		GameTooltip:Show()
	end)
	switch:HookScript("OnLeave", function() GameTooltip:Hide() end)
	frame.switch = switch

	local footer = CreateFrame("Frame", nil, frame)
	footer:SetPoint("BOTTOMLEFT", 2, 2)
	footer:SetPoint("BOTTOMRIGHT", -2, 2)
	footer:SetHeight(37)
	local top = Style.Solid(footer, "BORDER", "line")
	top:SetPoint("TOPLEFT")
	top:SetPoint("TOPRIGHT")
	top:SetHeight(1)
	frame.keep = Widgets.Button(footer, "Keep it on", Guard(function() Dismiss() end))
	frame.keep:SetPoint("RIGHT", -12, 0)
	frame.hint = Style.Text(footer, 11, "faint")
	frame.hint:SetPoint("LEFT", 12, 0)
	frame.hint:SetText("Asked again next dungeon")
end

local SLOTS = { "window", "switch", "state", "keep" }

local function StopAll()
	if not frame then return end
	for _, slot in ipairs(SLOTS) do Motion.Stop(frame, slot) end
end

local function Watch(on)
	for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
end

local function HideNow()
	if not frame then return end
	StopAll()
	if not InCombatLockdown() then frame:Hide() end
	state = nil
	Watch(pending)
end

local function SetAsking()
	frame.stateText:SetText("On - Growl taunts by itself")
	frame.stateText:SetTextColor(Style.Color("warn"))
	frame.keep:SetAlpha(1)
	frame.keep:Show()
	frame.hint:SetAlpha(1)
end

-- Asks: out of combat only (a secure button is in it).
local function Ask()
	local name = GrowlName()
	if not name then return end
	local key = InstanceKey()
	if key and answered == key then pending = false return end
	if InCombatLockdown() then
		pending = true
		Watch(true)
		return
	end
	pending = false
	if not frame then Build() end
	frame.switch:SetAttribute("type", "macro") -- (Test mode's sample takes the type away)
	frame.switch:SetAttribute("macrotext", "/petautocasttoggle " .. name)
	if state == "asking" then return end
	local was = state
	state = "asking"
	StopAll()
	Watch(true)
	SetAsking()
	SetSwitch(1)
	frame:Show()
	if was == "off" then return end -- turned back on while it showed "off": stays, no entrance
	-- Arrive: rise 6 and grow from 0.97 at the top edge (200 ms, as the ammo prompt), the switch lights up after.
	Place(6, 0.97)
	frame:SetAlpha(0)
	Animate(frame, "window", 0.2, 0, function(p)
		frame:SetAlpha(p)
		Place(6 * (1 - p), 0.97 + 0.03 * p)
	end)
	SetSwitch(0)
	Animate(frame, "switch", 0.22, 0.12, SetSwitch)
end

function Leave()
	if not frame or not frame:IsShown() or state == "leaving" then return end
	state = "leaving"
	Watch(pending)
	local from = frame:GetAlpha()
	Animate(frame, "window", 0.14, 0, function(p) frame:SetAlpha(from * (1 - p)) end, function()
		if not InCombatLockdown() then frame:Hide() end
		if state == "leaving" then state = nil end
	end, EaseIn)
end

function Dismiss()
	if state == "sample" then Leave() return end -- Test mode's sample answers nothing
	pending = false
	answered = InstanceKey()
	Remember()
	Leave()
end

-- Autocast went off while the window showed (the switch, or the pet bar by hand): the switch slides to OFF, the line
-- says so in the ok colour, the "Keep it on" choice goes, and the window leaves after HOLD (longer while pointed at).
local function TurnedOff()
	pending = false
	if not frame or state ~= "asking" then return end
	state = "off"
	frame.run = (frame.run or 0) + 1
	local run = frame.run
	Motion.Stop(frame, "switch")
	Animate(frame, "switch", 0.2, 0, function(p) SetSwitch(1 - p) end)
	Animate(frame, "state", 0.16, 0, function(p) frame.stateText:SetAlpha(1 - p) end, function()
		frame.stateText:SetText("Off - your pet will not taunt")
		frame.stateText:SetTextColor(Style.Color("ok"))
		Animate(frame, "state", 0.2, 0, function(p) frame.stateText:SetAlpha(p) end)
	end)
	Animate(frame, "keep", 0.12, 0, function(p) frame.keep:SetAlpha(1 - p) frame.hint:SetAlpha(1 - p) end)
	C_Timer.After(HOLD, Guard(function()
		local function Check()
			if frame.run ~= run or state ~= "off" then return end
			if frame:IsMouseOver() then C_Timer.After(0.2, Guard(Check)) return end
			Leave()
		end
		Check()
	end))
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		-- This handler runs before the lockdown: the window (and its secure switch) can still be hidden.
		if state == "asking" then
			-- Back after the fight once; hidden by a fight again, it counts as answered for this instance.
			if backAfterFight then answered = InstanceKey() Remember() else pending = true end
		end
		if state then HideNow() end
		Watch(pending)
	elseif event == "PLAYER_ENTERING_WORLD" then
		local key = InstanceKey()
		if key ~= answered then answered, backAfterFight = nil, false end
		if answered == nil and not backAfterFight then events:UnregisterEvent("PLAYER_ENTERING_WORLD") end
	elseif event == "PLAYER_REGEN_ENABLED" then
		-- Test mode's sample asked off in the lockdown goes now (unless it was asked for again meanwhile).
		if sampleWait then
			sampleWait = false
			if state == "sample" then HideNow() end
		end
		if not pending then return end
		C_Timer.After(AFTER_COMBAT, Guard(function()
			if pending and not InCombatLockdown() and ns.GrowlWanted and ns.GrowlWanted() then backAfterFight = true Remember() Ask()
			elseif not InCombatLockdown() then pending = false Watch(false) end
		end))
	end
end))

ns.GrowlPrompt = {
	-- QoL.lua's CheckGrowl: on = Growl on autocast in a group instance. Called when that changes.
	Update = function(on, autocastOff)
		if on then Ask()
		elseif state == "asking" and autocastOff then TurnedOff()
		elseif state == "asking" then pending = false Leave() -- left the group or the instance
		else pending = false end
	end,
	-- (QoL.lua with the prompt's row off; Test mode's sample is the test's own and stays)
	Hide = function()
		pending = false
		if state ~= "sample" then HideNow() end
	end,
	Frame = function() return frame end,
	State = function() return state end,
}

-- Test mode (Hunter pets; menu v3, plan 2026-10-19 Task 13, QoL.lua tests.growl): the prompt as it asks, out of combat
-- only. Its switch is the real secure button with its type taken away, so a click turns nothing on or off: it slides
-- between ON and OFF with the line under it, and that is all. Keep it on and the close button take it away and answer
-- nothing (no instance remembered). A fight hides it as it hides the real prompt (the events' own handler); asked off in
-- the lockdown, it goes when the fight ends. A real prompt on screen is left as it is. Sample(false) takes it away.
local sampleOn = true

local function SampleSwitch(on, animate)
	sampleOn = on
	frame.stateText:SetText(on and "On - Growl taunts by itself" or "Off - your pet will not taunt")
	frame.stateText:SetTextColor(Style.Color(on and "warn" or "ok"))
	Motion.Stop(frame, "switch")
	if animate then
		Animate(frame, "switch", 0.2, 0, function(p) SetSwitch(on and p or 1 - p) end)
	else
		SetSwitch(on and 1 or 0)
	end
end

function ns.GrowlPrompt.Sample(on)
	if on then
		sampleWait = false
		if state == "sample" or InCombatLockdown() then return end
		if state then return end -- a real prompt: left as it is
		if not frame then Build() end
		frame.switch:SetAttribute("type", nil)
		frame.switch:SetAttribute("macrotext", nil)
		if not frame.sampleHooked then
			frame.sampleHooked = true
			-- (registered for up and down clicks: one slide per click, on the way up)
			frame.switch:HookScript("OnClick", Guard(function(_, _, down)
				if state == "sample" and not down then SampleSwitch(not sampleOn, true) end
			end))
		end
		state = "sample"
		StopAll()
		Watch(true) -- the fight's start hides it, as the real prompt
		SetAsking()
		SampleSwitch(true, false)
		frame:Show()
		Place(6, 0.97)
		frame:SetAlpha(0)
		Animate(frame, "window", 0.2, 0, function(p)
			frame:SetAlpha(p)
			Place(6 * (1 - p), 0.97 + 0.03 * p)
		end)
	elseif state == "sample" then
		if InCombatLockdown() then
			-- a window holding a secure button does not hide in the lockdown: after it
			sampleWait = true
			events:RegisterEvent("PLAYER_REGEN_ENABLED")
			return
		end
		HideNow()
	end
end

-- Whether the sample is on screen (Test mode's Shown).
function ns.GrowlPrompt.SampleShown()
	return (state == "sample" and not sampleWait and frame ~= nil and frame:IsShown()) and true or false
end
