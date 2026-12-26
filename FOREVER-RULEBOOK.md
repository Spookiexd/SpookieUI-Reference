# WoW Forever addon rulebook

Working rules for writing SpookieUI (and any other addon) for WoW Forever.
Compiled 2026-09-21 from four research reports in `docs/research/`:

| # | Report | Basis |
|---|---|---|
| 01 | `01-forever-client-differences.md` | EllesmereUI v9.2.2 source: every Forever gate, framework conventions |
| 02 | `02-nameplates-castbars-secret-values.md` | EllesmereUI nameplate, cast bar and secret-value code |
| 03 | `03-map-quest-minimap-data-apis.md` | EllesmereUI map/quest/minimap/tooltip/data code + 50 in-game probes |
| 04 | `04-web-research-forever-and-api.md` | Web: Blizzard posts, wiki, forums, GitHub (URLs in the report) |

Local references:
- `references/EllesmereUI-v9.2.2/` - the addon suite studied.
- `references/wow-ui-source-forever/` - Blizzard's own exported UI code for client 1.60.1
  (`Gethe/wow-ui-source`, branch `forever`). `Interface/AddOns/Blizzard_APIDocumentationGenerated/`
  is the authoritative list of which API functions and events exist. **Check here before using an API.**

Confidence tags used below:
- **[SRC]** read in addon source or in Blizzard's exported UI source.
- **[WEB]** stated by a web source; see report 04 for the URL.
- **[OPEN]** not verified by anyone we can cite. Probe in-game before relying on it.

- **[LIVE]** measured in the live client with SpookieProbe. See section 13. This beats every other tag.

---

## 1. What the client is

- Official Blizzard product "World of Warcraft: Forever". Beta since 2026-09-17, release planned 2026-11-04. [WEB]
- A fork of the **retail 12.1 (Midnight) client** with vanilla-era content, not a Classic Era client. [SRC][WEB]
- Client version `1.60.1`, build 69913, **Interface 16001**, internal game type **`camelot`**. [SRC]
- Installs as product `wow_classic_beta` in the `_classic_beta_` folder. [WEB]
- Beta level cap 20, later 30; final cap 60. New race (Skyborne), new zone and dungeons, quests added and removed
  relative to vanilla. [WEB]

Consequence: **write against the retail 12.1 API** (`C_Spell`, `C_Item`, `C_Container`, `C_UnitAuras`,
`C_QuestLog`, `TooltipDataProcessor`; not the modern `Menu` system from addon code, see 5.4). Classic-era globals are mostly gone. Old
vanilla/Classic addon code and tutorials do not apply.

## 2. Detecting the client

- `select(4, GetBuildInfo())` in the range **16000-16999** means Forever. [SRC][WEB]
- `WOW_PROJECT_ID` is `1` (Mainline), same as retail. Never use it to tell the two apart. [SRC][WEB]
- Trap: code that tests `interface >= 100000` to mean "retail" takes its Classic path on Forever. [WEB]
- Prefer capability checks (`if C_Foo and C_Foo.Bar then`) over client checks wherever possible. [SRC]
- **[2026-10-05 note, SRC + WEB, contradicts the WOW_PROJECT_ID line above for builds >= 70170]** Since build 70170
  (2026-10-02) `WOW_PROJECT_ID == WOW_PROJECT_CAMELOT` on Forever (ElvUI Initialize.lua:110, commit 835c003; Plater,
  Details, Bagnonium broke on it). Our live dump (69913) still shows 1. Use
  `(WOW_PROJECT_CAMELOT and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT) or (iface >= 16000 and iface < 20000)`, and never read
  `WOW_PROJECT_ID == WOW_PROJECT_MAINLINE` as "has retail APIs". See docs/research/forever-addons-techniques.md section 3.

## 3. TOC rules

- `## Interface: 16001`. A shared retail+Forever addon lists both: `## Interface: 120100, 16001`. [SRC]
- TOC file suffix for a Forever-only TOC: `AddonName_Camelot.toc`. [WEB]
- `## AllowLoadGameType: standard` = retail only. `mainline` = retail and Forever. `camelot` = Forever only
  (Blizzard uses it for `Blizzard_SwingTimer`). Also works per file: `File.lua [AllowLoadGameType standard]`. [SRC][WEB]
- `## Category:`, `## Group:`, `## IconTexture:`, `## Dependencies:`, `## LoadOnDemand: 1` all work. [SRC]
- Do not list `Bindings.xml` in the TOC; the client loads it on its own. [SRC]
- `## LoadSavedVariablesFirst: 1` exists (added 11.1.5). Questie's Forever port turns it on. [WEB]

## 4. Loading and /reload

- Editing existing `.lua`/`.xml`: `/reload` is enough. [WEB, high confidence]
- Editing the `.toc` or adding new files listed in it: `/reload` is enough since patch 9.0.1, documented for
  Windows. [WEB]
- A brand-new addon folder: per the wiki and a 2020 Wowhead article `/reload` picks it up too. No source tests this
  on 12.x or Forever specifically. [OPEN - one in-game test settles it]
- The wiki's `C_UI.Reload` page still prints the old "restart needed for new files" rule. That text predates 9.0.1
  and is where the opposite claim comes from. [WEB]
- `ReloadUI()` / `C_UI.Reload()` needs a hardware event: call it only from a click handler, never from a timer or
  event. Forever IS stricter: a bare `ReloadUI()` in our own Button's OnClick was blocked (ADDON_ACTION_BLOCKED
  'Reload()', report 20261123-020740, the map question) [LIVE 2026-11-23]. Reload only through the secure
  `/reload` macro button (Setup.CoverWithReload, Setup.Notice reload = true, Panel's header Reload). EllesmereUI uses a macro button
  (`InsecureActionButtonTemplate`, `macrotext="/reload"`) on Forever. [SRC]

## 5. Known beta bugs (as of build 69913)

### 5.1 SavedVariables do not load reliably
- **[LIVE 2026-09-27] Fixed in build 70009.** SpookieProbe 0.3.8 after a full client exit + start:
  `(login). SavedVariables: account LOADED serial 7 | character LOADED serial 6`; `/reload` too (serial 6/5).
  Matches imperial64/forever-addon-dev PR #7, which also measured that without `## LoadSavedVariablesFirst: 1`
  the client replaces the global at `ADDON_LOADED` (a file-scope `local db = X` is stranded). The rest of this
  section describes build 69913 and is kept as history.
- Files are **written** correctly at logout, but the client often fails to **read them back** at startup. Reports
  differ on whether `/reload` also loses data. Intermittent. No Blizzard acknowledgement found. [WEB]
- EllesmereUI gives up on persistence on Forever entirely (nils its 22 stores at `PLAYER_LOGOUT`, disables
  profiles and every reload prompt). It offers no working pattern to copy. [SRC]
- Rules for us:
  1. Every feature must work from defaults with an empty DB.
  2. Anything that can be rebuilt from live APIs at login (current character's quest state) is rebuilt, not trusted
     from disk.
  3. Alt progression depends on this bug. Measure the failure pattern with the probe addon before designing it.
  4. Since files are written correctly, data can still be read **outside** the game (useful for the probe addon).
  5. Known community workarounds exist (ForeverSVFix, `sv_bridge.py`, export strings; macros created with
     `CreateMacro` persist). Treat as last resort. [WEB]

### 5.2 Secure snippets do not compile (fixed: they work on build 70205+, measured 2026-10-05)
- **[LIVE 2026-10-05, SpookieProbe `/probe securetest`, build 70205]** On the current client:
  1. `SecureHandler:Execute` snippets run out of combat (the snippet set attribute 42).
  2. `RegisterStateDriver(f, ..., "[combat] in; out")` ran its `_onstate` snippet at the start and at the end of a
     fight (drvcount 3) - the issue-74 "dispatch never fires" claim does not hold here.
  3. A SecureActionButton `type="attribute"` (`attribute-frame` = a `RegisterUnitWatch` layer, `attribute-name`
     "unit", `attribute-value` "player"), clicked with the mouse **in combat**, showed the layer within ~0.15 s.
     Writing "none" the same way in combat also ran (the hide itself was not confirmed by eye; same mechanism).
  4. **Not measured** (no result came back): a click snippet (`SecureHandlerClickTemplate` / WrapScript) that
     re-points another button's attributes (`spell`, `type`) in combat. Do not rely on attribute changes made by
     click snippets in combat until a probe shows them.
  Rule now: snippets may be used out of combat. In combat, rely only on item 3 style mechanics - secure clicks
  that write an attribute, unit watch / state drivers that show and hide - and on buttons armed beforehand. The
  classic spellbook is built that way (section "Classic spellbook" below). The rest of this section describes build
  69913 and is kept as history.
- Every `WrapScript`, `_onstate-*`, `SecureHandler:Execute`, `initialConfigFunction` body throws. The client lacks
  the C-side `loadstring_untainted`. Breaks Bartender4, GSE, custom raid frames. [SRC][WEB]
- Still works: `SecureActionButtonTemplate` with plain attributes, `SetOverrideBindingClick`,
  `RegisterStateDriver(frame, "visibility", ...)`. [SRC]
- How to detect it is disputed: EllesmereUI 9.2.2 tests `type(_G.loadstring_untainted) == "function"`; a web source
  says that global is scrubbed to nil on every client. [OPEN]
- Rule: SpookieUI uses **no secure snippets**. None of the planned modules need them.
- **[2026-10-05 note, SRC + WEB, contradicts the above for builds >= 70009; not yet measured by us]** The cause was
  `Blizzard_EnvironmentCleanup.toc` depending on the restricted environment only for `classic, standard`; build 70009
  changed it to `## OptionalDep: Blizzard_RestrictedAddOnEnvironment` (seen in Gethe wow-ui-source `forever` at 70205;
  our local copy is still 69913). Confirmed in game on 70009 by Thunderz96 (forever-bugs #74), GSE (commit f5da9f7b) and
  EllesmereUI (removed every snippet gate, PR #2143). ElvUI, EllesmereUI 9.3.6, Bartender4, Dominos and Grid2 now run
  `_onstate-page`, WrapScript and Execute ungated on Forever. One unreproduced comment (#74) says `_onstate-*` dispatch
  from `RegisterStateDriver` does not fire; shipping stance paging contradicts it. `type(loadstring_untainted)` is nil on
  every client by design and is not a test. The "no snippets" rule stands until `/probe secure` (extended per
  docs/research/forever-addons-techniques.md section 8) passes on the live build. Snippet-free combat show/hide that works
  regardless: `RegisterUnitWatch` + a `type="attribute"` click writing `unit` = "player"/"none" (same report, section 1-2).

### 5.3 Smaller quirks
- The client stops delivering Lua errors after 100 in a session. [WEB]
- `DefaultPanelFlatTemplate` renders a broken header. [WEB]
- Recent retail icon file IDs (7xxxxxx) are not shipped and render as green squares. Use classic-era icons or
  atlases verified with `C_Texture.GetAtlasInfo`. [SRC]
- A FontString with no font errors on `SetText`. Call `SetFont` or pass a font template first. [SRC]

### 5.4 Blizzard's menu system crashes the client when an addon opens it (build 70338, 2026-10-10) [LIVE]
- **Blizzard's Menu (`MenuUtil.CreateContextMenu`) called from addon code crashes the client on build 70338**: a Fatal
  Error, "Assertion failure! ((((t))->tt_) == (((5))))", `lua-5.1/src/ldebug.c` line 747, with the Lua stack in
  `Blizzard_Menu/Menu.lua:2212 MenuManagerMixin:AcquireMenu` <- `Menu.lua:2656 OpenContextMenu` <- `MenuUtil.lua:161
  CreateContextMenu`. Two crash logs, both SpookieUI 0.87.x: `reports-inbox/crashes/2026-10-10_21.53.11_Error_59160.txt`
  (the map button, `Modules/Guide/Navigation.lua:2260`) and `2026-10-10_23.44.43_Error_12552.txt` (a right-click on an
  Auction House sell row, `Modules/AuctionHouse/Sell.lua:640`). Both calls ran inside our `ns.Guard` pcall: an engine
  assertion is not a Lua error, no pcall catches it, the client process dies.
- So nothing of ours may reach `Blizzard_Menu/Menu.lua`: no `MenuUtil.*`, `Menu.GetManager` / `Menu.ModifyMenu`,
  `MenuResponse`, no `DropdownButton` or a template built on `DropdownButtonMixin` (`WowStyle1DropdownTemplate`,
  `WowStyle1FilterDropdownTemplate`, `WowStyle2DropdownTemplate`, `SpellBookSettingsDropdownTemplate`, ...: their click
  opens the same manager), no `:SetupMenu` / `:GenerateMenu` / `:OpenMenu`, no `UIDropDownMenu` / `EasyMenu`.
- **Use `ns.ContextMenu(owner, generator)`** (at the pointer, `MenuUtil.CreateContextMenu`'s shape and the description
  calls we use: CreateTitle / CreateButton / CreateRadio / CreateCheckbox / CreateDivider / SetEnabled / SetResponse,
  submenus, `ns.MenuResponse`), `ns.DropdownMenu` (under its owner) or `ns.MenuButton` (a dropdown button of ours), all
  in `SpookieUI/UI/ContextMenu.lua`. `docs/harness/lint.lua` fails any file that names Blizzard's menu system.
- Lost with it: the "Wowhead link" entry we added to the quest log's own title menu (`Menu.ModifyMenu`); the Wowhead
  button in a quest's details stays.

## 6. Secret values (Midnight combat restrictions) - they apply on Forever

Health, power, combo points, aura data, enemy cast times, other units' identity, threat, and geometry getters
inside the nameplate tree can come back as opaque **secret values**, including in open-world combat. [SRC][WEB]

1. **Illegal on a secret:** `==`, `~=`, `<`, arithmetic, `..`, `if x`, `not x`, `x and y`, `x or y`, table key,
   `#`, `tostring` for logic.
2. **Legal on a secret:** `type(x)`, `issecretvalue(x)`, storing it, passing it to a widget setter, passing it as
   an argument to `string.format` / `FontString:SetFormattedText`.
3. "Is it nil?" -> `type(x) == "nil"`. Never `x == nil`, never `if x`.
4. Call `issecretvalue(x)` **before** any comparison or arithmetic, and have a clean fallback when it is secret.
5. Boolean -> visuals without branching: `SetAlphaFromBoolean`, `C_CurveUtil.EvaluateColorValueFromBoolean`.
6. Time math -> never in Lua. Use duration objects (`UnitCastingDuration`, `UnitChannelDuration`,
   `UnitEmpoweredChannelDuration`) with `StatusBar:SetTimerDuration(dur)` and
   `fs:SetFormattedText("%.1f", dur:GetRemainingDuration())`.
7. Never decide "cast ended" by re-reading the API; use the STOP/FAILED/INTERRUPTED events.
8. Never write fields onto Blizzard frames (nameplates above all). Use weak-keyed side tables.
9. Check `frame:IsForbidden()` before touching any Blizzard nameplate widget; `pcall` speculative reads.
10. Shim for safety: `local issecretvalue = issecretvalue or function() return false end`.
11. `COMBAT_LOG_EVENT_UNFILTERED` is not available to addons. Alternatives: `C_DamageMeter`, `UNIT_COMBAT`,
    `PLAYER_SWING`, `C_SwingTimer`. [WEB][SRC]
12. Addon messaging is locked down in instances/combat on 12.x; untested on Forever. [WEB][OPEN]

Full pattern table with file:line citations: report 02, section 4.

## 7. Nameplates and cast bars

- Attach via `NAME_PLATE_UNIT_ADDED` / `NAME_PLATE_UNIT_REMOVED` + `C_NamePlate.GetNamePlateForUnit(unit)` (returns
  nil for protected plates). Blizzard's cast bar is `plate.UnitFrame.castBar`. [SRC]
- Cast timer text recipe: own FontString per plate, fed by `SetFormattedText("%.1f", dur:GetRemainingDuration())`,
  refreshed ~10 Hz from a looping AnimationGroup that stops itself when no cast is active (no permanent OnUpdate). [SRC]
- 12.1 aura buttons on plates come from engine `AuraContainer` frames, not `C_UnitAuras` loops. Plater currently
  hits an error there on Forever. [SRC][WEB]
- [OPEN] Anchoring our FontString to Blizzard's `castBar` (EllesmereUI replaces the whole plate and never does
  this); whether the duration getters return nil cleanly when a cast ends.

## 8. Map, quests, minimap

- Present and called unguarded by EllesmereUI on Forever: `C_Map.GetBestMapForUnit`, `C_Map.GetPlayerMapPosition`,
  `C_QuestLog.GetNumQuestLogEntries/GetInfo/IsComplete`, `GetInstanceInfo`, `IsInInstance`, `C_Item.*`,
  `C_Container.*`, `C_MerchantFrame.GetItemInfo`, `C_TooltipInfo.*`, `TooltipDataProcessor`, `MenuUtil`. [SRC]
- Documented in Blizzard's Forever API docs (existence only; whether the server returns data is [OPEN]):
  `C_Map.SetUserWaypoint`, `C_SuperTrack.*`, `C_TaxiMap.GetAllTaxiNodes/GetTaxiNodesForMap`,
  `C_QuestLog.IsQuestFlaggedCompleted/GetAllCompletedQuestIDs/GetQuestsOnMap`,
  `C_QuestLine.GetAvailableQuestLines` (quest start x/y per map). [WEB]
- Position `nil` or `(0,0)` means "no position" - what instances report. [SRC]
- **The client has no quest database**: no prerequisite chains, no quest-giver list, no NPC coordinates. A quest
  guide needs its own data. QuestieDB (`Questie/QuestieDB`, has a `forever` branch) has **no license file**; do not
  copy it without permission. Depending on it as an optional addon through its public API is the clean route.
  Forever's quest set differs from vanilla (added and removed quests). [WEB]
- Unit tooltips expose structured quest lines (quest ID, completed, fulfilled/required). [SRC]
- Taint rules (first two confirmed by EllesmereUI's tester taint logs): never call
  `ObjectiveTrackerFrame:Update()`; never call `ShowQuestComplete()`; never `Hide()/Show()` Blizzard POI buttons;
  never reparent Blizzard frames while the map opens; `SetPassThroughButtons` on pins is protected. EllesmereUI
  removed its `C_SuperTrack` setter because it tainted world-map pins. [SRC]
- Therefore: start with plain overlay pins on `WorldMapFrame.ScrollContainer.Child` and our own arrow
  (position + `GetPlayerFacing()`); treat Blizzard waypoints/supertracking as opt-in until probed. [inference]
- Minimap pins: keep pin frames unnamed or `pin`-prefixed (EllesmereUI sweeps named buttons into a flyout); do not
  rely on `GetMinimapShape()`. [SRC]

## 9. Game systems

- No specializations: `GetSpecialization*` globals are missing. Nine vanilla classes (plus new race/class combos). [SRC][WEB]
- Combo points are the only class resource and come back secret; read `GetComboPoints("player","target")`. [SRC]
- Hunters use mana. Ranged and ammo slots exist on the character sheet (`CharacterRangedSlot`, `CharacterAmmoSlot`). [SRC]
- Native swing timer API: `PLAYER_SWING`, `C_SwingTimer.*`. [SRC]
- No Mythic+, Great Vault, skyriding, item upgrades or expansion landing page. New: a Camp system. [SRC]
- Level cap, talents, Encounter Journal, Group Finder behaviour: [OPEN].

## 10. Architecture conventions for SpookieUI

Adopted from EllesmereUI where they fit a small addon: [SRC for the pattern, our choice to adopt]
1. One core + independent modules, each toggleable, each in its own file(s). No Ace3.
2. `OnInitialize` at `ADDON_LOADED` (DB ready), `OnEnable` at `PLAYER_LOGIN`.
3. Create event/ticker frames at file scope (CPU is billed to the addon whose main chunk created the frame).
4. No permanent `OnUpdate`. Use tickers that disarm themselves; register events only while needed;
   `RegisterUnitEvent` for unit-scoped events.
5. Guard optional events with `C_EventUtils.IsEventValid(ev)`; an unknown event name is a hard error.
6. One account-wide SavedVariable; per-character data at its root keyed `Name-Realm`.
7. Slash commands as the primary UI entry; avoid requiring `/reload` for settings to apply.
8. Everything in the addon is English.
9. Before using any API: confirm it in `references/wow-ui-source-forever/`, and if its data matters, probe it
   in-game first.

## 11. Developer tooling

- `/dump`, BugSack + !BugGrabber work on Forever. `/fstack`, `/etrace`, `/tinspect`, `/api` are in the shared UI
  source; untested on Forever. [WEB][OPEN]
- `/console taintLog 2` for taint investigation. [SRC]
- Community kits worth reading: `Thunderz96/forever-addon-kit` (MIT), `Atraeau/WoW-Addons` (`/apiexport`). [WEB]

## 12. Open questions for the probe addon

Highest value first. Exact commands: report 03 section 12 (50 probes), report 01 section 11, report 02 section 8.3.

1. SavedVariables: failure pattern across `/reload`, logout, exit, alt swap; account-wide vs per-character; size.
2. Does a brand-new addon folder / new file load on `/reload`?
3. Completed-quest APIs return real data? Are quest IDs the vanilla IDs? Dungeon quest tags?
4. uiMapIDs (Classic 14xx or retail)? Map geometry APIs for pin placement?
5. `C_TaxiMap` and `C_QuestLine.GetAvailableQuestLines` return data?
6. Waypoint + supertrack: works, and taints the map or not?
7. Enemy cast values secret in open-world combat? Duration getters nil at cast end? Anchoring to `castBar` safe?
8. Does ammo exist (item class Projectile, ammo slot)? Merchant APIs at a vendor.
9. Encounter Journal / Group Finder present? `GetInstanceInfo()` inside a vanilla dungeon.
10. Which pin atlases exist (`TaxiNode_Neutral`, `QuestNormal`, ...)?
11. Level cap, `WOW_PROJECT_ID`, bare `ReloadUI()` from a click, secure snippet detection.

## 13. Verified in the live client [LIVE]

### 2026-09-21, build 69913, `/probe vendor` at Jazzik (Ratchet), level 18 character
- SpookieProbe loads and runs; the report window and copy-out work.
- **uiMapIDs are the Classic Era IDs**: The Barrens is `1413`. Do not use retail map IDs.
- `C_Map.GetPlayerMapPosition` returns full-precision coordinates in the open world (0.6195, 0.3878).
- **NPC IDs are the vanilla IDs**: `UnitGUID("npc")` = `Creature-0-6782-1-60297-3498-...`, NPC ID 3498 = Jazzik.
  GUID format is the retail one (`Creature-0-<server>-<instance/continent>-<zoneUID>-<npcID>-<spawnUID>`);
  field 4 is `1` = Kalimdor.
- `UnitName("npc")` and `UnitGUID("npc")` work while a merchant window is open, and are not secret out of combat.
- **Ammo exists.** `Enum.ItemClass.Projectile = 6`, subclass `2` = Arrow, `3` = Bullet, equip loc `INVTYPE_AMMO`.
  `INVSLOT_AMMO = 0`; `GetInventoryItemID("player", 0)` returns the equipped ammo (2515 Sharp Arrow).
  `Enum.ItemClass.Quiver = 11`. `INVSLOT_RANGED = 18`.
- Item IDs are the vanilla IDs (2512 Rough Arrow, 2516 Light Shot, 159 Refreshing Spring Water).
- Merchant scanning works: `GetMerchantNumItems()`, `GetMerchantItemID(i)`, `GetMerchantItemLink(i)`, and
  `C_MerchantFrame.GetItemInfo(i)` returns a table:
  `name, price, stackCount, numAvailable (-1 = unlimited), texture, isPurchasable, isUsable, hasExtendedCost, isQuestStartItem`.
  `CanMerchantRepair()` works.
- "Sells ammo" test for a vendor: any merchant item whose `select(6, C_Item.GetItemInfoInstant(itemID)) == 6`.
- Item links use the 12.x colour token form `|cnIQ1:|Hitem:...|h[Name]|h|r`, not `|cffxxxxxx`. Never parse links
  by hex colour.

### 2026-09-21, `/probe npc` at Mebok Mizzyrix (Ratchet)
- **Quest IDs are the vanilla IDs**: `GetQuestID()` on the quest detail page = `1491` "Smart Drinks". NPC ID 3446.
- `GetQuestID()` and `GetTitleText()` answer only while a quest page (detail/progress/reward) is open; on the NPC's
  first page they return `0` and `""`.
- This NPC opens the **quest greeting page, not gossip**: `C_GossipInfo.GetAvailableQuests/GetActiveQuests/GetOptions`
  all return `{}` while `GetNumAvailableQuests()` = 1 and `GetNumActiveQuests()` = 1. Quest givers must be read
  through both paths: `C_GossipInfo.*` (event `GOSSIP_SHOW`) and the legacy greeting API `GetAvailableTitle(i)`,
  `GetAvailableQuestInfo(i)` (5th return = questID), `GetActiveTitle(i)`, `GetActiveQuestID(i)` (event
  `QUEST_GREETING`). Blizzard's own `QuestFrame.lua` on the forever branch uses those four. Their live return
  values are still to be probed.
- `UnitName`/`UnitGUID` for `"npc"` and `"target"` agree and are readable out of combat.

### 2026-09-21, `/probe npc` at Tonga Runetotem (Crossroads), after a GitHub pull + `/reload`
- **Dev loop confirmed**: edited `.lua` files pulled on the gaming PC are live after `/reload`, no client restart.
- This NPC uses **gossip**: `C_GossipInfo.GetAvailableQuests()` returns one entry, a table with 11 fields (fields
  still to be dumped). The quest greeting counters are 0 here. So both paths exist in the game: gossip NPCs
  (Tonga Runetotem, 3448) and greeting NPCs (Mebok Mizzyrix, 3446).
- Once a quest is clicked and its detail page is open, the gossip lists go empty (`{}`) and `GetQuestID()` = `880`
  "Altered Beings" (vanilla ID).
- Gossip quest entry fields [LIVE]: `questID=880, title="Altered Beings", questLevel=16, isTrivial=false,
  frequency=0, repeatable=false, isLegendary=false, isImportant=false, isMeta=false, isIgnored=false, questInfoID=0`.
  A gossip NPC's offered quests (ID, title, level) can be read on `GOSSIP_SHOW` without clicking anything.
  `questInfoID=0` (no dungeon/elite tag on this quest; check a dungeon quest).

### 2026-09-21 07:24, SavedVariables across `/reload` (login chat line, screenshot)
- After a `/reload`: `account LOADED serial 4 (saved 3s ago by First Last) | character LOADED serial 4 (saved 3s ago)`.
  Both the account-wide and the per-character file were read back, and the serial had reached 4, so at least
  three consecutive saves were loaded again without a loss.
- **`/reload` preserved SavedVariables in this session.** Not yet tested: logout to character select, full client
  exit and cold start (the case most web reports blame), alt swap, and the ~1 MB size test (`/probe sv big`).
- SpookieUI and SpookieProbe both load side by side (both chat lines present).

### 2026-09-21 07:27, SavedVariables across a full client restart (login chat line, screenshot)
- After exiting the game, starting it again and logging in on the **same character**:
  `SpookieProbe: v0.1.0 (login). SavedVariables: account NOT LOADED (started empty) | character NOT LOADED (started empty)`.
- Three minutes earlier the same files loaded fine after `/reload` (serial 4). So on this machine, build 69913:
  **`/reload` keeps SavedVariables, a cold start loses them** - both the account-wide and the per-character file.
  This matches the forum reports that blame cold starts. One observation; repeat to see if it is every time.
- Consequence: the file on disk still holds the old data until the next logout or `/reload`, which overwrites it
  with the new, empty session. Copy the file out **before** logging out if its contents matter.
- Still untested: logout to character select without exiting; alt swap; whether `## LoadSavedVariablesFirst: 1`
  changes anything; which folder under `WTF\Account\` the file is written to (web reports mention two parallel
  account folder trees).

### 2026-09-21 07:13, full `/probe all` (file: `SpookieProbe/results/2026-09-21-0726-probe-all.lua`)
Level 18 orc hunter in Ratchet, out of combat.

**Loading**
- The very first load of SpookieProbe is logged as `reload` with an empty DB: **a brand-new addon folder is picked
  up by `/reload`, no client restart.** Closes the [OPEN] item in section 4.
- SavedVariables history: five `/reload`s in a row all loaded (serial 1 to 4), the following cold start lost both
  files. The client keeps a `.bak` of the previous file next to each SavedVariables file - that is how this
  report survived. Path on the gaming PC: `_classic_beta_\WTF\Account\account\SavedVariables\`.

**Client**
- `WOW_PROJECT_ID = 1` (= `WOW_PROJECT_MAINLINE`). `LE_EXPANSION_LEVEL_CURRENT = 0`. `GetMaxPlayerLevel() = 60`.
- **`UnitHealth("player")` is a secret value even out of combat** (`UnitHealth("target")` too). Health is never
  readable as a number. `C_Secrets.ShouldAurasBeSecret()` and `ShouldCooldownsBeSecret()` are false out of combat.
- `issecretvalue`, `canaccessvalue`, `hasanysecretvalues` all exist. `CombatLogGetCurrentEventInfo` is nil
  (the event name is still "valid", but there is no way to read it). `C_DamageMeter`, `C_SwingTimer` exist.
- `type(loadstring_untainted) = nil` from addon code (inconclusive by itself, see 5.2).
- Present: `Settings.RegisterCanvasLayoutCategory`, `Settings.OpenToCategory`, `MenuUtil.CreateContextMenu`,
  `UIDropDownMenu_Initialize`, `AddonCompartmentFrame`, `TooltipDataProcessor`, `C_TooltipInfo.GetUnit`,
  `CreateMacro`, `EnumerateFrames`. Missing: `EasyMenu`.
- Addon messages work: `RegisterAddonMessagePrefix` = 0 (success), a WHISPER to self arrives within 2 s.
- All 29 probed events are valid, including `QUEST_TURNED_IN`, `USER_WAYPOINT_UPDATED`, `TAXIMAP_OPENED`,
  `UNIT_SPELLCAST_EMPOWER_START`, `PLAYER_SWING`, `ADDON_RESTRICTION_STATE_CHANGED`.

**Maps**
- Classic Era uiMapIDs throughout: Azeroth 947 > Kalimdor 1414 / Eastern Kingdoms 1415 > zones 1411-1458.
  **New Forever zones: 2482 Mount Hyjal, 2652 Shen'dralas (Kalimdor), 2548 Riverglades (Eastern Kingdoms).**
- `C_Map.GetMapChildrenInfo(947, Enum.UIMapType.Continent, true)` and `(continent, Zone, true)` enumerate everything.
- Geometry works: `UnitPosition("player")` = world y, x, z, instanceID (`-926.7, -3722.9, 0, 1`);
  `C_Map.GetMapWorldSize(1413)` = 10133.3 x 6756.25 yards; `C_Map.GetWorldPosFromMapPos` works. Distances and
  an own arrow are computable. `GetPlayerFacing()` works.
- World map: `WorldMapFrame.AddDataProvider`, `AcquirePin`, `GetMapID`, `ScrollContainer.Child`,
  `MapCanvasDataProviderMixin`, `MapCanvasPinMixin`, `UiMapPoint.CreateFromCoordinates` all exist.
- Empty for The Barrens: `C_AreaPoiInfo.GetAreaPOIForMap`, `C_Map.GetMapLinksForMap`, `C_VignetteInfo.GetVignettes`,
  `C_EncounterJournal.GetDungeonEntrancesForMap`. **The client gives no dungeon entrance locations.**
- `C_Map.CanSetUserWaypointOnMap(1413)` = true. Setting one is not yet tested (`/probe waypoint set`).

**Flight points - fully available from the API, no database needed**
- `C_TaxiMap.GetTaxiNodesForMap(uiMapID)` works anywhere, without a flight master: 38 nodes for Kalimdor, each with
  `nodeID, name ("Crossroads, The Barrens"), position (in the requested map's coordinates), faction (0 neutral,
  1 Horde, 2 Alliance), atlasName (TaxiNode_Horde/Alliance/Neutral)`. `state` is nil away from a flight master.
- Asked for a zone map it still returns the whole continent; nodes outside the zone have coordinates outside 0..1.
  Filter on `0 <= x,y <= 1`, on faction, and drop names starting with `zzOLD` (`zzOLDPowderfuse Port` duplicates Ratchet).
- `C_TaxiMap.GetAllTaxiNodes(map)` returns 0 nodes away from a flight master; `ShouldMapShowTaxiNodes(1413)` = false
  (the stock map does not draw them). The flight UI is the legacy `TaxiFrame`; `FlightMapFrame` does not exist.

**Minimap**
- `C_Minimap.GetNumTrackingTypes()` = 28. Built-in townsfolk tracking already includes **Ammunition**, Food & Drink,
  Reagents, Repair, Flight Master, Innkeeper, Mailbox, Banker, Auctioneer, Class Trainer, Profession Trainers,
  Stable Master, plus `Low-Level Quests` and `Account Completed Quests`. Hunter tracking spells are listed as
  `type="spell"`. So the minimap can already show nearby ammo vendors; what is missing is the world map.
- `GetMinimapShape`, `Minimap.SetBlipTexture`, `Minimap.GetViewRadius` do not exist. `Minimap:GetZoomLevels()` = 6.

**Pin art**: every probed atlas exists except `Vendor` and `minimap-vendor`: `TaxiNode_*`, `QuestNormal`,
`QuestTurnin`, `Dungeon`, `Raid`, `Ammunition`, `Repair`, `Food`, `Reagents`, `Innkeeper`, `Mailbox`, `Banker`,
`FlightMaster`, `StableMaster`, `Waypoint-MapPin-Tracked`, ...

**Rare pin styles (2026-10-03; the four dragon styles were retired in 0.99.90, the facts below still hold for the
toast's and the rare card's portrait dragon files)**: the c60 portrait atlases
`ui-hud-unitframe-target-portraiton-boss-rare-silver-c60` / `-gold-winged-c60` are ABSENT on Forever's client
(0.46.0, `/spookie rareprobe`: GetAtlasInfo nil) although wago's atlas table lists them (flag 0, files 8244541 /
8244544). Being in the atlas table proves nothing - check with rareprobe or `/spookie atlas`. After 0.46.0 the
Portrait dragon style ships the art itself: PortraitDragon(.Elite).png, cut from file 8244544 at the 2x member rects
(203,1 200x200 / 1,203 220x180). Portrait hole on the art (1x units): centre (50.5, 51.5) of 100x100 / (50, 46.5) of
110x90, radius 22.5. `nameplates-icon-elite-silver` / `-gold` exist (37x35, rareprobe 0.46.0). [LIVE]
0.99.90: the four dragon pin styles went (Silver star is the only look). The two PortraitDragon files stay for the
found-rare toast and the rare card's badge; `/spookie rareprobe` no longer lists these atlases - use `/spookie atlas`.

**Quests**
- `C_QuestLog.GetAllCompletedQuestIDs()` works (90 IDs), `IsQuestFlaggedCompleted(id)` works,
  `GetTitleForQuestID(id)` works for quests not in the log. Legacy `GetQuestsCompleted`, `IsQuestFlaggedCompleted`,
  `GetQuestLogTitle` globals are gone.
- **`C_QuestLog.IsQuestFlaggedCompletedOnAccount` exists**, and the minimap has an "Account Completed Quests"
  filter. If it returns real data, alt progression can come from the client instead of SavedVariables. To probe.
- **The client tags dungeon quests**: `C_QuestLog.GetQuestTagInfo(id)` = `{tagID=81, tagName="Dungeon"}` for
  Serpentbloom 962, Smart Drinks 1491, Trouble at the Docks 959, The Book of Ur 1013; `{tagID=1, "Elite"}` for
  elite quests; nil otherwise. The quest log groups them under a header named after the instance
  ("Wailing Caverns", "Shadowfang Keep").
- **New Forever quests use IDs in the 9xxxx range** (99052 Threat from Below, 92706 WANTED: Bruuz, 97003
  Chol'aruk the Ravener, 97485, 97558, 96604 "The Great Outdoors" under header "Camping"). New dungeon
  **"Ruins of Lordaeron"** with quests 95216, 92422, and 92401 (Undercity). No vanilla database contains these.
- `C_QuestLog.GetInfo(i)`: `questID, title, level, suggestedGroup (0), frequency (0), questClassification (7)`.
- `C_QuestLine.GetAvailableQuestLines(1413)` = 0 rows two seconds after the request: **no quest-giver data from
  the client.** `C_QuestLog.GetQuestsOnMap(1413)` returns 24 rows (quests in the log; fields to be dumped).

**Instances and group tools**
- `Blizzard_EncounterJournal` exists but `LoadAddOn` fails with `WRONG_GAME_TYPE`; `EJ_GetNumTiers()` = 0.
  **No Encounter Journal**: instance list, level ranges and entrances must be our own data.
- `PVEFrame` and `LFGListFrame` do not exist. `C_LFGList.GetAvailableCategories()` = `{2, 116, 118, 120}`.
- `GetInstanceInfo()` in the open world: `"Kalimdor", "none", 0, "", 0, 0, false, 1, ...` (8th = instance ID).
  `ENCOUNTER_START`, `ENCOUNTER_END`, `BOSS_KILL` are valid events.

### 2026-09-21 07:36, `/probe quests` with the account-wide scan
- **`C_QuestLog.IsQuestFlaggedCompletedOnAccount(questID)` returns real data.** Scanning IDs 1-9999 and
  90000-99999: 267 quests flagged on the account, of which at least 80 are NOT completed on this character (the
  list is capped at 80): Tirisfal IDs 354-427 (another character's undead starting zone), new Forever IDs
  92460-92683, and 891 "The Guns of Northwatch", which this character currently has in its log.
  For a quest this character completed (264) it is true; for one nobody did (791) it is false.
- So three states are available live, with no SavedVariables: done on this character
  (`IsQuestFlaggedCompleted`), done on another character (`...OnAccount` and not the former), never done.
  **What the client does not tell: which alt did it.** A per-alt breakdown still needs our own per-character
  snapshots in SavedVariables (exposed to the beta load bug).
- The ~20000-ID scan ran instantly inside one probe call, so a full scan at login is affordable.
- `C_QuestLog.GetTitleForQuestID(id)` returns nil for quests the client has not cached (almost all of the
  account-only ones). Titles need `C_QuestLog.RequestLoadQuestByID` + `QUEST_DATA_LOAD_RESULT`, or our own table.
- `C_QuestLog.GetQuestObjectives(791)` = `{finished=false, numFulfilled=0, numRequired=8, objectiveType=1,
  text="0/8 Canvas Scraps", type="item"}`.
- `C_QuestLog.GetInfo(i)` full field list for a quest: `questID, title, level, difficultyLevel, isScaling (true),
  frequency, suggestedGroup, questClassification, isHeader, isCollapsed, isOnMap, hasLocalPOI, isHidden, isTask,
  isBounty, isStory, isAutoComplete, startEvent, questLogIndex, ...`. Headers have `isHeader=true, questID=0`.
- `C_QuestLog.GetQuestsOnMap(1413)` returns one row per quest in the log with a POI: `questID, x, y, mapID,
  numObjectives, inProgress, isQuestStart=false, questTagType (0 on tagged quests)`. `mapID` may be another zone
  (rows for 1411 Durotar, 1412 Mulgore, 1442 Stonetalon, 1456 Thunder Bluff appear in the Barrens list), with x/y
  in that map's coordinates. For the three Wailing Caverns quests the POI sits at ~0.46-0.48, 0.33-0.35 on 1413:
  **a dungeon quest's POI marks the dungeon entrance**, which gives entrance coordinates without a database.
- `C_QuestLog.GetNextWaypoint` and `GetTimeAllowed` return nothing for an ordinary quest.

### 2026-09-21 07:41, `/probe cast` in open-world combat (one enemy cast, seen as `nameplate1` and `target`)
- **Enemy cast data is secret in open-world combat.** `UnitCastingInfo(unit)` returned: name SECRET, text SECRET,
  texture SECRET, startTime SECRET, endTime SECRET, isTradeSkill `false`, castID SECRET string,
  notInterruptible SECRET boolean, spellID SECRET, then a readable cast-bar ID string
  (`"CastBar-C44564F1C26F8D77"`) and `0`. Nothing about the spell can be read or compared in Lua.
- `UnitCastingDuration(unit)` returns a `LuaDurationObject` (`HasSecretValues()` = true); `GetRemainingDuration()`,
  `GetTotalDuration()`, `GetElapsedDuration()` are all SECRET numbers.
- **`FontString:SetFormattedText("%.1f", dur:GetRemainingDuration())` accepted the secret without any error**
  over a 2 s cast at 10 Hz ("first text error: nil"). The rulebook recipe (section 7) holds on Forever.
- **The duration getter goes nil exactly at `UNIT_SPELLCAST_STOP`** and stays nil 0.3 s later, so it is a safe
  "is still casting" test (`type(dur) == "nil"`), in addition to the STOP events.
- The same cast fires events for every token of the unit (`nameplate1` and `target`); handle per unit token.
- **`plate.UnitFrame.castBar` does not exist on Forever.** Blizzard's source for 1.60.1 has it at
  `plate.UnitFrame.CastBarsContainer.castBar` (`Blizzard_NamePlates.xml:172-175`). EllesmereUI's `uf.castBar`
  reference is stale for this client. Anchoring to the real path is still to be tested.
- `NamePlateCastingBarTemplate` has no cast-time text of its own (only `Text`, `CastTargetNameText`, icon, spark);
  the player cast bar has `CastTimeText`. So a nameplate cast timer is a real gap, not a hidden setting.

### 2026-09-21 07:44, `/probe cast` second run (three casts, two interrupted)
- **Anchoring our own FontString to `plate.UnitFrame.CastBarsContainer.castBar` works**: `SetPoint("LEFT", castBar,
  "RIGHT", 4, 0)` raised no error on any cast, in or out of combat ("timer text: anchored to castBar"). The
  FontString is parented to the nameplate, not to the cast bar.
- Cast data is secret **even when neither the player nor the caster is in combat** (cast at 15.16: `combat: player
  false, unit false`, still all SECRET). Treat enemy cast data as always secret.
- Interrupt order within one frame: `UNIT_SPELLCAST_INTERRUPTED` (duration object still non-nil) and then
  `UNIT_SPELLCAST_STOP` (duration nil). Hide on either event; do not rely on the duration being nil at INTERRUPTED.
- No text error across 50 log lines.

## 14. Engine-side duration text (found 2026-09-21 in Blizzard's 1.60.1 API docs) [SRC, live test pending]

The 12.1 engine can format and colour a countdown by itself, which sidesteps secret values entirely:
- `C_StringUtil.CreateNumericRuleFormatter()` -> `formatter:SetBreakpoints({ {threshold, format, step, rounding, min, max,
  components}, ... })`. A breakpoint applies from its `threshold` upward, so "one decimal below 3 s, whole seconds
  above" is two breakpoints. `Enum.NumericRuleFormatRounding` = Nearest / Up / Down.
- `C_DurationUtil.CreateDurationTextBinding()` -> `SetFontString(fs)`, `SetDuration(durationObject)`,
  `SetFormatter(formatter)` or `SetTextFormat("{} / {}", { {property, formatter}, ... })`,
  `SetTextColorCurve(colorCurve, property)`, `SetExpiredText`, `SetZeroDurationText`, `SetUpdateInterval(seconds)`,
  `SetEnabled(bool)`. The engine then updates the FontString on its own: no Lua ticker.
  `Enum.DurationTextBindingProperty` = RemainingDuration, RemainingPercent, ElapsedDuration, ElapsedPercent,
  TotalDuration, StartTime, EndTime.
- `C_CurveUtil.CreateColorCurve()` + `SetType(Enum.LuaCurveType.Step|Linear)` + `AddPoint(x, colorMixin)` gives colour by
  time left or by percent.
- Blizzard uses the binding in `Blizzard_AuraContainer/Blizzard_CustomAuraButton.lua:187-207, 399, 609-611`.
- All setters are `SecretArguments = "AllowedWhenUntainted"`, the same flag as `StatusBar:SetTimerDuration`, which
  EllesmereUI calls from addon code with secret cast durations. Whether `binding:SetDuration(secretCastDuration)`
  works from addon code is what `/probe format` and the second timer in `/probe cast` test.

### 2026-09-21 08:20, `/probe format` [LIVE] - engine duration text works for our own durations
- All of `C_DurationUtil.CreateDuration`, `CreateDurationTextBinding`, `C_StringUtil.CreateNumericRuleFormatter`,
  `CreateSecondsFormatter`, `C_CurveUtil.CreateColorCurve` exist; every call in section 14's recipe succeeded from
  addon code, including `SetBreakpoints`, `SetTextFormat("{} / {}", components)` and `SetTextColorCurve`.
- Breakpoints behave as documented: `GetFormattedText()` = `"6"` at the start (rule `threshold=3, "%.0f", step=1,
  rounding=Up`) and `"2.0"` four seconds later (rule `threshold=0, "%.1f"`). The two-component format gave
  `"2.0 / 6.0"`. The bound FontString's `GetText()` matched, so the engine updates it without any Lua ticker.
- `binding:HasSecretValues()` = false for a duration we created ourselves, so test-mode sample casts are fully readable.
- Still to confirm with `/probe cast`: the same binding fed with a secret cast duration from `UnitCastingDuration`.

### 2026-09-21 08:22, `/probe cast` with the engine binding [LIVE] - works with secret cast durations
- `binding:SetDuration(UnitCastingDuration(unit))` from addon code raised no error on two real enemy casts in
  combat; the binding reports `HasSecretValues() = true` and kept running ("engine binding running (has secrets
  true)"). Rule formatter, colour curve and `SetUpdateInterval(0.05)` were all active on it.
- The user confirmed on screen that the countdown text turns red below the colour threshold.
- Conclusion: **a nameplate cast timer needs no Lua ticker.** Per cast: one `SetDuration` + `SetEnabled(true)` at
  START, `SetEnabled(false)` + clear text at STOP / INTERRUPTED / FAILED / plate removed. "Decimals only below X
  seconds", "remaining / total" and "colour below X seconds" are all available although the time itself is secret.

## 15. Nameplate cast bar lifecycle (read 2026-09-21 in Blizzard's 1.60.1 source) [SRC, live test pending]

- A finished cast: `CastingBarMixin:OnUpdate` calls `FinishSpell()` **client-side when the time is up**, not at the
  server's `UNIT_SPELLCAST_STOP` (which arrives a moment later). `FinishSpell` fills the bar, swaps to the "full"
  atlas and plays `FadeOutAnim`: 0.2 s delay + 0.3 s alpha 1 -> 0 on the bar itself, then `Hide()`
  (`CastingBarFrameTemplates.xml:5-10`, `CastingBarFrame.lua:575-599`). A `UNIT_SPELLCAST_STOP` before the time is up
  is drawn the same way (`HandleCastStop`).
- Interrupt / failed: bar turns red with "Interrupted"/"Failed", `HoldFadeOutAnim` = 1.0 s hold + 0.3 s fade.
  A channel has no INTERRUPTED event; `UNIT_SPELLCAST_CHANNEL_STOP`'s 4th argument `interruptedBy` is non-nil instead.
- Because the fade is an Alpha animation on the bar, **a child frame of the cast bar fades and hides with it** for
  free. SpookieUI 0.2.1 parents its timer box to `CastBarsContainer.castBar` for this. Do not use
  `castBar:AddWidgetForFade()`: it writes a field on Blizzard's frame from addon code.
- A `DurationTextBinding` blanks/replaces its text at expiry (`SetExpiredText`), i.e. before STOP. Anything shown
  "until STOP" must survive that gap (seen live 2026-09-21: an empty timer box for a few frames).
- `NamePlateCastingBarTemplate` can be instantiated by an addon (`CreateFrame("StatusBar", nil, parent, template)`),
  styled with `bar:ApplyStyleAndAnchoring(NamePlateSetupOptions)` and ended with `bar:FinishSpell()`. With `unit` nil
  it registers no events. Its `OnUpdate` reads `self:GetWidth()`, so SpookieUI removes that script and drives the fill
  with `SetTimerDuration`. `NamePlateSetupOptions` is a readable global holding the current bar/icon/font sizes.

### 2026-09-21 ~10:30, `/probe plate` 0.2.0 [LIVE] - no live unit on an addon-made nameplate unit frame
- `CreateFrame("Button", nil, parent, "NamePlateUnitFrameTemplate")` from addon code works (the frame exists, OnLoad ran).
- Giving it a unit (`NamePlateBaseMixin:SetUnit` -> `CompactUnitFrame_SetUnit(frame, "player")`) makes Blizzard's
  CompactUnitFrame code run **tainted** on that frame, and it compares secret health every frame:
  `CompactUnitFrame.lua:1206 attempt to compare local 'maxHealth' (a secret number value, while execution tainted by
  'SpookieProbe')` (148x in seconds, from `CompactUnitFrame_OnUpdate`) and `TextStatusBar.lua:110`.
- Rule: **Blizzard unit-frame code cannot be driven with a real unit from addon code.** Blizzard's own Settings preview
  only works because it is secure code. The driver route (`RegisterScriptNamePlate`) would run the same code tainted and
  also borrow from the pool real nameplates use - do not use it.
- What remains possible: the template as a static picture (no unit, events and OnUpdate removed, health/name set by
  hand) - tested by probe 0.2.1. An error flood like this also eats the client's 100-error budget: `/reload` after.

### 2026-09-21 10:24, `/probe plate` 0.2.2 [LIVE] - a static Blizzard nameplate works; cast bar flags are writable
- **`SetCVarBitfield("nameplateCastBarDisplay", Enum.NamePlateCastBarDisplay.SpellTarget, value)` works from addon code**
  out of combat: read back flipped, `CVarCallbackRegistry` saw the change at once, nothing tainted
  (`NamePlateDriverFrame`, `NamePlateSetupOptions`, `CVarCallbackRegistry` all still secure). The raw cvar string holds
  control bytes - never put it in an EditBox (the whole text vanishes); read bits with `GetCVarBitfield`.
- **A unit frame from `NamePlateUnitFrameTemplate` with no unit, no events and no OnUpdate is a usable static picture**:
  0 Lua errors over 8 s, `castBar:SimulateCast{...}` animates (its width is a plain number on our own frame), health bar
  and name can be set by hand. Screenshot: real health bar, real cast bar with icon, spell name, target name, target glow.
- Needs by hand: `unitFrame:SetNamePlateFrame(base)` with `Mixin(base, NamePlateScriptBaseMixin)` before
  `ApplyFrameOptions` (else nil index at `NamePlateUnitFrame.lua:595`); not `UpdateCastBarDisplay()` (ends in
  `PlayerIsSpellTarget(nil)`) but the four setters + the two highlight fields; and hiding every optional piece, because
  without a unit they all show (aggro flames, all eight raid icons, behind-camera arrow). Probe 0.2.3 tests that set.

### 2026-09-21 10:27, `/probe plate` 0.2.3 [LIVE] - the static nameplate recipe is clean
- With `SetNamePlateFrame(base)` (+ `NamePlateScriptBaseMixin` on base), `ApplyFrameOptions` and `UpdateAnchors` run
  to the end; the four cast bar setters by hand work; hiding 23 optional pieces leaves a clean plate (screenshot:
  health bar with the name at the right size, cast bar with icon, spell name, target name and the target glow).
  0 Lua errors, globals still secure. `LevelFrame` reports 15.35 x 15.35 but is not the visible level box on Forever:
  that is `PlayerLevelDiffFrame` (Camelot `NameplateLevelFrameMixin`), whose `ShouldDisplay(unit)` is false without a
  unit - override it on our own instance before `ApplyFrameOptions` so the health bar leaves room (SpookieUI 0.3.3,
  not yet seen live).

### 2026-09-21 ~11:15, outlined text reserves width per glyph [LIVE, SpookieUI 0.4.3 `/spookie version`]
- `GetStringWidth()` of "0000000000" with `OUTLINE` minus the same string without flags, divided by 10 =
  **0.32 UI units per glyph** (timer font at size 13, thin outline, on the user's client). So an outlined FontString is
  wider than its ink by about 0.32 x glyph count, and the ink sits at the left of that width.
- Consequences seen on screenshots: right-aligned text ends further left the more glyphs it has ("0.9" vs "2" hops
  by ~0.6 units when a countdown switches format); centred text sits left of centre by half the reserve.
- Recipe (SpookieUI `CastTimer.lua`, "Steady text"): pad every possible format with spaces to one glyph count, then
  shift the FontString by `glyphs * pad` (right-aligned) or half of it (centred). Needed because the value is secret,
  so Lua cannot know which format is on screen. Whether the hop is fully gone is still to be confirmed by eye.

### 2026-09-22, SavedVariables workarounds [LIVE, SUPERSEDED]
> **Superseded (0.15.0, 2026-09-27):** SavedVariables load again since build 70009 (rulebook 5.1); the macro backup was retired - Backup.Retire reads `SUI-*` once if the SavedVariables come up empty, then deletes them. `/spookie backup` is gone. Kept for history.

- `## LoadSavedVariablesFirst: 1` does NOT help: SpookieProbe 0.2.4 with it still reports `account NOT LOADED` after
  exit + start. Both load paths fail at a cold start.
- `CreateMacro` works from addon code: SpookieUI's backup macro `SUI-1` appeared with the serialised settings. Macros are
  server-stored and survive the bug. At `PLAYER_LOGIN` the macros may not be there yet - read them on `UPDATE_MACROS`.
- Every community fix (ForeverSVFix, SVShim, WTFix) needs a program outside the game; an addon cannot read files. A
  junction `AddOns\SpookieUI\Saved -> WTF\Account\account\SavedVariables` + a toc line would load the saved file as
  addon code (the addon-file loader works), but it is per install and warns when missing, so it was dropped again.
- The gaming PC's install: `D:\Program Files\World of Warcraft\_classic_beta_`; `WTF\Account\` holds both
  `account\SavedVariables\` (the live one) and an empty parallel `SavedVariables\` folder.
- **[LIVE 2026-09-22 03:50-04:10] The macro backup works**: two cold starts in a row lost SavedVariables and both times
  SpookieUI restored its settings from account macros `SUI-1..n` (read on UPDATE_MACROS; the body's ends are altered by
  the client, so the markers must be searched for). This is the mechanism to rely on until Blizzard fixes the loader.

### 2026-09-22 05:16, first live client dump (SpookieProbe 0.3.0 `/probe dump`, level 18 hunter) [LIVE]
Grep-ready files in `references\live\idle\` and `references\live\combat\` (functions, namespaces, enums, constants,
secrets, info) - regenerate with `node docs\live-index.js` after the user copies `SpookieProbe.lua` and `!BugGrabber.lua`
into `SpookieProbe\results\`. `errors.md` there holds BugSack's errors with full stacks.
- Client 1.60.1 build 69913 (Sep 17 2026), interface 16001, enUS, realm "Classic Beta PvP". 5 965 global functions,
  4 912 `C_*` functions, 1 887 enums. Screen 2560x1440, UI scale 0.66 -> UIParent 2069x1164.
- **No `C_Console` namespace**; `ConsoleGetAllCommands`, `GetCVar`, `GetCVarDefault` are globals. `C_CVar` has
  GetCVar/GetCVarInfo/SetCVar/RegisterCVar/SetTempCVar.
- **Secret always (in and out of combat)**: `UnitHealth`, `UnitPower`, `UnitGetTotalAbsorbs` for player, pet and
  any mouseover; `UnitHealthMax`/`UnitPowerMax` for other units. **Plain always**: `UnitHealthMax(player)` (550),
  `UnitName`, `UnitGUID`, `UnitClass`, `UnitLevel`, `UnitClassification`, `UnitCreatureType`, `UnitIsPlayer`,
  `UnitIsDead`, `UnitIsTapDenied`, `UnitSelectionColor`, `UnitGroupRolesAssigned`, `GetRaidTargetIndex` - identity
  is not secret for creatures or players (`C_Secrets.ShouldUnitIdentityBeSecret` = false for all units seen).
- **Secret only in combat**: `UnitAttackSpeed` (all units, including the player - the swing timer's test mode must not
  do arithmetic on it), `UnitIsCharmed` for others, `UnitHealthMax`/`UnitPowerMax` of the target.
- **Auras in combat are not a secret value but an error**: `C_UnitAuras.GetAuraDataByIndex(target, 1)` raises
  "Auras cannot be accessed when secret while tainted by 'SpookieProbe'". Never read auras from addon code in combat;
  restyle Blizzard's aura buttons instead (what Unit frames does).
- `C_Secrets` on this client: CanCompareUnitTokens, HasSecretRestrictions, ShouldAurasBeSecret, ShouldCooldownsBeSecret,
  ShouldUnitAuraIndex/Instance/SlotBeSecret, ShouldUnitComparisonBeSecret, ShouldUnitHealthMaxBeSecret,
  ShouldUnitIdentityBeSecret, ShouldUnitPower(Max)BeSecret, ShouldUnitSpellCast(ing)BeSecret, ShouldUnitStatsBeSecret,
  ShouldUnitThreatState/ValuesBeSecret, GetPowerType/SpellAura/SpellCast/SpellCooldownSecrecy. There is no
  ShouldUnitHealthBeSecret (health is simply always secret).
- Ammo: `INVSLOT_AMMO` = 0, `GetInventoryItemID("player", 0)` = 2515 and `GetInventoryItemCount` = 2529, both plain.
- `UnitIsFriend/UnitIsEnemy/UnitCanAttack/UnitReaction` need two units ("Usage: UnitIsFriend(unit, target)").
- `UnitThreatSituation(target)` = nil on a mob in combat with the player (threat is hidden, not secret).
- BugSack's only error so far is Blizzard's own `LFGWhoListFrame` nil (Blizzard_LFGVanilla_ParentFrame.lua:29).
- Probe 0.3.0 bugs seen (fixed in 0.3.1): sorting frame lines hit a secret string (some frame reports a secret name,
  strata or size); the cvar list needed the global API.

### 2026-09-22 06:18, second dump (SpookieProbe 0.3.1, idle) [LIVE]
- 10 218 named frames and 1 815 cvars now in `references\live\idle\frames.txt` / `cvars.txt` (value|default|category).
- Only two frames carry secret pieces out of combat: `TargetFrameSpellBar` (its **frame strata** and size are secret)
  and `GameTooltipStatusBarTexture` (size). Never read the size or strata of those; SetAlpha/SetStatusBarColor are fine.
- The user's nameplate cvars differ from Blizzard's defaults: nameplateShowEnemies=1, nameplateShowClassColor=1,
  nameplateShowFriendlyClassColor=1, nameplateSize=2, nameplateStyle=2, nameplateAuraScale=1.3, nameplateDebuffPadding=5,
  nameplateThreatDisplay and nameplateFriendlyPlayerAuraDisplay set, nameplateCastBarDisplay="\2G". If a Nameplates page
  ever surfaces these, those values are the defaults (see the "defaults = the user's own setup" rule).

### 2026-09-22 06:40, third dump (SpookieProbe 0.3.2, idle) [LIVE]
- Adds `tables.txt` (3 155 plain global tables, name|key count) and `mixins.txt` (2 192 *Mixin/*Util tables with
  their method names). `docs\check-live.js` now resolves **every** global name SpookieUI uses, and every mixin method
  we post-hook exists: NamePlateUnitFrameMixin.UpdateAnchors, NamePlateCastingBarMixin.UpdateBarFillTexture,
  DamageMeterEntryMixin.UpdateStyle, DamageMeterSpellEntryMixin.Init, GameMenuFrame.Layout,
  QueueStatusButton.UpdateDefaultAnchor. Rule: before hooking a mixin, grep `mixins.txt` for the method.
- cameraDistanceMaxZoomFactor: the client accepts 2.6 (user, 2026-09-22); the earlier note of 2.0 was wrong.
- C_Map.GetMapPosFromWorldPos(continentID, pos, uiMapID) ignores continentID when uiMapID is on another continent: it projects the coordinates as if they were on that map's continent (Kalimdor places appeared all over Tirisfal). Check the map's continent yourself (GetWorldPosFromMapPos of the map's centre) before converting.

### 2026-09-23, player frame class strip [LIVE, /probe under]
- Under the faint line at the top of the player's name box there are exactly two textures: Blizzard's frame art
  `UI-HUD-UnitFrame-Player-PortraitOn` (BACKGROUND sublevel 2, alpha 1) and our strip (file 4642466 = the
  `UI-HUD-UnitFrame-Target-PortraitOn-Type` atlas, BACKGROUND 0). No `Player-PortraitOn-Type` atlas exists: Blizzard
  never drew a strip for the player box, and the player art has a light edge inside the box that the target art
  (drawn for its strip) lacks. 0.12.5 moved the strip to sublevel 3 - no change, because the art sits in a frame at
  level 2 and the strip in one at level 3: frame level beats sublevel, the strip was already on top. So the line is the
  strip's own top rows over the box edge. 0.12.6: top two rows cut, no upward growth, 2 units lower.
- `/probe under [frame]` (SpookieProbe 0.3.5) compares in screen pixels - GetRect is in the region's own scale and
  Edit Mode scales the unit frames (PlayerFrame 0.792 here).
- Measured 2026-09-23 with /probe under on both frames (UI scale 0.792 px/unit): target strip 804.6-913.1 x
  295.0-310.8 px (108.5 x 15.8 px = 20 units), target name text top 308.5 / bottom 299 -> strip top 2.3 px above the
  text, bottom 4.0 px below. Player strip anchored at PlayerName TOPLEFT +120, +3 with height 20 lands within 0.1 unit
  of that. Both strips draw over their art (frame level 3 over 2). The Type atlas is translucent; the player art has a
  light edge in the name box (the target art has none), which shone through. 0.12.7: an opaque dark plate under the
  strip (same rect). /probe under 0.3.6 skips regions whose rect is secret (TargetFrameSpellBar).
- 2026-09-23, conclusion: seven versions (0.12.3-0.12.10) tried to fit a class-coloured strip into the player frame's
  name box (target's Type atlas native/mirrored/trimmed/stretched, plates, flat fills). None matched the art; a
  thin light line at the box's top edge stayed through all of them. Class Colored UnitFrames - CommunityFix (12.1,
  source in references/ccuf-fix) does not touch the name box at all: it colours the HEALTH BAR
  (SetStatusBarDesaturated(true) + SetStatusBarColor in a post-hook on UnitFrameHealthBar_Update). 0.13.0 does the
  same. Lesson: when a look is wanted on Blizzard art, find how a working 12.x addon does it before drawing anything.

### 2026-09-28 11:49, `/probe castname` (SpookieProbe 0.5.0, level 20, a cast target name that was SECRET) [LIVE]
- A FontString holding a secret string reports its size as secret too: `GetStringWidth`, `GetUnboundedStringWidth`
  and `GetNumLines` all return `SECRET:number`, bounded or not. A secret text's width cannot be used for layout maths.
- The client cannot be made to show only a name's first word: wrapping to one line with a width cap truncates with
  "..." inside the first word ("Bashme..."), with any width that fits the first word the rest is cut the same way,
  and a 1-unit width shows nothing. The same held for the secret name ("Spookie...").
- What works: anchors only. SpookieUI's one-line cast text (0.26.3) puts the target's name at the right end at its
  own width inside a clip capped at half the room, the separator left of it, and the spell name bounded between the
  left edge and the separator, so the spell name is what gets "...".
- castbar v3 (2026-10-03) [SRC, live test pending]: the spell name now comes first at its own width and is capped so
  the target keeps 30 units. The choice "fits / capped" is made by `IsTruncated()` on an invisible copy of the spell
  name bounded to the cap, fed to `SetAlphaFromBoolean` (API docs: IsTruncated is `SecretWhenAnchoringSecret`, so a
  secret boolean is expected). If it errors or gives no boolean, the capped layout is used for the session;
  `/spookie version` says which. `UnitIsSpellTarget(unit, "pet")` is a Lua shim in Blizzard_Deprecated
  (Deprecated_12_0_1.lua) that answers only "player": if Forever loads that shim, the pet case never fires.

## Combat log is off limits (2026-09-23)

`COMBAT_LOG_EVENT_UNFILTERED` and `COMBAT_LOG_EVENT` carry `HasRestrictions = true` in this client's API docs
(CombatLogDocumentation.lua). Registering either from an addon is an `ADDON_ACTION_FORBIDDEN` ("tried to call the
protected function 'Frame:RegisterEvent()'"). It fails silently in Lua: no error, the frame just is not registered
(`IsEventRegistered` says false). The player's own casts and shots come through `UNIT_SPELLCAST_SUCCEEDED` on
"player" instead (Auto Shot is spell 75).

## PLAYER_SWING is the shot itself (2026-09-23, /probe swing, hunter level 20)

Every `PLAYER_SWING(duration, 2)` in a 160 s log fires in the same frame as `UNIT_SPELLCAST_SUCCEEDED("player", ..., 75)`
(Auto Shot). None without one. So the ranged swing timer restarts exactly when a shot goes off, and the duration is the
time until the next one may go (2.182 s at base, 1.678 s under a 30 % haste proc). Melee is the same with type 0
(3.6 s) - a Raptor Strike or Wing Clip that lands is a swing.
- While auto-repeat is on but the shot cannot go (moving, range, facing), the client retries every ~0.5 s: a
  `UNIT_SPELLCAST_SENT` + `UNIT_SPELLCAST_FAILED_QUIET` for spell 75 each time. No `PLAYER_SWING`. Blizzard's bar stays
  empty until a shot lands (SpookieUI's ranged bar shows "ready" meanwhile since 0.94.4).
- Aimed Shot (19434, 1.4 s cast here) does not stop Auto Shot: one shot went off 0.07 s before the cast finished
  (43.906 start, 45.240 Auto Shot, 45.307 Aimed Shot), another was held 0.13 s until the cast ended (102.690 failed
  quiet, 102.698 cast done, 102.829 shot). The character's cast animation hides the auto shot's.
- `START_AUTOREPEAT_SPELL` / `STOP_AUTOREPEAT_SPELL` fire with no payload; `UNIT_SPELLCAST_SENT`'s target is a secret string.
- Measured by SpookieUI's own recorder (0.94.3, `swingFacts`, build 70450, one session, hunter): a first shot's
  `UNIT_SPELLCAST_SENT` (75) comes about 0.45 s before its `PLAYER_SWING` (0.442, 0.467); refused retries fail in the
  same frame as their SENT (`FAILED_QUIET` at 0 s, 8 of 9; one at 0.077 s); shots in a running series come with no SENT
  at all (12 ranged swings, 2 led by a SENT; one SENT during a swing, 2.219 s after the shot). So a SENT is no signal
  for every shot: SpookieUI 0.94.4 shows the ranged bar "ready" from Auto Shot's own state and uses a SENT only to
  re-sync the aim.
- `autoRangedCombat` (CVar, default "1", live dump `references/live/idle/cvars.txt`; Settings > Combat
  AUTO_RANGED_COMBAT_TEXT): the client switches between Auto Shot and auto attack by itself as you come into and out of
  melee range (the user, 2026-10-19). Whether that switch fires STOP / START_AUTOREPEAT_SPELL (and a SENT) or happens
  silently is pending: the 0.94.4 recorder keeps, per dead-zone change, the STOP / START that followed and when.
- `COMBAT_LOG_EVENT_UNFILTERED` cannot be registered (see above).

## CopyToClipboard is protected (2026-09-23)

`CopyToClipboard(text)` exists (OsDocumentation.lua, HasRestrictions) but an addon call, even from a button's click,
is an ADDON_ACTION_FORBIDDEN ('UNKNOWN()'). No addon can write the clipboard; select the text and let the user Ctrl+C.

## UnitSelectionColor paints player-controlled units blue

For the player and pets it returns 0,0,1 (live dump). Camelot uses it for the target name strip, so a pet's strip is
blue by Blizzard's own design. For anything of ours use UnitReaction(unit, "player") + FACTION_BAR_COLORS.

## Auras with time left: the AuraContainer intrinsic (2026-09-23)

Blizzard_AuraContainer's toc says its XML templates load globally "to allow intrinsics and templates to be
instantiated by external code". Recipe (Modules/UnitFrames/Auras.lua): CreateFrame("AuraContainer", name, parent,
"CustomAuraContainerTemplate"); SetUnit(unit); AddAuraGroup(key, "HARMFUL"/"HELPFUL", { initializeFrame, maxFrameCount,
sortMethod = AuraContainerSortMethod.X, layout = { elementWidth, elementHeight, elementSpacing, lineSpacing,
forceNewLine } }); SetFlowLayoutMaximumLineSize(px). In initializeFrame create the regions on the button and hand them
over: SetIcon, SetDurationCooldown, SetDurationText(fontString, nil), SetApplicationCount, AddDispelTypeTexture. The
engine reads the auras; addon code never does. After PLAYER_ENTERING_WORLD the buttons are closed to tainted code
while auras are secret, so build at PLAYER_LOGIN. Blizzard's own target aura container answers SetMaxBuffs/SetMaxDebuffs,
but Blizzard resets them on every target change: see the 2026-10-05 entry "Hiding Blizzard's target/focus aura row".

## Two map taint vectors, confirmed 2026-09-24

ADDON_ACTION_BLOCKED "SpookieUI tried to call the protected function 'Frame:SetPropagateMouseClicks()'" appeared
when the world map opened, with these two things in the addon (0.14.9-0.14.14):
1. Writing extra entries into WorldMapFrame.ScrollContainer.zoomLevels (Blizzard's table) after CreateZoomLevels.
2. Calling CollapseQuestHeader / ExpandQuestHeader from addon code when the map opened (QUEST_LOG_UPDATE handlers
   then ran under the addon's taint, and Blizzard's map POI pins call SetPropagateMouseClicks in OnAcquired -
   SharedMapPoiTemplates.lua:521).
Both removed. Rule stands: no writes into Blizzard tables, no quest-log mutators from addon code. (0.77.3 tries
WorldMapFrame:SetMapID from a zone exit click behind a watchdog: see "WorldMapFrame:SetMapID from a pin click" below.)
Unrelated: BugSack cannot open its window on this client (CreateFrame: "Couldn't find inherited node
'CharacterFrameTabTemplate'") - BugSack's own bug; the error text is still in the chat notice.

## Wowhead's Forever dungeon-quest guide, deep-checked (2026-09-24)

- The guide page is JavaScript-rendered. `r.jina.ai` with `X-Return-Format: html` returns the rendered tables; the
  markdown rendering drops the faction icons, so "side" must be read from the `side_alliance.gif` / `side_horde.gif`
  cells. Parsed copy: `references/wowhead-forever-dungeon-quests.md` (217 rows, ids included).
- Wowhead quest pages show "Side: Alliance/Horde/None". "None" is the data's empty faction mask, nothing more: Important
  Heirlooms, An Ancient Grudge and Old Ironforge Incursion (Hall of Thanes) are "None", so the guide draws both icons
  on two of them. The givers stand in Old Ironforge and King Magni takes one back; Wowhead's own overview calls the Hall
  "an Alliance Dungeon". Kept as Alliance in Data/Forever.lua.
- Ruins of Lordaeron per the quest pages: Light's Justice is Horde (not both), Abominable Creatures, Bloodied Insignia
  and Remember That I Love You are Alliance, Unending Torment is Horde and handed in to Master Apothecary Faranell.
  Forever quest ids are now in Data/Forever.lua (96403, 96394, 96393, 98423, 96395; 92401, 92422, 95216, 92421, 97288,
  95250, 95195, 92415). Not yet seen in the client: whether the id scan agrees.
- Wowhead NPC pages carry player-reported pins in `g_mapperData` (`coords` as map fractions plus `uiMapId`): Thom Filch
  at Ironforge 32.5, 44.6 and Afadra Dunwall at 33.2, 47.6 (both "Old Ironforge"), Earthseer Farsen 64.8, 58.4 in Dun
  Morogh, Deathguard Kristof 65.2, 60.2 in Tirisfal, Tabitha Heartweaver 44.5, 42.9 in Silverpine, Morbin Lightbane
  57.6, 89.5 in the Undercity. The guide's "Afadra Dunwall /way 64.8 58.4" is a copy of Farsen's line.
- The guide's "Level" column (minimum to pick up) is hand-typed and disagrees with the database in 20 places (The
  Glowing Shard 10 vs 15, Leaders of the Fang 15 vs 11, ...). The database's MinLevel stays; the client is the judge.
- The guide's quest 7668 "The Darkreaver Menace" is 8258 in the 1.12 database (Sagorne Creststrider, shaman only);
  Wowhead's Forever page for 7668 was not checked. Eye of the Emberseer (6821, Duke Hydraxis) was missing and is now
  filed under Blackrock Spire.
- All class-only dungeon quests (paladin Test of Righteousness, warlock Orb of Soran'ruk, mage Rituals of Power / Power
  in Uldaman / Arcane Refreshment, shaman Darkreaver Menace) now carry `class` in Data/Dungeons.lua and are hidden for
  other classes. The Demon Forge (blacksmiths only) is a profession gate the database does not express.

## Client bug: the barber shop indexes CharacterCreateFrame (2026-09-24, BugSack)

`Blizzard_CharacterCustomize/Camelot/Blizzard_CharacterCustomize.lua:450` (`CharCustomizeMixin:UpdateSmallButtons`)
reads the global `CharacterCreateFrame`, which exists only on the glue screen. Opening the barber shop in game runs it
through `BarberShopFrame` and errors 33 times per visit. Pure Blizzard stack, not an addon; it aborts the rest of the
category change, so the barber's option list can come up half-drawn.

## Your own auras apart from others' in an AuraContainer (2026-09-24, SpookieUI 0.14.30) [LIVE: doubled on a far unit 2026-10-21; guarded]

**Live result (user screenshots 2026-10-21, a party member on another continent as target, 9 buffs, none cast by the
player):** our target row, built as two groups in ONE CustomAuraContainer (`HELPFUL|PLAYER` = "own": 26 px, green own
border; `HELPFUL|!PLAYER` = "others": 22 px, grey border), showed every buff twice - 6 big green-bordered icons and the
same buffs again small and grey - and a debuff (the pumpkin) twice above the frame. 0.99.2 made every row one plain
group because of it; the split is back with a guard (user decision 2026-10-21).
- Why both groups can take one aura: nothing in Blizzard's container keeps an aura out of a second group. Each enabled
  group is asked on its own with its own filter (the parse asks `C_UnitAuras.GetUnitAuraInstanceIDs(unit, filter)` /
  `IsAuraFilteredOutByInstanceID(unit, id, filter)` per group; Blizzard_AuraContainerGroups.lua:159-170
  UpdateAuraInGroups, :541-559 ShouldIncludeAuraInGroup), so if the engine answers "matches" for both `PLAYER` and
  `!PLAYER` the aura lands in both. `AuraUtil.IsValidFilterString` passing says nothing about this.
- **Working theory, not proven by a recorder (the user declined one): the unit was far away.** Blizzard's docs say aura
  data can be missing "if querying a unit that is not visible (eg. party members on other maps)"
  (Blizzard_APIDocumentationGenerated/UnitAuraDocumentation.lua:461), and the doubled target was on another continent.
- **Rule: a `PLAYER` / `!PLAYER` split in one container needs a guard for units that are not visible.**
- The guard (Modules/UnitFrames/Auras.lua, "Far units" in the module section; docs/harness/auravisible.lua): every
  group is declared at build and never removed (removed groups lose their buttons for good,
  Blizzard_CustomAuraContainer.lua:641-646). While `UnitIsVisible(row.unit)` is false the row shows ONE group: the own
  group `SetAuraGroupEnabled(key, false)`, the others' group `SetAuraGroupFilterString(key, row.filter)` (plain), so every
  aura shows once in the others' look; visible again, the own group is enabled and the others' filter goes back to
  `|!PLAYER`. Both setters run `UpdateAllAuras` themselves (Blizzard_ManagedAuraContainer.lua:201-204,
  Blizzard_CustomAuraContainer.lua:370-379); we call it once more. `UnitIsVisible` is never secret
  (UnitDocumentation.lua:2428 has no secret flags; live combat dump references/live/combat/secrets.txt:122 reads
  `UnitIsVisible(target) => true` in combat). The setters have no combat check in the source (they assert on their
  arguments only; `DenyTaintedAccessWhenAurasAreSecret` is put on the buttons, Blizzard_AuraContainerShared.lua:108),
  like the `UpdateAllAuras` a target change already calls in combat; if one raises anyway the row keeps its mode and
  the switch waits for PLAYER_REGEN_ENABLED. Checked on PLAYER_TARGET_CHANGED / PLAYER_FOCUS_CHANGED; no event says a
  unit became visible (EllesmereUI's raid frames poll `UnitIsVisible` each second), so a 1 s ticker runs only while the
  module is on and a target or focus exists that is not visible. Not covered: a unit that leaves sight while it stays
  targeted (no event, no ticker then) - re-targeting fixes it. `/spookie auraprobe` prints each row's mode.
- Still built on the same token without that guard: Nameplates/PlateAuras.lua's enemy debuff row (`own` =
  `HARMFUL|PLAYER|INCLUDE_NAME_PLATE_ONLY`, `others` = `HARMFUL|!PLAYER|...`, P.DebuffFilters) and
  Nameplates/BuffRow.lua's "Your buffs" (`HELPFUL|PLAYER`). A nameplate unit is always near, so the far-unit cause
  would not apply there.

What the 2026-09-24 entry read from the source (corrected 2026-10-21):
- `AuraUtil.AuraFilters` (Blizzard_FrameXMLUtil/AuraUtil.lua:270) has `PLAYER` = cast by the player, pet or vehicle,
  and `AuraUtil.AuraFilterNegationPrefix = "!"` (line 296): `IsValidFilterString` accepts `HARMFUL|!PLAYER`
  (NOT_CANCELABLE was replaced by `!CANCELABLE`, so the engine side takes the prefix too).
- `candidateFilters.isFromPlayerOrPlayerPet` exists too (Blizzard_AuraContainerUtil.lua:141). The old entry was wrong
  twice: the field is NOT secret out of combat (references/live/idle/secrets.txt:36 reads
  `isFromPlayerOrPlayerPet=true` in plain aura data), and it does not mean "yours": it is cast by ANY player or player
  pet. Blizzard's own target frame tells yours by `sourceUnit` (`UnitIsUnit("player", caster)` /
  `UnitIsOwnerOrControllerOfUnit`, TargetFrameAuraContainer.lua:395-398, and ShouldShowAuraWithLargeSize :413-425) and
  uses `isFromPlayerOrPlayerPet` to hide other players' auras on hostile NPCs (:404-408). So it cannot replace `PLAYER`.
- Group layout options (Blizzard_AuraContainerShared.lua:158): `elementWidth/Height` per group, `groupSpacing`,
  `layoutIndex` (order in the shared flow), `forceNewLine`. `SetAuraGroupLayout`, `SetAuraGroupFilterString`,
  `SetAuraGroupEnabled`, `SetAuraGroupCandidateFilters` stay open at runtime.
- The dispel-type border (`AddDispelTypeTexture`, style Border) gets Blizzard's 40 x 40 atlas
  `ui-debuff-border-<type>-noicon` with IgnoreAtlasSize (Blizzard_CustomAuraButton.lua:522-525, Mainline/AuraUtil.lua:
  20-24); Blizzard draws that art 40 x 40 centred on a 30 px icon (BuffFrameTemplates.xml DebuffBorder), so hang it a
  sixth of the icon past each edge and keep it on a frame above the button's Cooldown (a child frame draws over its
  parent's regions). At 1 px out (TargetFrameAuraButton.xml's numbers for the old UI-Debuff-Overlays file) the art's
  frame was squeezed inside the icon, under the sweep (report 2026-10-21: "the border doesn't sit right").

## Preview strip vs the live target frame (2026-09-24, screenshots) [OPEN]

The preview's target mock (Modules/UnitFrames/Preview.lua, BuildTarget) uses TargetFrame.xml's numbers: health
126x20 ending at container LEFT+148, mana 134x10 hung 8 right of it, portrait 58 at TOPRIGHT -26,-19, both
masks at their XML offsets. Pixel rows of the two screenshots: in the preview the mana bar runs about 6 units
past the health bar's end and straight into the portrait disc; in game about 3, and the ring's dark edge sits on
top of the bar ends. Camelot's TargetFrame.lua moves no bar. Not yet known: the size Forever's atlases actually
have (the masks and the ring), and the frame levels the live container and content end up with. Measurement to
take: hover the seam and run `/probe under TargetFrame`, then the same spot on the preview with `/probe under
SpookieUIPanel`; compare the rects of FrameTexture, Portrait, HealthBarMask and ManaBarMask.

## Nameplate cvars and bitfields used by SpookieUI 0.14.40 [SRC + live cvars 2026-09-22, in-game test pending]

- `nameplateInfoDisplay` (NamePlateConstants.INFO_DISPLAY_CVAR) is a bitfield over Enum.NamePlateInfoDisplay
  (CurrentHealthPercent=1, CurrentHealthValue=2, RarityIcon=3; live enums). NamePlateHealthBarMixin:UpdateTextDisplay
  reads it and the bar, a TextStatusBar, writes the text itself (secret-safe). Both bits on give Blizzard's BOTH
  format "(30%) 515" (TextStatusBar.lua:180); the order cannot be changed from an addon.
- `nameplateStackingTypes` is a bitfield over Enum.NamePlateStackType (Enemy=1, Friendly=2); `nameplateOverlapH` 0.8
  and `nameplateOverlapV` 1.1 live. `nameplateSelectedScale` 1.2 is the "Your target" slider that already existed.
- TextStatusBar texts on the unit frames: `bar.TextString`, `bar.LeftText`, `bar.RightText` (PlayerFrame.xml:219,
  TargetFrame.xml:172; the ToT bars inherit TextStatusBar). Blizzard only writes text into them, never a font.
- The nameplate cast bar's background is `castBar.Background` (Blizzard_NamePlateCastingBar.xml:11, atlas
  ui-castingbar-background); tinted with SetVertexColor/SetAlpha.
- Target arrows try the atlases NPE_ArrowRight/Left, then common-icon-forwardarrow/backarrow (both in Blizzard's
  source, existence in this client unverified: C_Texture.GetAtlasInfo decides at runtime; the fallback is » and «).
- Test mode leak (screenshot 2026-09-24): Panel.ApplyTest stopped the samples through TestMode.test.Stop, which
  honoured castTimer.testModeStays even when the box had been unticked. Stop now takes "still wanted".

### 2026-09-24 07:10, `/probe under TargetFrame` on the name box [LIVE, build 69977, scale 0.792 px/unit]
- TargetFrame 232x100 units (183.7x79.2 px). Frame art `UI-HUD-UnitFrame-Target-PortraitOn` is 192x67 units
  (152.1x53.1 px), centred: x 20..212, y 16.5..83.5 from the frame's bottom. Not the 232x100 the retail art has.
- Strip `UI-HUD-UnitFrame-Target-PortraitOn-Type`: 135x18 units at x 22..157, y 57..75 from the bottom, i.e.
  TOPRIGHT -75,-25 as the XML says; it draws in a frame at level 502 over the art's 501. Name 117x12 at x 25..142,
  y 61..73 (top at -27), text "Vyrizu Lightborne", class-coloured strip 0.96 0.55 0.73 (our classStrip).
- The pointer (63.6 units from the bottom) hit the art, the strip and the name, NOT the health bar: the live
  health bar is not where TargetFrame.xml puts it (bottom at centre+2 = 52, top 72, which would contain 63.6).
  Blizzard's own TargetFrameTemplate cloned by the preview (0.14.45) put the bar exactly there, under the name.
  Something at runtime lowers the bars on the live frame; the second probe (pointer on the health bar) gives where.
### 2026-09-24 07:13, `/probe under TargetFrame` on the health bar [LIVE]
- Our shade texture (ARTWORK/1, SetAllPoints on Blizzard's HealthBar) reports the bar: 126x20 units at x 23..149,
  y 40..60 from the frame's bottom. So the live HealthBarsContainer sits at BOTTOMRIGHT = container LEFT +148, -10,
  12 units under the XML's +2. HealthBarMask 128x32 at x 22..150, y 34..66 (TOPLEFT -1,+6 of the bar, as the XML).
  The fill texture itself is not listed (its rectangle is secret). The strip (57..75) overlaps the bar's top 3 units.
- Preview 0.14.47 anchors both the template clone's container and the hand-built bar at -10.

## Nameplate text: Blizzard's "slug" halo (2026-09-24) [SRC]

`SystemFont_NamePlate` (Blizzard_Fonts_Shared/Shared/GameFonts.xml:297) is FRIZQT at 9 with `slug="true"`: a soft
dark halo the engine renders behind the glyphs. It is a property of the font definition, not a SetFont flag, so
"OUTLINE"/"THICKOUTLINE"/"" cannot reproduce it. SpookieUI's "Default" outline (health text since 0.14.42, the name
since 0.14.66) leaves the font object's own flags alone, which is what keeps the halo; whether it survives a
SetFont to another file (Expressway) is what the user saw as "..." - not measured.

## Which units get a nameplate: the show cvars (2026-09-24) [SRC + live cvars 2026-09-22]

Forever's Settings window offers only nameplateShowAll, nameplateShowEnemies (+ EnemyMinions, EnemyMinus),
nameplateShowFriendlyPlayers (+ FriendlyPlayerMinions, only-name, class colour, realm), nameplateShowFriendlyNpcs
and nameplateShowOffscreen (Blizzard_SettingsDefinitions_Frame/Nameplates.lua). The client still carries the
retail set: nameplateShowEnemyPets / EnemyGuardians / EnemyTotems and nameplateShowFriendlyPlayerPets / Guardians /
Totems, all default 0 (references/live/idle/cvars.txt). Retail's engine treats the minions cvar as the parent of
pets, guardians and totems. Critters and vanity pets have no cvar: SpookieUI 0.14.84 hides the plate's UnitFrame
by UnitCreatureType ("Critter", "Non-combat Pet"); the engine still places and click-targets the plate. In-game
test pending.

## Settings backup vs the setup wizard (2026-09-24, settings lost on an alt)
> **Superseded (0.15.0, 2026-09-27):** SavedVariables load again since build 70009 (rulebook 5.1); the macro backup was retired - Backup.Retire reads `SUI-*` once if the SavedVariables come up empty, then deletes them. `/spookie backup` is gone. Kept for history.


The wizard was per character; on an alt whose SavedVariables were lost, "Spookie's setup" reset every module and
the 3 s backup then overwrote the only macro copy with the reset state. From 0.14.84 the wizard runs once per
account (any setupDone entry), grown records (flights, mail characters/recent, learned, trained, foreverIDs,
window, minimapIcons, resizeHintShown) stay out of the macros, MAX_MACROS is 40 of the account's 120, a skipped
save is remembered in SpookieUIDB.backupSkipped and said at the next login, and `/spookie backup` (Report) prints
how many macros the current settings take.

## Tooling: heredocs through the agent's Bash tool drop backslashes (2026-09-24)

A `cat <<'EOF'` or `node -e` sent through the Bash tool lost every `\` (a toc line with `Modules\Nameplates\...`
never matched). Build such strings with String.fromCharCode(92) in a script file, or use sed on the file directly.

## World map: Blizzard's pins sit at frame level 2000+ (2026-09-27) [SRC, live test pending]
- `MapCanvas_PinFrameLevelsManager.lua`: pin frame levels are absolute, starting at 2000; the explored-area art is a
  pin (`PIN_FRAME_LEVEL_MAP_EXPLORATION`, about 2002). An addon frame on the canvas at canvas level + 50 is drawn
  under it: SpookieUI's map pins vanished in every explored area of a zone map and showed on continent maps.
- Fix (0.15.2): `WorldMapFrame:GetPinFrameLevelsManager():GetFrameLevelStart("PIN_FRAME_LEVEL_DIG_SITE")` as the
  overlay's level - a pure read, no write into Blizzard tables.

## CHAT_MSG_SYSTEM text can be secret (2026-09-28, BugSack from What's Training?) [LIVE]
- "attempt to perform string conversion on a secret string value (execution tainted by 'WhatsTraining')" at
  WhatsTraining/Classes/HunterPets.lua:48: `string.match` on the CHAT_MSG_SYSTEM message ("You have learned a new
  spell: ..."), hunter level 16. Rule: every chat event handler checks `issecretvalue(message)` before any string
  function, and must not rely on chat text for things that happen in combat (a tamed beast teaching a rank).

## Auction House: commodities and item classes (2026-09-30, /probe ah in Orgrimmar) [LIVE]
- Build 70058. Retail C_AuctionHouse throughout. `C_AuctionHouse.GetAuctionHouseInfo` and `IsNeutralAuctionHouse`
  do not exist; `IsThrottledMessageSystemReady` and `SupportsCopperValues` both return true.
- `GetItemCommodityStatus`: every stackable vanilla item is a **commodity (2)**: food, potions, trade goods (parts,
  leather, pearls), arrows. Unique items are **items (1)**: recipes, bags, the Hearthstone. So stacks post with
  `PostCommodity` (whole quantity, one listing) and gear/recipes with `PostItem` (multisell for identical copies).
- Item classes use the **retail numbering**: 0 Consumable (0/1 Potions, 0/5 Food & Drink), 1 Container, 6
  Projectile (6/2 Arrow), 7 Trade Goods (7/1 Parts, 7/6 Leather, 7/11 Other), 9 Recipe (9/1 Leatherworking),
  15 Miscellaneous. Not yet seen but expected by the same numbering: 7/5 Cloth, 7/7 Metal & Stone, 7/9 Herb,
  7/10 Elemental, 7/12 Enchanting.
- `IsSellItemValid(location, false)` is false for the Hearthstone and for Harvest Fish (vendor price 0), true for a
  vendor-0 Sharp Arrow. It decides what can be listed, not the vendor price.
- Still open: ReplicateItems timing (`/probe ah scan`), the cut (`/probe ah mail`), and neutral AHs (no API: Gadgetzan,
  Booty Bay and Everlook would have to be told apart by zone).

## Auction House: never read the whole replicate list in one frame (2026-09-30) [LIVE, incident]
- SpookieProbe 0.7.0's `/probe ah scan` read every `GetReplicateItemInfo` row in one frame on every
  `REPLICATE_ITEM_LIST_UPDATE`, without unregistering, for 30 s. The client dropped to ~0 fps for minutes and dragged
  the whole PC down (other windows lagged). Reading an unloaded row requests its item, which fires the event again.
- Rule: unregister `REPLICATE_ITEM_LIST_UPDATE` on its first firing, read rows in small batches spread over frames
  (SpookieUI's Scan.lua: 250 a frame, timed batches), and never loop the whole list inside an event handler.
- Measured with 0.7.1 (Orgrimmar, Classic Beta PvP, 02:11): **77,267 rows**, the list arrives **11.1 s** after the call,
  and 1 of the first 200 rows lacked full info (~0.5%). ReplicateItems itself did not freeze the client. At 250 rows
  a frame SpookieUI reads it in about 310 frames (~5 s at 60 fps).
- 2026-09-30 04:0x: a second `ReplicateItems` within 15 minutes of an unfinished one (the AH closed mid-read) got no
  `REPLICATE_ITEM_LIST_UPDATE` at all, and so did a later try (stuck at the wait estimate, 04:1x): the server's
  throttle counts calls, not finished scans, and may restart on an early call - unverified. SpookieUI 0.29.9 still
  gives its own timer back after an unfinished scan (the user's call): a refusal costs a 30 s wait, never a lock.
  To learn the real rule: after a refusal, wait a full 15 minutes without pressing, then scan once.

## Item links: random suffixes are bonus IDs (2026-10-01, printed in game) [LIVE]
`Buccaneer's Cape of Frost Protection` from the bags: `item:14167::::::::20:1485::1:1:12742:1:28:5240:::::`.
The classic suffix field (7th after the id) is empty; the suffix is bonus ID 12742 (numBonusIDs 1). Anything that
tells versions of an item apart must read the bonus IDs (SpookieUI P.KeyFromLink since 0.33.5). Printing a raw link:
the chat edit box turns a typed `|` into `||`, so use `string.char(124)`:
`/run local _,l=GameTooltip:GetItem() print((l:gsub(string.char(124),"!")))`.

## Auction House: item search answers carry a key that is not level/suffix 0 (2026-10-01) [LIVE, incident]
SpookieUI 0.33.1 accepted ITEM_SEARCH_RESULTS_UPDATED only when the answer's itemKey had itemLevel and itemSuffix 0
(the key it searched with, MakeItemKey(itemID)). On Forever no gear answer passed: every search ran into its 5 s
timeout (four gear items = 20 s). Match on itemID only, as Blizzard's frames do.

## Auction House: item search results are filed under the item's full key (2026-10-01, /spookie sellwhy) [LIVE]
SendSearchQuery(MakeItemKey(itemID)) for random-suffix gear answered ITEM_SEARCH_RESULTS_UPDATED, but
GetNumItemSearchResults(MakeItemKey(itemID)) read 0 rows (Blizzard's Browse showed 2 of that cape). Read results with
the itemKey the event names, and search a bag item with C_AuctionHouse.GetItemKeyFromItem(location), as Blizzard's
sell page does (SpookieUI 0.34.2). Deals still searches single items by bare item ID: same risk, unverified.
[Confirmed for Deals 2026-10-05: see "random-suffix versions read Sold".]

## Auction House: item (non-commodity) prices must be whole silver (2026-10-01) [LIVE, incident]
PostItem with a buyout like 8s 99c fails with "Internal auction error"; 60s and 9s posted fine. Blizzard's sell frame
says so too (Blizzard_AuctionHouseSellFrame.lua:427 "AH prices must be in silver increments", undercut = 1 silver at
:348). Commodities on Forever do carry copper (Blood Shards listed at 23c). SpookieUI rounds item prices down to silver
since 0.34.3.

## Secure action buttons must register for clicks up AND down (2026-10-03)

The rare target button (SecureActionButtonTemplate, type "macro", /targetexact) was registered with
RegisterForClicks("AnyUp") only. In game the click arrived (PostClick fired) but no target was taken, while the same
/targetexact typed in chat worked. SecureActionButton_OnClick (Blizzard_FrameXML/SecureTemplates.lua) acts on the
press when it decides useOnKeyDown (cvar ActionButtonUseKeyDown, the retail default) and on the release otherwise -
so register RegisterForClicks("AnyUp", "AnyDown"); it acts on exactly one. PostClick fires for both and does not
prove the action ran.

**A /click from a macro must not land on a type "macro" button (2026-10-11) [report + SRC; in-game confirmation of
the fix pending].** The smart Food macro (`/click SpookieUISmartFood`) did nothing although the button was armed
(smartLast 3771/1708) with `type="macro"`, `macrotext="/use item:3771\n/use item:1708"`, useOnKeyDown false and up+down
registered. `/click` sends `button:Click("LeftButton", false)` (SlashCommands.lua SLASH_COMMAND.CLICK);
SECURE_ACTIONS.macro then calls `C_Macro.RunMacroText` while the outer macro is still running - a macro inside a
macro, executed by the single C-side line loop of MacroExecutionManager.lua - and nothing ran. Use `type="item"`,
`item="item:ID"` instead: SECURE_ACTIONS.item calls SecureCmdItemParse + SecureCmdUseItem, exactly what `/use` does,
with no macro in between. One item per button (two /use lines in one press need two buttons/macros).

**A macro's icon follows its #showtooltip only with the question-mark icon (2026-10-11) [SRC; the /click case and
EditMacro at PLAYER_LOGOUT unconfirmed in game].** The default ("?") macro icon is file 134400
(`Constants.CurrencyConsts.QUESTIONMARK_INV_ICON`; IconDataProvider.lua: index 1 of the picker, `QuestionMarkIconFileDataID`),
and a macro carrying it has its icon overridden by its text: Blizzard_MacroUI's SaveMacro re-selects the macro after
`EditMacro(i, nil, nil, text)` "to update the selected icon art if needed (default overridden icon case)", and
`GetMacroInfo` returns that resolved texture while `C_Macro.GetSelectedMacroIcon` returns the chosen one. The
#showtooltip directive is read C-side (`C_ActionBar.IsMacroActionWithShowTooltip`: "a macro with an explicit
#showtooltip directive"); its argument parsing is not in the Lua source. SpookieUI's smart macros use
`#showtooltip item:ID` + `/click SpookieUISmart<Kind>` with icon 134400 and rewrite that line only at PLAYER_LOGOUT
(the UI is torn down right after, so the slot event's taint cannot matter) - whether the client saves an EditMacro made
inside PLAYER_LOGOUT is open: `/spookie macros` right after a /reload shows each macro's item next to its button's.

## Bags: Forever runs retail's ContainerFrame.lua; the reagent bag is bag 5 (2026-10-04) [SRC + live dump]
- Blizzard_UIPanels_Game's toc loads `[Family]\ContainerFrame.lua [AllowLoadGameType mainline]`, i.e.
  `Mainline/ContainerFrame.lua`, on Camelot; `Camelot/ContainerFrame.lua` (17 lines) only adds portrait and jump-hint
  tweaks. So the bag functions are retail's: ToggleAllBags, ToggleBackpack(_Combined/_Individual), OpenBag, CloseBag,
  IsBagOpen, OpenAllBags, CloseAllBags (all in references/live/idle/functions.txt).
- `Enum.BagIndex.ReagentBag = 5`, `NUM_TOTAL_BAG_FRAMES = 5`, `NUM_CONTAINER_FRAMES = 7`, `CharacterReagentBag0Slot`
  exists. Bindings_Camelot.xml: OPENALLBAGS -> ToggleAllBags(), TOGGLEBACKPACK -> ToggleBackpack(), TOGGLEREAGENTBAG1
  -> ToggleBag(5).
- By the source ToggleAllBags already opens bag 5 (it loops to NUM_TOTAL_BAG_FRAMES); ToggleBackpack does not (the
  backpack alone, or the combined frame, which never holds bag 5: IsUsingCombinedBags(5) is false). Whether B on the
  user's client is OPENALLBAGS or TOGGLEBACKPACK, and whether bag 5 then opens: `/spookie bags` (SpookieUI 0.47.x). [OPEN]
- Opening a bag from addon code (OpenBag in a hooksecurefunc) builds its frame and item buttons tainted
  (ContainerFrame_GenerateFrame). SpookieUI does it out of combat only, so no item button is set up by addon code in
  combat (C_Container.UseContainerItem is the protected call at risk).

## Vendor data: classic-db checked against Wowhead Classic (2026-10-04) [WEB + one LIVE sighting]
- No Forever-specific vendor database exists (searched 2026-10-04: Wowhead has no Forever NPC/item database [WRONG, see "Zone level data": wowhead.com/forever exists], the
  forever-hunter wiki covers mechanics only, todayinwow and the forever-bugs tracker list no vendor stock). The closest
  source is Wowhead Classic (classic era): each item page's "Sold by" tab and each NPC page's "Sells" tab
  (`https://www.wowhead.com/classic/item=<id>`, `.../classic/npc=<id>`; the listview data is in the page HTML, curl works).
- The map's ammunition and pet food layers (Data/POI.lua) come from CMaNGOS classic-db `npc_vendor`, filtered by
  `data-sources/wowhead-vendors.json` (made by `data-sources/vendor-check.js`): a vendor keeps only the kinds Wowhead
  lists it under. Removed that way: Burkrum (6028, armor only, also seen in game on Forever), Mazk Snipeshot (2685,
  engineering goods), Malygen (2803, drinks and ammo, no mushrooms), Garon Hutchins (16543, no Sells tab).
- Known gaps: Wowhead Classic is not Forever. Forever can still differ (Burkrum was spotted in game first); a vendor
  only Wowhead lists is not added (no spawn in classic-db, or holiday stock); items without a Sold by tab on Wowhead
  (Spotted Yellowtail 6887) count as not sold. A vendor found wrong in game goes into EXCLUDE in build-poi.js with the
  date. There is no runtime merchant scanning (0.48.1's was removed at the user's request).

## Auction House: Deals v2 - what needs a press, what does not (2026-10-04) [SRC, live test pending]
Read in Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua, ContainerDocumentation.lua and Blizzard's AH
frames for this client; built into Modules/AuctionHouse/Deals.lua and DealsVendor.lua.
- `C_FriendList.SendWho` is `HasRestrictions` too (FriendListDocumentation.lua): a who search starts only from a click or a
  typed command, never from a timer or an event handler. Layer keeps no Swap for later: a press inside the gap between
  two asks shows the seconds left, the press after it searches (0.99.624; a queued L.Swap from C_Timer.After was caught
  in review before it shipped).
- `C_AuctionHouse.PlaceBid` and `StartCommoditiesPurchase` are `HasRestrictions`: one hardware event (click or key press)
  each. One click can never buy 200 auctions; a timer or event handler can never bid. Deals' answer: one Buy next button,
  Space bound to it while the page is open (SetOverrideBindingClick, the post key's pattern) and a CLICK binding in
  Bindings.xml for any key; each press buys the next best deal at once, with no confirm dialog.
- `ConfirmCommoditiesPurchase` has no restriction flag: Deals sends it from COMMODITY_PRICE_UPDATED by itself, so a
  stackable's whole cheap quantity costs one press. If no COMMODITY_PURCHASE_SUCCEEDED/FAILED comes within 3 s (or
  ADDON_ACTION_BLOCKED names it) it needs a press here: Buy next reads Confirm and `SpookieUIAuctionDB.dealsAutoConfirm`
  = "press". `/spookie ahprobe` prints which.
- `GetReplicateItemInfo` returns no auctionID, so a single item cannot be bought from the scan: one item search per item
  finds all its auctions (first page, sorted by price) and each press is a PlaceBid on the next one, no search between.
  A bid on an auction that sold is refused (AUCTION_HOUSE_SHOW_ERROR, Enum.AuctionHouseError.ItemNotFound = 4): drop it,
  bid on the next.
- `ItemSearchResultInfo.buyoutAmount` is the price of ONE item: Blizzard's item sell frame puts it into its per-item
  price box and totals quantity * price (Blizzard_AuctionHouseItemSellFrame.lua:325, 440). Its Buyout button bids that
  raw value (Blizzard_AuctionHouseUtil.lua:134 -> Blizzard_AuctionHouseFrame.lua:859 -> :11). Deals bids the raw value
  too; for a stack of a non-commodity (quest pages) a refusal as too low switches it to the stack's price for good
  (`dealsStackBid` = "total"). Whether the server wants per-item or total for a stack: [OPEN], `/spookie ahprobe` says
  which was learned. The 2026-10-04 "lowest 8c" for Page 9 (cheapest 5s, 6 available) is NOT explained by the per-item
  fix alone (5s / 6 = 83c): the probe's raw rows are needed.
- A stackable that is not a commodity (stack size > 1, sold per auction) answers COMMODITY_PRICE_UNAVAILABLE to
  StartCommoditiesPurchase; Deals then searches, gets item rows, and buys it auction by auction.
- `C_Container.UseContainerItem` has no restriction flag; QoL/Merchant.lua sells junk with it from timers. Sell deals
  sells one stack in the click and the rest on a 0.2 s timer; if the timed ones stay in the bags it falls back to one
  click per stack ("Sell next").
- AH purchases on Forever land in the MAILBOX, not the bags [LIVE 2026-12-01]: a commodity purchase gives the system line "You won an auction for Raw Mithril Head Trout (x11)" and the bags do not change (the planner bought 3 x 11 before it counted purchases as pending mail). Count what was bought as on its way until the inbox shows it.
  (`dealsDelivery`); in the bags, Buy next stops at full bags.
- ReplicateItems exists and is the only full scan (77k rows in 11 s, 2026-09-30); rows are read with a 6 ms frame
  budget (250..2000 a frame). Scan stats (`scanStats`) and the next allowed scan are in `/spookie ahprobe`.

## Bindings.xml: one header per addon (2026-10-04)

`header="SPOOKIEUI"` may appear on one Binding only. A second Binding carrying the same header gave
"LUA_WARNING: Binding header SPOOKIEUI was attempted to be loaded more than once. Source: SpookieUI/Bindings.xml".
Later bindings sit under the header without the attribute.

## Auction House: Deals rows read "Sold" right after a scan (2026-10-04, 0.49.x in game) [SRC + sim, live check pending]
- Report: ~30 deals, ~27 read Sold straight after a scan. Two code paths could produce that with no evidence:
  1. Deals matched live rows to the deal by the exact version key (suffix + every bonus ID). A row whose link carried
     one bonus ID more or less than the scan's link (same item, same name) was neither "cheap" nor "too dear", and an
     answer with only such rows ended as Sold. Now a row is the deal's version when the key matches OR the link name
     matches (a random suffix is part of the name); the row's own vendor price guards the profit.
  2. Live.lua's every-version search answered after a 0.3 s settle even when it had read 0 rows - an empty bare-key
     answer before the full-key one read as "none listed". Now an empty settle keeps listening up to 1.5 s (each new
     key settles again); only then is it empty.
- Rule: a row is Sold only after a search ANSWERED and held none of its auctions; while a search runs it reads Checking,
  with no answer it reads Retry. `/spookie ahprobe` prints, for the first Deals rows, the key searched, the keys
  answered and how many rows were cheap / too dear / other version / ours / tried - the in-game evidence for which of
  the two it was (or something else).

## Auction House: sell window item states (2026-10-04)
- Per item (db.sellStates, right-click menu on a row): Auto (default; checked every visit, ticked at Good price / A bit
  low / no history / scan price, unticked at Low / Far under / vendor), Always sell, Keep (never checked, never listed,
  shown dimmed reading Keep). A left click only changes the open window. The old keepList is moved to Auto once.
- Live prices are reused for 2 minutes (LIVE_MAX_AGE); the popup searches older ones again when it opens. Re-check
  prices in the header searches every row not kept, through Live's throttle-aware queue.

## Zone level data (2026-10-05) [SRC client tables + WEB]
- Data/ZoneLevels.lua (built by `data-sources/build-zonelevels.js`, checked by `data-sources/check-zonelevels.js`,
  report in `data-sources/out/zonelevels-check.json`) gives every zone `{ min, max, estimated?, src }`; src is
  "classic" (the classic range, which Forever's data agrees with) or "forever" (a zone Forever added).
- Forever data that holds zone levels: (1) the client's own AreaTable (wago.tools, build 1.60.1.70205,
  `data-sources/rares/AreaTable_1.60.1.70205.csv`): ExplorationLevel per sub-area; Riverglades 36-44, Zephras Isle 3-12,
  Shen'dralas and Mount Hyjal 0 (none set). AreaTable.ContentTuningID is set only on 21 dungeon rows, UiMap's never, so
  C_Map.GetMapLevels gives nothing for open-world zones. (2) Wowhead Forever: `https://www.wowhead.com/forever/zone=<AreaTable
  ID>` carries NPC and quest listviews with min/max level and envChange status (new/updated/unchanged) in the HTML;
  curl works with a Firefox User-Agent and Accept headers (plain WebFetch drops the data). This corrects the vendor note
  above: Wowhead does have a Forever NPC/quest/zone database.
- Classic zones are not retuned: Wowhead Forever's NPC levels equal CMaNGOS classic-db for 7209 of 7402 NPCs on the 45
  zone pages (the rest are summons, scaled quest NPCs and ?? bosses); beastmaster.io's beasts match for 545 of 552; the
  client's ExplorationLevels equal Classic Era's (1.15.9.70003) except new sub-areas. New Forever pockets inside classic
  zones (they do not move a zone's range): Gloomrise in Mulgore (mobs 27-29), Shadowvale/Whispering Forest in Tirisfal
  (8-10), Lost Watcher/Defender in Duskwood (24-25), level 56 sub-areas Ironforge Submarine Facility (Dun Morogh),
  Martsirt (Hinterlands), Poacher's Den (Burning Steppes).
- Changed 2026-10-05: Mount Hyjal 60 -> 55-60 (every hostile mob Wowhead Forever lists is 55-59, though guides say
  "level 60 endgame"); Shen'dralas ~35-45 -> ~40-45, still estimated (6 mobs 40-43, 3 quests at 43, required 30, a beta
  comment "mobs are around level 42"; no published range). Riverglades stays 35-45 (Blizzard Watch's 30-45 is not borne
  out: its hostile mobs are 36-44). todayinwow's Forever Watch lists item reveals only (no zones, NPCs or quests).
- Beta data: the beta capped at 20/30, so high-level Forever NPC levels come from sniffs that may change by launch
  (2026-11-04). Re-run `node check-zonelevels.js` (delete `wowhead-cache/zone-forever-*.html` to refetch) after launch.

## Escort and timed quests: checked on Wowhead Forever (2026-10-05) [WEB]
- Data/QuestSkip.lua noAccept comes from the VERIFIED list in `data-sources/build-questskip.js`, checked by
  `data-sources/check-questskip.js` (pages cached as `wowhead-cache/quest-forever-<id>.html`, report
  `out/questskip-check.json`). Candidates: classic-db party-accept (QuestFlags bit 2), LimitTime, event-complete
  (SpecialFlags bit 2) and escort-worded quests, plus every Forever-only quest (Wowhead Forever's quest list split by
  level, `/forever/quests/min-level:A/max-level:B`, 1000 rows per page; level 60 split again by required level).
- Party-accept is not an escort sign: in classic-db it also marks talk, wait, emote, duel, battleground and pet-taming
  quests (94 of 172 old entries were wrong). Wowhead classic/Forever pages show no "Escort" type; the evidence is the
  objective text and description. A timed quest shows `[li]Timer: 30 minutes[/li]` in the infobox markup, and every
  Wowhead timer equals classic-db LimitTime; two LimitTime quests show none: Master Angler (8193, dropped: a weekly
  turn-in) and Tanaris Field Sampling (654, kept: item-started, its text gives two hours). Forever-only quests: no timers;
  five new escorts (87491, 93585, 96204, 97331, 98430).
- Rate: Wowhead's CloudFront blocks a burst (about 140 pages at 2.2 s apart got a small "Request blocked" 403 page);
  3.5 s apart ran clean. Never cache the 403 page.

## Classic spellbook: art, APIs, secure layout (2026-10-05) [SRC + WEB, in-game test pending]
- Forever does not load the vanilla SpellBookFrame (Blizzard_UIPanels_Game.toc: Vanilla/SpellBookFrame.* only for
  vanilla/tbc/wrath); its book is Blizzard_PlayerSpells with Camelot overrides (icon tabs per skill line, a pet and a
  transmog category). TOGGLESPELLBOOK / TOGGLEPETBOOK call PlayerSpellsUtil.ToggleSpellBookFrame (Bindings_Camelot.xml);
  SpellbookMicroButton is a separate spellbook-only micro button (spellbookOnly, ProfessionMicroButton is its own).
- **Presence test for a client file**: `https://wago.tools/api/casc/<fileID>?download&version=1.60.1.70205` (product
  wow_cn_beta = Forever's build) returns the file when that build has it and 0 bytes when not (8244544: 1 MB for
  1.60.1.70205, empty for retail 12.1.0.69933). The wago file *list* ignores its version filter - never use it as proof.
  All vanilla spellbook art is in 1.60.1.70205: UI-SpellbookPanel-TopLeft/TopRight/BotLeft/BotRight 136839/136840/
  136836/136837, Spellbook-Icon 136830, SpellBook-SkillLineTab 136831, UI-Spellbook-SpellBackground 136832,
  UI-SpellBook-Tab-Unselected/Tab1-Selected/Tab-Highlight 136833/136834/136838, UI-SpellbookIcon-Prev/NextPage-*
  130864-130869, UI-Quickslot2 130841, UI-Panel-MinimizeButton-* 130830-130832, UI-CheckBox-* 130751-130755. Set them
  by file ID (old files may lack their path name in a retail-family root); `Texture:SetTexture` returns a success
  boolean (SimpleTextureBase docs) to detect a miss.
- C_SpellBook on this client has the classic rank tools: `IsSpellBookItemLowRank` (a lower rank of a known spell - what
  Blizzard's "Show all spell ranks", cvar ShowAllSpellRanks default "0", hides), subName "Rank N" (may be "" until
  SPELL_TEXT_UPDATE), `GetSpellBookItemLevelLearned`, `GetSpellBookItemAutoCast`, `IsSpellBookItemUsable` (isUsable,
  insufficientPower), `PickupSpellBookItem`, `GetSpellBookItemLink`; GameTooltip:SetSpellBookItem via TooltipDataHandler.
  Warriors and rogues get no ranks box in Camelot's own book either.
- Casting from addon code: CastSpellBookItem is protected; SecureActionButtonTemplate `type spell` (CastSpellByID, so
  that exact rank) works without snippets. `ATTRIBUTE_NOOP` = "" disables one modified click; "type1" alone is the
  unmodified click only, "*type1" any modifier, a bare attribute = "*name*" (SecureTemplates.lua header). The
  `useOnKeyDown` attribute overrides cvar ActionButtonUseKeyDown per button. The client has `/petautocasttoggle`
  (SLASH_PET_AUTOCASTTOGGLE1) for a secure pet autocast toggle.
- Widget docs flag Cooldown:SetCooldown, Frame:Show/Hide/SetFrameLevel... as IsProtectedFunction: restricted on
  protected frames in combat, not for addon frames in general (EllesmereUI calls SetCooldown freely).
  SetCooldownFromDurationObject is also flagged.
- SpookieUI's book (Modules/QoL/Spellbook.lua) keeps its secure buttons in their own frame on UIParent over the icons, so
  the book itself is an ordinary frame. (Until 2026-10-05 the secure frame hid at PLAYER_REGEN_DISABLED and casting
  waited for the end of combat; replaced by the unit-watch layer below.)
- **[2026-10-05 note, SRC]** ClassicUI Forever 0.20.3 (github.com/wowaddonmaker/classicuiforever, all rights reserved -
  techniques only) ships a classic book that opens, pages, switches tabs, casts and closes in combat: the casting layer is
  shown/hidden by `RegisterUnitWatch` on its `unit` attribute, written by `type="attribute"` secure clicks ("player" /
  "none"; `helpbutton` remap makes one button a toggle); pages are pre-armed per page and stacked under unit watch, tabs
  chosen with `useparent-unit` + `unitsuffix`. So "casting waits for the end of combat" is not a client limit. Plan and
  recommendation: docs/research/forever-addons-techniques.md sections 2 and 9.
- **[2026-10-05, SRC + harness, in-game test pending] The book now works in combat** (Spellbook.lua header has the
  detail). Only measured mechanics (5.2 item 3): the casting layer `SpookieUIClassicSpellbookCasting` is a
  SecureActionButton under `RegisterUnitWatch` on its own `unit`; P / Shift-P are `SetOverrideBindingClick` to it
  (left / right button), and `helpbutton="close"` + `attribute-value-close="none"` makes its one click a toggle
  (while unit is "player" the template remaps the click, SecureTemplates.lua GetConvertedButtonUnitAndActionType).
  Tabs: up to 6 containers with `useparent-unit` + `unitsuffix` "layer" ... "" under a holder whose unit is "p" ...
  "player" - one write shows one tab (SecureButton_GetUnit concatenates unit .. unitsuffix). Pages: 12 pre-armed
  buttons per page, pages stacked as unit-watch layers (page n = layers 1..n, each higher), next writes "player" on
  n+1, previous "none" on n; empty slots stay shown as do-nothing buttons so a lower page never shows through. The
  micro button gets an opener pad (UIParent, placed by measure, not anchored to Blizzard's button) and a closer pad
  (child of the layer, above the opener). The insecure book only follows what is shown. Not secure, so not in
  combat: Esc (the book comes back while the layer is up), our slash/Open button (opens read-only), "Show all spell
  ranks", arming new spells or a pet summoned mid-fight (armed at PLAYER_REGEN_ENABLED). Unverified in the game:
  `useparent-unit` + `unitsuffix` under unit watch, the `helpbutton` remap, a binding CLICK on a hidden button.
  `/spookie spellbook probe` prints the layer state and the last fight's counts (secure clicks, layer shown/hidden,
  book redraws from the layer).
- **[2026-10-05, screenshots + API docs] Icon tint**: `C_SpellBook.IsSpellBookItemUsable` answers false for pet
  commands/stances (PetAction items) and for tracking spells, which the book then drew dark. Blizzard's own retail
  book never tints for usability (Blizzard_SpellBookItem.lua only desaturates unlearned items). Rule: grey only a
  learned, active Spell item whose answer is "not usable", "not for lack of power", and that costs power
  (`C_SpellBook.GetSpellBookItemPowerCost`, per bank); blue for insufficientPower; anything unknown or secret is
  drawn as it is. **Tab icons**: one skill line's `iconID` drew as a black square (a file this client lacks);
  the tab now sets it on its own texture and falls back to the line's first spell icon when `SetTexture` returns
  false (probe line "side tabs" says which source each tab used).
- **[2026-10-05, SRC + harness, in-game test pending] Cooldowns, active state, pet clicks, keys** (after the user's
  report: no cooldowns or GCD, pet spells did nothing on click). `Cooldown:SetCooldown` takes secret times only from
  untainted code (`SecretArguments = "AllowedWhenUntainted"`), and `GetSpellBookItemCooldown` times are
  `SecretWhenCooldownsRestricted`, so Blizzard's own `SetCooldown(info.startTime, ...)` cannot be copied by an addon.
  The addon way: `C_SpellBook.GetSpellBookItemCooldownDuration(slot, bank, false)` (GCD included; `C_Spell.
  GetSpellCooldownDuration` likewise) into `Cooldown:SetCooldownFromDurationObject(dur, true)`, gated on the info's
  `isActive` / `isEnabled` (NeverSecret). Both getters are in the live dump. Checked glow: `C_Spell.IsCurrentSpell`
  (cast or queued); `C_Spell.IsAutoRepeatSpell` is static ("is an auto-repeat spell"), so "repeating now" comes from
  START/STOP_AUTOREPEAT_SPELL; pet actions from `GetPetActionInfo` isActive. Pet book left click: Blizzard calls the
  protected `C_SpellBook.CastSpellBookItem` for Spell **and PetAction** items; pet spells may come as PetAction items
  (spellID set, commands without one), which the 0.53 book armed as nothing. Now a secure macro: `/cast <name>` for a
  pet spell, `/petattack` `/petfollow` `/petstay` `/petmoveto` `/petaggressive` `/petdefensive` `/petpassive`
  `/petassist` `/petdismiss` for commands and stances (all SLASH_PET_* in the live dump). Keys: on Forever
  TOGGLEPETBOOK is **Shift-I** (probe: "SHIFT-I -> click RightButton"); Shift-P is Appearances and is never taken over.

## Auction House: Sell presses that did nothing (2026-10-05, 0.53.x in game) [SRC + sim]
- Create did nothing with a Keep row in the list: StartQueue waited for every row's price check, and a kept row is
  never checked (0.50 item states) - the button counted it as done and looked enabled. Kept rows no longer hold it.
- A Lua error inside a press was swallowed by ns.Guard (printed once per session), so every later press of the same
  queue failed the same way silently and the row sat at Next. Press now catches its own error, marks the row
  "Not posted", prints it, and keeps it for `/spookie ahprobe post`.
- PostItem / PostCommodity / ConfirmPost* are HasRestrictions: they are called straight from the button's OnClick or
  the post key's CLICK binding, never from a timer or an event (the simulator fails any Post call outside a press).
- A queue that has posted nothing and has nothing in flight gives way to another category; one half way stays.
- While posting, the total is what the queue brings (posted plus still to post), never 0c before the first post. The
  button says what it waits for: "Waiting for the post..." (sent, no word yet: times out after 15 s, the bags decide)
  or "Server busy..." (throttle closed; polled).
- `/spookie ahprobe post`: the row, posted count, pending, throttle, the button, the last press and its Post call's
  return value, the last 5 events, and an error if one stopped the queue. Kept rows sort to the bottom of the list.

## Auction House: random-suffix versions read Sold (2026-10-05) [LIVE ahprobe + SRC + sim, key format pending]
- Known [LIVE, `/spookie ahprobe` Deals rows]: SendSearchQuery(MakeItemKey(itemID)) for Hunter's Muzzle Loader (3040,
  no suffix) answered under key 19:0 with 82 rows. For Gleaming Claymore of the Owl (15248, bonus 12720) and of the
  Falcon (bonus 12724), both listed, the same search answered under 20:0 with **0 rows**: a random-suffix version's
  auctions are not under the key the bare search answers with. Deals read that as Sold.
- Known [SRC]: `GetReplicateItemInfo` returns no itemKey (only the link via `GetReplicateItemLink`), so the scan cannot
  tell the key. The keys come from a browse: `SendBrowseQuery { searchString, sorts, filters, itemClassFilters }`
  -> `AUCTION_HOUSE_BROWSE_RESULTS_UPDATED` (or `AUCTION_HOUSE_BROWSE_FAILURE`) -> `GetBrowseResults()`, each
  `BrowseResultInfo` with `itemKey` and `totalQuantity`; `HasFullBrowseResults`. All four are in the live dump.
- SpookieUI (Live.lua): an item search that ends with no rows is not "none listed". The request browses by the item's
  base name, then searches each key the browse gave for that item ID (one message at a time, the queue's throttle
  rules; at most 12 keys), and answers with all their rows. Callers pick the version by the rows' links (Deals
  SameVersion, Sell LiveLowest). Deals settles every version of the item from one answer (one browse per item).
  "Sold" needs a browse that answered in full with no key for the item; no browse answer, a browse failure, a key that
  never answered, or keys left out read Retry. Same path for the Sell popup and the Prices tab (a bag key that misses
  the version is followed by the browse).
- Side effect: the browse's results replace what Blizzard's Browse list shows (it reads the same event).
- Pending `/spookie ahprobe 15248` with the AH open: does the browse by "Gleaming Claymore" list the versions as
  separate keys, and what is in itemLevel / itemSuffix (the bonus ID 12720, a classic suffix ID, or 0)? Does a search
  with that key return the version's rows (with links)? If the browse lists one key 20:0 whose search is empty too, the
  key is not the problem (Retry shows, never Sold) and the next step is elsewhere. Also open: what GetItemKeyFromItem
  gives for a bag suffix item (the probe's bag key line, with a copy in the bags).

## Auction House: Deals buys - loading answers, the throttle and the first press (2026-10-09, 0.83.0 in game) [SRC + sim, live check pending]
- Report: every random-suffix Deals row (Battle Slayer of the Owl, item 3199, deal 22s; Blizzard's Browse showed 3 at
  22s/23s/23s) went to its spinner, then Retry (some Price up / Sold) after ~10 s; a plain row's first press did nothing
  and only the second bought; bought auctions stayed on the row (its count did not go down).
- Blizzard's buy path [SRC]: browse -> `SelectBrowseResult` -> `ItemBuyFrame:SetItemKey(browseResult.itemKey)` ->
  `SendSearchQuery(itemKey, sorts, false, minLevel, maxLevel)` (Blizzard_AuctionHouseFrame.lua:683-697, 737-756) and the
  list reads `GetItemSearchResultInfo(itemKey, i)` under the key it searched. An answer with **0 rows and
  `HasFullItemSearchResults(key)` false is "still loading"** (Blizzard_AuctionHouseItemList.lua RefreshScrollFrame:
  ResultsPending, the spinner); the rows come with **`ITEM_SEARCH_RESULTS_ADDED`**, which the buy frame reads
  (Blizzard_AuctionHouseItemBuyFrame.lua:57-75). Each `ItemSearchResultInfo` also carries its own `itemKey`. Blizzard's
  buy frames never check `IsThrottledMessageSystemReady` before PlaceBid / StartCommoditiesPurchase (only the sell frame
  does, Blizzard_AuctionHouseSellFrame.lua:487); the client has `AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED / _SENT /
  _DROPPED`, and Auctionator replays its last query on `_DROPPED`.
- What 0.83.0 did wrong [SRC, each reproduced in docs/harness/ahsim.lua]: Live.lua never registered
  ITEM_SEARCH_RESULTS_ADDED and took a 0-row answer as final - the browse's key searches each sat out ITEM_TIMEOUT (3 s)
  or ended empty, the request ended "not every key answered" = Retry (2-3 keys = the ~10 s). The 2026-10-05 probe line
  "bare search answered 20:0 with 0 rows" fits a loading answer too: whether suffix versions really have keys of their
  own is still [OPEN]. Deals.lua refused a press while the throttle was closed (the quick check's search was nearly always
  out) and blocked a commodity while its "prime" search ran: the press did nothing. A deal whose found auctions were all
  bought showed the scan's numbers again until a search "for the rest" came back.
- SpookieUI since this entry: ADDED is read like UPDATED; a 0-row answer that is not full waits (the request's timeout
  still ends it); a dropped search is sent again (at most 2); a browse answer holding an item whose info has not loaded
  is no longer thrown away. Deals sends a purchase even with the throttle closed (one the client drops, or that is
  neither queued nor answered within 1 s, goes back for the next press, "Server busy, press again"); a row pressed while
  its auctions are unknown searches and the next press buys that row; a full answer bought out reads Bought at once;
  the pointer on a Buy button holds the quick check's searches.
- To check in game: `/spookie ahprobe 3199` with the AH open - lines tagged `+added` and `full false` confirm the loading
  answers; `searches sent N, dropped ... M` says whether drops happen; Deals press lines say `dropped` if a throttled
  purchase is ever dropped (then the throttle gate must come back in some form).

## Extra pet bar: pet buttons beyond the 10 slots (2026-10-05) [SRC + harness, in-game test pending]
- PetActionBar (Mainline/PetActionBar.xml) is an Edit Mode action bar of 10 PetActionButtonN (30 x 30) in
  PetActionBarButtonContainerN; the button template is QuickKeybind + SecureFrameTemplate + SmallActionButtonTemplate.
  **Never inherit SmallActionButtonTemplate / ActionButtonTemplate after SecureActionButtonTemplate** [LIVE 0.57.0: clicks
  did nothing]: ActionButtonTemplate inherits FlyoutButtonTemplate, whose OnClick (Flyout_OnClick) replaces
  SecureActionButton_OnClick. SpookieUI builds the art on a plain SecureActionButtonTemplate CheckButton and copies the
  look, size and spacing from PetActionButton1/2 at layout time (the template's "bar art" slot was not what the pet bar showed).
- Edit Mode icon size = SetScale on each button container; padding = bar.buttonPadding (min 2). Anchoring our row to
  PetActionButton10 follows the bar when Edit Mode moves it; EventRegistry "EditMode.Exit" fires when Edit Mode closes.
- GetCursorInfo: "petaction", spellID, pet book slot (0 = the pet has not learned it); "spell", book slot, bank, spellID.
  PickupPetAction(slot) swaps the cursor with a pet bar slot, so a drag off the pet bar empties that slot. A drop on
  SpookieUI's row is a move (the user's choice); a refused drop is put back (hooksecurefunc on PickupPetAction).
- Visibility by RegisterStateDriver(frame, "visibility", "[pet] show; hide") (5.2: drivers work on 70205+).
  `/spookie petbar` prints the anchor, scale, each slot's macros and the last drop's cursor values.

## Widget methods: check the API docs, the harness accepts anything (2026-10-05)

The extra pet bar called `CheckButton:SetCheckedAtlas`, which does not exist (SimpleCheckboxAPIDocumentation.lua has
SetCheckedTexture only; the *Atlas setters are Button's Normal/Pushed/Highlight). The harness's chameleon stubs answer
every method, so it passed; in game the first button errored and the whole bar was never built. Before using a
widget method, grep Blizzard_APIDocumentationGenerated/Simple*APIDocumentation.lua for it.

## PLAYER_TARGET_CHANGED fires inside a secure /target (2026-10-05)

A target button's macro (/targetexact -> TargetUnit) fires PLAYER_TARGET_CHANGED synchronously, still inside the
secure call. SetRaidTarget from that handler gave ADDON_ACTION_FORBIDDEN 'UNKNOWN()' (BugGrabber stack: TargetUnit
-> Core Guard -> Rares.lua). Anything protected-ish done in reaction to a target change runs on the next frame
(C_Timer.After(0, ...)).
Update the same day: deferring did not help - SetRaidTarget from addon code is ADDON_ACTION_FORBIDDEN on Forever
whenever it is not inside a hardware click (a typed /spookie rareprobe mark works, an event handler never does). Marks
are now only set by the target button's own macro: /cleartarget, /targetexact <name>, /tm [@target,exists,nodead] !N.
- Pet bar Edit Mode settings (SRC, in-game test pending): the Mainline presets give PetActionBar AlwaysShowButtons but no
  VisibleSetting; an action bar's visibility rule lives in its `visibility` field ("InCombat", "OutOfCombat", "Hidden",
  nil = follow Show/Hide). EditModeActionBarMixin:UpdateVisibility shows a bar regardless while a spell is dragged
  (showAllButtons) and in Edit Mode. EventRegistry fires "EditMode.Enter" / "EditMode.Exit".
- Quick Keybind Mode for addon buttons (SRC, in-game test pending): give the button a commandName (a CLICK binding from
  Bindings.xml); on hover in the mode call QuickKeybindFrame:SetSelected(commandName, button) and
  QuickKeybindButtonTemplateMixin.QuickKeybindButtonSetTooltip(button); forward other mouse buttons to
  QuickKeybindFrame:OnKeyDown and the wheel to :OnMouseWheel (QuickKeybind.lua). EventRegistry fires
  "QuickKeybindFrame.QuickKeybindModeEnabled" in its OnShow and "...ModeDisabled" in its OnHide (QuickKeybind.lua:150/
  162; corrected 2026-11-07 - this line once said there was no "enabled" event); PetBar.lua also watches it through a
  child frame of QuickKeybindFrame, which shows and hides with it.
  Inheriting QuickKeybindButtonTemplate is not an option on a SecureActionButton (its OnClick replaces the secure one).

## Hiding Blizzard's target/focus aura row (2026-10-05) [SRC + harness, in-game test pending: /spookie auraprobe]

Bug: every aura on the target twice (ours and Blizzard's row). Camelot's TargetFrame.lua has no aura code; the
Mainline one is used. `TargetFrameMixin:ConfigureAuraContainer` (Mainline/TargetFrame.lua:497) calls
`SetMaxBuffs(self.maxBuffs or 32)` / `SetMaxDebuffs(self.maxDebuffs or 16)` on the container
(`<frame>.TargetFrameContent.TargetFrameContentContextual.Auras`) on every PLAYER_TARGET_CHANGED / PLAYER_FOCUS_CHANGED
(UpdateAuras), UNIT_TARGET, UNIT_FACTION, ToT show/hide and EditMode.Enter/Exit - a one-time SetMaxBuffs(0) lasts
until the next target. Facts from the source:
- The container is not a forbidden object (`useForbiddenObjectTable` + Inbound mixin `targetPartition="public"`:
  public methods are secure wrappers). Its buttons are forbidden when `GetBuildOption("RestrictedAuraAPI")`.
- `SetEnabled(false)` (AuraContainerSharedMixin, Blizzard_AuraContainer.lua:28) is public: a disabled container parses
  nothing and releases its buttons; TargetFrame never calls it. This is the main switch (Modules/UnitFrames/Auras.lua),
  plus max 0 re-applied by `hooksecurefunc(frame, "ConfigureAuraContainer")`, plus alpha 0.
- No CVar hides target auras (`noBuffDebuffFilterOnTarget` only drops the debuff filter; GameRule
  TargetFrameBuffsDisabled is server-side).
- With Blizzard's row empty its cast bar (TargetSpellBarMixin:AdjustPosition) moves to 5 under the frame. Anchoring it
  to our own AuraContainer is not possible: that container has UntrustedLayoutScriptExecution, and only frames with
  that aspect may anchor to it; `AddForbiddenAspects` is restricted for tainted callers. Anchor to the frame instead.
- Target of target debuffs: plain frames TargetFrameToTDebuff1-4, shown by AuraUtil.RefreshAuras every update; alpha
  0 + EnableMouse(false) holds.

## Frame levels: a child is never below its parent; never set fixed small levels (2026-10-06) [LIVE, incident]
/fstack in game on 0.70.1: the Looking For Group window sat at level 41; our right inset (a direct child) asked for
level 10 and got 41, while the column, cards and tree rows inside it kept their fixed 12-16 - the inset's painting
covered them all and the panel looked empty, with no error. Rule: count every SetFrameLevel from the owner's current
level (`owner:GetFrameLevel() + n`), and give a popup over a top-level window (SetToplevel) its own higher strata
instead of a level offset set once (the Library Books goal list sat under the book grid after the board was raised).
The harness now models the floor rule (docs/harness/wow.lua SetFrameLevel) and checks the LFG content sits above its
inset; it still does not model a top-level raise.
Correction (0.70.3 /fstack, same day): the inset's 41 was not the floor rule - `InsetFrameTemplate` is
`useParentLevel="true"` (Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml), so the frame keeps its parent's level
whatever `SetFrameLevel` asks. With every level counted from the panel (41), the insets stayed at 41 under the backdrop
at 42: plain rock, no painting, no edges. Call `frame:SetUsingParentLevel(false)` before setting a level on a frame from
such a template (SpookieUI: `ns.LFGArt.UseOwnLevel` / `InsetEdges`), and keep a full-size backdrop in a lower strata than
the content so strata, not levels, keep it underneath. The harness models useParentLevel for InsetFrameTemplate.

## Quest sharing: QuestLogPushQuest is not protected (measured 2026-10-19, build 1.60.1.70450) [LIVE]
SpookieProbe BetaCheck (probe 0.14.0, report 20261019-071759) called `pcall(QuestLogPushQuest, 0)` from addon code at
login, solo, with ADDON_ACTION_FORBIDDEN / ADDON_ACTION_BLOCKED watched for a second: neither fired, the call returned
("share = free"; one call, made once per build and cached). A protected function is refused on the call itself
whatever its argument, so index 0 rules out protection - but it is not a check made after the quest is resolved: whether a
push from a timer (no hardware event) reaches the party is unconfirmed until the real-share facts arrive (Share.Facts:
clickPushes / clickHeard / timerPushes / timerHeard, in /spookie probe runs and SpookieUI_ProbeFacts.share).
Until then (2026-10-07, from classicuiforever, which routes sharing through secure clicks on the map's Share button)
it was treated as protected and SpookieUI kept a mode machine, `/spookie shareprobe test` and a disabled Share all;
0.94.2 removed them (docs/audit/2026-10-18-workarounds.md entry 2). Share all is a plain queue: the first push inside
the click, the rest from timers, each quest waiting for every member's answer (a member sees one share dialog at a
time; a second push answers "busy") - Modules/Guide/DungeonShare.lua.

## Never call a Blizzard frame's script handlers (2026-10-07) [LIVE, incident]
BugSack on 0.77.0, 8x: `Blizzard_TextStatusBar/TextStatusBar.lua:110: attempt to compare a secret number value
(execution tainted by 'SpookieUI')`, stack OnStatusBarEnter -> ShowStatusBarText -> UpdateTextString ->
UpdateTextStringWithValues, self = the player frame's health bar, lockShow = 1. Every hover over the bar errored.
Cause: the in-game self-test (Tests/Wave4B.lua, gear.specpane) opened the Character frame with
`ToggleCharacter("PaperDollFrame")` and closed it with `HideUIPanel(CharacterFrame)`. CharacterFrameMixin:OnShow / OnHide
(Blizzard_UIPanels_Game/Camelot/CharacterFrame.lua:730-788) then ran under our taint and called
`playerFrameHealthBar:ShowStatusBarText()` / `HideStatusBarText()`, which write `self.lockShow = self.lockShow +/- 1`
(and set `showNumeric`). The field kept our taint after the frame closed; every later OnStatusBarEnter read lockShow
before line 110 and ran tainted into `valueMax > 0` on the secret health. Only a /reload clears it.
Rules:
- Never run a Blizzard frame's script handler from addon code (`frame:GetScript("OnEnter")(frame)`, `:Click()` on
  Blizzard buttons, `ExecuteFrameScript`): it runs tainted and every field it writes stays tainted for good. Our own
  frames only, marked `-- own frame` on the line (docs/harness/taint.lua fails an unmarked one).
  UI/TooltipModel.lua re-runs a tooltip owner's OnEnter when a late model loads only for owners registered with
  `ns.TooltipModel.Own(frame)` (our Hunter pets rows, our map pins); any other owner just has the model next hover.
- Never open or close a Blizzard panel whose OnShow/OnHide touches other Blizzard frames from addon code - above all the
  Character frame (ToggleCharacter, ShowUIPanel/HideUIPanel(CharacterFrame)). Self-tests ask the player to open it and
  skip otherwise, and leave the world map open (Wave5B no longer closes it).
- Never call TextStatusBar or UnitFrame update methods (ShowStatusBarText, UpdateTextString, SetBarText,
  UnitFrameHealthBar_Update, ...) and never write fields on Blizzard unit-frame bars (lockShow, showNumeric, forceShow,
  cvar, TextString, ...): per-bar state lives in weak tables keyed by the bar (Modules/UnitFrames/UnitFrames.lua).
Still open, same class: TrainingTab.Open (the level-up toast's click) opens PlayerSpellsFrame with
`PlayerSpellsUtil.OpenToSpellBookTab`, and the self-tests close it (Wave3) and the Looking For Group frame (Guide, Wave4A,
Wave5A) with HideUIPanel; Launchers closes GameMenuFrame and /kb closes SettingsPanel with HideUIPanel. None of these writes into the unit frames; watch BugSack for them.

## Protected frames anchor only to frames (2026-10-07) [LIVE, incident]
0.77.0 in game: `Action[SetPoint] failed because[Cannot anchor protected frames to regions]: attempted from:
SpookieUIConsumablesFlyout:SetPoint` (Consumables.lua:334) and `SpookieUIGatherButton:SetPoint` (Reminders.lua:339).
Both anchored to an alert-stack row's `edge`, a texture. The game refuses any anchor (SetPoint, SetAllPoints) from a
protected frame - a secure template, or a plain frame that holds one (the flyout) - to a Texture, FontString or Line,
in and out of combat. Anchor them to a frame: the stack rows have `row.slot`, a mouse-less frame over the icon's square
(UI/AlertStack.lua). docs/harness/wow.lua models the rule: SetPoint/SetAllPoints of a protected frame to a region is an
error and does nothing.

## Ask for data once: a cached load answers inside the call (2026-10-07) [SRC + incident]
0.77.1 in game: a level 30 hunter at a weapon master with everything learned lost a lot of FPS while the trainer stood
open. Cause: Modules/Training/Ranks.lua asked `C_Spell.RequestLoadSpellData` for every spell whose subtext was empty
("not loaded yet") and forgot the request when SPELL_DATA_LOAD_RESULT came. A spell without ranks (Auto Shot, Attack,
War Stomp, weapon skills) keeps an empty subtext after loading, and a request for data that is already there answers
at once, inside the call (Blizzard_ObjectAPI/Mainline/AsyncCallbackSystem.lua: "If the data is currently available
then the callback will be executed"). Each answer redrew the learn panel next frame, the redraw read the action bars
and the spellbook again, saw the empty subtexts and asked again: every frame, 57 requests, 156 slot reads, 6 book
reads and 33 KB of garbage (docs/harness/trainerfps.lua; any class trainer, and the spellbook's Training tab, too).
Rules:
- Ask for a spell, item or quest's data once per session: keep a "loaded" set and never ask again after the answer,
  whatever the data turned out to be. Empty text after the load is the answer, not "not loaded".
- A load event's handler that redraws must not reach code that asks again for the same id: that is a loop through the
  next frame, invisible to a re-entrance guard.
- TRAINER_UPDATE: a trainer call (SelectTrainerService, SetTrainerServiceTypeFilter, Expand/CollapseTrainerSkillLine,
  BuyTrainerService) changes the list and fires it again; a handler that may make one is guarded against re-entrance
  (LearnPanel.lua Panel.TrainerUpdated). docs/harness/trainerfps.lua models both and checks an idle trainer does
  nothing per frame.

## WorldMapFrame:SetMapID from a pin click: a guarded experiment (2026-10-07, 0.77.3) [OPEN, not proven safe]
The user asked for zone exit and dock pins (Modules/Guide/MapExtras.lua) to open the next zone's map on a left-click.
"Two map taint vectors" above found no click path that is known safe, so this runs as an experiment with a watchdog:
SetMapID only from the player's own left-click, only out of combat (in combat the click does nothing, the tooltip says
"after combat"); ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN naming SpookieUI within 5 s of one of our switches, or
naming a map or pin function at any time (SetPropagateMouseClicks, SetPassThroughButtons, SetMapID, ...), turns the
switching off for good on the account (navigation.mapNavBlocked, a record) with one chat line; /spookie mapnav reset
tries again. Right-click keeps setting the arrow. Rares.lua and every other caller still never call SetMapID. Watch
BugSack and /console taintLog 2 after map clicks; if the watchdog ever trips, record the call here.

## No cave maps on Forever (2026-10-07)
Forever's UiMap table holds the 60 zone, continent and battleground maps only (forever-sim cache
UiMap_1.60.1.70205.csv): no cave or micro-dungeon maps (MoP Classic's uiMap 11 "Wailing Caverns", the outer cave, is
absent), so C_Map.GetBestMapForUnit in a cave answers the zone. A spot the guides give "on the cave map" is converted to
world coordinates with the MoP Classic map's bounds (data-sources/build-books.js CAVE_MAPS) and pointed at as a world
point. Unverified in game whether the client answers a cave map anyway.

## Anchoring a protected frame restricts what it hangs on (2026-10-07, in game)
Since 0.77.1 the secure gather / consumables / group-buff buttons were anchored to alert-stack rows. In combat the game
then treated the rows and the whole stack as restricted: move mode's boxes and sample rows could not be cleared, and the
options window would not open. Secure buttons are now placed by screen position and never anchored to a frame we need
to move, show or hide in combat. Rule: a protected frame anchors only to frames that never change in combat (or to
UIParent by position); re-place it out of combat.

## WorldMapFrame:SetMapID from addon code: confirmed taint (2026-10-07, in game)
The 0.77.3 guarded experiment (left-click on a zone exit pin -> WorldMapFrame:SetMapID, out of combat) tainted the map:
opening the map later with M raised ADDON_ACTION_BLOCKED Button:SetPassThroughButtons() from
QuestDataProvider.AddQuest -> MapCanvas AcquirePin -> CheckMouseButtonPassthrough. Removed in 0.77.5. Never switch the
world map's map from addon code; a pin click sets the arrow instead. 0.80.0: the dead code (OpenMap, the watchdog,
/spookie mapnav) is deleted; Core.lua drops the old navigation.mapNavBlocked record once (migration mapNavGone080).

## Action slots: written from addon code only with a reload right after (2026-10-07, 0.77.6 in game) [LIVE error + SRC]
BugSack, level 30 hunter, in combat: ADDON_ACTION_BLOCKED 'MultiBarBottomRightButton1:SetShown()' from Blizzard's own
ActionBarButtonEventsFrame OnEvent -> ActionBarActionButtonMixin:OnEvent (ACTIONBAR_SLOT_CHANGED) ->
OnActionBarSlotChanged -> UpdateAction(true) -> self.bar:UpdateShownButtons() -> SetShown. No SpookieUI frame on the
stack: Blizzard's handler read a value SpookieUI's taint was on.
Cause (SRC, Blizzard_ActionBar/Shared): PlaceAction / PickupAction fire ACTIONBAR_SLOT_CHANGED inside the call (Blizzard's
own C_ActionBar.ForceUpdateAction takes suppressEvents for exactly that), so when Training's Update bars placed a spell
(Modules/Training/Bars.lua, out of combat) every action button's OnEvent ran with SpookieUI's taint, and the button
whose slot changed wrote `self.action` (UpdateAction), `self.eventsRegistered` and its ActionBarActionEventsFrame.frames
entry tainted. Nothing in Blizzard's code writes them back clean: every later path reads `self.action` first
(`arg1 == tonumber(self.action)`, `action ~= self.action`). In combat the next slot event reads the tainted field and
UpdateShownButtons' SetShown on the protected button is blocked. MultiBarBottomRightButton1 = slot 49, bar 3's first
slot - a free slot for a new spell once bars 1-2 are full.
Same class, milder: a cursor pickup from addon code (C_Spell.PickupSpell, PickupSpellBookItem, PickupMacro,
C_Item.PickupItem, PickupPetAction, PickupContainerItem) fires ACTIONBAR_SHOWGRID inside the call; ActionBarMixin:SetShowGrid
writes every bar's `showAllButtons` tainted (Blizzard guards only the button attribute with issecure()). A later drag in
combat reads it, and the bar's SetFrameStrata / UpdateShownButtons can be blocked. Blizzard's CVarCallbackRegistry guards
its cache with issecure() for the same reason: events fired by an API call run in the caller's taint.
Rules:
- Never write action slots from addon code (PlaceAction, PickupAction, C_ActionBar.PutActionInSlot / ForceUpdateAction)
  unless the interface reloads right after, from the same click (ReloadUI wants a hardware event). Training's
  Bars.ApplyAndReload is the one place; After learning turns Learn next into Update bars instead of writing by itself.
- A cursor pickup from addon code carries a `taint: cursor` note saying why it is acceptable (the player's own drag).
- /spookie taintprobe prints which bar / button fields and event-list entries are tainted and by whom (issecurevariable).
- Harness: docs/harness/taint.lua fails a slot write without "reload follows", a pickup without "taint: cursor", and any
  Bars.Apply call outside Bars.ApplyAndReload.
In-game check pending: /spookie taintprobe out of combat after a session of play should list 0 tainted fields; if
the blocked SetShown comes back, the probe names the field and the addon that tainted it.

## Events fired inside a secure call share its execution (2026-11-06, 0.99.45 taint log in game) [LIVE]
taint.log, level 25 hunter in combat, a macro on an action bar with /petfollow, /petattack or /petassist:
`Execution tainted by SpookieUI while reading field autoCastEnabled` in PetBar.lua Render (our extra pet row's
autocast overlay, a field we wrote while tainted), reached from our OnEvent for PET_BAR_UPDATE, which ran inside
`PetFollow()` / `PetAttack()` / `PetAssistMode()` <- the slash command <- MacroExecutionManager <- UseAction <-
SecureActionButton_OnClick. Right after: `An action was blocked in combat because of taint from SpookieUI -
PetActionButton1..10 / PetActionBarButtonContainer1..10:SetShown()` from PetActionBar.lua:77 UpdateShownButtons, the
same PetFollow() stack. So an event an API call sends before it returns is dispatched inside that call, and all its
handlers share one execution: one handler that taints it leaves every later handler of that event tainted, Blizzard's
included. (Handlers are not cleaned between each other there.) Reading a table field or global written while tainted
is what taints; the log names no upvalue or local reads.
Rules:
- Pet bar events (PET_BAR_UPDATE, UNIT_PET, PET_UI_UPDATE, PET_BAR_UPDATE_USABLE, PLAYER_CONTROL_LOST/GAINED) are
  handled on the next frame: `ns.PetEventsLater(Guard(handler))` (Core.lua) as the OnEvent script, or a handler that
  only writes an upvalue table and asks for a timer (PetBar.lua). Nothing of ours is read in the dispatch itself.
- The same holds for any event whose Blizzard handler does protected work and that an API can send synchronously
  (ACTIONBAR_SLOT_CHANGED from PickupAction, the grid events from pickups): defer, never read our fields in the dispatch.

## Threat on Forever: nothing comes back solo (2026-10-07, /spookie threatprobe in game) [LIVE]
The user's probe solo, level 30 hunter with his pet, target a Gray Bear, in combat, no group, no instance:
`C_Secrets.ShouldUnitThreatValuesBeSecret("player", "target")` = false; `UnitDetailedThreatSituation("player", "target")`
= nil (all five returns), the same for "pet"; `UnitThreatSituation("player", "target")` = nil;
`UnitThreatPercentageOfLead("player", "target")` = 0. So solo the threat API is not secret but absent (the idle dump of
2026-09-22 already had `UnitThreatSituation(target)` nil on a mob in combat). Presumably it fills in only in a group;
`UnitThreatSituation("player")` with no mob was plain (3) in the idle dump.
Rules:
- Anything built on per-mob threat (the Threat meter, the threat orb, Threat changes in "Your target" mode) shows only
  where real values come back: solo it never shows - no error, no empty frame, no stand-in values. Check `type(x) ==
  "nil"` first, then `issecretvalue`, then compare.
- Threat changes (Modules/Combat/ThreatText.lua) reads nil on a present mob as state 0, so in "Your target" mode it never
  changes and never fires solo; its tip says so. "Any mob" reads UnitThreatSituation("player"), which may still answer
  solo (unconfirmed in combat).
- /spookie threatprobe says "threat values are only given in a group on Forever" when nothing came back out of a group;
  its orb block (`/spookie threatprobe orb` alone) reads, per unit, scaledPercentage and isTanking (readable / secret /
  nil), the gate trick (a 49.5..50.5 StatusBar with a clip frame on its fill: width with plain 60 and 40, and fed your
  threat), SetAlphaFromBoolean's alpha scale, the StatusBar interpolation's real settle (GetInterpolatedValue at
  100/200/330/500 ms), AnimationGroup:Play(false, offset) and a TextureCoordTranslation loop on a masked REPEAT texture.
Open (needs a group fight where a tank or the pet holds the mob): which path (readable or secret) the group gives, and
the orb's engine pieces above.

## Blizzard windows: opened by the player, never from addon code (2026-10-07, 0.80.0 whole-addon taint audit) [SRC + audit]
Opening or closing one of Blizzard's windows from addon code runs its OnShow / OnHide (and everything they call) under
SpookieUI's taint, and the fields they write stay tainted until a reload. The talents (PlayerSpellsUtil openers) taint
the action bars (confirmed by another addon's author); QuickKeybindFrame:Show() runs ShowAllActionButtonGrids and the
ExtraAbilityContainer layout tainted; HideUIPanel(SettingsPanel / GameMenuFrame) runs their OnHide tainted;
LFGVanilla_ShowFrame / GroupFinderVanillaStyle_LoadUI run ShowUIPanel(LFGParentFrame) tainted. Rules:
- No ShowUIPanel / HideUIPanel, *_ShowFrame / *_ToggleFrame, OpenTo* (Settings.OpenToCategory, PlayerSpellsUtil
  OpenToSpellBookTab / OpenToClassTalentsTab), ToggleSpellBook / TogglePlayerSpellsFrame / ToggleTalentFrame /
  ToggleGroupFinderFrame / ToggleGameMenu, GroupFinderVanillaStyle_LoadUI, and no :Show() / :SetShown() on a Blizzard
  frame from addon code.
- The player's click opens it: a secure layer of ours (SecureActionButtonTemplate, `type1 = "click"`,
  `clickbutton1 = <Blizzard's button>`) laid over our own button while the pointer is on it, out of combat, parented
  to UIParent and placed by coordinates (UI/Widgets.lua ClickLayer / MicroLayer). SECURE_ACTIONS.click
  (Blizzard_FrameXML/SecureTemplates.lua:557) calls `delegate:Click(button)` in secure code, so the micro button's own
  OnClick runs untainted: TalentMicroButton (talentsOnly -> TogglePlayerSpellsFrame ClassTalents), SpellbookMicroButton
  (spellbookOnly), LFDMicroButton (ToggleGroupFinderFrame -> LFGVanilla_ToggleFrame on Forever's vanilla finder,
  Blizzard_Game/Shared/Game.lua:74), GameMenuFrame.closeButton (MainMenuFrameMixin:CloseMenu). Our follow-up runs from
  PostClick on the release. Those buttons toggle: lay the layer only while the window is closed.
- Without a layer (in combat, no button) the click says which key: GetBindingKey("TOGGLETALENTS" / "TOGGLESPELLBOOK" /
  "TOGGLEGROUPFINDER") (Widgets.OpenHint), and a request is kept and done when the player opens the window (the
  Looking For Group window: LFGVanilla_ShowFrame's post-hook; the spellbook: its OnShow hook).
- Quick Keybind Mode has no binding or slash command, and cannot be opened cleanly from addon code: QuickKeybindFrame:Show()
  taints (above), and a secure macro button with "/run ..." is no way round it (RunScript code runs insecure; on top of
  that a game rule can switch user scripts off). Since 0.99.60 /kb opens SpookieUI's own keybind mode instead
  (UI/KeybindMode.lua: hover a button, press a key; SetBinding/SaveBindings out of combat, our marks on UIParent by
  coordinates, nothing written on Blizzard's buttons; the user chose it 2026-11-07).
- Self-tests do not open Blizzard windows either: they skip with "open X first". A run that touched the client's frames
  ends with the options window's Reload asking for a reload (Panel.AskReload) - never an automatic one.
- Harness: docs/harness/taint.lua fails each of these (and SetMapID, the spell-alert manager's calls) without a
  `taint: allowed` note, and checks itself on a fixture of the audit's lines.
- Exception, measured (2026-10-19, SpookieProbe /probe lfgopen, level 4, build 70450): below the group finder's level
  (C_LFGInfo.CanPlayerUsePremadeGroup false, "available at level 10") the micro button is disabled and the
  TOGGLEGROUPFINDER key refuses too (LFGVanilla_ToggleFrame hides the window). ShowUIPanel(LFGParentFrame) and a plain
  LFGParentFrame:Show() from addon code then opened it with no new tainted global, no tainted field on Blizzard's
  frames (the window, its children three deep, FramePositionDelegate, UIPanelWindows) and no ADDON_ACTION_BLOCKED for
  the rest of the session. SpookieUI opens it itself only while it is locked (DungeonsFinder.lua Low); from the
  game's level on the rule above holds. Not measured: the same call at a level where the window is usable.
In-game check pending: the talents row, the level-up toast and a drop alert toast open their windows from a click, out
of combat, with BugSack and /console taintLog 2 clean.

## Never write into Blizzard's shared tables or frames to change their behaviour (2026-10-07, 0.80.0 audit) [SRC]
- No SetScript / RegisterForDrag / RegisterForClicks on a Blizzard frame (QueueStatusButton's eye drag until 0.79):
  HookScript post-hooks only, and our behaviour on frames of ours. The eye's ring drag is a Shift-held grip of ours
  laid over the eye (Modules/QoL/QoL.lua), its OnUpdate on our own watcher frame.
- No ActionButtonSpellAlertManager:ShowAlert / HideAlert from addon code: HideAlert writes the manager's shared
  activeAlerts table (Blizzard_ActionBar/Shared/ActionButtonSpellAlerts.lua), which every action button's alert reads.
  To mute an alert, set the alpha of the alert frame (button.SpellActivationAlert, read only) after a ShowAlert post-hook.
- No SetText into a StaticPopup's edit box or on the popup (dialog:GetEditBox():SetText, dialog:SetText): SetText fires
  the box's OnTextChanged and the dialog's own check under our taint. Show a note of ours beside the popup instead.
- Exception, measured (2026-10-23, SpookieProbe /probe deletefill 0.15.1, build 70532): DELETE_GOOD_ITEM's word typed
  into its box one frame after the dialog showed, out of combat, stayed; the game turned Yes on a frame later; no new
  tainted global, no tainted field on the dialog, its children (2 deep) or StaticPopupDialogs.DELETE_GOOD_ITEM, no
  ADDON_ACTION_BLOCKED. The text check only enables Yes (StaticPopup_StandardConfirmationTextHandler, a widget call),
  and the delete runs from the player's own click. Typed inside the StaticPopup_Show hook (0.15.0) the word did not
  stay. SpookieUI's Type DELETE for me (Interface.lua FillDelete) does exactly the measured thing; in combat (not
  measured) the note instead. Never press Yes for the player.
- Tooltip anchors: in a GameTooltip_SetDefaultAnchor post-hook change only the anchor type
  (`tooltip:SetAnchorType("ANCHOR_CURSOR_RIGHT", x, y)`, as Blizzard's EncounterJournal and EquipmentFlyout do); never
  SetOwner again over Blizzard's own SetOwner.

## A secret unit has no stand-in (2026-10-07, 0.80.0 audit) [SRC]
- `tooltip:GetUnit()` returning a secret unit token: return nothing. "mouseover" is not the same unit (the tooltip may
  be a nameplate's or a unit frame's), so falling back to it shows another unit's details.
- `UnitIsUnit(unit, "target")` is secret on restricted maps: never `not x` / `if x` on it. Show the texture and set
  its alpha from the boolean (`SetAlphaFromBoolean(isTarget, 1, 0)`), as the nameplate glow and the target arrows do;
  where a plain answer is needed (Mail's group list), treat a secret one as "no" and say why.

## Dialogs, the panel manager and Blizzard's mixin methods stay Blizzard's (2026-10-08, 0.80.0 audit round A) [SRC]
- Never close or answer a Blizzard StaticPopup from addon code: StaticPopup_Hide runs the dialog's OnHide (the AH post
  warning's writes AuctionHouseFrame's dialog overlay) and StaticPopup's shared bookkeeping (visible list, exclusive
  queue) under our taint; StaticPopup_OnClick and a :Click() on its button run OnAccept tainted. A dialog the file
  registers itself (StaticPopupDialogs[X] = ...) is ours to hide - but see the next point: it should not be shown at all.
- **SpookieUI shows no StaticPopup of its own** [SRC + LIVE reports, 2026-11-14, 0.99.107]. A StaticPopup shown by addon
  code (StaticPopup_Show of a dialog we registered) leaves a tainted entry in Blizzard's list of shown dialogs:
  `Blizzard_StaticPopup/StaticPopup.lua`, the comment in `StaticPopup_CollapseTable` ("an addon-initiated dialog was just
  removed and a tainted nil value has been left behind in the table in its place"; Blizzard reallocates the table only
  when it is empty). Blizzard's own code that walks the list afterwards runs tainted. Seen as ADDON_ACTION_FORBIDDEN on
  `C_Discord` calls from `Blizzard_GuildControlUI.lua`, blamed on SpookieUI, on 2026-10-10 and 2026-11-12, both right
  after leaving a dungeon (Combat > Helpers showed its "Log combat in <dungeon>?" popup on entering one and called
  StaticPopup_Hide for it on leaving). Rule: a question
  of ours is a frame of our own (`CreateFrame("Frame", name, UIParent)`), never registered in `StaticPopupDialogs` and
  never shown with `StaticPopup_Show`. Where it should look like Blizzard's popup, it is built from the popup's own art
  and numbers (Modules/Combat/Helpers.lua "The question": the atlases `UI-DialogBox-Background-Dark` and
  `UI-DiamondDialogBox-Border`, TOP of UIParent y -135, 320 wide, the popup's font objects `UserScaledFontGame*`,
  `Interface\Buttons\UI-DialogBox-Button-*` buttons of at least 120 x 21, IG_MAINMENU_OPEN / CLOSE) and never given the
  keyboard. It keeps clear of Blizzard's own popups, also of one that opens after it: while it is shown its place is
  worked out again a few times a second from numbers read from `StaticPopup1`-`4` (shown state and bottom edge; never
  an anchor to them), under the lowest of them, kept on the screen. A question that must be answered
  is not put in `UISpecialFrames`: Escape then does not close it, and neither does Blizzard's
  `CloseAllWindows`, which hides every `UISpecialFrames` frame. It goes when one of its buttons is clicked or when our
  own code hides it (the player left the instance, the option changed). Still open, not converted in 0.99.107: the StaticPopups of
  `Modules/Bars/SmartMacros.lua` (SPOOKIEUI_SMART_MACRO_OFF, SPOOKIEUI_SMART_MACROS_OFF) and
  `Modules/Guide/DungeonsFinderBiS.lua` (SPOOKIEUI_BIS_NAME, SPOOKIEUI_BIS_DELETE), and the self-test that shows
  Blizzard's DELETE_GOOD_ITEM (`SpookieUI_Tests/Tests/Wave1B.lua`).
- The API a dialog's button calls is not ours either until it is measured [LIVE 2026-11-11, build 70888, 0.99.83]:
  `C_Item.ReplaceEnchant()` from our StaticPopup_Show hook, out of combat, inside the player's own click on a paper
  doll slot with an armor kit on the cursor: `[ADDON_ACTION_FORBIDDEN] AddOn 'SpookieUI' tried to call the protected
  function 'ReplaceEnchant()'`, taint.log `An action was blocked because of taint from SpookieUI - ReplaceEnchant()`,
  four times in a row (report ids 20261111-005430-error and 20261111-022832-error, in reports-inbox/reports/
  20261111-015246-account.lua and 20261111-023834-account.lua, with the matching context/*-taint.log). This rule said until 0.99.87 to "do the
  work through the API the dialog's button calls (C_Item.ReplaceEnchant)": read from source, never run in game; the
  feature (Interface's Replace enchants, 0.80.0-0.99.87) never answered and its note said it had. Gone in 0.99.88.
  A new call to an API that changes the character (enchant, delete, bind, equip, sell, accept) is taken as protected
  until a report or taint.log shows it going through. The ones we ship (C_Container.UseContainerItem at a merchant,
  RepairAllItems, AcceptQuest / CompleteQuest / GetQuestReward) are in daily use and none is among the blocked
  actions of the 35 reports of 2026-11-09 to 11-11.
- Never run Blizzard's panel manager (UpdateUIPanelPositions, UIParent_ManageFramePositions): it re-anchors every open
  panel and writes its tables tainted. The Looking For Group window is only resized (a C call); the manager reads the
  new width the next time a panel opens or closes.
- Never call a Blizzard mixin method on a Blizzard frame (SpellBookFrame:ResizeSearchBox, ...): it runs their Lua under
  our taint and writes their fields. Hook it (hooksecurefunc) and lay out our own frames, or set a widget value
  ourselves (the Training tab keeps Blizzard's search-box width from the hook and puts it back itself). Widget methods
  of the engine (Simple*APIDocumentation.lua) and reads (Get*, Is*, Has*, Can*, Enumerate*) are fine.
- Harness: docs/harness/taint.lua fails each (a name holding a Blizzard frame counts as the frame) without a
  `taint: allowed` note saying why. Allowed today: ColorPickerFrame:SetupColorPickerAndShow (the addon entry point),
  QuickKeybindFrame's SetSelected / OnKeyDown / OnMouseWheel (what QuickKeybindButtonTemplate does), ItemEventListener,
  AuctionHouseFrame:SetTitle / UpdateTitle (title text only) and the self-test's own delete dialog. Sell's
  StaticPopup_Hide("AUCTION_HOUSE_POST_WARNING") is gone too (round A): the warning stays up with a note of ours under it
  (Confirm on the post queue posts; Cancel or Esc closes it).

## Our windows take Blizzard's panel slots by emulation (2026-10-21, 0.97.5, UI/PanelSlots.lua) [SRC; in game pending]
- A free-standing window of ours (Library Books, Recipes alone, the bank view, the classic spellbook, the dungeon map)
  is a "panel": ns.PanelSlots.Add(frame, opts). It opens in the next free slot beside Blizzard's open panels, steps to
  the next slot or closes when the player opens a panel that needs its place, and moves back when that one closes.
  Never through Blizzard's manager: no ShowUIPanel / HideUIPanel / UpdateUIPanelPositions call, no write into
  UIPanelWindows, UIPanelLayoutFrame or FramePositionDelegate (the sections above).
- Read only: GetUIPanel("left" / "center" / "right" / "doublewide" / "fullscreen") (pcall'd), each panel's
  "UIPanelLayout-width" / "-extraWidth" attributes (GetAttribute, else its UIPanelWindows entry), UIPanelLayoutFrame's
  TOP_OFFSET -116, LEFT_OFFSET 16, PANEl_SPACING_X 32, RIGHT_OFFSET_BUFFER 80 (Shared/UIPanelLayoutFrame.lua). The
  layout is the manager's (Shared/UIParentPanelManager.lua): next slot = the panel's left + layout width + 32; fits
  while the right edge stays within UIParent's right - 80; y = TOP_OFFSET + yoffset clamped as ClampUIPanelY.
- Followed with post-hooks only: hooksecurefunc on the globals ShowUIPanel, HideUIPanel (at once) and
  UpdateUIPanelPositions (a frame later: it also runs inside a show, before the new panel is shown), plus a watcher of
  ours (shown only while one of our windows is open, 4 looks a second) for widths and plain Hides no hook hears.
- Decisions: a dragged window keeps its place (its record) and leaves the slots; places dragged before 0.97.5 were
  forgotten once (SpookieUIDB.panelSlots). The window the player just opened always shows (older ones of ours close
  first when that makes room, else the least covered place, kept until a Blizzard panel opens); one already open that
  no longer fits closes and is not reopened (as Blizzard's); one alone on the screen never closes. A pushed slot fits
  as CanShowRightUIPanel counts it (its x before the 32 spacing + width within the limit).
- A window's own SetScript("OnHide"/"OnShow") after Slots.Add would wipe the helper's HookScript: Add goes after them.
  A fullscreen panel leaves ours where they are. Windows docked to a Blizzard window (Recipes over the professions
  window, the trainer panel, Unlearned) and the options window, dialogs and popups are not panels.
- Combat: our panel frames are not protected and move in combat; the classic spellbook does not (canMove: its secure
  casting layer on UIParent cannot follow) and is placed when combat ends. Secure overlays of ours over a window
  (Sleeping Bag's Rest in it, Waylaid Crates' use layer) are hidden at PLAYER_REGEN_DISABLED and re-placed after a move.
- Self-test: panels.facts (GetUIPanel answers from addon code; the attributes), panels.beside (the Character frame
  open: ours beside it). Harness: docs/harness/panels.lua.

## Bags are read through ns.Bags; tooltip lines are kept per item (2026-10-08, 0.80.0 audit round A, H3/H4) [SRC + harness]
- One snapshot of bags 0-5 (UI/Bags.lua): BAG_UPDATE marks its bag, the next look re-reads only marked bags; a
  BAG_UPDATE_DELAYED with no BAG_UPDATE before it, BAG_CONTAINER_UPDATE and PLAYER_ENTERING_WORLD mark all;
  ITEM_LOCK_CHANGED marks its bag. A module that scans the bags uses Bags.Each / Count / Counts / Free / FreeTotal /
  SlotsWith / Info, never its own GetContainerItemInfo loop (one loot read every bag about five times over: 432 slot
  reads and 94 KB per loot on the probe, now 20 reads and 12 KB). Each reader says whether the reagent bag (5) counts:
  the AH Sell list, Live's probe, Deals' vendor sale and the owned counts take it, Consumables and the ammo space do not.
  A read at the moment of an action (Scrap's sale check, Deals' SellOne, Sell's location check) stays live.
- A reader that reacts to BAG_UPDATE_DELAYED at once (LootFeed) listens through Bags.OnDelayed, so it never reads
  before the marks; one that waits a timer may keep its own event.
- The harness reads the snapshot again on every look (run.lua sets Bags.alwaysRead) because its phases swap the
  C_Container stubs with no BAG_UPDATE; docs/harness/bags.lua and restock0781.lua turn that off to check the snapshot.
- Item tooltip post-calls run 5 times a second while an item is hovered (TOOLTIP_UPDATE_TIME 0.2 s). Build the lines
  once into a ns.TooltipLines record keyed by what they depend on (AH: the packed price string, the minute, the item's
  kind; quest items: the log read and the slot's starter; owned: Owned.Lines' table and the day; bag marks: the link
  and Shift) and replay it; clear the cache where that data changes. Lines built while something still loads are not
  kept. Probe: 5.0 KB and 30 us per refresh before, 0.2 KB and 6 us after.


## hooksecurefunc on a Blizzard manager frame broke its own event handler (build 70291, 2026-10-10) [LIVE]
- With `hooksecurefunc(NamePlateDriverFrame, "UpdateNamePlateSize")` in place, every CVar change ended in
  Blizzard_NamePlates.lua:611 "attempt to call a nil value" (229 per session; none with SpookieUI off, measured).
  `hooksecurefunc(StatusTrackingBarManager, "UpdateBarsShown")` did the same at StatusTrackingManager.lua:27 (242).
  `type(frame.Method)` still read "function" from addon code: the nil is only what Blizzard's own call sees.
- Other hooks on frame objects (TargetFrame ConfigureAuraContainer, WorldMapFrame OnMapChanged, GameMenuFrame Layout...)
  showed no error. Both broken ones are called from the frame's own OnEvent on CVAR_UPDATE.
- Rule: do not hooksecurefunc a method of NamePlateDriverFrame or StatusTrackingBarManager; follow their events one
  frame later instead (Appearance.lua ReadBlizzardSize, XPBar.lua HookBlizzard). Same on NamePlateUnitFrameMixin.UpdateAnchors
  (Blizzard_NamePlateUnitFrame.lua:246 nil, 262x; surfaced once the driver error was gone): moved to the OnUnitSet hook.
  And NamePlateCastingBarMixin.UpdateBarFillTexture (CastingBarFrame.lua:581 FinishSpell, 301x): cast events instead;
  UpdateSelectionBorder moved to target/focus events at the same time (0.87.10). LFGParentFrame.UpdateTabs too (Blizzard_LFGVanilla_ParentFrame.lua:52
  in its OnShow, 316x, 0.87.11): OnShow HookScript + LFG_LIST_ACTIVE_ENTRY_UPDATE one frame later. Not only CVar handlers.
  TargetFrame.ConfigureAuraContainer too (TargetFrame.lua:216 on UNIT_FACTION, 340x, 0.87.12); CheckClassification and
  the spell bar's AdjustPosition replaced with it: HookScript("OnEvent"/"OnShow") on the frame runs right after
  Blizzard's handler with no frame of delay, and is the first choice. Not every method hook breaks (ChatFrame
  AddMessage, WorldMapFrame OnMapChanged, GameMenuFrame Layout showed none); the cause is not known.
  QueueStatusButton.UpdateDefaultAnchor next (EditModeSystemTemplates.lua:2453, called as QueueStatusButton:Method(), not
  self: - 351x). 0.87.13 swept ALL hooksecurefunc on Blizzard Lua methods out of SpookieUI (AH SetDisplayMode, MacroFrame
  SelectMacro, bag UpdateItems, bank panel, DamageMeter mixins, ObjectiveTracker Update, RefreshRightTabs, spellbook,
  OnUnitSet/Cleared, AuraButton UpdateDuration, SpellAlert ShowAlert, EditMode SelectSystem, map OnMapChanged/PostRefresh,
  GameMenuFrame Layout). Rule now: never hooksecurefunc(<Blizzard object or mixin>, "<Lua method>"). Allowed: global
  functions, real C widget methods (SetDisplayInfo on our own models), our own tables, HookScript, EventRegistry,
  events. NOT chat AddMessage: ScrollingMessageFrameMixin:AddMessage is Lua and its hook broke too
  (ChatFrameOverrides.lua:407, 411x, 0.87.14; ChatCopy now reads historyBuffer while its window is open). SpookieProbe Trail.lua had the same hook on
  DEFAULT_CHAT_FRAME (fixed in probe 0.11.1): dev tools follow this rule too.
  Check a method is C before hooking: grep "function <Mixin>:<Method>" in referenceswow-ui-source-forever. Each fix uncovered the next error. A new frame-method hook: check
  SpookieProbe reports for a Blizzard "attempt to call a nil value" at the hooked call after a /reload.
- 2026-10-19, build 1.60.1.70450: SpookieProbe BetaCheck (probe 0.14.0) reported `hook = "fixed (0 errors)"` (reports
  20261019-065911 / -071759 / -080953: one check - it runs once per build - copied into three saves). It hooked
  `StatusTrackingBarManager.UpdateBarsShown`, set `xpBarText` to the value it already had and counted, for 5 s, errors
  whose message contains "StatusTrackingManager". That check does not settle it: (1) on this build the bug shows inside
  the hook's own wrapper (`[C]: ?` on top of the stack, below), an error raised in C carries no file in its message - the
  reports record these, like the 70291 StatusTrackingManager.lua:27 entry (report 20261010-050427), as the bare "..." with the file only in the stack - so the message filter can miss every one; (2) a CVar set to its
  own value may not fire CVAR_UPDATE, and 5 s after login nothing else need call UpdateBarsShown. Against it, on this
  same build:
  2026-10-17 reports with RXPGuides loaded (SpookieUI had none of these hooks then) show the bug's signature on other
  addons' hooks - `[C]: in function 'UpdateNamePlateSize'` / `'UpdateNamePlateOptions'` at Blizzard_NamePlates.lua:611
  (reports 20261017-032717, -034759), `[C]: in function 'UpdateItems'` at ContainerFrame.lua:1179 (65x, -035917 to
  -113336) and `[C]: in function 'SetValue'` at SecureScrollTemplates.lua:76, each "attempt to call a nil value" from
  inside the hook's wrapper. So the rule stands unchanged: nothing new is allowed, and 0.94.2 kept every replacement
  (Launchers' Game Menu slot, BagMarks' container watcher, TrackerDock, ChatCopy's history read, entry 19's list); the
  NamePlateDriverFrame case was not measured at all. A check that can decide it: hook the method, change a CVar Blizzard's
  handler reads to another value and back, and count errors whose `debugstack()` (not message) names the file, over a
  whole session, on more than one login.


### Armour on a creature model kills the client (build 70338)

Two client crashes on 2026-10-11 (reports-inbox/crashes/2026-10-11_*_Error_10852.txt): "ASSERTSAFES(IsArmor20()) Attempting to set armor2 on non-armor2 model", M2Model.cpp, no Lua on the stack. A DressUpModel / PlayerModel given `SetUnit("player")` shows the player's current form - a costume, illusion or shapeshift is a creature model - and `TryOn` / `Dress` on it asserts in the engine. Always `SetUnit("player", false, true)` (native form, as Blizzard's dressing room's `usePlayerNativeForm`) on any model that is dressed, and try on only once the model has a file (`GetModelFileID`).

### Glows and motion on engine aura buttons (2026-10-11, UI/Glow.lua) [SRC, live test pending]

- An AuraContainer's buttons get `DenyTaintedAccessWhenAurasAreSecret` after initializeFrame
  (Blizzard_AuraContainerFrameProviders.lua:79-86); validation of handed-in objects says forbidden aspects propagate down
  the tree (Blizzard_AuraContainerUtil.lua:336-341), so our child frames' own OnShow cannot be trusted to play anything
  in combat. The button takes animation groups instead: `button:AddAuraShownAnimation(group)` (also
  AddAuraAssignedAnimation, AddPandemic*Animation; Blizzard_CustomAuraButton.lua:265-330). The engine plays them when its
  aura shows and stops them when it hides (ApplyVisibility, :690-705). Targets must be the button or its descendants; once
  handed, targets get secret Alpha / VertexColor / TexCoords aspects and may not change parent, groups may not get new
  animations. Hand over in initializeFrame or out of combat; Remove* the same way.
- UI/Glow.lua does that for every looping glow and icon motion on plate aura icons (opts.engine); frames of ours run
  their loops from their own OnShow / OnHide. Proc ring atlas `UI-HUD-ActionBar-Proc-Loop-Flipbook` (file 5199404, Blizzard's
  own Forever action bars, 6 x 5 frames, 1 s) is checked with GetAtlasInfo first; a soft bloom without it.
- To confirm in game: a CC icon's Pop and a sparkle loop play on an enemy plate in combat; the proc atlas exists.

### Never SetParent into an engine aura button (2026-10-11, 0.87.41 in game) [LIVE error + SRC]

- Out of combat right after /reload, both printed once and the plate icons did not work:
  `SpookieUI: nameplate auras error (shown once): Frame:SetParent(): Reparenting disallowed as child object would inherit
  forbidden aspects: UntrustedScriptExecution, UntrustedLayoutScriptExecution, AlwaysPropagateInput, ScriptedInput, QueryFocu...`
  and the same as `friendly plates error`.
- Cause: UI/Glow.lua took a pooled glow holder (parented to its hidden stash) and called `h:SetParent(r.body)`, where
  `r.body` is a child of an engine AuraButton, inside the container's initializeFrame. The error aborted
  initializeFrame before `P.HandOver`, so no button got its icon, timer or sweep.
- Evidence: the listed aspects are exactly the AuraButton intrinsic's `<ForbiddenAspects>`
  (Blizzard_AuraContainer/Blizzard_AuraButton.xml: UntrustedScriptExecution, UntrustedLayoutScriptExecution,
  ScriptedInput, AlwaysPropagateInput, QueryFocus, ChangeParent, RemoveSecretAspects; printed in enum order).
  Blizzard_SharedXMLBase/ForbiddenAspectTemplates.xml: "we don't allow implicit inheritance of forbidden aspects through
  SetParent / SetPoint calls at this time". Nameplates carry no forbidden aspects (none in Blizzard_NamePlates; the only
  XML carriers are AuraButton, TargetFrameAuraContainer, ForbiddenAspectTemplates and DebugTools), so moving a
  CustomAuraContainer onto a plate's unit frame is not what failed (the container gains nothing from a plate; its own
  UntrustedLayoutScriptExecution reaches its children and frames anchored TO it, never its parent). Bind errors are
  pcall'ed silently into kind.lastError; only the Guard around initializeFrame prints "... error (shown once)".
- Rules:
  1. Never SetParent an existing frame into an engine aura button or anything under it. Create every frame that must
     live there with the button (or a child of it) as the CreateFrame parent, inside initializeFrame, and keep it
     there (Glow.Prepare / opts.fixed; Modules/UnitFrames/Auras.lua InitializeButton does the same). Pools are for
     frames of ours only.
  2. An AuraButton itself has ChangeParent forbidden: never reparent the engine's buttons.
  3. Never anchor a frame of ours TO a CustomAuraContainer that has groups (UntrustedLayoutScriptExecution propagates
     to frames anchored to it); anchor the container FROM itself to our frames or the plate instead.
  4. Every SetParent onto a plate or near engine frames goes through pcall with a fallback: PlateAuras.lua
     P.AttachToPlate puts the container on the plate (it follows the plate's distance scale, fading and depth with no
     event) and, if ever refused, leaves it "loose" under our own world frame, anchored to the plate at its effective
     scale. UI/Glow.lua builds a fixed child holder when a pooled holder's move is refused.
- docs/harness/wow.lua's SetParent now raises this error when the new parent's tree carries an aspect the child does
  not (W.AddForbiddenAspects; plateauras.lua and glow.lua mark their stand-in aura buttons), so the bug class fails the
  harness. In-game check pending: plate icons show with a glow after /reload, no error line.

### Style an engine aura button only inside initializeFrame (2026-10-13, 0.90.2 in game) [LIVE error]

- 0.89.1 styled a set's buttons one per builder step, after the container's initializeFrame had returned (out of
  combat, C_Secrets.ShouldAurasBeSecret() false), to spread the cost of a group. `/spookie probe friendly` in
  Orgrimmar: the first such step failed with
  `Frame:SetScript(): Cannot assign script handler for 'onshow' (blocked by secret aspects)Lua Taint: SpookieUI`
  (UI/Glow.lua's holder, created by Glow.Prepare under the button). The set was dropped and every later button was
  styled inside initializeFrame again (builder worst group step 15.7 ms, average 10.5 ms).
- So: once initializeFrame has run, the button has secret aspects, a frame created under it later carries them, and
  SetScript/HookScript on that frame is refused - even out of combat with auras not secret. Frames created inside
  initializeFrame (and their scripts set there) work. Create and script everything under an engine aura button inside
  initializeFrame; a group's styling cost cannot be moved out of the engine's AddAuraGroup call.
- Removed in 0.90.4 (Friendly.lua Hold/StyleNext). docs/harness/wow.lua W.AddSecretAspects models it: plateauras.lua
  and plateburst.lua mark their stand-in buttons after initializeFrame, and SetScript/HookScript on a frame created
  under them later raise the game's wording.

### UnitPosition agrees with the map path to 0.05 yd (2026-10-13, 0.90.4 in game) [LIVE]

- `/spookie probe position` after travelling: Orgrimmar (1454), Durotar (1411), Kalimdor (1414), Tirisfal Glades (1420)
  and the Eastern Kingdoms (1415) all turned "fast". UnitPosition's instance equals the map path's continent (1 for
  Kalimdor, 0 for the Eastern Kingdoms), and the two answers are 0.02-0.05 yd apart, with the same axes
  (UnitPosition y, x = the map path's north, west). Example: Orgrimmar map path 1618.74, -4411.10 vs UnitPosition
  1618.70, -4411.10.
- So Navigation.lua's per-zone fast path (UnitPosition alone after 3 agreeing reads) stays on. Not yet seen: a
  dungeon. There, an instance id that is not the map's continent turns the zone "slow" by itself.

### The Ruins of Lordaeron report the Undercity's map (2026-10-13, 0.90.3 in game) [LIVE]

- Report 20261013-125934: standing in the Ruins of Lordaeron (world 1793, 242, above ground, about 249 yd north of the
  elevators), GetBestMapForUnit gave 1458 (Undercity), GetZoneText "Undercity", GetSubZoneText "Ruins of Lordaeron".
  UnitPosition's height is 0 on Forever, so Route.lua took the map to mean underground and routed down to the city's
  elevator foot and up again.
- Rule: on map 1458 without a height, the subzone decides. Area 153 (AreaTable 70205 "Ruins of Lordaeron", named
  through C_Map.GetAreaInfo) is the surface; any other subzone is the city. Route.lua InRuins (0.90.6).
- The same 0 height also broke the arrow's "above you" / "below you" (Navigation.lua Nav.Measure compared a place's
  height with it: every Undercity point read "below you"). Since 0.90.7 a UnitPosition height of 0 counts as none, and
  the line comes from the two regions' levels (Undercity -1, world 0, Thunder Bluff's mesas +1). It is only said when
  the place and the player are on different levels.

### SetFont drops a font family's other alphabets: names need a family (2026-10-13) [SRC, unverified in game]

- Report 20261013-143659: a Chinese player's name (名字) was drawn as boxes on SpookieUI's plates and unit frames, but
  read fine in the tooltip, with "Blizzard font" chosen.
- Blizzard's text fonts are FontFamily objects (Blizzard_Fonts_Shared Mainline/Fonts.xml, Shared/GameFonts.xml): one
  member per alphabet. roman = FRIZQT__.TTF, korean = 2002.TTF, simplifiedchinese = ARKai_T.ttf, traditionalchinese =
  blei00d.TTF, russian = FRIZQT___CYR.TTF. The client draws each glyph from its alphabet's member.
  `FontString:SetFont(file, ...)` puts one file on the string, so the other members are gone. FRIZQT__ (and
  Expressway) have no CJK glyphs, so you get boxes. Style.ApplyFont "Default" re-SetFont'ed Blizzard's own file, so
  even "Blizzard font" lost them.
- Heights: SystemFont_NamePlate's members are all 9 (1:1, `slug="true"`); SystemFont_Shadow_Small_Outline has roman 10
  and CJK 13. SpookieUI's families use 1:1.
- `CreateFontFamily(name, members)` (FontDocumentation.lua; listed in references/live functions.txt) takes
  { alphabet, file, height, flags } per member and returns a font object for SetFontObject. It has no slug field, so a
  family of ours cannot carry the nameplate halo.
- SpookieUI after 0.90.9 (UI/Style.lua "Names in every alphabet"): names (plate name, friendly name-only name, guild line, the
  health-name copies, unit frame names and their previews) get Style.ApplyNameFont. This builds a family per file,
  size and flags: the chosen file for roman, Blizzard's four for the rest. It is put on with SetFontObject, and the
  string's colour, shadow and justification are read before and put back after. "Default" outline with Blizzard's
  file puts Blizzard's own family back (halo included) and sets the size by SetTextHeight. "Default" with another
  file keeps the old one-file SetFont: the halo stays, CJK does not (pick None/Thin/Thick for CJK).
- Unverified in game:
  - CreateFontFamily from addon code on Forever. Each call is pcall'ed, and a failure falls back to SetFont.
  - Whether SetFontObject resets colour and shadow (we restore them either way).
  - Whether a name-only plate's restricted name accepts SetFontObject.
  - Whether ARKai_T and the other files ship in the Forever client.
  Look at: a Chinese/Korean/Russian name on a plate and on the target frame with Blizzard font + Default, and with
  Expressway + None.

### An engine aura button's time left: only its text binding sees it (2026-10-11) [SRC]

- The button's duration object and aura are private (`AuraButtonPrivateMixin:GetAuraDuration` / `GetAuraInstance`,
  Blizzard_AuraButton.lua:121-125); addon code never gets them, secret or not, in or out of combat.
- The engine re-evaluates three things against the remaining time for us: the cooldown (`SetDurationCooldown`), a status
  bar (`SetDurationBar` -> `SetTimerDuration`, range set by the engine) and the duration text, whose
  `options.textColor = { curve, property = Enum.DurationTextBindingProperty.RemainingDuration }` colours the text by a
  step curve (Blizzard_CustomAuraButton.lua SetDurationText). "Pandemic" regions/animations follow the refresh carry-over
  window (AuraContainerUtil.GetPandemicWindow), not a seconds threshold.
- So "glow only under N seconds" cannot be built on these icons. What SpookieUI does instead: each group's time text
  turns red under its own threshold (PlateAuras.lua RedUnder, the curve). Totem icons are frames of ours with our own
  plain clock, so there the glow and motion wait for the threshold with one C_Timer (Totems.lua GateTotem).

### Plate icons, 2026-10-11 (0.87.42 reports) [SRC + harness, in-game check pending]

- **IsVisible / IsShown inside an engine aura button answer a secret boolean** while auras are secret (in game:
  "Glow.lua:138: attempt to compare local 'visible' (a secret boolean value)"). Every widget getter read on or under
  an engine button goes through `issecret` first; docs/harness/glow.lua reads the plate icon files and fails a getter
  result used without it (the stand-in secret cannot trap `x == true`).
- **"Under N s" on engine icons is the time text's colour curve, nothing else.** The engine evaluates
  `options.textColor = { curve, property = RemainingDuration }` itself, in combat too; a run of curve points every
  0.25 s below the threshold makes the text Flash (step) or Pulse (linear), re-evaluated at 0.05 s through our own
  `options.binding` (C_DurationUtil.CreateDurationTextBinding + SetUpdateInterval). A glow or icon motion gated on the
  time cannot be built: the button's duration is private, `curve:Evaluate` takes a secret only from untainted code
  (SecretArguments AllowedWhenUntainted), and the buttons are closed in combat.
- **Icon motion must never hold text**: a Scale animation on the body redraws its FontStrings stretched. PlateAuras
  IconRegions puts the time and count on a frame of the host, anchored to the host, beside the moving body.
- **Name-only friendly plates sit half a level box left of the character**: UpdateAnchors stops the
  HealthBarsContainer `levelFrameWidth` short of the right edge while the level box shows (every player outside your
  party, Blizzard_NamePlateUnitFrame.lua:702-707) and spans the name across that container (:740-741), so a centred
  name is off-centre and long names are cut. Friendly.lua gives a name-only name one BOTTOM anchor on the container,
  moved by half the container's left/right difference read from the anchor offsets (never geometry).
- Flow layout gap: a group's `groupSpacing` adds to the previous icon's trailing `elementSpacing`; for an even row
  use groupSpacing 0 (AnchorUtil.ApplyFlowLayout). Icons of different sizes on one line share the bottom edge with
  anchor BOTTOMLEFT.

### Professions: the client lists only what you know (2026-10-11, 0.87.44 in game) [LIVE report + SRC]
- `C_TradeSkillUI.SetShowUnlearned(true)` changes nothing on Forever: Blizzard's recipe list stayed the learned recipes
  (screenshot WoWScrnShot_101126_100000). Unlearned recipes come only from our data (Data/Professions*.lua); SpookieUI
  lists them in a panel of its own over the ScrollBox (Modules/Professions/Unlearned.lua), never as rows in Blizzard's
  data provider (its SelectRecipe would run on a recipe the client does not have, under our taint).
- Side tabs (LargeSideTabButtonTemplate) of ours own their state art: SelectedTexture only while our content shows, the
  hover art moved out of the HIGHLIGHT layer and shown by OnEnter / hidden by OnLeave, TabGlow at alpha 0. While ours
  is active, Blizzard's checked tab's SelectedTexture is set to alpha 0 (a widget value; their SetChecked still runs).

### 2026-10-11, `/spookie probe lod` (SpookieUI 0.88.0, user's chat paste)
- **Load on demand works for our own addons.** `SpookieUI_AuctionHistory` (`## LoadOnDemand: 1`, Dependencies
  SpookieUI): `DoesAddOnExist` true, `GetAddOnEnableState` 2, `IsAddOnLoadOnDemand` true, `C_AddOns.LoadAddOn` true,
  `IsAddOnLoaded` true true. A freshly cloned folder was picked up by `/reload`.
- Its SavedVariables are written at `/reload` and read back after a later `LoadAddOn` (probe counter 1 -> 2), and the
  two-file price-store migration finished (SpookieUI store version 2). Spec phase 4 (load on demand) is unblocked.

### Unlearned recipes now come from the client (2026-10-13, 0.90.10 in game) [LIVE]

- `/spookie profprobe` line 3 with Leatherworking open: GetAllRecipeIDs 592, learned 39, not learned 553. On
  2026-10-11 Forever answered only the recipes you know, and C_TradeSkillUI.SetShowUnlearned(true) changed nothing.
  So 0.90.13 tries the client's own filter once per session when our Unlearned is ticked (CreateRow.lua
  CR.ApplyUnlearned). If GetFilteredRecipeIDs then holds recipes with learned == false, Blizzard's own list shows them
  and our overlay list (Unlearned.lua) stays away. Otherwise the filter goes back off and our list shows.
  Unverified: whether Blizzard's list now shows them. `/spookie profprobe` "Unlearned why: ... Blizzard's own
  true/false" answers it.

### Blizzard's slug nameplate fonts box traditional Chinese (2026-10-13, 0.90.12 in game) [LIVE]

- Report 20261013-172324 (Undercity): "名字 姓氏" was boxes on the plate, where /spookie probe friendly showed every
  name on SystemFont_NamePlate_Outlined (a family with korean, simplifiedchinese and traditionalchinese members,
  slug="true"). The same name drew right on the target frame (a CreateFontFamily of ours, no slug) and in the tooltip.
  Korean names, and Han characters both scripts share (名字), drew fine on the slug fonts. Since 0.90.13 a plate name
  or guild line with Han or kana (UTF-8 lead bytes E3-E9) gets an outlined family of ours (Style.ApplyNameFont HasHan).

### A copy of a name must take its family, never SetFont from GetFont (2026-10-21, 0.99.2) [SRC + LIVE screenshots, cause unverified]

- Screenshots 2026-10-21 (Orgrimmar, screenshots 1722-44 / 1723-02): "Имя Фамилия" was boxes on his friendly plate in
  one shot and right in the next. He was the target in both (the target frame showed his name both times), so the
  target state was not the difference. The guild line under it and the target frame (both families) drew Cyrillic. The
  user's settings: Friendly plates Blizzard font, Default outline, health in the name on. So the visible name was
  Friendly.lua's copy pair, not Blizzard's name.
- Old CopyLook: SetFontObject(source's object), then `SetFont(file, size, flags)` from the source's GetFont whenever
  the copy's GetFont differed. That one file drops the russian/korean/chinese members. The likely trigger is GetFont
  answering the SetTextHeight height on the source and not on the copy. Which plate frames got one file depended on
  what that frame held when its pair was first styled. Not proven in game.
- Since 0.99.2: Style.CopyFont gives the copy the source's object when the source draws with it (the same file as the
  object), with the size set by SetTextHeight. A plate pass copies again when the source's object or file changes.
  `/spookie probe friendly` prints "copy font: ... every alphabet (the object)" or "ONE FILE".
- Blizzard's per-alphabet files (Blizzard_Fonts_Shared/Shared/GameFonts.xml, every SystemFont_NamePlate* family):
  roman Fonts\FRIZQT__.TTF, korean Fonts\2002.TTF, simplifiedchinese Fonts\ARKai_T.ttf, traditionalchinese
  Fonts\blei00d.TTF, russian Fonts\FRIZQT___CYR.TTF. FRIZQT___CYR is only ever a russian member (it lacks some Latin
  accents, LibSharedMedia note).
- Other one-file spots now on a family (Style.SetFontAllAlphabets): the cast line's target / "Interrupted <name>"
  (CastTimer DressText), damage meter row names (their Blizzard look goes back as the row's own object), the chat
  copy box. A custom name file with "Default" outline keeps one file (the halo) only for a Latin plate name. Cyrillic
  (D0-D4), kana/Han/Hangul (E3-ED) plate names, unit frame names and a guild line under a custom game font get a family.
- Still one file: Modules/QoL/GameFont.lua calls `SetFont` on Blizzard's own font objects when Fonts is not at its
  defaults. Whether Font:SetFont on a FontFamily keeps the other members is not known.

### A status text's point reads secret once it holds a secret value (2026-10-17, 0.92.2 report 20261017-065041) [SRC + LIVE report]

- `GetPoint` (and the rect getters) are `SecretWhenAnchoringSecret` (Blizzard_APIDocumentationGenerated/
  SimpleScriptRegionResizingAPIDocumentation.lua). After Blizzard writes a secret health or power value into a unit
  frame's status text, its GetPoint returns secrets.
- Seen live: an X offset set in the session did nothing until /reload (the /reload read the point before the first
  value), and the preview, which copied the live point, fell back on its own -5 where the player's RightText is -2.
- Rule: read Blizzard's places of such texts at file load and keep them; when a read is secret, use Blizzard's XML
  place on `GetParent()` (Modules/UnitFrames/UnitFrames.lua STATUS_PARTS homes). Never derive a layout from a live text
  that may hold a secret value.

## Launch builds 70532 / 70707 / 70755 (2026-11-04, SpookieUI 0.99.33) [SRC; in game pending]
references/wow-ui-source-forever 172a387 (70450) -> 17ed2c3 (70755); patch notes us.forums.blizzard.com/en/wow/raw/2360696 post #9.
- Spellbook (Camelot): one page 574 wide (was 806), two pages 1148, each view 448 (gamepad UI: 706 / 1512 / 490, set
  in SpellBookFrameMixin:ApplyInputModeSizing on every OnShow). Training page width follows book.minimizedWidth.
- Target/focus (Camelot TargetFrame.lua): UpdateHealthBarVisuals does HealthBarsContainer.RightText:SetPoint("RIGHT",
  -3, 0) on every target change (over any addon offset); OnLoad puts the mana texts at LEFT 6 / RIGHT -7 / CENTER 0.
- SetItemButtonTexture resets the icon's tex coords to 0-1: a cropped template icon (CircularGiantItemButtonTemplate,
  0.078-0.922) loses its crop unless set again after the call. Every ItemButton now gets a common-iconmask Mask.
- Nameplates: Camelot no longer sets NamePlateEnemyFrameOptions.showClassificationIndicator = false; Blizzard's elite/
  rare icon shows when the player ticks Options > Nameplates > Rarity icon (nameplateInfoDisplay bit, off by default).
  NameplateAuraItemTemplate lost enableMouse, OnEnter/OnLeave tooltips, SetUnit, auraInstanceID and isBuff.
- API: C_GameRules.SetForeverExperiencePreset -> ...PreLogin / ...PostLogin, Enum.ForeverExperiencePreset.Modern ->
  Enhanced; DamageMeter specIconID now SecretValue; UNIT_COMBAT amount SecretValue; C_Spell.IsSpellCrowdControl
  AllowedWhenUntainted (no secret spell ids from addons); C_LossOfControl.GetActiveLossOfControlData always secret;
  C_RolesetSystem.ApplyRolesetFilters blocked for tainted callers in combat; new C_ActionBar.IsHighestSpellRank.
- Game (patch notes): every class's training costs changed (1-60 about 206 g); learned spells are no longer put on the
  action bars; bags no longer equip themselves. Trainer prices: Forever charges Friendly full price and takes 10% from
  Honored (What's Training upstream a9cc58c, checked by its author on 70205; in the import since 11.4.11, 2026-12-07,
  which also carries Forever's launch costs) - whether GetTrainerServiceCost already has it off is still unverified, so Training.lua records a
  trainer's price only while the player is below Honored with every trainer faction of the class.
- Live dump `references/live/launch/` (build 70790, 2026-11-05, Spookie lvl 10, taken in combat): every global SpookieUI
  and SpookieProbe use is there (check-live against beta-end and launch: nothing newly missing). nameplateInfoDisplay's
  DEFAULT is now "\2D" (RarityIcon bit on; beta "\2" = none), so a fresh config shows Blizzard's elite/rare icon next
  to our dragon (eliteMarker default "dragon"); Spookie's setup writes "\2A" (health percent only). Combat secrets match
  beta's combat dump (auras, cooldowns, stats secret in combat; out of combat plain).

## No player position inside Forever's dungeons (2026-11-09, user in The Drowned City) [LIVE]
`/run print(GetInstanceInfo()) print(UnitPosition("player")) print(C_Map.GetBestMapForUnit("player"))` inside The
Drowned City (normal, 5-man): GetInstanceInfo = "The Drowned City", "party", 1, "Normal", 5, 0, false, 2970, 5, nil,
false; UnitPosition("player") = nil, nil, nil, 2970 (only the instance id); C_Map.GetBestMapForUnit("player") = nil.
So inside a Forever dungeon an addon gets no position and no UiMap: the tile maps (Data/DungeonTileMaps.lua) draw, but
the you-are-here arrow never shows there (DungeonMapOverlay hides it on nil). Instance id 2970 confirms DungeonMaps'
drown map. The dungeon was open to the user on 2026-11-09 (Data/Forever.lua drown open = true).

## The Group Browser's order is Blizzard's: no taint-free re-sort (2026-11-15) [SRC; in game pending]
Blizzard_GroupFinder_VanillaStyle/Blizzard_LFGVanilla_Browse.lua: UpdateResultList (178-182) sorts the ids with the global
LFGBrowseUtil_SortSearchResults (1342-1460, a fixed comparator: self, your listing's activities, solo/groups by your
group state, solo players tank > heal > dps, groups by a free slot for your role, size, tank, heal, then age and id)
and UpdateResults (184-231) builds the ScrollBox from LFGBrowseFrame.results. No setting, hook point or comparator of
its own; a row's resultID / isDelisted / hasSelf are written in LFGBrowseSearchEntry_Init / _Update (357-404) from that
list, its click (LFGBrowseSearchEntry_OnClick 521-532) reads them, then UpdateButtonState builds the Invite button's
inviteFunc (1462-1477, C_PartyInfo.InviteUnit: SecretArguments AllowedWhenUntainted, PartyInfoDocumentation.lua 357-360)
and the right-click opens Blizzard's Menu (5.4). Any re-order (writing results, a data provider comparator, moving
rows) is written by addon code and taints that path. Rules:
- No role sort or level-band sort of Blizzard's list. Allowed in place (SpookieUI Modules/Guide/GroupBrowser.lua):
  frames of ours as children of LFGBrowseFrame, reads of its fields, the level CVar written only while the addon is not
  loaded (ParentFrame.lua 4: CVarCallbackRegistry caches disableSuggestedLevelActivityFilter only after the load), and
  C_LFGList.SaveLanguageSearchFilter (a C call; its CVar is cached by no one). Never LFGBrowse_DoSearch or any Browse
  function from addon code, no hook on them in SpookieUI (SpookieProbe's LFG recorder post-hooks the global
  LFGBrowse_DoSearch to time asks).
- Open: whether Blizzard's search (languageFilter nil, Browse.lua 342-345) follows the saved language filter. LFG
  Forever says nil gives your own language only, with no saved filter. SpookieProbe /probe lfglang settles it; its LFG
  recorder also reads issecurevariable on LFGBrowseFrame.results / searching / searchFailed and the CVar cache after
  every answer (the in-game taint proof) and the smallest search gap that still answered (the throttle).
- The group finder addon is loaded by Blizzard on every PLAYER_ENTERING_WORLD [SRC + LIVE 2026-11-15]:
  Blizzard_Game/Camelot/EventImplementation.lua 12 SetLookingForGroupUIAvailable -> Blizzard_LFGUtil/Camelot/LFGUtil.lua 4
  GroupFinderVanillaStyle_LoadUI. PLAYER_LOGIN comes first: there it is not loaded (LfgTrace "finder loaded at login
  false"), so a write "before the finder loads" happens at login / /reload only, out of combat. So a search of an
  addon's own always lands in Blizzard's Browse list (its OnEvent is registered whether the window shows or not):
  SpookieProbe 0.24.1 never searches; /probe lfglang alternates the saved filter over the player's own next searches.
- Language A/B (2026-11-15, the user's /probe lfglang): the same totals with every language saved and with your own
  only. The saved filter changes nothing Blizzard's search finds; SpookieUI 0.99.135 dropped its All languages box.
- Healers / Tanks first (SpookieUI 0.99.135-0.99.139) was a strip of our own rows beside the list, not a re-sort: a panel
  attached to LFGBrowseFrame's right edge (a child of it); Players first (below) replaced it. The list itself cannot move: its ScrollBox anchors are
  re-set by Blizzard on every scroll bar change (Browse.lua 107-115, ScrollUtil.AddManagedScrollBarVisibilityBehavior),
  and the band between the dropdowns and the list is about 20 units. Data read only with GetFilteredSearchResults /
  GetSearchResultInfo / LeaderInfo / MemberCounts; nothing while any field is secret. Whisper = ChatFrameUtil.SendTell
  (ChatFrame_SendTell is its alias, Deprecated_ChatFrame.lua 84; both in the live dump), Invite = C_PartyInfo.InviteUnit
  (no HasRestrictions; SecretArguments AllowedWhenUntainted: never a secret name), each only from our own button.

## Players first: a solo player's roles, a search only from a press, no applicants (2026-11-15) [SRC + DATA; in game pending]
Research: data-sources/out/lfg-players-first-2026-11-15.md. SpookieUI Modules/Guide/GroupBrowser.lua (data) and
GroupBrowserPlayers.lua (view, search, alert).
- A solo player's roles are GetSearchResultPlayerInfo(id, 1).lfgRoles {tank, healer, dps}, what they signed up with:
  Blizzard's own solo row draws them from there (Blizzard_LFGVanilla_Browse.lua 380, 391-392, 937-939). Never
  GetSearchResultMemberCounts' LEADER_ROLE_*: `== true` held for no solo listing in 141 recorded answers (SpookieProbe
  LfgTrace, 2026-11-15). Solo = numMembers == 1 (Browse.lua 373). A group's TANK / HEALER counts are what it HAS; it is
  never "a healer". lfgRoles can be secret in an instance (SecretInChatMessagingLockdown): show nothing then.
- Missing roles: GetGroupMemberCounts() (TANK, HEALER, DAMAGER, NOROLE; C, in the live dump) against Blizzard's own
  expectation of one tank and one healer (Browse.lua 27-29); alone, or with no party role (NONE), your own sign-up
  (C_LFGListRoles.GetRoles, Listing.lua 562) counts when it names tank or healer alone.
- The view lies over Blizzard's list, never in it: our frames are children of LFGBrowseFrame at its level + 20, a header
  in the empty band y -80 to -100 (BackgroundArt's top to BarTop; Blizzard's rows start at -112, the ScrollBox's managed
  anchors) and our list from -100 to 46 over the bottom buttons' tops, opaque (groupfinder-background). Blizzard's list,
  its selection, Send Message and Invite stay as they are underneath; switching to Blizzard's list hides only ours.
- C_LFGList.Search is HasRestrictions: only from a key or mouse press (a timer or event never; "auto refresh" on a timer
  is impossible). SpookieUI calls it in one place, P.Ask, from: Refresh's OnClick, the key binding SPOOKIEUI_LFGREFRESH,
  the view header's OnShow (it runs inside ShowUIPanel, inside the press that opened the window: micro button, minimap
  eye, TOGGLEGROUPFINDER; skipped while LFGBrowseFrame.searching - after you list, LFGParentFrame_SearchActiveEntry
  searches BEFORE it shows the Browse tab, Listing.lua 102-110, ParentFrame.lua 167-170), and a mouse press in the world
  (WorldFrame:HookScript("OnMouseDown")) or on our view - clicks only while you have a listing (a leading party without
  one sees the view but neither click searches nor the alert). Arguments: while the Browse tab shows, Blizzard's
  dropdowns read raw (CategoryDropdown.selectedCategoryID, ActivityDropdown.selectedValues, none chosen:
  C_LFGList.GetAvailableActivities(category)), your listing's (GetActiveEntryInfo) only when no category is chosen; with
  the window shut, your listing's category and activityIDs; filter 0, languageFilter nil, as
  Blizzard's LFGBrowse_DoSearch (Browse.lua 331-352). At most one per 1.5 s and after an answer (measured: 125 ms
  "throttled", 520 ms answered), never while Blizzard's own runs, never from clicks in combat or an instance. The answer
  is Blizzard's own LFG_LIST_SEARCH_RESULTS_RECEIVED: Blizzard's Browse redraws its list from it in its own execution.
- OPEN: whether a HookScript'd OnMouseDown on WorldFrame counts as the press Search needs. SpookieUI counts per reason
  (button / key / open / click) asks, answers, fails (with the reason), blocks (ADDON_ACTION_BLOCKED / FORBIDDEN naming
  Search) and unanswered asks in SpookieUIDB.groupBrowser.trace (counts only); a block or two unanswered asks stop that
  reason for the session. An answer while LFGBrowseFrame.searching was seen true (Blizzard's own search ran too) counts
  as "shared" / "sharedFails" / "sharedSilent", never as ours, so the counts stay a clean proof. One session with a
  listing and the bridge's SpookieUI file settles it.
- A HookScript cannot be removed. The WorldFrame hook goes in only once Search on clicks is on and you first recruit with
  a listing (never in the Off setup or with the option off; offfree.lua), stays until /reload, and its first line
  returns on an upvalue while the option is off. Our list is drawn again only when LFGBrowseFrame.results is a new table
  (a new answer); between answers only the age text and Refresh's state, set only when they change. Also open: whether the
  same press can still do a protected thing of Blizzard's after our Search used it (Training's "the slot writes use up the
  click's right to reload", Bars.lua); a world click's own interaction is C-side, so no loss is expected.
- Risk, not measured: LFG_LIST_SHOW_SEARCH (Browse.lua 159-163) shows the tab, then searches; our OnShow ask would go
  first and Blizzard's 0 ms later can be throttled. Nothing in Forever's vanilla UI is known to send that event.
- Applicants: none on Forever. Blizzard_GroupFinder_VanillaStyle calls only ClearCreationTextFields,
  CopyActiveEntryInfoToCreationFields, CreateListing, GetActiveEntryInfo, GetActivityGroupInfo, GetActivityInfoTable,
  GetAvailableActivities, GetAvailableActivityGroups, GetAvailableCategories, GetFilteredSearchResults,
  GetLfgCategoryInfo, GetPremadeGroupFinderStyle, GetSearchResultEncounterInfo, GetSearchResultInfo,
  GetSearchResultLeaderInfo, GetSearchResultMemberCounts, GetSearchResultPlayerInfo, HasActiveEntryInfo,
  IsPlayerAuthenticatedForLFG, RemoveListing, RequestAvailableActivities, Search, UpdateListing of C_LFGList: no
  ApplyToGroup, so nobody applies from the game's own window, and LFG_LIST_APPLICANT_LIST_UPDATED has nothing to bring.
  GetApplicants / InviteApplicant exist in the live dump (namespaces.txt), and no Forever LFG addon studied calls
  ApplyToGroup either. Joining is a whisper or an invite.
- The alert: a sound (SOUNDKIT.UI_GROUP_FINDER_RECEIVE_APPLICATION, else READY_CHECK when PlaySound says it will not
  play), and with the window shut a note of ours beside QueueStatusButton (the minimap eye on this client), its place
  copied from GetRect, never anchored to Blizzard's Edit Mode frame.

## Never use Blizzard's SpellEventListener (Spell:ContinueOnSpellLoad) (2026-11-17, 0.99.146) [SRC; live proof pending]
Blizzard_ObjectAPI AsyncCallbackSystem.lua keeps one table per spell id in `SpellEventListener.callbacks`; whoever asks
first creates it (Spell:ContinueOnSpellLoad / ContinueWithCancelOnSpellLoad -> AddCallback -> GetOrCreateCallbacks). An
addon-made entry is a tainted slot; the listener's OnEvent reads it on SPELL_DATA_LOAD_RESULT and clears it with tainted
execution, so the slot stays tainted for the whole session. Blizzard's pet bar asks for every pet spell's data on each
update (PetActionButtonMixin:UpdateButtonState), reads the slot, and its SetShown is blocked in combat after
/petattack or /petassist from a macro (taint.log: a bare `accessor()` line before every block; the field scan of the
pet bar found nothing because the taint is in the listener). Use `ns.ContinueOnSpellLoad(id, fn)` (Core.lua):
C_Spell.RequestLoadSpellData plus an own SPELL_DATA_LOAD_RESULT frame. docs/harness/spellload.lua fails on any
`:ContinueOnSpellLoad(`, `ContinueWithCancelOnSpellLoad` or `SpellEventListener` in SpookieUI. SpookieProbe 0.26.0's
taint scan checks the pet spells' listener slots (`SpellEventListener.callbacks[id]`). ItemEventListener /
Item:ContinueOnItemLoad has the same shape (not changed yet; no protected item path known to read it).


## Addon action buttons: SecureActionButtonTemplate + secure drag snippets, never ActionBarButtonTemplate (2026-11-22, 0.99.190) [SRC; in game pending]
ActionBarButtonTemplate's OnLoad (ActionBarActionButtonMixin:OnLoad, Blizzard_ActionBar/Shared/ActionButton.lua:469)
inserts the new button into Blizzard's shared ActionBarButtonEventsFrame.frames, and Update / UpdateAction add it to
ActionBarActionEventsFrame.frames and the range / usable watcher tables - entries written from addon execution that
every Blizzard action button event walks with pairs; its OnDragStart picks up with `self.action`, a field our
CreateFrame wrote (see "Action slots" above). The extra bars (Modules/Bars/ExtraBars.lua) use a CheckButton with
SecureActionButtonTemplate only (type "action", action = slot; SECURE_ACTIONS.action -> UseAction, which also places the
cursor's content), art built by hand, their own C_ActionBar redraw, and drag and drop as restricted snippets:
SecureHandlerWrapScript(button, "OnDragStart" / "OnReceiveDrag", header, body) with a SecureHandlerBaseTemplate header;
the snippet returns "action", slot and SecureHandlers.lua's Wrapped_Drag -> PickupAny -> PickupAction runs it securely.
Lock Action Bars = the cvar lockActionBars (Settings.RegisterCVarSetting, ActionBars.lua:91), copied into a "locked"
attribute out of combat; IsModifiedClick is available in the restricted environment (RestrictedEnvironment.lua:89).
Free action pages for addon bars: bonus-bar pages 7-10 (slots 73-120) unless the class pages there in a form
(C_ActionBar.GetBonusBarOffset() 1-4 = page 6 + offset). In game pending: the drag snippets in combat (section 5.2,
item 4 is unmeasured for drag), the bonus-bar offset per form on Forever (priest Shadowform, druid Moonkin).

## Crafting and the talk key from addon code (2026-11-30, SpookieProbe 0.30.0 proftest) [LIVE]
- `C_TradeSkillUI.CraftRecipe(id, n)` works from an addon button's OnClick (Camp Tent cast started and succeeded), but
  from a C_Timer callback it is blocked: ADDON_ACTION_BLOCKED "UNKNOWN()", nothing cast - three tries. The doc file
  shows no HasRestrictions, yet it needs a hardware event. Craft only from a click or key press; never from a timer,
  event or queue.
- One key can target and then talk: F = SetOverrideBindingClick to a SecureActionButton (type macro, "/target <name>");
  on its key-up, out of combat with that unit targeted, SetOverrideBinding(owner, true, "F", "INTERACTTARGET"); the
  next F opened the vendor (MERCHANT_SHOW, PLAYER_INTERACTION_MANAGER_FRAME_SHOW 5). Nothing was blocked. Binding
  changes are out of combat only.
- `/cast Leatherworking` (a secure macro with the profession's name) opens that profession's window (the user, 2026-12-01).
- GetProfessions on Forever lists a rogue's Poisons as a profession: GetProfessionInfo gives skill line 40 (a level-35 rogue: Leatherworking 165, Poisons 40, Fishing 356, Cooking 185, First Aid 129; report 20261205-013659). Count main profession slots from the real profession lines only, never "...".
- A profession trainer lists its ranks as services named "<rank> <profession>" ("Apprentice Leatherworking" ... "Artisan Leatherworking"), before the recipes; learned ones as [used] (/probe plantest, 2026-12-01). GetTrainerServiceInfo kinds seen: available, unavailable, used.

## Mana regen (2026-12-05, the user's /run on a caster)

- Regen is continuous, not Classic's 2 s server tick: 46 and 69 `UNIT_POWER_FREQUENT` "MANA" events in 10 s standing
  still, and the number on Blizzard's bar (it reads `UnitPower` every frame) climbs all the time.
- `UNIT_POWER_UPDATE` for mana comes about every 2.0 s. That is the event's own pace, not a tick: do not time
  anything to it as a regen tick (the mana spark's "ticks" choice did, 0.99.363-0.99.403).
- The five second rule holds as low regen, not none: right after a mana spell the number climbs about 1 mana a second,
  then at the full rate.

## A .png texture needs its ".png" in the path (2026-12-17) [LIVE]
`t:SetTexture("Interface\\AddOns\\SpookieUI\\Media\\DungeonWindow\\Close")` then `t:GetTexture()` = nil while
Close.png is on disk; `...\\Media\\Textures\\Ring.png` = -5660 (found). Without an extension the client looks for .blp and
.tga only (ThreatOrb's extension-less paths work because its files are .tga). SetTexture returned true in both cases:
its return value proves nothing, read GetTexture. 0.99.535-0.99.539 shipped the dungeon run window, the dungeon map and
the paladin seal display with blank art for this; fixed 0.99.540. `node ../docs/check-media.js` (in prepush) fails any
extension-less path of ours without a .tga/.blp.
