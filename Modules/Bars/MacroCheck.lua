-- Action bars > Macros > Macro check (wave 8 part A, docs/mockups/wave8.html section 2, wave8-check*.png): a panel docked
-- right of Blizzard's macro window that reads each line of the macro being edited in plain English (Modules/Bars/
-- MacroLint.lua), marks what is wrong ("Unknown", "Level 40", "Not in bags") with a "did you mean", and has an Insert
-- menu for targets, conditions and commands.
--   * Hooks only (rulebook): HookScript on MacroFrame (OnShow, OnHide, OnEvent), its tabs, MacroFrameText and
--     MacroPopupFrame, EventRegistry's UIParentPanelManager callbacks. No hooksecurefunc on MacroFrame.SelectMacro
--     (a method hook broke Blizzard's own calls on build 70291). Nothing of Blizzard's is replaced, nothing of
--     Blizzard's is clicked or run.
--   * It never writes into Blizzard's macro window (review 2026-10-07: text set there from our code runs Blizzard's
--     OnTextChanged tainted, and the taint reaches its save and every action bar). Find highlights the wrong word in
--     Blizzard's edit box (HighlightText changes no text); the corrected macro, and the Insert menu's snippets, go into
--     our own read-only field to copy (Ctrl+C) and paste. Blizzard's Save, Cancel and save-on-hide stay Blizzard's.
--   * Steps aside while the icon picker (MacroPopupFrame, docked to the same edge) is open and while another UI panel
--     takes the place right of the macro window; back when that closes. Opening, switching macros, the Insert menu
--     and stepping aside are instant, as Blizzard's own.
--   * Reads 0.25 s after the last key; spell names are read once per open (and on SPELLS_CHANGED while open).
--   * Folded by default (report 2026-10-11): a small page-arrow button in the macro window's title bar, left of its X,
--     opens it (arrow right) and folds it (arrow left); the panel's X folds it too. Inside the window and in the same
--     place open or folded (report 2026-10-11: the tab outside the window's edge stuck out all the time). Open or folded
--     is remembered (macros.macroCheckOpen, a record: a view state, not a setting).
local _, ns = ...

local Guard = ns.Guard("macro check")
local Lint = ns.MacroLint
local Motion = ns.Motion

local MC = {}
ns.MacroCheck = MC

local W, H = 260, 424
local TEXT_W = 222
local COPY_H = 96 -- the read-only field with the corrected macro (255 letters at the small font)
local IDLE = 0.25
-- A smart macro selected: what is true of it (the /click design, Modules/Bars/SmartMacros.lua).
-- The first line (#showtooltip item:ID) is rewritten at each reload so the icon follows the item (SmartMacros' Logout).
local STATE_TEXT = "This macro clicks SpookieUI's button, which picks the item from your bags. Its icon and tooltip show that item and follow it at your next reload. Other edits are kept until you press Update on the Macros page."
local LIGHT_RED = { 1, 0.45, 0.40 }

local panel, view, provider, measure, toggle
local hooked = false
local stepped = { picker = false, panel = false }
local ctx -- what MacroLint reads against; built when the window opens
local result -- the last reading
local timer
local shownKeys = {} -- element keys on screen, so only new rows fade in

local Plain = ns.Plain

local Call = ns.Call

local function Settings() return ns.GetDB and ns.GetDB("macros") end
local function Wanted()
	local s = Settings()
	return s and s.macroCheck and true or false -- 0.89.4: its own switch (the Macros page's is gone)
end
MC.Wanted = Wanted -- docs/harness/masters1.lua
-- Unfolded by the player (default folded).
local function IsOpen()
	local s = Settings()
	return s and s.macroCheckOpen == true or false
end
MC.IsOpen = IsOpen

local Hex = ns.Hex
local function Color(global, fallback)
	local c = _G[global]
	if type(c) == "table" and c.r then return { c.r, c.g, c.b } end
	return fallback
end

--------------------------------------------------------------------------------
-- What the game knows (once per open)
--------------------------------------------------------------------------------

local function AddCommand(set, text)
	text = Plain(text, "string")
	if text and text:sub(1, 1) == "/" then set[text:lower()] = true end
end

function MC.Commands()
	local set = {}
	for _, c in ipairs(Lint.FALLBACK_COMMANDS) do set[c] = true end
	for _, list in ipairs({ _G.SlashCmdList, _G.SecureCmdList }) do
		if type(list) == "table" then
			for name in pairs(list) do
				if type(name) == "string" then
					for i = 1, 12 do
						local value = _G["SLASH_" .. name .. i]
						if value == nil then break end
						AddCommand(set, value)
					end
				end
			end
		end
	end
	local hash = _G.hash_SlashCmdList
	if type(hash) == "table" then for key in pairs(hash) do AddCommand(set, key) end end
	local emotes = Plain(_G.MAXEMOTEINDEX, "number") or 0
	for i = 1, math.min(emotes, 1000) do
		for j = 1, 4 do
			local value = _G["EMOTE" .. i .. "_CMD" .. j]
			if value == nil then break end
			AddCommand(set, value)
		end
	end
	return set
end

local function BookNames(names)
	local book = C_SpellBook
	if not book then return end
	local banks = { Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0 }
	local lines = Plain(Call(book.GetNumSpellBookSkillLines), "number") or 0
	for line = 1, lines do
		local info = Call(book.GetSpellBookSkillLineInfo, line)
		local offset = info and Plain(info.itemIndexOffset, "number")
		local count = info and Plain(info.numSpellBookItems, "number")
		if offset and count then
			for slot = offset + 1, offset + count do
				local item = Call(book.GetSpellBookItemInfo, slot, banks[1])
				local name = item and Plain(item.name, "string")
				if name then names[name:lower()] = name end
			end
		end
	end
	-- The pet's spells (/cast Growl, /cast Dash).
	local petBank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
	local petCount = petBank and Plain(Call(book.HasPetSpells), "number")
	for slot = 1, petCount or 0 do
		local item = Call(book.GetSpellBookItemInfo, slot, petBank)
		local name = item and Plain(item.name, "string")
		if name then names[name:lower()] = name end
	end
end

local function ItemName(id) return Plain(Call(C_Item.GetItemNameByID, id), "string") end

function MC.BuildContext()
	local spells, items, later = {}, {}, {}
	BookNames(spells)
	local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
	for bag = 0, last do
		local slots = Plain(Call(C_Container.GetContainerNumSlots, bag), "number") or 0
		for slot = 1, slots do
			local info = Call(C_Container.GetContainerItemInfo, bag, slot)
			local id = type(info) == "table" and Plain(info.itemID, "number")
			local name = id and ItemName(id)
			if name then items[name:lower()] = name end
		end
	end
	for slot = 1, 19 do
		local id = Plain(Call(GetInventoryItemID, "player", slot), "number")
		local name = id and ItemName(id)
		if name then items[name:lower()] = name end
	end
	-- Your class's spells not learned yet, with the level a trainer teaches them (What's Training's data).
	local byLevel = ns.WT and ns.WT.SpellsByLevel
	if type(byLevel) == "table" then
		for level, list in pairs(byLevel) do
			if type(level) == "number" and type(list) == "table" then
				for _, spell in ipairs(list) do
					local name = type(spell) == "table" and Plain(Call(C_Spell and C_Spell.GetSpellName, spell.id), "string")
					if name and not spells[name:lower()] then
						local entry = later[name:lower()]
						if not entry or level < entry.level then later[name:lower()] = { name = name, level = level } end
					end
				end
			end
		end
	end
	return {
		commands = MC.Commands(), spells = spells, items = items, later = later, itemName = ItemName,
		spellName = function(name) return Call(C_Spell and C_Spell.GetSpellInfo, name) ~= nil end,
		itemKnown = function(name) return Call(C_Item and C_Item.GetItemInfo, name) ~= nil end,
	}
end

--------------------------------------------------------------------------------
-- The reading as rows
--------------------------------------------------------------------------------

-- One element per macro line, or one per problem of a line; a smart macro's state block first.
function MC.Elements(reading, text)
	local out = {}
	local SM = ns.SmartMacros
	local kind = SM and SM.MarkOf(text)
	if kind and SM.Active(kind) then
		out[#out + 1] = { state = true, kind = kind, key = "state:" .. kind }
	end
	for _, row in ipairs(reading.lines) do
		local shown = false
		for index, problem in ipairs(row.problems) do
			out[#out + 1] = { n = row.n, row = row, problem = problem, key = ("%d:%s:%s:%d"):format(row.n, problem.kind, problem.word, index) }
			shown = true
		end
		if not shown then
			out[#out + 1] = { n = row.n, row = row, key = ("%d:%s"):format(row.n, row.reading), mark = row.reading:find("^SpookieUI's mark") ~= nil }
		end
	end
	return out
end

local function ChipFor(problem)
	if problem.kind == "unknown" then return "Unknown", LIGHT_RED end
	if problem.kind == "level" then return "Level " .. tostring(problem.level), Color("ORANGE_FONT_COLOR", { 1, 0.5, 0.25 }) end
	return "Not in bags", Color("YELLOW_FONT_COLOR", { 1, 1, 0 })
end

-- The text of a problem row: "/csat - did you mean /cast?" with the word light red and the fix green.
function MC.ProblemText(problem)
	local word = Hex(LIGHT_RED) .. problem.word .. "|r"
	if problem.kind == "unknown" then
		if problem.fix then return word .. " - did you mean " .. Hex(Color("GREEN_FONT_COLOR", { 0.1, 1, 0.1 })) .. problem.fix .. "|r?" end
		return word .. " - not a word the game knows"
	elseif problem.kind == "level" then
		return problem.word .. ": not learned yet"
	end
	return (problem.label or problem.word) .. ": not in your bags"
end

local CHIP_PAD = 4
local function ChipWidth(text)
	if not measure then return 40 end
	measure.chip:SetText(text)
	return math.ceil((Plain(measure.chip:GetStringWidth(), "number") or 30)) + CHIP_PAD * 2
end

-- Height of an element at TEXT_W: the wrapped text plus padding.
local function Height(element)
	if element.state then
		-- the tag, the note (wrapped), the button
		if not measure then return 120 end
		measure.text:SetWidth(TEXT_W + 10)
		measure.text:SetText(STATE_TEXT)
		return 24 + math.ceil(Plain(measure.text:GetStringHeight(), "number") or 42) + 6 + 22 + 8
	end
	if not measure then return 24 end
	local width = TEXT_W
	if element.problem then
		width = width - ChipWidth((ChipFor(element.problem))) - 4
		if element.problem.fix then width = width - 48 end
		measure.text:SetText(MC.ProblemText(element.problem))
	else
		measure.text:SetText(element.row.reading)
	end
	measure.text:SetWidth(width)
	local h = Plain(measure.text:GetStringHeight(), "number") or 14
	return math.max(22, math.ceil(h) + 10)
end

--------------------------------------------------------------------------------
-- Showing fixes (never written into Blizzard's edit box)
--------------------------------------------------------------------------------
-- Review 2026-10-07: text set into MacroFrameText from our code runs Blizzard's OnTextChanged tainted
-- (MacroFrame.textChanged), which spreads to its save, the tab switch and on to PickupMacro - every bar's
-- showAllButtons tainted. So nothing of ours ever writes there: a problem's word is highlighted in Blizzard's box
-- (HighlightText changes no text), and the corrected macro or a snippet goes into OUR read-only field to copy.

local function EditBox() return _G.MacroFrameText end

-- The word (or the line) marked in Blizzard's edit box: the player types the correction over it.
local function Highlight(from, to)
	local box = EditBox()
	if type(box) ~= "table" or not from then return end
	box:SetFocus()
	box:HighlightText(from - 1, to)
end

-- Our field: what to copy, selected (Ctrl+C), with what it is above it.
local function ShowCopy(label, text, focus)
	if not panel then return false end
	panel.copyLabel:SetText(label)
	panel.copy.value = text
	panel.copy:SetText(text)
	panel.copyHolder:Show()
	if focus then
		panel.copy:SetFocus()
		panel.copy:HighlightText()
	end
	return true
end
MC.ShowCopy = ShowCopy

-- A problem's Find: its word highlighted in the macro, the whole corrected macro in our field.
function MC.Fix(problem)
	if not (problem and result) then return false end
	Highlight(problem.from, problem.to)
	local corrected = Lint.ApplyAll(result.text, result.fixes)
	return ShowCopy("Corrected macro: press Corrected to select it, then Ctrl+C", corrected)
end

-- The Insert menu: the snippet in our field to copy; nothing is inserted.
function MC.Insert(text)
	return ShowCopy("Copy and paste where you want it (Ctrl+C)", (text:gsub("\n$", "")), true)
end

--------------------------------------------------------------------------------
-- The panel
--------------------------------------------------------------------------------

local function HighlightElement(element)
	if not element then return end
	if element.problem then Highlight(element.problem.from, element.problem.to)
	elseif element.row then Highlight(element.row.from, element.row.to) end
end

local function InitRow(row, element)
	if not row.num then
		row.num = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.num:SetPoint("TOPLEFT", 6, -6)
		row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.text:SetJustifyH("LEFT")
		row.text:SetJustifyV("TOP")
		row.text:SetWordWrap(true)
		row.chip = CreateFrame("Frame", nil, row)
		row.chip:SetHeight(14)
		row.chip.bg = row.chip:CreateTexture(nil, "BACKGROUND")
		row.chip.bg:SetAllPoints()
		row.chip.text = row.chip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.chip.text:SetPoint("CENTER")
		row.fix = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		row.fix:SetSize(40, 22)
		row.fix:SetPoint("TOPRIGHT", -4, -3)
		row.fix:SetText("Find")
		row.fix:SetScript("OnClick", Guard(function(self) MC.Fix(self.problem) end))
		row.fix:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("Marks the word in your macro and shows the corrected macro below to copy.", 1, 1, 1, true)
			GameTooltip:Show()
		end)
		row.fix:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row.state = CreateFrame("Frame", nil, row)
		row.state:SetAllPoints()
		row.state.tag = row.state:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.state.tag:SetPoint("TOPLEFT", 6, -6)
		row.state.tag:SetText("Kept by SpookieUI")
		row.state.edge = {}
		for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
			local t = row.state:CreateTexture(nil, "ARTWORK")
			t:SetColorTexture(1, 1, 1, 0.28)
			if side == "TOP" or side == "BOTTOM" then
				t:SetPoint(side .. "LEFT", row.state.tag, side .. "LEFT", -3, side == "TOP" and 2 or -2)
				t:SetPoint(side .. "RIGHT", row.state.tag, side .. "RIGHT", 3, side == "TOP" and 2 or -2)
				t:SetHeight(1)
			else
				t:SetPoint("TOP" .. side, row.state.tag, "TOP" .. side, side == "LEFT" and -3 or 3, 2)
				t:SetPoint("BOTTOM" .. side, row.state.tag, "BOTTOM" .. side, side == "LEFT" and -3 or 3, -2)
				t:SetWidth(1)
			end
			row.state.edge[i] = t
		end
		row.state.text = row.state:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		row.state.text:SetPoint("TOPLEFT", 6, -24)
		row.state.text:SetWidth(TEXT_W + 10)
		row.state.text:SetJustifyH("LEFT")
		row.state.text:SetWordWrap(true)
		row.state.text:SetText(STATE_TEXT)
		row.state.stop = CreateFrame("Button", nil, row.state, "UIPanelButtonTemplate")
		row.state.stop:SetSize(120, 22)
		row.state.stop:SetPoint("TOPLEFT", row.state.text, "BOTTOMLEFT", 0, -6)
		row.state.stop:SetText("Stop updating")
		row.state.stop:SetScript("OnClick", Guard(function(self)
			if ns.SmartMacros and self.kind then ns.SmartMacros.StopUpdating(self.kind) end
			MC.ReadNow()
		end))
		row:SetScript("OnClick", Guard(function(self) HighlightElement(self.element) end))
		row:RegisterForClicks("LeftButtonUp")
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.05)
	end
	row.element = element
	local isState = element.state == true
	row.state:SetShown(isState)
	row.num:SetShown(not isState)
	row.text:SetShown(not isState)
	if isState then
		row.chip:Hide()
		row.fix:Hide()
		row.state.stop.kind = element.kind
		return
	end
	row.num:SetText(tostring(element.n))
	row.text:ClearAllPoints()
	local problem = element.problem
	local width = TEXT_W
	if problem then
		local label, color = ChipFor(problem)
		row.chip.text:SetText(label)
		row.chip.text:SetTextColor(color[1], color[2], color[3])
		row.chip.bg:SetColorTexture(color[1], color[2], color[3], 0.16)
		local chipW = ChipWidth(label)
		row.chip:SetWidth(chipW)
		row.chip:ClearAllPoints()
		row.chip:SetPoint("TOPLEFT", 22, -5)
		row.chip:Show()
		row.text:SetPoint("TOPLEFT", 22 + chipW + 4, -5)
		width = width - chipW - 4
		row.text:SetText(MC.ProblemText(problem))
		row.fix:SetShown(problem.fix ~= nil)
		if problem.fix then
			width = width - 48
			row.fix.problem = problem
		end
		row.text:SetTextColor(1, 1, 1)
	else
		row.chip:Hide()
		row.fix:Hide()
		row.text:SetPoint("TOPLEFT", 22, -5)
		row.text:SetText(element.row.reading)
		-- Our own mark reads in grey: it is not an action.
		if element.mark then row.text:SetTextColor(0.5, 0.5, 0.5) else row.text:SetTextColor(1, 1, 1) end
	end
	row.text:SetWidth(width)
	-- A row that was not on screen before this reading fades in (120 ms after 60); the rest stay as they are.
	if element.isNew and Motion and not Motion.reduced then
		row:SetAlpha(0)
		Motion.Run(row, "arrive", 0.12, 0.06, function(p) row:SetAlpha(p) end)
	else
		Motion.Stop(row, "arrive")
		row:SetAlpha(1)
	end
end

local function Footer()
	if not panel then return end
	local problems, later = result and result.problems or 0, result and result.later or 0
	local text
	if problems > 0 then
		text = Hex(LIGHT_RED) .. problems .. (problems == 1 and " problem" or " problems") .. "|r"
		if later > 0 then text = text .. "  " .. Hex(Color("ORANGE_FONT_COLOR", { 1, 0.5, 0.25 })) .. later .. " not learned yet|r" end
	elseif later > 0 then
		text = Hex(Color("ORANGE_FONT_COLOR", { 1, 0.5, 0.25 })) .. later .. " not learned yet|r"
	elseif result and #result.lines > 0 then
		text = Hex(Color("GREEN_FONT_COLOR", { 0.1, 1, 0.1 })) .. "No problems|r"
	else
		text = ""
	end
	panel.summary:SetText(text)
	panel.copyButton:SetEnabled(result ~= nil and #result.fixes >= 1)
	local count = result and #result.lines or 0
	panel.lines:SetText(count > 0 and (count == 1 and "1 line" or (count .. " lines")) or "")
	panel.empty:SetShown(count == 0)
end

-- Reads the edit box now and redraws the list (text: read this instead - the self-test; nothing is written anywhere).
function MC.ReadNow(override)
	if timer then timer:Cancel() timer = nil end
	if not (panel and panel:IsShown()) then return end
	local box = EditBox()
	local text = type(override) == "string" and override or (type(box) == "table" and Plain(box:GetText(), "string")) or ""
	ctx = ctx or MC.BuildContext()
	result = Lint.Read(text, ctx)
	local elements = MC.Elements(result, text)
	local keys = {}
	local first = next(shownKeys) == nil
	for _, element in ipairs(elements) do
		element.height = Height(element)
		element.isNew = not first and not shownKeys[element.key]
		keys[element.key] = true
	end
	shownKeys = keys
	MC.elements = elements
	if provider then
		provider:Flush()
		provider:InsertTable(elements)
	end
	Footer()
end

local function Schedule()
	if timer then timer:Cancel() end
	timer = C_Timer.NewTimer(IDLE, Guard(function() timer = nil MC.ReadNow() end))
end
MC.Schedule = Schedule

-- Another UI panel on the place right of the macro window (the icon picker has its own hook).
local function Occupied()
	local frame = _G.MacroFrame
	if not (frame and frame:IsShown() and GetUIPanel) then return false end
	local left, top = Plain(Call(frame.GetRight, frame), "number"), Plain(Call(frame.GetTop, frame), "number")
	if not (left and top) then return false end
	local right, bottom = left + W, top - H
	for _, key in ipairs({ "left", "center", "right", "doublewide", "fullscreen" }) do
		local other = Call(GetUIPanel, key)
		if type(other) == "table" and other ~= frame and other:IsShown() then
			local l, r = Plain(other:GetLeft(), "number"), Plain(other:GetRight(), "number")
			local t, b = Plain(other:GetTop(), "number"), Plain(other:GetBottom(), "number")
			if l and r and t and b and math.min(r, right) - math.max(l, left) > 10 and math.min(t, top) - math.max(b, bottom) > 10 then
				return true
			end
		end
	end
	return false
end
MC.Occupied = Occupied -- the self-test's guided pass: the panel stands aside while another window is there

-- The fold button: in the macro window's title bar, left of its X (the window's own corner when it has no X), the same
-- place open or folded - arrow right: open, arrow left: fold. Away when the place right of the window is taken (icon
-- picker, another panel) or Macro check is off.
local TOGGLE_LEVEL = 510 -- Blizzard's close button's (UIPanelCloseButtonNoScripts), over the border's 500
MC.TOGGLE_LEVEL = TOGGLE_LEVEL
local function PlaceToggle(room, open)
	if not toggle then return end
	if not room then toggle:Hide() return end
	local dir = open and "PrevPage" or "NextPage"
	toggle:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. dir .. "-Up")
	toggle:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-" .. dir .. "-Down")
	toggle:ClearAllPoints()
	local frame = _G.MacroFrame
	local close = frame and frame.CloseButton
	if type(close) ~= "table" then close = _G.MacroFrameCloseButton end
	if type(close) == "table" and close.GetObjectType then
		toggle:SetPoint("RIGHT", close, "LEFT", 2, 0)
	else
		toggle:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -24, 1)
	end
	-- 0.99.624 (report 20261224-040024, Macro check on and folded: "..." - no
	-- arrow in the title bar, and Blizzard's own "Create Macros" text there, shown in the frame record, was not on the
	-- screenshot either): the window's border with its title bar is a frame of its own at level 500 (NineSlicePanelTemplate,
	-- SharedUIPanelTemplates.xml), the X at 510 - the arrow stood at the panel's level + 20, under the bar. It takes the
	-- X's level (510 without one).
	local level = type(close) == "table" and close.GetFrameLevel and Plain(Call(close.GetFrameLevel, close), "number") or TOGGLE_LEVEL
	if toggle:GetFrameLevel() ~= level then toggle:SetFrameLevel(level) end
	toggle.open = open
	toggle:Show()
end

-- Shown when it is wanted, unfolded, the macro window is open and nothing has the place.
function MC.Update()
	if not panel then return end
	local frame = _G.MacroFrame
	local popup = _G.MacroPopupFrame
	stepped.picker = type(popup) == "table" and popup:IsShown() and true or false
	stepped.panel = Occupied()
	local room = Wanted() and type(frame) == "table" and frame:IsShown() and not stepped.picker and not stepped.panel
	local show = room and IsOpen()
	if show and not panel:IsShown() then
		panel:Show()
		if ns.Style and ns.Style.SinkBorder then ns.Style.SinkBorder(panel) end
		MC.ReadNow()
	elseif not show and panel:IsShown() then
		panel:Hide()
	end
	PlaceToggle(room, show)
end

-- Open or fold, remembered (a record: written straight into the module's table, no profile fork).
function MC.SetOpen(open)
	local s = Settings()
	if s then s.macroCheckOpen = open and true or false end
	if not open and panel then panel.copyHolder:Hide() end
	MC.Update()
end

local function InsertMenu(_, root)
	local function Add(menu, entries)
		for _, e in ipairs(entries) do
			local label = e[2] and (e[1] .. "  |cff808080" .. e[2] .. "|r") or e[1]
			menu:CreateButton(label, function() MC.Insert(e[3] or e[1]) end)
		end
	end
	local target = root:CreateButton("Target")
	Add(target, { { "@mouseover", "under the pointer" }, { "@focus", "your focus" }, { "@player", "yourself" },
		{ "@targettarget", "target's target" }, { "@pet", "your pet" } })
	local condition = root:CreateButton("Condition")
	Add(condition, { { "harm", "an enemy" }, { "help", "a friend" }, { "nodead", "alive" }, { "combat", "in combat" },
		{ "nocombat", "out of combat" }, { "mod:shift", "Shift held" }, { "mod:ctrl", "Ctrl held" }, { "mod:alt", "Alt held" },
		{ "stealth", "in stealth" }, { "exists", "there is one" } })
	local command = root:CreateButton("Command")
	Add(command, { { "/cast", "a spell", "/cast " }, { "/use", "an item", "/use " }, { "/castsequence reset=", "spells in turn", "/castsequence reset=" },
		{ "/stopcasting", "stop the cast", "/stopcasting\n" }, { "/startattack", "melee", "/startattack\n" },
		{ "/petattack", "pet attacks", "/petattack\n" }, { "/cleartarget", "no target", "/cleartarget\n" },
		{ "/targetenemy", "nearest enemy", "/targetenemy\n" } })
end

local function Build()
	if panel or not _G.MacroFrame then return panel end
	local ok, f = pcall(CreateFrame, "Frame", "SpookieUIMacroCheck", _G.MacroFrame, "ButtonFrameTemplate")
	if not ok or type(f) ~= "table" then return nil end
	panel = f
	if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, f) end
	if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
	f:SetSize(W, H)
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", _G.MacroFrame, "TOPRIGHT", 0, 0)
	f:SetToplevel(true)
	f:EnableMouse(true)
	f:Hide()
	if f.SetTitle then pcall(f.SetTitle, f, "Macro check") end
	-- The X folds it, as the tab does (it is Blizzard's template; ours decides).
	f.onCloseCallback = function()
		Guard(MC.SetOpen)(false)
		return false
	end
	f.lines = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.lines:SetPoint("TOPLEFT", 12, -38)
	-- Our dropdown button and menu (UI/ContextMenu.lua): Blizzard's DropdownButton opens its menu system, which crashes
	-- the client from addon code (build 70338).
	local dropdown = ns.MenuButton(f, { width = 110, height = 22, text = "Insert", generator = InsertMenu })
	dropdown:SetPoint("TOPRIGHT", -12, -33)
	f.insert = dropdown
	if f.Inset then
		f.Inset:ClearAllPoints()
		f.Inset:SetPoint("TOPLEFT", 4, -60)
		f.Inset:SetPoint("BOTTOMRIGHT", -6, 26)
	end
	local holder = f.Inset or f
	local box = CreateFrame("Frame", nil, holder, "WowScrollBoxList")
	box:SetPoint("TOPLEFT", 2, -4)
	box:SetPoint("BOTTOMRIGHT", -16, 4)
	local bar = CreateFrame("EventFrame", nil, holder, "MinimalScrollBar")
	bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 4, 0)
	bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 4, 0)
	view = CreateScrollBoxListLinearView()
	if view.SetElementExtentCalculator then
		view:SetElementExtentCalculator(function(_, element) return element.height or 24 end)
	end
	view:SetElementInitializer("Button", Guard(InitRow))
	ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
	provider = CreateDataProvider()
	box:SetDataProvider(provider)
	f.box = box
	f.empty = holder:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	f.empty:SetPoint("TOPLEFT", 10, -10)
	f.empty:SetWidth(TEXT_W)
	f.empty:SetJustifyH("LEFT")
	f.empty:SetText("Type a macro on the left; each line is read here.")
	f.summary = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.summary:SetPoint("BOTTOMLEFT", 12, 8)
	-- The corrected macro to copy (replaces Fix all): our own field, never Blizzard's edit box.
	f.copyButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.copyButton:SetSize(80, 22)
	f.copyButton:SetPoint("BOTTOMRIGHT", -5, 4)
	f.copyButton:SetText("Corrected")
	f.copyButton:SetScript("OnClick", Guard(function()
		if result and #result.fixes > 0 then MC.ShowCopy("Corrected macro - copy it over yours (Ctrl+C)", Lint.ApplyAll(result.text, result.fixes), true) end
	end))
	-- The read-only field: what to copy, above the footer; the list makes room while it shows.
	local copyHolder = ns.Style.SolidPlate(CreateFrame("Frame", nil, f, "TooltipBackdropTemplate"))
	copyHolder:SetPoint("BOTTOMLEFT", 6, 28)
	copyHolder:SetPoint("BOTTOMRIGHT", -6, 28)
	copyHolder:SetHeight(COPY_H)
	copyHolder:Hide()
	f.copyHolder = copyHolder
	f.copyLabel = copyHolder:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.copyLabel:SetPoint("TOPLEFT", 8, -6)
	f.copyLabel:SetPoint("RIGHT", -24, 0)
	f.copyLabel:SetJustifyH("LEFT")
	f.copyLabel:SetWordWrap(false)
	local close = CreateFrame("Button", nil, copyHolder, "UIPanelCloseButtonNoScripts")
	close:SetSize(20, 20)
	close:SetPoint("TOPRIGHT", -2, -2)
	close:SetScript("OnClick", Guard(function() copyHolder:Hide() end))
	local copy = CreateFrame("EditBox", nil, copyHolder)
	copy:SetMultiLine(true)
	copy:SetAutoFocus(false)
	copy:SetFontObject(GameFontHighlightSmall)
	copy:SetPoint("TOPLEFT", 8, -22)
	copy:SetPoint("BOTTOMRIGHT", -8, 6)
	-- Read-only: a key the player types puts the text back, selected.
	copy:SetScript("OnTextChanged", function(self, userInput)
		if userInput then self:SetText(self.value or "") self:HighlightText() end
	end)
	copy:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	copy:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	f.copy = copy
	copyHolder:SetScript("OnShow", function()
		if f.Inset then f.Inset:SetPoint("BOTTOMRIGHT", -6, 26 + COPY_H + 4) end
	end)
	copyHolder:SetScript("OnHide", function()
		if f.Inset then f.Inset:SetPoint("BOTTOMRIGHT", -6, 26) end
	end)
	-- Measuring strings (hidden): row heights before the rows exist.
	measure = { text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"), chip = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") }
	measure.text:SetWordWrap(true)
	measure.text:Hide()
	measure.chip:Hide()
	f:SetScript("OnEvent", Guard(function(_, event)
		if event == "SPELLS_CHANGED" or event == "BAG_UPDATE_DELAYED" then ctx = nil Schedule()
		elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then MC.ReadNow() end
	end))
	f:SetScript("OnShow", function(self)
		for _, event in ipairs({ "SPELLS_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do self:RegisterEvent(event) end
	end)
	f:SetScript("OnHide", function(self)
		self:UnregisterAllEvents()
		if timer then timer:Cancel() timer = nil end
	end)
	-- The fold button (Blizzard's page arrows, as the spellbook's, at the title bar's height): ours, a child of the macro
	-- window like the panel, in its title bar. Placed and shown by MC.Update.
	local tab = CreateFrame("Button", nil, _G.MacroFrame)
	tab:SetSize(22, 22)
	tab:SetFrameStrata(f:GetFrameStrata())
	tab:SetFrameLevel(f:GetFrameLevel() + 20)
	tab:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	tab:SetScript("OnClick", Guard(function(self) MC.SetOpen(not self.open) end))
	tab:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Macro check", 1, 1, 1)
		GameTooltip:AddLine(self.open and "Click to fold it away." or "Reads your macro line by line.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	tab:SetScript("OnLeave", function() GameTooltip:Hide() end)
	tab:Hide()
	toggle = tab
	f.toggle = tab
	return panel
end

local function Hook()
	if hooked or not _G.MacroFrame then return end
	hooked = true
	Build()
	local frame = _G.MacroFrame
	frame:HookScript("OnShow", Guard(function()
		ctx = nil
		wipe(shownKeys)
		MC.Update()
	end))
	frame:HookScript("OnHide", Guard(function() if panel then panel:Hide() end end))
	-- Another macro selected: read at once, no rows fade in. Not a hooksecurefunc on MacroFrame:SelectMacro (rulebook
	-- "hooksecurefunc on a Blizzard manager frame broke its own event handler", build 70291). SelectMacro is the only
	-- code that sets MacroFrameText's text (Blizzard_MacroUI.lua:304), so OnTextChanged without userInput is a selection:
	-- a macro clicked, opening and the tabs (SetAccountMacros / SetCharacterMacros), New, Delete and Save. A selection
	-- with no text set (an empty slot, the same body) is followed by MacroFrame's OnEvent (UPDATE_MACROS ->
	-- SelectMacro, after New / Delete / Save) and its tabs' OnClick (ChangeTab).
	local function Selected()
		wipe(shownKeys)
		if panel then panel.copyHolder:Hide() end
		if panel and panel:IsShown() then MC.ReadNow() end
	end
	frame:HookScript("OnEvent", Guard(function(_, event) if event == "UPDATE_MACROS" then Selected() end end))
	for i = 1, 2 do
		local tab = _G["MacroFrameTab" .. i]
		if type(tab) == "table" and type(tab.HookScript) == "function" then tab:HookScript("OnClick", Guard(Selected)) end
	end
	if _G.MacroFrameText then
		_G.MacroFrameText:HookScript("OnTextChanged", Guard(function(_, userInput)
			if not userInput then Selected()
			elseif panel and panel:IsShown() then Schedule() end
		end))
	end
	local popup = _G.MacroPopupFrame
	if popup then
		popup:HookScript("OnShow", Guard(MC.Update))
		-- (and again a frame later and a moment later: Blizzard's own OnHide resizes the macro window's panel as it runs -
		-- the self-test of 2026-12-18: Macro check did not come back after the icon picker closed)
		popup:HookScript("OnHide", Guard(function()
			MC.Update()
			C_Timer.After(0, Guard(MC.Update))
			C_Timer.After(0.2, Guard(MC.Update))
		end))
	end
	if EventRegistry and EventRegistry.RegisterCallback then
		local function Later() C_Timer.After(0, Guard(MC.Update)) end
		EventRegistry:RegisterCallback("UIParentPanelManager.ShowUIPanel", Later, MC)
		EventRegistry:RegisterCallback("UIParentPanelManager.HideUIPanel", Later, MC)
	end
	MC.Update()
end
MC.Hook = Hook

-- The macros module's Refresh tells us when Macro check is switched on or off.
function MC.Refresh()
	if not Wanted() then
		if panel then panel:Hide() end
		PlaceToggle(false)
		return
	end
	if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_MacroUI") then Hook() end
	MC.Update()
end

-- For the self-test and the harness.
function MC.Panel() return panel end
function MC.Toggle() return toggle end
function MC.Result() return result end
function MC.SetContext(c) ctx = c end

if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_MacroUI", Guard(Hook))
end
