-- Action bars > Bars > Extra bars (0.99.190; the user 2026-11-22: "..."):
-- Bar 9 to Bar 12, twelve action buttons each, every bar switched on by its own check. Each bar has its own Size, Buttons per row, Padding, Empty slots, Style (Blizzard / Clean),
-- Show on mouseover and Opacity (the user 2026-11-24; the first four in the move mode dialog). Size is a % of
-- Action Bar 2's button size and padding (read, never written), starts beside Blizzard's bars 1-3 (bars 9-10 left, 11-12
-- right, two rows of six; docs/mockups/actionbars-9-12-2026-11-22.md section 5) and moves in SpookieUI's move mode
-- (UI/MoveMode.lua). All four off: nothing is built and no event is registered (docs/harness/offfree.lua).
--
-- Slots: the action slots of the bonus-bar pages 7-10, which no Blizzard bar shows for a class without paging forms:
--   Bar 9 = page 10 = slots 109-120, Bar 10 = page 9 = 97-108, Bar 11 = page 8 = 85-96, Bar 12 = page 7 = 73-84
--   (slot = (page - 1) * 12 + button, SecureActionButtonMixin:CalculateAction in Blizzard_FrameXML/SecureTemplates.lua).
--
-- Which bars a character can use (the rule). A page is taken when the main bar pages to it in a form: while
-- C_ActionBar.HasBonusActionBar() Blizzard's ActionBarController.lua sets MainActionBar's actionpage to
-- C_ActionBar.GetBonusBarIndex(), the page 6 + C_ActionBar.GetBonusBarOffset() (offsets 1-4 = pages 7-10). So:
--   1. the game: the offset is read whenever the form changes while a bar is on (UPDATE_BONUS_ACTIONBAR,
--      UPDATE_SHAPESHIFT_FORM) and when the options page draws; every page it ever named is kept per character
--      (db.extraBarPages, a record - ns.RECORDS), so a form seen once keeps its bar taken;
--   2. before a form is seen (a level 5 warrior without Defensive Stance yet) the classic paging stands in for the three
--      classes whose forms page: warrior stances 7-9 (Battle, Defensive, Berserker), druid forms 7-10 (Cat, Prowl, Bear,
--      Moonkin), rogue Stealth 7. Any other form Forever pages (priest Shadowform, if it does) is caught by 1.
-- A taken bar's check is greyed with a tooltip saying why; a shown bar whose page becomes taken is put away (after combat).
--
-- Buttons: SecureActionButtonTemplate CheckButtons (type "action", action = the slot), the art of ActionButtonTemplate.xml
-- built by hand, and our own redraw from C_ActionBar on our own event frame. Why not Blizzard's templates:
--   * ActionBarButtonTemplate (Blizzard_ActionBar/Mainline/ActionButtonTemplate.xml:189) runs ActionBarActionButtonMixin:
--     OnLoad, which puts the button into Blizzard's shared ActionBarButtonEventsFrame.frames (Shared/ActionButton.lua:469)
--     and later into ActionBarActionEventsFrame.frames and the range / usable watcher tables (:580, :966-967) - entries
--     written from our execution, which every Blizzard action button event then walks with pairs (rulebook "Never write
--     into Blizzard's shared tables", "Action slots"). Its drag (OnDragStart -> PickupAction(self.action), :1429) reads a
--     field our CreateFrame wrote, so the pickup and Blizzard's ACTIONBAR_SLOT_CHANGED handlers inside it run tainted.
--   * ActionButtonTemplate alone brings FlyoutButtonTemplate's OnClick, which replaces the secure click (PetBar.lua, 0.57.0).
--   * Drag and drop run in the restricted environment, never in our Lua: SecureHandlerWrapScript on OnDragStart and
--     OnReceiveDrag with the bar as header (SecureHandlerBaseTemplate). The snippet returns "action", slot and Blizzard's
--     Wrapped_Drag -> PickupAny -> PickupAction picks up or swaps securely (Blizzard_RestrictedAddOnEnvironment/
--     SecureHandlers.lua:128-160, 353-375). Lock Action Bars: no pickup while the "locked" attribute (the cvar
--     lockActionBars, written out of combat) is set unless the Pick Up Action key is held - IsModifiedClick("PICKUPACTION"),
--     a restricted-environment function (RestrictedEnvironment.lua:89) - as ActionBarActionButtonMixin:OnDragStart decides.
--     A click with something on the cursor places it: SECURE_ACTIONS.action -> UseAction (SecureTemplates.lua:341).
--   * Clicks: "AnyUp" and "AnyDown" with useOnKeyDown false (rulebook "Secure action buttons must register for clicks up
--     AND down"): one action per press, on the release - as Blizzard's buttons act for the mouse (TriggerSecureClick).
--   * Every event is noted in an upvalue table and worked on in the next frame (rulebook "Events fired inside a secure
--     call"): ACTIONBAR_SLOT_CHANGED and the grid events are sent inside PickupAction, with Blizzard's handlers.
--   * Build, show, hide, place, size and attributes out of combat only; a change asked for in combat waits for
--     PLAYER_REGEN_ENABLED. Empty slots show and hide by alpha (allowed in combat). Cooldowns from the engine's duration
--     object (secret times stay inside), as the classic spellbook does.

local _, ns = ...

local MODULE_ID = "extraBars"
local Guard = ns.Guard("extra bars")
local issecretvalue = issecretvalue or function() return false end
local Call, Plain = ns.Call, ns.Plain
local db

local NUM_BUTTONS = 12
local PER_ROW = 6
local BUTTON_SIZE = 45 -- ActionButtonTemplate.xml
local MIN_GAP = 2 -- ActionBarMixin.minButtonPadding
local RANGE_TEXT = RANGE_INDICATOR or "\226\151\143" -- ActionButton.lua:2, the dot of an unbound button out of range
local HOTKEY_COLOR = { 0.8, 0.8, 0.8 } -- ACTIONBAR_HOTKEY_FONT_COLOR_CODE |cffcccccc
local OUT_OF_RANGE = { 1, 0.125, 0.125 } -- RED_FONT_COLOR_CODE |cffff2020

-- n: the bar's number (its name everywhere the player sees it); page: the bonus-bar page it shows; default: its place
-- until moved, the BOTTOM point from the screen's bottom in UIParent units (mockup section 5).
local BARS = {
	{ n = 9, page = 10, default = { -387, 202 } },
	{ n = 10, page = 9, default = { -387, 112 } },
	{ n = 11, page = 8, default = { 387, 202 } },
	{ n = 12, page = 7, default = { 387, 112 } },
}
for _, bar in ipairs(BARS) do
	bar.first = (bar.page - 1) * NUM_BUTTONS + 1
	bar.key, bar.pointKey = "bar" .. bar.n, "point" .. bar.n
end

-- The classic paging of the classes whose forms page the main bar (rule 2 in the header): page -> true.
local CLASS_PAGES = {
	WARRIOR = { pages = { [7] = true, [8] = true, [9] = true }, why = "Warrior stances use this bar." },
	DRUID = { pages = { [7] = true, [8] = true, [9] = true, [10] = true }, why = "Druid forms use this bar." },
	ROGUE = { pages = { [7] = true }, why = "Stealth uses this bar." },
}
local FORM_WHY = "One of your forms uses this bar."

local function ButtonName(n, i) return "SpookieUIBar" .. n .. "Button" .. i end

-- Key Bindings: a header per bar and a CLICK binding per button (Bindings.xml), named here.
for _, bar in ipairs(BARS) do
	_G["BINDING_HEADER_SPOOKIEUI_BAR" .. bar.n] = "Action Bar " .. bar.n
	for i = 1, NUM_BUTTONS do
		_G["BINDING_NAME_CLICK " .. ButtonName(bar.n, i) .. ":LeftButton"] = "Button " .. i
	end
end

local holders, buttons = {}, {} -- [n] = the bar's frame; [n] = { its 12 buttons }
local active = false   -- a bar is shown: the events are registered
local pending = false  -- secure work asked for in combat, done at PLAYER_REGEN_ENABLED
local gridShown = false -- something placeable is on the cursor (ACTIONBAR_SHOWGRID / HIDEGRID)
local alwaysShow = false -- Action Bar 2's "Always Show Buttons", read at each layout
local sampling = {}    -- [n] = true while the move mode shows bar n (its empty slots too)
local rangeOn = {}     -- [n] = true while bar n's slots have the engine's range check
local range = {}       -- [slot] = true in range, false out of range; nil when no check was made

local function InCombat() return InCombatLockdown() and true or false end

local function Positive(value)
	value = Plain(value, "number")
	if value and value > 0 and value < math.huge then return value end
	return nil
end

--------------------------------------------------------------------------------
-- Which bars this character can use
--------------------------------------------------------------------------------

-- The pages the game paged this character's main bar to (read only: nil before any).
local function SeenPages()
	local all = db and db.extraBarPages
	local own = type(all) == "table" and all[ns.CharacterKey()]
	return type(own) == "table" and own or nil
end

-- The page the main bar shows for the form the character is in now, or nil (no paging form).
local function FormPage()
	local offset = Plain(Call(C_ActionBar and C_ActionBar.GetBonusBarOffset), "number")
	if offset and offset >= 1 and offset <= 4 then return 6 + offset end
	return nil
end

-- Why bar cannot be used by this character, or nil when it can.
local function TakenWhy(bar)
	local _, class = UnitClass("player")
	local own = CLASS_PAGES[class]
	if own and own.pages[bar.page] then return own.why end
	local seen = SeenPages()
	if (seen and seen[bar.page]) or FormPage() == bar.page then return FORM_WHY end
	return nil
end

local function Wanted(bar)
	return db ~= nil and db[bar.key] == true and TakenWhy(bar) == nil
end

--------------------------------------------------------------------------------
-- Drawing (any time: nothing protected)
--------------------------------------------------------------------------------

local function Shows(value) return type(value) == "string" or type(value) == "number" or issecretvalue(value) end

local function UpdateHotkey(button)
	local key = GetBindingKey(button.commandName)
	local text = (type(key) == "string" and key ~= "") and GetBindingText(key, true) or ""
	button.noKey = text == ""
	button.HotKey:SetText(button.noKey and RANGE_TEXT or text)
	button.HotKey:SetShown(not button.noKey)
end

-- ActionButton_UpdateRangeIndicator: a bound key turns red out of range; an unbound button shows the red dot then.
local function UpdateRange(button)
	local inRange = range[button.slot]
	local hotkey = button.HotKey
	if button.noKey then hotkey:SetShown(button.hasAction and inRange ~= nil) end
	local color = inRange == false and OUT_OF_RANGE or HOTKEY_COLOR
	hotkey:SetVertexColor(color[1], color[2], color[3])
end

local function UpdateUsable(button)
	local icon = button.icon
	if not button.hasAction then icon:SetVertexColor(1, 1, 1) return end
	local usable, noMana = Call(C_ActionBar.IsUsableAction, button.slot)
	if Plain(usable, "boolean") then icon:SetVertexColor(1, 1, 1)
	elseif Plain(noMana, "boolean") then icon:SetVertexColor(0.5, 0.5, 1)
	else icon:SetVertexColor(0.4, 0.4, 0.4) end
end

local function UpdateState(button)
	local slot = button.slot
	local on = button.hasAction and (Plain(Call(C_ActionBar.IsCurrentAction, slot), "boolean") or Plain(Call(C_ActionBar.IsAutoRepeatAction, slot), "boolean"))
	button:SetChecked(on and true or false)
end

-- The swipe: the engine's duration object when the cooldown runs (isActive is never secret), else cleared.
local function UpdateCooldown(button)
	local cooldown = button.cooldown
	if button.hasAction then
		local info = Call(C_ActionBar.GetActionCooldown, button.slot)
		local isActive = type(info) == "table" and Plain(info.isActive, "boolean")
		if isActive ~= false then
			local duration = Call(C_ActionBar.GetActionCooldownDuration, button.slot)
			if type(duration) ~= "nil" and not issecretvalue(duration) and cooldown.SetCooldownFromDurationObject
				and pcall(cooldown.SetCooldownFromDurationObject, cooldown, duration, true) then
				return
			end
			local start, length = type(info) == "table" and Plain(info.startTime, "number"), type(info) == "table" and Plain(info.duration, "number")
			if start and length and length > 0 then
				cooldown:SetCooldown(start, length, Plain(info.modRate, "number") or 1)
				return
			end
		end
	end
	cooldown:Clear()
end

-- An empty slot shows while something placeable is on the cursor, with Action Bar 2's Always Show Buttons, and in the
-- move mode; else it is drawn at alpha 0 (it still takes a drop, as Blizzard's grid does).
-- Empty slots, per bar (the user 2026-11-24): "auto" as Action Bar 2's Always Show Buttons, "show", "hide".
local function EmptyShown(n)
	local mode = db and db["empty" .. n] or "auto"
	if mode == "show" then return true end
	if mode == "hide" then return false end
	return alwaysShow
end

local function UpdateAlpha(button, n)
	button:SetAlpha((button.hasAction or gridShown or EmptyShown(n) or sampling[n]) and 1 or 0)
end

-- Show on mouseover (per bar): the whole bar at 0 until the mouse is over one of its buttons; whole while something
-- is on the cursor or the move mode shows it. Alpha only, so it works in combat too.
local hovered = {}
local function FadeBar(n)
	local holder = holders[n]
	if not holder then return end
	local opacity = (db and tonumber(db["alpha" .. n]) or 100) / 100
	local hidden = db and db["mouseover" .. n] and not (hovered[n] or gridShown or sampling[n])
	holder:SetAlpha(hidden and 0 or opacity)
end

-- The look (per bar): "blizzard" (the game's frame art) or "clean" (a square cropped icon in a thin black edge).
local function StyleButton(button, clean)
	if button.styledClean == clean then return end
	button.styledClean = clean
	local normal = button:GetNormalTexture()
	if normal then normal:SetAlpha(clean and 0 or 1) end
	if button.slotArt then button.slotArt:SetShown(not clean) end
	button.cleanBg:SetShown(clean)
	for _, t in ipairs(button.cleanEdge) do t:SetShown(clean) end
	if button.mask then
		if clean then button.icon:RemoveMaskTexture(button.mask) else button.icon:AddMaskTexture(button.mask) end
	end
	button.icon:ClearAllPoints()
	if clean then
		button.icon:SetPoint("TOPLEFT", 1, -1)
		button.icon:SetPoint("BOTTOMRIGHT", -1, 1)
		button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	else
		button.icon:SetAllPoints()
		button.icon:SetTexCoord(0, 1, 0, 1)
	end
end

local function Update(button, n)
	local slot = button.slot
	local has = Plain(Call(C_ActionBar.HasAction, slot), "boolean") == true
	button.hasAction = has
	local texture = has and Call(C_ActionBar.GetActionTexture, slot)
	if has and Shows(texture) then
		button.icon:SetTexture(texture)
		button.icon:Show()
	else
		button.icon:Hide()
	end
	local count = has and Call(C_ActionBar.GetActionDisplayCount, slot)
	button.Count:SetText(has and Shows(count) and count or "")
	local text = has and Plain(Call(C_ActionBar.UsesActionText, slot), "boolean") and Call(C_ActionBar.GetActionText, slot)
	button.Name:SetText(has and Shows(text) and text or "")
	-- Blizzard's green border on an equipped item
	local equipped = has and Plain(Call(C_ActionBar.IsEquippedAction, slot), "boolean")
	button.Border:SetShown(equipped and true or false)
	UpdateUsable(button)
	UpdateState(button)
	UpdateCooldown(button)
	UpdateRange(button)
	UpdateAlpha(button, n)
end

-- what: "full" | "cooldown" | "usable" | "state" | "range" | "alpha" | "keys"; only the bars that are shown.
local PARTS = { cooldown = UpdateCooldown, usable = UpdateUsable, state = UpdateState, range = UpdateRange, keys = UpdateHotkey }
local function Redraw(what)
	for _, bar in ipairs(BARS) do
		local holder = holders[bar.n]
		if holder and holder:IsShown() then
			for _, button in ipairs(buttons[bar.n]) do
				if what == "full" then Update(button, bar.n)
				elseif what == "alpha" then UpdateAlpha(button, bar.n)
				else PARTS[what](button) end
			end
			if what == "alpha" then FadeBar(bar.n) end
		end
	end
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

local function ButtonEnter(button)
	if button.barN and db and db["mouseover" .. button.barN] then
		hovered[button.barN] = true
		FadeBar(button.barN)
	end
	if not (button.hasAction and GameTooltip) then return end
	if GetCVar("UberTooltips") == "1" and GameTooltip_SetDefaultAnchor then
		GameTooltip_SetDefaultAnchor(GameTooltip, button)
	else
		GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	end
	if not GameTooltip:SetAction(button.slot) then GameTooltip:Hide() end
end

local function ButtonLeave(button)
	if button and button.barN and hovered[button.barN] then
		hovered[button.barN] = nil
		FadeBar(button.barN)
	end
	if GameTooltip then GameTooltip:Hide() end
end

-- The CheckButton toggled its own checked state on the click: put it right (Blizzard's PostClick, UpdateState).
local function ButtonPostClick(button)
	UpdateState(button)
end

-- The restricted snippets (see the header). self is the button's handle; kind is GetCursorInfo()'s first value.
local DRAG_START = [[
	if self:GetAttribute("locked") and not IsModifiedClick("PICKUPACTION") then return false end
	return "action", self:GetAttribute("action")
]]
local RECEIVE_DRAG = [[
	if kind then return "action", self:GetAttribute("action") end
	return false
]]

-- ActionButtonTemplate.xml's parts, by hand (sizes and atlases from there; MultiBar buttons draw the slot art).
local function BuildArt(button)
	local icon = button:CreateTexture(nil, "BACKGROUND", nil, 0)
	icon:SetAllPoints()
	button.icon = icon
	if button.CreateMaskTexture then
		local mask = button:CreateMaskTexture()
		mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
		button.mask = mask
	end
	local slotArt = button:CreateTexture(nil, "BACKGROUND", nil, -1)
	slotArt:SetAtlas("ui-hud-actionbar-iconframe-slot")
	slotArt:SetAllPoints()
	button.slotArt = slotArt
	-- The Clean style's square: a 1-unit black edge round the cropped icon (and a dark empty slot).
	local cleanBg = button:CreateTexture(nil, "BACKGROUND", nil, -2)
	cleanBg:SetColorTexture(0, 0, 0, 0.6)
	cleanBg:SetAllPoints()
	cleanBg:Hide()
	button.cleanBg = cleanBg
	local cleanEdge = {}
	for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil, 1 }, { "TOPLEFT", "BOTTOMLEFT", 1 }, { "TOPRIGHT", "BOTTOMRIGHT", 1 } }) do
		local t = button:CreateTexture(nil, "OVERLAY", nil, 1)
		t:SetColorTexture(0, 0, 0, 1)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetWidth(1) else t:SetHeight(1) end
		t:Hide()
		cleanEdge[i] = t
	end
	button.cleanEdge = cleanEdge
	button:SetNormalAtlas("UI-HUD-ActionBar-IconFrame")
	button:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-Down")
	button:SetHighlightAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	-- A CheckButton has no SetCheckedAtlas (PetBar.lua, 2026-10-05).
	local checked = button:CreateTexture(nil, "OVERLAY")
	checked:SetAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	checked:SetBlendMode("ADD")
	button:SetCheckedTexture(checked)
	for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetCheckedTexture" }) do
		local texture = button[getter](button)
		if texture then
			texture:ClearAllPoints()
			texture:SetPoint("TOPLEFT")
			texture:SetSize(46, 45)
			if getter == "GetNormalTexture" or getter == "GetPushedTexture" then texture:SetDrawLayer("OVERLAY") end
		end
	end
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetAtlas("UI-HUD-ActionBar-IconFrame-Border", true)
	border:SetPoint("TOPLEFT")
	border:SetVertexColor(0, 1, 0, 0.5)
	border:Hide()
	button.Border = border
	local name = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmallOutline")
	name:SetSize(36, 10)
	name:SetPoint("BOTTOM", 0, 2)
	button.Name = name
	local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	cooldown:SetPoint("TOPLEFT", icon, "TOPLEFT", 3, -3)
	cooldown:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -3, 3)
	cooldown:SetSwipeColor(0, 0, 0, 0.64)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	button.cooldown = cooldown
	-- The key and the count above the swipe (Blizzard's TextOverlayContainer): one level over the cooldown frame.
	local overlay = CreateFrame("Frame", nil, button)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(cooldown:GetFrameLevel() + 1)
	local hotkey = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmallGray")
	hotkey:SetSize(BUTTON_SIZE - 8, 10)
	hotkey:SetJustifyH("RIGHT")
	hotkey:SetPoint("TOPRIGHT", -4, -5)
	button.HotKey = hotkey
	local count = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	count:SetJustifyH("RIGHT")
	count:SetPoint("BOTTOMRIGHT", -5, 5)
	button.Count = count
end

local function NewButton(bar, holder, i)
	local button = CreateFrame("CheckButton", ButtonName(bar.n, i), holder, "SecureActionButtonTemplate")
	button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
	BuildArt(button)
	button.slot = bar.first + i - 1
	button.barN = bar.n
	button.commandName = "CLICK " .. button:GetName() .. ":LeftButton" -- Bindings.xml
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:RegisterForDrag("LeftButton", "RightButton")
	button:SetAttribute("type", "action")
	button:SetAttribute("action", button.slot)
	button:SetAttribute("useOnKeyDown", false)
	-- self, focus and mouseover casting by Blizzard's settings, as ActionBarActionButtonMixin:OnLoad sets them
	button:SetAttribute("checkselfcast", true)
	button:SetAttribute("checkfocuscast", true)
	button:SetAttribute("checkmouseovercast", true)
	button:SetScript("OnEnter", Guard(ButtonEnter))
	button:SetScript("OnLeave", Guard(ButtonLeave))
	button:SetScript("PostClick", Guard(ButtonPostClick))
	if type(SecureHandlerWrapScript) == "function" then
		SecureHandlerWrapScript(button, "OnDragStart", holder, DRAG_START)
		SecureHandlerWrapScript(button, "OnReceiveDrag", holder, RECEIVE_DRAG)
		button.dragWrapped = true
	end
	return button
end

-- Out of combat only (Apply): the bar's frame, the header of its buttons' drag snippets, and its 12 buttons.
local function Build(bar)
	local holder = CreateFrame("Frame", "SpookieUIBar" .. bar.n, UIParent, "SecureHandlerBaseTemplate")
	holder:SetSize(BUTTON_SIZE, BUTTON_SIZE)
	holder:SetClampedToScreen(true)
	holder:SetMovable(true) -- the move mode drags it (StartMoving, out of combat)
	holder:Hide()
	holders[bar.n] = holder
	local list = {}
	for i = 1, NUM_BUTTONS do list[i] = NewButton(bar, holder, i) end
	buttons[bar.n] = list
	return holder
end

--------------------------------------------------------------------------------
-- Layout and arming (out of combat only)
--------------------------------------------------------------------------------

-- Action Bar 2's buttons as the game draws them now (Edit Mode's icon size scales them): our scale, and its padding
-- in our units. Read only; 100 % and the least padding when it cannot be read.
local function Metrics()
	local parent = Positive(UIParent:GetEffectiveScale()) or 1
	local scale = 1
	local ref = _G.MultiBarBottomLeftButton1
	if type(ref) == "table" and type(ref.GetEffectiveScale) == "function" and not (ref.IsForbidden and ref:IsForbidden()) then
		local s, w = Positive(Call(ref.GetEffectiveScale, ref)), Positive((Call(ref.GetWidth, ref)))
		if s and w then scale = s / parent * w / BUTTON_SIZE end
	end
	scale = math.max(0.5, math.min(2, scale))
	local gap = MIN_GAP
	local bar = _G.MultiBarBottomLeft
	if type(bar) == "table" then
		local pad, s = Plain(rawget(bar, "buttonPadding"), "number"), Positive(Call(bar.GetEffectiveScale, bar))
		if pad and s then gap = math.max(MIN_GAP, pad) * s / parent / scale end
		local settings = Enum and Enum.EditModeActionBarSetting
		local setting = type(settings) == "table" and Plain(settings.AlwaysShowButtons, "number")
		alwaysShow = setting ~= nil and type(bar.GetSettingValueBool) == "function" and Call(bar.GetSettingValueBool, bar, setting) == true
	end
	return scale, gap
end

-- Per bar (the user 2026-11-24, set in the move mode's dialog or on the page): Size (% of Action Bar 2's), Buttons
-- per row (1-12), Padding (units; "auto" = Action Bar 2's), Style; empty slots and mouseover in UpdateAlpha / FadeBar.
local function Layout(bar, scale, gap)
	local holder = holders[bar.n]
	scale = scale * (tonumber(db["size" .. bar.n]) or 100) / 100
	local ownGap = tonumber(db["gap" .. bar.n])
	if ownGap and ownGap >= 0 then gap = ownGap end
	local perRow = math.max(1, math.min(NUM_BUTTONS, math.floor(tonumber(db["perRow" .. bar.n]) or PER_ROW)))
	local rows = math.ceil(NUM_BUTTONS / perRow)
	holder:SetScale(scale)
	holder:SetSize(perRow * BUTTON_SIZE + (perRow - 1) * gap, rows * BUTTON_SIZE + (rows - 1) * gap)
	holder:ClearAllPoints()
	local point = db[bar.pointKey]
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
		holder:SetPoint("CENTER", UIParent, "CENTER", point[1] / scale, point[2] / scale)
	else
		holder:SetPoint("BOTTOM", UIParent, "BOTTOM", bar.default[1] / scale, bar.default[2] / scale)
	end
	local step = BUTTON_SIZE + gap
	local clean = db["style" .. bar.n] == "clean"
	for i, button in ipairs(buttons[bar.n]) do
		local row, col = math.floor((i - 1) / perRow), (i - 1) % perRow
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", holder, "TOPLEFT", col * step, -row * step)
		StyleButton(button, clean)
		UpdateAlpha(button, bar.n)
	end
	FadeBar(bar.n)
	local locked = Call(GetCVarBool, "lockActionBars") and true or false
	local numbers = Call(GetCVarBool, "countdownForCooldowns") and true or false
	for _, button in ipairs(buttons[bar.n]) do
		button:SetAttribute("locked", locked)
		button.cooldown:SetHideCountdownNumbers(not numbers)
	end
end

-- The engine's range check for a bar's slots (ACTION_RANGE_CHECK_UPDATE), on while the bar is shown.
local function RangeCheck(bar, on)
	if (rangeOn[bar.n] or false) == on then return end
	rangeOn[bar.n] = on or nil
	for slot = bar.first, bar.first + NUM_BUTTONS - 1 do
		Call(C_ActionBar.EnableActionRangeCheck, slot, on)
		if not on then range[slot] = nil end
	end
end

local events = CreateFrame("Frame")
local EVENTS = { "ACTIONBAR_SLOT_CHANGED", "SPELLS_CHANGED", "BAG_UPDATE_DELAYED", "ACTIONBAR_UPDATE_COOLDOWN",
	"SPELL_UPDATE_CHARGES", "ACTIONBAR_UPDATE_USABLE", "ACTION_USABLE_CHANGED", "ACTIONBAR_UPDATE_STATE",
	"PLAYER_ENTER_COMBAT", "PLAYER_LEAVE_COMBAT", "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL",
	"ACTION_RANGE_CHECK_UPDATE", "ACTIONBAR_SHOWGRID", "ACTIONBAR_HIDEGRID", "UPDATE_SHAPESHIFT_FORM",
	"UPDATE_BONUS_ACTIONBAR", "UPDATE_BINDINGS", "CVAR_UPDATE", "EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED",
	"DISPLAY_SIZE_CHANGED", "PLAYER_REGEN_ENABLED" }

local function SetEvents(on, regen)
	for _, event in ipairs(EVENTS) do
		local want = on or (regen and event == "PLAYER_REGEN_ENABLED")
		if want and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
end

-- Everything protected: which bars exist and show, their place, size and lock. In combat it waits for its end.
local function Apply()
	if not db then return end
	if InCombat() then
		local needed = false
		for _, bar in ipairs(BARS) do
			if holders[bar.n] or Wanted(bar) then needed = true end
		end
		if needed then
			pending = true
			SetEvents(active, true)
		end
		return
	end
	pending = false
	local any, scale, gap = false, nil, nil
	for _, bar in ipairs(BARS) do
		local want = Wanted(bar)
		if want and not holders[bar.n] then Build(bar) end
		local holder = holders[bar.n]
		if holder then
			if want then
				if not scale then scale, gap = Metrics() end
				Layout(bar, scale, gap)
				holder:Show()
			else
				holder:Hide()
			end
			RangeCheck(bar, want)
		end
		any = any or want
	end
	active = any
	SetEvents(any)
	if any then
		Redraw("keys")
		Redraw("full")
	end
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

-- What each event redraws; "bonus" reads the form's page, "layout" and "cvars" re-arm (out of combat).
local KIND = {
	ACTIONBAR_SLOT_CHANGED = "full", SPELLS_CHANGED = "full", BAG_UPDATE_DELAYED = "full",
	ACTIONBAR_UPDATE_COOLDOWN = "cooldown", SPELL_UPDATE_CHARGES = "cooldown",
	ACTIONBAR_UPDATE_USABLE = "usable", ACTION_USABLE_CHANGED = "usable",
	ACTIONBAR_UPDATE_STATE = "state", PLAYER_ENTER_COMBAT = "state", PLAYER_LEAVE_COMBAT = "state",
	START_AUTOREPEAT_SPELL = "state", STOP_AUTOREPEAT_SPELL = "state",
	ACTION_RANGE_CHECK_UPDATE = "range", ACTIONBAR_SHOWGRID = "alpha", ACTIONBAR_HIDEGRID = "alpha",
	UPDATE_SHAPESHIFT_FORM = "bonus", UPDATE_BONUS_ACTIONBAR = "bonus", UPDATE_BINDINGS = "keys",
	CVAR_UPDATE = "layout", EDIT_MODE_LAYOUTS_UPDATED = "layout", UI_SCALE_CHANGED = "layout", DISPLAY_SIZE_CHANGED = "layout",
}
local ORDER = { "layout", "bonus", "full", "keys", "cooldown", "usable", "state", "range", "alpha" }

-- The form's page, kept per character the first time the game names it; a shown bar on it is put away.
local function Observe()
	local page = FormPage()
	if not (page and db) then return end
	local seen = SeenPages()
	if not (seen and seen[page]) then ns.PerCharacter(db, "extraBarPages")[page] = true end
	for _, bar in ipairs(BARS) do
		local holder = holders[bar.n]
		if bar.page == page and holder and holder:IsShown() then Apply() return end
	end
end

local seen = {}
local function Work()
	if not (db and active) then return end
	for _, kind in ipairs(ORDER) do
		if seen[kind] then
			seen[kind] = nil
			if kind == "layout" then Apply()
			elseif kind == "bonus" then Observe()
			elseif active then Redraw(kind) end
		end
	end
end
local WorkSoon = ns.Debounce(0, Guard(Work))
local ApplyNow = Guard(Apply)

-- Upvalues and a timer only in the dispatch (see the header); combat's end arms what waited for it.
events:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
	if event == "PLAYER_REGEN_ENABLED" then
		if pending then ApplyNow() end
		return
	end
	local kind = KIND[event]
	if not kind then return end
	if event == "ACTION_RANGE_CHECK_UPDATE" then
		if type(arg1) ~= "number" or issecretvalue(arg1) or issecretvalue(arg2) or issecretvalue(arg3) then return end
		if arg3 then range[arg1] = arg2 and true or false else range[arg1] = nil end
	elseif event == "ACTIONBAR_SHOWGRID" or event == "ACTIONBAR_HIDEGRID" then
		gridShown = event == "ACTIONBAR_SHOWGRID"
	end
	seen[kind] = true
	WorkSoon()
end)

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	Apply()
end

-- The one move mode: each bar on its own, its place kept as its centre from the screen's centre (UIParent units).
-- Reset To Default Position: the place's default (false), so the bar goes back beside Blizzard's bars.
for _, bar in ipairs(BARS) do
	-- default: the default place's centre for a 768-high screen (the harness checks it lies inside 1024 x 768)
	ns.MoveMode.Register(bar.key, {
		label = "Action Bar " .. bar.n, module = MODULE_ID, keys = { bar.pointKey },
		default = { bar.default[1], bar.default[2] + BUTTON_SIZE - 384 },
		enabled = function() return Wanted(bar) end,
		frame = function() return holders[bar.n] end,
		-- The four settings people reach for first (the user 2026-11-24); the rest on the page.
		quick = { "size" .. bar.n, "perRow" .. bar.n, "gap" .. bar.n, "empty" .. bar.n }, size = "size" .. bar.n,
		sample = function(on)
			sampling[bar.n] = on and true or nil
			Redraw("alpha")
		end,
		save = function()
			local holder = holders[bar.n]
			local rect = holder and ns.MoveMode.Rect(holder)
			if not (rect and db) then return end
			local x, y = ns.MoveMode.CenterOffset(rect)
			db[bar.pointKey] = { x, y }
			Apply()
		end,
	})
end

-- A bar's own settings (the user 2026-11-24): its section on the page, the first four in the move mode's dialog too.
local function BarOptions(bar)
	local n = bar.n
	local on = function() return db and db[bar.key] and TakenWhy(bar) == nil end
	return {
		{ key = "size" .. n, label = "Size", type = "slider", min = 50, max = 200, step = 5, unit = " %", enabledIf = on,
			tip = "100 % is the size of Action Bar 2's buttons." },
		{ key = "perRow" .. n, label = "Buttons per row", type = "slider", min = 1, max = 12, step = 1, enabledIf = on },
		{ key = "gap" .. n, label = "Padding", type = "slider", min = 0, max = 12, step = 1, enabledIf = on },
		{ key = "empty" .. n, label = "Empty slots", type = "choice", enabledIf = on, choices = {
			{ value = "auto", label = "Like Action Bar 2" }, { value = "show", label = "Show" }, { value = "hide", label = "Hide" } } },
		{ key = "style" .. n, label = "Style", type = "choice", enabledIf = on, choices = {
			{ value = "blizzard", label = "Blizzard" }, { value = "clean", label = "Clean" } },
			tip = "Clean: square icons in a thin black edge, no button frame." },
		{ key = "mouseover" .. n, label = "Show on mouseover", type = "check", enabledIf = on,
			tip = "The bar is hidden until the mouse is over it." },
		{ key = "alpha" .. n, label = "Opacity", type = "slider", min = 10, max = 100, step = 5, unit = " %", enabledIf = on },
	}
end

local function CheckOption(bar)
	return { key = bar.key, label = "Bar " .. bar.n, type = "check",
		enabledIf = function() return TakenWhy(bar) == nil end,
		tip = function() return TakenWhy(bar) or "12 more action buttons. Place the bar with Move." end }
end

ns.RegisterModule(MODULE_ID, {
	group = "Action bars",
	title = "Extra bars",
	passive = true, -- no neutral needed (the setup's Off): every bar is off by default
	defaults = {
		bar9 = false, bar10 = false, bar11 = false, bar12 = false,
		-- false: beside Blizzard's bars; else { x, y }, the bar's centre from the screen's centre (the move mode)
		point9 = false, point10 = false, point11 = false, point12 = false,
		-- per bar (the user 2026-11-24)
		size9 = 100, perRow9 = 6, gap9 = 2, empty9 = "auto", style9 = "blizzard", mouseover9 = false, alpha9 = 100,
		size10 = 100, perRow10 = 6, gap10 = 2, empty10 = "auto", style10 = "blizzard", mouseover10 = false, alpha10 = 100,
		size11 = 100, perRow11 = 6, gap11 = 2, empty11 = "auto", style11 = "blizzard", mouseover11 = false, alpha11 = 100,
		size12 = 100, perRow12 = 6, gap12 = 2, empty12 = "auto", style12 = "blizzard", mouseover12 = false, alpha12 = 100,
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	search = "action bars extra more bar 9 10 11 12 buttons slots size padding row style mouseover",
	sections = {
		{ title = "Extra bars", rows = { { label = "Show", "bar9", "bar10", "bar11", "bar12" } }, options = {
			CheckOption(BARS[1]), CheckOption(BARS[2]), CheckOption(BARS[3]), CheckOption(BARS[4]),
		} },
		{ title = "Bar 9", search = "bar 9 size buttons per row padding empty slots style clean mouseover opacity", rows = {
			{ "size9" }, { "perRow9" }, { "gap9" }, { "empty9" }, { "style9" }, { "mouseover9" }, { "alpha9" },
		}, options = BarOptions(BARS[1]) },
		{ title = "Bar 10", search = "bar 10 size buttons per row padding empty slots style clean mouseover opacity", rows = {
			{ "size10" }, { "perRow10" }, { "gap10" }, { "empty10" }, { "style10" }, { "mouseover10" }, { "alpha10" },
		}, options = BarOptions(BARS[2]) },
		{ title = "Bar 11", search = "bar 11 size buttons per row padding empty slots style clean mouseover opacity", rows = {
			{ "size11" }, { "perRow11" }, { "gap11" }, { "empty11" }, { "style11" }, { "mouseover11" }, { "alpha11" },
		}, options = BarOptions(BARS[3]) },
		{ title = "Bar 12", search = "bar 12 size buttons per row padding empty slots style clean mouseover opacity", rows = {
			{ "size12" }, { "perRow12" }, { "gap12" }, { "empty12" }, { "style12" }, { "mouseover12" }, { "alpha12" },
		}, options = BarOptions(BARS[4]) },
	},
}

-- docs/harness/extrabars.lua reads the bars through this.
ns.ExtraBars = {
	Bars = function() return BARS end,
	Holder = function(n) return holders[n] end,
	Button = function(n, i) return buttons[n] and buttons[n][i] end,
	TakenWhy = function(n)
		for _, bar in ipairs(BARS) do if bar.n == n then return TakenWhy(bar) end end
		return nil
	end,
	Pending = function() return pending end,
	Active = function() return active end,
}
