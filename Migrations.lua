-- Migrations (docs/plans/2026-10-12-modules-menus-rest.md, decision D2): one way to carry settings over whenever a
-- default or a key changes, so a setting the player chose, an old profile string, a UI package and the shipped preset
-- all mean after the change what they meant before it.
--
-- Two kinds of record, both registered at file scope by the file that makes the change:
--   M.Split(spec)                  a feature gets a switch of its own: a master switch splits, or retires.
--   M.DefaultChanged(ver, base, module, key, oldValue)   a default changed: a difference written before ver means the
--                                  old value where it leaves the key out. base "qol": Quality of life's defaults are the
--                                  shipped preset over Off's, so docs/tools/makepreset.lua writes every change of them
--                                  (a neutral or "all" change it falls back to included) into the preset's qolHistory,
--                                  registered by Package.lua; a qol difference takes qol entries only.
--
-- Split spec:
--   id = "orbSplit",               unique; what SpookieUIDB.migrations.splits remembers as done
--   ver = "0.89.0",                the version that ships it
--   module = "unitFrames",         where master, gated and new keys live
--   master = "enabled",            the switch it splits off (nil: a copy-only split)
--   masterOff = false,             the master's off value (default false)
--   masterDefaults = { spookie = v, neutral = v, qol = v },   required with a master: its default per base just before
--                                  this split, frozen. A difference that leaves the master out meant its default when it
--                                  was written: the oldest history entry of the master after that version, else this.
--   retire = true,                 the master key goes away
--   gated = { key = offValue },    keys that meant nothing while the master was off: they get offValue then
--   new = { key = { on = v, off = v } },        keys that did not exist, derived from the master
--   oldDefaults = { spookie = { key = v }, neutral = { key = v }, qol = { key = v } },   the gated keys' defaults
--                                  before this split, frozen per base (a base left out: nothing filled for it, unless
--                                  the master's default there is off: then today's defaults are written out)
--   copy = { { from = { module, key }, to = { module, key }, map = function(value, fromTable) return value end } }
--   reset = { key, ... },          keys of the module whose saved value goes, after the copies: today's default applies
--                                  (none: the key is gone). For a key whose meaning changed, or one no option reads
--                                  any more. A changed default needs no history entry then: what was saved before is
--                                  not carried over at all.
--
-- Two ways to apply:
--   M.ApplyLive(modules, skip)     full tables (the live settings, stored full-copy profiles). RunAtLoad runs its
--                                  steps at ADDON_LOADED before the missing keys are filled, once per split, each guarded.
--   M.ApplyDiff(modules, base, ver)   differences from a base (profile strings, packages, the preset), written by ver.
--                                  Returns a copy; never changes what it was given.
--
-- No frames, no events. Profiles.lua loads after this file: ns.Profiles is reached at run time only.

local _, ns = ...

local M = {}
ns.Migrations = M

-- What a difference without a version reads as: the last version before any migration existed.
M.FIRST = "0.88.3"

local splits, history = {}, {}
local splitIds = {}
local splitsSorted, historySorted = true, true
local serial = 0 -- registration order: the tie-break between records of one version

local Copy = ns.Copy -- Core.lua: a deep copy, anything but a table as it is

-- -1, 0, 1 as version a is older, the same, newer than b (Profiles.CompareVersions; 0 before Profiles.lua is there).
function M.Compare(a, b)
	local P = ns.Profiles
	if not (P and P.CompareVersions) then return 0 end
	return P.CompareVersions(a, b)
end

-- Records in version order; the same version keeps the order they were registered in.
local function ByVersion(list)
	table.sort(list, function(x, y)
		local c = M.Compare(x.ver, y.ver)
		if c ~= 0 then return c < 0 end
		return x.n < y.n
	end)
end
local function Splits()
	if not splitsSorted then ByVersion(splits) splitsSorted = ns.Profiles ~= nil end -- unsorted until versions compare
	return splits
end
local function History()
	if not historySorted then ByVersion(history) historySorted = ns.Profiles ~= nil end
	return history
end

local function IsVersion(text)
	return type(text) == "string" and text:match("^%d+%.%d+%.%d+$") ~= nil
end

local function Base(value) return (value == "spookie" or value == "qol") and value or "neutral" end

--------------------------------------------------------------------------------
-- Registering
--------------------------------------------------------------------------------

function M.Split(spec)
	assert(type(spec) == "table", "Migrations.Split: no spec")
	assert(type(spec.id) == "string" and spec.id ~= "", "Migrations.Split: no id")
	assert(not splitIds[spec.id], "Migrations.Split: id registered twice: " .. spec.id)
	assert(IsVersion(spec.ver), "Migrations.Split " .. spec.id .. ": ver is not a version")
	assert(type(spec.module) == "string", "Migrations.Split " .. spec.id .. ": no module")
	local copies = {}
	for i, c in ipairs(spec.copy or {}) do
		assert(type(c.from) == "table" and type(c.to) == "table", "Migrations.Split " .. spec.id .. ": copy " .. i .. " needs from and to")
		assert(c.map == nil or type(c.map) == "function", "Migrations.Split " .. spec.id .. ": copy " .. i .. " map is not a function")
		copies[i] = { from = { c.from[1], c.from[2] }, to = { c.to[1], c.to[2] }, map = c.map }
	end
	for key, values in pairs(spec.new or {}) do
		assert(type(values) == "table" and values.on ~= nil and values.off ~= nil, "Migrations.Split " .. spec.id .. ": new." .. tostring(key) .. " needs on and off")
	end
	for i, key in ipairs(spec.reset or {}) do
		assert(type(key) == "string", "Migrations.Split " .. spec.id .. ": reset " .. i .. " is not a key")
	end
	assert(spec.master ~= nil or (next(spec.gated or {}) == nil and next(spec.new or {}) == nil and not spec.retire),
		"Migrations.Split " .. spec.id .. ": gated, new and retire need a master")
	if spec.master ~= nil then
		local md = spec.masterDefaults
		assert(type(md) == "table" and md.spookie ~= nil and md.neutral ~= nil and md.qol ~= nil,
			"Migrations.Split " .. spec.id .. ": masterDefaults needs the master's spookie, neutral and qol default")
	end
	serial = serial + 1
	local entry = {
		id = spec.id, ver = spec.ver, module = spec.module, master = spec.master, retire = spec.retire == true,
		masterOff = spec.masterOff, masterDefaults = Copy(spec.masterDefaults or {}),
		gated = Copy(spec.gated or {}), new = Copy(spec.new or {}), oldDefaults = Copy(spec.oldDefaults or {}), copy = copies,
		reset = Copy(spec.reset or {}),
		n = serial,
	}
	splits[#splits + 1] = entry
	splitIds[entry.id] = entry
	splitsSorted = false
	return entry
end

function M.DefaultChanged(ver, base, module, key, oldValue)
	assert(IsVersion(ver), "Migrations.DefaultChanged: ver is not a version")
	assert(base == "spookie" or base == "neutral" or base == "qol" or base == "all", "Migrations.DefaultChanged: base must be spookie, neutral, qol or all")
	assert(type(module) == "string" and type(key) == "string", "Migrations.DefaultChanged: module and key are strings")
	assert(oldValue ~= nil, "Migrations.DefaultChanged: no old value")
	serial = serial + 1
	history[#history + 1] = { ver = ver, base = base, module = module, key = key, old = Copy(oldValue), n = serial }
	historySorted = false
end

-- A feature that shipped off under a setup and is on there from ver (the user, 2026-12-09: a new feature comes on for
-- everyone who has a profile, nothing to see or do). keys = { key = its off value }. A saved off value goes, so today's
-- default of the profile's setup applies (on under Spookie's and Quality of life, off under Off); any other saved value
-- stays. Two steps, as a split copies only into a key that is not there (the mana spark's 0.99.404 pair): the value
-- moves aside and the key resets, then it comes back unless it was off. The module sets the new default itself
-- (defaults / qolDefaults); the reset is what covers the changed default (no history entry).
function M.NowOn(ver, module, keys)
	assert(IsVersion(ver), "Migrations.NowOn: ver is not a version")
	assert(type(module) == "string" and type(keys) == "table", "Migrations.NowOn: module and keys")
	local names = {}
	for key in pairs(keys) do names[#names + 1] = key end
	table.sort(names)
	local aside, back, was = {}, {}, {}
	for i, key in ipairs(names) do
		local off = keys[key]
		aside[i] = { from = { module, key }, to = { module, key .. "Was" } }
		back[i] = { from = { module, key .. "Was" }, to = { module, key },
			map = function(value) if value == off then return nil end return value end }
		was[i] = key .. "Was"
	end
	local id = module .. "NowOn" .. (ver:gsub("%.", ""))
	M.Split({ id = id .. "Aside", ver = ver, module = module, copy = aside, reset = names })
	M.Split({ id = id .. "Back", ver = ver, module = module, copy = back, reset = was })
end

-- The registered records, read only (the harness and the self-tests look).
function M.SplitById(id) return splitIds[id] end
function M.Records() return Splits(), History() end -- in version order
function M.Count() return #splits, #history end

-- Removes the history records of one version and base (the harness holds Quality of life's picks out, Data/QolPicks.lua).
function M.ForgetHistory(ver, base)
	for i = #history, 1, -1 do
		if history[i].ver == ver and history[i].base == base then table.remove(history, i) end
	end
	historySorted = false
end

-- Removes a split or history records by module: the harness registers synthetic ones and must leave nothing behind.
function M.Forget(module)
	for i = #splits, 1, -1 do
		if splits[i].module == module then
			splitIds[splits[i].id] = nil
			table.remove(splits, i)
		end
	end
	for i = #history, 1, -1 do
		if history[i].module == module then table.remove(history, i) end
	end
end

--------------------------------------------------------------------------------
-- Steps
--------------------------------------------------------------------------------

local function IsOff(spec, value)
	if spec.masterOff == nil then return value == false end
	return value == spec.masterOff
end

-- copy: a target key still missing gets map(source) when the source is there. modules may gain the target's table.
local function RunCopies(spec, modules)
	for _, c in ipairs(spec.copy) do
		local source = modules[c.from[1]]
		local value
		if type(source) == "table" then value = source[c.from[2]] end -- not "and ... or nil": false is a value to copy
		if value ~= nil then
			local target = modules[c.to[1]]
			if target == nil then
				target = {}
				modules[c.to[1]] = target
			end
			if type(target) == "table" and target[c.to[2]] == nil then
				local mapped = Copy(value)
				if c.map then mapped = c.map(mapped, source) end
				if mapped ~= nil then target[c.to[2]] = Copy(mapped) end
			end
		end
	end
end

-- new keys from the master, the gated keys' off values while it is off. onlyMissing: the master was left out (read
-- from its default), so a gated key the difference does say is kept - and a second pass over a result, where a retired
-- master is always left out, changes nothing.
local function FromMaster(spec, t, off, onlyMissing)
	for key, values in pairs(spec.new) do
		if t[key] == nil then
			if off then t[key] = Copy(values.off) else t[key] = Copy(values.on) end
		end
	end
	if off then
		for key, value in pairs(spec.gated) do
			if not onlyMissing or t[key] == nil then t[key] = Copy(value) end
		end
	end
end

-- A history entry that speaks for a difference from this base. Quality of life's defaults are the preset over Off's:
-- every change of them, a neutral or "all" change they fall back to included, is in the preset's qolHistory (qol
-- entries), so a qol difference takes qol entries only - an "all" change of a key the preset sets never reached it.
local function Applies(entry, base)
	if base == "qol" then return entry.base == "qol" end
	return entry.base == base or entry.base == "all"
end
M.Applies = Applies

-- The master's value in a difference written by ver that leaves it out: its default then - the oldest change of it
-- after ver up to the split (the history), else the split's frozen default.
local function MasterAt(spec, base, ver)
	for _, entry in ipairs(History()) do
		if entry.module == spec.module and entry.key == spec.master and Applies(entry, base)
			and M.Compare(entry.ver, ver) > 0 and M.Compare(entry.ver, spec.ver) <= 0 then
			return Copy(entry.old)
		end
	end
	return Copy(spec.masterDefaults[base])
end

-- One split on one full table. Returns true (RunAtLoad tells a step that ran from one that threw by it).
local function ApplyOne(spec, modules)
	RunCopies(spec, modules)
	local t = modules[spec.module]
	if spec.master ~= nil and type(t) == "table" and t[spec.master] ~= nil then
		FromMaster(spec, t, IsOff(spec, t[spec.master]))
		if spec.retire then t[spec.master] = nil end
	end
	if type(t) == "table" then
		for _, key in ipairs(spec.reset) do t[key] = nil end
	end
	return true
end

-- Full tables: every split in version order, the ones in skip left out. Changes modules in place.
function M.ApplyLive(modules, skip)
	if type(modules) ~= "table" then return end
	for _, spec in ipairs(Splits()) do
		if not (skip and skip[spec.id]) then ApplyOne(spec, modules) end
	end
end

-- A difference: the splits shipped after ver, then the defaults that changed after ver. A copy down to each module's
-- table (a table value is shared with the input and never changed here: a hostile string can nest deep, and
-- Profiles.CheckModules copies each value it keeps once it is checked).
function M.ApplyDiff(modules, base, ver)
	local out = {}
	if type(modules) ~= "table" then return out end
	for id, settings in pairs(modules) do
		if type(settings) == "table" then
			local t = {}
			for key, value in pairs(settings) do t[key] = value end
			out[id] = t
		else
			out[id] = settings
		end
	end
	base = Base(base)
	if not IsVersion(ver) then ver = M.FIRST end
	local retired = {} -- "module.key" of masters retired here: the history must not bring them back
	local resetAt = {} -- "module.key" reset here -> the reset's version: older history must not bring the old value back
	for _, spec in ipairs(Splits()) do
		if M.Compare(spec.ver, ver) > 0 then
			RunCopies(spec, out)
			local t = out[spec.module]
			-- A master left out meant its default when the difference was written (a difference from a base leaves out
			-- what equals the base): the module's table is made for it.
			local value, fromDefault
			if spec.master ~= nil and type(t) == "table" then value = t[spec.master] end -- false is a value
			if spec.master ~= nil and value == nil and (t == nil or type(t) == "table") and ns.modules[spec.module] then
				value, fromDefault = MasterAt(spec, base, ver), true
				if value ~= nil and t == nil then
					t = {}
					out[spec.module] = t
				end
			end
			if spec.master ~= nil and type(t) == "table" and value ~= nil then
				local off = IsOff(spec, value)
				FromMaster(spec, t, off, fromDefault)
				-- Master on: a gated key the difference leaves out meant its old default. Made explicit where today's
				-- default of this base says something else - and always where the master's default here is off: a
				-- second pass reads the retired master as off and would turn a key still left out off.
				local old = spec.oldDefaults[base]
				if not off then
					local def = ns.modules[spec.module]
					local now = def and ns.BaseDefaults(def, base) or {}
					local defaultOff = IsOff(spec, spec.masterDefaults[base])
					old = type(old) == "table" and old or {}
					for key in pairs(spec.gated) do
						if t[key] == nil then
							if old[key] ~= nil and (defaultOff or not ns.Same(old[key], now[key])) then
								t[key] = Copy(old[key])
							elseif defaultOff and now[key] ~= nil then
								t[key] = Copy(now[key])
							end
						end
					end
				end
				if spec.retire then
					t[spec.master] = nil
					retired[spec.module .. "." .. spec.master] = true
				end
			end
			for _, key in ipairs(spec.reset) do
				if type(t) == "table" then t[key] = nil end
				resetAt[spec.module .. "." .. key] = spec.ver
			end
		end
	end
	for _, entry in ipairs(History()) do
		local reset = resetAt[entry.module .. "." .. entry.key]
		if Applies(entry, base) and ns.modules[entry.module] and M.Compare(entry.ver, ver) > 0 and not retired[entry.module .. "." .. entry.key]
			and not (reset and M.Compare(entry.ver, reset) <= 0) then
			local t = out[entry.module]
			if t == nil then
				t = {}
				out[entry.module] = t
			end
			if type(t) == "table" and t[entry.key] == nil then t[entry.key] = Copy(entry.old) end
		end
	end
	return out
end

-- Every stored profile still a full copy (no ver: from before profiles were stored as differences, Profiles.StoreAsDiffs).
-- A difference is carried from its own ver whenever it is read (Profiles.lua Expand: ApplyDiff), never here.
function M.ApplyStoredProfiles(skip)
	local db = SpookieUIDB
	if type(db) ~= "table" or type(db.profiles) ~= "table" then return end
	for _, profile in pairs(db.profiles) do
		if type(profile) == "table" and profile.ver == nil and type(profile.modules) == "table" then M.ApplyLive(profile.modules, skip) end
	end
end

-- The splits already applied to the saved settings (SpookieUIDB.migrations.splits): a split runs on them once, so a
-- master that stays (retire = false) is free to be turned off later without its gated keys following it again.
function M.Applied()
	local db = SpookieUIDB
	db.migrations = db.migrations or {}
	if type(db.migrations.splits) ~= "table" then db.migrations.splits = {} end
	return db.migrations.splits
end

-- What the chat line of a failed step says (ns.GuardCall prints a label once): the split and the table it threw on.
function M.StepLabel(id, where) return "settings carry-over (" .. id .. ", " .. where .. ")" end

-- At ADDON_LOADED, before the missing keys are filled (Core.lua): the live settings, then every stored profile still a
-- full copy, each through the splits not done yet in version order - the same order and the same result as
-- ApplyLive(SpookieUIDB.modules, done) and ApplyStoredProfiles(done) when nothing throws.
-- Each split on each table is a step of its own under ns.GuardCall (audit 2026-11-20 E2): before, one pcall in
-- Core held them all and the marks came last, so one damaged stored profile left every split unmarked, and each one ran
-- again at every login - FromMaster turning the gated keys off again whenever the master was off, what the mark stops.
--   * A step that throws is reported (the error handler with its stack; the label once in chat) and that table goes no
--     further this login: its later splits never run on a half-carried table. The other tables go on.
--   * A split is marked done when the live settings took it. A stored profile that threw does not hold the mark back:
--     Profiles.StoreAsDiffs makes every full copy a difference stamped with this version at the same load, so a retry
--     would never reach that profile again - it would only run the split on the live settings once more.
--   * A split the live settings threw on (and their later ones, not run) stays unmarked: the next login tries it again.
--     Only partly: FillMissingSettings runs right after, so the keys those splits' copy and new would have made are
--     filled from defaults by then; gated, retire and reset still act at the retry.
function M.RunAtLoad()
	local done = M.Applied()
	local pending = {}
	for _, spec in ipairs(Splits()) do
		if not done[spec.id] then pending[#pending + 1] = spec end
	end
	if #pending == 0 then return end
	local tables = {} -- { where, modules, live }
	if type(SpookieUIDB.modules) == "table" then tables[1] = { where = "live settings", modules = SpookieUIDB.modules, live = true } end
	local db = SpookieUIDB
	if type(db.profiles) == "table" then
		local names = {}
		for name, profile in pairs(db.profiles) do
			if type(profile) == "table" and profile.ver == nil and type(profile.modules) == "table" then names[#names + 1] = name end
		end
		table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
		for _, name in ipairs(names) do
			tables[#tables + 1] = { where = "profile " .. tostring(name), modules = db.profiles[name].modules }
		end
	end
	local liveTook = {}
	local hasLive = tables[1] ~= nil and tables[1].live
	for _, entry in ipairs(tables) do
		for _, spec in ipairs(pending) do
			if ns.GuardCall(M.StepLabel(spec.id, entry.where), ApplyOne, spec, entry.modules) ~= true then break end
			if entry.live then liveTook[spec.id] = true end
		end
	end
	-- Marked only now: done is also the skip set, so a split marked during the live pass would skip the profiles.
	for _, spec in ipairs(pending) do
		if liveTook[spec.id] or not hasLive then done[spec.id] = true end
	end
end
