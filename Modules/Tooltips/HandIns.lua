-- Tooltips > Quest info on items, the hand-in lines (0.99.376). The user, 2026-12-04, on a Libram of Binding that
-- dropped in Dire Maul: "...". An item you can
-- carry without its quest (a libram, a class book, an Argent Dawn or Darkmoon turn-in: Data/HandIns.lua) says what it
-- is handed in for, to whom, and what else that takes (design A, picked 2026-12-04):
--
--   Hand in for  [icon] Arcanum of Focus                    the reward, in its quality's colour
--   +8 Healing and Spell Damage                             what the reward gives (green)
--   Enchants  Head or Legs                                  where an enchant goes
--   At  Lorekeeper Lydros, Dire Maul
--   Also needs
--   [icon] Pristine Black Diamond                    0/1    what you carry of it (bank included), green when enough
--   [icon] Large Brilliant Shard                     4/4
--
-- A reward to choose from adds "or [icon] ..." lines (three rewards named at most). Two hand-ins are written out at
-- most; the quests of your own class come first, and without one for your class the others are shown (a mage holding
-- a Codex of Defense still learns what it is). A hand-in done once and not repeatable is left to the quest line's
-- "done". The other side's hand-ins are never shown.
--
-- What an enchant gives is our own data (Data/EnchantRanks.lua, 0.99.460: the user, 2026-12-09, on librams in the
-- auction house: "..." - the game's sentence came late or not at all, the
-- stats were buried in it). It is there at once, with nothing to load; a reward with the same name five times (Lesser
-- Arcanum of Voracity) is one to choose from: "+8 Strength, Stamina, Agility, Intellect or Spirit".
-- What any other reward does is read from its own tooltip (C_TooltipInfo.GetItemByID): its "Use:" text's first sentence (the
-- "Does not stack with other enchantments ..." after it is left out: less to read), else its slot and
-- its first stats ("Trinket: +30 Block Value, +15 Nature Resistance"), else its "Equip:" text. Names, colours and
-- icons are the game's (C_Item); a name the client has not loaded yet is asked for and the lines wait for the
-- tooltip's next refresh (0.2 s) rather than show half of them; until then the quest line names the quest as before
-- (HI.Ready), so an item whose reward the client never loads loses nothing.
--
-- Called by Modules/Tooltips/QuestItems.lua's post-call, which leaves out its own "Quest: ... - not taken" and
-- "Starts a quest:" lines for the quests written out here. Nothing is kept between showings but the decoded data and
-- a reward's effect text: the counts are what you carry now. No events.

local _, ns = ...

local Plain = ns.Plain

local HI = {}
ns.HandIns = HI

local LABEL = "Hand in for"
local OR_LABEL = "or"
local AT_LABEL = "At"
local NEEDS_LABEL = "Also needs"
local ENCHANTS_LABEL = "Enchants"
HI.LABEL = LABEL

local MAX_QUESTS, MAX_REWARDS = 2, 3
local GOLD = "|cffffd100"
local ICON = "|T%s:14:14:0:0:64:64:5:59:5:59|t "
local MUTED = ns.Style.colors.muted
local ENOUGH = { 0.25, 1, 0.25 }
local EFFECT = { 0, 1, 0 } -- the green of an item's own "Use:" line

--------------------------------------------------------------------------------
-- The data
--------------------------------------------------------------------------------

local questMemo, itemMemo = {}, {}

-- { id, side, classMask, repeatable, who, where, rewards = { itemID }, needs = { { itemID, count } } } or nil.
local function Quest(id)
	local quest = questMemo[id]
	if quest ~= nil then return quest or nil end
	local data = ns.Data and ns.Data.HandIns
	local text = data and data.quests and data.quests[id]
	local side, classMask, again, who, where, rewards, needs
	if type(text) == "string" then side, classMask, again, who, where, rewards, needs = text:match("^(%d+),(%d+),(%d+);([^;]*);([^;]*);([^;]*);(.*)$") end
	if not side then questMemo[id] = false return nil end
	quest = { id = id, side = tonumber(side), classMask = tonumber(classMask), repeatable = again == "1", who = who, where = where, rewards = {}, needs = {} }
	for reward in rewards:gmatch("%d+") do quest.rewards[#quest.rewards + 1] = tonumber(reward) end
	for item, count in needs:gmatch("(%d+):(%d+)") do quest.needs[#quest.needs + 1] = { tonumber(item), tonumber(count) } end
	questMemo[id] = quest
	return quest
end

-- The hand-ins an item is the key of, decoded: { quest, ... } or nil.
local function Item(id)
	local list = itemMemo[id]
	if list ~= nil then return list or nil end
	local data = ns.Data and ns.Data.HandIns
	local text = data and data.items and data.items[id]
	if type(text) ~= "string" then itemMemo[id] = false return nil end
	list = {}
	for quest in text:gmatch("%d+") do
		local entry = Quest(tonumber(quest))
		if entry then list[#list + 1] = entry end
	end
	if #list == 0 then itemMemo[id] = false return nil end
	itemMemo[id] = list
	return list
end

local function Completed(id)
	if not (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) then return false end
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, id)
	return ok and Plain(done, "boolean") == true
end

-- The hand-ins of an item this character is shown: its own side's, not done for good; its own class's when there is
-- one, else all of them. nil when there is none.
function HI.For(itemID)
	if Plain(itemID, "number") == nil then return nil end
	local all = Item(itemID)
	if not all then return nil end
	local faction = Plain(UnitFactionGroup("player"), "string")
	local _, _, classID = UnitClass("player")
	classID = Plain(classID, "number")
	local mine, others = {}, {}
	for _, quest in ipairs(all) do
		local otherSide = (quest.side == 1 or quest.side == 2) and faction ~= nil and faction ~= (quest.side == 1 and "Alliance" or "Horde")
		if not otherSide and (quest.repeatable or not Completed(quest.id)) then
			local myClass = quest.classMask == 0 or not (classID and bit and bit.band) or bit.band(quest.classMask, 2 ^ (classID - 1)) ~= 0
			local list = myClass and mine or others
			list[#list + 1] = quest
		end
	end
	local shown = #mine > 0 and mine or others
	if #shown == 0 then return nil end
	return shown
end

--------------------------------------------------------------------------------
-- The game's own words for an item
--------------------------------------------------------------------------------

-- An item's name, or nil while the client has not loaded it (asked for then).
local function Name(id)
	if C_Item and C_Item.GetItemNameByID then
		local ok, name = pcall(C_Item.GetItemNameByID, id)
		name = ok and Plain(name, "string")
		if name and name ~= "" then return name end
	end
	if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
	return nil
end

-- "[icon] Name" in the item's quality colour.
local function Named(id, name)
	local icon, hex = "", "|cffffffff"
	if C_Item and C_Item.GetItemIconByID then
		local ok, file = pcall(C_Item.GetItemIconByID, id)
		file = ok and (Plain(file, "number") or Plain(file, "string"))
		if file then icon = ICON:format(tostring(file)) end
	end
	if C_Item and C_Item.GetItemQualityByID then
		local ok, quality = pcall(C_Item.GetItemQualityByID, id)
		quality = ok and Plain(quality, "number")
		-- (C_Item.GetItemQualityColor: r, g, b and the eight hex digits; Forever has no ITEM_QUALITY_COLORS table)
		if quality and C_Item.GetItemQualityColor then
			local okColor, _, _, _, digits = pcall(C_Item.GetItemQualityColor, quality)
			digits = okColor and Plain(digits, "string")
			if digits and #digits == 8 then hex = "|c" .. digits end
		end
	end
	return icon .. hex .. name .. "|r"
end

local function Uncolored(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- "A", "A or B", "A, B or C".
local function OneOf(words)
	if #words < 2 then return words[1] end
	return table.concat(words, ", ", 1, #words - 1) .. " or " .. words[#words]
end

-- What a reward enchants, from our own data (Data/EnchantRanks.lua; loaded after this file, so read at first use):
-- { text = "+8 Healing and Spell Damage", slots = "Head or Legs" or nil }. Rows that share a name are one reward to
-- choose from. nil for a reward that is no enchant, or whose text is no number (an "Eternium Line"): Effect below.
local SLOT_WORDS = {
	HEAD = "Head", NECK = "Neck", SHOULDER = "Shoulders", BACK = "Cloak", CHEST = "Chest", WRIST = "Bracers", HANDS = "Gloves",
	LEGS = "Legs", FEET = "Boots", SHIELD = "Shield", HOLDABLE = "Off-hand", SCOPE = "Ranged weapon",
}
local enchantMemo
local function Enchant(itemID)
	if not enchantMemo then
		enchantMemo = {}
		local data = ns.Data and ns.Data.EnchantRanks
		local rows = data and data.enchants
		local groups = {}
		for _, row in ipairs(type(rows) == "table" and rows or {}) do
			if type(row.item) == "number" and type(row.text) == "string" and type(row.name) == "string" then
				-- ("Mana +150" and "+20 Fire Resistance": the game writes both ways round; here the number is first)
				local stat, amount = row.text:match("^(.-)%s+(%+%d+%%?)$")
				if not stat then amount, stat = row.text:match("^(%+%d+%%?)%s+(.+)$") end
				if amount and stat ~= "" then
					if stat == "HP" then stat = "Health" end
					local key = row.name .. "/" .. tostring(row.src)
					local group = groups[key]
					if not group then
						group = { amounts = {}, stats = {}, seen = {}, fits = row.fits }
						groups[key] = group
					end
					if not group.seen[amount .. stat] then
						group.seen[amount .. stat] = true
						group.amounts[#group.amounts + 1] = amount
						group.stats[#group.stats + 1] = stat
					end
					enchantMemo[row.item] = group
				end
			end
		end
		for _, group in pairs(groups) do
			local same = true
			for i = 2, #group.amounts do
				if group.amounts[i] ~= group.amounts[1] then same = false end
			end
			if same then
				group.text = group.amounts[1] .. " " .. OneOf(group.stats)
			else
				local each = {}
				for i = 1, #group.amounts do each[i] = group.amounts[i] .. " " .. group.stats[i] end
				group.text = OneOf(each)
			end
			local slots = {}
			for _, code in ipairs(type(group.fits) == "table" and group.fits or {}) do
				if SLOT_WORDS[code] then slots[#slots + 1] = SLOT_WORDS[code] else slots = nil break end
			end
			group.slots = slots and #slots > 0 and OneOf(slots) or nil
		end
	end
	return enchantMemo[itemID]
end

-- What an item does, in its own tooltip's words: its "Use:" text; else its slot and first stats; else its "Equip:"
-- text. nil when it says none of these, or is not loaded yet. Kept per item once read; an item that says nothing is
-- asked again a few times first (its "Use:" line comes with the spell's text, which the client can load after the item).
local effects, misses = {}, {}
local MAX_MISSES = 15
local function Effect(id)
	local known = effects[id]
	if known ~= nil then return known or nil end
	if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return nil end
	if C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(id) then return nil end
	local ok, data = pcall(C_TooltipInfo.GetItemByID, id)
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
	local USE, EQUIP = ITEM_SPELL_TRIGGER_ONUSE or "Use:", ITEM_SPELL_TRIGGER_ONEQUIP or "Equip:"
	local use, equip, stats = nil, nil, {}
	for i = 2, #data.lines do
		local text = type(data.lines[i]) == "table" and Plain(data.lines[i].leftText, "string")
		if text and text ~= "" then
			text = Uncolored(text)
			if text:sub(1, #USE) == USE then use = use or (text:sub(#USE + 1):gsub("^%s+", ""))
			elseif text:sub(1, #EQUIP) == EQUIP then equip = equip or (text:sub(#EQUIP + 1):gsub("^%s+", ""))
			elseif text:match("^%+%s?%d") and #stats < 3 then stats[#stats + 1] = text end
		end
	end
	local effect = use and (use:match("^(.-%.)%s") or use) -- (the first sentence)
	if not effect and #stats > 0 then
		local _, _, _, slot = C_Item.GetItemInfoInstant(id)
		slot = Plain(slot, "string")
		local slotName = slot and slot ~= "" and Plain(_G[slot], "string")
		effect = (slotName and slotName ~= "" and (slotName .. ": ") or "") .. table.concat(stats, ", ")
	end
	effect = effect or equip
	if effect then
		effects[id] = effect
	else
		misses[id] = (misses[id] or 0) + 1
		if misses[id] >= MAX_MISSES then effects[id] = false end
	end
	return effect
end

local function Count(id)
	if not (C_Item and C_Item.GetItemCount) then return 0 end
	local ok, count = pcall(C_Item.GetItemCount, id, true)
	return ok and Plain(count, "number") or 0
end

--------------------------------------------------------------------------------
-- The lines
--------------------------------------------------------------------------------

-- One hand-in's lines onto anything with AddLine / AddDoubleLine. False (nothing added) while a name is not loaded.
local function Write(to, itemID, quest)
	local rewards, others = {}, {}
	local ready = true
	for i = 1, math.min(#quest.rewards, MAX_REWARDS) do
		local name = Name(quest.rewards[i])
		if name then rewards[#rewards + 1] = { quest.rewards[i], name } else ready = false end
	end
	for _, need in ipairs(quest.needs) do
		if need[1] ~= itemID or need[2] > 1 then -- (the item itself only when more than one of it is taken)
			local name = Name(need[1])
			if name then others[#others + 1] = { need[1], name, need[2] } else ready = false end
		end
	end
	if not ready or #rewards == 0 then return false end

	to:AddLine(GOLD .. LABEL .. "|r  " .. Named(rewards[1][1], rewards[1][2]), 1, 1, 1)
	for i = 2, #rewards do
		to:AddLine(GOLD .. OR_LABEL .. "|r  " .. Named(rewards[i][1], rewards[i][2]), 1, 1, 1)
	end
	if #quest.rewards > #rewards then to:AddLine(("+%d more to choose from"):format(#quest.rewards - #rewards), MUTED[1], MUTED[2], MUTED[3]) end
	if #rewards == 1 then
		local enchant = Enchant(rewards[1][1])
		if enchant then
			to:AddLine(enchant.text, EFFECT[1], EFFECT[2], EFFECT[3], true)
			if enchant.slots then to:AddLine(GOLD .. ENCHANTS_LABEL .. "|r  " .. enchant.slots, 1, 1, 1) end
		else
			local effect = Effect(rewards[1][1])
			if effect then to:AddLine(effect, EFFECT[1], EFFECT[2], EFFECT[3], true) end
		end
	end
	if quest.who ~= "" then
		to:AddLine(GOLD .. AT_LABEL .. "|r  " .. quest.who .. (quest.where ~= "" and (", " .. quest.where) or ""), 1, 1, 1)
	end
	if #others > 0 then
		to:AddLine(GOLD .. NEEDS_LABEL .. "|r", 1, 1, 1)
		for _, other in ipairs(others) do
			local have = Count(other[1])
			local color = have >= other[3] and ENOUGH or ns.Style.colors.text
			to:AddDoubleLine(Named(other[1], other[2]), ("%d/%d"):format(have, other[3]), 1, 1, 1, color[1], color[2], color[3])
		end
	end
	return true
end

-- True when every name the first hand-ins' lines need is loaded (the ones missing are asked for).
function HI.Ready(itemID, quests)
	local ready = true
	for i = 1, math.min(#quests, MAX_QUESTS) do
		local quest = quests[i]
		for r = 1, math.min(#quest.rewards, MAX_REWARDS) do
			if not Name(quest.rewards[r]) then ready = false end
			-- (what the one reward does is read from its tooltip: not before the client has the item, or the line
			-- is left out for as long as the tooltip stays up - report 20261204-051956, Libram of Protection without it)
			-- (an enchant's stats are our own data: nothing to wait for)
			if #quest.rewards == 1 and not Enchant(quest.rewards[r]) and C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(quest.rewards[r]) then
				if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, quest.rewards[r]) end
				ready = false
			end
		end
		for _, need in ipairs(quest.needs) do
			if (need[1] ~= itemID or need[2] > 1) and not Name(need[1]) then ready = false end
		end
	end
	return ready
end

-- The hand-in lines of an item onto a tooltip (or a recorder with the same two methods). Returns true when any line
-- was added. quests: HI.For(itemID).
function HI.Add(to, itemID, quests)
	if not quests then return false end
	local added = false
	for i = 1, math.min(#quests, MAX_QUESTS) do
		if Write(to, itemID, quests[i]) then added = true end
	end
	if added and #quests > MAX_QUESTS then
		to:AddLine(("+%d more hand-ins"):format(#quests - MAX_QUESTS), MUTED[1], MUTED[2], MUTED[3])
	end
	return added
end

-- For the harness.
HI.Quest = Quest
HI.Forget = function() questMemo, itemMemo, effects, misses, enchantMemo = {}, {}, {}, {}, nil end
