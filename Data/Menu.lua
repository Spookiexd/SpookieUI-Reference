-- Menu v3's tree (docs/specs/2026-10-18-menu-v3-design.md section 2, structure of 2026-10-19). Data only; the logic is
-- Menu.lua. Ported from the approved model: docs/mockups/menu-v3/data.js (TREE, MODS, BY_PAGE, BY_ID) and
-- model-build.js (PLAN, TILE_TAB), with Lua's 1-based tabs. Two sections: Interface (the six categories, each a list of
-- pages) and Guides & tools (eight guides, one page each), then SpookieUI's own pages. The settings stay in the modules:
-- a page's tabs only say which module sections they show.
--
-- A tab spec:
--   title      the tab's name (nil on a single-tab page: the page's title)
--   src        the module whose switch, title buttons, footer, preview, overlay and requires/notice bands the tab takes
--   secs       "*" (every section of src, through all of its tabs, in schema order) or a list of section titles
--   extra      more sections from other modules, in order:
--                { src, sec, as, switchRow }  one section of src (renamed `as`); switchRow: src's own On switch becomes
--                                             the section's first row (two switches cannot share a title row)
--                { src, switchRow = true, as, label }  no section: src's switch alone is the section (`label` its row)
--                { synth = "bagBar" | "ammo" }  a section made of items moved out of their own (MOVES)
--   rename     { [old section title] = new }
--   regroup    the tab's sections regrouped into new ones, every option once (REGROUP in Menu.lua: "aurasByFrame")
--   noSwitch   the tab has no switch of its own (the Orb tab: unit frames' switch is not the orb's)
--   noButtons  src's title buttons are not drawn on this tab (model PLAN: the Orb tab, Library Books)
--   custom, customHeight  a module-drawn area at the top of the tab, its sections under it (Task 6): custom names the
--              module whose page.overlay draws it (its Build(frame, { embedded = true, titleAnchor })), customHeight its
--              height, or "fill" (no sections: the area fills the scroll view)
--   scene      the default scene of src's preview on this tab
--   footer     the tab's footer line, in place of src's
--   noPreview  src's preview strip is not drawn on this tab (For me: the Character panel's paper doll is not its picture)
-- A page: key, title, menu (a shorter name for the 150-wide menu column), tabs, forceTabs (a tab row even with one
-- tab), button ({ label, tip, onClick }: a default button in the title row, Task 6), preview (a page-level preview
-- above the tab row, the same on every tab, Task 8: its spec is ns.PagePreviews[preview]; Enemy plates' "enemyPlate"
-- is Modules/Nameplates/EnemyPreview.lua). Without one, a tab shows its src module's preview.

local _, ns = ...

local D = {}
ns.MenuData = D

-- Interface: the categories change how the game looks or behaves (category -> pages -> tabs). icon = the ICONS key.
D.CATEGORIES = {
	{ key = "units", title = "Unit frames", icon = "units", pages = { "unitFrames", "unitAuras" } },
	{ key = "bars", title = "Action bars", icon = "bars", pages = { "actionBars", "macros" } },
	{ key = "nameplates", title = "Nameplates", icon = "nameplates", pages = { "plateGeneral", "whichPlates", "enemyPlates", "friendlyPlates", "totems" } },
	{ key = "combat", title = "Combat", icon = "combat", pages = { "swing", "casts", "threat", "meter", "paladin" } },
	{ key = "map", title = "Map", icon = "map", pages = { "arrow", "worldMap" } },
	{ key = "qol", title = "Quality of life", icon = "qol", pages = { "quests", "xpBar", "characterPanel", "bags", "vendors", "auctionHouse", "professions", "screen", "classicSkins" } },
}

-- Guides & tools: things of their own - a guide, a board, a window - each one page with its own On / Off switch.
D.GUIDES = { "dungeons", "forMe", "classQuests", "farming", "hunterPets", "libraryBooks", "helpers", "reminders", "training" }

D.SPOOKIE = { key = "spookie", title = "SpookieUI", icon = "spookie", pages = { "general", "profiles", "fonts", "whatsnew" } }

D.PAGES = {
	overview = { key = "overview", title = "Overview", tabs = { { src = "overview", secs = "*" } } },

	-- Unit frames
	unitFrames = { key = "unitFrames", title = "Frames", tabs = {
		{ src = "unitFrames", secs = { "Health bars", "Player name boxes", "NPC name boxes", "Target of Target", "Your portrait", "Other players' portraits", "Mana spark", "Status text (health and power numbers)", "Names" },
			extra = { { src = "interface", sec = "Names", as = "One name" }, { src = "summons", sec = "Summon timers", switchRow = true }, { src = "summons", sec = "Summon time" } } } } },
	unitAuras = { key = "unitAuras", title = "Auras", tabs = { { src = "auras", secs = "*", regroup = "aurasByFrame" } } },

	-- Action bars
	actionBars = { key = "actionBars", title = "Bars", tabs = {
		{ src = "barSets", secs = "*", extra = { { src = "petBar", sec = "Bar", as = "Extra pet bar", switchRow = true }, { src = "extraBars", sec = "Extra bars" }, { src = "extraBars", sec = "Bar 9" }, { src = "extraBars", sec = "Bar 10" }, { src = "extraBars", sec = "Bar 11" }, { src = "extraBars", sec = "Bar 12" },
			{ synth = "bagBar" } } } } },
	macros = { key = "macros", title = "Macros", tabs = { { src = "macros", secs = "*" } } },

	-- Nameplates
	plateGeneral = { key = "plateGeneral", title = "General", tabs = { { src = "nameplatesGeneral", secs = "*" } } },
	whichPlates = { key = "whichPlates", title = "Which plates", tabs = { { src = "nameplateFilter", secs = "*" } } },
	enemyPlates = { key = "enemyPlates", title = "Enemy plates", preview = "enemyPlate", tabs = {
		{ title = "Health bar", src = "nameplateAppearance", secs = "*" },
		{ title = "Name and level", src = "nameplateText", secs = "*" },
		{ title = "Cast bar", src = "castTimer", secs = "*", rename = { General = "Cast timer" } },
		{ title = "Auras", src = "plateAuras", secs = "*" } } },
	friendlyPlates = { key = "friendlyPlates", title = "Friendly plates", tabs = { { src = "plateFriendly", secs = "*" } } },
	totems = { key = "totems", title = "Totems", tabs = { { src = "plateTotems", secs = "*" } } },

	-- Combat
	swing = { key = "swing", title = "Swing timer", tabs = { { src = "swingTimer", secs = "*" } } },
	casts = { key = "casts", title = "Casts and GCD", tabs = {
		{ title = "Focus cast bar", src = "focusCast", secs = "*" },
		{ title = "GCD tracker", src = "gcdTracker", secs = "*" } } },
	threat = { key = "threat", title = "Threat", tabs = {
		{ title = "Meter", src = "threat", secs = "*" },
		{ title = "Changes text", src = "threatText", secs = "*" },
		{ title = "Orb", src = "unitFrames", secs = { "Threat orb" }, noSwitch = true, noButtons = true, scene = "threatOrb",
			footer = "Click the orb to find its setting  ·  Right-click a row to reset it" } } },
	meter = { key = "meter", title = "Damage meter", tabs = { { src = "damageMeter", secs = "*" } } },
	-- 2026-12-17: paladins only (others see it greyed, as Hunter pets)
	paladin = { key = "paladin", title = "Paladin seals", tabs = { { src = "paladinSeal", secs = "*" } } },

	-- Map
	arrow = { key = "arrow", title = "Arrow and route", tabs = {
		{ title = "Arrow", src = "navigation", secs = { "Arrow and markers", "Arrow text" } },
		{ title = "Route", src = "route", secs = "*" },
		{ title = "Flights", src = "navigation", secs = { "Flight map", "Flight bar" } } } },
	worldMap = { key = "worldMap", title = "Map", tabs = {
		{ title = "Map", src = "navigation", secs = { "Map", "Look", "Markers", "Minimap", "More map settings", "Available quests" } },
		{ title = "Rares", src = "navigation", secs = { "Rare mobs" } },
		{ title = "Layer", src = "layer", secs = "*" } } },

	-- Quality of life
	quests = { key = "quests", title = "Quests", tabs = { { src = "quests", secs = "*" } } },
	xpBar = { key = "xpBar", title = "XP bar", tabs = { { src = "xpBar", secs = "*" } } },
	-- item level and marks (not the Character pane skin)
	characterPanel = { key = "characterPanel", title = "Character panel", tabs = {
		{ src = "characterPanel", secs = { "Character frame" }, rename = { ["Character frame"] = "Character panel" } } } },
	bags = { key = "bags", title = "Bags and tooltips", tabs = {
		{ title = "Bags", src = "bank", secs = "*", extra = { { src = "characterPanel", sec = "Bags", as = "Item marks" } } },
		{ title = "Tooltips", src = "tooltips", secs = "*" } } },
	vendors = { key = "vendors", title = "Vendors and mail", tabs = {
		{ title = "Vendor", src = "merchant", secs = "*" },
		{ title = "Ammo", src = "merchant", secs = {}, extra = { { synth = "ammo" } },
			footer = "Ammo to buy is the Ammo row of your restock list (/restock)" },
		{ title = "Mail", src = "mail", secs = "*" } } },
	auctionHouse = { key = "auctionHouse", title = "Auction House", tabs = { { src = "auction", secs = "*" } } },
	professions = { key = "professions", title = "Professions", tabs = { { src = "professions", secs = "*" } } },
	screen = { key = "screen", title = "Chat and screen", tabs = {
		{ title = "Chat", src = "qol", secs = { "Copy chat", "Whispers" }, extra = { { src = "interface", sec = "Chat" } } },
		{ title = "Screen", src = "interface", secs = { "Hide", "Skip", "Prompts", "Loot" }, extra = {
			{ src = "qol", sec = "Camera" }, { src = "qol", sec = "Minimap and screen" },
			{ src = "fps", sec = "Counter", as = "FPS counter", switchRow = true }, { src = "fps", sec = "Text", as = "FPS text" } } },
		{ title = "Loot feed", src = "lootFeed", secs = "*" } } },
	-- a tab row with one tab for now: the next skins (Character pane) come as tabs beside it
	classicSkins = { key = "classicSkins", title = "Classic skins", forceTabs = true, tabs = { { title = "Spellbook", src = "spellbook", secs = "*" } } },

	-- Guides & tools: one page each, the guide's own switch in the title (no per-tab switch)
	dungeons = { key = "dungeons", title = "Dungeons", tabs = {
		{ title = "Group Finder", src = "dungeons", secs = {}, custom = "dungeons", customHeight = 350,
			extra = { { src = "dungeonRuns", sec = "Loot rows" }, { src = "dungeonRuns", sec = "Group" }, { src = "dungeonRuns", sec = "Guide me" }, { src = "groupBrowser", sec = "Group Browser" } } },
		{ title = "In the dungeon", src = "dungeonRuns", secs = { "Inside a dungeon", "World map" } },
		{ title = "Run window", src = "dungeonWindow", secs = "*" },
		{ title = "Map window", src = "dungeonMapWindow", secs = "*" } } },
	forMe = { key = "forMe", title = "For me", tabs = {
		{ src = "characterPanel", secs = { "Drop alerts" }, noPreview = true,
			footer = "BiS lists live in For me: its list dropdown and a slot's right-click  ·  Right-click a row for its default" } } },
	classQuests = { key = "classQuests", title = "Class quests", tabs = { { src = "classQuests", secs = {}, custom = "classQuests", customHeight = "fill" } } },
	-- Farming (2026-11-20): its switch, and the window (wave 2) from the page's button (or /spookie farm).
	farming = { key = "farming", title = "Farming",
		button = { label = "Open Farming", tip = "Where to farm a material, and your gold per hour.",
			onClick = function()
				local win = ns.FarmWindow
				if not win then return end
				local frame = win.Frame()
				if frame and frame:IsShown() then return end
				win.Open()
			end },
		tabs = { { src = "farming", secs = "*", footer = "Records what you loot, where and how fast, while on" } } },
	hunterPets = { key = "hunterPets", title = "Hunter pets", tabs = {
		{ src = "hunterPets", secs = {}, custom = "hunterPets", customHeight = 330, extra = { { src = "hunterPets", switchRow = true, as = "Pet guide", label = "Hunter pet guide" },
			{ src = "petTooltip", switchRow = true, as = "Beast tooltips" }, { src = "qol", sec = "Growl", as = "Growl prompt" },
			{ src = "qol", sec = "Gun sound", as = "Quieter gunshots" } } } } },
	-- The board opens from its button; already open, it stays open (a click never closes what the player asked for).
	libraryBooks = { key = "libraryBooks", title = "Library Books and Sleeping Bag", menu = "Books and bag",
		button = { label = "Open Library Books", tip = "The Library Books board: every book, where it drops, which ones you have.",
			onClick = function()
				local books = ns.LibraryBooks
				if not books then return end
				local board = books.Board and books.Board()
				if board and board:IsShown() then return end
				books.Toggle()
			end },
		tabs = {
		{ src = "navigation", secs = { "Library Books", "Sleeping Bag" }, noButtons = true,
			footer = "Right-click a row to reset it  ·  Mouse over a row for details" } } },
	helpers = { key = "helpers", title = "Helpers", tabs = { { src = "combatHelpers", secs = "*", extra = { { src = "judgementWisdom", sec = "Judgement of Wisdom" } } } } },
	reminders = { key = "reminders", title = "Reminders", tabs = { { src = "reminders", secs = "*" } } },
	training = { key = "training", title = "Training", tabs = { { src = "training", secs = "*" } } },

	-- SpookieUI
	general = { key = "general", title = "General", tabs = {
		{ title = "General", src = "launchers", secs = "*" },
		{ title = "Performance", src = "performance", secs = "*" } } },
	profiles = { key = "profiles", title = "Profiles", tabs = { { src = "profiles" } } }, -- the module's overlay fills the page
	fonts = { key = "fonts", title = "Fonts", tabs = { { src = "gameFont", secs = "*" } } },
	whatsnew = { key = "whatsnew", title = "What's new", tabs = { { src = "whatsnew" } } }, -- the module's overlay fills the page
}

-- Where a tile goes: by its registry page (what it styles), not by its settings module (data.js BY_PAGE) ...
D.TILE_PAGE_BY_REGISTRY = {
	["Nameplates"] = "plateGeneral", ["Plate cast bar"] = "enemyPlates", ["Plate auras"] = "enemyPlates", ["Friendly plates and totems"] = "friendlyPlates",
	["Unit frames"] = "unitFrames", ["Unit frame auras"] = "unitAuras", ["Character frame"] = "characterPanel",
	["Swing and range"] = "swing", ["Casts and GCD"] = "casts", ["Threat"] = "threat", ["Damage meter"] = "meter", ["Paladin seals"] = "paladin", ["Helpers"] = "helpers",
	["Action bars"] = "actionBars", ["XP bars"] = "xpBar", ["Bags"] = "bags", ["Ammo"] = "vendors",
	["Arrow and route"] = "arrow", ["World map"] = "worldMap", ["Rare mobs"] = "worldMap", ["Library Books and Sleeping Bag"] = "libraryBooks",
	["Dungeons"] = "dungeons", ["For me and BiS"] = "forMe", ["Farming"] = "farming",
	["Quests"] = "quests", ["Vendor"] = "vendors", ["Mail"] = "vendors", ["Auction House"] = "auctionHouse", ["Professions"] = "professions", ["Reminders"] = "reminders",
	["Tooltips"] = "bags", ["Interface"] = "screen", ["Chat and screen"] = "screen", ["Spellbook and training"] = "training",
}

-- ... except the few whose registry page reads wrong for where a player looks (data.js BY_ID).
D.TILE_PAGE_BY_ID = {
	plateNameLevel = "enemyPlates", plateStyle = "enemyPlates", plateElite = "enemyPlates", -- "Nameplates" page in the registry, styled on enemy plates
	scrapMarks = "vendors", -- same switch as Sell scrap
	plateHideCritters = "whichPlates", totemIcons = "totems", -- the split Nameplates pages
	smartMacros = "macros", macroCheck = "macros", -- "Action bars" in the registry: the Macros page of the Action bars category
	classQuests = "classQuests", hunterPetGuide = "hunterPets", petTooltips = "hunterPets", growlPrompt = "hunterPets", gunSilencer = "hunterPets", -- "Class and pets" splits in two guides
	classicSpellbook = "classicSkins", -- a Blizzard frame reskinned: Quality of life > Classic skins, not the Training guide
	addonProfiles = "general", -- Spookie's BigWigs and Capping settings (2026-12-17): its row is on SpookieUI > General
}

-- Where several tabs of a page share one source module, a tile's tab goes by what it is (model-build.js TILE_TAB):
-- page -> tab title -> tile ids. Every other tile goes to the first tab whose src (or an extra's src) is its module.
D.TILE_TAB = {
	arrow = { Arrow = { "arrow", "followQuest", "corpseArrow", "npcButton" }, Route = { "routePlanner", "routeLine" }, Flights = { "flightHighlight", "flightBar" } },
	worldMap = { Map = { "mapPlaces", "spiritHealers", "mapReveal", "zoneLevels", "minimapMail", "availableQuests", "availableQuestsMinimap" }, Rares = { "raresMap", "raresMinimap", "rareAlert" } },
	vendors = { Vendor = { "sellJunk", "autoRepair", "restockList", "scrapMarks" }, Ammo = { "lowAmmo", "ammoTidy" }, Mail = { "mailList", "mailMoney" } },
	screen = { Chat = { "chatCopy", "whisperSound", "chatTarget", "socialButton" }, Screen = { "hideErrors", "hideTutorials", "hideScreenshot", "hideToasts", "hideZoneText", "skipCinematics", "deleteNote", "fastLoot", "lootRollChoices", "playerFirstNames", "cameraZoom", "lfgEye", "fpsCounter" }, ["Loot feed"] = { "lootFeed" } },
}

-- Old ids that are no module and no page any more (the model's older page keys and tab splits): a list indexed by the
-- old tab, [1] the fallback; a nil slot means the page key itself. Page ids of 0.94.x that are modules resolve by
-- their module (Menu.Resolve); old page ids are never saved, so nothing migrates.
D.ALIASES = {
	characterFrame = { "characterPanel" },
	classPets = { "classQuests", "hunterPets" },
	trade = { "auctionHouse", "professions" },
	plateGeneral = { nil, "whichPlates" },
	friendlyPlates = { nil, "totems" },
	unitFrames = { nil, "unitAuras" },
	actionBars = { nil, "macros" },
}

-- Items moved out of their module's sections into a section of their own (extra = { synth = ... }): by key or label.
-- src = the module the items belong to (Menu.HostsOf counts the page that shows them).
D.MOVES = {
	ammo = { src = "merchant", keys = { "ammoTidy" } }, -- 0.98.3: the Ammo switch is a smart row of the restock list
	bagBar = { src = "qol", keys = { "bagsMouseover", "microMouseover" } },
}

-- Test mode's stand-ins per page and tab (spec 4c; plan 2026-10-19 Task 7, the stand-ins that existed then; Tasks 8-13
-- added the rest: every page and tab has them but the six the model leaves without, docs/harness/guidestandins.lua).
-- TEST[pageKey] is { tests = { ref, ... }, text } for every tab of the page, or { tabs = { [tab title] = { tests, text }
-- } }. A ref is "moduleId" (its test) or "moduleId:name" (its tests[name]); the text is the Test band's
-- detail: what the page's stand-ins show. Menu.TestOf resolves them. A page without an entry has no Test mode button.
D.TEST = {
	-- Task 9: Unit frames, Action bars, the XP bar
	unitFrames = { tests = { "unitFrames:frames", "summons" }, text = "stand-in target, focus and party frames with health, power and their numbers" },
	unitAuras = { tests = { "auras" }, text = "stand-in buffs and debuffs on you, your target, focus and target of target, timers running" },
	actionBars = { tests = { "barSets", "petBar" }, text = "every slot of every bar shown, the empty ones too, with keybinds; the extra pet bar with a stand-in pet" },
	macros = { tests = { "macros" }, text = "each smart macro's icon shows the item it would use now" },
	xpBar = { tests = { "xpBar" }, text = "the bars with rested and quest XP and the rate shown, also when folded" },
	-- Task 10: Nameplates. General: the world's sample casts (TestMode.lua's T.test) and the preview's test scene; Enemy
	-- plates: one scene of the shared strip per tab (EnemyPreview.lua), the Cast bar tab with the sample casts too.
	plateGeneral = { tests = { "nameplatesGeneral", "nameplatesGeneral:scene" },
		text = "stand-in plates in the preview: an enemy, a friend, an elite and a caster; sample casts on enemy plates in sight" },
	whichPlates = { tests = { "nameplateFilter" }, text = "a stand-in plate of every kind, so you see which ones stay hidden" },
	enemyPlates = { tabs = {
		["Health bar"] = { tests = { "nameplateAppearance:preview" }, text = "a stand-in enemy plate at 60 % health, targeted" },
		["Name and level"] = { tests = { "nameplateText:preview" }, text = "stand-in plates: normal, elite, rare and rare elite" },
		["Cast bar"] = { tests = { "castTimer:preview", "castTimer" }, text = "the stand-in plate casts over and over, your interrupt on and off cooldown" },
		Auras = { tests = { "plateAuras:preview" }, text = "crowd control and debuffs on the stand-in plate, timers running" } } },
	friendlyPlates = { tests = { "plateFriendly" }, text = "stand-in friendly players in their class colors, with their cooldown icons" },
	totems = { tests = { "plateTotems" }, text = "stand-in enemy totems with their icons and time left" },
	swing = { tests = { "swingTimer" }, text = "a target walks in and out of range while you swing" },
	casts = { tabs = {
		["Focus cast bar"] = { tests = { "focusCast" }, text = "a stand-in focus casts, your kick on and off cooldown" },
		["GCD tracker"] = { tests = { "gcdTracker" }, text = "stand-in casts run through the tracker" } } },
	-- Task 11: Threat's Changes text (our own frame's messages) and Orb (the preview's orb); the Damage meter's stand-in
	-- rows live in its page's preview (Blizzard's meter is never touched).
	threat = { tabs = {
		Meter = { tests = { "threat" }, text = "a stand-in group with threat rising, and the pull warning" },
		["Changes text"] = { tests = { "threatText" }, text = "the four threat messages rise over your character" },
		Orb = { tests = { "unitFrames:orb" }, text = "the orb fills and empties on the preview's target frame, with the crest when you pull aggro" } } },
	meter = { tests = { "damageMeter" }, text = "a stand-in fight in the preview's meter: the totals climb and the timer counts" },
	paladin = { tests = { "paladinSeal" }, text = "a stand-in fight: the seal's arc drains, copies are stored and the next button calls each press" },
	-- Task 12: Map and Quality of life. Where the real thing is a Blizzard window (the Character panel, the bags, a
	-- vendor, the mailbox, the Auction House, the world map, Blizzard's own screen texts) the stand-in is drawn in the
	-- page's preview strip, or on the minimap for the map's pins, and the text says so: Test mode never opens one.
	arrow = { tabs = {
		Arrow = { tests = { "navigation" }, text = "the arrow points at a stand-in target with its distance" },
		Route = { tests = { "route" }, text = "a stand-in trip to your capital: the planner's route with its flights and Hearthstone where they are faster" },
		Flights = { tests = { "navigation" }, text = "a stand-in flight with its timer bar" } } },
	worldMap = { tabs = {
		Map = { tests = { "navigation:map" }, text = "stand-in pins around you on the minimap, and on the world map when you open it" },
		Rares = { tests = { "navigation:rares" }, text = "a stand-in rare on the map, with its alert" },
		Layer = { tests = { "layer" }, text = "a stand-in layer number and Host's green ring on the map's Layer button" } } },
	characterPanel = { tests = { "characterPanel:panel" }, text = "the paper doll's stand-in gear with item levels, enchant marks and BiS stars" },
	bags = { tabs = {
		Bags = { tests = { "characterPanel:bags" }, text = "a stand-in item in the preview's backpack glows as just looted" },
		Tooltips = { tests = { "tooltips" }, text = "a stand-in item tooltip with its counts and IDs" } } },
	vendors = { tabs = {
		Vendor = { tests = { "merchant:vendor" }, text = "a stand-in vendor visit in the preview: the junk you would sell and the restock you would buy" },
		Ammo = { tests = { "merchant:vendor" }, text = "a stand-in vendor visit in the preview: the junk you would sell and the restock you would buy" },
		Mail = { tests = { "mail" }, text = "a stand-in recipient list in the preview, and the money summary line in chat" } } },
	auctionHouse = { tests = { "auction" }, text = "stand-in prices and deals in the preview, as the Auction House tabs show them" },
	professions = { tests = { "professions", "professions:rank" }, text = "a stand-in recipe list with profit, the create row and the next rank" },
	screen = { tabs = {
		Chat = { tests = { "qol:chat" }, text = "a stand-in whisper and the copy button" },
		Screen = { tests = { "interface", "fps" }, text = "the preview's texts fade in and out as the game shows them; the FPS counter shows" },
		["Loot feed"] = { tests = { "lootFeed" }, text = "stand-in loot lines: items, money, XP and reputation" } } },
	classicSkins = { tests = { "spellbook" }, text = "the classic spellbook opens with your spells" },
	fonts = { tests = { "gameFont" }, text = "sample game and combat text in the chosen fonts" },
	-- Task 12 too (Rulings 5/6): For me's drop alert and Library Books' nearby book (their tests came with this task).
	forMe = { tests = { "characterPanel:drops" }, text = "a stand-in drop alert with its sound" },
	libraryBooks = { tests = { "navigation:books" }, text = "a stand-in book nearby: the alert, the tracker and the found-a-book notice" },
	helpers = { tests = { "combatHelpers", "judgementWisdom" }, text = "the center dot, the combat timer, the cursor ring and Judgement of Wisdom, out of combat" },
	reminders = { tests = { "reminders" }, text = "every reminder once, as samples above your character" },
	-- Task 13: the other guides. The Looking For Group window is Blizzard's: the loot rows are in the page's strip.
	dungeons = { tabs = {
		["Group Finder"] = { tests = { "dungeons" }, text = "the guide shows a stand-in dungeon, Shadowfang Keep, with its quests" },
		["In the dungeon"] = { tests = { "dungeonRuns" }, text = "a stand-in run: the quest tracker on screen, and a quest count climbing in the preview" },
		["Run window"] = { tests = { "dungeonWindow" }, text = "the run window with a stand-in Zul'Farrak run" },
		["Map window"] = { tests = { "dungeonMapWindow" }, text = "the map window on Blackrock Depths with a stand-in run" } } },
	hunterPets = { tests = { "petTooltip", "qol:growl" }, text = "a stand-in beast tooltip and the Growl prompt" },
	training = { tests = { "training" }, text = "the level-up toast with stand-in spells, and the trainer panel when it is on" },
	-- No Test mode (the model): the overview, Quests, Class quests, SpookieUI's General, Profiles and What's new.
}

-- The category and guide icons (spec section 3, the user's pick 2026-10-19: the cursor glyphs; UI/MenuIcons.lua draws
-- them). Keys: a category's `icon`, SpookieUI's, a guide's key. Every name is in Forever's atlas table per wago.tools,
-- which proves nothing on its own: the icons check each one with C_Texture.GetAtlasInfo when drawn, and
-- /spookie probe menuicons names the ones this client lacks. Action bars is an action button as Forever draws it
-- (ActionButtonTemplate: slot art, icon, button frame) with Arcane Shot (Ability_ImpalingBolt, file 132218) in it, drawn
-- with the plain ui-hud-actionbar-iconframe-slot / UI-HUD-ActionBar-IconFrame that ActionButtonTemplate.xml uses
-- (0.95.1: the -c60 names from wago.tools are not in the 70450 client; the self-test measured it).
D.ICONS = {
	units = "crosshair_inspect_48", -- Inspect: the cursor that opens a player's frame
	bars = { slot = "ui-hud-actionbar-iconframe-slot", file = 132218, frame = "UI-HUD-ActionBar-IconFrame" },
	nameplates = "crosshair_crosshairs_48", -- the targeting reticle
	combat = "crosshair_attack_48",
	map = "crosshair_directions_48", -- the guard's "directions" cursor, a map scroll
	qol = "crosshair_buy_48", -- the vendor cursor
	spookie = "crosshair_interact_48", -- the gear cursor
	dungeons = "crosshair_missions_48", -- crossed swords: a group's run
	forMe = "crosshair_reforge_48", -- a weapon with a spark: your upgrade
	classQuests = "crosshair_quest_48",
	farming = "crosshair_gatherherbs_48", -- the herb-gathering hand: what you pick up
	hunterPets = "crosshair_wildpet_48",
	libraryBooks = "crosshair_innkeeper_48", -- the inn cursor: rest, the sleeping bag
	helpers = "crosshair_point_48", -- the pointer itself (cursor ring, cursor lock)
	reminders = "crosshair_speak_48", -- a speech bubble: something tells you
	training = "crosshair_trainer_48", -- the trainer's book
}

-- Modules whose switches touch action buttons or secure frames: a menu switch writing them waits for the end of combat.
-- macros: Smart macros off creates and deletes macros (CreateMacro / DeleteMacro are protected in combat).
D.AFTER_COMBAT = { petBar = true, barSets = true, damageMeter = true, auras = true, macros = true }
