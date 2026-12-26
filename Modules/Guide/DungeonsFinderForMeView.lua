-- Guide > For me's window, v4 "Blizzard's own panel" (2026-11-18; the user's 17-point yes on the evaluation against the
-- Character frame, memory blizzard-standard-panels). The left pane IS the Camelot Character frame's left pane, copied
-- from Forever's own source (references/wow-ui-source-forever, Blizzard_UIPanels_Game/Camelot/CharacterFrame.xml and
-- PaperDollFrame.xml / .lua): 398 wide, its background, the rock strip with the level line, the ModelScene with
-- Blizzard's own mouse handling (PanningModelSceneMixinTemplate: left-drag turns, the wheel zooms, right-drag pans) and
-- its zoom / rotate buttons (ModelSceneControlFrameTemplate), the race painting (desaturated, the race's overlay alpha),
-- the item slots as ItemButtons on UI-Character-Info-GearSlot at their spots (head 24,-60, hands -20,-60, 6 apart, the
-- weapons from the pane's bottom). The right pane is the stats pane's material (UI-Character-Info-Stat-BG,
-- common-framedivider) with the list: Blizzard's reputation bar (ColoredProgressBarTemplate) for the set, a
-- ScrollFrameTemplate list with its MinimalScrollBar in a lane of its own, native font objects at their own sizes.
--
-- Hover is GameTooltip, as the paper doll does it (PaperDollItemSlotButton_OnEnter): ANCHOR_RIGHT on the slot or the
-- row, the item (a slot: what you wear; a row: that item, Shift compares), then For me's lines under it; refreshed
-- through owner.UpdateTooltip like Blizzard's (TOOLTIP_UPDATE_TIME). No tooltip fades: Blizzard's UI tooltips only
-- Show / Hide. A row under the pointer also tries its item on the model (120 ms rest, native form: rulebook).
--
-- No text may end in "...": names are one line in a column wide enough for every real name, source lines wrap to two
-- (docs/harness/forme4.lua and the uisim forme scenario run the user's Pre-BiS list and fail on any truncation).

local _, ns = ...

local ForMe = ns.ForMe
local Kit = ns.ForMeKit
local K = ns.DungeonFinderKit
local A = K.A
local Guard = K.Guard
local Lift = K.Lift
local FM, LEFT, RIGHT, WEAPONS, ORDER, UNSCORED = Kit.FM, Kit.LEFT, Kit.RIGHT, Kit.WEAPONS, Kit.ORDER, Kit.UNSCORED
local SLOT_NAME, SLOT_ART, SHOW, INV = Kit.SLOT_NAME, Kit.SLOT_ART, Kit.SHOW, Kit.INV
local FS, ShowKey, View, Trees, Spec = Kit.FS, Kit.ShowKey, Kit.View, Kit.Trees, Kit.Spec
local MIN_POINTS, Kept, watch, requested, Current = Kit.MIN_POINTS, Kit.Kept, Kit.watch, Kit.requested, Kit.Current
local Plural, Worths, WorthText, SPEC_NOTE = Kit.Plural, Kit.Worths, Kit.WorthText, Kit.SPEC_NOTE
local ChooseSlot, GoThere, SetShow, SetSpec = Kit.ChooseSlot, Kit.GoThere, Kit.SetShow, Kit.SetSpec
local M = ForMe.Model
local DOT = "  ·  "

-- This file's parts (one table: the chunk stays well under Lua's 200 locals).
local V = {}
ForMe.View = V
local Draw -- below

-- Blizzard's colours for tooltip lines (SharedColorConstants), with their values when the globals are not there.
local function Rgb(color, r, g, b)
	if type(color) == "table" and type(color.r) == "number" then return color.r, color.g, color.b end
	return r, g, b
end
local GOLD = { Rgb(rawget(_G, "NORMAL_FONT_COLOR"), 1, 0.82, 0) }
local WHITE = { Rgb(rawget(_G, "HIGHLIGHT_FONT_COLOR"), 1, 1, 1) }
local GREEN = { Rgb(rawget(_G, "GREEN_FONT_COLOR"), 0.1, 1, 0.1) }
local GREY = { Rgb(rawget(_G, "GRAY_FONT_COLOR"), 0.5, 0.5, 0.5) }

-- A font string on one of Blizzard's font objects at its own size (no SetFont: the object's file, size and colour).
local function Text(parent, object, layer, sub)
	local fs = parent:CreateFontString(nil, layer or "ARTWORK", object)
	if sub and fs.SetDrawLayer then fs:SetDrawLayer(layer or "ARTWORK", sub) end
	fs:SetJustifyH("LEFT")
	return fs
end
V.Text = Text

-- An atlas when the client has it (atlas size on request); false when not.
local function Atlas(tex, name, useSize)
	if A.HasAtlas(name) then
		tex:SetAtlas(name, useSize and true or false)
		return true
	end
	return false
end
V.Atlas = Atlas

--------------------------------------------------------------------------------
-- Item buttons: Blizzard's ItemButton (37 x 37: the quick-slot frame masked to the square, IconBorder for quality)
--------------------------------------------------------------------------------

function V.ItemButton(parent, size)
	local ok, b = pcall(CreateFrame, "ItemButton", nil, parent)
	if not (ok and type(b) == "table") then b = CreateFrame("Button", nil, parent) end
	b:SetSize(size or 37, size or 37)
	-- (a plain Button, or the harness's stand-in, has none of the intrinsic's parts)
	if type(rawget(b, "icon")) ~= "table" and type(b.icon) ~= "table" then
		b.icon = b:CreateTexture(nil, "BORDER")
		b.icon:SetAllPoints()
	end
	if type(b.IconBorder) ~= "table" then
		b.IconBorder = b:CreateTexture(nil, "OVERLAY")
		b.IconBorder:SetTexture("Interface\\Common\\WhiteIconFrame")
		b.IconBorder:SetSize(size or 37, size or 37)
		b.IconBorder:SetPoint("CENTER")
		b.IconBorder:Hide()
	end
	-- The check: the list's #1 worn here (the only mark For me adds to Blizzard's slot).
	b.check = b:CreateTexture(nil, "OVERLAY", nil, 7)
	if not Atlas(b.check, "worldquest-tracker-checkmark") then b.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready") end
	b.check:SetSize(16, 16)
	b.check:SetPoint("BOTTOMRIGHT", 2, -2)
	b.check:Hide()
	return b
end

-- What the button shows: an item (its icon and quality border, as the paper doll's SetItemButtonQuality) or an empty
-- slot (its slot art, no border).
function V.SetItem(b, icon, quality, link)
	if type(SetItemButtonTexture) == "function" then pcall(SetItemButtonTexture, b, icon) else b.icon:SetTexture(icon) end
	b.icon:SetDesaturated(false)
	b.icon:SetVertexColor(1, 1, 1)
	b.icon:Show()
	if type(SetItemButtonQuality) == "function" and pcall(SetItemButtonQuality, b, quality, link) then return end
	if type(quality) == "number" and quality >= 2 then
		b.IconBorder:SetVertexColor(A.QualityColor(quality))
		b.IconBorder:Show()
	else
		b.IconBorder:Hide()
	end
end

function V.SetEmpty(b, art)
	V.SetItem(b, art, nil, nil)
	b.IconBorder:Hide()
end

local function SlotArt(slot)
	if GetInventorySlotInfo and SLOT_NAME[slot] then
		local ok, _, texture = pcall(GetInventorySlotInfo, SLOT_NAME[slot])
		if ok and (type(texture) == "string" or type(texture) == "number") then return texture end
	end
	return "Interface\\Paperdoll\\UI-PaperDoll-Slot-" .. SLOT_ART[slot]
end
V.SlotArt = SlotArt

--------------------------------------------------------------------------------
-- The model: Blizzard's character sheet scene (ModelSceneUtil.SetUpCharacterSheetScene's steps, always the native form)
--------------------------------------------------------------------------------

local TRY_REST = 0.12
local tryToken = 0
local ammo = false -- a hunter's ammo slot on the doll (UnitUsesAmmo, read at the build)

local SCENE_ID = 595 -- CHARACTER_SHEET_MODEL_SCENE_ID (Blizzard_SharedXMLBase/ModelSceneUtil.lua)

function V.SetUpScene(fm)
	local scene = fm.scene
	if not scene then return end
	if scene.ReleaseAllActors then pcall(scene.ReleaseAllActors, scene) end
	if scene.TransitionToModelSceneID then
		pcall(scene.TransitionToModelSceneID, scene, SCENE_ID, rawget(_G, "CAMERA_TRANSITION_TYPE_IMMEDIATE"), rawget(_G, "CAMERA_MODIFICATION_TYPE_DISCARD"), true)
	end
	local ok, actor = false, nil
	if scene.GetPlayerActor then ok, actor = pcall(scene.GetPlayerActor, scene) end
	fm.actor = ok and type(actor) == "table" and actor or nil
	V.Redress(fm)
end

-- The player on the actor again (an equipment change, a try-on undone without Dress): always the native form - a
-- costume or shapeshift is a creature model, and armour put on one kills the client (rulebook, 2026-10-11 crashes).
function V.Redress(fm)
	local actor = fm and fm.actor
	if not (actor and actor.SetModelByUnit) then return end
	local sheathe = GetSheathState and GetSheathState() == 1 or false
	tryToken = tryToken + 1 -- a try-on asked before this lands on the old model: dropped
	local ok, set = pcall(actor.SetModelByUnit, actor, "player", sheathe, true, false, true)
	fm.modelOk = ok and set ~= false
	local blend = rawget(_G, "Enum") and Enum.ModelBlendOperation and Enum.ModelBlendOperation.None
	if blend and actor.SetAnimationBlendOperation then pcall(actor.SetAnimationBlendOperation, actor, blend) end
	fm.triedOn = nil
end
Kit.Redress = V.Redress

function V.TryOn(fm, link)
	local actor = fm.actor
	if not (actor and link and actor.TryOn) then return end
	if CursorHasItem and CursorHasItem() then return end
	tryToken = tryToken + 1
	local token = tryToken
	C_Timer.After(TRY_REST, Guard(function()
		if token ~= tryToken or fm.actor ~= actor then return end
		-- Only a loaded model with a file of its own (rulebook: TryOn on a model without one asserts in the engine).
		if not fm.modelOk or not (actor.IsLoaded and actor.GetModelFileID) then return end
		local okLoaded, loaded = pcall(actor.IsLoaded, actor)
		local okFile, file = pcall(actor.GetModelFileID, actor)
		if not (okLoaded and loaded and okFile and file) then return end
		if pcall(actor.TryOn, actor, link) then fm.triedOn = link end
	end))
end

function V.DressBack(fm)
	tryToken = tryToken + 1
	local actor = fm.actor
	if not (actor and fm.triedOn) then return end
	fm.triedOn = nil
	if not (actor.Dress and pcall(actor.Dress, actor)) then V.Redress(fm) end
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

-- Our frame over the window's content, one level above the other modes' insets so it covers them.
function V.BuildInset(panel, fm)
	local inset = CreateFrame("Frame", nil, panel)
	A.UseOwnLevel(inset)
	Lift(inset, 11)
	inset:SetPoint("TOPLEFT", FM.INSET_X, -FM.INSET_Y)
	inset:SetSize(FM.INSET_W, FM.INSET_H)
	-- Under both panes: black, so nothing of the other modes shows through a gap.
	A.Solid(inset, "BACKGROUND", 0, 0, 0, 1, -8):SetAllPoints()
	fm.inset = inset
	local root = CreateFrame("Frame", nil, inset)
	Lift(root, 12)
	root:SetPoint("TOPLEFT", 0, 0)
	root:SetSize(FM.INSET_W, FM.INSET_H)
	fm.root = root
end

-- A star on its own frame (so it can scale when it lands): the BiS picker's rows (DungeonsFinderBiS.lua).
function ForMe.NewStar(parent, w, h)
	local star = CreateFrame("Frame", nil, parent)
	star:SetSize(w, h)
	star.tex = star:CreateTexture(nil, "OVERLAY")
	star.tex:SetAllPoints()
	Kit.SetStar(star.tex, "gold")
	star:Hide()
	return star
end

-- The star landing (Set as BiS): alpha 0 -> 1 and scale 0.6 -> 1, 140 ms ease-out, after delay.
function ForMe.Land(star, delay)
	if not star then return end
	star:SetAlpha(0)
	star:SetScale(0.6)
	A.Animate(star, "land", 0.14, delay or 0, function(p)
		star:SetAlpha(p)
		star:SetScale(0.6 + 0.4 * p)
	end, function() star:SetAlpha(1) star:SetScale(1) end, A.EaseOut, true)
end

-- A dropdown in WowStyle1DropdownTemplate's look on a plain button of ours (Blizzard_Menu/Mainline/MenuTemplates.xml:
-- common-dropdown-textholder around the field, common-dropdown-a-button at its right) - never a DropdownButton: Blizzard's
-- menu manager entered from addon code kills the client (UI/ContextMenu.lua); our menu opens under it.
function V.Dropdown(panel, x, width)
	local dd = CreateFrame("Button", nil, panel)
	Lift(dd, 15)
	dd:SetPoint("TOPLEFT", x, -FM.DD_Y)
	dd:SetSize(width, FM.DD_H)
	dd:RegisterForClicks("LeftButtonUp")
	dd.bg = dd:CreateTexture(nil, "BACKGROUND")
	dd.arrow = dd:CreateTexture(nil, "OVERLAY")
	if Atlas(dd.bg, "common-dropdown-textholder") and Atlas(dd.arrow, "common-dropdown-a-button", true) then
		dd.atlas = true
		dd.bg:SetPoint("TOPLEFT", -8, 7)
		dd.bg:SetPoint("BOTTOMRIGHT", 8, -9)
		dd.arrow:SetPoint("RIGHT", 1, -3)
	else
		dd.bg:SetAllPoints()
		dd.bg:SetColorTexture(0.05, 0.045, 0.04, 1)
		dd.arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
		dd.arrow:SetSize(22, 22)
		dd.arrow:SetPoint("RIGHT", -1, 0)
	end
	dd.text = Text(dd, "GameFontHighlight")
	dd.text:SetPoint("LEFT", 9, 0)
	dd.text:SetPoint("RIGHT", dd.arrow, "LEFT", -2, 0)
	dd.text:SetWordWrap(false)
	dd:HookScript("OnEnter", function(self)
		if self.atlas and A.HasAtlas("common-dropdown-a-button-hover") then self.arrow:SetAtlas("common-dropdown-a-button-hover", true) end
	end)
	dd:HookScript("OnLeave", function(self)
		if self.atlas then self.arrow:SetAtlas("common-dropdown-a-button", true) end
	end)
	return dd
end

local function WeightsMenu(root, panel)
	local spec = Spec()
	local trees = Trees(spec.class)
	root:CreateTitle("Weights")
	if not trees then
		local radio = root:CreateRadio("Old role weights (" .. spec.name .. ")", function() return true end, function() end)
		if radio and radio.SetEnabled then radio:SetEnabled(false) end
		return
	end
	local fromName = trees[spec.talentTab] and trees[spec.talentTab].name or "?"
	root:CreateRadio(("From talents (%s)"):format(fromName), function() return Spec().state ~= "chosen" end, function() SetSpec(panel, nil) end)
	for tab, entry in ipairs(trees) do
		root:CreateRadio(entry.name, function() local s = Spec() return s.state == "chosen" and s.tab == tab end, function() SetSpec(panel, tab) end)
	end
end

-- The tree dropdown's menu: the weights, then how far ahead Upgrades looks.
function ForMe.TreeMenu(owner, panel)
	ns.DropdownMenu(owner, function(_, root)
		WeightsMenu(root, panel)
		root:CreateDivider()
		root:CreateTitle("Upgrades show")
		for _, show in ipairs(SHOW) do
			root:CreateRadio(show.label, function() return ShowKey() == show.key end, function() SetShow(panel, show.key) end)
		end
		root:CreateCheckbox("Raid drops", function() return Kit.RaidsOn() end, function() Kit.SetRaids(panel, not Kit.RaidsOn()) end)
	end, { style = "blizzard" })
end

local function TreeTip(self)
	local spec = Spec()
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
	GameTooltip:SetText("Weighed for " .. spec.name, 1, 1, 1)
	if spec.legacy then
		GameTooltip:AddLine("The sim has no weights for your class: For me's old role weights.", GREY[1], GREY[2], GREY[3], true)
	elseif spec.state == "chosen" then
		GameTooltip:AddLine("Chosen; your talents: " .. tostring(((Trees(spec.class) or {})[spec.talentTab] or {}).name) .. ".", GREY[1], GREY[2], GREY[3], true)
	elseif spec.state == "none" then
		GameTooltip:AddLine(("Under %d talent points in one tree (or a tie): your class's levelling tree."):format(MIN_POINTS), GREY[1], GREY[2], GREY[3], true)
	else
		GameTooltip:AddLine(Plural(spec.points, "talent point", "talent points") .. " in " .. spec.name .. " (" .. SPEC_NOTE.talents .. ").", GREY[1], GREY[2], GREY[3], true)
	end
	local list, main = Worths(spec)
	if main then
		GameTooltip:AddLine(" ")
		for i = 1, math.min(5, #list) do GameTooltip:AddLine(WorthText(list[i], main), 1, 1, 1) end
	end
	GameTooltip:AddLine("Click: the weights, and how far ahead Upgrades looks", GREY[1], GREY[2], GREY[3], true)
	GameTooltip:Show()
end

-- Blizzard's top tab (PanelTopTabButtonTemplate, PanelTemplates_SelectTab / DeselectTab); a plain button standing in
-- where the template is missing.
function V.TopTab(panel, text)
	local ok, tab = pcall(CreateFrame, "Button", nil, panel, "PanelTopTabButtonTemplate")
	if not (ok and type(tab) == "table") then tab = CreateFrame("Button", nil, panel) tab:SetSize(90, 32) end
	if tab.SetText then tab:SetText(text) end
	if type(tab.Text) ~= "table" then
		tab.Text = Text(tab, "GameFontNormalSmall")
		tab.Text:SetPoint("CENTER", 0, -4)
		tab.Text:SetText(text)
	end
	if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, tab, 0) end
	return tab
end

function V.SetTabSelected(tab, on)
	local fn = on and rawget(_G, "PanelTemplates_SelectTab") or rawget(_G, "PanelTemplates_DeselectTab")
	if not (fn and pcall(fn, tab)) then
		if tab.SetEnabled then tab:SetEnabled(not on) end
		A.Color(tab.Text, on and A.WHITE_INK or A.GOLD)
	end
end

-- The tab line: "BiS lists" and "Upgrades" standing on the panes' top edge, the tree and the list dropdowns at the right.
function V.BuildTabLine(panel, fm)
	fm.tabs = {}
	local prev
	for _, def in ipairs({ { "bis", "BiS lists" }, { "up", "Upgrades" } }) do
		local tab = V.TopTab(panel, def[2])
		Lift(tab, 15)
		if prev then
			tab:SetPoint("BOTTOMLEFT", prev, "BOTTOMRIGHT", FM.TAB_GAP, 0)
		else
			tab:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", FM.TAB_X, -FM.INSET_Y)
		end
		tab.view = def[1]
		tab:SetScript("OnClick", Guard(function(self) V.SetView(panel, self.view) end))
		fm.tabs[def[1]] = tab
		prev = tab
	end
	fm.treeDD = V.Dropdown(panel, FM.TREE_X, FM.TREE_W)
	fm.treeDD:SetScript("OnClick", Guard(function(self) GameTooltip:Hide() ForMe.TreeMenu(self, panel) end))
	fm.treeDD:SetScript("OnEnter", Guard(TreeTip))
	fm.treeDD:SetScript("OnLeave", A.HideTip)
	fm.listDD = V.Dropdown(panel, FM.LISTDD_X, FM.LISTDD_W)
	fm.listDD:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		if ns.BiS and ns.BiS.ListMenu then ns.BiS.ListMenu(self, panel) end
	end))
	fm.listDD:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
		GameTooltip:SetText("BiS lists", 1, 1, 1)
		GameTooltip:AddLine("One pick and its backups per slot, for this class, on every character; the ready-made Pre-BiS lists are here too.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	fm.listDD:SetScript("OnLeave", A.HideTip)
	fm.tabLine = { fm.tabs.bis, fm.tabs.up, fm.treeDD, fm.listDD }
end

-- Where a slot sits (pane units from the pane's top left, the slot's top left): Blizzard's paper doll.
local function SlotXY(slot)
	for i, key in ipairs(LEFT) do if key == slot then return FM.LX, FM.Y0 + (i - 1) * FM.STEP end end
	for i, key in ipairs(RIGHT) do if key == slot then return FM.RX, FM.Y0 + (i - 1) * FM.STEP end end
	-- The weapons: the main hand's bottom centre at the pane's bottom centre (-40, 30), (-60, 30) with an ammo slot
	-- (PaperDollItemSlotButton_OnLoad), the next ones 6 to the right.
	local dx = ammo and FM.MAIN_DX_AMMO or FM.MAIN_DX
	local mainX = FM.DOLL_W / 2 + dx - FM.SLOT / 2
	for i, key in ipairs(WEAPONS) do if key == slot then return mainX + (i - 1) * FM.STEP, FM.WY end end
	if slot == "ammo" then return mainX + 2 * FM.STEP + FM.SLOT + FM.AMMO_GAP, FM.WY + (FM.SLOT - FM.AMMO) / 2 end
	return 0, 0
end
ForMe.SlotXY = SlotXY

-- One doll slot: an ItemButton on the gear-slot frame (UI-Character-Info-GearSlot at its own size, behind the button).
function V.NewDollSlot(fm, panel, slot)
	local holder = fm.slotLayer
	local frame = holder:CreateTexture(nil, "BACKGROUND", nil, 1)
	if not Atlas(frame, "UI-Character-Info-GearSlot", true) then frame:SetColorTexture(0, 0, 0, 0.5) frame:SetSize(FM.GEAR, FM.GEAR) end
	local b = V.ItemButton(holder, FM.SLOT)
	b.key = slot
	b.frame = frame
	frame:SetPoint("CENTER", b, "CENTER", 0, 0)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnEnter", Guard(function(self) V.SlotTip(fm, self) end))
	b:SetScript("OnLeave", function(self) V.Leave(fm, self) end)
	b.UpdateTooltip = function(self) if GameTooltip:IsOwned(self) then V.SlotTip(fm, self) end end
	b:SetScript("OnClick", Guard(function(self, button)
		local w = Current().worn[self.key]
		if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
			if w and w.link then ChatEdit_InsertLink(w.link) end
			return
		end
		if UNSCORED[self.key] then return end
		-- Right-click: the slot picker (the list's picks for this slot, edited) out of the slot.
		if button == "RightButton" then
			GameTooltip:Hide()
			if ns.BiS and ns.BiS.OpenPicker then ns.BiS.OpenPicker(panel, self.key) end
			return
		end
		ChooseSlot(panel, self.key)
	end))
	return b
end

-- The ammo slot (hunters): Blizzard's small one (27, UI-Character-Info-GearSlotSmall, the arrow), shown, never scored.
function V.NewAmmoSlot(fm)
	local holder = fm.slotLayer
	local b = V.ItemButton(holder, FM.AMMO)
	b.key = "ammo"
	local frame = holder:CreateTexture(nil, "BACKGROUND", nil, 1)
	if Atlas(frame, "UI-Character-Info-GearSlotSmall", true) then frame:SetPoint("CENTER", b, "CENTER", 0, 0) else frame:Hide() end
	local arrow = holder:CreateTexture(nil, "BACKGROUND", nil, 2)
	if Atlas(arrow, "UI-Character-Info-GearSlot-Arrow", true) then arrow:SetPoint("RIGHT", b, "LEFT", 6, 0) else arrow:Hide() end
	local normal = b.GetNormalTexture and b:GetNormalTexture()
	if type(normal) == "table" and normal.SetSize then normal:SetSize(47, 47) end
	b.IconBorder:Hide()
	b.count = type(b.Count) == "table" and b.Count or Text(b, "NumberFontNormal", "ARTWORK")
	b.count:ClearAllPoints()
	b.count:SetPoint("BOTTOMRIGHT", -1, 2)
	b:SetScript("OnEnter", Guard(function(self) V.SlotTip(fm, self) end))
	b:SetScript("OnLeave", function(self) V.Leave(fm, self) end)
	b.UpdateTooltip = function(self) if GameTooltip:IsOwned(self) then V.SlotTip(fm, self) end end
	b:SetScript("OnClick", nil)
	return b
end

local function AmmoInv()
	if GetInventorySlotInfo then
		local ok, id = pcall(GetInventorySlotInfo, "AmmoSlot")
		if ok and type(id) == "number" then return id end
	end
	return 0
end

-- The level line in the rock strip, as PaperDollFrame_SetLevel writes it.
local function LevelText()
	local _, class = UnitClass("player")
	local name = UnitClass("player")
	local level = UnitLevel("player")
	local colors = rawget(_G, "RAID_CLASS_COLORS")
	local color = colors and class and colors[class] and colors[class].colorStr
	local fmt = rawget(_G, "PLAYER_LEVEL_NO_SPEC")
	if type(fmt) == "string" and color then
		local ok, text = pcall(string.format, fmt, level, color, name)
		if ok then return text end
	end
	return ("Level %s %s"):format(tostring(level), tostring(name))
end

-- The left pane: Blizzard's (CharacterFrame.LeftPaneHost + PaperDollFrame's strip, model scene and slots).
function V.BuildDoll(panel, fm)
	local pane = CreateFrame("Frame", nil, fm.root)
	pane:SetPoint("TOPLEFT", FM.DOLL_X, -FM.DOLL_Y)
	pane:SetSize(FM.DOLL_W, FM.DOLL_H)
	pane:SetFrameLevel(fm.root:GetFrameLevel() + 1)
	pane:SetClipsChildren(true)
	fm.doll = pane
	local bg = pane:CreateTexture(nil, "BACKGROUND", nil, -7)
	if Atlas(bg, "UI-Character-Info-General-BG", true) then bg:SetPoint("TOPLEFT") else bg:SetAllPoints() bg:SetColorTexture(0.05, 0.04, 0.035, 1) end
	-- The rock strip (36 high) with its inner top edge, and the level line on it.
	local strip = CreateFrame("Frame", nil, pane)
	strip:SetPoint("TOPLEFT")
	strip:SetPoint("TOPRIGHT")
	strip:SetHeight(FM.STRIP_H)
	strip:SetFrameLevel(pane:GetFrameLevel() + 2)
	strip.rock = strip:CreateTexture(nil, "ARTWORK")
	strip.rock:SetAllPoints()
	strip.rock:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
	if strip.rock.SetHorizTile then strip.rock:SetHorizTile(true) strip.rock:SetVertTile(true) end
	strip.edge = strip:CreateTexture(nil, "ARTWORK", nil, 1)
	if Atlas(strip.edge, "_UI-Frame-InnerTopTile", true) then
		strip.edge:SetPoint("BOTTOMLEFT")
		strip.edge:SetPoint("BOTTOMRIGHT")
		if strip.edge.SetHorizTile then strip.edge:SetHorizTile(true) end
	else
		strip.edge:Hide()
	end
	strip.level = Text(strip, "GameFontNormalMed2Outline", "OVERLAY")
	strip.level:SetPoint("CENTER", 0, -2)
	strip.level:SetJustifyH("CENTER")
	fm.strip = strip
	-- The model scene under the strip to the pane's bottom right, its four race paintings (fixed tex-coords) and the
	-- race overlay; Blizzard's mouse: drag, wheel, right-drag.
	local ok, scene = pcall(CreateFrame, "ModelScene", nil, pane, "PanningModelSceneMixinTemplate")
	if not (ok and type(scene) == "table") then scene = CreateFrame("Frame", nil, pane) end
	scene:SetPoint("TOPLEFT", strip, "BOTTOMLEFT")
	scene:SetPoint("TOPRIGHT", strip, "BOTTOMRIGHT")
	scene:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT")
	scene:SetFrameLevel(pane:GetFrameLevel() + 1)
	fm.scene = ok and scene or nil
	local paint = {}
	local function Paint(key, l, r, t, b)
		local tex = scene:CreateTexture(nil, "BACKGROUND")
		tex:SetTexCoord(l, r, t, b)
		paint[key] = tex
		return tex
	end
	local tl = Paint("tl", 0.171875, 1, 0.0392156862745098, 1)
	tl:SetPoint("TOPLEFT")
	tl:SetPoint("BOTTOMRIGHT", -79, 129)
	local tr = Paint("tr", 0, 0.296875, 0.0392156862745098, 1)
	tr:SetWidth(80)
	tr:SetPoint("TOPRIGHT")
	tr:SetPoint("BOTTOMRIGHT", 0, 129)
	local bl = Paint("bl", 0.171875, 1, 0, 0.62)
	bl:SetHeight(130)
	bl:SetPoint("BOTTOMLEFT")
	bl:SetPoint("BOTTOMRIGHT", -79, 0)
	local br = Paint("br", 0, 0.296875, 0, 0.62)
	br:SetSize(80, 130)
	br:SetPoint("BOTTOMRIGHT")
	local _, raceFile = UnitRace("player")
	local path = DressUpTexturePath and DressUpTexturePath(raceFile) or ("Interface\\DressUpFrame\\DressUpBackground-" .. tostring(raceFile or "Orc"))
	for i, key in ipairs({ "tl", "tr", "bl", "br" }) do
		paint[key]:SetTexture(path .. i)
		paint[key]:SetDesaturated(true) -- PaperDollBgDesaturate(true), as the Character frame shows it
	end
	fm.paint = paint
	local overlay = scene:CreateTexture(nil, "BORDER")
	if Atlas(overlay, "UI-Character-Info-RaceBG-Overlay") then overlay:SetAllPoints() else overlay:Hide() end
	local OVERLAY_ALPHA = { HUMAN = 1, DWARF = 0.93, NIGHTELF = 0.5, TROLL = 0.85, ORC = 0.75, SCOURGE = 0.2 }
	overlay:SetAlpha(OVERLAY_ALPHA[tostring(raceFile or ""):upper()] or 0.85)
	fm.overlay = overlay
	-- Zoom in / out, turn left / right, reset: Blizzard's control frame, 40 under the pane's top.
	if fm.scene then
		local okC, control = pcall(CreateFrame, "Frame", nil, scene, "ModelSceneControlFrameTemplate")
		if okC and type(control) == "table" then
			control:SetPoint("TOP", pane, "TOP", 0, -40)
			scene.ControlFrame = control
			if control.SetModelScene then pcall(control.SetModelScene, control, scene) end
			fm.control = control
		end
	end
	-- The slots above the model (the layer takes no mouse: the scene under it gets the drags and the wheel).
	local layer = CreateFrame("Frame", nil, pane)
	layer:SetAllPoints()
	layer:SetFrameLevel(scene:GetFrameLevel() + 10)
	fm.slotLayer = layer
	fm.slots = {}
	ammo = UnitUsesAmmo and UnitUsesAmmo("player") and true or false
	for _, slot in ipairs(ORDER) do
		local b = V.NewDollSlot(fm, panel, slot)
		local x, y = SlotXY(slot)
		b:SetPoint("TOPLEFT", x, -y)
		fm.slots[slot] = b
	end
	if ammo then
		local b = V.NewAmmoSlot(fm)
		local x, y = SlotXY("ammo")
		b:SetPoint("TOPLEFT", x, -y)
		fm.ammoSlot = b
	end
	-- No ranged slot on this client (C_PaperDollInfo.IsRangedSlotShown): hidden, as the paper doll hides it.
	local rangedShown = true
	if C_PaperDollInfo and C_PaperDollInfo.IsRangedSlotShown then
		local okR, shown = pcall(C_PaperDollInfo.IsRangedSlotShown)
		if okR and shown == false then rangedShown = false end
	end
	if not rangedShown then fm.slots.ranged:Hide() fm.slots.ranged.frame:Hide() end
	pane:HookScript("OnShow", Guard(function() V.SetUpScene(fm) if fm.control then fm.control:Show() end end))
end

-- The right pane: the stats pane's material and divider, the head (the set bar, or All slots), the heading, the rows.
function V.BuildRight(panel, fm)
	local right = CreateFrame("Frame", nil, fm.root)
	right:SetPoint("TOPLEFT", FM.RIGHT_X, -FM.RIGHT_Y)
	right:SetSize(FM.RIGHT_W, FM.RIGHT_H)
	right:SetFrameLevel(fm.root:GetFrameLevel() + 1)
	right:SetClipsChildren(true)
	fm.right = right
	local bg = right:CreateTexture(nil, "BACKGROUND", nil, -7)
	if Atlas(bg, "UI-Character-Info-Stat-BG") then bg:SetAllPoints() else bg:SetAllPoints() bg:SetColorTexture(0.06, 0.05, 0.04, 1) end
	-- (the stats pane's StoneBG3 is drawn for its 233 width: on this pane twice as wide its edge showed as a seam)
	-- The divider between the panes (common-framedivider, 6 into the left pane), above both.
	local divider = CreateFrame("Frame", nil, fm.root)
	divider:SetFrameLevel(fm.root:GetFrameLevel() + 15)
	divider:SetPoint("TOPLEFT", FM.RIGHT_X - 6, -1)
	divider:SetPoint("BOTTOMLEFT", FM.RIGHT_X - 6, 0)
	divider:SetWidth(11)
	divider.tex = divider:CreateTexture(nil, "OVERLAY")
	if Atlas(divider.tex, "common-framedivider", true) then
		divider.tex:SetPoint("TOPLEFT")
		divider.tex:SetPoint("BOTTOMLEFT")
	else
		divider.tex:SetColorTexture(0, 0, 0, 1)
		divider.tex:SetPoint("TOPLEFT", 5, 0)
		divider.tex:SetPoint("BOTTOMLEFT", 5, 0)
		divider.tex:SetWidth(1)
	end
	fm.divider = divider
	-- The head: "Best in slot" and Blizzard's reputation bar with "have / total" on it; an opened slot: All slots.
	local head = CreateFrame("Frame", nil, right)
	head:SetPoint("TOPLEFT", 0, 0)
	head:SetSize(FM.RIGHT_W, FM.HEAD_H)
	fm.head = head
	head.label = Text(head, "GameFontNormal")
	head.label:SetPoint("LEFT", head, "TOPLEFT", FM.TEXT_L, -FM.HEAD_H / 2)
	head.label:SetText("Best in slot")
	local okBar, bar = pcall(CreateFrame, "Frame", nil, head, "ColoredProgressBarTemplate")
	if not (okBar and type(bar) == "table") then bar = CreateFrame("Frame", nil, head) end
	bar:SetSize(FM.BAR_W, FM.BAR_H)
	bar:SetPoint("LEFT", head, "TOPLEFT", FM.BAR_X, -FM.HEAD_H / 2)
	if bar.SetFillTextureByColorType and rawget(_G, "ColoredProgressBarMixin") then
		pcall(bar.SetFillTextureByColorType, bar, ColoredProgressBarMixin.ColorType.Green)
	end
	if type(bar.Text) ~= "table" then
		bar.Text = Text(bar, "GameFontHighlight", "OVERLAY")
		bar.Text:SetPoint("CENTER")
	end
	if not bar.SetFillPercent then
		-- (no template: a plain framed bar, the fill inside its inset by construction)
		bar.bgTex = A.Solid(bar, "BACKGROUND", 0, 0, 0, 0.6)
		bar.bgTex:SetAllPoints()
		bar.fillTex = A.Solid(bar, "ARTWORK", 0.15, 0.6, 0.15, 1)
		bar.fillTex:SetPoint("TOPLEFT", 6, -7)
		bar.fillTex:SetPoint("BOTTOMLEFT", 6, 7)
		bar.SetFillPercent = function(self, p)
			p = math.max(0, math.min(1, p or 0))
			self.fillPercent = p
			self.fillTex:SetWidth(math.max(0.01, p * (FM.BAR_W - 12)))
			self.fillTex:SetShown(p > 0)
		end
	end
	if not bar.SetText or bar.SetText == nil then bar.SetText = function(self, t) self.Text:SetText(t) end end
	head.bar = bar
	head.none = Text(head, "GameFontDisable")
	head.none:SetPoint("LEFT", head, "TOPLEFT", FM.TEXT_L, -FM.HEAD_H / 2)
	head.none:SetText("No BiS list chosen")
	local okBack, back = pcall(CreateFrame, "Button", nil, head, "UIPanelButtonTemplate")
	if not (okBack and type(back) == "table") then back = CreateFrame("Button", nil, head) end
	back:SetSize(FM.BACK_W, 22)
	back:SetPoint("LEFT", head, "TOPLEFT", FM.TEXT_L - 4, -FM.HEAD_H / 2)
	if back.SetText then back:SetText("All slots") end
	back:SetScript("OnClick", Guard(function() if FS.slot then ChooseSlot(panel, FS.slot) end end))
	back:Hide()
	fm.back = back
	-- The heading: the list (or Upgrades) and the slot, its count, the Character frame's scroll line to the edge.
	local heading = CreateFrame("Frame", nil, right)
	heading:SetPoint("TOPLEFT", 0, -FM.HEADING_Y)
	heading:SetSize(FM.RIGHT_W, FM.HEADING_H)
	heading.title = Text(heading, "GameFontNormal")
	heading.title:SetPoint("LEFT", heading, "TOPLEFT", FM.TEXT_L, -FM.HEADING_H / 2)
	heading.title:SetWordWrap(false)
	heading.count = Text(heading, "GameFontHighlightSmall")
	heading.count:SetTextColor(GREY[1], GREY[2], GREY[3])
	heading.rule = heading:CreateTexture(nil, "ARTWORK")
	if not Atlas(heading.rule, "UI-Character-Info-ScrollLine-Long") then heading.rule:SetColorTexture(0.6, 0.48, 0.25, 0.35) end
	heading.rule:SetHeight(8)
	fm.heading = heading
	-- The rows: Blizzard's ScrollFrameTemplate (its MinimalScrollBar in its own lane right of the rows, as the
	-- reputation pane's), exactly ROWS whole rows in view.
	local scroll = CreateFrame("ScrollFrame", nil, right, "ScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", FM.LIST_X, -FM.LIST_Y)
	scroll:SetSize(FM.ROW_W, FM.ROWS * FM.ROW_H)
	-- (no SetClipsChildren here: a scroll frame clips its scroll child by itself, and its bar is its child too - clipped,
	-- the bar outside its rect did not draw: 0.99.154's "almost invisible" bar, uisim 2026-11-18)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(FM.ROW_W, 1)
	scroll:SetScrollChild(child)
	local sb = type(scroll.ScrollBar) == "table" and scroll.ScrollBar or nil
	if sb and sb.ClearAllPoints then
		-- On the pane, not the scroll frame: the scroll frame draws only inside its own rect (uisim 2026-11-18: the bar was
		-- there, shown, and invisible), so the bar outside it, in its lane, belongs to the pane.
		sb:SetParent(right)
		sb:SetFrameLevel(scroll:GetFrameLevel() + 2)
		sb:ClearAllPoints()
		sb:SetPoint("TOPLEFT", scroll, "TOPRIGHT", FM.BAR_LANE, -2)
		sb:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", FM.BAR_LANE, 2)
		if sb.SetHideIfUnscrollable then pcall(sb.SetHideIfUnscrollable, sb, true) end
	end
	fm.list, fm.listChild, fm.scrollBar = scroll, child, sb
	if scroll.SetPanExtent then pcall(scroll.SetPanExtent, scroll, FM.ROW_H) end
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", Guard(function(_, delta) V.Wheel(fm, delta) end))
	scroll:HookScript("OnVerticalScroll", Guard(function(self, offset) V.Snap(fm, self, offset) end))
	fm.rows, fm.rowFree = {}, {}
	local empty = CreateFrame("Frame", nil, right)
	empty:SetPoint("TOPLEFT", FM.TEXT_L, -(FM.LIST_Y + 14))
	empty:SetSize(FM.RIGHT_W - 2 * FM.TEXT_L, 60)
	empty.text = Text(empty, "GameFontDisable")
	empty.text:SetPoint("TOPLEFT", 0, 0)
	empty.text:SetWidth(FM.RIGHT_W - 2 * FM.TEXT_L)
	empty.text:SetWordWrap(true)
	empty.sub = Text(empty, "GameFontHighlightSmall")
	empty.sub:SetPoint("TOPLEFT", empty.text, "BOTTOMLEFT", 0, -6)
	empty.sub:SetWidth(FM.RIGHT_W - 2 * FM.TEXT_L)
	empty.sub:SetWordWrap(true)
	empty.sub:SetTextColor(GREY[1], GREY[2], GREY[3])
	empty:Hide()
	fm.empty = empty
	-- The reward banner: over the head and the heading (it pushes nothing), above the rows.
	local banner = CreateFrame("Frame", nil, right)
	Lift(banner, 30) -- over the pane divider (root + 15)
	banner:SetPoint("TOPLEFT", 0, 0)
	banner:SetSize(FM.RIGHT_W, FM.LIST_Y - 2)
	banner.base = A.Solid(banner, "BACKGROUND", 0.03, 0.025, 0.02, 0.96, -1)
	banner.base:SetAllPoints()
	banner.slot = V.ItemButton(banner, FM.ICON)
	banner.slot:SetPoint("LEFT", banner, "LEFT", FM.TEXT_L - 4, 0)
	banner.slot:EnableMouse(false)
	banner.title = Text(banner, "GameFontNormal")
	banner.title:SetPoint("TOPLEFT", banner.slot, "TOPRIGHT", 10, -3)
	banner.title:SetWidth(FM.RIGHT_W - FM.TEXT_L - FM.ICON - 24)
	banner.title:SetWordWrap(false)
	banner.title:SetTextColor(GREEN[1], GREEN[2], GREEN[3])
	banner.line = Text(banner, "GameFontHighlightSmall")
	banner.line:SetPoint("TOPLEFT", banner.title, "BOTTOMLEFT", 0, -4)
	banner.line:SetWidth(FM.RIGHT_W - FM.TEXT_L - FM.ICON - 24)
	banner:Hide()
	fm.banner = banner
end

-- One row: the item (an ItemButton), its name over where it comes from (one left edge: both at TEXT_X), the right
-- column (the slot or the rank over the gain, right-aligned). Every box fixed: the same x and width in every row.
function V.NewRow(fm, panel)
	local row = CreateFrame("Button", nil, fm.listChild)
	row:SetSize(FM.ROW_W, FM.ROW_H)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.stripe = row:CreateTexture(nil, "BACKGROUND")
	if not Atlas(row.stripe, "UI-Character-Info-Line-Bounce") then row.stripe:SetColorTexture(1, 1, 1, 0.04) end
	row.stripe:SetAllPoints()
	row.stripe:SetAlpha(0.7)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	local hl = row.GetHighlightTexture and row:GetHighlightTexture()
	if type(hl) == "table" and hl.SetAllPoints then hl:SetAllPoints() hl:SetAlpha(0.5) end
	row.slot = V.ItemButton(row, FM.ICON)
	row.slot:SetPoint("TOPLEFT", FM.ICON_X, -FM.ICON_Y)
	row.slot:EnableMouse(false)
	row.name = Text(row, "GameFontNormal")
	row.name:SetPoint("TOPLEFT", FM.TEXT_X, -FM.NAME_Y)
	row.name:SetWidth(FM.COL_X - FM.COL_GAP - FM.TEXT_X)
	row.name:SetWordWrap(false)
	row.src = Text(row, "GameFontHighlightSmall")
	row.src:SetPoint("TOPLEFT", FM.TEXT_X, -FM.SRC_Y)
	row.src:SetWidth(FM.COL_X - FM.COL_GAP - FM.TEXT_X)
	row.src:SetWordWrap(true)
	if row.src.SetMaxLines then row.src:SetMaxLines(2) end
	row.r1 = Text(row, "GameFontNormal")
	row.r1:SetPoint("TOPLEFT", FM.COL_X, -FM.NAME_Y)
	row.r1:SetWidth(FM.COL_W)
	row.r1:SetJustifyH("RIGHT")
	row.r1:SetWordWrap(false)
	row.r2 = Text(row, "GameFontHighlightSmall")
	row.r2:SetPoint("TOPLEFT", FM.COL_X, -FM.SRC_Y)
	row.r2:SetWidth(FM.COL_W)
	row.r2:SetJustifyH("RIGHT")
	row.r2:SetWordWrap(false)
	row.isRow = true
	row:SetScript("OnEnter", Guard(function(self) V.RowEnter(fm, self) end))
	row:SetScript("OnLeave", function(self) V.Leave(fm, self) end)
	row.UpdateTooltip = function(self) if GameTooltip:IsOwned(self) then V.RowTip(fm, self) end end
	row:SetScript("OnClick", Guard(function(self, button) V.RowClick(fm, panel, self, button) end))
	row:Hide()
	return row
end

function V.Build(panel)
	local fm = {}
	fm.panel = panel
	V.BuildInset(panel, fm)
	watch:Attach(fm.root)
	-- SKILL_LINES_CHANGED (a weapon skill, a profession) is heard only while the view is up: what changed away from it
	-- counts at the next opening (a full pass). A bag change redraws while the view is up (a better pick in the bags).
	if ns.Bags and ns.Bags.OnDelayed then ns.Bags.OnDelayed(function() if fm.root:IsVisible() then V.MarksLater() end end) end
	fm.root:HookScript("OnShow", Guard(function() Kept.SkillEvents(true) end))
	fm.root:HookScript("OnHide", Guard(function() Kept.SkillEvents(false) V.Away(fm) end))
	Kept.SkillEvents(fm.root:IsVisible() and true or false)
	-- The window shown again: answers that came while it was closed went unheard, so a fresh pass, and every item still
	-- missing asked for again.
	panel:HookScript("OnShow", Guard(function(self)
		Kit.MarkDirty() Kept.full = true
		wipe(requested)
		local base = self:GetFrameLevel()
		if fm.inset:GetFrameLevel() < base + 11 then fm.inset:SetFrameLevel(base + 11) end
	end))
	V.BuildDoll(panel, fm)
	V.BuildRight(panel, fm)
	V.BuildTabLine(panel, fm)
	fm.inset:Hide()
	for _, frame in ipairs(fm.tabLine) do frame:Hide() end
	-- Last: a build that failed half way leaves nothing half-made for Draw and Hide.
	panel.forme, panel.formeInset, panel.fm = fm.root, fm.inset, fm
	return fm
end

--------------------------------------------------------------------------------
-- Tooltips: GameTooltip on the thing under the pointer (ANCHOR_RIGHT), For me's lines under the item
--------------------------------------------------------------------------------

-- The model's hover facts of a row, once per pass (UpdateTooltip asks five times a second: rulebook, build once).
function V.HoverOf(C, r)
	if r.hoverC ~= C then r.hover, r.hoverC = M.Hover(C, r), C end
	return r.hover
end

local function Line(tip, text, color, wrap)
	if not text or text == "" then return end
	tip:AddLine(text, color[1], color[2], color[3], wrap ~= false)
end

-- "+4.0% for Beast Mastery  ·  +14 Critical Strike, ..." from the model's hover facts.
local function GainLine(h)
	if not h or not h.gain or h.gain == "" then return nil end
	if h.delta and #h.delta > 0 then return h.gain .. DOT .. table.concat(h.delta, ", ") end
	return h.gain
end

-- Under a gain: what it rests on (one table of weights per tree, hit only up to the cap: ForMe.HitRoom).
local function EstimateLine(tip, C, h)
	local spec = C and C.spec
	-- (only under a percent: not under Equipped or stats vary)
	if not (h and type(h.gain) == "string" and h.gain:match("^[%+%-]%d") and spec and not spec.legacy) then return end
	local cap = ForMe.HIT_CAP and ForMe.HIT_CAP[spec.role]
	-- Personal weights (Modules/Tools/SimSnapshot.lua): simmed on the talents worn now; on other gear they stay an estimate.
	local from = tostring(spec.name) .. "'s stat weights"
	local personal = spec.personal
	if personal then
		local SS = ns.SimSnapshot
		local same = SS and SS.GearSame and SS.GearSame(personal)
		from = "your own weights from the sim (" .. tostring(personal.date) .. (same and "" or ", simmed on the gear you wore then") .. ")"
	end
	local text = "An estimate from " .. from .. (cap and (", hit counted up to " .. cap .. "%") or "")
	tip:AddLine(text, GREY[1], GREY[2], GREY[3], true)
end

local function Hints(tip, lines)
	tip:AddLine(" ")
	for _, text in ipairs(lines) do tip:AddLine(text, GREY[1], GREY[2], GREY[3], true) end
end

-- A doll slot: what you wear there (or the slot's name), then what the list or Upgrades says about the slot.
function V.SlotTip(fm, b)
	local tip = GameTooltip
	tip:SetOwner(b, "ANCHOR_RIGHT")
	local slot = b.key
	local inv = slot == "ammo" and AmmoInv() or INV[slot]
	local has = inv and GetInventoryItemID and GetInventoryItemID("player", inv)
	if has then
		-- (no GameTooltip_SuppressAutomaticCompareItem: it writes a field on GameTooltip that Blizzard's code reads later -
		-- taint; the paper doll's own call is Blizzard's. Shift compares here as everywhere.)
		tip:SetInventoryItem("player", inv)
	else
		-- (the ammo slot has no SLOT_NAME: its own global, AMMOSLOT "Ammo" - it read "ammo" before)
		local global = slot == "ammo" and rawget(_G, "AMMOSLOT") or (SLOT_NAME[slot] and rawget(_G, SLOT_NAME[slot]:upper()))
		tip:SetText(type(global) == "string" and global or (M.LABEL[slot] or (slot == "ammo" and "Ammo") or slot), WHITE[1], WHITE[2], WHITE[3])
	end
	if slot ~= "ammo" and not UNSCORED[slot] then V.SlotLines(tip, fm, slot) end
	tip:Show()
end

function V.SlotLines(tip, fm, slot)
	local C = fm.C or Current()
	local view = View()
	local r = fm.overview and fm.overview[slot]
	local list = fm.state and fm.state.list
	tip:AddLine(" ")
	if view == "bis" then
		local st = fm.state and fm.state.slots[slot]
		if not list then
			Line(tip, "No BiS list chosen", GREY)
		elseif st and st.blocked then
			Line(tip, "Your list's main hand #1 is a two-hander: it fills both hands", GREY)
		elseif st and #st.picks == 0 and M.HiddenCount(list, slot) > 0 then
			Line(tip, "Its picks are not found in game yet: Show items not found yet, in the list menu", GREY)
		elseif not st or #st.picks == 0 then
			Line(tip, "No pick for " .. M.LABEL[slot] .. " on " .. ns.BiS.SafeName(list.name), GREY)
		else
			if st.held then
				Line(tip, "Best in slot: equipped", GREEN)
			else
				local top = r and r.rank == 1 and "Best in slot" or ("Next on your list (#" .. tostring(r and r.rank or "?") .. ")")
				local name = r and r.name or "?"
				local qr, qg, qb = A.QualityColor(r and r.quality)
				tip:AddDoubleLine(top, name, GOLD[1], GOLD[2], GOLD[3], qr, qg, qb)
				local h = r and V.HoverOf(C, r)
				if h then
					Line(tip, h.source, h.sourceGrey and GREY or WHITE)
					if h.note then Line(tip, h.note, GREY) end
					Line(tip, GainLine(h), h.gainInk or GREEN)
					EstimateLine(tip, C, h)
				end
				if type(st.badge) == "number" then
					Line(tip, "You wear #" .. st.badge .. " on the list", GREY)
				elseif st.badge == "dash" then
					Line(tip, "What you wear here is not on the list", GREY)
				end
			end
			if st.wait == "bags" then Line(tip, "A better pick is in your bags", GREEN)
			elseif st.wait == "quest" then Line(tip, "A pick's quest is ready to turn in", GREEN) end
		end
		Hints(tip, { "Click: this slot's picks", "Right-click: edit the list" })
	else
		if r and r.kind == "up" then
			local qr, qg, qb = A.QualityColor(r.quality)
			tip:AddDoubleLine("Best upgrade", r.name or "?", GOLD[1], GOLD[2], GOLD[3], qr, qg, qb)
			local h = V.HoverOf(C, r)
			if h then
				Line(tip, h.source, h.sourceGrey and GREY or WHITE)
				if h.note then Line(tip, h.note, GREY) end
				Line(tip, GainLine(h), h.gainInk or GREEN)
				EstimateLine(tip, C, h)
			end
		else
			Line(tip, "Nothing better " .. (Kit.SHOW_BY[C.show] and Kit.SHOW_BY[C.show].words or ""), GREY)
		end
		Hints(tip, { "Click: this slot's upgrades", "Right-click: BiS picks" })
	end
end

-- A row: the item's own tooltip (Shift compares, as everywhere), where it comes from, what it gives.
function V.RowTip(fm, row)
	local r = row.data
	if not r then return end
	local tip = GameTooltip
	tip:SetOwner(row, "ANCHOR_RIGHT")
	local link = r.facts and r.facts.link
	local shown = false
	if link then shown = pcall(tip.SetHyperlink, tip, link) end
	if not shown and r.id and tip.SetItemByID then shown = pcall(tip.SetItemByID, tip, r.id) end
	if not shown or (tip.NumLines and tip:NumLines() == 0) then tip:SetText(r.name or "", A.QualityColor(r.quality)) end
	local C = fm.C or Current()
	local h = V.HoverOf(C, r)
	tip:AddLine(" ")
	if h then
		Line(tip, h.source, h.sourceGrey and GREY or WHITE)
		if h.note then Line(tip, h.note, GREY) end
		Line(tip, GainLine(h), h.gainInk or GREEN)
		EstimateLine(tip, C, h)
	end
	if r.held then Line(tip, "Best in slot: equipped", GREEN) end
	if r.wait == "bags" then Line(tip, "In your bags", GREEN) end
	if FS.slot then
		if r.id and not (r.worn or r.empty) then Hints(tip, { "Click: show where it comes from", "Right-click: more" })
		elseif r.id then Hints(tip, { "Right-click: more" }) end
	else
		Hints(tip, r.id and { View() == "bis" and "Click: this slot's picks" or "Click: this slot's upgrades", "Right-click: more" }
			or { View() == "bis" and "Click: this slot's picks" or "Click: this slot's upgrades" })
	end
	tip:Show()
end

function V.RowEnter(fm, row)
	fm.hotOwner = row
	V.RowTip(fm, row)
	local link = row.data and row.data.facts and row.data.facts.link
	if link then V.TryOn(fm, link) else V.DressBack(fm) end
end

function V.Leave(fm, owner)
	if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
	if fm.hotOwner == owner then
		fm.hotOwner = nil
		V.DressBack(fm)
	end
end

-- After a scroll step the rows moved under a pointer that did not: the row under it now takes the hover.
-- The row must be what the mouse is on (GetMouseFoci): a row scrolled out of view still lies under the pointer by its
-- rect, and so does one under the picker or a menu.
-- Right after a wheel step the focus is still the frame the pointer was on before the rows moved (it is found again
-- on the next frame): then the pointer only has to be on the list (focus a row or the list) and the row is found by its
-- rect inside the list's view.
local function Focus()
	local foci = GetMouseFoci and GetMouseFoci()
	return type(foci) == "table" and foci[1] or nil
end

local function UnderMouse(fm, row, byRect)
	local focus = Focus()
	if not byRect then return focus == row end
	if not (focus == fm.list or (type(focus) == "table" and focus.isRow)) then return false end
	return row.IsMouseOver and row:IsMouseOver() and fm.list:IsMouseOver() or false
end

function V.HoverUnder(fm, byRect)
	for _, row in pairs(fm.rows) do
		if row:IsShown() and row.data and UnderMouse(fm, row, byRect) then
			if fm.hotOwner ~= row or not GameTooltip:IsOwned(row) then V.RowEnter(fm, row) end
			return
		end
	end
	if fm.hotOwner and fm.hotOwner.isRow then V.Leave(fm, fm.hotOwner) end
end

--------------------------------------------------------------------------------
-- Scrolling: whole rows only
--------------------------------------------------------------------------------

function V.Most(fm)
	return math.max(0, (fm.contentH or 0) - FM.ROWS * FM.ROW_H)
end

function V.Wheel(fm, delta)
	local s = fm.list
	local at = s:GetVerticalScroll() or 0
	local row = math.floor(at / FM.ROW_H + 0.5) - (delta > 0 and 1 or -1)
	s:SetVerticalScroll(math.max(0, math.min(V.Most(fm), row * FM.ROW_H)))
	V.HoverUnder(fm, true)
end

-- Any offset (the bar's thumb, its track, a range change) lands on a whole row.
function V.Snap(fm, s, offset)
	if fm.snapping then return end
	offset = type(offset) == "number" and offset or (s:GetVerticalScroll() or 0)
	local whole = math.max(0, math.min(V.Most(fm), math.floor(offset / FM.ROW_H + 0.5) * FM.ROW_H))
	if math.abs(whole - offset) > 0.01 then
		fm.snapping = true
		s:SetVerticalScroll(whole)
		fm.snapping = nil
	end
end

--------------------------------------------------------------------------------
-- Clicks
--------------------------------------------------------------------------------

function V.SetView(panel, view)
	local BiS = ns.BiS
	if not BiS then return end
	if view == "bis" then BiS.Show(nil) else BiS.ShowUpgrades() end
	Draw(panel, "slot")
end

-- A row: an overview row opens its slot; an opened slot's row goes where the item comes from (Dungeon loot, the quest,
-- the Library board, the recipe); right-click: the list entries and Show in Dungeon loot (DungeonsFinderBiS.lua).
function V.RowClick(fm, panel, row, button)
	local r = row.data
	if not r then return end
	if button == "RightButton" then
		GameTooltip:Hide()
		if r.id and ns.BiS and ns.BiS.RowMenu then ns.BiS.RowMenu(row, panel, { id = r.id, slot = r.slot, facts = r.facts, src = r.cand and r.cand.src or V.SrcOf(r), cand = r.cand or V.CandOf(r) }) end
		return
	end
	local link = r.facts and r.facts.link
	if link and IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then ChatEdit_InsertLink(link) return end
	if link and IsModifiedClick and IsModifiedClick("DRESSUP") and DressUpItemLink then DressUpItemLink(link) return end
	if not FS.slot then ChooseSlot(panel, r.slot) return end
	if r.loading or r.empty or r.worn or not r.id then return end
	local cand = r.cand or V.CandOf(r)
	if cand then GoThere(panel, { id = r.id, src = cand.src, cand = cand }) end
end

function V.CandOf(r)
	local place = r.id and ForMe.PlaceOf(Current(), r.id)
	return place and place.cand or nil
end
function V.SrcOf(r)
	local cand = V.CandOf(r)
	return cand and cand.src or nil
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- A dropdown's text that never ends in "..." (the user 2026-11-25: every list name readable): the game font, a half
-- point smaller at a time until it fits, down to 8.
local function FitText(fs)
	local font, size, flags = GameFontHighlight:GetFont()
	if not (font and size) or not fs.IsTruncated then return end
	fs:SetFont(font, size, flags)
	while fs:IsTruncated() and size > 8 do
		size = size - 0.5
		fs:SetFont(font, size, flags)
	end
end

function V.DrawTabLine(panel, fm, C, view, list)
	V.SetTabSelected(fm.tabs.bis, view == "bis")
	V.SetTabSelected(fm.tabs.up, view ~= "bis")
	fm.treeDD.text:SetText(C.spec and C.spec.name or "?")
	fm.listDD.text:SetText(list and ns.BiS.SafeName(list.name) or "Choose a list")
	FitText(fm.treeDD.text)
	FitText(fm.listDD.text)
	for _, frame in ipairs(fm.tabLine) do frame:Show() end
end

function V.DrawDoll(fm, C, state)
	fm.strip.level:SetText(LevelText())
	for _, slot in ipairs(ORDER) do
		local b = fm.slots[slot]
		local w = C.worn[slot]
		-- A two-hander in the main hand: the off hand slot is empty, as on the Character frame.
		local twoHandOff = slot == "off" and C.worn.main and C.worn.main.twoHand
		if w and not twoHandOff then
			V.SetItem(b, w.icon, w.quality, w.link)
		else
			V.SetEmpty(b, SlotArt(slot))
		end
		local st = state.slots[slot]
		b.check:SetShown(st and st.badge == "check" and not twoHandOff or false)
		if FS.slot == slot then b:LockHighlight() else b:UnlockHighlight() end
	end
	local ammo = fm.ammoSlot
	if ammo then
		local inv = AmmoInv()
		local icon = GetInventoryItemTexture and GetInventoryItemTexture("player", inv)
		if icon then V.SetItem(ammo, icon, nil, nil) else V.SetEmpty(ammo, "Interface\\Paperdoll\\UI-PaperDoll-Slot-Ammo") end
		ammo.IconBorder:Hide()
		local count = icon and GetInventoryItemCount and GetInventoryItemCount("player", inv) or 0
		ammo.count:SetText(type(count) == "number" and count > 0 and (count > 999 and "*" or tostring(count)) or "")
		ammo.count:SetShown(type(count) == "number" and count > 0)
	end
end

function V.FillRow(row, r, odd)
	row.data = r
	local slot = row.slot
	if r.empty then
		V.SetEmpty(slot, SlotArt(r.slot))
	elseif r.loading then
		V.SetItem(slot, r.icon or "Interface\\Icons\\INV_Misc_QuestionMark", nil, nil)
	else
		V.SetItem(slot, r.icon or "Interface\\Icons\\INV_Misc_QuestionMark", r.quality, r.facts and r.facts.link)
	end
	-- Not usable yet: the icon red, as bags and merchants do it.
	if r.later and not r.loading then slot.icon:SetVertexColor(1, 0.1, 0.1) end
	slot.check:SetShown(r.held and true or false)
	row.name:SetText(r.name or "")
	if r.nameInk then A.Color(row.name, r.nameInk) else row.name:SetTextColor(A.QualityColor(r.quality)) end
	row.src:SetText(r.src and r.src.text or "")
	if r.src and r.src.grey then row.src:SetTextColor(GREY[1], GREY[2], GREY[3]) else row.src:SetTextColor(WHITE[1], WHITE[2], WHITE[3]) end
	row.r1:SetText(r.r1 or "")
	A.Color(row.r1, r.r1Ink or A.WHITE_INK)
	row.r2:SetText(r.r2 or "")
	A.Color(row.r2, r.r2Ink or A.GREY)
	row.stripe:SetShown(odd and true or false)
	row.targetAlpha = r.dim and 0.6 or 1
end

local function PlaceRow(row, y)
	row.y = y
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", 0, -y)
end

function V.SetBar(fm, have, total, from)
	local bar = fm.head.bar
	local function P(n) return total > 0 and math.min(n, total) / total or 0 end
	bar:SetText(("%d / %d"):format(have, total))
	A.Stop(bar, "grow")
	if from and from ~= have and total > 0 then
		local a, b = P(from), P(have)
		bar:SetFillPercent(a)
		A.Animate(bar, "grow", 0.28, 0, function(p) bar:SetFillPercent(A.Lerp(a, b, p)) end, function() bar:SetFillPercent(b) end)
	else
		bar:SetFillPercent(P(have))
	end
	fm.barHave = have
end

function V.DrawHead(fm, C, view, list, state, slot)
	local head = fm.head
	local opened = slot ~= nil
	head.label:SetShown(not opened and list ~= nil)
	head.bar:SetShown(not opened and list ~= nil)
	head.none:SetShown(not opened and list == nil)
	fm.back:SetShown(opened)
	if list and not fm.rewardHold then V.SetBar(fm, state.have, state.total) end
end

function V.DrawHeading(fm, heading)
	local h = fm.heading
	h.count:SetText(heading.count or "")
	h.title:SetText(heading.title or "")
	local room = FM.RIGHT_W - 2 * FM.TEXT_L - (A.TextWidth(h.count) > 0 and (A.TextWidth(h.count) + 6) or 0) - 24
	h.title:SetWidth(math.min(A.TextWidth(h.title) + 2, room))
	h.count:ClearAllPoints()
	h.count:SetPoint("LEFT", h.title, "RIGHT", 5, 0)
	h.rule:ClearAllPoints()
	local cw = A.TextWidth(h.count)
	h.rule:SetPoint("LEFT", cw > 0 and h.count or h.title, "RIGHT", 8, 0)
	h.rule:SetPoint("RIGHT", h, "RIGHT", -FM.TEXT_L, 0)
end

-- The page's rows, keyed: a row that stays keeps its frame (redrawn in place), a new page's rows fade in where they
-- stand (180 ms, 25 ms apart, the first 8), the old page's go at once (nothing crosses another).
function V.DrawRows(fm, page, how, pageKey)
	local animate = how ~= nil and how ~= "fresh"
	local newPage = fm.pageKey ~= pageKey
	if newPage then
		for key, row in pairs(fm.rows) do
			fm.rows[key] = nil
			if fm.hotOwner == row then V.Leave(fm, row) end
			row.data = nil
			row:Hide()
			fm.rowFree[#fm.rowFree + 1] = row
		end
		fm.list:SetVerticalScroll(0)
	end
	fm.pageKey = pageKey
	local seen = {}
	for i, r in ipairs(page.rows) do
		local key = r.key
		seen[key] = true
		local row = fm.rows[key]
		local fresh = not row
		if fresh then
			row = table.remove(fm.rowFree) or V.NewRow(fm, fm.panel)
			fm.rows[key] = row
			row:Show()
			row:EnableMouse(true)
		end
		V.FillRow(row, r, i % 2 == 0)
		PlaceRow(row, (i - 1) * FM.ROW_H)
		A.Stop(row, "arrive")
		if fresh and animate then
			local to = row.targetAlpha
			row:SetAlpha(0)
			A.Animate(row, "arrive", 0.18, math.min(i - 1, 7) * 0.025, function(p) row:SetAlpha(to * p) end)
		else
			row:SetAlpha(row.targetAlpha)
		end
	end
	for key, row in pairs(fm.rows) do
		if not seen[key] then
			fm.rows[key] = nil
			if fm.hotOwner == row then V.Leave(fm, row) end
			row.data = nil
			A.Stop(row, "arrive")
			row:Hide()
			fm.rowFree[#fm.rowFree + 1] = row
		end
	end
	fm.contentH = #page.rows * FM.ROW_H
	fm.listChild:SetHeight(math.max(1, fm.contentH))
	if fm.list.UpdateScrollChildRect then fm.list:UpdateScrollChildRect() end
	V.Snap(fm, fm.list, fm.list:GetVerticalScroll())
	-- A row frame reused for another item under a pointer that did not move: its tooltip is that item's now.
	V.HoverUnder(fm)
end

function V.DrawRight(fm, C, view, list, state, how)
	local slot = FS.slot
	local page = M.Page(C, view, list, state, slot)
	fm.page = page
	-- The overview's row per slot (a doll slot's tooltip tells it).
	local over = slot and M.Page(C, view, list, state, nil) or page
	fm.overview = {}
	for _, r in ipairs(over.rows or {}) do fm.overview[r.slot] = r end
	V.DrawHead(fm, C, view, list, state, slot)
	V.DrawHeading(fm, page.heading)
	V.DrawRows(fm, page, how, view .. ":" .. tostring(slot) .. ":" .. tostring(list and list.id))
	fm.empty:SetShown(page.empty ~= nil)
	if page.empty then
		fm.empty.text:SetText(page.empty[1])
		fm.empty.sub:SetText(page.empty[2] or "")
	end
	-- A tooltip that is up is redrawn with the new pass, in place.
	local owner = GameTooltip:GetOwner()
	if owner and owner.UpdateTooltip and (owner.isRow or (owner.key and fm.slots[owner.key] == owner)) then owner:UpdateTooltip() end
end

--------------------------------------------------------------------------------
-- The reward moment: a list's #1 put on (an equipment pass on the same list, never a list or tree switch or an opening)
--------------------------------------------------------------------------------

local BANNER_HOLD = 3

-- Keyed on an equipment change seen since the last draw (Kit.equipSeen, set by the engine's PLAYER_EQUIPMENT_CHANGED).
function V.RewardSlot(fm, state, list)
	local held = M.HeldSet(state)
	local key = list and list.id or nil
	local got
	local equipped = Kit.equipSeen
	Kit.equipSeen = nil
	if equipped and fm.drawn and key and fm.heldList == key and fm.heldSet then
		for _, slot in ipairs(M.ORDER) do
			if held[slot] and not fm.heldSet[slot] then got = slot break end
		end
	end
	local before = fm.heldSet and fm.heldList == key and 0 or nil
	if before then for _ in pairs(fm.heldSet) do before = before + 1 end end
	fm.heldList, fm.heldSet = key, held
	return got, before
end

-- What was put on: the list's #1 for the slot, as worn.
function V.Reward(fm, slot, state, before)
	local st = state.slots[slot]
	local w = st and st.heldAt and fm.C and fm.C.worn[st.heldAt]
	local top = st and st.picks[1]
	local facts = top and ForMe.Facts(top.id)
	local data = w and w.name and { name = w.name, icon = w.icon, quality = w.quality, link = w.link }
		or (facts and { name = facts.name, icon = facts.icon, quality = facts.quality, link = facts.link })
	if not data then return end
	fm.rewardToken = (fm.rewardToken or 0) + 1
	local token = fm.rewardToken
	local banner = fm.banner
	V.SetItem(banner.slot, data.icon, data.quality, data.link)
	banner.slot.check:Show()
	banner.title:SetText("Got it: " .. tostring(data.name))
	banner.line:SetText("Equipped" .. DOT .. (M.LABEL[slot] or slot) .. " now holds its best in slot")
	banner:Show()
	banner:SetAlpha(0)
	A.Animate(banner, "show", 0.2, 0, function(p) banner:SetAlpha(p) end)
	-- The slot's check lands (alpha, 140 ms after 120).
	local b = fm.slots[slot]
	if b then
		b.check:SetAlpha(0)
		A.Animate(b.check, "land", 0.14, 0.12, function(p) b.check:SetAlpha(p) end)
	end
	-- The bar steps up when the banner leaves (it covers the head meanwhile).
	fm.rewardHold = true
	V.SetBar(fm, before or math.max(0, state.have - 1), state.total)
	C_Timer.After(BANNER_HOLD, Guard(function()
		if token ~= fm.rewardToken then return end
		A.Animate(banner, "show", 0.2, 0, function(p) banner:SetAlpha(1 - p) end, function()
			banner:Hide()
			banner:SetAlpha(1)
		end, A.EaseIn)
		fm.rewardHold = nil
		local s = fm.state
		if s then V.SetBar(fm, s.have, s.total, before or math.max(0, s.have - 1)) end
	end))
end

-- The marks again half a second after the last bag change (the pass itself is kept).
V.MarksLater = ns.Debounce(0.5, Guard(function()
	local panel = ForMe.VisiblePanel()
	local fm = panel and panel.fm
	if fm and fm.drawn and fm.root:IsVisible() then Draw(panel, "filter") end
end))

-- Away (the view hidden): the tooltip, the try-on, the reward banner.
function V.Away(fm)
	if fm.hotOwner then V.Leave(fm, fm.hotOwner) end
	local owner = GameTooltip:GetOwner()
	if owner and (owner.isRow or (owner.key and fm.slots and fm.slots[owner.key] == owner) or owner == fm.ammoSlot) then GameTooltip:Hide() end
	V.DressBack(fm)
	fm.rewardToken = (fm.rewardToken or 0) + 1
	fm.rewardHold = nil
	if fm.banner then fm.banner:Hide() end
end
Kit.Away = V.Away

-- The whole view. how: nil (opening: nothing moves), "slot", "filter", "equip", "merge", "quiet".
function Draw(panel, how)
	local fm = panel.fm or V.Build(panel)
	fm.panel = panel
	if not panel.fm then return end
	local C = Current()
	fm.C = C
	fm.inset:Show()
	fm.root:Show()
	if not fm.actor then V.SetUpScene(fm) end
	-- The dungeon banner's rule lives in the other modes' column: away while For me draws over it.
	if panel.bannerRule then panel.bannerRule:Hide() end
	if how == "quiet" then how = "filter" end
	if not fm.drawn then how = nil end
	if FS.slot and not M.LABEL[FS.slot] then FS.slot = nil end
	local view = View()
	local list = ns.BiS and ns.BiS.ActiveList and ns.BiS.ActiveList() or nil
	local state = M.BisState(C, list)
	fm.state = state
	V.DrawTabLine(panel, fm, C, view, list)
	V.DrawDoll(fm, C, state)
	local got, before = V.RewardSlot(fm, state, list)
	V.DrawRight(fm, C, view, list, state, how)
	if got then V.Reward(fm, got, state, before) end
	fm.drawn = true
end
ForMe.Redraw = function(panel, how) Draw(panel, how or "filter") end
Kit.Draw = Draw
