-- Nameplates > Auras: crowd control, debuffs and big buffs on enemy plates, from one shared plate-aura engine that
-- Friendly.lua (icons above friendly names) and Totems.lua (the totem indicator) use as well.
-- (docs/research/betterblizzplates-study.md, phases 2-4: our own design; nothing of BetterBlizzPlates' code.)
--
-- Who reads the auras: the engine, never this file. Every icon is a button of an "AuraContainer" (the 12.1 intrinsic,
-- Blizzard_AuraContainer: its toc loads the templates "to be instantiated by external code"; recipe in the rulebook,
-- "Auras with time left: the AuraContainer intrinsic", and Modules/UnitFrames/Auras.lua). The container registers
-- UNIT_AURA for its unit itself and applies each UNIT_AURA's updateInfo incrementally
-- (Blizzard_ManagedAuraContainer.lua); our code hands it a unit, filter strings and regions, and never compares or
-- reads a secret. What is shown is decided by:
--   * filter strings over Blizzard's own categories (AuraUtil.AuraFilters, Blizzard_FrameXMLUtil/AuraUtil.lua:270-288,
--     checked 2026-10-11 in the Forever 1.60.1 source): HARMFUL, HELPFUL, PLAYER, INCLUDE_NAME_PLATE_ONLY,
--     CROWD_CONTROL, IMPORTANT, BIG_DEFENSIVE, EXTERNAL_DEFENSIVE, RAID_PLAYER_DISPELLABLE, and "!" to negate one.
--     Whether Forever's vanilla spells carry these flags is NOT known: /spookie probe plateauras prints them per aura.
--   * spell lists as candidate filters (includeSpellIDs / excludeSpellIDs). The engine applies those only to harmful
--     auras on units you cannot assist and helpful auras on units you can (Blizzard_AuraContainerUtil.lua:59-120,
--     CanApplyIdentityCandidateFilters), plus helpful auras on any player-controlled unit
--     (UnitIsPlayerControlledOrGroupMember, :77 - which reads as enemy players too; unverified in game) and spells
--     flagged NeverSecret. So: the crowd control list works on enemies, the cooldown list on friends and (by the
--     source) on enemy players; a friend's debuffs and an enemy NPC's buffs go by the categories only.
-- Per plate: one "set" of frames from a pool per kind (enemy, friendly, totem), bound to the plate on
-- NAME_PLATE_UNIT_ADDED and handed back on NAME_PLATE_UNIT_REMOVED, both from the plate bus (PlateBus.lua) while a kind
-- is on (and rebound on UNIT_FACTION). Sets are built ahead
-- at login, out of combat, a few per frame; a plate in combat with the pool empty gets a new one. Friendly icon sets
-- are never built in the frame their plates are handed out: out of combat a plate with no free set waits for the
-- builder, which makes one aura group per step under a per-frame budget ("The builder" below). Forbidden plates are
-- skipped. The engine's buttons are closed to addon code while auras are secret (in combat): their look (sizes,
-- fonts, glow) is restyled out of combat; anchors are frames of ours and move any time.
-- No OnUpdate: the time left is the engine's duration text (one shared updater inside the engine); totems use their
-- cooldown frame's own countdown.

local _, ns = ...

local Style = ns.Style
local Glow = ns.Glow
local issecret = issecretvalue or function() return false end
local P = {}
ns.PlateAuras = P

local MODULE_ID = "plateAuras"
local db

local Guard = ns.Guard("nameplate auras")

P.DATA = ns.Data and ns.Data.PlateSpells or { cc = {}, buffs = {}, totems = {} }
local DATA = P.DATA

-- The engine can be used: the container intrinsic, its sort enum and the formatter for the time left.
function P.Supported()
	return C_AuraContainerUtil ~= nil and AuraContainerSortMethod ~= nil and C_StringUtil ~= nil and C_StringUtil.CreateSecondsFormatter ~= nil
end

--------------------------------------------------------------------------------
-- Spell lists
--------------------------------------------------------------------------------

-- A spell this client does not have is skipped (C_Spell.DoesSpellExist answering false); an unclear answer keeps it.
local known = {}
function P.Known(id)
	local answer = known[id]
	if answer ~= nil then return answer end
	answer = true
	if C_Spell and C_Spell.DoesSpellExist then
		local ok, exists = pcall(C_Spell.DoesSpellExist, id)
		if ok and not issecret(exists) and exists == false then answer = false end
	end
	known[id] = answer
	return answer
end

-- The IDs of the entries `wanted` picks, as a set { [id] = true }; nil when none.
function P.IdSet(entries, wanted)
	local set, any = {}, false
	for _, entry in ipairs(entries or {}) do
		if not wanted or wanted(entry) then
			for _, id in ipairs(entry.ids or {}) do
				if P.Known(id) then set[id] = true any = true end
			end
		end
	end
	return any and set or nil
end

-- A checklist's state: entries stay on unless their key is false in the settings table.
function P.Ticked(list, key)
	return not (type(list) == "table" and list[key] == false)
end

-- Rows of a checklist section, by class and kind: { label = "Mage", "Polymorph", "Frost Nova" }, then "Mage slows",
-- "Warrior disarms", the pets' rows; at most four per row. A spell list ends with "Your spells" (spec.custom).
local CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "HUNTERPET", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "WARLOCKPET",
	"DRUID", "RACIAL", "EARTH", "FIRE", "WATER", "AIR", "OTHER" }
local CLASS_LABEL = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
	SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid", RACIAL = "Racial",
	HUNTERPET = "Hunter pets", WARLOCKPET = "Warlock pets",
	EARTH = "Earth", FIRE = "Fire", WATER = "Water", AIR = "Air", OTHER = "Other" }
local KIND_ORDER = { "cc", "slow", "disarm" }
local KIND_LABEL = { slow = "slows", disarm = "disarms" }
local PART_LABEL = { cc = "CC", slow = "Slows", disarm = "Disarms" }
P.CLASS_ORDER, P.CLASS_LABEL = CLASS_ORDER, CLASS_LABEL

-- A list entry's icon: the one the data names (Data/PlateSpells.lua: the spell's or the totem's own), else the first
-- spell's texture from the client, else the question mark.
function P.EntryIcon(entry)
	if entry.icon then return entry.icon end
	local id = entry.ids and entry.ids[1]
	if id and C_Spell and C_Spell.GetSpellTexture then
		local ok, texture = pcall(C_Spell.GetSpellTexture, id)
		if ok and not issecret(texture) and (type(texture) == "number" or type(texture) == "string") then return texture end
	end
	return 134400
end

-- A checklist section of a page: one check per entry, kept in settings table db[field] (key -> false when off), each
-- with its spell's icon before the label (UI/Panel.lua draws option.icon).
-- moduleId: whose settings; group(entry) -> class[, kind]: the row it goes in; enabledIf: greys the rows.
-- custom = "field": an "Add spell" box at the top and a "Your spells" row group at the end, from settings[custom]
-- (P.AddCustom); built again with the page (section.prepare) after every add or remove.
function P.ChecklistSection(spec)
	local options, rows = {}, {}
	local byGroup = {}
	local function Settings()
		local ok, settings = pcall(ns.GetDB, spec.moduleId) -- nil before the saved settings load
		return ok and settings or nil
	end
	local function Table()
		local settings = Settings()
		if not settings then return nil end
		if type(settings[spec.field]) ~= "table" then settings[spec.field] = {} end
		return settings[spec.field]
	end
	local labels = {}
	for _, entry in ipairs(spec.entries) do
		local class, kind = spec.group(entry)
		local group = (KIND_LABEL[kind] and (class .. ":" .. kind)) or class
		byGroup[group] = byGroup[group] or {}
		table.insert(byGroup[group], entry)
		labels[entry.label] = true
		options[#options + 1] = {
			label = entry.label, type = "check", tip = spec.tip, enabledIf = spec.enabledIf, hint = spec.hint,
			icon = function() return P.EntryIcon(entry) end,
			get = function()
				local list = Table()
				if not list then return true end
				if list[entry.key] == nil then return spec.default == nil or spec.default(entry) end
				return list[entry.key] ~= false
			end,
			set = function(value)
				local list = Table()
				if not list then return end
				list[entry.key] = value and true or false
				ns.RefreshModule(spec.moduleId)
			end,
			reset = function()
				local list = Table()
				if not list then return end
				list[entry.key] = nil
				ns.RefreshModule(spec.moduleId)
			end,
			-- the block's right-click (UI/Panel.lua) resets a whole class at once and refreshes once
			resetSilent = function()
				local list = Table()
				if list then list[entry.key] = nil end
			end,
			refreshId = spec.moduleId,
		}
	end
	-- One block per class (the user, 0.87.43: "..."): its
	-- crowd control, slows and disarms as parts with a small label when there is more than one kind (UI/Panel.lua
	-- hand rows' block), five to a line.
	for _, class in ipairs(CLASS_ORDER) do
		local parts = {}
		for _, kind in ipairs(KIND_ORDER) do
			local list = byGroup[KIND_LABEL[kind] and (class .. ":" .. kind) or class]
			if list then
				local part = { kind = kind }
				for _, entry in ipairs(list) do part[#part + 1] = entry.label end
				parts[#parts + 1] = part
			end
		end
		if #parts > 0 then
			if #parts > 1 or parts[1].kind ~= "cc" then
				for _, part in ipairs(parts) do part.sub = PART_LABEL[part.kind] end
			end
			rows[#rows + 1] = { label = CLASS_LABEL[class] or class, block = parts }
		end
	end
	local section = { title = spec.title, preview = spec.preview, rows = rows, options = options, perLine = 5 }
	if not spec.custom then return section end

	-- "Add spell": the box at the top; its note says what the last try did.
	local builtIn = #options
	local fixedRows = #rows
	local message
	local add
	add = { label = "Add spell", type = "spell", width = 220, placeholder = "Spell name or ID", enabledIf = spec.enabledIf, hint = spec.hint,
		tip = "Type a spell's name or its ID and pick it: it joins this list under Your spells, all its ranks, and shows the same way as the spells above. Right-click one of yours to remove it.",
		suggest = function(text) return P.SpellMatches(text, spec.want) end,
		note = function() return message end,
		get = function() return nil end,
		set = function(value)
			local settings = Settings()
			if not settings then return end
			local ok, why = P.AddCustom(settings, spec.custom, spec.entries, value, spec.want)
			message = why
			if ok then
				ns.RefreshModule(spec.moduleId)
				if ns.Panel and ns.Panel.RebuildPage then ns.Panel.RebuildPage(spec.moduleId) end
			end
		end,
	}
	table.insert(options, 1, add)
	table.insert(rows, 1, { "Add spell" })
	fixedRows = fixedRows + 1
	section.addOption = add

	-- "Your spells": rows from the settings, filled in before every build of the page.
	section.prepare = function(sec)
		for index = #sec.options, builtIn + 2, -1 do sec.options[index] = nil end
		for index = #sec.rows, fixedRows + 1, -1 do sec.rows[index] = nil end
		local settings = Settings()
		local list = settings and type(settings[spec.custom]) == "table" and settings[spec.custom] or {}
		local refs = {}
		for _, entry in ipairs(list) do
			local label = entry.label or ("Spell " .. tostring(entry.ids and entry.ids[1]))
			if labels[label] then label = label .. " · yours" end
			refs[#refs + 1] = label
			sec.options[#sec.options + 1] = {
				label = label, type = "check", enabledIf = spec.enabledIf, hint = spec.hint, custom = entry,
				tip = ("Your spell (%s). Right-click removes it."):format(entry.ids and #entry.ids == 1 and ("ID " .. entry.ids[1]) or ((entry.ids and #entry.ids or 0) .. " IDs")),
				icon = function() return entry.icon or P.EntryIcon(entry) end,
				get = function() return entry.on ~= false end,
				set = function(value)
					entry.on = value and true or false
					ns.RefreshModule(spec.moduleId)
				end,
				reset = function()
					local current = Settings()
					if current and P.RemoveCustom(current, spec.custom, entry.key) then
						message = "Removed " .. tostring(entry.label)
						ns.RefreshModule(spec.moduleId)
						if ns.Panel and ns.Panel.RebuildPage then ns.Panel.RebuildPage(spec.moduleId) end
					end
				end,
			}
		end
		if #refs > 0 then sec.rows[#sec.rows + 1] = { label = "Your spells", block = { refs } } end
	end
	return section
end

--------------------------------------------------------------------------------
-- Your own spells in a list (the user, 0.87.42: "..."): settings[spec.custom] = { { key, label, icon, ids = { ... }, on = false when unticked } ... }. They go
-- the same way as the built-in entries: their IDs join the list's candidate filter, which the engine applies itself
-- (includeSpellIDs: an enemy's debuffs, a friend's buffs, and any player's buffs) - no addon code reads an aura.
--------------------------------------------------------------------------------

local function Lower(text) return (tostring(text or "")):lower() end

-- The spell behind an ID, from the client: name, icon; nil when it has none.
function P.SpellById(id)
	id = tonumber(id)
	if not id or id <= 0 or id ~= math.floor(id) then return nil end
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, id)
		if ok and type(info) == "table" and type(info.name) == "string" and not issecret(info.name) and info.name ~= "" then
			local icon = info.iconID
			if issecret(icon) then icon = nil end
			return info.name, icon or P.EntryIcon({ ids = { id } })
		end
	end
	if C_Spell and C_Spell.GetSpellName then
		local ok, name = pcall(C_Spell.GetSpellName, id)
		if ok and type(name) == "string" and not issecret(name) and name ~= "" then return name, P.EntryIcon({ ids = { id } }) end
	end
	return nil
end

-- What a typed text may mean: an ID, or names from the spell index (Data/SpellIndex.lua: every buff and debuff a class
-- or a pet learns, all ranks) and the built-in lists. Names that start with the text first, then the rest that hold
-- it. Each match: { label, sub, icon, value = { label, icon, ids } }. want: "debuff" or "buff" - only that kind (the
-- index tags each name; the crowd control list is debuffs, the cooldown list buffs); nil: both.
function P.SpellMatches(text, want)
	text = (tostring(text or "")):gsub("^%s+", ""):gsub("%s+$", "")
	local out = {}
	if text == "" then return out end
	local id = tonumber(text)
	if id then
		local name, icon = P.SpellById(id)
		if name then out[1] = { label = name, sub = "ID " .. id, icon = icon, value = { label = name, icon = icon, ids = { id } } } end
		return out
	end
	local needle, seen, starts, holds = Lower(text), {}, {}, {}
	local function Consider(name, icon, ids)
		local low = Lower(name)
		if seen[low] or not ids or #ids == 0 then return end
		local at = low:find(needle, 1, true)
		if not at then return end
		seen[low] = true
		local match = { label = name, sub = #ids == 1 and ("ID " .. ids[1]) or (#ids .. " IDs"), icon = icon, value = { label = name, icon = icon, ids = ids } }
		if at == 1 then starts[#starts + 1] = match else holds[#holds + 1] = match end
	end
	local index = ns.Data and ns.Data.SpellIndex
	for _, row in ipairs(type(index) == "table" and index or {}) do
		if not want or not row[4] or row[4] == want then Consider(row[1], row[2], row[3]) end
	end
	if want ~= "buff" then for _, entry in ipairs(DATA.cc or {}) do Consider(entry.label, entry.icon, entry.ids) end end
	if want ~= "debuff" then for _, entry in ipairs(DATA.buffs or {}) do Consider(entry.label, entry.icon, entry.ids) end end
	table.sort(starts, function(a, b) return a.label < b.label end)
	table.sort(holds, function(a, b) return a.label < b.label end)
	for _, match in ipairs(starts) do out[#out + 1] = match end
	for _, match in ipairs(holds) do out[#out + 1] = match end
	return out
end

-- Adds to a module's custom list: value is a match's value or a typed text (an ID, or a name taken as its first
-- match). Returns true, or false and a short reason for the row's note.
function P.AddCustom(settings, field, builtIn, value, want)
	if type(value) ~= "table" then
		local matches = P.SpellMatches(value, want)
		if #matches == 0 then
			return false, tonumber(value) and ("No spell with ID " .. tostring(value)) or ("No spell called \"" .. tostring(value) .. "\"")
		end
		value = matches[1].value
	end
	if type(settings[field]) ~= "table" then settings[field] = {} end
	local list = settings[field]
	local want = {}
	for _, id in ipairs(value.ids or {}) do want[id] = true end
	for _, entry in ipairs(list) do
		if Lower(entry.label) == Lower(value.label) then return false, value.label .. " is already in your spells" end
		for _, id in ipairs(entry.ids or {}) do if want[id] then return false, value.label .. " is already in your spells" end end
	end
	for _, entry in ipairs(builtIn or {}) do
		for _, id in ipairs(entry.ids or {}) do
			if want[id] then return false, value.label .. " is already in the list (" .. entry.label .. ")" end
		end
	end
	local ids = {}
	for _, id in ipairs(value.ids or {}) do ids[#ids + 1] = id end
	list[#list + 1] = { key = "custom" .. tostring(ids[1]), label = value.label, icon = value.icon, ids = ids }
	return true, "Added " .. value.label
end

function P.RemoveCustom(settings, field, key)
	local list = type(settings[field]) == "table" and settings[field] or {}
	for index, entry in ipairs(list) do
		if entry.key == key then table.remove(list, index) return true end
	end
	return false
end

-- The ticked custom spells' IDs added to set (a { [id] = true } or nil); returns the set or nil.
function P.WithCustom(set, list)
	for _, entry in ipairs(type(list) == "table" and list or {}) do
		if entry.on ~= false then
			for _, id in ipairs(entry.ids or {}) do
				if type(id) == "number" then set = set or {} set[id] = true end
			end
		end
	end
	return set
end

-- Whether an entry of a checklist is on: off only when the table says false (default(entry) for keys never set).
function P.EntryOn(list, entry, default)
	local value = type(list) == "table" and list[entry.key]
	if value == nil then return default == nil or default(entry) end
	return value ~= false
end

--------------------------------------------------------------------------------
-- Looks shared by every icon: time left, glow, border
--------------------------------------------------------------------------------

-- "24", "3m", "2h": seconds as a bare number (the user, 0.87.43: no "s" after the seconds), minutes from 91 s and
-- hours from 90 min with their letter. A numeric rule formatter (C_StringUtil.CreateNumericRuleFormatter: one
-- breakpoint per unit, each its own format and divisor) - the engine formats the secret remaining time with it, the
-- same way it did with the seconds formatter. The seconds formatter ("24s") stays as the fallback (P.SecondsFormatter)
-- for a client without rule formatters, or when the engine refuses ours (BindTime).
local formatter, lowCurve, secondsFormatter
local RULES = {
	{ threshold = 0, step = 1, rounding = 2, format = "%d" },                                  -- Down: 9.7 -> "9"
	{ threshold = 91, format = "%dm", components = { { div = 60, step = 1, rounding = 1 } } },  -- Up: 91 s -> "2m"
	{ threshold = 1 + 90 * 60, format = "%dh", components = { { div = 3600, step = 1, rounding = 1 } } },
}
P.TIME_RULES = RULES
local function SecondsFormatter()
	if secondsFormatter then return secondsFormatter end
	secondsFormatter = C_StringUtil.CreateSecondsFormatter()
	local formatter = secondsFormatter
	pcall(function()
		formatter:SetDefaultAbbreviation(Enum.SecondsFormatterAbbreviation.OneLetter)
		formatter:SetRounding(Enum.SecondsFormatterRounding.Truncate)
		formatter:SetCanRoundUpLastUnit(true)
		formatter:SetMinInterval(Enum.SecondsFormatterInterval.Seconds)
		formatter:SetDesiredUnitCount(1)
		if formatter.SetStripIntervalWhitespace and Enum.SecondsFormatterIntervalWhitespace then
			formatter:SetStripIntervalWhitespace(Enum.SecondsFormatterIntervalWhitespace.StripIgnoreLocale)
		end
		local curve = C_CurveUtil.CreateCurve()
		curve:SetType(Enum.LuaCurveType.Step)
		curve:AddPoint(0, Enum.SecondsFormatterInterval.Seconds)
		curve:AddPoint(91, Enum.SecondsFormatterInterval.Minutes)
		curve:AddPoint(1 + 90 * 60, Enum.SecondsFormatterInterval.Hours)
		formatter:SetMaxIntervalCurve(curve)
	end)
	return formatter
end
P.SecondsFormatter = SecondsFormatter

local function TimeFormatter()
	if formatter then return formatter end
	local create = C_StringUtil and C_StringUtil.CreateNumericRuleFormatter
	if create then
		local ok, rules = pcall(create)
		if ok and rules then
			local rounding = Enum.NumericRuleFormatRounding
			local breakpoints = {}
			for index, rule in ipairs(RULES) do
				local copy = { threshold = rule.threshold, step = rule.step, format = rule.format }
				copy.rounding = rounding and (rule.rounding == 2 and rounding.Down or rounding.Up) or rule.rounding
				if rule.components then
					copy.components = {}
					for i, c in ipairs(rule.components) do
						copy.components[i] = { div = c.div, step = c.step, rounding = rounding and (c.rounding == 2 and rounding.Down or rounding.Up) or c.rounding }
					end
				end
				breakpoints[index] = copy
			end
			if pcall(rules.SetBreakpoints, rules, breakpoints) then formatter = rules return formatter end
		end
	end
	formatter = SecondsFormatter()
	return formatter
end
P.TimeFormatter = TimeFormatter

-- "Under N s" (the user, 0.87.42: "..."): below a threshold the time text takes its own colour and, if chosen, its own motion - Flash (on and
-- off four times a second) or Pulse (fading to a third and back twice a second).
-- How, secret-safe: one colour curve per look, which the engine evaluates against the aura's remaining time itself
-- (DurationTextBinding SetTextColorCurve, property RemainingDuration) and writes into the time text's colour - in combat
-- too, with no addon code running. The motion is that same curve: a run of points every 0.25 s below the threshold,
-- stepping (Flash) or sliding (Pulse) the alpha, re-evaluated as the binding updates (interval 0.05 s via our own
-- binding object, options.binding). It is the only per-aura hook an addon gets on an engine icon's time:
--   * the button's duration and aura are private (AuraButtonPrivateMixin:GetAuraDuration / GetAuraInstance);
--   * curve:Evaluate takes a secret only from untainted code (SecretArguments AllowedWhenUntainted), so addon code
--     cannot turn a secret remaining time into an alpha for a layer of its own;
--   * in combat the buttons and everything under them are closed to addon code (DenyTaintedAccessWhenAurasAreSecret).
-- So a glow or the icon's own motion cannot wait for "under N s" on these icons; the time text can, and does.
-- (Totems are frames of ours with a plain clock: there the glow and motion do wait - Totems.lua GateTotem.)
-- under = { on, sec, color, motion } from P.TextLook; nil or off: the text keeps one colour.
local UNDER_STEP = 0.25
local function UnderOf(under)
	if type(under) ~= "table" or not under.on then return nil end
	local sec = tonumber(under.sec) or 3
	if sec <= 0 then return nil end
	local c = type(under.color) == "table" and under.color or { 1, 0.3, 0.3 }
	local motion = (under.motion == "flash" or under.motion == "pulse") and under.motion or "none"
	-- Reduce motion (General page): the colour stays, nothing flashes or pulses
	if ns.Motion and ns.Motion.reduced then motion = "none" end
	return { sec = math.min(60, sec), color = c, motion = motion }
end

local function ColorKey(color, under)
	local c = type(color) == "table" and color or { 1, 1, 1 }
	local u = UnderOf(under)
	local key = ("%.3f,%.3f,%.3f"):format(c[1] or 1, c[2] or 1, c[3] or 1)
	if u then key = key .. ("@%.2f:%.3f,%.3f,%.3f:%s"):format(u.sec, u.color[1] or 1, u.color[2] or 0.3, u.color[3] or 0.3, u.motion) end
	return key, c
end

-- The points of a look's curve, plain numbers: { { seconds left, r, g, b, a } ... } in rising order, and the curve
-- type ("step" or "linear"). Shared by the engine's curve and the previews (P.UnderColorAt).
function P.UnderPoints(color, under)
	local c = type(color) == "table" and color or { 1, 1, 1 }
	local base = { c[1] or 1, c[2] or 1, c[3] or 1, 1 }
	local u = UnderOf(under)
	if not u then return { { 0, base[1], base[2], base[3], 1 } }, "step" end
	local uc = u.color
	local points = {}
	if u.motion == "none" then
		points[1] = { 0, uc[1] or 1, uc[2] or 0.3, uc[3] or 0.3, 1 }
	else
		local index, t = 0, 0
		while t < u.sec - 1e-6 do
			local dim = (index % 2 == 1)
			local alpha = dim and (u.motion == "flash" and 0.15 or 0.35) or 1
			points[#points + 1] = { t, uc[1] or 1, uc[2] or 0.3, uc[3] or 0.3, alpha }
			index, t = index + 1, t + UNDER_STEP
		end
		if u.motion == "pulse" then
			-- hold the last value up to the threshold, then a sharp edge to the plain colour
			local last = points[#points]
			points[#points + 1] = { math.max(last[1], u.sec - 0.001), last[2], last[3], last[4], last[5] }
		end
	end
	points[#points + 1] = { u.sec, base[1], base[2], base[3], 1 }
	return points, u.motion == "pulse" and "linear" or "step"
end

-- The colour a look gives at `left` seconds (plain numbers: the previews and the harness).
function P.UnderColorAt(color, under, left)
	local points, kind = P.UnderPoints(color, under)
	local prev = points[1]
	if left <= prev[1] then return prev[2], prev[3], prev[4], prev[5] end
	for index = 2, #points do
		local p = points[index]
		if left < p[1] then
			if kind == "linear" then
				local f = (left - prev[1]) / math.max(1e-6, p[1] - prev[1])
				return prev[2] + (p[2] - prev[2]) * f, prev[3] + (p[3] - prev[3]) * f, prev[4] + (p[4] - prev[4]) * f, prev[5] + (p[5] - prev[5]) * f
			end
			return prev[2], prev[3], prev[4], prev[5]
		end
		prev = p
	end
	return prev[2], prev[3], prev[4], prev[5]
end

local function LowTimeCurve(color, under)
	lowCurve = lowCurve or {}
	local key = ColorKey(color, under)
	local cached = lowCurve[key]
	if cached ~= nil then return cached or nil end
	lowCurve[key] = false
	if C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor then
		pcall(function()
			local curve = C_CurveUtil.CreateColorCurve()
			local points, kind = P.UnderPoints(color, under)
			curve:SetType(kind == "linear" and Enum.LuaCurveType.Linear or Enum.LuaCurveType.Step)
			for _, p in ipairs(points) do curve:AddPoint(p[1], CreateColor(p[2], p[3], p[4], p[5])) end
			lowCurve[key] = curve
		end)
	end
	return lowCurve[key] or nil
end

-- A binding object of ours that re-evaluates the time text 20 times a second (for Flash / Pulse; the engine copies
-- it, CustomAuraButtonDurationTextOptions.binding). nil when the client has no such object: the motion then steps at
-- the default update rate.
-- Flash steps every 0.25 s, so 0.125 s is enough; Pulse slides, so 0.05 s. Only while one of them is chosen.
local fastBinding -- interval -> binding (false: the client has none)
local FAST = { flash = 0.125, pulse = 0.05 }
local function FastBinding(motion)
	local interval = FAST[motion]
	if not interval then return nil end
	fastBinding = fastBinding or {}
	if fastBinding[interval] ~= nil then return fastBinding[interval] or nil end
	fastBinding[interval] = false
	local create = C_DurationUtil and C_DurationUtil.CreateDurationTextBinding
	if create then
		local ok, binding = pcall(create)
		if ok and binding and pcall(binding.SetUpdateInterval, binding, interval) then fastBinding[interval] = binding end
	end
	return fastBinding[interval] or nil
end

-- What the engine made of our binding the last time one was handed: "accepted", "refused" (the text was bound
-- again without it) or nil (none handed yet). /spookie probe plateauras prints it.
P.bindingState = nil

-- The engine's binding of the time text: our formatter and the colour curve (SetDurationText may be called again on
-- a button out of combat to change the colour: Blizzard_CustomAuraButton.lua SetDurationText rebuilds the binding).
local function DurationOptions(color, under)
	local curve = LowTimeCurve(color, under)
	local property = Enum.DurationTextBindingProperty and Enum.DurationTextBindingProperty.RemainingDuration
	local u = UnderOf(under)
	return { binding = u and FastBinding(u.motion) or nil, textFormatter = TimeFormatter(),
		textColor = (curve and property) and { curve = curve, property = property } or nil }
end
P.DurationOptions = DurationOptions

-- Binds an engine button's time text; a binding of ours the engine refuses is dropped and the text bound again
-- without it, so the count, the icon and the glow still get theirs. Returns whether the text is bound.
local function BindTime(button, timer, color, under)
	local options = DurationOptions(color, under)
	if pcall(button.SetDurationText, button, timer, options) then
		if options.binding then P.bindingState = "accepted" end
		return true
	end
	if options.binding then
		P.bindingState = "refused"
		options.binding = nil
		if pcall(button.SetDurationText, button, timer, options) then return true end
	end
	-- our bare-number formatter refused: the seconds formatter, from now on for every icon
	if options.textFormatter ~= SecondsFormatter() then
		P.formatterState = "refused"
		formatter = SecondsFormatter()
		options.textFormatter = formatter
		return pcall(button.SetDurationText, button, timer, options)
	end
	return false
end

-- The glow and the icon's motion are UI/Glow.lua's (Soft, Pulse, Radiant, Sparkle, Proc, Pixel; Breathe, Pulse,
-- Bounce, Pop), in the colour each page picks or its "Auto" colour per kind. No gold frame (the user, 2026-10-11): the
-- bag slot's glow atlas tinted gold that was here is gone; the icon has a thin dark edge one physical pixel wide.
P.AUTO_COLORS = {
	cc = Glow.COLORS.crowdControl, ccList = Glow.COLORS.crowdControl, slowList = Glow.COLORS.crowdControl,
	bigDef = Glow.COLORS.defensive, external = Glow.COLORS.external, important = Glow.COLORS.important, buffList = Glow.COLORS.cooldown,
	dispel = Glow.COLORS.dispel, defensive = Glow.COLORS.defensive, list = Glow.COLORS.cooldown,
}

-- One icon's regions on host (an engine aura button, a totem frame or a preview frame of ours), all on one body
-- frame so the icon's motion moves them as one: a dark edge, the icon, the clock sweep, the glow (Glow.lua's holder,
-- over the icon and under the texts) and the texts.
-- inEngine: host is an engine aura button (called from initializeFrame). Everything is created as a child at once and
-- the glow's holder too (Glow.Prepare): the game refuses to move an existing frame into such a button (forbidden
-- aspects, rulebook "Never SetParent into an engine aura button").
function P.IconRegions(host, inEngine)
	local r = {}
	r.inEngine = inEngine and true or false
	r.body = CreateFrame("Frame", nil, host)
	r.body:SetAllPoints(host)
	r.edge = r.body:CreateTexture(nil, "BACKGROUND")
	r.edge:SetColorTexture(0, 0, 0, 1)
	r.edge:SetPoint("TOPLEFT", r.body, "TOPLEFT", -1, 1)
	r.edge:SetPoint("BOTTOMRIGHT", r.body, "BOTTOMRIGHT", 1, -1)
	r.icon = r.body:CreateTexture(nil, "ARTWORK")
	r.icon:SetAllPoints(r.body)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.swipe = CreateFrame("Cooldown", nil, r.body, "CooldownFrameTemplate")
	r.swipe:SetAllPoints(r.body)
	pcall(r.swipe.SetHideCountdownNumbers, r.swipe, true)
	pcall(r.swipe.SetReverse, r.swipe, true)
	pcall(r.swipe.SetDrawEdge, r.swipe, false)
	pcall(r.swipe.SetDrawBling, r.swipe, false)
	pcall(r.swipe.SetSwipeColor, r.swipe, 0, 0, 0, 0.6)
	-- The texts sit on the host, beside the body, never inside it: the icon's motion (Breathe, Pop scale the body;
	-- Bounce moves it) must not scale or shift the time left and the count - scaled text is redrawn stretched and off
	-- whole pixels (the user, 0.87.42: "..."). Anchored to the host, which
	-- never moves.
	r.texts = CreateFrame("Frame", nil, host)
	r.texts:SetAllPoints(host)
	r.texts:SetFrameLevel(r.swipe:GetFrameLevel() + 4) -- above the glow's holder and its parts (body + 2, + 3)
	r.timer = r.texts:CreateFontString(nil, "OVERLAY")
	r.timer:SetPoint("CENTER", host, "CENTER", 0, 0)
	r.count = r.texts:CreateFontString(nil, "OVERLAY")
	r.count:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 1, 0)
	-- A font before the engine writes into them (SetApplicationCount writes at once; a FontString without a font
	-- raises "Font not set"), as Modules/UnitFrames/Auras.lua does.
	for _, text in ipairs({ r.timer, r.count }) do
		if SystemFont_NamePlate then pcall(text.SetFontObject, text, SystemFont_NamePlate)
		else Style.SetFont(text, Style.GAME_FONT, 10, "OUTLINE") end
	end
	r.host = host
	if r.inEngine then Glow.Prepare(r.body) end
	return r
end

--------------------------------------------------------------------------------
-- The text on the icons (time left, count): font, size, outline, shadow and colour, set on each page
--------------------------------------------------------------------------------

local BLIZZARD = Style.BLIZZARD_TEXTURE

-- A page's text look from its settings: db[prefix .. "Font" / "Outline" / "Shadow" / "Color"] and "Under N s":
-- db[prefix .. "Under" / "UnderSec" / "UnderColor" / "UnderMotion"] (engine icons and previews; see UnderOf).
function P.TextLook(settings, prefix)
	return { font = settings[prefix .. "Font"], outline = settings[prefix .. "Outline"], shadow = settings[prefix .. "Shadow"],
		color = settings[prefix .. "Color"],
		under = { on = settings[prefix .. "Under"], sec = settings[prefix .. "UnderSec"], color = settings[prefix .. "UnderColor"],
			motion = settings[prefix .. "UnderMotion"] } }
end

-- The Auras page's three icon groups each have their own time text (the user, 2026-10-11: "..."): db[group .. "Timer" / "TimerFont" / "TimerSize" / "TimerOutline" / "TimerShadow" /
-- "TimerColor" / "TimerUnder*" / "Swipe"], group = "cc", "buff" or "debuff".
P.TIME_GROUPS = { "cc", "buff", "debuff" }

-- The font select's choices: "Default" (the nameplate font) first, then Style's and LibSharedMedia's.
function P.FontChoices()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = BLIZZARD, label = "Default" })
	return fonts
end

-- One text: "Default" outline is the plate name's own soft halo (SystemFont_NamePlate, the earlier fixed look); another
-- outline sets that flag. The shadow is set either way, so turning it off takes it away.
function P.StyleText(fontString, size, text)
	text = text or {}
	local font = (text.font and text.font ~= BLIZZARD) and text.font or nil
	local outline = text.outline or "default"
	if outline == "default" then
		if SystemFont_NamePlate then Style.ApplyDefaultOutline(fontString, SystemFont_NamePlate, size, font)
		else Style.SetFont(fontString, font or Style.GAME_FONT, size, "OUTLINE") end
	else
		if SystemFont_NamePlate then pcall(fontString.SetFontObject, fontString, SystemFont_NamePlate) end
		Style.SetFont(fontString, font, size, Style.Flags(outline, false))
	end
	local shadow = text.shadow and true or false
	pcall(fontString.SetShadowColor, fontString, 0, 0, 0, shadow and 1 or 0)
	pcall(fontString.SetShadowOffset, fontString, shadow and 1 or 0, shadow and -1 or 0)
end

-- The glow and the icon's motion from r.look (UI/Glow.lua), and the dark edge one physical pixel wide. On an engine
-- button (r.button, after HandOver) the loops go to the engine, which plays them whenever its aura shows - in combat
-- too, where the button is closed to us; Glow.Refresh (Reduce motion) touches it only while P.ButtonsOpen.
function P.GlowIcon(r)
	local look = r.look or {}
	local px = Glow.PixelSize(r.host)
	r.edge:ClearAllPoints()
	r.edge:SetPoint("TOPLEFT", r.body, "TOPLEFT", -px, px)
	r.edge:SetPoint("BOTTOMRIGHT", r.body, "BOTTOMRIGHT", px, -px)
	local style = look.glow
	if style == true then style = "soft" elseif type(style) ~= "string" then style = "none" end
	-- r.waiting: a frame of ours whose glow and motion wait for its time to drop under a threshold (Totems.lua)
	local anim = look.anim or "none"
	if r.waiting then style, anim = "none", "none" end
	-- one options table each per icon, filled again on every pass (Glow keeps the last one for Reduce motion)
	local glow = r.glowOpts or {}
	r.glowOpts = glow
	glow.style, glow.color, glow.size, glow.strength = style, look.glowColor, look.glowSize, look.glowStrength
	glow.iconSize, glow.gap, glow.engine, glow.fixed, glow.open = look.size, px, r.button, r.inEngine, P.ButtonsOpen
	Glow.Apply(r.body, glow)
	local motion = r.animOpts or {}
	r.animOpts = motion
	motion.kind, motion.iconSize, motion.engine, motion.open = anim, look.size, r.button, P.ButtonsOpen
	Glow.Animate(r.body, motion)
end

-- A page's glow look for one kind of icon: db[prefix .. "GlowStyle" / "GlowAuto" / "GlowTint" / "GlowSize" /
-- "GlowStrength"] and db[prefix .. "Anim"], with auto the kind's own colour.
function P.GlowLook(settings, prefix, auto, look)
	look = look or {}
	look.glow = settings[prefix .. "GlowStyle"] or "none"
	look.glowColor = Glow.Color(settings[prefix .. "GlowAuto"], settings[prefix .. "GlowTint"], auto)
	look.glowSize = (tonumber(settings[prefix .. "GlowSize"]) or 100) / 100
	look.glowStrength = (tonumber(settings[prefix .. "GlowStrength"]) or 85) / 100
	look.anim = settings[prefix .. "Anim"] or "none"
	return look
end

-- look = { size, glow (a Glow style, true = "soft", false = none), glowColor, glowSize, glowStrength, anim, timer,
-- timerSize, swipe, text = P.TextLook(...) }
function P.StyleIcon(r, look)
	r.look = look
	-- An engine icon not handed over yet (initializeFrame styles it, then P.HandOver) gets its glow and motion from
	-- HandOver, once the button is known: one glow layout per button (it was laid out twice, about a third of a new
	-- set's cost - the plate burst audit, 2026-10-12).
	local beforeHandOver = r.inEngine and not r.button
	if not beforeHandOver then P.GlowIcon(r) end
	pcall(r.swipe.SetDrawSwipe, r.swipe, look.swipe ~= false)
	r.texts:SetShown(look.timer ~= false)
	local text = look.text
	P.StyleText(r.timer, look.timerSize or 11, text)
	P.StyleText(r.count, math.max(6, (look.timerSize or 11) - 2), text)
	-- The time's colour: an engine button's text is coloured by its binding's curve (bound again when the colour
	-- changed; we run out of combat), ours directly.
	local color, under = text and text.color, text and text.under
	r.wantColor, r.wantUnder = color, under
	if r.button then
		local key = ColorKey(color, under)
		if r.colorKey and r.colorKey ~= key then
			if BindTime(r.button, r.timer, color, under) then r.colorKey = key end
		end
	elseif not beforeHandOver then -- (an engine icon's colour comes with HandOver's binding)
		-- a frame of ours with a plain time (the previews: look.left): the colour at that time, and the motion below
		-- the threshold as an alpha loop on its texts
		local left = tonumber(look.left)
		local cr, cg, cb = P.UnderColorAt(color, under, left or math.huge)
		r.timer:SetTextColor(cr, cg, cb, 1)
		local u = UnderOf(under)
		P.TextMotion(r, (u and left and left < u.sec) and u.motion or "none")
	end
end

-- The previews' stand-in for the engine curve's motion: an alpha loop on the texts frame (a frame of ours).
function P.TextMotion(r, kind)
	r.textMotion = r.textMotion or {}
	for name, group in pairs(r.textMotion) do if name ~= kind then pcall(group.Stop, group) end end
	pcall(r.texts.SetAlpha, r.texts, 1)
	r.textKind = (kind == "flash" or kind == "pulse") and kind or nil
	if not r.textKind then return end
	local group = r.textMotion[kind]
	if not group then
		group = r.texts:CreateAnimationGroup()
		if kind == "flash" then
			group:SetLooping("REPEAT")
			local off = group:CreateAnimation("Alpha")
			off:SetFromAlpha(1) off:SetToAlpha(0.15) off:SetDuration(0.01) off:SetStartDelay(UNDER_STEP) off:SetOrder(1)
			local on = group:CreateAnimation("Alpha")
			on:SetFromAlpha(0.15) on:SetToAlpha(1) on:SetDuration(0.01) on:SetStartDelay(UNDER_STEP) on:SetOrder(2)
		else
			group:SetLooping("BOUNCE")
			local fade = group:CreateAnimation("Alpha")
			fade:SetFromAlpha(1) fade:SetToAlpha(0.35) fade:SetDuration(UNDER_STEP)
		end
		r.textMotion[kind] = group
	end
	if not (ns.Motion and ns.Motion.reduced) then pcall(group.Play, group) end
end

-- An engine button gets its regions: icon, sweep, time left (and count). Runs inside the engine's securecallfunction
-- (Blizzard_AuraContainerFrameProviders.lua:79): an error must not leave it.
function P.HandOver(button, r, withCount)
	button:SetIcon(r.icon)
	button:SetDurationCooldown(r.swipe)
	BindTime(button, r.timer, r.wantColor, r.wantUnder)
	r.button, r.colorKey = button, ColorKey(r.wantColor, r.wantUnder)
	if withCount then button:SetApplicationCount(r.count) end
	-- the glow's and the motion's loops go to the engine now that the button is known (UI/Glow.lua)
	P.GlowIcon(r)
	-- Clicks go through to the plate (targeting); no tooltip over a plate.
	pcall(button.EnableMouse, button, false)
	pcall(button.SetMouseMotionEnabled, button, false)
	pcall(button.SetMouseClickEnabled, button, false)
end

--------------------------------------------------------------------------------
-- The engine: kinds of sets, pools, binding
--------------------------------------------------------------------------------

-- A filter string this client's AuraUtil accepts (AddAuraGroup asserts on it); rejected ones are kept for the probe.
local validCache, rejected = {}, {}
function P.ValidFilter(filter)
	local answer = validCache[filter]
	if answer ~= nil then return answer end
	local ok, valid = pcall(function() return AuraUtil and AuraUtil.IsValidFilterString and AuraUtil.IsValidFilterString(filter) end)
	answer = ok and valid == true
	validCache[filter] = answer
	if not answer then rejected[filter] = true end
	return answer
end

-- The first of the candidates that is valid, or nil.
function P.PickFilter(candidates)
	for _, filter in ipairs(candidates) do
		if P.ValidFilter(filter) then return filter end
	end
end

-- The buttons are closed to addon code while auras are secret (CustomAuraContainerConstants: DenyTaintedAccessWhen-
-- AurasAreSecret): their look is set only out of combat and while the client says auras are not secret.
function P.ButtonsOpen()
	if InCombatLockdown() then return false end
	local should = C_Secrets and C_Secrets.ShouldAurasBeSecret
	if should then
		local ok, secret = pcall(should)
		if not ok or issecret(secret) or secret == true then return false end
	end
	return true
end

local stash = CreateFrame("Frame") -- hidden parent of the sets no plate holds
stash:Hide()
P.stash = stash

-- Putting a set's top frame (an aura container, a totem holder) on a plate's unit frame, and back.
-- On the plate is the normal case: the container then follows everything the engine does to the plate every frame
-- without an event - its distance scale, its fading, its depth among the other plates, its hiding. This SetParent is
-- allowed: what the game refuses is moving a frame under one that carries forbidden aspects ("child object would
-- inherit forbidden aspects"), and Blizzard's plates carry none (no ForbiddenAspects in Blizzard_NamePlates; only
-- Blizzard_AuraButton.xml, TargetFrameAuraContainer.xml, ForbiddenAspectTemplates.xml and DebugTools have them) - the
-- 0.87.41 error came from UI/Glow.lua moving a holder into an aura button. The container's own aspects only reach its
-- children and frames anchored to it, never its parent. Still guarded: if the game ever refuses, the frame goes
-- "loose" - under `home`, a shown frame of ours on the world (where the plates hang, so Alt+Z hides neither), anchored
-- to the plate from outside (anchoring FROM a frame to a plate needs no aspect), in the plate's strata above it, at the
-- plate's effective scale (refreshed on target, UI scale and display changes; a loose frame does not follow the
-- distance scale or the fading, which have no event). NAME_PLATE_UNIT_REMOVED hides it either way.
local home = CreateFrame("Frame", nil, WorldFrame or UIParent)
home:SetSize(1, 1)
home:SetPoint("CENTER")
P.home = home
local loose = setmetatable({}, { __mode = "k" }) -- top frame -> the plate's unit frame it follows from outside

-- The target, UI scale and display changes that move a loose frame's scale: registered only while one is loose
-- (Task 10: nothing while every frame sits on its plate, the normal case).
local looseEvents = CreateFrame("Frame")
local LOOSE_EVENTS = { "PLAYER_TARGET_CHANGED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }
local looseListening = false
local function LooseEvents()
	local want = next(loose) ~= nil
	if want == looseListening then return end
	looseListening = want
	for _, event in ipairs(LOOSE_EVENTS) do
		if want then pcall(looseEvents.RegisterEvent, looseEvents, event) else looseEvents:UnregisterEvent(event) end
	end
end

local function FollowPlate(object, frame)
	local okP, plateScale = pcall(frame.GetEffectiveScale, frame)
	local okH, homeScale = pcall(home.GetEffectiveScale, home)
	local scale = 1
	if okP and okH and type(plateScale) == "number" and type(homeScale) == "number" and not issecret(plateScale)
		and not issecret(homeScale) and plateScale > 0 and homeScale > 0 then
		scale = plateScale / homeScale
	end
	pcall(object.SetScale, object, scale)
end

local function PlateStrata(object, frame)
	local ok, strata = pcall(frame.GetFrameStrata, frame)
	if ok and type(strata) == "string" and not issecret(strata) then pcall(object.SetFrameStrata, object, strata) end
end

-- object onto frame (a plate's unit frame), `extra` levels above it. Returns "plate" or "loose"; raises when neither
-- parent is accepted (BindUnit's pcall keeps it in kind.lastError and the plate goes without).
function P.AttachToPlate(object, frame, extra)
	if pcall(object.SetParent, object, frame) then
		loose[object] = nil
		pcall(object.SetScale, object, 1)
	elseif pcall(object.SetParent, object, home) then
		loose[object] = frame
		FollowPlate(object, frame)
	else
		error("SetParent refused for both the plate and our own frame")
	end
	PlateStrata(object, frame)
	pcall(object.SetFrameLevel, object, P.LevelAbove(frame, extra))
	LooseEvents()
	return loose[object] and "loose" or "plate"
end

-- Back to the hidden stash (or left hidden where it is, if even that is refused).
function P.DetachFromPlate(object)
	object:Hide()
	loose[object] = nil
	pcall(object.SetParent, object, stash)
	object:ClearAllPoints()
	LooseEvents()
end

function P.IsLoose(object) return loose[object] ~= nil end

-- An aura container is switched on once, when its set is made, and from then on only shown and hidden (reference
-- addons audit 2026-11-20, B1). Each of SetUnit (another unit), Show / Hide (OnShow_Intrinsic / OnHide_Intrinsic) and
-- SetEnabled (a change) unregisters and registers the container's events and asks for a full aura rebuild
-- (Blizzard_AuraContainer.lua:28-48, 71-79, 161-189): with SetEnabled(true / false) on every bind a plate hand-out
-- paid three of each and a take-back two. Its events are only registered while it is visible and on
-- (ShouldRegisterForDynamicEvents), so a hidden one costs nothing: a set off its plate, or every set of a kind turned
-- off, listens to nothing. It is hidden before it is switched on: a shown, enabled container without a unit would
-- register UNIT_AURA for no unit (the table index is nil, AuraContainerUtil.AddUnitEventRegistration) the moment the
-- first hand-out puts it on a plate, before SetUnit. A set goes on a plate with AttachToPlate, SetUnit, Show; off it
-- with DetachFromPlate (which hides it).
function P.EnableOnce(container)
	container:Hide()
	container:SetEnabled(true)
end

looseEvents:SetScript("OnEvent", Guard(function()
	for object, frame in pairs(loose) do FollowPlate(object, frame) end
end))

local kinds, kindOrder = {}, {}
P.kinds = kinds
local generation = 1 -- bumped on every settings change of any kind: a set behind it gets its filters again
local restylePending = false

-- spec: Active() -> bool; Wants(unit, frame) -> bool; New() -> set; Bind(set, unit, frame); Unbind(set);
--       Restyle(set) (out of combat); Apply(set) (filters and other per-settings state, any time); prebuild = n
--       (sets built ahead).
--       A stepped kind has Begin() -> set (its top frame, nothing in it yet) and Step(set) -> true once the set has all
--       the settings want (one part, an aura group, added per call) instead of New: its sets come from the builder
--       below, out of combat, never in the frame its plates are handed out.
function P.RegisterKind(name, spec)
	spec.name = name
	spec.free, spec.all, spec.bound = {}, {}, {}
	spec.queue, spec.waiting, spec.head, spec.tail = {}, {}, 1, 0 -- stepped kinds: the plates waiting for a set, in order
	kinds[name] = spec
	kindOrder[#kindOrder + 1] = spec
end

-- What the sets cost so far (/spookie probe friendly): sets built inside a hand-out (combat, or a kind that is not
-- stepped), sets and parts the builder made, the frames it worked in, its worst frame and worst single step in ms (and
-- what that step was), the frames it sat out to pay back a long step, sets dropped, and the cost per kind of step.
local stats = { inHandOut = 0, built = 0, steps = 0, frames = 0, worst = 0, worstStep = 0, worstWhat = nil, rested = 0,
	dropped = 0, cost = {}, count = {}, loadingFrames = 0 }

local function Failed(kind, err)
	kind.failed = (kind.failed or 0) + 1
	kind.lastError = tostring(err)
end

-- A set just made joins its kind (kind.all: restyled and given new filters with the others).
local function Adopt(kind, set)
	set.kind = kind
	kind.all[#kind.all + 1] = set
	-- a kind whose initializeFrame styles each button (styledOnInit) needs no second pass over a set just built
	if not kind.styledOnInit then
		if P.ButtonsOpen() and kind.Restyle then pcall(kind.Restyle, set) else restylePending = true end
	end
	return set
end

-- A stepped kind's set begun (its top frame), and one part more: done (the set is complete now), what (the part's name
-- for the probe - "group", "slot" - or nil when nothing was added) and failed (the step raised: the kind's
-- failed / lastError say why; the builder drops such a set, a whole set built at once keeps it as it is).
local function BeginSet(kind)
	local ok, set = pcall(kind.Begin)
	if not ok or type(set) ~= "table" then
		Failed(kind, not ok and set or "no set")
		return nil
	end
	return Adopt(kind, set)
end

local MAX_PARTS = 200 -- a stepped set has at most this many parts (Friendly.lua: five groups of ten buttons, each a step)
local function StepSet(kind, set)
	local ok, done, what = pcall(kind.Step, set)
	if not ok then
		Failed(kind, done)
		return true, nil, true
	end
	return done and true or false, what, false
end

local function FinishSet(kind, set)
	for _ = 1, MAX_PARTS do
		if StepSet(kind, set) then return end
	end
end

-- A whole set now (its buttons styled inside the engine's initializeFrame: Friendly.lua defers nothing in combat).
local function NewSet(kind)
	if kind.Begin then
		local set = BeginSet(kind)
		if set then FinishSet(kind, set) end
		return set
	end
	local ok, set = pcall(kind.New)
	if not ok or type(set) ~= "table" then
		Failed(kind, not ok and set or "no set")
		return nil
	end
	return Adopt(kind, set)
end

-- A set for a plate handed out now: a free one, else the one the builder had begun (finished now), else a new one.
local function Acquire(kind)
	local set = table.remove(kind.free)
	if set then return set end
	stats.inHandOut = stats.inHandOut + 1
	set = kind.building
	if set then
		kind.building = nil
		FinishSet(kind, set)
		return set
	end
	return NewSet(kind)
end

-- A set the builder could not finish (a step raised): out of the pool for good (its frames stay hidden in the stash).
-- A set on a plate is taken off it first. A recheck running over kind.all keeps its place.
local function Drop(kind, set)
	local unit = set.unit
	if unit and kind.bound[unit] == set then
		kind.bound[unit] = nil
		if kind.Unbind then pcall(kind.Unbind, set) end
		set.unit, set.frame = nil, nil
	end
	for index, other in ipairs(kind.free) do
		if other == set then
			table.remove(kind.free, index)
			break
		end
	end
	for index, other in ipairs(kind.all) do
		if other == set then
			table.remove(kind.all, index)
			if kind.recheck and index < kind.recheck then kind.recheck = kind.recheck - 1 end
			break
		end
	end
	if kind.building == set then kind.building = nil end
	stats.dropped = stats.dropped + 1
	return unit
end

local function Release(kind, set)
	if kind.Unbind then pcall(kind.Unbind, set) end
	set.unit, set.frame = nil, nil
	kind.free[#kind.free + 1] = set
end

-- The plate's unit frame once Blizzard has set it to this unit, else nil (the protected ones: nil, forbidden: skipped).
local function UnitFrameOf(unit)
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then return end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	if not ok or not plate then return end
	local okF, forbidden = pcall(plate.IsForbidden, plate)
	if not okF or forbidden then return end
	local frame = plate.UnitFrame
	if not frame then return end
	local okU, frameForbidden = pcall(frame.IsForbidden, frame)
	if not okU or frameForbidden then return end
	if frame.unit ~= unit then return end
	return frame
end
P.UnitFrameOf = UnitFrameOf

-- A plate taken back: its sets go back to their pools, and it leaves every queue it waited in.
local function UnbindUnit(unit)
	for _, kind in ipairs(kindOrder) do
		kind.waiting[unit] = nil
		local set = kind.bound[unit]
		if set then
			kind.bound[unit] = nil
			Release(kind, set)
		end
	end
end

local missed = false -- a plate that wanted a set but got none (combat refused it): bound again after combat
local unitKinds = {} -- unit token -> P.UnitKind when it was last bound (plain strings, never secrets)

local function BindSet(kind, set, unit, frame)
	set.unit, set.frame = unit, frame
	kind.bound[unit] = set
	if set.generation ~= generation and kind.Apply then
		set.generation = generation
		pcall(kind.Apply, set)
	end
	local ok, err = pcall(kind.Bind, set, unit, frame)
	if not ok then kind.lastError = tostring(err) end
end

--------------------------------------------------------------------------------
-- The builder (the plate burst audit, 2026-10-12): V or Shift-V in a city hands out 40-60 plates in one frame, and a
-- friendly player's set is about 40 engine aura buttons, each with frames, textures and its glow. Built in that frame,
-- one per player, they froze the game for most of a second ("it lags most when you turn nameplates on and off in a
-- city"). So, as BetterBlizzPlates' Forever build and Plater do with their pools, a stepped kind's sets are built - and
-- bound - outside the hand-out frame:
--   * out of combat every plate of a stepped kind waits in its kind's queue (no table or closure per plate: the unit's
--     frame in kind.waiting, the token in kind.queue); the kind's Wants is asked when its turn comes;
--   * one shared timer (Builder, the same function every frame) does the work a step at a time: a free set handed to
--     the first plate in the queue that still has the same unit frame, still wants one and has none (a plate taken
--     back before then left the queue already, UnbindUnit); else a step of a new set - its container, one aura group
--     or slot (the engine makes a group's ten buttons in one call, the smallest unit its API has), or one button styled
--     (Friendly.lua styles a group's buttons a step each out of combat). A set is handed out once complete;
--   * the budget, BUILD_BUDGET ms a frame shared by every kind, is kept by each kind of step's measured cost (in game
--     a group was 18 ms, 0.89.0 probe): another step only while the one expected fits, so a frame goes over by one step
--     at most, and a frame that did go over is paid back by the next ones (they sit out, stats.rested);
--   * then it adds what a settings change left short (a group switched on) to every set, bound ones too, and builds
--     spare sets up to the kind's prebuild at one step per frame (login and idle);
--   * in combat only plates are served, never spares or short sets (those wait for PLAYER_REGEN_ENABLED). An urgent
--     kind (Friendly.lua's group members) gets a whole set at once there, in the hand-out frame, as before; any other
--     kind (strangers' light sets) keeps to the budget. Both are safe in combat: the engine's initializeFrame runs
--     before it closes the buttons (rulebook "Glows and motion on engine aura buttons").
--------------------------------------------------------------------------------
local BUILD_BUDGET = 3 -- ms of building per frame, every kind together
local MAX_DEBT = 30 -- ms: a long step is paid back over at most this many ms of frames sat out
local MAX_STEPS = 100 -- steps of one kind in one frame, however cheap they measure (a clock that does not move)
local builderQueued = false
local debt = 0 -- ms the last frames went over the budget, still to be paid back
local Builder -- below

-- Loading screens (reference addons audit 2026-11-20, B5; BetterBlizzPlates' Forever build builds its pool unbudgeted
-- there): between LOADING_SCREEN_ENABLED and LOADING_SCREEN_DISABLED the screen is black, so out of combat the spare
-- sets are built with LOADING_BUDGET ms a frame instead of a few, spares and short sets too as many steps as fit (one a
-- frame otherwise): one such frame's work in the ENABLED event itself (whether timers run behind a loading screen is
-- not measured), then a frame at a time while the screen lasts. Both events are on this file's events frame,
-- registered only while a kind is on (UpdateEvents). Not covered: the loading screen of the login and of a /reload,
-- whose ENABLED came before this file listened (sets are built at PLAYER_ENTERING_WORLD there, at the normal budget,
-- as before; whether that event comes before the screen lifts is not measured, NavigationMap.lua stats.warmLead). A
-- zone's loading screen finds work only where the pools are short (a set dropped, a group switched on since).
local LOADING_BUDGET = 50
-- (a cap of LOADING_MAX seconds: a LOADING_SCREEN_DISABLED that never came must not leave the large budget on)
local LOADING_MAX = 30
local loading, loadingAt = false, 0
local function Behind() return loading and GetTime() - loadingAt < LOADING_MAX end
local function Loading() return Behind() and not InCombatLockdown() end

local function QueueBuilder()
	if builderQueued then return end
	builderQueued = true
	C_Timer.After(0, Builder)
end

local function Spare(kind)
	local n = kind.prebuild
	if type(n) == "function" then
		local ok, value = pcall(n)
		n = ok and value
	end
	return tonumber(n) or 0
end

-- A plate in its kind's queue (once, however often it is asked).
-- The queue runs from kind.head to kind.tail (served entries are left behind, not removed: no holes for #).
local function Wait(kind, unit, frame)
	if kind.waiting[unit] == frame then return end
	kind.waiting[unit] = frame
	kind.tail = kind.tail + 1
	kind.queue[kind.tail] = unit
	QueueBuilder()
end

local function DropQueue(kind)
	wipe(kind.waiting)
	wipe(kind.queue)
	kind.head, kind.tail = 1, 0
end

-- The first plate in the queue that still wants a set; the ones taken back, handed to another unit, bound meanwhile
-- or no longer wanted leave on the way. A token queued twice (taken back and handed out again) is served once.
local function NextWaiting(kind)
	local queue, waiting = kind.queue, kind.waiting
	while kind.head <= kind.tail do
		local unit = queue[kind.head]
		local frame = waiting[unit]
		if frame and not kind.bound[unit] and UnitFrameOf(unit) == frame then
			local ok, wants = pcall(kind.Wants, unit, frame)
			if ok and wants then return unit, frame end
		end
		waiting[unit] = nil
		kind.head = kind.head + 1
	end
	-- all served or gone: the queue starts over
	wipe(queue)
	kind.head, kind.tail = 1, 0
end

-- The first waiting plate gets `set`.
local function Serve(kind, set, unit, frame)
	kind.waiting[unit] = nil
	kind.head = kind.head + 1
	BindSet(kind, set, unit, frame)
end

-- One step of a stepped kind's work: its class - "plate" (a waiting plate was served or its set grew), "spare" (a
-- spare or short set grew), "dropped" (a step raised, the set is gone) or nil when there is nothing left to do - and
-- what it was ("serve", "begin", or the kind's part: "group", "slot"). platesOnly (combat): plates alone.
local function Work(kind, platesOnly)
	local unit, frame = NextWaiting(kind)
	if unit and #kind.free > 0 then
		Serve(kind, table.remove(kind.free), unit, frame)
		return "plate", "serve"
	end
	if unit or (not platesOnly and (kind.building or (not kind.noSpares and #kind.all < Spare(kind)))) then
		local set = kind.building
		local what = "begin"
		if not set then
			set = BeginSet(kind)
			if not set then
				-- the kind cannot make sets now: nobody waits for one, no spare is tried again before a settings change
				kind.noSpares = true
				DropQueue(kind)
				return nil
			end
			kind.building = set
		else
			local done, part, failed = StepSet(kind, set)
			what = part or "check"
			if failed then
				-- dropped; nothing more of this kind this frame (its Active is asked again next frame)
				Drop(kind, set)
				stats.steps = stats.steps + 1
				return "dropped", what
			elseif done or not part then
				kind.building = nil
				stats.built = stats.built + 1
				if unit then Serve(kind, set, unit, frame) else kind.free[#kind.free + 1] = set end
			end
		end
		stats.steps = stats.steps + 1
		return unit and "plate" or "spare", what
	end
	if platesOnly then return nil end
	-- sets a settings change left short (kind.recheck: the next one to look at, from ApplyChanges); complete ones are
	-- passed over in the same call
	while kind.recheck do
		local set = kind.all[kind.recheck]
		if not set then
			kind.recheck = nil
			return nil
		end
		local done, part, failed = StepSet(kind, set)
		if failed then
			-- a set a step left half made is not kept: dropped (off its plate first; the next set moved into this
			-- index), and its plate asks for another
			local unit = Drop(kind, set)
			local frame = unit and UnitFrameOf(unit)
			if frame then Wait(kind, unit, frame) end
			stats.steps = stats.steps + 1
			return "dropped", part
		end
		if done or not part then kind.recheck = kind.recheck + 1 end
		if part then
			stats.steps = stats.steps + 1
			return "spare", part
		end
	end
	return nil
end

local function HasWork(kind, platesOnly)
	if kind.head <= kind.tail then return true end
	if platesOnly then return false end
	return kind.building ~= nil or kind.recheck ~= nil or (not kind.noSpares and #kind.all < Spare(kind))
end

-- The cost of a kind of step: measured, smoothed (each new measure a third).
local function Learn(what, spent)
	spent = math.max(0, spent)
	local was = stats.cost[what]
	stats.cost[what] = was and (was * 2 + spent) / 3 or spent
	stats.count[what] = (stats.count[what] or 0) + 1
	if spent > stats.worstStep then stats.worstStep, stats.worstWhat = spent, what end
end

-- One frame's work; true when there is more to do.
local function BuildFrame()
	local combat = InCombatLockdown()
	-- behind a loading screen, out of combat: the larger budget, spares stepped as long as they fit, nothing paid back
	local fast = Behind() and not combat
	if fast then debt = 0 end
	-- a frame that went over the budget is paid back first: this one sits out (the budgeted work; an urgent kind's
	-- plates in combat are served all the same) while the debt is a budget or more
	local resting = debt >= BUILD_BUDGET
	local allowance = (fast and LOADING_BUDGET or BUILD_BUDGET) - debt
	if resting then
		debt = debt - BUILD_BUDGET
		stats.rested = stats.rested + 1
	else
		debt = 0
	end
	local started = debugprofilestop()
	local worked, more, expect = false, false, 0
	for _, kind in ipairs(kindOrder) do
		if kind.Begin then
			local okA, active = pcall(kind.Active)
			if not (okA and active) then
				DropQueue(kind)
			elseif combat and kind.urgent then
				-- an urgent kind in combat: a waiting plate gets a whole set now, as a plate handed out in combat does
				local unit, frame = NextWaiting(kind)
				while unit do
					local set = Acquire(kind)
					if not set then
						missed = true
						DropQueue(kind)
						break
					end
					Serve(kind, set, unit, frame)
					unit, frame = NextWaiting(kind)
				end
			elseif resting then
				more = more or HasWork(kind, combat)
			else
				-- waiting plates: another step while the one expected (the last step's kind, as measured) still fits in
				-- the frame's allowance - the frame's very first step always runs; spares and short sets: one step a
				-- frame, out of combat only
				if not worked or (debugprofilestop() - started) + expect <= allowance then
					local steps = 0
					repeat
						steps = steps + 1
						local before = debugprofilestop()
						local class, what = Work(kind, combat)
						local now = debugprofilestop()
						if class then
							worked = true
							Learn(what or "step", now - before)
							expect = stats.cost[what or "step"] or 0
						end
					until (class ~= "plate" and not (fast and class == "spare")) or (now - started) + expect > allowance
						or steps >= MAX_STEPS
				end
				more = more or HasWork(kind, combat)
			end
		end
	end
	if worked then
		local spent = math.max(0, debugprofilestop() - started)
		stats.frames = stats.frames + 1
		if fast then
			stats.loadingFrames = stats.loadingFrames + 1 -- not the worst frame: nobody saw it
		elseif spent > stats.worst then
			stats.worst = spent
		end
		if spent > allowance then debt = math.min(MAX_DEBT, spent - allowance) end
	end
	return more
end

Builder = Guard(function()
	builderQueued = false
	if BuildFrame() then
		QueueBuilder()
	else
		debt = 0 -- idle: nothing to pay back into
	end
end)

-- For the probe and the harness: what the sets cost so far, and whether the builder still has work queued.
function P.BuildStats()
	local waiting = 0
	for _, kind in ipairs(kindOrder) do
		for _ in pairs(kind.waiting) do waiting = waiting + 1 end
	end
	local cost = {}
	for what, ms in pairs(stats.cost) do cost[what] = { ms = ms, count = stats.count[what] or 0 } end
	return { inHandOut = stats.inHandOut, built = stats.built, steps = stats.steps, frames = stats.frames, worst = stats.worst,
		worstStep = stats.worstStep, worstWhat = stats.worstWhat, rested = stats.rested, dropped = stats.dropped, cost = cost,
		waiting = waiting, loadingFrames = stats.loadingFrames, loading = loading }
end
function P.BuilderBusy() return builderQueued end
P.BUILD_BUDGET = BUILD_BUDGET

-- One kind's set on one plate, when the kind is on and wants that unit. A stepped kind's plate waits for the builder
-- (its Wants is asked there), out of combat always, in combat unless the kind is urgent (a whole set at once, as
-- before). plateKind (P.UnitKind, from BindUnit): a kind with spec.plateKind leaves other plates out of its queue.
local function BindKind(kind, unit, frame, plateKind)
	local okA, active = pcall(kind.Active)
	if not (okA and active) then return end
	if kind.Begin and not (kind.urgent and InCombatLockdown()) then
		if kind.plateKind and plateKind ~= nil and plateKind ~= kind.plateKind then return end
		Wait(kind, unit, frame)
		return
	end
	local okW, wants = pcall(kind.Wants, unit, frame)
	if not (okW and wants) then return end
	local set = Acquire(kind)
	if not set then
		missed = true
		return
	end
	BindSet(kind, set, unit, frame)
end

-- One plate brought in line with one kind (Friendly.lua: its roster answer changed, a stranger's auras ran out): its
-- set released when no longer wanted, one asked for when wanted now.
function P.RefreshUnit(name, unit)
	local kind = kinds[name]
	if not kind then return end
	local frame = UnitFrameOf(unit)
	local set = kind.bound[unit]
	if set then
		local okA, active = pcall(kind.Active)
		local okW, wants = pcall(kind.Wants, unit, set.frame)
		if okA and active and okW and wants and frame == set.frame then return end
		kind.bound[unit] = nil
		Release(kind, set)
	end
	if frame and kind.waiting[unit] ~= frame then BindKind(kind, unit, frame) end
end

-- A plate offered to one kind again (Friendly.lua: a stranger whose auras changed): bound when it now wants a set.
function P.Offer(name, unit)
	local kind = kinds[name]
	if not kind or kind.bound[unit] or kind.waiting[unit] then return end
	local frame = UnitFrameOf(unit)
	if frame then BindKind(kind, unit, frame) end
end

local function BindUnit(unit, frame)
	local plateKind = P.UnitKind(unit)
	unitKinds[unit] = plateKind
	for _, kind in ipairs(kindOrder) do BindKind(kind, unit, frame, plateKind) end
end

-- A plate on screen bound afresh (UNIT_FACTION). A plate Blizzard has not set up yet is the plate bus's: it hands it
-- out once it is ready.
local function Rebind(unit)
	UnbindUnit(unit)
	local frame = UnitFrameOf(unit)
	if frame then BindUnit(unit, frame) end
end

-- Every plate on screen bound afresh from the current settings.
local function RebindAll()
	for _, kind in ipairs(kindOrder) do
		for unit in pairs(kind.bound) do UnbindUnit(unit) end
	end
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		local unit = frame and frame.unit
		if type(unit) == "string" and UnitFrameOf(unit) == frame then BindUnit(unit, frame) end
	end
end

-- One kind brought in line with the plates on screen: a set where it is wanted now, none where it is no longer
-- wanted (Friendly.lua: icons on your group only, after a roster change). The other kinds' sets are left alone, so a
-- totem's clock does not restart.
function P.RebindKind(name)
	local kind = kinds[name]
	if not kind then return end
	for unit, set in pairs(kind.bound) do
		local okA, active = pcall(kind.Active)
		local okW, wants = pcall(kind.Wants, unit, set.frame)
		if not (okA and active and okW and wants) or UnitFrameOf(unit) ~= set.frame then
			kind.bound[unit] = nil
			Release(kind, set)
		end
	end
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		local unit = frame and frame.unit
		if type(unit) == "string" and not kind.bound[unit] and UnitFrameOf(unit) == frame then BindKind(kind, unit, frame) end
	end
end

local function RestyleAll()
	if not P.ButtonsOpen() then restylePending = true return end
	restylePending = false
	for _, kind in ipairs(kindOrder) do
		if kind.Restyle then
			for _, set in ipairs(kind.all) do pcall(kind.Restyle, set) end
		end
	end
end

-- Whether any kind (enemy auras, friendly icons, totems) is on: only then does this file listen to anything.
local function AnyKind()
	for _, kind in ipairs(kindOrder) do
		local ok, active = pcall(kind.Active)
		if ok and active then return true end
	end
	return false
end

local UpdateEvents -- below (the events frame)

-- A module's settings changed: filters, places and looks again, once per frame however many settings changed.
local changeQueued = false
local function ApplyChanges()
	changeQueued = false
	generation = generation + 1
	for _, kind in ipairs(kindOrder) do
		if kind.Apply then
			for _, set in ipairs(kind.all) do
				set.generation = generation
				pcall(kind.Apply, set)
			end
		end
	end
	RestyleAll()
	RebindAll()
	-- a stepped kind's sets may lack a group switched on now: the builder looks at each of them (out of combat)
	for _, kind in ipairs(kindOrder) do
		if kind.Begin then kind.recheck, kind.noSpares = 1, nil end
	end
	QueueBuilder()
end
function P.Changed()
	UpdateEvents() -- at once: a kind turned off stops listening now (its sets go in ApplyChanges next frame)
	if changeQueued then return end
	changeQueued = true
	C_Timer.After(0, Guard(ApplyChanges))
end
P.ApplyChanges = Guard(ApplyChanges) -- at once (the harness)

-- Sets built ahead out of combat, a few per frame, so a fight does not start by building them (a stepped kind's by
-- the builder, one step a frame). PREBUILD_BUDGET ms a frame, LOADING_BUDGET behind a loading screen.
local PREBUILD_BUDGET = 4
local prebuildQueued = false
local GuardedPrebuild -- below
-- One frame's sets; true when it stopped on the budget.
local function PrebuildPass()
	if InCombatLockdown() then return false end
	local budget = Loading() and LOADING_BUDGET or PREBUILD_BUDGET
	local started = debugprofilestop()
	for _, kind in ipairs(kindOrder) do
		local okA, active = pcall(kind.Active)
		while not kind.Begin and okA and active and #kind.all < Spare(kind) do
			local set = NewSet(kind)
			if not set then break end
			kind.free[#kind.free + 1] = set
			if debugprofilestop() - started > budget then return true end
		end
	end
	return false
end
local function QueuePrebuild()
	if prebuildQueued then return end
	prebuildQueued = true
	C_Timer.After(0, GuardedPrebuild)
end
local function Prebuild()
	prebuildQueued = false
	if PrebuildPass() then QueuePrebuild() end
end
GuardedPrebuild = Guard(Prebuild)
function P.Prebuild()
	QueueBuilder()
	QueuePrebuild()
end

-- A loading screen came up (out of combat): one frame of each at the loading budget now, in the event, and the rest a
-- frame at a time (the queued timers, at the loading budget while the screen lasts). Neither runs a second chain: a
-- timer already queued stays the only one.
local function BuildBehindLoading()
	if InCombatLockdown() then return end
	if PrebuildPass() then QueuePrebuild() end
	if BuildFrame() then QueueBuilder() end
end

-- Harness: every pool dropped (the sets hidden), so a test can build them again against a stand-in engine.
function P.DropPools()
	for _, kind in ipairs(kindOrder) do
		for unit in pairs(kind.bound) do UnbindUnit(unit) end
		for _, set in ipairs(kind.all) do
			if set.container then pcall(set.container.Hide, set.container) end
			if set.holder then pcall(set.holder.Hide, set.holder) end
		end
		kind.all, kind.free, kind.bound = {}, {}, {}
		DropQueue(kind)
		kind.building, kind.recheck, kind.noSpares = nil, nil, nil
	end
	validCache, rejected = {}, {}
	formatter, lowCurve, fastBinding, secondsFormatter = nil, nil, nil, nil
end

function P.BoundSet(kindName, unit)
	local kind = kinds[kindName]
	return kind and kind.bound[unit]
end

-- Plates handed out and taken back come from the plate bus (PlateBus.lua, Task 10): looked up once there, and only
-- while a kind is on. Order 40: after Filters, the Health bar page and the cast timer, before Totems and Friendly.
ns.PlateBus.Add("plateAuras", {
	order = 40,
	Active = AnyKind,
	Added = function(frame, unit)
		UnbindUnit(unit)
		BindUnit(unit, frame)
	end,
	Removed = function(_, unit) UnbindUnit(unit) end,
})

-- The rest of this file's events, registered only while a kind is on (UpdateEvents, from every P.Changed).
local events = CreateFrame("Frame")
local EVENTS = { "UNIT_FACTION", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_ENABLED",
	"LOADING_SCREEN_DISABLED" }
local eventsOn = false
UpdateEvents = function()
	local want = AnyKind()
	if want ~= eventsOn then
		eventsOn = want
		for _, event in ipairs(EVENTS) do
			if want then pcall(events.RegisterEvent, events, event) else events:UnregisterEvent(event) end
		end
		-- not listening: no LOADING_SCREEN_DISABLED would end the loading budget
		if not want then loading = false end
	end
	ns.PlateBus.Update()
end
P.UpdateEvents = UpdateEvents
events:SetScript("OnEvent", Guard(function(_, event, unit)
	if event == "UNIT_FACTION" then
		-- an enemy turned friendly (a duel ends, a mind control): its sets follow - only when its kind changed (a
		-- rebind restarts a totem's clock when its GUID is secret)
		if type(unit) == "string" and not issecret(unit) and unit:find("^nameplate") then
			local kind = P.UnitKind(unit)
			if kind ~= unitKinds[unit] then Rebind(unit) end
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if restylePending then RestyleAll() end
		if missed then missed = false RebindAll() end
		P.Prebuild()
	elseif event == "PLAYER_ENTERING_WORLD" then
		P.Prebuild()
	elseif event == "LOADING_SCREEN_ENABLED" then
		loading, loadingAt, debt = true, GetTime(), 0
		BuildBehindLoading()
	elseif event == "LOADING_SCREEN_DISABLED" then
		loading, debt = false, 0
	end
end))

-- The plate kind of a unit: "enemy", "friendlyPlayer", "friendlyNpc" or nil; and whether it is a player (nil when
-- the client keeps that secret). Secrets are never compared: a secret "can attack" counts as an enemy.
function P.UnitKind(unit)
	local okP, isPlayer = pcall(UnitIsPlayer, unit)
	local player
	if okP and not issecret(isPlayer) then player = isPlayer and true or false end
	local okA, attack = pcall(UnitCanAttack, "player", unit)
	if not okA then return nil, player end
	if issecret(attack) or attack then return "enemy", player end
	if player == true then return "friendlyPlayer", player end
	if player == false then return "friendlyNpc", player end
	return nil, player
end

-- Our anchor frames beside a plate: "left" of the health bar, "right" of the level box (or bar), or "above" it.
-- inner: another anchor of ours on the same side, which this one goes beyond. lift: room kept above the bar.
-- gap: the icon's Spacing (px between it and the bar, the level box or the other big icon; 4 by default, 8 beyond
-- the level box as before).
function P.PlaceSide(anchor, frame, side, x, y, inner, lift, gap)
	local health = frame.HealthBarsContainer
	if not health then return end
	gap = tonumber(gap) or 4
	anchor:ClearAllPoints()
	if side == "left" then
		if inner then anchor:SetPoint("RIGHT", inner, "LEFT", -gap + x, y)
		else anchor:SetPoint("RIGHT", health, "LEFT", -gap + x, y) end
	elseif side == "above" then
		if inner then anchor:SetPoint("LEFT", inner, "RIGHT", gap + x, y)
		else anchor:SetPoint("BOTTOM", health, "TOP", x, gap + (lift or 0) + y) end
	else
		local level = frame.PlayerLevelDiffFrame
		if inner then anchor:SetPoint("LEFT", inner, "RIGHT", gap + x, y)
		elseif level then anchor:SetPoint("LEFT", level, "RIGHT", gap + 4 + x, y)
		else anchor:SetPoint("LEFT", health, "RIGHT", gap + x, y) end
	end
end

-- The room the plate's name takes over the health bar, in plate units: for the styles that write it there (Thin,
-- Health Focus, Cast Focus, Legacy, Classic: UpdateAnchors puts its bottom healthBarToNameAboveSpacing over the bar,
-- healthBarFontHeight tall, the health text beside it), 0 for Modern and Block (the name inside the bar). The debuff
-- row and the icons above start over it, as Blizzard's own aura row does (GetNamePlateHeight counts the name between
-- the auras and the bar). 0.91.14: the row stood debuffY over the bar in every style, over the name in Thin, the
-- game's default style.
function P.NameRoom()
	local options = NamePlateSetupOptions
	if type(options) ~= "table" then return 0 end
	local styles = type(NamePlateConstants) == "table" and NamePlateConstants.NAME_ANCHOR_STYLES
	local inside = type(styles) == "table" and styles.InsideHealthBar or 1
	local style = options.unitNameAnchorStyle
	if style == nil or issecret(style) or style == inside then return 0 end
	local font, gap = options.healthBarFontHeight, options.healthBarToNameAboveSpacing
	if type(font) ~= "number" or issecret(font) then font = 14 end
	if type(gap) ~= "number" or issecret(gap) then gap = 2 end
	return font + gap
end

-- The health bar container's alpha has one owner: Friendly.lua (name-only NPCs) and Totems.lua (a listed totem's
-- bar) each hold or release it, and the alpha comes from all holds together - a hide wins, else a "bar on your
-- target" hold paints it from UnitIsUnit's answer (SetAlphaFromBoolean takes a secret as it is), else 1.
--   hold: nil to release; { full = true } to hide; { byTarget = true, target = <UnitIsUnit answer> } to show it on
--   the target only.
local barHolds = setmetatable({}, { __mode = "k" }) -- unit frame -> { [owner] = hold }
function P.HoldBar(frame, owner, hold)
	local holds = barHolds[frame]
	if not hold and not (holds and holds[owner]) then return end
	holds = holds or {}
	barHolds[frame] = holds
	holds[owner] = hold
	local health = frame.HealthBarsContainer
	if not health then return end
	local full, targetHold
	for _, entry in pairs(holds) do
		if entry.full then full = true elseif entry.byTarget then targetHold = entry end -- target itself may be secret: never tested
	end
	if full then
		pcall(health.SetAlpha, health, 0)
	elseif targetHold then
		if type(targetHold.target) ~= "nil" and health.SetAlphaFromBoolean then pcall(health.SetAlphaFromBoolean, health, targetHold.target, 1, 0)
		else pcall(health.SetAlpha, health, 0) end
	else
		pcall(health.SetAlpha, health, 1)
		barHolds[frame] = nil
	end
end

-- A frame level above the plate's bars and level box (counted from theirs, rulebook "Frame levels").
function P.LevelAbove(frame, extra)
	local base = 0
	local ok, level = pcall(frame.GetFrameLevel, frame)
	if ok and type(level) == "number" and not issecret(level) then base = level end
	local box = frame.PlayerLevelDiffFrame
	if box then
		local okB, boxLevel = pcall(box.GetFrameLevel, box)
		if okB and type(boxLevel) == "number" and not issecret(boxLevel) and boxLevel > base then base = boxLevel end
	end
	return base + (extra or 5)
end

--------------------------------------------------------------------------------
-- Enemy plates: crowd control (big icon), important buffs (big icon), debuffs (a row above the bar)
--------------------------------------------------------------------------------

-- Slots: one icon each, in one place per side, the higher tier drawn on top - the most important one shows.
--   cc        anything the game flags as crowd control, on this unit from anyone (no PLAYER token), minus the spells
--             unticked in the list (excludeSpellIDs: allowed on enemies)
--   ccList    the ticked list spells the game does not flag (includeSpellIDs: allowed on enemies) - the fallback if
--             Forever's vanilla spells lack the flag
--   bigDef / external / important   Blizzard's buff categories, in that order (spell IDs cannot be chosen for an
--             enemy's buffs: the engine refuses them)
--   buffList  the cooldown list's spells (Friendly plates' checklist), which the engine honours on enemy players
--             (player-controlled) and, on NPCs, only for spells flagged NeverSecret
local ENEMY_SLOTS = {
	{ key = "cc", tier = 4, side = "cc", filters = { "HARMFUL|INCLUDE_NAME_PLATE_ONLY|CROWD_CONTROL", "HARMFUL|CROWD_CONTROL" } },
	{ key = "ccList", tier = 3, side = "cc", filters = { "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!CROWD_CONTROL", "HARMFUL|INCLUDE_NAME_PLATE_ONLY", "HARMFUL" } },
	-- the list's slows and disarms: under everything that stops the unit, so a slow never hides real crowd control
	{ key = "slowList", tier = 2, side = "cc", filters = { "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!CROWD_CONTROL", "HARMFUL|INCLUDE_NAME_PLATE_ONLY", "HARMFUL" } },
	{ key = "bigDef", tier = 4, side = "buff", filters = { "HELPFUL|BIG_DEFENSIVE" } },
	{ key = "external", tier = 3, side = "buff", filters = { "HELPFUL|EXTERNAL_DEFENSIVE|!BIG_DEFENSIVE", "HELPFUL|EXTERNAL_DEFENSIVE" } },
	{ key = "important", tier = 2, side = "buff", filters = { "HELPFUL|IMPORTANT|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE", "HELPFUL|IMPORTANT" } },
	{ key = "buffList", tier = 1, side = "buff", filters = { "HELPFUL|!BIG_DEFENSIVE|!EXTERNAL_DEFENSIVE|!IMPORTANT", "HELPFUL" } },
}
P.ENEMY_SLOTS = ENEMY_SLOTS

local function CcOn() return db.cc and (db.ccPlayers or db.ccNpcs) end

-- The debuff row's two groups: yours, and others' as the "Debuffs" choice says. Crowd control stays out of the row
-- while the big icon shows it.
function P.DebuffFilters()
	local noCC = CcOn() and "|!CROWD_CONTROL" or ""
	local own = P.PickFilter({ "HARMFUL|PLAYER|INCLUDE_NAME_PLATE_ONLY" .. noCC, "HARMFUL|PLAYER|INCLUDE_NAME_PLATE_ONLY", "HARMFUL|PLAYER" })
	local others
	if db.debuffWho == "important" then
		others = P.PickFilter({ "HARMFUL|!PLAYER|IMPORTANT|INCLUDE_NAME_PLATE_ONLY" .. noCC, "HARMFUL|!PLAYER|IMPORTANT" })
	elseif db.debuffWho == "all" then
		others = P.PickFilter({ "HARMFUL|!PLAYER|INCLUDE_NAME_PLATE_ONLY" .. noCC, "HARMFUL|!PLAYER|INCLUDE_NAME_PLATE_ONLY", "HARMFUL|!PLAYER" })
	end
	return own, others
end

local function CcTicked(entry) return P.Ticked(db.ccSpells, entry.key) end
-- The cooldown checklist lives on the Friendly plates page (plateFriendly.cooldowns): defensives on unless unticked.
function P.CooldownTicked(entry)
	local friendly = ns.GetDB("plateFriendly")
	return P.EntryOn(friendly and friendly.cooldowns, entry, function(e) return e.kind == "defensive" end)
end
local function CcUnticked(entry) return not P.Ticked(db.ccSpells, entry.key) end
-- kinds that only slow or disarm (Data/PlateSpells.lua kind): their own lower slot
local SLOWER = { slow = true, disarm = true }
-- the IDs of a { [id] = true } set as a list
local function SetIds(set)
	local out = {}
	for id in pairs(set or {}) do out[#out + 1] = id end
	return out
end

-- The candidate filters of each slot and group, from the settings.
function P.EnemyCandidates()
	-- the ticked list spells (crowd control apart from slows and disarms) and your own added ones (Add spell)
	local stops = P.WithCustom(P.IdSet(DATA.cc, function(entry) return CcTicked(entry) and not SLOWER[entry.kind] end), db.ccCustom)
	local slows = P.IdSet(DATA.cc, function(entry) return CcTicked(entry) and SLOWER[entry.kind] end)
	local ticked = P.WithCustom(P.WithCustom(nil, { { ids = SetIds(stops) } }), { { ids = SetIds(slows) } })
	local unticked = P.IdSet(DATA.cc, CcUnticked)
	return {
		cc = unticked and { excludeSpellIDs = unticked } or {},
		ccList = { includeSpellIDs = stops or {} },
		slowList = { includeSpellIDs = slows or {} },
		buffList = { includeSpellIDs = P.WithCustom(P.IdSet(DATA.buffs, P.CooldownTicked), (ns.GetDB("plateFriendly") or {}).cooldownsCustom) or {} },
		-- what the big icon shows leaves the debuff row - only on plates where that icon is on (BindEnemy)
		rows = ticked and { excludeSpellIDs = ticked } or {},
	}
end

local function SlotOn(key, isPlayer)
	if key == "cc" or key == "ccList" or key == "slowList" then
		if not db.cc then return false end
		if key == "cc" and not db.ccFlagged then return false end
		if isPlayer == true then return db.ccPlayers end
		if isPlayer == false then return db.ccNpcs end
		return db.ccPlayers or db.ccNpcs
	end
	if not db.buffs then return false end
	if key == "bigDef" then return db.buffBig end
	if key == "external" then return db.buffExternal end
	if key == "important" then return db.buffImportant end
	return db.buffList
end

local function RowOn(isPlayer)
	if not db.debuffs then return false end
	if isPlayer == true then return db.debuffPlayers end
	if isPlayer == false then return db.debuffNpcs end
	return db.debuffPlayers or db.debuffNpcs
end

local function SetEnabledCached(set, key, enabled, method)
	enabled = enabled and true or false -- the engine asserts a boolean
	if set.enabled[key] == enabled then return end
	if pcall(set.container[method], set.container, key, enabled) then set.enabled[key] = enabled end
end

-- One row group's flow layout. The engine sizes each slot from elementWidth/Height (its flow layout's GetElementSize,
-- Blizzard_CustomAuraContainer.lua:789) and anchors every icon of a line by the container's BOTTOMLEFT at the line's
-- offset (AnchorUtil.ApplyFlowLayout), so icons of two sizes on one line stand on the same bottom edge. groupSpacing
-- is 0: the last icon's own trailing gap already sits between the groups (a groupSpacing would add to it), so the gap
-- is the row's Spacing (db.debuffSpacing, 2 by default) everywhere in the row.
local function RowGap() return math.max(0, tonumber(db.debuffSpacing) or 2) end
P.RowGap = RowGap
local function GroupLayout(size)
	local gap = RowGap()
	return { elementWidth = size, elementHeight = size, elementSpacing = gap, lineSpacing = gap, groupSpacing = 0 }
end

-- The debuff row's two groups: "own" (yours and your pet's: the filter's PLAYER token) and "others" (!PLAYER). The
-- engine sorts each aura into its group by the filter string, so which icons are "others'" is fixed per button and
-- addon code never reads who cast an aura (secret in combat). Others' icons may be grey and smaller:
-- db.debuffOthersGrey, db.debuffOthersSmall + db.debuffOthersScale (percent of the row's size).
function P.RowIconSize(group)
	local size = db.debuffSize
	if group == "others" and db.debuffOthersSmall then
		local scale = math.min(100, math.max(50, tonumber(db.debuffOthersScale) or 75))
		size = math.max(6, math.floor(size * scale / 100 + 0.5))
	end
	return size
end

-- The time text on a row icon: others' smaller icons get it smaller by the same ratio.
local function RowTimerSize(group, timerSize)
	local size = P.RowIconSize(group)
	if size == db.debuffSize then return timerSize end
	return math.max(6, math.floor(timerSize * size / db.debuffSize + 0.5))
end

function P.RowGrey(group)
	return group == "others" and db.debuffOthersGrey and true or false
end

-- One region's look from the settings: in initializeFrame (before the engine closes the button, so a set built in
-- combat is styled too) and again out of combat after a change.
-- One group's time settings (P.TIME_GROUPS) as StyleIcon's look fields, added to look. P.TimeLook takes the settings
-- (Enemy plates' shared preview reads them while this module may be off: EnemyPreview.lua).
function P.TimeLook(settings, group, look)
	look = look or {}
	look.timer = settings[group .. "Timer"] ~= false
	look.timerSize = tonumber(settings[group .. "TimerSize"]) or 11
	look.swipe = settings[group .. "Swipe"] ~= false
	look.text = P.TextLook(settings, group .. "Timer")
	return look
end
local function TimeLook(group, look) return P.TimeLook(db, group, look) end

local function StyleEnemyRegion(r)
	if r.role == "cc" then
		P.StyleIcon(r, P.GlowLook(db, "cc", P.AUTO_COLORS[r.slot] or P.AUTO_COLORS.cc, TimeLook("cc", { size = db.ccSize })))
	elseif r.role == "buff" then
		P.StyleIcon(r, P.GlowLook(db, "buff", P.AUTO_COLORS[r.slot] or P.AUTO_COLORS.bigDef, TimeLook("buff", { size = db.buffSize })))
	else
		local size = P.RowIconSize(r.group)
		pcall(r.host.SetSize, r.host, size, size)
		local look = TimeLook("debuff", { size = size, glow = false })
		look.timerSize = RowTimerSize(r.group, look.timerSize)
		P.StyleIcon(r, look)
		-- our own texture: the engine only swaps its file (SetTexture), the grey stays
		pcall(r.icon.SetDesaturated, r.icon, P.RowGrey(r.group))
	end
end

local function NewEnemySet()
	local set = { regions = {}, enabled = {}, slots = {}, groups = {} }
	local container = CreateFrame("AuraContainer", nil, stash, "CustomAuraContainerTemplate")
	set.container = container
	container:SetSize(1, 1)
	pcall(container.SetEditModePreviewEnabled, container, false)
	P.EnableOnce(container)
	container:SetFlowLayoutAxis(AnchorUtil.FlowLayoutAxis.Horizontal)
	container:SetFlowLayoutAnchorPoint("BOTTOMLEFT")
	container:SetFlowLayoutGrowthDirection(AnchorUtil.FlowDirection.Right, AnchorUtil.FlowDirection.Up)
	-- The two big icons' places: frames of ours (DisableUntrustedLayoutScriptsTemplate is not needed: they anchor to the
	-- plate, and the engine's buttons anchor to them, never the other way round).
	set.anchors = { cc = CreateFrame("Frame", nil, container), buff = CreateFrame("Frame", nil, container) }
	local candidates = P.EnemyCandidates()
	for _, slot in ipairs(ENEMY_SLOTS) do
		local filter = P.PickFilter(slot.filters)
		if filter then
			local anchor = set.anchors[slot.side]
			local ok = pcall(container.AddAuraSlot, container, slot.key, filter, {
				candidateFilters = candidates[slot.key],
				initializeFrame = function(button)
					Guard(function()
						button:ClearAllPoints()
						button:SetAllPoints(anchor)
						-- tiers 8 levels apart: an icon's own stack (body, sweep, glow, texts) stays under the next tier's
						button:SetFrameLevel(anchor:GetFrameLevel() + slot.tier * 8)
						local r = P.IconRegions(button, true)
						r.role, r.slot = slot.side, slot.key
						set.regions[#set.regions + 1] = r
						StyleEnemyRegion(r)
						P.HandOver(button, r, false)
					end)()
				end,
			})
			if ok then set.slots[slot.key] = filter end
		end
	end
	local own, others = P.DebuffFilters()
	for index, group in ipairs({ { key = "own", filter = own }, { key = "others", filter = others or own } }) do
		if group.filter then
			local ok = pcall(container.AddAuraGroup, container, group.key, group.filter, {
				maxFrameCount = math.max(1, db.debuffMax),
				candidateFilters = candidates.rows,
				layout = (function() local l = GroupLayout(P.RowIconSize(group.key)) l.layoutIndex = index return l end)(),
				initializeFrame = function(button)
					Guard(function()
						local size = P.RowIconSize(group.key)
						button:SetSize(size, size)
						local r = P.IconRegions(button, true)
						r.role, r.group = "row", group.key
						set.regions[#set.regions + 1] = r
						StyleEnemyRegion(r)
						P.HandOver(button, r, true)
					end)()
				end,
			})
			if ok then set.groups[group.key] = group.filter end
		end
	end
	return set
end

-- The debuff row's candidate filter on this plate: the big icon's list spells leave the row only where that icon is
-- on (crowd control off for NPCs: an NPC's plate keeps them in its row). Set only when it changes.
local function RowCandidates(set, bigIconOn)
	local mode = bigIconOn and "out" or "in"
	if set.rowsMode == mode then return end
	set.rowsMode = mode
	for key in pairs(set.groups) do
		pcall(set.container.SetAuraGroupCandidateFilters, set.container, key, bigIconOn and (set.rowCandidates or {}) or {})
	end
end

-- Filters and candidate filters after a settings change (container methods: open in combat too).
local function ApplyEnemy(set)
	local container = set.container
	local candidates = P.EnemyCandidates()
	for key in pairs(set.slots) do
		pcall(container.SetAuraSlotCandidateFilters, container, key, candidates[key] or {})
	end
	local own, others = P.DebuffFilters()
	if set.groups.own and own and own ~= set.groups.own then
		if pcall(container.SetAuraGroupFilterString, container, "own", own) then set.groups.own = own end
	end
	if set.groups.others and others and others ~= set.groups.others then
		if pcall(container.SetAuraGroupFilterString, container, "others", others) then set.groups.others = others end
	end
	set.rowCandidates, set.rowsMode = candidates.rows, nil
	RowCandidates(set, set.bigIconOn)
	for key in pairs(set.groups) do
		pcall(container.SetAuraGroupMaxFrameCount, container, key, math.max(1, db.debuffMax))
		local layout = GroupLayout(P.RowIconSize(key))
		layout.layoutIndex = key == "own" and 1 or 2
		pcall(container.SetAuraGroupLayout, container, key, layout)
	end
	pcall(container.SetFlowLayoutMaximumLineSize, container, db.debuffMax * db.debuffSize + (db.debuffMax - 1) * RowGap())
	set.anchors.cc:SetSize(db.ccSize, db.ccSize)
	set.anchors.buff:SetSize(db.buffSize, db.buffSize)
end

local function RestyleEnemy(set)
	for _, r in ipairs(set.regions) do StyleEnemyRegion(r) end
end

local WatchStyle -- below

-- The row over the bar (over the name where the style writes it there, P.NameRoom) and the big icons beside it.
local function PlaceEnemy(set, frame)
	local container = set.container
	container:ClearAllPoints()
	local name = P.NameRoom()
	local health = frame.HealthBarsContainer
	if health then
		if db.debuffAlign == "center" then
			pcall(container.SetPoint, container, "BOTTOM", health, "TOP", 0, name + db.debuffY)
		else
			pcall(container.SetPoint, container, "BOTTOMLEFT", health, "TOPLEFT", 0, name + db.debuffY)
		end
	end
	local lift = name + (db.debuffs and (db.debuffSize + 2 + db.debuffY) or 0)
	local ccOn = CcOn()
	pcall(P.PlaceSide, set.anchors.cc, frame, db.ccSide, db.ccX, db.ccY, nil, lift, db.ccSpacing)
	pcall(P.PlaceSide, set.anchors.buff, frame, db.buffSide, db.buffX, db.buffY, (ccOn and db.buffSide == db.ccSide) and set.anchors.cc or nil, lift, db.buffSpacing)
end

-- Blizzard's nameplate style and size move the name (P.NameRoom): the enemy sets on screen are placed again one frame
-- after the change, once Blizzard's option pass has run. Listening starts with the first enemy set and stops when the
-- enemy sets go off (Refresh), so an Off install listens to nothing.
local styleWatch, styleWatching
local function StyleCVar(name)
	if type(name) ~= "string" or issecret(name) then return false end
	local constants = type(NamePlateConstants) == "table" and NamePlateConstants or {}
	local lower = name:lower()
	if lower == (constants.STYLE_CVAR or "nameplateStyle"):lower() or lower == (constants.SIZE_CVAR or "nameplateSize"):lower() then return true end
	local driver = NamePlateDriverFrame
	return type(driver) == "table" and type(driver.optionCVars) == "table" and driver.optionCVars[name] and true or false
end
local function PlaceAllEnemies()
	local kind = kinds.enemy
	for _, set in pairs(kind and kind.bound or {}) do
		if set.frame then pcall(PlaceEnemy, set, set.frame) end
	end
end
function WatchStyle(on)
	if on == false then
		if styleWatching then styleWatch:UnregisterEvent("CVAR_UPDATE") styleWatching = false end
		return
	end
	if styleWatching then return end
	styleWatching = true
	if styleWatch then styleWatch:RegisterEvent("CVAR_UPDATE") return end
	styleWatch = CreateFrame("Frame")
	local queued = false
	styleWatch:SetScript("OnEvent", function(_, _, name)
		if queued or not StyleCVar(name) then return end
		queued = true
		C_Timer.After(0, Guard(function()
			queued = false
			if db then PlaceAllEnemies() end
		end))
	end)
	styleWatch:RegisterEvent("CVAR_UPDATE")
end

local function BindEnemy(set, unit, frame)
	local container = set.container
	local _, isPlayer = P.UnitKind(unit)
	for key in pairs(set.slots) do SetEnabledCached(set, key, SlotOn(key, isPlayer), "SetAuraSlotEnabled") end
	local rows = RowOn(isPlayer)
	for key in pairs(set.groups) do
		SetEnabledCached(set, key, rows and (key == "own" or db.debuffWho ~= "mine"), "SetAuraGroupEnabled")
	end
	set.bigIconOn = (SlotOn("ccList", isPlayer) or SlotOn("slowList", isPlayer)) and true or false
	RowCandidates(set, set.bigIconOn)
	P.AttachToPlate(container, frame, 5)
	PlaceEnemy(set, frame)
	WatchStyle()
	container:SetUnit(unit)
	container:Show() -- enabled since NewEnemySet (P.EnableOnce)
end

local function UnbindEnemy(set)
	P.DetachFromPlate(set.container)
end

local function EnemyActive()
	return db and P.Supported() and (CcOn() or db.debuffs or db.buffs) and true or false
end

P.RegisterKind("enemy", {
	prebuild = 6,
	Active = EnemyActive,
	Wants = function(unit)
		if ns.PlateTotems and ns.PlateTotems.Claims and ns.PlateTotems.Claims(unit) then return false end
		return P.UnitKind(unit) == "enemy"
	end,
	New = NewEnemySet,
	Apply = ApplyEnemy,
	Restyle = RestyleEnemy,
	Bind = BindEnemy,
	Unbind = UnbindEnemy,
})

--------------------------------------------------------------------------------
-- Blizzard's own aura icons on plates: its cvar bitfields (NamePlateConstants.*_AURA_DISPLAY_CVAR,
-- Blizzard_NamePlateAuras.lua:441-498; enums NamePlateEnemyNpcAuraDisplay / ...EnemyPlayer... / ...FriendlyPlayer...
-- in the live dump). Read and written live, out of combat; "on" puts the game's own default back.
--------------------------------------------------------------------------------

-- kind: whose plates the row is on, which decides which part of ours replaces it (OursShow below).
local BLIZZARD_AURAS = {
	{ label = "Enemy NPCs", kind = "enemyNpc", cvar = "nameplateEnemyNpcAuraDisplay", constant = "ENEMY_NPC_AURA_DISPLAY_CVAR", enum = "NamePlateEnemyNpcAuraDisplay" },
	{ label = "Enemy players", kind = "enemyPlayer", cvar = "nameplateEnemyPlayerAuraDisplay", constant = "ENEMY_PLAYER_AURA_DISPLAY_CVAR", enum = "NamePlateEnemyPlayerAuraDisplay" },
	{ label = "Friendly players", kind = "friendlyPlayer", cvar = "nameplateFriendlyPlayerAuraDisplay", constant = "FRIENDLY_PLAYER_AURA_DISPLAY_CVAR", enum = "NamePlateFriendlyPlayerAuraDisplay" },
}

local function BlizzardCvar(entry)
	return NamePlateConstants and NamePlateConstants[entry.constant] or entry.cvar
end

-- One flag of a row (Buffs, Debuffs, CrowdControl / LossOfControl) as Blizzard draws it now; nil when unknown.
local function FlagOn(entry, index)
	local ok, on = pcall(GetCVarBitfield, BlizzardCvar(entry), index)
	if ok and not issecret(on) then return on and true or false end
end

-- flags: the flag names asked about (a set), or every flag of the row.
local function BlizzardShows(entry, flags)
	local values = Enum[entry.enum]
	if type(values) ~= "table" or not GetCVarBitfield then return true end
	for flag, index in pairs(values) do
		if flag ~= "None" and type(index) == "number" and index > 0 and (not flags or flags[flag]) then
			if FlagOn(entry, index) then return true end
		end
	end
	return false
end

-- Each flag of the row as the player has it, before ours hid any (the record next to blizzardAurasWas).
local function FlagsOf(entry)
	local values, out = Enum[entry.enum], {}
	if type(values) ~= "table" or not GetCVarBitfield then return out end
	for flag, index in pairs(values) do
		if flag ~= "None" and type(index) == "number" and index > 0 then out[flag] = FlagOn(entry, index) end
	end
	return out
end

-- Blizzard's three rows each have flags (Buffs, Debuffs, CrowdControl or LossOfControl); a flag is switched off only
-- while the part of ours that draws the same auras on the same plates is on, so nothing shows twice and nothing goes
-- missing: on enemy plates our crowd control icon replaces CrowdControl / LossOfControl, our debuff row Debuffs, the
-- big buff icon Buffs; on friendly player plates (the Friendly plates icons) crowd control replaces LossOfControl,
-- dispellable Debuffs, defensives and the cooldown list Buffs. The player's own value is kept (a record, never part of
-- a reset or a profile) and each flag ours lets go of goes back to it. (Until the options audit of 2026-10-18 a
-- "Hide Blizzard's own" check hid every flag of all three rows whether or not ours showed; its first replacement hid a
-- whole row for any one part of ours - the reviewer: turning on only the crowd control icon took a player's DoTs away.)
ns.RECORDS.blizzardAurasWas = true
ns.RECORDS.blizzardAurasFlags = true
local NONE = {}
-- The flags of entry's row ours replaces now (a set; empty: none).
local function OursHides(entry)
	if not (db and P.Supported()) then return NONE end
	if entry.kind == "friendlyPlayer" then
		local friendly = ns.GetDB("plateFriendly")
		if type(friendly) ~= "table" or not friendly.icons then return NONE end
		return { LossOfControl = friendly.iconCC and true or nil, Debuffs = friendly.iconDispel and true or nil,
			Buffs = (friendly.iconDefensive or friendly.iconList) and true or nil }
	end
	local isPlayer = entry.kind == "enemyPlayer"
	local cc = db.cc and (isPlayer and db.ccPlayers or not isPlayer and db.ccNpcs) and true or nil
	return { CrowdControl = cc, LossOfControl = cc, Debuffs = RowOn(isPlayer) and true or nil, Buffs = db.buffs and true or nil }
end
local function OursShow(entry) return next(OursHides(entry)) ~= nil end
local function AnyHidden()
	for _, entry in ipairs(BLIZZARD_AURAS) do
		if OursShow(entry) then return true end
	end
	return false
end
local blizzardPending = false
-- PLAYER_REGEN_ENABLED only while a change waits for the end of combat (Task 10).
local blizzardEvents = CreateFrame("Frame")
local function BlizzardPending(on)
	if on == blizzardPending then return end
	blizzardPending = on
	if on then pcall(blizzardEvents.RegisterEvent, blizzardEvents, "PLAYER_REGEN_ENABLED")
	else blizzardEvents:UnregisterEvent("PLAYER_REGEN_ENABLED") end
end
-- A row turned back on in Blizzard's own nameplate window while ours hide it (CVAR_UPDATE, listened to only while
-- one is hidden): until 0.91.14 every aura showed twice until a /reload, which then undid the change without a word.
-- Now the new value becomes the player's own (back when our part goes off), the row goes off again one frame later
-- (out of combat), and chat says why once a session. Our own writes are never taken for the player's.
-- Blizzard's aura dropdown ticks one flag at a time from the cvar as it is now (Blizzard_Settings.lua:532-536): a
-- flag turned off under it made the next tick start from nothing, the boxes read wrong and only the last flag was
-- kept. So while the settings window is open nothing is touched; the rows are read and hidden once it closes.
local writing, toldOnce, recheckQueued, panelHooked, waitingForPanel = false, false, false, false, false
local function BlizzardEntry(name)
	if type(name) ~= "string" or issecret(name) then return nil end
	local lower = name:lower()
	for _, entry in ipairs(BLIZZARD_AURAS) do
		local cvar = BlizzardCvar(entry)
		if type(cvar) == "string" and cvar:lower() == lower then return entry end
	end
end
-- was: the player's whole value per cvar; flags: the player's flags per cvar (missing in a record from before 0.94.0:
-- then a flag ours lets go of stays as it is until ours lets go of the whole row).
local function WriteBlizzardAuras(was, flags)
	for _, entry in ipairs(BLIZZARD_AURAS) do
		local cvar = BlizzardCvar(entry)
		local hides = OursHides(entry)
		if next(hides) then
			if was[cvar] == nil then was[cvar], flags[cvar] = GetCVar(cvar) or false, FlagsOf(entry) end
			local own = flags[cvar]
			local values = Enum[entry.enum]
			if type(values) == "table" and SetCVarBitfield then
				for flag, index in pairs(values) do
					if flag ~= "None" and type(index) == "number" and index > 0 then
						local now = FlagOn(entry, index)
						if hides[flag] then
							if now then pcall(SetCVarBitfield, cvar, index, false) end
						elseif type(own) == "table" and own[flag] and now == false then
							pcall(SetCVarBitfield, cvar, index, true)
						end
					end
				end
			end
		elseif was[cvar] ~= nil then
			if was[cvar] and GetCVar(cvar) ~= was[cvar] then pcall(SetCVar, cvar, was[cvar]) end
			was[cvar], flags[cvar] = nil, nil
		end
	end
end
local function ApplyBlizzardAuras()
	if not db then return end
	if AnyHidden() then blizzardEvents:RegisterEvent("CVAR_UPDATE") else blizzardEvents:UnregisterEvent("CVAR_UPDATE") end
	if InCombatLockdown() then BlizzardPending(true) return end
	BlizzardPending(false)
	if type(db.blizzardAurasWas) ~= "table" then db.blizzardAurasWas = {} end
	if type(db.blizzardAurasFlags) ~= "table" then db.blizzardAurasFlags = {} end
	writing = true
	local ok, err = pcall(WriteBlizzardAuras, db.blizzardAurasWas, db.blizzardAurasFlags)
	writing = false
	if not ok then error(err, 0) end
end
local function SettingsOpen()
	local panel = SettingsPanel
	return type(panel) == "table" and type(panel.IsShown) == "function" and panel:IsShown() == true
end
local BlizzardTurnedOn
local function PanelClosed()
	if not waitingForPanel then return end
	waitingForPanel = false
	for _, entry in ipairs(BLIZZARD_AURAS) do BlizzardTurnedOn(entry) end
end
function BlizzardTurnedOn(entry)
	local hides = OursHides(entry)
	if not next(hides) or not BlizzardShows(entry, hides) then return end
	if SettingsOpen() then
		waitingForPanel = true
		if not panelHooked then
			panelHooked = true
			-- a frame later, outside Blizzard's own OnHide
			SettingsPanel:HookScript("OnHide", function() C_Timer.After(0, Guard(PanelClosed)) end)
		end
		return
	end
	if type(db.blizzardAurasWas) ~= "table" then db.blizzardAurasWas = {} end
	db.blizzardAurasWas[BlizzardCvar(entry)] = GetCVar(BlizzardCvar(entry)) or false
	if type(db.blizzardAurasFlags) ~= "table" then db.blizzardAurasFlags = {} end
	db.blizzardAurasFlags[BlizzardCvar(entry)] = FlagsOf(entry)
	if not toldOnce then
		toldOnce = true
		ns.Print("Blizzard's nameplate auras stay off where SpookieUI's own plate icons show, so nothing shows twice. Your change comes back when those go off.")
	end
	if recheckQueued then return end
	recheckQueued = true
	C_Timer.After(0, Guard(function()
		recheckQueued = false
		ApplyBlizzardAuras()
	end))
end
P.BLIZZARD_AURAS = BLIZZARD_AURAS
P.BlizzardShows = BlizzardShows
P.ApplyBlizzardAuras = function() ApplyBlizzardAuras() end -- Friendly.lua: its icons decide the friendly player row
blizzardEvents:SetScript("OnEvent", Guard(function(_, event, name)
	if event == "CVAR_UPDATE" then
		local entry = not writing and BlizzardEntry(name)
		if entry then BlizzardTurnedOn(entry) end
		return
	end
	if blizzardPending then ApplyBlizzardAuras() end
end))

--------------------------------------------------------------------------------
-- /spookie probe plateauras: what the game exposes on the target and the first plates, and how it files each aura
--------------------------------------------------------------------------------

local function Show(value)
	if issecret(value) then return "<secret>" end
	if value == nil then return "nil" end
	return tostring(value)
end

-- Whether the aura passes filter: "yes", "no" or "?" (an answer we may not read).
local function Passes(unit, instance, filter)
	if not (C_UnitAuras and C_UnitAuras.IsAuraFilteredOutByInstanceID) then return "n/a" end
	local ok, out = pcall(C_UnitAuras.IsAuraFilteredOutByInstanceID, unit, instance, filter)
	if not ok then return "err" end
	if issecret(out) then return "?" end
	return out and "no" or "yes"
end

local FLAGS = { "CROWD_CONTROL", "IMPORTANT", "BIG_DEFENSIVE", "EXTERNAL_DEFENSIVE", "RAID_PLAYER_DISPELLABLE", "PLAYER" }
local SHORT = { CROWD_CONTROL = "CC", IMPORTANT = "IMP", BIG_DEFENSIVE = "BIGDEF", EXTERNAL_DEFENSIVE = "EXTDEF", RAID_PLAYER_DISPELLABLE = "DISPEL", PLAYER = "MINE" }

local function ListOf(spellId)
	if issecret(spellId) or type(spellId) ~= "number" then return nil end
	for _, entry in ipairs(DATA.cc) do for _, id in ipairs(entry.ids) do if id == spellId then return "cc list: " .. entry.label end end end
	for _, entry in ipairs(DATA.buffs) do for _, id in ipairs(entry.ids) do if id == spellId then return "buff list: " .. entry.label end end end
end

local function Secrecy(spellId)
	if issecret(spellId) or type(spellId) ~= "number" or not (C_Secrets and C_Secrets.GetSpellAuraSecrecy) then return "?" end
	local ok, level = pcall(C_Secrets.GetSpellAuraSecrecy, spellId)
	if not ok or issecret(level) then return "?" end
	local names = Enum.SecrecyLevel
	if type(names) == "table" then for name, value in pairs(names) do if value == level then return name end end end
	return tostring(level)
end

local function ProbeUnit(unit, Print)
	local okE, exists = pcall(UnitExists, unit)
	if not okE or issecret(exists) or not exists then return end
	local name = UnitName(unit)
	local kind, isPlayer = P.UnitKind(unit)
	Print(("%s: %s - %s, player %s, creature type %s"):format(unit, Show(name), tostring(kind), Show(isPlayer), Show(UnitCreatureType(unit))))
	if ns.PlateTotems and ns.PlateTotems.Describe then Print("  totem: " .. ns.PlateTotems.Describe(unit)) end
	for _, base in ipairs({ "HARMFUL", "HELPFUL" }) do
		local count = 0
		for index = 1, 40 do
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, base .. "|INCLUDE_NAME_PLATE_ONLY")
			if not ok or type(aura) ~= "table" then break end
			count = count + 1
			local flags = {}
			local instance = aura.auraInstanceID
			for _, flag in ipairs(FLAGS) do
				local answer = Passes(unit, instance, base .. "|" .. flag)
				if answer ~= "no" then flags[#flags + 1] = SHORT[flag] .. (answer == "yes" and "" or "=" .. answer) end
			end
			local list = ListOf(aura.spellId)
			Print(("  %s %d: %s (%s) [%s] secrecy %s%s"):format(base == "HARMFUL" and "debuff" or "buff", index, Show(aura.name), Show(aura.spellId),
				#flags > 0 and table.concat(flags, " ") or "no flags", Secrecy(aura.spellId), list and (" - " .. list) or ""))
		end
		if count == 0 then Print("  " .. (base == "HARMFUL" and "debuffs" or "buffs") .. ": none read") end
	end
end

function P.Probe()
	local Print = ns.Print
	local secret = "n/a"
	if C_Secrets and C_Secrets.ShouldAurasBeSecret then
		local ok, value = pcall(C_Secrets.ShouldAurasBeSecret)
		secret = ok and Show(value) or "err"
	end
	Print(("plateauras: engine %s, auras secret now %s, in combat %s"):format(P.Supported() and "available" or "MISSING", secret, tostring(InCombatLockdown())))
	-- "Under N s": whether the engine took our fast binding (Flash / Pulse), and what colour and alpha the curve has
	-- put on the first shown engine time text right now (secret in combat: probe out of combat with an aura ticking)
	Print("  under N s: fast binding " .. (P.bindingState or "not handed yet (no Flash / Pulse chosen)"))
	Print("  time text: " .. ((P.formatterState == "refused" or (formatter ~= nil and formatter == secondsFormatter)) and "seconds formatter (\"24s\")" or "bare numbers (\"24\", \"3m\")"))
	local sampled = false
	for _, kind in ipairs(kindOrder) do
		for _, set in pairs(kind.bound) do
			for _, r in ipairs(set.regions or {}) do
				if not sampled and r.button then
					local okS, shown = pcall(r.button.IsVisible, r.button)
					if okS and not issecret(shown) and shown == true then
						sampled = true
						local okC, cr, cg, cb, ca = pcall(r.timer.GetTextColor, r.timer)
						local okT, text = pcall(r.timer.GetText, r.timer)
						if okT and issecret(text) then text = "<secret>" end
						Print(("  under N s: a %s icon's time %s in %s, %s, %s alpha %s"):format(tostring(r.role), okT and Show(text) or "?",
							okC and Show(cr) or "?", okC and Show(cg) or "?", okC and Show(cb) or "?", okC and Show(ca) or "?"))
					end
				end
			end
		end
	end
	if not sampled then Print("  under N s: no engine icon shown on a plate to sample") end
	for _, kind in ipairs(kindOrder) do
		local bound = 0
		for _ in pairs(kind.bound) do bound = bound + 1 end
		local okA, active = pcall(kind.Active)
		Print(("  %s: %s, %d built, %d on plates, %d free%s"):format(kind.name, okA and active and "on" or "off", #kind.all, bound, #kind.free,
			kind.lastError and (", last error: " .. kind.lastError:sub(1, 80)) or ""))
	end
	local bad = {}
	for filter in pairs(rejected) do bad[#bad + 1] = filter end
	table.sort(bad)
	Print("  filters this client refused: " .. (#bad > 0 and table.concat(bad, ", ") or "none"))
	local blizzard = {}
	for _, entry in ipairs(BLIZZARD_AURAS) do blizzard[#blizzard + 1] = entry.label .. " " .. (BlizzardShows(entry) and "on" or "off") end
	Print("  Blizzard's own plate auras: " .. table.concat(blizzard, ", "))
	-- How many list spells the engine would accept on the "wrong" side (NeverSecret: filterable anywhere).
	local never, total = 0, 0
	for _, list in ipairs({ DATA.cc, DATA.buffs }) do
		for _, entry in ipairs(list) do
			for _, id in ipairs(entry.ids) do
				total = total + 1
				if Secrecy(id) == "NeverSecret" then never = never + 1 end
			end
		end
	end
	Print(("  list spells flagged NeverSecret (filterable on any unit): %d of %d"):format(never, total))
	if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then Print("  C_UnitAuras.GetAuraDataByIndex is missing: no aura list") return end
	ProbeUnit("target", Print)
	local shown = 0
	local ok, plates = pcall(C_NamePlate.GetNamePlates)
	for _, plate in ipairs(ok and type(plates) == "table" and plates or {}) do
		local frame = plate.UnitFrame
		local unit = frame and frame.unit
		local okSame, same = pcall(UnitIsUnit, "target", unit)
		local isTarget = okSame and not issecret(same) and same == true -- a secret answer: listed anyway
		if shown < 3 and type(unit) == "string" and not isTarget then
			shown = shown + 1
			ProbeUnit(unit, Print)
		end
	end
	Print("  (flags: the aura passes HARMFUL/HELPFUL|<flag>; =? means the answer is secret right now - probe out of combat)")
end

if ns.Slash and ns.Slash.Probe then
	ns.Slash.Probe("plateauras", function() P.Probe() end, "nameplate auras: what the game exposes on the target and plates, and its categories")
end

--------------------------------------------------------------------------------
-- Previews: icons drawn on the options' still plates (CastTimerStyles.NewScenePlate), from the settings
--------------------------------------------------------------------------------

-- An icon of ours for the previews: { frame, r (IconRegions) }; :Set({ size, icon, glow, glowColor, glowSize,
-- glowStrength, anim (P.GlowLook), timer, timerSize, label (the time shown), count, text (P.TextLook), swipe })
local PreviewIcon = {}
PreviewIcon.__index = PreviewIcon
function P.PreviewIcon(parent)
	local self = setmetatable({}, PreviewIcon)
	self.frame = CreateFrame("Frame", nil, parent)
	self.r = P.IconRegions(self.frame)
	return self
end
function PreviewIcon:Set(spec)
	local frame = self.frame
	frame:SetSize(spec.size, spec.size)
	if spec.icon then self.r.icon:SetTexture(spec.icon) end
	-- the sample's time as a number, for "Under N s" (its colour and motion)
	if spec.left == nil then spec.left = tonumber(spec.label) end
	P.StyleIcon(self.r, spec)
	self.r.timer:SetText(spec.label or "")
	self.r.count:SetText(spec.count or "")
	if spec.swipe ~= false and spec.elapsed then
		pcall(self.r.swipe.SetCooldown, self.r.swipe, GetTime() - spec.elapsed, spec.duration or 30)
	else
		pcall(self.r.swipe.Clear, self.r.swipe)
	end
	frame:SetShown(spec.shown ~= false)
end

local function IconOf(list, key)
	for _, entry in ipairs(list or {}) do if entry.key == key then return entry.icon end end
	return 134400 -- the question mark
end
P.IconOf = IconOf

-- Still plates with captions for a scene (Friendly.lua's and Totems.lua's previews). The Auras tab's own enemy scene
-- went in menu v3 Task 18: Enemy plates' shared strip (EnemyPreview.lua) draws this page's icons since Task 8.
local function ScenePlates(frame, captions)
	local S = ns.CastTimerStyles
	frame.plates, frame.captions = {}, {}
	for index, caption in ipairs(captions) do
		frame.plates[index] = S.NewScenePlate(frame)
		frame.captions[index] = S.Caption(frame)
		frame.captions[index]:SetText(caption)
	end
end
P.ScenePlates = ScenePlates

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- Once (2026-10-11, the user: "..."): the glows and motions still at 0.87.40/41's
-- defaults go to None; a style the player picked stays. Also used by Friendly.lua and Totems.lua.
function P.GlowsOffOnce(settings, mark, oldDefaults)
	if settings[mark] then return end
	settings[mark] = true
	for key, old in pairs(oldDefaults) do
		if settings[key] == old then settings[key] = "none" end
	end
end
ns.RECORDS.glowsOff0874 = true

-- Once: the one shared time text (timer, timerSize, timerFont, ...) becomes each group's own; the big icons keep
-- their 2 larger size. The old keys go.
ns.RECORDS.timeSplit0874 = true
local OLD_TIME = { "timer", "timerSize", "timerFont", "timerOutline", "timerShadow", "timerColor", "swipe" }
local function SplitTimeOnce(settings)
	if settings.timeSplit0874 then return end
	settings.timeSplit0874 = true
	if settings.timer ~= nil or settings.timerSize ~= nil or settings.timerFont ~= nil then
		for _, group in ipairs(P.TIME_GROUPS) do
			if settings.timer ~= nil then settings[group .. "Timer"] = settings.timer end
			if settings.swipe ~= nil then settings[group .. "Swipe"] = settings.swipe end
			if tonumber(settings.timerSize) then settings[group .. "TimerSize"] = settings.timerSize + (group == "debuff" and 0 or 2) end
			for _, part in ipairs({ "Font", "Outline", "Shadow", "Color" }) do
				local value = settings["timer" .. part]
				if type(value) == "table" then value = { value[1], value[2], value[3], value[4] } end
				if value ~= nil then settings[group .. "Timer" .. part] = value end
			end
		end
	end
	for _, key in ipairs(OLD_TIME) do settings[key] = nil end
end

-- 0.87.43: each time text's "Red under" (seconds, 0 = never) becomes "Under N s" - on when it was above 0, the same
-- seconds, the red it had. In the live settings and in every stored profile's copy of the module (Profiles.lua:
-- SpookieUIDB.profiles[name].modules[id]), and again whenever an old key turns up (a profile loaded or imported later):
-- the conversion only runs where a "Red" key is. Also used by Friendly.lua. prefixes: the time texts' keys.
local function SplitRed(settings, prefixes)
	if type(settings) ~= "table" then return end
	for _, prefix in ipairs(prefixes) do
		local red = tonumber(settings[prefix .. "Red"])
		if red then
			settings[prefix .. "Under"] = red > 0
			if red > 0 then settings[prefix .. "UnderSec"] = red end
		end
		settings[prefix .. "Red"] = nil
	end
end
function P.UnderSplit(settings, moduleId, prefixes)
	SplitRed(settings, prefixes)
	local profiles = SpookieUIDB and SpookieUIDB.profiles
	for _, profile in pairs(type(profiles) == "table" and profiles or {}) do
		if type(profile) == "table" and type(profile.modules) == "table" then SplitRed(profile.modules[moduleId], prefixes) end
	end
end

local function Refresh(settings)
	db = settings
	if type(db.ccSpells) ~= "table" then db.ccSpells = {} end
	P.GlowsOffOnce(db, "glowsOff0874", { ccGlowStyle = "soft", ccAnim = "pop", buffGlowStyle = "soft", buffAnim = "pop" })
	SplitTimeOnce(db)
	P.UnderSplit(db, MODULE_ID, { "ccTimer", "debuffTimer", "buffTimer" })
	ApplyBlizzardAuras()
	if not EnemyActive() then WatchStyle(false) end
	if not P.Supported() then return end
	P.Changed()
	P.Prebuild()
end

-- Every icon off: a fresh install's (Off), and what these became where the module switch was off (0.89.4; hideBlizzard
-- went with the options audit of 2026-10-18 and stays here for that migration's history).
local GATED = { cc = false, debuffs = false, buffs = false, hideBlizzard = false }
local NEUTRAL = { cc = false, debuffs = false, buffs = false }

ns.RegisterModule(MODULE_ID, {
	group = "Nameplates",
	title = "Auras",
	neutral = NEUTRAL,
	defaults = {
		-- Crowd control: one big icon beside the plate, from any player.
		cc = true, ccPlayers = true, ccNpcs = true, ccFlagged = true, ccSide = "right", ccSize = 32, ccX = 0, ccY = 0,
		-- its glow and motion (UI/Glow.lua): none by default (the user, 2026-10-11: "..."); the choices stay. The old ccGlowColor default was gold, which the user rejected.
		ccGlowStyle = "none", ccGlowAuto = true, ccGlowTint = { 0.4, 0.78, 1 }, ccGlowSize = 100, ccGlowStrength = 85, ccAnim = "none",
		-- its time text (each group has its own: P.TIME_GROUPS)
		ccTimer = true, ccTimerSize = 13, ccTimerFont = Style.BLIZZARD_TEXTURE, ccTimerOutline = "default", ccTimerShadow = false,
		ccTimerColor = { 1, 1, 1 }, ccSwipe = true, ccSpacing = 4,
		ccTimerUnder = true, ccTimerUnderSec = 3, ccTimerUnderColor = { 1, 0.3, 0.3 }, ccTimerUnderMotion = "none",
		ccSpells = {}, -- list key -> false when unticked
		ccCustom = {}, -- your own spells (Add spell): { key, label, icon, ids, on }
		-- Debuffs: a row above the bar.
		debuffs = true, debuffWho = "mine", debuffPlayers = true, debuffNpcs = true, debuffSize = 22, debuffMax = 6,
		debuffAlign = "left", debuffY = 4, debuffSpacing = 2,
		-- other players' debuffs in the row: grey, and/or smaller (percent of debuffSize)
		debuffOthersGrey = false, debuffOthersSmall = false, debuffOthersScale = 75,
		debuffTimer = true, debuffTimerSize = 11, debuffTimerFont = Style.BLIZZARD_TEXTURE, debuffTimerOutline = "default",
		debuffTimerShadow = false, debuffTimerColor = { 1, 1, 1 }, debuffSwipe = true,
		debuffTimerUnder = true, debuffTimerUnderSec = 3, debuffTimerUnderColor = { 1, 0.3, 0.3 }, debuffTimerUnderMotion = "none",
		-- Important buffs: one big icon on the other side.
		buffs = true, buffBig = true, buffExternal = true, buffImportant = true, buffList = true, buffSide = "left", buffSize = 30, buffX = 0, buffY = 0,
		buffGlowStyle = "none", buffGlowAuto = true, buffGlowTint = { 1, 0.4, 0.8 }, buffGlowSize = 100, buffGlowStrength = 85, buffAnim = "none",
		buffTimer = true, buffTimerSize = 13, buffTimerFont = Style.BLIZZARD_TEXTURE, buffTimerOutline = "default", buffTimerShadow = false,
		buffTimerColor = { 1, 1, 1 }, buffSwipe = true, buffSpacing = 4,
		buffTimerUnder = true, buffTimerUnderSec = 3, buffTimerUnderColor = { 1, 0.3, 0.3 }, buffTimerUnderMotion = "none",
		-- (each group's time text: font "blizzard" is the nameplate font; Under: its own colour and motion under N s)
	},
	OnEnable = function(settings)
		if not P.Supported() then
			ns.Print("nameplate auras: this client has no aura containers for addons; the Auras page is off.")
			db = settings
			ApplyBlizzardAuras() -- puts Blizzard's rows back if an earlier session hid them (OursShow: nothing of ours runs)
			return
		end
		Refresh(settings)
	end,
	Refresh = Refresh,
})

-- 0.89.4 (plan 2026-10-12 Task 22): the module's switch retires; the crowd control icon, the debuff row and the big
-- buff icon are each their own switch, and "Hide Blizzard's own" works on its own. What did nothing while the switch
-- was off goes off. Before, a fresh install (Off) had all four on under the switch that was off.
local OLD_ROWS = { cc = true, debuffs = true, buffs = true, hideBlizzard = true }
ns.Migrations.Split({ id = "plateAurasRowsSplit", ver = "0.89.4", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = false },
	gated = GATED, oldDefaults = { spookie = OLD_ROWS, neutral = OLD_ROWS, qol = OLD_ROWS } })

-- 0.94.0 (options audit 2026-10-18): "Hide Blizzard's own" is gone; each Blizzard aura row hides only while our part
-- that replaces it is on.
ns.Migrations.Split({ id = "plateAurasHideBlizzard", ver = "0.94.0", module = MODULE_ID, reset = { "hideBlizzard" } })

local SIDES = { { value = "left", label = "Left" }, { value = "right", label = "Right" }, { value = "above", label = "Above" } }

-- Every icon group (Crowd control, Debuffs above the bar, Big buffs here; Icons above the name on Friendly plates; the
-- Totem icon) has the same three blocks under small headings (the user, 0.87.42: "..."): Layout (side, size, spacing, offset), Look (glow, glow size, icon motion), Time (time left, under N s, font,
-- sweep). One row per idea, labels in one column.
P.UNDER_MOTIONS = { { value = "none", label = "None" }, { value = "flash", label = "Flash" }, { value = "pulse", label = "Pulse" } }

-- One group's time text rows (P.TIME_GROUPS, Friendly's "icon"): Time left + colour; Under N s + its colour and
-- motion; Font + size + outline + shadow; the sweep (unless opts.noSwipe). on: the group's own switch.
local function TimeOptions(group, on, what, opts)
	opts = opts or {}
	local timer = group .. "Timer"
	local function Shown(settings) return settings[on] and settings[timer] and true or false end
	local function UnderOn(settings) return Shown(settings) and settings[timer .. "Under"] and true or false end
	local options = {
		{ key = timer, label = "Time left", type = "check", dependsOn = on,
			tip = "The seconds left on " .. what .. ". Changes land out of combat.",
			with = {
				{ key = timer .. "Color", label = "Color", type = "color", enabledIf = Shown },
			} },
		{ key = timer .. "Under", label = "Under", type = "check", dependsOn = on, enabledIf = Shown,
			tip = "Below this many seconds the time changes color, and can flash or pulse. Only the time text does this, not the glow or the icon.",
			with = {
				{ key = timer .. "UnderSec", label = "", type = "slider", min = 0.5, max = 10, step = 0.1, unit = " s", enabledIf = UnderOn },
				{ key = timer .. "UnderColor", label = "Color", type = "color", enabledIf = UnderOn },
				{ key = timer .. "UnderMotion", label = "Motion", type = "choice", choices = P.UNDER_MOTIONS, enabledIf = UnderOn,
					tip = "Flash: blinks on and off twice a second. Pulse: fades to a third and back twice a second. Neither with Reduce motion (General page)." },
			} },
		{ key = timer .. "Font", label = "Font", type = "select", width = 120, choices = P.FontChoices, enabledIf = Shown,
			tip = (opts.noCount and "The time left on " .. what .. "." or "The time left and the stack count on " .. what .. "; the count is 2 smaller.") .. " Outline Default is the nameplate font's own soft halo.",
			with = {
				{ key = timer .. "Size", label = "Size", type = "slider", min = 6, max = 32, step = 1, enabledIf = Shown },
				{ key = timer .. "Outline", label = "Outline", type = "choice", choices = Style.OUTLINES, enabledIf = Shown },
				{ key = timer .. "Shadow", label = "Shadow", type = "check", enabledIf = Shown },
			} },
	}
	if not opts.noSwipe then
		options[#options + 1] = { key = group .. "Swipe", label = "Darkening sweep", type = "check", dependsOn = on, tip = "The icon darkens like a clock as the time runs out." }
	end
	return options
end
P.TimeOptions = TimeOptions

-- The Time block's rows for a section's `rows` (heading first).
function P.TimeRows(group, opts)
	local timer = group .. "Timer"
	local rows = { { heading = "Time" }, { timer }, { timer .. "Under" }, { timer .. "Font" } }
	if not (opts and opts.noSwipe) then rows[#rows + 1] = { group .. "Swipe" } end
	return rows
end

-- One group's Look rows: Glow (+ Auto color, Color), Glow size (+ Strength), Icon motion. prefix: "cc", "buff", "icon".
-- The glow's color, size and strength only matter while a glow is chosen.
function P.LookOptions(prefix, on, autoTip)
	local function GlowOn(settings) return settings[prefix .. "GlowStyle"] ~= "none" end
	return {
		{ key = prefix .. "GlowStyle", label = "Glow", type = "select", width = 110, choices = Glow.STYLE_CHOICES, dependsOn = on, tip = Glow.STYLE_TIP,
			with = {
				{ key = prefix .. "GlowAuto", label = "Auto color", type = "check", dependsOn = on, enabledIf = GlowOn, tip = Glow.AUTO_TIP .. " " .. autoTip },
				{ key = prefix .. "GlowTint", label = "Color", type = "color", dependsOn = on, enabledIf = function(settings) return GlowOn(settings) and not settings[prefix .. "GlowAuto"] end },
			} },
		{ key = prefix .. "GlowSize", label = "Glow size", type = "slider", min = 50, max = 200, step = 10, unit = "%", dependsOn = on, enabledIf = GlowOn, hint = "Glow: None",
			with = {
				{ key = prefix .. "GlowStrength", label = "Strength", type = "slider", min = 20, max = 100, step = 5, unit = "%", dependsOn = on },
			} },
		{ key = prefix .. "Anim", label = "Icon motion", type = "select", width = 110, choices = Glow.ANIM_CHOICES, dependsOn = on, tip = Glow.ANIM_TIP },
	}
end
function P.LookRows(prefix)
	return { { heading = "Look" }, { prefix .. "GlowStyle" }, { prefix .. "GlowSize" }, { prefix .. "Anim" } }
end

-- A big icon's Layout options: Side, Size, Spacing, Offset X (+ Y). prefix: "cc", "buff".
local function BigLayoutOptions(prefix, on, sideTip, spacingTip)
	return {
		{ key = prefix .. "Side", label = "Side", type = "choice", choices = SIDES, dependsOn = on, tip = sideTip },
		{ key = prefix .. "Size", label = "Size", type = "slider", min = 12, max = 64, step = 1, dependsOn = on },
		{ key = prefix .. "Spacing", label = "Spacing", type = "slider", min = 0, max = 20, step = 1, dependsOn = on, tip = spacingTip },
		{ key = prefix .. "X", label = "Offset X", type = "slider", min = -40, max = 40, step = 1, dependsOn = on,
			with = {
				{ key = prefix .. "Y", label = "Y", type = "slider", min = -40, max = 40, step = 1, dependsOn = on },
			} },
	}
end

-- options plus more (a section's own options list followed by more rows' options)
local function With(options, ...)
	for index = 1, select("#", ...) do
		for _, option in ipairs((select(index, ...))) do options[#options + 1] = option end
	end
	return options
end
P.WithOptions = With

-- Others' debuffs are in the row at all ("Whose" is not Yours).
local function OthersShown(settings) return settings.debuffWho ~= "mine" end

-- Test mode on the Enemy plates page's Auras tab (menu v3, Data/Menu.lua TEST): tests.preview, the shared strip's
-- scene held while it runs, is given by EnemyPreview.lua (it holds the scenes; this module loads before it).
ns.modules[MODULE_ID].page = {
	sections = {
		{ title = "Crowd control", rows = With({
			{ "cc", "ccFlagged" },
			{ label = "Show on", "ccPlayers", "ccNpcs" },
			{ heading = "Layout" },
			{ "ccSide" },
			{ "ccSize" },
			{ "ccSpacing" },
			{ "ccX" },
		}, P.LookRows("cc"), P.TimeRows("cc")), options = With({
			{ key = "cc", label = "Big icon beside the plate", type = "check", tip = "Stuns, fears, polymorphs, roots, slows and disarms on the unit, from anyone, with the time left. One icon: the most important one." },
			{ key = "ccFlagged", label = "Other crowd control", type = "check", dependsOn = "cc", tip = "Also show crowd control the game knows that is not in the list below. Off: only the list." },
			{ key = "ccPlayers", label = "Enemy players", type = "check", dependsOn = "cc" },
			{ key = "ccNpcs", label = "Enemy NPCs", type = "check", dependsOn = "cc" },
		}, BigLayoutOptions("cc", "cc", "Right: beyond the level box. Above: over the debuff row.", "Room between the icon and the bar or the level box."),
			P.LookOptions("cc", "cc", "Crowd control: ice blue."),
			TimeOptions("cc", "cc", "the crowd control icon", { noCount = true })) },
		P.ChecklistSection({
			title = "Crowd control to show", entries = DATA.cc, field = "ccSpells", moduleId = MODULE_ID, custom = "ccCustom", want = "debuff",
			group = function(entry) return entry.class, entry.kind end,
			enabledIf = function(settings) return settings.cc and true or false end, hint = "crowd control off",
			tip = "Shown on enemies by spell, slows and disarms included. Unticked: never shown as crowd control. Icons above friendly names show the game's own crowd control instead of this list.",
		}),
		{ title = "Debuffs above the bar", rows = With({
			{ "debuffs" },
			{ "debuffWho" },
			{ label = "Show on", "debuffPlayers", "debuffNpcs" },
			{ heading = "Layout" },
			{ "debuffSize" },
			{ "debuffSpacing" },
			{ "debuffAlign" },
			{ heading = "Others' debuffs" },
			{ "debuffOthersGrey" },
			{ "debuffOthersSmall" },
		}, P.TimeRows("debuff")), options = With({
			{ key = "debuffs", label = "Row of debuffs", type = "check", tip = "Small icons over the health bar with the time left; crowd control stays in its big icon." },
			{ key = "debuffWho", label = "Whose", type = "choice", dependsOn = "debuffs", choices = {
				{ value = "mine", label = "Yours" }, { value = "important", label = "Yours + important" }, { value = "all", label = "Everyone's" } },
				tip = "Yours: what you and your pet put on. Yours + important: also other players' debuffs the game marks as important. Everyone's: all of them." },
			{ key = "debuffPlayers", label = "Enemy players", type = "check", dependsOn = "debuffs" },
			{ key = "debuffNpcs", label = "Enemy NPCs", type = "check", dependsOn = "debuffs" },
			{ key = "debuffSize", label = "Size", type = "slider", min = 12, max = 64, step = 1, dependsOn = "debuffs",
				with = {
					{ key = "debuffMax", label = "At most", type = "slider", min = 1, max = 10, step = 1, dependsOn = "debuffs",
						tip = "Per group: yours, then others'; more wrap to a second line." },
				} },
			{ key = "debuffSpacing", label = "Spacing", type = "slider", min = 0, max = 20, step = 1, dependsOn = "debuffs", tip = "Room between two icons of the row." },
			{ key = "debuffAlign", label = "Row starts", type = "choice", dependsOn = "debuffs", choices = {
				{ value = "left", label = "Left" }, { value = "center", label = "Center" } },
				with = {
					{ key = "debuffY", label = "Y", type = "slider", min = -10, max = 30, step = 1, dependsOn = "debuffs" },
				} },
			{ key = "debuffOthersGrey", label = "Gray", type = "check", dependsOn = "debuffs",
				enabledIf = OthersShown, hint = "Whose: Yours",
				tip = "Debuffs other players put on are drawn gray, so yours stand out, in combat too. Changes land out of combat." },
			{ key = "debuffOthersSmall", label = "Smaller", type = "check", dependsOn = "debuffs",
				enabledIf = OthersShown, hint = "Whose: Yours",
				tip = "Debuffs other players put on are drawn smaller than yours, time left included; the row keeps one bottom edge and the same gap. Changes land out of combat.",
				with = {
					{ key = "debuffOthersScale", label = "Size", type = "slider", min = 50, max = 100, step = 5, unit = "%", dependsOn = "debuffs",
						enabledIf = function(settings) return OthersShown(settings) and settings.debuffOthersSmall and true or false end,
						tip = "Their size as a share of the row's Size." },
				} },
		}, TimeOptions("debuff", "debuffs", "the debuff row")) },
		{ title = "Big buffs", rows = With({
			{ "buffs" },
			{ label = "Kinds", "buffBig", "buffExternal", "buffImportant", "buffList" },
			{ heading = "Layout" },
			{ "buffSide" },
			{ "buffSize" },
			{ "buffSpacing" },
			{ "buffX" },
		}, P.LookRows("buff"), P.TimeRows("buff")), options = With({
			{ key = "buffs", label = "Big icon for defensives", type = "check", tip = "Immunities and big defensives on an enemy (Divine Shield, Ice Block, Blessing of Protection, Evasion, Barkskin...): the most important one shows." },
			{ key = "buffBig", label = "Their own defensives", type = "check", dependsOn = "buffs", tip = "Big defensives they cast on themselves, as the game sorts them." },
			{ key = "buffExternal", label = "Given by others", type = "check", dependsOn = "buffs", tip = "Defensives another player put on them." },
			{ key = "buffImportant", label = "Other key buffs", type = "check", dependsOn = "buffs", tip = "Other buffs the game marks as important to see on an enemy." },
			{ key = "buffList", label = "Your ticked cooldowns", type = "check", dependsOn = "buffs", tip = "The cooldowns ticked in the Friendly plates page's list. They show on enemy players; on NPCs only for a few spells." },
		}, BigLayoutOptions("buff", "buffs", "On the crowd control's side it sits beyond that icon.", "Room between the icon and the bar, the level box or the crowd control icon."),
			P.LookOptions("buff", "buffs", "Big defensives: pink, from others: green, important: orange, the cooldown list: mint."),
			TimeOptions("buff", "buffs", "the big buff icon", { noCount = true })) },
	},
}
