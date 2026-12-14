-- The class colour windows (Unit frames > Frames): each class's own colours, one window per set, both made from this
-- file's one window (New, with a spec from WINDOWS below):
--   Name boxes > Class colors > Edit (report 2026-10-17 16:33, docs/mockups/namebox-class-colors): ns.NameBoxColors,
--     "Name box colors": Color, Opacity 0-100 %, Saturation -100..100 (Look.ClassBoxKey).
--   Health bars > Class colors > Edit (report 2026-10-21: some class colours too bright on the bars):
--     ns.HealthClassColors, "Health bar colors": Color, Brightness -50..50 (Look.ClassHealthKey); the bars' own
--     Brightness and Saturation go on top, as on the live bars.
--   NPC name boxes > Reaction colors > Edit (report 2026-10-21: "a separate option for NPCs and players"):
--     ns.NpcNameBoxColors, "NPC name box colors": the name boxes' three settings for Friendly, Neutral, Hostile and
--     Tapped (Look.NpcBoxKey); a colour "" is the reaction's (the health bars' Friendly / Neutral / Hostile, grey).
-- An own-window popup 360 x 404 in UI/ProfilePopups.lua's look, place and motion (the NPCs' one shorter: four rows).
--   Preview  328 x 88: a target frame with a player of the picked class, or an NPC of the picked reaction, drawn with
--            the draft (Preview.lua DrawOne / DrawOneNpc).
--   List     the nine classes (or four reactions), 22 a row: a dot when changed, the colour in the set, the name, "You"
--            after your class. The picked row on field with a 2-unit accent edge that slides between rows (140 ms
--            ease-out); under the pointer panelHi. Right-click resets that row (the game's colour).
--   Editor   the class as a heading with "N changed · Reset", Color (Blizzard's picker) with Reset, then the set's
--            sliders, 36 apart.
--   Footer   Cancel, Apply (grey until the draft differs from what is saved).
-- The draft: edits change the preview and the list only; the game's frames change on Apply. Cancel, x, another page
-- or the options window closing (Esc) throw it away. A colour is "rrggbb", "" for the class colour.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("unitFrames")
local MODULE_ID = "unitFrames"

local WIDTH, HEADER, PAD = 360, 34, 16
local PREVIEW_H, ROW_H, LIST_W, LABEL_W = 88, 22, 120, 70
local DOT_FILE = Style.MEDIA .. "Map\\Dot.png"

local function Look() return ns.UnitFrameLook end
local function Popups() return ns.ProfilePopups end
local function Saved() return ns.GetDB(MODULE_ID) or {} end
-- The defaults the window's dots and Reset use (ns.ResetDefaults: the game's colours).
local function Default(key)
	local def = ns.modules[MODULE_ID]
	local defaults = def and (ns.ResetDefaults and ns.ResetDefaults(def) or def.defaults)
	return defaults and defaults[key]
end

-- A class's colour as the game knows it.
local function BaseColour(class) return ns.ClassColor(class, 1, 1, 1) end

local function ClassLabel(class)
	local names = LOCALIZED_CLASS_NAMES_MALE
	local name = type(names) == "table" and names[class]
	return type(name) == "string" and name or Look().BOX_CLASS_NAME[class]
end

-- The classes' windows: the nine classes, yours marked and picked first, a player of the class in the preview.
local function Classes() return Look().BOX_CLASSES end
local function MyClass()
	local _, mine = UnitClass("player")
	return mine
end
local function DrawClass(holder, class, settings) ns.UnitFramePreview.DrawOne(holder, class, settings, ClassLabel(class)) end

-- The three sets. kind: the popup's kind; parts: every setting of a row (Color first); sliders: { part, label, min,
-- max, the value when unset }; Key(item, part): the setting; Swatch(settings, item): the list's colour and its alpha
-- (the row's own settings only, as the name boxes' list always showed; the preview has the bars' Brightness too).
-- Items(): the rows (class files, reactions); Label(item); Base(settings, item): the colour "" stands for; Mine(): the
-- row marked "You" and picked first (nil: none); Draw(preview, item, settings): the preview.
local NAME_BOX_PARTS = { "Color", "Opacity", "Saturation" }
local NAME_BOX_SLIDERS = { { "Opacity", "Opacity", 0, 100, 100 }, { "Saturation", "Saturation", -100, 100, 0 } }
local WINDOWS = {
	nameBoxes = {
		kind = "nameBoxColors", title = "Name box colors", parts = NAME_BOX_PARTS, sliders = NAME_BOX_SLIDERS,
		Key = function(class, part) return Look().ClassBoxKey(class, part) end,
		Swatch = function(settings, class)
			local r, g, b, opacity = Look().ClassTune(settings, class, BaseColour(class))
			return r, g, b, 0.25 + 0.75 * opacity
		end,
		Items = Classes, Label = ClassLabel, Base = function(_, class) return BaseColour(class) end, Mine = MyClass, Draw = DrawClass,
	},
	health = {
		kind = "healthClassColors", title = "Health bar colors", parts = { "Color", "Brightness" },
		sliders = { { "Brightness", "Brightness", -50, 50, 0 } },
		Key = function(class, part) return Look().ClassHealthKey(class, part) end,
		Swatch = function(settings, class)
			local r, g, b = Look().ClassHealth(settings, class, BaseColour(class))
			return r, g, b, 1
		end,
		Items = Classes, Label = ClassLabel, Base = function(_, class) return BaseColour(class) end, Mine = MyClass, Draw = DrawClass,
	},
	-- the NPCs' name boxes: a reaction's colour is the health bars' (or the draft's) Friendly / Neutral / Hostile, grey
	npcBoxes = {
		kind = "npcNameBoxColors", title = "NPC name box colors", parts = NAME_BOX_PARTS, sliders = NAME_BOX_SLIDERS,
		Key = function(reaction, part) return Look().NpcBoxKey(reaction, part) end,
		Swatch = function(settings, reaction)
			local r, g, b, opacity = Look().NpcTune(settings, reaction)
			return r, g, b, 0.25 + 0.75 * opacity
		end,
		Items = function() return Look().NPC_REACTIONS end,
		Label = function(reaction) return Look().NPC_REACTION_LABEL[reaction] or reaction end,
		Base = function(settings, reaction) return Look().ReactionBase(settings, reaction) end,
		Mine = function() end,
		Draw = function(holder, reaction, settings) ns.UnitFramePreview.DrawOneNpc(holder, reaction, settings) end,
	},
}

-- One window for a set (a spec from WINDOWS): its own draft, its own picked class, built on first open. Not indented,
-- to keep the history of the name boxes' window (this file's first version) readable.
local function New(spec)
local W = {}
local f -- the window, built on first open
local draft = {} -- setting key -> value (nil: as saved)
local picked -- the class file being edited

-- The settings with the draft over them.
local view = setmetatable({}, { __index = function(_, key)
	local value = draft[key]
	if value ~= nil then return value end
	return Saved()[key]
end })

local function Key(class, part) return spec.Key(class, part) end
local function Value(class, part) return view[Key(class, part)] end
local function Changes(class)
	local n = 0
	for _, part in ipairs(spec.parts) do
		if not ns.Same(view[Key(class, part)], Default(Key(class, part))) then n = n + 1 end
	end
	return n
end
local function Dirty()
	local saved = Saved()
	for key, value in pairs(draft) do
		if not ns.Same(value, saved[key]) then return true end
	end
	return false
end

local function ResetClass(class)
	for _, part in ipairs(spec.parts) do draft[Key(class, part)] = Default(Key(class, part)) end
end

-- The colour in the draft (its own, or the class's / reaction's).
local function Colour(class)
	local r, g, b = Look().FromHex(Value(class, "Color"))
	if r then return r, g, b end
	return spec.Base(view, class)
end
-- A picked colour into the draft: "" when it is the class's / reaction's colour (within a step of 1/255).
local function SetColour(class, r, g, b)
	local br, bg, bb = spec.Base(view, class)
	local same = math.abs(r - br) < 1 / 255 and math.abs(g - bg) < 1 / 255 and math.abs(b - bb) < 1 / 255
	draft[Key(class, "Color")] = same and "" or Look().ToHex(r, g, b)
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- The picked row's band: slid from where it is (140 ms ease-out), at once with Reduce motion or on the first draw.
local function PlaceSelection(animate)
	local index = 1
	for i, row in ipairs(f.rows) do if row.class == picked then index = i end end
	local to = -(index - 1) * ROW_H
	local function At(y)
		f.sel:ClearAllPoints()
		f.sel:SetPoint("TOPLEFT", f.list, "TOPLEFT", 0, y)
		f.selY = y
	end
	Motion.Stop(f.sel, "slide")
	if not animate or Motion.reduced or f.selY == nil then At(to) return end
	local from = f.selY
	Motion.Run(f.sel, "slide", 0.14, 0, function(p) At(from + (to - from) * p) end, nil, Motion.EaseOut)
end

local function DrawList()
	local mine = spec.Mine()
	for _, row in ipairs(f.rows) do
		local class = row.class
		row.swatch:SetColorTexture(spec.Swatch(view, class))
		row.dot:SetShown(Changes(class) > 0)
		row.you:SetShown(mine ~= nil and class == mine)
		row.hoverFill:SetShown(row.hover and class ~= picked)
		row.name:SetTextColor(Style.Color(class == picked and "text" or "muted"))
	end
end

local function DrawEditor()
	local class = picked
	f.head:SetText(spec.Label(class))
	local changed = Changes(class)
	f.headMeta:SetText(changed > 0 and (changed .. " changed · Reset") or "")
	f.headReset:SetShown(changed > 0)
	f.swatch.fill:SetColorTexture(Colour(class))
	Popups().SetUsable(f.colorReset, (Value(class, "Color") or "") ~= "")
	for _, slider in ipairs(f.sliders) do slider:SetValue(Value(class, slider.part) or slider.unset) end
end

local function Refresh()
	if not (f and picked) then return end
	DrawList()
	DrawEditor()
	if ns.UnitFramePreview then spec.Draw(f.preview, picked, view) end
	Popups().SetUsable(f.apply, Dirty())
end
W.Refresh = Refresh

local function Pick(class, animate)
	picked = class
	if f then PlaceSelection(animate) end
	Refresh()
end

-- Blizzard's colour picker for the picked class. Opening it reports its first colour (SetColorRGB fires swatchFunc):
-- ignored, so opening alone changes nothing. A cancel comes from Cancel and from any click outside the picker
-- (GLOBAL_MOUSE_DOWN): a click on this window keeps the colour (Apply right after a pick), anything else puts back
-- what the draft held before.
local function OpenPicker()
	if not (ColorPickerFrame and ColorPickerFrame.SetupColorPickerAndShow) then return end
	local class, key = picked, Key(picked, "Color")
	local before = draft[key] -- nil (as saved) included
	local r, g, b = Colour(class)
	local opening = true
	ns.Widgets.OpenColorPicker({ -- over our windows (Widgets.lua)
		r = r, g = g, b = b,
		hasOpacity = false,
		swatchFunc = Guard(function()
			if opening or picked ~= class then return end
			SetColour(class, ColorPickerFrame:GetColorRGB())
			Refresh()
		end),
		cancelFunc = Guard(function()
			if f and f:IsShown() and f:IsMouseOver() then return end
			draft[key] = before
			Refresh()
		end),
	})
	opening = false
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function Row(parent, class, index)
	local row = CreateFrame("Button", nil, parent)
	row.class = class
	row:SetSize(LIST_W, ROW_H)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_H)
	row:SetFrameLevel(parent:GetFrameLevel() + 2)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.hoverFill = Style.Solid(row, "BACKGROUND", "panelHi")
	row.hoverFill:SetAllPoints()
	row.hoverFill:Hide()
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetSize(4, 4)
	row.dot:SetPoint("CENTER", row, "LEFT", 6, 0)
	row.dot:SetTexture(DOT_FILE)
	row.dot:SetVertexColor(Style.Color("accent"))
	row.swatch = row:CreateTexture(nil, "ARTWORK")
	row.swatch:SetSize(12, 12)
	row.swatch:SetPoint("LEFT", 12, 0)
	row.name = Style.Text(row, 12, "muted")
	row.name:SetPoint("LEFT", row.swatch, "RIGHT", 8, 0)
	row.name:SetText(spec.Label(class))
	row.you = Style.Text(row, 11, "muted")
	row.you:SetPoint("RIGHT", -6, 0)
	row.you:SetText("You")
	row:SetScript("OnEnter", function(self) self.hover = true DrawList() end)
	row:SetScript("OnLeave", function(self) self.hover = false DrawList() end)
	row:SetScript("OnClick", Guard(function(self, button)
		if button == "RightButton" then ResetClass(self.class) end
		Pick(self.class, true)
	end))
	return row
end

-- A label on one editor line, y from the editor's top.
local function Line(editor, text, y)
	local label = Style.Text(editor, 12, "muted")
	label:SetJustifyH("LEFT")
	label:SetPoint("TOPLEFT", 0, -(y + 4))
	label:SetText(text)
	return label
end

local function Build()
	local P = Popups()
	f = P.Shell(spec.kind, spec.title)
	f.preview = ns.UnitFramePreview.BuildOne(f)
	f.preview:SetPoint("TOPLEFT", PAD, -(HEADER + PAD))
	f.preview:SetSize(WIDTH - PAD * 2, PREVIEW_H)
	Style.Solid(f.preview, "BACKGROUND", "field"):SetAllPoints()

	local top = HEADER + PAD + PREVIEW_H + 12
	local items = spec.Items()
	-- the body: the list, or the editor's Color line and sliders where the list is shorter (the NPCs' four rows)
	local body = math.max(ROW_H * #items, 66 + 36 * #spec.sliders)
	f.list = CreateFrame("Frame", nil, f)
	f.list:SetPoint("TOPLEFT", PAD, -top)
	f.list:SetSize(LIST_W, ROW_H * #items)
	-- the picked row's band: field with a 2-unit accent edge, one for the list, slid between rows
	f.sel = CreateFrame("Frame", nil, f.list)
	f.sel:SetSize(LIST_W, ROW_H)
	Style.Solid(f.sel, "BACKGROUND", "field"):SetAllPoints()
	local edge = Style.Solid(f.sel, "BORDER", "accent")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)
	f.rows = {}
	for index, item in ipairs(items) do f.rows[index] = Row(f.list, item, index) end

	local editor = CreateFrame("Frame", nil, f)
	local ex = PAD + LIST_W + 16
	local ew = WIDTH - ex - PAD
	editor:SetPoint("TOPLEFT", ex, -top)
	editor:SetSize(ew, body)
	f.head = Style.Text(editor, 12, "heading")
	f.head:SetPoint("TOPLEFT", 0, -4)
	f.headMeta = Style.Text(editor, 11, "muted")
	f.headMeta:SetPoint("TOPRIGHT", 0, -5)
	local rule = Style.Solid(editor, "BORDER", "line")
	rule:SetHeight(1)
	rule:SetPoint("TOPLEFT", 0, -22)
	rule:SetPoint("TOPRIGHT", 0, -22)
	f.headReset = CreateFrame("Button", nil, editor)
	f.headReset:SetAllPoints(f.headMeta)
	f.headReset:SetScript("OnClick", Guard(function() ResetClass(picked) Refresh() end))
	f.headReset:SetScript("OnEnter", function() f.headMeta:SetTextColor(Style.Color("text")) end)
	f.headReset:SetScript("OnLeave", function() f.headMeta:SetTextColor(Style.Color("muted")) end)

	Line(editor, "Color", 30)
	f.swatch = CreateFrame("Button", nil, editor)
	f.swatch:SetSize(24, 14)
	f.swatch:SetPoint("TOPLEFT", LABEL_W, -34)
	f.swatch.fill = f.swatch:CreateTexture(nil, "ARTWORK")
	f.swatch.fill:SetAllPoints()
	Style.Border(f.swatch, "line", "OVERLAY")
	-- right-click: the part back to its default (the game's colour), as a row's right-click in the options window
	-- (the user, 2026-10-23: "...")
	f.swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	f.swatch:SetScript("OnClick", Guard(function(_, mouseButton)
		if mouseButton ~= "RightButton" then OpenPicker() return end
		if not picked then return end
		draft[Key(picked, "Color")] = Default(Key(picked, "Color")) or ""
		Refresh()
	end))
	f.colorReset = Widgets.Button(editor, "Reset", Guard(function()
		draft[Key(picked, "Color")] = ""
		Refresh()
	end))
	f.colorReset:SetHeight(20)
	f.colorReset:SetPoint("LEFT", f.swatch, "RIGHT", 8, 0)

	-- the set's sliders, the first at 66, 36 apart
	f.sliders = {}
	for index, s in ipairs(spec.sliders) do
		local part, y = s[1], 66 + (index - 1) * 36
		Line(editor, s[2], y)
		local slider = Widgets.Slider(editor, { min = s[3], max = s[4], step = 5, onChange = Guard(function(value)
			if not picked then return end
			draft[Key(picked, part)] = value
			Refresh()
		end), onReset = Guard(function()
			if not picked then return end
			local default = Default(Key(picked, part))
			draft[Key(picked, part)] = default == nil and s[5] or default
			Refresh()
		end) })
		slider:SetTrackWidth(ew - LABEL_W - 46)
		slider:SetPoint("TOPLEFT", LABEL_W, -(y + 2))
		slider.part, slider.unset = part, s[5]
		f.sliders[index] = slider
		f[part:lower()] = slider -- f.opacity, f.saturation, f.brightness
	end

	f.apply, f.cancel = P.Answers(f, "Apply", Guard(function() ns.ByPlayer(W.Apply) end), "Cancel", function() P.Close() end)
	f:SetHeight(top + body + PAD + 24 + PAD)
	-- Closed by any road (Cancel, x, another popup, the options window hiding with Esc): the draft goes, and a window
	-- hidden with its parent is closed for good, so it is not back with stale numbers when the options open again.
	f:HookScript("OnHide", function(self)
		wipe(draft)
		if Popups().Current() == self then Popups().Close(true) end
	end)
	-- Another page or tab: the Edit button is out of sight, the window goes with it.
	f:HookScript("OnUpdate", function(self)
		if self.anchor and not self.anchor:IsVisible() and Popups().Current() == self then Popups().Close(true) end
	end)
	return f
end

--------------------------------------------------------------------------------
-- Open, Apply
--------------------------------------------------------------------------------

function W.Open(anchor)
	if not (ns.ProfilePopups and ns.UnitFrameLook and ns.UnitFramePreview) then return end
	if not f then Build() end
	wipe(draft)
	f.anchor = anchor
	if not picked then
		local mine = spec.Mine()
		for _, item in ipairs(spec.Items()) do if item == mine then picked = mine end end
		picked = picked or spec.Items()[1]
	end
	Popups().Open(f, spec.kind, anchor)
	PlaceSelection(false)
	Refresh()
	return f
end

-- The draft into the settings: what differs, each key through ns.SetOption as the page writes one, then one refresh of
-- the page. The Apply button runs it inside ns.ByPlayer (Profiles.lua): a character that follows a shared profile
-- gets its own copy on its first edit (Profiles.Fork). Written straight into SpookieUIDB (up to 0.98.9) the
-- colours changed the shared profile, and so every character on it, without a word. ns.SetOption refreshes the
-- module itself, once per key written (a handful at most, on one click); Core.lua has no write of several keys.
function W.Apply()
	local saved = SpookieUIDB and SpookieUIDB.modules and SpookieUIDB.modules[MODULE_ID]
	if not saved then return end
	local keys, values = {}, {}
	for key, value in pairs(draft) do
		if not ns.Same(value, saved[key]) then
			keys[#keys + 1] = key
			values[key] = ns.Copy(value)
		end
	end
	wipe(draft)
	table.sort(keys) -- one order every time (pairs has none)
	for _, key in ipairs(keys) do ns.SetOption(MODULE_ID, key, values[key]) end
	if #keys > 0 and ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
	Popups().Close()
end

-- docs/harness, the self-test
function W.Frame() return f end
function W.Draft() return draft end
function W.Pick(class) Pick(class) end
function W.OpenPicker() OpenPicker() end
return W
end

ns.NameBoxColors = New(WINDOWS.nameBoxes)
ns.HealthClassColors = New(WINDOWS.health)
ns.NpcNameBoxColors = New(WINDOWS.npcBoxes)
