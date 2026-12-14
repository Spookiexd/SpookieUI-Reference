-- Our own small menu, in place of Blizzard's (2026-10-10).
--
-- Why: Blizzard's menu system entered from addon code kills the client on build 70338. MenuUtil.CreateContextMenu from
-- Modules/AuctionHouse/Sell.lua (a sell row's right-click) and Modules/Guide/Navigation.lua (the map button) ended
-- both times in a Fatal Error "Assertion failure ((((t))->tt_) == (((5))))", lua-5.1/src/ldebug.c(747), inside
-- Blizzard_Menu/Menu.lua MenuManagerMixin:AcquireMenu (reports-inbox/crashes/2026-10-10_*.txt). An engine assertion is
-- no Lua error: no pcall catches it. So no SpookieUI path enters Blizzard_Menu at all - not MenuUtil.*, not a
-- DropdownButton (WowStyle1DropdownTemplate and its kin open the same manager), not Menu.ModifyMenu
-- (docs/FOREVER-RULEBOOK.md; docs/harness/lint.lua fails a file that names them).
--
-- ns.ContextMenu(owner, generator) has MenuUtil.CreateContextMenu's shape and opens at the pointer;
-- ns.DropdownMenu(owner, generator) is the same menu under its owner (a dropdown button of ours). generator(owner, root)
-- fills a description with the part of Blizzard's element description API our menus use:
--   root:CreateTitle(text)
--   root:CreateButton(text [, callback(data)] [, data])           a button given entries of its own is a submenu row:
--                                                                 they open beside it on hover
--   root:CreateRadio(text, isSelected(data), setSelected(data) [, data])
--   root:CreateCheckbox(text, isSelected(data), setSelected(data) [, data])
--   root:CreateDivider()
--   description:SetEnabled(bool | function), description:SetResponse(response), root:SetTag(tag) (kept, not used)
-- A callback's return value is a ns.MenuResponse (Blizzard's numbers): nil or CloseAll closes the menu, Close closes
-- that level (the root: all), Refresh builds the menu again where it is, Open leaves it as it is. A checkbox refreshes
-- by default and everything else closes, as Blizzard's do.
--
-- Look (opts.style, ns.ContextMenu / ns.DropdownMenu's third argument):
--   * "flat" (the default; the options panel's menus): the options panel's dropdown list (UI/Widgets.lua): field fill,
--     line border, 20-unit rows, the panel grey under the pointer, cyan only on what is chosen.
--   * "blizzard" (2026-10-11 report: the Dungeon loot "Show" filter, "cooler, with the new tech from the pet tooltips";
--     since 2026-10-12 every menu of the dungeon panels - For me's list, Show and Weights, the row menus, the map's
--     floors - docs/harness/lint.lua fails one without it):
--     the textured Blizzard panel of Modules/QoL/XPInfo.lua - NineSliceUtil.ApplyLayout "ButtonFrameTemplateNoPortrait"
--     (the gold-trimmed metal frame) over Interface\FrameGeneral\UI-Background-Rock under the title band's streaks; the
--     first title (or a submenu's parent row) in the metal's title band in gold; rows in the game font, white,
--     UI-QuestTitleHighlight (ADD) under the pointer as Blizzard's own menus; the radio / checkbox marks of Blizzard's
--     menus (common-dropdown-tickradial / -ticksquare with the yellow tick, each only when the client has the atlas,
--     else the flat marks); dividers in shop-list-rule; the submenu arrow ChatFrameExpandArrow. Never shorter than the
--     metal's corners reach (MinHeight), its bottom corners cut to meet the top ones (NineSliceUtil.UpdateCornerCropping),
--     as XPInfo does: a short menu closes round its rows. The metal hangs 8 left, 4 right, 16 over and 3 under the
--     frame: a dropdown opens that much lower and further in, so it never covers its button.
--   * "editmode" (0.99.112, the move mode's element dialog: docs/mockups/move-quick-options.html): Blizzard's dropdown
--     menu as Edit Mode's settings open it (MenuStyle1Mixin) - common-dropdown-bg at 0.925 reaching 10 past the sides
--     and 3 past the top and bottom, insets 8 / 8 / 8 / 15, 20-unit rows in the game font with the blizzard look's row
--     parts (highlight, radial ticks); no title band. It arrives from its field: alpha in and 4 down to its place,
--     140 ms. Without the background atlas on this client it is the "blizzard" look.
-- One menu at a time, frames pooled and reused (the skin made once per level, on its first blizzard use). It closes
-- on a click outside (a full-screen catcher under it), on Escape (UISpecialFrames), when its owner hides and when
-- another one opens. Nothing in it is secure: no menu of ours does a protected action.

local _, ns = ...

local Style = ns.Style
local Guard = ns.Guard("menu")

ns.MenuResponse = { Open = 1, Refresh = 2, Close = 3, CloseAll = 4 }
local R = ns.MenuResponse

local ROW_H, DIVIDER_H, PAD, TEXT_X, MARK_W, ARROW_W, MIN_W, MAX_W = 20, 9, 1, 8, 16, 14, 120, 320

-- Each look's insets (the rows' area inside the level frame), its narrowest width and its text start.
local SKIN = {
	flat = { left = PAD, right = PAD, top = PAD, bottom = PAD, minW = MIN_W, textX = TEXT_X },
	-- Inside the metal's side trims (the template's Bg is 2 in), under the 21-unit title band, over the bottom trim.
	blizzard = { left = 6, right = 8, top = 27, bottom = 9, minW = 170, textX = 10 },
	-- MenuStyle1Mixin:GetInset (Blizzard_Menu/Mainline/MenuTemplates.lua): 8, 8, 8, 15.
	editmode = { left = 8, right = 8, top = 8, bottom = 15, minW = 120, textX = 10 },
}
-- The editmode look's background (MenuStyle1Mixin:Generate): common-dropdown-bg 10 past the level's sides and 3 past its
-- top and bottom, at 0.925.
local EDIT = { BG = "common-dropdown-bg", OUT_X = 10, OUT_Y = 3, ALPHA = 0.925, DROP = 4, IN = 0.14 }
-- The blizzard look's art (XPInfo's, plus Blizzard's own menu pieces from Blizzard_Menu/MenuVariants.lua).
local BLIZ = {
	LAYOUT = "ButtonFrameTemplateNoPortrait", ROCK = "Interface\\FrameGeneral\\UI-Background-Rock",
	STREAKS = "_UI-Frame-TopTileStreaks", RULE = "shop-list-rule", TITLE_H = 21, TITLE_Y = 5,
	MIN_H = 96, TRIM = 24, STONE = { 0.09, 0.08, 0.07 },
	HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight", ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow",
	RADIO = "common-dropdown-tickradial", RADIO_ON = "common-dropdown-icon-radialtick-yellow",
	CHECK = "common-dropdown-ticksquare", CHECK_ON = "common-dropdown-icon-checkmark-yellow",
	-- The metal past the frame (the layout's corner offsets): a dropdown opens this much in and down from its button.
	OUT_L = 8, OUT_R = 4, OUT_T = 16,
}
ns.ContextMenuSkin = { BLIZ = BLIZ }

-- An atlas only when the client has it (being in Blizzard's source proves nothing on Forever: rulebook).
local function AtlasInfo(name)
	local ok, info = pcall(function() return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) end)
	if ok and type(info) == "table" then return info end
	return nil
end

-- The shortest blizzard level the metal closes round (XPInfo.MinHeight's sum): the top corner's reach below the top,
-- less the bottom corner's drop, plus TRIM of the bottom corner left uncut; MIN_H when it cannot be measured.
local function MinHeight()
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(BLIZ.LAYOUT)
	local top, bottom = layout and layout.TopLeftCorner, layout and layout.BottomLeftCorner
	local topInfo, bottomInfo = top and AtlasInfo(top.atlas), bottom and AtlasInfo(bottom.atlas)
	local h = BLIZ.MIN_H
	if topInfo and bottomInfo and type(topInfo.height) == "number" and type(bottomInfo.height) == "number" then
		local reach = topInfo.height - (top.y or 0) + (bottom.y or 0)
		h = math.max(BLIZ.MIN_H, math.ceil(reach + math.min(BLIZ.TRIM, bottomInfo.height)))
	end
	return h
end
ns.ContextMenuSkin.MinHeight = MinHeight

--------------------------------------------------------------------------------
-- Descriptions
--------------------------------------------------------------------------------

local Description = {}
Description.__index = Description

local function NewDescription(kind, text)
	return setmetatable({ kind = kind, text = text, enabled = true }, Description)
end

function Description:Add(element)
	local list = rawget(self, "elements")
	if not list then list = {} self.elements = list end
	list[#list + 1] = element
	return element
end
function Description:HasElements() return self.elements ~= nil and #self.elements > 0 end
function Description:CreateTitle(text) return self:Add(NewDescription("title", text)) end
function Description:CreateDivider() return self:Add(NewDescription("divider")) end
function Description:CreateButton(text, callback, data)
	local e = NewDescription("button", text)
	e.callback, e.data = callback, data
	return self:Add(e)
end
function Description:CreateRadio(text, isSelected, setSelected, data)
	local e = NewDescription("radio", text)
	e.isSelected, e.callback, e.data = isSelected, setSelected, data
	return self:Add(e)
end
function Description:CreateCheckbox(text, isSelected, setSelected, data)
	local e = NewDescription("checkbox", text)
	e.isSelected, e.callback, e.data = isSelected, setSelected, data
	e.response = R.Refresh
	return self:Add(e)
end
function Description:SetEnabled(enabled) self.enabled = enabled end
function Description:SetResponse(response) self.response = response end
function Description:SetTag(tag) self.tag = tag end

local function Enabled(e)
	local on = e.enabled
	if type(on) == "function" then
		local ok, value = pcall(on, e)
		return ok and value ~= false and value ~= nil
	end
	return on ~= false
end

local function Selected(e)
	if type(e.isSelected) ~= "function" then return false end
	local ok, value = pcall(e.isSelected, e.data)
	return ok and value ~= nil and value ~= false
end

--------------------------------------------------------------------------------
-- Frames: the catcher and one pooled frame per menu level, each with its pooled rows
--------------------------------------------------------------------------------

local state = { serial = 0 } -- owner, generator, root, below (a dropdown), path (the open submenu rows' indexes)
local levels = {}
local catcher
local Close, Refresh, OpenLevel, CloseFrom, MinWidth -- below

local function Screen()
	local w, h = GetScreenWidth and GetScreenWidth(), GetScreenHeight and GetScreenHeight()
	if type(w) ~= "number" or w < 200 then w = 1024 end
	if type(h) ~= "number" or h < 200 then h = 768 end
	return w, h
end

local function Catcher()
	if catcher then return catcher end
	catcher = CreateFrame("Button", nil, UIParent)
	catcher:SetAllPoints(UIParent)
	catcher:RegisterForClicks("AnyUp")
	catcher:SetScript("OnClick", function() Close() end)
	catcher:Hide()
	return catcher
end

-- An entry's callback. An error is reported once under "menu" with the entry's words and where it happened (report
-- 2026-10-12: a bare "attempt to call a nil value" - an error raised from C, so with no file and line - named neither).
local failures = 0 -- callback and generator errors, counted for docs/harness (the chat line shows only once)
function ns.ContextMenuErrors() return failures end
local function Traced(err)
	local where = type(debugstack) == "function" and select(2, pcall(debugstack, 2, 3, 0)) or nil
	where = type(where) == "string" and where:gsub("\n+$", ""):gsub("\n", " < ") or nil
	return tostring(err) .. (where and where ~= "" and (" [" .. where .. "]") or "")
end
local function RunCallback(e)
	local ok, response = xpcall(function() return e.callback(e.data) end, Traced)
	if ok then return response end
	failures = failures + 1
	Guard(error)(("%s (menu entry \"%s\")"):format(tostring(response), tostring(e.text)), 0)
	return nil
end

-- Picks a row: the callback, then what it answers (or the row's default) decides what the menu does.
local function Pick(row)
	local e, depth = row.element, row.depth
	if not e or not Enabled(e) or e.kind == "title" or e.kind == "divider" then return end
	if PlaySound and SOUNDKIT and SOUNDKIT.U_CHAT_SCROLL_BUTTON then pcall(PlaySound, SOUNDKIT.U_CHAT_SCROLL_BUTTON) end
	local serial, owner = state.serial, state.owner
	local response
	if type(e.callback) == "function" then response = RunCallback(e) end
	-- A button of ours (ns.MenuButton) shows the pick in its label.
	local after = type(owner) == "table" and rawget(owner, "onMenuPick")
	if type(after) == "function" then Guard(after)(owner) end
	if serial ~= state.serial or not levels[1] or not levels[1]:IsShown() then return end -- it opened another menu or closed this one
	if response == nil then response = e.response end
	if e:HasElements() and (response == nil or response == R.CloseAll) then return end -- a submenu row stays open
	if response == R.Open then return end
	if response == R.Refresh then Refresh() return end
	if response == R.Close and depth > 1 then CloseFrom(depth) return end
	Close()
end

-- The row's hover art for its look: the panel grey (flat) or Blizzard's quest title highlight (blizzard).
local function HoverArt(row)
	if row.style ~= "flat" and row.glow then return row.glow end
	return row.hover
end

local function RowEnter(row)
	local e = row.element
	local usable = e and Enabled(e) and e.kind ~= "title" and e.kind ~= "divider"
	HoverArt(row):SetShown(usable and true or false)
	if usable and e:HasElements() then
		OpenLevel(row.depth + 1, e, row, row.index)
	else
		CloseFrom(row.depth + 1)
	end
end

-- The blizzard look's row parts, made on its first blizzard use: the highlight, Blizzard's marks (only the atlases the
-- client has), the rule, the arrow.
local function BlizzardParts(row)
	if row.glow then return end
	row.glow = row:CreateTexture(nil, "BACKGROUND")
	row.glow:SetAllPoints()
	if row.glow:SetTexture(BLIZ.HIGHLIGHT) ~= false then
		row.glow:SetBlendMode("ADD")
		row.glow.source = BLIZ.HIGHLIGHT
	else
		row.glow:SetColorTexture(1, 0.82, 0, 0.12)
		row.glow.source = "colour"
	end
	row.glow:Hide()
	local function Mark(atlas, sub)
		local info = AtlasInfo(atlas)
		if not info then return nil end
		local t = row:CreateTexture(nil, "ARTWORK", nil, sub)
		t:SetAtlas(atlas)
		local w, h = tonumber(info.width) or 16, tonumber(info.height) or 16
		local k = math.min(1, 16 / math.max(w, h, 1))
		t:SetSize(w * k, h * k)
		t:SetPoint("CENTER", row, "LEFT", SKIN.blizzard.textX - 4 + MARK_W / 2, 0)
		t:Hide()
		t.source = atlas
		return t
	end
	row.radioOff, row.radioOn = Mark(BLIZ.RADIO, 0), Mark(BLIZ.RADIO_ON, 1)
	row.checkOff, row.checkOn = Mark(BLIZ.CHECK, 0), Mark(BLIZ.CHECK_ON, 1)
	row.rule = row:CreateTexture(nil, "ARTWORK")
	row.rule:SetPoint("LEFT", 4, 0)
	row.rule:SetPoint("RIGHT", -4, 0)
	if AtlasInfo(BLIZ.RULE) then
		row.rule:SetAtlas(BLIZ.RULE)
		row.rule:SetHeight(7)
		row.rule:SetAlpha(0.85)
		row.rule.source = BLIZ.RULE
	else
		row.rule:SetColorTexture(1, 0.82, 0, 0.3)
		row.rule:SetHeight(1)
		row.rule.source = "colour"
	end
	row.rule:Hide()
	row.expand = row:CreateTexture(nil, "ARTWORK")
	row.expand:SetSize(16, 16)
	row.expand:SetPoint("RIGHT", -2, 0)
	row.expand.ok = row.expand:SetTexture(BLIZ.ARROW) ~= false
	row.expand:Hide()
end

local function NewRow(level)
	local row = CreateFrame("Button", nil, level.content)
	row:RegisterForClicks("AnyUp")
	row.style = "flat"
	row.hover = Style.Solid(row, "BACKGROUND", "panel")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.text = Style.Text(row, 12, "text")
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(true)
	row.divider = Style.Solid(row, "ARTWORK", "line")
	row.divider:SetHeight(1)
	row.divider:SetPoint("LEFT", TEXT_X, 0)
	row.divider:SetPoint("RIGHT", -TEXT_X, 0)
	-- A checkbox: a hairline box, filled cyan when on. A radio: a faint dot, a cyan one when chosen.
	row.box = CreateFrame("Frame", nil, row)
	row.box:SetSize(10, 10)
	row.box:SetPoint("LEFT", TEXT_X, 0)
	Style.Solid(row.box, "BACKGROUND", "field"):SetAllPoints()
	row.boxBorder = Style.Border(row.box, "lineHi")
	row.boxFill = Style.Solid(row.box, "ARTWORK", "accent")
	row.boxFill:SetPoint("TOPLEFT", 2, -2)
	row.boxFill:SetPoint("BOTTOMRIGHT", -2, 2)
	row.dot = Style.Solid(row, "ARTWORK", "accent")
	row.dot:SetPoint("CENTER", row, "LEFT", TEXT_X + 5, 0)
	-- The submenu arrow: three shrinking lines pointing right (the options dropdown's arrow, turned).
	row.arrow = {}
	for i, height in ipairs({ 7, 5, 3 }) do
		local line = Style.Solid(row, "ARTWORK", "muted")
		line:SetSize(1, height)
		line:SetPoint("CENTER", row, "RIGHT", -12 + i, 0)
		row.arrow[i] = line
	end
	row:SetScript("OnEnter", RowEnter)
	row:SetScript("OnLeave", function(self)
		self.hover:Hide()
		if self.glow then self.glow:Hide() end
	end)
	row:SetScript("OnClick", Guard(Pick))
	return row
end

-- The blizzard look's panel behind a level, made once: the rock, the streaks, the metal (the skin is its own NineSlice
-- for UpdateCornerCropping, as XPInfo's panel), the heading in the title band. No metal on this client: a dark band.
local function Skin(level)
	if level.skin then return level.skin end
	local skin = CreateFrame("Frame", nil, level)
	skin:SetAllPoints()
	skin:EnableMouse(false)
	skin.rock = skin:CreateTexture(nil, "BACKGROUND", nil, -6)
	skin.rock:SetPoint("TOPLEFT", 2, -BLIZ.TITLE_H)
	skin.rock:SetPoint("BOTTOMRIGHT", -2, 2)
	if skin.rock:SetTexture(BLIZ.ROCK, "REPEAT", "REPEAT") ~= false then
		if skin.rock.SetHorizTile then skin.rock:SetHorizTile(true) end
		if skin.rock.SetVertTile then skin.rock:SetVertTile(true) end
		skin.rock.source = BLIZ.ROCK
	else
		skin.rock:SetColorTexture(BLIZ.STONE[1], BLIZ.STONE[2], BLIZ.STONE[3], 1)
		skin.rock.source = "colour"
	end
	if AtlasInfo(BLIZ.STREAKS) then
		skin.streaks = skin:CreateTexture(nil, "BORDER")
		skin.streaks:SetAtlas(BLIZ.STREAKS, true)
		skin.streaks:SetPoint("TOPLEFT", 6, -BLIZ.TITLE_H)
		skin.streaks:SetPoint("TOPRIGHT", -2, -BLIZ.TITLE_H)
	end
	-- The title band's dark under the metal's top (the band is the metal's own art where it is drawn).
	skin.band = skin:CreateTexture(nil, "BACKGROUND", nil, -5)
	skin.band:SetPoint("TOPLEFT")
	skin.band:SetPoint("TOPRIGHT")
	skin.band:SetHeight(BLIZ.TITLE_H)
	skin.band:SetColorTexture(0.05, 0.045, 0.04, 1)
	skin.layoutType = BLIZ.LAYOUT
	local layout = NineSliceUtil and NineSliceUtil.GetLayout and NineSliceUtil.GetLayout(BLIZ.LAYOUT)
	if layout and NineSliceUtil.ApplyLayout then
		skin.border = pcall(NineSliceUtil.ApplyLayout, skin, layout) and BLIZ.LAYOUT or nil
	end
	if skin.border then
		skin.NineSlice = skin
	else
		skin.rock:SetPoint("TOPLEFT", 0, -BLIZ.TITLE_H)
		skin.rock:SetPoint("BOTTOMRIGHT", 0, 0)
	end
	skin.text = CreateFrame("Frame", nil, skin)
	skin.text:SetAllPoints()
	skin.text:EnableMouse(false)
	skin.heading = skin.text:CreateFontString(nil, "OVERLAY")
	Style.SetFont(skin.heading, Style.GAME_FONT, 12, "")
	skin.heading:SetTextColor(1, 0.82, 0)
	skin.heading:SetJustifyH("CENTER")
	skin.heading:SetWordWrap(false)
	skin.heading:SetPoint("TOPLEFT", 12, -BLIZ.TITLE_Y)
	skin.heading:SetPoint("TOPRIGHT", -12, -BLIZ.TITLE_Y)
	level.skin = skin
	return skin
end

-- A level in a look: the flat fill and border, or the skin; the rows' view inside the look's insets; frame levels
-- (the skin under the rows, its heading over its metal) relative to the level's own.
local function ApplySkin(level, style)
	local blizzard = style == "blizzard"
	local editmode = style == "editmode"
	level.style = (blizzard or editmode) and style or "flat"
	local s = SKIN[level.style]
	level.bg:SetShown(not (blizzard or editmode))
	level.border:SetShown(not (blizzard or editmode))
	local base = level:GetFrameLevel()
	if blizzard then
		local skin = Skin(level)
		skin:SetFrameLevel(base)
		skin.text:SetFrameLevel(base + 3)
		skin:Show()
	elseif level.skin then
		level.skin:Hide()
	end
	if editmode and not level.editBg then
		level.editBg = level:CreateTexture(nil, "BACKGROUND", nil, -7)
		level.editBg:SetAtlas(EDIT.BG)
		level.editBg:SetPoint("TOPLEFT", -EDIT.OUT_X, EDIT.OUT_Y)
		level.editBg:SetPoint("BOTTOMRIGHT", EDIT.OUT_X, -EDIT.OUT_Y)
		level.editBg:SetAlpha(EDIT.ALPHA)
	end
	if level.editBg then level.editBg:SetShown(editmode) end
	level.view:SetFrameLevel(base + 2)
	level.view:ClearAllPoints()
	level.view:SetPoint("TOPLEFT", s.left, -s.top)
	level.view:SetPoint("BOTTOMRIGHT", -s.right, s.bottom)
	return s
end

local function Level(depth)
	local level = levels[depth]
	if level then return level end
	level = CreateFrame("Frame", depth == 1 and "SpookieUIContextMenu" or nil, UIParent)
	-- Hidden before its scripts are set (0.98.9, self-test restock.additem): a new frame is shown, and its first Hide
	-- after the OnHide below ran Close() with Open's owner already set - the session's first menu opened with no owner
	-- (no owner check, no relabel on a pick, a Refresh closing it, its owner's hiding not closing it).
	level:Hide()
	level:SetClampedToScreen(true)
	level:EnableMouse(true)
	-- The view clips the rows (the blizzard look's metal reaches past the level's own edges, so the level does not).
	level.bg = Style.Solid(level, "BACKGROUND", "field")
	level.bg:SetAllPoints()
	level.border = Style.Border(level, "line", "OVERLAY")
	level.view = CreateFrame("Frame", nil, level)
	level.view:SetClipsChildren(true)
	level.view:SetPoint("TOPLEFT", PAD, -PAD)
	level.view:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	level.content = CreateFrame("Frame", nil, level.view)
	level.rows = {}
	level.depth = depth
	level.offset = 0
	level.style = "flat"
	level:SetScript("OnMouseWheel", function(self, delta)
		self.offset = math.max(0, math.min(self.scroll or 0, self.offset - delta * ROW_H * 2))
		self.content:ClearAllPoints()
		self.content:SetPoint("TOPLEFT", 0, self.offset)
		self.content:SetPoint("TOPRIGHT", 0, self.offset)
	end)
	if depth == 1 then
		-- Escape closes it (CloseSpecialWindows), and so does its owner going away.
		if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "SpookieUIContextMenu") end
		level:SetScript("OnHide", function() if state.owner then Close() end end)
		level:SetScript("OnUpdate", function()
			local owner = state.owner
			if owner and owner.IsVisible and not owner:IsVisible() then Close() end
		end)
	end
	levels[depth] = level
	return level
end

-- A row's font and parts for its look (switched only when the look changes: rows are pooled across looks).
local function RowLook(row, style)
	if row.style == style then return end
	row.style = style
	if style ~= "flat" then -- blizzard and editmode share Blizzard's row parts
		BlizzardParts(row)
		Style.SetFont(row.text, Style.GAME_FONT, 12, "")
	else
		Style.SetFont(row.text, Style.UI_FONT, 12, "")
		if row.glow then
			for _, part in pairs({ row.glow, row.rule, row.expand, row.radioOff, row.radioOn, row.checkOff, row.checkOn }) do part:Hide() end
		end
	end
end

-- The radio / checkbox mark of a row: Blizzard's (blizzard look, when the client has both atlases), else the flat one.
local function DrawMark(row, e, on, enabled, blizzard)
	local isRadio, isCheck = e.kind == "radio", e.kind == "checkbox"
	local off1, on1 = row.radioOff, row.radioOn
	local off2, on2 = row.checkOff, row.checkOn
	local blizRadio = blizzard and off1 ~= nil and on1 ~= nil
	local blizCheck = blizzard and off2 ~= nil and on2 ~= nil
	if blizzard then
		if off1 then off1:SetShown(isRadio and blizRadio) end
		if on1 then on1:SetShown(isRadio and blizRadio and on and true or false) end
		if off2 then off2:SetShown(isCheck and blizCheck) end
		if on2 then on2:SetShown(isCheck and blizCheck and on and true or false) end
		for _, t in pairs({ off1, on1, off2, on2 }) do t:SetAlpha(enabled and 1 or 0.4) end
	end
	row.box:SetShown(isCheck and not blizCheck)
	row.boxFill:SetShown(isCheck and not blizCheck and on and true or false)
	row.dot:SetShown(isRadio and not blizRadio)
	if isRadio and not blizRadio then
		local size = on and 6 or 4
		row.dot:SetSize(size, size)
		if blizzard then
			if on then row.dot:SetColorTexture(1, 0.82, 0) else row.dot:SetColorTexture(0.55, 0.5, 0.42) end
		else
			row.dot:SetColorTexture(Style.Color(on and "accent" or "lineHi"))
		end
	end
	row.box:SetAlpha(enabled and 1 or 0.4)
	row.dot:SetAlpha(enabled and 1 or 0.4)
end

-- Draws description's entries into the level's rows and sizes the level to them. heading: the blizzard look's title
-- band when the first entry is no title (a submenu: its parent row's words).
local function Fill(level, description, minWidth, heading)
	local list = description.elements or {}
	local s = ApplySkin(level, state.style)
	local metal = level.style == "blizzard"
	local blizzard = level.style ~= "flat" -- Blizzard's row look (blizzard and editmode)
	-- The blizzard look: a first title goes in the metal's title band, not in a row.
	local banded = metal and list[1] ~= nil and list[1].kind == "title"
	local marks, arrows, widest = false, false, 0
	for _, e in ipairs(list) do
		if e.kind == "radio" or e.kind == "checkbox" then marks = true end
		if e:HasElements() then arrows = true end
	end
	local textX = s.textX + (marks and MARK_W or 0)
	local right = arrows and (ARROW_W + 6) or s.textX
	for i, e in ipairs(list) do
		local row = level.rows[i] or NewRow(level)
		level.rows[i] = row
		RowLook(row, level.style)
		row.element, row.depth, row.index = e, level.depth, i
		row.text:SetText(e.kind ~= "divider" and tostring(e.text or "") or "")
		local ok, w = pcall(row.text.GetUnboundedStringWidth, row.text)
		if ok and type(w) == "number" then widest = math.max(widest, w) end
	end
	if metal then
		local skin = level.skin
		skin.heading:SetText(banded and tostring(list[1].text or "") or (heading or ""))
		local ok, w = pcall(skin.heading.GetUnboundedStringWidth, skin.heading)
		if ok and type(w) == "number" then widest = math.max(widest, w + 24 - textX - right) end
	end
	local inner = math.ceil(widest) + textX + right + 2
	local width = math.max(s.minW, minWidth or 0, math.min(MAX_W, inner + s.left + s.right))
	local rowW = width - s.left - s.right
	local y = 0
	for i, e in ipairs(list) do
		local row = level.rows[i]
		local enabled = Enabled(e)
		local isMark = e.kind == "radio" or e.kind == "checkbox"
		row.text:ClearAllPoints()
		row.text:SetPoint("LEFT", textX, 0)
		row.text:SetShown(e.kind ~= "divider")
		row.divider:SetShown(e.kind == "divider" and not blizzard)
		if row.rule then row.rule:SetShown(e.kind == "divider" and blizzard) end
		if blizzard then
			if e.kind == "title" then row.text:SetTextColor(1, 0.82, 0)
			elseif enabled then row.text:SetTextColor(1, 1, 1)
			else row.text:SetTextColor(0.5, 0.5, 0.5) end
		elseif e.kind == "title" then row.text:SetTextColor(Style.Color("heading"))
		elseif enabled then row.text:SetTextColor(Style.Color("text"))
		else row.text:SetTextColor(Style.Color("faint")) end
		DrawMark(row, e, isMark and Selected(e), enabled, blizzard)
		local sub = e:HasElements()
		local blizArrow = blizzard and row.expand and row.expand.ok
		if row.expand then row.expand:SetShown(sub and blizArrow and true or false) end
		for _, line in ipairs(row.arrow) do line:SetShown(sub and not blizArrow) end
		row:EnableMouse(e.kind ~= "divider")
		row.hover:Hide()
		if row.glow then row.glow:Hide() end
		local height = ROW_H
		if e.kind == "divider" then height = DIVIDER_H
		else
			row.text:SetWidth(rowW - textX - right)
			local ok, h = pcall(row.text.GetStringHeight, row.text)
			if ok and type(h) == "number" and h + 8 > height then height = math.ceil(h + 8) end -- a long line wraps
		end
		if banded and i == 1 then
			-- In the title band: no row of its own.
			row:Hide()
			height = 0
		else
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", level.content, "TOPLEFT", 0, y)
			row:SetSize(rowW, height)
			row:Show()
		end
		y = y - height
	end
	for i = #list + 1, #level.rows do
		local row = level.rows[i]
		row:Hide()
		row.element = nil
	end
	local total = -y
	local _, screenH = Screen()
	local height = math.min(total + s.top + s.bottom, screenH - 40)
	if metal then height = math.max(height, MinHeight()) end
	level.scroll = math.max(0, total - (height - s.top - s.bottom))
	level.offset = 0
	level:EnableMouseWheel(level.scroll > 0)
	level:SetSize(width, height)
	level.content:ClearAllPoints()
	level.content:SetPoint("TOPLEFT", 0, 0)
	level.content:SetPoint("TOPRIGHT", 0, 0)
	level.content:SetSize(rowW, math.max(1, total))
	-- The metal's bottom corners cut to meet the top ones (as XPInfo's panels and Blizzard's small frames do).
	if metal and level.skin.border and NineSliceUtil and NineSliceUtil.UpdateCornerCropping then
		pcall(NineSliceUtil.UpdateCornerCropping, level.skin, height)
	end
	level.description = description
	level.banded = banded
end

local function Strata(owner)
	local ok, strata = pcall(function() return owner:GetFrameStrata() end)
	if ok and (strata == "TOOLTIP" or strata == "FULLSCREEN_DIALOG") then return "TOOLTIP" end
	return "FULLSCREEN_DIALOG"
end

function CloseFrom(depth)
	for d = depth, #levels do
		local level = levels[d]
		if level:IsShown() and d > 1 then level:Hide() end
	end
	local path = state.path
	if path then for d = math.max(depth - 1, 1), #path do path[d] = nil end end
end

-- A submenu: beside its row, to the right where there is room, else to the left.
function OpenLevel(depth, description, row, index)
	local level = Level(depth)
	if level:IsShown() and level.description == description then return end
	CloseFrom(depth + 1)
	level:SetFrameStrata(levels[1]:GetFrameStrata())
	level:SetFrameLevel(levels[1]:GetFrameLevel() + 10 * (depth - 1))
	Fill(level, description, nil, row.element and row.element.text)
	level:ClearAllPoints()
	local screenW = Screen()
	local rowRight = tonumber(row:GetRight()) or 0
	local scale = tonumber(row:GetEffectiveScale()) or 1
	local uiScale = tonumber(UIParent:GetEffectiveScale()) or 1
	-- Its first row level with the row it opens from; the blizzard look clear of both levels' metal.
	local s = SKIN[level.style]
	local blizzard = level.style == "blizzard"
	local gapR = blizzard and (SKIN.blizzard.right + BLIZ.OUT_R + BLIZ.OUT_L + 2) or 2
	local gapL = blizzard and (SKIN.blizzard.left + BLIZ.OUT_L + BLIZ.OUT_R + 2) or 2
	local up = s.top
	if (rowRight * scale / uiScale) + level:GetWidth() + gapR + 2 > screenW then
		level:SetPoint("TOPRIGHT", row, "TOPLEFT", -gapL, up)
	else
		level:SetPoint("TOPLEFT", row, "TOPRIGHT", gapR, up)
	end
	level:Show()
	state.path = state.path or {}
	state.path[depth - 1] = index
end

function Close()
	local owner = state.owner
	state.serial = state.serial + 1
	state.owner, state.generator, state.root, state.path = nil, nil, nil, nil
	for d = #levels, 1, -1 do
		local level = levels[d]
		if ns.Motion then ns.Motion.Stop(level, "menuIn") end
		if level:IsShown() then level:Hide() end
		level:SetAlpha(1)
		level.description = nil
	end
	if catcher then catcher:Hide() end
	-- However it closed (a pick, a click outside, Escape, its owner going away, another menu opening): a button of ours
	-- that painted itself "open" paints itself back (0.99.115: the move dialog's dropdown arrow kept its open look).
	local after = type(owner) == "table" and rawget(owner, "onMenuClose")
	if type(after) == "function" then Guard(after)(owner) end
end

-- The generator's description, or nil. No generator (the menu closed meanwhile) builds nothing: pcall(nil) is a bare
-- "attempt to call a nil value" with no file and line (report 2026-10-12, reported under "menu").
local function Generate()
	local generator = state.generator
	if type(generator) ~= "function" then return nil end
	local root = NewDescription("root")
	local ok, err = xpcall(function() generator(state.owner, root) end, Traced)
	if not ok then
		failures = failures + 1
		Guard(error)(tostring(err) .. " (menu built)", 0) -- reported once under "menu"
		return nil
	end
	return root
end

-- Builds the menu again where it is (MenuResponse.Refresh): the same submenus open again. Nothing open (an entry's
-- callback closed it, or the owner went away): nothing to build.
function Refresh()
	if not (levels[1] and levels[1]:IsShown() and state.generator) then Close() return end
	local path = state.path
	local root = Generate()
	if not root or not root:HasElements() then Close() return end
	state.root = root
	for d = 2, #levels do if levels[d]:IsShown() then levels[d]:Hide() end levels[d].description = nil end
	state.path = {}
	Fill(levels[1], root, MinWidth())
	local description = root
	for depth = 1, path and #path or 0 do
		local index = path[depth]
		local e = description.elements and description.elements[index]
		local row = levels[depth].rows[index]
		if not (e and row and e:HasElements() and Enabled(e)) then break end
		OpenLevel(depth + 1, e, row, index)
		description = e
	end
end

-- A dropdown's narrowest width: its button's (the blizzard look's metal reaches past the level by OUT_L + OUT_R).
function MinWidth()
	local owner = state.owner
	if not (state.below and owner and owner.GetWidth) then return nil end
	local w = tonumber(owner:GetWidth())
	if not w then return nil end
	if state.style == "blizzard" then w = w - BLIZ.OUT_L - BLIZ.OUT_R end
	if state.style == "editmode" then w = w - 2 * EDIT.OUT_X end
	return w
end

-- The look asked for: "blizzard", "editmode" (the blizzard look when this client lacks its background), else "flat".
local function StyleOf(opts)
	local style = type(opts) == "table" and opts.style or nil
	if style == "editmode" then return AtlasInfo(EDIT.BG) and "editmode" or "blizzard" end
	return style == "blizzard" and "blizzard" or "flat"
end

local function Open(owner, generator, below, opts)
	if type(generator) ~= "function" then return end
	Close()
	state.owner, state.generator, state.below, state.path = owner, generator, below, {}
	state.style = StyleOf(opts)
	local right = type(opts) == "table" and opts.anchor == "right"
	local root = Generate()
	if not root or not root:HasElements() then state.owner, state.generator = nil, nil return end -- an empty menu is not drawn
	state.root = root
	local level = Level(1)
	local strata = Strata(owner)
	level:SetFrameStrata(strata)
	level:SetFrameLevel(100)
	Fill(level, root, MinWidth())
	level:ClearAllPoints()
	-- The blizzard look: its metal (OUT_L left of the level, OUT_T over its top) clear of the button or the pointer.
	local dx, dy = 0, 0
	if state.style == "blizzard" then dx, dy = BLIZ.OUT_L, -BLIZ.OUT_T end
	-- The editmode look: its background (EDIT.OUT_X past the sides) lines up with the field's edges.
	if state.style == "editmode" then dx, dy = EDIT.OUT_X, -EDIT.OUT_Y end
	if below and owner and right then
		-- opts.anchor "right" (0.98.7, the restock list's gear at its window's right edge): the menu's right edge under the
		-- button's, so it opens inward; the blizzard look's metal hangs OUT_R past the level.
		level:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", state.style == "blizzard" and -BLIZ.OUT_R or 0, dy - 2)
	elseif below and owner then
		level:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", dx, dy - 2)
	else
		local x, y = 0, 0
		if GetCursorPosition then x, y = GetCursorPosition() end
		local scale = tonumber(UIParent:GetEffectiveScale()) or 1
		level:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (tonumber(x) or 0) / scale + dx, (tonumber(y) or 0) / scale + dy)
	end
	local c = Catcher()
	c:SetFrameStrata(strata)
	c:SetFrameLevel(90)
	c:Show()
	level:SetAlpha(1)
	level:Show()
	state.serial = state.serial + 1
	-- The editmode look arrives from its field: alpha in and 4 down to its place, 140 ms (Reduce motion: at once).
	if state.style == "editmode" and below and owner and not right and ns.Motion and not InCombatLockdown() then
		-- The drop is an offset on the place it was given: each step moves it only while that place is still the one the
		-- step before left (0.99.115: the saved point was set again every frame for 140 ms, undoing a place given
		-- meanwhile - a refresh, a move to keep it on the screen); a place given meanwhile stands and only the fade goes on.
		local point, rel, relPoint, x, y = level:GetPoint(1)
		local placed, given = y, false
		ns.Motion.Run(level, "menuIn", EDIT.IN, 0, function(p)
			level:SetAlpha(p)
			if given then return end
			local p1, r1, rp1, x1, y1 = level:GetPoint(1)
			-- (offsets read back as 32-bit floats: compared to a hundredth)
			if p1 ~= point or r1 ~= rel or rp1 ~= relPoint or math.abs((x1 or 0) - (x or 0)) > 0.01 or math.abs((y1 or 0) - (placed or 0)) > 0.01 then
				given = true
				return
			end
			placed = y + EDIT.DROP * (1 - p)
			level:SetPoint(point, rel, relPoint, x, placed)
		end, nil, ns.Motion.EaseOut)
	end
end

-- MenuUtil.CreateContextMenu's shape: the menu at the pointer. opts: { style = "flat" (the default) or "blizzard",
-- anchor = "right" (a dropdown's only: its right edge under its owner's, for a button at a window's right edge) }.
function ns.ContextMenu(owner, generator, opts) Open(owner, generator, false, opts) end
-- A dropdown's menu: under its owner, at least as wide. opts as ns.ContextMenu's.
function ns.DropdownMenu(owner, generator, opts) Open(owner, generator, true, opts) end
-- The open menu (docs/harness): its level frames, the owner, the root description and the look; nil when none is open.
function ns.ContextMenuOpen()
	if not (levels[1] and levels[1]:IsShown()) then return nil end
	return { levels = levels, owner = state.owner, root = state.root, catcher = catcher, style = state.style }
end
ns.ContextMenuClose = function() Close() end

--------------------------------------------------------------------------------
-- A dropdown button of ours (for the places a DropdownButton template stood): the options panel's dropdown look -
-- field fill, line border, the label, a down arrow - whose click opens ns.DropdownMenu. opts = { width, height, text,
-- generator(owner, root), textFn() (the label, read on every open and SetText) }.
--------------------------------------------------------------------------------

function ns.MenuButton(parent, opts)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(opts.width or 140, opts.height or 22)
	Style.Solid(button, "BACKGROUND", "field"):SetAllPoints()
	local border = Style.Border(button, "line")
	button.text = Style.Text(button, 12, "text")
	button.text:SetPoint("LEFT", 8, 0)
	button.text:SetPoint("RIGHT", -18, 0)
	button.text:SetJustifyH("LEFT")
	button.text:SetWordWrap(false)
	button.text:SetText(opts.text or "")
	for i, width in ipairs({ 7, 5, 3 }) do
		local line = Style.Solid(button, "ARTWORK", "muted")
		line:SetSize(width, 1)
		line:SetPoint("CENTER", button, "RIGHT", -10, 2 - i)
	end
	function button:Update()
		if opts.textFn then
			local ok, text = pcall(opts.textFn)
			if ok and text then self.text:SetText(text) end
		end
	end
	button.onMenuPick = button.Update
	button:SetScript("OnEnter", function() border:SetColor("lineHi") end)
	button:SetScript("OnLeave", function() border:SetColor("line") end)
	button:SetScript("OnClick", Guard(function(self)
		ns.DropdownMenu(self, function(owner, root)
			opts.generator(owner, root)
		end)
	end))
	button:Update()
	return button
end
