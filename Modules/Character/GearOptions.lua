-- The Gear page (wave 4, docs/mockups/wave4.html "Options"; was "Character panel"): one module, "characterPanel" (its
-- saved settings kept), for everything wave 4 part B draws on Blizzard's frames - Character frame marks
-- (Enhancements.lua, CharacterMarks.lua), the spec stat pane (SpecStats.lua), bag marks (BagMarks.lua) and drop alerts
-- (DropAlerts.lua). Sections by what is styled: Character frame, Bags, Drop alerts. For me's weights stay in For me.
-- 0.99.42: the equipment check of wave 6 (its Equipment box on a ready check or entering an instance) is gone.
-- Spookie's setup: everything on but the Forever-new mark; a fresh install (neutral): every row off.
-- Old keys: "enchants" (the Enchants check) becomes Enchant marks once (false -> Off; on a neutral install where it
-- was on -> Missing, today's marks). weaponBuffs, bestEnchants, bestMode and button have their rows back (the tester's
-- decision, 2026-10-07) after the five the mockup lists; their saved values carry over unchanged.
-- 0.89.5 (plan 2026-10-12 Task 24): the page's switch ("enabled") retires. Every mark, bag mark, drop alert piece (the
-- toast, the chat line, the roll frame star, each sound) and the equipment check (until 0.99.42) is its own switch;
-- the toggle button is its own row. What did nothing while the switch was off goes off (the split below the module's
-- registration).

local _, ns = ...

local MODULE_ID = "characterPanel"
local Guard = ns.Guard("gear")
local Style = ns.Style
local issecretvalue = issecretvalue or function() return false end

local db

-- What a row's look rows wait for: the Character frame's item level, any bag mark (the bags' number font reaches the
-- numbers only while one draws), any drop alert piece (DropAlerts.lua Alerts.AnyOn).
local function CharLevelOn(settings) return settings.charItemLevel ~= nil and settings.charItemLevel ~= "off" end
local function BagMarksOn(settings) return (settings.bagItemLevel or settings.bagUpgrade or settings.bagStars or settings.bagForeverNew) and true or false end
local function BagLevelOn(settings) return settings.bagItemLevel and true or false end
local function AlertsOn(settings) return ns.DropAlerts and ns.DropAlerts.AnyOn and ns.DropAlerts.AnyOn(settings) or false end
local function RankOn(settings) return (settings.enchantMarks ~= "off" or settings.bestEnchants) and true or false end

local function Migrate(settings)
	-- 0.94.0: "Alert for" lost its third choice, which alerted for the same items as "wanted" (a Split copy cannot
	-- rewrite a key in place).
	if settings.alertFor == "backups" then settings.alertFor = "wanted" end
	if settings.gearMigrated then return end
	settings.gearMigrated = true
	if settings.enchants == false then
		settings.enchantMarks = "off"
	elseif settings.enchants == true and settings.enchantMarks == "off" then
		settings.enchantMarks = "missing"
	end
	settings.enchants = nil
end

local PARTS = { "CharacterEnchants", "CharacterMarks", "BagMarks", "DropAlerts", "SpecStats" }

local function Refresh(settings)
	db = settings
	Migrate(settings)
	for _, name in ipairs(PARTS) do
		local part = ns[name]
		if part and part.Refresh then Guard(part.Refresh)(settings) end
	end
	-- BiS stars, upgrade arrows and drop alerts are users of the gear engine (GearData.lua).
	if ns.GearEngineRefresh then ns.GearEngineRefresh() end
end

local DEFAULTS = {
	-- Character frame
	charItemLevel = "inside", -- "inside" / "beside" / "off"
	enchantMarks = "all",     -- "missing" / "all" / "off"
	charStars = true,
	stonesAndOils = false,
	specStats = true,
	weaponBuffs = true,       -- poisons, imbues (and stones and oils) in the enchant marks
	bestEnchants = true,      -- the slot tooltip's best enchants
	bestMode = "pve",         -- "pve" / "pvp": what the enchants are ranked for
	button = true,            -- the toggle beside the stat pane's arrow
	shown = true,             -- the toggle's state: every mark on the Character frame shown
	-- Text fonts (0.87.28): the character frame's item level, and every number on a bag item (item level and stack
	-- count); Default 14 is NumberFontNormal's own (NumberFont_Outline_Med, ARIALN 14)
	charLevelFont = "blizzard",
	charLevelSize = 14,
	charLevelOutline = "default",
	charLevelX = 0,
	charLevelY = 0,
	bagFont = "blizzard",
	bagFontSize = 14,
	bagFontOutline = "default",
	bagLevelX = 0,
	bagLevelY = 0,
	-- Bags
	bagItemLevel = true,
	bagUpgrade = true,
	bagStars = true,
	bagForeverNew = false,
	-- Drop alerts
	alertFor = "wanted",      -- "bis" / "wanted" (BiS and backups); an older "backups" reads as "wanted"
	alertToast = true,
	alertChat = true,
	alertRollStar = true,
	soundRoll = "RAID_WARNING",
	soundDrop = "UI_EPICLOOT_TOAST",
	soundOwn = "none",
}

-- Each switch's off value: what the page's switch off made of it (0.89.5's split), and a fresh install's (neutral).
local GATED = {
	charItemLevel = "off", enchantMarks = "off", weaponBuffs = false, stonesAndOils = false, charStars = false, specStats = false,
	bestEnchants = false, button = false,
	bagItemLevel = false, bagUpgrade = false, bagStars = false, bagForeverNew = false,
	alertToast = false, alertChat = false, alertRollStar = false, soundRoll = "none", soundDrop = "none", soundOwn = "none",
}
local NEUTRAL = {}
for key, value in pairs(GATED) do NEUTRAL[key] = value end

ns.RegisterModule(MODULE_ID, {
	group = "Gear",
	title = "Gear",
	neutral = NEUTRAL,
	defaults = DEFAULTS,
	OnEnable = Refresh,
	Refresh = Refresh,
})

-- 0.89.5 (plan 2026-10-12 Task 24): the page's switch retires. Each row the switch held keeps what it showed: with the
-- switch off it goes off (GATED), with it on it stays as it was. The toggle's state ("shown") is not gated: every
-- mark it hides is off already, and gated it would hide the marks a player turns on later, with the button off.
-- Before the split, the switched keys per base: Spookie's defaults, Off's (every one off; Stones and oils and the
-- sounds from the defaults and neutral) and Quality of life's (the shipped preset's 0.89.4 difference over Off's).
-- The equipment check's two switches (equipReady, equipEntering) were gated too until 0.99.42 retired the check: the
-- split below resets every equip key afterwards, so they are left out here.
local OLD_SPOOKIE = {
	charItemLevel = "inside", enchantMarks = "all", weaponBuffs = true, stonesAndOils = false, charStars = true, specStats = true,
	bestEnchants = true, button = true,
	bagItemLevel = true, bagUpgrade = true, bagStars = true, bagForeverNew = false,
	alertToast = true, alertChat = true, alertRollStar = true, soundRoll = "RAID_WARNING", soundDrop = "UI_EPICLOOT_TOAST", soundOwn = "none",
}
local OLD_NEUTRAL = {
	charItemLevel = "off", enchantMarks = "off", weaponBuffs = false, stonesAndOils = false, charStars = false, specStats = false,
	bestEnchants = false, button = false,
	bagItemLevel = false, bagUpgrade = false, bagStars = false, bagForeverNew = false,
	alertToast = false, alertChat = false, alertRollStar = false, soundRoll = "none", soundDrop = "none", soundOwn = "none",
}
local OLD_QOL = {
	charItemLevel = "inside", enchantMarks = "all", weaponBuffs = true, stonesAndOils = false, charStars = true, specStats = true,
	bestEnchants = true, button = true,
	bagItemLevel = true, bagUpgrade = true, bagStars = true, bagForeverNew = true,
	alertToast = true, alertChat = true, alertRollStar = true, soundRoll = "none", soundDrop = "none", soundOwn = "UI_EPICLOOT_TOAST",
}
ns.Migrations.Split({ id = "gearRowsSplit", ver = "0.89.5", module = MODULE_ID, master = "enabled", retire = true,
	masterDefaults = { spookie = true, neutral = false, qol = true },
	gated = GATED, oldDefaults = { spookie = OLD_SPOOKIE, neutral = OLD_NEUTRAL, qol = OLD_QOL } })

-- 0.99.42 (the user did not want its Equipment box): the equipment check is gone - its frame on a ready check and on
-- entering a dungeon or raid, its Gear rows (Ready check, Entering an instance, Show, Enchants, Snapshot) and its
-- feature tile. Its saved settings and each character's snapshots go.
ns.Migrations.Split({ id = "equipCheckRetired", ver = "0.99.42", module = MODULE_ID,
	reset = { "equipReady", "equipEntering", "equipShow", "equipEnchants", "equipSnapshots" } })

local function LevelFonts()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = "blizzard", label = "Default" })
	return fonts
end

-- A text's font from three settings (prefix "charLevel": Font, Size, Outline; prefix "bagFont": "", Size, Outline):
-- set again only when the choice changed. Untouched (Default, 14, Default) the string keeps Blizzard's font object.
function ns.GearTextFont(fs, settings, font, size, outline)
	local f, s, o = settings[font], tonumber(settings[size]) or 14, settings[outline]
	local key = tostring(f) .. ":" .. s .. ":" .. tostring(o)
	if fs.spookieGearFont == key then return end
	local was = fs.spookieGearFont
	fs.spookieGearFont = key
	if f == "blizzard" and s == 14 and o == "default" and not was then return end
	Style.ApplyFont(fs, f, s, Style.Flags(o))
end

local function Sounds() return ns.DropAlerts and ns.DropAlerts.SOUNDS or { { value = "none", label = "None" } } end
local function Play(key) return function() if ns.DropAlerts and db then ns.DropAlerts.PlaySound(db[key]) end end end
local function Test(kind) return function() if ns.DropAlerts and db and AlertsOn(db) then ns.DropAlerts.Test(kind) end end end
local function NoLists() return ns.Gear and not ns.Gear.HasLists() and "No BiS list yet" or nil end

ns.modules[MODULE_ID].page = {
	search = "character panel item level ilvl bis best in slot star wishlist upgrade arrow bags bank loot roll drop alert toast enchant weapon spec stats weights",
	footer = "Right-click a row for its default  \194\183  BiS lists live in For me: its list dropdown and a slot's right-click",
	sections = {
		{ title = "Character frame", side = true, rows = {
			{ "charItemLevel" }, { "charLevelFont" }, { "charLevelX", "charLevelY" }, { "enchantMarks" }, { "charStars" }, { "stonesAndOils" }, { "specStats" },
			{ "weaponBuffs" }, { "bestEnchants" }, { "bestMode" }, { "button" },
		}, options = {
			{ key = "charItemLevel", label = "Item level", type = "choice",
				choices = { { value = "inside", label = "Inside" }, { value = "beside", label = "Beside" }, { value = "off", label = "Off" } },
				tip = "Each worn item's level in its quality color: inside the slot at its foot, or beside it toward the model." },
			{ key = "charLevelFont", label = "Item level font", type = "select", width = 120, choices = LevelFonts, enabledIf = CharLevelOn,
				tip = "The item level on the Character frame. Default: the game's number font.",
				with = {
					{ key = "charLevelSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, enabledIf = CharLevelOn },
					{ key = "charLevelOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, enabledIf = CharLevelOn },
				} },
			{ key = "charLevelX", label = "Item level X", type = "slider", min = -20, max = 20, step = 1, enabledIf = CharLevelOn },
			{ key = "charLevelY", label = "Item level Y", type = "slider", min = -20, max = 20, step = 1, enabledIf = CharLevelOn },
			{ key = "enchantMarks", label = "Enchant marks", type = "choice",
				choices = { { value = "missing", label = "Missing" }, { value = "all", label = "All" }, { value = "off", label = "Off" } },
				tip = "The slot's top right corner. Missing: a caution where an enchant you could get is missing. All: also a green dot when yours is the best within reach, a yellow one when a better one is." },
			{ key = "charStars", label = "BiS stars", type = "check",
				tip = "A gold star on a slot when you wear its BiS pick (or a wishlist item), a silver one for a backup." },
			{ key = "stonesAndOils", label = "Stones and oils", type = "check",
				enabledIf = function(settings) return settings.enchantMarks ~= "off" and settings.weaponBuffs ~= false end,
				tip = "Mark weapons without a sharpening stone, weightstone or oil from level 20 (rogues' poisons and shamans' imbues are marked with Weapon buffs)." },
			{ key = "specStats", label = "Spec stats", type = "check",
				tip = "A dropdown under the stat list: Game stats or your talent tree - only what it weighs, each with its worth in your main stat." },
			{ key = "weaponBuffs", label = "Weapon buffs", type = "check",
				enabledIf = function(settings) return settings.enchantMarks ~= "off" end,
				tip = "The enchant mark also counts a missing weapon buff: a rogue's poison from level 20, a shaman's imbue from 10 (and a stone or oil with Stones and oils)." },
			{ key = "bestEnchants", label = "Best enchants", type = "check",
				tip = "A worn slot's tooltip names the best enchant within your reach and a budget one, when yours is missing or a better one is." },
			{ key = "bestMode", label = "Rank enchants for", type = "choice", enabledIf = RankOn,
				choices = { { value = "pve", label = "PvE" }, { value = "pvp", label = "PvP" } },
				tip = "What the enchant dots and the best enchants weigh: your talent tree's PvE weights, or its PvP weights (more Stamina and resistances)." },
			{ key = "button", label = "Toggle button", type = "check",
				tip = "A small square button beside the stat pane's arrow on the Character frame: it shows and hides every mark there." },
		} },
		{ title = "Bags", rows = {
			{ "bagItemLevel" }, { "bagFont" }, { "bagLevelX", "bagLevelY" }, { "bagUpgrade" }, { "bagStars" }, { "bagForeverNew" },
		}, options = {
			{ key = "bagItemLevel", label = "Item level", type = "check",
				tip = "Gear in your bags and bank shows its item level in its quality color, bottom right." },
			{ key = "bagFont", label = "Number font", type = "select", width = 120, choices = LevelFonts, enabledIf = BagMarksOn,
				tip = "Every number on an item in your bags and bank: the item level and the stack count (ammo, water, reagents). Default: the game's number font.",
				with = {
					{ key = "bagFontSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5, enabledIf = BagMarksOn },
					{ key = "bagFontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, enabledIf = BagMarksOn },
				} },
			{ key = "bagLevelX", label = "Item level X", type = "slider", min = -20, max = 20, step = 1, enabledIf = BagLevelOn },
			{ key = "bagLevelY", label = "Item level Y", type = "slider", min = -20, max = 20, step = 1, enabledIf = BagLevelOn },
			{ key = "bagUpgrade", label = "Upgrade arrow", type = "check",
				tip = "For me's green arrow on an upgrade for your talent tree (gray when it needs a higher level); its tooltip says by how much." },
			{ key = "bagStars", label = "BiS stars", type = "check",
				tip = "Gold: a BiS pick or a wishlist item. Silver: a backup." },
			{ key = "bagForeverNew", label = "Forever-new items", type = "check",
				tip = "A small dot on items Forever added to the game." },
		} },
		{ title = "Drop alerts", rows = {
			{ "alertFor" }, { "alertToast" }, { "alertChat" }, { "alertRollStar" }, { "soundRoll" }, { "soundDrop" }, { "soundOwn" }, { "Test" },
		}, options = {
			-- Two choices: Gear.Wanted knows only "bis" and everything else ("backups" and "wanted" were the same set since
			-- 2026-10-07). The six rows below are the alerts' own switches; this one greys while none of them is on.
			{ key = "alertFor", label = "Alert for", type = "choice", note = NoLists, enabledIf = AlertsOn, hint = "No alert on",
				choices = { { value = "bis", label = "BiS" }, { value = "wanted", label = "BiS and backups" } },
				tip = "Which items of your active BiS list alert you. BiS: the gold ones - BiS picks and your Dungeon loot wishlist. BiS and backups: the silver backups too." },
			{ key = "alertToast", label = "Toast", type = "check",
				tip = "A loot toast above Blizzard's alerts for 5 seconds (held while the pointer is on it). Click: the item in For me; right-click: dismiss." },
			{ key = "alertChat", label = "Chat line", type = "check",
				tip = "One line in the loot color: what dropped and what it is to you." },
			{ key = "alertRollStar", label = "Roll frame star", type = "check",
				tip = "A star on Blizzard's roll frame when the item is on your list." },
			{ key = "soundRoll", label = "Roll sound", type = "select", width = 140, choices = Sounds,
				preview = Play("soundRoll"), note = "Master channel", tip = "Played when a wanted item is up for a roll." },
			{ key = "soundDrop", label = "Drop sound", type = "select", width = 140, choices = Sounds,
				preview = Play("soundDrop"), tip = "Played when a wanted item drops." },
			{ key = "soundOwn", label = "Own loot sound", type = "select", width = 140, choices = Sounds,
				preview = Play("soundOwn"), tip = "Played when a wanted item lands in your bags." },
			{ label = "Test", type = "button", text = "Roll", onClick = Test("roll"), enabledIf = AlertsOn,
				tip = "A fake event through the same path with your first BiS item: the toast, the chat line (test) and the sound. Roll also shows a roll frame with its star.",
				with = {
					{ label = "", type = "button", text = "Dropped", onClick = Test("drop"), enabledIf = AlertsOn },
					{ label = "", type = "button", text = "Yours", onClick = Test("own"), enabledIf = AlertsOn },
				} },
		} },
	},
}

--------------------------------------------------------------------------------
-- The pages' previews (menu v3, plan 2026-10-19 Task 12; drawn without Test mode since 0.97.9). The Character panel and
-- the bags are Blizzard's windows: opened by the player, never from addon code (rulebook), so the strip draws a piece
-- of each as this client draws it, on frames of our own with Blizzard's own art, and each mark with its own drawing
-- code as the rows say (CharacterMarks.lua, Enhancements.lua, BagMarks.lua); redrawn in place as the rows change (a
-- scene of its own: Panel calls its Update). Test mode adds what only happens now and then: a new item's glow in the
-- bag. For me's drop alert is the alert's own test path (DropAlerts.lua Alerts.Test). Nothing is written.
--   * Character panel (Camelot/PaperDollFrame.xml): the top of the paper doll's left pane - the race background
--     (DressUpBackground-<race> 1 and 2, the model scene's top quads, UI-Character-Info-RaceBG-Overlay over them), the
--     first two slots of the left column at x 24 and of the right column at x -20 from the pane's edges, 6 apart, each
--     an item button (37) on its UI-Character-Info-GearSlot frame, and the weapon row between them: main hand, an empty
--     off hand and the ranged slot 6 apart, the main hand's centre 40 left of the middle (60 with the ammo slot, 27 on
--     UI-Character-Info-GearSlotSmall, 19 right of the ranged slot, for a character that uses ammo).
--   * Bags (Mainline/ContainerFrame.xml, ContainerFrameTemplate): the backpack's frame, 178 wide (CONTAINER_WIDTH),
--     two rows of four item buttons 5 apart laid from the bottom right (-7, 9), 48 over them for the title and its attic;
--     the metal frame of HeldBagLayout (NineSliceLayouts.lua), the round portrait (Inv_misc_bag_08, 36 at -4, 1 in
--     TempPortraitAlphaMask), "Backpack" in GameFontNormal, the close button's art (RedButton-Exit, 28 at TOPRIGHT 0, 3)
--     on PANEL_BACKGROUND_COLOR. Each item button as ItemButton draws it: the icon, UI-Quickslot2 around it, the quality
--     border (WhiteIconFrame), a stack's count in NumberFontNormal at -5, 2. Hovering an item shows its tooltip (with
--     Owned's count lines) at any time: it is the real item's tooltip, on our own button.
--------------------------------------------------------------------------------

-- The Character panel: six items in the paper doll's slots - the left column's Head and Chest, the right column's Hands
-- and Legs (their item level beside: right of a left slot, left of a right one), the main hand and the ranged weapon
-- (above them). { column, row (1, 2) or weapon (1 main hand, 3 ranged), icon, level, quality, enchant ("missing" /
-- "best" / "better" / nil), star ("gold" / "silver" / nil) }
local GEAR = {
	{ column = "left", row = 1, icon = "INV_Helmet_08", level = 45, quality = 3, enchant = "missing", star = "gold" },
	{ column = "left", row = 2, icon = "INV_Chest_Chain_05", level = 48, quality = 2, enchant = "best" },
	{ column = "right", row = 1, icon = "INV_Gauntlets_04", level = 42, quality = 3, enchant = "better", star = "silver" },
	{ column = "right", row = 2, icon = "INV_Pants_03", level = 46, quality = 2, enchant = "missing" },
	{ column = "weapon", weapon = 1, icon = "INV_Sword_04", level = 50, quality = 4, enchant = "best", star = "gold" },
	{ column = "weapon", weapon = 3, icon = "INV_Weapon_Bow_02", level = 44, quality = 3, star = "silver" },
}
-- The bags: six of the Deadmines' items and two that never get a mark (not gear), as a bag of four columns.
-- { itemID (its tooltip, with Owned's count lines), level, quality, star, upgrade ("now" / "later"), new, count }
local BAG = {
	{ id = 5191, level = 24, quality = 3, upgrade = "now", star = "gold" }, -- Cruel Barb
	{ id = 10399, level = 22, quality = 3, star = "silver" },               -- Blackened Defias Armor
	{ id = 7230, level = 24, quality = 3, upgrade = "later" },              -- Smite's Mighty Hammer
	{ id = 10401, level = 19, quality = 3, new = true },                    -- Blackened Defias Gloves
	{ id = 10402, level = 20, quality = 3, looted = true },                 -- Blackened Defias Boots (Test mode: just looted)
	{ id = 5192, level = 20, quality = 3, upgrade = "now" },                -- Thief's Blade
	{ id = 2589, count = 20 },                                              -- Linen Cloth
	{ id = 6948 },                                                          -- Hearthstone
}
local STRIP, BAG_STRIP, SLOT = 120, 150, 37
local PANE_W, PANE_H, PANE_EDGE_L, PANE_EDGE_R, PANE_TOP, SLOT_GAP = 330, 104, 24, 20, 12, 6
local BAG_W, BAG_COLUMNS, BAG_SPACING, BAG_RIGHT, BAG_BOTTOM, BAG_ATTIC = 178, 4, 5, 7, 9, 48
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local OFF_HAND_EMPTY = "Interface\\Paperdoll\\UI-PaperDoll-Slot-SecondaryHand"
local NEW_GLOW = { [0] = "bags-glow-white", "bags-glow-white", "bags-glow-green", "bags-glow-blue", "bags-glow-purple", "bags-glow-orange" }

-- An atlas on a texture when this client has it (C_Texture.GetAtlasInfo; every one here is in Forever's own XML).
local function Atlas(texture, name, useSize)
	if not (C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)) then return false end
	texture:SetAtlas(name, useSize and true or false)
	return true
end

-- One of our own item buttons ("own" in the names: docs/harness/wave4b.lua checks that this folder writes no field on a
-- Blizzard button), drawn as the ItemButton intrinsic draws one (Blizzard_ItemButton/Shared/ItemButtonTemplate.xml):
-- the icon (BORDER), UI-Quickslot2 around it (its normal texture, 64 at 0, -1), Blizzard's white icon frame tinted by
-- quality (as IconBorder is), a count in NumberFontNormal at -5, 2. size: 37, or the ammo slot's 27.
local function StandInButton(parent, size)
	size = size or SLOT
	local own = CreateFrame("Button", nil, parent)
	own:SetSize(size, size)
	own.icon = own:CreateTexture(nil, "BORDER")
	own.icon:SetAllPoints()
	own.frameArt = own:CreateTexture(nil, "ARTWORK", nil, -1)
	own.frameArt:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	own.frameArt:SetSize(size * 64 / SLOT, size * 64 / SLOT)
	own.frameArt:SetPoint("CENTER", 0, -1)
	own.border = own:CreateTexture(nil, "OVERLAY")
	own.border:SetAllPoints()
	own.border:SetTexture("Interface\\Common\\WhiteIconFrame")
	own.count = own:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	own.count:SetPoint("BOTTOMRIGHT", -5, 2)
	return own
end

local function Quality(own, quality)
	if quality and quality >= 2 and C_Item.GetItemQualityColor then
		local r, g, b = C_Item.GetItemQualityColor(quality)
		if type(r) == "number" then own.border:SetVertexColor(r, g, b) own.border:Show() return end
	end
	own.border:Hide()
end

-- Every frame each scene was built on (the options window's strip; the harness may build one of its own): the visible
-- ones are the stand-ins on screen.
local gearHolders = setmetatable({}, { __mode = "k" })
local bagHolders = setmetatable({}, { __mode = "k" })
local testing = { panel = false, bags = false, drops = false }

-- The player's race background (SetPaperDollBackground: DressUpTexturePath, "Orc" when the race is not known).
local function RaceBackground()
	local ok, _, file = pcall(UnitRace, "player")
	if not ok or type(file) ~= "string" or issecretvalue(file) or file == "" then file = "Orc" end
	return "Interface\\DressUpFrame\\DressUpBackground-" .. file
end

-- A paper doll slot: the item button on its gear slot frame (PaperDollItemSlotButtonTemplate's BorderFrame art).
local function DollSlot(pane, small)
	local own = StandInButton(pane, small and 27 or SLOT)
	own:EnableMouse(false)
	own.slotArt = own:CreateTexture(nil, "BACKGROUND", nil, -8)
	own.slotArt:SetPoint("CENTER")
	if not Atlas(own.slotArt, small and "UI-Character-Info-GearSlotSmall" or "UI-Character-Info-GearSlot", true) then own.slotArt:Hide() end
	return own
end

local function UsesAmmo()
	if type(UnitUsesAmmo) ~= "function" then return false end
	local ok, uses = pcall(UnitUsesAmmo, "player")
	return ok and uses == true
end

local function BuildGear(frame)
	gearHolders[frame] = true
	local pane = CreateFrame("Frame", nil, frame)
	pane:SetSize(PANE_W, PANE_H)
	pane:SetPoint("CENTER", frame, "CENTER", 0, 0)
	frame.doll = pane
	-- The model scene's top two quads, cut to the pane's height (their texture coordinates from the top), and the
	-- overlay that darkens them.
	local race = RaceBackground()
	local bottom = 0.0392 + 0.9608 * PANE_H / 231
	pane.bgLeft = pane:CreateTexture(nil, "BACKGROUND")
	pane.bgLeft:SetPoint("TOPLEFT")
	pane.bgLeft:SetPoint("BOTTOMRIGHT", -80, 0)
	pane.bgLeft:SetTexture(race .. "1")
	pane.bgLeft:SetTexCoord(0.171875, 1, 0.0392, bottom)
	pane.bgRight = pane:CreateTexture(nil, "BACKGROUND")
	pane.bgRight:SetPoint("TOPRIGHT")
	pane.bgRight:SetPoint("BOTTOMLEFT", pane, "BOTTOMRIGHT", -80, 0)
	pane.bgRight:SetTexture(race .. "2")
	pane.bgRight:SetTexCoord(0, 0.296875, 0.0392, bottom)
	pane.overlay = pane:CreateTexture(nil, "BORDER")
	pane.overlay:SetAllPoints()
	if not Atlas(pane.overlay, "UI-Character-Info-RaceBG-Overlay") then pane.overlay:Hide() end
	-- The weapon row: main hand (its centre 40 left of the middle, 60 with the ammo slot), off hand, ranged.
	local ammo = UsesAmmo()
	local weaponY = -(PANE_TOP + SLOT + SLOT_GAP)
	local weapons = {}
	for index = 1, 3 do
		weapons[index] = { x = (ammo and -60 or -40) - SLOT / 2 + (index - 1) * (SLOT + SLOT_GAP), y = weaponY }
	end
	frame.gear = {}
	for index, spec in ipairs(GEAR) do
		local own = DollSlot(pane)
		local rowY = -(PANE_TOP + ((spec.row or 1) - 1) * (SLOT + SLOT_GAP))
		if spec.column == "left" then own:SetPoint("TOPLEFT", pane, "TOPLEFT", PANE_EDGE_L, rowY)
		elseif spec.column == "right" then own:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -PANE_EDGE_R, rowY)
		else own:SetPoint("TOPLEFT", pane, "TOP", weapons[spec.weapon].x, weapons[spec.weapon].y) end
		own.icon:SetTexture("Interface\\Icons\\" .. spec.icon)
		frame.gear[index] = own
	end
	-- The empty off hand: the slot's own empty art (GetInventorySlotInfo), no border.
	local offHand = DollSlot(pane)
	offHand:SetPoint("TOPLEFT", pane, "TOP", weapons[2].x, weapons[2].y)
	local okSlot, _, empty = pcall(GetInventorySlotInfo, "SECONDARYHANDSLOT")
	offHand.icon:SetTexture((okSlot and type(empty) ~= "nil" and not issecretvalue(empty) and empty) or OFF_HAND_EMPTY)
	offHand.border:Hide()
	frame.offHand = offHand
	if ammo then
		local quiver = DollSlot(pane, true)
		quiver:SetPoint("LEFT", frame.gear[6], "RIGHT", 19, 0)
		quiver.icon:SetTexture("Interface\\Icons\\INV_Ammo_Arrow_02")
		quiver.border:Hide()
		quiver.count:SetText("200")
		frame.ammo = quiver
	end
end

local function DrawGear(frame)
	if not frame.gear then return end
	for index, spec in ipairs(GEAR) do
		local own = frame.gear[index]
		Quality(own, spec.quality)
		if ns.CharacterMarks and ns.CharacterMarks.DrawStandIn then ns.CharacterMarks.DrawStandIn(own, spec.column, spec) end
		if ns.CharacterEnchants and ns.CharacterEnchants.DrawStandIn then ns.CharacterEnchants.DrawStandIn(own, spec.enchant) end
	end
end

local function BagTip(own)
	GameTooltip:SetOwner(own, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(own.itemID) -- Owned.lua's post-call adds the counts (and Tooltips.lua the IDs)
	GameTooltip:Show()
end

-- Test mode's just-looted item: Blizzard's new item glow of its quality (NEW_ITEM_ATLAS_BY_QUALITY), its flash and its
-- 0.5 s pulse (ContainerFrameItemButtonTemplate's flashAnim and newitemglowAnim: C-side animation groups); with Reduce
-- motion the glow stands still.
local function NewGlow(own, on)
	local glow = own.newGlow
	if not glow then return end
	if not on then
		if own.glowPulse then own.glowPulse:Stop() end
		glow:Hide()
		return
	end
	glow:Show()
	if ns.Motion and ns.Motion.reduced or not own.glowPulse then
		if own.glowPulse then own.glowPulse:Stop() end
		glow:SetAlpha(1)
	elseif not own.glowPulse:IsPlaying() then
		own.glowPulse:Play()
	end
end

local function BuildBag(frame)
	bagHolders[frame] = true
	local rows = math.ceil(#BAG / BAG_COLUMNS)
	local height = rows * SLOT + (rows - 1) * BAG_SPACING + BAG_BOTTOM + BAG_ATTIC
	local bag = CreateFrame("Frame", nil, frame)
	bag:SetSize(BAG_W, height)
	-- the metal frame reaches 16 over the top (its portrait corner) and 3 under the bottom: centred on all of it
	bag:SetPoint("CENTER", frame, "CENTER", 0, -6.5)
	frame.bagFrame = bag
	local metal = CreateFrame("Frame", nil, bag)
	metal:SetAllPoints()
	metal:SetFrameLevel(bag:GetFrameLevel() + 8)
	local layout = NineSliceUtil and NineSliceUtil.ApplyLayoutByName and C_Texture.GetAtlasInfo
		and C_Texture.GetAtlasInfo("UI-Frame-Metal-CornerTopRight") and true or false
	if layout then layout = pcall(NineSliceUtil.ApplyLayoutByName, metal, "HeldBagLayout") end
	bag.bg = bag:CreateTexture(nil, "BACKGROUND")
	bag.bg:SetPoint("TOPLEFT", 2, layout and -20 or 0)
	bag.bg:SetPoint("BOTTOMRIGHT", -2, 3)
	local r, g, b = 0.122, 0.118, 0.129 -- PANEL_BACKGROUND_COLOR_CODE ff1f1e21
	if type(PANEL_BACKGROUND_COLOR) == "table" and PANEL_BACKGROUND_COLOR.GetRGB then
		local ok, pr, pg, pb = pcall(PANEL_BACKGROUND_COLOR.GetRGB, PANEL_BACKGROUND_COLOR)
		if ok and type(pr) == "number" then r, g, b = pr, pg, pb end
	end
	bag.bg:SetColorTexture(r, g, b, 1)
	-- The portrait under the metal's round corner, in its circle mask.
	local portrait = CreateFrame("Frame", nil, bag)
	portrait:SetFrameLevel(bag:GetFrameLevel() + 6)
	portrait:SetSize(36, 36)
	portrait:SetPoint("TOPLEFT", bag, "TOPLEFT", -4, 1)
	portrait.icon = portrait:CreateTexture(nil, "ARTWORK")
	portrait.icon:SetAllPoints()
	portrait.icon:SetTexture("Interface\\Icons\\Inv_misc_bag_08")
	local mask = portrait:CreateMaskTexture()
	mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetPoint("TOPLEFT", portrait.icon, "TOPLEFT", 2, 0)
	mask:SetPoint("BOTTOMRIGHT", portrait.icon, "BOTTOMRIGHT", -2, 4)
	portrait.icon:AddMaskTexture(mask)
	bag.portrait = portrait
	-- The title over the metal (TitleContainer from x 35 to -24, the text 5 under its top) and the close button's art.
	bag.title = metal:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	bag.title:SetPoint("TOP", bag, "TOPLEFT", (35 + BAG_W - 24) / 2, -6)
	bag.title:SetWidth(BAG_W - 24 - 35)
	bag.title:SetWordWrap(false)
	bag.title:SetText(type(BAG_NAME_BACKPACK) == "string" and not issecretvalue(BAG_NAME_BACKPACK) and BAG_NAME_BACKPACK or "Backpack")
	bag.close = metal:CreateTexture(nil, "OVERLAY")
	bag.close:SetSize(28, 28)
	bag.close:SetPoint("TOPRIGHT", bag, "TOPRIGHT", 0, 3)
	if not Atlas(bag.close, "RedButton-Exit") then bag.close:Hide() end
	frame.bag = {}
	for index, spec in ipairs(BAG) do
		local own = StandInButton(bag)
		own:SetFrameLevel(bag:GetFrameLevel() + 4)
		local column, row = (index - 1) % BAG_COLUMNS, math.floor((index - 1) / BAG_COLUMNS)
		own:SetPoint("BOTTOMRIGHT", bag, "BOTTOMRIGHT", -BAG_RIGHT - (BAG_COLUMNS - 1 - column) * (SLOT + BAG_SPACING),
			BAG_BOTTOM + (rows - 1 - row) * (SLOT + BAG_SPACING))
		own.itemID = spec.id
		own.icon:SetTexture(C_Item.GetItemIconByID(spec.id) or QUESTION)
		own:SetScript("OnEnter", Guard(BagTip))
		own:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
		if spec.looted then
			own.newGlow = own:CreateTexture(nil, "OVERLAY", nil, 2)
			own.newGlow:SetPoint("CENTER")
			own.newGlow:SetBlendMode("ADD")
			if not Atlas(own.newGlow, NEW_GLOW[spec.quality or 1] or "bags-glow-white", true) then own.newGlow:SetSize(SLOT, SLOT) end
			own.newGlow:Hide()
			local pulse = own:CreateAnimationGroup()
			pulse:SetLooping("REPEAT")
			local down = pulse:CreateAnimation("Alpha")
			down:SetTarget(own.newGlow)
			down:SetFromAlpha(1)
			down:SetToAlpha(0.2)
			down:SetDuration(0.5)
			down:SetOrder(1)
			local up = pulse:CreateAnimation("Alpha")
			up:SetTarget(own.newGlow)
			up:SetFromAlpha(0.2)
			up:SetToAlpha(1)
			up:SetDuration(0.5)
			up:SetOrder(2)
			own.glowPulse = pulse
		end
		frame.bag[index] = own
	end
end

local function DrawBag(frame)
	if not frame.bag then return end
	for index, spec in ipairs(BAG) do
		local own = frame.bag[index]
		Quality(own, spec.quality)
		own.count:SetText(spec.count and tostring(spec.count) or "")
		if ns.BagMarks and ns.BagMarks.DrawStandIn then ns.BagMarks.DrawStandIn(own, spec) end
		-- a stack's count takes the bags' number font, as on a real bag item while a mark is on (BagMarks.lua Draw)
		if spec.count and db and ns.BagMarks and ns.BagMarks.AnyOn() and ns.GearTextFont then
			ns.GearTextFont(own.count, db, "bagFont", "bagFontSize", "bagFontOutline")
		end
		if spec.looted then NewGlow(own, testing.bags) end
	end
end

local function AnyVisible(holders)
	for frame in pairs(holders) do if frame:IsVisible() then return true end end
	return false
end
-- The stand-in buttons of a visible strip, else of any built one (read only, for the harness).
local function ButtonsOf(holders, field)
	local pick
	for frame in pairs(holders) do
		if frame:IsVisible() then return frame[field] end
		pick = pick or frame[field]
	end
	return pick
end

-- Drawn on the page without Test mode (0.97.9: testOnly retired here, the user's wish of 2026-10-21).
ns.modules[MODULE_ID].page.preview = {
	height = STRIP, default = "gear",
	scenes = { gear = { Build = Guard(BuildGear), Update = Guard(DrawGear) } },
}
-- Bags and tooltips > Bags shows the strip of its tab's source, the bank module: Bank.lua's page takes this one.
ns.GearStandIns = {
	BagsPreview = { height = BAG_STRIP, default = "bag",
		scenes = { bag = { Build = Guard(BuildBag), Update = Guard(DrawBag) } } },
	Gear = function() return ButtonsOf(gearHolders, "gear") end,
	Bag = function() return ButtonsOf(bagHolders, "bag") end,
	-- the pieces of the visible (else any built) strip: { doll, offHand, ammo } and { bagFrame } (the harness)
	Doll = function()
		for frame in pairs(gearHolders) do if frame:IsVisible() then return frame end end
		return next(gearHolders)
	end,
	BagFrame = function()
		for frame in pairs(bagHolders) do if frame:IsVisible() then return frame end end
		return next(bagHolders)
	end,
	Glowing = function()
		for frame in pairs(bagHolders) do
			for _, own in ipairs(frame.bag or {}) do
				if own.newGlow and own.newGlow:IsShown() and frame:IsVisible() then return own end
			end
		end
		return nil
	end,
}

-- For me's drop alert: the toast, the chat line and the sound once at Start, through the alert's own test path (your
-- first BiS item, else its sample) as Gear's Test > Dropped does, each as its row says; the toast stays while the test
-- runs (its hold let go of: DropAlerts.lua Alerts.Hold) and Stop takes it away.
-- The Character panel's and the bags' strips draw without Test mode (above); their tests say the stand-ins are on
-- screen, and the bags' one makes its just-looted item glow as long as it runs.
local function GlowAll(on)
	for frame in pairs(bagHolders) do
		for index, spec in ipairs(BAG) do
			if spec.looted and frame.bag and frame.bag[index] then NewGlow(frame.bag[index], on) end
		end
	end
end
local dropToast
ns.modules[MODULE_ID].tests = {
	panel = {
		Start = function() testing.panel = true end,
		Stop = function() testing.panel = false end,
		Shown = function() return testing.panel and AnyVisible(gearHolders) end,
	},
	bags = {
		Start = function()
			testing.bags = true
			GlowAll(true)
		end,
		Stop = function()
			testing.bags = false
			GlowAll(false)
		end,
		Shown = function() return testing.bags and AnyVisible(bagHolders) end,
	},
	drops = {
		Start = function()
			testing.drops = true
			dropToast = nil
			if not (ns.DropAlerts and db) then return end
			-- the chat line and the sound once a Test mode session; the toast at every start (after a fight too)
			local once = not (ns.Panel and ns.Panel.TestOnce) or ns.Panel.TestOnce("drops")
			local toast = ns.DropAlerts.Test("drop", { quiet = not once })
			if toast then
				ns.DropAlerts.Hold(toast)
				dropToast = toast
			end
		end,
		Stop = function()
			testing.drops = false
			local toast = dropToast
			dropToast = nil
			-- held: still ours (a toast dismissed meanwhile goes back to the pool and may carry a real alert now)
			if toast and toast.held and toast:IsShown() and ns.DropAlerts then ns.DropAlerts.Dismiss(toast, true) end
		end,
		Shown = function()
			local toast = testing.drops and dropToast
			return (toast and toast.held and toast:IsShown() and not toast.leaving) and true or false
		end,
	},
}

