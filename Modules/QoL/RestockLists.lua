-- Merchant > Restock: restock lists (0.98.0; docs/mockups/restocklists/restock-lists-spec.md). The user, 2026-10-21: a
-- button at the top of the vendor's window opens a window with the list's items and how many (no vendor, no price),
-- each removable; named lists to "load" with a dropdown - a shopping list for PvE - that restock then buys; export and
-- import of a list.
-- 0.98.3, restock v2 (docs/specs/2026-10-21-restock-v2.md): everything restock buys is a row of the active list. Besides
-- the fixed rows (an item the player added) a list holds SMART ROWS - Ammo, Drink for my level, Food for my level,
-- Reagents for my spells - that pick their item now (RestockLevel.lua resolves them) and buy to the rule's count or one
-- the player typed. The window is a window of its own (a panel beside Blizzard's, UI/PanelSlots.lua; Esc closes it),
-- opened from the vendor window's button, the Merchant page and /restock, with or without a vendor.
--
-- Data, per character in the merchant module (records, Core.lua ns.RECORDS; never part of a profile):
--   restockLists[char] = the ACTIVE list's fixed items, itemID -> count: the key every reader already used
--     (RestockLevel.Targets / Entries, AmmoUpgrade, the Alt-click box), so the active list is what restock buys from;
--   restockSets[char] = { active = name, lists = { [name] = { [itemID] = count } }, smart = { [name] = smart rows } }:
--     the other lists' fixed items by name, and every list's smart rows by name: { ammo = true | n, drink, food,
--     reagents, reagentItems = { [itemID] = n } } (true: the rule's count; a missing key: not on the list).
--     Missing, the one list there is is "Default" (the single list of before 0.98.0 IS Default, nothing moves).
--   A list without smart rows of its own (every list of before 0.98.3) reads them DERIVED: from the Restock by level
--     switches as they were at the update (restockOldRules, Merchant.lua's split restockRulesInList) and 0.97.0's
--     kept targets (restockTargets), else the class's smart rows. A look writes nothing; a change writes the list's own.
-- A switch keeps the active list under its name and refills the live table from the chosen one in place. Names are
-- trimmed, without "|" or control characters, at most NAME_MAX bytes; New and Rename refuse a taken name (any case),
-- an import takes "Name 2". A character always has one list (Delete refuses the last).
-- Nothing here buys: a switch, an import or a removal tells Merchant.lua (L.OnChange), which plans the drawer again at
-- an open vendor (OpenRestock) - it waits for Buy as ever (docs/specs/2026-10-21-restock-drawer-decisions.md).
--
-- The string: "!SUI-RESTOCK1!" .. Base64(compressed(CBOR({ v = 2, n = name, l = { { itemID, count }, ... }, s = { ammo =
-- true | n, ... } }))) through SettingsText.Encode / Decode, the profile string's chain; v 1 (0.98.0, no s) still reads.
-- A pasted string is someone else's data: capped before it is decoded (SettingsText's text / inflated caps), every
-- field's type and size checked after.
--
-- The window (Blizzard's look, docs/DESIGN.md 1: the restock drawer's metal and stone, RestockDrawer.Skin; the list in
-- InsetFrameTemplate; UIPanelButtonTemplate, InputBoxTemplate), 320 x 444 - the vendor window's height, so the two line
-- up side by side. While it stands right beside the open vendor window, the drawer and the Add to restock panel stand on
-- its right edge (L.Dock, RestockDrawer.Beside). The list dropdown is drawn with WowStyle1's art and opens
-- ns.DropdownMenu (Blizzard's menu system crashes this client: UI/ContextMenu.lua). The window and its toggle button on
-- the MerchantFrame are built on first use (off = free); Delete asks through ns.Confirm over the window.
-- 0.98.7 (the user, 2026-10-21; docs/mockups/additem/add-item-spec.md): New / Rename / Delete and Export / Import moved
-- under a grey gear right of the dropdown (Blizzard_DamageMeter's settings art, our blizzard-look menu); in their row
-- Add item, a button that grows into a search field (SearchBoxTemplate) with suggestions under it - the bags and the
-- bank view's copy first, then what vendors showed, then what the restock rules know for the class and level, then
-- anything else the item cache names (L.Find); a pick puts one stack on the active list (L.Add) and takes the keyboard
-- to its count.
-- Facts (references/wow-ui-source-forever, Mainline): MerchantFrame 336 x 444, UIPanelWindows area "left",
-- ButtonFrameTemplate's portrait 62 x 62 at (-5, 7), the title band 0 .. -21, FilterDropdown TOPRIGHT (-11, -30) 152
-- wide, the item inset from -60 (Blizzard_UIPanels_Game/Mainline/MerchantFrame.xml, MerchantFrame.lua:22;
-- Blizzard_UIParentPanelManager/Mainline/UIPanelWindows.lua; Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml);
-- WowStyle1DropdownTemplate's atlases (Blizzard_Menu/Mainline/MenuTemplates.xml, .lua).

local _, ns = ...

local Guard = ns.Guard("restock lists")
local Plain = ns.Plain

local L = {}
ns.RestockLists = L

local DEFAULT = "Default"
local NAME_MAX, MAX_LISTS, MAX_ITEMS, MAX_COUNT = 32, 20, 200, 99999
local ID_MAX = 2147483647
L.DEFAULT, L.NAME_MAX, L.MAX_LISTS, L.MAX_ITEMS, L.MAX_COUNT = DEFAULT, NAME_MAX, MAX_LISTS, MAX_ITEMS, MAX_COUNT

-- The smart rows, in the order the window shows them (the drawer's priority: ammo, drink, food, reagents).
local SMART = { "ammo", "drink", "food", "reagents" }
local IS_SMART = { ammo = true, drink = true, food = true, reagents = true }
-- food: a hunter's is for the pet, and says so (2026-11-07)
local SMART_TITLE = setmetatable({ ammo = "Ammo", drink = "Drink for my level", reagents = "Reagents for my spells" }, {
	__index = function(_, key)
		if key == "food" then return select(2, UnitClass("player")) == "HUNTER" and "Food for my pet" or "Food for my level" end
	end })
L.SMART, L.SMART_TITLE = SMART, SMART_TITLE

--------------------------------------------------------------------------------
-- The lists
--------------------------------------------------------------------------------

local function DB() return ns.GetDB and ns.GetDB("merchant") end

local function Class()
	local _, class = UnitClass("player")
	return Plain(class, "string")
end

-- This character's table of a per-character field, read only (nil when there is none: a look lays no empty record).
local function Mine(db, field)
	local all = db and db[field]
	local mine = type(all) == "table" and all[ns.CharacterKey()]
	return type(mine) == "table" and mine or nil
end

-- The active list's live table (create: made when missing, for a write).
local function Live(create)
	local db = DB()
	if not db then return {} end
	if create then return ns.PerCharacter(db, "restockLists") end
	return Mine(db, "restockLists") or {}
end

-- { active, lists, smart } (create: made and filled in when missing); nil without the settings.
local function State(create)
	local db = DB()
	if not db then return nil end
	if not create then return Mine(db, "restockSets") end
	local s = ns.PerCharacter(db, "restockSets")
	if type(s.active) ~= "string" or s.active == "" then s.active = DEFAULT end
	if type(s.lists) ~= "table" then s.lists = {} end
	if type(s.smart) ~= "table" then s.smart = {} end
	return s
end

-- A whole number 1 .. most: never NaN, infinity or a fraction.
local function Whole(x, most)
	return type(x) == "number" and x == x and x >= 1 and x <= most and x % 1 == 0
end

-- An entry worth keeping: an item ID and a count above 0.
local function Entry(id, count)
	return type(id) == "number" and id == id and id >= 1 and id % 1 == 0 and type(count) == "number" and count == count and count > 0
end

-- A list's entries worth keeping, in a new table (a broken one left behind: a switch never carries it on).
local function CopyEntries(list)
	local out = {}
	for id, count in pairs(type(list) == "table" and list or {}) do
		if Entry(id, count) then out[id] = count end
	end
	return out
end

local listeners = {}
-- fn(kind) after every change: "switch" (another list is active: New, a pick, Delete of the active one, Import),
-- "raise" (a count raised or a smart row added on the active list), "items" (a count lowered, a removal), "rename",
-- "delete". Merchant.lua follows them.
function L.OnChange(fn) listeners[#listeners + 1] = fn end

local Changed -- below the window (it redraws it too)

function L.Active()
	local s = State(false)
	return s and type(s.active) == "string" and s.active ~= "" and s.active or DEFAULT
end

-- Every list's name, the active one included, in alphabetical order.
function L.Names()
	local active = L.Active()
	local names, seen = { active }, { [active] = true }
	local s = State(false)
	for name, list in pairs(s and type(s.lists) == "table" and s.lists or {}) do
		if type(name) == "string" and name ~= "" and type(list) == "table" and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	table.sort(names, function(a, b)
		local la, lb = a:lower(), b:lower()
		if la ~= lb then return la < lb end
		return a < b
	end)
	return names
end

function L.Has(name)
	if type(name) ~= "string" then return false end
	for _, n in ipairs(L.Names()) do if n == name then return true end end
	return false
end

-- A name is taken by any list but `except`, whatever its case.
function L.Taken(name, except)
	if type(name) ~= "string" then return false end
	local lower = name:lower()
	for _, n in ipairs(L.Names()) do
		if n ~= except and n:lower() == lower then return true end
	end
	return false
end

-- A list's fixed items, read only (the active one: the live table).
function L.Items(name)
	name = name or L.Active()
	if name == L.Active() then return Live(false) end
	local s = State(false)
	local list = s and type(s.lists) == "table" and s.lists[name]
	return type(list) == "table" and list or {}
end

-- A list's fixed items (the smart rows: L.SmartCount).
function L.Count(name)
	local n = 0
	for id, count in pairs(L.Items(name)) do
		if Entry(id, count) then n = n + 1 end
	end
	return n
end

--------------------------------------------------------------------------------
-- Smart rows (0.98.3)
--------------------------------------------------------------------------------

-- Whether a smart row fits a class: Ammo hunters, Drink the classes with mana (hunters too), Food everyone, Reagents
-- the classes with reagent spells (Data/Restock.lua through RestockLevel).
function L.Fits(key, class)
	class = class or Class()
	local RL = ns.RestockLevel
	if key == "ammo" then return class == "HUNTER" end
	if key == "drink" then return RL ~= nil and RL.Drinks(class) end
	if key == "food" then return true end
	if key == "reagents" then return RL ~= nil and RL.HasReagents(class) end
	return false
end

local function SmartValue(value) return value == true or Whole(value, MAX_COUNT) end

-- A clean copy of smart rows (class: only the rows that fit it).
local function CopySmart(t, class)
	local out = {}
	if type(t) ~= "table" then return out end
	for _, key in ipairs(SMART) do
		if SmartValue(t[key]) and (class == nil or L.Fits(key, class)) then out[key] = t[key] end
	end
	if out.reagents ~= nil and type(t.reagentItems) == "table" then
		for id, n in pairs(t.reagentItems) do
			if Whole(id, ID_MAX) and Whole(n, MAX_COUNT) then
				out.reagentItems = out.reagentItems or {}
				out.reagentItems[id] = n
			end
		end
	end
	return out
end

-- Every smart row that fits the class, at the rule's count: what a new list starts with. Never Food: from 0.99.63 a
-- hunter's list started with it for the pet (the user, 2026-11-07), until the user, 2026-11-14: "...". Any class can still add the Food row by hand (L.Fits).
function L.ClassRows(class)
	class = class or Class()
	local out = {}
	for _, key in ipairs(SMART) do
		if L.Fits(key, class) and key ~= "food" then out[key] = true end
	end
	return out
end

-- The smart rows of a list that has none of its own: the Restock by level switches as they were at the update (a
-- value left out meant on: the setup's default), each where it fits; else the class's. 0.97.0's kept targets are the
-- rows' counts (ammo / food / drink by kind, a reagent by its item).
local function Derived(class)
	class = class or Class()
	local db = DB()
	local old = db and db.restockOldRules
	local out
	if type(old) == "table" then
		local food = old.food
		-- Food only where 0.97.0's rules named it outright (left out no longer means on for food: 2026-11-14, above).
		local on = { ammo = old.ammo ~= false, reagents = old.reagents ~= false,
			food = food == "both" or food == "food", drink = food == nil or food == "both" or food == "drink" }
		out = {}
		for _, key in ipairs(SMART) do if on[key] and L.Fits(key, class) then out[key] = true end end
	else
		out = L.ClassRows(class)
	end
	local targets = ns.RestockLevel and ns.RestockLevel.KeepTargets() or {}
	for key, n in pairs(targets) do
		if Whole(n, MAX_COUNT) then
			if (key == "ammo" or key == "food" or key == "drink") and out[key] then
				out[key] = n
			elseif Whole(key, ID_MAX) and out.reagents then
				out.reagentItems = out.reagentItems or {}
				out.reagentItems[key] = n
			end
		end
	end
	return out
end

local function Stored(name)
	local s = State(false)
	local smart = s and type(s.smart) == "table" and s.smart[name]
	return type(smart) == "table" and smart or nil
end

-- A list's smart rows, read only (its own, else derived). name: the active list when left out.
function L.Smart(name)
	return Stored(name or L.Active()) or Derived()
end
-- Whether the list has smart rows of its own (written), for the harness.
function L.OwnSmart(name) return Stored(name or L.Active()) ~= nil end

-- The list's own smart rows, written from the derived ones the first time (a change).
local function SmartFor(name)
	local s = State(true)
	if not s then return nil end
	local t = s.smart[name]
	if type(t) ~= "table" then
		t = CopySmart(Derived())
		s.smart[name] = t
	end
	return t
end

function L.SmartCount(name)
	local smart, n = L.Smart(name), 0
	for _, key in ipairs(SMART) do if smart[key] ~= nil then n = n + 1 end end
	return n
end

-- Rows of a list: its smart rows and its items (the menu, the status line).
function L.RowCount(name) return L.SmartCount(name) + L.Count(name) end

-- A smart row on the active list (or `name`): true (the rule's count), a count 1 .. MAX_COUNT, or nil (taken off; the
-- reagents' own counts go with it). False for anything else.
function L.SetSmart(key, value, name)
	if not IS_SMART[key] then return false end
	if value ~= nil and value ~= true then
		value = math.floor(tonumber(value) or 0)
		if value < 1 then return false end
		value = math.min(value, MAX_COUNT)
	end
	name = name or L.Active()
	if not L.Has(name) then return false end
	local t = SmartFor(name)
	if not t then return false end
	local old = t[key]
	t[key] = value
	-- a count typed for the Reagents row is every reagent's (review: a carried per-reagent count hid it)
	if key == "reagents" and value ~= true then t.reagentItems = nil end
	if name ~= L.Active() then Changed("rename") return true end -- another list: nothing to plan
	local raise = value ~= nil and (old == nil or value == true or type(old) ~= "number" or value > old)
	Changed(raise and "raise" or "items")
	return true
end

-- The smart rows that fit this class and are not on the list (the faded suggestions).
function L.MissingSmart(name)
	local smart, out = L.Smart(name), {}
	for _, key in ipairs(SMART) do
		if smart[key] == nil and L.Fits(key) then out[#out + 1] = key end
	end
	return out
end

-- At most `most` bytes, a character cut in half at the end left out whole.
local function Cut(text, most)
	if #text <= most then return text end
	text = text:sub(1, most)
	local i = #text
	while i > 0 and text:byte(i) >= 128 and text:byte(i) < 192 do i = i - 1 end
	if i > 0 then
		local lead = text:byte(i)
		local need = lead >= 240 and 4 or lead >= 224 and 3 or lead >= 192 and 2 or 1
		if #text - i + 1 < need then text = text:sub(1, i - 1) end
	end
	return text
end

-- A name as lists keep it, or nil for nothing left: no "|" (an escape code in the game's text) or control
-- characters, spaces trimmed and single, at most NAME_MAX bytes.
function L.Clean(name)
	if type(name) ~= "string" then return nil end
	name = name:gsub("[%c|]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	name = Cut(name, NAME_MAX):gsub(" $", "")
	if name == "" then return nil end
	return name
end

-- A free name: `name` itself, else "name 2", "name 3" ...
function L.UniqueName(name)
	name = L.Clean(name) or "Imported"
	if not L.Taken(name) then return name end
	local n = 2
	while true do
		local suffix = " " .. n
		local candidate = Cut(name, NAME_MAX - #suffix):gsub(" $", "") .. suffix
		if not L.Taken(candidate) then return candidate end
		n = n + 1
	end
end

-- The active list kept under its name, the live table refilled from `name`'s in place, `name` active. The smart rows
-- stay where they are: by name.
local function Load(s, name)
	local live = Live(true)
	s.lists[s.active] = CopyEntries(live)
	local items = CopyEntries(s.lists[name])
	s.lists[name] = nil
	wipe(live)
	for id, count in pairs(items) do live[id] = count end
	s.active = name
end

-- Makes `name` the list restock buys from. False when it is already, or there is no such list.
function L.Switch(name)
	if type(name) ~= "string" or name == L.Active() or not L.Has(name) then return false end
	local s = State(true)
	if not s or type(s.lists[name]) ~= "table" then return false end
	Load(s, name)
	Changed("switch")
	return true
end

-- A new list, empty, made active (Alt-click fills it). 0.98.4 (the user: "..."): no smart rows put in - the ones that fit the class wait under the list as faded suggestions, each
-- added with its green plus. An empty smart table, never nil: a list without one reads the old rules (DERIVED).
-- The name, or nil and an error key (ERRORS).
function L.New(name)
	name = L.Clean(name)
	if not name then return nil, "name" end
	if L.Taken(name) then return nil, "taken" end
	if #L.Names() >= MAX_LISTS then return nil, "full" end
	local s = State(true)
	if not s then return nil, "client" end
	s.lists[name] = {}
	s.smart[name] = {}
	Load(s, name)
	Changed("switch")
	return name
end

function L.Rename(name, new)
	new = L.Clean(new)
	if not new then return nil, "name" end
	if not L.Has(name) then return nil, "missing" end
	if new == name then return name end
	if L.Taken(new, name) then return nil, "taken" end
	local s = State(true)
	if not s then return nil, "client" end
	if name == s.active then
		s.active = new
	else
		s.lists[new], s.lists[name] = s.lists[name], nil
	end
	s.smart[new], s.smart[name] = s.smart[name], nil
	Changed("rename")
	return new
end

-- Deletes a list; the active one hands over to the first other list. Never the last one.
function L.Delete(name)
	if not L.Has(name) then return nil, "missing" end
	local names = L.Names()
	if #names <= 1 then return nil, "last" end
	local s = State(true)
	if not s then return nil, "client" end
	s.smart[name] = nil
	if name == s.active then
		local nextName
		for _, n in ipairs(names) do
			if n ~= name then nextName = n break end
		end
		Load(s, nextName)
		s.lists[name] = nil
		Changed("switch")
	else
		s.lists[name] = nil
		Changed("delete")
	end
	return true
end

-- The window's count box: the item's count on the active list (1 .. MAX_COUNT). False for an item not on it.
function L.SetCount(itemID, n)
	n = math.floor(tonumber(n) or 0)
	if n < 1 then return false end
	local live = Live(true)
	local old = live[itemID]
	if old == nil then return false end
	n = math.min(n, MAX_COUNT)
	live[itemID] = n
	Changed((type(old) ~= "number" or n > old) and "raise" or "items")
	return true
end

function L.Remove(itemID)
	local live = Live(true)
	if live[itemID] == nil then return false end
	live[itemID] = nil
	Changed("items")
	return true
end

-- The window's Add item (0.98.7): the item on the active list at `count` (1 .. MAX_COUNT). "added", "present" (on the
-- list already: nothing changes), or nil and an error key ("full": MAX_ITEMS items, "foreign": no item ID).
function L.Add(itemID, count)
	if not Whole(itemID, ID_MAX) then return nil, "foreign" end
	local live = Live(true)
	if live[itemID] ~= nil then return "present" end
	if L.Count() >= MAX_ITEMS then return nil, "listFull" end
	live[itemID] = math.min(MAX_COUNT, math.max(1, math.floor(tonumber(count) or 1)))
	-- left out by the drawer's X this visit: back in (as Merchant.lua's Alt-click does)
	if ns.RestockDrawer and ns.RestockDrawer.Undrop then ns.RestockDrawer.Undrop(itemID) end
	Changed("raise")
	return "added"
end

--------------------------------------------------------------------------------
-- Export and import
--------------------------------------------------------------------------------

local PREFIX, VERSION = "!SUI-RESTOCK1!", 2
local MAX_TEXT = 8192      -- characters pasted (200 items with counts are well under it)
local MAX_INFLATED = 65536 -- bytes after decompression (a small string must not unpack into megabytes)
local MAX_FIELDS = 4       -- top-level fields (v, n, l, s)
local NAME_IN = 64         -- a name in a string, at most (cleaned to NAME_MAX)
L.PREFIX, L.VERSION, L.MAX_TEXT = PREFIX, VERSION, MAX_TEXT

L.ERRORS = {
	empty = "Paste a restock list string first.",
	long = "Too long for a restock list.",
	format = "Made by a newer SpookieUI: update it to import this list.",
	other = "That is another SpookieUI string (a profile, a bar set or a BiS list), not a restock list.",
	foreign = "Not a restock list string.",
	client = "This client cannot read list strings.",
	noitems = "The list has no rows.",
	items = ("More than %d items: not a restock list."):format(MAX_ITEMS),
	full = ("You have %d lists: delete one first."):format(MAX_LISTS),
	taken = "A list with that name already exists.",
	name = "Type a name first.",
	last = "Your only list cannot be deleted.",
	missing = "That list is gone.",
	listFull = ("A list holds at most %d items: remove one first."):format(MAX_ITEMS),
}

-- The number of keys of a table, counting no further than limit + 1.
local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

-- A list as a string to copy, its smart rows included; nil and an error key ("noitems", "items", "missing", "client").
function L.Encode(name)
	name = name or L.Active()
	if not L.Has(name) then return nil, "missing" end
	local l = {}
	for id, count in pairs(L.Items(name)) do
		if Whole(id, ID_MAX) and Entry(id, count) then l[#l + 1] = { id, math.min(MAX_COUNT, math.max(1, math.floor(count))) } end
	end
	if #l > MAX_ITEMS then return nil, "items" end
	local smart, s, rows = L.Smart(name), {}, 0
	for _, key in ipairs(SMART) do
		if SmartValue(smart[key]) then s[key], rows = smart[key], rows + 1 end
	end
	if #l == 0 and rows == 0 then return nil, "noitems" end
	table.sort(l, function(a, b) return a[1] < b[1] end)
	return ns.SettingsText.Encode(PREFIX, { v = VERSION, n = name, l = l, s = s })
end

-- A pasted string back to { name, items = { [itemID] = count }, count, smart (v 2: { key = true | n }; nil from a
-- 0.98.0 string), smartCount }, or nil and an error key (ERRORS).
local CAPS = { text = MAX_TEXT, inflated = MAX_INFLATED, other = "other" }
function L.Decode(text)
	local data, err = ns.SettingsText.Decode(text, PREFIX, CAPS)
	if not data then return nil, err end
	if CountTo(data, MAX_FIELDS) > MAX_FIELDS then return nil, "foreign" end
	if not Whole(data.v, 1000000) then return nil, "foreign" end
	if data.v > VERSION then return nil, "format" end
	if data.n ~= nil and (type(data.n) ~= "string" or #data.n > NAME_IN) then return nil, "foreign" end
	local list = data.l
	if list == nil and data.v >= 2 then list = {} end
	if type(list) ~= "table" then return nil, "foreign" end
	local n = CountTo(list, MAX_ITEMS)
	if n > MAX_ITEMS then return nil, "items" end
	-- the smart rows (v 2): at most the four keys, each true or a whole count
	local smart, smartCount
	if data.v >= 2 then
		smart, smartCount = {}, 0
		if data.s ~= nil then
			if type(data.s) ~= "table" or CountTo(data.s, #SMART) > #SMART then return nil, "foreign" end
			for key, value in pairs(data.s) do
				if not IS_SMART[key] or not SmartValue(value) then return nil, "foreign" end
				smart[key], smartCount = value, smartCount + 1
			end
		end
	elseif data.s ~= nil then
		return nil, "foreign"
	end
	if n == 0 and (smartCount or 0) == 0 then return nil, "noitems" end
	-- a plain sequence of { itemID, count } pairs, no item twice
	local out, seen = { name = L.Clean(data.n) or "Imported", items = {}, count = 0, smart = smart, smartCount = smartCount or 0 }, 0
	for _, pair in ipairs(list) do
		seen = seen + 1
		if type(pair) ~= "table" or CountTo(pair, 2) ~= 2 then return nil, "foreign" end
		local id, count = pair[1], pair[2]
		if not (Whole(id, ID_MAX) and Whole(count, MAX_COUNT)) or out.items[id] then return nil, "foreign" end
		out.items[id] = count
		out.count = out.count + 1
	end
	if seen ~= n then return nil, "foreign" end
	return out
end

-- An import: always a new list, named from the string ("PvE 2" when PvE is taken), made active. Never overwrites. Its
-- smart rows: the string's that fit this class; a 0.98.0 string (none in it): the class's, as a new list (in 0.98.0
-- the rules bought beside any list).
function L.Import(data)
	if type(data) ~= "table" or type(data.items) ~= "table" then return nil, "foreign" end
	if #L.Names() >= MAX_LISTS then return nil, "full" end
	local items = {}
	for id, count in pairs(data.items) do
		if Whole(id, ID_MAX) and Whole(count, MAX_COUNT) then items[id] = count end
	end
	local smart = type(data.smart) == "table" and CopySmart(data.smart, Class()) or L.ClassRows()
	smart.reagentItems = nil
	if next(items) == nil and next(smart) == nil then return nil, "noitems" end
	local s = State(true)
	if not s then return nil, "client" end
	local name = L.UniqueName(data.name)
	s.lists[name] = items
	s.smart[name] = smart
	Load(s, name)
	Changed("switch")
	return name
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local WIDTH, HEIGHT = 320, 444
local ROW_H, ADD_H, GROUP_GAP = 30, 22, 6
-- 0.98.7: Export and Import went into the gear's menu, the foot holds the status line only (the list 30 taller)
local LIST_TOP, LIST_BOTTOM = 92, 34
-- The gear right of the list dropdown (docs/mockups/additem/add-item-spec.md): Blizzard_DamageMeter's settings button
-- art (DamageMeterSettingsDropdownButton.xml, 27 x 27; Threat.lua's cog), a file where the client lacks the atlas.
local GEAR_SIZE, GEAR_ATLAS, GEAR_FILE = 27, "common-dropdown-a-button-settings", "Interface\\Buttons\\UI-OptionsButton"
local DROPDOWN_W = WIDTH - 24 - GEAR_SIZE - 12
local PLATE = { 0.11, 0.105, 0.1 } -- the drawer's row plate
local LIGHT_RED = { 1, 0.45, 0.4 } -- docs/DESIGN.md: the one re-typed in-game colour
local REMOVE = "Interface\\Buttons\\UI-GroupLoot-Pass-"
local LIST_ICON = "Interface\\Icons\\INV_Misc_Note_01"
local DOCK_GAP = 48 -- the window counts as beside the vendor window up to this far right of it (the slot spacing is 32)
-- The icon of a smart row that resolves to nothing now (an item's icon: always in the client's data).
local SMART_ICON = { ammo = 2512, drink = 159, food = 4540, reagents = 17020 }
local SMART_WHAT = setmetatable({
	ammo = "The best vendor ammo your bow, crossbow or gun fires at your level: follows your weapon and your level.",
	drink = "Drink for your level: the one you bought last, else this vendor's.",
	reagents = "The reagents of the spells you know, by their highest rank.",
}, { __index = function(_, key)
	if key ~= "food" then return nil end
	if select(2, UnitClass("player")) == "HUNTER" then
		return "Food to feed your pet (Feed Pet keeps it happy): food it eats, for your level - the one you bought last, else this vendor's."
	end
	return "Food for your level: the one you bought last, else this vendor's."
end })
L.WIDTH, L.HEIGHT = WIDTH, HEIGHT

local button, win
local rows = {}
local asking  -- the strip's question: "new", "rename" or nil
local sharing -- the panel over the list: "export", "import" or nil
local note    -- the status line's last message { text, bad }; nil: the row count
local searching -- Add item's search field is open (0.98.7)
local CloseSearch -- below (Add item)

local function Font(parent, object, layer) return parent:CreateFontString(nil, layer or "OVERLAY", object) end
local function Thousands(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end

-- Item data asked for once per opening of the window (an imported string may name items the server has none of: their
-- answer, success false, must not ask again and again).
local asked = {}
local function ItemName(itemID)
	local name = C_Item.GetItemNameByID(itemID)
	if type(name) == "string" and name ~= "" then return name end
	if C_Item.RequestLoadItemDataByID and not asked[itemID] then
		asked[itemID] = true
		C_Item.RequestLoadItemDataByID(itemID)
	end
	return "item " .. itemID
end

-- An atlas only when the client has it (being in Blizzard's source proves nothing on Forever: rulebook).
local function AtlasInfo(name)
	local ok, info = pcall(function() return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) end)
	return ok and type(info) == "table"
end

--------------------------------------------------------------------------------
-- Add item's search (0.98.7; docs/mockups/additem/add-item-spec.md "Ranking")
--------------------------------------------------------------------------------

-- Where an item was found, best first: the bags (and the bank view's copy), what vendors showed, what the restock
-- rules know for this class and level, anything else the client can name from its cache.
local SOURCE_BAGS, SOURCE_VENDOR, SOURCE_RULES, SOURCE_CACHE = 1, 2, 3, 4
L.SOURCE = { bags = SOURCE_BAGS, vendor = SOURCE_VENDOR, rules = SOURCE_RULES, cache = SOURCE_CACHE }
local SHOW_MAX, ASK_MAX = 8, 6 -- suggestions shown; uncached names asked for per pass
L.SHOW_MAX, L.ASK_MAX = SHOW_MAX, ASK_MAX

-- Item classes sensible to restock (live enums: ItemClass Consumable 0, Reagent 5, Projectile 6, Tradegoods 7,
-- ItemEnhancement 8, Miscellaneous 15 with ItemMiscellaneousSubclass Reagent 1); never gear, bags, recipes, quest items.
local IC = Enum and Enum.ItemClass or {}
local RESTOCKABLE = { [IC.Consumable or 0] = true, [IC.Reagent or 5] = true, [IC.Projectile or 6] = true,
	[IC.Tradegoods or 7] = true, [IC.ItemEnhancement or 8] = true }
local MISC, MISC_REAGENT = IC.Miscellaneous or 15, 1
local BIND_PICKUP, BIND_QUEST = 1, 4 -- Enum.ItemBind OnAcquire, Quest

-- Whether an item is one to restock, by its class (GetItemInfoInstant reads the client's item data: no server ask).
function L.Restockable(itemID)
	if not Whole(itemID, ID_MAX) then return false end
	local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemID)
	classID, subclassID = ok and Plain(classID, "number"), ok and Plain(subclassID, "number")
	if not classID then return false end
	return RESTOCKABLE[classID] == true or (classID == MISC and subclassID == MISC_REAGENT)
end

-- A cached item's bind type says it can never be bought (on pickup, a quest item). Asked only once its name is
-- cached: GetItemInfo of an uncached item asks the server.
local function NeverSold(itemID)
	if not C_Item.GetItemInfo then return false end
	local ok, bind = pcall(function() return select(14, C_Item.GetItemInfo(itemID)) end)
	bind = ok and Plain(bind, "number")
	return bind == BIND_PICKUP or bind == BIND_QUEST
end

local pool, poolDirty -- { [itemID] = { source, note, name, count } }, rebuilt when dirty
local bound = {}      -- items seen soulbound in the bags: never suggested

local function Offer(itemID, source, note, name)
	itemID = Plain(itemID, "number")
	if not itemID or bound[itemID] then return end
	local have = pool[itemID]
	if have and have.source <= source then return end
	if not L.Restockable(itemID) then return end
	pool[itemID] = { source = source, note = note, name = name }
end

-- The ids of Data/Restock.lua: food and drink of every band up to maxLevel, ammo of the kinds asked up to maxLevel,
-- reagents of the classes asked.
local function RuleItems(maxLevel, drink, ammoKinds, classes, fn)
	local data = ns.Data and ns.Data.Restock or {}
	for band, ids in pairs(data.food or {}) do
		if band <= maxLevel then for _, id in ipairs(ids) do fn(id, "food") end end
	end
	if drink then
		for band, ids in pairs(data.drink or {}) do
			if band <= maxLevel then for _, id in ipairs(ids) do fn(id, "drink") end end
		end
	end
	for kind, tiers in pairs(data.ammo or {}) do
		if ammoKinds[kind] then
			for _, tier in ipairs(tiers) do if tier[2] <= maxLevel then fn(tier[1], "ammo") end end
		end
	end
	for class, families in pairs(data.reagents or {}) do
		if classes[class] then
			for _, family in ipairs(families) do
				for _, rank in ipairs(family.ranks or {}) do fn(rank[2], "reagent") end
			end
		end
	end
end

local function BuildPool()
	pool, bound = {}, {}
	-- (a) the bags, the reagent bag too (ns.Bags' shared snapshot), and the bank view's copy of this character's bank
	local counts = {}
	if ns.Bags and ns.Bags.Each then
		ns.Bags.Each(function(_, _, info)
			local id = Plain(info.itemID, "number")
			if not id then return end
			if Plain(info.isBound, "boolean") then bound[id] = true return end
			counts[id] = (counts[id] or 0) + (Plain(info.stackCount, "number") or 1)
		end, { reagent = true })
	end
	for id, n in pairs(counts) do Offer(id, SOURCE_BAGS, ("%s in bags"):format(Thousands(n))) end
	local snap = ns.BankView and ns.BankView.Snapshot and ns.BankView.Snapshot()
	for _, tab in ipairs(type(snap) == "table" and type(snap.tabs) == "table" and snap.tabs or {}) do
		for _, item in pairs(type(tab.items) == "table" and tab.items or {}) do
			if type(item) == "table" then
				Offer(item.id, SOURCE_BAGS, "in the bank", type(item.name) == "string" and item.name ~= "" and item.name or nil)
			end
		end
	end
	-- (b) what vendors showed: the open vendor's items, the ammo prices, the whole-lot marks, the food and drink kept
	local merchant = rawget(_G, "MerchantFrame")
	if type(merchant) == "table" and merchant.IsShown and merchant:IsShown() and GetMerchantNumItems then
		for index = 1, Plain(GetMerchantNumItems(), "number") or 0 do Offer(GetMerchantItemID(index), SOURCE_VENDOR, "this vendor") end
	end
	local db = DB()
	for id in pairs(db and type(db.ammoPrices) == "table" and db.ammoPrices or {}) do Offer(id, SOURCE_VENDOR, "seen at a vendor") end
	for _, items in pairs(db and type(db.lotOnly) == "table" and db.lotOnly or {}) do
		if type(items) == "table" then for id in pairs(items) do Offer(id, SOURCE_VENDOR, "seen at a vendor") end end
	end
	local RL = ns.RestockLevel
	for _, id in pairs(RL and RL.Keeps and RL.Keeps() or {}) do Offer(id, SOURCE_VENDOR, "seen at a vendor") end
	-- (c) what the rules know for this class and level: ammo for a hunter or a ranged weapon worn (its kind only)
	local class, level = Class(), Plain(UnitLevel("player"), "number") or 1
	local kind = RL and RL.RangedKind and RL.RangedKind()
	local ammo = kind and { [kind] = true } or (class == "HUNTER" and { arrow = true, bullet = true }) or {}
	RuleItems(level, L.Fits("drink", class), ammo, { [class or ""] = true }, function(id, what)
		Offer(id, SOURCE_RULES, what == "reagent" and "for your spells" or "for your level")
	end)
	-- (d) anything else the client may have named: the other lists' items, every item of the rules
	local s = State(false)
	for _, list in pairs(s and type(s.lists) == "table" and s.lists or {}) do
		if type(list) == "table" then for id in pairs(list) do Offer(id, SOURCE_CACHE) end end
	end
	local everyClass = {}
	for c in pairs(ns.Data and ns.Data.Restock and ns.Data.Restock.reagents or {}) do everyClass[c] = true end
	RuleItems(math.huge, true, { arrow = true, bullet = true }, everyClass, function(id) Offer(id, SOURCE_CACHE) end)
	poolDirty = false
end

-- The pool is read again on the next search (the bags changed, a vendor opened, the search opened).
function L.SearchDirty() poolDirty = true end

-- Up to `limit` matches for `text` (any case; the name starting with it before one containing it), best first:
-- { id, name, source, note, onList }. Uncached names of (a) .. (c) are asked for, at most ASK_MAX a call.
function L.Find(text, limit)
	local query = type(text) == "string" and text:gsub("^%s+", ""):gsub("%s+$", ""):lower() or ""
	if query == "" then return {} end
	if poolDirty ~= false or not pool then BuildPool() end
	local live, out, asks = Live(false), {}, 0
	for id, entry in pairs(pool) do
		local cached = Plain(C_Item.GetItemNameByID(id), "string")
		if cached == "" then cached = nil end
		local name = cached or entry.name
		if name then
			local at = name:lower():find(query, 1, true)
			-- the bind type only of a cached item (the bank copy's name alone: never a server ask)
			if at and not (cached and NeverSold(id)) then
				out[#out + 1] = { id = id, name = name, source = entry.source, note = entry.note, onList = live[id] ~= nil, starts = at == 1 }
			end
		elseif entry.source < SOURCE_CACHE and asks < ASK_MAX and not asked[id] and C_Item.RequestLoadItemDataByID then
			asked[id] = true
			asks = asks + 1
			C_Item.RequestLoadItemDataByID(id)
		end
	end
	table.sort(out, function(a, b)
		if a.source ~= b.source then return a.source < b.source end
		if a.starts ~= b.starts then return a.starts end
		if #a.name ~= #b.name then return #a.name < #b.name end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	for index = (limit or SHOW_MAX) + 1, #out do out[index] = nil end
	return out
end

-- How many a pick puts on the list: one stack, or the open vendor's lot when that is larger (vendor ammo not yet
-- cached: 200, Data/Restock.lua's lots).
local function VendorLot(itemID)
	local merchant = rawget(_G, "MerchantFrame")
	if not (type(merchant) == "table" and merchant.IsShown and merchant:IsShown() and GetMerchantNumItems) then return nil end
	for index = 1, Plain(GetMerchantNumItems(), "number") or 0 do
		if Plain(GetMerchantItemID(index), "number") == itemID then
			local info = C_MerchantFrame and C_MerchantFrame.GetItemInfo and C_MerchantFrame.GetItemInfo(index)
			return type(info) == "table" and Plain(info.stackCount, "number") or nil
		end
	end
	return nil
end
function L.AddCount(itemID)
	local RL = ns.RestockLevel
	local fallback = (RL and RL.IsAmmo and RL.IsAmmo(itemID)) and 200 or 1
	local stack
	if Plain(C_Item.GetItemNameByID(itemID), "string") then
		stack = RL and RL.MaxStack and RL.MaxStack(itemID, fallback) or fallback
	else
		-- not cached (a bank copy's item): the stack size only from the client's item data, never GetItemInfo's ask
		local ok, size = pcall(C_Item.GetItemMaxStackSizeByID, itemID)
		size = ok and Plain(size, "number")
		stack = size and size >= 1 and size or fallback
	end
	return math.min(MAX_COUNT, math.max(stack, VendorLot(itemID) or 1))
end

local function PanelButton(parent, text, width, small)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	if small and b.SetNormalFontObject and rawget(_G, "GameFontNormalSmall") then
		b:SetNormalFontObject(GameFontNormalSmall)
		b:SetHighlightFontObject(GameFontHighlightSmall)
		if b.SetDisabledFontObject and rawget(_G, "GameFontDisableSmall") then b:SetDisabledFontObject(GameFontDisableSmall) end
	end
	return b
end

local function Tip(owner, title, line)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(title, HIGHLIGHT_FONT_COLOR:GetRGB())
	if line then GameTooltip:AddLine(line, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true) end
	GameTooltip:Show()
end

local function Status(text, bad)
	note = text and { text = text, bad = bad } or nil
	L.Redraw()
end

local function Paint(fs, bad)
	if bad then fs:SetTextColor(LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3]) else fs:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB()) end
end

local function Rows(n) return ("%d row%s"):format(n, n == 1 and "" or "s") end

-- The list dropdown's menu (UI/ContextMenu.lua, the blizzard look): a radio per list, its row count in grey.
local function ListMenu(owner)
	ns.DropdownMenu(owner, function(_, root)
		root:CreateTitle("Restock lists")
		for _, name in ipairs(L.Names()) do
			root:CreateRadio(("%s  |cffa0a0a0%d|r"):format(name, L.RowCount(name)), function() return L.Active() == name end, Guard(function()
				if L.Switch(name) then Status(("Buying from %s."):format(name)) end
			end))
		end
	end, { style = "blizzard" })
end

-- WowStyle1DropdownTemplate's look on a plain button of ours (Blizzard_Menu/Mainline/MenuTemplates.xml): the text
-- holder and the arrow, each only when the client has the atlas; else a dark band and the old scroll-down arrow.
local function Dropdown(parent)
	local d = CreateFrame("Button", nil, parent)
	d:SetSize(DROPDOWN_W, 25)
	d.bg = d:CreateTexture(nil, "BACKGROUND")
	d.arrow = d:CreateTexture(nil, "OVERLAY")
	if AtlasInfo("common-dropdown-textholder") and AtlasInfo("common-dropdown-a-button") then
		d.atlas = true
		d.bg:SetAtlas("common-dropdown-textholder")
		d.bg:SetPoint("TOPLEFT", -8, 7)
		d.bg:SetPoint("BOTTOMRIGHT", 8, -9)
		d.arrow:SetAtlas("common-dropdown-a-button", true)
		d.arrow:SetPoint("RIGHT", 1, -3)
	else
		d.bg:SetAllPoints()
		d.bg:SetColorTexture(0.05, 0.045, 0.04, 1)
		d.arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
		d.arrow:SetSize(22, 22)
		d.arrow:SetPoint("RIGHT", -1, 0)
	end
	d.text = Font(d, "GameFontHighlight")
	d.text:SetPoint("LEFT", 9, 0)
	d.text:SetPoint("RIGHT", d.arrow, "LEFT", -2, 0)
	d.text:SetJustifyH("LEFT")
	d.text:SetWordWrap(false)
	d:SetScript("OnEnter", function(self)
		if self.atlas and AtlasInfo("common-dropdown-a-button-hover") then self.arrow:SetAtlas("common-dropdown-a-button-hover", true) end
		Tip(self, "Restock lists", "Restock buys from the list chosen here, at any vendor that sells its items.")
	end)
	d:SetScript("OnLeave", function(self)
		if self.atlas then self.arrow:SetAtlas("common-dropdown-a-button", true) end
		GameTooltip:Hide()
	end)
	d:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		ListMenu(self)
	end))
	return d
end

--------------------------------------------------------------------------------
-- What a smart row shows now (RestockLevel resolves it)
--------------------------------------------------------------------------------

-- Why a smart row resolves to nothing now.
local function NothingNote(key, value)
	local RL = ns.RestockLevel
	if not L.Fits(key) then
		return key == "ammo" and "hunters only" or key == "drink" and "your class has no mana" or "your class needs none"
	end
	if key == "ammo" then return (RL and RL.RangedKind()) and "nothing for your level" or "no bow, crossbow or gun worn" end
	if key == "reagents" then
		if ns.Legacy and ns.Legacy.Has and ns.Legacy.Has("Reagent Economy") then return "Reagent Economy: none needed" end
		return "none for your spells yet"
	end
	if value == true and RL and RL.FOOD_FROM and (Plain(UnitLevel("player"), "number") or 1) < RL.FOOD_FROM then
		return ("from level %d"):format(RL.FOOD_FROM)
	end
	return "nothing for your level"
end

-- { key, value, entries, covered, item, name, icon, hint } for each smart row on the list.
local function SmartRows(name)
	local RL = ns.RestockLevel
	local smart = L.Smart(name)
	local own = L.Items(name)
	local out = {}
	for _, key in ipairs(SMART) do
		local value = smart[key]
		if value ~= nil then
			local one = { [key] = value, reagentItems = key == "reagents" and smart.reagentItems or nil }
			local entries = RL and RL.Entries({ smart = one, own = own, keepCovered = true }) or {}
			local first = entries[1]
			local view = { key = key, value = value, entries = entries, smart = true }
			if first then
				view.item = first.item
				view.name = ItemName(first.item)
				if #entries > 1 then view.more = #entries - 1 end
				view.covered = first.covered
			else
				view.none = NothingNote(key, value)
			end
			view.icon = C_Item.GetItemIconByID(first and first.item or SMART_ICON[key]) or 134400
			-- The grey placeholder of "auto": Fill, the rule's count, or auto (several reagents of their own counts).
			if key == "ammo" then
				view.hint = "Fill"
			elseif key == "reagents" then
				view.hint = #entries == 1 and Thousands(first.target) or "auto"
			else
				local rule = RL and RL.FoodRule(key, Plain(UnitLevel("player"), "number") or 1)
				view.hint = rule and tostring(rule) or "-"
			end
			out[#out + 1] = view
		end
	end
	return out
end
L.SmartRows = SmartRows

local function SmartTooltip(row, view)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if view.item then
		GameTooltip:SetItemByID(view.item)
	else
		GameTooltip:SetText(SMART_TITLE[view.key], HIGHLIGHT_FONT_COLOR:GetRGB())
	end
	local grey = DISABLED_FONT_COLOR
	GameTooltip:AddLine("Smart row: " .. SMART_TITLE[view.key], NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
	GameTooltip:AddLine(SMART_WHAT[view.key], 1, 1, 1, true)
	if view.none then GameTooltip:AddLine("Nothing now: " .. view.none, grey.r, grey.g, grey.b, true) end
	if view.covered then GameTooltip:AddLine("Your own row of this item buys it.", grey.r, grey.g, grey.b, true) end
	if view.key == "reagents" then
		for _, entry in ipairs(view.entries) do
			GameTooltip:AddDoubleLine(ItemName(entry.item), Thousands(entry.target or 0), 1, 1, 1, 1, 1, 1)
		end
	end
	local first = view.entries[1]
	if type(view.value) == "number" then
		GameTooltip:AddLine(("Keeps %s: your count. Clear the box and press Enter for auto."):format(Thousands(view.value)), grey.r, grey.g, grey.b, true)
	elseif view.key == "ammo" then
		GameTooltip:AddLine(first and first.note and ("Keeps: fills it (%s)."):format(first.note) or "Keeps: fills your quiver or ammo pouch; without one two stacks.",
			grey.r, grey.g, grey.b, true)
	elseif view.key == "reagents" then
		GameTooltip:AddLine("Keeps: each reagent's own count. Type a number to keep that many of each.", grey.r, grey.g, grey.b, true)
	else
		GameTooltip:AddLine("Keeps: 10 up to level 19, then 20 (none below level 8). Type a number to keep that many.", grey.r, grey.g, grey.b, true)
	end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Rows
--------------------------------------------------------------------------------

-- The placeholder shows while the box is empty and not being typed in.
local function Hint(row)
	local box = row.count
	local focused = box.HasFocus and box:HasFocus()
	row.hint:SetShown(row.view ~= nil and row.view.smart and not focused and (box:GetText() or "") == "")
end

-- What the box holds when nobody types: a fixed row's count, a smart row's own count or nothing (auto).
local function Kept(row)
	local view = row.view
	if not view then return "" end
	if view.smart then return type(view.value) == "number" and tostring(view.value) or "" end
	local count = L.Items()[view.itemID]
	return count and tostring(count) or ""
end

local function Row(index)
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, win.child)
	row:SetHeight(ROW_H)
	row:EnableMouse(true)
	row.plate = row:CreateTexture(nil, "BACKGROUND")
	row.plate:SetPoint("TOPLEFT", 30, -2)
	row.plate:SetPoint("BOTTOMRIGHT", 0, 2)
	row.plate:SetColorTexture(PLATE[1], PLATE[2], PLATE[3], 1)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(24, 24)
	row.icon:SetPoint("LEFT", 2, 0)
	row.remove = CreateFrame("Button", nil, row)
	row.remove:SetSize(16, 16)
	row.remove:SetPoint("RIGHT", -5, 0)
	row.remove:SetNormalTexture(REMOVE .. "Up")
	row.remove:SetPushedTexture(REMOVE .. "Down")
	row.remove:SetHighlightTexture(REMOVE .. "Up", "ADD")
	row.count = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
	row.count:SetSize(46, 20)
	row.count:SetPoint("RIGHT", row.remove, "LEFT", -9, 0)
	row.count:SetAutoFocus(false)
	row.count:SetNumeric(true)
	row.count:SetMaxLetters(5)
	row.count:SetJustifyH("CENTER")
	row.hint = Font(row.count, "GameFontDisable")
	row.hint:SetPoint("CENTER", 0, 0)
	-- The "auto" tag of a smart row: a faint gold plate under the small gold text.
	row.tag = CreateFrame("Frame", nil, row)
	row.tag:SetSize(30, 14)
	row.tag:SetPoint("RIGHT", row.count, "LEFT", -10, 0)
	row.tag.bg = row.tag:CreateTexture(nil, "ARTWORK")
	row.tag.bg:SetAllPoints()
	row.tag.bg:SetColorTexture(1, 0.82, 0, 0.14)
	row.tag.text = Font(row.tag, "GameFontNormalSmall")
	row.tag.text:SetPoint("CENTER", 0, 0)
	row.tag.text:SetText("auto")
	row.name = Font(row, "GameFontHighlight")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	-- a smart row's "+N more", small and grey under its name (the self-test of 2026-12-18: beside the name it cut
	-- "Rune of Teleportation  +1 more", 142 for 189)
	row.more = Font(row, "GameFontDisableSmall")
	row.more:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -1)
	row.more:SetJustifyH("LEFT")
	row:SetScript("OnEnter", function(self)
		local view = self.view
		if not view then return end
		if view.smart then SmartTooltip(self, view) return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(view.itemID)
		GameTooltip:AddLine(("Keep %s. Click the count, type a number and press Enter."):format(Kept(self)),
			DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	-- The count: a click selects it, Enter saves the number typed (a smart row's empty box: auto again), Esc or a click
	-- elsewhere puts the kept one back.
	row.count:SetScript("OnEditFocusGained", function(self)
		self:HighlightText()
		Hint(row)
	end)
	row.count:SetScript("OnEditFocusLost", function(self)
		self:HighlightText(0, 0)
		self:SetText(Kept(row))
		Hint(row)
	end)
	row.count:SetScript("OnTextChanged", function() Hint(row) end)
	row.count:SetScript("OnEnterPressed", Guard(function(self)
		local text = self:GetText() or ""
		local n = tonumber(text)
		local view = row.view
		self:ClearFocus()
		if not view then return end
		if view.smart then
			local title = SMART_TITLE[view.key]
			if text == "" then
				if L.SetSmart(view.key, true) then Status(("%s: auto again."):format(title)) end
			elseif n and n >= 1 and L.SetSmart(view.key, n) then
				Status(("%s: keep %s."):format(title, Thousands(math.min(n, MAX_COUNT))))
			end
		elseif n and n >= 1 and L.SetCount(view.itemID, n) then
			Status(("%s: keep %d."):format(ItemName(view.itemID), math.min(n, MAX_COUNT)))
		end
	end))
	row.count:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	row.remove:SetScript("OnClick", Guard(function()
		local view = row.view
		if not view then return end
		if view.smart then
			if L.SetSmart(view.key, nil) then Status(("Removed %s."):format(SMART_TITLE[view.key])) end
		elseif L.Remove(view.itemID) then
			Status(("Removed %s."):format(ItemName(view.itemID)))
		end
	end))
	row.remove:SetScript("OnEnter", function(self)
		local smart = row.view and row.view.smart
		Tip(self, "Remove", smart and "Takes the smart row off this list (its suggestion under the list brings it back)." or "Takes the item off this list.")
	end)
	row.remove:SetScript("OnLeave", function() GameTooltip:Hide() end)
	rows[index] = row
	return row
end

-- What a row stands for: a smart row's key or a fixed row's item.
local function RowKey(view) return view and (view.smart and view.key or view.itemID) or nil end

local function DrawRow(row, view, y)
	-- a row reused for another item lets go of a count being typed (review: Enter saved it to the new item)
	if row.view and RowKey(row.view) ~= RowKey(view) and row.count.HasFocus and row.count:HasFocus() then row.count:ClearFocus() end
	row.view = view
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", 0, -y)
	row:SetPoint("TOPRIGHT", 0, -y)
	row.icon:SetTexture(view.icon or 134400)
	local dim = view.smart and (view.none ~= nil or view.covered)
	row.icon:SetDesaturated(dim and true or false)
	row.name:SetFontObject(dim and "GameFontDisable" or "GameFontHighlight")
	if view.smart then
		local text = view.name or SMART_TITLE[view.key]
		row.more:SetText(view.more and ("+%d more"):format(view.more) or "")
		row.name:ClearAllPoints()
		row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, view.more and 6 or 0)
		if view.none then text = text .. "  |cff808080\194\183 " .. view.none .. "|r" end
		row.name:SetText(text)
		row.name:SetPoint("RIGHT", row.tag, "LEFT", -6, 0)
		row.tag:Show()
		row.hint:SetText(view.hint or "")
	else
		row.more:SetText("")
		row.name:ClearAllPoints()
		row.name:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
		row.name:SetText(view.name)
		row.name:SetPoint("RIGHT", row.count, "LEFT", -10, 0)
		row.tag:Hide()
	end
	if not (row.count.HasFocus and row.count:HasFocus()) then row.count:SetText(Kept(row)) end
	Hint(row)
	row:Show()
end

-- The row under the dropdown: Add item - or the name New and Rename (the gear's menu) ask for in its place.
local function EndAsk()
	asking = nil
	if not win then return end
	win.ask.edit:ClearFocus()
	win.ask:Hide()
	if not searching then win.add:Show() end -- the open search stands in its place (Delete from the gear meanwhile)
end

local function Ask(kind)
	local a = win.ask
	CloseSearch(true)
	asking = kind
	win.add:Hide()
	a:Show()
	a.edit:SetText(kind == "rename" and L.Active() or "")
	a.edit:SetFocus()
	a.edit:HighlightText()
end

local function Answer()
	local kind = asking
	if kind ~= "new" and kind ~= "rename" then return end
	local text = win.ask.edit:GetText()
	local old = L.Active()
	local name, err
	if kind == "new" then name, err = L.New(text) else name, err = L.Rename(old, text) end
	if not name then Status(L.ERRORS[err] or L.ERRORS.name, true) return end -- the strip stays
	EndAsk()
	Status(kind == "new" and ("Made %s."):format(name)
		or ("Renamed %s to %s."):format(old, name))
end

-- Delete asks through ns.Confirm over the window (Delete / Keep; Enter and Esc are Keep).
local function AskDelete()
	EndAsk()
	local name = L.Active()
	if not (ns.Confirm and ns.Confirm.Open) then return end
	ns.Confirm.Open({ over = win, title = ("Delete the list %s?"):format(name), action = "Delete", danger = true,
		text = ("Its %s go for good."):format(Rows(L.RowCount(name))),
		onConfirm = Guard(function()
			local ok, err = L.Delete(name)
			Status(ok and ("Deleted %s."):format(name) or L.ERRORS[err], not ok)
		end) })
end

-- Export and import cover the list.
local function EndShare()
	sharing = nil
	if not win then return end
	win.share.edit:ClearFocus()
	win.share.data, win.share.text = nil, nil
	win.share:Hide()
	win.scroll:Show()
	L.Redraw()
end

-- The import's live line: what the string holds and the new list's name, or why it is refused.
local function Preview()
	local s = win.share
	local data, err = L.Decode(s.edit:GetText())
	s.data = data
	if data then
		local fresh = L.UniqueName(data.name)
		local full = #L.Names() >= MAX_LISTS
		local parts = {}
		if data.count > 0 then parts[#parts + 1] = ("%d item%s"):format(data.count, data.count == 1 and "" or "s") end
		if data.smartCount > 0 then parts[#parts + 1] = ("%d smart row%s"):format(data.smartCount, data.smartCount == 1 and "" or "s") end
		local text = ("New list %s: %s."):format(fresh, table.concat(parts, ", "))
		if fresh ~= data.name then text = text .. (" (%s is taken: none is overwritten.)"):format(data.name) end
		s.note:SetText(full and L.ERRORS.full or text)
		Paint(s.note, full)
		s.go:SetEnabled(not full)
	else
		s.note:SetText(err == "empty" and "Paste a restock list string (Ctrl+V). It becomes a new list; none is overwritten." or (L.ERRORS[err] or L.ERRORS.foreign))
		Paint(s.note, err ~= "empty")
		s.go:SetEnabled(false)
	end
end

local function Share(kind)
	EndAsk()
	CloseSearch(true)
	sharing = kind
	local s = win.share
	win.scroll:Hide()
	win.empty:Hide()
	s:Show()
	s.go:SetShown(kind == "import")
	if kind == "export" then
		local name = L.Active()
		local text, err = L.Encode(name)
		s.text = text
		s.title:SetText(("Export %s"):format(name))
		s.edit:SetText(text or "")
		s.note:SetText(text and "Selected: press Ctrl+C to copy it." or (L.ERRORS[err] or L.ERRORS.client))
		Paint(s.note, not text)
		s.edit:SetFocus()
		s.edit:HighlightText()
	else
		s.title:SetText("Import a list")
		s.edit:SetText("")
		Preview()
		s.edit:SetFocus()
	end
end

local function Import()
	local s = win.share
	local data = s.data
	if not data then return end
	local name, err = L.Import(data)
	if not name then
		s.note:SetText(L.ERRORS[err] or L.ERRORS.foreign)
		Paint(s.note, true)
		return
	end
	EndShare()
	ns.Print(("restock: imported the list %s (%s)."):format(name, Rows(L.RowCount(name))))
	Status(("Imported %s."):format(name))
end

--------------------------------------------------------------------------------
-- The gear (0.98.7, the user: "..."): the list actions in our menu
--------------------------------------------------------------------------------

-- rest (nil): grey - the normal art desaturated; "hover", "pressed", "open" (its menu is up): Blizzard's own state art.
local function GearArt(g, state)
	if g.atlas then
		local name = GEAR_ATLAS .. (state and ("-" .. state) or "") .. "-shadowless"
		if state and not AtlasInfo(name) then name = GEAR_ATLAS .. "-shadowless" end
		g.icon:SetAtlas(name)
	end
	local grey = state == nil
	g.icon:SetDesaturated(grey)
	local v = grey and 0.75 or 1
	g.icon:SetVertexColor(v, v, v)
	g.state = state
end

local function GearMenu(g)
	ns.DropdownMenu(g, function(_, root)
		local count = #L.Names()
		root:CreateTitle(L.Active())
		root:CreateButton("New list", function() Ask("new") end):SetEnabled(count < MAX_LISTS)
		root:CreateButton("Rename list", function() Ask("rename") end)
		root:CreateButton("Delete list", function() AskDelete() end):SetEnabled(count > 1)
		root:CreateDivider()
		root:CreateButton("Export list", function() Share("export") end):SetEnabled(L.RowCount() > 0)
		root:CreateButton("Import a list", function() Share("import") end)
	end, { style = "blizzard", anchor = "right" })
	local open = ns.ContextMenuOpen and ns.ContextMenuOpen()
	if not (open and open.owner == g) then return end
	GearArt(g, "open")
	-- while its menu is up only: back to rest (or hover) the frame it closes
	g:SetScript("OnUpdate", function(self)
		local now = ns.ContextMenuOpen and ns.ContextMenuOpen()
		if now and now.owner == self then return end
		self:SetScript("OnUpdate", nil)
		GearArt(self, self:IsMouseOver() and "hover" or nil)
	end)
end

local function Gear(parent)
	local g = CreateFrame("Button", nil, parent)
	g:SetSize(GEAR_SIZE, GEAR_SIZE)
	g.icon = g:CreateTexture(nil, "ARTWORK")
	if AtlasInfo(GEAR_ATLAS .. "-shadowless") then
		g.atlas = true
		g.icon:SetAllPoints()
	else
		g.icon:SetTexture(GEAR_FILE)
		g.icon:SetSize(16, 16)
		g.icon:SetPoint("CENTER")
	end
	GearArt(g, nil)
	local function Open() local m = ns.ContextMenuOpen and ns.ContextMenuOpen() return m ~= nil and m.owner == g end
	g:SetScript("OnEnter", function(self)
		if not Open() then GearArt(self, "hover") end
		Tip(self, "List options", "New, rename, delete, export or import a list.")
	end)
	g:SetScript("OnLeave", function(self)
		if not Open() then GearArt(self, nil) end
		GameTooltip:Hide()
	end)
	g:SetScript("OnMouseDown", function(self) GearArt(self, "pressed") end)
	g:SetScript("OnMouseUp", function(self) if not Open() then GearArt(self, self:IsMouseOver() and "hover" or nil) end end)
	g:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		if Open() then ns.ContextMenuClose() return end
		GearMenu(self)
	end))
	return g
end

--------------------------------------------------------------------------------
-- Add item (0.98.7): the button turns into a search field; the suggestions hang under it, over the list
--------------------------------------------------------------------------------

local ADD_W, SEARCH_X = 100, 17 -- the button's width; the field's left (SearchBoxTemplate's left cap hangs 5 out)
local SEARCH_FROM, SEARCH_FULL = ADD_W - (SEARCH_X - 12), WIDTH - SEARCH_X - 12
local SUGGEST_X, SUGGEST_Y, SUGGEST_ROW = 20, 90, 22
local SUGGEST_INSET = { left = 8, right = 8, top = 8, bottom = 15 } -- MenuStyle1Mixin:GetInset (Blizzard_Menu)
local found, marked = {}, 0 -- the suggestions shown; the marked one's index
local Pick -- below

-- The marked row: Blizzard's menu highlight, sliding from row to row (120 ms; docs/DESIGN.md "Highlights slide").
local function MarkTo(index, instant)
	local p = win.suggest
	local mark = p.mark
	local was = marked
	marked = index
	if index < 1 then
		ns.Motion.Stop(mark, "slide")
		mark:Hide()
		return
	end
	local target = SUGGEST_INSET.top + (index - 1) * SUGGEST_ROW
	local function Place(y)
		mark.y = y
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", SUGGEST_INSET.left - 4, -y)
		mark:SetPoint("TOPRIGHT", -(SUGGEST_INSET.right - 4), -y)
	end
	if instant or was < 1 or not mark:IsShown() then
		ns.Motion.Stop(mark, "slide")
		Place(target)
		mark:Show()
		return
	end
	local from = mark.y or target
	ns.Motion.Run(mark, "slide", 0.12, 0, function(t) Place(from + (target - from) * t) end, nil, ns.Motion.EaseOut)
end

local function Move(step)
	if step == 0 or #found == 0 then return end
	local index = math.max(1, math.min(#found, (marked < 1 and 0 or marked) + step))
	if index ~= marked then MarkTo(index) end
end

-- Opens from the field (a 4-unit drop and a fade, 140 ms), leaves with a 100 ms fade.
local function PlaceSuggest(drop)
	local p = win.suggest
	p:ClearAllPoints()
	p:SetPoint("TOPLEFT", win.content, "TOPLEFT", SUGGEST_X, -SUGGEST_Y + drop)
end

local function ShowSuggest()
	local p = win.suggest
	if p:IsShown() and not p.leaving then return end
	p.leaving = nil
	local from = p:IsShown() and (Plain(p:GetAlpha(), "number") or 0) or 0
	p:SetAlpha(from)
	p:Show()
	ns.Motion.Run(p, "open", 0.14, 0, function(t)
		p:SetAlpha(from + (1 - from) * t)
		PlaceSuggest(4 * (1 - t))
	end)
end

local function HideSuggest(instant)
	local p = win and win.suggest
	if not (p and p:IsShown()) then return end
	if instant then
		ns.Motion.Stop(p, "open")
		p.leaving = nil
		p:Hide()
		p:SetAlpha(1)
		return
	end
	if p.leaving then return end
	p.leaving = true
	local from = Plain(p:GetAlpha(), "number") or 1
	ns.Motion.Run(p, "open", 0.1, 0, function(t) p:SetAlpha(from * (1 - t)) end, function()
		p.leaving = nil
		p:Hide()
		p:SetAlpha(1)
	end)
end

local function SuggestRow(index)
	local p = win.suggest
	local row = p.rows[index]
	if row then return row end
	row = CreateFrame("Button", nil, p)
	row:SetHeight(SUGGEST_ROW)
	local y = -(SUGGEST_INSET.top + (index - 1) * SUGGEST_ROW)
	row:SetPoint("TOPLEFT", SUGGEST_INSET.left, y)
	row:SetPoint("TOPRIGHT", -SUGGEST_INSET.right, y)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(18, 18)
	row.icon:SetPoint("LEFT", 2, 0)
	row.note = Font(row, "GameFontDisableSmall")
	row.note:SetPoint("RIGHT", -4, 0)
	row.name = Font(row, "GameFontHighlight")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
	row.name:SetPoint("RIGHT", row.note, "LEFT", -6, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row:SetScript("OnEnter", function(self)
		if marked ~= index then MarkTo(index) end
		if self.match then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(self.match.id)
			GameTooltip:Show()
		end
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		Pick(self.match)
	end))
	p.rows[index] = row
	return row
end

-- The suggestions for what is typed, drawn in place (typing never replays the opening); the marked item stays marked
-- while it is still there. Only while the field has the keyboard and holds text.
local function Suggest()
	if not (win and searching) then return end
	local s, p = win.search, win.suggest
	local text = s:GetText() or ""
	if not text:find("%S") or not s:HasFocus() then
		found, marked = {}, 0
		HideSuggest()
		return
	end
	local keep = found[marked] and found[marked].id
	found = L.Find(text, L.SHOW_MAX)
	local index = 0
	for i, match in ipairs(found) do
		local row = SuggestRow(i)
		row.match = match
		row.icon:SetTexture(C_Item.GetItemIconByID(match.id) or 134400)
		row.name:SetText(match.name)
		row.note:SetText(match.onList and "on this list" or match.note or "")
		row:Show()
		if match.id == keep then index = i end
	end
	for i = #found + 1, #p.rows do
		p.rows[i]:Hide()
		p.rows[i].match = nil
	end
	p.none:SetShown(#found == 0)
	p:SetHeight(SUGGEST_INSET.top + math.max(1, #found) * SUGGEST_ROW + SUGGEST_INSET.bottom)
	-- at once while the panel opens; while it shows, the mark slides to where its item went (DESIGN "Highlights slide")
	MarkTo(#found > 0 and math.max(index, 1) or 0, not p:IsShown() or p.leaving)
	ShowSuggest()
end

local function OpenSearch()
	if not win then return end
	if sharing then EndShare() end
	if asking then EndAsk() end
	local s = win.search
	if searching then s:SetFocus() return end
	searching = true
	L.SearchDirty()
	found, marked = {}, 0
	GameTooltip:Hide()
	local from = s:IsShown() and (Plain(s:GetWidth(), "number") or SEARCH_FROM) or SEARCH_FROM
	s:SetText("")
	s:SetWidth(from)
	s:Show()
	s:SetFocus()
	-- the button grows into the field: the field from the button's footprint to the row's width, the button fading
	ns.Motion.Run(s, "grow", 0.15, 0, function(t)
		s:SetWidth(from + (SEARCH_FULL - from) * t)
		s:SetAlpha(t)
		win.add:SetAlpha(1 - t)
	end, function()
		win.add:Hide()
		win.add:SetAlpha(1)
	end)
end
L.OpenSearch = function() Guard(OpenSearch)() end

-- Back into the button (120 ms; instant: at once - New, Rename, Export, Import, the window hiding).
function CloseSearch(instant)
	if not (win and searching) then return end
	searching = false
	found, marked = {}, 0
	HideSuggest(instant)
	local s = win.search
	s:ClearFocus()
	if not asking then
		if not win.add:IsShown() then win.add:SetAlpha(0) end -- it fades back in (the open's end hid it)
		win.add:Show()
	end
	local function Done()
		s:Hide()
		s:SetText("")
		s:SetWidth(SEARCH_FROM)
		s:SetAlpha(1)
		win.add:SetAlpha(1)
	end
	if instant then
		ns.Motion.Stop(s, "grow")
		Done()
		return
	end
	local from, alpha = Plain(s:GetWidth(), "number") or SEARCH_FULL, Plain(win.add:GetAlpha(), "number") or 0
	ns.Motion.Run(s, "grow", 0.12, 0, function(t)
		s:SetWidth(from + (SEARCH_FROM - from) * t)
		s:SetAlpha(1 - t)
		win.add:SetAlpha(alpha + (1 - alpha) * t)
	end, Done)
end
L.CloseSearch = function(instant) CloseSearch(instant) end
L.Searching = function() return searching == true end

-- The list scrolled to the item's row, the keyboard in its count box with the number selected. The row, or nil.
local function Reveal(itemID)
	if not (win and win:IsShown()) then return nil end
	for _, row in ipairs(rows) do
		local view = row.view
		if row:IsShown() and view and not view.smart and view.itemID == itemID then
			local _, _, _, _, y = row:GetPoint(1)
			local top = -(Plain(y, "number") or 0)
			if win.scroll.UpdateScrollChildRect then win.scroll:UpdateScrollChildRect() end
			local height = Plain(win.scroll:GetHeight(), "number") or 0
			local range = math.max(0, (Plain(win.child:GetHeight(), "number") or 0) - height)
			local scroll = Plain(win.scroll:GetVerticalScroll(), "number") or 0
			if top < scroll then scroll = top elseif top + ROW_H > scroll + height then scroll = top + ROW_H - height end
			win.scroll:SetVerticalScroll(math.max(0, math.min(range, scroll)))
			-- never the keyboard in a fight (the movement keys must not type into a box of ours; review 0.98.7)
			if not InCombatLockdown() then
				row.count:SetFocus()
				row.count:HighlightText()
			end
			return row
		end
	end
	return nil
end
L.Reveal = Reveal

-- A pick: on the list with one stack (L.AddCount), or - on it already - nothing changes; either way the list goes to
-- its row and the keyboard into its count.
function Pick(match)
	if not (match and match.id) then return end
	local id = match.id
	local count = L.AddCount(id)
	local result, err = L.Add(id, count)
	CloseSearch()
	if not result then
		Status(L.ERRORS[err] or L.ERRORS.foreign, true)
		return
	end
	local cached = Plain(C_Item.GetItemNameByID(id), "string")
	local name = cached and cached ~= "" and cached or match.name or ItemName(id) -- a bank copy's own name
	if result == "present" then Status(("%s is on this list already."):format(name))
	else Status(("Added %s: keep %s."):format(name, Thousands(count))) end
	Reveal(id)
end

-- While the window stands right beside the open vendor window, the drawer and the Add to restock panel stand on its
-- right edge (RestockDrawer.Beside); else on the vendor window's. Called as the window shows, hides and moves, at a
-- vendor window's opening and before the drawer shows.
function L.Dock()
	local RD = ns.RestockDrawer
	if not (RD and RD.Beside) then return end
	local merchant = rawget(_G, "MerchantFrame")
	local beside
	if win and win:IsShown() and type(merchant) == "table" and merchant:IsShown() then
		local right, left = Plain(merchant:GetRight(), "number"), Plain(win:GetLeft(), "number")
		local ms, ws, us = Plain(merchant:GetEffectiveScale(), "number"), Plain(win:GetEffectiveScale(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
		if right and left and ms and ws and us and us > 0 then
			local gap = (left * ws - right * ms) / us
			if gap >= -2 and gap <= DOCK_GAP then beside = win end
		end
	end
	RD.Beside(beside)
end

local function Build()
	win = CreateFrame("Frame", "SpookieUIRestockLists", UIParent)
	win:SetSize(WIDTH, HEIGHT)
	win:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	win:SetFrameStrata("MEDIUM")
	win:SetToplevel(true)
	win:SetClampedToScreen(true)
	win:EnableMouse(true)
	win:Hide()
	ns.RestockDrawer.Skin(win)
	tinsert(UISpecialFrames, "SpookieUIRestockLists") -- Esc closes it
	-- A panel beside Blizzard's (0.97.8, UI/PanelSlots.lua): next to the vendor window, never over Blizzard's windows.
	if ns.PanelSlots and ns.PanelSlots.Add then
		ns.PanelSlots.Add(win, { key = "restockList", moved = function() L.Dock() end })
	end
	-- Everything over the metal: a level up (the NineSlice pieces sit on the frame itself).
	local content = CreateFrame("Frame", nil, win)
	content:SetAllPoints()
	win.content = content
	win.title = Font(content, "GameFontNormal")
	win.title:SetPoint("TOP", 0, -5)
	win.title:SetText("Restock list")
	win.close = CreateFrame("Button", nil, content, "UIPanelCloseButtonNoScripts")
	win.close:SetSize(24, 24)
	win.close:SetPoint("TOPRIGHT", 1, 0)
	win.close:SetScript("OnClick", function() L.Close() end)
	win.dropdown = Dropdown(content)
	win.dropdown:SetPoint("TOPLEFT", 12, -30)

	-- 0.98.7 (the user): the list actions under a grey gear right of the dropdown, level with its art (1 lower).
	win.gear = Gear(content)
	win.gear:SetPoint("LEFT", win.dropdown, "RIGHT", 12, -1)

	-- Add item, the search field it turns into, and the strip that asks New's and Rename's name in its place.
	win.add = PanelButton(content, "Add item", ADD_W, true)
	win.add:SetPoint("TOPLEFT", 12, -62)
	win.add:SetScript("OnClick", Guard(OpenSearch))
	win.add:SetScript("OnEnter", function(self) Tip(self, "Add item", "Find an item by name - in your bags, at vendors, what restock knows for you - and put it on this list.") end)
	win.add:SetScript("OnLeave", function() GameTooltip:Hide() end)
	local search = CreateFrame("EditBox", nil, content, "SearchBoxTemplate")
	search:SetSize(SEARCH_FROM, 20)
	search:SetPoint("TOPLEFT", SEARCH_X, -63)
	search:SetAutoFocus(false)
	search:SetMaxLetters(40)
	if search.Instructions and search.Instructions.SetText then search.Instructions:SetText("Item name") end
	search:Hide()
	win.search = search
	search:HookScript("OnTextChanged", Guard(function() Suggest() end))
	search:HookScript("OnEditFocusGained", Guard(function() Suggest() end))
	-- The field let go of the keyboard: empty, it closes back into the button; with text the suggestions hide (a click
	-- on one lands a moment later, so the check waits; the pointer still on them waits again).
	local function Settle()
		if not searching or search:HasFocus() then return end
		-- (a fight took the keyboard: back at once, nothing animates in combat the player did not click)
		if not (search:GetText() or ""):find("%S") then CloseSearch(InCombatLockdown()) return end
		if win.suggest:IsShown() and win.suggest:IsMouseOver() then C_Timer.After(0.3, Guard(Settle)) return end
		HideSuggest(InCombatLockdown())
	end
	search:HookScript("OnEditFocusLost", function() if searching then C_Timer.After(0.15, Guard(Settle)) end end)
	search:SetScript("OnEscapePressed", function() CloseSearch() end)
	search:SetScript("OnEnterPressed", Guard(function() Pick(found[marked]) end))
	search:SetScript("OnArrowPressed", function(_, key) Move(key == "UP" and -1 or key == "DOWN" and 1 or 0) end)
	search:SetScript("OnTabPressed", function() Move(IsShiftKeyDown() and -1 or 1) end)
	local a = CreateFrame("Frame", nil, content)
	a:SetPoint("TOPLEFT", 8, -58)
	a:SetPoint("TOPRIGHT", -8, -58)
	a:SetHeight(30)
	a:Hide()
	win.ask = a
	-- The answers (docs/DESIGN.md 4 "Answers"): OK first, in gold; Cancel after it, white.
	a.answers = ns.Widgets.Answers(a, { look = "panel", small = true, main = "OK", other = "Cancel", height = 22, gap = 4,
		onMain = Guard(Answer), onOther = Guard(function() EndAsk() L.Redraw() end) })
	a.answers.main:SetWidth(52)
	a.answers.other:SetWidth(60)
	a.answers:Layout()
	a.answers:SetPoint("RIGHT", -4, 0)
	a.ok, a.cancel = a.answers.main, a.answers.other
	a.label = Font(a, "GameFontNormalSmall")
	a.label:SetPoint("LEFT", 4, 0)
	a.label:SetText("Name")
	a.edit = CreateFrame("EditBox", nil, a, "InputBoxTemplate")
	a.edit:SetHeight(20)
	a.edit:SetPoint("LEFT", a.label, "RIGHT", 12, 0)
	a.edit:SetPoint("RIGHT", a.answers, "LEFT", -8, 0)
	a.edit:SetAutoFocus(false)
	a.edit:SetMaxLetters(NAME_MAX)
	a.edit:SetScript("OnEnterPressed", Guard(Answer))
	a.edit:SetScript("OnEscapePressed", function() EndAsk() L.Redraw() end)

	-- The active list's rows, scrolled by the mouse wheel.
	win.list = CreateFrame("Frame", nil, content, "InsetFrameTemplate")
	win.list:SetPoint("TOPLEFT", 6, -LIST_TOP)
	win.list:SetPoint("BOTTOMRIGHT", -6, LIST_BOTTOM)
	win.scroll = CreateFrame("ScrollFrame", nil, win.list)
	win.scroll:SetPoint("TOPLEFT", 4, -4)
	win.scroll:SetPoint("BOTTOMRIGHT", -4, 4)
	win.scroll:EnableMouseWheel(true)
	win.scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * ROW_H * 2)))
	end)
	win.child = CreateFrame("Frame", nil, win.scroll)
	win.child:SetWidth(WIDTH - 12 - 8)
	win.child:SetHeight(1)
	win.scroll:SetScrollChild(win.child)
	-- 0.98.4 (the user): under the smart rows, each smart row that fits the class and is not on the list is a faded
	-- suggestion - its icon, its name and a faded green plus; a click puts it on the list (Suggestion below).
	win.suggestions = {}
	win.empty = Font(win.list, "GameFontDisable")
	win.empty:SetPoint("TOPLEFT", 18, -24)
	win.empty:SetPoint("TOPRIGHT", -18, -24)
	win.empty:SetJustifyH("CENTER")
	win.empty:SetWordWrap(true)
	win.empty:SetText("Nothing on this list yet. Add item finds one by name; a suggestion or an Alt-click at a vendor adds one too.")

	-- Export / Import over the list.
	local s = CreateFrame("Frame", nil, content)
	s:SetAllPoints(win.list)
	s:SetFrameLevel(win.list:GetFrameLevel() + 10)
	s:EnableMouse(true)
	s:Hide()
	win.share = s
	s.title = Font(s, "GameFontNormal")
	s.title:SetPoint("TOPLEFT", 12, -12)
	s.title:SetPoint("TOPRIGHT", -12, -12)
	s.title:SetJustifyH("LEFT")
	s.title:SetWordWrap(false)
	s.edit = CreateFrame("EditBox", nil, s, "InputBoxTemplate")
	s.edit:SetHeight(20)
	s.edit:SetPoint("TOPLEFT", 16, -36)
	s.edit:SetPoint("TOPRIGHT", -10, -36)
	s.edit:SetAutoFocus(false)
	-- A pasted string past the import's limit is cut here and reads as not a restock list (L.Decode).
	s.edit:SetMaxLetters(MAX_TEXT + 1) -- one past the cap: a longer paste reads as too long
	s.edit:SetScript("OnEscapePressed", function() EndShare() end)
	s.edit:SetScript("OnTextChanged", Guard(function(self, user)
		if sharing == "import" then Preview() return end
		-- the export's string stays as it is: typing into it puts it back, selected
		if sharing == "export" and user and s.text then
			self:SetText(s.text)
			self:HighlightText()
		end
	end))
	s.edit:SetScript("OnEnterPressed", Guard(function()
		if sharing == "import" and s.data then Import() elseif sharing == "export" then EndShare() end
	end))
	s.note = Font(s, "GameFontHighlightSmall")
	s.note:SetPoint("TOPLEFT", 12, -64)
	s.note:SetPoint("TOPRIGHT", -12, -64)
	s.note:SetJustifyH("LEFT")
	s.note:SetWordWrap(true)
	-- The answers (docs/DESIGN.md 4 "Answers"): Import first, in gold; Back after it, white (alone when exporting).
	s.answers = ns.Widgets.Answers(s, { look = "panel", main = "Import", other = "Back", width = 80, height = 22,
		onMain = Guard(Import), onOther = Guard(EndShare) })
	s.answers:SetPoint("BOTTOM", 0, 12)
	s.go, s.back = s.answers.main, s.answers.other

	-- Add item's suggestions: Blizzard's dropdown list art (MenuStyle1Mixin: common-dropdown-bg 10 out at the sides,
	-- 3 at top and bottom, alpha 0.925) over the list, the share panel and the rows.
	local p = CreateFrame("Frame", nil, content)
	p:SetWidth(WIDTH - 2 * SUGGEST_X)
	p:SetHeight(SUGGEST_INSET.top + SUGGEST_ROW + SUGGEST_INSET.bottom)
	p:SetPoint("TOPLEFT", SUGGEST_X, -SUGGEST_Y)
	p:SetFrameLevel(win.list:GetFrameLevel() + 30)
	p:EnableMouse(true)
	p:Hide()
	win.suggest = p
	p.bg = p:CreateTexture(nil, "BACKGROUND")
	if AtlasInfo("common-dropdown-bg") then
		p.bg:SetAtlas("common-dropdown-bg")
		p.bg:SetPoint("TOPLEFT", -10, 3)
		p.bg:SetPoint("BOTTOMRIGHT", 10, -3)
		p.bg:SetAlpha(0.925)
	else
		p.bg:SetAllPoints()
		p.bg:SetColorTexture(0.05, 0.045, 0.04, 0.96)
	end
	-- the marked row: the highlight of Blizzard's menus (UI-QuestTitleHighlight, ADD), as UI/ContextMenu.lua's blizzard look
	p.mark = p:CreateTexture(nil, "ARTWORK")
	p.mark:SetHeight(SUGGEST_ROW)
	if p.mark:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight") ~= false then
		p.mark:SetBlendMode("ADD")
	else
		p.mark:SetColorTexture(1, 0.82, 0, 0.12)
	end
	p.mark:Hide()
	p.none = Font(p, "GameFontDisable")
	p.none:SetPoint("TOPLEFT", SUGGEST_INSET.left + 4, -SUGGEST_INSET.top)
	p.none:SetPoint("TOPRIGHT", -SUGGEST_INSET.right - 4, -SUGGEST_INSET.top)
	p.none:SetHeight(SUGGEST_ROW)
	p.none:SetJustifyH("LEFT")
	p.none:SetText("No item to restock by that name.")
	p.none:Hide()
	p.rows = {}

	-- The foot: the status line (0.98.7: Export and Import are in the gear's menu).
	win.status = Font(content, "GameFontHighlightSmall")
	win.status:SetPoint("BOTTOMLEFT", 12, 14)
	win.status:SetPoint("BOTTOMRIGHT", -12, 14)
	win.status:SetJustifyH("LEFT")
	win.status:SetWordWrap(false)

	-- While shown: item names and icons that arrive, and what a smart row resolves to (the weapon, the level, the
	-- spells, the bags: a quiver, the food bought) redraw the rows - one pass a moment after a burst; an open search's
	-- suggestions follow in place (a name that arrived, the bags read again).
	local Soon = ns.Debounce(0.2, Guard(function()
		L.Redraw()
		Suggest()
	end))
	win:SetScript("OnEvent", Guard(function(self, event, itemID, success)
		-- a fight lets go of the keyboard (movement keys must not type into a box of ours, the Confirm question included)
		if event == "PLAYER_REGEN_DISABLED" then
			local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
			local up = focus
			while up do
				if up == self then focus:ClearFocus() break end
				up = up.GetParent and up:GetParent() or nil
			end
			return
		end
		if event == "GET_ITEM_INFO_RECEIVED" then
			if success and itemID then Soon() end
			return
		end
		if event == "BAG_UPDATE_DELAYED" then L.SearchDirty() end
		Soon()
	end))
	win:SetScript("OnShow", function(self)
		wipe(asked)
		for _, event in ipairs({ "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "SPELLS_CHANGED", "PLAYER_REGEN_DISABLED" }) do
			if C_EventUtils.IsEventValid(event) then self:RegisterEvent(event) end
		end
		L.Dock()
		if button then button:LockHighlight() end
	end)
	win:SetScript("OnHide", function(self)
		self:UnregisterAllEvents()
		L.Dock()
		if button then button:UnlockHighlight() end
		if ns.ContextMenuClose then ns.ContextMenuClose() end
		-- the gear's watch runs no more on a hidden frame: back to rest here
		self.gear:SetScript("OnUpdate", nil)
		GearArt(self.gear, nil)
		CloseSearch(true)
		EndAsk()
		if sharing then EndShare() end
		note = nil
	end)
end

-- A suggestion line: faded (SUGGEST_ALPHA), clearer under the pointer; the plus is Blizzard's green.
local SUGGEST_ALPHA, SUGGEST_HOT = 0.45, 0.85
local function Suggestion(index)
	local line = win.suggestions[index]
	if line then return line end
	line = CreateFrame("Button", nil, win.child)
	line:SetHeight(ADD_H)
	line.icon = line:CreateTexture(nil, "ARTWORK")
	line.icon:SetSize(18, 18)
	line.icon:SetPoint("LEFT", 8, 0)
	line.icon:SetDesaturated(true)
	line.text = Font(line, "GameFontHighlightSmall")
	line.text:SetPoint("LEFT", line.icon, "RIGHT", 8, 0)
	line.plus = Font(line, "GameFontNormalLarge")
	line.plus:SetPoint("RIGHT", -10, 0)
	line.plus:SetText("+")
	line.plus:SetTextColor(GREEN_FONT_COLOR:GetRGB())
	line:SetAlpha(SUGGEST_ALPHA)
	line:SetScript("OnEnter", function(self)
		self:SetAlpha(SUGGEST_HOT)
		self.icon:SetDesaturated(false)
		Tip(self, "Add " .. (SMART_TITLE[self.key] or ""), "A smart row that follows your level, weapon and spells. Click to put it on this list.")
	end)
	line:SetScript("OnLeave", function(self)
		self:SetAlpha(SUGGEST_ALPHA)
		self.icon:SetDesaturated(true)
		GameTooltip:Hide()
	end)
	line:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		if self.key and L.SetSmart(self.key, true) then Status(("Added %s."):format(SMART_TITLE[self.key])) end
	end))
	win.suggestions[index] = line
	return line
end

function L.Redraw()
	if not (win and win:IsShown()) then return end
	local active = L.Active()
	win.dropdown.text:SetText(active)
	-- Smart rows first, then the fixed ones by name.
	local views = SmartRows(active)
	local smartN = #views
	local items = L.Items(active)
	local ids = {}
	for id, count in pairs(items) do
		if Entry(id, count) then ids[#ids + 1] = id end
	end
	local names = {}
	for _, id in ipairs(ids) do names[id] = ItemName(id) end
	table.sort(ids, function(a, b)
		if names[a] ~= names[b] then return names[a] < names[b] end
		return a < b
	end)
	for _, id in ipairs(ids) do
		views[#views + 1] = { itemID = id, name = names[id], icon = C_Item.GetItemIconByID(id) or 134400 }
	end
	local suggest = sharing and {} or L.MissingSmart(active)
	local y = 0
	-- the suggestions close the smart group; a gap before the fixed rows
	local function Suggestions()
		for index, key in ipairs(suggest) do
			local line = Suggestion(index)
			line.key = key
			line.icon:SetTexture(C_Item.GetItemIconByID(SMART_ICON[key]) or 134400)
			line.text:SetText(SMART_TITLE[key])
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", 0, -y)
			line:SetPoint("TOPRIGHT", 0, -y)
			line:Show()
			y = y + ADD_H
		end
		for index = #suggest + 1, #win.suggestions do win.suggestions[index]:Hide() end
	end
	for index, view in ipairs(views) do
		if index == smartN + 1 then
			Suggestions()
			if smartN > 0 or #suggest > 0 then y = y + GROUP_GAP end
		end
		DrawRow(Row(index), view, y)
		y = y + ROW_H
	end
	if #views == smartN then Suggestions() end
	for index = #views + 1, #rows do
		rows[index]:Hide()
		rows[index].view = nil
	end
	win.child:SetHeight(math.max(1, y))
	local empty = #views == 0 and not sharing
	win.empty:SetShown(empty)
	if empty then
		win.empty:ClearAllPoints()
		win.empty:SetPoint("TOPLEFT", 18, -(y + 24))
		win.empty:SetPoint("TOPRIGHT", -18, -(y + 24))
	end
	local count = #L.Names()
	if note then
		win.status:SetText(note.text)
		Paint(win.status, note.bad)
	else
		local parts = {}
		if smartN > 0 then parts[#parts + 1] = ("%d smart row%s"):format(smartN, smartN == 1 and "" or "s") end
		parts[#parts + 1] = ("%d item%s"):format(#ids, #ids == 1 and "" or "s")
		win.status:SetText(("%s  \194\183  %d list%s"):format(table.concat(parts, ", "), count, count == 1 and "" or "s"))
		win.status:SetTextColor(DISABLED_FONT_COLOR:GetRGB())
	end
end

function Changed(kind)
	for _, fn in ipairs(listeners) do fn(kind) end
	L.Redraw()
end

--------------------------------------------------------------------------------
-- The button on the vendor's window (Merchant.lua: Attach at MERCHANT_SHOW with Restock on, Detach when it goes off)
--------------------------------------------------------------------------------

local BUTTON_TEXT = "Restock list"

local function BuildButton(merchant)
	button = CreateFrame("Button", "SpookieUIRestockListsButton", merchant, "UIPanelButtonTemplate")
	button:SetSize(100, 22)
	-- Right of the portrait (to x 57, y -55), left of the filter dropdown (from x 173), under the title band (to -21),
	-- over the item inset (from -60): nothing of Blizzard's under it.
	button:SetPoint("TOPLEFT", merchant, "TOPLEFT", 62, -31)
	button:SetText(BUTTON_TEXT)
	if button.SetNormalFontObject and rawget(_G, "GameFontNormalSmall") then
		button:SetNormalFontObject(GameFontNormalSmall)
		button:SetHighlightFontObject(GameFontHighlightSmall)
	end
	-- Folded to its icon while Sell deals (Modules/AuctionHouse/DealsVendor.lua) shares the strip (L.Layout).
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(16, 16)
	button.icon:SetPoint("CENTER", 0, 0)
	button.icon:SetTexture(LIST_ICON)
	button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	button.icon:Hide()
	button:SetScript("OnClick", Guard(function() L.Toggle() end))
	button:SetScript("OnEnter", function(self)
		Tip(self, "Restock list", ("Restock buys from %s. Its rows, other lists, export and import (also /restock)."):format(L.Active()))
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	if win and win:IsShown() then button:LockHighlight() end
end

-- The strip between the portrait (to x 57) and the filter dropdown (from x 173) holds this button and, while Deals has
-- something to sell, the Sell deals button (104 wide, right on the dropdown): side by side this one folds to its icon
-- (26 wide, x 62 .. 88) and Sell deals narrows to 76 in the small font (x 91 .. 167). Called by DealsVendor's Update too.
local FULL_W, FOLDED_W, DEALS_W, DEALS_NARROW = 100, 26, 104, 76
function L.Layout()
	local deals = ns.AuctionDealsVendor and ns.AuctionDealsVendor.Button and ns.AuctionDealsVendor.Button()
	local mine = button ~= nil and button:IsShown()
	local both = mine and deals ~= nil and deals:IsShown()
	if button then
		button:SetWidth(both and FOLDED_W or FULL_W)
		button:SetText(both and "" or BUTTON_TEXT)
		button.icon:SetShown(both)
	end
	if deals then
		deals:SetWidth(both and DEALS_NARROW or DEALS_W)
		local normal, highlight = rawget(_G, both and "GameFontNormalSmall" or "GameFontNormal"), rawget(_G, both and "GameFontHighlightSmall" or "GameFontHighlight")
		if normal and highlight and deals.SetNormalFontObject then
			deals:SetNormalFontObject(normal)
			deals:SetHighlightFontObject(highlight)
		end
	end
end

function L.Attach()
	local merchant = rawget(_G, "MerchantFrame")
	if type(merchant) ~= "table" then return end
	if not button then BuildButton(merchant) end
	button:Show()
	L.Layout()
	L.Dock()
end

function L.Detach()
	L.Close()
	if button then button:Hide() end
	L.Layout()
end

-- The window, with or without a vendor (the vendor window's button, the Merchant page, /restock, the bags' button).
-- 0.98.4 (the user): opened while a vendor's window is up, it goes with it as Blizzard's vendor windows do (walking
-- away closes them); opened without one it stays.
function L.Open()
	if not win then Build() end
	if not win:IsShown() then
		local merchant = _G.MerchantFrame
		win.atVendor = type(merchant) == "table" and merchant.IsShown and merchant:IsShown() and true or false
		if ns.PanelSlots and ns.PanelSlots.Place then ns.PanelSlots.Place(win) end
		win:Show()
	end
	L.Redraw()
	return true
end

-- The vendor's window closed (Merchant.lua OnMerchantClosed): a window opened at it closes too.
function L.MerchantClosed()
	if win and win:IsShown() and win.atVendor then L.Close() end
end

-- The bags' button (0.98.4, the user): beside the bank view's button in the bag window's title bar (Bank.lua
-- NewBagButton), the minimap's Reagents tracking art; it opens and closes the window. Built the first time a bag
-- window shows with Restock on; never anything set on Blizzard's frames.
local REAGENTS_ATLAS, REAGENTS_FILE = "Reagents", "Interface\\Minimap\\Tracking\\Reagents"
local BAG_BUTTON, BAG_GAP = 20, 2 -- Bank.lua's BAG_BUTTON, and the gap between the two
local bagButtons, bagHooked, bankHooked = {}, {}, {}

-- Whether the bank view's bag button is on (Bank.lua BagButtonOn: the window and its bag button), by its setting:
-- 0.98.8 (audit) - the first time the bags show our OnShow hook runs before Bank's (the toc loads this file first), so
-- its button is not built yet and the place cannot wait for it.
local function BankButtonOn()
	local bank = ns.GetDB and ns.GetDB("bank")
	return type(bank) == "table" and bank.bankWindow == true and bank.bagButton ~= false
end

-- Beside the bank view's button: on the combined bags right of it (it sits right of the portrait); on the single
-- backpack LEFT of it (0.98.8, audit: it sits just left of the close X there, and on its right ours covered the X, at
-- the same frame level - a click on the X opened the list instead of closing the bags). Its button not built yet (the
-- first show): where it will be, and once more a frame later on it (again: that second look, which asks for no third).
local function PlaceBagButton(bagFrame, b, again)
	local bankOn = BankButtonOn()
	local bank = bankOn and ns.BankView and ns.BankView.BagButton and ns.BankView.BagButton(bagFrame) or nil
	local combined = bagFrame == _G.ContainerFrameCombinedBags
	local close = bagFrame.CloseButton
	local hasClose = type(close) == "table" and close.GetFrameLevel ~= nil
	b:ClearAllPoints()
	if bank then
		-- placed again whenever Bank's button shows or hides (its option changed with the bags open)
		if not bankHooked[bank] and bank.HookScript then
			bankHooked[bank] = true
			local function Again() if b:IsShown() then PlaceBagButton(bagFrame, b, true) end end
			bank:HookScript("OnShow", Guard(Again))
			bank:HookScript("OnHide", Guard(Again))
		end
		if combined then b:SetPoint("LEFT", bank, "RIGHT", BAG_GAP, 0) else b:SetPoint("RIGHT", bank, "LEFT", -BAG_GAP, 0) end
		return
	end
	local shift = bankOn and (BAG_BUTTON + BAG_GAP) or 0
	if combined then
		-- where the bank button sits: right of the backpack portrait, on the close button's height
		local y = -10
		local closeY = hasClose and close.GetCenter and select(2, close:GetCenter())
		local top = bagFrame:GetTop()
		if type(closeY) == "number" and type(top) == "number" and not issecretvalue(closeY) and not issecretvalue(top) then y = closeY - top end
		b:SetPoint("LEFT", bagFrame, "TOPLEFT", 48 + shift, y)
	elseif hasClose then
		b:SetPoint("RIGHT", close, "LEFT", 0 - shift, 0)
	else
		b:SetPoint("TOPRIGHT", bagFrame, "TOPRIGHT", -24 - shift, 0)
	end
	if bankOn and not again then
		C_Timer.After(0, Guard(function() if b:IsShown() then PlaceBagButton(bagFrame, b, true) end end))
	end
end

local function EnsureBagButton(bagFrame)
	local db = DB()
	local on = db and db.restock and true or false
	local b = bagButtons[bagFrame]
	if not b then
		if not on then return end
		b = CreateFrame("Button", nil, bagFrame)
		b:SetSize(BAG_BUTTON, BAG_BUTTON)
		local close = bagFrame.CloseButton
		if type(close) == "table" and close.GetFrameLevel then b:SetFrameLevel(close:GetFrameLevel()) end
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetAllPoints()
		if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(REAGENTS_ATLAS) then b.icon:SetAtlas(REAGENTS_ATLAS) else b.icon:SetTexture(REAGENTS_FILE) end
		b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		b:SetScript("OnMouseDown", function(self) self.icon:SetPoint("TOPLEFT", 1, -1) self.icon:SetPoint("BOTTOMRIGHT", 1, -1) end)
		b:SetScript("OnMouseUp", function(self) self.icon:ClearAllPoints() self.icon:SetAllPoints() end)
		b:SetScript("OnEnter", function(self) Tip(self, "Restock list", "What vendors refill for you: open it to change the list.") end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		b:SetScript("OnClick", Guard(function() GameTooltip:Hide() L.Toggle() end))
		bagButtons[bagFrame] = b
	end
	b:SetShown(on)
	if on then PlaceBagButton(bagFrame, b) end
end

-- Restock on: hooked once, placed on each bag show. Off: nothing hooked (off = free), a button built before hides.
function L.HookBags()
	local db = DB()
	if not (db and db.restock) then
		for _, b in pairs(bagButtons) do b:Hide() end
		return
	end
	for _, bagFrame in ipairs({ _G.ContainerFrameCombinedBags, _G.ContainerFrame1 }) do
		if type(bagFrame) == "table" and bagFrame.HookScript and not bagHooked[bagFrame] then
			bagHooked[bagFrame] = true
			bagFrame:HookScript("OnShow", Guard(EnsureBagButton))
		end
		if bagHooked[bagFrame] and (bagButtons[bagFrame] or bagFrame:IsShown()) then Guard(EnsureBagButton)(bagFrame) end
	end
end
L.BagButton = function(bagFrame) return bagButtons[bagFrame] end -- harness, self-test

function L.Close()
	if win and win:IsShown() then win:Hide() end
end

function L.Toggle()
	if L.Shown() then L.Close() else L.Open() end
end

function L.Shown() return win ~= nil and win:IsShown() end

-- /restock and /spookie restock: the window (only with Restock on: off, nothing of it is built).
local function SlashOpen()
	local db = DB()
	if not (db and db.restock) then
		ns.Print("restock is off: turn it on in Options > Vendors and mail > Restock.")
		return
	end
	L.Toggle()
end
L.SlashOpen = function() Guard(SlashOpen)() end
if ns.Slash and ns.Slash.Register then ns.Slash.Register("restock", L.SlashOpen, "the restock list window (also /restock)") end
SLASH_SPOOKIERESTOCK1 = "/restock"
SlashCmdList["SPOOKIERESTOCK"] = L.SlashOpen

-- For the harness and the self-test.
function L.Button() return button end
function L.Window() return win end
function L.Rows() return rows end
