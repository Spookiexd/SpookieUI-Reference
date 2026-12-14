-- Game settings (CVars) that a SpookieUI option sets for the player, with the player's own value kept so it can be put
-- back: SpookieUI > Performance (every row is one such setting), Quality of life > Interface (tutorials) and Quality
-- of life > Quests (the quest glow, owner "questGlow").
--
-- The backup lives in SpookieUIDB.cvarBackup[name] = { was = the player's value, set = ours, owner = module id }: in
-- the SavedVariables, so a crash or a lost session does not lose it. Each owner reconciles its whole list on every
-- Refresh (login included): a row that is on gets its value (the player's value backed up the first time), a row that
-- is off - or a backup no row of the owner claims any more - gets the player's value back. That reconcile is the
-- "crash heal": a backup left behind by a session that ended before it could restore is restored at the next login.
-- A value the player changed by hand after we set ours is left alone on restore (only the backup is dropped), and is
-- not overwritten by a reconcile either: the owner hears of it (CV.Watch) and unticks its row.
-- Combat > Helpers keeps ClipCursor here too (owner "combatHelpers", applied and restored by itself, never reconciled):
-- the backup survives a page Reset or the setup in combat.
-- Nothing is written in combat (some CVars are protected there): the reconcile waits for PLAYER_REGEN_ENABLED.
local _, ns = ...

local CV = {}
ns.CVarBackup = CV

local issecret = issecretvalue or function() return false end
local Guard = ns.Guard("game settings")

local function Store()
	if type(SpookieUIDB) ~= "table" then return {} end
	if type(SpookieUIDB.cvarBackup) ~= "table" then SpookieUIDB.cvarBackup = {} end
	return SpookieUIDB.cvarBackup
end
CV.Store = Store

-- The CVar's value as a string, or nil when the client has no such CVar (or answers a secret).
function CV.Read(name)
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	local ok, value = pcall(get, name)
	if not ok or issecret(value) or value == nil then return nil end
	return tostring(value)
end

-- Two values of one CVar the same: as text, or as numbers ("30" and "30.000").
local function SameValue(a, b)
	if a == b then return true end
	local x, y = tonumber(a), tonumber(b)
	return x ~= nil and x == y
end
CV.Same = SameValue -- Package.lua reads it under this name

local function Write(name, value)
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local ok = pcall(set, name, tostring(value))
	return ok
end

-- true when the client knows the CVar (the Performance rows that are missing on this client are left off).
function CV.Exists(name) return CV.Read(name) ~= nil end

-- Our value on: the player's value is backed up the first time. Returns whether it is now ours; false, "changed" when
-- the player changed it (in Blizzard's settings) since we set ours: their value stays, the backup is dropped, and the
-- owner unticks its row (CV.Watch).
function CV.Apply(owner, name, value)
	value = tostring(value)
	local now = CV.Read(name)
	if now == nil then return false end
	local store = Store()
	local entry = store[name]
	-- The client's own default is read as the client resetting it (a cold start that does not keep the CVar, as the
	-- camera zoom did before build 70009), not as the player's change: ours is written again (reviewer, 0.94.0).
	local default = GetCVarDefault and select(2, pcall(GetCVarDefault, name))
	local reset = default ~= nil and SameValue(now, default)
	if type(entry) == "table" and entry.set ~= nil and not SameValue(now, entry.set) and not SameValue(now, value) and not reset then
		store[name] = nil
		return false, "changed"
	end
	if type(entry) ~= "table" then
		entry = { was = now, owner = owner }
		store[name] = entry
	end
	entry.set = value
	if not SameValue(now, value) then Write(name, value) end
	return true
end

-- The player's value back (unless they changed it by hand since), and the backup dropped.
function CV.Restore(name)
	local store = Store()
	local entry = store[name]
	if not entry then return end
	local now = CV.Read(name)
	if type(entry) == "table" and now ~= nil and entry.was ~= nil and SameValue(now, entry.set) and not SameValue(now, entry.was) then Write(name, entry.was) end
	store[name] = nil
end

-- owner -> function(names): told which of its CVars the player changed since we set them (a list, after a reconcile).
local watchers = {}
function CV.Watch(owner, fn) watchers[owner] = fn end

-- What a backup holds: the player's value, or nil.
function CV.Was(name)
	local entry = Store()[name]
	return entry and entry.was or nil
end

-- "on" / "off" for a 0/1 setting, else the value itself (the Performance page's "was ..." notes).
function CV.Describe(value)
	if value == "0" then return "off" end
	if value == "1" then return "on" end
	return value and tostring(value) or "?"
end

-- The reconcile: wanted = { [name] = value } for the rows that are on. Everything else this owner backed up goes back.
-- In combat it waits (the latest wanted list wins).
local pending = {}
local waiter = CreateFrame("Frame")
function CV.Reconcile(owner, wanted)
	if InCombatLockdown() then
		pending[owner] = wanted
		waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	pending[owner] = nil
	local changed
	for name, value in pairs(wanted) do
		local _, why = CV.Apply(owner, name, value)
		if why == "changed" then changed = changed or {} changed[#changed + 1] = name end
	end
	local store = Store()
	local drop = {}
	for name, entry in pairs(store) do
		if type(entry) ~= "table" then
			drop[#drop + 1] = name
		elseif entry.owner == owner and wanted[name] == nil then
			drop[#drop + 1] = name
		end
	end
	for _, name in ipairs(drop) do
		if type(store[name]) == "table" then CV.Restore(name) else store[name] = nil end
	end
	if changed and watchers[owner] then watchers[owner](changed) end
	return true
end

waiter:SetScript("OnEvent", Guard(function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	local queued = pending
	pending = {}
	for owner, wanted in pairs(queued) do CV.Reconcile(owner, wanted) end
end))
