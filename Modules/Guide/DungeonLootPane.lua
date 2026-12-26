-- Guide > Dungeon loot: the right pane (docs/mockups/dungeon-loot-v4, design A). Its own inset, 730 x 552:
--   * the head: the chosen one's name on the instance's Adventure Guide painting, where it is, its level, how many items;
--     the Wowhead button;
--   * the tabs on the window's tab line: Loot | Abilities | Kills | Map (DungeonsFinderBoss.lua, DungeonsFinderMap.lua);
--     at the line's right end the filter and the search over every instance;
--   * Loot: the items in two columns (DungeonLootCells.lua), whole rows only. Cells are made for what is in sight, never
--     for the whole list: a search can find hundreds;
--   * under the list: the boss itself - its model, the Wowhead comment, its abilities - on the painting, always (reports
--     20261223-171031 / -171050 / -171126: "you hide model, spells and comment if there is a lot of items", "do you
--     think you have used the space well"): a long list keeps STAGE_KEEP units for it and scrolls above it; a boss with
--     nothing beside its model gives the model the whole stage. In Trash an item clicked shows the mob that drops it.
-- Motion: another boss - the words, the items and the stage go (80 ms) and come (140 ms) in place while the list's gold
-- bar slides; frame, painting, tabs and buttons never blink. No stagger: it is clicked all the time. Typing, the filter,
-- a star, an item loaded: in place. Nothing moves in combat or with Reduce motion.
local _, ns = ...

local Loot = ns.DungeonLoot
local Cells, Tree = ns.DungeonLootCells, ns.DungeonLootTree
local K = ns.DungeonFinderKit
local A, L = K.A, K.L
local Font, Lift = A.Font, K.Lift
local V = Loot.State()
local C = Cells.C

local R = {
	W = 730, H = 552, HEAD_X = 4, HEAD_Y = 4, HEAD_W = 722, HEAD_H = 50, RULE_Y = 53, PAINT_X = 254, PAINT_W = 468, PAINT_FADE = 190,
	TOP = 60, BOTTOM = 548, GRID_W = 714, TAB_X = 294, TAB_GAP = 4, TAB_W = { loot = 66, abilities = 88, kills = 66, map = 62 },
	FILTER_X = 684, FILTER_Y = 30, FILTER_W = 136, FILTER_H = 24, SEARCH_X = 828, SEARCH_Y = 31, SEARCH_W = 182, SEARCH_H = 22,
	STAGE_X = 6, STAGE_W = 718, STAGE_MIN = 170, STAGE_KEEP = 204, STAGE_GAP = 8, MOB_STAGE = 200, MODEL_X = 8, MODEL_W = 276, INFO_X = 298, INFO_W = 408,
	ABILITY_W = 204, ABILITY_H = 34, ABILITY_ICON = 28,
	SPINNER = 36, SPIN = 1, SPINNER_AFTER = 0.1, MODEL_FADE = 0.25, MODEL_GIVE_UP = 5, MODEL_SIZE = 0.5, ITEM_GIVE_UP = 6, AHEAD = 20, AHEAD_GAP = 0.1, QUOTE_PAD = 12, QUOTE_LINES = 9,
	OUT = 0.08, IN = 0.14,
}
Loot.R = R
local SEP = "  \194\183  "
local TABS = { { "loot", "Loot" }, { "abilities", "Abilities" }, { "kills", "Kills" }, { "map", "Map" } }

local Draw -- below
local itemWatch

--------------------------------------------------------------------------------
-- The comment: Blizzard's quest parchment, our summary of the best-rated Wowhead comment, who wrote it
--------------------------------------------------------------------------------

local function QuoteEnter(self)
	local hint = self.hint
	if not hint then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(hint.hint, 1, 1, 1, 1, true)
	local byline = Loot.Byline(hint)
	if byline then GameTooltip:AddLine(byline, 0.7, 0.7, 0.7, true) end
	if hint.rating then GameTooltip:AddLine(("Rated %s on Wowhead%s"):format(tostring(hint.rating), hint.date and (", " .. hint.date) or ""), 0.6, 0.6, 0.6) end
	GameTooltip:AddLine("Click: the comment's link", 0.5, 0.5, 0.5)
	GameTooltip:Show()
end

function Loot.NewQuote(parent)
	local ok, quote = pcall(CreateFrame, "Button", nil, parent, "BackdropTemplate")
	if not ok then quote = CreateFrame("Button", nil, parent) end
	quote:SetClipsChildren(true)
	quote.paper = quote:CreateTexture(nil, "BACKGROUND")
	quote.paper:SetPoint("TOPLEFT", 3, -3)
	quote.paper:SetPoint("BOTTOMRIGHT", -3, 3)
	quote.paperIsArt = quote.paper:SetTexture(A.QUEST_BG) ~= false
	if not quote.paperIsArt then quote.paper:SetColorTexture(0.85, 0.75, 0.55, 1) end
	if quote.SetBackdrop then
		pcall(quote.SetBackdrop, quote, { edgeFile = A.TOOLTIP_BORDER, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		if quote.SetBackdropBorderColor then pcall(quote.SetBackdropBorderColor, quote, 0.62, 0.46, 0.22, 1) end
	end
	quote.text = Font(quote, "ARTWORK", "GameFontBlackSmall", 12)
	quote.text.cutWithTip = true -- (a comment longer than the sheet's lines: its tooltip has it whole)
	quote.text:SetPoint("TOPLEFT", R.QUOTE_PAD, -10)
	quote.text:SetWordWrap(true)
	quote.text:SetJustifyV("TOP")
	if quote.text.SetSpacing then quote.text:SetSpacing(3) end
	quote.text:SetShadowOffset(0, 0)
	A.Color(quote.text, A.INK)
	quote.byline = Font(quote, "ARTWORK", "GameFontBlackSmall", 11)
	quote.byline:SetShadowOffset(0, 0)
	quote.byline:SetTextColor(0.36, 0.22, 0.07)
	quote:SetScript("OnEnter", QuoteEnter)
	quote:SetScript("OnLeave", A.HideTip)
	quote:SetScript("OnClick", K.Guard(function(self)
		local hint, rec = self.hint, self.rec
		if not (hint and rec and rec.id) then return end
		A.CopyBox(self, hint.comment and A.WOWHEAD_COMMENT:format(rec.id, hint.comment) or A.WOWHEAD_NPC:format(rec.id), false)
	end))
	quote:Hide()
	return quote
end

-- The sheet filled for a boss, w wide, at most lines lines: its height, 0 (hidden) when nothing is written about it.
function Loot.FillQuote(quote, rec, w, lines)
	local hint = rec and Loot.Hint(rec)
	quote.hint, quote.rec = hint, rec
	quote:SetShown(hint ~= nil)
	if not hint then return 0 end
	quote.text:SetWidth(w - 2 * R.QUOTE_PAD)
	quote.text:SetText(hint.hint)
	if quote.text.SetMaxLines then quote.text:SetMaxLines(lines or R.QUOTE_LINES) end
	local ok, textH = pcall(quote.text.GetStringHeight, quote.text)
	textH = math.max(12, math.ceil(ok and tonumber(textH) or 12))
	local y = 10 + textH
	local by = type(hint.author) == "string" and hint.author ~= "" and ("Wowhead comment by " .. hint.author) or nil
	quote.byline:SetShown(by ~= nil)
	if by then
		quote.byline:SetText(by)
		quote.byline:ClearAllPoints()
		quote.byline:SetPoint("TOPLEFT", R.QUOTE_PAD, -(y + 6))
		y = y + 6 + 12
	end
	local h = y + 10
	quote:SetSize(w, h)
	if quote.paperIsArt then quote.paper:SetTexCoord(24 / 512, 294 / 512, 36 / 512, math.min(1, (36 + h) / 512)) end
	return h
end

--------------------------------------------------------------------------------
-- The stage: the boss (or a trash drop's mob) under a short list
--------------------------------------------------------------------------------

local SPINNER_ART = { { atlas = "common-loadingspinnercircle" }, { file = A.FILE.spinner, color = { A.GOLD[1], A.GOLD[2], A.GOLD[3], 1 } } }

local function NewAbility(stage)
	local row = CreateFrame("Button", nil, stage)
	row:SetSize(R.ABILITY_W - 8, R.ABILITY_ICON)
	row.back = A.Solid(row, "BORDER", 0, 0, 0, 1)
	row.back:SetSize(R.ABILITY_ICON, R.ABILITY_ICON)
	row.back:SetPoint("TOPLEFT")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetPoint("TOPLEFT", 1, -1)
	row.icon:SetSize(R.ABILITY_ICON - 2, R.ABILITY_ICON - 2)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = Font(row, "ARTWORK", "GameFontNormal", 12)
	row.name:SetPoint("LEFT", R.ABILITY_ICON + 8, 0)
	row:SetScript("OnEnter", function(self)
		self.name:SetTextColor(1, 1, 1)
		ns.DungeonFinderBoss.SpellTip(self, self.spell)
	end)
	row:SetScript("OnLeave", function(self)
		self.name:SetTextColor(1, 0.82, 0)
		A.HideTip(self)
	end)
	row:SetScript("OnClick", K.Guard(function(self) ns.DungeonFinderBoss.SpellLink(self.spell) end))
	return row
end

local SearchSoon = ns.Debounce(0.15, K.Guard(function()
	local panel = K.OpenPanel()
	if panel then Loot.Redraw(panel, "quiet") end
end), true)

local function BuildStage(lp)
	local stage = CreateFrame("Frame", nil, lp.content)
	stage:SetWidth(R.STAGE_W)
	stage:SetClipsChildren(true)
	stage.ground = A.Solid(stage, "BACKGROUND", 0.031, 0.024, 0.016, 1, -3)
	stage.ground:SetAllPoints()
	stage.paint = stage:CreateTexture(nil, "BACKGROUND", nil, -2)
	stage.paint:SetPoint("TOPLEFT", 3, -3)
	stage.paint:SetPoint("BOTTOMRIGHT", -3, 3)
	stage.paint:SetAlpha(0.5)
	-- The painting darker behind the words, so they read on any of them.
	stage.fade = stage:CreateTexture(nil, "BACKGROUND", nil, -1)
	stage.fade:SetPoint("TOPLEFT", 200, 0)
	stage.fade:SetPoint("BOTTOMLEFT", 200, 0)
	stage.fade:SetWidth(120)
	A.Gradient(stage.fade, "HORIZONTAL", 0.031, 0.024, 0.016, 0, 0.74)
	stage.shade = A.Solid(stage, "BACKGROUND", 0.031, 0.024, 0.016, 0.74, -1)
	stage.shade:SetPoint("TOPLEFT", 320, 0)
	stage.shade:SetPoint("BOTTOMRIGHT")
	stage.floor = stage:CreateTexture(nil, "BACKGROUND", nil, 0)
	A.Set(stage.floor, "softDisc")
	stage.floor:SetVertexColor(0, 0, 0, 0.8)
	stage.floor:SetSize(170, 26)
	stage.floor:SetPoint("CENTER", stage, "BOTTOMLEFT", R.MODEL_X + R.MODEL_W / 2, 18)
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, stage)
	if ok and type(model) == "table" then
		model:SetPoint("TOPLEFT", R.MODEL_X, -8)
		model:SetWidth(R.MODEL_W)
		ns.ModelFit.Attach(model)
		stage.model = model
		model.spookieFitReframed = function(_, display, after) Loot.Note(("model %s framed by its size %.1f s after it was shown"):format(tostring(display), after or 0)) end
		if model.HasScript and model:HasScript("OnModelLoaded") then
			model:HookScript("OnModelLoaded", K.Guard(function(self)
				if not stage.loading then return end
				if ns.TooltipModel and ns.TooltipModel.HasModel(self) then
					stage.modelled, stage.loading = true, false
					Loot.WatchModel(stage)
				end
			end))
		end
	end
	-- What stands in: the creature's round portrait when no model comes.
	local face = CreateFrame("Frame", nil, stage)
	face:SetSize(96, 96)
	face.art = face:CreateTexture(nil, "ARTWORK")
	face.art:SetSize(72, 72)
	face.art:SetPoint("CENTER")
	local mask = face:CreateMaskTexture()
	mask:SetTexture(A.MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(face.art)
	face.art:AddMaskTexture(mask)
	face.ring = A.Texture(face, "OVERLAY", "guideRing")
	face.ring:SetAllPoints()
	face:SetPoint("CENTER", stage, "LEFT", R.MODEL_X + R.MODEL_W / 2, 0)
	face:Hide()
	stage.face = face
	-- The wait: a ring turning after SPINNER_AFTER s, so a model the client holds never flashes it.
	local spinner = CreateFrame("Frame", nil, stage)
	spinner:SetSize(R.SPINNER, R.SPINNER)
	spinner:SetPoint("CENTER", face, "CENTER", 0, 0)
	spinner:SetFrameLevel((model and ok and model:GetFrameLevel() or stage:GetFrameLevel()) + 3)
	spinner.ring = spinner:CreateTexture(nil, "ARTWORK")
	spinner.ring:SetAllPoints()
	A.Set(spinner.ring, "modelSpinner", SPINNER_ART)
	local group = spinner.ring.CreateAnimationGroup and spinner.ring:CreateAnimationGroup()
	local turn = group and group:CreateAnimation("Rotation")
	if turn then
		turn:SetDegrees(-360)
		turn:SetDuration(R.SPIN)
		if turn.SetOrigin then turn:SetOrigin("CENTER", 0, 0) end
		group:SetLooping("REPEAT")
		spinner.spin = group
	end
	spinner:Hide()
	stage.spinner = spinner
	local watch = CreateFrame("Frame", nil, stage)
	watch:Hide()
	watch:SetScript("OnUpdate", K.Guard(function(_, elapsed) Loot.ModelWaitStep(stage, elapsed) end))
	stage.watch = watch
	-- The words over the model's level.
	local words = CreateFrame("Frame", nil, stage)
	words:SetAllPoints()
	words:SetFrameLevel(spinner:GetFrameLevel() + 1)
	stage.words = words
	stage.quote = Loot.NewQuote(words)
	stage.quote:SetPoint("TOPLEFT", R.INFO_X, -14)
	stage.abilities = {}
	-- A trash drop's mob: its name, what it is, where it stands, what else it drops.
	stage.mobName = Font(words, "ARTWORK", "GameFontNormalLarge", 16)
	stage.mobName:SetPoint("TOPLEFT", R.INFO_X, -18)
	stage.mobName:SetWidth(R.INFO_W)
	stage.mobLine = Font(words, "ARTWORK", "GameFontHighlightSmall", 12)
	stage.mobLine:SetPoint("TOPLEFT", R.INFO_X, -42)
	stage.mobLine:SetWidth(R.INFO_W)
	stage.mobText = Font(words, "ARTWORK", "GameFontHighlightSmall", 12)
	stage.mobText:SetPoint("TOPLEFT", R.INFO_X, -66)
	stage.mobText:SetWidth(R.INFO_W)
	stage.mobText:SetWordWrap(true)
	if stage.mobText.SetSpacing then stage.mobText:SetSpacing(3) end
	if stage.mobText.SetMaxLines then stage.mobText:SetMaxLines(6) end
	stage.mobText.cutWithTip = true -- (each item's own tooltip names its mobs)
	A.Color(stage.mobText, A.HI)
	A.InsetEdges(stage, words)
	stage:Hide()
	lp.stage = stage
end

local function SpinnerShown(stage, on)
	local spinner = stage.spinner
	if on == spinner:IsShown() then return end
	spinner:SetShown(on)
	if not spinner.spin then return end
	if on and not (ns.Motion and ns.Motion.reduced) then spinner.spin:Play() elseif not on then spinner.spin:Stop() end
end

local function StopWait(stage)
	stage.waiting = false
	stage.watch:Hide()
	SpinnerShown(stage, false)
end

-- Loaded and framed: UI/ModelFit.lua has placed its camera (not "pending") and does not hold it unseen.
local function Framed(model)
	local way = model and rawget(model, "spookieFitWay")
	return way ~= nil and way ~= "pending" and not rawget(model, "spookieFitHidden")
end

local function StandIn(stage, display)
	local art = stage.face.art
	art:SetTexture(nil)
	local drawn = display and SetPortraitTextureFromCreatureDisplayID and pcall(SetPortraitTextureFromCreatureDisplayID, art, display)
	stage.face:SetShown(drawn and true or false)
	stage.floor:Hide()
end

local function RevealModel(stage)
	StopWait(stage)
	stage.revealed = true
	-- (its size: nil = never measured, false = the client gave none, else its height - why a model stands small)
	local size = ns.ModelFit.Bounds and ns.ModelFit.Bounds(stage.waitDisplay or 0)
	Loot.Note(("model %s shown after %.1f s (%s), size %s, box %dx%d"):format(tostring(stage.modelKey), stage.waitT or 0, tostring(rawget(stage.model, "spookieFitWay")),
		type(size) == "table" and ("%.1f"):format(size.h or 0) or tostring(size), stage.model:GetWidth() or 0, stage.model:GetHeight() or 0))
	stage.face:Hide()
	stage.floor:Show()
	local model = stage.model
	local from = model:GetAlpha() or 0
	A.Animate(model, "reveal", R.MODEL_FADE, 0, function(p) model:SetAlpha(A.Lerp(from, 1, p)) end)
end

-- One step of the wait (the watch's OnUpdate; the harness calls it with its own seconds).
function Loot.ModelWaitStep(stage, elapsed)
	if not stage.waiting then StopWait(stage) return end
	stage.waitT = (stage.waitT or 0) + (tonumber(elapsed) or 0)
	-- Here, and only its size still measured: not waited for longer than a moment (UI/ModelFit.lua measures one display at a
	-- time, up to 3 s each, and holds the model unseen meanwhile).
	if stage.modelled then
		stage.hereT = (stage.hereT or 0) + (tonumber(elapsed) or 0)
		if stage.hereT >= R.MODEL_SIZE and not Framed(stage.model) then ns.ModelFit.Release(stage.model) end
	end
	if stage.modelled and (Framed(stage.model) or stage.waitT >= R.MODEL_GIVE_UP) then RevealModel(stage) return end
	if stage.waitT >= R.MODEL_GIVE_UP then -- nothing came; a model that still loads later fades in over the portrait
		StopWait(stage)
		StandIn(stage, stage.waitDisplay)
		Loot.Note(("model %s: nothing after %.1f s"):format(tostring(stage.modelKey), stage.waitT))
		return
	end
	if stage.waitT >= R.SPINNER_AFTER then SpinnerShown(stage, true) end
end

function Loot.WatchModel(stage, fresh)
	if fresh then
		stage.waitT, stage.hereT, stage.revealed = 0, 0, false
		A.Stop(stage.model, "reveal")
		stage.model:SetAlpha(0)
		SpinnerShown(stage, false)
	end
	stage.waiting = true
	stage.watch:Show()
	Loot.ModelWaitStep(stage, 0)
end

local function ShowModel(stage, display, npc)
	local model = stage.model
	if not model or not (display or npc) then
		if model then model:Hide() end
		stage.modelKey = nil
		StopWait(stage)
		StandIn(stage, display)
		return
	end
	local key = tostring(display) .. ":" .. tostring(npc)
	model:Show()
	if stage.modelKey == key then
		-- (its wait was ended before it was revealed - another tab, a search: waited for again)
		if not stage.revealed and not stage.waiting and (stage.modelled or stage.loading) then Loot.WatchModel(stage) end
		return
	end
	stage.modelKey = key
	stage.face:Hide()
	stage.floor:Hide()
	pcall(model.ClearModel, model)
	stage.modelled = ns.TooltipModel and ns.TooltipModel.Set(model, display, npc) or false
	stage.loading = false
	if not stage.modelled then
		stage.loading = ((display and pcall(model.SetDisplayInfo, model, display)) or (npc and pcall(model.SetCreature, model, npc))) and true or false
	end
	stage.waitDisplay = display
	if stage.modelled or stage.loading then
		ns.ModelFit.Fit(model)
		Loot.WatchModel(stage, true)
	else
		StopWait(stage)
		model:Hide()
		StandIn(stage, display)
	end
end

-- The instance's painting on a texture w x h: its picture is 378 x 418 of the 512 file, from 4, 4; a band of it as wide
-- as the place (never past its edge), its middle at the height `at` (0..1) of the picture.
local PAINT_AT = { zf = 0.34, brd = 0.30, scholo = 0.40, sm = 0.52, dire = 0.86, mc = 0.46 }
local function PaintCoords(key, w, h)
	local k = w / 350
	local top = math.max(4, math.min(422 - h / k, 4 + 418 * (PAINT_AT[key] or 0.45) - h / k / 2))
	return 16 / 512, 366 / 512, top / 512, (top + h / k) / 512
end

-- A boss's or rare's model id: the data's, else the client's own answer (Art.CreatureDisplay: Forever's raid bosses).
local function DisplayOf(entry)
	if not (entry.kind == "boss" or entry.kind == "rare") then return nil end
	return entry.rec.display or A.CreatureDisplay(entry.rec.id)
end

-- Whether an entry has anything for the stage: a model, a comment or abilities.
local function StageHas(entry)
	if not (entry.kind == "boss" or entry.kind == "rare") then return false end
	if DisplayOf(entry) ~= nil or Loot.Hint(entry.rec) ~= nil then return true end
	local Boss = ns.DungeonFinderBoss
	return Boss ~= nil and #Boss.Spells(entry.rec.id) > 0
end
Loot.StageHas = StageHas

-- The model's box: in its column beside the words (MODEL_W), or in the middle of the stage when there are none (bare).
-- Never wider than it is tall: the full-body camera stands further off for a wide box (ModelFit.FallbackScale), and
-- every model of this pane was framed by that camera in the reports (dungeons.loadTrace: "(fallback)" each time).
local function PlaceModel(stage, bare, h)
	local room = bare and (R.STAGE_W - 2 * R.MODEL_X) or R.MODEL_W
	local w = math.max(60, math.min(room, (h or 0) - 16))
	local x = R.MODEL_X + (room - w) / 2
	stage.bare = bare and true or false
	if stage.model then
		stage.model:ClearAllPoints()
		stage.model:SetPoint("TOPLEFT", x, -8)
		stage.model:SetWidth(w)
	end
	stage.face:ClearAllPoints()
	stage.face:SetPoint("CENTER", stage, "LEFT", x + w / 2, 0)
	stage.floor:ClearAllPoints()
	stage.floor:SetPoint("CENTER", stage, "BOTTOMLEFT", x + w / 2, 18)
	if bare then
		stage.fade:Hide()
		stage.shade:Hide()
	end
end

local function DrawStage(lp, instance, entry, mobItem, y)
	local stage = lp.stage
	local mob = mobItem and Loot.TopMob(mobItem)
	local rec = entry.rec
	local h = R.BOTTOM - R.TOP - y
	local on = h >= R.STAGE_MIN and (mob ~= nil or StageHas(entry))
	if not on then
		stage:Hide()
		StopWait(stage)
		return
	end
	stage:ClearAllPoints()
	stage:SetPoint("TOPLEFT", R.STAGE_X, -(R.TOP + y))
	local before = stage:GetHeight()
	stage:SetHeight(h)
	stage:Show()
	if stage.model then stage.model:SetHeight(h - 16) end
	local file = K.EJFile(instance)
	local painted = file and stage.paint:SetTexture(file) ~= false
	stage.paint:SetShown(painted and true or false)
	-- (no painting in the client - Forever's own dungeons: the pane's own dark wood shows through)
	stage.ground:SetAlpha(painted and 1 or 0.45)
	stage.fade:SetShown(painted and true or false)
	stage.shade:SetShown(painted and true or false)
	if painted then stage.paint:SetTexCoord(PaintCoords(instance.key, R.STAGE_W - 6, h - 6)) end
	for _, part in ipairs({ stage.mobName, stage.mobLine, stage.mobText }) do part:SetShown(mob ~= nil) end
	for _, row in ipairs(stage.abilities) do row:Hide() end
	if mob then
		stage.quote:Hide()
		PlaceModel(stage, false, h)
		ShowModel(stage, mob.display, mob.npc)
		stage.mobName:SetText(mob.name or "?")
		local parts = {}
		if mob.level then parts[#parts + 1] = "Level " .. mob.level end
		if mob.chance then parts[#parts + 1] = ("drops it in %s%% of kills"):format(tostring(mob.chance)) end
		stage.mobLine:SetText(table.concat(parts, SEP))
		stage.mobText:ClearAllPoints()
		stage.mobText:SetPoint("TOPLEFT", R.INFO_X, #parts > 0 and -66 or -44)
		local lines, drops = {}, {}
		local where = Loot.MobWhere(mob)
		if where then lines[#lines + 1] = where end
		for _, item in ipairs(entry.items) do
			for _, other in ipairs(item.mobs or {}) do
				if other.npc == mob.npc and item.id ~= mobItem.id then drops[#drops + 1] = (C_Item.GetItemInfo(item.id)) or item.name or "?" break end
			end
		end
		if #drops > 0 then lines[#lines + 1] = "Also drops: " .. table.concat(drops, ", ") end
		stage.mobText:SetText(table.concat(lines, "\n"))
	else
		local Boss = ns.DungeonFinderBoss
		local spells = Boss and Boss.Spells(rec.id) or {}
		-- The comment leaves room for two rows of abilities (four spells) when the boss has them: both show on the
		-- shortest stage; the comment's rest is in its tooltip, the other spells on the Abilities tab.
		local keep = math.min(2, math.ceil(#spells / 2)) * R.ABILITY_H
		local yy = 14
		local quoteH = Loot.FillQuote(stage.quote, rec, R.INFO_W, math.max(2, math.min(R.QUOTE_LINES, math.floor((h - 60 - keep) / 15))))
		if quoteH > 0 then yy = yy + quoteH + 14 end
		PlaceModel(stage, quoteH <= 0 and #spells == 0, h)
		-- (no display known: no model. The stage's box asked for the creature alone drew the boss shown before it,
		-- report 20261223-223200 - Elder Tangleclaw as Chillhowl.)
		local display = DisplayOf(entry)
		ShowModel(stage, display, display and rec.id or nil)
		local fits = math.max(0, math.floor((h - 10 - yy) / R.ABILITY_H)) * 2
		for i = 1, math.min(#spells, fits) do
			local row = stage.abilities[i] or NewAbility(stage.words)
			stage.abilities[i] = row
			local facts = Boss.SpellFacts(spells[i].id)
			row.spell = spells[i]
			row.icon:SetTexture(facts.icon or A.UNKNOWN_ICON)
			row.name:SetWidth(0)
			row.name:SetText(facts.loaded and facts.name or "")
			Cells.StepFont(row.name, R.ABILITY_W - R.ABILITY_ICON - 16, { 12, 11, 10 })
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", R.INFO_X + ((i - 1) % 2) * R.ABILITY_W, -(yy + math.floor((i - 1) / 2) * R.ABILITY_H))
			row:Show()
		end
	end
	if stage.model and stage.model:IsShown() and math.abs((before or 0) - h) > 0.5 then ns.ModelFit.Fit(stage.model) end
end

--------------------------------------------------------------------------------
-- The items: whole rows of two, made only for what is in sight
--------------------------------------------------------------------------------

-- list: { head = label, n } or { item, opts } in order -> rows { y, h, head = ... } / { y, h, a, b }, the height in all.
local function Rows(list, M)
	local rows, y, open = {}, 0, nil
	for _, e in ipairs(list) do
		if e.head then
			rows[#rows + 1] = { y = y, h = C.HEAD_H, head = e }
			y, open = y + C.HEAD_H, nil
		elseif open then
			open.b, open = e, nil
		else
			open = { y = y, h = M.step, a = e }
			rows[#rows + 1] = open
			y = y + M.step
		end
	end
	return rows, y
end

-- The rows in sight drawn at their places in the scrolled child.
local function ShowRows(panel)
	local lp = panel.loot
	local grid = lp.grid
	local at = grid:GetVerticalScroll() or 0
	local cells, heads = 0, 0
	local waits = false
	for _, row in ipairs(lp.rowList or {}) do
		if row.y + row.h > at + 0.5 and row.y < at + grid.viewH - 0.5 then
			if row.head then
				heads = heads + 1
				local head = lp.heads[heads] or Cells.NewHead(lp.gridChild)
				lp.heads[heads] = head
				head.label:SetText(row.head.head)
				head.count:SetText(("(%d)"):format(row.head.n))
				head:ClearAllPoints()
				head:SetPoint("TOPLEFT", 6, -row.y)
				head:Show()
			else
				for column, e in ipairs({ row.a, row.b }) do
					cells = cells + 1
					local cell = lp.rows[cells] or Cells.New(lp.gridChild, panel)
					lp.rows[cells] = cell
					if e.item.recipe and e.opts.recipes then Cells.FillRecipe(cell, e.item, lp.M)
					else
						e.opts.M = lp.M
						Cells.Fill(cell, e.item, e.opts)
					end
					if lp.marked == e.item.id and not e.opts.quest then cell.selected:Show() end
					cell:ClearAllPoints()
					cell:SetPoint("TOPLEFT", C.X[column], -row.y)
					cell:SetAlpha(1)
					if cell.gainLoading then waits = true end
				end
			end
		end
	end
	for i = cells + 1, #lp.rows do lp.rows[i]:Hide() end
	for i = heads + 1, #lp.heads do lp.heads[i]:Hide() end
	lp.shownRows = cells
	if not lp.filling then Loot.ItemsWaited() end -- (a draw asks once, when it is done)
	Loot.RetryGain(panel, waits)
end

-- The gain of a worn item not loaded yet: asked again in a second, five times at most.
function Loot.RetryGain(panel, waits)
	local lp = panel.loot
	if not waits then lp.gainTries = 0 return end
	if lp.gainRetry or (lp.gainTries or 0) >= 5 then return end
	lp.gainRetry = true
	C_Timer.After(1, K.Guard(function()
		lp.gainRetry = nil
		if not lp:IsVisible() then return end
		lp.gainTries = (lp.gainTries or 0) + 1
		Draw(panel, "quiet")
	end))
end

-- Scrolled to the row that starts at or after want.
local function ScrollGrid(panel, want)
	local lp = panel.loot
	local most = math.max(0, (lp.gridH or 0) - lp.grid.viewH)
	local to = most
	for _, row in ipairs(lp.rowList or {}) do if row.y >= want - 0.5 then to = math.min(most, row.y) break end end
	lp.grid:SetVerticalScroll(to)
	lp.grid:UpdateFades()
	ShowRows(panel)
end

local function GridWheel(panel, delta)
	local lp = panel.loot
	local at = lp.grid:GetVerticalScroll() or 0
	local step = lp.M.step * 2
	if delta > 0 then
		local to = 0
		for _, row in ipairs(lp.rowList or {}) do if row.y <= at - step + 0.5 then to = row.y end end
		ScrollGrid(panel, to)
	else
		ScrollGrid(panel, at + step)
	end
end

-- The list in the room there is (bottom: where it ends at most): roomy cells while they fit, else tight ones; more than
-- that scrolls. Returns where it ends.
local function DrawGrid(panel, list, room, keep)
	local lp = panel.loot
	local M = C.ROOMY
	local rows, height = Rows(list, M)
	if height > room then
		M = C.TIGHT
		rows, height = Rows(list, M)
	end
	lp.M, lp.rowList, lp.gridH = M, rows, height
	local view = height
	if height > room then
		view = 0
		for _, row in ipairs(rows) do if row.y + row.h <= room + 0.5 then view = row.y + row.h end end
	end
	lp.grid:SetHeight(math.max(1, view))
	lp.grid.viewH = view
	lp.grid:SetContentHeight(height)
	if keep then ScrollGrid(panel, math.min(lp.grid:GetVerticalScroll() or 0, math.max(0, height - view)))
	else ScrollGrid(panel, 0) end
	return view
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

function Loot.Build(panel)
	local inset = K.Inset(panel, L.RIGHT_X, L.TOP_Y, R.W, R.H)
	panel.lootInset = inset
	local lp = CreateFrame("Frame", nil, inset)
	Lift(lp, 12)
	lp:SetPoint("TOPLEFT")
	lp:SetSize(R.W, R.H)
	lp:SetClipsChildren(true)
	lp.inset = inset
	-- The head.
	local head = CreateFrame("Frame", nil, lp)
	head:SetPoint("TOPLEFT", R.HEAD_X, -R.HEAD_Y)
	head:SetSize(R.HEAD_W, R.HEAD_H)
	head:SetClipsChildren(true)
	head.stone = head:CreateTexture(nil, "BACKGROUND")
	head.stone:SetAllPoints()
	A.Set(head.stone, "stone")
	head.fade = head:CreateTexture(nil, "ARTWORK")
	head.fade:SetPoint("TOPLEFT", R.PAINT_X, 0)
	head.fade:SetSize(R.PAINT_FADE, R.HEAD_H)
	head.paint = head:CreateTexture(nil, "ARTWORK")
	head.paint:SetPoint("TOPLEFT", R.PAINT_X + R.PAINT_FADE, 0)
	head.paint:SetSize(R.PAINT_W - R.PAINT_FADE, R.HEAD_H)
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = A.Solid(head, "OVERLAY", 0, 0, 0, 0.9)
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[3] then line:SetHeight(1) else line:SetWidth(1) end
	end
	head.words = CreateFrame("Frame", nil, head)
	head.words:SetAllPoints()
	head.name = Font(head.words, "OVERLAY", "GameFontNormalLarge", 18)
	head.name:SetPoint("TOPLEFT", 12, -8)
	head.line = Font(head.words, "OVERLAY", "GameFontHighlightSmall", 11)
	head.line:SetPoint("TOPLEFT", 12, -32)
	A.Color(head.line, A.HI)
	lp.head = head
	lp.rule = A.Rule(lp, "ARTWORK", 7)
	lp.rule:SetPoint("TOPLEFT", R.HEAD_X, -R.RULE_Y)
	lp.rule:SetWidth(R.HEAD_W)
	local wowhead = A.RedButton(head, "Wowhead", 90)
	wowhead:SetPoint("TOPLEFT", 620, -14)
	wowhead:SetScript("OnClick", K.Guard(function(self) if lp.npcShown then A.CopyBox(self, A.WOWHEAD_NPC:format(lp.npcShown)) end end))
	wowhead:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Wowhead Forever", 1, 1, 1)
		GameTooltip:AddLine("The page of the one shown, as a link to copy.", nil, nil, nil, true)
		GameTooltip:Show()
	end)
	wowhead:SetScript("OnLeave", A.HideTip)
	lp.wowhead = wowhead
	-- What changes with the boss, as one frame, so it fades as one.
	lp.content = CreateFrame("Frame", nil, lp)
	lp.content:SetAllPoints()
	lp.grid, lp.gridChild = K.Scroll(lp.content, 0, R.TOP, R.GRID_W, R.BOTTOM - R.TOP, 14, 18)
	lp.grid:HookScript("OnVerticalScroll", K.Guard(function()
		-- (the bar's own drag and arrows: the rows in sight follow)
		if lp.rowList and not lp.drawing then
			lp.drawing = true
			ShowRows(panel)
			lp.drawing = nil
		end
	end))
	lp.grid:EnableMouseWheel(true)
	lp.grid:SetScript("OnMouseWheel", K.Guard(function(_, delta) GridWheel(panel, delta) end))
	lp.rows, lp.heads = {}, {}
	lp.M = C.ROOMY
	BuildStage(lp)
	-- Abilities and Kills: their own scrolled page (DungeonsFinderBoss.lua).
	lp.scroll, lp.child = K.Scroll(lp.content, 0, R.TOP, R.GRID_W, R.BOTTOM - R.TOP, 14, 22)
	lp.scroll:Hide()
	-- Nothing to show: why.
	local none = CreateFrame("Frame", nil, lp.content)
	none:SetPoint("TOP", lp, "TOP", 0, -220)
	none:SetSize(460, 110)
	none.mark = A.Texture(none, "ARTWORK", "lootBag")
	none.mark:SetSize(48, 48)
	none.mark:SetPoint("TOP")
	none.mark:SetDesaturated(true)
	none.mark:SetAlpha(0.75)
	none.title = Font(none, "ARTWORK", "GameFontHighlight", 16)
	none.title:SetPoint("TOP", none.mark, "BOTTOM", 0, -12)
	none.title:SetJustifyH("CENTER")
	none.line = Font(none, "ARTWORK", "GameFontDisable", 12)
	none.line:SetPoint("TOP", none.title, "BOTTOM", 0, -6)
	none.line:SetWidth(460)
	none.line:SetJustifyH("CENTER")
	none.line:SetWordWrap(true)
	none:Hide()
	lp.none = none
	-- The tabs.
	lp.tabs = {}
	local x = R.TAB_X
	for _, def in ipairs(TABS) do
		local key = def[1]
		local tab = A.TopTab(panel, L.TAB_H)
		Lift(tab, 30)
		tab.key = key
		tab:SetSize(R.TAB_W[key], L.TAB_H)
		tab:SetPoint("TOPLEFT", x, -(L.TOP_Y - L.TAB_H))
		tab.text:SetText(def[2])
		tab:SetMotionScriptsWhileDisabled(true)
		tab:SetScript("OnClick", K.Guard(function(self) if not self.off then Loot.SetTab(panel, self.key, true) end end))
		tab:SetScript("OnEnter", function(self)
			if not self.off then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:SetText(self.key == "map" and "No map for this one" or "Choose a boss first", 1, 1, 1)
			GameTooltip:Show()
		end)
		tab:SetScript("OnLeave", A.HideTip)
		tab:Hide()
		lp.tabs[key] = tab
		x = x + R.TAB_W[key] + R.TAB_GAP
	end
	-- The filter (in Recipes: the professions) and the search.
	local filter = CreateFrame("Button", nil, panel)
	Lift(filter, 15)
	filter:SetPoint("TOPLEFT", R.FILTER_X, -R.FILTER_Y)
	filter:SetSize(R.FILTER_W, R.FILTER_H)
	filter.art = A.Texture(filter, "BACKGROUND", "dropdown")
	filter.art:SetAllPoints()
	filter.text = Font(filter, "ARTWORK", "GameFontHighlight", 12)
	filter.text:SetPoint("LEFT", 10, 0)
	filter:SetScript("OnClick", K.Guard(function(self) Loot.FilterMenu(self, panel) end))
	filter:Hide()
	lp.filter = filter
	local ok, search = pcall(CreateFrame, "EditBox", nil, panel, "SearchBoxTemplate")
	if not ok then search = CreateFrame("EditBox", nil, panel, "InputBoxTemplate") end
	Lift(search, 15)
	search:SetSize(R.SEARCH_W - 6, 20)
	search:SetPoint("TOPLEFT", panel, "TOPLEFT", R.SEARCH_X + 6, -(R.SEARCH_Y + 1))
	search:SetAutoFocus(false)
	if search.Instructions then search.Instructions:SetText("Search all loot") end
	search:HookScript("OnTextChanged", K.Guard(function(self)
		local text = self:GetText() or ""
		if text == V.query then return end
		V.query = text
		if #text >= 2 and lp:IsShown() then SearchSoon() return end -- (every instance is gone through: not at each letter)
		-- On Recent runs a search leaves it for the results.
		if K.S.special == "recent" and #text >= 2 then
			K.S.special = nil
			K.Render(panel.finder)
			return
		end
		Draw(panel, "quiet")
	end))
	search:HookScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
	search:Hide()
	lp.search = search
	itemWatch:Attach(lp)
	-- A profession skill-up changes what Recipes calls learnable: heard only while this view shows.
	lp:HookScript("OnShow", K.Guard(function()
		Loot.AskAgain() -- (each opening)
		Loot.SkillEvents(lp:IsVisible() and true or false)
	end))
	lp:HookScript("OnHide", K.Guard(function() Loot.SkillEvents(false) end))
	if ns.DungeonFinderMap then ns.DungeonFinderMap.Build(panel, lp) end
	lp:Hide()
	inset:Hide()
	-- Last: a build that failed half way leaves no half-built view for Hide and Draw to trip on.
	panel.loot = lp
end

--------------------------------------------------------------------------------
-- The filter's menu
--------------------------------------------------------------------------------

local SLOTS = { "INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_CLOAK", "INVTYPE_CHEST", "INVTYPE_ROBE", "INVTYPE_WRIST",
	"INVTYPE_HAND", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_FINGER", "INVTYPE_TRINKET", "INVTYPE_WEAPON",
	"INVTYPE_2HWEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_HOLDABLE", "INVTYPE_SHIELD", "INVTYPE_RANGED",
	"INVTYPE_RANGEDRIGHT", "INVTYPE_THROWN", "INVTYPE_RELIC" }
local FILTERS = { { "all", "All items" }, { "usable", "Usable by you" }, { "wish", "On my wishlist" }, { "new", "New in Forever" } }

function Loot.FilterMenu(owner, panel)
	local lp = panel.loot
	if lp.profs and lp.profsFor then
		ns.DropdownMenu(owner, function(_, root)
			root:CreateTitle("Profession")
			for _, prof in ipairs(lp.profs) do
				root:CreateRadio(("%s (%d)"):format(prof.name, prof.n), function() return lp.prof == prof.key end, function()
					ns.DungeonLootRecipes.SetChosen(lp.profsFor, prof.key)
					Draw(panel, "tab")
				end)
			end
		end, { style = "blizzard" })
		return
	end
	local className = UnitClass("player")
	ns.DropdownMenu(owner, function(_, root)
		root:CreateTitle("Show")
		for _, choice in ipairs(FILTERS) do
			local label = choice[1] == "usable" and ("Usable by " .. (className or "you")) or choice[2]
			root:CreateRadio(label, function() return V.filter == choice[1] end, function() V.filter = choice[1] Draw(panel, "quiet") end)
		end
		local slots = root:CreateButton("Slot")
		slots:CreateRadio("Any slot", function() return V.slot == nil end, function() V.slot, V.slotLabel = nil, nil Draw(panel, "quiet") end)
		-- One entry per label: the client names two codes alike (Chest: chest and robe; Ranged: bows and wands).
		local order, codes = {}, {}
		for _, loc in ipairs(SLOTS) do
			local label = _G[loc]
			if type(label) == "string" and label ~= "" then
				if not codes[label] then codes[label] = {} order[#order + 1] = label end
				codes[label][loc] = true
			end
		end
		for _, label in ipairs(order) do
			slots:CreateRadio(label, function() return V.slotLabel == label end, function()
				V.slot, V.slotLabel = codes[label], label
				Draw(panel, "quiet")
			end)
		end
	end, { style = "blizzard" })
end

local function FilterText(lp)
	local text = "All items"
	if lp.profsFor then
		for _, prof in ipairs(lp.profs) do if prof.key == lp.prof then text = prof.name end end
	else
		for _, choice in ipairs(FILTERS) do if choice[1] == V.filter then text = choice[2] end end
		if V.slotLabel then text = V.filter == "all" and V.slotLabel or (text .. ", " .. V.slotLabel) end
	end
	lp.filter.text:SetWidth(0)
	lp.filter.text:SetText(text)
	Cells.StepFont(lp.filter.text, R.FILTER_W - 34, { 12, 11, 10 })
	lp.filter.text:SetWidth(R.FILTER_W - 34)
	lp.filter.text.cutWithTip = true -- (two filters at once: the menu shows both)
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local function DrawTabs(lp, tab, entry, hasMap, searching)
	for _, def in ipairs(TABS) do
		local key = def[1]
		local t = lp.tabs[key]
		t:Show()
		A.SetTabLook(t, tab == key)
		local off = key ~= "loot" and searching
		if key == "map" then off = off or not hasMap
		elseif key ~= "loot" then off = off or not entry or (entry.kind ~= "boss" and entry.kind ~= "rare") end
		t.off = off and true or nil
		if off then t.text:SetTextColor(0.5, 0.5, 0.5) end
		for _, piece in pairs(t.pieces) do piece:SetDesaturated(off and true or false) end
	end
end

local function DrawHead(lp, instance, entry, count, animate)
	local head = lp.head
	local file = instance and K.EJFile(instance)
	if head.file ~= (file or "none") then
		head.file = file or "none"
		local painted = file and head.paint:SetTexture(file) ~= false
		head.paint:SetShown(painted and true or false)
		head.fade:SetShown(painted and true or false)
		if painted then
			head.fade:SetTexture(file)
			local l, r, t, b = PaintCoords(instance.key, R.PAINT_W, R.HEAD_H)
			local cut = l + (r - l) * R.PAINT_FADE / R.PAINT_W
			head.fade:SetTexCoord(l, cut, t, b)
			head.paint:SetTexCoord(cut, r, t, b)
			if head.fade.SetGradient and CreateColor then
				pcall(head.fade.SetGradient, head.fade, "HORIZONTAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 1))
			end
			if animate then A.Animate(head, "paint", R.IN, 0, function(p) head.paint:SetAlpha(p) head.fade:SetAlpha(p) end) end
		end
	end
	local title, bits = "", {}
	if not instance then
		title = ("\"%s\""):format(V.query)
		local places = 0
		for _ in pairs(V.perDungeon or {}) do places = places + 1 end
		bits[1] = count == 0 and "Nothing found" or ("%s in %s"):format(A.Plural(count, "item", "items"), A.Plural(places, "place", "places"))
	else
		bits[1] = instance.name
		if entry then
			local rec = entry.rec
			title = rec.name or "?"
			if entry.kind == "boss" or entry.kind == "rare" then
				local level = Loot.LevelText(rec)
				local kind = entry.kind == "rare" and "Rare Elite" or (instance.raid or level == "??") and "Boss" or (rec.elite and "Elite" or "")
				if level and level ~= "??" then
					bits[#bits + 1] = ("%sLevel %s|r %s"):format(A.Hex(Loot.LevelColor(rec)), level, kind)
				elseif kind ~= "" then
					bits[#bits + 1] = kind
				end
			end
			if count > 0 then bits[#bits + 1] = A.Plural(count, entry.kind == "recipes" and "recipe" or "item", entry.kind == "recipes" and "recipes" or "items") end
			-- (a boss with a stage and no items: the stage has the pane, the head says what the empty plate said)
			if (entry.kind == "boss" or entry.kind == "rare") and #(entry.items or {}) == 0 then bits[#bits + 1] = "No loot known yet" end
			if entry.kind == "recipes" then
				local learn = ns.DungeonLootRecipes.Learnable(instance.key)
				if learn > 0 then bits[#bits + 1] = ("%d you can learn"):format(learn) end
			end
		else
			title = instance.name
			bits[1] = instance.raid and A.Plural(instance.size or 0, "player", "players") or K.G.LevelRange(instance)
		end
		if (instance.raid and not instance.open) or K.Closed(instance) then bits[#bits + 1] = "|cffff8040Not open yet|r" end
	end
	head.name:SetWidth(0)
	head.name:SetText(title)
	Cells.StepFont(head.name, 580, { 18, 16, 14 })
	head.name:SetWidth(580)
	head.line:SetText(table.concat(bits, SEP))
	head.line:SetWidth(590)
	lp.wowhead:SetShown(lp.npcShown ~= nil)
end

-- The items of an entry as the grid's list, and how many of them show.
local function ListOf(lp, instance, entry)
	lp.profs, lp.prof, lp.profsFor = nil, nil, nil
	if entry.kind == "recipes" then
		local list, n = {}, 0
		local view, profs, prof = ns.DungeonLootRecipes.View(instance.key)
		lp.profs, lp.prof, lp.profsFor = profs, prof, instance.key
		for _, e in ipairs(view) do
			if e.head then list[#list + 1] = e else n = n + 1 list[#list + 1] = { item = e, opts = { recipes = true } } end
		end
		return list, n
	end
	local list, n = {}, 0
	local source = entry.kind == "drops"
	if not source and V.filter == "all" and not V.slot then
		for _, quest in ipairs(Loot.QuestItems(instance, entry)) do list[#list + 1] = { item = { id = 0 }, opts = { quest = quest } } end
	end
	local from = source and ("Drops in " .. instance.name) or ("Drops from " .. (entry.rec.name or "?") .. " in " .. instance.name)
	local items = entry.items
	if source and not entry.shared then items = Loot.DropOrder(items) elseif not source then items = Loot.BossOrder(items) end
	for _, item in ipairs(items) do
		if Loot.Passes(item) then
			n = n + 1
			list[#list + 1] = { item = item, opts = { rec = entry.rec, source = source, from = from, chosen = source and V.item[instance.key] == item.id } }
		end
	end
	return list, n
end

local function ShowNone(lp, title, line)
	lp.none:SetShown(title ~= nil)
	if not title then return end
	lp.none.title:SetText(title)
	lp.none.line:SetText(line or "")
end

local function Fill(panel, instance, list, entry, wing, tab, how)
	local lp = panel.loot
	local Map, Boss = ns.DungeonFinderMap, ns.DungeonFinderBoss
	local keep = how == "quiet" or how == "item"
	local count = 0
	ShowNone(lp, nil)
	lp.grid:Hide()
	lp.stage:Hide()
	lp.scroll:Hide()
	if Boss then Boss.Hide(panel) end
	if Map and tab ~= "map" then Map.Hide(panel) end
	if not instance then
		-- A search: every find, with the boss and the instance on its line.
		local found = {}
		for _, hit in ipairs(list) do found[#found + 1] = { item = hit.item, opts = { hit = hit } } end
		count = #found
		lp.grid:Show()
		DrawGrid(panel, found, R.BOTTOM - R.TOP, keep)
		StopWait(lp.stage)
		if count == 0 then ShowNone(lp, "Nothing found", "No boss, trash or rare drops anything with that name.") end
		return count
	end
	if not entry then
		StopWait(lp.stage)
		lp.rowList = {}
		ShowNone(lp, "No loot known yet", K.Closed(instance) and "It is not open on Forever yet." or nil)
		return 0
	end
	local items, n = ListOf(lp, instance, entry)
	count = n
	lp.lootCount = n
	if tab == "map" then
		StopWait(lp.stage)
		Map.Draw(panel, instance, list, wing, how)
	elseif tab == "loot" then
		local mobItem
		if entry.kind == "drops" and V.item[instance.key] then
			for _, item in ipairs(entry.items) do if item.id == V.item[instance.key] and Loot.TopMob(item) then mobItem = item end end
		end
		lp.grid:Show()
		-- (a boss with a model, a comment or abilities: its stage has room under any list)
		local room = R.BOTTOM - R.TOP - (mobItem and (R.MOB_STAGE + R.STAGE_GAP) or StageHas(entry) and (R.STAGE_KEEP + R.STAGE_GAP) or 0)
		local view = DrawGrid(panel, items, room, keep)
		DrawStage(lp, instance, entry, mobItem, view + (view > 0 and R.STAGE_GAP or 0))
		if #items == 0 and not lp.stage:IsShown() then
			if #entry.items == 0 then ShowNone(lp, "No loot known yet") else ShowNone(lp, "Nothing here", "No item passes the filter.") end
		end
		lp.emptyNote = #items == 0
	else
		StopWait(lp.stage)
		lp.scroll:Show()
		Boss.Draw(panel, instance, entry, tab)
	end
	return count
end

-- The item's row in sight.
local function InSight(panel, itemID)
	local lp = panel.loot
	for _, row in ipairs(itemID and lp.rowList or {}) do
		if (row.a and row.a.item.id == itemID) or (row.b and row.b.item.id == itemID) then
			local at = lp.grid:GetVerticalScroll() or 0
			if row.y < at - 0.5 or row.y + row.h > at + lp.grid.viewH + 0.5 then ScrollGrid(panel, row.y) end
			return
		end
	end
end

-- The rest of the open instance's items asked for while its first boss is read, a few at a time: the next boss clicked
-- has its icons at once (report 20261214-040611: "..." - each boss asked only when clicked).
local function Ahead(lp, instance)
	if not instance or lp.aheadOf == instance.key or not (C_Item.RequestLoadItemDataByID and C_Item.IsItemDataCachedByID) then return end
	lp.aheadOf = instance.key
	local ids, seen = {}, {}
	for _, entry in ipairs(Loot.Entries(instance) or {}) do
		for _, item in ipairs(entry.items) do
			if type(item.id) == "number" and item.id > 0 and not seen[item.id] then
				seen[item.id] = true
				if ns.Plain(ns.Call(C_Item.IsItemDataCachedByID, item.id)) == false then ids[#ids + 1] = item.id end
			end
		end
	end
	local at = 1
	local function Some()
		if lp.aheadOf ~= instance.key then return end
		if not lp:IsVisible() then lp.aheadOf = nil return end -- (asked for again when it is open)
		for i = at, math.min(#ids, at + R.AHEAD - 1) do ns.Call(C_Item.RequestLoadItemDataByID, ids[i]) end
		at = at + R.AHEAD
		if at <= #ids then C_Timer.After(R.AHEAD_GAP, K.Guard(Some)) end
	end
	if #ids > 0 then C_Timer.After(R.AHEAD_GAP, K.Guard(Some)) end
end

-- The items of this draw that are still on their way: when the first was asked for, and a word on those that never come
-- (a raid not open yet can list an item the client does not have - its ring turned on and on).
local waits = { since = {} } -- item id -> when it was first waited for; n, from: a batch, for the trace
local GiveUpItems
local function LookAtItems()
	local now, lost, left = GetTime(), 0, false
	for id in pairs(itemWatch.waiting) do
		local since = waits.since[id] or now
		if now - since >= R.ITEM_GIVE_UP - 0.05 then
			if not waits.given[id] then waits.given[id], itemWatch.failed[id] = true, true lost = lost + 1 end
		else
			left = true
		end
	end
	if lost > 0 then
		Loot.Note(("%d items: nothing after %d s"):format(lost, R.ITEM_GIVE_UP))
		waits.from = nil
		local panel = K.OpenPanel()
		if panel then Loot.Redraw(panel, "quiet") end
	end
	if left then GiveUpItems() end
end
GiveUpItems = ns.Debounce(1, K.Guard(LookAtItems))
waits.given = {}
-- After every fill, a scroll's too.
function Loot.ItemsWaited()
	local n, now = 0, GetTime()
	for id in pairs(itemWatch.waiting) do
		if not waits.given[id] then
			waits.since[id] = waits.since[id] or now
			n = n + 1
		end
	end
	for id in pairs(waits.since) do if not itemWatch.waiting[id] then waits.since[id] = nil end end
	if n > 0 then
		GiveUpItems()
		if not waits.from then waits.from, waits.n = now, n end
	elseif waits.from then
		Loot.Note(("%d items here after %.1f s"):format(waits.n, now - waits.from))
		waits.from = nil
	end
end
function Loot.AskAgain() wipe(itemWatch.failed) wipe(waits.given) wipe(waits.since) end

-- how: nil (a fresh draw), "quiet" (in place: typing, a star, an item loaded), "boss" (another entry chosen), "tab",
-- "item" (a trash drop's mob), "wing" (a floor of the map).
function Draw(panel, how)
	local lp = panel.loot
	if not lp then return end
	if K.S.mode ~= "loot" then return end
	itemWatch:Clear() -- what this draw finds still loading is waited for again
	local searching = #V.query >= 2
	local instance = Loot.Current()
	if not (instance or searching) then return end
	lp.inset:Show()
	lp:Show()
	Loot.SkillEvents(lp:IsVisible() and true or false)
	Loot.ShowFooter(panel)
	local had = V.perDungeon ~= nil
	local hits
	if searching then hits, V.perDungeon = Loot.Search(V.query) else V.perDungeon = nil end
	if searching or had then K.DrawList(panel) end
	local list, entry, wing, tab = nil, nil, nil, "loot"
	if searching then
		instance, list = nil, hits
	else
		list = Loot.Entries(instance)
		if list and #list > 0 then entry, wing = Loot.Chosen(instance, list, Loot.Wings(list)) end
	end
	local Map = ns.DungeonFinderMap
	local hasMap = instance ~= nil and Map ~= nil and Map.Data(instance.key) ~= nil
	if entry then
		if V.view == "map" then tab = hasMap and "map" or "loot"
		elseif entry.kind == "boss" or entry.kind == "rare" then tab = V.sub end
	end
	local fresh = lp.drawnKey ~= (instance and instance.key or "search")
	lp.drawnKey = instance and instance.key or "search"
	lp.tab, lp.sub, lp.entry = tab, tab, entry
	lp.npcShown = entry and (entry.kind == "boss" or entry.kind == "rare") and entry.rec.id or nil
	if entry and entry.kind == "drops" and V.item[instance.key] then
		for _, item in ipairs(entry.items) do if item.id == V.item[instance.key] then lp.npcShown = Loot.TopMob(item) and Loot.TopMob(item).npc or nil end end
	end
	if how ~= "quiet" then lp.marked = nil end
	DrawTabs(lp, tab, entry, hasMap, searching)
	lp.filter:SetShown(tab == "loot")
	local landing = Loot.landing -- (a find or For me lands on an item: drawn at once, the item marked right after)
	Loot.landing = nil
	local swap = not landing and (how == "boss" or how == "tab" or how == "item" or (how == nil and fresh and lp.everDrawn)) and not A.Quiet()
	lp.everDrawn = true
	local function All()
		lp.filling = true
		local count = Fill(panel, instance, list, entry, wing, tab, how)
		lp.filling = nil
		if how == "item" and instance then InSight(panel, V.item[instance.key]) end
		DrawHead(lp, instance, entry, count, swap)
		FilterText(lp)
		if tab == "loot" then Loot.ItemsWaited() end
		Ahead(lp, instance)
	end
	local parts = { lp.content, lp.head.words }
	if not swap then
		A.Stop(lp, "swap")
		for _, part in ipairs(parts) do part:SetAlpha(1) end
		All()
		return
	end
	local filled = false
	A.Timeline(lp, "swap", R.OUT + R.IN, function(seconds, last)
		if not filled and (seconds >= R.OUT or last) then
			filled = true
			All()
		end
		local alpha = filled and A.EaseOut(A.Part(seconds, R.OUT, R.IN)) or 1 - A.Part(seconds, 0, R.OUT)
		if last then alpha = 1 end
		for _, part in ipairs(parts) do part:SetAlpha(alpha) end
	end)
end

--------------------------------------------------------------------------------
-- Choosing
--------------------------------------------------------------------------------

-- A boss, a rare, Trash or Recipes chosen in the list.
function Loot.Choose(panel, index)
	local instance = Loot.Current()
	if not instance then return end
	local same = V.chosen[instance.key] == index and V.item[instance.key] == nil
	V.chosen[instance.key] = index
	V.item[instance.key] = nil
	V.folded = nil
	if V.view == "map" then V.view = "loot" end -- (the map names every boss at once: choosing one is asking for its loot)
	K.DrawList(panel)
	Tree.Reveal(panel)
	Draw(panel, same and "quiet" or "boss")
end

-- A trash drop clicked: its mob on the stage; clicked again: the whole list back.
function Loot.ChooseItem(panel, item)
	local instance = Loot.Current()
	if not instance then return end
	V.item[instance.key] = V.item[instance.key] ~= item.id and item.id or nil
	Draw(panel, "item")
end

-- A wing's head: that wing open, its first boss chosen.
function Loot.ChooseWing(panel, wing)
	local instance = Loot.Current()
	local list = instance and Loot.Entries(instance)
	if not list or V.wing[instance.key] == wing then return end
	V.wing[instance.key] = wing
	V.item[instance.key] = nil
	V.floor[instance.key] = nil -- the wing decides the map's floor again
	for _, entry in ipairs(list) do
		if entry.kind == "boss" and entry.wing == wing then V.chosen[instance.key] = entry.index break end
	end
	K.GlideList(panel, function() K.DrawList(panel) Tree.Reveal(panel) end)
	Draw(panel, V.view == "map" and "wing" or "boss")
end

function Loot.SetTab(panel, key, animate)
	local instance = Loot.Current()
	if not (panel.loot and instance) or #V.query >= 2 then return end
	if key == "map" then
		if not (ns.DungeonFinderMap and ns.DungeonFinderMap.Data(instance.key)) then return end
		V.view = "map"
	else
		V.view, V.sub = "loot", key
	end
	Draw(panel, animate and "tab" or "quiet")
end

-- An instance shown whatever mode the window's list had before: a dungeon by its index, a raid by its row.
local function Show(panel, instance)
	if instance.raid then
		K.SelectSpecial(panel.finder, "raid:" .. instance.key)
		return true
	end
	for i, d in ipairs(K.G.All()) do
		if d == instance then
			K.SelectDungeon(panel.finder, i)
			return true
		end
	end
	return false
end

-- A search's find clicked: its instance open, its boss chosen, the item marked.
function Loot.GoTo(panel, hit)
	local key = hit.dungeon.key
	V.folded = nil
	V.chosen[key] = hit.entry.index
	V.item[key] = nil
	if hit.entry.wing then V.wing[key] = hit.entry.wing end
	V.query, V.perDungeon, V.view, V.sub = "", nil, "loot", "loot"
	panel.loot.search:SetText("")
	panel.loot.search:ClearFocus()
	Loot.landing = true
	if Show(panel, hit.dungeon) then Loot.MarkItem(panel, hit.item.id) end
end

-- An item's cell in sight, marked and brightened once: where a find or For me landed. Returns the cell.
function Loot.MarkItem(panel, itemID)
	local lp = panel and panel.loot
	if not lp then return nil end
	for _, row in ipairs(lp.rowList or {}) do
		for _, e in ipairs({ row.a or false, row.b or false }) do
			if e and e.item.id == itemID and not e.opts.quest then
				lp.marked = itemID
				local at = lp.grid:GetVerticalScroll() or 0
				if row.y < at or row.y + row.h > at + lp.grid.viewH then ScrollGrid(panel, row.y - 2 * lp.M.step) else ShowRows(panel) end
				for _, cell in ipairs(lp.rows) do
					if cell:IsShown() and cell.item and cell.item.id == itemID and not cell.quest then
						if not cell.flash then
							cell.flash = A.Sliced(cell, "BORDER", 0, "rowHover")
							cell.flash:SetBlendMode("ADD")
						end
						A.Animate(cell, "flash", 0.26, 0, function(p) cell.flash:SetAlpha(0.3 * (1 - p)) end)
						return cell
					end
				end
			end
		end
	end
	return nil
end

-- For me going to a drop: its boss chosen with its wing, a search and a filter that would hide the item cleared;
-- Loot.MarkItem after the draw marks its cell.
function Loot.Reveal(dungeon, entryIndex, wing, itemID)
	if not (dungeon and dungeon.key) then return end
	V.folded = nil
	V.chosen[dungeon.key] = entryIndex
	if wing then V.wing[dungeon.key] = wing end
	local list = Loot.Entries(dungeon)
	local entry = list and list[entryIndex]
	V.item[dungeon.key] = (entry and entry.kind == "drops") and itemID or nil
	Loot.landing = true
	V.query, V.perDungeon, V.view, V.sub = "", nil, "loot", "loot"
	local panel = K.OpenPanel()
	if panel and panel.loot then panel.loot.search:SetText("") panel.loot.search:ClearFocus() end
	if itemID and not Loot.Passes({ id = itemID }) then V.filter, V.slot, V.slotLabel = "all", nil, nil end
end

-- For me going to the recipe of a crafted piece: the dungeon's Recipes on that profession. False when it has none.
function Loot.RevealRecipe(dungeon, itemID)
	local Recipes = ns.DungeonLootRecipes
	local recipe = Recipes and Recipes.Item(itemID)
	local list = recipe and Loot.Entries(dungeon)
	local entry = list and list[#list]
	if not (entry and entry.kind == "recipes") then return false end
	Loot.Reveal(dungeon, entry.index, nil, nil)
	Recipes.SetChosen(dungeon.key, recipe.line)
	V.filter, V.slot, V.slotLabel = "all", nil, nil
	return true
end

-- From outside the pane (Recent runs, the world map companion): the entry of npc chosen, the tab set; then the window's
-- panel on that instance, a dungeon or a raid. False when nothing is known of it.
function Loot.OpenOn(finder, key, npc, view, sub)
	local instance = Loot.Raid(key)
	local index
	for i, d in ipairs(K.G.All()) do if d.key == key then instance, index = d, i end end
	local list = instance and Loot.Entries(instance)
	if not list then return false end
	V.folded = nil
	for _, entry in ipairs(npc and list or {}) do
		local hit = entry.rec.id == npc
		for _, member in ipairs(entry.rec.members or {}) do if member == npc then hit = true end end
		if hit then
			V.chosen[key], V.item[key] = entry.index, nil
			if entry.wing then V.wing[key] = entry.wing end
			break
		end
	end
	V.view = view == "map" and ns.DungeonFinderMap and ns.DungeonFinderMap.Data(key) and "map" or "loot"
	V.sub = sub or "loot"
	if index then return K.GoTo(finder, "loot", index) end
	K.S.special = "raid:" .. key
	if not K.GoTo(finder, "loot") then return false end
	Tree.Reveal(K.OpenPanel())
	return true
end

-- A pin of the Map tab clicked: its boss, on Loot.
function Loot.FromPin(panel, npc)
	local instance = Loot.Current()
	for _, entry in ipairs(instance and Loot.Entries(instance) or {}) do
		local hit = entry.rec.id == npc
		for _, member in ipairs(entry.rec.members or {}) do if member == npc then hit = true end end
		if hit then
			V.view, V.sub = "loot", "loot"
			if entry.wing then V.wing[instance.key] = entry.wing end
			Loot.Choose(panel, entry.index)
			return
		end
	end
end

--------------------------------------------------------------------------------
-- The window's calls
--------------------------------------------------------------------------------

function Loot.Draw(panel)
	if not panel.loot then Loot.Build(panel) end
	Draw(panel, nil)
end

-- A redraw of what shows (the map's floor menu: "wing" fades the new floor in).
function Loot.Redraw(panel, how)
	if panel and panel.loot and panel.loot:IsShown() then Draw(panel, how) end
end

-- The search (it works from Recent runs too) and the filter.
function Loot.ShowFooter(panel)
	if not panel.loot then Loot.Build(panel) end
	local lp = panel.loot
	lp.search:Show()
	if K.S.special == "recent" then
		lp.filter:Hide()
		for _, tab in pairs(lp.tabs) do tab:Hide() end
	end
end

function Loot.Hide(panel)
	local lp = panel.loot
	if not lp then return end
	A.Stop(lp, "swap")
	lp:Hide()
	lp.inset:Hide()
	lp.search:Hide()
	lp.filter:Hide()
	for _, tab in pairs(lp.tabs) do tab:Hide() end
	if ns.DungeonFinderMap then ns.DungeonFinderMap.Hide(panel) end
	if panel.treePin then panel.treePin:Hide() end
end

-- The search emptied (another row chosen in the list).
function Loot.ClearSearch(panel)
	local lp = panel and panel.loot
	if not lp or V.query == "" then return end
	V.query, V.perDungeon = "", nil
	lp.search:SetText("")
	lp.search:ClearFocus()
end

function Loot.Paused() Loot.SkillEvents(false) end

--------------------------------------------------------------------------------
-- What comes from outside: a kill, items loading, gear and skill changes
--------------------------------------------------------------------------------

-- Guide > Dungeon runs' data changed ("run", "kill", "loot", "here", "settings"): the list and the pane in place.
function Loot.OnRunsChange(what)
	local panel = K.OpenPanel()
	if not (panel and panel:IsVisible()) then return end
	local S = K.S
	Tree.animateKills = what == "run"
	if what == "kill" or what == "loot" or what == "settings" or what == "here" or what == "run" then K.DrawList(panel) end
	Tree.animateKills = nil
	if S.special == "recent" then
		if ns.DungeonFinderRecent and (what == "kill" or what == "loot") then ns.DungeonFinderRecent.Draw(panel, S.special) end
		return
	end
	if S.mode == "loot" then Loot.Redraw(panel, "quiet") return end
	if S.special then return end
	local dungeon = S.selected and K.G.All()[S.selected]
	if dungeon then K.DrawRunBlock(panel, dungeon, true) end
end

-- Gear or talents changed while the list shows: the gains again, once per 0.3 s at most. A skill-up the same way, heard
-- only while the view shows (SkillEvents).
local gearWatch = CreateFrame("Frame")
local RedrawSoon = ns.Debounce(0.3, K.Guard(function()
	local panel = K.OpenPanel()
	if panel and panel.loot and panel.loot:IsVisible() then Draw(panel, "quiet") end
end))
gearWatch:SetScript("OnEvent", K.Guard(function() RedrawSoon() end))
function Loot.SkillEvents(on)
	if not C_EventUtils.IsEventValid("SKILL_LINES_CHANGED") then return end
	if on then gearWatch:RegisterEvent("SKILL_LINES_CHANGED") else gearWatch:UnregisterEvent("SKILL_LINES_CHANGED") end
end

-- The bank's contents are known once it was opened this session ("In bank" from then on).
local bankWatch = CreateFrame("Frame")
bankWatch:SetScript("OnEvent", function() Loot.BankSeen(true) end)

-- Items arriving (only those a cell waits for; once per 0.2 s at most): in place, the cells that waited fade in.
itemWatch = A.WatchItems(nil, function(arrived)
	local panel = K.OpenPanel()
	local lp = panel and panel.loot
	if not (lp and lp:IsVisible()) then return end
	local was = {}
	for _, cell in ipairs(lp.rows) do if cell:IsShown() and cell.item and cell.loading then was[cell.item.id] = true end end
	Draw(panel, "quiet")
	for _, cell in ipairs(lp.rows) do
		if cell:IsShown() and cell.item and arrived[cell.item.id] and was[cell.item.id] then
			A.Animate(cell, "arrive", 0.16, 0, function(p) cell:SetAlpha(0.35 + 0.65 * p) end)
		end
	end
end, nil, nil, K.Guard)
Loot.SetItemWatch(itemWatch)

-- /spookie lfgprobe's loot lines.
function Loot.Probe()
	local panel = K.OpenPanel()
	local lp = panel and panel.loot
	ns.Print(("  loot: %d items still loading; tab %s, %s cells, %s"):format(itemWatch:Count(), tostring(lp and lp.tab), tostring(lp and lp.shownRows),
		lp and lp.M == C.TIGHT and "tight" or "roomy"))
end

-- The bank, gear and talent changes: only while a feature that weighs gear is on (ns.GearEngineWanted); this tab is one.
ns.GearEngineListen(function(on)
	Loot.listening = on
	for frame, events in pairs({ [bankWatch] = { "BANKFRAME_OPENED" }, [gearWatch] = { "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE" } }) do
		for _, event in ipairs(events) do
			if C_EventUtils.IsEventValid(event) then
				if on then frame:RegisterEvent(event) else frame:UnregisterEvent(event) end
			end
		end
	end
end)
