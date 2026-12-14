-- Quality of life > Interface > Names: players by their first name on every frame and plate, never in the tooltip
-- (the user, 2026-10-17: "..."; the new EllesmereUI has it).
--
-- On Forever a character has a surname: UnitName gives it as its second return, and Camelot's NameUtil joins the two
-- for display ("First Last"). In combat the first return can hold both (references/live secrets.txt:
-- UnitName(player) => "First Last", nil). So the first name is the first word of UnitName's first return. A secret name
-- (UnitName is SecretWhenUnitNameIdentityRestricted) is never looked at: Blizzard's whole name stays, as EllesmereUI
-- does (references/thirdparty/EllesmereUI EllesmereUI_UICore.lua ForeverShortName). NPCs keep their names.
--
-- Where: after Blizzard's own name passes, hooksecurefunc on the global functions UnitFrame_Update (you, the target,
-- the focus, their targets, the party: Blizzard_UnitFrame/Mainline/UnitFrame.lua) and CompactUnitFrame_UpdateName
-- (nameplates, raid frames: Shared/CompactUnitFrame.lua). Installed the first time the row is on - a hook stays
-- until /reload, so the bodies check the row; off puts the whole names back on the unit frames and plates there are
-- (raid frames get theirs at Blizzard's next name pass). The tooltip is
-- GameTooltip's own line and is never touched. Friendly plates' copies of the name (Health in the name) read the
-- name after this (Modules/Nameplates/Friendly.lua calls N.Apply first).

local _, ns = ...

local issecret = issecretvalue or function() return false end
local Guard = ns.Guard("player names")

local N = {}
ns.PlayerNames = N

local on, hooked = false, false

-- A player's first name, plain; nil for an NPC, a missing unit, or a name the game keeps secret.
local function FirstName(unit)
	if type(unit) ~= "string" or issecret(unit) then return end
	local okP, player = pcall(UnitIsPlayer, unit)
	if not okP or issecret(player) or not player then return end
	local ok, name = pcall(UnitName, unit)
	if not ok or issecret(name) or type(name) ~= "string" then return end
	return name:match("^%s*(%S+)")
end

local function Writable(region)
	return type(region) == "table" and region.SetText and not region:IsForbidden()
end

local function Shorten(region, unit)
	if not (on and Writable(region)) then return end
	local first = FirstName(unit)
	if first then region:SetText(first) end
end

-- A compact frame (a nameplate, a raid frame) after Blizzard named it.
function N.Apply(frame)
	if on and type(frame) == "table" and not frame:IsForbidden() then Shorten(frame.name, frame.unit) end
end

-- The unit frames Blizzard names with UnitFrame_Update, for the pass when the row changes.
local function UnitFrames()
	local list = {}
	for _, global in ipairs({ "PlayerFrame", "TargetFrame", "FocusFrame", "TargetFrameToT", "FocusFrameToT" }) do
		local frame = rawget(_G, global)
		if type(frame) == "table" then list[#list + 1] = frame end
	end
	-- the party's member frames (Shared/PartyFrame.lua's pool): at most 8, each a frame, seen once
	local pool = type(PartyFrame) == "table" and PartyFrame.PartyMemberFramePool
	if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
		pcall(function()
			local seen = {}
			for frame in pool:EnumerateActive() do
				if type(frame) ~= "table" or seen[frame] or #list >= 13 then break end
				seen[frame] = true
				list[#list + 1] = frame
			end
		end)
	end
	return list
end

-- The whole name again, as Blizzard's own pass writes it (UnitFrame_Update: your own by its first name while the
-- game hides your surname; CompactUnitFrame_UpdateName: GetUnitName).
local function Restore(region, unit, isPlayerFrame)
	if not (Writable(region) and FirstName(unit)) then return end
	local name
	local okU, isYou = pcall(UnitIsUnit, unit, "player")
	if isPlayerFrame and okU and not issecret(isYou) and isYou and RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled()
		and C_PlayerInfo and C_PlayerInfo.ShouldDisplaySurname and not C_PlayerInfo.ShouldDisplaySurname() then
		return
	end
	local ok, full = pcall(GetUnitName, unit, false)
	name = ok and full
	if type(name) == "string" and not issecret(name) then region:SetText(name) end
end

local function Pass()
	for _, frame in ipairs(UnitFrames()) do
		if not frame:IsForbidden() then
			local unit = frame.unit
			if on then Shorten(frame.name, unit) else Restore(frame.name, unit, true) end
		end
	end
	if C_NamePlate and C_NamePlate.GetNamePlates then
		for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
			local frame = plate.UnitFrame
			if type(frame) == "table" and not frame:IsForbidden() then
				if on then N.Apply(frame) else Restore(frame.name, frame.unit, false) end
			end
		end
	end
end

local function Hook()
	if hooked then return end
	hooked = true
	if type(UnitFrame_Update) == "function" then
		hooksecurefunc("UnitFrame_Update", Guard(function(frame)
			if on and type(frame) == "table" and not frame:IsForbidden() then Shorten(frame.name, frame.overrideName or frame.unit) end
		end))
	end
	if type(CompactUnitFrame_UpdateName) == "function" then
		hooksecurefunc("CompactUnitFrame_UpdateName", Guard(N.Apply))
	end
	if ns.Features and ns.Features.Hooked then ns.Features.Hooked({ "playerFirstNames" }, function() return on end) end
end

-- The Interface module's settings changed (Modules/QoL/Interface.lua Refresh).
function N.Refresh(settings)
	local wanted = settings and settings.playerNames == "first" or false
	if wanted then Hook() end
	if wanted == on then return end
	on = wanted
	Guard(Pass)()
end
