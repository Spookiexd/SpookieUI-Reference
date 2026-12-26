-- BiS lists for For me (DungeonsFinderForMe.lua): per class, several named lists, each one BiS pick and ordered backups
-- per doll slot, account-wide; the active list is chosen per character and talent tree. docs/mockups/wave4.html
-- (Spec: "2. BiS lists", "3. Share and import", the slot picker; screenshots wave4-picker.png, wave4-share.png,
-- wave4-import.png, wave4-states.png).
--
-- Data (account-wide, SpookieUIDB.bisLists, a record: Reset never touches it):
--   bisLists[CLASS] = { lists = { { id, name, spec = tab, slots = { [slotKey] = { { id = itemID, suffix = bonusID? }, ... } } } },
--                       active = { [Name-Realm] = { [tab] = listID, view = "bis" | nil } }, nextId }
--   A slot holds one BiS (index 1) and ordered backups (2..6). Rings and trinkets are two slots each. suffix: the
--   random-suffix bonus ID (rulebook "random suffixes are bonus IDs"), nil = any version ("stats vary").
-- Share: "!SUI-BIS1!" .. EncodeBase64(CompressString(SerializeCBOR({ v, c, s, n, l }))) with C_EncodingUtil (in the live
-- dump, references/live/idle/namespaces.txt; the same chain as Blizzard_CooldownViewer's settings export). Item and
-- suffix IDs only - no names, no settings. An import always adds a new list.
-- The wishlist (Dungeon loot's lootWish, per character) stays beside the lists with the same gold star.
--
-- Motion (wave4.html Motion table; A.Animate: nothing in combat but what was clicked, Reduce motion = the end state):
-- the picker comes out of its slot (alpha + 8 units from the slot side, 200 ms ease-out) and goes back toward it (alpha
-- + 6 units, 140 ms ease-in); a row added to Your picks travels to its new place (280 ms), the rows between close up
-- in the same tween; drag-reorder: the dragged row follows the cursor, the others slide (160 ms). The share / import
-- dialog drops from the list dropdown (alpha + 6 units down, 200 ms), closes in 140 ms; the import preview appears in
-- place (alpha 160) and an error cross-fades with it.

local _, ns = ...

local BiS = {}
ns.BiS = BiS

local K = ns.DungeonFinderKit
local A = K.A
local Font = A.Font
local Guard = K.Guard
local Lift = K.Lift

local PREFIX = "!SUI-BIS1!"
local VERSION = 1
local MAX_PER_SLOT = 6
local NAME_MAX = 40
BiS.PREFIX, BiS.VERSION, BiS.MAX_PER_SLOT = PREFIX, VERSION, MAX_PER_SLOT

local CLASSES = { WARRIOR = true, PALADIN = true, HUNTER = true, ROGUE = true, PRIEST = true, SHAMAN = true, MAGE = true, WARLOCK = true, DRUID = true }

local function Slots() return ns.ForMe and ns.ForMe.Slots end
local function ClassFile() return select(2, UnitClass("player")) end
local function CharKey() return ns.CharacterKey() end

-- The doll slots a list keeps (the scored ones: no shirt, no tabard).
local function SlotKeys()
	local S = Slots()
	return S and S.SCORED or {}
end
local function IsSlot(key)
	for _, slot in ipairs(SlotKeys()) do if slot == key then return true end end
	return false
end

--------------------------------------------------------------------------------
-- Storage
--------------------------------------------------------------------------------

local SeedPresets -- (s, class): below, called by Store
local version = 0 -- bumped on every change: the alert lookups and bag marks (wave 4 part B) rebuild on it
local listeners = {}

local function Changed()
	version = version + 1
	for _, fn in ipairs(listeners) do pcall(fn, version) end
	-- Wave 4 part B's lookup (bag marks, Character frame stars, drop alerts) rebuilds at once.
	if ns.Gear and ns.Gear.Invalidate then pcall(ns.Gear.Invalidate) end
end
-- fn(version) after every change of a list, the active choice or the wishlist through For me.
function BiS.OnChange(fn) listeners[#listeners + 1] = fn end
function BiS.Version() return version end

local function Root()
	if type(SpookieUIDB) ~= "table" then return nil end
	if type(SpookieUIDB.bisLists) ~= "table" then SpookieUIDB.bisLists = {} end
	return SpookieUIDB.bisLists
end

-- Items nobody has found in the game yet (Data/ItemSources.lua unfound: a Forever-new item no site has a source for):
-- the ready-made lists keep them so you can see they exist, but every view of a list skips them - For me's rows and
-- ranks, the stars, bag marks and drop alerts - until "Show items not found yet" in the list menu is ticked (the user
-- 2026-11-20). The list itself is never changed; the editor (right-click a slot) shows them all.
function BiS.Unfound(id)
	local known = type(id) == "number" and ns.Data and ns.Data.ItemSources and ns.Data.ItemSources[id]
	return type(known) == "table" and known.unfound == true
end
function BiS.ShowUnfound()
	local root = Root()
	return root ~= nil and root.showUnfound == true
end
function BiS.SetShowUnfound(on)
	local root = Root()
	if not root then return end
	root.showUnfound = on and true or nil
	Changed()
end
-- An item you wear or carry is found - by you: never hidden (it gets its check, rank and marks as any other).
local function Have(id)
	local okWorn, worn = pcall(C_Item.IsEquippedItem, id)
	if okWorn and not issecretvalue(worn) and worn == true then return true end
	local ok, count = pcall(C_Item.GetItemCount, id, false)
	return ok and type(count) == "number" and not issecretvalue(count) and count > 0
end
function BiS.Hidden(id) return BiS.Unfound(id) and not BiS.ShowUnfound() and not Have(id) end

-- Ready-made lists (Data/BiSPresets.lua, 2026-11-18: the user asked for a Beast Mastery pre-raid list in For me):
-- each preset of the class is added ONCE as an ordinary list of the class (s.presets[key] = its version), so a
-- deleted one never comes back. A newer version of a preset replaces the slots of its list only while nobody has
-- changed that list's picks (list.edited, set by Put / Remove / Move); a renamed list still follows.
local function CopySlots(slots)
	local out = {}
	for slot, picks in pairs(type(slots) == "table" and slots or {}) do
		if IsSlot(slot) and type(picks) == "table" then
			local copy = {}
			for _, entry in ipairs(picks) do
				local id = type(entry) == "table" and entry.id or entry
				if type(id) == "number" and #copy < MAX_PER_SLOT then
					copy[#copy + 1] = { id = id, suffix = type(entry) == "table" and entry.suffix or nil }
				end
			end
			if #copy > 0 then out[slot] = copy end
		end
	end
	return out
end
-- A list still under a name its preset shipped with before (preset.was) takes the preset's name of today (2026-12-23,
-- the user: "..." - every ready-made list says which it is). A name the player gave
-- matches no former name and is never touched. Once per store and session.
local renamed = setmetatable({}, { __mode = "k" })
local function RenamePresets(s, presets)
	if renamed[s] then return false end
	renamed[s] = true
	local byKey, taken, changed = {}, {}, false
	for _, preset in ipairs(presets) do
		if type(preset.key) == "string" and type(preset.was) == "table" then byKey[preset.key] = preset end
	end
	for _, list in ipairs(s.lists) do if type(list.name) == "string" then taken[list.name] = true end end
	for _, list in ipairs(s.lists) do
		local preset = type(list.preset) == "string" and byKey[list.preset]
		local name = preset and tostring(preset.name or ""):sub(1, NAME_MAX)
		if preset and name ~= "" and not taken[name] then
			for _, old in ipairs(preset.was) do
				if list.name == old then
					taken[old], taken[name] = nil, true
					list.name = name
					changed = true
					break
				end
			end
		end
	end
	return changed
end
SeedPresets = function(s, class)
	local all = ns.Data and ns.Data.BiSPresets
	local presets = type(all) == "table" and all[class]
	if type(presets) ~= "table" or #SlotKeys() == 0 then return end -- For me's slots not loaded yet: next call
	if type(s.presets) ~= "table" then s.presets = {} end
	local changed = false
	local side = UnitFactionGroup and UnitFactionGroup("player")
	for _, preset in ipairs(presets) do
		local key, v = preset.key, tonumber(preset.version) or 1
		local have = s.presets[key]
		-- one side's list: added by that side's characters only (none at all while the side cannot be read yet)
		local mine = preset.faction == nil or preset.faction == side
		if type(key) == "string" and have == nil and mine then
			local taken, name, n = {}, tostring(preset.name or "Pre-BiS"):sub(1, NAME_MAX), 2
			for _, list in ipairs(s.lists) do if type(list.name) == "string" then taken[list.name] = true end end
			local base = name
			while taken[name] do name, n = base .. " " .. n, n + 1 end
			s.lists[#s.lists + 1] = { id = s.nextId, name = name, spec = preset.spec, slots = CopySlots(preset.slots),
				preset = key, presetVersion = v }
			s.nextId = s.nextId + 1
			s.presets[key] = v
			changed = true
		elseif type(key) == "string" and type(have) == "number" and have < v then
			for _, list in ipairs(s.lists) do
				if list.preset == key and not list.edited then
					list.slots, list.presetVersion = CopySlots(preset.slots), v
				end
			end
			s.presets[key] = v
			changed = true
		end
	end
	if RenamePresets(s, presets) then changed = true end
	if changed then version = version + 1 end -- read on the next draw; no listeners from inside a read
end

local function Store(class)
	local root = Root()
	class = class or ClassFile()
	if not (root and class) then return nil end
	local s = root[class]
	if type(s) ~= "table" then
		s = {}
		root[class] = s
	end
	if type(s.lists) ~= "table" then s.lists = {} end
	if type(s.active) ~= "table" then s.active = {} end
	if type(s.nextId) ~= "number" then
		local most = 0
		for _, list in ipairs(s.lists) do if type(list.id) == "number" and list.id > most then most = list.id end end
		s.nextId = most + 1
	end
	SeedPresets(s, class)
	return s
end
BiS.Store = Store

function BiS.Lists(class)
	local s = Store(class)
	return s and s.lists or {}
end

function BiS.Get(id, class)
	for _, list in ipairs(BiS.Lists(class)) do if list.id == id then return list end end
	return nil
end

local function Mine()
	local s = Store()
	if not s then return nil end
	local key = CharKey()
	if type(s.active[key]) ~= "table" then s.active[key] = {} end
	return s.active[key]
end

-- The talent tree the lists follow (For me's weights: the override or the tree with most points).
local function Tab()
	local spec = ns.ForMe and ns.ForMe.SpecInfo and ns.ForMe.SpecInfo()
	return spec and spec.tab or 1
end

-- The list chosen for this character's tree (nil: none).
function BiS.ActiveList()
	local mine = Mine()
	local id = mine and mine[Tab()]
	return id and BiS.Get(id) or nil
end

-- A BiS list on show in For me (else Upgrades).
function BiS.Shown()
	local mine = Mine()
	return mine ~= nil and mine.view == "bis"
end

function BiS.Show(id)
	local mine = Mine()
	if not mine then return end
	if id then mine[Tab()] = id end
	mine.view = "bis"
	Changed()
end

function BiS.ShowUpgrades()
	local mine = Mine()
	if mine then mine.view = nil end
end

-- A name not taken among the class's lists: "Raid prep", else "Raid prep 2", "Raid prep 3" ...
function BiS.UniqueName(name, class, except)
	name = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then name = "BiS" end
	name = name:sub(1, NAME_MAX)
	local taken = {}
	for _, list in ipairs(BiS.Lists(class)) do if list ~= except then taken[list.name] = true end end
	if not taken[name] then return name end
	local n = 2
	while taken[name .. " " .. n] do n = n + 1 end
	return name .. " " .. n
end

function BiS.New(name, class, spec)
	local s = Store(class)
	if not s then return nil end
	local list = { id = s.nextId, name = BiS.UniqueName(name, class), spec = spec, slots = {} }
	s.nextId = s.nextId + 1
	s.lists[#s.lists + 1] = list
	Changed()
	return list
end

function BiS.Rename(list, name)
	if not list then return end
	list.name = BiS.UniqueName(name, nil, list)
	Changed()
end

function BiS.Delete(id, class)
	local s = Store(class)
	if not s then return end
	for i, list in ipairs(s.lists) do
		if list.id == id then table.remove(s.lists, i) break end
	end
	-- Every character's choice of it goes too.
	for _, mine in pairs(s.active) do
		if type(mine) == "table" then
			for tab, chosen in pairs(mine) do if chosen == id then mine[tab] = nil end end
		end
	end
	Changed()
end

-- The active list, made when there is none ("Marksmanship BiS") and chosen for this tree.
function BiS.EnsureList()
	local list = BiS.ActiveList()
	if list then return list end
	local spec = ns.ForMe and ns.ForMe.SpecInfo and ns.ForMe.SpecInfo()
	list = BiS.New((spec and spec.name or "My") .. " BiS", nil, Tab())
	local mine = Mine()
	if list and mine then mine[Tab()] = list.id end
	return list
end

--------------------------------------------------------------------------------
-- Picks
--------------------------------------------------------------------------------

local function EntryId(entry) return type(entry) == "table" and entry.id or entry end

-- Where an item is in a list: slot, rank (its first place), or nil.
function BiS.Find(list, id, slot)
	if not list then return nil end
	for _, key in ipairs(slot and { slot } or SlotKeys()) do
		for rank, entry in ipairs(list.slots and list.slots[key] or {}) do
			if EntryId(entry) == id then return key, rank end
		end
	end
	return nil
end

-- As Find, with the rank as the views count it: the items hidden as not found yet (BiS.Hidden) skipped, so the first
-- shown pick is the BiS. A hidden item itself: the place it would take (so its star still shows the day it drops), as
-- ns.Gear's lookup ranks it.
function BiS.ShownFind(list, id)
	if not list then return nil end
	for _, key in ipairs(SlotKeys()) do
		local rank = 0
		for _, entry in ipairs(list.slots and list.slots[key] or {}) do
			local at = EntryId(entry)
			local hidden = BiS.Hidden(at)
			if not hidden then rank = rank + 1 end
			if at == id then return key, hidden and rank + 1 or rank end
		end
	end
	return nil
end

-- The item at a rank in a slot: 1 = BiS, 2.. = backups. It leaves its old place in that slot first; the slot keeps
-- MAX_PER_SLOT picks (the last falls off).
function BiS.Put(list, slot, id, rank, suffix)
	if not (list and IsSlot(slot) and type(id) == "number") then return false end
	list.slots = list.slots or {}
	local picks = list.slots[slot] or {}
	list.slots[slot] = picks
	local old
	for i, entry in ipairs(picks) do
		if EntryId(entry) == id then old = table.remove(picks, i) break end
	end
	local entry = { id = id, suffix = suffix or (type(old) == "table" and old.suffix) or nil }
	rank = math.max(1, math.min(rank or (#picks + 1), #picks + 1))
	table.insert(picks, rank, entry)
	while #picks > MAX_PER_SLOT do table.remove(picks) end
	if list.preset then list.edited = true end
	Changed()
	return true
end

function BiS.Remove(list, slot, id)
	local picks = list and list.slots and list.slots[slot]
	if not picks then return false end
	for i, entry in ipairs(picks) do
		if EntryId(entry) == id then
			table.remove(picks, i)
			if #picks == 0 then list.slots[slot] = nil end
			if list.preset then list.edited = true end
			Changed()
			return true
		end
	end
	return false
end

function BiS.Move(list, slot, from, to)
	local picks = list and list.slots and list.slots[slot]
	if not (picks and picks[from]) then return false end
	to = math.max(1, math.min(to, #picks))
	if to == from then return false end
	local entry = table.remove(picks, from)
	table.insert(picks, to, entry)
	if list.preset then list.edited = true end
	Changed()
	return true
end

-- The doll slot an item goes in for a list: where it already is, else a slot of its kind with no BiS yet, else the
-- first of its kind (rings and trinkets: two slots).
function BiS.SlotFor(list, id)
	local S = Slots()
	local info = ns.ForMe and ns.ForMe.Instant(id)
	local slots = info and info.kind and S and S.OfKind(info.kind) or {}
	if #slots == 0 then return nil end
	if list then
		for _, slot in ipairs(slots) do if BiS.Find(list, id, slot) then return slot end end
		for _, slot in ipairs(slots) do
			local picks = list.slots and list.slots[slot]
			if not (picks and picks[1]) then return slot end
		end
	end
	return slots[1]
end

-- A slot with MAX_PER_SLOT picks that does not hold this item: nothing more goes in (the error line says why).
local function FullText(slot)
	local F = ns.ForMe
	return ("%s has %d picks: remove one first (right-click it)."):format(F.Slots.LABEL[slot] or slot, MAX_PER_SLOT)
end
local function IsFull(list, slot, id)
	local picks = list and list.slots and list.slots[slot]
	return picks ~= nil and #picks >= MAX_PER_SLOT and not BiS.Find(list, id, slot)
end

--------------------------------------------------------------------------------
-- Marks: one star everywhere - gold = the BiS pick (or on your wishlist), silver = a backup
--------------------------------------------------------------------------------

local function Wishes()
	local loot = ns.DungeonLoot
	return loot and loot.Wishes and loot.Wishes() or {}
end

-- The star an item wears in the active list: "gold" / "silver" / nil (the wishlist counts gold).
function BiS.Mark(id)
	if type(id) ~= "number" then return nil end
	local _, rank = BiS.ShownFind(BiS.ActiveList(), id)
	if rank == 1 then return "gold" end
	if Wishes()[id] then return "gold" end
	if rank then return "silver" end
	return nil
end

-- The tooltip line: "BiS for Hands - Dungeon set", "Backup 2 for Hands - Dungeon set", "On your wishlist".
function BiS.MarkLine(id)
	local list = BiS.ActiveList()
	local slot, rank = BiS.ShownFind(list, id)
	local S = Slots()
	if rank then
		local label = S and S.LABEL[slot] or slot
		return (rank == 1 and "BiS" or ("Backup " .. (rank - 1))) .. " for " .. label .. " - " .. BiS.SafeName(list.name)
	end
	if Wishes()[id] then return "On your wishlist" end
	return nil
end

-- Every list of this class and the wishlist: { rank, slot, list = name, active, wish } for the best rank found, or nil.
-- A list entry with a suffix matches that suffix only. Not what the drop alerts, bag marks or Character frame read:
-- they read only the active list of the current tree and the wishlist (ns.Gear.RankOf, decided 2026-10-07). Kept for
-- the harness (docs/harness/wave4a.lua) and a future "on any of your lists" view.
function BiS.Lookup(id, suffix)
	if type(id) ~= "number" then return nil end
	local best
	local active = BiS.ActiveList()
	for _, list in ipairs(BiS.Lists()) do
		for _, slot in ipairs(SlotKeys()) do
			for rank, entry in ipairs(list.slots and list.slots[slot] or {}) do
				local want = type(entry) == "table" and entry.suffix
				if EntryId(entry) == id and (not want or not suffix or want == suffix) then
					if not best or rank < best.rank or (rank == best.rank and list == active) then
						best = { rank = rank, slot = slot, list = list.name, listId = list.id, active = list == active }
					end
				end
			end
		end
	end
	if Wishes()[id] then
		best = best or { rank = 99 }
		best.wish = true
	end
	return best
end

--------------------------------------------------------------------------------
-- Share and import
--------------------------------------------------------------------------------

local ERRORS = {
	empty = "Paste a list string first.",
	foreign = "This is not a SpookieUI list.",
	newer = "Made by a newer SpookieUI - update to import it.",
	client = "This client cannot read list strings.",
}
BiS.ERRORS = ERRORS

-- The list as a string to copy (nil, error key when the client cannot).
function BiS.Encode(list, class)
	if not ns.SettingsText.Codec() then return nil, "client" end
	if not list then return nil, "empty" end
	local l = {}
	for _, slot in ipairs(SlotKeys()) do
		local picks = list.slots and list.slots[slot]
		if picks and #picks > 0 then
			local out = {}
			for _, entry in ipairs(picks) do
				local id, suffix = EntryId(entry), type(entry) == "table" and entry.suffix or nil
				out[#out + 1] = suffix and { id, suffix } or id
			end
			l[slot] = out
		end
	end
	local data = { v = VERSION, c = class or ClassFile(), s = list.spec, n = list.name, l = l }
	return ns.SettingsText.Encode(PREFIX, data)
end

-- A pasted string is someone else's data: bounded before it is decoded and every field checked after.
local MAX_TEXT = 4096       -- characters pasted (a full list of 19 slots x 6 picks with suffixes is well under it)
local MAX_INFLATED = 65536  -- bytes after decompression (a small string must not unpack into megabytes)
local MAX_FIELDS = 8        -- top-level fields (v, c, s, n, l today)
BiS.MAX_TEXT = MAX_TEXT

-- A whole number 0 < x < 2^31 (an item ID or a suffix's bonus ID): never NaN, infinity, huge or fractional.
local function Whole(x)
	return type(x) == "number" and x == x and x > 0 and x < 2147483648 and x % 1 == 0
end

-- The number of keys of a table, counting no further than limit + 1 (a huge table costs no more than that).
local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

-- A list name as text to show: "|" doubled, so a name never reads as an escape code (menus, titles, tooltips).
function BiS.SafeName(name)
	if type(name) ~= "string" then return "" end
	return (name:gsub("|", "||"))
end

-- A string back to { class, spec, name, slots, count = slots used, items } - or nil and an error key (ERRORS).
-- Too long is "foreign" here; a later format keeps the prefix's shape ("!SUI-BIS2!": "newer"); no cap on the bytes
-- after Base64 (SettingsText.Decode).
local CAPS = { text = MAX_TEXT, long = "foreign", inflated = MAX_INFLATED, newer = "newer" }
function BiS.Decode(text)
	local data, err = ns.SettingsText.Decode(text, PREFIX, CAPS)
	if not data then return nil, err end
	-- Every field's type and size, before anything is read from it.
	if CountTo(data, MAX_FIELDS) > MAX_FIELDS then return nil, "foreign" end
	if type(data.v) ~= "number" or data.v ~= data.v or data.v % 1 ~= 0 or data.v < 1 then return nil, "foreign" end
	if data.v > VERSION then return nil, "newer" end
	if type(data.c) ~= "string" or not CLASSES[data.c] or type(data.l) ~= "table" then return nil, "foreign" end
	if data.s ~= nil and type(data.s) ~= "number" then return nil, "foreign" end
	if data.n ~= nil and (type(data.n) ~= "string" or #data.n > NAME_MAX) then return nil, "foreign" end
	local slotCount = #SlotKeys()
	if CountTo(data.l, slotCount) > slotCount then return nil, "foreign" end
	local out = { class = data.c, spec = data.s, name = data.n or "Imported", slots = {}, count = 0, items = 0, ids = {} }
	if out.spec and not (out.spec >= 1 and out.spec <= 4 and out.spec % 1 == 0) then out.spec = nil end
	for slot, picks in pairs(data.l) do
		if type(slot) ~= "string" or not IsSlot(slot) or type(picks) ~= "table" then return nil, "foreign" end
		-- A slot's picks: a plain sequence of at most MAX_PER_SLOT.
		local n = CountTo(picks, MAX_PER_SLOT)
		if n > MAX_PER_SLOT or n ~= #picks then return nil, "foreign" end
		local list = {}
		for _, entry in ipairs(picks) do
			local id, suffix
			if type(entry) == "number" then
				id = entry
			elseif type(entry) == "table" then
				if CountTo(entry, 2) > 2 then return nil, "foreign" end
				id, suffix = entry[1], entry[2]
				if suffix ~= nil and not Whole(suffix) then return nil, "foreign" end
			end
			if not Whole(id) then return nil, "foreign" end
			list[#list + 1] = { id = id, suffix = suffix }
			out.items = out.items + 1
			out.ids[#out.ids + 1] = id
		end
		if #list > 0 then
			out.slots[slot] = list
			out.count = out.count + 1
		end
	end
	return out
end

-- An import: always a new list of the string's class ("Raid prep", or "Raid prep 2" when taken), made active for its
-- tree when it is this character's class.
function BiS.Import(data)
	if type(data) ~= "table" or not CLASSES[data.class or ""] then return nil end
	local list = BiS.New(data.name, data.class, data.spec)
	if not list then return nil end
	for slot, picks in pairs(data.slots or {}) do
		list.slots[slot] = {}
		for _, entry in ipairs(picks) do list.slots[slot][#list.slots[slot] + 1] = { id = entry.id, suffix = entry.suffix } end
	end
	if data.class == ClassFile() then
		local mine = Mine()
		if mine then
			mine[data.spec or Tab()] = list.id
			mine.view = "bis"
		end
	end
	Changed()
	return list
end

-- A class's name in the game's words ("Hunter"), else the file name made readable.
function BiS.ClassName(class)
	local names = rawget(_G, "LOCALIZED_CLASS_NAMES_MALE")
	local name = type(names) == "table" and class and names[class]
	if type(name) == "string" then return name end
	return class and (class:sub(1, 1) .. class:sub(2):lower()) or "?"
end

-- "Hunter · Marksmanship · 11 slots, 15 items".
function BiS.Summary(class, spec, slots, items)
	local name = BiS.ClassName(class)
	local trees = ns.ForMe and ns.ForMe.Trees and ns.ForMe.Trees(class)
	local tree = trees and spec and trees[spec] and trees[spec].name
	local parts = { name }
	if tree then parts[#parts + 1] = tree end
	parts[#parts + 1] = ("%d %s, %d %s"):format(slots, slots == 1 and "slot" or "slots", items, items == 1 and "item" or "items")
	return table.concat(parts, "  ·  ")
end

local function ListCounts(list)
	local slots, items = 0, 0
	for _, picks in pairs(list and list.slots or {}) do
		if #picks > 0 then slots = slots + 1 items = items + #picks end
	end
	return slots, items
end
BiS.ListCounts = ListCounts

--------------------------------------------------------------------------------
-- The slot picker's box: an item ID, a link (Shift-click an item) or a Wowhead URL
--------------------------------------------------------------------------------

local function Split(text, sep)
	local out, from = {}, 1
	while true do
		local at = text:find(sep, from, true)
		if not at then out[#out + 1] = text:sub(from) break end
		out[#out + 1] = text:sub(from, at - 1)
		from = at + 1
	end
	return out
end

-- id, suffix (the first bonus ID of a link with one; a random-suffix item's version) or nil.
function BiS.ParseInput(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then return nil end
	local linkBody = text:match("item:([%d:%-]+)")
	if linkBody then
		local f = Split(linkBody, ":")
		local id = tonumber(f[1])
		local suffix
		if tonumber(f[13]) == 1 then suffix = tonumber(f[14]) end
		return id, suffix
	end
	local id = text:match("[/?&]item=(%d+)") or text:match("^item=(%d+)") or text:match("^(%d+)$")
	return tonumber(id)
end

--------------------------------------------------------------------------------
-- Redraw helpers
--------------------------------------------------------------------------------

local function Panel()
	return ns.ForMe and ns.ForMe.VisiblePanel and ns.ForMe.VisiblePanel() or K.OpenPanel()
end

local function Redraw(how)
	local panel = Panel()
	if panel and panel.fm and ns.ForMe then ns.ForMe.Redraw(panel, how or "filter") end
	if BiS.picker and BiS.picker:IsShown() then BiS.DrawPicker(true) end
end
BiS.Redraw = Redraw

-- The star landing on the slot picker's row of the item, after Set as BiS (For me v3's rows and doll carry no star:
-- the doll's badge says the rank).
local function LandStars(id)
	local picker = BiS.picker
	if not (picker and picker:IsShown() and ns.ForMe) then return end
	for _, row in pairs(picker.rows or {}) do
		if row.data and row.data.id == id and row.star and row.star:IsShown() then ns.ForMe.Land(row.star, 0) end
	end
end

--------------------------------------------------------------------------------
-- The ask: a name, a delete. Our own small dialog over the panel, not a StaticPopup: an addon-shown StaticPopup
-- taints the popup system and Blizzard's later dialogs (Guild Control forbidden calls; audit 2026-11-29).
-- The answers (docs/DESIGN.md 4 "Answers"): the action first on the left, Cancel after it.
--------------------------------------------------------------------------------

local ask -- the frame

local function CloseAsk()
	if not (ask and ask:IsShown()) then return end
	ask.edit:ClearFocus()
	ask:Hide()
end

local function AnswerAsk()
	local f = ask
	if not (f and f:IsShown()) then return end
	local done, named = f.done, f.edit:IsShown()
	local text = named and f.edit:GetText() or nil
	if named and (not text or text:gsub("%s", "") == "") then return end -- no empty name
	CloseAsk()
	if done then done(text) end
end

local function BuildAsk(panel)
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIBiSAsk", panel, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then
		f = CreateFrame("Frame", "SpookieUIBiSAsk", panel, "BackdropTemplate")
		if f.SetBackdrop then
			f:SetBackdrop({ bgFile = A.WHITE, edgeFile = A.TOOLTIP_BORDER, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
			f:SetBackdropColor(0.06, 0.05, 0.04, 0.97)
		end
	else
		if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, f) end
		if ButtonFrameTemplate_HideAttic then pcall(ButtonFrameTemplate_HideAttic, f) end
		if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
	end
	f.onCloseCallback = function() CloseAsk() return false end
	A.UseOwnLevel(f)
	Lift(f, 60)
	ns.Style.SinkBorder(f)
	f:HookScript("OnShow", function(self) ns.Style.SinkBorder(self) end)
	f:SetSize(320, 132)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f.ownTitle = Font(f, "OVERLAY", "GameFontNormal", 12)
	f.ownTitle:SetPoint("TOP", 0, -6)
	f.line = Font(f, "ARTWORK", "GameFontHighlight", 12)
	f.line:SetPoint("TOPLEFT", 20, -36)
	f.line:SetWidth(280)
	f.line:SetJustifyH("LEFT")
	f.line:SetWordWrap(true)
	f.edit = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	f.edit:SetSize(274, 20)
	f.edit:SetPoint("TOPLEFT", 26, -58)
	f.edit:SetAutoFocus(false)
	f.edit:SetMaxLetters(NAME_MAX)
	f.edit:SetScript("OnEnterPressed", Guard(AnswerAsk))
	f.edit:SetScript("OnEscapePressed", Guard(CloseAsk))
	f.answers = ns.Widgets.Answers(f, { look = "panel", main = ACCEPT or "Accept", other = CANCEL or "Cancel", width = 96, height = 22,
		onMain = Guard(AnswerAsk), onOther = Guard(CloseAsk) })
	f.answers:SetPoint("BOTTOM", 0, 12)
	f:SetScript("OnHide", function(self) self.edit:ClearFocus() self.done = nil end)
	-- Esc closes it (the edit box has the keys while it is focused: its own Esc above).
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIBiSAsk") end
	f:Hide()
	ask = f
	BiS.ask = f -- harness
	return f
end

-- opts: { title, line, name = the text in the box (nil: no box), button, done(text) }.
local function Ask(opts)
	local panel = Panel()
	if not panel then return nil end
	local f = ask or BuildAsk(panel)
	if f:GetParent() ~= panel then f:SetParent(panel) end
	if BiS.CloseDialog then BiS.CloseDialog(true) end
	f.done = opts.done
	if f.SetTitle then pcall(f.SetTitle, f, opts.title) end
	f.ownTitle:SetText(f.SetTitle and "" or opts.title)
	f.line:SetText(opts.line or "")
	f.answers.main:SetText(opts.button or ACCEPT or "Accept")
	local named = opts.name ~= nil
	f.edit:SetShown(named)
	f.edit:SetText(opts.name or "")
	f:ClearAllPoints()
	f:SetPoint("CENTER", panel, "CENTER", 0, 40)
	f:Show()
	if named then f.edit:SetFocus() f.edit:HighlightText() end
	return f
end
BiS.Ask, BiS.CloseAsk, BiS.AnswerAsk = Ask, CloseAsk, AnswerAsk -- harness

local function AskName(question, current, done)
	Ask({ title = "BiS list", line = question, name = current or "", button = ACCEPT or "Accept", done = done })
end

--------------------------------------------------------------------------------
-- Menus (UI/ContextMenu.lua): the list dropdown, an item row's right-click. Both in the blizzard look, as every menu
-- of the dungeon panels (2026-10-12 report on the loot "Show" filter: "make this menu cooler" - they match it).
--------------------------------------------------------------------------------

-- The list menu's groups: { title, lists } per tree in the trees' order, then "Other" (a list of no tree, or of a tree
-- this class has not). Inside a group: the player's own lists, then ready-made ones named Pre-..., then the rest
-- (Phase 1); alike, the stored order.
function BiS.MenuGroups(lists, trees)
	local groups, byKey, order = {}, {}, {}
	local function Group(key, title)
		if not byKey[key] then
			byKey[key] = { title = title, lists = {} }
			order[#order + 1] = key
		end
		return byKey[key]
	end
	local rows = {}
	for i, list in ipairs(lists) do
		local tree = list.spec and trees and trees[list.spec]
		local rank = 3
		if not list.preset then rank = 1 elseif type(list.name) == "string" and list.name:find("Pre%-") then rank = 2 end
		rows[#rows + 1] = { list = list, tab = tree and list.spec or math.huge, title = tree and tree.name or "Other", rank = rank, at = i }
	end
	table.sort(rows, function(a, b)
		if a.tab ~= b.tab then return a.tab < b.tab end
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.at < b.at
	end)
	for _, row in ipairs(rows) do table.insert(Group(row.tab, row.title).lists, row.list) end
	for _, key in ipairs(order) do groups[#groups + 1] = byKey[key] end
	return groups
end

-- Under its dropdown, "BiS lists" in the metal's title band; the active list ticked (in either tab).
function BiS.ListMenu(owner, panel)
	ns.DropdownMenu(owner, function(_, root)
		-- (Upgrades is For me's own tab since v3: this menu holds the lists only.)
		root:CreateTitle("BiS lists")
		local lists = BiS.Lists()
		local trees = ns.ForMe and ns.ForMe.Trees(ClassFile()) or {}
		-- By tree, each under its name (report 20261223-171239: "..."): your own
		-- lists first, then the ready-made Pre-Raid ones, then Phase 1; a list of no tree last, under Other.
		for _, group in ipairs(BiS.MenuGroups(lists, trees)) do
			root:CreateTitle(group.title)
			for _, list in ipairs(group.lists) do
				root:CreateRadio(BiS.SafeName(list.name), function()
					return BiS.ActiveList() == list
				end, Guard(function()
					BiS.Show(list.id)
					Redraw("filter")
				end))
			end
		end
		if #lists == 0 then
			local none = root:CreateButton("|cffa0a0a0No lists yet|r", function() end)
			if none and none.SetEnabled then none:SetEnabled(false) end
		end
		root:CreateDivider()
		root:CreateButton("New list...", Guard(function()
			local spec = ns.ForMe.SpecInfo()
			AskName("Name the new BiS list:", (spec.name or "My") .. " BiS", Guard(function(name)
				local list = BiS.New(name, nil, spec.tab)
				if list then BiS.Show(list.id) end
				Redraw("filter")
			end))
		end))
		local active = BiS.ActiveList()
		local rename = root:CreateButton("Rename...", Guard(function()
			local list = BiS.ActiveList()
			if not list then return end
			AskName("A new name for the list:", list.name, Guard(function(name)
				BiS.Rename(list, name)
				Redraw("filter")
			end))
		end))
		local share = root:CreateButton("Share...", Guard(function() BiS.OpenDialog(panel, "share") end))
		root:CreateButton("Import...", Guard(function() BiS.OpenDialog(panel, "import") end))
		local delete = root:CreateButton("Delete", Guard(function()
			local list = BiS.ActiveList()
			if not list then return end
			Ask({ title = "Delete list", line = ("Delete the BiS list \"%s\"?"):format(BiS.SafeName(list.name)),
				button = DELETE or "Delete", done = Guard(function()
					BiS.Delete(list.id)
					BiS.ShowUpgrades()
					Redraw("filter")
				end) })
		end))
		for _, button in ipairs({ rename, share, delete }) do
			if button and button.SetEnabled then button:SetEnabled(active ~= nil) end
		end
		root:CreateDivider()
		root:CreateCheckbox("Show items not found yet", BiS.ShowUnfound, Guard(function()
			BiS.SetShowUnfound(not BiS.ShowUnfound())
			Redraw("filter")
		end))
	end, { style = "blizzard" })
end

-- The three list entries on an item (For me rows, Dungeon loot rows): Set as BiS for <slot> / Add as backup / Remove.
local function AddPickEntries(root, id, slot)
	local list = BiS.ActiveList()
	local S = Slots()
	slot = slot or BiS.SlotFor(list, id)
	if not slot then return nil end
	local label = S and S.LABEL[slot] or slot
	local _, rank = BiS.Find(list, id, slot)
	-- A full slot (six picks, this item not among them): both entries off and the error line under them - no backup
	-- is dropped to make room.
	local full = IsFull(list, slot, id)
	local set = root:CreateButton("Set as BiS for " .. label, Guard(function()
		local l = BiS.EnsureList()
		if IsFull(l, slot, id) then return end
		BiS.Put(l, slot, id, 1)
		Redraw("filter")
		LandStars(id, slot)
	end))
	-- (already the BiS: first in the list, or the first shown with items not found yet hidden before it - a Put would
	-- change nothing you see and stop a ready-made list from following its updates)
	local shownSlot, shownRank = BiS.ShownFind(list, id)
	local top = rank == 1 or (shownSlot == slot and shownRank == 1 and not BiS.Hidden(id))
	if set and set.SetEnabled then set:SetEnabled(not top and not full) end
	local add = root:CreateButton("Add as backup", Guard(function()
		local l = BiS.EnsureList()
		if IsFull(l, slot, id) then return end
		BiS.Put(l, slot, id, nil)
		Redraw("filter")
		LandStars(id, slot)
	end))
	if add and add.SetEnabled then add:SetEnabled(rank == nil and not full) end
	if full then
		local note = root:CreateButton("|cffff6060" .. FullText(slot) .. "|r", function() end)
		if note and note.SetEnabled then note:SetEnabled(false) end
	end
	local remove = root:CreateButton("Remove from " .. (list and BiS.SafeName(list.name) or "your list"), Guard(function()
		BiS.Remove(BiS.ActiveList(), slot, id)
		Redraw("filter")
	end))
	if remove and remove.SetEnabled then remove:SetEnabled(rank ~= nil) end
	return slot
end

-- A For me row's right-click: the item's name (in the title band), the pick entries, the slot picker, the item in
-- Dungeon loot.
function BiS.RowMenu(owner, panel, r)
	if not r then return end
	ns.ContextMenu(owner, function(_, root)
		local name = r.facts and r.facts.name or (r.cand and r.cand.dataName) or ("item " .. r.id)
		root:CreateTitle(name)
		local S = Slots()
		local slot = AddPickEntries(root, r.id, r.slot)
		root:CreateDivider()
		if slot then
			root:CreateButton("Slot picker: " .. (S and S.LABEL[slot] or slot) .. "...", Guard(function() BiS.OpenPicker(panel, slot) end))
		end
		local def = ns.ForMe.Current().defs[r.src]
		if def and def.kind == "dungeon" and r.cand then
			root:CreateButton("Show it in Dungeon loot", Guard(function() ns.ForMe.Choose.Go(panel, { id = r.id, src = r.src, cand = r.cand }) end))
		end
	end, { style = "blizzard" })
end

-- Dungeon loot's row menu (Modules/Guide/DungeonLoot.lua adds this): the same pick entries.
function BiS.AddLootMenu(root, id)
	if not (root and type(id) == "number" and ns.ForMe) then return end
	root:CreateDivider()
	AddPickEntries(root, id, nil)
end

--------------------------------------------------------------------------------
-- The slot picker: our frame in Blizzard's menu look, out of the slot toward the room
--------------------------------------------------------------------------------

local PK = { W = 300, MAX_H = 392, PAD = 10, ROW_H = 24, ROW_W = 280, BOX_H = 24, HEAD_H = 20, ERROR_H = 16, HINT_H = 22, TOP = 26, SHOW = 6 }
BiS.PickerLayout = PK
local pick = { slot = nil, error = nil, rows = {}, free = {}, heads = {} }
BiS.PickerState = function() return pick end

local function PickRowEnter(self)
	A.HoverFade(self, self.hover, true)
	local r = self.data
	if not r then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(r.id)
	if r.section == "picks" then
		GameTooltip:AddLine(r.rank == 1 and "Your BiS" or ("Backup " .. (r.rank - 1)), 1, 0.82, 0)
		GameTooltip:AddLine("Shift-click: BiS  ·  Drag: order  ·  Right-click: remove", 0.5, 0.5, 0.5, true)
	else
		GameTooltip:AddLine("Click: add as backup  ·  Shift-click: BiS", 0.5, 0.5, 0.5, true)
	end
	GameTooltip:Show()
end

local function NewPickRow(picker)
	local row = CreateFrame("Button", nil, picker.body)
	row:SetSize(PK.ROW_W, PK.ROW_H)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row:RegisterForDrag("LeftButton")
	row.hover = A.Solid(row, "BACKGROUND", 1, 1, 1, 0.07)
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.rank = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.rank:SetPoint("LEFT", 2, 0)
	row.rank:SetWidth(12)
	row.rank:SetJustifyH("RIGHT")
	A.Color(row.rank, A.GREY)
	row.slot = A.ItemSlot(row, 20)
	row.slot:SetPoint("LEFT", 18, 0)
	row.slot:EnableMouse(false)
	row.star = ns.ForMe.NewStar(row, 11, 10)
	row.star:SetPoint("TOPLEFT", row.slot, "TOPLEFT", 12, 3)
	row.name = Font(row, "ARTWORK", "GameFontNormal", 12)
	row.name:SetPoint("LEFT", 44, 0)
	-- Name and value apart, the value as wide as "Level 54 +12.5%" in game (2026-10-07 self-test: "Level 31 +0.3%"
	-- needed 86 of 82); a longer item name is cut, the item's own tooltip has it.
	row.name:SetWidth(130)
	row.name.cutWithTip = true
	row.value = Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.value:SetPoint("RIGHT", -4, 0)
	row.value:SetJustifyH("RIGHT")
	row.value:SetWidth(98)
	row:SetScript("OnEnter", Guard(PickRowEnter))
	row:SetScript("OnLeave", function(self) A.HoverFade(self, self.hover, false) A.HideTip(self) end)
	row:SetScript("OnClick", Guard(function(self, button) BiS.PickClick(self, button) end))
	row:SetScript("OnDragStart", Guard(function(self) BiS.PickDrag(self, true) end))
	row:SetScript("OnDragStop", Guard(function(self) BiS.PickDrag(self, false) end))
	row:Hide()
	return row
end

local function NewHead(picker, text)
	local head = CreateFrame("Frame", nil, picker.body)
	head:SetSize(PK.ROW_W, PK.HEAD_H)
	head.text = Font(head, "ARTWORK", "GameFontNormalSmall", 11)
	head.text:SetPoint("LEFT", 0, -1)
	head.text:SetText(text)
	A.Color(head.text, A.GOLD)
	head.rule = head:CreateTexture(nil, "ARTWORK")
	A.Set(head.rule, "scrollLine")
	head.rule:SetHeight(8)
	head.rule:SetPoint("LEFT", head.text, "RIGHT", 6, 0)
	head.rule:SetPoint("RIGHT", head, "RIGHT", 0, 0)
	head:Hide()
	return head
end

local function BuildPicker(panel)
	local picker = CreateFrame("Frame", nil, panel)
	Lift(picker, 45)
	picker:SetSize(PK.W, 200)
	picker:EnableMouse(true)
	picker:SetClipsChildren(true)
	A.Solid(picker, "BACKGROUND", 0, 0, 0, 0.92, -1):SetAllPoints()
	for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = A.Solid(picker, "BORDER", 0.35, 0.35, 0.35, 1)
		line:SetPoint(e[1])
		line:SetPoint(e[2])
		if e[3] then line:SetHeight(1) else line:SetWidth(1) end
	end
	picker.title = Font(picker, "ARTWORK", "GameFontNormal", 12)
	picker.title:SetPoint("TOPLEFT", PK.PAD, -8)
	picker.listName = Font(picker, "ARTWORK", "GameFontHighlightSmall", 11)
	picker.listName:SetPoint("TOPRIGHT", -PK.PAD, -9)
	picker.listName:SetJustifyH("RIGHT")
	picker.listName:SetWidth(150)
	A.Color(picker.listName, A.GREY)
	-- The box: Blizzard's search box (magnifier, instructions, clear button), else a plain input box.
	local ok, box = pcall(CreateFrame, "EditBox", nil, picker, "SearchBoxTemplate")
	if not ok or type(box) ~= "table" then box = CreateFrame("EditBox", nil, picker, "InputBoxTemplate") end
	box:SetSize(PK.ROW_W - 6, PK.BOX_H - 4)
	box:SetPoint("TOPLEFT", PK.PAD + 6, -(PK.TOP + 2))
	box:SetAutoFocus(false)
	if box.Instructions and box.Instructions.SetText then box.Instructions:SetText("Item ID, link or Wowhead URL") end
	box:SetScript("OnEnterPressed", Guard(function(self) BiS.PickInput(self:GetText()) end))
	box:SetScript("OnEscapePressed", Guard(function() BiS.ClosePicker() end))
	picker.box = box
	-- A Shift-click on an item while the box has the focus puts its link in (the chat's own hook does the same).
	if ChatEdit_InsertLink and not BiS.linkHooked then
		BiS.linkHooked = true
		ns.Features.Hooked({ "forMe" }, function() local db = ns.GetDB("dungeons") return db ~= nil and db.forMeTab ~= false end)
		hooksecurefunc("ChatEdit_InsertLink", function(link)
			local p = BiS.picker
			if p and p:IsShown() and p.box:HasFocus() and type(link) == "string" then
				p.box:SetText(link)
				BiS.PickInput(link)
			end
		end)
	end
	picker.err = Font(picker, "ARTWORK", "GameFontHighlightSmall", 11)
	picker.err:SetPoint("TOPLEFT", PK.PAD + 2, -(PK.TOP + PK.BOX_H + 2))
	picker.err:SetWidth(PK.ROW_W)
	A.Color(picker.err, A.LIGHT_RED)
	picker.body = CreateFrame("Frame", nil, picker)
	picker.body:SetPoint("TOPLEFT", PK.PAD, 0)
	picker.body:SetSize(PK.ROW_W, PK.MAX_H)
	picker.hint = Font(picker, "ARTWORK", "GameFontHighlightSmall", 11)
	picker.hint:SetPoint("BOTTOMLEFT", PK.PAD, 7)
	picker.hint:SetWidth(PK.ROW_W)
	picker.hint:SetText("Click: backup  ·  Shift-click: BiS  ·  Drag: order") -- whole in 280 (the longer words needed 293)
	A.Color(picker.hint, A.GREY)
	picker.heads = { picks = NewHead(picker, "Your picks"), ranking = NewHead(picker, "For me's ranking"), drops = NewHead(picker, "Dungeon drops you can use") }
	picker.empty = Font(picker.body, "ARTWORK", "GameFontHighlightSmall", 11)
	A.Color(picker.empty, A.GREY)
	picker.rows, picker.free = {}, {}
	-- A click anywhere else in the window closes it (under the picker, over everything of ours).
	local catcher = CreateFrame("Button", nil, panel)
	Lift(catcher, 44)
	catcher:SetAllPoints(panel)
	catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	catcher:SetScript("OnClick", Guard(function() BiS.ClosePicker() end))
	catcher:Hide()
	picker.catcher = catcher
	-- Escape: our own key handler while the picker is up (out of combat; in combat the box's Escape closes it).
	picker:SetScript("OnKeyDown", function(self, key)
		if key == "ESCAPE" then
			if not InCombatLockdown() then pcall(self.SetPropagateKeyboardInput, self, false) end
			BiS.ClosePicker()
		elseif not InCombatLockdown() then
			pcall(self.SetPropagateKeyboardInput, self, true)
		end
	end)
	picker:SetScript("OnHide", function(self)
		self.catcher:Hide()
		if not InCombatLockdown() then pcall(self.EnableKeyboard, self, false) end
	end)
	picker:Hide()
	BiS.picker = picker
	return picker
end

-- The picker's model: its sections and rows, keyed by item (a row moving from For me's ranking to Your picks is the
-- same frame and travels).
local function PickerModel(slot)
	local F = ns.ForMe
	local C = F.Current()
	local list = BiS.ActiveList()
	local fam = F.Slots.Family(slot)
	local out, used = { picks = {}, ranking = {}, drops = {} }, {}
	for rank, entry in ipairs(list and list.slots and list.slots[slot] or {}) do
		local id = EntryId(entry)
		used[id] = true
		out.picks[#out.picks + 1] = { id = id, rank = rank, section = "picks", suffix = type(entry) == "table" and entry.suffix or nil }
	end
	-- For me's ranking: the top 6 for this slot (its family), not picked.
	for _, u in ipairs(C.ups) do
		if #out.ranking >= PK.SHOW then break end
		if F.Slots.Family(u.slot) == fam and not used[u.id] then
			used[u.id] = true
			out.ranking[#out.ranking + 1] = { id = u.id, section = "ranking" }
		end
	end
	-- Dungeon drops you can use: Data/Loot.lua items of this slot your class can wear, not shown above, by item level.
	-- Only open dungeons: one not open yet (Forever's "Soon") keeps its known drops on its Loot tab.
	local drops = {}
	local Instant = F.Instant
	for _, dungeon in ipairs(K.G.All()) do
		local data = not K.Closed(dungeon) and ns.Data.Loot and dungeon.key and ns.Data.Loot[dungeon.key]
		if data then
			for _, group in ipairs({ data.bosses or {}, data.rares or {} }) do
				for _, rec in ipairs(group) do
					for _, item in ipairs(rec.items or {}) do
						local info = type(item.id) == "number" and not item.quest and not used[item.id] and Instant(item.id)
						if info and info.kind then
							local fits = false
							for _, s in ipairs(F.Slots.OfKind(info.kind)) do if F.Slots.Family(s) == fam then fits = true end end
							if fits and F.Usable(item.id, info.kind) then
								used[item.id] = true
								local _, _, _, ilvl = C_Item.GetItemInfo(item.id)
								drops[#drops + 1] = { id = item.id, section = "drops", ilvl = tonumber(ilvl) or 0, name = item.name }
							end
						end
					end
				end
			end
		end
	end
	table.sort(drops, function(a, b) if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end return a.id < b.id end)
	for i = 1, math.min(PK.SHOW, #drops) do out.drops[i] = drops[i] end
	return out, list
end
BiS.PickerModel = PickerModel -- docs/harness/bossnames1109.lua: no drop of a dungeon not open yet

local function FillPickRow(row, r, slot)
	row.data = r
	local F = ns.ForMe
	local v = F.Value(r.id, slot, r.suffix)
	local facts = v and v.facts
	if facts then
		A.SetSlotItem(row.slot, r.id, facts.icon, facts.quality, nil, false)
		row.name:SetText(facts.name)
		row.name:SetTextColor(A.QualityColor(facts.quality))
	else
		local info = F.Instant(r.id)
		A.SetSlotItem(row.slot, r.id, info and info.icon, 1, nil, true, not (info and info.icon))
		row.name:SetText(r.name or ("item " .. r.id))
		A.Color(row.name, A.GREY)
	end
	local C = F.Current()
	local worn = false
	for _, s in ipairs({ slot }) do local w = C.worn[s] if w and w.id == r.id then worn = true end end
	if worn then
		row.value:SetText("Worn")
		A.Color(row.value, A.GREY)
	elseif v and v.later and v.req then
		row.value:SetText(("Level %d"):format(v.req) .. (v.pct and not v.vary and (" " .. F.PctText(v.pct)) or ""))
		row.value:SetTextColor(A.Difficulty(v.req))
	elseif v and v.vary then
		row.value:SetText("stats vary")
		A.Color(row.value, A.GREY)
	elseif v and v.pct then
		row.value:SetText(F.PctText(v.pct))
		if v.pct >= 0 then A.Color(row.value, F.GainInk(v.pct)) else A.Color(row.value, A.GREY) end
	else
		row.value:SetText("")
	end
	row.rank:SetText(r.rank and tostring(r.rank) or "")
	local mark = BiS.Mark(r.id)
	row.star:SetShown(mark ~= nil)
	if mark then F.SetStar(row.star.tex, mark) end
end

local function PlaceRow(row, y, animate, duration)
	local from = row.drawY
	row.y = y
	if animate and from and math.abs(from - y) > 0.5 then
		A.Animate(row, "move", duration or 0.28, 0, function(p)
			row.drawY = A.Lerp(from, y, p)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -row.drawY)
		end)
	else
		A.Stop(row, "move")
		row.drawY = y
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -y)
	end
end

-- Lays the picker out (animate: rows that stay travel to their new place).
function BiS.DrawPicker(animate, moveDuration)
	local picker = BiS.picker
	if not (picker and pick.slot) then return end
	local F = ns.ForMe
	local slot = pick.slot
	local model, list = PickerModel(slot)
	picker.title:SetText(F.Slots.LABEL[slot] or slot)
	picker.listName:SetText(list and BiS.SafeName(list.name) or "no list yet")
	picker.err:SetText(pick.error or "")
	picker.err:SetShown(pick.error ~= nil)
	local y = PK.TOP + PK.BOX_H + 6 + (pick.error and PK.ERROR_H or 0)
	local seen = {}
	local room = PK.MAX_H - PK.HINT_H
	picker.empty:Hide()
	for _, section in ipairs({ "picks", "ranking", "drops" }) do
		local rows = model[section]
		local head = picker.heads[section]
		if #rows > 0 or section == "picks" then
			head:ClearAllPoints()
			head:SetPoint("TOPLEFT", 0, -y)
			head:Show()
			y = y + PK.HEAD_H
			if #rows == 0 then
				picker.empty:ClearAllPoints()
				picker.empty:SetPoint("TOPLEFT", 2, -(y + 4))
				picker.empty:SetText("No picks yet: click a row below.")
				picker.empty:Show()
				y = y + PK.ROW_H
			end
			for _, r in ipairs(rows) do
				if y + PK.ROW_H > room then break end
				local key = "i" .. r.id
				seen[key] = true
				local row = picker.rows[key]
				local fresh = not row
				if fresh then
					row = table.remove(picker.free) or NewPickRow(picker)
					picker.rows[key] = row
					row.drawY = nil
					row:SetAlpha(1)
					row:Show()
				end
				row.key = key
				FillPickRow(row, r, slot)
				if not row.dragging then PlaceRow(row, y, animate and not fresh, moveDuration) end
				if fresh and animate then
					row:SetAlpha(0)
					A.Animate(row, "arrive", 0.18, 0.06, function(p) row:SetAlpha(p) end)
				end
				y = y + PK.ROW_H
			end
			y = y + 4
		else
			head:Hide()
		end
	end
	for key, row in pairs(picker.rows) do
		if not seen[key] then
			picker.rows[key] = nil
			row.data = nil
			A.Stop(row, "move")
			row:Hide()
			picker.free[#picker.free + 1] = row
		end
	end
	local h = math.min(PK.MAX_H, y + PK.HINT_H)
	picker:SetHeight(h)
	pick.height = h
	pick.model = model
end

-- Where the picker opens: beside the slot toward the room (left column: to its right; right column: to its left;
-- weapons: above), top aligned with the slot, kept inside the window. Panel units, from its top left.
function BiS.PickerPlace(slot, h)
	local F = ns.ForMe
	local L = F.Layout
	local sx, sy = F.SlotXY(slot)
	local x0, y0 = L.INSET_X + L.DOLL_X + sx, L.INSET_Y + L.DOLL_Y + sy
	local x, y, side
	local S = F.Slots
	local inLeft, inRight = false, false
	for _, k in ipairs(S.LEFT) do if k == slot then inLeft = true end end
	for _, k in ipairs(S.RIGHT) do if k == slot then inRight = true end end
	if inLeft then
		x, y, side = x0 + L.SLOT + 8, y0, "right"
	elseif inRight then
		x, y, side = x0 - 8 - PK.W, y0, "left"
	else
		x, y, side = x0 - (PK.W - L.SLOT) / 2, y0 - 8 - h, "up"
	end
	-- Inside the window's content (the inset).
	x = math.max(L.INSET_X + 2, math.min(x, L.INSET_X + L.INSET_W - 2 - PK.W))
	y = math.max(L.INSET_Y + 2, math.min(y, L.INSET_Y + L.INSET_H - 2 - h))
	return x, y, side
end

function BiS.OpenPicker(panel, slot)
	if not (panel and slot and ns.ForMe) then return end
	local picker = BiS.picker or BuildPicker(panel)
	if picker:GetParent() ~= panel then picker:SetParent(panel) end
	pick.slot = slot
	pick.error = nil
	picker.box:SetText("")
	BiS.DrawPicker(false)
	local x, y, side = BiS.PickerPlace(slot, pick.height or 200)
	pick.x, pick.y, pick.side = x, y, side
	local dx, dy = side == "right" and -8 or (side == "left" and 8 or 0), side == "up" and -8 or 0
	local function At(p)
		picker:ClearAllPoints()
		picker:SetPoint("TOPLEFT", panel, "TOPLEFT", x + dx * (1 - p), -(y + dy * (1 - p)))
	end
	picker.catcher:Show()
	picker:Show()
	if not InCombatLockdown() then pcall(picker.EnableKeyboard, picker, true) end
	picker:SetAlpha(0)
	A.Animate(picker, "open", 0.2, 0, function(p) picker:SetAlpha(p) At(p) end, nil, A.EaseOut, true)
	picker.box:SetFocus()
end

function BiS.ClosePicker(now)
	local picker = BiS.picker
	if not (picker and picker:IsShown()) then return end
	picker.box:ClearFocus()
	picker.catcher:Hide()
	local x, y, side = pick.x or 0, pick.y or 0, pick.side
	local dx, dy = side == "right" and -6 or (side == "left" and 6 or 0), side == "up" and -6 or 0
	local panel = picker:GetParent()
	if now then
		A.Stop(picker, "open")
		picker:Hide()
		picker:SetAlpha(1)
		pick.slot = nil
		return
	end
	A.Animate(picker, "open", 0.14, 0, function(p)
		picker:SetAlpha(1 - p)
		picker:ClearAllPoints()
		picker:SetPoint("TOPLEFT", panel, "TOPLEFT", x + dx * p, -(y + dy * p))
	end, function() picker:Hide() picker:SetAlpha(1) pick.slot = nil end, A.EaseIn, true)
end

-- Six picks in the slot already and this one not among them: the error line says so - for a click (add as backup)
-- and a Shift-click (set as BiS) alike; no backup is ever dropped to make room.
function BiS.Full(slot, id)
	if not IsFull(BiS.ActiveList(), slot, id) then return false end
	pick.error = FullText(slot)
	return true
end

-- The box's Enter: an item ID, a link or a Wowhead URL; the error line under the box, one at a time.
function BiS.PickInput(text)
	local F = ns.ForMe
	local slot = pick.slot
	if not slot then return false end
	local id, suffix = BiS.ParseInput(text)
	local info = id and F.Instant(id)
	if not id or not info then
		pick.error = id and ("No such item: " .. id .. ".") or "Type an item ID, Shift-click an item or paste a Wowhead link."
		BiS.DrawPicker(false)
		return false
	end
	local fits = false
	for _, s in ipairs(F.Slots.OfKind(info.kind)) do if F.Slots.Family(s) == F.Slots.Family(slot) then fits = true end end
	if not fits then
		local facts = F.Facts(id)
		-- The game's own word for the place (INVTYPE_FEET = "Feet"), else ours.
		local where = info.equipLoc and _G[info.equipLoc]
		if type(where) ~= "string" or where == "" then
			local first = F.Slots.OfKind(info.kind)[1]
			where = first and F.Slots.LABEL[first] or "other"
		end
		pick.error = ("That is %s %s item%s."):format(where:find("^[AEIOUaeiou]") and "an" or "a", where, facts and (": " .. facts.name) or "")
		BiS.DrawPicker(false)
		return false
	end
	pick.error = nil
	if BiS.Full(slot, id) then
		BiS.DrawPicker(false)
		return false
	end
	-- A random-suffix item keeps the suffix it came with; a bare ID or URL: any version ("stats vary").
	local tip = F.TipFacts(id)
	local list = BiS.EnsureList()
	BiS.Put(list, slot, id, nil, tip.random and suffix or nil)
	BiS.picker.box:SetText("")
	pick.lastAdded = id
	Redraw("filter")
	BiS.DrawPicker(true)
	return true
end

-- A row's click: ranking and drops - add as backup (Shift: BiS); a pick - Shift: BiS, right-click: remove.
function BiS.PickClick(row, button)
	local r = row.data
	local slot = pick.slot
	if not (r and slot) then return end
	local shift = IsShiftKeyDown and IsShiftKeyDown()
	if r.section == "picks" then
		local list = BiS.ActiveList()
		if button == "RightButton" then
			BiS.Remove(list, slot, r.id)
		elseif shift then
			BiS.Put(list, slot, r.id, 1)
		else
			return
		end
	else
		if button == "RightButton" then return end
		if BiS.Full(slot, r.id) then
			BiS.DrawPicker(false)
			return
		end
		local list = BiS.EnsureList()
		BiS.Put(list, slot, r.id, shift and 1 or nil)
	end
	Redraw("filter")
	BiS.DrawPicker(true)
	if shift then LandStars(r.id, slot) end
end

-- Drag a pick: the row follows the cursor (no tween); on release it takes the rank under the cursor, the others slide
-- (160 ms).
function BiS.PickDrag(row, start)
	local r = row.data
	if not (r and r.section == "picks") then return end
	local picker = BiS.picker
	if start then
		row.dragging = true
		row.dragFrom = row.y
		local _, cy = GetCursorPosition()
		row.cursorY = cy / (row:GetEffectiveScale() or 1)
		row:SetScript("OnUpdate", function(self)
			local _, y = GetCursorPosition()
			y = y / (self:GetEffectiveScale() or 1)
			local at = (self.dragFrom or 0) - (y - (self.cursorY or y))
			self.drawY = at
			self:ClearAllPoints()
			self:SetPoint("TOPLEFT", 0, -at)
		end)
		return
	end
	row:SetScript("OnUpdate", nil)
	row.dragging = nil
	local picks = pick.model and pick.model.picks or {}
	local first = picks[1] and picker.rows["i" .. picks[1].id]
	local top = first and first.y or row.y
	local to = math.floor(((row.drawY or row.y) - top) / PK.ROW_H + 0.5) + 1
	BiS.MoveTo(r.rank, to)
end

-- A pick to another rank (the drag's end; docs/harness/wave4a.lua drives it).
function BiS.MoveTo(from, to)
	local slot = pick.slot
	if not slot then return false end
	local moved = BiS.Move(BiS.ActiveList(), slot, from, to)
	Redraw("filter")
	BiS.DrawPicker(true, 0.16)
	return moved
end

--------------------------------------------------------------------------------
-- The share / import dialog
--------------------------------------------------------------------------------

local DLG = { W = 360, H = 214, X = 520, Y = 60, BOX_W = 320, BOX_H = 74, BUTTON_W = 96 }
local dialog -- the frame

local function SetDialogTitle(f, text)
	if f.SetTitle then pcall(f.SetTitle, f, text) end
	f.ownTitle:SetText(f.SetTitle and "" or text)
	f.titleText = text
end

local function BuildDialog(panel)
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIBiSDialog", panel, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then
		f = CreateFrame("Frame", "SpookieUIBiSDialog", panel, "BackdropTemplate")
		if f.SetBackdrop then
			f:SetBackdrop({ bgFile = A.WHITE, edgeFile = A.TOOLTIP_BORDER, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
			f:SetBackdropColor(0.06, 0.05, 0.04, 0.97)
		end
	else
		if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, f) end
		if ButtonFrameTemplate_HideAttic then pcall(ButtonFrameTemplate_HideAttic, f) end
		if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
	end
	-- The template's X (UIPanelCloseButton_OnClick) asks onCloseCallback first: our close (it fades), not HideUIPanel.
	f.onCloseCallback = function() BiS.CloseDialog() return false end
	A.UseOwnLevel(f)
	Lift(f, 48)
	-- Its buttons over the template's border pieces (its content sits 20 in): the border at the dialog's own level.
	ns.Style.SinkBorder(f)
	f:HookScript("OnShow", function(self) ns.Style.SinkBorder(self) end)
	f:SetSize(DLG.W, DLG.H)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f.ownTitle = Font(f, "OVERLAY", "GameFontNormal", 12)
	f.ownTitle:SetPoint("TOP", 0, -6)
	-- The line: class icon + "Hunter · Marksmanship · 11 slots, 15 items".
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(16, 16)
	f.icon:SetPoint("TOPLEFT", 20, -34)
	f.line = Font(f, "ARTWORK", "GameFontHighlight", 12)
	f.line:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
	f.line:SetWidth(DLG.W - 70)
	A.Color(f.line, A.HI)
	-- The string: Blizzard's input scroll frame, else a plain multi-line box.
	-- (Its parts are the template's parentKey fields: read raw, so a template that did not come whole is not trusted.)
	local okScroll, scroll = pcall(CreateFrame, "ScrollFrame", nil, f, "InputScrollFrameTemplate")
	local box = okScroll and type(scroll) == "table" and rawget(scroll, "EditBox") or nil
	if type(box) == "table" then
		scroll:SetSize(DLG.BOX_W, DLG.BOX_H)
		box:SetWidth(DLG.BOX_W - 18)
		local count = rawget(scroll, "CharCount")
		if count and count.Hide then count:Hide() end
	else
		if okScroll and type(scroll) == "table" and scroll.Hide then scroll:Hide() end
		scroll = CreateFrame("ScrollFrame", nil, f, "ScrollFrameTemplate")
		scroll:SetSize(DLG.BOX_W, DLG.BOX_H)
		box = CreateFrame("EditBox", nil, scroll)
		box:SetMultiLine(true)
		box:SetSize(DLG.BOX_W - 18, DLG.BOX_H)
		scroll:SetScrollChild(box)
	end
	scroll:SetPoint("TOPLEFT", 20, -58)
	if box.SetFontObject and ChatFontNormal then box:SetFontObject(ChatFontNormal) end
	box:SetAutoFocus(false)
	-- A pasted string past the import's limit is cut here and reads as not ours (BiS.Decode).
	if box.SetMaxLetters then box:SetMaxLetters(MAX_TEXT) end
	box:SetScript("OnEscapePressed", Guard(function() BiS.CloseDialog() end))
	box:HookScript("OnTextChanged", Guard(function(_, user) BiS.DialogText(user) end))
	f.scroll, f.box = scroll, box
	f.hint = Font(f, "ARTWORK", "GameFontHighlightSmall", 11)
	f.hint:SetPoint("TOPLEFT", 20, -(58 + DLG.BOX_H + 8))
	f.hint:SetWidth(DLG.BOX_W)
	A.Color(f.hint, A.GREY)
	-- The import preview (in the error's place when the string is bad).
	local preview = CreateFrame("Frame", nil, f)
	preview:SetPoint("TOPLEFT", 20, -(58 + DLG.BOX_H + 6))
	preview:SetSize(DLG.BOX_W, 56)
	preview.icon = preview:CreateTexture(nil, "ARTWORK")
	preview.icon:SetSize(16, 16)
	preview.icon:SetPoint("TOPLEFT", 0, 0)
	preview.name = Font(preview, "ARTWORK", "GameFontNormal", 12)
	preview.name:SetPoint("LEFT", preview.icon, "RIGHT", 6, 0)
	preview.name:SetWidth(DLG.BOX_W - 24)
	preview.line = Font(preview, "ARTWORK", "GameFontHighlightSmall", 11)
	preview.line:SetPoint("TOPLEFT", 22, -17)
	preview.line:SetWidth(DLG.BOX_W - 22)
	A.Color(preview.line, A.HI)
	preview.items = {}
	for i = 1, 10 do
		local slot = A.ItemSlot(preview, 20)
		slot:SetPoint("TOPLEFT", (i - 1) * 24, -34)
		slot:Hide()
		preview.items[i] = slot
	end
	preview:Hide()
	f.preview = preview
	f.err = Font(f, "ARTWORK", "GameFontHighlightSmall", 11)
	f.err:SetPoint("TOPLEFT", 20, -(58 + DLG.BOX_H + 10))
	f.err:SetWidth(DLG.BOX_W)
	A.Color(f.err, A.LIGHT_RED)
	f.err:SetWordWrap(true)
	-- Share: Close alone in the middle. Import: the answers (docs/DESIGN.md 4 "Answers"), Import first in the
	-- template's gold, Cancel after it in white.
	f.close = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.close:SetSize(DLG.BUTTON_W, 22)
	f.close:SetText(CLOSE or "Close")
	f.close:SetPoint("BOTTOM", 0, 12)
	f.close:SetScript("OnClick", Guard(function() BiS.CloseDialog() end))
	f.answers = ns.Widgets.Answers(f, { look = "panel", main = "Import", other = CANCEL or "Cancel", width = DLG.BUTTON_W, height = 22,
		onMain = Guard(function() BiS.DoImport() end), onOther = Guard(function() BiS.CloseDialog() end) })
	f.answers:SetPoint("BOTTOM", 0, 12)
	f.import, f.cancel = f.answers.main, f.answers.other
	f:SetScript("OnHide", function() if f.box then f.box:ClearFocus() end end)
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIBiSDialog") end
	f:Hide()
	dialog = f
	BiS.dialog = f
	return f
end

local function ClassIcon(tex, class)
	local atlas = class and ("groupfinder-icon-class-" .. class:lower())
	tex:SetTexCoord(0, 1, 0, 1)
	if atlas and A.HasAtlas(atlas) then tex:SetAtlas(atlas) return end
	local file = class and ("Interface\\Icons\\ClassIcon_" .. class:sub(1, 1) .. class:sub(2):lower())
	if not file or tex:SetTexture(file) == false then tex:SetTexture(A.UNKNOWN_ICON) end
	tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
end

-- mode: "share" (the active list's string, selected, Ctrl+C copies) or "import" (paste, preview, Import).
function BiS.OpenDialog(panel, mode)
	panel = panel or Panel()
	if not panel then return nil end
	local f = dialog or BuildDialog(panel)
	if f:GetParent() ~= panel then f:SetParent(panel) end
	BiS.ClosePicker(true)
	f.mode = mode
	f.decoded, f.errKey = nil, nil
	f.preview:Hide()
	f.err:SetText("")
	f.close:SetShown(mode == "share")
	f.answers:SetShown(mode ~= "share")
	if mode == "share" then
		local list = BiS.ActiveList()
		local text, err = BiS.Encode(list)
		SetDialogTitle(f, "Share " .. (list and BiS.SafeName(list.name) or "a list"))
		local slots, items = ListCounts(list)
		ClassIcon(f.icon, ClassFile())
		f.icon:Show()
		f.line:SetText(BiS.Summary(ClassFile(), list and list.spec, slots, items))
		f.line:Show()
		f.shareText = text or ""
		f.box:SetText(text or "")
		f.err:SetText(text and "" or ERRORS[err or "client"])
		f.hint:SetText("Ctrl+C copies it. Anyone with SpookieUI can import it.")
		f.hint:Show()
	else
		SetDialogTitle(f, "Import a BiS list")
		f.icon:Hide()
		f.line:SetText("")
		f.line:Hide()
		f.shareText = nil
		f.box:SetText("")
		f.hint:SetText("Paste a list string (Ctrl+V).")
		f.hint:Show()
		f.import:SetEnabled(false)
	end
	-- Drops from the list dropdown: alpha + 6 units down, 200 ms.
	local function At(p)
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", panel, "TOPLEFT", DLG.X, -(DLG.Y - 6 * (1 - p)))
	end
	f:Show()
	f:SetAlpha(0)
	A.Animate(f, "open", 0.2, 0, function(p) f:SetAlpha(p) At(p) end, nil, A.EaseOut, true)
	f.box:SetFocus()
	if mode == "share" then f.box:HighlightText() end
	return f
end

function BiS.CloseDialog(now)
	local f = dialog
	if not (f and f:IsShown()) then return end
	f.box:ClearFocus()
	if now then A.Stop(f, "open") f:Hide() f:SetAlpha(1) return end
	A.Animate(f, "open", 0.14, 0, function(p) f:SetAlpha(1 - p) end, function() f:Hide() f:SetAlpha(1) end, A.EaseIn, true)
end

local decodeToken = 0
-- The box changed: in Share the string stays as it was (selected again); in Import a decode 0.2 s after the last key.
function BiS.DialogText(user)
	local f = dialog
	if not f then return end
	if f.mode == "share" then
		if user and f.shareText and f.box:GetText() ~= f.shareText then
			f.box:SetText(f.shareText)
			f.box:HighlightText()
		end
		return
	end
	decodeToken = decodeToken + 1
	local token = decodeToken
	C_Timer.After(0.2, Guard(function()
		if token ~= decodeToken then return end
		BiS.Preview()
	end))
end

-- The import's preview: class, tree, name, slots and the first 10 items - or the error in its place.
function BiS.Preview()
	local f = dialog
	if not f then return nil end
	local data, err = BiS.Decode(f.box:GetText())
	f.decoded, f.errKey = data, err
	f.import:SetEnabled(data ~= nil)
	if not data then
		f.preview:Hide()
		f.hint:SetShown(err == "empty")
		f.err:SetText(err ~= "empty" and ERRORS[err] or "")
		return nil, err
	end
	f.hint:Hide()
	local p = f.preview
	ClassIcon(p.icon, data.class)
	p.name:SetText(BiS.SafeName(BiS.UniqueName(data.name, data.class)))
	local line = BiS.Summary(data.class, data.spec, data.count, data.items)
	if data.class ~= ClassFile() then
		local name = BiS.ClassName(data.class)
		f.err:SetText(("A %s list: it imports, For me scores it only for a %s."):format(name, name))
		A.Color(f.err, A.WHITE_INK)
	else
		f.err:SetText("")
		A.Color(f.err, A.LIGHT_RED)
	end
	p.line:SetText(line)
	for i, slot in ipairs(p.items) do
		local id = data.ids[i]
		if id then
			local info = ns.ForMe.Instant(id)
			local _, _, quality = C_Item.GetItemInfo(id)
			A.SetSlotItem(slot, id, info and info.icon, quality or 1, nil, info == nil)
			slot:Show()
		else
			slot:Hide()
		end
	end
	p:Show()
	p:SetAlpha(0)
	A.Animate(p, "in", 0.16, 0, function(t) p:SetAlpha(t) end)
	return data
end

function BiS.DoImport()
	local f = dialog
	if not f then return nil end
	local data = f.decoded or BiS.Decode(f.box:GetText())
	if not data then return nil end
	local list = BiS.Import(data)
	BiS.CloseDialog()
	Redraw("filter")
	return list
end

-- The window hidden or the mode left: the picker and the dialog go too.
function BiS.ClosePopups(now)
	BiS.ClosePicker(now)
	BiS.CloseDialog(now)
end
