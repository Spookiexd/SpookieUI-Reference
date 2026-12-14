-- Guide > Dungeon runs: the dungeon quest tracker (wave 5, docs/mockups/wave5.html section 9, spec "Tracker").
-- Inside a dungeon we know: one line per quest of that dungeon in your log - a gold diamond (the hand-in mark when it is
-- ready), the title in the tracker's header gold, its progress right-aligned (summed objectives "12/20", "Done" in
-- green, or the wing's name when the quest is for another wing). Header: Blizzard's objective header art, the dungeon,
-- "1/2 bosses" of this run, a collapse button. Place (0.78.0): docked under the last line of the game's objective
-- tracker, after Library Books (Modules/Guide/TrackerDock.lua; hidden while that tracker is collapsed), or free where it
-- was Shift-dragged to (a Shift-drag of a docked one makes it free). The places of earlier builds ("minimap", "tracker",
-- "free") all became the dock once (dockOnce); the point stays saved for Free.
-- The text set (font, size 11-14, outline) is one row on the page. Optionally the game's tracker fades to 0.35 while
-- ours shows: ObjectiveTrackerFrame:SetAlpha only, out of combat only, full again under the pointer and when ours goes;
-- never Show / Hide / Update on it (rulebook "Map, quests, minimap": ObjectiveTrackerFrame:Update taints).
-- Our frame is a plain frame on UIParent: it may show, hide and move in combat (no motion then).
-- Clicking the header opens the panel's Map view (DungeonMapOverlay.OpenMap: the world map companion's fallback).
-- 0.97.9: the header and the lines are built and drawn on a "block" (BuildHeader, NewLine, DrawBlock): the live frame,
-- or the options window's strip on Dungeons > In the dungeon (Tracker.NewBlock / DrawBlock, a plain block nothing on
-- which clicks), so the strip shows the tracker exactly as it is drawn in the dungeon.

local _, ns = ...

local Tracker = {}
ns.DungeonTracker = Tracker

local Guard = ns.Guard("dungeon tracker")
local Style = ns.Style
local issecret = issecretvalue or function() return false end

local WIDTH = 250
local HEADER_H = 30
local FIRST_Y, LINE_H = 32, 18
local TITLE_X, TITLE_W = 16, 162
local PROGRESS_X, PROGRESS_W = 180, 64
-- The count's right edge (6 in from the row's) and the gap kept between the title's box and the count's (0.78.1: the
-- count's box is exactly its text's width, so nothing of the title's box ever reaches under it).
local PROGRESS_R, COUNT_GAP, COUNT_MAX = PROGRESS_X + PROGRESS_W, 8, 100
local FADE_TO = 0.35
local TRACKER_GOLD = { 0.75, 0.61, 0 } -- the objective tracker's header gold for a quest still under way
local NORMAL = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1, 0.85 }
local GREEN = { 0.25, 0.75, 0.25 }
local GREY = { 0.62, 0.62, 0.62 }
Tracker.WIDTH, Tracker.FADE_TO, Tracker.COUNT_GAP = WIDTH, FADE_TO, COUNT_GAP

local db
local frame
local lines = {}
local shownLines = 0
local signature
local preview -- sample lines for the self-test
local fadeState = { on = false, was = nil } -- the game's tracker: faded by us, its alpha before
-- The sample run (the mockup's Scarlet Monastery): the move mode's and the self-test's preview, and the options
-- window's strip (DungeonRunsOptions.lua).
local SAMPLE_NAME, SAMPLE_COUNT = "Scarlet Monastery", "1/2 bosses"
Tracker.SAMPLE_NAME, Tracker.SAMPLE_COUNT = SAMPLE_NAME, SAMPLE_COUNT
function Tracker.SampleLines()
	return {
		{ questID = 1048, title = "Into The Scarlet Monastery", progress = "1/4", done = false },
		{ questID = 1051, title = "Hearts of Zeal", progress = "12/20", done = false },
		{ questID = 1053, title = "Vorrel's Revenge", progress = "Done", done = true },
		{ questID = 1050, title = "Test of Lore", progress = "Library", done = false, wing = "Library" },
	}
end
local hoverTicker

local IsPlain = ns.IsPlain
local function A() return ns.LFGArt end

local function Quiet()
	return InCombatLockdown() or (ns.Motion and ns.Motion.reduced) and true or false
end

local function Animate(owner, slot, duration, delay, step, done)
	if A() then return A().Animate(owner, slot, duration, delay, step, done) end
	step(1)
	if done then done() end
end

local function Color(fs, c, alpha) fs:SetTextColor(c[1], c[2], c[3], alpha or c[4] or 1) end

--------------------------------------------------------------------------------
-- What the lines say
--------------------------------------------------------------------------------

local function Dungeon(key)
	if not (key and ns.DungeonGuide and ns.DungeonGuide.All) then return nil end
	for _, d in ipairs(ns.DungeonGuide.All()) do if d.key == key then return d end end
end

-- The wing a quest is for: the one wing all its targets inside stand in (Data/Loot.lua's boss wings), or nil.
local function QuestWing(questKey)
	local quest = ns.Data and ns.Data.Quests and ns.Data.Quests[questKey]
	local wing
	for _, target in ipairs(quest and quest.targets or {}) do
		if target.inside and target.id and ns.DungeonRuns then
			local boss = ns.DungeonRuns.Boss(target.id)
			local w = boss and boss.wing
			if w then
				if wing and wing ~= w then return nil end
				wing = w
			end
		end
	end
	return wing
end

-- The wing the player is in, as far as we know: the wing of the last boss killed this run. With the world map
-- companion (DungeonMapOverlay.lua WingHere) a floor the client places the player on comes first, so the header's
-- "4/8 bosses" and the journal's "This run 4 of 8" always count the same wing (report 2026-11-18, Stratholme).
local function CurrentWing()
	local key = ns.DungeonRuns and ns.DungeonRuns.Here()
	local Overlay = ns.DungeonMapOverlay
	if key and Overlay and Overlay.WingHere then return Overlay.WingHere(key) end
	local run = ns.DungeonRuns and ns.DungeonRuns.Run()
	local last = run and run.order and run.order[#run.order]
	local boss = last and ns.DungeonRuns.Boss(last)
	return boss and boss.wing or nil
end
Tracker.CurrentWing = CurrentWing
Tracker.QuestWing = QuestWing

-- Summed objectives of a quest in the log: "12/20", or nil (none counted, or secret).
local function Objectives(questID)
	local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, questID)
	if not ok or not IsPlain(objectives) or type(objectives) ~= "table" then return nil end
	local have, need = 0, 0
	for _, objective in ipairs(objectives) do
		local got, req = objective.numFulfilled, objective.numRequired
		if IsPlain(got) and IsPlain(req) and type(got) == "number" and type(req) == "number" and req > 0 then
			have, need = have + math.min(got, req), need + req
		end
	end
	if need == 0 then return nil end
	return ("%d/%d"):format(have, need)
end

local function InLog(questID)
	local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, questID)
	return ok and IsPlain(index) and type(index) == "number" and index > 0
end

-- The lines for a dungeon key: { { questID, title, progress, done, wing } } (quests of the dungeon in the log).
function Tracker.Lines(key)
	if preview then return preview end
	local out = {}
	local d = Dungeon(key)
	if not d then return out end
	local guide = ns.DungeonGuide
	local wingNow = CurrentWing()
	local seen = {}
	-- 0.99.116: the quest the arrow is going to (Navigation.lua: a followed quest, or a place of that title) is marked
	-- with a small arrow; inside the dungeon, where the game gives no position, the arrow itself steps aside for it.
	local target = ns.Nav and ns.Nav.GetTarget and ns.Nav.GetTarget()
	for _, questKey in ipairs(d.quests or {}) do
		local id = guide.QuestID and guide.QuestID(questKey) or (type(questKey) == "number" and questKey or nil)
		if type(id) == "number" and not seen[id] and InLog(id) then
			seen[id] = true
			local state = guide.State and guide.State(questKey)
			local done = state == "turnin"
			local title = guide.Title and guide.Title(questKey) or C_QuestLog.GetTitleForQuestID(id) or ("Quest " .. id)
			local wing = QuestWing(questKey)
			local progress
			if done then progress = "Done"
			elseif wing and wingNow and wing ~= wingNow then progress = wing
			else progress = Objectives(id) or "" end
			local guided = target ~= nil and (target.questFollow == id or target.title == title) or false
			out[#out + 1] = { questID = id, title = title, progress = progress, done = done, wing = wing, guided = guided }
		end
	end
	return out
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local function TextFlags()
	return (db and db.trackerOutline == "thin") and "OUTLINE" or ""
end

local function ApplyText(fs)
	local size = tonumber(db and db.trackerSize) or 12
	size = math.max(11, math.min(14, size))
	Style.SetFont(fs, (db and db.trackerFont) or Style.GAME_FONT, size, TextFlags())
	if (db and db.trackerOutline) ~= "thin" then fs:SetShadowOffset(1, -1) fs:SetShadowColor(0, 0, 0, 1) end
end

-- A block: the live tracker's frame, or one the options window's strip shows (Tracker.NewBlock). Both are built and
-- drawn by the same code below - the header, the lines, their widths and wraps - so the strip shows the tracker as
-- it is in the dungeon. block.lines holds its quest lines (the live frame's is the module's `lines`).
local function NewLine(block, index)
	local line = CreateFrame("Frame", nil, block)
	line:SetSize(WIDTH, LINE_H)
	line:SetPoint("TOPLEFT", 0, -(FIRST_Y + (index - 1) * LINE_H))
	line.diamond = line:CreateTexture(nil, "ARTWORK")
	line.diamond:SetSize(5, 5)
	line.diamond:SetPoint("TOPLEFT", 6, -(LINE_H - 5) / 2) -- on the title's first line
	line.diamond:SetColorTexture(1, 0.82, 0, 0.8)
	if line.diamond.SetRotation then line.diamond:SetRotation(math.pi / 4) end
	line.turnin = line:CreateTexture(nil, "ARTWORK")
	line.turnin:SetSize(12, 12)
	line.turnin:SetPoint("TOPLEFT", 3, -(LINE_H - 12) / 2)
	if not (A() and A().Set(line.turnin, "questTurnin")) then line.turnin:SetAtlas("QuestTurnin") end
	line.turnin:Hide()
	-- The arrow's own mark (Media/Arrow.png, the arrow's picture) on the quest it is going to, in Blizzard's gold.
	line.guide = line:CreateTexture(nil, "ARTWORK")
	line.guide:SetSize(10, 10)
	line.guide:SetPoint("TOPLEFT", 4, -(LINE_H - 10) / 2)
	line.guide:SetTexture(Style.MEDIA .. "Arrow.png", nil, nil, "TRILINEAR")
	line.guide:SetVertexColor(1, 0.82, 0)
	line.guide:SetRotation(-math.pi / 2) -- pointing right, at the title
	line.guide:Hide()
	line.title = line:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	-- A long title wraps to a second line, as Blizzard's tracker wraps long quest titles; the line grows with it.
	line.title:SetPoint("TOPLEFT", TITLE_X, -3)
	line.title:SetWidth(TITLE_W)
	line.title:SetJustifyH("LEFT")
	line.title:SetJustifyV("TOP")
	line.title:SetWordWrap(true)
	line.title:SetMaxLines(2)
	line.progress = line:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	line.progress:SetPoint("TOPRIGHT", PROGRESS_R - WIDTH, -3)
	line.progress:SetWidth(PROGRESS_W) -- narrowed to the count's own width when the line is drawn
	line.progress:SetJustifyH("RIGHT")
	line.progress:SetWordWrap(false)
	return line
end

-- The header on a block: Blizzard's objective header art, the dungeon's name, "1/2 bosses" and the collapse button.
-- button: a Button (the live one is clicked, dragged and has a tooltip); a preview's is a plain frame.
local function BuildHeader(block, button)
	local header = CreateFrame(button and "Button" or "Frame", nil, block)
	header:SetPoint("TOPLEFT", 0, 0)
	header:SetSize(WIDTH, HEADER_H)
	block.header = header
	header.art = header:CreateTexture(nil, "BACKGROUND")
	header.art:SetPoint("TOPLEFT", -6, 4)
	header.art:SetSize(262, 34)
	header.art:SetAtlas("ui-questtracker-primary-objective-header")
	local okFont, name = pcall(header.CreateFontString, header, nil, "OVERLAY", "ObjectiveTrackerFont14")
	if not okFont or type(name) ~= "table" then name = header:CreateFontString(nil, "OVERLAY", "GameFontNormal") end
	name:SetPoint("LEFT", 8, 0)
	name:SetWidth(150)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)
	Style.SetFont(name, nil, 14, nil)
	Color(name, NORMAL)
	header.name = name
	local count = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	count:SetPoint("RIGHT", -26, 0)
	count:SetJustifyH("RIGHT")
	count:SetWordWrap(false)
	Style.SetFont(count, nil, 11, nil)
	Color(count, GREY)
	header.count = count
	local collapse = CreateFrame("Button", nil, header)
	collapse:SetSize(16, 16)
	collapse:SetPoint("RIGHT", -6, 0)
	collapse:SetNormalAtlas("ui-questtrackerbutton-secondary-collapse")
	collapse:SetPushedAtlas("ui-questtrackerbutton-secondary-collapse-pressed")
	block.collapse = collapse
	return header, collapse
end

local OpenMap -- below

local function Build()
	if frame then return frame end
	frame = CreateFrame("Frame", nil, UIParent)
	frame:SetSize(WIDTH, HEADER_H)
	frame:SetFrameStrata("MEDIUM") -- the game's objective tracker's own strata: beside it, not under the action bars
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(false)
	frame:Hide()
	frame.lines = lines
	local header, collapse = BuildHeader(frame, true)
	header:RegisterForClicks("LeftButtonUp")
	header:RegisterForDrag("LeftButton")
	collapse:SetScript("OnClick", Guard(function()
		if db then db.trackerCollapsed = not db.trackerCollapsed end
		Tracker.Redraw(true)
	end))
	header:SetScript("OnClick", Guard(function() OpenMap() end))
	header:SetScript("OnDragStart", Guard(function(self)
		if GameTooltip:IsOwned(self) then GameTooltip:Hide() end -- the tooltip does not ride along
		if db and IsShiftKeyDown() and not InCombatLockdown() then frame.dragging = true frame:StartMoving() end
	end))
	header:SetScript("OnDragStop", Guard(function()
		frame:StopMovingOrSizing()
		if db and frame.dragging then
			-- Undocked: free at the point it landed; Place on the page (or the move dialog's Dock under quests) docks it.
			local point, _, relativePoint, x, y = frame:GetPoint(1)
			db.trackerPoint = { point = point, relativePoint = relativePoint, x = x, y = y }
			ns.SetOption("dungeonRuns", "trackerPlace", "free")
		end
		frame.dragging = false
	end))
	header:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine(header.name:GetText() or "Dungeon", 1, 0.82, 0)
		GameTooltip:AddLine("Click: this dungeon's map in Dungeon loot", 0.25, 0.75, 0.25)
		GameTooltip:AddLine("Shift-drag: move", 0.25, 0.75, 0.25)
		GameTooltip:Show()
	end)
	header:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return frame
end
Tracker.Build = Build

-- A block of the tracker's look on parent (the options window's strip, DungeonRunsOptions.lua): its header and lines
-- as the live tracker's, nothing on it clicks, drags or shows a tooltip. Drawn with Tracker.DrawBlock.
function Tracker.NewBlock(parent)
	local block = CreateFrame("Frame", nil, parent)
	block:SetSize(WIDTH, HEADER_H)
	block:EnableMouse(false)
	block.lines = {}
	local _, collapse = BuildHeader(block, false)
	collapse:EnableMouse(false)
	return block
end

local function Docked() return not (db and db.trackerPlace == "free") end

-- Docked: the quest lines' width (the header and its art widen with it; the lines keep their columns).
local function SetWidth(width)
	if not frame then return end
	width = width or WIDTH
	frame:SetWidth(width)
	frame.header:SetWidth(width)
	frame.header.art:SetWidth(width + 12)
end

-- Where it stands: docked under the game's quest tracker, or where it was dragged; with no game tracker to dock under
-- (or Free with no valid point), under the minimap as before 0.78.0.
local function Place()
	if not frame then return end
	if ns.TrackerDock and ns.TrackerDock.Place("dungeonTracker") then
		frame.restY = select(5, frame:GetPoint(1))
		return
	end
	frame:ClearAllPoints()
	local p = db and db.trackerPoint
	if not Docked() and type(p) == "table" and ns.POINT_NAMES[p.point] and (p.relativePoint == nil or ns.POINT_NAMES[p.relativePoint])
		and ns.PlaceNumber(p.x or 0) and ns.PlaceNumber(p.y or 0) then
		frame:SetPoint(p.point, UIParent, p.relativePoint or p.point, p.x or 0, p.y or 0)
	elseif MinimapCluster then
		frame:SetPoint("TOPRIGHT", MinimapCluster, "BOTTOMRIGHT", -12, -6)
	else
		frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -40, -240)
	end
	frame.restY = select(5, frame:GetPoint(1))
end
Tracker.Place = Place

--------------------------------------------------------------------------------
-- The game's tracker fade (SetAlpha only, out of combat only)
--------------------------------------------------------------------------------

local function TrackerFrame()
	local f = rawget(_G, "ObjectiveTrackerFrame")
	return type(f) == "table" and f.SetAlpha and f or nil
end

local function SetGameAlpha(to, animate)
	local game = TrackerFrame()
	if not game or InCombatLockdown() then return end
	local from = game:GetAlpha() or 1
	if animate and not Quiet() then
		Animate(fadeState, "fade", 0.2, 0, function(p)
			if not InCombatLockdown() then game:SetAlpha(from + (to - from) * p) end
		end)
	else
		if A() and A().Stop then A().Stop(fadeState, "fade") end
		game:SetAlpha(to)
	end
end

local function StopHover()
	if hoverTicker then hoverTicker:Cancel() end
	hoverTicker = nil
end

-- Under the pointer the game's tracker is full again; leaving it fades it back.
local function WatchHover()
	if hoverTicker or not (C_Timer and C_Timer.NewTicker) then return end
	hoverTicker = C_Timer.NewTicker(0.2, Guard(function()
		local game = TrackerFrame()
		if not (game and fadeState.on) or InCombatLockdown() then return end
		local ok, over = pcall(game.IsMouseOver, game)
		over = ok and IsPlain(over) and over or false
		if over ~= fadeState.hover then
			fadeState.hover = over
			SetGameAlpha(over and (fadeState.was or 1) or FADE_TO, false)
		end
	end))
end

local function FadeGame(on)
	if InCombatLockdown() then return end -- combat: what it is stays; PLAYER_REGEN_ENABLED applies the wish
	if on and not fadeState.on then
		local game = TrackerFrame()
		if not game then return end
		fadeState.on, fadeState.was, fadeState.hover = true, game:GetAlpha() or 1, false
		SetGameAlpha(FADE_TO, true)
		WatchHover()
	elseif not on and fadeState.on then
		fadeState.on = false
		StopHover()
		SetGameAlpha(fadeState.was or 1, true)
		fadeState.was = nil
	end
end
function Tracker.Faded() return fadeState.on end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function SetProgress(line, text, done, animate)
	local function Apply()
		line.progress:SetText(text)
		Color(line.progress, done and GREEN or WHITE)
	end
	if animate and line.progress:GetText() ~= text and not Quiet() then
		-- A count changed: cross-fade in place (120 out, 160 in).
		Animate(line, "count", 0.12, 0, function(p) line.progress:SetAlpha(1 - p) end, function()
			Apply()
			Animate(line, "count", 0.16, 0, function(p) line.progress:SetAlpha(p) end)
		end)
	else
		if A() and A().Stop then A().Stop(line, "count") end
		line.progress:SetAlpha(1)
		Apply()
	end
end

local function Wanted()
	return db and db.tracker ~= nil and db.tracker ~= "off" and true or false
end

local function StopShow()
	if A() and A().Stop then A().Stop(frame, "show") end
end

-- Asked to show while it was still fading out (out and straight back in): the fade-out stops where it is (its Hide
-- never runs) and it comes back from there, in its place.
local function ShowFrame(on)
	if not frame then return end
	if on and (not frame:IsShown() or frame.hiding) then
		local back = frame:IsShown() and frame.hiding
		frame.hiding = false
		StopShow()
		if back then
			Place()
			local from = tonumber(frame:GetAlpha()) or 0
			if Quiet() then frame:SetAlpha(1) else Animate(frame, "show", 0.14, 0, function(p) frame:SetAlpha(from + (1 - from) * p) end) end
			return
		end
		frame:SetAlpha(Quiet() and 1 or 0)
		frame:Show()
		local point, rel, relPoint, x, y = frame:GetPoint(1)
		if point and not Quiet() then
			-- Arrive: alpha + a 6-unit rise from its own place, 200 ms.
			Animate(frame, "show", 0.2, 0, function(p)
				frame:SetAlpha(p)
				frame:SetPoint(point, rel, relPoint, x, y - 6 * (1 - p))
			end, function() frame:SetPoint(point, rel, relPoint, x, y) end)
		else
			frame:SetAlpha(1)
		end
	elseif not on and frame:IsShown() and not frame.hiding then
		if Quiet() then
			StopShow()
			frame:Hide()
		else
			frame.hiding = true
			Animate(frame, "show", 0.14, 0, function(p) frame:SetAlpha(1 - p) end, function()
				frame.hiding = false
				frame:Hide()
				Place()
			end)
		end
	end
end

-- A block drawn (the live frame, or a preview's): its header, then one line per item of list, stacked by their own
-- heights; the block's height follows. animate: the block is on screen, so a changed count cross-fades. Returns the
-- number of lines shown.
local function DrawBlock(block, name, countText, list, collapsed, animate)
	block.header.name:SetText(name)
	block.header.count:SetText(countText)
	-- The name ends 6 before the count (0.99.115, the layout lint: at a fixed 150 its box reached under "12/20 bosses"
	-- in a dungeon of twenty bosses); at most its 150 as before.
	local okCount, countW = pcall(block.header.count.GetUnboundedStringWidth, block.header.count)
	if okCount and type(countW) == "number" and not issecret(countW) then
		block.header.name:SetWidth(math.max(40, math.min(150, WIDTH - 26 - math.ceil(countW) - 6 - 8)))
	end
	block.header.name.fitsBeside = block.header.count -- (its width follows the count's text: docs/harness/layoutlint.lua)
	block.collapse:SetNormalAtlas(collapsed and "ui-questtrackerbutton-secondary-expand" or "ui-questtrackerbutton-secondary-collapse")
	block.collapse:SetPushedAtlas(collapsed and "ui-questtrackerbutton-secondary-expand-pressed" or "ui-questtrackerbutton-secondary-collapse-pressed")
	local blockLines = block.lines
	local y = FIRST_Y
	for index, item in ipairs(list) do
		local line = blockLines[index] or NewLine(block, index)
		blockLines[index] = line
		ApplyText(line.title)
		ApplyText(line.progress)
		line.title:SetText(item.title)
		Color(line.title, (item.done or item.guided) and NORMAL or TRACKER_GOLD)
		line.diamond:SetShown(not item.done and not item.guided)
		line.turnin:SetShown(item.done and not item.guided)
		if line.guide then line.guide:SetShown(item.guided and true or false) end
		-- The title takes the room the count leaves (2026-10-07 self-test: "Into The Scarlet Monastery" needed 165 of
		-- the fixed 162, 187 at size 14 with an outline). 0.78.1: the count's box is its text's own width at the
		-- right edge, and the title's box ends COUNT_GAP before it - the 0.78.0 wrap kept a 162 floor and a fixed
		-- 64-wide count box, so the two boxes overlapped (self-test: 21x8, 12x8, 15x8, 8x8). A wrapped title keeps
		-- that width on its second line too (one font string, one width). Measured on the new count before the
		-- cross-fade puts it in (the old one is back in place for the fade), the wider of the two kept.
		local function Width()
			local ok, w = pcall(line.progress.GetUnboundedStringWidth, line.progress)
			return (ok and type(w) == "number" and not issecret(w)) and math.ceil(w) + 1 or PROGRESS_W
		end
		local fade = animate and line:IsShown()
		local oldText = line.progress:GetText()
		local countW = fade and Width() or 0
		line.progress:SetText(item.progress)
		countW = math.max(countW, Width())
		if fade then line.progress:SetText(oldText) end
		countW = math.max(1, math.min(COUNT_MAX, countW))
		line.progress:SetWidth(countW)
		line.title:SetWidth(PROGRESS_R - countW - COUNT_GAP - TITLE_X)
		SetProgress(line, item.progress, item.done, fade)
		-- One row (18) for a title on one line; a wrapped title's second line makes the row taller (size 14:
		-- "Into The Scarlet Monastery" needs 210 of 191). Rows stack by their own heights; the dock follows.
		local okH, textH = pcall(line.title.GetStringHeight, line.title)
		textH = (okH and type(textH) == "number" and not issecret(textH)) and textH or 0
		local rowH = math.max(LINE_H, math.ceil(textH) + 6)
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", 0, -y)
		line:SetHeight(rowH)
		y = y + rowH
		line:SetShown(not collapsed)
	end
	for index = #list + 1, #blockLines do blockLines[index]:Hide() end
	block:SetHeight(collapsed and HEADER_H or y)
	return collapsed and 0 or #list
end

-- A preview's block (Tracker.NewBlock) drawn with list (Tracker.SampleLines when nil), open, in the page's text set;
-- a changed count cross-fades (animate). Returns its height.
function Tracker.DrawBlock(block, name, countText, list, animate)
	DrawBlock(block, name, countText, list or Tracker.SampleLines(), false, animate and block:IsVisible())
	return block:GetHeight()
end

-- Draws from the quest log (only when what it says changed, unless forced).
function Tracker.Redraw(force)
	local key = ns.DungeonRuns and ns.DungeonRuns.Here()
	local list = (Wanted() or preview) and (preview or (key and Tracker.Lines(key))) or {}
	-- Docked while the game's tracker is collapsed (its minimize button): folded away with it.
	local show = #list > 0 and (preview ~= nil or Wanted()) and not (ns.TrackerDock and ns.TrackerDock.Hidden("dungeonTracker"))
	if not show then
		ShowFrame(false)
		FadeGame(false)
		signature = nil
		return
	end
	Build()
	local d = Dungeon(key)
	local name = preview and SAMPLE_NAME or (d and d.name) or ns.DungeonRuns.Here and select(2, ns.DungeonRuns.Here()) or "Dungeon"
	local countText = ""
	if preview then
		countText = SAMPLE_COUNT
	elseif key then
		local killed, total = ns.DungeonRuns.Progress(key, CurrentWing())
		if killed and total and total > 0 then countText = ("%d/%d bosses"):format(killed, total) end
	end
	local collapsed = db and db.trackerCollapsed and true or false
	local parts = { name, countText, tostring(collapsed), tostring(db and db.trackerFont), tostring(db and db.trackerSize), tostring(db and db.trackerOutline) }
	for _, l in ipairs(list) do parts[#parts + 1] = l.title .. "|" .. l.progress .. "|" .. tostring(l.done) .. "|" .. tostring(l.guided) end
	local sig = table.concat(parts, "\031")
	local wasShown = frame:IsShown()
	if sig ~= signature or force then
		signature = sig
		shownLines = DrawBlock(frame, name, countText, list, collapsed, wasShown)
	end
	if not wasShown then Place() end
	ShowFrame(true)
	if ns.TrackerDock then ns.TrackerDock.Request() end -- its height may have changed
	FadeGame(db and db.tracker == "fade" and not preview or (preview and preview.fade))
end

if ns.TrackerDock then
	ns.TrackerDock.Register("dungeonTracker", {
		order = 2, -- after Library Books
		frame = function() return frame end,
		docked = function() return db ~= nil and Wanted() and Docked() end,
		refresh = function() Tracker.Redraw(false) end,
		width = SetWidth,
	})
end

local Schedule = ns.Debounce(0.3, Guard(function() Tracker.Redraw(false) end))

-- The panel's Map view for the dungeon (the world map companion's fallback, DungeonMapOverlay.OpenMap).
function OpenMap()
	local key = ns.DungeonRuns and ns.DungeonRuns.Here()
	if ns.DungeonMapOverlay and ns.DungeonMapOverlay.OpenMap then ns.DungeonMapOverlay.OpenMap(key) end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_ENABLED" then
		-- What combat held back: the fade wish, the place.
		Tracker.Redraw(true)
	elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
		C_Timer.After(0.5, Guard(function() Tracker.Redraw(false) end))
	else
		Schedule()
	end
end))

local EVENTS = { "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "PLAYER_ENTERING_WORLD",
	"ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }

local listening = false

-- DungeonRunsOptions.lua's Refresh.
function Tracker.Refresh(settings)
	db = settings
	-- 0.78.0: the places are "dock" and "free"; every earlier place became the dock once (the user's wish: in line with
	-- the quests by default). A later Free is kept.
	if db.dockOnce == nil then
		db.dockOnce = true
		db.trackerPlace = "dock"
	end
	if db.trackerPlace ~= "free" then db.trackerPlace = "dock" end
	events:UnregisterAllEvents()
	if Wanted() then
		for _, event in ipairs(EVENTS) do
			if C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
		if not listening and ns.DungeonRuns then
			listening = true
			ns.DungeonRuns.OnChange(function(what)
				if what == "run" or what == "here" or what == "settings" then Schedule() end
			end)
		end
	end
	if frame then Place() end
	if fadeState.on and db.tracker ~= "fade" then FadeGame(false) end
	-- Turned off (or to plain On) in combat while the game's tracker is faded: FadeGame waits for combat to end, so the
	-- end of combat is listened to until the game's tracker has its alpha back.
	if fadeState.on and C_EventUtils.IsEventValid("PLAYER_REGEN_ENABLED") then events:RegisterEvent("PLAYER_REGEN_ENABLED") end
	Tracker.Redraw(true)
end

-- Sample lines (the self-test; the mockup's Scarlet Monastery): true / a list / nil to end. fade: fade the game's
-- tracker during the preview as "On, fade the game's" would.
function Tracker.Preview(on, fade)
	if on then
		preview = type(on) == "table" and on or Tracker.SampleLines()
		preview.fade = fade and true or false
	else
		preview = nil
	end
	signature = nil
	Tracker.Redraw(true)
end

-- The one move mode (UI/MoveMode.lua): the tracker - with the Scarlet Monastery sample outside a dungeon - placed
-- freely: a drop makes its place "free" (db.trackerPlace) at the point it landed (db.trackerPoint). Reset To Default
-- and the dialog's Dock under quests dock it again.
local moveSample = false
ns.MoveMode.Register("dungeonTracker", {
	quick = { { key = "trackerSize", label = "Text size" } }, size = "trackerSize",
	label = "Dungeon tracker", module = "dungeonRuns", keys = { "trackerPlace", "trackerPoint" }, default = { 375, 130 },
	dock = {
		docked = function() return Docked() end,
		set = function() ns.SetOption("dungeonRuns", "trackerPlace", "dock") end,
	},
	enabled = function() return Wanted() end,
	frame = function() return Build() end,
	sample = function(on)
		if on and not (frame and frame:IsShown()) and not preview then
			moveSample = true
			Tracker.Preview(true)
		elseif not on and moveSample then
			moveSample = false
			Tracker.Preview(nil)
		end
	end,
	save = function()
		if not (db and frame) then return end
		local point, _, relativePoint, x, y = frame:GetPoint(1)
		db.trackerPlace = "free"
		db.trackerPoint = { point = point, relativePoint = relativePoint, x = x, y = y }
		Place()
		if ns.TrackerDock then ns.TrackerDock.Request() end
	end,
	apply = function() if db then Place() end end,
})

-- The frame and its visible lines (the self-test).
function Tracker.Frame() return frame end
function Tracker.ShownLines()
	local out = {}
	for index = 1, shownLines do out[index] = lines[index] end
	return out
end

-- docs/harness/wave5b.lua
function Tracker.ResetForTest()
	if fadeState.on then fadeState.on = false end
	StopHover()
	preview, signature = nil, nil
end

-- 0.99.116: a new target (or none) redraws the marked quest (the signature holds it).
if ns.Nav and ns.Nav.OnRouteChange then ns.Nav.OnRouteChange(function() if frame and frame:IsShown() then Tracker.Redraw() end end) end
