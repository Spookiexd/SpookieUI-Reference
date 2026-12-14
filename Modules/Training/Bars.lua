-- Training, wave 3 (docs/mockups/wave3.html, view "Update bars"): lower ranks on the action bars replaced by the best
-- rank you know, new spells put on free slots, and Blizzard's new-action border on every slot that changed until you
-- cast that spell.
--   * Only plain spell slots (GetActionInfo "spell"): never macros, items, flyouts, the pet bar.
--   * Kept slots: a slot you set to a lower rank yourself while the higher one was known stays as it is; so does a
--     lower rank whose spell sits on another slot at its best rank. The first is learned from ACTIONBAR_SLOT_CHANGED:
--     a per-slot record (per character, db.barSlots) holds what the slot held when last seen and whether it was put
--     there on purpose. A change of the slot's content starts the record again; our own placements are never "on
--     purpose".
--     A spell moved between slots keeps its record's kept flag (the slot it left is remembered for that move).
--   * Writes: C_Spell.PickupSpell (the cursor is checked; the spellbook item when the cursor took another rank),
--     PlaceAction, ClearCursor - out of combat only, and never while the player holds something on the cursor. A plan
--     made in combat waits (the buttons say so).
--   * Taint (rulebook "Action slots: written from addon code only with a reload right after"): those calls fire
--     ACTIONBAR_SLOT_CHANGED / ACTIONBAR_SHOWGRID / _HIDEGRID inside the call, so Blizzard's own handlers run tainted
--     and write button.action, eventsRegistered, ActionBarActionEventsFrame.frames and the bars' showAllButtons tainted.
--     Nothing in Blizzard's code writes them back clean, and in combat the next slot event reads them and
--     UpdateShownButtons' SetShown is blocked (0.77.6 BugSack: MultiBarBottomRightButton1:SetShown()). So the bars are
--     written only by Bars.ApplyAndReload, from a click, and the interface reloads right after (the slots live on the
--     server; the marks are per character and drawn again at login). /spookie taintprobe lists tainted bar fields.
--   * Slots read: 1-120 and bars 6-8 (145-180); never the possess / override / vehicle slots.
--   * Marks: our own texture (atlas UI-HUD-ActionBar-IconFrame-Mouseover, the art of Blizzard's NewActionTexture) on our
--     own frame inside the button; Blizzard's new-action tables are never written. Kept per character (db.barMarks)
--     until that spell is cast (UNIT_SPELLCAST_SUCCEEDED, registered only while a mark is up), the mouse goes over
--     its button, or the next login (not the reload after Update bars). Arrive 200 ms, 40 ms
--     apart; leave 140 ms ease-in (ns.Motion; Reduce motion = the end state).
-- Free slots for new spells (Action bars > New spells = Free slots): empty slots of the bars you show, bar 1 first,
-- never for a passive. A spell learned at a trainer with no lower rank waits in db.barNew (per character) until then;
-- it stops waiting once it sits on a bar (placed by us or the player), so one the player takes off never comes back.
-- Only the spells of the last trainer visit wait: a new visit or a login starts the list empty (the user, 2026-11-06:
-- Update bars put spells from earlier visits on the bars, ones kept off on purpose - "...").
-- Slot events before the bars are read (login: actions still loading) are ignored; the re-read 1 s after
-- PLAYER_ENTERING_WORLD catches up without marking anything as set on purpose.

local _, ns = ...
local Guard = ns.Guard("training")
local issecretvalue = issecretvalue or function() return false end
local Ranks = ns.TrainingRanks

local Bars = {}
ns.TrainingBars = Bars

local MARK_ATLAS = "UI-HUD-ActionBar-IconFrame-Mouseover"
local MAX_SLOT = 180
-- Blizzard's bars by Edit Mode number (MultiActionBars.lua pages: right 3, left 4, bottom right 5, bottom left 6, 5-7
-- 13-15).
local BARS = {
	{ bar = 1, first = 1, last = 12, frame = "MainActionBar", button = "ActionButton" },
	{ bar = 2, first = 61, last = 72, frame = "MultiBarBottomLeft", button = "MultiBarBottomLeftButton" },
	{ bar = 3, first = 49, last = 60, frame = "MultiBarBottomRight", button = "MultiBarBottomRightButton" },
	{ bar = 4, first = 25, last = 36, frame = "MultiBarRight", button = "MultiBarRightButton" },
	{ bar = 5, first = 37, last = 48, frame = "MultiBarLeft", button = "MultiBarLeftButton" },
	{ bar = 6, first = 145, last = 156, frame = "MultiBar5", button = "MultiBar5Button" },
	{ bar = 7, first = 157, last = 168, frame = "MultiBar6", button = "MultiBar6Button" },
	{ bar = 8, first = 169, last = 180, frame = "MultiBar7", button = "MultiBar7Button" },
}
Bars.BARS, Bars.MAX_SLOT = BARS, MAX_SLOT

-- The slots that are the player's own bars: 1-120 (bar 1 and its pages, bars 2-5, the form / stance pages) and the
-- BARS ranges above 120 (bars 6-8). The possess, override and vehicle slots in between (121-144) are not.
local SLOTS = {}
for slot = 1, 120 do SLOTS[#SLOTS + 1] = slot end
for _, range in ipairs(BARS) do
	if range.first > 120 then
		for slot = range.first, range.last do SLOTS[#SLOTS + 1] = slot end
	end
end
table.sort(SLOTS)
local IS_SLOT = {}
for _, slot in ipairs(SLOTS) do IS_SLOT[slot] = true end
Bars.SLOTS = SLOTS

local db -- the Training module's settings
local active = false
local ours = {} -- slot -> spell id we are placing there (its ACTIONBAR_SLOT_CHANGED is not the player's)
Bars.ours = ours
local placedNew = {} -- new spells we put on a free slot (this session): never noted as waiting again
local atTrainer = false
-- The bars are read once the world is entered (actions may not be there at PLAYER_LOGIN): until then a slot event is
-- a load, never a slot you set on purpose.
local ready = false

local Plain = ns.Plain

local function InCombat() return InCombatLockdown() and true or false end

local function PerChar(field)
	if not db then return {} end
	return ns.PerCharacter(db, field)
end
function Bars.Records() return PerChar("barSlots") end
function Bars.Marks() return PerChar("barMarks") end
function Bars.Pending() return PerChar("barNew") end

--------------------------------------------------------------------------------
-- Slots
--------------------------------------------------------------------------------

-- "spell", id for a spell slot; the type alone for anything else; nil for an empty slot.
function Bars.Action(slot)
	local ok, kind, id = pcall(GetActionInfo, slot)
	if not ok then return nil end
	kind, id = Plain(kind, "string"), Plain(id, "number")
	return kind, id
end

local function RangeOf(slot)
	for _, range in ipairs(BARS) do
		if slot >= range.first and slot <= range.last then return range end
	end
end

-- "Bar 1 · 3" (the bar's Edit Mode number and the slot's place on it).
function Bars.Label(slot)
	local range = RangeOf(slot)
	if range then return ("Bar %d \194\183 %d"):format(range.bar, slot - range.first + 1) end
	if slot >= 13 and slot <= 24 then return ("Bar 1, page 2 \194\183 %d"):format(slot - 12) end
	if slot >= 73 and slot <= 120 then return ("Bar 1, form \194\183 %d"):format((slot - 73) % 12 + 1) end
	return ("Slot %d"):format(slot)
end

local function Shown(frameName)
	local frame = _G[frameName]
	if type(frame) ~= "table" or not frame.IsVisible then return false end
	local ok, visible = pcall(frame.IsVisible, frame)
	return ok and visible == true
end

-- The button that shows this slot now, or nil (the main bar paged elsewhere, a bar that does not exist).
function Bars.Button(slot)
	local range = RangeOf(slot)
	if range and range.bar ~= 1 then return _G[range.button .. (slot - range.first + 1)] end
	for i = 1, 12 do
		local button = _G["ActionButton" .. i]
		local action = type(button) == "table" and Plain(button.action, "number")
		if action == slot then return button end
	end
	if range and range.bar == 1 then
		local button = _G["ActionButton" .. slot]
		-- before Blizzard set the field (no number there yet): the button of that place on bar 1
		if type(button) == "table" and Plain(button.action, "number") == nil then return button end
	end
	return nil
end

-- Every spell slot: slot -> { id, name, rank }; and name -> list of slots.
function Bars.Scan()
	local spells, byName = {}, {}
	for _, slot in ipairs(SLOTS) do
		local kind, id = Bars.Action(slot)
		if kind == "spell" and id then
			local name = Ranks.Name(id)
			if name then
				spells[slot] = { id = id, name = name, rank = Ranks.Rank(id) }
				byName[name] = byName[name] or {}
				table.insert(byName[name], slot)
			end
		end
	end
	return spells, byName
end

function Bars.OnBars(name)
	if not name then return false end
	local _, byName = Bars.Scan()
	return byName[name] ~= nil
end

--------------------------------------------------------------------------------
-- The record of each slot (the kept-slot rule)
--------------------------------------------------------------------------------

local function Purposeful(id)
	local rank = Ranks.Rank(id)
	local best = rank and Ranks.BestKnown(Ranks.Name(id))
	return best ~= nil and best.rank ~= nil and best.rank > rank
end

local function CursorSpell()
	local kind, _, _, spellID = GetCursorInfo()
	if kind ~= "spell" then return nil end
	return Plain(spellID, "number") or true
end

-- A move between slots: the slot a spell just left, so the same id landing on another slot carries its record's kept
-- flag instead of being judged again (a lower rank moved is not a lower rank set on purpose). Valid in the same frame
-- (a swap), or while the spell taken off that slot is still on the cursor (a drag: picked up, then put down later).
local vacated = {} -- spell id -> { slot, kept, at, held }
local HELD_FOR = 30

local function Vacate(slot, record)
	if not (record and record.id) then return end
	vacated[record.id] = { slot = slot, kept = record.kept, at = GetTime(), held = CursorSpell() == record.id }
end

local function Moved(id, slot)
	local v = vacated[id]
	if not v then return nil end
	vacated[id] = nil
	if v.slot == slot then return nil end
	local now = GetTime()
	if v.at == now or (v.held and now - v.at <= HELD_FOR) then return v end
	return nil
end

-- A slot's content changed (ACTIONBAR_SLOT_CHANGED). fromEvent false: a full re-read (login, slot 0), which never
-- marks anything as set on purpose.
function Bars.SlotChanged(slot, fromEvent)
	if not IS_SLOT[slot] then return end
	local records = Bars.Records()
	local kind, id = Bars.Action(slot)
	local record = records[slot]
	if kind ~= "spell" or not id then
		if fromEvent and not ours[slot] then Vacate(slot, record) end
		records[slot] = nil
		ours[slot] = nil
		return
	end
	if ours[slot] == id then
		ours[slot] = nil
		records[slot] = { id = id }
		return
	end
	if record and record.id == id then return end
	if fromEvent and record then Vacate(slot, record) end
	local moved = fromEvent and Moved(id, slot)
	local kept
	if moved then kept = moved.kept elseif fromEvent then kept = Purposeful(id) or nil end
	records[slot] = { id = id, kept = kept }
	-- A mark belongs to what was placed: new content takes it away.
	local marks = Bars.Marks()
	if marks[slot] and marks[slot] ~= id then
		marks[slot] = nil
		Bars.DrawMarks()
	end
end

function Bars.Baseline()
	wipe(vacated)
	for _, slot in ipairs(SLOTS) do Bars.SlotChanged(slot, false) end
end

--------------------------------------------------------------------------------
-- The plan
--------------------------------------------------------------------------------

local function ByOrder(a, b) return a.slot < b.slot end

-- A slot a bar set's spell waits for (Modules/Bars/BarSets.lua sets this: slot -> true while that spell is not learned
-- yet). The free-slot placer leaves it alone, so the set's spell lands where the set put it.
Bars.Reserved = nil

-- Free slots of the bars you show, bar 1 first.
local function FreeSlots(taken)
	local out = {}
	local reserved = Bars.Reserved
	for _, range in ipairs(BARS) do
		if Shown(range.frame) then
			for slot = range.first, range.last do
				if not taken[slot] and not Bars.Action(slot) and not (reserved and reserved(slot)) then out[#out + 1] = slot end
			end
		end
	end
	return out
end

-- { changes = { slot, from, to, name, fromRank, toRank }, new = { slot, id, name }, kept = { slot, id, name, rank,
--   reason = "set" | "other", other }, count }
function Bars.Plan()
	local plan = { changes = {}, new = {}, kept = {}, count = 0 }
	local spells, byName = Bars.Scan()
	local records = Bars.Records()
	for slot, spell in pairs(spells) do
		local best = Ranks.BestKnown(spell.name)
		if spell.rank and best and best.rank and best.rank > spell.rank and best.id ~= spell.id then
			local record = records[slot]
			local other
			for _, s in ipairs(byName[spell.name]) do
				if s ~= slot and spells[s].id == best.id then other = s break end
			end
			if record and record.id == spell.id and record.kept then
				plan.kept[#plan.kept + 1] = { slot = slot, id = spell.id, name = spell.name, rank = spell.rank, reason = "set" }
			elseif other then
				plan.kept[#plan.kept + 1] = { slot = slot, id = spell.id, name = spell.name, rank = spell.rank, reason = "other", other = other }
			else
				plan.changes[#plan.changes + 1] = { slot = slot, from = spell.id, to = best.id, name = spell.name, fromRank = spell.rank, toRank = best.rank }
			end
		end
	end
	if db and db.newSpells == "free" then
		local taken, wanted = {}, {}
		local pending = Bars.Pending()
		for id in pairs(pending) do
			local name = Ranks.Name(id)
			if not Ranks.Known(id) then
				-- not learned (or unlearned): nothing to place
			elseif Bars.HigherRank(id) then
				-- a new rank noted as a new spell before 0.99.52: it only replaces its lower rank (the changes above)
				pending[id] = nil
			elseif Ranks.Profession(id) or Ranks.PetCommand(id) then
				-- noted at a profession trainer before 0.96.0, or a pet command before 0.99.55: never one for the bars
				pending[id] = nil
			elseif name and byName[name] then
				-- already on a bar (put there by the player): no longer waiting, so removing it later does not bring it back
				pending[id] = nil
			elseif name and not Ranks.Passive(id) then
				wanted[#wanted + 1] = { id = id, name = name }
			end
		end
		table.sort(wanted, function(a, b) return a.name < b.name end)
		local free = FreeSlots(taken)
		for index, spell in ipairs(wanted) do
			local slot = free[index]
			if not slot then break end
			taken[slot] = true
			plan.new[#plan.new + 1] = { slot = slot, id = spell.id, name = spell.name }
		end
	end
	table.sort(plan.changes, ByOrder)
	table.sort(plan.kept, ByOrder)
	table.sort(plan.new, ByOrder)
	plan.count = #plan.changes + #plan.new
	return plan
end

function Bars.Count()
	if not (active and db and db.updateBars ~= "off") then return 0 end
	return Bars.Plan().count
end

-- GameTooltip: what a click changes (Blizzard's tooltip, the mockup's lines).
function Bars.Tooltip(owner, plan, anchor)
	plan = plan or Bars.Plan()
	local white, grey, gold, green = HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR, NORMAL_FONT_COLOR, GREEN_FONT_COLOR
	GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	GameTooltip:SetText("Update bars", white.r, white.g, white.b)
	for _, change in ipairs(plan.changes) do
		GameTooltip:AddDoubleLine(change.name .. grey:WrapTextInColorCode((" Rank %d \226\128\186 %d"):format(change.fromRank, change.toRank)),
			Bars.Label(change.slot), white.r, white.g, white.b, grey.r, grey.g, grey.b)
	end
	if #plan.new > 0 then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("New, on free slots", gold.r, gold.g, gold.b)
		for _, spell in ipairs(plan.new) do
			GameTooltip:AddDoubleLine(spell.name, Bars.Label(spell.slot), white.r, white.g, white.b, grey.r, grey.g, grey.b)
		end
	end
	for _, kept in ipairs(plan.kept) do
		GameTooltip:AddLine(" ")
		local why = kept.reason == "other"
			and ("The same spell is on %s at its best rank."):format(Bars.Label(kept.other))
			or "You put that rank there yourself."
		GameTooltip:AddLine(("Kept: %s Rank %d on %s. %s"):format(kept.name, kept.rank, Bars.Label(kept.slot), why), grey.r, grey.g, grey.b, true)
	end
	GameTooltip:AddLine(" ")
	if plan.count == 0 then
		GameTooltip:AddLine("Every slot holds the best rank you know.", grey.r, grey.g, grey.b, true)
	elseif InCombat() then
		GameTooltip:AddLine("Waits until combat ends.", RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b)
	else
		GameTooltip:AddLine(("<Click to change %d slot%s>"):format(plan.count, plan.count == 1 and "" or "s"), green.r, green.g, green.b)
		GameTooltip:AddLine("The interface reloads right after.", grey.r, grey.g, grey.b, true)
	end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Writing to the bars
--------------------------------------------------------------------------------

-- The spell on the cursor: the exact rank, through the spellbook item when PickupSpell took another one.
local function Pickup(id)
	Bars.writes = Bars.writes + 1
	ClearCursor()
	-- taint: cursor - only inside Bars.ApplyAndReload, whose reload clears it
	if C_Spell and C_Spell.PickupSpell then pcall(C_Spell.PickupSpell, id) end
	local onCursor = CursorSpell()
	if onCursor == id then return true end
	ClearCursor()
	local book = C_SpellBook
	if book and book.FindSpellBookSlotForSpell and book.PickupSpellBookItem then
		local ok, bookSlot, bank = pcall(book.FindSpellBookSlotForSpell, id, true, false, false, false)
		if ok and type(bookSlot) == "number" then
			-- taint: cursor - only inside Bars.ApplyAndReload, whose reload clears it
			pcall(book.PickupSpellBookItem, bookSlot, bank or (Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0)
			onCursor = CursorSpell()
			if onCursor == id or onCursor == true then return true end
		end
	end
	ClearCursor()
	return false
end

Bars.lastApply = nil -- for /spookie trainprobe: { placed, failed, at }
Bars.writes = 0 -- cursor / slot calls made this session (each leaves taint on Blizzard's bars until a reload)

function Bars.Place(slot, id)
	if InCombat() then return false end
	if not Pickup(id) then return false end
	ours[slot] = id
	PlaceAction(slot) -- taint: slot write, reload follows (Bars.ApplyAndReload)
	ClearCursor()
	local _, placed = Bars.Action(slot)
	if placed ~= id then ours[slot] = nil return false end
	return true
end

-- Carries out the plan (a fresh one when none is given). Returns the number of slots changed, or nil and a reason.
function Bars.Apply(plan)
	if not (active and db) then return nil, "off" end
	if InCombat() then return nil, "combat" end
	-- The player holds something (a spell, an item, a macro): never cleared from under them; the bars wait.
	if GetCursorInfo() then return nil, "cursor" end
	plan = plan or Bars.Plan()
	local placed, failed = {}, 0
	for _, change in ipairs(plan.changes) do
		if Bars.Place(change.slot, change.to) then placed[#placed + 1] = change.slot else failed = failed + 1 end
	end
	local pending = Bars.Pending()
	for _, spell in ipairs(plan.new) do
		if Bars.Place(spell.slot, spell.id) then
			placed[#placed + 1] = spell.slot
			pending[spell.id] = nil
			placedNew[spell.id] = true
		else
			failed = failed + 1
		end
	end
	ClearCursor()
	if db.marks ~= false then
		local marks = Bars.Marks()
		for _, slot in ipairs(placed) do
			local _, id = Bars.Action(slot)
			if id then marks[slot] = id end
		end
		Bars.DrawMarks(placed)
	end
	Bars.lastApply = { placed = #placed, failed = failed, at = GetTime() }
	if Bars.OnChange then Bars.OnChange() end
	return #placed
end

-- The one way the bars are written: from a click or a key press (ReloadUI wants a hardware event), and the interface
-- reloads right after whenever a cursor or slot call was made - that reload is what clears the taint (see the top).
-- Returns what Apply returns.
function Bars.ApplyAndReload(plan)
	local before = Bars.writes
	-- An error part way still reloads: the calls made before it left their taint.
	local ok, n, why = pcall(Bars.Apply, plan)
	if Bars.writes ~= before then Bars.Reload() end
	if not ok then error(n, 0) end
	return n, why
end

-- The slot writes before it use up the click's right to reload: launch 2026-11-05, ADDON_ACTION_BLOCKED Reload() from
-- here with Update bars' click on the stack (as Package's Copy changes, taint log 2026-10-10). So no ReloadUI in that
-- click - it only fails and shows the error - but a notice whose one button reloads: a fresh click with nothing before
-- it. (The harness and the self-test count Bars.reloads.)
function Bars.Reload()
	Bars.reloads = (Bars.reloads or 0) + 1
	if not (ns.Setup and ns.Setup.Notice) then ReloadUI() return end
	ns.Setup.Notice({
		title = "One click to finish",
		text = "Bars updated. Reload to finish.",
		button = "Reload", reload = true,
		onButton = function() ReloadUI() end, -- under the secure /reload button; only reached where it is missing
	})
end

-- A spell learned at a trainer that has no lower rank: waits for a free slot (New spells = Free slots).
-- Never again for a spell we already placed (the player removed it: forgotten) or one already on a bar.
function Bars.NoteNew(id)
	if type(id) ~= "number" or not db then return end
	if placedNew[id] or Bars.HigherRank(id) or Ranks.KnownLower(id) or Ranks.Passive(id) or Ranks.Profession(id) or Ranks.PetCommand(id) or Bars.OnBars(Ranks.Name(id)) then return end
	Bars.Pending()[id] = true
end

-- A rank above the spell's first is never a new spell (the user, 2026-11-06: "..."): once the
-- higher rank is learned the client may no longer call the lower one known (Ranks.KnownLower then finds nothing), and
-- a new rank of a spell you keep off your bars went to a free slot of bar 1 as a "new" spell. Its rank text, or its
-- place in the imported rank list (Vendor/WhatsTraining: every rank of the spell, first rank first).
function Bars.HigherRank(id)
	local rank = Ranks.Rank(id)
	if rank and rank > 1 then return true end
	local wt = ns.WT
	local all = wt and wt.AllRanks and wt:AllRanks(id)
	return type(all) == "table" and #all > 1 and all[1] ~= id or false
end

--------------------------------------------------------------------------------
-- Marks
--------------------------------------------------------------------------------

local markFrames = {} -- button -> our frame inside it
local shownMarks = {} -- slot -> frame showing it now

local function MarkFor(button)
	local frame = markFrames[button]
	if frame then return frame end
	if InCombat() then return nil end -- created out of combat only: the button is a secure frame
	frame = CreateFrame("Frame", nil, button)
	frame:SetAllPoints(button)
	frame:SetFrameLevel(button:GetFrameLevel() + 3)
	frame:EnableMouse(false)
	frame.texture = frame:CreateTexture(nil, "OVERLAY")
	-- The button's own size, as Blizzard's HighlightTexture of this atlas (ActionButtonTemplate.xml): the atlas's own size
	-- (46 x 45) stuck out of a 45 button by one unit at the right (2026-10-07 self-test: 0.7 on screen).
	frame.texture:SetAtlas(MARK_ATLAS)
	frame.texture:SetAllPoints(frame)
	frame:Hide()
	markFrames[button] = frame
	-- The mouse over the button takes its mark away, as Blizzard's own new-action border goes on hover (the user,
	-- 2026-11-06: "..." - a cast alone did not clear them: its spell id can be a
	-- secret on Forever, and a spell you do not cast stayed lit for good). HookScript: Blizzard's handler runs as before.
	button:HookScript("OnEnter", function() if frame:IsShown() then Bars.Seen(frame) end end)
	return frame
end

local function Leave(frame)
	if not frame:IsShown() then return end
	if ns.Motion and not ns.Motion.reduced then
		ns.Motion.Run(frame, "mark", 0.14, 0, function(p) frame:SetAlpha(1 - p) end, function() frame:Hide() end,
			function(t) return t * t * t end)
	else
		frame:Hide()
	end
end

local castWatch = CreateFrame("Frame")

-- Shows a mark on every marked slot whose spell is still there; fresh: the slots just changed, which arrive 40 ms apart.
function Bars.DrawMarks(fresh)
	local marks = Bars.Marks()
	local arriving = {}
	for _, slot in ipairs(fresh or {}) do arriving[slot] = true end
	local wanted = {}
	if active and db and db.marks ~= false then
		for slot, id in pairs(marks) do
			local _, now = Bars.Action(slot)
			-- a profession spell placed before 0.96.0 shows an empty button no cast clears: its mark goes
			if now ~= id or Ranks.Profession(id) then
				if ready then marks[slot] = nil end -- before the bars are read a slot may still be loading
			else
				local button = Bars.Button(slot)
				-- A button that draws no icon for its spell (Forever: a profession spell the check above missed) gets no
				-- mark: a lit empty slot no cast can clear (2026-10-19 report). The mark is kept, drawn once the icon is.
				local icon = button and button.icon
				local blank = icon and Plain(ns.Call(icon.IsShown, icon), "boolean") == false
				local frame = button and not blank and MarkFor(button)
				if frame then wanted[slot] = frame end
			end
		end
	end
	for slot, frame in pairs(shownMarks) do
		if wanted[slot] ~= frame then Leave(frame) shownMarks[slot] = nil end
	end
	local order = {}
	for slot in pairs(wanted) do order[#order + 1] = slot end
	table.sort(order)
	local n = 0
	for _, slot in ipairs(order) do
		local frame = wanted[slot]
		if shownMarks[slot] ~= frame or not frame:IsShown() then
			shownMarks[slot] = frame
			if ns.Motion then ns.Motion.Stop(frame, "mark") end
			frame:Show()
			if arriving[slot] and ns.Motion and not InCombat() then
				ns.Motion.Tween(0.2, math.min(n, 7) * 0.04, function(p) frame:SetAlpha(p) end)
				n = n + 1
			else
				frame:SetAlpha(1)
			end
		end
	end
	-- The cast watch runs only while a mark is up.
	castWatch:UnregisterAllEvents()
	if next(shownMarks) then
		castWatch:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		castWatch:RegisterEvent("ACTIONBAR_PAGE_CHANGED")
		castWatch:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
	end
end

function Bars.ShownMarks() return shownMarks end

-- A mark looked at (the mouse over its button): gone for good.
function Bars.Seen(frame)
	local marks = Bars.Marks()
	for slot, shown in pairs(shownMarks) do
		if shown == frame then marks[slot] = nil end
	end
	Bars.DrawMarks()
end

-- The slots whose mark a cast of this spell takes away (the exact rank, or the same name).
function Bars.Cast(spellID)
	if type(spellID) ~= "number" then return end
	local marks = Bars.Marks()
	local name = Ranks.Name(spellID)
	local changed = false
	for slot, id in pairs(marks) do
		if id == spellID or (name and Ranks.Name(id) == name) then
			marks[slot] = nil
			changed = true
		end
	end
	if changed then Bars.DrawMarks() end
end

castWatch:SetScript("OnEvent", Guard(function(_, event, _, _, spellID)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if issecretvalue(spellID) then return end
		Bars.Cast(spellID)
	else
		C_Timer.After(0, function() Bars.DrawMarks() end)
	end
end))

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, arg1)
	if event == "ACTIONBAR_SLOT_CHANGED" then
		local slot = Plain(arg1, "number")
		-- Before the bars are read (login): the actions loading in; the re-read when the world is entered sees them.
		if not slot or not ready then return end
		if slot == 0 then Bars.Baseline() else Bars.SlotChanged(slot, true) end
		-- A marked spell dragged off (or replaced): its mark leaves now, not at the next login.
		if next(shownMarks) then Bars.DrawMarks() end
		if Bars.OnChange then Bars.OnChange() end
	elseif event == "PLAYER_ENTERING_WORLD" then
		-- A login (not a reload): what waited for a free slot and the marks of the last session are let go.
		if arg1 == true and not issecretvalue(arg1) and db then
			wipe(Bars.Pending())
			wipe(Bars.Marks())
		end
		C_Timer.After(1, function()
			ready = true
			if not active then return end
			Bars.Baseline()
			Bars.DrawMarks()
		end)
	elseif event == "TRAINER_SHOW" then
		atTrainer = true
		-- a new visit: only what is learned now is new (spells of earlier visits left off the bars stay off)
		local trainer = IsTradeskillTrainer and Plain(ns.Call(IsTradeskillTrainer), "boolean")
		if db and not trainer then wipe(Bars.Pending()) end
	elseif event == "TRAINER_CLOSED" then
		atTrainer = false
	elseif event == "LEARNED_SPELL_IN_SKILL_LINE" then
		local id = Plain(arg1, "number")
		-- A class trainer only: a profession trainer's spells (Fishing, Cooking) are never new spells for the bars.
		-- Blizzard's window up too: walking away hides it through the interaction manager, maybe without TRAINER_CLOSED,
		-- and a spell from a quest or a tome later is no trainer's.
		local trainer = _G.ClassTrainerFrame
		local up = trainer and Plain(ns.Call(trainer.IsShown, trainer), "boolean")
		local tradeskill = IsTradeskillTrainer and Plain(ns.Call(IsTradeskillTrainer), "boolean")
		if atTrainer and up and not tradeskill and id and db and db.newSpells == "free" then Bars.NoteNew(id) end
		if Bars.OnChange then Bars.OnChange() end
	elseif event == "PLAYER_REGEN_ENABLED" then
		Bars.DrawMarks()
		if Bars.OnChange then Bars.OnChange() end
	end
end))

local EVENTS = { "ACTIONBAR_SLOT_CHANGED", "PLAYER_ENTERING_WORLD", "TRAINER_SHOW", "TRAINER_CLOSED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_REGEN_ENABLED" }

-- settings: the Training module's db. Active while Update bars is not Off; the marks stay drawn
-- while Mark changes is on.
function Bars.SetActive(settings)
	db = settings
	local on = settings and settings.updateBars ~= "off" or false
	events:UnregisterAllEvents()
	active = on and true or false
	if active then
		for _, event in ipairs(EVENTS) do events:RegisterEvent(event) end
		if ready then
			Bars.Baseline()
		else
			-- Switched on after login (no PLAYER_ENTERING_WORLD to come): the bars are there by now.
			C_Timer.After(2, function()
				if active and not ready then
					ready = true
					Bars.Baseline()
					Bars.DrawMarks()
				end
			end)
		end
	end
	Bars.DrawMarks()
	if not active then castWatch:UnregisterAllEvents() end
end

function Bars.Active() return active end
function Bars.Ready() return ready end
function Bars.Watching() return events:IsEventRegistered("ACTIONBAR_SLOT_CHANGED") and true or false end
function Bars.CastWatching() return castWatch:IsEventRegistered("UNIT_SPELLCAST_SUCCEEDED") and true or false end

--------------------------------------------------------------------------------
-- /spookie taintprobe: which fields of Blizzard's action bars are tainted, and by whom (issecurevariable). Read only,
-- any time. Fields read: what ACTIONBAR_SLOT_CHANGED -> OnActionBarSlotChanged -> UpdateAction -> the bar's
-- UpdateShownButtons and the grid / visibility code read (ActionButton.lua, ActionBar.lua), and the two shared event
-- lists every action button sits in (one tainted entry taints every button after it in the loop).
--------------------------------------------------------------------------------

local PROBE_BUTTON_FIELDS = { "action", "index", "bar", "container", "eventsRegistered", "buttonType", "flashing", "feedback_action", "bindingAction" }
local PROBE_BAR_FIELDS = { "numButtonsShowable", "showAllButtons", "actionButtons", "shownButtonContainers", "noSpacers",
	"visibility", "isShownExternal", "editModeForceShow", "flyoutDirection", "isHorizontal" }

function Bars.TaintProbe()
	local lines = {}
	local function Add(text) lines[#lines + 1] = text end
	local check = rawget(_G, "issecurevariable")
	if type(check) ~= "function" then
		DEFAULT_CHAT_FRAME:AddMessage("|cff2dc3e0SpookieUI taintprobe|r issecurevariable is missing on this client")
		return
	end
	local tainted, looked = {}, 0
	local function Look(owner, label, key)
		if type(owner) ~= "table" or rawget(owner, key) == nil then return end
		looked = looked + 1
		local ok, secure, by = pcall(check, owner, key)
		if ok and not secure then tainted[#tainted + 1] = ("%s.%s (%s)"):format(label, tostring(key), tostring(by or "?")) end
	end
	for _, range in ipairs(BARS) do
		local bar = _G[range.frame]
		for _, key in ipairs(PROBE_BAR_FIELDS) do Look(bar, range.frame, key) end
		for i = 1, range.last - range.first + 1 do
			local name = range.button .. i
			local button = _G[name]
			for _, key in ipairs(PROBE_BUTTON_FIELDS) do Look(button, name, key) end
		end
	end
	for _, listName in ipairs({ "ActionBarButtonEventsFrame", "ActionBarActionEventsFrame" }) do
		local frame = rawget(_G, listName)
		local list = type(frame) == "table" and rawget(frame, "frames")
		if type(list) == "table" then
			local bad, n = {}, 0
			for key, entry in pairs(list) do
				n = n + 1
				local ok, secure, by = pcall(check, list, key)
				if ok and not secure then
					local entryName = type(entry) == "table" and entry.GetName and entry:GetName() or tostring(key)
					bad[#bad + 1] = ("%s (%s)"):format(tostring(entryName), tostring(by or "?"))
				end
			end
			looked = looked + n
			Add(("%s.frames: %d entries, %d tainted%s"):format(listName, n, #bad, #bad > 0 and (": " .. table.concat(bad, ", ", 1, math.min(#bad, 8))) or ""))
		else
			Add(listName .. ".frames: not found")
		end
	end
	for _, name in ipairs({ "ACTION_BUTTON_SHOW_GRID_REASON_EVENT", "ACTION_BUTTON_SHOW_GRID_REASON_CVAR" }) do
		if rawget(_G, name) ~= nil then
			local ok, secure, by = pcall(check, name)
			if ok and not secure then tainted[#tainted + 1] = ("%s (%s)"):format(name, tostring(by or "?")) end
		end
	end
	table.insert(lines, 1, ("%d fields looked at, %d tainted; Update bars cursor / slot calls since the last reload: %d%s"):format(looked, #tainted,
		Bars.writes, InCombatLockdown() and " (in combat)" or ""))
	for i = 1, math.min(#tainted, 24) do Add("  " .. tainted[i]) end
	if #tainted > 24 then Add(("  ... and %d more"):format(#tainted - 24)) end
	if #tainted > 0 then Add("A /reload clears them. Run this again after the steps that led to the error to see which one taints.") end
	DEFAULT_CHAT_FRAME:AddMessage("|cff2dc3e0SpookieUI taintprobe|r " .. lines[1])
	for i = 2, #lines do DEFAULT_CHAT_FRAME:AddMessage("SpookieUI taintprobe " .. lines[i]) end
	Bars.lastProbe = { looked = looked, tainted = tainted }
	return looked, tainted
end
