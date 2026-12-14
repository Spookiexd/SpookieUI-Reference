-- The rare card (v2, approved 2026-10-09; docs/mockups/rare-tooltip-v2.html and its Spec section): one card for a rare
-- mob, the same from a world map pin (Rares.lua PinData: data.card), a minimap pin (RaresMinimap.lua) and the rare
-- target button (Rares.lua Build). It replaced the pin's GameTooltip lines and the TooltipModel area under them.
--
-- In the game's language (docs/DESIGN.md 1): Blizzard's tooltip look (TooltipBackdropTemplate, Friz, gold labels,
-- quality colours), a dragon ring with the level as the badge (the map pins had it too until 0.99.90), a stage with
-- the creature's model on biome art. Our own frame on UIParent in the TOOLTIP strata, clamped to the screen, taking no
-- mouse (the pins under it stay pointable).
-- Built once; every show fills the same regions.
--
-- Layout in UI units (Card.Layout, pure, the harness checks it):
--   width 340 with a model, 264 without; height from the content, never changed while shown.
--   badge  the portrait dragon at 0.4 of its art: rare 40 x 40 at (7, 6), elite 44 x 36 at (5, 8); disc r 9.8, rim
--          r 9.4 in the difficulty colour, the level (Arial Narrow 13, cream, outline) in the disc.
--   name   x 54, top 12, GameTooltipHeaderText; rare HIGHLIGHT_FONT_COLOR, rare elite NORMAL_FONT_COLOR.
--   type   x 54, top 31: "Humanoid (Rare)" (the rank in GRAY_FONT_COLOR); right-aligned 10 from the edge the level
--          against yours ("3 levels above you", "Your level", "2 levels below you") in the difficulty colour.
--   stage  tall 108 x 136 at (W - 116, 52), facts beside it; wide (W - 16) x 112 at (8, 52), facts under it. Wide when
--          the model's turning span is over 1.2 x its height (ModelFit bounds), else - bounds not known yet - for a
--          Beast or Dragonkin. Art by the zone's biome (STAGES below), the model framed by UI/ModelFit.lua.
--   facts  label x 10 (gold), value x 70 (white), 16 per line, cut with "..." 8 before a tall stage:
--          Where (zone; how it moves, or what the map shows while selected), Respawn - or Dead "3 h ago" with "back
--          in 9-21 h" - Seen, Tame (hunters), Quest (an objective in the quest log names it), Drops "World drops only".
--   drops  6 under the facts: "Drops" + a gold hairline, rows 22 apart: icon 18 in the quality's loot border 22, the
--          name in its quality colour, the chance right-aligned; at most 3 (Data/RareDrops.lua).
--   footer 8 under the last part: the left-click icon 14 + "Guide me" (11, grey); a source note right-aligned.
--
-- Motion (UI/Motion.lua; Reduce motion = the end state; in combat none of it):
--   arrive 100 ms, alpha 0 -> 1 and 4 units in from the pin's side, ease-out. Leave 80 ms alpha out, ease-in; the
--   model stops at once. Shown again within 150 ms of a hide (pin to pin): the content swaps, the card jumps, nothing
--   replays. The model opens on the three-quarter view (0.6 rad), rests 500 ms, eases up over 800 ms, then turns
--   0.35 rad/s about its own axis (the stage's OnUpdate, set only while shown and allowed to move). A model that
--   loads after the card: the stage is there at once, the model fades in over 120 ms.

local _, ns = ...

local Motion, Style = ns.Motion, ns.Style
local Card = {}
ns.RareCard = Card

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("rare card")

Card.W_MODEL, Card.W_PLAIN = 340, 264
local PAD, TOP_BAND = 10, 52          -- side padding; the header's height (the stage and the facts start under it)
local HEADER_X = 54                     -- the header's texts start right of the badge
local TALL_W, TALL_H, WIDE_H = 108, 136, 112
local STAGE_INSET = 8                 -- a stage's distance from the card's edge; and from the facts beside it
local LINE_H, VALUE_X = 16, 70
local DROPS_HEAD, DROP_ROW, MAX_DROPS = 18, 22, 3
local FOOT_H, FOOT_PAD = 14, 9
local GAP = 6                         -- between the pin and the card
local EDGE = 4                        -- the card keeps this far inside the screen
local WIDE_RATIO = 1.2
Card.ARRIVE, Card.LEAVE, Card.HOP, Card.LATE, Card.SLIDE = 0.1, 0.08, 0.15, 0.12, 4
Card.FACING, Card.SPIN, Card.REST, Card.RAMP = 0.6, 0.35, 0.5, 0.8

local MAP_MEDIA = Style.MEDIA .. "Map\\"
local BADGE = {
	rare = { w = 40, h = 40, x = 7, y = 6, cx = 20.2, cy = 20.6, file = MAP_MEDIA .. "PortraitDragon.png", coords = { 0, 200 / 256, 0, 200 / 256 } },
	elite = { w = 44, h = 36, x = 5, y = 8, cx = 20, cy = 18.6, file = MAP_MEDIA .. "PortraitDragonElite.png", coords = { 0, 220 / 256, 0, 180 / 256 } },
}
local DISC_R, RIM_R = 9.8, 9.4
local NUMBER_FONT, NUMBER_SIZE, NUMBER_COLOR = "Fonts\\ARIALN.TTF", 13, { 1, 0.96, 0.86 }

local function Color(global, r, g, b)
	local c = _G[global]
	if type(c) == "table" and c.r then return { c.r, c.g, c.b } end
	return { r, g, b }
end
local GOLD = Color("NORMAL_FONT_COLOR", 1, 0.82, 0)
local WHITE = Color("HIGHLIGHT_FONT_COLOR", 1, 1, 1)
local GREY = Color("GRAY_FONT_COLOR", 0.5, 0.5, 0.5)
local QUEST_YELLOW = { 1, 1, 0 }
local function Muted(text) return ns.Hex(GREY) .. text .. "|r" end

local function Number(value)
	if type(value) == "number" and not issecretvalue(value) and value == value then return value end
	return nil
end

--------------------------------------------------------------------------------
-- Words (pure: the harness checks them)
--------------------------------------------------------------------------------

-- The level against yours: "3 levels above you", "1 level above you", "Your level", "2 levels below you".
function Card.DifficultyText(level, mine)
	level, mine = Number(level), Number(mine)
	if not (level and mine) then return nil end
	local d = level - mine
	if d == 0 then return "Your level" end
	local n = math.abs(d)
	return ("%d %s %s you"):format(n, n == 1 and "level" or "levels", d > 0 and "above" or "below")
end

-- 2 -> "2", 1.5 -> "1.5" (one decimal at most).
local function Short(value) return (("%.1f"):format(value):gsub("%.0$", "")) end

-- A duration: whole hours from 2 h ("12"), one decimal from 1 h ("1.5"), whole minutes under it ("40", at least 1).
local function Part(seconds)
	if seconds >= 7200 then return tostring(math.floor(seconds / 3600 + 0.5)), "h" end
	if seconds >= 3600 then return Short(seconds / 3600), "h" end
	return tostring(math.max(1, math.floor(seconds / 60 + 0.5))), "min"
end

-- "12-24 h", "15 h", "40 min", "40 min-2 h"; nil without a usable low end. A high end at or under the low one is left out.
function Card.SpanText(low, high)
	low, high = Number(low), Number(high)
	if not low or low <= 0 then return nil end
	if high and high <= low then high = nil end
	local a, ua = Part(low)
	if not high then return a .. " " .. ua end
	local b, ub = Part(high)
	if a == b and ua == ub then return a .. " " .. ua end
	if ua == ub then return a .. "-" .. b .. " " .. ub end
	return a .. " " .. ua .. "-" .. b .. " " .. ub
end

-- "just now", "12 min ago", "3 h ago", "2 d ago".
function Card.AgoText(seconds)
	seconds = Number(seconds) or 0
	if seconds < 60 then return "just now" end
	if seconds < 3600 then return math.floor(seconds / 60) .. " min ago" end
	if seconds < 48 * 3600 then return math.floor(seconds / 3600) .. " h ago" end
	return math.floor(seconds / 86400) .. " d ago"
end

--------------------------------------------------------------------------------
-- What the card says (Card.Content, pure but for the quest log and item names)
--------------------------------------------------------------------------------

local function Levels(rare)
	local low, high = tostring(rare.level or ""):match("^(%d+)%-(%d+)$")
	if low then return tonumber(low), tonumber(high) end
	local one = tonumber(rare.level)
	return one, one
end
Card.Levels = Levels

local function PlayerLevel()
	local mine = UnitLevel and UnitLevel("player")
	return Number(mine)
end

-- How many spawn points and patrols, from the packed data's counts (Rares.SpawnCount / PathCount: nothing decoded).
local function Counts(rare)
	local Rares = ns.Rares
	return Rares.SpawnCount(rare), Rares.PathCount(rare)
end

-- How it moves, as the Where row's second line.
local function HowText(rare)
	local spawns, paths = Counts(rare)
	if paths > 0 then return "Patrols" end
	if spawns > 1 then return (rare.oneAtATime and "One of %d spawn points" or "Spawns at %d places"):format(spawns) end
	if rare.wander then return "Wanders near here" end
	return "Stands here"
end

-- The quest whose objective names it: "<title> 0/1" (title in quest yellow, the count grey), or nil. Read from the
-- player's quest log on each show (a few dozen entries); any failure is "none".
local function QuestText(rare)
	local log = C_QuestLog
	if not (log and log.GetNumQuestLogEntries and log.GetInfo and log.GetQuestObjectives and type(rare.name) == "string") then return nil end
	local ok, count = pcall(log.GetNumQuestLogEntries)
	count = ok and Number(count) or 0
	for i = 1, count do
		local okInfo, info = pcall(log.GetInfo, i)
		if okInfo and type(info) == "table" and not info.isHeader and Number(info.questID) and type(info.title) == "string" then
			local okObj, objectives = pcall(log.GetQuestObjectives, info.questID)
			for _, o in ipairs(okObj and type(objectives) == "table" and objectives or {}) do
				if type(o) == "table" and type(o.text) == "string" and not issecretvalue(o.text) and o.text:find(rare.name, 1, true) then
					local have, need = Number(o.numFulfilled), Number(o.numRequired)
					local tail = (have and need) and (" " .. Muted(have .. "/" .. need)) or ""
					return ns.Hex(QUEST_YELLOW) .. info.title .. "|r" .. tail
				end
			end
		end
	end
	return nil
end

-- The notable drops (Data/RareDrops.lua): { { id, quality, chance, name }, ... } or nil.
local function Drops(rare)
	local all = ns.Data and ns.Data.RareDrops
	local list = all and rare.id and all[rare.id]
	if type(list) ~= "table" or #list == 0 then return nil end
	local out = {}
	for i = 1, math.min(MAX_DROPS, #list) do
		local d = list[i]
		out[i] = { id = d[1], quality = d[2], chance = d[3], name = d[4] }
	end
	return out
end
Card.Drops = Drops

-- opts: selected (its path or spawn points are on the map), sighting ({ seen, dead } server times, Rares.Sighting),
-- now (server time), hunter, quest (false: do not read the quest log), footer, mine (your level).
-- Returns { name, nameColor, elite, level (the badge's number), typeText, diffText, diffColor, rows = { { label,
-- value, value2 } }, drops, footer, note }.
function Card.Content(rare, opts)
	opts = opts or {}
	local low, high = Levels(rare)
	local mine = opts.mine or PlayerLevel()
	local c = { name = rare.name or "?", elite = rare.elite and true or false, level = low }
	c.nameColor = c.elite and GOLD or WHITE
	local rank = rare.rankText or (rare.elite and "Rare Elite" or "Rare")
	local kind = rare.type and rare.type ~= "Not specified" and rare.type or nil
	c.typeText = kind and (kind .. " " .. Muted("(" .. rank .. ")")) or Muted(rank)
	c.diffText = high and Card.DifficultyText(high, mine) or nil
	if high and ns.Rares and ns.Rares.LevelColor then
		local r, g, b = ns.Rares.LevelColor(high)
		c.diffColor = { r, g, b }
	end
	local rows = {}
	local how = HowText(rare)
	if opts.selected then
		local spawns, paths = Counts(rare)
		if paths > 0 then how = "Patrol on the map"
		elseif spawns > 1 then how = "Spawn points on the map" end
	end
	if rare.zone then rows[#rows + 1] = { "Where", rare.zone, how } else rows[#rows + 1] = { "Where", how } end
	-- Seen dead and its respawn window not over yet: Dead with the time left. Seen alive since: Seen instead.
	local s, now = opts.sighting or {}, Number(opts.now)
	local seen, dead = Number(s.seen), Number(s.dead)
	local deadRow = false
	if now and dead and not (seen and seen > dead) then
		local ago = now - dead
		local low2, high2 = Number(rare.respawn), Number(rare.respawnMax)
		local over = low2 and (ago >= (high2 and high2 > low2 and high2 or low2))
		if not over then
			deadRow = true
			local back
			if low2 then
				local left, right = low2 - ago, high2 and high2 > low2 and (high2 - ago) or nil
				if left > 0 then back = "back in " .. Card.SpanText(left, right)
				elseif right then back = "back within " .. Card.SpanText(right) end
			end
			rows[#rows + 1] = { "Dead", Card.AgoText(ago), back and Muted(back) or nil }
		end
	end
	if not deadRow then
		local respawn = Card.SpanText(rare.respawn, rare.respawnMax)
		if respawn then rows[#rows + 1] = { "Respawn", respawn } end
	end
	if now and seen and not deadRow and now - seen >= 0 then rows[#rows + 1] = { "Seen", Card.AgoText(now - seen) } end
	if opts.hunter and rare.tame then
		rows[#rows + 1] = { "Tame", "Tameable" .. (rare.family and (" " .. rare.family:lower()) or "") }
	end
	local quest = opts.quest ~= false and QuestText(rare) or nil
	if quest then rows[#rows + 1] = { "Quest", quest } end
	c.drops = Drops(rare)
	if not c.drops then rows[#rows + 1] = { "Drops", Muted("World drops only") } end
	c.rows = rows
	c.footer = opts.footer or "Guide me"
	-- Where a Forever change or position comes from, short (the map's old tooltip line, now the footer's note).
	local note = type(rare.sourceNote) == "string" and rare.sourceNote or ""
	if rare.unconfirmed then c.note = "Not confirmed in game"
	elseif note:find("player pins", 1, true) then c.note = "Position: Wowhead pins" end
	return c
end

--------------------------------------------------------------------------------
-- Where things go (Card.Layout, Card.Shape, Card.PlaceFor: pure)
--------------------------------------------------------------------------------

-- "tall" or "wide" for a model, by its bounds when ModelFit has them (turning span over 1.2 x height: wide), else by type.
function Card.Shape(rare)
	local display = Number(rare.display)
	local b = display and ns.ModelFit and ns.ModelFit.Bounds and ns.ModelFit.Bounds(display)
	if type(b) == "table" and Number(b.h) and b.h > 0 and Number(b.span) then
		return b.span / b.h > WIDE_RATIO and "wide" or "tall"
	end
	return (rare.type == "Beast" or rare.type == "Dragonkin") and "wide" or "tall"
end

-- content (Card.Content), shape ("tall" / "wide" / nil: no model), minW (the header's own width, Card.Show) -> every
-- number the card is drawn with. The card is never narrower than its header: report 20261013-181447 had "..."
-- cut beside "19 levels below you" at the fixed width.
function Card.Layout(content, shape, minW)
	local L = { shape = shape }
	L.w = math.max(shape and Card.W_MODEL or Card.W_PLAIN, math.ceil(minW or 0))
	if shape == "tall" then
		L.stage = { x = L.w - STAGE_INSET - TALL_W, y = TOP_BAND, w = TALL_W, h = TALL_H }
	elseif shape == "wide" then
		L.stage = { x = STAGE_INSET, y = TOP_BAND, w = L.w - 2 * STAGE_INSET, h = WIDE_H }
	end
	local lines = 0
	for _, row in ipairs(content.rows) do lines = lines + (row[3] and 2 or 1) end
	L.factsTop = shape == "wide" and (TOP_BAND + WIDE_H + 8) or (TOP_BAND + 2)
	L.valueRight = shape == "tall" and (L.stage.x - STAGE_INSET) or (L.w - PAD)
	local y = L.factsTop + lines * LINE_H + 6
	local n = content.drops and #content.drops or 0
	if n > 0 then
		L.dropsTop = y
		y = y + DROPS_HEAD + n * DROP_ROW - 2
	end
	y = math.max(y, shape == "tall" and (TOP_BAND + TALL_H) or 0) + 8
	L.footY = y + 2
	L.h = L.footY + FOOT_H + FOOT_PAD
	return L
end

-- Beside the owner: GAP to its right, top 4 above its top; on its left when the right side would leave the screen
-- (flipped); kept EDGE inside the screen up and down. Owner edges and the screen in the card parent's units, y up.
-- Returns left, top, flipped.
function Card.PlaceFor(ownerLeft, ownerRight, ownerTop, w, h, screenW, screenH)
	local left, flipped = ownerRight + GAP, false
	if left + w > screenW - EDGE then left, flipped = ownerLeft - GAP - w, true end
	if left < EDGE then left = EDGE end
	local top = ownerTop + 4
	top = math.max(h + EDGE, math.min(top, screenH - EDGE))
	return left, top, flipped
end

-- The model's turn at t seconds after the show (radians past the three-quarter view): still for REST, then the speed
-- rises evenly to SPIN over RAMP, then a constant SPIN.
function Card.TurnAngle(t)
	t = Number(t) or 0
	if t <= Card.REST then return 0 end
	local u = t - Card.REST
	if u < Card.RAMP then return Card.SPIN * u * u / (2 * Card.RAMP) end
	return Card.SPIN * Card.RAMP / 2 + Card.SPIN * (u - Card.RAMP)
end

--------------------------------------------------------------------------------
-- The stage art: the zone's biome (AlliedRace unlocking frame model backgrounds and the c60 collections background,
-- by file id + texture coordinates from UiTextureAtlasMember, build 1.60.1.70245). Each sheet is tried once: a
-- SetTexture that fails falls back to the collections background, then to plain dark (/spookie rareprobe lists it).
--------------------------------------------------------------------------------

local SHEETS = { [1699828] = { 2048, 1024 }, [1721812] = { 2048, 1024 }, [8426745] = { 1024, 1024 } }
-- name = { file id, left, right, top, bottom } in the sheet's pixels
local STAGES = {
	zandalari = { 1721812, 1265, 1579, 1, 579 }, darkirondwarf = { 1699828, 1, 315, 1, 579 },
	vulpera = { 1721812, 949, 1263, 1, 579 }, highmountain = { 1699828, 317, 631, 1, 579 },
	kultiran = { 1721812, 1, 315, 1, 579 }, nightborne = { 1699828, 633, 947, 1, 579 },
	voidelf = { 1699828, 949, 1263, 1, 579 }, mechagnome = { 1721812, 633, 947, 1, 579 },
	collections = { 8426745, 1, 414, 1, 530 },
}
local BIOME = {}
for stage, zones in pairs({
	zandalari = { "Stranglethorn Vale", "Swamp of Sorrows", "Un'Goro Crater", "Feralas" },
	darkirondwarf = { "Burning Steppes", "Searing Gorge", "Blasted Lands" },
	vulpera = { "Tanaris", "Silithus", "Desolace", "Badlands", "The Barrens", "Thousand Needles", "Durotar" },
	highmountain = { "Alterac Mountains", "The Hinterlands", "Stonetalon Mountains", "Mulgore", "Dun Morogh", "Loch Modan",
		"Redridge Mountains", "Arathi Highlands", "Winterspring" },
	kultiran = { "Elwynn Forest", "Westfall", "Duskwood", "Wetlands", "Silverpine Forest", "Hillsbrad Foothills", "Tirisfal Glades",
		"Dustwallow Marsh", "Darkshore" },
	nightborne = { "Ashenvale", "Felwood", "Azshara", "Teldrassil", "Moonglade" },
	voidelf = { "Western Plaguelands", "Eastern Plaguelands", "Deadwind Pass" },
}) do
	for _, zone in ipairs(zones) do BIOME[zone] = stage end
end
local STAGE_OF_NPC = { [8503] = "mechagnome" } -- Gibblewilt, at Gnomeregan's doors

function Card.StageOf(rare)
	if rare.id and STAGE_OF_NPC[rare.id] then return STAGE_OF_NPC[rare.id] end
	if rare.type == "Mechanical" then return "mechagnome" end
	return rare.zone and BIOME[rare.zone] or "collections"
end

-- The part of a stage's art that covers a w x h box (cut at the sides or top and bottom, never stretched), as texture
-- coordinates in its sheet; posY: where the cut sits up and down (0 top, 1 bottom).
function Card.StageCoords(stage, w, h, posY)
	local s = STAGES[stage]
	local sheet = s and SHEETS[s[1]]
	if not sheet then return nil end
	local l, r, t, b = s[2], s[3], s[4], s[5]
	local aw, ah, a = r - l, b - t, w / h
	if a > aw / ah then
		local vh = aw / a
		local y0 = t + (ah - vh) * posY
		return { l / sheet[1], r / sheet[1], y0 / sheet[2], (y0 + vh) / sheet[2] }
	end
	local vw = ah * a
	local x0 = l + (aw - vw) / 2
	return { x0 / sheet[1], (x0 + vw) / sheet[1], t / sheet[2], b / sheet[2] }
end

local sheetLoads = {} -- file id -> true / false: whether SetTexture took it (/spookie rareprobe)

-- A stage's sheet file id (nil for none), for another stage of the same art (the Farming side panel,
-- Modules/Farming/Panel.lua: with Card.StageOf and Card.StageCoords).
function Card.StageFile(stage)
	local s = STAGES[stage]
	return s and s[1] or nil
end

-- Puts a stage's art on the texture (and its brightening copy); returns the stage drawn, "dark" when none could be.
local function SetStageArt(f, stage, w, h, tall)
	local tries = { stage, "collections" }
	for _, name in ipairs(tries) do
		local s = STAGES[name]
		local fid = s and s[1]
		if fid and sheetLoads[fid] ~= false then
			local ok, success = pcall(f.stageArt.SetTexture, f.stageArt, fid)
			sheetLoads[fid] = ok and success ~= false
			if sheetLoads[fid] then
				local c = Card.StageCoords(name, w, h, tall and 0.72 or 0.86)
				for _, t in ipairs({ f.stageArt, f.stageLift }) do
					if t ~= f.stageArt then t:SetTexture(fid) end
					t:SetTexCoord(c[1], c[2], c[3], c[4])
					t:Show()
				end
				return name
			end
		end
	end
	f.stageArt:Hide()
	f.stageLift:Hide()
	return "dark"
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local card

local function FontString(parent, object, size, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY", object)
	if size then
		local ok, path = pcall(fs.GetFont, fs)
		Style.SetFont(fs, ok and path or "Fonts\\FRIZQT__.TTF", size, nil)
	end
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function Gradient(texture, orientation, fromA, toA)
	texture:SetColorTexture(1, 1, 1, 1)
	if texture.SetGradient and CreateColor then
		texture:SetGradient(orientation, CreateColor(0.03, 0.03, 0.04, fromA), CreateColor(0.03, 0.03, 0.04, toA))
	else
		texture:SetColorTexture(0.03, 0.03, 0.04, (fromA + toA) / 2)
	end
end

local Turn
local function ModelLoaded(model)
	local f = card
	if not (f and f:IsShown() and f.model == model and f.modelPending) then return end
	f.modelPending = false
	if Motion.reduced or InCombatLockdown() then model:SetAlpha(1) return end
	Motion.Run(f, "late", Card.LATE, 0, function(p) model:SetAlpha(p) end)
end

local function Build()
	if card then return card end
	local f = CreateFrame("Frame", nil, UIParent, "TooltipBackdropTemplate")
	f:SetFrameStrata("TOOLTIP")
	f:SetClampedToScreen(true)
	f:EnableMouse(false)
	f:Hide()
	-- Its state, every field set here (never read unset): owner and rare while shown, leaving while it fades out,
	-- hiddenAt (GetTime of the last hide, for pin to pin), modelPending (a model still loading), place, the turn.
	f.owner, f.rare, f.leaving, f.hiddenAt, f.modelPending, f.place = false, false, false, false, false, false
	f.turnTime, f.facing, f.content, f.layout, f.stageDrawn = 0, Card.FACING, false, false, false

	-- The badge: the dragon round a dark disc, its rim in the difficulty colour, the level in the disc.
	local badge = CreateFrame("Frame", nil, f)
	badge:SetFrameLevel(f:GetFrameLevel() + 2)
	f.badge = badge
	f.disc = badge:CreateTexture(nil, "BACKGROUND", nil, 1)
	f.disc:SetTexture(MAP_MEDIA .. "Dot.png")
	f.disc:SetVertexColor(0.05, 0.05, 0.06, 0.94)
	f.disc:SetSize(DISC_R * 2, DISC_R * 2)
	f.rim = badge:CreateTexture(nil, "BORDER")
	f.rim:SetTexture(MAP_MEDIA .. "DiscRim.png")
	f.rim:SetSize(RIM_R * 2, RIM_R * 2)
	f.dragon = badge:CreateTexture(nil, "ARTWORK")
	f.levelText = badge:CreateFontString(nil, "OVERLAY")
	Style.SetFont(f.levelText, NUMBER_FONT, NUMBER_SIZE, "OUTLINE")
	f.levelText:SetTextColor(NUMBER_COLOR[1], NUMBER_COLOR[2], NUMBER_COLOR[3])

	f.name = FontString(f, "GameTooltipHeaderText")
	f.name:SetPoint("TOPLEFT", HEADER_X, -12)
	f.name:SetPoint("RIGHT", f, "RIGHT", -PAD, 0)
	f.diff = FontString(f, "GameTooltipText")
	f.diff:SetPoint("TOPRIGHT", -PAD, -31)
	f.diff:SetJustifyH("RIGHT")
	f.kind = FontString(f, "GameTooltipText")
	f.kind:SetPoint("TOPLEFT", HEADER_X, -31)
	f.kind:SetPoint("RIGHT", f.diff, "LEFT", -6, 0)

	-- The stage: art, a brightening copy (ADD), edge fades, a ground shadow, the model, a faint 1-unit edge.
	local stage = CreateFrame("Frame", nil, f)
	stage:SetFrameLevel(f:GetFrameLevel() + 1)
	f.stage = stage
	local back = stage:CreateTexture(nil, "BACKGROUND")
	back:SetAllPoints()
	back:SetColorTexture(0.02, 0.02, 0.02, 1)
	f.stageArt = stage:CreateTexture(nil, "BACKGROUND", nil, 1)
	f.stageArt:SetAllPoints()
	f.stageLift = stage:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.stageLift:SetAllPoints()
	f.stageLift:SetBlendMode("ADD")
	f.stageLift:SetAlpha(0.6)
	f.fades = {}
	for i, spec in ipairs({ { "LEFT", "HORIZONTAL", 0.7, 0 }, { "RIGHT", "HORIZONTAL", 0, 0.7 }, { "TOP", "VERTICAL", 0, 0.7 }, { "BOTTOM", "VERTICAL", 0.8, 0 } }) do
		local t = stage:CreateTexture(nil, "BORDER")
		Gradient(t, spec[2], spec[3], spec[4])
		t.side = spec[1]
		f.fades[i] = t
	end
	f.shadow = stage:CreateTexture(nil, "ARTWORK")
	f.shadow:SetTexture(Style.MEDIA .. "LFG\\SoftDisc.png")
	f.shadow:SetVertexColor(0, 0, 0, 0.65)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, stage)
	if ok and model and model.SetDisplayInfo then
		model:SetPoint("TOPLEFT", 1, -1)
		model:SetPoint("BOTTOMRIGHT", -1, 1)
		if model.EnableMouse then model:EnableMouse(false) end
		if model.HasScript and model:HasScript("OnModelLoaded") then model:SetScript("OnModelLoaded", Guard(ModelLoaded)) end
		-- After the SetScript above (Attach hooks onto it): every fit turns it back to where the turn has got to.
		ns.ModelFit.Attach(model, function(self) Turn(self, f.facing or Card.FACING) end)
		f.model = model
	end
	local over = CreateFrame("Frame", nil, stage)
	over:SetAllPoints()
	over:SetFrameLevel(stage:GetFrameLevel() + 3)
	f.stageEdge = Style.Border(over, "line", "OVERLAY")
	f.stageEdge:SetRGBA(1, 1, 1, 0.1)
	stage:SetScript("OnUpdate", nil)

	f.labels, f.values = {}, {}
	f.dropsLabel = FontString(f, "GameTooltipText")
	f.dropsLabel:SetText("Drops")
	f.dropsLabel:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	f.rule = f:CreateTexture(nil, "ARTWORK")
	f.rule:SetColorTexture(1, 1, 1, 1)
	if f.rule.SetGradient and CreateColor then
		f.rule:SetGradient("HORIZONTAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.35), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.05))
	end
	f.rule:SetHeight(1)
	f.items = {}
	f.mouse = f:CreateTexture(nil, "ARTWORK")
	f.mouse:SetSize(FOOT_H, FOOT_H)
	f.footer = FontString(f, "GameTooltipText", 11)
	f.footer:SetTextColor(GREY[1], GREY[2], GREY[3])
	f.note = FontString(f, "GameTooltipText", 11)
	f.note:SetTextColor(GREY[1], GREY[2], GREY[3])
	f.note:SetJustifyH("RIGHT")
	f:SetScript("OnHide", function(self)
		self:SetScript("OnUpdate", nil)
		self.stage:SetScript("OnUpdate", nil)
		self.owner, self.rare, self.leaving = false, false, false
		if self.model then pcall(self.model.ClearModel, self.model) end
	end)
	card = f
	return f
end

Turn = function(model, radians)
	if model.SetRotation then model:SetRotation(radians, false) elseif model.SetFacing then model:SetFacing(radians) end
end

local function Label(f, i)
	local fs = f.labels[i]
	if not fs then
		fs = FontString(f, "GameTooltipText")
		fs:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
		f.labels[i] = fs
	end
	return fs
end

local function Value(f, i)
	local fs = f.values[i]
	if not fs then
		fs = FontString(f, "GameTooltipText")
		fs:SetTextColor(WHITE[1], WHITE[2], WHITE[3])
		f.values[i] = fs
	end
	return fs
end

local BORDER_ATLAS = { [1] = "loottab-set-itemborder-white", [2] = "loottab-set-itemborder-green", [3] = "loottab-set-itemborder-blue",
	[4] = "loottab-set-itemborder-purple", [5] = "loottab-set-itemborder-orange" }

-- The quality's colour (C_Item.GetItemQualityColor, as the Auction House pages), uncommon green without it.
local function QualityColor(q)
	if C_Item and C_Item.GetItemQualityColor then
		local ok, r, g, b = pcall(C_Item.GetItemQualityColor, q)
		if ok and Number(r) then return r, g, b end
	end
	return 0.12, 1, 0
end

local function ItemRow(f, i)
	local row = f.items[i]
	if row then return row end
	row = {}
	row.icon = f:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(18, 18)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.border = f:CreateTexture(nil, "ARTWORK", nil, 1)
	row.border:SetSize(22, 22)
	row.border:SetPoint("CENTER", row.icon, "CENTER")
	row.name = FontString(f, "GameTooltipText")
	row.chance = FontString(f, "GameTooltipText")
	row.chance:SetJustifyH("RIGHT")
	row.chance:SetTextColor(WHITE[1], WHITE[2], WHITE[3])
	f.items[i] = row
	return row
end

local function HasAtlas(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return type(info) == "table"
end

local function At(region, f, x, y)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
end

-- Fills every region from the content and the layout.
local function Draw(f, c, L)
	f:SetSize(L.w, L.h)
	-- badge
	local b = c.elite and BADGE.elite or BADGE.rare
	f.badge:ClearAllPoints()
	f.badge:SetPoint("TOPLEFT", f, "TOPLEFT", b.x, -b.y)
	f.badge:SetSize(b.w, b.h)
	f.dragon:SetTexture(b.file, nil, nil, "TRILINEAR")
	f.dragon:SetTexCoord(b.coords[1], b.coords[2], b.coords[3], b.coords[4])
	f.dragon:SetAllPoints()
	for _, t in ipairs({ f.disc, f.rim }) do
		t:ClearAllPoints()
		t:SetPoint("CENTER", f.badge, "TOPLEFT", b.cx, -b.cy)
	end
	if c.diffColor then
		f.rim:SetVertexColor(c.diffColor[1], c.diffColor[2], c.diffColor[3], 1)
		f.rim:Show()
	else
		f.rim:Hide()
	end
	f.levelText:ClearAllPoints()
	f.levelText:SetPoint("CENTER", f.disc, "CENTER", 0.5, -1)
	f.levelText:SetText(c.level and tostring(c.level) or "?")
	-- header
	f.name:SetText(c.name)
	f.name:SetTextColor(c.nameColor[1], c.nameColor[2], c.nameColor[3])
	f.kind:SetText(c.typeText)
	f.kind:SetTextColor(WHITE[1], WHITE[2], WHITE[3])
	f.diff:SetText(c.diffText or "")
	local dc = c.diffColor or WHITE
	f.diff:SetTextColor(dc[1], dc[2], dc[3])
	-- stage
	if L.stage then
		local s = L.stage
		f.stage:ClearAllPoints()
		f.stage:SetPoint("TOPLEFT", f, "TOPLEFT", s.x, -s.y)
		f.stage:SetSize(s.w, s.h)
		f.stageDrawn = SetStageArt(f, Card.StageOf(f.rare or {}), s.w, s.h, L.shape == "tall")
		for _, t in ipairs(f.fades) do
			t:ClearAllPoints()
			if t.side == "LEFT" or t.side == "RIGHT" then
				t:SetPoint("TOP" .. t.side)
				t:SetPoint("BOTTOM" .. t.side)
				t:SetWidth(s.w * 0.12)
			else
				t:SetPoint(t.side .. "LEFT")
				t:SetPoint(t.side .. "RIGHT")
				t:SetHeight(s.h * (t.side == "TOP" and 0.18 or 0.2))
			end
		end
		-- the ground under the feet: ModelFit stands the model 8 % of the box above its floor
		f.shadow:ClearAllPoints()
		f.shadow:SetPoint("CENTER", f.stage, "BOTTOM", 0, s.h * 0.08)
		f.shadow:SetSize(math.min(s.w, s.h) * 0.62, 12)
		f.stage:Show()
	else
		f.stage:Hide()
	end
	-- facts
	local line = 0
	for i, row in ipairs(c.rows) do
		local y = L.factsTop + 2 + line * LINE_H
		local label = Label(f, i)
		At(label, f, PAD, y)
		label:SetText(row[1])
		label:Show()
		for k = 2, 3 do
			local index = (i - 1) * 2 + (k - 1)
			local v = Value(f, index)
			if row[k] then
				At(v, f, VALUE_X, L.factsTop + 2 + line * LINE_H)
				v:SetWidth(L.valueRight - VALUE_X)
				v:SetText(row[k])
				v:Show()
				line = line + 1
			else
				v:Hide()
			end
		end
	end
	for i = #c.rows + 1, #f.labels do f.labels[i]:Hide() end
	for i = #c.rows * 2 + 1, #f.values do f.values[i]:Hide() end
	-- drops
	local n = c.drops and #c.drops or 0
	if n > 0 then
		local right = L.valueRight
		At(f.dropsLabel, f, PAD, L.dropsTop + 1)
		f.dropsLabel:Show()
		f.rule:ClearAllPoints()
		f.rule:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + 44, -(L.dropsTop + 7))
		f.rule:SetWidth(math.max(1, right - PAD - 44))
		f.rule:Show()
		for i, d in ipairs(c.drops) do
			local row = ItemRow(f, i)
			local y = L.dropsTop + DROPS_HEAD + (i - 1) * DROP_ROW
			At(row.icon, f, PAD + 2, y)
			local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(d.id)
			row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
			local atlas = BORDER_ATLAS[d.quality]
			if atlas and HasAtlas(atlas) then
				row.border:SetAtlas(atlas)
				row.border:SetVertexColor(1, 1, 1, 1)
			else
				row.border:SetTexture("Interface\\Common\\WhiteIconFrame")
				row.border:SetVertexColor(QualityColor(d.quality))
			end
			local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(d.id)
			row.name:SetText(type(name) == "string" and not issecretvalue(name) and name or d.name or ("Item " .. d.id))
			row.name:SetTextColor(QualityColor(d.quality))
			At(row.name, f, PAD + 2 + 26, y + 3)
			row.name:SetWidth(math.max(1, right - (PAD + 2) - 26 - 34))
			row.chance:ClearAllPoints()
			row.chance:SetPoint("TOPRIGHT", f, "TOPLEFT", right, -(y + 3))
			row.chance:SetText(Short(d.chance) .. "%")
			for _, r in ipairs({ row.icon, row.border, row.name, row.chance }) do r:Show() end
		end
	else
		f.dropsLabel:Hide()
		f.rule:Hide()
	end
	for i = n + 1, #f.items do
		local row = f.items[i]
		for _, r in ipairs({ row.icon, row.border, row.name, row.chance }) do r:Hide() end
	end
	-- footer
	At(f.mouse, f, PAD - 1, L.footY - 1)
	if HasAtlas("NPE_LeftClick") then
		f.mouse:SetAtlas("NPE_LeftClick")
		f.mouse:Show()
	else
		f.mouse:Hide()
	end
	At(f.footer, f, PAD + 16, L.footY + 1)
	f.footer:SetText(c.footer)
	f.note:ClearAllPoints()
	f.note:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -(L.footY + 1))
	f.note:SetText(c.note or "")
	f.note:SetShown(c.note ~= nil)
	f.content, f.layout = c, L
end

-- The model for the rare: its display id (the model may still be loading: the stage stays and the model fades in
-- when it comes), else its npc id when that gives a model now. Returns whether the card has a stage.
local function SetModel(f, rare)
	local m = f.model
	f.modelPending = false
	if not m then return false end
	pcall(m.ClearModel, m)
	local display, npc = Number(rare.display), Number(rare.id)
	local TM = ns.TooltipModel
	if display and display > 0 then
		pcall(m.SetDisplayInfo, m, display)
		local has = TM.HasModel(m)
		f.modelPending = not has
		m:SetAlpha(has and 1 or 0)
		return true
	end
	if npc and npc > 0 and pcall(m.SetCreature, m, npc) and TM.HasModel(m) then
		m:SetAlpha(1)
		return true
	end
	pcall(m.ClearModel, m)
	return false
end

local function Still() return Motion.reduced or InCombatLockdown() end

-- The turn (see the header): only while shown, out of combat and without Reduce motion; time counts only while it moves.
local function TurnUpdate(self, elapsed)
	local f = card
	if not (f and f.model) or Still() then return end
	f.turnTime = (f.turnTime or 0) + (Number(elapsed) or 0) * (Motion.speed or 1)
	f.facing = Card.FACING + Card.TurnAngle(f.turnTime)
	Turn(f.model, f.facing)
end

-- Owner's edges in the card parent's units (nil when they cannot be read).
local function Edges(owner, f)
	local l, r, t = owner:GetLeft(), owner:GetRight(), owner:GetTop()
	local os, cs = owner:GetEffectiveScale(), f:GetParent():GetEffectiveScale()
	l, r, t, os, cs = Number(l), Number(r), Number(t), Number(os), Number(cs)
	if not (l and r and t and os and cs and cs > 0) then return nil end
	local k = os / cs
	return l * k, r * k, t * k
end

local function Place(f, offset)
	local p = f.place
	if not p then return end
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", f:GetParent(), "BOTTOMLEFT", p.left + (p.flipped and offset or -offset), p.top)
end

-- While shown: the card leaves when its owner is no longer on the screen. A frame that hides under the pointer never
-- gets OnLeave (the user, 2026-11-14: the card stayed up after the world map was closed over a rare's pin).
local function NotVisible() return false end -- (one function, not a new closure every frame: 0.99.115)
local function OwnerGone(self)
	local owner = self.owner
	local ok, visible = pcall(owner and owner.IsVisible or NotVisible, owner)
	if not (ok and visible) then Card.Hide() end
end

-- Shows the card for a rare beside owner. opts: as Card.Content (selected, sighting, now, hunter, footer).
function Card.Show(owner, rare, opts)
	if not (owner and rare) then return end
	local f = Build()
	local now = GetTime()
	-- Straight from another pin (still shown, fading out, or hidden under HOP ago): no second entrance.
	local quick = f:IsShown() or (f.hiddenAt and now - f.hiddenAt < Card.HOP)
	Motion.Stop(f, "fade")
	Motion.Stop(f, "late")
	f.leaving = false
	f.owner, f.rare = owner, rare
	local hasModel = SetModel(f, rare)
	local c = Card.Content(rare, opts)
	-- The header's width (the name; the type and the level against yours on one line), read from the strings that draw it.
	f.name:SetText(c.name)
	f.kind:SetText(c.typeText)
	f.diff:SetText(c.diffText or "")
	local function Width(fs) local ok, w = pcall(fs.GetUnboundedStringWidth, fs) return ok and Number(w) or 0 end
	local header = math.max(HEADER_X + Width(f.name) + PAD, HEADER_X + Width(f.kind) + 6 + Width(f.diff) + PAD)
	local L = Card.Layout(c, hasModel and Card.Shape(rare) or nil, header)
	Draw(f, c, L)
	local parent = f:GetParent()
	local l, r, t = Edges(owner, f)
	local sw, sh = Number(parent:GetWidth()), Number(parent:GetHeight())
	if l and sw and sh then
		local left, top, flipped = Card.PlaceFor(l, r, t, L.w, L.h, sw, sh)
		f.place = { left = left, top = top, flipped = flipped }
	else
		f.place = false
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", owner, "TOPRIGHT", GAP, 4)
	end
	-- The turn starts over on the three-quarter view.
	f.turnTime, f.facing = 0, Card.FACING
	if f.model and hasModel then
		ns.ModelFit.Fit(f.model)
		Turn(f.model, f.facing)
	end
	f.stage:SetScript("OnUpdate", (hasModel and not Motion.reduced) and TurnUpdate or nil)
	f:SetScript("OnUpdate", OwnerGone)
	f:Show()
	if quick or Still() then
		f:SetAlpha(1)
		Place(f, 0)
		return f
	end
	Motion.Run(f, "fade", Card.ARRIVE, 0, function(p)
		f:SetAlpha(p)
		Place(f, Card.SLIDE * (1 - p))
	end)
	return f
end

-- Hides the card; owner given: only while the card is that owner's (a late leave from another pin leaves it alone).
function Card.Hide(owner)
	local f = card
	if not (f and f:IsShown()) or (owner and f.owner ~= owner) or f.leaving then return end
	f.stage:SetScript("OnUpdate", nil) -- the model stops at once
	f.hiddenAt = GetTime()
	if Still() then
		Motion.Stop(f, "fade")
		f:Hide()
		return
	end
	f.leaving = true
	Motion.Run(f, "fade", Card.LEAVE, 0, function(p) f:SetAlpha(1 - p) end, function()
		f:Hide()
		f:SetAlpha(1)
	end, function(t) return t * t end)
end

function Card.Shown() return card ~= nil and card:IsShown() and not card.leaving and card.rare or nil end -- the rare shown

-- /spookie rareprobe: which stage sheets loaded, the badge's and the footer's atlases.
function Card.Probe(Print)
	for _, fid in ipairs({ 1721812, 1699828, 8426745 }) do
		local state = sheetLoads[fid]
		if state == nil then
			local f = Build()
			local ok, success = pcall(f.stageArt.SetTexture, f.stageArt, fid)
			state = ok and success ~= false
			sheetLoads[fid] = state
			local got = f.stageArt.GetTextureFileID and f.stageArt:GetTextureFileID()
			Print(("  rare card stage sheet %d: SetTexture %s, file id now %s"):format(fid, tostring(state), tostring(got)))
		else
			Print(("  rare card stage sheet %d: %s"):format(fid, state and "loaded" or "|cffff8000failed|r (stages fall back)"))
		end
	end
	Print(("  rare card atlases: NPE_LeftClick %s, loottab-set-itemborder-green %s"):format(tostring(HasAtlas("NPE_LeftClick")),
		tostring(HasAtlas("loottab-set-itemborder-green"))))
	if card and card.stageDrawn then Print("  rare card last stage drawn: " .. card.stageDrawn) end
end

-- docs/harness/rares.lua
function Card.FrameForTest() return card end
