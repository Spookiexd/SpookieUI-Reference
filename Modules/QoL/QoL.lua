-- Quality of life: small things, each with its own switch. Nothing here replaces a Blizzard frame.
--   Chat    copy the chat window's text (the window is ChatCopy.lua); an extra sound for whispers
--   Camera  maximum zoom distance (the player's own value kept and given back: Modules/QoL/CVarBackup.lua)
--   Minimap and screen  bag bar and micro menu on mouseover, group finder eye,
--           the reagent bag opening and closing with the bags (key B; reasoning in its section below)
--   Hunter  Growl on autocast in a group instance (the prompt is GrowlPrompt.lua). Low ammunition moved to Reminders
--           (Modules/QoL/Reminders.lua, wave 1); its settings ammoWarning / ammoThreshold stay here, read through get/set.
--
-- Facts from Blizzard's source for client 1.60.1 (see docs/ROADMAP.md):
--   * Blizzard plays SOUNDKIT.TELL_MESSAGE (3081) itself (ChatFrameOverrides.lua:680). Its file is iTellMessage,
--     FileDataID 567421 (Wowhead sound 3081), and MuteSoundFile / UnmuteSoundFile exist on this client (live dump),
--     so with a sound of ours the game's own is muted: one sound per whisper, not two (0.14.51).
--   * Media/Sounds/Whisper.ogg is ElvUI's "Whisper Alert" (ElvUI/Game/Shared/Media/Sounds/Whisper.ogg, 2026-09-24),
--     included at the user's request for this private addon.
--   * cameraDistanceMaxZoomFactor goes to 2.6 on this client (the user, 2026-09-22; 2.0 was wrong).
--   * GetPetActionInfo(slot) -> name, texture, isToken, isActive, autoCastAllowed, autoCastEnabled, spellID.

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "qol"
local db

local Guard = ns.Guard("quality of life")
local issecretvalue = issecretvalue or function() return false end

--------------------------------------------------------------------------------
-- Copy chat
--------------------------------------------------------------------------------

local copyWindow, copyButton

local function PlainText(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
	text = text:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|K.-|k", "?"):gsub("|n", " ")
	return (text:gsub("||", "|"):gsub("%c", "")) -- control bytes make an edit box drop its whole text
end

-- A window with a title and copyable text: the errors !BugGrabber caught. (The chat has its own, ChatCopy.lua.)
local function ShowCopyWindow(title, text)
	if not copyWindow then
		local f = CreateFrame("Frame", "SpookieUICopyChat", UIParent)
		f:SetSize(620, 420)
		f:SetPoint("CENTER")
		f:SetFrameStrata("FULLSCREEN_DIALOG")
		f:SetFrameLevel(400) -- above the options window, which is on the same strata
		f:EnableMouse(true)
		tinsert(UISpecialFrames, "SpookieUICopyChat")
		Style.Solid(f, "BACKGROUND", "bg"):SetAllPoints()
		Style.Border(f, "line")
		f.title = Style.Text(f, 13, "text")
		f.title:SetPoint("TOPLEFT", 14, -12)
		local close = ns.Widgets.Button(f, "Close", function() f:Hide() end)
		close:SetPoint("TOPRIGHT", -10, -8)
		-- CopyToClipboard exists on this client but is protected: calling it from an addon, even from a click, is an
		-- ADDON_ACTION_FORBIDDEN (tried 2026-09-23). So "Copy" selects everything and asks for Ctrl+C.
		local copy = ns.Widgets.Button(f, "Copy", function()
			f.box:SetFocus()
			f.box:HighlightText()
			f.hint:SetText("selected  -  press Ctrl+C")
		end)
		copy:SetPoint("RIGHT", close, "LEFT", -6, 0)
		f.hint = Style.Text(f, 11, "muted")
		f.hint:SetPoint("RIGHT", copy, "LEFT", -10, 0)

		local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 14, -40)
		scroll:SetPoint("BOTTOMRIGHT", -32, 14)
		local box = CreateFrame("EditBox", nil, scroll)
		box:SetMultiLine(true)
		box:SetAutoFocus(false)
		box:SetWidth(570)
		box:SetTextInsets(4, 4, 4, 14) -- room under the last line: its descenders were cut at the box edge (2026-09-23)
		Style.SetFont(box, Style.UI_FONT, 12, "")
		box:SetTextColor(Style.Color("text"))
		box:SetScript("OnEscapePressed", function() f:Hide() end)
		scroll:SetScrollChild(box)
		f.box, f.scroll = box, scroll
		copyWindow = f
	end
	copyWindow.title:SetText(title)
	copyWindow.box:SetText(text)
	copyWindow.hint:SetText("")
	copyWindow:Show()
	-- At the top (newest error first); the box gets its height a frame or two after SetText.
	local function ToTop() copyWindow.scroll:SetVerticalScroll(0) end
	C_Timer.After(0, ToTop)
	C_Timer.After(0.05, ToTop)
end

-- The errors !BugGrabber caught this session, newest first, as text to copy. BugSack's own window cannot be built on
-- this client (its tabs inherit CharacterFrameTabTemplate, which the client lacks), so this is the way to read them.
-- PlainText drops control bytes, newlines among them; an error's stack keeps its lines.
local function PlainLines(text)
	local out = {}
	for line in tostring(text):gmatch("[^\n]+") do
		local ok, plain = pcall(PlainText, line)
		out[#out + 1] = ok and plain or line
	end
	return table.concat(out, "\n")
end

local function ErrorText()
	local grabber = _G.BugGrabber
	if not (grabber and grabber.GetDB) then return "No error catcher is loaded, so no errors were caught." end
	local ok, list = pcall(grabber.GetDB, grabber)
	if not ok or type(list) ~= "table" then return "The error catcher gave no error list." end
	local session = grabber.GetSessionId and grabber:GetSessionId()
	local parts = {}
	for index = #list, 1, -1 do
		local err = list[index]
		if type(err) == "table" and (not session or err.session == session) then
			parts[#parts + 1] = ("#%d  x%d\n%s\n%s\n"):format(#parts + 1, err.counter or 1, PlainLines(err.message or "?"), err.stack and PlainLines(err.stack) or "")
			if #parts >= 15 then break end
		end
	end
	if #parts == 0 then return "No errors this session." end
	return table.concat(parts, "\n")
end
ns.ShowCopyWindow = ShowCopyWindow -- /spookie selftest report (UI/SelfTest.lua)
ns.ShowErrors = Guard(function() ShowCopyWindow("Errors this session (newest first)", ErrorText()) end)

local function UpdateCopyButton()
	if not db.copyButton then
		if copyButton then copyButton:Hide() end
		return
	end
	if not copyButton then
		-- Ours, parented to UIParent and only anchored to Blizzard's button: nothing is added to Blizzard's frames.
		-- It sits in the chat's left column, under the voice chat button (ChatFrameChannelButton, 27x26; the deafen
		-- and mute buttons below it only appear in voice chat - FloatingChatFrameVoiceChat.xml).
		copyButton = CreateFrame("Button", nil, UIParent)
		copyButton:SetSize(20, 20)
		if ChatFrameChannelButton then
			copyButton:SetPoint("TOP", ChatFrameChannelButton, "BOTTOM", 0, -4)
		else
			copyButton:SetPoint("TOPRIGHT", ChatFrame1, "TOPRIGHT", -2, -2)
		end
		copyButton:SetFrameStrata("MEDIUM")
		Style.Solid(copyButton, "BACKGROUND", "bg", 0.6):SetAllPoints()
		Style.Border(copyButton, "line")
		local label = Style.Text(copyButton, 12, "text")
		label:SetPoint("CENTER")
		label:SetText("C")
		copyButton:SetAlpha(0.8)
		copyButton:SetScript("OnEnter", function(self)
			self:SetAlpha(1)
			GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
			GameTooltip:AddLine("Copy chat text")
			GameTooltip:Show()
		end)
		copyButton:SetScript("OnLeave", function(self) self:SetAlpha(0.8) GameTooltip:Hide() end)
		copyButton:SetScript("OnClick", ns.ShowCopyChat)
	end
	copyButton:Show()
end

--------------------------------------------------------------------------------
-- Whisper sound
--------------------------------------------------------------------------------

-- The game's own sounds (sound kit ids), and every sound other addons have registered with LibSharedMedia
-- (BigWigs alone brings a dozen), listed by name.
local ELVUI_WHISPER = "Interface\\AddOns\\SpookieUI\\Media\\Sounds\\Whisper.ogg"
local TELL_MESSAGE_FILE = 567421 -- iTellMessage, what SOUNDKIT.TELL_MESSAGE plays

local SOUNDS = {
	{ value = ELVUI_WHISPER, label = "Whisper (soft)" }, -- (never another addon's name to the player, 2026-11-19)
	{ value = 8959, label = "Raid warning" },
	{ value = 8960, label = "Ready check" },
	{ value = 3175, label = "Map ping" },
	{ value = 878, label = "Quest complete" },
	{ value = 880, label = "Invite" },
	{ value = 5274, label = "Auction house" },
	{ value = 8459, label = "Queue pop" },
	{ value = 12889, label = "Alarm clock" },
	{ value = 18019, label = "Battle.net toast" },
	{ value = 3081, label = "Whisper (the game's own)" },
	{ value = 888, label = "Level up" },
	{ value = 8174, label = "PvP flag taken" },
	{ value = 8332, label = "Ready check (dwarf)" },
	{ value = 7355, label = "Emerald Dream" },
}

local function SoundChoices()
	local list = {}
	for _, sound in ipairs(SOUNDS) do list[#list + 1] = sound end
	local media = LibStub and LibStub("LibSharedMedia-3.0", true)
	if media then
		local names = media:List("sound")
		table.sort(names)
		for _, name in ipairs(names) do
			local file = media:Fetch("sound", name, true)
			if type(file) == "string" and file ~= "" then list[#list + 1] = { value = file, label = name } end
		end
	end
	return list
end

local lastWhisperSound = 0

local function PlayWhisperSound(force)
	local now = GetTime()
	if not force and now - lastWhisperSound < 3 then return end
	lastWhisperSound = now
	local sound = db.whisperSoundKit
	if type(sound) == "string" then pcall(PlaySoundFile, sound, "Master") else pcall(PlaySound, sound, "Master") end
end

--------------------------------------------------------------------------------
-- Camera
--------------------------------------------------------------------------------

-- Through the game-settings backup (Modules/QoL/CVarBackup.lua, owner "qol"): on, the player's own value is kept and
-- ours written only when the game holds another; off, the player's value goes back. A value changed in Blizzard's
-- Max Camera Distance slider since we set ours stays, and the row is unticked (CameraChanged). Until 0.93 it was
-- re-written at every loading screen and never given back (options audit 2026-10-18).
-- (ns.CVarBackup is read at call time: CVarBackup.lua loads after this file.)
local CAMERA_CVAR = "cameraDistanceMaxZoomFactor"
local cameraWatched

-- Max Camera Distance changed in Blizzard's settings since we set ours: the player's value stays, the row is unticked.
local function CameraChanged()
	if not (db and db.cameraEnabled) then return end
	db.cameraEnabled = false
	ns.Print("Chat and screen: Zoom out further unticked - you changed Max Camera Distance in the game's settings, your value stays.")
	if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
end

local function ApplyCamera()
	if not cameraWatched then
		cameraWatched = true
		ns.CVarBackup.Watch(MODULE_ID, Guard(CameraChanged))
	end
	local wanted = {}
	if db.cameraEnabled then wanted[CAMERA_CVAR] = tostring(db.cameraMaxZoom) end
	ns.CVarBackup.Reconcile(MODULE_ID, wanted)
end

--------------------------------------------------------------------------------
-- Hunter
--------------------------------------------------------------------------------

local GROWL_SPELL = 2649 -- rank 1; ranks share the name, which is what the pet bar reports
local growlWarned

local function Warn(message)
	ns.Print(message)
	if UIErrorsFrame then UIErrorsFrame:AddMessage("SpookieUI: " .. message, 1, 0.55, 0.2) end
end

local function GrowlOnAutocast()
	local growl = C_Spell.GetSpellName and C_Spell.GetSpellName(GROWL_SPELL)
	if not growl then return nil end
	for slot = 1, NUM_PET_ACTION_SLOTS or 10 do
		local name, _, _, _, _, autoCastEnabled = GetPetActionInfo(slot)
		if name == growl then return autoCastEnabled and true or false end
	end
end

local function InGroupInstance()
	local _, instanceType = IsInInstance()
	return (instanceType == "party" or instanceType == "raid") and IsInGroup()
end

-- On autocast in a group instance: the Growl prompt (GrowlPrompt.lua, a window with an on/off switch). Off while
-- solo: the old one-line hint (an option). The prompt is told only when the answer changes, so "Keep it on" holds
-- until the next time Growl goes on autocast in a group.
local function CheckGrowl()
	if not db.growlWarning or not UnitExists("pet") then
		if growlWarned == "group" and ns.GrowlPrompt then ns.GrowlPrompt.Update(false, false) end
		growlWarned = nil
		return
	end
	local inGroupInstance = InGroupInstance()
	local state = GrowlOnAutocast()
	if state == nil then return end
	local problem = inGroupInstance and state and "group"
		or (db.growlSoloHint and not inGroupInstance and not IsInGroup() and not state and "solo")
		or nil
	if problem ~= growlWarned then
		if problem == "group" and ns.GrowlPrompt then ns.GrowlPrompt.Update(true)
		elseif growlWarned == "group" and ns.GrowlPrompt then ns.GrowlPrompt.Update(false, not state) end
		if problem == "solo" then Warn("Growl autocast is off while you are solo.") end
	end
	growlWarned = problem
end

-- After a fight the prompt asks again only while this still holds.
ns.GrowlWanted = function()
	return db ~= nil and db.growlWarning and UnitExists("pet") and InGroupInstance() and GrowlOnAutocast() == true
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local isHunter -- known once the player is: set in Refresh

--------------------------------------------------------------------------------
-- The group finder eye on the minimap
--
-- QueueStatusButton is an Edit Mode system on this client, anchored to the minimap's edge by default (Camelot's
-- QueueStatusButtonMixin:UpdateDefaultAnchor). Blizzard's Edit Mode can move and resize it too; this adds what a
-- minimap button has: a place on the ring, and a size of our own. Only widget calls (SetPoint, SetScale) touch the
-- button; the placement is re-applied after Blizzard's own, which runs on layout changes.
-- Moving it around the ring (0.80.0): Shift-drag. Nothing is registered or set on Blizzard's button (until 0.79 it was
-- RegisterForDrag and an OnUpdate SetScript on it, which the taint audit flagged): while the pointer is on the eye
-- (a HookScript post-hook) a watcher of ours waits for Shift, then lays our own grip button over the eye, placed by
-- coordinates; the grip takes the drag and our watcher's OnUpdate turns the eye around the ring. Without Shift the
-- eye is Blizzard's alone: its clicks and tooltip are untouched. Position below sets the angle too.
--------------------------------------------------------------------------------

local eyeHooked, eyeDragging, eyeGrip, eyeHover
local eyeLayout -- the layout events that put the eye back on the ring (UpdateEye)
local eyeOwner = {} -- the EventRegistry callbacks' owner

local function PlaceEye()
	local eye = QueueStatusButton
	if not eye or eye:IsForbidden() or not db.eyeOnRing or InCombatLockdown() then return end
	if EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive() then return end
	local angle = math.rad(db.eyeAngle)
	local radius = math.max(Minimap:GetWidth(), Minimap:GetHeight()) / 2 + 12
	eye:SetScale(db.eyeScale)
	eye:ClearAllPoints()
	eye:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius / db.eyeScale, math.sin(angle) * radius / db.eyeScale)
end

local function EyeFollowCursor()
	local centerX, centerY = Minimap:GetCenter()
	local cursorX, cursorY = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	db.eyeAngle = math.deg(math.atan2(cursorY / scale - centerY, cursorX / scale - centerX))
	PlaceEye()
end

-- Our grip over the eye, in UIParent's units (never anchored to Blizzard's button).
local function PlaceGrip()
	local eye = QueueStatusButton
	if not (eyeGrip and eye) then return false end
	local left, bottom, width, height = eye:GetRect()
	if not (left and bottom and width and height) or issecretvalue(left) or issecretvalue(width) then return false end
	local k = eye:GetEffectiveScale() / UIParent:GetEffectiveScale()
	eyeGrip:ClearAllPoints()
	eyeGrip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * k, bottom * k)
	eyeGrip:SetSize(width * k, height * k)
	return true
end

local eyeWatch = CreateFrame("Frame") -- own frame: its OnUpdate runs only while the pointer is on the eye or a drag goes on
local function EyeWatch(on)
	if on then
		eyeWatch:SetScript("OnUpdate", function()
			if eyeDragging then
				EyeFollowCursor()
				PlaceGrip()
				return
			end
			local eye = QueueStatusButton
			local over = eyeHover or (eyeGrip and eyeGrip:IsShown() and eyeGrip:IsMouseOver())
			if not (over and db.eyeOnRing and eye and eye:IsVisible()) or InCombatLockdown()
				or (EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive()) then
				if eyeGrip then eyeGrip:Hide() end
				EyeWatch(false)
				return
			end
			local shift = IsShiftKeyDown()
			if shift and eyeGrip and not eyeGrip:IsShown() and PlaceGrip() then eyeGrip:Show()
			elseif not shift and eyeGrip and eyeGrip:IsShown() then eyeGrip:Hide() end
		end)
	else
		eyeWatch:SetScript("OnUpdate", nil)
	end
end

local function BuildGrip()
	if eyeGrip then return end
	eyeGrip = CreateFrame("Button", nil, UIParent) -- own frame
	eyeGrip:SetFrameStrata("HIGH")
	eyeGrip:SetFrameLevel(50)
	eyeGrip:RegisterForDrag("LeftButton")
	eyeGrip:Hide()
	local hint = eyeGrip:CreateTexture(nil, "OVERLAY")
	hint:SetAllPoints()
	hint:SetColorTexture(1, 1, 1, 0.12)
	eyeGrip:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("Drag around the minimap", 1, 1, 1)
		GameTooltip:Show()
	end)
	eyeGrip:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	eyeGrip:SetScript("OnDragStart", function()
		if not db.eyeOnRing or InCombatLockdown() then return end
		eyeDragging = true
		EyeWatch(true)
	end)
	eyeGrip:SetScript("OnDragStop", function()
		eyeDragging = false
		PlaceGrip()
	end)
	eyeGrip:SetScript("OnHide", function() eyeDragging = false end)
end

local function HookEye()
	local eye = QueueStatusButton
	if eyeHooked or not eye or eye:IsForbidden() then return end
	eyeHooked = true
	BuildGrip()
	-- Post-hooks only: Blizzard's own handlers run as before.
	eye:HookScript("OnEnter", function()
		eyeHover = true
		if db.eyeOnRing then EyeWatch(true) end
	end)
	eye:HookScript("OnLeave", function() eyeHover = false end)
	-- Blizzard re-anchors it (UpdateDefaultAnchor) on Edit Mode and micro menu changes, the minimap's scale and its own
	-- show: put back on the ring one frame after those. Not a hooksecurefunc on UpdateDefaultAnchor: on build 70291
	-- Edit Mode's QueueStatusButton:UpdateDefaultAnchor() then found nil (EditModeSystemTemplates.lua:2453, 351x,
	-- 2026-10-10; rulebook "hooksecurefunc on a Blizzard manager").
	local function Later() C_Timer.After(0, Guard(PlaceEye)) end
	eye:HookScript("OnShow", Later)
	if EventRegistry then
		for _, name in ipairs({ "EditMode.Exit", "EditMode.Enter", "Minimap.OnScaleUpdated" }) do
			EventRegistry:RegisterCallback(name, Later, eyeOwner)
		end
	end
	eyeLayout = CreateFrame("Frame")
	eyeLayout:SetScript("OnEvent", Later)
	ns.Features.Hooked({ "lfgEye" }, function() return db ~= nil and db.eyeOnRing and true or false end)
end

-- Hooked the first time the eye goes on the ring (its HookScripts stay until /reload and do nothing while it is off);
-- the layout events only while it is on (plan 2026-10-12 Task 28).
local function UpdateEye()
	if not QueueStatusButton then return end
	if db.eyeOnRing then HookEye() end
	if eyeLayout then
		for _, event in ipairs({ "EDIT_MODE_LAYOUTS_UPDATED", "PLAYER_ENTERING_WORLD", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "PLAYER_REGEN_ENABLED" }) do
			if not db.eyeOnRing then eyeLayout:UnregisterEvent(event)
			elseif C_EventUtils.IsEventValid(event) then eyeLayout:RegisterEvent(event) end
		end
	end
	if db.eyeOnRing then PlaceEye() end
end

--------------------------------------------------------------------------------
-- Bag bar and micro menu on mouseover
--
-- Only their alpha changes: neither frame is protected, and Edit Mode keeps placing them. They show while the mouse
-- is over them and while Edit Mode is open.
-- No polling at rest (Naowh study 2026-10-06, finding 2; rulebook 10.4): OnEnter on the bar or any frame inside it
-- shows it and starts a 0.1 s check that runs only while the mouse is over the bar's rectangle (the gaps between
-- buttons have no mouse events, and the spellbook's pads sit over a micro button). Once the mouse has been off it for
-- LEAVE_DELAY the check stops and the bar fades out. The fade is an ns.Motion tween. Only widget hooks
-- (HookScript) are added to Blizzard's frames; nothing is written onto them.
--------------------------------------------------------------------------------

local BARS = { { key = "bagsMouseover", name = "BagsBar" }, { key = "microMouseover", name = "MicroMenuContainer" } }
local BAR_FADE, NEAR_TICK, LEAVE_DELAY = 0.2, 0.1, 0.25
local barHooked = setmetatable({}, { __mode = "k" }) -- frame -> true once its OnEnter is hooked
local barEditing = false
local barEditHooked

local function FadeBar(bar, frame, target)
	if bar.target == target and (bar.fading or frame:GetAlpha() == target) then return end
	bar.target = target
	local from = frame:GetAlpha()
	if from == target then return end
	bar.fading = true
	ns.Motion.Run(frame, "spookieMouseover", BAR_FADE, 0, function(p)
		frame:SetAlpha(from + (target - from) * p)
	end, function() bar.fading = false end)
end

local function StopNear(bar)
	if bar.near then bar.near:Cancel() bar.near = nil end
end

-- The bar's alpha now: full when its option is off, in Edit Mode or while the mouse is over it (or left it less
-- than LEAVE_DELAY ago).
local function CheckBar(bar)
	local frame = _G[bar.name]
	if not (frame and db) then StopNear(bar) return end
	local on = db[bar.key]
	if not on or barEditing then
		StopNear(bar)
		FadeBar(bar, frame, 1)
		return
	end
	if frame:IsMouseOver() then
		bar.lastOver = GetTime()
		FadeBar(bar, frame, 1)
		if not bar.near then bar.near = C_Timer.NewTicker(NEAR_TICK, bar.tick) end
	elseif GetTime() - (bar.lastOver or 0) >= LEAVE_DELAY then
		StopNear(bar)
		FadeBar(bar, frame, 0)
	elseif not bar.near then
		bar.near = C_Timer.NewTicker(NEAR_TICK, bar.tick)
	end
end

for _, bar in ipairs(BARS) do
	bar.tick = Guard(function() CheckBar(bar) end)
	bar.enter = function() if db and db[bar.key] then bar.tick() end end
end

local function BarOf(name)
	for _, bar in ipairs(BARS) do if bar.name == name then return bar end end
end

local function HookBarFrame(bar, frame)
	if barHooked[frame] or not frame.HookScript then return end
	-- Only a frame that already takes the mouse (or the bar itself): an OnEnter hook makes a mouse-less frame take it,
	-- and the Legacy micro button's NotificationOverlay then sat over the button and ate its clicks (report 2026-11-25
	-- 22:46: "click on LegacyMicroButton.NotificationOverlay", the tab would not open).
	if frame ~= _G[bar.name] then
		local okM, mouse = pcall(function()
			return (frame.IsMouseEnabled and frame:IsMouseEnabled()) or (frame.IsMouseMotionEnabled and frame:IsMouseMotionEnabled())
		end)
		if not (okM and mouse == true) then return end
	end
	barHooked[frame] = true
	frame:HookScript("OnEnter", bar.enter)
end

-- The bar and every frame inside it (bag slots sit in BagSlotCluster, micro buttons in MicroMenu). Walked when an
-- option changes; a frame already hooked is skipped.
local function HookBarTree(bar, frame, depth)
	HookBarFrame(bar, frame)
	if depth >= 4 or not frame.GetChildren then return end
	for _, child in ipairs({ frame:GetChildren() }) do HookBarTree(bar, child, depth + 1) end
end

-- For frames of other modules laid over a bar (the spellbook's pads over its micro button): entering them counts as
-- entering the bar.
function ns.WatchBarHover(frame, barName)
	local bar = BarOf(barName)
	if bar and frame then HookBarFrame(bar, frame) end
end

-- The Edit Mode callbacks only once a bar's option is on (options audit 2026-10-18: they were registered with both off).
local function UpdateBars()
	local anyOn = db.bagsMouseover or db.microMouseover
	if anyOn and not barEditHooked and EventRegistry and EventRegistry.RegisterCallback then
		barEditHooked = {}
		barEditing = EditModeManagerFrame and EditModeManagerFrame.IsEditModeActive
			and EditModeManagerFrame:IsEditModeActive() and true or false
		EventRegistry:RegisterCallback("EditMode.Enter", Guard(function()
			barEditing = true
			for _, bar in ipairs(BARS) do CheckBar(bar) end
		end), barEditHooked)
		EventRegistry:RegisterCallback("EditMode.Exit", Guard(function()
			barEditing = false
			for _, bar in ipairs(BARS) do CheckBar(bar) end
		end), barEditHooked)
	end
	for _, bar in ipairs(BARS) do
		local frame = _G[bar.name]
		if frame and db[bar.key] then HookBarTree(bar, frame, 0) end
		CheckBar(bar)
	end
end

--------------------------------------------------------------------------------
-- The reagent bag opens and closes with the bags (key B)
--
-- Facts (Blizzard's source for 1.60.1 and the live dump, 2026-10-04):
--   * Bindings_Camelot.xml: OPENALLBAGS runs ToggleAllBags(), TOGGLEBACKPACK runs ToggleBackpack(),
--     TOGGLEREAGENTBAG1 runs ToggleBag(5). Which one B is bound to is the player's own setting: /spookie bags says.
--   * Camelot loads Blizzard_UIPanels_Game/Mainline/ContainerFrame.lua (toc: "[Family]\ContainerFrame.lua
--     [AllowLoadGameType mainline]"); Camelot/ContainerFrame.lua only adds portrait and jump-hint tweaks.
--   * Enum.BagIndex.ReagentBag = 5, NUM_TOTAL_BAG_FRAMES = 5 (4 bags + 1 reagent bag), CharacterReagentBag0Slot
--     exists (live dump). ToggleAllBags already loops to NUM_TOTAL_BAG_FRAMES, so by the source it opens bag 5 too;
--     ToggleBackpack does not: it shows the backpack alone (separate bags) or the combined frame, and the combined
--     frame never holds the reagent bag (IsUsingCombinedBags(5) is false - bag 5 always has its own frame).
--   * OPENALLBAGS (ToggleAllBags -> OpenAllBagsInternal) opens the backpack and every bag up to NUM_TOTAL_BAG_FRAMES,
--     the reagent bag with them, in either bag mode; TOGGLEBACKPACK does not.
-- What this does: while the option is on and a reagent bag is equipped, every key bound to TOGGLEBACKPACK runs
-- OPENALLBAGS instead (SetOverrideBinding on a frame of ours; the player's own bindings are never written), so the
-- reagent bag opens and closes with the bags. A key already on OPENALLBAGS needs nothing. In separate-bag mode that
-- key now opens all bags, not the backpack alone.
-- Why not OpenBag / CloseBag after Blizzard's toggles (0.81-0.88.4): called from addon code they set the container
-- frames up tainted, and Blizzard's own bag menu (the portrait button's, Blizzard_Menu) then ran tainted and killed the
-- client - "((((t))->tt_) == (((5))))", the same engine assertion as rulebook 5.4 (crash log 2026-10-12 01:09, the user
-- switching to combined bags). A key binding runs Blizzard's own function untainted, whoever set the override.
-- Override bindings cannot change in combat: a change waits for PLAYER_REGEN_ENABLED.
--------------------------------------------------------------------------------

local REAGENT_BAG = (Enum.BagIndex and Enum.BagIndex.ReagentBag) or 5
local BACKPACK = (Enum.BagIndex and Enum.BagIndex.Backpack) or 0
local bagKeys = CreateFrame("Frame") -- owns the override bindings; its events only while the option is on
local bagKeysBound = 0

local function ReagentBagSlots()
	local ok, slots = pcall(C_Container.GetContainerNumSlots, REAGENT_BAG)
	return (ok and type(slots) == "number" and not issecretvalue(slots)) and slots or 0
end

local function BindBagKeys()
	if InCombatLockdown() then
		bagKeys:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	bagKeys:UnregisterEvent("PLAYER_REGEN_ENABLED")
	ClearOverrideBindings(bagKeys)
	bagKeysBound = 0
	if not (db and db.reagentWithBags) or ReagentBagSlots() <= 0 then return end
	for _, key in ipairs({ GetBindingKey("TOGGLEBACKPACK") }) do
		if type(key) == "string" and key ~= "" then
			SetOverrideBinding(bagKeys, false, key, "OPENALLBAGS")
			bagKeysBound = bagKeysBound + 1
		end
	end
end
bagKeys:SetScript("OnEvent", Guard(BindBagKeys))

-- The option's listeners: a binding change, a reagent bag put on or taken off. Off: none, and the overrides cleared.
local function WatchBagKeys()
	if db.reagentWithBags then
		bagKeys:RegisterEvent("UPDATE_BINDINGS")
		bagKeys:RegisterEvent("BAG_CONTAINER_UPDATE")
		bagKeys:RegisterEvent("PLAYER_ENTERING_WORLD")
	else
		bagKeys:UnregisterAllEvents()
	end
	BindBagKeys()
end

-- /spookie bags: what the client reports, to check the option in the game.
function ns.BagsReport()
	local function Keys(action)
		local first, second = GetBindingKey(action)
		if not first then return "unbound" end
		return second and (first .. ", " .. second) or first
	end
	local action = GetBindingAction("B")
	ns.Print(("bags: key B runs %s | OPENALLBAGS on %s | TOGGLEBACKPACK on %s | TOGGLEREAGENTBAG1 on %s"):format(
		(type(action) == "string" and action ~= "") and action or "nothing", Keys("OPENALLBAGS"), Keys("TOGGLEBACKPACK"), Keys("TOGGLEREAGENTBAG1")))
	local open, slots = {}, {}
	for bag = BACKPACK, REAGENT_BAG do
		open[#open + 1] = ("%d=%s"):format(bag, IsBagOpen(bag) and "open" or "closed")
		local ok, n = pcall(C_Container.GetContainerNumSlots, bag)
		slots[#slots + 1] = ("%d=%s"):format(bag, ok and tostring(n) or "error")
	end
	ns.Print("bags: IsBagOpen " .. table.concat(open, " "))
	ns.Print("bags: slots " .. table.concat(slots, " ") .. " | NUM_TOTAL_BAG_FRAMES " .. tostring(NUM_TOTAL_BAG_FRAMES))
	local manager = ContainerFrameSettingsManager
	local okCombined, combined = false, nil
	if manager and manager.IsUsingCombinedBags then okCombined, combined = pcall(manager.IsUsingCombinedBags, manager) end
	ns.Print(("bags: combined bags %s | option %s | keys turned to Open All Bags %d | in combat %s"):format(okCombined and tostring(combined and true or false) or "unknown",
		(db and db.reagentWithBags) and "on" or "off", bagKeysBound, InCombatLockdown() and "yes" or "no"))
end

--------------------------------------------------------------------------------
-- Events (after the functions above: a local function is only visible to code written below it)
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event)
	if event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_BN_WHISPER" then
		PlayWhisperSound()
	elseif event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(1, Guard(UpdateEye))
		C_Timer.After(3, Guard(CheckGrowl))
	else
		CheckGrowl()
	end
end)))

local function Refresh(settings)
	db = settings
	isHunter = select(2, UnitClass("player")) == "HUNTER"
	events:UnregisterAllEvents()
	-- A loading screen redoes the eye and the Growl check, each only while its feature is on (plan 2026-10-12 Task 28).
	if db.eyeOnRing or (isHunter and db.growlWarning) then
		events:RegisterEvent("PLAYER_ENTERING_WORLD")
	end
	if db.whisperSound then
		events:RegisterEvent("CHAT_MSG_WHISPER")
		events:RegisterEvent("CHAT_MSG_BN_WHISPER")
	end
	-- One sound per whisper: with a sound of ours the game's own tell sound is muted, unless ours is that very
	-- sound (kit 3081 plays the same file). Off again the moment the option is.
	local muteTell = db.whisperSound and db.whisperSoundKit ~= 3081
	if muteTell and MuteSoundFile then pcall(MuteSoundFile, TELL_MESSAGE_FILE)
	elseif UnmuteSoundFile then pcall(UnmuteSoundFile, TELL_MESSAGE_FILE) end
	if isHunter and db.growlWarning then
		for _, event in ipairs({ "PET_BAR_UPDATE", "GROUP_ROSTER_UPDATE", "ZONE_CHANGED_NEW_AREA" }) do
			events:RegisterEvent(event)
		end
		events:RegisterUnitEvent("UNIT_PET", "player") -- your own pet only (audit 2026-10-08)
	else
		growlWarned = nil
		if ns.GrowlPrompt then ns.GrowlPrompt.Hide() end
	end
	if ns.GunSilencer then ns.GunSilencer.Apply(db, isHunter) end
	UpdateBars()
	WatchBagKeys()
	UpdateCopyButton()
	ApplyCamera()
	Guard(UpdateEye)()
end

SLASH_SPOOKIEUICOPY1 = "/copychat"
SlashCmdList["SPOOKIEUICOPY"] = function() ns.ShowCopyChat() end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Quality of life",
	-- A fresh install changes nothing: every switch off. reagentWithBags too since 0.88.8 (the setup's Off is every feature
	-- off; asked for on there 2026-10-04): a saved value is kept, so only a fresh Off install or a Reset under Off turns it off.
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { eyeOnRing = false, eyeScale = 1, bagsMouseover = false, microMouseover = false },
	neutral = { copyButton = false, whisperSound = false, cameraEnabled = false, growlWarning = false, gunSilencer = false, ammoWarning = false, eyeOnRing = false, bagsMouseover = false, microMouseover = false, reagentWithBags = false },
	-- The setup's Quality of life: conveniences only. Never bagsMouseover / microMouseover: they hide Blizzard's bars.
	-- growlWarning and ammoWarning act for hunters only.
	qolLine = "Camera zoom, copy chat",
	defaults = {
		bagsMouseover = true, microMouseover = true, reagentWithBags = true,
		copyButton = true, copyMode = "line", -- copyMode: what the chat text window copies, "line" or "message"
		whisperSound = false, whisperSoundKit = 8960,
		cameraEnabled = true, cameraMaxZoom = 2.6,
		growlWarning = true, growlSoloHint = false,
		gunSilencer = false, -- Modules/QoL/GunSilencer.lua: off until asked for (the user 2026-12-21: "...")
		ammoWarning = true, ammoThreshold = 200, -- shown on Quality of life > Reminders (Modules/QoL/Reminders.lua)
		eyeOnRing = true, eyeAngle = 200, eyeScale = 0.7,
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.88.8: a fresh install's (the setup's Off) "B opens the reagent bag too" went from on to off. A difference from it
-- written before (a profile string, a package, the preset's Quality of life) that leaves the key out still means on.
ns.Migrations.DefaultChanged("0.88.8", "neutral", MODULE_ID, "reagentWithBags", true)

-- Test mode (Chat and screen > Chat; menu v3, plan 2026-10-19 Task 12): one whisper-styled line in the chat (ours,
-- added to the chat window as any of our lines is; no whisper event fires) and the whisper sound once - yours with Own
-- sound on, else the game's own. The copy button is the real one, on the chat (UpdateCopyButton, with its row on).
-- Shown: the chat window shows that line's frame.
local chatTesting = false
local WHISPER_TEXT = "[Brokk] whispers: Test mode: your whisper sound and the copy button"
ns.modules[MODULE_ID].tests = {
	chat = {
		Start = function()
			chatTesting = true
			-- the line and the sound once a Test mode session, not after every fight
			if ns.Panel and ns.Panel.TestOnce and not ns.Panel.TestOnce("chat") then return end
			local chat = DEFAULT_CHAT_FRAME
			local info = ChatTypeInfo and ChatTypeInfo.WHISPER
			local r, g, b = 1, 0.5, 1
			if type(info) == "table" and type(info.r) == "number" then r, g, b = info.r, info.g, info.b end
			if chat then chat:AddMessage(WHISPER_TEXT, r, g, b) end
			if db and db.whisperSound then PlayWhisperSound(true)
			else pcall(PlaySound, SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081, "Master") end
		end,
		Stop = function() chatTesting = false end,
		Shown = function() return (chatTesting and DEFAULT_CHAT_FRAME ~= nil and DEFAULT_CHAT_FRAME:IsVisible()) and true or false end,
	},
	-- Hunter pets > Growl prompt (plan 2026-10-19 Task 13): the prompt's sample (GrowlPrompt.lua Sample: its switch turns
	-- nothing on or off). Loaded after this file: looked up when asked. classOnly: a hunter's, as its section (Menu.TestOf
	-- leaves it out for another class).
	growl = {
		classOnly = "HUNTER",
		Start = function() if ns.GrowlPrompt and ns.GrowlPrompt.Sample then ns.GrowlPrompt.Sample(true) end end,
		Stop = function() if ns.GrowlPrompt and ns.GrowlPrompt.Sample then ns.GrowlPrompt.Sample(false) end end,
		Shown = function() return (ns.GrowlPrompt and ns.GrowlPrompt.SampleShown and ns.GrowlPrompt.SampleShown()) and true or false end,
	},
}

ns.modules[MODULE_ID].page = {
	noReset = false,
	tabs = {
		{ title = "Chat", sections = {
			{ title = "Copy chat", options = {
				{ key = "copyButton", label = "Copy button on the chat window", type = "check", tip = "A small C under the chat's voice button opens the chat text for copying." },
			} },
			{ title = "Whispers", side = true, options = {
				{ key = "whisperSound", label = "Own sound on whispers", type = "check", tip = "Replaces the game's whisper sound: that one is muted while this is on, so a whisper plays one sound." },
				{ key = "whisperSoundKit", label = "Sound", type = "select", width = 160, choices = SoundChoices, dependsOn = "whisperSound", preview = function() PlayWhisperSound(true) end, tip = "Whisper (soft) is a short soft chime. The list also has every sound other addons registered." },
			} },
		} },
		{ title = "Camera", sections = {
			{ title = "Camera", rows = {
				{ "cameraEnabled", "cameraMaxZoom" },
			}, options = {
				{ key = "cameraEnabled", label = "Zoom out further", type = "check", tip = "Lets the camera zoom out past the end of Blizzard's Max Camera Distance slider. Off gives you your own value back." },
				{ key = "cameraMaxZoom", label = "Distance", type = "slider", min = 1, max = 2.6, step = 0.1, dependsOn = "cameraEnabled", tip = "2.6 is as far as this client allows." },
			} },
		} },
		{ title = "Minimap and screen", sections = {
			-- One section, packed (options v3): the bars and the eye. (The Issue Reporter and minimap button rows went in
			-- 0.93: beta-client fixes for lost saved settings, fixed since build 70009 - workarounds audit 2026-10-18.)
			{ title = "Minimap and screen", rows = {
				{ "bagsMouseover", "reagentWithBags" },
				{ "microMouseover", "eyeOnRing" },
				{ "eyeAngle", "eyeScale" },
			}, options = {
				{ key = "bagsMouseover", label = "Bag bar only on mouseover", type = "check", tip = "Hidden until the mouse is over it. Shown while Edit Mode is open." },
				{ key = "reagentWithBags", label = "Reagent bag opens with your bags", type = "check", tip = "The key that opens your backpack opens and closes all your bags, the reagent bag with them." },
				{ key = "microMouseover", label = "Micro menu only on mouseover", type = "check", tip = "The row of small buttons (Character, Spellbook, Talents...). Hidden until the mouse is over it; shown while Edit Mode is open." },
				{ key = "eyeOnRing", label = "Group Finder eye on the minimap ring", type = "check", tip = "Shift-drag the eye around the ring, or set Position. Edit Mode still works." },
				{ key = "eyeAngle", label = "Position", type = "slider", min = -180, max = 180, step = 5, dependsOn = "eyeOnRing" },
				{ key = "eyeScale", label = "Size", type = "slider", min = 0.4, max = 1.2, step = 0.1, dependsOn = "eyeOnRing" },
			} },
		} },
		{ title = "Hunter", classOnly = "HUNTER", sections = {
			{ title = "Growl", options = {
				{ key = "growlWarning", label = "Warn in dungeons and raids", type = "check", tip = "When Growl is on autocast in a dungeon or raid group, a window asks whether to keep it on, with a switch that turns it off." },
				{ key = "growlSoloHint", label = "Hint when off while solo", type = "check", dependsOn = "growlWarning", tip = "Out of a group, a line in chat when Growl is not on autocast." },
			} },
			{ title = "Gun sound", options = {
				{ key = "gunSilencer", label = "Quieter gunshots", type = "check",
					tip = "Your gun's shots and reloads play quieter sounds. Works when your ranged weapon looks like a gun, a transmog too. The game's own gun sounds are muted while this is on, other players' guns too." },
			} },
		} },
	},
}

-- 0.94.0 (workarounds audit 2026-10-18): the Issue Reporter fix and the minimap button memory only made up for the beta
-- losing its saved settings (fixed in build 70009); their settings and records go.
ns.Migrations.Split({ id = "qolBetaFixesRetired", ver = "0.94.0", module = MODULE_ID,
	reset = { "reporterPlace", "reporterPoint", "reporterQuiet", "rememberIcons", "minimapIcons" } })
