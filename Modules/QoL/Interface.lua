-- Quality of life > Interface (wave 1, docs/mockups/wave1.html, page "QoL > Interface"): less clutter on screen and
-- fewer prompts. Blizzard's own frames keep working; we only stop them hearing an event, or answer a dialog the way
-- its own handler would.
--   Hide:    red error text (UIErrorsFrame stops hearing UI_ERROR_MESSAGE, as Blizzard's own /script errors toggle does;
--            yellow quest progress is UI_INFO_MESSAGE and stays) - always, only in combat or only out of combat
--            (hideErrors: "always" | "combat" | "outside" | "show"; the old true / false read as "always" / "show"; its
--            place and size, and since 0.99.116 which frame hears the event: Modules/QoL/ErrorText.lua), tutorials
--            (CVar showTutorials, the player's value
--            backed up: Modules/QoL/CVarBackup.lua), the "Screen captured" text (ActionStatus stops hearing
--            SCREENSHOT_SUCCEEDED), event toasts (EventToastManagerFrame stops hearing DISPLAY_EVENT_TOASTS: level up,
--            new spell, zone discovery banners), zone text (Show / No sub-zone / Hide: ZoneTextFrame stops hearing the
--            zone events, or the sub-zone line hides itself as it shows).
--   Skip:    cinematics and movies seen before on this account (CINEMATIC_START: cancelled through Blizzard's own
--            CinematicFrame_CancelCinematic when it can be; PLAY_MOVIE: MovieFrame's own FinishMovie). A cinematic has no
--            id in its event, so it is known by where it starts (map and a 5 % square of it).
--   Prompts: Type DELETE for me - Blizzard's DELETE_GOOD_ITEM dialog (rare and better items) gets the word typed into
--            its box one frame after it shows, out of combat; the player presses Yes (0.99.13, measured clean in game:
--            FillDelete). 0.80.0-0.99.12 only hung a note of ours under it (the word, the item as a link) - still so in
--            combat.
--            Replace enchants went in 0.99.88: the game blocks C_Item.ReplaceEnchant for addon code ("An action was
--            blocked because of taint from SpookieUI - ReplaceEnchant()", four armor kits in a row, the user's reports
--            2026-11-11), so the dialog was never answered while our note under it said it was. Only the player's own
--            click on Yes replaces an enchant.
--   Loot:    Faster auto loot - with the game's Auto Loot on (CVar autoLootDefault), every slot is taken at LOOT_READY
--            at once instead of one by one. Without it the row says so and offers to turn it on.
local _, ns = ...

local MODULE_ID = "interface"
local CV = ns.CVarBackup
local Guard = ns.Guard("interface")
local interactTipHooked = false
local issecret = issecretvalue or function() return false end
local db

-- Records, not settings: a Reset or the setup never forgets what was seen.
if ns.RECORDS then ns.RECORDS.seenCinematics, ns.RECORDS.seenMovies = true, true end

-- 0.89.3: no module switch any more; each row is its own (the split at the end of this file).
local function On(key) return db and db[key] and true or false end

--------------------------------------------------------------------------------
-- Hide
--------------------------------------------------------------------------------

-- Blizzard frames we made deaf: frame -> event -> true (only these are given their event back).
local muted = {}
local function Mute(frame, event, mute)
	if type(frame) ~= "table" or not frame.UnregisterEvent then return end
	muted[frame] = muted[frame] or {}
	if mute and not muted[frame][event] then
		if frame:IsEventRegistered(event) then
			frame:UnregisterEvent(event)
			muted[frame][event] = true
		end
	elseif not mute and muted[frame][event] then
		frame:RegisterEvent(event)
		muted[frame][event] = nil
	end
end

local ZONE_EVENTS = { "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }
local subZoneHooked = false
local function ZoneMode() return db and db.zoneText or "show" end

-- The red error text's choice; a saved true / false from before 0.77.1 means "always" / "show".
local function ErrorMode()
	local mode = db and db.hideErrors
	if mode == true then return "always" end
	if mode == "always" or mode == "combat" or mode == "outside" then return mode end
	return "show"
end

local function ErrorsHidden()
	local mode = ErrorMode()
	if mode == "always" then return true end
	if mode == "show" then return false end
	local fighting = (InCombatLockdown() or UnitAffectingCombat("player")) and true or false
	if issecret(fighting) then fighting = InCombatLockdown() and true or false end
	if mode == "combat" then return fighting end
	return not fighting
end

-- The red error text hidden now or not. Modules/QoL/ErrorText.lua decides which frame hears UI_ERROR_MESSAGE (0.99.116:
-- Blizzard's UIErrorsFrame, or its own frame while a place or size of ours is set), so it is the one place that mutes it.
local function HideErrors(on)
	if ns.ErrorText then ns.ErrorText.SetHidden(on) else Mute(rawget(_G, "UIErrorsFrame"), "UI_ERROR_MESSAGE", on) end
end

local function ApplyHide()
	HideErrors(ErrorsHidden())
	Mute(rawget(_G, "ActionStatus"), "SCREENSHOT_SUCCEEDED", On("hideScreenshot"))
	Mute(rawget(_G, "EventToastManagerFrame"), "DISPLAY_EVENT_TOASTS", On("hideToasts"))
	local zoneFrame = rawget(_G, "ZoneTextFrame")
	for _, event in ipairs(ZONE_EVENTS) do Mute(zoneFrame, event, ZoneMode() == "hide") end
	local sub = rawget(_G, "SubZoneTextFrame")
	-- Hooked only once a mode hides it (options audit 2026-10-18: it was hooked at every login); stays until /reload.
	if sub and sub.HookScript and not subZoneHooked and ZoneMode() ~= "show" then
		subZoneHooked = true
		sub:HookScript("OnShow", function(self) if ZoneMode() ~= "show" then self:Hide() end end)
	end
	if sub and ZoneMode() ~= "show" and sub:IsShown() then sub:Hide() end
	-- Tutorials: a game setting, the player's value kept.
	local wanted = {}
	if On("hideTutorials") then wanted.showTutorials = "0" end
	CV.Reconcile(MODULE_ID, wanted)
	-- Blizzard's Interact Key tip ("Assign an Interact Key binding under Control options") ignores showTutorials: it
	-- shows on every character with the Interact Key on until it has counted 2 interactions
	-- (Blizzard_Tutorials_Frame_Tutorials.lua CanShowInteractTutorial). The user, 2026-11-30: "..."; 0.99.295: the profiles all had Hide tutorials off, so it counts as seen for everyone).
	-- Blizzard itself only ever raises the count.
	do
		local get = (C_CVar and C_CVar.GetCVar) or GetCVar
		local set = (C_CVar and C_CVar.SetCVar) or SetCVar
		local ok, seen = pcall(get, "softTargetInteractionTutorialTotalInteractions")
		if ok and not issecret(seen) and tonumber(seen) and tonumber(seen) < 2 then
			pcall(set, "softTargetInteractionTutorialTotalInteractions", "2")
			if HelpTip and HelpTip.HideAllSystem then pcall(HelpTip.HideAllSystem, HelpTip, "TutorialSoftTargetInteraction") end
		end
	end
	-- 0.99.296, facts from the user's /run (2026-11-30 08:41): the count was 2 and the tip still came - Forever's client
	-- shows a second tip, INTERACT_KEY_TUTORIAL_NO_INTERACT_KEY_ASSIGNED (no key bound), from code not in our copy of
	-- the source. Whatever starts it: an Interact Key tip that shows is closed at once.
	if not interactTipHooked and HelpTip and HelpTip.Show and ns.SetupChoice and ns.SetupChoice() ~= "off" then
		interactTipHooked = true
		local noKey = type(INTERACT_KEY_TUTORIAL_NO_INTERACT_KEY_ASSIGNED) == "string" and INTERACT_KEY_TUTORIAL_NO_INTERACT_KEY_ASSIGNED:sub(1, 24) or nil
		local withKey = type(INTERACT_KEY_TUTORIAL) == "string" and INTERACT_KEY_TUTORIAL:sub(1, 24) or nil
		hooksecurefunc(HelpTip, "Show", Guard(function(_, parent, info)
			if type(info) ~= "table" then return end
			local text = info.text
			local ours = info.system == "TutorialSoftTargetInteraction"
			if not ours and type(text) == "string" and not issecret(text) then
				ours = (noKey and text:sub(1, 24) == noKey) or (withKey and text:sub(1, 24) == withKey) or false
			end
			if ours then
				pcall(HelpTip.Hide, HelpTip, parent, text) -- in the same frame it showed: never drawn (0.99.296 waited a frame, so it could show for a moment)
			end
		end))
	end
end

-- Tutorials turned on again in Blizzard's settings since we hid them: the player's choice stays, the row is unticked.
CV.Watch(MODULE_ID, Guard(function()
	if not (db and db.hideTutorials) then return end
	db.hideTutorials = false
	ns.Print("Interface: Hide tutorials unticked - you changed it in the game's settings, your value stays.")
	if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
end))

--------------------------------------------------------------------------------
-- Skip cinematics and movies seen before
--------------------------------------------------------------------------------

local function CinematicKey()
	local mapID = C_Map.GetBestMapForUnit("player")
	local position = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	local x, y = 0, 0
	if position then x, y = position:GetXY() end
	if issecret(x) or issecret(y) or type(x) ~= "number" or type(y) ~= "number" then x, y = 0, 0 end
	return ("%s:%d:%d"):format(tostring(mapID or 0), math.floor(x * 20), math.floor(y * 20))
end

local function OnCinematic(canBeCancelled)
	local key = CinematicKey()
	db.seenCinematics = db.seenCinematics or {}
	if db.seenCinematics[key] then
		if On("skipCinematics") and canBeCancelled ~= false and CinematicFrame_CancelCinematic then CinematicFrame_CancelCinematic() end
	else
		db.seenCinematics[key] = true
	end
end

local function OnMovie(movieID)
	if type(movieID) ~= "number" or issecret(movieID) then return end
	db.seenMovies = db.seenMovies or {}
	if not db.seenMovies[movieID] then
		db.seenMovies[movieID] = true
		return
	end
	if not On("skipMovies") then return end
	-- After MovieFrame's own handler has started it.
	C_Timer.After(0, Guard(function()
		local frame = rawget(_G, "MovieFrame")
		if not (frame and frame:IsShown()) or InCombatLockdown() then return end
		if frame.FinishMovie then frame:FinishMovie() elseif frame.StopMovie then frame:StopMovie() frame:Hide() end
	end))
end

--------------------------------------------------------------------------------
-- Prompts
--------------------------------------------------------------------------------

local DELETE_DIALOGS = { DELETE_GOOD_ITEM = true, DELETE_GOOD_QUEST_ITEM = true }

-- Type DELETE for me (0.99.13): the word typed into Blizzard's box one frame after the dialog showed, out of combat.
-- Measured in game (SpookieProbe /probe deletefill 0.15.1, build 70532, 2026-10-23): the word stays, the game turns Yes
-- on a frame later, no new tainted global, no tainted field on the dialog, its children or its definition, no blocked
-- action - Blizzard's text check only enables Yes (a widget call, StaticPopup_StandardConfirmationTextHandler), and the
-- delete runs from the player's own click on Yes. Typed inside the show hook (0.15.0) the word did not stay. In combat
-- (not measured) the note below names the word instead. Yes is never pressed for the player.
local function FillDelete(which)
	local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(which)
	local box = dialog and dialog.GetEditBox and dialog:GetEditBox()
	if not box or InCombatLockdown() then return false end
	local word = rawget(_G, "DELETE_ITEM_CONFIRM_STRING") or DELETE_ITEM_CONFIRM_STRING
	if type(word) ~= "string" then return false end
	local ok, text = pcall(box.GetText, box)
	if not ok or (text ~= "" and text ~= nil) then return false end -- the player started typing: theirs
	-- taint: allowed - measured clean in game (above); the rulebook's StaticPopup rule names this exception
	return pcall(box.SetText, box, word)
end

-- The line under a DELETE_GOOD_ITEM dialog where the word is not typed for the player (in combat): one line, as wide as
-- its text - an "In combat" chip in the attention colour (DESIGN.md status chips) and "type DELETE yourself", the word
-- in full text colour (the user, 2026-10-23: "...").
-- Goes with its dialog (closed, or the same popup frame reused for another dialog). Returns the line (nil: no dialog).
local combatLine
local function CombatLine()
	if combatLine then return combatLine end
	local Style = ns.Style
	local line = CreateFrame("Frame", nil, UIParent) -- own frame
	line:SetFrameStrata("DIALOG")
	line:SetHeight(22)
	Style.Solid(line, "BACKGROUND", "rail"):SetAllPoints()
	Style.Border(line, "line")
	line.chip = CreateFrame("Frame", nil, line)
	line.chip:SetPoint("LEFT", 4, 0)
	line.chip:SetHeight(14)
	local tint = line.chip:CreateTexture(nil, "BACKGROUND")
	tint:SetAllPoints()
	local r, g, b = Style.Color("attention")
	tint:SetColorTexture(r, g, b, 0.18)
	line.chip.text = Style.Text(line.chip, 11, "attention")
	line.chip.text:SetPoint("CENTER")
	line.chip.text:SetText("In combat")
	line.text = Style.Text(line, 12, "muted")
	line.text:SetPoint("LEFT", line.chip, "RIGHT", 8, 0)
	line.title = line.text -- docs/harness: the line naming the word
	line:SetScript("OnUpdate", function(self)
		local dialog = self.dialog
		if not (dialog and dialog:IsShown()) or (type(dialog.which) == "string" and dialog.which ~= self.which) then self:Hide() end
	end)
	line:SetScript("OnHide", function(self) self.dialog = nil end)
	line:Hide()
	combatLine = line
	return line
end

local function ShowDeleteHint(which, nameText, data)
	local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible(which, data)
	if not dialog then return nil end
	local word = rawget(_G, "DELETE_ITEM_CONFIRM_STRING") or DELETE_ITEM_CONFIRM_STRING
	if type(word) ~= "string" then word = "DELETE" end
	local line = CombatLine()
	local Style = ns.Style
	local tr, tg, tb = Style.Color("text")
	line.text:SetText(("type |cff%02x%02x%02x%s|r yourself"):format(tr * 255, tg * 255, tb * 255, word))
	line.chip:SetWidth(math.ceil(line.chip.text:GetStringWidth() or 50) + 8)
	line:SetWidth(4 + line.chip:GetWidth() + 8 + math.ceil(line.text:GetStringWidth() or 110) + 10)
	line.dialog, line.which = dialog, which
	line:ClearAllPoints()
	line:SetPoint("TOP", dialog, "BOTTOM", 0, -4)
	line:Show()
	return line
end
ns.InterfaceDeleteHint = ShowDeleteHint -- SpookieUI_Tests Tests/Wave1B.lua
ns.InterfaceCombatLine = function() return combatLine end -- the delete dialog's line in combat

local popupHooked = false
local function HookPopups()
	if popupHooked or not StaticPopup_Show then return end
	popupHooked = true
	hooksecurefunc("StaticPopup_Show", Guard(function(which, nameText, _, data)
		if not db or type(which) ~= "string" then return end
		if DELETE_DIALOGS[which] and db.deleteFill then
			-- the word one frame later (FillDelete); in combat, or where it cannot be typed, the note names it
			if InCombatLockdown() then ShowDeleteHint(which, nameText, data) return end
			C_Timer.After(0, Guard(function()
				if not (db and db.deleteFill) then return end
				if not FillDelete(which) then ShowDeleteHint(which, nameText, data) end
			end))
		end
	end))
	-- The hook stays until /reload: the Modules overview says so once the row that needs it is off.
	ns.Features.Hooked({ "deleteNote" }, function() return On("deleteFill") end)
end

--------------------------------------------------------------------------------
-- Loot
--------------------------------------------------------------------------------

local function AutoLootOn() return CV.Read("autoLootDefault") == "1" end

local function OnLootReady(autoLoot)
	if not On("fastLoot") then return end
	if issecret(autoLoot) then return end
	-- autoLoot: the game's own decision (the setting with the modifier applied); older payloads lack it.
	if autoLoot == nil then autoLoot = AutoLootOn() ~= (IsModifiedClick and IsModifiedClick("AUTOLOOTTOGGLE") or false) end
	if not autoLoot then return end
	for slot = GetNumLootItems(), 1, -1 do LootSlot(slot) end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "CINEMATIC_START" then OnCinematic(...)
	elseif event == "PLAY_MOVIE" then OnMovie(...)
	elseif event == "LOOT_READY" then OnLootReady(...)
	elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
		-- UIErrorsFrame is not protected (nor is ours): its event can be given back or taken in combat.
		local fighting = event == "PLAYER_REGEN_DISABLED"
		local mode = ErrorMode()
		HideErrors(mode == "always" or (mode == "combat" and fighting) or (mode == "outside" and not fighting))
	elseif event == "CVAR_UPDATE" then
		-- Only the CVars this page shows (another addon setting CVars in a loop no longer re-runs the reconcile):
		-- showTutorials (Hide tutorials) and autoLootDefault (Faster auto loot's note).
		local name = ...
		if type(name) ~= "string" or issecret(name) then return end
		name = name:lower()
		if name ~= "showtutorials" and name ~= "autolootdefault" then return end
		if name == "showtutorials" then ApplyHide() end -- the tutorials reconcile: a value the player changed is heard (CV.Watch above)
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
	end
end))

-- The Social button (report 20261017-035057: "..."): Blizzard hangs QuickJoinToastButton in ChatAlertFrame, 27 above the top of the chat's button
-- column (Blizzard_ChatFrame/Mainline/FloatingChatFrameAlertFrame.xml), which leaves it over the chat tabs. "above":
-- ChatAlertFrame 2 over ChatFrameChannelButton (the megaphone), so the button sits on the column; the Battle.net toasts
-- it also holds follow. Neither is a protected frame. Touched only once moved, to put Blizzard's own point back (read
-- before the first move; ChatAlertFrameMixin:OnLoad's BOTTOMLEFT 0, 27 if it could not be read).
-- 2026-10-21 (the user: the Social button belongs where the channels button is, the other two further down): the
-- Social button takes the top of the column and the channels button (and the copy button hanging under it) moves down
-- by its height. Blizzard stacks the button on top of its 10-high container (AlertFrameAutoAnchoredMixin: BOTTOM on
-- the container's TOP), so the container sits 10 - GAP under the channels button's top, and the 2026-10-17 place left
-- the button floating that much higher. ChatFrameChannelButton is placed only by its XML (TOP of the column), never
-- from Blizzard's Lua, so the move holds; both are put back from their own points when the choice goes back.
-- 2026-11-05 (launch screenshot, the user: "..."): the button sat
-- about its own height too high, half over the chat tabs, and its lower half drew under the chat's dark column
-- (QuickJoinToastButton is LOW strata, level 4, on UIParent: Blizzard_QuickJoin/QuickJoinToast.xml). So the place is
-- measured one frame after it is set - the button's bottom brought to SOCIAL_GAP over the channels button, whatever
-- the container adds - and the button is lifted to the channels button's strata and level. The column's own strata was
-- not enough (0.99.38 screenshot: still dimmed): the channels and menu buttons are MEDIUM in their XML
-- (FloatingChatFrameVoiceChat.xml, FloatingChatFrame.xml), over the chat's dark background; the column is not.
local SOCIAL_GAP, ALERT_HEIGHT = 2, 10
local socialMoved, socialHome, channelsHome = false, nil, nil -- Blizzard's own points, read before the first move
local socialLevel -- the button's own strata and level, read before the first lift
local socialTries = 0

local function Edge(frame, method)
	local value = ns.Plain(ns.Call(frame[method], frame), "number")
	local scale = ns.Plain(ns.Call(frame.GetEffectiveScale, frame), "number")
	if value and scale then return value * scale end
end

-- Brings the button's bottom to SOCIAL_GAP over the channels button and lifts it over the column. Retried a few frames
-- while the frames have no position yet (login).
local function AlignSocial()
	if not socialMoved then return end
	local alert, channels, column, quick = rawget(_G, "ChatAlertFrame"), rawget(_G, "ChatFrameChannelButton"), rawget(_G, "ChatFrame1ButtonFrame"), rawget(_G, "QuickJoinToastButton")
	if type(alert) ~= "table" or type(channels) ~= "table" or type(column) ~= "table" or type(quick) ~= "table" then return end
	local strata = ns.Plain(ns.Call(channels.GetFrameStrata, channels), "string")
	local level = ns.Plain(ns.Call(channels.GetFrameLevel, channels), "number")
	if strata and level then
		if not socialLevel then socialLevel = { quick:GetFrameStrata(), quick:GetFrameLevel() } end
		quick:SetFrameStrata(strata)
		quick:SetFrameLevel(level)
	end
	local top, bottom, scale = Edge(channels, "GetTop"), Edge(quick, "GetBottom"), ns.Plain(ns.Call(alert.GetEffectiveScale, alert), "number")
	if not (top and bottom and scale and scale > 0) then
		socialTries = socialTries + 1
		if socialTries <= 10 then C_Timer.After(0.1, Guard(AlignSocial)) end
		return
	end
	local off = (top - bottom) / scale + SOCIAL_GAP -- negative: the button is too high
	if math.abs(off) < 0.5 then return end
	local ok, point, rel, relPoint, x, y = pcall(alert.GetPoint, alert, 1)
	if not (ok and ns.Plain(y, "number") and ns.Plain(x, "number")) then return end
	alert:ClearAllPoints()
	alert:SetPoint(point, rel, relPoint, x, y + off)
end
local function SavedPoint(frame)
	local ok, point, rel, relPoint, x, y = pcall(frame.GetPoint, frame, 1)
	if ok and ns.Plain(point, "string") and ns.IsPlain(rel) and ns.Plain(x, "number") and ns.Plain(y, "number") then return { point, rel, relPoint, x, y } end
end
local function PlaceSocial()
	local alert, channels, column = rawget(_G, "ChatAlertFrame"), rawget(_G, "ChatFrameChannelButton"), rawget(_G, "ChatFrame1ButtonFrame")
	if type(alert) ~= "table" or type(channels) ~= "table" or type(column) ~= "table" then return end
	local want = db.socialButton == "above"
	if not want and not socialMoved then return end
	if want and not socialMoved then
		socialHome, channelsHome = SavedPoint(alert), SavedPoint(channels)
	end
	-- (no UpdateAnchors of ours: the toasts and the button are chained from the container, they follow it)
	alert:ClearAllPoints()
	channels:ClearAllPoints()
	if want then
		local quick = rawget(_G, "QuickJoinToastButton")
		local height = type(quick) == "table" and ns.Plain(ns.Call(quick.GetHeight, quick), "number") or 32
		channels:SetPoint("TOP", column, "TOP", 0, -(height + SOCIAL_GAP))
		alert:SetPoint("BOTTOMLEFT", channels, "TOPLEFT", -1, SOCIAL_GAP - ALERT_HEIGHT)
		socialTries = 0
		C_Timer.After(0, Guard(AlignSocial))
	else
		local quick = rawget(_G, "QuickJoinToastButton")
		if socialLevel and type(quick) == "table" then
			quick:SetFrameStrata(socialLevel[1])
			quick:SetFrameLevel(socialLevel[2])
			socialLevel = nil
		end
		if channelsHome then channels:SetPoint(channelsHome[1], channelsHome[2], channelsHome[3], channelsHome[4], channelsHome[5])
		else channels:SetPoint("TOP", column, "TOP", 0, 0) end -- FloatingChatFrameVoiceChat.xml's place
		if socialHome then alert:SetPoint(socialHome[1], socialHome[2], socialHome[3], socialHome[4], socialHome[5])
		else alert:SetPoint("BOTTOMLEFT", column, "TOPLEFT", 0, 27) end -- ChatAlertFrameMixin:OnLoad's place
	end
	socialMoved = want
end

local function Refresh(settings)
	db = settings
	Guard(PlaceSocial)()
	-- Before 0.77.1 the red error text was a tick box: true / false become "always" / "show".
	if db.hideErrors == true then db.hideErrors = "always" elseif db.hideErrors == false then db.hideErrors = "show" end
	events:UnregisterAllEvents()
	ApplyHide()
	if ns.PlayerNames then ns.PlayerNames.Refresh(db) end -- Names: Modules/QoL/PlayerNames.lua
	if ns.ChatTarget then Guard(ns.ChatTarget.Refresh)(db) end -- Chat > Target in name menus: Modules/QoL/ChatTarget.lua
	if ns.LootRolls then Guard(ns.LootRolls.Refresh)(db) end -- Loot > Choices on loot rolls: Modules/QoL/LootRolls.lua
	if ns.BNetToast then Guard(ns.BNetToast.Refresh)() end -- Chat > Battle.net toast: Modules/QoL/BNetToast.lua
	if ns.ErrorText then Guard(ns.ErrorText.Refresh)() end -- Hide > Error text place: Modules/QoL/ErrorText.lua
	-- Each row's events only while it is on (0.89.3: the module switch is gone). Both skips keep the seen lists: a
	-- cinematic seen while only movies are skipped is still known when its own skip comes on.
	if On("deleteFill") then HookPopups() end
	local wanted = {}
	if On("skipCinematics") or On("skipMovies") then wanted.CINEMATIC_START, wanted.PLAY_MOVIE = true, true end
	if On("fastLoot") then wanted.LOOT_READY = true end
	if On("hideTutorials") or On("fastLoot") then wanted.CVAR_UPDATE = true end -- the tutorials' reconcile, Auto Loot's note
	for _, event in ipairs({ "CINEMATIC_START", "PLAY_MOVIE", "LOOT_READY", "CVAR_UPDATE" }) do
		if wanted[event] and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	local mode = ErrorMode()
	if mode == "combat" or mode == "outside" then
		events:RegisterEvent("PLAYER_REGEN_DISABLED")
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
	end
end

-- Every row off: a fresh install's (Off) rows, and what the rows became where the module switch was off (0.89.3).
local GATED = { hideErrors = "show", hideTutorials = false, hideScreenshot = false, hideToasts = false, zoneText = "show",
	skipCinematics = false, skipMovies = false, deleteFill = false, fastLoot = false, socialButton = "blizzard" }

-- Off: the game unchanged, whole names too (GATED itself stays as it was: the 0.89.3 history copies it)
local NEUTRAL = ns.Copy(GATED)
NEUTRAL.playerNames = "full"
NEUTRAL.chatTarget = false -- 0.99.346 (Modules/QoL/ChatTarget.lua): a new row, not in the 0.89.3 history
NEUTRAL.rollChoices = false -- 0.99.369 (Modules/QoL/LootRolls.lua): a new row, not in the 0.89.3 history

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Interface",
	-- Spookie's setup: everything on; a fresh install: the game unchanged.
	defaults = {
		hideErrors = "always", hideTutorials = true, hideScreenshot = true, hideToasts = true, zoneText = "show",
		skipCinematics = true, skipMovies = true,
		deleteFill = true,
		fastLoot = true,
		rollChoices = true, -- 0.99.369: who chose what on a loot roll (Modules/QoL/LootRolls.lua)
		playerNames = "first", -- players by their first name (Modules/QoL/PlayerNames.lua); "full" up to 0.99.279 and in Off
		chatTarget = true, -- 0.99.346: Target in the right-click menu on a name in the chat (Modules/QoL/ChatTarget.lua)
		socialButton = "above", -- the Social button over the chat channels button (PlaceSocial); "blizzard": its own place
		bnToastPoint = false, -- 0.99.59: the Battle.net toast's place (Modules/QoL/BNetToast.lua); false = Blizzard's, in every setup
		errorsPoint = false, -- 0.99.109: the red error text's place (Modules/QoL/ErrorText.lua); false = Blizzard's, in every setup
		-- 0.99.112: the error text's and the Battle.net toast's size in percent (SetScale); 100 = Blizzard's, in every setup
		errorsScale = 100, bnToastScale = 100,
		seenCinematics = {}, seenMovies = {},
	},
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { socialButton = "blizzard" },
	neutral = NEUTRAL,
	-- 0.99.459 (the user, 2026-12-09: new features come on): on under Quality of life too; both rows are newer than
	-- its frozen preset, which gave them Off's value
	qolDefaults = { rollChoices = true, chatTarget = true },
	OnEnable = Refresh,
	Refresh = Refresh,
})
-- 0.99.459: a saved off of the two goes (they shipped off under Quality of life): the setup's default applies
ns.Migrations.NowOn("0.99.459", MODULE_ID, { rollChoices = false, chatTarget = false })

-- 0.89.3 (plan 2026-10-12 Task 23): the module's switch retires; each row is its own switch. A row that did nothing
-- while the switch was off goes off. Before, a fresh install (Off) had every row on under the switch that was off.
local OLD_ROWS = { hideErrors = "always", hideTutorials = true, hideScreenshot = true, hideToasts = true, zoneText = "show",
	skipCinematics = true, skipMovies = true, deleteFill = true, replaceEnchant = true, fastLoot = true }
-- Quality of life's (the 0.89.2 preset over Off's): red errors in combat only, tutorials and toasts left to the game.
local OLD_QOL = { hideErrors = "combat", hideTutorials = false, hideScreenshot = true, hideToasts = false, zoneText = "show",
	skipCinematics = true, skipMovies = true, deleteFill = true, replaceEnchant = true, fastLoot = true }
-- The rows as the split shipped: Replace enchants was one of them (gone in 0.99.88, the record below).
-- 0.99.280 (the user, 2026-11-29): One name on in Spookie's and Quality of life's setups for new installs; a stored
-- profile written before keeps whole names (players who update choose on the New feature card).
ns.Migrations.DefaultChanged("0.99.280", "spookie", MODULE_ID, "playerNames", "full")
local OLD_GATED = ns.Copy(GATED)
OLD_GATED.replaceEnchant = false
ns.Migrations.Split({ id = "interfaceRowsSplit", ver = "0.89.3", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = OLD_GATED, oldDefaults = { spookie = OLD_ROWS, neutral = OLD_ROWS, qol = OLD_QOL } })
-- 0.99.88: Replace enchants is gone (the header says why); a saved replaceEnchant, in the live settings, a profile, a
-- package or the shipped preset, is dropped. The 0.89.3 record above keeps the key (history is frozen): what it
-- writes for an old difference this record takes away again.
ns.Migrations.Split({ id = "replaceEnchantRetired", ver = "0.99.88", module = MODULE_ID, reset = { "replaceEnchant" } })

--------------------------------------------------------------------------------
-- The preview (Chat and screen > Screen; menu v3, plan 2026-10-19 Task 12; 0.97.9: drawn with Test mode off too, the
-- user 2026-10-21). The texts this page hides are Blizzard's own frames (UIErrorsFrame, ZoneTextFrame, ActionStatus,
-- EventToastManagerFrame): nothing of theirs is shown or fed from addon code (rulebook). The strip draws each on a frame
-- of ours, in the font object Blizzard's own uses (Blizzard_Fonts_Shared): a red "Not enough mana" (ErrorFont, 16),
-- the zone and sub-zone names (ZoneTextFont 32, SubZoneTextFont 26), "Screen captured" (GameFontNormalLarge, 16) and
-- the level-up banner (SystemFont_Shadow_Large 16 over GameFont_Gigantic 32; the big ones drawn at 0.6 so they fit a
-- cell and its smallest line still draws at 9.6). What its row hides now sits at 0.3 with "Hidden"; red errors hidden in
-- combat only say so. Redrawn in place as the rows change. Test mode plays them as the game does: each text that shows
-- fades in, holds and fades out (Blizzard's own fades: 0.2 in, 0.6 out), one after another, again every few seconds;
-- with Reduce motion they stay still. The FPS counter is its own test (Framerate.lua).
--------------------------------------------------------------------------------

local SCREEN_TEXTS = {
	{ key = "error", caption = "Red error text", font = "ErrorFont", text = "Not enough mana", color = { 1, 0.1, 0.1 } },
	{ key = "zone", caption = "Zone text", font = "ZoneTextFont", text = "Elwynn Forest", color = { 1, 0.82, 0 }, scale = 0.6,
		sub = { font = "SubZoneTextFont", text = "Goldshire" } },
	{ key = "screenshot", caption = "Screenshot text", font = "GameFontNormalLarge", text = "Screen captured", color = { 1, 0.82, 0 } },
	{ key = "toast", caption = "Event toasts", font = "GameFont_Gigantic", text = "Level 42", color = { 1, 0.82, 0 }, scale = 0.6,
		sub = { font = "SystemFont_Shadow_Large", text = "You've Reached", above = true } },
}
local CELL = 165
local screenHolders = setmetatable({}, { __mode = "k" }) -- every frame the strip's scene was built on
local screenTesting = false
-- Test mode's play: in, hold and out (Blizzard's fades), one text after another, a new round every PLAY_EVERY.
local PLAY_IN, PLAY_HOLD, PLAY_OUT, PLAY_STEP, PLAY_EVERY = 0.2, 1.6, 0.6, 0.45, 5
local playTicker

local function FontText(parent, fontName)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	local object = _G[fontName]
	if type(object) == "table" then pcall(fs.SetFontObject, fs, object) else ns.Style.SetFont(fs, ns.Style.GAME_FONT, 14, "") end
	fs:SetWordWrap(false)
	return fs
end

local function BuildScreen(frame)
	screenHolders[frame] = true
	frame.cells = {}
	for index, spec in ipairs(SCREEN_TEXTS) do
		local cell = CreateFrame("Frame", nil, frame)
		cell:SetSize(CELL, 120)
		cell:SetPoint("TOPLEFT", 9 + (index - 1) * CELL, 0)
		local art = CreateFrame("Frame", nil, cell)
		art:SetSize(CELL / (spec.scale or 1), 70 / (spec.scale or 1))
		art:SetScale(spec.scale or 1)
		art:SetPoint("TOP", cell, "TOP", 0, -6 / (spec.scale or 1))
		cell.text = FontText(art, spec.font)
		cell.text:SetPoint("CENTER", art, "CENTER", 0, spec.sub and (spec.sub.above and -10 or 10) or 0)
		cell.text:SetText(spec.text)
		cell.text:SetTextColor(spec.color[1], spec.color[2], spec.color[3])
		if spec.sub then
			cell.sub = FontText(art, spec.sub.font)
			if spec.sub.above then cell.sub:SetPoint("BOTTOM", cell.text, "TOP", 0, 4) else cell.sub:SetPoint("TOP", cell.text, "BOTTOM", 0, -4) end
			cell.sub:SetText(spec.sub.text)
		end
		cell.art = art
		art.fitKeep = true -- the preview's fit measures it also while Test mode's play has it faded out (UI/Panel.lua)
		cell.play = 1 -- Test mode's fade (1 at rest)
		cell.caption = ns.Style.Text(cell, 11, "muted")
		cell.caption:SetPoint("BOTTOM", cell, "BOTTOM", 0, 8)
		cell.caption:SetText(spec.caption)
		cell.hidden = ns.Style.Text(cell, 11, "faint")
		cell.hidden:SetPoint("BOTTOM", cell.caption, "TOP", 0, 2)
		frame.cells[index] = cell
	end
end

-- Hidden by its row now: "all" (the whole text), "sub" (the sub-zone line only), "combat" (in combat only), nil.
local function HiddenBy(key, settings)
	if key == "error" then
		local mode = settings.hideErrors == true and "always" or settings.hideErrors
		if mode == "always" or mode == "outside" then return "all" end
		if mode == "combat" then return "combat" end
	elseif key == "zone" then
		if settings.zoneText == "hide" then return "all" end
		if settings.zoneText == "nosub" then return "sub" end
	elseif key == "screenshot" then
		if settings.hideScreenshot then return "all" end
	elseif key == "toast" then
		if settings.hideToasts then return "all" end
	end
end

local function DrawScreen(frame)
	if not frame.cells then return end
	local settings = db or ns.GetDB(MODULE_ID) or {}
	for index, spec in ipairs(SCREEN_TEXTS) do
		local cell, hidden = frame.cells[index], HiddenBy(spec.key, settings)
		cell.art:SetAlpha(hidden == "all" and 0.3 or (cell.play or 1))
		if cell.sub then cell.sub:SetAlpha(hidden == "sub" and 0.3 or 1) end
		cell.hidden:SetText(hidden == "combat" and "Hidden in combat" or hidden == "sub" and "Sub-zone hidden" or "Hidden")
		cell.hidden:SetShown(hidden ~= nil)
		cell.state = hidden
	end
end

-- One round of Test mode's play on every visible strip: each text that shows fades in, holds and fades out, the next
-- PLAY_STEP later, and stays gone until the next round; a hidden one (0.3) stays as it is.
local function PlayRound()
	local Motion = ns.Motion
	if not Motion or Motion.reduced then return end
	for frame in pairs(screenHolders) do
		if frame:IsVisible() and frame.cells then
			local settings = db or ns.GetDB(MODULE_ID) or {}
			for index, spec in ipairs(SCREEN_TEXTS) do
				local cell = frame.cells[index]
				if HiddenBy(spec.key, settings) ~= "all" then
					local total = PLAY_IN + PLAY_HOLD + PLAY_OUT
					Motion.Run(cell, "play", total, (index - 1) * PLAY_STEP, function(p)
						local t = p * total
						if t < PLAY_IN then cell.play = t / PLAY_IN
						elseif t < PLAY_IN + PLAY_HOLD then cell.play = 1
						else cell.play = math.max(0, 1 - (t - PLAY_IN - PLAY_HOLD) / PLAY_OUT) end
						if HiddenBy(spec.key, db or settings) ~= "all" then cell.art:SetAlpha(cell.play) end
					end, function()
						-- between rounds the texts are gone, as the game's are once they faded
						cell.play = screenTesting and 0 or 1
						if HiddenBy(spec.key, db or settings) ~= "all" then cell.art:SetAlpha(cell.play) end
					end, function(t) return t end)
				end
			end
		end
	end
end

local function StopPlay()
	if playTicker then playTicker:Cancel() end
	playTicker = nil
	for frame in pairs(screenHolders) do
		for _, cell in ipairs(frame.cells or {}) do
			if ns.Motion then ns.Motion.Stop(cell, "play") end
			cell.play = 1
		end
		DrawScreen(frame)
	end
end

ns.modules[MODULE_ID].test = {
	Start = function()
		screenTesting = true
		StopPlay()
		PlayRound()
		playTicker = C_Timer.NewTicker(PLAY_EVERY, Guard(PlayRound))
	end,
	Stop = function()
		screenTesting = false
		StopPlay()
	end,
	Shown = function()
		if not screenTesting then return false end
		for frame in pairs(screenHolders) do if frame:IsVisible() then return true end end
		return false
	end,
}
-- Read only, for the harness: what each text of a visible strip shows, { error = nil | "all" | "combat", zone = ... }.
ns.InterfaceStandIns = function()
	for frame in pairs(screenHolders) do
		if frame:IsVisible() and frame.cells then
			local out = {}
			for index, spec in ipairs(SCREEN_TEXTS) do out[spec.key] = frame.cells[index].state or "shown" end
			return out
		end
	end
end

ns.modules[MODULE_ID].page = {
	footer = "Esc still skips anything new",
	preview = { height = 120, default = "texts",
		scenes = { texts = { Build = Guard(BuildScreen), Update = Guard(DrawScreen) } } },
	sections = {
		{ title = "Hide", rows = { { "hideErrors" }, { "Error text place" }, { "errorsScale" }, { "hideTutorials" }, { "hideScreenshot" }, { "hideToasts" }, { "zoneText" } }, options = {
			{ key = "hideErrors", label = "Red error text", type = "choice",
				tip = "Out of range, not ready, and the like: when to hide them. Yellow quest progress stays.",
				choices = { { value = "show", label = "Show" }, { value = "combat", label = "Hide in combat" },
					{ value = "outside", label = "Hide out of combat" }, { value = "always", label = "Hide always" } } },
			-- Modules/QoL/ErrorText.lua (0.99.109): the one move mode with the red error text chosen, and back to Blizzard's place
			{ label = "Error text place", type = "button", text = "Move",
				onClick = function() if ns.ErrorText then ns.ErrorText.Move() end end,
				enabledIf = function() return not InCombatLockdown() end,
				note = function() return ns.ErrorText and ns.ErrorText.PlaceNote() or "" end,
				notes = function() return ns.ErrorText and ns.ErrorText.PLACE_NOTES end,
				reset = function() if ns.ErrorText then ns.ErrorText.Reset() end end, -- the row's Reset button (UI/Panel.lua)
				tip = "Where the game's red error text shows, such as Not enough mana. The yellow quest progress stays where Blizzard has it. Move shows a sample to drag; Reset puts it back where Blizzard has it, at the top of the screen." },
			-- 0.99.112: its size (ErrorText.lua; the move mode's element dialog shows the same setting)
			{ key = "errorsScale", label = "Error text size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				tip = "How big the red error text is. It grows and shrinks from its top middle, so it stays where you put it. The yellow quest progress keeps its size." },
			{ key = "hideTutorials", label = "Tutorials", type = "check", note = "Game setting", noteColor = "faint",
				tip = "The game's tutorial pop-ups. Your own setting comes back when this is off." },
			{ key = "hideScreenshot", label = "Screenshot text", type = "check", tip = "The \"Screen captured\" line after a screenshot." },
			{ key = "hideToasts", label = "Event toasts", type = "check", tip = "Level up, new spell, zone discovery banners." },
			{ key = "zoneText", label = "Zone text", type = "choice", tip = "The zone's name in the middle of the screen when you enter it, and the sub-zone's under it.",
				choices = { { value = "show", label = "Show" }, { value = "nosub", label = "No sub-zone" }, { value = "hide", label = "Hide" } } },
		} },
		{ title = "Skip", rows = { { "skipCinematics" }, { "skipMovies" } }, options = {
			{ key = "skipCinematics", label = "Cinematics seen before", type = "check", tip = "A cinematic you saw before with a skip on ends as it starts. The first showing plays." },
			{ key = "skipMovies", label = "Movies seen before", type = "check", tip = "A movie you saw before with a skip on ends as it starts. The first showing plays." },
		} },
		{ title = "Prompts", side = true, rows = { { "deleteFill" } }, options = {
			{ key = "deleteFill", label = "Type DELETE for me", type = "check",
				tip = "Deleting a good item: the word is typed into the box for you, and you press Yes yourself. In combat a note under the dialog names the word instead." },
		} },
		{ title = "Loot", rows = { { "fastLoot" }, { "rollChoices" } }, options = {
			{ key = "fastLoot", label = "Faster auto loot", type = "check",
				tip = "Every item at once when you loot, instead of one by one. Works with the game's Auto Loot.",
				note = function() if not AutoLootOn() then return "needs the game's Auto Loot" end end, noteColor = "attention",
				with = {
					{ label = "", type = "button", text = "Turn on", shownIf = function() return not AutoLootOn() end,
						tip = "Turns on the game's Auto Loot (Options > Controls).",
						onClick = Guard(function()
							pcall((C_CVar and C_CVar.SetCVar) or SetCVar, "autoLootDefault", "1")
							if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
						end) },
				} },
			{ key = "rollChoices", label = "Choices on loot rolls", type = "check",
				search = "need greed pass roll who chose group loot count",
				tip = "A number on Need, Greed and Pass on a loot roll: how many in your group chose it. Point at a button to see who, and who has not chosen yet." },
		} },
		{ title = "Chat", rows = { { "chatTarget" }, { "socialButton" }, { "Battle.net toast" }, { "bnToastScale" } }, options = {
			{ key = "chatTarget", label = "Target in name menus", type = "check",
				search = "target right-click right click name menu chat whisper party guild channel",
				tip = "Right-click a player's name in the chat: the menu always has Target, first under the name. The game shows it only sometimes. A player too far away cannot be targeted: the row then reads Not nearby. Not in combat, like the game's own." },
			{ key = "socialButton", label = "Social button", type = "choice",
				choices = { { value = "above", label = "Over the chat buttons" }, { value = "blizzard", label = "Blizzard's place" } },
				tip = "The Social button (friends, quick join) at the top of the chat's column of buttons, with the channels button under it. Blizzard's place is higher, over the chat tabs." },
			-- Modules/QoL/BNetToast.lua: the one move mode with the toast chosen, and back to Blizzard's place
			{ label = "Battle.net toast", type = "button", text = "Move",
				onClick = function() if ns.BNetToast then ns.BNetToast.Move() end end,
				enabledIf = function() return not InCombatLockdown() end,
				note = function() return ns.BNetToast and ns.BNetToast.PlaceNote() or "" end,
				notes = function() return ns.BNetToast and ns.BNetToast.PLACE_NOTES end,
				reset = function() if ns.BNetToast then ns.BNetToast.Reset() end end, -- the row's Reset button (UI/Panel.lua)
				tip = "The box that pops up over the chat when a Battle.net friend comes online or goes offline. Move shows a sample to drag; Reset puts it back where Blizzard has it, over the chat." },
			-- 0.99.112: its size (BNetToast.lua; the move mode's element dialog shows the same setting)
			{ key = "bnToastScale", label = "Battle.net toast size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				tip = "How big the Battle.net toast is. It grows and shrinks from its bottom left corner, so it stays where it pops up." },
		} },
		{ title = "Names", rows = { { "playerNames" } }, options = {
			{ key = "playerNames", label = "One name", type = "choice",
				search = "one name names name two names first name surname last name full name short name player names",
				choices = { { value = "full", label = "Full name" }, { value = "first", label = "First name" } },
				tip = "First name: players by their first name only - on your frame, the target, the focus, the party, raid frames and nameplates. The tooltip keeps the whole name. In combat the game sometimes hides a name from addons: then the whole name shows." },
		} },
	},
}
