-- One move mode (wave 7, docs/mockups/wave7.html "3. One move mode" and its Spec; wave7-move.png, wave7-editmode.png,
-- wave7-motion-move-enter-120ms.png): every SpookieUI element that can be placed on the screen, moved in one place.
--
-- Doors: "Move" in the options window's header, Shift-click on a page's own Move button (that element chosen),
-- /spookie move, and Blizzard's Edit Mode (EventRegistry "EditMode.Enter" / "EditMode.Exit", General > Moving > In Edit
-- Mode). The per-module Move / Lock toggles stay as they were (user decision 2026-10-07): this is a second, shared way.
--
-- Registry: every movable element joins with MoveMode.Register(key, def) at file scope (docs/harness/wave7b.lua checks
-- that every file with a mover does):
--   label    "Threat meter"              the box's label and the element dialog's title
--   module   "threat"                    the module: on / off, its page (Open Options), where the place is kept
--   keys     { "point" }                 the settings that hold the place (Revert Changes, Reset To Default Position);
--                                        with profiles these are ordinary settings (Profiles.lua: "point" / "...Point")
--   frame    function() return f end     the element's frame (built on demand)
--   enabled  function() return bool end  optional: shown in the mode only when on (default: the module's enabled)
--   sample   function(on) end            optional: the element's test-mode stand-in while the mode is open (Edit Mode's
--                                        boss frames: an element hidden right now still shows)
--   save     function() end              after a drop or a nudge: the frame's place into the module's settings, in the
--                                        module's own format, and placed again from them
--   reset    function() end              optional: back to the default place (default: the keys' defaults, Refresh)
--   apply    function() end              optional: after the keys were written back (default: ns.RefreshModule)
--   column   true                        optional (0.99.5): the place is kept from the nearest screen column
--                                        (ns.ScreenColumn), so it fits any screen width by itself (MoveMode.FitPlaces)
--   default  { x, y }                    where the default place's centre is, from the screen's centre (the harness
--                                        checks it lies inside 1024 x 768)
--   strata   "FULLSCREEN"                optional (0.97.6, UI/Toasts.lua): the box's strata when the element draws
--                                        above MEDIUM and takes the mouse (default MEDIUM)
--   dock     { docked(), set() }         optional (0.78.0, Modules/Guide/TrackerDock.lua): a block that can dock under
--                                        the game's quest tracker; while it is undocked the element dialog shows
--                                        "Dock under quests", which calls set()
--   quick    { "show", "width", ... }    (0.99.112, docs/mockups/move-quick-options.html) at most 4 option keys of the
--                                        module's page shown as settings in the element dialog; { key = "fontSize",
--                                        label = "Text size" } names a row by another word than the page's (a page
--                                        label "Size" under a font, or the element's own name). Label, type, range,
--                                        step, unit, choices, tip and greyed state are the page option's: the dialog
--                                        and the page are one setting. A change saves at once and the element redraws.
--   size     "width"                     the quick key that sizes the element: its own (width, text size, icon size)
--                                        or a generic Size (50-200 %, steps of 5) its module applies with SetScale
--                                        around the saved anchor (docs/harness/movequick.lua: every element has one)
--
-- Look: Blizzard's Edit Mode selection (Blizzard_EditMode/Shared/EditModeSystemTemplates.lua: EditModeSystemSelection
-- Layout, the corners 8 outside the frame; kits editmode-actionbar-highlight / -selected, in Forever's build 70205 per
-- docs/mockups/wave7/art.json). Hover: the highlight kit again at 0.4, additive (its MouseOverHighlight). Label
-- GameFontHighlightLarge, shrinking to Medium / Small, on hover and when chosen. Strata MEDIUM, level 1000, toplevel,
-- like Blizzard's; parented to UIParent and placed by coordinates - never anchored to an element (the extra pet bar's
-- row is protected: an anchor would make our boxes protected too) and never to a Blizzard frame.
-- Dialogs: "Move SpookieUI" (own door only) 300 x 118 at TOP 0, -12 and the element dialog at Blizzard's own spot
-- (BOTTOMRIGHT -250, 200: EditModeSystemMixin:SetupSettingsDialogAnchor), above Blizzard's
-- EditModeSystemSettingsDialog by 8 while that one is shown. DialogBorderTranslucentTemplate, GameFontHighlightLarge
-- title at -15, UIPanelCloseButton, UIPanelButtonTemplate buttons.
-- The element dialog (0.99.112, docs/mockups/move-quick-options.html and its spec) is Blizzard's system settings dialog:
-- 380 wide, bottom-anchored (it grows upward, its buttons keep their screen place for every element), the element's
-- quick settings from 43 down (rows 32 high, 2 apart, at x 20: Edit Mode's slider / dropdown / check box setting rows,
-- built from parts), then Reset To Default Position and Open Options (340 x 22, 4 apart, 22 from the bottom) and, for an
-- undocked dockable block, Dock under quests above them. 112 high with no settings (138 with Dock), else
-- 71 + 34 per setting + 26 per button. A choice opens our own menu in its "editmode" look (UI/ContextMenu.lua; never
-- Blizzard's menu system). Another element chosen: the dialog stays, its height tweens 200 ms from its bottom edge, the
-- old rows and title fade out 80 ms and the new ones in 120 ms at their own places. A row whose page option is greyed
-- (dependsOn, enabledIf) is greyed here; a right-click resets that one setting; its tooltip is the option's tip.
-- Revert Changes takes back the quick settings with the places; Reset To Default Position stays the place only.
--
-- Moving: a drag is the engine's (StartMoving); an OnUpdate exists only while dragging and only to find the snap (8
-- units: the screen's centre lines, every other element's edges and centre; in Edit Mode also its grid lines when its
-- snap is on - read from its fields, never called) and show Blizzard's red magnetism line (1, 0, 0, 1.5 pixels). The
-- drop lands on the line. Arrow keys nudge the chosen one 1, Shift 10. Esc ends the own door.
-- Never: a Blizzard Edit Mode method called or its fields written; a secure frame touched (a drag of the pet bar's
-- row is the engine's StartMoving, out of combat). Combat: PLAYER_REGEN_DISABLED (before the lockdown) ends the mode at
-- once - no motion, a drag put back where it started, the options window does not come back by itself.
local _, ns = ...

local Motion = ns.Motion
local MoveMode = {}
ns.MoveMode = MoveMode

local Guard = ns.Guard("move mode")
local issecret = issecretvalue or function() return false end

local SNAP = 8
local NUDGE, NUDGE_BIG = 1, 10
local STAGGER, STAGGER_MAX = 0.04, 8
local BOX_IN, OUT, ARRIVE, CROSS = 0.2, 0.14, 0.2, 0.12
local HIGHLIGHT_KIT, SELECTED_KIT = "editmode-actionbar-highlight", "editmode-actionbar-selected"
MoveMode.SNAP, MoveMode.HIGHLIGHT_KIT, MoveMode.SELECTED_KIT = SNAP, HIGHLIGHT_KIT, SELECTED_KIT

-- Blizzard's EditModeSystemSelectionLayout, copied (it is a file-local there).
local LAYOUT = {
	["TopRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = 8 },
	["TopLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = 8 },
	["BottomLeftCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = -8, y = -8 },
	["BottomRightCorner"] = { atlas = "%s-NineSlice-Corner", mirrorLayout = true, x = 8, y = -8 },
	["TopEdge"] = { atlas = "_%s-NineSlice-EdgeTop" },
	["BottomEdge"] = { atlas = "_%s-NineSlice-EdgeBottom" },
	["LeftEdge"] = { atlas = "!%s-NineSlice-EdgeLeft" },
	["RightEdge"] = { atlas = "!%s-NineSlice-EdgeRight" },
	["Center"] = { atlas = "%s-NineSlice-Center", x = -8, y = 8, x1 = 8, y1 = -8 },
}

local entries, order = {}, {} -- key -> def; keys in the order they joined
local active      -- nil, "own" or "editmode": the door the mode was opened through
local chosen      -- the chosen element's key
local boxes = {}  -- key -> box frame
local shownKeys = {} -- the keys with a box up now, in order
local session = {}   -- key -> { [settingKey] = value at the start } (Revert Changes)
local moved = false  -- something was moved this session (Revert is faint until then)
local drag           -- { key, points = the element's anchors at the start }
local panelState     -- the options window when the own door hid it: { shown, alpha }
local generation = 0 -- a newer open / close cancels what an older fade was going to do
local dialog, elementDialog, lines, keys, events

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local function General() return ns.GetDB and ns.GetDB("launchers") or nil end
local function SnapOn()
	local db = General()
	return db and db.moveSnap and true or false
end
local function InEditModeOn()
	local db = General()
	return db and db.moveInEditMode and true or false
end

local Copy, Same = ns.Copy, ns.Same

local function Settings(entry) return ns.GetDB and ns.GetDB(entry.module) or nil end

-- An option of a module's page by its key: its sections, its tabs' sections and the options on a row's with; the row
-- that carries a with option is returned second (its dependsOn and enabledIf are the with option's own when it has
-- none, as the panel reads them).
local function PageOption(moduleId, key)
	local def = ns.modules and ns.modules[moduleId]
	local page = def and def.page
	if type(page) ~= "table" or key == nil then return nil end
	local function Find(sections)
		for _, section in ipairs(type(sections) == "table" and sections or {}) do
			for _, option in ipairs(type(section.options) == "table" and section.options or {}) do
				if option.key == key then return option end
				for _, extra in ipairs(type(option.with) == "table" and option.with or {}) do
					if extra.key == key then return extra, option end
				end
			end
		end
		return nil
	end
	local option, parent = Find(page.sections)
	if option then return option, parent end
	for _, tab in ipairs(type(page.tabs) == "table" and page.tabs or {}) do
		option, parent = Find(tab.sections)
		if option then return option, parent end
	end
	return nil
end
MoveMode.PageOption = PageOption

local QUICK_MAX = 4
MoveMode.QUICK_MAX = QUICK_MAX

-- The element's quick settings as the dialog shows them: { key, module (where the value lives), option, parent,
-- label } each, at most QUICK_MAX; a key its page does not have is left out.
function MoveMode.Quick(key)
	local entry = entries[key]
	local out = {}
	if not (entry and type(entry.quick) == "table") then return out end
	for _, item in ipairs(entry.quick) do
		local optionKey = type(item) == "table" and item.key or item
		local pageId = type(item) == "table" and item.module or entry.module
		local option, parent = PageOption(pageId, optionKey)
		if option and #out < QUICK_MAX then
			local label = type(item) == "table" and item.label or option.label
			if type(label) ~= "string" or label == "" then label = parent and parent.label or optionKey end
			out[#out + 1] = { key = optionKey, module = option.module or pageId, page = pageId, option = option, parent = parent,
				label = label }
		end
	end
	return out
end

-- What Revert Changes takes back: the place's keys and the quick settings, by module ({ [module] = { [key] = value } }).
local function Snapshot(entry)
	local settings = Settings(entry) or {}
	local own = {}
	for _, key in ipairs(entry.keys) do own[key] = Copy(settings[key]) end
	local out = { [entry.module] = own }
	for _, q in ipairs(MoveMode.Quick(entry.key)) do
		local db = ns.GetDB and ns.GetDB(q.module)
		out[q.module] = out[q.module] or {}
		out[q.module][q.key] = Copy(db and db[q.key])
	end
	return out
end

-- An entry's own function, guarded: its first two results; an error is printed and gives nil.
local function TryCall(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b = pcall(fn, ...)
	if not ok then
		ns.Print("move mode: " .. tostring(a))
		return nil
	end
	return a, b
end

local function InCombat() return InCombatLockdown() and true or false end

--------------------------------------------------------------------------------
-- Registry
--------------------------------------------------------------------------------

function MoveMode.Register(key, def)
	if type(key) ~= "string" or type(def) ~= "table" or type(def.label) ~= "string" or type(def.module) ~= "string"
		or type(def.frame) ~= "function" or type(def.keys) ~= "table" or type(def.save) ~= "function" then
		error("MoveMode.Register: needs a key, label, module, keys, frame() and save()", 2)
	end
	def.key = key
	if not entries[key] then order[#order + 1] = key end
	entries[key] = def
end

function MoveMode.Entries() return entries end
function MoveMode.Order() return order end
function MoveMode.Entry(key) return entries[key] end

-- The first element of a module (a page's Move button opens the mode with it chosen).
function MoveMode.ForModule(id)
	for _, key in ipairs(order) do
		if entries[key].module == id then return key end
	end
	return nil
end

-- On: its module is on (and for this class), and its own test says so.
function MoveMode.IsOn(key)
	local entry = entries[key]
	if not entry then return false end
	local def = ns.modules[entry.module]
	if not def or ns.WrongClass(def) then return false end
	if entry.enabled then return TryCall(entry.enabled) and true or false end
	local settings = Settings(entry)
	return settings ~= nil and settings.enabled ~= false
end

local function Frame(entry)
	local frame = TryCall(entry.frame)
	if type(frame) == "table" and frame.GetRect then return frame end
	return nil
end
MoveMode.Frame = function(key) return entries[key] and Frame(entries[key]) end

--------------------------------------------------------------------------------
-- Geometry (UIParent units: left 0, bottom 0)
--------------------------------------------------------------------------------

local function Number(value)
	if issecret(value) or type(value) ~= "number" or value ~= value then return nil end
	return value
end

-- The frame's units -> UIParent's.
local function Factor(frame)
	local ok, fs = pcall(frame.GetEffectiveScale, frame)
	local us = UIParent:GetEffectiveScale()
	fs, us = ok and Number(fs) or nil, Number(us)
	if not (fs and us) or fs <= 0 or us <= 0 then return 1 end
	return fs / us
end

local function Rect(frame)
	if type(frame) ~= "table" or not frame.GetRect then return nil end
	local ok, l, b, w, h = pcall(frame.GetRect, frame)
	if not ok then return nil end
	l, b, w, h = Number(l), Number(b), Number(w), Number(h)
	if not (l and b and w and h) then return nil end
	local k = Factor(frame)
	return { l = l * k, b = b * k, w = w * k, h = h * k }
end
MoveMode.Rect = Rect

local function Screen()
	return Number(UIParent:GetWidth()) or 1024, Number(UIParent:GetHeight()) or 768
end

-- The centre of a rect as an offset from the screen's centre.
local function CenterOffset(rect)
	local W, H = Screen()
	return rect.l + rect.w / 2 - W / 2, rect.b + rect.h / 2 - H / 2
end
MoveMode.CenterOffset = CenterOffset

-- The element's centre at x, y from the screen's centre (UIParent units, whatever its own scale).
local function PlaceCenter(frame, x, y)
	local k = Factor(frame)
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", UIParent, "CENTER", x / k, y / k)
end

-- The lines a dragged element may snap to: the screen's centre lines, every other shown element's edges and centre,
-- and Blizzard's grid while its Edit Mode is open with snapping on (fields read, nothing called).
local function GridLines(xs, ys)
	if active ~= "editmode" then return end
	local manager = rawget(_G, "EditModeManagerFrame")
	if type(manager) ~= "table" then return end
	local snap, grid = rawget(manager, "snapEnabled"), rawget(manager, "Grid")
	if snap ~= true or type(grid) ~= "table" then return end
	local okShown, gridShown = pcall(grid.IsShown, grid)
	local spacing = Number(rawget(grid, "gridSpacing"))
	if not (okShown and gridShown == true and spacing and spacing >= 4) then return end
	local W, H = Screen()
	for i = 1, math.floor(W / 2 / spacing) do
		xs[#xs + 1] = W / 2 + i * spacing
		xs[#xs + 1] = W / 2 - i * spacing
	end
	for i = 1, math.floor(H / 2 / spacing) do
		ys[#ys + 1] = H / 2 + i * spacing
		ys[#ys + 1] = H / 2 - i * spacing
	end
end

function MoveMode.Lines(except, only)
	local W, H = Screen()
	local xs, ys = { W / 2 }, { H / 2 }
	if only == "screen" then return xs, ys end
	for _, key in ipairs(shownKeys) do
		if key ~= except then
			local frame = entries[key] and Frame(entries[key])
			local rect = frame and Rect(frame)
			if rect then
				xs[#xs + 1], xs[#xs + 2], xs[#xs + 3] = rect.l, rect.l + rect.w / 2, rect.l + rect.w
				ys[#ys + 1], ys[#ys + 2], ys[#ys + 3] = rect.b, rect.b + rect.h / 2, rect.b + rect.h
			end
		end
	end
	GridLines(xs, ys)
	return xs, ys
end

-- How far the rect moves to meet the nearest line within range, per axis, and the line met (nil: none).
function MoveMode.SnapOffset(rect, xs, ys, range)
	range = range or SNAP
	local function Best(lineList, low, size)
		local best, line
		for _, at in ipairs(lineList) do
			for _, edge in ipairs({ low, low + size / 2, low + size }) do
				local d = at - edge
				if math.abs(d) <= range and (best == nil or math.abs(d) < math.abs(best)) then best, line = d, at end
			end
		end
		return best or 0, line
	end
	local dx, lineX = Best(xs, rect.l, rect.w)
	local dy, lineY = Best(ys, rect.b, rect.h)
	return dx, dy, lineX, lineY
end

--------------------------------------------------------------------------------
-- The red line (Blizzard's MagnetismPreviewLineTemplate: 1, 0, 0; 1.5 pixels)
--------------------------------------------------------------------------------

local function Lines()
	if lines then return lines end
	lines = CreateFrame("Frame", nil, UIParent)
	lines:SetFrameStrata("HIGH") -- Blizzard's MagnetismPreviewLinesContainer
	lines:SetAllPoints(UIParent)
	lines:EnableMouse(false)
	local function Line()
		local line = lines:CreateLine(nil, "OVERLAY")
		line:SetColorTexture(1, 0, 0, 1)
		local thickness = 1.5
		if PixelUtil and PixelUtil.GetNearestPixelSize then
			local ok, size = pcall(PixelUtil.GetNearestPixelSize, 1.5, lines:GetEffectiveScale(), 1)
			if ok and Number(size) then thickness = size end
		end
		line:SetThickness(thickness)
		line:Hide()
		return line
	end
	lines.x, lines.y = Line(), Line()
	lines:Hide()
	return lines
end

local function ShowLines(lineX, lineY)
	local l = Lines()
	if lineX then
		l.x:SetStartPoint("BOTTOMLEFT", UIParent, lineX, 0)
		l.x:SetEndPoint("TOPLEFT", UIParent, lineX, 0)
	end
	if lineY then
		l.y:SetStartPoint("BOTTOMLEFT", UIParent, 0, lineY)
		l.y:SetEndPoint("BOTTOMRIGHT", UIParent, 0, lineY)
	end
	l.x:SetShown(lineX ~= nil)
	l.y:SetShown(lineY ~= nil)
	l:SetShown(lineX ~= nil or lineY ~= nil)
end

local function HideLines()
	if lines then lines:Hide() lines.x:Hide() lines.y:Hide() end
end

--------------------------------------------------------------------------------
-- Boxes
--------------------------------------------------------------------------------

local function NineSlice(parent, kit)
	local frame = CreateFrame("Frame", nil, parent, "NineSliceCodeTemplate")
	frame:SetAllPoints()
	if NineSliceUtil and NineSliceUtil.ApplyLayout then pcall(NineSliceUtil.ApplyLayout, frame, LAYOUT, kit) end
	frame:EnableMouse(false)
	return frame
end

-- The name on a small dark plate of its own, outside the box: above it, or below when the screen's top leaves no room
-- (0.77.3, the user: the name drawn over the Reminders rows could not be read). Blizzard's Edit Mode draws it inside the
-- box (EditModeSystemSelectionTemplate's Label, setAllPoints): over a box full of text that is unreadable, so the plate
-- goes outside. Gold on the chosen box, white otherwise; shown on hover and on the chosen box, as before.
local PLATE_PAD, PLATE_H, PLATE_GAP = 6, 20, 2
local function FitLabel(box)
	local w = Number(box.label:GetUnboundedStringWidth()) or 60
	box.plate:SetSize(math.ceil(w) + 2 * PLATE_PAD, PLATE_H)
	box.plate:ClearAllPoints()
	local top, screenTop = Number(box:GetTop()), Number(UIParent:GetTop())
	if top and screenTop and top + PLATE_GAP + PLATE_H > screenTop then
		box.plate:SetPoint("TOP", box, "BOTTOM", 0, -PLATE_GAP)
	else
		box.plate:SetPoint("BOTTOM", box, "TOP", 0, PLATE_GAP)
	end
end

local function PaintLabel(box)
	local shown = box.hovered or box.key == chosen
	box.label:SetShown(shown)
	box.plate:SetShown(shown)
	if box.key == chosen then box.label:SetTextColor(NORMAL_FONT_COLOR:GetRGB()) else box.label:SetTextColor(HIGHLIGHT_FONT_COLOR:GetRGB()) end
end

-- moving: during a drag (the label keeps its font; only the place follows).
local function PlaceBox(box, moving)
	local entry = entries[box.key]
	local frame = entry and Frame(entry)
	local rect = frame and Rect(frame)
	if not rect then return false end
	box:ClearAllPoints()
	box:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", rect.l, rect.b)
	box:SetSize(math.max(rect.w, 8), math.max(rect.h, 8))
	FitLabel(box) -- the plate follows above or below (a drag may take the box to the screen's top)
	return true
end

local Choose, Drop, Nudge -- below

local function DragUpdate()
	if not drag then return end
	local entry = entries[drag.key]
	local frame = entry and Frame(entry)
	local box = boxes[drag.key]
	if not (frame and box) then return end
	PlaceBox(box, true)
	if not SnapOn() then HideLines() return end
	local rect = Rect(frame)
	if not rect then return end
	local xs, ys = MoveMode.Lines(drag.key)
	local _, _, lineX, lineY = MoveMode.SnapOffset(rect, xs, ys)
	ShowLines(lineX, lineY)
end

local function StartDrag(box)
	if InCombat() or drag then return end
	local entry = entries[box.key]
	local frame = entry and Frame(entry)
	if not frame then return end
	Choose(box.key)
	local points = {}
	for i = 1, (Number(frame:GetNumPoints()) or 0) do points[i] = { frame:GetPoint(i) } end
	drag = { key = box.key, points = points }
	if not frame:IsMovable() then frame:SetMovable(true) end -- every registered frame is already: nothing written then
	frame:StartMoving()
	box:SetScript("OnUpdate", Guard(DragUpdate)) -- only while dragging
end

local function StopDrag(box, cancel)
	if not drag or drag.key ~= box.key then return end
	box:SetScript("OnUpdate", nil)
	local current = drag
	drag = nil
	HideLines()
	local entry = entries[box.key]
	local frame = entry and Frame(entry)
	if not frame then return end
	frame:StopMovingOrSizing()
	if cancel then
		-- Put back where the drag started: the settings were never written.
		frame:ClearAllPoints()
		for _, point in ipairs(current.points) do frame:SetPoint(unpack(point, 1, 5)) end
		PlaceBox(box)
		return
	end
	local rect = Rect(frame)
	if rect then
		local x, y = CenterOffset(rect)
		Drop(box.key, x, y)
	end
end

local function NewBox(key)
	local box = CreateFrame("Frame", nil, UIParent)
	box.key = key
	box:SetFrameStrata(entries[key].strata or "MEDIUM")
	box:SetFrameLevel(1000) -- EditModeSystemSelectionBaseTemplate's level
	box:SetToplevel(true)
	box:SetClampedToScreen(false)
	box:EnableMouse(true)
	box:RegisterForDrag("LeftButton")
	box.rest = NineSlice(box, HIGHLIGHT_KIT)
	box.selected = NineSlice(box, SELECTED_KIT)
	box.selected:SetAlpha(0)
	box.hover = NineSlice(box, HIGHLIGHT_KIT)
	box.hover:SetAlpha(0.4)
	if box.hover.SetBlendMode then pcall(box.hover.SetBlendMode, box.hover, "ADD") end
	box.hover:Hide()
	box.plate = CreateFrame("Frame", nil, box)
	box.plate:SetFrameLevel(box:GetFrameLevel() + 5)
	local plateBg = box.plate:CreateTexture(nil, "BACKGROUND")
	plateBg:SetAllPoints()
	plateBg:SetColorTexture(0, 0, 0, 0.85)
	box.plate:Hide()
	box.label = box.plate:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	box.label:SetPoint("CENTER")
	box.label:SetText(entries[key].label)
	box.label:SetWordWrap(false)
	box.label:Hide()
	box:SetScript("OnEnter", function(self)
		self.hovered = true
		self.hover:Show()
		PaintLabel(self)
	end)
	box:SetScript("OnLeave", function(self)
		self.hovered = false
		self.hover:Hide()
		PaintLabel(self)
	end)
	box:SetScript("OnMouseDown", Guard(function(self) Choose(self.key) end))
	box:SetScript("OnDragStart", Guard(StartDrag))
	box:SetScript("OnDragStop", Guard(function(self) StopDrag(self, false) end))
	box:Hide()
	boxes[key] = box
	return box
end

local function SetBoxChosen(box, on, animate)
	local from = Number(box.selected:GetAlpha()) or 0
	local to = on and 1 or 0
	if animate and not InCombat() then
		Motion.Run(box, "choose", CROSS, 0, function(p)
			local a = from + (to - from) * p
			box.selected:SetAlpha(a)
			box.rest:SetAlpha(1 - a)
		end)
	else
		Motion.Stop(box, "choose")
		box.selected:SetAlpha(to)
		box.rest:SetAlpha(1 - to)
	end
	PaintLabel(box)
end

--------------------------------------------------------------------------------
-- Dialogs
--------------------------------------------------------------------------------

local function Button(parent, text, width, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 22)
	button:SetText(text)
	button:SetScript("OnClick", Guard(onClick))
	return button
end

local function NewDialog(width, height)
	local frame = CreateFrame("Frame", nil, UIParent)
	frame:SetSize(width, height)
	frame:SetFrameStrata("DIALOG")
	frame:SetFrameLevel(200) -- EditModeSystemSettingsDialog's
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame.border = CreateFrame("Frame", nil, frame, "DialogBorderTranslucentTemplate")
	frame.border:SetAllPoints()
	frame.title = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	frame.title:SetPoint("TOP", 0, -15)
	frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	frame.close:SetPoint("TOPRIGHT")
	frame:Hide()
	return frame
end

-- An Edit Mode style check: Blizzard's check box art (EditModeCheckButtonTemplate's textures, 32), the label in
-- GameFontHighlightMedium 5 to its right. Built from parts: Blizzard's template brings EditMode mixins we must not run.
local function NewCheck(parent, text, onClick)
	local check = CreateFrame("CheckButton", nil, parent)
	check:SetSize(32, 32)
	check:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
	check:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
	check:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
	check:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	check:SetDisabledCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check-Disabled")
	check.label = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightMedium")
	check.label:SetPoint("LEFT", check, "RIGHT", 5, 0)
	check.label:SetText(text)
	check:SetScript("OnClick", Guard(function(self) onClick(self:GetChecked() and true or false) end))
	return check
end

--------------------------------------------------------------------------------
-- The element dialog's quick settings (Blizzard_EditMode/Shared/EditModeSettingTemplates: the slider, dropdown and
-- check box setting rows - their look built from parts; Blizzard's templates bring Edit Mode mixins and its dropdown
-- opens Blizzard's menu system, which crashes this client)
--------------------------------------------------------------------------------

local DIALOG_W, BUTTON_W = 380, 340
local ROWS_TOP, ROW_H, ROW_STEP, ROW_X = 43, 32, 34, 20
local LABEL_W, CONTROL_X, TRACK_W = 100, 105, 162

-- The dialog's height for n settings and k buttons (spec: 71 + 34n + 26k; with none, today's 112, or 138 with Dock).
local function DialogHeight(n, k)
	if n == 0 then return 112 + 26 * (k - 2) end
	return 71 + ROW_STEP * n + 26 * k
end
MoveMode.DialogHeight = DialogHeight

-- An atlas only when this client has it (being in Blizzard's source proves nothing on Forever: rulebook).
local function HasAtlas(name)
	local ok, info = pcall(function() return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) end)
	return ok and type(info) == "table"
end
local function SetAtlasOr(texture, atlas, useSize, r, g, b, a)
	if HasAtlas(atlas) then
		texture:SetAtlas(atlas, useSize)
		texture.atlasName = atlas
		return true
	end
	texture:SetColorTexture(r or 0.3, g or 0.3, b or 0.3, a or 1)
	texture.atlasName = nil
	return false
end

local function Color(name, r, g, b)
	local c = rawget(_G, name)
	if type(c) == "table" and type(c.GetRGB) == "function" then
		local ok, cr, cg, cb = pcall(c.GetRGB, c)
		if ok and Number(cr) and Number(cg) and Number(cb) then return cr, cg, cb end
	end
	return r, g, b
end

local function Decimals(step)
	local text = tostring(step or 1)
	local d = text:match("%.(%d+)$")
	return d and #d or 0
end

-- A slider's value as Blizzard's settings show it: "125%" (ShowAsPercentage), "11.0" for a half step, "4 s" with a unit.
local function ValueText(option, value)
	value = Number(value) or 0
	if option.unit == "%" then return ("%d%%"):format(math.floor(value + 0.5)) end
	local text = ("%." .. Decimals(option.step) .. "f"):format(value)
	if type(option.unit) == "string" then text = text .. option.unit end
	return text
end
MoveMode.ValueText = ValueText

local function Choices(option)
	local list = option.choices
	if type(list) == "function" then
		local ok, value = pcall(list)
		list = ok and value or nil
	end
	return type(list) == "table" and list or {}
end

-- The row's setting is live: the page's own test (dependsOn, enabledIf; a with option's parent's when it has none).
local function QuickOn(q)
	local db = ns.GetDB and ns.GetDB(q.page) or {}
	local option, parent = q.option, q.parent
	local dependsOn = option.dependsOn or (parent and parent.dependsOn)
	local enabledIf = option.enabledIf or (parent and parent.enabledIf)
	local on = true
	if dependsOn and ns.Panel and ns.Panel.DependsMet then
		on = ns.Panel.DependsMet({ dependsOn = dependsOn, dependsOff = (option.dependsOn and option or parent or option).dependsOff }, db)
	end
	if on and type(enabledIf) == "function" then
		local ok, value = pcall(enabledIf, db)
		on = ok and value and true or false
	end
	return on and true or false
end
MoveMode.QuickOn = QuickOn

local function QuickValue(q)
	local db = ns.GetDB and ns.GetDB(q.module)
	return db and db[q.key]
end

local PaintQuick -- below

-- After a quick setting changed: the box follows the element (and again once a coalesced layout landed), every row
-- repainted (one setting can grey another), Revert lit, an open options page follows.
local function AfterQuick()
	moved = true
	local key = chosen
	if key and boxes[key] then PlaceBox(boxes[key]) end
	if PaintQuick then PaintQuick() end
	if dialog then dialog.revert:SetEnabled(not InCombat()) end
	local entry = key and entries[key]
	if entry and ns.Panel and ns.Panel.RefreshPage then pcall(ns.Panel.RefreshPage, entry.module) end
	if key then
		C_Timer.After(0.05, Guard(function() if active and boxes[key] and boxes[key]:IsShown() then PlaceBox(boxes[key]) end end))
	end
end

-- One quick setting written (the element's module redraws in place: ns.SetOption refreshes it).
local function QuickSet(row, value)
	local q = row and row.quick
	if not q or row.off or not active or InCombat() then return end
	if Same(QuickValue(q), value) then return end
	ns.ByPlayer(ns.SetOption, q.module, q.key, value)
	AfterQuick()
end
MoveMode.QuickSet = function(index, value)
	local row = elementDialog and elementDialog.rows and elementDialog.rows[index]
	if row then QuickSet(row, value) end
end

-- A right-click on a row: that setting back to its default (as a right-click on an option row does).
local function QuickReset(row)
	local q = row and row.quick
	if not q or row.off or not active or InCombat() then return end
	if ns.ResetOption then ns.ByPlayer(ns.ResetOption, q.module, q.key) end
	AfterQuick()
end

-- The tip beside the dialog, level with its row: 8 past the dialog's right edge, or past its left edge when the screen
-- has no room for the widest tip on the right (0.99.115: ANCHOR_RIGHT on a dialog near the screen's right edge was
-- clamped back over the dialog's own rows; UI/Setup.lua's ShowTip keeps its tip off its list the same way).
local TIP_GAP, TIP_TOP = 8, 4
local function TipAnchor(row)
	local d = elementDialog
	local rowL, rowR = Number(row:GetLeft()), Number(row:GetRight())
	local dL, dR = d and Number(d:GetLeft()), d and Number(d:GetRight())
	local scale, uiScale = d and Number(d:GetEffectiveScale()), Number(UIParent:GetEffectiveScale())
	local screenR = Number(UIParent:GetRight())
	if not (rowL and rowR and dL and dR and scale and uiScale and uiScale > 0 and screenR) then return "ANCHOR_RIGHT" end
	local k = scale / uiScale -- the dialog's units in the tip's (the tip lives on UIParent)
	local widest = ((ns.Tip.MAX_W or 300) + 2 * (ns.Tip.PAD_X or 10) + TIP_GAP)
	if dR * k + widest <= screenR then return { "TOPLEFT", "TOPRIGHT", (dR - rowR) * k + TIP_GAP, TIP_TOP } end
	return { "TOPRIGHT", "TOPLEFT", -((rowL - dL) * k + TIP_GAP), TIP_TOP }
end
MoveMode.TipAnchor = TipAnchor

local function RowEnter(row)
	local q = row.quick
	local tip = q and (q.option.tip or (q.parent and q.parent.tip))
	if type(tip) == "string" and tip ~= "" and ns.Tip and ns.Tip.Show then
		pcall(ns.Tip.Show, ns.Tip, row, TipAnchor(row), { title = q.label, lines = { tip }, hints = { "Right-click: back to the default" } })
	end
end
local function RowLeave(row) if ns.Tip and ns.Tip.Hide then pcall(ns.Tip.Hide, ns.Tip, row) end end

local function RowMouse(row, target)
	target:HookScript("OnEnter", function() RowEnter(row) end)
	target:HookScript("OnLeave", function() RowLeave(row) end)
	-- (buttons stay registered for the left button only: a right-click resets and never clicks)
	target:HookScript("OnMouseUp",Guard(function(_, button) if button == "RightButton" then QuickReset(row) end end))
end

local function NewRowFrame(parent, kind)
	local row = CreateFrame("Frame", nil, parent)
	row.kind = kind
	row:SetSize(BUTTON_W, ROW_H)
	row:EnableMouse(true)
	row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightMedium")
	row.label:SetPoint("LEFT", 0, 0)
	row.label:SetWidth(LABEL_W)
	row.label:SetJustifyH("LEFT")
	row.label:SetWordWrap(false)
	RowMouse(row, row)
	row.tipAvoid = { parent } -- its tip stays off the dialog's rows (TipAnchor; docs/harness/layoutlint.lua checks it)
	return row
end

-- A stepper of MinimalSliderWithSteppersTemplate: its arrow art, or a plain chevron of text when the client lacks it.
local function NewStepper(row, atlas, w, h, text)
	local button = CreateFrame("Button", nil, row)
	button:SetSize(w, h)
	button.art = button:CreateTexture(nil, "BACKGROUND")
	button.art:SetAllPoints()
	if not SetAtlasOr(button.art, atlas, false, 0, 0, 0, 0) then
		button.glyph = button:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		button.glyph:SetPoint("CENTER")
		button.glyph:SetText(text)
	end
	RowMouse(row, button)
	return button
end

local SliderSet -- below

-- The slider row: label 100, MinimalSliderWithSteppersTemplate's parts 200 x 32 at its right + 5 (steppers, a 162 track
-- with Minimal_SliderBar art, the thumb), the value in GameFontNormal 25 right of the track.
local function NewSliderRow(parent)
	local row = NewRowFrame(parent, "slider")
	local slider = CreateFrame("Slider", nil, row)
	slider:SetPoint("LEFT", row, "LEFT", CONTROL_X + 19, 0)
	slider:SetSize(TRACK_W, ROW_H)
	if slider.SetOrientation then slider:SetOrientation("HORIZONTAL") end
	if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
	slider:EnableMouse(true)
	local left = slider:CreateTexture(nil, "BACKGROUND")
	local right = slider:CreateTexture(nil, "BACKGROUND")
	local middle = slider:CreateTexture(nil, "BACKGROUND")
	if SetAtlasOr(left, "Minimal_SliderBar_Left", true) and SetAtlasOr(right, "Minimal_SliderBar_Right", true)
		and SetAtlasOr(middle, "_Minimal_SliderBar_Middle", true) then
		left:SetPoint("LEFT")
		right:SetPoint("RIGHT")
		middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
		middle:SetPoint("TOPRIGHT", right, "TOPLEFT")
	else
		-- No Minimal art: one dark line for the track.
		for _, t in ipairs({ left, right }) do t:SetColorTexture(0, 0, 0, 0) t:SetSize(1, 1) t:SetPoint("LEFT") end
		middle:SetColorTexture(0.25, 0.22, 0.18, 1)
		middle:ClearAllPoints()
		middle:SetPoint("LEFT", 0, 0)
		middle:SetPoint("RIGHT", 0, 0)
		middle:SetHeight(4)
	end
	local thumb = slider:CreateTexture(nil, "ARTWORK")
	if not SetAtlasOr(thumb, "Minimal_SliderBar_Button", true, 1, 0.82, 0, 1) then thumb:SetSize(10, 16) end
	slider:SetThumbTexture(thumb)
	row.slider, row.track = slider, { left, right, middle, thumb }
	row.back = NewStepper(row, "Minimal_SliderBar_Button_Left", 11, 19, "<")
	row.back:SetPoint("RIGHT", slider, "LEFT", -4, 0)
	row.forward = NewStepper(row, "Minimal_SliderBar_Button_Right", 9, 18, ">")
	row.forward:SetPoint("LEFT", slider, "RIGHT", 4, 0)
	row.value = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	row.value:SetPoint("LEFT", slider, "RIGHT", 25, 0)
	row.value:SetJustifyH("LEFT")
	RowMouse(row, slider)
	slider:SetScript("OnValueChanged", Guard(function(_, value)
		if row.painting then return end
		SliderSet(row, value)
	end))
	row.back:SetScript("OnClick", Guard(function() local o = row.quick and row.quick.option if o then SliderSet(row, (row.at or 0) - (o.step or 1)) end end))
	row.forward:SetScript("OnClick", Guard(function() local o = row.quick and row.quick.option if o then SliderSet(row, (row.at or 0) + (o.step or 1)) end end))
	return row
end

-- A slider's value to its step and range, then written (the value text follows on the same frame: PaintQuick).
function SliderSet(row, value)
	local o = row.quick and row.quick.option
	value = Number(value)
	if not (o and value) then return end
	local step = Number(o.step) or 1
	local low, high = Number(o.min) or value, Number(o.max) or value
	value = low + math.floor((value - low) / step + 0.5) * step
	value = math.max(low, math.min(high, value))
	if Decimals(step) == 0 then value = math.floor(value + 0.5) else value = tonumber(("%." .. Decimals(step) .. "f"):format(value)) end
	QuickSet(row, value)
end

-- Blizzard's dropdown look (WowStyle1DropdownTemplate's art: common-dropdown-textholder around a 225 x 25 field, the
-- common-dropdown-a-button arrow - hover and open - at RIGHT 1, -3, GameFontHighlight at 8, -8); a click opens our
-- menu under it in its "editmode" look, one radio per choice.
local function PaintArrow(row, state)
	local arrow = row.arrow
	if not arrow.ok then return end
	local name = "common-dropdown-a-button" .. (state and ("-" .. state) or "")
	if not HasAtlas(name) then name = "common-dropdown-a-button" end
	arrow:SetAtlas(name, true)
end

local function OpenChoice(row)
	local q = row.quick
	if not q or row.off or not active or InCombat() then return end
	ns.DropdownMenu(row.field, function(_, root)
		for _, choice in ipairs(Choices(q.option)) do
			root:CreateRadio(choice.label, function() return Same(QuickValue(q), choice.value) end, function() QuickSet(row, choice.value) end)
		end
	end, { style = "editmode" })
	-- After the open (it first closes any menu, which paints that one's owner back): "open" while it is ours.
	local open = ns.ContextMenuOpen and ns.ContextMenuOpen()
	if open and open.owner == row.field then PaintArrow(row, "open") end
end

-- The arrow as the menu and the pointer leave it now: open while its menu is, hover under the pointer, else at rest.
local function ArrowState(row)
	local open = ns.ContextMenuOpen and ns.ContextMenuOpen()
	if open and open.owner == row.field then return "open" end
	if not row.off and row.field:IsMouseOver() then return "hover" end
	return nil
end

local function NewChoiceRow(parent)
	local row = NewRowFrame(parent, "choice")
	local field = CreateFrame("Button", nil, row)
	field:SetSize(225, 25)
	field:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
	local holder = field:CreateTexture(nil, "BACKGROUND")
	if SetAtlasOr(holder, "common-dropdown-textholder", false) then
		holder:SetPoint("TOPLEFT", -8, 7)
		holder:SetPoint("BOTTOMRIGHT", 8, -9)
	else
		holder:SetColorTexture(0.05, 0.05, 0.05, 0.9)
		holder:SetAllPoints()
	end
	local arrow = field:CreateTexture(nil, "OVERLAY")
	arrow.ok = SetAtlasOr(arrow, "common-dropdown-a-button", true, 1, 0.82, 0, 1)
	if not arrow.ok then arrow:SetSize(10, 6) end
	arrow:SetPoint("RIGHT", 1, -3)
	local text = field:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetPoint("TOPLEFT", 8, -8)
	text:SetPoint("RIGHT", arrow, "LEFT", 0, 0)
	text:SetHeight(10)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	row.field, row.holder, row.arrow, row.text = field, holder, arrow, text
	field.onMenuPick = function() PaintArrow(row, ArrowState(row)) end
	field.onMenuClose = function() PaintArrow(row, ArrowState(row)) end
	RowMouse(row, field)
	field:HookScript("OnEnter", function() if not row.off then PaintArrow(row, ArrowState(row) or "hover") end end)
	field:HookScript("OnLeave", function()
		local open = ns.ContextMenuOpen and ns.ContextMenuOpen()
		PaintArrow(row, open and open.owner == field and "open" or nil)
	end)
	field:SetScript("OnClick", Guard(function(_, button) if button ~= "RightButton" then OpenChoice(row) end end))
	return row
end

-- The classic check box (as Snap to elements): 32 at x -5, the label 5 to its right.
local function NewCheckRow(parent)
	local row = NewRowFrame(parent, "check")
	row.label:Hide()
	row.check = NewCheck(row, "", function(on)
		QuickSet(row, on)
		if PaintQuick then PaintQuick() end -- a refused click (combat, greyed) shows the value as it is
	end)
	row.check:SetPoint("LEFT", row, "LEFT", -5, 0)
	row.label = row.check.label
	row.label:SetWidth(BUTTON_W - 32)
	row.label:SetJustifyH("LEFT")
	RowMouse(row, row.check)
	return row
end

local BUILD = { slider = NewSliderRow, choice = NewChoiceRow, check = NewCheckRow }
local KIND = { slider = "slider", choice = "choice", select = "choice", check = "check" }

-- One row's value and live state, from the settings now (also while the mode is open and another page changed them).
local function PaintRow(row)
	local q = row.quick
	if not q then return end
	local on = QuickOn(q)
	row.off = not on
	local value = QuickValue(q)
	local wr, wg, wb = 1, 1, 1
	local gr, gg, gb = Color("DISABLED_FONT_COLOR", 0.5, 0.5, 0.5)
	if on then row.label:SetTextColor(wr, wg, wb) else row.label:SetTextColor(gr, gg, gb) end
	row.label:SetText(q.label)
	row.painting = true
	if row.kind == "slider" then
		local o = q.option
		row.at = Number(value) or Number(o.min) or 0
		row.slider:SetMinMaxValues(Number(o.min) or 0, Number(o.max) or 1)
		if row.slider.SetValueStep then row.slider:SetValueStep(Number(o.step) or 1) end
		row.slider:SetValue(row.at)
		row.value:SetText(ValueText(o, row.at))
		if on then row.value:SetTextColor(Color("NORMAL_FONT_COLOR", 1, 0.82, 0)) else row.value:SetTextColor(gr, gg, gb) end
		row.slider:EnableMouse(on)
		if row.slider.SetEnabled then row.slider:SetEnabled(on) end
		for _, t in ipairs(row.track) do if t.SetDesaturated then t:SetDesaturated(not on) end end
		for _, stepper in ipairs({ row.back, row.forward }) do
			stepper:SetEnabled(on)
			stepper:SetAlpha(on and 1 or 0.5)
		end
	elseif row.kind == "choice" then
		local label = ""
		for _, choice in ipairs(Choices(q.option)) do
			if Same(choice.value, value) then label = choice.label break end
		end
		row.text:SetText(label)
		if on then row.text:SetTextColor(wr, wg, wb) else row.text:SetTextColor(gr, gg, gb) end
		row.field:SetEnabled(on)
		row.holder:SetDesaturated(not on)
		-- a pooled row comes back with the look its last element left (0.99.115): painted from now
		PaintArrow(row, ArrowState(row))
		row.arrow:SetDesaturated(not on)
		row.arrow:SetAlpha(on and 1 or 0.5)
	elseif row.kind == "check" then
		row.check:SetChecked(value and true or false)
		row.check:SetEnabled(on)
	end
	row.painting = false
end

function PaintQuick()
	local d = elementDialog
	if not (d and d.rows) then return end
	for _, row in ipairs(d.rows) do PaintRow(row) end
end

-- The element dialog's Dock under quests: only for a dockable element that is undocked now.
local function DockShown()
	local entry = chosen and entries[chosen]
	if entry and type(entry.dock) == "table" and type(entry.dock.docked) == "function" then
		local ok, docked = pcall(entry.dock.docked)
		return ok and docked == false
	end
	return false
end

-- The height the dialog should have now (its rows and buttons), tweened from its bottom edge when animate.
local function SizeDialog(animate)
	local d = elementDialog
	if not d then return end
	local to = DialogHeight(d.rows and #d.rows or 0, d.dock:IsShown() and 3 or 2)
	d.body:SetHeight(to)
	local from = Number(d:GetHeight()) or to
	if animate and d:IsShown() and math.abs(from - to) > 0.5 and not InCombat() then
		Motion.Run(d, "height", ARRIVE, 0, function(p) d:SetHeight(from + (to - from) * p) end, nil, Motion.EaseOut)
	else
		Motion.Stop(d, "height")
		d:SetHeight(to)
	end
end

local function PaintDock(animate)
	local d = elementDialog
	if not (d and d.dock) then return end
	d.dock:SetShown(DockShown())
	SizeDialog(animate)
end

local function PaintRevert()
	PaintDock()
	PaintQuick()
	if not dialog then return end
	dialog.revert:SetEnabled(moved and not InCombat())
end

-- The chosen element's rows, from pooled ones of each kind; laid from 43 down at x 20 in the body (the body is the
-- dialog's final height, held to its bottom: the rows stand at their own places while the height tweens).
local function FillRows()
	local d = elementDialog
	for _, row in ipairs(d.rows or {}) do
		row:Hide()
		row.quick = nil
		d.pool[row.kind][#d.pool[row.kind] + 1] = row
	end
	d.rows = {}
	local entry = chosen and entries[chosen]
	if not entry then return end
	-- (a type the dialog has no row for - a colour, a spell box - stays on the page only)
	for _, q in ipairs(MoveMode.Quick(chosen)) do
		local kind = KIND[q.option.type]
		if kind then
			local row = table.remove(d.pool[kind]) or BUILD[kind](d.body)
			row.quick = q
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", d.body, "TOPLEFT", ROW_X, -(ROWS_TOP + (#d.rows) * ROW_STEP))
			row:Show()
			d.rows[#d.rows + 1] = row
			PaintRow(row)
		end
	end
end

local function BuildDialog()
	if dialog then return dialog end
	dialog = NewDialog(300, 118)
	dialog:SetPoint("TOP", UIParent, "TOP", 0, -12)
	dialog.title:SetText("Move SpookieUI")
	dialog.close:SetScript("OnClick", Guard(function() MoveMode.Done() end))
	dialog.snap = NewCheck(dialog, "Snap to elements", function(on)
		ns.ByPlayer(ns.SetOption, "launchers", "moveSnap", on)
		if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage("launchers") end
	end)
	dialog.snap:SetPoint("TOPLEFT", 26, -36)
	-- The answers (docs/DESIGN.md 4 "Answers"): Done first, in the template's gold; Revert Changes after it, white.
	dialog.answers = ns.Widgets.Answers(dialog, { look = "panel", main = "Done", other = "Revert Changes", width = 124, height = 22,
		onMain = Guard(function() MoveMode.Done() end), onOther = Guard(function() MoveMode.Revert() end) })
	dialog.answers:SetPoint("BOTTOM", 0, 16)
	dialog.done, dialog.revert = dialog.answers.main, dialog.answers.other
	dialog.rest = { "TOP", UIParent, "TOP", 0, -12 }
	return dialog
end

-- Where the element dialog stands: Blizzard's spot, or 8 above Blizzard's own dialog while that one is up (read by
-- its rectangle; never anchored to it).
local function ElementSpot()
	local blizzard = rawget(_G, "EditModeSystemSettingsDialog")
	if type(blizzard) == "table" and blizzard.IsShown then
		local okShown, shown = pcall(blizzard.IsShown, blizzard)
		local rect = okShown and shown == true and Rect(blizzard) or nil
		if rect then
			return { "BOTTOM", UIParent, "BOTTOMLEFT", rect.l + rect.w / 2, rect.b + rect.h + 8 }
		end
	end
	return { "BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -250, 200 }
end

local function BuildElementDialog()
	if elementDialog then return elementDialog end
	elementDialog = NewDialog(DIALOG_W, 112)
	-- The title and the rows stand in the body: the dialog's final height, held to its bottom edge.
	elementDialog.body = CreateFrame("Frame", nil, elementDialog)
	elementDialog.body:SetPoint("BOTTOMLEFT")
	elementDialog.body:SetPoint("BOTTOMRIGHT")
	elementDialog.body:SetHeight(112)
	elementDialog.title:ClearAllPoints()
	elementDialog.title:SetPoint("TOP", elementDialog.body, "TOP", 0, -15)
	elementDialog.rows = {}
	elementDialog.pool = { slider = {}, choice = {}, check = {} }
	elementDialog.close:SetScript("OnClick", Guard(function() MoveMode.Choose(nil) end))
	-- From the bottom up: Open Options 22 over the bottom, Reset over it, Dock under quests (when shown) over Reset.
	elementDialog.options = Button(elementDialog, "Open Options", BUTTON_W, function()
		local entry = chosen and entries[chosen]
		if entry and ns.Panel and ns.Panel.ShowPage then
			local window = ns.Panel.Window and ns.Panel.Window()
			if window then Motion.Stop(window, "move") window:SetAlpha(1) end
			if panelState then panelState = nil end -- the window is up again: Done leaves it alone
			ns.Panel.ShowPage(entry.module, { top = true })
		end
	end)
	elementDialog.options:SetPoint("BOTTOM", elementDialog, "BOTTOM", 0, 22)
	elementDialog.reset = Button(elementDialog, "Reset To Default Position", BUTTON_W, function()
		if chosen then MoveMode.ResetElement(chosen) end
	end)
	elementDialog.reset:SetPoint("BOTTOM", elementDialog.options, "TOP", 0, 4)
	elementDialog.dock = Button(elementDialog, "Dock under quests", BUTTON_W, function()
		local entry = chosen and entries[chosen]
		if not (entry and type(entry.dock) == "table" and type(entry.dock.set) == "function") or InCombat() then return end
		TryCall(entry.dock.set)
		moved = true
		PaintRevert()
		if boxes[chosen] then PlaceBox(boxes[chosen]) end
		-- The block lands on the next frame's layout (TrackerDock coalesces): its box follows then.
		local key = chosen
		C_Timer.After(0.05, Guard(function() if boxes[key] and boxes[key]:IsShown() then PlaceBox(boxes[key]) end end))
	end)
	elementDialog.dock:SetPoint("BOTTOM", elementDialog.reset, "TOP", 0, 4)
	elementDialog.dock:Hide()
	return elementDialog
end

-- Arrive (DESIGN.md): alpha in + 6 up, 200 ms ease-out, at the dialog's resting anchor.
local function Arrive(frame, rest, delay)
	frame:ClearAllPoints()
	frame:SetPoint(unpack(rest, 1, 5))
	frame:SetAlpha(0)
	frame:Show()
	local point, relativeTo, relativePoint, x, y = unpack(rest, 1, 5)
	Motion.Run(frame, "arrive", ARRIVE, delay or 0, function(p)
		frame:SetAlpha(p)
		frame:SetPoint(point, relativeTo, relativePoint, x, y - 6 * (1 - p))
	end, nil, Motion.EaseOut)
end

local function ShowElementDialog(animate)
	local d = BuildElementDialog()
	local entry = chosen and entries[chosen]
	if not entry then
		Motion.Stop(d, "arrive")
		Motion.Stop(d, "title")
		Motion.Stop(d, "height")
		d.body:SetAlpha(1)
		d:Hide()
		return
	end
	local rest = ElementSpot()
	if d:IsShown() and animate and not InCombat() then
		-- Another element: the dialog stays put and its height tweens from its bottom edge (200 ms); the old title and
		-- rows fade out (80 ms), the new ones in (120 ms) at their own places.
		local text, key = entry.label, chosen
		d.dock:SetShown(DockShown())
		local count = 0
		for _, q in ipairs(MoveMode.Quick(key)) do if KIND[q.option.type] then count = count + 1 end end
		local to = DialogHeight(count, d.dock:IsShown() and 3 or 2)
		local from = Number(d:GetHeight()) or to
		Motion.Run(d, "height", ARRIVE, 0, function(p) d:SetHeight(from + (to - from) * p) end, nil, Motion.EaseOut)
		Motion.Run(d, "title", 0.08, 0, function(p) d.body:SetAlpha(1 - p) end, function()
			if chosen ~= key then return end
			d.title:SetText(text)
			FillRows()
			d.body:SetHeight(to)
			Motion.Run(d, "title", 0.12, 0, function(p) d.body:SetAlpha(p) end)
		end, function(t) return t * t * t end)
		return
	end
	Motion.Stop(d, "title")
	Motion.Stop(d, "height")
	d.title:SetText(entry.label)
	d.body:SetAlpha(1)
	FillRows()
	d.dock:SetShown(DockShown())
	SizeDialog(false)
	if animate and not InCombat() then
		Arrive(d, rest)
	else
		d:ClearAllPoints()
		d:SetPoint(unpack(rest, 1, 5))
		d:SetAlpha(1)
		d:Show()
	end
end

--------------------------------------------------------------------------------
-- Choosing, dropping, nudging
--------------------------------------------------------------------------------

function Choose(key, quiet)
	if key ~= nil and not boxes[key] then return end
	local previous = chosen
	chosen = key
	for boxKey, box in pairs(boxes) do
		if box:IsShown() then SetBoxChosen(box, boxKey == key, not quiet and (boxKey == key or boxKey == previous)) end
	end
	ShowElementDialog(not quiet)
end
MoveMode.Choose = function(key) if active then Choose(key) end end

-- The element's centre at x, y from the screen's centre, snapped (Snap on), then saved by the module.
function Drop(key, x, y, only)
	local entry = entries[key]
	local frame = entry and Frame(entry)
	if not frame then return nil end
	PlaceCenter(frame, x, y)
	local rect = Rect(frame)
	if rect and SnapOn() then
		local xs, ys = MoveMode.Lines(key, only)
		local dx, dy = MoveMode.SnapOffset(rect, xs, ys)
		if dx ~= 0 or dy ~= 0 then
			x, y = x + dx, y + dy
			PlaceCenter(frame, x, y)
		end
	end
	TryCall(entry.save)
	moved = true
	PaintRevert()
	if boxes[key] then PlaceBox(boxes[key]) end
	local after = Rect(frame)
	if after then return CenterOffset(after) end
	return x, y
end

function Nudge(key, dx, dy)
	local entry = entries[key]
	local frame = entry and Frame(entry)
	local rect = frame and Rect(frame)
	if not rect then return nil end
	local x, y = CenterOffset(rect)
	x, y = x + dx, y + dy
	PlaceCenter(frame, x, y)
	TryCall(entry.save)
	moved = true
	PaintRevert()
	if boxes[key] then PlaceBox(boxes[key]) end
	local after = Rect(frame)
	if after then return CenterOffset(after) end
	return x, y
end

-- The self-test's and the harness's drop: the element's centre at x, y (UIParent units from the screen's centre), as
-- a drag that ended there would place it. only = "screen": the screen's centre lines alone (a test that must not meet
-- another element's edge). Returns where its centre is now.
function MoveMode.TestDrop(key, x, y, only) return Drop(key, x, y, only) end
function MoveMode.Nudge(key, dx, dy) return Nudge(key, dx, dy) end

-- Another screen (0.99.5, a friend's 21:9 against Spookie's 16:9): places set on a screen of fromW x fromH (UIParent
-- units) fitted to this one the way Package.FitLayout fits Blizzard's frames - each element keeps to the edge or the
-- middle it was nearest there, per axis. The maker's spot comes from the frame's own anchor (the module's offsets are
-- the same on both screens), the new one is saved by the module in its own format. An element kept by screen column
-- (def.column: ns.ScreenColumn, 0.99.1) is placed for this screen already and is left alone. While its frame is placed
-- the element's stand-in shows (def.sample), as in the mode: a hidden frame's save may need its rect. keys:
-- { [entry key] = true }; only elements that are on. Returns how many places were saved anew, or nil in combat.
local function FitOne(entry, P, fromW, fromH, toW, toH)
	local frame = Frame(entry)
	if not frame or Number(frame:GetNumPoints()) ~= 1 then return false end
	local point, relativeTo, relativePoint, x, y = frame:GetPoint(1)
	if issecret(point) or issecret(relativeTo) or issecret(relativePoint) then return false end
	x, y = Number(x), Number(y)
	if relativeTo ~= UIParent or type(point) ~= "string" or type(relativePoint) ~= "string" or not (x and y) then return false end
	local k = Factor(frame)
	local w, h = Number(frame:GetWidth()) or 0, Number(frame:GetHeight()) or 0
	local dx = P.FitShift(P.H_PART[relativePoint], P.H_PART[point], x * k, fromW, toW, w * k)
	local dy = P.FitShift(P.V_PART[relativePoint], P.V_PART[point], y * k, fromH, toH, h * k)
	if math.abs(dx) < 0.5 and math.abs(dy) < 0.5 then return false end
	local before = Snapshot(entry)
	if entry.sample then TryCall(entry.sample, true) end
	frame:ClearAllPoints()
	frame:SetPoint(point, UIParent, relativePoint, x + dx / k, y + dy / k)
	TryCall(entry.save)
	if entry.sample then TryCall(entry.sample, false) end
	return not Same(before, Snapshot(entry))
end

function MoveMode.FitPlaces(fromW, fromH, keys)
	local P = ns.Package
	fromW, fromH = Number(fromW), Number(fromH)
	if not (P and P.FitShift and fromW and fromH and fromW > 0 and fromH > 0 and type(keys) == "table") then return 0 end
	if InCombat() then return nil end
	local toW, toH = Screen()
	if math.abs(fromW - toW) < 1 and math.abs(fromH - toH) < 1 then return 0 end
	local fitted = 0
	for _, key in ipairs(order) do
		local entry = entries[key]
		if keys[key] and not entry.column and MoveMode.IsOn(key) then
			local ok, saved = pcall(FitOne, entry, P, fromW, fromH, toW, toH)
			if not ok then ns.Print("move mode: " .. tostring(saved)) elseif saved then fitted = fitted + 1 end
		end
	end
	return fitted
end

-- Back to the values as they were (the session's start, or the place's defaults: placeOnly) and the modules told: a
-- quick setting that changed refreshes its module, the place the entry's apply (else its module's refresh).
local function WriteBack(entry, values, placeOnly)
	local settings = Settings(entry)
	if not settings then return end
	local own = values[entry.module] or {}
	for _, key in ipairs(entry.keys) do settings[key] = Copy(own[key]) end
	local refreshed = {}
	if not placeOnly then
		for _, q in ipairs(MoveMode.Quick(entry.key)) do
			local db = ns.GetDB and ns.GetDB(q.module)
			local was = values[q.module]
			if db and was and not Same(db[q.key], was[q.key]) then
				db[q.key] = Copy(was[q.key])
				refreshed[q.module] = true
			end
		end
	end
	for id in pairs(refreshed) do ns.RefreshModule(id) end
	if entry.apply then TryCall(entry.apply) elseif not refreshed[entry.module] then ns.RefreshModule(entry.module) end
end

-- Reset To Default Position: the place only (Blizzard's meaning); the quick settings stay as they are.
function MoveMode.ResetElement(key)
	local entry = entries[key]
	if not entry or InCombat() then return end
	if entry.reset then
		TryCall(entry.reset)
	else
		local defaults = ns.ResetDefaults(ns.modules[entry.module]) or {}
		local values = {}
		for _, k in ipairs(entry.keys) do values[k] = defaults[k] end
		WriteBack(entry, { [entry.module] = values }, true)
	end
	moved = true
	PaintRevert()
	if boxes[key] then PlaceBox(boxes[key]) end
end

-- Revert Changes: every element back where this session found it.
function MoveMode.Revert()
	if InCombat() then return end
	for key, values in pairs(session) do
		local entry = entries[key]
		if entry and not Same(Snapshot(entry), values) then WriteBack(entry, values) end
		if boxes[key] and boxes[key]:IsShown() then PlaceBox(boxes[key]) end
	end
	moved = false
	PaintRevert()
end

--------------------------------------------------------------------------------
-- Keys: Esc ends the own door; arrows nudge the chosen one (Shift: 10)
--------------------------------------------------------------------------------

local ARROWS = { UP = { 0, 1 }, DOWN = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

local function Keys()
	if keys then return keys end
	keys = CreateFrame("Frame", nil, UIParent)
	keys:SetFrameStrata("FULLSCREEN_DIALOG")
	keys:EnableKeyboard(false)
	keys:SetPropagateKeyboardInput(true) -- built out of combat (the mode never opens in it)
	-- Propagation is false only from a handled key's down to its up: never left false (a key eaten in combat would be
	-- a key the player loses - SetPropagateKeyboardInput cannot be called there).
	keys:SetScript("OnKeyUp", function(self)
		if not InCombat() then self:SetPropagateKeyboardInput(true) end
	end)
	keys:SetScript("OnKeyDown", Guard(function(self, key)
		if InCombat() then return end -- SetPropagateKeyboardInput is not ours to call in combat
		local handled = false
		if key == "ESCAPE" and active == "own" then
			handled = true
			MoveMode.Done()
		elseif chosen and ARROWS[key] then
			handled = true
			local step = IsShiftKeyDown() and NUDGE_BIG or NUDGE
			Nudge(chosen, ARROWS[key][1] * step, ARROWS[key][2] * step)
		end
		self:SetPropagateKeyboardInput(not handled)
	end))
	return keys
end

--------------------------------------------------------------------------------
-- Open, close
--------------------------------------------------------------------------------

local function PanelWindow() return ns.Panel and ns.Panel.Window and ns.Panel.Window() or nil end

local function EventsFrame()
	if events then return events end
	events = CreateFrame("Frame")
	events:SetScript("OnEvent", Guard(function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then MoveMode.End("combat") end
	end))
	return events
end

function MoveMode.IsActive() return active ~= nil end
function MoveMode.Door() return active end
function MoveMode.Chosen() return chosen end
function MoveMode.Box(key) return boxes[key] end
function MoveMode.Dialog() return dialog end
function MoveMode.ElementDialog() return elementDialog end
function MoveMode.ShownKeys() return shownKeys end
-- An element that follows another one (Game alerts on the toast area): its box placed again while the mode shows it.
function MoveMode.PlaceBoxOf(key)
	if active and boxes[key] and boxes[key]:IsShown() then PlaceBox(boxes[key]) end
end
function MoveMode.Moved() return moved end
function MoveMode.KeyFrame() return keys end

-- door: "own" (the header, a page, /spookie move) or "editmode"; pick: the element to choose.
function MoveMode.Enter(door, pick)
	door = door == "editmode" and "editmode" or "own"
	if InCombat() then
		if door == "own" then ns.Print("the move mode opens after combat.") end
		return false
	end
	if active then
		if pick and boxes[pick] and boxes[pick]:IsShown() then Choose(pick) end
		return true
	end
	active = door
	generation = generation + 1
	moved, chosen, drag = false, nil, nil
	session = {}
	shownKeys = {}
	EventsFrame():RegisterEvent("PLAYER_REGEN_DISABLED")
	if ns.AlertStack and ns.AlertStack.HideMovers then ns.AlertStack.HideMovers() end
	-- The own door: the options window steps aside (alpha out 140 ms, then hidden) and comes back at Done.
	local window = PanelWindow()
	if door == "own" and window and window:IsShown() then
		panelState = { alpha = Number(window:GetAlpha()) or 1 }
		local token = generation
		Motion.Run(window, "move", OUT, 0, function(p) window:SetAlpha(panelState and panelState.alpha * (1 - p) or 1) end, function()
			if token == generation and active and panelState then window:Hide() end
		end, function(t) return t * t * t end)
	else
		panelState = nil
	end
	for _, key in ipairs(order) do
		local entry = entries[key]
		if MoveMode.IsOn(key) then
			session[key] = Snapshot(entry)
			Frame(entry) -- built before its sample shows on it
			if entry.sample then TryCall(entry.sample, true) end
			local box = boxes[key] or NewBox(key)
			box.hovered = false
			box.hover:Hide()
			if PlaceBox(box) then
				SetBoxChosen(box, false, false)
				box:SetAlpha(0)
				box:Show()
				shownKeys[#shownKeys + 1] = key
			elseif entry.sample then
				TryCall(entry.sample, false)
			end
		end
	end
	-- Boxes arrive 40 ms apart, outward from the dialog (or the chosen element), at most 8 staggered.
	local W, H = Screen()
	local ox, oy = W / 2, H - 70
	if pick and boxes[pick] then
		local rect = Rect(boxes[pick])
		if rect then ox, oy = rect.l + rect.w / 2, rect.b + rect.h / 2 end
	end
	local ordered = {}
	for _, key in ipairs(shownKeys) do
		local rect = Rect(boxes[key])
		local d = rect and ((rect.l + rect.w / 2 - ox) ^ 2 + (rect.b + rect.h / 2 - oy) ^ 2) or 0
		ordered[#ordered + 1] = { key = key, d = d }
	end
	table.sort(ordered, function(a, b) return a.d < b.d end)
	for index, item in ipairs(ordered) do
		local box = boxes[item.key]
		local delay = Motion.reduced and 0 or math.min(index - 1, STAGGER_MAX - 1) * STAGGER -- Reduce motion: all at once
		Motion.Run(box, "show", BOX_IN, delay, function(p) box:SetAlpha(p) end, nil, Motion.EaseOut)
	end
	if door == "own" then
		local d = BuildDialog()
		d.snap:SetChecked(SnapOn())
		PaintRevert()
		Arrive(d, d.rest)
	end
	-- Out of combat here (Enter refuses in it): every key the mode does not use goes on to the game.
	Keys():SetPropagateKeyboardInput(true)
	Keys():EnableKeyboard(true)
	if pick and boxes[pick] and boxes[pick]:IsShown() then Choose(pick) end
	if ns.Panel and ns.Panel.PaintMove then ns.Panel.PaintMove() end
	return true
end

-- Done (the own door's button, Esc, its x): everything fades out 140 ms, then the options window fades in where it
-- was. reason "combat": at once, nothing animates, the window stays closed. "editmode": Blizzard's Edit Mode closed.
function MoveMode.End(reason)
	if not active then return end
	local instant = reason == "combat" or InCombat()
	generation = generation + 1
	local token = generation
	if drag then
		local box = boxes[drag.key]
		if box then StopDrag(box, true) end
		drag = nil
	end
	HideLines()
	-- A choice's menu open on the element dialog closes with the mode (at once in combat).
	local menu = ns.ContextMenuOpen and ns.ContextMenuOpen()
	if menu and elementDialog and menu.owner and menu.owner.GetParent and menu.owner:GetParent()
		and menu.owner:GetParent().quick ~= nil and ns.ContextMenuClose then
		ns.ContextMenuClose()
	end
	local closing, wasShown = {}, shownKeys
	for _, key in ipairs(wasShown) do
		if boxes[key] then closing[#closing + 1] = boxes[key] end
	end
	if dialog and dialog:IsShown() then closing[#closing + 1] = dialog end
	if elementDialog and elementDialog:IsShown() then closing[#closing + 1] = elementDialog end
	-- Closed first, then the samples go: a module laying itself out again may show its own Move box (its toggle on).
	active, chosen = nil, nil
	shownKeys = {}
	for _, key in ipairs(wasShown) do
		local entry = entries[key]
		if entry and entry.sample then TryCall(entry.sample, false) end
	end
	if keys then
		-- Our own plain frame (not protected): EnableKeyboard is allowed in combat too, so the keys are let go always.
		keys:EnableKeyboard(false)
		if not InCombatLockdown() then keys:SetPropagateKeyboardInput(true) end
	end
	if events then events:UnregisterEvent("PLAYER_REGEN_DISABLED") end
	local window, state = PanelWindow(), panelState
	panelState = nil
	local function BringWindow()
		if not (window and state) or InCombat() then return end
		if window:IsShown() then window:SetAlpha(1) return end
		window:SetAlpha(0)
		window:Show()
		Motion.Run(window, "move", BOX_IN, 0, function(p) window:SetAlpha(p) end, nil, Motion.EaseOut)
	end
	if instant then
		for _, frame in ipairs(closing) do
			Motion.Stop(frame, "show")
			Motion.Stop(frame, "arrive")
			Motion.Stop(frame, "fade")
			frame:Hide()
			frame:SetAlpha(1)
		end
		if window then Motion.Stop(window, "move") if state then window:SetAlpha(1) end end
	else
		for _, frame in ipairs(closing) do
			Motion.Stop(frame, "show")
			Motion.Stop(frame, "arrive")
			local from = Number(frame:GetAlpha()) or 1
			Motion.Run(frame, "fade", OUT, 0, function(p) frame:SetAlpha(from * (1 - p)) end, function()
				frame:Hide()
				frame:SetAlpha(1)
			end, function(t) return t * t * t end)
		end
		if reason ~= "editmode" then
			Motion.Tween(OUT, 0, function() end, function() if token == generation and not active then BringWindow() end end)
		end
	end
	if ns.Panel and ns.Panel.PaintMove then ns.Panel.PaintMove() end
end

function MoveMode.Done() MoveMode.End("done") end

-- The header's Move, /spookie move: open or close the own door.
function MoveMode.Toggle(pick)
	if active == "own" then MoveMode.Done() return end
	if active == "editmode" then
		if pick then Choose(pick) end
		return
	end
	MoveMode.Enter("own", pick)
end

-- A page's Move button with Shift: the mode with that page's element chosen.
function MoveMode.EnterFor(moduleId)
	local key = MoveMode.ForModule(moduleId)
	if not key then return false end
	if not MoveMode.IsOn(key) then
		ns.Print(entries[key].label .. " is off: turn it on to place it.")
		return false
	end
	return MoveMode.Enter(active or "own", key)
end

--------------------------------------------------------------------------------
-- Blizzard's Edit Mode: callbacks and script hooks only. Nothing of it is called, nothing of it is written.
--------------------------------------------------------------------------------

local editModeOwner = {}
function MoveMode.OnEditModeEnter()
	if not InEditModeOn() or InCombat() then return end
	if active == "own" then MoveMode.End("editmode") end
	MoveMode.Enter("editmode")
end
function MoveMode.OnEditModeExit()
	if active == "editmode" then MoveMode.End("editmode") end
end

if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("EditMode.Enter", Guard(MoveMode.OnEditModeEnter), editModeOwner)
	EventRegistry:RegisterCallback("EditMode.Exit", Guard(MoveMode.OnEditModeExit), editModeOwner)
end

-- Blizzard choosing one of its own systems: ours lets go of its choice (its dialog goes), so one is chosen at a time.
-- Blizzard's one caller of EditModeManagerFrame:SelectSystem is a system's selection box being clicked
-- (EditModeSystemSelectionBaseMixin:OnMouseDown, EditModeSystemTemplates.lua:3292): a HookScript on each box's
-- OnMouseDown runs right after it. Until 0.87.12 a hooksecurefunc on SelectSystem; on build 70291 a hook on a Blizzard
-- manager's Lua method can make Blizzard's own call of it find nil (rulebook "hooksecurefunc on a Blizzard manager").
-- The registered systems are read again at every Edit Mode entry (load-on-demand ones register later).
local hookedSelections = setmetatable({}, { __mode = "k" }) -- selection box -> true once hooked
local OnBlizzardSelect = Guard(function()
	if active == "editmode" and chosen then Choose(nil) end
end)
function MoveMode.HookEditModeSelect()
	local manager = rawget(_G, "EditModeManagerFrame")
	local systems = type(manager) == "table" and rawget(manager, "registeredSystemFrames")
	if type(systems) ~= "table" then return end
	for _, system in ipairs(systems) do
		local selection = type(system) == "table" and system.Selection
		if type(selection) == "table" and not hookedSelections[selection] and selection.HookScript
			and not (selection.IsForbidden and selection:IsForbidden()) then
			hookedSelections[selection] = true
			selection:HookScript("OnMouseDown", OnBlizzardSelect)
		end
	end
end
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("EditMode.Enter", Guard(MoveMode.HookEditModeSelect), MoveMode)
end

--------------------------------------------------------------------------------
-- AlertStack.NewMover's blue boxes (the per-module Move toggles) stay hidden while this mode is open: one box per
-- element, ours. UI/AlertStack.lua asks through this.
--------------------------------------------------------------------------------

function MoveMode.SuppressesMovers() return active ~= nil end

-- General > Moving changed (UI/Launchers.lua Refresh, a profile switch included).
function MoveMode.SettingsChanged()
	if dialog then dialog.snap:SetChecked(SnapOn()) end
	if active == "editmode" and not InEditModeOn() then MoveMode.End("editmode") end
end
