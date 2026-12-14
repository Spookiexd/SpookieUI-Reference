-- Guide > Pet tooltips: a hunter hovering a beast in the world sees which pet ability ranks it teaches, and which of
-- them are new to the character. The user (2026-10-03): "..."
--
--   [icon] New pet ability!          bright green, only when at least one rank below is not learned yet
--   Teaches your pet:
--     Swipe 2  (new)                 green: no rank of the ability learned yet
--     Bite 4  (higher rank)          gold: a lower rank is learned
--     Bite 3  (known)                grey: learned already (or a higher rank is, "(you have rank N)")
--   " (unconfirmed)" in grey after a beast with one source only that you have not tamed yourself.
--
-- Data: Data/HunterPets.lua (each rank's beasts carry the npc id), plus the beasts Modules/Guide/PetRecorder.lua
-- recorded from your own tames (optional: without that file only the data is used). What you have learned:
-- ns.HunterPetsLearned (Modules/Guide/HunterPets.lua: the game's own answer for the rank's Beast Training spell, your
-- marks, Beast Training's list, the pet's spell book), asked on every showing, so nothing here needs refreshing.
--
-- APIs (references/wow-ui-source-forever): TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, ...)
-- runs addon callbacks fenced off from the secure tooltip path (TooltipDataHandler.lua:181-199); the unit's GUID is
-- the tooltip data's guid (TooltipUtil.GetDisplayedUnit) or UnitGUID of the tooltip's unit. Rulebook: a GUID that is
-- secret is never parsed - that unit gets no lines; the lines are added once (the post-call runs again while the
-- tooltip is up), the same way Modules/Tooltips/Tooltips.lua does it.

local _, ns = ...

local MODULE_ID = "petTooltip"
local db

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("pet tooltip")

local HEADER = "Teaches your pet:"
local NEW_LINE = "|TInterface\\Icons\\Ability_Hunter_BeastTraining:14:14:0:0|t New pet ability!"
-- Bright on the tooltip's dark ground, not the panel's quiet palette: this is meant to be seen at a glance.
local NEW = { 0.30, 1.00, 0.35 }
local HIGHER = { 1.00, 0.82, 0.00 }
local KNOWN = { 0.55, 0.55, 0.55 }
local UNCONFIRMED = "|cff8c8c8c (unconfirmed)|r"

local Plain = ns.Plain

local function IsHunter()
	local _, class = UnitClass("player")
	return Plain(class, "string") == "HUNTER"
end

-- The npc id of a wild creature (Creature-0-server-instance-zone-<npcID>-spawn); nil for players, pets and anything
-- whose GUID the game keeps secret.
local function NpcId(guid)
	guid = Plain(guid, "string")
	if not guid then return end
	local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
	if kind == "Creature" then return tonumber(id) end
end

--------------------------------------------------------------------------------
-- npc id -> the ranks it teaches
--------------------------------------------------------------------------------

local function Beasts(rank)
	if ns.PetRecorder then return ns.PetRecorder.Beasts(rank) end
	return rank.beasts or {}
end

local function Unconfirmed(beast)
	if beast.unconfirmed ~= true then return false end
	return not (ns.PetRecorder and ns.PetRecorder.Seen(beast))
end

-- Rebuilt when the recorder's records change (their count or the newest one), else kept.
local index, indexKey

local function RecordsKey()
	if not ns.PetRecorder then return "data" end
	local records = ns.PetRecorder.Records()
	return #records .. ":" .. tostring(records[#records])
end

local function Index()
	local key = RecordsKey()
	if index and key == indexKey then return index end
	index, indexKey = {}, key
	for _, ability in ipairs(ns.Data and ns.Data.PetAbilities or {}) do
		for _, rank in ipairs(ability.ranks or {}) do
			for _, beast in ipairs(Beasts(rank)) do
				if type(beast.id) == "number" then
					local list = index[beast.id] or {}
					index[beast.id] = list
					local entry
					for _, e in ipairs(list) do if e.rank == rank then entry = e end end
					if not entry then
						entry = { ability = ability, rank = rank, unconfirmed = true }
						list[#list + 1] = entry
					end
					if not Unconfirmed(beast) then entry.unconfirmed = false end
				end
			end
		end
	end
	for _, list in pairs(index) do
		table.sort(list, function(a, b)
			if a.ability.name ~= b.ability.name then return a.ability.name < b.ability.name end
			return a.rank.rank < b.rank.rank
		end)
	end
	return index
end

--------------------------------------------------------------------------------
-- The lines
--------------------------------------------------------------------------------

local function Learned(ability, rank)
	return ns.HunterPetsLearned and ns.HunterPetsLearned(ability.name, rank) == true or false
end

local function HighestLearned(ability)
	local best = 0
	for _, rank in ipairs(ability.ranks or {}) do
		if rank.rank > best and Learned(ability, rank.rank) then best = rank.rank end
	end
	return best
end

-- { text, color } per rank, and whether any of them is new to you.
local function Lines(entries)
	local lines, anyNew = {}, false
	for _, entry in ipairs(entries) do
		local ability, rank = entry.ability, entry.rank.rank
		local text, color = ability.name .. " " .. rank
		if Learned(ability, rank) then
			text, color = text .. "  (known)", KNOWN
		else
			local have = HighestLearned(ability)
			if have > rank then
				text, color = text .. "  (you have rank " .. have .. ")", KNOWN
			elseif have > 0 then
				text, color, anyNew = text .. "  (higher rank)", HIGHER, true
			else
				text, color, anyNew = text .. "  (new)", NEW, true
			end
		end
		if entry.unconfirmed then text = text .. UNCONFIRMED end
		lines[#lines + 1] = { text, color }
	end
	return lines, anyNew
end

local function HasHeader(tooltip)
	for i = 2, tooltip:NumLines() do
		local left = _G["GameTooltipTextLeft" .. i]
		if left and Plain(left:GetText(), "string") == HEADER then return true end
	end
	return false
end

local function TooltipGUID(tooltip, data)
	local guid
	if type(data) == "table" then guid = data.guid end
	if issecretvalue(guid) then return nil end -- no fallback: the game keeps this unit's identity secret
	if type(guid) == "string" then return guid end
	local _, unit = tooltip:GetUnit()
	if issecretvalue(unit) then return nil end -- secret: "mouseover" may be another unit than the one shown (0.80.0)
	unit = Plain(unit, "string")
	if not unit and UnitExists("mouseover") then unit = "mouseover" end
	local guid = unit and UnitGUID(unit)
	if issecretvalue(guid) then return nil end
	return guid
end

-- The lines for a creature by its npc id (a beast's tooltip, and Test mode's stand-in below).
local function AddLines(tooltip, npcId)
	local entries = Index()[npcId]
	if not entries or #entries == 0 or HasHeader(tooltip) then return end
	local lines, anyNew = Lines(entries)
	if anyNew then tooltip:AddLine(NEW_LINE, NEW[1], NEW[2], NEW[3]) end
	tooltip:AddLine(HEADER, 0.86, 0.87, 0.88)
	for _, line in ipairs(lines) do
		local c = line[2]
		tooltip:AddLine("  " .. line[1], c[1], c[2], c[3])
	end
end

local function OnUnit(tooltip, data)
	if tooltip ~= GameTooltip or tooltip:IsForbidden() or not (db and db.enabled) or not IsHunter() then return end
	local npcId = NpcId(TooltipGUID(tooltip, data))
	if npcId then AddLines(tooltip, npcId) end
end

-- Test mode (Hunter pets; menu v3, plan 2026-10-19 Task 13): GameTooltip owned by the page's Test band (Panel.Band),
-- to its right, for a stand-in beast - Ashmane Boar, level 48 (Data/HunterPets.lua, npc 5992) - with the lines this
-- file writes for that creature, as the Beast tooltips switch says (off: the game's lines alone). No unit is asked for:
-- the name and level lines are written as the game's unit tooltip has them. One 2 s ticker shows it again when
-- something hid it (a row's tooltip that owns it meanwhile is left alone); a change of the switch draws it again.
-- Stop hides it while it is still the band's.
local STAND_IN = { npc = 5992, name = "Ashmane Boar", level = 48 }
local tipTicker, tipOwner

local function ShowStandIn()
	if not tipOwner then return end
	GameTooltip:SetOwner(tipOwner, "ANCHOR_RIGHT")
	GameTooltip:SetText(STAND_IN.name, 1, 0.13, 0.13) -- a hostile creature's red, as the game's tooltip names it
	GameTooltip:AddLine(("Level %d Beast"):format(STAND_IN.level), 1, 1, 1)
	if db and db.enabled and IsHunter() then AddLines(GameTooltip, STAND_IN.npc) end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local hooked

local function Refresh(settings)
	db = settings
	if tipTicker and tipOwner and GameTooltip:IsOwned(tipOwner) then ShowStandIn() end -- Test mode's stand-in, redrawn
	if ns.PetRecorder and ns.PetRecorder.Listen then ns.PetRecorder.Listen() end -- it records the beasts shown here too
	if hooked or not db.enabled then return end
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then return end
	hooked = true
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, Guard(OnUnit))
	-- The post-call stays until /reload (OnUnit checks the switch): the tile says "Fully off after /reload" (Features.lua).
	ns.Features.Hooked({ "petTooltips" }, function() return db and db.enabled and true or false end)
end

ns.PetTooltip = { OnUnit = Guard(OnUnit) } -- for the harness

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Pet tooltips",
	classOnly = "HUNTER",
	defaults = { enabled = true },
	-- A fresh install (and the setup's Off): beast tooltips as Blizzard's.
	neutral = { enabled = false },
	OnEnable = Refresh,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].test = {
	Start = function()
		tipOwner = ns.Panel and ns.Panel.Band and ns.Panel.Band("test")
		ShowStandIn()
		if tipTicker then tipTicker:Cancel() end
		local mine
		mine = C_Timer.NewTicker(2, Guard(function()
			if tipTicker ~= mine then return end -- a ticker Stop cancelled draws nothing
			if not GameTooltip:IsShown() then ShowStandIn() end
		end))
		tipTicker = mine
	end,
	Stop = function()
		if tipTicker then tipTicker:Cancel() tipTicker = nil end
		if tipOwner and GameTooltip:IsOwned(tipOwner) then GameTooltip:Hide() end
		tipOwner = nil
	end,
	Shown = function()
		return (tipTicker ~= nil and tipOwner ~= nil and GameTooltip:IsOwned(tipOwner) and GameTooltip:IsShown()) and true or false
	end,
}
ns.PetTooltip.StandIn = STAND_IN -- read only (docs/harness/guidestandins.lua)

ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Beast tooltips", options = {
			{ key = "enabled", label = "Pet abilities in beast tooltips", type = "check", tip = "Hovering a beast shows the pet ability ranks it teaches: green for one you do not have, gold for a higher rank of one you have, grey for one you know." },
		} },
	},
	search = "hunter pet ability teach beast tooltip",
}
