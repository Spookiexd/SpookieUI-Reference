-- Quieter gunshots (the user 2026-12-21): a hunter whose ranged weapon shows as a gun - the gun itself, or any weapon
-- transmogged to one - hears the sounds in Media/Sounds/GunSilencer instead of the game's gunfire and reload.
--
-- How (Forever has no sound file replacement): the game's own gun files are muted with MuteSoundFile, and ours are played
-- with PlaySoundFile when one of the player's shots goes off.
--   * the game's files: wago.tools listfile, sound/item/weapons/gun/ and sound/item/weapons/gunfire01.ogg (2026-12-21).
--     A mute is global: other players' and NPCs' guns are quiet too while it holds (said in the option's tip).
--   * a shot: UNIT_SPELLCAST_SUCCEEDED for the player with a spell that needs a gun (SpellEquippedItems, subclass Guns, of
--     the hunter's skill lines; Auto Shot fires it for every shot, as GcdTracker.lua reads it). Our reload follows
--     RELOAD_AFTER s later: when the game plays its own reload is not known - the trace says what was played.
--   * the gun shown: the ranged slot's transmog (C_Transmog.GetSlotVisualInfo through Blizzard's TransmogUtil, the applied
--     source's item), else the item in the slot. A gun shown as a bow plays the bow's sounds: nothing muted, nothing played.
--   * off, another class, no gun shown: every file is the game's again. The muted files are kept in SpookieUIDB.gunMuted
--     while muted, so a login after a crash gives them back.
-- Off = free: no event is registered while the option is off or the player is not a hunter.
-- Not heard live yet (0.99.588): read SpookieUIDB.gunTrace (the last 20 shots: spell, what the slot showed, played).

local _, ns = ...

local G = {}
ns.GunSilencer = G

local Guard = ns.Guard("gun silencer")
local Plain = ns.Plain
local issecretvalue = issecretvalue or function() return false end

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\Sounds\\GunSilencer\\"
G.FIRE = { MEDIA .. "GunFire01.ogg", MEDIA .. "GunFire02.ogg", MEDIA .. "GunFire03.ogg" }
G.LOAD = { MEDIA .. "GunLoad01.ogg", MEDIA .. "GunLoad02.ogg", MEDIA .. "GunLoad03.ogg" }
-- the game's gun files (gunfire01-03 and the old weapons/gunfire01; gunload01-03)
G.GAME_FILES = { 567617, 567718, 567721, 567722, 567719, 567720, 567723 }
G.RELOAD_AFTER = 0.4
G.CHANNEL = "SFX"

-- The hunter's spells that need a gun (SpellEquippedItems, build 1.60.1.71427; Multi-Shot's later ranks by hand: the
-- table names its first rank only). Ranged Weapon Specialization is a passive and never cast.
local SHOTS = {}
for _, id in ipairs({ 75, 3034, 14279, 14280, 1978, 13549, 13550, 13551, 13552, 13553, 13554, 13555, 25295, 1510, 14294,
	14295, 3043, 3044, 14281, 14282, 14283, 14284, 14285, 14286, 14287, 2643, 14288, 14289, 14290, 3674, 14296, 5116, 14274,
	15629, 15630, 15631, 15632, 20736, 19801, 19434, 20900, 20901, 20902, 20903, 20904, 19503, 409433, 1310687, 1310785,
	1310786 }) do SHOTS[id] = true end
G.SHOTS = SHOTS

local CLASS_WEAPON, SUBCLASS_GUN = 2, 3
local RANGED_SLOT = 18

local db
local on = false     -- the option on and the player a hunter
local muted = false  -- our mutes hold now
local events = CreateFrame("Frame")
local lastFire, lastLoad = 0, 0

local function Saved(create)
	if type(SpookieUIDB) ~= "table" then return nil end
	if create and type(SpookieUIDB.gunMuted) ~= "table" then SpookieUIDB.gunMuted = {} end
	return SpookieUIDB.gunMuted
end

local function Trace(entry)
	if type(SpookieUIDB) ~= "table" then return end
	local t = SpookieUIDB.gunTrace
	if type(t) ~= "table" then t = {} SpookieUIDB.gunTrace = t end
	entry.t = time()
	t[#t + 1] = entry
	while #t > 20 do table.remove(t, 1) end
end

local function IsGun(itemID)
	if type(itemID) ~= "number" or issecretvalue(itemID) or itemID <= 0 then return nil end
	local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemID)
	if not ok or classID == nil then return nil end
	return classID == CLASS_WEAPON and subclassID == SUBCLASS_GUN
end

-- The ranged slot's transmog location: Blizzard's own (TRANSMOG_SLOTS, filled when Blizzard_TransmogShared loads - and
-- the ranged slot only when C_PaperDollInfo.IsRangedSlotShown() said yes then), else made the way Blizzard makes it
-- (report 20261221-051427: a bow transmogged to a gun read as the bow, Blizzard's list had no ranged slot).
local function RangedLocation()
	local util = rawget(_G, "TransmogUtil")
	local appearance = Enum and Enum.TransmogType and Enum.TransmogType.Appearance or 0
	if not util then return nil, "no TransmogUtil" end
	local ok, loc = pcall(util.GetTransmogLocation, "RANGEDSLOT", appearance, false)
	if ok and type(loc) == "table" then return loc, "list" end
	ok, loc = pcall(util.CreateTransmogLocation, RANGED_SLOT, appearance, false)
	if ok and type(loc) == "table" then return loc, "made" end
	return nil, "no location: " .. tostring(loc)
end

-- What the ranged slot shows: true (a gun), false (another weapon, or hidden), nil (nothing there); how it was read; and
-- every value read on the way (for /spookie gun).
function G.GunShown()
	local seen = {}
	local equipped = GetInventoryItemID and GetInventoryItemID("player", RANGED_SLOT)
	seen.item = equipped
	if type(equipped) ~= "number" or issecretvalue(equipped) then return nil, "empty", seen end
	local loc, how = RangedLocation()
	seen.location = how
	if loc and C_Transmog and C_Transmog.GetSlotVisualInfo then
		local ok, info = pcall(C_Transmog.GetSlotVisualInfo, loc)
		seen.visual = ok and type(info) == "table" and "yes" or ("no: " .. tostring(info))
		if ok and type(info) == "table" then
			seen.applied, seen.base, seen.subclass, seen.hide = info.appliedSourceID, info.baseSourceID, info.itemSubclass, info.isHideVisual
			if Plain(info.isHideVisual, "boolean") then return false, "hidden", seen end
			local source = Plain(info.appliedSourceID, "number")
			if source and source > 0 then
				if C_TransmogCollection and C_TransmogCollection.GetSourceInfo then
					local okS, src = pcall(C_TransmogCollection.GetSourceInfo, source)
					local item = okS and type(src) == "table" and Plain(src.itemID, "number") or nil
					seen.sourceItem = item
					local gun = IsGun(item)
					if gun ~= nil then return gun, "transmog " .. tostring(item), seen end
				end
				-- (the source named no item we can read: the slot's own subclass of what it shows)
				local sub = Plain(info.itemSubclass, "number")
				if sub then return sub == SUBCLASS_GUN, "transmog subclass " .. sub, seen end
			end
		end
	end
	local gun = IsGun(equipped)
	return gun, "item " .. tostring(equipped), seen
end

local function SetMuted(want)
	if want == muted then return end
	muted = want
	local saved = Saved(want)
	for _, file in ipairs(G.GAME_FILES) do
		if want then
			if MuteSoundFile then pcall(MuteSoundFile, file) end
			if saved then saved[file] = true end
		else
			if UnmuteSoundFile then pcall(UnmuteSoundFile, file) end
			if saved then saved[file] = nil end
		end
	end
end

local function Check()
	local gun = on and G.GunShown()
	SetMuted(on and gun == true)
end

local function Play(list, channel)
	local file = list[math.random(#list)]
	local ok, willPlay = pcall(PlaySoundFile, file, channel or G.CHANNEL)
	return ok and willPlay and true or false, file
end

local function Shot(spell)
	local gun, how, seen = G.GunShown()
	local where = seen and seen.location
	if gun ~= true then
		SetMuted(false)
		Trace({ spell = spell, shown = how, location = where, applied = seen and seen.applied, played = false })
		return
	end
	SetMuted(true)
	local now = GetTime()
	-- (one shot, one sound: a spell and its Auto Shot in the same instant would play twice)
	if now - lastFire < 0.1 then return end
	lastFire = now
	local played, file = Play(G.FIRE)
	Trace({ spell = spell, shown = how, location = where, played = played, file = file:match("[^\\]+$") })
	C_Timer.After(G.RELOAD_AFTER, Guard(function()
		if not muted or GetTime() - lastLoad < G.RELOAD_AFTER then return end
		lastLoad = GetTime()
		Play(G.LOAD)
	end))
end

events:SetScript("OnEvent", Guard(function(_, event, unit, _, spell)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		spell = Plain(spell, "number")
		if spell and SHOTS[spell] then Shot(spell) end
	else
		Check()
	end
end))

local EVENTS = { "PLAYER_EQUIPMENT_CHANGED", "TRANSMOGRIFY_SUCCESS", "TRANSMOGRIFY_UPDATE", "PLAYER_ENTERING_WORLD" }

-- QoL.lua's Refresh: the option and the class.
function G.Apply(settings, isHunter)
	db = settings
	on = (db and db.gunSilencer and isHunter) and true or false
	events:UnregisterAllEvents()
	if on then
		events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		for _, event in ipairs(EVENTS) do
			if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
	-- a mute left over (a crash, a /reload while it held): given back unless it should hold now
	local saved = Saved(false)
	if saved and next(saved) then muted = true end
	if saved and not on then
		for file in pairs(saved) do if UnmuteSoundFile then pcall(UnmuteSoundFile, file) end end
		SpookieUIDB.gunMuted = nil
		muted = false
	end
	Check()
end

-- The option's preview: one shot and its reload, whatever the slot shows.
function G.Preview()
	Play(G.FIRE)
	C_Timer.After(G.RELOAD_AFTER, function() Play(G.LOAD) end)
end

-- /spookie gun: what the slot shows and why, then one shot and its reload (the report asks for it when nothing is heard).
function G.Diagnose()
	local gun, how, seen = G.GunShown()
	local parts = {}
	for _, k in ipairs({ "item", "location", "visual", "applied", "base", "subclass", "hide", "sourceItem" }) do
		if seen[k] ~= nil then parts[#parts + 1] = k .. "=" .. tostring(seen[k]) end
	end
	ns.Print(("Gun sound: %s (%s). Option %s, hunter %s, game's gun sounds %s."):format(gun == true and "a gun is shown" or "no gun shown",
		how, db and db.gunSilencer and "on" or "off", select(2, UnitClass("player")) == "HUNTER" and "yes" or "no", muted and "muted" or "not muted"))
	ns.Print("Read: " .. table.concat(parts, ", "))
	local played = Play(G.FIRE)
	ns.Print(played and "Playing a test shot now." or "The test shot could not play.")
	C_Timer.After(G.RELOAD_AFTER, function() Play(G.LOAD) end)
	Trace({ spell = 0, shown = how, played = played, seen = parts })
end

function G.Muted() return muted end
function G.Events() return events end

ns.Slash.Register("gun", function() Guard(G.Diagnose)() end, "quieter gunshots: what your ranged slot shows, and a test shot")
