-- Quality of life > Quests: accept and hand in quests without clicking through the dialogs, and Blizzard's own
-- "track new quests" setting. What it leaves to the player (ideas round 1, 2026-09-28, the rules AutoTurnIn,
-- QuickQuest and Leatrix Plus follow):
--   * the whole talk when Shift is held as it opens (or within a second before), so an NPC's other options can be used
--   * repeatable, daily and weekly quests (cloth donations, reputation turn-ins, Darkmoon tickets ...)
--   * hand-ins that cost gold, or take items that are uncommon or better or sell for a gold or more
--   * timed and escort quests (accepting starts them), and NPCs whose quests are donations or buffs
--     (Data/QuestSkip.lua, generated from the quest database)
--   * quests with no accept step (donations, rewards to claim: QuestSkip's handIn) unless they can be handed in at
--     once - what they take is in the bags, Turn in quests is on, no gold - and always at a donation NPC (0.99.91)
--   * quests on the player's own "never automate" list: hold Ctrl+Shift as a quest window opens to add it
--   * optionally grey (trivial) quests
--   * a lone gossip option that changes the character (Legacy reset, talents, professions, a price; Data/GossipGuard.lua)
--   * library books and the Friend of the Library tiers (Data/LibraryBooks.lua): never automated (2026-10-09). The
--     librarian's greeting gets a "Turn in N books" button at its bottom left instead, beside Goodbye: one click hands
--     in every book quest the window offers, one after another (BOOKS below)
--
-- Facts from Blizzard's source for client 1.60.1 (Mainline QuestFrame.lua, GossipInfoDocumentation.lua):
--   * The quest frame's own buttons call AcceptQuest, CompleteQuest and GetQuestReward(choice); a choice of 0 is
--     "no reward to choose", 1 is taken when there is exactly one. A hand-in that costs money asks first
--     (CONFIRM_COMPLETE_EXPENSIVE_QUEST) - that one is left to the player.
--   * Gossip lists quests as GossipQuestUIInfo { title, questID, isComplete, isTrivial, isIgnored, repeatable,
--     frequency, isLegendary ... }; C_GossipInfo.SelectAvailableQuest / SelectActiveQuest take the questID.
--   * The older greeting window (QUEST_GREETING): GetAvailableQuestInfo(i) -> isTrivial, frequency, isRepeatable,
--     isLegendary, questID (QuestFrame.lua:378); GetActiveQuestID(i); GetActiveTitle(i) -> title, isComplete.
--   * "Track new quests" is the CVar autoQuestWatch (default 1; the live dump of 2026-09-22 had it at 0).

local _, ns = ...

local MODULE_ID = "quests"
local db

local Guard = ns.Guard("quest automation")
local issecretvalue = issecretvalue or function() return false end

local SKIP = ns.Data.QuestSkip or { noAccept = {}, repeatable = {}, npcs = {}, handIn = {} }
local GOLD = 10000 -- copper: an item that sells for this much is not handed over without asking
local skipNpc = false -- this talk is with a donation, currency or buff NPC (TalkOpened; Allowed, HandInAllowed)
-- A quest list was on screen this talk (gossip or greeting), and the quest we picked from it ourselves: a quest window
-- that opens from that list for any other quest was the player's own click - to read it, not to take it
-- (2026-10-05: "even if I click a quest it shouldn't be accepted automatically if I just want to read it").
local listShown, ourPick = false, nil
local listedPick -- an always-list quest we opened ourselves (OnProgress closes it again when the bags lack its items)

--------------------------------------------------------------------------------
-- Is this one ours to do?
--------------------------------------------------------------------------------

local function Repeatable(questID, flagged, frequency)
	if flagged or (frequency and frequency > 0) then return true end
	if questID and SKIP.repeatable[questID] then return true end
	return questID ~= nil and C_QuestLog.IsRepeatableQuest ~= nil and C_QuestLog.IsRepeatableQuest(questID) == true
end

-- The library's quests from Data/LibraryBooks.lua (loads after this file: built on first use). books: questID -> true
-- for each book's hand-in (librarian and trainer); library: those and the tier quests; titles: the same by title, for
-- a greeting entry that gives no questID (a book's name is its quest's title).
local library
local function Library()
	if library then return library end
	local data = ns.Data and ns.Data.LibraryBooks
	library = { books = {}, all = {}, bookTitles = {}, allTitles = {} }
	if not data then return library end
	for _, book in ipairs(data.books or {}) do
		if book.quest then library.books[book.quest], library.all[book.quest] = true, true end
		if book.name then library.bookTitles[book.name], library.allTitles[book.name] = true, true end
	end
	for _, tier in ipairs(data.tiers or {}) do
		if tier.quest then library.all[tier.quest] = true end
		if tier.name then library.allTitles[tier.name] = true end
	end
	return library
end
local function LibraryQuest(id, title)
	local lib = Library()
	if id then return lib.all[id] == true end
	return title ~= nil and lib.allTitles[title] == true
end
local function BookQuest(id, title)
	local lib = Library()
	if id then return lib.books[id] == true end
	return title ~= nil and lib.bookTitles[title] == true
end

-- A quest with no accept step (SKIP.handIn: a donation, a reward to claim) opens straight on its hand-in page when it
-- is picked from an NPC's list. Picking one that cannot be handed in only opened a page the player had not asked for,
-- which was then closed (0.80: CloseQuest) - and that closed the whole talk, once per such quest the NPC offered
-- (the user, 2026-11-11: the cloth quartermaster's window shut three times before it stayed). So one is picked only
-- with what it takes in the bags, and never at a skip-list NPC: its donations are the player's to choose. Picking one
-- is a hand-in, so it also waits for Turn in quests, and one that costs gold is never picked (the hand-in would stop
-- on Blizzard's question). Asked for a list's entries only (OnGossip, OnGreeting): a quest that shows an accept page
-- has an accept step whatever the data says.
local function HandInReady(id)
	local takes = id and SKIP.handIn and SKIP.handIn[id]
	if not takes then return true end -- has an accept step, or is not known: as any other quest
	if skipNpc or not db.autoTurnIn then return false end
	if takes == true then return true end -- takes no item
	if takes:find("gold", 1, true) then return false end
	for item, count in takes:gmatch("(%d+):(%d+)") do
		local have = C_Item.GetItemCount(tonumber(item))
		if type(have) ~= "number" or issecretvalue(have) or have < tonumber(count) then return false end
	end
	return true
end

-- Always turned in (the user 2026-11-25): Alterac Valley's repeatable turn-ins of both sides, handed in whenever the
-- bags hold what they take, even with Turn in quests off or repeatables left to you; plus the player's own (db.turnInList,
-- Alt-Shift as its window opens). Ids from the Forever quest data (Naowh DiscoveryData Quests.lua).
local ALWAYS_IN = {
	-- Horde
	[7385] = "A Gallon of Blood", [6801] = "Lokholar the Ice Lord", [7224] = "Enemy Booty", [6741] = "More Booty!",
	[5893] = "Coldtooth Supplies", [6985] = "Irondeep Supplies", [7001] = "Empty Stables", [7002] = "Ram Hide Harnesses",
	[6825] = "Call of Air - Guse's Fleet", [6826] = "Call of Air - Jeztor's Fleet", [6827] = "Call of Air - Mulverick's Fleet",
	-- Alliance
	[7386] = "Crystal Cluster", [6881] = "Ivus the Forest Lord", [7223] = "Armor Scraps", [6781] = "More Armor Scraps",
	[6982] = "Coldtooth Supplies", [5892] = "Irondeep Supplies", [7027] = "Empty Stables", [7026] = "Ram Riding Harnesses",
	[6941] = "Call of Air - Vipore's Fleet", [6942] = "Call of Air - Slidore's Fleet", [6943] = "Call of Air - Ichman's Fleet",
}
local function Listed(id, title)
	if not (db and db.alwaysTurnIn) then return false end
	if id and db.never[id] then return false end
	if id and (ALWAYS_IN[id] or (type(db.turnInList) == "table" and db.turnInList[id])) then return true end
	if type(title) ~= "string" or issecretvalue(title) then return false end
	for _, name in pairs(type(db.turnInList) == "table" and db.turnInList or {}) do if name == title then return true end end
	return false
end

-- info: { questID, title, repeatable, frequency, trivial, legendary }; picking up: accept, else hand in.
local function Allowed(info, pickingUp)
	local id = info.questID
	if id and db.never[id] then return false end
	if LibraryQuest(id, info.title) then return false end -- the books button's (2026-10-09)
	if info.legendary then return false end
	-- At a skip-list NPC a repeatable is always left, whatever the option says: those are its donations and buffs.
	if (db.skipRepeatable or skipNpc) and Repeatable(id, info.repeatable, info.frequency) then return false end
	if pickingUp then
		if id and SKIP.noAccept[id] then return false end
		if db.skipGrey and info.trivial then return false end
	end
	return true
end

-- The items a hand-in takes: true when one of them is worth asking about (not a quest item, and uncommon or better,
-- or selling for a gold or more). An item whose info is not cached yet counts as worth asking about.
local function TakesGoods()
	for i = 1, GetNumQuestItems() do
		local link = GetQuestItemLink("required", i)
		if not link then return true end
		local _, _, quality, _, _, _, _, _, _, _, sellPrice, classID = C_Item.GetItemInfo(link)
		if quality == nil then return true end
		if classID ~= Enum.ItemClass.Questitem and (quality >= 2 or (sellPrice or 0) >= GOLD) then return true end
	end
	return false
end

--------------------------------------------------------------------------------
-- The talk: Shift, the NPC, the never list
--------------------------------------------------------------------------------

local lastShift = 0 -- when Shift last went down
local talkPaused = false -- this whole talk is left to the player
local closeToken = 0

local function NpcID()
	local guid = UnitGUID("npc")
	if type(guid) ~= "string" or issecretvalue(guid) then return nil end
	return tonumber((select(6, strsplit("-", guid))))
end

-- NPCs whose list is left alone for the rest of the session: a pick of ours there opened a hand-in page that could
-- not be completed (OnProgress).
local leftLists = {}
local function ListLeft()
	local npc = NpcID()
	return npc ~= nil and leftLists[npc] == true
end

-- A window of the talk opened: Shift held now or a moment ago pauses until it ends. An NPC on the skip list no longer
-- pauses the whole talk - its ordinary quests are automated as anywhere else (2026-10-02 in game: Mangletooth, a Blood
-- Shard buff NPC, never had "Tribes at War" accepted); only its repeatables, its quests with no accept step (0.99.91)
-- and its hand-ins that take items are left.
local function TalkOpened()
	closeToken = closeToken + 1
	if IsShiftKeyDown() or GetTime() - lastShift < 1 then talkPaused = true end
	local npc = NpcID()
	skipNpc = npc ~= nil and SKIP.npcs[npc] == true
end

-- The talk ended unless another of its windows opens right after (gossip -> quest -> gossip).
local function TalkClosed()
	closeToken = closeToken + 1
	local token = closeToken
	C_Timer.After(0.3, function() if token == closeToken then talkPaused, skipNpc, listShown, ourPick, listedPick = false, false, false, nil, nil end end)
end

-- Ctrl+Shift as a quest window opens: that quest goes on the never list.
local function MaybeRemember()
	if IsShiftKeyDown() and IsAltKeyDown() and not IsControlKeyDown() then
		local id = GetQuestID()
		if id and id ~= 0 then
			if type(db.turnInList) ~= "table" then db.turnInList = {} end
			if not db.turnInList[id] and not ALWAYS_IN[id] then
				db.turnInList[id] = GetTitleText() or ("quest " .. id)
				ns.Print(("quests: \"%s\" will always be turned in when you have what it takes."):format(db.turnInList[id]))
				if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
			end
		end
		return
	end
	if not (IsShiftKeyDown() and IsControlKeyDown()) then return end
	local id = GetQuestID()
	if not id or id == 0 or db.never[id] then return end
	db.never[id] = GetTitleText() or true
	ns.Print(("quests: \"%s\" will always be left to you."):format(type(db.never[id]) == "string" and db.never[id] or tostring(id)))
	if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
end

--------------------------------------------------------------------------------
-- Each window
--------------------------------------------------------------------------------

-- Each quest is picked once per 10 seconds: a quest that cannot be taken (a full log) or handed in would otherwise
-- bring the same window back forever.
local picked = {}
local function Fresh(key)
	local now = GetTime()
	if picked[key] and now - picked[key] < 10 then return false end
	picked[key] = now
	return true
end

-- The gossip guard (Data/GossipGuard.lua, 2026-10-09): an option that changes the character in a big or lasting way is
-- never picked by itself - Harbinger Balthazad's one option "I would like to rewrite my legacy." resets the Legacy perks.
-- Denied: a guarded NPC or option id, text matching a guard pattern, unreadable text, any price field (GossipOptionUIInfo
-- has none in 12.1's docs; read in case Forever adds one), and an option that answered an earlier pick of ours this
-- session with a confirmation popup (GOSSIP_CONFIRM with a cost, CONFIRM_TALENT_WIPE: OnConfirmPopup below).
local confirmed = {} -- gossipOptionID -> true: opened a confirmation popup after our pick (this session)
local told = {} -- option text -> true: the chat line was printed (once per session each)
local lastAuto, lastAutoAt = nil, 0 -- our last auto-picked option and when

local function Guarded(option, npc)
	local guard = ns.Data and ns.Data.GossipGuard or {}
	local id, name = option.gossipOptionID, option.name
	if npc and guard.npcs and guard.npcs[npc] then return true end
	if id and ((guard.options and guard.options[id]) or confirmed[id]) then return true end
	if (tonumber(option.money) or 0) > 0 or (tonumber(option.cost) or 0) > 0 then return true end
	if type(name) ~= "string" or issecretvalue(name) then return true end
	local text = name:lower()
	for _, pattern in ipairs(guard.text or {}) do
		if text:find(pattern) then return true end
	end
	return false
end

-- An NPC with nothing but one option and no quests (a flight master, a vendor, a stable master): that option at once,
-- unless the guard above leaves it to the player (one quiet chat line per option per session).
local function OneOption()
	if not db.skipGossip then return end
	if (C_GossipInfo.GetNumAvailableQuests() or 0) > 0 or (C_GossipInfo.GetNumActiveQuests() or 0) > 0 then return end
	local options = C_GossipInfo.GetOptions() or {}
	local option = options[1]
	if #options ~= 1 or not option.gossipOptionID then return end
	if option.status and option.status ~= (Enum.GossipOptionStatus and Enum.GossipOptionStatus.Available or 0) then return end -- locked or unavailable
	if Guarded(option, NpcID()) then
		local name = type(option.name) == "string" and not issecretvalue(option.name) and option.name or "this option"
		if not told[name] then
			told[name] = true
			ns.Print(("did not auto-select '%s' (changes your character)"):format(name))
		end
		return
	end
	lastAuto, lastAutoAt = option.gossipOptionID, GetTime()
	C_GossipInfo.SelectOption(option.gossipOptionID)
end

-- A confirmation popup right after our pick (Blizzard shows it; nothing here ever answers it): that option is not
-- picked again this session. GOSSIP_CONFIRM names the option (gossipID); CONFIRM_TALENT_WIPE does not, so our last pick.
local function OnConfirmPopup(event, gossipID)
	if not lastAuto or GetTime() - lastAutoAt > 2 then return end
	if event == "GOSSIP_CONFIRM" and gossipID ~= lastAuto then return end
	confirmed[lastAuto] = true
	lastAuto = nil
end

-- 0.99.158: a talk where Guide me takes a quest of its stop (Modules/Guide/DungeonPickup.lua) is its own for that
-- window: nothing is picked or handed in here, so the two never pick in one breath. The guide's quest taken, the
-- window comes back without it and the automation goes on as before.
-- The window's list is noted (listShown) before the guide's claim: a quest the player then opens from it is theirs to
-- read, never accepted here (review of 0.99.158). A quest the guide picked or accepted within its 10 s (a full log
-- refused it) is left alone as long (GuideHolds): the same refusal would come back.
local function GuideClaims(window)
	local pickup = ns.DungeonPickup
	return pickup ~= nil and pickup.Claims(window) == true
end
local function GuideHolds(questID)
	local pickup = ns.DungeonPickup
	return pickup ~= nil and questID ~= nil and pickup.Holds(questID) == true
end

-- Gossip: a finished quest first, then one to pick up. The window comes back after each step, so one per event.
local function OnGossip()
	if (C_GossipInfo.GetNumAvailableQuests() or 0) > 0 then listShown = true end
	if GuideClaims("gossip") then return end
	-- the always list: a finished one, else one with no accept step to try (closed again when the bags lack its items)
	for _, quest in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
		if quest.isComplete and Listed(quest.questID, quest.title) and Fresh("in" .. quest.questID) then C_GossipInfo.SelectActiveQuest(quest.questID) return end
	end
	for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
		if Listed(quest.questID, quest.title) and Fresh("up" .. quest.questID) then ourPick = quest.questID listedPick = quest.questID C_GossipInfo.SelectAvailableQuest(quest.questID) return end
	end
	if db.autoTurnIn then
		for _, quest in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
			local info = { questID = quest.questID, title = quest.title, repeatable = quest.repeatable, frequency = quest.frequency, legendary = quest.isLegendary }
			if quest.isComplete and Allowed(info, false) and Fresh("in" .. quest.questID) then C_GossipInfo.SelectActiveQuest(quest.questID) return end
		end
	end
	if db.autoAccept and not ListLeft() then
		for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
			local info = { questID = quest.questID, title = quest.title, repeatable = quest.repeatable, frequency = quest.frequency, trivial = quest.isTrivial, legendary = quest.isLegendary }
			if not quest.isIgnored and Allowed(info, true) and HandInReady(quest.questID) and not GuideHolds(quest.questID) and Fresh("up" .. quest.questID) then ourPick = quest.questID C_GossipInfo.SelectAvailableQuest(quest.questID) return end
		end
	end
	OneOption()
end

-- The older greeting window some NPCs and objects use.
local function OnGreeting()
	if GetNumAvailableQuests() > 0 then listShown = true end
	if GuideClaims("greeting") then return end
	for i = 1, GetNumActiveQuests() do
		local title, isComplete = GetActiveTitle(i)
		local id = GetActiveQuestID and GetActiveQuestID(i) or nil
		if isComplete and Listed(id, title) and Fresh("in" .. tostring(id or title)) then SelectActiveQuest(i) return end
	end
	for i = 1, GetNumAvailableQuests() do
		local id = select(5, GetAvailableQuestInfo(i))
		local title = GetAvailableTitle(i)
		if Listed(id, title) and Fresh("up" .. tostring(id or title)) then ourPick = id or true listedPick = id or true SelectAvailableQuest(i) return end
	end
	if db.autoTurnIn then
		for i = 1, GetNumActiveQuests() do
			local title, isComplete = GetActiveTitle(i)
			local info = { questID = GetActiveQuestID and GetActiveQuestID(i) or nil, title = title }
			if isComplete and Allowed(info, false) and Fresh("in" .. tostring(info.questID or title)) then SelectActiveQuest(i) return end
		end
	end
	if db.autoAccept and not ListLeft() then
		for i = 1, GetNumAvailableQuests() do
			local isTrivial, frequency, isRepeatable, isLegendary, questID = GetAvailableQuestInfo(i)
			local info = { questID = questID, title = GetAvailableTitle(i), repeatable = isRepeatable, frequency = frequency, trivial = isTrivial, legendary = isLegendary }
			if Allowed(info, true) and HandInReady(questID) and not GuideHolds(questID) and Fresh("up" .. tostring(questID or GetAvailableTitle(i))) then ourPick = questID or true SelectAvailableQuest(i) return end
		end
	end
end

-- A note above the quest window's Accept button for a quest that starts the moment it is accepted - an escort, or a
-- timed quest - and so is never accepted for the player (the user, 2026-10-02: "..." just did not get
-- picked up, with nothing saying why). Blizzard's look: the alert icon and gold small text, on the detail panel.
local notice
local function Notice(questID)
	local why = questID and SKIP.noAccept[questID]
	if not (QuestFrameDetailPanel and QuestFrameAcceptButton) then return end
	if not notice then
		notice = CreateFrame("Frame", nil, QuestFrameDetailPanel)
		notice:SetSize(300, 18)
		notice:SetPoint("BOTTOMLEFT", QuestFrameAcceptButton, "TOPLEFT", 2, 6)
		notice.icon = notice:CreateTexture(nil, "ARTWORK")
		notice.icon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
		notice.icon:SetSize(16, 16)
		notice.icon:SetPoint("LEFT")
		notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		notice.text:SetPoint("LEFT", notice.icon, "RIGHT", 4, 0)
		notice.text:SetPoint("RIGHT")
		notice.text:SetJustifyH("LEFT")
	end
	if type(why) ~= "string" then
		notice:Hide()
		return
	end
	local seconds = tonumber(why:match("^timed:(%d+)"))
	if why == "escort" then
		notice.text:SetText("Escort quest: it starts as soon as you accept.")
	elseif seconds then
		notice.text:SetText(("Timed quest: %s once you accept."):format(SecondsToTime(seconds)))
	else
		notice:Hide()
		return
	end
	notice:Show()
end

local function OnDetail()
	if GuideClaims("detail") then ourPick = nil return end
	local id = GetQuestID()
	if GuideHolds(id) then ourPick = nil return end
	-- Opened from a list by the player, not by us: leave it to them.
	local picked = ourPick
	ourPick = nil
	if listShown and not (picked == true or (picked and picked == id)) then return end
	-- an always-list quest we picked that asks to be accepted first
	if picked and Listed(id, GetTitleText()) then
		if QuestGetAutoAccept() then AcknowledgeAutoAcceptQuest() else AcceptQuest() end
		return
	end
	-- Grey quests: the detail window carries no trivial flag of its own, so ask the quest log (2026-10-05: "A Recipe
	-- for Death" was accepted at the Sepulcher with Skip low-level quests on - a quest window opened straight from
	-- the NPC skipped the list's check).
	local trivial = id and C_QuestLog.IsQuestTrivial and C_QuestLog.IsQuestTrivial(id) or false
	if not db.autoAccept or not Allowed({ questID = id, trivial = trivial }, true) then return end
	if QuestGetAutoAccept() then AcknowledgeAutoAcceptQuest() else AcceptQuest() end
end

local function HandInAllowed()
	if not Allowed({ questID = GetQuestID() }, false) then return false end
	local money = GetQuestMoneyToGet()
	if money and money > 0 then return false end -- costs gold: Blizzard asks, the player decides
	if db.skipGoods and TakesGoods() then return false end
	if skipNpc and GetNumQuestItems() > 0 then return false end -- a skip-list NPC's hand-in that takes anything (shards)
	return true
end

local function OnProgress()
	local qid = GetQuestID()
	if Listed(qid, GetTitleText()) then
		local money = GetQuestMoneyToGet()
		if IsQuestCompletable() and not (money and money > 0) then listedPick = nil CompleteQuest() return end
		-- not enough in the bags: our own try is closed again, quietly (the NPC's list stays ours to automate)
		if listedPick and (listedPick == true or listedPick == qid) then listedPick, ourPick = nil, nil CloseQuest() return end
		return
	end
	if db.autoTurnIn and IsQuestCompletable() and HandInAllowed() then CompleteQuest() return end
	-- A quest we picked from the list that opens on its hand-in page (a donation: no accept step) and cannot be handed
	-- in yet: we close it, so picking it up for the player never leaves them on a page they did not ask for (2026-10-07:
	-- talking to Vehena, the cloth quartermaster, opened "A Donation of Wool - 60 Wool Cloth" with no wool in the bags).
	-- 0.99.91: quests known to open so are no longer picked at all (HandInReady). One the data does not know is still
	-- closed, and nothing more is picked up from that NPC's list this session, so its window closes once at most.
	local id = GetQuestID()
	if ourPick and not IsQuestCompletable() and (ourPick == true or ourPick == id) then
		ourPick = nil
		local npc = NpcID()
		if npc and not leftLists[npc] then
			leftLists[npc] = true
			ns.Print("this quest opened on a page that cannot be completed yet, so it was closed. Quests here are yours to pick until /reload")
		end
		CloseQuest()
	end
end

-- The reward that sells for the most, or nil when any price is not known yet (the item is not cached).
local function BestSeller(count)
	local best, bestPrice
	for i = 1, count do
		local link = GetQuestItemLink("choice", i)
		if not link then return nil end
		local price = select(11, C_Item.GetItemInfo(link))
		if price == nil then return nil end
		if not bestPrice or price > bestPrice then best, bestPrice = i, price end
	end
	return best
end

local function OnComplete()
	if Listed(GetQuestID(), GetTitleText()) then
		local money = GetQuestMoneyToGet()
		if not (money and money > 0) and GetNumQuestChoices() <= 1 then GetQuestReward(GetNumQuestChoices()) end
		return
	end
	if not db.autoTurnIn or not HandInAllowed() then return end
	local count = GetNumQuestChoices()
	if count <= 1 then
		GetQuestReward(count)
	elseif db.rewardChoice == "price" then
		local best = BestSeller(count)
		if best then GetQuestReward(best) end -- an unknown price: leave the choice open
	end
end

--------------------------------------------------------------------------------
-- BOOKS: "Turn in N books" at the librarian (2026-10-09)
--------------------------------------------------------------------------------
-- Each library book is handed in on its own quest, offered as an available quest (yellow !) in the librarian's
-- gossip or greeting window while the book is in the bags (Data/LibraryBooks.lua: Owen Thadd, Garion Wendell; the
-- set = 60 books at the mage trainer). Automation leaves them (Allowed); a UIPanelButtonTemplate button at the
-- window's bottom left, mirroring Goodbye (QuestFrame.xml / GossipFrame.xml: 78x22 at BOTTOMRIGHT -6, 4), hands them
-- all in on one click. The chain runs on the same events and calls as the automation above (no hardware event
-- needed for any of them - auto turn-in has used them from events since 0.9): pick a book (a finished one first) ->
-- QUEST_DETAIL accept -> QUEST_PROGRESS complete -> QUEST_COMPLETE take the reward (one or none to choose) -> the
-- window comes back -> the next book. It stops when no book is left, at a reward choice, a hand-in that costs gold or
-- cannot be completed, any other quest's window, combat, or 3 seconds with no next window (the NPC closed the talk:
-- the button picks up again on the next talk). The tier quests (Friend of the Library) are left to the player: they
-- offer a choice of rewards.

local BOOK_WAIT = 3 -- seconds the chain waits for the next window
local chain -- the click's run: { token, tries = { [questID or title] = n }, steps }
local bookButtons = {} -- gossip / greeting -> our button
local RefreshBookButtons

-- The book quests the open window offers, finished ones first: { { key, Select } ... }. path "gossip" or "greeting"
-- reads that one; nil reads both (the other path's lists are empty / 0: rulebook, an NPC uses one of the two).
local function BookEntries(path)
	local done, offered = {}, {}
	for _, quest in ipairs(path ~= "greeting" and C_GossipInfo.GetActiveQuests() or {}) do
		local id = quest.questID
		if quest.isComplete and BookQuest(id, quest.title) then
			done[#done + 1] = { key = id or quest.title, Select = function() C_GossipInfo.SelectActiveQuest(id) end }
		end
	end
	for _, quest in ipairs(path ~= "greeting" and C_GossipInfo.GetAvailableQuests() or {}) do
		local id = quest.questID
		if not quest.isIgnored and BookQuest(id, quest.title) then
			offered[#offered + 1] = { key = id or quest.title, Select = function() C_GossipInfo.SelectAvailableQuest(id) end }
		end
	end
	for i = 1, path ~= "gossip" and GetNumActiveQuests() or 0 do
		local title, isComplete = GetActiveTitle(i)
		local id = GetActiveQuestID and GetActiveQuestID(i) or nil
		if isComplete and BookQuest(id, title) then done[#done + 1] = { key = id or title, Select = function() SelectActiveQuest(i) end } end
	end
	for i = 1, path ~= "gossip" and GetNumAvailableQuests() or 0 do
		local id = select(5, GetAvailableQuestInfo(i))
		local title = GetAvailableTitle(i)
		if BookQuest(id, title) then offered[#offered + 1] = { key = id or title, Select = function() SelectAvailableQuest(i) end } end
	end
	for _, entry in ipairs(offered) do done[#done + 1] = entry end
	return done
end

-- The chain ends: the button shows what is left (nothing: hidden). A reason is said in chat.
local function BookStop(why)
	if not chain then return end
	chain = nil
	if why then ns.Print("quests: " .. why) end
	RefreshBookButtons()
end

-- Each step waits for the next window; none within BOOK_WAIT ends the chain quietly.
local function BookArm()
	chain.token = chain.token + 1
	local token = chain.token
	C_Timer.After(BOOK_WAIT, function() if chain and chain.token == token then BookStop() end end)
end

-- A gossip or greeting window: the next book, or the end.
local function BookNext()
	local entry = BookEntries()[1]
	if not entry then BookStop() return end
	local tries = (chain.tries[entry.key] or 0) + 1
	chain.tries[entry.key] = tries
	chain.steps = chain.steps + 1
	-- The same book back three times (a full quest log, the server refusing it), or a runaway: stop.
	if tries > 3 or chain.steps > 200 then BookStop("a library book could not be handed in; the rest are left to you.") return end
	BookArm()
	entry.Select()
end

-- The quest windows: only a book of ours is taken through; anything else stops the chain and stays open.
local function BookWindow(event)
	local id = GetQuestID()
	if not BookQuest(id ~= 0 and id or nil, GetTitleText()) then BookStop() return end
	local money = GetQuestMoneyToGet()
	if money and money > 0 then BookStop() return end
	if event == "QUEST_DETAIL" then
		BookArm()
		if QuestGetAutoAccept() then AcknowledgeAutoAcceptQuest() else AcceptQuest() end
	elseif event == "QUEST_PROGRESS" then
		if not IsQuestCompletable() then BookStop() return end
		BookArm()
		CompleteQuest()
	else -- QUEST_COMPLETE
		local count = GetNumQuestChoices() or 0
		if count > 1 then BookStop("choose this book's reward; the rest are left to you.") return end
		BookArm()
		GetQuestReward(count)
	end
end

local function BookEvent(event)
	if event == "GOSSIP_SHOW" or event == "QUEST_GREETING" then BookNext() else BookWindow(event) end
end

local function BookStart()
	if chain or InCombatLockdown() or not (db and db.bookButton) then return end
	if not BookEntries()[1] then RefreshBookButtons() return end
	chain = { token = 0, tries = {}, steps = 0 }
	RefreshBookButtons()
	BookNext()
end

local function BookButton(which)
	if bookButtons[which] then return bookButtons[which] end
	local panel, frame
	if which == "gossip" then
		frame = GossipFrame
		panel = frame and frame.GreetingPanel
	else
		frame, panel = QuestFrame, QuestFrameGreetingPanel
	end
	if not (frame and panel) then return nil end
	local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	button:SetSize(120, 22)
	button:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 6, 4) -- Goodbye's place, mirrored
	button:SetFrameLevel(panel:GetFrameLevel() + 5)
	button:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		BookStart()
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Turn in all books")
		GameTooltip:AddLine("Hands in every library book you carry, one after another. Stops when a book has a reward to choose.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	button:Hide()
	bookButtons[which] = button
	return button
end

-- Each button follows its window: shown with the count while it offers books, hidden otherwise, in combat or with
-- the option off; disabled while the chain runs.
function RefreshBookButtons()
	local on = db and db.bookButton and not InCombatLockdown()
	for _, which in ipairs({ "gossip", "greeting" }) do
		local count = on and #BookEntries(which) or 0
		local button = count > 0 and BookButton(which) or bookButtons[which]
		if button then
			if count > 0 then
				button:SetText(count == 1 and "Turn in 1 book" or ("Turn in %d books"):format(count))
				local width = button:GetTextWidth()
				button:SetWidth(math.max(120, math.ceil(type(width) == "number" and width or 0) + 28))
				button:SetEnabled(chain == nil)
				button:Show()
			else
				button:Hide()
			end
		end
	end
end

local HANDLERS = {
	GOSSIP_SHOW = OnGossip,
	QUEST_GREETING = OnGreeting,
	QUEST_DETAIL = OnDetail,
	QUEST_PROGRESS = OnProgress,
	QUEST_COMPLETE = OnComplete,
}
local QUEST_WINDOWS = { QUEST_DETAIL = true, QUEST_PROGRESS = true, QUEST_COMPLETE = true }
local LIST_WINDOWS = { GOSSIP_SHOW = true, QUEST_GREETING = true }

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, key, down)
	if event == "MODIFIER_STATE_CHANGED" then
		if (key == "LSHIFT" or key == "RSHIFT") and down == 1 then lastShift = GetTime() end
		return
	end
	if event == "PLAYER_REGEN_DISABLED" then BookStop() RefreshBookButtons() return end -- never in combat
	if event == "PLAYER_REGEN_ENABLED" then RefreshBookButtons() return end
	if event == "GOSSIP_CLOSED" or event == "QUEST_FINISHED" then TalkClosed() return end
	if event == "GOSSIP_CONFIRM" or event == "CONFIRM_TALENT_WIPE" then OnConfirmPopup(event, key) return end
	TalkOpened()
	if QUEST_WINDOWS[event] then MaybeRemember() end
	if event == "QUEST_DETAIL" then Notice(GetQuestID()) end -- the note shows on a paused talk too
	-- The books chain owns the talk while it runs (a Shift-paused talk too: the click was the player's).
	if chain then
		BookEvent(event)
		if LIST_WINDOWS[event] then RefreshBookButtons() end
		return
	end
	if LIST_WINDOWS[event] then RefreshBookButtons() end
	if talkPaused then return end
	HANDLERS[event]()
end))

--------------------------------------------------------------------------------
-- Wowhead button in the quest log's details view
--------------------------------------------------------------------------------
-- Sits right of Blizzard's Back button in QuestMapFrame.DetailsFrame.BackFrame (QuestMapFrame.xml: BackButton is a
-- 90x22 UIPanelButtonTemplate at LEFT 11,4), mirrored on the right. The game cannot open a browser, so a click opens
-- a StaticPopup-looking dialog with the link selected for Ctrl+C. Our own frames only: nothing Blizzard's is changed.

local WOWHEAD_QUEST = "https://www.wowhead.com/forever/quest="
local linkButton, linkDialog

local function LinkDialog()
	if linkDialog then return linkDialog end
	local dialog = CreateFrame("Frame", "SpookieUIQuestLinkDialog", UIParent)
	dialog:SetSize(360, 112)
	dialog:SetPoint("TOP", 0, -135)
	dialog:SetFrameStrata("DIALOG")
	dialog:SetToplevel(true)
	dialog:EnableMouse(true)
	dialog:Hide()
	CreateFrame("Frame", nil, dialog, "DialogBorderTemplate"):SetAllPoints()

	dialog.title = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	dialog.title:SetPoint("TOP", 0, -18)
	dialog.title:SetWidth(320)
	dialog.title:SetWordWrap(false)

	local box = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
	box:SetSize(300, 20)
	box:SetPoint("TOP", 3, -40)
	box:SetAutoFocus(false)
	box:SetScript("OnEscapePressed", function() dialog:Hide() end)
	box:SetScript("OnEnterPressed", function() dialog:Hide() end)
	-- The field is for copying: typing puts the link back, so a stray key never leaves a broken one.
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput and dialog.url then self:SetText(dialog.url) self:HighlightText() end
	end)
	box:SetScript("OnKeyDown", function(_, key)
		if key == "C" and IsControlKeyDown() then C_Timer.After(0, function() dialog:Hide() end) end
	end)
	dialog.box = box

	local hint = dialog:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("TOP", box, "BOTTOM", -3, -4)
	hint:SetText("Press Ctrl-C to copy the link")

	local close = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate")
	close:SetSize(120, 22)
	close:SetPoint("BOTTOM", 0, 16)
	close:SetText(CLOSE)
	close:SetScript("OnClick", function() dialog:Hide() end)

	dialog:SetScript("OnShow", function() PlaySound(SOUNDKIT.IG_MAINMENU_OPEN) end)
	dialog:SetScript("OnHide", function() PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE) box:ClearFocus() end)
	linkDialog = dialog
	return dialog
end

local function ShowQuestLink(questID)
	if type(questID) ~= "number" or questID <= 0 then return end
	local dialog = LinkDialog()
	dialog.url = WOWHEAD_QUEST .. questID
	dialog.title:SetText(C_QuestLog.GetTitleForQuestID(questID) or ("Quest " .. questID))
	dialog:Show()
	dialog.box:SetText(dialog.url)
	dialog.box:SetFocus()
	dialog.box:HighlightText()
end

-- 2026-10-10: the "Wowhead link" entry in the quest log's own right-click menu (Menu.ModifyMenu on
-- MENU_QUEST_MAP_LOG_TITLE) is gone: Blizzard's menu system run with addon code in it crashes the client on build
-- 70338 (docs/FOREVER-RULEBOOK.md, UI/ContextMenu.lua). The Wowhead button in a quest's details stays.

local function LinkButton()
	if linkButton then return linkButton end
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	local backFrame = details and details.BackFrame
	if not backFrame then return end
	local button = CreateFrame("Button", nil, backFrame, "UIPanelButtonTemplate")
	button:SetSize(90, 22)
	-- Right beside Back, on its line (2026-10-05: the user did not see it at the frame's right edge).
	if backFrame.BackButton then
		button:SetPoint("LEFT", backFrame.BackButton, "RIGHT", 6, 0)
	else
		button:SetPoint("LEFT", 107, 4)
	end
	button:SetFrameLevel(backFrame:GetFrameLevel() + 5)
	button:SetText("Wowhead")
	button:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
		ShowQuestLink(details.questID)
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Wowhead")
		GameTooltip:AddLine("Get a link to this quest on Wowhead: comments, maps and item drops.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	linkButton = button
	return button
end

local detailsHooked = false
local function RefreshLinkButton()
	if db and db.wowheadButton then
		-- The details frame may not exist yet at login: try again each time it shows. Hooked only once the button is
		-- on (options audit 2026-10-18: it was hooked at login with the button off); the hook stays until /reload.
		local details = QuestMapFrame and QuestMapFrame.DetailsFrame
		if details and not detailsHooked then
			detailsHooked = true
			details:HookScript("OnShow", function() RefreshLinkButton() end)
		end
		local button = LinkButton()
		if button then button:Show() end
	elseif linkButton then
		linkButton:Hide()
		if linkDialog then linkDialog:Hide() end
	end
end

--------------------------------------------------------------------------------
-- Party icon on the quest log's rows (0.99.107, docs/mockups/questlog-party-icon.html)
--------------------------------------------------------------------------------
-- A small group icon under the track box of each quest someone in the party also has. Blizzard says it twice already:
-- the count before the title ("[1] [53] Yuka Screwspigot", QuestMapFrame.lua QuestLogQuests_GetTitle:
-- QuestUtils_GetNumPartyMembersOnQuest(questID) > 0) and the names in the row's tooltip (SetQuestPartyProgress). The
-- icon asks what that count asks (C_QuestLog.IsUnitOnQuest for party1..GetNumSubgroupMembers()) right after
-- Blizzard's own redraw, in a post-hook of the global QuestLogQuests_Update, so the two always agree. It adds no
-- count and no tooltip line of its own.
--   * The rows come from a pool that hands them out anew on every redraw (QuestScrollFrame.titleFramePool), so every
--     active row is looked at each time. A frame of ours per row with one texture, a child of the row: it scrolls, is
--     clipped and hides with it. Kept in a weak table by row; nothing of Blizzard's is written, moved or sized.
--   * Art: the quest log's own gold group icon (QUEST_TAG_ATLAS[Enum.QuestTag.Group], Blizzard_FrameXMLBase/
--     Constants.lua); should this client lack it, the quick-join group icon the dungeon cards use (DungeonsFinderArt).
--   * A one-line row with the objectives hidden is 30 high (8 + 12 + 4 + 6, QuestLogQuests_AddQuestButton) and has no
--     room under its track box: no icon there. Blizzard's [1] and the tooltip still say it.
--   * A quest that gains the icon while its row is on screen fades in (200 ms); it goes at once. A redraw (a scroll,
--     a search, a header unfolding, the log opening, Blizzard's frequent QUEST_LOG_UPDATE) replays nothing: the fade
--     belongs to the quest, not to the row, and a row that was not there at the last redraw is drawn as it is. In
--     combat and with Reduce motion every change is its end state.
--   * The hook goes in the first time the option is on and stays until /reload; with the option off it draws nothing.

local PARTY_ATLAS, PARTY_ATLAS_FALLBACK = "questlog-questtypeicon-group", "socialqueuing-icon-group"
local PARTY_SIZE, PARTY_GAP, PARTY_ALPHA, PARTY_FADE = 14, 2, 0.75, 0.2
local PARTY_MIN_ROW = 35 -- the mockup's spec: lower rows have no room for 2 + 14 under the track box
local partyIcons = setmetatable({}, { __mode = "k" }) -- Blizzard's row -> our icon's frame
local partyNow = {} -- questID -> the frame that shows its icon now
local partyHad = {} -- questID -> whether the party had it, for each row of the last redraw
local partyFade = {} -- questID -> the alpha its running fade set last (a redraw mid-fade carries it to the quest's row)
local partyHooked, partyDrawn, partyWatch = false, false, nil

local function BuildPartyIcon(row)
	local box = row.Checkbox
	if type(box) ~= "table" then return nil end
	local icon = CreateFrame("Frame", nil, row)
	icon:SetSize(PARTY_SIZE, PARTY_SIZE)
	icon:SetPoint("TOP", box, "BOTTOM", 0, -PARTY_GAP)
	icon:EnableMouse(false) -- the row's tooltip and the track box's click area stay Blizzard's
	local art = icon:CreateTexture(nil, "OVERLAY")
	art:SetAllPoints()
	art:SetAtlas(C_Texture.GetAtlasInfo(PARTY_ATLAS) and PARTY_ATLAS or PARTY_ATLAS_FALLBACK)
	icon.art = art
	partyIcons[row] = icon
	return icon
end

-- Blizzard's own test (QuestUtils_GetNumPartyMembersOnQuest), stopped at the first member who has it.
local function PartyHas(questID, members)
	for i = 1, members do
		local ok, has = pcall(C_QuestLog.IsUnitOnQuest, "party" .. i, questID)
		if ok and ns.IsPlain(has) and has then return true end
	end
	return false
end

local function ClearPartyIcons()
	for _, icon in pairs(partyIcons) do icon:Hide() end
	for questID in pairs(partyFade) do ns.Motion.Stop(partyIcons, questID) end
	wipe(partyFade)
	wipe(partyNow)
	wipe(partyHad)
end

local function FadePartyIcon(questID)
	partyFade[questID] = 0
	ns.Motion.Run(partyIcons, questID, PARTY_FADE, 0, function(p)
		local alpha = PARTY_ALPHA * p
		partyFade[questID] = alpha
		local icon = partyNow[questID]
		if icon then icon:SetAlpha(alpha) end
	end, function() partyFade[questID] = nil end)
end

local function DrawPartyIcons()
	local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
	if type(pool) ~= "table" or type(pool.EnumerateActive) ~= "function" then return end
	if not (db and db.partyIcon) then
		if partyDrawn then
			partyDrawn = false
			ClearPartyIcons()
		end
		return
	end
	if not partyWatch then
		-- The log closing (or a quest's details taking its place) forgets the last redraw: opening it fades nothing in.
		partyWatch = CreateFrame("Frame", nil, QuestScrollFrame)
		partyWatch:SetScript("OnHide", function() wipe(partyHad) end)
	end
	partyDrawn = true
	local members = ns.Plain(GetNumSubgroupMembers(), "number") or 0
	local moving = not InCombatLockdown() and not ns.Motion.reduced
	local had = {}
	wipe(partyNow)
	for row in pool:EnumerateActive() do
		local questID = ns.Plain(row.questID, "number")
		local has = questID ~= nil and PartyHas(questID, members)
		if questID then had[questID] = has end
		local height = ns.Plain(row:GetHeight(), "number")
		local wanted = has and height ~= nil and height >= PARTY_MIN_ROW
		local icon = partyIcons[row] or (wanted and BuildPartyIcon(row)) or nil
		if wanted and icon then
			partyNow[questID] = icon
			-- Gained since the last redraw, with its row there then too: the one change that fades.
			if moving and partyHad[questID] == false then FadePartyIcon(questID) end
			icon:SetAlpha(partyFade[questID] or PARTY_ALPHA)
			icon:Show()
		elseif icon then
			icon:Hide()
		end
	end
	for questID in pairs(partyFade) do
		if not partyNow[questID] then
			ns.Motion.Stop(partyIcons, questID)
			partyFade[questID] = nil
		end
	end
	partyHad = had
end

local function RefreshPartyIcons()
	if db.partyIcon and not partyHooked and type(QuestLogQuests_Update) == "function" then
		partyHooked = true
		ns.Features.Hooked({ "questPartyIcon" }, function() return db and db.partyIcon and true or false end)
		hooksecurefunc("QuestLogQuests_Update", Guard(DrawPartyIcons))
	end
	-- The option changed with the log open: drawn or cleared now, not at Blizzard's next redraw.
	if partyHooked then DrawPartyIcons() end
end

--------------------------------------------------------------------------------
-- Quest glow (0.99.118, docs/mockups/new-for-you/card.html; the user, 2026-11-15)
--------------------------------------------------------------------------------
-- The game's own setting outlineModeShowLootEffectWhenDisabled (references/live/beta-end/cvars.txt:1410, default 0)
-- at 1: quest NPCs and objects - a quest tablet, an item to pick up - sparkle gold. Until 0.99.118 it was
-- Performance's "Quest item sparkle" row; Performance.lua's split moves a tick there to this switch.
--   * The client reads it when the game starts: a change shows from the next game start, and a /reload is not enough
--     (the user, 2026-11-15). Written at once all the same, so the next start has it; the row's note and the New for
--     you card say when it shows. No reload is offered for it.
--   * The player's own value is kept by CVarBackup (owner "questGlow", in SpookieUIDB: it survives a crash) and put
--     back when the switch goes off. A backup Performance's row left is taken over.
--   * The game's graphics presets put it back to 0, the client's default: written again a second after one changes
--     (the Forever Loot Sparkles addon, which does only this, waits a second too), and once more five seconds into a
--     login (settings kept by the account can arrive after it). CVarBackup reads a value at the client's default as
--     the client's reset, not the player's change, so the switch stays on.
--   * Off is free: nothing registered, no timer; the frame for the game's settings changes is made the first time
--     the switch is on.
local GLOW_CVAR, GLOW_OWNER = "outlineModeShowLootEffectWhenDisabled", "questGlow"
local GLOW_PRESETS = { graphicsquality = true, raidgraphicsquality = true }
local glowEvents
-- The value as this interface loaded, before anything here wrote it: what the game shows until its next start (after
-- a /reload it may already hold a change made earlier this game session, which then shows as no change).
local glowAtLoad = ns.CVarBackup and ns.CVarBackup.Read(GLOW_CVAR)

local function GlowExists() return ns.CVarBackup.Exists(GLOW_CVAR) end

local RefreshGlow
local function GlowLater(seconds)
	C_Timer.After(seconds, Guard(function() if db and db.questGlow then RefreshGlow() end end))
end

RefreshGlow = function()
	local CV = ns.CVarBackup
	local entry = CV.Store()[GLOW_CVAR]
	if type(entry) == "table" and entry.owner == "performance" then entry.owner = GLOW_OWNER end
	CV.Reconcile(GLOW_OWNER, db.questGlow and { [GLOW_CVAR] = "1" } or {})
	if db.questGlow and C_EventUtils.IsEventValid("CVAR_UPDATE") then
		if not glowEvents then
			glowEvents = CreateFrame("Frame")
			glowEvents:SetScript("OnEvent", Guard(function(_, _, name)
				if not (db and db.questGlow) or type(name) ~= "string" or issecretvalue(name) then return end
				name = name:lower()
				if name == GLOW_CVAR:lower() then RefreshGlow() elseif GLOW_PRESETS[name] then GlowLater(1) end
			end))
		end
		glowEvents:RegisterEvent("CVAR_UPDATE")
	elseif glowEvents then
		glowEvents:UnregisterAllEvents()
	end
end

-- When the switch's state shows (nil: it shows now). long: the card's words, else the option row's note.
local function GlowNote(on, long)
	if not GlowExists() then return long and nil or "not on this client" end
	if glowAtLoad == nil then return nil end
	if on and glowAtLoad ~= "1" then return long and "Shows from your next game start" or "from next game start" end
	if not on and glowAtLoad == "1" and ns.CVarBackup.Read(GLOW_CVAR) ~= "1" then
		return long and "Gone from your next game start" or "gone at next game start"
	end
	return nil
end
ns.QuestGlow = { Note = GlowNote, AtLoad = function() return glowAtLoad end, Events = function() return glowEvents end,
	SetAtLoad = function(value) glowAtLoad = value end } -- docs/harness/newforyou.lua

local function Refresh(settings)
	db = settings
	db.never = db.never or {}
	RefreshGlow()
	-- (0.93: the one-time "Wowhead button on" of 2026-10-05 went. Its default has been on since; the block only turned it
	-- on for a fresh Off install - options audit 2026-10-18. The wowheadOnce record it left is read by nothing.)
	RefreshLinkButton()
	RefreshPartyIcons()
	if ns.QuestValue then Guard(ns.QuestValue.Refresh)(db) end -- Quest log > Most valuable reward: QuestValue.lua
	if ns.QuestFocus then Guard(ns.QuestFocus.Refresh)(db) end -- Quest log > Show the quest you track: QuestFocus.lua
	events:UnregisterAllEvents()
	if db.autoAccept or db.autoTurnIn or db.skipGossip or db.bookButton or db.alwaysTurnIn then
		for event in pairs(HANDLERS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		for _, event in ipairs({ "GOSSIP_CLOSED", "QUEST_FINISHED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "GOSSIP_CONFIRM", "CONFIRM_TALENT_WIPE" }) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		-- Shift (talk yourself) matters only to what is automated, not to the books button alone (options audit 2026-10-18).
		if (db.autoAccept or db.autoTurnIn or db.skipGossip or db.alwaysTurnIn) and C_EventUtils.IsEventValid("MODIFIER_STATE_CHANGED") then
			events:RegisterEvent("MODIFIER_STATE_CHANGED")
		end
	end
	if not db.bookButton then BookStop() end
	RefreshBookButtons()
end

local function NeverCount()
	local count = 0
	for _ in pairs(db and db.never or {}) do count = count + 1 end
	return count
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Quests",
	neutral = { autoAccept = false, autoTurnIn = false, alwaysTurnIn = false, skipGossip = false, wowheadButton = false, partyIcon = false, bookButton = false, questGlow = false, mapFocus = false, bestReward = false },
	-- The setup's Quality of life: Spookie's QoL profile (Data/SpookiePreset.lua qol), and the quest glow on (the user,
	-- 2026-11-15), which came after the profile was frozen.
	qolLine = "Quest accept, turn-in",
	qolDefaults = { questGlow = true, mapFocus = true, bestReward = true }, -- mapFocus: 0.99.352, a new row (QuestFocus.lua); bestReward 0.99.363 (QuestValue.lua)
	defaults = { autoAccept = true, autoTurnIn = true, skipGossip = true, rewardChoice = "choose", skipRepeatable = true, skipGoods = true, skipGrey = false, wowheadButton = true, partyIcon = true, bookButton = true, questGlow = true, mapFocus = true, bestReward = true, never = {},
		alwaysTurnIn = true, turnInList = {} }, -- 0.99.249: the always list (ALWAYS_IN and the player's own)
	OnEnable = function(settings)
		Refresh(settings)
		if settings.questGlow then GlowLater(5) end
	end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	footer = "Hold Shift when talking to do it yourself  ·  Ctrl-Shift as a quest opens: never automate it  ·  Alt-Shift: always turn it in",
	sections = {
		{ title = "Automation", options = {
			{ key = "autoAccept", label = "Accept quests", type = "check", tip = "Picks up quests from NPCs and objects without the dialog. Timed and escort quests are left to you: accepting starts them." },
			{ key = "skipGrey", label = "Skip low-level quests", type = "check", dependsOn = "autoAccept", tip = "Quests far below your level are left to you." },
			{ key = "autoTurnIn", label = "Turn in quests", type = "check", tip = "Turns in completed quests. A turn-in that costs gold is always left to you." },
			{ key = "rewardChoice", label = "Rewards", type = "choice", dependsOn = "autoTurnIn", choices = {
				{ value = "choose", label = "Let me choose" },
				{ value = "price", label = "Highest sell price" },
			}, tip = "Quests with one reward or none are turned in either way." },
			{ key = "alwaysTurnIn", label = "Always turn in listed quests", type = "check",
				note = function() local n = 0 for _ in pairs(db and db.turnInList or {}) do n = n + 1 end return n > 0 and ("Alterac Valley + " .. n .. " of yours") or "Alterac Valley" end,
				tip = function()
					local lines = { "Turned in whenever you have what they take, even with Turn in quests off. Hold Alt-Shift as a quest window opens to add it.", "", "Alterac Valley:" }
					local seen, names = {}, {}
					for _, name in pairs(ALWAYS_IN) do if not seen[name] then seen[name] = true names[#names + 1] = name end end
					table.sort(names)
					for _, name in ipairs(names) do lines[#lines + 1] = "  " .. name end
					local own = {}
					for id, title in pairs(db and db.turnInList or {}) do own[#own + 1] = type(title) == "string" and title or ("quest " .. id) end
					if #own > 0 then table.sort(own) lines[#lines + 1] = "" lines[#lines + 1] = "Yours:" for _, t in ipairs(own) do lines[#lines + 1] = "  " .. t end end
					return table.concat(lines, "\n")
				end },
			{ label = "Your turn-in list", type = "button", text = "Clear", dependsOn = "alwaysTurnIn",
				note = function() local n = 0 for _ in pairs(db and db.turnInList or {}) do n = n + 1 end return n > 0 and (n .. (n == 1 and " quest" or " quests")) or "none yet" end,
				tip = "Quests you added with Alt-Shift. Clear empties it; the Alterac Valley ones stay.",
				onClick = function() if db then db.turnInList = {} end if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end end },
		} },
		{ title = "World", options = {
			{ key = "questGlow", label = "Quest glow", type = "check",
				tip = "Quest NPCs and objects, such as a quest tablet or an item to pick up, sparkle gold. The game's own setting, read when the game starts: a change shows from your next game start. Off puts your own setting back.",
				note = function(d) return GlowNote(d.questGlow) end, noteColor = "info", enabledIf = function() return GlowExists() end },
		} },
		{ title = "Quest log", side = true, options = {
			{ label = "Automatic quest tracking", type = "check", gameSetting = true, tip = "Quests you accept go to the Objective Tracker. The game's own setting, with no checkbox in its options on this client.",
				get = function() return C_CVar.GetCVarBool("autoQuestWatch") end,
				set = function(value) C_CVar.SetCVar("autoQuestWatch", value and "1" or "0") end },
			{ key = "wowheadButton", label = "Wowhead button", type = "check", tip = "A Wowhead button next to Back in a quest's details. It gives you the quest's Wowhead link to copy." },
			{ key = "mapFocus", label = "Show the quest you track", type = "check",
				search = "map quest list click pin show focus fold collapse headers zones track tracker scroll",
				tip = "Track a quest with the world map open - on the map or in the objective tracker: the quest list beside the map opens that quest's zone, folds the others and scrolls to the quest with a short glow." },
			{ key = "bestReward", label = "Mark the most valuable reward", type = "check",
				search = "reward choice sell price vendor value gold coin best",
				tip = "When a quest lets you choose a reward, a gold coin marks the one that sells to a vendor for the most." },
			{ key = "partyIcon", label = "Party icon", type = "check", tip = "A small group icon in the quest log on each quest someone in your party also has; the quest's tooltip names who." },
		} },
		{ title = "Left to you", options = {
			{ key = "skipRepeatable", label = "Repeatable quests", type = "check", enabledIf = function(d) return d.autoAccept or d.autoTurnIn end, tip = "Repeatable quests: cloth donations, reputation turn-ins, Darkmoon tickets. Donation and buff NPCs are always left to you." },
			{ key = "skipGoods", label = "Turn-ins that take valuables", type = "check", dependsOn = "autoTurnIn", tip = "When a quest takes items that are uncommon or better, or sell for a gold or more." },
			{ label = "Never automate", type = "button", text = "Clear",
				note = function() local count = NeverCount() return count > 0 and (count .. (count == 1 and " quest" or " quests")) or "none yet" end,
				tip = function()
					local lines = {}
					for id, title in pairs(db and db.never or {}) do lines[#lines + 1] = type(title) == "string" and title or ("quest " .. id) end
					table.sort(lines)
					return #lines > 0 and table.concat(lines, "\n") or "Hold Ctrl-Shift as a quest window opens to add that quest."
				end,
				onClick = function()
					if db then db.never = {} end
					if ns.Panel and ns.Panel.RefreshAll then ns.Panel.RefreshAll() end
				end },
		} },
		{ title = "Dialog", side = true, options = {
			{ key = "skipGossip", label = "Skip dialog with one option", type = "check", tip = "A flight master, innkeeper or vendor with nothing else to say opens its window at once. An option that changes your character (legacy, talents, professions, anything with a price) is always left to you. Hold Shift to talk normally." },
			{ key = "bookButton", label = "Turn in all books button", type = "check", tip = "At your librarian, a button at the bottom left of the window hands in every library book you carry in one click. Library book quests are never accepted or turned in automatically." },
		} },
	},
}
ns.QuestNotice = function() return notice end -- docs/harness/run.lua
ns.QuestPartyIcon = { Hooked = function() return partyHooked end, Icon = function(row) return partyIcons[row] end, Watch = function() return partyWatch end } -- docs/harness/questpartyicon.lua
ns.QuestBooks = { Buttons = function() return bookButtons end, Running = function() return chain ~= nil end } -- docs/harness/questbooks.lua
