-- Ways into the options window besides /spookie: a minimap button, a button in the Esc menu, and an entry in
-- Blizzard's addon compartment (the toc names SpookieUI_OnAddonCompartmentClick).

local _, ns = ...

local Style = ns.Style
local MODULE_ID = "launchers"
local db

local function OpenOptions()
	ns.Panel.Toggle()
end

function SpookieUI_OnAddonCompartmentClick()
	OpenOptions()
end

--------------------------------------------------------------------------------
-- Minimap button: the standard round look, dragged around the minimap's edge
--------------------------------------------------------------------------------

local minimapButton

-- For the first-run hooks (UI/Hook.lua): a help tip in the world points at this button (Modules/Guide/LibraryBooks.lua).
ns.Launchers = { MinimapButton = function() return minimapButton end }

local function PlaceMinimapButton()
	local angle = math.rad(db.minimapAngle)
	local radius = math.max(Minimap:GetWidth(), Minimap:GetHeight()) / 2 + 5
	minimapButton:ClearAllPoints()
	minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function FollowCursor()
	local centerX, centerY = Minimap:GetCenter()
	local cursorX, cursorY = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale()
	db.minimapAngle = math.deg(math.atan2(cursorY / scale - centerY, cursorX / scale - centerX))
	PlaceMinimapButton()
end

local function CreateMinimapButton()
	-- Unnamed on purpose: some UIs sweep named minimap children into a flyout.
	local button = CreateFrame("Button", nil, Minimap)
	-- The measurements every round minimap button uses (31 px button, 50 px ring from its top left), so the ring's
	-- hole sits on the button's centre. The logo is a square tile, so it is cut to a circle that fills the hole.
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("AnyUp")
	button:RegisterForDrag("LeftButton")

	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetSize(24, 24)
	background:SetPoint("CENTER")
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	background:SetVertexColor(0, 0, 0, 1)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(22, 22)
	icon:SetPoint("CENTER")
	icon:SetTexture(Style.MEDIA .. "Logo.png")
	local mask = button:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(icon)
	icon:AddMaskTexture(mask)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetSize(50, 50)
	ring:SetPoint("TOPLEFT")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local dragging = false
	button:SetScript("OnClick", function(_, mouseButton)
		-- Right-click: the move mode, or closes it, like /spookie move (the user, 2026-11-08). Test mode left it on
		-- 2026-11-07 ("..."); it stays in /spookie test.
		-- 0.99.116 (map unify, the user's decision 7: Library Books and Sleeping Bag "..."): with either guide on, right-click lists them under the move mode (SpookieUI's own menu, UI/ContextMenu.lua).
		if mouseButton == "RightButton" then
			local nav = ns.GetDB("navigation") or {}
			local books, bag = nav.books ~= false and ns.LibraryBooks, nav.sleepingBag ~= false and ns.LibraryBooks -- (each only while on)
			-- 0.99.192 (the user): Farming's window is in the list too, while the module is on.
			local farm = (ns.GetDB("farming") or {}).enabled ~= false and ns.FarmWindow
			local raid = ns.RaidWindow -- (the user's own window, Private/: nil in the friends' package)
			if (books or bag or farm or raid) and ns.ContextMenu then
				ns.ContextMenu(button, function(_, root)
					root:CreateButton("Move mode", function() if ns.MoveMode and ns.MoveMode.Toggle then ns.MoveMode.Toggle() end end)
					if books then root:CreateButton("|TInterface\\Icons\\INV_Misc_Book_09:14:14|t Library Books", function() ns.LibraryBooks.ShowTab("books") end) end
					if bag then root:CreateButton("|T133662:14:14|t Sleeping Bag", function() ns.LibraryBooks.ShowTab("bag") end) end
					if farm then root:CreateButton("|TInterface\\Icons\\INV_Misc_Coin_01:14:14|t Farming", function() ns.FarmWindow.Open() end) end
					if raid then root:CreateButton("|TInterface\\Icons\\INV_Potion_62:14:14|t Consumables", function() raid.Open() end) end
				end)
			elseif ns.MoveMode and ns.MoveMode.Toggle then
				ns.MoveMode.Toggle()
			end
		elseif mouseButton == "MiddleButton" then
			ns.SetOption(MODULE_ID, "minimapShown", false)
			ns.Print("minimap button hidden. Bring it back in /spookie > General.")
		else
			OpenOptions()
		end
	end)
	button:SetScript("OnDragStart", function(self)
		dragging = true
		GameTooltip:Hide()
		self:LockHighlight()
		self:SetScript("OnUpdate", FollowCursor) -- only while dragging
	end)
	button:SetScript("OnDragStop", function(self)
		dragging = false
		self:SetScript("OnUpdate", nil)
		self:UnlockHighlight()
	end)
	button:SetScript("OnEnter", function(self)
		if dragging then return end
		GameTooltip:SetOwner(self, "ANCHOR_NONE")
		GameTooltip:SetPoint("TOPRIGHT", self, "BOTTOMLEFT", 0, 0)
		GameTooltip:AddDoubleLine("|cff2dc3e0Spookie|r|cffffffffUI|r", "v" .. tostring(ns.VERSION), nil, nil, nil, 0.52, 0.54, 0.57)
		GameTooltip:AddLine("Left-click: options", 0.86, 0.87, 0.88)
		local nav = ns.GetDB("navigation") or {}
		local guides = (nav.books ~= false and ", Library Books" or "") .. (nav.sleepingBag ~= false and ", Sleeping Bag" or "")
		GameTooltip:AddLine("Right-click: move mode" .. guides, 0.86, 0.87, 0.88)
		GameTooltip:AddLine("Middle-click: hide this button", 0.86, 0.87, 0.88)
		GameTooltip:AddLine("Drag: move it around the minimap", 0.52, 0.54, 0.57)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return button
end

--------------------------------------------------------------------------------
-- Esc menu button
--
-- Blizzard's menu hands out its buttons from a pool and lays them out itself, so ours is a separate button from
-- the same template, slotted in after every Layout: below "AddOns" (or "Options"), with the rest pushed down.
-- This is the approach EllesmereUI ships on this client.
--
-- No hooksecurefunc on GameMenuFrame.Layout (rulebook "hooksecurefunc on a Blizzard manager frame broke its own event
-- handler"). Blizzard lays the menu out (Blizzard_GameMenu GameMenuFrame.lua, LayoutFrame.lua) in its OnShow, right
-- after InitButtons, and again on the next OnUpdate whenever it is marked dirty: InitButtons from its OnEvent
-- (STORE_STATUS_CHANGED, TRIAL_STATUS_UPDATE while open), or a "New" label (NewFeatureLabel) shown on it. So the slot
-- follows HookScript("OnShow") at once, and OnShow / OnEvent a frame later once the menu is clean again (IsDirty).
-- Slotting twice would push the buttons down twice: Slotted() tells a menu still as we left it from a fresh Layout.
--------------------------------------------------------------------------------

local gameMenuButton
local slotted -- what the last slot left: { anchor, anchorY, height, moved = { [button] = y } }

local function FindAnchor()
	local fallback
	for button in GameMenuFrame.buttonPool:EnumerateActive() do
		local text = button:GetText()
		if text == ADDONS then return button end
		if text == GAMEMENU_OPTIONS then fallback = button end
	end
	return fallback
end

local function PointY(region)
	local _, _, _, _, y = region:GetPoint(1)
	return y
end

-- The menu is as our last slot left it (no Layout since): our button up, the frame's height and every anchor we
-- wrote (and the anchor button's) unchanged. Layout sets every button's anchor and the height afresh.
local function Slotted()
	if not (slotted and gameMenuButton:IsShown() and slotted.anchor:IsShown()) then return false end
	if math.abs((GameMenuFrame:GetHeight() or 0) - slotted.height) > 0.5 or PointY(slotted.anchor) ~= slotted.anchorY then return false end
	for button, y in pairs(slotted.moved) do
		if not button:IsShown() or PointY(button) ~= y then return false end
	end
	return true
end

local function SlotIntoGameMenu()
	if not db.gameMenuShown or InCombatLockdown() then
		gameMenuButton:Hide()
		slotted = nil
		return
	end
	if Slotted() then return end
	slotted = nil
	local anchor = FindAnchor()
	if not anchor then
		gameMenuButton:Hide()
		return
	end
	local width, height = anchor:GetSize()
	local anchorBottom = anchor:GetBottom()
	if not anchorBottom then return end

	local moved = {}
	for button in GameMenuFrame.buttonPool:EnumerateActive() do
		local top = button:GetTop()
		if button ~= anchor and top and top < anchorBottom + 2 then
			local point, relativeTo, relativePoint, x, y = button:GetPoint(1)
			if point then
				button:ClearAllPoints()
				button:SetPoint(point, relativeTo, relativePoint, x, (y or 0) - height)
				moved[button] = PointY(button)
			end
		end
	end
	gameMenuButton:SetSize(width, height)
	gameMenuButton:ClearAllPoints()
	gameMenuButton:SetPoint("TOP", anchor, "BOTTOM", 0, 0)
	gameMenuButton:Show()
	GameMenuFrame:SetHeight(GameMenuFrame:GetHeight() + height) -- Layout has just set the height afresh
	slotted = { anchor = anchor, anchorY = PointY(anchor), height = GameMenuFrame:GetHeight(), moved = moved }
end

local function Slot()
	local ok, err = pcall(SlotIntoGameMenu)
	if not ok then
		gameMenuButton:Hide()
		slotted = nil
		ns.HandleError(err)
		ns.Print("Game Menu button error: " .. tostring(err))
	end
end

-- A frame later, once Blizzard's pending Layout has run (it runs on the menu's next OnUpdate while IsDirty). A few
-- frames at most; nothing while the menu is closed.
local function SlotLater(tries)
	C_Timer.After(0, function()
		if not (gameMenuButton and GameMenuFrame:IsShown()) then return end
		local dirty = GameMenuFrame.IsDirty and GameMenuFrame:IsDirty()
		if dirty and (tries or 0) < 10 then SlotLater((tries or 0) + 1) return end
		Slot()
	end)
end

local function CreateGameMenuButton()
	if not (GameMenuFrame and GameMenuFrame.buttonPool and GameMenuFrame.Layout) then return end
	local ok, button = pcall(CreateFrame, "Button", nil, GameMenuFrame, "MainMenuFrameButtonTemplate")
	if not ok or not button then return end
	button:SetText("|cff2dc3e0Spookie|r|cffffffffUI|r")
	-- Without the layer below (in combat, no Return to Game button): the options open, the Game Menu stays.
	button:SetScript("OnClick", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPTION)
		OpenOptions()
	end)
	-- The Game Menu is closed by Blizzard's own Return to Game button, clicked in secure code by the player's click
	-- through our layer (Widgets.ClickLayer), then the options open (0.80.0: HideUIPanel(GameMenuFrame) from addon code
	-- ran the menu's OnHide under our taint).
	if ns.Widgets and ns.Widgets.ClickLayer then
		ns.Widgets.ClickLayer(button, {
			target = function()
				local close = GameMenuFrame.closeButton
				return type(close) == "table" and close.IsShown and close:IsShown() and close or nil
			end,
			after = function() OpenOptions() end,
		})
	end
	button:Hide()
	gameMenuButton = button
	-- Script hooks, not a hook on the Layout method (rulebook "hooksecurefunc on a Blizzard manager frame broke its own
	-- event handler"): OnShow runs after Blizzard's InitButtons + Layout; OnEvent re-inits and lays out a frame later.
	-- The hooks stay until /reload: with the row turned off they do nothing (no frame-later timer either).
	GameMenuFrame:HookScript("OnShow", function()
		if not db.gameMenuShown then return end
		Slot()
		SlotLater()
	end)
	GameMenuFrame:HookScript("OnEvent", function() if db.gameMenuShown then SlotLater() end end)
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	-- Each button is built (and the Game Menu hooked) the first time its row is on: with both off nothing of them
	-- exists (options audit 2026-10-18).
	if db.minimapShown and not minimapButton then minimapButton = CreateMinimapButton() end
	if minimapButton then minimapButton:SetShown(db.minimapShown) end
	if db.minimapShown then PlaceMinimapButton() end
	if db.gameMenuShown and not gameMenuButton then CreateGameMenuButton() end
	if gameMenuButton and not db.gameMenuShown then gameMenuButton:Hide() end
	if ns.Motion then
		local was = ns.Motion.reduced
		ns.Motion.reduced = db.reduceMotion and true or false
		-- glows and icon motion (UI/Glow.lua) stand still or move again at once
		if was ~= ns.Motion.reduced and ns.Glow then ns.Glow.Refresh() end
		-- the plate icons' time text: Flash / Pulse under N s become a plain colour (and back), restyled out of combat
		if was ~= ns.Motion.reduced and ns.PlateAuras and ns.PlateAuras.Changed then ns.PlateAuras.Changed() end
	end
	-- The options window's scale (UI/Panel.lua): from its top left corner, kept on the screen.
	if ns.Panel and ns.Panel.ApplyScale then ns.Panel.ApplyScale(true) end
	-- General > Moving: the open move mode follows (its Snap box; Edit Mode's door closes when In Edit Mode goes off).
	if ns.MoveMode and ns.MoveMode.SettingsChanged then ns.MoveMode.SettingsChanged() end
	-- General > Toasts: the toast area's place and growth (UI/Toasts.lua)
	if ns.Toasts then ns.Toasts.Refresh() end
	-- General > Toasts > Game alerts: Blizzard's alerts' place and size (UI/GameAlerts.lua)
	if ns.GameAlerts then ns.GameAlerts.Refresh() end
	-- General > Errors > Answer help checks (UI/Answer.lua): off registers nothing
	if ns.Answer then ns.Answer.Refresh(db.answerChecks) end
	-- General > BigWigs and Capping (UI/AddonProfiles.lua): off runs nothing
	if ns.AddonProfiles then ns.AddonProfiles.Refresh(db) end
end

ns.RegisterModule(MODULE_ID, {
	group = "SpookieUI",
	title = "General",
	defaults = { minimapShown = true, minimapAngle = 215, gameMenuShown = true, reduceMotion = false, windowScale = 100, afterUpdate = "chat",
		moveInEditMode = true, moveSnap = true,
		-- 0.97.6, the one toast area (UI/Toasts.lua): false = Blizzard's first alert spot; the same in every setup
		toastPoint = false, toastGrow = "up",
		-- 0.99.112: the toast area's size in percent (each toast in it); Blizzard's alerts (UI/GameAlerts.lua): "blizzard" /
		-- "toasts" (with SpookieUI's toasts: Spookie's setup, the user's wish 2026-11-14) / "own" (alertsPoint), their size
		toastScale = 100, gameAlerts = "toasts", alertsPoint = false, alertsScale = 100,
		-- 0.99.60, the keybind mode's box (UI/KeybindMode.lua): false = centred over the bars; its centre once dragged
		keybindPoint = false,
		-- 0.99.110, help check answers (UI/Answer.lua): on in every setup (the user's decision 2026-11-14), so a friend can
		-- see which version runs and whether SpookieUI had errors, and help
		answerChecks = true,
		-- 2026-12-17, Spookie's BigWigs and Capping settings (UI/AddonProfiles.lua): on in Spookie's setup and Quality of life
		addonProfiles = true },
	-- What a fresh install gets instead: nothing said after an update (UI/WhatsNew.lua); the move mode (UI/MoveMode.lua)
	-- neither opens with Blizzard's Edit Mode nor snaps (wave 7: a new setting is on in Spookie's setup, off otherwise).
	-- Spookie's BigWigs and Capping settings are on here too since 0.99.570 (the user 2026-12-19: "..." - a friend's fresh install had Capping unlocked in the middle): SpookieUI's own copies start empty and his
	-- settings go into a profile of their own, so nothing of the player's is lost. No Migrations.DefaultChanged on
	-- purpose: players who never set it themselves get it on too.
	neutral = { afterUpdate = "off", moveInEditMode = false, moveSnap = false, gameAlerts = "blizzard" },
	-- Quality of life: Spookie's BigWigs and Capping settings are on there too (a new feature comes on, the user 2026-12-09)
	qolDefaults = { addonProfiles = true },
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults): the alerts' own place.
	blizzard = { gameAlerts = "blizzard" },
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- The options window's sizes (a dropdown, so nothing moves under the pointer while choosing).
local SCALES = {}
for _, percent in ipairs({ 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150, 175, 200 }) do SCALES[#SCALES + 1] = { value = percent, label = percent .. "%" } end

ns.modules[MODULE_ID].page = {
	noReset = true,
	footer = "Reload is in the window's header  ·  /spookie opens this window",
	sections = {
		{ title = "Open the options", options = {
			{ key = "minimapShown", label = "Minimap button", type = "check" },
			{ key = "gameMenuShown", label = "Game Menu button", type = "check" },
		} },
		{ title = "Window", side = true, options = {
			{ key = "reduceMotion", label = "Reduce motion", type = "check", tip = "Everything SpookieUI draws stands still: windows, bars, plate icons, glows and the map line. It wins over each page's own motion choices." },
			{ key = "windowScale", label = "Scale", type = "select", width = 120, choices = SCALES,
				tip = "The size of this window. It stays on the screen: a size that would not fit is made smaller." },
		} },
		-- The one move mode (UI/MoveMode.lua): opened by Move in the header, a page's Shift-click on Move, /spookie move.
		{ title = "Moving", search = "move mode edit mode unlock drag place position snap grid elements", options = {
			{ key = "moveInEditMode", label = "In Edit Mode", type = "check",
				tip = "SpookieUI's elements can be moved in Blizzard's Edit Mode too, beside its own." },
			{ key = "moveSnap", label = "Snap", type = "check",
				tip = "A dragged element lines up with the screen's center and the other elements' edges when it comes close." },
		} },
		{ title = "Updates", side = true, options = {
			{ key = "afterUpdate", label = "After an update", type = "choice", choices = {
				{ value = "chat", label = "Chat line" }, { value = "page", label = "Open page" }, { value = "off", label = "Off" },
			}, tip = "The first time you log in after SpookieUI was updated: one line in the chat, or this window opens on What's new (out of combat). Once per version." },
		} },
		-- The one toast area (UI/Toasts.lua): where SpookieUI's own toasts pop up; each toast's switch stays on its page.
		{ title = "Toasts", search = "toast toasts alert alerts pop up stack place position move grow level-up drop rare notice", options = {
			{ label = "Toast area", type = "button", text = "Move", onClick = function() if ns.Toasts then ns.Toasts.Move() end end,
				enabledIf = function() return not InCombatLockdown() end,
				note = function() return ns.Toasts and ns.Toasts.PlaceNote() or "" end,
				notes = function() return ns.Toasts and ns.Toasts.PLACE_NOTES end,
				reset = function() if ns.Toasts then ns.Toasts.Reset() end end, -- the row's Reset button (UI/Panel.lua)
				tip = "Where SpookieUI's own toasts pop up: the level-up toast, drop alerts, the rare alert and the Library Books notices. Move shows a sample of each one that is on; Reset puts the area back above Blizzard's alerts. Where the game's own alerts show is Game alerts' choice, below." },
			{ key = "toastGrow", label = "Grow", type = "choice", choices = { { value = "up", label = "Up" }, { value = "down", label = "Down" } },
				tip = "The newest toast pops up at the area. Up: the older ones move up. Down: they move down, for an area near the top of the screen." },
			-- 0.99.112 (UI/Toasts.lua; the move mode's element dialog shows the same setting)
			{ key = "toastScale", label = "Toast size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				tip = "How big SpookieUI's toasts are in the area. They grow and shrink from the area's place." },
			-- 0.99.112, Blizzard's own alerts - loot won, achievements and the like (UI/GameAlerts.lua)
			{ key = "gameAlerts", label = "Game alerts", type = "choice", choices = {
				{ value = "blizzard", label = "Blizzard's place" }, { value = "toasts", label = "With SpookieUI's toasts" }, { value = "own", label = "My own place" } },
				tip = "The game's own alerts: loot you won, achievements, new pets and mounts. With SpookieUI's toasts: beside the toast area, on the side toward the middle of the screen, so the two never cover each other; lowered if needed so two alerts fit under the top of the screen, and at Blizzard's place when neither side has room. My own place: where you drag them with Move." },
			{ label = "Game alerts place", type = "button", text = "Move", onClick = function() if ns.GameAlerts then ns.GameAlerts.Move() end end,
				enabledIf = function() return not InCombatLockdown() end,
				note = function() return ns.GameAlerts and ns.GameAlerts.PlaceNote() or "" end,
				notes = function() return ns.GameAlerts and ns.GameAlerts.PLACE_NOTES end,
				reset = function() if ns.GameAlerts then ns.GameAlerts.Reset() end end, -- the row's Reset button (UI/Panel.lua)
				tip = "Move shows a sample alert to drag; dropping it makes it your own place. Reset puts the game's alerts back where Blizzard has them." },
			{ key = "alertsScale", label = "Game alerts size", type = "slider", min = 50, max = 200, step = 5, unit = "%",
				tip = "How big the game's own alerts are, wherever they show." },
		} },
		-- The setup and Original UI moved to the Profiles page's Your UI (0.99.18).
		{ title = "Errors", side = true, options = {
			{ label = "Errors this session", type = "button", text = "Show", tip = "The errors caught this session, as text to copy. /spookie errors does the same.", onClick = function() if ns.ShowErrors then ns.ShowErrors() end end },
			{ key = "answerChecks", label = "Answer help checks", type = "check",
				tip = "Your group, guild and friends can see your SpookieUI version, class, level and SpookieUI's own errors this session, so they can help you. Nothing else is shared." },
		} },
		-- Spookie's BigWigs and Capping settings (UI/AddonProfiles.lua, 2026-12-17)
		{ title = "BigWigs and Capping", side = true, search = "boss timers battleground timers raid profile import settings", options = {
			{ key = "addonProfiles", label = "Spookie's settings", type = "check",
				tip = "Spookie's own settings for these two addons, in a profile of their own called Spookie. Your own profiles stay as they were. BigWigs asks once before it takes them." },
			{ label = "Settings again", type = "button", text = "Apply", onClick = function() if ns.AddonProfiles then ns.AddonProfiles.ApplyAgain() end end,
				enabledIf = function() return ns.AddonProfiles and ns.AddonProfiles.Enabled() or false end,
				note = function() return ns.AddonProfiles and ns.AddonProfiles.Note() or "" end,
				tip = "Puts this character on the Spookie profile again, with Spookie's settings as they are now." },
		} },
		{ title = "Simulator", options = {
			{ label = "Gear and talents", type = "button", text = "Export", tip = "This character's gear, talents and professions as text for the WoW Forever sim's Import > Addon. /spookie export does the same.", onClick = function() if ns.SimExport then ns.SimExport.Show() end end },
		} },
	},
}
