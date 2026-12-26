-- Guide > Hunter pets: which wild beasts teach which rank of each pet ability, how high your pet must be, and an
-- arrow to the nearest one - the same way the dungeon guide points at quest givers.
--
-- In this game a pet ability such as Bite or Claw is learned by taming a beast that already knows the rank,
-- fighting with it until "You have learned a new ability" appears, and then teaching it to your real pet. A beast
-- can only be tamed if its level is not above yours. Growl and the resistances come from a pet trainer instead.
--
-- Data: Data/HunterPets.lua (Petopia Forever's abilities, ranks and descriptions, checked against the Forever client's
-- own tables; the beast lists are Petopia's Classic lists, and CMaNGOS classic supplies where the beasts are; beasts
-- with one source only carry unconfirmed = true and are drawn dimmer with a "?"). What
-- you have learned comes from the game itself, at any time:
--   * the rank's Beast Training spell (teachId) known by the hunter: C_SpellBook.IsSpellKnown / IsPlayerSpell /
--     IsSpellKnown, asked on every redraw, so no window has to be opened first (the user, 2026-10-03: a rank just
--     learned still read "..." until Beast Training was opened with every spell shown);
--   * your current pet's spell book (C_SpellBook, the Pet bank): the rank it knows of each ability;
--   * the Beast Training window as an extra source (this client's trainer API: every rank it lists is one you have
--     learned, and a rank marked "used" is one your pet has) - read whenever that window is open, kept per character.
-- The page redraws (throttled) when the game says spells or the pet changed. "Mark as learned" of your own still works
-- for anything the game does not report. /spookie petknown prints what each source says for every rank.
-- Hovering an ability, a rank or a trainer rank shows the game's own tooltip of the pet spell (each rank's spellId,
-- from the client's tables) with a line of ours under it. Hovering a beast shows what a hunter weighs when choosing
-- it - rare/elite, attack speed, every rank it teaches, when you can tame it, what it eats, where, spawn points,
-- patrols, respawn (BeastTooltip) - and its 3D model at the foot (display ids from classic-db; UI/TooltipModel.lua).
--
-- Look and motion: docs/mockups/hunter-pets-v2.html (approved 2026-10-01). A list on the left with one pip per rank,
-- the chosen ability on the right as a rank table whose ranks unfold into the beasts that teach them. Every rank
-- starts folded. Only what the player clicks moves; a redraw from an event changes text in place.
--
-- Two tabs at the top (remembered per character): "Abilities" is the view above; "Fastest" lists, per pet family,
-- the five beasts with the shortest attack speed (on Forever the tamed pet keeps it), with the same beast tooltip and
-- the same click-to-track as the ability views. Families without speed data in Data/HunterPets.lua are left out and
-- named in a faint foot line. Columns Attack speed | Damage (the family's modifier, Data PetFamilyDamage) | DPS
-- (modifier / speed, 100 = a 2.0 s pet at 100%); a Sort switch (Speed | DPS | Damage) and a scope switch (By family |
-- All, the best 20 across families), both remembered per character.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "hunterPets"
local db

local issecretvalue = issecretvalue or function() return false end

-- Layout (docs/mockups/hunter-pets-v2.html): the list 180 wide, a hairline at 190, the detail from 200 to the edge.
local TOP = 36 -- the lists' top: under the title row (32 embedded in the options page: Build)
local LIST_WIDTH, LIST_ROW, LIST_GAP = 180, 24, 9
local DETAIL_X = 200
local RANK_ROW, BEAST_ROW, BAND, ENTRY = 26, 22, 24, 26
local SHOWN = 6 -- beasts in an opened rank before "Show all N"
local ICON_PATH = "Interface\\Icons\\"
local NEXT_ICON, TRAINER_ICON = ICON_PATH .. "Ability_Hunter_BeastCall", ICON_PATH .. "Ability_Hunter_BeastTraining"

local page
local selectedAbility, selectedRank = "next", nil -- selectedAbility: "next", an index into PetAbilities, or "trainer"
local expanded, showAll = {}, {} -- rank key -> true while its beasts are unfolded / all of them are listed
local arrowBeast -- the beast the arrow was last set to from this page: its row carries the accent edge
local pinnedBeast -- a beast clicked in Fastest (no rank): its own spots go on the world map instead of a rank's
local tab = "abilities" -- "abilities" or "fastest" (saved per character, see SavedTab)
local FASTEST_SHOWN = 5 -- beasts per family in Fastest
local ALL_SHOWN = 20 -- beasts in Fastest's "All families" ranking
local fastSort, fastScope = "speed", "family" -- Fastest's order ("speed", "dps", "damage") and scope ("family", "all"); per character
local fastTameable = false -- Fastest shows only beasts the hunter can tame now (lowest level <= TameLevel()); per character

local Guard = ns.Guard("hunter pets")

-- Defined further down; the row scripts built before them call them.
local ToggleBlock, ShowAllBlock, PointAt, SelectAbility

local function AbilityIcon(ability)
	if ability and type(ability.icon) == "string" and ability.icon ~= "" then return ICON_PATH .. ability.icon end
	return ICON_PATH .. "INV_Misc_QuestionMark"
end

-- "|cff..." of a Style colour key.
local function KeyHex(key) return ns.Hex(Style.Color(key)) end

-- Motion only when it is wanted: with Reduce motion a delay would only hold the end state back.
local function Delay(seconds)
	return Motion.reduced and 0 or seconds
end

--------------------------------------------------------------------------------
-- What you know: marks, the Beast Training window, the pet's spell book
--------------------------------------------------------------------------------

local function PerCharacter(field)
	return ns.PerCharacter(db, field)
end

local function RankKey(ability, rank)
	return ability.name .. ":" .. rank.rank
end

-- One question to the game: true only for a plain true (a nil, an error or a secret answer counts as no answer).
local function Ask(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, ...)
	if not ok or issecretvalue(value) then return nil end
	return value == true
end

local function Bank(name)
	local banks = Enum and Enum.SpellBookSpellBank
	return banks and banks[name]
end

-- What each source says about the hunter knowing a rank's Beast Training spell (teachId, skill line 261). Taming a
-- beast and fighting until "You have learned a new ability" teaches the hunter that spell, so the game answers this at
-- any time, without the Beast Training window. The globals are the client's deprecation fallbacks (references/live:
-- both exist on Forever; Blizzard_DeprecatedSpellBook: IsPlayerSpell = C_SpellBook.IsSpellKnown(id, Player), and
-- IsSpellKnown = C_SpellBook.IsSpellInSpellBook(id, Player, false), which misses spells kept out of the spell book).
local function TeachSources(rank)
	local id = rank.teachId
	if type(id) ~= "number" then return {} end
	local book = C_SpellBook
	return {
		known = Ask(book and book.IsSpellKnown, id, Bank("Player")),
		inBook = Ask(book and book.IsSpellKnownOrInSpellBook, id, Bank("Player")),
		player = Ask(IsPlayerSpell, id),
		spell = Ask(IsSpellKnown, id),
	}
end

local function GameKnows(rank)
	local s = TeachSources(rank)
	return s.known or s.player or s.spell or false -- inBook is only printed (/spookie petknown): it may count unlearned
end

-- Learned by you: the game says so, Beast Training listed it, or your own mark.
local function Known(ability, rank)
	local key = RankKey(ability, rank)
	return PerCharacter("learned")[key] or PerCharacter("trained")[key] or GameKnows(rank)
end

local petRanks = {} -- ability name -> highest rank the current pet knows (from its spell book)
local bySpell -- pet spellId -> { name, rank } over both lists of the data, built once

local function SpellIndex()
	if bySpell then return bySpell end
	bySpell = {}
	for _, list in ipairs({ ns.Data.PetAbilities or {}, ns.Data.PetTrainerAbilities or {} }) do
		for _, ability in ipairs(list) do
			for _, rank in ipairs(ability.ranks or {}) do
				if type(rank.spellId) == "number" then bySpell[rank.spellId] = { name = ability.name, rank = rank.rank } end
			end
		end
	end
	return bySpell
end

-- Does the current pet know this rank's pet spell? Asked of the game directly (the Pet bank).
local function PetBookKnows(rank)
	if type(rank.spellId) ~= "number" or not UnitExists("pet") then return false end
	local book = C_SpellBook
	return Ask(book and book.IsSpellKnown, rank.spellId, Bank("Pet"))
		or Ask(book and book.IsSpellInSpellBook, rank.spellId, Bank("Pet"), false)
		or Ask(IsSpellKnown, rank.spellId, true) or false
end

local function PetHas(name, rank)
	if not petRanks[name] or rank > petRanks[name] then petRanks[name] = rank end
end

-- The pet's spell book, three ways: each slot's spell ID against the data, each slot's name and "Rank N", and the
-- game's own answer for every rank's pet spell.
local function ReadPetSpellBook()
	petRanks = {}
	if not UnitExists("pet") then return end
	local index = SpellIndex()
	local book = C_SpellBook
	if book and book.HasPetSpells and Bank("Pet") then
		local ok, count = pcall(book.HasPetSpells)
		if ok and type(count) == "number" and not issecretvalue(count) then
			for slot = 1, count do
				local okInfo, info = pcall(book.GetSpellBookItemInfo, slot, Bank("Pet"))
				local id = okInfo and type(info) == "table" and info.spellID
				if type(id) == "number" and not issecretvalue(id) and index[id] then PetHas(index[id].name, index[id].rank) end
				local okName, name, sub = pcall(book.GetSpellBookItemName, slot, Bank("Pet"))
				if okName and type(name) == "string" and not issecretvalue(name) then
					local rank = type(sub) == "string" and not issecretvalue(sub) and tonumber(sub:match("(%d+)")) or 1
					PetHas(name, rank)
				end
			end
		end
	end
	for _, list in ipairs({ ns.Data.PetAbilities or {}, ns.Data.PetTrainerAbilities or {} }) do
		for _, ability in ipairs(list) do
			for _, rank in ipairs(ability.ranks or {}) do
				if PetBookKnows(rank) then PetHas(ability.name, rank.rank) end
			end
		end
	end
end

-- The Beast Training window lists every rank you have learned from a beast (with "used" for the ones your pet has):
-- an extra source next to the game's own answers above, kept per character. Ranks the "used" filter hides are shown
-- for a moment to be read, and the filter is put back.
local trainerFilterTouched = false
local abilityNames = {}

local function ReadBeastTraining()
	if not (GetNumTrainerServices and GetTrainerServiceInfo) then return end
	local ok, count = pcall(GetNumTrainerServices)
	if not ok or type(count) ~= "number" or count == 0 then return end
	local found = 0
	local seen = {}
	for index = 1, count do
		local okInfo, name, serviceType, _, _, sub = pcall(GetTrainerServiceInfo, index)
		if okInfo and type(name) == "string" and abilityNames[name] then
			local rank = type(sub) == "string" and tonumber(sub:match("(%d+)")) or 1
			seen[#seen + 1] = { name = name, rank = rank, used = serviceType == "used" }
			found = found + 1
		end
	end
	if found == 0 then return end -- some other trainer
	if GetTrainerServiceTypeFilter and SetTrainerServiceTypeFilter and not trainerFilterTouched then
		local okFilter, usedShown = pcall(GetTrainerServiceTypeFilter, "used")
		if okFilter and not usedShown then
			trainerFilterTouched = true
			pcall(SetTrainerServiceTypeFilter, "used", 1) -- TRAINER_UPDATE follows and this runs again with the rest
			return
		end
	end
	local trained = PerCharacter("trained")
	for _, service in ipairs(seen) do
		trained[service.name .. ":" .. service.rank] = true
		if service.used and (not petRanks[service.name] or petRanks[service.name] < service.rank) then petRanks[service.name] = service.rank end
	end
	if page then page.Refresh() end
end

local function TrainerClosed()
	if trainerFilterTouched and SetTrainerServiceTypeFilter then
		trainerFilterTouched = false
		pcall(SetTrainerServiceTypeFilter, "used", 0)
	end
end

--------------------------------------------------------------------------------
-- Beasts and ranks
--------------------------------------------------------------------------------

-- Recorded beasts (optional): Modules/Guide/PetRecorder.lua adds the beasts the player tamed to each rank's list
-- and says which ones the player has seen teach it. Without that file these are the data's lists.
local function Beasts(rank)
	if ns.PetRecorder then return ns.PetRecorder.Beasts(rank) end
	return rank.beasts or {}
end

local function SeenByYou(beast)
	if ns.PetRecorder then return ns.PetRecorder.Seen(beast) end
	return false
end

-- An unconfirmed beast (one source only, beast.sourceNote says which; data-sources/build-pets.js) that you have not
-- tamed yourself: its name is drawn dimmer with a small "?", and a rank with only such beasts says so in its status.
local UNCONFIRMED_ALPHA = 0.7
local function Unconfirmed(beast)
	return beast.unconfirmed == true and not SeenByYou(beast)
end

local function BeastName(beast)
	if Unconfirmed(beast) then return beast.name .. " " .. KeyHex("faint") .. "?|r" end
	return beast.name
end

local function SetBeastNameColor(fontString, beast, colorKey)
	local r, g, b = Style.Color(colorKey)
	fontString:SetTextColor(r, g, b, Unconfirmed(beast) and UNCONFIRMED_ALPHA or 1)
end

local function LowLevel(beast) -- the lowest level the beast comes at
	return tonumber(beast.level:match("^(%d+)")) or 0
end

-- Tame Beast works on a beast at or below the hunter's own level, as in Classic: above it the cast fails with
-- SPELL_FAILED_HIGHLEVEL "Target is too high level" (references/live constants). The earlier "two levels above"
-- (2026-09-23) was wrong. Every "can I get it now" question goes through this; "Tame at level N" is the beast's
-- lowest level.
local function TameLevel() return UnitLevel("player") end

-- A place to send you to: not one inside a dungeon, not one nobody has seen a spot of.
local function HasPlace(beast) return not beast.inside and type(beast.spots) == "table" and beast.spots[1] ~= nil end

-- The beast's spawn point nearest to the player, as a place for the arrow, and its distance in yards.
local function NearestSpot(beast)
	local best, bestDistance
	for _, spot in ipairs(beast.spots or {}) do
		local place = { c = spot[1], wx = spot[2], wy = spot[3] }
		local distance = ns.Nav.Measure(place)
		if distance and (not bestDistance or distance < bestDistance) then best, bestDistance = place, distance end
	end
	if not best and beast.spots and beast.spots[1] then
		best = { c = beast.spots[1][1], wx = beast.spots[1][2], wy = beast.spots[1][3] } -- another continent: any spot
	end
	return best, bestDistance
end

local function Distance(yards)
	if not yards then return "" end
	if yards >= 1000 then return ("%.1fk yd"):format(yards / 1000) end
	return ("%d yd"):format(yards)
end

-- "Wailing Caverns (Dungeon)" -> "Wailing Caverns": the row says "dungeon" in its own column.
local function ZoneName(beast)
	return (beast.zone:gsub("%s*%b()$", ""))
end

-- The client's family names follow its "Pet - <family>" skill lines, as the data does; an older name maps over.
local FAMILY_ALIAS = { ["Owl"] = "Bird of Prey" }

local function PetFamily()
	if not UnitExists("pet") then return end
	local family = UnitCreatureFamily("pet")
	if family == nil or issecretvalue(family) then return end
	return FAMILY_ALIAS[family] or family
end

local function PetLevel()
	local level = UnitLevel("pet")
	if type(level) ~= "number" or issecretvalue(level) then return end
	return level
end

local function FamilyCanLearn(ability, family)
	for _, name in ipairs(ability.families or {}) do
		if name == "All" or name == family then return true end
	end
	return false
end

-- The lowest level at which any beast teaches the rank: outside instances, and inside them.
local function RankLevel(rank)
	local lowest, lowestInside
	for _, beast in ipairs(Beasts(rank)) do
		local l = LowLevel(beast)
		if beast.inside then
			if not lowestInside or l < lowestInside then lowestInside = l end
		elseif not lowest or l < lowest then
			lowest = l
		end
	end
	return lowest, lowestInside
end

-- One phrase and one colour per rank (docs/mockups/hunter-pets-v2.html, "Rank status"), in this order: your pet has
-- it > learned (teach it / learned) > no beast > dungeon only > can tame now > tame at level N. done: drawn quieter.
-- unsure: the status comes from beasts that are all unconfirmed (the rank row adds " (unconfirmed)").
local function OnlyUnconfirmed(rank)
	for _, beast in ipairs(Beasts(rank)) do
		if not Unconfirmed(beast) then return false end
	end
	return true
end

local function Status(ability, rank)
	local family = PetFamily()
	local petCanLearn = family and FamilyCanLearn(ability, family)
	if petCanLearn and (petRanks[ability.name] or 0) >= rank.rank then return "Your pet has it", "muted", true end
	if Known(ability, rank) then
		if petCanLearn then return "Teach your pet", "attention" end
		return "Learned", "muted", true
	end
	-- A higher rank already learned makes this one useless (2026-10-03: Web 2 tamed straight away, Web 1 still read
	-- "Can tame now").
	for _, other in ipairs(ability.ranks) do
		if other.rank > rank.rank and Known(ability, other) then return "Have rank " .. other.rank, "muted", true end
	end
	if #Beasts(rank) == 0 then return "No known beast", "faint" end
	local unsure = OnlyUnconfirmed(rank)
	-- A dungeon beast counts too: one you can tame now beats an outdoor one that is still too high (2026-10-03: Shell
	-- Shield read "Tame at level 28" at level 25 while Kresh, level 20, waits in Wailing Caverns). dungeon: the status
	-- comes from an instance beast (the rank row adds " (dungeon)").
	local at, inside = RankLevel(rank)
	local tame = TameLevel()
	if at and at <= tame then return "Can tame now", "ok", nil, unsure end
	if inside and inside <= tame then return "Can tame now", "ok", nil, unsure, true end
	if not at then return "Dungeon only", "muted", nil, unsure end
	if inside and inside < at then return "Tame at level " .. math.max(1, inside), "muted", nil, unsure, true end
	return "Tame at level " .. math.max(1, at), "muted", nil, unsure
end

-- The rank whose spell tooltip stands for the whole ability: the highest one you have, else the highest you can
-- tame now, else the first.
local function ShownRank(ability)
	local known, now
	for _, rank in ipairs(ability.ranks) do
		local status, _, done = Status(ability, rank)
		if done or Known(ability, rank) then known = rank
		elseif status == "Can tame now" then now = rank end
	end
	return known or now or ability.ranks[1]
end

-- The beasts of a rank as the drawer lists them: by level, the lowest first (the user, 2026-10-03); the same level by
-- distance (nearest first, no position after), then by name. { beast, yards } each.
local function SortedBeasts(rank)
	local list = {}
	for _, beast in ipairs(Beasts(rank)) do
		local yards
		if not beast.inside and beast.spots then
			local _, distance = NearestSpot(beast)
			yards = distance
		end
		list[#list + 1] = { beast = beast, yards = yards }
	end
	table.sort(list, function(a, b)
		local la, lb = LowLevel(a.beast), LowLevel(b.beast)
		if la ~= lb then return la < lb end
		if a.yards ~= b.yards then
			if not a.yards then return false end
			if not b.yards then return true end
			return a.yards < b.yards
		end
		return a.beast.name < b.beast.name
	end)
	return list
end

-- The beast to go for: the nearest one you can tame; with no position, the lowest level.
local function BestBeast(rank, level)
	local best, bestDistance, bestLevel
	for _, beast in ipairs(Beasts(rank)) do
		if not beast.inside and LowLevel(beast) <= level then
			local _, yards = NearestSpot(beast)
			if yards then
				if not bestDistance or yards < bestDistance then best, bestDistance = beast, yards end
			elseif not bestDistance and (not bestLevel or LowLevel(beast) < bestLevel) then
				best, bestLevel = beast, LowLevel(beast)
			end
		end
	end
	return best, bestDistance
end

-- The beast that comes within reach first: the lowest level outside instances.
local function FirstBeast(rank)
	local best
	for _, beast in ipairs(Beasts(rank)) do
		if not beast.inside and (not best or LowLevel(beast) < LowLevel(best)) then best = beast end
	end
	return best
end

local function LevelColor(level)
	if GetQuestDifficultyColor then
		local ok, color = pcall(GetQuestDifficultyColor, level)
		if ok and type(color) == "table" and color.r then return color.r, color.g, color.b end
	end
	return Style.Color("muted")
end

-- Pet level and cost columns: a faint dash where Forever's data has no number yet.
local function PetLevelText(rank)
	if type(rank.petLevel) == "number" and rank.petLevel > 0 then return tostring(rank.petLevel) end
	return KeyHex("faint") .. "-|r"
end

local function CostText(rank)
	if rank.costUnknown or type(rank.cost) ~= "number" then return KeyHex("faint") .. "-|r" end
	return rank.cost .. " TP"
end

--------------------------------------------------------------------------------
-- Small pieces
--------------------------------------------------------------------------------

local function Column(fontString, x, width)
	fontString:ClearAllPoints()
	fontString:SetPoint("LEFT", x, 0)
	if width then fontString:SetWidth(width) end
	fontString:SetJustifyH("LEFT")
	fontString:SetWordWrap(false)
end

local function Hairline(parent, colorKey)
	local line = Style.Solid(parent, "BORDER", colorKey or "hair")
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	return line
end

local function Hover(frame)
	local hover = Style.Solid(frame, "BACKGROUND", "panelHi", 0.5)
	hover:SetAllPoints()
	hover:Hide()
	return hover
end

local function TipLine(text, key, wrap)
	local r, g, b = Style.Color(key or "text")
	GameTooltip:AddLine(text, r, g, b, wrap)
end

-- "Rank 2  ·  pet level 8  ·  4 TP", leaving out what Forever's data has no number for.
local function RankLine(rank)
	local parts = { ("Rank %d"):format(rank.rank) }
	if type(rank.petLevel) == "number" and rank.petLevel > 0 then parts[#parts + 1] = "pet level " .. rank.petLevel end
	if not rank.costUnknown and type(rank.cost) == "number" and rank.cost > 0 then parts[#parts + 1] = rank.cost .. " TP" end
	return table.concat(parts, "  ·  ")
end

-- Blizzard's own tooltip for a rank's pet spell (cooldown, cost, duration), with our lines under it: each a string
-- (muted) or { text, colorKey }. The tooltip rebuilds itself when the client finishes loading the spell
-- (TOOLTIP_DATA_UPDATE), which drops added lines, so they also go on from a spell post-call. Returns false when
-- there is no spell to show; the caller then draws its own tooltip.
local spellTip -- { owner, spellId, lines, added } while one of ours is up

local function AddSpellTipLines()
	for _, line in ipairs(spellTip.lines) do
		if type(line) == "table" then TipLine(line[1], line[2], true) else TipLine(line, "muted", true) end
	end
end

local function OnSpellTooltip(tooltip, data)
	if tooltip ~= GameTooltip or not spellTip or tooltip:IsForbidden() then return end
	if tooltip:GetOwner() ~= spellTip.owner then spellTip = nil return end
	local id = data and data.id
	if id == nil or issecretvalue(id) or id ~= spellTip.spellId then return end
	spellTip.added = true
	AddSpellTipLines()
end

-- The post-call goes in before the first spell tooltip of ours (plan 2026-10-12 Task 25), not at load: it stays until
-- /reload and does nothing without one of ours showing (spellTip).
local spellPostCall = false
local function AddSpellPostCall()
	if spellPostCall or not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType) then return end
	spellPostCall = true
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, Guard(OnSpellTooltip))
	ns.Features.Hooked({ "hunterPetGuide" }, function() return db and db.enabled and true or false end)
end

local function SpellTip(owner, spellId, lines)
	if type(spellId) ~= "number" or not GameTooltip.SetSpellByID then return false end
	AddSpellPostCall()
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local tip = { owner = owner, spellId = spellId, lines = lines or {} }
	spellTip = tip
	if not pcall(GameTooltip.SetSpellByID, GameTooltip, spellId, false, true) then
		spellTip = nil
		return false
	end
	if not tip.added then AddSpellTipLines() end
	GameTooltip:Show()
	-- Not loaded yet: ask for it, and draw the tooltip again once it is in (if the mouse is still there).
	-- Through ns.ContinueOnSpellLoad, not Blizzard's Spell:ContinueOnSpellLoad: an addon-made entry in its shared
	-- SpellEventListener taints the pet bar (Core.lua).
	if C_Spell and C_Spell.IsSpellDataCached then
		local ok, cached = pcall(C_Spell.IsSpellDataCached, spellId)
		if ok and cached == false then
			ns.ContinueOnSpellLoad(spellId, Guard(function()
				if spellTip == tip and GameTooltip:IsShown() and GameTooltip:GetOwner() == owner then SpellTip(owner, spellId, lines) end
			end))
		end
	end
	return true
end

local function HideTip()
	spellTip = nil
	GameTooltip:Hide()
end

-- The beast's 3D model at the foot of its tooltip: UI/TooltipModel.lua (shared with the rare mobs' map pins). The
-- model is the beast's display id from the data (classic-db's first model), else its npc id.
local function AddBeastModel(beast, owner)
	ns.TooltipModel.Add(owner, beast.display, beast.id, beast)
end

-- The beast's tooltip: what a hunter weighs when choosing it (the user, 2026-10-03). Blizzard's tooltip with gold
-- labels and white values; the data's speed, rank, respawn, spawns and patrols come from data-sources/build-pets.js.
-- What a click does is in the page's footer (the user, 2026-10-03: no grey Click line here); a beast a click has nothing
-- to show for says so in its last line.
local CLASSIFICATION = { "Elite", "Rare Elite", "Boss", "Rare" } -- creature rank 1-4
local RARE_SILVER = { 0.78, 0.80, 0.86 } -- a rare's name (Blizzard marks rares with a silver dragon; no font colour)
local FAST_SPEED, SLOW_SPEED = 1.3, 2.0 -- at or under: "fast" in green; at or over: grey (2.0 is every pet's base)
local LABEL_WIDTH = 28 -- a "Teaches" value longer than this wraps on its own line

local function FontRGB(name)
	local color = _G[name]
	if type(color) == "table" and color.GetRGB then return color:GetRGB() end
	return 1, 1, 1
end

local function TipPair(label, value, r, g, b)
	local lr, lg, lb = FontRGB("NORMAL_FONT_COLOR")
	if not r then r, g, b = FontRGB("HIGHLIGHT_FONT_COLOR") end
	GameTooltip:AddDoubleLine(label, value, lr, lg, lb, r, g, b)
end

local function Elite(beast) return beast.rank == 1 or beast.rank == 2 or beast.rank == 3 end

-- 1.0 -> "1.0", 1.25 -> "1.25"
local function Seconds(speed)
	local text = ("%.2f"):format(speed):gsub("(%.%d)0$", "%1")
	return text
end

-- Respawn seconds as "6 min", "4-6 h", "30 min-2 h".
local function Duration(seconds)
	if seconds < 60 then return seconds .. " s", "s" end
	if seconds < 3600 then return math.floor(seconds / 60 + 0.5) .. " min", "min" end
	local text = ("%.1f"):format(seconds / 3600):gsub("%.0$", "")
	return text .. " h", "h"
end

local function RespawnText(respawn)
	local low, lowUnit = Duration(respawn[1])
	if respawn[2] == respawn[1] then return low end
	local high, highUnit = Duration(respawn[2])
	if lowUnit == highUnit then return low:gsub(" %a+$", "") .. "-" .. high end
	return low .. "-" .. high
end

-- One beast in another rank's list: the same npc (a recorded beast carries the npc id too), else the same name.
local function SameBeast(a, b)
	if a == b then return true end
	if type(a.id) == "number" and a.id > 0 then return a.id == b.id end
	return a.name == b.name
end

-- Every rank of every ability this beast teaches: "Bite 3, Charge 2" (two ranks of one ability: "Bite 2/3").
local function TeachesText(beast)
	local parts = {}
	for _, ability in ipairs(ns.Data.PetAbilities) do
		local ranks = {}
		for _, rank in ipairs(ability.ranks) do
			for _, other in ipairs(Beasts(rank)) do
				if SameBeast(beast, other) then ranks[#ranks + 1] = rank.rank break end
			end
		end
		if #ranks > 0 then parts[#parts + 1] = ability.name .. " " .. table.concat(ranks, "/") end
	end
	return table.concat(parts, ", ")
end

-- "Rare, attack speed 1.0 s (fast), respawn 1-24 h" for the Next ranks lines, which show the rank's spell tooltip.
local function BeastSummary(beast)
	local parts = {}
	if CLASSIFICATION[beast.rank] then parts[#parts + 1] = CLASSIFICATION[beast.rank] end
	if type(beast.speed) == "number" then
		parts[#parts + 1] = ("attack speed %s s%s"):format(Seconds(beast.speed), beast.speed <= FAST_SPEED and " (fast)" or "")
	end
	if beast.respawn and not beast.inside then parts[#parts + 1] = "respawn " .. RespawnText(beast.respawn) end
	if #parts == 0 then return end
	return ("%s: %s"):format(beast.name, table.concat(parts, ", "))
end

-- Why a beast has nothing to show on the map; nil for one that has. (Report 20261217-000956: eleven clicks on beasts
-- without a known spot and no word about why nothing came. Only the page's own footer said it, and the options window
-- shows its own in that place.)
local function NoPlaceText(beast)
	if beast.inside then return "Lives inside a dungeon: no spots on the map" end
	if not HasPlace(beast) then return "No known spot yet: nothing to show on the map" end
end

local function BeastTooltip(owner, beast)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	-- Name and its classification, Blizzard's way: elites gold, rares silver.
	local tag = CLASSIFICATION[beast.rank]
	local r, g, b = FontRGB("HIGHLIGHT_FONT_COLOR")
	if Elite(beast) then r, g, b = FontRGB("NORMAL_FONT_COLOR") elseif tag then r, g, b = RARE_SILVER[1], RARE_SILVER[2], RARE_SILVER[3] end
	if tag then GameTooltip:AddDoubleLine(beast.name, tag, r, g, b, r, g, b) else GameTooltip:AddLine(beast.name, r, g, b) end
	-- "Level 24 Boar", the level in its difficulty colour against yours.
	local lr, lg, lb = LevelColor(LowLevel(beast))
	local wr, wg, wb = FontRGB("HIGHLIGHT_FONT_COLOR")
	local code = ns.Hex(lr, lg, lb)
	GameTooltip:AddLine(("Level %s%s|r %s"):format(code, beast.level, beast.family or ""), wr, wg, wb)
	if type(beast.speed) == "number" then
		local text = Seconds(beast.speed) .. " s"
		if beast.speed <= FAST_SPEED then
			TipPair("Attack speed", text .. " fast", Style.Color("ok"))
		elseif beast.speed >= SLOW_SPEED then
			TipPair("Attack speed", beast.speed > SLOW_SPEED and (text .. " slow") or text, FontRGB("DISABLED_FONT_COLOR"))
		else
			TipPair("Attack speed", text)
		end
	end
	local teaches = TeachesText(beast)
	if teaches ~= "" then
		if #teaches <= LABEL_WIDTH then
			TipPair("Teaches", teaches)
		else
			local nr, ng, nb = FontRGB("NORMAL_FONT_COLOR")
			GameTooltip:AddLine("Teaches", nr, ng, nb)
			GameTooltip:AddLine(teaches, wr, wg, wb, true)
		end
	end
	-- No "Tameable now / at level N" line: the level line above, in its difficulty colour, already says it (the user,
	-- 2026-10-03).
	local diet = ns.Data.PetDiets and ns.Data.PetDiets[beast.family]
	if diet then TipPair("Eats", diet) end
	if beast.inside then
		TipPair("Where", beast.zone)
	else
		local _, yards = NearestSpot(beast)
		TipPair("Where", yards and (ZoneName(beast) .. ", " .. Distance(yards)) or ZoneName(beast))
		local count = beast.spawns or #(beast.spots or {})
		if count > 0 then
			local text = count == 1 and "1 point" or (count .. " points")
			if beast.patrols then text = text .. ((beast.patrols >= count) and ", patrols" or (", %d patrol"):format(beast.patrols)) end
			TipPair("Spawns", text)
		end
		if beast.respawn then TipPair("Respawn", RespawnText(beast.respawn)) end
	end
	if Elite(beast) then TipLine("Elite: hard to tame alone", "muted") end
	if SeenByYou(beast) then
		TipLine(beast.recorded and "Seen by you: a beast you tamed knew this rank." or "Seen by you: you tamed one.", "info", true)
	end
	if Unconfirmed(beast) then TipLine("Unconfirmed: " .. (beast.sourceNote or "one source only"), "muted", true) end
	local none = NoPlaceText(beast)
	if none then TipLine(none, "muted") end
	AddBeastModel(beast, owner)
	GameTooltip:Show()
end

local function SetFooter(text)
	if page then page.footerText:SetText(text) end
end

-- Why a click gave no arrow: in the page's footer, and in the chat where the options window shows its own instead.
local function SayNoArrow(text)
	SetFooter(text)
	if page and page.foot == 0 then ns.Print("hunter pets: " .. text) end
end

local function RestFooter()
	if tab == "fastest" then
		local order = (fastSort == "dps" and "Highest DPS first") or (fastSort == "damage" and "Hardest-hitting family first")
			or "Shortest attack speed first: your pet keeps it"
		SetFooter(order .. "  ·  Click a beast for an arrow and its spots on the map")
	elseif selectedAbility == "next" then
		SetFooter("Click a row for an arrow to the nearest beast  ·  What you have learned comes from the game")
	elseif selectedAbility == "trainer" then
		SetFooter("Click an ability for its ranks  ·  Teaching a rank to your pet costs training points")
	else
		SetFooter("Click a rank for where to tame it  ·  Click a beast for an arrow and its spots on the map")
	end
end

--------------------------------------------------------------------------------
-- The detail: two views that cross-fade when the ability changes
--------------------------------------------------------------------------------

local function DetailWidth() return ns.Panel.CONTENT - DETAIL_X end

-- dx: the arrive slide's offset (0 at rest).
local function PlaceView(view, dx)
	view:ClearAllPoints()
	view:SetPoint("TOPLEFT", page, "TOPLEFT", DETAIL_X + dx, -TOP)
	view:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", ns.Panel.CONTENT + dx, page.foot)
end

-- The mouse wheel over a detail list (an ability's ranks, Next ranks, Fastest): three rows a notch.
local function OnDetailWheel(self, delta)
	Motion.Stop(self, "scroll")
	local range = self:GetVerticalScrollRange()
	self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * RANK_ROW * 3)))
end

local function NewView(parent)
	local width = DetailWidth()
	local view = CreateFrame("Frame", nil, parent)
	view:Hide()
	view.icon = view:CreateTexture(nil, "ARTWORK")
	view.icon:SetSize(32, 32)
	view.icon:SetPoint("TOPLEFT")
	view.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	view.name = Style.Text(view, 15, "text")
	view.name:SetPoint("TOPLEFT", 42, 0)
	view.tag = Style.Text(view, 11, "info")
	view.tag:SetPoint("BOTTOMLEFT", view.name, "BOTTOMRIGHT", 8, 1)
	view.tag:SetText("New in Forever")
	-- Over the icon and the name: the spell tooltip of the ability shown (SetHeader sizes it, DrawAbility sets it).
	view.head = CreateFrame("Frame", nil, view)
	view.head:SetPoint("TOPLEFT")
	view.head:SetSize(32, 32)
	view.head:EnableMouse(true)
	view.head:SetScript("OnEnter", function(self)
		local ability = view.headAbility
		local rank = ability and ShownRank(ability)
		if rank then SpellTip(self, rank.spellId, { RankLine(rank) }) end
	end)
	view.head:SetScript("OnLeave", HideTip)
	view.can = Style.Text(view, 11, "ok")
	view.can:SetPoint("TOPRIGHT", 0, -3)
	view.desc = Style.Text(view, 12, "muted")
	view.desc:SetWidth(width - 42)
	view.desc:SetJustifyH("LEFT")
	view.desc:SetWordWrap(true)
	view.families = Style.Text(view, 11, "muted")
	view.families:SetWidth(width - 42)
	view.families:SetJustifyH("LEFT")
	view.families:SetWordWrap(true)

	view.cols = CreateFrame("Frame", nil, view)
	view.cols:SetSize(width, 22)
	Hairline(view.cols, "line")
	view.colText = {}
	for index = 1, 4 do
		local text = Style.Text(view.cols, 11, "muted")
		view.colText[index] = text
	end

	local scroll = CreateFrame("ScrollFrame", nil, view)
	scroll:SetPoint("TOPLEFT", view.cols, "BOTTOMLEFT")
	scroll:SetPoint("BOTTOMRIGHT")
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", OnDetailWheel)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(width, 1)
	scroll:SetScrollChild(child)
	view.scroll, view.child = scroll, child
	view.blocks, view.lines = {}, {}
	return view
end

-- The header: icon, name (tag), can-learn line, description, families. The column heads go under whatever of it
-- is shown.
local function SetHeader(view, icon, name, opts)
	view.icon:SetTexture(icon)
	view.name:SetText(name)
	view.headAbility = opts.ability
	view.head:SetWidth(42 + math.max(0, view.name:GetStringWidth()))
	view.tag:SetShown(opts.forever and true or false)
	view.can:SetText(opts.can or "")
	if opts.canColor then view.can:SetTextColor(Style.Color(opts.canColor)) end
	local y = 18
	if opts.desc and opts.desc ~= "" then
		view.desc:SetText(opts.desc)
		view.desc:ClearAllPoints()
		view.desc:SetPoint("TOPLEFT", 42, -(y + 3))
		view.desc:Show()
		y = y + 3 + view.desc:GetStringHeight()
	else
		view.desc:Hide()
	end
	if opts.families then
		view.families:SetText(opts.families)
		view.families:ClearAllPoints()
		view.families:SetPoint("TOPLEFT", 42, -(y + 4))
		view.families:Show()
		y = y + 4 + view.families:GetStringHeight()
	else
		view.families:Hide()
	end
	view.cols:ClearAllPoints()
	view.cols:SetPoint("TOPLEFT", 0, -(math.max(32, y) + 12))
end

local RANK_COLS = { { "Rank", 24 }, { "Pet level", 128 }, { "Cost", 208 } }
local TRAINER_COLS = { { "Ability", 24 }, { "Pet level", 160 }, { "Cost", 240 } }
local NEXT_COLS = { { "Ability", 30 }, { "Nearest beast", 150 }, { "Level", 278 }, { "Zone", 316 } }

local function SetCols(view, cols)
	for index, text in ipairs(view.colText) do
		local col = cols[index]
		if col then
			text:ClearAllPoints()
			text:SetPoint("BOTTOMLEFT", col[2], 5)
			text:SetText(col[1])
			text:Show()
		else
			text:Hide()
		end
	end
end

--------------------------------------------------------------------------------
-- Rank blocks: a 26-unit row and a drawer under it that unfolds into the beasts
--------------------------------------------------------------------------------

local function UpdateChildHeight(view)
	local height = 0
	for _, block in ipairs(view.blocks) do
		if block:IsShown() then height = height + RANK_ROW + (block.drawerH or 0) end
	end
	view.child:SetHeight(math.max(1, height))
end

local function SetDrawerHeight(block, height)
	block.drawerH = height
	block.drawer:SetHeight(math.max(height, 0.01))
	block.drawer:SetShown(height > 0)
	block:SetHeight(RANK_ROW + height)
	UpdateChildHeight(block.view)
end

local function Turn(block, angle, animate)
	local chevron = block.row.chevron
	Motion.Stop(chevron, "turn")
	if not animate then
		block.angle = angle
		chevron:SetRotation(angle)
		return
	end
	local from = block.angle or 0
	Motion.Run(chevron, "turn", 0.16, 0, function(p)
		block.angle = from + (angle - from) * p
		chevron:SetRotation(block.angle)
	end)
end

local function TextButton(parent, onClick)
	local button = CreateFrame("Button", nil, parent)
	button:SetHeight(BEAST_ROW)
	button.text = Style.Text(button, 11, "muted")
	button.text:SetPoint("LEFT")
	button:SetScript("OnEnter", function(self)
		self.text:SetTextColor(Style.Color("text"))
		if self.tip then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			TipLine(self.text:GetText() or "", "text")
			TipLine(self.tip, "muted", true)
			GameTooltip:Show()
		end
	end)
	button:SetScript("OnLeave", function(self)
		self.text:SetTextColor(Style.Color("muted"))
		GameTooltip:Hide()
	end)
	button:SetScript("OnClick", Guard(onClick))
	function button:SetLabel(text)
		self.text:SetText(text)
		self:SetWidth(math.max(20, self.text:GetStringWidth() + 2))
	end
	return button
end

local function AcquireBeastRow(block, index)
	local row = block.beastRows[index]
	if not row then
		row = ns.TooltipModel.Own(CreateFrame("Button", nil, block.inner)) -- ours: its tooltip may be redrawn when the model loads
		row:SetHeight(BEAST_ROW)
		row.hover = Hover(row)
		row.name = Style.Text(row, 12, "text")
		row.family = Style.Text(row, 11, "muted")
		row.level = Style.Text(row, 11, "muted")
		row.zone = Style.Text(row, 11, "muted")
		row.distance = Style.Text(row, 11, "muted")
		row.distance:SetPoint("RIGHT", -12, 0)
		row.distance:SetWidth(110)
		row.distance:SetJustifyH("RIGHT")
		row.distance:SetWordWrap(false)
		row.seen = Style.Solid(row, "ARTWORK", "info") -- a beast you tamed yourself (status square, docs/DESIGN.md)
		row.seen:SetSize(5, 5)
		row.seen:SetPoint("LEFT", 12, 0)
		row.seen:Hide()
		row:SetScript("OnEnter", function(self)
			self.hover:Show()
			local beast = self.beast
			if not beast then -- a pet trainer rank
				if self.rank then SpellTip(self, self.rank.spellId, { RankLine(self.rank) }) end
				return
			end
			BeastTooltip(self, beast)
		end)
		row:SetScript("OnLeave", function(self) self.hover:Hide() HideTip() end)
		row:SetScript("OnClick", Guard(function(self)
			if self.beast then PointAt(self.beast, self.ability, self.rank, self.block, self) end
		end))
		row.block = block
		block.beastRows[index] = row
	end
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", 0, -(2 + (index - 1) * BEAST_ROW))
	row:SetPoint("TOPRIGHT", 0, -(2 + (index - 1) * BEAST_ROW))
	row.y = 2 + (index - 1) * BEAST_ROW
	row:SetAlpha(1)
	row:Show()
	return row
end

local function AcquireBlock(view, index)
	local block = view.blocks[index]
	if not block then
		block = CreateFrame("Frame", nil, view.child)
		block:SetWidth(DetailWidth())
		block:SetHeight(RANK_ROW)
		block.view = view

		local row = CreateFrame("Button", nil, block)
		row:SetPoint("TOPLEFT")
		row:SetPoint("TOPRIGHT")
		row:SetHeight(RANK_ROW)
		row.hover = Hover(row)
		row.hair = Hairline(row)
		row.chevron = row:CreateTexture(nil, "ARTWORK")
		row.chevron:SetSize(10, 10)
		row.chevron:SetPoint("LEFT", 7, 0)
		row.chevron:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
		row.title = Style.Text(row, 12, "text")
		row.level = Style.Text(row, 12, "muted")
		row.cost = Style.Text(row, 12, "muted")
		row.status = Style.Text(row, 12, "muted")
		row.status:SetPoint("RIGHT", -12, 0)
		row.status:SetJustifyH("RIGHT")
		row:SetScript("OnEnter", function(self)
			self.hover:Show()
			local ability, rank = block.ability, block.rank
			if not ability then return end
			if block.kind == "trainer" then
				local has = PetFamily() and petRanks[ability.name]
				local shown = ability.ranks[1]
				for _, trainerRank in ipairs(ability.ranks) do
					if has and trainerRank.rank <= has then shown = trainerRank end
				end
				if shown and SpellTip(self, shown.spellId, { RankLine(shown) .. (has and "  ·  your pet has it" or ""), "Click: show or hide its ranks." }) then return end
			else
				local count = #Beasts(rank)
				if SpellTip(self, rank.spellId, {
					RankLine(rank) .. (count == 0 and "  ·  no known beast" or ("  ·  %d beast%s"):format(count, count == 1 and "" or "s")),
					"Click: show or hide where to tame it.",
				}) then return end
			end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if block.kind == "trainer" then
				GameTooltip:AddLine(ability.name, 1, 1, 1)
				if ability.desc then TipLine(ability.desc, "text", true) end
				TipLine("Click: show or hide its ranks.", "muted")
			else
				GameTooltip:AddLine(("%s (Rank %d)"):format(ability.name, rank.rank), 1, 1, 1)
				local count = #Beasts(rank)
				TipLine(count == 0 and "No beast is known to teach it yet."
					or ("%d beast%s teach%s it"):format(count, count == 1 and "" or "s", count == 1 and "es" or ""), "text")
				TipLine("Click: show or hide where to tame it.", "muted")
			end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function(self) self.hover:Hide() HideTip() end)
		row:SetScript("OnClick", Guard(function() ToggleBlock(block) end))
		block.row = row

		local drawer = CreateFrame("Frame", nil, block)
		drawer:SetPoint("TOPLEFT", row, "BOTTOMLEFT")
		drawer:SetPoint("TOPRIGHT", row, "BOTTOMRIGHT")
		drawer:SetHeight(0.01)
		drawer:SetClipsChildren(true)
		drawer:Hide()
		Style.Solid(drawer, "BACKGROUND", "field"):SetAllPoints()
		Hairline(drawer)
		local inner = CreateFrame("Frame", nil, drawer)
		inner:SetPoint("TOPLEFT")
		inner:SetPoint("TOPRIGHT")
		inner:SetHeight(1)
		inner.mark = Style.Solid(inner, "OVERLAY", "accent") -- the arrow's beast
		inner.mark:SetSize(2, BEAST_ROW)
		inner.mark:Hide()
		inner.none = Style.Text(inner, 11, "muted")
		inner.none:SetPoint("TOPLEFT", 24, -9)
		inner.none:SetText("No beast is known to teach this rank yet.")
		inner.more = TextButton(inner, function() ShowAllBlock(block) end)
		inner.learned = TextButton(inner, function()
			local learned = PerCharacter("learned")
			learned[block.key] = not learned[block.key] or nil
			page.Refresh()
		end)
		inner.learned.tip = "For a rank the game does not report as learned yet. Its own answer counts as soon as it does."
		block.drawer, block.inner, block.beastRows = drawer, inner, {}
		block.drawerH, block.angle = 0, 0
		view.blocks[index] = block
	end
	block:ClearAllPoints()
	if index == 1 then
		block:SetPoint("TOPLEFT", view.child, "TOPLEFT")
	else
		block:SetPoint("TOPLEFT", view.blocks[index - 1], "BOTTOMLEFT")
	end
	block:Show()
	return block
end

local function HideBlocks(view, from)
	for index = from, #view.blocks do
		local block = view.blocks[index]
		block:Hide()
		block.key, block.ability, block.rank = nil, nil, nil
	end
end

-- The accent edge on the row the arrow points at: it slides from the last target in the same drawer, or appears on
-- the clicked row; an edge in another drawer goes.
local function MoveMark(block, row)
	local view = block.view
	for _, other in ipairs(view.blocks) do
		local mark = other.inner.mark
		if other ~= block and mark:IsShown() then
			Motion.Run(mark, "fade", 0.12, 0, function(p) mark:SetAlpha(1 - p) end, function() mark:Hide() mark:SetAlpha(1) end)
		end
	end
	local mark = block.inner.mark
	local to = row.y
	if mark:IsShown() and block.markY then
		local from = block.markY
		Motion.Run(mark, "slide", 0.14, 0, function(p)
			mark:ClearAllPoints()
			mark:SetPoint("TOPLEFT", 0, -(from + (to - from) * p))
		end)
	else
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", 0, -to)
		mark:Show()
		Motion.Run(mark, "fade", 0.12, 0, function(p) mark:SetAlpha(p) end)
	end
	block.markY = to
end

-- Fills an opened rank's drawer and returns its height. For a trainer ability the drawer holds its ranks.
local function FillDrawer(block)
	local inner, ability, rank, key = block.inner, block.ability, block.rank, block.key
	local y, count, markRow = 2, 0, nil
	if block.kind == "trainer" then
		inner.none:Hide()
		local family = PetFamily()
		for _, trainerRank in ipairs(ability.ranks) do
			count = count + 1
			local row = AcquireBeastRow(block, count)
			row.beast, row.ability, row.rank = nil, ability, trainerRank
			Column(row.name, 24, 130)
			Column(row.family, 160, 70)
			Column(row.level, 240, 70)
			row.zone:Hide()
			row.seen:Hide()
			local has = family and (petRanks[ability.name] or 0) >= trainerRank.rank
			row.name:SetText(("Rank %d"):format(trainerRank.rank))
			row.name:SetTextColor(Style.Color(has and "muted" or "text"))
			row.family:SetText(PetLevelText(trainerRank))
			row.level:SetText(CostText(trainerRank))
			row.level:SetTextColor(Style.Color("muted"))
			row.distance:SetText(has and "Your pet has it" or "")
			y = y + BEAST_ROW
		end
		inner.more:Hide()
		inner.learned:Hide()
	else
		local list = SortedBeasts(rank)
		inner.none:SetShown(#list == 0)
		if #list == 0 then y = y + RANK_ROW end
		local upto = showAll[key] and #list or math.min(SHOWN, #list)
		local tame = TameLevel()
		for k = 1, upto do
			local entry = list[k]
			local beast = entry.beast
			count = count + 1
			local row = AcquireBeastRow(block, count)
			row.beast, row.ability, row.rank = beast, ability, rank
			Column(row.name, 24, 150)
			Column(row.family, 178, 70)
			Column(row.level, 252, 40)
			Column(row.zone, 296, 122)
			row.zone:Show()
			local quiet = beast.inside or LowLevel(beast) > tame
			row.name:SetText(BeastName(beast))
			SetBeastNameColor(row.name, beast, quiet and "muted" or "text")
			row.family:SetText(beast.family or "")
			row.level:SetText(beast.level)
			row.level:SetTextColor(LevelColor(LowLevel(beast)))
			row.zone:SetText(ZoneName(beast))
			row.seen:SetShown(SeenByYou(beast))
			if beast.inside then
				row.distance:SetText(KeyHex("faint") .. "dungeon|r")
			elseif not HasPlace(beast) then
				row.distance:SetText(KeyHex("faint") .. "no known spot|r")
			else
				row.distance:SetText(Distance(entry.yards))
			end
			if beast == arrowBeast then markRow = row end
			y = y + BEAST_ROW
		end
		-- The foot line: "Show all N" and "Mark as learned" (only where the game has not said it yet).
		local more = #list > SHOWN
		local game = PerCharacter("trained")[key] or GameKnows(rank)
		local family = PetFamily()
		local petHas = family and FamilyCanLearn(ability, family) and (petRanks[ability.name] or 0) >= rank.rank
		local mark = not game and not petHas
		if more then
			inner.more:SetLabel(showAll[key] and "Show fewer" or ("Show all " .. #list))
			inner.more:ClearAllPoints()
			inner.more:SetPoint("TOPLEFT", 24, -y)
			inner.more:Show()
		else
			inner.more:Hide()
		end
		if mark then
			inner.learned:SetLabel(PerCharacter("learned")[key] and "Unmark learned" or "Mark as learned")
			inner.learned:ClearAllPoints()
			inner.learned:SetPoint("TOPRIGHT", -12, -y)
			inner.learned:Show()
		else
			inner.learned:Hide()
		end
		if more or mark then y = y + BEAST_ROW end
	end
	for index = count + 1, #block.beastRows do block.beastRows[index]:Hide() end
	if markRow then
		Motion.Stop(inner.mark, "slide")
		Motion.Stop(inner.mark, "fade")
		inner.mark:ClearAllPoints()
		inner.mark:SetPoint("TOPLEFT", 0, -markRow.y)
		inner.mark:SetAlpha(1)
		inner.mark:Show()
		block.markY = markRow.y
	else
		Motion.Stop(inner.mark, "slide")
		Motion.Stop(inner.mark, "fade")
		inner.mark:Hide()
		block.markY = nil
	end
	y = y + 2
	inner:SetHeight(y)
	block.contentH = y
	return y
end

-- "One gesture": a rank unfolding past the bottom scrolls along with it (same 280 ms).
local function Reveal(block, height)
	local view = block.view
	local top = 0
	for _, other in ipairs(view.blocks) do
		if other == block then break end
		if other:IsShown() then top = top + RANK_ROW + (other.drawerH or 0) end
	end
	local bottom = top + RANK_ROW + height
	local scroll = view.scroll
	local from, visible = scroll:GetVerticalScroll(), scroll:GetHeight()
	if bottom <= from + visible then return end
	local to = math.max(0, math.min(top, bottom - visible))
	if to == from then return end
	Motion.Run(scroll, "scroll", 0.28, 0, function(p) scroll:SetVerticalScroll(from + (to - from) * p) end)
end

-- Unfold (docs/DESIGN.md): height 280 ms ease-out, the content fades in after 60 ms; folding is faster: content out
-- in 100 ms, height to nothing in 200 ms.
ToggleBlock = function(block)
	local key, inner = block.key, block.inner
	if not key then return end
	if expanded[key] then
		expanded[key], showAll[key] = nil, nil
		block.row.hair:Show()
		Turn(block, 0, true)
		local from = block.drawerH or 0
		Motion.Run(inner, "fade", 0.1, 0, function(p) inner:SetAlpha(1 - p) end)
		block.tweening = true
		Motion.Run(block, "height", 0.2, 0, function(p) SetDrawerHeight(block, from * (1 - p)) end, function() block.tweening = nil end)
		return
	end
	expanded[key] = true
	local height = FillDrawer(block)
	local from = block.drawerH or 0
	block.row.hair:Hide()
	Turn(block, -math.pi / 2, true)
	inner:SetAlpha(0)
	block.tweening = true
	Motion.Run(block, "height", 0.28, 0, function(p) SetDrawerHeight(block, from + (height - from) * p) end, function() block.tweening = nil end)
	Motion.Run(inner, "fade", 0.16, Delay(0.06), function(p) inner:SetAlpha(p) end)
	Reveal(block, height)
end

ShowAllBlock = function(block)
	local key = block.key
	if not key then return end
	local more = not showAll[key]
	showAll[key] = more or nil
	local from = block.drawerH or 0
	local height = FillDrawer(block)
	if more then
		for index = SHOWN + 1, #block.beastRows do
			local row = block.beastRows[index]
			if row:IsShown() then
				row:SetAlpha(0)
				Motion.Run(row, "fade", 0.16, Delay(0.06), function(p) row:SetAlpha(p) end)
			end
		end
	end
	block.tweening = true
	Motion.Run(block, "height", more and 0.28 or 0.2, 0, function(p) SetDrawerHeight(block, from + (height - from) * p) end, function() block.tweening = nil end)
	if more then Reveal(block, height) end
end

-- A rank block drawn in place: folded or open as the player left it; a fold or unfold under way keeps running.
local function DrawBlock(block)
	local key = block.key
	local open = expanded[key]
	block.row.hair:SetShown(not open)
	if open then
		local height = FillDrawer(block)
		if not block.tweening then
			Motion.Stop(block.inner, "fade")
			block.inner:SetAlpha(1)
			SetDrawerHeight(block, height)
			Turn(block, -math.pi / 2)
		end
	elseif not block.tweening then
		SetDrawerHeight(block, 0)
		Turn(block, 0)
	end
end

--------------------------------------------------------------------------------
-- An ability, the pet trainer, the next ranks
--------------------------------------------------------------------------------

local function DrawAbility(view, ability)
	local family = PetFamily()
	local can, canColor
	if family then
		local yes = FamilyCanLearn(ability, family)
		can = yes and ("Your %s can learn it"):format(family) or ("Your %s can't learn it"):format(family)
		canColor = yes and "ok" or "danger"
	end
	local names = {}
	for _, name in ipairs(ability.families or {}) do
		if name == "All" then names[#names + 1] = "Every family"
		elseif name == family then names[#names + 1] = KeyHex("text") .. name .. "|r"
		else names[#names + 1] = name end
	end
	SetHeader(view, AbilityIcon(ability), ability.name, {
		ability = ability, forever = ability.forever, can = can, canColor = canColor, desc = ability.desc,
		families = KeyHex("faint") .. "Families|r  " .. table.concat(names, ", "),
	})
	SetCols(view, RANK_COLS)
	for index = 1, #view.lines do view.lines[index]:Hide() end

	for index, rank in ipairs(ability.ranks) do
		local block = AcquireBlock(view, index)
		block.kind, block.ability, block.rank, block.key = "rank", ability, rank, RankKey(ability, rank)
		local row = block.row
		local status, color, done, unsure, dungeon = Status(ability, rank)
		if dungeon then status = status .. " " .. KeyHex("muted") .. "(dungeon)|r" end
		Column(row.title, 24, 100)
		Column(row.level, 128, 76)
		Column(row.cost, 208, 80)
		row.title:SetText(("Rank %d"):format(rank.rank))
		row.title:SetTextColor(Style.Color(done and "muted" or "text"))
		row.level:SetText(PetLevelText(rank))
		row.cost:SetText(CostText(rank))
		row.status:SetText(unsure and (status .. " " .. KeyHex("muted") .. "(unconfirmed)|r") or status)
		row.status:SetTextColor(Style.Color(color))
		DrawBlock(block)
	end
	HideBlocks(view, #ability.ranks + 1)
	UpdateChildHeight(view)
end

local function DrawTrainer(view)
	SetHeader(view, TRAINER_ICON, "From a pet trainer", { desc = "Bought at any pet trainer for gold; no beast to tame." })
	SetCols(view, TRAINER_COLS)
	for index = 1, #view.lines do view.lines[index]:Hide() end
	local family = PetFamily()
	local list = ns.Data.PetTrainerAbilities or {}
	for index, ability in ipairs(list) do
		local block = AcquireBlock(view, index)
		block.kind, block.ability, block.rank, block.key = "trainer", ability, nil, "trainer:" .. ability.name
		local row = block.row
		local first, last = ability.ranks[1], ability.ranks[#ability.ranks]
		Column(row.title, 24, 132)
		Column(row.level, 160, 76)
		Column(row.cost, 240, 90)
		row.title:SetText(ability.name)
		row.title:SetTextColor(Style.Color("text"))
		row.level:SetText(first and ("%d-%d"):format(first.petLevel or 0, last.petLevel or 0) or "")
		row.cost:SetText(first and ("%d-%d TP"):format(first.cost or 0, last.cost or 0) or "")
		local has = family and petRanks[ability.name]
		row.status:SetText(has and ("Your pet has rank %d"):format(has) or "")
		row.status:SetTextColor(Style.Color("muted"))
		DrawBlock(block)
	end
	HideBlocks(view, #list + 1)
	UpdateChildHeight(view)
end

local function AcquireLine(view, index)
	local line = view.lines[index]
	if not line then
		line = CreateFrame("Button", nil, view.child)
		line:SetWidth(DetailWidth())
		line.fill = line:CreateTexture(nil, "BACKGROUND")
		line.fill:SetAllPoints()
		line.edge = line:CreateTexture(nil, "ARTWORK")
		line.edge:SetPoint("TOPLEFT")
		line.edge:SetPoint("BOTTOMLEFT")
		line.edge:SetWidth(2)
		line.hair = Hairline(line)
		line.hover = Hover(line)
		line.icon = line:CreateTexture(nil, "ARTWORK")
		line.icon:SetSize(16, 16)
		line.icon:SetPoint("LEFT", 8, 0)
		line.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		-- Fixed columns (the user's choice): a name longer than its column ("...", "Juvenile Snow
		-- Leopard" in game) is cut; the line's tooltip names the ability and the beast.
		line.ability = Style.Text(line, 12, "text")
		line.ability.cutWithTip = true
		line.beast = Style.Text(line, 12, "text")
		line.beast.cutWithTip = true
		Column(line.beast, 150, 124)
		line.level = Style.Text(line, 11, "muted")
		Column(line.level, 278, 33)
		line.zone = Style.Text(line, 11, "muted")
		Column(line.zone, 313, 115) -- ("Darkshore; Ashenvale" needs 113)
		line.distance = Style.Text(line, 11, "muted")
		line.distance:SetPoint("RIGHT", -12, 0)
		line.distance:SetJustifyH("RIGHT")
		line.wide = Style.Text(line, 11, "muted")
		Column(line.wide, 150, 316)
		line:SetScript("OnEnter", function(self)
			if not self.item then return end
			self.hover:Show()
			local ability, rank, target = self.item.ability, self.item.rank, self.target
			local lines = { RankLine(rank) }
			-- The beast the line names: the same facts as its own tooltip, in one line.
			local summary = target and BeastSummary(target)
			if summary then lines[#lines + 1] = { summary, "text" } elseif target then lines[#lines + 1] = { target.name, "text" } end
			if target and Unconfirmed(target) then lines[#lines + 1] = ("%s: unconfirmed, %s"):format(target.name, target.sourceNote or "one source only") end
			if not target and self.teach then lines[#lines + 1] = "Learned: teach it to your pet at Beast Training." end
			local none = target and NoPlaceText(target)
			if none then lines[#lines + 1] = none end
			if SpellTip(self, rank.spellId, lines) then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(("%s (Rank %d)"):format(ability.name, rank.rank), 1, 1, 1)
			if target then
				TipLine(("%s, %s level %s, %s"):format(target.name, target.family or "", target.level, target.zone), "text", true)
				if summary then TipLine(summary, "text", true) end
				if Unconfirmed(target) then TipLine("Unconfirmed: " .. (target.sourceNote or "one source only"), "muted", true) end
				if none then TipLine(none, "muted") end
			elseif self.teach then
				TipLine("Learned: teach it to your pet at Beast Training.", "muted", true)
			end
			GameTooltip:Show()
		end)
		line:SetScript("OnLeave", function(self) self.hover:Hide() HideTip() end)
		line:SetScript("OnClick", Guard(function(self)
			if self.target then PointAt(self.target, self.item.ability, self.item.rank) end
		end))
		view.lines[index] = line
	end
	line.item, line.target, line.teach = nil, nil, nil
	line.fill:Hide()
	line.edge:Hide()
	line.hair:Hide()
	line.icon:Hide()
	for _, part in ipairs({ line.ability, line.beast, line.level, line.zone, line.distance, line.wide }) do
		part:SetText("")
		part:Show()
	end
	line:Show()
	return line
end

local function DrawNext(view)
	SetHeader(view, NEXT_ICON, "Next ranks", { desc = ("You can tame beasts up to level %d."):format(TameLevel()) })
	SetCols(view, NEXT_COLS)
	HideBlocks(view, 1)

	local now, teach, later = {}, {}, {} -- later: your level -> list
	for _, ability in ipairs(ns.Data.PetAbilities) do
		for _, rank in ipairs(ability.ranks) do
			local status = Status(ability, rank)
			local item = { ability = ability, rank = rank }
			if status == "Can tame now" then now[#now + 1] = item
			elseif status == "Teach your pet" then teach[#teach + 1] = item
			else
				local at = tonumber(status:match("^Tame at level (%d+)$"))
				if at then
					later[at] = later[at] or {}
					table.insert(later[at], item)
				end
			end
		end
	end
	local levels = {}
	for at in pairs(later) do levels[#levels + 1] = at end
	table.sort(levels)

	local y, count = 8, 0
	local function Band(colorKey, text, number)
		count = count + 1
		if count > 1 then y = y + 8 end
		local line = AcquireLine(view, count)
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", 0, -y)
		line:SetHeight(BAND)
		local r, g, b = Style.Color(colorKey)
		line.fill:SetColorTexture(r, g, b, 0.10)
		line.fill:Show()
		line.edge:SetColorTexture(r, g, b, 1)
		line.edge:Show()
		Column(line.ability, 10, 400)
		line.ability:SetText(("%s %s· %d|r"):format(text, KeyHex("muted"), number))
		line.ability:SetTextColor(r, g, b)
		y = y + BAND
	end
	local function Entry(item, kind)
		count = count + 1
		local line = AcquireLine(view, count)
		local ability, rank = item.ability, item.rank
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", 0, -y)
		line:SetHeight(ENTRY)
		line.hair:Show()
		line.icon:SetTexture(AbilityIcon(ability))
		line.icon:Show()
		line.item = item
		Column(line.ability, 30, 116)
		line.ability:SetText(("%s %s%d|r"):format(ability.name, KeyHex("muted"), rank.rank))
		line.ability:SetTextColor(Style.Color(kind == "later" and "muted" or "text"))
		if kind == "teach" then
			line.teach = true
			line.wide:SetText(("At Beast Training  ·  pet level %s  ·  %s"):format(PetLevelText(rank), CostText(rank)))
		else
			local beast, yards
			if kind == "now" then beast, yards = BestBeast(rank, TameLevel()) else beast = FirstBeast(rank) end
			if beast then
				line.target = beast
				line.beast:SetText(BeastName(beast))
				SetBeastNameColor(line.beast, beast, kind == "later" and "muted" or "text")
				line.level:SetText(beast.level)
				line.level:SetTextColor(LevelColor(LowLevel(beast)))
				line.zone:SetText(ZoneName(beast))
				line.distance:SetText(kind == "now" and Distance(yards) or "")
			end
		end
		y = y + ENTRY
	end

	if #now > 0 then
		Band("ok", "Can tame now", #now)
		for _, item in ipairs(now) do Entry(item, "now") end
	else
		Band("muted", "Nothing new to tame at level " .. UnitLevel("player"), 0)
	end
	if #teach > 0 then
		Band("attention", "Teach your pet", #teach)
		for _, item in ipairs(teach) do Entry(item, "teach") end
	end
	for index, at in ipairs(levels) do
		if index > 3 then break end
		Band("info", "Tame at level " .. at, #later[at])
		for _, item in ipairs(later[at]) do Entry(item, "later") end
	end
	for index = count + 1, #view.lines do view.lines[index]:Hide() end
	view.child:SetHeight(math.max(1, y + 8))
end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local function CanTameCount(ability)
	local count = 0
	for _, rank in ipairs(ability.ranks) do
		if Status(ability, rank) == "Can tame now" then count = count + 1 end
	end
	return count
end

-- One pip per rank: light = learned (or your pet has it), green = can tame now, dark = later.
local function DrawPips(row, ability)
	row.pips = row.pips or {}
	local count = #ability.ranks
	for index, rank in ipairs(ability.ranks) do
		local pip = row.pips[index]
		if not pip then
			pip = row:CreateTexture(nil, "ARTWORK")
			pip:SetSize(4, 10)
			row.pips[index] = pip
		end
		pip:ClearAllPoints()
		pip:SetPoint("RIGHT", row, "RIGHT", -8 - (count - index) * 6, 0)
		local status, _, done = Status(ability, rank)
		local key = status == "Can tame now" and "ok" or ((done or Known(ability, rank)) and "muted" or "line")
		local r, g, b = Style.Color(key)
		pip:SetColorTexture(r, g, b, 1)
		pip:Show()
	end
	for index = count + 1, #row.pips do row.pips[index]:Hide() end
	row.name:SetPoint("RIGHT", row, "RIGHT", -8 - count * 6 - 4, 0)
end

local function RefreshList()
	local total = 0
	for index, ability in ipairs(ns.Data.PetAbilities) do
		local row = page.rows[index]
		if row then DrawPips(row, ability) end
		total = total + CanTameCount(ability)
	end
	page.rows.next.count:SetText(total > 0 and (total .. " to tame") or "")
end

local function RefreshPetLine()
	local family = PetFamily()
	if family then
		local level = PetLevel()
		page.petLabel:Show()
		page.petValue:SetText(level and ("%s, level %d"):format(family, level) or family)
		page.petValue:SetTextColor(Style.Color("text"))
	else
		page.petLabel:Hide()
		page.petValue:SetText("No pet out")
		page.petValue:SetTextColor(Style.Color("faint"))
	end
end

-- The selection slides from the row it was on (140 ms); it never appears from nowhere.
local function MoveSelection(animate)
	local row = page.rows[selectedAbility]
	if not row then return end
	local sel, to = page.sel, row.y
	local from = page.selY or to
	page.selY = to
	if not animate or from == to then
		Motion.Stop(sel, "slide")
		sel:ClearAllPoints()
		sel:SetPoint("TOPLEFT", 0, -to)
		return
	end
	Motion.Run(sel, "slide", 0.14, 0, function(p)
		sel:ClearAllPoints()
		sel:SetPoint("TOPLEFT", 0, -(from + (to - from) * p))
	end)
end

--------------------------------------------------------------------------------
-- Fastest: per family, the beasts with the shortest attack speed
--------------------------------------------------------------------------------

local SECTION_HEAD, SECTION_GAP = 30, 12
local SORT_BAR = 30 -- the Sort / scope switches above the columns
local FASTEST_COLS = { { "Beast", 12 }, { "Level", 214 }, { "Attack speed", 264 }, { "Damage", 344 }, { "DPS", 404 }, { "Zone", 452 } }
local SORT_COL = { speed = 3, damage = 4, dps = 5 } -- the column whose heading lights up for each order
local BASE_SPEED = 2.0 -- DPS 100 = a pet of this speed at 100% damage

-- The family's damage modifier (1.10 = +10%), from Data/HunterPets.lua's PetFamilyDamage: the family's "Tamed Pet
-- Passive" spell in the client's tables, same as Classic Era's. Measured on Forever 2026-10-03 with /spookie petdmg
-- (a probe that went in 0.99.85): Bear against Spider gave 1.175, Classic's 107% / 91% = 1.176, and Carrion Bird,
-- Crocolisk and Turtle fell on the same line. nil for a family the data has no modifier for.
local function FamilyDamage(family)
	local mods = ns.Data.PetFamilyDamage
	local mod = mods and mods[family]
	if type(mod) == "number" and mod > 0 then return mod end
end

-- Relative damage per second: the family modifier over the attack speed, 100 = a 2.0 s pet at 100%. It takes every
-- hit to be the same size whatever the speed; beta tests show faster pets hit a little softer (see the foot line).
local function DpsIndex(beast)
	return (FamilyDamage(beast.family) or 1) * BASE_SPEED / beast.speed * 100
end

-- The shortest attack speed first; ties: the lowest level, then the name.
local function FasterFirst(a, b)
	if a.speed ~= b.speed then return a.speed < b.speed end
	local la, lb = LowLevel(a), LowLevel(b)
	if la ~= lb then return la < lb end
	return a.name < b.name
end

-- a before b in the order `key`: "speed", "dps" (highest first) or "damage" (the family modifier, highest first;
-- ties by speed). Unknown modifiers count as 0 for Damage, so they sink.
local function Before(key, a, b)
	if key == "dps" then
		local da, dbi = DpsIndex(a), DpsIndex(b)
		if da ~= dbi then return da > dbi end
	elseif key == "damage" then
		local ma, mb = FamilyDamage(a.family) or 0, FamilyDamage(b.family) or 0
		if ma ~= mb then return ma > mb end
	end
	return FasterFirst(a, b)
end

-- Every beast of every rank once (the same npc in several ranks counts once; recorded beasts too), by family.
-- Returns the sections { family, beasts } and the families left out for want of speed data, and how many beasts there
-- are and how many carry a speed. scope "family": one section per family, its beasts in the order `key`, cut to
-- FASTEST_SHOWN; the families alphabetical for Speed, else by their first beast in that order (within a family every
-- beast has the same modifier, so DPS and Damage reorder the families, not the beasts). scope "all": one section
-- "All families" of the best ALL_SHOWN beasts across every family.
-- maxLevel (optional): beasts whose lowest level is above it are left out ("Tameable" switch); a family left
-- with none is simply not shown (it is not counted as lacking speed data).
local function FastestByFamily(key, scope, maxLevel)
	key = SORT_COL[key] and key or "speed"
	local byFamily, families, seen, pool, filtered = {}, {}, {}, {}, {}
	local total, timed = 0, 0
	for _, ability in ipairs(ns.Data.PetAbilities or {}) do
		for _, rank in ipairs(ability.ranks or {}) do
			for _, beast in ipairs(Beasts(rank)) do
				local id = (type(beast.id) == "number" and beast.id > 0) and beast.id or beast.name
				if id and not seen[id] then
					seen[id] = true
					total = total + 1
					local family = beast.family or "Unknown"
					if not byFamily[family] then
						byFamily[family] = {}
						families[#families + 1] = family
					end
					if type(beast.speed) == "number" and beast.speed > 0 then
						timed = timed + 1
						if maxLevel and LowLevel(beast) > maxLevel then
							filtered[family] = true
						else
							table.insert(byFamily[family], beast)
							pool[#pool + 1] = beast
						end
					end
				end
			end
		end
	end
	table.sort(families)
	local sections, omitted = {}, {}
	for _, family in ipairs(families) do
		local list = byFamily[family]
		if #list == 0 then
			if not filtered[family] then omitted[#omitted + 1] = family end
		elseif scope ~= "all" then
			table.sort(list, function(a, b) return Before(key, a, b) end)
			for index = #list, FASTEST_SHOWN + 1, -1 do list[index] = nil end
			sections[#sections + 1] = { family = family, beasts = list }
		end
	end
	if scope == "all" then
		table.sort(pool, function(a, b) return Before(key, a, b) end)
		for index = #pool, ALL_SHOWN + 1, -1 do pool[index] = nil end
		if #pool > 0 then sections[1] = { family = "All families", beasts = pool, all = true } end
	elseif key ~= "speed" then
		table.sort(sections, function(a, b)
			local x, y = a.beasts[1], b.beasts[1]
			if Before(key, x, y) then return true end
			if Before(key, y, x) then return false end
			return a.family < b.family
		end)
	end
	return sections, omitted, total, timed
end

-- "Rare Elite" after the name, as the beast tooltip names it; in the All families ranking the family before it.
local function FastestName(beast, withFamily)
	local text = BeastName(beast)
	if withFamily then text = text .. "  " .. KeyHex("muted") .. (beast.family or "?") .. "|r" end
	local tag = CLASSIFICATION[beast.rank]
	if tag then text = text .. "  " .. KeyHex("muted") .. tag .. "|r" end
	return text
end

-- "110%", or a faint dash for a family without a modifier in the data.
local function DamageText(beast)
	local mod = FamilyDamage(beast.family)
	if not mod then return KeyHex("faint") .. "-|r" end
	return ("%d%%"):format(math.floor(mod * 100 + 0.5))
end

local function DpsText(beast)
	return tostring(math.floor(DpsIndex(beast) + 0.5))
end

-- The speed's colour, as in the beast tooltip: fast green, slow quiet.
local function SpeedColorKey(speed)
	if speed <= FAST_SPEED then return "ok" end
	if speed >= SLOW_SPEED then return "muted" end
	return "text"
end

-- onSort(value) / onScope(value): the two switches above the columns were clicked.
local function NewFastest(parent, onSort, onScope, onShow)
	local fast = CreateFrame("Frame", nil, parent)
	fast:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -TOP)
	fast:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", ns.Panel.CONTENT, page.foot)
	fast:Hide()
	local width = ns.Panel.CONTENT
	-- The order (Speed | DPS | Damage) at the left, the scope (By family | All) at the right; the same switch as
	-- Abilities | Fastest, cyan only on the chosen part.
	fast.sortLabel = Style.Text(fast, 11, "muted")
	fast.sortLabel:SetPoint("TOPLEFT", 12, -4)
	fast.sortLabel:SetText("Sort")
	fast.sort = ns.Widgets.Segmented(fast, {
		choices = { { value = "speed", label = "Speed" }, { value = "dps", label = "DPS" }, { value = "damage", label = "Damage" } },
		onChange = onSort,
	})
	fast.sort:SetPoint("TOPLEFT", 12 + math.ceil(fast.sortLabel:GetStringWidth()) + 8, 0)
	fast.scope = ns.Widgets.Segmented(fast, {
		choices = { { value = "family", label = "By family" }, { value = "all", label = "All" } },
		onChange = onScope,
	})
	fast.scope:SetPoint("TOPRIGHT", fast, "TOPLEFT", width - 12, 0)
	-- Which beasts: every level, or only those the hunter can tame now (2026-10-03: hide the ones above your level).
	fast.show = ns.Widgets.Segmented(fast, {
		choices = { { value = "all", label = "All levels" }, { value = "tameable", label = "Tameable now" } },
		onChange = onShow,
	})
	fast.show:SetPoint("TOPRIGHT", fast.scope, "TOPLEFT", -12, 0)
	fast.cols = CreateFrame("Frame", nil, fast)
	fast.cols:SetPoint("TOPLEFT", 0, -SORT_BAR)
	fast.cols:SetSize(width, 22)
	Hairline(fast.cols, "line")
	fast.colText = {}
	for index = 1, #FASTEST_COLS do fast.colText[index] = Style.Text(fast.cols, 11, "muted") end
	SetCols(fast, FASTEST_COLS)
	local scroll = CreateFrame("ScrollFrame", nil, fast)
	scroll:SetPoint("TOPLEFT", fast.cols, "BOTTOMLEFT")
	scroll:SetPoint("BOTTOMRIGHT")
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", OnDetailWheel)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(width, 1)
	scroll:SetScrollChild(child)
	fast.scroll, fast.child = scroll, child
	fast.mark = Style.Solid(child, "OVERLAY", "accent") -- the arrow's beast (as in a rank's drawer)
	fast.mark:SetSize(2, BEAST_ROW)
	fast.mark:Hide()
	fast.note = Style.Text(child, 11, "faint")
	fast.note:SetJustifyH("LEFT")
	fast.note:SetWidth(width - 24)
	fast.heads, fast.rows, fast.sections = {}, {}, {}
	return fast
end

-- A family's heading: its name (14) and a rule to the right edge (docs/DESIGN.md, "Lines, not boxes").
local function AcquireFastHead(fast, index)
	local head = fast.heads[index]
	if not head then
		head = CreateFrame("Frame", nil, fast.child)
		head:SetSize(ns.Panel.CONTENT, SECTION_HEAD)
		head.title = Style.Text(head, 14, "text")
		head.title:SetPoint("BOTTOMLEFT", 12, 6)
		head.rule = Style.Solid(head, "BORDER", "line")
		head.rule:SetHeight(1)
		head.rule:SetPoint("LEFT", head.title, "RIGHT", 10, 0)
		head.rule:SetPoint("RIGHT", head, "RIGHT", -12, 0)
		fast.heads[index] = head
	end
	head:Show()
	return head
end

local function MoveFastMark(fast, row, animate)
	local mark, to = fast.mark, row.y
	Motion.Stop(mark, "slide")
	Motion.Stop(mark, "fade")
	if animate and mark:IsShown() and fast.markY then
		local from = fast.markY
		Motion.Run(mark, "slide", 0.14, 0, function(p)
			mark:ClearAllPoints()
			mark:SetPoint("TOPLEFT", 0, -(from + (to - from) * p))
		end)
	else
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", 0, -to)
		mark:Show()
		if animate then Motion.Run(mark, "fade", 0.12, 0, function(p) mark:SetAlpha(p) end) else mark:SetAlpha(1) end
	end
	fast.markY = to
end

local function AcquireFastRow(fast, index)
	local row = fast.rows[index]
	if not row then
		row = ns.TooltipModel.Own(CreateFrame("Button", nil, fast.child)) -- ours: its tooltip may be redrawn when the model loads
		row:SetHeight(BEAST_ROW)
		row.hover = Hover(row)
		row.hair = Hairline(row)
		row.name = Style.Text(row, 12, "text")
		Column(row.name, 12, 196)
		row.name.cutWithTip = true -- "Hakkari Frostwing  Wind Serpent  Elite": the beast's tooltip names it whole
		row.level = Style.Text(row, 11, "muted")
		Column(row.level, 214, 46)
		row.speed = Style.Text(row, 11, "text")
		Column(row.speed, 264, 76)
		row.damage = Style.Text(row, 11, "muted") -- quiet: a family-wide value, the same on every row of a family
		Column(row.damage, 344, 56)
		row.dps = Style.Text(row, 11, "text")
		Column(row.dps, 404, 44)
		row.zone = Style.Text(row, 11, "muted")
		Column(row.zone, 452, ns.Panel.CONTENT - 464)
		-- The same tooltip and the same click as a beast row under a rank (BeastTooltip, PointAt).
		row:SetScript("OnEnter", function(self)
			self.hover:Show()
			if self.beast then BeastTooltip(self, self.beast) end
		end)
		row:SetScript("OnLeave", function(self) self.hover:Hide() HideTip() end)
		row:SetScript("OnClick", Guard(function(self)
			if not self.beast then return end
			PointAt(self.beast)
			if arrowBeast == self.beast then MoveFastMark(fast, self, true) end
		end))
		fast.rows[index] = row
	end
	row:Show()
	return row
end

local function DrawFastest(fast)
	local tame = TameLevel()
	local sections, omitted, total, timed = FastestByFamily(fastSort, fastScope, fastTameable and tame or nil)
	fast.sort:SetValue(fastSort)
	fast.scope:SetValue(fastScope)
	fast.show:SetValue(fastTameable and "tameable" or "all")
	-- The heading of the column the order goes by reads in full text colour, the others quiet.
	fast.lit = SORT_COL[fastSort]
	for index, text in ipairs(fast.colText) do text:SetTextColor(Style.Color(index == fast.lit and "text" or "muted")) end
	local y, heads, rows, markRow = 8, 0, 0, nil
	fast.sections = {}
	for s, section in ipairs(sections) do
		if s > 1 then y = y + SECTION_GAP end
		heads = heads + 1
		local head = AcquireFastHead(fast, heads)
		head:ClearAllPoints()
		head:SetPoint("TOPLEFT", 0, -y)
		head.title:SetText(section.family)
		y = y + SECTION_HEAD
		local drawn = { family = section.family, rows = {} }
		fast.sections[s] = drawn
		for _, beast in ipairs(section.beasts) do
			rows = rows + 1
			local row = AcquireFastRow(fast, rows)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 0, -y)
			row:SetPoint("TOPRIGHT", 0, -y)
			row.y, row.beast = y, beast
			local quiet = beast.inside or LowLevel(beast) > tame
			row.name:SetText(FastestName(beast, section.all))
			SetBeastNameColor(row.name, beast, quiet and "muted" or "text")
			row.level:SetText(beast.level)
			row.level:SetTextColor(LevelColor(LowLevel(beast)))
			row.speedKey = SpeedColorKey(beast.speed)
			row.speed:SetText(Seconds(beast.speed) .. " s")
			row.speed:SetTextColor(Style.Color(row.speedKey))
			row.damage:SetText(DamageText(beast))
			row.dps:SetText(DpsText(beast))
			row.zone:SetText(beast.inside and (ZoneName(beast) .. "  " .. KeyHex("faint") .. "dungeon|r") or ZoneName(beast))
			if beast == arrowBeast then markRow = row end
			drawn.rows[#drawn.rows + 1] = row
			y = y + BEAST_ROW
		end
	end
	for index = heads + 1, #fast.heads do fast.heads[index]:Hide() end
	for index = rows + 1, #fast.rows do
		fast.rows[index]:Hide()
		fast.rows[index].beast = nil
	end
	if markRow then MoveFastMark(fast, markRow, false) else
		Motion.Stop(fast.mark, "slide")
		fast.mark:Hide()
		fast.markY = nil
	end
	-- The foot line: what is left out, and how much of the data has a speed at all.
	local parts = {}
	if #omitted > 0 then
		parts[#parts + 1] = ("%d %s left out, no attack speed known: %s"):format(#omitted, #omitted == 1 and "family" or "families", table.concat(omitted, ", "))
	end
	parts[#parts + 1] = ("%d of %d beasts have an attack speed"):format(timed, total)
	-- What Damage and DPS are, and how sure they are (sources: Data/HunterPets.lua's PetFamilyDamage, build-pets.js).
	local lines = { table.concat(parts, "  ·  "),
		"Damage: the family's damage modifier from the game client's pet passives, the same as Classic's - measured on Forever (a level 25 Spider hits 1.175x a Bear's, 107% / 91%).",
		("DPS: damage over attack speed, 100 = a %.1f s pet at 100%%. Beta tests show pet damage on Forever is not evened out by attack speed, but faster pets hit a little softer, so the real gaps are smaller than shown."):format(BASE_SPEED) }
	if fastScope ~= "all" and fastSort ~= "speed" then
		lines[#lines + 1] = "Within a family every beast has the same damage, so DPS and Damage order the families; All ranks the beasts across families."
	end
	fast.note:SetText(table.concat(lines, "\n"))
	fast.note:ClearAllPoints()
	fast.note:SetPoint("TOPLEFT", 12, -(y + SECTION_GAP))
	y = y + SECTION_GAP + fast.note:GetStringHeight() + 8
	fast.child:SetHeight(math.max(1, y))
end

--------------------------------------------------------------------------------
-- Page
--------------------------------------------------------------------------------

local function Refresh()
	if not page or not page:IsShown() then return end
	RefreshPetLine()
	if tab == "fastest" then
		DrawFastest(page.fast)
		return
	end
	RefreshList()
	local view = page.view
	if selectedAbility == "next" then DrawNext(view)
	elseif selectedAbility == "trainer" then DrawTrainer(view)
	else
		local ability = ns.Data.PetAbilities[selectedAbility]
		if not ability then
			selectedAbility = "next"
			DrawNext(view)
		else
			DrawAbility(view, ability)
		end
	end
end

-- The beast as the rare tracker (Modules/Guide/Rares.lua, ns.RareTracker) wants it: its target button, the alert
-- when it comes in sight and the skull, as for a rare clicked on the map.
local function TrackEntry(beast)
	local ring = (beast.rank == 2 and "elite") or (beast.rank == 4 and "rare") or false
	return { id = beast.id, name = beast.name, level = beast.level, display = beast.display, family = beast.family, type = "Beast",
		elite = Elite(beast), rankText = CLASSIFICATION[beast.rank] or "Beast", ring = ring }
end

local function Track(beast, place)
	if ns.RareTracker then ns.RareTracker.Track(TrackEntry(beast), place) end
end

-- The arrow to a beast, as before: its nearest spot, and the rank's beasts on the world map. The beast is tracked
-- too (see TrackEntry); one inside a dungeon or without a known spot gets the tracking without an arrow. From Fastest
-- there is no ability or rank: the map shows that beast's own spots and the note lists everything it teaches.
PointAt = function(beast, ability, rank, block, row)
	selectedRank = rank
	pinnedBeast = not rank and beast or nil
	ns.Nav.RefreshPins("beasts")
	if not HasPlace(beast) then
		SayNoArrow(beast.inside and ("%s%s|r lives inside %s: no arrow"):format(KeyHex("text"), beast.name, ZoneName(beast))
			or ("%s%s|r has no known spot yet: no arrow"):format(KeyHex("text"), beast.name))
		Track(beast)
		return
	end
	local place = NearestSpot(beast)
	if not place then return end
	place.title = beast.name
	if ability and rank then
		place.note = ("%s, level %s - teaches %s (Rank %d)"):format(beast.zone, beast.level, ability.name, rank.rank)
	else
		local teaches = TeachesText(beast)
		place.note = ("%s, level %s"):format(beast.zone, beast.level) .. (teaches ~= "" and (" - teaches " .. teaches) or "")
	end
	place.trackID = beast.id -- the same beast clicked again keeps its tracking (see Nav.OnTarget in Rares.lua)
	-- With the arrow off (Nav.Lead says so in chat): the beast is tracked without an arrow, as one with no known spot.
	if not ns.Nav.Lead(place, "hunter pets") then
		Track(beast)
		SetFooter(("%s%s|r: the arrow is off"):format(KeyHex("text"), beast.name))
		return
	end
	Track(beast, place)
	arrowBeast = beast
	if block and row then MoveMark(block, row) end
	SetFooter(("Arrow to %s%s|r, %s  ·  Its spots are on the world map"):format(KeyHex("text"), beast.name, beast.zone))
end

-- A new ability always opens with every rank folded. The highlight slides; the old detail fades out (100 ms) while
-- the new one arrives from the list's side (180 ms, 6 units).
SelectAbility = function(key, instant)
	if not instant and key == selectedAbility then return end
	selectedAbility, selectedRank, arrowBeast, pinnedBeast = key, nil, nil, nil
	expanded, showAll = {}, {}
	MoveSelection(not instant)
	local old = page.view
	local view = old
	if not instant then view = old == page.views[1] and page.views[2] or page.views[1] end
	page.view = view
	for _, block in ipairs(view.blocks) do
		block.tweening, block.markY = nil, nil
		Motion.Stop(block, "height")
		block.inner.mark:Hide()
	end
	Motion.Stop(view.scroll, "scroll")
	view.scroll:SetVerticalScroll(0)
	RestFooter()
	Refresh()
	Motion.Stop(view, "arrive")
	if instant then
		for _, other in ipairs(page.views) do
			if other ~= view then
				Motion.Stop(other, "arrive")
				other:Hide()
			end
		end
		PlaceView(view, 0)
		view:SetAlpha(1)
		view:Show()
	else
		local alpha = old:GetAlpha()
		Motion.Run(old, "arrive", 0.1, 0, function(p) old:SetAlpha(alpha * (1 - p)) end, function() old:Hide() end)
		view:SetAlpha(0)
		PlaceView(view, -6)
		view:Show()
		Motion.Run(view, "arrive", 0.18, Delay(0.04), function(p)
			view:SetAlpha(p)
			PlaceView(view, -6 * (1 - p))
		end)
	end
	ns.Nav.RefreshPins("beasts")
end

-- The chosen tab, kept per character (an unknown value reads as Abilities).
local function SavedTab()
	if not db then return "abilities" end
	return PerCharacter("view").tab == "fastest" and "fastest" or "abilities"
end

-- Shows the tab in `tab`: the other one fades out (100 ms) while this one fades in where it stands (180 ms) - the
-- whole page changes, so nothing slides. Without animate both are at their end at once.
local function ShowTab(animate)
	local fast = tab == "fastest"
	local show, hide = fast and page.fast or page.abilities, fast and page.abilities or page.fast
	page.tabs:SetValue(tab)
	Motion.Stop(show, "arrive")
	Motion.Stop(hide, "arrive")
	if animate and hide:IsShown() then
		local alpha = hide:GetAlpha()
		Motion.Run(hide, "arrive", 0.1, 0, function(p) hide:SetAlpha(alpha * (1 - p)) end, function() hide:Hide() hide:SetAlpha(1) end)
	else
		hide:Hide()
		hide:SetAlpha(1)
	end
	show:Show()
	RestFooter()
	Refresh()
	if animate then
		show:SetAlpha(0)
		Motion.Run(show, "arrive", 0.18, Delay(0.04), function(p) show:SetAlpha(p) end)
	else
		show:SetAlpha(1)
	end
end

-- Fastest's order and scope, kept per character (unknown values read as Speed / By family).
local function LoadFastOrder()
	local view = db and PerCharacter("view") or {}
	fastSort = SORT_COL[view.fastSort] and view.fastSort or "speed"
	fastScope = view.fastScope == "all" and "all" or "family"
	fastTameable = view.fastTameable == true
end

-- A switch above Fastest's columns clicked: kind "sort" or "scope". The list is redrawn from the top.
local function SelectFastOrder(kind, value)
	if kind == "sort" then
		fastSort = SORT_COL[value] and value or "speed"
	elseif kind == "show" then
		fastTameable = value == "tameable"
	else
		fastScope = value == "all" and "all" or "family"
	end
	if db then
		local view = PerCharacter("view")
		view.fastSort, view.fastScope, view.fastTameable = fastSort, fastScope, fastTameable
	end
	Motion.Stop(page.fast.scroll, "scroll")
	page.fast.scroll:SetVerticalScroll(0)
	RestFooter()
	Refresh()
end

local function SelectTab(value, animate)
	value = value == "fastest" and "fastest" or "abilities"
	if db then PerCharacter("view").tab = value end
	if value == tab and page.fast:IsShown() == (value == "fastest") then return end
	tab = value
	if tab == "fastest" then
		Motion.Stop(page.fast.scroll, "scroll")
		page.fast.scroll:SetVerticalScroll(0)
	end
	ShowTab(animate)
end

-- opts.embedded (menu v3: the area under the Hunter pets page's title row, UI/Panel.lua): no title of its own and no footer
-- of its own (the page has both), the Abilities | Fastest switch at y 0 and the lists 32 under it. No introduction or
-- "?" on an options page (user, 2026-11-09).
local function Build(frame, opts)
	page = frame
	opts = opts or {}
	local embedded = opts.embedded and opts.titleAnchor ~= nil
	page.Refresh = Guard(Refresh)
	local content = ns.Panel.CONTENT
	TOP = embedded and 32 or 36
	page.foot = embedded and 0 or ns.Panel.FOOTER -- the room under the lists: the footer's, or none

	local title
	if not embedded then
		title = Style.Text(frame, 18, "text")
		title:SetPoint("TOPLEFT", 0, 0)
		title:SetText("Hunter pets")
	end
	page.petValue = Style.Text(frame, 12, "text")
	page.petValue:SetPoint("TOPRIGHT", frame, "TOPLEFT", content, -4)
	page.petLabel = Style.Text(frame, 11, "muted")
	page.petLabel:SetPoint("RIGHT", page.petValue, "LEFT", -6, 0)
	page.petLabel:SetText("Your pet")

	-- The tab switch beside the title: the abilities (the list and its detail) or Fastest.
	page.tabs = ns.Widgets.Segmented(frame, {
		choices = { { value = "abilities", label = "Abilities" }, { value = "fastest", label = "Fastest" } },
		onChange = Guard(function(value) SelectTab(value, true) end),
	})
	if embedded then
		page.tabs:SetPoint("TOPLEFT", 0, 0)
	else
		page.tabs:SetPoint("LEFT", title, "RIGHT", 16, 0)
	end
	page.abilities = CreateFrame("Frame", nil, frame)
	page.abilities:SetAllPoints()
	page.fast = NewFastest(frame, Guard(function(value) SelectFastOrder("sort", value) end), Guard(function(value) SelectFastOrder("scope", value) end), Guard(function(value) SelectFastOrder("show", value) end))

	-- The list scrolls when it is longer than the page (the Forever abilities make it so).
	local listScroll = CreateFrame("ScrollFrame", nil, page.abilities)
	listScroll:SetPoint("TOPLEFT", 0, -TOP)
	listScroll:SetPoint("BOTTOMLEFT", 0, page.foot + 4)
	listScroll:SetWidth(LIST_WIDTH)
	listScroll:EnableMouseWheel(true)
	listScroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * LIST_ROW * 3)))
	end)
	local list = CreateFrame("Frame", nil, listScroll)
	list:SetWidth(LIST_WIDTH)
	listScroll:SetScrollChild(list)

	page.sel = CreateFrame("Frame", nil, list)
	page.sel:SetSize(LIST_WIDTH, LIST_ROW)
	page.sel:SetPoint("TOPLEFT")
	Style.Solid(page.sel, "BACKGROUND", "panel"):SetAllPoints()
	local edge = Style.Solid(page.sel, "ARTWORK", "accent")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)

	page.rows = {}
	local y = 0
	-- tooltip: adds our own lines; spell (optional): returns a spell ID and lines for SpellTip, used first.
	local function Row(key, icon, text, tooltip, spell)
		local row = CreateFrame("Button", nil, list)
		row:SetSize(LIST_WIDTH, LIST_ROW)
		row:SetPoint("TOPLEFT", 0, -y)
		row:SetFrameLevel(page.sel:GetFrameLevel() + 2)
		row.y = y
		row.hover = Hover(row)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(16, 16)
		row.icon:SetPoint("LEFT", 8, 0)
		row.icon:SetTexture(icon)
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		row.name = Style.Text(row, 12, "text")
		row.name:SetPoint("LEFT", row.icon, "RIGHT", 7, 0)
		row.name:SetPoint("RIGHT", -8, 0)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.name:SetText(text)
		row:SetScript("OnEnter", function(self)
			self.hover:SetShown(selectedAbility ~= key)
			if spell and SpellTip(self, spell()) then return end
			if tooltip then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				tooltip()
				GameTooltip:Show()
			end
		end)
		row:SetScript("OnLeave", function(self) self.hover:Hide() HideTip() end)
		row:SetScript("OnClick", Guard(function(self)
			self.hover:Hide()
			SelectAbility(key)
		end))
		page.rows[key] = row
		y = y + LIST_ROW
		return row
	end
	local function Gap()
		local line = Style.Solid(list, "BORDER", "hair")
		line:SetPoint("TOPLEFT", 10, -(y + 4))
		line:SetSize(LIST_WIDTH - 20, 1)
		y = y + LIST_GAP
	end

	local nextRow = Row("next", NEXT_ICON, "Next ranks", function()
		GameTooltip:AddLine("Next ranks", 1, 1, 1)
		TipLine("Every rank you can tame now, what your pet still needs taught, and what the next levels bring.", "muted", true)
	end)
	nextRow.count = Style.Text(nextRow, 11, "ok")
	nextRow.count:SetPoint("RIGHT", -8, 0)
	nextRow.name:SetPoint("RIGHT", nextRow.count, "LEFT", -6, 0)
	Gap()

	-- Forever's own abilities go under their own heading, after the ones the game always had.
	-- The ability's own lines: under its spell tooltip (the rank ShownRank picks), or alone without one.
	local function AbilityLines(ability)
		local lines = {}
		local learned = 0
		for _, rank in ipairs(ability.ranks) do
			local _, _, done = Status(ability, rank)
			if done or Known(ability, rank) then learned = learned + 1 end
		end
		lines[#lines + 1] = { ("Learned %d of %d ranks"):format(learned, #ability.ranks), "text" }
		for _, rank in ipairs(ability.ranks) do
			if Status(ability, rank) == "Can tame now" then lines[#lines + 1] = { ("Rank %d: can tame now"):format(rank.rank), "ok" } end
		end
		if PetFamily() and petRanks[ability.name] then lines[#lines + 1] = ("Your pet has rank %d"):format(petRanks[ability.name]) end
		return lines
	end
	local function AbilityRow(index, ability)
		Row(index, AbilityIcon(ability), ability.name, function()
			GameTooltip:AddLine(ability.name, 1, 1, 1)
			for _, line in ipairs(AbilityLines(ability)) do
				if type(line) == "table" then TipLine(line[1], line[2]) else TipLine(line, "muted") end
			end
		end, function()
			local rank = ShownRank(ability)
			if not rank then return end
			local lines = AbilityLines(ability)
			table.insert(lines, 1, RankLine(rank))
			return rank.spellId, lines
		end)
	end
	local forever = {}
	for index, ability in ipairs(ns.Data.PetAbilities) do
		if ability.forever then forever[#forever + 1] = index else AbilityRow(index, ability) end
	end
	if #forever > 0 then
		local heading = Style.Text(list, 11, "muted")
		heading:SetPoint("LEFT", list, "TOPLEFT", 8, -(y + LIST_ROW / 2))
		heading:SetText("New in Forever")
		local rule = Style.Solid(list, "BORDER", "hair")
		rule:SetHeight(1)
		rule:SetPoint("LEFT", heading, "RIGHT", 8, 0)
		rule:SetPoint("RIGHT", list, "TOPLEFT", LIST_WIDTH - 2, -(y + LIST_ROW / 2))
		y = y + LIST_ROW
		for _, index in ipairs(forever) do AbilityRow(index, ns.Data.PetAbilities[index]) end
	end
	Gap()
	Row("trainer", TRAINER_ICON, "From a pet trainer")
	list:SetHeight(y)

	local pane = Style.Solid(page.abilities, "BORDER", "line")
	pane:SetPoint("TOPLEFT", LIST_WIDTH + 10, -TOP)
	pane:SetPoint("BOTTOMLEFT", LIST_WIDTH + 10, page.foot)
	pane:SetWidth(1)

	page.views = { NewView(page.abilities), NewView(page.abilities) }
	page.view = page.views[1]

	-- The footer: the page's two most useful hints, or what the last click did (embedded: kept, not shown - the page's own
	-- footer is under its sections).
	local footer = CreateFrame("Frame", nil, frame)
	if embedded then footer:Hide() end
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", content, 0)
	footer:SetHeight(ns.Panel.FOOTER)
	local footerLine = Style.Solid(footer, "BORDER", "line")
	footerLine:SetPoint("TOPLEFT")
	footerLine:SetPoint("TOPRIGHT")
	footerLine:SetHeight(1)
	page.footerText = Style.Text(footer, 11, "muted")
	page.footerText:SetPoint("LEFT", 0, -1)
	page.footerText:SetPoint("RIGHT", 0, -1)
	page.footerText:SetJustifyH("LEFT")
	page.footerText:SetWordWrap(false)
end

--------------------------------------------------------------------------------
-- Map layer: every known spot of the beasts that teach the chosen rank
--------------------------------------------------------------------------------

local function BeastPins(mapID)
	local beasts = selectedRank and Beasts(selectedRank) or (pinnedBeast and { pinnedBeast })
	if not beasts then return end
	local list = {}
	for _, beast in ipairs(beasts) do
		if not beast.inside then
			for _, spot in ipairs(beast.spots or {}) do
				local place = { c = spot[1], wx = spot[2], wy = spot[3], title = beast.name, note = ("%s, level %s"):format(beast.zone, beast.level) }
				local x, y = ns.Nav.PlaceOnMap(place, mapID)
				if x then
					list[#list + 1] = { x = x, y = y, dot = true, title = beast.name,
						lines = { beast.family .. ", level " .. beast.level }, place = place, color = { 1, 0.85, 0.4 } }
				end
			end
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

for _, ability in ipairs(ns.Data.PetAbilities or {}) do abilityNames[ability.name] = true end

-- Spells and the pet change in bursts (SPELLS_CHANGED and PET_BAR_UPDATE come several at a time): one re-read of the
-- pet's spell book and one redraw a moment after the first of them. The tooltip asks ns.HunterPetsLearned each time it
-- is shown, so it follows without a cache of its own.
local REFRESH_DELAY = 0.2
local RefreshSoon = ns.Debounce(REFRESH_DELAY, Guard(function()
	ReadPetSpellBook()
	if page then page.Refresh() end
end))

-- LEARNED_SPELL_IN_TAB and CRAFT_UPDATE are the older clients' names: registered only where this client has them.
local LEARN_EVENTS = { "PLAYER_LEVEL_UP", "PET_BAR_UPDATE", "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "LEARNED_SPELL_IN_TAB",
	"PET_SPELLS_CHANGED", "CRAFT_UPDATE", "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED" }

local events = CreateFrame("Frame")
-- Pet bar events a frame later (ns.PetEventsLater, rulebook "Events fired inside a secure call"): PET_BAR_UPDATE comes
-- inside a /petfollow macro's PetFollow() in combat (2026-11-09: PetActionButton1:SetShown blocked again).
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event)
	if event == "TRAINER_UPDATE" or event == "TRAINER_SHOW" then
		ReadBeastTraining()
	elseif event == "TRAINER_CLOSED" then
		TrainerClosed()
	else
		RefreshSoon()
	end
end)))

local function Refresh_(settings)
	db = settings
	events:UnregisterAllEvents()
	if db.enabled then
		events:RegisterUnitEvent("UNIT_PET", "player")
		if C_EventUtils.IsEventValid("UNIT_LEVEL") then events:RegisterUnitEvent("UNIT_LEVEL", "pet") end
		for _, event in ipairs(LEARN_EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		ReadPetSpellBook()
	end
	if ns.PetRecorder then ns.PetRecorder.onChange = function() if page then page.Refresh() end ns.Nav.RefreshPins("beasts") end end -- optional, see Beasts
	if ns.PetRecorder and ns.PetRecorder.Listen then ns.PetRecorder.Listen() end -- records while this guide or pet tooltips are on
	if page then page.Refresh() end
end

-- The beasts follow the Hunter pets guide's switch (0.89.3: no longer Map and arrow's module switch).
ns.Nav.AddLayer("beasts", "Beasts for the chosen pet ability", Guard(BeastPins), { group = "Guide",
	feature = function() local F = ns.Features return F and F.IsOn(F.Get("hunterPetGuide")) end })

ns.RegisterModule(MODULE_ID, {
	group = "Guide",
	title = "Hunter pets",
	classOnly = "HUNTER",
	defaults = { enabled = true, learned = {}, trained = {}, view = {} },
	neutral = { enabled = false }, -- 0.88.8: the setup's Off is every feature off
	OnEnable = Refresh_,
	Refresh = Refresh_,
})

-- 0.88.8: a fresh install's (the setup's Off) switch went from on to off. A difference from it written before (a profile
-- string, a package, the preset's Quality of life) that leaves the switch out still means on.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "enabled", true)

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	footer = "Click a beast for an arrow and its spots on the map  ·  Right-click a row to reset it", -- (the rows are the sections under the lists)
	overlay = {
		ShouldShow = function() return true end,
		Build = Build,
		OnShow = Guard(function()
			ReadPetSpellBook()
			tab = SavedTab()
			LoadFastOrder()
			SelectAbility(selectedAbility, true)
			ShowTab(false)
		end),
		OnHide = HideTip,
	},
}

-- For the harness (docs/harness/run.lua): choose an entry, click a rank, and read what the page shows.
ns.HunterPetsPage = {
	Select = function(key) SelectAbility(key) end,
	SetTab = function(value) -- the tab switch clicked: "abilities" or "fastest"
		if page then page.tabs:SetValue(value) SelectTab(value, true) end
	end,
	Tab = function() -- the tab shown, and which of the two parts of the page are up
		return tab, page and page.fast:IsShown(), page and page.abilities:IsShown()
	end,
	SetFastOrder = function(kind, value) -- a click on Fastest's Sort ("sort": speed/dps/damage) or scope ("scope": family/all) or show ("show": all/tameable) switch
		if not page then return end
		local switch = (kind == "sort" and page.fast.sort) or (kind == "show" and page.fast.show) or page.fast.scope
		switch:SetValue(value)
		SelectFastOrder(kind, value)
	end,
	FastOrder = function() -- the order and scope in use, and the column heading lit for it (index)
		return fastSort, fastScope, page and page.fast.lit
	end,
	Fastest = function() -- what Fastest shows: { family, rows = { { beast, name, level, speed, speedKey, damage, dps, zone } } } each, and its foot line
		local sections = {}
		if not page then return sections end
		for _, drawn in ipairs(page.fast.sections) do
			local rows = {}
			for _, row in ipairs(drawn.rows) do
				rows[#rows + 1] = { beast = row.beast, name = row.name:GetText(), level = row.level:GetText(), speed = row.speed:GetText(),
					speedKey = row.speedKey, damage = row.damage:GetText(), dps = row.dps:GetText(), zone = row.zone:GetText(), shown = row:IsShown() }
			end
			sections[#sections + 1] = { family = drawn.family, rows = rows }
		end
		return sections, page.fast.note:GetText(), page.fast.mark:IsShown() and page.fast.markY or nil
	end,
	HoverFastest = function(section, index, leave) -- the mouse onto a row of Fastest (and off again with leave)
		local drawn = page and page.fast.sections[section]
		local row = drawn and drawn.rows[index]
		if not (row and row:IsShown()) then return end
		row:GetScript("OnEnter")(row) -- own frame: a Fastest row
		if leave then row:GetScript("OnLeave")(row) end -- own frame
		return row.y
	end,
	ClickFastest = function(section, index)
		local drawn = page and page.fast.sections[section]
		local row = drawn and drawn.rows[index]
		if row and row:IsShown() then row:GetScript("OnClick")(row) end -- own frame
		return row and row.y
	end,
	ToggleRank = function(index)
		local block = page and page.view.blocks[index]
		if block and block:IsShown() then ToggleBlock(block) end
	end,
	HoverRank = function(index) -- the mouse onto a rank row and off again
		local block = page and page.view.blocks[index]
		if not (block and block:IsShown()) then return end
		block.row:GetScript("OnEnter")(block.row) -- own frame: a rank row
		block.row:GetScript("OnLeave")(block.row) -- own frame
	end,
	ShowAll = function(index)
		local block = page and page.view.blocks[index]
		if block and block.inner.more:IsShown() then block.inner.more:GetScript("OnClick")(block.inner.more) end -- own frame
	end,
	ClickBeast = function(index, row)
		local block = page and page.view.blocks[index]
		local button = block and block.beastRows[row]
		if button and button:IsShown() then button:GetScript("OnClick")(button) end -- own frame
	end,
	HoverBeast = function(index, row, leave) -- the mouse onto a beast row of an opened rank (and off again with leave)
		local block = page and page.view.blocks[index]
		local button = block and block.beastRows[row]
		if not (button and button:IsShown()) then return end
		button:GetScript("OnEnter")(button) -- own frame: a beast row
		if leave then button:GetScript("OnLeave")(button) end -- own frame
	end,
	HoverLine = function(index, leave) -- the mouse onto a line of Next ranks (and off again with leave); its beast
		local line = page and page.view.lines[index]
		if not (line and line:IsShown() and line.item) then return end
		line:GetScript("OnEnter")(line) -- own frame: a Next ranks line
		if leave then line:GetScript("OnLeave")(line) end -- own frame
		return line.target
	end,
	BeastAt = function(index, row) -- the beast a row of an opened rank shows
		local block = page and page.view.blocks[index]
		local button = block and block.beastRows[row]
		return button and button:IsShown() and button.beast or nil
	end,
	ModelArea = function() return ns.TooltipModel.Area() end, -- the tooltip's model area (UI/TooltipModel.lua), once built
	BeastNames = function(index) -- the beasts an opened rank lists: { name, seen, text, right (as drawn) } each
		local block = page and page.view.blocks[index]
		local names = {}
		if not (block and block:IsShown()) then return names end
		for _, row in ipairs(block.beastRows) do
			if row:IsShown() and row.beast then
				names[#names + 1] = { name = row.beast.name, seen = row.seen:IsShown(), text = row.name:GetText(), right = row.distance:GetText() }
			end
		end
		return names
	end,
	RankStatus = function(index) -- the status text a rank row shows
		local block = page and page.view.blocks[index]
		return block and block:IsShown() and block.row.status:GetText() or nil
	end,
	State = function()
		local state = { open = 0 }
		if not page then return state end
		for _, block in ipairs(page.view.blocks) do
			if block:IsShown() and block.key and expanded[block.key] then
				state.open = state.open + 1
				local beasts = 0
				for _, row in ipairs(block.beastRows) do if row:IsShown() then beasts = beasts + 1 end end
				state.beasts = beasts
				state.more = block.inner.more:IsShown() and block.inner.more.text:GetText() or nil
			end
		end
		return state
	end,
}

local function FindRank(abilityName, number)
	for _, list in ipairs({ ns.Data.PetAbilities or {}, ns.Data.PetTrainerAbilities or {} }) do
		for _, ability in ipairs(list) do
			if ability.name == abilityName then
				for _, rank in ipairs(ability.ranks or {}) do
					if rank.rank == number then return ability, rank end
				end
			end
		end
	end
end

-- For Modules/Guide/PetTooltip.lua: has this character learned the rank? The game (the rank's Beast Training spell),
-- your own mark, Beast Training's list, or your current pet's spell book. nil before the module has its saved
-- settings (before login).
function ns.HunterPetsLearned(abilityName, rank)
	if not db or type(abilityName) ~= "string" or type(rank) ~= "number" then return nil end
	local key = abilityName .. ":" .. rank
	if PerCharacter("learned")[key] or PerCharacter("trained")[key] then return true end
	local _, found = FindRank(abilityName, rank)
	if found and GameKnows(found) then return true end
	return (petRanks[abilityName] or 0) >= rank
end

-- /spookie petknown [ability]: what every source says, to check in the game which of them Forever answers. Without a
-- name one line per ability (a letter per source that says yes); with one, every rank in full.
local SOURCE_LETTERS = "K = C_SpellBook.IsSpellKnown(teachId), P = IsPlayerSpell, S = IsSpellKnown, B = in spell book, " ..
	"T = Beast Training list, M = your mark, Pet = your pet has it (spell book)"

local function Yes(value) return value and "yes" or (value == nil and "-" or "no") end

local function PrintKnown(filter)
	if not db then ns.Print("pet abilities: the Hunter pets guide has not started (hunters only).") return end
	ReadPetSpellBook()
	local Say = ns.Print
	filter = type(filter) == "string" and filter ~= "" and filter:lower() or nil
	Say(("pet abilities: %s, pet %s."):format(SOURCE_LETTERS, UnitExists("pet") and ("out (" .. tostring(PetFamily() or "?") .. ")") or "not out"))
	local shown = 0
	for _, list in ipairs({ ns.Data.PetAbilities or {}, ns.Data.PetTrainerAbilities or {} }) do
		for _, ability in ipairs(list) do
			if not filter or ability.name:lower():find(filter, 1, true) then
				shown = shown + 1
				local parts = {}
				for _, rank in ipairs(ability.ranks or {}) do
					local key = ability.name .. ":" .. rank.rank
					local s = TeachSources(rank)
					local pet = (petRanks[ability.name] or 0) >= rank.rank
					local trained, mark = PerCharacter("trained")[key] and true or false, PerCharacter("learned")[key] and true or false
					local learned = ns.HunterPetsLearned(ability.name, rank.rank)
					if filter then
						Say(("  %s %d (teach %s, pet spell %s): IsSpellKnown(C_SpellBook) %s, IsPlayerSpell %s, IsSpellKnown %s, in spell book %s, Beast Training %s, mark %s, pet book %s -> %s"):format(
							ability.name, rank.rank, tostring(rank.teachId), tostring(rank.spellId), Yes(s.known), Yes(s.player), Yes(s.spell),
							Yes(s.inBook), Yes(trained), Yes(mark), Yes(pet), learned and "learned" or "not learned"))
					else
						local letters = (s.known and "K" or "") .. (s.player and "P" or "") .. (s.spell and "S" or "") .. (s.inBook and "B" or "")
							.. (trained and "T" or "") .. (mark and "M" or "") .. (pet and " Pet" or "")
						parts[#parts + 1] = ("%d %s"):format(rank.rank, letters ~= "" and letters or "-")
					end
				end
				if not filter then Say(("  %s: %s"):format(ability.name, table.concat(parts, " | "))) end
			end
		end
	end
	if shown == 0 then Say(("pet abilities: none named %q. /spookie probe petknown bite"):format(filter)) end
end

ns.HunterPetsKnownReport = Guard(PrintKnown) -- /spookie petknown (Core.lua)
