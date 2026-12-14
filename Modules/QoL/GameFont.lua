-- SpookieUI > Fonts (wave 7, docs/mockups/wave7.html section 4 "Game-wide font", wave7-fonts.png, wave7-fontgame.png):
-- one font for the game's own text, its size and its outline as one set, and the font of the combat numbers.
--
-- Game text: every font object the client names (GetFonts(), in the live dump) gets the chosen file at its own height
-- times the size, with its own flags (or OUTLINE added where it has none). That is Font:SetFont on Blizzard's font
-- objects - the classic way, done by many addons; a font object is not a protected frame. The original of each object
-- (file, height, flags) is read the first time it is touched and put back exactly when the set is back at "Game font",
-- 100 %, "As the game". One pass over the list at ADDON_LOADED (the SavedVariables are ready there:
-- LoadSavedVariablesFirst) and one per change - never per frame.
-- The globals STANDARD_TEXT_FONT and UNIT_NAME_FONT are NOT written: a global an addon writes is tainted, and Blizzard's
-- Lua reads both (nameplates, unit frames), so secure code would read our value. Font objects carry the change instead.
-- Combat text: DAMAGE_TEXT_FONT is read by the engine when the world loads, so it is written at ADDON_LOADED as a first
-- guess (only when the chosen font is not the game's) and again at PLAYER_LOGIN once this character's profile is in
-- place, before the first PLAYER_ENTERING_WORLD (user decision 2026-10-07: PLAYER_LOGIN wins, the combat font is per
-- character); a change after that takes a reload. Nothing in Blizzard's Lua reads it (grep of
-- references/wow-ui-source-forever, 2026-10-07). Its size is the game's own CVar WorldTextScale_v2 (the dump's name;
-- WorldTextScale as a fallback), written at once, out of combat.
-- Blizzard's TextSizeManager (Blizzard_AccessibilityTemplates/TextSizeManager.lua) re-heights the user-scalable font
-- objects when the game's text size changes and then fires EventRegistry "...": the
-- heights it set become the originals' heights and the set is applied again. It may also run its first pass after our
-- ADDON_LOADED, so the set is applied once more at the first PLAYER_ENTERING_WORLD.
-- SpookieUI's own texts set to "Game font" (Style.GAME_FONT) follow the chosen file (Style.SetFont asks
-- Style.CurrentGameFont); after a change of file every module holding Style.GAME_FONT in its settings refreshes.
-- Defaults (user decision 2026-10-07): Blizzard's font in both setups, Spookie's and the neutral one.
local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "gameFont"
local Guard = ns.Guard("fonts")
local issecret = issecretvalue or function() return false end

local GF = {}
ns.GameFont = GF

-- The same in both setups (user decision 2026-10-07): Blizzard's font until the player picks another.
local DEFAULTS = {
	font = "game",
	size = 100,
	outline = "game",
	combatFont = "same",
}
GF.DEFAULTS = DEFAULTS
local SIZE_MIN, SIZE_MAX = 90, 120

local db                                     -- the live settings (Refresh)
local originals = {}                         -- font object -> { file, height, flags } as Blizzard had it, or false (no file)
local nameOf = {}                            -- font object -> its global name
local touched = {}                           -- font object -> true while it carries our set
local appliedKey = "game|100|game"           -- the set the font objects carry now
local appliedFile                            -- the game-text file in use (nil: the game's)
local loadedCombatFile                       -- what DAMAGE_TEXT_FONT got at this load (nil: left alone)
local gameDamageFont = rawget(_G, "DAMAGE_TEXT_FONT") -- Blizzard's own combat font, read before SpookieUI writes it
local worldPending = false                   -- between ADDON_LOADED and the first PLAYER_ENTERING_WORLD
local started = false                        -- the modules are running (PLAYER_LOGIN): followers may refresh
GF.originals = originals

local function Settings()
	if db then return db end
	local modules = type(SpookieUIDB) == "table" and SpookieUIDB.modules
	local saved = type(modules) == "table" and modules[MODULE_ID]
	return type(saved) == "table" and saved or DEFAULTS
end

local function Valid(s)
	local font = type(s.font) == "string" and s.font ~= "" and s.font or "game"
	local size = tonumber(s.size) or 100
	if size < SIZE_MIN then size = SIZE_MIN elseif size > SIZE_MAX then size = SIZE_MAX end
	local outline = s.outline == "outline" and "outline" or "game"
	return font, size, outline
end

local function Off(font, size, outline) return font == "game" and size == 100 and outline == "game" end

-- The game-text file chosen now (nil: the game's own).
function GF.File()
	local font = Valid(Settings())
	if font == "game" then return nil end
	return font
end

-- The combat-number file the settings ask for (nil: the game's own).
function GF.CombatFile(s)
	s = s or Settings()
	local combat = s.combatFont
	if combat == "game" then return nil end
	if combat == nil or combat == "same" then
		local font = Valid(s)
		return font ~= "game" and font or nil
	end
	return type(combat) == "string" and combat ~= "" and combat or nil
end

-- What DAMAGE_TEXT_FONT got at this load (nil: the game's): a different choice now takes a reload.
function GF.CombatPending() return GF.CombatFile() ~= loadedCombatFile end

local function Flags(flags, outline)
	flags = type(flags) == "string" and flags or ""
	if outline == "outline" and not flags:upper():find("OUTLINE", 1, true) then
		flags = flags == "" and "OUTLINE" or (flags .. ", OUTLINE")
	end
	return flags
end

local function Object(name)
	if type(name) ~= "string" then return nil end
	local obj = _G[name]
	if type(obj) ~= "table" or type(obj.GetFont) ~= "function" or type(obj.SetFont) ~= "function" then return nil end
	return obj
end

-- The object as Blizzard had it, read once; nil for one without a file (it inherits; left alone).
local function Capture(name, obj)
	local original = originals[obj]
	if original ~= nil then return original or nil end
	local ok, file, height, flags = pcall(obj.GetFont, obj)
	if not ok or issecret(file) or issecret(height) or type(file) ~= "string" or file == "" or type(height) ~= "number" or height <= 0 then
		originals[obj] = false
		return nil
	end
	original = { file = file, height = height, flags = type(flags) == "string" and flags or "" }
	originals[obj] = original
	nameOf[obj] = name
	return original
end

local function FontNames()
	local get = _G.GetFonts
	if type(get) ~= "function" then return {} end
	local ok, names = pcall(get)
	return ok and type(names) == "table" and names or {}
end

-- A font object's file, height and flags under the chosen set (the preview strip draws with these).
function GF.Resolve(name)
	local obj = Object(name)
	if not obj then return nil end
	local original = Capture(name, obj)
	if not original then return nil end
	local font, size, outline = Valid(Settings())
	return font ~= "game" and font or original.file, original.height * size / 100, Flags(original.flags, outline)
end

local function Followers()
	for _, id in ipairs(ns.moduleOrder) do
		if id ~= MODULE_ID then
			local settings = SpookieUIDB and SpookieUIDB.modules and SpookieUIDB.modules[id]
			if type(settings) == "table" then
				for _, value in pairs(settings) do
					if value == Style.GAME_FONT then ns.RefreshModule(id) break end
				end
			end
		end
	end
end

-- The chat windows follow ChatFontNormal's file. Blizzard's FCF_SetChatWindowFontSize (FloatingChatFrame.lua:1185)
-- sets a window's font from its own GetFont, so the file it had then sticks: a copied UI wrote the chat sizes before
-- the font object changed and the alt kept the old font (report 2026-10-10). Size and flags stay the window's own.
local function SyncChat()
	local object = _G.ChatFontNormal
	if type(object) ~= "table" or not object.GetFont then return end
	local ok, file = pcall(object.GetFont, object)
	if not ok or type(file) ~= "string" or issecret(file) then return end
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		local frame = _G["ChatFrame" .. i]
		if type(frame) == "table" and frame.GetFont then
			local okNow, now, height, flags = pcall(frame.GetFont, frame)
			if okNow and type(height) == "number" and not issecret(height) and now ~= file then
				pcall(frame.SetFont, frame, file, height, flags)
			end
		end
	end
end

-- Every touched object back to exactly what Blizzard had. Returns the number of SetFont calls.
function GF.Restore()
	local calls = 0
	for obj in pairs(touched) do
		local original = originals[obj]
		if original then
			pcall(obj.SetFont, obj, original.file, original.height, original.flags)
			calls = calls + 1
		end
		touched[obj] = nil
	end
	appliedKey = "game|100|game"
	return calls
end

-- The set on every font object (force: again even when it carries it already). Returns the number of SetFont calls.
function GF.Apply(force)
	local font, size, outline = Valid(Settings())
	local key = font .. "|" .. size .. "|" .. outline
	local calls = 0
	if force or key ~= appliedKey then
		if Off(font, size, outline) then
			calls = GF.Restore()
		else
			-- Every original first, then the change: an object that follows another one is never read half-way.
			local list = {}
			for _, name in ipairs(FontNames()) do
				local obj = Object(name)
				if obj and not list[obj] then
					local original = Capture(name, obj)
					if original then
						list[obj] = true
						list[#list + 1] = obj
					end
				end
			end
			local file = font ~= "game" and font or nil
			local scale = size / 100
			for _, obj in ipairs(list) do
				local original = originals[obj]
				local height = original.height * scale
				local flags = Flags(original.flags, outline)
				local ok, set = pcall(obj.SetFont, obj, file or original.file, height, flags)
				calls = calls + 1
				if file and (not ok or set == false) then
					-- A file that does not load (a removed shared font): the object keeps Blizzard's file at the new size.
					pcall(obj.SetFont, obj, original.file, height, flags)
					calls = calls + 1
				end
				touched[obj] = true
			end
			appliedKey = key
		end
	end
	SyncChat()
	local file = font ~= "game" and font or nil
	if file ~= appliedFile then
		appliedFile = file
		-- Before PLAYER_LOGIN no module runs yet: their OnEnable reads the file themselves.
		if started then Followers() end
	end
	return calls
end

function GF.Touched()
	local n = 0
	for _ in pairs(touched) do n = n + 1 end
	return n
end

function GF.AppliedKey() return appliedKey end

-- Blizzard's text size changed: the heights it gave its user-scalable objects become their originals.
function GF.OnTextScaleUpdated()
	local info = _G.GetFontInfo
	for obj, original in pairs(originals) do
		if original then
			local scalable = false
			if type(info) == "function" then
				local ok, data = pcall(info, nameOf[obj])
				scalable = ok and type(data) == "table" and data.canBeUserScaled == true
			end
			if scalable then
				-- Blizzard's SetFontHeight leaves the file and flags: only the height is its truth now.
				local ok, _, height = pcall(obj.GetFont, obj)
				if ok and not issecret(height) and type(height) == "number" and height > 0 then
					original.height = height
				end
			end
		end
	end
	GF.Apply(true)
end

-- ADDON_LOADED: the set on the font objects, and a first guess at the combat font for the world about to load (the
-- live settings are still the last character's; PLAYER_LOGIN puts this character's in place and wins, GF.OnLogin).
function GF.OnAddonLoaded()
	-- Blizzard's own value, read before SpookieUI writes it this load (Blizzard_Fonts_Shared GameFonts.xml sets it).
	local now = rawget(_G, "DAMAGE_TEXT_FONT")
	if loadedCombatFile == nil or now ~= loadedCombatFile then gameDamageFont = now end
	local combat = GF.CombatFile()
	if combat then
		DAMAGE_TEXT_FONT = combat
		loadedCombatFile = combat
	else
		loadedCombatFile = nil
	end
	worldPending = true
	GF.Apply(true)
end

-- PLAYER_LOGIN, once this character's profile is in place (Profiles.OnResolved) and before the world loads (the
-- first PLAYER_ENTERING_WORLD): the combat font is the character's own (user decision 2026-10-07). DAMAGE_TEXT_FONT is
-- written again only when it differs from what this profile asks for (Blizzard's own for Game font), so nothing says
-- "takes a reload" after a login.
function GF.OnLogin()
	if not worldPending then return end
	worldPending = false
	local combat = GF.CombatFile()
	local want = combat or gameDamageFont
	if rawget(_G, "DAMAGE_TEXT_FONT") ~= want then DAMAGE_TEXT_FONT = want end
	loadedCombatFile = combat
end

if ns.Profiles and ns.Profiles.OnResolved then ns.Profiles.OnResolved(GF.OnLogin) end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", Guard(function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= "SpookieUI" then return end
		self:UnregisterEvent("ADDON_LOADED")
		GF.OnAddonLoaded()
	elseif event == "PLAYER_ENTERING_WORLD" then
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		worldPending = false -- the engine has read DAMAGE_TEXT_FONT: a change from here takes a reload
		local font, size, outline = Valid(Settings())
		if not Off(font, size, outline) then GF.Apply(true) end
		SyncChat() -- the chat windows have their sizes from the chat settings by now
	end
end))

if type(EventRegistry) == "table" and EventRegistry.RegisterCallback then
	pcall(EventRegistry.RegisterCallback, EventRegistry, "TextSizeManager.OnTextScaleUpdated", Guard(function() GF.OnTextScaleUpdated() end), GF)
end

--------------------------------------------------------------------------------
-- Combat text size: the game's own setting
--------------------------------------------------------------------------------

local function ScaleCVar()
	local read = ns.CVarBackup and ns.CVarBackup.Read
	if not read then return nil end
	if read("WorldTextScale_v2") then return "WorldTextScale_v2" end
	if read("WorldTextScale") then return "WorldTextScale" end
	return nil
end
GF.ScaleCVar = ScaleCVar

function GF.CombatScale()
	local name = ScaleCVar()
	return name and tonumber(ns.CVarBackup.Read(name)) or 1
end

function GF.SetCombatScale(value)
	local name = ScaleCVar()
	if not name or InCombatLockdown() then return false end
	value = tonumber(value)
	if not value then return false end
	return (pcall((C_CVar and C_CVar.SetCVar) or SetCVar, name, tostring(value)))
end

--------------------------------------------------------------------------------
-- Module and page
--------------------------------------------------------------------------------

local function Refresh(settings)
	db = settings
	started = true
	GF.Apply(false)
end

ns.RegisterModule(MODULE_ID, {
	group = "SpookieUI",
	title = "Fonts",
	-- What a right-click and Reset go back to where Blizzard has the thing (ns.ResetDefaults; the user, 2026-10-23)
	blizzard = { combatFont = "game" },
	passive = true, -- no neutral needed (the setup's Off): the game's own fonts by default
	defaults = DEFAULTS,
	OnEnable = Refresh,
	Refresh = Refresh,
})

local function FontList(first)
	local out = {}
	for _, entry in ipairs(first) do out[#out + 1] = entry end
	for _, font in ipairs(Style.GetFonts()) do
		if font.value ~= Style.GAME_FONT then out[#out + 1] = font end
	end
	return out
end

local function GameChoices() return FontList({ { value = "game", label = "Game font" } }) end
local function CombatChoices()
	return FontList({ { value = "same", label = "Same as game text" }, { value = "game", label = "Game font" } })
end

-- The preview strip: a tooltip, a quest title and objective, a chat line and a combat number, each drawn with the font
-- object it stands for under the chosen set (not the live objects), so the old picture stays until the cross-fade.
local preview = {}
local SAMPLES = {
	{ "tipName", "GameTooltipHeaderText", "Linen Cloth" },
	{ "tipKind", "GameTooltipText", "Crafting Reagent" },
	{ "tipPrice", "GameTooltipText", "Sell Price: 13s" },
	{ "questTitle", "GameFontNormal", "Venture Co. Mining" },
	{ "questLine", "ObjectiveFont", "- Venture Co. Logger slain: 4/10" },
	{ "chat", "ChatFontNormal", "[Guild] [Spookie Mage]: wool for sale?" },
}

-- Every picture drawn: the still one (preview, GF.Preview) and Test mode's scene's (below), each redrawn on a change.
local pictures = setmetatable({}, { __mode = "k" })
local FloatLanes -- Test mode's scene: the lanes its numbers rise in, laid again for the font (below)

local function DrawPreview()
	for picture in pairs(pictures) do
		for _, sample in ipairs(SAMPLES) do
			local fs = picture[sample[1]]
			local file, height, flags = GF.Resolve(sample[2])
			if fs and file then Style.SetFont(fs, file, height, flags) end
		end
		if picture.number then
			local _, height = GF.Resolve("GameFontNormalHuge")
			local file = GF.CombatFile() or Style.GAME_FONT
			local ok, set = pcall(picture.number.SetFont, picture.number, file, (height or 20) * 1.3, "OUTLINE")
			if not ok or set == false then pcall(picture.number.SetFont, picture.number, Style.GAME_FONT, (height or 20) * 1.3, "OUTLINE") end
		end
	end
	if FloatLanes then FloatLanes() end
end

-- picture: the table it fills (the still one by default).
local function BuildPreview(frame, picture)
	local preview = picture or preview
	pictures[preview] = true
	preview.frame = frame
	preview.content = CreateFrame("Frame", nil, frame)
	preview.content:SetAllPoints()
	local content = preview.content
	local tip = CreateFrame("Frame", nil, content)
	tip:SetSize(172, 64)
	tip:SetPoint("LEFT", 12, 0)
	local bg = tip:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.03, 0.03, 0.08, 0.92)
	local edge = Style.Border(tip, "lineHi")
	edge:SetRGBA(0.55, 0.57, 0.62, 1)
	local function Line(key, parent, objectName, r, g, b)
		local fs = parent:CreateFontString(nil, "OVERLAY")
		local font = _G[objectName]
		if type(font) == "table" then pcall(fs.SetFontObject, fs, font) else Style.SetFont(fs, Style.GAME_FONT, 12, "") end
		fs:SetTextColor(r, g, b)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		preview[key] = fs
		return fs
	end
	local name = Line("tipName", tip, "GameTooltipHeaderText", 1, 1, 1)
	name:SetPoint("TOPLEFT", 8, -7)
	name:SetText(SAMPLES[1][3])
	local kind = Line("tipKind", tip, "GameTooltipText", 0.4, 0.73, 1)
	kind:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -3)
	kind:SetText(SAMPLES[2][3])
	local price = Line("tipPrice", tip, "GameTooltipText", 1, 1, 1)
	price:SetPoint("TOPLEFT", kind, "BOTTOMLEFT", 0, -2)
	price:SetText(SAMPLES[3][3])
	local qTitle = Line("questTitle", content, "GameFontNormal", 1, 0.82, 0)
	qTitle:SetPoint("TOPLEFT", tip, "TOPRIGHT", 18, -2)
	qTitle:SetText(SAMPLES[4][3])
	local qLine = Line("questLine", content, "ObjectiveFont", 1, 1, 1)
	qLine:SetPoint("TOPLEFT", qTitle, "BOTTOMLEFT", 6, -4)
	qLine:SetText(SAMPLES[5][3])
	local chat = Line("chat", content, "ChatFontNormal", 0.25, 1, 0.25)
	chat:SetPoint("TOPLEFT", qLine, "BOTTOMLEFT", -6, -10)
	chat:SetText(SAMPLES[6][3])
	local number = content:CreateFontString(nil, "OVERLAY")
	Style.SetFont(number, Style.GAME_FONT, 26, "OUTLINE")
	number:SetTextColor(1, 1, 0)
	number:SetPoint("RIGHT", -24, 0)
	number:SetText("1,284")
	preview.number = number
	DrawPreview()
end

-- A font change: the strip's old picture fades out (140 ms, ease-in), the new one in (200 ms, ease-out), in place.
local drawnKey
local function UpdatePreview()
	if not next(pictures) then return end
	local font, size, outline = Valid(Settings())
	local key = font .. "|" .. size .. "|" .. outline .. "|" .. tostring(GF.CombatFile())
	if drawnKey == nil or key == drawnKey then
		drawnKey = key
		DrawPreview()
		return
	end
	drawnKey = key
	local first = true
	for picture in pairs(pictures) do
		local content, draws = picture.content, first -- one redraw for all, at the first one's turn
		first = false
		Motion.Run(content, "font", 0.14, 0, function(p) content:SetAlpha(1 - p) end, function()
			if draws then DrawPreview() end
			Motion.Run(content, "font", 0.2, 0, function(p) content:SetAlpha(p) end)
		end, function(t) return t * t * t end)
	end
end
GF.Preview = function() return preview end

-- Test mode's scene (menu v3, plan 2026-10-19 Task 12; held while the page's stand-in runs): the game text sample (the
-- tooltip, the quest lines and the chat line, as the still picture draws them) and, beside it, sample combat numbers
-- rising and fading in the chosen combat font, a new one every 0.8 s from one ticker (started with the scene, stopped
-- with it; a stopped ticker draws nothing). With Reduce motion each number just stands until the next. The combat
-- font applies to the game's own numbers after a reload; here it shows at once.
local FLOATS = { { "1,284", 1, 1, 0 }, { "362", 1, 1, 1 }, { "2,071", 1, 1, 0 }, { "88", 1, 1, 1 }, { "+417", 0.1, 1, 0.1 } }
local FLOAT_EVERY, FLOAT_RISE, FLOAT_TIME = 0.8, 34, 1.4
local test = { frames = setmetatable({}, { __mode = "k" }), next = 0 } -- frames: every frame the scene was built on
local function FloatFont(fs)
	local _, height = GF.Resolve("GameFontNormalHuge")
	local file = GF.CombatFile() or Style.GAME_FONT
	local ok, set = pcall(fs.SetFont, fs, file, (height or 20) * 1.3, "OUTLINE")
	if not ok or set == false then pcall(fs.SetFont, fs, Style.GAME_FONT, (height or 20) * 1.3, "OUTLINE") end
end
-- The lane the numbers rise in (0.98.1): the preview fit measures what is drawn when it looks, and the numbers come
-- and go - the scene's first fit, made as it shows and before the first number, centred the text sample alone and the
-- numbers then rose past the strip's right edge (the self-test: 60 outside). An invisible texture (fitKeep: measured at
-- alpha 0) covers every place a number takes from the start to the end of its rise at the font they draw in now, so
-- the fit always keeps the whole rise inside the strip. A font change lays it again and asks for a fresh fit.
local FLOAT_X = { -110, -70 } -- the numbers' centres from the scene's right edge, by turns
local FLOAT_Y = -16 -- a number's centre from the scene's middle at the start of its rise
local function LayLane(frame)
	local lane, probe = frame.floatLane, frame.floatProbe
	if not (lane and probe) then return end
	FloatFont(probe)
	local w, h = 0, 0
	for _, sample in ipairs(FLOATS) do
		probe:SetText(sample[1])
		local sw, sh = probe:GetStringWidth(), probe:GetStringHeight()
		if type(sw) == "number" and sw > w then w = sw end
		if type(sh) == "number" and sh > h then h = sh end
	end
	local _, size = probe:GetFont()
	h = math.max(h, tonumber(size) or 0)
	w = math.ceil(w) + 2
	h = math.ceil(h) + 2
	local key = w .. "x" .. h
	if lane.key == key then return end
	lane.key = key
	lane:ClearAllPoints()
	lane:SetPoint("BOTTOMLEFT", frame, "RIGHT", FLOAT_X[1] - w / 2, FLOAT_Y - h / 2)
	lane:SetPoint("TOPRIGHT", frame, "RIGHT", FLOAT_X[2] + w / 2, FLOAT_Y + FLOAT_RISE + h / 2)
	if ns.Panel and ns.Panel.RefitPreview then ns.Panel.RefitPreview(frame) end
end
FloatLanes = function()
	for frame in pairs(test.frames) do LayLane(frame) end
end

local function Float()
	test.next = test.next % #FLOATS + 1
	local sample = FLOATS[test.next]
	for frame in pairs(test.frames) do
		if frame:IsVisible() and frame.floats then
			LayLane(frame)
			frame.slot = frame.slot % #frame.floats + 1
			local fs = frame.floats[frame.slot]
			FloatFont(fs)
			fs:SetText(sample[1])
			fs:SetTextColor(sample[2], sample[3], sample[4])
			fs:Show()
			if Motion.reduced then
				for _, other in ipairs(frame.floats) do if other ~= fs then other:Hide() end end
				fs:ClearAllPoints()
				fs:SetPoint("CENTER", frame, "RIGHT", -90, 0)
				fs:SetAlpha(1)
			else
				local x = (frame.slot % 2 == 0) and FLOAT_X[2] or FLOAT_X[1]
				Motion.Run(fs, "float", FLOAT_TIME, 0, function(p)
					fs:ClearAllPoints()
					fs:SetPoint("CENTER", frame, "RIGHT", x, FLOAT_Y + FLOAT_RISE * p)
					fs:SetAlpha(p < 0.6 and 1 or (1 - p) / 0.4)
				end, function() fs:Hide() end)
			end
		end
	end
end
local function BuildTest(frame)
	test.frames[frame] = true
	frame.picture = {}
	BuildPreview(frame, frame.picture)
	frame.picture.number:Hide() -- the still "1,284": the floating numbers take its place
	frame.floats, frame.slot = {}, 0
	for i = 1, 3 do
		local fs = frame:CreateFontString(nil, "OVERLAY")
		Style.SetFont(fs, Style.GAME_FONT, 26, "OUTLINE")
		fs:Hide()
		frame.floats[i] = fs
	end
	-- the lane (see LayLane): never drawn, always measured; the probe (invisible, left out of the fit) measures the
	-- numbers for it
	local lane = frame:CreateTexture(nil, "BACKGROUND")
	lane:SetColorTexture(0, 0, 0, 0)
	lane:SetAlpha(0)
	lane.fitKeep = true
	frame.floatLane = lane
	local probe = frame:CreateFontString(nil, "OVERLAY")
	probe:SetPoint("CENTER", frame, "RIGHT", FLOAT_X[1], FLOAT_Y)
	probe:SetAlpha(0)
	probe.fitIgnore = true
	frame.floatProbe = probe
	LayLane(frame)
end
local function StartFloats()
	if test.ticker then test.ticker:Cancel() end
	local mine
	mine = C_Timer.NewTicker(FLOAT_EVERY, Guard(function()
		if test.ticker ~= mine then return end
		Float()
	end))
	test.ticker = mine
	-- The scene's OnShow runs before its frame shows (UI/Panel.lua SwitchScene): the first number on the next frame,
	-- not 0.8 s later.
	C_Timer.After(0, Guard(function()
		if test.ticker == mine then Float() end
	end))
end
local function StopFloats()
	if test.ticker then test.ticker:Cancel() end
	test.ticker = nil
	for frame in pairs(test.frames) do
		for _, fs in ipairs(frame.floats or {}) do Motion.Stop(fs, "float") fs:Hide() end
	end
end
ns.modules[MODULE_ID].test = {
	Start = function() test.on = true end,
	Stop = function() test.on = false end,
	Shown = function()
		if not (test.on and test.ticker) then return false end
		for frame in pairs(test.frames) do if frame:IsVisible() then return true end end
		return false
	end,
}

ns.modules[MODULE_ID].page = {
	search = "font fonts text size outline typeface combat numbers damage expressway friz game font",
	footer = "SpookieUI texts set to Game font follow it  \194\183  Right-click a row for its default",
	preview = {
		Build = Guard(BuildPreview),
		OnShow = Guard(UpdatePreview),
		Update = Guard(UpdatePreview),
		default = "default",
		scenes = { test = { Build = Guard(BuildTest), OnShow = Guard(StartFloats), OnHide = StopFloats, Update = Guard(UpdatePreview) } },
	},
	sections = {
		{ title = "Game text", options = {
			{ key = "font", label = "Font", type = "select", width = 150, choices = GameChoices,
				tip = "The font of the game's own text: tooltips, quests, chat, menus. Game font is Blizzard's." },
			{ key = "size", label = "Size", type = "slider", min = SIZE_MIN, max = SIZE_MAX, step = 5, unit = "%",
				tip = "Every game text at this share of its own size." },
			{ key = "outline", label = "Outline", type = "choice", choices = {
				{ value = "game", label = "As the game" }, { value = "outline", label = "Outline" },
			}, tip = "Outline adds a thin outline to texts that have none." },
		} },
		{ title = "Combat text", options = {
			{ key = "combatFont", reload = true, label = "Font", type = "select", width = 150, choices = CombatChoices,
				note = "takes a reload", noteColor = function() return GF.CombatPending() and "attention" or "muted" end,
				tip = "The damage and healing numbers. The game reads this font when the world loads: it shows after a reload." },
			{ label = "Size", type = "slider", min = 0.5, max = 2, step = 0.1,
				get = function() return GF.CombatScale() end,
				set = function(value) GF.SetCombatScale(value) end,
				enabledIf = function() return ScaleCVar() ~= nil and not InCombatLockdown() end,
				hint = "after combat",
				note = "Game setting", noteColor = "faint",
				tip = "The size of the combat numbers: the game's own setting, changed at once." },
		} },
	},
}
