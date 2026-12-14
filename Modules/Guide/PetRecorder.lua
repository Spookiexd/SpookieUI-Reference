-- Guide > Hunter pets: the pet recorder. Learns which beasts teach which pet ability ranks from what the player
-- tames: when Tame Beast ends in a new pet, the beast's NPC ID, name, level and place (taken from the target when the
-- cast began) are kept together with the spells the new pet knows. The Hunter pets page lists a recorded beast under
-- every rank it taught (marked "Seen by you"), and /spookie petlog prints the records so they can be added to
-- Data/HunterPets.lua for good. Many Forever ranks have no known beast yet; this is how they get one.
-- (Until 0.99.84 it also sampled the pet's damage for /spookie petdmg: the family modifiers it checked are confirmed
-- on Forever - Data/HunterPets.lua PetFamilyDamage - so the sampler went, with its saved list.)
--
-- Removing it (should the data ever be complete) takes more than this file and its toc line: the Hunter pets page
-- and the pet tooltip only act `if ns.PetRecorder then`, but docs/harness/dungeonidle.lua expects it to be there and
-- listening, and docs/harness/run.lua has the phase "pet recorder" (audit 2026-11-11: the old two-step note was
-- no longer true).
--
-- APIs (checked in references/wow-ui-source-forever and references/live/idle): UNIT_SPELLCAST_SENT / _START /
-- _CHANNEL_START / _SUCCEEDED on "player" (Tame Beast = 1515, WhatsTraining's Forever hunter data), UNIT_PET,
-- UnitGUID / UnitName / UnitLevel / UnitCreatureFamily, C_SpellBook.HasPetSpells + GetSpellBookItemInfo on
-- Enum.SpellBookSpellBank.Pet (what Blizzard's own spell book does, Blizzard_SpellBookCategory.lua), C_Map.
-- Beast Lore is not read: nothing in the client's API documentation exposes what it shows.
--
-- Rulebook: no value is compared before issecretvalue says it is plain; nothing Blizzard owns is written to (the
-- slash command wraps SpookieUI's own /spookie handler); every read is pcall'd and may come back empty.

local _, ns = ...

local MODULE_ID = "hunterPets" -- the records are kept in this module's saved table
local TAME_BEAST = 1515
local CAPTURE_SECONDS = 60 -- from the start of the cast to the new pet (the cast is a channel of about 20 s)
local READ_SECONDS = 20 -- how long the new pet's spell book is watched for its spells
local MAX_RECORDS = 300

local Guard = ns.Guard("pet recorder")

ns.RECORDS.petRecords = true -- a record the addon gathers, not a setting: Reset and the setup leave it alone
-- 0.99.85: the pet damage sampler is gone (the header); the list it kept (petDamage, up to 100 pets) goes with it.
ns.Migrations.Split({ id = "petDamageRetired", ver = "0.99.85", module = MODULE_ID, reset = { "petDamage" } })

local Recorder = {}
ns.PetRecorder = Recorder

local Plain, Call = ns.Plain, ns.Call

local function Round(value, digits)
	local scale = 10 ^ (digits or 0)
	return math.floor(value * scale + 0.5) / scale
end

local function DB()
	if type(SpookieUIDB) ~= "table" or type(SpookieUIDB.modules) ~= "table" then return end
	return SpookieUIDB.modules[MODULE_ID]
end

local function Records()
	local db = DB()
	if not db then return {} end
	if type(db.petRecords) ~= "table" then db.petRecords = {} end
	return db.petRecords
end

-- The NPC ID inside a creature's or a pet's GUID: Creature-0-server-instance-zone-<npcID>-spawn.
local function NpcId(guid)
	guid = Plain(guid, "string")
	if not guid then return end
	local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
	if kind == "Creature" or kind == "Pet" or kind == "Vehicle" then return tonumber(id) end
end

--------------------------------------------------------------------------------
-- The data's ranks by spell
--------------------------------------------------------------------------------

local bySpell, byName -- spellId or teachId -> { ability, rank }; "Bite:2" -> { ability, rank }

local function Index()
	if bySpell then return bySpell, byName end
	bySpell, byName = {}, {}
	for _, ability in ipairs(ns.Data and ns.Data.PetAbilities or {}) do
		for _, rank in ipairs(ability.ranks or {}) do
			local entry = { ability = ability, rank = rank }
			if type(rank.spellId) == "number" then bySpell[rank.spellId] = entry end
			if type(rank.teachId) == "number" and not bySpell[rank.teachId] then bySpell[rank.teachId] = entry end
			byName[ability.name .. ":" .. rank.rank] = entry
		end
	end
	return bySpell, byName
end

--------------------------------------------------------------------------------
-- Reading the game
--------------------------------------------------------------------------------

-- Where the player stands: the map and its name, the map position (0-100) and the world position the data uses
-- ({ continent, north, west }, through the arrow's own conversion). A tame is cast from up to 30 yards away.
local function Where()
	local where = {}
	local mapId = C_Map and Plain(Call(C_Map.GetBestMapForUnit, "player"), "number")
	if mapId then
		where.mapId = mapId
		local info = Call(C_Map.GetMapInfo, mapId)
		if type(info) == "table" then where.zone = Plain(info.name, "string") end
		local position = Call(C_Map.GetPlayerMapPosition, mapId, "player")
		if type(position) == "table" and position.GetXY then
			local x, y = Call(position.GetXY, position)
			x, y = Plain(x, "number"), Plain(y, "number")
			if x and y and (x ~= 0 or y ~= 0) then where.x, where.y = Round(x * 100, 1), Round(y * 100, 1) end
		end
	end
	where.zone = where.zone or Plain(Call(GetRealZoneText), "string") or "Unknown"
	if ns.Nav and ns.Nav.PlayerWorldPosition then
		local c, wx, wy = Call(ns.Nav.PlayerWorldPosition)
		c, wx, wy = Plain(c, "number"), Plain(wx, "number"), Plain(wy, "number")
		if c and wx and wy then where.c, where.wx, where.wy = c, Round(wx), Round(wy) end
	end
	if Plain(Call(IsInInstance), "boolean") then where.inside = true end
	return where
end

-- The spells the current pet knows: spell IDs as the spell book gives them, and "Ability:rank" for every one whose
-- name and rank match the data (in case the client gives another spell ID than the data has).
local function PetSpells()
	local ids, ranks = {}, {}
	if not (C_SpellBook and C_SpellBook.HasPetSpells and C_SpellBook.GetSpellBookItemInfo and Enum.SpellBookSpellBank) then return ids, ranks end
	local count = Plain(Call(C_SpellBook.HasPetSpells), "number")
	if not count then return ids, ranks end
	local _, names = Index()
	for index = 1, math.min(count, 100) do
		local info = Call(C_SpellBook.GetSpellBookItemInfo, index, Enum.SpellBookSpellBank.Pet)
		if type(info) == "table" then
			local id = Plain(info.spellID, "number")
			if id then ids[#ids + 1] = id end
			local name, sub = Plain(info.name, "string"), Plain(info.subName, "string")
			if name then
				local key = name .. ":" .. (sub and tonumber(sub:match("(%d+)")) or 1)
				if names[key] then ranks[#ranks + 1] = key end
			end
		end
	end
	return ids, ranks
end

--------------------------------------------------------------------------------
-- Recording
--------------------------------------------------------------------------------

local version = 0 -- goes up whenever the records change; the merged lists below are rebuilt then
local capture -- the beast being tamed: { npcId, name, level, family, where, at }
local pending -- { record, untilTime, told } while the new pet's spells are read

local function Changed()
	version = version + 1
	if Recorder.onChange then Call(Recorder.onChange) end
end

-- Records while the Hunter pet guide or the beast tooltips are on: both show what was recorded (plan 2026-10-12 Task 27).
local function Enabled()
	local db = DB()
	local tips = type(SpookieUIDB) == "table" and type(SpookieUIDB.modules) == "table" and SpookieUIDB.modules.petTooltip
	return (db and db.enabled ~= false or type(tips) == "table" and tips.enabled ~= false) and true or false
end

local function IsTameSpell(spellID)
	spellID = Plain(spellID, "number")
	return spellID == TAME_BEAST
end

local function CaptureTarget()
	local npcId = NpcId(UnitGUID("target"))
	if not npcId then return end -- no target, a player, or a secret GUID: the capture from before stays
	local level = Plain(UnitLevel("target"), "number")
	capture = {
		npcId = npcId,
		name = Plain(UnitName("target"), "string"),
		level = level and level > 0 and level or nil,
		family = Plain(Call(UnitCreatureFamily, "target"), "string"),
		where = Where(),
		at = GetTime(),
	}
end

local function Contains(list, value)
	for _, v in ipairs(list) do if v == value then return true end end
	return false
end

local function RankText(id, key)
	local spells, names = Index()
	local entry = (id and spells[id]) or (key and names[key])
	if entry then return ("%s %d"):format(entry.ability.name, entry.rank.rank) end
	local name = id and C_Spell and Plain(Call(C_Spell.GetSpellName, id), "string")
	return name or "?"
end

-- The ranks a record's spells teach, each once: "Bite 1, Claw 2".
local function RecordRanks(record)
	local spells, names = Index()
	local seen, out = {}, {}
	local function Add(entry)
		if entry and not seen[entry.rank] then
			seen[entry.rank] = true
			out[#out + 1] = entry
		end
	end
	for _, id in ipairs(record.abilities or {}) do Add(spells[id]) end
	for _, key in ipairs(record.ranks or {}) do Add(names[key]) end
	return out
end

-- The pet out now is the one that was tamed (same NPC ID in its GUID, or the beast's name).
local function IsTamedPet(npcId, name)
	local petId = NpcId(UnitGUID("pet"))
	local petName = Plain(UnitName("pet"), "string")
	return petId == npcId or (petName ~= nil and petName == name)
end

local function ReadPending()
	if not pending then return end
	local record = pending.record
	-- Another pet (Call Pet, a stable swap) or none: its spells are not the tamed beast's.
	if not IsTamedPet(record.npcId, record.name) then pending = nil return end
	local ids, ranks = PetSpells()
	local added = false
	record.abilities, record.ranks = record.abilities or {}, record.ranks or {}
	for _, id in ipairs(ids) do
		if not Contains(record.abilities, id) then record.abilities[#record.abilities + 1] = id added = true end
	end
	for _, key in ipairs(ranks) do
		if not Contains(record.ranks, key) then record.ranks[#record.ranks + 1] = key added = true end
	end
	if added then Changed() end
	local taught = RecordRanks(record)
	if #taught > 0 and not pending.told then
		pending.told = true
		local parts = {}
		for _, entry in ipairs(taught) do parts[#parts + 1] = ("%s %d"):format(entry.ability.name, entry.rank.rank) end
		ns.Print(("pet log: %s (level %s) teaches %s. /spookie petlog lists every record."):format(record.name or "?", tostring(record.level or "?"), table.concat(parts, ", ")))
	end
	if GetTime() > pending.untilTime then
		if not pending.told then
			ns.Print(("pet log: %s recorded, but no ability of the guide was found in its spell book."):format(record.name or "?"))
		end
		pending = nil
	end
end

-- The same beast tamed again at the same place updates its record instead of adding one.
local function FindRecord(list, fresh)
	for _, record in ipairs(list) do
		if record.npcId == fresh.npcId and record.mapId == fresh.mapId then
			local near = not (record.wx and fresh.wx) or (math.abs(record.wx - fresh.wx) < 40 and math.abs(record.wy - fresh.wy) < 40)
			if near then return record end
		end
	end
end

local function OnNewPet()
	if not capture or GetTime() - capture.at > CAPTURE_SECONDS then return end
	-- The new pet is the tamed beast: its GUID carries the same NPC ID, or (if the client builds pet GUIDs otherwise)
	-- it still carries the beast's name. Anything else (Call Pet, a dismissal) is not a tame.
	if not IsTamedPet(capture.npcId, capture.name) then return end
	local petName = Plain(UnitName("pet"), "string")
	local where = capture.where
	local fresh = {
		npcId = capture.npcId, name = capture.name or petName, level = capture.level,
		family = capture.family or Plain(Call(UnitCreatureFamily, "pet"), "string"),
		zone = where.zone, mapId = where.mapId, x = where.x, y = where.y, c = where.c, wx = where.wx, wy = where.wy,
		inside = where.inside, abilities = {}, ranks = {}, when = Call(GetServerTime),
	}
	capture = nil
	local list = Records()
	local record = FindRecord(list, fresh)
	if record then
		record.level, record.when = fresh.level or record.level, fresh.when
		record.family = record.family or fresh.family
	else
		record = fresh
		list[#list + 1] = record
		while #list > MAX_RECORDS do table.remove(list, 1) end
	end
	pending = { record = record, untilTime = GetTime() + READ_SECONDS }
	Changed()
	ReadPending()
	for _, delay in ipairs({ 1, 3, 8, READ_SECONDS + 1 }) do
		C_Timer.After(delay, Guard(ReadPending))
	end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")

-- The events, for hunters only, while Enabled(): the Hunter pets and Pet tooltips modules' refreshes call this (both
-- run at login and at every change of their switch; plan 2026-10-12 Task 27).
local PLAYER_EVENTS = { "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_PET" }
local OTHER_EVENTS = { "PET_BAR_UPDATE", "SPELLS_CHANGED", "PLAYER_REGEN_ENABLED" }
local listening = false
function Recorder.Listen()
	local _, class = UnitClass("player")
	local on = class == "HUNTER" and Enabled()
	if on == listening then return end
	listening = on
	if not on then events:UnregisterAllEvents() return end
	for _, name in ipairs(PLAYER_EVENTS) do
		if C_EventUtils.IsEventValid(name) then events:RegisterUnitEvent(name, "player") end
	end
	for _, name in ipairs(OTHER_EVENTS) do
		if C_EventUtils.IsEventValid(name) then events:RegisterEvent(name) end
	end
end
function Recorder.Listening() return listening end

events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, unit, ...)
	if not Enabled() then return end
	if event == "UNIT_SPELLCAST_SENT" then
		local _, _, spellID = ...
		if IsTameSpell(spellID) then CaptureTarget() end
	elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then
		local _, spellID = ...
		if IsTameSpell(spellID) then CaptureTarget() end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local _, spellID = ...
		if IsTameSpell(spellID) and not (capture and GetTime() - capture.at < CAPTURE_SECONDS) then CaptureTarget() end
	elseif event == "UNIT_PET" then
		OnNewPet()
		ReadPending()
	else -- PET_BAR_UPDATE, SPELLS_CHANGED, PLAYER_REGEN_ENABLED: the new pet's spells may be in now
		ReadPending()
	end
end)))

--------------------------------------------------------------------------------
-- For the Hunter pets page: the data's beasts with the recorded ones merged in
--------------------------------------------------------------------------------

local merged = { version = -1 } -- rank -> list; seenData[beast] = true for a data beast the player tamed
local seenData = setmetatable({}, { __mode = "k" })

local function Level(low, high)
	if not low then return "?" end
	if high and high ~= low then return low .. "-" .. high end
	return tostring(low)
end

local function Rebuild()
	merged = { version = version }
	seenData = setmetatable({}, { __mode = "k" })
	local recorded = {} -- rank -> npcId -> beast
	for _, record in ipairs(Records()) do
		if type(record) == "table" and type(record.npcId) == "number" then
			for _, entry in ipairs(RecordRanks(record)) do
				local byNpc = recorded[entry.rank] or {}
				recorded[entry.rank] = byNpc
				local beast = byNpc[record.npcId]
				if not beast then
					beast = { name = record.name or ("NPC " .. record.npcId), id = record.npcId, family = record.family or "Beast",
						zone = record.zone or "Unknown", recorded = true }
					byNpc[record.npcId] = beast
				end
				if record.level then
					beast.low = math.min(beast.low or record.level, record.level)
					beast.high = math.max(beast.high or record.level, record.level)
				end
				beast.level = Level(beast.low, beast.high)
				if record.inside then beast.inside = true end
				if record.c and record.wx and record.wy then
					beast.spots = beast.spots or {}
					if #beast.spots < 30 then beast.spots[#beast.spots + 1] = { record.c, record.wx, record.wy } end
				end
			end
		end
	end
	for rank, byNpc in pairs(recorded) do
		local list = {}
		local inData = {}
		for _, beast in ipairs(rank.beasts or {}) do
			list[#list + 1] = beast
			if beast.id and byNpc[beast.id] then
				seenData[beast] = true
				inData[beast.id] = true
			end
		end
		local extra = {}
		for npcId, beast in pairs(byNpc) do
			if not inData[npcId] then extra[#extra + 1] = beast end
		end
		table.sort(extra, function(a, b) return a.id < b.id end)
		for _, beast in ipairs(extra) do list[#list + 1] = beast end
		merged[rank] = list
	end
end

-- The beasts that teach a rank: the data's, then the recorded ones the data does not have.
function Recorder.Beasts(rank)
	if merged.version ~= version then Rebuild() end
	return merged[rank] or rank.beasts or {}
end

-- True for a beast the player has tamed for this rank (a data beast or a recorded one).
function Recorder.Seen(beast)
	if merged.version ~= version then Rebuild() end
	return beast.recorded == true or seenData[beast] == true
end

function Recorder.Records() return Records() end

--------------------------------------------------------------------------------
-- /spookie petlog, /spookie petlog clear
--------------------------------------------------------------------------------

local function PrintLog(arg)
	local list = Records()
	if arg == "clear" then
		local count = #list
		for index = #list, 1, -1 do list[index] = nil end
		pending = nil
		Changed()
		ns.Print(("pet log cleared (%d record%s)."):format(count, count == 1 and "" or "s"))
		return
	end
	if #list == 0 then
		ns.Print("pet log: nothing recorded yet. Every beast you tame is logged here with the abilities it knew.")
		return
	end
	ns.Print(("pet log: %d tamed beast%s - send these lines to have them added to the guide:"):format(#list, #list == 1 and "" or "s"))
	for index, record in ipairs(list) do
		local spells = {}
		local _, names = Index()
		for _, id in ipairs(record.abilities or {}) do spells[#spells + 1] = ("%s [%d]"):format(RankText(id), id) end
		for _, key in ipairs(record.ranks or {}) do
			local entry = names[key]
			if entry and not Contains(record.abilities or {}, entry.rank.spellId) then spells[#spells + 1] = RankText(nil, key) .. " [by name]" end
		end
		local place = record.x and (" %.1f %.1f"):format(record.x, record.y) or ""
		local world = record.wx and (" world %d %d %d"):format(record.c, record.wx, record.wy) or ""
		local when = record.when and Call(date, "%Y-%m-%d %H:%M", record.when) or "?"
		ns.Print(("#%d %s, npc %d, level %s, %s, %s (map %s%s)%s%s - %s - %s"):format(index, record.name or "?", record.npcId or 0,
			tostring(record.level or "?"), record.family or "?", record.zone or "?", tostring(record.mapId or "?"), place, world,
			record.inside and " inside" or "", #spells > 0 and table.concat(spells, ", ") or "no spells read", when))
	end
end

-- /spookie petlog [clear].
local function FirstWord(rest) return rest:lower():match("^(%S*)") end
ns.Slash.Register("petlog", function(rest) Guard(PrintLog)(FirstWord(rest)) end, "what the pet recorder wrote down (clear empties it)", "[clear]")
