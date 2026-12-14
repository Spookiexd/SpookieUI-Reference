-- Combat > Threat changes: the old floating combat text threat messages back - "Attacking You!", "High Threat",
-- "Losing Threat", "Changed Target!" - rising above your character in Blizzard's combat text look.
--
-- The original (Wrath 3.0.2 to Cata 4.3.4): GlobalStrings.lua carries COMBAT_THREAT_INCREASE_1 "High Threat",
-- COMBAT_THREAT_INCREASE_3 "Attacking You!", COMBAT_THREAT_DECREASE_0 and _1 "Changed Target!" and
-- COMBAT_THREAT_DECREASE_2 "Losing Threat", and Forever's client still has them. No shipped Lua ever read them
-- (Gethe/wow-ui-source tags 3.0.2, 3.3.5, 4.3.4: Blizzard_CombatText knows no threat type) - the client's own code
-- used them, next to the threat glow of UnitFrame_UpdateThreatIndicator, which reads UnitThreatSituation(player,
-- target) on UNIT_THREAT_SITUATION_UPDATE. The names say the rule, rebuilt here: your threat situation against your
-- target (0 none, 1 high threat, 2 attacked but losing it, 3 attacked) went up -> COMBAT_THREAT_INCREASE_<new>, went
-- down -> COMBAT_THREAT_DECREASE_<new>; no string, no message (up to 2, down to 3 cannot happen).
--   0 -> 3, 1 -> 3, 2 -> 3   Attacking You!     0 -> 1   High Threat
--   3 -> 2                   Losing Threat      3/2 -> 1, 3/2/1 -> 0   Changed Target!
-- Colour: the page's, one per message; by default Blizzard's threat colour of the new state (GetThreatStatusColor).
-- Look and motion: Blizzard_CombatText's (CombatTextFont at 25 by default - the page sets font, size, outline and
-- shadow - starting at the screen's middle, rising 225/768 of its height in 1.9 s, fading after 1.3 s, a second
-- message under the first), in a frame of our own - Blizzard's CombatText frame is never touched.
--
-- What the game gives: UnitThreatSituation is plain in the live dump (player: 3 in combat). When it comes back secret
-- (C_Secrets.ShouldUnitThreatStateBeSecret), nothing is compared: no message, the last state forgotten, so the next
-- plain answer starts over without a message. A change to a secret state cannot be told from no change without
-- comparing, so there is no engine-side path for these messages.
-- A drop is held 0.3 s and shown only if it still holds then and the fight and the mob are still there: a mob dying or
-- the fight ending is not "Changed Target!".
-- Where (0.87.32, the user: "..."): On the mob rises the
-- message from the top of your target's nameplate, smaller, following the plate; with no plate shown (plates off, out
-- of range, Any mob without a target) it rises over your character as before.
local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "threatText"
local Guard = ns.Guard("threat changes")
local issecret = issecretvalue or function() return false end

local db
local frame
local active = {}  -- the messages on screen, oldest first
local pool = {}
local last         -- your last plain threat state (0-3), nil when unknown
local dropToken = 0
local shown = 0    -- messages shown, for the harness
local skipped = 0  -- secret answers skipped, for the harness
local lastText, lastAt

-- Blizzard_CombatText (CombatTextConstants): scroll 1.9 s, fade from 1.3 s, 25 high, 10 apart, at most 130 down.
local SCROLL, FADE_AT, HEIGHT = 1.9, 1.3, 25
local START, RISE, SPACING, MAX_OFFSET = 384 / 768, 225 / 768, 10 / 768, 130 / 768
local HOLD = 0.3   -- a drop waits this long before it shows
local REPEAT = 0.5 -- the same message again within this is dropped
local MAX_LINES = 6
local PLATE_HEIGHT, PLATE_RISE = 20, 46 -- On the mob: the text's size, and how far it rises over the scroll

-- GetThreatStatusColor's answers on the live client: the colours' defaults, and Blizzard's when it is missing.
local COLORS = { [0] = { 0.69, 0.69, 0.69 }, [1] = { 1, 1, 0.47 }, [2] = { 1, 0.6, 0 }, [3] = { 1, 0, 0 } }
-- The page's colour per message, by the state it is about (2026-10-12, the user: "...").
local COLOR_KEYS = { [3] = "colorAttacking", [1] = "colorHigh", [2] = "colorLosing", [0] = "colorChanged" }
local PLATE_SCALE = PLATE_HEIGHT / HEIGHT -- On the mob the text is this much of the chosen size, as 20 is of 25

-- The settings: the started module's, else the saved ones (the page's preview may draw before the module starts).
local function Settings()
	if db then return db end
	local ok, settings = pcall(ns.GetDB, MODULE_ID)
	return ok and type(settings) == "table" and settings or nil
end

-- The message for a change, or nil: COMBAT_THREAT_INCREASE_<new> / COMBAT_THREAT_DECREASE_<new>.
local function MessageFor(old, new)
	if type(old) ~= "number" or type(new) ~= "number" or old == new then return nil end
	local key = (new > old and "COMBAT_THREAT_INCREASE_" or "COMBAT_THREAT_DECREASE_") .. new
	local text = _G[key]
	if type(text) ~= "string" or issecret(text) or text == "" then return nil end
	return text, key
end

-- A message's colour: the one chosen on the page for its state, else Blizzard's threat colour of that state.
local function ColorOf(status)
	local settings = Settings()
	local chosen = settings and COLOR_KEYS[status] and settings[COLOR_KEYS[status]]
	if type(chosen) == "table" and type(chosen[1]) == "number" then return chosen[1], chosen[2], chosen[3] end
	if GetThreatStatusColor then
		local ok, r, g, b = pcall(GetThreatStatusColor, status)
		if ok and type(r) == "number" and not issecret(r) and not issecret(g) and not issecret(b) then return r, g, b end
	end
	local c = COLORS[status] or COLORS[0]
	return c[1], c[2], c[3]
end

--------------------------------------------------------------------------------
-- The floating text
--------------------------------------------------------------------------------

local function ScreenHeight()
	local h = UIParent:GetHeight()
	if issecret(h) or type(h) ~= "number" or h <= 0 then return 768 end
	return h
end

local function Build()
	if frame then return end
	frame = CreateFrame("Frame", nil, UIParent)
	frame:SetFrameStrata("HIGH")
	frame:SetAllPoints(UIParent)
	frame:EnableMouse(false)
end

-- Blizzard's combat text font (CombatTextFont: Friz Quadrata, no outline, a black shadow 1 down right): its file and
-- flags, for the page's Font Default and Outline Default.
local function CombatFont()
	local object = _G.CombatTextFont
	if type(object) == "table" and object.GetFont then
		local ok, file, _, flags = pcall(object.GetFont, object)
		if ok and type(file) == "string" and not issecret(file) and file ~= "" then
			return file, (type(flags) == "string" and not issecret(flags)) and flags or ""
		end
	end
	return Style.GAME_FONT, ""
end

-- The page's look on a message (or a preview line): font, size, outline and shadow. Font Default is the combat text
-- font's own file, as the game's floating text; another font goes through Style.SetFont (Game font, a missing file).
local function ApplyLook(fs, size, settings)
	settings = settings or {}
	local file, flags = CombatFont()
	local outline = Style.Flags(settings.fontOutline or "default")
	if outline then flags = outline end
	local font = settings.font
	if font == nil or font == Style.BLIZZARD_TEXTURE then
		local ok, success = pcall(fs.SetFont, fs, file, size, flags)
		if not ok or success == false then Style.SetFont(fs, Style.GAME_FONT, size, flags) end
	else
		Style.SetFont(fs, font, size, flags)
	end
	local shadow = settings.fontShadow ~= false
	fs:SetShadowColor(0, 0, 0, shadow and 1 or 0)
	fs:SetShadowOffset(shadow and 1 or 0, shadow and -1 or 0)
end

-- The chosen size over you, and on the mob (a fifth smaller, as Blizzard's 25 to the plate's 20).
local function TextSize(settings, onPlate)
	local size = settings and tonumber(settings.fontSize) or HEIGHT
	if onPlate then size = math.max(8, math.floor(size * PLATE_SCALE + 0.5)) end
	return size
end

-- A line never inherits CombatTextFont: it is SystemFont_World, a fixedSize font drawn at 64 that Blizzard sizes with
-- SetTextHeight only (Blizzard_CombatText/CombatText.lua); SetFont on a string that inherited it drew at about
-- size x size / 64 (the preview's lines at a third of 25, the user's screenshot 2026-10-21). ApplyLook sets the font.
local function PlainFont(fs)
	if type(_G.GameFontNormal) == "table" then pcall(fs.SetFontObject, fs, _G.GameFontNormal) end
end

local function NewLine()
	local fs = frame:CreateFontString(nil, "OVERLAY")
	PlainFont(fs)
	fs:SetJustifyH("CENTER")
	fs:SetWordWrap(false)
	return fs
end

-- Your target's nameplate when it is drawn, else nil.
local function TargetPlate()
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) or not UnitExists("target") then return nil end
	local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, "target")
	if not ok or type(plate) ~= "table" then return nil end
	local okF, forbidden = pcall(plate.IsForbidden, plate)
	if not okF or forbidden or not plate:IsVisible() then return nil end
	return plate
end

local function Release(fs)
	Motion.Stop(fs, "float")
	fs.token = (fs.token or 0) + 1
	fs:Hide()
	fs:SetAlpha(0)
	for i = #active, 1, -1 do if active[i] == fs then table.remove(active, i) end end
	pool[#pool + 1] = fs
end

local function Place(fs, y)
	fs.y = y
	fs:ClearAllPoints()
	if fs.plate then
		fs:SetPoint("BOTTOM", fs.plate, "TOP", 0, y)
	else
		fs:SetPoint("TOP", frame, "BOTTOM", 0, y)
	end
end

-- One message rising like Blizzard's: linear 1.9 s, full until 1.3 s, then out. Reduce motion: still, then gone.
local function AddMessage(text, r, g, b, plate)
	Build()
	if #active >= MAX_LINES then Release(active[1]) end
	local fs = table.remove(pool) or NewLine()
	local h = ScreenHeight()
	local settings = Settings()
	local size = TextSize(settings, false)
	fs.plate = plate
	ApplyLook(fs, TextSize(settings, plate ~= nil), settings)
	local startY = START * h
	-- Under the lowest one still near the start, as Blizzard's stacking does; never more than 130/768 down.
	local lowest
	for _, other in ipairs(active) do
		if type(other.y) == "number" and (not lowest or other.y < lowest) then lowest = other.y end
	end
	if plate then
		-- On a plate: from just above it; an older message on the same plate is already higher up.
		startY = 2
	elseif lowest and lowest < startY + size + SPACING * h then
		startY = math.max(lowest - size - SPACING * h, (START - MAX_OFFSET) * h)
	end
	fs.startY = startY
	fs:SetText(text)
	fs:SetTextColor(r, g, b)
	fs:SetAlpha(1)
	Place(fs, startY)
	fs:Show()
	active[#active + 1] = fs
	fs.token = (fs.token or 0) + 1
	local token = fs.token
	frame:Show()
	if Motion.reduced then
		C_Timer.After(SCROLL, Guard(function() if fs.token == token then Release(fs) end end))
		return fs
	end
	Motion.Run(fs, "float", SCROLL, 0, function(p)
		if fs.token ~= token then return end
		Place(fs, fs.startY + (fs.plate and PLATE_RISE or RISE * h) * p)
		local t = p * SCROLL
		fs:SetAlpha(t >= FADE_AT and math.max(0, 1 - (t - FADE_AT) / (SCROLL - FADE_AT)) or 1)
	end, function()
		if fs.token == token then Release(fs) end
	end, function(t) return t end)
	return fs
end

local function ClearAll()
	for i = #active, 1, -1 do Release(active[i]) end
end

--------------------------------------------------------------------------------
-- What the game gives
--------------------------------------------------------------------------------

local Plain = ns.Plain

local function InFight()
	if InCombatLockdown() then return true end
	local ok, combat = pcall(UnitAffectingCombat, "player")
	return ok and Plain(combat, "boolean") == true
end

-- A hostile, living target (target mode only).
local function MobPresent()
	if not UnitExists("target") then return false end
	local okCan, can = pcall(UnitCanAttack, "player", "target")
	if not okCan or Plain(can, "boolean") ~= true then return false end
	local okDead, dead = pcall(UnitIsDead, "target")
	if okDead and Plain(dead, "boolean") == true then return false end
	return true
end

-- Your threat state now: a plain 0-3, "secret", or nil when there is nothing to watch (no hostile target).
-- nil from the game with a mob present is 0: you are not on its threat list.
local function Read()
	if not db then return nil end -- not started yet (lazy start)
	local ok, status
	if db.mob == "any" then
		ok, status = pcall(UnitThreatSituation, "player")
	else
		if not MobPresent() then return nil end
		ok, status = pcall(UnitThreatSituation, "player", "target")
	end
	if not ok then return nil end
	if issecret(status) then return "secret" end
	if type(status) ~= "number" then return 0 end
	return status
end

local function GroupOK() return not db.groupOnly or IsInGroup() end

local function Show(old, new)
	local text, key = MessageFor(old, new)
	if not text then return end
	local now = GetTime()
	if lastText == text and lastAt and now - lastAt < REPEAT then return end
	lastText, lastAt = text, now
	shown = shown + 1
	local r, g, b = ColorOf(new)
	AddMessage(text, r, g, b, db.place ~= "screen" and TargetPlate() or nil)
	if key == "COMBAT_THREAT_INCREASE_3" and ns.AlertStack then ns.AlertStack.PlaySound(db.sound) end
end

-- The baseline without a message: a new target, the fight's end, the module switched on.
local function Seed()
	dropToken = dropToken + 1
	local status = Read()
	last = type(status) == "number" and status or nil
end

local function Check()
	if not (db and db.enabled) then return end
	local status = Read()
	if status == "secret" then
		skipped = skipped + 1
		last = nil
		dropToken = dropToken + 1
		return
	end
	if status == nil then last = nil dropToken = dropToken + 1 return end
	local old = last
	if old == nil then last = status return end
	if status == old then return end
	last = status
	dropToken = dropToken + 1
	if status > old then
		if GroupOK() then Show(old, status) end
		return
	end
	-- A drop: shown only if it still holds after HOLD, in the fight, with the mob there.
	local token = dropToken
	C_Timer.After(HOLD, Guard(function()
		if token ~= dropToken or not (db and db.enabled) then return end
		if not InFight() then return end
		local now = Read()
		if now ~= status then return end
		if GroupOK() then Show(old, status) end
	end))
end

-- Lazy start (Core.lua def.Start): the event frame exists only once the module was on; the floating text's frame is
-- built at the first message (Build).
local threatEvents
local function Start(settings)
	db = settings
	if threatEvents then return end
	threatEvents = CreateFrame("Frame")
	threatEvents:SetScript("OnEvent", Guard(function(_, event)
		-- The fight's start is not a baseline: the pull's own change (0 -> 3) may come before or after it.
		if event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_REGEN_ENABLED" then
			Seed()
		else
			Check()
		end
	end))
end

local DrawPreview, previewLines -- the page's preview (below): a font or colour change redraws it in place

local function Refresh(settings)
	db = settings
	if DrawPreview then DrawPreview() end
	if not threatEvents then Start(settings) end
	threatEvents:UnregisterAllEvents()
	dropToken = dropToken + 1
	last = nil
	if not db.enabled then
		ClearAll()
		return
	end
	for _, event in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_REGEN_ENABLED" }) do threatEvents:RegisterEvent(event) end
	if C_EventUtils.IsEventValid("UNIT_THREAT_SITUATION_UPDATE") then threatEvents:RegisterUnitEvent("UNIT_THREAT_SITUATION_UPDATE", "player") end
	if C_EventUtils.IsEventValid("UNIT_THREAT_LIST_UPDATE") then threatEvents:RegisterUnitEvent("UNIT_THREAT_LIST_UPDATE", "target") end
	Seed()
end

-- The four messages at once, as they stack (the self-test, the page's Show button, Test mode). Each line is kept with
-- its token (samples) so ClearSamples takes back these and nothing else: a pooled line given to a real message since
-- carries a new token. keepReal (Test mode's rounds, menu v3 Task 18): only the last round's samples go, a real
-- message on screen (one out of combat, before the fight that stops Test mode) stays; else everything goes.
local SAMPLES = { { 0, 3 }, { 0, 1 }, { 3, 2 }, { 3, 0 } }
local samples = {}
local ClearSamples
local function ShowSamples(keepReal)
	if keepReal then ClearSamples() else ClearAll() end
	local out = {}
	samples = {}
	for _, pair in ipairs(SAMPLES) do
		local text = MessageFor(pair[1], pair[2])
		if text then
			local fs = AddMessage(text, ColorOf(pair[2]))
			out[#out + 1] = fs
			samples[fs] = fs.token
		end
	end
	return out
end

-- The sample lines still on screen go; a real message (the pull's "Attacking You!" just before the fight's event that
-- stops Test mode) stays.
function ClearSamples()
	for fs, token in pairs(samples) do
		if fs.token == token then Release(fs) end
	end
	samples = {}
end

ns.ThreatText = {
	MessageFor = MessageFor,
	ColorOf = ColorOf,
	Check = Check,
	Seed = Seed,
	Last = function() return last end,
	Shown = function() return shown end,
	Skipped = function() return skipped end,
	Active = function() return active end,
	Frame = function() return frame end,
	PreviewLines = function() return previewLines end,
	TextSize = function(onPlate) return TextSize(Settings(), onPlate) end,
	Events = function() return threatEvents end,
	AddMessage = AddMessage,
	ShowSamples = ShowSamples,
	Clear = ClearAll,
	Constants = { HEIGHT = HEIGHT },
}

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Threat changes",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		mob = "target",    -- "target": your threat on your target, as the old one; "any": on any mob
		groupOnly = false, -- solo every mob that turns on you is "Attacking You!", as it was
		sound = 0,         -- on "Attacking You!"; 0 none (UI/AlertStack.lua SoundChoices)
		place = "mob",     -- "mob": rising from your target's nameplate; "screen": over your character, Blizzard's way
		-- The look (2026-10-12): Blizzard's combat text by default - its font at 25, no outline, its shadow - and
		-- Blizzard's threat colours (COLORS).
		font = Style.BLIZZARD_TEXTURE, -- Default: the combat text font's own file
		fontSize = HEIGHT,             -- over you; on the mob a fifth smaller
		fontOutline = "default",       -- Style.OUTLINES; Default is the combat text font's own (none)
		fontShadow = true,
		colorAttacking = { COLORS[3][1], COLORS[3][2], COLORS[3][3] },
		colorHigh = { COLORS[1][1], COLORS[1][2], COLORS[1][3] },
		colorLosing = { COLORS[2][1], COLORS[2][2], COLORS[2][3] },
		colorChanged = { COLORS[0][1], COLORS[0][2], COLORS[0][3] },
	},
	Start = Start,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

-- Test mode on Threat > Changes text (menu v3, plan 2026-10-19 Task 11): the four messages rise over your character at
-- the start and every 6 s after (one ticker), in our own frame; Stop takes back the sample lines still on screen.
-- Shown: a sample line on screen now (between two rounds, 4.1 s of the 6, there is none).
local TEST_EVERY = 6
local testTicker
ns.modules[MODULE_ID].test = {
	Start = function()
		if testTicker then testTicker:Cancel() end
		local ticker
		ticker = C_Timer.NewTicker(TEST_EVERY, Guard(function() if testTicker == ticker then ShowSamples(true) end end))
		testTicker = ticker
		ShowSamples(true)
	end,
	Stop = function()
		if testTicker then testTicker:Cancel() end
		testTicker = nil
		ClearSamples()
	end,
	Shown = function()
		if not (testTicker and frame and frame:IsVisible()) then return false end
		for fs, token in pairs(samples) do
			if fs.token == token and fs:IsShown() then return true end
		end
		return false
	end,
}

local function Choices(list)
	local out = {}
	for _, pair in ipairs(list) do out[#out + 1] = { value = pair[1], label = pair[2] } end
	return out
end

local function FontChoices()
	local fonts = Style.GetFonts()
	table.insert(fonts, 1, { value = Style.BLIZZARD_TEXTURE, label = "Default" })
	return fonts
end

-- The page's preview: the four messages two by two, in the chosen font, size, outline, shadow and colours, at the
-- size they rise over you; the two lines stay in the middle of the strip whatever the size.
local PREVIEW_HEIGHT, PREVIEW_GAP = 90, 6
function DrawPreview()
	if not previewLines then return end
	local settings = Settings()
	local size = TextSize(settings, false)
	local top = math.max(4, math.floor((PREVIEW_HEIGHT - 2 * size - PREVIEW_GAP) / 2))
	for i, pair in ipairs(SAMPLES) do
		local fs = previewLines[i]
		ApplyLook(fs, size, settings)
		fs:SetText(MessageFor(pair[1], pair[2]) or "")
		fs:SetTextColor(ColorOf(pair[2]))
		local spot = fs.spot
		fs:ClearAllPoints()
		fs:SetPoint(spot[1], fs.holder, "TOP", spot[2], -(top + (spot[3] - 1) * (size + PREVIEW_GAP)))
	end
end

ns.modules[MODULE_ID].page = {
	search = "threat aggro attacking you high threat losing threat changed target floating combat text fct warning font size outline shadow colour color",
	titleButtons = {
		{ label = "Show", enabledIf = function(settings) return settings.enabled end,
			tip = "The four messages rise once over your character.",
			onClick = function() ShowSamples() end },
	},
	preview = {
		height = PREVIEW_HEIGHT,
		Build = function(holder)
			previewLines = {}
			-- point, x from the strip's middle, line (1 top, 2 under it)
			local spots = { { "TOPRIGHT", -12, 1 }, { "TOPLEFT", 12, 1 }, { "TOPRIGHT", -12, 2 }, { "TOPLEFT", 12, 2 } }
			for i, spot in ipairs(spots) do
				local fs = holder:CreateFontString(nil, "OVERLAY")
				PlainFont(fs)
				fs:SetWordWrap(false)
				fs.spot, fs.holder = spot, holder
				previewLines[i] = fs
			end
			DrawPreview()
		end,
		OnShow = DrawPreview,
		Update = DrawPreview,
	},
	footer = "Blizzard's old threat messages, in its combat text look and threat colors by default  \194\183  Show plays them once",
	sections = {
		{ title = "Messages", options = {
			{ key = "mob", label = "Mob", type = "choice", dependsOn = "enabled",
				choices = Choices({ { "target", "Your target" }, { "any", "Any mob" } }),
				tip = "Your target is how the game's own messages worked; Any mob also tells when a mob you have not targeted turns on you. Your target works in a group: solo the game gives no threat on a target." },
			{ key = "place", label = "Where", type = "choice", dependsOn = "enabled",
				choices = Choices({ { "mob", "On the mob" }, { "screen", "Over you" } }),
				tip = "On the mob: rises from your target's nameplate like damage numbers, so you see which mob it is (over you when no plate shows). Over you: the middle of the screen, as Blizzard's combat text." },
			{ key = "groupOnly", label = "Only in groups", type = "check", dependsOn = "enabled",
				tip = "Off: solo too. Solo the game gives no threat on your target, so solo messages need Mob: Any mob (then every mob that turns on you is Attacking You!)." },
		} },
		{ title = "Sound", side = true, options = {
			{ key = "sound", label = "Attacking You!", type = "select", width = 150, dependsOn = "enabled",
				choices = function() return ns.AlertStack.SoundChoices(true) end,
				preview = function() ns.AlertStack.PlaySound(db and db.sound) end },
		} },
		-- Font, size, outline and shadow on one row (as the plates' timer text); a colour per message, two by two as
		-- in the preview.
		{ title = "Text", rows = { { "font" } }, options = {
			{ key = "font", label = "Font", type = "select", width = 120, choices = FontChoices, dependsOn = "enabled",
				tip = "Font, size, outline and shadow of the messages. Default is the game's combat text: its font at 25, no outline, a shadow. On the mob the text is a fifth smaller.",
				with = {
					{ key = "fontSize", label = "Size", type = "slider", min = 12, max = 32, step = 1, dependsOn = "enabled" },
					{ key = "fontOutline", label = "Outline", type = "choice", choices = Style.OUTLINES, dependsOn = "enabled" },
					{ key = "fontShadow", label = "Shadow", type = "check", dependsOn = "enabled" },
				} },
		} },
		{ title = "Colors", rows = { { "colorAttacking", "colorHigh" }, { "colorLosing", "colorChanged" } }, options = {
			{ key = "colorAttacking", label = "Attacking You!", type = "color", dependsOn = "enabled",
				tip = "Blizzard's is the red of the threat glow when the mob attacks you." },
			{ key = "colorHigh", label = "High Threat", type = "color", dependsOn = "enabled",
				tip = "Blizzard's is the pale yellow of high threat." },
			{ key = "colorLosing", label = "Losing Threat", type = "color", dependsOn = "enabled",
				tip = "Blizzard's is the orange of a mob about to turn from you." },
			{ key = "colorChanged", label = "Changed Target!", type = "color", dependsOn = "enabled",
				tip = "Blizzard's is the gray of no threat." },
		} },
	},
}
