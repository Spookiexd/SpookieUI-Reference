-- The Profiles page's three popups (docs/mockups/wave7.html "2. New, Export, Import", wave7-popups.png): own-window
-- popups 360 wide on `bg` with a 1-unit `lineHi` edge, a 34 header on `rail` (14 title, x), 16 padding, the footer's
-- buttons at the right. Each hangs 4 under the button that opened it from that button's near corner (right edges
-- meet for a button in the window's right half, left edges in the left half), is kept inside the window (above the
-- button when there is no room under it), closes with Esc (its field has the focus) and x, and only one is open at a
-- time.
--   New     Name (focused), Start from (Copy of <chosen> / Spookie's setup / Neutral), Create.
--   Export  the string selected in a 66-high field (ChatFontNormal), "Ctrl+C copies it", what is inside.
--   Import  decodes one frame after each change (coalesced C_Timer.After(0), all in pcall, Profiles.Decode), shows
--           what is inside before anything changes and lands as a new profile; never switches.
-- Motion (wave7.html Motion table): in = alpha 0-1, offset -6-0, scale 0.97-1 anchored at the button's corner, 200 ms
-- ease-out; out = 140 ms ease-in, 4 units back toward the button. The import preview unfolds (height 280 ms ease-out,
-- its content's alpha after 60 ms, 200 ms); retyping redraws it in place and never replays. Reduce motion = end state.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Profiles = ns.Profiles
local Guard = ns.Guard("profiles")

local Popups = {}
ns.ProfilePopups = Popups

local WIDTH, HEADER, PAD = 360, 34, 16
local FIELD_H = 66
local GAP = 4 -- under the opening button
local COPY = "@copy" -- the New popup's "Copy of <chosen>" choice (the chosen profile is f.fromFor)
local function EaseIn(t) return t * t end

local current -- the popup on screen: { frame, kind, anchor }
local built = {}

--------------------------------------------------------------------------------
-- Shared parts
--------------------------------------------------------------------------------

-- A one-line text field in the own-window look: field fill, 1-unit edge (accent while it has the focus).
local function Field(parent, width)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(width, 22)
	box:SetAutoFocus(false)
	box:SetMaxLetters(Profiles.NAME_MAX)
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	box.edge = Style.Border(box, "line")
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	box:SetTextInsets(6, 6, 0, 0)
	box:SetScript("OnEditFocusGained", function(self) self.edge:SetColor("accent") end)
	box:SetScript("OnEditFocusLost", function(self) self.edge:SetColor("line") end)
	return box
end
Popups.Field = Field

-- A multi-line field 66 high (the string), scrolling inside its box. ChatFontNormal: the game's own chat font.
local function StringField(parent, width)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetSize(width, FIELD_H)
	Style.Solid(holder, "BACKGROUND", "field"):SetAllPoints()
	holder.edge = Style.Border(holder, "line")
	local scroll = CreateFrame("ScrollFrame", nil, holder)
	scroll:SetPoint("TOPLEFT", 6, -5)
	scroll:SetPoint("BOTTOMRIGHT", -6, 5)
	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	box:SetWidth(width - 12)
	box:SetHeight(FIELD_H - 10)
	if ChatFontNormal then box:SetFontObject(ChatFontNormal) else Style.SetFont(box, Style.UI_FONT, 12, "") end
	box:SetTextColor(Style.Color("text"))
	scroll:SetScrollChild(box)
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseDown", function() box:SetFocus() end)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * 14)))
	end)
	-- The caret stays in sight while typing or pasting.
	box:SetScript("OnCursorChanged", function(_, _, y, _, height)
		local top = scroll:GetVerticalScroll() or 0
		local visible = scroll:GetHeight() or 0
		y = -(y or 0)
		if y < top then scroll:SetVerticalScroll(y) elseif y + (height or 0) > top + visible then scroll:SetVerticalScroll(y + (height or 0) - visible) end
	end)
	box:HookScript("OnEditFocusGained", function() holder.edge:SetColor("accent") end)
	box:HookScript("OnEditFocusLost", function() holder.edge:SetColor("line") end)
	holder.box, holder.scroll = box, scroll
	return holder
end

local function Label(parent, text, size, color)
	local fs = Style.Text(parent, size or 12, color or "text")
	fs:SetJustifyH("LEFT")
	if text then fs:SetText(text) end
	return fs
end

-- The frame: header on rail with its title and x, body below, footer buttons at the bottom right.
local function Shell(kind, title)
	local f = CreateFrame("Frame", nil, UIParent)
	f.kind = kind
	f:SetSize(WIDTH, 160)
	f:EnableMouse(true)
	f:Hide()
	Style.Solid(f, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(f, "lineHi", "OVERLAY")
	local header = CreateFrame("Frame", nil, f)
	header:SetPoint("TOPLEFT", 1, -1)
	header:SetPoint("TOPRIGHT", -1, -1)
	header:SetHeight(HEADER - 1)
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	local line = Style.Solid(header, "BORDER", "line")
	line:SetPoint("BOTTOMLEFT")
	line:SetPoint("BOTTOMRIGHT")
	line:SetHeight(1)
	f.title = Label(header, title, 14, "text")
	f.title:SetPoint("LEFT", PAD, 0)
	f.title:SetPoint("RIGHT", -40, 0)
	f.title:SetWordWrap(false)
	local close = CreateFrame("Button", nil, header)
	close:SetSize(24, 24)
	close:SetPoint("RIGHT", -8, 0)
	close.text = Style.Text(close, 14, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", function() Popups.Close() end)
	f.closeButton = close
	f.header = header
	return f
end

-- Footer buttons, right-aligned: the last is the rightmost.
local function Footer(f, buttons)
	local right = nil
	for index = #buttons, 1, -1 do
		local button = buttons[index]
		button:SetHeight(22)
		button:ClearAllPoints()
		if right then button:SetPoint("RIGHT", right, "LEFT", -8, 0) else button:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, PAD) end
		right = button
	end
end

-- The footer's two answers (docs/DESIGN.md 4 "Answers", 2026-11-15): the popup's action first, on the left, as the
-- main button; Cancel after it. Returns both buttons.
local function Answers(f, main, onMain, other, onOther)
	local pair = Widgets.Answers(f, { main = main, onMain = onMain, other = other, onOther = onOther, height = 22 })
	Footer(f, { pair })
	f.answers = pair
	return pair.main, pair.other
end

-- A button's faint look (a default or plain button that cannot be pressed now).
local function SetUsable(button, usable)
	button:SetAlpha(usable and 1 or 0.35)
	button:EnableMouse(usable)
	button.usable = usable
end
Popups.SetUsable = SetUsable

--------------------------------------------------------------------------------
-- Placing, opening, closing
--------------------------------------------------------------------------------

local function WindowOf(anchor)
	local frame = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	-- a button in another window of ours (the setup window's Import): that window, not the options window
	if anchor and anchor.GetParent then
		local top = anchor
		while top:GetParent() and top:GetParent() ~= UIParent do top = top:GetParent() end
		if top ~= anchor and top ~= frame then return top end
	end
	if frame then return frame end
	return anchor and anchor:GetParent() or UIParent
end

-- Under the button from its near corner; above it when the window has no room below; never past the window's sides.
-- dy: units moved toward the button (the entrance starts 6 closer, the exit ends 4 closer).
local function Place(f, anchor, dy)
	local window = WindowOf(anchor)
	f:ClearAllPoints()
	local wl, wr, wb = window:GetLeft(), window:GetRight(), window:GetBottom()
	local bl, br, bb, bt = anchor:GetLeft(), anchor:GetRight(), anchor:GetBottom(), anchor:GetTop()
	local numbers = type(wl) == "number" and type(wr) == "number" and type(wb) == "number" and type(bl) == "number"
		and type(br) == "number" and type(bb) == "number" and type(bt) == "number"
	local rightHalf = numbers and (bl + br) / 2 > (wl + wr) / 2
	local height = f:GetHeight() or 0
	local below = not numbers or (bb - GAP - height) >= wb + 8
	local side = rightHalf and "RIGHT" or "LEFT"
	local shift = 0
	if numbers then
		if rightHalf and br - WIDTH < wl + 8 then shift = (wl + 8) - (br - WIDTH) end
		if not rightHalf and bl + WIDTH > wr - 8 then shift = (wr - 8) - (bl + WIDTH) end
	end
	if below then
		f:SetPoint("TOP" .. side, anchor, "BOTTOM" .. side, shift, -GAP + (dy or 0))
	else
		f:SetPoint("BOTTOM" .. side, anchor, "TOP" .. side, shift, GAP - (dy or 0))
	end
	f.placedBelow = below
end

function Popups.Current()
	return current and current.frame, current and current.kind
end

function Popups.Close(now)
	local open = current
	if not open then return end
	current = nil
	local f = open.frame
	for _, box in ipairs(f.boxes or {}) do box:ClearFocus() end
	if now then
		Motion.Stop(f, "show")
		f:Hide()
		f:SetAlpha(1)
		f:SetScale(1)
		return
	end
	local anchor = open.anchor
	Motion.Run(f, "show", 0.14, 0, function(p)
		f:SetAlpha(1 - p)
		Place(f, anchor, 4 * p)
	end, function()
		f:Hide()
		f:SetAlpha(1)
		f:SetScale(1)
	end, EaseIn)
end

local function Open(f, kind, anchor)
	if current then Popups.Close(true) end
	local window = WindowOf(anchor)
	if f:GetParent() ~= window then f:SetParent(window) end
	-- Over the window's own content: counted from the window's level (rulebook "Frame levels").
	f:SetFrameStrata(window:GetFrameStrata() or "FULLSCREEN_DIALOG")
	f:SetFrameLevel((window:GetFrameLevel() or 20) + 60)
	current = { frame = f, kind = kind, anchor = anchor }
	f:SetAlpha(0)
	f:SetScale(0.97)
	Place(f, anchor, 6)
	f:Show()
	Motion.Run(f, "show", 0.2, 0, function(p)
		f:SetAlpha(p)
		f:SetScale(0.97 + 0.03 * p)
		Place(f, anchor, 6 * (1 - p))
	end, nil, Motion.EaseOut)
	return f
end

--------------------------------------------------------------------------------
-- New
--------------------------------------------------------------------------------

local function BuildNew()
	local f = Shell("new", "New profile")
	local nameLabel = Label(f, "Name", 12, "muted")
	nameLabel:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 4))
	f.name = Field(f, WIDTH - PAD * 2 - 84)
	f.name:SetPoint("TOPLEFT", PAD + 84, -(HEADER + PAD))
	local fromLabel = Label(f, "Start from", 12, "muted")
	fromLabel:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 4))
	f.fromHolder = CreateFrame("Frame", nil, f)
	f.fromHolder:SetPoint("TOPLEFT", PAD + 84, -(HEADER + PAD + 22 + 12))
	f.fromHolder:SetSize(WIDTH - PAD * 2 - 84, 20)
	f.create, f.cancel = Answers(f, "Create", Guard(function() Popups.CreateNow() end), "Cancel", function() Popups.Close() end)
	f.error = Label(f, "", 11, "danger")
	f.error:SetPoint("TOPLEFT", PAD, -(HEADER + PAD + 22 + 12 + 20 + 8))
	f.error:SetWidth(WIDTH - PAD * 2)
	f:SetHeight(HEADER + PAD + 22 + 12 + 20 + 28 + 22 + PAD)
	f.name:SetScript("OnEnterPressed", Guard(function() Popups.CreateNow() end))
	f.name:SetScript("OnEscapePressed", function() Popups.Close() end)
	f.name:SetScript("OnTextChanged", function(self) SetUsable(f.create, Profiles.CleanName(self:GetText()) ~= nil) end)
	f.boxes = { f.name }
	return f
end

-- opts: from = the chosen profile (its copy is the first choice); onDone(name) after Create.
function Popups.OpenNew(anchor, opts)
	local f = built.new or BuildNew()
	built.new = f
	opts = opts or {}
	f.onDone = opts.onDone
	local from = Profiles.Exists(opts.from) and opts.from or Profiles.Active()
	-- The choice is built again only for another profile: its first label names it (a long name cut short).
	if f.fromFor ~= from then
		if f.from then f.from:Hide() end
		local short = from
		if #short > 16 then short = Profiles.Cut(short, 14) .. "..." end
		-- Fixed values: a profile may be called "spookie" or "neutral", its copy is still a copy.
		f.from = Widgets.Segmented(f.fromHolder, { choices = {
			{ value = COPY, label = "Copy of " .. Profiles.SafeName(short) },
			{ value = Profiles.FROM_SPOOKIE, label = "Spookie's setup" },
			{ value = Profiles.FROM_NEUTRAL, label = "Neutral" },
		}, onChange = function(value)
			f.fromValue = value
			-- A profile holds SpookieUI settings only: the rest of Spookie's UI comes with the setup.
			f.error:SetText(value == Profiles.FROM_SPOOKIE and "Edit Mode layout, macros and game settings: Setup on this page." or "")
			f.error:SetTextColor(Style.Color("muted"))
		end })
		f.from:SetPoint("LEFT", 0, 0)
		if (f.from:GetWidth() or 0) > f.fromHolder:GetWidth() then f.from:SetCompact(true) end
		f.fromFor = from
	end
	f.fromValue = COPY
	f.from:SetValue(COPY)
	f.error:SetText("")
	f.name:SetText(Profiles.UniqueName(from))
	SetUsable(f.create, true)
	Open(f, "new", anchor)
	f.name:SetFocus()
	f.name:HighlightText()
	return f
end

function Popups.CreateNow()
	local f = built.new
	if not (f and current and current.frame == f) then return end
	local name, err
	if f.fromValue == COPY then
		name, err = Profiles.CreateCopy(f.name:GetText(), f.fromFor)
	elseif f.fromValue == Profiles.FROM_SPOOKIE then
		name, err = Profiles.CreateFromSpookie(f.name:GetText())
	else
		name, err = Profiles.Create(f.name:GetText(), f.fromValue)
	end
	if not name then
		f.error:SetText(err == "full" and Profiles.ERRORS.full[1] or "That profile could not be made.")
		f.error:SetTextColor(Style.Color("danger"))
		return
	end
	local done = f.onDone
	Popups.Close()
	if done then done(name) end
	return name
end

--------------------------------------------------------------------------------
-- Export
--------------------------------------------------------------------------------

local WHAT_ROW = 32 -- the Export popup's What row (This profile | Whole UI), when it is offered

-- The Export popup's parts placed for whether the What row shows.
local function LayoutExport(f, showWhat)
	local top = HEADER + 12 + (showWhat and WHAT_ROW or 0)
	f.whatLabel:SetShown(showWhat)
	f.what:SetShown(showWhat)
	f.hint:ClearAllPoints()
	f.hint:SetPoint("TOPLEFT", PAD, -top)
	f.field:ClearAllPoints()
	f.field:SetPoint("TOPLEFT", PAD, -(top + 16))
	f:SetHeight(top + 16 + FIELD_H + 8 + 28 + 22 + PAD)
end

local function BuildExport()
	local f = Shell("export", "Export")
	f.whatLabel = Label(f, "What", 12, "muted")
	f.whatLabel:SetPoint("TOPLEFT", PAD, -(HEADER + 12 + 4))
	f.what = Widgets.Segmented(f, { choices = {
		{ value = "profile", label = "This profile" }, { value = "whole", label = "Whole UI" },
	}, onChange = Guard(function(value) Popups.ExportFill(value) end) })
	f.what:SetPoint("TOPLEFT", PAD + 84, -(HEADER + 12))
	f.hint = Label(f, "Ctrl+C copies it  \194\183  anyone with SpookieUI can import it", 11, "muted")
	f.hint:SetPoint("TOPLEFT", PAD, -(HEADER + 12))
	f.field = StringField(f, WIDTH - PAD * 2)
	f.field:SetPoint("TOPLEFT", PAD, -(HEADER + 12 + 16))
	f.meta = Label(f, "", 11, "muted")
	f.meta:SetPoint("TOPLEFT", f.field, "BOTTOMLEFT", 0, -8)
	f.meta:SetWidth(WIDTH - PAD * 2)
	f.meta:SetWordWrap(true)
	f.close = Widgets.Button(f, "Close", function() Popups.Close() end)
	Footer(f, { f.close })
	f.whatLabel:Hide()
	f.what:Hide()
	local box = f.field.box
	-- Read only: anything typed puts the string back, selected.
	box:SetScript("OnTextChanged", function(self, user)
		if user and f.text and self:GetText() ~= f.text then
			self:SetText(f.text)
			self:HighlightText()
		end
	end)
	box:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnEscapePressed", function() Popups.Close() end)
	f.boxes = { box }
	f:SetHeight(HEADER + 12 + 16 + FIELD_H + 8 + 28 + 22 + PAD)
	return f
end

local function Plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

-- What a string holds, in one muted line.
function Popups.ExportMeta(info)
	if type(info) ~= "table" then return "" end
	local parts = { Plural(info.settings or 0, "setting") .. " on " .. Plural(#(info.pages or {}), "page") }
	if (info.points or 0) > 0 then parts[#parts + 1] = "positions of " .. Plural(info.points, "element") end
	parts[#parts + 1] = "SpookieUI " .. tostring(info.version or ns.VERSION)
	return table.concat(parts, "  \194\183  ")
end

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- "7 Oct" for a time stamp; nil without one.
function Popups.Day(stamp)
	stamp = tonumber(stamp)
	if not stamp or stamp <= 0 or not date then return nil end
	local ok, t = pcall(date, "*t", stamp)
	if not (ok and type(t) == "table") then return nil end
	return ("%d %s"):format(t.day or 1, MONTHS[t.month or 1] or "")
end

-- A UI package's string in one muted line: what it holds and its size.
local function PackageMeta(text, pkg, extra)
	local s = ns.Package.Summary(pkg)
	local parts = {}
	if s.has.settings then parts[#parts + 1] = "Settings" end
	if s.has.editMode then parts[#parts + 1] = #parts == 0 and "Layout" or "layout" end
	if s.has.bindings then parts[#parts + 1] = #parts == 0 and "Keybinds" or "keybinds" end
	if s.has.bars then parts[#parts + 1] = #parts == 0 and "Bars" or "bars" end
	if s.has.cdm and s.cdmLayouts > 0 then parts[#parts + 1] = "Cooldown Manager" end
	if s.has.macros then parts[#parts + 1] = #parts == 0 and "Macros" or "macros" end
	if s.has.cvars then parts[#parts + 1] = #parts == 0 and "Game settings" or "game settings" end
	local line = table.concat(parts, ", ")
	line = line .. ("  \194\183  %d KB"):format(math.max(1, math.ceil(#text / 1024)))
	if extra then line = line .. "  \194\183  " .. extra end
	return line
end

-- The Export popup's string for what it shows now: "profile" (f.name), "whole" (the whole UI now), "original".
function Popups.ExportFill(what)
	local f = built.export
	if not f then return end
	f.whatValue = what
	local text, err, meta
	if what == "whole" or what == "original" then
		local Package = ns.Package
		local pkg
		if what == "original" then pkg = ns.Original and ns.Original.Package() else
			pkg = Package.Snapshot("all")
			-- Everything, to take to another PC (the user, 2026-10-23: "..."): the system settings too (graphics, sound, frame rate; Data/SystemSettings.lua).
			local SYSTEM = ns.Data and ns.Data.SystemSettings
			if SYSTEM and SYSTEM.CVARS and Package.ReadSystem then
				local system = Package.ReadSystem(SYSTEM.CVARS)
				if next(system) then pkg.system = system end
			end
			-- and RestedXP Guides' settings, when RXP is on (the user, 2026-10-23: "...")
			local rxp = ns.Setup and ns.Setup.RXPProfile and ns.Setup.RXPProfile()
			if rxp then pkg.rxp = ns.Copy(rxp) end
		end
		if pkg then text, err = Package.Encode(pkg) else err = "none" end
		f.title:SetText(what == "original" and "Export Original UI" or "Export your whole UI")
		if text then
			local day = what == "original" and ns.Original and Popups.Day(ns.Original.Made())
			meta = PackageMeta(text, pkg, day and ("taken " .. day) or nil)
		end
	else
		local info
		text, info = Profiles.Export(f.name)
		f.title:SetText("Export " .. Profiles.SafeName(f.name))
		if text then meta = Popups.ExportMeta(info) else err = info end
	end
	f.text = text or ""
	f.field.box:SetText(f.text)
	if text then
		f.meta:SetText(meta or "")
		f.meta:SetTextColor(Style.Color("muted"))
	else
		local known = Profiles.ERRORS[err or "client"]
		f.meta:SetText(known and known[1] or "This could not be written as a string.")
		f.meta:SetTextColor(Style.Color("danger"))
	end
	f.field.box:SetFocus()
	f.field.box:HighlightText()
end

-- opts.what: "profile" (default: the profile, with This profile | Whole UI offered), "whole" (the same choice, on Whole
-- UI), "original" (Original UI alone, no choice).
function Popups.OpenExport(anchor, name, opts)
	local f = built.export or BuildExport()
	built.export = f
	opts = opts or {}
	local what = opts.what or "profile"
	f.name = Profiles.Exists(name) and name or Profiles.Active()
	local offered = what ~= "original" and ns.Package ~= nil
	LayoutExport(f, offered)
	if offered then f.what:SetValue(what == "whole" and "whole" or "profile") end
	Popups.ExportFill(what)
	Open(f, "export", anchor)
	f.field.box:SetFocus()
	f.field.box:HighlightText()
	return f
end

--------------------------------------------------------------------------------
-- Import
--------------------------------------------------------------------------------

local PREVIEW_TOP = HEADER + 12 + FIELD_H + 12

local function BuildImport()
	local f = Shell("import", "Import a profile")
	f.field = StringField(f, WIDTH - PAD * 2)
	f.field:SetPoint("TOPLEFT", PAD, -(HEADER + 12))
	local box = f.field.box
	box:SetMaxLetters(math.max(Profiles.MAX_TEXT, ns.Package and ns.Package.MAX_TEXT or 0) + 1) -- a longer paste is cut here and read as too long (a whole UI may be longer than a profile)
	f.placeholder = Label(f.field, "Paste a profile or a whole UI here (Ctrl+V)", 12, "faint")
	f.placeholder:SetPoint("TOPLEFT", 7, -6)
	-- The band for a string that is not a profile (in the preview's place).
	f.band = Widgets.Band(f, WIDTH - PAD * 2)
	f.band:SetPoint("TOPLEFT", PAD, -PREVIEW_TOP)
	f.band:Hide()
	-- The preview: what is inside, before anything changes.
	local preview = CreateFrame("Frame", nil, f)
	preview:SetPoint("TOPLEFT", PAD, -PREVIEW_TOP)
	preview:SetSize(WIDTH - PAD * 2, 10)
	preview:SetClipsChildren(true)
	local rule = Style.Solid(preview, "BORDER", "line")
	rule:SetPoint("TOPLEFT")
	rule:SetPoint("TOPRIGHT")
	rule:SetHeight(1)
	preview.content = CreateFrame("Frame", nil, preview)
	preview.content:SetPoint("TOPLEFT")
	preview.content:SetSize(WIDTH - PAD * 2, 10)
	local c = preview.content
	preview.name = Label(c, "", 14, "text")
	preview.name:SetPoint("TOPLEFT", 0, -12)
	preview.name:SetWidth(WIDTH - PAD * 2)
	preview.name:SetWordWrap(false)
	preview.meta = Label(c, "", 11, "muted")
	preview.meta:SetPoint("TOPLEFT", preview.name, "BOTTOMLEFT", 0, -4)
	preview.meta:SetWidth(WIDTH - PAD * 2)
	preview.meta:SetWordWrap(true)
	preview.pages = Label(c, "", 12, "text")
	preview.pages:SetPoint("TOPLEFT", preview.meta, "BOTTOMLEFT", 0, -10)
	preview.pages:SetWidth(WIDTH - PAD * 2)
	preview.pages:SetWordWrap(true)
	preview.note = Widgets.Band(c, WIDTH - PAD * 2)
	preview.note.detail:SetWordWrap(true)
	preview.note:Hide()
	preview.nameLabel = Label(c, "Name", 12, "muted")
	preview.nameField = Field(c, WIDTH - PAD * 2 - 84)
	preview.hint = Label(c, "Loads as a new profile on this character; the others stay as they are.", 11, "muted")
	-- A whole UI (a UI package): also its layout, keys, bars and macros - unticked, a reload when ticked.
	preview.apply = Widgets.Checkbox(c, { onChange = function(value) f.applyAll = value and true or false end })
	preview.applyLabel = Label(c, "Also apply layout, keys, bars, macros and game settings", 12, "text")
	preview.applyNote = Label(c, "", 11, "muted")
	preview.apply:Hide()
	preview.applyLabel:Hide()
	preview.applyNote:Hide()
	preview:Hide()
	f.preview = preview
	f.import, f.cancel = Answers(f, "Import", Guard(function() Popups.ImportNow() end), "Cancel", function() Popups.Close() end)
	f.boxes = { box, preview.nameField }
	box:SetScript("OnEscapePressed", function() Popups.Close() end)
	preview.nameField:SetScript("OnEscapePressed", function() Popups.Close() end)
	preview.nameField:SetScript("OnEnterPressed", Guard(function() Popups.ImportNow() end))
	-- One decode per frame however fast the text changes (a paste fires several changes).
	local DecodeSoon = ns.Debounce(0, Guard(function()
		if f:IsShown() then Popups.ImportText(box:GetText()) end
	end))
	box:SetScript("OnTextChanged", function(self)
		f.placeholder:SetShown(self:GetText() == "")
		DecodeSoon()
	end)
	return f
end

local CLOSED_HEIGHT = PREVIEW_TOP + 22 + PAD -- the field, the footer

-- Lays the preview's parts under each other and returns its height.
local function LayoutPreview(f, result)
	local p = f.preview
	local note = f.isPackage and ns.Package.Note(f.report) or Profiles.ImportNote(result)
	local y = 12 + (p.name:GetStringHeight() or 14) + 4 + (p.meta:GetStringHeight() or 12) + 10 + (p.pages:GetStringHeight() or 14) + 12
	p.note:ClearAllPoints()
	if note then
		p.note:Set(note, nil, "attention")
		p.note.title:SetWidth(WIDTH - PAD * 2 - 24)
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
	p.apply:SetShown(f.isPackage and true or false)
	p.applyLabel:SetShown(f.isPackage and true or false)
	p.applyNote:SetShown(f.isPackage and true or false)
	if f.isPackage then
		y = y + 4
		p.apply:ClearAllPoints()
		p.apply:SetPoint("TOPLEFT", 0, -y)
		p.applyLabel:ClearAllPoints()
		p.applyLabel:SetPoint("LEFT", p.apply, "RIGHT", 10, 0)
		y = y + 14 + 6
		p.applyNote:ClearAllPoints()
		p.applyNote:SetPoint("TOPLEFT", 24, -y)
		y = y + 14 + 6
	end
	p.content:SetHeight(y)
	return y
end

-- A pasted whole UI (a UI package) in the import preview: what it holds, the apply box, the name it lands under.
local function PackagePreview(f, pkg)
	local p = f.preview
	local s = ns.Package.Summary(pkg)
	p.name:SetText("A whole UI")
	local meta = { "SpookieUI " .. tostring(pkg.ver) }
	if s.class and ns.BarSets then meta[#meta + 1] = ns.BarSets.ClassName(s.class) end
	if s.has.settings then meta[#meta + 1] = Plural(s.settings, "setting") end
	p.meta:SetText(table.concat(meta, "  \194\183  "))
	local holds = {}
	if s.has.editMode then holds[#holds + 1] = "Layout" end
	if s.has.emSettings then holds[#holds + 1] = Plural(s.emSettings, "Edit Mode frame") .. " (settings only)" end
	if s.has.bindings then holds[#holds + 1] = Plural(s.keys, "key binding") end
	if s.has.bars then holds[#holds + 1] = Plural(s.slots, "bar slot") end
	if s.has.cdm and s.cdmLayouts > 0 then holds[#holds + 1] = ("Cooldown Manager (%s)"):format(Plural(s.cdm, "spell")) end
	if s.has.macros then holds[#holds + 1] = Plural(s.macros, "macro") end
	if s.has.cvars then holds[#holds + 1] = Plural(s.cvars, "game setting") end
	if s.has.system then holds[#holds + 1] = "graphics and sound" end
	if s.has.rxp then holds[#holds + 1] = "the leveling guide" end
	p.pages:SetText(#holds > 0 and table.concat(holds, ", ") or "Settings only.")
	-- A Cooldown Manager part counts only for this class (another class's is never written).
	local outside = s.has.editMode or s.has.emSettings or s.has.bindings or s.has.bars or s.has.macros or s.has.cvars or s.has.system or s.has.rxp
		or (s.has.cdm and s.cdmLayouts > 0 and ns.CDM ~= nil and ns.CDM.SameClass(pkg.cdm))
	local fight = InCombatLockdown()
	p.apply:SetValue(f.applyAll and outside and not fight)
	p.apply:SetEnabled(outside and not fight)
	p.applyLabel:SetTextColor(Style.Color((outside and not fight) and "text" or "faint"))
	p.applyNote:SetText(fight and "After combat" or not outside and "Nothing outside SpookieUI in it" or "Ticked: written in this click, then the interface reloads")
	p.applyNote:SetTextColor(Style.Color(fight and "attention" or "muted"))
	p.hint:SetText(s.has.settings and "The settings load as a new profile on this character; the others stay as they are." or "No SpookieUI settings in it.")
end

-- The popup's height: the field, the preview or band, the footer; tweened when it changes (unfold 280 ms).
local function Resize(f, previewHeight, instant)
	local target = CLOSED_HEIGHT + (previewHeight > 0 and previewHeight + 12 or 0)
	local from = f:GetHeight() or target
	local fromPreview = f.preview:GetHeight() or 0
	if instant or math.abs(from - target) < 0.5 then
		Motion.Stop(f, "unfold")
		f:SetHeight(target)
		f.preview:SetHeight(math.max(0.001, previewHeight))
		return
	end
	Motion.Run(f, "unfold", 0.28, 0, function(p)
		f:SetHeight(from + (target - from) * p)
		f.preview:SetHeight(math.max(0.001, fromPreview + (previewHeight - fromPreview) * p))
	end, nil, Motion.EaseOut)
end

local function PreviewMeta(result)
	local parts = { "SpookieUI " .. tostring(result.ver), result.base == "spookie" and "from Spookie's setup" or "from the neutral setup",
		Plural(result.settings or 0, "setting") }
	if (result.points or 0) > 0 then parts[#parts + 1] = "positions of " .. Plural(result.points, "element") end
	return table.concat(parts, "  \194\183  ")
end

local function PagesLine(pages)
	if #pages == 0 then return "Nothing differs from that setup." end
	if #pages <= 8 then return table.concat(pages, ", ") end
	local first = {}
	for i = 1, 7 do first[i] = pages[i] end
	return table.concat(first, ", ") .. (" and %d more"):format(#pages - 7)
end

-- The field's text read again (the coalesced decode, the harness): the band or the preview in place.
function Popups.ImportText(text)
	local f = built.import
	if not f then return end
	local result, err
	local trimmed = type(text) == "string" and #text <= (ns.Package and ns.Package.MAX_TEXT or 0) and text:gsub("%s+", "") or ""
	f.isPackage, f.pkg, f.report = false, nil, nil
	if ns.Package and trimmed:match("^!SUI%-UI%d+!") then
		-- A whole UI: read with the package's checks; its settings land as a profile like any import.
		local pkg, report = ns.Package.Decode(trimmed)
		if pkg then
			f.isPackage, f.pkg, f.report = true, pkg, report
			f.applyAll = true -- a whole UI comes in whole unless unticked (the user, 2026-10-23)
			local s = pkg.settings
			result = { base = s and s.base or "neutral", modules = s and s.modules or {}, ver = pkg.ver, name = "Imported UI", unknown = 0, invalid = 0, leftOut = {} }
			local info = Profiles.Describe(result.modules)
			result.settings, result.points, result.pages = info.settings, info.points, info.pages
		else
			err = report
			if ns.Package.ERRORS[err or ""] then
				f.result = nil
				f.preview:Hide()
				f.previewShown = false
				local info = ns.Package.ERRORS[err]
				f.band:Set(info[1], nil, info[2])
				f.band:Show()
				Resize(f, f.band:GetHeight() or 28)
				SetUsable(f.import, false)
				return nil, err
			end
		end
	else
		result, err = Profiles.Decode(text)
	end
	f.result = result
	if not result then
		f.preview:Hide()
		Motion.Stop(f.preview.content, "fade")
		f.previewShown = false
		local info = err and Profiles.ERRORS[err]
		if info then
			f.band:Set(info[1], nil, info[2])
			f.band:Show()
			Resize(f, f.band:GetHeight() or 28)
		else
			f.band:Hide()
			Resize(f, 0)
		end
		SetUsable(f.import, false)
		return nil, err
	end
	f.band:Hide()
	local p = f.preview
	p.name:SetText(Profiles.SafeName(result.name))
	p.meta:SetText(PreviewMeta(result))
	p.pages:SetText(PagesLine(result.pages or {}))
	p.hint:SetText("Loads as a new profile on this character; the others stay as they are.")
	if f.isPackage then PackagePreview(f, f.pkg) end
	-- The name prefilled (deduped) when the string changed its own name; a name the player typed stays.
	if not f.nameTyped or f.lastName ~= result.name then
		p.nameField:SetText(Profiles.UniqueName(result.name))
		f.nameTyped = false
	end
	f.lastName = result.name
	local height = LayoutPreview(f, result)
	SetUsable(f.import, true)
	if not f.previewShown then
		-- Unfold: the height first, the content after 60 ms.
		f.previewShown = true
		p:Show()
		p.content:SetAlpha(0)
		Resize(f, height)
		Motion.Run(p.content, "fade", 0.2, 0.06, function(q) p.content:SetAlpha(q) end, nil, Motion.EaseOut)
	else
		Resize(f, height, true) -- retyping redraws in place
		p.content:SetAlpha(1)
	end
	return result
end

function Popups.OpenImport(anchor, opts)
	local f = built.import or BuildImport()
	built.import = f
	opts = opts or {}
	f.onDone = opts.onDone
	f.result, f.previewShown, f.nameTyped, f.lastName = nil, false, false, nil
	f.isPackage, f.pkg, f.report, f.applyAll = false, nil, nil, false
	f.band:Hide()
	f.preview:Hide()
	f:SetHeight(CLOSED_HEIGHT)
	f.preview:SetHeight(0.001)
	SetUsable(f.import, false)
	f.field.box:SetText("")
	f.placeholder:Show()
	f.preview.nameField:SetScript("OnTextChanged", function(_, user) if user then f.nameTyped = true end end)
	Open(f, "import", anchor)
	f.field.box:SetFocus()
	return f
end

function Popups.ImportNow()
	local f = built.import
	if not (f and current and current.frame == f and f.result) then return end
	if f.isPackage then return Popups.ImportPackageNow() end
	local name, err = Profiles.Import(f.result, f.preview.nameField:GetText())
	if not name then
		local info = Profiles.ERRORS[err or "foreign"]
		f.band:Set(info and info[1] or "This profile could not be imported.", nil, "danger")
		f.band:Show()
		return
	end
	local done = f.onDone
	Popups.Close()
	if done then done(name) end
	return name
end

-- A whole UI: its settings as a new profile (when it has any); ticked, its layout, keys, bars, macros and game settings
-- written in this click and the interface reloaded (Package.ApplyAndReload). The caller's onDone switches (the Profiles page).
function Popups.ImportPackageNow()
	local f = built.import
	if not (f and f.isPackage and f.pkg) then return end
	local pkg = f.pkg
	local applying = f.applyAll and not InCombatLockdown()
	local why = applying and ns.Package.Blocked()
	if why then
		f.band:Set(ns.Package.REASONS[why] or "Not now.", nil, "attention")
		f.band:Show()
		return
	end
	local name
	if pkg.settings then
		local err
		name, err = Profiles.Import(f.result, f.preview.nameField:GetText())
		if not name then
			local info = Profiles.ERRORS[err or "foreign"]
			f.band:Set(info and info[1] or "This UI could not be imported.", nil, "danger")
			f.band:Show()
			return
		end
	elseif not applying then
		f.band:Set("No SpookieUI settings in it: tick the box to apply the rest.", nil, "attention")
		f.band:Show()
		return
	end
	local done = f.onDone
	Popups.Close(true)
	if done and name then done(name) end
	if applying then
		-- RestedXP Guides' settings first, saved by the reload (UI/Setup.lua ApplyRXP)
		local rxp = pkg.rxp and ns.Setup and ns.Setup.ApplyRXP and ns.Setup.ApplyRXP(pkg.rxp) or 0
		ns.Package.ApplyAndReload(pkg, { editMode = true, emSettings = true, bindings = true, bars = true, macros = true, cvars = true, cdm = true, system = pkg.system and true or nil }, "spookie", "Imported UI", rxp > 0 and { rxp = rxp } or nil)
	end
	return name
end

--------------------------------------------------------------------------------
-- Restore (Original UI): the parts as the setup groups them (Original.GROUPS), all ticked; one default button that
-- restores and reloads (0.99.18, the user 2026-10-23: "...")
--------------------------------------------------------------------------------

local RESTORE_ROW = 24

local function BuildRestore()
	local f = Shell("restore", "Back to your old UI")
	f.rows = {}
	local Original = ns.Original
	for index, group in ipairs(Original.GROUPS) do
		local y = HEADER + 12 + (index - 1) * RESTORE_ROW
		local row = {}
		row.box = Widgets.Checkbox(f, { onChange = function(value) f.ticked[group.key] = value and true or false Popups.RestoreRefresh() end })
		row.box:SetPoint("TOPLEFT", PAD, -(y + 2))
		row.label = Label(f, group.label, 12, "text")
		row.label:SetPoint("TOPLEFT", PAD + 24, -(y + 3))
		row.note = Label(f, "", 11, "muted")
		row.note:SetPoint("TOPRIGHT", -PAD, -(y + 4))
		row.note:SetJustifyH("RIGHT")
		f.rows[group.key] = row
	end
	local textY = HEADER + 12 + #Original.GROUPS * RESTORE_ROW + 8
	f.kept = Label(f, "Your profile stays. Untick what to keep as it is.", 11, "muted")
	f.kept:SetPoint("TOPLEFT", PAD, -textY)
	f.why = Label(f, "", 11, "attention")
	f.why:SetPoint("TOPLEFT", PAD, -(textY + 18))
	f.restore, f.cancel = Answers(f, "Restore and reload", Guard(function() Popups.RestoreNow() end), "Cancel", function() Popups.Close() end)
	f:SetHeight(textY + 18 + 14 + 16 + 22 + PAD)
	f.ticked = {}
	return f
end

-- What Original UI holds for a part ({ text, usable }): Keybinds and System settings only when it kept them.
local function GroupNote(pkg, key)
	if key == "bindings" then return pkg and pkg.bindings and { "", true } or { "not saved", false } end
	if key == "system" then return pkg and pkg.system and next(pkg.system) and { "", true } or { "not changed", false } end
	if key == "rxp" then
		if not (ns.Setup and ns.Setup.RXPProfile and ns.Setup.RXPProfile()) then return { "RXP is off", false } end
		return ns.Original.RXP() and { "", true } or { "not saved", false }
	end
	return { "", pkg ~= nil }
end

-- The parts as they can be ticked now, the button for combat and an empty choice.
function Popups.RestoreRefresh()
	local f = built.restore
	if not f then return end
	local any = false
	for _, group in ipairs(ns.Original.GROUPS) do
		local row, note = f.rows[group.key], f.notes and f.notes[group.key] or { "", false }
		local usable = note[2] and true or false
		if not usable then f.ticked[group.key] = false end
		row.box:SetValue(f.ticked[group.key])
		row.box:SetEnabled(usable)
		row.label:SetTextColor(Style.Color(usable and "text" or "faint"))
		row.note:SetText(note[1] or "")
		if f.ticked[group.key] then any = true end
	end
	local fight = InCombatLockdown()
	f.why:SetText(fight and "After combat" or (not any and "Tick what to restore") or "")
	SetUsable(f.restore, any and not fight)
end

function Popups.OpenRestore(anchor)
	local f = built.restore or BuildRestore()
	built.restore = f
	local pkg = ns.Original.Package()
	f.notes, f.ticked = {}, {}
	for _, group in ipairs(ns.Original.GROUPS) do
		f.notes[group.key] = GroupNote(pkg, group.key)
		f.ticked[group.key] = f.notes[group.key][2] and true or false
	end
	Popups.RestoreRefresh()
	Open(f, "restore", anchor)
	return f
end

-- Restore and reload: inside this click (Original.RestoreGroups).
function Popups.RestoreNow()
	local f = built.restore
	if not (f and current and current.frame == f) then return end
	local result, why = ns.Original.RestoreGroups(f.ticked)
	if not result then
		f.why:SetText(why == "none" and "Nothing saved to restore" or why == "nothing" and "Tick what to restore" or ns.Package.REASONS[why] or "Not now")
		return
	end
	if result.settingsSkipped and not result.reloaded then
		f.why:SetText(result.settingsSkipped == "full" and "Settings not restored: 50 profiles, delete one" or "Settings not restored")
		return result
	end
	Popups.Close()
	return result
end

-- The built popups (the self-test and the harness).
function Popups.Frames() return built end

-- The same parts for another page's own-window popups (Action bars > Bar sets, UI/BarSetsPage.lua): the same look, the
-- same place under the opening button, the same motion, and still one popup open at a time.
Popups.Shell, Popups.Open, Popups.Footer, Popups.StringField, Popups.Label = Shell, Open, Footer, StringField, Label
Popups.Answers = Answers
Popups.WIDTH, Popups.HEADER, Popups.PAD, Popups.FIELD_H = WIDTH, HEADER, PAD, FIELD_H
