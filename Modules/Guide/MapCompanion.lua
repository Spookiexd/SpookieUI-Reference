-- SpookieUI Map (0.99.113): OpenMap's seamless world map as a folder of its own beside SpookieUI (SpookieUI_Map: OpenMap
-- with a short list of patches, built by data-sources/openmap/build-map.js). The user, 2026-11-13: the big map folder
-- must not ride along with every SpookieUI update and a player can opt out fully and keep today's map with SpookieUI's
-- details; 2026-11-12: with the real OpenMap installed too, the player is asked once and chooses which one is used.
--
-- The folder is load on demand. SpookieUI loads it at its own ADDON_LOADED (OpenMap starts at PLAYER_LOGIN, so it must
-- be loaded before that event) only when all of these hold:
--   (a) the player has not switched it off (Map > Map > SpookieUI Map; on by default when the folder is installed),
--   (b) the real OpenMap is neither loaded nor enabled for this character (its globals - OpenMap, OpenMapAPI,
--       OpenMapDB - are the same names: two copies never run together; and nothing of OpenMap's is there yet),
--   (c) the folder's version is the one this SpookieUI names (M.VERSION; on a mismatch: no load, one chat line, and
--       with OpenMap installed nothing is asked or switched: OpenMap stays).
-- SpookieUI's own markers draw on whichever map is on (MapSurface.lua reads OpenMapAPI, the same global with either).
--
-- Both enabled: one question in a frame of our own (never a StaticPopup - it taints Blizzard's dialog list - nor
-- Blizzard's Menu system), in the look and place of Blizzard's popup (as Modules/Combat/Helpers.lua's question):
--   "Use SpookieUI's map": the real OpenMap disabled for this character, ours enabled, then a notice whose Reload
--     button reloads (the game wants a click of its own for that); Later leaves it for the next login.
--   "Keep OpenMap": ours disabled for this character (its key bindings never load beside OpenMap's: the game reads
--     the Bindings.xml of every enabled addon at login, load on demand or not), OpenMap stays.
-- The answer is kept for the account (SpookieUIDB.mapCompanion.choice) and applied on each character as it logs in;
-- the options row changes it. Switching the map off disables the folder for the character as well. Each change to the
-- game's addon list is saved at once (C_AddOns.SaveAddOns: Blizzard's AddOns list resets unsaved changes when it closes
-- without Okay), and only with this character's GUID (without one the call's default is every character).
-- Where SpookieUI disabled the folder for a character it remembers that (disabledBy[guid]) and enables it again once
-- that reason is gone: the map switched on again, the answer set to Ask or to SpookieUI's map, OpenMap uninstalled.
-- A folder disabled by the player in the AddOns list is left as it is.
-- Off = free: with the folder missing nothing is registered after ADDON_LOADED; the question's frame is made only when
-- it is asked.

local addonName, ns = ...

local M = {}
ns.MapCompanion = M

local Guard = ns.Guard("SpookieUI Map")
local Plain = ns.Plain

M.ADDON = "SpookieUI_Map"
M.OPENMAP = "OpenMap"
M.VERSION = "1.4.0" -- the SpookieUI_Map this SpookieUI works with (its toc's Version); raise both together
M.WHERE = "Map > Map > SpookieUI Map"
M.stats = { loads = 0, asks = 0 } -- docs/harness/mapcompanion.lua

local state = "unknown" -- what the start found: see M.Start
local pending = {} -- for the login: { ask = true, reload = text, lines = { ... } }

-- The account's choices: off = true when switched off (nil: on), choice = nil (ask) / "ours" / "openmap", and
-- disabledBy[guid] = true where SpookieUI disabled the folder for that character.
function M.DB()
	if type(SpookieUIDB) ~= "table" then return {} end
	if type(SpookieUIDB.mapCompanion) ~= "table" then SpookieUIDB.mapCompanion = {} end
	local store = SpookieUIDB.mapCompanion
	if type(store.disabledBy) ~= "table" then store.disabledBy = {} end
	return store
end

--------------------------------------------------------------------------------
-- The game's addon list
--------------------------------------------------------------------------------

local function AddOns() return C_AddOns or {} end

-- This character, as Blizzard's own addon list names it (UnitGUID("player")).
local function Character()
	return Plain(UnitGUID and UnitGUID("player"), "string")
end

function M.Exists(name)
	local api = AddOns()
	return api.DoesAddOnExist and ns.Call(api.DoesAddOnExist, name) == true or false
end

function M.Loaded(name)
	local api = AddOns()
	return api.IsAddOnLoaded and ns.Call(api.IsAddOnLoaded, name) == true or false
end

-- Enabled for this character (Enum.AddOnEnableState: 0 none, 1 some, 2 all).
function M.Enabled(name)
	local api = AddOns()
	if not api.GetAddOnEnableState then return false end
	local who = Character()
	local value
	if who then value = ns.Call(api.GetAddOnEnableState, name, who) else value = ns.Call(api.GetAddOnEnableState, name) end
	value = Plain(value, "number")
	return value ~= nil and value > 0
end

-- For this character only, and saved at once. False when it could not be done (no GUID, no API) or did not hold.
local function SetEnabled(name, on)
	local api = AddOns()
	local fn = on and api.EnableAddOn or api.DisableAddOn
	local who = Character()
	if not (fn and who) then return false end
	ns.Call(fn, name, who)
	if api.SaveAddOns then ns.Call(api.SaveAddOns) end
	return M.Enabled(name) == on
end

-- Ours switched off for this character by SpookieUI (remembered, so it can come back), or on again.
local function DisableOurs()
	local who = Character()
	if not who then return false end
	if M.Enabled(M.ADDON) and not SetEnabled(M.ADDON, false) then return false end
	M.DB().disabledBy[who] = true
	return true
end
local function EnableOurs()
	local who = Character()
	if not who then return false end
	if not M.Enabled(M.ADDON) and not SetEnabled(M.ADDON, true) then return false end
	M.DB().disabledBy[who] = nil
	return true
end

function M.FolderVersion()
	local api = AddOns()
	return api.GetAddOnMetadata and Plain(ns.Call(api.GetAddOnMetadata, M.ADDON, "Version"), "string") or nil
end

function M.Installed() return M.Exists(M.ADDON) end
function M.On() return not M.DB().off end
function M.Choice() return M.DB().choice end
function M.RightVersion() return M.FolderVersion() == M.VERSION end

-- The real OpenMap is here this session or will load: loaded, or enabled for this character.
function M.RealOpenMap()
	if not M.Exists(M.OPENMAP) then return false end
	return M.Loaded(M.OPENMAP) or M.Enabled(M.OPENMAP)
end

-- SpookieUI disabled the folder for this character.
local function DisabledByUs()
	local who = Character()
	return who ~= nil and M.DB().disabledBy[who] == true
end

local function Line(text) pending.lines = pending.lines or {} pending.lines[#pending.lines + 1] = text end
local function VersionLine()
	return ("SpookieUI Map %s doesn't match (needs %s): update both in WowUp, then /reload. Until then the game's plain map shows.")
		:format(tostring(M.FolderVersion() or "?"), M.VERSION)
end

--------------------------------------------------------------------------------
-- The start (SpookieUI's ADDON_LOADED): load or not, and what the login has to say
--------------------------------------------------------------------------------

-- Returns the state: "absent" (no folder), "loaded" (ours runs), "off" (switched off), "openmap" (the real one is
-- used), "ask" (both enabled, no answer yet), "reload" (a change to the addon list waits for a reload), "disabled"
-- (the folder is disabled in the game's addon list by the player), "version" (the folder is not M.VERSION), "failed".
function M.Start()
	pending = {}
	if not M.Installed() then state = "absent" return state end
	local store = M.DB()
	local oursLoaded = M.Loaded(M.ADDON)
	if store.off then
		-- Off: the folder disabled for this character too (its key bindings go from the next login).
		DisableOurs()
		state = oursLoaded and "loaded" or "off"
		return state
	end
	if oursLoaded then state = "loaded" return state end
	local real = M.RealOpenMap()
	if not M.RightVersion() then
		-- (nothing is asked or switched for a folder that would not load: OpenMap, if it is there, stays)
		Line(VersionLine())
		state = real and "openmap" or "version"
		return state
	end
	if real then
		if store.choice == "openmap" then
			DisableOurs()
			state = "openmap"
		elseif store.choice == "ours" then
			-- Chosen before (on another character): OpenMap is running here this session, so ours waits for a reload.
			EnableOurs()
			if SetEnabled(M.OPENMAP, false) then
				pending.reload = "Reload to use SpookieUI Map."
			else
				Line("OpenMap could not be switched off for this character: switch it off in the AddOns list to use SpookieUI's map.")
			end
			state = "reload"
		elseif M.Enabled(M.ADDON) then
			pending.ask = true
			state = "ask"
		elseif DisabledByUs() then
			-- switched off by an earlier answer that is Ask now: on again, and asked at the next login
			EnableOurs()
			state = "openmap"
		else
			state = "openmap" -- ours disabled in the AddOns list by the player: OpenMap is used, nothing to ask
		end
		return state
	end
	if not M.Enabled(M.ADDON) then
		-- The reason SpookieUI switched it off for this character is gone (OpenMap uninstalled or off, the map on again):
		-- on again, used from the next reload. A folder the player disabled in the AddOns list stays as it is.
		if DisabledByUs() and EnableOurs() then
			pending.reload = "Reload to use SpookieUI Map."
			state = "reload"
		else
			state = "disabled"
		end
		return state
	end
	-- (and nothing of OpenMap's may be there already: a copy under another folder name would clash)
	if rawget(_G, "OpenMapAPI") ~= nil or rawget(_G, "OpenMap") ~= nil then state = "openmap" return state end
	local api = AddOns()
	local loaded, reason
	if api.LoadAddOn then
		M.stats.loads = M.stats.loads + 1
		local ok, a, b = pcall(api.LoadAddOn, M.ADDON)
		if ok then loaded, reason = a, b else loaded, reason = false, a end
	end
	if loaded then
		state = "loaded"
	else
		Line(("SpookieUI Map could not be loaded (%s), so the game's own map is used."):format(tostring(Plain(reason) or "unknown")))
		state = "failed"
	end
	return state
end

function M.State() return state end

--------------------------------------------------------------------------------
-- The question (both enabled): a frame of our own in the look and place of Blizzard's popup
--------------------------------------------------------------------------------

local ASK_TOP, ASK_WIDTH, ASK_TEXT_WIDTH, ASK_PAD = -135, 320, 290, 16
local ASK_BUTTON_W, ASK_BUTTON_H, ASK_BUTTON_GAP, ASK_BUTTONS_Y, ASK_BUTTON_MARGIN = 120, 21, 10, 9, 20
local ASK_BORDER, ASK_FILL = "UI-DiamondDialogBox-Border", "UI-DialogBox-Background-Dark"
local ASK_FOLLOW = 0.2 -- seconds between two looks at Blizzard's popups while the question is up
local ASK_SHARE_H, ASK_SHARE_GAP = 24, 6 -- the sharing check's row under the text (0.99.124)
local ask

local function PopupFont(name, plain)
	local font = _G[name]
	return type(font) == "table" and font or plain
end

-- Blizzard's first place, or under the lowest of Blizzard's popups and special popups on screen (numbers read, never an
-- anchor to them).
local function PlaceAsk()
	local y = ASK_TOP
	local top, scale = Plain(UIParent:GetTop(), "number"), Plain(UIParent:GetEffectiveScale(), "number")
	if top and scale and scale > 0 then
		local function Above(popup)
			if type(popup) == "table" and popup.IsShown and Plain(popup:IsShown()) == true then
				local bottom, itsScale = Plain(popup:GetBottom(), "number"), Plain(popup:GetEffectiveScale(), "number")
				if bottom and itsScale then y = math.min(y, bottom * itsScale / scale - top) end
			end
		end
		for i = 1, 4 do Above(_G["StaticPopup" .. i]) end
		-- (0.99.116) and the dialogs StaticPopupSpecial_Show puts in the same slot: Modules/Combat/Helpers.lua's list
		for _, name in ipairs(ns.SpecialPopups or {}) do Above(_G[name]) end
		local screenBottom, height = Plain(UIParent:GetBottom(), "number"), Plain(ask:GetHeight(), "number")
		if screenBottom and height then y = math.max(y, screenBottom - top + height) end
	end
	if ask.y and math.abs(y - ask.y) < 0.01 then return end
	ask.y = y
	ask:ClearAllPoints()
	ask:SetPoint("TOP", UIParent, "TOP", 0, y)
end

-- Both buttons as wide as the wider label + 20 (at least 120), the frame wider when two such buttons need it.
local function LayoutAsk()
	local wide, high = ASK_BUTTON_W, ASK_BUTTON_H
	for _, button in ipairs({ ask.ours, ask.theirs }) do
		local width, height = Plain(button.label:GetStringWidth(), "number"), Plain(button.label:GetStringHeight(), "number")
		if width then wide = math.max(wide, math.ceil(width) + ASK_BUTTON_MARGIN) end
		if height then high = math.max(high, math.ceil(height) + 9) end
	end
	ask.ours:SetSize(wide, high)
	ask.theirs:SetSize(wide, high)
	ask.answers:Layout()
	local width = math.max(ASK_WIDTH, 2 * wide + ASK_BUTTON_GAP + 2 * ASK_PAD)
	ask.text:SetWidth(width - (ASK_WIDTH - ASK_TEXT_WIDTH))
	local textHeight = Plain(ask.text:GetStringHeight(), "number") or 24
	ask:SetSize(width, ASK_PAD + textHeight + ASK_SHARE_GAP + ASK_SHARE_H + ASK_BUTTONS_Y + high + ASK_PAD)
end

local Answer -- below

local function BuildAsk()
	if ask then return end
	ask = CreateFrame("Frame", "SpookieUIMapAsk", UIParent)
	ask:SetFrameStrata("DIALOG")
	ask:SetToplevel(true)
	ask:EnableMouse(true)
	ask:SetWidth(ASK_WIDTH)
	ask:Hide()
	if C_Texture.GetAtlasInfo(ASK_BORDER) and C_Texture.GetAtlasInfo(ASK_FILL) then
		local fill = ask:CreateTexture(nil, "BACKGROUND", nil, -7)
		fill:SetAtlas(ASK_FILL)
		fill:SetPoint("TOPLEFT", 7, -7)
		fill:SetPoint("BOTTOMRIGHT", -7, 7)
		local border = ask:CreateTexture(nil, "BACKGROUND", nil, -4)
		border:SetAtlas(ASK_BORDER)
		border:SetAllPoints()
	else
		CreateFrame("Frame", nil, ask, "DialogBorderTemplate"):SetAllPoints()
	end
	ask.text = ask:CreateFontString(nil, "ARTWORK")
	ask.text:SetFontObject(PopupFont("UserScaledFontGameHighlight", GameFontHighlight))
	ask.text:SetPoint("TOP", 0, -ASK_PAD)
	ask.text:SetWidth(ASK_TEXT_WIDTH)
	ask.text:SetText("OpenMap is installed too. Which map do you want?")
	-- 0.99.124 (the user, 2026-11-15: the map question, a reload notice and then OpenMap's own "..."
	-- window at the next map open were "not a smooth experience"): one step. The sharing choice is a check in this
	-- question (off until ticked: "not on from the start", 2026-11-12), and Use SpookieUI's map reloads at once - the
	-- answer's click is the click the game wants for a reload. SpookieUI Map's bridge writes the answer to OpenMap's
	-- friendsShare and marks its own question answered (data-sources/openmap/files/SpookieUI_Bridge.lua), so OpenMap
	-- never asks again; Share where you are on the Map page changes it later.
	local share = CreateFrame("CheckButton", nil, ask, "UICheckButtonTemplate")
	share:SetSize(ASK_SHARE_H, ASK_SHARE_H)
	share.label = share:CreateFontString(nil, "ARTWORK")
	share.label:SetFontObject(PopupFont("UserScaledFontGameHighlight", GameFontHighlight))
	share.label:SetPoint("LEFT", share, "RIGHT", 2, 0)
	-- It goes with Use SpookieUI's map only (Keep OpenMap leaves OpenMap's own question to ask), so it says so (review
	-- 0.99.125: "Show me on friends' maps" read as if it applied to both answers).
	share.label:SetText("SpookieUI's map: show me to friends")
	share:SetHitRectInsets(0, -(Plain(share.label:GetStringWidth(), "number") or 160) - 4, 0, 0)
	share:SetChecked(false)
	ask.share = share
	-- SpookieUI's own map is the main choice (the user, 2026-11-15; docs/DESIGN.md 4 "Answers"): first, on the left,
	-- in the popup's gold; Keep OpenMap after it in the white (Widgets.Answers' dialog look, as the combat log question).
	ask.answers = ns.Widgets.Answers(ask, { look = "dialog", main = "Use SpookieUI's map", other = "Keep OpenMap",
		gap = ASK_BUTTON_GAP, width = ASK_BUTTON_W, height = ASK_BUTTON_H,
		onMain = Guard(function() Answer("ours", share:GetChecked() and true or false) end), onOther = Guard(function() Answer("openmap") end) })
	ask.answers:SetPoint("TOP", ask.text, "BOTTOM", 0, -(ASK_SHARE_GAP + ASK_SHARE_H + ASK_BUTTONS_Y))
	ask.ours, ask.theirs = ask.answers.main, ask.answers.other
	local follow = Guard(function(self, elapsed)
		self.since = (self.since or 0) + elapsed
		if self.since < ASK_FOLLOW then return end
		self.since = 0
		PlaceAsk()
	end)
	ask:SetScript("OnShow", function(self)
		PlaySound(SOUNDKIT.IG_MAINMENU_OPEN)
		self.since = 0
		self:SetScript("OnUpdate", follow)
	end)
	ask:SetScript("OnHide", function(self)
		PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE)
		self:SetScript("OnUpdate", nil)
	end)
end

function M.Ask()
	BuildAsk()
	M.stats.asks = M.stats.asks + 1
	LayoutAsk()
	-- the check's row centred under the text (its label read after the font is set)
	local labelWidth = Plain(ask.share.label:GetStringWidth(), "number") or 160
	ask.share:ClearAllPoints()
	ask.share:SetPoint("TOPLEFT", ask.text, "BOTTOM", -math.floor((ASK_SHARE_H + 2 + labelWidth) / 2), -ASK_SHARE_GAP)
	ask.y = nil
	PlaceAsk()
	ask:Show()
	return ask
end

local function HideAsk() if ask and ask:IsShown() then ask:Hide() end end

-- A change to the addon list takes effect at the next login: a notice whose Reload button reloads now (a click of the
-- player's: the game allows the reload only then), or Later. Not Setup.AskReload: that one is owed until the reload,
-- for writes that must not wait (action slots).
local function OfferReload(text)
	if ns.Setup and ns.Setup.Notice then
		ns.Setup.Notice({ title = "SpookieUI Map", text = text, button = "Reload", reload = true, other = "Later",
			onButton = function() ReloadUI() end })
	else
		ns.Print(text)
	end
end

-- "ours" / "openmap" / anything else (Ask): kept for the account, the addon list changed for this character. now: the
-- question's own answer (a click): a reload it needs happens at once instead of a notice.
function M.SetChoice(choice, now)
	HideAsk()
	local store = M.DB()
	if choice ~= "ours" and choice ~= "openmap" then
		-- Ask: the folder back on where an earlier answer switched it off, so both are on and the next login asks.
		store.choice = nil
		if not store.off and DisabledByUs() then EnableOurs() end
		return
	end
	if choice == "ours" and M.Installed() and not M.RightVersion() then
		ns.Print(VersionLine())
		return
	end
	store.choice = choice
	if choice == "ours" then
		store.off = nil
		EnableOurs()
		if M.Exists(M.OPENMAP) and M.Enabled(M.OPENMAP) and not SetEnabled(M.OPENMAP, false) then
			ns.Print("OpenMap could not be switched off for this character: switch it off in the AddOns list to use SpookieUI's map.")
			return
		end
		if M.Loaded(M.OPENMAP) or not M.Loaded(M.ADDON) then
			if now then M.stats.reloads = (M.stats.reloads or 0) + 1 M.Reload() else OfferReload("Reload to use SpookieUI Map.") end
		end
	else
		DisableOurs()
		if M.Exists(M.OPENMAP) and not M.Enabled(M.OPENMAP) then SetEnabled(M.OPENMAP, true) end
		if M.Loaded(M.ADDON) or (M.Exists(M.OPENMAP) and not M.Loaded(M.OPENMAP)) then
			if now then M.stats.reloads = (M.stats.reloads or 0) + 1 M.Reload() else OfferReload("Reload to use OpenMap.") end
		else
			ns.Print("SpookieUI Map is off: OpenMap is used. Change it under " .. M.WHERE .. ".")
		end
	end
end

-- The question's answer. share (Use SpookieUI's map only): the sharing check, kept for SpookieUI Map's bridge to write
-- at its next start (SpookieUIDB.mapCompanion.share; taken once there).
function Answer(choice, share)
	if choice == "ours" and share ~= nil then local store = M.DB() store.share = share and true or false end
	-- (0.99.195: the reload notice, whose Reload is the secure /reload. Until then the answer reloaded at once, and
	-- Forever blocked that ReloadUI from our click - report 20261123-020740: "...")
	M.SetChoice(choice, false)
end

-- The reload (a function of its own so docs/harness/mappolish.lua can stand in for it).
function M.Reload() ReloadUI() end

-- The options row: on / off. Off disables the folder for this character; a change offers a reload.
function M.SetOn(on)
	HideAsk()
	local store = M.DB()
	store.off = (not on) and true or nil
	if on then
		local real = M.RealOpenMap()
		if real and store.choice == "openmap" then return end -- OpenMap stays the map, as answered
		EnableOurs()
		if real and store.choice == "ours" then SetEnabled(M.OPENMAP, false) end
		if not M.Loaded(M.ADDON) and M.RightVersion() and not (real and store.choice == nil) then
			OfferReload("Reload to use SpookieUI Map.")
		end
	else
		DisableOurs()
		if M.Loaded(M.ADDON) then
			OfferReload("Reload for the game's own map.")
		end
	end
end

-- The map window (2026-12-16, MapSurface.lua's one switch): the own view, or the old way with a window that can be moved
-- and sized. A change takes a reload.
function M.Movable() return not ns.MapSurface.OwnFrameOn() end
function M.SetMovable(on)
	if M.Movable() == (on and true or false) then return end
	ns.MapSurface.SetOwnFrame(not on)
	if M.Loaded(M.ADDON) then OfferReload(on and "Reload for a map window you can move." or "Reload for the safe map window.") end
end

-- What the options row says beside the choice.
function M.Status()
	if not M.Installed() then return "Not installed" end
	if M.Loaded(M.ADDON) then return M.On() and "In use" or "Off after a reload" end
	if not M.On() then return nil end
	if not M.RightVersion() then return ("Version %s, needs %s"):format(tostring(M.FolderVersion() or "?"), M.VERSION) end
	if M.RealOpenMap() and M.Choice() ~= "ours" then return "OpenMap is used" end
	if not M.Enabled(M.ADDON) then return DisabledByUs() and "On after a reload" or "Switched off in the AddOns list" end
	return "On after a reload"
end

--------------------------------------------------------------------------------
-- The login: the question, the reload notice, the chat lines the start kept
--------------------------------------------------------------------------------

function M.Login()
	if state == "loaded" and ns.Nav and ns.Nav.MapSettings then ns.Nav.MapSettings.Login() end
	local due = pending
	pending = {}
	for _, text in ipairs(due.lines or {}) do ns.Print(text) end
	if due.reload then OfferReload(due.reload) end
	-- (after the setup window, 0.99.194: one first-login ask at a time)
	if due.ask then
		if ns.Setup and ns.Setup.AfterSetup then ns.Setup.AfterSetup(M.Ask) else M.Ask() end
	end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", Guard(function(self, event, name)
	if event == "ADDON_LOADED" then
		if name ~= addonName then return end
		self:UnregisterEvent("ADDON_LOADED")
		M.Start()
		-- (0.99.116: with the map loaded, its rows on the Map page and SpookieUI's merged settings, Modules/Guide/MapSettings.lua)
		if pending.ask or pending.reload or pending.lines or state == "loaded" then self:RegisterEvent("PLAYER_LOGIN") end
	elseif event == "PLAYER_LOGIN" then
		self:UnregisterEvent("PLAYER_LOGIN")
		M.Login()
	end
end))
