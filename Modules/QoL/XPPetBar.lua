-- Quality of life > Experience bars > Pet bar (hunters): the pet's XP in the second row of the experience bars' frame
-- (XPFrame.lua places it: a shorter row under or over your bar, toward the screen's middle - in the bronze frame's
-- second slot, or with None centred past your bar; alone on Blizzard's container when your bar is hidden). Forever has
-- no pet XP bar on the HUD (Blizzard_StatusTrackingBar/Camelot/
-- PetExpBar.xml is the template of the stable and the pet paper doll only), so this one is ours throughout. Its first
-- look (0.80: a floating bar with Frame / Tab / Tray borders, docs/mockups/pet-xp-bar.html) was replaced on 2026-10-09
-- (docs/mockups/xp-bars-v2.html: one frame with your bar; its carved wooden hood went in 0.99.92).
--
-- Standard for a hunter with a pet out (no on / off option since 2026-10-09: XPBar.Migrate retires the old petBar
-- key) while the pet can gain XP. A pet at your level gains none, so the bar leaves (the user, 2026-10-11: "..."), as it does when no pet is out: the pet's level at
-- or past yours, or the game giving it nothing to reach (GetPetExperience's max 0, which PaperDollFrame.lua's
-- PetPaperDollFrameExpBar also allows for). It comes back when you level (PLAYER_LEVEL_UP with the new level,
-- UNIT_LEVEL player) - events only, no polling; XPFrame.SetPet takes the pet's row and ring away with it.
-- The bar is drawn as yours: 0.7 of your bar's height (at least 9) in the look's own frame (XPFrame.lua: the bronze
-- frame's slot, or Blizzard's frame with None), the fill on the inner bar (BOTTOMLEFT 1, 2, w - 3 x h - 3) with its
-- ends cut straight, and Blizzard's dividers (XPBar.Segments: 20 on Forever, n - 1 of them, each 3 wide with its
-- LEFT at width / n * i - the same share of the row as on yours; 10 high as yours, less only on a lower row). The fill
-- is the faction fill of the Pet colour option (green by default).
-- Text: the Pet option (None by default since 2026-10-09, XP, Percent, To go), shown as your bar's text is (Always,
-- or On hover - the pointer on either bar); empty while there is no XP to reach.
-- Motion (UI/Motion.lua): an XP gain grows the fill (280 ms ease-out), also in combat, as your bar's; a level up runs
-- to the end (200), then fills from 0 (280). Reduce motion snaps. Coming and going is XPFrame.SetPet's.
-- The pointer on it (or on your bar) opens both hover panels side by side (XPInfo.lua): yours and the pet's own
-- (PetBar.InfoLines).

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local XPBar, XPRate = ns.XPBar, ns.XPRate
local Guard = ns.Guard("pet experience bar")
local issecret = issecretvalue or function() return false end

local PetBar = {}
ns.XPPetBar = PetBar

local GROW, RUN_OUT = 0.28, 0.2

local db
local frame
local data = { cur = 0, max = 1, level = 0, name = nil, atMax = false }
local ring = XPRate.NewRing()
local lastPet = { cur = nil, max = nil, level = nil }
-- The pet's XP from your last kill: its last gain, except one within XPRate.QUEST_GUARD of a quest turn-in (either
-- comes first: a turn-in right after puts the one before back). Not paired with your own kill line: at your level cap
-- or on mobs grey to you there is none, and the pet still levels on its kills (review 2026-11-18).
local lastKill
local beforeGain, petDeltaAt -- lastKill before the pet's last gain, and when that gain came (XPRate.clock)

-- No pet out, or another one called (UNIT_PET): the last read is forgotten, so the next pet's first read is where its
-- gains start - never the difference to the pet before (review 2026-11-18).
local function ForgetPet()
	lastPet.cur, lastPet.max, lastPet.level, lastPet.known = nil, nil, nil, nil
	beforeGain, petDeltaAt = nil, nil
end
local fill = 0 -- the fill's share on screen now
local sampling = false -- a sample on show (PetBar.Sample): the pet's events leave it until Sample(nil)
local presample        -- the pet's data from before the sample

local function IsHunter()
	local _, class = UnitClass("player")
	return class == "HUNTER"
end

--------------------------------------------------------------------------------
-- The pet's XP
--------------------------------------------------------------------------------

-- Your level as PLAYER_LEVEL_UP gave it: UnitLevel("player") may still say the old one while that event runs.
local levelSeen

-- cur, max, level of the pet and whether it is at your level, or nil (no pet, secret, not a number). max is 0 when
-- the game gives the pet no XP to reach.
local function ReadPet()
	if not UnitExists("pet") then return nil end
	local cur, max = GetPetExperience()
	local level, myLevel = UnitLevel("pet"), UnitLevel("player")
	if issecret(cur) or issecret(max) or issecret(level) or issecret(myLevel) then return nil end
	if type(level) ~= "number" then return nil end
	-- known: the game gave the pet's XP and something to reach (a gain is counted only between two such reads)
	local known = type(cur) == "number" and type(max) == "number" and max > 0
	if type(cur) ~= "number" then cur = 0 end
	if type(max) ~= "number" or max < 0 then max = 0 end
	if type(myLevel) == "number" and levelSeen and levelSeen > myLevel then myLevel = levelSeen end
	return cur, max, level, type(myLevel) == "number" and level >= myLevel, known
end

-- The pet can gain XP: below your level with XP to reach.
local function CanGain(max, atMax) return not atMax and type(max) == "number" and max > 0 end

-- The fill's share for a pet's data: its XP, full without XP to reach.
local function Share(s)
	if not s.max or s.max <= 0 then return 1 end
	return math.max(0, math.min(1, s.cur / s.max))
end
PetBar.Share = Share

local function PetName()
	local name = UnitName("pet")
	if issecret(name) or type(name) ~= "string" or name == "" then return "Pet" end
	return name
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local function Build()
	frame = CreateFrame("Frame", "SpookieUIPetXPBar", UIParent)
	frame:SetFrameStrata("MEDIUM")
	frame:SetSize(100, 12)
	frame:EnableMouse(true)
	frame:SetAlpha(0)
	frame:Hide()
	frame.fill = frame:CreateTexture(nil, "ARTWORK")
	frame.fill:SetPoint("BOTTOMLEFT", 1, 2)
	-- Look None (0.97.2): Blizzard's background and frame as on your bar (XPBar.lua Build), shown by DrawFill.
	frame.plainBack = frame:CreateTexture(nil, "BACKGROUND")
	frame.plainBack:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 2)
	frame.plainBack:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -1)
	XPBar.Atlas(frame.plainBack, XPBar.PLAIN.background)
	frame.plainBack:Hide()
	frame.plainFrame = frame:CreateTexture(nil, "OVERLAY")
	frame.plainFrame:SetAllPoints()
	XPBar.Atlas(frame.plainFrame, XPBar.PLAIN.frame)
	frame.plainFrame:Hide()
	-- The dividers above the fill (as your bar's: their own frame), the text above those.
	frame.art = CreateFrame("Frame", nil, frame)
	frame.art:SetAllPoints()
	frame.dividers = {}
	for i = 1, XPBar.DIVIDERS - 1 do
		local divider = frame.art:CreateTexture(nil, "OVERLAY")
		divider:SetSize(3, 10)
		XPBar.Atlas(divider, XPBar.ATLAS.divider)
		frame.dividers[i] = divider
	end
	frame.textFrame = CreateFrame("Frame", nil, frame)
	frame.textFrame:SetAllPoints()
	frame.text = frame.textFrame:CreateFontString(nil, "OVERLAY")
	Style.SetFont(frame.text, Style.GAME_FONT, 10, "OUTLINE") -- a font before any SetText (rulebook 5.3)
	frame.text:SetPoint("CENTER", 0, 1)
	frame.text:SetWordWrap(false)
	frame.text:Hide()
	frame:SetScript("OnSizeChanged", Guard(function()
		PetBar.PlaceDividers()
		PetBar.Paint(false)
	end))
	frame:SetScript("OnEnter", Guard(function(self) XPBar.Hover(self, true) end))
	frame:SetScript("OnLeave", Guard(function(self) XPBar.Hover(self, false) end))
end

--------------------------------------------------------------------------------
-- Paint
--------------------------------------------------------------------------------

local function DrawFill(share)
	-- Look None: Blizzard's frame round the pet's bar too, the fill in Blizzard's atlas, cut straight (XPBar.lua Place)
	local plain = XPBar.LookNone() and true or false
	frame.plainBack:SetShown(plain)
	frame.plainFrame:SetShown(plain)
	local w, h = frame:GetWidth() - 3, frame:GetHeight() - 3
	fill = math.max(0, math.min(1, share))
	if w <= 0 or h <= 0 or fill * w < 0.5 then frame.fill:Hide() return end
	-- the bronze frame: from under its slot's left end (and on past the right one when full), BRONZE_PAD
	local bronze = ns.XPFrame and ns.XPFrame.Bronze and ns.XPFrame.Bronze()
	local pad = bronze and ns.XPFrame.BRONZE_PAD or 0
	frame.fill:ClearAllPoints()
	frame.fill:SetPoint("BOTTOMLEFT", 1 - pad, 2)
	frame.fill:SetSize(fill * w + pad + (fill >= 1 and pad or 0), h)
	XPBar.Crop(frame.fill, XPBar.LookAtlas(XPBar.FillAtlas(db and db.petColour or "green", "green")), 0, fill)
	frame.fill:Show()
end

-- Blizzard's dividers on the pet row, as XPBar.Paint places yours: the same count, each LEFT at width / n * i.
function PetBar.PlaceDividers()
	if not frame then return end
	local n = XPBar.Segments()
	local segment = frame:GetWidth() / n
	local h = math.max(1, math.min(10, frame:GetHeight()))
	for i, divider in ipairs(frame.dividers) do
		XPBar.PlaceDivider(divider, frame, segment * i, h) -- on whole pixels, as yours
		divider:SetShown(i < n)
	end
end

local leveledFrom
function PetBar.Paint(animate)
	if not frame then return end
	local target = Share(data)
	-- Fills ease in combat too (as Blizzard's own bar); only Reduce motion and a hidden bar snap.
	if not animate or Motion.reduced or not frame:IsShown() then
		Motion.Stop(frame, "fill")
		DrawFill(target)
		leveledFrom = nil
		return
	end
	local from = fill
	if leveledFrom then
		leveledFrom = nil
		Motion.Run(frame, "fill", RUN_OUT, 0, function(k) DrawFill(from + (1 - from) * k) end, function()
			Motion.Run(frame, "fill", GROW, 0, function(k) DrawFill(target * k) end, nil, Motion.EaseOut)
		end, Motion.EaseOut)
		return
	end
	Motion.Run(frame, "fill", GROW, 0, function(k) DrawFill(from + (target - from) * k) end, nil, Motion.EaseOut)
end

-- The pet bar's text for a setting (s: the pet's data, the module's own when nil).
function PetBar.TextFor(setting, s)
	s = s or data
	if setting == nil or setting == "none" then return "" end
	if not s.max or s.max <= 0 then return "" end -- no XP to reach: the panel says why
	local Big = XPRate.Big
	if setting == "xp" then return ("%s / %s"):format(Big(s.cur), Big(s.max)) end
	if setting == "percent" then return math.floor(s.cur / s.max * 100) .. "%" end
	if setting == "togo" then return Big(s.max - s.cur) .. " to go" end
	return ""
end

function PetBar.UpdateText()
	if not frame then return end
	local text = PetBar.TextFor(db and db.petText or "none")
	frame.text:SetText(text)
	-- As your bar's text: Always, or On hover.
	local visible = text ~= "" and XPBar.TextVisible()
	frame.text:SetShown(visible and true or false)
end

local function ReadData()
	local cur, max, level, atMax, known = ReadPet()
	if not cur then return false end
	if lastPet.level and level > lastPet.level then leveledFrom = lastPet.level end
	-- Gains for the pet's rate: across one level, as the player's; only between two reads where the game gave the
	-- pet's XP and something to reach. Report 20261117-191905 showed "..." and 59.3k per
	-- hour: 14,212 was the pet's whole XP on its level and the only gain in the panel's 15 minutes - a gain counted
	-- from a read of 0. Which read gave the 0 is not recorded; GetPetExperience without an answer (or 0, 0) is the
	-- one this guard covers, a real-looking 0 with its max is not.
	local delta = 0
	if known and lastPet.known then
		delta = XPRate.Delta({ xp = lastPet.cur, max = lastPet.max, level = lastPet.level }, cur, max, level)
	end
	lastPet.known = known
	if delta > 0 then
		local t = XPRate.clock()
		ring:Add(delta, t)
		if not XPRate.NearQuest(t) then
			beforeGain, petDeltaAt = lastKill, t
			lastKill = delta
		end
	end
	lastPet.cur, lastPet.max, lastPet.level = cur, max, level
	data.cur, data.max, data.level, data.atMax, data.name = cur, max, level, atMax, PetName()
	return true
end

-- A turn-in just after the pet's gain: that gain was the quest's.
XPRate.OnQuestTurnedIn(function(t)
	if petDeltaAt and t - petDeltaAt < XPRate.QUEST_GUARD then lastKill = beforeGain end
	beforeGain, petDeltaAt = nil, nil
end)

-- A pet out that can gain XP: the bar on screen. At your level (or with nothing to reach) it leaves as with no pet.
local function Wanted()
	if not (db and db.enabled and IsHunter()) then return false end
	local cur, max, _, atMax = ReadPet()
	return cur ~= nil and CanGain(max, atMax)
end

-- On screen or not for the pet and the settings now; values in place. animate: a change seen happening (a summon, a
-- dismiss, an XP gain, a level).
function PetBar.Update(animate)
	if not frame or sampling then return end -- a sample on show stays until Sample(nil)
	local want = Wanted()
	local XPFrame = ns.XPFrame
	if want then
		local had = XPFrame and XPFrame.PetTarget()
		ReadData()
		if XPFrame then XPFrame.SetPet(true, animate) end
		PetBar.Paint(animate and had)
		PetBar.UpdateText()
	else
		if ReadPet() then ReadData() else ForgetPet() end -- the pet's data stays current for its lines
		if XPFrame then XPFrame.SetPet(false, animate) end
	end
	if ns.XPInfo and ns.XPInfo.Update then ns.XPInfo.Update() end -- open panels: the pet's comes or goes, its numbers
end

--------------------------------------------------------------------------------
-- The pet's hover panel (XPInfo.lua through XPBar.PanelLines)
--------------------------------------------------------------------------------

local HAPPINESS = { "Unhappy", "Content", "Happy" } -- PET_HAPPINESS1-3 when the client has no strings

-- The pet's happiness and loyalty (C_PetInfo, as Blizzard's PetHappiness.lua and the pet paper doll read them), each
-- left out when the game gives nothing.
local function MoodLines(tip, c)
	local Double, Plain = XPBar.Double, ns.Plain
	local info = rawget(_G, "C_PetInfo")
	if type(info) ~= "table" then return end
	local any = false
	if type(info.GetPetHappiness) == "function" then
		local ok, happiness, damage = pcall(info.GetPetHappiness)
		happiness, damage = ok and Plain(happiness, "number") or nil, ok and Plain(damage, "number") or nil
		local text = happiness and (Plain(rawget(_G, "PET_HAPPINESS" .. happiness), "string") or HAPPINESS[happiness])
		if text then
			if damage and damage > 0 then text = ("%s  \194\183  %d%% damage"):format(text, math.floor(damage + 0.5)) end
			tip:AddLine(" ")
			any = true
			Double(tip, "Happiness", text, c.label, happiness == 1 and c.bad or (happiness == 3 and c.good or c.value))
		end
	end
	if type(info.GetPetLoyalty) == "function" then
		local ok, loyalty = pcall(info.GetPetLoyalty)
		loyalty = ok and Plain(loyalty, "string") or nil
		if loyalty and loyalty ~= "" then
			if not any then tip:AddLine(" ") end
			Double(tip, "Loyalty", (loyalty:gsub("^[Ll]oyalty%s+", "")), c.label, c.value)
		end
	end
end

-- Heading: name and level (with the percent while it gains). Gaining: XP and XP left; XP per hour and time to level at
-- the pet's own 15-minute rate (both always, muted "after N minutes" until the rate is known); kills to level at its
-- last kill's XP. At your level (the bar is gone then, the lines stay right): "Max for your level" and when it gains
-- again. Then its happiness and loyalty. Never only the heading: the panel always has a body.
function PetBar.InfoLines(tip)
	local Double, Big, Short, Span = XPBar.Double, XPRate.Big, XPRate.Short, XPRate.Span
	local c = XPBar.Colours()
	local name, level = data.name or "Pet", "Level " .. tostring(data.level)
	if data.atMax or data.max <= 0 then
		Double(tip, name, level, c.label, c.value)
		if data.atMax then
			Double(tip, "Max for your level", nil, c.value)
			Double(tip, "Gains XP again when you level", nil, c.dim)
		else -- below your level with no XP to reach (not seen; the game's own bar hides then)
			Double(tip, "No XP to reach", nil, c.value)
			Double(tip, "The game gives this pet no XP now", nil, c.dim)
		end
		MoodLines(tip, c)
		return
	end
	local left = math.max(0, data.max - data.cur)
	Double(tip, name, level .. "  \194\183  " .. XPBar.Pct(data.cur, data.max), c.label, c.value)
	Double(tip, Big(data.cur) .. " / " .. Big(data.max), Big(left) .. " left", c.value, c.value)
	tip:AddLine(" ")
	local now = XPRate.clock()
	local rate = ring:Rate(now, 15)
	if rate and rate > 0 then
		Double(tip, "XP per hour", Short(rate), c.label, c.value)
		Double(tip, "Time to level", Span(XPRate.TimeToLevel(left, rate)), c.label, c.value)
	elseif rate then
		Double(tip, "XP per hour", "0", c.label, c.value)
		Double(tip, "Time to level", "no XP lately", c.label, c.dim)
	else
		local after = XPRate.After(ring:WarmupLeft(now))
		Double(tip, "XP per hour", after, c.label, c.dim)
		Double(tip, "Time to level", after, c.label, c.dim)
	end
	if lastKill and lastKill > 0 and left > 0 then
		Double(tip, "Kills to level", ("%s  \194\183  %s XP each"):format(Big(math.ceil(left / lastKill)), Big(lastKill)), c.label, c.value)
	end
	MoodLines(tip, c)
end

--------------------------------------------------------------------------------
-- Events and settings
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local EVENTS = { "UNIT_PET", "UNIT_PET_EXPERIENCE", "UNIT_LEVEL", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" }
local registered = false

-- UNIT_PET a frame later (ns.PetEventsLater, rulebook "Events fired inside a secure call"): the bar is worked out in
-- an execution of our own, never in the dispatch Blizzard's pet bar shares (audit 2026-11-11).
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, unit)
	if event == "UNIT_PET" and unit ~= "player" then return end
	if event == "UNIT_LEVEL" and unit ~= "player" and unit ~= "pet" then return end
	-- PLAYER_LEVEL_UP carries the new level before UnitLevel("player") has it.
	if event == "PLAYER_LEVEL_UP" and type(unit) == "number" and not issecret(unit) then levelSeen = unit end
	-- a summon, a dismiss or another pet: its gains start from its own first read (ForgetPet)
	if event == "UNIT_PET" then ForgetPet() end
	-- A summon, a dismiss, a gain or a level (the pet reaching yours, you leaving it behind) is seen happening; a login
	-- is put in place.
	PetBar.Update(event ~= "PLAYER_ENTERING_WORLD")
end)))

function PetBar.Refresh(settings)
	db = settings
	local on = settings and settings.enabled and IsHunter() and true or false
	if on and not frame then Build() end
	if on ~= registered then
		registered = on
		for _, event in ipairs(EVENTS) do
			if on and event == "UNIT_PET" then events:RegisterUnitEvent(event, "player") -- your own pet only
			elseif on and event == "UNIT_LEVEL" then events:RegisterUnitEvent(event, "player", "pet")
			elseif on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
		end
	end
	-- The pace clock starts with the module, bar or no bar: started only with a drawn bar it never started while the bar
	-- was built later, and the panel said "after 1 minute" for good (report 2026-10-11).
	if on and not ring.started then ring:Start(XPRate.clock()) end
	if not frame then return end
	if on then
		local outline = Style.Flags(settings.fontOutline or "thin") or "OUTLINE"
		Style.SetFont(frame.text, settings.font or Style.GAME_FONT, math.max(8, (settings.fontSize or 12) - 2), outline)
		if not ring.started then ring:Start(XPRate.clock()) end
	end
	PetBar.Update(false)
	PetBar.PlaceDividers() -- the gamepad UI may have changed the count
	if frame:IsShown() then
		PetBar.Paint(false)
		PetBar.UpdateText()
	end
end

function PetBar.Shown() return frame ~= nil and frame:IsShown() and ns.XPFrame ~= nil and ns.XPFrame.PetTarget() end
function PetBar.Frame() return frame end
function PetBar.Data() return data end
-- For the XP overview (XPOverview.lua): the pet's XP per hour over 15 minutes (nil until known), its last kill's XP.
function PetBar.Rate() return ring:Rate(XPRate.clock(), 15) end
function PetBar.KillXP() return lastKill end
function PetBar.Fill() return fill end
-- A sample pet for the self-test (nil: the game's again). A sample at your level (or with nothing to reach) takes the
-- bar away, as the game's pet does.
function PetBar.Sample(sample)
	if not frame then Build() end
	-- the pet's data as it was, put back at the end (with no pet out nothing reads it again)
	if sample and not sampling then
		presample = {}
		for k, v in pairs(data) do presample[k] = v end
	elseif not sample and presample then
		for k in pairs(data) do data[k] = nil end
		for k, v in pairs(presample) do data[k] = v end
		presample = nil
	end
	sampling = sample ~= nil
	if sample then
		for k, v in pairs(sample) do data[k] = v end
		if ns.XPFrame then ns.XPFrame.SetPet(CanGain(data.max, data.atMax), false) end
		PetBar.Paint(false)
		PetBar.UpdateText()
	else
		if ns.XPFrame then ns.XPFrame.SetPet(false, false) end
		PetBar.Update(false)
	end
end
