local addonName, ns = ...

ns.VERSION = "0.99.625" -- must equal the toc's Version (docs/checktoc.js checks); the toc alone is only read at a client start
ns.modules = {}
ns.moduleOrder = {}

local function Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|cff2dc3e0SpookieUI|r: " .. tostring(msg))
end
ns.Print = Print

local issecret = issecretvalue or function() return false end

--------------------------------------------------------------------------------
-- Shared helpers: one copy for every file (quality audit 2026-10-08: 51 files had their own Plain with five meanings,
-- 13 a Call, others a Copy, Same, Hex, Money or a hand-rolled debounce). A file takes a local alias for hot paths
-- (local Plain = ns.Plain); docs/harness/lint.lua fails a copy defined anywhere else. ns.Hex, ns.ClassColor and ns.Money
-- are in UI/Style.lua.
--------------------------------------------------------------------------------

-- value when it is not a secret (and of Lua type kind, when kind is given), else nil.
function ns.Plain(value, kind)
	if issecret(value) then return nil end
	if kind ~= nil and type(value) ~= kind then return nil end
	return value
end

-- true when value is set and not a secret.
function ns.IsPlain(value)
	return value ~= nil and not issecret(value)
end

-- fn(...)'s results, or nil when fn is missing or throws. The results pass through a vararg, never a table.
local function Passed(ok, ...)
	if ok then return ... end
	return nil
end
function ns.Call(fn, ...)
	if type(fn) ~= "function" then return nil end
	return Passed(pcall(fn, ...))
end

-- A deep copy of a value (tables copied all the way down; anything else as it is).
local function CopyValue(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do copy[k] = CopyValue(v) end
	return copy
end
ns.Copy = CopyValue

-- Whether two values are equal all the way down (same keys, same values; tables compared by content).
local function Same(a, b)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	for k, v in pairs(a) do if not Same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end
ns.Same = Same

-- A function that runs fn once, delay seconds after the first of any number of calls (a burst of events becomes one
-- run). restart: every call pushes the run back instead, so fn runs delay seconds after the last call. fn is called
-- with no arguments; guard it (ns.Guard) - the pending mark is cleared before it runs, so an error never blocks the next.
function ns.Debounce(delay, fn, restart)
	if restart then
		local timer
		local function Run() timer = nil fn() end
		return function()
			if timer then timer:Cancel() end
			timer = C_Timer.NewTimer(delay, Run)
		end
	end
	local pending = false
	local function Run() pending = false fn() end
	return function()
		if pending then return end
		pending = true
		C_Timer.After(delay, Run)
	end
end

-- An OnEvent script around handler(frame, event, ...) that holds the pet bar's events back to the next frame (rulebook
-- "Events fired inside a secure call"). A pet command sends them inside the secure call that ran it (a macro button's
-- /petfollow: PetFollow() sends PET_BAR_UPDATE before it returns) and every handler of the event shares that one
-- execution: a handler of ours that reads a field written while tainted leaves Blizzard's pet bar handler after it
-- tainted, and its SetShown / Hide on the pet buttons is blocked in combat (taint log 2026-11-06). The wrapper reads
-- no table field of ours for those events: it notes the event in an upvalue table and asks for a timer; the handler
-- then runs once per event name, with the last first argument, in an execution of its own. Other events go straight
-- through. The handler should be guarded (ns.Guard): an error would stop the rest of that pass.
function ns.PetEventsLater(handler)
	local seen, owner = {}, nil
	local run = ns.Debounce(0, function()
		for _ = 1, 16 do
			local event = next(seen)
			if event == nil then return end
			local arg1 = seen[event]
			seen[event] = nil
			handler(owner, event, arg1 ~= true and arg1 or nil)
		end
	end)
	return function(source, event, arg1, ...)
		if event == "PET_BAR_UPDATE" or event == "UNIT_PET" or event == "PET_UI_UPDATE" or event == "PET_BAR_UPDATE_USABLE"
			or event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" then
			owner = source
			if arg1 == nil then seen[event] = true else seen[event] = arg1 end
			run()
			return
		end
		return handler(source, event, arg1, ...)
	end
end

-- Calls fn() once the client has spell spellID's data (name, subtext, description), like Blizzard's
-- Spell:ContinueOnSpellLoad but without Blizzard's shared SpellEventListener (Blizzard_ObjectAPI AsyncCallbackSystem.lua).
-- That listener keeps one table per spell id in SpellEventListener.callbacks; the first caller creates it. When addon
-- code creates it, the slot is ours: the listener's own OnEvent reads it when SPELL_DATA_LOAD_RESULT comes and clears
-- it with tainted execution, so the slot stays tainted for the session. Blizzard's pet bar asks for every pet spell's
-- data on each update (PetActionButtonMixin:UpdateButtonState -> ContinueWithCancelOnSpellLoad), reads that slot, and
-- its SetShown on the pet buttons is then blocked in combat (/petattack or /petassist from a macro; taint.log: a bare
-- accessor() line before every block, 2026-11-11 to 11-16). Ours asks C_Spell.RequestLoadSpellData directly and
-- listens on a frame of its own, so nothing of Blizzard's is written.
do
	local waiting, frame = {}, nil
	local function OnResult(_, _, spellID, success)
		if issecret(spellID) or type(spellID) ~= "number" then return end
		local list = waiting[spellID]
		if not list then return end
		waiting[spellID] = nil
		if next(waiting) == nil then frame:UnregisterEvent("SPELL_DATA_LOAD_RESULT") end -- off when nothing waits (off = free)
		if success then
			for _, fn in ipairs(list) do ns.Guard("Spell data")(fn)() end
		end
	end
	function ns.ContinueOnSpellLoad(spellID, fn)
		if type(spellID) ~= "number" or type(fn) ~= "function" then return end
		if C_Spell.IsSpellDataCached and C_Spell.IsSpellDataCached(spellID) then
			ns.Guard("Spell data")(fn)()
			return
		end
		local list = waiting[spellID]
		if list then list[#list + 1] = fn return end
		waiting[spellID] = { fn }
		if not frame then
			frame = CreateFrame("Frame")
			frame:SetScript("OnEvent", OnResult)
		end
		frame:RegisterEvent("SPELL_DATA_LOAD_RESULT")
		C_Spell.RequestLoadSpellData(spellID)
	end
end

local function PlainName(value)
	if issecret(value) or type(value) ~= "string" or value == "" then return nil end
	return value
end

-- What the client calls this character, as a plain first part and surname (or nil). Forever names have two parts
-- ("My Character"). Camelot's NameUtil (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua, the one its toc loads) reads
-- UnitName(unit) as name, surname and joins them with CHARACTERNAME_SURNAME_SEPARATOR; NameUtil.IsPlayerMe reads
-- UnitNameUnmodified("player") the same way. The 1.60.1 dump saw "First Last", nil (the whole name first): that
-- comes out unchanged here. For "player" the second return is never a realm (it is nil off Camelot).
local function NameParts()
	local name, surname = UnitName("player")
	name, surname = PlainName(name), PlainName(surname)
	if not name then return nil end
	if not surname and UnitNameUnmodified then
		local ok, plain, second = pcall(UnitNameUnmodified, "player")
		if ok and PlainName(plain) == name then surname = PlainName(second) end
	end
	return name, surname
end

-- This character's full name with its surname ("My Character"), as Blizzard's own unit frame shows it.
function ns.PlayerName()
	local name, surname = NameParts()
	if not name then return "?" end
	if not surname or (#name > #surname and name:sub(-#surname) == surname) then return name end
	local consts = Constants and Constants.CharacterNameSeparatorConsts
	local separator = consts and consts.CHARACTERNAME_SURNAME_SEPARATOR
	if type(separator) ~= "string" or separator == "" then separator = " " end
	return name .. separator .. surname
end

-- The first part alone: what versions up to 0.48.1 kept everything under ((UnitName("player")) cut the surname off).
function ns.PlayerFirstName()
	return (NameParts())
end

-- This realm's name as GetRealmName() gives it ("My Realm"), or nil while it is not known.
-- Since 2026-11-20 Forever's GetRealmName() and GetNormalizedRealmName() can answer "" for a whole session (report
-- 20261121-161455: the setup window on a set-up main, offering to copy that same main, and every per-character record
-- of the session written under "My Character-", the main on profile "Default"; friends on other versions the same day).
-- So a realm the client did name is kept by the realm id in the player's GUID ("Player-6842-..." -> 6842,
-- SpookieUIDB.realmOfId), and a session the client names none reads it back from there. Only while no realm id is
-- recorded at all (the first session after 0.99.184) is it read from this character's own keys ("My Character-<realm>"
-- in profileOf, charClass, the setup marks) when they name one realm; once an id is recorded, a missing id is another
-- realm (a same-named character there, or a renamed realm) and stays unknown. Nil when nothing knows it: the callers
-- wait (Profiles.Resolve, Setup.MaybeShow) or write under "?", which ns.RepairRealmKeysOnce moves once it is known.
local realmMemo        -- the realm of this session, once known
local realmUnknown     -- the records were asked and knew nothing: only the client is asked again this session
local realmOwnKeys     -- with realmUnknown: whether this character's name has keys under some realm
local function GuidRealmId()
	local guid = UnitGUID and UnitGUID("player")
	if issecret(guid) or type(guid) ~= "string" then return nil end
	return guid:match("^Player%-(%d+)%-")
end
local function RememberRealm(realm)
	realmMemo, realmUnknown = realm, nil
	local id = GuidRealmId()
	if id and type(SpookieUIDB) == "table" then
		if type(SpookieUIDB.realmOfId) ~= "table" then SpookieUIDB.realmOfId = {} end
		if SpookieUIDB.realmOfId[id] ~= realm then SpookieUIDB.realmOfId[id] = realm end
	end
	return realm
end
-- The character lists keyed "Name-Realm" the realm is read from: profileOf, charClass, the setup marks.
local function KeyLists()
	local launchers = type(SpookieUIDB.modules) == "table" and SpookieUIDB.modules.launchers
	return SpookieUIDB.profileOf, SpookieUIDB.charClass, type(launchers) == "table" and launchers.setupDone or nil
end
-- The one realm this character's own keys name ("My Character-<realm>"), or nil (none, or more than one); and whether
-- there is any such key.
local function RealmFromKeys(name)
	if type(SpookieUIDB) ~= "table" or type(name) ~= "string" or name == "?" then return nil, false end
	local prefix, found, many = name .. "-", nil, false
	local function Look(t)
		if type(t) ~= "table" then return end
		for key in pairs(t) do
			if type(key) == "string" and #key > #prefix + 1 and key:sub(1, #prefix) == prefix then
				local realm = key:sub(#prefix + 1)
				if realm ~= "?" then
					if found and found ~= realm then many = true end
					found = found or realm
				end
			end
		end
	end
	local a, b, c = KeyLists()
	Look(a) Look(b) Look(c)
	if many then return nil, true end
	return found, found ~= nil
end
function ns.RealmName()
	local realm = PlainName(GetRealmName and GetRealmName())
	if realm then
		if realm ~= realmMemo then RememberRealm(realm) end
		return realm
	end
	if realmMemo then return realmMemo end
	if realmUnknown or type(SpookieUIDB) ~= "table" then return nil end
	local id = GuidRealmId()
	local name = ns.PlayerName()
	if not id or name == "?" then return nil end -- too early: asked again later
	local ids = SpookieUIDB.realmOfId
	if type(ids) == "table" and PlainName(ids[id]) then
		realmMemo = ids[id]
		return realmMemo
	end
	local known, any = RealmFromKeys(name)
	if known and not (type(ids) == "table" and next(ids) ~= nil) then return RememberRealm(known) end
	-- Nothing knows it: whatever is written meanwhile lands under "?" or "" and is moved once it is known.
	realmUnknown, realmOwnKeys = true, any
	if type(SpookieUIDB.realmKeysDirty) ~= "table" then SpookieUIDB.realmKeysDirty = {} end
	SpookieUIDB.realmKeysDirty[name] = true
	return nil
end

-- The realm as GetNormalizedRealmName() gives it (no spaces or hyphens: "My Realm"), or nil.
function ns.NormalizedRealmName()
	local realm = PlainName(GetNormalizedRealmName and GetNormalizedRealmName())
	if realm then return realm end
	realm = ns.RealmName()
	return realm and (realm:gsub("[%s%-]", "")) or nil
end

-- "Name-Realm" of this character (the full name, "My Character-Realm"): the key of everything SpookieUI keeps per
-- character.
-- Kept while UnitName("player") answers the same (one call, no strings built): per-character reads run on hot paths
-- such as the extra pet bar's redraw (Naowh study 2026-10-06, finding 7). A name or realm that is not known yet is
-- not kept (until 0.99.184 an empty realm, "", counted as known and was kept for the whole session).
local keyName, keySurname, keyValue
function ns.CharacterKey()
	local name, surname = UnitName("player")
	if keyValue and not issecret(name) and not issecret(surname) and name == keyName and surname == keySurname then
		return keyValue
	end
	local realm = ns.RealmName()
	local key = ns.PlayerName() .. "-" .. (realm or "?")
	if not issecret(name) and not issecret(surname) and type(name) == "string" and name ~= "" and realm then
		keyName, keySurname, keyValue = name, surname, key
	else
		keyValue = nil
	end
	return key
end

-- The harness forgets the realm and the key it read (docs/harness/realmkeys1121.lua), as a new session would.
function ns.ForgetRealmCache()
	realmMemo, realmUnknown, realmOwnKeys = nil, nil, nil
	keyName, keySurname, keyValue = nil, nil, nil
end

-- Whether this character's key is its real one (Profiles.Resolve and Setup.MaybeShow wait for it): the name known, and
-- the realm known - or no record of this name under any realm, a new character, whose "Name-?" stands until the realm
-- is known (ns.RepairRealmKeysOnce then moves it). A name with records under a realm not known now is not its own key.
function ns.CharacterKeyKnown()
	local name = ns.PlayerName()
	if not (type(name) == "string" and name ~= "?" and name ~= "") then return false end
	if ns.RealmName() ~= nil then return true end
	if realmUnknown then return not realmOwnKeys end
	return false -- not asked yet (no GUID yet): asked again later
end

-- Every realm the account's records name: the realm ids' and the "Name-Realm" keys' (profileOf, charClass, setup).
local function AccountRealms()
	local realms = {}
	if type(SpookieUIDB.realmOfId) == "table" then
		for _, realm in pairs(SpookieUIDB.realmOfId) do if PlainName(realm) then realms[realm] = true end end
	end
	local function Look(t)
		if type(t) ~= "table" then return end
		for key in pairs(t) do
			local realm = type(key) == "string" and key:match("^[^%-]+%-(.+)$")
			if realm and realm ~= "?" then realms[realm] = true end
		end
	end
	local a, b, c = KeyLists()
	Look(a) Look(b) Look(c)
	return realms
end

-- The realm tables (realm -> entries keyed by character name or GUID): the item counts, the bank copies, Mail's
-- characters (under the normalized realm). t -> the realm key it is kept under.
local function RealmTables(realm, norm)
	local out = {}
	local modules = type(SpookieUIDB.modules) == "table" and SpookieUIDB.modules or {}
	if type(SpookieUIDB.owned) == "table" then out[SpookieUIDB.owned] = realm end
	if type(modules.bank) == "table" and type(modules.bank.snapshots) == "table" then out[modules.bank.snapshots] = realm end
	if type(modules.mail) == "table" and type(modules.mail.characters) == "table" then out[modules.mail.characters] = norm end
	return out
end

-- Records written while the realm was not known, moved to the realm's keys (PLAYER_LOGIN, before the profile is
-- resolved, through ns.RepairRealmKeysOnce). Walks SpookieUIDB and SpookieUIAuctionDB:
--   * this character's key without a realm ("My Character-", "My Character-?") -> "My Character-<realm>";
--   * a realm key "" or "?" in a table keyed by realm (one already holding the realm's key, plain or normalized, or
--     one of the realm tables): this character's entries under it (by name or GUID) -> that realm key. On an account
--     whose records name this realm only, the whole entry (the other characters there are of this realm too);
--   * on such an account only, a realm-and-faction key without the realm ("-Horde", "?-Horde": the Auction House's
--     houses and deals) -> "<realm>-Horde". On an account of several realms it is left: whose realm is not known.
-- The realm's own entry wins: what it lacks is filled from the one moved (one level), the rest of that goes.
-- Returns how many keys moved, or nil while the realm is not known.
function ns.RepairRealmKeys()
	if type(SpookieUIDB) ~= "table" then return nil end
	local realm = ns.RealmName()
	local name = ns.PlayerName()
	if not realm or name == "?" then return nil end
	local norm = realm:gsub("[%s%-]", "")
	local good = name .. "-" .. realm
	local mine = { [name .. "-"] = true, [name .. "-?"] = true }
	local guid = PlainName(UnitGUID and UnitGUID("player"))
	local realms = AccountRealms()
	realms[realm] = nil
	local single = next(realms) == nil
	local realmTables = RealmTables(realm, norm)
	local moved, seen = 0, {}
	local function Fill(kept, old)
		for k, v in pairs(old) do if kept[k] == nil then kept[k] = v end end
	end
	local function Merge(t, from, to)
		local old, kept = t[from], t[to]
		t[from] = nil
		if kept == nil then
			t[to] = old
		elseif type(kept) == "table" and type(old) == "table" then
			Fill(kept, old)
		end
		moved = moved + 1
	end
	-- Only this character's entries of a realm-less realm entry (by name or GUID); the entry goes once empty.
	local function MergeOwn(t, from, to)
		local old = t[from]
		if type(old) ~= "table" then return end
		for _, own in ipairs({ name, guid }) do
			if old[own] ~= nil then
				if type(t[to]) ~= "table" then t[to] = {} end
				local kept = t[to]
				if kept[own] == nil then
					kept[own] = old[own]
				elseif type(kept[own]) == "table" and type(old[own]) == "table" then
					Fill(kept[own], old[own])
				end
				old[own] = nil
				moved = moved + 1
			end
		end
		if next(old) == nil then t[from] = nil end
	end
	local function Walk(t, depth)
		if seen[t] then return end
		seen[t] = true
		local fixes
		for key, value in pairs(t) do
			if type(key) == "string" then
				local to, own
				if mine[key] then
					to = good
				elseif key == "" or key == "?" then
					if t[realm] ~= nil then to = realm
					elseif t[norm] ~= nil then to = norm
					else to = realmTables[t] end
					own = to ~= nil and not single
				elseif single then
					local faction = key:match("^%??%-(%a+)$")
					if faction == "Horde" or faction == "Alliance" or faction == "Neutral" then to = realm .. "-" .. faction end
				end
				if to then
					fixes = fixes or {}
					fixes[#fixes + 1] = { key, to, own }
				end
			end
			if type(value) == "table" and depth < 7 then Walk(value, depth + 1) end
		end
		if fixes then
			for _, fix in ipairs(fixes) do
				if fix[3] then MergeOwn(t, fix[1], fix[2]) else Merge(t, fix[1], fix[2]) end
			end
		end
	end
	Walk(SpookieUIDB, 1)
	if type(SpookieUIAuctionDB) == "table" then Walk(SpookieUIAuctionDB, 1) end
	return moved
end

-- Whether this character left anything to move: a key of its name without a realm in the character lists, or an
-- entry of its (name or GUID) under a realm-less key of a realm table.
local function OwnLeftovers(name)
	local a, b, c = KeyLists()
	for _, t in ipairs({ a or false, b or false, c or false }) do
		if t and (t[name .. "-"] ~= nil or t[name .. "-?"] ~= nil) then return true end
	end
	local guid = PlainName(UnitGUID and UnitGUID("player"))
	for t in pairs(RealmTables("", "")) do
		for _, bad in ipairs({ "", "?" }) do
			local entry = t[bad]
			if type(entry) == "table" and (entry[name] ~= nil or (guid and entry[guid] ~= nil)) then return true end
		end
	end
	return false
end

-- At PLAYER_LOGIN: the realm the client names recorded by its id, then the walk when there is something to move -
-- once on the account (SpookieUIDB.realmKeys1121: what the sessions of 2026-11-20/21 wrote), after a session of this
-- character's whose realm nothing knew (realmKeysDirty[name]), or when this character's own leftovers are found.
function ns.RepairRealmKeysOnce()
	if type(SpookieUIDB) ~= "table" then return nil end
	local named = PlainName(GetRealmName and GetRealmName())
	if named then RememberRealm(named) end
	if not ns.RealmName() then return nil end
	local name = ns.PlayerName()
	if name == "?" then return nil end
	local dirty = type(SpookieUIDB.realmKeysDirty) == "table" and SpookieUIDB.realmKeysDirty or {}
	if SpookieUIDB.realmKeys1121 and not dirty[name] and not OwnLeftovers(name) then return 0 end
	local moved = ns.RepairRealmKeys()
	if moved then
		SpookieUIDB.realmKeys1121 = true
		SpookieUIDB.realmKeysDone = nil -- 0.99.184 before its review kept a mark per character
		dirty[name] = nil
		SpookieUIDB.realmKeysDirty = next(dirty) and dirty or nil
	end
	return moved
end

-- Per-character records saved under the cut key ("Spookie-Realm") move to the full one, once, before any module
-- reads them (PLAYER_LOGIN). Every module table keyed by ns.CharacterKey is a field of a module's settings; tables
-- keyed realm -> name (the bank view's copies, Mail's characters) move their own entry (Bank.lua, Mail.lua).
-- A full key that already has data wins: nothing of it is overwritten. The stores outside the module settings
-- (ns.EachCharacterStore) move the same way; there an empty table under the full key counts as no data (their readers
-- make one on first use, so a session that could not move yet must not block the move for good).
function ns.MigrateCharacterKeys()
	local first, full = ns.PlayerFirstName(), ns.PlayerName()
	if not first or first == full then return end
	local realm = ns.RealmName()
	if not realm then return end -- the move waits for the realm (a "?" key would be moved to nothing)
	local old, new = first .. "-" .. realm, full .. "-" .. realm
	ns.EachModuleTable(function(field)
		if field[old] ~= nil and field[new] == nil then
			field[new], field[old] = field[old], nil
		end
	end)
	ns.EachCharacterStore(function(store)
		local kept = store[new]
		if store[old] ~= nil and (kept == nil or (type(kept) == "table" and next(kept) == nil)) then
			store[new], store[old] = store[old], nil
		end
	end)
end

-- Per-character tables kept outside the module settings, in another SavedVariable (the Auction House's
-- SpookieUIAuctionDB: Deals' purchases, the search history; audit 2026-11-20 H3), keyed by ns.CharacterKey too. Their
-- file registers a function that returns the table, or nil while there is none (it never makes one). Walked by
-- ns.MigrateCharacterKeys and Profiles.ForgetOthers next to ns.EachModuleTable: fn(table, name).
local characterStores = {}
function ns.RegisterCharacterStore(name, get)
	characterStores[#characterStores + 1] = { name = name, get = get }
end
function ns.EachCharacterStore(fn)
	for _, entry in ipairs(characterStores) do
		local store = entry.get()
		if type(store) == "table" then fn(store, entry.name) end
	end
end

-- Every table a module's settings hold as a field: fn(field, settings, module id, field key). The tables keyed by
-- ns.CharacterKey are among them (records never go into a profile, so these are the only copies). The walk of
-- ns.MigrateCharacterKeys and Profiles.ForgetOthers (2026-10-19: /spookie forget others clears them too).
function ns.EachModuleTable(fn)
	if not (SpookieUIDB and type(SpookieUIDB.modules) == "table") then return end
	for id, db in pairs(SpookieUIDB.modules) do
		if type(db) == "table" then
			for key, field in pairs(db) do
				if type(field) == "table" then fn(field, db, id, key) end
			end
		end
	end
end

-- A class file name in the plural, lower case ("hunters"): "For hunters only" (UI/Panel.lua), "None for hunters"
-- (Modules/Combat/FocusCast.lua), "Hunters only" (UI/Search.lua, capitalised there). One map since 2026-10-19.
ns.CLASS_PLURAL = { HUNTER = "hunters", WARRIOR = "warriors", PALADIN = "paladins", ROGUE = "rogues", PRIEST = "priests",
	SHAMAN = "shamans", MAGE = "mages", WARLOCK = "warlocks", DRUID = "druids" }

-- This character's side as the data files write it: "A" or "H".
function ns.MySide()
	return UnitFactionGroup("player") == "Alliance" and "A" or "H"
end

-- The other faction's quests out of the quest data (Data/Dungeons.lua, Data/ClassQuests.lua: side "H" or "A"; "B" is
-- both), once at PLAYER_LOGIN before any module reads it: a character keeps its faction for the session, and the
-- records (with the places only they used) are about a quarter of the data's memory. ns.Data.OtherSide keeps the ids
-- taken out, so a "done" link to one (the other side's version of an alternative: The Binding lists both Tome of
-- the Cabal quests) is known for what it is. side: "A" or "H"; anything else leaves the data whole. Returns how many
-- went.
ns.Data = ns.Data or {}
function ns.Data.PruneSide(side)
	local quests = ns.Data.Quests
	if (side ~= "A" and side ~= "H") or type(quests) ~= "table" then return 0 end
	local other, count = {}, 0
	for id, quest in pairs(quests) do
		-- Number keys only: the data files' quests. Forever's own (Data/Forever.lua) join later under keys of their own
		-- and are told apart by side where they are shown.
		local questSide = type(id) == "number" and type(quest) == "table" and quest.side
		if (questSide == "A" or questSide == "H") and questSide ~= side then
			quests[id] = nil -- clearing a field during pairs is allowed
			other[id] = true
			count = count + 1
		end
	end
	ns.Data.OtherSide = other
	-- A quest both sides take from different NPCs: this side's giver (Data/Dungeons.lua startA / startH; 0.99.95:
	-- Tabetha's Task sent the Alliance to Anastasia Hartwell in the Undercity).
	local own = "start" .. side
	for _, quest in pairs(quests) do
		if type(quest) == "table" and quest[own] then quest.start = quest[own] end
	end
	return count
end

-- db[field][this character], created on first use.
function ns.PerCharacter(db, field)
	local key = ns.CharacterKey()
	db[field] = db[field] or {}
	db[field][key] = db[field][key] or {}
	return db[field][key]
end

-- A module's event handlers and timers run guarded: the first error of each module is printed once with its name,
-- the rest of SpookieUI goes on, and the wrapped function's results are passed through. One copy for every module
-- (quality sweep 2026-09-28: 15 files had their own).
-- The results go through a vararg pass-through, never a table: guarded handlers run on events, hooks and OnUpdates,
-- and a table per call was steady garbage (Naowh study 2026-10-06, finding 1: 88 bytes and ~2.5x the time per call).
-- Each distinct error also goes to the game's error handler, once per message (at most 50 a session), so BugGrabber
-- and the probe's report have it: the chat line alone was only found while it was still in a report's chat trail,
-- and a feature's second, different error never showed at all (error triage 2026-10-18, item 2). ns.HandleError is
-- for the other places that catch an error and say it once.
-- ns.ownErrors keeps those distinct errors for the session, oldest first ({ text, count, time }; memory only): what a
-- helper's question is answered with (UI/Answer.lua, 0.99.110). A repeat only counts up.
-- stack (optional): where the error was raised, read inside the failed call (GuardTrace). The game's error handler
-- gets the message with it under (BugSack and the bridge report then show where it broke, not this function). The
-- message alone stays the key a repeat is counted by; the entry's text is what the error handler got (so UI/Answer.lua
-- matches it to BugGrabber's copy, as Profiles.ByPlayer's Traced already did), the stack is kept beside it (.stack).
local handedOver, handedCount = {}, 0
ns.ownErrors = {}
function ns.HandleError(err, stack)
	local text = tostring(err)
	local seen = handedOver[text]
	if seen then seen.count = seen.count + 1 return end
	if handedCount >= 50 then return end
	local handed = stack and (text .. "\n" .. tostring(stack)) or text
	seen = { text = handed, message = text, count = 1, time = time(), stack = stack }
	handedOver[text] = seen
	ns.ownErrors[#ns.ownErrors + 1] = seen
	handedCount = handedCount + 1
	local handler = geterrorhandler and geterrorhandler()
	if type(handler) == "function" then pcall(handler, handed) end
end

local guardShown = {}
ns.guardShown = guardShown -- the harness clears a label it failed on purpose (docs/harness/guardkeys1120.lua)
local function Report(label, err, stack)
	ns.HandleError(err, stack)
	if guardShown[label] then return end
	guardShown[label] = true
	Print(label .. " error (shown once): " .. tostring(err))
end
-- The error handler of every guarded call (audit 2026-11-20, top 10 item 7): xpcall runs it where the error was raised,
-- before the stack unwinds, so the stack is the real one; pcall only ever gave the message. One function for every
-- call (no closure per call); the stack waits in guardStack for the Finish that runs right after xpcall returns.
-- Without debugstack (the harness) the standard traceback, as Profiles.ByPlayer's Traced. A repeat (or past the 50)
-- reads no stack: ns.HandleError only counts it, and a handler failing every frame must not pay for one each time.
local guardStack
local function GuardTrace(err)
	if handedCount >= 50 or handedOver[tostring(err)] then
		guardStack = nil
	else
		guardStack = debugstack and debugstack(2) or (debug and debug.traceback and debug.traceback("", 2)) or nil
	end
	return err
end
function ns.Guard(label)
	return function(fn)
		local function Finish(ok, ...)
			if ok then return ... end
			local stack = guardStack
			guardStack = nil
			Report(label, (...), stack)
		end
		return function(...)
			return Finish(xpcall(fn, GuardTrace, ...))
		end
	end
end

-- One guarded call, for a place that runs it now and then (a save at logout, a timer once a session): fn is read at
-- the call, so a function set or swapped later is the one that runs. The results on success; nothing on an error,
-- which is reported as ns.Guard's are.
local function CallFinish(label, ok, ...)
	if ok then return ... end
	local stack = guardStack
	guardStack = nil
	Report(label, (...), stack)
end
function ns.GuardCall(label, fn, ...)
	return CallFinish(label, xpcall(fn, GuardTrace, ...))
end

--------------------------------------------------------------------------------
-- Modules
--
-- def = {
--   group    = "Nameplates",          navigation group in the options panel
--   title    = "Cast bar",            page title
--   defaults = { key = value, ... },  Spookie's own setup: what the setup wizard's third choice applies
--   neutral  = { key = value, ... },  what a fresh install gets instead (usually enabled = false): the game unchanged
--   qolLine  = "Sell junk, repair",   the module's line in the setup's details list under Quality of life
--   qolDefaults = { key = value },    Quality of life's default for a key added after Spookie's QoL profile was frozen
--                                     (0.99.41, Data/SpookiePreset.lua qol): without it such a key is Off's there. A
--                                     value the preset ships wins (ns.QolDefaults); the key must be in the "qol" setup
--                                     group (Data/SetupGroups.lua). Quests' quest glow (0.99.118) is the first.
--   passive  = true,                  its defaults change nothing by themselves (only rows the player sets do), so it
--                                     needs no neutral. Since 0.88.8 it no longer exempts a module whose feature is
--                                     on: "Off" is every feature off, so a module acting even only inside a window
--                                     the player opens has neutral = { enabled = false } (docs/harness/installer.lua)
--   classOnly = "HUNTER",             the module is for one class; others see it greyed out and it never starts
--   page     = { ... },               options schema, see UI/Panel.lua
--   OnEnable = function(db) end,      runs once at PLAYER_LOGIN
--   Refresh  = function(db) end,      runs after any setting changed
--   Start    = function(db) end,      lazy start (instead of OnEnable): the one-time build (frames, hooks), run at login
--                                     only when the module is active, else the first time a setting makes it active
--                                     (ns.EnsureStarted). Refresh runs only once it has started. What a start built or
--                                     hooked stays until /reload; Refresh hides and unregisters while the module is off.
--   Active   = function(db) end,      with Start: true when the module has something on (default: ns.ModuleActive's
--                                     registry rule - any of its registry rows on)
--   secure   = true,                  with Start: the start builds or anchors protected frames, so one asked for in
--                                     combat waits for PLAYER_REGEN_ENABLED
-- }
--------------------------------------------------------------------------------

function ns.RegisterModule(id, def)
	def.id = id
	ns.modules[id] = def
	ns.moduleOrder[#ns.moduleOrder + 1] = id
end

-- The defaults a fresh install gets: the module's defaults with its neutral overrides on top.
function ns.Defaults(def)
	if not def.neutral then return def.defaults or {} end
	local out = {}
	for key, value in pairs(def.defaults or {}) do out[key] = value end
	for key, value in pairs(def.neutral) do out[key] = value end
	return out
end

-- A setting's setup group (Data/SetupGroups.lua): its own entry, else its module's; nil for a module in none.
function ns.SetupGroup(id, key)
	local G = ns.Data and ns.Data.SetupGroups
	if not G then return nil end
	local own = G.keys[id]
	return (own and own[key]) or G.modules[id]
end

-- The setup's "Quality of life" without Spookie's QoL profile in the preset (0.87.24, Spookie's pick 2026-10-10): these
-- modules as Spookie plays them, every other one as Off has it. Since 0.99.6 only the settings of the "qol" setup group
-- are taken (ns.QolDefaults): nothing that restyles Blizzard's frames or adds a frame that is always on screen.
ns.QOL_MODULES = {}
for _, id in ipairs({ "swingTimer", "damageMeter", "combatHelpers", "tooltips", "characterPanel", "professions", "qol", "interface",
	"reminders", "mail", "quests", "merchant", "bank", "fps", "auction", "navigation", "route", "dungeons", "dungeonRuns", "groupBrowser",
	"classQuests", "farming", "hunterPets", "petTooltip", "training", "launchers", "profiles", "whatsnew" }) do ns.QOL_MODULES[id] = true end
-- A table: Spookie's own with these on top. Unit frames: the health bar colours, the name boxes and the bar numbers;
-- portraits, names, the target of target's place and the threat orb stay Blizzard's (Edit Mode places the frames).
ns.QOL_MODULES.unitFrames = { portrait = "portrait", portraitOthers = "portrait", portraitZoom = 0, portraitZoomOthers = 0,
	nameFont = "blizzard", nameSize = 10, nameOutline = "none", nameSharp = false, nameOffsetX = 0, nameOffsetY = 0,
	totX = 0, totY = 0, orbShow = "off" }

-- "Spookie's own" is what Spookie really plays: his package's settings (Data/SpookiePreset.lua) over the module's
-- defaults, read once the package is there. reading: Package.Spookie checks the package through these defaults.
local reading
local function SpookieSettings(id)
	if reading or not (ns.Package and ns.Package.Spookie) then return nil end
	reading = true
	local ok, pkg = pcall(ns.Package.Spookie)
	reading = false
	local settings = ok and pkg and pkg.settings
	if not (settings and settings.base == "spookie" and type(settings.modules) == "table") then return nil end
	return settings.modules[id]
end

-- Spookie's own Quality of life (0.87.26): his QoL profile's settings over a fresh install's, when the preset ships
-- them (docs/tools/makepreset.lua); ns.QOL_MODULES is the fallback without them.
local readingQol
local function SpookieQol()
	if readingQol or not (ns.Package and ns.Package.SpookieQol) then return nil end
	readingQol = true
	local ok, modules = pcall(ns.Package.SpookieQol)
	readingQol = false
	return ok and modules or nil
end

-- Quality of life's defaults: Off's, with Spookie's Quality of life over them for the settings of the "qol" setup group
-- only (0.99.6, docs/specs/2026-10-22-setup-groups-design.md). makepreset ships only those, so this filter changes
-- nothing for the shipped preset; it holds the rule for the fallback and any preset written before.
local function QolKey(def, key) return ns.SetupGroup(def.id, key) == "qol" end
-- The user's picks (Data/QolPicks.lua, 2026-11-25): these keys take Spookie's own value under Quality of life, over
-- whatever the rule above gave them.
local function WithPicks(def, out)
	local P = ns.Data and ns.Data.QolPicks
	local picked = P and P.keys and P.keys[def.id]
	if not picked then return out end
	local spookie = SpookieSettings(def.id) or {}
	for key in pairs(picked) do
		if not ns.RECORDS[key] then
			local value = spookie[key]
			if value == nil and def.defaults then value = def.defaults[key] end
			if value ~= nil then out[key] = ns.Copy and type(value) == "table" and ns.Copy(value) or value end
		end
	end
	-- Quality of life's own values over Spookie's (Data/QolPicks.lua values)
	local own = P.values and P.values[def.id]
	for key, value in pairs(own or {}) do
		out[key] = ns.Copy and type(value) == "table" and ns.Copy(value) or value
	end
	return out
end
function ns.QolDefaults(def)
	return WithPicks(def, ns.QolRuleDefaults(def))
end
function ns.QolRuleDefaults(def)
	local out = {}
	for key, value in pairs(ns.Defaults(def)) do out[key] = value end
	for key, value in pairs(def.qolDefaults or {}) do
		if QolKey(def, key) then out[key] = value end
	end
	local shipped = SpookieQol()
	if shipped then
		for key, value in pairs(shipped[def.id] or {}) do
			if QolKey(def, key) then out[key] = value end
		end
		-- a key born after the preset was frozen keeps its qolDefaults value: the preset never set it, and reading the
		-- preset through a later neutral default change (0.99.570, launchers.addonProfiles) must not give it Off's old one
		for key, value in pairs(def.qolDefaults or {}) do
			if QolKey(def, key) then out[key] = value end
		end
		return out
	end
	local pick = ns.QOL_MODULES[def.id]
	if not pick then return out end
	local spookie = {}
	for key, value in pairs(def.defaults or {}) do spookie[key] = value end
	for key, value in pairs(SpookieSettings(def.id) or {}) do
		if spookie[key] ~= nil and not ns.RECORDS[key] then spookie[key] = value end
	end
	if type(pick) == "table" then
		for key, value in pairs(pick) do spookie[key] = value end
	end
	for key, value in pairs(spookie) do
		if QolKey(def, key) then out[key] = value end
	end
	return out
end

-- The three bases a profile (and the setup) can have: "spookie" (def.defaults), "qol" (ns.QolDefaults), "neutral".
function ns.BaseDefaults(def, base)
	if base == "spookie" then return def.defaults or {} end
	if base == "qol" then return ns.QolDefaults(def) end
	return ns.Defaults(def)
end

-- The setup choice ("spookie" / "qol" / "off", and "basics" from before 0.80) as a base, and back.
function ns.BaseOfChoice(choice)
	if choice == "spookie" then return "spookie" end
	if choice == "qol" or choice == "basics" then return "qol" end
	return "neutral"
end
function ns.ChoiceOfBase(base)
	if base == "spookie" then return "spookie" end
	if base == "qol" then return "qol" end
	return "off"
end

-- The defaults of the setup the player chose: Spookie's own (def.defaults) after "Spookie's setup", Quality of life's
-- after that one, a fresh install's (ns.Defaults, neutral) otherwise. The keys a module gains later follow it (decision
-- 2026-10-07); Reset and a row's default (its changed dot, tooltip and right-click) did until 0.99.16 and follow
-- ns.ResetDefaults now.
function ns.ChosenDefaults(def)
	return ns.BaseDefaults(def, ns.BaseOfChoice(ns.SetupChoice()))
end

-- What a right-click, a Reset and a row's changed dot go back to (the user, 2026-10-23: "..."): Blizzard's own look wherever Blizzard has the thing -
-- def.blizzard, the keys whose own default restyles a Blizzard element, a restyling module's `enabled` off - and the
-- chosen setup's default for what only SpookieUI adds (ns.ChosenDefaults: the module's own after Spookie's setup, Off's
-- after Off). Spookie's own values (the preset, his profile) are what the player loads, never what Reset goes back to.
-- Keys a module gains later still follow the chosen setup (FillMissingSettings), and profiles keep their bases.
function ns.ResetDefaults(def)
	if not def then return {} end
	local chosen = ns.ChosenDefaults(def)
	if not def.blizzard then return chosen end
	local out = {}
	for key, value in pairs(chosen) do out[key] = value end
	for key, value in pairs(def.blizzard) do out[key] = value end
	return out
end

-- True when the module is for another class than this character's.
function ns.WrongClass(def)
	if not def.classOnly then return false end
	local _, class = UnitClass("player")
	return class ~= def.classOnly
end

-- The setup the player chose ("off" / "qol" / "spookie"; "basics" before 0.80 reads as "qol"), recorded since 0.74.0. An install from before then is read
-- from what is on: a module only Spookie's setup switches on (nameplates, cast timer, unit frames, swing timer, damage
-- meter) that is enabled means "spookie"; anything else counts as neutral.
-- Since wave 7 the choice is per profile (Profiles.lua): SpookieUIDB.setupChoice is the live copy of the active
-- profile's base, written on every switch, so everything that reads this function follows the profile in use.
local SPOOKIE_ONLY = { "nameplateAppearance", "castTimer", "unitFrames", "swingTimer", "damageMeter", "nameplatesGeneral" }
function ns.SetupChoice()
	if type(SpookieUIDB) ~= "table" then return nil end
	if SpookieUIDB.setupChoice then return SpookieUIDB.setupChoice end
	local modules = SpookieUIDB.modules or {}
	for _, id in ipairs(SPOOKIE_ONLY) do
		if type(modules[id]) == "table" and modules[id].enabled == true then
			SpookieUIDB.setupChoice = "spookie"
			return "spookie"
		end
	end
	return nil
end

function ns.GetDB(id)
	return SpookieUIDB.modules[id]
end

--------------------------------------------------------------------------------
-- Lazy start (plan 2026-10-12 decision D4): a module with def.Start builds nothing until it is active.
--------------------------------------------------------------------------------

local CallRefresh
local started = {}    -- module id -> true once its Start ran (until /reload)
local startQueue = {} -- secure modules asked to start in combat: module id -> true
local startWaiter     -- the one PLAYER_REGEN_ENABLED frame, registered only while startQueue has an entry

-- True once the module's Start ran in this session (its frames and hooks exist until /reload).
function ns.Started(id)
	return started[id] == true
end

-- Whether the module has something on: def.Active(db) when it has one, else its registry rows (Features.lua
-- F.ModuleAnyOn; a module without rows: its On switch). Another class's module is never active.
function ns.ModuleActive(id)
	local def = ns.modules[id]
	if not def or ns.WrongClass(def) then return false end
	local db = SpookieUIDB and SpookieUIDB.modules and SpookieUIDB.modules[id]
	if type(db) ~= "table" then return false end
	if def.Active then
		local ok, active = pcall(def.Active, db)
		return ok and active and true or false
	end
	if ns.Features and ns.Features.ModuleAnyOn then return ns.Features.ModuleAnyOn(id) end
	return db.enabled ~= false
end

-- The queued starts after combat, in module order, each with its Refresh (CallRefresh starts it first). One still
-- in combat (or no longer active) is queued again or dropped by EnsureStarted itself.
local function StartQueued()
	startWaiter:UnregisterEvent("PLAYER_REGEN_ENABLED")
	local due = startQueue
	startQueue = {}
	for _, id in ipairs(ns.moduleOrder) do
		if due[id] and ns.modules[id] then CallRefresh(id, SpookieUIDB.modules[id]) end
	end
end

-- Starts the module when it has a Start, has not started and is active. Returns true when it may be refreshed: it
-- has no Start, or it has started (now or before). A secure module asked in combat is queued for the combat's end and
-- returns false; so does one that is not active.
function ns.EnsureStarted(id)
	local def = ns.modules[id]
	if not def then return false end
	if not def.Start or started[id] then return true end
	if not ns.ModuleActive(id) then return false end
	if def.secure and InCombatLockdown() then
		startQueue[id] = true
		if not startWaiter then
			startWaiter = CreateFrame("Frame")
			startWaiter:SetScript("OnEvent", StartQueued)
		end
		startWaiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	started[id] = true
	startQueue[id] = nil
	local ok, err = pcall(def.Start, SpookieUIDB.modules[id])
	if not ok then
		ns.HandleError(err)
		Print(("module '%s' failed to start: %s"):format(id, tostring(err)))
	end
	return true
end

-- A module's Refresh runs guarded: one broken module reports itself (once) and the rest of the addon goes on. A module
-- with Start is started first, and not refreshed while it has not started (nothing of it exists yet).
local refreshFailed = {}
CallRefresh = function(id, db)
	local def = ns.modules[id]
	if ns.WrongClass(def) then return end
	if def.Start and not ns.EnsureStarted(id) then return end
	if not def.Refresh then return end
	local ok, err = pcall(def.Refresh, db)
	if not ok then ns.HandleError(err) end
	if not ok and not refreshFailed[id] then
		refreshFailed[id] = true
		Print(("module '%s' failed to apply its settings (shown once): %s"):format(id, tostring(err)))
	end
end

function ns.RefreshModule(id)
	CallRefresh(id, SpookieUIDB.modules[id])
end

function ns.SetOption(id, key, value)
	local db = SpookieUIDB.modules[id]
	if db[key] == value then return end
	db[key] = value
	CallRefresh(id, db)
end

-- Fills in missing keys only, so saved settings always win over defaults.
local function MergeDefaults(db, defaults)
	for key, value in pairs(defaults) do
		if db[key] == nil then db[key] = CopyValue(value) end
	end
end

-- Records the addon gathers by itself, not settings: learned flight paths and times, pet ranks, alts and mail
-- recipients, found quest ids, window place... A Reset, the setup and the snapshot never touch them. One list for
-- all three (quality sweep 2026-09-28: Reset on Route, Map and arrow or Mail wiped them).
ns.RECORDS = {
	learned = true, skills = true, trained = true, flights = true, hearth = true, foreverIDs = true,
	setupDone = true, window = true, minimapAngle = true, resizeHintShown = true, trainerSeen = true, viaSeen = true,
	recent = true, characters = true, migrated = true, never = true, restockLists = true, keepList = true, sellStates = true, ammoPrices = true,
	plateMetrics = true, copyWindow = true, rareButtonPoint = true, rareEnemyPlatesWas = true,
	snapshots = true, account = true, -- the bank view's saved bank copies
	bankTaint = true, -- who wrote the bank panel's bank type when it was not the game (Modules/QoL/Bank.lua WatchTaint)
	flightsSure = true, -- which kept flight times come from a flight seen to arrive (Modules/Guide/NavigationFlight.lua, 0.99.511)
	petSlots = true, -- the extra pet bar's spells per character
	petModes = true, -- the stance and movement command last pressed on the extra pet bar, per character
	extraBarPages = true, -- the bonus-bar pages the game paged each character's main bar to (Modules/Bars/ExtraBars.lua)
	lootWish = true, forMeRole = true, -- the dungeon loot wishlist and the For me role, per character (Modules/Guide/DungeonLoot.lua, DungeonsFinderForMe.lua)
	forMeSpec = true, bisLists = true, -- For me's weights override per character; the BiS lists, account-wide (SpookieUIDB.bisLists, DungeonsFinderBiS.lua)
	-- Library Books: each character's goal and books left out, whether the board was opened, where the board and the
	-- tracker were dragged (and the account-wide goal of an earlier build until a character takes it over)
	booksChars = true, booksOpened = true, booksBoardPoint = true, booksTrackerPoint = true, booksGoal = true, booksSkip = true,
	-- Helpers: the combat log SpookieUI started (it is stopped on leaving the instance even after a Reset)
	logStarted = true,
	-- Wave 6: the scrap lists (account-wide, per character) and the items kept from a scrap rule (Modules/QoL/Scrap.lua)
	scrapAccount = true, scrapLists = true, scrapKeep = true,
	-- Wave 7 audit (profiles): what a module keeps per character or learns, and one-time migration marks - never part of a
	-- profile, so a switch neither moves them nor runs a migration again: the ammo upgrade choice, the spec stat pane, the
	-- LFG window's last dungeon and running plan (all per character), the vendors that sell whole lots only (learned), and
	-- the marks of the gear options, Library Books and Wowhead button migrations.
	ammoUpgrade = true, specPane = true, lastDungeon = true, loadTrace = true, planActive = true, planOnly = true, lotOnly = true, -- (planOnly: the plan's one quest, 0.99.436)
	gearMigrated = true, booksOffOnce = true, wowheadOnce = true,
	-- 2026-10-09: the experience bars' move to clean bars at rest (XPBar.Migrate), once.
	quietBars = true,
	-- 2026-10-09: the vendors seen not to sell an item the restock arrow led to them for, per client build (account-wide,
	-- RestockLevel.lua NotSoldOf).
	notSold = true,
	-- Wave 7 review: the pet guide's tab per character (HunterPets PerCharacter("view")) and what Reminders learns (the
	-- warlock's last demon, the last gathering tracking used).
	view = true, lastGather = true, lastDemon = true,
	-- 0.77.2: the ammo kind the ranged weapon shot last, per character (AmmoUpgrade.lua: a change from it is told).
	ammoWorn = true,
	-- 0.77.4: restock list ammo kept by [Undo] against the worn weapon's kind, per character (AmmoUpgrade.lua).
	ammoKindHold = true,
	-- 0.78.1: the one food and drink restock keeps buying, per character (RestockLevel.lua RL.Keeps).
	restockKeep = true,
	-- 0.97.0: the restock drawer's "Keep this amount" for the rows by level, per character (RestockLevel.lua
	-- RL.KeepTargets). lotOnly (above) is per vendor and client build since then (Merchant.lua).
	restockTargets = true,
	-- 0.98.0: the restock lists other than the active one (restockLists, above), and which one is active, per character
	-- (Modules/QoL/RestockLists.lua).
	restockSets = true,
	-- 0.98.3: the Restock by level switches as they were at the update (Merchant.lua's split restockRulesInList), read by
	-- every list without smart rows of its own (RestockLists.lua; docs/specs/2026-10-21-restock-v2.md "Migration").
	restockOldRules = true,
	-- 0.77.2 - 0.79.x: the map switching's watchdog record (MapExtras.lua). The switching is gone (0.80.0) and the value is
	-- removed once at login (below); the key stays a record so an old profile never carries it as a setting.
	mapNavBlocked = true,
	-- What's Training's "Show hidden" toggle and its learn order (Modules/Training/TrainingTab.lua, the spellbook's
	-- dropdown): view states without a default, not settings.
	showHidden = true, learnOrder = true,
	-- Wave 8: the items each smart macro's button used last, per character (kept when the bags run out; SmartMacros.lua).
	smartLast = true,
	-- Wave 9 (Modules/Professions): the Recipes window's open state, tab, place, filters and last profession; the vendor
	-- prices it learned (learned and trainerSeen are listed above).
	recipesOpen = true, recipesTab = true, recipesPoint = true, recipesFilter = true, recipesLast = true, vendorBuy = true,
	favorPrices = true, -- the Merchant's Favor prices read at the Waylaid Crates camp's vendors (Profit.lua)
	-- 2026-10-11: view states - Macro check unfolded by its tab (MacroCheck.lua), Blizzard's recipe list showing the
	-- recipes not learned yet (Modules/Professions/CreateRow.lua).
	macroCheckOpen = true, showUnlearned = true,
	planner = true, plannerMail = true, plannerPoint = true, plannerWidget = true, plannerOptions = true,
	-- 2026-10-11: the game build the Forever quest-id scan last finished on (Modules/Guide/Dungeons.lua).
	foreverScanBuild = true,
	-- Menu v3 (2026-10-19): what the menu's switches turned off, to bring it back as it was (MenuSwitches.lua; the
	-- launchers module's). Cleared on a profile change, the setup's apply, a quick pick and a page's Reset.
	menuMemory = true,
	-- 2026-11-20: Farming's Show on map self-check verdict, "safe" or "taint" (Modules/Farming/Panel.lua CheckMapTaint).
	mapCheck = true,
}

-- A saved place (a dragged element's "point" / "...Point" setting), as a profile, an import or the SavedVariables
-- hand it over: the nine anchor names, numbers that are finite and on a screen. Every module keeps its own format
-- ({ x, y }, { "TOPLEFT", x, y }, { point, relPoint, x, y }, { point = , relativePoint = , x = , y = }); none nests.
ns.POINT_NAMES = {
	TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
	BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}
ns.PLACE_MAX = 8192 -- UIParent units: far past any screen at the smallest UI scale
local PLACE_FIELDS = { point = true, relativePoint = true, x = true, y = true }
function ns.PlaceNumber(value)
	return type(value) == "number" and value == value and value >= -ns.PLACE_MAX and value <= ns.PLACE_MAX
end
function ns.ValidPlace(value)
	if type(value) ~= "table" then return false end
	local count, numbers = 0, 0
	for k, v in pairs(value) do
		count = count + 1
		if count > 4 then return false end
		if not ((type(k) == "number" and k % 1 == 0 and k >= 1 and k <= 4) or PLACE_FIELDS[k]) then return false end
		if type(v) == "number" then
			if not ns.PlaceNumber(v) then return false end
			numbers = numbers + 1
		elseif type(v) == "string" then
			if not ns.POINT_NAMES[v] then return false end
		else
			return false
		end
	end
	return numbers == 2
end

-- Places that follow the screen (0.99.1; a friend's 21:9 importing Spookie's 16:9 setup found the swing bars and the
-- arrow slid sideways): a dragged element is kept from the nearest of the screen's left edge, its middle or its right
-- edge, so another screen width keeps it beside what it was beside. left and width in UIParent units. Returns the
-- column ("TOPLEFT", "TOP", "TOPRIGHT") and the x of the element's point of that name from the same point of UIParent.
function ns.ScreenColumn(left, width, screen)
	screen = screen or UIParent:GetWidth()
	width = width or 0
	local right = left + width
	local toLeft, toRight, toMiddle = left, screen - right, math.abs(left + width / 2 - screen / 2)
	if toLeft < toMiddle and toLeft <= toRight then return "TOPLEFT", left end
	if toRight < toMiddle then return "TOPRIGHT", right - screen end
	return "TOP", left + width / 2 - screen / 2
end
-- The element's left edge from the screen's left, back from a column and its x.
function ns.ColumnLeft(column, x, width, screen)
	screen = screen or UIParent:GetWidth()
	if column == "TOP" then return screen / 2 + x - width / 2 end
	if column == "TOPRIGHT" then return screen + x - width end
	return x
end

-- Places saved before 0.99.1 were all measured from the screen's left edge. Each module that kept one registers how
-- to bring it to its column (fit(value, settings, screen) -> the new value, or nil to leave it); once per account, at
-- login with the screen's real width, the live settings and every stored profile go through them. The same screen:
-- nothing moves on it, only how the place is kept changes (and so what Spookie's setup and an export carry).
ns.PlaceFits = {}
-- One modules table ({ [module id] = settings }, full or a difference), changed in place; returns how many it fitted.
-- docs/tools/makepreset.lua also runs it over the preset being replaced (Quality of life's base) at Spookie's width.
function ns.FitPlacesIn(modules, screen)
	if type(modules) ~= "table" then return 0 end
	local fitted = 0
	for _, f in ipairs(ns.PlaceFits) do
		local settings = modules[f.module]
		if type(settings) == "table" and settings[f.key] ~= nil then
			local ok, value = pcall(f.fit, settings[f.key], settings, screen)
			if ok and value ~= nil then settings[f.key] = value fitted = fitted + 1 end
		end
	end
	return fitted
end

function ns.FitOldPlaces(screen)
	if not SpookieUIDB or SpookieUIDB.placesFitted then return 0 end
	screen = screen or UIParent:GetWidth()
	if not (type(screen) == "number" and screen > 0) then return 0 end
	local fitted = 0
	local function Fit(modules) fitted = fitted + ns.FitPlacesIn(modules, screen) end
	Fit(SpookieUIDB.modules)
	for _, profile in pairs(type(SpookieUIDB.profiles) == "table" and SpookieUIDB.profiles or {}) do
		if type(profile) == "table" then Fit(profile.modules) end
	end
	-- Each character's kept UI (Setup's Original UI and Copy a character read it): its settings are a package's.
	for _, kept in pairs(type(SpookieUIDB.characterUI) == "table" and SpookieUIDB.characterUI or {}) do
		local pkg = type(kept) == "table" and kept.pkg
		local settings = type(pkg) == "table" and pkg.settings
		if type(settings) == "table" then Fit(settings.modules) end
	end
	SpookieUIDB.placesFitted = true
	return fitted
end

function ns.ResetModule(id)
	local def = ns.modules[id]
	local db = SpookieUIDB.modules[id]
	for key in pairs(db) do
		if not ns.RECORDS[key] then db[key] = nil end
	end
	MergeDefaults(db, ns.ResetDefaults(def))
	CallRefresh(id, db)
	-- What the menu's switches remember of this module would bring back values from before the Reset (MenuSwitches.lua,
	-- loaded later: looked up late).
	if ns.Menu and ns.Menu.ForgetModule then ns.Menu.ForgetModule(id) end
end
ns.MergeDefaults = MergeDefaults

-- Every module's missing keys (a new module, a new option) filled from the chosen setup's defaults; saved values win.
-- Runs at ADDON_LOADED (docs/harness/setupchoice.lua drives it too).
function ns.FillMissingSettings()
	for _, id in ipairs(ns.moduleOrder) do
		SpookieUIDB.modules[id] = SpookieUIDB.modules[id] or {}
		MergeDefaults(SpookieUIDB.modules[id], ns.ChosenDefaults(ns.modules[id]))
	end
end

-- One option back to its default (ns.ResetDefaults): a right-click on its row in the panel.
function ns.ResetOption(id, key)
	local value = ns.ResetDefaults(ns.modules[id])[key]
	if value ~= nil then ns.SetOption(id, key, CopyValue(value)) end
end

--------------------------------------------------------------------------------
-- Startup
--------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= addonName then return end
		self:UnregisterEvent("ADDON_LOADED")
		ns.freshInstall = SpookieUIDB == nil -- no saved settings yet
		SpookieUIDB = SpookieUIDB or {}
		SpookieUIDB.version = 1
		SpookieUIDB.modules = SpookieUIDB.modules or {}
		-- Settings a module gains later (a new module, a new option) are filled from the setup the player chose: Spookie's
		-- own defaults after "Spookie's setup", the neutral ones otherwise (2026-10-07: every wave 1-3 feature came up off
		-- on Spookie's own install, because the missing keys were always filled from neutral).
		local spookie = ns.SetupChoice() == "spookie"
		-- Split and retired switches (Migrations.lua) on the saved settings and every stored profile, once each, before
		-- the missing keys are filled: a key a split adds is derived from its master, not filled from a default.
		-- Each step is guarded inside (a failing profile stops neither the others nor the marks); this guard is for
		-- what is around them (a damaged SpookieUIDB.migrations).
		if ns.Migrations then ns.GuardCall("settings carry-over", ns.Migrations.RunAtLoad) end
		ns.FillMissingSettings()
		-- Once (0.74.0): the three modules wave 1 (0.73.0) added, which it filled from neutral on Spookie's own install get
		-- Spookie's defaults - only values still at their neutral setting, so nothing the player changed is touched.
		SpookieUIDB.migrations = SpookieUIDB.migrations or {}
		-- Once (0.80.0): the retired map switching's watchdog record goes (MapExtras.lua lost the switching).
		if not SpookieUIDB.migrations.mapNavGone080 then
			SpookieUIDB.migrations.mapNavGone080 = true
			local nav = SpookieUIDB.modules.navigation
			if type(nav) == "table" then nav.mapNavBlocked = nil end
		end
		-- Once (0.99.124): the map safe mode's saved switches go (the crash it hunted was fixed in 0.99.123).
		if ns.MapSurface and ns.MapSurface.ClearSafeOnce then ns.MapSurface.ClearSafeOnce() end
		if ns.MapSurface and ns.MapSurface.AnnounceOwnFrame then ns.MapSurface.AnnounceOwnFrame() end
		if spookie and not SpookieUIDB.migrations.spookieDefaults074 then
			SpookieUIDB.migrations.spookieDefaults074 = true
			for _, id in ipairs({ "reminders", "combatHelpers", "interface" }) do
				local def, db = ns.modules[id], SpookieUIDB.modules[id]
				if def and db and def.neutral and def.defaults then
					for key, value in pairs(def.defaults) do
						local neutral = def.neutral[key]
						if neutral ~= nil and type(value) ~= "table" and db[key] == neutral and value ~= neutral then db[key] = value end
					end
				end
			end
		end
		-- Profiles (Profiles.lua): once, today's settings become profile "Default" with the setup choice as its base.
		if ns.Profiles then
			local okProfiles, errProfiles = pcall(ns.Profiles.Migrate)
			if not okProfiles then ns.HandleError(errProfiles) Print("profiles could not be prepared: " .. tostring(errProfiles)) end
			-- Profiles kept as full copies stored as their difference from their base (Profiles.StoreAsDiffs). After
			-- Migrations.RunAtLoad above: the full copies are up to date first.
			local okDiffs, errDiffs = pcall(ns.Profiles.StoreAsDiffs)
			if not okDiffs then ns.HandleError(errDiffs) Print("profiles could not be stored as differences: " .. tostring(errDiffs)) end
			-- 0.99.124, once: a follower forked by a logout's layout read alone follows its main again.
			local okForks, errForks = pcall(ns.Profiles.RevertAutoForks)
			if not okForks then ns.HandleError(errForks) end
		end
	elseif event == "PLAYER_LOGIN" then
		-- Records kept under the cut "Name-Realm" move to the full name before a module reads one.
		local okKeys, errKeys = pcall(ns.MigrateCharacterKeys)
		if not okKeys then ns.HandleError(errKeys) Print("moving per-character records failed: " .. tostring(errKeys)) end
		-- Records the sessions without a realm name wrote under "My Character-", "" or "-Horde" move to the realm's keys
		-- (ns.RepairRealmKeysOnce): once per character, then after any session of its whose realm nothing knew.
		ns.GuardCall("realm keys", ns.RepairRealmKeysOnce)
		-- This character's profile in place before any module starts (Profiles.lua).
		if ns.Profiles then
			local okProfile, errProfile = pcall(ns.Profiles.Resolve, true)
			if not okProfile then ns.HandleError(errProfile) Print("this character's profile could not be applied: " .. tostring(errProfile)) end
		end
		-- Places measured from the left edge (before 0.99.1) to their column, with this screen's width, before a module
		-- places anything.
		local okPlaces, errPlaces = pcall(ns.FitOldPlaces)
		if not okPlaces then ns.HandleError(errPlaces) end
		-- The other faction's quests leave the quest data before any module reads it. The faction is known at login (a
		-- new Skyborne character picks one at creation); a character with neither keeps all of it.
		local faction = UnitFactionGroup("player")
		if faction == "Alliance" or faction == "Horde" then
			local okSide, errSide = pcall(ns.Data.PruneSide, ns.MySide())
			if not okSide then ns.HandleError(errSide) Print("the other faction's quests could not be set aside: " .. tostring(errSide)) end
		end
		-- A module with Start is built only when active (ns.EnsureStarted, inside CallRefresh), then refreshed; the
		-- others start through OnEnable as before.
		for _, id in ipairs(ns.moduleOrder) do
			local def = ns.modules[id]
			if def.Start then
				CallRefresh(id, SpookieUIDB.modules[id])
			elseif def.OnEnable and not ns.WrongClass(def) then
				local ok, err = pcall(def.OnEnable, SpookieUIDB.modules[id])
				if not ok then
					ns.HandleError(err)
					Print(("module '%s' failed to start: %s"):format(id, tostring(err)))
				end
			end
		end
		-- What the switches that take effect only after a /reload were at login: the options window's reload bar
		-- compares against it (Features.lua F.PendingReload).
		if ns.Features and ns.Features.Snapshot then
			local okSnapshot, errSnapshot = pcall(ns.Features.Snapshot)
			if not okSnapshot then ns.HandleError(errSnapshot) Print("the feature list could not be read: " .. tostring(errSnapshot)) end
		end
		Print("v" .. ns.VERSION .. " loaded. Type /spookie for options.")
		if ns.Setup then ns.Setup.MaybeShow() end -- the first run on this character
	end
end)

--------------------------------------------------------------------------------
-- Slash commands
--------------------------------------------------------------------------------

-- /spookie <word>: one registry (quality audit 2026-10-08: five modules wrapped SlashCmdList.SPOOKIEUI in turn, and any
-- word nobody knew opened the options). A module registers its own words in its own file:
--   ns.Slash.Register("bag", fn, "the Sleeping Bag window")              /spookie bag
--   ns.Slash.Probe("runs", fn, "what the dungeon runs know", "runsprobe")  /spookie probe runs (and the old /spookie runsprobe)
-- fn(rest): rest is what was typed after the word (probe: after its name), trimmed, as typed (not lower-cased).
-- /spookie alone opens the options; /spookie help lists every command, /spookie probe every probe; a word nobody
-- registered says so. docs/harness/lint.lua fails a SlashCmdList.SPOOKIEUI assigned anywhere but here.
local Slash = { commands = {}, order = {}, probes = {}, probeOrder = {} }
ns.Slash = Slash

-- help: the line /spookie help shows (nil: not listed); usage: what may follow the word ("<item ID>").
function Slash.Register(cmd, fn, help, usage)
	cmd = cmd:lower()
	if not Slash.commands[cmd] then Slash.order[#Slash.order + 1] = cmd end
	Slash.commands[cmd] = { fn = fn, help = help, usage = usage }
end

-- Another word for a registered command (not listed in help).
function Slash.Alias(alias, cmd)
	local entry = Slash.commands[cmd:lower()]
	if entry then Slash.commands[alias:lower()] = { fn = entry.fn, alias = cmd } end
end

-- A read-only report under /spookie probe <name>; aliases: the top-level words it had before (kept working, unlisted).
function Slash.Probe(name, fn, help, ...)
	name = name:lower()
	if not Slash.probes[name] then Slash.probeOrder[#Slash.probeOrder + 1] = name end
	Slash.probes[name] = { fn = fn, help = help }
	for i = 1, select("#", ...) do
		local alias = select(i, ...):lower()
		Slash.commands[alias] = { fn = fn, alias = "probe " .. name }
	end
end

local function Run(label, entry, rest)
	local ok, err = pcall(entry.fn, rest or "")
	if not ok then
		ns.HandleError(err)
		Print(label .. " failed: " .. tostring(err))
	end
end

-- what = "probe": the probes; else the commands.
function Slash.Help(what)
	if what == "probe" then
		Print("probes (read only, for bug reports) - /spookie probe <name>:")
		for _, name in ipairs(Slash.probeOrder) do
			local entry = Slash.probes[name]
			DEFAULT_CHAT_FRAME:AddMessage(("  |cff2dc3e0%s|r  %s"):format(name, entry.help or ""))
		end
		return
	end
	Print("commands - /spookie <command> (or /sui):")
	for _, cmd in ipairs(Slash.order) do
		local entry = Slash.commands[cmd]
		if entry.help then
			DEFAULT_CHAT_FRAME:AddMessage(("  |cff2dc3e0%s|r%s  %s"):format(cmd, entry.usage and (" " .. entry.usage) or "", entry.help))
		end
	end
	DEFAULT_CHAT_FRAME:AddMessage("  |cff2dc3e0probe|r <name>  read-only reports for bug reports (/spookie probe lists them)")
end

function Slash.Dispatch(msg)
	msg = type(msg) == "string" and msg or ""
	local word, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	word = (word or ""):lower()
	if word == "" then
		ns.Panel.Toggle()
		return
	end
	if word == "probe" or word == "probes" then
		local name, after = rest:match("^(%S*)%s*(.-)$")
		name = (name or ""):lower()
		local entry = Slash.probes[name]
		if name == "" then
			Slash.Help("probe")
		elseif entry then
			Run("/spookie probe " .. name, entry, after)
		else
			Print(('unknown probe "%s" — /spookie probe'):format(name))
		end
		return
	end
	local entry = Slash.commands[word]
	if entry then
		Run("/spookie " .. word, entry, rest)
	else
		Print(('unknown command "%s" — /spookie help'):format(word))
	end
end

-- /rl: the game has no short form of /reload.
SLASH_SPOOKIERELOAD1 = "/rl"
SlashCmdList["SPOOKIERELOAD"] = function() ReloadUI() end

-- /dng: /spookie dungeon, the dungeon run window back after its Close (the user 2026-12-19: "...");
-- /dng reset: its stats start over
SLASH_SPOOKIEDUNGEON1 = "/dng"
SlashCmdList["SPOOKIEDUNGEON"] = function(msg) Slash.Dispatch("dungeon " .. (type(msg) == "string" and msg or "")) end

-- /kb: SpookieUI's own keybind mode (0.99.60, UI/KeybindMode.lua), opened and closed again. Blizzard's Quick Keybind
-- Mode is never opened from here (0.80.0): QuickKeybindFrame:Show() from addon code runs its OnShow tainted, which
-- shows every action button's grid (ShowAllActionButtonGrids, the ExtraAbilityContainer) and leaves those fields
-- tainted until a reload (rulebook "Blizzard windows: opened by the player, never from addon code").
SLASH_SPOOKIEKEYBIND1 = "/kb"
SlashCmdList["SPOOKIEKEYBIND"] = function()
	if ns.KeybindMode then
		local ok, err = pcall(ns.KeybindMode.Toggle)
		if not ok then ns.HandleError(err) end
	else
		ns.Print("Quick Keybind Mode: Esc > Options > Keybindings > Quick Keybind Mode.")
	end
end

-- What a module offers lives with it where it can (ns.Slash.Register in its own file); these reach modules through ns
-- at the moment they run, so a module that is not loaded says so.
local function Missing(what) return function() Print(what .. " is not loaded.") end end
local function Need(value, what) if value then return true end Missing(what)() return false end

Slash.Register("help", function() Slash.Help() end, "this list")
Slash.Register("options", function() ns.Panel.Toggle() end, "the options window (also /spookie alone)")
Slash.Alias("config", "options")
Slash.Register("version", function()
	local version, build, _, interface = GetBuildInfo()
	Print(("v%s | client %s (%s), Interface %s"):format(ns.VERSION, tostring(version), tostring(build), tostring(interface)))
	if ns.CastTimer and ns.CastTimer.measuredPad then
		Print(("cast timer: the client reserves %.2f units per outlined glyph, %.2f per space"):format(ns.CastTimer.measuredPad, ns.CastTimer.measuredSpacePad or 0))
	end
	if ns.CastTimer and ns.CastTimer.FitTest then
		-- castbar v3: whether IsTruncated on the hidden copy of a (secret) spell name chooses the line's layout
		local works = ns.CastTimer.FitTest()
		Print("cast text: " .. (works == nil and "no cast with a target seen yet" or works and "spell names fit by IsTruncated" or "IsTruncated unusable, spell names always capped"))
	end
end, "SpookieUI's and the client's version")
Slash.Register("new", function()
	-- the What's new page (UI/WhatsNew.lua)
	if ns.WhatsNew and ns.WhatsNew.Open then ns.WhatsNew.Open() else ns.Panel.Toggle() end
end, "What's new")
Slash.Alias("news", "new")
Slash.Register("profiles", function()
	if ns.Panel and ns.Panel.ShowPage then ns.Panel.ShowPage("profiles") end
end, "the Profiles page")
Slash.Alias("profile", "profiles")
Slash.Register("move", function()
	-- the one move mode (UI/MoveMode.lua), or closes it
	if ns.MoveMode then ns.MoveMode.Toggle() end
end, "move mode: drag SpookieUI's elements (again to close)")
Slash.Register("test", function()
	if Need(ns.TestMode, "the nameplate test mode") then ns.TestMode.Toggle() end
end, "nameplate test mode on or off")
Slash.Register("search", function(rest)
	-- /spookie search castbar: the options search's best results in chat, to check its ranking
	if ns.Search then ns.Search.Print(rest) end
end, "the options search's best results in chat", "<words>")
Slash.Register("export", function()
	if Need(ns.SimExport, "the sim export") then ns.SimExport.Show() end
end, "your character as a string for the simulator")
Slash.Register("motion", function(rest)
	-- /spookie motion 0.25: every SpookieUI animation at a quarter speed, to see where it starts and how it moves.
	local speed = tonumber(rest:match("^([%d%.]+)"))
	if speed and speed > 0 and speed <= 1 then
		ns.Motion.speed = speed
		Print(("animations at %d%% speed%s."):format(math.floor(speed * 100 + 0.5), speed < 1 and " (/spookie motion 1 for normal)" or ""))
	else
		Print("/spookie motion 0.25 (or 0.1, 0.5) slows every SpookieUI animation; /spookie motion 1 is normal speed.")
	end
end, "every animation slowed down (1 = normal speed)", "<0.1-1>")
Slash.Register("scan", function(rest)
	-- /spookie scan reset: forget our own 15-minute timer (the server keeps its own and may still say no).
	if rest:lower():match("^(%S+)") == "reset" then
		if ns.Auction and ns.Auction.ResetTimer then ns.Auction.ResetTimer() end
	elseif ns.Auction and ns.Auction.StartScan then
		ns.Auction.StartScan()
	end
end, "a full Auction House scan; reset forgets the 15-minute timer", "[reset]")
Slash.Register("bank", function()
	-- the bank view (what the bank held at the last visit; also the button in the bag window)
	if Need(ns.BankView, "the bank view") then ns.BankView.Toggle() end
end, "the bank view (what your bank held at the last visit)")
Slash.Register("spellbook", function(rest)
	-- the classic spellbook (any time); "probe" prints its art, keys, combat and rank facts
	if not Need(ns.ClassicSpellbook, "the classic spellbook") then return end
	if rest:lower():match("^(%S+)") == "probe" then ns.ClassicSpellbook.Probe() else ns.ClassicSpellbook.Toggle("spell") end
end, "the classic spellbook")
Slash.Register("books", function()
	-- (or /books, or its key binding): the Library Books board, open or closed (Modules/Guide/LibraryBooks.lua)
	if Need(ns.LibraryBooks and ns.LibraryBooks.Toggle, "the Library Books guide") then ns.LibraryBooks.Toggle() end
end, "the Library Books board (also /books)")
Slash.Register("intro", function()
	-- every first-run introduction (UI/Hook.lua) shows again the next time its window opens
	if ns.Hook then ns.Hook.Reset() Print("every introduction shows again the next time its window opens.") end
end, "every first-run introduction shows again")
Slash.Register("macros", function()
	-- the smart macros - each row, its macro (by the #spookie mark), what it uses, the writes done
	-- (Modules/Bars/SmartMacros.lua); read only
	if Need(ns.SmartMacros, "the macros module") then ns.SmartMacros.Report() end
end, "the smart macros in chat: each row, its macro, what it uses")
Slash.Register("selftest", function(rest)
	-- [all | group | id | wave N | list | report | stop]: the in-game self-test (UI/SelfTest.lua)
	if Need(ns.SelfTest, "the self-test") then ns.SelfTest.Command(rest) end
end, "the in-game self-test with screenshots", "[all | group | id | wave N | list | report | stop]")
Slash.Register("errors", function()
	if Need(ns.ShowErrors, "the error list") then ns.ShowErrors() end
end, "SpookieUI's errors this session, to copy")
Slash.Register("atlas", function(rest)
	-- /spookie atlas VignetteKill: whether this client knows an atlas (names as typed - not lowercased), before a map pin
	-- or a frame relies on it. Forever lacks some retail ones; a missing one leaves nothing to see.
	local name = rest:match("^(%S+)")
	if not name then
		Print("/spookie atlas <name>: whether the client has that atlas, e.g. /spookie atlas Mailbox")
		return
	end
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	if type(info) == "table" then
		local file = info.filename or info.file
		Print(("atlas %s: yes, %sx%s%s"):format(name, tostring(info.width), tostring(info.height), file and (" | file " .. tostring(file)) or ""))
	else
		Print(("atlas %s: not on this client"):format(name))
	end
end, "whether the client has an atlas", "<name>")

-- Probes: read-only reports for bug reports, under /spookie probe <name>; the names they had before 0.80.0 still work.
Slash.Probe("map", function()
	if ns.MapReport then ns.MapReport() end
end, "the map you look at and its places", "map")
Slash.Probe("sell", function()
	-- for each item in the open Sell popup, why it got the price it has (live rows, versions)
	if ns.Auction and ns.Auction.SellWhy then ns.Auction.SellWhy() end
end, "why each item in the open Sell popup got its price", "sellwhy")
Slash.Probe("ah", function(rest)
	-- 14167: how Forever's AH answers searches for one item (keys, rows per key), for bug reports; "post": the Sell post
	-- queue's state (pending, throttle, the last Post call, the last events); nothing: the full scan's and Deals' facts
	-- (ReplicateItems, auto confirm, delivery).
	if rest:lower():match("^post") then
		if ns.Auction and ns.Auction.PostProbe then ns.Auction.PostProbe() end
		return
	end
	if ns.Auction and ns.Auction.Probe then
		ns.Auction.Probe(tonumber(rest:match("^(%d+)")))
	else
		Print("/spookie probe ah <item ID>, with the Auction House open.")
	end
end, "Auction House searches for one item [item ID], or the post queue [post]", "ahprobe")
Slash.Probe("petbar", function()
	-- the extra pet bar - where it is anchored, its slots, what each click runs, the last drop
	if Need(ns.ExtraPetBar, "the extra pet bar") then ns.ExtraPetBar.Probe() end
end, "the extra pet bar: anchor, slots, clicks", "petbar")
Slash.Probe("aura", function()
	-- Blizzard's aura rows on the target, focus and target of target - what draws them, what Buffs and debuffs did to
	-- hide them, and whether Blizzard set them back
	if Need(ns.UnitAuras and ns.UnitAuras.Probe, "buffs and debuffs") then ns.UnitAuras.Probe() end
end, "Blizzard's aura rows on target, focus and target of target", "auraprobe")
Slash.Probe("lfg", function()
	-- the Dungeon quests tab in the Looking For Group window - art found, sizes, fonts
	if Need(ns.DungeonFinder and ns.DungeonFinder.Probe, "the dungeon guide") then ns.DungeonFinder.Probe() end
end, "the Dungeon quests tab: art, sizes, fonts", "lfgprobe")
Slash.Probe("gear", function()
	-- what the client tells of item stats (GetItemStats / GetItemStatDelta) for the gear worn and a dungeon drop - the
	-- "For me" upgrade view depends on it
	if Need(ns.DungeonLoot and ns.DungeonLoot.GearProbe, "the dungeon guide") then ns.DungeonLoot.GearProbe() end
end, "item stats as the client gives them (For me)", "gearprobe")
Slash.Probe("legacy", function()
	-- the account's Legacy trees as C_Traits reads them; confirms the readings that turn the Frequent Flier / Reagent
	-- Economy adjustments on (Modules/Character/Legacy.lua)
	if Need(ns.Legacy and ns.Legacy.Probe, "the Legacy reader") then ns.Legacy.Probe() end
end, "the account's Legacy trees", "legacyprobe")
Slash.Probe("train", function(rest)
	-- [direct]: the learn panel, the trainer window and Update bars' plan (Modules/Training/Training.lua)
	if Need(ns.TrainingProbe, "the Training module") then ns.TrainingProbe((rest or ""):lower():match("^(%S+)")) end
end, "the learn panel, the trainer window and Update bars [direct]", "trainprobe")
Slash.Probe("taint", function()
	-- which fields of Blizzard's action bars and buttons are tainted, and by whom (issecurevariable;
	-- Modules/Training/Bars.lua). Read only, any time.
	if Need(ns.TrainingBars and ns.TrainingBars.TaintProbe, "the Training module") then ns.TrainingBars.TaintProbe() end
end, "which action bar fields are tainted, and by whom", "taintprobe")
Slash.Probe("bags", function()
	-- what B is bound to, which bags are open, the reagent bag's slots (the reagent bag option)
	if Need(ns.BagsReport, "the quality of life module") then ns.BagsReport() end
end, "what B is bound to, which bags are open, the reagent bag", "bags")
Slash.Probe("range", function()
	-- every range check's raw answer for the current target and the distance it gives
	if Need(ns.SwingTimer and ns.SwingTimer.RangeProbe, "the swing timer") then ns.SwingTimer.RangeProbe() end
end, "every range check's answer for your target", "rangeprobe")
Slash.Probe("threat", function(rest)
	-- [watch | orb]: what the game gives the threat meter for your target - every group member's
	-- UnitDetailedThreatSituation with what is secret, the secret display path tested, a verdict (readable, secret,
	-- hidden); "watch" samples it once a second for 20 s and counts the threat events (Modules/Combat/Threat.lua);
	-- the threat orb's readings come with it, "orb" gives them alone (Modules/UnitFrames/ThreatOrb.lua)
	if Need(ns.Threat and ns.Threat.Probe, "the threat meter") then ns.Threat.Probe(rest:lower():match("^(%S+)")) end
end, "what the game tells of threat on your target [watch | orb]", "threatprobe")
Slash.Probe("petknown", function(rest)
	-- [ability]: for each pet ability rank, what each source says it is learned (the game's spell checks on the Beast
	-- Training spell, Beast Training's list, your mark, the pet's spell book)
	if Need(ns.HunterPetsKnownReport, "the hunter pets guide") then ns.HunterPetsKnownReport(rest) end
end, "which pet ability ranks count as learned, by source [ability]", "petknown")
Slash.Probe("rare", function(rest)
	-- [mark]: units in sight (GUID, npc id, raid mark - secret or not), vignettes and the nameplate distance, to check
	-- the rare alert and the skull in the game; "mark" also tries a skull on the target
	if Need(ns.Rares and ns.Rares.Probe, "the rare mobs layer") then ns.Rares.Probe(rest:lower():match("^(%S+)")) end
end, "units, vignettes and marks in sight for the rare alert [mark]", "rareprobe")
Slash.Probe("prof", function()
	-- Blizzard's Professions window and trade-skill answers on Forever, read only (wave 9: Modules/Professions/Probe.lua)
	-- - window and form geometry, the side tabs, unlearned recipes listed, a trainer's service order, the cast time, the
	-- Create All amount, whether the recipe-selected event fires
	if Need(ns.Professions and ns.Professions.Probe, "the professions module") then ns.Professions.Probe() end
end, "Blizzard's Professions window and trade-skill answers", "profprobe")

SLASH_SPOOKIEUI1 = "/spookie"
SLASH_SPOOKIEUI2 = "/sui"
SlashCmdList["SPOOKIEUI"] = Slash.Dispatch
