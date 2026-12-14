-- Action bars > Bar sets (docs/mockups/wave8.html Spec "Bar sets" and "3. Bar sets", wave8-sets.png, wave8-save.png,
-- wave8-states.png, wave8-motion-load-120ms.png, wave8-motion-save-90ms.png). The data and every rule are in
-- Modules/Bars/BarSets.lua; this file draws the page.
--   * The Sets block is the page's strip under the title (Panel's preview, our own `bg`): the list (206 wide, rows 30,
--     the chosen row on `field` with a 2-unit `accent` edge that slides 140 ms) and the chosen set's preview: tiles 32
--     (icon 30, 1-unit `line` edge), 4 apart, rows 36, the bar number 11 `muted` at x 0; a slot the load would not
--     change at 0.32 alpha; the key 9 `text` top right, shortened (KeyText: "s-MWU", "AU") and clipped to the tile;
--     a 5 x 5 square top left (`info` a new macro, `attention` learned later, `danger` cannot be placed / not in your
--     bags). Bars empty in both: one 11 `faint` line; the legend
--     line under it. Load (the default button), Update, Rename, Export, Import; Delete at the right end.
--   * In combat Load and Update are faint with "Loading waits until combat ends" beside them (not queued). Load writes
--     every slot inside the click and the interface reloads right after (rulebook "Action slots: written from addon
--     code only with a reload right after"); Load's tooltip says so.
--   * Spells learned since a load: the page's notice band names them with Fill in (a click: placed, then the reload).
--   * Save bars (the title row) opens the own-window popup (UI/ProfilePopups.lua's parts): Name (prefilled, focused),
--     Keybinds Save them | Leave out, a summary line, an `attention` band when that name exists.
--   * Motion: picking a set slides the edge and cross-fades only the tiles that differ (0.25 to 1, 120 ms); a new set
--     (Save, Import) fades in where it lands (200 ms) while the rows below move down (280 ms). The spec's load motion
--     (tiles dimming batch by batch) is gone with the batches: a load ends in a reload. Nothing moves on the action
--     bars. Reduce motion = end state.
--   * The Loading section (Keybinds, Empty slots, Unlearned spells) is a normal options section below.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local BarSets, Popups = ns.BarSets, ns.ProfilePopups
local Guard = ns.Guard("bar sets page")

local MODULE_ID = "barSets"
local HEAD, LIST_HEAD, ROW = 32, 22, 30
local LIST_W, GAP = 206, 16
local TILE, TILE_GAP, TILE_ROW, LABEL_W = 32, 4, 36, 18
local KEY_SIZE = 9 -- a tile's key text (SetKey: down to 7 when that is too wide)
local TILE_ROWS = 5 -- rows of tiles in sight; more scroll
local LEGEND = 24
local BUTTONS = 22
local STRIP = HEAD + LIST_HEAD + 6 + TILE_ROWS * TILE_ROW + 16 + LEGEND + 10 + BUTTONS
local DIM = 0.32
local MARK_ROOM = 90 -- Test mode: the Sets rule leaves this much of the strip's top right to the mark
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local QUESTION = 134400 -- the "?" icon

local page = {} -- the built strip's parts
local Refresh

local function Width() return ns.Panel and ns.Panel.CONTENT or 678 end
local function InFight() return InCombatLockdown() and true or false end

--------------------------------------------------------------------------------
-- Small parts
--------------------------------------------------------------------------------

-- A section head as the panel draws it: a 14 heading title, a muted meta after it, the rule to the right edge.
local function Head(parent, title, width)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetPoint("TOPLEFT", 0, 0)
	holder:SetSize(width, HEAD)
	holder.title = Style.Text(holder, 14, "heading")
	holder.title:SetPoint("LEFT", 0, 0)
	holder.title:SetText(title)
	holder.meta = Style.Text(holder, 11, "muted")
	holder.meta:SetPoint("LEFT", holder.title, "RIGHT", 8, 0)
	holder.meta:SetWordWrap(false)
	holder.rule = Style.Solid(holder, "BORDER", "heading", 0.22)
	holder.rule:SetPoint("LEFT", holder.meta, "RIGHT", 10, 0)
	holder.rule:SetPoint("RIGHT", holder, "RIGHT", 0, 0)
	holder.rule:SetHeight(1)
	return holder
end

local function DateText(stamp)
	stamp = tonumber(stamp)
	if not stamp or stamp <= 0 or type(date) ~= "function" then return "-" end
	local ok, t = pcall(date, "*t", stamp)
	local okNow, now = pcall(date, "*t")
	if not (ok and type(t) == "table") then return "-" end
	if okNow and type(now) == "table" and now.year == t.year and now.month == t.month and now.day == t.day then return "today" end
	return ("%d %s"):format(t.day or 1, MONTHS[t.month or 1] or "")
end
page.DateText = DateText

local Plain = ns.Plain

local Call = ns.Call

-- An entry's icon and name.
local function Icon(entry)
	if type(entry) ~= "table" then return nil end
	if entry.k == "spell" then return Call(C_Spell and C_Spell.GetSpellTexture, entry.id) or QUESTION end
	if entry.k == "item" then return Call(C_Item and C_Item.GetItemIconByID, entry.id) or QUESTION end
	if entry.k == "macro" then return (type(entry.i) == "number" or type(entry.i) == "string") and entry.i or QUESTION end
	return QUESTION
end

local function MacroLine(body)
	for line in tostring(body or ""):gmatch("[^\n]+") do
		if not line:match("^%s*#") and line:match("%S") then return line end
	end
	return ""
end

local function ActionName(entry)
	if type(entry) ~= "table" then return "Empty" end
	if entry.k == "spell" then return Plain(entry.n, "string") or Plain(Call(C_Spell and C_Spell.GetSpellName, entry.id), "string") or ("Spell " .. tostring(entry.id)) end
	if entry.k == "item" then return Plain(Call(C_Item and C_Item.GetItemNameByID, entry.id), "string") or ("Item " .. tostring(entry.id)) end
	if entry.k == "macro" then
		local name = type(entry.n) == "string" and entry.n:match("%S") and entry.n or nil
		local line = MacroLine(entry.b)
		if #line > 40 then line = line:sub(1, 37) .. "..." end
		return "Macro" .. (name and (" " .. name) or "") .. (line ~= "" and (": " .. line) or "")
	end
	if entry.k == "flyout" then return "Flyout " .. tostring(entry.id) end
	return "Kept as it is"
end
page.ActionName = ActionName

-- Short names for the keys whose GetBindingText short form is still a word or two on Forever ("Arrow Up",
-- "Mouse Wheel Up": too wide for a 32-unit tile, 2026-10-11), in the action buttons' own hotkey style.
local SHORT_KEY = {
	MOUSEWHEELUP = "MWU", MOUSEWHEELDOWN = "MWD", BUTTON1 = "M1", BUTTON2 = "M2", BUTTON3 = "M3",
	UP = "AU", DOWN = "AD", LEFT = "AL", RIGHT = "AR",
	PAGEUP = "PU", PAGEDOWN = "PD", HOME = "Hm", END = "End", INSERT = "Ins", DELETE = "Del",
	BACKSPACE = "BS", SPACE = "Sp", ENTER = "Ent", ESCAPE = "Esc", TAB = "Tab", CAPSLOCK = "Cap",
	NUMLOCK = "NL", PRINTSCREEN = "PS", SCROLLLOCK = "SL", PAUSE = "Pau",
	NUMPADPLUS = "N+", NUMPADMINUS = "N-", NUMPADMULTIPLY = "N*", NUMPADDIVIDE = "N/", NUMPADDECIMAL = "N.",
}
local SHORT_MOD = { SHIFT = "s", CTRL = "c", ALT = "a", META = "m" }

-- The key text as Blizzard's buttons draw it, shortened to fit a tile: one modifier "s-", "c-", "a-"; two or more as
-- one group "cs-" (0.95.1: "s-c-MWU" was about 34 wide at 8 on a 30-wide key), then the key's short name (SHORT_KEY,
-- BUTTONn "Mn", NUMPADn "Nn"), else GetBindingText's short form (F-keys, letters, localised keys).
local function KeyText(key)
	if type(key) ~= "string" or key == "" then return "" end
	local mods, base = "", key
	while true do
		local mod, rest = base:match("^(%u+)%-(.+)$")
		if not (mod and SHORT_MOD[mod]) then break end
		mods, base = mods .. SHORT_MOD[mod], rest
	end
	if mods ~= "" then mods = mods .. "-" end
	local short = SHORT_KEY[base]
		or (base:match("^BUTTON(%d+)$") and "M" .. base:match("^BUTTON(%d+)$"))
		or (base:match("^NUMPAD(%d)$") and "N" .. base:match("^NUMPAD(%d)$"))
		or Plain(Call(GetBindingText, base, 1), "string") or base
	return mods .. short
end
page.KeyText = KeyText

local function ButtonWhy(button, why)
	button.why = why
	Popups.SetUsable(button, why == nil)
	if button.blocker then button.blocker:SetShown(why ~= nil) end
end

-- A faint button still says why on hover: a frame over it keeps the mouse.
local function Blocker(button)
	local blocker = CreateFrame("Frame", nil, button:GetParent())
	blocker:SetAllPoints(button)
	blocker:SetFrameLevel(button:GetFrameLevel() + 2)
	blocker:EnableMouse(true)
	blocker:SetScript("OnEnter", function(self)
		if not button.why then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(button.why, 0.86, 0.87, 0.88, true)
		GameTooltip:Show()
	end)
	blocker:SetScript("OnLeave", function() GameTooltip:Hide() end)
	blocker:Hide()
	button.blocker = blocker
end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local rows, pool = {}, {} -- set -> row
local order = {}         -- the list's entries in order (a set, or "others")

local function ChosenRow() return page.chosen and rows[page.chosen] end

local function PlaceEdge(animate)
	local edge, row = page.edge, ChosenRow()
	if not (edge and row) then if edge then edge:Hide() end return end
	local target = row.targetY or 0
	local from = edge.y
	edge:Show()
	if not animate or from == nil then
		Motion.Stop(edge, "slide")
		edge.y = target
		edge:SetPoint("TOPLEFT", page.rowsFrame, "TOPLEFT", 0, -target)
		return
	end
	Motion.Run(edge, "slide", 0.14, 0, function(p)
		edge.y = from + (target - from) * p
		edge:SetPoint("TOPLEFT", page.rowsFrame, "TOPLEFT", 0, -edge.y)
	end, nil, Motion.EaseOut)
end

local function Choose(set, animate)
	if page.chosen == set then return end
	page.chosen = set
	for rowSet, row in pairs(rows) do row.fill:SetShown(rowSet == set) end
	PlaceEdge(animate)
	Refresh(false, animate)
end
page.Choose = Choose

local StartRename, AskDelete

local function NewRow()
	local row = table.remove(pool)
	if row then return row end
	row = CreateFrame("Button", nil, page.rowsFrame)
	row:SetSize(LIST_W, ROW)
	row:RegisterForClicks("LeftButtonUp")
	row.fill = Style.Solid(row, "BACKGROUND", "field")
	row.fill:SetAllPoints()
	row.fill:Hide()
	row.hover = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hover:SetAllPoints()
	row.hover:Hide()
	row.hair = Style.Solid(row, "BORDER", "hair")
	row.hair:SetPoint("TOPLEFT", 12, 0)
	row.hair:SetPoint("TOPRIGHT", 0, 0)
	row.hair:SetHeight(1)
	row.body = CreateFrame("Frame", nil, row)
	row.body:SetAllPoints()
	row.name = Style.Text(row.body, 12, "text")
	row.name:SetPoint("LEFT", 12, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.name.cutWithTip = true -- by design: a long name ends in "...", the whole name in the row's tooltip and in Delete's popup
	row.chip = CreateFrame("Frame", nil, row.body)
	row.chip:SetSize(38, 14)
	local r, g, b = Style.Color("info")
	row.chip.fill = row.chip:CreateTexture(nil, "ARTWORK")
	row.chip.fill:SetAllPoints()
	row.chip.fill:SetColorTexture(r, g, b, 0.14)
	row.chip.text = Style.Text(row.chip, 11, "info")
	row.chip.text:SetPoint("CENTER", 0, 0)
	row.chip.text:SetText("Undo")
	row.date = Style.Text(row.body, 12, "muted")
	row.date:SetPoint("RIGHT", -10, 0)
	row.date:SetJustifyH("RIGHT")
	-- Rename in place: a field where the name is.
	row.field = Popups.Field(row, LIST_W - 16)
	row.field:SetMaxLetters(BarSets.NAME_MAX)
	row.field:SetPoint("LEFT", 6, 0)
	row.field.edge:SetColor("accent")
	row.field:SetScript("OnEditFocusLost", function(self) self.edge:SetColor("accent") end)
	row.field:Hide()
	row:SetScript("OnEnter", function(self)
		self.hover:SetShown(page.chosen ~= self.set)
		if self.others or self.field:IsShown() then return end
		local set = self.set
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(BarSets.SafeName(set.name), 1, 1, 1)
		local s = BarSets.Summary(set)
		GameTooltip:AddLine(("%s \194\183 %d actions \194\183 %d macros%s"):format(s.bars, s.actions, s.macros, set.keys and (" \194\183 %d keybinds"):format(s.binds) or ""), 0.86, 0.87, 0.88, true)
		if set.class ~= BarSets.PlayerClass() then GameTooltip:AddLine(("Saved by a %s"):format(BarSets.ClassName(set.class):lower()), 0.86, 0.87, 0.88) end
		if BarSets.IsUndo(set) then GameTooltip:AddLine("Your bars as they were before the last load", 0.52, 0.54, 0.57, true) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self) self.hover:Hide() GameTooltip:Hide() end)
	row:SetScript("OnClick", Guard(function(self)
		if self.others then
			page.showOthers = not page.showOthers
			Refresh(true)
			return
		end
		Choose(self.set, true)
	end))
	return row
end

local function FillRow(row, entry)
	row.others = entry == "others"
	row.set = not row.others and entry or nil
	row.chip:Hide()
	row.name:SetWidth(0)
	if row.others then
		row.name:SetText(page.othersText or "")
		row.name:SetTextColor(Style.Color("faint"))
		row.name:SetWidth(LIST_W - 24)
		row.date:SetText("")
		row.fill:Hide()
		return
	end
	local set = entry
	local undo = BarSets.IsUndo(set)
	row.name:SetText(BarSets.SafeName(set.name))
	row.name:SetTextColor(Style.Color("text"))
	local foreign = set.class ~= BarSets.PlayerClass()
	row.date:SetText(foreign and BarSets.ClassName(set.class) or DateText(set.saved))
	local room = LIST_W - 12 - 8 - math.ceil(row.date:GetStringWidth() or 30) - 10 - (undo and (38 + 8) or 0)
	row.name:SetWidth(math.max(1, math.min(math.ceil(row.name:GetStringWidth() or 0) + 1, room)))
	row.chip:SetShown(undo)
	row.chip:ClearAllPoints()
	row.chip:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
	row.fill:SetShown(page.chosen == set)
end

-- Rows to their places: kept rows glide (280 ms), new ones fade in where they land (200 ms).
local function LayoutRows(list, others, animate)
	local entries = {}
	for _, set in ipairs(list) do entries[#entries + 1] = set end
	if others > 0 then
		page.othersText = page.showOthers and "Hide the other classes' sets" or ("%d set%s for other classes"):format(others, others == 1 and "" or "s")
		-- after this class's sets (and before theirs when they show)
		local own = 0
		for _, set in ipairs(list) do if set.class == BarSets.PlayerClass() or BarSets.IsUndo(set) then own = own + 1 end end
		table.insert(entries, own + 1, "others")
	end
	local keep = {}
	for index, entry in ipairs(entries) do
		keep[entry] = true
		local row = rows[entry]
		local fresh = row == nil
		if fresh then
			row = NewRow()
			rows[entry] = row
		end
		FillRow(row, entry)
		row.hair:SetShown(index > 1)
		local target = (index - 1) * ROW
		local from = row.targetY
		row.targetY = target
		row:Show()
		if fresh then
			row:SetPoint("TOPLEFT", 0, -target)
			if animate then
				row:SetAlpha(0)
				Motion.Run(row, "fade", 0.2, 0, function(p) row:SetAlpha(p) end, nil, Motion.EaseOut)
			else
				Motion.Stop(row, "fade")
				row:SetAlpha(1)
			end
		elseif animate and from and from ~= target then
			Motion.Run(row, "move", 0.28, 0, function(p) row:SetPoint("TOPLEFT", 0, -(from + (target - from) * p)) end, nil, Motion.EaseOut)
		else
			Motion.Stop(row, "move")
			row:SetPoint("TOPLEFT", 0, -target)
		end
	end
	for entry, row in pairs(rows) do
		if not keep[entry] then
			rows[entry] = nil
			row:Hide()
			row.field:Hide()
			row.name:SetAlpha(1)
			row.targetY = nil
			pool[#pool + 1] = row
		end
	end
	order = entries
	page.rowsFrame:SetHeight(math.max(1, #entries * ROW))
end

-- No sets of this class: the empty state. none: no sets at all - the list runs the whole width (its header line and
-- Saved to the right edge, no preview column) with the empty state in its middle; else (only other classes' sets) it
-- fills the preview column. The Import under the list goes: the empty state has its own beside Save bars.
local function PlaceEmpty(empty, none)
	local W = Width()
	page.listLine:ClearAllPoints()
	page.listLine:SetPoint("BOTTOMLEFT")
	page.savedHead:ClearAllPoints()
	if none then
		page.listLine:SetPoint("BOTTOMRIGHT", page.header, "BOTTOMRIGHT", 0, 0)
		page.savedHead:SetPoint("RIGHT", page.header, "RIGHT", -10, 0)
	else
		page.listLine:SetPoint("BOTTOMRIGHT", page.header, "BOTTOMLEFT", LIST_W, 0)
		page.savedHead:SetPoint("RIGHT", page.header, "LEFT", LIST_W - 10, 0)
	end
	page.tilesLine:SetShown(not none)
	local state = page.emptyState
	state:ClearAllPoints()
	if none then
		state:SetPoint("TOPLEFT", 0, -page.listTop)
		state:SetSize(W, STRIP - page.listTop)
	else
		state:SetPoint("TOPLEFT", page.tilesX, -page.listTop)
		state:SetSize(W - page.tilesX, STRIP - page.listTop - page.bottomRoom)
	end
	state:SetShown(empty)
	page.importButton:SetShown(not empty)
end

--------------------------------------------------------------------------------
-- The preview tiles
--------------------------------------------------------------------------------

local tiles = {} -- pooled, by place: tiles[rowIndex][i]
local tileRows = {}

local MARK_COLOR = { macro = "info", later = "attention", blocked = "danger", bags = "danger", full = "danger", smart = "attention" }

local function TileTooltip(tile)
	local info = tile.info
	if not info then return end
	local white, grey = HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR
	GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
	GameTooltip:AddLine(BarSets.Label(info.slot), grey.r, grey.g, grey.b)
	local shown = info.want or info.now
	GameTooltip:AddLine(info.want and ActionName(info.want) or (info.change and "Empty" or ActionName(info.now)), white.r, white.g, white.b)
	if info.now and shown ~= info.now then GameTooltip:AddLine("Now: " .. ActionName(info.now), grey.r, grey.g, grey.b) end
	local reason, color
	local mark = info.mark
	if mark == "later" then
		if BarSets.UnlearnedMode() == "later" then reason = "Not learned yet: fills in when you learn it" else reason = "Not learned yet: skipped" end
		color = "attention"
	elseif mark == "macro" then
		reason, color = "A new macro: made when you load", "info"
	elseif mark == "bags" then
		reason, color = "Not in your bags: it may not be placed", "danger"
	elseif mark == "blocked" then
		reason, color = "Cannot be placed", "danger"
	elseif mark == "smart" then
		reason, color = ("Your smart %s macro is off: skipped. Turn it on on the Macros page"):format(tostring(info.smart)), "attention"
	elseif mark == "full" then
		reason, color = "Macros full: no room for this one", "danger"
	elseif not info.change then
		reason, color = "No change", "muted"
	end
	if reason then
		local r, g, b = Style.Color(color)
		GameTooltip:AddLine(reason, r, g, b, true)
	end
	GameTooltip:Show()
end

-- A tile's key text at 9, stepped down to 8, then 7 while it is wider than its 30 (a long key with modifiers grouped by
-- KeyText: "sc-MWD" is about 35 at 9 and 31 at 8), so it shows whole; a key still wider at 7 is clipped.
local KEY_MIN = KEY_SIZE - 2
local function KeyFits(fs)
	local need = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
	return not (type(need) == "number" and not (issecretvalue and issecretvalue(need)) and need > TILE - 2)
end
local function SetKey(tile, text)
	local fs = tile.key
	if fs.keySize ~= KEY_SIZE then
		Style.SetFont(fs, Style.UI_FONT, KEY_SIZE, "")
		fs.keySize = KEY_SIZE
	end
	fs:SetText(text)
	if text == "" then return end
	while fs.keySize > KEY_MIN and not KeyFits(fs) do
		fs.keySize = fs.keySize - 1
		Style.SetFont(fs, Style.UI_FONT, fs.keySize, "")
	end
end

page.SetKey = SetKey -- the self-test draws a long key on a tile

local function NewTile(parent)
	local tile = CreateFrame("Frame", nil, parent)
	tile:SetSize(TILE, TILE)
	tile.bg = Style.Solid(tile, "BACKGROUND", "field")
	tile.bg:SetAllPoints()
	tile.edge = Style.Border(tile, "line")
	tile.icon = tile:CreateTexture(nil, "ARTWORK")
	tile.icon:SetPoint("TOPLEFT", 1, -1)
	tile.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	tile.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	-- The key: 9 high, one line clipped to the tile (2026-10-11: long names ran over the next tiles); 1 in from the
	-- right edge, so "s-MWD" fits whole at 9 (0.95.1: the self-test measured it 30 wide); SetKey steps a longer one down to 7.
	tile.key = Style.Text(tile, KEY_SIZE, "text")
	tile.key.keySize = KEY_SIZE -- the first SetKey keeps the font Style.Text set
	tile.key:SetPoint("TOPRIGHT", -1, -2)
	tile.key:SetWidth(TILE - 2)
	tile.key:SetJustifyH("RIGHT")
	tile.key:SetWordWrap(false)
	if tile.key.SetNonSpaceWrap then tile.key:SetNonSpaceWrap(false) end
	if tile.key.SetMaxLines then tile.key:SetMaxLines(1) end
	tile.square = tile:CreateTexture(nil, "OVERLAY")
	tile.square:SetSize(5, 5)
	tile.square:SetPoint("TOPLEFT", 2, -2)
	tile.square:Hide()
	tile:EnableMouse(true)
	tile:SetScript("OnEnter", function(self)
		self.edge:SetColor("muted")
		TileTooltip(self)
	end)
	tile:SetScript("OnLeave", function(self)
		self.edge:SetColor("line")
		GameTooltip:Hide()
	end)
	return tile
end

local function TileRow(index)
	local row = tileRows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, page.tilesFrame)
	row:SetSize(LABEL_W + 12 * TILE + 11 * TILE_GAP, TILE)
	row.label = Style.Text(row, 11, "muted")
	row.label:SetPoint("LEFT", 0, 0)
	tiles[index] = {}
	for i = 1, 12 do
		local tile = NewTile(row)
		tile:SetPoint("TOPLEFT", LABEL_W + (i - 1) * (TILE + TILE_GAP), 0)
		tiles[index][i] = tile
	end
	tileRows[index] = row
	return row
end

-- The rows of the preview: a row (bar) shows when the set or your bars hold something on it; in Test mode
-- (page.showAll) every bar shows, its empty slots too (bar 1's other pages still only when something is on them).
local function UsedRows(plan)
	local out, emptyBars = {}, {}
	for _, row in ipairs(BarSets.ROWS) do
		local used = page.showAll and row.bar ~= nil
		for slot = row.first, row.first + 11 do
			if used then break end
			local info = plan.slots[slot]
			if info and (info.want or info.now) then used = true end
		end
		if used then out[#out + 1] = row elseif not row.page then emptyBars[#emptyBars + 1] = row.bar.bar end
	end
	return out, emptyBars
end

-- "Bars 4-8 empty in both" (runs of bar numbers).
local function EmptyLine(bars)
	if #bars == 0 then return "" end
	local parts, i = {}, 1
	while i <= #bars do
		local j = i
		while j < #bars and bars[j + 1] == bars[j] + 1 do j = j + 1 end
		parts[#parts + 1] = i == j and tostring(bars[i]) or (bars[i] .. "-" .. bars[j])
		i = j + 1
	end
	return ((#bars == 1 and "Bar " or "Bars ") .. table.concat(parts, ", ") .. " empty in both")
end
page.EmptyLine = EmptyLine

-- The tiles drawn from a plan. animate: tiles whose picture changed cross-fade from 0.25. mine: your bars as they are
-- (Test mode with no set to show): every tile at full strength. In Test mode (page.showAll) an empty slot is a
-- hollow tile (its edge only) with its key.
local function DrawTiles(plan, set, animate, mine)
	local used, emptyBars = UsedRows(plan)
	local all = page.showAll and true or false
	page.usedRows = used
	local keyed = set and set.keys and type(set.binds) == "table"
	for index, rowSpec in ipairs(used) do
		local row = TileRow(index)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 0, -((index - 1) * TILE_ROW))
		row:Show()
		row.label:SetText(rowSpec.label)
		for i = 1, 12 do
			local slot = rowSpec.first + i - 1
			local info = plan.slots[slot]
			local tile = tiles[index][i]
			tile.info = info
			tile.slot = slot
			local entry = info and (info.want or (not info.change and info.now)) or nil
			local texture = entry and Icon(entry) or nil
			local alpha = (info and info.change) and 1 or DIM
			if not entry or mine then alpha = 1 end
			tile.bg:SetShown(entry ~= nil or not all)
			local changedPicture = tile.texture ~= texture
			tile.texture = texture
			if texture then tile.icon:SetTexture(texture) tile.icon:Show() else tile.icon:Hide() end
			-- An unlearned spell: its icon greyed.
			tile.icon:SetDesaturated(info ~= nil and info.mark == "later")
			local command = BarSets.CommandOf(slot)
			local key
			if command and rowSpec.bar then
				if keyed then key = set.binds[command] and set.binds[command][1] else key = Plain(Call(GetBindingKey, command), "string") end
			end
			SetKey(tile, (entry or all) and KeyText(key) or "")
			local mark = info and info.mark
			if mark and MARK_COLOR[mark] then
				local r, g, b = Style.Color(MARK_COLOR[mark])
				tile.square:SetColorTexture(r, g, b, 1)
				tile.square:Show()
			else
				tile.square:Hide()
			end
			tile.targetAlpha = alpha
			if animate and changedPicture and texture and not Motion.reduced then
				tile:SetAlpha(0.25 * alpha)
				Motion.Run(tile, "fade", 0.12, 0, function(p) tile:SetAlpha((0.25 + 0.75 * p) * alpha) end, nil, Motion.EaseOut)
			else
				Motion.Stop(tile, "fade")
				tile:SetAlpha(alpha)
			end
		end
	end
	for index = #used + 1, #tileRows do tileRows[index]:Hide() end
	page.tilesFrame:SetHeight(math.max(1, #used * TILE_ROW))
	page.tilesScroll:SetVerticalScroll(0)
	-- Under the tiles: the bars empty in both, then the legend.
	local shownRows = math.min(#used, TILE_ROWS)
	local y = shownRows * TILE_ROW
	page.tilesScroll:SetHeight(math.max(1, y))
	page.emptyBars:ClearAllPoints()
	page.emptyBars:SetPoint("TOPLEFT", page.tilesScroll, "BOTTOMLEFT", LABEL_W, -2)
	page.emptyBars:SetText(EmptyLine(emptyBars))
	page.legend:ClearAllPoints()
	page.legend:SetPoint("TOPLEFT", page.tilesScroll, "BOTTOMLEFT", 0, -(emptyBars[1] and 18 or 4))
	page.DrawLegend(plan)
end

function page.DrawLegend(plan)
	local legend = page.legend
	legend.count:SetText(("%d slot%s change%s"):format(plan.changes, plan.changes == 1 and "" or "s", plan.changes == 1 and "s" or ""))
	local items = {
		{ plan.newMacros, "new macro", "new macros", "info" },
		{ plan.later, "learned later", "learned later", "attention" },
		{ plan.bags, "not in bags", "not in bags", "danger" },
		{ plan.blocked, "cannot be placed", "cannot be placed", "danger" },
		{ plan.smartMissing or 0, "smart macro off", "smart macros off", "attention" },
	}
	local x = math.ceil(legend.count:GetStringWidth() or 0) + 14
	local n = 0
	for _, item in ipairs(items) do
		if item[1] > 0 then
			n = n + 1
			local part = legend.parts[n]
			if not part then
				part = CreateFrame("Frame", nil, legend)
				part:SetSize(10, 14)
				part.square = part:CreateTexture(nil, "ARTWORK")
				part.square:SetSize(5, 5)
				part.square:SetPoint("LEFT", 0, 0)
				part.text = Style.Text(part, 11, "muted")
				part.text:SetPoint("LEFT", part.square, "RIGHT", 6, 0)
				legend.parts[n] = part
			end
			local r, g, b = Style.Color(item[4])
			part.square:SetColorTexture(r, g, b, 1)
			part.text:SetText(("%d %s"):format(item[1], item[1] == 1 and item[2] or item[3]))
			part:ClearAllPoints()
			part:SetPoint("LEFT", legend, "LEFT", x, 0)
			part:SetWidth(11 + math.ceil(part.text:GetStringWidth() or 0))
			part:Show()
			x = x + part:GetWidth() + 14
		end
	end
	for i = n + 1, #legend.parts do legend.parts[i]:Hide() end
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function page.Load()
	local set = page.chosen
	if not set then return nil, "unknown" end
	local plan, why = BarSets.Load(set)
	if not plan then
		page.loadWhy = why
		Refresh(false)
		return nil, why
	end
	return plan
end

function page.Update()
	if not page.chosen or InFight() then return end
	BarSets.Update(page.chosen)
end

function StartRename(set)
	local row = set and rows[set]
	if not row or row.renaming or BarSets.IsUndo(set) then return end
	row.renaming = true
	row.field:SetText(set.name)
	row.field:Show()
	row.field:SetAlpha(0)
	Motion.Run(row, "rename", 0.12, 0, function(p) row.name:SetAlpha(1 - p) row.date:SetAlpha(1 - p) row.field:SetAlpha(p) end)
	row.field:SetFocus()
	row.field:HighlightText()
	local function Finish(keepIt)
		row.renaming = nil
		row.field:SetScript("OnEnterPressed", nil)
		row.field:SetScript("OnEscapePressed", nil)
		if keepIt then BarSets.Rename(set, row.field:GetText()) end
		row.field:ClearFocus()
		FillRow(row, set)
		Motion.Run(row, "rename", 0.12, 0, function(p) row.name:SetAlpha(p) row.date:SetAlpha(p) row.field:SetAlpha(1 - p) end, function() row.field:Hide() end)
		Refresh(false)
	end
	row.field:SetScript("OnEnterPressed", Guard(function() Finish(true) end))
	row.field:SetScript("OnEscapePressed", Guard(function() Finish(false) end))
	row.field:SetScript("OnEditFocusLost", function(self) if self:IsShown() and self:GetAlpha() > 0.5 and self:GetScript("OnEnterPressed") then Finish(true) end end)
end
page.StartRename = StartRename

local function Count(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

-- The confirm popup's question (the whole name) and its line on what goes.
local function DeleteQuestion(set)
	local title = ("Delete %s?"):format(BarSets.SafeName(set.name))
	if BarSets.IsUndo(set) then
		return title, "The way back from the last load goes for good."
	end
	local s = BarSets.Summary(set)
	local parts = { Count(s.actions, "action") }
	if s.macros > 0 then parts[#parts + 1] = Count(s.macros, "macro") end
	if set.keys and s.binds > 0 then parts[#parts + 1] = Count(s.binds, "keybind") end
	local list = #parts > 1 and (table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]) or parts[1]
	return title, ("Its %s go for good; your bars stay as they are."):format(list)
end
page.DeleteQuestion = DeleteQuestion

-- Delete asks in the window's confirm popup (UI/Confirm.lua). A rename still being typed is kept first (as a click
-- elsewhere keeps it), so the question names the set as it is now.
function AskDelete(set)
	if not (set and rows[set]) then return end
	for _, row in pairs(rows) do
		if row.renaming then
			row.field:ClearFocus() -- its OnEditFocusLost keeps the name
			local lost = row.renaming and row.field:GetScript("OnEditFocusLost")
			if lost then lost(row.field) end
		end
	end
	if not rows[set] then return end
	local title, text = DeleteQuestion(set)
	page.asking = set
	ns.Confirm.Open({ title = title, text = text, action = "Delete", danger = true, owner = "barSets",
		onConfirm = function() page.asking = nil page.DoDelete(set) end,
		onCancel = function() page.asking = nil end })
end
page.AskDelete = AskDelete

function page.DoDelete(set)
	local row = set and rows[set]
	if not row then return end
	local index
	for i, entry in ipairs(order) do if entry == set then index = i end end
	rows[set] = nil
	BarSets.Delete(set) -- its Notify redraws the list without the row
	if page.chosen == set then
		local list = BarSets.List(page.showOthers)
		page.chosen = list[math.min(index or 1, #list)]
	end
	Motion.Run(row, "fade", 0.14, 0, function(p) row:SetAlpha(1 - p) end, function()
		row:Hide()
		row:SetAlpha(1)
		row.targetY = nil
		pool[#pool + 1] = row
	end, function(t) return t * t end)
	Refresh(true)
end

--------------------------------------------------------------------------------
-- Popups: Save bars, Export, Import (UI/ProfilePopups.lua's parts)
--------------------------------------------------------------------------------

local built = {}
local PAD, HEADER = Popups.PAD, Popups.HEADER
local PW = Popups.WIDTH

local function SaveSummary(withKeys)
	local set = BarSets.Snapshot(withKeys)
	local s = BarSets.Summary(set)
	local parts = { s.bars, ("%d actions"):format(s.actions), ("%d macros"):format(s.macros) }
	if withKeys then parts[#parts + 1] = ("%d keybinds"):format(s.binds) end
	-- Macros all named " " with different bodies that the slot cannot tell apart: kept as they are, not saved. A line of
	-- its own (report 20261208-103317: at the end of the summary it was cut to "2 mac...").
	local note = s.alike > 0 and ("%d macro%s could not be told apart: not saved"):format(s.alike, s.alike == 1 and "" or "s") or nil
	return table.concat(parts, "  \194\183  "), note
end

local NOTE_H = 14 -- the alike-macros line, when there is one
-- The summary and its note, then the band under them.
local function LaySave(f, withKeys)
	local text, note = SaveSummary(withKeys)
	f.summary:SetText(text)
	f.note:SetText(note or "")
	f.note:SetShown(note ~= nil)
	f.extra = note and NOTE_H or 0
	f.band:ClearAllPoints()
	f.band:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 20 + 12 + 12 + 14 + 12 + f.extra))
end

local function BuildSave()
	local f = Popups.Shell("barsave", "Save bars")
	local nameLabel = Popups.Label(f, "Name", 12, "muted")
	nameLabel:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 4))
	f.name = Popups.Field(f, PW - PAD * 2 - 84)
	f.name:SetMaxLetters(BarSets.NAME_MAX)
	f.name:SetPoint("TOPLEFT", PAD + 84, -(HEADER + PAD))
	local keysLabel = Popups.Label(f, "Keybinds", 12, "muted")
	keysLabel:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 4))
	f.keys = Widgets.Segmented(f, { choices = { { value = true, label = "Save them" }, { value = false, label = "Leave out" } }, onChange = function(value)
		f.withKeys = value
		LaySave(f, value)
		page.SaveCheck(f.name:GetText())
	end })
	f.keys:SetPoint("TOPLEFT", PAD + 84, -(HEADER + PAD + 22 + 12))
	local rule = Style.Solid(f, "BORDER", "line")
	rule:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 20 + 12))
	rule:SetPoint("TOPRIGHT", -PAD, -(HEADER + PAD + 22 + 12 + 20 + 12))
	rule:SetHeight(1)
	f.summary = Popups.Label(f, "", 11, "muted")
	f.summary:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 20 + 12 + 12))
	f.summary:SetWidth(PW - PAD * 2)
	f.summary:SetWordWrap(false)
	f.note = Popups.Label(f, "", 11, "muted")
	f.note:SetPoint("TOPLEFT", f.summary, "BOTTOMLEFT", 0, -2)
	f.note:SetWidth(PW - PAD * 2)
	f.note:SetWordWrap(false)
	f.note:Hide()
	f.extra = 0
	f.band = Widgets.Band(f, PW - PAD * 2)
	f.band:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 20 + 12 + 12 + 14 + 12))
	f.band:Hide()
	f.save, f.cancel = Popups.Answers(f, "Save", Guard(function() page.SaveNow() end), "Cancel", function() Popups.Close() end)
	f.name:SetScript("OnEnterPressed", Guard(function() page.SaveNow() end))
	f.name:SetScript("OnEscapePressed", function() Popups.Close() end)
	f.name:SetScript("OnTextChanged", Guard(function(self) page.SaveCheck(self:GetText()) end))
	f.boxes = { f.name }
	return f
end

local SAVE_BASE = HEADER + PAD + 22 + 12 + 20 + 12 + 12 + 14 + 12 + 22 + PAD

-- The name typed: the band when that name exists, Save faint without a name.
function page.SaveCheck(text)
	local f = built.save
	if not f then return end
	local name = BarSets.CleanName(text)
	local exists = name and BarSets.Find(name)
	if exists then
		f.band:Set(("A set named %s exists: Save replaces it."):format(BarSets.SafeName(name)), nil, "attention")
		f.band.title:SetWidth(PW - PAD * 2 - 24)
		f.band.title:SetWordWrap(false)
		f.band:Show()
		f:SetHeight(SAVE_BASE + (f.extra or 0) + 28 + 12)
	else
		f.band:Hide()
		f:SetHeight(SAVE_BASE + (f.extra or 0))
	end
	local usable = name ~= nil and name ~= BarSets.UNDO_NAME
	Popups.SetUsable(f.save, usable)
end

function page.OpenSave(anchor)
	local f = built.save or BuildSave()
	built.save = f
	f.withKeys = true
	f.keys:SetValue(true)
	LaySave(f, true)
	local base = page.chosen and not BarSets.IsUndo(page.chosen) and page.chosen.class == BarSets.PlayerClass() and page.chosen.name or "Bars"
	f.name:SetText(BarSets.UniqueName(base) or base)
	page.SaveCheck(f.name:GetText())
	Popups.Open(f, "barsave", anchor or page.saveButton or page.frame)
	f.name:SetFocus()
	f.name:HighlightText()
	return f
end

function page.SaveNow()
	local f = built.save
	if not f or not f:IsShown() then return end
	local set, err = BarSets.Save(f.name:GetText(), f.withKeys)
	if not set then
		f.band:Set(err == "full" and "There are 100 bar sets already: delete one first." or "That name cannot be used.", nil, "danger")
		f.band:Show()
		f:SetHeight(SAVE_BASE + 28 + 12)
		return
	end
	Popups.Close()
	page.chosen = set
	Refresh(true)
	return set
end

local function BuildExport()
	local f = Popups.Shell("barexport", "Export")
	f.hint = Popups.Label(f, "Ctrl+C copies it  \194\183  anyone with SpookieUI can import it", 11, "muted")
	f.hint:SetPoint("TOPLEFT", PAD, -(HEADER + 12))
	f.field = Popups.StringField(f, PW - PAD * 2)
	f.field:SetPoint("TOPLEFT", PAD, -(HEADER + 12 + 16))
	f.meta = Popups.Label(f, "", 11, "muted")
	f.meta:SetPoint("TOPLEFT", f.field, "BOTTOMLEFT", 0, -8)
	f.meta:SetWidth(PW - PAD * 2)
	f.meta:SetWordWrap(true)
	f.close = Widgets.Button(f, "Close", function() Popups.Close() end)
	Popups.Footer(f, { f.close })
	local box = f.field.box
	box:SetScript("OnTextChanged", function(self, user)
		if user and f.text and self:GetText() ~= f.text then
			self:SetText(f.text)
			self:HighlightText()
		end
	end)
	box:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnEscapePressed", function() Popups.Close() end)
	f.boxes = { box }
	f:SetHeight(HEADER + 12 + 16 + Popups.FIELD_H + 8 + 28 + 22 + PAD)
	return f
end

function page.OpenExport(anchor)
	local set = page.chosen
	if not set then return end
	local f = built.export or BuildExport()
	built.export = f
	local text, err = BarSets.Encode(set)
	f.title:SetText("Export " .. BarSets.SafeName(set.name))
	f.text = text or ""
	f.field.box:SetText(f.text)
	if text then
		local s = BarSets.Summary(set)
		f.meta:SetText(("%s \194\183 %d actions \194\183 %d macros%s \194\183 %s"):format(s.bars, s.actions, s.macros,
			set.keys and (" \194\183 %d keybinds"):format(s.binds) or "", BarSets.ClassName(set.class)))
		f.meta:SetTextColor(Style.Color("muted"))
	else
		local info = BarSets.ERRORS[err or "client"]
		f.meta:SetText(info and info[1] or "This set could not be written as a string.")
		f.meta:SetTextColor(Style.Color("danger"))
	end
	Popups.Open(f, "barexport", anchor or page.exportButton)
	f.field.box:SetFocus()
	f.field.box:HighlightText()
	return f
end

local IMPORT_TOP = HEADER + 12 + Popups.FIELD_H + 12
local IMPORT_CLOSED = IMPORT_TOP + 22 + PAD

local function BuildImport()
	local f = Popups.Shell("barimport", "Import a bar set")
	f.field = Popups.StringField(f, PW - PAD * 2)
	f.field:SetPoint("TOPLEFT", PAD, -(HEADER + 12))
	local box = f.field.box
	box:SetMaxLetters(BarSets.MAX_TEXT + 1) -- a longer paste is cut here and read as too long
	f.placeholder = Popups.Label(f.field, "Paste a bar set here (Ctrl+V)", 12, "faint")
	f.placeholder:SetPoint("TOPLEFT", 7, -6)
	f.band = Widgets.Band(f, PW - PAD * 2)
	f.band:SetPoint("TOPLEFT", PAD, -IMPORT_TOP)
	f.band:Hide()
	local p = CreateFrame("Frame", nil, f)
	p:SetPoint("TOPLEFT", PAD, -IMPORT_TOP)
	p:SetSize(PW - PAD * 2, 10)
	local rule = Style.Solid(p, "BORDER", "line")
	rule:SetPoint("TOPLEFT")
	rule:SetPoint("TOPRIGHT")
	rule:SetHeight(1)
	p.name = Popups.Label(p, "", 14, "text")
	p.name:SetPoint("TOPLEFT", 0, -12)
	p.name:SetWidth(PW - PAD * 2)
	p.name:SetWordWrap(false)
	p.meta = Popups.Label(p, "", 11, "muted")
	p.meta:SetPoint("TOPLEFT", p.name, "BOTTOMLEFT", 0, -4)
	p.meta:SetWidth(PW - PAD * 2)
	p.meta:SetWordWrap(true)
	p.note = Widgets.Band(p, PW - PAD * 2)
	p.note:Hide()
	p.nameLabel = Popups.Label(p, "Name", 12, "muted")
	p.nameField = Popups.Field(p, PW - PAD * 2 - 84)
	p.nameField:SetMaxLetters(BarSets.NAME_MAX)
	p.hint = Popups.Label(p, "Lands as a new set; yours stay as they are.", 11, "muted")
	p:Hide()
	f.preview = p
	f.import, f.cancel = Popups.Answers(f, "Import", Guard(function() page.ImportNow() end), "Cancel", function() Popups.Close() end)
	f.boxes = { box, p.nameField }
	box:SetScript("OnEscapePressed", function() Popups.Close() end)
	p.nameField:SetScript("OnEscapePressed", function() Popups.Close() end)
	p.nameField:SetScript("OnEnterPressed", Guard(function() page.ImportNow() end))
	-- One decode per frame however fast the text changes (a paste fires several changes).
	local DecodeSoon = ns.Debounce(0, Guard(function()
		if f:IsShown() then page.ImportText(box:GetText()) end
	end))
	box:SetScript("OnTextChanged", function(self)
		f.placeholder:SetShown(self:GetText() == "")
		DecodeSoon()
	end)
	return f
end

-- What an import's note says: entries left out, macros to read before use.
local function ImportNote(result)
	local parts = {}
	if result.invalid > 0 then parts[#parts + 1] = ("%d entr%s this version cannot use %s left out"):format(result.invalid, result.invalid == 1 and "y" or "ies", result.invalid == 1 and "is" or "are") end
	if (result.scripts or 0) > 0 then parts[#parts + 1] = ("%d macro%s run%s a script (/run, /script or /console)"):format(result.scripts, result.scripts == 1 and "" or "s", result.scripts == 1 and "s" or "") end
	if result.macros > 0 then parts[#parts + 1] = ("holds %d macro%s: read %s before you use %s"):format(result.macros, result.macros == 1 and "" or "s", result.macros == 1 and "it" or "them", result.macros == 1 and "it" or "one") end
	if #parts == 0 then return nil end
	local text = table.concat(parts, "; ")
	text = text:sub(1, 1):upper() .. text:sub(2) .. "."
	if result.newer then text = "Made with a newer SpookieUI. " .. text end
	return text
end
page.ImportNote = ImportNote

-- The field's text read again: the band or the preview in place.
function page.ImportText(text)
	local f = built.import
	if not f then return end
	local result, err = BarSets.Decode(text)
	f.result = result
	local p = f.preview
	if not result then
		p:Hide()
		local info = err and BarSets.ERRORS[err]
		if info then
			f.band:Set(info[1], nil, info[2])
			f.band:Show()
			f:SetHeight(IMPORT_CLOSED + (f.band:GetHeight() or 28) + 12)
		else
			f.band:Hide()
			f:SetHeight(IMPORT_CLOSED)
		end
		Popups.SetUsable(f.import, false)
		return nil, err
	end
	f.band:Hide()
	p.name:SetText(BarSets.SafeName(result.name))
	local s = BarSets.Summary(result)
	p.meta:SetText(("%s \194\183 %s \194\183 %d actions \194\183 %d macros%s \194\183 SpookieUI %s"):format(BarSets.ClassName(result.class), s.bars,
		s.actions, s.macros, result.keys and (" \194\183 %d keybinds"):format(s.binds) or "", tostring(result.ver)))
	local y = 12 + (p.name:GetStringHeight() or 14) + 4 + (p.meta:GetStringHeight() or 12) + 12
	local note = ImportNote(result)
	p.note:ClearAllPoints()
	if note then
		p.note:Set(note, nil, "attention")
		p.note.title:SetWidth(PW - PAD * 2 - 24)
		p.note.title:SetWordWrap(true)
		local h = math.max(28, math.ceil(p.note.title:GetStringHeight() or 14) + 14)
		p.note:SetHeight(h)
		p.note:SetPoint("TOPLEFT", 0, -y)
		p.note:Show()
		y = y + h + 12
	else
		p.note:Hide()
	end
	p.nameLabel:ClearAllPoints()
	p.nameLabel:SetPoint("TOPLEFT", 0, -(y + 4))
	p.nameField:ClearAllPoints()
	p.nameField:SetPoint("TOPLEFT", 84, -y)
	y = y + 22 + 10
	p.hint:ClearAllPoints()
	p.hint:SetPoint("TOPLEFT", 0, -y)
	y = y + 14 + 6
	if not f.nameTyped or f.lastName ~= result.name then
		p.nameField:SetText(BarSets.UniqueName(result.name, result.class) or result.name)
		f.nameTyped = false
	end
	f.lastName = result.name
	p:SetHeight(y)
	local wasShown = p:IsShown()
	p:Show()
	f:SetHeight(IMPORT_TOP + y + 12 + 22 + PAD)
	if not wasShown and not Motion.reduced then
		p:SetAlpha(0)
		Motion.Run(p, "fade", 0.2, 0.06, function(q) p:SetAlpha(q) end, nil, Motion.EaseOut)
	else
		p:SetAlpha(1)
	end
	Popups.SetUsable(f.import, true)
	return result
end

function page.OpenImport(anchor)
	local f = built.import or BuildImport()
	built.import = f
	f.result, f.nameTyped, f.lastName = nil, false, nil
	f.band:Hide()
	f.preview:Hide()
	f:SetHeight(IMPORT_CLOSED)
	Popups.SetUsable(f.import, false)
	f.field.box:SetText("")
	f.placeholder:Show()
	f.preview.nameField:SetScript("OnTextChanged", function(_, user) if user then f.nameTyped = true end end)
	Popups.Open(f, "barimport", anchor or page.importButton)
	f.field.box:SetFocus()
	return f
end

function page.ImportNow()
	local f = built.import
	if not (f and f:IsShown() and f.result) then return end
	local set, err = BarSets.Import(f.result, f.preview.nameField:GetText())
	if not set then
		local info = BarSets.ERRORS[err or "foreign"]
		f.band:Set(info and info[1] or "This set could not be imported.", nil, "danger")
		f.band:Show()
		return
	end
	Popups.Close()
	if set.class ~= BarSets.PlayerClass() then page.showOthers = true end
	page.chosen = set
	Refresh(true)
	return set
end

--------------------------------------------------------------------------------
-- The strip
--------------------------------------------------------------------------------

local function Build(frame)
	page.frame = frame
	local W = Width()
	-- Our own page colour over the panel's stand-in for the game world.
	local bg = Style.Solid(frame, "BACKGROUND", "bg")
	bg:SetDrawLayer("BACKGROUND", 2)
	bg:SetAllPoints()

	page.head = Head(frame, "Sets", W)
	local header = CreateFrame("Frame", nil, frame)
	header:SetPoint("TOPLEFT", 0, -HEAD)
	header:SetSize(W, LIST_HEAD)
	local nameHead = Style.Text(header, 11, "muted")
	nameHead:SetPoint("LEFT", 12, 0)
	nameHead:SetText("Name")
	local savedHead = Style.Text(header, 11, "muted")
	savedHead:SetPoint("RIGHT", header, "LEFT", LIST_W - 10, 0)
	savedHead:SetText("Saved")
	page.setTitle = Style.Text(header, 11, "muted")
	page.setTitle:SetPoint("LEFT", LIST_W + GAP, 0)
	page.setTitle:SetWidth(200)
	page.setTitle:SetJustifyH("LEFT")
	page.setTitle:SetWordWrap(false)
	page.setMeta = Style.Text(header, 11, "muted")
	page.setMeta:SetPoint("RIGHT", 0, 0)
	page.setMeta:SetJustifyH("RIGHT")
	local listLine = Style.Solid(header, "BORDER", "hair")
	listLine:SetPoint("BOTTOMLEFT")
	listLine:SetHeight(1)
	local tilesLine = Style.Solid(header, "BORDER", "hair")
	tilesLine:SetPoint("BOTTOMLEFT", LIST_W + GAP, 0)
	tilesLine:SetPoint("BOTTOMRIGHT")
	tilesLine:SetHeight(1)
	page.header, page.savedHead, page.listLine, page.tilesLine = header, savedHead, listLine, tilesLine

	local top = HEAD + LIST_HEAD
	local bottomRoom = BUTTONS + 12
	-- The list
	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", 0, -top)
	scroll:SetSize(LIST_W, STRIP - top - bottomRoom)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * ROW)))
	end)
	page.listScroll = scroll
	page.rowsFrame = CreateFrame("Frame", nil, scroll)
	page.rowsFrame:SetSize(LIST_W, ROW)
	scroll:SetScrollChild(page.rowsFrame)
	local edge = CreateFrame("Frame", nil, page.rowsFrame)
	edge:SetSize(2, ROW)
	edge:SetFrameLevel(page.rowsFrame:GetFrameLevel() + 10)
	Style.Solid(edge, "ARTWORK", "accent"):SetAllPoints()
	edge:EnableMouse(false)
	edge:Hide()
	page.edge = edge

	-- The preview of the chosen set
	local tilesX = LIST_W + GAP
	page.tilesScroll = CreateFrame("ScrollFrame", nil, frame)
	page.tilesScroll:SetPoint("TOPLEFT", tilesX, -(top + 6))
	page.tilesScroll:SetSize(W - tilesX, TILE_ROWS * TILE_ROW)
	page.tilesScroll:EnableMouseWheel(true)
	page.tilesScroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * TILE_ROW)))
	end)
	page.tilesFrame = CreateFrame("Frame", nil, page.tilesScroll)
	page.tilesFrame:SetSize(W - tilesX, TILE_ROW)
	page.tilesScroll:SetScrollChild(page.tilesFrame)
	page.emptyBars = Style.Text(frame, 11, "faint")
	page.emptyBars:SetJustifyH("LEFT")
	page.legend = CreateFrame("Frame", nil, frame)
	page.legend:SetSize(W - tilesX, LEGEND)
	page.legend.count = Style.Text(page.legend, 11, "text")
	page.legend.count:SetPoint("LEFT", 0, 0)
	page.legend.parts = {}
	page.preview = { page.tilesScroll, page.emptyBars, page.legend }

	-- No sets of this class: the two ways to get one, Save bars and Import, centred under a line that says so. With
	-- no sets at all the list takes the whole width (no empty preview column beside it) and this sits in its middle;
	-- with only other classes' sets it fills the preview column beside their row (Refresh places it).
	page.emptyState = CreateFrame("Frame", nil, frame)
	page.emptyState.title = Style.Text(page.emptyState, 12, "text")
	page.emptyState.title:SetPoint("BOTTOM", page.emptyState, "CENTER", 0, 22)
	page.emptyState.title:SetText("No sets yet")
	page.emptyState.text = Style.Text(page.emptyState, 11, "muted")
	page.emptyState.text:SetPoint("TOP", page.emptyState.title, "BOTTOM", 0, -6)
	page.emptyState.text:SetText("Save your bars to make the first set, or import one")
	page.emptyState.buttons = CreateFrame("Frame", nil, page.emptyState)
	page.emptyState.button = Widgets.DefaultButton(page.emptyState.buttons, "Save bars", Guard(function(self) page.OpenSave(self) end))
	page.emptyState.import = Widgets.Button(page.emptyState.buttons, "Import", Guard(function(self) page.OpenImport(self) end))
	page.emptyState.button:SetHeight(BUTTONS)
	page.emptyState.import:SetHeight(BUTTONS)
	page.emptyState.button:SetPoint("LEFT", 0, 0)
	page.emptyState.import:SetPoint("LEFT", page.emptyState.button, "RIGHT", 8, 0)
	page.emptyState.buttons:SetSize(page.emptyState.button:GetWidth() + 8 + page.emptyState.import:GetWidth(), BUTTONS)
	page.emptyState.buttons:SetPoint("TOP", page.emptyState, "CENTER", 0, -12)
	page.emptyState:Hide()
	page.listTop, page.tilesX, page.bottomRoom = top, tilesX, bottomRoom

	-- Under the list: Load (the default), Update, Rename, Export, Import; Delete at the right end.
	local buttons = CreateFrame("Frame", nil, frame)
	buttons:SetPoint("BOTTOMLEFT", 0, 0)
	buttons:SetSize(W, BUTTONS)
	page.buttons = buttons
	page.load = Widgets.DefaultButton(buttons, "Load", Guard(function() page.Load() end))
	page.update = Widgets.Button(buttons, "Update", Guard(function() page.Update() end))
	page.rename = Widgets.Button(buttons, "Rename", Guard(function() StartRename(page.chosen) end))
	page.exportButton = Widgets.Button(buttons, "Export", Guard(function(self) page.OpenExport(self) end))
	page.importButton = Widgets.Button(buttons, "Import", Guard(function(self) page.OpenImport(self) end))
	local left
	for _, button in ipairs({ page.load, page.update, page.rename, page.exportButton, page.importButton }) do
		button:SetHeight(BUTTONS)
		if left then button:SetPoint("LEFT", left, "RIGHT", 8, 0) else button:SetPoint("LEFT", 0, 0) end
		left = button
	end
	page.delete = Widgets.Button(buttons, "Delete", Guard(function() AskDelete(page.chosen) end))
	page.delete:SetHeight(BUTTONS)
	page.delete:SetPoint("RIGHT", 0, 0)
	page.waitText = Style.Text(buttons, 11, "muted")
	page.waitText:SetPoint("RIGHT", page.delete, "LEFT", -12, 0)
	page.waitText:SetJustifyH("RIGHT")
	page.waitText:Hide()
	page.load.tip = "Puts this set on your bars. The interface reloads right after."
	page.update.tip = "Saves your bars into this set again."
	for _, button in ipairs({ page.load, page.update, page.rename, page.exportButton, page.delete }) do
		Blocker(button)
		button:HookScript("OnEnter", function(self)
			local text = self.why or self.tip
			if not text then return end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(text, 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		button:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end

	-- Combat and the bars changing redraw the strip: listened to only while it shows.
	page.events = CreateFrame("Frame", nil, frame)
	local RedrawSoon = ns.Debounce(0.2, Guard(function()
		if frame:IsVisible() then Refresh(false) end
	end))
	page.events:SetScript("OnEvent", Guard(function(_, event)
		if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
			Refresh(false)
			return
		end
		RedrawSoon()
	end))
	BarSets.OnChange(function()
		if not frame:IsVisible() then return end
		Refresh(true)
		-- the notice band (spells learned since the load) and the menu's attention square
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
	end)
end

-- The class's sets (and, asked for, the others'), the chosen set's preview, what can be pressed now.
function Refresh(animate, pick)
	if not page.frame then return end
	local list, others = BarSets.List(page.showOthers)
	local valid = false
	for _, set in ipairs(list) do if set == page.chosen then valid = true end end
	if not valid then page.chosen = list[1] end
	page.head.meta:SetText(BarSets.ClassName(BarSets.PlayerClass()))
	-- Test mode: the rule ends short of the strip's top right, the corner its mark takes (the strip is not moved for it)
	page.head.rule:SetPoint("RIGHT", page.head, "RIGHT", page.showAll and -MARK_ROOM or 0, 0)
	LayoutRows(list, others, animate)
	for entry, row in pairs(rows) do row.fill:SetShown(entry == page.chosen) end
	PlaceEdge(animate)
	local set = page.chosen
	local hasSet = set ~= nil
	-- Test mode with no set of this class to show: your bars as they are, in the preview column (no empty state)
	local mine = not hasSet and page.showAll and true or false
	PlaceEmpty(#list == 0 and not mine, #order == 0 and not mine)
	for _, part in ipairs(page.preview) do part:SetShown(hasSet or mine) end
	page.plan = nil
	if hasSet then
		page.plan = BarSets.Plan(set)
		DrawTiles(page.plan, set, pick)
		page.setTitle:SetText(BarSets.SafeName(set.name))
		page.setMeta:SetText((set.keys and "with keybinds \194\183 " or "") .. "saved " .. DateText(set.saved))
	elseif mine then
		-- nothing would change: no legend of changes
		DrawTiles(BarSets.Plan(nil, { empty = "mine" }), nil, false, true)
		page.legend:Hide()
		page.setTitle:SetText("Your bars")
		page.setMeta:SetText("as they are now")
	else
		page.setTitle:SetText("")
		page.setMeta:SetText("")
	end
	-- Buttons
	local fight = InFight()
	local blocked = BarSets.Blocked()
	local undo = BarSets.IsUndo(set)
	for _, button in ipairs({ page.load, page.update, page.rename, page.exportButton, page.delete }) do button:SetShown(hasSet) end
	page.delete:SetShown(hasSet)
	if hasSet then
		ButtonWhy(page.load, blocked and BarSets.REASONS[blocked] or nil)
		ButtonWhy(page.update, fight and BarSets.REASONS.combat or (undo and "The undo set is made by each load." or nil))
		ButtonWhy(page.rename, undo and "The undo set keeps its name." or nil)
		ButtonWhy(page.exportButton, nil)
		ButtonWhy(page.delete, nil)
	end
	local wait = hasSet and fight and BarSets.REASONS.combat or nil
	page.waitText:SetShown(wait ~= nil)
	page.waitText:SetText(wait or "")
	if page.saveButton then Popups.SetUsable(page.saveButton, true) end
end
page.Refresh = function(animate) Refresh(animate) end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local KEY_CHOICES = { { value = "set", label = "With the set" }, { value = "mine", label = "Keep mine" } }

local def = ns.modules[MODULE_ID]
if def then
	def.page = {
		titleButton = { label = "Save bars", onClick = Guard(function(self) page.saveButton = self page.OpenSave(self) end) },
		footer = "Load puts the chosen set on your bars  \194\183  Each load first saves your bars as Before loading",
		-- Spells learned since a load, ready for their slots: Fill in is the click that writes them (then the reload).
		notice = function(db)
			if not (db and db.enabled) then return nil end
			local ready = BarSets.Ready()
			if #ready == 0 then return nil end
			local names = {}
			for i, spell in ipairs(ready) do if i <= 3 then names[#names + 1] = spell.name end end
			if #ready > 3 then names[#names + 1] = ("%d more"):format(#ready - 3) end
			return { title = "Learned since the load: " .. table.concat(names, ", "),
				detail = InFight() and "Fill in waits until combat ends" or "Fill in puts them in their slots; the interface reloads",
				color = "info", action = { label = "Fill in", onClick = function() BarSets.FillIn() end } }
		end,
		search = "bar sets action bars save load layout spells macros keybinds keys export import undo before loading",
		preview = {
			height = STRIP,
			-- Not a picture: the page's own panel (list, tiles, buttons) laid out to the strip's edges as the sections
			-- below are. The fit moved it past the strip's top and left edge (0.98.1: it fills the strip's width and its
			-- tile keys draw at 9 and under, so it could not shrink), and a panel to click must not glide. Test mode's mark
			-- takes the top right, which the rule leaves free then (UI/Panel.lua "Preview fit").
			fit = false,
			Build = function(frame) Build(frame) end,
			OnShow = Guard(function()
				page.events:RegisterEvent("PLAYER_REGEN_DISABLED")
				page.events:RegisterEvent("PLAYER_REGEN_ENABLED")
				page.events:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
				page.events:RegisterEvent("UPDATE_MACROS")
				page.events:RegisterEvent("UPDATE_BINDINGS")
				Refresh(false)
			end),
			OnHide = function()
				if page.events then page.events:UnregisterAllEvents() end
				ns.Confirm.CloseFor("barSets", true) -- its own question only (UI/Confirm.lua)
				Popups.Close(true)
				GameTooltip:Hide()
			end,
		},
		sections = {
			-- Keybinds on a row of its own: paired with Empty slots its "Every character" note had 40 units and read "Ever..."
			-- (screenshot 2026-10-08); alone the note sits in the row's note column at the right end.
			{ title = "Loading", rows = { { "keybinds" }, { "emptySlots", "unlearned" } }, options = {
				{ key = "keybinds", label = "Keybinds", type = "choice", choices = KEY_CHOICES,
					get = function() return BarSets.KeybindMode() end,
					note = function() return BarSets.AccountBindings() and "Every character" or nil end, noteColor = "attention",
					tip = "With the set: a set saved with its keys puts them on your bar buttons. While your keys are account-wide they change on every character, so Keep mine is the default then." },
				{ key = "emptySlots", label = "Empty slots", type = "choice", choices = { { value = "clear", label = "Clear" }, { value = "mine", label = "Keep mine" } },
					tip = "Clear: an empty slot in the set empties yours. Keep mine: it leaves yours as it is." },
				{ key = "unlearned", label = "Unlearned spells", type = "choice", choices = { { value = "later", label = "Fill in later" }, { value = "skip", label = "Skip" } },
					tip = "When you learn a spell the loaded set has, this page offers Fill in to put it in its slot, if the slot is still free; the interface reloads. Needs Bar sets On." },
			} },
		},
	}
end

-- Test mode (menu v3, plan 2026-10-19 Task 9): the preview draws every bar's 12 slots, the empty ones as hollow tiles
-- with their key (page.showAll); with no set to show, your bars as they are. The preview only: nothing is loaded or
-- written, and the action bars are never touched.
page.showAll = false
if def then
	def.test = {
		Start = function()
			page.showAll = true
			if page.frame then Refresh(false) end
		end,
		Stop = function()
			page.showAll = false
			if page.frame then Refresh(false) end
		end,
		Shown = function()
			return (page.showAll and page.frame ~= nil and page.frame:IsVisible() and page.tilesScroll:IsShown()
				and page.usedRows ~= nil and #page.usedRows > 0) and true or false
		end,
	}
end

-- The built strip (the self-test and the harness).
ns.BarSetsPage = page
function page.Rows()
	local out = {}
	for index, entry in ipairs(order) do out[index] = rows[entry] end
	return out
end
function page.Tiles() return tiles, tileRows end
