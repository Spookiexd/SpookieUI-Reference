-- Guide > Library Books > Sleeping Bag (wave 10, docs/mockups/wave10.html; its Spec section and the screenshots
-- wave10-*.png beside it): the Cozy Sleeping Bag, Forever's hidden quest chain (Data/SleepingBag.lua), as a third tab on
-- the Library Books board (Modules/Guide/LibraryBooks.lua draws the board; this file draws the tab inside it, in its
-- own scope - LibraryBooks.lua's main chunk is at Lua's 200-locals limit). Blizzard's look throughout:
--   * the tab (v2, docs/mockups/sleeping-bag-v2.html, its Spec and the stills sleeping-bag-v2-*.png): a campfire banner
--     with the ring, the seven finds as a journey on the left (the Dungeon quests Path view's discs and line, the
--     Firepit under step 3, the bag at the end, the yellow bar on the chosen row, the arrow's pin on the row it guides
--     to), the chosen find's card on the right (the Path view's map snippet with a numbered gold pin, where, the danger
--     facts, the way in, the way there from where you stand, the rewards) or the bag's card (where it is, Rest in it -
--     a secure button laid over the card from UIParent -, Well-Rested, how it works), "Show in the objective tracker"
--     and Guide me. The step is read from the game (quest done / in the log), never ticked by hand.
--   * a tracker block docked under the Library Books block (TrackerDock order: quests, books, bag) or free;
--   * map pins (a Navigation layer: Off / Next step / All steps), the minimap pin (the books' minimap code path) and
--     the "step nearby" alert (the books' nearby check, range and sound);
--   * the one-time discovery tip at the SpookieUI minimap button (UI/Hook.lua), the first time a chain quest is
--     accepted on the account while the tab was never opened;
--   * /spookie bagprobe: read-only facts the build rests on (Well-Rested's aura, the bag's cooldown, the quest flags).
-- The camp tie-in (the "Sleeping Bag ready" row and the Well-Rested count) is in Modules/QoL/Reminders.lua.
-- Never Blizzard's waypoint: Guide me and pin clicks set our own arrow (Navigation.lua), never C_Map.SetUserWaypoint,
-- super-tracking or WorldMapFrame:SetMapID (rulebook 2026-10-07).
-- Settings in the "navigation" module's DB (Navigation.lua defaults): bagTracker, bagTrackerPlace ("dock" / "free"),
-- bagTrackerPoint, bagPins ("off" / "next" / "all"), bagNearby, bagMinimap, bagOpened (the tab was ever opened on this
-- account). Per character nothing: the chain's state comes from the quests.
-- Motion (sleeping-bag-v2 Spec "Motion"; the kit's Animate: Reduce motion and anything in combat the player did not
-- click = the end state): hover fades the blue bar; a choose slides the yellow bar and changes the card (the words
-- cross-fade, the same zone's map pans, the pin drops); a step done (QUEST_TURNED_IN, board open) is one ~420 ms
-- gesture - the disc out, the tick pops, the name greys, the line turns green and grows into the next disc, the glow
-- slides on, the ring sweeps, the bar follows. The tracker changes in place, arrives rising 6 and leaves fading.
-- Nothing on opening the board, switching tabs, combat, the Well-Rested count or the minimap.
-- Performance: no OnUpdate. The state is made again on a chain quest's accept / hand-in / removal and on a change of
-- the bag's count (one pass, next frame): 8 quest flags, the quests in the log, 1 item count.
local _, ns = ...

local Bag = {}
ns.SleepingBag = Bag

local Guard = ns.Guard("sleeping bag")
local Hook = ns.Hook
local Nav = ns.Nav
local Animate, Look = Hook.Animate, Hook.Look
local issecret = issecretvalue or function() return false end

-- Records, never part of a profile or a Reset (as the books' booksOpened / booksTrackerPoint, Core.lua): whether the tab
-- was ever opened on this account, where the tracker was dragged.
if ns.RECORDS then ns.RECORDS.bagOpened, ns.RECORDS.bagTrackerPoint = true, true end

local function Books() return ns.LibraryBooks end
local function Data() return ns.Data and ns.Data.SleepingBag end
local function DB() return ns.GetDB and ns.GetDB("navigation") or {} end
-- In a fight: the lockdown, or from PLAYER_REGEN_DISABLED on (it comes before the lockdown: Rest in it must stay hidden
-- from that event on) until PLAYER_REGEN_ENABLED.
local fighting = false
local function Combat() return (fighting or InCombatLockdown()) and true or false end

-- Blizzard's art (atlas, file fallback) of the tracker, the pins and the list's arrow pin; the tab's own pieces come
-- from the Dungeon quests kit (ns.LFGArt, below).
local ART = {
	disc = "UI-QuestPoi-QuestNumber", discTracked = "UI-QuestPoi-QuestNumber-SuperTracked", outerGlow = "UI-QuestPoi-OuterGlow",
	mapTick = "worldquest-tracker-checkmark", tick = "questlog-icon-checkmark-yellow", tickFile = "Interface\\RaidFrame\\ReadyCheck-Ready",
	pin = "waypoint-mappin-tracked", pinFile = "Interface\\Common\\Indicator-Yellow",
	header = "ui-questtracker-secondary-objective-header",
	collapse = "ui-questtrackerbutton-secondary-collapse", expand = "ui-questtrackerbutton-secondary-expand",
	collapseFile = "Interface\\Buttons\\UI-MinusButton-Up", expandFile = "Interface\\Buttons\\UI-PlusButton-Up",
	FILL = 0.62, -- the disc's art fills this share of its texture (UI-QuestPoi-QuestNumber*)
}
Bag.ART = ART
local MAX_STACKS = 3

-- Colours: Blizzard's font colour globals, the tooltip's light grey line (Hook's), the tracker's inks (LibraryBooks.lua).
local function RGB(color, r, g, b) if type(color) == "table" and type(color.r) == "number" then return { color.r, color.g, color.b } end return { r, g, b } end
local C = {
	GOLD = RGB(NORMAL_FONT_COLOR, 1, 0.82, 0), WHITE = RGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1), GREY = RGB(DISABLED_FONT_COLOR, 0.5, 0.5, 0.5),
	GREEN = RGB(GREEN_FONT_COLOR, 0.1, 1, 0.1), RED = RGB(RED_FONT_COLOR, 1, 0.13, 0.13), LINE = Hook.TIP_LINE,
	TRACK_HEAD = { 0.75, 0.61, 0 }, TRACK_LINE = { 0.8, 0.8, 0.8 }, TAG = { 1, 1, 1, 0.28 },
}
Bag.C = C
local Hex = ns.Hex
local function Paint(fs, c) fs:SetTextColor(c[1], c[2], c[3]) end
local function Font(parent, template, color)
	local text = parent:CreateFontString(nil, "OVERLAY", template)
	if color then Paint(text, color) end
	return text
end
local function Sound(kit) if SOUNDKIT and SOUNDKIT[kit] and PlaySound then PlaySound(SOUNDKIT[kit]) end end
local DOT = " \194\183 "

--------------------------------------------------------------------------------
-- State read from the game
--------------------------------------------------------------------------------

local function Flag(fn, id)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, id)
	if not ok or issecret(value) then return nil end
	return value and true or nil
end

-- Well-Rested on the player, out of combat (auras in combat are an error to tainted code; rulebook section 6): { stacks,
-- left } or nil. Any secret field: nil.
function Bag.WellRested()
	local data = Data()
	if not data or Combat() or not (C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID) then return nil end
	local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, data.aura)
	if not ok or type(aura) ~= "table" then return nil end
	local stacks, expires = aura.applications, aura.expirationTime
	if issecret(stacks) or issecret(expires) then return nil end
	stacks = type(stacks) == "number" and math.max(1, stacks) or 1
	local left = type(expires) == "number" and expires > 0 and math.max(0, expires - GetTime()) or nil
	return { stacks = stacks, left = left }
end

-- The game's answers (what the self-test and the harness fake): side, level, done = { [quest] = true }, inLog, bags,
-- bank (the bag's count in the bags, and in the bank only), rest (Bag.WellRested).
function Bag.Read()
	local data = Data()
	local ctx = { side = ns.MySide(), level = tonumber(UnitLevel("player")) or 1, done = {}, inLog = {}, bags = 0, bank = 0 }
	for _, quest in ipairs(data.quests) do
		ctx.done[quest] = Flag(C_QuestLog.IsQuestFlaggedCompleted, quest)
		ctx.inLog[quest] = Flag(C_QuestLog.IsOnQuest, quest)
	end
	local okBags, bags = pcall(C_Item.GetItemCount, data.item)
	local okAll, all = pcall(C_Item.GetItemCount, data.item, true)
	ctx.bags = okBags and type(bags) == "number" and not issecret(bags) and bags or 0
	ctx.bank = math.max(0, (okAll and type(all) == "number" and not issecret(all) and all or 0) - ctx.bags)
	ctx.rest = Bag.WellRested()
	return ctx
end

-- Copper as plain "1g 2s 3c" text, no coin icons (ns.Money draws the icons).
function Bag.CoinText(copper)
	copper = math.floor(tonumber(copper) or 0)
	return ("%dg %ds %dc"):format(math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

function Bag.Duration(seconds)
	seconds = math.max(0, tonumber(seconds) or 0)
	local h, m = math.floor(seconds / 3600), math.floor((seconds % 3600) / 60)
	if h > 0 then return ("%d h %d min"):format(h, m) end
	return ("%d min"):format(math.max(1, m))
end

function Bag.RestText(rest)
	if not rest then return "Rest in it for up to +3% XP" end
	if rest.left then return ("Well-Rested %d of %d, %s left"):format(rest.stacks, MAX_STACKS, Bag.Duration(rest.left)) end
	return ("Well-Rested %d of %d"):format(rest.stacks, MAX_STACKS)
end

-- The next-step line for a state: { kind, number, item, a (gold), b (the rest, " · ..."), button }.
function Bag.LineFor(s)
	local data = Data()
	local n = s.current
	if n then
		local step = s.steps[n]
		if s.gate then
			return { kind = "gate", number = n, a = ("Starts at level %d"):format(data.level),
				b = DOT .. ("you are %d"):format(s.level) .. DOT .. step.object .. ", " .. step.zone, button = "Guide me" }
		end
		return { kind = "step", number = n, a = ("Step %d: %s"):format(n, step.object), b = DOT .. step.zone .. ", " .. step.place, button = "Guide me" }
	end
	if s.bag == "bags" then return { kind = "rested", item = true, a = "In your bags", b = DOT .. Bag.RestText(s.rest) } end
	if s.bag == "bank" then return { kind = "bank", item = true, a = "In your bank", b = DOT .. "take it out to unroll it" } end
	local v = data.vendor
	return { kind = "lost", item = true, lost = true, a = "Not in your bags or bank",
		b = DOT .. ("%s, %s, sells it again: %s"):format(v.name, v.place, Bag.CoinText(v.cost)), button = "Guide me" }
end

-- Pure: the chain's state from Read's answers. Step 1 is done when its quest is in the log or done; step N when its
-- quest is done; the current step is the first not done (none: finished). Rekindle (the optional Firepit) is "locked"
-- until step 3 is done, then "open", then "done" - never counted in N of 7.
function Bag.State(ctx)
	local data = Data()
	local steps = data.steps[ctx.side] or data.steps.H
	local done, inLog = ctx.done or {}, ctx.inLog or {}
	local s = { steps = steps, side = ctx.side, level = ctx.level or 1, done = {}, count = 0, total = #steps, started = false, rest = ctx.rest }
	for i, step in ipairs(steps) do
		local d = done[step.done] == true or (step.start ~= nil and inLog[step.start] == true)
		s.done[i] = d
		if d then s.count = s.count + 1 end
		if done[step.done] or inLog[step.done] then s.started = true end
	end
	for i = 1, #steps do if not s.done[i] then s.current = i break end end
	s.finished = s.current == nil
	s.gate = s.level < data.level
	local opt = steps[3] and steps[3].optional
	s.optional = (opt and done[opt.quest]) and "done" or (s.done[3] and "open" or "locked")
	s.bag = (ctx.bags or 0) > 0 and "bags" or ((ctx.bank or 0) > 0 and "bank" or "none")
	s.line = Bag.LineFor(s)
	return s
end

local state -- the last Bag.State(Bag.Read()); made again by the event pass
local function Current()
	if not state and Data() then state = Bag.State(Bag.Read()) end
	return state
end
Bag.Current = Current
function Bag.Forget() state = nil end

-- Places for the arrow (Navigation.lua).
function Bag.Place(step)
	local note = step.zone .. ", " .. step.place
	return { mapID = step.uiMap, x = step.x / 100, y = step.y / 100, title = step.object, note = note, where = note }
end
function Bag.VendorPlace()
	local v = Data().vendor
	return { mapID = v.uiMap, x = v.x / 100, y = v.y / 100, title = v.name, note = v.place .. ", sells the Cozy Sleeping Bag", where = v.zone,
		npc = { name = v.name, id = v.npc, role = "Sleeping Bag" } }
end

--------------------------------------------------------------------------------
-- The arrow: a clicked step keeps it until that step is done; Guide me on the line follows the open row
--------------------------------------------------------------------------------

local picked -- the step index the player clicked (a row, a pin, the tracker), or nil: the arrow follows the open row
local Redraw -- below

local function SetTarget(place) if Nav and Nav.SetTarget and place then Nav.SetTarget(place) end end

function Bag.GuideStep(i)
	local s = Current()
	local step = s and s.steps[i]
	if not step then return end
	local was = picked
	picked = i
	SetTarget(Bag.Place(step))
	Redraw({ guideMoved = true, clicked = true, pickedFrom = was })
end

function Bag.GuideCurrent()
	local s = Current()
	if not s then return end
	picked = nil
	if s.current then SetTarget(Bag.Place(s.steps[s.current]))
	elseif s.line.kind == "lost" then SetTarget(Bag.VendorPlace()) end
	Redraw({ guideMoved = true, clicked = true })
end

-- The row the arrow's pin sits on: the clicked step while the arrow still points at it.
function Bag.GuidedRow()
	local s = Current()
	if not (picked and s and s.steps[picked] and Nav and Nav.GetTarget and Nav.SamePlace) then return nil end
	if Nav.SamePlace(Nav.GetTarget(), Bag.Place(s.steps[picked])) then return picked end
	return nil
end
Bag.Picked = function() return picked end
Bag.Pick = function(i) picked = i end

--------------------------------------------------------------------------------
-- Tooltip and menu of a step (board rows, map pins, the tracker)
--------------------------------------------------------------------------------

local function StepTooltip(tip, i, hint)
	local s = Current()
	local step = s and s.steps[i]
	if not step then return end
	tip:AddLine(("%d. %s"):format(i, step.object), 1, 1, 1)
	-- The quest you carry here, by the name the quest log shows (Data/SleepingBag.lua questName).
	if step.questName then tip:AddLine("Quest: " .. step.questName, C.GOLD[1], C.GOLD[2], C.GOLD[3]) end
	tip:AddLine(step.zone .. ", " .. step.place, 1, 1, 1, true)
	tip:AddLine(step.how, C.LINE[1], C.LINE[2], C.LINE[3], true)
	if step.rewardText then tip:AddLine("Reward: " .. step.rewardText, C.GOLD[1], C.GOLD[2], C.GOLD[3], true) end
	if step.optional then
		tip:AddLine(("Optional: %s - %s"):format(step.optional.object, step.optional.what), C.GREY[1], C.GREY[2], C.GREY[3], true)
	end
	tip:AddLine(s.done[i] and "Done" or ("Cozy Sleeping Bag" .. DOT .. "step %d of %d"):format(i, s.total), C.GREY[1], C.GREY[2], C.GREY[3])
	-- The other faction's land, mobs above you: the books' danger words (LibraryBooks.lua P.Danger), as a fact.
	local books = Books()
	local _, words
	if books and books.Danger then _, words = books.Danger(step) end -- its second answer: an "and" chain keeps only the first
	if words then tip:AddLine(words, C.LINE[1], C.LINE[2], C.LINE[3], true) end
	tip:AddLine(hint or "Click: guide me", C.GREEN[1], C.GREEN[2], C.GREEN[3])
end
Bag.StepTooltip = StepTooltip

function Bag.LinkText(i)
	local s = Current()
	local step = s and s.steps[i]
	if not step then return nil end
	return ("Cozy Sleeping Bag step %d: %s, %s %.1f, %.1f"):format(i, step.object, step.zone, step.x, step.y)
end

local function LinkStep(i)
	local text = Bag.LinkText(i)
	if not text then return end
	if not (ChatEdit_InsertLink and ChatEdit_InsertLink(text)) and ChatFrame_OpenChat then ChatFrame_OpenChat(text) end
end

-- "Show on the map": the world map is never opened or switched from addon code (rulebook 2026-10-07: SetMapID tainted
-- the map; opening it from our code would run its data providers under our taint too). The pins are put on (Next step)
-- when they were off, the arrow points at the step, and one line says where it is.
local function ShowOnMap(i)
	local s = Current()
	local step = s and s.steps[i]
	if not step then return end
	if DB().bagPins == "off" or DB().bagPins == nil then ns.SetOption("navigation", "bagPins", "next") end
	Bag.GuideStep(i)
	ns.Print(("Step %d is in %s (%.1f, %.1f): open your map (M) - its pin is there."):format(i, step.zone, step.x, step.y))
end

local function StepMenu(owner, i)
	local s = Current()
	local step = s and s.steps[i]
	if not step then return end
	ns.ContextMenu(owner, function(_, root)
		root:CreateTitle(("%d. %s"):format(i, step.object))
		root:CreateButton("Guide me", function() Bag.GuideStep(i) end)
		root:CreateButton("Show on the map", function() ShowOnMap(i) end)
		root:CreateButton("Link to chat", function() LinkStep(i) end)
	end)
end

--------------------------------------------------------------------------------
-- Numbered discs (the tracker block)
--------------------------------------------------------------------------------

-- A numbered disc: the plain dark disc with a white digit, or the super-tracked one with a dark digit. size: the disc.
local function Disc(parent, size)
	local d = CreateFrame("Frame", nil, parent)
	d:SetSize(size, size)
	local art = size / ART.FILL
	d.plain = d:CreateTexture(nil, "ARTWORK")
	d.plain:SetSize(art, art)
	d.plain:SetPoint("CENTER")
	if not Look(d.plain, ART.disc) then d.plain:SetColorTexture(0.08, 0.07, 0.06, 0.9) end
	d.tracked = d:CreateTexture(nil, "ARTWORK", nil, 1)
	d.tracked:SetSize(art, art)
	d.tracked:SetPoint("CENTER")
	if not Look(d.tracked, ART.discTracked) then d.tracked:SetColorTexture(1, 0.82, 0, 0.9) end
	d.digit = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	d.digit:SetPoint("CENTER", 0.5, 0)
	return d
end

local function SetDisc(d, n, tracked)
	d.digit:SetFontObject(tracked and "GameFontBlackSmall" or "GameFontHighlightSmall")
	d.digit:SetText(tostring(n))
	d.plain:SetAlpha(tracked and 0 or 1)
	d.tracked:SetAlpha(tracked and 1 or 0)
	d.isTracked = tracked and true or false
end

--------------------------------------------------------------------------------
-- The tab (v2, docs/mockups/sleeping-bag-v2.html, its Spec and the stills sleeping-bag-v2-*.png beside it): inside the
-- Library Books board's content (632 x 502), in the materials of the Dungeon quests Path view and the Group Finder: a
-- campfire banner with the ring, the seven finds as a framed journey on the left (quest discs on a line, the Firepit
-- under step 3, the bag at the end), the chosen find's card on the right (its map, where and how, the way there from
-- where you stand, what you get) or the bag's card. Built from the kit of DungeonsFinder*.lua (ns.DungeonFinderKit, its
-- art ns.LFGArt and the Path view's map snippet), read lazily in BuildView.
--------------------------------------------------------------------------------

local view
local K, A, Path -- the Dungeon quests kit, its art, the Path view (BuildView)

-- In the content's units (Spec "Layout"). Rows top down: step i at RowY(i), the Firepit after step 3, a rule, the bag.
-- The banner starts at 60, right of the window's portrait and its "i", as the Books tab's goal does (LibraryBooks.lua):
-- from 4 it lay over the portrait's ring (report 20261013-184938).
local L = {
	BANNER = { 60, 4, 568, 80 }, LIST = { 4, 90, 288, 372 }, CARD = { 298, 90, 330, 372 },
	ROW = 40, FIRE = 24, NODE_X = 24, TEXT_X = 46, BAG_H = 46, DISC = 26, GLOW = 58, KEY = 22,
	MAP_W = 322, MAP_H = 120, GUIDE_W = 150, REST_W = 120,
}
local function RowY(i) return 4 + (i - 1) * L.ROW + (i > 3 and L.FIRE or 0) end
L.FIRE_Y = 4 + 3 * L.ROW
L.RULE_Y = RowY(7) + L.ROW + 2
L.BAG_Y = L.RULE_Y + 8
Bag.LAYOUT, Bag.RowY = L, RowY
local function SelY(key) return key == "bag" and L.BAG_Y or key == "fire" and L.FIRE_Y or RowY(key) end
local function SelH(key) return key == "bag" and L.BAG_H or key == "fire" and L.FIRE or L.ROW end

-- Inks of the mockup: Blizzard's NORMAL / HIGHLIGHT / DISABLED, white at 0.88 for second lines, the tooltip grey,
-- the dark green of "done", yellow for the level gate.
local INK = { HI = { 1, 1, 1, 0.88 }, SOFT = { 0.62, 0.62, 0.62 }, DONE = { 0.25, 0.75, 0.25 }, YELLOW = { 1, 1, 0 } }
Bag.INK = INK
-- The line between the discs (PathLine.png): green up to the last done step, gold into the current one, white after.
local LINE_DONE, LINE_NOW, LINE_LATER = { 0.25, 0.75, 0.25, 0.8 }, { 1, 0.82, 0, 0.85 }, { 1, 1, 1, 0.28 }
local DOT2 = DOT -- " · " between facts on one line
local QUEST_NAME_FRAME = "Interface\\QuestFrame\\UI-QuestItemNameFrame" -- file 136796, LargeItemButtonTemplate's plate
local AURA_ICON = "Interface\\Icons\\INV_Drink_15"
-- The two pieces the Path view does not draw (Spec: probe, with the fallback named): the warband camp's campfire
-- painting (atlas 3087; without it the stone alone) and the rested part of the XP bar (else the XP bar's file in its
-- rested blue).
local PAINTING = { { atlas = "campcollection-bg-image1" }, { atlas = "campcollection-bg-image1-2x" } }
local RESTED_FILL = { { atlas = "UI-HUD-ExperienceBar-Fill-Rested" }, { file = "Interface\\TargetingFrame\\UI-StatusBar", color = { 0.1, 0.45, 0.91, 1 } } }
local GOLD_BORDER = { { atlas = "loottoast-itemborder-gold" }, { file = "Interface\\Common\\WhiteIconFrame", color = { 1, 0.82, 0, 1 } } }
Bag.PROBE_ART = { painting = PAINTING[1].atlas, rested = RESTED_FILL[1].atlas }

local function Thousands(n)
	local text = tostring(math.floor(tonumber(n) or 0))
	local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

local function Ink(fs, c, a) fs:SetTextColor(c[1], c[2], c[3], a or c[4] or 1) end

--------------------------------------------------------------------------------
-- Items: asked for once (rulebook "Ask for data once"), redrawn in place when they arrive
--------------------------------------------------------------------------------

local asked = {}
local function Facts(id)
	local name, link, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id)
	if issecret(name) then name = nil end
	if not icon and C_Item.GetItemIconByID then
		local ok, instant = pcall(C_Item.GetItemIconByID, id)
		if ok then icon = instant end
	end
	if name == nil and not asked[id] then
		asked[id] = true
		if C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
	end
	if type(quality) ~= "number" or issecret(quality) then quality = nil end
	return { name = name, link = link, quality = quality, icon = icon, loaded = name ~= nil }
end
Bag.ItemFacts = Facts

local function QualityInk(quality) return { A.QualityColor(quality or 1) } end

-- An item icon inside its border (Spec "Item icons (all)"), as Blizzard's item buttons: a black square the border's
-- size, the icon 2 in on every side with its baked edge cut (SetTexCoord 0.08-0.92) on ARTWORK, the border above it
-- on OVERLAY - the quality border, or the loot toast's gold frame for the bag. Real colours always, owned or not; the
-- tick (worldquest-tracker-checkmark, 42 % of it, 1-unit black shadow) at its bottom-right when you have it. While the
-- client has not answered: the white border at 0.35 and the Path view's spinner when there is no icon yet.
local ICON_CROP = { 0.08, 0.92, 0.08, 0.92 }
local function SlotEnter(self)
	if not self.itemID then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(self.itemID)
	if self.extraTip then GameTooltip:AddLine(self.extraTip, A.GREY[1], A.GREY[2], A.GREY[3], true) end
	GameTooltip:Show()
end
local function SlotClick(self)
	if not self.itemID then return end
	if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
		local _, link = C_Item.GetItemInfo(self.itemID)
		if link then ChatEdit_InsertLink(link) end
	end
end

local function NewSlot(parent, size)
	local slot = CreateFrame("Button", nil, parent)
	slot:SetSize(size, size)
	slot.size = size
	slot.bg = slot:CreateTexture(nil, "BACKGROUND")
	slot.bg:SetAllPoints()
	slot.bg:SetColorTexture(0, 0, 0, 1)
	slot.icon = slot:CreateTexture(nil, "ARTWORK")
	slot.icon:SetPoint("TOPLEFT", 2, -2)
	slot.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	slot.icon:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
	slot.border = slot:CreateTexture(nil, "OVERLAY")
	slot.border:SetAllPoints()
	-- The gold frame's art has a wide transparent margin: drawn 1.45 times the square, centred on it.
	slot.goldBorder = slot:CreateTexture(nil, "OVERLAY")
	slot.goldBorder:SetSize(size * 1.45, size * 1.45)
	slot.goldBorder:SetPoint("CENTER")
	A.Set(slot.goldBorder, nil, GOLD_BORDER)
	slot.goldBorder:Hide()
	local k = math.max(11, math.floor(size * 0.42 + 0.5))
	slot.tickShadow = slot:CreateTexture(nil, "OVERLAY", nil, 1)
	slot.tick = slot:CreateTexture(nil, "OVERLAY", nil, 2)
	for i, t in ipairs({ slot.tickShadow, slot.tick }) do
		A.Set(t, "check")
		t:SetSize(k, math.floor(k * 0.875 + 0.5))
		local shift = i == 1 and 1 or 0
		t:SetPoint("TOPLEFT", size - k * 0.8 + shift, -(size - k * 0.75) - shift)
		t:Hide()
	end
	slot.tickShadow:SetVertexColor(0, 0, 0, 1)
	slot.spinner = slot:CreateTexture(nil, "OVERLAY", nil, 3)
	slot.spinner:SetSize(math.min(20, size - 6), math.min(20, size - 6))
	slot.spinner:SetPoint("CENTER")
	A.Set(slot.spinner, "spinner")
	slot.spinner:SetVertexColor(A.GOLD[1], A.GOLD[2], A.GOLD[3], 1)
	slot.spinner:Hide()
	local group = slot.spinner.CreateAnimationGroup and slot.spinner:CreateAnimationGroup()
	if group then
		local turn = group:CreateAnimation("Rotation")
		if turn then
			turn:SetDegrees(-360)
			turn:SetDuration(1.2)
			if turn.SetOrigin then turn:SetOrigin("CENTER", 0, 0) end
		end
		group:SetLooping("REPEAT")
		slot.spin = group
	end
	slot:SetScript("OnEnter", SlotEnter)
	slot:SetScript("OnLeave", A.HideTip)
	slot:SetScript("OnClick", SlotClick)
	return slot
end

-- An item on a slot; got: the corner tick. Returns the item's facts.
local function SetSlot(slot, id, got)
	slot.itemID = id
	local facts = Facts(id)
	if not facts.loaded and view and view.watch then view.watch:Wait(id) end
	slot.icon:SetTexture(facts.icon or A.UNKNOWN_ICON)
	slot.icon:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
	slot.icon:SetDesaturated(false)
	slot.icon:SetVertexColor(1, 1, 1, 1)
	slot.icon:SetAlpha(1)
	local gold = id == Data().item
	slot.goldBorder:SetShown(gold)
	slot.border:SetShown(not gold)
	if not gold then
		local q = facts.quality or 1
		if facts.loaded and q >= 2 and q <= 4 then A.SetBorder(slot, "border" .. q)
		else
			A.SetBorder(slot, "border1")
			if facts.loaded and q ~= 1 then slot.border:SetVertexColor(A.QualityColor(q)) end
		end
		slot.border:SetAlpha(facts.loaded and 1 or 0.35)
	end
	local spinning = not facts.loaded and not facts.icon
	slot.spinner:SetShown(spinning)
	if slot.spin then
		if spinning and not (ns.Motion and ns.Motion.reduced) then if not slot.spin:IsPlaying() then slot.spin:Play() end else slot.spin:Stop() end
	end
	slot.tick:SetShown(got and true or false)
	slot.tickShadow:SetShown(got and true or false)
	slot.got = got and true or false
	return facts
end

-- A reward button, LargeItemButtonTemplate's look (147 x 41): the icon 39 in its border, the quest frame's name plate
-- behind it, the name in its quality colour (two lines when it has no second line), the second line grey.
local function NewReward(parent)
	local b = CreateFrame("Frame", nil, parent)
	b:SetSize(147, 41)
	b.plate = b:CreateTexture(nil, "BACKGROUND")
	b.plate:SetTexture(QUEST_NAME_FRAME)
	b.plate:SetSize(128, 64)
	b.plate:SetPoint("TOPLEFT", 29, 11.5)
	b.slot = NewSlot(b, 39)
	b.slot:SetPoint("TOPLEFT", 0, -1)
	b.name = A.Font(b, "ARTWORK", "GameFontNormal", 12)
	b.name:SetWidth(98)
	b.sub = A.Font(b, "ARTWORK", "GameFontHighlightSmall", 11)
	b.sub:SetPoint("TOPLEFT", 44, -24)
	b.sub:SetWidth(98)
	Ink(b.sub, INK.SOFT)
	return b
end

local function SetReward(b, id, got)
	local facts = SetSlot(b.slot, id, got)
	local note = Data().notes and Data().notes[id]
	b.name:SetText(facts.name or "")
	if id == Data().item then Ink(b.name, QualityInk(facts.quality or 3)) else Ink(b.name, QualityInk(facts.quality)) end
	b.sub:SetText(note or "")
	b.sub:SetShown(note ~= nil)
	b.name:ClearAllPoints()
	local long = not note and A.TextWidth(b.name) > 98
	b.name:SetWordWrap(long)
	if b.name.SetMaxLines then b.name:SetMaxLines(long and 2 or 1) end
	b.name:SetPoint("TOPLEFT", 44, -((note or long) and 8 or 15))
	b.itemID = id
	b:Show()
end

-- A section head: the label in gold, a grey note after it, the Listing rule to the right edge (Spec: "Getting there",
-- "Rewards", "Well-Rested", "How it works", "From the chain").
local function NewSection(parent, y, width)
	local s = { y = y, width = width }
	s.label = A.Font(parent, "ARTWORK", "GameFontNormal", 12)
	s.label:SetPoint("TOPLEFT", 8, -y)
	s.note = A.Font(parent, "ARTWORK", "GameFontHighlightSmall", 11)
	Ink(s.note, INK.SOFT)
	s.rule = A.Rule(parent, "ARTWORK", 7)
	s.rule:SetAlpha(0.7)
	return s
end
local function SetSection(s, label, note)
	s.label:SetText(label)
	s.note:SetText(note or "")
	local x = 8 + A.TextWidth(s.label) + 6
	s.note:ClearAllPoints()
	s.note:SetPoint("TOPLEFT", x, -(s.y + 1))
	if note and note ~= "" then x = x + A.TextWidth(s.note) + 8 end
	s.rule:ClearAllPoints()
	s.rule:SetPoint("TOPLEFT", x, -(s.y + 3))
	s.rule:SetWidth(math.max(10, s.width - x - 6))
end

--------------------------------------------------------------------------------
-- What the card says
--------------------------------------------------------------------------------

-- The danger facts of a step against your level (Books.Danger's facts, as facts, never red - 0.77.2), only the ones
-- that change what you do (report 20261013-185141: "..."): "Mobs up to 3 levels above
-- you" / "Alliance land"; "" when neither (the line is left out). The zone's range alone and "contested" went.
function Bag.DangerText(step, level, side)
	local words = {}
	local hi = tonumber(tostring(step.level or ""):match("^%d+%-(%d+)$"))
	local d = hi and hi - (tonumber(level) or 1) or 0
	if d > 0 then words[1] = ("Mobs up to %d level%s above you"):format(d, d == 1 and "" or "s") end
	local enemy = side == "A" and "Horde" or "Alliance"
	if step.territory == enemy then words[#words + 1] = enemy .. " land" end
	return table.concat(words, DOT2)
end

-- The Firepit as a stop of its own (the card, the arrow).
function Bag.FirePlace()
	local s = Current()
	local step = s and s.steps[3]
	local opt = step and step.optional
	if not opt then return nil end
	local note = (opt.zone or step.zone) .. ", " .. (opt.place or "beside the Pocket Litter")
	return { mapID = opt.uiMap, x = opt.x / 100, y = opt.y / 100, title = opt.object, note = note, where = note }
end

-- The bag's cooldown: seconds left, or nil when it is ready (secret: nil).
function Bag.Cooldown()
	local ok, start, duration = pcall(C_Container.GetItemCooldown, Data().item)
	if not ok or issecret(start) or issecret(duration) or type(start) ~= "number" or type(duration) ~= "number" then return nil, nil, nil end
	if start <= 0 or duration <= 1.5 then return nil, nil, nil end
	local left = start + duration - (tonumber(GetTime()) or 0)
	if left <= 0 then return nil, nil, nil end
	return left, start, duration
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local RowEnter, RowLeave, RowClick, FireEnter, BagRowEnter -- below

local function NewStepRow(list, i)
	local row = CreateFrame("Button", nil, list.clip)
	row:SetSize(L.LIST[3], L.ROW)
	row:SetPoint("TOPLEFT", 0, -RowY(i))
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.index, row.key = i, i
	row.hover = A.Texture(row, "BACKGROUND", "barBlue")
	row.hover:SetBlendMode("ADD")
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.disc = A.Texture(row, "ARTWORK", "poi")
	row.disc:SetSize(L.DISC, L.DISC)
	row.disc:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.ROW / 2)
	row.super = A.Texture(row, "ARTWORK", "poiSuper", 1)
	row.super:SetSize(L.DISC, L.DISC)
	row.super:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.ROW / 2)
	row.digit = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.digit:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X + 0.5, -L.ROW / 2)
	row.check = A.Texture(row, "OVERLAY", "check")
	row.check:SetSize(16, 14)
	row.check:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.ROW / 2)
	row.name = A.Font(row, "ARTWORK", "GameFontHighlight", 13)
	row.name:SetPoint("TOPLEFT", L.TEXT_X, -7)
	row.zone = A.Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.zone:SetPoint("TOPLEFT", L.TEXT_X, -24)
	row.zone:SetWidth(170)
	row.keySlot = NewSlot(row, L.KEY)
	row.keySlot:SetPoint("TOPLEFT", L.LIST[3] - 34, -9)
	row.keySlot:Hide()
	row.pin = row:CreateTexture(nil, "OVERLAY")
	row.pin:SetSize(16, 16)
	Look(row.pin, ART.pin, ART.pinFile)
	row.pin:Hide()
	row:SetScript("OnEnter", function(self) RowEnter(self) end)
	row:SetScript("OnLeave", function(self) RowLeave(self) end)
	row:SetScript("OnClick", Guard(function(self, button) RowClick(self, button) end))
	return row
end

-- The Firepit, 24 high under step 3: the in-game state tag "Optional", "Firepit" and what to do, a dot on the line.
local function NewFireRow(list)
	local row = CreateFrame("Button", nil, list.clip)
	row:SetSize(L.LIST[3], L.FIRE)
	row:SetPoint("TOPLEFT", 0, -L.FIRE_Y)
	row:RegisterForClicks("LeftButtonUp")
	row.key = "fire"
	row.hover = A.Texture(row, "BACKGROUND", "barBlue")
	row.hover:SetBlendMode("ADD")
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	local tag = CreateFrame("Frame", nil, row)
	tag:SetSize(50, 14)
	tag:SetPoint("TOPLEFT", L.TEXT_X, -5)
	tag.lines = {}
	for k = 1, 4 do
		local l = tag:CreateTexture(nil, "BORDER")
		l:SetColorTexture(C.TAG[1], C.TAG[2], C.TAG[3], C.TAG[4])
		tag.lines[k] = l
	end
	tag.lines[1]:SetPoint("TOPLEFT") tag.lines[1]:SetPoint("TOPRIGHT") tag.lines[1]:SetHeight(1)
	tag.lines[2]:SetPoint("BOTTOMLEFT") tag.lines[2]:SetPoint("BOTTOMRIGHT") tag.lines[2]:SetHeight(1)
	tag.lines[3]:SetPoint("TOPLEFT") tag.lines[3]:SetPoint("BOTTOMLEFT") tag.lines[3]:SetWidth(1)
	tag.lines[4]:SetPoint("TOPRIGHT") tag.lines[4]:SetPoint("BOTTOMRIGHT") tag.lines[4]:SetWidth(1)
	tag.text = A.Font(tag, "ARTWORK", "GameFontDisableSmall", 11)
	tag.text:SetPoint("CENTER", 0, 0)
	tag.text:SetJustifyH("CENTER")
	tag.text:SetText("Optional")
	row.tag = tag
	row.name = A.Font(row, "ARTWORK", "GameFontNormal", 12)
	row.name:SetPoint("TOPLEFT", L.TEXT_X + 58, -6)
	row.what = A.Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.what:SetPoint("LEFT", row.name, "RIGHT", 0, 0)
	row.what:SetWidth(L.LIST[3] - 4 - (L.TEXT_X + 58 + 40))
	row.what.cutWithTip = true -- the row's tooltip says it all
	row.dot = row:CreateTexture(nil, "ARTWORK")
	row.dot:SetTexture(A.MASK)
	row.dot:SetSize(6, 6)
	row.dot:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.FIRE / 2)
	row.check = A.Texture(row, "OVERLAY", "check")
	row.check:SetSize(14, 12)
	row.check:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.FIRE / 2)
	row.check:SetAlpha(0.8)
	row:SetScript("OnEnter", function(self) A.HoverFade(self, self.hover, true, 0.35) FireEnter(self) end)
	row:SetScript("OnLeave", function(self) A.HoverFade(self, self.hover, false) GameTooltip:Hide() end)
	row:SetScript("OnClick", Guard(function() GameTooltip:Hide() Bag.Choose("fire", true) end))
	return row
end

-- The bag at the end of the list: Legacy's reward frame round it (lit once it is yours), its name and where it is.
local function NewBagRow(list)
	local row = CreateFrame("Button", nil, list.clip)
	row:SetSize(L.LIST[3], L.BAG_H)
	row:SetPoint("TOPLEFT", 0, -L.BAG_Y)
	row:RegisterForClicks("LeftButtonUp")
	row.key = "bag"
	row.hover = A.Texture(row, "BACKGROUND", "barBlue")
	row.hover:SetBlendMode("ADD")
	row.hover:SetAllPoints()
	row.hover:SetAlpha(0)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(28, 28)
	row.icon:SetPoint("CENTER", row, "TOPLEFT", L.NODE_X, -L.BAG_H / 2)
	row.icon:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
	if row.CreateMaskTexture then
		local mask = row:CreateMaskTexture()
		mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(row.icon)
		if row.icon.AddMaskTexture then row.icon:AddMaskTexture(mask) end
		row.mask = mask
	end
	row.frameOff = A.Texture(row, "OVERLAY", "rewardFrameOff")
	row.frameOff:SetSize(42, 42)
	row.frameOff:SetPoint("CENTER", row.icon, "CENTER")
	row.frameOn = A.Texture(row, "OVERLAY", "rewardFrame", 1)
	row.frameOn:SetSize(42, 42)
	row.frameOn:SetPoint("CENTER", row.icon, "CENTER")
	row.name = A.Font(row, "ARTWORK", "GameFontNormal", 13)
	row.name:SetPoint("TOPLEFT", L.TEXT_X + 4, -10)
	row.name:SetWidth(200)
	row.sub = A.Font(row, "ARTWORK", "GameFontHighlightSmall", 11)
	row.sub:SetPoint("TOPLEFT", L.TEXT_X + 4, -27)
	row.sub:SetWidth(200)
	row:SetScript("OnEnter", function(self) A.HoverFade(self, self.hover, true, 0.35) BagRowEnter(self) end)
	row:SetScript("OnLeave", function(self) A.HoverFade(self, self.hover, false) GameTooltip:Hide() end)
	row:SetScript("OnClick", Guard(function() GameTooltip:Hide() Bag.Choose("bag", true) end))
	return row
end

local function BuildBanner(v)
	local x, y, w, h = unpack(L.BANNER)
	local b = CreateFrame("Frame", nil, v)
	b:SetPoint("TOPLEFT", x, -y)
	b:SetSize(w, h)
	b:SetClipsChildren(true)
	b.stone = A.Texture(b, "BACKGROUND", "stone")
	b.stone:SetAllPoints()
	-- The campfire painting, 320 x 74 at the right, cut to its fire; its left 120 a second texture fading in.
	local u0, u1, v0, v1 = 0.04, 0.78, 0.46, 0.70
	local uMid = u0 + (u1 - u0) * 120 / 320
	b.paintFade = b:CreateTexture(nil, "BORDER")
	b.paintFade:SetSize(120, h - 6)
	b.paintFade:SetPoint("TOPRIGHT", -(3 + 200), -3)
	b.paint = b:CreateTexture(nil, "BORDER")
	b.paint:SetSize(200, h - 6)
	b.paint:SetPoint("TOPRIGHT", -3, -3)
	b.paintSource = A.Set(b.paint, "painting", PAINTING, { uMid, u1, v0, v1 })
	A.Set(b.paintFade, "painting", PAINTING, { u0, uMid, v0, v1 })
	local painted = b.paintSource ~= "none"
	b.paint:SetShown(painted)
	b.paintFade:SetShown(painted)
	if painted and b.paintFade.SetGradient and CreateColor then
		pcall(b.paintFade.SetGradient, b.paintFade, "HORIZONTAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 1))
	end
	b.icon = NewSlot(b, 40)
	b.icon:SetPoint("TOPLEFT", 56, -18)
	b.name = A.Font(b, "ARTWORK", "GameFontNormalLarge", 18)
	b.name:SetPoint("TOPLEFT", 110, -14)
	b.name:SetText("Cozy Sleeping Bag")
	b.line1 = A.Font(b, "ARTWORK", "GameFontHighlightSmall", 11)
	b.line1:SetPoint("TOPLEFT", 110, -40)
	b.line1:SetWidth(440)
	b.line2 = A.Font(b, "ARTWORK", "GameFontHighlightSmall", 11)
	b.line2:SetPoint("TOPLEFT", 110, -56)
	b.line2:SetWidth(440)
	b.ring = K.NewRing(b)
	b.ring:ClearAllPoints()
	b.ring:SetPoint("TOPRIGHT", -10, -12)
	b.edges = A.InsetEdges(b, b.ring)
	return b
end

local function BuildList(v)
	local x, y, w, h = unpack(L.LIST)
	local list = CreateFrame("Frame", nil, v)
	list:SetPoint("TOPLEFT", x, -y)
	list:SetSize(w, h)
	list.bg = A.InsetBackground(list, w, h)
	local clip = CreateFrame("Frame", nil, list)
	clip:SetAllPoints()
	clip:SetSize(w, h)
	clip:SetClipsChildren(true)
	clip:SetFrameLevel(list:GetFrameLevel() + 1)
	list.clip = clip
	-- The line between the discs, under the chosen bar, under the rows.
	list.lines = {}
	for i = 1, 6 do list.lines[i] = clip:CreateTexture(nil, "BORDER") end
	list.grow = clip:CreateTexture(nil, "BORDER", nil, 1) -- the segment that grows into the next step (the hand-in)
	list.grow:Hide()
	list.sel = A.Texture(clip, "ARTWORK", "barYellow")
	list.sel:SetBlendMode("ADD")
	list.sel:SetAlpha(0.5)
	list.sel:SetWidth(w)
	list.glow = A.Texture(clip, "ARTWORK", "poiGlow", 2)
	list.glow:SetBlendMode("ADD")
	list.glow:SetSize(L.GLOW, L.GLOW)
	list.glow:SetAlpha(0.85)
	list.glow:Hide()
	list.rows = {}
	for i = 1, 7 do list.rows[i] = NewStepRow(list, i) end
	list.fire = NewFireRow(list)
	list.rule = A.Rule(clip, "ARTWORK", 7)
	list.rule:SetPoint("TOPLEFT", 8, -L.RULE_Y)
	list.rule:SetWidth(w - 16)
	list.rule:SetAlpha(0.8)
	list.bagRow = NewBagRow(list)
	list.edges = A.InsetEdges(list, clip)
	return list
end

local function BuildStepBody(card)
	local w = L.CARD[3]
	local body = CreateFrame("Frame", nil, card)
	body:SetAllPoints()
	body:SetSize(w, L.CARD[4])
	body.map = Path.NewMapSnippet(body, L.MAP_W, L.MAP_H)
	body.map:SetPoint("TOPLEFT", 4, -4)
	-- A click on the map: the arrow to this stop (its pin on the row), as Guide me.
	body.map:SetScript("OnClick", Guard(function() Bag.GuideChosen() end))
	-- Everything but the map cross-fades on a choose (Spec "Motion").
	local words = CreateFrame("Frame", nil, body)
	words:SetAllPoints()
	words:SetSize(w, L.CARD[4])
	words:SetFrameLevel(body.map:GetFrameLevel() + 6)
	body.words = words
	body.title = A.Font(words, "ARTWORK", "GameFontNormal", 15)
	body.title:SetPoint("TOPLEFT", 8, -133)
	body.title:SetWidth(230)
	body.coords = A.Font(words, "ARTWORK", "GameFontDisableSmall", 11)
	body.coords:SetPoint("TOPLEFT", w - 98, -136)
	body.coords:SetWidth(90)
	body.coords:SetJustifyH("RIGHT")
	body.rule = A.Rule(words, "ARTWORK", 7)
	body.rule:SetPoint("TOPLEFT", 4, -153)
	body.rule:SetWidth(w - 8)
	body.rule:SetAlpha(0.8)
	body.where = A.Font(words, "ARTWORK", "GameFontHighlight", 12)
	body.where:SetPoint("TOPLEFT", 8, -165)
	body.where:SetWidth(w - 16)
	body.where.cutWithTip = true -- the whole place in the row's and the map's tooltip
	body.danger = A.Font(words, "ARTWORK", "GameFontHighlightSmall", 11)
	body.danger:SetPoint("TOPLEFT", 8, -182)
	body.danger:SetWidth(w - 16)
	body.how = A.Font(words, "ARTWORK", "GameFontHighlightSmall", 11)
	body.how:SetPoint("TOPLEFT", 8, -199)
	body.how:SetWidth(w - 16)
	body.how:SetWordWrap(true)
	body.how:SetJustifyV("TOP")
	if body.how.SetMaxLines then body.how:SetMaxLines(3) end
	Ink(body.how, INK.HI)
	-- No "Getting there" (report 20261013-185141): Guide me and the arrow plan the way; the section showed the route
	-- planner's own leg names ("...", "+7 more"). The rewards take its place.
	body.rewardsHead = NewSection(words, 248, w)
	body.rewards = { NewReward(words), NewReward(words) }
	body.rewards[1]:SetPoint("TOPLEFT", 8, -264)
	body.rewards[2]:SetPoint("TOPLEFT", 168, -264)
	-- "4 more": the rest in its tooltip (the choices as "Choose one: ...").
	local extra = CreateFrame("Frame", nil, words)
	extra:SetSize(120, 16)
	extra:EnableMouse(true)
	extra:SetScript("OnEnter", function(self)
		if not self.lines then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText("Rewards", A.GOLD[1], A.GOLD[2], A.GOLD[3])
		for _, line in ipairs(self.lines) do GameTooltip:AddLine(line, 1, 1, 1, true) end
		GameTooltip:Show()
	end)
	extra:SetScript("OnLeave", A.HideTip)
	body.extra = extra
	body.none = A.Font(words, "ARTWORK", "GameFontHighlight", 12)
	body.none:SetPoint("TOPLEFT", 8, -272)
	body.none:SetText("No items at this step.")
	Ink(body.none, INK.HI)
	-- Step 1: the quest you start there.
	body.startMark = A.Texture(words, "ARTWORK", "questNormal")
	body.startMark:SetSize(32, 32)
	body.startMark:SetPoint("TOPLEFT", 2, -262)
	body.startName = A.Font(words, "ARTWORK", "GameFontNormal", 12)
	body.startName:SetPoint("TOPLEFT", 34, -268)
	body.startName:SetWidth(w - 44)
	body.startLine = A.Font(words, "ARTWORK", "GameFontHighlightSmall", 11)
	body.startLine:SetPoint("TOPLEFT", 34, -284)
	body.startLine:SetWidth(w - 44)
	body.startLine:SetText("Hand it in at step 2")
	Ink(body.startLine, INK.SOFT)
	return body
end

local function BuildBagBody(card)
	local w = L.CARD[3]
	local body = CreateFrame("Frame", nil, card)
	body:SetAllPoints()
	body:SetSize(w, L.CARD[4])
	-- The plate: the campfire painting at 0.55 under a black fade, in InsetFrame's edges.
	local plate = CreateFrame("Frame", nil, body)
	plate:SetPoint("TOPLEFT", 4, -4)
	plate:SetSize(w - 8, 104)
	plate:SetClipsChildren(true)
	plate.paint = plate:CreateTexture(nil, "BACKGROUND")
	plate.paint:SetAllPoints()
	plate.source = A.Set(plate.paint, "painting", PAINTING, { 0.056, 0.95, 0.515, 0.873 })
	plate.paint:SetAlpha(0.55)
	plate.paint:SetShown(plate.source ~= "none")
	plate.shade = plate:CreateTexture(nil, "BORDER")
	plate.shade:SetAllPoints()
	A.Gradient(plate.shade, "HORIZONTAL", 0, 0, 0, 0.75, 0.25)
	plate.edges = A.InsetEdges(plate)
	body.plate = plate
	local top = CreateFrame("Frame", nil, body)
	top:SetAllPoints()
	top:SetFrameLevel(plate:GetFrameLevel() + 4)
	body.top = top
	body.icon = NewSlot(top, 48)
	body.icon:SetPoint("TOPLEFT", 18, -18)
	local okCd, cd = pcall(CreateFrame, "Cooldown", nil, body.icon, "CooldownFrameTemplate")
	if okCd and type(cd) == "table" then
		cd:SetPoint("TOPLEFT", 2, -2)
		cd:SetPoint("BOTTOMRIGHT", -2, 2)
		body.cooldown = cd
	end
	body.name = A.Font(top, "ARTWORK", "GameFontNormal", 15)
	body.name:SetPoint("TOPLEFT", 80, -20)
	body.name:SetWidth(236)
	body.name:SetText("Cozy Sleeping Bag")
	body.where = A.Font(top, "ARTWORK", "GameFontHighlight", 12)
	body.where:SetPoint("TOPLEFT", 80, -40)
	body.where:SetWidth(236)
	body.state = A.Font(top, "ARTWORK", "GameFontHighlightSmall", 11)
	body.state:SetPoint("TOPLEFT", 80, -57)
	body.state:SetWidth(236)
	-- Rest in it: a plain disabled red button for the off states; the live one is our secure button laid over this
	-- slot by screen position (PlaceRest), never anchored to the board.
	body.restOff = A.RedButton(top, "Rest in it", L.REST_W)
	body.restOff:SetPoint("TOPLEFT", 80, -76)
	body.restOff:SetEnabled(false)
	body.restOff:EnableMouse(false)
	-- Well-Rested: the buff as the buff bar draws it and the rested bar in three parts.
	body.rested = NewSection(top, 118, w)
	body.aura = CreateFrame("Frame", nil, top)
	body.aura:SetSize(30, 30)
	body.aura:SetPoint("TOPLEFT", 10, -140)
	body.aura.bg = body.aura:CreateTexture(nil, "BACKGROUND")
	body.aura.bg:SetAllPoints()
	body.aura.bg:SetColorTexture(0, 0, 0, 1)
	body.aura.icon = body.aura:CreateTexture(nil, "ARTWORK")
	body.aura.icon:SetPoint("TOPLEFT", 1, -1)
	body.aura.icon:SetPoint("BOTTOMRIGHT", -1, 1)
	body.aura.icon:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
	body.aura.count = body.aura:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	body.aura.count:SetPoint("BOTTOMRIGHT", -1, 1)
	body.bars = {}
	for i = 1, 3 do
		local bar = CreateFrame("Frame", nil, top)
		bar:SetSize(54, 9)
		bar:SetPoint("TOPLEFT", 50 + (i - 1) * 58, -142)
		bar.edge = bar:CreateTexture(nil, "BACKGROUND")
		bar.edge:SetPoint("TOPLEFT", -1, 1)
		bar.edge:SetPoint("BOTTOMRIGHT", 1, -1)
		bar.edge:SetColorTexture(0, 0, 0, 1)
		bar.bg = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
		bar.bg:SetAllPoints()
		bar.bg:SetColorTexture(0, 0, 0, 0.7)
		bar.fill = bar:CreateTexture(nil, "ARTWORK")
		bar.fill:SetPoint("TOPLEFT", 1, -1)
		bar.fill:SetPoint("BOTTOMRIGHT", -1, 1)
		bar.fillSource = A.Set(bar.fill, "restedFill", RESTED_FILL)
		body.bars[i] = bar
	end
	body.restLine = A.Font(top, "ARTWORK", "GameFontHighlightSmall", 11)
	body.restLine:SetPoint("TOPLEFT", 50, -158)
	body.restLine:SetWidth(w - 60)
	Ink(body.restLine, INK.HI)
	-- How it works: facts, the label in a gold column, the value white.
	body.howHead = NewSection(top, 188, w)
	body.howRows = {}
	for i = 1, 4 do
		local yy = 208 + (i - 1) * 20
		local label = A.Font(top, "ARTWORK", "GameFontNormal", 12)
		label:SetPoint("TOPLEFT", 8, -yy)
		label:SetWidth(58)
		local value = A.Font(top, "ARTWORK", "GameFontHighlight", 12)
		value:SetPoint("TOPLEFT", 68, -yy)
		value:SetWidth(w - 74)
		body.howRows[i] = { label = label, value = value }
	end
	body.chainHead = NewSection(top, 296, w)
	body.chain = { NewReward(top), NewReward(top) }
	body.chain[1]:SetPoint("TOPLEFT", 8, -314)
	body.chain[2]:SetPoint("TOPLEFT", 168, -314)
	return body
end

local function BuildCard(v)
	local x, y, w, h = unpack(L.CARD)
	local card = CreateFrame("Frame", nil, v)
	card:SetPoint("TOPLEFT", x, -y)
	card:SetSize(w, h)
	card.bg = A.InsetBackground(card, w, h)
	local clip = CreateFrame("Frame", nil, card)
	clip:SetAllPoints()
	clip:SetSize(w, h)
	clip:SetClipsChildren(true)
	clip:SetFrameLevel(card:GetFrameLevel() + 1)
	card.clip = clip
	card.step = BuildStepBody(clip)
	card.bag = BuildBagBody(clip)
	card.bag:Hide()
	card.edges = A.InsetEdges(card, card.step.words)
	return card
end

local PlaceRest, HideRest, HookMap -- below (the secure Rest in it button)

local function BuildView(board)
	K = ns.DungeonFinderKit
	A = K and K.A or ns.LFGArt
	Path = ns.DungeonFinderPath
	local content = board.content
	local v = CreateFrame("Frame", nil, content)
	v:SetAllPoints()
	v:SetFrameLevel(content:GetFrameLevel() + 2) -- with the board's parts, above its border (LibraryBooks.lua frame.Layer)
	v:Hide()
	view = v
	v.banner = BuildBanner(v)
	v.list = BuildList(v)
	v.card = BuildCard(v)
	-- The foot: the tracker box (as shipped) and Guide me (the Path view's red button).
	local check = CreateFrame("CheckButton", nil, v, "UICheckButtonTemplate")
	check:SetSize(24, 24)
	check:SetPoint("BOTTOMLEFT", 10, 7)
	local label = check.Text or check:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall2")
	if label.SetFontObject then label:SetFontObject("GameFontNormalSmall2") end
	label:ClearAllPoints()
	label:SetPoint("LEFT", check, "RIGHT", 4, 0)
	label:SetText("Show in the objective tracker")
	check:SetScript("OnClick", Guard(function(self)
		Sound(self:GetChecked() and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
		Bag.trackerArrives = self:GetChecked() and true or false
		Bag.trackerLeaves = not self:GetChecked() -- unticked: the block fades out (140) instead of going at once
		ns.SetOption("navigation", "bagTracker", self:GetChecked() and true or false)
	end))
	v.check = check
	v.guide = A.RedButton(v, "Guide me", L.GUIDE_W)
	v.guide:SetPoint("TOPRIGHT", -8, -472)
	v.guide:SetScript("OnClick", Guard(function() Bag.GuideChosen() end))
	-- Items the client had not answered for: drawn again in place when they arrive.
	v.watch = A.WatchItems(v, function() if v:IsShown() then Bag.Draw({}) end end, 0.2, true, Guard)
	-- Rest in it goes with the tab and the board (never left over the screen), and while the board is dragged.
	v:HookScript("OnHide", Guard(function() HideRest() Bag.CancelCooldownTimer() end))
	board:HookScript("OnHide", Guard(function() HideRest() Bag.CancelCooldownTimer() end))
	-- A click on the board raises it (top-level): Rest in it goes above it again.
	board:HookScript("OnMouseDown", Guard(function() C_Timer.After(0, Guard(function() PlaceRest() end)) end))
	-- Well-Rested changing while you look: the player's auras, only while the tab shows, out of combat, once a frame.
	local auraWatch = CreateFrame("Frame")
	local auraPending = false
	auraWatch:SetScript("OnEvent", Guard(function()
		if auraPending or Combat() then return end
		auraPending = true
		C_Timer.After(0, Guard(function()
			auraPending = false
			if view and view:IsShown() and not Combat() then Bag.Draw({}) end
		end))
	end))
	v:HookScript("OnShow", Guard(function() auraWatch:RegisterUnitEvent("UNIT_AURA", "player") end))
	v:HookScript("OnHide", Guard(function() auraWatch:UnregisterAllEvents() end))
	v.auraWatch = auraWatch
	HookMap()
	board:HookScript("OnDragStart", Guard(function() HideRest() end))
	board:HookScript("OnDragStop", Guard(function() if view and view:IsShown() then C_Timer.After(0, Guard(function() PlaceRest() end)) end end))
	return v
end

--------------------------------------------------------------------------------
-- Drawing: the banner, the list, the card, the foot
--------------------------------------------------------------------------------

local function DrawBanner(s, animate)
	local b = view.banner
	local data = Data()
	SetSlot(b.icon, data.item, false)
	if s.finished then
		local where = s.bag == "bags" and (Hex(C.GREEN) .. "In your bags|r") or s.bag == "bank" and "In your bank" or (Hex(INK.SOFT) .. "Not in your bags or bank|r")
		b.line1:SetText(where .. DOT2 .. "all 7 steps done")
		local rest = s.rest
		if rest and rest.stacks and rest.stacks > 0 then
			b.line2:SetText(("Well-Rested %d of %d"):format(rest.stacks, MAX_STACKS) .. (rest.left and (DOT2 .. Bag.Duration(rest.left) .. " left") or ""))
		else
			b.line2:SetText("Not rested: lie in it a minute")
		end
	else
		local from = s.gate and (Hex(INK.YELLOW) .. ("from level %d (you are %d)"):format(data.level, s.level) .. "|r") or ("from level %d"):format(data.level)
		-- Short (report 20261013-185141): how long the chain is and what the bag does.
		b.line1:SetText(("%d steps in 5 zones"):format(s.total) .. DOT2 .. from)
		b.line2:SetText("Rest in it: +1% experience, up to 3 times")
	end
	Ink(b.line1, INK.HI)
	Ink(b.line2, INK.HI)
	if animate then
		-- The ring sweeps 240 ms from 100 (Spec "Step handed in").
		A.Animate(b.ring, "wait", 0.1, 0, function() end, function() K.DrawRing(b.ring, s.count, 0, s.total, true) end)
	else
		A.Stop(b.ring, "wait")
		K.DrawRing(b.ring, s.count, 0, s.total, false)
	end
end

local function PlaceSel(y, h)
	local sel = view.list.sel
	sel:ClearAllPoints()
	sel:SetPoint("TOPLEFT", view.list.clip, "TOPLEFT", 0, -y)
	sel:SetSize(L.LIST[3], math.max(1, h))
	sel.y, sel.h = y, h
end

local function PlaceGlow(i)
	local glow = view.list.glow
	glow:ClearAllPoints()
	glow:SetPoint("CENTER", view.list.clip, "TOPLEFT", L.NODE_X, -(RowY(i) + L.ROW / 2))
end

-- One segment of the line: from disc i to disc i + 1 (length 0 .. full, top anchored).
local function Segment(texture, i, ink, part)
	local top, bottom = RowY(i) + L.ROW / 2 + 12, RowY(i + 1) + L.ROW / 2 - 12
	local length = (bottom - top) * (part or 1)
	A.Line(texture, false, true, math.max(1, length), ink[1], ink[2], ink[3], ink[4])
	texture:ClearAllPoints()
	texture:SetPoint("TOPLEFT", view.list.clip, "TOPLEFT", L.NODE_X - texture.thick / 2, -top)
	texture:SetSize(texture.thick, math.max(1, length))
	texture:SetShown(length >= 1)
	texture.full = bottom - top
end

local function SetDiscLook(row, i, kind)
	-- kind: "done" (the marker with the tick), "now" (super-tracked, dark digit), "later" (the marker, white digit)
	row.disc:SetShown(kind ~= "now")
	row.disc:SetAlpha(1)
	row.super:SetShown(kind == "now")
	row.super:SetAlpha(1)
	row.check:SetShown(kind == "done")
	row.check:SetAlpha(1)
	row.check:SetScale(1)
	row.digit:SetFontObject(kind == "now" and "GameFontBlackSmall" or "GameFontHighlightSmall")
	row.digit:SetText(tostring(i))
	row.digit:SetShown(kind ~= "done")
	row.digit:SetAlpha(1)
	row.discKind = kind
end

-- The list in its end state for state s with key chosen.
local function PaintList(s, key)
	local list = view.list
	for i, row in ipairs(list.rows) do
		local step = s.steps[i]
		local done, now = s.done[i], i == s.current
		SetDiscLook(row, i, done and "done" or now and "now" or "later")
		row.step = step
		row.name:SetText(step.object)
		Ink(row.name, done and C.GREY or (now or key == i) and C.WHITE or INK.HI)
		row.zone:SetText(step.zone)
		Ink(row.zone, done and C.GREY or INK.SOFT)
		local keyItem = step.rewards and step.rewards[1]
		row.keySlot:SetShown(keyItem ~= nil)
		if keyItem then SetSlot(row.keySlot, keyItem, done) end
		row.name:SetWidth(keyItem and 176 or 206)
	end
	-- The arrow's pin on the row it guides to.
	local guided = Bag.GuidedRow()
	for i, row in ipairs(list.rows) do
		row.pin:SetShown(guided == i)
		if guided == i then
			row.pin:ClearAllPoints()
			row.pin:SetPoint("TOPLEFT", row.keySlot:IsShown() and (L.LIST[3] - 54) or (L.LIST[3] - 26), -12)
		end
	end
	for i = 1, 6 do
		local ink = (i + 1 <= s.count and s.done[i + 1]) and LINE_DONE or (i + 1 == s.current) and LINE_NOW or LINE_LATER
		Segment(list.lines[i], i, ink)
		list.lines[i].ink = ink
	end
	list.grow:Hide()
	-- The current step's glow (none below the level, none when finished).
	list.glow:SetShown(s.current ~= nil and not s.gate)
	list.glow:SetAlpha(0.85)
	if s.current then PlaceGlow(s.current) end
	-- The Firepit.
	local fire = list.fire
	local opt = s.steps[3] and s.steps[3].optional
	fire:SetShown(opt ~= nil)
	if opt then
		local lit, live = s.optional == "done", s.optional == "open"
		fire.name:SetText(opt.object)
		Ink(fire.name, live and C.GOLD or C.GREY)
		fire.what:SetText(lit and "  lit" or (DOT2 .. opt.what))
		Ink(fire.what, lit and C.GREY or INK.SOFT)
		fire.check:SetShown(lit)
		fire.dot:SetShown(not lit)
		if live then fire.dot:SetVertexColor(1, 0.82, 0, 0.85) else fire.dot:SetVertexColor(0.78, 0.75, 0.67, 0.4) end
		fire.state = s.optional
	end
	-- The bag.
	local bagRow = list.bagRow
	local facts = Facts(Data().item)
	bagRow.icon:SetTexture(facts.icon or A.UNKNOWN_ICON)
	bagRow.icon:SetDesaturated(false)
	bagRow.icon:SetVertexColor(1, 1, 1, 1)
	bagRow.frameOn:SetAlpha(s.finished and 1 or 0)
	bagRow.frameOff:SetAlpha(s.finished and 0 or 1)
	bagRow.name:SetText("Cozy Sleeping Bag")
	Ink(bagRow.name, QualityInk(facts.quality or 3))
	if not s.finished then bagRow.sub:SetText("After step 7") Ink(bagRow.sub, INK.SOFT)
	elseif s.bag == "bags" then bagRow.sub:SetText("In your bags") Ink(bagRow.sub, C.GREEN)
	elseif s.bag == "bank" then bagRow.sub:SetText("In your bank") Ink(bagRow.sub, INK.SOFT)
	else bagRow.sub:SetText("Not in your bags or bank") Ink(bagRow.sub, INK.SOFT) end
	PlaceSel(SelY(key), SelH(key))
	list.key = key
end

-- The stop a card is about: { kind = "step" | "fire", n, step (the data), place, done }.
local function Stop(s, key)
	if key == "fire" then
		local step = s.steps[3]
		local opt = step.optional
		return { kind = "fire", object = opt.object, zone = opt.zone or step.zone, place = opt.place, how = opt.how, x = opt.x, y = opt.y,
			level = step.level, territory = step.territory, items = opt.items, done = s.optional == "done", spot = Bag.FirePlace() }
	end
	local step = s.steps[key]
	return { kind = "step", n = key, object = step.object, zone = step.zone, place = step.place, how = step.how, x = step.x, y = step.y,
		level = step.level, territory = step.territory, items = step.items, more = step.more, choice = step.choice, xp = step.xp,
		start = step.start ~= nil, startName = step.startName, done = s.done[key], spot = Bag.Place(step) }
end

-- The words of a step card (everything but the map).
local function FillStep(body, s, stop)
	local gate = s.gate and stop.kind == "step"
	body.title:SetText((stop.n and (stop.n .. ". ") or "") .. stop.object)
	Ink(body.title, C.GOLD)
	if stop.done then body.coords:SetText("Done") Ink(body.coords, INK.DONE)
	else body.coords:SetText(("%.1f, %.1f"):format(stop.x, stop.y)) Ink(body.coords, C.GREY) end
	body.where:SetText(stop.zone .. ", " .. stop.place)
	Ink(body.where, C.WHITE)
	if gate then
		body.danger:SetText(("Opens at level %d"):format(Data().level) .. DOT2 .. ("you are %d"):format(s.level))
		Ink(body.danger, INK.YELLOW)
	else
		body.danger:SetText(Bag.DangerText(stop, s.level, s.side))
		Ink(body.danger, INK.SOFT)
	end
	-- The how right under the place when there is no danger line.
	body.how:ClearAllPoints()
	body.how:SetPoint("TOPLEFT", 8, (body.danger:GetText() or "") == "" and -182 or -199)
	body.how:SetText(stop.how or "")
	-- What you get.
	local items = stop.items or {}
	local starts = stop.start
	body.startMark:SetShown(starts)
	body.startName:SetShown(starts)
	body.startLine:SetShown(starts)
	if starts then
		SetSection(body.rewardsHead, "Starts a quest", "")
		body.startName:SetText(stop.startName or "")
		Ink(body.startName, C.GOLD)
		for _, b in ipairs(body.rewards) do b:Hide() end
		body.none:Hide()
		body.extra:Hide()
		return
	end
	local rest = {}
	local shownSet = {}
	for k = 1, math.min(2, #items) do shownSet[items[k]] = true end
	local choices = {}
	for _, id in ipairs(stop.choice or {}) do if not shownSet[id] then choices[#choices + 1] = id end end
	for k = 3, #items do rest[#rest + 1] = items[k] end
	for _, id in ipairs(stop.more or {}) do rest[#rest + 1] = id end
	local moreCount = #rest + #choices
	local parts = {}
	if stop.xp then parts[#parts + 1] = Thousands(stop.xp) .. " experience" end
	if moreCount > 0 then parts[#parts + 1] = moreCount .. " more" end
	SetSection(body.rewardsHead, "Rewards", table.concat(parts, DOT2))
	for k, b in ipairs(body.rewards) do
		if items[k] then SetReward(b, items[k], stop.done) else b:Hide() end
	end
	body.none:SetShown(#items == 0)
	-- "N more" in a tooltip: the choices, then the rest.
	body.extra:SetShown(moreCount > 0)
	if moreCount > 0 then
		local lines = {}
		local function Names(list)
			local out = {}
			for _, id in ipairs(list) do out[#out + 1] = Facts(id).name or ("item " .. id) end
			return table.concat(out, ", ")
		end
		if stop.choice and #stop.choice > 0 then lines[#lines + 1] = "Choose one: " .. Names(stop.choice) end
		if #rest > 0 then lines[#lines + 1] = "Also: " .. Names(rest) end
		body.extra.lines = lines
		body.extra:ClearAllPoints()
		body.extra:SetPoint("TOPLEFT", body.rewardsHead.note, "TOPLEFT", 0, 2)
	end
end

-- Rest in it can be pressed now: the chain done, the bag in the bags, off cooldown, out of combat.
local function CanRest(s)
	return s.finished and s.bag == "bags" and not Combat() and Bag.Cooldown() == nil
end

local HOW_ROWS = {
	{ "Unroll", "15 sec cast, once an hour, not in combat" },
	{ "Rest", "1 minute in it: +1% experience, 3 times" },
	{ "Lasts", "2 hours, kept when you die" },
}

local function FillBag(body, s)
	local data = Data()
	local facts = SetSlot(body.icon, data.item, false)
	Ink(body.name, QualityInk(facts.quality or 3))
	local left, start, duration = Bag.Cooldown()
	if body.cooldown then
		if s.finished and left and CooldownFrame_Set then pcall(CooldownFrame_Set, body.cooldown, start, duration, 1)
		elseif CooldownFrame_Clear then pcall(CooldownFrame_Clear, body.cooldown) end
	end
	local where, whereInk
	if not s.finished then where, whereInk = "After step 7", INK.SOFT
	elseif s.bag == "bags" then where, whereInk = "In your bags", C.GREEN
	elseif s.bag == "bank" then where, whereInk = "In your bank", C.WHITE
	else where, whereInk = "Not in your bags or bank", INK.SOFT end
	body.where:SetText(where)
	Ink(body.where, whereInk)
	local ready = CanRest(s)
	local why
	if not s.finished then why = "Hand in step 7 and it is yours."
	elseif s.bag == "bank" then why = "Take it out of the bank to unroll it"
	elseif s.bag == "none" then why = ("%s in %s sells another"):format(data.vendor.name, data.vendor.place)
	elseif Combat() then why = "Not in combat"
	elseif left then why = "Ready again in " .. Bag.Duration(left)
	else why = "Ready to unroll" end
	body.state:SetText(why)
	Ink(body.state, ready and INK.DONE or INK.HI)
	body.restOff:SetShown(s.finished and s.bag ~= "none")
	body.ready = ready
	-- "Ready again in" runs out: one timer to the cooldown's end draws the card again (cancelled when replaced, when
	-- the card or the tab goes).
	Bag.CancelCooldownTimer()
	if s.finished and s.bag == "bags" and left and C_Timer and C_Timer.NewTimer then
		view.cooldownTimer = C_Timer.NewTimer(left + 0.1, Guard(function()
			view.cooldownTimer = nil
			Bag.RefreshBag()
		end))
	end
	-- Well-Rested.
	local rest = s.finished and s.rest or nil
	local stacks = rest and rest.stacks or 0
	SetSection(body.rested, "Well-Rested", s.finished and ("%d of %d"):format(stacks, MAX_STACKS) or "")
	local spellIcon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(data.aura)
	if issecret(spellIcon) then spellIcon = nil end
	body.aura.icon:SetTexture(spellIcon or AURA_ICON)
	body.aura.icon:SetDesaturated(stacks == 0)
	body.aura.icon:SetAlpha(stacks == 0 and 0.6 or 1)
	body.aura.count:SetText(stacks > 0 and tostring(stacks) or "")
	for i, bar in ipairs(body.bars) do bar.fill:SetShown(i <= stacks) end
	if stacks > 0 then
		body.restLine:SetText(("+%d%% experience"):format(stacks) .. (rest.left and (DOT2 .. Bag.Duration(rest.left) .. " left") or ""))
	else
		body.restLine:SetText("Lie in the bag a minute for each stack")
	end
	SetSection(body.howHead, "How it works", "")
	for i, row in ipairs(body.howRows) do
		local entry = HOW_ROWS[i] or { "Lost it", ("%s, %s, sells another"):format(data.vendor.name, data.vendor.place) }
		row.label:SetText(entry[1])
		Ink(row.label, C.GOLD)
		row.value:SetText(entry[2])
		Ink(row.value, C.WHITE)
	end
	SetSection(body.chainHead, "From the chain", "")
	SetReward(body.chain[1], 221498, s.done[3])
	SetReward(body.chain[2], data.fodder, s.done[4])
end

-- The card for key: the step card (a step or the Firepit) or the bag's. animate: a choose (Spec "Motion": the words
-- out 90 / in 160 from 90, the same zone's map pans, another zone or the other card cross-fades 200, the pin drops).
local function DrawCard(s, key, animate)
	local card = view.card
	local bagCard = key == "bag"
	local was = card.shownKind
	card.shownKind = bagCard and "bag" or "step"
	card.key = key
	local step, bag = card.step, card.bag
	local swap = was ~= nil and was ~= card.shownKind
	if bagCard then
		FillBag(bag, s)
	else
		-- Rest in it belongs to the bag's card: gone the moment another card is chosen (not after the cross-fade).
		bag.ready = false
		Bag.CancelCooldownTimer()
		HideRest()
		local stop = Stop(s, key)
		Path.SetPin(step.map, stop.kind == "fire" and "quest" or "number", stop.n)
		local changed = card.stopKey ~= key
		card.stopKey = key
		Path.DrawMap(step.map, stop.spot, animate and changed and not swap)
		local function Fill() FillStep(step, s, stop) end
		if animate and changed and not swap then
			local filled = false
			A.Timeline(step.words, "swap", 0.25, function(seconds, last)
				if last then seconds = 1 end
				if (seconds >= 0.09 or last) and not filled then filled = true Fill() end
				step.words:SetAlpha(filled and A.EaseOut(A.Part(seconds, 0.09, 0.16)) or (1 - A.EaseIn(A.Part(seconds, 0, 0.09))))
			end)
		else
			A.Stop(step.words, "swap")
			Fill()
			step.words:SetAlpha(1)
		end
	end
	if swap and animate then
		local inBody, outBody = bagCard and bag or step, bagCard and step or bag
		inBody:Show()
		outBody:Show()
		card.crossing = true
		A.Animate(card, "cross", 0.2, 0, function(p)
			inBody:SetAlpha(p)
			outBody:SetAlpha(1 - p)
		end, function()
			outBody:Hide()
			outBody:SetAlpha(1)
			inBody:SetAlpha(1)
			card.crossing = false
			PlaceRest() -- Rest in it comes with its card, not before it
		end)
	else
		A.Stop(card, "cross")
		card.crossing = false
		bag:SetShown(bagCard)
		step:SetShown(not bagCard)
		bag:SetAlpha(1)
		step:SetAlpha(1)
	end
end

-- Guide me: shown for a step or the Firepit, and on the bag's card only when the bag is lost (to Rix Xizzix).
local function DrawFoot(s, key)
	view.check:SetChecked(DB().bagTracker == true)
	local lost = key == "bag" and s.finished and s.bag == "none"
	view.guide:SetShown(key ~= "bag" or lost)
end

--------------------------------------------------------------------------------
-- Rest in it: our secure item button (Reminders.lua's pattern), SpookieUISleepingBagRest, parented to UIParent and laid
-- over the card's slot by screen position, out of combat only, while the tab and the bag card show and the bag can be
-- unrolled. Never anchored to the board (a protected child or anchor would lock the board's Hide in combat: rulebook
-- "Anchoring a protected frame restricts what it hangs on"); hidden at PLAYER_REGEN_DISABLED, with the tab or the board,
-- while the board is dragged and while the world map shows; placed again on a UI scale or display size change. On
-- the board's strata (HIGH), a level above the card's slot. Under it the plain disabled red button stands for the off
-- states.
--------------------------------------------------------------------------------

local restButton
function Bag.RestButton()
	if restButton or InCombatLockdown() then return restButton end
	local button = CreateFrame("Button", "SpookieUISleepingBagRest", UIParent, "SecureActionButtonTemplate") -- own frame
	-- Both: SecureActionButton_OnClick acts on the press or the release by ActionButtonUseKeyDown (rulebook 2026-10-03).
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetFrameStrata("HIGH") -- the board's strata; its level is set just above the card's slot in PlaceRest
	button:SetSize(L.REST_W, 22)
	button:SetAttribute("type", "item")
	button:SetAttribute("item", "item:" .. Data().item)
	local height = 22
	local lw, rw = math.floor(114 / 128 * height + 0.5), math.floor(292 / 128 * height + 0.5)
	local left = A.Texture(button, "BACKGROUND", "redLeft")
	left:SetPoint("TOPLEFT")
	left:SetPoint("BOTTOMLEFT")
	left:SetWidth(lw)
	local right = A.Texture(button, "BACKGROUND", "redRight")
	right:SetPoint("TOPRIGHT")
	right:SetPoint("BOTTOMRIGHT")
	right:SetWidth(rw)
	local center = A.Texture(button, "BACKGROUND", "redCenter")
	center:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
	center:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
	for i, piece in ipairs({ "redLeft", "redCenter", "redRight" }) do
		local glow = A.Texture(button, "HIGHLIGHT", piece)
		glow:SetBlendMode("ADD")
		glow:SetAlpha(0.3)
		glow:SetAllPoints(({ left, center, right })[i])
	end
	button.label = A.Font(button, "OVERLAY", "GameFontNormal", 12)
	button.label:SetPoint("CENTER", 0, 0)
	button.label:SetJustifyH("CENTER")
	button.label:SetText("Rest in it")
	button:SetScript("OnEnter", function(self)
		self.label:SetTextColor(1, 1, 1)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetItemByID(Data().item)
		GameTooltip:AddLine("Click: unroll it", C.GREEN[1], C.GREEN[2], C.GREEN[3])
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function(self) self.label:SetTextColor(C.GOLD[1], C.GOLD[2], C.GOLD[3]) GameTooltip:Hide() end)
	button:Hide()
	restButton = button
	return button
end
Bag.Rest = function() return restButton end

-- The world map (opened by the player) can cover the board: Rest in it goes while it does and comes back after. Hooked
-- (post-hooks only) once the map exists. 0.97.8: a frame after the map opened (the board has stepped aside by then,
-- UI/PanelSlots.lua) it comes back if the map does not cover it (PlaceRest).
local mapHooked = false
function HookMap()
	local map = rawget(_G, "WorldMapFrame")
	if mapHooked or type(map) ~= "table" or type(map.HookScript) ~= "function" then return end
	mapHooked = true
	map:HookScript("OnShow", Guard(function()
		HideRest()
		C_Timer.After(0, Guard(function() if view and view:IsShown() then PlaceRest() end end))
	end))
	map:HookScript("OnHide", Guard(function() if view and view:IsShown() then PlaceRest() end end))
end

function Bag.CancelCooldownTimer()
	if view and view.cooldownTimer then
		view.cooldownTimer:Cancel()
		view.cooldownTimer = nil
	end
end

function HideRest()
	if restButton and not InCombatLockdown() then
		restButton:Hide()
		restButton:ClearAllPoints()
	end
	if view then view.restPlaced = false end
end

-- Over the card's red button, by its screen rectangle (UIParent units), out of combat; nothing when it cannot be read.
function PlaceRest()
	if InCombatLockdown() then return end
	HookMap()
	local card = view and view.card
	local body = card and card.bag
	local map = rawget(_G, "WorldMapFrame")
	local mapShown = type(map) == "table" and type(map.IsShown) == "function" and map:IsShown() == true
	local want = view and view:IsVisible() and card.shownKind == "bag" and not card.crossing and body:IsShown() and body.ready
		and not Combat()
	if not want then HideRest() return end
	local slot = body.restOff
	local l, b, w, h = slot:GetLeft(), slot:GetBottom(), slot:GetWidth(), slot:GetHeight()
	local mine, root = slot:GetEffectiveScale(), UIParent:GetEffectiveScale()
	for _, n in ipairs({ l, b, w, h, mine, root }) do
		if type(n) ~= "number" or issecret(n) then HideRest() return end
	end
	-- 0.97.8: the board stands beside Blizzard's panels (UI/PanelSlots.lua), so the map covers the button only where
	-- their rectangles meet (screen units); a dragged board can still lie under it. Unreadable: covered.
	if mapShown then
		local ml, mb, mw, mh, ms = map:GetLeft(), map:GetBottom(), map:GetWidth(), map:GetHeight(), map:GetEffectiveScale()
		local plain = true
		for i = 1, 5 do -- by index: a nil among them must not end the check early
			local n = select(i, ml, mb, mw, mh, ms)
			if type(n) ~= "number" or issecret(n) then plain = false end
		end
		if not plain or (ml * ms < (l + w) * mine and l * mine < (ml + mw) * ms and mb * ms < (b + h) * mine and b * mine < (mb + mh) * ms) then
			HideRest()
			return
		end
	end
	local button = Bag.RestButton()
	if not button then return end
	local ratio = mine / root
	button:SetAttribute("item", "item:" .. Data().item)
	button:ClearAllPoints()
	button:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l * ratio, b * ratio)
	button:SetSize(w * ratio, h * ratio)
	-- Just above the board's card (the board is top-level: a click raises it, and PlaceRest runs again then).
	local level = slot:GetFrameLevel()
	if type(level) == "number" and not issecret(level) then button:SetFrameLevel(level + 3) end
	button:Show()
	view.restPlaced = true
end
Bag.PlaceRest = function() PlaceRest() end

-- The bag's card alone again (its cooldown, Rest in it), when the bag's card shows: BAG_UPDATE_COOLDOWN, the
-- cooldown's end, Well-Rested changing.
function Bag.RefreshBag()
	if not (view and view:IsShown() and view.card.shownKind == "bag") then return end
	local s = Current()
	if not s then return end
	FillBag(view.card.bag, s)
	PlaceRest()
end

--------------------------------------------------------------------------------
-- Choosing, a hand-in, the whole tab
--------------------------------------------------------------------------------

-- A row chosen (a click; the hand-in's follow): the bar slides there (140 ms, its height too), the card changes.
function Bag.Choose(key, clicked)
	local s = Current()
	if not (view and view:IsShown() and s) then return end
	if key ~= "bag" and key ~= "fire" and not s.steps[key] then return end
	if key == "fire" and not (s.steps[3] and s.steps[3].optional) then return end
	local from = view.list.key
	view.chosen = key
	if from == key then return end
	local fromY, fromH = view.list.sel.y or SelY(key), view.list.sel.h or SelH(key)
	PaintList(s, key)
	local toY, toH = SelY(key), SelH(key)
	A.Animate(view.list.sel, "slide", 0.14, 0, function(p)
		PlaceSel(A.Lerp(fromY, toY, p), A.Lerp(fromH, toH, p))
	end, nil, A.EaseOut, clicked)
	DrawCard(s, key, true)
	DrawFoot(s, key)
	PlaceRest()
	if view.shown then view.shown.key = key end
end

-- Guide me (the foot's button, a click on the map): the chosen step's arrow, the Firepit, or the vendor when lost.
function Bag.GuideChosen()
	local s = Current()
	if not (s and view) then return end
	local key = view.list.key or s.current or "bag"
	if key == "bag" then
		if s.finished and s.bag == "none" then Bag.GuideCurrent() end
		return
	end
	if key == "fire" then
		picked = nil
		SetTarget(Bag.FirePlace())
		Redraw({ guideMoved = true, clicked = true })
		return
	end
	Bag.GuideStep(key)
end

-- The hand-in gesture (Spec "Step handed in", board open; ~400 ms): the old disc and digit out (120, ease-in), the
-- tick in with a pop (160 from 40), the name and zone to grey (120), the segment into it gold -> green (200 from 40),
-- the next segment grows (200 from 60), the glow slides on (160 from 140), the next disc super-tracked (120 from 220),
-- the ring sweeps (240 from 100), the bar follows when it was on that step (140 from 160) and the card changes as a
-- choose. The last step: the glow fades on its way, the bag's frame lights (200 from 220), the card becomes the bag's.
-- In combat (nothing clicked) and with Reduce motion: the end state at once.
local GESTURE = 0.42
local function StepDone(s, old, follow)
	local list = view.list
	local new = s.current
	local o = list.rows[old]
	local n = new and list.rows[new]
	-- From how it looked: the old disc super-tracked with its digit, white; the next one plain.
	o.super:Show()
	o.digit:SetFontObject("GameFontBlackSmall")
	o.digit:Show()
	o.check:SetAlpha(0)
	o.disc:SetAlpha(0)
	local fromName, fromZone = C.WHITE, INK.SOFT
	if n then
		n.super:SetAlpha(0)
		n.disc:Show()
		n.digit:SetFontObject("GameFontHighlightSmall")
	end
	local segIn = old > 1 and list.lines[old - 1] or nil
	local segOut = new and list.lines[old] or nil
	if segIn then A.Line(segIn, false, true, segIn.full or 1, LINE_NOW[1], LINE_NOW[2], LINE_NOW[3], LINE_NOW[4]) end
	if segOut then segOut:Hide() end
	local fromGlow = RowY(old) + L.ROW / 2
	local toGlow = new and (RowY(new) + L.ROW / 2) or (L.BAG_Y + L.BAG_H / 2)
	list.glow:SetShown(not s.gate or s.finished)
	local bagRow = list.bagRow
	if s.finished then bagRow.frameOn:SetAlpha(0) bagRow.frameOff:SetAlpha(1) end
	local followed = false
	A.Timeline(list, "done", GESTURE, function(t, last)
		if last then t = GESTURE end
		-- The bar and the card follow first (Choose paints the list in its end state); the parts still moving are set
		-- again below.
		if follow and not followed and t >= 0.16 then
			followed = true
			Bag.Choose(new or "bag", false)
			view.chosen = nil -- still the default row: it follows the next hand-in too
		end
		local p = A.EaseIn(A.Part(t, 0, 0.12))
		o.super:SetAlpha(1 - p)
		o.digit:SetAlpha(1 - p)
		local pop = A.EaseOut(A.Part(t, 0.04, 0.16))
		o.check:Show()
		o.check:SetAlpha(pop)
		o.check:SetScale(0.8 + 0.2 * pop)
		o.disc:SetAlpha(A.Part(t, 0, 0.12))
		local g = A.EaseOut(A.Part(t, 0, 0.12))
		o.name:SetTextColor(A.Lerp(fromName[1], C.GREY[1], g), A.Lerp(fromName[2], C.GREY[2], g), A.Lerp(fromName[3], C.GREY[3], g))
		o.zone:SetTextColor(A.Lerp(fromZone[1], C.GREY[1], g), A.Lerp(fromZone[2], C.GREY[2], g), A.Lerp(fromZone[3], C.GREY[3], g))
		if segIn then
			local q = A.EaseOut(A.Part(t, 0.04, 0.2))
			segIn:SetVertexColor(A.Lerp(LINE_NOW[1], LINE_DONE[1], q), A.Lerp(LINE_NOW[2], LINE_DONE[2], q), A.Lerp(LINE_NOW[3], LINE_DONE[3], q), A.Lerp(LINE_NOW[4], LINE_DONE[4], q))
		end
		if segOut then
			local q = A.EaseOut(A.Part(t, 0.06, 0.2))
			Segment(list.grow, old, LINE_NOW, q)
		end
		local slide = A.EaseOut(A.Part(t, 0.14, 0.16))
		list.glow:ClearAllPoints()
		list.glow:SetPoint("CENTER", list.clip, "TOPLEFT", L.NODE_X, -A.Lerp(fromGlow, toGlow, slide))
		if not new then list.glow:SetAlpha(0.85 * (1 - slide)) end
		if n then n.super:SetAlpha(A.EaseOut(A.Part(t, 0.22, 0.12))) if t >= 0.22 then n.digit:SetFontObject("GameFontBlackSmall") end end
		if s.finished then
			local f = A.EaseOut(A.Part(t, 0.22, 0.2))
			bagRow.frameOn:SetAlpha(f)
			bagRow.frameOff:SetAlpha(1 - f)
		end
		if segOut and not last then segOut:Hide() end -- the grown copy stands for it until the end
		if last then
			-- The end state, exactly as a plain draw makes it.
			PaintList(s, view.list.key or (new or "bag"))
		end
	end)
end

-- The whole tab (LibraryBooks.lua DrawBoard calls this while the tab is up). opts: animate (a game change), clicked,
-- guideMoved. Opening the tab or a redraw moves nothing.
function Bag.Draw(opts)
	if not (view and view:IsShown()) then return end
	opts = opts or {}
	local s = Current()
	if not s then return end
	-- Well-Rested as it is now (the pass reads it only on a chain change): out of combat only (auras are not read in combat).
	if not Combat() then s.rest = Bag.WellRested() end
	local shown = view.shown
	-- The hand-in gesture runs ~420 ms; a redraw of the same state meanwhile (LibraryBooks.lua's own refresh 0.25 s
	-- after a hand-in) would snap it to its end: the gesture keeps the tab until it is over.
	local clock = tonumber(GetTime()) or 0
	if view.busyUntil and clock < view.busyUntil and shown and shown.current == s.current and shown.count == s.count and not opts.guideMoved then return end
	local stepDone = opts.animate and shown and shown.current and shown.current ~= s.current and s.done[shown.current] and shown.current or nil
	view.busyUntil = stepDone and clock + GESTURE + 0.1 or nil
	-- The chosen row: the player's, while it is there; else the current step, or the bag when the chain is done.
	local chosen = view.chosen
	if chosen == "fire" and not (s.steps[3] and s.steps[3].optional) then chosen = nil end
	if type(chosen) == "number" and not s.steps[chosen] then chosen = nil end
	local follow = stepDone and (chosen == nil or chosen == stepDone)
	if follow then view.chosen, chosen = nil, nil end
	local key = chosen or (follow and stepDone) or s.current or "bag"
	DrawBanner(s, stepDone ~= nil)
	PaintList(s, key)
	DrawCard(s, key, false)
	DrawFoot(s, key)
	PlaceRest()
	view.shown = { current = s.current, count = s.count, key = key }
	-- Last: in combat or with Reduce motion the gesture ends at once, its follow (a choose) included.
	if stepDone then StepDone(s, stepDone, follow) else A.Stop(view.list, "done") end
end

-- Shown or hidden with the tab (LibraryBooks.lua ShowTabs); built the first time.
function Bag.SetShown(board, shown)
	if shown and not view then BuildView(board) end
	if not view then return end
	if shown then
		if not view:IsShown() then
			view.shown, view.chosen = nil, nil -- a fresh look: nothing replays, the default row
			view.card.stopKey, view.card.shownKind = nil, nil
		end
		view:Show()
		local db = DB()
		if not db.bagOpened then db.bagOpened = true end
		Bag.CloseWorldTip()
	else
		view:Hide()
		HideRest()
	end
end
Bag.View = function() return view end

function Redraw(opts)
	local books = Books()
	local board = books and books.Board and books.Board()
	if view and view:IsShown() and board and board:IsShown() then Bag.Draw(opts or {}) end
	if opts and opts.guideMoved and Bag.DrawTracker then Bag.DrawTracker(false) end
end
Bag.Redraw = Redraw

function RowEnter(row)
	A.HoverFade(row, row.hover, true, 0.35)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	StepTooltip(GameTooltip, row.index, "Click: show it here" .. DOT .. "Right-click: more")
	GameTooltip:Show()
end
function RowLeave(row)
	A.HoverFade(row, row.hover, false)
	GameTooltip:Hide()
end
function RowClick(row, button)
	GameTooltip:Hide()
	if button == "RightButton" then StepMenu(row, row.index) return end
	Bag.Choose(row.index, true)
end
function FireEnter(row)
	local s = Current()
	local opt = s and s.steps[3] and s.steps[3].optional
	if not opt then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(opt.object .. " (optional)", 1, 1, 1)
	GameTooltip:AddLine(("%s %.1f, %.1f, %s"):format(opt.zone or s.steps[3].zone, opt.x, opt.y, opt.place or "beside the Pocket Litter"), 1, 1, 1, true)
	GameTooltip:AddLine("Rekindle: " .. opt.what .. "; you get the Flint and Tinder back.", C.LINE[1], C.LINE[2], C.LINE[3], true)
	GameTooltip:AddLine(s.optional == "done" and "Done" or s.optional == "locked" and "After step 3" or "Not counted in the 7 steps",
		C.GREY[1], C.GREY[2], C.GREY[3])
	GameTooltip:AddLine("Click: show it here", C.GREEN[1], C.GREEN[2], C.GREEN[3])
	GameTooltip:Show()
end
function BagRowEnter(row)
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(Data().item)
	GameTooltip:AddLine("Click: show it here", C.GREEN[1], C.GREEN[2], C.GREEN[3])
	GameTooltip:Show()
end

-- The board's tabs by their features (0.89.4, plan 2026-10-12 Task 20): Books and Route with Library Books
-- (navigation.books), Sleeping Bag with its guide (navigation.sleepingBag). Here, not in LibraryBooks.lua: that file's
-- main chunk is at Lua's 200-locals limit.
local TAB_KEYS = { "books", "route", "bag" }
function Bag.TabsOn()
	local db = DB()
	return db.books ~= false, db.sleepingBag ~= false
end
function Bag.AnyTabOn()
	local books, bag = Bag.TabsOn()
	return books or bag
end

-- Shows the enabled tab buttons only, side by side from the left, and moves the board to the first enabled tab when its
-- own is off (LibraryBooks.lua ShowTabs, before it draws). A board with no tab on keeps "books" (ShowBoard opens none).
function Bag.FitTabs(board)
	local buttons = board and board.tabButtons
	if not buttons then return end
	local books, bag = Bag.TabsOn()
	local on = { books, books, bag }
	local prev, first
	for i, button in ipairs(buttons) do
		button:SetShown(on[i] == true)
		if on[i] then
			button:ClearAllPoints()
			if prev then button:SetPoint("TOPLEFT", prev, "TOPRIGHT", 3, 0) else button:SetPoint("TOPLEFT", board, "BOTTOMLEFT", 11, 2) end
			prev, first = button, first or i
		end
	end
	local current = board.tab or "books"
	for i, key in ipairs(TAB_KEYS) do
		if key == current and not on[i] then board.tab = first and TAB_KEYS[first] or "books" end
	end
end

-- Opens the board on this tab (/books bag, /spookie bag, the map menu, the tracker's header, the discovery tip).
function Bag.Open()
	local books = Books()
	if books and books.ShowTab then books.ShowTab("bag") end
end

--------------------------------------------------------------------------------
-- The tracker block (Spec 2): docked under the Library Books block (TrackerDock order 1.5) or free
--------------------------------------------------------------------------------

local tracker
local trackerCollapsed = false
local doneUntil -- the chain just finished: the "Done" line holds until then (4 s), then the block leaves

-- Shift-click on the header: the tracker off (the board's "Show in the objective tracker" unticked; the block fades
-- out as an untick does), and how to bring it back.
function Bag.Untrack()
	Bag.trackerArrives, Bag.trackerLeaves = false, true
	ns.SetOption("navigation", "bagTracker", false)
	if tracker then ns.Tip:Hide(tracker.head) end
	ns.Print('Cozy Sleeping Bag tracker hidden. To bring it back, tick "Show in the objective tracker" on the Sleeping Bag tab (/spookie bag).')
end

local function TrackerDocked() return DB().bagTrackerPlace ~= "free" end

local function TrackerPoint()
	local p = DB().bagTrackerPoint
	if type(p) == "table" and ns.POINT_NAMES[p[1]] and ns.POINT_NAMES[p[2]] and ns.PlaceNumber(p[3]) and ns.PlaceNumber(p[4]) then
		return p[1], p[2], p[3], p[4]
	end
	return "TOPRIGHT", "TOPRIGHT", -330, -330
end

-- The block clips its copies (the swap); it starts HEADROOM above the lines so the disc's ring, 3 above them, is not
-- cut (report 2026-10-10, "the ring of the number is cut off").
local HEADROOM = 4
-- The lines start BLOCK_Y under the header's top: as far under its line as Library Books' first line sits under
-- its own (report 2026-10-10: the disc and text sat 3 too close to the line).
local BLOCK_Y = 33

local function NewCopy(block)
	local copy = CreateFrame("Frame", nil, block)
	copy:SetPoint("TOPLEFT", 0, -HEADROOM)
	copy:SetPoint("BOTTOMRIGHT")
	copy.title = Font(copy, "ObjectiveTrackerLineFont", C.TRACK_HEAD)
	copy.title:SetPoint("TOPLEFT", 26, 0)
	copy.title:SetWidth(224)
	copy.title:SetJustifyH("LEFT")
	copy.title:SetWordWrap(false)
	copy.lines = {}
	for l = 1, 3 do
		local line = Font(copy, "ObjectiveTrackerLineFont", C.TRACK_LINE)
		line:SetPoint("TOPLEFT", 26, -(15 * l + 1))
		line:SetWidth(224)
		line:SetJustifyH("LEFT")
		line:SetWordWrap(false)
		copy.lines[l] = line
	end
	copy.disc = Disc(copy, 20)
	copy.disc:SetPoint("CENTER", copy, "TOPLEFT", 10, -7)
	copy.tick = copy:CreateTexture(nil, "ARTWORK")
	copy.tick:SetSize(14, 12)
	copy.tick:SetPoint("TOPLEFT", 3, -1)
	Look(copy.tick, ART.tick, ART.tickFile)
	return copy
end

local function TrackerWidth(width)
	if not tracker then return end
	width = width or 250
	tracker:SetWidth(width)
	tracker.head:SetWidth(width)
	tracker.block:SetWidth(width)
	for _, copy in ipairs(tracker.block.copies) do
		copy.title:SetWidth(width - 26)
		for _, line in ipairs(copy.lines) do line:SetWidth(width - 26) end
	end
end

local SavedPointNow -- below (PlaceTracker's)

local function BuildTracker()
	local frame = CreateFrame("Frame", "SpookieUISleepingBagTracker", UIParent)
	frame:SetSize(250, 100)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame.head = CreateFrame("Button", nil, frame)
	frame.head:SetPoint("TOPLEFT")
	frame.head:SetSize(250, 26)
	frame.head:RegisterForDrag("LeftButton")
	frame.head:SetScript("OnDragStart", function(self) ns.Tip:Hide(self) if not Combat() then frame.dragging = true frame:StartMoving() end end) -- the tip does not ride along
	-- A drag undocks it: Free at the point it landed; Place on the page docks it again.
	frame.head:SetScript("OnDragStop", Guard(function()
		frame:StopMovingOrSizing()
		if not frame.dragging then return end
		frame.dragging = nil
		DB().bagTrackerPoint = SavedPointNow()
		ns.SetOption("navigation", "bagTrackerPlace", "free")
	end))
	-- Shift-click untracks it, as Blizzard's quest headers do (2026-10-11): the board's "Show in the objective tracker"
	-- turned off (the block fades out), and a chat line says where it comes back.
	frame.head:SetScript("OnClick", Guard(function()
		if IsShiftKeyDown and IsShiftKeyDown() then Bag.Untrack() return end
		Bag.Open()
	end))
	frame.head:SetScript("OnEnter", function(self)
		frame.title:SetTextColor(C.GOLD[1], C.GOLD[2], C.GOLD[3])
		ns.Tip:Show(self, "ANCHOR_LEFT", { title = "Cozy Sleeping Bag", hints = { "Click: open the steps" .. DOT .. "Drag: move", "Shift-click: untrack" } })
	end)
	frame.head:SetScript("OnLeave", function(self) Paint(frame.title, C.TRACK_HEAD) ns.Tip:Hide(self) end)
	frame.headBg = frame.head:CreateTexture(nil, "BACKGROUND")
	frame.headBg:SetSize(300, 30)
	frame.headBg:SetPoint("TOPLEFT", -20, 2)
	if not Look(frame.headBg, ART.header) then frame.headBg:SetColorTexture(0, 0, 0, 0.3) end
	frame.title = Font(frame.head, "ObjectiveTrackerHeaderFont", C.TRACK_HEAD)
	frame.title:SetPoint("TOPLEFT", 7, -6)
	frame.title:SetText("Cozy Sleeping Bag")
	frame.minus = CreateFrame("Button", nil, frame.head)
	frame.minus:SetSize(16, 16)
	frame.minus:SetPoint("TOPRIGHT", -2, -5)
	frame.minus.art = frame.minus:CreateTexture(nil, "ARTWORK")
	frame.minus.art:SetAllPoints()
	frame.minus:SetScript("OnClick", Guard(function()
		trackerCollapsed = not trackerCollapsed
		Bag.DrawTracker(false)
	end))
	local block = CreateFrame("Button", nil, frame)
	block:SetSize(250, 62 + HEADROOM)
	block:SetPoint("TOPLEFT", 0, -BLOCK_Y + HEADROOM)
	block:SetClipsChildren(true)
	block.copies = { NewCopy(block), NewCopy(block) }
	block.copies[2]:Hide()
	block.current = 1
	block:SetScript("OnEnter", function(self) local c = self.copies[self.current] Paint(c.title, C.GOLD) end)
	block:SetScript("OnLeave", function(self) local c = self.copies[self.current] Paint(c.title, C.TRACK_HEAD) end)
	block:SetScript("OnClick", Guard(function()
		local s = Current()
		if s and s.current then Bag.GuideStep(s.current) end
	end))
	frame.block = block
	tracker = frame
	return frame
end

-- Its size (0.99.112, bagTrackerScale: 50-200 %) only while Free, as the books' tracker (LibraryBooksTracker.lua): docked
-- it lines up with the quests, so it is 1 there.
local function TrackerScale()
	if TrackerDocked() then return 1 end
	local percent = tonumber(DB().bagTrackerScale)
	if not percent or percent ~= percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- The point's offsets are UIParent's: divided by the size here, so it grows and shrinks around its anchor.
local function PlaceTracker()
	local k = TrackerScale()
	if math.abs((tonumber(tracker:GetScale()) or 1) - k) > 0.001 then tracker:SetScale(k) end -- a float scale: never exact
	if ns.TrackerDock and ns.TrackerDock.Place("sleepingBag") then return end
	tracker:ClearAllPoints()
	local point, relPoint, x, y = TrackerPoint()
	tracker:SetPoint(point, UIParent, relPoint, x / k, y / k)
end

-- The tracker's first point with its offsets in UIParent's units (its own times its scale), rounded, as saved.
function SavedPointNow()
	local point, _, relPoint, x, y = tracker:GetPoint(1)
	local k = tracker:GetScale() or 1
	return { point, relPoint, math.floor((tonumber(x) or 0) * k + 0.5), math.floor((tonumber(y) or 0) * k + 0.5) }
end

local function FillCopy(copy, s)
	if s.current then
		local step = s.steps[s.current]
		copy.disc:Show()
		SetDisc(copy.disc, s.current, true)
		copy.tick:Hide()
		copy.title:SetText(step.object)
		copy.lines[1]:SetText("- " .. step.zone)
		local place = step.short or step.place -- the shorter form when the place is longer than the line
		copy.lines[2]:SetText("- " .. place:sub(1, 1):upper() .. place:sub(2))
		copy.lines[3]:SetText(("- Step %d of %d"):format(s.current, s.total))
		copy.key = s.current
	else
		copy.disc:Hide()
		copy.tick:Show()
		copy.title:SetText("Done")
		copy.lines[1]:SetText("- The Cozy Sleeping Bag is yours")
		copy.lines[2]:SetText("")
		copy.lines[3]:SetText("")
		copy.key = "done"
	end
end

-- Whether the block shows now: on, level 14+, the chain started and not finished (or just finished: "Done" for 4 s).
function Bag.TrackerWanted(s)
	local db = DB()
	s = s or Current()
	if db.sleepingBag == false or db.bagTracker ~= true or not s or s.gate or not s.started then return false end
	if s.finished then return doneUntil ~= nil and (tonumber(GetTime()) or 0) < doneUntil end
	return true
end

local leaving = false
local moveSample = false -- the one move mode shows a sample block (below): drawing waits until it ends
function Bag.DrawTracker(animate)
	if moveSample then return end
	local s = Current()
	local hidden = ns.TrackerDock and ns.TrackerDock.Hidden("sleepingBag")
	local unticked = Bag.trackerLeaves
	Bag.trackerLeaves = false
	if not Bag.TrackerWanted(s) or hidden then
		if tracker and tracker:IsShown() and not leaving then
			-- Hook.Animate gives the end state at once with Reduce motion and in combat.
			if (animate or unticked) and not hidden then
				-- Leaves: fades out (140, ease-in); the blocks under it close up when it is gone (TrackerDock).
				leaving = true
				Animate(tracker, "leave", 0.14, 0, function(p) tracker:SetAlpha(1 - p) end, function()
					leaving = false
					tracker:Hide()
					tracker:SetAlpha(1)
					if ns.TrackerDock then ns.TrackerDock.Request() end
				end, Hook.EaseIn)
			else
				tracker:Hide()
				if ns.TrackerDock then ns.TrackerDock.Request() end
			end
		end
		return
	end
	local fresh = not tracker
	if fresh then BuildTracker() PlaceTracker() end
	if leaving and ns.Motion then ns.Motion.Stop(tracker, "leave") leaving = false tracker:SetAlpha(1) end
	local was = tracker:IsShown() and not fresh
	Look(tracker.minus.art, trackerCollapsed and ART.expand or ART.collapse, trackerCollapsed and ART.expandFile or ART.collapseFile)
	local block = tracker.block
	local current = block.copies[block.current]
	local key = s.current or "done"
	if was and animate and current.key ~= nil and current.key ~= key and not trackerCollapsed then
		-- In place: the old lines out (120, ease-in), the new in (200, +180) rising 4; the disc swaps with the text.
		local old = current
		block.current = block.current == 1 and 2 or 1
		local new = block.copies[block.current]
		FillCopy(new, s)
		new:SetAlpha(0)
		new:Show()
		Animate(old, "swap", 0.12, 0, function(p) old:SetAlpha(1 - p) end, function() old:Hide() old:SetAlpha(1) end, Hook.EaseIn)
		Animate(new, "swap", 0.2, 0.18, function(p)
			new:SetAlpha(p)
			new:ClearAllPoints()
			new:SetPoint("TOPLEFT", 0, -HEADROOM - 4 * (1 - p))
			new:SetPoint("BOTTOMRIGHT", 0, -4 * (1 - p))
		end)
	else
		FillCopy(current, s)
		current:SetAlpha(1)
		current:ClearAllPoints()
		current:SetPoint("TOPLEFT", 0, -HEADROOM)
		current:SetPoint("BOTTOMRIGHT")
		current:Show()
	end
	block:SetShown(not trackerCollapsed)
	tracker:SetHeight(trackerCollapsed and 30 or BLOCK_Y + 59) -- ends just under the fourth line
	tracker:Show()
	if not was and (animate or Bag.trackerArrives) then
		-- Arrives: fades in rising 6 (200) at its resting place.
		local clicked = Bag.trackerArrives
		Bag.trackerArrives = false
		PlaceTracker()
		local point, rel, relPoint, x, y = tracker:GetPoint(1)
		tracker.arriveUntil = (tonumber(GetTime and GetTime()) or 0) + 0.25
		Animate(tracker, "arrive", 0.2, 0, function(p)
			tracker:SetAlpha(p)
			tracker:ClearAllPoints()
			tracker:SetPoint(point, rel, relPoint, x, y - 6 * (1 - p))
		end, function()
			tracker.arriveUntil = nil
			if ns.TrackerDock then ns.TrackerDock.Request() end
		end, nil, clicked)
	elseif not was then
		PlaceTracker()
	end
	if ns.TrackerDock then ns.TrackerDock.Request() end
end
Bag.Tracker = function() return tracker end

if ns.TrackerDock then
	-- Order: the game's quests, Library Books (1), this block, the dungeon quests (2).
	ns.TrackerDock.Register("sleepingBag", {
		order = 1.5,
		frame = function() return tracker end,
		docked = function() return DB().sleepingBag ~= false and TrackerDocked() end,
		refresh = function() Bag.DrawTracker(false) end,
		width = TrackerWidth,
	})
end

-- The one move mode (UI/MoveMode.lua): the block - a sample (step 4) when it is not up now. A drop makes it Free
-- (bagTrackerPlace) at its first anchor (bagTrackerPoint); Dock under quests docks it again.
if ns.MoveMode then
	ns.MoveMode.Register("sleepingBag", {
		label = "Sleeping Bag", module = "navigation", keys = { "bagTrackerPlace", "bagTrackerPoint" }, default = { 512 - 330 - 125, 384 - 330 - 48 },
		-- a generic Size (0.99.112), only while Free (greyed while docked: it lines up with the quests then)
		quick = { { key = "bagTrackerScale", label = "Size" } }, size = "bagTrackerScale",
		dock = {
			docked = function() return TrackerDocked() end,
			set = function() ns.SetOption("navigation", "bagTrackerPlace", "dock") end,
		},
		enabled = function() return DB().sleepingBag ~= false and DB().bagTracker == true and Data() ~= nil end,
		frame = function()
			if not tracker then BuildTracker() PlaceTracker() end
			return tracker
		end,
		sample = function(on)
			if not tracker then BuildTracker() PlaceTracker() end
			if on and not tracker:IsShown() then
				moveSample = true
				local data = Data()
				local step = data.steps[ns.MySide()][4]
				FillCopy(tracker.block.copies[tracker.block.current], { current = 4, total = #data.steps.H, steps = data.steps[ns.MySide()] })
				tracker.block.copies[tracker.block.current]:Show()
				tracker.block:Show()
				Look(tracker.minus.art, ART.collapse, ART.collapseFile)
				tracker:SetHeight(96)
				tracker:SetAlpha(1)
				tracker:Show()
				return step
			elseif not on and moveSample then
				moveSample = false
				tracker:Hide()
				Bag.DrawTracker(false)
			end
		end,
		save = function()
			DB().bagTrackerPoint = SavedPointNow()
			DB().bagTrackerPlace = "free"
			PlaceTracker()
			if ns.TrackerDock then ns.TrackerDock.Request() end
		end,
		apply = function() if tracker then PlaceTracker() end end,
	})
end

--------------------------------------------------------------------------------
-- Map pins (a Navigation layer; the map button's menu) and the minimap pin (LibraryBooks.lua's minimap path)
--------------------------------------------------------------------------------

local function PinMode()
	local mode = DB().bagPins
	if mode == "next" or mode == "all" then return mode end
	return "off"
end
local function SetPinMode(mode) ns.SetOption("navigation", "bagPins", mode) end

-- One pin's data (Navigation.lua draws it: number = the digit on the disc, outerGlow behind the next one).
local function StepPin(s, i, isNext)
	local step = s.steps[i]
	local done = s.done[i]
	local data = {
		x = step.x / 100, y = step.y / 100, title = ("%d. %s"):format(i, step.object), lines = { step.zone .. ", " .. step.place },
		place = Bag.Place(step), fadeKey = "sleepingBag:" .. i, keepAspect = true,
		tooltip = function(tip) StepTooltip(tip, i) end,
		onClick = function() Bag.GuideStep(i) end,
	}
	if isNext then
		data.atlas, data.scale, data.tracked = ART.discTracked, 45 / 18, true
		data.number, data.numberDark = tostring(i), true
		data.outerGlow, data.outerGlowAlpha, data.outerGlowScale = ART.outerGlow, 0.55, 72 / 45
	elseif done then
		data.atlas, data.icon, data.scale, data.alpha = ART.mapTick, ART.tickFile, 1, 0.6
	else
		data.atlas, data.scale, data.alpha = ART.disc, 35 / 18, 0.6
		data.number, data.numberDark = tostring(i), false
	end
	return data
end

-- The pins on one map: Next step (the current one) or All steps; steps on one spot (6 and 7) are one pin, the first not
-- done there (else the last).
local function Provider(mapID)
	local mode = PinMode()
	if mode == "off" or not Data() then return end
	local s = Current()
	if not s then return end
	local groups, order = {}, {}
	for i, step in ipairs(s.steps) do
		if step.uiMap == mapID then
			local key = ("%.1f:%.1f"):format(step.x, step.y)
			if not groups[key] then groups[key] = {} order[#order + 1] = key end
			table.insert(groups[key], i)
		end
	end
	local list = {}
	for _, key in ipairs(order) do
		local members = groups[key]
		local pick = members[#members]
		for _, i in ipairs(members) do if not s.done[i] then pick = i break end end
		local isNext = pick == s.current
		if mode == "all" or isNext then list[#list + 1] = StepPin(s, pick, isNext) end
	end
	return list
end
Bag.Pins = Provider

local function Menu(sub)
	sub:CreateButton("Open Sleeping Bag", function() Bag.Open() end)
	sub:CreateDivider()
	sub:CreateTitle("Pins")
	local function Is(mode) return PinMode() == mode end
	sub:CreateRadio("Off", Is, SetPinMode, "off")
	sub:CreateRadio("Next step", Is, SetPinMode, "next")
	sub:CreateRadio("All steps", Is, SetPinMode, "all")
end

if Nav and Nav.AddLayer then
	Nav.AddLayer("sleepingBag", "Sleeping Bag", Provider, {
		group = "Sleeping Bag",
		feature = "sleepingBag", -- the guide's own switch (0.89.4; the arrow's in 0.89.3)
		isShown = function() return PinMode() ~= "off" end,
		setShown = function(on) if not on then SetPinMode("off") elseif PinMode() == "off" then SetPinMode("next") end end,
		menu = Menu,
	})
end

-- The minimap (bagMinimap): the current step only, the super-tracked disc 16, held at the rim when beyond it, through
-- LibraryBooks.lua's minimap code (its move ticker, its rim math). Redrawn only while moving; no motion.
-- Only while the chain is under way (started, not finished): no pin, no move ticker for a chain nobody began. And only
-- while you follow it - in the objective tracker (bagTracker) or with the arrow on its current step: a chain you set
-- aside put its disc on the minimap whatever you did (report 20261013-185117: "..."). LibraryBooks.lua rebuilds the minimap list on every route change for the second.
function Bag.MiniOn()
	local db = DB()
	if not (db.sleepingBag ~= false and db.bagMinimap == true and Data() ~= nil) then return false end
	local s = Current()
	if not (s ~= nil and s.started and not s.finished) then return false end
	if db.bagTracker == true then return true end
	local step = s.current and s.steps[s.current]
	return step ~= nil and Nav ~= nil and Nav.GetTarget ~= nil and Nav.SamePlace ~= nil
		and Nav.SamePlace(Nav.GetTarget(), Bag.Place(step)) and true or false
end
function Bag.MiniEntries()
	if not Bag.MiniOn() then return nil end
	local s = Current()
	local step = s.steps[s.current]
	return { { spot = step, state = "todo", tracked = true, bag = true,
		look = { atlas = ART.discTracked, size = 16 / ART.FILL, number = tostring(s.current) },
		data = { title = ("%d. %s"):format(s.current, step.object), lines = { step.zone .. ", " .. step.place, ("Cozy Sleeping Bag" .. DOT .. "step %d of %d"):format(s.current, s.total) },
			onClick = function() Bag.GuideStep(s.current) end } } }
end

--------------------------------------------------------------------------------
-- Step nearby (bagNearby): the books' nearby check (LibraryBooks.lua Books.NearbyCheck, the same ticker while armed)
-- also looks at the current step's spot - within the books' range, in the zone you are in, once per step until you
-- have been half as far again away. The books' sound and one chat line.
--------------------------------------------------------------------------------

local alerted -- the step index told about (armed again at 1.5 x the range, or out of its zone)

-- Only while the chain is under way at level 14+ (started, not finished, not below the level): nothing is told for a
-- chain nobody began or finished, and the books' movement ticker does not run for it. Pass arms it again on a change.
local function NearbyLive(s) return s ~= nil and s.started and not s.finished and not s.gate or false end
function Bag.NearbyOn()
	local db = DB()
	if not (db.sleepingBag ~= false and db.bagNearby == true and Data() ~= nil) then return false end
	return NearbyLive(Current())
end

function Bag.NearbyCheck(zone)
	if not Bag.NearbyOn() or not (Nav and Nav.Measure) then return 0 end
	local s = Current()
	local step = s and s.current and s.steps[s.current]
	if not step or step.uiMap ~= zone then alerted = nil return 0 end
	local yards, bearing = Nav.Measure(Bag.Place(step))
	if not yards then return 0 end
	local range = tonumber(DB().booksNearbyRange) or 40
	if alerted == s.current then
		if yards > range * 1.5 then alerted = nil end
		return 0
	end
	if yards > range then return 0 end
	alerted = s.current
	local books = Books()
	if books and books.PlayNearbySound then books.PlayNearbySound() end
	local way = books and books.Compass and books.Compass(bearing or 0) or "ahead"
	ns.Print(("Cozy Sleeping Bag: %s is %d yards %s - %s."):format(step.object, math.floor(yards + 0.5), (way:gsub("%-", "")), step.place))
	return 1
end
Bag.NearbyState = function() return alerted end

--------------------------------------------------------------------------------
-- The discovery moment (UI/Hook.lua): the first chain quest accepted on the account while the tab was never opened ->
-- one help tip at the SpookieUI minimap button; with the button hidden a toast in SpookieUI's one toast area
-- (UI/Toasts.lua, 0.97.6).
--------------------------------------------------------------------------------

local worldTip
local function NoticeText() return "A hidden chain: the " .. Hex(C.GOLD) .. "Cozy Sleeping Bag|r. The Library Books board has every step." end
function Bag.CloseWorldTip()
	if worldTip and worldTip.showing then Hook.CloseTip(worldTip) end
end

function Bag.WorldHook()
	local db = DB()
	if Combat() or db.sleepingBag == false or Hook.Seen("sleepingBagWorld") or db.bagOpened then return nil end
	local button = ns.Launchers and ns.Launchers.MinimapButton and ns.Launchers.MinimapButton()
	if not (button and button:IsVisible()) then button = nil end
	worldTip = Hook.Tip({
		frame = worldTip,
		text = NoticeText(),
		target = button, side = "left", button = "Open Sleeping Bag", buttonWidth = 150,
		onButton = function(tip)
			Hook.MarkSeen("sleepingBagWorld")
			Hook.CloseTip(tip)
			Bag.Open()
		end,
		onClose = function(_, how) if how ~= "combat" then Hook.MarkSeen("sleepingBagWorld") end end,
	})
	return worldTip
end
Bag.WorldTip = function() return worldTip end

-- The one toast area (UI/Toasts.lua): the notice is a toast there while it can still come (the tab never opened, not
-- seen yet) and the minimap button is hidden. Its move-mode sample: a toast of the same words, nothing marked seen, its
-- button only closes it.
if ns.Toasts then
	local sampleTip
	ns.Toasts.Kind("bagNotice", {
		label = "Sleeping Bag notice", order = 20,
		on = function()
			local db = DB()
			local button = ns.Launchers and ns.Launchers.MinimapButton and ns.Launchers.MinimapButton()
			return db.sleepingBag ~= false and not db.bagOpened and not Hook.Seen("sleepingBagWorld") and not (button and button:IsVisible())
		end,
		sample = function(on)
			if not on then
				if sampleTip and sampleTip.showing then Hook.CloseTip(sampleTip, "combat") end
				return
			end
			if Combat() then return end
			sampleTip = Hook.Tip({
				frame = sampleTip, text = NoticeText(), button = "Open Sleeping Bag", buttonWidth = 150,
				onButton = function(tip) Hook.CloseTip(tip) end,
			}) or sampleTip
		end,
	})
end

--------------------------------------------------------------------------------
-- Events: one pass a frame after a chain quest's change or the bag's count changing
--------------------------------------------------------------------------------

local chainQuest -- quest id -> true (Data().quests), made on first use
local function IsChain(id)
	if not chainQuest then
		chainQuest = {}
		local data = Data()
		for _, q in ipairs(data and data.quests or {}) do chainQuest[q] = true end
	end
	return type(id) == "number" and not issecret(id) and chainQuest[id] == true
end

local lastCount -- the bag's count (bags, all) at the last look
local function BagCount()
	local data = Data()
	local okBags, bags = pcall(C_Item.GetItemCount, data.item)
	local okAll, all = pcall(C_Item.GetItemCount, data.item, true)
	return (okBags and type(bags) == "number" and not issecret(bags) and bags or 0) .. ":" .. (okAll and type(all) == "number" and not issecret(all) and all or 0)
end

Bag.passes = 0
local pending, pendingAnimate, pendingAccepted = false, false, false
local function Pass()
	pending = false
	local animate, accepted = pendingAnimate, pendingAccepted
	pendingAnimate, pendingAccepted = false, false
	if not Data() then return end
	Bag.passes = Bag.passes + 1
	local before = state
	state = Bag.State(Bag.Read())
	lastCount = BagCount()
	if picked and state.done[picked] then picked = nil end
	if before and not before.finished and state.finished then doneUntil = (tonumber(GetTime()) or 0) + 4
		C_Timer.After(4.05, Guard(function() Bag.DrawTracker(true) end))
	end
	-- The chain done (or read for the first time): the Reminders' sleeping bag row arms its own events (Reminders.lua).
	if (not before or before.finished ~= state.finished) and ns.Reminders and ns.Reminders.ArmBag then ns.Reminders.ArmBag() end
	-- Step nearby on or off with it (started, finished, the level): the books' ticker follows (LibraryBooks.lua).
	local books = Books()
	if (not before or NearbyLive(before) ~= NearbyLive(state)) and books and books.ArmNearby then books.ArmNearby() end
	-- A step done or the chain started: the tracker arrives with it when it was not up.
	Redraw({ animate = animate })
	Bag.DrawTracker(animate)
	if Nav and Nav.RefreshPins then Nav.RefreshPins("sleepingBag") end
	if books and books.MinimapChanged then books.MinimapChanged() end
	if accepted then Bag.WorldHook() end
end

local function Schedule(animate, accepted)
	pendingAnimate = pendingAnimate or animate
	pendingAccepted = pendingAccepted or accepted
	if pending then return end
	pending = true
	C_Timer.After(0, Guard(Pass))
end
Bag.Schedule = Schedule

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event, ...)
	if event == "QUEST_ACCEPTED" or event == "QUEST_TURNED_IN" or event == "QUEST_REMOVED" then
		-- QUEST_ACCEPTED: (questID) on this engine, (logIndex, questID) on older ones - the chain's id is any of them.
		local hit = false
		for k = 1, select("#", ...) do if IsChain((select(k, ...))) then hit = true end end
		if not hit then return end
		Schedule(event == "QUEST_TURNED_IN", event == "QUEST_ACCEPTED")
	elseif event == "BAG_UPDATE_DELAYED" then
		-- Only a change of the bag's own count matters (done with the bag / lost).
		if not Data() then return end
		local count = BagCount()
		if count ~= lastCount then lastCount = count Schedule(true) end
	elseif event == "PLAYER_REGEN_DISABLED" then
		fighting = true
		-- Rest in it first: hiding a secure button is allowed only until the lockdown starts. Then the card says why.
		HideRest()
		if view and view:IsShown() then Bag.Draw({}) end
	elseif event == "PLAYER_REGEN_ENABLED" then
		fighting = false
		if view and view:IsShown() and view.card.shownKind == "bag" then Bag.Draw({}) end
	elseif event == "BAG_UPDATE_COOLDOWN" then
		-- The bag's card only (Ready again in, Rest in it), never the whole tab.
		Bag.RefreshBag()
	elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
		-- Rest in it is placed in screen units: again over its slot.
		if view and view:IsShown() then PlaceRest() end
	else
		Schedule(false)
	end
end))
local EVENTS = { "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD",
	"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "BAG_UPDATE_COOLDOWN", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }

-- Only while the Sleeping Bag guide is on (plan 2026-10-12 Task 26): off, nothing listens and no pass runs (a full
-- pass on every loading screen and level-up before). The rested reminder (Modules/QoL/Reminders.lua) keeps its own
-- row and events; with the guide off it is not told by a pass when the chain ends (its own login look arms it).
function Bag.ArmEvents()
	events:UnregisterAllEvents()
	if not (DB().sleepingBag ~= false and Data() ~= nil) then return end
	for _, event in ipairs(EVENTS) do
		if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
end
Bag.Events = function() return events end

-- From Map and arrow's Refresh (a setting changed, the module started).
function Bag.Refresh()
	local db = DB()
	Bag.ArmEvents()
	if db.bagTrackerPlace ~= "free" then db.bagTrackerPlace = "dock" end
	if db.bagPins ~= "next" and db.bagPins ~= "all" then db.bagPins = "off" end
	state = nil
	local books = Books()
	if books and books.ArmNearby then books.ArmNearby() end
	if books and books.MinimapChanged then books.MinimapChanged() end
	Bag.DrawTracker(false)
	if tracker then PlaceTracker() end
	Redraw({})
	if Nav and Nav.RefreshPins then Nav.RefreshPins("sleepingBag") end
end

--------------------------------------------------------------------------------
-- /spookie bagprobe (read only): Well-Rested's aura and its tracking aura (id, name, stacks, duration, expiry), the
-- bag's cooldown, the chain's quest flags (character and account), and whether the other faction's starter quest is
-- offered (QUEST_DETAIL for it while the probe watches, until /reload). Prints one block to copy; writes nothing.
--------------------------------------------------------------------------------

local probeWatch
local function Probe()
	local data = Data()
	local out = { "bagprobe " .. tostring(ns.VERSION) .. ", level " .. tostring(UnitLevel("player")) .. ", " .. tostring(UnitFactionGroup("player")) }
	local function Add(line) out[#out + 1] = "  " .. line end
	local function Show(v) if issecret(v) then return "SECRET" end return tostring(v) end
	if Combat() then
		Add("auras: after combat (auras cannot be read by addon code in combat)")
	else
		local found = 0
		for index = 1, 40 do
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", index, "HELPFUL")
			if not ok or type(aura) ~= "table" then break end
			local id = aura.spellId
			local name = aura.name
			local watch = not issecret(id) and (id == data.aura or id == data.tracking)
			local named = not issecret(name) and type(name) == "string" and name:find("Rest") ~= nil
			if watch or named then
				found = found + 1
				Add(("aura %s %s: stacks %s, duration %s, expires %s (now %.1f)"):format(Show(id), Show(name), Show(aura.applications),
					Show(aura.duration), Show(aura.expirationTime), GetTime()))
			end
		end
		if found == 0 then Add(("no Well-Rested aura (%d / %d) on you now - unroll the bag and lie in it a minute, then probe again"):format(data.aura, data.tracking)) end
		local okSecret, secret = pcall(C_Secrets and C_Secrets.ShouldAurasBeSecret or function() return nil end)
		Add("auras secret now: " .. (okSecret and Show(secret) or "?"))
	end
	local okCd, start, duration, enable = pcall(C_Container.GetItemCooldown, data.item)
	-- Arithmetic only on plain numbers (a secret start or duration is shown as SECRET, never added).
	local plainStart = okCd and type(start) == "number" and not issecret(start) and start or nil
	local plainDuration = okCd and type(duration) == "number" and not issecret(duration) and duration or 0
	Add(("bag %d: in bags %s, with bank %s; cooldown start %s, duration %s, enable %s%s"):format(data.item, Show(C_Item.GetItemCount(data.item)),
		Show(C_Item.GetItemCount(data.item, true)), okCd and Show(start) or "error", okCd and Show(duration) or "-", okCd and Show(enable) or "-",
		plainStart and plainStart > 0 and (" (%.0f s left)"):format(plainStart + plainDuration - GetTime()) or ""))
	for _, q in ipairs(data.quests) do
		local okC, char = pcall(C_QuestLog.IsQuestFlaggedCompleted, q)
		local okA, account = pcall(C_QuestLog.IsQuestFlaggedCompletedOnAccount or function() return nil end, q)
		local okL, inLog = pcall(C_QuestLog.IsOnQuest, q)
		Add(("quest %d: done %s, on account %s, in log %s"):format(q, okC and Show(char) or "error", okA and Show(account) or "n/a", okL and Show(inLog) or "error"))
	end
	local mine = ns.MySide() == "H" and 79007 or 79008
	local other = mine == 79007 and 79008 or 79007
	Add(("other faction's starter %d: watching - click the other land's Burned-Out Remains (%s); a line follows if it is offered"):format(other,
		mine == 79007 and "Westfall 37.5, 50.7" or "The Barrens 46.4, 73.9"))
	if not probeWatch then
		probeWatch = CreateFrame("Frame")
		probeWatch:SetScript("OnEvent", Guard(function()
			local id = GetQuestID and GetQuestID()
			if type(id) == "number" and not issecret(id) and (id == 79007 or id == 79008) then
				ns.Print(("bagprobe: quest %d is offered to this %s character (QUEST_DETAIL)"):format(id, tostring(UnitFactionGroup("player"))))
			end
		end))
		if C_EventUtils.IsEventValid("QUEST_DETAIL") then probeWatch:RegisterEvent("QUEST_DETAIL") end
	end
	local s = Current()
	if s then Add(("state: %d of %d, current %s, started %s, bag %s, Rekindle %s"):format(s.count, s.total, tostring(s.current), tostring(s.started), s.bag, s.optional)) end
	-- The tab's two new pieces of art (sleeping-bag-v2 Spec: probe, with their fallbacks).
	local function Known(atlas) local ok, info = pcall(C_Texture.GetAtlasInfo, atlas) return ok and type(info) == "table" end
	Add(("art: campfire painting %s %s (else the stone alone); rested fill %s %s (else the XP bar file in rested blue)"):format(
		Bag.PROBE_ART.painting, Known(Bag.PROBE_ART.painting) and "yes" or "NO", Bag.PROBE_ART.rested, Known(Bag.PROBE_ART.rested) and "yes" or "NO"))
	for _, line in ipairs(out) do print(line) end
	return out
end
Bag.Probe = Probe

-- /spookie bag and /spookie probe sleepingbag (old name /spookie bagprobe).
ns.Slash.Register("bag", function() Guard(Bag.Open)() end, "the Sleeping Bag window")
ns.Slash.Probe("sleepingbag", function() Guard(Probe)() end, "the Sleeping Bag quest's state, step by step", "bagprobe")
