-- Guide > Dungeon loot: the dungeon's recipes (approved 2026-11-14; v4 2026-12-14): an entry of their own after the
-- bosses in the list. Recipes are the dungeon's, not a boss's - Forever's rare crafting recipes drop from any boss of a
-- level band - so they get one list per dungeon, sorted for the character's professions, and a boss's own list keeps
-- only what that boss alone drops.
--   * Data: Data/LootRecipes.lua (data-sources/build-loot-recipes.js), packed; a dungeon's rows are parsed when its
--     list is first asked for. A row: the recipe item, its profession, the item's own required skill, what it
--     teaches, and where it was seen - never a drop chance.
--   * The pane (DungeonLootPane.lua) draws Recipes.View: the filter's menu holds the professions with recipes here (the
--     character's own first and chosen at first, All professions last), the list is grouped "You can learn / Not checked /
--     Needs more skill / Needs a specialisation / Already known", for All one head per profession. A cell: what the
--     recipe makes, or the one boss, mob or chest it comes from, and its skill.
--   * What it claims (review 2026-11-14) - only what is known:
--       "Already known": ns.Professions.IsLearned says so - the profession's own recipe list, read while its window is
--         open with a Professions feature on, else IsSpellKnown's yes.
--       "You can learn": that list was read (ns.Professions.HasReadLine) and the recipe is not in it, the skill is
--         enough, and the recipe item requires no specialisation. Only these count on the head.
--       "Not checked": the skill is enough but the list was never read. Nothing proves that IsSpellKnown answers for
--         recipe spells on Forever, so its no is no answer. The head says what would check them.
--       "Needs a specialisation": the recipe item requires one (Data/LootRecipes.lua specs: Goblin Engineer,
--         Armorsmith, Dragonscale Leatherworking ...), named on the row. No API is proven on Forever to tell which
--         specialisation a character has, so such a recipe is never called learnable.
--       "Needs more skill": the skill number alone.
--   * A recipe the dungeon's bosses share is listed here only: where Data/Loot.lua also holds it on Trash (with a mob
--     and a rate) or on a boss, Loot.Roster leaves it out of that list (ViewItems), so nothing claims a mob or a
--     chance for it.
-- This file draws nothing and listens to nothing but a recipe learned (ns.Professions).
local _, ns = ...

local Recipes = {}
ns.DungeonLootRecipes = Recipes

local K = ns.DungeonFinderKit
local A = K.A
local Loot = ns.DungeonLoot

local NL = string.char(10)
local SEP = "  ·  "
local NONE = {}
-- An item id from 250000 up is Forever's own (data-sources/build-loot.js's rule for the tag "new").
local FOREVER_ID = 250000

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

local items = {} -- item id -> a recipe item's facts, or false (no recipe of the data); filled as asked
local parsed = {} -- dungeon key -> its rows, or false; parsed as asked
-- A row is a table, and a session that walks every dungeon's tab would end up holding all 800: only the rows of the
-- KEEP dungeons asked for last stay parsed (the packed strings are the data; a parse is a fraction of a millisecond).
local KEEP = 3
local recent = {} -- the dungeon keys with parsed rows, the one asked for last at the end
local entries = {} -- dungeon key -> its roster entry (Recipes.Entry), while its rows stay parsed

-- A recipe item of the data: { id, name, line (its profession's skill line), req (the item's own required skill),
-- quality, spell (what it teaches, or nil), made (the item that spell makes, or nil), spec (the name of the
-- specialisation the item requires, or nil; "" when the data has no name for it) }, or nil for any other item.
function Recipes.Item(id)
	local hit = items[id]
	if hit ~= nil then return hit or nil end
	local data = ns.Data.LootRecipes
	local packed = type(data) == "table" and data.items
	local found = false
	if type(packed) == "string" and type(id) == "number" then
		local _, stop = packed:find(NL .. id .. ":", 1, true)
		if stop then
			local line, req, quality, spell, made, spec, name = packed:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(%-?%d+),([^" .. NL .. "]*)", stop + 1)
			if line then
				spell, made, spec = tonumber(spell), tonumber(made), tonumber(spec)
				found = { id = id, name = name, line = tonumber(line), req = tonumber(req), quality = tonumber(quality),
					spell = spell > 0 and spell or nil, made = made > 0 and made or nil }
				if spec ~= 0 then found.spec = type(data.specs) == "table" and data.specs[spec] or "" end
			end
		end
	end
	items[id] = found
	return found or nil
end

-- A dungeon's packed pair { who, rows }, or nil.
local function Packed(key)
	local data = ns.Data.LootRecipes
	local pair = type(data) == "table" and type(data.dungeons) == "table" and key and data.dungeons[key]
	if type(pair) == "table" and type(pair[1]) == "string" and type(pair[2]) == "string" then return pair end
	return nil
end

-- What the data's kind letter lets the list say (Data/LootRecipes.lua's header).
local KIND = { P = "pool", Q = "pool", B = "boss", A = "boss", M = "mob", C = "box", D = "dungeon" }

-- A dungeon's recipe rows, or nil: each { id, name, tag ("new": Forever's own), recipe = Recipes.Item, kind ("pool": the
-- dungeon's bosses share it, no boss claimed; "boss" / "mob" / "box": that one source; "dungeon": several kinds of mob
-- or no name), seen = the names it was seen on, add = a boss's own that Data/Loot.lua lacks }. A row has an item's
-- fields (id, name, tag), so the loot rows, the wishlist and the filter take it as one.
local function NewRow(recipe, kind, seen)
	return { id = recipe.id, name = recipe.name, tag = recipe.id >= FOREVER_ID and "new" or nil, recipe = recipe,
		kind = KIND[kind], seen = seen, add = kind == "A" or nil }
end

function Recipes.Rows(key)
	local hit = parsed[key]
	if hit == false then return nil end
	if not hit then
		local pair = Packed(key)
		if not pair then
			if key then parsed[key] = false end
			return nil
		end
		local who = {}
		for name in pair[1]:gmatch("[^|]+") do who[#who + 1] = name end
		hit = {}
		for id, kind, list in pair[2]:gmatch("(%d+)(%u)([%d,]*)") do
			local recipe = Recipes.Item(tonumber(id))
			if recipe and KIND[kind] then
				local seen = {}
				for n in list:gmatch("%d+") do seen[#seen + 1] = who[tonumber(n)] end
				hit[#hit + 1] = NewRow(recipe, kind, seen)
			end
		end
		parsed[key] = hit
	end
	if recent[#recent] ~= key then
		for i, k in ipairs(recent) do
			if k == key then table.remove(recent, i) break end
		end
		recent[#recent + 1] = key
		while #recent > KEEP do
			-- (Its roster entry goes with it: the entry holds the rows.)
			local old = table.remove(recent, 1)
			parsed[old], entries[old] = nil, nil
		end
	end
	return hit
end

-- The roster entry Dungeon loot's list and pane draw Recipes from (never one of Loot.Roster's: For me and the
-- search walk those), or nil for a dungeon without recipe rows. Kept only while its rows are (Recipes.Rows).
function Recipes.Entry(key)
	local rows = Recipes.Rows(key)
	if not rows or #rows == 0 then return nil end
	local entry = entries[key]
	if not entry or entry.items ~= rows then
		entry = { kind = "recipes", rec = { name = "Recipes" }, items = rows }
		entries[key] = entry
	end
	return entry
end

-- What Loot.Roster shows of one of Data/Loot.lua's lists - a boss's or rare's items (name: its name), or the dungeon's
-- own drops (name nil). Data/Loot.lua itself stays as it is (data-sources/loot-ratchet.js); the view differs in two
-- ways, both from Data/LootRecipes.lua's kinds:
--   Q  a recipe the dungeon's bosses share is left out: Loot.lua has it on Trash under one mob with a rate, or on one
--      boss, and the Recipes list says any boss can drop it. It is listed under Recipes only.
--   A  a recipe that is one boss's own and that Loot.lua lacks comes after that boss's items.
-- A dungeon without such rows gets its lists back as they are; a changed list is made once.
local viewOf = setmetatable({}, { __mode = "k" }) -- a dungeon's loot data -> { add = { [boss name] = rows }, cut = { [item] = true } }, or false
local joined = setmetatable({}, { __mode = "k" }) -- one of Loot.lua's lists -> { n = its length then, list = what the view shows }

-- For the harness: forget what was read (a fixture's data swapped in).
function Recipes.Forget()
	items, parsed, recent, entries = {}, {}, {}, {}
	viewOf, joined = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
end

function Recipes.ViewItems(data, list, name)
	local view = viewOf[data]
	if view == nil then
		view = false
		local key
		for k, d in pairs(ns.Data.Loot or NONE) do if d == data then key = k end end
		local pair = key and Packed(key)
		-- (Only its rows of these two kinds are read: For me and the tree walk every dungeon's roster.)
		if pair and pair[2]:find("[AQ]") then
			view = { add = {}, cut = {} }
			local who = {}
			for text in pair[1]:gmatch("[^|]+") do who[#who + 1] = text end
			for id, kind, n in pair[2]:gmatch("(%d+)([AQ])(%d*)") do
				local recipe, boss = Recipes.Item(tonumber(id)), who[tonumber(n) or 0]
				if kind == "Q" then
					view.cut[tonumber(id)] = true
				elseif recipe and boss then
					view.add[boss] = view.add[boss] or {}
					table.insert(view.add[boss], NewRow(recipe, "A", { boss }))
				end
			end
		end
		viewOf[data] = view
	end
	list = list or {}
	if not view then return list end
	local hit = joined[list]
	if hit and hit.n == #list then return hit.list end
	local add = name and view.add[name]
	local shown, changed = {}, add ~= nil
	for _, item in ipairs(list) do
		if view.cut[item.id] then changed = true else shown[#shown + 1] = item end
	end
	for _, row in ipairs(add or NONE) do shown[#shown + 1] = row end
	if not changed then shown = list end
	joined[list] = { n = #list, list = shown }
	return shown
end

-- How many of the wished items (wishes: item id -> true) are recipes of this dungeon; counted (optional): ids counted
-- so far. The rows are not parsed for it: the tree asks this of every dungeon.
function Recipes.Wished(key, wishes, counted)
	local pair = Packed(key)
	if not pair then return 0 end
	local count = 0
	for id in pairs(wishes) do
		if type(id) == "number" and not (counted and counted[id])
			and (pair[2]:find("^" .. id .. "%u") or pair[2]:find(";" .. id .. "%u")) then
			count = count + 1
			if counted then counted[id] = true end
		end
	end
	return count
end

--------------------------------------------------------------------------------
-- The character: professions, what it knows, what it can learn
--------------------------------------------------------------------------------

-- The character's professions by skill line (ns.Professions.MyProfessions: plain values, gathering ones too).
local function Mine()
	local Prof = ns.Professions
	local out = {}
	for _, prof in ipairs(Prof and Prof.MyProfessions and Prof.MyProfessions() or NONE) do
		if prof.line then out[prof.line] = prof end
	end
	return out
end

-- Whether the character knows a recipe: true, false, or nil when that is not known.
-- ns.Professions.IsLearned reads a recipe's line and spell and nothing else (a record of those two is handed to it:
-- ns.Professions.Recipe(spell) would parse every profession's recipes to find one). Its answer is the profession's own
-- recipe list once that was read (the window opened with a Professions feature on), else IsSpellKnown. Nothing proves
-- that IsSpellKnown answers for recipe spells on Forever, so without a read list only its yes is taken: its no is
-- "not known", never "you do not have it".
local probe = {}
local function Knows(recipe)
	local Prof = ns.Professions
	if not (recipe.spell and Prof and Prof.IsLearned and Prof.HasReadLine) then return nil end
	probe.line, probe.spell = recipe.line, recipe.spell
	if Prof.IsLearned(probe) == true then return true end
	if Prof.HasReadLine(recipe.line) then return false end
	return nil
end

-- What can be said of a recipe for this character:
--   "other"      not one of its professions;
--   "known"      it has the recipe;
--   "spec"       the recipe item requires a specialisation (never called learnable: no API is proven on Forever to
--                tell which specialisation a character has);
--   "low"        its skill is under the item's Requires (the skill number alone says so);
--   "learn"      its profession's recipe list was read, the recipe is not in it, and the skill is enough;
--   "unchecked"  the skill is enough, but the list was never read.
local function State(recipe, mine)
	local prof = mine[recipe.line]
	if not prof then return "other" end
	local knows = Knows(recipe)
	if knows == true then return "known" end
	if recipe.spec then return "spec" end
	if (prof.skill or 0) < recipe.req then return "low" end
	return knows == false and "learn" or "unchecked"
end
function Recipes.State(recipe) return State(recipe, Mine()) end

-- How many of the dungeon's recipes the character can learn now (the banner's count).
function Recipes.Learnable(key)
	if not Packed(key) then return 0 end
	local mine = Mine()
	if next(mine) == nil then return 0 end
	local count = 0
	for _, row in ipairs(Recipes.Rows(key) or NONE) do
		if State(row.recipe, mine) == "learn" then count = count + 1 end
	end
	return count
end

-- A profession's name and icon file (Data/Professions.lua's lines).
local function LineName(line)
	local Prof = ns.Professions
	local info = Prof and Prof.LineInfo and Prof.LineInfo(line)
	if info then return info.name, info.icon and ("Interface\\Icons\\" .. info.icon) or nil end
	return "Profession " .. tostring(line), nil
end

-- The professions with recipes here: { key = skill line, name, icon, n, mine = the character's profession or nil },
-- the character's own first (the higher skill first), the rest by count, then { key = "all", name, n } last.
function Recipes.Professions(key, mine)
	mine = mine or Mine()
	local rows = Recipes.Rows(key) or NONE
	local counts, list = {}, {}
	for _, row in ipairs(rows) do
		local line = row.recipe.line
		if not counts[line] then
			local name, icon = LineName(line)
			counts[line] = { key = line, name = name, icon = icon, n = 0, mine = mine[line] }
			list[#list + 1] = counts[line]
		end
		counts[line].n = counts[line].n + 1
	end
	table.sort(list, function(a, b)
		if (a.mine ~= nil) ~= (b.mine ~= nil) then return a.mine ~= nil end
		if a.mine and b.mine and (a.mine.skill or 0) ~= (b.mine.skill or 0) then return (a.mine.skill or 0) > (b.mine.skill or 0) end
		if a.n ~= b.n then return a.n > b.n end
		return a.name < b.name
	end)
	list[#list + 1] = { key = "all", name = "All professions", n = #rows }
	return list
end

-- The profession chosen per dungeon for this session (a skill line or "all"); none yet: the character's own first
-- profession with recipes here, All professions when it has none of them.
local chosen = {}
function Recipes.Chosen(key, list)
	local want = chosen[key]
	if want then
		for _, prof in ipairs(list) do if prof.key == want then return want end end
	end
	for _, prof in ipairs(list) do if prof.mine then return prof.key end end
	return "all"
end
function Recipes.SetChosen(key, prof) chosen[key] = prof end

-- The list for a chosen profession: heads { head = label, n, key } and rows (Recipes.Rows' records, row.state set) in
-- order. The character's profession: You can learn / Not checked / Needs more skill / Needs a specialisation / Already
-- known; another one: its rows; "all": a head per profession in the profession list's order. Within a group by
-- required skill, then by name. passes(row): the footer's filter (nil: everything).
local STATE_ORDER = { learn = 1, unchecked = 2, low = 3, spec = 4, known = 5, other = 6 }
local GROUPS = { { "learn", "You can learn" }, { "unchecked", false }, { "low", "Needs more skill" }, { "spec", "Needs a specialisation" },
	{ "known", "Already known" } }

-- What would check the recipes of a line that was never read: its window opened once - while a Professions feature is
-- on, for only then is the window's list read (Modules/Professions/Recipes.lua: P.TradeEvents(P.On())).
local function Reading() return ns.Professions and ns.Professions.On and ns.Professions.On() and true or false end
local function UncheckedHead(line)
	if Reading() then return ("Not checked: open %s once"):format((LineName(line))) end
	return "Not checked: the Professions features are off"
end

function Recipes.List(key, profs, prof, mine, passes)
	local out = {}
	local function Of(line)
		local part = {}
		for _, row in ipairs(Recipes.Rows(key) or NONE) do
			if row.recipe.line == line and (not passes or passes(row)) then
				row.state = State(row.recipe, mine)
				part[#part + 1] = row
			end
		end
		table.sort(part, function(a, b)
			if a.state ~= b.state then return STATE_ORDER[a.state] < STATE_ORDER[b.state] end
			if a.recipe.req ~= b.recipe.req then return a.recipe.req < b.recipe.req end
			if a.name ~= b.name then return a.name < b.name end
			return a.id < b.id
		end)
		return part
	end
	if prof ~= "all" then
		local part = Of(prof)
		if mine[prof] then
			for _, group in ipairs(GROUPS) do
				local head
				for _, row in ipairs(part) do
					if row.state == group[1] then
						if not head then
							head = { head = group[2] or UncheckedHead(prof), n = 0, key = "h:" .. group[1] }
							out[#out + 1] = head
						end
						head.n = head.n + 1
						out[#out + 1] = row
					end
				end
			end
		else
			for _, row in ipairs(part) do out[#out + 1] = row end
		end
		return out
	end
	for _, entry in ipairs(profs) do
		if entry.key ~= "all" then
			local part = Of(entry.key)
			if #part > 0 then
				out[#out + 1] = { head = entry.name, n = #part, key = "h:" .. entry.key }
				for _, row in ipairs(part) do out[#out + 1] = row end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Words
--------------------------------------------------------------------------------

-- What a recipe makes, as a loot row says an item ("Hands, Mail"): gear only - for anything else the recipe's own name
-- says it - and "" when the data does not know what it makes.
local function Makes(recipe)
	if not recipe.made then return "" end
	local _, _, subType, equipLoc = C_Item.GetItemInfoInstant(recipe.made)
	local slot = type(equipLoc) == "string" and equipLoc ~= "" and _G[equipLoc] or nil
	if type(slot) ~= "string" or slot == "" then return "" end
	local word = Loot.TypeWord(subType)
	if word and word ~= slot then return slot .. ", " .. word end
	return slot
end

-- Where a row drops, for a tooltip: one or two lines, the first in 0.8 grey, the second in 0.62. Never a chance.
local function WhereLines(row, dungeonName)
	local seen = #row.seen > 0 and ("Seen on " .. table.concat(row.seen, ", ")) or nil
	if row.kind == "pool" then return "Drops from any boss in " .. dungeonName, seen end
	if row.kind == "boss" or row.kind == "mob" then return "Drops from " .. row.seen[1] .. " in " .. dungeonName end
	if row.kind == "box" then return "From " .. row.seen[1] .. " in " .. dungeonName end
	return "Drops in " .. dungeonName, seen
end

-- The specialisation a recipe item requires, as its tooltip names it ("Goblin Engineer").
local function SpecName(recipe) return recipe.spec ~= "" and recipe.spec or "A specialisation" end

-- A boss's own list (DungeonLoot.lua's FillRow): a recipe's profession where an item's type goes - light red when the
-- character cannot learn it (not its profession, or its skill is short: as a type it cannot use), "Already known"
-- after it, the specialisation in its place when the character's own profession needs one for it - or nil for an item
-- that is no recipe of the data. Nothing is said of a recipe that is merely not checked.
function Recipes.TypeLine(itemID)
	local recipe = Recipes.Item(itemID)
	if not recipe then return nil end
	local name = LineName(recipe.line)
	local state = Recipes.State(recipe)
	if state == "other" or state == "low" then return "|cffff7366" .. name .. "|r" end
	if state == "known" then return name .. SEP .. "Already known" end
	if state == "spec" then return SpecName(recipe) end
	return name
end

-- The second line of a recipe's cell (DungeonLootCells.lua): what it makes, or - when that says nothing - the one
-- boss, mob or chest it comes from, in gold.
function Recipes.What(row)
	local makes = Makes(row.recipe)
	if makes ~= "" then return makes end
	if row.kind == "boss" or row.kind == "mob" or row.kind == "box" then return "|cffffd100" .. tostring(row.seen[1]) .. "|r" end
	return ""
end

-- What the Recipes entry shows (DungeonLootPane.lua): the heads and rows of the chosen profession, the professions for
-- the filter's menu, and the chosen one.
function Recipes.View(key)
	local mine = Mine()
	local profs = Recipes.Professions(key, mine)
	local prof = Recipes.Chosen(key, profs)
	return Recipes.List(key, profs, prof, mine, function(row) return Loot.Passes(row, row.recipe.made) end), profs, prof
end

--------------------------------------------------------------------------------
-- A recipe row under the pointer, and its click
--------------------------------------------------------------------------------

-- Blizzard's item tooltip (its own Requires and Already known), then ours: where it drops, the names it was seen on,
-- For me's verdict on what it makes when that is an upgrade. No drop chance: the pool's rates are one or two sightings.
function Recipes.RowTip(row)
	local item = row.item
	local dungeon = Loot.Current()
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(item.id)
	GameTooltip:AddLine(" ")
	if item.tag == "new" then GameTooltip:AddLine("New in Forever", 0.35, 0.9, 0.35) end
	local first, second = WhereLines(item, dungeon and dungeon.name or "this dungeon")
	GameTooltip:AddLine(first, 0.8, 0.8, 0.8, true)
	if second then GameTooltip:AddLine(second, 0.62, 0.62, 0.62, true) end
	-- Not checked: why, and what would check it.
	if item.state == "unchecked" then
		local profession = LineName(item.recipe.line)
		GameTooltip:AddLine(Reading() and ("Not checked: open your %s window once to see which of these you have."):format(profession)
			or ("Not checked: your recipes are read from the %s window, and only while a Professions feature is on."):format(profession),
			0.62, 0.62, 0.62, true)
	end
	local gain = item.recipe.made and Loot.Gain(item.recipe.made)
	if gain and gain.pct then
		local ink = ns.ForMe and ns.ForMe.GainInk and ns.ForMe.GainInk(gain.pct) or { 0.12, 1, 0 }
		GameTooltip:AddLine(("For me: what it makes is %s for you%s"):format(Loot.GainText(gain.pct), gain.later and " (at a higher level)" or ""),
			ink[1], ink[2], ink[3], true)
	end
	if Loot.Wishes()[item.id] then GameTooltip:AddLine("On your wishlist", 1, 0.82, 0) end
	local Prof = ns.Professions
	local opens = item.recipe.spell and ns.Recipes and ns.Recipes.OpenRecipe and Prof and Prof.WindowOn and Prof.WindowOn()
	GameTooltip:AddLine((opens and ("Click: open it in Recipes" .. SEP) or "") .. "Shift: link", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

-- Shift-click links the recipe; a click opens it in the Recipes window (Modules/Professions/Recipes.lua, our own
-- window) while that window is on.
function Recipes.RowClick(row, button)
	local item = row.item
	if not item or button ~= "LeftButton" then return end
	if IsModifiedClick and IsModifiedClick("CHATLINK") then
		local _, link = C_Item.GetItemInfo(item.id)
		if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link)
		elseif not link and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, item.id) end
		return
	end
	local Prof = ns.Professions
	if item.recipe.spell and ns.Recipes and ns.Recipes.OpenRecipe and Prof and Prof.WindowOn and Prof.WindowOn() then
		ns.Recipes.OpenRecipe(item.recipe.spell)
	end
end

--------------------------------------------------------------------------------
-- For me (DungeonsFinderForMe.lua): where the recipe of a crafted piece drops
--------------------------------------------------------------------------------

-- The data's recipe item for a recipe spell (the items read once, when For me first asks).
local bySpell
local function ItemOfSpell(spell)
	if not bySpell then
		bySpell = {}
		local data = ns.Data.LootRecipes
		local packed = type(data) == "table" and data.items
		if type(packed) == "string" then
			for id, taught in packed:gmatch(NL .. "(%d+):%d+,%d+,%d+,(%d+),") do
				taught = tonumber(taught)
				if taught > 0 and not bySpell[taught] then bySpell[taught] = tonumber(id) end
			end
		end
	end
	return bySpell[spell]
end

-- Where a profession recipe (ns.Professions' record) drops: { dungeon, index (in the dungeon list), item (the recipe
-- item), text ("Recipe drops from any boss in Zul'Farrak") } for the open dungeon that suits the character's level
-- best - one in its range first, then the lower one - or nil when no dungeon drops it.
function Recipes.DropOf(recipe)
	local id = type(recipe) == "table" and ((recipe.recipeItem and Recipes.Item(recipe.recipeItem) and recipe.recipeItem)
		or (recipe.spell and ItemOfSpell(recipe.spell))) or nil
	if not id then return nil end
	-- A recipe item that requires a specialisation: nothing is said (whether the character can use the drop is not known).
	local item = Recipes.Item(id)
	if not item or item.spec then return nil end
	local level = UnitLevel("player")
	local best, bestIndex, bestRank
	for index, dungeon in ipairs(K.G.All()) do
		local pair = dungeon.key and not K.Closed(dungeon) and ns.Data.Loot and ns.Data.Loot[dungeon.key] and Packed(dungeon.key)
		if pair and (pair[2]:find("^" .. id .. "%u") or pair[2]:find(";" .. id .. "%u")) then
			local min, max = dungeon.min or 0, dungeon.max or 0
			local rank = ((level >= min and (max == 0 or level <= max)) and 0 or 1000) + min
			if not bestRank or rank < bestRank then best, bestIndex, bestRank = dungeon, index, rank end
		end
	end
	if not best then return nil end
	local text = "Recipe drops in " .. best.name
	for _, row in ipairs(Recipes.Rows(best.key) or NONE) do
		if row.id == id then
			if row.kind == "pool" then text = "Recipe drops from any boss in " .. best.name
			elseif row.kind == "boss" or row.kind == "mob" then text = "Recipe drops from " .. row.seen[1] .. " in " .. best.name
			elseif row.kind == "box" then text = "Recipe is in " .. row.seen[1] .. " in " .. best.name end
		end
	end
	return { dungeon = best, index = bestIndex, item = id, text = text }
end

-- A recipe learned while the list shows (ns.Professions hears it only while one of its features is on): in place.
if ns.Professions and ns.Professions.Listen then
	ns.Professions.Listen("learned", function()
		local panel = K.OpenPanel()
		local lp = panel and panel.loot
		if lp and lp:IsVisible() then Loot.Redraw(panel, "quiet") end
	end)
end
