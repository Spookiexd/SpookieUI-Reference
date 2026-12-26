-- The map's controls (0.99.116, map unify round 2: docs/mockups/map-unify/SPEC.md sections 1, 2 and 6, the mockup
-- map-button-menu.html): a rail of five round buttons on the map canvas's right edge, where OpenMap's edge tabs stood
-- (SpookieUI Map's bridge pins those and its own map button off: SpookieUI_Map/SpookieUI_Bridge.lua PINNED):
--   Find anything     the Find panel (Modules/Guide/MapFind.lua; "Find nearest" until 0.99.513)
--   Show on the map   20 tiles, one per kind of marker; a click switches that layer (NavigationMap.lua's layers)
--   Library Books     the board (/books)              } only while their feature is on, checked at each map open
--   Sleeping Bag      its tab on the board            }
--   SpookieUI         Find me, Pin list, Quill (SpookieUI Map's tools, OpenMapAPI.Spookie.Run) and Map settings
-- It replaces the round SpookieUI button in the breadcrumb and its 21-row text menu (round 1, rejected 2026-11-15).
--
-- Look (SPEC section 1, the user's decision 11): Blizzard's own art, as it sits on Blizzard's map. The round minimap
-- buttons' parts (UI-Minimap-Background disc in black, MiniMap-TrackingBorder ring 61 from the top left of a 36 button,
-- the icon 26 cut round with TempPortraitAlphaMask - UI/Launchers.lua's recipe at 36); the panels on Blizzard's dropdown
-- art (common-dropdown-bg 10 past the sides and 3 past top and bottom, MenuStyle1Mixin's numbers: UI/ContextMenu.lua
-- EDIT), with a flat dark fill where the client lacks the atlas. Every atlas is checked with C_Texture.GetAtlasInfo when
-- drawn and has a texture file behind it (rulebook "Pin art": being in Blizzard's source proves nothing on Forever).
-- Words live in tooltips (GameTooltip); a panel carries short labels only.
--
-- Where: a frame of ours on WorldMapFrame.ScrollContainer (never re-anchored, hooked or written: nothing of Blizzard's
-- is touched), HIGH strata as Blizzard's own map controls are (Blizzard_WorldMapTemplates.xml:6, the tracking pin
-- button) and at Nav.MapLevel("fan") + 4, so no pin of ours or Blizzard's covers it. It is shown with the map and hidden
-- with it: its panels close with the map. Never Blizzard's Menu system (it crashes the client from addon code: rulebook
-- 5.4), never a StaticPopup (it taints Blizzard's dialog list: rulebook "A question of ours").
--
-- Built by Nav.BuildRail, which NavigationMap.lua's Nav.SyncMap calls (in a pcall) each time something of ours is wanted
-- on the map: built once, the first time. With every map feature off (the setup's Off) nothing here is made, registered
-- or hooked (docs/harness/offfree.lua).
--
-- Motion (SPEC section 6, DESIGN.md section 3): a panel arrives from its button (alpha and 4 units from the right,
-- 140 ms ease-out) and leaves toward it (100 ms ease-in); another button swaps at once. The glow under the pointer comes
-- in 120 ms and stays while its panel is open. A tile's tick is instant. Reduce motion and combat: end states only.
-- Esc closes an open panel and leaves the map open: the panel takes the keyboard while it is up (out of combat; every
-- other key goes on to the game, SetPropagateKeyboardInput). Not UISpecialFrames: CloseAllWindows would take the map
-- down with it. In combat the key cannot be held back, so Esc closes the map, and the panel with it.

local _, ns = ...

local Nav = ns.Nav
local Kit = ns.NavKit
local Style = ns.Style
local Guard = ns.Guard("map controls")

local Rail = {}
ns.MapRail = Rail

local MEDIA = Style and Style.MEDIA or "Interface\\AddOns\\SpookieUI\\Media\\"
local TRACKING = "Interface\\Minimap\\Tracking\\"
local ICONS = "Interface\\Icons\\"
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

-- The rail's measures (SPEC section 2): buttons 36 high, 40 apart, 10 more between groups, 8 in from the canvas's right
-- edge, the first 8 below its top; a panel hangs 14 left of its button (the art's 10 of reach and a gap of 4).
Rail.SIZE, Rail.STEP, Rail.GROUP_GAP, Rail.INSET, Rail.TOP, Rail.PANEL_GAP = 36, 40, 10, 8, 8, 14
local TIP_TEXT = "Find the nearest repair, flight master or trainer, and choose what the map shows, here."
Rail.TIP_KEY = "mapRail"

--------------------------------------------------------------------------------
-- Blizzard's look: shared with Modules/Guide/MapFind.lua (its panel, its chips and the minimap's door)
--------------------------------------------------------------------------------

-- An atlas only when this client has it.
local atlasSeen = {}
function Rail.AtlasInfo(name)
	if type(name) ~= "string" then return nil end
	local known = atlasSeen[name]
	if known == nil then
		local ok, info = pcall(function() return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) end)
		known = ok and type(info) == "table" and info or false
		atlasSeen[name] = known
	end
	return known or nil
end
local AtlasInfo = Rail.AtlasInfo

-- The atlas when the client has it, else the file (a path or a file ID); true when the atlas was used. Mipmapped
-- (0.99.122: no filter argument on Blizzard's files or atlases - the Orgrimmar crash); size (optional): the texture square at that size in whole, even
-- physical pixels of its frame (UI/Pixel.lua), so its middle sits on a pixel edge (0.99.117, the user: the chips' icons
-- "...").
function Rail.SetLook(texture, atlas, file, size)
	if size then Rail.PixelSize(texture, size, size) end
	if type(atlas) == "function" then atlas = atlas() end -- (read when drawn: Rail.FlightAtlas)
	if type(file) == "function" then file = file() end -- (a kind's own art by your side: Places.lua Icon)
	if atlas and AtlasInfo(atlas) then
		texture:SetTexCoord(0, 1, 0, 1)
		texture:SetAtlas(atlas)
		return true
	end
	texture:SetTexture(file or (TRACKING .. "None"))
	return false
end

-- A region's size in whole, even physical pixels of its own frame.
function Rail.PixelSize(region, w, h)
	local P = ns.Pixel
	if not P then region:SetSize(w, h) return end
	local px = P.Size(region.GetParent and region:GetParent() or region)
	region:SetSize(P.Even(w, px), P.Even(h, px))
end

-- Blizzard's ink by its globals (DESIGN.md "In the game": never re-typed numbers), with their values where a client lacks one.
local function Ink(name, r, g, b)
	local c = rawget(_G, name)
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b end
	return r, g, b
end
function Rail.Gold() return Ink("NORMAL_FONT_COLOR", 1, 0.82, 0) end
function Rail.White() return Ink("HIGHLIGHT_FONT_COLOR", 1, 1, 1) end
function Rail.Grey() return Ink("DISABLED_FONT_COLOR", 0.5, 0.5, 0.5) end
function Rail.Green() return Ink("GREEN_FONT_COLOR", 0.1, 1, 0.1) end

-- A font string in one of Blizzard's font objects, at a size of its own when given.
function Rail.Font(parent, object, size, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY", object or "GameFontHighlight")
	if size then
		local file, _, flags = fs:GetFont()
		if file then fs:SetFont(file, size, flags or "") end
	end
	fs:SetWordWrap(false)
	return fs
end

-- A 1-unit edge round a frame (four textures), coloured with Rail.EdgeColor.
function Rail.Edge(frame, layer)
	local edge = {}
	for i = 1, 4 do edge[i] = frame:CreateTexture(nil, layer or "BORDER") end
	edge[1]:SetPoint("TOPLEFT") edge[1]:SetPoint("TOPRIGHT") edge[1]:SetHeight(1)
	edge[2]:SetPoint("BOTTOMLEFT") edge[2]:SetPoint("BOTTOMRIGHT") edge[2]:SetHeight(1)
	edge[3]:SetPoint("TOPLEFT") edge[3]:SetPoint("BOTTOMLEFT") edge[3]:SetWidth(1)
	edge[4]:SetPoint("TOPRIGHT") edge[4]:SetPoint("BOTTOMRIGHT") edge[4]:SetWidth(1)
	return edge
end
function Rail.EdgeColor(edge, r, g, b, a)
	for _, t in ipairs(edge) do t:SetColorTexture(r, g, b, a or 1) end
end

-- The tiles' slot edges: Blizzard's dark bronze at rest, its gold when on (the mockup's #3a3020 / #c9a14a).
Rail.EDGE_OFF = { 0.227, 0.188, 0.125 }
Rail.EDGE_ON = { 0.788, 0.631, 0.290 }

-- A panel's back: Blizzard's dropdown art (MenuStyle1Mixin) at 0.925; without the atlas a flat dark fill with a bronze
-- edge. The art has a clear margin round its painted edge, and reaches past the frame by that much, so the painted part
-- is the frame. 0.99.519 (report 20261214-042516: the search panel drawn 40 past its sides and 56 past its bottom, over
-- the rail's own buttons and the zone's name): the client slices this atlas now - its margins keep their size (9 at the
-- sides, 6 over, 10 under, measured in that screenshot) however large the panel is; in 0.99.127 it stretched the whole
-- picture and the margins grew with it.
local PANEL_ART = { "common-dropdown-bg-c60", "common-dropdown-bg" }
Rail.PANEL_PAD = { left = 9, right = 9, top = 6, bottom = 10 }
function Rail.PanelArt(frame)
	local bg = frame:CreateTexture(nil, "BACKGROUND")
	for _, atlas in ipairs(PANEL_ART) do
		if AtlasInfo(atlas) then
			local pad = Rail.PANEL_PAD
			bg:SetPoint("TOPLEFT", frame, "TOPLEFT", -pad.left, pad.top)
			bg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", pad.right, -pad.bottom)
			bg:SetAtlas(atlas)
			bg:SetAlpha(0.925)
			frame.art = atlas
			return bg
		end
	end
	bg:SetAllPoints(frame)
	bg:SetColorTexture(0.03, 0.03, 0.04, 0.94)
	Rail.EdgeColor(Rail.Edge(frame), Rail.EDGE_OFF[1], Rail.EDGE_OFF[2], Rail.EDGE_OFF[3])
	frame.art = "flat"
	return bg
end

-- A panel's own X, top right (0.99.519, the same report: "I can't close it" - only Esc and the rail's button did).
function Rail.CloseX(frame, onClose)
	local ok, x = pcall(CreateFrame, "Button", nil, frame, "UIPanelCloseButtonNoScripts")
	if not ok then x = CreateFrame("Button", nil, frame, "UIPanelCloseButton") end
	x:SetSize(20, 20)
	x:SetFrameLevel(frame:GetFrameLevel() + 5) -- (the template's own 510 is under a panel on the map: it was drawn behind it)
	x:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
	x:SetScript("OnClick", Guard(function() onClose() end))
	frame.closeX = x
	return x
end

-- In-game motion: ns.Motion's one driver; Reduce motion or combat gives the end state at once (DESIGN.md section 3:
-- nothing animates in combat, SPEC section 6: end states only).
local function EaseIn(t) return t * t * t end
Rail.EaseIn = EaseIn
function Rail.Animate(owner, slot, duration, step, done, ease)
	local Motion = ns.Motion
	if not (Motion and Motion.Run) or Motion.reduced or InCombatLockdown() then
		if Motion and Motion.Stop then Motion.Stop(owner, slot) end
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, duration, 0, step, done, ease or Motion.EaseOutStrong)
end

-- A panel arrives from its button: place(dx, dy) anchors it that far off its resting place; it comes from (dx, dy) to
-- (0, 0) with its alpha, 140 ms. Leave goes the other way toward the button, 100 ms ease-in, then hides it.
function Rail.Arrive(frame, place, dx, dy)
	frame:SetAlpha(0)
	place(dx, dy)
	frame:Show()
	Rail.Animate(frame, "panel", 0.14, function(p)
		frame:SetAlpha(p)
		place(dx * (1 - p), dy * (1 - p))
	end)
end
function Rail.Leave(frame, place, dx, dy, done)
	Rail.Animate(frame, "panel", 0.10, function(p)
		frame:SetAlpha(1 - p)
		place(dx * p, dy * p)
	end, function()
		frame:Hide()
		frame:SetAlpha(1)
		place(0, 0)
		if done then done() end
	end, EaseIn)
end
function Rail.Snap(frame, place)
	if ns.Motion and ns.Motion.Stop then ns.Motion.Stop(frame, "panel") end
	frame:Hide()
	frame:SetAlpha(1)
	if place then place(0, 0) end
end

-- Esc for a panel of ours: it takes the keyboard while shown (a hidden frame gets no keys), holds Esc back and lets every
-- other key through. Set out of combat only (SetPropagateKeyboardInput is not ours to call in combat: KeybindMode.lua);
-- a panel built in combat gets it on its next open.
function Rail.Keys(frame, onEscape)
	if InCombatLockdown() then return end
	if not frame.escapeKeys then
		frame.escapeKeys = true
		frame:SetScript("OnKeyDown", function(self, key)
			if InCombatLockdown() then return end
			if key == "ESCAPE" then
				pcall(self.SetPropagateKeyboardInput, self, false)
				Guard(onEscape)()
				-- (the next key goes through again: set a frame later, this key's answer is already given)
				C_Timer.After(0, function() if not InCombatLockdown() then pcall(self.SetPropagateKeyboardInput, self, true) end end)
			else
				pcall(self.SetPropagateKeyboardInput, self, true)
			end
		end)
	end
	if not frame.keysOff then
		frame.keysOff = true
		frame:HookScript("OnHide", function(self) pcall(self.EnableKeyboard, self, false) end)
	end
	pcall(frame.SetPropagateKeyboardInput, frame, true)
	pcall(frame.EnableKeyboard, frame, true)
end

-- A round button in the minimap buttons' look (SPEC section 2): look = { file, atlas (drawn unmasked at 20, the
-- tracking binoculars), crop (false: the whole file, our logo) }.
function Rail.RoundButton(parent, look)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(Rail.SIZE, Rail.SIZE)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	local disc = b:CreateTexture(nil, "BACKGROUND")
	disc:SetSize(28, 28)
	disc:SetPoint("CENTER")
	disc:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	disc:SetVertexColor(0, 0, 0, 1)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("CENTER")
	if look.atlas and AtlasInfo(look.atlas) then
		icon:SetAtlas(look.atlas)
		icon:SetSize(20, 20)
	else
		icon:SetTexture(look.file)
		icon:SetSize(26, 26)
		if look.crop ~= false then icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
		local mask = b:CreateMaskTexture()
		mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
	end
	-- the soft gold glow under the pointer: the minimap buttons' own highlight, tinted, over the icon and under the ring
	local glow = b:CreateTexture(nil, "ARTWORK", nil, 2)
	glow:SetSize(28, 28)
	glow:SetPoint("CENTER")
	glow:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	glow:SetBlendMode("ADD")
	glow:SetVertexColor(1, 0.92, 0.66)
	glow:SetAlpha(0)
	local ring = b:CreateTexture(nil, "OVERLAY")
	ring:SetSize(61, 61)
	ring:SetPoint("TOPLEFT", -2, 1.5) -- (0.99.127: the ring art's circle sits at 21, 20.5 of its 64: centred on the button, so the icon is)
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	b.disc, b.icon, b.glow, b.ring = disc, icon, glow, ring
	b.glowAt = 0
	return b
end

-- The glow to on or off (120 ms from where it is); held on while the button's panel is open.
function Rail.Glow(b, on)
	if not b then return end
	local from, to = b.glowAt or 0, on and 1 or 0
	if from == to then return end
	Rail.Animate(b, "glow", 0.12, function(p)
		b.glowAt = from + (to - from) * p
		b.glow:SetAlpha(b.glowAt)
	end)
end

-- A GameTooltip beside a frame on the map's right edge: to its left, tops level (the mockup's place).
function Rail.TipLeft(owner, anchor, dx)
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPRIGHT", anchor or owner, "TOPLEFT", -(dx or 8), 0)
end

-- Opens SpookieUI's options on Map > Map (Data/Menu.lua worldMap, its first tab); the window alone when that page
-- cannot be found.
-- SpookieUI Map's own ways into OpenMap's options (/smap, its Blizzard settings page, its minimap button) land here
-- (data-sources/openmap/patches.js options-to-spookie, options-to-spookie-window): SpookieUI's Map page.
function SpookieUI_OpenMapSettings() Guard(Rail.OpenMapSettings)() end

function Rail.OpenMapSettings()
	local P = ns.Panel
	if not P then return end
	if P.ShowPage and P.ShowPage("worldMap", { tab = 1 }) then return end
	if P.Toggle then P.Toggle() end
end

-- SpookieUI Map's bridge (SpookieUI_Map/SpookieUI_Bridge.lua), nil without it: every call through it is guarded.
function Rail.Bridge()
	local api = rawget(_G, "OpenMapAPI")
	local spookie = type(api) == "table" and rawget(api, "Spookie")
	if type(spookie) == "table" and type(spookie.Run) == "function" then return spookie end
	return nil
end

--------------------------------------------------------------------------------
-- The rail
--------------------------------------------------------------------------------

local rail -- the host frame on the map's view, once built
local buttons, panels = {}, {}
local open -- the key of the open panel
local lastRareMode -- the rare tile turned off from "tameable": it comes back as that (this session)

local function IsHunter() return select(2, UnitClass("player")) == "HUNTER" end

-- The rail's buttons, top to bottom, in their groups (find and show / the two guides / SpookieUI).
local RAIL = {
	{ key = "find", group = 1, title = "Find anything", file = ICONS .. "INV_Misc_Spyglass_03",
		line = "Repair, flight master, trainer, inn and more, nearest first.", click = "Click: find" },
	{ key = "show", group = 1, title = "Show on the map", atlas = "ui-hud-minimap-tracking-up", file = TRACKING .. "None",
		line = "Which kinds of places and quests the map shows.", click = "Click: choose" },
	{ key = "books", group = 2, title = "Library Books", file = ICONS .. "INV_Misc_Book_09", layer = "libraryBooks",
		click = "Click: open the board" },
	-- the Cozy Sleeping Bag's own icon (item 211527, file 133662: a classic-era file ID, shipped on Forever)
	{ key = "bag", group = 2, title = "Sleeping Bag", file = 133662, layer = "sleepingBag", click = "Click: open" },
	{ key = "spookie", group = 3, title = "SpookieUI", file = MEDIA .. "Logo.png", crop = false, click = "Click: more" },
}
Rail.ORDER = RAIL
-- A rail button by its key (a module's first tip points at it: QuestObjectives.lua).
function Rail.Button(key) return buttons[key] end

-- Library Books' line: the books still to find on your way, and the next one's yards (LibraryBooks.lua's own lists).
local function BooksLine()
	local B = ns.LibraryBooks
	if not (B and B.MainList and B.State and B.Next and B.Place) then return "Books on your way and their route." end
	local ok, count, nextBook = pcall(function()
		local n = 0
		for _, book in ipairs(B.MainList()) do if B.State(book) == "todo" then n = n + 1 end end
		return n, B.Next()
	end)
	if not ok then return "Books on your way and their route." end
	if count == 0 or not nextBook then return "No books left on your way." end
	local where
	local yards = Nav.Measure and Nav.Measure(B.Place(nextBook))
	if yards and ns.MapFindData then where = ns.MapFindData.YardsText(yards) end
	where = where and ("the next " .. where) or ("the next in " .. tostring(nextBook.zone or "another zone"))
	return ("%d %s on your way, %s."):format(count, count == 1 and "book" or "books", where)
end

-- Sleeping Bag's line: the step you are on (SleepingBag.lua's state), else what its line says (in your bags ...).
local function BagLine()
	local SB = ns.SleepingBag
	local ok, s = pcall(function() return SB and SB.Current and SB.Current() end)
	if not (ok and type(s) == "table") then return "The Cozy Sleeping Bag chain." end
	if s.finished and s.line and s.line.a then return s.line.a .. "." end
	if s.current and s.steps and s.steps[s.current] and not s.gate then
		return ("Step %d of %d: %s."):format(s.current, s.total or #s.steps, tostring(s.steps[s.current].object))
	end
	if s.line and s.line.a then return s.line.a .. "." end
	return "The Cozy Sleeping Bag chain."
end

local function ButtonTip(b)
	local spec = b.spec
	if open == spec.key then return end
	if spec.tip then spec.tip(b) return end -- a button another file added (Rail.Add) writes its own
	Rail.TipLeft(b)
	GameTooltip:AddLine(spec.title, Rail.White())
	local line = spec.line
	if spec.key == "books" then line = BooksLine()
	elseif spec.key == "bag" then line = BagLine()
	elseif spec.key == "spookie" then
		line = Rail.Bridge() and "Find me, your pins, the quill and the map's settings." or "The map's settings."
	end
	if line then GameTooltip:AddLine(line, Rail.White()) end
	GameTooltip:AddLine(spec.click, Rail.Green())
	GameTooltip:Show()
end

-- Library Books and Sleeping Bag only while their feature is on (their layer's owner: books, sleepingBag).
local function Wanted(spec)
	if spec.wanted then return spec.wanted() == true end
	if spec.layer then return Nav.LayerOwnerOn(spec.layer) and true or false end
	return true
end

-- Places the shown buttons: 40 apart, 10 more between groups; a group with nothing shown leaves no gap.
function Rail.Layout()
	if not rail then return end
	local y, lastGroup = Rail.TOP, nil
	for _, spec in ipairs(RAIL) do
		local b = buttons[spec.key]
		local want = Wanted(spec)
		if b then
			b:SetShown(want)
			if want then
				if lastGroup and spec.group ~= lastGroup then y = y + Rail.GROUP_GAP end
				b:ClearAllPoints()
				b:SetPoint("TOPRIGHT", rail, "TOPRIGHT", -Rail.INSET, -y)
				b.railY = y
				y = y + Rail.STEP
				lastGroup = spec.group
			elseif open == spec.key then
				Rail.Close(true)
			end
		end
	end
end

-- The first open (once per account, UI/Hook.lua): Blizzard's HelpTip look pointing at the rail. After the rare mobs'
-- introduction when that layer is on (its tips point at the Show button), and never over another introduction.
local function FirstTip()
	local Hook = ns.Hook
	local b = buttons.find
	if not (Hook and Hook.TipOnce and b and b:IsVisible()) or Hook.Seen(Rail.TIP_KEY) or Hook.Busy() then return end
	if Nav.LayerShown("rares") and not Hook.Seen("rareMobs") then return end
	Hook.TipOnce(Rail.TIP_KEY, { parent = rail, strata = "HIGH", level = 30, text = TIP_TEXT, target = b, side = "left", width = 230 })
end

local function BuildButton(spec)
	local b = Rail.RoundButton(rail, spec)
	b.spec = spec
	b:SetScript("OnEnter", Guard(function(self)
		Rail.Glow(self, true)
		ButtonTip(self)
	end))
	b:SetScript("OnLeave", function(self)
		if open ~= spec.key then Rail.Glow(self, false) end
		GameTooltip:Hide()
	end)
	b:SetScript("OnClick", Guard(function(self)
		GameTooltip:Hide()
		if spec.key == "books" or spec.key == "bag" then
			Rail.Close(true)
			Rail.ToggleBoardTab(spec.key == "books" and "books" or "bag")
		elseif spec.open then -- (Rail.Add: a button that opens a window of its own, the Layer window)
			Rail.Close(true)
			spec.open(self)
		else
			Rail.Toggle(spec.key)
		end
	end))
	buttons[spec.key] = b
	if spec.built then spec.built(b) end
	return b
end

-- A button of another file's feature (Modules/Guide/LayerPanel.lua, 2026-11-15): spec = { key, group, title, file /
-- atlas / crop as RAIL's, wanted() (shown only while true, checked at each open), open(button) (its own window), or panel(rail, close) -> { frame,
-- OnOpen, OnClose } (its click toggles that panel beside the button, as Show's), tip(button) (its own tooltip, else
-- none), built(button) (decorations, once) }. Its group goes just above SpookieUI's button. Added once; built now when
-- the rail exists, else with it.
function Rail.Add(spec)
	for _, have in ipairs(RAIL) do if have.key == spec.key then return end end
	local at = #RAIL + 1
	for i, have in ipairs(RAIL) do if have.key == "spookie" then at = i break end end
	table.insert(RAIL, at, spec)
	if rail then
		BuildButton(spec)
		Rail.Layout()
	end
end

function Nav.BuildRail()
	if rail then return rail end
	local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
	if not sc then return nil end
	rail = CreateFrame("Frame", nil, sc)
	rail:SetAllPoints(sc)
	rail:SetFrameStrata("HIGH")
	rail:SetFrameLevel(Nav.MapLevel("fan") + 4)
	for _, spec in ipairs(RAIL) do BuildButton(spec) end
	-- each open: the guides' buttons follow their features, the first-open tip a frame later (the map laid out)
	rail:SetScript("OnShow", Guard(function()
		Rail.Layout()
		C_Timer.After(0, Guard(FirstTip))
	end))
	rail:SetScript("OnHide", Guard(function() Rail.Close(true) end))
	Rail.Layout()
	Rail.frame = rail
	-- The minimap's door follows the arrow's switch (MapFind.lua); Navigation.lua's Refresh tells it too.
	if ns.MapFind and ns.MapFind.Refresh then ns.MapFind.Refresh(Kit.DB()) end
	if rail:IsVisible() then C_Timer.After(0, Guard(FirstTip)) end
	-- (and with the map's own opening hook, after the introductions it runs: Nav.OnMapShow, as the old map button's tip)
	if Nav.OnMapShow then Nav.OnMapShow(function() if rail:IsVisible() then FirstTip() end end) end
	return rail
end

-- Library Books and Sleeping Bag share one board with two tabs (LibraryBooks.lua). 0.99.127 (the user, 2026-11-15:
-- Library Books opened the Sleeping Bag; the bag's button did not close it again): each button opens the board on its
-- own tab, and closes it when the board already shows that tab. Until then the books' button toggled the board on
-- whatever tab it was left on, and the bag's only opened.
function Rail.ToggleBoardTab(tab)
	local B = ns.LibraryBooks
	if not B then return end
	local board = B.Board and B.Board()
	if board and board:IsShown() and (board.tab or "books") == tab then board:Hide() return end
	if B.ShowTab then B.ShowTab(tab) elseif B.Toggle then B.Toggle() end
end

-- The rail's button by its key ("find", "show", "books", "bag", "spookie"), nil before the rail is built.
function Nav.RailButton(name)
	return buttons[name]
end

--------------------------------------------------------------------------------
-- The panels: one open at a time, beside its button
--------------------------------------------------------------------------------

local BuildShow, BuildSpookie -- below

local function PanelFor(key)
	if panels[key] then return panels[key] end
	local p
	if key == "show" then p = BuildShow()
	elseif key == "spookie" then p = BuildSpookie()
	elseif key == "find" then
		local F = ns.MapFind
		p = F and F.Panel and F.Panel("map", rail, function() Rail.Close() end)
	elseif buttons[key] and buttons[key].spec.panel then -- (Rail.Add)
		p = buttons[key].spec.panel(rail, function() Rail.Close() end)
	end
	panels[key] = p
	return p
end

function Rail.Open(key)
	local b = buttons[key]
	if not (rail and b and b:IsShown()) then return nil end
	if open == key then return panels[key] end
	if open then Rail.Close(true) end -- another button swaps at once
	local p = PanelFor(key)
	if not p then return nil end
	open = key
	local frame = p.frame
	p.place = function(dx, dy)
		frame:ClearAllPoints()
		frame:SetPoint("TOPRIGHT", b, "TOPLEFT", -Rail.PANEL_GAP + (dx or 0), dy or 0)
	end
	if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
	if p.OnOpen then p.OnOpen() end
	if not InCombatLockdown() then Rail.Keys(frame, function() Rail.Close() end) end
	b.glowAt = b.glowAt or 0
	Rail.Glow(b, true)
	Rail.Arrive(frame, p.place, 4, 0)
	return p
end

function Rail.Close(instant)
	local key = open
	if not key then return end
	open = nil
	local p, b = panels[key], buttons[key]
	if b and not (b.IsMouseOver and b:IsMouseOver()) then Rail.Glow(b, false) end
	if not p then return end
	if p.OnClose then p.OnClose() end
	if instant then Rail.Snap(p.frame, p.place) else Rail.Leave(p.frame, p.place, 3, 0) end
end

function Rail.Toggle(key)
	if open == key then Rail.Close() else Rail.Open(key) end
end

function Rail.OpenKey() return open end
function Rail.PanelOf(key) return panels[key] end

--------------------------------------------------------------------------------
-- Show on the map (SPEC section 2): 184 wide, tiles 5 to a row (30, 4 apart, icon 24 on a dark slot)
--------------------------------------------------------------------------------

local T, G, PAD, TOP = 30, 4, 9, 28
Rail.SHOW_WIDTH = PAD * 2 + 5 * T + 4 * G -- 184

-- The tiles by row (SPEC table): name, the layer it reads, its art. scope: the Class / Profession trainers tile, its
-- group's scope (Places.lua, 0.99.158: navigation.classTrainers / professionTrainers): a click turns the group off and
-- back on at the scope it had, its right-click panel picks Mine or All above the size slider; locked: the locked quests' grey bang with its lock
-- (0.99.119: the quest row holds the three quest pins; Rare mobs, Library Books and Sleeping Bag have their own); stable: the stable masters and pet trainers
-- together; hunter: for hunters only. sq: an item icon (square, its edge trimmed); poi: Blizzard's quest pin (disc + mark).
-- The game's flight path icon for this character's side (a neutral one's own), read when asked: the Show tile, Find
-- nearest's flight master and the target button (Rares.lua) share it.
local function FlightAtlas()
	local side = UnitFactionGroup("player")
	return side == "Alliance" and "TaxiNode_Alliance" or side == "Horde" and "TaxiNode_Horde" or "TaxiNode_Neutral"
end
Rail.FlightAtlas = FlightAtlas
-- A place kind's own art by the game's file number (Places.lua Icon), asked when a tile is drawn: your side's.
local function KindIcon(key) return ns.Places and ns.Places.Icon and ns.Places.Icon(key) or nil end
local TILES = {
	{ { key = "flight", name = "Flight masters", atlas = FlightAtlas, file = TRACKING .. "FlightMaster" },
		{ key = "dungeons", name = "Dungeons and raids", atlas = "Dungeon", file = MEDIA .. "Map\\Portal.png" },
		{ key = "rides", name = "Boats and zeppelins", atlas = "Ships_CargoShip-Map" },
		{ key = "zoneExits", name = "Zone exits", atlas = "poi-door-up" },
		{ key = "spiritHealers", name = "Spirit healers", atlas = "poi-graveyard-neutral", file = MEDIA .. "Map\\SpiritHealer.tga" } },
	{ { key = "logQuests", name = "Quests in your log", poi = true, file = "Interface\\GossipFrame\\ActiveQuestIcon" },
		-- 2026-11-20: kill, loot and use icons where your quests' mobs and objects spawn (QuestObjectives.lua)
		{ key = "questObjectives", name = "Quest objectives", atlas = "crosshair_attack_32", file = "Interface\\CURSOR\\Attack" },
		{ key = "availableQuests", name = "Quest givers", atlas = "QuestNormal", file = "Interface\\GossipFrame\\AvailableQuestIcon" },
		{ key = "lockedQuests", name = "Locked quests", atlas = "QuestNormal", file = "Interface\\GossipFrame\\AvailableQuestIcon", locked = true } },
	{ { key = "rares", name = "Rare mobs", file = MEDIA .. "Map\\Rare.png" },
		{ key = "libraryBooks", name = "Library Books", file = ICONS .. "INV_Misc_Book_09", sq = true },
		{ key = "sleepingBag", name = "Sleeping Bag", file = 133662, sq = true } },
	{ { key = "innkeeper", name = "Innkeepers", atlas = "Innkeeper", file = TRACKING .. "Innkeeper" },
		{ key = "repair", name = "Repair", atlas = "Repair", file = TRACKING .. "Repair" },
		{ key = "mailbox", name = "Mailboxes", atlas = "Mailbox", file = TRACKING .. "Mailbox" },
		{ key = "banker", name = "Bankers", atlas = "Banker", file = TRACKING .. "Banker" },
		{ key = "auction", name = "Auction houses", atlas = "Auctioneer", file = TRACKING .. "Auctioneer" } },
	{ { key = "class", name = "Class trainers", atlas = "Class", file = TRACKING .. "Class", scope = "class",
			mine = "Your class only", all = "Every class" },
		{ key = "profession", name = "Profession trainers", atlas = "Profession", file = TRACKING .. "Profession", scope = "profession",
			mine = "Your professions only", all = "Every profession" },
		{ key = "ammo", name = "Ammunition", atlas = "Ammunition", file = TRACKING .. "Ammunition", hunter = true },
		{ key = "petfood", name = "Pet food", atlas = "Food", file = TRACKING .. "Food", hunter = true },
		{ key = "stable", name = "Stable masters", atlas = "StableMaster", file = TRACKING .. "StableMaster", hunter = true, also = "pettrainer" } },
	-- 0.99.513 (the user 2026-12-13): battlemasters; anvils and forges together; moonwells; a mage's portal trainers (their
	-- layer exists for mages only, so the tile does too). Their art: the game's own files by number (Places.lua Icon).
	{ { key = "battlemaster", name = "Battlemasters", file = function() return KindIcon("battlemaster") end, sq = true },
		{ key = "anvil", name = "Anvils and forges", file = function() return KindIcon("anvil") end, sq = true, also = "forge" },
		{ key = "moonwell", name = "Moonwells", file = function() return KindIcon("moonwell") end, sq = true },
		{ key = "portal", name = "Portal trainers", file = function() return KindIcon("portal") end, sq = true },
		-- (a rogue's poison vendors, as a mage's portal trainers: their layer exists for rogues only, 2026-12-22)
		{ key = "poison", name = "Poison vendors", file = function() return KindIcon("poison") end, sq = true } },
}

-- The layer a tile reads (its own key; a trainers tile's layer carries its group's scope, Places.lua).
function Rail.TileLayer(spec)
	return spec.key
end

-- A trainers tile's scope: "off", "mine" or "all" (Places.lua), the one it comes back at, and a new one.
local function Scopes() return ns.Places end
function Rail.TileScope(spec)
	local P = Scopes()
	return spec.scope and P and P.TrainerScope and P.TrainerScope(spec.scope) or nil
end
function Rail.SetTileScope(spec, scope)
	local P = Scopes()
	if spec.scope and P and P.SetTrainerScope then P.SetTrainerScope(spec.scope, scope) end
end

function Rail.TileOn(spec) return Nav.LayerShown((Rail.TileLayer(spec))) end

-- One click: the tile's layer (and its partner) switched. A trainers tile: its group off, or back on at its scope
-- (the layer's setShown, Places.lua). Rares: Off <-> All, or <-> Tameable for a hunter whose last choice it was.
function Rail.SetTile(spec, on)
	local key = Rail.TileLayer(spec)
	if spec.key == "rares" then
		local db = Kit.DB()
		if not on then
			if db and db.rareMode and db.rareMode ~= "off" then lastRareMode = db.rareMode end
			Nav.SetLayerShown("rares", false)
		elseif IsHunter() and lastRareMode == "tameable" then
			ns.SetOption("navigation", "rareMode", "tameable")
			Nav.RefreshPins("rares")
		else
			Nav.SetLayerShown("rares", true)
		end
		return
	end
	Nav.SetLayerShown(key, on)
	if spec.also and Nav.LayerInfo(spec.also) then Nav.SetLayerShown(spec.also, on) end
end

-- The tiles this character gets, row by row (a layer that is not registered has no tile). A hunter tile shows for
-- anyone while its layer is on (the layers are the profile's, shared by every character: a hunter turned Pet food on,
-- and a mage saw food vendors with no tile to turn them off - report 20261206-001601, the user).
function Rail.TileRows()
	local rows, hunter = {}, IsHunter()
	for _, row in ipairs(TILES) do
		local list = {}
		for _, spec in ipairs(row) do
			local layer = Rail.TileLayer(spec)
			if (hunter or not spec.hunter or Nav.LayerShown(layer)) and Nav.LayerInfo(layer) then list[#list + 1] = spec end
		end
		if #list > 0 then rows[#rows + 1] = list end
	end
	return rows
end

local function TileLook(tile, spec)
	local icon = tile.icon
	if spec.locked then
		-- the map's own pin (Modules/Guide/LockedQuests.lua): QuestNormal desaturated at 0.82, the lock at its foot
		local LQ = ns.LockedQuests
		local grey = LQ and LQ.GREY or 0.82
		Rail.SetLook(icon, spec.atlas, spec.file, 24)
		icon:SetVertexColor(grey, grey, grey)
		tile.lock = tile.lock or tile:CreateTexture(nil, "ARTWORK", nil, 2)
		local k = 24 / 30
		tile.lock:ClearAllPoints()
		tile.lock:SetPoint("TOPLEFT", icon, "TOPLEFT", 17 * k, -15 * k)
		Rail.SetLook(tile.lock, LQ and LQ.LOCK or "worldquest-tracker-lock", LQ and LQ.LOCK_FILE)
		tile.lock:SetSize(9 * k, 12 * k)
		tile.lock:Show()
		return
	end
	if spec.poi then
		-- Blizzard's quest pin: its disc and the turn-in mark at their atlas size (32) on the 30 slot, as the map draws it
		if AtlasInfo("UI-QuestPoi-QuestNumber") and AtlasInfo("UI-QuestIcon-TurnIn-Normal") then
			icon:SetAtlas("UI-QuestPoi-QuestNumber")
			icon:SetSize(32, 32)
			tile.mark = tile.mark or tile:CreateTexture(nil, "ARTWORK", nil, 1)
			tile.mark:SetPoint("CENTER")
			tile.mark:SetSize(32, 32)
			tile.mark:SetAtlas("UI-QuestIcon-TurnIn-Normal")
			return
		end
		icon:SetTexture(spec.file)
		icon:SetSize(24, 24)
		return
	end
	local atlas = type(spec.atlas) == "function" and spec.atlas() or spec.atlas
	local info = Nav.LayerInfo((Rail.TileLayer(spec)))
	local file = spec.file or (info and info.icon) or (TRACKING .. "None")
	if Rail.SetLook(icon, atlas, file) or not spec.sq then
		icon:SetSize(24, 24)
	else
		icon:SetSize(26, 26)
		icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
	end
end

-- On: full colour with a gold rim; off: SetDesaturated and alpha 0.38 (SPEC). Instant (a tick).
local function Paint(tile)
	local on = Rail.TileOn(tile.spec)
	tile.on = on
	tile.icon:SetDesaturated(tile.spec.locked or not on)
	tile.icon:SetAlpha(on and 1 or 0.38)
	if tile.lock then tile.lock:SetAlpha(on and 1 or 0.38) end
	if tile.mark then tile.mark:SetDesaturated(not on) tile.mark:SetAlpha(on and 1 or 0.38) end
	local c = on and Rail.EDGE_ON or Rail.EDGE_OFF
	Rail.EdgeColor(tile.edge, c[1], c[2], c[3])
end

local function TileTip(tile, panel)
	local spec = tile.spec
	GameTooltip:SetOwner(tile, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPRIGHT", panel, "TOPLEFT", -Rail.PANEL_GAP, -(tile.y or 0))
	GameTooltip:AddLine(spec.name, Rail.White())
	-- a trainers tile: what it shows, Mine or All (off: what it comes back at)
	local scope = Rail.TileScope(spec)
	if scope then
		local P = Scopes()
		local at = scope ~= "off" and scope or (P and P.LastScope and P.LastScope(spec.scope)) or "mine"
		GameTooltip:AddLine((at == "all" and "All" or "Mine") .. ": " .. (at == "all" and spec.all or spec.mine), Rail.Gold())
	end
	if not Nav.LayerOwnerOn((Rail.TileLayer(spec))) then
		GameTooltip:AddLine("Turned off in SpookieUI's options", Rail.Grey())
	else
		GameTooltip:AddLine(tile.on and "Click: hide" or "Click: show", Rail.Green())
		local size = Rail.TypeSize(spec.key)
		GameTooltip:AddLine("Right-click: " .. (scope and "Mine or All, when it shows, size" or "when it shows, size") .. (size ~= 100 and (" (" .. size .. " %)") or ""), Rail.Grey())
	end
	GameTooltip:Show()
end

-- A type's own size (NavigationMap.lua Nav.TypeScale): its percent, 100 when none is set.
function Rail.TypeSize(key)
	local db = ns.GetDB and ns.GetDB("navigation")
	local v = db and type(db.typeSizes) == "table" and tonumber(db.typeSizes[key])
	return v and math.floor(v + 0.5) or 100
end
function Rail.SetTypeSize(key, percent)
	local db = ns.GetDB and ns.GetDB("navigation")
	if not db then return end
	if type(db.typeSizes) ~= "table" then db.typeSizes = {} end
	if percent == nil or percent == 100 then db.typeSizes[key] = nil else db.typeSizes[key] = math.max(50, math.min(200, percent)) end
	Nav.RefreshLooks()
end

-- The small size slider under a tile (right-click on a tile): 50-200 % in steps of 10, the number beside it;
-- right-click on it puts 100 back. A trainers tile's (0.99.158) has Mine | All above it: two segments in the tiles' own
-- look (DESIGN.md "Choice: segmented buttons"; dark slot, Blizzard's gold rim and gold label on the one chosen, the
-- bronze rim and grey label on the other, Blizzard's square highlight under the pointer); a click picks it and shows
-- the group (an off tile comes on at that scope). One for the panel, moved to the tile clicked; it closes with the panel, on a
-- second right-click of the same tile (Escape closes the panel, and it with it). No label: the tile it hangs under says what it sizes.
local sizer
function Rail.SizeSlider(tile, panel)
	if not sizer then
		sizer = CreateFrame("Frame", nil, panel)
		sizer:SetSize(128, 24)
		sizer:EnableMouse(true)
		local back = sizer:CreateTexture(nil, "BACKGROUND")
		back:SetAllPoints()
		back:SetColorTexture(0.03, 0.03, 0.04, 0.94)
		Rail.EdgeColor(Rail.Edge(sizer), Rail.EDGE_ON[1], Rail.EDGE_ON[2], Rail.EDGE_ON[3])
		local slider = CreateFrame("Slider", nil, sizer)
		slider:SetOrientation("HORIZONTAL")
		slider:SetSize(80, 12)
		slider:SetPoint("LEFT", 8, 0)
		slider:SetMinMaxValues(50, 200)
		slider:SetValueStep(10)
		slider:SetObeyStepOnDrag(true)
		local track = slider:CreateTexture(nil, "BACKGROUND")
		track:SetPoint("LEFT") track:SetPoint("RIGHT")
		track:SetHeight(2)
		track:SetColorTexture(0.55, 0.5, 0.42, 0.9)
		slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
		local value = Rail.Font(sizer, "GameFontHighlightSmall")
		value:SetPoint("RIGHT", -8, 0)
		sizer.slider, sizer.value = slider, value
		slider:SetScript("OnValueChanged", Guard(function(self, v, userInput)
			v = math.floor((ns.Plain(v, "number") or 100) / 10 + 0.5) * 10
			sizer.value:SetText(v .. " %")
			if userInput and sizer.key then Rail.SetTypeSize(sizer.key, v) end
		end))
		slider:SetScript("OnMouseUp", Guard(function(self, button)
			if button == "RightButton" and sizer.key then
				Rail.SetTypeSize(sizer.key, nil)
				self:SetValue(100)
			end
		end))
		sizer:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_NONE")
			GameTooltip:SetPoint("TOPRIGHT", panel, "TOPLEFT", -Rail.PANEL_GAP, 0)
			GameTooltip:AddLine((self.name or "") .. " size", Rail.White())
			GameTooltip:AddLine("Right-click: 100 %", Rail.Grey())
			GameTooltip:Show()
		end)
		sizer:SetScript("OnLeave", function() GameTooltip:Hide() end)
		panel:HookScript("OnHide", function() sizer:Hide() end)
	end
	if sizer:IsShown() and sizer.key == tile.spec.key then sizer:Hide() return sizer end
	sizer.key, sizer.name = tile.spec.key, tile.spec.name
	Rail.ScopeRow(sizer, tile, panel)
	Rail.BandRow(sizer, tile, panel)
	Rail.LayoutSizer(sizer, tile.spec.scope ~= nil)
	sizer:ClearAllPoints()
	sizer:SetPoint("TOP", tile, "BOTTOM", 0, -2)
	sizer:SetFrameLevel(tile:GetFrameLevel() + 5)
	sizer.slider:SetValue(Rail.TypeSize(tile.spec.key))
	sizer:Show()
	return sizer
end
function Rail.SizerForTest() return sizer end

local SEG_W, SEG_H, SEG_GAP, SEG_TOP = 54, 18, 4, 5
local SEGMENTS = { { value = "mine", label = "Mine" }, { value = "all", label = "All" } }
local function PaintSegments(row)
	local spec = row.tile and row.tile.spec
	if not (spec and spec.scope) then return end
	local P = Scopes()
	local now = Rail.TileScope(spec)
	local chosen = now ~= "off" and now or (P and P.LastScope and P.LastScope(spec.scope)) or "mine"
	for _, seg in ipairs(row.segments) do
		local on = seg.value == chosen
		local c = on and Rail.EDGE_ON or Rail.EDGE_OFF
		Rail.EdgeColor(seg.edge, c[1], c[2], c[3])
		if on then seg.text:SetTextColor(Rail.Gold()) else seg.text:SetTextColor(Rail.Grey()) end
		seg.on = on
	end
end
local function SegmentTip(seg)
	local spec = seg.row.tile and seg.row.tile.spec
	if not spec then return end
	GameTooltip:SetOwner(seg, "ANCHOR_NONE")
	GameTooltip:SetPoint("TOPRIGHT", seg.row.panel, "TOPLEFT", -Rail.PANEL_GAP, 0)
	GameTooltip:AddLine(spec.name .. ": " .. seg.label, Rail.White())
	GameTooltip:AddLine(seg.value == "all" and spec.all or spec.mine, Rail.Grey())
	GameTooltip:Show()
end
-- The Mine | All row on the size panel, for a trainers tile; hidden (and the panel back to the slider alone) for any other.
function Rail.ScopeRow(holder, tile, panel)
	local row = holder.scopeRow
	if not row then
		row = { segments = {} }
		holder.scopeRow = row
		for i, def in ipairs(SEGMENTS) do
			local seg = CreateFrame("Button", nil, holder)
			seg:SetSize(SEG_W, SEG_H)
			seg:SetPoint("TOPLEFT", holder, "TOPLEFT", 8 + (i - 1) * (SEG_W + SEG_GAP), -SEG_TOP)
			seg:RegisterForClicks("LeftButtonUp")
			local slot = seg:CreateTexture(nil, "BACKGROUND", nil, 1)
			slot:SetAllPoints()
			slot:SetColorTexture(0, 0, 0, 0.55)
			seg.edge = Rail.Edge(seg)
			local hl = seg:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
			hl:SetBlendMode("ADD")
			seg.text = Rail.Font(seg, "GameFontNormalSmall")
			seg.text:SetPoint("CENTER", 0, 0)
			seg.text:SetText(def.label)
			seg.value, seg.label, seg.row = def.value, def.label, row
			seg:SetScript("OnClick", Guard(function(self)
				local t = self.row.tile
				if not (t and t.spec and t.spec.scope) then return end
				Rail.SetTileScope(t.spec, self.value)
				Paint(t)
				PaintSegments(self.row)
				if GameTooltip:IsOwned(self) then SegmentTip(self) end
			end))
			seg:SetScript("OnEnter", Guard(SegmentTip))
			seg:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row.segments[i] = seg
		end
	end
	local scoped = tile.spec.scope ~= nil
	row.tile, row.panel = scoped and tile or nil, panel
	for _, seg in ipairs(row.segments) do seg:SetShown(scoped) end
	if scoped then PaintSegments(row) end
	return row
end
function Rail.ScopeRowForTest() return sizer and sizer.scopeRow end

-- The Shows row (0.99.160, the user 2026-11-19: "..."): from which zoom the type shows - Always / Zone / Close (NavigationMap.lua Nav.TypeBand, MapSurface.lua's
-- bands), the same segments as Mine | All; its own one is the type's band without a choice.
local BAND_SEGMENTS = {
	{ value = "always", label = "Always", tip = "At every zoom, the whole world too" },
	{ value = "zone", label = "Zone", tip = "Once a zone or two fill the map" },
	{ value = "close", label = "Close", tip = "Only zoomed in close" },
}
local BAND_W = 50
local function PaintBands(row)
	local key = row.tile and row.tile.spec and row.tile.spec.key
	if not key then return end
	local now = Nav.TypeBand and Nav.TypeBand(key) or "zone"
	for _, seg in ipairs(row.segments) do
		local on = seg.value == now
		local c = on and Rail.EDGE_ON or Rail.EDGE_OFF
		Rail.EdgeColor(seg.edge, c[1], c[2], c[3])
		if on then seg.text:SetTextColor(Rail.Gold()) else seg.text:SetTextColor(Rail.Grey()) end
	end
end
local function BandTip(seg)
	local spec = seg.row.tile and seg.row.tile.spec
	if not spec then return end
	GameTooltip:SetOwner(seg, "ANCHOR_NONE")
	GameTooltip:SetPoint("TOPRIGHT", seg.row.panel, "TOPLEFT", -Rail.PANEL_GAP, 0)
	GameTooltip:AddLine(spec.name .. " show: " .. seg.label, Rail.White())
	GameTooltip:AddLine(seg.tip, Rail.Grey())
	local _, own = Nav.TypeBand(spec.key)
	if own == seg.value then GameTooltip:AddLine("Its usual", Rail.Grey()) end
	GameTooltip:Show()
end
function Rail.BandRow(holder, tile, panel)
	local row = holder.bandRow
	if not row then
		row = { segments = {} }
		holder.bandRow = row
		for i, def in ipairs(BAND_SEGMENTS) do
			local seg = CreateFrame("Button", nil, holder)
			seg:SetSize(BAND_W, SEG_H)
			seg:RegisterForClicks("LeftButtonUp")
			local slot = seg:CreateTexture(nil, "BACKGROUND", nil, 1)
			slot:SetAllPoints()
			slot:SetColorTexture(0, 0, 0, 0.55)
			seg.edge = Rail.Edge(seg)
			local hl = seg:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
			hl:SetBlendMode("ADD")
			seg.text = Rail.Font(seg, "GameFontNormalSmall")
			seg.text:SetPoint("CENTER", 0, 0)
			seg.text:SetText(def.label)
			seg.value, seg.label, seg.tip, seg.row, seg.index = def.value, def.label, def.tip, row, i
			seg:SetScript("OnClick", Guard(function(self)
				local t = self.row.tile
				if not (t and t.spec) then return end
				Nav.SetTypeBand(t.spec.key, self.value)
				PaintBands(self.row)
				if GameTooltip:IsOwned(self) then BandTip(self) end
			end))
			seg:SetScript("OnEnter", Guard(BandTip))
			seg:SetScript("OnLeave", function() GameTooltip:Hide() end)
			row.segments[i] = seg
		end
	end
	row.tile, row.panel = tile, panel
	PaintBands(row)
	return row
end
function Rail.BandRowForTest() return sizer and sizer.bandRow end

-- The tile's panel, top down: Mine | All (a trainers tile), Always | Zone | Close, the size slider.
local SIZER_W = 8 + 3 * BAND_W + 2 * SEG_GAP + 8
function Rail.LayoutSizer(holder, scoped)
	local y = SEG_TOP
	if scoped then y = y + SEG_H + SEG_GAP end
	for i, seg in ipairs(holder.bandRow.segments) do
		seg:ClearAllPoints()
		seg:SetPoint("TOPLEFT", holder, "TOPLEFT", 8 + (i - 1) * (BAND_W + SEG_GAP), -y)
	end
	y = y + SEG_H
	holder:SetSize(SIZER_W, y + 24)
	holder.slider:ClearAllPoints()
	holder.value:ClearAllPoints()
	holder.slider:SetPoint("BOTTOMLEFT", 8, 6)
	holder.slider:SetWidth(SIZER_W - 16 - 40)
	holder.value:SetPoint("BOTTOMRIGHT", -8, 6)
end

local function NewTile(panel)
	local tile = CreateFrame("Button", nil, panel)
	tile:SetSize(T, T)
	tile:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	local slot = tile:CreateTexture(nil, "BACKGROUND", nil, 1)
	slot:SetAllPoints()
	slot:SetColorTexture(0, 0, 0, 0.55)
	tile.edge = Rail.Edge(tile)
	tile.icon = tile:CreateTexture(nil, "ARTWORK")
	tile.icon:SetPoint("CENTER")
	local hl = tile:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	hl:SetBlendMode("ADD")
	tile:SetScript("OnEnter", Guard(function(self) TileTip(self, panel) end))
	tile:SetScript("OnLeave", function() GameTooltip:Hide() end)
	tile:SetScript("OnClick", Guard(function(self, button)
		if button == "RightButton" then Rail.SizeSlider(self, panel) return end
		if not Nav.LayerOwnerOn((Rail.TileLayer(self.spec))) then return end
		Rail.SetTile(self.spec, not Rail.TileOn(self.spec)) -- (its state now: a setting may have changed it meanwhile)
		Paint(self)
		if GameTooltip:IsOwned(self) then TileTip(self, panel) end
	end))
	return tile
end

function BuildShow()
	local frame = CreateFrame("Frame", nil, rail)
	frame:SetFrameLevel(rail:GetFrameLevel() + 10)
	frame:EnableMouse(true) -- a click on the panel never reaches the map under it
	frame:SetClampedToScreen(true)
	frame:Hide()
	Rail.PanelArt(frame)
	local title = Rail.Font(frame, "GameFontNormal")
	title:SetPoint("TOPLEFT", 10, -7)
	title:SetText("Show on the map")
	Rail.CloseX(frame, function() Rail.Close() end)
	local p = { frame = frame, tiles = {} }
	-- built again on each open: the rows follow the class (hunter tiles) and which layers exist
	function p.OnOpen()
		for _, tile in ipairs(p.tiles) do tile:Hide() end
		local n = 0
		local rows = Rail.TileRows()
		for r, row in ipairs(rows) do
			for c, spec in ipairs(row) do
				n = n + 1
				local tile = p.tiles[n] or NewTile(frame)
				p.tiles[n] = tile
				if tile.spec ~= spec then
					tile.spec = spec
					if tile.mark then tile.mark:Hide() tile.mark = nil end
				if tile.lock then tile.lock:Hide() end
				tile.icon:SetVertexColor(1, 1, 1)
					TileLook(tile, spec)
				end
				tile.y = TOP + (r - 1) * (T + G)
				tile:ClearAllPoints()
				tile:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + (c - 1) * (T + G), -tile.y)
				tile:Show()
				Paint(tile)
			end
		end
		frame:SetSize(Rail.SHOW_WIDTH, TOP + #rows * (T + G) - G + 13)
		-- the rare tile remembers Tameable (the Map > Rares page may have set it since)
		local db = Kit.DB()
		if db and db.rareMode and db.rareMode ~= "off" then lastRareMode = db.rareMode end
	end
	function p.Tile(key)
		for _, tile in ipairs(p.tiles) do if tile:IsShown() and tile.spec.key == key then return tile end end
	end
	return p
end

--------------------------------------------------------------------------------
-- SpookieUI (the logo): Find me (Middle-click), Pin list, Quill - SpookieUI Map's tools - and Map settings
--------------------------------------------------------------------------------

local ROW_H, DIVIDER_H = 20, 9
-- action: OpenMapAPI.Spookie.Run's; hint: grey at the row's right (the map's own middle-click finds you)
local SPOOKIE_ROWS = {
	{ label = "Find me", hint = "Middle-click", action = "find" },
	{ label = "Pin list", action = "pins" },
	{ label = "Quill", action = "quill" },
	{ divider = true },
	{ label = "Map settings", settings = true },
}

local function RunRow(spec)
	Rail.Close(true)
	if spec.settings then Rail.OpenMapSettings() return end
	local bridge = Rail.Bridge()
	local ok, ran = false, false
	if bridge then ok, ran = pcall(bridge.Run, spec.action) end
	if not (ok and ran) then ns.Print("SpookieUI Map could not do that now (open the world map with SpookieUI Map on).") end
end

function BuildSpookie()
	local frame = CreateFrame("Frame", nil, rail)
	frame:SetFrameLevel(rail:GetFrameLevel() + 10)
	frame:EnableMouse(true)
	frame:SetClampedToScreen(true)
	frame:Hide()
	Rail.PanelArt(frame)
	local title = Rail.Font(frame, "GameFontNormal")
	title:SetPoint("TOPLEFT", 10, -7)
	title:SetText("SpookieUI")
	Rail.CloseX(frame, function() Rail.Close() end)
	local p = { frame = frame, rows = {}, dividers = {} }
	local function Row(i)
		local row = p.rows[i]
		if row then return row end
		row = CreateFrame("Button", nil, frame)
		row:SetHeight(ROW_H)
		row:RegisterForClicks("LeftButtonUp")
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
		hl:SetBlendMode("ADD")
		row.text = Rail.Font(row, "GameFontHighlight")
		row.text:SetPoint("LEFT", 10, 0)
		row.hint = Rail.Font(row, "GameFontDisableSmall")
		row.hint:SetPoint("RIGHT", -8, 0)
		row:SetScript("OnClick", Guard(function(self) RunRow(self.spec) end))
		p.rows[i] = row
		return row
	end
	local function Divider(i)
		local d = p.dividers[i]
		if d then return d end
		d = frame:CreateTexture(nil, "ARTWORK")
		-- Blizzard's menu divider (UI/ContextMenu.lua's blizzard look), else a 1-unit bronze line
		if AtlasInfo("shop-list-rule") then
			d:SetAtlas("shop-list-rule")
			d:SetHeight(7)
			d.dy = 1
		else
			d:SetColorTexture(Rail.EDGE_OFF[1], Rail.EDGE_OFF[2], Rail.EDGE_OFF[3], 1)
			d:SetHeight(1)
			d.dy = 4
		end
		d:SetAlpha(0.85)
		p.dividers[i] = d
		return d
	end
	-- built on each open: without SpookieUI Map the panel holds Map settings alone (SPEC)
	function p.OnOpen()
		local bridge = Rail.Bridge() ~= nil
		for _, row in ipairs(p.rows) do row:Hide() end
		for _, d in ipairs(p.dividers) do d:Hide() end
		local list = {}
		for _, spec in ipairs(SPOOKIE_ROWS) do
			if spec.settings or (bridge and (spec.action or spec.divider)) then list[#list + 1] = spec end
		end
		local widest = 0
		local y, nRow, nDiv = 26, 0, 0
		for _, spec in ipairs(list) do
			if spec.divider then
				nDiv = nDiv + 1
				local d = Divider(nDiv)
				d:ClearAllPoints()
				d:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -(y + d.dy))
				d:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -(y + d.dy))
				d:Show()
				y = y + DIVIDER_H
			else
				nRow = nRow + 1
				local row = Row(nRow)
				row.spec = spec
				row.text:SetText(spec.label)
				row.hint:SetText(spec.hint or "")
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -y)
				row:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -y)
				row:Show()
				local w = (tonumber(row.text:GetStringWidth()) or 0) + (spec.hint and ((tonumber(row.hint:GetStringWidth()) or 0) + 22) or 0)
				if w > widest then widest = w end
				y = y + ROW_H
			end
		end
		frame:SetSize(math.max(150, math.ceil(widest) + 26 + 16), y + 8)
	end
	function p.Rows() return p.rows end
	return p
end

--------------------------------------------------------------------------------
-- For docs/harness/maprail.lua: the built rail, and a fresh start on another stand-in map.
--------------------------------------------------------------------------------

function Rail.StateForTest()
	return { frame = rail, buttons = buttons, panels = panels, open = open, lastRareMode = lastRareMode }
end
function Rail.ForgetForTest()
	if rail then rail:Hide() end
	rail, open, lastRareMode = nil, nil, nil
	buttons, panels = {}, {}
	Rail.frame = nil
	if ns.MapFind and ns.MapFind.ForgetPanelForTest then ns.MapFind.ForgetPanelForTest("map") end
end
