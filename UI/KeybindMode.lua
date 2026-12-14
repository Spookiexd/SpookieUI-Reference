-- Keybind mode (/kb; the user 2026-11-07: "..."; design
-- docs/mockups/keybind-mode.html + .png, approved with its four choices). SpookieUI's own mode, as Bartender's and
-- Dominos' /kb: point at a button, press a key.
--
-- Why our own: Blizzard's Quick Keybind Mode cannot be opened from addon code. QuickKeybindFrame:Show() runs its OnShow
-- under our taint (ShowAllActionButtonGrids, ExtraActionBar_ForceShowIfNeeded: the bars stay tainted until a reload),
-- and a secure macro button running /run is insecure code too (rulebook "Blizzard windows: opened by the player").
--
-- How it binds: as Blizzard's KeybindListener:ProcessInput (Blizzard_Settings_Shared/Blizzard_Keybindings.lua) does,
-- in the button's binding context (C_KeyBindings.GetBindingContextForAction): the button's keys are cleared, the new
-- chord (CreateKeyChordStringUsingMetaKeyState) is taken off whatever had it, bound as the first key, and the second key
-- goes back. A key that already belonged to another command says where it came from. Esc on a button clears its keys.
-- Save writes the set in use (SaveBindings(GetCurrentBindingSet())); Cancel puts back the saved set (LoadBindings), so
-- the keys as they were when the mode opened. The approved choices: Esc with no button under the pointer saves and
-- closes; the set (Account keys / Character keys) is shown, never switched here; a new key replaces the first key and
-- the second stays; no Reset to default (it is the whole game's; Blizzard's Keybindings window has it).
--
-- What is bindable: the buttons of Blizzard's action bars (ACTIONBUTTON, MULTIACTIONBAR1-7BUTTON - names by bar from
-- Blizzard_ActionBar ActionBar.lua / MultiActionBars.xml), the stance bar (SHAPESHIFTBUTTON), the pet bar
-- (BONUSACTIONBUTTON), the extra action button, the main bar's page arrows (NEXTACTIONPAGE / PREVIOUSACTIONPAGE) and
-- our extra pet bar (CLICK SpookieUIExtraPetBarButtonN:LeftButton, Bindings.xml). An empty slot a bar hides keeps its
-- container shown: there a stand-in of ours (Blizzard's empty-slot art) is drawn, so the slot can be bound before it is
-- filled.
--
-- Nothing of Blizzard's buttons is written or called: each is read for its place (GetRect) and what is on its slot.
-- The marks are frames of ours on UIParent, placed by coordinates over each button (never anchored to one: a protected
-- frame would make ours protected), Blizzard's own Quick Keybind mark (UI-HUD-ActionBar-IconFrame-Mouseover, additive)
-- at 0.5, 1.0 under the pointer. They take the mouse while the mode is open, so a click there never casts; mouse
-- buttons 3-5 and the wheel bind, left and right click never do. The keyboard: one frame of ours that lets every key
-- through (SetPropagateKeyboardInput) except a key it handles - any key while the pointer is on a button, and Esc - the
-- way UI/MoveMode.lua does (UI/Search.lua's 0.24 lesson: a frame that holds the keyboard must never keep keys). The key
-- bound to Screen Shot still takes the screenshot.
--
-- Combat: PLAYER_REGEN_DISABLED (before the lockdown) saves and closes at once, without motion; a save the lockdown
-- caught waits for PLAYER_REGEN_ENABLED. /kb in combat says it opens out of combat. Edit Mode or Blizzard's Quick
-- Keybind Mode opening saves and closes ours (EventRegistry). Events only while the mode is open; pet, stance, page and
-- slot changes rescan the buttons a frame later (never inside the event).
--
-- The box: 300 x 166, ours (flat tokens), centred 40 over the bars at the bottom; its title row drags it and the place
-- is kept (General's keybindPoint, the box's centre from the screen's centre). Motion: arrive 200 ms ease-out from 6
-- lower, leave 140 ms ease-in 4 down; the marks fade to 0.5 as the box arrives; under the pointer 0.5 -> 1 in 120 ms,
-- back in 80. Key presses change the text at once.
--
-- /spookie probe keybind: the binding set, every bar's buttons and stand-ins (do hidden slots report a place?), what is
-- read on a slot, and the last binds this session (did the wheel bind? did a combat save wait?).

local _, ns = ...

local KB = {}
ns.KeybindMode = KB

local Guard = ns.Guard("keybind mode")
local Plain, Call = ns.Plain, ns.Call

local BOX_W, BOX_H = 300, 166
local REST, HOVER = 0.5, 1
local ARRIVE, LEAVE = 0.2, 0.14
local MARK_ATLAS = "UI-HUD-ActionBar-IconFrame-Mouseover"
local LOG_MAX = 12

-- Blizzard's bars: the frame, the buttons' global name, the binding prefix, how many (ActionBar.lua names them so).
local BARS = {
	{ bar = "MainActionBar", button = "ActionButton", command = "ACTIONBUTTON", count = 12, stand = true },
	{ bar = "MultiBarBottomLeft", button = "MultiBarBottomLeftButton", command = "MULTIACTIONBAR1BUTTON", count = 12, stand = true },
	{ bar = "MultiBarBottomRight", button = "MultiBarBottomRightButton", command = "MULTIACTIONBAR2BUTTON", count = 12, stand = true },
	{ bar = "MultiBarRight", button = "MultiBarRightButton", command = "MULTIACTIONBAR3BUTTON", count = 12, stand = true },
	{ bar = "MultiBarLeft", button = "MultiBarLeftButton", command = "MULTIACTIONBAR4BUTTON", count = 12, stand = true },
	{ bar = "MultiBar5", button = "MultiBar5Button", command = "MULTIACTIONBAR5BUTTON", count = 12, stand = true },
	{ bar = "MultiBar6", button = "MultiBar6Button", command = "MULTIACTIONBAR6BUTTON", count = 12, stand = true },
	{ bar = "MultiBar7", button = "MultiBar7Button", command = "MULTIACTIONBAR7BUTTON", count = 12, stand = true },
	{ bar = "StanceBar", button = "StanceButton", command = "SHAPESHIFTBUTTON", count = 10, kind = "stance" },
	{ bar = "PetActionBar", button = "PetActionButton", command = "BONUSACTIONBUTTON", count = 10, kind = "pet" },
}
local EXTRA_PET = "SpookieUIExtraPetBarButton" -- Modules/QoL/PetBar.lua
local MODS = { ALT = "Alt", CTRL = "Ctrl", SHIFT = "Shift", META = "Cmd" }

local open = false
local entries = {}      -- the bindable buttons now, in scan order
local hover             -- the entry under the pointer
local changed = false   -- a key was bound or cleared since the mode opened
local out               -- the output line: { text, tone }
local box, keys, events
local marks = {}        -- pool of mark frames
local rescanQueued = false
local pendingSave = false
local hooked = false
local log = {}          -- the last binds: { key, command, ok, note }

local function InCombat() return InCombatLockdown() and true or false end

local function EaseIn(t) return t * t end

--------------------------------------------------------------------------------
-- Reading: places, names, keys
--------------------------------------------------------------------------------

-- A frame's rect in UIParent units, or nil (not placed, secret, or no size).
local function Rect(frame)
	if type(frame) ~= "table" or not frame.GetRect then return nil end
	local ok, l, b, w, h = pcall(frame.GetRect, frame)
	if not ok then return nil end
	l, b, w, h = Plain(l, "number"), Plain(b, "number"), Plain(w, "number"), Plain(h, "number")
	if not (l and b and w and h) or w <= 0 or h <= 0 then return nil end
	local fs = Plain(Call(frame.GetEffectiveScale, frame), "number")
	local us = Plain(UIParent:GetEffectiveScale(), "number")
	local k = (fs and us and us > 0) and fs / us or 1
	return { l = l * k, b = b * k, w = w * k, h = h * k }
end

local function Visible(frame)
	return type(frame) == "table" and frame.IsVisible and Plain(Call(frame.IsVisible, frame), "boolean") == true
end

local function BindingName(command)
	local name = rawget(_G, "BINDING_NAME_" .. command)
	if type(name) == "string" and name ~= "" then return name end
	return command
end
KB.BindingName = BindingName

-- "SHIFT-MOUSEWHEELUP" -> "Shift-Mouse Wheel Up": modifiers by name, the key by the game's KEY_ text where it has one.
local function KeyText(key)
	if type(key) ~= "string" then return "" end
	local parts, rest = {}, key
	while true do
		local mod, tail = rest:match("^(%u+)%-(.+)$")
		if not (mod and MODS[mod]) then break end
		parts[#parts + 1] = MODS[mod]
		rest = tail
	end
	local text = rawget(_G, "KEY_" .. rest)
	parts[#parts + 1] = type(text) == "string" and text ~= "" and text or rest
	return table.concat(parts, "-")
end
KB.KeyText = KeyText

local function Context(command)
	local get = C_KeyBindings and C_KeyBindings.GetBindingContextForAction
	return get and Call(get, command) or nil
end

-- The command's keys (one or two), plain strings.
local function KeysOf(command)
	local context = Context(command)
	local k1, k2 = Call(GetBindingKey, command, nil, context)
	k1, k2 = Plain(k1, "string"), Plain(k2, "string")
	if not k1 then k1, k2 = k2, nil end
	return k1, k2, context
end

local function SpellName(id)
	id = Plain(id, "number")
	if not id then return nil end
	return Plain(Call(C_Spell and C_Spell.GetSpellName, id), "string")
end

-- What is on the button now, as a word for the box ("Arcane Shot", "Empty"); "" when there is nothing to say.
local function What(entry)
	local button = entry.button
	if entry.kind == "pet" then
		local name, _, isToken = Call(GetPetActionInfo, entry.index)
		name = Plain(name, "string")
		if not name then return "Empty" end
		if Plain(isToken, "boolean") then name = Plain(rawget(_G, name), "string") or name end
		return name
	elseif entry.kind == "stance" then
		local _, _, _, spellID = Call(GetShapeshiftFormInfo, entry.index)
		return SpellName(spellID) or "Empty"
	elseif entry.kind == "action" or entry.kind == "extra" then
		-- (our extra bars keep their slot as button.slot - Modules/Bars/ExtraBars.lua)
		local slot = type(button) == "table" and (Plain(button.action, "number") or Plain(button.slot, "number"))
		if not slot then return "" end
		if not Plain(Call(HasAction, slot), "boolean") then return "Empty" end
		local kind, id = Call(GetActionInfo, slot)
		kind = Plain(kind, "string")
		if kind == "spell" then return SpellName(id) or "" end
		if kind == "macro" then return Plain(Call(GetActionText, slot), "string") or "Macro" end
		if kind == "item" then
			id = Plain(id, "number")
			return id and Plain(Call(C_Item and C_Item.GetItemNameByID, id), "string") or ""
		end
		return ""
	end
	return ""
end
KB.What = What

-- Every bindable button shown now: { command, name, kind, index, button, rect, stand }.
local function Scan()
	local list = {}
	local function Add(entry)
		if entry.rect then list[#list + 1] = entry end
	end
	for _, spec in ipairs(BARS) do
		local bar = rawget(_G, spec.bar)
		if Visible(bar) then
			for i = 1, spec.count do
				local button = rawget(_G, spec.button .. i)
				local entry = { command = spec.command .. i, kind = spec.kind or "action", index = i, button = button }
				if Visible(button) then
					entry.rect = Rect(button)
				elseif spec.stand then
					-- an empty slot the bar hides: its container stays (ActionBar.lua ActionBarButtonContainerTemplate)
					local container = rawget(_G, spec.bar .. "ButtonContainer" .. i)
					if Visible(container) then entry.rect, entry.stand = Rect(container), true end
				end
				entry.name = BindingName(entry.command)
				Add(entry)
			end
		end
	end
	local extra = rawget(_G, "ExtraActionButton1")
	if Visible(extra) then Add({ command = "EXTRAACTIONBUTTON1", kind = "extra", button = extra, rect = Rect(extra), name = BindingName("EXTRAACTIONBUTTON1") }) end
	local main = rawget(_G, "MainActionBar")
	local pages = type(main) == "table" and rawget(main, "ActionBarPageNumber")
	if type(pages) == "table" then
		for key, command in pairs({ UpButton = "NEXTACTIONPAGE", DownButton = "PREVIOUSACTIONPAGE" }) do
			local arrow = rawget(pages, key)
			if Visible(arrow) then Add({ command = command, kind = "page", button = arrow, rect = Rect(arrow), name = BindingName(command) }) end
		end
	end
	for i = 1, 12 do
		local button = rawget(_G, EXTRA_PET .. i)
		if type(button) ~= "table" then break end
		if Visible(button) then
			local command = "CLICK " .. EXTRA_PET .. i .. ":LeftButton"
			Add({ command = command, kind = "ours", button = button, rect = Rect(button), name = BindingName(command) })
		end
	end
	-- Our extra action bars 9-12 (Modules/Bars/ExtraBars.lua): a CLICK binding per button (Bindings.xml). Left out
	-- before 0.99.344 - the user 2026-12-02: "..." (pointing at SpookieUIBar9 did nothing).
	local EB = ns.ExtraBars
	for _, bar in ipairs(EB and EB.Bars and EB.Bars() or {}) do
		if Visible(EB.Holder(bar.n)) then
			for i = 1, 12 do
				local button = EB.Button(bar.n, i)
				if Visible(button) and type(button.GetName) == "function" then
					local command = "CLICK " .. button:GetName() .. ":LeftButton"
					Add({ command = command, kind = "action", index = i, button = button, rect = Rect(button),
						name = ("Action Bar %d Button %d"):format(bar.n, i) })
				end
			end
		end
	end
	return list
end
KB.Scan = Scan

--------------------------------------------------------------------------------
-- The box
--------------------------------------------------------------------------------

local Style, Widgets, Motion

local function Settings() return ns.GetDB and ns.GetDB("launchers") or nil end

-- The default place: centred, 40 over the highest bar button in the lower half of the screen.
local function DefaultY()
	local H = Plain(UIParent:GetHeight(), "number") or 768
	local top
	for _, entry in ipairs(entries) do
		local t = entry.rect.b + entry.rect.h
		if t < H / 2 and (not top or t > top) then top = t end
	end
	return (top or 150) + 40 + BOX_H / 2 - H / 2
end

local function Place(dy)
	local p = Settings() and Settings().keybindPoint
	local x, y
	if type(p) == "table" and Plain(p[1], "number") and Plain(p[2], "number") then x, y = p[1], p[2] else x, y = 0, DefaultY() end
	box:ClearAllPoints()
	box:SetPoint("CENTER", UIParent, "CENTER", x, y + (dy or 0))
end

local function KeyCap(parent)
	local cap = CreateFrame("Frame", nil, parent)
	cap:SetHeight(18)
	Style.Solid(cap, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(cap, "lineHi")
	cap.text = Style.Text(cap, 12, "text")
	cap.text:SetPoint("CENTER")
	return cap
end

local function Rule(parent, y)
	local rule = Style.Solid(parent, "BORDER", "hair")
	rule:SetPoint("TOPLEFT", 0, -y)
	rule:SetPoint("TOPRIGHT", 0, -y)
	rule:SetHeight(1)
end

local Render -- below

local function Build()
	if box then return box end
	Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
	box = CreateFrame("Frame", "SpookieUIKeybindMode", UIParent)
	box:SetSize(BOX_W, BOX_H)
	box:SetFrameStrata("DIALOG")
	box:SetToplevel(true)
	box:SetClampedToScreen(true)
	box:SetMovable(true)
	box:SetDontSavePosition(true) -- placed by Place() on every open; the client's layout cache keeps nothing
	box:EnableMouse(true)
	box:Hide()
	Style.Solid(box, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(box, "lineHi")
	box.title = Style.Text(box, 14, "text")
	box.title:SetPoint("TOPLEFT", 16, -10)
	box.title:SetText("Keybind mode")
	box.set = CreateFrame("Frame", nil, box)
	box.set:SetSize(110, 14)
	box.set:SetPoint("TOPRIGHT", -16, -12)
	box.set.text = Style.Text(box.set, 11, "muted")
	box.set.text:SetPoint("RIGHT")
	box.set.text:SetJustifyH("RIGHT")
	box.set:EnableMouse(true)
	box.set:SetScript("OnEnter", function(self)
		self.text:SetTextColor(Style.Color("text"))
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self.character and "Saved for this character only." or "Saved for your account.", 1, 1, 1, 1, true)
		GameTooltip:AddLine("Options > Keybindings switches it.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	box.set:SetScript("OnLeave", function(self)
		self.text:SetTextColor(Style.Color("muted"))
		GameTooltip:Hide()
	end)
	Rule(box, 36)
	Rule(box, 124)
	-- the title row drags the box; the place is kept
	local drag = CreateFrame("Frame", nil, box)
	drag:SetPoint("TOPLEFT")
	drag:SetPoint("TOPRIGHT", box.set, "TOPLEFT", -4, 0)
	drag:SetHeight(36)
	drag:EnableMouse(true)
	drag:RegisterForDrag("LeftButton")
	drag:SetScript("OnDragStart", function() if not InCombat() then box:StartMoving() end end)
	drag:SetScript("OnDragStop", Guard(function()
		box:StopMovingOrSizing()
		local db = Settings()
		local cx, cy = box:GetCenter()
		local ux, uy = UIParent:GetCenter()
		cx, cy, ux, uy = Plain(cx, "number"), Plain(cy, "number"), Plain(ux, "number"), Plain(uy, "number")
		if db and cx and cy and ux and uy then
			local k = (Plain(box:GetEffectiveScale(), "number") or 1) / (Plain(UIParent:GetEffectiveScale(), "number") or 1)
			db.keybindPoint = { math.floor(cx * k - ux + 0.5), math.floor(cy * k - uy + 0.5) }
		end
		Place()
	end))
	box.name = Style.Text(box, 14, "text")
	box.name:SetPoint("TOPLEFT", 16, -48)
	box.name:SetWordWrap(false)
	box.name:SetJustifyH("LEFT")
	box.what = Style.Text(box, 12, "muted")
	box.what:SetPoint("LEFT", box.name, "RIGHT", 8, 0)
	box.what:SetPoint("RIGHT", box, "RIGHT", -16, 0)
	box.what:SetWordWrap(false)
	box.what:SetJustifyH("LEFT")
	box.caps = { KeyCap(box), KeyCap(box) }
	box.caps[1]:SetPoint("TOPLEFT", 16, -72)
	box.caps[2]:SetPoint("LEFT", box.caps[1], "RIGHT", 4, 0)
	box.tip = Style.Text(box, 12, "muted")
	box.tip:SetPoint("TOPLEFT", 16, -73)
	box.out = Style.Text(box, 12, "text")
	box.out:SetPoint("TOPLEFT", 16, -98)
	box.out:SetPoint("RIGHT", -16, 0)
	box.out:SetWordWrap(false)
	box.out:SetJustifyH("LEFT")
	box.hint = Style.Text(box, 11, "muted")
	box.hint:SetPoint("TOPLEFT", 16, -137)
	-- The answers (docs/DESIGN.md 4 "Answers"): Save first, on the left, as the main button; Cancel after it.
	box.answers = Widgets.Answers(box, { main = "Save", onMain = Guard(function() KB.Close("save") end),
		other = "Cancel", onOther = Guard(function() if changed then KB.Close("cancel") end end) })
	box.answers:SetPoint("BOTTOMRIGHT", -16, 9)
	box.save, box.cancel = box.answers.main, box.answers.other
	box.cancel:SetScript("OnEnter", function(self) if changed then self.text:SetTextColor(Style.Color("text")) end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Put back the keys you had when keybind mode opened", 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	box.cancel:SetScript("OnLeave", function(self)
		self.text:SetTextColor(Style.Color(changed and "muted" or "faint"))
		GameTooltip:Hide()
	end)
	return box
end

local function ColorCode(key) return ns.Hex(Style.Color(key)) end

function Render()
	if not box then return end
	local character = Plain(Call(GetCurrentBindingSet), "number") == 2 -- Enum.BindingSet.Character
	box.set.character = character
	box.set.text:SetText(character and "Character keys" or "Account keys")
	for _, cap in ipairs(box.caps) do cap:Hide() end
	box.tip:Hide()
	if hover then
		box.name:SetTextColor(Style.Color("text"))
		box.name:SetText(hover.name)
		local what = What(hover)
		box.what:SetText(what)
		local k1, k2 = KeysOf(hover.command)
		local shown = 0
		for _, key in ipairs({ k1, k2 }) do
			shown = shown + 1
			local cap = box.caps[shown]
			cap.text:SetText(KeyText(key))
			cap:SetWidth(math.ceil(cap.text:GetStringWidth()) + 12)
			cap:Show()
		end
		if shown == 0 then
			box.tip:SetText("Not bound")
			box.tip:Show()
		end
		box.hint:SetText(ColorCode("text") .. "Esc|r clears this button")
	else
		box.name:SetTextColor(Style.Color("muted"))
		box.name:SetText("Point at a button")
		box.what:SetText("")
		box.tip:SetText("Then press a key, mouse button or wheel")
		box.tip:Show()
		box.hint:SetText(ColorCode("text") .. "Esc|r saves and closes")
	end
	if out then
		box.out:SetText(out[1])
		box.out:SetTextColor(Style.Color(out[2] or "text"))
	else
		box.out:SetText("")
	end
	box.cancel.text:SetTextColor(Style.Color(changed and (box.cancel:IsMouseOver() and "text" or "muted") or "faint"))
end
KB.Render = function() Render() end

--------------------------------------------------------------------------------
-- Binding
--------------------------------------------------------------------------------

local function Log(key, command, ok, note)
	table.insert(log, 1, { key = key, command = command, ok = ok, note = note, combat = InCombat() })
	while #log > LOG_MAX do table.remove(log) end
end

local function Say(text, tone)
	out = { text, tone }
	Render()
end

local function RefreshStand()
	for _, mark in ipairs(marks) do
		if mark:IsShown() and mark.entry and mark.entry.stand then
			local k1 = KeysOf(mark.entry.command)
			mark.hotkey:SetText(k1 and (Plain(Call(GetBindingText, k1, 1), "string") or k1) or "")
		end
	end
end

-- KeybindListener:ProcessInput, our way: input is a key or a converted mouse button ("BUTTON4", "MOUSEWHEELUP").
local function Bind(input)
	local entry = hover
	if not (open and entry) or InCombat() then return end
	local command = entry.command
	local newKey = Plain(Call(CreateKeyChordStringUsingMetaKeyState, input), "string") or input
	local k1, k2, context = KeysOf(command)
	if k1 == newKey then
		Say(KeyText(newKey) .. " is already here", "muted")
		return
	end
	local from = Plain(Call(GetBindingAction, newKey, nil, context), "string")
	if from == "" or from == command then from = nil end
	-- the other command's keys in their order, read before anything is cleared (a refusal puts them back as they were)
	local f1, f2, fromContext
	if from then f1, f2, fromContext = KeysOf(from) end
	if k1 then Call(SetBinding, k1, nil, context) end
	if k2 then Call(SetBinding, k2, nil, context) end
	Call(SetBinding, newKey, nil, context) -- off whatever had it
	local ok = Call(SetBinding, newKey, command, context) and true or false
	if not ok then
		-- refused (the wheel on a command that cannot take it): everything back as it was, in Blizzard's order
		-- (first key, then second), so neither button's hotkey label swaps
		if k1 then Call(SetBinding, k1, command, context) end
		if k2 then Call(SetBinding, k2, command, context) end
		if from then
			fromContext = fromContext or context
			if f1 then Call(SetBinding, f1, nil, fromContext) end
			if f2 then Call(SetBinding, f2, nil, fromContext) end
			if f1 then Call(SetBinding, f1, from, fromContext) end
			if f2 then Call(SetBinding, f2, from, fromContext) end
			if not (f1 or f2) then Call(SetBinding, newKey, from, fromContext) end
		end
		Log(newKey, command, false)
		Say(KeyText(newKey) .. " can't be bound to this", "danger")
		RefreshStand()
		return
	end
	if k2 and k2 ~= newKey then Call(SetBinding, k2, command, context) end -- the second key stays second
	changed = true
	Log(newKey, command, true, from)
	if from then
		Say(KeyText(newKey) .. " bound, taken from " .. BindingName(from), "attention")
	elseif k1 and k1 ~= newKey then
		Say(KeyText(newKey) .. " bound, was " .. KeyText(k1), "ok")
	else
		Say(KeyText(newKey) .. " bound", "ok")
	end
	RefreshStand()
end
KB.Bind = Bind

local function Clear()
	local entry = hover
	if not (open and entry) or InCombat() then return end
	local k1, k2, context = KeysOf(entry.command)
	if not k1 then
		Say("No key to clear", "muted")
		return
	end
	Call(SetBinding, k1, nil, context)
	if k2 then Call(SetBinding, k2, nil, context) end
	changed = true
	Log("ESCAPE", entry.command, true, "cleared")
	Say("Cleared " .. KeyText(k1) .. (k2 and (" and " .. KeyText(k2)) or ""), "text")
	RefreshStand()
end
KB.Clear = Clear

local function SaveNow()
	pendingSave = false
	Call(SaveBindings, Call(GetCurrentBindingSet))
	if ns.Package and ns.Package.KeysChanged then ns.Package.KeysChanged() end -- the UI package reads the keys again
end

--------------------------------------------------------------------------------
-- Marks
--------------------------------------------------------------------------------

local function Glow(mark, to, duration, ease)
	local from = mark.glow:GetAlpha() or 0
	Motion.Run(mark, "glow", duration, 0, function(p) mark.glow:SetAlpha(from + (to - from) * p) end, nil, ease)
end

local function NewMark()
	local mark = CreateFrame("Frame", nil, UIParent)
	mark:SetFrameStrata("HIGH")
	mark:EnableMouse(true)
	mark:EnableMouseWheel(true)
	-- a frame, not a button: the mouse buttons are read on the press below, and a click never casts through a mark
	mark.slot = mark:CreateTexture(nil, "BACKGROUND")
	mark.slot:SetAllPoints()
	mark.slot:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	mark.slotArt = mark:CreateTexture(nil, "BORDER")
	mark.slotArt:SetAllPoints()
	mark.slotArt:SetAtlas("ui-hud-actionbar-iconframe-slot")
	mark.hotkey = mark:CreateFontString(nil, "ARTWORK", "NumberFontNormalSmallGray")
	mark.hotkey:SetPoint("TOPRIGHT", -3, -3)
	mark.glow = mark:CreateTexture(nil, "OVERLAY")
	mark.glow:SetAllPoints()
	mark.glow:SetAtlas(MARK_ATLAS)
	mark.glow:SetBlendMode("ADD")
	mark.glow:SetAlpha(0)
	mark:SetScript("OnEnter", Guard(function(self)
		if not open then return end
		if hover and hover ~= self.entry and hover.mark then Glow(hover.mark, REST, 0.08) end
		hover = self.entry
		hover.mark = self
		out = nil
		Glow(self, HOVER, 0.12)
		Render()
	end))
	mark:SetScript("OnLeave", Guard(function(self)
		if not open or hover ~= self.entry then return end
		Glow(self, REST, 0.08)
		hover = nil
		out = nil
		Render()
	end))
	mark:SetScript("OnMouseDown", Guard(function(self, button)
		if not open or hover ~= self.entry then return end
		local key = Plain(Call(GetConvertedKeyOrButton, button), "string") or button
		if key == "BUTTON1" or key == "BUTTON2" then
			Say("Left and right click can't be bound", "muted")
			return
		end
		Bind(key)
	end))
	mark:SetScript("OnMouseWheel", Guard(function(self, delta)
		if not open or hover ~= self.entry then return end
		Bind(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
	end))
	marks[#marks + 1] = mark
	return mark
end

-- The marks over every bindable button now; a button new since the last scan fades in, the others stay as they are.
local function LayMarks(fadeIn)
	local wanted = {}
	for _, entry in ipairs(entries) do wanted[entry.command] = entry end
	local byCommand = {}
	for _, mark in ipairs(marks) do
		if mark:IsShown() and mark.entry and wanted[mark.entry.command] and not byCommand[mark.entry.command] then
			byCommand[mark.entry.command] = mark
		elseif mark:IsShown() then
			Motion.Stop(mark, "glow")
			mark:Hide()
			mark.entry = nil
		end
	end
	local free = {}
	for _, mark in ipairs(marks) do if not mark:IsShown() then free[#free + 1] = mark end end
	local hoverCommand = hover and hover.command
	hover = nil
	for _, entry in ipairs(entries) do
		local mark = byCommand[entry.command]
		local fresh = false
		if not mark then
			mark = table.remove(free) or NewMark()
			fresh = true
		end
		mark.entry = entry
		entry.mark = mark
		mark:ClearAllPoints()
		mark:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", entry.rect.l, entry.rect.b)
		mark:SetSize(entry.rect.w, entry.rect.h)
		mark.slot:SetShown(entry.stand == true)
		mark.slotArt:SetShown(entry.stand == true)
		mark.hotkey:SetShown(entry.stand == true)
		mark:SetAlpha(1) -- a stand-in caught by a closing fade
		mark:Show()
		if fresh then
			mark.glow:SetAlpha(0)
			if fadeIn then Glow(mark, REST, ARRIVE) else mark.glow:SetAlpha(REST) end
		end
		if entry.command == hoverCommand then
			hover = entry
			mark.glow:SetAlpha(HOVER)
		end
	end
	RefreshStand()
end

local function HideMarks(duration)
	for _, mark in ipairs(marks) do
		if mark:IsShown() then
			if duration and duration > 0 then
				local from = mark.glow:GetAlpha() or 0
				Motion.Run(mark, "glow", duration, 0, function(p)
					mark.glow:SetAlpha(from * (1 - p))
					if mark.entry and mark.entry.stand then mark:SetAlpha(1 - p) end
				end, function() mark:Hide() mark:SetAlpha(1) mark.entry = nil end, EaseIn)
			else
				Motion.Stop(mark, "glow")
				mark:Hide()
				mark:SetAlpha(1)
				mark.entry = nil
			end
		end
	end
end

local function Rescan()
	rescanQueued = false
	if not open then return end
	entries = Scan()
	LayMarks(true)
	Render()
end

local function QueueRescan()
	if rescanQueued then return end
	rescanQueued = true
	C_Timer.After(0, Guard(Rescan))
end

--------------------------------------------------------------------------------
-- Keys and events
--------------------------------------------------------------------------------

local function Keys()
	if keys then return keys end
	keys = CreateFrame("Frame", nil, UIParent)
	keys:SetFrameStrata("FULLSCREEN_DIALOG")
	keys:EnableKeyboard(false)
	keys:SetPropagateKeyboardInput(true) -- built out of combat (the mode never opens in it)
	-- Propagation is false only from a handled key's down to its up (UI/MoveMode.lua): never left false.
	keys:SetScript("OnKeyUp", function(self)
		if not InCombat() then self:SetPropagateKeyboardInput(true) end
	end)
	keys:SetScript("OnKeyDown", Guard(function(self, key)
		if InCombat() then return end -- SetPropagateKeyboardInput is not ours to call in combat
		local handled = false
		if open and Plain(Call(GetBindingFromClick, key), "string") ~= "SCREENSHOT" then
			if key == "ESCAPE" then
				handled = true
				if hover then Clear() else KB.Close("save") end
			elseif hover then
				local converted = Plain(Call(GetConvertedKeyOrButton, key), "string") or key
				if not Call(IsKeyPressIgnoredForBinding, converted) then
					handled = true
					Bind(converted)
				end
			end
		end
		self:SetPropagateKeyboardInput(not handled)
	end))
	return keys
end

local EVENTS = { "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED", "UPDATE_BONUS_ACTIONBAR", "PET_BAR_UPDATE", "UNIT_PET",
	"UPDATE_SHAPESHIFT_FORMS", "UPDATE_EXTRA_ACTIONBAR", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "UPDATE_BINDINGS" }

local function Events()
	if events then return events end
	events = CreateFrame("Frame")
	-- pet events: upvalues and a timer only (rulebook "Events fired inside a secure call"; docs/harness/petevents.lua):
	-- the bar and pet events read `open` and ask for the rescan on the next frame (QueueRescan).
	events:SetScript("OnEvent", Guard(function(self, event, arg1)
		if event == "PLAYER_REGEN_DISABLED" then
			if open then KB.Close("combat") end
		elseif event == "PLAYER_REGEN_ENABLED" then
			self:UnregisterEvent("PLAYER_REGEN_ENABLED")
			if pendingSave then SaveNow() end
		elseif event == "UPDATE_BINDINGS" then
			if open then Render() RefreshStand() end
		elseif event == "UNIT_PET" and arg1 ~= "player" then
			return
		elseif open then
			QueueRescan()
		end
	end))
	return events
end

local function Listen(on)
	local frame = Events()
	for _, event in ipairs(EVENTS) do
		if on then
			if C_EventUtils.IsEventValid(event) then frame:RegisterEvent(event) end
		else
			frame:UnregisterEvent(event)
		end
	end
	if on then frame:RegisterEvent("PLAYER_REGEN_DISABLED") else frame:UnregisterEvent("PLAYER_REGEN_DISABLED") end
end

-- Edit Mode or Blizzard's Quick Keybind Mode: ours saves and closes (EventRegistry, only while the mode is open).
local YIELD_EVENTS = { "EditMode.Enter", "QuickKeybindFrame.QuickKeybindModeEnabled" }
local yieldTo
local function HookOthers(on)
	if not EventRegistry then return end
	if on and not hooked then
		hooked = true
		yieldTo = yieldTo or Guard(function() if open then KB.Close("save") end end)
		for _, event in ipairs(YIELD_EVENTS) do EventRegistry:RegisterCallback(event, yieldTo, KB) end
	elseif not on and hooked then
		hooked = false
		for _, event in ipairs(YIELD_EVENTS) do EventRegistry:UnregisterCallback(event, KB) end
	end
end

--------------------------------------------------------------------------------
-- Open, close
--------------------------------------------------------------------------------

function KB.IsOpen() return open end
function KB.Changed() return changed end
function KB.Hover() return hover end
function KB.Entries() return entries end
function KB.Box() return box end
function KB.Marks() return marks end
function KB.Log() return log end
function KB.Output() return out end
function KB.PendingSave() return pendingSave end
function KB.KeyFrame() return keys end
function KB.EventFrame() return events end
KB.HoverEntry = function(entry) -- the harness: the pointer onto a button's mark
	if entry and entry.mark then
		local enter = entry.mark:GetScript("OnEnter") -- own frame: our mark
		if enter then enter(entry.mark) end
	end
end

local function EditModeOpen()
	local edit = rawget(_G, "EditModeManagerFrame")
	return Visible(edit)
end

function KB.Open()
	if open then return true end
	if InCombat() then
		ns.Print("Keybind mode opens out of combat.")
		return false
	end
	if EditModeOpen() then
		ns.Print("Keybind mode opens once Edit Mode is closed.")
		return false
	end
	if Visible(rawget(_G, "QuickKeybindFrame")) then
		ns.Print("Keybind mode opens once Quick Keybind Mode is closed.")
		return false
	end
	if ns.MoveMode and ns.MoveMode.IsActive and ns.MoveMode.IsActive() then
		ns.Print("Keybind mode opens once the move mode is closed.")
		return false
	end
	Build()
	HideMarks(0) -- marks still fading out from a close a moment ago: gone now, laid again below
	HookOthers(true)
	open, changed, hover, out = true, false, nil, nil
	entries = Scan()
	Listen(true)
	Keys():EnableKeyboard(true)
	keys:SetPropagateKeyboardInput(true)
	Render()
	Motion.Stop(box, "show")
	box:SetAlpha(0)
	Place(-6)
	box:Show()
	Motion.Run(box, "show", ARRIVE, 0, function(p)
		box:SetAlpha(p)
		Place(-6 * (1 - p))
	end)
	LayMarks(true)
	return true
end

-- how: "save" (Save, Esc, Edit Mode), "cancel" (the keys as they were when the mode opened), "combat" (save, at once).
function KB.Close(how)
	if not open then return end
	open = false
	hover = nil
	Listen(false)
	-- next frame: Close may run inside one of these callbacks, while the registry is dispatching it
	C_Timer.After(0, Guard(function() if not open then HookOthers(false) end end))
	if keys then
		keys:EnableKeyboard(false)
		if not InCombat() then keys:SetPropagateKeyboardInput(true) end
	end
	if how == "cancel" then
		if changed then Call(LoadBindings, Call(GetCurrentBindingSet)) end
	elseif changed then
		if InCombat() then
			-- the lockdown came first: the save waits for its end
			pendingSave = true
			Events():RegisterEvent("PLAYER_REGEN_ENABLED")
		else
			SaveNow()
		end
	end
	-- a tip of the box's own (the set label, Cancel) goes with it
	local owner = GameTooltip:GetOwner()
	if owner == box.set or owner == box.cancel then GameTooltip:Hide() end
	if how == "combat" then
		Motion.Stop(box, "show")
		box:Hide()
		HideMarks(0)
		ns.Print(changed and "Keybind mode closed for combat. New keys saved." or "Keybind mode closed for combat.")
	else
		HideMarks(LEAVE)
		Motion.Run(box, "show", LEAVE, 0, function(p)
			box:SetAlpha(1 - p)
			Place(-4 * p)
		end, function() box:Hide() Place() end, EaseIn)
	end
	changed = false
end

function KB.Toggle()
	if open then KB.Close("save") else KB.Open() end
end

--------------------------------------------------------------------------------
-- /spookie probe keybind
--------------------------------------------------------------------------------

local function Probe()
	local P = ns.Print
	local set = Plain(Call(GetCurrentBindingSet), "number")
	P(("keybind probe: binding set %s (1 account, 2 character); mode open %s"):format(tostring(set), tostring(open)))
	local k1, k2, context = KeysOf("ACTIONBUTTON1")
	P(("  context of ACTIONBUTTON1: %s; keys %s / %s"):format(tostring(context), tostring(k1), tostring(k2)))
	for _, spec in ipairs(BARS) do
		local bar = rawget(_G, spec.bar)
		local shown, standIns, unplaced, hiddenSlots = 0, 0, 0, 0
		if Visible(bar) then
			for i = 1, spec.count do
				local button = rawget(_G, spec.button .. i)
				if Visible(button) then
					shown = shown + 1
				elseif spec.stand then
					hiddenSlots = hiddenSlots + 1
					local container = rawget(_G, spec.bar .. "ButtonContainer" .. i)
					if Visible(container) and Rect(container) then standIns = standIns + 1 else unplaced = unplaced + 1 end
				end
			end
			P(("  %s: %d shown, %d hidden slots (%d with a place for a stand-in, %d without)"):format(spec.bar, shown, hiddenSlots, standIns, unplaced))
		end
	end
	local list = Scan()
	P(("  bindable now: %d"):format(#list))
	for i = 1, math.min(3, #list) do
		P(("    %s = %q (%s)"):format(list[i].command, What(list[i]), list[i].stand and "stand-in" or list[i].kind))
	end
	if #log == 0 then
		P("  no binds yet this session: open /kb, bind a key, the wheel (Shift-wheel on a button), then run this again")
	else
		P("  last binds (newest first):")
		for _, item in ipairs(log) do
			P(("    %s -> %s: %s%s%s"):format(item.key, item.command, item.ok and "ok" or "REFUSED by the game",
				item.note and (" (" .. item.note .. ")") or "", item.combat and " [in combat]" or ""))
		end
	end
	P(("  a save waiting for combat's end: %s"):format(tostring(pendingSave)))
end

if ns.Slash and ns.Slash.Probe then
	ns.Slash.Probe("keybind", Guard(Probe), "keybind mode: bars, stand-ins, the last binds", "kbprobe")
end
