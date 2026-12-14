-- Quality of life > Extra pet bar: more pet buttons than the game's 10 pet action slots. A row of 2-12 slots of our own
-- at the end of Blizzard's pet action bar, drawn like its buttons. Drag a pet spell or command onto a slot (from the
-- pet book - Blizzard's or the classic one - or from the pet bar), click to use it, right-click to toggle its
-- autocast, shift-drag to take it off. Kept per character, by spell name.
--
-- Facts (Blizzard's source for client 1.60.1, references/wow-ui-source-forever, and the live dump references/live):
--   * The pet bar is PetActionBar (Blizzard_ActionBar/Mainline/PetActionBar.xml, an Edit Mode action bar, 10 buttons
--     PetActionButton1..10 in PetActionBarButtonContainer1..10, 30 x 30 - all in the live dump). Its buttons inherit
--     PetActionButtonTemplate = QuickKeybindButtonTemplate, SecureFrameTemplate, SmallActionButtonTemplate.
--   * Our slots are plain SecureActionButtonTemplate CheckButtons with that template's parts built by hand. Inheriting
--     SmallActionButtonTemplate as well broke every click (0.57.0): ActionButtonTemplate inherits FlyoutButtonTemplate
--     (Blizzard_Flyout/Flyout.xml), whose OnClick (Flyout_OnClick, a popup toggle) replaces SecureActionButton_OnClick
--     when it comes later in the inherits list - the macro never ran. It also drew the "bar art" (the dark winged
--     slot) that the pet bar did not show. So the look is copied at layout time from PetActionButton1 as the game draws
--     it now (slot background, frame, pushed/highlight/checked art, icon mask, and its size and spacing measured on
--     PetActionButton1/2), reading their regions only; the template's atlases are the default for anything missing.
--   * Edit Mode settings followed (EditModeSystemTemplates.lua, ActionBar.lua): "Always Show Buttons"
--     (GetSettingValueBool(Enum.EditModeActionBarSetting.AlwaysShowButtons); the Mainline presets give the pet bar this
--     one) decides whether empty slots show, and the bar's visibility field ("InCombat", "OutOfCombat", "Hidden", set
--     from Enum.EditModeActionBarSetting.VisibleSetting when a bar has it) is composed with [pet] into our state driver.
--     EditModeActionBarMixin:UpdateVisibility shows the bar while dragging (showAllButtons) and in Edit Mode: so do we.
--   * Key bindings: Key Bindings > AddOns has a CLICK binding per slot (Bindings.xml, names "Extra pet slot N"); the key
--     shows in the corner (GetBindingKey / GetBindingText abbreviated, on UPDATE_BINDINGS). Quick Keybind Mode works as
--     on Blizzard's buttons (QuickKeybind.lua): hover selects the slot's binding, the tooltip is Blizzard's, nothing is
--     cast while the mode is open (the slots are armed empty), empty slots show.
--   * Edit Mode's icon size scales each button's container (EditModeSystemTemplates.lua UpdateSystemSettingIconSize),
--     the padding is the bar's buttonPadding (minimum minButtonPadding 2). Our row takes the last button's effective
--     scale and that padding, and is anchored to PetActionButton10 on the side the bar grows to (button 1 -> 10), so it
--     follows the bar when Edit Mode moves it. Reading their geometry and fields is all we do with Blizzard's frames.
--   * Cursor (GetCursorInfo): "petaction", spellID, pet book slot (0 when the pet has not learned it) - the Click
--     Binding UI reads the spell ID from the first value, the gamepad action bar editor the book slot from the second;
--     "spell", book slot, bank, spellID for the spell books. C_SpellBook.PickupSpellBookItem puts a pet book item on the
--     cursor. PickupPetAction(slot) swaps the cursor with a pet bar slot (PetActionBar.lua OnDragStart/OnReceiveDrag).
--   * Casting is the classic spellbook's (Spellbook.lua header, rulebook "Classic spellbook"): a pet spell is a secure
--     macro "/cast <name>", a command or stance its slash command (/petattack ... /petassist, all SLASH_PET_* in the live
--     dump), right-click "/petautocasttoggle <name>" (SLASH_PET_AUTOCASTTOGGLE1). Cooldowns from the engine's duration
--     object (GetSpellBookItemCooldownDuration -> SetCooldownFromDurationObject), the checked glow from the pet bar's
--     own GetPetActionInfo isActive. Those helpers are shared with the book (ns.PetSpells).
--
-- Secure rules (rulebook 5.2, "Secure action buttons"):
--   * Every slot is a SecureActionButton, registered for "AnyUp","AnyDown" with useOnKeyDown false (acts on the
--     release, so a press that starts a drag casts nothing). Attributes, Show/Hide, size and place are set out of
--     combat only; in combat the slots stay as they were armed and casting from them works. Changes asked for in
--     combat (a new pet, a setting) are applied at PLAYER_REGEN_ENABLED.
--   * The row shows and hides with the pet by a state driver: RegisterStateDriver(holder, "visibility",
--     "[pet] show; hide") - Blizzard's state driver manager does the Show/Hide, in combat too. No snippets.
--   * Assigning (a drop, shift-drag) is refused in combat. A slot whose spell the current pet lacks is drawn greyed and
--     does nothing; commands always work.
--   * Dragging from the pet bar is a move, as the user expects: PickupPetAction took it off the bar and it stays off.
--     A hook on PickupPetAction (the global, hooksecurefunc) remembers which bar slot it left; only when our row refuses
--     the drop (combat, a passive) is it put back there.

local _, ns = ...

local MODULE_ID = "petBar"
local Guard = ns.Guard("extra pet bar")
local issecretvalue = issecretvalue or function() return false end
local P = ns.PetSpells -- Spellbook.lua, loaded before this file
local db

local MAX_SLOTS = 12
local BUTTON_SIZE = 30 -- SmallActionButtonTemplate; PetActionButton1 is 30 x 30 in the live dump
local MIN_GAP = 2 -- ActionBarMixin.minButtonPadding
local NOOP = ATTRIBUTE_NOOP or "" -- SecureTemplates.lua: an attribute set to this does nothing
local HOLDER_NAME = "SpookieUIExtraPetBar"
local VISIBILITY = "[pet] show; hide"

-- Key Bindings > AddOns: a CLICK binding per slot (Bindings.xml), named here.
for i = 1, MAX_SLOTS do
	_G["BINDING_NAME_CLICK " .. HOLDER_NAME .. "Button" .. i .. ":LeftButton"] = "Extra pet slot " .. i
end

-- Command icons (PetActionBar.lua globals) for a command the pet book does not list.
local COMMAND_TEXTURES = {
	["/petattack"] = "PET_ATTACK_TEXTURE", ["/petfollow"] = "PET_FOLLOW_TEXTURE", ["/petstay"] = "PET_WAIT_TEXTURE",
	["/petmoveto"] = "PET_MOVE_TO_TEXTURE", ["/petdismiss"] = "PET_DISMISS_TEXTURE",
	["/petaggressive"] = "PET_AGGRESSIVE_TEXTURE", ["/petdefensive"] = "PET_DEFENSIVE_TEXTURE",
	["/petpassive"] = "PET_PASSIVE_TEXTURE", ["/petassist"] = "PET_ASSIST_TEXTURE",
}

local holder
local buttons = {}
local unlocked = false   -- the page's Unlock button: empty slots shown, a free row can be dragged
local shared = false     -- the one move mode (UI/MoveMode.lua): shown as Unlock shows it, while the mode is open
local testing = false    -- the options window's Test mode: the move mode's stand-in, on a flag of its own
local dragging = false   -- a pet spell or pet action is on the cursor
local editing = false    -- Edit Mode is open (EventRegistry EditMode.Enter / Exit)
local keybinding = false -- Quick Keybind Mode is open (a watcher frame inside QuickKeybindFrame shows and hides with it)
local keybindWatcher
local pending = false    -- protected work asked for in combat, done when it ends
local driver             -- the visibility state the holder is driven by now (nil: none)
local placedBy = "none"  -- "petbar", "free" or "fallback" (no pet bar found): how the row was placed last
local direction = "RIGHT"
local petBarPickup       -- the pet bar slot a pet action was just picked up from
local lastDrop           -- the last drop's cursor info and result, for the probe
local index, indexDirty = {}, true
local CopyPetArt -- set further down (Buttons); used by Layout above it

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local Call = ns.Call

local Plain = ns.Plain

local function InCombat()
	return InCombatLockdown() and true or false
end

local function Note(message)
	if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(message, 1, 0.1, 0.1) end
end

local function SlotCount()
	return math.max(2, math.min(MAX_SLOTS, math.floor(tonumber(db and db.count) or 6)))
end

-- This character's slots: [i] = { key = "Bite" or "/petattack", icon, spellID }.
local function Slots()
	if not db then return {} end
	return ns.PerCharacter(db, "petSlots")
end

-- slots: this character's slots when the caller has them already (Render reads them once for all twelve).
local function SlotData(i, slots)
	local data = (slots or Slots())[i]
	if type(data) == "table" and type(data.key) == "string" and data.key ~= "" then return data end
	return nil
end

-- The PET_COMMANDS entry of a command key (its default slash, "/petattack"), or nil for a spell.
local function CommandEntry(key)
	for _, entry in ipairs(P.COMMANDS) do
		if entry[3] == key then return entry end
	end
	return nil
end

local function CommandName(entry)
	for _, token in ipairs(entry[1]) do
		local text = Plain(_G[token], "string")
		if text and text ~= "" then return text end
	end
	return entry[3]
end

-- What a slot stores for a pet book item: a command's default slash, a castable pet spell's name; nil for anything
-- else (passives, unlearned spells).
local function Identity(item)
	if not item or item.future then return nil end
	local entry = P.CommandEntry(item.name)
	if entry then return entry[3] end
	if item.passive then return nil end
	if item.spellID and item.spellID > 0 and (item.itemType == P.TYPE_SPELL or item.itemType == P.TYPE_PET_ACTION) then
		return item.name
	end
	return nil
end

-- The current pet's book by identity: { [key] = item }, the highest rank of a name.
local function Index()
	if indexDirty then
		index = {}
		local count = P.Count()
		for slot = 1, math.min(count, 200) do
			local item = P.Read(slot, P.BANK)
			local key = Identity(item)
			if key and (not index[key] or (index[key].lowRank and not item.lowRank)) then index[key] = item end
		end
		indexDirty = false
	end
	return index
end

local function ItemBySpell(spellID)
	local count = P.Count()
	for slot = 1, math.min(count, 200) do
		local item = P.Read(slot, P.BANK)
		if item and (item.spellID == spellID or item.actionID == spellID) then return item end
	end
	return nil
end

local function IsPetBank(bank)
	if issecretvalue(bank) then return false end
	return bank == "pet" or bank == P.BANK
end

-- The pet book item on the cursor, or nil when the cursor holds anything else.
local function CursorItem(kind, a, b, c)
	if kind == "petaction" then
		local slot = Plain(b, "number")
		if slot and slot > 0 then
			local item = P.Read(slot, P.BANK)
			if item then return item end
		end
		local id = Plain(a, "number")
		return id and id > 0 and ItemBySpell(id) or nil
	elseif kind == "spell" then
		local slot, id = Plain(a, "number"), Plain(c, "number")
		if slot and IsPetBank(b) then
			local item = P.Read(slot, P.BANK)
			if item then return item end
		end
		return id and id > 0 and ItemBySpell(id) or nil
	end
	return nil
end

local function CursorHasPetSpell()
	local kind, _, b = GetCursorInfo()
	if issecretvalue(kind) then return false end
	return kind == "petaction" or (kind == "spell" and IsPetBank(b))
end

local function PetSlotEmpty(slot)
	local name = Call(GetPetActionInfo, slot)
	return type(name) == "nil"
end

-- Left and right click macros for a slot's key (nil: does nothing).
local function Macros(key, item)
	if not key then return nil, nil end
	local entry = CommandEntry(key)
	if entry then return P.CommandSlash(entry), nil end
	if not item then return nil, nil end
	local left = P.ClickMacro(item)
	local right
	if item.autoAllowed then
		right = (Plain(_G.SLASH_PET_AUTOCASTTOGGLE1, "string") or "/petautocasttoggle") .. " " .. item.name
	end
	return left, right
end

--------------------------------------------------------------------------------
-- Drawing (any time: no protected calls)
--------------------------------------------------------------------------------

local function Overlay(button)
	return button.shine
end

local function ShowAutocast(button, allowed, enabled)
	local overlay = Overlay(button)
	if not overlay then return end
	overlay:SetShown(allowed and true or false)
	if overlay.ShowAutoCastEnabled then overlay:ShowAutoCastEnabled(allowed and enabled and true or false) end
end

-- Whether a command or stance is the one in force (0.99.377; reports 20261204-050053 / 050145: "..."). The only answer
-- the client gives is the pet bar's (GetPetActionInfo isActive), and a stance moved off Blizzard's bar onto this row
-- is on no bar slot: P.IsActive answers nil and the button never lit. So, in this order:
--   1. the pet bar has it: its answer;
--   2. another of its kind is lit on the pet bar (stances exclude each other, so do Follow / Stay / Move To): no;
--   3. the pet book marks it selected (IsSelectedSpellBookItem; unproven on Forever, so it only ever says yes);
--   4. every other of its kind the pet has is on the pet bar, and none is lit: this one, by elimination;
--   5. the one last pressed on this row (kept per character; forgotten when the pet bar shows another lit later).
-- A stance set off both bars by a macro of your own is not seen: the row then shows the last one it knew.
local KIND = { ["/petaggressive"] = "stance", ["/petassist"] = "stance", ["/petdefensive"] = "stance", ["/petpassive"] = "stance",
	["/petfollow"] = "move", ["/petstay"] = "move", ["/petmoveto"] = "move" }
local pressedAt = {} -- kind -> GetTime() of the press this session remembers
local rowKeys = {} -- the keys on this row now (Render): a command on the row is one the pet has, whatever the book says

local function Pressed()
	return db and ns.PerCharacter(db, "petModes") or {}
end

local function BookSelected(item)
	if not (item and item.slot and IsSelectedSpellBookItem) then return nil end
	local selected = Call(IsSelectedSpellBookItem, item.slot, Plain(_G.BOOKTYPE_PET, "string") or "pet")
	if issecretvalue(selected) then return nil end
	return selected == true or selected == 1
end

local function CommandActive(entry, item, idx)
	local onBar = P.IsActive({ name = CommandName(entry) })
	if onBar ~= nil then return onBar == true, "bar" end
	local kind = KIND[entry[3]]
	if not kind then return false, "none" end
	local pressed = Pressed()
	local others = 0 -- the others of its kind the pet has that are on no pet bar slot
	for _, other in ipairs(P.COMMANDS) do
		if other ~= entry and KIND[other[3]] == kind then
			local state = P.IsActive({ name = CommandName(other) })
			if state == true then
				-- (a press on this row is answered by the pet bar a moment later: the bar's old light is not news then)
				if pressed[kind] and GetTime() - (pressedAt[kind] or 0) > 1 then pressed[kind] = nil end
				return false, "other lit"
			end
			if state == nil and ((idx and idx[other[3]]) or rowKeys[other[3]]) then others = others + 1 end
		end
	end
	if BookSelected(item) then return true, "book" end
	if others == 0 then return true, "last one left" end
	return pressed[kind] == entry[3], "pressed"
end

-- One slot's look: "empty", "ready" (the pet has it, or a command) or "missing" (greyed: the pet lacks it).
local function RenderButton(button, data, idx)
	local icon, cooldown = button.icon, button.cooldown
	local item = data and idx[data.key]
	local entry = data and CommandEntry(data.key)
	local state, texture
	if not data then
		state = "empty"
	elseif item then
		state, texture = "ready", item.icon or data.icon
	elseif entry then
		state, texture = "ready", data.icon or Plain(_G[COMMAND_TEXTURES[data.key] or ""], "string")
	else
		state, texture = "missing", data.icon
	end
	button.state, button.item = state, item
	if state == "empty" then
		icon:Hide()
		cooldown:Clear()
		button:SetChecked(false)
		ShowAutocast(button, false)
		return
	end
	icon:SetTexture(texture)
	icon:Show()
	local missing = state == "missing"
	icon:SetDesaturated(missing)
	if missing then icon:SetVertexColor(0.4, 0.4, 0.4) else icon:SetVertexColor(1, 1, 1) end
	if item and not missing then
		P.UpdateCooldown(button, item)
		if entry then
			local active, why = CommandActive(entry, item, idx)
			button.why = why
			button:SetChecked(active)
		else
			button:SetChecked(P.IsActive(item) == true)
		end
		local allowed, enabled = Call(C_SpellBook and C_SpellBook.GetSpellBookItemAutoCast, item.slot, P.BANK)
		ShowAutocast(button, Plain(allowed, "boolean") == true, Plain(enabled, "boolean") == true)
	else
		cooldown:Clear()
		local active, why = false, "missing"
		if not missing and entry ~= nil then active, why = CommandActive(entry, nil, idx) end
		button.why = why
		button:SetChecked(active)
		ShowAutocast(button, false)
	end
end

-- What the lights were read from, for a report (SpookieProbe copies it): the pet bar's own answers and each slot of
-- this row with its light and where that came from. Written at most once a second.
local tracedAt = 0
local function Trace(slots)
	local now = GetTime()
	if now - tracedAt < 1 then return end
	tracedAt = now
	local bar, row = {}, {}
	for slot = 1, Plain(_G.NUM_PET_ACTION_SLOTS, "number") or 10 do
		local name, _, _, isActive = Call(GetPetActionInfo, slot)
		name = Plain(name, "string")
		if name then bar[#bar + 1] = ("%d %s %s"):format(slot, name, issecretvalue(isActive) and "secret" or tostring(isActive)) end
	end
	for i = 1, SlotCount() do
		local button, data = buttons[i], SlotData(i, slots)
		if button and data then
			row[#row + 1] = ("%d %s lit %s (%s) book %s"):format(i, data.key, tostring(button:GetChecked()), tostring(button.why), tostring(BookSelected(button.item)))
		end
	end
	rawset(_G, "SpookieUIPetBarTrace", { at = date("%H:%M:%S"), bar = bar, row = row })
end

local function Render()
	if not (holder and db and db.enabled) then return end
	local idx, slots = Index(), Slots()
	wipe(rowKeys)
	for i = 1, SlotCount() do
		local data = SlotData(i, slots)
		if data then rowKeys[data.key] = true end
	end
	for i = 1, SlotCount() do if buttons[i] then RenderButton(buttons[i], SlotData(i, slots), idx) end end
	Trace(slots)
end

-- Cooldown events come in bursts (SPELL_UPDATE_COOLDOWN on every cast and global cooldown): one redraw on the next
-- frame for the lot, and none while the row is hidden (no pet) - showing it redraws (Build's OnShow). Naowh study
-- 2026-10-06, finding 7.
local RenderSoon = ns.Debounce(0, Guard(function()
	if holder and holder:IsShown() then Render() end
end))

--------------------------------------------------------------------------------
-- Layout and arming (out of combat only)
--------------------------------------------------------------------------------

-- Blizzard's pet bar Edit Mode settings, read only: its bar visibility ("Always", "InCombat", "OutOfCombat",
-- "Hidden" - the visibility field EditModeActionBarSystemMixin:UpdateSystemSettingVisibleSetting keeps; nil when the
-- bar has no such setting, as the pet bar's presets do not list one) and "Always Show Buttons"
-- (GetSettingValueBool(Enum.EditModeActionBarSetting.AlwaysShowButtons), which the presets give the pet bar).
local function PetBarSettings()
	local bar = _G.PetActionBar
	local visibility, alwaysButtons = "Always", false
	if type(bar) == "table" then
		visibility = Plain(rawget(bar, "visibility"), "string") or "Always"
		local settings = Enum.EditModeActionBarSetting
		local setting = type(settings) == "table" and Plain(settings.AlwaysShowButtons, "number")
		if setting and type(bar.GetSettingValueBool) == "function" then
			alwaysButtons = Call(bar.GetSettingValueBool, bar, setting) == true
		end
	end
	return visibility, alwaysButtons
end

-- Empty slots: as the pet bar shows its own ("Always Show Buttons", and every slot while a pet spell is dragged, as
-- Blizzard's grid), or the player's override. Unlock shows them in every mode.
local function EmptyShown()
	if unlocked or shared or testing or keybinding then return true end
	local mode = db.emptySlots
	if mode == "always" then return true end
	if mode == "never" then return false end
	if dragging then return true end
	if mode == "petbar" then
		local _, alwaysButtons = PetBarSettings()
		return alwaysButtons
	end
	return false
end

-- The row's visibility state: with a pet out, and when the pet bar's own Edit Mode visibility says so (in combat, out
-- of combat, hidden) - the [combat] macro condition stands in for UnitAffectingCombat, which Blizzard's bar checks on
-- PLAYER_REGEN_*. While a pet spell is dragged or Edit Mode is open Blizzard's bar shows whatever its setting, so does
-- the row; Unlock shows it with no pet too.
local function Visibility()
	if unlocked or shared or testing then return "show" end
	if editing or dragging or keybinding or db.shown == "pet" then return VISIBILITY end
	local visibility = PetBarSettings()
	if visibility == "InCombat" then return "[combat,pet] show; hide" end
	if visibility == "OutOfCombat" then return "[nocombat,pet] show; hide" end
	if visibility == "Hidden" then return "hide" end
	return VISIBILITY
end

local function PetBarLast()
	local last = _G["PetActionButton" .. (Plain(_G.NUM_PET_ACTION_SLOTS, "number") or 10)]
	if type(last) ~= "table" or type(last.GetCenter) ~= "function" then return nil end
	if last.IsForbidden and last:IsForbidden() then return nil end
	return last
end

local function Movable()
	return unlocked and (db.attach == "free" or placedBy == "fallback")
end

-- Which way the pet bar grows (button 1 -> its last button); right when it cannot be told.
local function BarDirection(last)
	local first = _G.PetActionButton1
	if type(first) ~= "table" or first == last then return "RIGHT" end
	local x1, y1 = Call(first.GetCenter, first)
	local x2, y2 = Call(last.GetCenter, last)
	x1, y1, x2, y2 = Plain(x1, "number"), Plain(y1, "number"), Plain(x2, "number"), Plain(y2, "number")
	if not (x1 and y1 and x2 and y2) then return "RIGHT" end
	local dx, dy = x2 - x1, y2 - y1
	if math.abs(dx) >= math.abs(dy) then return dx < 0 and "LEFT" or "RIGHT" end
	return dy < 0 and "DOWN" or "UP"
end

local function Positive(value)
	value = Plain(value, "number")
	if value and value > 0 and value < math.huge then return value end
	return nil
end

-- The pet bar buttons' size and the step from one to the next, measured on PetActionButton1 and 2 and turned into the
-- row's units (rowScale: the row's effective scale). nil when they cannot be read.
local function PetMetrics(rowScale)
	local first, second = _G.PetActionButton1, _G.PetActionButton2
	if type(first) ~= "table" or type(first.GetSize) ~= "function" then return nil end
	local width = Positive((Call(first.GetSize, first)))
	local scale = Positive(Call(first.GetEffectiveScale, first))
	if not (width and scale) then return nil end
	local ratio = scale / rowScale
	local size, step = width * ratio, nil
	if type(second) == "table" and type(second.GetCenter) == "function" then
		local x1, y1 = Call(first.GetCenter, first)
		local x2, y2 = Call(second.GetCenter, second)
		x1, y1, x2, y2 = Plain(x1, "number"), Plain(y1, "number"), Plain(x2, "number"), Plain(y2, "number")
		if x1 and y1 and x2 and y2 then
			local distance = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) * ratio
			if distance >= size and distance < size * 3 then step = distance end
		end
	end
	return size, step
end

-- The row's place and scale; returns the button size and the gap between buttons (in the row's units).
-- Our own size while Free (0.99.112, rowScale 50-200 %): 1 after the pet bar, where the row takes the pet bar's size
-- (Edit Mode's icon size).
local function RowSize()
	if not db or db.attach ~= "free" then return 1 end
	local percent = Positive(db.rowScale)
	if not percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- (Out of combat only: Layout. The free point is kept in the row's units at the pet bar's scale, as always; our size
-- divides its offsets here and SavePosition multiplies them back, so the row grows and shrinks around its centre.)
local function Place()
	holder:ClearAllPoints()
	local last = PetBarLast()
	local parentScale = Positive(UIParent:GetEffectiveScale()) or 1
	local lastScale = last and Positive(Call(last.GetEffectiveScale, last))
	local own = RowSize()
	local scale = (lastScale and lastScale / parentScale or 1) * own
	holder:SetScale(scale)
	local bar = _G.PetActionBar
	local pad = MIN_GAP
	if type(bar) == "table" then
		pad = math.max(Plain(rawget(bar, "minButtonPadding"), "number") or MIN_GAP, Plain(rawget(bar, "buttonPadding"), "number") or MIN_GAP)
	end
	local barScale = type(bar) == "table" and Positive(Call(bar.GetEffectiveScale, bar))
	local gap = (barScale and lastScale) and pad * barScale / lastScale or pad
	local size, step = PetMetrics(scale * parentScale / own)
	size = size or BUTTON_SIZE
	if step then gap = step - size end
	if db.attach ~= "free" and last then
		placedBy = "petbar"
		direction = BarDirection(last)
		if direction == "LEFT" then
			holder:SetPoint("RIGHT", last, "LEFT", -gap, 0)
		elseif direction == "UP" then
			holder:SetPoint("BOTTOM", last, "TOP", 0, gap)
		elseif direction == "DOWN" then
			holder:SetPoint("TOP", last, "BOTTOM", 0, -gap)
		else
			holder:SetPoint("LEFT", last, "RIGHT", gap, 0)
		end
	else
		placedBy = last and "free" or "fallback"
		direction = "RIGHT"
		local point = db.point
		if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then
			holder:SetPoint("CENTER", UIParent, "CENTER", point[1] / own, point[2] / own)
		else
			holder:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 180)
		end
	end
	return size, gap
end

local function Arrange(size, gap)
	local n = SlotCount()
	local step = size + gap
	local length = n * size + (n - 1) * gap
	if direction == "UP" or direction == "DOWN" then holder:SetSize(size, length) else holder:SetSize(length, size) end
	for i, button in ipairs(buttons) do
		local k = i - 1
		button:SetSize(size, size)
		button:ClearAllPoints()
		if direction == "LEFT" then
			button:SetPoint("RIGHT", holder, "RIGHT", -k * step, 0)
		elseif direction == "UP" then
			button:SetPoint("BOTTOM", holder, "BOTTOM", 0, k * step)
		elseif direction == "DOWN" then
			button:SetPoint("TOP", holder, "TOP", 0, -k * step)
		else
			button:SetPoint("LEFT", holder, "LEFT", k * step, 0)
		end
	end
end

local function ArmButton(button, key, item)
	local left, right = Macros(key, item)
	button:SetAttribute("*type1", left and "macro" or NOOP)
	button:SetAttribute("*macrotext1", left)
	button:SetAttribute("*type2", right and "macro" or NOOP)
	button:SetAttribute("*macrotext2", right)
	button.armed = { key = key, left = left, right = right }
end

-- Which slots are shown and what each click runs.
local function ArmAll()
	local n, idx, emptyShown = SlotCount(), Index(), EmptyShown()
	for i, button in ipairs(buttons) do
		local data = i <= n and SlotData(i) or nil
		ArmButton(button, (not keybinding) and data and data.key or nil, data and idx[data.key])
		button:SetShown(i <= n and (data ~= nil or emptyShown))
	end
end

local function SetDriver()
	local want = db.enabled and Visibility() or nil
	if want == driver then return end
	if want then
		RegisterStateDriver(holder, "visibility", want)
	else
		UnregisterStateDriver(holder, "visibility")
		holder:Hide()
	end
	driver = want
end

-- Everything protected: the driver, the place, which slots show, what they cast. In combat it waits. (Callers draw
-- with Render after it: that part runs in combat too.)
local function Layout()
	if not (holder and db) then return end
	if InCombat() then
		pending = true
		return
	end
	pending = false
	SetDriver()
	if not db.enabled then return end
	for _, button in ipairs(buttons) do CopyPetArt(button) end
	Arrange(Place())
	ArmAll()
end

-- Only which empty slots show (the cursor picked a pet spell up or let it go).
local function ShowEmpty()
	if not (holder and db and db.enabled) or InCombat() then return end
	local n, emptyShown = SlotCount(), EmptyShown()
	for i, button in ipairs(buttons) do
		if i <= n and not SlotData(i) then button:SetShown(emptyShown) end
	end
end

--------------------------------------------------------------------------------
-- Assigning
--------------------------------------------------------------------------------

-- A slot's spell back on the cursor (to drop on another slot), when the pet has it.
local function PickUp(data)
	local item = data and Index()[data.key]
	-- taint: cursor - the player's own drag off our slot (rulebook "Action slots"; leaves the bars' showAllButtons tainted)
	if item and C_SpellBook then Call(C_SpellBook.PickupSpellBookItem, item.slot, P.BANK) end
end

local function Changed()
	Layout()
	Render()
end

-- A pet spell dropped on slot i (OnReceiveDrag, or a click while one is on the cursor).
local function Drop(i)
	if not (db and db.enabled) then return end
	local kind, a, b, c = GetCursorInfo()
	if issecretvalue(kind) or (kind ~= "petaction" and kind ~= "spell") then return end
	lastDrop = { kind = kind, a = Plain(a, "number") or Plain(a, "string"), b = Plain(b, "number") or Plain(b, "string"), c = Plain(c, "number") }
	local item = not InCombat() and CursorItem(kind, a, b, c) or nil
	local key = Identity(item)
	if not key then
		lastDrop.result = InCombat() and "combat" or item and "not castable" or "not a pet spell"
		if InCombat() then Note("The extra pet bar can't change in combat.") end
		-- Refused, and it came off the pet bar: back where it was, so a refused drop loses nothing.
		-- taint: cursor - also in combat (rulebook "Action slots": this one is an open suspect for a blocked SetShown)
		if kind == "petaction" and petBarPickup and PetSlotEmpty(petBarPickup) then Call(PickupPetAction, petBarPickup) end
		petBarPickup = nil
		return
	end
	local slots = Slots()
	local old = SlotData(i)
	slots[i] = { key = key, icon = item.icon, spellID = item.spellID }
	lastDrop.result = key
	-- A move: what came off the pet bar stays off it (the game took it off when it was picked up).
	petBarPickup = nil
	if GetCursorInfo() then ClearCursor() end
	if old and old.key ~= key then PickUp(old) end
	Changed()
end

-- Shift-drag (the pick-up modifier): the slot's spell comes off, onto the cursor.
local function Remove(i)
	if InCombat() then return end
	local old = SlotData(i)
	if not old then return end
	Slots()[i] = nil
	PickUp(old)
	Changed()
end

local function ClearAll()
	if InCombat() then
		Note("The extra pet bar can't change in combat.")
		return
	end
	local slots = Slots()
	for i in pairs(slots) do slots[i] = nil end
	Changed()
end

--------------------------------------------------------------------------------
-- Buttons
--------------------------------------------------------------------------------

local function HideTooltip()
	if GameTooltip then GameTooltip:Hide() end
end

-- Quick Keybind Mode, as Blizzard's action buttons do it (QuickKeybindButtonTemplateMixin, Blizzard_QuickKeybind):
-- hovering selects the slot's CLICK binding for the next key (QuickKeybindFrame:SetSelected), its tooltip is
-- Blizzard's own (the mixin's QuickKeybindButtonSetTooltip, called on our button: it reads commandName only), a mouse
-- button other than left/right or the wheel binds that. Only calls into Blizzard's frame, never writes it.
local function InKeybindMode()
	return KeybindFrames_InQuickKeybindMode and KeybindFrames_InQuickKeybindMode() and QuickKeybindFrame ~= nil or false
end

local function KeybindTooltip(button, anchorToGameTooltip)
	local mixin = QuickKeybindButtonTemplateMixin
	if mixin and mixin.QuickKeybindButtonSetTooltip then mixin.QuickKeybindButtonSetTooltip(button, anchorToGameTooltip) end
end

local function KeybindEnter(button)
	-- taint: allowed - what QuickKeybindButtonTemplate's own OnEnter does (rulebook: Quick Keybind Mode for addon buttons)
	QuickKeybindFrame:SetSelected(button.commandName, button)
	button:QuickKeybindButtonSetTooltip()
	button.keybindHighlight:SetAlpha(1)
end

local function ButtonEnter(button)
	if InKeybindMode() then
		KeybindEnter(button)
		return
	end
	if not GameTooltip then return end
	local data = SlotData(button.index)
	if not data and not EmptyShown() then return end
	if GameTooltip_SetDefaultAnchor then GameTooltip_SetDefaultAnchor(GameTooltip, button) else GameTooltip:SetOwner(button, "ANCHOR_RIGHT") end
	local item = data and Index()[data.key]
	local entry = data and CommandEntry(data.key)
	if not data then
		GameTooltip:SetText("Empty pet slot", 1, 1, 1)
		GameTooltip:AddLine("Drag a pet spell or command here.", 0.7, 0.7, 0.7, true)
	elseif item and GameTooltip.SetSpellBookItem then
		GameTooltip:SetSpellBookItem(item.slot, P.BANK)
	elseif entry then
		GameTooltip:SetText(CommandName(entry), 1, 1, 1)
	else
		if data.spellID and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(data.spellID) else GameTooltip:SetText(data.key, 1, 1, 1) end
		GameTooltip:AddLine("Your pet doesn't know this.", 1, 0.25, 0.25, true)
	end
	GameTooltip:Show()
end

local function ButtonLeave(button)
	if InKeybindMode() then
		-- taint: allowed - the template's OnLeave, as above
		QuickKeybindFrame:SetSelected(nil, nil)
		button.keybindHighlight:SetAlpha(0.5)
		if QuickKeybindTooltip then QuickKeybindTooltip:Hide() end
	end
	HideTooltip()
end

local function ButtonMouseWheel(_, delta)
	-- taint: allowed - the player's wheel in Quick Keybind Mode, as the template forwards it
	if InKeybindMode() then QuickKeybindFrame:OnMouseWheel(delta) end
end

local function SavePosition()
	local x, y = holder:GetCenter()
	local ux, uy = UIParent:GetCenter()
	local hs, us = Positive(holder:GetEffectiveScale()), Positive(UIParent:GetEffectiveScale())
	x, y, ux, uy = Plain(x, "number"), Plain(y, "number"), Plain(ux, "number"), Plain(uy, "number")
	if not (x and y and ux and uy and hs and us) then return end
	local own = RowSize()
	db.point = { (x - ux * us / hs) * own, (y - uy * us / hs) * own }
end

local function ButtonDragStart(button)
	if InCombat() then return end
	if Movable() and not IsModifiedClick("PICKUPACTION") then
		button.moving = true
		holder:StartMoving()
		return
	end
	if IsModifiedClick("PICKUPACTION") then Remove(button.index) end
end

local function ButtonDragStop(button)
	if not button.moving then return end
	button.moving = nil
	holder:StopMovingOrSizing()
	SavePosition()
	Changed()
end

-- PostClick runs for the press and the release: the CheckButton toggled its own checked state, put it right again;
-- on the release a pet spell on the cursor is dropped here (as a click places one on Blizzard's bars).
local function ButtonPostClick(button, mouseButton, down)
	if InKeybindMode() then
		-- Quick Keybind Mode: another mouse button binds itself (QuickKeybindButtonOnClick); nothing else happens.
		-- taint: allowed - the player's mouse button in Quick Keybind Mode, as the template forwards it
		if down and mouseButton ~= "LeftButton" and mouseButton ~= "RightButton" then QuickKeybindFrame:OnKeyDown(mouseButton) end
		return
	end
	if not down and CursorHasPetSpell() then Drop(button.index) end
	-- A stance or movement command pressed here is remembered: off Blizzard's pet bar nothing else says it is in force.
	if not down and mouseButton == "LeftButton" and button.state == "ready" then
		local data = SlotData(button.index)
		local kind = data and KIND[data.key]
		if kind then
			Pressed()[kind] = data.key
			pressedAt[kind] = GetTime()
		end
	end
	Render()
end

-- Copies one texture's look from a Blizzard region onto ours - atlas or file and coordinates, blend mode, colour,
-- alpha, size, and (unless keepLayer) draw layer and first anchor, taken relative to anchorTo. Reads theirs only.
-- Returns true when there was art to copy.
local function CopyTexture(dst, src, anchorTo, keepLayer)
	if not dst or type(src) ~= "table" or type(src.GetAtlas) ~= "function" then return false end
	local atlas = Plain(Call(src.GetAtlas, src), "string")
	local file = Call(src.GetTexture, src)
	file = Plain(file, "number") or Plain(file, "string")
	if atlas then
		dst:SetAtlas(atlas)
	elseif file then
		dst:SetTexture(file)
		local coords = { Call(src.GetTexCoord, src) }
		local plain = #coords == 8
		for i = 1, 8 do if not Plain(coords[i], "number") then plain = false end end
		if plain then dst:SetTexCoord(unpack(coords, 1, 8)) end
	else
		return false
	end
	local mode = Plain(Call(src.GetBlendMode, src), "string")
	if mode then dst:SetBlendMode(mode) end
	local r, g, b, alpha = Call(src.GetVertexColor, src)
	if Plain(r, "number") and Plain(g, "number") and Plain(b, "number") then dst:SetVertexColor(r, g, b, Plain(alpha, "number") or 1) end
	local width, height = Call(src.GetSize, src)
	width, height = Positive(width), Positive(height)
	if width and height then dst:SetSize(width, height) end
	if not keepLayer then
		local layer, sublevel = Call(src.GetDrawLayer, src)
		if Plain(layer, "string") then dst:SetDrawLayer(layer, Plain(sublevel, "number") or 0) end
		local point, _, relativePoint, x, y = Call(src.GetPoint, src, 1)
		if Plain(point, "string") then
			dst:ClearAllPoints()
			dst:SetPoint(point, anchorTo, Plain(relativePoint, "string") or point, Plain(x, "number") or 0, Plain(y, "number") or 0)
		end
	end
	return true
end

local function TextureOf(frame, getter)
	if type(frame) ~= "table" or type(frame[getter]) ~= "function" then return nil end
	return Call(frame[getter], frame)
end

-- Our slots take the pet bar buttons' look as the game draws it now (PetActionButton1: whatever art Edit Mode, the
-- client or another addon gave it): the slot background, the frame, pushed, highlight and checked art and the icon
-- mask. Each part Blizzard's button lacks keeps the template default set in BuildArt. Out of combat (Layout).
function CopyPetArt(button)
	local src = _G.PetActionButton1
	if type(src) ~= "table" or (src.IsForbidden and src:IsForbidden()) then
		button.artFrom = "defaults"
		return
	end
	local copied = 0
	for _, key in ipairs({ "SlotBackground", "SlotArt" }) do
		local theirs = rawget(src, key)
		if type(theirs) == "table" and CopyTexture(button[key], theirs, button, true) then
			button[key]:SetShown(Call(theirs.IsShown, theirs) == true)
			copied = copied + 1
		end
	end
	for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetCheckedTexture" }) do
		if CopyTexture(TextureOf(button, getter), TextureOf(src, getter), button) then copied = copied + 1 end
	end
	local mask = rawget(src, "IconMask")
	if type(mask) == "table" and CopyTexture(button.IconMask, mask, button.icon, true) then copied = copied + 1 end
	button.artFrom = copied > 0 and ("PetActionButton1 (" .. copied .. " parts)") or "defaults"
end

-- The template's art (Mainline ActionButtonTemplate.xml as SmallActionButtonMixin sizes it), built by hand: the
-- action button template itself cannot be inherited - its FlyoutButtonTemplate part brings an OnClick
-- (Flyout_OnClick) that replaces SecureActionButton_OnClick, so a click opened a flyout and cast nothing (0.57.0).
local function BuildArt(button)
	local background = button:CreateTexture(nil, "BACKGROUND", nil, -2)
	background:SetAtlas("UI-HUD-ActionBar-IconFrame-Background")
	background:SetAllPoints()
	button.SlotBackground = background
	local slot = button:CreateTexture(nil, "BACKGROUND", nil, -1)
	slot:SetAtlas("ui-hud-actionbar-iconframe-slot")
	slot:SetAllPoints()
	slot:Hide()
	button.SlotArt = slot
	button.icon = button:CreateTexture(nil, "BACKGROUND", nil, 0)
	button.icon:SetAllPoints()
	if button.CreateMaskTexture then
		local mask = button:CreateMaskTexture()
		mask:SetAtlas("UI-HUD-ActionBar-IconFrame-Mask")
		mask:SetPoint("CENTER", button.icon, "CENTER")
		mask:SetSize(45, 45)
		if button.icon.AddMaskTexture then button.icon:AddMaskTexture(mask) end
		button.IconMask = mask
	end
	button:SetNormalAtlas("UI-HUD-ActionBar-IconFrame-AddRow")
	button:SetPushedAtlas("UI-HUD-ActionBar-IconFrame-AddRow-Down")
	button:SetHighlightAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	-- A CheckButton has no SetCheckedAtlas (SimpleCheckboxAPIDocumentation: SetCheckedTexture only): calling it
	-- broke the first button and so the whole bar (2026-10-05 in game: "attempt to index local 'button'").
	local checkedTexture = button:CreateTexture(nil, "OVERLAY")
	checkedTexture:SetAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	button:SetCheckedTexture(checkedTexture)
	for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetCheckedTexture" }) do
		local texture = TextureOf(button, getter)
		if texture then
			texture:ClearAllPoints()
			texture:SetPoint("CENTER")
			if getter == "GetNormalTexture" or getter == "GetPushedTexture" then
				texture:SetSize(35, 35)
				texture:SetDrawLayer("OVERLAY")
			else
				texture:SetSize(31.6, 30.9)
			end
		end
	end
	local checked = TextureOf(button, "GetCheckedTexture")
	if checked then checked:SetBlendMode("ADD") end
	button.cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	button.cooldown:SetPoint("TOPLEFT", button.icon, "TOPLEFT", 1.7, -1.7)
	button.cooldown:SetPoint("BOTTOMRIGHT", button.icon, "BOTTOMRIGHT", -1, 1)
	if button.cooldown.SetSwipeColor then button.cooldown:SetSwipeColor(0, 0, 0) end
	if button.cooldown.SetDrawEdge then button.cooldown:SetDrawEdge(false) end
	local ok, shine = pcall(CreateFrame, "Frame", nil, button, "AutoCastOverlayTemplate")
	if ok and shine then
		shine:SetSize(31, 31)
		shine:SetPoint("CENTER", 0.5, -0.5)
		shine:Hide()
		button.shine = shine
	end
end

local CLICKS = { "AnyUp", "AnyDown" }

local function NewButton(i)
	local button = CreateFrame("CheckButton", HOLDER_NAME .. "Button" .. i, holder, "SecureActionButtonTemplate")
	button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
	BuildArt(button)
	button.index = i
	-- Rulebook "Secure action buttons must register for clicks up AND down"; useOnKeyDown false: the release acts.
	button:RegisterForClicks(unpack(CLICKS))
	button.clicks = table.concat(CLICKS, "+")
	button.commandName = "CLICK " .. button:GetName() .. ":LeftButton" -- Bindings.xml
	button.QuickKeybindButtonSetTooltip = KeybindTooltip
	-- The pet buttons' hotkey text: SmallActionButtonTemplate's HotKey (NumberFontNormalSmallGray, TOPRIGHT -3,-4).
	local hotkey = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmallGray")
	hotkey:SetSize(32, 10)
	hotkey:SetJustifyH("RIGHT")
	hotkey:SetPoint("TOPRIGHT", button, "TOPRIGHT", -3, -4)
	hotkey:Hide()
	button.HotKey = hotkey
	-- QuickKeybindButtonTemplate's highlight, shown while Quick Keybind Mode is open (0.5 idle, 1 hovered).
	local highlight = button:CreateTexture(nil, "OVERLAY", nil, 2)
	highlight:SetAtlas("UI-HUD-ActionBar-IconFrame-Mouseover")
	highlight:SetBlendMode("ADD")
	highlight:SetSize(31.6, 30.9)
	highlight:SetPoint("CENTER")
	highlight:SetAlpha(0.5)
	highlight:Hide()
	button.keybindHighlight = highlight
	button:RegisterForDrag("LeftButton")
	button:SetAttribute("useOnKeyDown", false)
	button:SetAttribute("*type1", NOOP)
	button:SetAttribute("*type2", NOOP)
	button:SetScript("OnEnter", Guard(ButtonEnter))
	button:SetScript("OnLeave", Guard(ButtonLeave))
	button:SetScript("OnDragStart", Guard(ButtonDragStart))
	button:SetScript("OnDragStop", Guard(ButtonDragStop))
	button:SetScript("OnReceiveDrag", Guard(function(self) Drop(self.index) end))
	button:SetScript("PostClick", Guard(ButtonPostClick))
	button:Hide()
	return button
end

-- The key bound to each slot, abbreviated in the corner as on the pet bar (PetActionButtonMixin:SetHotkeys); no key,
-- no text.
local function UpdateHotkeys()
	for _, button in ipairs(buttons) do
		local key = GetBindingKey(button.commandName)
		local text = (type(key) == "string" and key ~= "") and GetBindingText(key, true) or ""
		button.HotKey:SetText(text)
		button.HotKey:SetShown(text ~= "")
	end
end

local function SetKeybindMode(on)
	keybinding = on and true or false
	for _, button in ipairs(buttons) do
		button.keybindHighlight:SetAlpha(0.5)
		button.keybindHighlight:SetShown(keybinding)
		button:SetScript("OnMouseWheel", keybinding and Guard(ButtonMouseWheel) or nil)
		if button.EnableMouseWheel and not InCombat() then button:EnableMouseWheel(keybinding) end
	end
	if db and db.enabled then
		Layout()
		Render()
	end
	if not keybinding then UpdateHotkeys() end
end

-- A frame of ours inside QuickKeybindFrame (Blizzard_QuickKeybind, loaded on demand): it shows and hides with Quick
-- Keybind Mode, which has no "enabled" event of its own (QuickKeybindModeDisabled only).
local function WatchKeybindMode()
	if keybindWatcher or type(QuickKeybindFrame) ~= "table" then return end
	keybindWatcher = CreateFrame("Frame", nil, QuickKeybindFrame)
	keybindWatcher:SetScript("OnShow", Guard(function() SetKeybindMode(true) end))
	keybindWatcher:SetScript("OnHide", Guard(function() SetKeybindMode(false) end))
end

local function Build()
	holder = CreateFrame("Frame", HOLDER_NAME, UIParent)
	holder:SetFrameStrata("MEDIUM")
	holder:SetFrameLevel(72) -- the pet bar's buttons (live dump: PetActionButton1 level 72)
	holder:SetSize(BUTTON_SIZE, BUTTON_SIZE)
	holder:SetClampedToScreen(true)
	holder:SetMovable(true)
	holder:Hide()
	for i = 1, MAX_SLOTS do buttons[i] = NewButton(i) end
	-- Cooldown redraws are skipped while the row is hidden: it catches up when it shows.
	holder:HookScript("OnShow", Guard(Render))
	-- The bar's first-run tip (UI/Hook.lua, once per account): the first time it shows out of combat.
	holder:HookScript("OnShow", Guard(function()
		local first = buttons[1]
		if not (first and first:IsVisible()) or ns.Hook.Busy() then return end
		ns.Hook.TipOnce("extraPetBar", {
			target = first, side = "top",
			text = "Your extra pet bar. Drag a pet spell or command onto a slot; Shift-drag takes it off; right-click toggles autocast.",
		})
	end))
	-- The bar going (the pet dismissed): its tip goes too, unseen - it comes back with the bar.
	holder:HookScript("OnHide", Guard(function() ns.Hook.CloseOnce("extraPetBar") end))
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local Refresh -- defined in the Module section below; the event handler builds the bar through it after combat

local EVENTS = { "PLAYER_REGEN_ENABLED", "PET_BAR_UPDATE", "PET_UI_UPDATE", "SPELLS_CHANGED", "PET_BAR_UPDATE_COOLDOWN",
	"SPELL_UPDATE_COOLDOWN", "CURSOR_CHANGED", "EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED",
	"PET_BAR_UPDATE_USABLE", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "UPDATE_BINDINGS", "ADDON_LOADED" }

local function SetEvents(on)
	for _, event in ipairs(EVENTS) do
		if on and C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	if on then events:RegisterUnitEvent("UNIT_PET", "player") else events:UnregisterEvent("UNIT_PET") end
end

local function Handle(event, arg1)
	if not (db and db.enabled) then return end
	if event == "UPDATE_BINDINGS" then
		UpdateHotkeys()
		return
	elseif event == "ADDON_LOADED" then
		if arg1 == "Blizzard_QuickKeybind" then WatchKeybindMode() end
		return
	end
	if not holder then
		-- Enabled in combat: the secure buttons are built once it ends (Refresh).
		if event == "PLAYER_REGEN_ENABLED" then Refresh(db) end
		return
	end
	if event == "PET_BAR_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_COOLDOWN" then
		RenderSoon()
	elseif event == "PET_BAR_UPDATE_USABLE" or event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" then
		-- cooldowns; the active glow of commands and stances (what Blizzard's pet bar redraws on)
		Render()
	elseif event == "CURSOR_CHANGED" then
		local kind = GetCursorInfo()
		if kind ~= "petaction" then petBarPickup = nil end
		local now = CursorHasPetSpell()
		if now ~= dragging then
			dragging = now
			ShowEmpty()
			if not InCombat() then SetDriver() end
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pending then Layout() end
		Render()
	else
		-- The pet, its book or the pet bar changed (or the bar's place, the UI scale): read and arm again.
		indexDirty = true
		Layout()
		Render()
	end
end

-- The pet bar's events and the cursor's only note the event here; their work runs on the next frame, in an execution
-- of its own. A pet command fires its events inside the secure call that ran it (a macro button's /petfollow:
-- PetFollow() sends PET_BAR_UPDATE before it returns; a drag off a bar sends CURSOR_CHANGED inside PickupAction), and
-- every handler of that event shares that one execution. Ours ran before Blizzard's pet bar and read a field of ours
-- written while tainted (the autocast overlay's autoCastEnabled), so PetActionBar's own handler ran tainted after it
-- and UpdateShownButtons' SetShown was blocked on every pet button in combat (taint log 2026-11-06, PetFollow() /
-- PetAttack() / PetAssistMode(); rulebook "Events fired inside a secure call"). Those reach no table field of ours:
-- one upvalue table written, one timer asked for. The rest (combat end, bindings, Edit Mode, scale) go straight on.
-- pet events: upvalues and a timer only (the mark docs/harness/petevents.lua looks for).
local seen = {}
local HandleSeen = ns.Debounce(0, Guard(function()
	-- next() each time: a handler may send an event that lands here meanwhile (it then waits for the next pass)
	for _ = 1, #EVENTS + 1 do
		local event = next(seen)
		if not event then return end
		seen[event] = nil
		Handle(event)
	end
end))
local HandleNow = Guard(Handle)

events:SetScript("OnEvent", function(_, event, arg1)
	if event == "PET_BAR_UPDATE" or event == "UNIT_PET" or event == "PET_UI_UPDATE" or event == "PET_BAR_UPDATE_USABLE"
		or event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" or event == "CURSOR_CHANGED"
		or event == "PET_BAR_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_COOLDOWN" then
		seen[event] = true
		HandleSeen()
		return
	end
	HandleNow(event, arg1)
end)

-- A pet action picked up off the pet bar leaves its slot empty: remember which (see the header). Hooked the first time
-- the bar is on (plan 2026-10-12 Task 25), not at load: the hook stays until /reload and checks the switch.
local pickupHooked = false
local function HookPickup()
	if pickupHooked or type(PickupPetAction) ~= "function" then return end
	pickupHooked = true
	hooksecurefunc("PickupPetAction", function(slot)
		if not (db and db.enabled) then return end
		local kind = GetCursorInfo()
		if kind == "petaction" and type(slot) == "number" and PetSlotEmpty(slot) then petBarPickup = slot else petBarPickup = nil end
	end)
	ns.Features.Hooked({ "extraPetBar" }, function() return db and db.enabled and true or false end)
end

-- Edit Mode: the row shows with the pet bar while it is open; leaving it, the pet bar's icon size, padding, visibility
-- or "Always Show Buttons" may have changed.
if EventRegistry and EventRegistry.RegisterCallback then
	EventRegistry:RegisterCallback("EditMode.Enter", Guard(function()
		editing = true
		if db and db.enabled then Layout() end
	end), events)
	EventRegistry:RegisterCallback("EditMode.Exit", Guard(function()
		editing = false
		if db and db.enabled then
			Layout()
			Render()
		end
	end), events)
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

Refresh = function(settings)
	db = settings
	if db.enabled then HookPickup() end
	-- The twelve secure buttons are made the first time the bar is on (out of combat), not at every login.
	if not holder and db.enabled and not InCombat() then Build() end
	SetEvents(db.enabled)
	if not holder then return end
	WatchKeybindMode()
	UpdateHotkeys()
	indexDirty = true
	Layout()
	Render()
end

local function SetUnlocked(value)
	unlocked = value
	if db then Changed() end
end

-- The one move mode (UI/MoveMode.lua): the row with every slot shown (as Unlock), a drop makes it free (db.attach) at
-- its centre (db.point). Reset To Default: after the pet bar again. Protected work waits for the end of combat (Layout).
ns.MoveMode.Register("petBar", {
	label = "Extra pet bar", module = MODULE_ID, keys = { "attach", "point" }, default = { 0, -204 },
	-- a generic Size (0.99.112), only while Free: after the pet bar the row takes the pet bar's size (greyed then)
	quick = { "count", "emptySlots", "attach", "rowScale" }, size = "rowScale",
	frame = function() return holder end,
	sample = function(on)
		shared = on and true or false
		if db then Changed() end
	end,
	save = function()
		if not (db and holder) then return end
		SavePosition()
		db.attach = "free"
		Changed()
	end,
})

ns.RegisterModule(MODULE_ID, {
	-- Wave 8: under Action bars with Macros and Bar sets (its settings and their keys unchanged).
	group = "Action bars",
	title = "Extra pet bar",
	neutral = { enabled = false },
	defaults = {
		enabled = false,
		count = 6,
		shown = "petbar", -- "petbar": with a pet, as the pet bar's Edit Mode visibility says; "pet": whenever a pet is out
		emptySlots = "petbar", -- "petbar": as the pet bar's "Always Show Buttons"; "dragging"; "always"; "never" (Unlock shows them)
		attach = "petbar", -- "petbar": at the end of Blizzard's pet bar; "free": where it was dragged
		point = false, -- false: above the bottom of the screen; else { x, y } from the screen's centre
		-- 0.99.112: the row's size in percent while Free (SetScale, out of combat); after the pet bar it takes the pet bar's
		rowScale = 100,
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- Test mode on Action bars > Bars (menu v3, plan 2026-10-19 Task 9): the move mode's stand-in - the row with every slot
-- shown, also with no pet out (what MoveMode.Entry("petBar").sample(true) shows) - on its own flag, so the move mode
-- and Test mode never turn each other's off (the move mode's own door hides the options window, which stops the test).
-- Out of combat only: Panel stops every test at PLAYER_REGEN_DISABLED, and a Layout asked for in combat waits for its
-- end (Layout). Nothing is written to the settings.
ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		if db then Changed() end
	end,
	Stop = function()
		testing = false
		if db then Changed() end
	end,
	Shown = function() return (testing and holder ~= nil and holder:IsShown()) and true or false end,
}

ns.modules[MODULE_ID].page = {
	search = "pet bar action buttons slots more extra pet spells commands autocast hunter warlock",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Unlock" end,
			get = function() return unlocked end,
			enabledIf = function(settings) return settings.enabled end,
			tip = "Shows every slot, also with no pet out; a free bar can then be dragged. Lock hides the empty ones again.", moveMode = true,
			onClick = function() SetUnlocked(not unlocked) end },
	},
	footer = "Drag a pet spell or command onto a slot  \194\183  Shift-drag takes it off  \194\183  Right-click toggles autocast",
	sections = {
		{ title = "Bar", rows = {
			{ "count" },
			{ "shown" },
			{ "emptySlots" },
			-- (Its "Reset position" button was never drawn - the row named the choice by its label "Position" twice; options
			-- audit 2026-10-18. Move mode's Reset To Default and Position: After the pet bar bring a free row back.)
			{ "attach" },
			{ "rowScale" },
			{ "Spells" },
		}, options = {
			{ key = "count", label = "Slots", type = "slider", min = 2, max = MAX_SLOTS, step = 1, dependsOn = "enabled",
				tip = "How many buttons the extra row has, after the pet bar's 10." },
			{ key = "shown", label = "Shown", type = "choice", dependsOn = "enabled",
				choices = { { value = "petbar", label = "Like the pet bar" }, { value = "pet", label = "With a pet" } },
				tip = "Like the pet bar: follows the pet bar's Bar Visible setting in Edit Mode (always, in combat, out of combat, hidden). With a pet: whenever a pet is out." },
			{ key = "emptySlots", label = "Empty slots", type = "choice", dependsOn = "enabled",
				choices = { { value = "petbar", label = "Like the pet bar" }, { value = "dragging", label = "When dragging" },
					{ value = "always", label = "Always" }, { value = "never", label = "Never" } },
				tip = "Like the pet bar: shown when its Always Show Buttons is on in Edit Mode, and while a pet spell is dragged. Unlock shows them in every mode." },
			{ key = "attach", label = "Position", type = "choice", dependsOn = "enabled",
				choices = { { value = "petbar", label = "After the pet bar" }, { value = "free", label = "Free" } },
				tip = "After the pet bar: follows it when Edit Mode moves it. Free: Unlock, then drag the row where you want it." },
			-- 0.99.112 (Place; the move mode's element dialog shows the same setting)
			{ key = "rowScale", label = "Size", type = "slider", min = 50, max = 200, step = 5, unit = "%", dependsOn = "enabled",
				enabledIf = function(settings) return settings.attach == "free" end,
				tip = "How big the row is while it is Free; it grows and shrinks around its middle. After the pet bar it takes the pet bar's size from Edit Mode. Changed in a fight, it shows after it." },
			{ label = "Spells", type = "button", text = "Clear", tip = "Takes every spell off this character's extra pet bar.",
				enabledIf = function(settings) return settings.enabled end,
				onClick = function() if db then ClearAll() end end },
		} },
	},
}

-- /spookie petbar
local function Probe()
	local function Out(text) ns.Print("pet bar: " .. text) end
	if not db then Out("not started") return end
	local last = PetBarLast()
	Out(("enabled %s, pet %s, unlocked %s, in combat %s, waiting for combat end %s"):format(tostring(db.enabled),
		tostring(UnitExists("pet") and true or false), tostring(unlocked), tostring(InCombat()), tostring(pending)))
	Out(("placed by %s (%s), anchor %s, scale %.3f, shown %s, driver %s"):format(placedBy, direction,
		last and (last:GetName() or "?") or "no pet bar", holder and (Plain(holder:GetScale(), "number") or 0) or 0,
		tostring(holder and holder:IsShown()), tostring(driver)))
	local first = buttons[1]
	local w, h = 0, 0
	if first then w, h = first:GetSize() end
	local pw, ph = 0, 0
	local pet1 = _G.PetActionButton1
	if type(pet1) == "table" and pet1.GetSize then pw, ph = Call(pet1.GetSize, pet1) end
	Out(("art from %s, slot size %.1fx%.1f, PetActionButton1 %.1fx%.1f, pet book spells %d"):format(
		tostring(first and first.artFrom), Plain(w, "number") or 0, Plain(h, "number") or 0, Plain(pw, "number") or 0,
		Plain(ph, "number") or 0, (P.Count())))
	for i = 1, SlotCount() do
		local button, data = buttons[i], SlotData(i)
		if button then
			local armed = button.armed or {}
			Out(("slot %d: %s -> %s | type1 %s, macro1 %s, type2 %s, macro2 %s"):format(i, data and data.key or "empty",
				tostring(button.state), tostring(button:GetAttribute("*type1")), tostring(button:GetAttribute("*macrotext1")),
				tostring(button:GetAttribute("*type2")), tostring(armed.right or button:GetAttribute("*macrotext2"))))
			Out(("    clicks %s, mouse %s, shown %s, visible %s, level %s, secure OnClick %s, protected %s"):format(
				tostring(button.clicks), tostring(button:IsMouseEnabled()), tostring(button:IsShown()), tostring(button:IsVisible()),
				tostring(button:GetFrameLevel()), tostring(button:GetScript("OnClick") == SecureActionButton_OnClick),
				tostring(button:IsProtected())))
		end
	end
	local visibility, alwaysButtons = PetBarSettings()
	Out(("pet bar settings: visibility %s, always show buttons %s; row shown %s, empty slots %s, edit mode %s"):format(
		visibility, tostring(alwaysButtons), tostring(db.shown), tostring(db.emptySlots), tostring(editing)))
	-- The pet bar's own answers (GetPetActionInfo name, isToken, isActive): what the command and stance glow reads.
	local bar = {}
	for slot = 1, Plain(_G.NUM_PET_ACTION_SLOTS, "number") or 10 do
		local name, _, isToken, isActive = Call(GetPetActionInfo, slot)
		if type(name) ~= "nil" then
			local function Show(value) return issecretvalue(value) and "secret" or (type(value) .. ":" .. tostring(value)) end
			bar[#bar + 1] = ("%d %s token %s active %s"):format(slot, issecretvalue(name) and "secret" or tostring(name), Show(isToken), Show(isActive))
		end
	end
	Out("pet bar: " .. (#bar > 0 and table.concat(bar, "; ") or "empty"))
	-- What is under the mouse now (hover a slot while typing the command): the topmost frames first.
	if GetMouseFoci then
		local names = {}
		for _, focus in ipairs(GetMouseFoci() or {}) do
			if type(focus) == "table" then
				local name = focus.GetDebugName and focus:GetDebugName() or (focus.GetName and focus:GetName()) or "?"
				names[#names + 1] = ("%s (level %s)"):format(tostring(name), tostring(focus.GetFrameLevel and focus:GetFrameLevel()))
			end
		end
		Out("under the mouse: " .. (#names > 0 and table.concat(names, ", ") or "nothing"))
	end
	if lastDrop then
		Out(("last drop: %s %s %s %s -> %s"):format(tostring(lastDrop.kind), tostring(lastDrop.a), tostring(lastDrop.b),
			tostring(lastDrop.c), tostring(lastDrop.result)))
	end
end

-- docs/harness/petbar.lua reads the bar through this; /spookie petbar prints it.
ns.ExtraPetBar = {
	Holder = function() return holder end,
	Button = function(i) return buttons[i] end,
	KeybindWatcher = function() return keybindWatcher end,
	Slots = Slots,
	Driver = function() return driver end,
	Pending = function() return pending end,
	PlacedBy = function() return placedBy, direction end,
	Unlock = SetUnlocked,
	Clear = ClearAll,
	Render = Render,
	Probe = Probe,
}
