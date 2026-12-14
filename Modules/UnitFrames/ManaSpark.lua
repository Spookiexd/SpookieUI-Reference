-- Mana spark (Unit frames > Mana spark, key manaSpark; idea from the EllesmereUI 10.0.6 study 2026-12-03, written from
-- scratch here). A spark runs along your mana bar on Blizzard's player frame:
--   "rule"   for the five seconds after a spell that costs mana: your regen is low until it reaches the end
--   "off"    nothing (Off's and Quality of life's value: it draws on Blizzard's frame)
-- The tooltip-free, one-choice form: the user's options rule "...".
--
-- Facts:
--   * Forever's mana regen is continuous, not Classic's 2 s server tick (the user's /run, 2026-12-05: 46 and 69
--     UNIT_POWER_FREQUENT "MANA" events in 10 s standing still; the number on Blizzard's bar, which reads UnitPower every
--     frame - UnitFrame.lua UnitFrameManaBar_OnUpdate - climbs all the time). UNIT_POWER_UPDATE comes about every 2 s,
--     which once looked like ticks: the "ticks" choice (0.99.363) drew that and was taken out in 0.99.404; saved
--     "ticks" becomes "rule" (UnitFrames.lua, splits manaSparkTicksAside/Back), and Mode reads one as "rule" anyway.
--   * The five second rule holds, as low regen rather than none: right after a cast the number climbs about 1 mana a
--     second, then at the full rate (the user, the same day).
--   * Mana is secret on this client (rulebook "...": UnitPower for the player), so nothing here reads or
--     compares a mana value. The signal: UNIT_SPELLCAST_SUCCEEDED("player", castGUID, spellID) and the spell's cost
--     type from C_Spell.GetSpellPowerCost (a secret cost amount counts as a cost).
--   * Blizzard's player frame already draws a spell's cost on the bar while you cast (Mainline PlayerFrame.xml
--     ManaCostPredictionBar, UnitFrame.lua UnitFrameManaCostPredictionBars_Update - the [Family] files Camelot loads),
--     so that part of the idea is the game's own and is not added here.
--   * The bar: PlayerFrame.manabar, else PlayerFrameContent.PlayerFrameContentMain.ManaBarArea.ManaBar (UnitFrames.lua
--     ManaBarOf reads the same). UnitPowerType("player") is plain: a druid in a form shows another power, and the spark
--     hides while it does (the timing goes on).
-- Cost: warriors and rogues get nothing at all. Off: no event, no frame. On: two unit events; the spark moves by an
-- engine Translation animation, so no Lua runs per frame.

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("manaSpark")
local issecretvalue = issecretvalue or function() return false end

local S = {}
ns.ManaSpark = S

local RULE = 5
local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local SPARK = "Interface\\CastingBar\\UI-CastingBar-Spark"

local db
local events
local holder, spark, anim, move
local running -- a sweep runs

local function Mode()
	local mode = db and db.manaSpark
	if mode == "rule" or mode == "ticks" then return "rule" end -- "ticks": the 0.99.363-403 choice, gone
	return "off"
end

local function HasMana()
	local _, class = UnitClass("player")
	class = Plain(class)
	return class ~= "WARRIOR" and class ~= "ROGUE"
end

local function Bar()
	local frame = PlayerFrame
	if not frame then return nil end
	if frame.manabar then return frame.manabar end
	local main = frame.PlayerFrameContent and frame.PlayerFrameContent.PlayerFrameContentMain
	return main and main.ManaBarArea and main.ManaBarArea.ManaBar
end

local function ShowsMana()
	return Plain((UnitPowerType("player"))) == MANA
end

local function Stop()
	running = false
	if anim then anim:Stop() end
	if holder then holder:Hide() end
end

local function Build(bar)
	if holder then return true end
	holder = CreateFrame("Frame", nil, bar)
	holder:SetAllPoints(bar)
	holder:SetFrameLevel(bar:GetFrameLevel() + 3)
	spark = holder:CreateTexture(nil, "OVERLAY")
	spark:SetTexture(SPARK)
	spark:SetBlendMode("ADD")
	anim = spark:CreateAnimationGroup()
	move = anim:CreateAnimation("Translation")
	move:SetSmoothing("NONE")
	anim:SetScript("OnFinished", function() Guard(Stop)() end)
	holder:Hide()
	return true
end

-- One sweep of seconds across the bar.
local function Run(seconds)
	local bar = Bar()
	if not bar or not Build(bar) then return end
	local width, height = Plain(bar:GetWidth(), "number"), Plain(bar:GetHeight(), "number")
	if not width or width <= 0 or not height then return end
	anim:Stop()
	running = true
	spark:ClearAllPoints()
	spark:SetSize(12, math.max(height * 2.2, 10))
	spark:SetPoint("CENTER", holder, "LEFT", 0, 0)
	spark:SetAlpha(1)
	move:SetOffset(width, 0)
	move:SetDuration(seconds)
	holder:SetShown(ShowsMana())
	anim:Play()
end

local function CostsMana(spellID)
	spellID = Plain(spellID, "number")
	if not spellID then return false end
	local costs = Call(C_Spell.GetSpellPowerCost, spellID)
	if type(costs) ~= "table" then return false end
	for _, cost in ipairs(costs) do
		local kind = Plain(cost.type)
		if kind == MANA then
			local amount = cost.cost
			return issecretvalue(amount) or (type(amount) == "number" and amount > 0)
		end
	end
	return false
end

local function OnEvent(_, event, unit, a, b)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if CostsMana(b) then Run(RULE) end
	elseif event == "UNIT_DISPLAYPOWER" then
		if holder then holder:SetShown(running and ShowsMana()) end
	end
end

function S.Refresh(settings)
	db = settings
	if Mode() == "off" or not HasMana() then
		if events then events:UnregisterAllEvents() end
		Stop()
		return
	end
	if not events then
		events = CreateFrame("Frame")
		events:SetScript("OnEvent", Guard(OnEvent))
	end
	events:UnregisterAllEvents()
	events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	events:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
end

-- for the harness and the self-test
S.State = function() return { running = running, holder = holder, spark = spark, events = events } end
S.Run = Run
S.CostsMana = CostsMana
