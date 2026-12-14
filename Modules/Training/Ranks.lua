-- Training, wave 3 (docs/mockups/wave3.html): spell ranks and rank gains, shared by Update bars (Bars.lua), the toast
-- and the Training tab (Page.lua).
--   * A rank is read from the spell's own subtext ("Rank 3"; C_Spell.GetSpellSubtext, may be "" until the spell's data
--     has loaded). Ranks of one spell share its name.
--   * The best rank the player knows of a spell: the spellbook (C_SpellBook items of the player bank), read once per
--     change of the book (SPELLS_CHANGED, LEARNED_SPELL_IN_SKILL_LINE mark it stale).
--   * Rank gain: the description of the new rank against the rank you know (C_Spell.GetSpellDescription): the first
--     number that grew, as a percentage, with the word that says what it is ("+57% damage"). A description that is not
--     loaded yet is asked for (C_Spell.RequestLoadSpellData); SPELL_TEXT_UPDATE / SPELL_DATA_LOAD_RESULT for a spell
--     asked for fill the gain in later and the listeners redraw (Ranks.OnTextLoaded); other spells' events are ignored.
--     Numbers with the client's thousands separator ("1,200") are one number.
-- Events are registered only while Guide > Training is on (Ranks.SetActive).

local _, ns = ...
local Guard = ns.Guard("training")
local issecretvalue = issecretvalue or function() return false end

local Ranks = {}
ns.TrainingRanks = Ranks

local floor, format = math.floor, string.format
local BANK = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0

local Plain = ns.Plain

local Call = ns.Call

--------------------------------------------------------------------------------
-- One spell
--------------------------------------------------------------------------------

-- For the harness and the in-game self-test's dry runs: spellID -> { name, rank, known, passive, text } stands in for
-- the client's answers (nil: the client is asked).
Ranks.infoOverride = nil
local function Override(spellID)
	return Ranks.infoOverride and Ranks.infoOverride[spellID]
end

function Ranks.Name(spellID)
	if type(spellID) ~= "number" then return nil end
	local o = Override(spellID)
	if o then return o.name end
	return Plain(Call(C_Spell and C_Spell.GetSpellName, spellID), "string")
end

-- "Rank 3" -> 3. Nil for a spell without ranks or whose text has not loaded (then it is asked for).
function Ranks.RankText(text)
	text = Plain(text, "string")
	return text and tonumber(text:match("(%d+)")) or nil
end

-- Asked for once per session. A spell whose data has come back is never asked for again: a spell without ranks
-- (Auto Shot, War Stomp, a weapon skill) keeps its empty subtext after loading, and asking for data that is already
-- there answers with SPELL_DATA_LOAD_RESULT inside the call - asked again on each redraw, whose answer redrew and
-- asked again, every frame (0.77.2: FPS lost at an idle trainer; rulebook "Ask for data once").
local requested, loaded = {}, {}
local function Request(spellID)
	if requested[spellID] or loaded[spellID] then return end
	requested[spellID] = true
	Call(C_Spell and C_Spell.RequestLoadSpellData, spellID)
end

function Ranks.Rank(spellID)
	if type(spellID) ~= "number" then return nil end
	local o = Override(spellID)
	if o then return o.rank end
	local sub = Plain(Call(C_Spell and C_Spell.GetSpellSubtext, spellID), "string")
	if not sub or sub == "" then
		Request(spellID)
		return nil
	end
	return Ranks.RankText(sub)
end

function Ranks.Known(spellID)
	if type(spellID) ~= "number" then return false end
	local o = Override(spellID)
	if o then return o.known == true end
	if not C_SpellBook then return false end
	return Call(C_SpellBook.IsSpellKnown, spellID, BANK) == true
		or Call(C_SpellBook.IsSpellInSpellBook, spellID, BANK, false) == true
end

function Ranks.Passive(spellID)
	local o = type(spellID) == "number" and Override(spellID)
	if o then return o.passive == true end
	return type(spellID) == "number" and Call(C_Spell and C_Spell.IsSpellPassive, spellID) == true
end

-- A pet command (Passive, Defensive, Aggressive, Attack, Follow, Stay...): the pet bar's, never a new spell for the
-- player's bars (the user, 2026-11-06: "..." - the game does not call it passive).
-- In the pet's spellbook, or named as one of the pet bar's commands.
local PET_COMMANDS
function Ranks.PetCommand(spellID)
	if type(spellID) ~= "number" then return false end
	local o = Override(spellID)
	if o and o.petCommand ~= nil then return o.petCommand == true end
	local pet = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
	if pet and C_SpellBook and Call(C_SpellBook.IsSpellInSpellBook, spellID, pet, false) == true then return true end
	if not PET_COMMANDS then
		PET_COMMANDS = {}
		for _, key in ipairs({ "PET_MODE_PASSIVE", "PET_MODE_DEFENSIVE", "PET_MODE_AGGRESSIVE", "PET_MODE_ASSIST",
			"PET_ACTION_ATTACK", "PET_ACTION_FOLLOW", "PET_ACTION_WAIT", "PET_ACTION_MOVE_TO", "PET_ACTION_DISMISS" }) do
			local text = rawget(_G, key)
			if type(text) == "string" and text ~= "" then PET_COMMANDS[text] = true end
		end
	end
	local name = Ranks.Name(spellID)
	return name ~= nil and PET_COMMANDS[name] == true
end

-- A profession's own spell (Fishing, Cooking, Engineering...): one of the Professions book's slots, read as
-- Blizzard_ProfessionsBook reads them (GetProfessions -> GetProfessionInfo's count and spell offset). Never a spell
-- for the bars: on Forever such a spell placed on a slot shows an empty button (2026-10-19 report: five lit, empty
-- slots that no cast could clear).
function Ranks.Profession(spellID)
	if type(spellID) ~= "number" then return false end
	local o = Override(spellID)
	if o and o.profession ~= nil then return o.profession == true end
	if not (GetProfessions and GetProfessionInfo and C_SpellBook and C_SpellBook.GetSpellBookItemInfo) then return false end
	local ok, a, b, c, d, e = pcall(GetProfessions)
	if not ok then return false end
	-- By name too: a lower rank (Apprentice Engineering once the book shows Journeyman) has another id.
	local name = Ranks.Name(spellID)
	for _, index in pairs({ a, b, c, d, e }) do
		index = Plain(index, "number")
		if index then
			local _, _, _, _, count, offset = Call(GetProfessionInfo, index)
			count, offset = Plain(count, "number"), Plain(offset, "number")
			for slot = 1, (count and offset) and count or 0 do
				local item = Call(C_SpellBook.GetSpellBookItemInfo, offset + slot, BANK)
				if item and (Plain(item.spellID, "number") == spellID or (name and Plain(item.name, "string") == name)) then return true end
			end
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- The best known rank of each spell (by name), from the spellbook
--------------------------------------------------------------------------------

local best, stale = {}, true -- name -> { id, rank }

-- Exposed for the harness and the self-test: a list of { id, name, rank } stands in for the spellbook.
Ranks.bookOverride = nil

local function Consider(id, name, rank)
	if not (id and name) then return end
	local entry = best[name]
	if not entry then
		best[name] = { id = id, rank = rank }
	elseif rank and (not entry.rank or rank > entry.rank) then
		entry.id, entry.rank = id, rank
	end
end

local function ReadBook()
	wipe(best)
	stale = false
	if Ranks.bookOverride then
		for _, spell in ipairs(Ranks.bookOverride) do Consider(spell.id, spell.name, spell.rank) end
		return
	end
	local book = C_SpellBook
	if not book then return end
	local lines = Plain(Call(book.GetNumSpellBookSkillLines), "number") or 0
	local itemSpell = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
	for line = 1, lines do
		local info = Call(book.GetSpellBookSkillLineInfo, line)
		local offset = info and Plain(info.itemIndexOffset, "number")
		local count = info and Plain(info.numSpellBookItems, "number")
		if offset and count then
			for slot = offset + 1, offset + count do
				local item = Call(book.GetSpellBookItemInfo, slot, BANK)
				local id = item and Plain(item.spellID, "number")
				if id and (itemSpell == nil or item.itemType == itemSpell) then
					local name = Plain(item.name, "string") or Ranks.Name(id)
					local rank = Ranks.RankText(item.subName)
					if not rank then rank = Ranks.Rank(id) end
					Consider(id, name, rank)
				end
			end
		end
	end
end

function Ranks.MarkStale() stale = true end

-- { id, rank } of the best rank of this name the player knows, or nil.
function Ranks.BestKnown(name)
	if not name then return nil end
	if stale then ReadBook() end
	return best[name]
end

-- The best known rank below this spell's rank: id, rank (nil when the player knows no lower rank).
function Ranks.KnownLower(spellID)
	local name, rank = Ranks.Name(spellID), Ranks.Rank(spellID)
	if not (name and rank) then return nil end
	local lower, lowerRank
	-- The imported data groups every rank of a spell (Vendor/WhatsTraining/Cache.lua): ranks the book hides are found too.
	local wt = ns.WT
	local all = wt and wt.AllRanks and wt:AllRanks(spellID)
	if all then
		for _, id in ipairs(all) do
			local r = id ~= spellID and Ranks.Rank(id)
			if r and r < rank and (not lowerRank or r > lowerRank) and Ranks.Known(id) then lower, lowerRank = id, r end
		end
	end
	if not lower then
		local entry = Ranks.BestKnown(name)
		if entry and entry.rank and entry.rank < rank then lower, lowerRank = entry.id, entry.rank end
	end
	return lower, lowerRank
end

--------------------------------------------------------------------------------
-- Rank gains
--------------------------------------------------------------------------------

-- Words after a number that make it not the spell's strength (a duration, a range, a count of targets).
local UNIT_WORDS = {
	sec = true, secs = true, second = true, seconds = true, min = true, mins = true, minute = true, minutes = true,
	hour = true, hours = true, yd = true, yds = true, yard = true, yards = true, ["sec."] = true, ["yd."] = true,
	targets = true, target = true, charges = true, charge = true, times = true, stacks = true,
}
-- Words skipped on the way to the one that names the number: schools, joins, the other end of a range.
local SKIP_WORDS = {
	arcane = true, fire = true, frost = true, nature = true, shadow = true, holy = true, physical = true,
	to = true, ["and"] = true, additional = true, extra = true, total = true, points = true, of = true, ["-"] = true,
	melee = true, ranged = true, spell = true, bonus = true, over = true, plus = true,
}
-- The word a gain is named by.
local NAMES = {
	damage = "damage", healing = "healing", heals = "healing", heal = "healing", health = "healing",
	armor = "armor", mana = "mana", threat = "threat", absorb = "absorb", absorbs = "absorb", absorbed = "absorb",
	resistance = "resistance", resistances = "resistance", strength = "strength", agility = "agility",
	stamina = "stamina", intellect = "intellect", spirit = "spirit", rage = "rage", energy = "energy",
}
-- Two-word names, read before single words (Hunter's Mark: "Ranged Attack Power ... by 20").
local PHRASES = { { "attack power", "attack power" }, { "spell power", "spell power" }, { "spell damage", "damage" } }

local function Words(text)
	local out = {}
	for word in text:lower():gmatch("[%a%-']+") do out[#out + 1] = word end
	return out
end

-- The client's own separators (GlobalStrings LARGE_NUMBER_SEPERATOR / DECIMAL_SEPERATOR, Blizzard's spelling; what
-- BreakUpLargeNumbers writes); enUS "," and "." when a client does not define them.
local function Separators()
	local group = type(LARGE_NUMBER_SEPERATOR) == "string" and LARGE_NUMBER_SEPERATOR ~= "" and LARGE_NUMBER_SEPERATOR or ","
	local decimal = type(DECIMAL_SEPERATOR) == "string" and DECIMAL_SEPERATOR ~= "" and DECIMAL_SEPERATOR or "."
	if group == decimal then group = decimal == "." and "," or "." end
	return group, decimal
end

local function Escape(s) return (s:gsub("(%W)", "%%%1")) end

-- "1,200" (or "1.200" where "." groups thousands) -> "1200"; a "," decimal -> ".". Only a separator followed by exactly
-- three digits groups thousands, so "10,20" stays two numbers.
local function Normalize(text)
	local group, decimal = Separators()
	local pattern = "(%d)" .. Escape(group) .. "(%d%d%d)%f[^%d]"
	for _ = 1, 4 do
		local changed
		text, changed = text:gsub(pattern, "%1%2")
		if changed == 0 then break end
	end
	if decimal ~= "." then text = text:gsub("(%d)" .. Escape(decimal) .. "(%d)", "%1.%2") end
	return text
end

-- Every number of a description with the text right after and before it.
local function Numbers(text)
	text = Normalize(text)
	local out = {}
	for at, number, after in text:gmatch("()(%d+%.?%d*)()") do
		local value = tonumber(number)
		local rest = text:sub(after, after + 40)
		local nextWord = rest:lower():match("^%%?%s*([%a%.]+)")
		if value and not (nextWord and UNIT_WORDS[nextWord]) then
			out[#out + 1] = { value = value, after = rest, before = text:sub(math.max(1, at - 80), at - 1) }
		end
	end
	return out
end

local function NameOf(entry)
	-- After the number: the first meaningful word within four (schools, "to 102" and the like skipped).
	local after = entry.after:gsub("^%%", "")
	local lowerAfter = after:lower()
	for _, phrase in ipairs(PHRASES) do
		local s = lowerAfter:find(phrase[1], 1, true)
		if s and s <= 24 then return phrase[2] end
	end
	local seen = 0
	for _, word in ipairs(Words(after)) do
		if NAMES[word] then return NAMES[word] end
		if not SKIP_WORDS[word] then
			seen = seen + 1
			if seen >= 2 then break end
		end
	end
	-- Before it: "increases ... attack power ... by 20", "heals ... for 100".
	local lowerBefore = entry.before:lower()
	for _, phrase in ipairs(PHRASES) do
		if lowerBefore:find(phrase[1], 1, true) then return phrase[2] end
	end
	local words = Words(entry.before)
	for i = #words, math.max(1, #words - 5), -1 do
		if NAMES[words[i]] then return NAMES[words[i]] end
	end
	return nil
end

-- "+57% damage" from two descriptions (old rank, new rank), or nil when no number grew.
function Ranks.ParseGain(oldText, newText)
	oldText, newText = Plain(oldText, "string"), Plain(newText, "string")
	if not (oldText and newText) or oldText == "" or newText == "" then return nil end
	local old, new = Numbers(oldText), Numbers(newText)
	for i = 1, math.min(#old, #new) do
		local a, b = old[i].value, new[i].value
		if a > 0 and b > a then
			local pct = floor((b - a) / a * 100 + 0.5)
			if pct >= 1 then
				local word = NameOf(new[i])
				return word and format("+%d%% %s", pct, word) or format("+%d%%", pct)
			end
		end
	end
	return nil
end

local gains = {} -- "new:old" -> text, or false (no number grew)
local waiting = {} -- spellID whose text is asked for -> true

local function Description(spellID)
	local o = Override(spellID)
	local text = o and o.text or Plain(Call(C_Spell and C_Spell.GetSpellDescription, spellID), "string")
	if not text or text == "" then
		waiting[spellID] = true
		Request(spellID)
		return nil
	end
	return text
end

-- The gain of newID over oldID ("+50% damage"), nil while a description is loading or when nothing grew.
function Ranks.Gain(newID, oldID)
	if type(newID) ~= "number" or type(oldID) ~= "number" then return nil end
	local key = newID .. ":" .. oldID
	local cached = gains[key]
	if cached ~= nil then return cached or nil end
	local oldText, newText = Description(oldID), Description(newID)
	if not (oldText and newText) then return nil end
	local gain = Ranks.ParseGain(oldText, newText)
	gains[key] = gain or false
	return gain
end

-- The gain of a rank over the rank the player knows; also returns the known rank's number and id.
function Ranks.GainOverKnown(spellID)
	local lower, lowerRank = Ranks.KnownLower(spellID)
	if not lower then return nil end
	return Ranks.Gain(spellID, lower), lowerRank, lower
end

--------------------------------------------------------------------------------
-- Events: texts arriving, the book changing
--------------------------------------------------------------------------------

local listeners = {}
function Ranks.OnTextLoaded(fn) listeners[#listeners + 1] = fn end

local notifyQueued = false
local function Notify()
	notifyQueued = false
	for _, fn in ipairs(listeners) do Guard(fn)() end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, spellID)
	if event == "SPELLS_CHANGED" or event == "LEARNED_SPELL_IN_SKILL_LINE" then
		stale = true
		if event == "LEARNED_SPELL_IN_SKILL_LINE" then wipe(gains) end
		return
	end
	-- SPELL_TEXT_UPDATE, SPELL_DATA_LOAD_RESULT
	if issecretvalue(spellID) or type(spellID) ~= "number" then return end
	-- Only the spells we asked for or wait on (these events fire for every spell the client loads).
	if not (requested[spellID] or waiting[spellID]) then return end
	requested[spellID] = nil
	loaded[spellID] = true
	if waiting[spellID] then
		waiting[spellID] = nil
		for key in pairs(gains) do
			local a, b = key:match("^(%d+):(%d+)$")
			if tonumber(a) == spellID or tonumber(b) == spellID then gains[key] = nil end
		end
	end
	stale = true
	if not notifyQueued then
		notifyQueued = true
		C_Timer.After(0, Notify)
	end
end))

local EVENTS = { "SPELL_TEXT_UPDATE", "SPELL_DATA_LOAD_RESULT", "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE" }
function Ranks.SetActive(on)
	events:UnregisterAllEvents()
	if not on then return end
	for _, event in ipairs(EVENTS) do
		if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	stale = true
end

function Ranks.Active() return events:IsEventRegistered("SPELLS_CHANGED") and true or false end

-- For the harness: forget cached gains and the book.
function Ranks.Reset()
	wipe(gains) wipe(waiting) wipe(requested) wipe(loaded)
	stale = true
end
