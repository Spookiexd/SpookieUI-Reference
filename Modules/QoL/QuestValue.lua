-- Most valuable reward (Quests > Quest log, key bestReward; idea from the EllesmereUI 10.0.6 study 2026-12-03, written
-- from scratch here). When a quest lets you choose a reward, a gold coin sits on the choice that sells to a vendor for
-- the most (sell price x count): in the quest window, the quest log and the map's quest details.
--
-- Facts (Blizzard's source for client 1.60.1, Blizzard_UIPanels_Game/Mainline/QuestInfo.lua - the [Family] file, which
-- Camelot loads; the live dump 70790 has QuestInfo_Display, QuestInfoRewardsFrame, MapQuestInfoRewardsFrame):
--   * QuestFrame.lua and QuestMapFrame.lua show a quest through the global QuestInfo_Display(template, parent, accept,
--     material, mapView). QuestInfo_ShowRewards is not hookable: the templates keep the original function in their
--     element tables (QuestInfo.lua:1157 ...), so the post-hook goes on QuestInfo_Display, which runs it.
--   * After it, QuestInfoFrame.rewardsFrame (QuestInfoRewardsFrame, or MapQuestInfoRewardsFrame for the map) holds
--     RewardButtons; a choice button has type "choice", objectType "item" and its choice index as its ID
--     (QuestInfo_ShowRewardAsItemCommon: questItem:SetID(index)). QuestInfoFrame.questLog says which API answers it:
--     GetQuestLogItemLink / GetQuestLogChoiceInfo for the log and map, GetQuestItemLink / GetQuestItemInfo for the NPC.
--   * The sell price is C_Item.GetItemInfo's 11th return; nil while the item is not cached: GET_ITEM_INFO_RECEIVED is
--     listened to only while such a quest is shown, and the marks are worked out again when it fires.
-- Look: Blizzard's gold coin (atlas auctionhouse-icon-coin-gold, else Interface\MoneyFrame\UI-GoldIcon) at the item
-- icon's top left, on a frame of ours that is a child of the reward button (kept in a weak table). Nothing of
-- Blizzard's is written, moved or sized. No mark when fewer than two choices sell for anything, or two tie for most.

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("questValue")

local V = {}
ns.QuestValue = V

local db
local hooked
local marks = setmetatable({}, { __mode = "k" }) -- reward button -> our mark frame
local waiting = CreateFrame("Frame")
local COIN = 14

local function Mark(button)
	local mark = marks[button]
	if mark then return mark end
	mark = CreateFrame("Frame", nil, button)
	mark:SetSize(COIN, COIN)
	local icon = rawget(button, "Icon")
	if type(icon) == "table" and icon.GetObjectType then mark:SetPoint("TOPLEFT", icon, "TOPLEFT", -3, 3) else mark:SetPoint("TOPLEFT", button, "TOPLEFT", -3, 3) end
	mark:SetFrameLevel(button:GetFrameLevel() + 5)
	local tex = mark:CreateTexture(nil, "OVERLAY")
	tex:SetAllPoints()
	if C_Texture and C_Texture.GetAtlasInfo and Call(C_Texture.GetAtlasInfo, "auctionhouse-icon-coin-gold") then
		tex:SetAtlas("auctionhouse-icon-coin-gold")
	else
		tex:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
	end
	mark.tex = tex
	marks[button] = mark
	return mark
end

local function HideAll()
	for _, mark in pairs(marks) do mark:Hide() end
end

-- link, count of a choice button.
local function Choice(button)
	local id = Plain(button:GetID(), "number")
	if not id then return end
	if QuestInfoFrame and QuestInfoFrame.questLog then
		local _, _, count = Call(GetQuestLogChoiceInfo, id)
		return Call(GetQuestLogItemLink, "choice", id), Plain(count, "number") or 1
	end
	local _, _, count = Call(GetQuestItemInfo, "choice", id)
	return Call(GetQuestItemLink, "choice", id), Plain(count, "number") or 1
end

-- The best button, nil when none; second return true when a price is not known yet.
local function Best()
	local frame = QuestInfoFrame and QuestInfoFrame.rewardsFrame
	local buttons = frame and frame:IsShown() and frame.RewardButtons
	if not buttons then return nil end
	local best, bestValue, tie, priced, unknown = nil, 0, false, 0, false
	for _, button in ipairs(buttons) do
		if button:IsShown() and button.type == "choice" and button.objectType == "item" then
			local link, count = Choice(button)
			local price = link and Plain((select(11, Call(C_Item.GetItemInfo, link))), "number")
			if not price then
				unknown = true
			elseif price > 0 then
				priced = priced + 1
				local value = price * count
				if value > bestValue then best, bestValue, tie = button, value, false
				elseif value == bestValue then tie = true end
			end
		end
	end
	if priced < 2 or tie then best = nil end
	return best, unknown
end

local function Update()
	HideAll()
	waiting:UnregisterAllEvents()
	if not (db and db.bestReward) then return end
	local best, unknown = Best()
	if unknown then waiting:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
	if best then Mark(best):Show() end
end
V.Update = Guard(Update)

waiting:SetScript("OnEvent", function()
	-- one redraw per burst of item answers
	waiting:UnregisterAllEvents()
	C_Timer.After(0.1, V.Update)
end)

function V.Refresh(settings)
	db = settings
	if db.bestReward and not hooked and type(QuestInfo_Display) == "function" then
		hooked = true
		ns.Features.Hooked({ "questBestReward" }, function() return db and db.bestReward and true or false end)
		hooksecurefunc("QuestInfo_Display", V.Update)
	end
	if hooked then V.Update() end
end

V.Marks = function() return marks end -- for the harness
