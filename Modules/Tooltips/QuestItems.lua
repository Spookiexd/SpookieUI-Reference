-- Tooltips > Quest info on items: an item's tooltip says which quest(s) it is for. The user (2026-10-05): "..."
--
--   Starts a quest: The Sunken Temple       yellow, like Blizzard's "This Item Begins a Quest" above it
--   Quest: Ambermill Investigations (0/8)   in your log: the quest's difficulty colour and the objective's progress
--   Quest: Ambermill Investigations - not taken
--   Quest: Ambermill Investigations - done  grey: the item is left over (C_QuestLog.IsQuestFlaggedCompleted)
--   +2 more                                 at most three quests are named
--
-- Live first, data second:
--   * The quest log (C_QuestLog.GetInfo / GetQuestObjectives, read again only after a quest log event): a quest whose
--     objective names the item ("0/8 Canvas Scraps", rulebook 2026-09-21 /probe quests) is shown with its progress,
--     whether or not the data knows it - Forever-only quests and goods (cloth, food) a quest wants are found this way.
--   * A bag item that begins a quest: C_Container.GetContainerItemQuestInfo(bag, slot).questID (ContainerDocumentation
--     ItemQuestInfo; Blizzard's ContainerFrame.lua:1204 reads it for the "!" overlay).
--   * Data/QuestItems.lua (data-sources/build-questitems.js): the quests that need, use or provide the item and the quest
--     it begins, for quests not in the log and items outside the bags. Its quests of the other faction or another class
--     are not offered as "not taken". Titles: the log's, then C_QuestLog.GetTitleForQuestID, then the data's.
--
-- Library Books (0.78.0): a book of Data/LibraryBooks.lua gets Library Books' own lines (ns.LibraryBooks.TooltipLines: its
-- librarian and its state) and nothing from here - its hand-in quest is offered only while you carry the book, so the
-- data's "not taken" misled. Shown with Tooltips on, whether or not Quest info on items is.
--
-- Hand-ins (0.99.376): an item of Data/HandIns.lua (a libram, a class book, an Argent Dawn turn-in) gets what it is
-- handed in for, to whom and what else that takes (Modules/Tooltips/HandIns.lua), under these lines; the quests written
-- out there are left out here, so none is named twice.
--
-- Hooked through TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item) by Modules/Tooltips/Tooltips.lua,
-- before its "Item ID" post-call, so these lines sit above the IDs, the bank count and the Auction House price. An item
-- whose ID is secret gets nothing; nothing of Blizzard's is written (lines are only added, and once: the post-call can
-- run again on an open tooltip).

local _, ns = ...

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("quest item tooltip")

local MAX_SHOWN = 3
local QUEST_LABEL = "Quest:"
local STARTS_LABEL = "Starts a quest:"
local BOOK_LABEL = "Library book " -- Modules/Guide/LibraryBooks.lua's Books.TooltipLines
local HANDIN_LABEL = "Hand in for" -- Modules/Tooltips/HandIns.lua's first line (ns.HandIns.LABEL)
local MUTED = ns.Style.colors.muted
local TEXT = ns.Style.colors.text
local DONE = { 0.5, 0.5, 0.5 }
local STARTER = { 1, 0.82, 0 } -- NORMAL_FONT_COLOR, the colour of Blizzard's ITEM_STARTS_QUEST line

local MUTED_HEX = ns.Hex(MUTED)

local Plain = ns.Plain

local function DB()
	return ns.GetDB and ns.GetDB("tooltips")
end

local function Data()
	return ns.Data and ns.Data.QuestItems
end

-- Data/QuestItems.lua is packed (2026-10-12, about 880 KB less resident): quests and items are each one string of
-- lines "\n<id>:<fields>". An id is decoded when asked for (a plain string.find, no pattern) into the same small table
-- the data used to hold, kept in a weak-valued memo while something still holds it.
local questMemo = setmetatable({}, { __mode = "v" })
local itemMemo = setmetatable({}, { __mode = "v" })

-- A whole positive plain number (never a secret one: not even a table key).
local function Usable(id)
	return not issecretvalue(id) and type(id) == "number" and id > 0 and id % 1 == 0
end

-- The fields after "<id>:" on the id's line, or nil.
local function Record(packed, id)
	if type(packed) ~= "string" then return nil end
	local key = "\n" .. id .. ":"
	local at = packed:find(key, 1, true)
	if not at then return nil end
	local from = at + #key
	local stop = packed:find("\n", from, true)
	return packed:sub(from, (stop or 0) - 1)
end

-- { title, level, side (0 both, 1 Alliance, 2 Horde), class mask (0 any) } of a quest some item points at, or nil.
local function Quest(id)
	if not Usable(id) then return nil end
	local entry = questMemo[id]
	if entry then return entry end
	local data = Data()
	local fields = Record(data and data.quests, id)
	if not fields then return nil end
	local level, side, classMask, title = fields:match("^(%d+),(%d+),(%d+),(.*)$")
	if not level then return nil end
	entry = { title, tonumber(level), tonumber(side), tonumber(classMask) }
	questMemo[id] = entry
	return entry
end

-- { questID, ... }: the quests that need, use or provide an item, or nil.
local function Item(id)
	if not Usable(id) then return nil end
	local list = itemMemo[id]
	if list then return list end
	local data = Data()
	local fields = Record(data and data.items, id)
	if not fields then return nil end
	list = {}
	for quest in fields:gmatch("%d+") do list[#list + 1] = tonumber(quest) end
	itemMemo[id] = list
	return list
end

-- A library book's lines are Library Books' own (0.89.3: no Tooltips page switch over them): on while its tile is
-- (booksBoard, navigation.books since 0.89.4; the arrow's switch in 0.89.3).
local function BooksOn()
	local F = ns.Features
	local f = F and F.Get and F.Get("booksBoard")
	if f then return F.IsOn(f) and true or false end
	local nav = ns.GetDB and ns.GetDB("navigation")
	return nav ~= nil and nav.books ~= false
end

--------------------------------------------------------------------------------
-- The quest log, read again after a quest log event
--------------------------------------------------------------------------------

-- "0/8 Canvas Scraps" (Forever, measured) or "Canvas Scraps: 0/8" (the classic form) -> "Canvas Scraps".
local function ObjectiveName(text)
	return text:match("^%s*%d+%s*/%s*%d+%s+(.-)%s*$") or text:match("^%s*(.-)%s*:%s*%d+%s*/%s*%d+%s*$") or text
end

local log -- { [i] = quest, byID = { [questID] = quest } }; nil = read it again

local function ReadLog()
	local out = { byID = {} }
	if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo) then return out end
	local ok, count = pcall(C_QuestLog.GetNumQuestLogEntries)
	count = ok and Plain(count, "number") or 0
	for i = 1, count do
		local okInfo, info = pcall(C_QuestLog.GetInfo, i)
		local id = okInfo and type(info) == "table" and not info.isHeader and Plain(info.questID, "number")
		if id and id > 0 then
			local quest = {
				id = id,
				title = Plain(info.title, "string"),
				level = Plain(info.difficultyLevel, "number") or Plain(info.level, "number"),
				scaling = info.isScaling == true,
				objectives = {},
			}
			local okObj, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
			if okObj and type(objectives) == "table" then
				for _, o in ipairs(objectives) do
					local text = type(o) == "table" and Plain(o.text, "string")
					if text and text ~= "" then
						quest.objectives[#quest.objectives + 1] = {
							text = text, name = ObjectiveName(text),
							have = Plain(o.numFulfilled, "number"), need = Plain(o.numRequired, "number"),
						}
					end
				end
			end
			out[#out + 1] = quest
			out.byID[id] = quest
		end
	end
	return out
end

local function Log()
	if not log then log = ReadLog() end
	return log
end

local watcher = CreateFrame("Frame")
watcher:SetScript("OnEvent", function() log = nil end)
local LOG_EVENTS = { "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "UNIT_QUEST_LOG_CHANGED", "PLAYER_LEVEL_UP" }

--------------------------------------------------------------------------------
-- The lines
--------------------------------------------------------------------------------

local function Completed(id)
	if not (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) then return false end
	local ok, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, id)
	return ok and Plain(done, "boolean") == true
end

local requested = {}
local titleMissing = false -- a title not known yet while lines were built: those lines are not kept (OnItem)
local function Title(id)
	local quest = Log().byID[id]
	if quest and quest.title and quest.title ~= "" then return quest.title end
	if C_QuestLog and C_QuestLog.GetTitleForQuestID then
		local ok, title = pcall(C_QuestLog.GetTitleForQuestID, id)
		title = ok and Plain(title, "string")
		if title and title ~= "" then return title end
	end
	local entry = Quest(id)
	if entry then return entry[1] end
	-- Unknown to both: ask the client once, so the next showing has it (QUEST_DATA_LOAD_RESULT fills its cache).
	if not requested[id] and C_QuestLog and C_QuestLog.RequestLoadQuestByID then
		requested[id] = true
		pcall(C_QuestLog.RequestLoadQuestByID, id)
	end
	titleMissing = true
	return nil
end

-- Can this character take the quest (faction and class from the data)? Unknown -> yes.
local function ForMe(id)
	local entry = Quest(id)
	if not entry then return true end
	local side, classMask = entry[3], entry[4]
	if side == 1 or side == 2 then
		local faction = Plain(UnitFactionGroup("player"), "string")
		if faction and faction ~= (side == 1 and "Alliance" or "Horde") then return false end
	end
	if type(classMask) == "number" and classMask > 0 and bit and bit.band then
		local _, _, classID = UnitClass("player")
		classID = Plain(classID, "number")
		if classID and bit.band(classMask, 2 ^ (classID - 1)) == 0 then return false end
	end
	return true
end

local function DifficultyColor(quest)
	if GetQuestDifficultyColor and quest.level then
		local ok, color = pcall(GetQuestDifficultyColor, quest.level, quest.scaling, quest.id)
		if ok and type(color) == "table" and type(color.r) == "number" and type(color.g) == "number" and type(color.b) == "number" then
			return { color.r, color.g, color.b }
		end
	end
	return STARTER
end

-- The objective of a log quest that is about this item: the name exactly, or (for a quest the data ties to the item)
-- an objective that mentions it.
local function Objective(quest, name, known)
	if not name then return nil end
	for _, o in ipairs(quest.objectives) do
		if o.name == name then return o end
	end
	if known then
		for _, o in ipairs(quest.objectives) do
			if o.text:find(name, 1, true) then return o end
		end
	end
	return nil
end

local function Progress(o)
	if o and o.have and o.need and o.need > 0 then return (" (%d/%d)"):format(o.have, o.need) end
	return ""
end

-- The quest a bag item begins, from the game: (questID, isActive) or nil.
local function BagStarter(tooltip)
	if not (C_Container and C_Container.GetContainerItemQuestInfo) then return nil end
	local owner = tooltip.GetOwner and tooltip:GetOwner()
	if type(owner) ~= "table" or type(owner.GetBagID) ~= "function" or type(owner.GetID) ~= "function" then return nil end
	local okBag, bag = pcall(owner.GetBagID, owner)
	local okSlot, slot = pcall(owner.GetID, owner)
	bag, slot = okBag and Plain(bag, "number"), okSlot and Plain(slot, "number")
	if not (bag and slot) then return nil end
	local ok, info = pcall(C_Container.GetContainerItemQuestInfo, bag, slot)
	if not ok or type(info) ~= "table" then return nil end
	local id = Plain(info.questID, "number")
	if not id or id <= 0 then return nil end
	return id, info.isActive == true
end

-- { { text, r, g, b } } for an item: the quest it begins, then quests in the log, not taken, done; three at most.
-- skip: { [questID] = true }, the quests the hand-in lines write out (they are not named here).
local function Lines(itemID, name, starterID, starterActive, skip)
	local data = Data()
	local known = Item(itemID)
	local entries, seen = {}, {}
	local quests = Log()

	starterID = starterID or (data and data.starts and data.starts[itemID])
	if skip then
		for id in pairs(skip) do seen[id] = true end
		if starterID and skip[starterID] then starterID = nil end
	end
	if starterID then
		local title = Title(starterID)
		if title then
			seen[starterID] = true
			if starterActive or quests.byID[starterID] then
				entries[#entries + 1] = { STARTS_LABEL .. " " .. title .. " - in your log", DONE }
			elseif Completed(starterID) then
				entries[#entries + 1] = { STARTS_LABEL .. " " .. title .. " - done", DONE }
			else
				entries[#entries + 1] = { STARTS_LABEL .. " " .. title, STARTER }
			end
		end
	end

	local knownSet = {}
	for _, id in ipairs(known or {}) do knownSet[id] = true end
	for _, quest in ipairs(quests) do
		if not seen[quest.id] then
			local o = Objective(quest, name, knownSet[quest.id])
			if o or knownSet[quest.id] then
				seen[quest.id] = true
				local title = quest.title or Title(quest.id) or ("quest " .. quest.id)
				entries[#entries + 1] = { MUTED_HEX .. QUEST_LABEL .. "|r " .. title .. Progress(o), DifficultyColor(quest) }
			end
		end
	end

	-- One line per title (report 20261207-022052: "..." -
	-- Black Dragonflight Molt: A Taste of Flame 4022 and 4023 exclude each other, one done, the other never offered):
	-- a quest whose title is done or in your log is not offered as "not taken" again, and a done title is named once.
	local open, done, titled = {}, {}, {}
	for _, quest in ipairs(quests) do if quest.title then titled[quest.title] = true end end
	local pending = {}
	for _, id in ipairs(known or {}) do
		if not seen[id] then
			seen[id] = true
			local title = Title(id)
			if title then
				if Completed(id) then
					if not titled[title] then done[#done + 1] = { QUEST_LABEL .. " " .. title .. " - done", DONE } end
					titled[title] = true
				elseif ForMe(id) then
					pending[#pending + 1] = title
				end
			end
		end
	end
	for _, title in ipairs(pending) do
		if not titled[title] then
			titled[title] = true
			open[#open + 1] = { MUTED_HEX .. QUEST_LABEL .. "|r " .. title .. MUTED_HEX .. " - not taken|r", TEXT }
		end
	end
	for _, e in ipairs(open) do entries[#entries + 1] = e end
	for _, e in ipairs(done) do entries[#entries + 1] = e end

	local lines = {}
	for i = 1, math.min(#entries, MAX_SHOWN) do
		local e = entries[i]
		lines[i] = { e[1], e[2][1], e[2][2], e[2][3] }
	end
	if #entries > MAX_SHOWN then
		lines[#lines + 1] = { ("+%d more"):format(#entries - MAX_SHOWN), MUTED[1], MUTED[2], MUTED[3] }
	end
	return lines
end

--------------------------------------------------------------------------------
-- The post-call
--------------------------------------------------------------------------------

local function LeftLine(tooltip, i)
	local name = tooltip.GetName and tooltip:GetName()
	local region = type(name) == "string" and _G[name .. "TextLeft" .. i]
	return region and Plain(region:GetText(), "string")
end

local function Uncolored(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- (audit 2026-10-08 H4: the colour codes are stripped only from a line holding one of the labels at all - before, two
-- gsubs per tooltip line on every 0.2 s refresh.)
local function HasLines(tooltip)
	for i = 2, tooltip:NumLines() do
		local text = LeftLine(tooltip, i)
		if text and (text:find(QUEST_LABEL, 1, true) or text:find(STARTS_LABEL, 1, true) or text:find(BOOK_LABEL, 1, true)) then
			text = Uncolored(text)
			if text:sub(1, #QUEST_LABEL + 1) == QUEST_LABEL .. " " or text:sub(1, #STARTS_LABEL + 1) == STARTS_LABEL .. " "
				or text:sub(1, #BOOK_LABEL) == BOOK_LABEL then return true end
		elseif text and text:find(HANDIN_LABEL, 1, true) and Uncolored(text):sub(1, #HANDIN_LABEL + 1) == HANDIN_LABEL .. " " then
			return true
		end
	end
	return false
end

local function ItemName(itemID, tooltip)
	if C_Item and C_Item.GetItemNameByID then
		local ok, name = pcall(C_Item.GetItemNameByID, itemID)
		name = ok and Plain(name, "string")
		if name and name ~= "" then return name end
	end
	local first = LeftLine(tooltip, 1)
	if first and first ~= "" then return first end
	return nil
end

local lineCache = ns.TooltipLines.New()
-- A quest title the client loads later (asked for in Title): the kept lines go, the log read stays.
local titleWatch = CreateFrame("Frame")
titleWatch:SetScript("OnEvent", function() lineCache:Clear() end)

local function OnItem(tooltip, data)
	if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
	if tooltip:IsForbidden() then return end
	local db = DB()
	if not db then return end
	local id = type(data) == "table" and data.id or nil
	if issecretvalue(id) or type(id) ~= "number" or id <= 0 then return end
	-- A library book (0.78.0): its own lines from Library Books, never the generic quest line (its hand-in quest is
	-- offered only while you carry the book, so "not taken" misled).
	local books = ns.LibraryBooks and ns.LibraryBooks.TooltipLines
	local bookLines = books and books(id)
	if bookLines then
		if not BooksOn() or HasLines(tooltip) then return end -- a book never gets the generic quest line either
		for _, line in ipairs(bookLines) do tooltip:AddLine(line[1], line[2], line[3], line[4]) end
		return
	end
	if not db.questItems then return end
	if HasLines(tooltip) then return end
	local starterID, starterActive = BagStarter(tooltip)
	-- What the item is handed in for (Modules/Tooltips/HandIns.lua): those quests are not named by the lines here.
	-- (not while one of their names is still loading: the lines here name the quest meanwhile)
	local handIns = ns.HandIns and ns.HandIns.For(id)
	if handIns and not ns.HandIns.Ready(id, handIns) then handIns = nil end
	local skip
	if handIns then
		skip = {}
		for _, quest in ipairs(handIns) do skip[quest.id] = true end
	end
	-- The finished lines per item (audit 2026-10-08 H4), kept while the quest log read is the same (QUEST_LOG_UPDATE and
	-- the rest drop it) and the bag slot's starter is; lines built while a title was still loading are not kept.
	local quests = Log()
	local starter = (starterID and (starterID * 2 + (starterActive and 1 or 0)) or 0) + (handIns and 0.5 or 0)
	local record = lineCache:Get(id, quests, starter)
	if not record then
		titleMissing = false
		local lines = Lines(id, ItemName(id, tooltip), starterID, starterActive, skip)
		record = lineCache:Start(not titleMissing and id or nil, quests, starter)
		for _, line in ipairs(lines) do record:AddLine(line[1], line[2], line[3], line[4]) end
	end
	ns.TooltipLines.Show(tooltip, record)
	-- The hand-in lines last, under a line of air; built each time (the counts are what you carry now), and only shown
	-- whole (a name still loading: the tooltip's next refresh has it).
	if handIns then
		local block = lineCache:Start(nil)
		if ns.HandIns.Add(block, id, handIns) then
			tooltip:AddLine(" ")
			ns.TooltipLines.Show(tooltip, block)
		end
	end
end

-- Called by Modules/Tooltips/Tooltips.lua when it hooks the tooltips and at each of its refreshes: the quest log and
-- title events only while the quest lines are on (plan 2026-10-12 Task 28; a book's lines read neither). Turned on
-- again, the log is read afresh.
local function Start()
	local db = DB()
	local on = db ~= nil and db.questItems and true or false
	if on == watcher:IsEventRegistered("QUEST_LOG_UPDATE") then return end
	watcher:UnregisterAllEvents()
	titleWatch:UnregisterAllEvents()
	log = nil
	lineCache:Clear()
	if not on then return end
	for _, event in ipairs(LOG_EVENTS) do
		if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then watcher:RegisterEvent(event) end
	end
	if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("QUEST_DATA_LOAD_RESULT") then titleWatch:RegisterEvent("QUEST_DATA_LOAD_RESULT") end
end

-- What your quests want, read from the log now (whether or not the tooltip lines are on), for Modules/QoL/Scrap.lua: the
-- user, 2026-11-06, "it just sold my quest items" - Weapons of Choice wants a Razormane Backstabber, a Charred Razormane
-- Wand and a Razormane War Shield: ordinary weapons the game does not flag as quest items, so the scrap rule "gear you
-- can't wear" sold them. { names = { [objective's item name] = true }, quests = { [questID] = true } }.
local function Wanted()
	local fresh = ReadLog()
	local names, quests = {}, {}
	for _, quest in ipairs(fresh) do
		quests[quest.id] = true
		for _, o in ipairs(quest.objectives) do
			if o.name and o.name ~= "" then names[o.name] = true end
		end
	end
	return { names = names, quests = quests }
end

-- True when a quest in your log wants this item: an objective names it, or the data ties it to that quest.
local function WantedItem(wanted, itemID, name)
	if type(wanted) ~= "table" then return false end
	if name and wanted.names[name] then return true end
	local quests = Item(itemID) or {}
	for _, quest in ipairs(quests) do
		if wanted.quests[quest] then return true end
	end
	-- Or a quest not taken yet that you can take and have not done (2026-11-28: the Charred Razormane Wand was marked
	-- scrap before Weapons of Choice was taken - "these are important for the quest").
	for _, quest in ipairs(quests) do
		if ForMe(quest) and not Completed(quest) then return true end
	end
	return false
end

ns.QuestItems = {
	Wanted = Wanted,
	WantedItem = WantedItem,
	OnItem = Guard(OnItem),
	Start = Start,
	BooksOn = BooksOn,
	Quest = Quest, -- the packed data's readers (also for the harness)
	Item = Item,
	Lines = Lines, -- for the harness
	Forget = function() log = nil lineCache:Clear() end,
}
