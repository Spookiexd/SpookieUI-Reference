-- Guide > Dungeon loot: the second side tab of the Looking For Group window, under Dungeon quests, v4 (the user,
-- 2026-12-13/14: "..."; docs/mockups/dungeon-loot-v4, design A). One
-- page for dungeons and raids. Four files:
--   * DungeonLoot.lua (this one): the data - what each boss, rare, the trash and the recipes hold, where, how often -
--     the items as the client tells them, the filter, the search, the view's state.
--   * DungeonLootCells.lua: an item's cell (two columns of them are the page), its tooltip and clicks.
--   * DungeonLootTree.lua: the open instance's bosses, folded out under its row in the window's left list.
--   * DungeonLootPane.lua: the right pane - the head, the tabs Loot | Abilities | Kills | Map, the items, the boss
--     itself under a short list - and everything that moves or comes from outside (a map pin, For me, a recipe).
-- Data: Data/Loot.lua (dungeons, data-sources/build-loot.js), Data/RaidLoot.lua (raids, build-raid-loot.js),
-- Data/LootRecipes.lua through DungeonLootRecipes.lua. Quality, item level, slot and type are read live from the client.
-- Wishlist: per character, in the Dungeons settings (lootWish).
local _, ns = ...

local Loot = {}
ns.DungeonLoot = Loot

-- The look, words and motion of Dungeon quests (DungeonsFinder.lua loads first and publishes its kit; the list's
-- right column asks Loot.Count before this view is ever built).
local K = ns.DungeonFinderKit
local A = K.A

local STAR_MARKUP = "|A:auctionhouse-icon-favorite:12:12|a"

-- The wings' levels where they are known (Classic's; approximate - the wing's tooltip says so).
local WING_RANGE = { Graveyard = { 26, 36 }, Library = { 29, 39 }, Armory = { 32, 42 }, Cathedral = { 35, 45 } }
-- Rares the data does not place in a wing, by npc id: Scarlet Monastery's three roam the Graveyard.
local RARE_WING = { [6488] = "Graveyard", [6489] = "Graveyard", [6490] = "Graveyard" }

-- The view's state for this session: the chosen entry, wing and item (a trash drop: its mob shown) per instance, the
-- filter, the search; view "loot" / "map" and sub "loot" / "abilities" / "kills" are the pane's tabs; the map's floor
-- per dungeon.
local V = { chosen = {}, wing = {}, item = {}, filter = "all", slot = nil, query = "", view = "loot", sub = "loot", floor = {} }
Loot.State = function() return V end

--------------------------------------------------------------------------------
-- The instances: the window's dungeons, and the raids (Data/RaidLoot.lua), which the dungeon guide does not list
--------------------------------------------------------------------------------

-- Only the raids that are open on Forever (report 20261223-170827: "..."): the others' rows in the data are Classic's loot, kept for the day they open.
local raids -- { key, name, raid = true, size, open, min, max, map }, in the data's order
function Loot.Raids()
	if raids then return raids end
	raids = {}
	for _, key in ipairs(ns.Data.RaidLootOrder or {}) do
		local raid = ns.Data.RaidLoot and ns.Data.RaidLoot[key]
		if raid and raid.open then
			raids[#raids + 1] = { key = key, name = raid.name, raid = true, size = raid.size, open = raid.open and true or false,
				min = raid.level or 60, max = raid.level or 60, map = raid.map, world = key == "world" }
		end
	end
	return raids
end

function Loot.Raid(key)
	for _, raid in ipairs(Loot.Raids()) do if raid.key == key then return raid end end
end

-- The raid chosen in the list (K.S.special "raid:<key>"), or nil.
function Loot.ChosenRaid()
	local key = type(K.S.special) == "string" and K.S.special:match("^raid:(.+)$")
	return key and Loot.Raid(key) or nil
end

-- The instance the view is on: the chosen raid, else the chosen dungeon; nil on Recent runs.
function Loot.Current()
	if K.S.special then return Loot.ChosenRaid() end
	return K.S.selected and K.G.All()[K.S.selected] or nil
end

local itemWatch -- the items still loading (A.WatchItems; DungeonLootPane.lua makes it)

--------------------------------------------------------------------------------
-- Drop chance, owned marks, looks (each behind its Guide > Dungeon runs switch)
--------------------------------------------------------------------------------

local IsPlain = ns.IsPlain

local function Opt(key) return ns.DungeonRuns ~= nil and ns.DungeonRuns.Option(key) and true or false end

-- The chance of an item per kill of its boss (0..1), or nil: Data/LootChances.lua (Wowhead Forever's own kills, kept
-- from 30; keyed by npc id, a boss without one by its name), else Data/Loot.lua's drop = { dropped, kills seen } from 30.
-- A raid's item brings its own (Data/RaidLoot.lua chance), and a trash drop its best mob's rate.
local function Chance(item, rec)
	if item and type(item.chance) == "number" then return item.chance / 100 end
	local chances = ns.Data.LootChances
	local byBoss = type(chances) == "table" and rec and (chances[rec.id or false] or chances[rec.name or false]) or nil
	local percent = type(byBoss) == "table" and item and tonumber(byBoss[item.id]) or nil
	if percent then return percent / 100 end
	local drop = item and item.drop
	if type(drop) ~= "table" then return nil end
	local got, seen = tonumber(drop[1] or drop.count), tonumber(drop[2] or drop.outof)
	if not (got and seen) or seen < 30 then return nil end
	return got / seen
end
Loot.Chance = Chance

function Loot.ChanceText(p)
	local percent = p * 100
	if percent < 1 then return ("%.1f%%"):format(percent) end
	return ("%d%%"):format(math.floor(percent + 0.5))
end

-- The bank's contents are known to the client only once it was opened (this session): "In bank" from then on.
local bankSeen = false
function Loot.BankSeen(on) if on ~= nil then bankSeen = on and true or false end return bankSeen end

-- "Worn", "In bags", "In bank" or nil (C_Item.IsEquippedItem, C_Item.GetItemCount with and without the bank).
local function Owned(itemID)
	if not Opt("lootOwned") or type(itemID) ~= "number" or itemID <= 0 then return nil end
	local okWorn, worn = pcall(C_Item.IsEquippedItem, itemID)
	if okWorn and IsPlain(worn) and worn == true then return "Worn" end
	local okBags, bags = pcall(C_Item.GetItemCount, itemID, false)
	bags = okBags and IsPlain(bags) and type(bags) == "number" and bags or 0
	if bags > 0 then return "In bags" end
	if bankSeen then
		local okAll, all = pcall(C_Item.GetItemCount, itemID, true)
		if okAll and IsPlain(all) and type(all) == "number" and all > bags then return "In bank" end
	end
	return nil
end
Loot.Owned = Owned

-- An appearance you have not collected: true only when the client answers for the item (C_TransmogCollection.GetItemInfo
-- gives a source, PlayerHasTransmogByItemInfo a plain false). Anything else (not transmoggable, not loaded, the API
-- silent on Forever): no chip.
local function NewLook(itemID)
	if not Opt("lootLooks") or type(itemID) ~= "number" or itemID <= 0 then return false end
	local T = C_TransmogCollection
	if not (T and T.GetItemInfo and T.PlayerHasTransmogByItemInfo) then return false end
	local ok, _, sourceID = pcall(T.GetItemInfo, itemID)
	if not ok or not IsPlain(sourceID) or type(sourceID) ~= "number" then return false end
	local okHas, has = pcall(T.PlayerHasTransmogByItemInfo, itemID)
	if not okHas or not IsPlain(has) or type(has) ~= "boolean" then return false end
	return not has
end
Loot.NewLook = NewLook

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

local function Data(instance)
	if not (instance and instance.key) then return nil end
	if instance.raid then return ns.Data.RaidLoot and ns.Data.RaidLoot[instance.key] or nil end
	return ns.Data.Loot and ns.Data.Loot[instance.key] or nil
end
Loot.Data = Data

-- What the view shows of one of Data/Loot.lua's lists (a boss's or rare's items with its name, the dungeon's own drops
-- without one): Loot.lua's rows, less the recipes the dungeon's bosses share - those are listed under Recipes only, so
-- no Trash or boss row claims a mob or a chance for them - and, after a boss's items, the recipes that are its own and
-- that file lacks (Data/LootRecipes.lua, DungeonLootRecipes.lua's ViewItems: Blueprint: Expert Campfire on
-- Slavecrusher Grox).
local function ItemsOf(data, items, name)
	local Recipes = ns.DungeonLootRecipes
	if Recipes then return Recipes.ViewItems(data, items, name) end
	return items or {}
end

-- The roster: bosses in order, the rares, the dungeon's own drops, each { kind, rec, items, index, wing }. (The
-- dungeon's Recipes entry is not one of these: Draw adds it for the view alone.)
local function Roster(data)
	local list = {}
	for _, boss in ipairs(data.bosses or {}) do list[#list + 1] = { kind = "boss", rec = boss, items = ItemsOf(data, boss.items, boss.name), wing = boss.wing } end
	for _, rare in ipairs(data.rares or {}) do list[#list + 1] = { kind = "rare", rec = rare, items = ItemsOf(data, rare.items, rare.name), wing = rare.wing or RARE_WING[rare.id or 0] } end
	-- (Trash whose only rows were recipes any boss can drop - Ragefire Chasm's one - has nothing left: no Trash entry.)
	local trash = data.trash and ItemsOf(data, data.trash) or nil
	if trash and #trash > 0 then list[#list + 1] = { kind = "drops", rec = { name = "Trash" }, items = trash } end
	-- (a raid's: what several of its bosses drop, once instead of on each)
	if data.shared and #data.shared > 0 then list[#list + 1] = { kind = "drops", shared = true, rec = { name = "Shared loot" }, items = data.shared } end
	for i, entry in ipairs(list) do entry.index = i end
	return list
end

-- The list the view draws: the roster and, after it, the dungeon's recipes (Data/LootRecipes.lua) - so every index
-- For me, the map and the search hold stays what it was.
function Loot.Entries(instance)
	local data = Data(instance)
	if not data then return nil end
	local list = Roster(data)
	local recipes = not instance.raid and ns.DungeonLootRecipes and ns.DungeonLootRecipes.Entry(instance.key) or nil
	if recipes then
		recipes.index = #list + 1
		list[recipes.index] = recipes
	end
	return list
end

-- The entry chosen of an instance (its first boss at first, of the wing chosen) and the wing it is in.
function Loot.Chosen(instance, list, wings)
	local key = instance.key
	local chosen = V.chosen[key]
	if not (chosen and list[chosen]) then
		chosen = 1
		local wing = V.wing[key]
		for _, entry in ipairs(list) do
			if entry.kind == "boss" and (not wing or entry.wing == wing) then chosen = entry.index break end
		end
		V.chosen[key] = chosen
	end
	local entry = list[chosen]
	local wing
	if #wings > 0 then wing = entry.wing or V.wing[key] or wings[1] end
	V.wing[key] = wing
	return entry, wing
end

-- The wings of a dungeon in their bosses' order; {} for a dungeon in one piece.
local function Wings(list)
	local wings, seen = {}, {}
	for _, entry in ipairs(list) do
		if entry.kind == "boss" and entry.wing and not seen[entry.wing] then
			seen[entry.wing] = true
			wings[#wings + 1] = entry.wing
		end
	end
	if #wings < 2 then return {} end
	return wings
end

-- A boss's or rare's comment: our summary of the best-rated Wowhead Forever comment, with who wrote it (the data
-- audit: the text is a summary, not the author's words).
local function Hint(rec)
	local hints = ns.Data.LootHints
	local entry = hints and rec and rec.id and hints[rec.id]
	if type(entry) ~= "table" or type(entry.hint) ~= "string" then return nil end
	return entry
end

-- A boss's level as the game writes it: the number, "??" for a skull (Data/Loot.lua skull = true; the game's 9999 /
-- -1 kept off the screen), nil when not known.
local function LevelText(rec)
	if type(rec) ~= "table" then return nil end
	if rec.skull or (type(rec.level) == "number" and (rec.level >= 999 or rec.level < 0)) then return "??" end
	if type(rec.level) == "number" then return tostring(rec.level) end
	return nil
end
Loot.LevelText = LevelText

-- The level's colour: the difficulty colour, light red for a skull.
local function LevelColor(rec)
	if LevelText(rec) == "??" then return A.LIGHT_RED[1], A.LIGHT_RED[2], A.LIGHT_RED[3] end
	return A.Difficulty(rec.level)
end

local function Byline(entry)
	if not (entry and type(entry.author) == "string" and entry.author ~= "") then return nil end
	-- Two lines when imported: the author, then where Wowhead got it (0.70.3: one line, cut).
	return "From a Wowhead comment by " .. entry.author .. (entry.imported and (",|nimported from " .. entry.imported) or "")
end

-- The wishlist, per character: lootWish[character][itemID] = true (ns.PerCharacter; Core.lua's key migration moves it).
local function Wishes()
	local db = K.Settings()
	if not db then return {} end
	return ns.PerCharacter(db, "lootWish")
end

-- How many of these items are wished for. counted (optional): the ids counted so far - an item two bosses of one
-- dungeon share (Drakeclaw Band on Sunken Temple's four dragons) is one wish, not four.
local function WishedIn(items, counted)
	local wishes, count = Wishes(), 0
	for _, item in ipairs(items or {}) do
		if wishes[item.id] and not (counted and counted[item.id]) then
			count = count + 1
			if counted then counted[item.id] = true end
		end
	end
	return count
end

-- key: the dungeon's, for its recipes (a wished recipe counts like any wished drop).
local function DungeonWished(data, key)
	local wished, counted = 0, {}
	for _, entry in ipairs(Roster(data)) do wished = wished + WishedIn(entry.items, counted) end
	local Recipes = ns.DungeonLootRecipes
	if Recipes and key then wished = wished + Recipes.Wished(key, Wishes(), counted) end
	return wished
end

-- The mob shown for a dungeon drop: its best dropper (item.mobs is the top three by drop rate).
local function TopMob(item)
	local mobs = item and item.mobs
	return type(mobs) == "table" and mobs[1] or nil
end

-- Where a mob stands, from the data only: its own sentence, else its wing and the boss nearest to most of its spawns;
-- nil when the data has neither (Forever's own mobs).
local function MobWhere(mob)
	if type(mob) ~= "table" then return nil end
	if type(mob.where) == "string" and mob.where ~= "" then return mob.where end
	local parts = {}
	if type(mob.wing) == "string" then parts[#parts + 1] = mob.wing end
	if type(mob.near) == "string" then parts[#parts + 1] = "near " .. mob.near end
	if #parts == 0 then return nil end
	local text = table.concat(parts, ", ")
	return text:sub(1, 1):upper() .. text:sub(2)
end

-- The instance's own drops in the order they show: an item only one kind of mob drops, by that mob; then what comes from
-- a chest; then what any mob can drop.
function Loot.DropOrder(items)
	local named, boxes, rest = {}, {}, {}
	local byMob, order = {}, {}
	for _, item in ipairs(items) do
		local mobs = item.mobs or {}
		if #mobs == 1 or (type(item.from) == "table" and #item.from == 1 and #mobs >= 1) then
			local key = tostring(mobs[1].npc)
			if not byMob[key] then byMob[key] = {} order[#order + 1] = key end
			table.insert(byMob[key], item)
		elseif item.container then
			boxes[#boxes + 1] = item
		else
			rest[#rest + 1] = item
		end
	end
	for _, key in ipairs(order) do for _, item in ipairs(byMob[key]) do named[#named + 1] = item end end
	for _, list in ipairs({ boxes, rest }) do for _, item in ipairs(list) do named[#named + 1] = item end end
	return named
end

-- A boss's items in one order (report 20261223-170939: "..." - the data's order was each
-- source's own): set tokens; gear as the character window reads, head to feet, then neck, cloak, rings and trinkets,
-- then weapons; last what is no gear (bags, quest items, sacks). Alike: cloth, leather, mail, plate, then the name.
-- GetItemInfoInstant answers without a load, so the order never moves while names arrive.
local SLOT_RANK = {
	INVTYPE_HEAD = 1, INVTYPE_SHOULDER = 2, INVTYPE_CHEST = 3, INVTYPE_ROBE = 3, INVTYPE_WRIST = 4, INVTYPE_HAND = 5,
	INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8, INVTYPE_NECK = 9, INVTYPE_CLOAK = 10, INVTYPE_FINGER = 11,
	INVTYPE_TRINKET = 12, INVTYPE_WEAPONMAINHAND = 13, INVTYPE_WEAPON = 14, INVTYPE_2HWEAPON = 15,
	INVTYPE_WEAPONOFFHAND = 16, INVTYPE_HOLDABLE = 17, INVTYPE_SHIELD = 18, INVTYPE_RANGED = 19,
	INVTYPE_RANGEDRIGHT = 19, INVTYPE_THROWN = 20, INVTYPE_RELIC = 21,
}
local ARMOR_RANK = { [1] = 1, [2] = 2, [3] = 3, [4] = 4 } -- (item subclass of armor: cloth, leather, mail, plate)
function Loot.BossOrder(items)
	local rows = {}
	for i, item in ipairs(items) do
		local rank, armor = 90, 9
		if item.token then
			rank = 0
		elseif type(item.id) == "number" and item.id > 0 then
			local ok, _, _, _, equipLoc, _, classID, subClassID = pcall(C_Item.GetItemInfoInstant, item.id)
			if ok and type(equipLoc) == "string" and SLOT_RANK[equipLoc] then
				rank = SLOT_RANK[equipLoc]
				if classID == 4 then armor = ARMOR_RANK[subClassID or 0] or 9 end
			end
		end
		rows[i] = { item = item, rank = rank, armor = armor, name = item.name or "", at = i }
	end
	table.sort(rows, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.rank >= 90 then return a.at < b.at end -- (what is no gear keeps the data's order)
		if a.armor ~= b.armor then return a.armor < b.armor end
		if a.name ~= b.name then return a.name < b.name end
		return a.at < b.at
	end)
	local out = {}
	for i, row in ipairs(rows) do out[i] = row.item end
	return out
end

-- Who drops a trash or shared item, for its cell: the name, and whether others do too.
function Loot.DropSource(item)
	local from = item.bosses or {}
	if #from > 0 then return from[1], #from > 1 end
	local mobs = item.mobs or {}
	if mobs[1] then return mobs[1].name or "?", #mobs > 1 end
	if item.container then return item.container, false end
	return nil, false
end

--------------------------------------------------------------------------------
-- Items as the client tells them
--------------------------------------------------------------------------------

-- Who can use what (Classic's proficiencies; mail and plate from level 40 for the classes that move up to them).
-- [UNVERIFIED on Forever: its trainers may differ; the item tooltip's own red lines stay the final word.]
local ARMOR = { cloth = 1, leather = 2, mail = 3, plate = 4, shield = 6 }
local ARMOR_OF = {
	WARRIOR = { 1, 2, 3, plate40 = true, shield = true }, PALADIN = { 1, 2, 3, plate40 = true, shield = true, relic = 7 },
	HUNTER = { 1, 2, mail40 = true }, SHAMAN = { 1, 2, mail40 = true, shield = true, relic = 9 },
	ROGUE = { 1, 2 }, DRUID = { 1, 2, relic = 8 }, PRIEST = { 1 }, MAGE = { 1 }, WARLOCK = { 1 },
}
-- Weapon subclasses: 0 1H axe, 1 2H axe, 2 bow, 3 gun, 4 1H mace, 5 2H mace, 6 polearm, 7 1H sword, 8 2H sword,
-- 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow, 19 wand.
local WEAPONS = {
	WARRIOR = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18 }, PALADIN = { 0, 1, 4, 5, 6, 7, 8 },
	HUNTER = { 0, 1, 2, 3, 6, 7, 8, 10, 13, 15, 16, 18 }, ROGUE = { 2, 3, 4, 7, 13, 15, 16, 18 },
	PRIEST = { 4, 10, 15, 19 }, SHAMAN = { 0, 1, 4, 5, 10, 13, 15 }, MAGE = { 7, 10, 15, 19 },
	WARLOCK = { 7, 10, 15, 19 }, DRUID = { 4, 5, 10, 13, 15 },
}
local weaponSet = {}
for class, list in pairs(WEAPONS) do
	weaponSet[class] = {}
	for _, sub in ipairs(list) do weaponSet[class][sub] = true end
end

-- true when this character can use the item (now, or at atLevel: mail and plate come at 40), false when not, nil when
-- the client cannot tell yet.
local function Usable(itemID, atLevel)
	local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
	if not classID then return nil end
	local class = select(2, UnitClass("player"))
	local level = type(atLevel) == "number" and atLevel or UnitLevel("player")
	if classID == 2 then -- weapon
		if subclassID == 20 or subclassID == 14 then return true end -- fishing poles, miscellaneous
		return weaponSet[class] and weaponSet[class][subclassID] or false
	elseif classID == 4 then -- armour
		local own = ARMOR_OF[class]
		if not own or subclassID == 0 or equipLoc == "INVTYPE_CLOAK" then return true end
		if subclassID == ARMOR.shield then return own.shield == true end
		if subclassID >= 7 and subclassID <= 9 then return own.relic == subclassID end
		for _, kind in ipairs(own) do if kind == subclassID then return true end end
		if subclassID == ARMOR.mail and own.mail40 then return level >= 40 end
		if subclassID == ARMOR.plate and own.plate40 then return level >= 40 end
		return false
	end
	return true
end

-- The item's type the way its tooltip says it ("Two-Handed Maces" -> "Mace", "Staves" -> "Staff", "Bows" -> "Bow").
local TYPE_WORD = { Staves = "Staff", ["Fist Weapons"] = "Fist Weapon", Thrown = "Thrown", Miscellaneous = "" }
local function TypeWord(subType)
	if type(subType) ~= "string" or subType == "" then return nil end
	if TYPE_WORD[subType] ~= nil then return TYPE_WORD[subType] ~= "" and TYPE_WORD[subType] or nil end
	local word = subType:gsub("^One%-Handed ", ""):gsub("^Two%-Handed ", "")
	if word:find("s$") and not word:find("ss$") and word ~= "Cloth" then word = word:sub(1, -2) end
	return word
end

local NO_TYPE = { Quest = true, Other = true, Junk = true }

-- What a row says about an item: name, quality, icon, item level, "Slot, Type", whether it is loaded.
local function ItemFacts(item)
	local name, _, quality, itemLevel, _, _, subType, _, equipLoc, icon, _, classID = C_Item.GetItemInfo(item.id)
	local loaded = name ~= nil
	if not loaded then
		itemWatch:Wait(item.id)
		if not itemWatch.failed[item.id] and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, item.id) end
		local _, _, subInstant, locInstant, iconInstant = C_Item.GetItemInfoInstant(item.id)
		subType, equipLoc, icon = subInstant, locInstant, iconInstant
	end
	local slot = equipLoc and equipLoc ~= "" and _G[equipLoc] or nil
	if slot == "" then slot = nil end
	local word = TypeWord(subType)
	if not slot and NO_TYPE[word or ""] then word = nil end -- (the cell says what it is: a quest item, or miscellaneous)
	local parts = {}
	if slot then parts[#parts + 1] = slot end
	if word and word ~= slot then parts[#parts + 1] = word end
	return {
		missing = not loaded and itemWatch.failed[item.id] or nil, -- (asked for, and the client had nothing)
		name = name or item.name or ("item " .. item.id), quality = quality, icon = icon,
		level = (itemLevel and itemLevel > 1) and itemLevel or nil, line = table.concat(parts, ", "), word = word,
		subType = subType, slot = slot, equipLoc = equipLoc, loaded = loaded, quest = classID == 12,
	}
end

--------------------------------------------------------------------------------
-- Filter and search
--------------------------------------------------------------------------------

-- slotOf (optional): the item whose slot the Slot filter reads in place of the item's own (a recipe: what it makes).
local function Passes(item, slotOf)
	if V.filter == "usable" and Usable(item.id) == false then return false end
	if V.filter == "wish" and not Wishes()[item.id] then return false end
	if V.filter == "new" and item.tag ~= "new" then return false end
	if V.slot then
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(slotOf or item.id)
		if not V.slot[equipLoc or ""] then return false end
	end
	return true
end

-- Every item of every instance whose name (or type: "bow") holds the query, with where it drops.
function Loot.Search(query)
	local hits, per = {}, {}
	query = query:lower()
	local order = {}
	local function In(instance, n)
		local data = Data(instance)
		for _, entry in ipairs(data and Roster(data) or {}) do
			for _, item in ipairs(entry.items) do
				local name = (item.name or "") .. "|" .. ((C_Item.GetItemInfo(item.id)) or "")
				local _, _, subType = C_Item.GetItemInfoInstant(item.id)
				local hit = name:lower():find(query, 1, true) ~= nil
					or (type(subType) == "string" and subType:lower():find(query, 1, true) ~= nil)
				if hit and Passes(item) then
					hits[#hits + 1] = { dungeon = instance, entry = entry, item = item }
					per[instance.key] = (per[instance.key] or 0) + 1
					order[instance.key] = n
				end
			end
		end
	end
	for n, dungeon in ipairs(K.G.All()) do In(dungeon, n) end
	for n, raid in ipairs(Loot.Raids()) do In(raid, 1000 + n) end
	-- The character's level first: dungeons in range, then the rest by level; the raids after the dungeons of their level.
	local level = UnitLevel("player")
	local function Rank(d) return (level >= (d.min or 0) and (d.max == 0 or level <= d.max)) and 0 or 1 end
	table.sort(hits, function(a, b)
		local da, db = a.dungeon, b.dungeon
		if da ~= db then
			local ra, rb = Rank(da), Rank(db)
			if ra ~= rb then return ra < rb end
			if (da.min or 0) ~= (db.min or 0) then return (da.min or 0) < (db.min or 0) end
			return order[da.key] < order[db.key]
		end
		if a.entry.index ~= b.entry.index then return a.entry.index < b.entry.index end
		return a.item.id < b.item.id
	end)
	return hits, per
end

--------------------------------------------------------------------------------
-- What an item is worth to you
--------------------------------------------------------------------------------

-- The For me gain of an item for this character: For me's own score
-- (ns.ForMe.ScoreLink - the talent tree's weights, against what is worn in its slot, the whole character's percent),
-- so the numbers are For me's. { pct = the gain when it is an upgrade (+3 % for its slot), else nil; loading = true
-- while the item or a worn one has not loaded; later = needs a higher level } or nil (not gear, no place, not usable).
local function Gain(itemID)
	local forMe = ns.ForMe
	if not (forMe and type(forMe.ScoreLink) == "function") or type(itemID) ~= "number" or itemID <= 0 then return nil end
	local _, link = C_Item.GetItemInfo(itemID)
	if type(link) ~= "string" or not IsPlain(link) then return { loading = true } end
	-- A random-suffix item: this link is the base item, whose stats are not what drops (For me says "stats vary") - no number.
	if type(forMe.TipFacts) == "function" then
		local okTip, tip = pcall(forMe.TipFacts, itemID)
		if okTip and type(tip) == "table" and tip.random then return nil end
	end
	local ok, hit = pcall(forMe.ScoreLink, link)
	if not ok or type(hit) ~= "table" then return nil end
	if hit.loading then return { loading = true } end
	local pct = tonumber(hit.pct)
	return { pct = (pct and IsPlain(pct)) and pct or nil, later = hit.later and true or false }
end
Loot.Gain = Gain

-- "+3.2%" for a gain (For me's words), "-" for none.
local function GainText(pct)
	local forMe = ns.ForMe
	if not pct then return "-" end
	if forMe and forMe.PctText then return forMe.PctText(pct) end
	return ("+%.1f%%"):format(pct)
end
Loot.GainText = GainText

-- The quest items a boss drops for this dungeon's quests (our quest data's targets), each { item, title }.
function Loot.QuestItems(dungeon, entry)
	local out = {}
	if (entry.kind ~= "boss" and entry.kind ~= "rare") or not entry.rec.id then return out end
	if dungeon.raid then return out end
	local seen = {}
	for _, quest in ipairs(K.G.Quests(dungeon)) do
		local data = ns.Data.Quests[quest.key]
		for _, target in ipairs(data and data.targets or {}) do
			if target.item and target.kind == "npc" and target.id == entry.rec.id and not seen[target.item] and K.G.State(quest.key) ~= "done" then
				seen[target.item] = true
				out[#out + 1] = { item = target.item, title = K.G.Title(quest.key) }
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- The window's list: what stands at the right end of an instance's row in this mode
--------------------------------------------------------------------------------

-- Search finds; the run you are on ("2 / 9"); your wishes there; "soon" for a dungeon with no data; else nothing (the
-- levels, or a raid's players, take the column). text, r, g, b.
function Loot.Count(instance)
	if #V.query >= 2 then
		local n = V.perDungeon and V.perDungeon[instance.key] or 0
		if n > 0 then return tostring(n) .. (n == 1 and " item" or " items"), 1, 0.82, 0 end
		return "", 0.62, 0.62, 0.62
	end
	local data = Data(instance)
	if not data then return "soon", 0.62, 0.62, 0.62 end
	local Runs = ns.DungeonRuns
	if Runs and Opt("thisRun") and Runs.Here() == instance.key then
		local killed, total = Runs.Progress(instance.key)
		if killed and total > 0 then return ("%d / %d"):format(killed, total), 1, 1, 1 end
	end
	return "", 0.62, 0.62, 0.62
end

-- Lines for an instance's tooltip in the list: its wishes, the looks you lack, the recipes you can learn.
function Loot.TipLines(instance)
	local data = Data(instance)
	if not data then return end
	local wished = DungeonWished(data, not instance.raid and instance.key or nil)
	if wished > 0 then GameTooltip:AddLine(STAR_MARKUP .. " " .. A.Plural(wished, "item", "items") .. " on your wishlist", 1, 0.82, 0) end
	local looks, seen = 0, {}
	if Opt("lootLooks") then
		for _, entry in ipairs(Roster(data)) do
			for _, item in ipairs(entry.items) do
				if not seen[item.id] then
					seen[item.id] = true
					if NewLook(item.id) then looks = looks + 1 end
				end
			end
		end
	end
	if looks > 0 then GameTooltip:AddLine(A.Plural(looks, "look", "looks") .. " you lack", 1, 0.5, 1) end
	local Recipes = ns.DungeonLootRecipes
	local learn = not instance.raid and Recipes and not K.Closed(instance) and Recipes.Learnable(instance.key) or 0
	if learn > 0 then GameTooltip:AddLine(A.Plural(learn, "recipe", "recipes") .. " you can learn", 1, 1, 1) end
end

-- /spookie gearprobe: whether the client gives item stats, which a "For me" upgrade view needs. Read only: for each
-- worn slot the link, the stat count and its first stats; then one dungeon drop's stats and its delta against the
-- worn item in that slot.
local PROBE_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 15, 16, 17, 18 }
local function StatsText(stats)
	if type(stats) ~= "table" then return tostring(stats) end
	local parts, count = {}, 0
	for name, value in pairs(stats) do
		count = count + 1
		if count <= 4 then parts[#parts + 1] = ("%s=%s"):format(tostring(name):gsub("^ITEM_MOD_", ""):gsub("_SHORT$", ""), tostring(value)) end
	end
	return ("%d: %s"):format(count, table.concat(parts, ", "))
end

function Loot.GearProbe()
	local say = function(text) ns.Print("gearprobe: " .. text) end
	say(("GetItemStats %s, GetItemStatDelta %s"):format(C_Item.GetItemStats and "exists" or "MISSING", C_Item.GetItemStatDelta and "exists" or "MISSING"))
	for _, slot in ipairs(PROBE_SLOTS) do
		local link = GetInventoryItemLink("player", slot)
		if link then
			local ok, stats = pcall(C_Item.GetItemStats, link)
			say(("slot %d %s -> %s"):format(slot, (link:gsub(string.char(124), "!")), ok and StatsText(stats) or ("error " .. tostring(stats))))
		end
	end
	-- One drop: Charlga Razorflank's first item (Razorfen Kraul), or the first item known.
	local item = ns.Data.Loot and ns.Data.Loot.rfk and ns.Data.Loot.rfk.bosses[#ns.Data.Loot.rfk.bosses].items[1]
	if not item then return end
	local _, link = C_Item.GetItemInfo(item.id)
	if not link then
		if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(item.id) end
		say(("item %d not loaded yet - run /spookie probe gear again in a second"):format(item.id))
		return
	end
	local ok, stats = pcall(C_Item.GetItemStats, link)
	say(("drop %s -> %s"):format((link:gsub(string.char(124), "!")), ok and StatsText(stats) or ("error " .. tostring(stats))))
	local _, _, _, equipLoc = C_Item.GetItemInfoInstant(item.id)
	local slot = ({ INVTYPE_WEAPON = 16, INVTYPE_2HWEAPON = 16, INVTYPE_WEAPONMAINHAND = 16, INVTYPE_FINGER = 11, INVTYPE_HEAD = 1 })[equipLoc or ""]
	local worn = slot and GetInventoryItemLink("player", slot)
	if worn and C_Item.GetItemStatDelta then
		local okDelta, delta = pcall(C_Item.GetItemStatDelta, worn, link)
		say(("delta vs slot %d -> %s"):format(slot, okDelta and StatsText(delta) or ("error " .. tostring(delta))))
	end
end

-- For the other files of this view and the harness.
Loot.Roster, Loot.Wings, Loot.Hint, Loot.LevelColor = Roster, Wings, Hint, LevelColor
Loot.Wishes, Loot.WishedIn = Wishes, WishedIn
Loot.WingRange = WING_RANGE
Loot.Usable = Usable
Loot.TopMob, Loot.MobWhere = TopMob, MobWhere
Loot.Byline = Byline
Loot.Opt = Opt
Loot.ItemFacts = ItemFacts
Loot.Passes = Passes
Loot.TypeWord = TypeWord
-- How long things took to come (the last 40 lines, for a report): the user, 2026-12-14, "..." - nothing said what, or how long.
function Loot.Note(text)
	local db = ns.GetDB("dungeons")
	if type(db.loadTrace) ~= "table" then db.loadTrace = {} end
	local trace = db.loadTrace
	trace[#trace + 1] = date("%H:%M:%S") .. " " .. text
	while #trace > 40 do table.remove(trace, 1) end
end

function Loot.SetItemWatch(watch) itemWatch = watch end
