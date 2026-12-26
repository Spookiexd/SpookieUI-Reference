-- Combat > Helpers > Judgement of Wisdom (the user 2026-12-22: a tracker of Judgement of Wisdom on my target, from any
-- paladin, to see whether the boss has it). One icon: lit with its time left while the target has the debuff, grey while
-- a boss lacks it.
-- Lua cannot ask a target's auras in combat (rulebook: they raise), so the engine draws the lit icon: an aura slot on
-- "target" filtered by spell id, no "|PLAYER" - whoever judged. The slot draws nothing when the debuff is missing, so
-- the grey icon is ours, UNDER it, and the engine's icon covers it: no Lua ever knows which of the two you see.
-- The slot's container is never hidden while the tracker is on (it draws nothing without the debuff); only the grey icon
-- comes and goes, from plain facts: the target's class of mob, the encounter, a paladin in the group.
-- For every class (any viewer gets the mana). Off = free: nothing is built until it is on; off, no event is heard.
local _, ns = ...

local MODULE_ID = "judgementWisdom"
local Guard = ns.Guard("Judgement of Wisdom")
local issecret = issecretvalue or function() return false end
if ns.QOL_MODULES then ns.QOL_MODULES[MODULE_ID] = true end
if ns.RECORDS then ns.RECORDS.wisdomTrace = true end

local ICON, SIZE = 135960, 36
-- The debuff of each rank and 25757 (a fourth aura of that name in the client's SpellEffect table, build 71427: aura 42
-- as the ranks). The others of the name are the mana gain itself (effect 30), never on the target.
local IDS = { [20186] = true, [20354] = true, [20355] = true, [25757] = true }
local DEFAULT = { 190, 0 }

local db, root, grey, sampleIcon
local testing, moving = false, false
local events = CreateFrame("Frame")

--------------------------------------------------------------------------------
-- The look: one square icon with a thin edge, a clock sweep and the seconds in its middle
--------------------------------------------------------------------------------

local function Dress(parent)
	local r = {}
	r.icon = parent:CreateTexture(nil, "ARTWORK")
	r.icon:SetAllPoints(parent)
	r.icon:SetTexture(ICON)
	r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	r.swipe = CreateFrame("Cooldown", nil, parent, "CooldownFrameTemplate")
	r.swipe:SetAllPoints(parent)
	r.swipe:SetHideCountdownNumbers(true)
	r.swipe:SetReverse(true)
	r.over = CreateFrame("Frame", nil, parent)
	r.over:SetAllPoints(parent)
	r.over:SetFrameLevel(r.swipe:GetFrameLevel() + 1)
	r.edge = ns.Style.Border(r.over, "line", "OVERLAY")
	r.time = r.over:CreateFontString(nil, "OVERLAY")
	r.time:SetFont(ns.Style.GAME_FONT, 16, "OUTLINE")
	r.time:SetPoint("CENTER", 0, 0)
	return r
end

--------------------------------------------------------------------------------
-- The grey icon: a boss without it
--------------------------------------------------------------------------------

local function IsPaladin(unit)
	local _, class = UnitClass(unit)
	return not issecret(class) and class == "PALADIN"
end

local function PaladinNear()
	if IsPaladin("player") then return true end
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do if IsPaladin("raid" .. i) then return true end end
	elseif IsInGroup() then
		for i = 1, 4 do if IsPaladin("party" .. i) then return true end end
	end
	return false
end

-- A boss: a world or raid boss by the game's word (or a skull for its level), and in a dungeon, where bosses are plain
-- elites, an elite while the encounter runs.
local function IsBoss()
	local kind, level = UnitClassification("target"), UnitLevel("target")
	if issecret(kind) or issecret(level) then return false end
	if kind == "worldboss" or level == -1 then return true end
	return kind == "elite" and IsEncounterInProgress and IsEncounterInProgress() == true or false
end

local function WantGrey()
	if db.missing == "never" or not UnitExists("target") then return false end
	local can, dead = UnitCanAttack("player", "target"), UnitIsDead("target")
	if not issecret(can) and not can then return false end
	if not issecret(dead) and dead then return false end
	if db.missing == "boss" and not IsBoss() then return false end
	return PaladinNear()
end

local function Paint()
	if not root then return end
	local sample = testing or moving
	sampleIcon:SetShown(sample)
	grey:SetShown(not sample and WantGrey())
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Place()
	local point = type(db.point) == "table" and db.point or DEFAULT
	local scale = math.max(20, math.min(80, tonumber(db.size) or SIZE)) / SIZE
	root:SetScale(scale)
	root:ClearAllPoints()
	root:SetPoint("CENTER", UIParent, "CENTER", (tonumber(point[1]) or DEFAULT[1]) / scale, (tonumber(point[2]) or DEFAULT[2]) / scale)
end

local function InitButton(button, anchor)
	button:ClearAllPoints()
	button:SetAllPoints(anchor)
	pcall(button.EnableMouse, button, false)
	pcall(button.SetMouseMotionEnabled, button, false)
	pcall(button.SetMouseClickEnabled, button, false)
	local r = Dress(button)
	button:SetIcon(r.icon)
	button:SetDurationCooldown(r.swipe)
	button:SetDurationText(r.time)
end

local function Build()
	if root then return end
	root = CreateFrame("Frame", "SpookieUIJudgementWisdom", UIParent)
	root:SetSize(SIZE, SIZE)
	root:SetFrameStrata("MEDIUM")
	root:EnableMouse(false)

	grey = CreateFrame("Frame", nil, root)
	root.grey = grey
	grey:SetAllPoints(root)
	local g = Dress(grey)
	g.icon:SetDesaturated(true)
	g.icon:SetVertexColor(0.6, 0.6, 0.6)
	grey:Hide()

	-- the engine's slot, over the grey icon. What the client said is kept for the F7 report.
	local trace = {}
	db.wisdomTrace = trace
	local ok, err = pcall(function()
		local container = CreateFrame("AuraContainer", nil, root, "CustomAuraContainerTemplate")
		root.container = container
		container:SetSize(1, 1)
		container:SetPoint("CENTER", root, "CENTER", 0, 0)
		container:SetFrameLevel(root:GetFrameLevel() + 10)
		pcall(container.SetEditModePreviewEnabled, container, false)
		local anchor = CreateFrame("Frame", nil, container)
		anchor:SetSize(SIZE, SIZE)
		anchor:SetPoint("CENTER", root, "CENTER", 0, 0)
		container:AddAuraSlot("wisdom", "HARMFUL", {
			candidateFilters = { includeSpellIDs = IDS },
			initializeFrame = Guard(function(button)
				local good, why = pcall(InitButton, button, anchor)
				if not good then trace.button = tostring(why):sub(1, 120) end
			end),
		})
		container:SetUnit("target")
		container:Show()
	end)
	trace.slot = ok and "ok" or tostring(err):sub(1, 120)

	sampleIcon = CreateFrame("Frame", nil, root)
	sampleIcon:SetAllPoints(root)
	sampleIcon:SetFrameLevel(root:GetFrameLevel() + 20)
	local s = Dress(sampleIcon)
	s.time:SetText("8")
	sampleIcon:SetScript("OnShow", function() s.swipe:SetCooldown(GetTime() - 2, 10) end)
	sampleIcon:Hide()
end

events:SetScript("OnEvent", Guard(function(_, event)
	-- (the container does not follow a new target by itself: UnitFrames/Auras.lua does the same)
	if event == "PLAYER_TARGET_CHANGED" and root.container then pcall(root.container.UpdateAllAuras, root.container) end
	Paint()
end))

local function Refresh(settings)
	db = settings
	local on = settings.enabled ~= false
	events:UnregisterAllEvents()
	if on then
		Build()
		Place()
		for _, event in ipairs({ "PLAYER_TARGET_CHANGED", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "ENCOUNTER_START", "ENCOUNTER_END" }) do events:RegisterEvent(event) end
		events:RegisterUnitEvent("UNIT_FLAGS", "target") -- its death
	end
	if not root then return end
	if root.container then pcall(root.container.SetEnabled, root.container, on) end
	root:SetShown(on)
	if on then Paint() end
end

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Judgement of Wisdom",
	-- on for the user, off for friends until they turn it on (the user, 2026-12-23): Private/Mine.lua
	defaults = { enabled = ns.MINE == true, missing = "boss", size = SIZE, point = { DEFAULT[1], DEFAULT[2] } },
	neutral = { enabled = false },
	qolDefaults = { enabled = ns.MINE == true },
	Active = function(settings) return settings.enabled ~= false end,
	secure = true, -- the engine's aura slot is made in Start: never in combat
	Start = function(settings) db = settings Build() end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	search = "judgement of wisdom paladin mana debuff target boss tracker",
	sections = {
		{ title = "Judgement of Wisdom", rows = { { "enabled" }, { "missing" }, { "size" } }, options = {
			{ key = "enabled", label = "On your target", type = "check",
				tip = "An icon with the seconds left while your target has Judgement of Wisdom, from any paladin." },
			{ key = "missing", label = "Gray when missing", type = "choice", dependsOn = "enabled",
				choices = { { value = "boss", label = "Bosses" }, { value = "all", label = "All enemies" }, { value = "never", label = "Never" } },
				tip = "A gray icon while the target lacks it. Only with a paladin in your group." },
			{ key = "size", label = "Size", type = "slider", min = 20, max = 80, step = 2, dependsOn = "enabled" },
		} },
	},
}

ns.modules[MODULE_ID].test = {
	Start = function() testing = true Paint() end,
	Stop = function() testing = false Paint() end,
	Shown = function() return testing and sampleIcon ~= nil and sampleIcon:IsVisible() end,
}

ns.MoveMode.Register(MODULE_ID, {
	label = "Judgement of Wisdom", module = MODULE_ID, keys = { "point" }, default = DEFAULT,
	quick = { "missing", { key = "size", label = "Size" } }, size = "size",
	enabled = function() return db ~= nil and db.enabled ~= false end,
	frame = function()
		if root then root:SetMovable(true) root:SetClampedToScreen(true) end
		return root
	end,
	sample = function(on) moving = on and true or false Paint() end,
	save = function()
		local x, y = root:GetCenter()
		local cx, cy = UIParent:GetCenter()
		if not (x and y and cx and cy) or issecret(x) then return end
		local scale = root:GetScale() or 1
		db.point = { math.floor(x * scale - cx + 0.5), math.floor(y * scale - cy + 0.5) }
		Place()
	end,
})
