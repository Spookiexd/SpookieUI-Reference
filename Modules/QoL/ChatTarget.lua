-- Quality of life > Interface > Chat > Target from the chat: a right-click on a player's name in the chat gets a Target
-- row in the game's menu (the user, 2026-12-02: "...").
--
-- Why the game's Target is missing (Blizzard_UnitPopupShared/UnitPopupSharedButtonMixins.lua
-- UnitPopupTargetButtonMixin:CanShow): it shows only when the menu has a unit (contextData.unit), the code is secure and
-- you are out of combat. A name in the chat opens the FRIEND menu with a name and no unit (Blizzard_UIPanels_Game/
-- Mainline/ItemRefHandlers.lua HandlePlayerLink -> FriendsFrame_ShowDropdown), so there it does not show.
--
-- Nothing of ours touches Blizzard's menu system (rulebook 5.4: it crashed the client, docs/harness/lint.lua): after
-- the game handled the click (hooksecurefunc on the global SetItemRef, ItemRef.lua) one SecureActionButton of ours is
-- laid over the open menu. TargetUnit is protected: the button runs "/targetexact <name>" as a macro, the channel an
-- action bar uses.
--
-- One place, always (0.99.370; the user 2026-12-03: "..."):
--   * Measured in the UI simulator (docs/tools/uisim/scenarios/chattarget.json, t-chatmenu.json): a context menu's top
--     left corner is the pointer itself, so the pointer is a unit outside it and "the frame under the pointer" was never
--     the menu - every live trace read menu=false, and the button went 4 units above the pointer: on top of a menu
--     that opened downwards, over the last rows of one that turned upwards near the screen's bottom (where it worked).
--   * The menu is now found by what it is (Blizzard_Menu/Menu.lua: a shown frame without a parent, FULLSCREEN_DIALOG,
--     with a ScrollBox), and the button takes the place of the menu's "Interact" heading - a row that is no button,
--     right over Invite, where the game's own Target sits in a unit's menu. The press is inside the menu, the case the
--     user saw work. Its rows are the menu's direct children, 20 high, a text each (measured there too).
--   * The button is placed in screen coordinates, never anchored to the menu: a protected frame restricts what it hangs
--     on (rulebook 2026-10-07), and the menu's frame is pooled and reused by every menu of the game.
--   * A press inside the menu does not close it (Menu.lua HandleGlobalMouseEvent closes on a press outside): the menu
--     stays until you click elsewhere, and the row stays with it.
--   * No heading in the menu: flush on the menu's top edge (under it without room). No menu found: at the pointer.
-- A player who is not nearby cannot be targeted by name: when the press leaves the target as it was, the row reads
-- "Not nearby" in red for three seconds - the press did work. (Not the game's red error text: Spookie's setup hides it.)
-- The name: the link's, then without a realm, then its first word (a Forever name has a surname; in the live trace the
-- target then reads as the first word). A name not in reach leaves the target as it was, so a later line is safe.
-- Not in combat (a secure button cannot be placed then, and the game's own Target is not shown in combat either); the
-- button goes as combat begins.
-- Off = free: the SetItemRef hook is installed the first time the row is on (a hook stays until /reload; its body
-- checks the row), the button and its events exist only from the first use.

local _, ns = ...

local issecret = issecretvalue or function() return false end
local Plain = ns.Plain
local Guard = ns.Guard("chat target")

local CT = {}
ns.ChatTarget = CT

local on, hooked = false, false
local button, menuFrame, menuBox, shownAt, shownName
local MISS_SHOWN = 3 -- seconds "Not nearby" stays on the row
local MAX_SHOWN = 15 -- seconds at the pointer, when no menu was found: a menu closed with Escape leaves no other sign
local ROW_FILL = { 0.008, 0.012, 0.012 } -- the menu's own background (sampled in the simulator), over the heading

-- For SpookieProbe's reports (a plain global, read by its Report.lua, like SpookieUITargetTrace): the last events - the
-- link's name, where the button went, each click with the target right after it and whether it hit, why it went away.
local function Trace(entry)
	local trace = rawget(_G, "SpookieUIChatTargetTrace")
	if type(trace) ~= "table" then trace = {} rawset(_G, "SpookieUIChatTargetTrace", trace) end
	entry.at = date and date("%H:%M:%S") or nil
	trace[#trace + 1] = entry
	while #trace > 30 do table.remove(trace, 1) end
end

local function LinkName(link)
	if type(link) ~= "string" or issecret(link) then return end
	local kind, rest = link:match("^(%a+):(.*)$")
	if kind ~= "player" and kind ~= "playerCommunity" then return end
	local name = rest:match("^([^:]+)")
	if name and name ~= "" then return name end
end

-- The names to try, in order: the link's, without a realm ("Name Surname-Realm"), the first word.
local function Candidates(name)
	local list, seen = {}, {}
	for _, candidate in ipairs({ name, name:match("^([^%-]+)%-") or false, name:match("^([^%-%s]+)[%-%s]") or false }) do
		if candidate and not seen[candidate] then seen[candidate] = true list[#list + 1] = candidate end
	end
	return list
end

local function Hide(why)
	if not button then return end
	if InCombatLockdown() then Trace({ event = "hide waits for combat", why = why }) return end
	if button:IsShown() then Trace({ event = "hide", why = why }) end
	button:SetScript("OnUpdate", nil)
	button:UnregisterEvent("GLOBAL_MOUSE_DOWN")
	button:UnregisterEvent("PLAYER_REGEN_DISABLED")
	button:Hide()
	button:ClearAllPoints()
	menuFrame, menuBox = nil, nil
end

-- A frame's box in UIParent's units: left, bottom, width, height.
local function Box(frame)
	local left, bottom, width, height = frame:GetRect()
	left, bottom, width, height = Plain(left, "number"), Plain(bottom, "number"), Plain(width, "number"), Plain(height, "number")
	local scale, ui = Plain(frame:GetEffectiveScale(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
	if not (left and bottom and width and height and scale and ui and ui > 0) then return nil end
	local k = scale / ui
	return left * k, bottom * k, width * k, height * k
end

-- The open menu, found by what it is (the header says why not by the pointer): the one highest up when there are more.
local function OpenMenu()
	if type(EnumerateFrames) ~= "function" then return nil end
	local found, level
	local frame = EnumerateFrames()
	while frame do
		if not frame:IsForbidden() and rawget(frame, "ScrollBox") and frame:IsShown() and frame:GetParent() == nil
			and frame:GetFrameStrata() == "FULLSCREEN_DIALOG" then
			local l = Plain(frame:GetFrameLevel(), "number") or 0
			if not found or l >= level then found, level = frame, l end
		end
		frame = EnumerateFrames(frame)
	end
	return found
end

-- The menu's "Interact" heading (a row that is no button, with that text), its text's width and the font of an entry.
local function Heading(menu)
	local want = rawget(_G, "UNIT_FRAME_DROPDOWN_SUBSECTION_TITLE_INTERACT")
	local heading, font, textWidth
	for _, child in ipairs({ menu:GetChildren() }) do
		if not child:IsForbidden() and child:IsShown() then
			local isButton = child:GetObjectType() == "Button"
			for _, region in ipairs({ child:GetRegions() }) do
				if region:GetObjectType() == "FontString" then
					if isButton then
						font = font or region:GetFontObject()
					elseif type(want) == "string" and Plain(region:GetText(), "string") == want then
						heading = child
						textWidth = Plain(region:GetStringWidth(), "number")
					end
				end
			end
		end
	end
	return heading, font, textWidth
end

-- After a press: did the target become that player? Not when the name is not in reach - say so, the press worked.
local function Result(down, name, candidates)
	local ok, target = pcall(UnitName, "target")
	target = ok and Plain(target, "string") or nil
	local hit = false
	for _, candidate in ipairs(candidates) do
		if target and target == candidate then hit = true end
	end
	Trace({ event = down and "press" or "release", name = name, target = target or false, hit = hit,
		keyDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown") })
	if not down and not hit and button and button:IsShown() and shownName == name then
		local stamp = shownAt
		button.text:SetText("Not nearby")
		button.text:SetTextColor(1, 0.3, 0.3)
		C_Timer.After(MISS_SHOWN, Guard(function()
			if button:IsShown() and shownAt == stamp then
				button.text:SetText(TARGET)
				button.text:SetTextColor(1, 1, 1)
			end
		end))
	end
end

local function Button()
	if button then return button end
	button = ns.Style.SolidPlate(CreateFrame("Button", "SpookieUIChatTargetButton", UIParent, "SecureActionButtonTemplate, TooltipBackdropTemplate"))
	-- Up AND down: with ActionButtonUseKeyDown on a secure button acts on the press (Modules/Guide/Rares.lua, 2026-10-03)
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("type", "macro")
	-- the tooltip layer, over the menu (FULLSCREEN_DIALOG, level 500+): on the menu's own layer it was shown and never
	-- seen (trace 2026-12-03)
	button:SetFrameStrata("TOOLTIP")
	button:SetToplevel(true)
	button:SetClampedToScreen(true)
	local fill = button:CreateTexture(nil, "BACKGROUND")
	fill:SetPoint("TOPLEFT")
	fill:SetPoint("BOTTOMLEFT")
	fill:SetColorTexture(ROW_FILL[1], ROW_FILL[2], ROW_FILL[3], 1)
	button.fill = fill
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(14, 14)
	icon:SetPoint("LEFT", 10, 0)
	icon:SetTexture("Interface\\Cursor\\Crosshairs") -- the game's targeting cursor
	button.icon = icon
	local text = button:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	text:SetText(TARGET)
	text:SetJustifyH("LEFT")
	button.text = text
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetColorTexture(1, 1, 1, 0.12)
	button.highlight = highlight
	button:Hide()
	button:HookScript("PostClick", Guard(function(_, _, down)
		local name = shownName
		if not name then return end
		local candidates = Candidates(name)
		C_Timer.After(0, Guard(function() -- the target once the macro ran
			Result(down, name, candidates)
			-- the release: the macro ran on the press or runs now, either way first. In the menu the row stays with it.
			if not down and not (menuFrame and menuFrame:IsShown()) then Hide("clicked") end
		end))
	end))
	button:SetScript("OnEvent", Guard(function(self, event)
		if event == "GLOBAL_MOUSE_DOWN" then
			-- beside a menu the watch below sees it close; without one any click elsewhere is the sign
			if not menuFrame and not self:IsMouseOver() then Hide("a click elsewhere") end
		elseif event == "PLAYER_REGEN_DISABLED" then
			Hide("combat begins") -- this event comes before the lockdown: the button can still go
			if self:IsShown() then self:RegisterEvent("PLAYER_REGEN_ENABLED") end
		elseif event == "PLAYER_REGEN_ENABLED" then
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			if self:IsShown() then Hide("after combat") end
		end
	end))
	return button
end

-- How it is drawn: a row of the menu (the menu's background over the heading's text only - the menu is see-through, a
-- whole opaque row would stand out - an entry's font, no frame), or a small framed button of its own beside the menu
-- or at the pointer.
local function Dress(b, asRow, font, headingWidth)
	local slice = rawget(b, "NineSlice")
	if type(slice) == "table" and slice.SetShown then slice:SetShown(not asRow) end
	b.fill:SetShown(asRow)
	b.icon:SetShown(not asRow)
	b.text:ClearAllPoints()
	b.highlight:ClearAllPoints()
	if asRow then
		if font then b.text:SetFontObject(font) else b.text:SetFontObject("GameFontHighlight") end
		b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
		b.highlight:SetAllPoints(b)
	else
		b.text:SetFontObject("GameFontHighlight")
		b.text:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
		b.highlight:SetPoint("TOPLEFT", 4, -4)
		b.highlight:SetPoint("BOTTOMRIGHT", -4, 4)
	end
	b.text:SetText(TARGET)
	b.text:SetTextColor(1, 1, 1)
	if asRow then b.fill:SetWidth(math.max(headingWidth or 0, b.text:GetStringWidth()) + 4) end
end

local function Watch(self)
	if InCombatLockdown() then return end
	if menuFrame then
		if not menuFrame:IsShown() then Hide("menu closed") return end
		-- the pooled frame opened again as another menu, somewhere else
		local left, bottom, width, height = Box(menuFrame)
		if not left or math.abs(left - menuBox[1]) > 0.5 or math.abs(bottom - menuBox[2]) > 0.5
			or math.abs(width - menuBox[3]) > 0.5 or math.abs(height - menuBox[4]) > 0.5 then Hide("menu changed") end
	elseif GetTime() - shownAt > MAX_SHOWN and not self:IsMouseOver() then
		Hide("time")
	end
end

local function Place(name)
	if not on or InCombatLockdown() then Trace({ event = "not placed", name = name, combat = InCombatLockdown() }) return end
	local b = Button()
	local macro = {}
	for i, candidate in ipairs(Candidates(name)) do macro[i] = "/targetexact " .. candidate end
	macro = table.concat(macro, "\n")
	b:SetAttribute("macrotext", macro)
	b:ClearAllPoints()
	menuFrame, menuBox = OpenMenu(), nil
	local where
	if menuFrame then
		local left, bottom, width, height = Box(menuFrame)
		if left then
			menuBox = { left, bottom, width, height }
			local heading, font, headingWidth = Heading(menuFrame)
			local hl, hb, hw, hh
			if heading then hl, hb, hw, hh = Box(heading) end
			if hl then
				where = "in the menu"
				Dress(b, true, font, headingWidth)
				b:SetSize(hw, hh)
				b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", hl, hb)
			else
				Dress(b, false)
				b:SetSize(width, 26)
				local screen = Plain(UIParent:GetHeight(), "number") or 0
				if bottom + height + 24 > screen then
					where = "under the menu"
					b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, bottom + 2)
				else
					where = "over the menu"
					b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom + height - 2)
				end
			end
		else
			menuFrame = nil
		end
	end
	if not menuFrame then
		where = "at the pointer"
		Dress(b, false)
		local x, y = GetCursorPosition()
		local scale = UIParent:GetEffectiveScale()
		b:SetSize(math.max(110, b.text:GetStringWidth() + 46), 26)
		b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale + 4)
	end
	shownAt, shownName = GetTime(), name
	b:RegisterEvent("GLOBAL_MOUSE_DOWN")
	b:RegisterEvent("PLAYER_REGEN_DISABLED")
	b:SetScript("OnUpdate", Guard(Watch))
	b:Show()
	-- where it really is, for the next report: its box and the menu's on screen, the screen's size
	local left, bottom, w, h = b:GetRect()
	Trace({ event = "shown", name = name, macro = macro, menu = menuFrame and true or false, where = where,
		rect = left and ("%d,%d %dx%d of %dx%d"):format(left, bottom, w, h, UIParent:GetWidth(), UIParent:GetHeight()) or "none",
		menuRect = menuBox and ("%d,%d %dx%d"):format(menuBox[1], menuBox[2], menuBox[3], menuBox[4]) or "none",
		visible = b:IsVisible(), strata = b:GetFrameStrata() })
end

-- After the game's own handling of a link click (its menu is open by now).
local function OnItemRef(link, _, mouse)
	if not on or mouse ~= "RightButton" or IsModifiedClick() then return end
	local name = LinkName(link)
	if not name then return end
	if InCombatLockdown() then Trace({ event = "in combat", name = name }) return end
	local mine = UnitNameUnmodified and UnitNameUnmodified("player")
	if type(mine) == "string" and not issecret(mine) and name:match("^([^%-%s]+)") == mine then return end -- your own name
	C_Timer.After(0, Guard(function() Place(name) end)) -- the next frame: the menu is laid out
end

function CT.Refresh(settings)
	on = settings and settings.chatTarget == true or false
	if on and not hooked and type(SetItemRef) == "function" then
		hooked = true
		hooksecurefunc("SetItemRef", Guard(OnItemRef))
		if ns.Features and ns.Features.Hooked then ns.Features.Hooked({ "chatTarget" }, function() return on end) end
	end
	if not on then Hide("turned off") end
end

-- For the self-test and the harness
function CT.StateForTest()
	return { on = on, hooked = hooked, button = button, macro = button and button:GetAttribute("macrotext"), name = LinkName,
		place = Place, menu = menuFrame }
end
