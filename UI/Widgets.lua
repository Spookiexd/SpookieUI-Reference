-- Small flat controls for the options panel. Each constructor returns a frame with:
--   :SetValue(value)     show a value without firing onChange
--   :SetEnabled(bool)    grey out / block input
-- and calls opts.onChange(value) when the user changes it, opts.onReset() on a right-click.

local _, ns = ...

local Style = ns.Style
local Widgets = {}
ns.Widgets = Widgets

local function Dim(frame, enabled)
	frame:SetAlpha(enabled and 1 or 0.35)
	frame:EnableMouse(enabled)
end

-- A button that takes both mouse buttons: the left one runs onClick, the right one opts.onReset.
local function Clicks(button, opts, onClick)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", function(self, mouseButton)
		if mouseButton == "RightButton" then
			if opts.onReset then opts.onReset() end
		else
			onClick(self)
		end
	end)
end

-- The same for a frame that is not a button (a slider, an edit box).
local function RightClick(frame, opts)
	frame:SetScript("OnMouseUp", function(_, mouseButton)
		if mouseButton == "RightButton" and opts.onReset then opts.onReset() end
	end)
end

-- A text whole in its width: drawn smaller when it is too long, down to SMALLEST. The client's own word decides
-- (IsTruncated): a scale worked out to the pixel still ended in "..." (The Shaper's Terrace, report 20261214-040214).
-- Returns whether it fits.
local SMALLEST = 0.74
function Widgets.FitText(fs)
	if not fs.SetTextScale then return true end
	fs:SetTextScale(1)
	local room = fs:GetWidth()
	local w = ns.Plain(fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth(), "number") or 0
	if w <= room or w <= 0 then return true end
	local scale = math.max(SMALLEST, room / w * 0.98)
	fs:SetTextScale(scale)
	while scale > SMALLEST and fs.IsTruncated and fs:IsTruncated() == true do
		scale = math.max(SMALLEST, scale - 0.03)
		fs:SetTextScale(scale)
	end
	return room / w >= SMALLEST
end

--------------------------------------------------------------------------------
-- Checkbox
--------------------------------------------------------------------------------

function Widgets.Checkbox(parent, opts)
	local box = CreateFrame("Button", nil, parent)
	box:SetSize(14, 14)
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	local border = Style.Border(box, "line")
	local mark = Style.Solid(box, "ARTWORK", "accent")
	mark:SetPoint("TOPLEFT", 3, -3)
	mark:SetPoint("BOTTOMRIGHT", -3, 3)

	function box:SetValue(value)
		self.value = value and true or false
		mark:SetShown(self.value)
		border:SetColor(self.value and "muted" or "line")
	end
	function box:SetEnabled(enabled) Dim(self, enabled) end

	Clicks(box, opts, function(self)
		self:SetValue(not self.value)
		if opts.onChange then opts.onChange(self.value) end
	end)
	box:SetValue(false)
	return box
end

--------------------------------------------------------------------------------
-- TriCheck: a check box with a third state (docs/mockups/setup-parts/spec.md "Check box"), for a parent over its
-- children. The Checkbox's 14 x 14 `field` box with a 1-unit edge: `line` off (`lineHi` under the pointer), `muted`
-- with a mark. States: "none"; "all" (the 8 x 8 mark); "some" (an 8 x 2 dash); "dead" (0.35, clicks ignored: what it
-- stands for cannot be had here, the row says why). The mark is `accent` (opts.color: another token, the setup's All
-- settings row in `danger`). A left click runs opts.onClick(box); the owner works out the new state and sets it
-- (:SetState). opts.onEnter / opts.onLeave: the row it sits on keeps its hover band and tooltip under the box.
--   :SetState(state)   :SetColor(colorKey)   box.state
--------------------------------------------------------------------------------

function Widgets.TriCheck(parent, opts)
	opts = opts or {}
	local box = CreateFrame("Button", nil, parent)
	box:SetSize(14, 14)
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	local border = Style.Border(box, "line")
	local mark = Style.Solid(box, "ARTWORK", opts.color or "accent")
	mark:SetPoint("TOPLEFT", 3, -3)
	box.mark, box.edge, box.state, box.colorKey = mark, border, "none", opts.color or "accent"
	local function Edge(self)
		local marked = self.state == "all" or self.state == "some"
		border:SetColor(marked and (self.colorKey == "accent" and "muted" or self.colorKey) or (self.hovered and self.state ~= "dead" and "lineHi" or "line"))
	end
	function box:SetState(state)
		self.state = state or "none"
		mark:SetShown(self.state == "all" or self.state == "some")
		mark:SetSize(8, self.state == "some" and 2 or 8)
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", 3, self.state == "some" and -6 or -3)
		self:SetAlpha(self.state == "dead" and 0.35 or 1)
		Edge(self)
	end
	function box:SetColor(colorKey)
		self.colorKey = colorKey
		mark:SetColorTexture(Style.Color(colorKey))
		Edge(self)
	end
	box:RegisterForClicks("LeftButtonUp")
	box:SetScript("OnClick", function(self) if self.state ~= "dead" and opts.onClick then opts.onClick(self) end end)
	box:SetScript("OnEnter", function(self)
		self.hovered = true
		Edge(self)
		if opts.onEnter then opts.onEnter(self) end
	end)
	box:SetScript("OnLeave", function(self)
		self.hovered = false
		Edge(self)
		if opts.onLeave then opts.onLeave(self) end
	end)
	box:SetState("none")
	return box
end

--------------------------------------------------------------------------------
-- Switch (menu v3, docs/specs/2026-10-18-menu-v3-design.md 4b and 5; DESIGN.md "Switch"): the On / Off of a page, a
-- tab or a guide, at the left of its title or at the end of a tab row. Square like every box here, never a pill: a
-- `field` with a 1-unit edge (`lineHi`, `muted` under the pointer, `accent` while on), an `accent` fill that fades in
-- under it, and a knob (`muted` off at the left, `onAccent` on at the right). Large 34 x 18 with a 14 knob; small
-- (opts.small) 26 x 14 with a 10 knob. opts.onChange(value) runs on a click; switch.onChange holds it (the harness
-- calls it as a click would).
--   :SetValue(value, animate)  animate: the knob travels 200 ms ease-out, stretching 14 -> 20 -> 14 (small 10 -> 14 ->
--                              10), and the fill fades out 160 ms ease-in; on: the knob 180 ms, the fill in after 40 ms.
--                              Without animate the end state at once - a travel already on its way to the same value
--                              goes on (the click that started it); a travel the other way is stopped.
--   :SetEnabled(enabled, why)  a dead switch is drawn at 0.35 and ignores clicks, but keeps the pointer: its tooltip
--                              says why (switch.why). :IsEnabled() answers it.
-- A click presses it (0.97 for 80 ms). Reduce motion makes every one of these its end state (UI/Motion.lua).
--------------------------------------------------------------------------------

local function EaseIn(t) return t * t * t end

function Widgets.Switch(parent, opts)
	opts = opts or {}
	local small = opts.small and true or false
	local width, height, knobSize = small and 26 or 34, small and 14 or 18, small and 10 or 14
	local stretch = small and 14 or 20
	local switch = CreateFrame("Button", nil, parent)
	switch:SetSize(width, height)
	switch.small = small
	switch.onChange = opts.onChange
	Style.Solid(switch, "BACKGROUND", "field"):SetAllPoints()
	local fill = Style.Solid(switch, "BORDER", "accent")
	fill:SetAllPoints()
	fill:SetAlpha(0)
	local border = Style.Border(switch, "lineHi", "ARTWORK")
	local knob = Style.Solid(switch, "OVERLAY", "muted")
	knob:SetSize(knobSize, knobSize)
	switch.fill, switch.knob, switch.border = fill, knob, border
	-- the model's knob x 1 / x 17 (small 13) are inside the 1-unit edge: from the switch's own left, 2 and 18 (small 14)
	local offX, onX = 2, width - 2 - knobSize

	local function Place(x, w)
		switch.knobX = x
		knob:ClearAllPoints()
		knob:SetPoint("LEFT", switch, "LEFT", x, 0)
		knob:SetWidth(w)
	end
	local function Paint()
		border:SetColor(switch.value and "accent" or (switch.hovered and switch.enabled and "muted" or "lineHi"))
		knob:SetColorTexture(Style.Color(switch.value and "onAccent" or "muted"))
	end

	function switch:SetValue(value, animate)
		local Motion = ns.Motion
		value = value and true or false
		if not (animate and Motion) then -- no Motion yet (Widgets.lua loads first): the end state at once
			if value == self.value then return end
			if Motion then
				Motion.Stop(self, "knob")
				Motion.Stop(fill, "fill")
			end
			self.value = value
			Place(value and onX or offX, knobSize)
			fill:SetAlpha(value and 1 or 0)
			Paint()
			return
		end
		if value == self.value then return end
		self.value = value
		Paint()
		local fromX, toX = self.knobX or (value and offX or onX), value and onX or offX
		Motion.Run(self, "knob", value and 0.18 or 0.2, 0, function(p)
			Place(fromX + (toX - fromX) * p, knobSize + (stretch - knobSize) * math.sin(math.pi * p))
		end, function() Place(toX, knobSize) end, Motion.EaseOut)
		local fromAlpha = fill:GetAlpha()
		if value then
			Motion.Run(fill, "fill", 0.16, 0.04, function(p) fill:SetAlpha(fromAlpha + (1 - fromAlpha) * p) end, nil, Motion.EaseOut)
		else
			Motion.Run(fill, "fill", 0.16, 0, function(p) fill:SetAlpha(fromAlpha * (1 - p)) end, nil, EaseIn)
		end
	end
	function switch:GetValue() return self.value end
	function switch:SetEnabled(enabled, why)
		self.enabled = enabled ~= false
		self.why = (not self.enabled) and why or nil
		self:SetAlpha(self.enabled and 1 or 0.35)
		Paint()
	end
	function switch:IsEnabled() return self.enabled end

	switch:RegisterForClicks("LeftButtonUp")
	switch:SetScript("OnClick", function(self)
		if not self.enabled then return end
		local Motion = ns.Motion
		if Motion then Motion.Run(self, "press", 0.08, 0, function(p) self:SetScale(1 - 0.03 * math.sin(math.pi * p)) end, function() self:SetScale(1) end) end
		self:SetValue(not self.value, true)
		if self.onChange then self.onChange(self.value) end
	end)
	switch:SetScript("OnEnter", function(self) self.hovered = true Paint() end)
	switch:SetScript("OnLeave", function(self) self.hovered = false Paint() end)
	switch.enabled = true
	switch.value = true -- so the first SetValue(false) below places the knob
	switch:SetValue(false)
	return switch
end

--------------------------------------------------------------------------------
-- Segmented choice: opts.choices = { { value = ..., label = "..." }, ... }; opts.height (20 when left out) and
-- opts.buttonWidth (each button that wide, else its label + 16) for the overview's quick picks (24 high) and its lines'
-- On / Off (2 x 38, 22 high). group.buttons: the buttons in order (a tooltip per choice).
--------------------------------------------------------------------------------

function Widgets.Segmented(parent, opts)
	local group = CreateFrame("Frame", nil, parent)
	local height = opts.height or 20
	group:SetHeight(height)
	Style.Solid(group, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(group, "line")

	local buttons, x = {}, 0
	for i, choice in ipairs(opts.choices) do
		local btn = CreateFrame("Button", nil, group)
		btn.fill = Style.Solid(btn, "ARTWORK", "accent")
		btn.fill:SetAllPoints()
		btn.text = Style.Text(btn, 12, "muted")
		btn.text:SetPoint("CENTER")
		btn.text:SetText(choice.label)
		btn.textWidth = math.ceil(btn.text:GetStringWidth())
		local width = opts.buttonWidth or math.max(24, btn.textWidth + 16)
		btn:SetSize(width, height)
		btn:SetPoint("LEFT", x, 0)
		x = x + width
		if i > 1 then
			local divider = Style.Solid(btn, "BORDER", "line")
			divider:SetPoint("TOPLEFT")
			divider:SetPoint("BOTTOMLEFT")
			divider:SetWidth(1)
		end
		Clicks(btn, opts, function()
			group:SetValue(choice.value)
			if opts.onChange then opts.onChange(choice.value) end
		end)
		btn.value = choice.value
		buttons[i] = btn
	end
	group:SetWidth(x)
	group.buttons = buttons

	function group:SetValue(value)
		for _, btn in ipairs(buttons) do
			local on = btn.value == value
			btn.fill:SetShown(on)
			btn.text:SetTextColor(Style.Color(on and "onAccent" or "muted"))
		end
	end
	function group:SetEnabled(enabled)
		self:SetAlpha(enabled and 1 or 0.35)
		for _, btn in ipairs(buttons) do btn:EnableMouse(enabled) end
	end
	-- Compact: 4 units each side of a label instead of 8, for a row that has no room for the full padding.
	function group:SetCompact(compact)
		local total = 0
		for _, btn in ipairs(buttons) do
			local width = math.max(24, btn.textWidth + (compact and 8 or 16))
			btn:SetWidth(width)
			btn:ClearAllPoints()
			btn:SetPoint("LEFT", total, 0)
			total = total + width
		end
		self:SetWidth(total)
	end
	return group
end

--------------------------------------------------------------------------------
-- Slider with a typed value box: opts = { min, max, step, onChange }
--------------------------------------------------------------------------------

local function FormatNumber(value, step)
	if step and step < 1 then return ("%.1f"):format(value) end
	return tostring(math.floor(value + 0.5))
end

function Widgets.Slider(parent, opts)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetSize(96 + 8 + 38, 20)

	local slider = CreateFrame("Slider", nil, holder)
	slider:SetOrientation("HORIZONTAL")
	slider:SetSize(96, 14)
	slider:SetPoint("LEFT")
	slider:SetMinMaxValues(opts.min, opts.max)
	slider:SetValueStep(opts.step or 1)
	slider:SetObeyStepOnDrag(true)

	local track = Style.Solid(slider, "BACKGROUND", "line")
	track:SetPoint("LEFT")
	track:SetPoint("RIGHT")
	track:SetHeight(2)

	local thumb = Style.Solid(slider, "OVERLAY", "text")
	thumb:SetSize(6, 10)
	slider:SetThumbTexture(thumb)

	local fill = Style.Solid(slider, "ARTWORK", "accent")
	fill:SetPoint("LEFT", track, "LEFT")
	fill:SetPoint("RIGHT", thumb, "CENTER")
	fill:SetHeight(2)

	-- The options window gives a slider the room its row has left (spare width goes to the track: finer control).
	function holder:SetTrackWidth(width)
		width = math.max(60, math.floor(width))
		slider:SetWidth(width)
		self:SetWidth(width + 8 + 38)
	end

	local box = CreateFrame("EditBox", nil, holder)
	box:SetSize(38, 18)
	box:SetPoint("LEFT", slider, "RIGHT", 8, 0)
	box:SetAutoFocus(false)
	box:SetJustifyH("CENTER")
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(box, "line")

	local silent = false
	local function Show(value)
		box:SetText(FormatNumber(value, opts.step))
		box:SetCursorPosition(0)
	end

	slider:SetScript("OnValueChanged", function(_, value)
		Show(value)
		if not silent and opts.onChange then opts.onChange(value) end
	end)
	-- A typed value is kept as typed (inside the range; whole numbers for a whole-number slider), not snapped to the
	-- slider's step: 157 stays 157 on a slider that drags in fives (report 2026-10-11). The thumb shows the nearest step.
	box:SetScript("OnEnterPressed", function(self)
		local typed = tonumber(self:GetText())
		if typed then
			local value = math.max(opts.min, math.min(opts.max, typed))
			if not opts.step or opts.step >= 1 then value = math.floor(value + 0.5) else value = math.floor(value * 10 + 0.5) / 10 end
			silent = true
			slider:SetValue(value)
			silent = false
			Show(value)
			if opts.onChange then opts.onChange(value) end
		else
			Show(slider:GetValue())
		end
		self:ClearFocus()
	end)
	-- A click in the box selects the whole number, so typing replaces it.
	box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
	box:SetScript("OnEscapePressed", function(self)
		Show(slider:GetValue())
		self:ClearFocus()
	end)
	RightClick(slider, opts)
	RightClick(box, opts)
	holder.slider = slider -- docs/harness: its right-click

	function holder:SetValue(value)
		silent = true
		slider:SetValue(value)
		silent = false
		Show(value)
	end
	function holder:SetEnabled(enabled)
		self:SetAlpha(enabled and 1 or 0.35)
		slider:EnableMouse(enabled)
		box:EnableMouse(enabled)
	end
	return holder
end

--------------------------------------------------------------------------------
-- Dropdown: opts = { width, choices = { { value, label, color }, ... } | function returning that list }
-- A choice's color = { r, g, b } (a class colour) is its text's colour in the list and on the button; the chosen row
-- then gets an accent edge at its left instead of accent text (cyan marks the choice, not the name).
--------------------------------------------------------------------------------

local ROW_HEIGHT, MAX_ROWS = 20, 12
local list -- one shared popup

-- A file path compared without case or slash direction (LibSharedMedia's paths and saved ones differ in both); nil
-- for anything that is not a path.
local function SamePath(value)
	if type(value) ~= "string" or not value:find("[\\/]") then return nil end
	return (value:lower():gsub("/", "\\"))
end

-- What a select shows for a value none of its choices has: the LibSharedMedia name of that file, else the file's own
-- name without its folder and extension ("Interface\AddOns\BigWigs\Media\Textures\BantoBar" -> "BantoBar").
function Widgets.MediaLabel(value)
	local path = SamePath(value)
	if not path then return tostring(value) end
	local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
	if lsm and lsm.HashTable then
		for _, kind in ipairs({ "statusbar", "font", "sound", "background", "border" }) do
			local ok, hash = pcall(lsm.HashTable, lsm, kind)
			if ok and type(hash) == "table" then
				for name, file in pairs(hash) do
					if SamePath(file) == path and type(name) == "string" then return name end
				end
			end
		end
	end
	local base = value:match("([^\\/]+)$") or value
	return (base:gsub("%.%w+$", ""))
end

local function BuildList()
	list = CreateFrame("Frame", nil, UIParent)
	list:SetFrameStrata("TOOLTIP") -- above the options window (FULLSCREEN_DIALOG) and the copy/map windows
	list:SetFrameLevel(50)
	list:EnableMouse(true)
	list:EnableMouseWheel(true)
	Style.Solid(list, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(list, "line")
	list.rows = {}

	-- Click anywhere else to close.
	list.catcher = CreateFrame("Button", nil, UIParent)
	list.catcher:SetFrameStrata("FULLSCREEN")
	list.catcher:SetAllPoints(UIParent)
	list.catcher:SetScript("OnClick", function() list:Hide() end)
	list:SetScript("OnShow", function() list.catcher:Show() end)
	list:SetScript("OnHide", function() list.catcher:Hide() end)
	list.catcher:Hide()

	list:SetScript("OnMouseWheel", function(self, delta)
		local maxOffset = math.max(0, #self.choices - MAX_ROWS)
		self.offset = math.max(0, math.min(maxOffset, self.offset - delta))
		self:Render()
	end)

	function list:Render()
		local shown = math.min(MAX_ROWS, #self.choices)
		self:SetHeight(shown * ROW_HEIGHT + 2)
		for i = 1, math.max(shown, #self.rows) do
			local row = self.rows[i]
			if not row then
				row = CreateFrame("Button", nil, self)
				row:SetHeight(ROW_HEIGHT)
				row:SetPoint("TOPLEFT", 1, -1 - (i - 1) * ROW_HEIGHT)
				row:SetPoint("RIGHT", -1, 0)
				row.hover = Style.Solid(row, "BACKGROUND", "panel")
				row.hover:SetAllPoints()
				row.hover:Hide()
				row.text = Style.Text(row, 12, "text")
				row.text:SetPoint("LEFT", 8, 0)
				row.mark = Style.Solid(row, "ARTWORK", "accent")
				row.mark:SetPoint("TOPLEFT")
				row.mark:SetPoint("BOTTOMLEFT")
				row.mark:SetWidth(2)
				row.mark:Hide()
				row:SetScript("OnEnter", function(r) r.hover:Show() end)
				row:SetScript("OnLeave", function(r) r.hover:Hide() end)
				row:SetScript("OnClick", function(r)
					local owner = self.owner
					self:Hide()
					owner:SetValue(r.choice.value)
					if owner.onChange then owner.onChange(r.choice.value) end
				end)
				self.rows[i] = row
			end
			local choice = self.choices[i + self.offset]
			row:SetShown(i <= shown and choice ~= nil)
			if choice then
				row.choice = choice
				row.text:SetText(choice.label)
				local chosen = choice.value == self.owner.value
				local color = type(choice.color) == "table" and choice.color or nil
				if color then
					row.text:SetTextColor(color[1], color[2], color[3])
				else
					row.text:SetTextColor(Style.Color(chosen and "accent" or "text"))
				end
				row.mark:SetShown(chosen and color ~= nil)
			end
		end
	end
	return list
end

function Widgets.Dropdown(parent, opts)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(opts.width or 140, 20)
	Style.Solid(button, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(button, "line")
	button.onChange = opts.onChange

	button.text = Style.Text(button, 12, "text")
	button.text:SetPoint("LEFT", 8, 0)
	button.text:SetPoint("RIGHT", -18, 0)
	button.text:SetJustifyH("LEFT")
	button.text:SetWordWrap(false)
	button.text.cutWithTip = true -- a label still too long is cut; the pointer on the button shows all of it
	button:HookScript("OnEnter", function(self)
		local ok, cut = pcall(self.text.IsTruncated, self.text)
		if not (ok and cut == true) or not self.fullLabel then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.fullLabel, 1, 1, 1)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)

	-- Down arrow from three shrinking lines.
	for i, width in ipairs({ 7, 5, 3 }) do
		local line = Style.Solid(button, "ARTWORK", "muted")
		line:SetSize(width, 1)
		line:SetPoint("CENTER", button, "RIGHT", -10, 2 - i)
	end

	local function Choices()
		return type(opts.choices) == "function" and opts.choices() or opts.choices
	end

	function button:SetValue(value)
		self.value = value
		local label, color, short
		local norm = SamePath(value)
		for _, choice in ipairs(Choices()) do
			if choice.value == value or (norm and SamePath(choice.value) == norm) then
				label, color, short = choice.label, type(choice.color) == "table" and choice.color or nil, choice.short
				break
			end
		end
		-- A value no choice has (a file another addon's media gave, gone from the list now): its LibSharedMedia name,
		-- else the file's own name - never the raw path (2026-10-07 in game: "Interface\AddOns\BigWigs\...\BantoBar").
		label = label or Widgets.MediaLabel(value)
		self.fullLabel = label
		self.text:SetText(label)
		-- The short form when the whole label does not fit the button (a choice's short = "...").
		local room = (tonumber(self:GetWidth()) or 0) - 26
		if short and room > 0 then
			local ok, width = pcall(self.text.GetUnboundedStringWidth, self.text)
			if ok and type(width) == "number" and width > room then self.text:SetText(short) end
		end
		self.textColor = color -- what the text is drawn in (docs/harness/run.lua reads it)
		if color then self.text:SetTextColor(color[1], color[2], color[3]) else self.text:SetTextColor(Style.Color("text")) end
	end
	function button:SetEnabled(enabled) Dim(self, enabled) end

	Clicks(button, opts, function(self)
		list = list or BuildList()
		if list:IsShown() and list.owner == self then list:Hide() return end
		list.owner = self
		list.choices = Choices()
		list.offset = 0
		list:ClearAllPoints()
		list:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
		list:SetWidth(math.max(self:GetWidth(), 160))
		list:Render()
		-- As wide as its widest label (a LibSharedMedia name can be long), never under the button or 160.
		local widest = 0
		for _, row in ipairs(list.rows) do
			if row:IsShown() then
				local ok, width = pcall(row.text.GetUnboundedStringWidth, row.text)
				if ok and type(width) == "number" then widest = math.max(widest, width) end
			end
		end
		list:SetWidth(math.max(self:GetWidth(), 160, math.ceil(widest) + 20))
		list:Show()
	end)
	button:SetScript("OnHide", function() if list and list.owner == button then list:Hide() end end)
	return button
end

-- A text box that finds a spell as you type (a spell list's "Add spell"): a flat field, a list of up to 8 matches
-- under it (icon, name, a muted detail), Up / Down to move, Enter or a click to take one. opts:
--   width, placeholder
--   suggest(text) -> { { label, sub, icon, value } ... }   (the matches for what is typed)
--   onSubmit(value or text)   value: a match taken; text: Enter with no match marked (an ID typed in full)
-- The field's border goes cyan while it has the focus (the one active state, docs/DESIGN.md). The list lives on
-- UIParent at TOOLTIP strata (above the options window, never clipped by the page's scroll frame), anchored under the
-- field; it opens from the field (a short drop and fade, UI/Motion.lua, none with Reduce motion) and its marked row -
-- `field` fill with a 2-unit cyan edge - slides from row to row.
local SPELL_ROW = 22
function Widgets.SpellInput(parent, opts)
	local Motion = ns.Motion -- UI/Motion.lua loads after this file
	local field = CreateFrame("Frame", nil, parent)
	field:SetSize(opts.width or 220, 20)
	Style.Solid(field, "BACKGROUND", "field"):SetAllPoints()
	local border = Style.Border(field, "line")
	local box = CreateFrame("EditBox", nil, field)
	box:SetAllPoints()
	box:SetAutoFocus(false)
	box:SetMaxLetters(60)
	box:SetTextInsets(8, 8, 0, 0)
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	field.box = box
	local placeholder = Style.Text(field, 12, "muted")
	placeholder:SetPoint("LEFT", 8, 0)
	placeholder:SetText(opts.placeholder or "Spell name or ID")

	local list = CreateFrame("Frame", nil, UIParent)
	list:SetFrameStrata("TOOLTIP")
	list:SetFrameLevel(50)
	list:EnableMouse(true)
	list:SetWidth(math.max(field:GetWidth(), 260))
	Style.Solid(list, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(list, "line")
	list:Hide()
	list.rows, list.matches, list.marked = {}, {}, 0
	field.list = list
	-- the marked row: `field` fill and a 2-unit cyan edge, one piece that slides
	local mark = CreateFrame("Frame", nil, list)
	mark:SetSize(list:GetWidth() - 2, SPELL_ROW)
	Style.Solid(mark, "BACKGROUND", "field"):SetAllPoints()
	local edge = Style.Solid(mark, "ARTWORK", "accent")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("BOTTOMLEFT")
	edge:SetWidth(2)
	mark:Hide()
	mark.y = 0

	local function Place(y)
		mark.y = y
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", list, "TOPLEFT", 1, -1 - y)
	end
	local function Mark(index, instant)
		local was = list.marked
		list.marked = index
		if index < 1 then mark:Hide() return end
		local target = (index - 1) * SPELL_ROW
		if instant or was < 1 or not mark:IsShown() then
			Motion.Stop(mark, "slide")
			Place(target)
			mark:Show()
			return
		end
		local from = mark.y
		Motion.Run(mark, "slide", 0.14, 0, function(p) Place(from + (target - from) * p) end)
	end
	local function Close()
		if not list:IsShown() then return end
		Motion.Run(list, "open", 0.1, 0, function(p) list:SetAlpha(1 - p) end, function() list:Hide() list:SetAlpha(1) end)
	end
	local function Open()
		if list:IsShown() then return end
		list:ClearAllPoints()
		list:SetPoint("TOPLEFT", field, "BOTTOMLEFT", 0, -2)
		list:SetAlpha(0)
		list:Show()
		-- from the field: a 4-unit drop and a fade in
		Motion.Run(list, "open", 0.14, 0, function(p)
			list:SetAlpha(p)
			list:ClearAllPoints()
			list:SetPoint("TOPLEFT", field, "BOTTOMLEFT", 0, -2 + 4 * (1 - p))
		end)
	end
	local function Take(value)
		list:Hide()
		box:SetText("")
		box:ClearFocus()
		if opts.onSubmit then opts.onSubmit(value) end
	end
	local function Row(index)
		local row = list.rows[index]
		if row then return row end
		row = CreateFrame("Button", nil, list)
		row:SetSize(list:GetWidth() - 2, SPELL_ROW)
		row:SetPoint("TOPLEFT", 1, -1 - (index - 1) * SPELL_ROW)
		row:SetFrameLevel(mark:GetFrameLevel() + 2)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(16, 16)
		row.icon:SetPoint("LEFT", 8, 0)
		row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		row.text = Style.Text(row, 12, "text")
		row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.sub = Style.Text(row, 11, "muted")
		row.sub:SetPoint("RIGHT", -8, 0)
		row:SetScript("OnEnter", function() Mark(index) end)
		row:SetScript("OnClick", function() local match = list.matches[index] if match then Take(match.value) end end)
		list.rows[index] = row
		return row
	end
	local function Render()
		local text = box:GetText() or ""
		placeholder:SetShown(text == "" and not box:HasFocus())
		local matches = (text ~= "" and opts.suggest) and opts.suggest(text) or {}
		list.matches = matches
		for index = 1, math.max(#matches, #list.rows) do
			local match = matches[index]
			if index <= 8 and match then
				local row = Row(index)
				row.icon:SetTexture(match.icon or 134400)
				row.text:SetText(match.label or "")
				row.sub:SetText(match.sub or "")
				row:Show()
			elseif list.rows[index] then
				list.rows[index]:Hide()
			end
		end
		local shown = math.min(8, #matches)
		list:SetHeight(shown * SPELL_ROW + 2)
		if shown > 0 and box:HasFocus() then Open() else list:Hide() end
		-- typing keeps the first match marked; the mark only slides when Up / Down or the pointer moves it
		Mark(shown > 0 and 1 or 0, true)
	end
	field.Render = Render

	box:SetScript("OnTextChanged", function() Render() end)
	box:SetScript("OnEditFocusGained", function() border:SetColor("accent") Render() end)
	box:SetScript("OnEditFocusLost", function()
		border:SetColor("line")
		placeholder:SetShown((box:GetText() or "") == "")
		-- a click on a match lands after the focus left: close a moment later
		C_Timer.After(0.15, function() if not box:HasFocus() then Close() end end)
	end)
	box:SetScript("OnEscapePressed", function() box:SetText("") box:ClearFocus() end)
	box:SetScript("OnEnterPressed", function()
		local match = list.matches[list.marked]
		if match then Take(match.value) return end
		local text = box:GetText() or ""
		if text ~= "" then Take(text) end
	end)
	box:SetScript("OnKeyDown", function(_, key)
		if key == "DOWN" and list.marked < math.min(8, #list.matches) then Mark(list.marked + 1)
		elseif key == "UP" and list.marked > 1 then Mark(list.marked - 1) end
	end)

	function field:SetValue() end
	function field:SetEnabled(enabled)
		Dim(self, enabled)
		box:EnableMouse(enabled)
		if not enabled then box:ClearFocus() list:Hide() end
	end
	field:SetScript("OnHide", function() list:Hide() end)
	return field
end

-- A dropdown's list is open (the options panel keeps that row's preview scene while it is).
function Widgets.MenuOpen()
	return list ~= nil and list:IsShown()
end

--------------------------------------------------------------------------------
-- Colour swatch: value = { r, g, b }
--------------------------------------------------------------------------------

-- Blizzard's colour picker, over our windows (0.99.3; the user: "..."). The picker is
-- DIALOG strata at the screen's centre (Blizzard_ColorPickerFrame/Mainline/ColorPickerFrame.xml:75-78) and the options
-- window and the tune window are FULLSCREEN_DIALOG (Panel.lua, Tune.lua), so the window covered the picker's left part,
-- its colour wheel. Opened from ours it is lifted to FULLSCREEN_DIALOG and raised; when it closes it goes back to
-- DIALOG for everyone else's swatches (the chat colours).
local PICKER_STRATA, PICKER_HOME = "FULLSCREEN_DIALOG", "DIALOG"
local pickerHooked = setmetatable({}, { __mode = "k" }) -- the picker frames our OnHide went on
function Widgets.OpenColorPicker(info)
	local picker = ColorPickerFrame
	if not (picker and picker.SetupColorPickerAndShow) then return false end
	local lift = picker.HookScript and picker.SetFrameStrata and picker.GetFrameStrata and picker.Raise
	if lift and not pickerHooked[picker] then
		pickerHooked[picker] = true
		picker:HookScript("OnHide", function(self) if self:GetFrameStrata() == PICKER_STRATA then self:SetFrameStrata(PICKER_HOME) end end)
	end
	-- taint: allowed - strata and raise on Blizzard's picker only while ours opened it; no protected frame involved
	if lift then picker:SetFrameStrata(PICKER_STRATA) end
	-- taint: allowed - Blizzard's entry point for addons' colour swatches, from the player's click on ours
	picker:SetupColorPickerAndShow(info)
	if lift then picker:Raise() end
	return true
end

function Widgets.ColorSwatch(parent, opts)
	local swatch = CreateFrame("Button", nil, parent)
	swatch:SetSize(24, 14)
	local fill = swatch:CreateTexture(nil, "ARTWORK")
	fill:SetAllPoints()
	Style.Border(swatch, "line", "OVERLAY")

	function swatch:SetValue(color)
		self.value = { color[1], color[2], color[3] }
		fill:SetColorTexture(color[1], color[2], color[3], 1)
	end
	function swatch:SetEnabled(enabled) Dim(self, enabled) end

	local function Commit(r, g, b)
		swatch:SetValue({ r, g, b })
		if opts.onChange then opts.onChange({ r, g, b }) end
	end

	Clicks(swatch, opts, function(self)
		local r, g, b = self.value[1], self.value[2], self.value[3]
		Widgets.OpenColorPicker({
			r = r, g = g, b = b,
			hasOpacity = false,
			swatchFunc = function() Commit(ColorPickerFrame:GetColorRGB()) end,
			cancelFunc = function() Commit(r, g, b) end,
		})
	end)
	swatch:SetValue({ 1, 1, 1 })
	return swatch
end

--------------------------------------------------------------------------------
-- Text button
--------------------------------------------------------------------------------

function Widgets.Button(parent, label, onClick)
	local button = CreateFrame("Button", nil, parent)
	Style.Solid(button, "BACKGROUND", "panel"):SetAllPoints()
	Style.Border(button, "line")
	button.text = Style.Text(button, 12, "muted")
	button.text:SetPoint("CENTER")
	button.text:SetText(label)
	button:SetSize(math.ceil(button.text:GetStringWidth()) + 24, 24)
	button:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	button:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	button:SetScript("OnClick", onClick)
	return button
end

-- Default button (docs/DESIGN.md 4): the one action a small window expects, next to plain buttons. panelHi fill,
-- lineHi edge, a text label; under the pointer the edge goes muted. At most one per window.
function Widgets.DefaultButton(parent, label, onClick)
	local button = CreateFrame("Button", nil, parent)
	Style.Solid(button, "BACKGROUND", "panelHi"):SetAllPoints()
	local border = Style.Border(button, "lineHi")
	button.text = Style.Text(button, 12, "text")
	button.text:SetPoint("CENTER")
	button.text:SetText(label)
	button:SetSize(math.ceil(button.text:GetStringWidth()) + 24, 24)
	button:SetScript("OnEnter", function() border:SetColor("muted") end)
	button:SetScript("OnLeave", function() border:SetColor("lineHi") end)
	button:SetScript("OnClick", onClick)
	return button
end

--------------------------------------------------------------------------------
-- Answer buttons (docs/DESIGN.md 4 "Answers"; the user, 2026-11-15, on "Later" left of "Reload": "anti-intuitive").
-- Every dialog's answer buttons, one pattern, as Blizzard's popups have it (StaticPopup's button1 on the left): the
-- main answer - what the dialog asks to do now (Reload, Use, Yes, Buy, Delete, SpookieUI's own choice) - FIRST, on
-- the LEFT, drawn as the main button; the other (Later, No, Cancel, Keep, Not now) after it, plain. Three looks, by
-- the language of what the dialog sits on (docs/DESIGN.md 1):
--   * own windows (default): the main one is the default button (panelHi fill, lineHi edge, `text` label; `danger`
--     text for a delete), the other a plain button (panel fill, line edge, `muted` label).
--   * look = "dialog" (popups in the world, beside Blizzard's): StaticPopupButtonTemplate's four files on plain
--     buttons (not the template, which registers with Blizzard's text size manager); the main one in the popup's
--     gold font (UserScaledFontGameNormal), the other in its white one (UserScaledFontGameHighlight).
--   * look = "panel" (on Blizzard's windows: the vendor, the Auction House): UIPanelButtonTemplate; the main one keeps
--     the template's gold label, the other gets the white one (GameFontHighlight; small = the Small fonts).
-- opts: main, other (labels; other nil = the main one alone), onMain, onOther, look, small, danger, width (every
-- button this wide; nil = each fits its label), height, gap (8; 10 in the dialog look, GameDialog's), middle =
-- { label, onClick } (a third, plain button between the two: the tune window's Keep as is), mainName (the panel
-- look's main button's global name).
-- Returns the pair: a frame as wide and as high as its buttons, anchored by the caller like any frame, with .main,
-- .middle and .other; pair:Set(main, other) changes the labels (other nil hides it) and lays it again; pair:Layout()
-- after the caller sized or hid a button itself.
--------------------------------------------------------------------------------

local DIALOG_ART = "Interface\\Buttons\\UI-DialogBox-Button-"

local function FontNamed(name, plain)
	local font = _G[name]
	return type(font) == "table" and font or plain
end

-- A button with Blizzard's popup button art. main: the gold label; else the white one.
function Widgets.DialogButton(parent, label, onClick, main)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(120, 21)
	button:SetNormalTexture(DIALOG_ART .. "Up")
	button:SetPushedTexture(DIALOG_ART .. "Down")
	button:SetDisabledTexture(DIALOG_ART .. "Disabled")
	button:SetHighlightTexture(DIALOG_ART .. "Highlight", "ADD")
	-- Each file holds the button in its top 23 of 32 rows (StaticPopupButtonTemplate's TexCoords).
	for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
		local texture = button[getter](button)
		if texture then texture:SetTexCoord(0, 1, 0, 0.71875) end
	end
	local font = main and FontNamed("UserScaledFontGameNormal", GameFontNormal) or FontNamed("UserScaledFontGameHighlight", GameFontHighlight)
	button.label = button:CreateFontString(nil, "ARTWORK")
	button.label:SetFontObject(font)
	button.label:SetPoint("CENTER", 0, 1)
	button:SetFontString(button.label)
	button:SetNormalFontObject(font)
	button:SetHighlightFontObject(font)
	button:SetDisabledFontObject(FontNamed("UserScaledFontGameDisable", GameFontDisable))
	button.ink = main and "gold" or "white" -- read by the harness (docs/harness/answers.lua)
	button:SetText(label or "")
	if onClick then button:SetScript("OnClick", onClick) end
	return button
end

-- A UIPanelButtonTemplate button: the main one with the template's gold label, the other with the white one. name: a
-- global name (a key binding clicks it by name: the Auction House's post key).
function Widgets.PanelAnswerButton(parent, label, onClick, main, small, name)
	local button = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
	button:SetSize(80, 22)
	if button.SetNormalFontObject then
		local gold = small and FontNamed("GameFontNormalSmall", GameFontNormal) or FontNamed("GameFontNormal", nil)
		local white = small and FontNamed("GameFontHighlightSmall", GameFontHighlight) or FontNamed("GameFontHighlight", nil)
		if main and gold then button:SetNormalFontObject(gold) elseif white then button:SetNormalFontObject(white) end
		if white then button:SetHighlightFontObject(white) end
		local off = small and FontNamed("GameFontDisableSmall", GameFontDisable) or FontNamed("GameFontDisable", nil)
		if off and button.SetDisabledFontObject then button:SetDisabledFontObject(off) end
	end
	button.ink = main and "gold" or "white" -- read by the harness (docs/harness/answers.lua)
	button:SetText(label or "")
	if onClick then button:SetScript("OnClick", onClick) end
	return button
end

local answerPairs = setmetatable({}, { __mode = "k" }) -- every pair built, for the harness (Widgets.AnswerPairs)
function Widgets.AnswerPairs() return answerPairs end

function Widgets.Answers(parent, opts)
	opts = opts or {}
	local look = opts.look
	local ownLabel = look ~= "dialog" and look ~= "panel" -- ours: a font string beside the button, not its own
	local gap = opts.gap or (look == "dialog" and 10 or 8)
	local pair = CreateFrame("Frame", nil, parent)
	local function Make(label, onClick, main)
		if look == "dialog" then return Widgets.DialogButton(pair, label, onClick, main) end
		if look == "panel" then return Widgets.PanelAnswerButton(pair, label, onClick, main, opts.small, main and opts.mainName or nil) end
		if main then return Widgets.DefaultButton(pair, label or "", onClick) end
		return Widgets.Button(pair, label or "", onClick)
	end
	local main = Make(opts.main, opts.onMain, true)
	local middle = opts.middle and Make(opts.middle[1] or opts.middle.label, opts.middle[2] or opts.middle.onClick, false)
	local other = Make(opts.other or "", opts.onOther, false)
	pair.main, pair.middle, pair.other = main, middle, other
	main:SetPoint("TOPLEFT", pair, "TOPLEFT", 0, 0)
	if middle then
		middle:SetPoint("LEFT", main, "RIGHT", gap, 0)
		other:SetPoint("LEFT", middle, "RIGHT", gap, 0)
	else
		other:SetPoint("LEFT", main, "RIGHT", gap, 0)
	end

	-- The main label in `danger` (a delete; own windows only).
	function pair:SetDanger(on)
		if not ownLabel then return end
		main.colorKey = on and "danger" or "text"
		main.text:SetTextColor(Style.Color(main.colorKey))
	end

	local function Label(button, label)
		if ownLabel then button.text:SetText(label) else button:SetText(label) end
	end
	local function Fit(button)
		if opts.width then
			button:SetWidth(opts.width)
		elseif ownLabel then
			button:SetWidth(math.ceil(button.text:GetStringWidth() or 0) + 24)
		end
		if opts.height then button:SetHeight(opts.height) end
	end

	function pair:Layout()
		local w, h = 0, 0
		for _, button in ipairs({ main, middle or false, other }) do
			if button and button:IsShown() then
				w = w + (w > 0 and gap or 0) + (button:GetWidth() or 0)
				h = math.max(h, button:GetHeight() or 0)
			end
		end
		self:SetSize(math.max(1, math.ceil(w)), math.max(1, math.ceil(h)))
	end

	function pair:Set(mainLabel, otherLabel)
		if mainLabel then Label(main, mainLabel) end
		other:SetShown(otherLabel ~= nil)
		if otherLabel then Label(other, otherLabel) end
		Fit(main)
		if middle then Fit(middle) end
		if otherLabel then Fit(other) end
		self:Layout()
	end

	pair:SetDanger(opts.danger)
	pair:Set(opts.main or "", opts.other)
	pair.look = look or "own"
	answerPairs[pair] = true
	return pair
end

-- Test mode button (menu v3, spec 4c; plan 2026-10-19 Task 7): in a page's title row, right before Reset, on every tab
-- with stand-ins. Drawn as the default button: 22 high, a panelHi fill, a lineHi edge (muted under the pointer); in it
-- a 9 x 9 square (a muted edge over field) and "Test mode" in 12 text, 7 apart (the model's .tbtn.test). On: the edge
-- accent, and the square filled accent over 120 ms (its edge accent too); off the other way. The state is the window's
-- (UI/Panel.lua), so Panel paints it: button:SetOn(on, animate) - animate only when the state flips under the pointer's
-- page. onClick(button) runs on a click, which presses it (0.97 for 80 ms) as a switch is pressed.
function Widgets.TestModeButton(parent, onClick)
	local button = CreateFrame("Button", nil, parent)
	Style.Solid(button, "BACKGROUND", "panelHi"):SetAllPoints()
	local border = Style.Border(button, "lineHi")
	button.border = border
	local square = CreateFrame("Frame", nil, button)
	square:SetSize(9, 9)
	square:SetPoint("LEFT", 12, 0)
	Style.Solid(square, "BACKGROUND", "field"):SetAllPoints()
	square.fill = Style.Solid(square, "BORDER", "accent")
	square.fill:SetAllPoints()
	square.fill:SetAlpha(0)
	square.border = Style.Border(square, "muted", "ARTWORK")
	button.square = square
	button.text = Style.Text(button, 12, "text")
	button.text:SetPoint("LEFT", square, "RIGHT", 7, 0)
	button.text:SetText("Test mode")
	button:SetSize(12 + 9 + 7 + math.ceil(button.text:GetStringWidth()) + 12, 22)
	button.on = false

	local function Paint()
		local key = button.on and "accent" or (button.hovered and "muted" or "lineHi")
		border.colorKey = key -- read by the harness (docs/harness/menutest.lua)
		border:SetColor(key)
		square.border:SetColor(button.on and "accent" or "muted")
	end
	function button:SetOn(on, animate)
		on = on and true or false
		if on == self.on then -- already so (a fill on its way there goes on)
			Paint()
			return
		end
		self.on = on
		Paint()
		local Motion = ns.Motion
		local to = on and 1 or 0
		if not (animate and Motion) then
			if Motion then Motion.Stop(square.fill, "fill") end
			square.fill:SetAlpha(to)
			return
		end
		local from = square.fill:GetAlpha()
		Motion.Run(square.fill, "fill", 0.12, 0, function(p) square.fill:SetAlpha(from + (to - from) * p) end,
			function() square.fill:SetAlpha(to) end, Motion.EaseOut)
	end

	button:RegisterForClicks("LeftButtonUp")
	button:SetScript("OnClick", function(self)
		local Motion = ns.Motion
		if Motion then Motion.Run(self, "press", 0.08, 0, function(p) self:SetScale(1 - 0.03 * math.sin(math.pi * p)) end, function() self:SetScale(1) end) end
		if onClick then onClick(self) end
	end)
	button:SetScript("OnEnter", function(self) self.hovered = true Paint() end)
	button:SetScript("OnLeave", function(self) self.hovered = false Paint() end)
	Paint()
	return button
end

-- Primary button (2026-10-11, report on Action bars > Macros: the band's grey Create was not seen, "why is it so grey
-- and invisible"): the one action that makes something missing the page needs (Macros' Create). accent fill, onAccent
-- label; under the pointer the fill goes full, at rest 0.85. A band or a row asks for it with `primary`; never more than
-- one kind of action per band.
function Widgets.PrimaryButton(parent, label, onClick)
	local button = CreateFrame("Button", nil, parent)
	button.fill = Style.Solid(button, "BACKGROUND", "accent")
	button.fill:SetAllPoints()
	button.fill:SetAlpha(0.85)
	button.text = Style.Text(button, 12, "onAccent")
	button.text:SetPoint("CENTER")
	button.text:SetText(label)
	button:SetSize(math.max(54, math.ceil(button.text:GetStringWidth()) + 24), 24)
	button:SetScript("OnEnter", function(self) self.fill:SetAlpha(1) end)
	button:SetScript("OnLeave", function(self) self.fill:SetAlpha(0.85) end)
	button:SetScript("OnClick", onClick)
	return button
end

--------------------------------------------------------------------------------
-- Band (docs/DESIGN.md v2): a status line - the status colour at 0.10 over the page with a 2-unit edge in full
-- colour, a 12 title in that colour, an 11 muted detail after it, and at most one action at the right end. Used
-- for conflicts, "needs X", and a module that is off.
--------------------------------------------------------------------------------

function Widgets.Band(parent, width)
	local band = CreateFrame("Frame", nil, parent)
	band:SetSize(width, 40)
	band.fill = band:CreateTexture(nil, "BACKGROUND")
	band.fill:SetAllPoints()
	band.edge = band:CreateTexture(nil, "BORDER")
	band.edge:SetPoint("TOPLEFT")
	band.edge:SetPoint("BOTTOMLEFT")
	band.edge:SetWidth(2)
	band.title = Style.Text(band, 12, "attention")
	band.title:SetPoint("TOPLEFT", 12, -7)
	band.detail = Style.Text(band, 11, "muted")
	band.detail:SetPoint("TOPLEFT", band.title, "BOTTOMLEFT", 0, -3)
	band.detail:SetJustifyH("LEFT")
	band.detail:SetWordWrap(false)
	band.button = Widgets.Button(band, "", function() if band.onAction then band.onAction() end end)
	band.button:SetPoint("RIGHT", -6, 0)
	band.button:Hide()
	band.primary = Widgets.PrimaryButton(band, "", function() if band.onAction then band.onAction() end end)
	band.primary:SetPoint("RIGHT", -6, 0)
	band.primary:Hide()

	-- colorKey: a status token (attention, ok, info, danger) or "muted" for a neutral band. primary: the action is a
	-- primary button (Widgets.PrimaryButton) instead of a plain one.
	-- band.inline = true (menu v3's Off and Test mode bands): one line 28 high, the detail 8 after the title.
	function band:Set(titleText, detailText, colorKey, actionLabel, onAction, primary)
		local r, g, b = Style.Color(colorKey or "attention")
		self.fill:SetColorTexture(r, g, b, colorKey == "muted" and 0.06 or 0.10)
		if colorKey == "muted" then self.edge:SetColorTexture(Style.Color("line")) else self.edge:SetColorTexture(r, g, b, 1) end
		self.title:SetTextColor(r, g, b)
		self.title:SetText(titleText or "")
		self.detail:SetText(detailText or "")
		local hasDetail = detailText and detailText ~= ""
		-- One line when there is no detail (or the band is inline); the detail runs to the button, or to the edge
		-- without one.
		self:SetHeight((hasDetail and not self.inline) and 40 or 28)
		self.title:ClearAllPoints()
		self.detail:ClearAllPoints()
		if self.inline then
			self.title:SetPoint("LEFT", 12, 0)
			self.detail:SetPoint("LEFT", self.title, "RIGHT", 8, 0)
		elseif hasDetail then
			self.title:SetPoint("TOPLEFT", 12, -7)
			self.detail:SetPoint("TOPLEFT", self.title, "BOTTOMLEFT", 0, -3)
		else
			self.title:SetPoint("LEFT", 12, 0)
			self.detail:SetPoint("TOPLEFT", self.title, "BOTTOMLEFT", 0, -3)
		end
		local action = primary and self.primary or self.button
		local other = primary and self.button or self.primary
		self.detail:SetPoint("RIGHT", actionLabel and action or self, actionLabel and "LEFT" or "RIGHT", actionLabel and -10 or -12, 0)
		self.onAction = onAction
		other:Hide()
		if actionLabel then
			action.text:SetText(actionLabel)
			action:SetWidth(math.max(54, math.ceil(action.text:GetStringWidth()) + (primary and 24 or 20)))
			action:Show()
		else
			action:Hide()
		end
	end
	return band
end

--------------------------------------------------------------------------------
-- Notice: a status row that is only shown while something needs attention. A small square badge (seen before
-- anything is read), an amber headline, a muted detail line, and optionally one action button.
--------------------------------------------------------------------------------

function Widgets.Notice(parent, width)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(width, 40)
	Style.Solid(row, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(row, "line")

	local badge = CreateFrame("Frame", nil, row)
	badge:SetSize(18, 18)
	badge:SetPoint("LEFT", 9, 0)
	Style.Border(badge, "warn")
	local mark = Style.Text(badge, 13, "warn")
	mark:SetPoint("CENTER", 0, 0)
	mark:SetText("!")

	local title = Style.Text(row, 12, "warn")
	title:SetPoint("TOPLEFT", badge, "TOPRIGHT", 9, 3)
	local detail = Style.Text(row, 11, "muted")
	detail:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)

	function row:Set(titleText, detailText)
		title:SetText(titleText)
		detail:SetText(detailText or "")
	end

	function row:SetAction(label, onClick)
		local button = Widgets.Button(self, label, onClick)
		button:SetPoint("RIGHT", -8, 0)
		return button
	end
	return row
end

--------------------------------------------------------------------------------
-- Blizzard windows opened by the player's own click (0.80.0, rulebook "Blizzard windows: opened by the player, never
-- from addon code"). Opening the talents, the spellbook or the Looking For Group window from addon code runs their
-- OnShow under SpookieUI's taint, and what it writes (the action bars' showAllButtons, ExtraAbilityContainer) stays
-- tainted until a reload. Instead a secure layer of ours (SecureActionButtonTemplate, type "click") is laid over one of
-- our buttons while the pointer is on it, out of combat: the player's click on it clicks Blizzard's own micro button in
-- secure code, and our follow-up runs from PostClick after it (on the release, whichever of press or release the
-- template acted on). One layer, parented to UIParent and placed by coordinates - never anchored to our frame, so ours
-- never becomes protected (Panel.lua's Reload layer, the same way). Hidden as the pointer leaves, when the owner hides
-- and at PLAYER_REGEN_DISABLED (still allowed then). Without a layer (combat, no micro button) the owner's own click
-- runs, which only says which key opens the window (Widgets.OpenHint).
--------------------------------------------------------------------------------

local MICRO = {
	talents = { button = "TalentMicroButton", binding = "TOGGLETALENTS", name = "Talents" },
	spellbook = { button = "SpellbookMicroButton", binding = "TOGGLESPELLBOOK", name = "Spellbook" },
	groupfinder = { button = "LFDMicroButton", binding = "TOGGLEGROUPFINDER", name = "Group Finder" },
}

-- "press N (Talents)", else "click Talents on the menu bar": how the player opens one of MICRO's windows.
function Widgets.OpenHint(which)
	local m = MICRO[which]
	if not m then return "" end
	local key = GetBindingKey and GetBindingKey(m.binding)
	if type(key) == "string" and key ~= "" then
		local text = GetBindingText and GetBindingText(key) or key
		return ("press %s (%s)"):format(type(text) == "string" and text or key, m.name)
	end
	return ("click %s on the menu bar"):format(m.name)
end

-- Blizzard's micro button for one of MICRO's windows (nil: not on this client).
function Widgets.MicroButton(which)
	local m = MICRO[which]
	local button = m and _G[m.button]
	if type(button) == "table" and button.Click and not (button.IsForbidden and button:IsForbidden()) then return button end
	return nil
end

local layer -- the one secure layer, over one owner at a time

local function HideLayer()
	if layer and layer:IsShown() and not InCombatLockdown() then layer:Hide() end
end

-- A Button owner's own highlight (the Game Menu button's red glow): the layer has the pointer, so the engine never
-- lights it; held while the layer is over it (report 2026-10-11: the SpookieUI button never lit up).
local function OwnerHighlight(owner, on)
	if type(owner) ~= "table" then return end
	local method = owner[on and "LockHighlight" or "UnlockHighlight"]
	if type(method) == "function" then pcall(method, owner) end
end
Widgets.HideClickLayer = HideLayer

local function Layer()
	if layer then return layer end
	if InCombatLockdown() then return nil end
	layer = CreateFrame("Button", "SpookieUIClickLayer", UIParent, "SecureActionButtonTemplate")
	layer:RegisterForClicks("AnyUp", "AnyDown") -- rulebook: a secure button acts on exactly one of the two
	layer:SetFrameStrata("FULLSCREEN_DIALOG")
	layer:Hide()
	-- The owner (always a frame of ours) keeps its hover look and tooltip while the layer is over it.
	layer:SetScript("OnEnter", function(self)
		local owner = self.owner
		local enter = owner and owner:GetScript("OnEnter") -- own frame: Widgets.ClickLayer's owners are ours
		OwnerHighlight(owner, true)
		if enter then enter(owner) end
	end)
	layer:SetScript("OnLeave", function(self)
		local owner = self.owner
		local leave = owner and owner:GetScript("OnLeave") -- own frame
		OwnerHighlight(owner, false)
		HideLayer()
		if leave and owner:IsShown() then leave(owner) end
	end)
	layer:SetScript("PostClick", function(self, button, down)
		-- The follow-up goes with the press the secure click acted on: the press with ActionButtonUseKeyDown on (the
		-- retail default; rulebook), else the release. A target that hides our owner on the press (the Game Menu's Return
		-- to Game) hides the layer before any release comes (2026-10-09: Esc > SpookieUI did nothing).
		local actsDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")
		if button == "LeftButton" and (down and true or false) ~= (actsDown and true or false) then return end
		if button ~= "LeftButton" and down then return end
		local owner, opts = self.owner, self.opts
		OwnerHighlight(owner, false)
		HideLayer()
		if not (owner and opts) then return end
		if button == "RightButton" then
			if opts.right then opts.right(owner) end
		elseif opts.after then
			opts.after(owner)
		end
	end)
	layer:SetScript("OnUpdate", function(self)
		local owner = self.owner
		if not (owner and owner:IsVisible()) then OwnerHighlight(owner, false) HideLayer() end
	end)
	-- Combat's start only matters while the layer is up (plan 2026-10-12 Task 29: nothing listens while it is hidden).
	layer:HookScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	layer:HookScript("OnHide", function(self) self:UnregisterEvent("PLAYER_REGEN_DISABLED") end)
	layer:SetScript("OnEvent", function(self) if self:IsShown() then OwnerHighlight(self.owner, false) self:Hide() end end)
	return layer
end

-- owner: a Button of ours. opts.target(): the Blizzard button the left click clicks (nil: no layer, the owner's own
-- click runs). opts.ready(owner): lay the layer only when true (the window is not open yet: Blizzard's button toggles).
-- opts.after(owner): our follow-up after the player's left click. opts.right(owner): a right click (no secure action).
-- opts.inset = { left, right, top, bottom }: edges of the owner the layer leaves free (a button of its own there).
function Widgets.ClickLayer(owner, opts)
	owner:HookScript("OnEnter", function(self)
		if InCombatLockdown() then return end
		if layer and layer:IsShown() and layer.owner == self then return end
		if opts.ready and not opts.ready(self) then return end
		local target = opts.target and opts.target()
		if type(target) ~= "table" or not target.Click then return end
		local left, bottom, width, height = self:GetRect()
		if not (left and bottom and width and height) then return end
		local l = Layer()
		if not l then return end
		local inset = opts.inset or { 0, 0, 0, 0 }
		local k = self:GetEffectiveScale() / UIParent:GetEffectiveScale()
		l:ClearAllPoints()
		l:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", (left + inset[1]) * k, (bottom + inset[4]) * k)
		l:SetSize(math.max(1, (width - inset[1] - inset[2]) * k), math.max(1, (height - inset[3] - inset[4]) * k))
		l:SetAttribute("type1", "click")
		l:SetAttribute("clickbutton1", target)
		l.owner, l.opts = self, opts
		l:Show()
	end)
	return owner
end

-- The same for one of MICRO's windows: the left click clicks its micro button.
function Widgets.MicroLayer(owner, which, opts)
	opts = opts or {}
	opts.target = function() return Widgets.MicroButton(which) end
	return Widgets.ClickLayer(owner, opts)
end


-- An icon in a round gold ring, made to sit in it (the user 2026-12-01, after every window got its round icon wrong:
-- "..."). One helper for every window: the ring is Blizzard's Garr_FollowerPortrait_Ring
-- (58 x 58 in the client's atlas table, build 70245), whose opening the icon fills (46 of 58, see below); the icon is cut to its
-- circle by Blizzard's TempPortraitAlphaMask with the icon's own edge trimmed (texcoords 0.07 - 0.93), so it fills the
-- ring's opening edge to edge. size = the ring's outer size; everything scales from it. Without the atlas: the icon
-- alone in its circle. ring.icon, ring:SetIcon(texture).
-- 0.99.416 (the user's close-up 2026-12-06, the planner widget's flask showing past the ring's lower right): measured on
-- the atlas itself (build 71139, docs/mockups/planner-widget-motion/art): the gold band runs from a 40-wide opening to
-- 53 across, its centre a texel up and left of the texture's (the opening's centre 27.5, 27.0 of 0-57), and only a soft
-- shadow lies past it at the lower right. A 52 icon centred on the texture reached into that shadow. The icon is now 46
-- across - under the band all round - and sits on the opening's centre.
local RING_ATLAS, RING_OUTER, RING_INNER = "Garr_FollowerPortrait_Ring", 58, 46
local RING_DX, RING_DY = -1.0, 1.5 -- texels: the opening's centre from the texture's (y up, as SetPoint)
local ICON_TRIM = 0.07
function Widgets.RingIcon(parent, size, level)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(size, size)
	if level then f:SetFrameLevel(level) end
	local inner = math.floor(size * RING_INNER / RING_OUTER + 0.5)
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(inner, inner)
	f.icon:SetPoint("CENTER", f, "CENTER", RING_DX * size / RING_OUTER, RING_DY * size / RING_OUTER)
	f.icon:SetTexCoord(ICON_TRIM, 1 - ICON_TRIM, ICON_TRIM, 1 - ICON_TRIM)
	f.mask = f:CreateMaskTexture()
	f.mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	f.mask:SetAllPoints(f.icon)
	f.icon:AddMaskTexture(f.mask)
	f.border = f:CreateTexture(nil, "OVERLAY")
	f.border:SetAllPoints()
	local ok = pcall(f.border.SetAtlas, f.border, RING_ATLAS)
	if not ok or not f.border:GetAtlas() then f.border:Hide() end
	-- the same helper sat right in the planner widget and 2-4 px off in its prompt (live 2026-12-01, atlas 58 x 58
	-- confirmed): the icon snapped to the pixel grid, its mask did not. Nothing of the three snaps, so they stay together.
	for _, t in ipairs({ f.icon, f.mask, f.border }) do
		if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false) end
		if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
	end
	-- used: how much of the texture's width and height the picture fills, when not all (Blizzard's calendar sheets: 0.7109)
	function f:SetIcon(texture, used)
		self.icon:SetTexture(texture)
		used = used or 1
		self.icon:SetTexCoord(ICON_TRIM * used, (1 - ICON_TRIM) * used, ICON_TRIM * used, (1 - ICON_TRIM) * used)
	end
	return f
end
