-- Preview strip for the Unit frames and Buffs and debuffs pages: the player, pet, target and target-of-target frames,
-- restyled by the settings the way the real frames are, plus sample aura rows laid out the way the Buffs and debuffs
-- settings lay the real ones out. Everything drawn here is ours, so every change shows the moment it is made.
--
-- The frames' layout is Blizzard's own, read from the live frames (PlayerFrame, PetFrame, TargetFrame,
-- TargetFrameToT) whenever the preview is drawn: each piece takes the live piece's atlas, size and points, with every
-- point's relative region swapped for our piece in its place. No number is copied by hand, so when Blizzard moves the
-- name, the bars or the strip (build 70425, 2026-10-16) the preview moves with it. Where we moved a live piece (a
-- name offset, a shrunk portrait) the preview reads Blizzard's own place (Modules/UnitFrames/UnitFrames.lua
-- ns.UnitFrameLook) and adds the settings itself. Bars, portraits and the name box are painted by the same code that
-- paints the live ones. One exception: the target's and the focus's health bar area is set, not read (TARGETED below),
-- because Blizzard moves it only once a unit has been shown on the frame.
--
-- The sample auras live: their times count down, the sweep runs, and their number rises and falls (one added or
-- dropped every second, between 2 and a few past the per-row cap) so the growth direction and the wrap show.
-- Test mode keeps every row full instead: 16 debuffs, 12 buffs and 4 target-of-target debuffs.
-- A static strip (the Unit frames page, Build(strip, { static = true })) shows one still row of each and never
-- moves: the frames are the subject there, and a second row of auras would run past the strip's edge.
--
-- Test mode's stand-ins (menu v3, plan 2026-10-19 Task 9; nothing of them is built before the first use):
--   * Frames (P.SetStandIns, the Unit frames page's strip only: Build's standIns option): a focus frame (Zul'ka, a
--     shaman) and two party frames (Brokk, a warrior; Liandra, a mage) between your frame and the target's, read from
--     the live FocusFrame and PartyFrame.MemberFrame1 as the others are. The focus is drawn at Blizzard's small focus
--     size (TargetFrame.lua SMALL_FOCUS_SCALE 0.75) so the three fit the 200-high strip. Their health and power, and the
--     target's, change every STAND_IN_STEP seconds through one ticker (cancelled by P.SetStandIns(false)); their
--     numbers follow Status text as yours do. The party frames are Blizzard's (SpookieUI does not restyle them): the
--     game's art, font and numbers.
--   * Auras (P.SetTestMode, the auras page's strip): your own buffs in a row over your frame, with the time under each
--     as the game's buff frame writes it while Buff durations is on, in the Player section's font.

local _, ns = ...

local Style = ns.Style
local Look = ns.UnitFrameLook -- UnitFrames.lua loads first (SpookieUI.toc)
local P = {}
ns.UnitFramePreview = P

P.testMode = false

local ICONS = "Interface\\Icons\\"
-- Classic spells, so the icon is whatever the client has for that spell; the file is the fallback.
local DEBUFFS = {
	{ 1978, "Ability_Hunter_SerpentSting" }, { 8056, "Spell_Frost_FrostShock" }, { 589, "Spell_Shadow_ShadowWordPain" },
	{ 172, "Spell_Shadow_AbominationExplosion" }, { 348, "Spell_Fire_Immolation" }, { 7386, "Ability_Warrior_Sunder" },
	{ 980, "Spell_Shadow_CurseOfSargeras" }, { 772, "Ability_Gouge" }, { 1715, "Ability_ShockWave" },
	{ 122, "Spell_Frost_FrostNova" }, { 5782, "Spell_Shadow_Possession" }, { 339, "Spell_Nature_StrangleVines" },
	{ 1130, "Ability_Hunter_SniperShot" }, { 5116, "Spell_Frost_Stun" }, { 2974, "Ability_Rogue_Trip" },
	{ 2818, "Ability_Rogue_DualWeild" },
}
local BUFFS = {
	{ 1126, "Spell_Nature_Regeneration" }, { 1243, "Spell_Holy_WordFortitude" }, { 467, "Spell_Nature_Thorns" },
	{ 139, "Spell_Holy_Renew" }, { 14752, "Spell_Holy_DivineSpirit" }, { 6117, "Spell_Magic_MageArmor" },
	{ 19740, "Spell_Holy_FistOfJustice" }, { 324, "Spell_Nature_LightningShield" }, { 168, "Spell_Frost_FrostArmor02" },
	{ 17, "Spell_Holy_PowerWordShield" }, { 774, "Spell_Nature_Rejuvenation" }, { 6673, "Ability_Warrior_BattleShout" },
}
local STACKS = { [2] = 3, [7] = 5, [11] = 2, [14] = 4 } -- by sample index
-- Blizzard's DebuffTypeColor: magic, curse, disease, poison; the fifth sample has no type.
local DISPEL_COLOURS = { { 0.2, 0.6, 1 }, { 0.6, 0, 1 }, { 0.6, 0.4, 0 }, { 0, 0.6, 0 }, false }
local ROW_MAX = { debuffs = 16, buffs = 12, tot = 4 }
local STATIC_COUNT = { debuffs = 4, buffs = 4, tot = 2 }
local WAVE_PERIOD = 1 -- seconds between one aura added or dropped
-- The look with Enhance the unit frames off: Blizzard's art, as it is.
local BLIZZARD_LOOK = { healthTexture = Look.UNCHANGED, healthBrightness = 0, healthSaturation = 0 }

local function Settings()
	return ns.GetDB("unitFrames") or {}, ns.GetDB("auras") or {}
end

local function Safe(fn, ...)
	local ok, value = pcall(fn, ...)
	if ok and value ~= nil and not (issecretvalue and issecretvalue(value)) then return value end
end

local function SpellIcon(sample)
	local texture = C_Spell and C_Spell.GetSpellTexture and Safe(C_Spell.GetSpellTexture, sample[1])
	return texture or (ICONS .. sample[2])
end

--------------------------------------------------------------------------------
-- The live frames' pieces: where each preview piece reads its atlas, size and points
--
-- A path is parent keys from the live frame; a first key the frame lacks is a global (PlayerName, PetFrameManaBar).
-- containers: the live frames that cover the whole unit frame (setAllPoints in Blizzard's XML), all our frame.
--------------------------------------------------------------------------------

local PLAYER_MAIN = "PlayerFrameContent.PlayerFrameContentMain."
local TARGET_MAIN = "TargetFrameContent.TargetFrameContentMain."
local TARGET_CONTEXT = "TargetFrameContent.TargetFrameContentContextual."
-- Blizzard's skull for a unit too high to tell (Mainline/TargetFrame.xml HighLevelTexture), when the live one cannot be read
local SKULL_ATLAS = "UI-HUD-UnitFrame-Target-HighLevelTarget_Icon"

local LIVE = {
	player = { frame = "PlayerFrame",
		containers = { "PlayerFrameContainer", "PlayerFrameContent", PLAYER_MAIN:sub(1, -2), PLAYER_MAIN .. "ManaBarArea" },
		art = "PlayerFrameContainer.FrameTexture", portrait = "PlayerFrameContainer.PlayerPortrait",
		portraitMask = "PlayerFrameContainer.PlayerPortraitMask", name = "PlayerName",
		healthBox = PLAYER_MAIN .. "HealthBarsContainer", health = PLAYER_MAIN .. "HealthBarsContainer.HealthBar",
		healthMask = PLAYER_MAIN .. "HealthBarsContainer.HealthBarMask",
		mana = PLAYER_MAIN .. "ManaBarArea.ManaBar", manaMask = PLAYER_MAIN .. "ManaBarArea.ManaBar.ManaBarMask",
		levelCircle = PLAYER_MAIN .. "LevelBackgroundCircle", level = "PlayerLevelText" },
	pet = { frame = "PetFrame", containers = {},
		art = "PetFrameTexture", portrait = "PetPortrait", portraitMask = "PortraitMask", name = "PetName",
		health = "PetFrameHealthBar", healthMask = "PetFrameHealthBarMask", mana = "PetFrameManaBar", manaMask = "PetFrameManaBarMask" },
	target = { frame = "TargetFrame",
		containers = { "TargetFrameContainer", "TargetFrameContent", TARGET_MAIN:sub(1, -2) },
		art = "TargetFrameContainer.FrameTexture", portrait = "TargetFrameContainer.Portrait",
		portraitMask = "TargetFrameContainer.PortraitMask", strip = TARGET_MAIN .. "ReputationColor", name = TARGET_MAIN .. "Name",
		healthBox = TARGET_MAIN .. "HealthBarsContainer", health = TARGET_MAIN .. "HealthBarsContainer.HealthBar",
		healthMask = TARGET_MAIN .. "HealthBarsContainer.HealthBarMask",
		mana = TARGET_MAIN .. "ManaBar", manaMask = TARGET_MAIN .. "ManaBar.ManaBarMask",
		levelCircle = TARGET_MAIN .. "LevelBackgroundCircle", level = TARGET_MAIN .. "LevelText",
		skull = TARGET_CONTEXT .. "HighLevelTexture" },
	tot = { frame = "TargetFrameToT", containers = {},
		art = "FrameTexture", portrait = "Portrait", portraitMask = "PortraitMask", name = "Name",
		health = "HealthBar", healthMask = "HealthBar.HealthBarMask", mana = "ManaBar", manaMask = "ManaBar.ManaBarMask" },
	-- Test mode's stand-ins. A party member is one of PartyFrame's pooled frames, keyed MemberFrame1-4 by
	-- PartyFrame:InitializePartyMemberFrames (Shared/PartyFrame.lua SetParentKey; template Mainline/PartyFrameTemplates.xml:
	-- its bar texts are CenterText / LeftText / RightText, and it has no name box of ours). The health bar's texts and
	-- mask are the HealthBarContainer's, not the bar's (the XML closes HealthBar first; PartyMemberFrame.lua SetBarText
	-- and AddMaskTexture take self.HealthBarContainer.CenterText / .HealthBarMask): healthTexts names where they are.
	party = { frame = "PartyFrame.MemberFrame1", containers = {}, noNameBox = true,
		art = "Texture", portrait = "Portrait", portraitMask = "PortraitMask", name = "Name",
		healthBox = "HealthBarContainer", health = "HealthBarContainer.HealthBar", healthMask = "HealthBarContainer.HealthBarMask",
		healthTexts = "healthBox",
		mana = "ManaBar", manaMask = "ManaBar.ManaBarMask", texts = { center = "CenterText", left = "LeftText", right = "RightText" } },
}
-- The focus frame is the target's template (TargetFrame.xml): the target's pieces on FocusFrame.
LIVE.focus = {}
for key, value in pairs(LIVE.target) do LIVE.focus[key] = value end
LIVE.focus.frame = "FocusFrame"
-- The target's and the focus's health bar area where Blizzard puts it once a unit has been shown on the frame:
-- Camelot/TargetFrame.lua UpdateHealthBarVisuals (this client loads Camelot's TargetFrame.lua over Mainline's,
-- Blizzard_UnitFrame.toc), called from CheckClassification on every target and focus change: the area 126 x 15 with
-- its BOTTOMRIGHT on the container's LEFT +147,-9, the bar on it at TOPLEFT 0,3, the bar's mask at TOPLEFT -1,9.
-- Until then the live frame keeps its XML place (Mainline/TargetFrame.xml: 126 x 20 at +148,+2, the bar at 0,0, the
-- mask at -1,6), 13 higher: read after a login with no target yet, it put the preview's bars up under the name, the
-- name on the bar and an empty band over the bars (0.98.9, the page's target and the Health bar colors window). So
-- these three are set here; everything else is still read from the live frame. rel: "frame" (ours, standing for
-- Blizzard's TargetFrameContainer) or "healthBox" (our area).
local TARGETED = {
	healthBox = { size = { 126, 15 }, point = { "BOTTOMRIGHT", "frame", "LEFT", 147, -9 } },
	health = { point = { "TOPLEFT", "healthBox", "TOPLEFT", 0, 3 } },
	healthMask = { point = { "TOPLEFT", "healthBox", "TOPLEFT", -1, 9 } },
}
local TARGETED_KINDS = { target = true, focus = true }
local BAR_TEXTS = { center = "TextString", left = "LeftText", right = "RightText" }
-- Blizzard's XML places for those texts on their bar (TargetFrame.xml, PlayerFrame.xml: LEFT 2, RIGHT -5, the centre)
local TEXT_POINTS = { center = { "CENTER", 0 }, left = { "LEFT", 2 }, right = { "RIGHT", -5 } }
-- Each of those texts as the settings name it (UnitFrames.lua STATUS_TEXTS: left Percent, right Value, center Single)
local TEXT_IDS = {}
for _, text in ipairs(Look.STATUS_TEXTS) do TEXT_IDS[text.mock] = text.id end

-- The settings' name of a frame's bar ("targetPower"); nil for the target of target, which has no numbers of its own
-- to set, and for a party member (Blizzard's).
local function PartOf(kind, bar)
	if kind == "player" or kind == "pet" or kind == "target" or kind == "focus" then return kind .. (bar == "health" and "Health" or "Power") end
end

local function Resolve(root, path)
	local node
	for key in path:gmatch("[^.]+") do
		if node == nil then node = rawget(root, key) or root[key] or _G[key] else node = node[key] end
		if type(node) ~= "table" then return end
	end
	return node
end

-- region's points onto ours: every relative region swapped by map (one it lacks: nothing is placed). first: the
-- point to use instead of the live first one (Blizzard's own, where ours has moved the live piece).
local function CopyPlace(live, mock, map, first)
	local okN, n = pcall(live.GetNumPoints, live)
	if not (okN and ns.Plain(n, "number") and n > 0) then return false end
	local points = {}
	for i = 1, n do
		local point, rel, relPoint, x, y
		if i == 1 and first then
			point, rel, relPoint, x, y = first[1], first[2], first[3], first[4], first[5]
		else
			local ok
			ok, point, rel, relPoint, x, y = pcall(live.GetPoint, live, i)
			if not ok then return false end
		end
		if not (ns.Plain(point, "string") and ns.Plain(x, "number") and ns.Plain(y, "number") and ns.IsPlain(rel)) then return false end
		local to = map[rel]
		if not to then return false end
		points[i] = { point, to, relPoint or point, x, y }
	end
	mock:ClearAllPoints()
	for _, p in ipairs(points) do mock:SetPoint(p[1], p[2], p[3], p[4], p[5]) end
	return true
end

local function CopySize(live, mock)
	local ok, w, h = pcall(live.GetSize, live)
	if ok and ns.Plain(w, "number") and ns.Plain(h, "number") and w > 0 and h > 0 then mock:SetSize(w, h) end
end

-- A piece of frame (target or focus) at its TARGETED place (and size, where one is given).
local function PlaceTargeted(frame, mock, place)
	local p = place.point
	mock:ClearAllPoints()
	mock:SetPoint(p[1], p[2] == "healthBox" and frame.healthBox or frame, p[3], p[4], p[5])
	if place.size then mock:SetSize(place.size[1], place.size[2]) end
end

local function CopyAtlas(live, mock)
	local ok, atlas = pcall(live.GetAtlas, live)
	if ok and type(atlas) == "string" and atlas ~= "" then mock:SetAtlas(atlas) end
end

-- withFont: the live text's font object too (the level; never a name or a status text, whose live font is ours).
local function CopyText(live, mock, withFont)
	local okF, font = pcall(live.GetFontObject, live)
	if withFont and okF and type(font) == "table" then mock:SetFontObject(font) end
	local okH, h = pcall(live.GetJustifyH, live)
	if okH and type(h) == "string" then mock:SetJustifyH(h) end
	local okV, v = pcall(live.GetJustifyV, live)
	if okV and type(v) == "string" then mock:SetJustifyV(v) end
end

--------------------------------------------------------------------------------
-- Our frames: the pieces, placed by Layout from the live ones
--------------------------------------------------------------------------------

local function Bar(parent)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(1)
	bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
	bar.mask = bar:CreateMaskTexture()
	bar:GetStatusBarTexture():AddMaskTexture(bar.mask)
	for key in pairs(BAR_TEXTS) do bar[key] = bar:CreateFontString(nil, "OVERLAY", "TextStatusBarText") end
	return bar
end

local function BuildFrame(parent, kind)
	local spec = LIVE[kind]
	local frame = CreateFrame("Frame", nil, parent)
	frame.kind = kind
	-- the portrait over a dark disc, both under the portrait's mask; the portrait hangs on the disc's centre, so a
	-- zoomed-out one shrinks in place
	frame.backdrop = Look.Disc(frame, "BACKGROUND", 0)
	frame.portrait = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
	frame.portrait:SetPoint("CENTER", frame.backdrop, "CENTER")
	frame.portraitMask = frame:CreateMaskTexture()
	frame.portrait:AddMaskTexture(frame.portraitMask)
	frame.backdrop:AddMaskTexture(frame.portraitMask)
	frame.art = frame:CreateTexture(nil, "BACKGROUND", nil, 2)
	if spec.healthBox then frame.healthBox = CreateFrame("Frame", nil, frame) end
	frame.health = Bar(frame)
	frame.mana = Bar(frame)
	-- The strip, the name and the level live in a frame over the bars, as Blizzard's content frame sits over its
	-- container (live 2026-09-23: "both strips draw over their art, frame level 3 over 2").
	frame.content = CreateFrame("Frame", nil, frame)
	frame.content:SetAllPoints()
	frame.content:SetFrameLevel(frame:GetFrameLevel() + 3)
	if spec.strip then frame.strip = frame.content:CreateTexture(nil, "BACKGROUND", nil, 3) end
	frame.name = frame.content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	if spec.levelCircle then
		frame.levelCircle = frame.content:CreateTexture(nil, "OVERLAY", nil, 4)
		frame.level = frame.content:CreateFontString(nil, "OVERLAY", "WhiteLargeNumberFont")
	end
	-- Blizzard's skull in place of the number (a unit too high to tell): Layout copies the live one's atlas, size and
	-- place (Camelot: centred on the level circle); this atlas and the centre stand in until it can be read.
	if spec.skull then
		frame.skull = frame.content:CreateTexture(nil, "OVERLAY", nil, 5)
		frame.skull:SetAtlas(SKULL_ATLAS, true)
		frame.skull:SetPoint("CENTER", frame.levelCircle or frame.content, "CENTER")
		frame.skull:Hide()
	end
	-- the name box's fill, as the live one is filled (UnitFrames.lua NameBox): over the art, under the name
	if spec.healthBox and not spec.noNameBox then frame.nameBox = Look.NameBox(frame, frame.healthBox, kind) end
	return frame
end

-- Every piece from the live frame: size, atlas, points. Done on each draw (cheap), so the preview follows Blizzard.
-- dx, dy: the name offsets, on Blizzard's own place of the name; uf: the unit frames' settings while they are on.
local function Layout(frame, dx, dy, uf)
	local spec = LIVE[frame.kind]
	local root = Resolve(_G, spec.frame)
	if type(root) ~= "table" or root:IsForbidden() then return end
	local texts = spec.texts or BAR_TEXTS
	CopySize(root, frame)
	local live = {}
	for _, key in ipairs({ "art", "portrait", "portraitMask", "name", "strip", "healthBox", "health", "healthMask", "mana", "manaMask", "levelCircle", "level", "skull" }) do
		if spec[key] then live[key] = Resolve(root, spec[key]) end
	end
	local map = { [root] = frame }
	for _, path in ipairs(spec.containers) do
		local container = Resolve(root, path)
		if container then map[container] = frame end
	end
	local mock = {
		art = frame.art, portrait = frame.backdrop, portraitMask = frame.portraitMask, name = frame.name, strip = frame.strip,
		healthBox = frame.healthBox, health = frame.health, healthMask = frame.health.mask, mana = frame.mana,
		manaMask = frame.mana.mask, levelCircle = frame.levelCircle, level = frame.level, skull = frame.skull,
	}
	for key, region in pairs(live) do map[region] = mock[key] end
	-- where a bar's live texts are: on the bar, or (spec.healthTexts) on another of its pieces
	local function TextsOf(bar) return (bar == "health" and spec.healthTexts and live[spec.healthTexts]) or live[bar] end
	for key, text in pairs(texts) do
		for _, bar in ipairs({ "health", "mana" }) do
			local holder = TextsOf(bar)
			local liveText = holder and holder[text]
			if type(liveText) == "table" then map[liveText] = frame[bar][key] end
		end
	end
	local targeted = TARGETED_KINDS[frame.kind] and TARGETED or {}
	for _, key in ipairs({ "art", "healthBox", "health", "mana", "strip", "levelCircle", "level", "skull", "name" }) do
		local from, to = live[key], mock[key]
		if from and to then
			-- The level text has no size of its own in Blizzard's XML (LevelTextTemplate): it fits its digits. Its live
			-- size is the live level's, too narrow for the sample's ("30" cut, UI check 0.92.2-0.92.9), so ours fits too.
			if key ~= "level" then CopySize(from, to) end
			local first = key == "name" and Look.BlizzardPoint(from) or nil
			if first then first = { first[1], first[2], first[3], first[4] + dx, first[5] + dy } end
			-- the target's and the focus's health bar area: Blizzard's targeted place, never the live one (TARGETED)
			if targeted[key] then PlaceTargeted(frame, to, targeted[key]) else CopyPlace(from, to, map, first) end
			if to.SetAtlas then CopyAtlas(from, to) end
			if to.SetJustifyH then CopyText(from, to, key == "level") end
		end
	end
	-- A piece the live frame would not give its size or place for (secret, or not laid out yet) stayed 0 x 0 with no
	-- point: the preview's health bar drew nothing (report 20261124-041810, "...": UI check "player.health tiny 0.0x0.0"). Blizzard's own size and place stand in (PlayerFrame.xml:
	-- HealthBarsContainer and HealthBar 124 x 20 at 85, -40; the bar fills its box).
	if frame.healthBox and (frame.healthBox:GetWidth() or 0) < 1 then
		frame.healthBox:ClearAllPoints()
		frame.healthBox:SetPoint("TOPLEFT", frame, "TOPLEFT", 85, -40)
		frame.healthBox:SetSize(124, 20)
	end
	for _, bar in ipairs({ "health", "mana" }) do
		local piece = frame[bar]
		if piece and ((piece:GetWidth() or 0) < 1 or (piece:GetNumPoints() or 0) == 0) then
			local box = bar == "health" and frame.healthBox
			piece:ClearAllPoints()
			if box then
				piece:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
				piece:SetSize(box:GetWidth() > 0 and box:GetWidth() or 124, box:GetHeight() > 0 and box:GetHeight() or 20)
			else
				piece:SetPoint("TOPLEFT", frame, "TOPLEFT", 85, bar == "health" and -40 or -61)
				piece:SetSize(124, bar == "health" and 20 or 10)
			end
			-- its mask: on the bar; a mask with no art of its own would hide the whole fill, so then it comes off
			if piece.mask then
				piece.mask:ClearAllPoints()
				piece.mask:SetAllPoints(piece)
				local okA, atlas = pcall(piece.mask.GetAtlas, piece.mask)
				if not (okA and type(atlas) == "string" and atlas ~= "") then pcall(piece:GetStatusBarTexture().RemoveMaskTexture, piece:GetStatusBarTexture(), piece.mask) end
			end
		end
	end
	for _, bar in ipairs({ "health", "mana" }) do
		local from, to = live[bar], frame[bar]
		if from then
			local okFill, fill = pcall(from.GetStatusBarTexture, from)
			local atlas = bar == "health" and Look.FillAtlas(from) or (okFill and fill and Safe(fill.GetAtlas, fill))
			if atlas then to:GetStatusBarTexture():SetAtlas(atlas) end
			for key, text in pairs(texts) do
				local liveText = TextsOf(bar)[text]
				local part = PartOf(frame.kind, bar)
				local id = part and part .. TEXT_IDS[key]
				if type(liveText) == "table" then CopyText(liveText, to[key]) end
				if uf then Look.StatusFont(to[key], id) elseif TextStatusBarText then to[key]:SetFontObject(TextStatusBarText) end
				-- Blizzard's own place of the live text (its XML one where the live point reads secret: a text holding a
				-- secret value has secret anchoring, report 20261017-065041 - the preview then fell back on a place of
				-- its own, 3 left of the live number) with the number's offsets. A text with no point is never drawn
				-- (report 20261016-114308): one whose place cannot be had at all is put where Blizzard puts it on its bar.
				local base = type(liveText) == "table" and Look.StatusPlace(liveText, id)
				local rel = base and map[base[2]]
				local ox, oy = uf and id and uf[id .. "X"] or 0, uf and id and uf[id .. "Y"] or 0
				to[key]:ClearAllPoints()
				if rel then
					to[key]:SetPoint(base[1], rel, base[3], base[4] + ox, base[5] + oy)
				else
					local point = TEXT_POINTS[key]
					to[key]:SetPoint(point[1], to, point[1], point[2] + ox, oy)
				end
			end
		end
		local mask = live[bar .. "Mask"]
		if mask then
			CopyAtlas(mask, to.mask)
			CopySize(mask, to.mask)
			local place = targeted[bar .. "Mask"]
			if place then PlaceTargeted(frame, to.mask, place) else CopyPlace(mask, to.mask, map) end
		end
	end
	-- the portrait: Blizzard's place (UnitFrames.lua remembers it when a zoom has moved the live one), its mask on ours
	local orig = Look.PortraitOriginal(root)
	if orig and map[orig.rel] then
		frame.backdrop:ClearAllPoints()
		frame.backdrop:SetPoint(orig.point, map[orig.rel], orig.relPoint, orig.x, orig.y)
		frame.backdrop:SetSize(orig.w, orig.h)
	elseif live.portrait then
		CopySize(live.portrait, frame.backdrop)
		CopyPlace(live.portrait, frame.backdrop, map)
	end
	frame.portrait.base = frame.backdrop:GetWidth()
	if live.portraitMask then
		CopyAtlas(live.portraitMask, frame.portraitMask)
		CopySize(live.portraitMask, frame.portraitMask)
		-- a zoomed-out live portrait has its mask on our disc there: Blizzard's own mask points, kept with the portrait's
		local points = orig and orig.maskPoints
		if points and #points > 0 then
			frame.portraitMask:ClearAllPoints()
			for _, p in ipairs(points) do
				if map[p[2]] then frame.portraitMask:SetPoint(p[1], map[p[2]], p[3], p[4], p[5]) end
			end
		else
			CopyPlace(live.portraitMask, frame.portraitMask, map)
		end
	end
end

--------------------------------------------------------------------------------
-- Status text
--------------------------------------------------------------------------------

-- Status text the way TextStatusBar.lua draws it for the statusTextDisplay cvar: BOTH puts the percent on the left
-- and the value on the right (the percent only on health and mana), NUMERIC / PERCENT put one text in the middle.
-- NONE (the game's default) shows BOTH here: the preview is where the numbers' font and places are set.
local function StatusMode()
	local mode = Safe(GetCVar, "statusTextDisplay")
	if type(mode) ~= "string" or mode == "NONE" then return "BOTH" end
	return mode
end

-- value / max shown like the game shows them; percent on the left only for health and mana (Blizzard's rule).
local function SetStatusText(bar, value, max, showPercent)
	local mode = StatusMode()
	local percent = math.ceil(value / max * 100) .. "%"
	local number = BreakUpLargeNumbers and BreakUpLargeNumbers(value) or tostring(value)
	bar.center:SetText("")
	bar.left:SetText("")
	bar.right:SetText("")
	if mode == "BOTH" then
		if showPercent then bar.left:SetText(percent) end
		bar.right:SetText(number)
	elseif mode == "NUMERIC" then
		bar.center:SetText(number)
	elseif mode == "PERCENT" then
		bar.center:SetText(percent)
	end
end

local function ClearStatusText(bar)
	bar.center:SetText("")
	bar.left:SetText("")
	bar.right:SetText("")
end

--------------------------------------------------------------------------------
-- Sample aura rows, laid out like Modules/UnitFrames/Auras.lua lays the real ones out
--------------------------------------------------------------------------------

local function BuildAuraRow(parent, samples, count)
	local row = CreateFrame("Frame", nil, parent)
	row.samples = samples
	row.buttons = {}
	row.active = {} -- the auras on show, oldest first: { sample = index, expires = GetTime() }
	row.next = 1 -- the next sample to add
	row.rising = true -- the wave: adding or dropping
	row.due = 0 -- when the wave next moves
	for index = 1, count do
		local button = CreateFrame("Frame", nil, row)
		button.icon = button:CreateTexture(nil, "ARTWORK")
		button.icon:SetAllPoints()
		button.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		button.swipe = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
		button.swipe:SetAllPoints()
		button.swipe:SetHideCountdownNumbers(true)
		button.swipe:SetReverse(true)
		button.swipe:SetDrawEdge(false)
		button.swipe:SetSwipeColor(0, 0, 0, 0.6)
		button.border = Style.Border(button, "line", "OVERLAY")
		-- a font string needs a font before its first SetText (the engine errors on one without), Layout restyles it
		button.time = button:CreateFontString(nil, "OVERLAY")
		if SystemFont_NamePlate then button.time:SetFontObject(SystemFont_NamePlate) end -- the same base as the real rows: "Default" keeps its slug halo
		Style.SetFont(button.time, Style.GAME_FONT, 11, nil)
		button.count = button:CreateFontString(nil, "OVERLAY")
		if SystemFont_NamePlate then button.count:SetFontObject(SystemFont_NamePlate) end
		Style.SetFont(button.count, Style.GAME_FONT, 11, nil)
		button.count:SetPoint("BOTTOMRIGHT", 1, 0) -- Blizzard's own target aura count (TargetFrameAuraButton.xml), as Auras.lua
		row.buttons[index] = button
	end
	return row
end

-- "24s", "3m", "2h": one unit, one letter, seconds up to 90 s, like the real formatter.
local function TimeText(seconds)
	if seconds < 90 then return math.max(1, math.floor(seconds + 0.5)) .. "s" end
	if seconds < 90 * 60 then return math.ceil(seconds / 60) .. "m" end
	return math.ceil(seconds / 3600) .. "h"
end

-- Sample durations by index: a few short ones so the low colour and the drop-off show, the rest minutes to hours.
local DURATIONS = { 24, 65, 58 * 60, 8, 12 * 60, 2 * 3600, 45, 9 * 60, 6, 31 * 60, 15, 3600, 19, 4 * 60, 10, 27 * 60 }

-- A still row's auras sit a third of the way through their time, so the sweep and the text show mid-life.
local function AddAura(row, now)
	local index = row.next
	row.next = (index % #row.samples) + 1
	local duration = DURATIONS[index] or 30
	row.active[#row.active + 1] = { sample = index, duration = duration, expires = now + (row.static and duration * 0.7 or duration) }
end

-- The wave and the clock: expired auras drop; every WAVE_PERIOD one is added up to the peak, then dropped down to 2.
-- In test mode the row stays full (an expired one comes straight back).
local function Advance(row, now, peak, full)
	local active = row.active
	for index = #active, 1, -1 do
		if active[index].expires <= now then table.remove(active, index) end
	end
	if full then
		while #active < peak do AddAura(row, now) end
		while #active > peak do table.remove(active) end
		return
	end
	if now >= row.due then
		row.due = now + WAVE_PERIOD
		if row.rising then
			if #active < peak then AddAura(row, now) end
			if #active >= peak then row.rising = false end
		else
			if #active > 2 then table.remove(active) end
			if #active <= 2 then row.rising = true end
		end
	end
	while #active > peak do table.remove(active) end
end

-- Every third sample stands for an aura of your own; the real rows put your own first, so the preview does too.
local function IsOwn(sampleIndex)
	return sampleIndex % 3 == 1
end

local function LayoutAuraRow(row, settings, kind, auras, now)
	local small = kind == "tot"
	local size = small and auras.smallSize or (settings.size or auras.size or 22)
	local ownSize = small and size or (settings.ownSize or size)
	local dimOthers = not small and settings.othersDim == true
	local fontSize = small and math.max(6, auras.fontSize - 2) or auras.fontSize
	local gap, perRow = auras.gap or 2, auras.perRow or 8
	local where = settings.text or "center"
	local extra = (where == "below" or where == "above") and (auras.fontSize + 2) or 0
	local lineSpacing = (auras.rowGap or 2) + extra
	local flags = Style.Flags(auras.fontOutline, auras.fontSharp)
	local above = settings.side == "above"
	local left = settings.grow == "left"
	-- your own first, then the others, like the container's two groups; the row wraps by width like its flow layout
	local order = {}
	for _, aura in ipairs(row.active) do if small or IsOwn(aura.sample) then order[#order + 1] = aura end end
	for _, aura in ipairs(row.active) do if not (small or IsOwn(aura.sample)) then order[#order + 1] = aura end end
	local maxWidth = perRow * size + (perRow - 1) * gap
	local lineHeight = math.max(size, ownSize) + lineSpacing
	local slots, x, line, width = {}, 0, 0, 0
	for index, aura in ipairs(order) do
		local own = not small and IsOwn(aura.sample)
		local iconSize = own and ownSize or size
		if x > 0 and x + iconSize > maxWidth then x, line = 0, line + 1 end
		slots[index] = { aura = aura, x = x, line = line, size = iconSize, own = own }
		x = x + iconSize + gap
		width = math.max(width, x - gap)
	end
	local shown = #order
	local lines = line + 1
	for index, button in ipairs(row.buttons) do
		local slot = slots[index]
		button:SetShown(slot ~= nil)
		if slot then
			local aura = slot.aura
			local sample = row.samples[aura.sample]
			button:SetSize(slot.size, slot.size)
			button:ClearAllPoints()
			local iconLine = slot.line
			-- the real container grows up from the frame's top edge when above it, down from the bottom edge when below
			if above then iconLine = lines - 1 - iconLine end
			local corner = left and "TOPRIGHT" or "TOPLEFT"
			-- the smaller icon sits in the line by the row's alignment, like the real rows' holders
			local lineMax = math.max(size, ownSize)
			local align = settings.align or "top"
			local drop = align == "bottom" and (lineMax - slot.size) or align == "center" and (lineMax - slot.size) / 2 or 0
			button:SetPoint(corner, row, corner, (left and -1 or 1) * slot.x, -iconLine * lineHeight - drop)
			button.icon:SetTexture(SpellIcon(sample))
			button.icon:SetDesaturated(dimOthers and not slot.own)
			button.icon:SetAlpha((dimOthers and not slot.own) and 0.6 or 1)
			if ns.ApplyAuraSweep then ns.ApplyAuraSweep(button.swipe, auras) end
			-- The sweep runs on the real clock and is started once per aura and button (re-setting it every tick made
			-- it shake, 2026-09-24). A still row's sweep is paused right after, so it stands at its elapsed share.
			if aura.sweepButton ~= button then
				button.swipe:SetCooldown(GetTime() - (aura.duration - (aura.expires - now)), aura.duration)
				aura.sweepButton = button
				if row.static then pcall(button.swipe.Pause, button.swipe) else pcall(button.swipe.Resume, button.swipe) end
			end
			if auras.fontOutline == "default" then -- the chosen font with the plate name's halo and shadow, like the real rows
				Style.ApplyDefaultOutline(button.time, SystemFont_NamePlate, fontSize, auras.font)
				Style.ApplyDefaultOutline(button.count, SystemFont_NamePlate, fontSize, auras.font)
			else
				Style.SetFont(button.time, auras.font, fontSize, flags)
				Style.SetFont(button.count, auras.font, fontSize, flags)
			end
			button.time:ClearAllPoints()
			if where == "below" then button.time:SetPoint("TOP", button, "BOTTOM", 0, -1)
			elseif where == "above" then button.time:SetPoint("BOTTOM", button, "TOP", 0, 1)
			elseif where == "bottom" then button.time:SetPoint("BOTTOM", button, "BOTTOM", 0, 1)
			else button.time:SetPoint("CENTER") end
			local remaining = aura.expires - now
			button.time:SetText(TimeText(remaining))
			local colour = (auras.lowEnabled and remaining < (auras.lowSeconds or 5)) and auras.lowColor or auras.textColor
			button.time:SetTextColor(colour[1], colour[2], colour[3])
			button.count:SetText(STACKS[aura.sample] and tostring(STACKS[aura.sample]) or "")
			for _, text in ipairs({ button.time, button.count }) do
				if auras.fontOutline ~= "default" then -- Default keeps the font object's own shadow
					text:SetShadowColor(0, 0, 0, auras.fontOutline == "none" and 1 or 0)
					text:SetShadowOffset(1, -1)
				end
			end
			-- borders like the real rows: your own in the row's colour, others' buffs in theirs, others' debuffs
			-- (and the whole small row) in Blizzard's dispel-type colour
			local border = slot.own and settings.ownBorder or (kind == "buffs" and settings.othersBorder) or nil
			if slot.own or kind == "buffs" then
				if border then button.border:SetRGBA(border[1], border[2], border[3], 1) end
				button.border:SetShown(border ~= nil)
			else
				local c = DISPEL_COLOURS[((aura.sample - 1) % #DISPEL_COLOURS) + 1]
				if c then button.border:SetRGBA(c[1], c[2], c[3], 1) end
				button.border:SetShown(c ~= false and auras.dispelBorder ~= false)
			end
		end
	end
	row:SetSize(math.max(1, shown > 0 and width or 1), lines * lineHeight - lineSpacing)
end

local function PlaceRow(row, frame, settings)
	row:ClearAllPoints()
	local side = settings.grow == "left" and "RIGHT" or "LEFT"
	if settings.side == "above" then
		row:SetPoint("BOTTOM" .. side, frame, "TOP" .. side, settings.x or 0, settings.y or 0)
	else
		row:SetPoint("TOP" .. side, frame, "BOTTOM" .. side, settings.x or 0, settings.y or 0)
	end
end

--------------------------------------------------------------------------------
-- Build and refresh
--------------------------------------------------------------------------------

local previews = {}
local Tick, RefreshView, TickOwnRow

--------------------------------------------------------------------------------
-- Picking a number (the Unit frames page): every status number here is a button. A click picks it for the page's
-- X and Y (UnitFrames.lua PickNumber: the page glides to them) and marks it here (P.Focus): the rest of the preview
-- dims to DIM while a frame closes in on the number, from FOCUS_FROM units out to FOCUS_PAD, in 240 ms; it holds
-- while the number is being moved (every X or Y change calls Focus again) and lets go FOCUS_HOLD after the last,
-- fading back in 320 ms. The number itself stays bright: a copy of it (the ghost) on a layer over the dimmed frames.
-- The pointer over a number shows a faint frame around it and its name. Reduce motion: the same states, no tween.
--------------------------------------------------------------------------------

local DIM, FOCUS_PAD, FOCUS_FROM, FOCUS_HOLD = 0.3, 3, 9, 1.6

-- The parts that dim: the four frames (the aura rows hang on them) and the 3D portraits, which live on the view.
local function Dimmed(view)
	local frames = { view.player, view.pet, view.target, view.tot }
	-- Test mode's stand-ins on show dim with them (their 3D portraits below too)
	for _, frame in pairs(view.standIns or {}) do
		if frame:IsShown() then frames[#frames + 1] = frame end
	end
	local list = {}
	for index, frame in ipairs(frames) do list[index] = frame end
	for _, frame in ipairs(frames) do
		local model = frame.portrait.model
		if model then
			list[#list + 1] = model
			list[#list + 1] = model.disc
		end
	end
	return list
end

-- The ghost: the number as it is drawn now (font, text, colour, shadow), on the focus layer over the dimmed frames.
local function CopyGhost(ghost, text)
	local font, size, flags = text:GetFont()
	if font then ghost:SetFont(font, size, flags) end
	ghost:SetText(text:GetText() or "")
	ghost:SetTextColor(text:GetTextColor())
	ghost:SetShadowColor(text:GetShadowColor())
	ghost:SetShadowOffset(text:GetShadowOffset())
	ghost:ClearAllPoints()
	ghost:SetPoint("CENTER", text, "CENTER")
end

-- ox, oy: an offset still to travel (sliding from the number marked before)
local function PlaceRing(ring, text, pad, ox, oy)
	ox, oy = ox or 0, oy or 0
	ring:ClearAllPoints()
	ring:SetPoint("TOPLEFT", text, "TOPLEFT", -pad + ox, pad - 1 + oy)
	ring:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT", pad + ox, -pad + 1 + oy)
end

local function BuildPicks(view, pick)
	view.numbers = {}
	view.focusLayer = CreateFrame("Frame", nil, view)
	view.focusLayer:SetAllPoints()
	view.focusLayer:SetFrameLevel(view:GetFrameLevel() + 40)
	view.focusLayer:EnableMouse(false)
	view.ghost = view.focusLayer:CreateFontString(nil, "OVERLAY", "TextStatusBarText")
	view.ring = CreateFrame("Frame", nil, view.focusLayer)
	view.ring.band = Style.Solid(view.ring, "BACKGROUND", "accent", 0.12)
	view.ring.band:SetAllPoints()
	view.ring.edge = Style.Border(view.ring, "accent", "BORDER")
	view.ring:SetAlpha(0)
	view.ghost:SetAlpha(0)
	for _, kind in ipairs({ "player", "pet", "target" }) do
		local frame = view[kind]
		for _, bar in ipairs({ "health", "mana" }) do
			for key in pairs(BAR_TEXTS) do
				local text = frame[bar][key]
				local id = PartOf(kind, bar) .. TEXT_IDS[key]
				local hit = CreateFrame("Button", nil, view)
				hit:SetFrameLevel(view:GetFrameLevel() + 30)
				hit:SetPoint("TOPLEFT", text, "TOPLEFT", -3, 2)
				hit:SetPoint("BOTTOMRIGHT", text, "BOTTOMRIGHT", 3, -2)
				hit.hover = Style.Border(hit, "text", "OVERLAY")
				hit.hover:SetRGBA(1, 1, 1, 0.35)
				hit.hover:SetShown(false)
				hit:Hide()
				hit:SetScript("OnEnter", function(self)
					self.hover:SetShown(true)
					GameTooltip:SetOwner(self, "ANCHOR_TOP")
					GameTooltip:AddLine(Look.NumberLabel(id), 1, 1, 1)
					GameTooltip:AddLine("Click to move it", 0.86, 0.87, 0.88)
					GameTooltip:Show()
				end)
				hit:SetScript("OnLeave", function(self)
					self.hover:SetShown(false)
					GameTooltip:Hide()
				end)
				hit:SetScript("OnClick", function() pick(id) end)
				view.numbers[id] = { text = text, hit = hit }
			end
		end
	end
end

-- The name boxes take a click too (the user, 10-17 11:33: "..."): pickBox()
-- brings the page to the Name boxes section. The hit spans the box's full-width bands (UnitFrames.lua PlaceNameBox),
-- under the numbers' hits.
local function BuildBoxPicks(view, pickBox)
	view.boxHits = {}
	for _, kind in ipairs({ "player", "target" }) do
		local bands = view[kind].nameBox and view[kind].nameBox.bands
		if bands then
			local hit = CreateFrame("Button", nil, view)
			hit:SetFrameLevel(view:GetFrameLevel() + 29)
			hit:SetPoint("TOPLEFT", bands[2], "TOPLEFT", 0, 2)
			hit:SetPoint("BOTTOMRIGHT", bands[3], "BOTTOMRIGHT", 0, -1)
			hit.hover = Style.Border(hit, "text", "OVERLAY")
			hit.hover:SetRGBA(1, 1, 1, 0.35)
			hit.hover:SetShown(false)
			hit:Hide()
			hit:SetScript("OnEnter", function(self)
				self.hover:SetShown(true)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:AddLine("Name box", 1, 1, 1)
				GameTooltip:AddLine("Click for its settings", 0.86, 0.87, 0.88)
				GameTooltip:Show()
			end)
			hit:SetScript("OnLeave", function(self)
				self.hover:SetShown(false)
				GameTooltip:Hide()
			end)
			-- the target's box drawn as a live NPC (RefreshView) leads to the NPCs' settings
			hit:SetScript("OnClick", function() pickBox(kind == "target" and view.targetNpc and "npc" or "player") end)
			view.boxHits[#view.boxHits + 1] = hit
		end
	end
end

-- Only the numbers on show take a click, and only while the frames are enhanced (the numbers move only then); the
-- name boxes too only then.
local function ShowPicks(view, on)
	for _, number in pairs(view.numbers or {}) do
		local shown = on and (number.text:GetText() or "") ~= ""
		number.hit:SetShown(shown)
		if not shown then number.hit.hover:SetShown(false) end
	end
	for _, hit in ipairs(view.boxHits or {}) do
		hit:SetShown(on and true or false)
		if not on then hit.hover:SetShown(false) end
	end
end

local function Release(view)
	view.focused = nil
	local from = view.ring:GetAlpha()
	local list = Dimmed(view)
	ns.Motion.Run(view, "focus", 0.32, 0, function(p)
		local a = from * (1 - p)
		view.ring:SetAlpha(a)
		view.ghost:SetAlpha(a)
		for _, part in ipairs(list) do part:SetAlpha(DIM + (1 - DIM) * (1 - a)) end
	end)
end

local function FocusView(view, id)
	local number = view.numbers and view.numbers[id]
	if not number or not view:IsVisible() then return end
	CopyGhost(view.ghost, number.text)
	view.focusToken = (view.focusToken or 0) + 1
	local token = view.focusToken
	C_Timer.After(FOCUS_HOLD, function() if view.focusToken == token and view.focused then Release(view) end end)
	if view.focused == id then return end -- the same number again: held longer, no new gesture
	-- another number while one is marked: the frame slides there (140 ms) instead of closing in again
	local before = view.focused and view.numbers[view.focused]
	view.focused = id
	if before and view.ring:GetAlpha() > 0 then
		local bx, by = before.text:GetCenter()
		local nx, ny = number.text:GetCenter()
		local dx, dy = (bx and nx) and (bx - nx) or 0, (by and ny) and (by - ny) or 0
		ns.Motion.Run(view, "focus", 0.14, 0, function(p)
			view.ring:SetAlpha(1)
			view.ghost:SetAlpha(1)
			PlaceRing(view.ring, number.text, FOCUS_PAD, dx * (1 - p), dy * (1 - p))
		end)
		return
	end
	local from = view.ring:GetAlpha()
	local list = Dimmed(view)
	ns.Motion.Run(view, "focus", 0.24, 0, function(p)
		local a = from + (1 - from) * p
		view.ring:SetAlpha(a)
		view.ghost:SetAlpha(a)
		for _, part in ipairs(list) do part:SetAlpha(DIM + (1 - DIM) * (1 - a)) end
		PlaceRing(view.ring, number.text, FOCUS_FROM + (FOCUS_PAD - FOCUS_FROM) * p)
	end)
end

-- The page picked a number, or moved it (UnitFrames.lua PickNumber, SetNumber): marked on every preview that has it.
function P.Focus(id)
	for _, view in ipairs(previews) do FocusView(view, id) end
end

function P.Build(strip, options)
	local view = CreateFrame("Frame", nil, strip)
	view:SetAllPoints()
	view:SetClipsChildren(true)
	view.static = options and options.static or false
	view.allowStandIns = options and options.standIns or false -- Test mode's focus and party frames go on this one
	view.player = BuildFrame(view, "player")
	view.player:SetPoint("LEFT", 6, 8)
	view.pet = BuildFrame(view, "pet")
	view.target = BuildFrame(view, "target")
	view.tot = BuildFrame(view, "tot")
	view.rows = {
		debuffs = BuildAuraRow(view.target, DEBUFFS, ROW_MAX.debuffs),
		buffs = BuildAuraRow(view.target, BUFFS, ROW_MAX.buffs),
		tot = BuildAuraRow(view.tot, DEBUFFS, ROW_MAX.tot),
	}
	if options and options.pick then BuildPicks(view, options.pick) end
	if options and options.pickBox then BuildBoxPicks(view, options.pickBox) end
	view.elapsed = 0
	-- Drawn each time it comes into sight. A page with scenes builds and refreshes its default scene while the scene's
	-- frame is still hidden (UI/Panel.lua SwitchScene), so a refresh at build time skips it: 0.80.0 showed the Frames
	-- page's preview never styled - empty black portraits, no names, no target frame (screenshot 2026-10-08).
	view:SetScript("OnShow", function(self) RefreshView(self) end)
	view:SetScript("OnUpdate", function(self, dt)
		self.elapsed = self.elapsed + dt
		if self.elapsed < 0.1 then return end
		self.elapsed = 0
		Tick(self)
	end)
	previews[#previews + 1] = view
	P.Refresh()
	return view -- the threat orb scene puts its orb on view.target (Modules/UnitFrames/ThreatOrb.lua)
end

function P.SetTestMode(on)
	P.testMode = on and true or false
	P.Refresh()
end

local FACE_ICONS = { target = ICONS .. "Achievement_Character_Orc_Male", tot = ICONS .. "Achievement_Character_Human_Male", pet = ICONS .. "Ability_Hunter_Pet_Bear" }

-- 3D: a PlayerModel of ours where the portrait is, one level under our frame so the ring stays on top, over a disc
-- drawn on the view (under everything); the 2D portrait and its disc go to alpha 0 meanwhile. The model and its disc
-- are made on the view itself, the clipping frame: a PlayerModel inside a frame inside the clipping view drew that
-- frame's whole tree wrong (0.87.42 in game, the user's screenshot 2026-10-11 "...": every texture of the target blown up 3-8x around the model, past the preview's edge). The model is the
-- square inside the ring's circle, as on the live frames (UnitFrames.lua ModelOf): a model frame cannot be masked.
local function Model3D(view, frame, unit, zoom)
	local texture = frame.portrait
	local model = texture.model
	if not model then
		local disc = Look.Disc(view, "BACKGROUND")
		disc:SetAllPoints(frame.backdrop)
		model = CreateFrame("PlayerModel", nil, view)
		model:SetPoint("CENTER", frame.backdrop, "CENTER")
		model.disc = disc
		texture.model = model
	end
	local w, h = frame.backdrop:GetSize()
	local side = Look.ModelSide(math.min(tonumber(w) or 0, tonumber(h) or 0))
	model:SetSize(side, side)
	model:SetFrameLevel(math.max(0, frame:GetFrameLevel() - 1))
	model:SetUnit(unit)
	if model.SetPortraitZoom then model:SetPortraitZoom(math.max(0, math.min(1, 0.8 + zoom / 50))) end
	model:SetPosition(0, 0, 0)
	model:Show()
	model.disc:Show()
end

-- mode and zoom as UnitFrames.lua reads them; class: the class whose icon "icon" shows; fallback: a stand-in face
-- when the unit is not there (no target, no pet).
local function Portrait(view, frame, mode, zoom, class, unit, fallback)
	local texture = frame.portrait
	mode, zoom = Look.PortraitMode(mode), Look.PortraitZoom(zoom)
	if mode == "model" then
		texture:SetAlpha(0)
		frame.backdrop:SetAlpha(0)
		Model3D(view, frame, (unit and Safe(UnitExists, unit)) and unit or "player", zoom)
		return
	end
	texture:SetAlpha(1)
	frame.backdrop:SetAlpha(1)
	if texture.model then texture.model:Hide() texture.model.disc:Hide() end
	if mode == "portrait" then zoom = 0 end -- Blizzard's: no crop or shrink of ours (UnitFrames.lua ApplyPortrait)
	local inset = math.max(0, zoom) / 100
	texture:SetTexCoord(0, 1, 0, 1)
	if mode == "icon" and class then
		if texture:SetTexture(Look.ClassIconPath(class)) == false then
			local atlas = GetClassAtlas and Safe(GetClassAtlas, class)
			if atlas then texture:SetAtlas(atlas) else texture:SetTexture(fallback or (ICONS .. "INV_Misc_QuestionMark")) end
		end
	elseif mode == "face" then
		-- 2D: the unit's flat face, never the class atlas (UnitFrames.lua ApplyPortrait); a stand-in's own face
		if unit and Safe(UnitExists, unit) then SetPortraitTexture(texture, unit)
		elseif fallback then texture:SetTexture(fallback)
		else SetPortraitTexture(texture, "player") end
	elseif unit and Safe(UnitExists, unit) and Safe(UnitIsPlayer, unit) then
		Look.BlizzardPortrait(texture, unit) -- the class atlas under Blizzard's class-portrait settings, else the face
	elseif fallback then
		texture:SetTexture(fallback)
	else
		SetPortraitTexture(texture, "player")
	end
	-- a crop only where one is set: a texcoord over Blizzard's class atlas would show its whole sheet
	if inset > 0 then texture:SetTexCoord(inset, 1 - inset, inset, 1 - inset) end
	local base = texture.base or 0
	local scale = 1 + math.min(0, zoom) / 100
	texture:SetSize(base * scale, base * scale)
end

-- The rows' clock: what changes with time (times, sweeps, the wave), every 0.1 s while a strip is on screen.
function Tick(view)
	if not view:IsVisible() then return end
	local _, auras = Settings()
	if view.ownRow and view.ownRow:IsShown() then TickOwnRow(view.ownRow, GetTime()) end -- Blizzard's, on or off
	if not auras.enabled then return end
	-- a static strip's clock stands still at its first tick, so the times and sweeps stay where they are
	if view.static and not view.frozen then view.frozen = GetTime() end
	local now = view.frozen or GetTime()
	local perRow = auras.perRow or 8
	for kind, row in pairs(view.rows) do
		local settings = auras[kind]
		if settings and settings.shown ~= false then
			row.static = view.static
			local cap = math.min(ROW_MAX[kind], kind == "tot" and 4 or (auras.maxCount or 16))
			local peak = view.static and math.min(cap, STATIC_COUNT[kind]) or P.testMode and cap or math.min(cap, math.max(perRow + 3, 4))
			Advance(row, now, peak, view.static or P.testMode)
			LayoutAuraRow(row, settings, kind, auras, now)
		end
	end
end

-- A sample player's health bar as the live one is painted (UnitFrames.lua ColorHealthBar): the class colour (a
-- RAID_CLASS_COLORS entry) with that class's own colour and brightness (Look.ClassHealth), then the look.
local function PaintClass(bar, look, uf, class, colour)
	Look.Paint(bar, look, Look.ClassHealth(uf, class, colour.r, colour.g, colour.b))
end

-- A frame's name box as the live one is filled (UnitFrames.lua PaintNameBox), the sample being a player: the class
-- colour's glow (colour: a RAID_CLASS_COLORS entry), or Dark at the frame's opacity; Blizzard's art alone while off.
-- class: the sample's class file, for that class's own colour, opacity and saturation (Look.ClassTune).
local function NameBox(frame, look, on, uf, colour, alpha, class)
	if not on or uf.nameBoxPlayers == "off" then
		Look.HideBox(frame.nameBox)
		return
	end
	local r, g, b, opacity
	if uf.nameBoxPlayers ~= "dark" and colour then r, g, b, opacity = Look.ClassTune(uf, class, colour.r, colour.g, colour.b) end
	Look.PaintBox(frame.nameBox, look, r, g, b, nil, Look.BoxAlpha(alpha), opacity)
end

-- The same for an NPC (0.99.3): the NPCs' own look, the reaction's colour, opacity and saturation (Look.NpcTune).
local function NpcNameBox(frame, look, on, uf, reaction, alpha)
	if not on or uf.nameBoxNpcs == "off" then
		Look.HideBox(frame.nameBox)
		return
	end
	local r, g, b, opacity
	if uf.nameBoxNpcs ~= "dark" then r, g, b, opacity = Look.NpcTune(uf, reaction) end
	Look.PaintBox(frame.nameBox, look, r, g, b, nil, Look.BoxAlpha(alpha), opacity)
end
-- Blizzard's own strip under an NPC's box with Blizzard's (UnitSelectionColor's pure colours), by reaction.
local NPC_STRIP = { FRIENDLY = { 0, 1, 0 }, NEUTRAL = { 1, 1, 0 }, HOSTILE = { 1, 0, 0 }, TAPPED = { 0.5, 0.5, 0.5 } }

-- A name: its text and the name font (its place is Layout's).
local function Name(frame, text, uf, on)
	frame.name:SetText(text)
	Style.ApplyNameFont(frame.name, on and uf.nameFont or nil, on and uf.nameSize or nil, on and Style.Flags(uf.nameOutline, uf.nameSharp) or nil)
end

-- The level a frame of the preview shows: a number, or nil for Blizzard's skull alone (a unit too high to tell). A live
-- unit's level is the one Blizzard's frame shows (TargetFrameMixin:CheckLevel: UnitEffectiveLevel, the number above 0,
-- else the skull and no number); a secret or missing answer is the skull too, never a number of ours. With no live
-- unit the sample's (your own level, sample).
function P.LevelFor(unit, sample)
	if not (unit and Safe(UnitExists, unit)) then return sample end
	local level = Safe(UnitEffectiveLevel or UnitLevel, unit)
	if type(level) == "number" and level > 0 then return level end
	return nil
end

-- Number or skull, never both (the skull hides the number as Blizzard's does).
local function ShowLevel(frame, level)
	if not frame.level then return end
	frame.level:SetText(level and tostring(level) or "")
	frame.level:SetShown(level ~= nil)
	if frame.skull then frame.skull:SetShown(level == nil) end
end
P.ShowLevel = ShowLevel

--------------------------------------------------------------------------------
-- Test mode's stand-ins (see the header): focus and party frames on the Frames page, your own buffs on the Auras page
--------------------------------------------------------------------------------

local Guard = ns.Guard("unit frame preview")
local STAND_IN_STEP = 1.5 -- seconds between two health and power changes
local FOCUS_SCALE = 0.75  -- Blizzard's small focus (TargetFrame.lua SMALL_FOCUS_SCALE)
local STAND_INS = {
	{ key = "focus", kind = "focus", name = "Zul'ka", class = "SHAMAN", mana = true, health = 1840, power = 2210, face = "Achievement_Character_Troll_Male" },
	{ key = "party1", kind = "party", name = "Brokk", class = "WARRIOR", mana = false, health = 2410, power = 100, face = "Achievement_Character_Dwarf_Male" },
	{ key = "party2", kind = "party", name = "Liandra", class = "MAGE", mana = true, health = 1320, power = 2860, face = "Achievement_Character_Human_Female" },
}
local TARGET_HEALTH, TARGET_POWER = 971, 1347 -- the sample target's numbers
-- The party frame's rage fill, as UnitFrame.lua names it ("UI-HUD-UnitFrame-" .. frameType .. "-PortraitOn-Bar-" ..
-- PowerBarColor.RAGE.atlasElementName), used only where the client has that atlas.
local PARTY_RAGE = "UI-HUD-UnitFrame-Party-PortraitOn-Bar-Rage"
local standStep, standTicker = 0, nil
P.standIns = false

-- A stand-in's health or power share at the ticker's step: a slow wave of its own between about a quarter and full,
-- so the fill and the numbers move at every step and never empty. index: 1-3 the stand-ins, 0 the target.
local function StandShare(index, which)
	return 0.62 + 0.36 * math.sin(standStep * (which == "health" and 0.9 or 1.3) + index * 1.7)
end

-- Health and power and their numbers at the step (Status text's way, SetStatusText): the percent on health and mana.
local function PaintStandBars(frame, index, healthMax, powerMax, mana)
	local h, p = StandShare(index, "health"), StandShare(index, "power")
	frame.health:SetValue(h)
	frame.mana:SetValue(p)
	SetStatusText(frame.health, math.floor(healthMax * h + 0.5), healthMax, true)
	SetStatusText(frame.mana, math.floor(powerMax * p + 0.5), powerMax, mana)
end

local function BuildStandIns(view)
	view.standIns = {}
	for _, s in ipairs(STAND_INS) do view.standIns[s.key] = BuildFrame(view, s.kind) end
end

local function HideStandIns(view)
	for _, frame in pairs(view.standIns) do
		frame:Hide()
		local model = frame.portrait.model -- a 3D portrait lives on the view, not in the frame
		if model then model:Hide() model.disc:Hide() end
	end
end

-- Between your frame and the target's: the focus at the top, the two party frames under it, 6 and 4 apart.
local function PlaceStandIns(view)
	local s = view.standIns
	local mid = 0
	local right, left = Safe(view.player.GetRight, view.player), Safe(view.target.GetLeft, view.target)
	local viewLeft, width = Safe(view.GetLeft, view), Safe(view.GetWidth, view)
	if right and left and viewLeft and width and left > right then mid = (right + left) / 2 - viewLeft - width / 2 end
	s.focus:SetScale(FOCUS_SCALE)
	s.focus:ClearAllPoints()
	s.focus:SetPoint("TOP", view, "TOP", mid / FOCUS_SCALE, -6 / FOCUS_SCALE)
	s.party1:ClearAllPoints()
	s.party1:SetPoint("TOP", view, "TOP", mid, -6 - 100 * FOCUS_SCALE - 6)
	s.party2:ClearAllPoints()
	s.party2:SetPoint("TOP", s.party1, "BOTTOM", 0, -4)
end

-- The three drawn with the settings: the focus as the live focus is styled (class colour, name box, portrait, name
-- offsets, its own numbers); the party frames as Blizzard draws them.
local function DrawStandIns(view, uf, on, look, level)
	local ownTexture = look.healthTexture ~= Look.UNCHANGED
	local green = Look.Friendly()
	for index, s in ipairs(STAND_INS) do
		local f = view.standIns[s.key]
		local colour = RAID_CLASS_COLORS and RAID_CLASS_COLORS[s.class]
		f:Show()
		if s.kind == "focus" then
			Layout(f, on and uf.nameOffsetX or 0, on and uf.nameOffsetY or 0, on and uf or nil)
			if on and uf.classHealth and colour then PaintClass(f.health, look, uf, s.class, colour)
			elseif ownTexture then Look.Paint(f.health, look, green[1], green[2], green[3])
			else Look.Paint(f.health, look) end
			ShowLevel(f, level) -- a sample: its number, no skull
			if on and uf.nameBoxPlayers ~= "off" then f.strip:Hide()
			else
				f.strip:SetVertexColor(1, 0, 0)
				f.strip:Show()
			end
			NameBox(f, look, on, uf, colour, uf.nameBoxAlphaFocus, s.class)
			Portrait(view, f, on and uf.portraitOthers or "portrait", on and uf.portraitZoomOthers or 0, s.class, nil, ICONS .. s.face)
			Name(f, s.name, uf, on)
		else
			Layout(f, 0, 0, nil)
			Look.Paint(f.health, BLIZZARD_LOOK)
			local rage = not s.mana and C_Texture and C_Texture.GetAtlasInfo and Safe(C_Texture.GetAtlasInfo, PARTY_RAGE)
			if type(rage) == "table" then f.mana:GetStatusBarTexture():SetAtlas(PARTY_RAGE) end
			Portrait(view, f, "portrait", 0, nil, nil, ICONS .. s.face)
			Name(f, s.name, uf, false)
		end
		PaintStandBars(f, index, s.health, s.power, s.mana)
	end
	PlaceStandIns(view)
end

-- One step of the ticker: the bars and numbers of every stand-in in sight, and the target's.
local StandTick = Guard(function()
	standStep = standStep + 1
	for _, view in ipairs(previews) do
		if view.standIns and view:IsVisible() and view.standIns.focus:IsShown() then
			for index, s in ipairs(STAND_INS) do PaintStandBars(view.standIns[s.key], index, s.health, s.power, s.mana) end
			PaintStandBars(view.target, 0, TARGET_HEALTH, TARGET_POWER, true)
		end
	end
end)

-- Your own buffs (the auras page's Test mode): six of the samples over your frame, 30 wide and 5 apart as the game's
-- buff buttons (BuffFrameTemplates.xml), the time under each (Duration, GameFontNormalSmall).
local OWN_COUNT, OWN_SIZE, OWN_GAP, OWN_TEXT = 6, 30, 5, 14
local OWN_DURATIONS = { 28 * 60, 9 * 60, 54, 3600, 17 * 60, 140 }

local function BuildOwnRow(view)
	local row = CreateFrame("Frame", nil, view)
	row:SetSize(OWN_COUNT * (OWN_SIZE + OWN_GAP) - OWN_GAP, OWN_SIZE + OWN_TEXT)
	row.buttons = {}
	for i = 1, OWN_COUNT do
		local b = CreateFrame("Frame", nil, row)
		b:SetSize(OWN_SIZE, OWN_SIZE)
		b:SetPoint("TOPLEFT", (i - 1) * (OWN_SIZE + OWN_GAP), 0)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetAllPoints()
		b.icon:SetTexture(SpellIcon(BUFFS[i]))
		b.duration = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		b.duration:SetPoint("TOP", b, "BOTTOM", 0, -1)
		row.buttons[i] = b
	end
	view.ownRow = row
end

-- The time as the game's buff frame writes it (SecondsToTimeAbbrev: "28 m", "54 s"), else the rows' own short form.
local function OwnTime(seconds)
	if type(SecondsToTimeAbbrev) == "function" then
		local ok, text = pcall(function() return string.format(SecondsToTimeAbbrev(seconds)) end)
		if ok and type(text) == "string" then return text end
	end
	return TimeText(seconds)
end

-- Placed over your frame, its times in the Player section's font (Auras.lua StyleOwnDuration: the font and outline
-- only once one is chosen, else Blizzard's own), shown while Buff durations is on.
local function DrawOwnRow(view, auras)
	local row = view.ownRow
	row:ClearAllPoints()
	row:SetPoint("BOTTOMLEFT", view.player, "TOPLEFT", 24, -2)
	row:Show()
	row.started = row.started or GetTime()
	local chosen = auras.enabled and auras.ownFont and not (auras.ownFont == Style.BLIZZARD_TEXTURE and auras.ownOutline == "default")
	local path = chosen and auras.ownFont ~= Style.BLIZZARD_TEXTURE and auras.ownFont or nil
	local flags = chosen and auras.ownOutline ~= "default" and Style.Flags(auras.ownOutline, auras.ownSharp) or nil
	for _, b in ipairs(row.buttons) do Style.ApplyFont(b.duration, path, chosen and auras.ownSize or nil, flags) end
end

-- The clock of your buffs: each counts down and starts again when it runs out; white under a minute, as the game's.
function TickOwnRow(row, now)
	local show = Safe(GetCVarBool, "buffDurations") == true
	local white, gold = HIGHLIGHT_FONT_COLOR, NORMAL_FONT_COLOR
	for i, b in ipairs(row.buttons) do
		local duration = OWN_DURATIONS[i]
		local left = duration - ((now - row.started) % duration)
		b.duration:SetShown(show)
		if show then
			b.duration:SetText(OwnTime(left))
			local c = left < 60 and white or gold
			if c then b.duration:SetTextColor(c.r, c.g, c.b) end
		end
	end
end

-- One preview drawn with the current settings (only while it is in sight).
function RefreshView(view)
	if not view:IsVisible() then return end
	local uf, auras = Settings()
	local on = uf.enabled
	local look = on and uf or BLIZZARD_LOOK
	-- the offsets move your name and the target's (UnitFrames.lua OffsetNames), not the pet's or the target of target's
	local dx, dy = on and uf.nameOffsetX or 0, on and uf.nameOffsetY or 0
	local settings = on and uf or nil
	Layout(view.player, dx, dy, settings)
	Layout(view.target, dx, dy, settings)
	Layout(view.pet, 0, 0, settings)
	Layout(view.tot, 0, 0, settings)
	local _, class = UnitClass("player")
	local classColour = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	local sampleClass = class == "PALADIN" and "MAGE" or "PALADIN"
	local sampleColour = RAID_CLASS_COLORS and RAID_CLASS_COLORS[sampleClass]
	local green = Look.Friendly()
	local level = Safe(UnitLevel, "player") or 20
	local health = Safe(UnitHealthMax, "player") or 817
	local mana = Safe(UnitPowerMax, "player") or 861
	local totX, totY = on and uf.totX or 0, on and uf.totY or 0
	local ownTexture = look.healthTexture ~= Look.UNCHANGED

	-- you: class colour on the health bar, your portrait, your name, your name box
	local p = view.player
	if on and uf.classHealth and classColour then PaintClass(p.health, look, uf, class, classColour)
	elseif ownTexture then Look.Paint(p.health, look, green[1], green[2], green[3])
	else Look.Paint(p.health, look) end
	SetStatusText(p.health, health, health, true)
	SetStatusText(p.mana, mana, mana, true)
	p.level:SetText(tostring(level))
	NameBox(p, look, on, uf, classColour, uf.nameBoxAlpha, class)
	Portrait(view, p, on and uf.portrait or "portrait", on and uf.portraitZoom or 0, class, "player")
	Name(p, Safe(UnitName, "player") or "You", uf, on)

	-- your pet: the plain green, like the real pet frame gets (0.14.32). Where it sits is the preview's own
	-- arrangement, under your bars: Edit Mode puts the live one anywhere.
	local pet = view.pet
	pet:ClearAllPoints()
	pet:SetPoint("TOPLEFT", p, "BOTTOMLEFT", 88, 2)
	if on and (uf.reactionHealth or ownTexture) then Look.Paint(pet.health, look, green[1], green[2], green[3]) else Look.Paint(pet.health, look) end
	SetStatusText(pet.health, 960, 960, true)
	SetStatusText(pet.mana, 100, 100, false)
	Portrait(view, pet, "portrait", 0, nil, "pet", FACE_ICONS.pet)
	Name(pet, Safe(UnitName, "pet") or "Bear", uf, on)

	-- the target: an enemy player of another class, so the class colours show on the bar and the strip. Placed with
	-- room on its right for the target of target, wherever Blizzard and the offsets put it.
	local totBase = TargetFrameToT and Look.BlizzardPoint(TargetFrameToT)
	local t = view.target
	t:ClearAllPoints()
	t:SetPoint("RIGHT", -(6 + math.max(0, (totBase and totBase[4] or 0) + totX)), 8)
	-- A live NPC as your target (its name is already the live one's) is drawn as that NPC (0.99.3): the reaction colour on
	-- the bar as the live bar takes it, the NPCs' name box settings; a click on its box goes to those (BuildBoxPicks).
	local npc = Safe(UnitExists, "target") and Safe(UnitIsPlayer, "target") == false
	view.targetNpc = npc and true or false
	local reaction = npc and Look.ReactionOf("target")
	local rr, rg, rb
	if npc and on and uf.reactionHealth then rr, rg, rb = Look.ReactionColor("target") end
	if npc and rr then Look.Paint(t.health, look, rr, rg, rb)
	elseif not npc and on and uf.classHealth and sampleColour then PaintClass(t.health, look, uf, sampleClass, sampleColour)
	elseif ownTexture then Look.Paint(t.health, look, green[1], green[2], green[3])
	else Look.Paint(t.health, look) end
	-- with Test mode's stand-ins its health and power move with theirs (StandTick)
	local stand = P.standIns and view.allowStandIns
	if stand then
		PaintStandBars(t, 0, TARGET_HEALTH, TARGET_POWER, true)
	else
		t.health:SetValue(1)
		t.mana:SetValue(1)
		SetStatusText(t.health, TARGET_HEALTH, TARGET_HEALTH, true)
		SetStatusText(t.mana, TARGET_POWER, TARGET_POWER, true)
	end
	-- A live target is drawn as that unit (its name, portrait and reaction): its own level too, or Blizzard's skull
	-- alone. It took your level up to 0.99.131: a wrong number for a target the live frame shows as a skull
	-- (2026-11-15). The sample "Trigg" keeps yours.
	ShowLevel(t, P.LevelFor("target", level))
	-- Blizzard's strip: hidden under a box of ours (UnitFrames.lua HideStrip); with Off its own weak glow, in the
	-- selection colour Camelot gives a hostile player (an NPC: its reaction's)
	if on and (npc and uf.nameBoxNpcs or uf.nameBoxPlayers) ~= "off" then t.strip:Hide()
	else
		local c = npc and NPC_STRIP[reaction] or NPC_STRIP.HOSTILE
		t.strip:SetVertexColor(c[1], c[2], c[3])
		t.strip:Show()
	end
	if npc then
		NpcNameBox(t, look, on, uf, reaction, uf.nameBoxNpcAlphaTarget)
		-- an NPC's portrait: 3D, or its face (Blizzard's and Class icon keep Blizzard's own, UnitFrames.lua ApplyPortrait)
		local mode, zoom = Look.PortraitMode(on and uf.portraitOthers or "portrait"), on and uf.portraitZoomOthers or 0
		if mode ~= "model" and mode ~= "face" then mode, zoom = "face", 0 end
		Portrait(view, t, mode, zoom, nil, "target", FACE_ICONS.target)
	else
		NameBox(t, look, on, uf, sampleColour, uf.nameBoxAlphaTarget, sampleClass)
		Portrait(view, t, on and uf.portraitOthers or "portrait", on and uf.portraitZoomOthers or 0, sampleClass, "target", FACE_ICONS.target)
	end
	Name(t, Safe(UnitName, "target") or "Trigg", uf, on)

	-- its target: a hostile NPC in the reaction colour, hung off the target frame where the real one hangs (Blizzard's
	-- own point, plus the offsets)
	local tot = view.tot
	local hostile = Look.Hostile()
	if on and uf.reactionHealth then Look.Paint(tot.health, look, hostile[1], hostile[2], hostile[3])
	elseif ownTexture then Look.Paint(tot.health, look, green[1], green[2], green[3])
	else Look.Paint(tot.health, look) end
	ClearStatusText(tot.health)
	ClearStatusText(tot.mana)
	Portrait(view, tot, "portrait", 0, nil, nil, FACE_ICONS.tot)
	-- A name that fits the 68 wide name Blizzard gives the target of target (TargetFrame.xml): the live frame cuts a
	-- longer one the same way ("Swinging Villager" showed cut, UI check 0.92.2-0.92.9).
	Name(tot, "Defias Thug", uf, on)
	if not (totBase and CopyPlace(TargetFrameToT, tot, { [TargetFrame] = t }, { totBase[1], totBase[2], totBase[3], totBase[4] + totX, totBase[5] + totY })) then
		tot:ClearAllPoints()
		tot:SetPoint("TOPRIGHT", t, "BOTTOMRIGHT", totX, totY)
	end

	-- Test mode: the focus and party stand-ins (the Frames page), your own buffs (the Auras page); built on first use
	if stand and not view.standIns then BuildStandIns(view) end
	if stand then DrawStandIns(view, uf, on, look, level) elseif view.standIns then HideStandIns(view) end
	local own = P.testMode and not view.static
	if own and not view.ownRow then BuildOwnRow(view) end
	if own then DrawOwnRow(view, auras)
	elseif view.ownRow then
		view.ownRow:Hide()
		view.ownRow.started = nil
	end

	-- the aura rows: placed here, kept alive by Tick
	local frames = { debuffs = t, buffs = t, tot = tot }
	for kind, row in pairs(view.rows) do
		local settings = auras[kind]
		if auras.enabled and settings and settings.shown ~= false then
			PlaceRow(row, frames[kind], settings)
			row:Show()
		else
			row:Hide()
		end
	end
	ShowPicks(view, on)
	if view.focused and view.numbers[view.focused] then CopyGhost(view.ghost, view.numbers[view.focused].text) end
	Tick(view)
end

function P.Refresh()
	for _, view in ipairs(previews) do RefreshView(view) end
end

-- One target frame alone (the class colour windows, Modules/UnitFrames/ClassColors.lua): a player of class, drawn
-- with uf (the settings, or a draft over them) as the page's preview draws its target.
function P.BuildOne(parent)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetClipsChildren(true)
	holder.target = BuildFrame(holder, "target")
	return holder
end

function P.DrawOne(holder, class, uf, name)
	local on = uf.enabled
	local look = on and uf or BLIZZARD_LOOK
	local t = holder.target
	-- the name where the offsets put it on the live target (OffsetNames)
	Layout(t, on and uf.nameOffsetX or 0, on and uf.nameOffsetY or 0, on and uf or nil)
	t:ClearAllPoints()
	t:SetPoint("CENTER", holder, "CENTER", 0, 0)
	local colour = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	local green = Look.Friendly()
	if on and uf.classHealth and colour then PaintClass(t.health, look, uf, class, colour)
	elseif look.healthTexture ~= Look.UNCHANGED then Look.Paint(t.health, look, green[1], green[2], green[3])
	else Look.Paint(t.health, look) end
	SetStatusText(t.health, 134, 134, true)
	SetStatusText(t.mana, 156, 156, true)
	ShowLevel(t, Safe(UnitLevel, "player") or 20) -- a sample
	if t.strip then t.strip:Hide() end
	NameBox(t, look, on, uf, colour, uf.nameBoxAlphaTarget, class)
	-- the class's icon (a sample has no unit for a portrait), at other players' zoom
	Portrait(holder, t, "icon", on and uf.portraitZoomOthers or 0, class, nil)
	Name(t, name or class, uf, on)
end

-- One target frame alone with an NPC of reaction (the NPC name box colors window): its bar as the live one with NPCs
-- by reaction (a tagged mob's bar keeps its hostile colour), the NPCs' name box, a stand-in face and name.
local NPC_SAMPLES = {
	FRIENDLY = { "Innkeeper", "Achievement_Character_Dwarf_Male" }, NEUTRAL = { "Plainstrider", "Ability_Hunter_Pet_TallStrider" },
	HOSTILE = { "Defias Thug", "Achievement_Character_Human_Male" }, TAPPED = { "Mottled Boar", "Ability_Hunter_Pet_Boar" },
}
function P.DrawOneNpc(holder, reaction, uf)
	local on = uf.enabled
	local look = on and uf or BLIZZARD_LOOK
	local t = holder.target
	Layout(t, on and uf.nameOffsetX or 0, on and uf.nameOffsetY or 0, on and uf or nil)
	t:ClearAllPoints()
	t:SetPoint("CENTER", holder, "CENTER", 0, 0)
	local green = Look.Friendly()
	if on and uf.reactionHealth then Look.Paint(t.health, look, Look.ReactionBase(uf, reaction == "TAPPED" and "HOSTILE" or reaction))
	elseif look.healthTexture ~= Look.UNCHANGED then Look.Paint(t.health, look, green[1], green[2], green[3])
	else Look.Paint(t.health, look) end
	SetStatusText(t.health, 134, 134, true)
	SetStatusText(t.mana, 156, 156, true)
	ShowLevel(t, Safe(UnitLevel, "player") or 20) -- a sample
	if t.strip then t.strip:Hide() end
	NpcNameBox(t, look, on, uf, reaction, uf.nameBoxNpcAlphaTarget)
	local sample = NPC_SAMPLES[reaction] or NPC_SAMPLES.HOSTILE
	Portrait(holder, t, "face", 0, nil, nil, ICONS .. sample[2])
	Name(t, sample[1], uf, on)
end

-- The built previews (docs/harness/fixes0801.lua).
function P.Views() return previews end

-- Test mode on the Unit frames page (Modules/UnitFrames/UnitFrames.lua tests.frames): the focus and party stand-ins on,
-- their health and power moving through one ticker; off takes them away and stops it.
function P.SetStandIns(on)
	on = on and true or false
	if standTicker then standTicker:Cancel() standTicker = nil end
	P.standIns = on
	if on then standTicker = C_Timer.NewTicker(STAND_IN_STEP, StandTick) end
	P.Refresh()
end

-- The stand-in frames ({ focus, party1, party2 }, each with its health bar), nil before their first use.
function P.StandIns()
	for _, view in ipairs(previews) do
		if view.standIns then return view.standIns end
	end
end

-- Whether a stand-in is on screen now (the test contract's Shown).
function P.StandInsShown()
	if not P.standIns then return false end
	for _, view in ipairs(previews) do
		if view.standIns and view:IsVisible() and view.standIns.focus:IsShown() then return true end
	end
	return false
end

-- Your own buffs on screen now (the auras test's Shown reads this with the strip).
function P.OwnRowShown()
	for _, view in ipairs(previews) do
		if view.ownRow and view.ownRow:IsShown() and view:IsVisible() then return true end
	end
	return false
end
