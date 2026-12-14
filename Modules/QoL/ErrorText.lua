-- Quality of life > Interface > Hide: the game's red error text ("Not enough mana", "Out of range.") in a place and
-- size of the player's own (the user, 2026-11-14: "...").
--
-- Blizzard has one frame for two kinds of text: UIErrorsFrame (Blizzard_UIErrorsFrame/Mainline/UIErrorsFrame.lua)
-- hears UI_ERROR_MESSAGE (red: "Out of range."), UI_INFO_MESSAGE (yellow: "Winterfall Shaman slain: 5/8", "Objective
-- Complete.") and SYSMSG, all in the one MessageFrame on UIParent, DIALOG, 512 x 60, TOP 0, -122. 0.99.109-0.99.115
-- moved and sized that frame, so the yellow quest progress went with the red errors (the user, 2026-11-15: the yellow
-- text should stay where it was, "...").
--
-- Since 0.99.116 the two are apart, and Blizzard's frame is never moved or sized:
--   * no place and no size of ours (errorsPoint false, errorsScale 100 - every setup's default): nothing of this file
--     runs - no frame, no event, Blizzard's frame shows both kinds as it always did.
--   * a place or a size of ours: a MessageFrame of ours (SpookieUIErrorText, made then) hears UI_ERROR_MESSAGE and
--     draws the red lines there, the way UIErrorsMixin does (below); UIErrorsFrame stops hearing UI_ERROR_MESSAGE only
--     (UnregisterEvent, as Blizzard's own "/script errors" toggle and our Hide choice do; it is not protected, so this
--     works in combat too). Its UI_INFO_MESSAGE and SYSMSG stay: the yellow text keeps Blizzard's place and size.
--   * Hide > Red error text (Interface.lua: Show / Hide in combat / Hide out of combat / Hide always) goes through
--     T.SetHidden: hidden, neither frame hears UI_ERROR_MESSAGE; shown, the one that draws them hears it. The event is
--     given back to Blizzard's frame only when this file took it.
-- What our frame copies from UIErrorsMixin:OnEvent / TryDisplayMessage (Camelot's overrides included): the red colour
-- (RED_FONT_COLOR), BLACK_LISTED_MESSAGE_TYPES (Blizzard's global table, read at each message, so its
-- SetMessageTypeEnabled and Camelot's override count), the throttled types (a repeat of the line on screen flashes it
-- and keeps it up instead of adding a line; the flash only with the CVar flashErrorMessageRepeats, as Blizzard's),
-- UIErrorsFrame's GetMessagesSuppressed (Blizzard's SuppressMessagesThisFrame), the sound or voice of each message
-- (GetGameMessageInfo -> C_Sound.PlayVocalErrorSound / PlaySound: Blizzard's frame plays them only for what it shows),
-- and the frame: ErrorFont, centred, newest line on top, 2 s shown, 0.5 s fade, fade power 3, DIALOG.
-- The arguments are plain strings and numbers on this client: SpookieProbe's trail ran string functions on every
-- UI_ERROR_MESSAGE text, in and out of combat (40,000+ lines in the 2026-11 reports, none secret). A secret one is
-- still checked for and passed by: nothing is drawn for it.
-- Not ours: red lines that Blizzard's own code adds straight to UIErrorsFrame (AddExternalErrorMessage, SYSMSG) stay
-- at Blizzard's place, as do SpookieUI's own few AddMessage lines (PetBar.lua, QoL.lua).
--
-- The settings: interface.errorsPoint = { x, y }, the red text's top centre from the screen's centre in UIParent
-- units (its lines grow down from the top, as in Blizzard's); false = Blizzard's place. interface.errorsScale, a
-- percent (50-200, 100 = Blizzard's), set with SetScale around the top centre. Set in the one move mode
-- (UI/MoveMode.lua, "Red error text") over a stand-in of ours drawn like the error text (three red lines in
-- ErrorFont), or put back by Interface > Hide > Error text place > Reset. The Barbershop (a full-screen panel: UIParent
-- hides) hides our frame with UIParent and moves only Blizzard's, which is no longer ours to keep.

local _, ns = ...

local MODULE_ID = "interface"
local Guard = ns.Guard("error text")
local Plain = ns.Plain
local issecret = issecretvalue or function() return false end

local T = {}
ns.ErrorText = T

local WIDTH, HEIGHT, TOP_Y = 512, 60, -122 -- UIErrorsFrame.xml: Size 512 x 60, TOP 0, -122 on UIParent's TOP
local EVENT = "UI_ERROR_MESSAGE"
local own           -- our MessageFrame for the red lines, made the first time a place or size of ours is set
local taken = false -- UIErrorsFrame's UI_ERROR_MESSAGE was unregistered by this file (only then is it given back)
local hidden = false -- Hide > Red error text hides them now (Interface.lua, T.SetHidden)
local holder, sample

local function Num(value)
	value = Plain(value, "number")
	if value and value == value then return value end
	return nil
end

local function Settings() return ns.GetDB and ns.GetDB(MODULE_ID) or nil end

local function SavedPoint()
	local db = Settings()
	local p = db and db.errorsPoint
	if type(p) == "table" and Num(p[1]) and Num(p[2]) then return p end
	return nil
end

-- The size (interface.errorsScale: 50-200 %, 100 = Blizzard's) as a scale factor.
local function Scale()
	local db = Settings()
	local percent = Num(db and db.errorsScale)
	if not percent then return 1 end
	return math.max(0.5, math.min(2, percent / 100))
end

-- A place or a size of ours: the red lines are drawn by our frame.
local function Active() return SavedPoint() ~= nil or Scale() ~= 1 end

local function ErrorsFrame()
	local frame = rawget(_G, "UIErrorsFrame")
	if type(frame) == "table" and frame.RegisterEvent and frame.UnregisterEvent and frame.IsEventRegistered then return frame end
	return nil
end

-- A frame of ours at the saved place and size: its offsets in its own units (UIParent's divided by the size), so
-- the top centre stays where it was put whatever the size. The holder (the move mode) and our message frame alike.
local function PlaceAt(frame)
	local k = Scale()
	-- a scale reads back as a 32-bit float (1.15 -> 1.1499999761581): set only when it differs
	if math.abs((Num(ns.Call(frame.GetScale, frame)) or 1) - k) > 0.001 then frame:SetScale(k) end
	frame:ClearAllPoints()
	local p = SavedPoint()
	if p then
		frame:SetPoint("TOP", UIParent, "CENTER", p[1] / k, p[2] / k)
	else
		frame:SetPoint("TOP", UIParent, "TOP", 0, TOP_Y / k)
	end
end

--------------------------------------------------------------------------------
-- Our frame for the red lines (UIErrorsMixin's behaviour for UI_ERROR_MESSAGE)
--------------------------------------------------------------------------------

-- Blizzard's THROTTLED_MESSAGE_TYPES (a local of UIErrorsFrame.lua), by the names of the game's own globals.
local THROTTLED_NAMES = {
	"LE_GAME_ERR_SPELL_FAILED_TOTEMS", "LE_GAME_ERR_SPELL_FAILED_EQUIPPED_ITEM", "LE_GAME_ERR_SPELL_ALREADY_KNOWN_S",
	"LE_GAME_ERR_SPELL_FAILED_SHAPESHIFT_FORM_S", "LE_GAME_ERR_SPELL_FAILED_ALREADY_AT_FULL_MANA", "LE_GAME_ERR_OUT_OF_MANA",
	"LE_GAME_ERR_SPELL_OUT_OF_RANGE", "LE_GAME_ERR_SPELL_FAILED_S", "LE_GAME_ERR_SPELL_FAILED_REAGENTS",
	"LE_GAME_ERR_SPELL_FAILED_REAGENTS_GENERIC", "LE_GAME_ERR_SPELL_FAILED_NOTUNSHEATHED", "LE_GAME_ERR_SPELL_UNLEARNED_S",
	"LE_GAME_ERR_SPELL_FAILED_EQUIPPED_SPECIFIC_ITEM", "LE_GAME_ERR_SPELL_FAILED_ALREADY_AT_FULL_POWER_S",
	"LE_GAME_ERR_SPELL_FAILED_EQUIPPED_ITEM_CLASS_S", "LE_GAME_ERR_SPELL_FAILED_ALREADY_AT_FULL_HEALTH",
	"LE_GAME_ERR_SPELL_FAILED_CANT_FLY_HERE", "LE_GAME_ERR_GENERIC_NO_VALID_TARGETS", "LE_GAME_ERR_ITEM_COOLDOWN",
	"LE_GAME_ERR_CANT_USE_ITEM", "LE_GAME_ERR_SPELL_FAILED_ANOTHER_IN_PROGRESS",
}
local throttled -- messageType -> true, read from the globals the first time a message comes
local function Throttled(messageType)
	if not throttled then
		throttled = {}
		for _, name in ipairs(THROTTLED_NAMES) do
			local id = Num(rawget(_G, name))
			if id then throttled[id] = true end
		end
	end
	return throttled[messageType] == true
end

local function Red()
	local red = rawget(_G, "RED_FONT_COLOR")
	if type(red) == "table" and type(red.GetRGB) == "function" then
		local ok, r, g, b = pcall(red.GetRGB, red)
		if ok and Num(r) and Num(g) and Num(b) then return r, g, b end
	end
	return 1, 0.1, 0.1
end

-- UIErrorsMixin:FlashFontString / OnUpdate: a repeat brightens the line for 0.2 s (only with flashErrorMessageRepeats).
local FLASH = 0.2
local flashing = {} -- fontString -> start time
local function FlashUpdate(self)
	local now, more = GetTime(), false
	for fs, start in pairs(flashing) do
		if fs:GetText() == fs.spookieMsg and fs:IsShown() and now - start <= FLASH then
			local p = (now - start) / FLASH
			local eased = (p > 0.5 and (1 - p) / 0.5 or p / 0.5) * 0.4
			fs:SetTextColor(fs.spookieR + eased, fs.spookieG + eased, fs.spookieB + eased)
			more = true
		else
			if fs:GetText() == fs.spookieMsg then fs:SetTextColor(fs.spookieR, fs.spookieG, fs.spookieB) end
			flashing[fs] = nil
		end
	end
	if not more then self:SetScript("OnUpdate", nil) end
end

local function Flash(fs)
	if not (C_CVar and C_CVar.GetCVarBool and Plain(ns.Call(C_CVar.GetCVarBool, "flashErrorMessageRepeats"), "boolean")) then return end
	if not flashing[fs] then
		fs.spookieR, fs.spookieG, fs.spookieB = fs:GetTextColor()
		fs.spookieMsg = fs:GetText()
	end
	flashing[fs] = GetTime()
	own:SetScript("OnUpdate", FlashUpdate)
end

local function Suppressed()
	local blizzard = rawget(_G, "UIErrorsFrame")
	local fn = type(blizzard) == "table" and blizzard.GetMessagesSuppressed
	return type(fn) == "function" and Plain(ns.Call(fn, blizzard), "boolean") == true
end

local function Sound(messageType)
	if not GetGameMessageInfo then return end
	local _, soundKit, voice = ns.Call(GetGameMessageInfo, messageType)
	voice, soundKit = Num(voice), Num(soundKit)
	if voice and C_Sound and C_Sound.PlayVocalErrorSound then
		pcall(C_Sound.PlayVocalErrorSound, voice)
	elseif soundKit and PlaySound then
		pcall(PlaySound, soundKit)
	end
end

-- One UI_ERROR_MESSAGE, as UIErrorsMixin:TryDisplayMessage draws it.
local function Show(messageType, message)
	if issecret(messageType) or issecret(message) or type(message) ~= "string" or Suppressed() then return end
	local black = rawget(_G, "BLACK_LISTED_MESSAGE_TYPES")
	if messageType ~= nil and type(black) == "table" and black[messageType] then return end
	if Throttled(messageType) then
		local fs = own:GetFontStringByID(messageType)
		if fs and fs:GetText() == message then
			Flash(fs)
			own:ResetMessageFadeByID(messageType)
			return
		end
	end
	local r, g, b = Red()
	own:AddMessage(message, r, g, b, 1.0, messageType)
	Sound(messageType)
end

local function Own()
	if own then return own end
	own = CreateFrame("MessageFrame", "SpookieUIErrorText", UIParent)
	own:SetSize(WIDTH, HEIGHT)
	own:SetFrameStrata("DIALOG")
	own:SetFrameLevel(1)
	own:SetToplevel(true)
	own:EnableMouse(false)
	local font = rawget(_G, "ErrorFont")
	if type(font) == "table" then own:SetFontObject(font) else own:SetFont(ns.Style.GAME_FONT, 16, "") end
	own:SetJustifyH("CENTER")
	pcall(own.SetInsertMode, own, "TOP")
	own:SetTimeVisible(2)
	own:SetFadeDuration(0.5)
	own:SetFadePower(3)
	own:SetScript("OnEvent", Guard(function(_, _, messageType, message) Show(messageType, message) end))
	return own
end

-- Who hears UI_ERROR_MESSAGE now: Blizzard's frame while no place or size of ours is set and nothing hides them, ours
-- while one is set and nothing hides them, neither while hidden. Blizzard's frame gets the event back only from us.
local function Route()
	local blizzard = ErrorsFrame()
	local active = Active()
	local deaf = hidden or active
	if blizzard then
		if deaf and not taken then
			if blizzard:IsEventRegistered(EVENT) then
				blizzard:UnregisterEvent(EVENT)
				taken = true
			end
		elseif not deaf and taken then
			blizzard:RegisterEvent(EVENT)
			taken = false
		end
	end
	if active then
		local frame = Own()
		PlaceAt(frame)
		if hidden then frame:UnregisterEvent(EVENT) else frame:RegisterEvent(EVENT) end
		frame:Show()
	elseif own then
		own:UnregisterEvent(EVENT)
		own:SetScript("OnUpdate", nil)
		own:Clear()
		own:Hide()
	end
end

-- Interface.lua's Hide > Red error text: true while the chosen mode hides them (in and out of combat).
function T.SetHidden(on)
	hidden = on and true or false
	Route()
end

--------------------------------------------------------------------------------
-- The move mode's holder and stand-in
--------------------------------------------------------------------------------

local function Holder()
	if holder then return holder end
	holder = CreateFrame("Frame", "SpookieUIErrorTextHolder", UIParent)
	holder:SetSize(WIDTH, HEIGHT)
	holder:SetFrameStrata("DIALOG") -- the error text's own strata
	holder:SetMovable(true) -- the move mode's drag (StartMoving)
	holder:SetClampedToScreen(true)
	holder:EnableMouse(false)
	PlaceAt(holder)
	return holder
end
T.Holder = Holder

-- Drawn like the error text: three red lines (RED_FONT_COLOR) in ErrorFont, centred, stacked down from the top. The
-- game's own strings, read from its globals. Our own frame inside the holder.
local LINES = {
	{ "ERR_OUT_OF_MANA", "Not enough mana" },
	{ "SPELL_FAILED_CASTER_AURASTATE", "You can't do that yet" },
	{ "ERR_SPELL_OUT_OF_RANGE", "Out of range." },
}
local function Sample()
	if sample then return sample end
	sample = CreateFrame("Frame", nil, Holder())
	sample:SetAllPoints()
	local r, g, b = Red()
	local above
	sample.lines = {}
	for index, line in ipairs(LINES) do
		local fs = sample:CreateFontString(nil, "OVERLAY")
		local font = rawget(_G, "ErrorFont")
		if type(font) == "table" then fs:SetFontObject(font) else ns.Style.SetFont(fs, ns.Style.GAME_FONT, 16, "") end
		fs:SetJustifyH("CENTER")
		fs:SetWordWrap(false)
		fs:SetTextColor(r, g, b)
		local text = rawget(_G, line[1])
		fs:SetText(type(text) == "string" and text or line[2])
		if above then fs:SetPoint("TOP", above, "BOTTOM", 0, 0) else fs:SetPoint("TOP", sample, "TOP", 0, 0) end
		above = fs
		sample.lines[index] = fs
	end
	sample:Hide()
	return sample
end

function T.Sample(on)
	if on then
		PlaceAt(Holder())
		Sample():Show()
	elseif sample then
		sample:Hide()
	end
end

-- After a drop or a nudge: the holder's top centre into errorsPoint, the error text placed again.
local function Save()
	local db = Settings()
	local rect = ns.MoveMode and ns.MoveMode.Rect(Holder())
	if db and rect then
		local W, H = Num(UIParent:GetWidth()) or 1024, Num(UIParent:GetHeight()) or 768
		db.errorsPoint = { math.floor(rect.l + rect.w / 2 - W / 2 + 0.5), math.floor(rect.b + rect.h - H / 2 + 0.5) }
	end
	T.Refresh()
end

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

function T.Refresh()
	Route()
	if holder then PlaceAt(holder) end
end

function T.Move()
	local MoveMode = ns.MoveMode
	if not MoveMode or InCombatLockdown() then return false end
	if MoveMode.IsActive() then MoveMode.Choose("errorText") return true end
	return MoveMode.Enter("own", "errorText")
end

function T.Reset()
	if InCombatLockdown() then return end
	ns.SetOption(MODULE_ID, "errorsPoint", false)
	T.Refresh()
end

-- Every text PlaceNote can say (the options row measures its note column by them: UI/Panel.lua NoteRoom).
T.PLACE_NOTES = { "Moved", "Blizzard's place" }
function T.PlaceNote() return SavedPoint() and T.PLACE_NOTES[1] or T.PLACE_NOTES[2] end
-- Read only, for the harness (docs/harness/errortext.lua): whether our frame draws the red lines now, the frame, the
-- stand-in, and whether Blizzard's event was taken by this file.
function T.Moved() return Active() end
function T.Frame() return own end
function T.StandIn() return sample end
function T.Taken() return taken end

-- The default place's centre: Blizzard's, TOP 0, -122 on a 768-high screen -> 384 - 122 - 30 = 232 above the centre.
ns.MoveMode.Register("errorText", {
	label = "Red error text", module = MODULE_ID, keys = { "errorsPoint" }, default = { 0, 384 + TOP_Y - HEIGHT / 2 },
	-- the page's "Red error text" choice is the dialog's "Error text" (0.99.115: "Visible: Hide always" read wrong; its
	-- choices read right after it); Size is generic (0.99.112)
	quick = { { key = "hideErrors", label = "Error text" }, { key = "errorsScale", label = "Size" } }, size = "errorsScale",
	enabled = function() return true end,
	frame = Holder,
	sample = Guard(function(on) T.Sample(on) end),
	save = Save,
	apply = function() T.Refresh() end,
})
