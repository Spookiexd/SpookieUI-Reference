-- The art kit of the Dungeon quests / Dungeon loot panel in Blizzard's Looking For Group window (v3,
-- docs/mockups/lfg-dungeon-v3.html, its Spec section): every surface is art Blizzard's own Forever frames draw (the
-- Group Browser, the Who list, Legacy Challenges, the quest map) or one of our generated files (Media/LFG, made by
-- docs/mockups/lfg-dungeon-v3/make-assets.js). The rule behind each piece: a 1x texture is never drawn larger than its
-- size; 2x members are drawn at about half their pixels; a stretched piece is three-sliced (SetTexCoord inside the
-- atlas) so its caps stay native.
--
-- Atlases are asked for by their plain names, as Blizzard's Forever code does (Blizzard_LegacyChallengeCategoryList.lua:
-- "Legacy-Challenge-Left-Sub-Tab"); the client picks its c60 member. Being in wago's atlas table proves nothing on the
-- live client (rulebook: groupfinder-roles-background-c60 and the c60 portrait dragons were absent), so every piece is a
-- chain - the first source the client has wins - and /spookie lfgprobe lists what each piece drew with.
--
-- Also here: the panel's fonts and motion helpers (ns.Motion underneath; nothing animates in combat but a press, and
-- Reduce motion is the end state), the item slot with its loading spinner, the model box, Blizzard's red button and
-- the top tab, and the watcher for items still loading. DungeonsFinder.lua, DungeonsFinderZoom.lua,
-- DungeonsFinderPath.lua, DungeonLoot.lua, DungeonsFinderForMe.lua and LibraryBooks.lua build with it.

local _, ns = ...

local Art = {}
ns.LFGArt = Art

local Guard = ns.Guard("dungeon quests tab")

local LFG = ns.Style.MEDIA .. "LFG\\"
Art.FILE = {
	dragon = LFG .. "BossDragon.png", -- UI-TargetingFrame-Elite's dragon and portrait ring, cut out (128 x 128)
	dragonRare = LFG .. "BossDragonRare.png", -- the same cut of UI-TargetingFrame-Rare, silver
	ringFill = LFG .. "RingFill.png", -- a white anti-aliased annulus r 49..60 of 128: the progress ring's swipe
	spark = LFG .. "FlowSpark.png", -- 64 x 16 white gaussian spark: the light along the boss rail
	softDisc = LFG .. "SoftDisc.png", -- 64 x 64 soft white disc: the chosen medallion's warm light, the chain glow
	spinner = LFG .. "Spinner.png", -- 64 x 64 white 300-degree arc: an item still loading
	line = LFG .. "PathLine.png", -- 8 x 32: a 3-unit line with soft edges (tiles vertically)
	dash = LFG .. "PathDash.png", -- 8 x 16: the same line dashed 9 on / 7 off
}
Art.WHITE = "Interface\\Buttons\\WHITE8X8"
Art.MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- a white disc: round masks
Art.QUEST_BG = "Interface\\QuestFrame\\QuestBG" -- file 530420, the quest log's parchment (512 x 512)
Art.TOOLTIP_BORDER = "Interface\\Tooltips\\UI-Tooltip-Border" -- the classic tooltip border (BackdropTemplate edge file)
-- The Whole dungeon's dice: the sapphire d20 (INV_Misc_Dice_01, file 237284, a classic icon on Forever's build -
-- docs/mockups/lfg-dungeon-v3/art), the old brown cube (INV_Misc_Dice_02, file 237285) when the client lacks it.
Art.DICE = "Interface\\Icons\\INV_Misc_Dice_01"
Art.DICE_OLD = "Interface\\Icons\\INV_Misc_Dice_02"
function Art.SetDice(texture)
	if texture:SetTexture(Art.DICE) ~= false then return Art.DICE end
	if texture:SetTexture(Art.DICE_OLD) ~= false then return Art.DICE_OLD end
	texture:SetTexture(Art.UNKNOWN_ICON)
	return Art.UNKNOWN_ICON
end
Art.TICK = "Interface\\RaidFrame\\ReadyCheck-Ready"
Art.NOT_READY = "Interface\\RaidFrame\\ReadyCheck-NotReady"
Art.QUEST_AVAILABLE = "Interface\\GossipFrame\\AvailableQuestIcon"
Art.QUEST_ACTIVE = "Interface\\GossipFrame\\ActiveQuestIcon"
Art.UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
Art.ROCK = "Interface\\FrameGeneral\\UI-Background-Rock"

-- Inks: Blizzard's NORMAL (gold), HIGHLIGHT (white), DISABLED (grey); white at 0.88 for second lines; DESIGN.md's light
-- red for "red" difficulty on a dark inset; parchment ink.
Art.GOLD, Art.WHITE_INK, Art.GREY = { 1, 0.82, 0 }, { 1, 1, 1 }, { 0.62, 0.62, 0.62 }
Art.HI = { 1, 1, 1, 0.88 }
Art.GREEN = { 0.25, 0.75, 0.25 }
Art.LIGHT_RED = { 1, 0.45, 0.4 }
Art.INK, Art.INK2 = { 0.19, 0.12, 0.06 }, { 0.55, 0.35, 0.08 }

-- Each piece: a chain of sources. atlas (+ sub = the part of the atlas, as fractions l, r, t, b; flip = upside down),
-- file (+ coords), solid (a flat colour, the last resort). color: a vertex colour for that source only.
local ART = {
	inset = { { atlas = "groupfinder-background" }, { solid = { 0.055, 0.05, 0.045, 1 } } },
	-- The Legacy windows' material (Blizzard_LegacySystem/Blizzard_LegacyChallenges.xml, Blizzard_LegacyTree.xml):
	-- the window's background with its header band; the Legacy Tree's framed content area (A.LegacyFrame).
	legacyBack = { { atlas = "Legacy-Challenge-BG" } },
	legacyFrame = { { atlas = "Legacy-Tree-Frame-background" } },
	-- The banner stone: the Who list's stone header, then our cut of Create Listing's header strip (docs/make-lfg-art.js),
	-- then a dark fill.
	stone = { { atlas = "groupfinder-stat-stonebg" }, { file = LFG .. "RolesBackground.png", coords = { 0, 449 / 512, 0, 91 / 128 } },
		{ solid = { 0.13, 0.11, 0.09, 1 } } },
	rule = { { atlas = "shop-list-rule" }, { solid = { 0.6, 0.48, 0.25, 0.35 } } },
	treeRow = { { atlas = "legacy-challenge-left-sub-tab" }, { solid = { 1, 1, 1, 0.04 } } },
	treeSel = { { atlas = "legacy-challenge-left-sub-tab-selected" }, { solid = { 1, 0.82, 0, 0.16 } } },
	head = { { atlas = "common-button-list-collapseexpand" }, { solid = { 0.2, 0.14, 0.06, 0.9 } } },
	plus = { { atlas = "common-button-list-plus" }, { file = "Interface\\Buttons\\UI-PlusButton-Up" } },
	minus = { { atlas = "common-button-list-minus" }, { file = "Interface\\Buttons\\UI-MinusButton-Up" } },
	card = { { atlas = "common-button-list-mid" }, { solid = { 1, 0.9, 0.7, 0.05 } } },
	cardHover = { { atlas = "common-button-list-mid-hover" }, { solid = { 1, 0.9, 0.7, 0.08 } } },
	row = { { atlas = "common-button-list-small" }, { solid = { 1, 0.9, 0.7, 0.05 } } },
	rowHover = { { atlas = "common-button-list-small-hover" }, { solid = { 1, 0.9, 0.7, 0.08 } } },
	rowSelected = { { atlas = "common-button-list-small-selected" }, { solid = { 1, 0.82, 0, 0.14 } } },
	strip = { { atlas = "legacy-challenge-cards-bar" }, { solid = { 1, 0.9, 0.7, 0.05 } } },
	stripHover = { { atlas = "legacy-challenge-cards-bar-hover" }, { solid = { 1, 0.9, 0.7, 0.08 } } },
	levelCircle = { { atlas = "legacy-tree-frame-level-circle" }, { solid = { 0, 0, 0, 0.45 } } },
	diamond = { { atlas = "legacy-rewards-tracker-diamond" }, { file = Art.FILE.softDisc, color = { 1, 0.82, 0, 1 } } },
	diamondOff = { { atlas = "legacy-rewards-tracker-diamond-disable" }, { file = Art.FILE.softDisc, color = { 0.5, 0.5, 0.5, 1 } } },
	rewardFrame = { { atlas = "legacy-rewards-tracker-icons-frame" }, { solid = { 0.6, 0.48, 0.25, 0.6 } } },
	rewardFrameOff = { { atlas = "legacy-rewards-tracker-icons-frame-disable" }, { solid = { 0.4, 0.4, 0.4, 0.6 } } },
	arrowLeft = { { atlas = "legacy-rewards-tracker-arrow-small-left" }, { file = "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up" } },
	check = { { atlas = "worldquest-tracker-checkmark" }, { file = Art.TICK } },
	questNormal = { { atlas = "QuestNormal" }, { file = Art.QUEST_AVAILABLE } },
	questTurnin = { { atlas = "QuestTurnin" }, { file = Art.QUEST_ACTIVE } },
	dungeon = { { atlas = "Dungeon" }, { file = "Interface\\Icons\\Achievement_Dungeon_ClassicDungeonMaster" } },
	-- a step not open yet (the chain pages, 2026-11-24): the group finder's own lock
	lock = { { atlas = "LFG-lock" }, { file = "Interface\\LFGFrame\\UI-LFG-ICON-LOCK" } },
	-- You are here on a Forever dungeon's minimap floor: the world map's own player pin (GroupMembersDataProvider.lua
	-- SetPinTexture("player", "UI-WorldMapArrow")), else the minimap's arrow.
	player = { { atlas = "UI-WorldMapArrow" }, { file = "Interface\\Minimap\\MinimapArrow" } },
	poi = { { atlas = "UI-QuestPoi-QuestNumber" }, { file = Art.MASK, color = { 0.12, 0.1, 0.07, 1 } } },
	poiSuper = { { atlas = "UI-QuestPoi-QuestNumber-SuperTracked" }, { file = Art.MASK, color = { 1, 0.82, 0, 1 } } },
	poiGlow = { { atlas = "UI-QuestPoi-OuterGlow" }, { file = Art.FILE.softDisc, color = { 1, 0.82, 0, 0.6 } } },
	taxi = { { atlas = "TaxiNode_Neutral" }, { atlas = "FlightMaster" }, { file = "Interface\\GossipFrame\\TaxiGossipIcon" } },
	divider = { { atlas = "legacy-tree-frame-divider-vertical" }, { solid = { 0.6, 0.48, 0.25, 0.35 } } },
	guideRing = { { atlas = "adventureguide-ring" }, { solid = { 0.6, 0.48, 0.25, 0.5 } } },
	border1 = { { atlas = "loottab-set-itemborder-white" }, { file = "Interface\\Common\\WhiteIconFrame" } },
	border2 = { { atlas = "loottab-set-itemborder-green" }, { file = "Interface\\Common\\WhiteIconFrame", color = { 0.12, 1, 0, 1 } } },
	border3 = { { atlas = "loottab-set-itemborder-blue" }, { file = "Interface\\Common\\WhiteIconFrame", color = { 0, 0.44, 0.87, 1 } } },
	border4 = { { atlas = "loottab-set-itemborder-purple" }, { file = "Interface\\Common\\WhiteIconFrame", color = { 0.64, 0.21, 0.93, 1 } } },
	favorite = { { atlas = "auctionhouse-icon-favorite" }, { file = "Interface\\Common\\FavoritesIcon" } },
	favoriteOff = { { atlas = "auctionhouse-icon-favorite-off" }, { file = "Interface\\Common\\FavoritesIcon", color = { 0.4, 0.4, 0.4, 1 } } },
	coinGold = { { atlas = "auctionhouse-icon-coin-gold" }, { file = "Interface\\MoneyFrame\\UI-GoldIcon" } },
	coinSilver = { { atlas = "auctionhouse-icon-coin-silver" }, { file = "Interface\\MoneyFrame\\UI-SilverIcon" } },
	coinCopper = { { atlas = "auctionhouse-icon-coin-copper" }, { file = "Interface\\MoneyFrame\\UI-CopperIcon" } },
	barYellow = { { atlas = "groupfinder-highlightbar-yellow" }, { file = "Interface\\QuestFrame\\UI-QuestLogTitleHighlight", color = { 1, 0.82, 0, 0.5 } } },
	barBlue = { { atlas = "groupfinder-highlightbar-blue" }, { file = "Interface\\QuestFrame\\UI-QuestLogTitleHighlight", color = { 0.4, 0.6, 1, 0.5 } } },
	redLeft = { { atlas = "128-redbutton-left" } },
	redCenter = { { atlas = "_128-redbutton-center" } },
	redRight = { { atlas = "128-redbutton-right" } },
	dropdown = { { atlas = "common-dropdown-b-button" }, { solid = { 0, 0, 0, 0.6 } } },
	-- The top tabs as Blizzard's PanelTopTabButtonTemplate draws them (SharedUIPanelTemplates.lua, PanelTopTabButtonMixin):
	-- the bottom-tab atlases upside down and cut to their top three quarters, SetTexCoord(0, 1, 1, 0.25) inside the atlas,
	-- at the atlas's own width and 3/4 of its height (never scaled: 0.64's 2/3-scale wing tabs were pixelated). There are
	-- no -c60 tab atlases on Forever (lfgprobe, 0.62.5). Without the atlas: a flat bronze piece.
	tabLeft = { { atlas = "uiframe-tab-left", top = true }, { solid = { 0.24, 0.18, 0.08, 1 } } },
	tabCenter = { { atlas = "_uiframe-tab-center", top = true }, { solid = { 0.16, 0.12, 0.06, 1 } } },
	tabRight = { { atlas = "uiframe-tab-right", top = true }, { solid = { 0.24, 0.18, 0.08, 1 } } },
	activeLeft = { { atlas = "uiframe-activetab-left", top = true }, { solid = { 0.45, 0.34, 0.12, 1 } } },
	activeCenter = { { atlas = "_uiframe-activetab-center", top = true }, { solid = { 0.3, 0.22, 0.08, 1 } } },
	activeRight = { { atlas = "uiframe-activetab-right", top = true }, { solid = { 0.45, 0.34, 0.12, 1 } } },
	-- Wave 5: the quest cards' party cell (Blizzard's quick-join group icon, the Group Finder's wait dot while a quest is
	-- being shared).
	groupIcon = { { atlas = "socialqueuing-icon-group" }, { file = Art.FILE.softDisc, color = { 0.8, 0.8, 0.8, 1 } } },
	waitDot = { { atlas = "groupfinder-waitdot" }, { file = Art.FILE.softDisc, color = { 1, 0.82, 0, 1 } } },
	-- Our generated files.
	ringFill = { { file = Art.FILE.ringFill } },
	softDisc = { { file = Art.FILE.softDisc } },
	spark = { { file = Art.FILE.spark } },
	spinner = { { file = Art.FILE.spinner }, { atlas = "auctionhouse-ui-loadingspinner" } },
	dragon = { { file = Art.FILE.dragon } },
	dragonRare = { { file = Art.FILE.dragonRare } },
}
Art.ART = ART
-- Atlases /spookie lfgprobe checks (each with the fallback its chain names).
Art.PROBE_ATLASES = { "groupfinder-background", "groupfinder-stat-stonebg", "shop-list-rule", "legacy-challenge-left-sub-tab",
	"legacy-challenge-left-sub-tab-selected", "common-button-list-collapseexpand", "common-button-list-plus", "common-button-list-minus",
	"common-button-list-mid", "common-button-list-mid-hover", "common-button-list-small", "common-button-list-small-hover",
	"common-button-list-small-selected", "legacy-challenge-cards-bar", "legacy-challenge-cards-bar-hover", "legacy-tree-frame-level-circle",
	"legacy-rewards-tracker-diamond", "legacy-rewards-tracker-diamond-disable", "legacy-rewards-tracker-icons-frame",
	"legacy-rewards-tracker-arrow-small-left", "worldquest-tracker-checkmark", "QuestNormal", "QuestTurnin", "Dungeon",
	"UI-QuestPoi-QuestNumber", "UI-QuestPoi-QuestNumber-SuperTracked", "UI-QuestPoi-OuterGlow", "TaxiNode_Neutral",
	"legacy-tree-frame-divider-vertical", "adventureguide-ring", "loottab-set-itemborder-white", "loottab-set-itemborder-green",
	"loottab-set-itemborder-blue", "loottab-set-itemborder-purple", "auctionhouse-icon-favorite", "auctionhouse-icon-coin-gold",
	"auctionhouse-icon-coin-silver", "auctionhouse-icon-coin-copper",
	"groupfinder-highlightbar-yellow", "groupfinder-highlightbar-blue", "128-redbutton-left", "_128-redbutton-center",
	"128-redbutton-right", "common-dropdown-b-button", "uiframe-tab-left", "uiframe-activetab-left", "common-sidetab",
	"Legacy-Challenge-BG", "Legacy-Tree-Frame-background", "socialqueuing-icon-group", "groupfinder-waitdot" }

local used = {} -- piece -> the source it drew with ("atlas name" / file / "colour" / "none"), for /spookie lfgprobe
Art.used = used

function Art.HasAtlas(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return type(info) == "table" and info or nil
end

-- Sets a piece on a texture from its chain (ART[piece], or the chain given); crop = { l, r, t, b }, the part of the
-- source to draw (fractions; for an atlas inside the atlas, as SetTexCoord after SetAtlas works). Returns the source
-- used ("none" when nothing was there).
function Art.Set(texture, piece, chain, crop)
	texture:SetTexCoord(0, 1, 0, 1)
	texture:SetVertexColor(1, 1, 1, 1)
	if texture.SetDesaturated then texture:SetDesaturated(false) end
	for _, source in ipairs(chain or ART[piece] or {}) do
		if source.atlas then
			local info = Art.HasAtlas(source.atlas)
			if info then
				texture:SetAtlas(source.atlas)
				texture.atlasW, texture.atlasH = info.width, info.height
				if source.top then
					texture:SetTexCoord(0, 1, 1, 0.25) -- Blizzard's top tab: upside down, its top three quarters
				elseif crop then
					texture:SetTexCoord(crop[1], crop[2], crop[3], crop[4])
				end
				if source.color then texture:SetVertexColor(unpack(source.color)) end
				used[piece or "?"] = source.atlas
				return source.atlas
			end
		elseif source.solid then
			texture:SetColorTexture(unpack(source.solid))
			texture.atlasW, texture.atlasH = nil, nil
			used[piece or "?"] = "colour"
			return "colour"
		elseif texture:SetTexture(source.file) ~= false then
			texture.atlasW, texture.atlasH = nil, nil
			local c = source.coords or crop
			if c then texture:SetTexCoord(c[1], c[2], c[3], c[4]) end
			if source.color then texture:SetVertexColor(unpack(source.color)) end
			used[piece or "?"] = source.file
			return source.file
		end
	end
	texture:SetTexture(nil)
	used[piece or "?"] = "none"
	return "none"
end

-- A texture with a piece on it.
function Art.Texture(parent, layer, piece, sub)
	local texture = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
	texture.source = Art.Set(texture, piece)
	return texture
end

function Art.Solid(parent, layer, r, g, b, a, sub)
	local texture = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub)
	texture:SetColorTexture(r, g, b, a)
	return texture
end

-- A colour gradient over a texture (WHITE8X8 under Blizzard's vertex-colour gradient). VERTICAL: from = bottom,
-- to = top; HORIZONTAL: from = left, to = right.
function Art.Gradient(texture, orientation, r, g, b, fromA, toA)
	texture:SetColorTexture(1, 1, 1, 1)
	if texture.SetGradient and CreateColor then
		local ok = pcall(texture.SetGradient, texture, orientation, CreateColor(r, g, b, fromA), CreateColor(r, g, b, toA))
		if ok then return end
	end
	texture:SetColorTexture(r, g, b, (fromA + toA) / 2)
end

-- Three-slicing: a piece stretched to its frame's width, its two caps at their native width (capUnits) and the middle
-- stretched (capFrac: the cap's share of the atlas width). Returns an object that sets alpha, visibility and colour on
-- the three together.
local Slice = {}
Slice.__index = Slice
function Slice:SetAlpha(a) for _, t in ipairs(self) do t:SetAlpha(a) end self.alpha = a end
function Slice:GetAlpha() return self.alpha or 1 end
function Slice:SetShown(on) for _, t in ipairs(self) do t:SetShown(on) end end
function Slice:Show() self:SetShown(true) end
function Slice:Hide() self:SetShown(false) end
function Slice:IsShown() return self[1]:IsShown() end
function Slice:SetVertexColor(...) for _, t in ipairs(self) do t:SetVertexColor(...) end end
function Slice:SetDesaturated(on) for _, t in ipairs(self) do t:SetDesaturated(on) end end
function Slice:SetBlendMode(mode) for _, t in ipairs(self) do t:SetBlendMode(mode) end end

function Art.Slice3(owner, layer, sub, piece, capUnits, capFrac)
	local s = setmetatable({}, Slice)
	local left, mid, right = owner:CreateTexture(nil, layer, nil, sub), owner:CreateTexture(nil, layer, nil, sub), owner:CreateTexture(nil, layer, nil, sub)
	s[1], s[2], s[3] = left, mid, right
	local source = Art.Set(left, piece, nil, { 0, capFrac, 0, 1 })
	Art.Set(mid, piece, nil, { capFrac, 1 - capFrac, 0, 1 })
	Art.Set(right, piece, nil, { 1 - capFrac, 1, 0, 1 })
	s.source = source
	if source == "colour" or source == "none" then
		-- A flat fallback is one piece: the caps go.
		left:Hide()
		right:Hide()
		mid:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
		mid:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
		s[1], s[3] = mid, mid
		s.flat = true
		return s
	end
	left:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 0)
	left:SetWidth(capUnits)
	right:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, 0)
	right:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
	right:SetWidth(capUnits)
	mid:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
	mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
	return s
end

-- Three-slice caps in atlas pixels over the member's width (art.json of the mockup: the -c60-2x members).
Art.CAP = {
	card = { 11, 22 / 338 }, cardHover = { 11, 22 / 338 },
	row = { 10, 20 / 338 }, rowHover = { 10, 20 / 338 }, rowSelected = { 10, 20 / 338 },
	head = { 8, 16 / 128 },
	strip = { 12, 24 / 436 }, stripHover = { 12, 24 / 436 },
}
function Art.Sliced(owner, layer, sub, piece)
	local cap = Art.CAP[piece] or { 8, 0.1 }
	return Art.Slice3(owner, layer, sub, piece, cap[1], cap[2])
end

-- The Group Browser's dark painting inside an inset (3 in from its edges), cut to the inset's aspect around its centre
-- (SetTexCoord inside the atlas: never stretched). Black under it, so a missing atlas is still dark, never grey.
local INSET_ASPECT = 898 / 896 -- groupfinder-background-c60-2x
function Art.InsetBackground(frame, width, height)
	local black = frame:CreateTexture(nil, "BACKGROUND", nil, -2)
	black:SetColorTexture(0, 0, 0, 1)
	black:SetPoint("TOPLEFT", 3, -3)
	black:SetPoint("BOTTOMRIGHT", -3, 3)
	local texture = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
	texture:SetPoint("TOPLEFT", 3, -3)
	texture:SetPoint("BOTTOMRIGHT", -3, 3)
	local k = (width - 6) / (height - 6)
	local crop
	if k < INSET_ASPECT then
		local u = k / INSET_ASPECT
		crop = { (1 - u) / 2, (1 + u) / 2, 0, 1 }
	else
		local v = INSET_ASPECT / k
		crop = { 0, 1, (1 - v) / 2, (1 + v) / 2 }
	end
	texture.source = Art.Set(texture, "inset", nil, crop)
	texture.crop = crop
	return texture
end

-- The Legacy Tree's framed content area (LegacyTreePageTemplate's Background, Legacy-Tree-Frame-background: a thin
-- bronze line with gold filigree in its corners round a warm dark field) cut out of the atlas and nine-sliced over a
-- frame: the corners at their native size (48 pixels of the 2x member = 24 units), the edges and the field stretched.
-- The box is measured on the 2x member (1626 x 1020, docs/mockups/lfg-dungeon-v3/art): the frame's outer line from
-- 243, 121 to 1620, 1014. Fractions of the member, so the 1x member (813 x 510) cuts the same. Returns a Slice
-- (.source, .legacy) or nil when the client has no such atlas.
local FRAME_BOX = { l = 242 / 1626, r = 1621 / 1626, t = 120 / 1020, b = 1015 / 1020 }
local FRAME_CORNER_U, FRAME_CORNER_V, FRAME_CORNER = 48 / 1626, 48 / 1020, 24
function Art.LegacyFrame(frame, width, height)
	if not Art.HasAtlas(ART.legacyFrame[1].atlas) then return nil end
	local s = setmetatable({}, Slice)
	local B, cu, cv, c = FRAME_BOX, FRAME_CORNER_U, FRAME_CORNER_V, FRAME_CORNER
	local us = { B.l, B.l + cu, B.r - cu, B.r }
	local vs = { B.t, B.t + cv, B.b - cv, B.b }
	local xs = { 0, c, width - c, width }
	local ys = { 0, c, height - c, height }
	for row = 1, 3 do
		for col = 1, 3 do
			local t = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
			Art.Set(t, "legacyFrame", nil, { us[col], us[col + 1], vs[row], vs[row + 1] })
			t:SetPoint("TOPLEFT", frame, "TOPLEFT", xs[col], -ys[row])
			t:SetSize(xs[col + 1] - xs[col], ys[row + 1] - ys[row])
			s[#s + 1] = t
		end
	end
	s.source = ART.legacyFrame[1].atlas
	s.legacy = true
	return s
end

-- A frame made from a template that is useParentLevel="true" (InsetFrameTemplate, its NineSlice) keeps its parent's
-- level whatever SetFrameLevel asks (0.70.3 in game: both insets under the backdrop). Turned off, it takes the level it
-- is given. SimpleFrameAPIDocumentation: SetUsingParentLevel.
function Art.UseOwnLevel(frame)
	if frame and frame.SetUsingParentLevel then pcall(frame.SetUsingParentLevel, frame, false) end
end

-- InsetFrameTemplate's edges over a frame (its marble Bg hidden), a level above the frame's own; nil without the template.
function Art.InsetEdges(parent, above)
	local ok, edges = pcall(CreateFrame, "Frame", nil, parent, "InsetFrameTemplate")
	if not (ok and type(edges) == "table") then return nil end
	Art.UseOwnLevel(edges)
	edges:SetAllPoints()
	if type(edges.Bg) == "table" and edges.Bg.Hide then edges.Bg:Hide() end
	edges:SetFrameLevel((above or parent):GetFrameLevel() + 2)
	return edges
end

-- Blizzard's Listing divider (shop-list-rule) as a rule of the height given.
function Art.Rule(parent, layer, height)
	local rule = parent:CreateTexture(nil, layer or "ARTWORK")
	rule.source = Art.Set(rule, "rule")
	if rule.source == "colour" then rule:SetHeight(1) else rule:SetHeight(height or 7) end
	rule:SetAlpha(0.85)
	return rule
end

-- A line 3 units across: solid (PathLine.png, soft-edged) or dashed (PathDash.png, 9 on / 7 off), the file repeated
-- along it (texture coordinates past 1 with REPEAT; a horizontal line turns the file on its side). Without the files
-- a flat line. length: units along it. The texture is drawn texture.thick across (8 with the files, 3 without).
function Art.Line(texture, dashed, vertical, length, r, g, b, a)
	local file = dashed and Art.FILE.dash or Art.FILE.line
	local period = dashed and 16 or 32
	if texture:SetTexture(file, "REPEAT", "REPEAT") ~= false then
		-- Drawn at the file's own 8 units across (its 3-unit core in the middle), so 1:1 along it too.
		local n = math.max(1, length) / period
		if vertical then texture:SetTexCoord(0, 1, 0, n) else texture:SetTexCoord(0, 0, 1, 0, 0, n, 1, n) end
		texture:SetVertexColor(r, g, b, a)
		texture.dashed = dashed
		texture.thick = 8
		return
	end
	texture:SetTexCoord(0, 1, 0, 1)
	texture:SetColorTexture(r, g, b, dashed and a * 0.5 or a)
	texture:SetVertexColor(1, 1, 1, 1)
	texture.dashed = false
	texture.thick = 3
end

-- A dark edge over a list's edge that has more (black, alpha 0 -> 0.9 toward the edge).
function Art.EdgeFade(parent, top, height)
	local fade = parent:CreateTexture(nil, "OVERLAY", nil, 6)
	fade:SetHeight(height)
	if top then Art.Gradient(fade, "VERTICAL", 0, 0, 0, 0, 0.9) else Art.Gradient(fade, "VERTICAL", 0, 0, 0, 0.9, 0) end
	fade.edgeFade = true -- UI/SelfTest.lua: it shades the rows under it by design, it does not cover them
	fade:Hide()
	return fade
end

--------------------------------------------------------------------------------
-- Fonts
--------------------------------------------------------------------------------

Art.fontsUsed = {} -- font object -> size drawn, for /spookie lfgprobe

-- A font string over one of Blizzard's font objects (file, outline and colour stay theirs) at the spec's size.
function Art.Font(parent, layer, object, size)
	local fs = parent:CreateFontString(nil, layer or "ARTWORK", object)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	local file, objSize, flags = fs:GetFont()
	if size and type(file) == "string" then fs:SetFont(file, size, flags or "") end
	Art.fontsUsed[object] = size or objSize or true
	return fs
end

function Art.Truncated(fs)
	return fs.IsTruncated and fs:IsTruncated() and true or false
end

-- A text's own width, unbounded by the width set on it.
function Art.TextWidth(fs)
	local ok, width = pcall(fs.GetUnboundedStringWidth, fs)
	if not ok or type(width) ~= "number" then width = fs:GetStringWidth() end
	return math.ceil(width or 0)
end

function Art.Color(fs, color, alpha)
	fs:SetTextColor(color[1], color[2], color[3], alpha or color[4] or 1)
end

--------------------------------------------------------------------------------
-- Motion (docs/DESIGN.md section 3; the v3 spec's Motion table)
--------------------------------------------------------------------------------

function Art.Linear(t) return t end
function Art.EaseOut(t) return 1 - (1 - t) ^ 4 end -- cubic-bezier(0.23, 1, 0.32, 1), Motion.EaseOutStrong
function Art.EaseIn(t) return t * t end -- leaving: cubic-bezier(0.4, 0, 1, 1)
-- Moving between two places on screen (the tree's selection, the roster's glide): a cubic ease in and out, so it
-- starts and lands softly.
function Art.EaseInOut(t)
	if t < 0.5 then return 4 * t * t * t end
	return 1 - (-2 * t + 2) ^ 3 / 2
end

-- A cubic Bezier easing (x1, y1, x2, y2), as CSS gives it: x(t) solved by Newton's method, then y(t).
function Art.Bezier(x1, y1, x2, y2)
	local function Sample(t, a, b) return 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t end
	local function Slope(t, a, b) return 3 * (1 - t) * (1 - t) * a + 6 * (1 - t) * t * (b - a) + 3 * t * t * (1 - b) end
	return function(x)
		if x <= 0 then return 0 end
		if x >= 1 then return 1 end
		local t = x
		for _ = 1, 6 do
			local slope = Slope(t, x1, x2)
			if math.abs(slope) < 1e-6 then break end
			t = t - (Sample(t, x1, x2) - x) / slope
		end
		t = math.max(0, math.min(1, t))
		return Sample(t, y1, y2)
	end
end

function Art.Clamp01(v) return v < 0 and 0 or (v > 1 and 1 or v) end
function Art.Lerp(a, b, t) return a + (b - a) * t end
-- How far a part of a tween has got: seconds since the tween started, the part's start and length.
function Art.Part(seconds, from, length) return Art.Clamp01((seconds - from) / length) end

-- No motion: in combat (nothing animates that the player did not just click) or with Reduce motion.
function Art.Quiet()
	return InCombatLockdown() or (ns.Motion and ns.Motion.reduced) and true or false
end

-- A tween (UI/Motion.lua's Run: a newer one in the same owner and slot takes over where the old one is). step gets the
-- eased progress 0..1 (ease: Art.EaseOut when left out). Quiet: the end state at once. feedback: a press, which plays in
-- combat too (not with Reduce motion).
function Art.Animate(owner, slot, duration, delay, step, done, ease, feedback)
	local Motion = ns.Motion
	-- A press plays in combat (only Reduce motion stops it); everything else is Art.Quiet's.
	local quiet
	if feedback then quiet = Motion and Motion.reduced else quiet = Art.Quiet() end
	if not (Motion and Motion.Run) or quiet or not duration or duration <= 0 then
		if Motion and Motion.Stop then Motion.Stop(owner, slot) end
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, delay or 0, step, done, ease or Art.EaseOut)
end

-- A tween given the seconds since it started instead of a progress (choreography with parts): total seconds.
function Art.Timeline(owner, slot, total, step, done)
	Art.Animate(owner, slot, total, 0, function(p) step(p * total, p >= 1) end, done, Art.Linear)
end

function Art.Stop(owner, slot)
	if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(owner, slot) end
end

-- The hover art's cross-fade (in 120 ms, out 100 ms) up to its strength (1 when not given); none in combat or with
-- Reduce motion.
function Art.HoverFade(owner, art, on, strength)
	local from = art:GetAlpha() or 0
	Art.Animate(owner, "hover", on and 0.12 or 0.1, 0, function(p) art:SetAlpha(Art.Lerp(from, on and (strength or 1) or 0, p)) end)
end

--------------------------------------------------------------------------------
-- Pieces
--------------------------------------------------------------------------------

function Art.HideTip(owner)
	if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
	if ns.Tip then ns.Tip:Hide(owner) end -- the Path view's text tips are SpookieUI's own (UI/Tip.lua)
end

-- The game's quest-difficulty colour for a level (gold when not known); "red" lifted to DESIGN.md's light red, which
-- can be read on a dark inset.
function Art.Difficulty(level)
	if type(level) ~= "number" or not GetQuestDifficultyColor then return 1, 0.82, 0 end
	local ok, color = pcall(GetQuestDifficultyColor, level)
	if ok and type(color) == "table" and type(color.r) == "number" then
		if color.r > 0.9 and color.g < 0.3 and color.b < 0.3 then return Art.LIGHT_RED[1], Art.LIGHT_RED[2], Art.LIGHT_RED[3] end
		return color.r, color.g, color.b
	end
	return 1, 0.82, 0
end

-- "1 quest", "3 quests".
function Art.Plural(count, one, many) return ("%d %s"):format(count, count == 1 and one or many) end

Art.Hex = ns.Hex -- the shared one (UI/Style.lua), kept as an export for the LFG files

-- An item quality's colour (white when not known).
function Art.QualityColor(quality)
	if type(quality) ~= "number" then return 1, 1, 1 end
	if C_Item and C_Item.GetItemQualityColor then
		local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
		if ok and type(r) == "number" then return r, g, b end
	end
	local colors = rawget(_G, "ITEM_QUALITY_COLORS")
	local c = type(colors) == "table" and colors[quality]
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b end
	return 1, 1, 1
end

-- An item slot: black, the icon 2 in, the loot tab's quality border (loottab-set-itemborder-*), and while the client
-- has not answered for the item, Blizzard-style loading: the white border at 0.35 and our spinner turning (an
-- AnimationGroup Rotation, 1.2 s, linear, looping; still with Reduce motion). Tooltip, shift-click links it.
local function SlotEnter(self)
	if not self.itemID then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(self.itemID)
	if self.extraTip then GameTooltip:AddLine(self.extraTip, 0.62, 0.62, 0.62, true) end
	GameTooltip:Show()
end

local function SlotClick(self)
	if not self.itemID then return end
	if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
		local _, link = C_Item.GetItemInfo(self.itemID)
		if link then ChatEdit_InsertLink(link) end
	end
end

function Art.ItemSlot(parent, size)
	local slot = CreateFrame("Button", nil, parent)
	slot:SetSize(size, size)
	slot.bg = Art.Solid(slot, "BACKGROUND", 0, 0, 0, 1)
	slot.bg:SetAllPoints()
	slot.icon = slot:CreateTexture(nil, "ARTWORK")
	slot.icon:SetPoint("TOPLEFT", 2, -2)
	slot.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	slot.border = slot:CreateTexture(nil, "OVERLAY")
	slot.border:SetAllPoints()
	slot.spinner = slot:CreateTexture(nil, "OVERLAY", nil, 2)
	slot.spinner:SetSize(math.min(20, size - 6), math.min(20, size - 6))
	slot.spinner:SetPoint("CENTER")
	Art.Set(slot.spinner, "spinner")
	slot.spinner:SetVertexColor(Art.GOLD[1], Art.GOLD[2], Art.GOLD[3], 1)
	slot.spinner:Hide()
	local group = slot.spinner.CreateAnimationGroup and slot.spinner:CreateAnimationGroup()
	if group then
		local turn = group:CreateAnimation("Rotation")
		if turn then
			turn:SetDegrees(-360)
			turn:SetDuration(1.2)
			if turn.SetOrigin then turn:SetOrigin("CENTER", 0, 0) end
		end
		group:SetLooping("REPEAT")
		slot.spin = group
	end
	slot.count = slot:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	slot.count:SetPoint("BOTTOMRIGHT", -2, 2)
	slot:SetScript("OnEnter", SlotEnter)
	slot:SetScript("OnLeave", Art.HideTip)
	slot:SetScript("OnClick", SlotClick)
	return slot
end

-- An item slot's quality border: the piece on it, placed for its art. The loot-tab borders (loottab-set-itemborder-*)
-- draw their line inside a wide transparent margin - Blizzard puts one 40 across around a 28 icon
-- (Blizzard_Collections Blizzard_Wardrobe_Sets.xml) - so one stretched over the slot drew its line well inside the
-- icon and the icon stood out past it (report 20261013-185006). It goes at that ratio round the icon, centred: the
-- line on the icon's edge. A file border (WhiteIconFrame) has no margin: over the slot as before. Used by the Sleeping
-- Bag's slots (SleepingBag.lua SetSlot); Art.SetSlotItem's slots keep the border over the slot (For me's large slot
-- would reach past its inset by the art's margin - docs/harness group finder tab).
function Art.SetBorder(slot, piece)
	local border = slot.border
	local source = Art.Set(border, piece)
	border:ClearAllPoints()
	if border.atlasW then
		-- The icon is 2 in on every side (ItemSlot, SleepingBag NewSlot): the slot's own size, never the icon's anchored width
		local inner = (slot.size or slot:GetWidth() or 0) - 4
		border:SetSize(inner * 40 / 28, inner * 40 / 28)
		border:SetPoint("CENTER", slot.icon or slot, "CENTER", 0, 0)
	else
		border:SetAllPoints(slot)
	end
	return source
end

-- An item on a slot: its icon (the client's, else the instant one, else the question mark) and its quality border.
-- loading: the client has not answered yet - its icon (GetItemIconByID answers at once) under the white border at
-- 0.35, the spinner only when there is no icon either; spin: the spinner even with an icon (the loot list's rows, as
-- the spec draws them).
function Art.SetSlotItem(slot, itemID, icon, quality, count, loading, spin)
	slot.itemID = itemID
	slot.count:SetText((count or 1) > 1 and count or "")
	if loading and icon and not spin then
		if slot.spin then slot.spin:Stop() end
		slot.spinner:Hide()
		slot.icon:SetTexture(icon)
		Art.Set(slot.border, "border1")
		slot.border:SetAlpha(0.35)
		slot.loading = true
		return
	end
	if loading then
		slot.icon:SetTexture(nil)
		Art.Set(slot.border, "border1")
		slot.border:SetAlpha(0.35)
		slot.spinner:Show()
		if slot.spin and not (ns.Motion and ns.Motion.reduced) and not slot.spin:IsPlaying() then slot.spin:Play() end
		slot.loading = true
		return
	end
	if slot.spin then slot.spin:Stop() end
	slot.spinner:Hide()
	slot.loading = false
	slot.icon:SetTexture(icon or Art.UNKNOWN_ICON)
	local q = type(quality) == "number" and quality or 1
	slot.border:SetAlpha(1)
	if q >= 2 and q <= 4 then
		Art.Set(slot.border, "border" .. q)
	else
		Art.Set(slot.border, "border1")
		if q ~= 1 then slot.border:SetVertexColor(Art.QualityColor(q)) end
	end
	slot.quality = q
end

-- An item by id: the client's icon and quality when it has them (C_Item.GetItemInfoInstant answers at once for the
-- icon; quality needs the item loaded), else loading.
function Art.ItemFacts(itemID)
	if type(itemID) ~= "number" then return nil end
	local name, link, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(itemID)
	if not icon and C_Item.GetItemIconByID then
		local ok, instant = pcall(C_Item.GetItemIconByID, itemID)
		if ok then icon = instant end
	end
	if name == nil and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
	return { name = name, link = link, quality = quality, icon = icon, loaded = name ~= nil }
end

-- The model box (the quest zoom's and the loot view's): the dungeon's Encounter Journal painting faintly behind (0.38)
-- under a dark vignette, a PlayerModel, all clipped inside InsetFrameTemplate's edges; the plate at the bottom (a dark
-- fade, a rule, the name in gold, a line under it). The model never moves out of the box: it only fades and turns.
-- Framed whole by UI/ModelFit.lua (2026-10-09: heads were cut at the top) on every load and resize; a caller that sets
-- its own OnModelLoaded uses HookScript, so the fit stays.
function Art.ModelBox(parent, width, height, plateH)
	local box = CreateFrame("Frame", nil, parent)
	box:SetSize(width, height)
	local clip = CreateFrame("Frame", nil, box)
	clip:SetPoint("TOPLEFT", 3, -3)
	clip:SetPoint("BOTTOMRIGHT", -3, 3)
	clip:SetSize(width - 6, height - 6)
	clip:SetClipsChildren(true)
	box.clip = clip
	Art.Solid(clip, "BACKGROUND", 0.02, 0.016, 0.012, 1, -2):SetAllPoints()
	-- The vignette: the four edges darkened toward the edge.
	local edge = 26
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local t = clip:CreateTexture(nil, "BACKGROUND", nil, 1)
		if side == "TOP" or side == "BOTTOM" then
			t:SetPoint(side .. "LEFT")
			t:SetPoint(side .. "RIGHT")
			t:SetHeight(edge)
			Art.Gradient(t, "VERTICAL", 0, 0, 0, side == "TOP" and 0 or 0.7, side == "TOP" and 0.7 or 0)
		else
			t:SetPoint("TOP" .. side)
			t:SetPoint("BOTTOM" .. side)
			t:SetWidth(edge)
			Art.Gradient(t, "HORIZONTAL", 0, 0, 0, side == "LEFT" and 0.7 or 0, side == "LEFT" and 0 or 0.7)
		end
	end
	local ok, model = pcall(CreateFrame, "PlayerModel", nil, clip)
	if ok and type(model) == "table" then
		model:SetPoint("TOPLEFT", 0, 0)
		model:SetPoint("BOTTOMRIGHT", 0, (plateH or 40) - 10)
		model:SetSize(width - 6, height - 6 - (plateH or 40) + 10)
		ns.ModelFit.Attach(model)
		box.model = model
	end
	-- What stands in when there is no model: the quest mark, or the item, round.
	box.mark = clip:CreateTexture(nil, "ARTWORK")
	box.mark:SetSize(48, 48)
	box.mark:SetPoint("CENTER", 0, (plateH or 40) / 2)
	box.mark:Hide()
	-- The plate.
	local plate = CreateFrame("Frame", nil, clip)
	plate:SetPoint("BOTTOMLEFT", 0, 0)
	plate:SetPoint("BOTTOMRIGHT", 0, 0)
	plate:SetHeight(plateH or 40)
	plate:SetSize(width - 6, plateH or 40)
	if model then plate:SetFrameLevel(model:GetFrameLevel() + 2) end
	local shade = plate:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	Art.Gradient(shade, "VERTICAL", 0, 0, 0, 0.55, 0)
	plate.rule = Art.Rule(plate, "ARTWORK", 6)
	plate.rule:SetPoint("TOPLEFT", 10, 0)
	plate.rule:SetPoint("TOPRIGHT", -10, 0)
	plate.name = Art.Font(plate, "OVERLAY", "GameFontNormal", 13)
	plate.name:SetPoint("TOP", 0, -8)
	plate.name:SetWidth(width - 14)
	plate.name:SetJustifyH("CENTER")
	plate.role = Art.Font(plate, "OVERLAY", "GameFontHighlightSmall", 11)
	plate.role:SetPoint("TOP", 0, -25)
	plate.role:SetWidth(width - 14)
	plate.role:SetJustifyH("CENTER")
	Art.Color(plate.role, Art.HI)
	box.plate = plate
	-- InsetFrameTemplate's edges over it all.
	box.edges = Art.InsetEdges(box, plate)
	return box
end

-- Blizzard's red button (128-redbutton, the Catalog Shop's and Legacy's), 22 high: the left cap, the stretched middle
-- and the right cap at the height's scale; text in NORMAL, HIGHLIGHT on hover, DISABLED when off. Without the atlas:
-- UIPanelButtonTemplate.
local RED_LEFT, RED_RIGHT = 114 / 128, 292 / 128
local function RedState(self)
	local on = self:IsEnabled()
	for _, t in ipairs(self.pieces or {}) do
		t:SetDesaturated(not on)
		t:SetVertexColor(on and 1 or 0.6, on and 1 or 0.6, on and 1 or 0.6, 1)
	end
end
-- (height: other than the 22, UI/DarkPanel.lua)
function Art.RedButton(parent, text, width, height)
	height = height or 22
	if not Art.HasAtlas("128-redbutton-left") then
		local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
		button:SetSize(width, height)
		button:SetText(text)
		return button
	end
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width, height)
	local lw, rw = math.floor(RED_LEFT * height + 0.5), math.floor(RED_RIGHT * height + 0.5)
	local left = Art.Texture(button, "BACKGROUND", "redLeft")
	left:SetPoint("TOPLEFT")
	left:SetSize(lw, height)
	local right = Art.Texture(button, "BACKGROUND", "redRight")
	right:SetPoint("TOPRIGHT")
	right:SetSize(rw, height)
	local center = Art.Texture(button, "BACKGROUND", "redCenter")
	center:SetPoint("TOPLEFT", left, "TOPRIGHT", 0, 0)
	center:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", 0, 0)
	button.pieces = { left, center, right }
	-- Hover: the art again, added at 0.3.
	button.highlight = {}
	for i, piece in ipairs({ "redLeft", "redCenter", "redRight" }) do
		local glow = Art.Texture(button, "HIGHLIGHT", piece)
		glow:SetBlendMode("ADD")
		glow:SetAlpha(0.3)
		glow:SetAllPoints(button.pieces[i])
		button.highlight[i] = glow
	end
	local label = Art.Font(button, "OVERLAY", "GameFontNormal", 12)
	label:SetPoint("CENTER", 0, 0)
	label:SetJustifyH("CENTER")
	button:SetFontString(label)
	if GameFontNormal then button:SetNormalFontObject(GameFontNormal) end
	if GameFontHighlight then button:SetHighlightFontObject(GameFontHighlight) end
	if GameFontDisable then button:SetDisabledFontObject(GameFontDisable) end
	button:SetPushedTextOffset(1, -1)
	button:SetText(text)
	button:HookScript("OnEnable", RedState)
	button:HookScript("OnDisable", RedState)
	button.red = true
	return button
end

-- A top tab on the window's tab line (Quests / Path, the wings), PanelTopTabButtonTemplate's look (ART.tabLeft ...).
local TOP_TAB_HEIGHT = 0.75
function Art.TopTab(parent, height)
	local tab = CreateFrame("Button", nil, parent)
	tab:SetHeight(height)
	tab.pieces, tab.glow = {}, {}
	for _, part in ipairs({ "Left", "Center", "Right" }) do
		tab.pieces[part] = tab:CreateTexture(nil, "BACKGROUND")
		-- Blizzard's hover: the tab's own art again, added at 0.4.
		local glow = tab:CreateTexture(nil, "HIGHLIGHT")
		glow:SetBlendMode("ADD")
		glow:SetAlpha(0.4)
		tab.glow[part] = glow
	end
	tab.text = Art.Font(tab, "ARTWORK", "GameFontNormalSmall", 12)
	tab.text:SetPoint("CENTER", 0, -1)
	tab.text:SetJustifyH("CENTER")
	return tab
end

-- The tab's look, laid out as PanelTopTabButtonMixin does: each piece at its atlas size, three quarters of its height,
-- bottom-anchored; the edges past the tab by Blizzard's offsets (left -3 / right 7, active -1 / 8).
function Art.SetTabLook(tab, active, fallbackH)
	local prefix = active and "active" or "tab"
	local left, center, right = tab.pieces.Left, tab.pieces.Center, tab.pieces.Right
	fallbackH = fallbackH or (active and 29 or 26)
	for part, piece in pairs(tab.pieces) do
		Art.Set(piece, prefix .. part)
		Art.Set(tab.glow[part], "tab" .. part)
		tab.glow[part]:SetBlendMode("ADD")
		tab.glow[part]:SetAlpha(0.4)
		piece:ClearAllPoints()
		piece:SetHeight(piece.atlasH and piece.atlasH * TOP_TAB_HEIGHT or fallbackH)
	end
	left:SetWidth(left.atlasW or 4)
	right:SetWidth(right.atlasW or 4)
	left:SetPoint("BOTTOMLEFT", active and -1 or -3, 0)
	right:SetPoint("BOTTOMRIGHT", active and 8 or 7, 0)
	if not left.atlasW then left:SetPoint("BOTTOMLEFT", 0, 0) end
	if not right.atlasW then right:SetPoint("BOTTOMRIGHT", 0, 0) end
	center:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT")
	center:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
	for part, glow in pairs(tab.glow) do glow:ClearAllPoints() glow:SetAllPoints(tab.pieces[part]) end
	if active then tab.text:SetTextColor(1, 1, 1) else tab.text:SetTextColor(1, 0.82, 0) end
	tab.text:ClearAllPoints()
	tab.text:SetPoint("CENTER", 0, active and -1 or -4)
	tab.active = active
end

-- The quest's or NPC's Wowhead Forever page as a link to copy (the game cannot open a browser): a box over the button
-- with the link selected - Ctrl+C copies it and closes the box; Esc, Enter or a click elsewhere closes it too.
function Art.CopyBox(anchor, url, above)
	local box = anchor.copyBox
	if not box then
		box = CreateFrame("Frame", nil, anchor, "BackdropTemplate")
		box:SetFrameStrata("DIALOG")
		box:SetSize(330, 46)
		box:SetBackdrop({ bgFile = Art.WHITE, edgeFile = Art.WHITE, edgeSize = 1 })
		box:SetBackdropColor(0.06, 0.05, 0.04, 0.96)
		box:SetBackdropBorderColor(0.6, 0.47, 0.24, 0.9)
		box.hint = Art.Font(box, "ARTWORK", "GameFontDisableSmall", 11)
		box.hint:SetPoint("TOPLEFT", 8, -5)
		box.edit = CreateFrame("EditBox", nil, box, "InputBoxTemplate")
		box.edit:SetSize(312, 20)
		box.edit:SetPoint("BOTTOMLEFT", 12, 4)
		box.edit:SetAutoFocus(false)
		box.edit:SetScript("OnEscapePressed", function() box:Hide() end)
		box.edit:SetScript("OnEnterPressed", function() box:Hide() end)
		box.edit:SetScript("OnEditFocusLost", function() box:Hide() end)
		-- Typing must not change the link: any edit puts it back, selected.
		box.edit:SetScript("OnTextChanged", function(self, user) if user then self:SetText(box.url) self:HighlightText() end end)
		box.edit:SetScript("OnKeyDown", function(_, key)
			if key == "C" and IsControlKeyDown() then
				box.hint:SetText("|cff20ff20Copied|r - paste it in your browser")
				C_Timer.After(0.6, function() box:Hide() end)
			end
		end)
		anchor.copyBox = box
	end
	box.url = url
	box.hint:SetText("Ctrl+C to copy, then paste it in your browser")
	box:ClearAllPoints()
	-- Over the footer button by default: the panel's bottom edge is the window's.
	if above == false then box:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -4)
	else box:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 4) end
	box:Show()
	box.edit:SetText(url)
	box.edit:SetFocus()
	box.edit:SetCursorPosition(0)
	box.edit:HighlightText()
end
Art.WOWHEAD_NPC = "https://www.wowhead.com/forever/npc=%d"
Art.WOWHEAD_COMMENT = "https://www.wowhead.com/forever/npc=%d#comments:id=%d"

--------------------------------------------------------------------------------
-- Items arriving
--------------------------------------------------------------------------------

-- One watcher for items the client has not answered for yet (the reward cards, the quest zoom's rewards, Dungeon
-- loot's rows, For me's pass, the Library Books board). watch:Wait(id) puts an item on the waiting set;
-- GET_ITEM_INFO_RECEIVED / ITEM_DATA_LOAD_RESULT for a waited item that loaded takes it off, and onArrived(arrived) runs
-- once per delay seconds at most (0.2 when not given) with the ids that loaded (arrived[id] = true). A failed load is
-- remembered (watch.failed) and redraws nothing - the item stays waited for, in case a later answer loads it - unless
-- failsToo: then it is taken off and handed on too (arrived[id] = false), once; its owner leaves it out from then on.
-- Either way an item that never loads never redraws again and again. The events are listened to only while the owner
-- is visible (watch:Attach(owner) when the owner is built after the watcher; its OnShow / OnHide, which the game runs
-- when a parent shows or hides too, switch it); on showing, waited items the client has loaded meanwhile count as
-- arrived. guard: the caller's ns.Guard, so an error is labelled with its module (the kit's own when left out).
local ITEM_EVENTS = { "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }
local Watch = {}
Watch.__index = Watch

function Watch:Wait(id)
	if type(id) == "number" then self.waiting[id] = true end
end
function Watch:Clear() wipe(self.waiting) end
function Watch:Count()
	local n = 0
	for _ in pairs(self.waiting) do n = n + 1 end
	return n
end
function Watch:Attach(owner)
	if self.owner or not owner then return end
	self.owner = owner
	local listen, guard = self.Listen, self.guard
	owner:HookScript("OnShow", guard(function() listen(owner:IsVisible() and true or false) end))
	owner:HookScript("OnHide", guard(function() listen(false) end))
	listen(owner:IsVisible() and true or false)
end

function Art.WatchItems(owner, onArrived, delay, failsToo, guard)
	guard = guard or Guard
	local watch = setmetatable({ waiting = {}, failed = {}, guard = guard }, Watch)
	local frame = CreateFrame("Frame")
	local arrived, pending = {}, false
	local function Flush()
		pending = false
		if next(arrived) == nil then return end
		local batch = arrived
		arrived = {}
		onArrived(batch)
	end
	local function Arrive(id, success)
		if success == false then
			watch.failed[id] = true
			if not failsToo then return end
		else
			watch.failed[id] = nil
		end
		watch.waiting[id] = nil
		arrived[id] = success ~= false
		if pending then return end
		pending = true
		C_Timer.After(delay or 0.2, guard(Flush))
	end
	frame:SetScript("OnEvent", guard(function(_, _, id, success)
		if id and watch.waiting[id] then Arrive(id, success) end
	end))
	function watch.Listen(on)
		for _, event in ipairs(ITEM_EVENTS) do
			if C_EventUtils.IsEventValid(event) then
				if on then frame:RegisterEvent(event) else frame:UnregisterEvent(event) end
			end
		end
		if on and C_Item.IsItemDataCachedByID then
			for id in pairs(watch.waiting) do
				local ok, cached = pcall(C_Item.IsItemDataCachedByID, id)
				if ok and cached == true then Arrive(id, true) end
			end
		end
	end
	watch.frame = frame
	watch:Attach(owner)
	return watch
end

--------------------------------------------------------------------------------
-- A creature's model id from the client itself
--------------------------------------------------------------------------------

-- The display id of an npc the data has none for (Forever's own raid bosses: no site lists their models; reports
-- 20261223-170848 / -170903 / -171156, "the portraits I asked for isn't here"). A model box of our own, 1 x 1 and
-- unseen, is set to one creature at a time (PlayerModel:SetCreature) and asked what it shows (:GetDisplayInfo) -
-- at once, when its model has loaded (OnModelLoaded: the id comes with the load, UI/ModelFit.lua's header) and after
-- DISPLAY_WAIT s at the latest. An answer is kept for the session and the open window drawn again; a creature the
-- client does not answer for twice is left alone. Art.LearnDisplay: a model of ours that loaded a creature tells
-- what it shows. Every answer is one line in the plan's trace for the next report.
-- 0.99.618 (report 20261223-223200, "...", -223236 "all have the same
-- wrong icon"): a box that held another creature answered with THAT one's display until its own model had loaded -
-- Elder Tangleclaw took Chillhowl's 141938, twelve of Hyjal's bosses Umbrinoth's 144614 (dungeons.planTrace). So every
-- creature gets a box of its own, never used again, and only a box that said its model loaded is believed.
local displayOf, displayTries, displayQueue, displayBox, displayNow, displayToken = {}, {}, {}, nil, nil, nil
Art.DISPLAY_WAIT = 3
local function DisplayTrace(text)
	local Trace = ns.DungeonGuide and ns.DungeonGuide.Trace
	if Trace then Trace(text) end
end
local redrawAsked = false
local function DisplayRedraw()
	if redrawAsked or not (C_Timer and C_Timer.After) then return end
	redrawAsked = true
	C_Timer.After(0.2, Guard(function()
		redrawAsked = false
		local K = ns.DungeonFinderKit
		local panel = K and K.OpenPanel and K.OpenPanel()
		if not (panel and panel:IsVisible()) then return end
		if panel.finder and K.Render then K.Render(panel.finder) elseif K.DrawList then K.DrawList(panel) end
	end))
end
function Art.LearnDisplay(npc, display)
	if type(npc) ~= "number" or not (ns.IsPlain(display) and type(display) == "number" and display > 0) then return false end
	if displayOf[npc] == display then return true end
	displayOf[npc] = display
	DisplayTrace(("portrait: npc %d shows display %d"):format(npc, display))
	DisplayRedraw()
	return true
end
local DisplayNext
local function DisplayRead(final, loaded)
	local npc, box = displayNow, displayBox
	if not (npc and box) then return end
	local ok, display = false, nil
	if loaded then ok, display = pcall(box.GetDisplayInfo, box) end
	if ok and Art.LearnDisplay(npc, display) then
		displayNow, displayToken = nil, nil
		DisplayNext()
	elseif final then
		displayNow, displayToken = nil, nil
		displayTries[npc] = (displayTries[npc] or 0) + 1
		if displayTries[npc] >= 2 then
			displayOf[npc] = false
			DisplayTrace(("portrait: npc %d gave no display (%s)"):format(npc, tostring(ok and display or "error")))
		end
		DisplayNext()
	end
end
DisplayNext = function()
	if displayNow then return end
	local npc = table.remove(displayQueue, 1)
	while npc and displayOf[npc] ~= nil do npc = table.remove(displayQueue, 1) end
	if not npc then return end
	-- (a new box for this creature alone; the last one is put away)
	if displayBox then displayBox:Hide() end
	local okBox, box = pcall(CreateFrame, "PlayerModel", nil, UIParent)
	if not (okBox and type(box) == "table" and box.SetCreature and box.GetDisplayInfo) then displayOf[npc] = false return end
	box:SetSize(1, 1)
	box:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
	box:SetAlpha(0)
	if box.EnableMouse then box:EnableMouse(false) end
	displayBox = box
	displayNow = npc
	local token = {}
	displayToken = token
	if box.HasScript and box:HasScript("OnModelLoaded") then
		box:SetScript("OnModelLoaded", Guard(function() if displayNow == npc and displayToken == token then DisplayRead(true, true) end end))
	end
	if not pcall(box.SetCreature, box, npc) then DisplayRead(true) return end
	if displayNow == npc and C_Timer and C_Timer.After then
		C_Timer.After(Art.DISPLAY_WAIT, Guard(function() if displayNow == npc and displayToken == token then DisplayRead(true) end end))
	elseif displayNow == npc then
		DisplayRead(true)
	end
end
function Art.CreatureDisplay(npc)
	if type(npc) ~= "number" or npc <= 0 then return nil end
	if displayOf[npc] ~= nil then return displayOf[npc] or nil end
	if displayBox == nil then
		local ok, box = pcall(CreateFrame, "PlayerModel", nil, UIParent)
		displayBox = ok and type(box) == "table" and box or false
		if displayBox then
			displayBox:SetSize(1, 1)
			displayBox:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
			displayBox:SetAlpha(0)
			if displayBox.EnableMouse then displayBox:EnableMouse(false) end
		end
	end
	local box = displayBox
	if not (box and box.SetCreature and box.GetDisplayInfo) then
		displayOf[npc] = false
		if not displayTries.none then displayTries.none = true DisplayTrace("portrait: this client's model box has no GetDisplayInfo") end
		return nil
	end
	if displayNow ~= npc then
		local queued = false
		for _, id in ipairs(displayQueue) do if id == npc then queued = true break end end
		if not queued then displayQueue[#displayQueue + 1] = npc end
	end
	DisplayNext()
	return displayOf[npc] or nil
end
-- docs/harness: the box, to answer as a model that has loaded.
function Art.CreatureDisplayBox() return displayBox or nil end
