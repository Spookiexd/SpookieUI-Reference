-- Hand-curated (2026-09-22): the nine dungeons WoW: Forever adds. No vanilla database has them, so this file is
-- built from published guides and cross-checked where two of them overlap; every field names its source below.
-- Quest ids are unknown until the client tells us (SpookieProbe /probe questscan finds the 9xxxx ids); a quest
-- without an id is shown as information only, with its quest giver and the arrow, but no done/open state.
--
-- Sources:
--   [Z]  zockify.com/forever/dungeons - the list of nine, level ranges, zones, which are open in the beta
--   [T]  timesaver.gg wow-forever-beta-dungeons - Hall of Thanes 13-18, Ruins of Lordaeron 15-20 (beta week 1)
--   [W]  warcrafttavern.com how-to-find-the-hall-of-thanes-dungeon-quests - entrance 43.5, 52.0 in Ironforge,
--        Alliance only, the five quests and their givers, Earthseer Farsen at Dun Morogh 64.8, 58.5
--   [C]  coachcarry.com wow-forever-ruins-of-lordaeron-guide - entrance Tirisfal 71.6, 11.4, six quests, givers
--   [S]  ssegold.com wow-forever-ruins-of-lordaeron-guide - same entrance and quest names (cross-check of [C])
--   [K]  sportskeeda.com ruins-of-lordaeron walkthrough - Kristof 65.3, 60.1 and Tabitha 44.5, 43.0 (cross-check)
--   [DB] CMaNGOS classic-db: NPCs that already existed in 1.12 keep their database position (world coordinates)
--   [WH] wowhead.com/forever/quest=95216: The New Plague, id 95216, requires level 16 (read by the user, 2026-09-22)
--   [WQ] wowhead.com/forever quest and NPC pages, 2026-09-24: ids, "...", "Side", hand-in NPCs, and the
--        player-reported NPC pins (g_mapperData: map fractions on a uiMapID) for the givers in the cities
--   [BD] Blizzard dev notes 2026-10-01 (us.forums.blizzard.com/en/wow/t/2360696, build 70170): Excavation Site opens
--   [KL] kami-labs.fr/en/site-de-fouilles-des-paluns-wow-forever (2026-10-03): Excavation Site's quests and givers
--   [DL] seramate.com 2026-10-01 and wowforever.be (dev Josh Greenfield): the City of Dalaran "is coming in a future
--        beta update" - closed until build 70291
--   [WN] wowhead.com/forever/news/...-city-of-dalaran-dungeon-383321 (2026-10-08, build 70291, Blizzard's week 4 beta
--        post): "the City of Dalaran dungeon is now available"
--   [WD] wowhead.com/forever zone=16544 (City of Dalaran) quest list and each quest / NPC page, 2026-10-09: ids,
--        "Requires level", side, start, breadcrumbs; new NPCs placed by Wowhead's player-reported map pins
--   [LN] Blizzard's launch notes (us.forums.blizzard.com/en/wow/t/2360696, 2026-11-04, build 70790): "Ruins of
--        Lordaeron dungeon quests now consistently require a minimum of level 15 to start (was a mix of 15 and 16)"
--   [RXP] RestedXP's Forever guides (local copy RXPGuides/Guides/Forever: dungeon/Alliance-11-20 and
--        Horde-12-22_Barrens for the Ruins of Lordaeron quests and the item-started ones; RestedXP-Skyborne_01.lua for
--        City of Dalaran: who gives and takes each quest, and in which order)
--   [GG] wow-forever.gg/dungeons/city-of-dalaran (build 70862, cached 2026-11-09 in data-sources/site-cache): givers,
--        the Horde key chain, both ways in
--   [FDB] foreverdb.net (dungeon pages and quests.json, cached 2026-11-09): quests seen in players' logs ("giverSeen":
--        its recorder saw the NPC offer it), entrances
--   [IV] db.icy-veins.com/wow-forever quest pages (cached 2026-11-09, data-sources/site-cache/icyveins/quest-<id>.html):
--        "Zone" (which dungeon the quest belongs to), faction, "Requires level", start and end NPC with map coordinates
--   [WT] Wowhead Forever's tooltip API (nether.wowhead.com/forever/tooltip/quest|npc/<id>, cached 2026-11-09 in
--        data-sources/wowhead-cache/tooltip/): quest level and objective text (often names the hand-in), NPC map pins
--   [DJ] ForeverDungeonJournal 1.7.4 (Exehn, All Rights Reserved; references/thirdparty/ForeverDungeonJournal-latest,
--        read as text, facts only): givers and chains players reported, Nov 2026
--   [DJ5] the same addon as DungeonJournal 2.0.5 (CurseForge, 2026-11-13; read as text, facts only)
--   [G]  the game itself: SpookieProbe's world recorder (data-sources/out/world/facts.json) - what a giver offered,
--        to which character and in which order
--   [GG3] wow-forever.gg's dungeon quest guides (snapshot 2026-11-13)
--   The audit of 2026-11-13, every row with its evidence: data-sources/out/audit-2026-11-13/forever-dungeon-quests.md
--   [NF] NaowhForever 1.2.19 dungeon journal data (All Rights Reserved; references/thirdparty/NaowhForever-latest, facts
--        only)
--   [GG2] wow-forever.gg/guides/dungeons/drowned-city and /krol-dok-stronghold (cached 2026-11-09): quest lists, givers
-- Launch check 2026-11-05 (data-sources/out/launch-audit-quests.md): every id below is in the launch client's QuestV2
-- table (build 1.60.1.70790); the probe's quest scan returned a title for 14 of them, all equal to ours. The ids added
-- 2026-11-09 (92432, 93680, 92434, 97287, 96774 and the quests of the five dungeons of build 70862 below) are in
-- QuestV2 of build 1.60.1.70862.
-- `open` here is the ONLY source of a Forever dungeon's open state (Modules/Guide/DungeonsFinder.lua's Closed() and
-- every Guide page read it); flip it when a dungeon opens.
-- Levels: the guides' quest levels were unreliable (The New Plague: guide said 14, Wowhead says 16), so a quest
-- only carries `min` (required level) when a source has been checked; without it nothing is claimed.
--
-- Positions: { map = uiMapID, x, y } are map fractions from the guides (uiMapIDs measured live: 1420 Tirisfal
-- Glades, 1421 Silverpine Forest, 1426 Dun Morogh, 1455 Ironforge, 1458 Undercity); { c, x, y } are world
-- coordinates from the database, like Data/Dungeons.lua.
-- Each dungeon's name, level range and entrance are NOT here: they come from Data/Dungeons.lua's ForeverInstances
-- (data-sources/build-dungeons.js, FOREVER section, with sources), joined by key in Modules/Guide/Dungeons.lua.

local _, ns = ...
ns.Data = ns.Data or {}

ns.Data.ForeverDungeons = {
	{ key = "hot", name = "Hall of Thanes", forever = true, open = true, side = "A", zone = "Ironforge",
		hint = "Entrance under the High Seat: facing King Magni, the corridor on the left leads down.", -- [W]
		-- Wowhead's quest pages (2026-09-24) flag Important Heirlooms, An Ancient Grudge and Old Ironforge Incursion
		-- "Side: None" (no faction mask in the data), so its guide draws both icons on two of them. They stay "A"
		-- here: the givers stand in Old Ironforge and King Magni takes the incursion back, and Wowhead's own overview
		-- calls the Hall an Alliance dungeon. Positions: Wowhead's player-reported NPC pins on the Ironforge map [WQ].
		quests = {
			{ title = "Important Heirlooms", id = 96403, min = 10, side = "A", source = "W,WQ",
				start = { name = "Thom Filch", map = 1455, x = 0.325, y = 0.446, near = "Old Ironforge" } },
			{ title = "The Restless Dead", id = 96394, min = 10, side = "A", source = "W,WQ",
				start = { name = "Afadra Dunwall", map = 1455, x = 0.332, y = 0.476, near = "Old Ironforge" } },
			{ title = "Old Ironforge Incursion", id = 96393, min = 9, side = "A", source = "W,WQ",
				start = { name = "Earthseer Farsen", map = 1426, x = 0.648, y = 0.584 },
				finish = { name = "King Magni Bronzebeard", c = 0, x = -4865.7, y = -1022.7 }, -- [DB] 2784, the High Seat
				-- Its gate is Underground Map (96391), the quest the dropped map starts (QuestieDB's Forever fix, [DJ5], [IV]'s
				-- chain box, [GG3]); the available-quests data has that link, this is the note beside it.
				needs = { 96391 }, -- Underground Map (prereq audit 2026-12-07, F3)
				before = { { title = "Underground Map", note = "starts from the Dark Iron Map that the Dark Iron Spies of Nip 'Em in the Bud drop, Dun Morogh 76.7, 60.7" } } },
			{ title = "An Ancient Grudge", id = 96395, min = 10, side = "A", source = "W,WQ",
				start = { name = "Ghostly Attendant", inside = true, near = "Anvilmar's Rest, the first room" } },
			{ title = "The Treaty of Understanding", id = 98423, min = 9, side = "A", source = "W,WQ",
				start = { name = "a tablet in the Reliquary of Kings", inside = true, near = "a vault in the last boss room" },
				finish = { name = "King Magni Bronzebeard", c = 0, x = -4865.7, y = -1022.7 } }, -- [DB] 2784, the High Seat
		} },
	{ key = "rol", name = "Ruins of Lordaeron", forever = true, open = true, side = "B", entry = 12, zone = "Tirisfal Glades", -- entry 12: [C]
		hint = "Entrance on the east side of the keep's courtyard, above the Undercity.", -- [C]
		-- Sides, ids and levels checked against Wowhead's quest pages 2026-09-24 [WQ]: the three Alliance quests are
		-- flagged Alliance there (an earlier guide had them as both), Light's Justice is Horde only.
		-- Launch notes [LN]: every Ruins of Lordaeron quest starts at level 15 (was 15 and 16).
		-- Unending Torment goes on in the Undercity after the hand-in (97289 to 97292, Master Apothecary Faranell and the
		-- Unfinished Abomination [RXP]); those steps are not dungeon quests and are not listed here.
		quests = {
			{ title = "The Wrath of Rath'mael", id = 92422, min = 15, side = "H", source = "C,K,WQ",
				start = { name = "Deathguard Kristof", map = 1420, x = 0.652, y = 0.602, near = "outside the Undercity, by the tents" },
				-- needs 99156 (the available-quests data): QuestieDB's Forever fix of 2026-11-06 and [DJ]
				needs = { 99156 }, -- Rear Guard Patrol (after 356) (prereq audit 2026-12-07, F3)
				before = { { title = "Rear Guard Patrol", note = "Deathguard Linnea's two quests, at her camp south-east of Brill" } } },
			{ title = "Light's Justice", id = 92421, min = 15, side = "H", source = "C,S,WQ",
				start = { name = "Morbin Lightbane", map = 1458, x = 0.577, y = 0.895, near = "Undercity" } },
			{ title = "A Frightened Request", id = 92401, min = 15, side = "H", source = "C,S,K,WQ",
				start = { name = "Tabitha Heartweaver", map = 1421, x = 0.445, y = 0.429, near = "The Sepulcher" } },
			{ title = "The New Plague", id = 95216, min = 15, side = "H", source = "C,WH",
				start = { name = "Theodore Griffs", c = 0, x = 1417.7, y = 428.9, near = "Undercity" }, -- [DB] 11835
				-- needs 451 (the available-quests data): QuestieDB's Forever fix of 2026-11-06 and [DJ]; he refused it at 33 and 40
				needs = { 451 }, -- A Recipe For Death, part 3 (prereq audit 2026-12-07, F3)
				before = { { title = "A Recipe For Death", note = "all three parts: Apothecary Renferrel at the Sepulcher, ending with Master Apothecary Faranell in the Undercity" } } },
			-- Started by the Abominable Head (item 280438) The Baron drops [WQ, RXP]; an early guide named Deathguard Linnea.
			{ title = "Unending Torment", id = 97288, min = 15, side = "H", source = "C,S,WQ,RXP",
				start = { name = "The Baron", inside = true, drop = true, near = "his Abominable Head starts it" },
				finish = { name = "Master Apothecary Faranell", c = 0, x = 1434.5, y = 404.9, near = "Undercity, the Apothecarium" } }, -- [DB] 2055
			-- The Crest (item 275521 Horde, 268579 Alliance) lies on the ground or hangs on a wall, five possible spots [RXP].
			-- Hand-in: Oran Snakewrithe in the Undercity [WQ, RXP] (an early guide said High Executor Darthalia).
			{ title = "Crest of Lordaeron", id = 95204, min = 15, side = "H", source = "C,S,WQ,RXP,LN",
				start = { kind = "item", id = 275521, name = "Crest of Lordaeron", inside = true, near = "on the ground or on a wall, five possible spots" },
				finish = { name = "Oran Snakewrithe", c = 0, x = 1667.7, y = 172.2, z = -62, near = "Undercity" } }, -- [DB] 7825
			-- Four Alliance quests from Wowhead's Forever guide (references/wowhead-forever-dungeon-quests.md) and quest
			-- pages [WQ]; who gives them from RestedXP's guide [RXP].
			{ title = "Crest of Lordaeron", id = 95189, min = 15, side = "A", source = "WQ,RXP,LN",
				start = { kind = "item", id = 268579, name = "Crest of Lordaeron", inside = true, near = "on the ground or on a wall, five possible spots" },
				finish = { name = "Lady Dena Kennedy", c = 0, x = -8322.4, y = 531.0, near = "Stormwind Keep, the Royal Gallery" } }, -- [RXP] npc 15991 (no classic-db spawn)
			{ title = "Bloodied Insignia", id = 95195, min = 15, side = "A", source = "WH,WQ,RXP,LN",
				start = { kind = "item", id = 268535, name = "Bloodied Insignia", inside = true, near = "drops from the dungeon's mobs" }, -- [RXP]
				finish = { name = "General Marcus Jonathan", c = 0, x = -8953.9, y = 521.0, near = "Stormwind, the city gates" } }, -- [DB] 466
			{ title = "Abominable Creatures", id = 95250, min = 15, side = "A", source = "WH,WQ,RXP,LN", -- "bring it back to Captain Truman" [WQ]
				start = { name = "Captain Truman", inside = true, near = "at the start of the dungeon" }, -- [RXP]
				finish = { name = "Captain Truman", inside = true, near = "at the start of the dungeon" } },
			{ title = "Remember That I Love You", id = 92415, min = 15, side = "A", source = "WH,WQ,RXP",
				start = { name = "a Crumpled Paper", inside = true, near = "on the ground by Rath'mael" }, -- [RXP]
				finish = { name = "Orphan Matron Nightingale", c = 0, x = -8621.2, y = 744.4, near = "Stormwind, Cathedral Square" } }, -- [DB] 14450
		} },
	-- Open since build 70170 (Blizzard dev notes 2026-10-01: "Excavation Site: Wetlands (26-31)") [BD]. The 14 quests:
	-- kami-labs.fr's guide (2026-10-03) for the titles [KL], then each Wowhead Forever quest page (cached 2026-10-08,
	-- data-sources/fetch-excavation-quests.js -> out/excavation-quests.json) for id, "Requires level", side, start and
	-- end [WQ]. Wowhead flags five of them "Side: None"; they stay with the giver's town here (Menethil, Lakeshire and
	-- Astranaar Alliance; Hammerfall and the Forsaken agent Horde). A quest the page names no start for begins inside:
	-- its description says how (a boss's drop, a body, a rescued NPC). Positions: classic givers from [DB], Forever's
	-- new NPCs from Wowhead's map pins.
	{ key = "exc", name = "Excavation Site", forever = true, open = true, side = "B", zone = "Wetlands",
		quests = {
			{ title = "Horrors in the Highland", id = 95646, min = 24, side = "A", source = "KL,WQ",
				start = { name = "Rethiel the Greenwarden", c = 0, x = -3261.5, y = -2720.7, near = "Wetlands, the Green Belt" }, -- [DB] 1244
				needs = { 275 }, -- [DJ5], [GG3] ("First Tramping Paws, then Fire Taboo, then Blisters on The Land"), [RXP]
				before = { { title = "Blisters on The Land", note = "Rethiel's own chain: Tramping Paws, Fire Taboo, then Blisters on The Land" } } },
			{ title = "Highland Hides", id = 98815, min = 24, side = "A", source = "KL,WQ", -- Wowhead: Side None, breadcrumb of Daily Delivery
				start = { name = "James Halloran", c = 0, x = -3684.2, y = -743.0, near = "Menethil Harbor" } }, -- [DB] 2094
			{ title = "Lost in the Thicket Things", id = 95647, min = 24, side = "A", source = "KL,WQ",
				start = { name = "Caitlin Grassman", c = 0, x = -3769.2, y = -881.0, near = "Menethil Harbor" }, -- [DB] 1480
				finish = { name = "Ardin", inside = true, near = "Caitlin's husband, found inside" }, -- he then gives Heartwoven
				before = { { title = "Seeking Caitlin", note = "Optional: Llana in Astranaar sends you to Caitlin" } } },
			{ title = "Heartwoven", id = 95809, min = 24, side = "A", source = "KL,WQ",
				start = { name = "Ardin", inside = true, near = "Caitlin's husband, found inside" }, -- [WQ] no start listed; the texts name him
				finish = { name = "Caitlin Grassman", c = 0, x = -3769.2, y = -881.0, near = "Menethil Harbor" }, -- [DB] 1480
				needs = { 95647 } }, -- Lost in the Thicket Things ends at Ardin, who then gives it ([IV] chain box, [DJ5], [GG3])
			{ title = "Seeking Caitlin", id = 95737, min = 24, side = "A", source = "WQ", -- Wowhead: Side None
				start = { name = "Llana", c = 1, x = 2810.1, y = -317.3, near = "Astranaar, Ashenvale" }, -- [DB] 3970
				finish = { name = "Caitlin Grassman", c = 0, x = -3769.2, y = -881.0, near = "Menethil Harbor" } }, -- [DB] 1480
			{ title = "Songblade Search", id = 95772, min = 24, side = "A", source = "KL,WQ", -- Wowhead: Side None
				start = { name = "Dorin Songblade", c = 0, x = -9247.4, y = -2241.2, near = "Lakeshire, Redridge Mountains" }, -- [DB] 956
				finish = { name = "a dwarf's body", inside = true, near = "Dorin's brother" } }, -- it then gives Fallen in the Fen
			{ title = "Fallen in the Fen", id = 95795, min = 24, side = "A", source = "KL,WQ",
				start = { name = "a dwarf's body", inside = true, near = "Dorin's brother" },
				finish = { name = "Dorin Songblade", c = 0, x = -9247.4, y = -2241.2, near = "Lakeshire, Redridge Mountains" }, -- [DB] 956
				needs = { 95772 } }, -- Songblade Search ends at the body, which then gives it ([DJ5], [GG3])
			{ title = "Lost Relic Carry", id = 95810, min = 24, side = "A", source = "KL,WQ",
				start = { name = "a piece of the rock-mech automaton", inside = true },
				finish = { name = "Prospector Whelgar", c = 0, x = -3591.8, y = -1994.5, near = "Whelgar's Excavation Site" } }, -- [DB] 1077
			{ title = "Prehistoric Prism", id = 98824, min = 24, side = "A", source = "KL,WQ",
				start = { name = "Prospector Whelgar", c = 0, x = -3591.8, y = -1994.5, near = "Whelgar's Excavation Site" }, -- [DB] 1077
				finish = { name = "High Explorer Magellas", c = 0, x = -4667.1, y = -1266.5, near = "Ironforge, Hall of Explorers" }, -- [DB] 5387
				needs = { 95810 }, -- Lost Relic Carry (prereq audit 2026-12-07, F3)
				before = { { title = "Lost Relic Carry", note = "Hand the automaton's piece to Prospector Whelgar first" } } },
			{ title = "Changing Tastes", id = 95697, min = 24, side = "H", source = "KL,WQ",
				start = { name = "Borstan", c = 1, x = 1775.1, y = -4482.9, near = "Orgrimmar" } }, -- [DB] 3368
			{ title = "Dragonmaw Rumors", id = 95663, min = 24, side = "H", source = "KL,WQ", -- Wowhead: Side None
				start = { name = "Zaruk", c = 0, x = -988.7, y = -3550.1, near = "Hammerfall, Arathi Highlands" }, -- [DB] 2787
				finish = { name = "Deathstalker Agent", map = 1437, x = 0.514, y = 0.592, near = "Wetlands" } }, -- [WQ] npc 13155 pin; [G] 2026-11-15 handed in there (51.4, 59.2)
				-- [G] 2026-11-15: a level-54 Horde hunter was offered it with no npc at all (a pop-up, the quest window named
				-- the character itself) in the Wetlands, Mosshide Fen 60.1, 60.1, with the text "Broken symbols carried only
				-- that much to me" where Wowhead's (Zaruk's) says "Titanic winds". Whether Zaruk also gives it was not seen.
			{ title = "Open the Maw", id = 95682, min = 24, side = "H", source = "KL,WQ", -- Wowhead: Side None
				start = { name = "Deathstalker Agent", map = 1437, x = 0.514, y = 0.592, near = "Wetlands" }, -- [WQ] npc 13155 pin
				-- [G] 2026-11-15: taken at 51.4, 59.2 and handed in to the same agent at 51.5, 59.3 ([WQ] names her as the end)
				finish = { name = "Deathstalker Agent", map = 1437, x = 0.514, y = 0.592, near = "Wetlands" },
				needs = { 95663 }, -- Dragonmaw Rumors (prereq audit 2026-12-07, F3)
				before = { { title = "Dragonmaw Rumors", note = "Zaruk in Hammerfall sends you to the agent" } } },
			{ title = "Elder Knowledge", id = 95664, min = 24, side = "H", source = "KL,WQ",
				start = { name = "Relic Guardian", inside = true, drop = true }, -- [WQ] breadcrumb: npc 260326 "Boss Kill"
				finish = { name = "Bashana Runetotem", c = 1, x = -1087.9, y = -225.0, near = "Thunder Bluff, Elder Rise" } }, -- [DB] 9087
			{ title = "Earthen Echo", id = 98823, min = 24, side = "H", source = "KL,WQ",
				start = { name = "Bashana Runetotem", c = 1, x = -1087.9, y = -225.0, near = "Thunder Bluff, Elder Rise" }, -- [DB] 9087
				finish = { name = "Muln Earthfury", map = 1412, x = 0.334, y = 0.224, near = "Thunder Bluff, Elder Rise" }, -- [WQ] npc 259118 pin
				needs = { 95664 }, -- Elder Knowledge (prereq audit 2026-12-07, F3)
				before = { { title = "Elder Knowledge", note = "Bring the Relic Guardian's shard to Bashana Runetotem first" } } },
		} },
	-- Open since build 70291 [WN]. The eight quests of Wowhead's zone list [WD] (all level 33, requires 24) and, since
	-- 2026-11-09, the two ways to Heart of Disruption as real steps: Alliance An Alarming Request (92432), Horde Key to the
	-- City (93680) and Blood in the Streets (92434), all requiring 30 [WD]; the Horde follow-up Shrewd Negotiations
	-- (97287). Givers [GG]+[RXP] where Wowhead's page names none (FDB's recorder agrees on Starving Arcane). The chain
	-- links come from Data/AvailableQuests.lua (Wowhead's Series box; Blood in the Streets also needs Dalaran Patrols, 545:
	-- [RXP]+[GG] and the quest's own text). The Alliance follow-up Friend of the Kirin Tor (92459) is listed since
	-- 2026-11-13, when [IV] had its giver, hand-in and level.
	-- Ways in [GG]+[FDB]: the Horde (and RestedXP's Alliance route) use the sewer gate on the Lordamere Lake shore, which a
	-- Dalaran Sewer Key in the group opens; the Alliance can also walk in from Dalaran itself, through the Underbelly past
	-- the tavern (Cantrips & Crows [GG]) to a gated tunnel that needs no key [FDB].
	{ key = "dal", name = "City of Dalaran", forever = true, open = true, side = "B", zone = "Alterac Mountains", -- [Z], [WN]
		hint = "Sewer gate on the Lordamere Lake shore, below the city: a Dalaran Sewer Key in the group opens it. Alliance can also enter from inside Dalaran: down in the Underbelly, the gated tunnel by the tavern.",
		quests = {
			{ title = "Power Overwhelming", id = 92489, min = 24, side = "A", source = "WD",
				start = { name = "High Sorcerer Andromath", c = 0, x = -9010.8, y = 876.6, near = "Stormwind, the Mage Quarter" } }, -- [DB] 5694
			-- Giver: [GG] and [RXP] (npc 5502); the quest text sends the blossom back to her, [FDB] has her as the hand-in.
			{ title = "A Green Sample", id = 92456, min = 24, side = "A", source = "WD,GG,RXP,FDB",
				start = { name = "Shylamiir", c = 0, x = -8721.0, y = 1175.5, z = 98, near = "Stormwind City" } }, -- [DB] 5502
			-- Emissary Jacques (npc 247264): Wowhead's pin 48.3, 60.1 and [RXP]'s point (48.3, 60.2) agree.
			{ title = "An Alarming Request", id = 92432, min = 30, side = "A", source = "WD,RXP,GG",
				start = { name = "Emissary Jacques", map = 1424, x = 0.483, y = 0.601, near = "Southshore, Hillsbrad Foothills" },
				finish = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" } }, -- [WD] npc 269127 pin
			{ title = "Heart of Disruption", id = 92458, min = 24, side = "A", source = "WD,RXP,GG",
				start = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" }, -- [WD] npc 269127 pin
				finish = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" }, -- she takes it back (the audit's player traces)
				needs = { 92432 } }, -- 2026-11-29: An Alarming Request first (available-quests data, [DJ8], [IV]'s chain 92432 > 92458 > 92459)
			-- The Alliance twin of Shrewd Negotiations ([IV] 2026-11-13: Alliance, from 24, start the Image, end Archmage
			-- Celindra, chain 92432 > 92458 > 92459; QuestieDB's player traces name the same two).
			{ title = "Friend of the Kirin Tor", id = 92459, min = 24, side = "A", source = "IV,WT",
				start = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" },
				-- inside: its own objective is "Speak to Archmage Celindra in the City of Dalaran" [WT], and [RXP] has her inside
				-- (a quest database's map point by the entrance is where it puts every npc of an instance)
				finish = { name = "Archmage Celindra", inside = true, near = "inside the city" }, -- npc 252085
				needs = { 92458 } },
			{ title = "Key to the City", id = 93680, min = 30, side = "H", source = "WD,RXP,GG", -- the Grimy Key from the Lordamere Internment Camp
				start = { name = "Magus Wordeen Voidglare", c = 0, x = -44.7, y = -904.6, z = 57, near = "Tarren Mill, Hillsbrad Foothills" }, -- [DB] 2410
				-- handed back to him (the world recorder 2026-12-23: quests[93680].to = n2410; the plan read "turn it in to ?")
				finish = { name = "Magus Wordeen Voidglare", c = 0, x = -44.7, y = -904.6, z = 57, near = "Tarren Mill, Hillsbrad Foothills" } },
			{ title = "Blood in the Streets", id = 92434, min = 30, side = "H", source = "WD,RXP,GG",
				start = { name = "Magus Wordeen Voidglare", c = 0, x = -44.7, y = -904.6, z = 57, near = "Tarren Mill, Hillsbrad Foothills" }, -- [DB] 2410
				finish = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" }, -- [WD] npc 269127 pin
				needs = { 93680 }, -- Key to the City; the available-quests row wants Dalaran Patrols too (cond r545) (prereq audit 2026-12-07, F3, F4)
				before = { { title = "Dalaran Patrols", note = "Magus Wordeen Voidglare's quest in Tarren Mill: turned in, together with Key to the City" } } },
			-- Hand-in: Magus Wordeen Voidglare (the quest's own text and [RXP]).
			{ title = "Heart of Disruption", id = 96984, min = 24, side = "H", source = "WD,RXP,GG",
				start = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" }, -- [WD] npc 269127 pin
				finish = { name = "Magus Wordeen Voidglare", c = 0, x = -44.7, y = -904.6, z = 57, near = "Tarren Mill, Hillsbrad Foothills" }, -- [DB] 2410
				needs = { 92434 } }, -- 2026-11-29: Blood in the Streets first (available-quests data, [DJ8]); it ends at the Image
			-- Wordeen hands it out with the Heart of Disruption turn-in [RXP] (his voice in the text; Wowhead's Series box puts it
			-- after 96984). Hand-in: the Image (the quest's own objective text and [IV], 2026-11-13). Earlier sources: Archmage Celindra inside the city ([RXP], Wowhead's October page) or the Image of
			-- Archmage Modera (Wowhead's tooltip on 2026-11-09).
			{ title = "Shrewd Negotiations", id = 97287, min = 24, side = "H", source = "WD,RXP,IV",
				start = { name = "Magus Wordeen Voidglare", c = 0, x = -44.7, y = -904.6, z = 57, near = "Tarren Mill, Hillsbrad Foothills" }, -- [DB] 2410
				finish = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" },
				needs = { 96984 } }, -- Heart of Disruption (prereq audit 2026-12-07, F3; the available-quests row's prev)
			{ title = "The Grave Knight", id = 96986, min = 24, side = "H", source = "WD",
				start = { name = "Melisara", c = 0, x = -40.5, y = -937.5, near = "Tarren Mill, Hillsbrad Foothills" } }, -- [DB] 2278
			{ title = "Source of Power", id = 96988, min = 24, side = "H", source = "WD",
				start = { name = "Doctor Martin Felben", c = 0, x = 1403.7, y = 426.1, near = "Undercity, the Apothecarium" } }, -- [DB] 11044
			-- Rexxie Copperclutch (npc 268743) stands inside, by the entrance in the Underbelly [RXP]; [GG] and the quest's
			-- text: "near the sewer entrance".
			{ title = "Opportunistic Education", id = 96987, min = 24, side = "H", source = "WD,RXP,GG",
				start = { name = "Rexxie Copperclutch", inside = true, near = "by the entrance, in the Underbelly" } },
			-- Giver: the Image of Archmage Modera ([FDB]'s recorder saw her offer it, [GG], [RXP]). Wowhead: Side None; [GG] says
			-- Alliance, [RXP] has it in the Alliance guide only; [IV] and [DJ5] say Alliance as well: "A" since 2026-11-13.
			{ title = "Starving Arcane", id = 92457, min = 24, side = "A", source = "WD,FDB,GG,RXP,IV",
				start = { name = "Image of Archmage Modera", map = 1421, x = 0.684, y = 0.454, near = "outside the sewer entrance" } }, -- [WD] npc 269127 pin
		} },
	-- Open: the user was inside on 2026-11-09. Eight dungeon quests (2026-11-09): every id is in QuestV2 (70862); [IV] puts
	-- each in "Zone: The Drowned City" with its giver and "Requires level"; [WT]'s text ties it to the city; [DJ] agrees
	-- on every giver. Positions: [IV]'s coordinates, equal (within 0.2) to [WT]'s NPC pins where Wowhead has one.
	-- Chains before them ([DJ], players' notes; the quests' own texts follow them): Horde - Kin'weelay's The Vile Reef
	-- (629), The Gurubashi Legends of Old (95748) and Locating the Lost City (95770) lead to The Drowned City; Commander
	-- Aggro'gosh's Enemies in the Water (95773) with Locating the Lost City to The Only Good Brinescale... Alliance - the
	-- Rebel Camp chain ends with Brother Nimetz's An Acquaintance in Southshore (95786 [IV]), which brings you to Loremaster
	-- Dibbs. Not listed (deliveries after the dungeon, not dungeon quests): A Tale Spun Around the Fire (96078, to Master
	-- Gadrin), Findings for the Explorer's League (95799, to Historian Karnik), The Web of Magic (95798, to Abra Cadabra).
	-- Mazu'kon (npc 264074): [WT]'s pin Mulgore 32.4, 20.6, [IV] 32.5, 20.7, [DJ] and [NF] agree (an earlier note here
	-- said 34.1, 30.4 - wrong).
	{ key = "drown", name = "The Drowned City", forever = true, open = true, side = "B", zone = "Stranglethorn Vale", -- [Z]
		quests = {
			{ title = "The Drowned City", id = 95775, min = 30, side = "H", source = "IV,WT,DJ,NF,GG2",
				start = { name = "Kin'weelay", map = 1434, x = 0.322, y = 0.278, near = "Grom'gol Base Camp" }, -- npc 2519
				needs = { 95770 }, -- Locating the Lost City: this file's note and [DJ]'s required chain (629 > 95748 > 95770)
				before = { { title = "The Vile Reef", note = "Kin'weelay's tablet shard from the Vile Reef (elite murlocs), then The Gurubashi Legends of Old and Locating the Lost City" } } },
			{ title = "The Only Good Brinescale...", id = 95776, min = 30, side = "H", source = "IV,WT,DJ,NF,GG2",
				start = { name = "Commander Aggro'gosh", map = 1434, x = 0.322, y = 0.288, near = "Grom'gol Base Camp" }, -- npc 2464
				needs = { 95773 }, -- Enemies in the Water: [DJ]; in game 2026-11-11 Aggro'gosh listed that quest and not this one
				before = { { title = "Enemies in the Water", note = "Aggro'gosh's 10 Brinescale Tridents, and Kin'weelay's Locating the Lost City" } } },
			{ title = "Ancient Gurubashi Idol", id = 96774, min = 30, side = "H", source = "WH,IV,WT,DJ,NF",
				start = { name = "Mazu'kon", map = 1412, x = 0.324, y = 0.206, near = "Mulgore" } },
			{ title = "Take Two With Water", id = 95787, min = 30, side = "A", source = "IV,WT,DJ,NF,GG2",
				start = { name = "Loremaster Dibbs", map = 1424, x = 0.505, y = 0.570, near = "Southshore" }, -- npc 2277
				needs = { 95786 }, -- An Acquaintance in Southshore (prereq audit 2026-12-07, F3)
				before = { { title = "An Acquaintance in Southshore", note = "Brother Nimetz at the Rebel Camp, Stranglethorn 37.8, 3.5, sends you to Dibbs" } } },
			{ title = "Magics of the Drowned City", id = 95788, min = 30, side = "A", source = "IV,WT,DJ,NF,GG2",
				start = { name = "Loremaster Dibbs", map = 1424, x = 0.505, y = 0.570, near = "Southshore" },
				needs = { 95786 }, -- An Acquaintance in Southshore (prereq audit 2026-12-07, F3)
				before = { { title = "An Acquaintance in Southshore", note = "Brother Nimetz at the Rebel Camp, Stranglethorn 37.8, 3.5, sends you to Dibbs" } } },
			{ title = "Ancient Gurubashi Secrets", id = 97130, min = 34, side = "A", source = "IV,WT,DJ,NF",
				start = { name = "Archmage Timear", map = 1416, x = 0.154, y = 0.740, near = "Dalaran" } }, -- [IV]; [DJ]: by where the Violet Hold stood
			{ title = "Shady Saltseers", id = 95789, min = 34, side = "B", source = "IV,WT,DJ,NF",
				start = { name = "Krazek", map = 1434, x = 0.270, y = 0.772, near = "Booty Bay" } }, -- npc 773
			{ title = "The Saltseer Captain", id = 95791, min = 34, side = "B", source = "IV,WT,DJ,NF",
				start = { name = "Krazek", map = 1434, x = 0.270, y = 0.772, near = "Booty Bay" } },
		} },
	-- Open: the user ran it on 2026-11-10 (SpookieProbe run log: instance 3039, five encounters killed). What opens its
	-- Horde quests (needs) is from that character's log, 2026-11-10: Krom'rosh listed no Eye of Mugg at 41 and 42 and
	-- offered it the second It Is Time, Brother... (95278) was turned in; Da'grosh's list gained A Token of Vengeance
	-- after Bring Me His Head (94768) and the quests beside it; Kreza Darkthorn offered Key Ingredients when Krol'dok
	-- Moulding was turned in ([DJ] has that link too). Tome of Twilight: Tran'gul did not list it at 42 and offered it
	-- at 44 after the same chains - 2026-11-13: the log has it accepted the minute It Is Time, Brother... was turned in beside him, and [DJ5] says that quest opens it, so that is its gate.
	-- Quests (2026-11-09): ids in QuestV2 (70862), "Zone: Krol'dok Stronghold" on [IV], giver from the
	-- source named per line. Positions: [IV] (Riverglades uiMap 2548), Krom'rosh also [WT]'s pin 59.4, 45.5, Ashe
	-- Amberhall [WT]'s pin 66.6, 81.0 = [DJ]. The Krol'dok Moulding (looted inside) starts Krol'dok Moulding (94973 Horde,
	-- 94980 Alliance), which leads to Key Ingredients and the Krol'dok Compound Key [DJ, GG2]. Twilight Mementos (94983):
	-- Sergeant Riftan, npc 258023 ([DJ5]; QuestieDB's player traces and Wowhead's npc pin 30.6, 49.0). Open: Curios of
	-- Curiosity (94998: [DJ8] alone names its giver; added at the user's word 2026-11-29), Krol'dok No More! (94969, Alliance, an escort inside [IV]: no giver).
	{ key = "krol", name = "Krol'dok Stronghold", forever = true, open = true, side = "B", zone = "Riverglades", -- [Z]
		quests = {
			{ title = "Eye of Mugg", id = 94968, min = 40, side = "H", source = "IV,WT,DJ,GG2",
				start = { name = "Krom'rosh", map = 2548, x = 0.594, y = 0.457, near = "Rog'mar" }, -- npc 256418
				needs = { 95278 },
				before = { { title = "It Is Time, Brother...", note = "the end of Da'grosh's chain in the hills west of Rog'mar (The Wayward Warrior, Carving a Path, Bring Me His Head); Krom'rosh takes it and then offers this" } } },
			{ title = "Tome of Twilight", id = 94972, min = 39, side = "H", source = "IV,WT,DJ",
				start = { name = "Tran'gul", map = 2548, x = 0.595, y = 0.440, near = "Rog'mar" }, -- [IV] only
				needs = { 95278 },
				before = { { title = "It Is Time, Brother...", note = "the end of Da'grosh's chain in the hills west of Rog'mar; Krom'rosh takes it, and Tran'gul then offers this" } } },
			{ title = "A Token of Vengeance", id = 94975, min = 38, side = "H", source = "IV,WT,DJ,GG2",
				start = { name = "Da'grosh", map = 2548, x = 0.334, y = 0.380, near = "the hills west of Rog'mar" }, -- [IV] only
				needs = { 94768 },
				before = { { title = "Bring Me His Head", note = "Da'grosh's own chain: The Wayward Warrior, Carving a Path, then Bring Me His Head" } } },
			{ title = "Krol'dok Moulding", id = 94973, min = 38, side = "H", source = "IV,WT,DJ,GG2",
				start = { kind = "item", id = 267137, name = "Krol'dok Moulding", inside = true, near = "looted inside; it starts the quest" } },
			{ title = "Key Ingredients", id = 94974, min = 38, side = "H", source = "IV,WT,DJ,GG2", -- [WT] text: to Kreza Darkthorn
				start = { name = "Kreza Darkthorn", map = 2548, x = 0.599, y = 0.460, near = "Rog'mar" }, needs = { 94973 } }, -- npc 256657 [G]
			{ title = "Eye of Mugg", id = 94982, min = 40, side = "A", source = "IV,WT,DJ,NF,GG2", -- [WT] text: Commander Brant
				start = { name = "Demar Brant", map = 2548, x = 0.667, y = 0.810, near = "Farholde Keep" } }, -- npc 257558, [WT] pin
			{ title = "Tome of Twilight", id = 94984, min = 39, side = "A", source = "IV,WT,DJ,GG2",
				start = { name = "Ashe Amberhall", map = 2548, x = 0.666, y = 0.810, near = "Farholde Keep" }, -- npc 257591
				before = { { title = "A Small Favor", note = "Ashe Amberhall's soulstone quest at the Twilight's Shroud; it cannot be shared" } } },
			{ title = "Vengeance of the Highborne", id = 96771, min = 37, side = "A", source = "IV,WT,DJ,NF",
				start = { name = "Ranath Nightstride", map = 1416, x = 0.179, y = 0.660, near = "Dalaran, the inn" } }, -- npc 268425
			{ title = "Twilight Mementos", id = 94983, min = 38, side = "A", source = "IV,WT,DJ5",
				start = { name = "Sergeant Riftan", map = 2548, x = 0.307, y = 0.491, near = "Riverglades" } }, -- npc 258023
			{ title = "Krol'dok Moulding", id = 94980, min = 38, side = "A", source = "IV,WT,DJ,GG2",
				start = { kind = "item", id = 267137, name = "Krol'dok Moulding", inside = true, near = "looted inside; it starts the quest" },
				finish = { name = "Alphonse Dumas", map = 2548, x = 0.644, y = 0.820, near = "Farholde Keep" } },
			{ title = "Curios of Curiosity", id = 94998, min = 38, side = "A", source = "DJ8,WH", -- the user, 2026-11-29: "..."
				start = { name = "Ashe Amberhall", map = 2548, x = 0.666, y = 0.810, near = "Farholde Keep" },
				finish = { name = "Melanie Sable", map = 2548, x = 0.662, y = 0.832, near = "Farholde Keep" } },
			{ title = "Key Ingredients", id = 94981, min = 38, side = "A", source = "IV,WT,DJ",
				start = { name = "Alphonse Dumas", map = 2548, x = 0.644, y = 0.820, near = "Farholde Keep" },
				needs = { 94980 } }, -- 2026-11-29: Krol'dok Moulding first, as the Horde twin (available-quests data, [DJ8])
		} },
	-- Open: the user was inside on 2026-11-13 (world recorder: instance 2994). The Horde way in is that character's log,
	-- level 50 [G]: Nazeer Bloodpike (npc 4791, Brackenwall Village) offered The Elite of the Elite (95284) with The
	-- Missing Kor'kron (95283, Eitrigg's breadcrumb) neither done nor in the log; Sergeant Ulka (npc 260383, 70.3, 18.9)
	-- offered nothing before it, took it, gave Right Place, Wrong Time (95285, taken and turned in on the spot), then No
	-- Orc Left Behind, then A Little Payback and Blood Red Bandanas (its text: the masks go to Eitrigg in Orgrimmar).
	-- Inside, the same character's run of that evening [G] (and [IV]'s chain box 95454 > 96369 > 95483, [DJ5]): No Orc
	-- Left Behind was turned in inside and The Honor of the Kor'kron taken three seconds later; that one completed
	-- with no npc ("the lesser dragon you just slew" - the Perfumed Note after Blazeroar is [DJ5]'s name for it) and
	-- Bad News for Folkar started with it; Folkar took that and gave Thrall Needs to Know. The Man in the Iron Chains
	-- was offered inside after the dragon ("the way you took down that dragon"), asks for the shackle key The
	-- Questioner carries, and More Valuable Than Gold was taken 14 seconds after it was turned in (its text: "I told
	-- you that I'd make it worth your while to free me"): a gate. It ends at Connery's Trunk in the Moonbrook inn
	-- ([DJ5] 43.4, 67.8; QuestieDB's player traces agree).
	-- Alliance ([IV] 2026-11-13: start, end and chain box on each page; QuestieDB's player traces and Wowhead's npc pin
	-- agree on the givers): Master Mathias Shaw's Our Man in Theramore (95194) > Watch Yer Back (95196) > The Return of
	-- the King? (95198) lead to Sully McCleary (npc 260271, 63.5, 42.3 - not the Sully in the Theramore inn, npc 260146),
	-- who gives The Secret Prison (chain box: after 95198) and A Bit of Wet Work (after the same chain: [DJ5], and its
	-- Horde twin is gated that way in the game); Somber News is given inside when The Secret Prison completes. Not listed:
	-- Shaw Needs To Know (95264) and the State Secrets deliveries (96376, 96377, 96379) - after the dungeon.
	{ key = "alcaz", name = "Alcaz Prison", forever = true, open = true, side = "B", zone = "Dustwallow Marsh", -- [Z]
		quests = {
			{ title = "No Orc Left Behind", id = 95309, min = 48, side = "H", source = "G,IV,WT,DJ",
				start = { name = "Sergeant Ulka", map = 1445, x = 0.703, y = 0.189, near = "outside the prison, Alcaz Island" }, -- npc 260383 [G]
				finish = { name = "Commander Folkar", inside = true, near = "inside the prison" }, -- its own objective text
				needs = { 95285 },
				before = { { title = "The Elite of the Elite", note = "Nazeer Bloodpike in Brackenwall Village, Dustwallow Marsh, sends you to Sergeant Ulka; her Right Place, Wrong Time comes next" } } },
			{ title = "A Little Payback", id = 96332, min = 48, side = "H", source = "G,IV,DJ5",
				start = { name = "Sergeant Ulka", map = 1445, x = 0.703, y = 0.189, near = "outside the prison, Alcaz Island" },
				needs = { 95285 },
				before = { { title = "The Elite of the Elite", note = "Nazeer Bloodpike in Brackenwall Village, Dustwallow Marsh, sends you to Sergeant Ulka; her Right Place, Wrong Time comes next" } } },
			{ title = "Blood Red Bandanas", id = 96334, min = 48, side = "H", source = "G,IV,DJ5",
				start = { name = "Sergeant Ulka", map = 1445, x = 0.703, y = 0.189, near = "outside the prison, Alcaz Island" },
				finish = { name = "Eitrigg", map = 1454, x = 0.343, y = 0.394, near = "Orgrimmar, Grommash Hold" }, -- npc 3144, [DB]
				needs = { 95285 },
				before = { { title = "The Elite of the Elite", note = "Nazeer Bloodpike in Brackenwall Village, Dustwallow Marsh, sends you to Sergeant Ulka; her Right Place, Wrong Time comes next" } } },
			{ title = "The Honor of the Kor'kron", id = 95454, min = 48, side = "H", source = "G,IV,WT,DJ",
				start = { name = "Commander Folkar", inside = true, near = "inside the prison; No Orc Left Behind ends with him" }, -- [DJ] npc 260386
				finish = { name = "the Perfumed Note", inside = true, near = "after Blazeroar" } }, -- [DJ5]
			{ title = "Bad News for Folkar", id = 96369, min = 48, side = "H", source = "G,IV,WT,DJ5",
				start = { name = "the Perfumed Note", inside = true, near = "after Blazeroar" },
				finish = { name = "Commander Folkar", inside = true, near = "inside the prison" },
				needs = { 95454 } },
			{ title = "Thrall Needs to Know", id = 95483, min = 48, side = "H", source = "G,IV,WT,DJ5",
				start = { name = "Commander Folkar", inside = true, near = "inside the prison" },
				finish = { name = "Thrall", map = 1454, x = 0.317, y = 0.378, near = "Orgrimmar, Grommash Hold" }, -- npc 4949, [DB]
				needs = { 96369 } },
			{ title = "The Man in the Iron Chains", id = 96335, min = 48, side = "B", source = "G,IV,WT,DJ5",
				start = { name = "Mason Connery", inside = true, near = "a prisoner inside, after Blazeroar" },
				finish = { name = "Mason Connery", inside = true, near = "with the shackle key from The Questioner" },
				goal = "Recover the Alcaz Shackle Key from The Questioner in Alcaz Prison." }, -- the game's own objective line [G]
			{ title = "More Valuable Than Gold", id = 96337, min = 48, side = "B", source = "G,IV,WT,NF,DJ5",
				start = { name = "Mason Connery", inside = true, near = "once you free him" }, -- [NF]
				finish = { name = "Connery's Trunk", map = 1436, x = 0.434, y = 0.679, near = "the Moonbrook inn, Westfall" }, -- object 611086
				needs = { 96335 } },
			{ title = "The Secret Prison", id = 95262, min = 48, side = "A", source = "IV,WT,DJ5",
				start = { name = "Sully McCleary", map = 1445, x = 0.635, y = 0.423, near = "just outside Theramore" }, -- npc 260271
				finish = { name = "where you learn the king's fate", inside = true }, -- its objectives [WT]: explore the prison, learn what became of Varian Wrynn
				needs = { 95198 },
				before = { { title = "Our Man in Theramore", note = "Master Mathias Shaw in Stormwind sends you to Sully McCleary in the Theramore inn; Watch Yer Back and The Return of the King? follow" } } },
			{ title = "Somber News", id = 95263, min = 48, side = "A", source = "IV,DJ5",
				-- No needs = { 95262 } on purpose: The Secret Prison has a gate of its own outside the dungeon, and the plan
				-- for a chain reads only the last quest's gate - it would send a player to Sully for a quest he does not
				-- offer yet (review of 0.99.101). The start line says where it comes from.
				start = { name = "where you learn the king's fate", inside = true, near = "The Secret Prison ends there" },
				finish = { name = "Sully McCleary", map = 1445, x = 0.635, y = 0.423, near = "just outside Theramore" } },
			{ title = "A Bit of Wet Work", id = 96381, min = 48, side = "A", source = "IV,WT,DJ5",
				start = { name = "Sully McCleary", map = 1445, x = 0.635, y = 0.423, near = "just outside Theramore" },
				needs = { 95198 }, -- [DJ5]'s chain for it; its Horde twin A Little Payback is gated the same way in the game
				before = { { title = "Our Man in Theramore", note = "Master Mathias Shaw in Stormwind sends you to Sully McCleary in the Theramore inn; Watch Yer Back and The Return of the King? follow" } } },
			{ title = "The Dragon's Journal", id = 96772, min = 46, side = "A", source = "IV,WT,DJ5",
				start = { name = "Archmage Lan'dalock", map = 1416, x = 0.153, y = 0.739, near = "Dalaran" } }, -- npc 20735
		} },
	-- Not seen open in the game yet. Quests (2026-11-09, audit of 2026-11-13): ids in QuestV2 (70862) and "Zone: Blackmaw Hold" on [IV];
	-- givers from [WT]'s text (which names them) and [DJ] (positions = [WT]'s pins: Nara Wildmane 75.6, 31.2, Mathrengyl
	-- Bearwalker 35.2, 8.6, Ekkal 41.8, 38.8). Beneath Nordrassil comes first [DJ]: 92346 Horde from Jediga, 92345
	-- Alliance from Commander Truesong (npc 239822, Azshara 11.8, 78.4: [IV] 2026-11-13, [WT]'s pin, QuestieDB's player
	-- traces); whether it is a gate or only a way there is not known. Claws That Rend, Tusks that Gore: Ogtinc gives
	-- and takes it (its own text, [DJ5], QuestieDB's player traces). Open, no giver known: The Twin Bears (92066, to
	-- Lorekeeper Nok at Ursolan), Blackmaw Reclamation (92065, to Gatekeeper Rageroar at Ursolan).
	-- 2026-11-29 (DungeonJournal 2.1.8 [DJ8], with QuestieDB's player traces a second source; each id in the client's
	-- quest table, its text on Wowhead Forever's tooltip "Recover a Blackmaw Ritual Totem from Blackmaw Hold"): Blackmaw
	-- Magic from Archmage Timear (97173, Alliance) and Muln Earthfury (97198, Horde), the totem from Elder Shaman
	-- Bloodmane inside; A Lost Memento (92070) from the Feathered Charm Necklace (item 249698) looted inside, to Unele at
	-- Ursolan.
	{ key = "bmh", name = "Blackmaw Hold", forever = true, open = true, side = "B", zone = "Azshara", -- [Z]
		quests = {
			{ title = "Get to the Roots of It", id = 92343, min = 45, side = "H", source = "IV,WT,DJ",
				start = { name = "Nara Wildmane", map = 1456, x = 0.756, y = 0.310, near = "Elder Rise" }, -- npc 5770
				needs = { 92346 }, -- Beneath Nordrassil (Horde) (prereq audit 2026-12-07, F3)
				before = { { title = "Beneath Nordrassil", note = "Jediga in Valormok, Azshara, sends you to Nara Wildmane" } } },
			{ title = "Get to the Roots of It", id = 92344, min = 45, side = "A", source = "IV,WT,DJ",
				start = { name = "Mathrengyl Bearwalker", map = 1457, x = 0.354, y = 0.084, near = "Cenarion Enclave" }, -- npc 4217
				needs = { 92345 }, -- Beneath Nordrassil (Alliance) (prereq audit 2026-12-07, F3)
				before = { { title = "Beneath Nordrassil", note = "Commander Truesong in southern Azshara, 11.8, 78.4, sends you to Mathrengyl Bearwalker" } } },
			{ title = "Claws That Rend, Tusks that Gore", id = 92069, min = 45, side = "B", source = "IV,WT,DJ5",
				start = { name = "Ogtinc", map = 1447, x = 0.424, y = 0.426, near = "above the Ruins of Eldarath" } }, -- npc 8405, [DB]
			{ title = "Blackmaw Pouches", id = 97327, min = 55, side = "B", source = "IV,WT,DJ", -- [IV]: Both; [DJ]: seen by Horde
				start = { name = "Ekkal", map = 1447, x = 0.418, y = 0.388, near = "Ruins of Eldarath" } }, -- npc 235903
			{ title = "Blackmaw Magic", id = 97173, min = 52, side = "A", source = "Q,DJ8,WH",
				start = { name = "Archmage Timear", map = 1416, x = 0.154, y = 0.740, near = "Dalaran" } }, -- npc 31439
			{ title = "Blackmaw Magic", id = 97198, min = 52, side = "H", source = "Q,DJ8,WH",
				start = { name = "Muln Earthfury", map = 1412, x = 0.334, y = 0.224, near = "Thunder Bluff, Elder Rise" } }, -- npc 259118
			{ title = "A Lost Memento", id = 92070, min = 47, side = "B", source = "Q,DJ8,WH",
				start = { kind = "item", id = 249698, name = "Feathered Charm Necklace", inside = true, near = "looted from satyrs and imps inside; it starts the quest" } },
		} },
	-- Not seen open in the game yet. Quests (2026-11-09, audit of 2026-11-13): ids in QuestV2 (70862) and "Zone: The Shaper's Terrace" on
	-- [IV]. Givers of the four added on 2026-11-13: [DJ5] (a quest site's pages; the hand-ins from a player in the game)
	-- and QuestieDB's player traces agree. Open: Digestible Research (95790, Alliance: from an object inside, one
	-- player's screenshot [DJ5]). No source names a quest that must come before any of them.
	{ key = "shaper", name = "The Shaper's Terrace", forever = true, open = true, side = "B", zone = "Un'Goro Crater", -- [Z]; name: the client's
		quests = {
			{ title = "Crystalline Elements", id = 95928, min = 55, side = "H", source = "IV,WT,DJ", -- [WT] text names her
				start = { name = "Mayena Earthseeker", map = 1412, x = 0.348, y = 0.222, near = "Mulgore" } }, -- npc 263445, [WT] pin
			{ title = "Essence of Seeping Slimes", id = 97049, min = 55, side = "H", source = "IV,DJ5",
				start = { name = "Chemist Fuely", map = 1458, x = 0.477, y = 0.728, near = "Undercity, the Apothecarium" } }, -- npc 10136, [DB]
			{ title = "The Dark Crystal", id = 95926, min = 55, side = "H", source = "IV,DJ5",
				start = { name = "Master Apothecary Faranell", map = 1458, x = 0.487, y = 0.694, near = "Undercity, the Apothecarium" } }, -- npc 2055, [DB]
			{ title = "Panic at the Digsite", id = 95924, min = 55, side = "A", source = "IV,DJ5",
				start = { name = "Curator Thorius", map = 1455, x = 0.715, y = 0.157, near = "Ironforge, the Hall of Explorers" } }, -- npc 8256, [DB]
			{ title = "Mapping the Way Forward", id = 95925, min = 55, side = "A", source = "IV,DJ5",
				start = { name = "Curator Thorius", map = 1455, x = 0.715, y = 0.157, near = "Ironforge, the Hall of Explorers" } },
		} },
}
