-- Training: our own renderer for the two tabs in Blizzard's spellbook (Training, Weapon skills). Spec:
-- docs/design-audit/2026-09-28-training-v2.md, mockup docs/mockups/training-v2.html.
-- The data is What's Training's (Vendor/WhatsTraining: spellListData, the weapon wrappers, priceRows, the ignore
-- store); the page is ours:
--   * sections by trainer visit: Learn now, Needs something first, At level N (the next two levels that bring
--     spells), Later (every further level as its own line that unfolds), then pet abilities and hidden spells
--   * a money line inside Learn now where the player's coin runs out; rows below it show their cost in red
--   * one word in the change column: "Rank 3" for a rank, "New" for a spell you do not have (the tooltip says more)
--   * ranks behind one missing talent fold into one row; missing spells are named on the row
--   * weapon skills grouped by city, nearest first (SpookieUI's arrow measures the way), then later levels and a
--     strip of known skills
-- Built from pooled frames: a redraw only fills them in. No motion: Blizzard's spellbook does not animate its lists.

local _, ns = ...
local wt = ns.WT
local Guard = ns.Guard("training")

local Page = {}
ns.TrainingPage = Page

local format, floor, sort, wipe, tconcat = string.format, math.floor, table.sort, wipe, table.concat
local issecretvalue = issecretvalue or function() return false end

-- Heights (UI units) of what the page is made of.
local HEADING, ROW, MONEY, LEVEL, KNOWN, GAP, NOTE = 40, 28, 22, 32, 34, 12, 28
local INDENT = 24 -- rows unfolded under a Later line
local STRIP_X, STRIP_ICON, STRIP_GAP = 124, 22, 5
local KNOWN_ICON, KNOWN_GAP = 24, 10
local COST_WIDTH = 96
local TOP, BOTTOM = -58, 46 -- the scroll area inside a page: below the title, above the footer

-- Ink on parchment (DESIGN.md 2, "In the game").
local INK = {
	ink = { 0.19, 0.12, 0.06 }, muted = { 0.35, 0.27, 0.19 }, hi = { 0.55, 0.35, 0.08 },
	green = { 0.10, 0.38, 0.05 }, amber = { 0.45, 0.25, 0.02 }, blue = { 0.08, 0.22, 0.50 },
	later = { 0.30, 0.10, 0.05 }, red = { 0.55, 0.12, 0.05 },
}
local HEX = {}
for key, c in pairs(INK) do
	HEX[key] = format("|cff%02x%02x%02x", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5))
end
local function Paint(key, text) return HEX[key] .. text .. "|r" end
Page.INK, Page.Paint = INK, Paint

local DOT = Paint("muted", " · ")
local GREEN = { 0.1, 1, 0.1 }
-- The fold marker: a thin arrow in ink (the same art the options menu folds with), right when closed, down when open.
local CHEVRON = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local chevronOpen = {} -- fold key -> open as last drawn, so a change turns the arrow instead of jumping
local EMPTY = {}

local function Coin(amount) return C_CurrencyInfo.GetCoinTextureString(amount or 0) end
local function Count(n, one, many) return format(n == 1 and one or many, n) end

-- The player's money, or nil while the client hides it.
-- The player's money, or nil while it is a secret.
local function PlayerMoney()
	return ns.Plain(GetMoney(), "number")
end

local drawing = false -- a redraw hides and re-shows pooled frames; the tooltip under the cursor stays
local function hideTooltip(self)
	if not drawing and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end

-- Settings live in the Training module's saved table (TrainingTab hands it over); nil means the default.
local function Settings() return Page.GetSettings and Page.GetSettings() or EMPTY end

--------------------------------------------------------------------------------
-- Places: class trainers and weapon masters for SpookieUI's arrow
--------------------------------------------------------------------------------

-- One place table per trainer for the whole session, so the arrow's target can be recognised by identity.
local classPlaces, masterPlaces, zoneNames = {}, {}, {}

local function Yards(place)
	if not (place and ns.Nav and ns.Nav.Measure) then return nil end
	local ok, distance = pcall(ns.Nav.Measure, place)
	if ok and type(distance) == "number" and not issecretvalue(distance) then return distance end
end

function Page.Tracked(place)
	local target = place and ns.Nav and ns.Nav.GetTarget and ns.Nav.GetTarget()
	return target ~= nil and target == place
end

local function ZoneName(zone)
	local name = zoneNames[zone]
	if name == nil then
		name = C_Map.GetAreaInfo(zone) or false
		if name then zoneNames[zone] = name end
	end
	return name or nil
end

-- The continent's own map, found by walking up from the map the player is on; nil on another continent.
local function ContinentMap(continent)
	local mapID = C_Map.GetBestMapForUnit("player")
	for _ = 1, 10 do
		local info = mapID and C_Map.GetMapInfo(mapID)
		if not info then return nil end
		if info.mapType == Enum.UIMapType.Continent then
			return ns.Nav.MapContinent(mapID) == continent and mapID or nil
		end
		mapID = info.parentMapID
	end
end

-- The city (or zone) a place lies in: the weapon masters' cities first, else the zone map under that point of the
-- continent. A nil answer (a map not loaded yet, the player on another continent) is asked again next time.
function Page.PlaceCity(place)
	if not place then return nil end
	if place.city then return place.city end
	local city
	for _, mapID in pairs(wt.zoneUiMapIds or EMPTY) do
		if ns.Nav.PlaceOnMap(place, mapID) then
			local info = C_Map.GetMapInfo(mapID)
			city = info and info.name
			if city then break end
		end
	end
	if not city and place.c then
		local continentMap = ContinentMap(place.c)
		local x, y
		if continentMap then x, y = ns.Nav.PlaceOnMap(place, continentMap) end
		if x then
			local info = C_Map.GetMapInfoAtPosition(continentMap, x, y)
			city = info and info.name
		end
	end
	place.city = city
	return city
end

-- The nearest trainer of the player's class, from the map data (Data/POI.lua). Same continent first by distance;
-- with none there, the first of the player's side (the route planner finds the way across). The data's note is the
-- English class name, made from the class file name (HUNTER -> Hunter) so other client languages match too.
local trainerZone, trainerCached
function Page.ClassTrainer()
	local zone = GetZoneText and GetZoneText() or ""
	if trainerZone == zone and trainerCached ~= nil then return trainerCached or nil end
	trainerZone = zone
	trainerCached = Page.FindClassTrainer() or false
	return trainerCached or nil
end

function Page.FindClassTrainer()
	local classFile = select(2, UnitClass("player")) or ""
	local myClass = classFile:sub(1, 1) .. classFile:sub(2):lower()
	local side = UnitFactionGroup("player") == "Alliance" and "A" or "H"
	local best, bestDistance, fallback
	for _, entry in ipairs(ns.Data.POI and ns.Data.POI.class or EMPTY) do
		if entry[7] == myClass and (entry[2] == "N" or entry[2] == side) then
			local place = classPlaces[entry]
			if not place then
				place = { c = entry[3], wx = entry[4], wy = entry[5], wz = entry[6], title = entry[1], note = (UnitClass("player")) .. " trainer" }
				place.npc = { name = entry[1], role = place.note, icon = "Interface\\Minimap\\Tracking\\Class" } -- the target button near it (Modules/Guide/Rares.lua)
				classPlaces[entry] = place
			end
			local distance = Yards(place)
			if distance and (not bestDistance or distance < bestDistance) then best, bestDistance = place, distance end
			fallback = fallback or place
		end
	end
	return best or fallback
end

-- A weapon master's place: the world position from the map data (profession trainers noted "Weapon Master", by
-- name), else the imported table's map coordinates.
local function MasterPlace(trainer)
	local place = masterPlaces[trainer.npc]
	if place ~= nil then return place or nil end
	for _, entry in ipairs(ns.Data.POI and ns.Data.POI.profession or EMPTY) do
		if entry[7] == "Weapon Master" and entry[1] == trainer.name then
			place = { c = entry[3], wx = entry[4], wy = entry[5], wz = entry[6] }
			break
		end
	end
	local mapID = wt.zoneUiMapIds and wt.zoneUiMapIds[trainer.zone]
	if not place and mapID and trainer.x and trainer.y then place = { mapID = mapID, x = trainer.x / 100, y = trainer.y / 100 } end
	if place then
		place.title, place.note, place.city = trainer.name, "Weapon Master", ZoneName(trainer.zone)
		-- The NPC: its id for the tooltip's "Teaches you", its name for the target button near it (Modules/Guide/Rares.lua).
		place.npc = { name = trainer.name, id = trainer.npc, role = "Weapon Master", icon = "Interface\\Icons\\INV_Sword_04" }
	end
	masterPlaces[trainer.npc] = place or false
	return place
end

local function Trainers(id)
	local data = wt.WeaponSkills and wt.WeaponSkills[id]
	return data and data.trainers[wt.playerFaction] or EMPTY
end

-- Distances measured once per build.
local distances = {}
local function Distance(place)
	if not place then return math.huge end
	local known = distances[place]
	if known == nil then
		known = Yards(place) or math.huge
		distances[place] = known
	end
	return known
end

-- Point the arrow at a place, or take it away when it already points there.
function Page.PointAt(place)
	if not place then return end
	if not wt.arrowOn() then
		ns.Print(ns.Nav and ns.Nav.ArrowOffText and ns.Nav.ArrowOffText("your trainer") or "the arrow is off.")
		return
	end
	PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
	if Page.Tracked(place) then ns.Nav.Clear() else ns.Nav.SetTarget(place) end
	if Page.OnChange then Page.OnChange() end
end

-- The weapon skills you can learn now that a master teaches, as "A, B and C".
local weaponAvail = {}
local function Teaches(npc)
	local names = {}
	for _, skill in ipairs(weaponAvail) do
		for _, trainer in ipairs(Trainers(skill.id)) do
			if trainer.npc == npc then names[#names + 1] = skill.name break end
		end
	end
	return #names > 0 and tconcat(names, ", ") or nil
end

function Page.TrainerTooltip(owner, place)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(place.title, 1, 1, 1)
	if place.note then GameTooltip:AddLine(place.note, 0.8, 0.8, 0.8) end
	local city, yards = Page.PlaceCity(place), Yards(place)
	yards = yards and format("%d yards", floor(yards + 0.5))
	local where = city and yards and (city .. " · " .. yards) or city or yards
	if where then GameTooltip:AddLine(where, 0.8, 0.8, 0.8) end
	local teaches = place.npc and place.npc.id and Teaches(place.npc.id)
	if teaches then GameTooltip:AddLine(format("Teaches you %s", teaches), 1, 1, 1, true) end
	if wt.arrowOn() then
		GameTooltip:AddLine(Page.Tracked(place) and "Click: stop guiding" or "Click: guide me", GREEN[1], GREEN[2], GREEN[3])
	else
		GameTooltip:AddLine("Turn on the arrow (Map & guide) to point it here.", 0.6, 0.6, 0.6, true)
	end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Spell facts
--------------------------------------------------------------------------------

-- The data file's entries by id: requiredIds and requiredTalentId are not in the cached spell info.
local raw
local function Raw(id)
	if not raw then
		raw = {}
		for _, list in pairs(wt.SpellsByLevel or EMPTY) do
			for _, spell in ipairs(list) do raw[spell.id] = spell end
		end
	end
	return raw[id]
end

local function RankOf(spell)
	local subText = spell.subText
	return type(subText) == "string" and tonumber(subText:match("%d+")) or nil
end

-- The highest rank of the same spell the player knows, below this one (Cache.lua groups ranks by name): its rank
-- number and spell id.
local function KnownRank(spell)
	local ranks = spell.tooltipType == "spell" and wt:AllRanks(spell.id)
	if not ranks then return nil end
	local best, bestId
	for _, id in ipairs(ranks) do
		local other = id ~= spell.id and wt:SpellInfo(id)
		if other and other.level and spell.level and other.level < spell.level and wt.isAbilityKnown(id) then
			local rank = RankOf(other)
			if rank and (not best or rank > best) then best, bestId = rank, id end
		end
	end
	return best, bestId
end

-- Wave 3 rank gains (Ranks.lua): "+50% damage" of this rank over the one you know; nil while its text loads (the tab
-- is drawn again when it arrives) or with Rank gains off.
local function Gain(spell, knownId)
	if not (knownId and spell.tooltipType == "spell") or Settings().gains == false then return nil end
	local Ranks = ns.TrainingRanks
	return Ranks and Ranks.Gain(spell.id, knownId) or nil
end
Page.Gain = Gain

-- The change column: one short word, "New" or the rank you get ("Rank 3"), so it never runs into the cost (the user,
-- 2026-11-06: "..." was cut). The rank it replaces and its gain ("+50% damage") are in the row's tooltip.
-- Returns the text, the known rank, the gain.
local function Change(spell)
	local rank = RankOf(spell)
	local known, knownId = KnownRank(spell)
	local gain = known and Gain(spell, knownId)
	if rank and (known or rank > 1) then return format("Rank %d", rank), known, gain end
	if not rank and known then return format("Rank %d", known + 1), known, gain end
	return Paint("green", "New"), known
end

local function SpellName(id)
	local name = C_Spell.GetSpellName(id)
	if type(name) == "string" and not issecretvalue(name) then return name end
	local info = wt:SpellInfo(id)
	return info and info.name or ("spell " .. id)
end

--------------------------------------------------------------------------------
-- The model: a flat list of items, each drawn by one pooled frame. Tables are reused from build to build.
--------------------------------------------------------------------------------

local items, count = {}, 0
local currentGroup -- the fold the items being added belong to ("later", "lvl26", "pet", "needs"), for the reveal
local function Add(kind, height)
	count = count + 1
	local item = items[count]
	if item then wipe(item) else item = {} items[count] = item end
	item.kind, item.height, item.group = kind, height, currentGroup
	return item
end

local function Heading(title, color, meta)
	if count > 0 then Add("gap", GAP) end
	local item = Add("heading", HEADING)
	item.title, item.color, item.meta = title, color, meta
	return item
end

local function Note(text)
	local item = Add("note", NOTE)
	item.text = text
	return item
end

local function SpellRow(spell, change, cost, red)
	local item = Add("row", ROW)
	item.spell, item.change, item.cost, item.red = spell, change, cost, red
	return item
end

-- Session-only fold state: the Later part, each Later level, the pet part.
local open = { later = true, pet = false, needs = false }
local revealGroup -- the fold just opened: its items fade in on the next draw
local levelOpen = {}

-- Reused lists.
local available, ordered, missing, pets, hidden = {}, {}, {}, {}, {}
local levelSpells, levelList = {}, {}
local folds, foldCount = {}, 0

local function ByCost(a, b)
	if a.cost ~= b.cost then return a.cost < b.cost end
	if a.level ~= b.level then return a.level < b.level end
	return a.name < b.name
end

local function AddToLevel(spell)
	local list = levelSpells[spell.level]
	if not list then list = {} levelSpells[spell.level] = list end
	if #list == 0 then levelList[#levelList + 1] = spell.level end
	list[#list + 1] = spell
end

local function ClearLevels()
	for _, list in pairs(levelSpells) do wipe(list) end
	wipe(levelList)
end

local function Fold(talentId, spell)
	for i = 1, foldCount do
		local fold = folds[i]
		if fold.talentId == talentId and fold.name == spell.name then return fold end
	end
	foldCount = foldCount + 1
	local fold = folds[foldCount]
	if fold then wipe(fold.spells) else fold = { spells = {} } folds[foldCount] = fold end
	fold.talentId, fold.name, fold.minLevel, fold.minRank, fold.maxRank = talentId, spell.name, nil, nil, nil
	return fold
end

local function LevelMeta(level, n, cost, playerLevel, one, many)
	return Paint("muted", Count(level - playerLevel, "in %d level", "in %d levels")) .. DOT .. Count(n, one, many) .. DOT .. Coin(cost)
end

local function SumCost(list)
	local total = 0
	for _, spell in ipairs(list) do total = total + (spell.cost or 0) end
	return total
end

-- Rows for one level (At level N, or a Later level unfolded).
local function LevelRows(list, indent)
	for _, spell in ipairs(list) do
		local change, known, gain = Change(spell)
		local item = SpellRow(spell, change, Coin(spell.cost))
		item.indent, item.replaces, item.gain = indent, known, gain
	end
end

local function BuildSpells(playerLevel)
	wipe(available) wipe(ordered) wipe(missing) wipe(pets) wipe(hidden)
	ClearLevels()
	foldCount = 0
	local key
	for _, entry in ipairs(wt.spellListData) do
		if entry.isHeader then
			key = entry.key or wt.PET_KEY -- a Warlock's tome families come as sub-headers without a key
		elseif entry.quest then -- taught by a quest, not the trainer (What's Training 11.4.11 QuestSpells.lua): not listed
		elseif key == wt.AVAILABLE_KEY then available[#available + 1] = entry
		elseif key == wt.MISSINGREQS_KEY or key == wt.MISSINGTALENT_KEY then missing[#missing + 1] = entry
		elseif key == wt.NEXTLEVEL_KEY or key == wt.NOTLEVEL_KEY then AddToLevel(entry)
		elseif key == wt.PET_KEY then pets[#pets + 1] = entry
		elseif key == wt.IGNORED_KEY or key == wt.IGNORED_PET_KEY then hidden[#hidden + 1] = entry
		end
	end
	sort(levelList)
	Page.hidden = #hidden

	local settings = Settings()
	local nothing = #available == 0 and #missing == 0 and #levelList == 0 and #pets == 0
		and not (settings.showHidden and #hidden > 0)
	if nothing then
		if wt.filter ~= "" then Note(format("No spell matches \226\128\156%s\226\128\157.", wt.filter))
		else Note("You know everything your trainer teaches.") end
		return
	end

	-- Learn now, with the money line where the player's coin runs out.
	if #available > 0 then
		for i, spell in ipairs(available) do ordered[i] = spell end
		if settings.learnOrder == "cost" then sort(ordered, ByCost) end
		local total, money, running, lineAt = SumCost(ordered), PlayerMoney(), 0, nil
		for i, spell in ipairs(ordered) do
			running = running + (spell.cost or 0)
			if money and not lineAt and running > money then lineAt = i end
		end
		Heading("Learn now", "green", Count(#ordered, "%d spell", "%d spells") .. DOT .. Coin(total))
		for i, spell in ipairs(ordered) do
			if i == lineAt and lineAt > 1 then -- not even the first affordable: the red costs say it, no line above them
				local item = Add("money", MONEY)
				item.text = format("Can't afford yet · need %s more", Coin(total - money))
			end
			local change, known, gain = Change(spell)
			local row = SpellRow(spell, change, Coin(spell.cost), lineAt and i >= lineAt)
			row.replaces, row.gain = known, gain
		end
	elseif wt.filter == "" and levelList[1] then
		Heading("Learn now", "green", format("Next training at level %d", levelList[1]))
		Note(format("Nothing new until level %d.", levelList[1]))
	end

	-- At level N: the next two levels that bring spells.
	for index = 1, math.min(2, #levelList) do
		local level = levelList[index]
		local list = levelSpells[level]
		Heading(format("At level %d", level), "blue", LevelMeta(level, #list, SumCost(list), playerLevel, "%d spell", "%d spells"))
		LevelRows(list, 0)
	end

	-- Later: every further level as its own line, each unfolding to its rows.
	if #levelList > 2 then
		local total = 0
		for index = 3, #levelList do total = total + #levelSpells[levelList[index]] end
		local heading = Heading("Later", "later", Paint("muted", format("to level %d", levelList[#levelList])) .. DOT .. Count(total, "%d spell", "%d spells"))
		heading.toggle, heading.open, heading.pageBreak = "later", open.later, true
		if open.later then
			for index = 3, #levelList do
				local level = levelList[index]
				local list = levelSpells[level]
				currentGroup = "later"
				local line = Add("level", LEVEL)
				line.level, line.spells, line.open = level, list, levelOpen[level] == true
				line.meta = Count(#list, "%d spell", "%d spells") .. DOT .. Coin(SumCost(list))
				if line.open then
					currentGroup = "lvl" .. level
					LevelRows(list, INDENT)
				end
			end
			currentGroup = nil
		end
	end

	-- Needs something first: at the end and folded (the user, 2026-09-28: a big part at the top with reasons cut
	-- off). A missing spell is named ("..."); the ranks behind a talent say "Talent" - the row's
	-- name already says which.
	local needs = 0
	for _, spell in ipairs(missing) do
		local data = Raw(spell.id)
		local talentId = data and data.requiredTalentId
		if talentId and not wt.isAbilityKnown(talentId) then
			local fold = Fold(talentId, spell)
			if #fold.spells == 0 then needs = needs + 1 end
			fold.spells[#fold.spells + 1] = spell
			local rank = RankOf(spell)
			if rank then
				fold.minRank = math.min(fold.minRank or rank, rank)
				fold.maxRank = math.max(fold.maxRank or rank, rank)
			end
			fold.minLevel = math.min(fold.minLevel or spell.level, spell.level)
		else
			needs = needs + 1
		end
	end
	if needs > 0 then
		local heading = Heading("Needs something first", "amber", Count(needs, "%d spell", "%d spells"))
		heading.toggle, heading.open = "needs", open.needs
		if open.needs then
			currentGroup = "needs"
			for _, spell in ipairs(missing) do
				local data = Raw(spell.id)
				local talentId = data and data.requiredTalentId
				if not (talentId and not wt.isAbilityKnown(talentId)) then
					local reason
					for _, requiredId in ipairs(data and data.requiredIds or EMPTY) do
						if not wt.isAbilityKnown(requiredId) then reason = format("Learn %s first", SpellName(requiredId)) break end
					end
					local item = SpellRow(spell, Paint("amber", reason or "Something first"), Coin(spell.cost))
					item.reason = reason
				end
			end
			for i = 1, foldCount do
				local fold = folds[i]
				local first = fold.spells[1]
				local ranks = ""
				if fold.minRank and fold.maxRank and fold.maxRank > fold.minRank then
					ranks = Paint("muted", format(" Ranks %d\226\128\147%d", fold.minRank, fold.maxRank))
				elseif fold.minRank then
					ranks = Paint("muted", format(" Rank %d", fold.minRank))
				end
				local reason = format("Needs the %s talent", SpellName(fold.talentId))
				local item = SpellRow(first, Paint("amber", "Talent"), Paint("muted", format("from level %d", fold.minLevel)))
				item.name, item.reason, item.foldSpells = first.name .. ranks, reason, fold.spells
			end
			currentGroup = nil
		end
	end

	-- Pet abilities (Beast Training ranks, a Warlock's tomes): folded until asked for.
	if #pets > 0 then
		local heading = Heading("Pet abilities", "later", Count(#pets, "%d spell", "%d spells"))
		heading.toggle, heading.open = "pet", open.pet
		if open.pet then
			currentGroup = "pet"
			for _, spell in ipairs(pets) do
				local where = format("Level %d", spell.level)
				if spell.localFamily then where = spell.localFamily .. DOT .. where end
				SpellRow(spell, where, Coin(spell.cost), false)
			end
			currentGroup = nil
		end
	end

	if settings.showHidden and #hidden > 0 then
		Heading("Hidden", "muted", Count(#hidden, "%d spell", "%d spells"))
		for _, spell in ipairs(hidden) do
			SpellRow(spell, Paint("muted", format("Level %d", spell.level)), Coin(spell.cost)).hiddenRow = true
		end
	end
end

--------------------------------------------------------------------------------
-- Weapon skills
--------------------------------------------------------------------------------

local weaponKnown, weaponHidden = {}, {}
local cityPool, cities = {}, {}

local function ByWeaponOrder(a, b)
	local orderA, orderB = a.weaponOrder or 999, b.weaponOrder or 999
	if orderA ~= orderB then return orderA < orderB end
	return a.name < b.name
end

local function ByDistance(a, b)
	if a.distance ~= b.distance then return a.distance < b.distance end
	return a.name < b.name
end

local function Matches(skill)
	return wt.filter == "" or (skill.searchText and skill.searchText:find(wt.filter, 1, true)) ~= nil
end

-- The nearest master teaching a skill, and his distance.
local function NearestMaster(skill, zone)
	local best, bestDistance = nil, math.huge
	for _, trainer in ipairs(Trainers(skill.id)) do
		if not zone or trainer.zone == zone then
			local distance = Distance(MasterPlace(trainer))
			if not best or distance < bestDistance then best, bestDistance = trainer, distance end
		end
	end
	return best, bestDistance
end

-- " · also Undercity": the other cities that teach a skill, or "".
local function Elsewhere(skill, zone)
	local names, seen = {}, {}
	for _, trainer in ipairs(Trainers(skill.id)) do
		if trainer.zone ~= zone and not seen[trainer.zone] then
			seen[trainer.zone] = true
			names[#names + 1] = ZoneName(trainer.zone) or "?"
		end
	end
	return #names > 0 and (DOT .. Paint("muted", "also " .. tconcat(names, ", "))) or ""
end

-- "Sayoc or Hanashi" (the masters in this city), then the other cities that teach it.
local function TeacherText(skill, zone)
	local here, seen = {}, {}
	for _, trainer in ipairs(Trainers(skill.id)) do
		if trainer.zone == zone and not seen[trainer.name] then
			seen[trainer.name] = true
			here[#here + 1] = trainer.name
		end
	end
	return tconcat(here, wt.L.OR) .. Elsewhere(skill, zone)
end

-- "Archibald, Undercity": the nearest master and his city.
local function NearestText(skill, withElsewhere)
	local trainer = NearestMaster(skill)
	if not trainer then return "" end
	local text = trainer.name .. Paint("muted", ", " .. (ZoneName(trainer.zone) or "?"))
	return withElsewhere and (text .. Elsewhere(skill, trainer.zone)) or text
end

local function WeaponRow(skill, teacher, red)
	local item = SpellRow(skill, teacher, Coin(skill.cost), red)
	item.weapon = true
	return item
end

local function BuildWeapons(playerLevel)
	wipe(weaponAvail) wipe(weaponKnown) wipe(weaponHidden) wipe(cities)
	for _, city in pairs(cityPool) do wipe(city.skills) end
	ClearLevels()
	local header, headerDistance = nil, math.huge
	for id, skill in pairs(wt.weaponWrapperById or EMPTY) do
		-- the nearest master of any of the class's skills stands in the header when nothing is left to learn
		local trainer, distance = NearestMaster(skill)
		if trainer and distance < headerDistance then header, headerDistance = MasterPlace(trainer), distance end
		if Matches(skill) then
			if skill.isKnown then weaponKnown[#weaponKnown + 1] = skill
			elseif wt.weaponIgnoredIds and wt.weaponIgnoredIds[id] then weaponHidden[#weaponHidden + 1] = skill
			elseif (skill.level or 1) > playerLevel then AddToLevel(skill)
			else weaponAvail[#weaponAvail + 1] = skill
			end
		end
	end
	sort(weaponAvail, ByWeaponOrder)
	sort(weaponKnown, ByWeaponOrder)
	sort(weaponHidden, ByWeaponOrder)
	sort(levelList)
	for _, level in ipairs(levelList) do sort(levelSpells[level], ByWeaponOrder) end
	Page.hidden = #weaponHidden

	local settings = Settings()
	local showKnown = SpookieWT_ShowKnownWeaponSkills and #weaponKnown > 0
	if #weaponAvail == 0 and #levelList == 0 and not showKnown and not (settings.showHidden and #weaponHidden > 0) then
		Page.header = header
		if wt.filter ~= "" then Note(format("No skill matches \226\128\156%s\226\128\157.", wt.filter))
		else Note("You know every weapon skill your trainers teach.") end
		return
	end

	local money = PlayerMoney()
	if SpookieWT_WeaponGrouping == "weaponskill" then
		-- By skill: one list, each with its nearest master.
		if #weaponAvail > 0 then
			Heading("Learn now", "green", Count(#weaponAvail, "%d skill", "%d skills") .. DOT .. Coin(SumCost(weaponAvail)))
			for _, skill in ipairs(weaponAvail) do
				WeaponRow(skill, NearestText(skill, true), money and skill.cost > money)
			end
			local first = NearestMaster(weaponAvail[1])
			if first then header = MasterPlace(first) end
		end
	else
		-- By city, nearest first: each skill under the nearest city that teaches it.
		for _, skill in ipairs(weaponAvail) do
			local trainer = NearestMaster(skill)
			if trainer then
				local city = cityPool[trainer.zone]
				if not city then city = { skills = {}, masters = {} } cityPool[trainer.zone] = city end
				if #city.skills == 0 then
					cities[#cities + 1] = city
					wipe(city.masters)
					city.zone, city.name, city.distance, city.nearest = trainer.zone, ZoneName(trainer.zone) or "?", math.huge, nil
				end
				city.skills[#city.skills + 1] = skill
				for _, master in ipairs(Trainers(skill.id)) do
					if master.zone == city.zone then
						local distance = Distance(MasterPlace(master))
						if not city.nearest or distance < city.distance then city.nearest, city.distance = master, distance end
						local listed = false
						for _, name in ipairs(city.masters) do if name == master.name then listed = true break end end
						if not listed then city.masters[#city.masters + 1] = master.name end
					end
				end
			end
		end
		sort(cities, ByDistance)
		local half = floor((#cities + 1) / 2) + 1 -- the expanded book's right page starts with the second half
		for index, city in ipairs(cities) do
			local heading = Heading(city.name, "green", Paint("muted", tconcat(city.masters, ", ")) .. DOT
				.. Count(#city.skills, "%d skill", "%d skills") .. DOT .. Coin(SumCost(city.skills)))
			heading.place = city.nearest and MasterPlace(city.nearest)
			heading.pageBreak = #cities > 1 and index == half
			for _, skill in ipairs(city.skills) do
				WeaponRow(skill, TeacherText(skill, city.zone), money and skill.cost > money)
			end
			wipe(city.skills)
		end
		if cities[1] and cities[1].nearest then header = MasterPlace(cities[1].nearest) end
	end

	for _, level in ipairs(levelList) do
		local list = levelSpells[level]
		Heading(format("At level %d", level), "blue", LevelMeta(level, #list, SumCost(list), playerLevel, "%d skill", "%d skills"))
		for _, skill in ipairs(list) do WeaponRow(skill, NearestText(skill, false), false) end
	end

	if showKnown then
		Heading("Known", "muted", Count(#weaponKnown, "%d skill", "%d skills"))
		local perLine = math.max(1, floor((Page.width - 16 + KNOWN_GAP) / (KNOWN_ICON + KNOWN_GAP)))
		for first = 1, #weaponKnown, perLine do
			local item = Add("known", KNOWN)
			item.first, item.last = first, math.min(#weaponKnown, first + perLine - 1)
		end
	end

	if settings.showHidden and #weaponHidden > 0 then
		Heading("Hidden", "muted", Count(#weaponHidden, "%d skill", "%d skills"))
		for _, skill in ipairs(weaponHidden) do WeaponRow(skill, "", false).hiddenRow = true end
	end
	Page.header = header
end

-- Builds the model for a tab ("spells" or "weapons"); returns the number of items. Page.header is the trainer the
-- header line names, Page.hidden the number of hidden spells or skills.
function Page.Build(tab)
	count = 0
	wipe(distances)
	Page.header, Page.hidden, Page.tab = nil, 0, tab
	local playerLevel = wt.playerLevel or UnitLevel("player") or 1
	if tab == "weapons" then
		BuildWeapons(playerLevel)
	else
		BuildSpells(playerLevel)
		Page.header = Page.ClassTrainer()
	end
	return count
end

-- Splits the model into page-high halves for the expanded book: a heading never ends a half, and Later (or the
-- second half of the cities) starts a new one. Returns the list of first items, one per half.
local starts = {}
function Page.Paginate(height)
	wipe(starts)
	if count == 0 then return starts end
	starts[1] = 1
	local y = 0
	for i = 1, count do
		local item = items[i]
		local h = (item.kind == "gap" and y == 0) and 0 or item.height
		local nextItem = items[i + 1]
		local split = y > 0 and (
			(item.pageBreak or (item.kind == "gap" and nextItem and nextItem.pageBreak))
			or y + h > height
			or (item.kind == "heading" and nextItem and y + h + nextItem.height > height)
			or (item.kind == "gap" and nextItem and nextItem.kind == "heading" and y + h + nextItem.height > height))
		if split then
			starts[#starts + 1] = i
			y = 0
			h = item.kind == "gap" and 0 or item.height
		end
		y = y + h
	end
	return starts
end

--------------------------------------------------------------------------------
-- Frames
--------------------------------------------------------------------------------

local function FontString(parent, font, layer)
	local text = parent:CreateFontString(nil, layer or "OVERLAY", font)
	text:SetTextColor(INK.ink[1], INK.ink[2], INK.ink[3])
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	return text
end

local function Highlight(frame)
	local highlight = frame:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 0.85, 0.50, 0.10)
	highlight:SetBlendMode("ADD")
	frame:SetHighlightTexture(highlight)
end

-- An icon in a Quickslot border, brightened under the pointer.
local function Icon(frame, size)
	local icon = frame:CreateTexture(nil, "ARTWORK")
	icon:SetSize(size, size)
	local glow = frame:CreateTexture(nil, "HIGHLIGHT")
	glow:SetAllPoints(icon)
	glow:SetBlendMode("ADD")
	glow:SetAlpha(0.3)
	local border = frame:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	border:SetPoint("CENTER", icon, "CENTER")
	border:SetSize(size * 5 / 3, size * 5 / 3)
	return icon, glow
end

local function SetIcon(icon, glow, spell)
	local texture = spell.useAltIcon and spell.altIcon or spell.icon
	icon:SetTexture(texture)
	glow:SetTexture(texture)
end

-- The soft separator under a row (What's Training's: two 1-unit gradients).
local function Separator(frame)
	local separator = CreateFrame("Frame", nil, frame)
	separator:SetHeight(2)
	local clear, ink = CreateColor(0.30, 0.19, 0.08, 0), CreateColor(0.30, 0.19, 0.08, 0.18)
	for i = 1, 2 do
		local half = separator:CreateTexture(nil, "BACKGROUND")
		half:SetPoint("BOTTOMLEFT", 0, i - 1)
		half:SetPoint("BOTTOMRIGHT", 0, i - 1)
		half:SetHeight(1)
		half:SetColorTexture(1, 1, 1, 1)
		half:SetGradient("VERTICAL", i == 1 and clear or ink, i == 1 and ink or clear)
	end
	return separator
end

local function PlaceSeparator(separator, frame, left)
	separator:ClearAllPoints()
	separator:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", left, 0)
	separator:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 0)
end

local function AfterHide() wt:RebuildData() end

local function AddCost(spell)
	local cost = spell.cost or 0
	if cost <= 0 then return end
	local money = PlayerMoney()
	local red = money and money < cost
	GameTooltip:AddDoubleLine("Cost", Coin(cost), 1, 1, 1, 1, red and 0.13 or 1, red and 0.13 or 1)
	local ok, rows, base = pcall(wt.priceRows, spell)
	local best = ok and rows and rows[1]
	if best and base and best.price < base then
		local where = best.standingLabel and format("%s (%s)", best.name, best.standingLabel) or best.name
		GameTooltip:AddLine(format("%s in %s", Coin(best.price), where), 0.75, 0.75, 0.75)
	end
end

-- GameTooltip for a spell or skill, with our lines under Blizzard's.
local function SpellTooltip(owner, spell, extra)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	if spell.altTooltipType == "weapon" then
		GameTooltip:SetText(spell.name, 1, 1, 1)
		for _, trainer in ipairs(Trainers(spell.id)) do
			GameTooltip:AddLine(format("%s, %s", trainer.name, ZoneName(trainer.zone) or "?"), 0.8, 0.8, 0.8)
		end
	else
		wt.SetSpellTooltip(GameTooltip, spell)
	end
	if extra.replaces then
		local gain = extra.gain and (": " .. GREEN_FONT_COLOR:WrapTextInColorCode(extra.gain)) or ""
		GameTooltip:AddLine(format("Replaces your Rank %d", extra.replaces) .. gain, 1, 1, 1)
	end
	if extra.reason then GameTooltip:AddLine(extra.reason, 1, 0.82, 0.3) end
	if not extra.known then AddCost(spell) end
	GameTooltip:AddLine("<Shift-click to link in chat>", GREEN[1], GREEN[2], GREEN[3])
	if not extra.known then
		GameTooltip:AddLine(extra.hiddenRow and "<Right-click to show it again>" or "<Right-click to hide>", GREEN[1], GREEN[2], GREEN[3])
	end
	GameTooltip:Show()
end

local function SpellClick(self, button)
	local spell = self.spell
	if not spell then return end
	if button == "LeftButton" and IsShiftKeyDown() then
		wt.InsertLink(spell)
		return true
	elseif button == "RightButton" and self.foldSpells and LibStub then
		-- A folded row ("Aimed Shot Ranks 2-6") stands for all its ranks: hide them all, not only the first.
		local store = LibStub("SpookieIgnoreStore-1.0", true)
		if store then
			local ids = {}
			for _, folded in ipairs(self.foldSpells) do ids[#ids + 1] = folded.id end
			store:UpdateMany(ids, not store:IsIgnored(ids[1]))
			AfterHide()
			return true
		end
	elseif button == "RightButton" and wt.ClickHook and not self.known then
		wt.ClickHook(spell, AfterHide, self)
		return true
	end
end

local function Changed() if Page.OnChange then Page.OnChange() end end

local function CreateRow(page)
	local row = CreateFrame("Button", nil, page.content)
	row:SetHeight(ROW)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	Highlight(row)
	row.icon, row.glow = Icon(row, 24)
	row.name = FontString(row, "SystemFont_Med3")
	row.change = FontString(row, "SystemFont_Med3")
	row.cost = FontString(row, "SystemFont_Med3")
	row.cost:SetJustifyH("RIGHT")
	row.cost:SetPoint("RIGHT", row, "RIGHT", -12, 0)
	row.cost:SetWidth(COST_WIDTH)
	row.separator = Separator(row)
	row:SetScript("OnEnter", Guard(function(self) if self.spell then SpellTooltip(self, self.spell, self) end end))
	row:SetScript("OnLeave", hideTooltip)
	row:SetScript("OnHide", hideTooltip)
	row:SetScript("OnClick", Guard(SpellClick))
	return row
end

local function CreateHeading(page)
	local heading = CreateFrame("Button", nil, page.content)
	heading:SetHeight(HEADING)
	heading.plate = heading:CreateTexture(nil, "BACKGROUND")
	heading.plate:SetAtlas("spellbook-list-backplate")
	heading.plate:SetAlpha(0.17)
	heading.plate:SetSize(250, 56)
	heading.plate:SetPoint("TOPLEFT", heading, "TOPLEFT", -26, 8)
	heading.title = FontString(heading, "SystemFont_Large")
	heading.title:SetPoint("TOPLEFT", heading, "TOPLEFT", 8, -8)
	heading.toggle = heading:CreateTexture(nil, "ARTWORK")
	heading.toggle:SetSize(12, 12)
	heading.toggle:SetTexture(CHEVRON)
	heading.toggle:SetPoint("LEFT", heading.title, "RIGHT", 8, -1)
	heading.meta = FontString(heading, "SystemFont_Med3")
	heading.meta:SetJustifyH("RIGHT")
	heading.rule = heading:CreateTexture(nil, "ARTWORK")
	heading.rule:SetColorTexture(1, 1, 1, 1)
	heading.rule:SetHeight(1)
	heading.rule:SetPoint("BOTTOMLEFT", heading, "BOTTOMLEFT", 8, 3)
	heading.rule:SetPoint("BOTTOMRIGHT", heading, "BOTTOMRIGHT", -8, 3)
	heading.rule:SetGradient("HORIZONTAL", CreateColor(0.30, 0.19, 0.08, 0.55), CreateColor(0.30, 0.19, 0.08, 0))
	-- the pin on a city heading: the nearest weapon master there
	local pin = CreateFrame("Button", nil, heading)
	pin:SetSize(20, 24)
	pin:SetPoint("TOPRIGHT", heading, "TOPRIGHT", -12, -6)
	pin.texture = pin:CreateTexture(nil, "ARTWORK")
	pin.texture:SetAllPoints()
	pin:SetScript("OnEnter", Guard(function(self) if self.place then Page.TrainerTooltip(self, self.place) end end))
	pin:SetScript("OnLeave", hideTooltip)
	pin:SetScript("OnHide", hideTooltip)
	pin:SetScript("OnClick", Guard(function(self) Page.PointAt(self.place) end))
	heading.pin = pin
	heading:SetScript("OnClick", Guard(function(self)
		if not self.toggleKey then return end
		open[self.toggleKey] = not open[self.toggleKey]
		if open[self.toggleKey] then revealGroup = self.toggleKey end
		PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
		Changed()
	end))
	return heading
end

local function CreateMoney(page)
	local line = CreateFrame("Frame", nil, page.content)
	line:SetHeight(MONEY)
	line.text = FontString(line, "GameFontNormalSmall")
	line.text:SetPoint("CENTER")
	line.text:SetTextColor(INK.red[1], INK.red[2], INK.red[3])
	local red = INK.red
	for side = 1, 2 do
		local rule = line:CreateTexture(nil, "ARTWORK")
		rule:SetColorTexture(1, 1, 1, 1)
		rule:SetHeight(1)
		local faded, strong = CreateColor(red[1], red[2], red[3], 0), CreateColor(red[1], red[2], red[3], 0.55)
		-- the rules fill the row beside the text, so a narrow page never pushes them past its edges
		if side == 1 then
			rule:SetPoint("LEFT", line, "LEFT", 24, 0)
			rule:SetPoint("RIGHT", line.text, "LEFT", -8, 0)
			rule:SetGradient("HORIZONTAL", faded, strong)
		else
			rule:SetPoint("LEFT", line.text, "RIGHT", 8, 0)
			rule:SetPoint("RIGHT", line, "RIGHT", -24, 0)
			rule:SetGradient("HORIZONTAL", strong, faded)
		end
	end
	return line
end

local function CreateNote(page)
	local note = CreateFrame("Frame", nil, page.content)
	note:SetHeight(NOTE)
	note.text = FontString(note, "SystemFont_Med3")
	note.text:SetPoint("LEFT", note, "LEFT", 8, 0)
	note.text:SetPoint("RIGHT", note, "RIGHT", -8, 0)
	note.text:SetTextColor(INK.muted[1], INK.muted[2], INK.muted[3])
	return note
end

-- A small icon: a Later line's strip, the Known strip.
local function CreateStripIcon(parent, size)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(size, size)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button.icon, button.glow = Icon(button, size)
	button.icon:SetPoint("CENTER")
	button:SetScript("OnEnter", Guard(function(self) if self.spell then SpellTooltip(self, self.spell, self) end end))
	button:SetScript("OnLeave", hideTooltip)
	button:SetScript("OnHide", hideTooltip)
	button:SetScript("OnClick", Guard(function(self, mouse)
		if SpellClick(self, mouse) then return end
		-- a plain click on a Later line's icon unfolds the line, as a click beside it does
		local line = self:GetParent()
		if line and line.level then line:Click() end
	end))
	return button
end

local function CreateLevel(page)
	local line = CreateFrame("Button", nil, page.content)
	line:SetHeight(LEVEL)
	Highlight(line)
	line.toggle = line:CreateTexture(nil, "ARTWORK")
	line.toggle:SetSize(12, 12)
	line.toggle:SetTexture(CHEVRON)
	line.toggle:SetPoint("LEFT", line, "LEFT", 14, 0)
	line.label = FontString(line, "SystemFont_Med3")
	line.label:SetPoint("LEFT", line, "LEFT", 40, 0)
	line.meta = FontString(line, "SystemFont_Med3")
	line.meta:SetJustifyH("RIGHT")
	line.meta:SetPoint("RIGHT", line, "RIGHT", -12, 0)
	line.separator = Separator(line)
	PlaceSeparator(line.separator, line, 38)
	line.icons = {}
	line:SetScript("OnClick", Guard(function(self)
		if not self.level then return end
		levelOpen[self.level] = not levelOpen[self.level]
		if levelOpen[self.level] then revealGroup = "lvl" .. self.level end
		PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
		Changed()
	end))
	return line
end

local function Pool(page, create)
	local pool = { used = 0 }
	function pool.Acquire()
		pool.used = pool.used + 1
		local frame = pool[pool.used]
		if not frame then
			frame = create(page)
			pool[pool.used] = frame
		end
		frame:SetAlpha(1)
		frame:Show()
		return frame
	end
	function pool.ReleaseAll()
		for i = 1, #pool do
			pool[i].spell = nil
			pool[i]:Hide()
		end
		pool.used = 0
	end
	page.pools[#page.pools + 1] = pool
	return pool
end

-- Builds a page: the title (Blizzard's SpellBookHeaderTemplate), a scroll area and the frame pools.
-- withFooter: the left page, which carries "2 hidden spells  Show".
function Page.Create(page, viewFrame, withFooter)
	local header = CreateFrame("Frame", nil, page, "SpellBookHeaderTemplate")
	header:SetWidth(viewFrame:GetWidth())
	header:ClearAllPoints()
	header:SetPoint("TOPLEFT", viewFrame, "TOPLEFT")
	page.header, page.title, page.titleBackplate = header, header.Text, header.Backplate

	local scroll = CreateFrame("ScrollFrame", "$parentScrollFrame", page, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 0, TOP)
	scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -20, BOTTOM)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetWidth(page:GetWidth() - 20)
	content:SetHeight(1)
	scroll:SetScrollChild(content)
	page.scrollFrame, page.content = scroll, content
	page.width = content:GetWidth()
	Page.width = page.width
	-- Build 70755 made Camelot's one-page spellbook 574 wide (was 806): the page is 444, not 676. The change column
	-- keeps room for "Rank 10" (CHANGE_MIN) and the names take what is left; a wide page is as before.
	local CHANGE_MIN = 64
	page.changeX = math.min(floor(page.width * 0.565), page.width - COST_WIDTH - 20 - CHANGE_MIN)
	page.teacherX = floor(page.width * 0.36)

	page.pools = {}
	page.headings = Pool(page, CreateHeading)
	page.rows = Pool(page, CreateRow)
	page.moneyLines = Pool(page, CreateMoney)
	page.notes = Pool(page, CreateNote)
	page.levels = Pool(page, CreateLevel)
	page.chips = Pool(page, function(owner) return CreateStripIcon(owner.content, KNOWN_ICON) end)

	if withFooter then
		local footer = FontString(page, "GameFontNormal")
		footer:SetPoint("LEFT", page, "BOTTOMLEFT", 8, 31)
		local show = CreateFrame("Button", nil, page)
		show.text = FontString(show, "GameFontNormal")
		show.text:SetPoint("LEFT")
		show.text:SetTextColor(INK.blue[1], INK.blue[2], INK.blue[3])
		show:SetHeight(18)
		show:SetPoint("LEFT", footer, "RIGHT", 10, 0)
		show:SetScript("OnEnter", function(self) self.text:SetTextColor(INK.hi[1], INK.hi[2], INK.hi[3]) end)
		show:SetScript("OnLeave", function(self) self.text:SetTextColor(INK.blue[1], INK.blue[2], INK.blue[3]) end)
		show:SetScript("OnClick", Guard(function()
			local settings = Page.GetSettings and Page.GetSettings()
			if not settings then return end
			settings.showHidden = not settings.showHidden
			PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
			Changed()
		end))
		page.footer, page.footerButton = footer, show

		-- Wave 3: "3 bar slots hold a lower rank  Update bars" at the right end (Bars.lua), with the change list on hover.
		local bars = CreateFrame("Button", nil, page)
		bars.text = FontString(bars, "GameFontNormal")
		bars.text:SetPoint("RIGHT")
		bars.text:SetTextColor(INK.blue[1], INK.blue[2], INK.blue[3])
		bars:SetHeight(18)
		bars:SetPoint("RIGHT", page, "BOTTOMRIGHT", -8, 31)
		bars:SetScript("OnEnter", Guard(function(self)
			self.text:SetTextColor(INK.hi[1], INK.hi[2], INK.hi[3])
			if ns.TrainingBars then ns.TrainingBars.Tooltip(self, nil, "ANCHOR_RIGHT") end
		end))
		bars:SetScript("OnLeave", function(self)
			self.text:SetTextColor(INK.blue[1], INK.blue[2], INK.blue[3])
			hideTooltip(self)
		end)
		bars:SetScript("OnHide", hideTooltip)
		bars:SetScript("OnClick", Guard(function(self)
			local Bars = ns.TrainingBars
			if not Bars then return end
			local n, why = Bars.ApplyAndReload() -- writes, then reloads (Bars.lua: the writes taint the bars until a reload)
			if not n and why == "combat" then ns.Print("the bars are updated when combat ends: click again then.")
			elseif not n and why == "cursor" then ns.Print("put down what you hold, then click again.") end
			PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON)
			Changed()
			if self:IsMouseOver() and self:IsShown() then Bars.Tooltip(self, nil, "ANCHOR_RIGHT") end
		end))
		local barsLabel = FontString(page, "GameFontNormal")
		barsLabel:SetPoint("RIGHT", bars, "LEFT", -10, 0)
		page.barsLabel, page.barsButton = barsLabel, bars
	end
end

-- Wave 3: the footer's right end on the Training tab - slots holding a lower rank (or new spells waiting for a free
-- slot) and the Update bars link, while Action bars > Update bars is not Off.
function Page.UpdateBarsFooter(page)
	if not page.barsButton then return end
	local Bars = ns.TrainingBars
	local settings = Settings()
	local plan = Page.tab == "spells" and Bars and Bars.Active() and settings.updateBars ~= "off" and Bars.Plan() or nil
	local count = plan and plan.count or 0
	page.barsButton:SetShown(count > 0)
	page.barsLabel:SetShown(count > 0)
	Page.barsCount = count
	if count == 0 then return end
	local lower = #plan.changes
	if lower > 0 then
		page.barsLabel:SetText(Count(lower, "%d bar slot holds a lower rank", "%d bar slots hold a lower rank"))
	else
		page.barsLabel:SetText(Count(#plan.new, "%d new spell is not on your bars", "%d new spells are not on your bars"))
	end
	page.barsButton.text:SetText("Update bars")
	page.barsButton:SetWidth(page.barsButton.text:GetStringWidth() + 4)
end

-- The footer: "2 hidden spells  Show" while something is hidden.
function Page.UpdateFooter(page)
	if not page.footer then return end
	Page.UpdateBarsFooter(page)
	local n = Page.hidden or 0
	local shown = n > 0
	page.footer:SetShown(shown)
	page.footerButton:SetShown(shown)
	if not shown then return end
	local noun = Page.tab == "weapons" and Count(n, "%d hidden skill", "%d hidden skills") or Count(n, "%d hidden spell", "%d hidden spells")
	page.footer:SetText(noun)
	page.footerButton.text:SetText(Settings().showHidden and "Hide" or "Show")
	page.footerButton:SetWidth(page.footerButton.text:GetStringWidth() + 4)
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function Anchor(frame, page, y)
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", page.content, "TOPLEFT", 0, -y)
	frame:SetPoint("TOPRIGHT", page.content, "TOPRIGHT", 0, -y)
end

local function Color(fontString, key)
	local c = INK[key] or INK.ink
	fontString:SetTextColor(c[1], c[2], c[3])
end

-- The arrow turns a quarter over 200 ms when its fold changed since the last draw; otherwise it just points.
function Page.Chevron(texture, key, isOpen)
	local r, g, b = INK.ink[1], INK.ink[2], INK.ink[3]
	texture:SetVertexColor(r, g, b, 0.85)
	local to = isOpen and -math.pi / 2 or 0
	local was = chevronOpen[key]
	chevronOpen[key] = isOpen and true or false
	if was == nil or was == chevronOpen[key] or not ns.Motion then texture:SetRotation(to) return end
	local from = was and -math.pi / 2 or 0
	ns.Motion.Tween(0.2, 0, function(p) texture:SetRotation(from + (to - from) * p) end)
end

local revealing = {} -- frames drawn for the fold just opened: they fade in one after another
local function MaybeReveal(frame, item)
	if revealGroup and item.group and (item.group == revealGroup or (revealGroup == "later" and item.group:sub(1, 3) == "lvl")) then
		revealing[#revealing + 1] = frame
	end
end

local function DrawHeading(page, item, y)
	local heading = page.headings.Acquire()
	Anchor(heading, page, y)
	heading.title:SetText(item.title)
	Color(heading.title, item.color)
	heading.meta:SetText(item.meta or "")
	heading.meta:ClearAllPoints()
	local pin = heading.pin
	pin.place = item.place
	if item.place then
		pin.texture:SetAtlas(Page.Tracked(item.place) and "Waypoint-MapPin-Tracked" or "Waypoint-MapPin-Untracked")
		pin:Show()
		heading.meta:SetPoint("TOPRIGHT", heading, "TOPRIGHT", -38, -11)
	else
		pin:Hide()
		heading.meta:SetPoint("TOPRIGHT", heading, "TOPRIGHT", -12, -11)
	end
	heading.toggleKey = item.toggle
	heading:EnableMouse(item.toggle ~= nil)
	heading.toggle:SetShown(item.toggle ~= nil)
	if item.toggle then Page.Chevron(heading.toggle, item.toggle, item.open) end
end

local function DrawRow(page, item, y, separator)
	local row = page.rows.Acquire()
	Anchor(row, page, y)
	local spell, indent = item.spell, item.indent or 0
	row.spell, row.replaces, row.reason, row.hiddenRow, row.known = spell, item.replaces, item.reason, item.hiddenRow, nil
	row.gain = item.gain
	row.foldSpells = item.foldSpells
	row.icon:ClearAllPoints()
	row.icon:SetPoint("LEFT", row, "LEFT", 8 + indent, 0)
	SetIcon(row.icon, row.glow, spell)
	local column = item.weapon and page.teacherX or page.changeX
	row.name:ClearAllPoints()
	row.name:SetPoint("LEFT", row, "LEFT", 40 + indent, 0)
	row.name:SetWidth(column - 48 - indent)
	row.name:SetText(item.name or spell.name)
	Color(row.name, item.hiddenRow and "muted" or "ink")
	row.change:ClearAllPoints()
	row.change:SetPoint("LEFT", row, "LEFT", column, 0)
	row.change:SetWidth(math.max(1, page.width - column - COST_WIDTH - 20))
	row.change:SetText(item.change or "")
	row.cost:SetText(item.cost or "")
	Color(row.cost, item.red and "red" or "ink")
	PlaceSeparator(row.separator, row, 38 + indent)
	row.separator:SetShown(separator)
	MaybeReveal(row, item)
end

local function DrawLevel(page, item, y, separator)
	local line = page.levels.Acquire()
	Anchor(line, page, y)
	line.level = item.level
	MaybeReveal(line, item)
	Page.Chevron(line.toggle, "lvl" .. item.level, item.open)
	line.label:SetText(format("Level %d", item.level))
	line.meta:SetText(item.meta)
	local room = math.max(0, floor((page.width - STRIP_X - 150 + STRIP_GAP) / (STRIP_ICON + STRIP_GAP)))
	for index = 1, math.max(#item.spells, #line.icons) do
		local spell = item.spells[index]
		local icon = line.icons[index]
		if spell and index <= room then
			if not icon then
				icon = CreateStripIcon(line, STRIP_ICON)
				icon:SetPoint("LEFT", line, "LEFT", STRIP_X + (index - 1) * (STRIP_ICON + STRIP_GAP), 0)
				line.icons[index] = icon
			end
			icon.spell = spell
			SetIcon(icon.icon, icon.glow, spell)
			icon:Show()
		elseif icon then
			icon.spell = nil
			icon:Hide()
		end
	end
	line.separator:SetShown(separator)
end

local function DrawKnown(page, item, y)
	for index = item.first, item.last do
		local chip = page.chips.Acquire()
		local spell = weaponKnown[index]
		chip:ClearAllPoints()
		chip:SetPoint("TOPLEFT", page.content, "TOPLEFT", 8 + (index - item.first) * (KNOWN_ICON + KNOWN_GAP), -y - 5)
		chip.spell, chip.known = spell, true
		SetIcon(chip.icon, chip.glow, spell)
		chip.icon:SetDesaturated(true)
		chip.icon:SetAlpha(0.8)
	end
end

-- Draws items first..last into a page. paged: a half of the expanded book (no scroll bar).
function Page.Draw(page, first, last, paged)
	wipe(revealing)
	drawing = true
	for _, pool in ipairs(page.pools) do pool.ReleaseAll() end
	drawing = false
	local scroll = page.scrollFrame
	scroll.ScrollBar:SetShown(not paged)
	scroll:EnableMouseWheel(not paged)
	local y = 0
	if first then
		for i = first, last or count do
			local item = items[i]
			local nextItem = i < (last or count) and items[i + 1]
			local separator = nextItem and (nextItem.kind == "row" or nextItem.kind == "level") or false
			local kind = item.kind
			if kind == "gap" then
				if y == 0 then y = y - item.height end -- a half does not start with a gap
			elseif kind == "heading" then DrawHeading(page, item, y)
			elseif kind == "row" then DrawRow(page, item, y, separator)
			elseif kind == "level" then DrawLevel(page, item, y, separator)
			elseif kind == "money" then
				local line = page.moneyLines.Acquire()
				Anchor(line, page, y)
				line.text:SetText(item.text)
			elseif kind == "note" then
				local note = page.notes.Acquire()
				Anchor(note, page, y)
				note.text:SetText(item.text)
			elseif kind == "known" then DrawKnown(page, item, y)
			end
			y = y + item.height
		end
	end
	page.content:SetHeight(math.max(1, y))
	scroll:UpdateScrollChildRect()
	scroll:SetVerticalScroll(paged and 0 or math.min(scroll:GetVerticalScroll(), math.max(0, y - scroll:GetHeight())))
	-- The fold just opened: its rows fade in one after another, 30 ms apart (the user asked for a live unfold).
	if #revealing > 0 and ns.Motion then
		for index, frame in ipairs(revealing) do
			ns.Motion.Tween(0.2, math.min(index - 1, 9) * 0.03, function(p) frame:SetAlpha(p) end)
		end
		wipe(revealing)
	end
	if revealGroup then C_Timer.After(0, function() revealGroup = nil end) end -- both pages of the book draw first
end

-- Room for one half of the expanded book.
function Page.Height(page)
	return math.max(HEADING + ROW * 3, page.scrollFrame:GetHeight())
end
