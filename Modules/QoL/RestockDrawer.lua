-- Merchant > Restock: the restock drawer (0.97.0). The user's decisions: docs/specs/2026-10-21-restock-drawer-decisions.md
-- (they override the spec); the look: docs/mockups/restock-drawer/restock-drawer-spec.md "v2" and restock-drawer-v2*.png.
-- Replaces RestockConfirm.lua (the 0.92.2 Ask first box).
--
-- Blizzard's language (docs/DESIGN.md 1): it is part of the vendor's window. A drawer of Blizzard's own art slides out
-- of the MerchantFrame's right edge when restock has something to buy (Merchant.lua plans it; nothing else shows it):
--   * a row: the arrows (StackSplitFrame's Interface\MoneyFrame\Arrow-Left / -Right), the item button (the ItemButton
--     intrinsic's slot art, Blizzard_ItemButton/Shared/ItemButtonTemplate.xml) with the count in its corner
--     (NumberFontNormal), the name (GameFontHighlight, up to two lines) on a dark plate, the price at the right. A row the
--     budget cut: said in its tooltip (0.97.3: no red tint). Not sold here: icon desaturated, name GameFontDisable, Guide me
--     (UIPanelButtonTemplate) where the price would be.
--   * the bottom: Total and its coins in ThinGoldEdgeTemplate (the vendor's own money box), then Buy and Not now
--     (UIPanelButtonTemplate, Buy on the left as in StackSplitFrame).
--   * everything else in tooltips: a row's why, have -> after, the cut and the controls; the Total's junk sold, repair,
--     what it leaves you and the budget.
-- The frame: NineSliceUtil.ApplyLayout "ButtonFrameTemplateNoPortrait" (the gold-trimmed metal, NineSliceLayouts.lua:43)
-- over Interface\FrameGeneral\UI-Background-Rock, as Modules/QoL/XPInfo.lua and UI/ContextMenu.lua's blizzard look; the
-- list in InsetFrameTemplate.
-- Controls: the arrows step one vendor lot (RestockLevel.Step; Shift: five), the mouse wheel over a row too; a click on
-- the item button opens the amount box (0.97.2: type a number and Enter; the 0.97.0 menu with Fill, Half, None and Keep
-- this amount is gone, and the last of its code went in 0.98.8). What restock planned stays inside half the gold
-- (RestockLevel.Allocate); what the player adds is limited only by the gold (RestockLevel.Most).
-- Buy buys the rows as shown and closes; Not now closes until the vendor's window opens again (MERCHANT_SHOW).
-- Motion: out 200 ms ease-out (80 ms after it is asked for), in 160 ms ease-in, position only, from under the vendor
-- window's edge: the drawer moves inside a clipping frame on the MerchantFrame's right edge, so no frame level has to sit
-- under Blizzard's window. Reduce motion snaps (UI/Motion.lua). It never opens in combat (Merchant.lua waits).
-- Parented to MerchantFrame (a plain Blizzard frame, nothing secure): it hides with the vendor's window and takes its
-- scale. Built on first use: with restock off nothing of it exists (docs/harness/offfree.lua).
-- 0.98.3 (docs/specs/2026-10-21-restock-v2.md 4-6): a small X at each row's top right leaves the row out of THIS visit's
-- purchase (the row slides out and fades, 200 ms; Merchant.lua's plan skips it until the vendor window closes); the
-- amount box is "Change amount" (the item's name inside, the box selected, OK, a close X; Enter = OK, Esc = close) without
-- the 25 / 50 / 75 % buttons; Add to restock (RD.AskAdd) is a panel in the drawer's clip - the drawer slides in, the
-- panel out in its place, and back after - never over the vendor's window.
-- Facts (Forever's Blizzard source, references/wow-ui-source-forever): MerchantFrame 336 x 444 (MerchantFrame.xml);
-- the templates above in Blizzard_SharedXML / Blizzard_UIPanelTemplates / Blizzard_FrameXML (StackSplitFrame.xml).

local _, ns = ...

local Motion = ns.Motion
local Guard = ns.Guard("restock")

local RD = {}
ns.RestockDrawer = RD

local WIDTH = 272
local TOP, BOTTOM = 26, 9                -- the list's top (under the title band); the buttons' bottom
local INSET_PAD, ROW_H, ROW_STEP = 3, 44, 46
local GAP_LIST, TOTAL_H, GAP_TOTAL, BUTTON_W, BUTTON_H = 6, 20, 8, 80, 22
local MAX_ROWS = 6                       -- more do not fit beside the vendor's window (Merchant.lua plans no more)
local EDGE = 4                           -- the drawer's left edge stays under the vendor window's border
-- 0.97.1 (the user's screenshot at Kaja: the top edge cut off, the drawer hanging from the top): the clip reaches MARGIN
-- past the drawer above, below and to the right (the metal's border art stands out of the frame's rect) and only its
-- left edge, on the vendor window's right edge, hides the drawer; the drawer sits on the vendor window's bottom and
-- grows up with its rows, at most as tall as the vendor window.
local MARGIN = 8
local PLATE = { 0.11, 0.105, 0.1 }
local LIGHT_RED = { 1, 0.45, 0.4 }       -- docs/DESIGN.md: the one re-typed in-game colour
local SLIDE_OUT, SLIDE_IN, OUT_DELAY = 0.2, 0.16, 0.08
local ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"
local LAYOUT = "ButtonFrameTemplateNoPortrait"

local DROP_TIME, DROP_SHIFT = 0.2, 24      -- the X: the row slides this far right and fades
local ADD_H = 156                          -- the Add to restock panel
local REMOVE = "Interface\\Buttons\\UI-GroupLoot-Pass-"

local clip, frame
local rows = {}
local plan, actions  -- the plan on screen and Merchant.lua's actions (Buy, Guide, Gold)
local closing = false
local real -- the real plan and actions a stand-in replaced (Sample), shown again after it
local dropped = {} -- itemID -> true: left out of this visit's purchase by the row's X (until the vendor window closes)
-- The Add to restock panel in the drawer's place: addMode while it is out (or going); parked: the drawer's plan it
-- slid in for, shown again after; pending: a plan Merchant.lua asked to show meanwhile (it wins).
local addPanel, addMode
local parked, pending

local function RL() return ns.RestockLevel end
local function Thousands(n) return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n) end
local function EaseIn(t) return t * t end

local function Merchant()
	local merchant = _G.MerchantFrame
	if type(merchant) == "table" and merchant.IsShown and merchant:IsShown() then return merchant end
	return nil
end

--------------------------------------------------------------------------------
-- Amounts
--------------------------------------------------------------------------------

local function Gold()
	return actions and actions.Gold and actions.Gold() or ns.Plain(GetMoney(), "number") or 0
end

local function Most(row)
	return RL().Most(row, plan.rows, Gold())
end

local function Set(row, quantity)
	quantity = math.max(0, math.min(math.floor(quantity), Most(row)))
	row.quantity, row.cost, row.touched = quantity, RL().Cost(row, quantity), true
end

local Redraw -- below

-- One step down (dir -1) or up (1), five with Shift. A count off the steps (an exact 1,150 arrows) goes to the step that
-- way first, so 1,000 and 800 can be had.
local function Change(row, dir)
	if not (row and plan) or row.notHere then return end
	local step, quantity = RL().Step(row), row.quantity or 0
	local steps = IsShiftKeyDown() and 5 or 1
	if quantity % step ~= 0 then
		quantity = dir > 0 and math.ceil(quantity / step) * step or math.floor(quantity / step) * step
		steps = steps - 1
	end
	Set(row, quantity + dir * steps * step)
	Redraw()
end

-- A count to the row's steps (the amount box): an item sold only in lots (not exact) rounds to the nearest lot.
local function Snap(row, quantity)
	local lot = math.max(1, row.lot or 1)
	if not row.exact and lot > 1 then quantity = math.floor(quantity / lot + 0.5) * lot end
	return quantity
end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

local function Reason(row)
	local entry = row.entry or {}
	if entry.own then return "Your own count" end
	if entry.kind == "ammo" then
		local note = entry.note or "ammo for your weapon"
		return note:sub(1, 1):upper() .. note:sub(2)
	end
	if entry.kind == "food" and select(2, UnitClass("player")) == "HUNTER" then
		return ("Food for your pet, level %d"):format(entry.band or 1) -- why a hunter's restock buys food (2026-11-07)
	end
	if entry.kind == "food" or entry.kind == "drink" then
		return ("%s for level %d"):format(entry.kind == "food" and "Food" or "Drink", entry.band or 1)
	end
	if entry.kind == "reagent" then return "For " .. (entry.reason or "your spells") end
	return "On your restock list"
end

local function RowTooltip(row)
	local data = row.data
	if not data then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(data.name or data.link or "?", HIGHLIGHT_FONT_COLOR:GetRGB())
	GameTooltip:AddLine(Reason(data), NORMAL_FONT_COLOR:GetRGB())
	local have = data.have or 0
	if data.notHere then
		GameTooltip:AddLine(("You have %s, you keep %s"):format(Thousands(have), Thousands(data.target or 0)), HIGHLIGHT_FONT_COLOR:GetRGB())
		GameTooltip:AddLine("Not sold here", DISABLED_FONT_COLOR:GetRGB())
		GameTooltip:AddLine("Guide me: the arrow to the nearest vendor that sells it", DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true)
	else
		GameTooltip:AddLine(("You have %s, after this %s"):format(Thousands(have), Thousands(have + (data.quantity or 0))), HIGHLIGHT_FONT_COLOR:GetRGB())
		if data.cut and (data.quantity or 0) < (data.want or 0) then
			GameTooltip:AddLine(("Cut from %s: %s"):format(Thousands(data.want), data.cut == "budget" and "half your gold" or "not enough gold"),
				LIGHT_RED[1], LIGHT_RED[2], LIGHT_RED[3])
		end
		local step = RL().Step(data)
		GameTooltip:AddLine(("Arrows or mouse wheel: %s a click, Shift: %s"):format(Thousands(step), Thousands(step * 5)), DISABLED_FONT_COLOR:GetRGB())
		GameTooltip:AddLine("Click the item: type an amount", DISABLED_FONT_COLOR:GetRGB())
		GameTooltip:AddLine("X: not this time (back at your next vendor visit)", DISABLED_FONT_COLOR:GetRGB())
	end
	GameTooltip:Show()
end

local function TotalTooltip(owner)
	if not plan then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local total = 0
	for _, row in ipairs(plan.rows) do total = total + (row.cost or 0) end
	GameTooltip:SetText("Total " .. ns.Money(total), HIGHLIGHT_FONT_COLOR:GetRGB())
	if (plan.junk or 0) > 0 then
		GameTooltip:AddDoubleLine("Sold junk", "+" .. ns.Money(plan.junk), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b)
	end
	if (plan.repair or 0) > 0 then
		GameTooltip:AddDoubleLine("Repair", ns.Money(-plan.repair), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 1, 1, 1)
	end
	GameTooltip:AddDoubleLine("Leaves you", ns.Money(math.max(0, Gold() - total)), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, 1, 1, 1)
	GameTooltip:AddLine(("Restock suggests at most half your gold (%s); what you add is up to you"):format(ns.Money(plan.budget or 0)),
		DISABLED_FONT_COLOR.r, DISABLED_FONT_COLOR.g, DISABLED_FONT_COLOR.b, true)
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Font(parent, object, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY", object)
	return fs
end

local function ArrowButton(row, side, dir)
	local button = CreateFrame("Button", nil, row)
	button:SetSize(16, 16)
	button:SetNormalTexture("Interface\\MoneyFrame\\Arrow-" .. side .. "-Up")
	button:SetPushedTexture("Interface\\MoneyFrame\\Arrow-" .. side .. "-Down")
	button:SetDisabledTexture("Interface\\MoneyFrame\\Arrow-" .. side .. "-Disabled")
	button:SetScript("OnClick", Guard(function() Change(row.data, dir) end))
	button:SetScript("OnEnter", function() RowTooltip(row) end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return button
end

local AskAmount -- the amount box (below Skin)

local function ItemButton(row)
	local button = CreateFrame("Button", nil, row)
	button:SetSize(37, 37)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button.icon = button:CreateTexture(nil, "BORDER")
	button.icon:SetAllPoints()
	button.count = Font(button, "NumberFontNormal", "ARTWORK")
	button.count:SetJustifyH("RIGHT")
	button.count:SetPoint("BOTTOMRIGHT", -5, 2)
	button:SetNormalTexture("Interface\\Buttons\\UI-Quickslot2")
	local normal = button:GetNormalTexture()
	if normal then
		normal:ClearAllPoints()
		normal:SetSize(64, 64)
		normal:SetPoint("CENTER", 0, -1)
	end
	button:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
	button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	button:SetScript("OnEnter", function() RowTooltip(row) end)
	button:SetScript("OnLeave", function() GameTooltip:Hide() end)
	button:SetScript("OnClick", Guard(function(self)
		local data = row.data
		if not data or data.notHere then return end
		GameTooltip:Hide()
		AskAmount(data, self)
	end))
	return button
end

local function Row(index)
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, frame.list)
	row:SetHeight(ROW_H)
	row:EnableMouse(true)
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", Guard(function(self, delta) Change(self.data, delta > 0 and 1 or -1) end))
	row:SetScript("OnEnter", function(self)
		if self.data and not self.data.notHere then self.plate:SetColorTexture(self.plateColor[1] + 0.04, self.plateColor[2] + 0.035, self.plateColor[3] + 0.03, 1) end
		RowTooltip(self)
	end)
	row:SetScript("OnLeave", function(self)
		self.plate:SetColorTexture(self.plateColor[1], self.plateColor[2], self.plateColor[3], 1)
		GameTooltip:Hide()
	end)
	row.plateColor = PLATE
	row.plate = row:CreateTexture(nil, "BACKGROUND")
	row.plate:SetPoint("TOPLEFT", 76, -3)
	row.plate:SetPoint("BOTTOMRIGHT", 0, 3)
	row.plate:SetColorTexture(PLATE[1], PLATE[2], PLATE[3], 1)
	row.left = ArrowButton(row, "Left", -1)
	row.left:SetPoint("LEFT", 0, 0)
	row.item = ItemButton(row)
	row.item:SetPoint("LEFT", 19, 0)
	row.right = ArrowButton(row, "Right", 1)
	row.right:SetPoint("LEFT", 58, 0)
	-- 0.98.3: the price and Guide me 4 down, under the X at the top right.
	row.price = Font(row, "GameFontHighlight")
	row.price:SetPoint("RIGHT", -8, -4)
	row.price:SetJustifyH("RIGHT")
	row.drop = CreateFrame("Button", nil, row)
	row.drop:SetSize(12, 12)
	row.drop:SetPoint("TOPRIGHT", -3, -4)
	row.drop:SetNormalTexture(REMOVE .. "Up")
	row.drop:SetPushedTexture(REMOVE .. "Down")
	row.drop:SetHighlightTexture(REMOVE .. "Up", "ADD")
	row.drop:SetAlpha(0.75)
	row.drop:SetScript("OnClick", Guard(function() RD.Drop(row) end))
	row.drop:SetScript("OnEnter", function(self)
		self:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Not this time", HIGHLIGHT_FONT_COLOR:GetRGB())
		GameTooltip:AddLine("Leaves it out of this purchase. It is back the next time you open a vendor.", NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
		GameTooltip:Show()
	end)
	row.drop:SetScript("OnLeave", function(self) self:SetAlpha(0.75) GameTooltip:Hide() end)
	row.guide = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
	row.guide:SetSize(70, 18)
	row.guide:SetPoint("RIGHT", -7, -5)
	row.guide:SetText("Guide me")
	if row.guide.SetNormalFontObject and rawget(_G, "GameFontNormalSmall") then
		row.guide:SetNormalFontObject(GameFontNormalSmall)
		row.guide:SetHighlightFontObject(GameFontHighlightSmall)
	end
	row.guide:SetScript("OnClick", Guard(function()
		local data = row.data
		if data and plan and not plan.sample and actions and actions.Guide then actions.Guide(data) end
	end))
	row.guide:SetScript("OnEnter", function() RowTooltip(row) end)
	row.guide:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row.name = Font(row, "GameFontHighlight")
	row.name:SetPoint("LEFT", 84, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetJustifyV("MIDDLE")
	row.name:SetWordWrap(true)
	if row.name.SetMaxLines then row.name:SetMaxLines(2) end
	rows[index] = row
	return row
end

-- The metal and the stone (Modules/QoL/XPInfo.lua's recipe): NineSlice pieces on the frame itself; without the layout
-- a plain dark band.
local function Skin(f)
	f.rock = f:CreateTexture(nil, "BACKGROUND", nil, -6)
	f.rock:SetPoint("TOPLEFT", 2, -21)
	f.rock:SetPoint("BOTTOMRIGHT", -2, 2)
	if f.rock:SetTexture(ROCK, "REPEAT", "REPEAT") ~= false then
		if f.rock.SetHorizTile then f.rock:SetHorizTile(true) end
		if f.rock.SetVertTile then f.rock:SetVertTile(true) end
	else
		f.rock:SetColorTexture(0.09, 0.08, 0.07, 1)
	end
	f.layoutType = LAYOUT
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(LAYOUT)
	if layout and NineSliceUtil.ApplyLayout and pcall(NineSliceUtil.ApplyLayout, f, layout) then
		f.border = LAYOUT
	else
		f.band = f:CreateTexture(nil, "BACKGROUND", nil, -5)
		f.band:SetPoint("TOPLEFT")
		f.band:SetPoint("TOPRIGHT")
		f.band:SetHeight(21)
		f.band:SetColorTexture(0.05, 0.045, 0.04, 1)
	end
end
RD.Skin = Skin -- the Restock lists window (RestockLists.lua) wears the same metal and stone

-- The amount box (0.97.2, the user: "..."; 0.98.3, the user: a title
-- of its own, OK and a close X, no 25 / 50 / 75 %): a click on a row's item opens it under the item - title "Change
-- amount", the item's name on a line inside, the row's amount in an edit box, all of it selected (typing replaces it),
-- OK. Enter = OK; Esc, the X, another click on the item or the drawer going close it without a change. On the vendor's
-- window, not in the drawer's clip (it reaches below the drawer).
local AMOUNT_W, AMOUNT_H = 200, 112
local amountBox

local function BuildAmount()
	local merchant = clip:GetParent()
	local box = CreateFrame("Frame", "SpookieUIRestockAmount", merchant)
	box:SetSize(AMOUNT_W, AMOUNT_H)
	box:EnableMouse(true)
	box:SetFrameLevel(frame:GetFrameLevel() + 30)
	box:Hide()
	Skin(box)
	local content = CreateFrame("Frame", nil, box)
	content:SetAllPoints()
	box.title = Font(content, "GameFontNormal")
	box.title:SetPoint("TOP", 0, -5)
	box.title:SetText("Change amount")
	box.close = CreateFrame("Button", nil, content, "UIPanelCloseButtonNoScripts")
	box.close:SetSize(24, 24)
	-- 0.98.9 (self-test restock.drawerx): flush with the box's right edge - at +1 it stood 1 out of the box
	box.close:SetPoint("TOPRIGHT", 0, 0)
	box.close:SetScript("OnClick", function() box:Hide() end)
	box.name = Font(content, "GameFontHighlightSmall")
	box.name:SetPoint("TOPLEFT", 12, -29)
	box.name:SetPoint("TOPRIGHT", -12, -29)
	box.name:SetJustifyH("CENTER")
	box.name:SetWordWrap(false)
	box.edit = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
	box.edit:SetSize(96, 20)
	box.edit:SetPoint("TOP", 2, -47)
	box.edit:SetAutoFocus(false)
	box.edit:SetNumeric(true)
	box.edit:SetMaxLetters(6)
	box.edit:SetJustifyH("CENTER")
	local function OK()
		local row, n = box.row, tonumber(box.edit:GetText())
		box:Hide()
		if row and n and plan then
			Set(row, Snap(row, n))
			Redraw()
		end
	end
	box.edit:SetScript("OnEnterPressed", Guard(OK))
	box.edit:SetScript("OnEscapePressed", function() box:Hide() end)
	box.ok = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	box.ok:SetSize(BUTTON_W, BUTTON_H)
	box.ok:SetPoint("BOTTOM", 0, 10)
	box.ok:SetText("OK")
	box.ok:SetScript("OnClick", Guard(OK))
	box:SetScript("OnHide", function(self)
		self.edit:ClearFocus()
		self.row, self.owner = nil, nil
		self:UnregisterAllEvents()
	end)
	-- A fight lets go of the keyboard (movement keys must not type into the box): listened to only while it shows.
	box:SetScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	box:SetScript("OnEvent", function(self) self:Hide() end)
	amountBox = box
	return box
end

function AskAmount(row, owner)
	local box = amountBox or BuildAmount()
	if box:IsShown() and box.owner == owner then box:Hide() return end -- a second click on the item closes it
	box.row, box.owner = row, owner
	box.name:SetText(row.name or row.link or "")
	box:ClearAllPoints()
	box:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", -6, -2)
	box:Show()
	box.edit:SetText(tostring(row.quantity or 0))
	box.edit:SetFocus()
	box.edit:HighlightText()
end

local Close

-- 0.98.0 (docs/mockups/restocklists/restock-lists-spec.md "Layout with the drawer"): the Restock lists window
-- (RestockLists.lua) takes the drawer's place beside the vendor's window while it is open; the drawer stands on that
-- window's right edge then, bottom-aligned as ever and sliding out from under it, and goes back to the vendor window's
-- edge once it closes. A snap, no slide: the drawer's own motion is for out and in. 0.98.3: the list window is a
-- window of its own; RestockLists.Dock sets it here only while it stands right beside the open vendor window. The Add to
-- restock panel shares the clip, so it follows too.
local beside -- the frame the drawer stands beside; nil: the vendor's window

local function Anchor()
	clip:ClearAllPoints()
	clip:SetPoint("BOTTOMLEFT", beside or clip.merchant, "BOTTOMRIGHT", 0, -MARGIN)
end

function RD.Beside(owner)
	beside = owner
	if clip then Anchor() end
end

local function Build(merchant)
	clip = CreateFrame("Frame", nil, merchant)
	clip.merchant = merchant
	Anchor()
	clip:SetSize(WIDTH + MARGIN, 200 + 2 * MARGIN)
	clip:SetClipsChildren(true)
	frame = CreateFrame("Frame", "SpookieUIRestockDrawer", clip)
	frame:SetSize(WIDTH, 200)
	frame:EnableMouse(true)
	Skin(frame)
	-- Everything over the metal: a level up (the NineSlice pieces sit on the frame itself).
	local content = CreateFrame("Frame", nil, frame)
	content:SetAllPoints()
	frame.content = content
	frame.title = Font(content, "GameFontNormal")
	frame.title:SetPoint("TOP", 0, -5)
	frame.title:SetText("Restock")
	frame.list = CreateFrame("Frame", nil, content, "InsetFrameTemplate")
	frame.list:SetPoint("TOPLEFT", 6, -TOP)
	frame.list:SetPoint("TOPRIGHT", -6, -TOP)
	frame.total = CreateFrame("Frame", "SpookieUIRestockDrawerTotal", content, "ThinGoldEdgeTemplate")
	frame.total:SetPoint("TOPLEFT", frame.list, "BOTTOMLEFT", 2, -GAP_LIST)
	frame.total:SetPoint("TOPRIGHT", frame.list, "BOTTOMRIGHT", -2, -GAP_LIST)
	frame.total:SetHeight(TOTAL_H)
	frame.total:EnableMouse(true)
	frame.total:SetScript("OnEnter", function(self) TotalTooltip(self) end)
	frame.total:SetScript("OnLeave", function() GameTooltip:Hide() end)
	frame.totalLabel = Font(frame.total, "GameFontNormal")
	-- 10 in: ThinGoldEdgeTemplate's end caps are wider than they look (at 6 "Total" touched the gold, 0.97.0 in game)
	frame.totalLabel:SetPoint("LEFT", 10, 0)
	frame.totalLabel:SetText("Total")
	frame.totalMoney = Font(frame.total, "GameFontHighlight")
	frame.totalMoney:SetPoint("RIGHT", -10, 0)
	frame.totalMoney:SetJustifyH("RIGHT")
	-- The answers (docs/DESIGN.md 4 "Answers"): Buy first, on the left, in the template's gold; Not now after it, white.
	frame.answers = ns.Widgets.Answers(content, { look = "panel", main = "Buy", other = "Not now", width = BUTTON_W, height = BUTTON_H,
		onMain = Guard(function()
			if not plan then return end
			if plan.sample then Close() return end -- a stand-in buys nothing
			if actions and actions.Buy and actions.Buy(plan) then Close() end
		end), onOther = Guard(function() Close() end) })
	frame.answers:SetPoint("BOTTOM", 0, BOTTOM)
	frame.buy, frame.notNow = frame.answers.main, frame.answers.other
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function DrawRow(row)
	local data = row.data
	local notHere = data.notHere == true
	row.item.icon:SetTexture(data.icon or 134400)
	row.item.icon:SetDesaturated(notHere)
	row.item:EnableMouse(not notHere)
	row.item.count:SetText(notHere and "" or Thousands(data.quantity or 0))
	row.item.count:SetShown(not notHere)
	row.name:SetFontObject(notHere and "GameFontDisable" or "GameFontHighlight")
	row.name:SetText(data.name or data.link or "?")
	row.left:SetShown(not notHere)
	row.right:SetShown(not notHere)
	row.price:SetShown(not notHere)
	row.guide:SetShown(notHere)
	if notHere then
		row.name:SetPoint("RIGHT", row.guide, "LEFT", -6, 0)
		row.plateColor = PLATE
	else
		local quantity = data.quantity or 0
		row.left:SetEnabled(quantity > 0)
		row.right:SetEnabled(quantity < Most(data))
		row.price:SetText(ns.Money(data.cost or 0))
		row.name:SetPoint("RIGHT", row.price, "LEFT", -6, 0)
		-- 0.97.3 (the user: "..."): a row the budget cut keeps the plain plate; the tooltip says
		-- how much was cut and why
		row.plateColor = PLATE
	end
	row.plate:SetColorTexture(row.plateColor[1], row.plateColor[2], row.plateColor[3], 1)
end

local function Height(count)
	return TOP + (INSET_PAD * 2 + count * ROW_STEP - (ROW_STEP - ROW_H)) + GAP_LIST + TOTAL_H + GAP_TOTAL + BUTTON_H + BOTTOM
end

-- The clip holds the drawer and, while it is out, the Add to restock panel: as tall as the taller of the two.
local function ClipHeight()
	local height = (frame and frame:IsShown()) and (frame:GetHeight() or 0) or 0
	if addMode then height = math.max(height, ADD_H) end
	return height + 2 * MARGIN
end

function Redraw()
	if not (frame and plan) then return end
	local total, any = 0, false
	for index, row in ipairs(rows) do
		local data = plan.rows[index]
		if row.data ~= data and not row.dropping then
			Motion.Stop(row, "drop")
			row:SetAlpha(1)
		end
		row.data = data
		row:SetShown(data ~= nil)
		if data then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", 4, -(INSET_PAD + (index - 1) * ROW_STEP))
			row:SetPoint("TOPRIGHT", -4, -(INSET_PAD + (index - 1) * ROW_STEP))
			DrawRow(row)
			total = total + (data.cost or 0)
			if not data.notHere and (data.quantity or 0) > 0 then any = true end
		end
	end
	frame.totalMoney:SetText(ns.Money(total))
	frame.buy:SetEnabled(any)
	local count = #plan.rows
	frame.list:SetHeight(INSET_PAD * 2 + count * ROW_STEP - (ROW_STEP - ROW_H))
	local height = Height(count)
	local ok, most = pcall(clip.merchant.GetHeight, clip.merchant)
	if ok and type(most) == "number" and most > 0 then height = math.min(height, most) end
	frame:SetHeight(height)
	clip:SetHeight(math.max(height + 2 * MARGIN, ClipHeight()))
end

--------------------------------------------------------------------------------
-- Motion
--------------------------------------------------------------------------------

-- x: 0 out, -WIDTH in (under the vendor's window: the clip hides it).
local function Place(x)
	frame.x = x
	frame:ClearAllPoints()
	frame:SetPoint("BOTTOMLEFT", clip, "BOTTOMLEFT", x - EDGE, MARGIN)
end

local function Reset()
	if amountBox then amountBox:Hide() end
	if frame then
		Motion.Stop(frame, "slide")
		frame:Hide()
		Place(-WIDTH)
	end
	if clip and not addMode then clip:Hide() end -- the Add to restock panel may be out in the same clip
	plan, actions, closing = nil, nil, false
	for _, row in ipairs(rows) do
		row.data, row.dropping = nil, nil
		Motion.Stop(row, "drop")
		row:SetAlpha(1)
	end
end

local function SlideOut(delay)
	closing = false
	clip:Show()
	frame:Show()
	clip:SetHeight(ClipHeight())
	local from = frame.x or -WIDTH
	Motion.Run(frame, "slide", SLIDE_OUT, delay or 0, function(p) Place(from + (0 - from) * p) end, nil, Motion.EaseOutStrong)
end

-- The Add to restock panel, gone at once (the vendor's window closed).
local function ResetAdd()
	addMode, parked, pending = nil, nil, nil
	if addPanel then
		Motion.Stop(addPanel, "slide")
		addPanel.done, addPanel.remove = nil, nil
		addPanel.edit:ClearFocus()
		addPanel:Hide()
		addPanel.x = -WIDTH
	end
end

-- now: at once (the vendor's window closed: the Add panel and this visit's X's go too); else slides in, 160 ms
-- ease-in. While the Add to restock panel is out the drawer is in already: what it would bring back goes (nothing left
-- to buy).
function Close(now)
	if now then
		ResetAdd()
		wipe(dropped)
	elseif addMode then
		parked, pending = nil, nil
		return
	end
	if not (frame and frame:IsShown()) then Reset() real = nil return end
	if ns.ContextMenuClose then ns.ContextMenuClose() end
	GameTooltip:Hide()
	local wasSample = plan and plan.sample
	if now then
		Reset()
		real = nil
		return
	end
	closing = true
	local from = frame.x or 0
	Motion.Run(frame, "slide", SLIDE_IN, 0, function(p) Place(from + (-WIDTH - from) * p) end, function()
		Reset()
		-- a stand-in that covered a real plan gives it back
		if wasSample and real then
			local back = real
			real = nil
			RD.Show(back.plan, back.actions)
		end
	end, EaseIn)
end
RD.Close = function(now) Guard(Close)(now) end

--------------------------------------------------------------------------------
-- The X: not this time (0.98.3)
--------------------------------------------------------------------------------

-- The row slides 24 right and fades (200 ms; Reduce motion: at once), then leaves the plan: the rows under it move up,
-- Total and Buy follow. Its item stays out of this visit's plans (Merchant.lua asks RD.Dropped); the last row gone,
-- the drawer slides in. Nothing is written.
function RD.Drop(row)
	local data = row and row.data
	if not (data and plan) or row.dropping or closing then return end
	row.dropping = true
	GameTooltip:Hide()
	-- out of this visit's plans at once (review: a re-plan during the slide brought it back); the amount box goes too
	-- (it stands under a row that shows another item after the shift)
	if data.itemID and not plan.sample then dropped[data.itemID] = true end
	if amountBox then amountBox:Hide() end
	local index = 1
	for i, r in ipairs(rows) do if r == row then index = i end end
	local y = -(INSET_PAD + (index - 1) * ROW_STEP)
	Motion.Run(row, "drop", DROP_TIME, 0, function(p)
		row:SetAlpha(1 - p)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 4 + DROP_SHIFT * p, y)
		row:SetPoint("TOPRIGHT", -4 + DROP_SHIFT * p, y)
	end, function()
		row.dropping = nil
		row:SetAlpha(1)
		if not plan then return end
		for i, r in ipairs(plan.rows) do
			if r == data then table.remove(plan.rows, i) break end
		end
		if #plan.rows == 0 then Close() return end
		Redraw()
	end, Motion.EaseOut)
end

-- This visit's left-out items (Merchant.lua's plan skips them); an item the player adds again comes back.
function RD.Dropped(itemID) return itemID ~= nil and dropped[itemID] == true end
function RD.Undrop(itemID) if itemID ~= nil then dropped[itemID] = nil end end

--------------------------------------------------------------------------------
-- Showing
--------------------------------------------------------------------------------

-- keepFrom: a plan whose counts the player changed carry over (by item).
local function ShowPlan(newPlan, newActions, keepFrom)
	local wasOut = frame:IsShown() and not closing and plan ~= nil
	if keepFrom and not keepFrom.sample and not newPlan.sample then
		local kept = {}
		for _, row in ipairs(keepFrom.rows) do if row.touched and not row.notHere then kept[row.itemID] = row.quantity end end
		plan, actions = newPlan, newActions
		for _, row in ipairs(plan.rows) do
			if kept[row.itemID] and not row.notHere then Set(row, kept[row.itemID]) end
		end
	else
		plan, actions = newPlan, newActions
	end
	for index = 1, #plan.rows do Row(index) end
	Redraw()
	if not wasOut then
		Place(frame.x or -WIDTH)
		SlideOut(OUT_DELAY)
	end
	return true
end

-- Merchant.lua's plan (Merchant.lua Plan: { rows, money, budget, junk, repair }) and its actions. Already out: redrawn
-- in place, the counts the player changed kept (by item). While the Add to restock panel is out the plan waits for it
-- to go. False when no vendor window is open.
function RD.Show(newPlan, newActions)
	local merchant = Merchant()
	if not (merchant and newPlan) then return false end
	if not frame then Build(merchant) end
	if ns.RestockLists and ns.RestockLists.Dock then ns.RestockLists.Dock() end
	-- the rows the X left out this visit stay out
	if not newPlan.sample then
		for index = #newPlan.rows, 1, -1 do
			if dropped[newPlan.rows[index].itemID] then table.remove(newPlan.rows, index) end
		end
	end
	-- More rows than fit: the greyed ones go first, then the last (the player's own list comes last).
	while #newPlan.rows > MAX_ROWS do
		local drop = #newPlan.rows
		for index = #newPlan.rows, 1, -1 do
			if newPlan.rows[index].notHere then drop = index break end
		end
		table.remove(newPlan.rows, drop)
	end
	if #newPlan.rows == 0 then Close() return true end
	if addMode then
		pending = { plan = newPlan, actions = newActions }
		return true
	end
	local wasOut = frame:IsShown() and not closing and plan ~= nil
	return ShowPlan(newPlan, newActions, wasOut and plan or nil)
end

--------------------------------------------------------------------------------
-- Add to restock (0.97.3; 0.98.3: a panel in the drawer's place, docs/specs/2026-10-21-restock-v2.md 6)
--------------------------------------------------------------------------------

-- An Alt-click on a vendor's item must not put it on the list by itself (the user, 0.97.3) and the box must not lie over
-- the vendor's window (0.98.3): the panel slides out of the drawer's clip - beside the vendor's window (or the restock
-- list window docked to it), bottom-aligned - with the item, how many to keep (a stack to start with, selected: type
-- and Enter adds), Add to list / Cancel; an item already on the list: "Restock list", its count, Save / Cancel and
-- Remove. The drawer, when out, slides in first and comes back after, planned again (the counts the player changed
-- kept); without it the panel comes and goes alone.

local function PlaceAdd(x)
	addPanel.x = x
	addPanel:ClearAllPoints()
	addPanel:SetPoint("BOTTOMLEFT", clip, "BOTTOMLEFT", x - EDGE, MARGIN)
end

-- The panel slides in; then the plan Merchant.lua asked for meanwhile, else the drawer it slid in for, comes back.
-- callback: the list's change (it runs first, so the plan after it is the one shown).
local function EndAdd(callback)
	if addMode ~= "open" then return end
	addMode = "closing"
	addPanel.done, addPanel.remove = nil, nil
	addPanel.edit:ClearFocus()
	GameTooltip:Hide()
	if callback then callback() end
	if addMode ~= "closing" then return end -- the vendor's window closed meanwhile
	local from = addPanel.x or 0
	Motion.Run(addPanel, "slide", SLIDE_IN, 0, function(p) PlaceAdd(from + (-WIDTH - from) * p) end, function()
		addPanel:Hide()
		addMode = nil
		local back, keepFrom = pending or parked, parked and parked.plan
		pending, parked = nil, nil
		-- never out in a fight (decisions "The drawer"): it waits for the next vendor window then
		if back and Merchant() and frame and not InCombatLockdown() then
			ShowPlan(back.plan, back.actions, keepFrom)
		elseif not (frame and frame:IsShown()) then
			clip:Hide()
		end
	end, EaseIn)
end

local function BuildAdd()
	local box = CreateFrame("Frame", "SpookieUIRestockAdd", clip)
	box:SetSize(WIDTH, ADD_H)
	box:EnableMouse(true)
	box:Hide()
	box.x = -WIDTH
	Skin(box)
	local content = CreateFrame("Frame", nil, box)
	content:SetAllPoints()
	box.title = Font(content, "GameFontNormal")
	box.title:SetPoint("TOP", 0, -5)
	-- The item as a drawer row shows it: Blizzard's slot art round the icon, the name on the dark plate.
	box.inset = CreateFrame("Frame", nil, content, "InsetFrameTemplate")
	box.inset:SetPoint("TOPLEFT", 6, -TOP)
	box.inset:SetPoint("TOPRIGHT", -6, -TOP)
	box.inset:SetHeight(52)
	box.plate = box.inset:CreateTexture(nil, "BACKGROUND", nil, 2)
	box.plate:SetPoint("TOPLEFT", 50, -7)
	box.plate:SetPoint("BOTTOMRIGHT", -4, 7)
	box.plate:SetColorTexture(PLATE[1], PLATE[2], PLATE[3], 1)
	box.icon = box.inset:CreateTexture(nil, "ARTWORK")
	box.icon:SetSize(37, 37)
	box.icon:SetPoint("LEFT", 8, 0)
	box.slot = box.inset:CreateTexture(nil, "OVERLAY")
	box.slot:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	box.slot:SetSize(64, 64)
	box.slot:SetPoint("CENTER", box.icon, "CENTER", 0, -1)
	box.name = Font(box.inset, "GameFontHighlight")
	box.name:SetPoint("LEFT", 58, 0)
	box.name:SetPoint("RIGHT", -10, 0)
	box.name:SetJustifyH("LEFT")
	box.name:SetWordWrap(true)
	if box.name.SetMaxLines then box.name:SetMaxLines(2) end
	box.keep = Font(content, "GameFontNormal")
	box.keep:SetPoint("TOPLEFT", 16, -(TOP + 52 + 17))
	box.keep:SetText("Keep")
	box.edit = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
	box.edit:SetSize(80, 20)
	box.edit:SetPoint("LEFT", box.keep, "RIGHT", 14, 0)
	box.edit:SetAutoFocus(false)
	box.edit:SetNumeric(true)
	box.edit:SetMaxLetters(5)
	box.edit:SetJustifyH("CENTER")
	local function Save()
		local n = tonumber(box.edit:GetText())
		local done = box.done
		EndAdd((done and n and n > 0) and function() done(n) end or nil)
	end
	box.edit:SetScript("OnEnterPressed", Guard(Save))
	box.edit:SetScript("OnEscapePressed", Guard(function() EndAdd(nil) end))
	box.drop = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
	box.drop:SetSize(84, 20)
	box.drop:SetPoint("TOPRIGHT", -12, -(TOP + 52 + 11))
	box.drop:SetText("Remove")
	if box.drop.SetNormalFontObject and rawget(_G, "GameFontNormalSmall") then
		box.drop:SetNormalFontObject(GameFontNormalSmall)
		box.drop:SetHighlightFontObject(GameFontHighlightSmall)
	end
	box.drop:SetScript("OnClick", Guard(function()
		local remove = box.remove
		EndAdd(remove)
	end))
	-- The answers (docs/DESIGN.md 4 "Answers"): Add to list / Save first, in gold; Cancel after it, white.
	box.answers = ns.Widgets.Answers(content, { look = "panel", main = "Add to list", other = "Cancel", width = 104, height = BUTTON_H,
		onMain = Guard(Save), onOther = Guard(function() EndAdd(nil) end) })
	box.answers:SetPoint("BOTTOM", 0, BOTTOM)
	box.ok, box.cancel = box.answers.main, box.answers.other
	-- A fight lets go of the keyboard (the panel stays: Cancel or Esc closes it).
	box:SetScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	box:SetScript("OnHide", function(self) self:UnregisterAllEvents() end)
	box:SetScript("OnEvent", function(self) self.edit:ClearFocus() end)
	addPanel = box
	return box
end

-- item = { name, icon, count, onList }; done(n) saves n, remove() takes it off. owner: the vendor's item button (the
-- panel no longer stands by it; kept for the callers).
function RD.AskAdd(owner, item, done, remove)
	local merchant = Merchant()
	if not (merchant and item) then return end
	if not frame then Build(merchant) end
	if ns.RestockLists and ns.RestockLists.Dock then ns.RestockLists.Dock() end
	local box = addPanel or BuildAdd()
	if amountBox then amountBox:Hide() end
	if ns.ContextMenuClose then ns.ContextMenuClose() end
	box.done, box.remove = done, remove
	box.title:SetText(item.onList and "Restock list" or "Add to restock")
	box.icon:SetTexture(item.icon or 134400)
	box.name:SetText(item.name or "")
	box.ok:SetText(item.onList and "Save" or "Add to list")
	box.drop:SetShown(item.onList and true or false)
	box.edit:SetText(tostring(item.count or 1))
	-- the keyboard once the panel shows (review: a hidden edit box cannot hold it)
	local function Focus()
		box.edit:SetFocus()
		box.edit:HighlightText()
	end
	if addMode == "open" then Focus() return end -- out already: another item in it
	addMode = "open"
	clip:Show()
	clip:SetHeight(ClipHeight())
	local function Out()
		if addMode ~= "open" then return end
		box:Show()
		Focus()
		clip:SetHeight(ClipHeight())
		local from = box.x or -WIDTH
		Motion.Run(box, "slide", SLIDE_OUT, 0, function(p) PlaceAdd(from + (0 - from) * p) end, nil, Motion.EaseOutStrong)
	end
	if RD.Shown() then
		-- the drawer slides in (as Not now does), its plan kept for after
		if plan and not plan.sample then parked = { plan = plan, actions = actions } end
		closing = true
		GameTooltip:Hide()
		local from = frame.x or 0
		Motion.Run(frame, "slide", SLIDE_IN, 0, function(p) Place(from + (-WIDTH - from) * p) end, function()
			Reset()
			Out()
		end, EaseIn)
	else
		Out()
	end
end
function RD.AddBox() return addPanel end -- harness
function RD.AddShown() return addMode == "open" end
-- The drawer is in for the Add to restock panel and comes back after it (Merchant.lua plans again for it).
function RD.Parked() return addMode ~= nil and (parked ~= nil or pending ~= nil) end

function RD.Shown() return frame ~= nil and frame:IsShown() and not closing and plan ~= nil end
function RD.Frame() return frame end
function RD.Clip() return clip end
function RD.Rows() return rows end
function RD.Plan() return plan end
-- The amount box (harness): open it for a row's item, and the box itself.
RD.AskAmount = function(index) local row = rows[index] if row and row.data then Guard(AskAmount)(row.data, row.item) end end
function RD.AmountBox() return amountBox end

--------------------------------------------------------------------------------
-- The stand-in (the self-test at an open vendor; docs/mockups v2's rows): nothing in it buys, saves or guides
--------------------------------------------------------------------------------

local function StandIn()
	local function Row(itemID, name, lot, price, exact, have, want, quantity, kind, extra)
		local row = { entry = { kind = kind, item = itemID, band = 1, note = "fits your quiver: 1,000" }, itemID = itemID, name = name,
			icon = C_Item.GetItemIconByID(itemID) or 134400, lot = lot, price = price, exact = exact, maxStack = lot > 1 and lot or 20,
			available = -1, have = have, target = have + want, want = want, quantity = quantity }
		for k, v in pairs(extra or {}) do row[k] = v end
		row.cost = RL().Cost(row, quantity)
		return row
	end
	return { sample = true, money = 242, budget = 121, junk = 115, repair = 45, rows = {
		Row(2512, "Rough Arrow", 200, 10, true, 112, 1288, 808, "ammo", { cut = "budget" }),
		Row(159, "Refreshing Spring Water", 5, 25, false, 2, 10, 10, "drink"),
		Row(4540, "Tough Hunk of Bread", 1, 5, false, 0, 6, 6, "food"),
		{ entry = { kind = "food", band = 1 }, notHere = true, itemID = 117, name = "Tough Jerky", icon = C_Item.GetItemIconByID(117) or 134400,
			have = 3, target = 10, want = 0, quantity = 0, cost = 0 },
	} }
end

-- Sample(true): the stand-in in the drawer (a real plan on screen comes back after it); false when no vendor window is
-- open. Sample(false): the stand-in closes at once.
function RD.Sample(on)
	if on then
		if not Merchant() then return false end
		if plan and not plan.sample then real = { plan = plan, actions = actions } end
		if frame and frame:IsShown() then
			Motion.Stop(frame, "slide")
			plan, actions = nil, nil
			closing = false
		end
		return RD.Show(StandIn(), {})
	end
	if plan and plan.sample then
		local back = real
		real = nil
		Reset()
		if back then RD.Show(back.plan, back.actions) end
	end
	return true
end
function RD.SampleShown() return RD.Shown() and plan.sample == true end
