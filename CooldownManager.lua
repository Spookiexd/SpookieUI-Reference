-- Blizzard's Cooldown Manager setup in the UI package (0.98.2; Package.lua pkg.cdm): which spells and buffs sit in
-- which viewer (Essential, Utility, Tracked buffs, Tracked bars, hidden), their order, their alerts and the hidden group
-- buffs, per class and spec. The viewers' own settings (size, opacity, orientation, when they show) and their places
-- are Edit Mode settings (EditModeManagerConstantsDocumentation.lua:377-395) and travel in the Edit Mode layout.
--
-- Facts (this client's Blizzard_CooldownViewer source, references/live):
--   * C_CooldownViewer.GetLayoutData() is one string: "" while nothing differs from Blizzard's defaults, else
--     "1|" .. Base64(Deflate(CBOR(t))) (CooldownViewerSettingsDataStoreSerialization.lua:265-287, 364-373), with
--     t = { [1] = 5 (the save format, :289), [2] = { [tag] = active layout id, 0 = Blizzard's default },
--     [3] = { [tag] = { [layout id] = layout } }, [4] = { [layout id] = name } } and a layout { [1] = order,
--     [2] = { [category] = { cooldown ids } }, [3] = { [cooldown id] = { { type, event, payload } } },
--     [4] = { hidden group buff spell ids }, [5] = { [spell id] = visual alert } } (:1-14, :375-483).
--     tag = class id * 10 + spec (CooldownViewerUtil.lua:14-17, 27-32).
--   * One string can hold several classes' layouts; Blizzard uses only a layout whose tag is the player's now
--     (CooldownViewerSettingsLayoutManager.lua:228-236). Every layout is of the Character type (:17-20), 5 at most for
--     the settings window (:890); saved ones load whatever their number (Serialization.lua:353-357).
--   * Blizzard reads the string once per session, after VARIABLES_LOADED, PLAYER_ENTERING_WORLD and
--     COOLDOWN_VIEWER_DATA_LOADED (CooldownViewerSettings.lua:841-856), keeps its own copy (Serialization.lua:57-69)
--     and writes that copy back whenever its settings change (LayoutManager.lua:111-121; DataProvider.lua:10-15 on a
--     talent or spec change). So we write only right before the reload, in the same click (Package.ApplyAndReload):
--     Blizzard's next load reads ours, and none of its tables or windows is touched. SetLayoutData takes the one
--     string and is not marked protected (CooldownViewerDocumentation.lua:85-94); Blizzard's own save is that call
--     alone (Serialization.lua:71-79).
--   * Cooldown ids are the class's own (GetCooldownViewerCategorySet with the unlearned ones, DataProvider.lua:96-157):
--     a spell not learned yet keeps its place and shows once it is learned; an id the client no longer has is dropped
--     by Blizzard.
--   * Saved data is loaded without Blizzard's input checks (assertsafe on anything odd, Serialization.lua:311-318), so
--     what we write is checked here first: whole numbers in range, layout ids unique and never 0 (LayoutManager.lua:4-8),
--     an active layout of its own tag.
-- Unknown until the client says (the self-test setup.cdm records it): whether the string is per character (the source
-- says so) or per account, the spec number Forever puts in the tag, whether the write is kept over the reload. It fails
-- closed: nothing is read when the data does not decode or has another save format; "" counts as Blizzard's defaults
-- only once the data has arrived (COOLDOWN_VIEWER_DATA_LOADED, or Blizzard's settings loaded); nothing is written when the game's data cannot be read; after the reload
-- the result is compared with what was written and a chat line says when the game did not keep it.
--
-- pkg.cdm = { format = 5, classID = n,                                   this character's class only
--             layouts = { [id] = { tag, name, order, categories, alerts, hidden, buffAlerts } },
--             active = { [tag] = id or 0 } }
-- Writing: "restore" (Original UI, a copy, a profile) puts this class back exactly as the part has it, Blizzard's
-- defaults when it has no layout; "spookie" (Spookie's setup, an import) replaces only the specs the part has a layout
-- for, the player's own layout of another spec stays. Every other class's stay as they are; another class's part is
-- never written; nothing is written that would leave more than Blizzard's 5 layouts.

local _, ns = ...

local CDM = {}
ns.CDM = CDM

local Plain, Call, Copy, Same = ns.Plain, ns.Call, ns.Copy, ns.Same
local issecretvalue = issecretvalue or function() return false end

local FORMAT = 5               -- Blizzard's save format (Serialization.lua:289)
local ENCODING = 1             -- its encoding version, before the "|" (Serialization.lua:293, 372)
local MAX_TEXT = 65536         -- the string's characters, before decoding
local MAX_RAW = 49152          -- bytes after Base64, before inflating
local MAX_INFLATED = 262144    -- bytes after inflating
local MAX_LAYOUTS = 5          -- layouts at most: Blizzard's own cap, over every class (LayoutManager.lua:890-913)
local MAX_ALL = 80             -- every class's layouts in the game's string
local MAX_LIST = 600           -- ids in any one list
local MAX_ALERTS = 16          -- alerts of one cooldown
local MAX_NAME = 128           -- bytes (a name in UTF-8)
local MAX_ID = 2147483647      -- a cooldown or spell id
local MAX_LAYOUT_ID = 1000000  -- a layout id in a package (Blizzard counts them up from 1)
-- The enums' ranges, this client's values as the fallback (CooldownViewerConstantsDocumentation.lua:44-89;
-- HiddenPassive -2 and HiddenActive -1 are CooldownViewerSettingsConstants.lua:4-5).
local function Meta(name, lo, hi)
	local meta = Enum and Enum[name]
	return meta and Plain(meta.MinValue, "number") or lo, meta and Plain(meta.MaxValue, "number") or hi
end
local MIN_CATEGORY, MAX_CATEGORY = -2, select(2, Meta("CooldownViewerCategoryMeta", 0, 8))
local MIN_ALERT_TYPE, MAX_ALERT_TYPE = Meta("CooldownViewerAlertTypeMeta", 1, 2)
local MIN_ALERT_EVENT, MAX_ALERT_EVENT = Meta("CooldownViewerAlertEventTypeMeta", 1, 6)
-- Blizzard's field numbers (Serialization.lua:1-14).
local F_VERSION, F_ACTIVE, F_LAYOUTS, F_NAMES = 1, 2, 3, 4
local L_ORDER, L_CATEGORIES, L_ALERTS, L_HIDDEN, L_BUFF_ALERTS = 1, 2, 3, 4, 5
CDM.FORMAT, CDM.MAX_LAYOUTS = FORMAT, MAX_LAYOUTS

local function Whole(x, lo, hi) return type(x) == "number" and x == x and x % 1 == 0 and x >= lo and x <= hi end

local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

local function ClassOf(tag) return math.floor(tag / 10) end

-- Only the fields 1..n (Blizzard's numbered ones): a field it does not write means a format we do not know.
local function OnlyFields(t, n)
	for k in pairs(t) do
		if not Whole(k, 1, n) then return false end
	end
	return true
end
local function Now() return type(time) == "function" and time() or 0 end

-- A list of distinct ids { 1..n }, copied; nil when it is anything else (a repeat trips Blizzard's count assert,
-- DataProvider.lua:158). seen: ids already used elsewhere in the same layout (one cooldown, one category).
local function IdList(t, seen)
	if type(t) ~= "table" then return nil end
	local n = CountTo(t, MAX_LIST)
	if n > MAX_LIST then return nil end
	local out, own = {}, {}
	for i = 1, n do
		local id = t[i]
		if not Whole(id, 1, MAX_ID) or own[id] or (seen and seen[id]) then return nil end
		own[id], out[i] = true, id
	end
	if seen then for id in pairs(own) do seen[id] = true end end
	return out
end

-- One layout in our names, checked and copied; nil when any part of it is not what Blizzard writes (a layout is
-- taken whole or not at all: half a layout would put spells where nobody put them). classID: the class its tag must be.
-- pasted: someone else's data (a package), held to more: a name Blizzard's own check would refuse leaves the layout
-- out; from the client's own string such a name is only dropped (Blizzard names it again).
local function CleanLayout(raw, classID, pasted)
	if type(raw) ~= "table" or CountTo(raw, 7) > 7 then return nil end
	local tag = raw.tag
	if not Whole(tag, 10, 999) or (classID and ClassOf(tag) ~= classID) then return nil end
	local out = { tag = tag }
	if raw.name ~= nil then
		local name = raw.name
		if type(name) == "string" and #name <= MAX_NAME and not name:find("%c") and not (pasted and name:find("|", 1, true)) then
			out.name = name
		elseif pasted then
			return nil
		end
	end
	if raw.order ~= nil then
		out.order = IdList(raw.order)
		if not out.order then return nil end
	end
	if raw.categories ~= nil then
		if type(raw.categories) ~= "table" or CountTo(raw.categories, 16) > 16 then return nil end
		out.categories = {}
		local placed = {}
		for category, ids in pairs(raw.categories) do
			local list = Whole(category, MIN_CATEGORY, MAX_CATEGORY) and IdList(ids, placed)
			if not list then return nil end
			out.categories[category] = list
		end
	end
	if raw.alerts ~= nil then
		if type(raw.alerts) ~= "table" or CountTo(raw.alerts, MAX_LIST) > MAX_LIST then return nil end
		out.alerts = {}
		for id, list in pairs(raw.alerts) do
			if not Whole(id, 1, MAX_ID) or type(list) ~= "table" then return nil end
			local n = CountTo(list, MAX_ALERTS)
			if n > MAX_ALERTS then return nil end
			local clean = {}
			for i = 1, n do
				local alert = list[i]
				if type(alert) ~= "table" or CountTo(alert, 3) > 3 then return nil end
				local kind, event, payload = alert[1], alert[2], alert[3]
				if not (Whole(kind, MIN_ALERT_TYPE, MAX_ALERT_TYPE) and Whole(event, MIN_ALERT_EVENT, MAX_ALERT_EVENT)
					and (payload == nil or Whole(payload, -MAX_ID, MAX_ID))) then return nil end
				clean[i] = { kind, event, payload }
			end
			out.alerts[id] = clean
		end
	end
	if raw.hidden ~= nil then
		out.hidden = IdList(raw.hidden)
		if not out.hidden then return nil end
	end
	if raw.buffAlerts ~= nil then
		if type(raw.buffAlerts) ~= "table" or CountTo(raw.buffAlerts, MAX_LIST) > MAX_LIST then return nil end
		out.buffAlerts = {}
		for id, value in pairs(raw.buffAlerts) do
			if not (Whole(id, 1, MAX_ID) and Whole(value, -MAX_ID, MAX_ID)) then return nil end
			out.buffAlerts[id] = value
		end
	end
	return out
end

-- Blizzard's table (every class) to ours, { layouts = { [id] = layout }, active = { [tag] = id } }; nil and "format"
-- when anything in it is not what this client's Blizzard code writes (another save format, a field it does not have).
local function FromBlizzard(t)
	if type(t) ~= "table" or t[F_VERSION] ~= FORMAT or not OnlyFields(t, F_NAMES) then return nil, "format" end
	local layouts, names, active = t[F_LAYOUTS] or {}, t[F_NAMES] or {}, t[F_ACTIVE] or {}
	if type(layouts) ~= "table" or type(names) ~= "table" or type(active) ~= "table" then return nil, "format" end
	local out, count = { layouts = {}, active = {} }, 0
	for tag, byID in pairs(layouts) do
		if not Whole(tag, 10, 999) or type(byID) ~= "table" then return nil, "format" end
		for id, raw in pairs(byID) do
			count = count + 1
			if count > MAX_ALL or not Whole(id, 1, MAX_ID) or out.layouts[id] or type(raw) ~= "table" or not OnlyFields(raw, L_BUFF_ALERTS) then return nil, "format" end
			local layout = CleanLayout({ tag = tag, name = names[id], order = raw[L_ORDER], categories = raw[L_CATEGORIES],
				alerts = raw[L_ALERTS], hidden = raw[L_HIDDEN], buffAlerts = raw[L_BUFF_ALERTS] })
			if not layout then return nil, "format" end
			out.layouts[id] = layout
		end
	end
	for tag, id in pairs(active) do
		if not (Whole(tag, 10, 999) and Whole(id, 0, MAX_ID)) then return nil, "format" end
		-- An active entry of a layout that is gone or of another tag would trip Blizzard's assert: left out.
		if id == 0 or (out.layouts[id] and out.layouts[id].tag == tag) then out.active[tag] = id end
	end
	return out
end

-- Ours back to Blizzard's table, as its serializer builds it (the layouts and names only when there are layouts).
local function ToBlizzard(whole)
	local t = { [F_VERSION] = FORMAT, [F_ACTIVE] = {} }
	for tag, id in pairs(whole.active) do t[F_ACTIVE][tag] = id end
	if next(whole.layouts) then
		local layouts, names = {}, {}
		for id, l in pairs(whole.layouts) do
			layouts[l.tag] = layouts[l.tag] or {}
			layouts[l.tag][id] = { [L_ORDER] = Copy(l.order), [L_CATEGORIES] = Copy(l.categories), [L_ALERTS] = Copy(l.alerts),
				[L_HIDDEN] = Copy(l.hidden), [L_BUFF_ALERTS] = Copy(l.buffAlerts) }
			names[id] = l.name
		end
		t[F_LAYOUTS], t[F_NAMES] = layouts, names
	end
	return t
end

-- A value as text, keys sorted, so equal tables read the same however they were built.
local function Text(value)
	local kind = type(value)
	if kind == "number" then return ("%.17g"):format(value) end
	if kind == "string" then return ("%q"):format(value) end
	if kind ~= "table" then return tostring(value) end
	local keys = {}
	for k in pairs(value) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b)
		if type(a) == type(b) then return a < b end
		return type(a) == "number"
	end)
	local parts = {}
	for _, k in ipairs(keys) do parts[#parts + 1] = Text(k) .. "=" .. Text(value[k]) end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- One class's layouts and active choices as text, whatever their ids: two equal setups read the same.
local function Canon(whole, classID)
	local keys, byID = {}, {}
	for id, l in pairs(whole.layouts) do
		if ClassOf(l.tag) == classID then
			byID[id] = Text(l)
			keys[#keys + 1] = byID[id]
		end
	end
	table.sort(keys)
	local act = {}
	for tag, id in pairs(whole.active) do
		if ClassOf(tag) == classID then act[#act + 1] = tag .. "=" .. (id == 0 and "0" or (byID[id] or "?")) end
	end
	table.sort(act)
	return table.concat(keys, "\n") .. "\n--\n" .. table.concat(act, "\n")
end

-- What the check after the reload compares: one class's layouts by tag and name ({ { tag, name } }). Blizzard may
-- reorder a list or note an active layout once it loads, and names a nameless layout itself when it next saves, so the
-- lists are not compared and a nameless one matches any name of its tag.
local function Fingerprint(whole, classID)
	local out = {}
	for _, l in pairs(whole.layouts) do
		if ClassOf(l.tag) == classID then out[#out + 1] = { tag = l.tag, name = l.name } end
	end
	return out
end
local function Kept(have, want)
	if type(want) ~= "table" or #have ~= #want then return false end
	local taken = {}
	for _, w in ipairs(want) do
		local found
		for i, h in ipairs(have) do
			if not taken[i] and h.tag == w.tag and (w.name == nil or h.name == w.name) then found = i break end
		end
		if not found then return false end
		taken[found] = true
	end
	return true
end

-- The game's data with this class's layouts replaced by the part's: every other class's layouts and active choices as
-- they are; the part's ids kept unless another layout kept has one (then the next free id). mode "restore": every
-- layout of the class goes; "spookie": only those of the specs (tags) the part has a layout or an active choice for, so
-- the player's own layout of a spec the part does not cover stays. nil when no id is free.
local function Merge(whole, part, mode)
	local out = { layouts = {}, active = {} }
	local covered = {}
	if mode ~= "restore" then
		for _, l in pairs(part.layouts) do covered[l.tag] = true end
		for tag in pairs(part.active) do covered[tag] = true end
	end
	local function Replaced(tag) return ClassOf(tag) == part.classID and (mode == "restore" or covered[tag]) end
	local used, top = {}, 0
	for id, l in pairs(whole.layouts) do
		if not Replaced(l.tag) then out.layouts[id], used[id] = Copy(l), true end
		if id > top then top = id end
	end
	for tag, id in pairs(whole.active) do
		if not Replaced(tag) then out.active[tag] = id end
	end
	local ids = {}
	for id in pairs(part.layouts) do
		ids[#ids + 1] = id
		if id > top then top = id end
	end
	table.sort(ids)
	local map = { [0] = 0 }
	for _, id in ipairs(ids) do
		local new = id
		if used[new] then
			top = top + 1
			new = top
			if new > MAX_ID then return nil end
		end
		used[new], map[id] = true, new
		out.layouts[new] = Copy(part.layouts[id])
	end
	for tag, id in pairs(part.active) do
		if map[id] then out.active[tag] = map[id] end
	end
	return out
end

--------------------------------------------------------------------------------
-- The client's string
--------------------------------------------------------------------------------

local function Codec() return ns.SettingsText and ns.SettingsText.Codec and ns.SettingsText.Codec() end
local function Deflate()
	local methods = Enum and Enum.CompressionMethod
	return methods and Plain(methods.Deflate, "number") or nil
end

-- Blizzard's string to its table ("" is the empty one); nil and why ("format", "unreadable", "client").
function CDM.DecodeText(text)
	if type(text) ~= "string" or issecretvalue(text) then return nil, "unreadable" end
	if text == "" then return { [F_VERSION] = FORMAT, [F_ACTIVE] = {} } end
	if #text > MAX_TEXT then return nil, "unreadable" end
	local version, payload = text:match("^(%d+)|(.+)$")
	if tonumber(version) ~= ENCODING then return nil, "format" end
	local E = Codec()
	if not E then return nil, "client" end
	local method = Deflate()
	local ok, data = pcall(function()
		local raw = E.DecodeBase64(payload)
		if type(raw) ~= "string" or raw == "" or #raw > MAX_RAW then return nil end
		local inflated
		if method then inflated = E.DecompressString(raw, method) else inflated = E.DecompressString(raw) end
		if type(inflated) ~= "string" or inflated == "" or #inflated > MAX_INFLATED then return nil end
		return E.DeserializeCBOR(inflated)
	end)
	if not ok or type(data) ~= "table" then return nil, "unreadable" end
	return data
end

-- Blizzard's table as its string (Serialization.lua:364-373); nil when this client cannot.
function CDM.EncodeTable(t)
	local E = Codec()
	if not E then return nil end
	local method = Deflate()
	local ok, text = pcall(function()
		local raw = E.SerializeCBOR(t)
		local packed
		if method then packed = E.CompressString(raw, method) else packed = E.CompressString(raw) end
		return ENCODING .. "|" .. E.EncodeBase64(packed)
	end)
	if ok and type(text) == "string" then return text end
	return nil
end

-- The Cooldown Manager can be read and written here: true, or false and why.
function CDM.Available()
	local V = C_CooldownViewer
	if type(V) ~= "table" or type(V.GetLayoutData) ~= "function" or type(V.SetLayoutData) ~= "function" then return false, "missing" end
	if not Codec() then return false, "client" end
	if type(V.IsCooldownViewerAvailable) == "function" then
		local ok, available, reason = pcall(V.IsCooldownViewerAvailable)
		if not ok or Plain(available, "boolean") ~= true then return false, (ok and Plain(reason, "string")) or "unavailable" end
	end
	return true
end

function CDM.PlayerClassID()
	local _, _, id = UnitClass("player")
	return Plain(id, "number")
end

-- The data has arrived: COOLDOWN_VIEWER_DATA_LOADED came, or Blizzard's settings finished their own load, which waits
-- for that event (CooldownViewerSettings.lua:841-856: its layout manager gets its serializer only then). Pure reads
-- (rawget): Blizzard's IsLoaded would fill its cache under our taint.
function CDM.Loaded()
	if CDM.loaded then return true end
	local frame = rawget(_G, "CooldownViewerSettings")
	local manager = type(frame) == "table" and rawget(frame, "layoutManager") or nil
	return type(manager) == "table" and type(rawget(manager, "serializer")) == "table"
end

-- Every class's layouts as the game has them now ({ layouts, active }), or nil and why ("unavailable", "waiting":
-- "" before the data came, "unreadable", "format", "client").
function CDM.ReadAll()
	if not CDM.Available() then return nil, "unavailable" end
	local text = Plain(Call(C_CooldownViewer.GetLayoutData), "string")
	if not text then return nil, "unreadable" end
	if text == "" and not CDM.Loaded() then return nil, "waiting" end
	local data, why = CDM.DecodeText(text)
	if not data then return nil, why end
	return FromBlizzard(data)
end

local function Part(whole, classID)
	local out = { format = FORMAT, classID = classID, layouts = {}, active = {} }
	for id, l in pairs(whole.layouts) do
		if ClassOf(l.tag) == classID then out.layouts[id] = Copy(l) end
	end
	for tag, id in pairs(whole.active) do
		if ClassOf(tag) == classID then out.active[tag] = id end
	end
	return out
end

-- This character's class part for a package (read only); nil when the game's data cannot be read.
function CDM.Read()
	local classID = CDM.PlayerClassID()
	if not classID then return nil end
	local whole = CDM.ReadAll()
	return whole and Part(whole, classID) or nil
end

--------------------------------------------------------------------------------
-- A package's part (someone else's data)
--------------------------------------------------------------------------------

-- Checked: the clean part and how many entries were left out, or nil and 1. A layout that is not whole is left out
-- whole; an active choice of a layout left out goes with it.
function CDM.Check(data)
	if type(data) ~= "table" or CountTo(data, 5) > 4 or data.format ~= FORMAT or not Whole(data.classID, 1, 99) then return nil, 1 end
	if type(data.layouts) ~= "table" or type(data.active) ~= "table" then return nil, 1 end
	if CountTo(data.layouts, MAX_LAYOUTS) > MAX_LAYOUTS or CountTo(data.active, MAX_LAYOUTS) > MAX_LAYOUTS then return nil, 1 end
	local out, dropped = { format = FORMAT, classID = data.classID, layouts = {}, active = {} }, 0
	for id, raw in pairs(data.layouts) do
		local layout = Whole(id, 1, MAX_LAYOUT_ID) and CleanLayout(raw, data.classID, true)
		if layout then out.layouts[id] = layout else dropped = dropped + 1 end
	end
	for tag, id in pairs(data.active) do
		if Whole(tag, 10, 999) and ClassOf(tag) == data.classID and Whole(id, 0, MAX_LAYOUT_ID) and (id == 0 or (out.layouts[id] and out.layouts[id].tag == tag)) then
			out.active[tag] = id
		else
			dropped = dropped + 1
		end
	end
	return out, dropped
end

-- How many spells and buffs the part places (each cooldown given a viewer, hidden included), and its layouts.
function CDM.Count(part)
	local seen, n, layouts = {}, 0, 0
	if type(part) ~= "table" or type(part.layouts) ~= "table" then return 0, 0 end
	for _, l in pairs(part.layouts) do
		layouts = layouts + 1
		for _, ids in pairs(l.categories or {}) do
			for _, id in ipairs(ids) do
				if not seen[id] then seen[id], n = true, n + 1 end
			end
		end
	end
	return n, layouts
end

function CDM.SameClass(part)
	return type(part) == "table" and part.classID ~= nil and part.classID == CDM.PlayerClassID()
end

--------------------------------------------------------------------------------
-- Writing (Package.ApplyAndReload only: the interface reloads in the same click)
--------------------------------------------------------------------------------

local function Total(whole)
	local n = 0
	for _ in pairs(whole.layouts) do n = n + 1 end
	return n
end

-- What writing the part would do, without doing it: "same", "write", or why not - "class" (another class's),
-- "none" (Spookie's mode with no layouts: the player's own stay), "open" (Blizzard's Cooldown Manager settings are open:
-- closing them saves its own copy over ours), "full" (more layouts than Blizzard's 5 where there were not: its window
-- would refuse every change after), "failed" (no free id), or ReadAll's reason. Read only.
function CDM.Plan(part, mode)
	if type(part) ~= "table" then return nil end
	local classID = CDM.PlayerClassID()
	if not classID or part.classID ~= classID then return "class" end
	if mode ~= "restore" and not next(part.layouts) then return "none" end
	local frame = rawget(_G, "CooldownViewerSettings")
	if type(frame) == "table" and type(frame.IsShown) == "function" and Call(frame.IsShown, frame) == true then return "open" end
	local whole, why = CDM.ReadAll()
	if not whole then return why or "unreadable" end
	local merged = Merge(whole, part, mode)
	if not merged then return "failed" end
	if Canon(merged, classID) == Canon(whole, classID) then return "same" end
	local total = Total(merged)
	if total > MAX_LAYOUTS and total > Total(whole) then return "full" end
	return "write", merged
end

-- Writes the part: "written", "same", Plan's reason, or "failed" (our own string did not read back, or the client
-- refused it). What was written is checked after the reload (CDM.Verify).
function CDM.Write(part, mode)
	-- Original UI's part of this character first, when it was taken before the data came (Original.FillCDM): after our
	-- write the game's string is no longer what the player had. Fails closed: nothing is written while it cannot be read.
	local Original = ns.Original
	local filled = not (Original and Original.FillCDM) or Original.FillCDM()
	local action, merged = CDM.Plan(part, mode)
	if not filled and action == "write" then return "waiting" end
	if action ~= "write" then return action end
	local text = CDM.EncodeTable(ToBlizzard(merged))
	-- Our string read back first: what Blizzard loads after the reload is what was meant.
	local back = text and #text <= MAX_TEXT and CDM.DecodeText(text)
	local again = back and FromBlizzard(back)
	if not (again and Same(again, merged)) then return "failed" end
	if not pcall(C_CooldownViewer.SetLayoutData, text) then return "failed" end -- reload follows (Package.ApplyAndReload)
	CDM.writes = (CDM.writes or 0) + 1
	if type(SpookieUIDB) == "table" then
		SpookieUIDB.cdmCheck = { who = ns.CharacterKey(), at = Now(), want = Fingerprint(merged, part.classID) }
	end
	return "written"
end

-- After the reload: did the game keep what was written? Said in chat only when it did not; the outcome is kept in
-- SpookieUIDB.cdmLast for the self-test. Within an hour of the write: a reload the game asked one more click for
-- ("One click to finish", Package.Reload) may come a while later, and Blizzard can save its own copy over ours before it.
function CDM.Verify()
	local db = SpookieUIDB
	local check = type(db) == "table" and db.cdmCheck or nil
	if type(check) ~= "table" or check.who ~= ns.CharacterKey() then return nil end
	db.cdmCheck = nil
	local classID = CDM.PlayerClassID()
	local whole = CDM.ReadAll()
	local kept = whole ~= nil and classID ~= nil and Kept(Fingerprint(whole, classID), check.want)
	db.cdmLast = { at = Now(), kept = kept, read = whole ~= nil }
	if whole and not kept and (Now() - (tonumber(check.at) or 0)) <= 3600 then
		ns.Print("the Cooldown Manager did not keep the new setup: its layouts are not the ones written.")
	end
	return kept
end

-- What the client gives, for the self-test (setup.cdm). Read only.
function CDM.Probe()
	local out = {}
	out.available, out.reason = CDM.Available()
	local V = C_CooldownViewer
	local text
	if type(V) == "table" and type(V.GetLayoutData) == "function" then text = Call(V.GetLayoutData) end
	out.textType = issecretvalue(text) and "secret" or type(text)
	if out.textType == "string" then
		out.length, out.head = #text, text:sub(1, 2)
		local data, why = CDM.DecodeText(text)
		out.decoded, out.decodeWhy = data ~= nil, why
		if data then
			out.format = data[F_VERSION]
			local whole, err = FromBlizzard(data)
			out.checked, out.checkWhy = whole ~= nil, err
			local tags, classes = {}, {}
			for tag in pairs(type(data[F_LAYOUTS]) == "table" and data[F_LAYOUTS] or {}) do
				tags[#tags + 1] = tostring(tag)
				if type(tag) == "number" then classes[ClassOf(tag)] = true end
			end
			table.sort(tags)
			out.tags = table.concat(tags, " ")
			out.classes = 0
			for _ in pairs(classes) do out.classes = out.classes + 1 end
			local again = CDM.EncodeTable(data)
			local back = again and CDM.DecodeText(again)
			out.roundTrip = back ~= nil and Same(back, data)
			out.sameBytes = again == text
			if whole then out.part = Part(whole, CDM.PlayerClassID() or 0) end
		end
	end
	out.classID = CDM.PlayerClassID()
	local S = C_SpecializationInfo
	out.spec = type(S) == "table" and Plain(Call(S.GetSpecialization), "number") or nil
	if out.classID and out.spec then out.tag = out.classID * 10 + out.spec end
	out.loaded, out.event = CDM.Loaded(), CDM.loaded and true or false
	out.last = type(SpookieUIDB) == "table" and SpookieUIDB.cdmLast or nil
	return out
end

-- The data's arrival (COOLDOWN_VIEWER_DATA_LOADED: "" means Blizzard's defaults from then on) and the check after a
-- reload that wrote. Without the event (it may come before us, or not on this client): one look 20 s into the world.
-- Both events let go once used.
local events = CreateFrame("Frame")
pcall(events.RegisterEvent, events, "COOLDOWN_VIEWER_DATA_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
local verified = false
local Guard = ns.Guard("cooldown manager")
local function VerifyOnce()
	if verified then return end
	verified = true
	CDM.Verify()
end
events:SetScript("OnEvent", Guard(function(self, event)
	if event == "COOLDOWN_VIEWER_DATA_LOADED" then
		CDM.loaded = true
		self:UnregisterEvent("COOLDOWN_VIEWER_DATA_LOADED")
		-- Original UI taken before the data came gets this character's part now, before anything can write.
		if ns.Original and ns.Original.FillCDM then ns.Original.FillCDM() end
		C_Timer.After(1, Guard(VerifyOnce))
		return
	end
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	C_Timer.After(20, Guard(function()
		self:UnregisterAllEvents()
		-- (an Original UI part still waiting is filled later by Original.Package and CDM.Write, before anything writes)
		if ns.Original and ns.Original.FillCDM then ns.Original.FillCDM() end
		VerifyOnce()
	end))
end))

-- For the harness: the data as arrived, and the check after a reload ready again.
function CDM.SetLoaded(loaded) CDM.loaded, verified = loaded and true or false, false end
