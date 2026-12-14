-- A click on our quest pin is Blizzard's own click (0.99.372; the user 2026-12-04, reports 012653 / 012848 / 012909:
-- "...").
--
-- Facts from the three reports: zoomed in, the mark under the pointer was Blizzard's own quest ring (its click watches
-- and super-tracks the quest: yellow, shown in the list); zoomed out, or on a zone beside the one underneath, it was
-- our pin (LogQuests.lua), whose click only pointed the arrow and moved the map - Blizzard draws its rings for the map
-- underneath alone. SpookieUI must not track a quest itself: C_QuestLog.AddQuestWatch and
-- C_SuperTrack.SetSuperTrackedQuestID called from addon code run Blizzard's tracker in tainted execution
-- (NavigationMap.lua's quest click note).
--
-- So the click is handed to Blizzard's code by the game's own secure way (Blizzard_FrameXML/SecureTemplates.lua
-- SECURE_ACTIONS.click: a secure action button of type "click" calls delegate:Click(button), and the delegate's handler
-- runs untainted - what a key bound to "click a button" does):
--   * The delegate is Blizzard's own quest button for that quest in the quest list beside the map (QuestScrollFrame's
--     POI buttons, Blizzard_POIButton: POIButtonMixin:OnClick watches the quest and super-tracks it, or clears the
--     selection when it is the selected one - the same handler the map's ring uses). It need not be under the pointer,
--     nor scrolled into view.
--   * One secure button of ours (SpookieUIQuestClick) lies over the hovered quest pin, unseen: it takes the left click
--     and nothing else - no hover (the pin keeps its glow and tooltip), the right click passed through where the game
--     allows. Placed in screen coordinates on UIParent, never anchored to a pin: a protected frame restricts what it
--     hangs on (rulebook 2026-10-07).
--   * The list shows a quest's button only under an open zone heading. After the pointer has rested on the pin
--     (INTENT) the quest's heading is opened (ExpandQuestHeader, a plain game call - QoL/QuestFocus.lua does the same
--     after a pick); it is closed again when the pointer leaves without a pick. Blizzard's own hover callout opens it
--     too (QuestLogScrollFrameMixin:OnMapCanvasPinEnter, with its scrollToLogQuest setting).
--   * Not in combat (a secure button cannot be placed, and a quest-log change from addon code in a fight breaks the
--     tracker's next redraw), not while the list is hidden, filtered or behind a quest's details: the click is ours
--     then, as before (the arrow and the glide, NavigationMap.lua PickData).
--   * After each handed click the result is looked at: the quest selected (or the selection cleared, when it was the
--     selected one). A click that changed nothing falls back to ours at once, and after MISSES of them the hand-over
--     stays off for the session - never a click that does nothing.
-- Every hand-over is kept (the last 30) in the plain global SpookieUIQuestClickTrace for SpookieProbe's reports: the
-- secure click, a forbidden delegate and taint are things only the live client shows.
-- Off = free: nothing exists until NavigationMap.lua first asks for a quest pin under the pointer.

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local Guard = ns.Guard("quest click")

local QC = {}
ns.QuestClick = QC

-- Seconds the pointer rests on a pin before its zone heading is opened in the list. 0.05 since 0.99.386 (0.15 before):
-- report 20261204-085514, "..." - the press came while the heading was still being opened, so the
-- button was not there yet and the click was ours (the arrow, no tracking). After the heading is opened the list is
-- looked at again on the next frames (Again below), not at the pin's next look 0.05-0.1 s later.
local INTENT = 0.05
local MISSES = 2

local button
local armed       -- { pin, data, quest, target, left, bottom, width, height }
local opened      -- the heading opened for the hover: { title, quest }
local restPin, restSince
local press       -- the click under way: { quest, data, was }
local misses = 0
QC.rightPasses = false

local function Note(entry)
	local trace = rawget(_G, "SpookieUIQuestClickTrace")
	if type(trace) ~= "table" then trace = {} rawset(_G, "SpookieUIQuestClickTrace", trace) end
	entry.at = date and date("%H:%M:%S") or nil
	trace[#trace + 1] = entry
	while #trace > 30 do table.remove(trace, 1) end
end

local function SuperTracked()
	return Plain(Call(C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID), "number")
end

-- The quest list beside the map, as it must be for a hand-over: shown, not filtered by its search box.
local function List()
	local list = rawget(_G, "QuestScrollFrame")
	if not (type(list) == "table" and list.IsVisible and list:IsVisible()) then return nil end
	local box = rawget(list, "SearchBox")
	local text = box and box.GetText and Plain(box:GetText(), "string")
	if text and text ~= "" then return nil end
	return list
end

-- Blizzard's quest button for this quest in the list: a button with a POI style whose quest it is (a list row is a
-- button with that quest too - its click opens the quest's details, so the style is what tells them apart).
local function ListButton(quest)
	local list = List()
	local contents = list and rawget(list, "Contents")
	if type(contents) ~= "table" or not contents.GetChildren then return nil end
	for _, child in ipairs({ contents:GetChildren() }) do
		if not child:IsForbidden() and child:IsShown() and child:IsObjectType("Button")
			and type(child.GetStyle) == "function" and type(child.GetQuestID) == "function"
			and Plain(Call(child.GetQuestID, child), "number") == quest then
			return child
		end
	end
	return nil
end

-- The quest's zone heading in the log: its index and info, nil when it has none.
local function Heading(quest)
	if not (C_QuestLog and C_QuestLog.GetHeaderIndexForQuest and C_QuestLog.GetInfo) then return nil end
	local index = Plain(Call(C_QuestLog.GetHeaderIndexForQuest, quest), "number")
	local info = index and Call(C_QuestLog.GetInfo, index)
	if type(info) == "table" and info.isHeader then return index, info end
	return nil
end

-- The heading we opened for a hover is closed again (found by its title: indexes move as headings open and close),
-- unless its quest is the selected one now.
local function CloseOpened()
	local was = opened
	opened = nil
	if not was or InCombatLockdown() then return end
	if SuperTracked() == was.quest then return end
	local count = Plain(Call(C_QuestLog.GetNumQuestLogEntries), "number") or 0
	for i = 1, count do
		local info = Call(C_QuestLog.GetInfo, i)
		if type(info) == "table" and info.isHeader and info.title == was.title then
			if not info.isCollapsed and type(CollapseQuestHeader) == "function" then CollapseQuestHeader(i) end
			return
		end
	end
end

local function Disarm()
	if not button or not armed then armed = nil return end
	if InCombatLockdown() then return end
	armed = nil
	button:UnregisterEvent("PLAYER_REGEN_DISABLED")
	button:Hide()
	button:ClearAllPoints()
end

-- A frame's box in UIParent's units.
local function Box(frame)
	local left, bottom, width, height = frame:GetRect()
	left, bottom, width, height = Plain(left, "number"), Plain(bottom, "number"), Plain(width, "number"), Plain(height, "number")
	local scale, ui = Plain(frame:GetEffectiveScale(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
	if not (left and bottom and width and height and scale and ui and ui > 0) then return nil end
	local k = scale / ui
	return left * k, bottom * k, width * k, height * k
end

-- A left click reached our own pin while the button lay armed over it (NavigationMap.lua's pin OnClick). The reports of
-- 2026-12-04 hold eleven "armed" and not one "handed" or "miss" though quest pins were clicked: the click did not
-- arrive at the button. Noted with both boxes and the button's state, so the next report says why.
function QC.PinTookClick(pin)
	if not (armed and armed.pin == pin and button) then return end
	local bl, bb, bw, bh = Box(button)
	local pl, pb, pw, ph = Box(pin)
	local function R(v) return v and math.floor(v + 0.5) or "?" end
	Note({ event = "pin took the click", quest = armed.quest,
		button = ("%s,%s %sx%s"):format(R(bl), R(bb), R(bw), R(bh)), pin = ("%s,%s %sx%s"):format(R(pl), R(pb), R(pw), R(ph)),
		shown = button:IsShown() and true or false, visible = button:IsVisible() and true or false,
		strata = button:GetFrameStrata(), level = button:GetFrameLevel(), pinStrata = pin:GetFrameStrata(), pinLevel = pin:GetFrameLevel(),
		clicks = button.IsMouseClickEnabled and button:IsMouseClickEnabled() or "?" })
end

-- After a handed click: what became of it. The quest selected, or the selection cleared when it was the selected one,
-- is Blizzard's answer; anything else is a miss and the click is ours after all.
local function Result()
	local p = press
	press = nil
	if not p then return end
	local now = SuperTracked()
	local ok = (p.was == p.quest and now ~= p.quest) or (p.was ~= p.quest and now == p.quest)
	-- (no button of Blizzard's for the quest at the press - the list drew itself again: the click is ours, no miss counted)
	if p.noTarget then
		Note({ event = "no button at the press", quest = p.quest })
		if ns.Nav.PickData then ns.Nav.PickData(p.data) end
		return
	end
	Note({ event = ok and "handed" or "miss", quest = p.quest, was = p.was or false, now = now or false })
	if ok then
		misses = 0
		-- (Follow the tracked quest off: the arrow is ours to point, as after a click on Blizzard's ring, LogQuests.lua)
		local follow = ns.QuestFollow
		if now == p.quest and p.data.place and not (follow and follow.On and follow.On()) then ns.Nav.SetTarget(p.data.place) end
		return
	end
	misses = misses + 1
	if misses >= MISSES then Note({ event = "off for the session", misses = misses }) end
	if ns.Nav.PickData then ns.Nav.PickData(p.data) end
end

local function Button()
	if button then return button end
	button = CreateFrame("Button", "SpookieUIQuestClick", UIParent, "SecureActionButtonTemplate")
	-- Up AND down: with ActionButtonUseKeyDown on a secure button acts on the press (Modules/Guide/Rares.lua, 2026-10-03)
	button:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
	button:SetAttribute("type", "click")
	button:SetFrameStrata("TOOLTIP")
	button:SetMouseMotionEnabled(false) -- the hover stays the pin's: its glow and its tooltip
	-- the right click goes on to the pin where the game lets a frame pass a button through (a stack's list of quests)
	if button.SetPassThroughButtons then QC.rightPasses = pcall(button.SetPassThroughButtons, button, "RightButton") and true or false end
	button:Hide()
	-- The secure action runs on the press with ActionButtonUseKeyDown on, else on the release: that half of the click
	-- is the one noted before and looked at after (the pin may be drawn again by the pick itself, and the other half
	-- then never reaches this button).
	local function Acting(down) return (down and true or false) == (GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") and true or false) end
	button:HookScript("PreClick", Guard(function(_, _, down)
		if not armed or not Acting(down) then return end
		press = { quest = armed.quest, data = armed.data, was = SuperTracked() }
		-- The list recycles its buttons when it draws itself again (a heading opened a moment ago): the one this click
		-- goes to is asked whose it is now, and found again when it became another quest's (report 20261204-085514: a
		-- click on quest 1361 selected 5763, "miss"). Out of combat alone - the button is disarmed as a fight starts.
		if not InCombatLockdown() and Plain(Call(armed.target.GetQuestID, armed.target), "number") ~= armed.quest then
			local target = ListButton(armed.quest)
			button:SetAttribute("clickbutton", target)
			if target then armed.target = target else press.noTarget = true end
			Note({ event = "button found again", quest = armed.quest, found = target ~= nil })
		end
	end))
	button:HookScript("PostClick", Guard(function(_, _, down)
		if not press or not Acting(down) then return end
		C_Timer.After(0, Guard(Result))
	end))
	button:SetScript("OnUpdate", Guard(function()
		local a = armed
		if not a or InCombatLockdown() then return end
		if not a.pin:IsVisible() or not a.pin:IsMouseOver() then Disarm() end
	end))
	-- (PLAYER_REGEN_DISABLED, heard only while the button lies on a pin: it comes before the lockdown, so the button can still go)
	button:SetScript("OnEvent", Guard(function() Disarm() end))
	return button
end

-- The pointer is on a quest pin of ours and no ring of Blizzard's lies under it (NavigationMap.lua PassUpdate, on
-- enter and every look after): true when the click is handed to Blizzard's list button for data's quest.
function QC.Hover(pin, data)
	local quest = type(data) == "table" and data.logQuest
	if not quest or misses >= MISSES or InCombatLockdown() then
		if armed and armed.pin == pin then Disarm() end
		return false
	end
	if restPin ~= pin then restPin, restSince = pin, GetTime() end
	if opened and opened.quest ~= quest then CloseOpened() end
	local target = ListButton(quest)
	if not target then
		if armed and armed.pin == pin then Disarm() end
		-- the list shows no button for it: its zone heading is folded - opened once the pointer has rested here
		if not opened and GetTime() - restSince >= INTENT and List() then
			local index, info = Heading(quest)
			if index and info.isCollapsed and type(ExpandQuestHeader) == "function" then
				opened = { title = info.title, quest = quest }
				ExpandQuestHeader(index)
				Note({ event = "heading opened", quest = quest, heading = info.title })
				-- the list draws its buttons on a later frame: looked at again at once, twice, while the pointer rests here
				local function Again() if restPin == pin and pin:IsVisible() and not InCombatLockdown() then QC.Hover(pin, data) end end
				C_Timer.After(0, Guard(Again))
				C_Timer.After(0.05, Guard(Again))
			end
		end
		return false
	end
	local left, bottom, width, height = Box(pin)
	if not left then return false end
	local a = armed
	if a and a.pin == pin and a.target == target and a.left == left and a.bottom == bottom and a.width == width and a.height == height then return true end
	local b = Button()
	b:SetAttribute("clickbutton", target)
	b:ClearAllPoints()
	b:SetSize(width, height)
	b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
	b:RegisterEvent("PLAYER_REGEN_DISABLED")
	b:Show()
	if not (a and a.pin == pin and a.quest == quest) then Note({ event = "armed", quest = quest, right = QC.rightPasses }) end
	armed = { pin = pin, data = data, quest = quest, target = target, left = left, bottom = bottom, width = width, height = height }
	return true
end

-- The pointer left the pin.
function QC.Leave(pin)
	if restPin == pin then restPin, restSince = nil, nil end
	if armed and armed.pin == pin then Disarm() end
	CloseOpened()
end

-- For the harness and the self-test
function QC.StateForTest()
	return { button = button, armed = armed, opened = opened, misses = misses, result = Result }
end
function QC.ResetForTest() misses, press, opened, restPin, restSince = 0, nil, nil, nil, nil Disarm() armed = nil end
