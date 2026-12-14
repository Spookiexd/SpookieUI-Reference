-- Quality of life > Experience bars: our XP bar laid exactly over the container that shows Blizzard's XP bar (wave 6,
-- docs/mockups/wave6.html sections 1-2 and its Spec). Since 2026-10-09 it is the first row of one frame with the pet's
-- bar (XPFrame.lua: the looks - the bronze frame, or None - and the portraits; XPPetBar.lua: the pet row;
-- docs/mockups/xp-bars-v2.html for the page, states and motion). The first look, the carved wooden hood, went in
-- 0.99.92 (the migration under the module's registration).
--
-- Where (read 2026-10-07 in references/wow-ui-source-forever, Blizzard_StatusTrackingBar):
--   * StatusTrackingBarManager holds two Edit Mode containers, MainStatusTrackingBarContainer and
--     SecondaryStatusTrackingBarContainer (Mainline/StatusTrackingBar.xml). Each shows one bar; container.shownBarIndex
--     is StatusTrackingBarInfo.BarsEnum.Experience (4) for the XP bar (Shared/StatusTrackingManager.lua). With a
--     watched faction the reputation bar (priority 2) takes Main and the XP bar (priority 0) Secondary.
--   * Edit Mode sizes a container with SetSize (Size %, EditModeSystemTemplates.lua), so SetAllPoints on it follows
--     Edit Mode's place and size. Live dump: Main is 715 x 17 at the user's 60 %.
--   * Ours: parent UIParent, strata MEDIUM, level = container + 10 (Blizzard's bar is LOW strata with a MEDIUM text
--     overlay inside the container), so the pointer finds ours.
--   * That container gets SetAlpha(0.001) - never Hide, never SetShown, never a field written (Edit Mode taint) - and
--     back to 1 when the module turns off. Not 0: Blizzard's SetShownBar skips its fade-out at alpha <= 0, and a bar
--     moving between the containers (a watched reputation) could leave both empty. Blizzard's fade-in animation sets the
--     alpha back to 1 when it ends: its OnFinished (HookScript on the AnimationGroup) re-asserts 0.001, as do hooksecurefunc(StatusTrackingBarManager,
--     "UpdateBarsShown") and EventRegistry "EditMode.Exit". While Edit Mode is open ours hides and Blizzard's is full,
--     so it can be picked and moved there.
--   * While Blizzard fades a container out (its FadeOutAnimation runs from alpha 1), our opaque bar covers it; when the
--     XP bar has left it, its alpha is only put back to 1 while it shows a bar.
--   * Blizzard hides its XP bar at max level or with XP off (shownBarIndex is then not Experience): ours hides too.
-- Art: Forever's Camelot status bar atlases (the pet XP bar mockup decoded them from build 1.60.1; UiTextureAtlasMember
-- has every -camelot member used here). The trough and frame are the look's (XPFrame.lua: the bronze frame's slot over
-- its dark bed; None: Blizzard's own, below). Layers bottom to top: the tracked quests (faction yellow, 0.35;
-- 0.92.5, "open" before); quests ready (same, 0.92; off by default since 0.92.5); the rested band cur..cur + rested in the Rested colour over the quest layers (2026-10-11: under
-- them it was hidden by quest XP; 0.88.3: Faded - Your colour, faint -, Blue or White, RESTED_LOOK; Blizzard's
-- prediction layer under it is no longer drawn, so rested is one colour); your XP in Your colour (Purple = the game's
-- experience fill, Blue, Green, Orange, Red - the faction fills - or Tan, the artifact power fill; never Yellow, the
-- quest layers own it) - with the Blue rested colour, Blizzard's rested fill while rested (GetRestState 1), as the
-- game's own bar swaps it (ExpBarOverrides.lua UpdateStatusBarTextures); Blizzard's dividers;
-- the pip at cur + rested (hidden within 1 % of either end, as Blizzard's). Each fill is one texture cropped with
-- SetTexCoord on the atlas' own file, its ends cut straight (0.88.3, the user disliked a rounded end where the XP
-- stops); in the bronze frame a fill that reaches a slot's end runs on under the frame, whose round end shapes it.
-- Look None (0.97.2, XPFrame.lua "None"): Blizzard's own bar, drawn on ours - the background, frame and pip atlases by
-- the element names Blizzard's XML uses, and every fill by its Blizzard name too (XPBar.LookAtlas). On Forever those
-- names draw the -c60 members, which are Blizzard's bar's look; the -camelot members are a different set, ours for the
-- bronze (docs/mockups/xp-bar-looks/xpcmp.js decoded both). The fills' ends are cut straight, as a status
-- bar's: Blizzard's frame shapes them.
-- Dividers (read 2026-10-09, Mainline/StatusTrackingManagerOverrides.lua UpdateDividers, StatusTrackingBarTemplate.xml
-- StatusBarDividerTemplate, Camelot/StatusTrackingBarConstants.lua): n = STATUS_BAR_NUM_SEGMENTS (20 on Forever; 10
-- with the gamepad UI), n - 1 dividers, each a 3 x 10 frame whose LEFT sits at container width / n * i, vertically
-- centred. Ours is the container's size (SetAllPoints), so the same anchors put ours on Blizzard's pixels: N segments
-- filled on ours is N on the game's.
-- Text: none by default since 2026-10-09 (clean bars at rest; the hover panel, XPInfo.lua, carries the numbers). A
-- token the player picks shows Always or On hover (with the pointer on either bar, 120 ms fade, not in combat); the
-- left text moves right of your portrait ring when one is on (XPFrame.Layout -> XPBar.SetTextInset). A token with
-- nothing to say leaves its spot empty: Rate before there is a rate (no placeholder such as "-/h"), Rested, Ready.
-- Motion: every layer's left and width tween 280 ms ease-out from where it was, also in combat (Blizzard's own bar
-- animates gains, GradualAnimatedStatusBar); a level up runs to the end first (200), then fills from 0 (280). Reduce
-- motion snaps (ns.Motion).

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "xpBar"
local Guard = ns.Guard("experience bar")
local issecret = issecretvalue or function() return false end
local XPRate = ns.XPRate

local XPBar = {}
ns.XPBar = XPBar

local DIVIDERS = 20
XPBar.DIVIDERS = DIVIDERS -- the pet bar draws the same set (XPPetBar.lua)
local FILL_TIME, RUN_OUT_TIME = 0.28, 0.2
local OPEN_ALPHA, READY_ALPHA = 0.35, 0.92
-- The rested band over the quest layers (Rested colour; 0.88.3, the user: "..."):
-- Faded - Your colour, faint, so the bar reads as one colour running on; Blue - the game's rested blue, and your XP in
-- it while rested (Blizzard's own bar); White - a pale silver.
local RESTED_LOOK = {
	faded = { alpha = 0.4 },
	blue = { alpha = 0.6 },
	white = { alpha = 0.45, desaturate = true },
}
XPBar.RESTED_CHOICES = { { value = "faded", label = "Faded" }, { value = "blue", label = "Blue" }, { value = "white", label = "White" } }
local PIP_W, PIP_H = 10, 14

local ATLAS = {
	xp = "ui-hud-experiencebar-fill-experience-camelot",
	prediction = "ui-hud-experiencebar-fill-prediction-camelot",
	rested = "ui-hud-experiencebar-fill-rested-camelot", -- the game's XP fill while rested (and our rested band)
	quests = "ui-hud-experiencebar-fill-reputation-faction-yellow-camelot",
	pet = "ui-hud-experiencebar-fill-reputation-faction-green-camelot",
	divider = "ui-hud-experiencebar-divider",
	pip = "ui-hud-experiencebar-frame-pip-camelot",
}
XPBar.ATLAS = ATLAS
-- Look None's frame (Blizzard_StatusTrackingBar: StatusTrackingBarTemplate.xml's Background on the inner bar,
-- StatusTrackingBar.xml's BarFrameTexture on the container), by Blizzard's own names.
local PLAIN = { background = "UI-HUD-ExperienceBar-Background", frame = "UI-HUD-ExperienceBar-Frame" }
XPBar.PLAIN = PLAIN

-- The colour options' fills (UiTextureAtlasMember 35902-35911, all -camelot; checked 2026-10-09).
local FILLS = {
	purple = ATLAS.xp,
	blue = "ui-hud-experiencebar-fill-reputation-faction-blue-camelot",
	green = "ui-hud-experiencebar-fill-reputation-faction-green-camelot",
	yellow = "ui-hud-experiencebar-fill-reputation-faction-yellow-camelot",
	orange = "ui-hud-experiencebar-fill-reputation-faction-orange-camelot",
	red = "ui-hud-experiencebar-fill-reputation-faction-red-camelot",
	tan = "ui-hud-experiencebar-fill-artifactpower-camelot",
}
XPBar.FILLS = FILLS
local NAMES = { purple = "Purple", blue = "Blue", green = "Green", yellow = "Yellow", orange = "Orange", red = "Red", tan = "Tan" }
local function Colours(list)
	local out = {}
	for _, key in ipairs(list) do out[#out + 1] = { value = key, label = NAMES[key] } end
	return out
end
-- Yours has no Yellow (the quest layers own it); the pet's has all seven, Green first (its default).
XPBar.BAR_COLOURS = Colours({ "purple", "blue", "green", "orange", "red", "tan" })
XPBar.PET_COLOURS = Colours({ "green", "blue", "purple", "yellow", "orange", "red", "tan" })

-- The fill atlas of a colour setting (fallback: the colour a bad value falls back to).
function XPBar.FillAtlas(colour, fallback)
	return FILLS[colour] or FILLS[fallback or "purple"]
end

local db
local bar, container, faded
local paintedLook -- the look the bar was last painted in (XPFrame.Look follows where Blizzard's container is)
local hovering = false
local state = { cur = 0, max = 1, level = 0, rested = 0, ready = 0, nReady = 0, open = 0, nOpen = 0, questMean = nil,
	tracked = 0, nTracked = 0, trackedOpen = 0, nTrackedOpen = 0 }
-- A sample on show (XPBar.Sample): the game's XP and quest log are not read meanwhile, so it stays. sampleRate: a
-- sample's XP per hour (Test mode's): it stands for the rate, and the rate shows at rest and folded.
local sampling, sampleRate, presample = false, nil, nil
local shown -- the layer edges on screen now: { cur = { a, b }, ready = ..., open = ..., pred = ..., pip = x }
local editMode = false
local rateTicker
-- Blizzard's container is faded to this, not to 0: at alpha 0 its SetShownBar skips the fade-out (GetAlpha() <= 0) and
-- a bar moving between the two containers (a watched reputation) could leave both empty. 0.001 is invisible, keeps
-- Blizzard's own fade path running, and our opaque bar sits on top.
local FADED = 0.001

--------------------------------------------------------------------------------
-- Art: atlases cropped with SetTexCoord on their own file
--------------------------------------------------------------------------------

local atlasCache = {}
local function AtlasInfo(name)
	if atlasCache[name] ~= nil then return atlasCache[name] or nil end
	local info
	if C_Texture and C_Texture.GetAtlasInfo then
		local ok, result = pcall(C_Texture.GetAtlasInfo, name)
		if ok and type(result) == "table" then info = result end
		if not info then
			-- Off Forever's Camelot skin: Blizzard's mainline member of the same name.
			local plain = name:gsub("%-camelot$", "")
			ok, result = pcall(C_Texture.GetAtlasInfo, plain)
			if ok and type(result) == "table" then info = result info.fallback = plain end
		end
	end
	local file = info and (info.file or info.filename)
	if info and file and type(info.leftTexCoord) == "number" then
		atlasCache[name] = { file = file, l = info.leftTexCoord, r = info.rightTexCoord, t = info.topTexCoord, b = info.bottomTexCoord, name = info.fallback or name }
	else
		atlasCache[name] = false
	end
	return atlasCache[name] or nil
end
XPBar.AtlasInfo = AtlasInfo

-- Look None (XPFrame.LookNone).
local function LookNone() return ns.XPFrame ~= nil and ns.XPFrame.LookNone ~= nil and ns.XPFrame.LookNone() end
XPBar.LookNone = LookNone

-- The atlas a layer draws in the look now: in None Blizzard's own name for it (the -camelot one less its suffix: what
-- Blizzard's bar sets, ExpBarOverrides.lua, ReputationBarOverrides.lua, ArtifactBar.lua), the -camelot one only on a
-- client without that name; in the other looks the name as given.
function XPBar.LookAtlas(name)
	if type(name) ~= "string" or not LookNone() then return name end
	local plain = name:gsub("%-camelot$", "")
	if plain == name or AtlasInfo(plain) or not AtlasInfo(name) then return plain end
	return name
end

-- The part a..b (0..1 from the left) of an atlas on a texture.
local function Crop(texture, name, a, b, flipV)
	local info = AtlasInfo(name)
	if info then
		texture:SetTexture(info.file)
		local l, r = info.l + (info.r - info.l) * a, info.l + (info.r - info.l) * b
		if flipV then texture:SetTexCoord(l, r, info.b, info.t) else texture:SetTexCoord(l, r, info.t, info.b) end
	else
		texture:SetAtlas(name)
	end
end
XPBar.Crop = Crop

-- A divider on whole pixels, as Blizzard's UpdateDividers places them (PixelUtil): at a bar size between whole pixels
-- some came out 2 px and some 3 (report 20261017-111848: "...").
function XPBar.PlaceDivider(divider, parent, x, h)
	divider:ClearAllPoints()
	if PixelUtil and PixelUtil.SetPoint and PixelUtil.SetSize then
		PixelUtil.SetPoint(divider, "LEFT", parent, "LEFT", x, 0)
		PixelUtil.SetSize(divider, 3, h)
	else
		divider:SetPoint("LEFT", parent, "LEFT", x, 0)
		divider:SetSize(3, h)
	end
end

local function Atlas(texture, name)
	local info = AtlasInfo(name)
	if info then texture:SetAtlas(info.name) else texture:SetAtlas(name) end
end
XPBar.Atlas = Atlas

--------------------------------------------------------------------------------
-- The numbers
--------------------------------------------------------------------------------

-- The layer edges (0..1 of the bar) for an XP state: your XP, quests ready after it, quests open after those,
-- Blizzard's rested area from 0 to cur + rested. Layers that are off collapse onto the edge before them. Overflow
-- clamps at the bar's end. opts: { ready, open, rested } (the page's Layers).
function XPBar.Layers(cur, max, ready, open, rested, opts)
	opts = opts or {}
	local function Clamp(v) return math.max(0, math.min(1, v)) end
	max = (max and max > 0) and max or 1
	local c = Clamp(cur / max)
	local r = opts.ready ~= false and Clamp((cur + (ready or 0)) / max) or c
	local o = opts.open ~= false and Clamp((cur + (opts.ready ~= false and ready or 0) + (open or 0)) / max) or r
	local p = (opts.rested ~= false and (rested or 0) > 0) and Clamp((cur + rested) / max) or 0
	-- band: the rested part ahead of your XP (cur..cur + rested), drawn over the quest layers.
	return { cur = { 0, c }, ready = { c, r }, open = { r, o }, pred = { 0, p }, band = { c, math.max(c, p) }, pip = p }
end

-- Whether a quest is on the watch list (the objective tracker): C_QuestLog.GetQuestWatchType gives a type, else nil.
local function Tracked(questID)
	local watch = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(questID)
	return not issecret(watch) and type(watch) == "number"
end

-- The quest log's XP: ready to hand in, and still open (with counts), and the mean reward; then the tracked quests'
-- (the user, 2026-10-17: "..."): all of
-- them, and those not ready yet. log: a reader for the harness (defaults to the client).
function XPBar.ScanQuests()
	local ready, nReady, open, nOpen, total, counted = 0, 0, 0, 0, 0, 0
	local tracked, nTracked, trackedOpen, nTrackedOpen = 0, 0, 0, 0
	local num = C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries()
	if issecret(num) or type(num) ~= "number" then num = 0 end
	for index = 1, num do
		local info = C_QuestLog.GetInfo and C_QuestLog.GetInfo(index)
		local questID
		if type(info) == "table" then
			if not info.isHeader and not info.isHidden then questID = info.questID end
		elseif C_QuestLog.GetQuestIDForLogIndex then
			questID = C_QuestLog.GetQuestIDForLogIndex(index)
		end
		if type(questID) == "number" and not issecret(questID) and questID > 0 then
			local xp = GetQuestLogRewardXP and GetQuestLogRewardXP(questID)
			if type(xp) == "number" and not issecret(xp) and xp > 0 then
				local done = C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID)
				if not done and C_QuestLog.IsComplete then done = C_QuestLog.IsComplete(questID) end
				if issecret(done) then done = false end
				if done then ready, nReady = ready + xp, nReady + 1 else open, nOpen = open + xp, nOpen + 1 end
				total, counted = total + xp, counted + 1
				if Tracked(questID) then
					tracked, nTracked = tracked + xp, nTracked + 1
					if not done then trackedOpen, nTrackedOpen = trackedOpen + xp, nTrackedOpen + 1 end
				end
			end
		end
	end
	return ready, nReady, open, nOpen, counted > 0 and total / counted or nil, tracked, nTracked, trackedOpen, nTrackedOpen
end

local function ReadState()
	if sampling then return false end -- a sample on show keeps the bar (as a secret does)
	local cur, max, level = XPRate.ReadXP()
	if not cur then return false end -- secret: the bar keeps what it shows
	state.cur, state.max, state.level = cur, max > 0 and max or 1, level
	local rested = GetXPExhaustion and GetXPExhaustion()
	state.rested = (type(rested) == "number" and not issecret(rested) and rested > 0) and rested or 0
	-- Rested as the game's bar reads it (Shared/ExpBar.lua UpdateExhaustionColor: GetRestState 1 = rested fill, 2 =
	-- normal); a client without GetRestState: rested XP left.
	local restState = GetRestState and GetRestState()
	if type(restState) == "number" and not issecret(restState) then
		state.isRested = restState == 1
	else
		state.isRested = state.rested > 0
	end
	return true
end

local function RestedColour() return RESTED_LOOK[db and db.restedColour] and db.restedColour or "faded" end

-- Your XP's fill: Blizzard's rested blue while rested with the Blue rested colour, else Your colour.
function XPBar.YourFill()
	if state.isRested and RestedColour() == "blue" then return ATLAS.rested end
	return XPBar.FillAtlas(db and db.barColour)
end

-- The rested band's fill and look.
function XPBar.BandFill()
	local colour = RestedColour()
	if colour == "blue" then return ATLAS.rested, RESTED_LOOK.blue end
	if colour == "white" then return ATLAS.xp, RESTED_LOOK.white end
	return XPBar.FillAtlas(db and db.barColour), RESTED_LOOK.faded
end

local function ScanNow()
	if sampling then return end
	state.ready, state.nReady, state.open, state.nOpen, state.questMean, state.tracked, state.nTracked, state.trackedOpen, state.nTrackedOpen = XPBar.ScanQuests()
end

--------------------------------------------------------------------------------
-- Text tokens
--------------------------------------------------------------------------------

-- The segments of Blizzard's bar: STATUS_BAR_NUM_SEGMENTS (20 on Forever: Camelot/StatusTrackingBarConstants.lua; the
-- Mainline file's 1 is not loaded there), STATUS_BAR_NUM_SEGMENTS_GAMEPAD (10) with the gamepad UI on, as the
-- container's GetExpectedSegments reads them. Ours has room for DIVIDERS of them.
function XPBar.Segments()
	local gamepad = InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()
	if issecret(gamepad) then gamepad = false end
	local n = rawget(_G, gamepad and "STATUS_BAR_NUM_SEGMENTS_GAMEPAD" or "STATUS_BAR_NUM_SEGMENTS")
	if type(n) ~= "number" or issecret(n) or n < 1 then n = gamepad and DIVIDERS / 2 or DIVIDERS end
	return math.max(1, math.min(DIVIDERS, math.floor(n)))
end

local Big, Short, Span = XPRate.Big, XPRate.Short, XPRate.Span

local TOKENS = {
	none = function() return "" end,
	xp = function(s) return ("%s / %s (%d%%)"):format(Big(s.cur), Big(s.max), math.floor(s.cur / s.max * 100)) end,
	level = function(s) return "Level " .. tostring(s.level) end,
	togo = function(s) return Big(s.max - s.cur) .. " to go" end,
	rested = function(s) return s.rested > 0 and (Big(s.rested) .. " rested") or "" end,
	ready = function(s) return s.ready > 0 and ("+" .. Big(s.ready) .. " ready") or "" end,
	-- Nothing until there is a rate (the first 2 minutes, no gains): an empty spot, no placeholder.
	rate = function(s)
		local rate = sampleRate or XPRate.Rate()
		if not rate or rate <= 0 then return "" end
		return Short(rate) .. "/h  \194\183  " .. Span(XPRate.TimeToLevel(s.max - s.cur, rate))
	end,
}
XPBar.TOKEN_CHOICES = {
	{ value = "none", label = "None" }, { value = "xp", label = "XP" }, { value = "level", label = "Level" },
	{ value = "togo", label = "To go" }, { value = "rested", label = "Rested" }, { value = "ready", label = "Quests ready" },
	{ value = "rate", label = "Rate" },
}
-- The pet bar's text (XPPetBar.TextFor reads it).
XPBar.PET_TEXT_CHOICES = {
	{ value = "none", label = "None" }, { value = "xp", label = "XP" }, { value = "percent", label = "Percent" },
	{ value = "togo", label = "To go" },
}

function XPBar.TokenText(token, s)
	local fn = TOKENS[token] or TOKENS.none
	return fn(s or state)
end

local function UsesRate()
	return db and (db.textLeft == "rate" or db.textCentre == "rate" or db.textRight == "rate")
end

--------------------------------------------------------------------------------
-- The frame
--------------------------------------------------------------------------------

local function NewFill(layer, sublevel, alpha)
	local texture = bar:CreateTexture(nil, layer, nil, sublevel)
	texture:SetAlpha(alpha or 1)
	texture:Hide()
	return texture
end

local function Build()
	bar = CreateFrame("Frame", "SpookieUIXPBar", UIParent)
	bar:SetFrameStrata("MEDIUM")
	bar:EnableMouse(true)
	bar:Hide()
	-- Look None's Blizzard frame (XPBar.ApplyLook): the background under the fills on the inner bar (BOTTOMLEFT 1, 2,
	-- w - 3 x h - 3, as Blizzard's StatusBar), the frame over them on the whole bar (the container's size).
	bar.plainBack = bar:CreateTexture(nil, "BACKGROUND")
	bar.plainBack:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 1, 2)
	bar.plainBack:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -2, -1)
	bar.plainBack:Hide()
	bar.plainFrame = bar:CreateTexture(nil, "OVERLAY")
	bar.plainFrame:SetAllPoints()
	bar.plainFrame:Hide()
	bar.pred = NewFill("BORDER", 0)
	bar.open = NewFill("ARTWORK", 0, OPEN_ALPHA)
	bar.ready = NewFill("ARTWORK", 1, READY_ALPHA)
	bar.band = NewFill("ARTWORK", 2)
	bar.cur = NewFill("ARTWORK", 3)
	-- The dividers and pip above the fills; the text above those.
	bar.art = CreateFrame("Frame", nil, bar)
	bar.art:SetAllPoints()
	bar.dividers = {}
	for i = 1, DIVIDERS - 1 do
		local divider = bar.art:CreateTexture(nil, "OVERLAY")
		divider:SetSize(3, 10)
		bar.dividers[i] = divider
	end
	bar.pip = bar.art:CreateTexture(nil, "OVERLAY", nil, 2)
	bar.pip:SetSize(PIP_W, PIP_H)
	bar.pip:Hide()
	-- the same pip at the dark yellow's end (report 20261017-111159: "..."), in the quest layer's gold
	bar.questPip = bar.art:CreateTexture(nil, "OVERLAY", nil, 1)
	bar.questPip:SetSize(PIP_W, PIP_H)
	bar.questPip:SetVertexColor(1, 0.82, 0.35)
	bar.questPip:Hide()
	bar.textFrame = CreateFrame("Frame", nil, bar)
	bar.textFrame:SetAllPoints()
	bar.Text = {}
	for _, spot in ipairs({ "left", "centre", "right" }) do
		local fs = bar.textFrame:CreateFontString(nil, "OVERLAY")
		Style.SetFont(fs, Style.GAME_FONT, 12, "OUTLINE") -- a font before any SetText (rulebook 5.3)
		fs:SetWordWrap(false)
		bar.Text[spot] = fs
	end
	bar.Text.left:SetPoint("LEFT", 6, 1)
	bar.Text.left:SetJustifyH("LEFT")
	bar.Text.centre:SetPoint("CENTER", 0, 1)
	bar.Text.right:SetPoint("RIGHT", -6, 1)
	bar.Text.right:SetJustifyH("RIGHT")
	bar:SetScript("OnSizeChanged", Guard(function()
		XPBar.Paint(false)
		-- Edit Mode resized the container: the pet row's height and the frame follow (the bronze offset with it)
		if ns.XPFrame then ns.XPFrame.Layout() end
		if ns.XPFrame and ns.XPFrame.Bronze and ns.XPFrame.Bronze() then XPBar.QueueReanchor() end
	end))
	bar:SetScript("OnEnter", Guard(function(self) XPBar.Hover(self, true) end))
	bar:SetScript("OnLeave", Guard(function(self) XPBar.Hover(self, false) end))
end

-- The left text moves right of your portrait ring (XPFrame.Layout says how far).
local textInset = 0
function XPBar.SetTextInset(inset)
	if not bar or inset == textInset then return end
	textInset = inset
	bar.Text.left:ClearAllPoints()
	bar.Text.left:SetPoint("LEFT", 6 + inset, 1)
end

local function Art()
	for _, divider in ipairs(bar.dividers) do Atlas(divider, ATLAS.divider) end
	Atlas(bar.pip, XPBar.LookAtlas(ATLAS.pip))
	Atlas(bar.questPip, XPBar.LookAtlas(ATLAS.pip))
	Atlas(bar.plainBack, PLAIN.background)
	Atlas(bar.plainFrame, PLAIN.frame)
end

-- Look None's Blizzard frame on or off, and the pips in the look's art (once per change). Each paint asks: a look
-- switched on the page is in place with the bar's next paint (Refresh paints it).
local artPlain
function XPBar.ApplyLook()
	if not bar then return end
	local plain = LookNone() and true or false
	bar.plainBack:SetShown(plain)
	bar.plainFrame:SetShown(plain)
	if plain ~= artPlain then
		artPlain = plain
		Art()
	end
end

-- One layer from edge a to b (0..1) on the inner bar (Blizzard's: BOTTOMLEFT 1, 2, size w - 3 x h - 3). Its own ends
-- are cut straight (0.88.3, the user: "..."). None: at the inner bar's ends
-- too, as Blizzard's status bar fill (its frame over them shapes the ends), in Blizzard's own atlas (XPBar.LookAtlas).
local function Place(texture, atlas, a, b)
	local w, h = bar:GetWidth() - 3, bar:GetHeight() - 3
	if (b - a) * w < 0.5 or w <= 0 then texture:Hide() return end
	-- In the bronze frame a layer that reaches a slot's end goes on under the frame (BRONZE_PAD), whose round end shapes
	-- it.
	local bronze = ns.XPFrame and ns.XPFrame.Bronze and ns.XPFrame.Bronze()
	local pad = bronze and ns.XPFrame.BRONZE_PAD or 0
	local x0 = a <= 0 and -pad or a * w
	local x1 = b >= 1 and w + pad or b * w
	texture:ClearAllPoints()
	texture:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 1 + x0, 2)
	texture:SetSize(x1 - x0, h)
	Crop(texture, XPBar.LookAtlas(atlas), a, b)
	texture:Show()
end

-- A pip's centre for a share p of the bar: on its own width (the bronze); in None where Blizzard's
-- ExhaustionTick sits, on the right end of a fill of the inner bar (ExpBar.xml: CENTER on the bar's LEFT at
-- p * (w - 3); the bar is BOTTOMLEFT 1, 2 on the container), 0.5 over our centre.
local function PipAt(p)
	if LookNone() then return 1 + p * (bar:GetWidth() - 3), 0.5 end
	return p * bar:GetWidth(), 0
end

local function Draw(edges)
	if not bar then return end
	-- Blizzard's rested area (0..cur + rested) is left out: the band alone shows rested, in one colour (0.88.3)
	bar.pred:Hide()
	Place(bar.open, ATLAS.quests, edges.open[1], edges.open[2])
	Place(bar.ready, ATLAS.quests, edges.ready[1], edges.ready[2])
	local band = edges.band or { 0, 0 }
	local bandAtlas, look = XPBar.BandFill()
	bar.band:SetAlpha(look.alpha)
	Place(bar.band, bandAtlas, band[1], band[2])
	pcall(bar.band.SetDesaturated, bar.band, look.desaturate and true or false)
	Place(bar.cur, XPBar.YourFill(), edges.cur[1], edges.cur[2])
	local p = edges.pip or 0
	if p > 0.01 and p < 0.99 then
		bar.pip:ClearAllPoints()
		bar.pip:SetPoint("CENTER", bar, "LEFT", PipAt(p))
		bar.pip:Show()
	else
		bar.pip:Hide()
	end
	-- the tracked quests' end: only past your XP and short of the bar's end
	local q = edges.open and edges.open[2] or 0
	if db and db.layerOpen and q > (edges.cur[2] or 0) + 0.005 and q < 0.995 then
		bar.questPip:ClearAllPoints()
		bar.questPip:SetPoint("CENTER", bar, "LEFT", PipAt(q))
		bar.questPip:Show()
	else
		bar.questPip:Hide()
	end
	shown = edges
end
XPBar.Draw = Draw

local function Mix(from, to, k)
	local function Pair(a, b) return { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k } end
	return { cur = Pair(from.cur, to.cur), ready = Pair(from.ready, to.ready), open = Pair(from.open, to.open),
		pred = Pair(from.pred, to.pred), band = Pair(from.band or { 0, 0 }, to.band or { 0, 0 }),
		pip = (from.pip or 0) + ((to.pip or 0) - (from.pip or 0)) * k }
end

-- The dark yellow is the tracked quests' XP (0.92.5): past the bright Ready layer when that one is on, the tracked
-- quests not ready yet; with it off (the default) all of them.
local function Target()
	local tracked = db.layerReady and state.trackedOpen or state.tracked
	return XPBar.Layers(state.cur, state.max, state.ready, tracked or 0, state.rested,
		{ ready = db.layerReady, open = db.layerOpen, rested = db.layerRested })
end

local lastLevel
local levelGesture = false -- a level up is running out and filling again: later paints wait for it
-- The bar's layers for the current state: tweened from where they are, or set at once.
function XPBar.Paint(animate)
	if not (bar and db) then return end
	paintedLook = ns.XPFrame and ns.XPFrame.Look and ns.XPFrame.Look()
	XPBar.ApplyLook()
	local width = bar:GetWidth() - 3
	-- Blizzard's dividers, placed as its UpdateDividers does: each 3 x 10 frame's LEFT at width / n * i (not centred).
	local n = XPBar.Segments()
	local segment = bar:GetWidth() / n
	for i, divider in ipairs(bar.dividers) do
		XPBar.PlaceDivider(divider, bar, segment * i, 10)
		divider:SetShown(i < n)
	end
	local target = Target()
	local leveled = lastLevel and state.level > lastLevel
	lastLevel = state.level
	if not animate or not shown or width <= 0 or Motion.reduced then
		Motion.Stop(bar, "fill")
		levelGesture = false
		Draw(target)
		return
	end
	if levelGesture then return end -- its second half reads the newest state as it runs
	local from = shown
	if leveled then
		levelGesture = true
		-- One gesture: the old level runs out to the end, then the new one fills from 0.
		local full = { cur = { 0, 1 }, ready = { 1, 1 }, open = { 1, 1 }, pred = { 0, 0 }, band = { 1, 1 }, pip = 0 }
		local empty = { cur = { 0, 0 }, ready = { 0, 0 }, open = { 0, 0 }, pred = { 0, 0 }, band = { 0, 0 }, pip = 0 }
		Motion.Run(bar, "fill", RUN_OUT_TIME, 0, function(k) Draw(Mix(from, full, k)) end, function()
			Motion.Run(bar, "fill", FILL_TIME, 0, function(k) Draw(Mix(empty, Target(), k)) end, function() levelGesture = false end, Motion.EaseOut)
		end, Motion.EaseOut)
		return
	end
	Motion.Run(bar, "fill", FILL_TIME, 0, function(k) Draw(Mix(from, target, k)) end, nil, Motion.EaseOut)
end

local function StyleText()
	local flags = Style.Flags(db.fontOutline or "thin") or "OUTLINE"
	for _, fs in pairs(bar.Text) do Style.SetFont(fs, db.font or Style.GAME_FONT, db.fontSize or 12, flags) end
end

-- Test mode's sample (sampleRate) shows its text at rest too: the rate stays on the bar, folded or not.
local function TextVisible() return db and (db.textShown ~= "hover" or hovering or sampleRate ~= nil) end
XPBar.TextVisible = TextVisible

local function StopTicker()
	if rateTicker then rateTicker:Cancel() rateTicker = nil end
end

-- The 60 s ticker runs only while a Rate text is actually on screen (On hover: from the pointer's arrival).
local function SyncTicker()
	if bar and bar:IsShown() and UsesRate() and TextVisible() then
		if not rateTicker then rateTicker = C_Timer.NewTicker(60, Guard(function() XPBar.UpdateText() end)) end
	else
		StopTicker()
	end
end

-- The three spots, in place.
function XPBar.UpdateText()
	if not (bar and db) then return end
	local visible = TextVisible()
	local tokens = { left = db.textLeft, centre = db.textCentre, right = db.textRight }
	-- Test mode's sample: its rate on the bar even when no spot has Rate - in the first empty spot from the right, else
	-- the right one (drawn only; the settings stay)
	if sampleRate and tokens.left ~= "rate" and tokens.centre ~= "rate" and tokens.right ~= "rate" then
		local spot = "right"
		for _, s in ipairs({ "right", "left", "centre" }) do
			if (tokens[s] or "none") == "none" then spot = s break end
		end
		tokens[spot] = "rate"
	end
	for spot, token in pairs(tokens) do
		local fs = bar.Text[spot]
		fs:SetText(visible and XPBar.TokenText(token) or "")
		fs:SetShown(visible)
	end
	SyncTicker()
	if ns.XPInfo then ns.XPInfo.Update() end -- the panel's numbers, while it shows
end

-- The pointer on either bar of the frame (yours or the pet's): the texts of both (On hover: faded in over 120 ms,
-- at once in combat or with Reduce motion) and the info panels - yours and the pet's side by side, from either bar
-- (XPInfo.lua; it replaced the GameTooltip on 2026-10-09: one place for the numbers).
local hoverOwner
local function TextFrames(pet)
	local out = {}
	if bar then out[#out + 1] = bar.textFrame end
	if pet then out[#out + 1] = pet.textFrame end
	return out
end

function XPBar.Hover(owner, on)
	local pet = ns.XPPetBar and ns.XPPetBar.Frame()
	if on then
		hovering, hoverOwner = true, owner
		XPBar.UpdateText()
		if ns.XPPetBar then ns.XPPetBar.UpdateText() end
		if db and db.textShown == "hover" then
			local instant = ns.XPFrame and ns.XPFrame.Instant() or Motion.reduced
			for _, frame in ipairs(TextFrames(pet)) do
				Motion.Stop(frame, "hover")
				if instant then
					frame:SetAlpha(1)
				else
					Motion.Run(frame, "hover", 0.12, 0, function(p) frame:SetAlpha(p) end, nil, Motion.EaseOut)
				end
			end
		end
		-- Either bar: both panels (yours and the pet's, side by side).
		if ns.XPOverview and ns.XPOverview.On() then ns.XPOverview.SetWanted(true, owner)
		elseif ns.XPInfo then ns.XPInfo.SetWanted(true) end
		if ns.XPFrame and ns.XPFrame.SetFoldWanted then ns.XPFrame.SetFoldWanted(true) end -- Fold away: out
	elseif hoverOwner == owner then
		hovering, hoverOwner = false, nil
		for _, frame in ipairs(TextFrames(pet)) do
			Motion.Stop(frame, "hover")
			frame:SetAlpha(1)
		end
		XPBar.UpdateText()
		if ns.XPPetBar then ns.XPPetBar.UpdateText() end
		if ns.XPOverview then ns.XPOverview.SetWanted(false) end
		if ns.XPInfo then ns.XPInfo.SetWanted(false) end
		if ns.XPFrame and ns.XPFrame.SetFoldWanted then ns.XPFrame.SetFoldWanted(false) end -- Fold away: in again
	end
end
function XPBar.Hovering() return hovering end

--------------------------------------------------------------------------------
-- Blizzard's container: find it, sit on it, fade it
--------------------------------------------------------------------------------

local function ExperienceIndex()
	local info = rawget(_G, "StatusTrackingBarInfo")
	local enum = type(info) == "table" and info.BarsEnum
	local value = type(enum) == "table" and enum.Experience
	return type(value) == "number" and value or 4
end

local function Containers()
	return { rawget(_G, "MainStatusTrackingBarContainer"), rawget(_G, "SecondaryStatusTrackingBarContainer") }
end

-- The container that shows Blizzard's XP bar now, or nil (max level, XP off).
function XPBar.Container()
	local want = ExperienceIndex()
	for _, frame in ipairs(Containers()) do
		if type(frame) == "table" and frame.shownBarIndex == want then return frame end
	end
	return nil
end

local function ShowsABar(frame)
	local index = frame.shownBarIndex
	local none = -1
	local info = rawget(_G, "StatusTrackingBarInfo")
	if type(info) == "table" and type(info.BarsEnum) == "table" and type(info.BarsEnum.None) == "number" then none = info.BarsEnum.None end
	return type(index) == "number" and index ~= none
end
XPBar.ShowsABar = ShowsABar

-- Blizzard's container back to full (only while it shows a bar: an empty one left shown stays invisible).
local function Unfade()
	if faded and ShowsABar(faded) and faded:GetAlpha() < 1 - 0.0005 then faded:SetAlpha(1) end
	faded = nil
end

local function On() return db and db.enabled and true or false end

-- Re-anchors ours on the XP container and fades that one. Called from Blizzard's own updates (hooks), Edit Mode's
-- exit, our events. Nothing is written on Blizzard's frames but their alpha.
function XPBar.Reanchor()
	if not bar then return end
	local target = On() and not editMode and XPBar.Container() or nil
	if faded and faded ~= target then Unfade() end
	container = target
	if not target then
		bar:Hide()
		-- the bronze's mouse shield goes with the bar (max level, XP off, Edit Mode, the module off): over an empty or
		-- reputation container it would take Blizzard's pointer
		if bar.shield then bar.shield:Hide() end
		SyncTicker()
		if ns.XPFrame then ns.XPFrame.Layout() end
		return
	end
	bar:ClearAllPoints()
	-- the bronze frame hangs from the screen edge: the bar moves off the container to its slot (XPFrame.BarOffset)
	local dy = ns.XPFrame and ns.XPFrame.BarOffset and ns.XPFrame.BarOffset(target) or 0
	local sized = ns.XPFrame and ns.XPFrame.BronzeSize() < 1
	if sized or (ns.XPFrame and ns.XPFrame.Bronze and ns.XPFrame.Bronze()) then
		-- Size (the bronze frame's, None's): the bar that share of the container, centred on it, its near edge moved by dy
		local size, w, h = ns.XPFrame.BronzeSize(), target:GetWidth(), target:GetHeight()
		local under = ns.XPFrame.Side(target) == "under"
		if under then bar:SetPoint("TOP", target, "TOP", 0, dy) else bar:SetPoint("BOTTOM", target, "BOTTOM", 0, dy) end
		bar:SetSize(math.max(1, w * size), math.max(1, h * size))
	else
		-- None at Size 100: exactly on Blizzard's container
		bar:SetPoint("TOPLEFT", target, "TOPLEFT", 0, dy)
		bar:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, dy)
		bar:SetSize(target:GetWidth(), target:GetHeight()) -- the anchors rule; no size left from the bronze Size
	end
	-- Blizzard's faded bar under where ours was still takes the mouse (its rested pip's tooltip): a mouse-only frame of
	-- ours over it while ours is moved off it (review 0.92.6). No scripts; nothing on Blizzard's frame.
	if dy ~= 0 or sized then
		if not bar.shield then
			bar.shield = CreateFrame("Frame", nil, UIParent)
			bar.shield:EnableMouse(true)
			bar.shield:SetFrameStrata("MEDIUM")
		end
		bar.shield:ClearAllPoints()
		bar.shield:SetAllPoints(target)
		bar.shield:SetFrameLevel((target:GetFrameLevel() or 1) + 5)
		bar.shield:Show()
	elseif bar.shield then
		bar.shield:Hide()
	end
	bar:SetFrameLevel((target:GetFrameLevel() or 1) + 10)
	if math.abs((target:GetAlpha() or 1) - FADED) > 0.0005 then target:SetAlpha(FADED) end
	faded = target
	local wasShown = bar:IsShown()
	bar:SetShown(target:IsShown())
	if bar:IsShown() and not wasShown then
		ReadState()
		XPBar.Paint(false)
		XPBar.UpdateText()
	elseif bar:IsShown() and ns.XPFrame and ns.XPFrame.Look and ns.XPFrame.Look() ~= paintedLook then
		XPBar.Paint(false) -- Edit Mode moved the container to or off the screen edge: the bronze or None now
	end
	SyncTicker()
	if ns.XPFrame then ns.XPFrame.Layout() end
end

local hooked = false
local SafeReanchor = Guard(function() XPBar.Reanchor() end)
-- One reanchor next frame however often asked (the bronze frame's offset, XPFrame.lua).
local reanchorQueued = false
function XPBar.QueueReanchor()
	if reanchorQueued then return end
	reanchorQueued = true
	C_Timer.After(0, function() reanchorQueued = false SafeReanchor() end)
end
-- The frame that follows the manager's events (made by HookBlizzard, at the start): registered only while the bars are
-- on (Register below), so an XP bar turned off listens to nothing.
local follow
local following = false
local FOLLOW_EVENTS = { "UPDATE_FACTION", "MAJOR_FACTION_RENOWN_LEVEL_CHANGED", "ENABLE_XP_GAIN", "DISABLE_XP_GAIN",
	"CVAR_UPDATE", "UPDATE_EXPANSION_LEVEL", "PLAYER_ENTERING_WORLD", "HONOR_XP_UPDATE", "ZONE_CHANGED",
	"ZONE_CHANGED_NEW_AREA", "PLAYER_MAX_LEVEL_UPDATE", "PLAYER_LEVEL_UP" }
local function Follow(on)
	following = on and true or false
	if not follow then return end
	for _, event in ipairs(FOLLOW_EVENTS) do
		if following then pcall(follow.RegisterEvent, follow, event) else pcall(follow.UnregisterEvent, follow, event) end
	end
end
local function HookBlizzard()
	if hooked then return end
	local manager = rawget(_G, "StatusTrackingBarManager")
	if type(manager) ~= "table" then return end
	hooked = true
	-- The manager's own events, one frame later (after its UpdateBarsShown), instead of a hooksecurefunc on the manager:
	-- on build 70291 that hook made its OnEvent's self:UpdateBarsShown() a nil call, StatusTrackingManager.lua:27, on
	-- every CVar change (report 2026-10-10, 242 at one login; the nameplate driver's hook did the same).
	-- Events: Mainline/StatusTrackingManagerOverrides.lua RegisterEvents.
	follow = CreateFrame("Frame")
	Follow(following)
	local queued = false
	follow:SetScript("OnEvent", function()
		if queued then return end
		queued = true
		C_Timer.After(0, function() queued = false SafeReanchor() end)
	end)
	-- The containers' fades end by setting their alpha (setToFinalAlpha): say ours again after each. These groups have
	-- XML OnFinished handlers, so HookScript only appends; no hook goes on a container's own OnShow / OnHide (it has
	-- none: HookScript would make ours its handler, running inside Blizzard's UpdateShownState / ManageFramePositions).
	for _, frame in ipairs(Containers()) do
		if type(frame) == "table" then
			for _, key in ipairs({ "FadeInAnimation", "FadeOutAnimation", "MaxLevelFadeOutAnimation" }) do
				local group = frame[key]
				if type(group) == "table" and group.HookScript then
					group:HookScript("OnFinished", SafeReanchor)
				end
			end
		end
	end
	local registry = rawget(_G, "EventRegistry")
	if type(registry) == "table" and registry.RegisterCallback then
		registry:RegisterCallback("EditMode.Enter", function()
			editMode = true
			SafeReanchor()
		end, XPBar)
		registry:RegisterCallback("EditMode.Exit", function()
			editMode = false
			SafeReanchor()
		end, XPBar)
	end
end
-- The harness hooks its stand-in manager and containers again.
function XPBar.RehookForTest()
	if follow then follow:UnregisterAllEvents() end -- the old follower stays quiet: the new one takes over
	hooked = false
	HookBlizzard()
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local EVENTS = { "PLAYER_XP_UPDATE", "UPDATE_EXHAUSTION", "PLAYER_UPDATE_RESTING", "PLAYER_LEVEL_UP", "QUEST_LOG_UPDATE", "QUEST_WATCH_LIST_CHANGED",
	"PLAYER_ENTERING_WORLD", "ENABLE_XP_GAIN", "DISABLE_XP_GAIN" }

-- QUEST_LOG_UPDATE comes in bursts: one scan per frame.
local QueueScan = ns.Debounce(0, Guard(function()
	ScanNow()
	if bar and bar:IsShown() then
		XPBar.Paint(true)
		XPBar.UpdateText()
	end
end))

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "QUEST_LOG_UPDATE" or event == "QUEST_WATCH_LIST_CHANGED" then -- the tracked quests are the dark yellow
		QueueScan()
		return
	end
	if event == "PLAYER_ENTERING_WORLD" or event == "ENABLE_XP_GAIN" or event == "DISABLE_XP_GAIN" then
		ScanNow()
		C_Timer.After(0, SafeReanchor)
	end
	if ReadState() and bar and bar:IsShown() then
		XPBar.Paint(event ~= "PLAYER_ENTERING_WORLD")
		XPBar.UpdateText()
	end
end))

XPRate.OnChange(function()
	if bar and bar:IsShown() and UsesRate() then XPBar.UpdateText() end
end)

local registered = false
local function Register(on)
	if on == registered then return end
	registered = on
	for _, event in ipairs(EVENTS) do
		if on then events:RegisterEvent(event) else events:UnregisterEvent(event) end
	end
	Follow(on)
end

--------------------------------------------------------------------------------
-- The info panel's lines (XPInfo.lua draws them under the frame on hover)
--------------------------------------------------------------------------------

-- Blizzard's in-game colours by their globals (docs/DESIGN.md), these when a client has none.
local GOLD = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1 }
local GREY = { 0.5, 0.5, 0.5 }
local LIGHTBLUE = { 0.53, 0.67, 1 }
local GREEN = { 0.1, 1, 0.1 }
local LIGHTRED = { 1, 0.45, 0.40 } -- docs/DESIGN.md: the only re-typed in-game colour
local function Global(name, fallback)
	local c = rawget(_G, name)
	if type(c) == "table" and type(c.r) == "number" then return { c.r, c.g, c.b } end
	return fallback
end
function XPBar.Colours()
	return { label = Global("NORMAL_FONT_COLOR", GOLD), value = Global("HIGHLIGHT_FONT_COLOR", WHITE), dim = Global("DISABLED_FONT_COLOR", GREY),
		rested = Global("LIGHTBLUE_FONT_COLOR", LIGHTBLUE), good = Global("GREEN_FONT_COLOR", GREEN), bad = LIGHTRED }
end

-- One line on a sink with GameTooltip's AddLine / AddDoubleLine (the panel's collector, or the harness' stand-in).
-- AddLine(" ") is a section break.
local function Double(tip, left, right, lc, rc)
	lc, rc = lc or WHITE, rc or WHITE
	if right then
		tip:AddDoubleLine(left, right, lc[1], lc[2], lc[3], rc[1], rc[2], rc[3])
	else
		tip:AddLine(left, lc[1], lc[2], lc[3])
	end
end
XPBar.Double = Double

local function Pct(part, whole) return ("%.1f%%"):format(whole > 0 and part / whole * 100 or 0) end
XPBar.Pct = Pct

-- Your lines, only those with data (the DrHeals WeakAura's set, docs/research/drheals-xp-bar.png, plus ours):
-- level and percent (with the ready quests' share), XP and what is left; rested, quests ready and open with their
-- share of the level; XP per hour (and its trend) and the time to level (both always, muted until the rate is known);
-- kills and quests to level; time this level, played and this session; the alts' pace.
function XPBar.InfoLines(tip)
	local c = XPBar.Colours()
	local s = state
	local left = math.max(0, s.max - s.cur)
	local percent = Pct(s.cur, s.max)
	if s.ready > 0 then
		local after = s.cur + s.ready
		percent = percent .. "  \194\183  " .. (after >= s.max and ("Level " .. (s.level + 1)) or Pct(after, s.max)) .. " on turn-in"
	end
	Double(tip, "Level " .. tostring(s.level), percent, c.label, c.value)
	Double(tip, Big(s.cur) .. " / " .. Big(s.max), Big(left) .. " left", c.value, c.value)
	-- What is waiting: rested, quests.
	if s.rested > 0 or s.ready > 0 or (s.tracked or 0) > 0 then tip:AddLine(" ") end
	if s.rested > 0 then Double(tip, "Rested", ("%s (%s)"):format(Big(s.rested), Pct(s.rested, s.max)), c.label, c.rested) end
	if s.ready > 0 then Double(tip, ("Quests ready (%d)"):format(s.nReady), ("%s (%s)"):format(Big(s.ready), Pct(s.ready, s.max)), c.label, c.good) end
	-- the dark yellow as the bar draws it: with Ready on, only the tracked quests still in progress (no quest twice)
	local readyOn = db and db.layerReady
	local trackedXP, trackedN = readyOn and s.trackedOpen or s.tracked, readyOn and s.nTrackedOpen or s.nTracked
	if (trackedXP or 0) > 0 then Double(tip, (readyOn and "Tracked, in progress (%d)" or "Tracked quests (%d)"):format(trackedN or 0), ("%s (%s)"):format(Big(trackedXP), Pct(trackedXP, s.max)), c.label, c.dim) end
	-- Pace: XP per hour and Time to level always (the user, 2026-10-11: "..."); muted "after N
	-- minutes" until the rate is known, "no XP lately" while it is 0.
	tip:AddLine(" ")
	local rate = sampleRate or XPRate.Rate()
	if rate and rate > 0 then
		local before = db and db.rateOver ~= "session" and XPRate.Before()
		local trend = before and ("  (%s from %s)"):format(rate >= before and "up" or "down", Short(before)) or ""
		Double(tip, "XP per hour", Short(rate) .. trend, c.label, c.value)
		Double(tip, "Time to level", Span(XPRate.TimeToLevel(left, rate)), c.label, c.value)
	elseif rate then
		Double(tip, "XP per hour", "0", c.label, c.value)
		Double(tip, "Time to level", "no XP lately", c.label, c.dim)
	else
		local after = XPRate.After(XPRate.WarmupLeft())
		Double(tip, "XP per hour", after, c.label, c.dim)
		Double(tip, "Time to level", after, c.label, c.dim)
	end
	local kill, quest = XPRate.KillXP(), s.questMean
	if left > 0 and kill and kill > 0 then
		Double(tip, "Kills to level", ("%s  \194\183  %s XP each"):format(Big(math.ceil(left / kill)), Big(kill)), c.label, c.value)
	end
	if left > 0 and quest and quest > 0 then
		Double(tip, "Quests to level", ("%s  \194\183  %s XP each"):format(Big(math.ceil(left / quest)), Big(quest)), c.label, c.value)
	end
	-- Time.
	tip:AddLine(" ")
	if db and db.playedTime ~= false then
		local total, thisLevel = XPRate.Played()
		if total then
			Double(tip, "Time this level", Span(thisLevel), c.label, c.value)
			Double(tip, "Played", Span(total), c.label, c.value)
		else
			Double(tip, "Time this level", "asking the game...", c.label, c.dim)
		end
	end
	local seconds, sessionXP, away = XPRate.Session()
	Double(tip, "This session", Span(seconds) .. "  \194\183  +" .. Short(sessionXP) .. " XP" .. (away and "  \194\183  Away" or ""), c.label, c.value)
	if db and db.altsPace ~= false and XPRate.HasAlts() then
		local lastLevel, took, altTook = XPRate.LastLevel()
		local reached, mine = XPRate.AltsReached(s.level)
		if (lastLevel and took) or reached then tip:AddLine(" ") end
		if lastLevel and took then
			local right = altTook and ("alts " .. Span(altTook)) or nil
			Double(tip, ("Level %d took %s"):format(lastLevel, Span(took)), right, c.value, (altTook and took <= altTook) and c.good or c.bad)
		end
		if reached then
			local right
			if mine then
				local diff = reached - mine
				right = Span(math.abs(diff)) .. (diff >= 0 and " ahead" or " behind")
				Double(tip, ("Your alts reached %d at %s played"):format(s.level, Span(reached)), right, c.dim, diff >= 0 and c.good or c.bad)
			else
				Double(tip, ("Your alts reached %d at %s played"):format(s.level, Span(reached)), nil, c.dim)
			end
		end
	end
end

-- One panel's lines (XPInfo.lua): whose "player" - yours while your bar shows; "pet" - the pet's while its bar shows.
-- One panel each (the user, 2026-10-11: one for my pet and one for me), shown side by side.
function XPBar.PanelLines(tip, whose)
	if whose == "pet" then
		if ns.XPPetBar and ns.XPPetBar.Shown() then ns.XPPetBar.InfoLines(tip) end
	elseif bar and bar:IsShown() then
		ReadState()
		XPBar.InfoLines(tip)
	end
end

--------------------------------------------------------------------------------
-- Module
--------------------------------------------------------------------------------

-- The first Refresh at the login puts everything in place; any later one animates (a page change, or the bars turned on
-- for the first time this session - lazy start: then the login is long over and the portraits fade in, docs/DESIGN.md).
-- The login is over once Core took the feature snapshot that follows the modules' start (Features.lua F.SnapshotTaken).
local refreshed = false
local function Animate()
	return refreshed or (ns.Features and ns.Features.SnapshotTaken and ns.Features.SnapshotTaken()) and true or false
end

-- Settings that left with the 2026-10-09 frame: the floating pet bar's place and border (the pet row now sits in the
-- frame's centred tab, toward the screen's middle) and End caps (the compact plate has none). Removed from saved
-- settings and from profiles as they come in (a profile switch runs Refresh too). petBar left later that day: the pet
-- bar is standard for a hunter with a pet out (XPPetBar.lua), so a saved "off" goes silently.
local RETIRED = { "petPosition", "petWidth", "petOffset", "petBorder", "endCaps", "petBar", "restedBlue" }
-- The portraits' size (% of the standard ring, XPFrame.RingSize) and offsets (UI units from the ring's own place at
-- its bar's left end): a value outside the page's slider comes back inside it.
local RANGES = {
	portraitSize = { 50, 200, 100 }, portraitX = { -60, 60, 0 }, portraitY = { -40, 40, 0 },
	petPortraitSize = { 50, 200, 100 }, petPortraitX = { -60, 60, 0 }, petPortraitY = { -40, 40, 0 },
}
local VALID = {
	portraits = { none = true, withPet = true, both = true },
	barColour = { purple = true, blue = true, green = true, orange = true, red = true, tan = true },
	petColour = { purple = true, blue = true, green = true, yellow = true, orange = true, red = true, tan = true },
	petText = { none = true, xp = true, percent = true, togo = true },
	restedColour = { faded = true, blue = true, white = true },
	look = { bronze = true, none = true }, -- None since 0.97.2; Wood left in 0.99.92 (a stray one falls back to Bronze)
}
local FALLBACK = { portraits = "none", barColour = "purple", petColour = "green", petText = "none", restedColour = "faded", look = "bronze" }

-- Old keys out, values the page cannot show back to their defaults (an older or hand-edited saved file).
function XPBar.Migrate(settings)
	for _, key in ipairs(RETIRED) do settings[key] = nil end
	-- 0.87.31 (the user, 2026-10-11): None / With pet / Both. You alone reads as Both, Pet alone as With pet.
	if settings.portraits == "player" then settings.portraits = "both" elseif settings.portraits == "pet" then settings.portraits = "withPet" end
	for key, valid in pairs(VALID) do
		if not valid[settings[key]] then settings[key] = FALLBACK[key] end
	end
	for key, range in pairs(RANGES) do
		local value = tonumber(settings[key])
		settings[key] = value and math.max(range[1], math.min(range[2], math.floor(value + 0.5))) or range[3]
	end
	-- 2026-10-09: clean bars at rest, the numbers in the hover panel. Settings still on the old text defaults (Always;
	-- XP left, nothing in the centre, Rate right; pet Percent) move to the new ones once; text the player chose stays.
	if not settings.quietBars then
		settings.quietBars = true
		if settings.textShown == "always" and settings.textLeft == "xp" and (settings.textCentre or "none") == "none" and settings.textRight == "rate" then
			settings.textShown, settings.textLeft, settings.textCentre, settings.textRight = "hover", "none", "none", "none"
			if settings.petText == "percent" then settings.petText = "none" end
		end
	end
end

local function IsHunter()
	local _, class = UnitClass("player")
	return class == "HUNTER"
end

-- Portraits: None; With pet (yours and your pet's, only while a pet is out); Both (yours always, your pet's while it
-- is out). Without a pet class only None / Both (the page is built after the login, so the list is cut here, in place).
local PORTRAIT_CHOICES = {
	{ value = "none", label = "None" }, { value = "withPet", label = "With pet" }, { value = "both", label = "Both" },
}
local function FitPortraitChoices()
	if IsHunter() then return end
	for i = #PORTRAIT_CHOICES, 1, -1 do
		local value = PORTRAIT_CHOICES[i].value
		if value == "withPet" then table.remove(PORTRAIT_CHOICES, i) end
	end
end

local function Refresh(settings)
	db = settings
	XPBar.Migrate(settings)
	FitPortraitChoices()
	XPRate.Refresh(settings)
	if not bar then Build() Art() end
	HookBlizzard()
	Register(On())
	if On() then
		ReadState()
		ScanNow()
		StyleText()
	end
	XPBar.Reanchor()
	if bar:IsShown() then
		XPBar.Paint(false)
		XPBar.UpdateText()
	end
	-- The frame before the pet bar: the pet's summon / dismiss runs through it.
	if ns.XPFrame then ns.XPFrame.Refresh(settings, Animate()) end
	if ns.XPPetBar then ns.XPPetBar.Refresh(settings) end
	refreshed = true
end

ns.RegisterModule(MODULE_ID, {
	group = "Quality of life",
	title = "Experience bars",
	defaults = {
		enabled = true,
		foldAway = false, foldOpacity = 30, foldDistance = 6, -- 0.92.9: Fold away (XPFrame.lua)
		bronzeSize = 80, -- 0.92.7: the bronze frame and bar, % of Blizzard's container ("too big" at 100)
		look = "bronze", -- 0.92.6: the user's own bronze frame (XPFrame.lua "Bronze"); "none" (0.97.2): Blizzard's own bar
		portraits = "none",
		portraitSize = 100, portraitX = 0, portraitY = 0, petPortraitSize = 100, petPortraitX = 0, petPortraitY = 0,
		barColour = "purple", petColour = "green",
		restedColour = "faded", -- 0.88.3 (replaced Blue while rested, which every saved setting drops: the user disliked it)
		layerReady = false, layerOpen = true, layerRested = true, -- 0.92.5: one yellow, the tracked quests (Ready off)
		-- No text on the bars at rest (2026-10-09): the hover panel carries the numbers; a token chosen shows on hover.
		textShown = "hover", textLeft = "none", textCentre = "none", textRight = "none", petText = "none",
		rateOver = "15", playedTime = true, altsPace = true,
		overview = true, -- 0.99.283: the XP overview in the middle of the screen on hover (XPOverview.lua), over the side panels
		overviewX = 0, overviewY = 60, -- 0.99.286: where it stands from the screen centre, kept after a drag
		font = Style.GAME_FONT, fontSize = 12, fontOutline = "thin",
	},
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23): None is Blizzard's own bar
	blizzard = { look = "none", bronzeSize = 100, restedColour = "blue" },
	-- The neutral setup: the game's own bar, nothing added. No text on the bar
	-- either: the hover panel shows the XP the game's bar would print on hover.
	neutral = {
		enabled = false, layerReady = false, layerOpen = false,
		textShown = "hover", textLeft = "none", textCentre = "none", textRight = "none",
		playedTime = false, altsPace = false, overview = false, overviewX = 0, overviewY = 60,
	},
	qolLine = "Experience bar",
	-- Lazy start (Core.lua def.Start): the bar is built and Blizzard's container followed (HookScript on its fades, which
	-- stays until /reload) the first time the bars are on, never while they stay off. The registry's rate row has no
	-- switch of its own, so the bars' own switch says when the module is active.
	Start = function(settings)
		db = settings
		if not bar then Build() Art() end
		HookBlizzard()
	end,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

-- 0.92.5 (the user, 2026-10-17: "..."): the bright Ready layer is off, for everyone once -
-- the saved value goes (every install has it saved from the old default) and today's default applies; profile
-- strings and packages from before lose it the same way.
-- 0.99.283: the XP overview is new. Settings and profiles from before keep the side panels (off); a setup made now
-- turns it on (Data/NewForYou.lua setup), and players who update choose on the New feature card.
ns.Migrations.Split({ id = "xpOverviewNew", ver = "0.99.283", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "enabled" }, to = { MODULE_ID, "overview" }, map = function() return false end } } })
ns.Migrations.Split({ id = "xpReadyOff0925", ver = "0.92.5", module = MODULE_ID, reset = { "layerReady" } })
-- 0.99.92 (the user: remove the Wood look): the carved wooden hood is gone, and with it Background, the opacity only
-- the wood had. A saved Wood is Bronze now - today's default in every base, written out so it means Bronze whatever
-- the base says - and a saved Bronze or None stays what it is: the look moves out and back, as copies only fill a key
-- that is missing (the same way as trainingPanelRetired). For the live settings, stored profiles, profile strings,
-- packages and the presets alike.
ns.Migrations.Split({ id = "xpWoodRetired", ver = "0.99.92", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "look" }, to = { MODULE_ID, "lookWas" } } },
	reset = { "look", "background" } })
ns.Migrations.Split({ id = "xpWoodToBronze", ver = "0.99.92", module = MODULE_ID,
	copy = { { from = { MODULE_ID, "lookWas" }, to = { MODULE_ID, "look" },
		map = function(value) if value == "wood" then return "bronze" end return value end } },
	reset = { "lookWas" } })

local function GameFonts()
	local out = { { value = Style.GAME_FONT, label = "Game font" } }
	for _, font in ipairs(Style.GetFonts()) do
		if font.value ~= Style.GAME_FONT then out[#out + 1] = font end
	end
	return out
end
XPBar.GameFonts = GameFonts

local function ModuleOn(settings) return settings.enabled and true or false end
local function PetOn(settings) return settings.enabled and IsHunter() and true or false end
-- The text rows matter only once a spot has text (all are "none" by default; options audit 2026-10-18).
local function TextOn(settings)
	if not settings.enabled then return false end
	for _, key in ipairs({ "textLeft", "textCentre", "textRight" }) do
		if settings[key] and settings[key] ~= "none" then return true end
	end
	return IsHunter() and settings.petText ~= nil and settings.petText ~= "none" or false
end
-- Alts' pace needs the played time: the level history comes only from its answer.
local function PlayedOn(settings) return settings.enabled and settings.playedTime ~= false or false end
-- A portrait's own rows (size, X, Y) are on the page only while the Portraits choice shows that portrait (rowShownIf,
-- UI/Panel.lua: the rows below move up).
local function PortraitOn(settings, key)
	local p = settings.portraits
	if key == "player" then return p == "both" or p == "withPet" end
	return IsHunter() and (p == "withPet" or p == "both")
end
-- One portrait's row: size (% of the standard ring) with its X and Y offsets as a set; a right-click resets all three.
local function PortraitRow(prefix, key, label, whose)
	local size, x, y = RANGES[prefix .. "Size"], RANGES[prefix .. "X"], RANGES[prefix .. "Y"]
	return { key = prefix .. "Size", label = label, type = "slider", min = size[1], max = size[2], step = 5, unit = "%", enabledIf = ModuleOn,
		rowShownIf = function(settings) return PortraitOn(settings, key) end,
		tip = whose .. " size (100% is the standard ring) and its offset from the bar's left end. It stays on the screen however far it is moved.",
		with = {
			{ key = prefix .. "X", label = "X offset", type = "slider", min = x[1], max = x[2], step = 1, enabledIf = ModuleOn },
			{ key = prefix .. "Y", label = "Y offset", type = "slider", min = y[1], max = y[2], step = 1, enabledIf = ModuleOn },
		} }
end
local LAYERS_TIP = "Tracked: the dark yellow, the XP all your tracked quests give when you finish them. Ready: a bright yellow for quests you can hand in now. Rested: the rested XP ahead of yours, a blue band and the game's pip."

ns.modules[MODULE_ID].page = {
	search = "xp experience bar rested tracked quests ready turn in rate per hour time to level played levels alts pace pet bar frame bronze none blizzard look portrait colour",
	titleButtons = {
		{ label = "Levels", tip = "Every level of each character: how long it took in played time, and your alts' times.",
			onClick = function() ns.Panel.OpenOverlay(MODULE_ID) end },
	},
	footer = "Point at the bars for rested, quest XP, xp per hour and time to level  \194\183  Levels lists every level of each character",
	sections = {
		{ title = "Frame", rows = { { "look" }, { "bronzeSize" }, { "foldAway" }, { "foldOpacity" }, { "foldDistance" }, { "portraits" }, { "portraitSize" }, { "petPortraitSize" } }, options = {
			{ key = "look", label = "Look", type = "choice", enabledIf = ModuleOn,
				choices = { { value = "bronze", label = "Bronze" }, { value = "none", label = "None" } },
				tip = "Bronze: dark bronze with leaves hanging from the screen edge, Blizzard's own bar in its slot (the pet's bar in a second slot under it). None: no frame, Blizzard's own XP bar where Edit Mode puts it, with your colors, layers, text, portraits and the details on hover." },
			{ key = "bronzeSize", label = "Size", type = "slider", min = 50, max = 100, step = 5, unit = "%",
				enabledIf = ModuleOn,
				tip = "Your bar (in the bronze frame, or Blizzard's own with None) as a share of the bar's size in Edit Mode, centred on it. The bronze always hangs from the screen edge." },
			{ key = "foldAway", label = "Fold away", type = "check", enabledIf = ModuleOn,
				tip = "At rest the frame fades and folds up into the screen edge; point at a bar and it slides down and comes back in full." },
			{ key = "foldOpacity", label = "Opacity when folded", type = "slider", min = 0, max = 100, step = 5, unit = "%", dependsOn = "foldAway",
				enabledIf = function(s) return ModuleOn(s) and s.foldAway end },
			{ key = "foldDistance", label = "Fold distance", type = "slider", min = 0, max = 12, step = 1, dependsOn = "foldAway",
				enabledIf = function(s) return ModuleOn(s) and s.foldAway end,
				tip = "How far it moves into the screen edge while folded, in UI units." },
			{ key = "portraits", label = "Portraits", type = "choice", choices = PORTRAIT_CHOICES, enabledIf = ModuleOn,
				tip = "Round portraits on the bars' left ends: yours on your bar, your pet's on the pet bar. With pet: both only while your pet is out. Both: yours always, your pet's while it is out." },
			PortraitRow("portrait", "player", "Your portrait size", "Your portrait's"),
			PortraitRow("petPortrait", "pet", "Pet portrait size", "Your pet's portrait's"),
		} },
		{ title = "Bars", side = true, rows = { { "barColour" }, { "restedColour" }, { "petColour" }, { "layerReady", "layerOpen", "layerRested", label = "Layers" } }, options = {
			{ key = "barColour", label = "Your color", type = "select", width = 110, choices = XPBar.BAR_COLOURS, enabledIf = ModuleOn,
				tip = "The fill of your XP. Purple is the game's; yellow belongs to the quest layers." },
			{ key = "restedColour", label = "Rested color", type = "choice", choices = XPBar.RESTED_CHOICES, enabledIf = ModuleOn,
				formerKeys = { "restedBlue" },
				tip = "The rested part ahead of your XP. Faded: your color, faint. Blue: the game's rested blue, and your XP turns blue while rested as on Blizzard's bar. White: pale silver." },
			{ key = "petColour", label = "Pet color", type = "select", width = 110, choices = XPBar.PET_COLOURS, enabledIf = PetOn, hint = "Hunters",
				formerKeys = { "petBar" }, -- the retired Pet bar check: older notes' links land here
				tip = "The fill of the pet bar: your pet's XP in a second, shorter row of the frame while a pet is out." },
			{ key = "layerReady", label = "Ready", type = "check", enabledIf = ModuleOn, tip = LAYERS_TIP },
			{ key = "layerOpen", label = "Tracked", type = "check", enabledIf = ModuleOn, tip = LAYERS_TIP },
			{ key = "layerRested", label = "Rested", type = "check", enabledIf = ModuleOn, tip = LAYERS_TIP },
		} },
		{ title = "Text", rows = { { "textShown" }, { "textLeft" }, { "textCentre" }, { "textRight" }, { "petText" } }, options = {
			{ key = "textShown", label = "Shown", type = "choice", enabledIf = TextOn,
				choices = { { value = "always", label = "Always" }, { value = "hover", label = "On hover" } },
				tip = "On hover: only with the pointer on the bars, as the game's bar. The bars carry no text unless a spot below has some; pointing at them always opens the details panel." },
			{ key = "textLeft", label = "Left", type = "select", width = 110, choices = XPBar.TOKEN_CHOICES, enabledIf = ModuleOn,
				tip = "What the bar's left end says. An empty value leaves the spot empty." },
			{ key = "textCentre", label = "Center", type = "select", width = 110, choices = XPBar.TOKEN_CHOICES, enabledIf = ModuleOn,
				tip = "What the middle of the bar says." },
			{ key = "textRight", label = "Right", type = "select", width = 110, choices = XPBar.TOKEN_CHOICES, enabledIf = ModuleOn,
				tip = "What the bar's right end says. Rate: XP per hour and the time to the next level." },
			{ key = "petText", label = "Pet", type = "select", width = 110, choices = XPBar.PET_TEXT_CHOICES, enabledIf = PetOn, hint = "Hunters",
				tip = "What the pet bar says. At your level the pet gains no XP, so its bar steps aside until you level." },
		} },
		{ title = "Rate", side = true, rows = { { "rateOver" }, { "playedTime" }, { "altsPace" }, { "overview" } }, options = {
			{ key = "rateOver", label = "Rate over", type = "choice", enabledIf = ModuleOn,
				choices = { { value = "15", label = "15 minutes" }, { value = "session", label = "Session" } },
				tip = "15 minutes follows how you play now; Session averages everything since you logged in." },
			{ key = "playedTime", label = "Played time", type = "check", enabledIf = ModuleOn,
				tip = "Asks the game for your played time at login without printing it in the chat. It also records how long each level took, for the Levels list and Alts' pace, while the bars are on." },
			{ key = "altsPace", label = "Alts' pace", type = "check", enabledIf = PlayedOn,
				tip = "Compares this level with your other characters at the same level, in played time." },
			{ key = "overview", label = "XP overview", type = "check", enabledIf = ModuleOn,
				search = "xp overview experience chart graph pace alts compare xp per hour pet xp levels",
				tip = "Point at the XP bar: your XP, XP per hour, time to level and a chart of every character's pace open in the middle of the screen. Click the bar to keep it open." },
		} },
		{ title = "Font", rows = { { "font" } }, options = {
			{ key = "font", label = "Font", type = "select", width = 110, choices = GameFonts, enabledIf = TextOn,
				tip = "Font, size and outline of the bars' text.",
				with = {
					{ key = "fontSize", label = "", type = "slider", min = 9, max = 16, step = 1, enabledIf = TextOn },
					{ key = "fontOutline", label = "", type = "choice", enabledIf = TextOn,
						choices = { { value = "none", label = "None" }, { value = "thin", label = "Outline" } } },
				} },
		} },
	},
	overlay = {
		ShouldShow = function() return false end, -- opened by the Levels button only
		Build = function(frame) XPRate.BuildLevels(frame) end,
		OnShow = Guard(function() XPRate.LevelsOnShow() end),
		OnHide = function() GameTooltip:Hide() end,
	},
}

--------------------------------------------------------------------------------
-- For the harness and the self-test
--------------------------------------------------------------------------------

function XPBar.Frame() return bar end
function XPBar.EditMode() return editMode end
function XPBar.Faded() return faded end
function XPBar.Shown() return shown end
function XPBar.Settings() return db end
function XPBar.Ticking() return rateTicker ~= nil end
function XPBar.ReadState() return ReadState() end
function XPBar.ScanNowForTest() ScanNow() end
function XPBar.SetEditModeForTest(on) editMode = on and true or false XPBar.Reanchor() end
-- A sample state for the self-test's screenshots and Test mode (nil puts the game's back). Its fields are the state's
-- (cur, max, level, rested, ready, open, ...), and two of Test mode's: questReady - quest XP ready to hand in, two
-- quests, all of them tracked (the dark yellow with the default layers, the bright one with Ready on) - and rate, the
-- XP per hour the Rate text, the hover panel and the time to level use (shown at rest, TextVisible).
function XPBar.Sample(sample)
	if sample then
		-- the game's numbers as they were, put back first at the end (a read then may find nothing: secret values)
		if not sampling then
			presample = {}
			for k, v in pairs(state) do presample[k] = v end
		end
		sampling, sampleRate = true, sample.rate
		for k, v in pairs(sample) do
			if k ~= "rate" and k ~= "questReady" then state[k] = v end
		end
		local quests = sample.questReady
		if quests then
			state.ready, state.nReady, state.tracked, state.nTracked = quests, 2, quests, 2
			state.open, state.nOpen, state.trackedOpen, state.nTrackedOpen = 0, 0, 0, 0
			state.questMean = quests / 2
		end
	else
		sampling, sampleRate = false, nil
		if presample then
			for k in pairs(state) do state[k] = nil end
			for k, v in pairs(presample) do state[k] = v end
			presample = nil
		end
		ReadState()
		ScanNow()
	end
	if bar then
		XPBar.Paint(false)
		XPBar.UpdateText()
	end
end

-- The numbers the bar draws now, the sample's rate with them (read only: a copy; docs/harness wave6a, wave6spec,
-- unitstandins).
function XPBar.State()
	local out = {}
	for k, v in pairs(state) do out[k] = v end
	out.rate = sampleRate
	out.sampling = sampling
	return out
end

-- Test mode on Quality of life > XP bar (menu v3, plan 2026-10-19 Task 9): your bar and the pet's on samples - rested
-- and quest XP, the rate on the bar at rest and folded. Stop puts the game's values back. The bars are ours (only
-- shown where the game shows its XP bar: not at the level cap or with XP off); nothing is written to the settings.
local TEST_SAMPLE = { level = 42, cur = 18400, max = 61000, rested = 12000, questReady = 4350, rate = 52300 }
-- atMax false: a pet at your level in the game would otherwise keep the sample's bar away (PetBar.Sample)
local TEST_PET = { level = 40, cur = 3100, max = 9800, atMax = false }
local testing = false
ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		XPBar.Sample(TEST_SAMPLE)
		if ns.XPPetBar then ns.XPPetBar.Sample(TEST_PET) end
	end,
	Stop = function()
		testing = false
		XPBar.Sample(nil)
		if ns.XPPetBar then ns.XPPetBar.Sample(nil) end
	end,
	Shown = function() return (testing and bar ~= nil and bar:IsShown()) and true or false end,
}
