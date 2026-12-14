-- Action bars > Bar sets, the data and every rule (docs/mockups/wave8.html "3. Bar sets", wave8-sets.png, -save.png,
-- -states.png; in-game answers docs/selftest/2026-10-07-barprobe.md). The page is UI/BarSetsPage.lua.
--   * A set: an account-wide record (SpookieUIDB.barSets.sets, never part of a profile), tagged with the class that
--     saved it. Per slot of the player's own bars (1-120 and 145-180, never the possess / override / vehicle slots
--     121-144): a spell (its id and name; placed at the best rank you know, ns.TrainingRanks), a macro (name, body,
--     icon, scope), an item id, a flyout id; any other kind is kept and left as it is. Keys of ACTIONBUTTON1-12 and
--     MULTIACTIONBAR1-7BUTTON1-12 when saved with keys.
--   * Macros on a slot: GetActionInfo answers the macro's current spell (barprobe), not its index, and the player's
--     macros are all named " ". The macro is found by the slot's text (its name), then the spell it casts and its icon;
--     on a load it is matched by name + body, then body, else created (a character slot, else an account slot).
--   * Load (a click, out of combat): first the bars are saved as this character's "Before loading" (one undo set,
--     replaced each time), then every slot that changes is written inside that click by C_Spell.PickupSpell /
--     PickupMacro / C_Item.PickupItem + PlaceAction (PickupAction + ClearCursor empties one), and the interface reloads
--     right after: a slot written from addon code taints Blizzard's bars until a reload (rulebook "Action slots:
--     written from addon code only with a reload right after", Modules/Training/Bars.lua). So the spec's 24 slots a
--     frame and its combat pause are gone: one click writes all, out of combat, then reloads. In combat Load is refused
--     with its reason (never queued). Nothing is written while the player holds something on the cursor. After the
--     reload one chat line says what the load did.
--   * Keys: SetBinding per command and one SaveBindings(GetCurrentBindingSet()) - only when the set holds keys and the
--     Keybinds choice is "With the set". Its default ("auto") is "Keep mine" while the binding set is account-wide (every
--     character's keys would change, barprobe 2026-10-07) and "With the set" when it is per character.
--   * Unlearned spells (Fill in later): kept per character (SpookieUIDB.barSets.pending); LEARNED_SPELL_IN_SKILL_LINE is
--     registered only while one waits and the page's On is on. When learned (out of combat) a chat line says so once and
--     the page offers Fill in: that click puts each learned spell into its slot if the slot is empty or still holds what
--     the load left, with Training's new-action mark, then reloads (an event never writes a slot: no reload could
--     follow it). A slot the player filled meanwhile lets the spell go. Training's "free slots" placer leaves a waiting
--     slot alone (ns.TrainingBars.Reserved).
--   * A set as a string: "!SUI-BARS1!" + Base64(compressed CBOR), read back with the profile import's care: a size cap
--     before decoding and before inflating, every field's type and size checked, no NaN / infinities, unknown slots and
--     bad entries left out and counted; an import lands as a new set and never overwrites one.

local _, ns = ...
local Guard = ns.Guard("bar sets")
local issecretvalue = issecretvalue or function() return false end

local BarSets = {}
ns.BarSets = BarSets

local MODULE_ID = "barSets"
local UNDO_NAME = "Before loading"
local NAME_MAX = 40
local MAX_SETS = 100
local PREFIX = "!SUI-BARS1!"
local FORMAT = 1
local MAX_TEXT = 32768       -- characters pasted (a full set of 156 macros is far under it)
local MAX_RAW = 24576        -- bytes after Base64, checked before inflating
local MAX_INFLATED = 262144  -- bytes after inflating
local MAX_BODY = 255         -- a macro body (Blizzard's limit)
local MAX_MACRO_NAME = 16
local MAX_ID = 2147483647
local BIG = 1e12
BarSets.PREFIX, BarSets.MAX_TEXT, BarSets.NAME_MAX, BarSets.UNDO_NAME = PREFIX, MAX_TEXT, NAME_MAX, UNDO_NAME

-- GetCurrentBindingSet(): 1 account-wide, 2 per character (Blizzard's ACCOUNT_BINDINGS / CHARACTER_BINDINGS).
local CHARACTER_BINDINGS = 2

--------------------------------------------------------------------------------
-- Slots, bars, binding commands
--------------------------------------------------------------------------------

-- Blizzard's bars by Edit Mode number (MultiActionBars.xml: bottom left uses MultiBar1ButtonTemplate, bottom right 2,
-- right 3, left 4, 5-7 the same).
local BARS = {
	{ bar = 1, first = 1, last = 12, frame = "MainActionBar", command = "ACTIONBUTTON" },
	{ bar = 2, first = 61, last = 72, frame = "MultiBarBottomLeft", command = "MULTIACTIONBAR1BUTTON" },
	{ bar = 3, first = 49, last = 60, frame = "MultiBarBottomRight", command = "MULTIACTIONBAR2BUTTON" },
	{ bar = 4, first = 25, last = 36, frame = "MultiBarRight", command = "MULTIACTIONBAR3BUTTON" },
	{ bar = 5, first = 37, last = 48, frame = "MultiBarLeft", command = "MULTIACTIONBAR4BUTTON" },
	{ bar = 6, first = 145, last = 156, frame = "MultiBar5", command = "MULTIACTIONBAR5BUTTON" },
	{ bar = 7, first = 157, last = 168, frame = "MultiBar6", command = "MULTIACTIONBAR6BUTTON" },
	{ bar = 8, first = 169, last = 180, frame = "MultiBar7", command = "MULTIACTIONBAR7BUTTON" },
}
-- The rows of the preview: the eight bars, then bar 1's second page and the four form / stance pages (shown only when
-- something is on them).
local ROWS = {}
for _, range in ipairs(BARS) do ROWS[#ROWS + 1] = { label = tostring(range.bar), name = "Bar " .. range.bar, first = range.first, bar = range } end
ROWS[#ROWS + 1] = { label = "P2", name = "Bar 1, page 2", first = 13, page = true }
for form = 1, 4 do
	ROWS[#ROWS + 1] = { label = "F" .. form, name = "Bar 1, form " .. form, first = 73 + (form - 1) * 12, page = true }
end
BarSets.BARS, BarSets.ROWS = BARS, ROWS

local SLOTS, IS_SLOT = {}, {}
for slot = 1, 120 do SLOTS[#SLOTS + 1] = slot end
for slot = 145, 180 do SLOTS[#SLOTS + 1] = slot end
for _, slot in ipairs(SLOTS) do IS_SLOT[slot] = true end
BarSets.SLOTS, BarSets.IS_SLOT = SLOTS, IS_SLOT

local COMMANDS, IS_COMMAND = {}, {}
for _, range in ipairs(BARS) do
	for i = 1, 12 do
		local command = range.command .. i
		COMMANDS[#COMMANDS + 1] = command
		IS_COMMAND[command] = true
	end
end
BarSets.COMMANDS = COMMANDS

-- The binding command of a slot (bars 1-8 only; bar 1's other pages share bar 1's keys).
function BarSets.CommandOf(slot)
	for _, range in ipairs(BARS) do
		if slot >= range.first and slot <= range.last then return range.command .. (slot - range.first + 1) end
	end
	return nil
end

-- "Bar 1 · slot 9".
function BarSets.Label(slot)
	for _, row in ipairs(ROWS) do
		if slot >= row.first and slot < row.first + 12 then return ("%s \194\183 slot %d"):format(row.name, slot - row.first + 1) end
	end
	return ("Slot %d"):format(slot)
end

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local Plain = ns.Plain

local Call = ns.Call

local Copy = ns.Copy
BarSets.Copy = Copy

local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

local function Finite(x) return type(x) == "number" and x == x and x > -BIG and x < BIG end
local function WholeId(x) return Finite(x) and x % 1 == 0 and x >= 1 and x <= MAX_ID end

local function InCombat() return InCombatLockdown() and true or false end

local function Trim(text)
	if type(text) ~= "string" then return "" end
	return (text:gsub("%s+$", ""))
end

-- A name cut to max bytes without leaving half a UTF-8 character at its end.
local function Cut(text, max)
	if #text <= max then return text end
	text = text:sub(1, max)
	local i = #text
	while i > 0 and text:byte(i) >= 128 and text:byte(i) < 192 do i = i - 1 end
	if i > 0 and text:byte(i) >= 192 then
		local lead = text:byte(i)
		local need = lead >= 240 and 4 or lead >= 224 and 3 or 2
		if #text - i + 1 < need then text = text:sub(1, i - 1) end
	end
	return text
end

-- A set name as typed, safe to keep (no control characters, trimmed, at most 40 bytes); nil when nothing is left.
function BarSets.CleanName(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("%c", ""):gsub("^%s+", ""):gsub("%s+$", "")
	text = Cut(text, NAME_MAX):gsub("%s+$", "")
	if text == "" then return nil end
	return text
end

-- A name as text to show: "|" doubled so it never reads as an escape code.
function BarSets.SafeName(name)
	if type(name) ~= "string" then return "" end
	return (name:gsub("|", "||"))
end

function BarSets.PlayerClass()
	local _, class = UnitClass("player")
	return Plain(class, "string") or "UNKNOWN"
end

function BarSets.ClassName(class)
	local names = rawget(_G, "LOCALIZED_CLASS_NAMES_MALE")
	local name = type(names) == "table" and names[class]
	if type(name) == "string" then return name end
	if type(class) ~= "string" or class == "" then return "" end
	return class:sub(1, 1) .. class:sub(2):lower()
end

-- Seconds since the epoch (the client's time(); 0 where there is none, as in the harness).
local function Now()
	local t = type(time) == "function" and time() or nil
	return type(t) == "number" and t or 0
end

local listeners = {}
function BarSets.OnChange(fn) listeners[#listeners + 1] = Guard(fn) end
local function Notify()
	for _, fn in ipairs(listeners) do fn() end
end
BarSets.Notify = Notify

--------------------------------------------------------------------------------
-- Storage
--------------------------------------------------------------------------------

-- SpookieUIDB.barSets = { sets = { set, ... }, undo = { [character] = set }, pending = { [character] = { [slot] =
-- { id, n, left } } } } - created on first use, repaired when a part is not a table.
function BarSets.Store()
	if type(SpookieUIDB) ~= "table" then return { sets = {}, undo = {}, pending = {} } end
	local store = SpookieUIDB.barSets
	if type(store) ~= "table" then
		store = {}
		SpookieUIDB.barSets = store
	end
	for _, part in ipairs({ "sets", "undo", "pending" }) do
		if type(store[part]) ~= "table" then store[part] = {} end
	end
	return store
end

local function ValidSet(set)
	return type(set) == "table" and type(set.name) == "string" and type(set.slots) == "table"
end

-- This character's undo set ("Before loading"), or nil.
function BarSets.Undo()
	local undo = BarSets.Store().undo[ns.CharacterKey()]
	return ValidSet(undo) and undo or nil
end

-- The saved sets of a class, by name (nil class: every set).
function BarSets.Sets(class)
	local out = {}
	for _, set in ipairs(BarSets.Store().sets) do
		if ValidSet(set) and (class == nil or set.class == class) then out[#out + 1] = set end
	end
	table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
	return out
end

-- The sets the page lists: this character's undo set first, then this class's sets by name; how many other classes
-- have; with others = true, theirs after (class, then name).
function BarSets.List(others)
	local class = BarSets.PlayerClass()
	local out = {}
	local undo = BarSets.Undo()
	if undo then out[1] = undo end
	for _, set in ipairs(BarSets.Sets(class)) do out[#out + 1] = set end
	local foreign = {}
	for _, set in ipairs(BarSets.Sets()) do
		if set.class ~= class then foreign[#foreign + 1] = set end
	end
	table.sort(foreign, function(a, b)
		if a.class ~= b.class then return tostring(a.class) < tostring(b.class) end
		return a.name:lower() < b.name:lower()
	end)
	if others then for _, set in ipairs(foreign) do out[#out + 1] = set end end
	return out, #foreign
end

function BarSets.Find(name, class)
	class = class or BarSets.PlayerClass()
	for _, set in ipairs(BarSets.Store().sets) do
		if ValidSet(set) and set.name == name and set.class == class then return set end
	end
	return nil
end

function BarSets.IsUndo(set) return set ~= nil and set == BarSets.Undo() end

-- name, or "name 2", "name 3"... - free among this class's sets.
function BarSets.UniqueName(name, class)
	name = BarSets.CleanName(name) or "Bars"
	if not BarSets.Find(name, class) then return name end
	local base = name:gsub("%s+%d+$", "")
	for i = 2, 999 do
		local candidate = Cut(base, NAME_MAX - 4) .. " " .. i
		if not BarSets.Find(candidate, class) then return candidate end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Macros
--------------------------------------------------------------------------------

local function MacroLimits()
	local consts = rawget(_G, "Constants") and Constants.MacroConsts
	local account = consts and Plain(consts.MAX_ACCOUNT_MACROS, "number") or 120
	local character = consts and Plain(consts.MAX_CHARACTER_MACROS, "number") or 30
	return account, character
end
BarSets.MacroLimits = MacroLimits

-- Every macro once: { index, name, body, icon, character }.
function BarSets.Macros()
	local out = {}
	local numAccount, numCharacter = Call(GetNumMacros)
	numAccount, numCharacter = Plain(numAccount, "number") or 0, Plain(numCharacter, "number") or 0
	local maxAccount = MacroLimits()
	local function Add(index, character)
		local name, icon, body = Call(GetMacroInfo, index)
		name, body = Plain(name, "string"), Plain(body, "string")
		if name then out[#out + 1] = { index = index, name = name, body = body or "", icon = Plain(icon, "number") or Plain(icon, "string"), character = character } end
	end
	for i = 1, numAccount do Add(i, false) end
	for i = 1, numCharacter do Add(maxAccount + i, true) end
	return out
end

-- The index of a macro by name + body (exact = true), then by body alone; nil when none matches.
function BarSets.FindMacro(name, body, macros)
	macros = macros or BarSets.Macros()
	body = Trim(body)
	for _, m in ipairs(macros) do
		if m.name == name and Trim(m.body) == body then return m.index, true end
	end
	for _, m in ipairs(macros) do
		if Trim(m.body) == body then return m.index, false end
	end
	return nil
end

local function MacroItemId(index)
	local _, link = Call(GetMacroItem, index)
	link = Plain(link, "string")
	return link and tonumber(link:match("item:(%d+)")) or nil
end

-- The macro a slot holds: its text (the macro's name) narrows the macros down, then the spell or item it casts now
-- (GetActionInfo's id, barprobe) and its icon. Several still alike: the first (they cast the same thing).
local function MacroOfSlot(slot, id, subType, macros)
	local text = Plain(Call(GetActionText, slot), "string")
	local candidates = {}
	for _, m in ipairs(macros) do
		if text == nil or m.name == text then candidates[#candidates + 1] = m end
	end
	if #candidates > 1 and id then
		local narrowed = {}
		for _, m in ipairs(candidates) do
			local spell = Plain(Call(GetMacroSpell, m.index), "number")
			if (subType == "item" and MacroItemId(m.index) == id) or (subType ~= "item" and spell == id) then narrowed[#narrowed + 1] = m end
		end
		if #narrowed > 0 then candidates = narrowed end
	end
	if #candidates > 1 then
		local texture = Call(GetActionTexture, slot)
		if not issecretvalue(texture) and texture ~= nil then
			local narrowed = {}
			for _, m in ipairs(candidates) do if m.icon == texture then narrowed[#narrowed + 1] = m end end
			if #narrowed > 0 then candidates = narrowed end
		end
	end
	-- Still several: the same body is the same macro; different bodies cannot be told apart (the player's macros are
	-- all named " ") - nil, so the slot is kept as it is rather than saved as the wrong macro.
	for i = 2, #candidates do
		if Trim(candidates[i].body) ~= Trim(candidates[1].body) then return nil, true end
	end
	return candidates[1]
end

--------------------------------------------------------------------------------
-- Reading the bars
--------------------------------------------------------------------------------

-- A smart macro's kind (its hidden "#spookie <kind>" line, Modules/Bars/SmartMacros.lua), or nil.
local function SmartKind(body)
	local sm = ns.SmartMacros
	if sm and sm.MarkOf then return sm.MarkOf(body) end
	local last
	for line in tostring(body or ""):gmatch("[^" .. string.char(10, 13) .. "]+") do if line:match("%S") then last = line end end
	local kind = last and last:match("^%s*#spookie%s+(%a+)%s*$")
	return kind and kind:lower() or nil
end

-- This character's live smart macro of a kind (SmartMacros.Scan), or nil: a load never makes one.
local function SmartIndex(kind)
	local sm = ns.SmartMacros
	if not (kind and sm and sm.Scan) then return nil end
	local ok, found = pcall(sm.Scan)
	return ok and type(found) == "table" and found[kind] or nil
end
BarSets.SmartKind = SmartKind

local Ranks -- ns.TrainingRanks, read when first needed (it loads before this file; the harness may swap it)
local function R() Ranks = ns.TrainingRanks return Ranks end

local function SpellName(id)
	if R() then return Ranks.Name(id) end
	return Plain(Call(C_Spell and C_Spell.GetSpellName, id), "string")
end

-- What a slot holds as a set entry, or nil for an empty slot. macros: BarSets.Macros() (read once per pass).
function BarSets.ReadSlot(slot, macros)
	local ok, kind, id, subType = pcall(GetActionInfo, slot)
	if not ok then return nil end
	kind, id, subType = Plain(kind, "string"), Plain(id, "number"), Plain(subType, "string")
	if not kind then return nil end
	if kind == "spell" and id then
		return { k = "spell", id = id, n = SpellName(id) }
	elseif kind == "macro" then
		local m, alike = MacroOfSlot(slot, id, subType, macros or BarSets.Macros())
		if m then return { k = "macro", n = m.name, b = m.body, i = m.icon, s = m.character and "char" or "acct" } end
		return { k = "other", t = "macro", u = alike or nil }
	elseif kind == "item" and id then
		return { k = "item", id = id }
	elseif kind == "flyout" and id then
		return { k = "flyout", id = id }
	end
	return { k = "other", t = kind, id = id }
end

-- The current bars as a set (not stored): withKeys adds the keys of every bar button.
function BarSets.Snapshot(withKeys)
	local macros = BarSets.Macros()
	local slots = {}
	for _, slot in ipairs(SLOTS) do slots[slot] = BarSets.ReadSlot(slot, macros) end
	local set = { slots = slots, keys = withKeys and true or false, class = BarSets.PlayerClass(), saved = Now() }
	if withKeys then
		set.binds = {}
		for _, command in ipairs(COMMANDS) do
			local keys = { Call(GetBindingKey, command) }
			local list = {}
			for _, key in ipairs(keys) do if Plain(key, "string") then list[#list + 1] = key end end
			if #list > 0 then set.binds[command] = list end
		end
	end
	return set
end

-- { bars = "1-5", actions, macros, binds } of a set.
function BarSets.Summary(set)
	local actions, macros, binds, used, alike = 0, 0, 0, {}, 0
	for slot, entry in pairs(set and set.slots or {}) do
		actions = actions + 1
		if type(entry) == "table" and entry.k == "macro" then macros = macros + 1 end
		if type(entry) == "table" and entry.k == "other" and entry.u then alike = alike + 1 end
		for _, range in ipairs(BARS) do
			if slot >= range.first and slot <= range.last then used[range.bar] = true end
		end
		if slot >= 13 and slot <= 24 or slot >= 73 and slot <= 120 then used[1] = true end
	end
	for _, keys in pairs(set and set.binds or {}) do binds = binds + #keys end
	local first, last
	for bar = 1, 8 do
		if used[bar] then first = first or bar last = bar end
	end
	local bars = first and (first == last and ("Bar %d"):format(first) or ("Bars %d-%d"):format(first, last)) or "No bars"
	return { bars = bars, actions = actions, macros = macros, binds = binds, alike = alike }
end

--------------------------------------------------------------------------------
-- Saving, renaming, deleting
--------------------------------------------------------------------------------

-- The bars saved as a set of this class (a set of that name is replaced). Returns the set, or nil and "name" / "full".
function BarSets.Save(name, withKeys)
	name = BarSets.CleanName(name)
	if not name or name == UNDO_NAME then return nil, "name" end
	local store = BarSets.Store()
	local set = BarSets.Snapshot(withKeys)
	set.name = name
	local old = BarSets.Find(name)
	if old then
		for i, s in ipairs(store.sets) do if s == old then store.sets[i] = set end end
	else
		if #store.sets >= MAX_SETS then return nil, "full" end
		store.sets[#store.sets + 1] = set
	end
	Notify()
	return set
end

-- The chosen set saved again from the bars, keeping its name and whether it holds keys.
function BarSets.Update(set)
	if not ValidSet(set) or BarSets.IsUndo(set) then return nil end
	local fresh = BarSets.Snapshot(set.keys)
	set.slots, set.binds, set.saved = fresh.slots, fresh.binds, fresh.saved
	Notify()
	return set
end

-- A new name (a taken one gets " 2"); returns the name it got.
function BarSets.Rename(set, newName)
	if not ValidSet(set) or BarSets.IsUndo(set) then return nil end
	newName = BarSets.CleanName(newName)
	if not newName or newName == set.name then return set.name end
	if newName == UNDO_NAME then newName = newName .. " 2" end
	if BarSets.Find(newName, set.class) then newName = BarSets.UniqueName(newName, set.class) end
	if not newName then return nil end
	set.name = newName
	Notify()
	return newName
end

function BarSets.Delete(set)
	local store = BarSets.Store()
	if set ~= nil and set == BarSets.Undo() then
		store.undo[ns.CharacterKey()] = nil
		Notify()
		return true
	end
	for i, s in ipairs(store.sets) do
		if s == set then
			table.remove(store.sets, i)
			Notify()
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Settings and keys
--------------------------------------------------------------------------------

local function DB() return ns.GetDB and ns.GetDB(MODULE_ID) or nil end

function BarSets.AccountBindings()
	return Plain(Call(GetCurrentBindingSet), "number") ~= CHARACTER_BINDINGS
end

-- "set" (With the set) or "mine" (Keep mine): "auto" follows the binding set.
function BarSets.KeybindMode(settings)
	settings = settings or DB() or {}
	local mode = settings.keybinds
	if mode == "set" or mode == "mine" then return mode end
	return BarSets.AccountBindings() and "mine" or "set"
end

function BarSets.EmptyMode(settings)
	settings = settings or DB() or {}
	return settings.emptySlots == "mine" and "mine" or "clear"
end

function BarSets.UnlearnedMode(settings)
	settings = settings or DB() or {}
	return settings.unlearned == "skip" and "skip" or "later"
end

--------------------------------------------------------------------------------
-- The plan: what a load changes
--------------------------------------------------------------------------------

-- The id of the best rank of a saved spell the character knows, or nil. exact: the saved rank itself when it is known
-- (the undo set puts back what was there).
local function ResolveSpell(entry, exact)
	if R() then
		if exact and Ranks.Known(entry.id) then return entry.id end
		local name = entry.n or Ranks.Name(entry.id)
		local best = name and Ranks.BestKnown(name)
		if best and best.id then return best.id end
		if Ranks.Known(entry.id) then return entry.id end
		return nil
	end
	local known = C_SpellBook and Call(C_SpellBook.IsSpellKnown, entry.id)
	return known and entry.id or nil
end

-- The spellbook slot of a flyout: slot, bank; nil when the book has none.
local function FlyoutBookSlot(flyoutId)
	local book = C_SpellBook
	if not book then return nil end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local flyoutType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Flyout
	local lines = Plain(Call(book.GetNumSpellBookSkillLines), "number") or 0
	for line = 1, lines do
		local info = Call(book.GetSpellBookSkillLineInfo, line)
		local offset = info and Plain(info.itemIndexOffset, "number")
		local count = info and Plain(info.numSpellBookItems, "number")
		if offset and count then
			for slot = offset + 1, offset + count do
				local item = Call(book.GetSpellBookItemInfo, slot, bank)
				if item and flyoutType and item.itemType == flyoutType and Plain(item.actionID, "number") == flyoutId then return slot, bank end
			end
		end
	end
	return nil
end

local function ItemCount(id)
	return Plain(Call(C_Item and C_Item.GetItemCount, id), "number") or 0
end

-- A short signature of a slot's content (what a load left there).
function BarSets.Sig(entry)
	if type(entry) ~= "table" then return "" end
	if entry.k == "macro" then return "macro:" .. tostring(entry.n) .. ":" .. Trim(entry.b) end
	return tostring(entry.k) .. ":" .. tostring(entry.id or entry.t)
end

-- set, opts { empty = "clear" | "mine", unlearned = "later" | "skip", exact = the saved ranks } (the page's choices
-- when left out) ->
-- { slots = { [slot] = { want, now, change, op, mark, target } }, changes, newMacros, later, blocked, bags }.
-- mark: "macro" (a macro to create, info), "later" (learned later, attention), "blocked" (cannot be placed, danger),
-- "bags" (an item not in the bags, danger). op: what the load does, in slot order.
function BarSets.Plan(set, opts)
	opts = opts or {}
	local empty = opts.empty or BarSets.EmptyMode()
	local unlearned = opts.unlearned or BarSets.UnlearnedMode()
	local ownClass = set and set.class == BarSets.PlayerClass()
	if R() then Ranks.MarkStale() end
	local macros = BarSets.Macros()
	local plan = { slots = {}, ops = {}, changes = 0, newMacros = 0, later = 0, blocked = 0, bags = 0, smartMissing = 0, pending = {} }
	local creating = {}
	for _, slot in ipairs(SLOTS) do
		local want = set and set.slots and set.slots[slot]
		if type(want) ~= "table" then want = nil end
		local now = BarSets.ReadSlot(slot, macros)
		local info = { slot = slot, want = want, now = now, change = false }
		local function Clear()
			if empty == "clear" and now and now.k ~= "other" then
				info.change, info.op = true, { kind = "clear", slot = slot }
			end
		end
		if not want then
			Clear()
		elseif want.k == "other" then
			-- kept in the set, left as it is on the bars
		elseif want.k == "spell" then
			local id = WholeId(want.id) and ResolveSpell(want, opts.exact) or nil
			if not id then
				-- Another class's spell is never learned here: it cannot be placed.
				if not ownClass then
					info.mark = "blocked"
					plan.blocked = plan.blocked + 1
				else
					info.mark = "later"
					plan.later = plan.later + 1
				end
				Clear()
				-- Waits for the slot only when the load leaves it free.
				if ownClass and unlearned == "later" and (not now or (info.op and info.op.kind == "clear")) then
					plan.pending[slot] = { id = want.id, n = want.n }
				end
			elseif not (now and now.k == "spell" and (now.id == id or now.id == want.id)) then
				-- The best rank you know; the very rank saved, already there, stays (Training's Update bars raises ranks).
				info.change, info.target, info.op = true, id, { kind = "spell", slot = slot, id = id }
			end
		elseif want.k == "macro" and SmartKind(want.b) then
			-- A smart macro (Action bars > Macros): the live one of its kind, never a copy of the body the set kept.
			local kind = SmartKind(want.b)
			if not SmartIndex(kind) then
				info.mark, info.smart = "smart", kind
				plan.smartMissing = plan.smartMissing + 1
			elseif not (now and now.k == "macro" and SmartKind(now.b) == kind) then
				info.change, info.op = true, { kind = "macro", slot = slot, entry = want, smart = kind }
			end
		elseif want.k == "macro" then
			local exists, exact = BarSets.FindMacro(want.n, want.b, macros)
			if not exists then
				local key = tostring(want.n) .. "\0" .. Trim(want.b)
				if not creating[key] then
					creating[key] = true
					plan.newMacros = plan.newMacros + 1
				end
				info.mark = "macro"
			end
			-- The same body already there is the same macro (its name too, when a macro of that name and body exists).
			local same = exists and now and now.k == "macro" and Trim(now.b) == Trim(want.b) and (now.n == want.n or not exact)
			if not same then
				info.change, info.op = true, { kind = "macro", slot = slot, entry = want }
			end
		elseif want.k == "item" then
			if not (now and now.k == "item" and now.id == want.id) then
				info.change, info.op = true, { kind = "item", slot = slot, id = want.id }
				if ItemCount(want.id) <= 0 then
					info.mark = "bags"
					plan.bags = plan.bags + 1
				end
			end
		elseif want.k == "flyout" then
			if not (now and now.k == "flyout" and now.id == want.id) then
				if FlyoutBookSlot(want.id) then
					info.change, info.op = true, { kind = "flyout", slot = slot, id = want.id }
				else
					info.mark = "blocked"
					plan.blocked = plan.blocked + 1
				end
			end
		end
		if info.change then
			plan.changes = plan.changes + 1
			plan.ops[#plan.ops + 1] = info.op
		end
		plan.slots[slot] = info
	end
	return plan
end

--------------------------------------------------------------------------------
-- Writing to the bars
--------------------------------------------------------------------------------

BarSets.stats = { placed = 0, cleared = 0, failed = 0, binds = 0, saves = 0, created = 0 } -- the self-test's counters

local function CursorKind()
	local kind = GetCursorInfo()
	return Plain(kind, "string")
end

-- Puts what is on the cursor into the slot, empties the cursor; true when the slot changed to something. Called only by
-- Write, which only BarSets.Load and BarSets.FillIn call - both reload right after any write.
local function Drop(slot)
	PlaceAction(slot) -- taint: slot write, reload follows (BarSets.Load / BarSets.FillIn)
	ClearCursor()
	return true
end

local function CreateMacroFor(entry)
	local numAccount, numCharacter = Call(GetNumMacros)
	numAccount, numCharacter = Plain(numAccount, "number") or 0, Plain(numCharacter, "number") or 0
	local maxAccount, maxCharacter = MacroLimits()
	local perCharacter
	-- Character slots first, then account slots. (Until 0.93 40 account slots stayed free for the retired settings
	-- backup's SUI-n macros - workarounds audit 2026-10-18.)
	if numCharacter < maxCharacter then perCharacter = true elseif numAccount < maxAccount then perCharacter = false else return nil end
	local name = type(entry.n) == "string" and entry.n or " "
	local icon = entry.i or 134400
	-- Only BarSets.Load calls this, inside the Load click: the reload follows (any macro made makes the load reload).
	local index = Call(CreateMacro, name, icon, entry.b or "", perCharacter) -- taint: macro write, reload follows (BarSets.Load)
	index = Plain(index, "number")
	if index then BarSets.stats.created = BarSets.stats.created + 1 end
	return index
end

-- One slot's write. Returns true when done (placed or cleared). Only BarSets.Load and BarSets.FillIn call it, inside the
-- player's click, and both reload right after (rulebook "Action slots: written from addon code only with a reload
-- right after").
local function Write(op)
	ClearCursor()
	if op.kind == "clear" then
		PickupAction(op.slot) -- taint: slot write, reload follows (BarSets.Load)
		ClearCursor()
		BarSets.stats.cleared = BarSets.stats.cleared + 1
		return true
	end
	local tb = ns.TrainingBars
	if op.kind == "spell" then
		local ok
		if tb and tb.Place then
			ok = tb.Place(op.slot, op.id)
		else
			-- taint: cursor (inside the load's click; the reload right after clears it)
			Call(C_Spell and C_Spell.PickupSpell, op.id)
			ok = CursorKind() == "spell" and Drop(op.slot)
		end
		if ok then BarSets.stats.placed = BarSets.stats.placed + 1 end
		return ok and true or false
	elseif op.kind == "macro" then
		-- read now: a macro made a moment ago moves the others
		local index
		if op.smart then index = SmartIndex(op.smart) else index = BarSets.FindMacro(op.entry.n, op.entry.b) end
		if not index then return false end
		Call(PickupMacro, index) -- taint: cursor (inside the load's click; the reload right after clears it)
	elseif op.kind == "item" then
		Call(C_Item and C_Item.PickupItem, op.id) -- taint: cursor (inside the load's click; the reload right after clears it)
	elseif op.kind == "flyout" then
		local bookSlot, bank = FlyoutBookSlot(op.id)
		-- taint: cursor (inside the load's click; the reload right after clears it)
		if bookSlot then Call(C_SpellBook.PickupSpellBookItem, bookSlot, bank) end
	end
	if not CursorKind() then ClearCursor() return false end
	Drop(op.slot)
	BarSets.stats.placed = BarSets.stats.placed + 1
	return true
end

-- The keys of a set on the bar buttons: SetBinding per command that differs, one SaveBindings. Returns the count.
function BarSets.ApplyKeys(set)
	if InCombat() or type(set) ~= "table" or not set.keys or type(set.binds) ~= "table" then return 0 end
	local changed = 0
	for _, command in ipairs(COMMANDS) do
		local wanted = type(set.binds[command]) == "table" and set.binds[command] or {}
		local current = { Call(GetBindingKey, command) }
		local want, have = {}, {}
		for _, key in ipairs(wanted) do if type(key) == "string" then want[key] = true end end
		for _, key in ipairs(current) do if Plain(key, "string") then have[key] = true end end
		for key in pairs(have) do
			if not want[key] then
				Call(SetBinding, key)
				changed = changed + 1
			end
		end
		for key in pairs(want) do
			if not have[key] then
				Call(SetBinding, key, command)
				changed = changed + 1
			end
		end
	end
	BarSets.stats.binds = BarSets.stats.binds + changed
	if changed > 0 then
		Call(SaveBindings, Call(GetCurrentBindingSet))
		BarSets.stats.saves = BarSets.stats.saves + 1
		if ns.Package and ns.Package.KeysChanged then ns.Package.KeysChanged() end -- the UI package reads the keys again
	end
	return changed
end

--------------------------------------------------------------------------------
-- Loading
--------------------------------------------------------------------------------

-- Writing an action slot from addon code taints Blizzard's bars until a reload (rulebook "Action slots: written from
-- addon code only with a reload right after"; Modules/Training/Bars.lua): every write runs inside the player's click
-- and the interface reloads right after it. The harness and the self-test swap BarSets.Reload.
function BarSets.Reload()
	BarSets.reloads = (BarSets.reloads or 0) + 1
	-- the game blocks an addon's ReloadUI (2026-11-06 BugSack, Training's Update bars): the secure /reload button
	if ns.Setup and ns.Setup.AskReload then ns.Setup.AskReload("Bars loaded. Reload to finish.") else ReloadUI() end
end

-- Why Load cannot run now: "combat", "cursor", nil.
function BarSets.Blocked()
	if InCombat() then return "combat" end
	if GetCursorInfo() then return "cursor" end
	return nil
end

BarSets.REASONS = {
	combat = "Loading waits until combat ends",
	cursor = "Put down what the cursor holds first",
}

-- What the last load did, kept over its reload: the chat line after the login says it.
local function Remember(info)
	BarSets.Store().lastLoad = info
	BarSets.lastLoad = info
end

-- After the reload a load asked for: one chat line, once.
function BarSets.Report()
	local store = BarSets.Store()
	local info = store.lastLoad
	store.lastLoad = nil
	if type(info) ~= "table" or info.who ~= ns.CharacterKey() or (Now() - (tonumber(info.at) or 0)) > 300 then return end
	local parts = { ("%d slot%s"):format(info.placed or 0, info.placed == 1 and "" or "s") }
	if (info.made or 0) > 0 then parts[#parts + 1] = ("%d macro%s made"):format(info.made, info.made == 1 and "" or "s") end
	if (info.binds or 0) > 0 then parts[#parts + 1] = "keys set" end
	if (info.failed or 0) > 0 then parts[#parts + 1] = ("%d could not be placed"):format(info.failed) end
	if (info.waiting or 0) > 0 then parts[#parts + 1] = ("%d spell%s wait%s until learned"):format(info.waiting, info.waiting == 1 and "" or "s", info.waiting == 1 and "s" or "") end
	ns.Print(("bar set %s loaded: %s. %s holds your bars from before."):format(BarSets.SafeName(tostring(info.name)), table.concat(parts, ", "), UNDO_NAME))
end

-- The writes of a load, nothing else: the plan, its missing macros made, every slot that changes written, the cursor
-- emptied. Returns the plan, placed, failed, macros made. No undo copy, no keys, no reload of its own: only BarSets.Load
-- and ns.Package.ApplyAndReload (Package.lua) call it, inside the player's click, and both reload right after any write
-- (reload follows).
function BarSets.WriteSet(target, opts)
	local plan = BarSets.Plan(target, opts)
	-- New macros first: an index is read again for each slot (making one moves the others).
	local made, madeCount = {}, 0
	for _, info in pairs(plan.slots) do
		local want = info.want
		if info.op and info.op.kind == "macro" and not info.op.smart and not BarSets.FindMacro(want.n, want.b) then
			local key = tostring(want.n) .. "\0" .. Trim(want.b)
			if not made[key] then
				made[key] = true
				if CreateMacroFor(want) then madeCount = madeCount + 1 else info.mark = "full" end
			end
		end
	end
	-- Every slot inside the click.
	local placed, failed = 0, 0
	for _, op in ipairs(plan.ops) do
		if Write(op) then placed = placed + 1 else failed = failed + 1 end
	end
	ClearCursor()
	return plan, placed, failed, madeCount
end

-- Loads a set onto the bars - only from a click (the page's Load button), only out of combat. First the
-- bars are saved as this character's "Before loading"; then every slot of the plan is written inside the click, the keys
-- set when the choice says so, and the interface reloads when anything was written. Returns the plan, or nil and a
-- reason (BarSets.REASONS).
function BarSets.Load(set, opts)
	if not ValidSet(set) then return nil, "unknown" end
	local why = BarSets.Blocked()
	if why then return nil, why end
	opts = opts or {}
	if opts.exact == nil and BarSets.IsUndo(set) then
		-- The undo set puts back the very ranks that were there (a lower rank kept on purpose included).
		local copy = {}
		for k, v in pairs(opts) do copy[k] = v end
		copy.exact = true
		opts = copy
	end
	local target = Copy(set) -- the undo set may be the one loaded: read before it is replaced
	-- The undo set: the bars as they are now, keys included.
	local undo = BarSets.Snapshot(true)
	undo.name = UNDO_NAME
	BarSets.Store().undo[ns.CharacterKey()] = undo
	local plan, placed, failed, madeCount = BarSets.WriteSet(target, opts)
	-- Waiting spells: this load's replace the earlier ones; each remembers what the load left in its slot.
	local pending = BarSets.Pending()
	wipe(pending)
	local macros = BarSets.Macros()
	local waiting = 0
	for slot, entry in pairs(plan.pending) do
		entry.left = BarSets.Sig(BarSets.ReadSlot(slot, macros))
		pending[slot] = entry
		waiting = waiting + 1
	end
	local keys = target.keys and (opts.keybinds or BarSets.KeybindMode()) == "set" or false
	local binds = keys and BarSets.ApplyKeys(target) or 0
	plan.placed, plan.failed, plan.made, plan.binds = placed, failed, madeCount, binds
	Remember({ name = target.name, placed = placed, failed = failed, made = madeCount, binds = binds, waiting = waiting, at = Now(), who = ns.CharacterKey() })
	BarSets.UpdateWatch()
	Notify()
	-- A slot or a key written: the reload that clears the taint (the SavedVariables, the undo set among them, are
	-- written by it too).
	if placed + failed > 0 or binds > 0 or madeCount > 0 then
		plan.reloaded = true
		BarSets.Reload()
	else
		BarSets.Store().lastLoad = nil
	end
	return plan
end

--------------------------------------------------------------------------------
-- Spells learned later
--------------------------------------------------------------------------------

function BarSets.Pending()
	local store = BarSets.Store()
	local key = ns.CharacterKey()
	if type(store.pending[key]) ~= "table" then store.pending[key] = {} end
	return store.pending[key]
end

local active = false -- the page's On: fills in spells learned later
local watch = CreateFrame("Frame")
local told = {} -- spell id -> true: its chat line was said this session

-- A slot a waiting spell holds (Training's free-slot placer leaves it alone).
function BarSets.Reserved(slot)
	if not active then return false end
	local entry = BarSets.Pending()[slot]
	return entry ~= nil
end

function BarSets.Watching() return watch:IsEventRegistered("LEARNED_SPELL_IN_SKILL_LINE") and true or false end

function BarSets.UpdateWatch()
	watch:UnregisterAllEvents()
	if active and next(BarSets.Pending()) then
		watch:RegisterEvent("LEARNED_SPELL_IN_SKILL_LINE")
		watch:RegisterEvent("PLAYER_REGEN_ENABLED")
	end
end

local function MarkTraining(slot, id)
	local tb = ns.TrainingBars
	local tdb = ns.GetDB and ns.GetDB("training")
	if not (tb and tb.Active and tb.Active() and tdb and tdb.marks ~= false) then return end
	tb.Marks()[slot] = id
	tb.DrawMarks({ slot })
end

-- The waiting spells the character knows now whose slot is still free (empty, or what the load left there):
-- { { slot, id, name } }. A slot the player filled with something else lets its spell go.
function BarSets.Ready()
	local out = {}
	local pending = BarSets.Pending()
	if not next(pending) then return out end
	if R() then Ranks.MarkStale() end
	local macros = BarSets.Macros()
	for slot, entry in pairs(pending) do
		if type(entry) ~= "table" or not IS_SLOT[slot] then
			pending[slot] = nil
		else
			local id = WholeId(entry.id) and ResolveSpell(entry) or nil
			if id then
				local now = BarSets.ReadSlot(slot, macros)
				if now == nil or BarSets.Sig(now) == entry.left then
					out[#out + 1] = { slot = slot, id = id, name = entry.n or SpellName(id) or "?" }
				else
					pending[slot] = nil -- the player put something else there
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.slot < b.slot end)
	return out
end

-- A learn (or the end of the fight it came in): the spells now ready are told once in the chat; the page's band offers
-- Fill in. Nothing is written here - a slot is written only by a click, with the reload after it.
function BarSets.CheckLearned()
	if not active or InCombat() then return 0 end
	local ready = BarSets.Ready()
	local names = {}
	for _, spell in ipairs(ready) do
		if not told[spell.id] then
			told[spell.id] = true
			names[#names + 1] = spell.name
		end
	end
	if #names > 0 then
		ns.Print(("learned %s: Bars & bags > Bar sets puts %s in %s slot (Fill in)."):format(table.concat(names, ", "),
			#names == 1 and "it" or "them", #names == 1 and "its" or "their"))
	end
	BarSets.UpdateWatch()
	Notify()
	return #ready
end

-- Fill in (a click on the page's band): every ready spell into its slot, Training's new-action mark on each, then the
-- reload. Returns the slots filled.
function BarSets.FillIn()
	if not active or InCombat() or GetCursorInfo() then return 0 end
	local ready = BarSets.Ready()
	if #ready == 0 then BarSets.UpdateWatch() return 0 end
	local pending = BarSets.Pending()
	local filled, writes = 0, 0
	for _, spell in ipairs(ready) do
		writes = writes + 1
		if Write({ kind = "spell", slot = spell.slot, id = spell.id }) then
			pending[spell.slot] = nil
			filled = filled + 1
			MarkTraining(spell.slot, spell.id)
		end
	end
	ClearCursor()
	BarSets.UpdateWatch()
	Notify()
	if writes > 0 then BarSets.Reload() end
	return filled
end

-- The spellbook catches up a moment after the learn (SPELLS_CHANGED); combat waits for PLAYER_REGEN_ENABLED.
local CheckSoon = ns.Debounce(0.5, Guard(function() BarSets.CheckLearned() end))
watch:SetScript("OnEvent", function() CheckSoon() end)

--------------------------------------------------------------------------------
-- The string
--------------------------------------------------------------------------------

-- A set as a string to copy; nil and "client" when this client cannot.
function BarSets.Encode(set)
	if not ValidSet(set) then return nil, "unknown" end
	local data = { v = FORMAT, ver = ns.VERSION, set = { name = set.name, class = set.class, saved = set.saved, keys = set.keys and true or false,
		slots = set.slots, binds = set.keys and set.binds or nil } }
	return ns.SettingsText.Encode(PREFIX, data)
end

BarSets.ERRORS = {
	long = { "Too long to be a bar set.", "danger" },
	foreign = { "This is not a SpookieUI bar set.", "danger" },
	profile = { "This is a profile: import it on the Profiles page.", "attention" },
	bis = { "This is a BiS list: import it on the For me page.", "attention" },
	other = { "This is another SpookieUI string, not a bar set.", "attention" },
	format = { "Made by a newer SpookieUI - update to import it.", "danger" },
	client = { "This client cannot read bar set strings.", "danger" },
	full = { "There are 100 bar sets already: delete one first.", "danger" },
}

local function CleanText(text, max)
	if type(text) ~= "string" or #text > max then return nil end
	return text
end

-- A binding key as GetBindingKey writes it: printable characters only (letters, digits, punctuation - "SHIFT-[",
-- "CTRL-;", "`", "ALT-=", "NUMPADPLUS", "BUTTON4", "MOUSEWHEELUP"), at most 32 bytes; never a space, a control
-- character or "|" (an escape code).
function BarSets.ValidKey(key)
	return type(key) == "string" and #key >= 1 and #key <= 32 and key:match("^[%w%p]+$") ~= nil and not key:find("|", 1, true)
end

-- One slot entry from a string, checked; nil when it cannot be used.
local function CleanEntry(entry)
	if type(entry) ~= "table" or CountTo(entry, 6) > 6 then return nil end
	local k = entry.k
	if k == "spell" then
		if not WholeId(entry.id) then return nil end
		local n = entry.n
		if n ~= nil and not CleanText(n, 100) then return nil end
		return { k = "spell", id = entry.id, n = n and (n:gsub("%c", "")) or nil }
	elseif k == "macro" then
		local n, b = entry.n, entry.b
		if type(n) ~= "string" or #n > MAX_MACRO_NAME or type(b) ~= "string" or #b > MAX_BODY then return nil end
		n = n:gsub("%c", "")
		b = b:gsub("[%z\1-\9\11-\31\127]", "") -- control characters out; a body keeps its line breaks
		local icon = entry.i
		if icon ~= nil and not (WholeId(icon) or (type(icon) == "string" and #icon <= 200 and not icon:find("[%c|]"))) then icon = nil end
		local s = entry.s == "acct" and "acct" or "char"
		return { k = "macro", n = n, b = b, i = icon, s = s }
	elseif k == "item" then
		if not WholeId(entry.id) then return nil end
		return { k = "item", id = entry.id }
	elseif k == "flyout" then
		if not WholeId(entry.id) then return nil end
		return { k = "flyout", id = entry.id }
	elseif k == "other" then
		local t = entry.t
		if t ~= nil and not (type(t) == "string" and #t <= 32 and t:match("^[%w_]+$")) then return nil end
		local id = entry.id
		if id ~= nil and not Finite(id) then id = nil end
		return { k = "other", t = t, id = id }
	end
	return nil
end

-- One slot entry from someone else's data (a bar set string, a UI package), checked; nil when it cannot be used.
BarSets.CleanEntry = CleanEntry

-- A pasted string to { name, class, saved, keys, slots, binds, ver, invalid, macros, newer } - or nil and an error key
-- (BarSets.ERRORS; "empty" for nothing at all). Never changes anything.
-- A profile or a BiS list string is told apart, a later "!SUI-BARS2!" is "format", any other "!SUI-..." string "other"
-- (SettingsText.Decode).
local CAPS = { text = MAX_TEXT, raw = MAX_RAW, inflated = MAX_INFLATED, kinds = { PROF = "profile", BIS = "bis" }, other = "other" }
function BarSets.Decode(text)
	local data, err = ns.SettingsText.Decode(text, PREFIX, CAPS)
	if not data then return nil, err end
	if CountTo(data, 4) > 4 then return nil, "foreign" end
	if not Finite(data.v) or data.v % 1 ~= 0 or data.v < 1 then return nil, "foreign" end
	if data.v > FORMAT then return nil, "format" end
	if type(data.ver) ~= "string" or #data.ver > 16 or not data.ver:match("^%d+%.%d+%.%d+$") then return nil, "foreign" end
	local s = data.set
	if type(s) ~= "table" or CountTo(s, 8) > 8 then return nil, "foreign" end
	if s.name ~= nil and (type(s.name) ~= "string" or #s.name > 200) then return nil, "foreign" end
	if type(s.class) ~= "string" or #s.class > 16 or not s.class:match("^%u+$") then return nil, "foreign" end
	if s.saved ~= nil and not (Finite(s.saved) and s.saved >= 0) then return nil, "foreign" end
	if s.keys ~= nil and type(s.keys) ~= "boolean" then return nil, "foreign" end
	if type(s.slots) ~= "table" or CountTo(s.slots, #SLOTS) > #SLOTS then return nil, "foreign" end
	if s.binds ~= nil and (type(s.binds) ~= "table" or CountTo(s.binds, #COMMANDS) > #COMMANDS) then return nil, "foreign" end
	local out = { name = BarSets.CleanName(s.name) or "Imported", class = s.class, saved = s.saved and math.floor(s.saved) or nil,
		keys = s.keys == true, slots = {}, ver = data.ver, invalid = 0, macros = 0, scripts = 0, actions = 0 }
	for slot, entry in pairs(s.slots) do
		local clean = type(slot) == "number" and IS_SLOT[slot] and CleanEntry(entry) or nil
		if clean then
			out.slots[slot] = clean
			out.actions = out.actions + 1
			if clean.k == "macro" then
				out.macros = out.macros + 1
				-- Lines that run code when the macro is pressed: named in the import note.
				local lower = clean.b:lower()
				if lower:find("^%s*/run%f[%A]") or lower:find("%c%s*/run%f[%A]") or lower:find("^%s*/script%f[%A]") or lower:find("%c%s*/script%f[%A]")
					or lower:find("^%s*/console%f[%A]") or lower:find("%c%s*/console%f[%A]") then out.scripts = out.scripts + 1 end
			end
		else
			out.invalid = out.invalid + 1
		end
	end
	if out.keys and s.binds then
		out.binds = {}
		for command, keys in pairs(s.binds) do
			local list = {}
			if type(command) == "string" and IS_COMMAND[command] and type(keys) == "table" and CountTo(keys, 4) <= 4 then
				for i = 1, 4 do
					local key = keys[i]
					if BarSets.ValidKey(key) then list[#list + 1] = key end
				end
			end
			if #list > 0 then out.binds[command] = list else out.invalid = out.invalid + 1 end
		end
	else
		out.keys = false
	end
	local a, b, c = out.ver:match("^(%d+)%.(%d+)%.(%d+)$")
	local x, y, z = tostring(ns.VERSION):match("^(%d+)%.(%d+)%.(%d+)$")
	if a and x then
		a, b, c, x, y, z = tonumber(a), tonumber(b), tonumber(c), tonumber(x), tonumber(y), tonumber(z)
		out.newer = a > x or (a == x and (b > y or (b == y and c > z)))
	end
	return out
end

-- A decoded string as a new set (never overwrites: a taken name gets " 2"). Returns the set.
function BarSets.Import(result, name)
	if type(result) ~= "table" or type(result.slots) ~= "table" then return nil, "foreign" end
	local store = BarSets.Store()
	if #store.sets >= MAX_SETS then return nil, "full" end
	local wanted = BarSets.CleanName(name) or result.name or "Imported"
	if wanted == UNDO_NAME then wanted = wanted .. " 2" end
	local unique = BarSets.UniqueName(wanted, result.class)
	if not unique then return nil, "full" end
	local set = { name = unique, class = result.class, saved = result.saved or Now(), keys = result.keys and true or false,
		slots = Copy(result.slots), binds = result.keys and Copy(result.binds) or nil }
	store.sets[#store.sets + 1] = set
	Notify()
	return set
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local reported = false
local function Refresh(settings)
	active = settings and settings.enabled and true or false
	if not reported then
		-- The first call is the login (OnEnable): what a load did before its reload, and spells learned meanwhile.
		reported = true
		C_Timer.After(2, Guard(function()
			BarSets.Report()
			BarSets.CheckLearned()
		end))
	end
	BarSets.UpdateWatch()
	-- Training's free-slot placer leaves a slot a waiting spell holds alone.
	if ns.TrainingBars then ns.TrainingBars.Reserved = BarSets.Reserved end
	Notify()
end

function BarSets.Active() return active end

ns.RegisterModule(MODULE_ID, {
	group = "Action bars",
	title = "Bar sets",
	-- Keybinds "auto": Keep mine while the binding set is account-wide, With the set when it is per character.
	defaults = { enabled = true, keybinds = "auto", emptySlots = "clear", unlearned = "later" },
	-- The neutral setup changes no bar by itself: nothing fills in later, keys stay, empty slots in a set leave yours.
	neutral = { enabled = false, keybinds = "mine", emptySlots = "mine" },
	OnEnable = Refresh,
	Refresh = Refresh,
})
