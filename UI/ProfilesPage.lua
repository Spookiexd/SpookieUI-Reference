-- SpookieUI > Profiles (docs/mockups/wave7.html "1. Profiles", wave7-profiles.png, wave7-states.png): which profile
-- this character uses and new characters get, this profile's Defaults (the setup choice), and every profile in a list
-- with Use, Rename, Export and Delete under it, New and Import in the title row. The data and every rule are in
-- Profiles.lua; the popups in UI/ProfilePopups.lua. Not a module: no Reset, no On switch.
--
-- List: header 22 (11 muted), rows 30 with hairlines; Name at 12 (+ "In use" chip 38 x 14 on info at 0.14), Characters
-- at 200 in class colours (at most 250 wide, then "...", every name in the tooltip), Changed at 470 (muted). The chosen
-- row: field fill + 2-unit cyan edge, which slides from row to row (140 ms); under the pointer panelHi. Double-click =
-- Use. Rename: the name becomes a field in place (cyan edge; Enter keeps, Esc reverts, a taken name gets " 2"; the
-- name and the field cross-fade 120 ms). Delete: the window's confirm popup asks (UI/Confirm.lua: the window dimmed,
-- "Delete <name>?", what goes, Delete / Keep); never the profile in use, never the last one; its characters move to the new characters' profile. An added row fades in where it lands
-- (200 ms) while the rows and buttons below move down (280 ms); a deleted one fades out (140 ms) and the rows below
-- close up (280 ms); the edge stays on the row that takes its place.
-- In combat: the Profile select and Use are faint ("after combat"); a switch asked for then waits for the fight's end.
-- A switch lands at once (no motion); options that only apply after a reload are named in a band.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Profiles, Popups, Original = ns.Profiles, ns.ProfilePopups, ns.Original
local Guard = ns.Guard("profiles page")

-- Original UI's row (docs/specs/2026-10-07-installer-and-original-ui.md 4, installer-profiles.png): pinned first with a
-- Locked tag while it exists; it is not a profile (Original.lua), so its key is no name a profile can have (a control
-- character, which CleanName strips). Chosen: Restore (the default button), Export, Delete; no Use, no Rename.
local ORIGINAL = "\1original"
local function IsOriginal(name) return name == ORIGINAL end
-- The three starting points (0.99.25, the user 2026-10-23: "..."): fixed rows first in the list, never a profile - nothing in them changes. Use opens the
-- setup on that choice; what a character changes afterwards lands in its own profile. Keys no profile name can have.
local BASES = {
	{ key = "\1base:off", choice = "off", label = "Off", line = "Your own UI from before SpookieUI" },
	{ key = "\1base:qol", choice = "qol", label = "Quality of life", line = "Your own UI with Quality of life on" },
	{ key = "\1base:spookie", choice = "spookie", label = "Spookie's setup", line = "Everything as Spookie has it" },
}
local BASE = {}
for _, base in ipairs(BASES) do BASE[base.key] = base end
local function IsBase(name) return BASE[name] ~= nil end
local function Valid(name) return Profiles.Exists(name) or IsBase(name) or (IsOriginal(name) and Original ~= nil and Original.Exists()) end

local MODULE_ID = "profiles"
local ROW, HEAD, LIST_HEAD, GUTTER = 30, 32, 22, 16
local COL_CHARS, COL_CHANGED, CHARS_MAX = 200, 470, 250
local FOOTER = 26

local page = {} -- the built page's parts
page.BASES = BASES -- docs/harness
local Refresh

--------------------------------------------------------------------------------
-- Small parts
--------------------------------------------------------------------------------

local function Width() return ns.Panel.CONTENT end
local function Half() return (Width() - GUTTER) / 2 end

-- A section head as the panel draws it: a 14 calm-blue title, an optional muted meta after it, the faint rule.
local function Head(parent, title, x, y, width)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetPoint("TOPLEFT", x, -y)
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
	function holder:SetMeta(text)
		self.meta:SetText(text or "")
		self.rule:ClearAllPoints()
		self.rule:SetPoint("LEFT", (text and text ~= "") and self.meta or self.title, "RIGHT", 10, 0)
		self.rule:SetPoint("RIGHT", self, "RIGHT", 0, 0)
	end
	holder:SetMeta(nil)
	return holder
end

-- One option row (label at 12, control at controlX, a note at the right end), with a hairline above all but the first.
local function OptionRow(parent, label, y, width, controlX, first, tip)
	local row = CreateFrame("Frame", nil, parent)
	row:SetPoint("TOPLEFT", 0, -y)
	row:SetSize(width, ROW)
	if not first then
		local hair = Style.Solid(row, "BORDER", "hair")
		hair:SetPoint("TOPLEFT", 12, 0)
		hair:SetPoint("TOPRIGHT", 0, 0)
		hair:SetHeight(1)
	end
	row.label = Style.Text(row, 12, "text")
	row.label:SetPoint("LEFT", 12, 0)
	row.label:SetText(label)
	row.note = Style.Text(row, 11, "muted")
	row.note:SetPoint("RIGHT", -4, 0)
	row.controlX = controlX
	if tip then
		row:EnableMouse(true)
		row:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(label, 1, 1, 1)
			GameTooltip:AddLine(tip, 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	return row
end

local function ClassHex(class)
	return ns.Hex(ns.ClassColor(class, Style.Color("text"))):sub(5) -- "rrggbb"
end

-- The characters on a profile in their class colours, joined by ", "; plain for the tooltip.
local function CharactersText(name)
	local keys = Profiles.CharactersOf(name)
	local colored, plain = {}, {}
	for index, key in ipairs(keys) do
		local label = Profiles.CharacterLabel(key)
		plain[index] = label
		colored[index] = "|cff" .. ClassHex(Profiles.ClassOf(key)) .. label .. "|r"
	end
	return table.concat(colored, ", "), plain
end

local function InFight() return InCombatLockdown() end

--------------------------------------------------------------------------------
-- The list
--------------------------------------------------------------------------------

local rows = {}      -- name -> row frame
local pool = {}
local order = {}     -- names in list order

local function RowY(index) return (index - 1) * ROW end

local function ChosenRow() return page.chosen and rows[page.chosen] end

-- The chosen row's edge glides to it (140 ms); without a chosen row it hides.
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

local function Choose(name, animate)
	if not Valid(name) then return end
	page.chosen = name
	for rowName, row in pairs(rows) do row.fill:SetShown(rowName == name) end
	PlaceEdge(animate)
	Refresh(false)
end

local StartRename, AskDelete

local function NewRow()
	local row = table.remove(pool)
	if row then return row end
	row = CreateFrame("Button", nil, page.rowsFrame)
	row:SetSize(Width(), ROW)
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
	row.body = CreateFrame("Frame", nil, row) -- what the row shows (the rename field takes the name's place)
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
	row.chip.text:SetText("In use")
	-- Locked: Original UI's tag (DESIGN.md "Locked tag": 44 x 14, a 1-unit outline at 0.28 white, muted 11).
	row.lock = CreateFrame("Frame", nil, row.body)
	row.lock:SetSize(44, 14)
	Style.Border(row.lock, "line"):SetRGBA(1, 1, 1, 0.28)
	row.lock.text = Style.Text(row.lock, 11, "muted")
	row.lock.text:SetPoint("CENTER", 0, 0)
	row.lock.text:SetText("Locked")
	row.lock:Hide()
	row.chars = Style.Text(row.body, 12, "text")
	row.chars:SetPoint("LEFT", COL_CHARS, 0)
	row.chars:SetWidth(CHARS_MAX)
	row.chars:SetJustifyH("LEFT")
	row.chars:SetWordWrap(false)
	row.chars.cutWithTip = true -- by design: at most 250, then "...", every name in the row's tooltip
	row.changed = Style.Text(row.body, 12, "muted")
	row.changed:SetPoint("LEFT", COL_CHANGED, 0)
	row.changed:SetJustifyH("LEFT")
	-- Rename in place: a field where the name is.
	row.field = Popups.Field(row, COL_CHARS - 12 - 16)
	row.field:SetMaxLetters(Profiles.NAME_MAX)
	row.field:SetPoint("LEFT", 8, 0)
	row.field.edge:SetColor("accent")
	row.field:SetScript("OnEditFocusLost", function(self) self.edge:SetColor("accent") end)
	row.field:Hide()
	row:SetScript("OnEnter", function(self)
		self.hover:SetShown(page.chosen ~= self.profile)
		if self.field:IsShown() then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		if IsBase(self.profile) then
			local base = BASE[self.profile]
			GameTooltip:AddLine(base.label, 1, 1, 1)
			GameTooltip:AddLine(base.line .. ". A starting point: it never changes and cannot be deleted. Use runs the setup on it; what you change afterwards is your own profile's.", 0.86, 0.87, 0.88, true)
			GameTooltip:AddLine("Double-click to use it", 0.52, 0.54, 0.57)
			GameTooltip:Show()
			return
		end
		if IsOriginal(self.profile) then
			GameTooltip:AddLine(Original.NAME, 1, 1, 1)
			GameTooltip:AddLine("Your UI from before SpookieUI's setup: settings, layout, keybinds, bars, macros and game settings. It cannot be changed, only restored, exported or deleted.", 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
			return
		end
		GameTooltip:AddLine(Profiles.SafeName(self.profile), 1, 1, 1)
		local _, plain = CharactersText(self.profile)
		GameTooltip:AddLine(#plain > 0 and table.concat(plain, ", ") or "No character uses it", 0.86, 0.87, 0.88, true)
		if self.profile == Profiles.NewCharacters() then GameTooltip:AddLine("New characters get it", 0.52, 0.54, 0.57) end
		GameTooltip:AddLine("Double-click to use it", 0.52, 0.54, 0.57)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function(self) self.hover:Hide() GameTooltip:Hide() end)
	row:SetScript("OnClick", function(self) Choose(self.profile, true) end)
	row:SetScript("OnDoubleClick", Guard(function(self)
		if self.field:IsShown() then return end
		Choose(self.profile, true)
		if not InFight() and not IsOriginal(self.profile) then page.Use(self.profile) end -- a starting point: its setup
	end))
	return row
end

local function FillRow(row, name)
	row.profile = name
	if IsBase(name) then
		local base = BASE[name]
		row.name:SetText(base.label)
		-- No In use here (the user, 2026-10-23: "..."): a
		-- starting point is never edited; the profile in use is the character's own, right under these rows.
		row.chip:Hide()
		row.lock.text:SetText("Fixed")
		row.lock:Show()
		row.name:SetWidth(0)
		row.name:SetWidth(math.max(1, math.min(math.ceil(row.name:GetStringWidth() or 0) + 1, COL_CHARS - 12 - 8 - 44 - 8)))
		row.lock:ClearAllPoints()
		row.lock:SetPoint("LEFT", row.chip:IsShown() and row.chip or row.name, "RIGHT", 8, 0)
		row.chip:ClearAllPoints()
		row.chip:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
		row.chars:SetText(base.line)
		row.chars:SetTextColor(Style.Color("muted"))
		row.changed:SetText("Starting point")
		row.fill:SetShown(page.chosen == name)
		return
	end
	if IsOriginal(name) then
		row.name:SetText(Original.NAME)
		-- In use: the profile restoring it made, while nothing in it has changed (Profiles.FromOriginal).
		row.chip:SetShown(Profiles.IsPristine(Profiles.Active()))
		row.lock:Show()
		row.name:SetWidth(0)
		row.name:SetWidth(math.max(1, math.min(math.ceil(row.name:GetStringWidth() or 0) + 1, COL_CHARS - 12 - 8 - 44 - 8)))
		row.lock:ClearAllPoints()
		row.lock:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
		local count = Original.CharacterCount()
		row.chars:SetText(("Taken at setup, %d character%s"):format(count, count == 1 and "" or "s"))
		row.chars:SetTextColor(Style.Color("muted"))
		row.changed:SetText(Popups.Day(Original.Made()) or "-")
		row.fill:SetShown(page.chosen == name)
		return
	end
	row.lock:Hide()
	row.name:SetText(Profiles.SafeName(name))
	local inUse = name == Profiles.Active()
	row.chip:SetShown(inUse)
	-- The name as wide as its text, at most the room before the chip and the next column.
	row.name:SetWidth(0)
	local room = COL_CHARS - 12 - 8 - (inUse and (38 + 8) or 0)
	local textWidth = math.ceil(row.name:GetStringWidth() or 0)
	row.name:SetWidth(math.max(1, math.min(textWidth + 1, room)))
	row.chip:ClearAllPoints()
	row.chip:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
	local text = CharactersText(name)
	if text == "" then
		row.chars:SetText("No character")
		row.chars:SetTextColor(Style.Color("faint"))
	else
		row.chars:SetText(text)
		row.chars:SetTextColor(Style.Color("text"))
	end
	row.changed:SetText(Profiles.Origin(name) or "-") -- a profile from before 0.99.18 has no origin kept
	row.fill:SetShown(page.chosen == name)
end

-- Rows to their places: kept rows glide (280 ms), new ones fade in where they land (200 ms), the frame and the buttons
-- under it follow the list's height.
local function LayoutRows(animate)
	local names = Profiles.Names()
	-- the profile in use first after the starting points, so it shows without scrolling
	local active = Profiles.Active()
	for i, name in ipairs(names) do
		if name == active and i > 1 then table.remove(names, i) table.insert(names, 1, name) break end
	end
	for i = #BASES, 1, -1 do table.insert(names, 1, BASES[i].key) end
	local keep = {}
	for index, name in ipairs(names) do
		keep[name] = true
		local row = rows[name]
		local fresh = row == nil
		if fresh then
			row = NewRow()
			rows[name] = row
		end
		FillRow(row, name)
		row.hair:SetShown(index > 1)
		local target = RowY(index)
		local from = row.targetY
		row.targetY = target
		row:Show()
		if fresh then
			row:SetPoint("TOPLEFT", 0, -target)
			if animate then
				row:SetAlpha(0)
				Motion.Run(row, "fade", 0.2, 0, function(p) row:SetAlpha(p) end, nil, Motion.EaseOut)
			else
				row:SetAlpha(1)
			end
		elseif animate and from and from ~= target then
			Motion.Run(row, "move", 0.28, 0, function(p) row:SetPoint("TOPLEFT", 0, -(from + (target - from) * p)) end, nil, Motion.EaseOut)
		else
			Motion.Stop(row, "move")
			row:SetPoint("TOPLEFT", 0, -target)
		end
	end
	for name, row in pairs(rows) do
		if not keep[name] then
			rows[name] = nil
			row:Hide()
			row.field:Hide()
			row.name:SetAlpha(1)
			row.targetY = nil
			pool[#pool + 1] = row
		end
	end
	order = names
	-- The list's own height, and how much of it shows (the window's height decides; the rest scrolls).
	local total = #names * ROW
	local room = math.max(ROW * 3, (page.listRoom or ROW * 8))
	local shown = math.min(total, room)
	page.rowsFrame:SetHeight(math.max(1, total))
	local fromHeight = page.scroll.shownHeight or shown
	page.scroll.shownHeight = shown
	if animate and math.abs(fromHeight - shown) > 0.5 then
		Motion.Run(page.scroll, "height", 0.28, 0, function(p) page.scroll:SetHeight(fromHeight + (shown - fromHeight) * p) end, nil, Motion.EaseOut)
	else
		Motion.Stop(page.scroll, "height")
		page.scroll:SetHeight(math.max(1, shown))
	end
	page.allHead:SetMeta(tostring(#names - #BASES)) -- the profiles, not the starting points
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

function page.Use(name)
	name = name or page.chosen
	-- a starting point: the setup opens on that choice (Start writes it into this character's own profile)
	if IsBase(name) then
		if ns.Setup and ns.Setup.Show then
			ns.Setup.Show({ from = page.use })
			if ns.Setup.Pick then ns.Setup.Pick(BASE[name].choice) end
			if ns.Panel and ns.Panel.Close then ns.Panel.Close() end -- the setup alone on screen, as Run does
		end
		return
	end
	if not Profiles.Exists(name) or name == Profiles.Active() then return end
	-- The user, 2026-11-29: Use closes the options window and a notice says the profile is in use. With the window
	-- closed first, a reload the switch needs comes as the one-click notice (Profiles.Switch) instead.
	if ns.Panel and ns.Panel.Close then ns.Panel.Close() end
	Profiles.Load(name) -- the whole UI: settings at once, the rest with one reload
	Refresh(true)
	local owed = Profiles.reloadNeeded and #Profiles.reloadNeeded > 0
	if not owed and ns.Setup and ns.Setup.Notice then
		ns.Setup.Notice({ title = "Profile loaded", text = name .. " is in use." })
	end
end

function StartRename(name)
	local row = rows[name]
	if not row or row.renaming then return end
	row.renaming = true
	row.field:SetText(name)
	row.field:Show()
	row.field:SetAlpha(0)
	Motion.Run(row, "rename", 0.12, 0, function(p) row.name:SetAlpha(1 - p) row.chip:SetAlpha(1 - p) row.field:SetAlpha(p) end)
	row.field:SetFocus()
	row.field:HighlightText()
	local function Finish(keepIt)
		row.renaming = nil
		row.field:SetScript("OnEnterPressed", nil)
		row.field:SetScript("OnEscapePressed", nil)
		local newName = name
		if keepIt then
			local renamed = Profiles.Rename(name, row.field:GetText())
			if renamed then
				newName = renamed
				if page.chosen == name then page.chosen = renamed end
				if renamed ~= name then rows[renamed], rows[name] = row, nil end
			end
		end
		row.field:ClearFocus()
		FillRow(row, newName)
		Motion.Run(row, "rename", 0.12, 0, function(p) row.name:SetAlpha(p) row.chip:SetAlpha(p) row.field:SetAlpha(1 - p) end, function() row.field:Hide() end)
		Refresh(false)
	end
	row.field:SetScript("OnEnterPressed", Guard(function() Finish(true) end))
	row.field:SetScript("OnEscapePressed", Guard(function() Finish(false) end))
	row.field:SetScript("OnEditFocusLost", function(self) if self:IsShown() and self:GetAlpha() > 0.5 and self:GetScript("OnEnterPressed") then Finish(true) end end)
end
page.StartRename = StartRename

-- The confirm popup's question (the whole name) and its line on what goes.
local function DeleteQuestion(name)
	if IsOriginal(name) then
		return "Delete Original UI?", "Your UI from before the setup goes for good."
	end
	local moving = #Profiles.CharactersOf(name)
	local text = "Its settings go for good."
	if moving > 0 then
		text = ("Its settings go for good; %d character%s move%s to %s."):format(moving, moving == 1 and "" or "s", moving == 1 and "s" or "",
			Profiles.SafeName(Profiles.DeleteTarget(name)))
	end
	return ("Delete %s?"):format(Profiles.SafeName(name)), text
end
page.DeleteQuestion = DeleteQuestion

-- A rename still being typed is kept first (as a click elsewhere keeps it), so Delete asks about the name it lands on.
local function EndRenames()
	for _, row in pairs(rows) do
		if row.renaming then
			row.field:ClearFocus() -- its OnEditFocusLost keeps the name
			local lost = row.renaming and row.field:GetScript("OnEditFocusLost")
			if lost then lost(row.field) end
		end
	end
end

-- Delete asks in the window's confirm popup (UI/Confirm.lua); never the profile in use, never the last one.
function AskDelete(name)
	local asked = name ~= nil and rows[name]
	EndRenames()
	-- renamed just now: its row holds the new name. Only when the asked name is gone - a row kept under an old key can
	-- carry another profile (harness confirm.lua, 2026-12-05: Delete on the profile in use asked "Delete Imported UI?")
	if asked and asked.profile and asked.profile ~= name and not Profiles.Exists(name) then name = asked.profile end
	if IsBase(name) then return end -- a starting point is never deleted
	if not rows[name] or not (IsOriginal(name) or Profiles.CanDelete(name)) then return end
	local title, text = DeleteQuestion(name)
	page.asking = name
	ns.Confirm.Open({ title = title, text = text, action = "Delete", danger = true, owner = "profiles",
		onConfirm = function() page.asking = nil page.DoDelete(name) end,
		onCancel = function() page.asking = nil end })
end
page.AskDelete = AskDelete

function page.DoDelete(name)
	local row = rows[name]
	if not row then return end
	local index
	for i, n in ipairs(order) do if n == name then index = i end end
	local ok
	if IsOriginal(name) then ok = Original.Delete() else ok = Profiles.Delete(name) end
	if not ok then return end
	-- The edge stays on the row that takes the deleted one's place.
	local names = Profiles.Names()
	-- the order holds the starting points first; the names do not
	if page.chosen == name then page.chosen = names[math.min(math.max(1, (index or 1) - #BASES), #names)] end
	-- Out in place (140 ms), then the rows below close up (280 ms).
	rows[name] = nil
	Motion.Run(row, "fade", 0.14, 0, function(p) row:SetAlpha(1 - p) end, function()
		row:Hide()
		row:SetAlpha(1)
		row.targetY = nil
		pool[#pool + 1] = row
		Refresh(true)
	end, function(t) return t * t end)
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local function ProfileChoices()
	local out = {}
	for _, name in ipairs(Profiles.Names()) do out[#out + 1] = { value = name, label = Profiles.SafeName(name) } end
	return out
end

-- Your UI's rows (BuildPage): the choice in use, Original UI's Restore (or Save when there is none) and its Delete.
local CHOICE_LABELS = { spookie = "Spookie's setup", qol = "Quality of life", copy = "Copied", off = "Off" }
function page.ChoiceLabel() return CHOICE_LABELS[ns.Setup and ns.Setup.InUse and ns.Setup.InUse() or "off"] or "" end
function page.OriginalClick(button)
	local O = ns.Original
	if not O then return end
	if O.Exists() then
		if not InFight() then Popups.OpenRestore(button) end
		return
	end
	local ok, why = O.Take(true)
	if not ok and why ~= "exists" then
		ns.Print(why == "combat" and "Original UI is saved after combat." or why == "cursor" and "put down what the cursor holds, then save Original UI." or "your macros are still loading: try again in a moment.")
	end
	Refresh(false)
end
function page.AskDeleteOriginal()
	local O = ns.Original
	if not (O and O.Exists()) then return end
	local title, text = DeleteQuestion(ORIGINAL)
	ns.Confirm.Open({ title = title, text = text, action = "Delete", danger = true, owner = "profiles",
		onConfirm = function() if O.Delete() then Refresh(false) end end })
end

local function BuildPage(frame)
	page.frame = frame
	local W, H2 = Width(), Half()
	local title = Style.Text(frame, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("Profiles")

	-- Title row: Import at the right edge, New left of it.
	page.importButton = Widgets.Button(frame, "Import", Guard(function()
		Popups.OpenImport(page.importButton, { onDone = function(name) page.Imported(name) end })
	end))
	page.importButton:SetHeight(22)
	page.importButton:SetPoint("TOPRIGHT", 0, 2)
	page.newButton = Widgets.Button(frame, "New", Guard(function()
		Popups.OpenNew(page.newButton, { from = page.chosen, onDone = function(name) page.Added(name) end })
	end))
	page.newButton:SetHeight(22)
	page.newButton:SetPoint("RIGHT", page.importButton, "LEFT", -10, 0)

	-- Your UI (0.99.18, the user 2026-10-23: "..."): the setup, Original UI and the whole UI's string,
	-- moved here from General. The list below has no Original UI row any more.
	local top = 34
	page.yourHead = Head(frame, "Your UI", 0, top, W)
	local yourBox = CreateFrame("Frame", nil, frame)
	yourBox:SetPoint("TOPLEFT", 0, -(top + HEAD))
	yourBox:SetSize(W, ROW * 3)
	page.setupRow = OptionRow(yourBox, "Setup", 0, W, 150, true,
		"Choose again: Spookie's setup, Quality of life or Off. Your profile now stays in the list: the setup's settings land in a new one. Original UI never changes.")
	page.setupRun = Widgets.Button(page.setupRow, "Run", Guard(function()
		if not ns.Setup then return end
		ns.Setup.Show({ from = page.setupRun })
		if ns.Panel and ns.Panel.Close then ns.Panel.Close() end -- the setup alone on screen
	end))
	page.setupRun:SetHeight(22)
	page.setupRun:SetPoint("LEFT", 150, 0)
	page.originalRow = OptionRow(yourBox, "Original UI", ROW, W, 150, false,
		"Your UI from before SpookieUI: settings, layout, keybinds, action bars, macros and game settings. Restore brings it all back, every part ticked: untick what to keep as it is now. The interface reloads once.")
	page.originalRestore = Widgets.Button(page.originalRow, "Restore...", Guard(function() page.OriginalClick(page.originalRestore) end))
	page.originalRestore:SetHeight(22)
	page.originalRestore:SetPoint("LEFT", 150, 0)
	page.originalExport = Widgets.Button(page.originalRow, "Export", Guard(function() Popups.OpenExport(page.originalExport, nil, { what = "original" }) end))
	page.originalExport:SetHeight(22)
	page.originalExport:SetPoint("LEFT", page.originalRestore, "RIGHT", 8, 0)
	page.originalDelete = Widgets.Button(page.originalRow, "Delete", Guard(function() page.AskDeleteOriginal() end))
	page.originalDelete:SetHeight(22)
	page.originalDelete:SetPoint("LEFT", page.originalExport, "RIGHT", 8, 0)
	page.wholeRow = OptionRow(yourBox, "Whole UI", ROW * 2, W, 150, false,
		"Your whole UI as one string: SpookieUI settings, Edit Mode layout, keybinds, action bars, macros, game settings and graphics. Import it with Import above, on any character.")
	page.wholeExport = Widgets.Button(page.wholeRow, "Export", Guard(function() Popups.OpenExport(page.wholeExport, nil, { what = "whole" }) end))
	page.wholeExport:SetHeight(22)
	page.wholeExport:SetPoint("LEFT", 150, 0)
	page.wholeRow.note:SetText("Everything, to take to another PC")
	top = top + HEAD + ROW * 3 + 20

	-- This character | This profile
	local charHead = Head(frame, "This character", 0, top, H2)
	local charBox = CreateFrame("Frame", nil, frame)
	charBox:SetPoint("TOPLEFT", 0, -(top + HEAD))
	charBox:SetSize(H2, ROW * 2)
	page.profileRow = OptionRow(charBox, "Profile", 0, H2, 150, true, "The profile this character uses. Its settings apply at once.")
	page.profileSelect = Widgets.Dropdown(page.profileRow, { width = 150, choices = ProfileChoices, onChange = Guard(function(value)
		if InFight() then Refresh(false) return end
		page.chosen = value
		page.Use(value)
	end) })
	page.profileSelect:SetPoint("LEFT", 150, 0)
	page.newCharRow = OptionRow(charBox, "New characters", ROW, H2, 150, false, "The profile a character gets the first time it logs in with SpookieUI.")
	page.newCharSelect = Widgets.Dropdown(page.newCharRow, { width = 150, choices = ProfileChoices, onChange = Guard(function(value)
		Profiles.SetNewCharacters(value)
		Refresh(false)
	end) })
	page.newCharSelect:SetPoint("LEFT", 150, 0)
	page.charHead = charHead

	page.profileHead = Head(frame, "This profile", H2 + GUTTER, top, H2)
	local profileBox = CreateFrame("Frame", nil, frame)
	profileBox:SetPoint("TOPLEFT", H2 + GUTTER, -(top + HEAD))
	profileBox:SetSize(H2, ROW)
	page.defaultsRow = OptionRow(profileBox, "Defaults", 0, H2, 150, true,
		"What Reset, a row's right-click and options added later use in this profile. Your settings stay as they are.")
	page.defaults = Widgets.Dropdown(page.defaultsRow, { width = 150, choices = {
		{ value = "spookie", label = "Spookie's setup" }, { value = "qol", label = "Quality of life" }, { value = "neutral", label = "Everything off" },
	}, onChange = Guard(function(value)
		Profiles.SetBase(Profiles.Active(), value)
		Refresh(false)
	end) })
	page.defaults:SetPoint("LEFT", 150, 0)
	-- Not on the page since 0.99.25 (the user, 2026-10-23: they made the page harder to read): This profile's Defaults
	-- (the profile's base follows the setup's choice by itself) and New characters (every new character gets the setup
	-- window and its own profile). Built still, so nothing that reads them breaks.
	page.profileHead:Hide()
	profileBox:Hide()
	page.newCharRow:Hide()

	-- All profiles
	local listTop = top + HEAD + ROW + 20
	page.allHead = Head(frame, "All profiles", 0, listTop, W)
	local header = CreateFrame("Frame", nil, frame)
	header:SetPoint("TOPLEFT", 0, -(listTop + HEAD))
	header:SetSize(W, LIST_HEAD)
	for _, column in ipairs({ { "Name", 12 }, { "Characters", COL_CHARS }, { "From", COL_CHANGED } }) do
		local text = Style.Text(header, 11, "muted")
		text:SetPoint("LEFT", column[2], 0)
		text:SetText(column[1])
	end
	local headerLine = Style.Solid(header, "BORDER", "hair")
	headerLine:SetPoint("BOTTOMLEFT")
	headerLine:SetPoint("BOTTOMRIGHT")
	headerLine:SetHeight(1)
	page.listTop = listTop + HEAD + LIST_HEAD

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", 0, -page.listTop)
	scroll:SetSize(W, ROW * 4)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * ROW)))
	end)
	page.scroll = scroll
	page.rowsFrame = CreateFrame("Frame", nil, scroll)
	page.rowsFrame:SetSize(W, ROW)
	scroll:SetScrollChild(page.rowsFrame)
	-- The chosen row's edge: a frame of its own above the rows (counted from the list's level), so a row's fill never
	-- covers it while it slides.
	local edge = CreateFrame("Frame", nil, page.rowsFrame)
	edge:SetSize(2, ROW)
	edge:SetFrameLevel(page.rowsFrame:GetFrameLevel() + 10)
	Style.Solid(edge, "ARTWORK", "accent"):SetAllPoints()
	edge:EnableMouse(false)
	edge:Hide()
	page.edge = edge

	-- Under the list: Use (the default button), Rename, Export; Delete at the right end.
	local buttons = CreateFrame("Frame", nil, frame)
	buttons:SetPoint("TOPLEFT", scroll, "BOTTOMLEFT", 0, -10)
	buttons:SetSize(W, 22)
	page.buttons = buttons
	page.use = Widgets.DefaultButton(buttons, "Use", Guard(function() page.Use(page.chosen) end))
	page.use:SetHeight(22)
	page.use:SetPoint("LEFT", 0, 0)
	page.rename = Widgets.Button(buttons, "Rename", Guard(function() StartRename(page.chosen) end))
	page.rename:SetHeight(22)
	page.rename:SetPoint("LEFT", page.use, "RIGHT", 8, 0)
	page.export = Widgets.Button(buttons, "Export", Guard(function()
		-- the profile in use: the whole UI first (everything, for a new install); another profile: its settings
		if IsOriginal(page.chosen) then Popups.OpenExport(page.export, nil, { what = "original" })
		else Popups.OpenExport(page.export, page.chosen, { what = page.chosen == Profiles.Active() and "whole" or "profile" }) end
	end))
	page.export:SetHeight(22)
	page.export:SetPoint("LEFT", page.rename, "RIGHT", 8, 0)
	page.delete = Widgets.Button(buttons, "Delete", Guard(function() AskDelete(page.chosen) end))
	-- Original UI chosen: Restore in Use's place (the default button), Export after it; Use and Rename hidden.
	page.restore = Widgets.DefaultButton(buttons, "Restore", Guard(function()
		if not InFight() then Popups.OpenRestore(page.restore, "original") end
	end))
	page.restore:SetHeight(22)
	page.restore:SetPoint("LEFT", 0, 0)
	page.restore:Hide()
	page.delete:SetHeight(22)
	page.delete:SetPoint("RIGHT", 0, 0)
	page.waitText = Style.Text(buttons, 11, "muted")
	page.waitText:SetPoint("RIGHT", page.delete, "LEFT", -12, 0)
	page.waitText:SetText("Switching waits until combat ends")
	page.waitText:Hide()
	for _, button in ipairs({ page.use, page.delete }) do
		button:HookScript("OnEnter", function(self)
			if not self.why then return end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(self.why, 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		button:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end
	-- A faint button still says why on hover: it keeps the mouse but does nothing.
	page.useBlocker = CreateFrame("Frame", nil, buttons)
	page.useBlocker:SetAllPoints(page.use)
	page.deleteBlocker = CreateFrame("Frame", nil, buttons)
	page.deleteBlocker:SetAllPoints(page.delete)
	for _, pair in ipairs({ { page.useBlocker, page.use }, { page.deleteBlocker, page.delete } }) do
		local blocker, button = pair[1], pair[2]
		blocker:EnableMouse(true)
		blocker:SetScript("OnEnter", function(self)
			if not button.why then return end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(button.why, 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		blocker:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end

	-- Options that wait for a reload after a switch.
	page.band = Widgets.Band(frame, W)
	page.band:SetPoint("TOPLEFT", buttons, "BOTTOMLEFT", 0, -12)
	page.band:Hide()

	-- Footer: the page's two hints.
	local footer = CreateFrame("Frame", nil, frame)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	local footerLine = Style.Solid(footer, "BORDER", "line")
	footerLine:SetPoint("TOPLEFT")
	footerLine:SetPoint("TOPRIGHT")
	footerLine:SetHeight(1)
	local footerText = Style.Text(footer, 11, "muted")
	footerText:SetPoint("LEFT", 0, -1)
	footerText:SetPoint("RIGHT", 0, -1)
	footerText:SetJustifyH("LEFT")
	footerText:SetWordWrap(false)
	footerText:SetText("Double-click a profile to use it  \194\183  Original UI never changes: Restore brings it back")

	-- Combat changes what can be pressed: listened to only while the page shows.
	page.events = CreateFrame("Frame", nil, frame)
	page.events:SetScript("OnEvent", Guard(function() Refresh(false) end))
	frame:SetScript("OnSizeChanged", Guard(function() Refresh(false) end))
	Profiles.OnChange(function() if frame:IsVisible() then Refresh(false) end end)
end

-- How many rows the list shows: what is left between its top and the buttons, band and footer.
local function ListRoom()
	local height = page.frame and page.frame:GetHeight() or 0
	if type(height) ~= "number" or height <= 0 then return ROW * 8 end
	local reserved = page.listTop + 10 + 22 + 12 + 40 + 12 + FOOTER
	return math.max(ROW * 3, math.floor((height - reserved) / ROW) * ROW)
end

function Refresh(animate)
	if not page.frame then return end
	local active = Profiles.Active()
	if not Valid(page.chosen) then page.chosen = active end
	page.listRoom = ListRoom()
	LayoutRows(animate)
	for name, row in pairs(rows) do row.fill:SetShown(name == page.chosen) end
	PlaceEdge(animate)
	local fight = InFight()
	-- This character
	page.profileSelect:SetValue(active)
	page.profileSelect:SetEnabled(not fight)
	page.profileRow.label:SetTextColor(Style.Color(fight and "faint" or "text"))
	page.profileRow.note:SetText(fight and "after combat" or "")
	page.newCharSelect:SetValue(Profiles.NewCharacters())
	-- Your UI
	local O = ns.Original
	local saved = O and O.Exists()
	page.setupRow.note:SetText(page.ChoiceLabel())
	page.originalRestore.text:SetText(saved and "Restore..." or "Save my UI as Original UI")
	page.originalRestore:SetWidth(math.ceil(page.originalRestore.text:GetStringWidth() or 60) + 24)
	page.originalExport:SetShown(saved and true or false)
	page.originalDelete:SetShown(saved and true or false)
	page.originalRestore.why = saved and fight and "After combat." or nil
	Popups.SetUsable(page.originalRestore, not (saved and fight))
	page.originalRow.note:SetText(not saved and (O and O.Deleted() and "Deleted" or "Not saved yet") or ("Saved " .. (Popups.Day(O.Made()) or "")))
	-- This profile
	page.profileHead:SetMeta(Profiles.SafeName(active))
	page.defaults:SetValue(Profiles.BaseOf(active))
	-- Buttons
	local chosen = page.chosen
	local original = IsOriginal(chosen)
	local base = IsBase(chosen)
	page.use:SetShown(not original)
	page.rename:SetShown(not original and not base)
	page.export:SetShown(not base)
	page.restore:SetShown(original)
	page.export:ClearAllPoints()
	if original then
		page.export:SetPoint("LEFT", page.restore, "RIGHT", 8, 0)
		page.restore.why = fight and "After combat." or nil
		Popups.SetUsable(page.restore, not fight)
	else
		page.export:SetPoint("LEFT", page.rename, "RIGHT", 8, 0)
	end
	local canUse = (base or chosen ~= active) and not fight and not original
	page.use.why = (not base and chosen == active) and "This profile is in use." or (fight and "After combat." or nil)
	Popups.SetUsable(page.use, canUse)
	page.useBlocker:SetShown(not canUse and not original)
	local canDelete, why
	if original then canDelete = true elseif base then canDelete, why = false, "base" else canDelete, why = Profiles.CanDelete(chosen) end
	page.delete.why = not canDelete and (why == "base" and "A starting point cannot be deleted." or why == "in use" and "The profile in use cannot be deleted." or why == "last" and "The last profile cannot be deleted." or nil) or nil
	Popups.SetUsable(page.delete, canDelete and true or false)
	page.deleteBlocker:SetShown(not canDelete)
	page.waitText:SetShown(fight or Profiles.Queued() ~= nil)
	page.waitText:SetText(Profiles.Queued() and ("Switching to %s when combat ends"):format(Profiles.SafeName(Profiles.Queued())) or "Switching waits until combat ends")
	-- Reload band
	local needed = Profiles.reloadNeeded or {}
	page.band:SetShown(#needed > 0)
	if #needed > 0 then
		page.band:Set("Takes a reload: " .. table.concat(needed, ", "), "These options apply after Reload in the header.", "attention")
	end
end
page.Refresh = function(animate) Refresh(animate) end

-- A profile just made (New, Import): it fades in where it lands and becomes the chosen row.
function page.Added(name)
	if not Profiles.Exists(name) then return end
	page.chosen = name
	Refresh(true)
end

-- An import (the user, 2026-11-23: "..."): this character goes onto the new profile
-- at once (Profiles.Switch; in combat it waits for the fight to end), and the page shows it.
function page.Imported(name)
	if not Profiles.Exists(name) then return end
	Profiles.Switch(name)
	page.Added(name)
end

ns.RegisterModule(MODULE_ID, {
	group = "SpookieUI",
	title = "Profiles",
	passive = true, -- no neutral needed (the setup's Off): a page of the options window
	defaults = {},
})

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	search = "profile profiles character alt copy share export import string default setup installer original ui restore backup whole ui package layout keybinds macros",
	footer = "Double-click a profile to use it  \194\183  Original UI never changes: Restore brings it back",
	overlay = {
		ShouldShow = function() return true end,
		Build = function(frame) BuildPage(frame) end,
		OnShow = Guard(function()
			page.chosen = Profiles.Active()
			page.events:RegisterEvent("PLAYER_REGEN_DISABLED")
			page.events:RegisterEvent("PLAYER_REGEN_ENABLED")
			Refresh(false)
		end),
		OnHide = function()
			if page.events then page.events:UnregisterAllEvents() end
			ns.Confirm.CloseFor("profiles", true) -- its own question only (UI/Confirm.lua)
			Popups.Close(true)
			GameTooltip:Hide()
		end,
	},
}

-- The list's rows in their order (the self-test and the harness).
function page.Rows()
	local out = {}
	for index, name in ipairs(order) do out[index] = rows[name] end
	return out
end

-- The built page (the self-test and the harness).
ns.ProfilesPage = page
