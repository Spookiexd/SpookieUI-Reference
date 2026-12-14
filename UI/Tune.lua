-- /spookie tune [page | module | list]: the defaults review (0.98.6; the user approved it 2026-10-21; spec
-- docs/specs/2026-10-21-tune-defaults.md). The addon's author walks every option of the options window one at a time,
-- in menu order, and decides what Spookie's setup (def.defaults) should start with, may change a slider's range and
-- may leave a comment. Nothing in the code changes: the answers are kept in SpookieUIDB.tuneNotes, the bridge uploads
-- them, and they are built into the code by hand.
--
-- The walk (Tune.Steps): every page (Menu.PageKeys), its composed tabs (Menu.Compose), a tab's title switch when it is
-- a module's (its "enabled"), then its sections' options, each one's `with` parts right after it. A step is an option
-- of type check, slider, choice, select or color with a key of ours, or with a get and a set (a game setting, a spell
-- list's tick, a regrouped aura row). Buttons, spell boxes and records (ns.RECORDS) are not settings and are left out;
-- an id already walked is not walked again.
--
-- A note: SpookieUIDB.tuneNotes[module .. "." .. key] (an option without a key: module .. "." .. section .. "/" ..
-- label) = { value, keep, min, max, step, comment, at = time(), ver = ns.VERSION, page, label, was }:
--   Next         value = the value the option has now, keep = whether that is Spookie's default;
--   Keep as is   keep = true, value = Spookie's default (the value now when the option has none of ours);
--   Skip         no decision on the value; a comment or a changed range is still kept (as on Back, a page jump or the
--                window closing);
--   min/max/step the whole range, only when some part of it differs from the option's own; was: the value before
--   the tool first changed it (Undo).
-- Values are plain copies (secrets dropped). SpookieUIDB.tunePlace is the step shown last, SpookieUIDB.tunePoint the
-- window's dragged place. These are SpookieUIDB's own top-level keys, never a setting: profiles, Export whole UI and
-- the import carry only SpookieUIDB.modules (Profiles.lua), so none of them ever holds a note.
--
-- Live: a value set in the window goes through option.set or ns.SetOption exactly as the row's own control does (a
-- tab's title switch through Menu.SetTab, as the options window's own switch), the
-- options window repaints and shows the option's preview scene; the options window shows the step's page and tab with
-- its row marked. Leaving asks nothing: what was set stays the player's live setting; Undo puts a step's value back.
local _, ns = ...

local Tune = {}
ns.Tune = Tune

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("tune")
local Same, Copy = ns.Same, ns.Copy
local issecret = issecretvalue or function() return false end

local WIDTH, PAD, HEADER, BAR = 340, 16, 34, 2
local FACT_X = 120 -- the facts' value column
local INNER = WIDTH - PAD * 2
local LEVEL = 300 -- above the options window (level 20) and everything it lays over itself
local COMMENT_MAX = 200
local TYPES = { check = true, slider = true, choice = true, select = true, color = true }
local CROSS = " > "
local HINT = "Next saves the value above as the default it starts with"

--------------------------------------------------------------------------------
-- The walk
--------------------------------------------------------------------------------

local function Label(option, parent)
	local label = type(option.label) == "string" and option.label ~= "" and option.label or nil
	return label or (parent and parent.label) or option.key or "?"
end

-- The scene of the options window's preview a row belongs to (Panel's SceneOf): its own, its row's, its section's.
local function SceneOf(section, option, parent)
	for _, source in ipairs({ option, parent or false }) do
		if source and type(source.preview) == "string" then return source.preview end
	end
	return type(section.preview) == "string" and section.preview or nil
end

-- Every step in menu order: { id, page, tab, tabTitle, section, label, crumb, type, option, source, parent, module,
-- key, get, set, switch, scene, gameSetting }. A new list each call (the menu's composed pages are cached by Menu).
function Tune.Steps()
	local Tree = ns.Menu
	local out, seen, seenSource = {}, {}, {}
	if not (Tree and Tree.PageKeys and Tree.Compose) then return out end
	local function Add(entry)
		local id = entry.id
		if entry.key then
			if seen[id] then return end
		else
			if seenSource[entry.source] then return end
			local n = 1
			while seen[id] do n = n + 1 id = entry.id .. "#" .. n end
			entry.id = id
		end
		seen[id], seenSource[entry.source] = true, true
		out[#out + 1] = entry
	end
	for _, pageKey in ipairs(Tree.PageKeys()) do
		local page = Tree.Page(pageKey)
		local group = Tree.GroupTitle and Tree.GroupTitle(pageKey)
		local tabs = Tree.Compose(pageKey) or {}
		for tabIndex, tab in ipairs(tabs) do
			local where = {}
			if group then where[#where + 1] = group end
			where[#where + 1] = page.title
			if #tabs > 1 and tab.title then where[#where + 1] = tab.title end
			local module = tab.switch and tab.switch.module
			if module and ns.modules[module] then
				local switch = { key = "enabled", label = "Switch", type = "check" }
				Add({ id = module .. ".enabled", page = pageKey, tab = tabIndex, tabTitle = tab.title, label = "Switch",
					crumb = table.concat(where, CROSS), type = "check", option = switch, source = switch, module = module,
					key = "enabled", switch = true })
			end
			for _, section in ipairs(tab.sections or {}) do
				local function Take(option, parent)
					if type(option) ~= "table" or not TYPES[option.type] then return end
					local mod = option.module or section.module
					if not (mod and ns.modules[mod]) then return end
					local key = option.key
					if key and ns.RECORDS[key] then return end
					if not key and not (option.get and option.set) then return end
					local label = Label(option, parent)
					local crumb = {}
					for i, part in ipairs(where) do crumb[i] = part end
					crumb[#crumb + 1] = section.title
					if parent then crumb[#crumb + 1] = Label(parent) end
					local id = key and (mod .. "." .. key) or (mod .. "." .. tostring(section.title) .. "/" .. (parent and (Label(parent) .. " ") or "") .. label)
					Add({ id = id, page = pageKey, tab = tabIndex, tabTitle = tab.title, section = section.title, label = label,
						crumb = table.concat(crumb, CROSS), type = option.type, option = option, source = option, parent = parent,
						module = mod, key = key, get = option.get, set = option.set, scene = SceneOf(section, option, parent),
						gameSetting = option.gameSetting })
				end
				for _, option in ipairs(section.options or {}) do
					Take(option)
					for _, part in ipairs(type(option) == "table" and option.with or {}) do Take(part, option) end
				end
			end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- Values
--------------------------------------------------------------------------------

-- A plain copy for the SavedVariables: no secrets, tables (colours) copied two levels deep, nothing but numbers,
-- strings and booleans.
local function PlainValue(value, depth)
	if issecret(value) then return nil end
	local kind = type(value)
	if kind == "boolean" or kind == "string" then return value end
	if kind == "number" then return value == value and value or nil end
	if kind == "table" and (depth or 0) < 2 then
		local out = {}
		for k, v in pairs(value) do
			if not issecret(k) and (type(k) == "number" or type(k) == "string") then out[k] = PlainValue(v, (depth or 0) + 1) end
		end
		return out
	end
	return nil
end
Tune.PlainValue = PlainValue

local function Read(s)
	if s.get then
		local ok, value = pcall(s.get)
		if ok then return value end
		return nil
	end
	local db = ns.GetDB(s.module)
	return db and db[s.key]
end
Tune.Read = Read

-- Spookie's default and the neutral one (a fresh install's), and whether the option has defaults of ours at all.
local function Defaults(s)
	local def = s.key and ns.modules[s.module]
	if not def then return nil, nil, false end
	local spookie = def.defaults and def.defaults[s.key]
	return spookie, ns.Defaults(def)[s.key], spookie ~= nil
end
Tune.Defaults = Defaults

local function ColorText(color)
	local r, g, b = tonumber(color[1]), tonumber(color[2]), tonumber(color[3])
	if not (r and g and b) then return "a colour" end
	local function Byte(v) return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5) end
	return ("#%02X%02X%02X"):format(Byte(r), Byte(g), Byte(b))
end

local function ValueText(s, value)
	if issecret(value) then return "?" end
	if value == nil then return "-" end
	if type(value) == "table" then return ColorText(value) end
	local Panel = ns.Panel
	if Panel and Panel.ValueText then
		local ok, text = pcall(Panel.ValueText, s.option, value)
		if ok and type(text) == "string" then return text end
	end
	return tostring(value)
end
Tune.ValueText = ValueText

-- A module's switch that waits for the end of combat (Action bars, the damage meter...: MenuData.AFTER_COMBAT), as the
-- page's switches are refused then.
local function Waits(s)
	if s.key ~= "enabled" or s.set then return false end
	local data, Tree = ns.MenuData, ns.Menu
	local fight = Tree and Tree.InCombat and Tree.InCombat() or InCombatLockdown()
	return fight and data and data.AFTER_COMBAT and data.AFTER_COMBAT[s.module] and true or false
end

local function Notes()
	SpookieUIDB.tuneNotes = type(SpookieUIDB.tuneNotes) == "table" and SpookieUIDB.tuneNotes or {}
	return SpookieUIDB.tuneNotes
end

-- Seconds since 1970 for a note's at (the client's time()).
local function Now()
	local t = type(time) == "function" and time() or nil
	return type(t) == "number" and t or nil
end

local function Decided(note) return type(note) == "table" and (note.value ~= nil or note.keep ~= nil) end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local frame        -- the window (Build)
local steps = {}   -- the walk while the window is open
local index = 1    -- the step shown
local step         -- steps[index]
local was = {}     -- id -> the value before the tool first changed it this session (Undo)
local draft = {}   -- the shown step's comment and range as typed
local shared = {}  -- the widgets every step of a type shares: check, dropdown, swatch
local perOption = setmetatable({}, { __mode = "k" }) -- a choice's or slider's own widget, by its option table
local Render, Go -- defined below

local function Status(text, colorKey)
	if not frame then return end
	frame.status:SetText(text or "")
	frame.status:SetTextColor(Style.Color(colorKey or "muted"))
end

local function Field(parent, width, letters)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(width, 22)
	box:SetAutoFocus(false)
	box:SetMaxLetters(letters or 12)
	Style.Solid(box, "BACKGROUND", "field"):SetAllPoints()
	box.edge = Style.Border(box, "line")
	Style.SetFont(box, Style.UI_FONT, 12, "")
	box:SetTextColor(Style.Color("text"))
	box:SetTextInsets(6, 6, 0, 0)
	box:SetScript("OnEditFocusGained", function(self) self.edge:SetColor("accent") end)
	box:SetScript("OnEditFocusLost", function(self) self.edge:SetColor(self.bad and "danger" or "line") end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	return box
end

local function TextButton(parent, text, onClick)
	local button = CreateFrame("Button", nil, parent)
	button.text = Style.Text(button, 11, "muted")
	button.text:SetPoint("RIGHT")
	button.text:SetText(text)
	button:SetSize(math.ceil(button.text:GetStringWidth()) + 2, 16)
	button:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	button:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	button:SetScript("OnClick", function() Guard(onClick)() end)
	return button
end

-- The option's range: as typed on this step (draft), else as saved, else its own.
local function Range(s)
	local note = Notes()[s.id]
	local o = s.option
	local min = draft.min or (note and note.min) or tonumber(o.min) or 0
	local max = draft.max or (note and note.max) or tonumber(o.max) or 100
	local stepSize = draft.step or (note and note.step) or tonumber(o.step) or 1
	return min, max, stepSize
end

-- A value set in the window: through the row's own way (option.set, else ns.SetOption), then the options window
-- repaints and shows the row's scene. Refused (the control goes back) when the module's switch waits for combat.
local KIND = { check = "boolean", slider = "number", color = "table" }
local function Apply(value, id)
	local s = step
	-- A control's late answer for a step already left (a colour picker or a dropdown list still open) is dropped.
	if not (s and frame and frame:IsShown()) or (id ~= nil and id ~= s.id) then return false end
	if KIND[s.type] and type(value) ~= KIND[s.type] then return false end
	if Waits(s) then
		Status("After combat: this switch is not changed in a fight", "attention")
		Render(true)
		return false
	end
	-- A value past the option's own range (a range widened here) is saved as chosen, set live at the nearest end:
	-- the module was never made for it.
	draft.value = nil
	if s.type == "slider" then
		local lo, hi = tonumber(s.option.min), tonumber(s.option.max)
		local clamped = math.max(lo or value, math.min(hi or value, value))
		if clamped ~= value then draft.value, value = value, clamped end
	end
	local before = Read(s)
	if s.type == "color" and type(value) == "table" and type(before) == "table" and before[4] ~= nil then value[4] = before[4] end
	if was[s.id] == nil then
		local note = Notes()[s.id]
		if note and note.was ~= nil then was[s.id] = note.was else was[s.id] = PlainValue(before) end
	end
	local Tree = ns.Menu
	if s.switch and not s.set and Tree and Tree.SetTab then
		-- the tab's title switch as the options window's own (MenuSwitches.lua M.SetTab): its Blocked, the tab's tiles
		-- turned with it, the switch memory that brings back the player's own values on On
		local ok, why = Tree.SetTab(s.page, s.tab, value and true or false)
		if not ok then
			Status(why == "combat" and "After combat: this switch is not changed in a fight"
				or why == "class" and "This switch is made for another class"
				or why == "none" and "Nothing on this tab can be switched"
				or ("This switch cannot be turned now (%s)"):format(tostring(why)), "attention")
			Render(true)
			return false
		end
	elseif s.set then s.set(value) else ns.SetOption(s.module, s.key, value) end
	local Panel = ns.Panel
	if Panel then
		if Panel.RefreshAll then Panel.RefreshAll() end
		if s.scene and Panel.ShowScene then Panel.ShowScene(s.scene) end
	end
	if draft.value ~= nil then
		Status(("Set live at %s, the end of today's range; Next saves %s"):format(ValueText(s, value), ValueText(s, draft.value)))
	else
		Status("Set live: the options window shows it")
	end
	Render(true)
	return true
end
Tune.Apply = Apply

-- Back to the value from before the tool first changed it.
local function Undo()
	if not step then return end
	local note = Notes()[step.id]
	local old = was[step.id]
	if old == nil and note then old = note.was end
	if old == nil then return end
	if ns.ByPlayer(Apply, Copy(old)) then Status("Undone: back to the value it had before") end
end
Tune.Undo = Undo

-- The step's comment and range as typed, kept in its note (made when needed) without deciding the value.
local TakeRange
local function SaveExtras(s)
	if not s then return end
	if frame and s == step and s.type == "slider" then
		for _, box in ipairs(frame.range) do
			if box:HasFocus() then
				TakeRange(box, box.which)
				box:ClearFocus()
			end
		end
	end
	local notes = Notes()
	local note = notes[s.id]
	local comment = frame and frame.comment:GetText() or draft.comment
	if type(comment) ~= "string" or issecret(comment) then comment = nil end
	comment = comment and comment:gsub("^%s+", ""):gsub("%s+$", "") or nil
	if comment == "" then comment = nil end
	local min, max, stepSize
	if s.type == "slider" then
		local o = s.option
		min, max, stepSize = Range(s)
		if min == tonumber(o.min) and max == tonumber(o.max) and stepSize == tonumber(o.step or 1) then min, max, stepSize = nil, nil, nil end
	end
	local changed = (note and note.comment or nil) ~= comment
		or (note and note.min or nil) ~= min or (note and note.max or nil) ~= max or (note and note.step or nil) ~= stepSize
	if not changed then return note end
	if not note then
		if not (comment or min) then return nil end
		note = {}
		notes[s.id] = note
	end
	note.comment, note.min, note.max, note.step = comment, min, max, stepSize
	note.at, note.ver, note.page, note.label = Now(), ns.VERSION, s.page, s.crumb .. CROSS .. s.label
	if was[s.id] ~= nil and note.was == nil then note.was = PlainValue(was[s.id]) end
	return note
end

-- Next and Keep as is: the decision, with the comment and range.
local function Decide(keep)
	local s = step
	if not s then return end
	local notes = Notes()
	local note = SaveExtras(s) or notes[s.id] or {}
	notes[s.id] = note
	local spookie, _, known = Defaults(s)
	if keep then
		note.keep = true
		if known then note.value = PlainValue(spookie) else note.value = PlainValue(Read(s)) end
	else
		if draft.value ~= nil then note.value = draft.value else note.value = PlainValue(Read(s)) end
		note.keep = known and Same(note.value, spookie) or false
	end
	note.at, note.ver, note.page, note.label = Now(), ns.VERSION, s.page, s.crumb .. CROSS .. s.label
	if was[s.id] ~= nil and note.was == nil then note.was = PlainValue(was[s.id]) end
end

function Tune.Next() Decide(false) Go(index + 1, true) end
function Tune.Keep() Decide(true) Go(index + 1, true) end
function Tune.Skip() SaveExtras(step) Go(index + 1, true) end
function Tune.Back() SaveExtras(step) Go(index - 1, true) end

-- A typed range field: a number, min below max, step above 0 and not past the range.
TakeRange = function(box, which)
	if not step or step.type ~= "slider" then return end
	local typed = tonumber(box:GetText())
	local min, max, stepSize = Range(step)
	local want = { min = min, max = max, step = stepSize }
	if typed then want[which] = typed end
	local why
	if not typed then why = "a number, please"
	elseif want.min >= want.max then why = "min must be below max"
	elseif want.step <= 0 then why = "the step must be above 0"
	elseif want.step > want.max - want.min then why = "the step is larger than the range" end
	box.bad = why ~= nil
	box.edge:SetColor(why and "danger" or (box:HasFocus() and "accent" or "line"))
	if why then
		Status("Range not taken: " .. why, "attention")
		return
	end
	draft[which] = typed
	Status("Range taken; saved with this step")
	Render(true)
end

local function Build()
	local f = CreateFrame("Frame", "SpookieUITune", UIParent)
	f:SetSize(WIDTH, 420)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:SetFrameLevel(LEVEL)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:Hide()
	tinsert(UISpecialFrames, "SpookieUITune") -- Esc closes it
	Style.Solid(f, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(f, "lineHi")
	f:SetScript("OnHide", function(self)
		self:UnregisterEvent("PLAYER_REGEN_DISABLED")
		Guard(function() SaveExtras(step) end)()
	end)
	-- A fight lets go of the keyboard while the window shows (movement keys must not type into the comment or a range
	-- box): what was typed stays in the box.
	f:SetScript("OnShow", function(self) self:RegisterEvent("PLAYER_REGEN_DISABLED") end)
	f:SetScript("OnEvent", Guard(function(self)
		local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
		local up = focus
		while up do
			if up == self then focus:ClearFocus() break end
			up = up.GetParent and up:GetParent() or nil
		end
	end))

	-- Header (the drag handle): the name, the position, x.
	local header = CreateFrame("Frame", nil, f)
	header:SetPoint("TOPLEFT")
	header:SetPoint("TOPRIGHT")
	header:SetHeight(HEADER)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	header:SetScript("OnDragStart", function() f:StartMoving() end)
	header:SetScript("OnDragStop", function()
		f:StopMovingOrSizing()
		local point, _, relativePoint, x, y = f:GetPoint(1)
		local place = { point, relativePoint, x, y }
		if ns.ValidPlace(place) then SpookieUIDB.tunePoint = place end
	end)
	f.title = Style.Text(header, 14, "text")
	f.title:SetPoint("LEFT", PAD, 0)
	f.title:SetText("Tune defaults")
	local close = CreateFrame("Button", nil, header)
	close:SetSize(24, 24)
	close:SetPoint("RIGHT", -8, 0)
	close.text = Style.Text(close, 14, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", function() f:Hide() end)
	f.closeButton = close
	f.count = Style.Text(header, 11, "muted")
	f.count:SetPoint("RIGHT", close, "LEFT", -6, 0)
	-- The progress line: as far as the position.
	local track = Style.Solid(f, "BORDER", "line")
	track:SetPoint("TOPLEFT", 1, -HEADER)
	track:SetPoint("TOPRIGHT", -1, -HEADER)
	track:SetHeight(BAR)
	f.fill = Style.Solid(f, "ARTWORK", "accent")
	f.fill:SetPoint("TOPLEFT", track, "TOPLEFT")
	f.fill:SetHeight(BAR)

	-- The page to jump to, and how many are decided.
	f.pages = Widgets.Dropdown(f, { width = 220, choices = function() return Tune.PageChoices() end,
		onChange = function(value) Guard(Tune.JumpTo)(value) end })
	f.decided = Style.Text(f, 11, "muted")
	f.decided:SetPoint("LEFT", f.pages, "RIGHT", 10, 0)
	f.decided:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
	f.decided:SetJustifyH("RIGHT")
	f.decided:SetWordWrap(false)

	f.crumb = Style.Text(f, 11, "muted")
	f.crumb:SetWidth(INNER)
	f.crumb:SetJustifyH("LEFT")
	f.label = Style.Text(f, 14, "text")
	f.label:SetWidth(INNER)
	f.label:SetJustifyH("LEFT")

	-- Facts: a muted name, a value at FACT_X.
	f.facts = {}
	for i, name in ipairs({ "Now", "Spookie's setup", "Off", "Saved" }) do
		local key = Style.Text(f, 11, "muted")
		key:SetText(name)
		local value = Style.Text(f, 12, "text")
		value:SetJustifyH("LEFT")
		value:SetWidth(WIDTH - FACT_X - PAD - (i == 1 and 40 or 0)) -- the Now line leaves room for Undo
		f.facts[i] = { key = key, value = value }
	end
	f.undo = TextButton(f, "Undo", Undo)
	f.undo:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)

	f.newLabel = Style.Text(f, 11, "muted")
	f.newLabel:SetText("New default")
	f.controlHost = CreateFrame("Frame", nil, f)
	f.controlHost:SetSize(INNER, 24)
	f.controlText = Style.Text(f.controlHost, 12, "text")

	-- A slider's range.
	f.rangeLabel = Style.Text(f, 11, "muted")
	f.rangeLabel:SetText("Min, max, step")
	f.range = {}
	for i, which in ipairs({ "min", "max", "step" }) do
		local box = Field(f, 56, 10)
		box.which = which
		box:SetScript("OnEnterPressed", function(self) Guard(TakeRange)(self, self.which) self:ClearFocus() end)
		box:HookScript("OnEditFocusLost", function(self)
			local text = self:GetText()
			local min, max, stepSize = step and Range(step)
			local now = ({ min = min, max = max, step = stepSize })[self.which]
			if step and tonumber(text) ~= now then Guard(TakeRange)(self, self.which) end
		end)
		f.range[i] = box
	end
	f.rangeWas = Style.Text(f, 11, "muted")

	f.commentLabel = Style.Text(f, 11, "muted")
	f.commentLabel:SetText("Comment")
	f.comment = Field(f, INNER, COMMENT_MAX)
	f.comment:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

	f.status = Style.Text(f, 11, "muted")
	f.status:SetWidth(INNER)
	f.status:SetJustifyH("LEFT")

	-- Footer: Back at the left; at the right the answers (docs/DESIGN.md 4 "Answers"): Next first as the main button,
	-- then Keep as is and Skip.
	f.back = Widgets.Button(f, "Back", function() Guard(Tune.Back)() end)
	f.answers = Widgets.Answers(f, { main = "Next", onMain = function() Guard(Tune.Next)() end, gap = 6,
		middle = { "Keep as is", function() Guard(Tune.Keep)() end }, other = "Skip", onOther = function() Guard(Tune.Skip)() end })
	f.back:SetPoint("BOTTOMLEFT", PAD, PAD)
	f.answers:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	f.next, f.keep, f.skip = f.answers.main, f.answers.middle, f.answers.other
	return f
end

-- The widget for the shown step: its type's own (a choice wider than the window: a dropdown of the same values).
local function Choices()
	local o = step and step.option
	local list = o and o.choices
	if type(list) == "function" then
		local ok, result = pcall(list)
		list = ok and result or nil
	end
	return type(list) == "table" and list or {}
end

local function Control(s)
	local host = frame.controlHost
	local widget
	-- the step the control showed when it was used (a colour picker answers later: the step it was opened on)
	local onChange = function(value) Guard(ns.ByPlayer)(Apply, value, widget and (widget.pickedFor or widget.boundTo)) end
	if s.type == "check" then
		if not shared.check then
			shared.check = Widgets.Checkbox(host, { onChange = onChange })
			shared.check.kind = "check"
			widget = shared.check
		end
		return shared.check
	elseif s.type == "color" then
		if not shared.color then
			shared.color = Widgets.ColorSwatch(host, { onChange = onChange })
			shared.color.kind = "color"
			widget = shared.color
			widget:HookScript("PreClick", function(self) self.pickedFor = self.boundTo end)
		end
		return shared.color
	elseif s.type == "slider" then
		local min, max, stepSize = Range(s)
		local tag = min .. ":" .. max .. ":" .. stepSize
		local cached = perOption[s.option]
		if not (cached and cached.tag == tag) then
			if cached then cached:Hide() end
			cached = Widgets.Slider(host, { min = min, max = max, step = stepSize, onChange = onChange })
			widget = cached
			cached:SetTrackWidth(200)
			cached.tag, cached.kind = tag, "slider"
			perOption[s.option] = cached
		end
		return cached
	elseif s.type == "choice" then
		local cached = perOption[s.option]
		if cached == nil then
			cached = false
			if type(s.option.choices) == "table" then
				local group = Widgets.Segmented(host, { choices = s.option.choices, onChange = onChange })
				widget = group
				group.kind = "choice"
				if (tonumber(group:GetWidth()) or 0) <= INNER then cached = group else group:Hide() end
			end
			perOption[s.option] = cached
		end
		if cached then return cached end
	end
	if not shared.select then
		shared.select = Widgets.Dropdown(host, { width = 220, choices = Choices, onChange = onChange })
		shared.select.kind = "select"
		widget = shared.select
	end
	return shared.select
end

-- Lays the window out for the shown step. keep: the same step again (after a change): the typed fields stay.
Render = function(keep)
	local f = frame
	local s = step
	if not (f and s) then return end
	local notes = Notes()
	local note = notes[s.id]
	local total = #steps
	f.count:SetText(("%d / %d"):format(index, total))
	f.fill:SetWidth(math.max(1, (WIDTH - 2) * index / math.max(1, total)))
	local decided = 0
	for _, each in ipairs(steps) do if Decided(notes[each.id]) then decided = decided + 1 end end
	f.decided:SetText(("%d decided"):format(decided))
	f.pages:SetValue(s.page)

	local y = HEADER + BAR + 12
	f.pages:ClearAllPoints()
	f.pages:SetPoint("TOPLEFT", PAD, -y)
	y = y + 20 + 12
	f.crumb:ClearAllPoints()
	f.crumb:SetPoint("TOPLEFT", PAD, -y)
	f.crumb:SetText(s.crumb)
	y = y + math.max(14, math.ceil(tonumber(f.crumb:GetStringHeight()) or 14)) + 4
	f.label:ClearAllPoints()
	f.label:SetPoint("TOPLEFT", PAD, -y)
	f.label:SetText(s.label)
	y = y + math.max(18, math.ceil(tonumber(f.label:GetStringHeight()) or 18)) + 10

	-- Facts
	local now = Read(s)
	local spookie, neutral, known = Defaults(s)
	local values = { ValueText(s, now) }
	if known then
		values[2], values[3] = ValueText(s, spookie), ValueText(s, neutral)
	elseif s.gameSetting then
		values[2], values[3] = "Blizzard's own setting", "-"
	else
		values[2], values[3] = "not a setting of ours", "-"
	end
	if Decided(note) then
		values[4] = note.keep and "Keep" .. (note.value ~= nil and (" (" .. ValueText(s, note.value) .. ")") or "")
			or ("New default " .. ValueText(s, note.value))
	elseif note then
		values[4] = "Comment or range only"
	end
	for i, fact in ipairs(f.facts) do
		local shown = values[i] ~= nil
		fact.key:SetShown(shown)
		fact.value:SetShown(shown)
		if shown then
			fact.key:ClearAllPoints()
			fact.key:SetPoint("TOPLEFT", PAD, -(y + 1))
			fact.value:ClearAllPoints()
			fact.value:SetPoint("TOPLEFT", FACT_X, -y)
			fact.value:SetText(values[i])
			fact.value:SetTextColor(Style.Color(i == 4 and "ok" or ((i > 1 and not known) and "muted" or "text")))
			if i == 1 then
				f.undo:ClearAllPoints()
				f.undo:SetPoint("TOPRIGHT", -PAD, -(y - 1))
			end
			y = y + math.max(18, math.ceil(tonumber(fact.value:GetStringHeight()) or 14) + 4)
		end
	end
	local before = was[s.id]
	if before == nil and note then before = note.was end
	f.undo:SetShown(before ~= nil and not Same(PlainValue(now), before))
	y = y + 8

	-- New default
	f.newLabel:ClearAllPoints()
	f.newLabel:SetPoint("TOPLEFT", PAD, -y)
	y = y + 16
	f.controlHost:ClearAllPoints()
	f.controlHost:SetPoint("TOPLEFT", PAD, -y)
	local control = Control(s)
	for _, widget in pairs(shared) do if widget ~= control then widget:Hide() end end
	if f.control and (f.control ~= control or not keep) then f.control:Hide() end -- a list it left open closes
	f.control = control
	control.boundTo = s.id
	control:ClearAllPoints()
	control:SetPoint("LEFT", f.controlHost, "LEFT", 0, 0)
	control:Show()
	if s.type == "check" then
		control:SetValue(now and true or false)
		f.controlText:SetText(now and "On" or "Off")
	elseif s.type == "color" then
		control:SetValue(type(now) == "table" and now or { 1, 1, 1 })
		f.controlText:SetText(ValueText(s, now))
	elseif s.type == "slider" then
		local min = Range(s)
		control:SetValue(type(now) == "number" and not issecret(now) and now or min)
		f.controlText:SetText("")
	else
		control:SetValue(now)
		f.controlText:SetText("")
	end
	f.controlText:ClearAllPoints()
	f.controlText:SetPoint("LEFT", control, "RIGHT", 8, 0)
	y = y + 24 + 12

	-- Range (sliders)
	local slider = s.type == "slider"
	f.rangeLabel:SetShown(slider)
	f.rangeWas:SetShown(slider)
	for _, box in ipairs(f.range) do box:SetShown(slider) end
	if slider then
		f.rangeLabel:ClearAllPoints()
		f.rangeLabel:SetPoint("TOPLEFT", PAD, -y)
		y = y + 16
		local min, max, stepSize = Range(s)
		local current = { min, max, stepSize }
		for i, box in ipairs(f.range) do
			box:ClearAllPoints()
			box:SetPoint("TOPLEFT", PAD + (i - 1) * 62, -y)
			if not (keep and box:HasFocus()) then
				box:SetText(tostring(current[i]))
				box.bad = false
				box.edge:SetColor(box:HasFocus() and "accent" or "line")
			end
		end
		local o = s.option
		local changed = min ~= tonumber(o.min) or max ~= tonumber(o.max) or stepSize ~= tonumber(o.step or 1)
		f.rangeWas:ClearAllPoints()
		f.rangeWas:SetPoint("LEFT", f.range[3], "RIGHT", 10, 0)
		f.rangeWas:SetText(changed and ("was %s - %s, step %s"):format(tostring(o.min), tostring(o.max), tostring(o.step or 1)) or "")
		y = y + 22 + 12
	end

	-- Comment
	f.commentLabel:ClearAllPoints()
	f.commentLabel:SetPoint("TOPLEFT", PAD, -y)
	y = y + 16
	f.comment:ClearAllPoints()
	f.comment:SetPoint("TOPLEFT", PAD, -y)
	if not keep then f.comment:SetText(draft.comment or (note and note.comment) or "") end
	y = y + 22 + 10
	f.status:ClearAllPoints()
	f.status:SetPoint("TOPLEFT", PAD, -y)
	y = y + 14 + 12

	f.back:SetEnabled(index > 1)
	f.back:SetAlpha(index > 1 and 1 or 0.35)
	f:SetHeight(y + 24 + PAD)
end

-- The options window on the step's page and tab, its row marked; its preview on the row's scene.
local function Reveal(s)
	local Panel = ns.Panel
	if not (Panel and Panel.ShowPage) then return end
	local target = s.switch and "switch" or { option = s.source }
	local window = Panel.Window and Panel.Window()
	-- never opened in combat (Panel.Toggle: an earlier ADDON_ACTION_BLOCKED); an open one still follows the steps
	if InCombatLockdown() and not (window and window:IsShown()) then return end
	local showing = window and window:IsShown() and Panel.Showing and Panel.Showing(s.page, s.tab)
	if showing and not s.switch and Panel.Reveal then
		Panel.Reveal(s.page, s.source)
	else
		Panel.ShowPage(s.page, { tab = s.tab, target = target, how = showing and "keep" or "jump" })
	end
	if s.scene and Panel.ShowScene then Panel.ShowScene(s.scene) end
end

-- To step i (clamped). moved: from the window's own buttons (the status says when the walk is done).
Go = function(i, moved)
	if #steps == 0 then return end
	local last = #steps
	local done = i > last
	index = math.max(1, math.min(last, i))
	step = steps[index]
	draft = {}
	SpookieUIDB.tunePlace = step.id
	if frame then
		Render()
		Status(done and moved and ("That was the last of %d options. /spookie tune list sums them up."):format(last) or HINT)
	end
	Reveal(step)
end

-- The pages that have steps, for the dropdown: { value = page key, label = "Group > Page" }.
function Tune.PageChoices()
	local out, seen = {}, {}
	local Tree = ns.Menu
	for _, s in ipairs(steps) do
		if not seen[s.page] then
			seen[s.page] = true
			local page = Tree.Page(s.page)
			local group = Tree.GroupTitle and Tree.GroupTitle(s.page)
			out[#out + 1] = { value = s.page, label = (group and (group .. CROSS) or "") .. (page and page.title or s.page) }
		end
	end
	return out
end

-- The first step of a page (and tab, when given).
local function FirstOf(pageKey, tab)
	for i, s in ipairs(steps) do
		if s.page == pageKey and (tab == nil or s.tab == tab) then return i end
	end
	for i, s in ipairs(steps) do
		if s.page == pageKey then return i end
	end
end

function Tune.JumpTo(pageKey, tab)
	local i = FirstOf(pageKey, tab)
	if not i then return false end
	SaveExtras(step)
	Go(i)
	return true
end

-- Where the window opens: its dragged place; else right of the options window when that fits, else the screen's right.
local function Place(f)
	f:ClearAllPoints()
	local saved = SpookieUIDB.tunePoint
	if ns.ValidPlace(saved) and type(saved[1]) == "string" and type(saved[2]) == "string" then
		f:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
		return
	end
	-- compared on the screen: the options window has a scale of its own (Panel.ApplyScale)
	local window = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	local right = window and window:IsShown() and tonumber(window:GetRight())
	local screen = tonumber(UIParent:GetRight())
	local scale, own = window and tonumber(window:GetEffectiveScale()), tonumber(UIParent:GetEffectiveScale())
	if right and screen and scale and own and right * scale + (8 + WIDTH) * own <= (screen - 8) * own then
		f:SetPoint("TOPLEFT", window, "TOPRIGHT", 8, 0)
	else
		f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -16, -120)
	end
end

-- Opens the window: on step i, else where the walk stopped, else the first step.
function Tune.Open(i)
	steps = Tune.Steps()
	if #steps == 0 then
		ns.Print("tune: no options to walk (the options window's pages are not there).")
		return false
	end
	if not i then
		local place = SpookieUIDB.tunePlace
		for n, s in ipairs(steps) do if s.id == place then i = n break end end
	end
	frame = frame or Build()
	local wasShown = frame:IsShown()
	if wasShown then SaveExtras(step) end
	index = i or 1
	step = steps[math.max(1, math.min(#steps, index))]
	-- the options window first (its place decides ours), on the step's page
	Go(index)
	if not wasShown then
		Place(frame)
		frame:Show()
		Motion.Forget(frame)
		Motion.Rise(frame)
	end
	return true
end

function Tune.Close()
	if frame and frame:IsShown() then frame:Hide() end
end

-- What the self-test and the harness read.
function Tune.Frame() return frame end
function Tune.Current() return step, index, #steps end
function Tune.Control() return frame and frame.control end
function Tune.Go(i) Go(i) end

--------------------------------------------------------------------------------
-- /spookie tune list
--------------------------------------------------------------------------------

local function PrintList()
	local notes = Notes()
	local all = Tune.Steps()
	local known = {}
	local pages, order = {}, {}
	local decided, kept, new, ranges, comments = 0, 0, 0, 0, 0
	for _, s in ipairs(all) do
		known[s.id] = true
		if not pages[s.page] then
			pages[s.page] = { total = 0, decided = 0, notes = 0 }
			order[#order + 1] = s.page
		end
		local p = pages[s.page]
		p.total = p.total + 1
		local note = notes[s.id]
		if type(note) == "table" then
			p.notes = p.notes + 1
			if Decided(note) then
				p.decided = p.decided + 1
				decided = decided + 1
				if note.keep then kept = kept + 1 else new = new + 1 end
			end
			if note.min or note.max or note.step then ranges = ranges + 1 end
			if note.comment then comments = comments + 1 end
		end
	end
	local gone = 0
	for id in pairs(notes) do if not known[id] then gone = gone + 1 end end
	ns.Print(("tune: %d of %d options decided (%d kept, %d new defaults), %d ranges changed, %d comments."):format(
		decided, #all, kept, new, ranges, comments))
	local place = SpookieUIDB.tunePlace
	for n, s in ipairs(all) do
		if s.id == place then
			ns.Print(("  stopped at %s%s%s (%d / %d) - /spookie tune goes on from there"):format(s.crumb, CROSS, s.label, n, #all))
			break
		end
	end
	local Tree = ns.Menu
	for _, key in ipairs(order) do
		local p = pages[key]
		if p.notes > 0 then
			local page = Tree.Page(key)
			ns.Print(("  %s: %d of %d decided"):format(page and page.title or key, p.decided, p.total))
		end
	end
	if gone > 0 then ns.Print(("  %d notes are for options no longer in the window"):format(gone)) end
	ns.Print("  kept in SpookieUIDB.tuneNotes (SavedVariables); /reload writes them to disk.")
end

function Tune.Command(rest)
	local word = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if word:lower() == "list" then PrintList() return end
	if word == "" then Tune.Open() return end
	local Tree = ns.Menu
	local key, tab = Tree.Resolve(word)
	if not (key and Tree.Page(key)) then
		ns.Print(("tune: no page '%s' (a page or module id, e.g. enemyPlates, or list)"):format(word))
		return
	end
	steps = Tune.Steps()
	local i = FirstOf(key, tab)
	if not i then
		ns.Print(("tune: %s has no options to set"):format(Tree.Page(key).title))
		return
	end
	Tune.Open(i)
end

ns.Slash.Register("tune", function(rest) Guard(Tune.Command)(rest) end,
	"walk every option and set the default it should start with (saved for the author)", "[page | list]")
