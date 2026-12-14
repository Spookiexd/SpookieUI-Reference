-- Action bars > Macros (wave 8 part A, docs/mockups/wave8.html section 1 and its Spec): smart macros - Potion, Mana,
-- Food, Drink, Bandage - character macros that always use the best item you carry for your level, First Aid skill and
-- choices (Data/SmartMacros.lua). In game answers: docs/selftest/2026-10-07-barprobe.md.
-- 2026-10-11: Drink is always a row and a macro of its own (the "Food and drink: One macro / Two macros" choice is
-- gone; a saved foodDrink is migrated in Refresh: "one" with Food on turns Drink on).
--
-- Taint (rulebook "Action slots", review 2026-10-07): a macro that sits on an action bar changes that slot when it is
-- edited or deleted, and the slot event runs inside our call - Blizzard's bar buttons then keep our taint until a
-- reload. So the macro's text is FIXED and written when the macro is made (from a click, then a reload):
--     #showtooltip item:ID        (plain "#showtooltip" when the button's item is not in the bags)
--     /click SpookieUISmart<Kind>
--     #spookie <kind>
-- What it uses lives in our own secure button SpookieUISmart<Kind> (SecureActionButtonTemplate, type "item", item
-- "item:ID"). Only that attribute follows the bags, level and First Aid skill, out of combat (a change in combat waits
-- for PLAYER_REGEN_ENABLED; the row says "after combat"). The /click and #spookie lines never change by themselves.
--   * Why type "item", never type "macro" + macrotext (report 2026-10-11, 0.87.32: the Food macro did nothing; the
--     button was armed - smartLast held 3771/1708 - and /click reached it): a /click inside a macro that lands on a
--     type "macro" button runs C_Macro.RunMacroText while the outer macro is still executing - a macro inside a macro.
--     The client's macro executor is one C-side line loop (Blizzard_ChatFrameBase/Shared/MacroExecutionManager.lua) and
--     the nested text does not run on this 12.x engine. SECURE_ACTIONS.item (SecureTemplates.lua) calls
--     SecureCmdItemParse + SecureCmdUseItem directly - exactly what /use does (SlashCommands.lua SLASH_COMMAND.USE) -
--     with no macro in between. One item per press: Food and Drink are two macros.
--   * The click: /click Name sends button:Click("LeftButton", false) (SlashCommands.lua SLASH_COMMAND.CLICK), an up
--     click. useOnKeyDown is false on the button so it acts on the up, whatever ActionButtonUseKeyDown says
--     (SecureActionButton_OnClick), and it is registered for "AnyUp" and "AnyDown" (rulebook 2026-10-03).
--   * Bandage: no unit attribute, so the client's own targeting picks a friendly target, else yourself (auto self
--     cast). A mouseover friend needs a macro condition, which would bring the nested macro back.
--   * Icon and tooltip (2026-10-11, "can the icon be the item you eat or drink"): the first line names the button's
--     item, "#showtooltip item:ID", and the macro's icon is the question mark (134400, Constants QUESTIONMARK_INV_ICON):
--     a macro with the default ? icon takes its icon from its text (Blizzard_MacroUI SaveMacro: "default overridden icon
--     case"; IconDataProvider: the ? is index 1, file 134400), and #showtooltip <arg> is read by the client apart from the
--     other lines (C_ActionBar.IsMacroActionWithShowTooltip), so the /click body does not matter. In-game confirmation
--     pending: the icon, the tooltip, and whether the bar shows the item's count.
--     The item changes during play but the macro may sit on a bar, so the #showtooltip line is rewritten only where the
--     UI is about to go anyway: at PLAYER_LOGOUT (a /reload or a logout; the UI is torn down right after, so the slot
--     event's taint cannot matter; SM.Logout), and with the item of the moment by the page's Create / Update (a reload
--     follows). Only a macro whose /click and #spookie lines are current ("same") and whose #showtooltip item differs
--     is edited; not in combat (EditMacro is refused there) nor with the macro window open. Whether an EditMacro inside
--     PLAYER_LOGOUT is saved is NOT confirmed: /spookie macros prints each macro's shown item beside its button's.
--     No item of the kind in the bags: plain "#showtooltip" and the kind's fixed icon (SM.ICON, file IDs from Forever's
--     Item table). A different #showtooltip item is never "an older text" (SM.Core leaves that line's argument out).
--     SetMacroItem is not in Blizzard's source or API docs, so it cannot be shown to fire no slot event - not used.
--   * Ours are named " " (like the player's own: Blizzard draws a macro's name on the button otherwise) and found by
--     their hidden last line "#spookie <kind>" - never by name; a player's own "Food" is never touched.
--   * Made only by the page's Create (the band's, for all missing ones, or a row's own, for that kind; report
--     2026-10-11: the grey band button was not seen, so both are primary buttons), the player's click, and the interface reloads
--     right after: CreateMacro keeps the list sorted by name and whether the client remaps other macros' bar slots
--     inside that call is not known (spec review 2026-10-07). Never at login, never by a pass. Not in combat, not while
--     Blizzard's macro window is open (UPDATE_MACROS would reset text the player has not saved), only after a real
--     UPDATE_MACROS. A new one only with a free character slot (30 on Forever); full = the band, the row's note and
--     one chat line per session.
--   * Deleted or rewritten only from the player's click with a reload right after: switching a row off asks
--     "Delete and reload" or "Keep the macro"; a macro with an older text is rewritten by the page's Update (reloads).
--     Never in combat, never after combat by itself, never on a profile switch, a reset or a migration.
--   * Nothing of the kind in your bags: the button keeps its last item (kept per character, a RECORD). A first one
--     with nothing in the bags uses the best item your level could use.
--   * Events (only while a row is on; with every row off a kept macro's button gets its last item from the session's
--     first pass alone: KeptItems): BAG_UPDATE_DELAYED,
--     PLAYER_LEVEL_UP, SKILL_LINES_CHANGED, UPDATE_MACROS, PLAYER_REGEN_ENABLED - one pass 0.5 s after the last of a burst. No OnUpdate. PLAYER_LOGOUT on a frame of its own
--     (SM.Logout edits only the macros of rows that are on).
local _, ns = ...

local MODULE_ID = "macros"
local Guard = ns.Guard("macros")
local issecret = issecretvalue or function() return false end
local Style, Motion = ns.Style, ns.Motion

local SM = {}
ns.SmartMacros = SM

SM.KINDS = { "potion", "mana", "food", "drink", "bandage" }
SM.LABEL = { potion = "Potion", mana = "Mana", food = "Food", drink = "Drink", bandage = "Bandage" }
SM.NAME = " "
SM.FIRST_AID = 129
SM.DELAY = 0.5
-- The macro's fixed icon per kind (Forever Item table: Healing Potion, Lesser Mana Potion, Mutton Chop, Melon Juice,
-- Heavy Linen Bandage).
SM.ICON = { potion = 134831, mana = 134851, food = 133970, drink = 132796, bandage = 133688 }
-- The question mark: a macro with this icon shows what its #showtooltip names (Constants QUESTIONMARK_INV_ICON).
SM.QUESTION = 134400
local KINDS, LABEL = SM.KINDS, SM.LABEL
-- The rows' tooltips: what the macro does, how to put it on a bar, what turning it off does (report 2026-10-11: the old
-- texts were not understood).
local TIP = {
	potion = "One button that drinks your best healing potion. When you get a better one, the button switches to it by itself.",
	mana = "One button that drinks your best mana potion. When you get a better one, the button switches to it by itself.",
	food = "One button that eats your best food. When you get better food, the button switches to it by itself.",
	drink = "One button that drinks your best water or other drink. When you get a better one, the button switches to it by itself.",
	bandage = "One button that uses your best bandage for your First Aid skill: on a friendly target, else on yourself.",
}
local USE_TIP = "To put it on a bar: type /macro, open the character tab and drag the macro onto an action bar."
local ICON_TIP = "The icon and tooltip show the item it uses; after you get a better one they follow at your next reload."
SM.ICON_TIP = ICON_TIP
local OFF_TIP = "Turning this off asks whether to delete the macro too (the interface reloads) or keep it - a kept macro goes on using the last item."

local db
local frame = CreateFrame("Frame") -- the events while on
local startup = CreateFrame("Frame") -- PLAYER_ENTERING_WORLD and the first UPDATE_MACROS, once a session
local ready = { world = false, macros = false }
local scheduled = false
local full, changing, outdated = {}, {}, {} -- kind -> true
local missing = {} -- kind -> true: active, no macro yet (the page's Create band)
local fullTold = false
local listeners = {}
local buttons = {} -- kind -> our secure button

local Plain = ns.Plain

local Call = ns.Call

local function InCombat() return InCombatLockdown() and true or false end

-- Blizzard's macro window open: no macro is made, changed or deleted (its UPDATE_MACROS resets unsaved text).
local function MacroWindowOpen()
	local f = _G.MacroFrame
	return type(f) == "table" and f.IsShown and f:IsShown() and true or false
end
SM.MacroWindowOpen = MacroWindowOpen

--------------------------------------------------------------------------------
-- The data and the choice (pure: SM.Pick is what the self-test and the harness check)
--------------------------------------------------------------------------------

local function Data(kind)
	local data = ns.Data and ns.Data.SmartMacros
	return data and data[kind] or {}
end

local KIND_OF -- itemID -> kind, built once
function SM.KindOf(itemID)
	if not KIND_OF then
		KIND_OF = {}
		for _, kind in ipairs({ "potion", "mana", "food", "drink", "bandage" }) do
			for _, e in ipairs(Data(kind)) do KIND_OF[e[1]] = kind end
		end
	end
	return KIND_OF[itemID]
end

-- Classes with no mana bar get no Mana macro and no drink (Data/Restock.lua's drinkers: hunters drink too).
function SM.HasMana(class)
	if not class then class = select(2, UnitClass("player")) end
	local restock = ns.Data and ns.Data.Restock
	local drinkers = restock and restock.drinkers
	if drinkers then return drinkers[class] == true end
	return class ~= "WARRIOR" and class ~= "ROGUE"
end

local function Usable(kind, e, level, skill, opts)
	if (e[2] or 0) > level then return false end
	if kind == "bandage" and (e[4] or 0) > skill then return false end
	if kind == "food" and (opts.buffFood or "keep") ~= "use" and (e[5] or 0) % 4 >= 2 then return false end
	return true
end

-- The item a macro of this kind uses now: from bags (itemID -> count), for this level and First Aid skill.
-- opts = { order = "best" | "weakest", buffFood = "keep" | "use", noMana = bool }. Conjured items first (they go
-- anyway), then the most (best) or the least (weakest) restored. Nil when nothing usable is carried.
function SM.Pick(kind, bags, level, skill, opts)
	opts = opts or {}
	if (kind == "mana" or kind == "drink") and opts.noMana then return nil end
	local best
	for _, e in ipairs(Data(kind)) do
		local count = bags and bags[e[1]]
		if count and count > 0 and Usable(kind, e, level or 1, skill or 0, opts) then
			if not best then
				best = e
			else
				local conjured, bestConjured = (e[5] or 0) % 2 == 1, (best[5] or 0) % 2 == 1
				if conjured ~= bestConjured then
					if conjured then best = e end
				elseif opts.order == "weakest" then
					if e[3] < best[3] then best = e end
				elseif e[3] > best[3] then
					best = e
				end
			end
		end
	end
	return best and best[1] or nil
end

-- With nothing carried: the best item this level could use (never conjured or buff food).
function SM.ForLevel(kind, level, skill, opts)
	opts = opts or {}
	if (kind == "mana" or kind == "drink") and opts.noMana then return nil end
	local best
	for _, e in ipairs(Data(kind)) do
		if (e[5] or 0) == 0 and Usable(kind, e, level or 1, skill or 0, { buffFood = "keep" }) and (not best or e[3] > best[3]) then best = e end
	end
	return best and best[1] or nil
end

-- The button's name and the macro's text: "#showtooltip item:ID" when itemID is given (the icon and tooltip show that
-- item), else plain "#showtooltip"; the /click and #spookie lines are fixed.
function SM.ButtonName(kind) return "SpookieUISmart" .. kind:sub(1, 1):upper() .. kind:sub(2) end
function SM.Body(kind, itemID)
	local show = itemID and ("#showtooltip item:" .. itemID) or "#showtooltip"
	return show .. "\n/click " .. SM.ButtonName(kind) .. "\n#spookie " .. kind
end

-- The macro's icon for that text: the question mark (it then shows the #showtooltip item), else the kind's own.
function SM.IconFor(kind, itemID)
	return itemID and SM.QUESTION or (SM.ICON[kind] or SM.QUESTION)
end

-- The button's "item" attribute for an item ID: "item:ID" (SecureCmdItemParse passes it on to C_Item.UseItemByName,
-- the same as /use item:ID).
function SM.ItemAttribute(itemID)
	return itemID and ("item:" .. itemID) or nil
end

-- Our mark: the body's last line that is not empty, "#spookie <kind>". The kind (lower case) or nil.
function SM.MarkOf(body)
	if type(body) ~= "string" or issecret(body) then return nil end
	local last
	for line in body:gmatch("[^\r\n]+") do
		if line:match("%S") then last = line end
	end
	local kind = last and last:match("^%s*#spookie%s+(%a+)%s*$")
	return kind and kind:lower() or nil
end

-- The client may change a body's ends (rulebook 2026-09-22: the backup macros): compared without \r and trailing space.
function SM.Normalize(body)
	if type(body) ~= "string" or issecret(body) then return "" end
	return (body:gsub("\r", ""):gsub("[%s]+$", ""))
end

-- The text without the #showtooltip line's argument: what makes a macro "same" or "an older text". The item the
-- first line names follows the bags (rewritten at a reload) and is never a reason for the Update band.
function SM.Core(body)
	local text = SM.Normalize(body)
	return (text:gsub("^#showtooltip[^\n]*", "#showtooltip", 1))
end

-- The item the first line shows ("#showtooltip item:ID"), or nil (plain #showtooltip, or anything else).
function SM.ShowItem(body)
	local first = SM.Normalize(body):match("^[^\n]*") or ""
	return tonumber(first:match("^#showtooltip%s+item:(%d+)%s*$"))
end

-- The item a macro should show for its button's "item" attribute: its ID when that item is in the bags, else nil.
function SM.ShownItem(item, bags)
	local id = type(item) == "string" and not issecret(item) and tonumber(item:match("^item:(%d+)$")) or nil
	if id and bags and (bags[id] or 0) > 0 then return id end
	return nil
end

--------------------------------------------------------------------------------
-- The game: bags, level, skill, macros
--------------------------------------------------------------------------------

-- Every item the data knows that is in the bags: itemID -> count (one pass over the bags).
function SM.Bags()
	-- The shared snapshot's counts (UI/Bags.lua, audit 2026-10-08 H3), the reagent bag too: no slot read here.
	local counts = {}
	for id, n in pairs(ns.Bags.Counts({ reagent = true })) do
		if SM.KindOf(id) then counts[id] = n end
	end
	return counts
end

function SM.FirstAid()
	local info = C_SkillInfo and Call(C_SkillInfo.GetSkillLineInfoByID, SM.FIRST_AID)
	return type(info) == "table" and Plain(info.rank, "number") or 0
end

local function Level() return Plain(UnitLevel("player"), "number") or 1 end

local function Limits()
	local consts = Constants and Constants.MacroConsts
	local base = consts and Plain(consts.MAX_ACCOUNT_MACROS, "number") or 120
	local max = consts and Plain(consts.MAX_CHARACTER_MACROS, "number") or 30
	local _, numChar = GetNumMacros()
	return base, max, Plain(numChar, "number") or 0
end
SM.Limits = Limits

-- This character's macros carrying our mark: kind -> macro index (the first of each kind), and how many character
-- macros there are and may be. Kept until the macros change (audit 2026-10-08 B4: every bag change read up to 30
-- bodies): UPDATE_MACROS, each write of ours, a refresh, the macro window closing (SM.ForgetScan). A copy each time.
local scanned
function SM.ForgetScan() scanned = nil end
function SM.Scan()
	-- Kept only while UPDATE_MACROS is heard (the rows on): off, every read is fresh (the page, the bar sets).
	if not frame:IsEventRegistered("UPDATE_MACROS") then scanned = nil end
	if not scanned then
		local base, max, count = Limits()
		local found = {}
		for i = base + 1, base + count do
			local kind = SM.MarkOf(GetMacroBody(i))
			if kind and not found[kind] then found[kind] = i end
		end
		scanned = { found = found, count = count, max = max }
	end
	local copy = {}
	for kind, index in pairs(scanned.found) do copy[kind] = index end
	return copy, scanned.count, scanned.max
end

--------------------------------------------------------------------------------
-- What each row wants
--------------------------------------------------------------------------------

-- One of the five rows on (0.89.4: the page's own switch is gone; each row is its own).
local function AnyRow(settings)
	if not settings then return false end
	for _, kind in ipairs(KINDS) do
		if settings[kind] then return true end
	end
	return false
end
SM.AnyRow = AnyRow

-- Kept macros go on using their last item (OFF_TIP): this character's last items on record, read without making the
-- record (nil when none). With every row off they are armed by the session's first pass and nothing listens after
-- (0.93: the hidden keptMacros switch, a tile with no page row, and the events it kept running went - options audit
-- 2026-10-18, off-free run B).
local function KeptItems(settings)
	local records = settings and settings.smartLast
	local mine = type(records) == "table" and records[ns.CharacterKey()]
	return type(mine) == "table" and next(mine) ~= nil and mine or nil
end

-- A row in force: on, and the kind fits this character (Mana and Drink only with a mana bar).
function SM.Active(kind, settings)
	settings = settings or db
	if not (settings and settings[kind]) then return false end
	if (kind == "mana" or kind == "drink") and not SM.HasMana() then return false end
	return true
end

-- The last items each button used, per character (kept when the bags run out; a RECORD, never part of a profile).
local function LastItems()
	if not db then return {} end
	return ns.PerCharacter(db, "smartLast")
end

-- What each active kind's button should use now: kind -> { item = "item:ID", ids = { ID } }.
-- last: kind -> { ID } the button used before (kept when nothing is carried; an old Food record may carry a drink
-- second, which is ignored).
function SM.Wanted(last, bags, level, skill, settings)
	settings = settings or db or {}
	local opts = { order = settings.order or "best", buffFood = settings.buffFood or "keep", noMana = not SM.HasMana() }
	local out = {}
	for _, kind in ipairs(KINDS) do
		if SM.Active(kind, settings) then
			local had = last and last[kind] or {}
			local id = SM.Pick(kind, bags, level, skill, opts) or (SM.KindOf(had[1] or 0) == kind and had[1]) or SM.ForLevel(kind, level, skill, opts)
			if id then out[kind] = { item = SM.ItemAttribute(id), ids = { id } } end
		end
	end
	return out
end

-- Settings saved before 2026-10-11 carry foodDrink ("one": Food ate and drank; "two": Drink had its own macro). Drink
-- is always its own row now: "one" with Food on turns Drink on, so nobody loses drinking. The key goes. True if changed.
function SM.MigrateFoodDrink(settings)
	if type(settings) ~= "table" or settings.foodDrink == nil then return false end
	if settings.foodDrink ~= "two" and settings.food then settings.drink = true end
	settings.foodDrink = nil
	return true
end

--------------------------------------------------------------------------------
-- Our buttons (the /click targets)
--------------------------------------------------------------------------------

local function Button(kind)
	local button = buttons[kind]
	if button then return button end
	button = CreateFrame("Button", SM.ButtonName(kind), UIParent, "SecureActionButtonTemplate")
	button:SetSize(1, 1)
	button:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -100, 100) -- off screen; /click needs no place
	-- Up and down (rulebook 2026-10-03); with useOnKeyDown false it acts on the release, which /click sends.
	button:RegisterForClicks("AnyUp", "AnyDown")
	-- Fixed at load (out of combat: the file loads before any fight): it acts on the up click /click sends.
	button:SetAttribute("useOnKeyDown", false)
	buttons[kind] = button
	return button
end
for _, kind in ipairs(KINDS) do Button(kind) end
SM.Button = function(kind) return buttons[kind] end

-- The button's item set out of combat; false in combat (it waits for PLAYER_REGEN_ENABLED). Type "item", never
-- "macro" (see the header: a /click from a macro into macrotext does not run). A macrotext left from 0.87.32 and
-- earlier is cleared.
local function Arm(kind, item)
	local button = Button(kind)
	if button:GetAttribute("type") == "item" and button:GetAttribute("item") == item and button:GetAttribute("macrotext") == nil
		and button:GetAttribute("useOnKeyDown") == false then
		return true
	end
	if InCombat() then return false end
	button:SetAttribute("useOnKeyDown", false)
	button:SetAttribute("macrotext", nil)
	button:SetAttribute("item", item)
	button:SetAttribute("type", "item")
	return true
end
SM.Arm = Arm

--------------------------------------------------------------------------------
-- Macros
--------------------------------------------------------------------------------

SM.writes = { create = 0, edit = 0, delete = 0 } -- counted for the harness and /spookie macros

local lastSignature
-- Listeners and the open page hear of a change; force for a click (the row's own redraw).
local function Notify(force)
	local parts = {}
	for _, kind in ipairs(KINDS) do
		local b = buttons[kind]
		parts[#parts + 1] = table.concat({ kind, tostring(b and b:GetAttribute("item")), tostring(full[kind]),
			tostring(changing[kind]), tostring(outdated[kind]), tostring(missing[kind]) }, ":")
	end
	local _, _, count = Limits()
	parts[#parts + 1] = tostring(count)
	local signature = table.concat(parts, "|")
	if not force and signature == lastSignature then return end
	lastSignature = signature
	for _, fn in ipairs(listeners) do Call(fn) end
	if ns.Panel and ns.Panel.RefreshPage then ns.Panel.RefreshPage(MODULE_ID) end
end
SM.Notify = Notify
function SM.OnChange(fn) listeners[#listeners + 1] = fn end

function SM.Changing(kind) return changing[kind] == true end
function SM.Full(kind) return full[kind] == true end
function SM.Outdated(kind) return outdated[kind] == true end

-- Where a kind's macro stands: "same", "outdated" (an older text: only Update rewrites it) or "missing" (only Create
-- makes it). The #showtooltip item is left out (SM.Core): it follows at the next reload (SM.Logout). A pass only
-- reads; it never makes, changes or deletes a macro.
function SM.Status(kind, found)
	found = found or SM.Scan()
	local index = found[kind]
	if not index then return "missing" end
	if SM.Core(GetMacroBody(index)) == SM.Core(SM.Body(kind)) then return "same" end
	return "outdated"
end

-- The item kind's macro should show now: its button's item, when carried (nil: plain #showtooltip, the kind's icon).
function SM.WantedShow(kind, bags)
	local button = buttons[kind]
	return SM.ShownItem(button and button:GetAttribute("item"), bags or SM.Bags())
end

function SM.Missing(kind) if kind then return missing[kind] == true end return missing end
local function MissingCount() local n = 0 for _ in pairs(missing) do n = n + 1 end return n end
SM.MissingCount = MissingCount

-- A row switched off whose macro was kept ("Keep the macro"): its button keeps the last item it used, so the kept
-- macro still works as the row's tip says.
local function ArmKept(last, wanted)
	for _, kind in ipairs(KINDS) do
		local had = not wanted[kind] and last[kind] and last[kind][1]
		if had and not (buttons[kind] and buttons[kind]:GetAttribute("item")) then Arm(kind, SM.ItemAttribute(had)) end
	end
end

local function Pass()
	scheduled = false
	wipe(changing)
	if not AnyRow(db) then
		local kept = ready.world and KeptItems(db)
		if kept then ArmKept(kept, {}) end
		-- A pass in combat (a /reload mid-fight) cannot arm them: once more when the fight ends (reviewer, 0.94.0).
		if kept and InCombatLockdown() then startup:RegisterEvent("PLAYER_REGEN_ENABLED") end
		Notify()
		return
	end
	if not ready.world then return end
	-- 1. The buttons: what each uses now (out of combat; in combat the row says "after combat").
	local last = LastItems()
	local wanted = SM.Wanted(last, SM.Bags(), Level(), SM.FirstAid(), db)
	for kind, want in pairs(wanted) do
		if Arm(kind, want.item) then
			last[kind] = { want.ids[1] }
		else
			changing[kind] = true
		end
	end
	ArmKept(last, wanted)
	-- 2. The macros: read only. A missing one is made by the page's Create (a click, then a reload): CreateMacro keeps
	-- the list sorted by name, and whether the client remaps other macros' bar slots inside that call is not known.
	if ready.macros then
		local found, count, max = SM.Scan()
		local nowMissing, nowFull, nowOld = {}, {}, {}
		local free = max - count
		for _, kind in ipairs(KINDS) do
			if wanted[kind] then
				local status = SM.Status(kind, found)
				if status == "outdated" then nowOld[kind] = true
				elseif status == "missing" then
					if free > 0 then nowMissing[kind] = true free = free - 1 else nowFull[kind] = true end
				end
			end
		end
		missing, full, outdated = nowMissing, nowFull, nowOld
		if next(full) and not fullTold then
			fullTold = true
			local names = {}
			for _, kind in ipairs(KINDS) do if full[kind] then names[#names + 1] = LABEL[kind] end end
			ns.Print(("character macros are full (%d of %d): no room for %s. Delete one in the macro window to add it."):format(count, max, table.concat(names, ", ")))
		end
	end
	Notify()
end
SM.Pass = Guard(Pass)

local function Schedule()
	if scheduled then return end
	scheduled = true
	C_Timer.After(SM.DELAY, SM.Pass)
end
SM.Schedule = Schedule

-- Deleting or rewriting a macro of ours: only from the player's click, and the interface reloads right after (the
-- macro may sit on a bar; its slot changes inside the call). Not in combat, not with the macro window open.
local function CanRewrite()
	if InCombat() then ns.Print("macros can't change in combat.") return false end
	if MacroWindowOpen() then ns.Print("close the macro window first.") return false end
	return true
end

-- The page's Create: every missing smart macro made (only that kind's, from a row's own Create), then the interface
-- reloads (the same click). The text names the button's item when it is carried (icon and tooltip show it).
function SM.CreateAndReload(only)
	if not ready.macros then ns.Print("your macros have not loaded yet; try again in a moment.") return false end
	if not CanRewrite() then return false end
	local made = 0
	local bags = SM.Bags()
	for _, kind in ipairs(KINDS) do
		if missing[kind] and (only == nil or only == kind) then
			local _, count, max = SM.Scan()
			if count < max and not SM.Scan()[kind] then
				local id = SM.WantedShow(kind, bags)
				CreateMacro(SM.NAME, SM.IconFor(kind, id), SM.Body(kind, id), true) -- reload follows (SM.Reload below, the same click)
				SM.ForgetScan() -- the indexes moved or the body changed
				SM.writes.create = SM.writes.create + 1
				made = made + 1
			end
		end
	end
	if made > 0 then SM.Reload() end
	return made > 0
end

function SM.DeleteAndReload(kind)
	if not CanRewrite() then return false end
	local index = SM.Scan()[kind]
	if not index then return false end
	DeleteMacro(index) -- reload follows (ReloadUI below, the same click)
	SM.ForgetScan() -- the indexes moved or the body changed
	SM.writes.delete = SM.writes.delete + 1
	SM.Reload()
	return true
end

-- Several kinds' macros deleted in one click, then one reload (the Modules overview's Smart macros tile off). Indexes
-- shift as macros go, so each is looked up again right before its delete.
function SM.DeleteAllAndReload(kinds)
	if not CanRewrite() then return false end
	local done = 0
	for _, kind in ipairs(kinds or {}) do
		local index = SM.Scan()[kind]
		if index then
			DeleteMacro(index) -- reload follows (SM.Reload below, the same click)
			SM.ForgetScan() -- the indexes moved or the body changed
			SM.writes.delete = SM.writes.delete + 1
			done = done + 1
		end
	end
	if done > 0 then SM.Reload() end
	return done > 0
end

-- Every macro of ours with an older text gets the current one (with the item of the moment): from the page's Update
-- button, then a reload. A macro that differs only in its #showtooltip item is left to SM.Logout.
function SM.UpdateAndReload()
	if not CanRewrite() then return false end
	local found = SM.Scan()
	local bags = SM.Bags()
	local done = 0
	for kind, index in pairs(found) do
		if SM.Active(kind) and SM.Status(kind, found) == "outdated" then
			local id = SM.WantedShow(kind, bags)
			EditMacro(index, nil, SM.IconFor(kind, id), SM.Body(kind, id)) -- reload follows (ReloadUI below, the same click)
			SM.ForgetScan() -- the indexes moved or the body changed
			SM.writes.edit = SM.writes.edit + 1
			done = done + 1
		end
	end
	if done > 0 then SM.Reload() end
	return done > 0
end

-- PLAYER_LOGOUT (fires on a /reload and a logout; the UI is torn down right after, so the slot event that EditMacro
-- fires inside our call cannot leave Blizzard's bar buttons tainted for anything): each active macro of ours whose
-- text is current but whose #showtooltip item is not the one its button uses now (carried) gets that line and the
-- matching icon. Nothing in combat (EditMacro is refused there: a /reload in combat waits for the next one), nothing
-- with the macro window open, nothing before the macros loaded. The number of macros edited.
function SM.Logout()
	if not (AnyRow(db) and ready.macros) then return 0 end
	if InCombat() or MacroWindowOpen() then return 0 end
	local found = SM.Scan()
	local bags = SM.Bags()
	local done = 0
	for _, kind in ipairs(KINDS) do
		local index = found[kind]
		if index and SM.Active(kind) and SM.Status(kind, found) == "same" then
			local id = SM.WantedShow(kind, bags)
			if SM.ShowItem(GetMacroBody(index)) ~= id then
				EditMacro(index, nil, SM.IconFor(kind, id), SM.Body(kind, id)) -- reload follows (PLAYER_LOGOUT: the UI is torn down right after)
				SM.ForgetScan() -- the indexes moved or the body changed
				SM.writes.edit = SM.writes.edit + 1
				done = done + 1
			end
		end
	end
	return done
end

-- The reload after a rewrite (the harness replaces it to count).
-- The game blocks an addon's ReloadUI (2026-11-06 BugSack): a notice whose button is the secure /reload.
function SM.Reload()
	if ns.Setup and ns.Setup.AskReload then ns.Setup.AskReload("Macros written. Reload to finish.") else ReloadUI() end
end

-- Off asks whether the macros go too: one question for every macro of the rows switched off in one click. Our own
-- ask, never a StaticPopup (one shown from addon code taints Blizzard's list of shown dialogs: Modules/Combat/Helpers.lua's
-- combat log question). In the options window its confirm popup (UI/Confirm.lua), else SpookieUI's notice; both with
-- the answers rule (docs/DESIGN.md 4 "Answers"): Delete first, Keep after it. kinds: the kinds whose macro exists.
function SM.AskDelete(kinds)
	if type(kinds) ~= "table" or #kinds == 0 then return end
	local one = #kinds == 1
	local title = one and ("Delete your %s macro too?"):format(LABEL[kinds[1]] or kinds[1])
		or ("Delete your %d smart macros too?"):format(#kinds)
	local text = "Reloads right after, so your bars stay clean."
	local function Delete()
		if one then SM.DeleteAndReload(kinds[1]) else SM.DeleteAllAndReload(kinds) end
	end
	local window = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	if window and window:IsShown() and ns.Confirm and ns.Confirm.Open then
		ns.Confirm.Open({ title = title, text = text, action = "Delete", danger = true, owner = "smartMacros", onConfirm = Guard(Delete) })
	elseif ns.Setup and ns.Setup.Notice then
		ns.Setup.Notice({ title = title, text = text, button = "Delete", other = "Keep", danger = true, onButton = Guard(Delete) })
	end
end

-- The page's row switch (the player's click): on arms the button and makes the macro; off asks whether to delete the
-- macro (with a reload) or keep it as a plain macro. Only this path ever offers a deletion.
function SM.SetRow(kind, value)
	ns.SetOption(MODULE_ID, kind, value and true or false)
	if not value and SM.Scan()[kind] then
		if InCombat() or MacroWindowOpen() then
			ns.Print(("the %s macro stays (%s). Delete it in the macro window, or switch the row on and off again later."):format(
				LABEL[kind], InCombat() and "in combat" or "the macro window is open"))
		else
			SM.AskDelete({ kind })
		end
	end
	Schedule()
	Notify(true)
end

-- Several rows switched in one click (the Modules overview's Smart macros tile): as SM.SetRow per row, but off asks
-- once for every macro of those rows that exists ("Delete your 3 smart macros too?"), deletes them all and reloads once.
function SM.SetRows(kinds, value)
	local found = SM.Scan()
	local made = {}
	for _, kind in ipairs(kinds or {}) do
		ns.SetOption(MODULE_ID, kind, value and true or false)
		if not value and found[kind] then made[#made + 1] = kind end
	end
	if #made > 0 then
		if InCombat() or MacroWindowOpen() then
			ns.Print(("your smart macros stay (%s). Delete them in the macro window, or switch the rows on and off again later."):format(
				InCombat() and "in combat" or "the macro window is open"))
		else
			SM.AskDelete(made)
		end
	end
	Schedule()
	Notify(true)
end

-- "Stop updating" in Macro check: the row off, the macro kept as a plain macro (its button keeps the last item).
function SM.StopUpdating(kind)
	ns.SetOption(MODULE_ID, kind, false)
	Notify(true)
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

-- SKILL_LINES_CHANGED fires on every skill-up (weapon skills in combat too): only First Aid's rank decides a row (the
-- bandage), so a pass only when it changed (audit 2026-10-08 C8).
local firstAid
frame:SetScript("OnEvent", Guard(function(_, event)
	if event == "UPDATE_MACROS" then ready.macros = true scanned = nil end
	if event == "SKILL_LINES_CHANGED" then
		local rank = SM.FirstAid()
		if rank == firstAid then return end
		firstAid = rank
	end
	Schedule()
end))

startup:RegisterEvent("PLAYER_ENTERING_WORLD")
startup:RegisterEvent("UPDATE_MACROS")
startup:SetScript("OnEvent", Guard(function(self, event)
	if event == "PLAYER_ENTERING_WORLD" then ready.world = true elseif event == "UPDATE_MACROS" then ready.macros = true scanned = nil end
	self:UnregisterEvent(event)
	Schedule()
end))

-- A /reload or a logout: the macros' #showtooltip items follow their buttons (SM.Logout says when it writes nothing).
-- Registered only while a row is on (Refresh; plan 2026-10-12 Task 28): with none, SM.Logout writes nothing.
local logout = CreateFrame("Frame")
logout:SetScript("OnEvent", Guard(function() SM.Logout() end))
function SM.LogoutFrame() return logout end

-- The macro window closed: what waited for it runs.
if EventUtil and EventUtil.ContinueOnAddOnLoaded then
	EventUtil.ContinueOnAddOnLoaded("Blizzard_MacroUI", Guard(function()
		local f = _G.MacroFrame
		if type(f) == "table" and f.HookScript then f:HookScript("OnHide", Guard(function() scanned = nil Schedule() end)) end
	end))
end

local EVENTS = { "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "UPDATE_MACROS", "PLAYER_REGEN_ENABLED" }

local function Refresh(settings)
	db = settings
	scanned = nil
	SM.MigrateFoodDrink(settings) -- before 2026-10-11 Food could eat and drink in one macro
	if AnyRow(db) then logout:RegisterEvent("PLAYER_LOGOUT") else logout:UnregisterEvent("PLAYER_LOGOUT") end
	if AnyRow(db) then
		for _, event in ipairs(EVENTS) do
			if not C_EventUtils or C_EventUtils.IsEventValid(event) then frame:RegisterEvent(event) end
		end
		Schedule()
	else
		frame:UnregisterAllEvents()
		wipe(changing)
		Notify()
	end
	if ns.MacroCheck then ns.MacroCheck.Refresh() end
end

-- For the harness and the self-test.
function SM.Ready() return ready.world and ready.macros end
function SM.SetReady(world, macros) ready.world, ready.macros = world, macros end
function SM.Frame() return frame end
function SM.ResetSession() fullTold = false wipe(full) wipe(outdated) wipe(missing) lastSignature = nil scanned = nil end

--------------------------------------------------------------------------------
-- The page: rows, icons, the preview strip
--------------------------------------------------------------------------------

local function ItemName(id)
	if not id then return nil end
	local name = Plain(Call(C_Item.GetItemNameByID, id), "string")
	if name then return name end
	local item = Item and Item.CreateFromItemID and Call(Item.CreateFromItemID, Item, id)
	if item and not SM.loading then SM.loading = {} end
	if item and not SM.loading[id] then
		SM.loading[id] = true
		Call(item.ContinueOnItemLoad, item, Guard(function() Notify(true) end))
	end
	return nil
end
local function ItemIcon(id)
	return id and Plain(Call(C_Item.GetItemIconByID, id), "number") or 134400
end

-- One read of the macros and the bags for a whole redraw: { found, bags, wanted }.
function SM.State()
	local found = SM.Scan()
	local bags = SM.Bags()
	return { found = found, bags = bags, wanted = SM.Wanted(LastItems(), bags, Level(), SM.FirstAid(), db) }
end

-- What a row says it uses now: "Healing Potion x4"; and its item.
function SM.Describe(kind, state)
	state = state or SM.State()
	local want = state.wanted[kind]
	if not want then return nil end
	local parts = {}
	for _, id in ipairs(want.ids) do
		parts[#parts + 1] = ("%s x%d"):format(ItemName(id) or ("item " .. id), state.bags[id] or 0)
	end
	return table.concat(parts, "  \194\183  "), want.ids[1], state.found[kind]
end

local rowParts = {}
local NOTE_W = 100 -- the row's note column ("Needs Update" and "after combat" are the longest)

local function DecorateRow(kind)
	return function(region, widget, note)
		-- The icon is a picture only: a pickup from addon code (PickupMacro) taints every bar (rulebook "Action slots"),
		-- and opening Blizzard's macro window from our code runs its OnShow tainted. The player drags it from /macro.
		local icon = CreateFrame("Frame", nil, region)
		icon:SetSize(20, 20)
		icon:SetPoint("LEFT", widget, "RIGHT", 10, 0)
		icon.tex = icon:CreateTexture(nil, "ARTWORK")
		icon.tex:SetAllPoints()
		icon.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		icon:EnableMouse(true)
		icon:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(LABEL[kind] .. " macro", 1, 1, 1)
			if SM.Scan()[kind] then
				GameTooltip:AddLine(USE_TIP, 0.86, 0.87, 0.88, true)
				GameTooltip:AddLine(ICON_TIP, 0.6, 0.6, 0.6, true)
			else
				GameTooltip:AddLine("No macro yet: Create on this row makes it, and the interface reloads once.", 0.86, 0.87, 0.88, true)
			end
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- The note keeps a column of its own at the row's end ("after combat", "Macros full"); the item text runs up to it.
		note:ClearAllPoints()
		note:SetPoint("RIGHT", region, "RIGHT", -12, 0)
		note:SetWidth(NOTE_W)
		local text = Style.Text(region, 11, "muted")
		text:SetPoint("LEFT", icon, "RIGHT", 8, 0)
		text:SetPoint("RIGHT", region, "RIGHT", -(12 + NOTE_W + 8), 0)
		text:SetJustifyH("LEFT")
		text:SetWordWrap(false)
		-- No macro yet: the row's own Create, in the note column (report 2026-10-11: the rows looked like the place to
		-- create, and the band's button was not seen). Makes only this kind's macro; the interface reloads (the click).
		local create = ns.Widgets.PrimaryButton(region, "Create", function() SM.CreateAndReload(kind) end)
		create:SetSize(64, 20)
		create:SetPoint("RIGHT", region, "RIGHT", -12, 0)
		create:SetScript("OnEnter", function(self)
			self.fill:SetAlpha(1)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText("Make your " .. LABEL[kind] .. " macro", 1, 1, 1)
			GameTooltip:AddLine("The interface reloads once. Then drag it from /macro (character tab) onto an action bar.", 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		create:SetScript("OnLeave", function(self) self.fill:SetAlpha(0.85) GameTooltip:Hide() end)
		create:Hide()
		rowParts[kind] = { icon = icon, text = text, note = note, create = create }
	end
end

-- The rows' icons and texts, in place (the page's scene Update calls this on every refresh).
local lastIcon = {}
function SM.PaintRows(state)
	if not next(rowParts) then return end
	state = state or SM.State()
	for _, kind in ipairs(KINDS) do
		local parts = rowParts[kind]
		if parts then
			local said, id = nil, nil
			local active = db and SM.Active(kind)
			if active then said, id = SM.Describe(kind, state) end
			-- No macro yet: the row says so and carries its own Create (the note column is empty then: RowNote).
			local noMacro = active and missing[kind] == true
			if noMacro then said = "No macro yet" .. (said and ("  \194\183  " .. said) or "") end
			parts.text:SetText(said or "")
			parts.text:SetTextColor(Style.Color(noMacro and "text" or "muted"))
			if parts.create then parts.create:SetShown(noMacro) end
			local icon = id and ItemIcon(id) or nil
			parts.icon:SetShown(icon ~= nil)
			if icon then
				parts.icon.tex:SetTexture(icon)
				if lastIcon[kind] and lastIcon[kind] ~= icon and Motion and not Motion.reduced then
					-- the item changed (bags, level): only the icon cross-fades, 120 ms
					Motion.Run(parts.icon, "swap", 0.12, 0, function(p) parts.icon:SetAlpha(0.2 + 0.8 * p) end)
				end
				lastIcon[kind] = icon
			end
		end
	end
end
function SM.RowParts(kind) return rowParts[kind] end

-- The preview strip: the macros as buttons (icon, count), and a tooltip-like note of the row under the pointer.
local SCENE_KINDS = { "potion", "mana", "food", "drink", "bandage" }
SM.strips = {} -- the scenes' frames (the self-test checks the shown one's buttons)
local function BuildStrip(f)
	SM.strips[#SM.strips + 1] = f
	f.buttons = {}
	for index, kind in ipairs(SCENE_KINDS) do
		local b = CreateFrame("Frame", nil, f)
		b:SetSize(36, 36)
		b:SetPoint("LEFT", 16 + (index - 1) * 40, 0)
		b.edge = Style.Solid(b, "BACKGROUND", "line")
		b.edge:SetAllPoints()
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetPoint("TOPLEFT", 1, -1)
		b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
		b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		b.count:SetPoint("BOTTOMRIGHT", -2, 2)
		b.kind = kind
		-- Pointing at an icon names the macro and what it uses now (report 2026-10-11: the preview was unclear).
		b:EnableMouse(true)
		b:SetScript("OnEnter", function(self)
			local want = self.want
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
			GameTooltip:SetText(LABEL[self.kind] .. " macro", 1, 1, 1)
			if want and want.ids[1] then
				GameTooltip:AddLine("Uses " .. (ItemName(want.ids[1]) or "?") .. " now - it switches by itself when you carry a better one", NORMAL_FONT_COLOR:GetRGB())
			end
			GameTooltip:AddLine(ICON_TIP, 0.86, 0.87, 0.88, true)
			GameTooltip:AddLine(USE_TIP, 0.6, 0.6, 0.6, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		f.buttons[index] = b
	end
	f.name = Style.Text(f, 14, "text")
	f.name:SetJustifyH("LEFT")
	f.name:SetWordWrap(false)
	f.use = Style.Text(f, 11, "ok")
	f.use:SetJustifyH("LEFT")
	f.use:SetWordWrap(true)
	f.use:SetMaxLines(2)
	f.hint = Style.Text(f, 11, "muted")
	f.hint:SetJustifyH("LEFT")
end

local useLines = {}
local function UseLine(id)
	if useLines[id] ~= nil then return useLines[id] or nil end
	local data = C_TooltipInfo and Call(C_TooltipInfo.GetItemByID, id)
	for _, line in ipairs(type(data) == "table" and data.lines or {}) do
		local text = Plain(line.leftText, "string")
		if text and text:find("^Use:") then useLines[id] = text return text end
	end
	if type(data) == "table" then useLines[id] = false end
	return nil
end

local function PaintStrip(f, focus, state)
	local bags, wanted = state.bags, state.wanted
	local x = 16
	for _, b in ipairs(f.buttons) do
		local want = wanted[b.kind]
		b:SetShown(want ~= nil)
		b.want = want
		if want then
			b:ClearAllPoints()
			b:SetPoint("LEFT", x, 0)
			x = x + 40
			b.icon:SetTexture(ItemIcon(want.ids[1]))
			b.count:SetText(tostring(bags[want.ids[1]] or 0))
			b:SetAlpha((focus == nil or focus == b.kind) and 1 or 0.35)
		end
	end
	local left = math.max(x + 12, 16 + 40 * 2 + 12)
	f.name:ClearAllPoints()
	f.name:SetPoint("TOPLEFT", left, -22)
	f.name:SetPoint("RIGHT", -16, 0)
	f.use:ClearAllPoints()
	f.use:SetPoint("TOPLEFT", f.name, "BOTTOMLEFT", 0, -4)
	f.use:SetPoint("RIGHT", -16, 0)
	f.hint:ClearAllPoints()
	f.hint:SetPoint("LEFT", left, 0)
	f.hint:SetPoint("RIGHT", -16, 0)
	f.hint:SetWordWrap(true)
	local want = focus and wanted[focus]
	if want then
		local id = want.ids[1]
		f.name:SetText(ItemName(id) or (LABEL[focus] .. " macro"))
		f.use:SetText(UseLine(id) or "")
		f.hint:SetText("")
	else
		f.name:SetText("")
		f.use:SetText("")
		local any = next(wanted) ~= nil
		f.hint:SetText(any and "Your smart macros and the item each one uses now. On your bars the icon and tooltip show that item, updated at each reload." or "Tick a row below to make that macro")
	end
end

local function Scene(focus)
	return {
		Build = function(f) BuildStrip(f) end,
		Update = function(f)
			local state = SM.State()
			PaintStrip(f, focus, state)
			SM.PaintRows(state)
		end,
	}
end

-- Test mode's scene (menu v3, plan 2026-10-19 Task 9; UI/Panel.lua holds the strip on scenes.test while the test
-- runs): every smart macro's tile, on or off, with the item SM.Pick would use now from your bags for your level, First
-- Aid skill and the Choosing settings - its icon (the kind's own, SM.IconFor, when nothing is carried) and its name
-- under it, or "None in your bags" ("No mana" for Mana and Drink without a mana bar). Read only: no macro is made or
-- changed, no button armed.
local TEST_COLUMN = 128
SM.testStrips = {}
SM.testing = false

local function BuildTestStrip(f)
	SM.testStrips[#SM.testStrips + 1] = f
	f.tiles = {}
	local width = ns.Panel and ns.Panel.CONTENT or 678
	local first = (width - #SCENE_KINDS * TEST_COLUMN) / 2 + TEST_COLUMN / 2
	for index, kind in ipairs(SCENE_KINDS) do
		local b = CreateFrame("Frame", nil, f)
		b:SetSize(36, 36)
		b:SetPoint("TOP", f, "TOPLEFT", first + (index - 1) * TEST_COLUMN, -10)
		b.edge = Style.Solid(b, "BACKGROUND", "line")
		b.edge:SetAllPoints()
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetPoint("TOPLEFT", 1, -1)
		b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
		b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		b.count:SetPoint("BOTTOMRIGHT", -2, 2)
		b.caption = Style.Text(f, 11, "text")
		b.caption:SetPoint("TOP", b, "BOTTOM", 0, -4)
		b.caption:SetWidth(TEST_COLUMN - 8)
		b.caption:SetJustifyH("CENTER")
		b.caption:SetWordWrap(true)
		b.caption:SetMaxLines(2)
		b.kind = kind
		b:EnableMouse(true)
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
			GameTooltip:SetText(LABEL[self.kind] .. " macro", 1, 1, 1)
			GameTooltip:AddLine(self.id and "Would use this now" or "Nothing it could use is in your bags", 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
		f.tiles[index] = b
	end
end

-- An item whose name is not loaded yet shows its kind for a moment: ItemName asks for it (ContinueOnItemLoad), and
-- its arrival calls Notify(true) -> Panel.RefreshPage -> the scene's Update again, so the caption fills in. No event of
-- its own is listened to.
local function PaintTestStrip(f)
	local bags = SM.Bags()
	local opts = { order = db and db.order or "best", buffFood = db and db.buffFood or "keep", noMana = not SM.HasMana() }
	local level, skill = Level(), SM.FirstAid()
	for _, b in ipairs(f.tiles) do
		local kind = b.kind
		local id = SM.Pick(kind, bags, level, skill, opts)
		b.id = id
		b.icon:SetTexture(id and ItemIcon(id) or SM.IconFor(kind, nil))
		b.icon:SetDesaturated(id == nil)
		b.count:SetText(id and tostring(bags[id] or 0) or "")
		local none = opts.noMana and (kind == "mana" or kind == "drink") and "No mana" or "None in your bags"
		b.caption:SetText(id and (ItemName(id) or LABEL[kind]) or none)
		b.caption:SetTextColor(Style.Color(id and "text" or "muted"))
	end
end

-- The test scene's captions on screen now (the harness reads them; empty when the scene is not shown).
function SM.Captions()
	local out = {}
	for _, f in ipairs(SM.testStrips) do
		if f:IsVisible() then
			for _, b in ipairs(f.tiles) do out[#out + 1] = b.caption end
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- The module
--------------------------------------------------------------------------------

-- Every row off and no Macro check: a fresh install (Off), and what the rows became where the module switch was off
-- (0.89.4).
local GATED = { potion = false, mana = false, food = false, drink = false, bandage = false, macroCheck = false }
local NEUTRAL = { potion = false, mana = false, food = false, drink = false, bandage = false, macroCheck = false }

ns.RegisterModule(MODULE_ID, {
	group = "Action bars",
	title = "Macros",
	-- Spookie's setup: on; the neutral one makes no macro at all.
	neutral = NEUTRAL,
	defaults = {
		potion = true, mana = true, food = true, drink = true, bandage = true,
		order = "best", -- "best": the most restored first; "weakest": low potions and food are used up first
		buffFood = "keep", -- "keep": food with a Well Fed buff is never picked; "use": it may be
		macroCheck = true, -- the Macro check panel beside Blizzard's macro window (Modules/Bars/MacroCheck.lua)
		macroCheckOpen = false, -- record: Macro check unfolded by its tab (folded by default)
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.4 (plan 2026-10-12 Task 22): the module's switch retires; each macro row and Macro check is its own switch. A
-- row that did nothing while the switch was off goes off - written straight into the settings, without the row's
-- "Delete the macro?" question: nothing visible changes (those macros were not kept up to date while it was off).
-- A fresh install (Off) had every row off already.
ns.Migrations.Split({ id = "macrosRowsSplit", ver = "0.89.4", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = false },
	gated = GATED, new = { keptMacros = { on = true, off = false } }, oldDefaults = {
		spookie = { potion = true, mana = true, food = true, drink = true, bandage = true, macroCheck = true },
		neutral = GATED, qol = GATED,
	} })

-- The Create band's title: "Make your Drink macro", "Make your Potion and Drink macros", "Make your Potion, Food and
-- Drink macros".
function SM.CreateTitle(names)
	local n = #names
	local list = n == 1 and names[1] or (table.concat(names, ", ", 1, n - 1) .. " and " .. names[n])
	return ("Make your %s macro%s"):format(list, n == 1 and "" or "s")
end

local function RowNote(kind)
	return function(settings)
		if not settings then return nil end
		if not settings[kind] then
			return SM.Scan()[kind] and "Macro kept" or nil
		end
		if full[kind] then return "Macros full" end
		if missing[kind] then return nil end -- the row's own Create button stands there (DecorateRow)
		if outdated[kind] then return "Needs Update" end
		if changing[kind] and InCombat() then return "after combat" end
		return nil
	end
end

local function RowOption(kind)
	local option = {
		key = kind, label = LABEL[kind], type = "check", with = {}, preview = kind,
		tip = TIP[kind] .. " " .. ICON_TIP .. "\n\n" .. USE_TIP .. "\n\n" .. OFF_TIP,
		set = function(value) SM.SetRow(kind, value) end,
		note = RowNote(kind), noteColor = function() return (full[kind] or outdated[kind]) and "attention" or "muted" end,
		decorate = DecorateRow(kind),
	}
	if kind == "mana" or kind == "drink" then
		option.enabledIf = function() return SM.HasMana() end
		option.hint = "No mana"
	end
	-- The retired "Food and drink" choice (0.78.0's news links to it): its link now lands on the Drink row.
	if kind == "drink" then option.formerKeys = { "foodDrink" } end
	return option
end

ns.modules[MODULE_ID].page = {
	search = "macro macros potion mana food drink bandage smart consumable first aid eat drink keybind action bar check lint",
	footer = "To use a macro: type /macro, open the character tab, drag it onto an action bar  \194\183  SpookieUI keeps the items up to date",
	preview = {
		-- The default scene (UI/Panel.lua reads Build / Update here): every macro, no row in focus.
		Build = Scene(nil).Build,
		Update = Scene(nil).Update,
		scenes = {
			potion = Scene("potion"),
			mana = Scene("mana"),
			food = Scene("food"),
			drink = Scene("drink"),
			bandage = Scene("bandage"),
			-- Test mode (the macros test below): every tile captioned with what it would use now
			test = {
				Build = function(f) BuildTestStrip(f) end,
				Update = function(f)
					PaintTestStrip(f)
					SM.PaintRows()
				end,
			},
		},
		default = "default",
	},
	notice = function(settings)
		if not settings then return nil end
		if next(outdated) then
			local names = {}
			for _, kind in ipairs(KINDS) do if outdated[kind] then names[#names + 1] = LABEL[kind] end end
			return { title = "Old text in your smart macros: " .. table.concat(names, ", ") .. ".",
				detail = "Update writes the current text into them; the interface reloads right after.",
				action = { label = "Update", onClick = function() SM.UpdateAndReload() end } }
		end
		if next(missing) then
			local names = {}
			for _, kind in ipairs(KINDS) do if missing[kind] then names[#names + 1] = LABEL[kind] end end
			-- Says exactly what the click does (report 2026-10-11: the old band pointed elsewhere and its button was grey).
			return { title = SM.CreateTitle(names), detail = (#names == 1 and "It goes" or "They go") .. " into this character's macros. The interface reloads once.",
				color = "info", action = { label = "Create", primary = true, onClick = function() SM.CreateAndReload() end } }
		end
		if not next(full) then return nil end
		local _, max, count = Limits()
		local names = {}
		for _, kind in ipairs(KINDS) do if full[kind] then names[#names + 1] = LABEL[kind] end end
		return { title = ("Character macros are full: %d of %d."):format(count, max),
			detail = "Delete one in the macro window to add " .. table.concat(names, ", ") .. "." }
	end,
	sections = {
		{ title = "Smart macros", meta = function()
			local _, max, count = Limits()
			return ("%d of %d character macros"):format(count, max)
		end, metaColor = "muted", options = {
			RowOption("potion"), RowOption("mana"), RowOption("food"), RowOption("drink"), RowOption("bandage"),
		} },
		{ title = "Choosing", options = {
			{ key = "order", label = "Order", type = "choice", enabledIf = AnyRow, hint = "no macro is on",
				choices = { { value = "best", label = "Best first" }, { value = "weakest", label = "Weakest first" } },
				tip = "Best first: each macro uses the strongest item you carry. Weakest first: it uses up your weaker potions, food and drinks before the better ones." },
			{ key = "buffFood", label = "Buff food", type = "choice", enabledIf = function(settings) return settings.food and true or false end, hint = "the Food macro is off",
				choices = { { value = "keep", label = "Keep" }, { value = "use", label = "Use" } },
				tip = "Keep: the Food macro never eats food that gives a Well Fed buff, so you still have it when the buff matters. Use: it may eat it like any other food." },
		} },
		{ title = "Macro window", side = true, options = {
			{ key = "macroCheck", label = "Macro check", type = "check",
				tip = "An arrow in the macro window's title bar opens a panel that reads each line of your macro, marks mistakes and gives a fixed copy to paste. It never changes your macro." },
		} },
	},
}

-- Test mode on Action bars > Macros (menu v3, plan 2026-10-19 Task 9): the page's strip on its test scene (Panel holds
-- it there while this runs), each tile captioned with the item it would use now. Nothing else runs: the flag is the
-- contract's, the scene is the stand-in.
ns.modules[MODULE_ID].test = {
	Start = function() SM.testing = true end,
	Stop = function() SM.testing = false end,
	Shown = function() return (SM.testing and #SM.Captions() > 0) and true or false end,
}

-- /spookie macros: what the smart macros see and did (read only).
function SM.Report()
	local found, count, max = SM.Scan()
	ns.Print(("macros: %d of %d character macros; ready %s; in combat %s; macro window %s; writes: %d new, %d rewritten, %d deleted"):format(count, max,
		tostring(SM.Ready()), tostring(InCombat()), tostring(MacroWindowOpen()), SM.writes.create, SM.writes.edit, SM.writes.delete))
	local bags = SM.Bags()
	for _, kind in ipairs(KINDS) do
		local b = buttons[kind]
		-- The icon line: the item the macro's #showtooltip names now, and the one the next reload writes (SM.Logout). Right
		-- once the interface has reloaded the two should match: the in-game check that EditMacro at PLAYER_LOGOUT is saved.
		local shows = ""
		if found[kind] then
			local body = GetMacroBody(found[kind])
			local now, want = SM.ShowItem(body), SM.WantedShow(kind, bags)
			local icon = C_Macro and C_Macro.GetSelectedMacroIcon and Plain(Call(C_Macro.GetSelectedMacroIcon, found[kind]), "number")
			shows = (", shows %s, icon %s%s"):format(now and ("item:" .. now) or "no item", tostring(icon),
				now ~= want and (" (%s at the next reload)"):format(want and ("item:" .. want) or "no item") or "")
		end
		ns.Print(("  %s: row %s, macro %s%s%s, button: %s%s%s"):format(LABEL[kind], tostring(db and db[kind]), found[kind] and ("#" .. found[kind]) or "none",
			outdated[kind] and " (older text)" or "", shows, ("%s %s%s"):format(tostring(b and b:GetAttribute("type")), tostring(b and b:GetAttribute("item")),
				(b and b:GetAttribute("macrotext")) and " (old macrotext still set)" or ""),
			full[kind] and " (macros full)" or "", changing[kind] and " (after combat)" or ""))
	end
end

-- 0.94.0 (options audit 2026-10-18): kept smart macros have no switch of their own any more; they always go on using
-- their last item.
ns.Migrations.Split({ id = "macrosKeptRetired", ver = "0.94.0", module = MODULE_ID, reset = { "keptMacros" } })
