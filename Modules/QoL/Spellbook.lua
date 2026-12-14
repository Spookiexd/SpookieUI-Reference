-- Quality of life > Classic spellbook: the vanilla book (docs/mockups/classic-spellbook.html) in place of Forever's
-- retail spellbook. 12 spells a page with name and rank, school tabs down the right, the pet book as a bottom tab,
-- "Show all spell ranks", click to cast, shift-click to link, drag to an action bar, right-click a pet spell for its
-- autocast. It opens, pages, switches tabs, casts and closes in combat too.
--
-- Facts (Blizzard's source for client 1.60.1, references/wow-ui-source-forever, and the live dump references/live):
--   * Layout and behaviour are the vanilla SpellBookFrame's (Blizzard_UIPanels_Game/Vanilla/SpellBookFrame.xml/.lua):
--     a 384 x 512 frame, SpellButton1..12 at TOPLEFT 34,-85, 157 apart sideways and 37 + 14 down, numbered down the
--     left column first (ids 1-6, then 7-12), side tabs at TOPRIGHT -32,-65 and 49 apart, bottom tabs at BOTTOMLEFT
--     79,61, page arrows at BOTTOMLEFT 50,105 / 314,105, the ranks box at TOPLEFT 74,-38 (hidden for warriors and
--     rogues, as there and in Camelot's own book, Blizzard_PlayerSpells/Camelot/SpellBook/Blizzard_SpellBookFrame.lua).
--     Forever does not load that frame (its toc limits it to vanilla/tbc/wrath), so it is rebuilt here.
--   * The art: every file the vanilla frame uses is in Forever's build 1.60.1.70205 (downloaded from wago.tools CASC
--     for that build on 2026-10-05; a file a build lacks downloads empty). Set by file ID, because retail-family roots
--     can drop the path names of old files. SetTexture returns false when a file is missing (SimpleTextureBase API
--     docs): then a parchment atlas of Camelot's own book stands in (/spookie spellbook probe says which).
--   * Data: C_SpellBook.GetNumSpellBookSkillLines / GetSpellBookSkillLineInfo (name, iconID, itemIndexOffset,
--     numSpellBookItems, shouldHide), GetSpellBookItemInfo (itemType, spellID, actionID, name, subName - "Rank 3" on a
--     ranked client, may be "" until SPELL_TEXT_UPDATE - iconID, isPassive), IsSpellBookItemLowRank (a lower rank of a
--     known spell: what Blizzard's own "Show all spell ranks" hides), HasPetSpells (count, pet token), Enum
--     SpellBookSpellBank Player 0 / Pet 1, SpellBookItemType Spell 1 / FutureSpell 2 / PetAction 3 / Flyout 4 - all
--     in the live dump. GameTooltip:SetSpellBookItem (TooltipDataHandler.lua), GetSpellBookItemCooldown,
--     IsSpellBookItemUsable (isUsable, insufficientPower), GetSpellBookItemAutoCast (allowed, enabled).
--   * Cooldowns (the sweep, the global cooldown included): Blizzard's own book (Blizzard_SpellBookItem.lua
--     UpdateCooldown) hands GetSpellBookItemCooldown's times to Cooldown:SetCooldown. Its code is untainted; ours is
--     not, and SetCooldown takes secret times "AllowedWhenUntainted" only, while those times are
--     "SecretWhenCooldownsRestricted" (API docs FrameAPICooldown / SpellBook). So the engine's duration object does it:
--     GetSpellBookItemCooldownDuration (global cooldown included unless ignoreGCD) into
--     Cooldown:SetCooldownFromDurationObject, gated on the info's isActive / isEnabled, which are NeverSecret
--     (SpellSharedDocumentation) - the way EllesmereUI's action bars do it with the C_Spell / C_ActionBar duration
--     getters. Plain times without a duration getter go to SetCooldown; secret times without one are left alone.
--   * Pressed and active: the casting buttons carry the vanilla pushed art (UI-Quickslot-Depress); a spell being cast
--     or queued (C_Spell.IsCurrentSpell), an auto-repeat spell while it repeats (START/STOP_AUTOREPEAT_SPELL) and an
--     active pet action (GetPetActionInfo isActive, as the pet bar) get the vanilla checked glow on the book's icon.
--
-- How it works in combat without taint (rulebook 5.2, 6, "Secure action buttons", "Classic spellbook"; the technique
-- ClassicUI Forever ships, rebuilt here from Blizzard's own SecureTemplates.lua / SecureStateDriver.lua - no code of
-- theirs, docs/research/forever-addons-techniques.md sections 1, 2 and 9):
--   * Two layers. The book (art, names, ranks, cooldowns, tooltips) is an ordinary frame. Over it, anchored to
--     UIParent (never to the book: that would protect the book), sits the casting layer
--     SpookieUIClassicSpellbookCasting, a SecureActionButton whose visibility is RegisterUnitWatch on its own "unit"
--     attribute: "player" shows it, "none" hides it (the driver manager polls every 0.2 s and calls Show/Hide itself,
--     in combat too). The book follows the layer (OnShow/OnHide hooks on the layer), never the other way round in
--     combat.
--   * Every control that changes what can be clicked is a secure "attribute" click (SECURE_ACTIONS.attribute): it
--     writes one "unit" attribute on one of our frames. Measured on the live client 2026-10-05 (/probe securetest):
--     such a click shows a unit-watch layer in combat within ~0.15 s. No snippets, no click forwarding, no macros.
--       - Open/close: the keys of Blizzard's spellbook and pet book bindings (P and, on Forever, Shift-I) are
--         override bindings to CLICK the layer itself (set out of combat). Shift-P is never taken: it is Appearances
--         on Forever. The pet book is also its bottom tab. The layer's
--         click writes "player"; while it is "player" (a friendly unit) the template remaps the click to the
--         "close" suffix (helpbutton), which writes "none": one button toggles. The spellbook micro button gets two
--         pads over it (secure buttons on UIParent, placed by measure out of combat, nothing set on Blizzard's
--         button): an opener ("player") and, as a child of the layer and above it, a closer ("none"). The X is a
--         closer pad. Esc closes the book out of combat only; in combat an Esc-hidden book comes straight back while
--         the layer is up (live buttons must not stay unseen) and a note says to close with the X or the key.
--       - Tabs: one container per tab (every skill line, the pet book; up to 6), each with "useparent-unit" and its
--         own "unitsuffix" ("layer", "ayer", ... ""), under a holder whose "unit" is "p", "pl", ... "player". A tab
--         pad writes the holder's unit, and exactly one container then completes "player" (SecureButton_GetUnit):
--         one write shows one tab and hides the others. More tabs than containers: the last spell container holds
--         the chosen extra tab, refilled out of combat (those tabs switch after combat).
--       - Pages: every page of every tab has its own 12 casting buttons, armed out of combat (type "spell" with that
--         rank's spell ID, so the exact rank). A tab's pages are stacked layers under unit watch, page n = layers
--         1..n shown, each above the one before: "next" writes "player" on layer n+1, "previous" writes "none" on
--         layer n. Only the top layer's buttons and arrows take the mouse; an empty slot is a do-nothing button so a
--         lower page never shows through. Repeated clicks inside the 0.2 s poll write the same value again.
--   * The book draws what is shown: whenever a container or page layer shows or hides, the book reads which ones are
--     shown and draws that tab and page from the lists the buttons were armed with. Out of combat the book's state
--     drives the attributes (and shows/hides at once, without waiting for the poll).
--   * Attributes, bindings and frames are made and changed out of combat only. Spells learned or a pet summoned in
--     combat are read and armed when combat ends ("New spells show after combat"); "Show all spell ranks" is greyed
--     in combat. /spookie spellbook and the options' Open button are not secure clicks: in combat (layer closed) they
--     open the book to read only, and casting from it starts when combat ends.
--   * Casting buttons: right-click a pet spell runs the client's /petautocasttoggle; passives and unlearned spells do
--     nothing. A left click on the pet book: Blizzard's book calls C_SpellBook.CastSpellBookItem(slot, Pet) for Spell
--     and PetAction items alike (Blizzard_SpellBookItem.lua OnIconClick), which is protected; type "spell" would be
--     CastSpellByID, which is not known to cast pet spells (the pet book's spells came as clicks that did nothing). So a
--     pet spell is a secure macro "/cast <name>" and a pet command or stance its slash command (/petattack,
--     /petfollow, /petstay, /petmoveto, /petaggressive, /petdefensive, /petpassive, /petassist, /petdismiss - all in
--     the live dump), independent of where it sits on the pet bar; shift-click does nothing secure and links (PostClick). Registered for "AnyUp","AnyDown" with
--     useOnKeyDown false: they act on the release, so pressing to drag casts nothing.
--   * Dragging: C_SpellBook.PickupSpellBookItem on drag start, out of combat only (action bars are locked in combat).
--   * Replacing Blizzard's book is off by default; the book itself opens any time with /spookie spellbook, the Open
--     button or the Key Bindings > AddOns entries. Everything else that opens Blizzard's book still opens Blizzard's.

local _, ns = ...

local MODULE_ID = "spellbook"
local Guard = ns.Guard("classic spellbook")
local issecretvalue = issecretvalue or function() return false end
local db

BINDING_NAME_SPOOKIEUI_CLASSICSPELLBOOK = "Toggle classic spellbook"
BINDING_NAME_SPOOKIEUI_CLASSICPETBOOK = "Toggle classic pet book"

local PER_PAGE = 12
local NOOP = ATTRIBUTE_NOOP or "" -- SecureTemplates.lua: an attribute set to this does nothing
local BANK = Enum.SpellBookSpellBank or {}
local BANK_PLAYER, BANK_PET = BANK.Player or 0, BANK.Pet or 1
local TYPES = Enum.SpellBookItemType or {}
local TYPE_SPELL, TYPE_FUTURE = TYPES.Spell or 1, TYPES.FutureSpell or 2
local TYPE_NONE = TYPES.None or 0
local TYPE_PET_ACTION = TYPES.PetAction or 3
local NEVER_BIND = { ["SHIFT-P"] = true } -- Appearances on Forever: never taken over, whatever binding it carries
local LAYER_NAME = "SpookieUIClassicSpellbookCasting"

-- File IDs of the vanilla art, all checked in build 1.60.1.70205 (see the header).
local ART = {
	topLeft = 136839, topRight = 136840, botLeft = 136836, botRight = 136837, portrait = 136830,
	skillTab = 136831, slotBackground = 136832, tabUnselected = 136833, tabSelected = 136834, tabHighlight = 136838,
	prevUp = 130869, prevDown = 130868, prevDisabled = 130867, nextUp = 130866, nextDown = 130865, nextDisabled = 130864,
	quickslot = 130841, quickslotDown = 130839, squareHighlight = 130718, checkHighlight = 130724, passiveHighlight = 130833,
	closeUp = 130832, closeDown = 130830, closeHighlight = 130831,
	checkUp = 130755, checkCheck = 130751, checkDown = 130752, checkHighlightBox = 130753,
}
local FALLBACK_PAGE_ATLAS = "spellbook-Page-Left-C60" -- Camelot's own spellbook parchment (Camelot/SpellBook templates)

local INK = { 0.25, 0.12, 0 } -- the vanilla page text's colour
local SUB_INK = { 0.35, 0.2, 0 }

-- Set further down; used by code above them.
local Render, ReadLayer, QueueRead, Close, SelectLine, Build

local Call, Plain = ns.Call, ns.Plain

local function InCombat()
	return InCombatLockdown() and true or false
end

local function Book()
	return C_SpellBook or {}
end

local function PlayerClass()
	local _, class = UnitClass("player")
	return Plain(class, "string")
end

local function Sound(name)
	local kit = type(SOUNDKIT) == "table" and SOUNDKIT[name]
	if type(kit) == "number" then PlaySound(kit) end
end

--------------------------------------------------------------------------------
-- Reading the spell book
--------------------------------------------------------------------------------

-- The visible skill lines (General, the class's schools): { { index, name, icon, offset, count } }.
local function SkillLines()
	local lines = {}
	local count = Plain(Call(Book().GetNumSpellBookSkillLines), "number") or 0
	for index = 1, math.min(count, 16) do
		local info = Call(Book().GetSpellBookSkillLineInfo, index)
		if type(info) == "table" and info.shouldHide ~= true and info.isGuild ~= true then
			local offset, items = Plain(info.itemIndexOffset, "number"), Plain(info.numSpellBookItems, "number")
			if offset and items then
				lines[#lines + 1] = { index = index, name = Plain(info.name, "string") or "", icon = info.iconID, offset = offset, count = items }
			end
		end
	end
	return lines
end

-- The pet's spell count and title ("Pet", "Demon"), or 0.
local function PetBook()
	local count, token = Call(Book().HasPetSpells)
	count = Plain(count, "number") or 0
	token = Plain(token, "string")
	local title = (token and Plain(_G["PET_TYPE_" .. token], "string")) or PET or "Pet"
	return count, title
end

local function ReadItem(slot, bank)
	local info = Call(Book().GetSpellBookItemInfo, slot, bank)
	if type(info) ~= "table" then return nil end
	local itemType = Plain(info.itemType, "number")
	local name = Plain(info.name, "string")
	if not itemType or itemType == TYPE_NONE or not name or name == "" then return nil end
	local item = {
		slot = slot, bank = bank, itemType = itemType, name = name,
		sub = Plain(info.subName, "string") or "",
		icon = Plain(info.iconID, "number") or Plain(info.iconID, "string"),
		spellID = Plain(info.spellID, "number"), actionID = Plain(info.actionID, "number"),
		passive = info.isPassive == true, future = itemType == TYPE_FUTURE,
	}
	if item.sub == "" and item.spellID and C_Spell and C_Spell.GetSpellSubtext then
		item.sub = Plain(Call(C_Spell.GetSpellSubtext, item.spellID), "string") or ""
	end
	item.lowRank = Call(Book().IsSpellBookItemLowRank, slot, bank) == true
	if item.future then item.level = Plain(Call(Book().GetSpellBookItemLevelLearned, slot, bank), "number") end
	if bank == BANK_PET then item.autoAllowed = Call(Book().GetSpellBookItemAutoCast, slot, bank) == true end
	return item
end

-- Warriors and rogues get no ranks box (vanilla SpellBookFrame:UpdatePages, Camelot's settings menu) and see the
-- highest rank only, as there.
local function RanksBoxShown(bookType)
	local class = PlayerClass()
	return bookType == "spell" and class ~= "WARRIOR" and class ~= "ROGUE"
end

local function ShowingAllRanks(bookType)
	return RanksBoxShown(bookType) and db ~= nil and db.showAllRanks == true
end

-- What a view shows, in the book's order. Highest rank only unless all ranks are shown: a lower rank of a known
-- spell goes, and so does an unlearned rank of a spell already known (an unlearned new spell stays, greyed).
local function BuildList(bookType, line)
	local list, raw = {}, {}
	if bookType == "pet" then
		local count = PetBook()
		for slot = 1, math.min(count, 200) do raw[#raw + 1] = ReadItem(slot, BANK_PET) end
	elseif line then
		for slot = line.offset + 1, line.offset + math.min(line.count, 500) do raw[#raw + 1] = ReadItem(slot, BANK_PLAYER) end
	end
	local all = ShowingAllRanks(bookType)
	local known = {}
	for _, item in ipairs(raw) do
		if not item.future then known[item.name] = true end
	end
	for _, item in ipairs(raw) do
		local hide = not all and (item.lowRank or (item.future and known[item.name]))
		if not hide then list[#list + 1] = item end
	end
	return list
end

-- The second line under a spell's name: its rank, "Passive", or the level an unlearned spell comes at. A rank that
-- was not loaded yet when the list was read is asked for again (SPELL_TEXT_UPDATE redraws).
local function SubText(item)
	if item.sub == "" and item.spellID and C_Spell and C_Spell.GetSpellSubtext then
		item.sub = Plain(Call(C_Spell.GetSpellSubtext, item.spellID), "string") or ""
	end
	local sub = item.sub or ""
	if sub == "" and item.passive then sub = SPELL_PASSIVE or "Passive" end
	if item.future and item.level and item.level > 0 then
		sub = sub == "" and ("Level %d"):format(item.level) or ("%s (Level %d)"):format(sub, item.level)
	end
	return sub
end

-- What a click on the spell book does: cast (a learned, active spell), nothing otherwise.
local function Castable(item)
	return item ~= nil and not item.future and not item.passive and (item.itemType == TYPE_SPELL) and (item.spellID or item.actionID) ~= nil
end

-- Pet commands and stances by the name the pet book gives them (its localized name or the token the pet bar uses) ->
-- the client's slash command for it (SLASH_PET_* in the live dump).
local PET_COMMANDS = {
	{ { "PET_ACTION_ATTACK" }, "SLASH_PET_ATTACK1", "/petattack" },
	{ { "PET_ACTION_FOLLOW" }, "SLASH_PET_FOLLOW1", "/petfollow" },
	{ { "PET_ACTION_WAIT" }, "SLASH_PET_STAY1", "/petstay" },
	{ { "PET_ACTION_MOVE_TO" }, "SLASH_PET_MOVE_TO1", "/petmoveto" },
	{ { "PET_ACTION_DISMISS" }, "SLASH_PET_DISMISS1", "/petdismiss" },
	{ { "PET_MODE_AGGRESSIVE", "PET_AGGRESSIVE" }, "SLASH_PET_AGGRESSIVE1", "/petaggressive" },
	{ { "PET_MODE_DEFENSIVE", "PET_DEFENSIVE", "PET_MODE_DEFENSIVEASSIST", "PET_DEFENSIVEASSIST" }, "SLASH_PET_DEFENSIVE1", "/petdefensive" },
	{ { "PET_MODE_PASSIVE", "PET_PASSIVE" }, "SLASH_PET_PASSIVE1", "/petpassive" },
	{ { "PET_MODE_ASSIST", "PET_ASSIST" }, "SLASH_PET_ASSIST1", "/petassist" },
}

-- The PET_COMMANDS entry for a pet book name (localized or token), or nil.
local petCommandByName
local function PetCommandEntry(name)
	if not petCommandByName then
		petCommandByName = {}
		for _, entry in ipairs(PET_COMMANDS) do
			for _, token in ipairs(entry[1]) do
				petCommandByName[token] = entry
				local text = Plain(_G[token], "string")
				if text and text ~= "" and not petCommandByName[text] then petCommandByName[text] = entry end
			end
		end
	end
	return petCommandByName[name]
end

-- The client's slash command of a PET_COMMANDS entry (localized when the client has it).
local function PetCommandSlash(entry)
	return Plain(_G[entry[2]], "string") or entry[3]
end

local function PetCommand(name)
	local entry = PetCommandEntry(name)
	return entry and PetCommandSlash(entry) or nil
end

-- A left click on the pet book (secure macro text), or nil for nothing: a pet command or stance runs its slash
-- command, a pet spell "/cast <name>" (see the header for why not type "spell").
local function PetClickMacro(item)
	if not item or item.future or item.passive then return nil end
	if item.itemType ~= TYPE_SPELL and item.itemType ~= TYPE_PET_ACTION then return nil end
	local command = PetCommand(item.name)
	if command then return command end
	if item.spellID and item.spellID > 0 then
		return (Plain(_G.SLASH_CAST1, "string") or "/cast") .. " " .. item.name
	end
	return nil
end

local function Draggable(item)
	return item ~= nil and not item.future
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local S = {
	book = "spell",      -- "spell" or "pet"
	lineIndex = nil,     -- the skill line shown (its C_SpellBook index)
	lastLine = nil,      -- the spell line the pet book's "Spellbook" tab goes back to
	pages = {},          -- "spell:<index>" / "pet" -> page
	list = {},           -- the view's items
	shown = {},          -- [1..12] the items on the page
	dirty = true,        -- the list needs reading again (book open without the casting layer)
	artOk = nil,
	noteKind = nil,
	forcedNote = nil,    -- a note that stays until combat ends or the book closes
	autoRepeat = false,  -- an auto-repeat spell (Auto Shot, Shoot) is repeating (START/STOP_AUTOREPEAT_SPELL)
	-- The last fight, for /spookie spellbook probe: clicks on the book's controls (keys, tabs, arrows, X, micro
	-- button), clicks on spells, the layer shown / hidden by the unit watch, the book redrawn from the layer.
	combat = { clicks = 0, casts = 0, shown = 0, hidden = 0, reads = 0 },
}

local frame -- the book (insecure)
local display, sideTabs, bottomTabs = {}, {}, {}
local ui = {}        -- the book's own pieces: title, page text, note, arrows, ranks box, close button

local function ViewKey()
	return S.book == "pet" and "pet" or ("spell:" .. tostring(S.lineIndex))
end

local function CurrentLine(lines)
	for _, line in ipairs(lines) do
		if line.index == S.lineIndex then return line end
	end
	return nil
end

local function Page()
	return S.pages[ViewKey()] or 1
end

local function MaxPages()
	return math.max(1, math.ceil(#S.list / PER_PAGE))
end

local function IsShown()
	return frame ~= nil and frame:IsShown()
end

--------------------------------------------------------------------------------
-- Tooltips, links, dragging (shared by the book's own buttons and the casting buttons over them)
--------------------------------------------------------------------------------

local function ShowTooltip(owner, item)
	if not item then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local shown = GameTooltip.SetSpellBookItem and pcall(GameTooltip.SetSpellBookItem, GameTooltip, item.slot, item.bank)
	if not shown and item.spellID then pcall(GameTooltip.SetSpellByID, GameTooltip, item.spellID) end
	GameTooltip:Show()
end

local function HideTooltip(owner)
	if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

local function TextTooltip(owner, text, extra)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(text)
	if extra then GameTooltip:AddLine(extra, 1, 0.82, 0, true) end
	GameTooltip:Show()
end

local function InsertLink(text)
	if type(text) ~= "string" or text == "" then return false end
	if ChatFrameUtil and ChatFrameUtil.InsertLink then
		ChatFrameUtil.InsertLink(text)
		return true
	end
	if ChatEdit_InsertLink then
		ChatEdit_InsertLink(text)
		return true
	end
	return false
end

-- Shift-click: the spell's link into the chat box (its name and rank into an open macro, as Blizzard's book does).
local function LinkItem(item)
	if not item then return end
	local macroText = rawget(_G, "MacroFrameText")
	if type(macroText) == "table" and macroText.HasFocus and macroText:HasFocus() then
		if not item.passive then InsertLink(item.sub ~= "" and (item.name .. "(" .. item.sub .. ")") or item.name) end
		return
	end
	local link = Plain(Call(Book().GetSpellBookItemTradeSkillLink, item.slot, item.bank), "string")
		or Plain(Call(Book().GetSpellBookItemLink, item.slot, item.bank), "string")
	InsertLink(link)
end

local function Pickup(item)
	if InCombat() or not Draggable(item) then return end
	-- taint: cursor - the player's own drag (rulebook "Action slots"; leaves the bars' showAllButtons tainted)
	Call(Book().PickupSpellBookItem, item.slot, item.bank)
end

local function SlotOffset(k)
	local column = k <= 6 and 0 or 1
	local row = (k - 1) % 6
	return 34 + column * 157, -(85 + row * 51)
end

--------------------------------------------------------------------------------
-- Events while the book shows (cooldowns, usability; spell changes while it has no casting layer)
--------------------------------------------------------------------------------

local bookEvents = CreateFrame("Frame")

-- Cooldowns: SPELL_UPDATE_COOLDOWN (the global cooldown too), ACTIONBAR_UPDATE_COOLDOWN, PET_BAR_UPDATE_COOLDOWN.
-- Active spells: CURRENT_SPELL_CAST_CHANGED, ACTIONBAR_UPDATE_STATE (what the action bars redraw their checked state
-- on), UPDATE_SHAPESHIFT_FORM, PET_BAR_UPDATE (pet stances; autocast).
local BOOK_EVENTS = { "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "SPELL_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_COOLDOWN",
	"PET_BAR_UPDATE_COOLDOWN", "SPELL_UPDATE_USABLE", "PET_BAR_UPDATE", "UNIT_PET", "SPELL_TEXT_UPDATE",
	"CURRENT_SPELL_CAST_CHANGED", "ACTIONBAR_UPDATE_STATE", "UPDATE_SHAPESHIFT_FORM",
	"PET_UI_UPDATE", "PET_BAR_UPDATE_USABLE", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }

local function RegisterValid(target, events)
	for _, event in ipairs(events) do
		if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then target:RegisterEvent(event) end
	end
end

local LayerListen -- below, with the casting layer's events

local function WatchBook(on)
	bookEvents:UnregisterAllEvents()
	if on then RegisterValid(bookEvents, BOOK_EVENTS) end
	LayerListen()
end

--------------------------------------------------------------------------------
-- The casting layer (secure; made and armed out of combat, switched in combat by unit watch)
--------------------------------------------------------------------------------

-- The section is a block (0.99.87): its own locals stop counting against Lua's 200 per file when it ends. These are
-- the names the rest of the file uses, set inside.
-- layer: SpookieUIClassicSpellbookCasting itself. armed: what the buttons were armed with, { views, order, lines,
-- hasPet, petTitle, dataSig, signature }. ApplyView is set inside, below its first callers.
local SIDE_TABS, PAD_LEVEL, layer, holder, closePad, containers, armed, layerDirty, layerEvents, LayerUp, Live
local Visible, PlaceCasting, SyncShown, ApplyView, Arm, Refit, armAfterCombat, QueueArm
do
	-- One holder write picks one tab: container i takes the holder's "unit" plus its own "unitsuffix", and only one
	-- suffix completes "player".
	local SELECTORS = { { "p", "layer" }, { "pl", "ayer" }, { "pla", "yer" }, { "play", "er" }, { "playe", "r" }, { "player" } }
	local MAX_VIEWS = #SELECTORS
	local MAX_PAGES = 40 -- 480 spells in one tab
	SIDE_TABS = 8
	PAD_LEVEL = 3 + MAX_PAGES * 3 + 2 -- tab and close pads sit above every page layer

	containers = {} -- [i] = { index, selector, suffix, frame, layers = { [page] = frame }, sidePads, bookPad, petPad, view }
	layerDirty = false -- spells changed after arming, in combat (armed again when it ends)
	layerEvents = CreateFrame("Frame")
	-- The end of combat, the auto-repeat events and (once the casting layer exists) the spell changes that arm it again
	-- (the OnEvent below): only while the book replaces Blizzard's or shows (plan 2026-10-12 Task 28: nothing while off).
	-- Off and closed, the layer (made once, it stays until /reload) waits: Open arms it again first (Arm compares).
	local layerListening = false
	LayerListen = function()
		local want = (db ~= nil and db.enabled == true) or IsShown()
		layerEvents:UnregisterAllEvents()
		if not want then layerListening = false return end
		-- Whether an auto-repeat repeats is told only by its events: not heard meanwhile, it starts from not repeating.
		if not layerListening then S.autoRepeat = false end
		layerListening = true
		for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "START_AUTOREPEAT_SPELL", "STOP_AUTOREPEAT_SPELL" }) do
			if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then layerEvents:RegisterEvent(event) end
		end
		if layer then
			-- M8: no PET_BAR_UPDATE (frequent in combat; the pet book's contents follow UNIT_PET and SPELLS_CHANGED, its glow
			-- is the open book's own event), and UNIT_PET for the player's pet only.
			RegisterValid(layerEvents, { "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE" })
			layerEvents:RegisterUnitEvent("UNIT_PET", "player")
		end
	end

	function LayerUp()
		return layer ~= nil and layer:IsShown()
	end

	-- Live: the casting layer is up, so it decides what the book shows.
	function Live()
		return LayerUp() and armed ~= nil
	end

	function Visible(region)
		while region do
			if not region:IsShown() then return false end
			region = region:GetParent()
		end
		return true
	end

	-- Out of combat: frame levels from the layer up, so a later page lies over the one before and the pads over all.
	local function LevelLayer()
		if not layer or InCombat() then return end
		local base = layer:GetFrameLevel()
		holder:SetFrameLevel(base + 1)
		closePad:SetFrameLevel(base + PAD_LEVEL)
		for _, c in ipairs(containers) do
			c.frame:SetFrameLevel(base + 2)
			for page, pageLayer in ipairs(c.layers) do
				local level = base + 3 + (page - 1) * 3
				pageLayer:SetFrameLevel(level)
				for k = 1, PER_PAGE do pageLayer.buttons[k]:SetFrameLevel(level + 1) end
				pageLayer.prev:SetFrameLevel(level + 2)
				pageLayer.next:SetFrameLevel(level + 2)
			end
			for _, pad in ipairs(c.sidePads) do pad:SetFrameLevel(base + PAD_LEVEL) end
			c.bookPad:SetFrameLevel(base + PAD_LEVEL)
			c.petPad:SetFrameLevel(base + PAD_LEVEL)
		end
	end

	-- Out of combat: the layer over the book (same point on UIParent, never anchored to the book).
	function PlaceCasting()
		if not (layer and frame) or InCombat() then return end
		local point, relativeTo, relativePoint, x, y = frame:GetPoint(1)
		layer:ClearAllPoints()
		layer:SetPoint(point or "TOPLEFT", relativeTo or UIParent, relativePoint or point or "TOPLEFT", x or 0, y or 0)
		layer:SetFrameStrata(frame:GetFrameStrata())
		layer:SetFrameLevel(frame:GetFrameLevel() + 20)
		LevelLayer()
	end

	-- Out of combat: shows and hides every frame of the layer as its attributes say, at once (the poll would agree
	-- within 0.2 s). Only "player" exists among the units our frames use.
	function SyncShown()
		if not layer or InCombat() then return end
		local unit = holder:GetAttribute("unit")
		for _, c in ipairs(containers) do
			c.frame:SetShown(type(unit) == "string" and unit .. (c.suffix or "") == "player")
			for _, pageLayer in ipairs(c.layers) do pageLayer:SetShown(pageLayer:GetAttribute("unit") == "player") end
		end
		layer:SetShown(layer:GetAttribute("unit") == "player")
	end

	-- The casting buttons: tooltip, link and drag use the item the button was armed with.
	local function SecureEnter(button)
		ShowTooltip(button, button.item)
	end

	-- PostClick runs for the press and the release; the link goes in once, on the release.
	local function SecurePostClick(button, _, down)
		if down then return end
		if InCombat() then S.combat.casts = S.combat.casts + 1 end
		if IsModifiedClick("CHATLINK") then LinkItem(button.item) end
	end

	local function SecureDragStart(button)
		Pickup(button.item)
	end

	local function NewSecureButton(parent, k)
		local button = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
		button:SetSize(37, 37)
		local x, y = SlotOffset(k)
		button:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
		button.slotIndex = k
		-- Rulebook "Secure action buttons must register for clicks up AND down": the template acts on one of them;
		-- useOnKeyDown false makes it the release, so a press that starts a drag casts nothing.
		button:RegisterForClicks("AnyUp", "AnyDown")
		button:RegisterForDrag("LeftButton")
		button:SetAttribute("useOnKeyDown", false)
		button:SetAttribute("checkselfcast", true) -- the self-cast modifier casts on yourself, as on an action button
		button:SetHighlightTexture(ART.squareHighlight, "ADD")
		-- The vanilla spell button's pushed art (UI-Quickslot-Depress): the engine shows it while the mouse is held down,
		-- in combat too, with nothing run by our code.
		button:SetPushedTexture(ART.quickslotDown)
		button:SetScript("OnEnter", Guard(SecureEnter))
		button:SetScript("OnLeave", Guard(HideTooltip))
		button:SetScript("OnDragStart", Guard(SecureDragStart))
		button:SetScript("PostClick", Guard(SecurePostClick))
		return button
	end

	-- One casting button's attributes for the item on its slot (out of combat). "*type1" is any modifier
	-- (SecureTemplates.lua: "type1" alone would be the unmodified click only), so the self-cast modifier still casts; the
	-- more specific "shift-type1" wins over it and makes shift-click link instead. A bare "spell" is "*spell*". An empty
	-- slot stays shown and does nothing: it covers the page below it.
	local function AssignButton(button, item)
		button.item = item
		button:SetAttribute("shift-type1", NOOP) -- shift-click links (PostClick)
		button:SetAttribute("shift-type2", NOOP)
		if item and item.bank == BANK_PET then
			-- Left click: the pet spell or command (PetClickMacro). Right-click: its autocast on or off (the client's
			-- /petautocasttoggle), never a cast, as Blizzard's book.
			local macro = PetClickMacro(item)
			button:SetAttribute("*type1", macro and "macro" or NOOP)
			button:SetAttribute("*macrotext1", macro)
			button:SetAttribute("spell", nil)
			button:SetAttribute("*type2", item.autoAllowed and "macro" or NOOP)
			button:SetAttribute("*macrotext2", item.autoAllowed and ("/petautocasttoggle " .. item.name) or nil)
		else
			local cast = Castable(item)
			button:SetAttribute("*type1", cast and "spell" or NOOP)
			button:SetAttribute("spell", cast and (item.spellID or item.actionID) or nil)
			button:SetAttribute("*macrotext1", nil)
			button:SetAttribute("*type2", cast and "spell" or NOOP) -- the vanilla book casts on any button
			button:SetAttribute("*macrotext2", nil)
		end
		local highlight = button:GetHighlightTexture()
		if highlight then highlight:SetAlpha(item and 1 or 0) end
		local pushed = button:GetPushedTexture()
		if pushed then pushed:SetAlpha(item and 1 or 0) end -- an empty slot does not press
		button:Show()
	end

	-- Pads: secure buttons over the book's controls (arrows, tabs, X). No art of their own: the control under them shows
	-- the glow. A live pad's click writes one "unit" attribute; out of combat its PostClick then shows the result at once.
	local function PadEnter(pad)
		if pad.over then pad.over:LockHighlight() end
		if pad.tip then pad.tip(pad) end
	end

	local function PadLeave(pad)
		if pad.over then pad.over:UnlockHighlight() end
		HideTooltip(pad)
	end

	local function PadPostClick(pad, _, down)
		if down then return end
		if InCombat() then
			S.combat.clicks = S.combat.clicks + 1
			if pad.live and pad.sound then Sound(pad.sound) end
			return
		end
		if pad.live then
			SyncShown()
			ReadLayer()
			Render()
			if pad.sound then Sound(pad.sound) end
		elseif pad.fallback then
			pad.fallback()
		end
	end

	local function NewPad(parent, width, height, over)
		local pad = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
		pad:SetSize(width, height)
		pad:RegisterForClicks("AnyUp", "AnyDown")
		pad:SetAttribute("useOnKeyDown", false)
		pad:SetAttribute("attribute-name", "unit")
		pad:SetAttribute("type", NOOP)
		pad.over = over
		pad:SetScript("OnEnter", Guard(PadEnter))
		pad:SetScript("OnLeave", Guard(PadLeave))
		pad:SetScript("PostClick", Guard(PadPostClick))
		return pad
	end

	-- A pad's click writes unit = value on target; with no target it does nothing secure (fallback runs out of combat).
	local function ArmPad(pad, target, value, fallback)
		pad:SetAttribute("type", target and "attribute" or NOOP)
		pad:SetAttribute("attribute-frame", target)
		pad:SetAttribute("attribute-value", target and value or nil)
		pad.live, pad.fallback = target ~= nil, fallback
	end

	local function SideTabTip(pad)
		if not pad.line then return end
		TextTooltip(pad, pad.line.name, (not pad.live and InCombat()) and "Opens after combat" or nil)
	end

	local function NewPageLayer(c, page)
		local pageLayer = CreateFrame("Frame", nil, c.frame)
		pageLayer:SetAllPoints(layer)
		pageLayer:SetAttribute("unit", "none")
		pageLayer:Hide()
		pageLayer.page = page
		pageLayer.buttons = {}
		for k = 1, PER_PAGE do pageLayer.buttons[k] = NewSecureButton(pageLayer, k) end
		pageLayer.prev = NewPad(pageLayer, 32, 32, ui.prev)
		pageLayer.prev:SetPoint("CENTER", pageLayer, "BOTTOMLEFT", 50, 105)
		pageLayer.prev.sound = "IG_ABILITY_PAGE_TURN"
		pageLayer.next = NewPad(pageLayer, 32, 32, ui.next)
		pageLayer.next:SetPoint("CENTER", pageLayer, "BOTTOMLEFT", 314, 105)
		pageLayer.next.sound = "IG_ABILITY_PAGE_TURN"
		RegisterUnitWatch(pageLayer)
		pageLayer:HookScript("OnShow", QueueRead)
		pageLayer:HookScript("OnHide", QueueRead)
		c.layers[page] = pageLayer
		return pageLayer
	end

	local function NewContainer(i)
		local c = { index = i, selector = SELECTORS[i][1], suffix = SELECTORS[i][2], layers = {}, sidePads = {} }
		c.frame = CreateFrame("Frame", nil, holder)
		c.frame:SetAllPoints(layer)
		c.frame:SetAttribute("useparent-unit", true)
		if c.suffix then c.frame:SetAttribute("unitsuffix", c.suffix) end
		c.frame:Hide()
		for t = 1, SIDE_TABS do
			local pad = NewPad(c.frame, 32, 32, sideTabs[t])
			pad:SetPoint("TOPLEFT", c.frame, "TOPRIGHT", -32, -65 - (t - 1) * 49)
			pad.tip, pad.sound = SideTabTip, "IG_CHARACTER_INFO_TAB"
			pad:Hide()
			c.sidePads[t] = pad
		end
		c.bookPad = NewPad(c.frame, 128, 64, bottomTabs[1])
		c.bookPad:SetPoint("CENTER", c.frame, "BOTTOMLEFT", 79, 61)
		c.petPad = NewPad(c.frame, 128, 64, bottomTabs[2])
		c.petPad:SetPoint("CENTER", c.frame, "BOTTOMLEFT", 187, 61)
		for _, pad in ipairs({ c.bookPad, c.petPad }) do
			pad:SetHitRectInsets(15, 14, 13, 15)
			pad.sound = "IG_CHARACTER_INFO_TAB"
			pad:Hide()
		end
		RegisterUnitWatch(c.frame)
		c.frame:HookScript("OnShow", QueueRead)
		c.frame:HookScript("OnHide", QueueRead)
		containers[i] = c
		return c
	end

	-- The views the book can show now: every skill line, then the pet book.
	local function PageCount(list)
		return math.max(1, math.min(MAX_PAGES, math.ceil(#list / PER_PAGE)))
	end

	local function CollectViews()
		local lines = SkillLines()
		local petCount, petTitle = PetBook()
		local views, order = {}, {}
		for _, line in ipairs(lines) do
			local key = "spell:" .. tostring(line.index)
			local list = BuildList("spell", line)
			views[key] = { key = key, book = "spell", line = line, list = list, pages = PageCount(list) }
			order[#order + 1] = key
		end
		if petCount > 0 then
			local list = BuildList("pet")
			views.pet = { key = "pet", book = "pet", list = list, pages = PageCount(list) }
			order[#order + 1] = "pet"
		end
		return views, order, lines, petCount > 0, petTitle
	end

	-- What the buttons depend on: the views, their spells in order and what a click on each does.
	-- One reused buffer, every field appended to it (M8: no table and no join per item).
	local sigParts = {}
	local function DataSignature(views, order)
		local parts, n = sigParts, 0
		for _, key in ipairs(order) do
			n = n + 1 parts[n] = key
			for _, item in ipairs(views[key].list) do
				parts[n + 1], parts[n + 2], parts[n + 3], parts[n + 4] = item.slot or "-", item.spellID or item.actionID or "-", item.name or "-", item.future and 1 or 0
				parts[n + 5], parts[n + 6], parts[n + 7] = item.passive and 1 or 0, item.itemType or "-", item.autoAllowed and 1 or 0
				n = n + 7
			end
			n = n + 1 parts[n] = "|"
		end
		for i = #parts, n + 1, -1 do parts[i] = nil end
		return table.concat(parts, ",", 1, n)
	end

	-- Which view each container holds: the spell lines in order, the pet book last. When there are more spell lines
	-- than room, the last spell container holds the line chosen now (or the first extra one).
	local function AssignContainers(order)
		local spellKeys, hasPet = {}, false
		for _, key in ipairs(order) do
			if key == "pet" then hasPet = true else spellKeys[#spellKeys + 1] = key end
		end
		local room = MAX_VIEWS - (hasPet and 1 or 0)
		local assigned = {}
		if #spellKeys > room then
			for i = 1, room - 1 do assigned[#assigned + 1] = spellKeys[i] end
			local spare, current = spellKeys[room], ViewKey()
			for i = room, #spellKeys do
				if spellKeys[i] == current then spare = current end
			end
			assigned[#assigned + 1] = spare
		else
			for _, key in ipairs(spellKeys) do assigned[#assigned + 1] = key end
		end
		if hasPet then assigned[#assigned + 1] = "pet" end
		return assigned
	end

	local function ContainerOf(view)
		return view and view.container and containers[view.container] or nil
	end

	-- The spell line the pet book's "Spellbook" tab returns to: the last one shown, else the first.
	local function BackView()
		if not armed then return nil end
		local view = S.lastLine and armed.views["spell:" .. tostring(S.lastLine)]
		if ContainerOf(view) then return view end
		for _, key in ipairs(armed.order) do
			view = armed.views[key]
			if view.book == "spell" and ContainerOf(view) then return view end
		end
		return nil
	end

	-- Out of combat: every container's tab pads point at the container of their tab.
	local function ArmTabs()
		if not armed or InCombat() then return end
		local petContainer = ContainerOf(armed.views.pet)
		local back = ContainerOf(BackView())
		for _, c in ipairs(containers) do
			local view = c.view and armed.views[c.view]
			local onSpells = view ~= nil and view.book == "spell"
			for t, pad in ipairs(c.sidePads) do
				local line = onSpells and armed.lines[t] or nil
				local target = line and ContainerOf(armed.views["spell:" .. tostring(line.index)])
				local index = line and line.index
				pad.line = line
				ArmPad(pad, target and holder, target and target.selector, index and function() SelectLine(index) end)
				pad:SetShown(line ~= nil)
			end
			ArmPad(c.petPad, onSpells and petContainer and holder or nil, petContainer and petContainer.selector)
			c.petPad:SetShown(onSpells and petContainer ~= nil)
			ArmPad(c.bookPad, view and not onSpells and back and holder or nil, back and back.selector)
			c.bookPad:SetShown(view ~= nil and not onSpells and back ~= nil)
		end
	end

	local function RootShown()
		if not layer:IsShown() then return end -- UIParent came back (Alt+Z): nothing changed
		if InCombat() then S.combat.shown = S.combat.shown + 1 end
		ReadLayer()
		if frame and not frame:IsShown() then
			frame:Show()
			WatchBook(true)
			Sound("IG_SPELLBOOK_OPEN")
		end
		Render()
	end

	local function RootHidden()
		if layer:IsShown() then return end -- only UIParent was hidden: the book hides with it
		if InCombat() then S.combat.hidden = S.combat.hidden + 1 end
		if frame and frame:IsShown() then frame:Hide() end
	end

	-- The layer's own click (the spellbook key, P; the pet book key, Shift-I on Forever). Out of combat, after the
	-- secure write: the spellbook key opens the spell book and the pet key the pet book, and the other book's key
	-- switches books instead of closing, as Blizzard's.
	-- In combat the click only toggles: the book opens on the tab it showed last.
	local function RootPostClick(_, mouseButton, down)
		if down then return end
		if InCombat() then
			S.combat.clicks = S.combat.clicks + 1
			return
		end
		local want = mouseButton == "RightButton" and "pet" or "spell"
		if want == "pet" and not (armed and armed.views.pet) then want = "spell" end
		if layer:GetAttribute("unit") == "player" then
			S.book = want
			ApplyView()
		elseif LayerUp() and S.book ~= want then
			S.book = want
			layer:SetAttribute("unit", "player")
			ApplyView()
		else
			SyncShown()
		end
	end

	-- Out of combat: makes the layer (named, so a key can click it), its holder and its close pad.
	local function MakeLayer()
		if layer then return true end
		if InCombat() then return false end
		if not frame then Build() end
		layer = CreateFrame("Button", LAYER_NAME, UIParent, "SecureActionButtonTemplate")
		layer:SetSize(384, 512)
		layer:EnableMouse(false) -- clicked by its keys only; the mouse goes to the book and the buttons on it
		layer:RegisterForClicks("AnyUp", "AnyDown")
		layer:SetAttribute("useOnKeyDown", false)
		layer:SetAttribute("type", "attribute")
		layer:SetAttribute("attribute-name", "unit")
		layer:SetAttribute("attribute-value", "player")
		layer:SetAttribute("helpbutton", "close") -- while unit is "player" (friendly) the click becomes "close"...
		layer:SetAttribute("attribute-value-close", "none") -- ...which writes "none"
		layer:SetAttribute("unit", "none")
		layer:Hide()
		holder = CreateFrame("Frame", nil, layer)
		holder:SetAllPoints(layer)
		closePad = NewPad(layer, 32, 32, ui.close)
		closePad:SetPoint("CENTER", layer, "TOPRIGHT", -44, -25)
		ArmPad(closePad, layer, "none")
		RegisterUnitWatch(layer)
		layer:HookScript("OnShow", Guard(RootShown))
		layer:HookScript("OnHide", Guard(RootHidden))
		layer:SetScript("PostClick", Guard(RootPostClick))
		LayerListen() -- the spell changes that arm it again, while the book is on or shows
		PlaceCasting()
		return true
	end

	-- Out of combat: arms every page of every tab. Skipped when nothing a click depends on changed (force: always).
	function Arm(force)
		if InCombat() then return false end
		if not MakeLayer() then return false end
		local views, order, lines, hasPet, petTitle = CollectViews()
		local dataSig = DataSignature(views, order)
		local assigned = AssignContainers(order)
		local signature = dataSig .. "#" .. table.concat(assigned, ",") .. "#" .. tostring(ShowingAllRanks("spell"))
		layerDirty = false
		if armed and not force and armed.signature == signature then return true end
		for i, key in ipairs(assigned) do
			local c = containers[i] or NewContainer(i)
			local view = views[key]
			view.container, c.view = i, key
			for page = 1, view.pages do
				local pageLayer = c.layers[page] or NewPageLayer(c, page)
				for k = 1, PER_PAGE do AssignButton(pageLayer.buttons[k], view.list[(page - 1) * PER_PAGE + k]) end
			end
			for page, pageLayer in ipairs(c.layers) do
				local used = page <= view.pages
				-- An arrow with nowhere to go still covers the arrow of the page below it.
				ArmPad(pageLayer.prev, used and page > 1 and pageLayer or nil, "none")
				ArmPad(pageLayer.next, used and page < view.pages and c.layers[page + 1] or nil, "player")
				if not used then
					pageLayer:SetAttribute("unit", "none")
					for k = 1, PER_PAGE do AssignButton(pageLayer.buttons[k], nil) end
				end
			end
		end
		for i = #assigned + 1, #containers do
			containers[i].view = nil
			for _, pageLayer in ipairs(containers[i].layers) do pageLayer:SetAttribute("unit", "none") end
		end
		armed = { views = views, order = order, lines = lines, hasPet = hasPet, petTitle = petTitle, dataSig = dataSig, signature = signature }
		ArmTabs()
		PlaceCasting()
		SyncShown()
		return true
	end

	-- Out of combat: the book's state into the attributes - the tab on the holder, every tab's page on its layers - and
	-- shown at once.
	ApplyView = function()
		if not (layer and armed) or InCombat() then return end
		local view = armed.views[ViewKey()]
		if view and not view.container then -- an extra tab: the spare container takes it
			Arm(true)
			view = armed.views[ViewKey()]
		end
		if not ContainerOf(view) then -- that tab is gone (no pet any more, a line hidden): the first one
			view = armed.order[1] and armed.views[armed.order[1]]
			if not ContainerOf(view) then
				holder:SetAttribute("unit", nil)
				SyncShown()
				return
			end
			S.book = view.book
			if view.line then S.lineIndex = view.line.index end
		end
		if view.line then S.lastLine = view.line.index end
		holder:SetAttribute("unit", ContainerOf(view).selector)
		for _, c in ipairs(containers) do
			local cv = c.view and armed.views[c.view]
			local page = cv and math.max(1, math.min(S.pages[c.view] or 1, cv.pages)) or 0
			for p, pageLayer in ipairs(c.layers) do pageLayer:SetAttribute("unit", p <= page and "player" or "none") end
		end
		ArmTabs()
		SyncShown()
	end

	-- The book follows the layer: which tab's container is shown, and in every tab the highest page layer shown.
	ReadLayer = function()
		if not (layer and armed) then return end
		local current
		for _, c in ipairs(containers) do
			local view = c.view and armed.views[c.view]
			if view then
				local page = 1
				for p = 1, view.pages do
					if c.layers[p] and c.layers[p]:IsShown() then page = p end
				end
				S.pages[c.view] = page
				if not current and c.frame:IsShown() then current = view end
			end
		end
		if current then
			S.book = current.book
			if current.line then S.lineIndex, S.lastLine = current.line.index, current.line.index end
		end
		if InCombat() then S.combat.reads = S.combat.reads + 1 end
	end

	-- A container or page layer showed or hid (a click's poll): the book draws it on the next frame, once.
	QueueRead = ns.Debounce(0, Guard(function()
		if Live() then
			ReadLayer()
			Render()
		end
	end))

	-- Out of combat: arm again and draw. In combat: note whether the spells really changed (armed at the end of combat).
	function Refit(force)
		if Arm(force) and LayerUp() then ApplyView() end
		if IsShown() then Render() end
	end

	-- In combat the book is read again only while it is open (its note says when the spells changed); closed, the change
	-- is only marked and compared when the fight ends (M8).
	local armQueued = false
	armAfterCombat = false
	local ArmNow = Guard(function()
		armQueued = false
		if InCombat() then
			if not IsShown() then armAfterCombat = true return end
			local views, order = CollectViews()
			if armed and DataSignature(views, order) ~= armed.dataSig and not layerDirty then
				layerDirty = true
				Render()
			end
			return
		end
		armAfterCombat = false
		Refit()
	end)
	function QueueArm()
		if not layer or armQueued then return end
		armQueued = true
		C_Timer.After(0.2, ArmNow)
	end
end

--------------------------------------------------------------------------------
-- The book's own buttons (the art; the casting buttons lie over them)
--------------------------------------------------------------------------------

local function DisplayEnter(button)
	ShowTooltip(button, S.shown[button.slotIndex])
end

local function DisplayClick(button)
	if IsModifiedClick("CHATLINK") then LinkItem(S.shown[button.slotIndex]) end
end

local function DisplayDragStart(button)
	Pickup(S.shown[button.slotIndex])
end

local function NewDisplayButton(k)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(37, 37)
	button:SetPoint("TOPLEFT", frame, "TOPLEFT", SlotOffset(k))
	button.slotIndex = k
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button.empty = button:CreateTexture(nil, "BACKGROUND")
	button.empty:SetTexture(ART.slotBackground)
	button.empty:SetSize(64, 64)
	button.empty:SetPoint("TOPLEFT", -3, 3)
	button.icon = button:CreateTexture(nil, "BORDER")
	button.icon:SetAllPoints()
	button.border = button:CreateTexture(nil, "ARTWORK")
	button.border:SetTexture(ART.quickslot)
	button.border:SetSize(64, 64)
	button.border:SetPoint("CENTER", 0, 0)
	button.name = button:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	button.name:SetWidth(103)
	button.name:SetJustifyH("LEFT")
	button.name:SetMaxLines(3)
	button.name:SetPoint("LEFT", button, "RIGHT", 5, 3)
	button.sub = button:CreateFontString(nil, "ARTWORK", "SubSpellFont")
	button.sub:SetWidth(103)
	button.sub:SetJustifyH("LEFT")
	button.sub:SetPoint("TOPLEFT", button.name, "BOTTOMLEFT", 0, -2)
	-- The vanilla spell button's checked art (CheckButtonHilight, ADD) for a spell being cast, queued or repeating.
	button.checked = button:CreateTexture(nil, "OVERLAY")
	button.checked:SetTexture(ART.checkHighlight)
	button.checked:SetBlendMode("ADD")
	button.checked:SetAllPoints()
	button.checked:Hide()
	button.cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	button.cooldown:SetAllPoints()
	local okShine, shine = pcall(CreateFrame, "Frame", nil, button, "AutoCastOverlayTemplate")
	if okShine and shine then
		shine:SetAllPoints()
		shine:Hide()
		button.shine = shine
	end
	button:SetScript("OnEnter", Guard(DisplayEnter))
	button:SetScript("OnLeave", Guard(HideTooltip))
	button:SetScript("OnClick", Guard(DisplayClick))
	button:SetScript("OnDragStart", Guard(DisplayDragStart))
	return button
end

-- The engine's duration object for the item's cooldown, the global cooldown included: the spell book's getter, else
-- C_Spell's for its spell ID. Not a secret value itself (it carries the secret times inside).
local function CooldownDuration(item)
	local duration = Call(Book().GetSpellBookItemCooldownDuration, item.slot, item.bank, false)
	if type(duration) == "nil" and item.spellID and C_Spell then
		duration = Call(C_Spell.GetSpellCooldownDuration, item.spellID, false)
	end
	if type(duration) == "nil" or issecretvalue(duration) then return nil end
	return duration
end

-- The cooldown sweep (see the header): "duration" (engine duration object), "plain" (times we may read), "idle"
-- (no cooldown), "secret" (secret times and no duration getter: left alone), "none" (nothing to show).
local function UpdateCooldown(button, item)
	local cooldown = button.cooldown
	local source = "none"
	if item and not item.future and not item.passive then
		local info = Call(Book().GetSpellBookItemCooldown, item.slot, item.bank)
		if type(info) == "table" then
			local active, enabled = Plain(info.isActive, "boolean"), Plain(info.isEnabled, "boolean")
			if active == false or enabled == false then
				source = "idle"
			else
				local duration = cooldown.SetCooldownFromDurationObject and CooldownDuration(item)
				local start, length = Plain(info.startTime, "number"), Plain(info.duration, "number")
				if duration and pcall(cooldown.SetCooldownFromDurationObject, cooldown, duration, true) then
					button.cooldownSource = "duration"
					return
				elseif start and length then
					source = length > 0 and "plain" or "idle"
					if length > 0 then
						cooldown:SetCooldown(start, length, Plain(info.modRate, "number") or 1)
						button.cooldownSource = source
						return
					end
				else
					source = "secret"
				end
			end
		end
	end
	cooldown:Clear()
	button.cooldownSource = source
end

-- A GetPetActionInfo flag as a boolean: true / 1 count, false / nil / 0 do not; a secret is nil (unknown).
local function Flag(value)
	if issecretvalue(value) then return nil end
	if type(value) == "number" then return value ~= 0 end
	return value and true or false
end

-- Whether the pet action like the item is active on the pet bar (GetPetActionInfo isActive, what Blizzard's pet bar
-- checks its buttons by): true, false, or nil when it is not on the bar. Commands and stances are matched by their
-- PET_COMMANDS entry - the bar names them by token (PET_ACTION_FOLLOW, PET_MODE_PASSIVE; isToken), the book by text
-- ("Follow", "Passive") - so each of the entry's tokens and texts counts; spells by spell ID, else by name.
local function PetActionActive(item)
	local entry = PetCommandEntry(item.name)
	local slots = Plain(_G.NUM_PET_ACTION_SLOTS, "number") or 10
	for index = 1, slots do
		local name, _, isToken, isActive, _, _, spellID = Call(GetPetActionInfo, index)
		name, spellID = Plain(name, "string"), Plain(spellID, "number")
		if name then
			local text = (Flag(isToken) and Plain(_G[name], "string")) or name
			local match
			if entry then
				match = PetCommandEntry(name) == entry or PetCommandEntry(text) == entry
			else
				match = (spellID and item.spellID and spellID > 0 and spellID == item.spellID) or text == item.name
			end
			if match then return Flag(isActive) == true end
		end
	end
	return nil
end

-- The checked glow: a spell being cast or queued, an auto-repeat spell while it repeats, an active pet action.
-- Unknown or secret answers: not checked.
local function IsActiveItem(item)
	if not item or item.future or item.passive then return false end
	if item.bank == BANK_PET then return PetActionActive(item) == true end
	local id = item.spellID
	if not id or not C_Spell then return false end
	if Plain(Call(C_Spell.IsCurrentSpell, id), "boolean") == true then return true end
	return S.autoRepeat and Plain(Call(C_Spell.IsAutoRepeatSpell, id), "boolean") == true
end

local function UpdateChecked(button, item)
	button.checked:SetShown(IsActiveItem(item))
end

-- The pet book helpers the extra pet bar (Modules/QoL/PetBar.lua) shares, so a pet spell is read, cast, cooled down
-- and checked the same way in both. Plain functions of this file's scope: they work with the classic book off.
ns.PetSpells = {
	BANK = BANK_PET,
	TYPE_SPELL = TYPE_SPELL,
	TYPE_PET_ACTION = TYPE_PET_ACTION,
	COMMANDS = PET_COMMANDS, -- { tokens, slash global, default slash }
	Count = PetBook,
	Read = ReadItem,
	CommandEntry = PetCommandEntry,
	CommandSlash = PetCommandSlash,
	ClickMacro = PetClickMacro,
	UpdateCooldown = UpdateCooldown,
	IsActive = PetActionActive,
}

-- Whether the spell costs power (C_SpellBook.GetSpellBookItemPowerCost, per bank): true, false, or nil when unknown
-- (secret in combat, no answer).
local function HasPowerCost(item)
	local costs = Call(Book().GetSpellBookItemPowerCost, item.slot, item.bank)
	if costs == nil then return false end -- "may return nil if ... has no resource costs" (SpellDocumentation)
	if type(costs) ~= "table" or issecretvalue(costs) then return nil end
	for _, cost in ipairs(costs) do
		if type(cost) ~= "table" then return nil end
		local amount = Plain(cost.minCost, "number") or Plain(cost.cost, "number")
		if amount == nil then return nil end
		if amount > 0 then return true end
	end
	return false
end

-- How an icon is tinted, as the vanilla book does for a castable spell: blue when short of power, grey when it
-- cannot be cast now; grey and desaturated while not learned; otherwise as it is. IsSpellBookItemUsable also says
-- "no" for things that are never cast like a spell - pet commands and stances (PetAction items), tracking, which
-- were drawn dark in the game (2026-10-05 screenshots) - so grey needs a "no" for a learned, active Spell item that
-- costs power (reactive abilities like Mongoose Bite do; tracking and pet commands do not). Unknown or secret: as it is.
local function UsableTint(item)
	if item.future then return "unlearned" end
	if item.passive or item.itemType ~= TYPE_SPELL then return "normal" end
	local usable, noPower = Call(Book().IsSpellBookItemUsable, item.slot, item.bank)
	usable, noPower = Plain(usable, "boolean"), Plain(noPower, "boolean")
	if usable ~= false then return "normal" end
	if noPower == true then return "noPower" end
	if noPower == false and HasPowerCost(item) == true then return "unusable" end
	return "normal"
end

local TINTS = { normal = { 1, 1, 1 }, unlearned = { 0.6, 0.6, 0.6 }, noPower = { 0.5, 0.5, 1 }, unusable = { 0.4, 0.4, 0.4 } }

local function UpdateUsable(button, item)
	local icon = button.icon
	if not item then return end
	local tint = UsableTint(item)
	local color = TINTS[tint]
	icon:SetDesaturated(tint == "unlearned")
	icon:SetVertexColor(color[1], color[2], color[3])
	button.tint = tint
end

local function UpdateAutoCast(button, item)
	if not button.shine then return end
	if not item or item.bank ~= BANK_PET then button.shine:Hide() return end
	local allowed, enabled = Call(Book().GetSpellBookItemAutoCast, item.slot, item.bank)
	button.shine:SetShown(allowed == true)
	if allowed == true and button.shine.ShowAutoCastEnabled then pcall(button.shine.ShowAutoCastEnabled, button.shine, enabled == true) end
end

local function Color(fontString, color, fallback)
	if type(color) == "table" and type(color.r) == "number" then
		fontString:SetTextColor(color.r, color.g, color.b)
	else
		fontString:SetTextColor(fallback[1], fallback[2], fallback[3])
	end
end

local function PaintDisplay(button, item)
	if not item then
		button.icon:Hide()
		button.name:Hide()
		button.sub:Hide()
		button.cooldown:Clear()
		button.cooldownSource = "none"
		button.checked:Hide()
		if button.shine then button.shine:Hide() end
		button.border:SetVertexColor(1, 1, 1)
		button:EnableMouse(false)
		return
	end
	button:EnableMouse(true)
	button.icon:SetTexture(item.icon or 134400)
	button.icon:Show()
	button.name:SetText(item.name)
	button.name:Show()
	local sub = SubText(item)
	button.sub:SetText(sub)
	button.sub:Show()
	button.name:ClearAllPoints()
	button.name:SetPoint("LEFT", button, "RIGHT", 5, sub == "" and 1 or 3)
	if item.future then
		Color(button.name, DISABLED_FONT_COLOR, { 0.5, 0.5, 0.5 })
		Color(button.sub, DISABLED_FONT_COLOR, { 0.5, 0.5, 0.5 })
	elseif item.passive then
		Color(button.name, PASSIVE_SPELL_FONT_COLOR, { 0.77, 0.64, 0 })
		button.sub:SetTextColor(SUB_INK[1], SUB_INK[2], SUB_INK[3])
	else
		Color(button.name, NORMAL_FONT_COLOR, { 1, 0.82, 0 })
		button.sub:SetTextColor(SUB_INK[1], SUB_INK[2], SUB_INK[3])
	end
	-- A passive spell's slot border goes black (vanilla SpellButton_UpdateButton).
	if item.passive then button.border:SetVertexColor(0, 0, 0) else button.border:SetVertexColor(1, 1, 1) end
	UpdateCooldown(button, item)
	UpdateChecked(button, item)
	UpdateUsable(button, item)
	UpdateAutoCast(button, item)
end

--------------------------------------------------------------------------------
-- Drawing the book
--------------------------------------------------------------------------------

local NOTES = {
	view = "Casting from the book starts after combat", -- opened in combat without its casting layer
	stale = "New spells show after combat",             -- spells changed in combat: the buttons keep the old ones
	escape = "In combat, close with the X or the key",  -- Esc in combat while the casting layer is up
	ranks = "Ranks change after combat",
}

local function SetNote(kind)
	S.noteKind = kind
	if ui.note then ui.note:SetText(kind and NOTES[kind] or "") end
end

local function CombatNote()
	if not InCombat() then return nil end
	if S.forcedNote then return S.forcedNote end
	if not Live() then return "view" end
	if layerDirty then return "stale" end
	return nil
end

-- The list for the book without its casting layer, read again when dirty.
local function Rebuild()
	local lines = SkillLines()
	if S.book == "pet" and PetBook() == 0 then S.book = "spell" end
	if S.book == "spell" and not CurrentLine(lines) then S.lineIndex = lines[1] and lines[1].index or nil end
	S.list = BuildList(S.book, CurrentLine(lines))
	S.dirty = false
	return lines
end

-- A side tab's icon: the skill line's iconID (GetSpellBookSkillLineInfo, as Camelot's own tabs). A third tab drew as
-- a black square in the game (2026-10-05): an icon file this client lacks. SetTexture returns false for a missing
-- file (SimpleTextureBase docs), so then the line's first spell's icon stands in, else the question mark.
local function SetTabIcon(tab, line)
	if tab.iconFor == line.index and tab.iconSource then return end
	local first = Call(Book().GetSpellBookItemInfo, line.offset + 1, BANK_PLAYER)
	local firstIcon = type(first) == "table" and (Plain(first.iconID, "number") or Plain(first.iconID, "string")) or nil
	local lineIcon = Plain(line.icon, "number") or Plain(line.icon, "string")
	local tries = { { lineIcon, "line" }, { firstIcon, "first spell" }, { 134400, "question mark" } }
	for _, try in ipairs(tries) do
		if try[1] ~= nil and tab.icon:SetTexture(try[1]) ~= false then
			tab.iconFor, tab.iconSource = line.index, try[2]
			return
		end
	end
end

local function RenderTabs(lines, hasPet, petTitle)
	-- Side tabs: the spell book's skill lines (hidden on the pet book, as in vanilla).
	for i, tab in ipairs(sideTabs) do
		local line = S.book == "spell" and lines[i] or nil
		tab.line = line
		if line then
			SetTabIcon(tab, line)
			tab:SetChecked(line.index == S.lineIndex)
			tab:Show()
		else
			tab:Hide()
		end
	end
	-- Bottom tabs: Spellbook, and the pet's book when it has spells (vanilla shows them only when there are two).
	bottomTabs[1].label:SetText(SPELLBOOK or "Spellbook")
	bottomTabs[2].label:SetText(petTitle)
	bottomTabs[2]:SetShown(hasPet)
	bottomTabs[1]:SetShown(hasPet)
	for i, tab in ipairs(bottomTabs) do
		local selected = (i == 1) == (S.book == "spell")
		tab.selected:SetShown(selected)
		tab.unselected:SetShown(not selected)
		tab.label:SetFontObject(selected and "GameFontHighlightSmall" or "GameFontNormalSmall")
		tab.label:ClearAllPoints()
		tab.label:SetPoint("CENTER", 0, selected and 5 or 3)
	end
	ui.title:SetText(S.book == "pet" and petTitle or (SPELLBOOK or "Spellbook"))
end

-- Draws the tab and page the book is on. With the casting layer up, that is what the layer shows, drawn from the
-- lists its buttons were armed with, so what is drawn is what a click casts.
Render = function()
	if not frame then return end
	local lines, hasPet, petTitle
	if Live() then
		local view = armed.views[ViewKey()]
		lines, hasPet, petTitle = armed.lines, armed.hasPet, armed.petTitle
		S.list = view and view.list or {}
	else
		lines = S.dirty and Rebuild() or SkillLines()
		if S.book == "spell" and not CurrentLine(lines) then lines = Rebuild() end
		local petCount
		petCount, petTitle = PetBook()
		hasPet = petCount > 0
	end
	local pages = MaxPages()
	local page = math.min(Page(), pages)
	S.pages[ViewKey()] = page
	local first = (page - 1) * PER_PAGE
	for k = 1, PER_PAGE do
		local item = S.list[first + k]
		S.shown[k] = item
		PaintDisplay(display[k], item)
	end
	RenderTabs(lines, hasPet, petTitle)
	ui.pageText:SetFormattedText(PAGE_NUMBER or "Page %d", page)
	ui.prev:SetEnabled(page > 1)
	ui.next:SetEnabled(page < pages)
	ui.ranks:SetShown(RanksBoxShown(S.book))
	ui.ranks:SetChecked(db ~= nil and db.showAllRanks == true)
	ui.ranks:SetEnabled(not InCombat())
	SetNote(CombatNote())
end

-- A page or tab change from our own code (the book's controls without the casting layer, the API). With the layer
-- up it goes through the layer's attributes, out of combat only: in combat the layer's own pads do it.
local function Change(apply)
	if Live() then
		if InCombat() then return false end
		apply()
		Arm() -- reads the spells again; arms only what changed (a pet summoned since)
		ApplyView()
		Render()
		return true
	end
	apply()
	Render()
	return true
end

local function TurnPage(delta)
	Change(function()
		S.pages[ViewKey()] = math.max(1, math.min(MaxPages(), Page() + delta))
		Sound("IG_ABILITY_PAGE_TURN")
	end)
end

SelectLine = function(index)
	if S.book == "spell" and S.lineIndex == index then return end
	Change(function()
		S.book, S.lineIndex, S.dirty = "spell", index, true
		Sound("IG_CHARACTER_INFO_TAB")
	end)
end

local function SelectBook(bookType)
	if bookType == "pet" and PetBook() == 0 then return end
	if S.book == bookType then return end
	Change(function()
		S.book, S.dirty = bookType, true
		Sound("IG_CHARACTER_INFO_TAB")
	end)
end

-- Out of combat only: the casting buttons are armed again for the new list.
local function SetAllRanks(on)
	if InCombat() then
		SetNote("ranks")
		return
	end
	db.showAllRanks = on and true or false
	S.dirty = true
	Sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
	if layer then Refit() else Render() end
end

--------------------------------------------------------------------------------
-- Building the book
--------------------------------------------------------------------------------

local function ArtTexture(layerName, file, w, h, point, x, y)
	local texture = frame:CreateTexture(nil, layerName)
	local ok = texture:SetTexture(file)
	texture:SetSize(w, h)
	texture:SetPoint(point, frame, point, x or 0, y or 0)
	return texture, ok ~= false
end

-- When a classic file is missing on the client: Camelot's own parchment in the page area, a dark frame around it.
local function FallbackArt()
	local back = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
	back:SetColorTexture(0.08, 0.07, 0.06, 0.96)
	back:SetPoint("TOPLEFT", 12, -12)
	back:SetPoint("BOTTOMRIGHT", -32, 72)
	local paper = frame:CreateTexture(nil, "BACKGROUND")
	paper:SetPoint("TOPLEFT", 20, -72)
	paper:SetPoint("BOTTOMRIGHT", -40, 80)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(FALLBACK_PAGE_ATLAS)
	if type(info) == "table" then paper:SetAtlas(FALLBACK_PAGE_ATLAS) else paper:SetColorTexture(0.78, 0.66, 0.45) end
end

local function SaveWindow()
	local left, top = frame:GetLeft(), frame:GetTop()
	if not (db and left and top) then return end
	db.window = { left = left, top = top - UIParent:GetHeight() }
end

local function Saved()
	local saved = db and db.window
	return type(saved) == "table" and type(saved.left) == "number" and type(saved.top) == "number"
end

-- The book's place: its saved one, or where Blizzard puts a left-side panel (UIParent's left area: x 16 - 16, y
-- -104 + 12; vanilla UIPanelWindows.SpellBookFrame). 0.97.8: shown and never dragged, its panel slot beside
-- Blizzard's open panels (UI/PanelSlots.lua, with the vanilla book's xoffset -16, yoffset 12, height 424 and bottom
-- clamp 152); the slot moves it again when it shows.
local function Place()
	if frame:IsShown() and ns.PanelSlots.Place(frame) then return end
	local saved = db and db.window
	frame:ClearAllPoints()
	if Saved() then
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", saved.left, saved.top)
	else
		frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, -92)
	end
	PlaceCasting()
end

local function NewSideTab(i)
	local tab = CreateFrame("CheckButton", nil, frame)
	tab:SetSize(32, 32)
	if i == 1 then
		tab:SetPoint("TOPLEFT", frame, "TOPRIGHT", -32, -65)
	else
		tab:SetPoint("TOPLEFT", sideTabs[i - 1], "BOTTOMLEFT", 0, -17)
	end
	local back = tab:CreateTexture(nil, "BACKGROUND")
	back:SetTexture(ART.skillTab)
	back:SetSize(64, 64)
	back:SetPoint("TOPLEFT", -3, 11)
	tab.icon = tab:CreateTexture(nil, "ARTWORK") -- SetTabIcon: a texture of our own, so a missing file can be told
	tab.icon:SetAllPoints()
	tab:SetHighlightTexture(ART.squareHighlight, "ADD")
	tab:SetCheckedTexture(ART.checkHighlight, "ADD")
	tab:SetScript("OnClick", Guard(function(self)
		self:SetChecked(self.line ~= nil and self.line.index == S.lineIndex) -- drawn by Render, not by the click
		if self.line then SelectLine(self.line.index) end
	end))
	tab:SetScript("OnEnter", function(self)
		if self.line then TextTooltip(self, self.line.name) end
	end)
	tab:SetScript("OnLeave", HideTooltip)
	tab:Hide()
	return tab
end

local function NewBottomTab(i)
	local tab = CreateFrame("Button", nil, frame)
	tab:SetSize(128, 64)
	if i == 1 then
		tab:SetPoint("CENTER", frame, "BOTTOMLEFT", 79, 61)
	else
		tab:SetPoint("LEFT", bottomTabs[i - 1], "RIGHT", -20, 0)
	end
	tab:SetHitRectInsets(15, 14, 13, 15)
	tab.unselected = tab:CreateTexture(nil, "BACKGROUND")
	tab.unselected:SetTexture(ART.tabUnselected)
	tab.unselected:SetAllPoints()
	tab.selected = tab:CreateTexture(nil, "BACKGROUND")
	tab.selected:SetTexture(ART.tabSelected)
	tab.selected:SetAllPoints()
	tab:SetHighlightTexture(ART.tabHighlight, "ADD")
	tab.label = tab:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	tab.label:SetPoint("CENTER", 0, 3)
	tab:SetScript("OnClick", Guard(function() SelectBook(i == 1 and "spell" or "pet") end))
	tab:Hide()
	return tab
end

local function PageButton(name, x, up, down, disabled, delta)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(32, 32)
	button:SetPoint("CENTER", frame, "BOTTOMLEFT", x, 105)
	button:SetNormalTexture(up)
	button:SetPushedTexture(down)
	button:SetDisabledTexture(disabled)
	button:SetHighlightTexture(ART.squareHighlight, "ADD")
	button:SetScript("OnClick", Guard(function() TurnPage(delta) end))
	button.label = name
	return button
end

local function BookHidden(self)
	if self:IsShown() then return end -- only UIParent was hidden: the casting layer hides with it
	if LayerUp() then
		if InCombat() then
			-- Esc in combat: the layer cannot be hidden from here, and live buttons must not stay unseen, so the book
			-- comes back (close with the X, the key or the micro button).
			S.forcedNote = "escape"
			C_Timer.After(0, Guard(function()
				if LayerUp() and not self:IsShown() then
					self:Show()
					Render()
				end
			end))
			return
		end
		layer:SetAttribute("unit", "none")
		layer:Hide()
	end
	WatchBook(false)
	S.forcedNote = nil
	Sound("IG_SPELLBOOK_CLOSE")
end

-- The first-run introduction (UI/Hook.lua, Blizzard's look). The plate sits over the casting layer's pads (the layer
-- is book + 20, its pads up to PAD_LEVEL over that), so its clicks reach the plate; never in combat (Hook.Show).
local HOOK_LEVEL = 20 + PAD_LEVEL + 20
local function HookDef()
	if not frame then return nil end
	local dims = {}
	for k = 1, PER_PAGE do if display[k] then dims[#dims + 1] = display[k] end end
	if ui.ranks then dims[#dims + 1] = ui.ranks end
	return {
		key = "classicSpellbook", title = "Classic spellbook", icon = ART.portrait,
		what = "The old spellbook back: 12 spells a page, each with its rank.",
		steps = {
			{ icon = "Interface\\Icons\\Spell_Nature_Lightning", a = "Pick a school", b = "the tabs on the right" },
			{ icon = "Interface\\Icons\\INV_Misc_Book_09", a = "Click to cast", b = "Shift-click links it" },
			{ icon = "Interface\\Icons\\INV_Scroll_03", a = "Drag to a bar", b = "to keep it there" },
		},
		why = "It works in combat too; your pet's spells have their own tab at the bottom.",
		button = "Got it", buttonWidth = 120,
		tips = {
			{ text = "Show all spell ranks lists every rank you know, not only the highest.", target = ui.ranks, side = "bottom" },
			{ text = "Each tab is one school or skill line of yours.", target = sideTabs[1], side = "right", button = "Got it" },
		},
		-- The clicks are kept from the spell page only (the buttons, the ranks box, the tabs' pads under it), so the
		-- plate's X at its top right, past the page, stays clickable.
		dims = dims, level = HOOK_LEVEL, blockInsets = { 20, 75, 45, 110 },
	}
end

Build = function()
	frame = CreateFrame("Frame", "SpookieUIClassicSpellbook", UIParent)
	frame:SetSize(384, 512)
	frame:SetFrameStrata("MEDIUM")
	frame:SetHitRectInsets(0, 30, 0, 70)
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, -30, 0, 70)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:SetDontSavePosition(true)
	frame:RegisterForDrag("LeftButton")
	frame:Hide()
	tinsert(UISpecialFrames, "SpookieUIClassicSpellbook") -- Esc closes it (out of combat; see BookHidden)

	local portrait = frame:CreateTexture(nil, "BACKGROUND")
	portrait:SetTexture(ART.portrait)
	portrait:SetSize(58, 58)
	portrait:SetPoint("TOPLEFT", 10, -8)
	local art = {}
	local ok
	art[1], ok = ArtTexture("ARTWORK", ART.topLeft, 256, 256, "TOPLEFT")
	S.artOk = ok
	art[2] = ArtTexture("ARTWORK", ART.topRight, 128, 256, "TOPRIGHT")
	art[3] = ArtTexture("ARTWORK", ART.botLeft, 256, 256, "BOTTOMLEFT")
	art[4] = ArtTexture("ARTWORK", ART.botRight, 128, 256, "BOTTOMRIGHT")
	if not S.artOk then
		for _, texture in ipairs(art) do texture:Hide() end
		FallbackArt()
	end

	ui.title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	ui.title:SetPoint("CENTER", frame, "CENTER", 6, 230)
	ui.pageText = frame:CreateFontString(nil, "OVERLAY", "GameFontBlack")
	ui.pageText:SetWidth(102)
	ui.pageText:SetPoint("BOTTOM", frame, "BOTTOM", -14, 96)
	ui.pageText:SetTextColor(INK[1], INK[2], INK[3])
	ui.note = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	ui.note:SetWidth(260)
	ui.note:SetPoint("BOTTOM", frame, "BOTTOM", -14, 116)
	ui.note:SetTextColor(INK[1], INK[2], INK[3])

	ui.prev = PageButton("prev", 50, ART.prevUp, ART.prevDown, ART.prevDisabled, -1)
	ui.next = PageButton("next", 314, ART.nextUp, ART.nextDown, ART.nextDisabled, 1)

	local close = CreateFrame("Button", nil, frame)
	close:SetSize(32, 32)
	close:SetPoint("CENTER", frame, "TOPRIGHT", -44, -25)
	close:SetNormalTexture(ART.closeUp)
	close:SetPushedTexture(ART.closeDown)
	close:SetHighlightTexture(ART.closeHighlight, "ADD")
	close:SetScript("OnClick", Guard(function() Close() end))
	ui.close = close

	local ranks = CreateFrame("CheckButton", nil, frame)
	ranks:SetSize(26, 26)
	ranks:SetPoint("TOPLEFT", 74, -38)
	ranks:SetNormalTexture(ART.checkUp)
	ranks:SetPushedTexture(ART.checkDown)
	ranks:SetHighlightTexture(ART.checkHighlightBox, "ADD")
	ranks:SetCheckedTexture(ART.checkCheck)
	ranks.text = ranks:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	ranks.text:SetPoint("LEFT", ranks, "RIGHT", 0, 1)
	ranks.text:SetText(SHOW_ALL_SPELL_RANKS or "Show all spell ranks")
	ranks:SetMotionScriptsWhileDisabled(true) -- its tooltip says why it is greyed in combat
	ranks:SetScript("OnClick", Guard(function(self)
		local wanted = self:GetChecked() and true or false
		self:SetChecked(db ~= nil and db.showAllRanks == true) -- Render draws the real state
		SetAllRanks(wanted)
	end))
	ranks:SetScript("OnEnter", function(self)
		if InCombat() then TextTooltip(self, SHOW_ALL_SPELL_RANKS or "Show all spell ranks", NOTES.ranks) end
	end)
	ranks:SetScript("OnLeave", HideTooltip)
	ui.ranks = ranks

	for k = 1, PER_PAGE do display[k] = NewDisplayButton(k) end
	for i = 1, SIDE_TABS do sideTabs[i] = NewSideTab(i) end
	for i = 1, 2 do bottomTabs[i] = NewBottomTab(i) end

	frame:SetScript("OnDragStart", Guard(function(self)
		if InCombat() and LayerUp() then return end -- the casting layer cannot follow in combat
		self:StartMoving()
	end))
	frame:SetScript("OnDragStop", Guard(function(self)
		self:StopMovingOrSizing()
		SaveWindow()
		Place()
	end))
	frame:SetScript("OnHide", Guard(BookHidden))
	-- 0.97.8: a panel beside Blizzard's (UI/PanelSlots.lua) until it is dragged. Out of combat only: the casting layer
	-- (secure, on UIParent) follows a move (PlaceCasting) and cannot in combat; it is placed again when combat ends.
	-- Added after the OnHide script above (its hooks would go with a later SetScript).
	ns.PanelSlots.Add(frame, {
		key = "classicSpellbook",
		managed = function() return not Saved() end,
		forget = function()
			if not db then return false end
			db.window = nil
		end,
		canMove = function() return not InCombat() end,
		place = function(x, y)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
			PlaceCasting()
		end,
		close = function() Close() end,
		xoffset = -16, yoffset = 12, height = 424, bottomClamp = 152,
	})
	-- The introduction the first time the book opens (Hook.Show answers nil in combat), and its "i" by the portrait,
	-- where Blizzard's help plates sit beside a portrait (MainHelpPlateButton, 44, 13 from its corner). Not when Test mode
	-- opens it (S.testOpening): a stand-in leaves nothing behind, the introduction's "seen" included.
	frame:HookScript("OnShow", Guard(function(self) if not S.testOpening then ns.Hook.Show(self, HookDef()) end end))
	ui.help = ns.Hook.HelpButton(frame, "classicSpellbook", HookDef)
	ui.help:SetPoint("TOPLEFT", frame, "TOPLEFT", 54, 5)
	Place()
end

--------------------------------------------------------------------------------
-- Opening and closing from our own code (slash command, options, Key Bindings > AddOns, the API)
--------------------------------------------------------------------------------

local function Open(bookType)
	if not frame then Build() end
	if bookType == "pet" and PetBook() == 0 then bookType = "spell" end
	S.book = bookType or S.book or "spell"
	S.dirty = true
	if not InCombat() and Arm() then
		layer:SetAttribute("unit", "player")
		ApplyView() -- shows the layer; the book follows it (RootShown)
		Render()
		return
	end
	-- In combat our code cannot show the casting layer: the book opens to read, casting from it starts after combat.
	frame:Show()
	WatchBook(true)
	Render()
	Sound("IG_SPELLBOOK_OPEN")
end

Close = function()
	if not IsShown() then return end
	if LayerUp() then
		if InCombat() then
			S.forcedNote = "escape"
			SetNote("escape")
			return
		end
		layer:SetAttribute("unit", "none")
		layer:Hide() -- the book follows (RootHidden)
		return
	end
	frame:Hide()
end

-- The key bindings, the micro button, /spookie spellbook: the same book again closes it, the other book switches.
local function Toggle(bookType)
	bookType = bookType or "spell"
	if bookType == "pet" and PetBook() == 0 then return end
	if IsShown() then
		if S.book == bookType then Close() else SelectBook(bookType) end
	else
		Open(bookType)
	end
end

local GuardedToggle = Guard(Toggle)

function SpookieUI_ToggleClassicSpellbook(bookType)
	GuardedToggle(bookType)
end

-- Many events come in a burst (learning a rank fires several): one redraw on the next frame.
local RedrawSoon = ns.Debounce(0, Guard(function()
	if IsShown() then Render() end
end))
local function QueueRedraw(reread)
	if reread then S.dirty = true end
	RedrawSoon()
end

local function RefreshVisible(what)
	for k = 1, PER_PAGE do
		local item = S.shown[k]
		if item then
			if what == "cooldown" then UpdateCooldown(display[k], item)
			elseif what == "usable" then UpdateUsable(display[k], item)
			elseif what == "autocast" then UpdateAutoCast(display[k], item)
			elseif what == "checked" then UpdateChecked(display[k], item) end
		end
	end
end

bookEvents:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, arg1)
	if event == "SPELL_UPDATE_COOLDOWN" or event == "ACTIONBAR_UPDATE_COOLDOWN" or event == "PET_BAR_UPDATE_COOLDOWN" then
		RefreshVisible("cooldown")
	elseif event == "SPELL_UPDATE_USABLE" then
		RefreshVisible("usable")
	elseif event == "CURRENT_SPELL_CAST_CHANGED" or event == "ACTIONBAR_UPDATE_STATE" or event == "UPDATE_SHAPESHIFT_FORM"
		or event == "PET_UI_UPDATE" or event == "PET_BAR_UPDATE_USABLE" or event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" then
		-- the pet events are what Blizzard's pet bar redraws its command and stance state on (PetActionBar.lua)
		RefreshVisible("checked")
	elseif event == "PET_BAR_UPDATE" then
		RefreshVisible("autocast")
		RefreshVisible("checked")
	elseif event == "SPELL_TEXT_UPDATE" then
		for k = 1, PER_PAGE do
			local item = S.shown[k]
			if item and item.sub == "" and (arg1 == nil or item.spellID == arg1) then QueueRedraw(false) break end
		end
	elseif not Live() then -- SPELLS_CHANGED, LEARNED_SPELL_IN_SKILL_LINE, UNIT_PET: the layer has its own events
		if event ~= "UNIT_PET" or arg1 == "player" then QueueRedraw(true) end
	end
end)))

-- The casting layer's events (registered once it exists) and the end of combat (LayerListen).
-- Whether an auto-repeat spell repeats is only told by these events (no payload), so they are watched while the book
-- is closed too (while it replaces Blizzard's or its layer exists).
layerEvents:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event, arg1) -- UNIT_PET a frame later (rulebook)
	if event == "START_AUTOREPEAT_SPELL" or event == "STOP_AUTOREPEAT_SPELL" then
		S.autoRepeat = event == "START_AUTOREPEAT_SPELL"
		if IsShown() then RefreshVisible("checked") end
	elseif event == "PLAYER_REGEN_DISABLED" then
		S.combat = { clicks = 0, casts = 0, shown = 0, hidden = 0, reads = 0 }
		if IsShown() then Render() end -- the ranks box greys, the note says what waits
	elseif event == "PLAYER_REGEN_ENABLED" then
		S.forcedNote = nil
		if db and db.enabled and not layer then Arm() end
		if layer and (layerDirty or armAfterCombat) then armAfterCombat = false Refit() end
		if IsShown() and not LayerUp() and Arm() then
			-- Opened in combat to read: now the casting layer comes up over it.
			layer:SetAttribute("unit", "player")
			ApplyView()
		end
		if IsShown() then Render() end
	elseif event ~= "UNIT_PET" or arg1 == "player" then -- SPELLS_CHANGED, LEARNED_SPELL_IN_SKILL_LINE, UNIT_PET
		QueueArm()
	end
end)))

--------------------------------------------------------------------------------
-- Replacing Blizzard's book: the keys (override bindings that click the layer) and the micro button (secure pads)
--------------------------------------------------------------------------------

local binder = CreateFrame("Frame") -- owns the override bindings
local applied = {} -- key -> mouse button sent to the layer
local bindingsPending = false
local changes = {} -- GetTime() of the last binding changes: a guard against an UPDATE_BINDINGS loop
local bindingsStopped = false

-- Spell keys click the layer with the left button, pet keys with the right one (RootPostClick tells them apart).
-- The keys are whatever Blizzard's bindings carry (P and Shift-I on Forever), never Shift-P (NEVER_BIND).
local OVERRIDES = {
	{ command = "TOGGLESPELLBOOK", button = "LeftButton" },
	{ command = "SPOOKIEUI_CLASSICSPELLBOOK", button = "LeftButton" },
	{ command = "TOGGLEPETBOOK", button = "RightButton" },
	{ command = "SPOOKIEUI_CLASSICPETBOOK", button = "RightButton" },
}

local function WantedBindings()
	local want = {}
	if not (db and db.enabled and layer) then return want end
	for _, entry in ipairs(OVERRIDES) do
		local keys = { GetBindingKey(entry.command) }
		for _, key in ipairs(keys) do
			if type(key) == "string" and key ~= "" and not want[key] and not NEVER_BIND[key:upper()] then want[key] = entry.button end
		end
	end
	return want
end

local function SameBindings(a, b)
	for key, value in pairs(a) do if b[key] ~= value then return false end end
	for key in pairs(b) do if a[key] == nil then return false end end
	return true
end

-- Out of combat only (override bindings are protected in combat); in combat it waits for the end of it.
local function ApplyBindings()
	if InCombat() then
		bindingsPending = true
		return
	end
	bindingsPending = false
	if db and db.enabled and not layer then Arm() end
	local want = WantedBindings()
	if SameBindings(want, applied) or bindingsStopped then return end
	-- GetBindingKey without its override argument reads the player's own keys (GetBindingAction(key, true) is the
	-- override-aware form, Blizzard_Kiosk/ColdSwap.lua), so our own override does not change what is wanted. Should
	-- it ever do so on this client, the keys would flip on every UPDATE_BINDINGS: stop after a few changes.
	local now = GetTime()
	while changes[1] and now - changes[1] > 3 do table.remove(changes, 1) end
	if #changes >= 4 and next(want) ~= nil then
		bindingsStopped = true
		ns.Print("classic spellbook: the spellbook key kept changing, so it is left to Blizzard. The micro button and /spookie spellbook still open the classic book.")
		return
	end
	changes[#changes + 1] = now
	ClearOverrideBindings(binder)
	for key, button in pairs(want) do SetOverrideBindingClick(binder, false, key, LAYER_NAME, button) end
	applied = want
end

-- The micro button: an opener pad on UIParent and a closer pad (a child of the layer, so it only shows while the
-- book is open) laid over SpellbookMicroButton by measure, out of combat. Anchoring a secure frame to Blizzard's
-- button would protect it; nothing is set on it.
local microOpen, microClose

local function MicroButton()
	local micro = rawget(_G, "SpellbookMicroButton")
	return type(micro) == "table" and micro.GetLeft and micro or nil
end

local function MicroEnter(self)
	local text = SPELLBOOK_ABILITIES_BUTTON or SPELLBOOK or "Spellbook"
	if MicroButtonTooltipText then text = MicroButtonTooltipText(text, "TOGGLESPELLBOOK") or text end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(text, 1, 1, 1)
	GameTooltip:Show()
end

local function MicroPostClick(pad, _, down)
	if down then return end
	if InCombat() then
		S.combat.clicks = S.combat.clicks + 1
		return
	end
	if pad == microOpen then S.book = "spell" ApplyView() else SyncShown() end
end

local function NewMicroPad(name, parent, value, micro)
	local pad = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
	pad:RegisterForClicks("AnyUp", "AnyDown")
	pad:SetAttribute("useOnKeyDown", false)
	pad:SetAttribute("type", "attribute")
	pad:SetAttribute("attribute-frame", layer)
	pad:SetAttribute("attribute-name", "unit")
	pad:SetAttribute("attribute-value", value)
	-- The micro button's own highlight art (read, not changed), else the square one.
	local highlight = micro.GetHighlightTexture and micro:GetHighlightTexture()
	local atlas = type(highlight) == "table" and highlight.GetAtlas and highlight:GetAtlas()
	if type(atlas) == "string" and atlas ~= "" and not issecretvalue(atlas) then
		pad:SetHighlightAtlas(atlas, "ADD")
	else
		pad:SetHighlightTexture(ART.squareHighlight, "ADD")
	end
	pad:SetScript("OnEnter", Guard(MicroEnter))
	pad:SetScript("OnLeave", HideTooltip)
	pad:SetScript("PostClick", Guard(MicroPostClick))
	pad:Hide()
	-- With the micro menu on mouseover (QoL), entering a pad counts as entering the menu.
	if ns.WatchBarHover then ns.WatchBarHover(pad, "MicroMenuContainer") end
	return pad
end

-- Where the pads were last put (left, bottom, width, height, level, strata): the 1 s check below touches them only
-- when one of these changed (Naowh study 2026-10-06, finding 9).
local microPlaced = {}

local function HideMicroPads()
	if microOpen then microOpen:Hide() microClose:Hide() end
	microPlaced[1] = nil
end

-- Out of combat: the pads over the micro button where it is now, shown while the option is on and the button is
-- usable; hidden otherwise. Called on the events below and every second while on (the micro bar can re-lay).
local function PlaceMicro()
	if InCombat() then return end
	local micro = MicroButton()
	local want = db ~= nil and db.enabled == true and micro ~= nil and layer ~= nil
	if want and not microOpen then
		microOpen = NewMicroPad("SpookieUIClassicSpellbookMicroOpen", UIParent, "player", micro)
		microClose = NewMicroPad("SpookieUIClassicSpellbookMicroClose", layer, "none", micro)
	end
	if not microOpen then return end
	local usable = want and micro:IsVisible() and micro:IsEnabled() ~= false
		and not (KeybindFrames_InQuickKeybindMode and KeybindFrames_InQuickKeybindMode())
	local left, bottom = usable and Plain(micro:GetLeft(), "number"), usable and Plain(micro:GetBottom(), "number")
	local width, height = usable and Plain(micro:GetWidth(), "number"), usable and Plain(micro:GetHeight(), "number")
	if not (left and bottom and width and height) then
		HideMicroPads()
		return
	end
	local ratio = (Plain(micro:GetEffectiveScale(), "number") or 1) / (Plain(UIParent:GetEffectiveScale(), "number") or 1)
	local strata, level = micro:GetFrameStrata(), Plain(micro:GetFrameLevel(), "number") or 1
	left, bottom, width, height = left * ratio, bottom * ratio, width * ratio, height * ratio
	local placed = microPlaced
	if placed[1] == left and placed[2] == bottom and placed[3] == width and placed[4] == height and placed[5] == level
		and placed[6] == strata and microOpen:IsShown() and microClose:IsShown() then
		return
	end
	placed[1], placed[2], placed[3], placed[4], placed[5], placed[6] = left, bottom, width, height, level, strata
	for i = 1, 2 do
		local pad = i == 1 and microOpen or microClose
		pad:ClearAllPoints()
		pad:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
		pad:SetSize(width, height)
		if type(strata) == "string" then pad:SetFrameStrata(strata) end
		pad:SetFrameLevel(level + 4 + i)
		pad:Show()
	end
end

local microTicker
local microEvents = CreateFrame("Frame")
microEvents:SetScript("OnEvent", Guard(PlaceMicro))

local function UpdateMicro()
	local on = db ~= nil and db.enabled == true
	microEvents:UnregisterAllEvents()
	if microTicker then microTicker:Cancel() microTicker = nil end
	if on then
		RegisterValid(microEvents, { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED",
			"EDIT_MODE_LAYOUTS_UPDATED" })
		microTicker = C_Timer.NewTicker(1, Guard(PlaceMicro))
	elseif InCombat() then
		microEvents:RegisterEvent("PLAYER_REGEN_ENABLED") -- hide them once combat is over
	end
	PlaceMicro()
end

binder:SetScript("OnEvent", Guard(function(_, event)
	if event == "UPDATE_BINDINGS" then
		ApplyBindings() -- the player changed a key: follow it (no change, no call)
	elseif event == "PLAYER_REGEN_ENABLED" then
		if bindingsPending then ApplyBindings() end
	end
end))

--------------------------------------------------------------------------------
-- /spookie spellbook probe: what to check in the game
--------------------------------------------------------------------------------

local function Probe()
	local P = ns.Print
	P(("classic spellbook: replace %s, art %s"):format(db and db.enabled and "on" or "off",
		S.artOk == nil and "not built yet" or S.artOk and "classic files (by file ID)" or "MISSING - Camelot parchment stand-in"))
	local keys = {}
	for key, button in pairs(applied) do keys[#keys + 1] = key .. " -> click " .. button end
	table.sort(keys)
	P("override keys: " .. (#keys > 0 and table.concat(keys, ", ") or "none") .. (bindingsStopped and " (stopped: the keys kept changing)" or ""))
	local layers, buttons = 0, 0
	for _, c in ipairs(containers) do
		for _ in ipairs(c.layers) do layers, buttons = layers + 1, buttons + PER_PAGE end
	end
	local views = {}
	for i, c in ipairs(containers) do
		if c.view and armed then views[#views + 1] = ("%d=%s (%d p)"):format(i, c.view, armed.views[c.view].pages) end
	end
	P(("casting layer: %s, unit %s; tab holder %s; tabs %s; %d page layers, %d casting buttons%s"):format(
		layer and (layer:IsShown() and "shown" or "hidden") or "not made", tostring(layer and layer:GetAttribute("unit")),
		tostring(holder and holder:GetAttribute("unit")), #views > 0 and table.concat(views, ", ") or "none", layers, buttons,
		layerDirty and " (spells changed in combat: armed after it)" or ""))
	-- "Layer shown / hidden" counts the book opened / closed during the fight (key, micro button, X); a book opened
	-- before the fight and closed after it counts 0 / 0. Tab and page changes count as redraws.
	P(("micro button pads: %s; last fight: %d spell clicks, %d control clicks (keys, tabs, arrows, X, micro button), book opened %d / closed %d times, redrawn from the layer %d times"):format(
		microOpen and (microOpen:IsShown() and "shown" or "hidden") or "none", S.combat.casts, S.combat.clicks, S.combat.shown, S.combat.hidden, S.combat.reads))
	-- Cooldowns: how the sweep was set on the page shown, and whether this client calls cooldowns secret now.
	local sources = {}
	for k = 1, PER_PAGE do
		local button = display[k]
		local source = S.shown[k] and button and button.cooldownSource
		if source then sources[source] = (sources[source] or 0) + 1 end
	end
	local parts = {}
	for source, n in pairs(sources) do parts[#parts + 1] = source .. " " .. n end
	table.sort(parts)
	local secrecy = C_Secrets and Plain(Call(C_Secrets.ShouldCooldownsBeSecret), "boolean")
	P(("cooldowns on this page: %s; duration getter %s, SetCooldownFromDurationObject %s; cooldowns secret now: %s; auto-repeat %s"):format(
		#parts > 0 and table.concat(parts, ", ") or "none", type(Book().GetSpellBookItemCooldownDuration) == "function" and "yes" or "MISSING",
		display[1] and display[1].cooldown.SetCooldownFromDurationObject and "yes" or "MISSING", tostring(secrecy), S.autoRepeat and "on" or "off"))
	if S.book == "pet" and IsShown() then
		local clicks = {}
		for k = 1, PER_PAGE do
			local item = S.shown[k]
			if item then clicks[#clicks + 1] = ("%s (type %s) -> %s"):format(item.name, tostring(item.itemType), tostring(PetClickMacro(item) or "nothing")) end
		end
		P("pet book left clicks: " .. (#clicks > 0 and table.concat(clicks, ", ") or "none"))
	end
	local lines = SkillLines()
	local names = {}
	for _, line in ipairs(lines) do names[#names + 1] = ("%s (%d)"):format(line.name, line.count) end
	P(("skill lines: %s; pet spells: %d"):format(#names > 0 and table.concat(names, ", ") or "none", (PetBook())))
	local icons = {}
	for _, tab in ipairs(sideTabs) do
		if tab.line and tab:IsShown() then icons[#icons + 1] = ("%s icon %s (%s)"):format(tab.line.name, tostring(tab.line.icon), tostring(tab.iconSource)) end
	end
	if #icons > 0 then P("side tabs: " .. table.concat(icons, ", ")) end
	-- The page shown now: every icon not drawn as it is, and why (usable, insufficientPower, power cost).
	local tinted = {}
	for k = 1, PER_PAGE do
		local item, button = S.shown[k], display[k]
		if item and button and button.tint and button.tint ~= "normal" then
			local usable, noPower = Call(Book().IsSpellBookItemUsable, item.slot, item.bank)
			tinted[#tinted + 1] = ("%s %s (usable %s, no power %s, costs %s)"):format(item.name, button.tint,
				tostring(Plain(usable, "boolean")), tostring(Plain(noPower, "boolean")), tostring(HasPowerCost(item)))
		end
	end
	if IsShown() then P("dimmed on this page: " .. (#tinted > 0 and table.concat(tinted, ", ") or "none")) end
	local line = lines[2] or lines[1]
	if line then
		local shown = 0
		for slot = line.offset + 1, line.offset + math.min(line.count, 40) do
			local item = ReadItem(slot, BANK_PLAYER)
			if item and shown < 4 then
				shown = shown + 1
				P(("  %s: \"%s\" sub \"%s\"%s%s%s"):format(line.name, item.name, item.sub, item.lowRank and " lowRank" or "",
					item.passive and " passive" or "", item.future and (" future level " .. tostring(item.level)) or ""))
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	LayerListen()
	binder:UnregisterAllEvents()
	if db.enabled then
		binder:RegisterEvent("UPDATE_BINDINGS")
		binder:RegisterEvent("PLAYER_REGEN_ENABLED")
		if not InCombat() then Arm() end -- the layer and its pages exist before the first key press
	elseif bindingsPending or next(applied) ~= nil then
		binder:RegisterEvent("PLAYER_REGEN_ENABLED") -- a clear that has to wait for the end of combat
	end
	ApplyBindings()
	UpdateMicro()
	if IsShown() then QueueRedraw(true) end
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Classic spellbook",
	-- Off until checked in the game; the book itself opens any time with the Open button.
	defaults = {
		enabled = false,
		showAllRanks = false, -- vanilla's default: the highest rank only
	},
	OnEnable = Refresh,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].page = {
	footer = "On: P, Shift-I and the spellbook button open the classic book, in combat too  ·  Open shows it any time",
	sections = {
		{ title = "Classic spellbook", search = "spellbook spell book ranks vanilla classic old pet book drag spells micro button combat", options = {
			{ label = "Classic spellbook", type = "button", text = "Open", onClick = function() GuardedToggle("spell") end,
				tip = "The vanilla spellbook: 12 spells a page with their rank, school tabs, the pet book. Casts, pages and switches tabs in combat. With the page switched on it opens instead of Blizzard's on the spellbook and pet book keys (P, Shift-I) and the spellbook micro button." },
		} },
	},
}

-- The casting button for slot k on the page the layer shows now (for the harness).
local function CurrentButton(k)
	for _, c in ipairs(containers) do
		if c.view and c.frame:IsShown() then
			local top
			for _, pageLayer in ipairs(c.layers) do
				if pageLayer:IsShown() then top = pageLayer end
			end
			return top and top.buttons[k]
		end
	end
	return nil
end

-- Test mode (Classic skins; menu v3, plan 2026-10-19 Task 12): our classic book opens with your spells, as its Open
-- button opens it - when it is closed. Stop closes it only when the test opened it. Asked to close in the lockdown (the
-- harness's fight; in game Test mode ends at PLAYER_REGEN_DISABLED, before it) it stays the test's, so the next Stop
-- closes it. Classic spellbook off, it opens nothing (final review 2026-10-19: opening built the secure casting layer,
-- kept until a reload - off = free); the tab's Off band says it is off.
ns.modules[MODULE_ID].test = (function()
	local running, opened = false, false
	return {
		Start = function()
			running = true
			if not (db and db.enabled) then return end
			if not IsShown() then
				S.testOpening = true
				GuardedToggle("spell")
				S.testOpening = nil
				opened = IsShown()
			end
		end,
		Stop = function()
			running = false
			if opened and IsShown() and not InCombat() then Close() end
			if not (opened and IsShown()) then opened = false end
		end,
		Shown = function() return (running and IsShown()) and true or false end,
	}
end)()

ns.ClassicSpellbook = {
	Toggle = GuardedToggle,
	Open = Guard(Open),
	Close = Guard(function() Close() end),
	IsShown = IsShown,
	NextPage = Guard(function() TurnPage(1) end),
	PrevPage = Guard(function() TurnPage(-1) end),
	SelectLine = Guard(SelectLine),
	SelectBook = Guard(SelectBook),
	SetAllRanks = Guard(SetAllRanks),
	Probe = Guard(Probe),
	-- For docs/harness/spellbook.lua.
	Frame = function() return frame end,
	Casting = function() return layer end,
	Holder = function() return holder end,
	ClosePad = function() return closePad end,
	Containers = function() return containers end,
	Secure = CurrentButton,
	Display = function(k) return display[k] end,
	SideTab = function(i) return sideTabs[i] end,
	BottomTab = function(i) return bottomTabs[i] end,
	Ranks = function() return ui.ranks end,
	Catcher = function() return microOpen end,
	MicroClose = function() return microClose end,
	Binder = function() return binder end,
	Visible = Visible,
	State = function()
		local out = { book = S.book, line = S.lineIndex, page = Page(), pages = MaxPages(), items = {}, note = S.noteKind,
			casting = LayerUp(), live = Live(), dirty = layerDirty, artOk = S.artOk, combat = S.combat }
		for k = 1, PER_PAGE do
			local item = S.shown[k]
			out.items[k] = item and { name = item.name, sub = display[k].sub:GetText(), slot = item.slot, bank = item.bank,
				future = item.future, passive = item.passive } or false
		end
		if frame then
			out.title = ui.title:GetText()
			out.pageText = ui.pageText:GetText()
			out.prevEnabled, out.nextEnabled = out.page > 1, out.page < out.pages
			out.ranksShown = ui.ranks:IsShown()
		end
		return out
	end,
}
