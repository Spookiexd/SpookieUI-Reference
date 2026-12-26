-- Two BigWigs on one character (2026-12-18; neutral words: the other copy may be SpookieUI's own older one,
-- named BigWigs by the packages of 0.99.536-0.99.560, as well as a friend's own): SpookieUI ships its own BigWigs under its own folder names
-- (SpookieUI_BigWigs*, docs/tools/bigwigs_spookie.py) so a CurseForge or WowUp update of the public BigWigs never
-- writes over it. A friend who still has the public BigWigs on gets both: ours stands down at load (its StandDown.lua
-- sets SpookieUI_BigWigsStoodDown) and this asks which to keep - like SpookieUI Map's question beside OpenMap (the user:
-- "...").
--   * the question: our own window in Blizzard's dialog look (no StaticPopup: memory staticpopup-taints-shown-dialogs),
--     SpookieUI's as the main answer first (memory dialog-primary-first), after the setup window and the map's question
--   * the answer is kept for the account (SpookieUIDB.bigWigsChoice): another character with both on gets it without a
--     question, only the reload notice; the other BigWigs is switched off for that character (its base addon only:
--     the rest of it needs the base to load), ours back on for "ours"
--   * a public folder named BigWigs from SpookieUI's own older packages (0.99.536-0.99.560 shipped those names) is the
--     same case: "ours" switches it off
--   * /spookie bigwigs asks again (the stored answer goes)
-- Nothing happens while only one of the two is on.
-- Capping too (2026-12-18, the user: "..."): SpookieUI
-- ships it as SpookieUI_Capping beside its BigWigs, standing down the same way (SpookieUI_CappingStoodDown). One
-- question names what is doubled ("BigWigs", "Capping" or both); the one answer is for both pairs.
-- DBM too (2026-12-18, the user: "..."): DBM beside our BigWigs is two boss warning addons. The
-- question lists each doubled kind with both names, says what each answer does and marks SpookieUI's as recommended.
-- Each pair keeps its answer under its own key (a BigWigs answer never switches DBM off without a question).
local _, ns = ...

local Guard = ns.Guard("bigwigs ask")
local Plain = ns.Plain

local BA = {}
ns.BigWigsAsk = BA

-- each pair: ours, the public one, the name the question says
-- (what: the kind; mine: what SpookieUI's own is called; key: where the answer is kept)
local PAIRS = {
	{ ours = "SpookieUI_BigWigs", public = "BigWigs", name = "BigWigs", what = "boss warnings", mine = "BigWigs", key = "bigWigsChoice" },
	{ ours = "SpookieUI_BigWigs", public = "DBM-Core", name = "DBM", what = "boss warnings", mine = "BigWigs", key = "dbmChoice" },
	{ ours = "SpookieUI_Capping", public = "Capping", name = "Capping", what = "battleground timers", mine = "Capping", key = "bigWigsChoice" },
}
BA.PAIRS = PAIRS
local ASK_TOP, ASK_WIDTH, ASK_TEXT_WIDTH, ASK_PAD = -135, 340, 310, 16
local ASK_BUTTON_W, ASK_BUTTON_H, ASK_BUTTON_GAP, ASK_BUTTONS_Y, ASK_BUTTON_MARGIN = 120, 21, 10, 12, 20
local ASK_BORDER, ASK_FILL = "UI-DiamondDialogBox-Border", "UI-DialogBox-Background-Dark"
BA.stats = { asks = 0, applied = 0 }

local ask

local function Character() return Plain(UnitGUID and UnitGUID("player"), "string") end
local function API() return C_AddOns or {} end
function BA.Exists(name) local api = API() return api.DoesAddOnExist and ns.Call(api.DoesAddOnExist, name) == true or false end
function BA.Enabled(name)
	local api, who = API(), Character()
	if not (api.GetAddOnEnableState and who) then return false end
	local value = Plain(ns.Call(api.GetAddOnEnableState, name, who), "number")
	return value ~= nil and value > 0
end
local function SetEnabled(name, on)
	local api, who = API(), Character()
	local fn = on and api.EnableAddOn or api.DisableAddOn
	if not (fn and who) then return false end
	ns.Call(fn, name, who)
	if api.SaveAddOns then ns.Call(api.SaveAddOns) end
	return BA.Enabled(name) == on
end

-- The pairs with both here and on for this character.
function BA.Doubled()
	local out = {}
	for _, pair in ipairs(PAIRS) do
		if BA.Exists(pair.ours) and BA.Exists(pair.public) and BA.Enabled(pair.ours) and BA.Enabled(pair.public) then out[#out + 1] = pair end
	end
	return out
end
function BA.Both() return #BA.Doubled() > 0 end

-- "BigWigs", "BigWigs and Capping", "BigWigs, DBM and Capping"
-- (field: which of the pair's words, "name" unless said; a word two pairs share is said once)
local function Names(pairs, field)
	local names, seen = {}, {}
	for _, pair in ipairs(pairs) do
		local word = pair[field or "name"]
		if not seen[word] then
			seen[word] = true
			names[#names + 1] = word
		end
	end
	if #names <= 2 then return table.concat(names, " and ") end
	return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
end
BA.Names = Names
-- The two sides in words: "SpookieUI's BigWigs and Capping"; "the other BigWigs and Capping", or "DBM" when only that
-- is doubled (it has no namesake to tell it from).
local function Mine(pairs) return "SpookieUI's " .. Names(pairs, "mine") end
local function OnlyDBM(pairs) return #pairs == 1 and pairs[1].name ~= pairs[1].mine end
local function Others(pairs) return (OnlyDBM(pairs) and "" or "the other ") .. Names(pairs) end
local function KeepOthers(pairs)
	if OnlyDBM(pairs) then return "Keep " .. pairs[1].name end
	return #pairs > 1 and "Keep the others" or "Keep the other"
end

local function Store()
	if type(SpookieUIDB) ~= "table" then return {} end
	return SpookieUIDB
end

local function OfferReload(text)
	if ns.Setup and ns.Setup.Notice then
		ns.Setup.Notice({ title = "SpookieUI", text = text, button = "Reload", reload = true, other = "Later",
			onButton = function() ReloadUI() end })
	else
		ns.Print(text)
	end
end

-- Switch the other one off for this character and offer the reload. choice: "ours" / "public".
function BA.Apply(choice, doubled)
	if choice ~= "ours" and choice ~= "public" then return end
	doubled = doubled or BA.Doubled()
	if #doubled == 0 then return end
	local ok = true
	for _, pair in ipairs(doubled) do
		if choice == "ours" then
			SetEnabled(pair.ours, true)
			ok = SetEnabled(pair.public, false) and ok
		else
			SetEnabled(pair.public, true)
			ok = SetEnabled(pair.ours, false) and ok
		end
	end
	BA.stats.applied = BA.stats.applied + 1
	local names = Names(doubled)
	if not ok then
		ns.Print(names .. " could not be switched off for this character: switch one copy off in the AddOns list.")
		return
	end
	OfferReload("Reload to turn off " .. (choice == "ours" and Others(doubled) or Mine(doubled)) .. ".")
end

local asked = {} -- the pairs the question shown is about
local function Answer(choice)
	if ask then ask:Hide() end
	for _, pair in ipairs(asked) do Store()[pair.key] = choice end
	BA.Apply(choice, asked)
end

-- The doubled pairs split by whether the account has answered for them.
function BA.Split()
	local answered, open = {}, {}
	for _, pair in ipairs(BA.Doubled()) do
		local choice = Store()[pair.key]
		if choice == "ours" or choice == "public" then
			answered[choice] = answered[choice] or {}
			table.insert(answered[choice], pair)
		else
			open[#open + 1] = pair
		end
	end
	return answered, open
end

-- Blizzard's first popup place, or under the lowest of Blizzard's popups on screen (numbers read, never an anchor to
-- them) - as SpookieUI Map's question (Modules/Guide/MapCompanion.lua PlaceAsk); looked at again while it is up.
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
		for _, name in ipairs(ns.SpecialPopups or {}) do Above(_G[name]) end
	end
	if ask.y and math.abs(y - ask.y) < 0.01 then return end
	ask.y = y
	ask:ClearAllPoints()
	ask:SetPoint("TOP", UIParent, "TOP", 0, y)
end

local function Build()
	if ask then return ask end
	ask = CreateFrame("Frame", "SpookieUIBigWigsAsk", UIParent)
	ask:SetFrameStrata("DIALOG")
	ask:SetToplevel(true)
	ask:EnableMouse(true)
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
	ask.text = ask:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	ask.text:SetPoint("TOP", 0, -ASK_PAD)
	ask.text:SetWidth(ASK_TEXT_WIDTH)
	-- SpookieUI's as the main answer: first, gold (Widgets.Answers' dialog look, as the map's question)
	ask.answers = ns.Widgets.Answers(ask, { look = "dialog", main = "Keep SpookieUI's", other = "Keep the others",
		gap = ASK_BUTTON_GAP, width = ASK_BUTTON_W, height = ASK_BUTTON_H,
		onMain = Guard(function() Answer("ours") end), onOther = Guard(function() Answer("public") end) })
	ask.answers:SetPoint("TOP", ask.text, "BOTTOM", 0, -ASK_BUTTONS_Y)
	local follow = Guard(function(self, elapsed)
		self.since = (self.since or 0) + elapsed
		if self.since < 0.2 then return end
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
	return ask
end

-- The question's words: what is wrong, the question, then each button's own name over what it does (SpookieUI's
-- recommended). Short since 2026-12-20 (the user: "...").
function BA.Text(pairs)
	local kinds = Names(pairs, "what")
	return table.concat({
		kinds:sub(1, 1):upper() .. kinds:sub(2) .. " show twice.",
		"Which do you want to keep?",
		"",
		"|cffffd100Keep SpookieUI's|r (recommended)",
		"Already set up for you.\nTurns off " .. Others(pairs) .. ".",
		"",
		"|cffffd100" .. KeepOthers(pairs) .. "|r",
		"Turns off " .. Mine(pairs) .. ".",
	}, "\n")
end

function BA.Ask(pairs)
	Build()
	asked = pairs or BA.Doubled()
	ask.text:SetText(BA.Text(asked))
	ask.answers:Set("Keep SpookieUI's", KeepOthers(asked))
	BA.stats.asks = BA.stats.asks + 1
	local wide = ASK_BUTTON_W
	for _, button in ipairs({ ask.answers.main, ask.answers.other }) do
		local width = button.label and Plain(button.label:GetStringWidth(), "number")
		if width then wide = math.max(wide, math.ceil(width) + ASK_BUTTON_MARGIN) end
	end
	ask.answers.main:SetWidth(wide)
	ask.answers.other:SetWidth(wide)
	ask.answers:Layout()
	local width = math.max(ASK_WIDTH, 2 * wide + ASK_BUTTON_GAP + 2 * ASK_PAD)
	ask.text:SetWidth(width - (ASK_WIDTH - ASK_TEXT_WIDTH))
	local textHeight = Plain(ask.text:GetStringHeight(), "number") or 24
	ask:SetSize(width, ASK_PAD + textHeight + ASK_BUTTONS_Y + ASK_BUTTON_H + ASK_PAD)
	ask.y = nil
	PlaceAsk()
	ask:Show()
	return ask
end
function BA.Frame() return ask end

-- At login: nothing while only one is on; the account's answer applied without a question; else the question, after
-- the setup window and the map's question.
local function Check()
	if not BA.Both() then return end
	local answered, open = BA.Split()
	for choice, pairs in pairs(answered) do BA.Apply(choice, pairs) end
	if #open == 0 then return end
	local function Later()
		local mapAsk = rawget(_G, "SpookieUIMapAsk")
		if mapAsk and mapAsk:IsShown() then C_Timer.After(2, Guard(Later)) return end
		local _, still = BA.Split()
		if #still > 0 then BA.Ask(still) end
	end
	if ns.Setup and ns.Setup.AfterSetup then ns.Setup.AfterSetup(function() C_Timer.After(3, Guard(Later)) end)
	else C_Timer.After(5, Guard(Later)) end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", Guard(function()
	events:UnregisterAllEvents()
	C_Timer.After(2, Guard(Check))
end))

ns.Slash.Register("bigwigs", function()
	Store().bigWigsChoice, Store().dbmChoice = nil, nil
	if BA.Both() then BA.Ask() else ns.Print("Nothing is on twice: one boss warning addon and one battleground timer at most.") end
end, "ask again which boss warnings and battleground timers to keep when two are on", "")
